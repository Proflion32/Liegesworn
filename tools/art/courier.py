import argparse
import json
import os
from urllib.parse import parse_qs, urlsplit

import requests

FILES = {"3d": ["input.png", "sheet.png", "model_game.glb"], "rig": ["sheet.png", "model_rigged.glb"]}


class Factory:
    def __init__(self, link):
        parts = urlsplit(link)
        self.base = f"{parts.scheme}://{parts.netloc}"
        self.headers = {"x-token": parse_qs(parts.query)["token"][0], "ngrok-skip-browser-warning": "1"}

    def get(self, path, **kw):
        r = requests.get(self.base + path, headers=self.headers, timeout=300, **kw)
        r.raise_for_status()
        return r

    def post(self, path):
        r = requests.post(self.base + path, headers=self.headers, timeout=60)
        r.raise_for_status()
        return r

    def submit(self, path, fields):
        if path is None:
            r = requests.post(self.base + "/jobs", headers=self.headers, json=fields, timeout=120)
            r.raise_for_status()
            return r.json()["id"]
        with open(path, "rb") as f:
            r = requests.post(self.base + "/jobs", headers=self.headers, data=fields,
                              files={"image": (os.path.basename(path), f)}, timeout=120)
        r.raise_for_status()
        return r.json()["id"]


def send(factory, items, root):
    for item in items:
        if "file" not in item:
            print(item["name"], "->", factory.submit(None, item))
            continue
        fields = {k: str(v) for k, v in item.items() if k != "file"}
        print(item["file"], "->", factory.submit(os.path.join(root, item["file"]), fields))


def collect(factory, job_ids, out):
    for jid in job_ids:
        job = factory.get(f"/jobs/{jid}").json()
        if job["status"] != "done":
            print(jid, job["status"], (job.get("error") or "")[:300])
        if job["kind"] == "motion":
            names = (job.get("result") or {}).get("files", [])
        else:
            names = FILES.get(job["kind"]) or [t["file"] for t in job.get("tracks", [])]
        folder = os.path.join(out, job["kind"], job["name"], jid)
        os.makedirs(folder, exist_ok=True)
        saved = 0
        for name in names:
            r = requests.get(f"{factory.base}/jobs/{jid}/files/{name}", headers=factory.headers, timeout=300)
            if r.ok:
                with open(os.path.join(folder, name), "wb") as f:
                    f.write(r.content)
                saved += 1
        if not saved:
            os.rmdir(folder)
            continue
        with open(os.path.join(folder, "job.json"), "w") as f:
            json.dump(job, f, indent=2)
        print(jid, "->", folder)


def status(factory):
    print("health", factory.get("/health").json())
    for job in factory.get("/jobs").json():
        error = job.get("error") or ""
        print(job["id"], job["name"], job["status"], error if len(error) <= 600 else error[:150] + " ... " + error[-450:])


def stop(factory):
    print(factory.post("/stop").json())


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["send", "collect", "status", "stop"])
    parser.add_argument("--factory", required=True)
    parser.add_argument("--payload", default="[]")
    parser.add_argument("--root", default="art")
    parser.add_argument("--out", default="assets")
    args = parser.parse_args()
    factory = Factory(args.factory)
    payload = json.loads(args.payload)
    if args.action == "send":
        send(factory, payload, args.root)
    elif args.action == "status":
        status(factory)
    elif args.action == "stop":
        stop(factory)
    else:
        collect(factory, payload, args.out)


if __name__ == "__main__":
    main()
