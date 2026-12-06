import html
import json
import os
import secrets
import socket
import threading
import time
import traceback
import uuid

import uvicorn
from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import FileResponse, JSONResponse

import common

STYLE = """<style>body{font-family:system-ui,sans-serif;margin:18px;background:#111;color:#eee}a{color:#8cf}
input,select,textarea,button{margin:3px;padding:5px;background:#222;color:#eee;border:1px solid #444}
td,th{border:1px solid #333;padding:4px 8px}table{border-collapse:collapse}
.card{background:#1b1b1f;padding:12px;margin:8px 0;border-radius:8px}img{max-width:100%}</style>"""

ACTIVE = ("queued", "running")


def parse_form(form, ints=(), bools=()):
    req = {k: v for k, v in form.items() if isinstance(v, str) and v != ""}
    for k in ints:
        if k in req:
            req[k] = int(req[k])
    for k in bools:
        if k in req:
            req[k] = req[k].lower() in ("1", "true", "on", "yes")
    return req


class JobBoard:
    def __init__(self, title, work):
        self.title, self.work = title, work
        self.jobs = {}
        self.token = secrets.token_urlsafe(12)
        self.last_activity = time.time()
        self.stop_requested = False
        self.app = FastAPI(title=title)
        os.makedirs(work, exist_ok=True)
        self._routes()

    def create(self, req, source, kind, **fields):
        jid = time.strftime("%m%d-%H%M%S-") + uuid.uuid4().hex[:4]
        d = os.path.join(self.work, jid)
        os.makedirs(d)
        name = common.safe_name(req.get("name") or req.get("prompt", "")[:40], kind)
        job = {"id": jid, "kind": kind, "name": name, "status": "queued", "created": time.time(),
               "source": source, "req": req, "dir": d, "error": None, **fields}
        self.jobs[jid] = job
        return job

    def execute(self, job, work):
        job["status"], job["started"] = "running", time.time()
        try:
            work(job)
            job["status"] = "done"
        except Exception as e:
            job["status"], job["error"] = "failed", f"{e!r}\n{traceback.format_exc()[-1500:]}"
        job["seconds"] = round(time.time() - job["started"], 1)
        with open(os.path.join(job["dir"], "job.json"), "w") as f:
            json.dump(self.public(job), f, indent=2, default=str)

    def busy(self):
        return sum(j["status"] in ACTIVE for j in self.jobs.values())

    def get(self, jid):
        if jid not in self.jobs:
            raise HTTPException(404)
        return self.jobs[jid]

    @staticmethod
    def public(job):
        return {k: v for k, v in job.items() if k != "dir"}

    def page(self, title, body, refresh=False):
        meta = '<meta http-equiv="refresh" content="5">' if refresh else ""
        return f"<!doctype html><html><head><title>{html.escape(title)}</title>{meta}{STYLE}</head><body>{body}</body></html>"

    def job_table(self):
        rows = "".join(f"<tr><td><a href='/jobs/{j['id']}/view'>{j['id']}</a></td><td>{j['kind']}</td>"
                       f"<td>{html.escape(j['name'])}</td><td>{j['status']}</td><td>{j.get('seconds', '')}</td>"
                       f"<td>{j['source']}</td></tr>" for j in sorted(self.jobs.values(), key=lambda j: -j["created"]))
        return f"<table><tr><th>job</th><th>kind</th><th>name</th><th>status</th><th>s</th><th>from</th></tr>{rows}</table>"

    def job_page(self, jid, extra):
        j = self.get(jid)
        info = html.escape(json.dumps(self.public(j), indent=2, default=str))
        body = (f"<a href='/'>&larr; all jobs</a><h2>{html.escape(j['name'])}: {j['status']}</h2>"
                f"{extra}<div class=card><pre>{info}</pre></div>")
        return self.page(jid, body, refresh=j["status"] in ACTIVE)

    def serve(self, port, base):
        port = _free_port(port)
        server =uvicorn.Server(uvicorn.Config(self.app, host="0.0.0.0", port=port, log_level="warning"))
        threading.Thread(target=server.run, daemon=True).start()
        url, _ = common.start_tunnel(port, base, self.token)
        return f"{url}/?token={self.token}"

    def _routes(self):
        app = self.app

        @app.middleware("http")
        async def auth(request: Request, call_next):
            if request.url.path == "/health":
                return await call_next(request)
            self.last_activity = time.time()
            t = request.query_params.get("token") or request.cookies.get("token") or request.headers.get("x-token")
            if t != self.token:
                return JSONResponse({"error": "missing or bad token"}, status_code=401)
            resp = await call_next(request)
            resp.set_cookie("token", self.token, httponly=True, samesite="lax")
            return resp

        @app.get("/jobs")
        def list_jobs():
            return [self.public(j) for j in sorted(self.jobs.values(), key=lambda j: -j["created"])]

        @app.get("/jobs/{jid}")
        def get_job(jid: str):
            return self.public(self.get(jid))

        @app.post("/stop")
        def stop():
            self.stop_requested = True
            return {"stopping": True}

        @app.post("/jobs/{jid}/cancel")
        def cancel_job(jid: str):
            job = self.get(jid)
            if job["status"] != "queued":
                raise HTTPException(409, f"job is {job['status']}")
            job["status"] = "cancelled"
            return self.public(job)

        @app.get("/jobs/{jid}/files/{fname}")
        def get_file(jid: str, fname: str):
            p = os.path.join(self.get(jid)["dir"], fname)
            if os.path.basename(fname) != fname or not os.path.exists(p):
                raise HTTPException(404)
            return FileResponse(p)


def _free_port(port):
    while True:
        with socket.socket() as s:
            if s.connect_ex(("127.0.0.1", port)) != 0:
                return port
        port += 1
