import json
import os
import subprocess
import threading
import time

import common

KIMODO = "kimodo @ git+https://github.com/nv-tlabs/kimodo.git"
TORCH_INDEX = "https://download.pytorch.org/whl/cu124"
MODEL = "Kimodo-SOMA-RP-v1.2"
ENCODERS = ("McGill-NLP/LLM2Vec-Meta-Llama-3-8B-Instruct-mntp", "McGill-NLP/LLM2Vec-Meta-Llama-3-8B-Instruct-mntp-supervised")
# Kimodo's text encoder adapts this exact model; an ungated copy of it works the same as meta-llama's gated one.
FETCH = """
import json, os, sys
from huggingface_hub import snapshot_download
llama, root = sys.argv[1], os.environ["TEXT_ENCODERS_DIR"]
snapshot_download("nvidia/" + sys.argv[2])
snapshot_download(llama, ignore_patterns=["original/*"])
for repo in sys.argv[3:]:
    path = os.path.join(snapshot_download(repo, local_dir=os.path.join(root, repo)), "adapter_config.json")
    if os.path.exists(path):
        config = json.load(open(path))
        if config.get("base_model_name_or_path", "").startswith("meta-llama/"):
            config["base_model_name_or_path"] = llama
            json.dump(config, open(path, "w"))
"""
RUNNER = os.path.join(os.path.dirname(os.path.abspath(__file__)), "motion_runner.py")
TAG = "@@"


def _run(cmd, **kw):
    r = subprocess.run(cmd, capture_output=True, text=True, **kw)
    if r.returncode != 0:
        raise RuntimeError(f"{' '.join(map(str, cmd))[:200]} failed:\n{(r.stdout + r.stderr)[-3000:]}")


class MotionWorker:
    def __init__(self, base, llama, gpu=0):
        self.llama = llama
        self.venv = os.path.join(base, "kimodo-venv")
        self.python = os.path.join(self.venv, "bin", "python")
        self.hf_home = os.path.join(base, "hf")
        self.encoders = os.path.join(base, "text-encoders")
        self.gpu = gpu
        self.lock = threading.Lock()
        self.proc = None
        self.fps = None
        self.ready = False

    def setup(self, hf_token=None):
        if self.llama.startswith("meta-llama/") and not hf_token:
            raise RuntimeError(f"{self.llama} is gated: add an HF_TOKEN secret from an account granted access")
        t0 = time.time()
        common.ensure_uv()
        if not os.path.exists(self.python):
            _run(["uv", "venv", "-q", "--python", "3.11", self.venv])
        _run(["uv", "pip", "install", "-q", "--python", self.python, "torch", "--index-url", TORCH_INDEX])
        _run(["uv", "pip", "install", "-q", "--python", self.python, KIMODO, "huggingface_hub"])
        env = self._env(hf_token)
        _run([self.python, "-c", FETCH, self.llama, MODEL, *ENCODERS], env=env, timeout=7200)
        self.proc = subprocess.Popen([self.python, RUNNER, "--model", MODEL], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     text=True, bufsize=1, env=env)
        self.fps = self._receive(timeout=3600)["fps"]
        self.ready = True
        print(f"Motion ready in {time.time() - t0:.0f}s")

    def _env(self, hf_token):
        return common.child_env(HF_TOKEN=hf_token or "", HF_HOME=self.hf_home, CUDA_VISIBLE_DEVICES=str(self.gpu),
                                TEXT_ENCODER_MODE="local", TEXT_ENCODER_DEVICE="cpu", TEXT_ENCODERS_DIR=self.encoders)

    def _receive(self, timeout):
        end = time.time() + timeout
        while time.time() < end:
            line = self.proc.stdout.readline()
            if not line:
                raise RuntimeError(f"motion runner exited with code {self.proc.wait()}")
            if line.startswith(TAG):
                return json.loads(line[len(TAG):])
        raise TimeoutError("motion runner did not answer")

    def run(self, job_dir, prompt, duration=3.0, seed=42, samples=1, steps=100):
        t0 = time.time()
        req = {"dir": job_dir, "prompt": prompt, "duration": duration, "seed": seed, "samples": samples, "steps": steps}
        with self.lock:
            self.proc.stdin.write(json.dumps(req) + "\n")
            msg = self._receive(timeout=1800)
        if not msg["ok"]:
            raise RuntimeError(msg["error"])
        return {"files": msg["files"], "fps": self.fps, "generate_s": round(time.time() - t0, 1)}
