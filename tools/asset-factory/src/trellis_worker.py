import os
import shutil
import subprocess
import tarfile
import threading
import time
import urllib.request

import requests

FILES_512 = ["birefnet", "dinov3", "ss_flow", "ss_dec", "shape_flow_512", "shape_dec", "tex_flow_512", "tex_dec"]
FILES_1024 = ["shape_flow_1024", "tex_flow_1024"]


class TrellisWorker:
    def __init__(self, base, quant="q8", gpus=(0,), use_server=True, default_res=512, log=print):
        self.base, self.quant, self.gpus, self.use_server = base, quant, list(gpus), use_server
        self.default_res, self.log = default_res, log
        self.prefix = "" if quant == "f16" else f"{quant}/"
        self.model_root = os.path.join(base, "trellis2-gguf")
        self.models_dir = os.path.join(self.model_root, self.prefix.rstrip("/")) if self.prefix else self.model_root
        self.servers = {}
        self.procs = []
        self.cli = self.server_bin = None
        self.run_env = dict(os.environ)
        self.gltfpack = None
        self.ready = False
        self.slots = threading.Semaphore(len(self.gpus))
        self.free_gpus = list(self.gpus)
        self.lock = threading.Lock()
        self.gpu_locks = {}

    def start_weight_download(self):
        code = (
            "import os, time\nos.environ['HF_HUB_ENABLE_HF_TRANSFER']='1'\nos.environ['HF_HUB_DISABLE_PROGRESS_BARS']='1'\n"
            "from huggingface_hub import snapshot_download\n"
            f"for marker, names in (({self.base + '/.w512'!r}, {FILES_512!r}), ({self.base + '/.wall'!r}, {FILES_1024!r})):\n"
            f"    snapshot_download('ilintar/trellis2-gguf', local_dir={self.model_root!r}, allow_patterns=[{self.prefix!r} + n + '.gguf' for n in names])\n"
            "    open(marker, 'w').write('ok')\n")
        self.dl = subprocess.Popen(["python3", "-c", code], stdout=open(self.base + "/download-3d.log", "w"), stderr=subprocess.STDOUT)

    def setup(self, caps):
        os.makedirs(self.base, exist_ok=True)
        self._get_gltfpack()
        self._get_binary(caps)
        self.log("trellis: waiting for weights...")
        if self.dl.wait() != 0:
            raise RuntimeError("weight download failed:\n" + open(self.base + "/download-3d.log").read()[-1500:])
        if self.use_server and os.path.exists(self.server_bin):
            for g in self.gpus:
                url = self._start_server(g, 8100 + g)
                if url:
                    self.servers[g] = url
        self.log(f"trellis: mode = {'server' if self.servers else 'cli'} on GPU(s) {self.gpus}")
        self.ready = True

    def _get_gltfpack(self):
        exe = shutil.which("gltfpack")
        if exe is None and shutil.which("npm"):
            subprocess.run(["npm", "install", "-g", "--silent", "gltfpack"], capture_output=True)
            exe = shutil.which("gltfpack")
        if exe is None:
            nd = os.path.join(self.base, "node")
            if not os.path.exists(nd):
                ver = "v22.11.0"
                tgz = os.path.join(self.base, "node.tar.xz")
                urllib.request.urlretrieve(f"https://nodejs.org/dist/{ver}/node-{ver}-linux-x64.tar.xz", tgz)
                subprocess.run(["tar", "-xf", tgz, "-C", self.base], check=True)
                os.rename(os.path.join(self.base, f"node-{ver}-linux-x64"), nd)
            subprocess.run([os.path.join(nd, "bin", "npm"), "install", "-g", "--silent", "gltfpack"],
                           env=dict(os.environ, PATH=os.path.join(nd, "bin") + ":" + os.environ["PATH"]), capture_output=True)
            exe = os.path.join(nd, "bin", "gltfpack")
        self.gltfpack = exe
        self.log(f"gltfpack: {exe}")

    @staticmethod
    def _find_bin_dir(root):
        for d, _, files in os.walk(root):
            if "trellis-cli" in files:
                return d
        return None

    @staticmethod
    def _lib_dirs(root):
        return sorted({d for d, _, files in os.walk(root) if any(".so" in f for f in files)})

    def _check(self, bin_dir, libs):
        env = dict(os.environ, LD_LIBRARY_PATH=":".join(libs + [os.environ.get("LD_LIBRARY_PATH", "")]))
        dev = os.path.join(bin_dir, "trellis-devices")
        cmd = [dev, "--init"] if os.path.exists(dev) else [os.path.join(bin_dir, "trellis-cli"), "--help"]
        r = subprocess.run(cmd, capture_output=True, text=True, env=env, timeout=120)
        out = r.stdout + r.stderr
        ok = r.returncode == 0 and (any(w in out.lower() for w in ("cuda", "nvidia", "tesla", "geforce", "rtx")) if cmd[0] == dev else True)
        return ok, out[-2000:], env

    def _get_binary(self, caps):
        t0 = time.time()
        asset = "trellis-cuda-linux-x64.tar.gz" if min(caps) >= 75 else "trellis-cuda12-linux-x64.tar.gz"
        pre = os.path.join(self.base, "prebuilt")
        bin_dir = None
        try:
            if not self._find_bin_dir(pre):
                tgz = os.path.join(self.base, asset)
                subprocess.run(["curl", "-fsSL", "--retry", "3", "-o", tgz,
                                f"https://github.com/pwilkin/trellis.cpp/releases/latest/download/{asset}"], check=True)
                os.makedirs(pre, exist_ok=True)
                with tarfile.open(tgz) as tf:
                    try:
                        tf.extractall(pre, filter="tar")
                    except TypeError:
                        tf.extractall(pre)
                os.remove(tgz)
            cand = self._find_bin_dir(pre)
            ok, out, env = self._check(cand, self._lib_dirs(pre))
            self.log(out)
            if ok:
                bin_dir, self.run_env = cand, env
                self.log(f"trellis: prebuilt binary works ({time.time() - t0:.0f}s)")
            else:
                self.log("trellis: prebuilt binary can't use this GPU/driver; compiling from source")
        except Exception as e:
            self.log(f"trellis: prebuilt download failed ({e}); compiling from source")
        if bin_dir is None:
            bin_dir = self._build_from_source()
        self.cli = os.path.join(bin_dir, "trellis-cli")
        self.server_bin = os.path.join(bin_dir, "trellis-server")

    def _build_from_source(self):
        script = r'''
set -e
export PATH=/usr/local/cuda/bin:$PATH
pip -q install -U ninja cmake >/dev/null
cd "$BASE"
[ -d trellis.cpp ] || git clone --recursive --depth 1 https://github.com/pwilkin/trellis.cpp
cd trellis.cpp && git submodule update --init --recursive
ARCHS=$(nvidia-smi --query-gpu=compute_cap --format=csv,noheader | tr -d '.' | sort -u | paste -sd';')
LIBCUDA=$(ls /usr/local/cuda/lib64/stubs/libcuda.so /usr/local/cuda/targets/*/lib/stubs/libcuda.so \
  /usr/lib/x86_64-linux-gnu/libcuda.so /usr/lib/x86_64-linux-gnu/libcuda.so.1 /usr/local/nvidia/lib64/libcuda.so* 2>/dev/null | head -1 || true)
configure() { cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_CUDA=ON "-DCMAKE_CUDA_ARCHITECTURES=$ARCHS" "$@" > /tmp/cmake.log 2>&1; }
[ -x build/trellis-cli ] || rm -rf build
if ! configure ${LIBCUDA:+"-DCUDA_cuda_driver_LIBRARY=$LIBCUDA"}; then rm -rf build; configure -DGGML_CUDA_NO_VMM=ON || (tail -50 /tmp/cmake.log; exit 1); fi
cmake --build build --target trellis-cli trellis-server -j$(nproc) > /tmp/build.log 2>&1 || (tail -80 /tmp/build.log; exit 1)
'''
        r = subprocess.run(["bash", "-c", script], env=dict(os.environ, BASE=self.base), text=True)
        if r.returncode != 0:
            raise RuntimeError("trellis.cpp build failed (see output above)")
        src = os.path.join(self.base, "trellis.cpp", "build")
        bin_dir = self._find_bin_dir(src)
        _, _, self.run_env = self._check(bin_dir, self._lib_dirs(src))
        return bin_dir

    def _healthy(self, port):
        try:
            r = requests.get(f"http://127.0.0.1:{port}/health", timeout=3)
            return r.status_code == 200 and "ok" in r.text.lower()
        except Exception:
            return False

    def _start_server(self, gpu, port):
        help_txt = subprocess.run([self.server_bin, "--help"], capture_output=True, text=True, env=self.run_env).stdout
        base = [self.server_bin, "--models", self.models_dir] + (["--res", str(self.default_res)] if "--res" in help_txt else [])
        cands = ([base + ["--host", "127.0.0.1", "--port", str(port)]] if "--host" in help_txt else []) + [base + ["--port", str(port)]]
        if "--listen" in help_txt:
            cands.append(base + ["--listen", f"127.0.0.1:{port}"])
        log_path = os.path.join(self.base, f"trellis-server{gpu}.log")
        for cmd in cands:
            p = subprocess.Popen(cmd, stdout=open(log_path, "w"), stderr=subprocess.STDOUT,
                                 env=dict(self.run_env, CUDA_VISIBLE_DEVICES=str(gpu)))
            for _ in range(300):
                if self._healthy(port):
                    self.procs.append(p)
                    return f"http://127.0.0.1:{port}"
                if p.poll() is not None:
                    break
                time.sleep(1)
            p.kill()
            self.log(f"trellis-server on GPU {gpu} didn't start with {' '.join(cmd[1:])}:\n{open(log_path).read()[-600:]}")
        return None

    def run(self, job_dir, image_path, res=None, seed=42, faces=15000):
        res = int(res or self.default_res)
        self.slots.acquire()
        with self.lock:
            gpu = self.free_gpus.pop(0)
        shared = self.gpu_locks.get(gpu)
        if shared is not None:
            shared.acquire()
        try:
            raw = os.path.join(job_dir, "model_raw.glb")
            log_path = os.path.join(job_dir, "log.txt")
            t0 = time.time()
            if gpu in self.servers:
                with open(image_path, "rb") as f:
                    r = requests.post(self.servers[gpu] + "/generate", files={"image": ("input.png", f, "image/png")},
                                      data={"seed": str(seed), "resolution": str(res)}, timeout=3600)
                if r.status_code != 200 or r.content[:4] != b"glTF":
                    raise RuntimeError(f"trellis-server HTTP {r.status_code}: {r.text[:500]}")
                open(raw, "wb").write(r.content)
            else:
                cmd = [self.cli, image_path, raw, "--models", self.models_dir, "--res", str(res), "--seed", str(seed),
                       "--verbose", "--require-gpu"]
                with open(log_path, "w") as log:
                    rc = subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT,
                                        env=dict(self.run_env, CUDA_VISIBLE_DEVICES=str(gpu))).returncode
                if rc != 0 or not os.path.exists(raw):
                    raise RuntimeError(f"trellis-cli failed ({rc}):\n" + open(log_path).read()[-1500:])
            gen_s = time.time() - t0
            raw_stats = mesh_stats(raw)
            game = os.path.join(job_dir, "model_game.glb")
            target = int(faces or 0)
            if target and raw_stats.get("faces", 0) > target:
                ratio = max(0.005, min(1.0, target / raw_stats["faces"]))
                r2 = subprocess.run([self.gltfpack, "-i", raw, "-o", game, "-si", f"{ratio:.4f}", "-noq"],
                                    capture_output=True, text=True)
                if r2.returncode != 0 or not os.path.exists(game):
                    raise RuntimeError("gltfpack failed: " + (r2.stdout + r2.stderr)[-800:])
            else:
                shutil.copy(raw, game)
            return {"gpu": gpu, "mode": "server" if gpu in self.servers else "cli", "generate_s": round(gen_s, 1),
                    "raw": raw_stats, "game": mesh_stats(game), "res": res, "seed": seed, "face_budget": target}
        finally:
            if shared is not None:
                shared.release()
            with self.lock:
                self.free_gpus.append(gpu)
            self.slots.release()


def mesh_stats(path):
    s = {"file_mb": round(os.path.getsize(path) / 1e6, 2)}
    try:
        import trimesh
        scene = trimesh.load(path, force="scene")
        meshes = [g for g in scene.geometry.values() if hasattr(g, "faces")]
        s["faces"] = int(sum(len(m.faces) for m in meshes))
        s["vertices"] = int(sum(len(m.vertices) for m in meshes))
        s["extents"] = [round(float(x), 3) for x in scene.extents]
        tex = set()
        for m in meshes:
            mat = getattr(getattr(m, "visual", None), "material", None)
            img = getattr(mat, "baseColorTexture", None) if mat is not None else None
            if img is not None:
                tex.add(f"{img.size[0]}x{img.size[1]}")
        s["textures"] = sorted(tex)
    except Exception as e:
        s["stats_error"] = repr(e)[:200]
    return s
