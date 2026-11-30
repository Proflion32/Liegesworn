import json
import os
import queue
import secrets
import shutil
import subprocess
import threading
import time

import requests
from fastapi import Request
from fastapi.responses import HTMLResponse, RedirectResponse

from jobboard import JobBoard, parse_form

PORT = 7861
ACE_URL = "http://127.0.0.1:8001"
ACE_REPO = "https://github.com/ACE-Step/ACE-Step-1.5.git"
HOUSE_STYLE = "epic orchestral fantasy video game soundtrack, cinematic, full symphony orchestra, high production quality"


class MusicFactory:
    def __init__(self, work, sink, ace_key):
        self.ace_key = ace_key
        self.board = JobBoard("Music Factory", work, sink)
        self.q = queue.Queue()
        threading.Thread(target=self._loop, daemon=True).start()
        self.board.listen(("music",), self.submit)
        self._routes()

    def submit(self, req, source="api"):
        job = self.board.create(req, source, "music", tracks=[])
        self.q.put(job)
        return job

    def _ace(self, method, path, timeout=120, **kw):
        r = requests.request(method, ACE_URL + path, headers={"Authorization": f"Bearer {self.ace_key}"}, timeout=timeout, **kw)
        r.raise_for_status()
        return r

    def _loop(self):
        while True:
            self.board.execute(self.q.get(), "music", self._make_tracks)

    def _make_tracks(self, job):
        r = job["req"]
        prompt = r.get("prompt", "")
        if r.get("style", True):
            prompt = f"{prompt}, {HOUSE_STYLE}" if prompt else HOUSE_STYLE
        body = {"prompt": prompt, "lyrics": r.get("lyrics") or "[Instrumental]",
                "audio_duration": float(r.get("duration", 90)), "batch_size": int(r.get("count", 2)),
                "audio_format": r.get("format", "mp3"), "thinking": bool(r.get("thinking", True)),
                "inference_steps": int(r.get("steps", 8))}
        for src, dst in (("bpm", "bpm"), ("key", "key_scale"), ("time_signature", "time_signature"), ("model", "model")):
            if r.get(src):
                body[dst] = r[src]
        if r.get("seed") not in (None, "", -1):
            body.update(use_random_seed=False, seed=int(r["seed"]))
        job["ace_request"] = body
        task_id = self._ace("POST", "/release_task", json=body).json()["data"]["task_id"]
        while True:
            time.sleep(3)
            row = self._ace("POST", "/query_result", json={"task_id_list": [task_id]}).json()["data"][0]
            if row["status"] == 1:
                break
            if row["status"] == 2:
                raise RuntimeError(f"ACE-Step failed: {row.get('result')}")
        results = json.loads(row["result"]) if isinstance(row["result"], str) else row["result"]
        files = {}
        for i, res in enumerate(results):
            ext = os.path.splitext(res["file"].split("path=")[-1])[1] or "." + body["audio_format"]
            name = f"track_{i}{ext}"
            files[name] = self._ace("GET", res["file"], timeout=300).content
            open(os.path.join(job["dir"], name), "wb").write(files[name])
            job["tracks"].append({"file": name, "metas": res.get("metas"), "seed": res.get("seed_value")})
        return files

    def _routes(self):
        app, board = self.board.app, self.board

        @app.get("/health")
        def health():
            try:
                ok = requests.get(ACE_URL + "/health", timeout=5).status_code == 200
            except requests.RequestException:
                ok = False
            return {"ok": True, "ace_step": ok}

        @app.post("/jobs")
        async def post_job(request: Request):
            if request.headers.get("content-type", "").startswith("application/json"):
                req = await request.json()
            else:
                req = parse_form(await request.form(), ints=("count",), bools=("thinking", "style", "redirect"))
            job = self.submit(req)
            if req.get("redirect"):
                return RedirectResponse(f"/jobs/{job['id']}/view", status_code=303)
            return {"id": job["id"], "status_url": f"/jobs/{job['id']}"}

        @app.get("/", response_class=HTMLResponse)
        def index():
            form = """<form class=card action="/jobs" method="post"><input type=hidden name=redirect value=true>
<b>Name</b> <input name=name><br><b>Describe the piece</b><br><textarea name=prompt rows=3 cols=90></textarea><br>
<b>Lyrics</b> (empty for instrumental)<br><textarea name=lyrics rows=3 cols=90></textarea><br>
<b>Seconds</b> <input name=duration value=90 size=4> <b>Versions</b> <input name=count value=2 size=2>
<b>BPM</b> <input name=bpm size=4> <b>Key</b> <input name=key size=8 placeholder="D minor">
<b>Format</b> <select name=format><option>mp3</option><option>flac</option><option>wav</option></select>
<button>Generate</button></form>"""
            return board.page("Music Factory", f"<h2>Music Factory</h2>{form}{board.job_table()}")

        @app.get("/jobs/{jid}/view", response_class=HTMLResponse)
        def view(jid: str):
            tracks = board.get(jid)["tracks"]
            players = "".join(f"<div class=card>{t['file']}<br><audio controls src='/jobs/{jid}/files/{t['file']}'></audio></div>"
                              for t in tracks)
            return board.job_page(jid, players)


def start_ace(base, dit_model, lm_model, lm_backend="pt", timeout_min=40):
    if shutil.which("uv") is None:
        subprocess.run("curl -LsSf https://astral.sh/uv/install.sh | sh", shell=True, check=True, capture_output=True)
        os.environ["PATH"] = os.path.expanduser("~/.local/bin") + ":" + os.environ["PATH"]
    repo = os.path.join(base, "ACE-Step-1.5")
    if not os.path.exists(repo):
        subprocess.run(["git", "clone", "-q", "--depth", "1", ACE_REPO, repo], check=True)
    subprocess.run(["uv", "sync"], cwd=repo, check=True, capture_output=True)
    key = secrets.token_urlsafe(16)
    env = dict(os.environ, ACESTEP_API_HOST="127.0.0.1", ACESTEP_API_PORT="8001", ACESTEP_API_KEY=key,
               ACESTEP_CONFIG_PATH=dit_model, ACESTEP_INIT_LLM="true", ACESTEP_LM_MODEL_PATH=lm_model,
               ACESTEP_LM_BACKEND=lm_backend, ACESTEP_USE_FLASH_ATTENTION="false", CUDA_VISIBLE_DEVICES="0")
    log = os.path.join(base, "acestep.log")
    proc = subprocess.Popen(["uv", "run", "acestep-api"], cwd=repo, env=env, stdout=open(log, "w"), stderr=subprocess.STDOUT)
    deadline = time.time() + timeout_min * 60
    while time.time() < deadline:
        try:
            if requests.get(ACE_URL + "/health", timeout=3).status_code == 200:
                return key
        except requests.RequestException:
            pass
        if proc.poll() is not None:
            break
        time.sleep(10)
    raise RuntimeError("ACE-Step did not start:\n" + open(log).read()[-4000:])


def launch(rt, sink, dit_model="acestep-v15-turbo", lm_model="acestep-5Hz-lm-1.7B", lm_backend="pt"):
    print("Starting ACE-Step (the first run downloads its models)...")
    key = start_ace(rt.base, dit_model, lm_model, lm_backend)
    factory = MusicFactory(os.path.join(rt.work, "music_jobs"), sink, key)
    print(sink.check(), "\n\nMusic Factory:", factory.board.serve(PORT, rt.base))
    return factory
