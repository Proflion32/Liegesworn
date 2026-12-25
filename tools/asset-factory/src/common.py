import io
import json
import os
import re
import shutil
import subprocess
import tarfile
import time
import urllib.request
from dataclasses import dataclass

USER_AGENT = "liegesworn-factory"


@dataclass
class Runtime:
    work: str
    base: str
    gpus: list
    caps: list
    colab: bool

    @classmethod
    def detect(cls):
        kaggle = on_kaggle()
        colab = "COLAB_RELEASE_TAG" in os.environ and not kaggle
        work = "/kaggle/working/factory" if kaggle else "/content/factory"
        base = "/tmp/factory" if shutil.disk_usage("/tmp").free > 25e9 else work + "/big"
        os.makedirs(base, exist_ok=True)
        out = subprocess.run(["nvidia-smi", "--query-gpu=index,name,memory.total,compute_cap", "--format=csv,noheader"],
                             capture_output=True, text=True).stdout.strip().splitlines()
        if not out:
            raise SystemExit("No GPU. Kaggle: Settings -> Accelerator -> GPU T4 x2. Colab: Runtime -> Change runtime type -> T4 GPU.")
        caps = sorted({int(line.split(",")[3].strip().replace(".", "")) for line in out})
        print("GPUs:", *out, sep="\n  ")
        return cls(work, base, out, caps, colab)


def on_kaggle():
    return "KAGGLE_KERNEL_RUN_TYPE" in os.environ


def secret(name):
    if os.environ.get(name):
        return os.environ[name]
    try:
        if on_kaggle():
            from kaggle_secrets import UserSecretsClient
            return UserSecretsClient().get_secret(name)
        from google.colab import userdata
        return userdata.get(name)
    except Exception:
        return None


def hf_token():
    token = secret("HF_TOKEN")
    if not token:
        print("No HF_TOKEN secret: on Kaggle tick it under Add-ons -> Secrets for this notebook")
    return token


def ngrok_tokens(slots=5):
    names = ["NGROK_TOKEN"] + [f"NGROK_TOKEN_{i}" for i in range(1, slots + 1)]
    return [t for t in map(secret, names) if t]


def fetch(url, timeout=60):
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": USER_AGENT}), timeout=timeout) as r:
        return r.read()


def apt_install(*packages):
    r = subprocess.run(f"apt-get -qq update && apt-get -qq install -y {' '.join(packages)} > /dev/null", shell=True,
                       capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError("apt-get failed:\n" + r.stderr[-2000:])


def ensure_uv():
    if shutil.which("uv") is None:
        subprocess.run("curl -LsSf https://astral.sh/uv/install.sh | sh", shell=True, check=True, capture_output=True)
        os.environ["PATH"] = os.path.expanduser("~/.local/bin") + ":" + os.environ["PATH"]


def child_env(**extra):
    return dict(os.environ, MPLBACKEND="Agg", **extra)


def safe_name(s, default="asset"):
    s = re.sub(r"[^a-zA-Z0-9_-]+", "-", str(s or "")).strip("-").lower()
    return s[:48] or default


def start_tunnel(port, workdir, tag=""):
    for i, token in enumerate(ngrok_tokens(), 1):
        try:
            return _ngrok(port, workdir, token, tag)
        except RuntimeError as e:
            print(f"ngrok account {i} unavailable: {e}")
    return _quick_tunnel(port, workdir)


def _binary(workdir, name, url):
    path = os.path.join(workdir, name)
    if not os.path.exists(path):
        if url.endswith(".tgz"):
            with tarfile.open(fileobj=io.BytesIO(fetch(url, timeout=300))) as tar:
                tar.extract(name, workdir)
        else:
            urllib.request.urlretrieve(url, path + ".part")
            os.rename(path + ".part", path)
        os.chmod(path, 0o755)
    return path


def _ngrok(port, workdir, token, tag):
    exe = _binary(workdir, "ngrok", "https://bin.equinox.io/c/bNyj1mQVY4c/ngrok-v3-stable-linux-amd64.tgz")
    log = os.path.join(workdir, f"ngrok-{port}.log")
    if os.path.exists(log):
        os.remove(log)
    cmd = [exe, "http", str(port), "--authtoken", token, "--log", log, "--log-format", "json"]
    if tag:
        cmd += ["--metadata", tag]
    proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT)
    for _ in range(40):
        time.sleep(1)
        for entry in _json_lines(log):
            if entry.get("url", "").startswith("https://"):
                return entry["url"], proc
            if entry.get("lvl") in ("eror", "crit") or "ERR_NGROK" in entry.get("err", ""):
                proc.kill()
                raise RuntimeError(entry.get("err") or entry.get("msg"))
        if proc.poll() is not None:
            raise RuntimeError("agent exited")
    proc.kill()
    raise RuntimeError("timed out")


def _json_lines(path):
    if not os.path.exists(path):
        return []
    entries = []
    for line in open(path).read().splitlines():
        try:
            entries.append(json.loads(line))
        except json.JSONDecodeError:
            pass
    return entries


def _quick_tunnel(port, workdir):
    cf = _binary(workdir, "cloudflared",
                 "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64")
    log = os.path.join(workdir, f"tunnel-{port}.log")
    for attempt in range(6):
        proc = subprocess.Popen([cf, "tunnel", "--no-autoupdate", "--url", f"http://localhost:{port}"],
                                stdout=open(log, "w"), stderr=subprocess.STDOUT)
        for _ in range(60):
            text = open(log).read()
            m = re.search(r"https://(?!api\.)[a-z0-9]+(?:-[a-z0-9]+)+\.trycloudflare\.com", text)
            if m:
                time.sleep(4)
                return m.group(0), proc
            if proc.poll() is not None or "provisioning failed" in text or "failed to request quick Tunnel" in text:
                break
            time.sleep(1)
        proc.kill()
        wait = 20 * (attempt + 1)
        print(f"Tunnel not ready, retrying in {wait}s")
        time.sleep(wait)
    raise RuntimeError("Tunnel did not start:\n" + open(log).read()[-2000:])


def keep_alive(board, idle_minutes=30, max_hours=6, colab=False):
    start = time.time()
    while True:
        time.sleep(60)
        idle = (time.time() - board.last_activity) / 60
        print(time.strftime("%H:%M"), f"| busy {board.busy()} | idle {idle:.0f} min", flush=True)
        if board.stop_requested:
            print("Stop requested.")
            break
        if board.busy() == 0 and idle > idle_minutes:
            print("Idle limit reached.")
            break
        if time.time() - start > max_hours * 3600:
            print("Time limit reached.")
            break
    time.sleep(5)
    if colab:
        from google.colab import runtime
        runtime.unassign()
    else:
        print("Stopped. Press 'Stop session' on Kaggle.")
