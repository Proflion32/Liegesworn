import base64
import io
import os
import queue
import threading
import time
import traceback

from fastapi import File, HTTPException, Request, UploadFile
from fastapi.responses import HTMLResponse, RedirectResponse
from PIL import Image

import common
import render_preview
from jobboard import JobBoard, parse_form

PORT = 7860


class AssetFactory:
    def __init__(self, work, trellis=None, rig=None, default_res=1024, faces=50000):
        self.trellis, self.rig = trellis, rig
        self.default_res, self.faces = default_res, faces
        self.board = JobBoard("Asset Factory", work)
        self.trellis_q, self.rig_q = queue.Queue(), queue.Queue()
        if trellis:
            for _ in trellis.gpus:
                threading.Thread(target=self._loop, args=(self.trellis_q, trellis, self._make_model), daemon=True).start()
        if rig:
            threading.Thread(target=self._loop, args=(self.rig_q, rig, self._make_rig), daemon=True).start()
        self._routes()

    def submit(self, req, source="api", upload=None):
        kind = req.get("kind", "3d")
        if kind == "3d" and not self.trellis:
            raise ValueError("3D generation is off in this session")
        if kind == "rig" and not self.rig:
            raise ValueError("rigging is off in this session")
        if kind not in ("3d", "rig"):
            raise ValueError(f"unknown job kind {kind!r}")
        data = _input(req, upload, "image" if kind == "3d" else "model")
        job = self.board.create(req, source, kind, children=[])
        if kind == "3d":
            im = Image.open(io.BytesIO(data))
            im = im.convert("RGBA" if "A" in im.getbands() or im.mode == "P" else "RGB")
            im.save(os.path.join(job["dir"], "input.png"))
            self.trellis_q.put(job)
        else:
            with open(os.path.join(job["dir"], "input.glb"), "wb") as f:
                f.write(data)
            if req.get("image_path"):
                Image.open(req["image_path"]).save(os.path.join(job["dir"], "input.png"))
            self.rig_q.put(job)
        return job

    def _loop(self, q, worker, make):
        while True:
            job = q.get()
            if job["status"] == "cancelled":
                continue
            while not worker.ready and not getattr(worker, "error", None):
                time.sleep(2)
            self.board.execute(job, make if worker.ready else _failed(worker.error))

    def _make_model(self, job):
        r, d = job["req"], job["dir"]
        res = int(r.get("res") or self.default_res)
        seed = int(r.get("seed", 42))
        out = self.trellis.run(d, os.path.join(d, "input.png"), res=res, seed=seed, faces=int(r["faces"] if r.get("faces") is not None else self.faces),
                              skin=r.get("skin", True))
        job["result"] = out
        stats = {"raw faces": out["raw"].get("faces"), "game faces": out["game"].get("faces"),
                 "game glb": f"{out['game'].get('file_mb')} MB", "textures": ",".join(out["game"].get("textures", [])),
                 "res / seed": f"{res} / {seed}", "generate": f"{out['generate_s']} s on GPU {out['gpu']} ({out['mode']})"}
        render_preview.render_sheet(os.path.join(d, "model_game.glb"), os.path.join(d, "sheet.png"),
                                    input_image=Image.open(os.path.join(d, "input.png")),
                                    title=f"{job['name']}  ({job['id']})", stats=stats)
        if r.get("rig") and self.rig:
            child = self.submit({"kind": "rig", "name": job["name"], "model_path": os.path.join(d, "model_game.glb"),
                                 "image_path": os.path.join(d, "input.png"), "parent": job["id"]}, source=job["source"])
            job["children"].append(child["id"])

    def _make_rig(self, job):
        d = job["dir"]
        out = self.rig.run(d, os.path.join(d, "input.glb"), fingers=bool(job["req"].get("fingers")),
                           free_orientation=bool(job["req"].get("free_orientation")))
        job["result"] = {k: v for k, v in out.items() if k != "segments"}
        image = os.path.join(d, "input.png")
        stats = {"bones": out["bones"], "rigged glb": f"{out['file_mb']} MB", "rig": f"{out['rig_s']} s",
                 "root": out["names"][0] if out["names"] else "-"}
        render_preview.render_sheet(os.path.join(d, "model_rigged.glb"), os.path.join(d, "sheet.png"),
                                    input_image=Image.open(image) if os.path.exists(image) else None,
                                    title=f"{job['name']} rigged  ({job['id']})", stats=stats, segments=out["segments"])

    def health(self):
        return {"ok": True, "3d": bool(self.trellis and self.trellis.ready), "rig": bool(self.rig and self.rig.ready)}

    def _routes(self):
        app, board = self.board.app, self.board

        @app.get("/health")
        def health():
            return self.health()

        @app.post("/jobs")
        async def post_job(request: Request, image: UploadFile | None = File(None)):
            if request.headers.get("content-type", "").startswith("application/json"):
                req, upload = await request.json(), None
            else:
                req = parse_form(await request.form(), ints=("res", "faces"), bools=("redirect", "rig", "fingers", "skin", "free_orientation"))
                upload = await image.read() if image is not None and image.filename else None
            try:
                job = self.submit(req, upload=upload)
            except ValueError as e:
                raise HTTPException(400, str(e))
            if req.get("redirect"):
                return RedirectResponse(f"/jobs/{job['id']}/view", status_code=303)
            return {"id": job["id"], "status_url": f"/jobs/{job['id']}", "view_url": f"/jobs/{job['id']}/view"}

        @app.get("/", response_class=HTMLResponse)
        def index():
            form = f"""<form class=card action="/jobs" method="post" enctype="multipart/form-data">
<input type=hidden name=redirect value=true>
<b>Kind</b> <select name=kind><option value=3d>3D from image</option><option value=rig>rig a model</option></select>
<b>Name</b> <input name=name> <b>Seed</b> <input name=seed size=8><br>
<b>Image</b> <input type=file name=image accept="image/*"> or URL <input name=image_url size=40>
<label><input type=checkbox name=rig value=true checked> rig after 3D</label><br>
<b>Model to rig (URL)</b> <input name=model_url size=40>
<b>Res</b> <select name=res><option>1024</option><option>512</option></select>
<b>Faces</b> <input name=faces value={self.faces} size=6> <button>Submit</button></form>"""
            caps = " &nbsp; ".join(f"{k}: {'on' if v else 'off'}" for k, v in (("3D", self.trellis), ("rig", self.rig)))
            return board.page("Asset Factory", f"<h2>Asset Factory</h2><p>{caps}</p>{form}{board.job_table()}")

        @app.get("/jobs/{jid}/view", response_class=HTMLResponse)
        def view(jid: str):
            j = board.get(jid)
            extra = ""
            if os.path.exists(os.path.join(j["dir"], "sheet.png")):
                extra += f"<div class=card><img src='/jobs/{jid}/files/sheet.png'></div>"
            if j["kind"] == "3d" and j["status"] == "done":
                extra += f"<p><a href='/jobs/{jid}/files/model_game.glb'>game GLB</a> &nbsp; <a href='/jobs/{jid}/files/model_raw.glb'>raw GLB</a></p>"
            if j["kind"] == "rig" and j["status"] == "done":
                extra += f"<p><a href='/jobs/{jid}/files/model_rigged.glb'>rigged GLB</a></p>"
            extra += "".join(f"<p>{board.jobs[c]['kind']}: <a href='/jobs/{c}/view'>{c}</a> ({board.jobs[c]['status']})</p>"
                             for c in j.get("children", []))
            return board.job_page(jid, extra)


