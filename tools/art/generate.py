import argparse
import base64
import io
import json
import os
import random
import time

import numpy as np
import requests
from PIL import Image, ImageDraw

from smooth import smooth

API = "https://api.cloudflare.com/client/v4/accounts/{account}/ai/run/@cf/black-forest-labs/{model}"


class Rejected(Exception):
    pass


def account_for(token):
    r = requests.get("https://api.cloudflare.com/client/v4/accounts", headers={"Authorization": f"Bearer {token}"}, timeout=30)
    accounts = r.json().get("result") or []
    return accounts[0]["id"] if accounts else None


class Accounts:
    def __init__(self, env, slots=5):
        self.pairs = []
        for i in range(1, slots + 1):
            token = env.get(f"CF_API_TOKEN_{i}")
            if not token:
                continue
            account = env.get(f"CF_ACCOUNT_ID_{i}") or account_for(token)
            if account:
                self.pairs.append((account, token))
            else:
                print(f"CF_API_TOKEN_{i}: cannot find its account, add CF_ACCOUNT_ID_{i}")
        if not self.pairs:
            raise SystemExit("No usable Cloudflare account: add CF_ACCOUNT_ID_<n> next to each CF_API_TOKEN_<n>")
        self.i = 0

    def generate(self, model, prompt, width, height, seed, refs=()):
        tried = 0
        while tried < len(self.pairs):
            account, token = self.pairs[self.i]
            fields = {"prompt": (None, prompt), "width": (None, str(width)), "height": (None, str(height)),
                      "seed": (None, str(seed))}
            fields.update({f"input_image_{i}": (f"ref{i}.png", ref, "image/png") for i, ref in enumerate(refs)})
            r = requests.post(API.format(account=account, model=model), files=fields,
                              headers={"Authorization": f"Bearer {token}"}, timeout=180)
            if r.status_code == 200:
                return _decode(r)
            if r.status_code in (429, 401, 403) or "neuron" in r.text.lower() or "limit" in r.text.lower():
                print(f"account {self.i + 1}: {r.status_code} {r.text[:160]}")
                self.i = (self.i + 1) % len(self.pairs)
                tried += 1
                continue
            raise Rejected(f"{r.status_code}: {r.text[:300]}")
        raise RuntimeError("every Cloudflare account is out of quota or rejected the request")


def _decode(r):
    if r.headers.get("content-type", "").startswith("image/"):
        data = r.content
    else:
        body = r.json()
        result = body.get("result", body)
        data = base64.b64decode(result["image"])
    return Image.open(io.BytesIO(data)).convert("RGB")


def load_ref(path, limit=511):
    im = Image.open(path).convert("RGB")
    im.thumbnail((limit, limit))
    buf = io.BytesIO()
    im.save(buf, "PNG")
    return buf.getvalue()


def contact_sheet(images, title, tile=384):
    cols = min(4, len(images))
    rows = -(-len(images) // cols)
    sheet = Image.new("RGB", (cols * tile, rows * tile + 30), (24, 24, 28))
    ImageDraw.Draw(sheet).text((8, 8), title, fill=(140, 200, 255))
    for i, im in enumerate(images):
        t = im.copy()
        t.thumbnail((tile, tile))
        sheet.paste(t, ((i % cols) * tile, (i // cols) * tile + 30))
    return sheet


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--requests", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--model", default="flux-2-klein-4b")
    args = parser.parse_args()
    accounts = Accounts(os.environ)
    stamp = time.strftime("%m%d-%H%M%S")
    for req in json.loads(args.requests):
        name = req["name"]
        folder = os.path.join(args.out, name, stamp)
        os.makedirs(folder, exist_ok=True)
        prompt = req["prompt"]
        base_seed = int(req.get("seed", random.randrange(2_000_000_000)))
        refs = [load_ref(os.path.join(args.out, r)) for r in req.get("refs", [])][:4]
        images, seeds, errors = [], [], []
        for k in range(int(req.get("count", 1))):
            seed = base_seed + k
            try:
                im = accounts.generate(args.model, prompt, int(req.get("width", 1024)), int(req.get("height", 1024)), seed,
                                        refs)
            except Rejected as e:
                errors.append(f"seed {seed}: {e}")
                continue
            if req.get("smooth"):
                im = Image.fromarray(smooth(np.asarray(im.convert("RGB"))))
            im.save(os.path.join(folder, f"image_{len(images)}.png"))
            images.append(im)
            seeds.append(seed)
        if images:
            contact_sheet(images, f"{name}  -  {req['prompt'][:90]}").save(os.path.join(folder, "sheet.png"))
        with open(os.path.join(folder, "request.json"), "w") as f:
            json.dump({**req, "model": args.model, "seeds": seeds, "errors": errors}, f, indent=2)
        print(f"{name}: {len(images)} image(s), {len(errors)} rejected -> {folder}")


if __name__ == "__main__":
    main()
