import io
import os
import queue
import threading
import time
import traceback

from fastapi import File, HTTPException, Request, UploadFile
from fastapi.responses import HTMLResponse, RedirectResponse
from PIL import Image, ImageDraw

import common
import render_preview
from image_worker import FACTION_STYLES, PRESETS, ImageWorker
from jobboard import JobBoard, parse_form
from rig_worker import RigWorker
from trellis_worker import TrellisWorker

PORT = 7860
HUMANOID_PRESETS = ("character", "unit")
FOLDERS = {"image": "images", "pipeline": "images", "3d": "3d", "rig": "rigged"}


class AssetFactory:
    def __init__(self, work, sink, image=None, trellis=None, rig=None, default_res=512, faces=15000, keep_raw=False):
        self.image, self.trellis, self.rig = image, trellis, rig
        self.default_res, self.faces, self.keep_raw = default_res, faces, keep_raw
        self.board = JobBoard("Asset Factory", work, sink)
        self.image_q, self.trellis_q, self.rig_q = queue.Queue(), queue.Queue(), queue.Queue()
        if image:
            threading.Thread(target=self._loop, args=(self.image_q, image, self._make_images), daemon=True).start()
        if trellis:
            for _ in trellis.gpus:
                threading.Thread(target=self._loop, args=(self.trellis_q, trellis, self._make_model), daemon=True).start()
        if rig:
            threading.Thread(target=self._loop, args=(self.rig_q, rig, self._make_rig), daemon=True).start()
        self.board.listen(("image", "3d", "pipeline", "rig"), self.submit)
        self._routes()

    def submit(self, req, source="api", upload=None):
        kind = req.get("kind", "3d")
        if kind in ("image", "pipeline") and not self.image:
            raise ValueError("image generation is off in this session")
        if kind in ("3d", "pipeline") and not self.trellis:
            raise ValueError("3D generation is off in this session")
        if kind == "rig" and not self.rig:
            raise ValueError("rigging is off in this session")
        if kind == "3d":
            data = _input(req, upload, "image")
        elif kind == "rig":
            data = _input(req, upload, "model")
        job = self.board.create(req, source, kind, children=[])
        if kind == "3d":
            im = Image.open(io.BytesIO(data))
            im = im.convert("RGBA" if "A" in im.getbands() or im.mode == "P" else "RGB")
            im.save(os.path.join(job["dir"], "input.png"))
            self.trellis_q.put(job)
        elif kind == "rig":
            open(os.path.join(job["dir"], "input.glb"), "wb").write(data)
            if req.get("image_path"):
                Image.open(req["image_path"]).save(os.path.join(job["dir"], "input.png"))
            self.rig_q.put(job)
        else:
            self.image_q.put(job)
        return job

    def _loop(self, q, worker, make):
        while True:
            job = q.get()
            while not worker.ready and not getattr(worker, "error", None):
                time.sleep(2)
            self.board.execute(job, FOLDERS[job["kind"]], make if worker.ready else _failed(worker.error))

    def _make_images(self, job):
        r = job["req"]
        imgs, job["prompt_full"], job["info"] = self.image.run(
            r.get("prompt", ""), preset=r.get("preset", "character"), count=int(r.get("count", 1)), seed=r.get("seed"),
            width=int(r.get("width", 1024)), height=int(r.get("height", 1024)), steps=int(r.get("steps", 4)),
            refs=r.get("refs") or [], style=bool(r.get("style", True)), faction=r.get("faction", ""))
        files = {}
        for i, im in enumerate(imgs):
            im.save(os.path.join(job["dir"], f"image_{i}.png"))
        _contact_sheet(imgs, f"{job['name']}  -  {r.get('prompt', '')[:90]}").save(os.path.join(job["dir"], "sheet.png"))
        job["images"] = [f"image_{i}.png" for i in range(len(imgs))]
        for name in job["images"] + ["sheet.png"]:
            files[name] = open(os.path.join(job["dir"], name), "rb").read()
        if job["kind"] == "pipeline" or r.get("then_3d"):
            for name in job["images"] if r.get("all_3d", True) else job["images"][:1]:
                child = self.submit({"kind": "3d", "name": job["name"], "image_path": os.path.join(job["dir"], name),
                                     "res": r.get("res"), "faces": r.get("faces"), "seed": r.get("seed3d", 42),
                                     "rig": r.get("rig", r.get("preset", "character") in HUMANOID_PRESETS),
                                     "parent": job["id"]}, source=job["source"])
                job["children"].append(child["id"])
        return files

    def _make_model(self, job):
        r, d = job["req"], job["dir"]
        res = int(r.get("res") or self.default_res)
        seed = int(r.get("seed", 42))
        out = self.trellis.run(d, os.path.join(d, "input.png"), res=res, seed=seed, faces=int(r.get("faces") or self.faces))
        job["result"] = out
        stats = {"raw faces": out["raw"].get("faces"), "game faces": out["game"].get("faces"),
                 "game glb": f"{out['game'].get('file_mb')} MB", "textures": ",".join(out["game"].get("textures", [])),
                 "res / seed": f"{res} / {seed}", "generate": f"{out['generate_s']} s on GPU {out['gpu']} ({out['mode']})"}
        render_preview.render_sheet(os.path.join(d, "model_game.glb"), os.path.join(d, "sheet.png"),
                                    input_image=Image.open(os.path.join(d, "input.png")),
                                    title=f"{job['name']}  ({job['id']})", stats=stats)
        names = ["input.png", "sheet.png", "model_game.glb"]
        raw = os.path.join(d, "model_raw.glb")
        if self.keep_raw and os.path.exists(raw) and os.path.getsize(raw) < 40e6:
            names.append("model_raw.glb")
        if r.get("rig") and self.rig:
            child = self.submit({"kind": "rig", "name": job["name"], "model_path": os.path.join(d, "model_game.glb"),
                                 "image_path": os.path.join(d, "input.png"), "parent": job["id"]}, source=job["source"])
            job["children"].append(child["id"])
        return {n: open(os.path.join(d, n), "rb").read() for n in names}

    def _make_rig(self, job):
        d = job["dir"]
        out = self.rig.run(d, os.path.join(d, "input.glb"), fingers=bool(job["req"].get("fingers")))
        job["result"] = {k: v for k, v in out.items() if k != "segments"}
        image = os.path.join(d, "input.png")
        stats = {"bones": out["bones"], "rigged glb": f"{out['file_mb']} MB", "rig": f"{out['rig_s']} s",
                 "root": out["names"][0] if out["names"] else "-"}
        render_preview.render_sheet(os.path.join(d, "model_rigged.glb"), os.path.join(d, "sheet.png"),
                                    input_image=Image.open(image) if os.path.exists(image) else None,
                                    title=f"{job['name']} rigged  ({job['id']})", stats=stats, segments=out["segments"])
        return {n: open(os.path.join(d, n), "rb").read() for n in ("sheet.png", "model_rigged.glb")}

    def health(self):
        return {"ok": True, **{k: bool(w and w.ready) for k, w in (("image", self.image), ("3d", self.trellis), ("rig", self.rig))}}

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
                req = parse_form(await request.form(), ints=("count", "res", "faces", "width", "height", "steps"),
                                 bools=("then_3d", "style", "redirect", "rig", "fingers"))
                if req.get("refs"):
                    req["refs"] = [u.strip() for u in req["refs"].split(",") if u.strip()]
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
            presets = "".join(f"<option>{p}</option>" for p in PRESETS)
            factions = "<option value=''>none</option>" + "".join(f"<option>{f}</option>" for f in FACTION_STYLES)
            form = f"""<form class=card action="/jobs" method="post" enctype="multipart/form-data">
<input type=hidden name=redirect value=true>
<b>Kind</b> <select name=kind><option value=pipeline>prompt -> art -> 3D</option><option value=image>image only</option><option value=3d>3D from image</option><option value=rig>rig a model</option></select>
<b>Name</b> <input name=name><br><b>Prompt</b><br><textarea name=prompt rows=3 cols=90></textarea><br>
<b>Preset</b> <select name=preset>{presets}</select> <b>Faction</b> <select name=faction>{factions}</select>
<b>Count</b> <input name=count value=1 size=2> <b>Seed</b> <input name=seed size=8>
<b>Reference URLs</b> <input name=refs size=40><br>
<b>Image for 3D</b> <input type=file name=image accept="image/*"> or URL <input name=image_url size=40>
<b>Model to rig (URL)</b> <input name=model_url size=40> <label><input type=checkbox name=rig value=true checked> rig humanoids</label><br>
<b>Res</b> <select name=res><option>512</option><option>1024</option></select>
<b>Faces</b> <input name=faces value={self.faces} size=6> <button>Submit</button></form>"""
            caps = " &nbsp; ".join(f"{k}: {'on' if v else 'off'}" for k, v in
                                   (("image", self.image), ("3D", self.trellis), ("rig", self.rig), ("GitHub", board.sink.enabled)))
            return board.page("Asset Factory", f"<h2>Asset Factory</h2><p>{caps}</p>{form}{board.job_table()}"
                                               "<p><a href='/github-log'>GitHub log</a></p>")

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
    if req.get(f"{what}_url"):
        return common.fetch(req[f"{what}_url"])
    if req.get(f"{what}_path"):
        return open(req[f"{what}_path"], "rb").read()
    raise ValueError(f"this job needs a {what} (upload, {what}_url or {what}_path)")