def _input(req, upload, what):
    if upload is not None:
        return upload
    if req.get(f"{what}_b64"):
        return base64.b64decode(req[f"{what}_b64"].split(",")[-1])
    if req.get(f"{what}_url"):
        return common.fetch(req[f"{what}_url"])
    if req.get(f"{what}_path"):
        return open(req[f"{what}_path"], "rb").read()
    raise ValueError(f"this job needs a {what} (upload, {what}_b64, {what}_url or {what}_path)")


def _failed(error):
    def fail(job):
        raise RuntimeError(f"model failed to load: {error}")
    return fail


def _background(worker, fn, label):
    def run():
        try:
            fn()
        except Exception as e:
            worker.error = f"{label}: {e!r}"
            print(f"{label} failed: {e!r}\n{traceback.format_exc()[-1500:]}")
    t = threading.Thread(target=run, daemon=True)
    t.start()
    return t


def launch(rt, enable_3d=True, enable_rig=False, quant="q8", default_res=1024, faces=50000, use_server=True,
           hf_token=None):
    os.environ["HF_XET_HIGH_PERFORMANCE"] = "1"
    trellis = rig = None
    if enable_3d:
        from trellis_worker import TrellisWorker
        trellis = TrellisWorker(rt.base, quant=quant, gpus=list(range(len(rt.gpus))), use_server=use_server,
                                default_res=default_res)
    if enable_rig:
        from rig_worker import RigWorker
        rig = RigWorker(rt.base, gpu=len(rt.gpus) - 1)
    loaders = []
    if trellis:
        trellis.start_weight_download()
        loaders.append(_background(trellis, lambda: trellis.setup(rt.caps), "3D setup"))
    if rig:
        loaders.append(_background(rig, lambda: rig.setup(hf_token=hf_token), "rigging"))
    factory = AssetFactory(os.path.join(rt.work, "jobs"), trellis, rig, default_res, faces)
    link = factory.board.serve(PORT, rt.base)
    print("Asset Factory:", link, "\n(jobs wait until the models finish loading)")
    for t in loaders:
        t.join()
    print("Ready:", factory.health())
    return factory
