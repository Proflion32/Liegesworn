import json
import os
import struct
import subprocess
import threading
import time

import numpy as np

import common

MIA_REPO = "https://github.com/jasongzy/Make-It-Animatable.git"
FBX2GLTF = "https://github.com/facebookincubator/FBX2glTF/releases/download/v0.9.7/FBX2glTF-linux-x64"
TEMPLATES = ("bones.fbx", "bones_vroid.fbx")
RUNNER = os.path.join(os.path.dirname(os.path.abspath(__file__)), "mia_runner.py")


def _run(cmd, **kw):
    r = subprocess.run(cmd, capture_output=True, text=True, **kw)
    if r.returncode != 0:
        raise RuntimeError(f"{' '.join(map(str, cmd))[:200]} failed:\n{(r.stdout + r.stderr)[-3000:]}")
    return r.stdout


class RigWorker:
    def __init__(self, base, gpu=0):
        self.repo = os.path.join(base, "Make-It-Animatable")
        self.venv = os.path.join(base, "mia-venv")
        self.python = os.path.join(self.venv, "bin", "python")
        self.gpu = gpu
        self.lock = threading.Lock()
        self.ready = False

    def setup(self, hf_token=None):
        t0 = time.time()
        common.apt_install("libxrender1", "libxi6", "libxkbcommon0", "libsm6", "libgl1", "libxxf86vm1", "libxfixes3")
        common.ensure_uv()
        if not os.path.exists(self.repo):
            _run(["git", "clone", "-q", "--depth", "1", MIA_REPO, self.repo])
        if not os.path.exists(self.python):
            _run(["uv", "venv", "-q", "--python", "3.11", self.venv])
        _run(["uv", "pip", "install", "-q", "--python", self.python, "--index-strategy", "unsafe-best-match",
              "-r", os.path.join(self.repo, "requirements.txt"), "huggingface_hub"])
        tool = os.path.join(self.repo, "util", "FBX2glTF")
        if not os.path.exists(tool):
            _run(["curl", "-sSLo", tool, FBX2GLTF])
            os.chmod(tool, 0o755)
        self._download(hf_token)
        self.ready = True
        print(f"Rigging ready in {time.time() - t0:.0f}s")

    def _download(self, hf_token):
        script = f"""
import os, shutil
from huggingface_hub import hf_hub_download, snapshot_download
repo, token = {self.repo!r}, os.environ.get("HF_TOKEN") or None
snapshot_download("jasongzy/Make-It-Animatable", allow_patterns=["output/best/new/*"], local_dir=repo, token=token)
dest = os.path.join(repo, "data", "Mixamo")
os.makedirs(dest, exist_ok=True)
for name in {TEMPLATES!r}:
    if os.path.exists(os.path.join(dest, name)):
        continue
    for repo_id, kind, path in (("jasongzy/Make-It-Animatable", "space", "data/Mixamo/" + name), ("jasongzy/Mixamo", "dataset", name)):
        try:
            shutil.copy(hf_hub_download(repo_id, path, repo_type=kind, token=token), os.path.join(dest, name))
            break
        except Exception as e:
            last = e
    else:
        raise SystemExit("Cannot download the skeleton template " + name + ": " + repr(last))
"""
        _run([self.python, "-c", script], env=common.child_env(HF_TOKEN=hf_token or ""))

    def run(self, job_dir, model_path, fingers=False, free_orientation=False):
        out = os.path.join(job_dir, "model_rigged.glb")
        cmd = [self.python, RUNNER, "--repo", self.repo, "--input", model_path, "--output", out]
        if fingers:
            cmd.append("--fingers")
        if free_orientation:
            cmd.append("--free-orientation")
        t0 = time.time()
        with self.lock:
            _run(cmd, env=common.child_env(CUDA_VISIBLE_DEVICES=str(self.gpu)), timeout=1800)
        segments, names = skeleton(out)
        return {"rig_s": round(time.time() - t0, 1), "bones": len(names), "names": names,
                "segments": segments, "file_mb": round(os.path.getsize(out) / 1e6, 2)}


def read_glb_json(path):
    with open(path, "rb") as f:
        head = f.read(20)
        length = struct.unpack_from("<I", head, 12)[0]
        return json.loads(f.read(length))


def _local_matrix(node):
    if "matrix" in node:
        return np.array(node["matrix"], dtype=np.float64).reshape(4, 4).T
    x, y, z, w = node.get("rotation", (0, 0, 0, 1))
    rot = np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                    [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                    [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])
    m = np.eye(4)
    m[:3, :3] = rot * np.array(node.get("scale", (1, 1, 1)))
    m[:3, 3] = node.get("translation", (0, 0, 0))
    return m


def skeleton(path):
    gltf = read_glb_json(path)
    nodes = gltf.get("nodes", [])
    parent = {c: i for i, n in enumerate(nodes) for c in n.get("children", [])}
    world = {}

    def world_of(i):
        if i not in world:
            m = _local_matrix(nodes[i])
            world[i] = world_of(parent[i]) @ m if i in parent else m
        return world[i]

    joints = [j for skin in gltf.get("skins", []) for j in skin["joints"]]
    joint_set = set(joints)
    segments = [(world_of(parent[j])[:3, 3].tolist(), world_of(j)[:3, 3].tolist())
                for j in joints if parent.get(j) in joint_set]
    return segments, [nodes[j].get("name", str(j)) for j in joints]