def _contact_sheet(imgs, title, tile=384):
    cols = min(4, len(imgs))
    rows = -(-len(imgs) // cols)
    sheet = Image.new("RGB", (cols * tile, rows * tile + 30), (24, 24, 28))
    ImageDraw.Draw(sheet).text((8, 8), title, fill=(140, 200, 255))
    for i, im in enumerate(imgs):
        t = im.copy()
        t.thumbnail((tile, tile))
        sheet.paste(t, ((i % cols) * tile, (i // cols) * tile + 30))
    return sheet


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


def launch(rt, sink, enable_image=True, enable_3d=True, enable_rig=True, quant="q8", default_res=512, faces=15000,
           use_server=True, keep_raw=False, hf_token=None):
    os.environ["HF_HUB_ENABLE_HF_TRANSFER"] = "1"
    n = len(rt.gpus)
    if enable_image and enable_3d and n >= 2:
        image_gpu, trellis_gpus = 0, list(range(1, n))
    else:
        image_gpu, trellis_gpus = 0, [0]
        use_server = use_server and not (enable_image or enable_rig)
    image = ImageWorker(gpu=image_gpu) if enable_image else None
    trellis = TrellisWorker(rt.base, quant=quant, gpus=trellis_gpus, use_server=use_server,
                            default_res=default_res) if enable_3d else None
    rig = RigWorker(rt.base, gpu=image_gpu) if enable_rig else None
    shared = image.lock if image else rig.lock if rig else None
    if rig and image:
        rig.lock = shared
    if trellis and shared and image_gpu in trellis_gpus:
        trellis.gpu_locks[image_gpu] = shared
    loaders = []
    if trellis:
        trellis.start_weight_download()
        loaders.append(_background(trellis, lambda: trellis.setup(rt.caps), "3D setup"))
    if image:
        loaders.append(_background(image, lambda: image.setup(hf_token=hf_token), "image model"))
    if rig:
        loaders.append(_background(rig, lambda: rig.setup(hf_token=hf_token), "rigging"))
    factory = AssetFactory(os.path.join(rt.work, "jobs"), sink, image, trellis, rig, default_res, faces, keep_raw)
    link = factory.board.serve(PORT, rt.base)
    print(sink.check(), "\n\nAsset Factory:", link, "\n(jobs wait until the models finish loading)")
    for t in loaders:
        t.join()
    print("Ready:", factory.health())
    return factory
