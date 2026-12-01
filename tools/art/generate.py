import argparse
import base64
import io
import json
import os
import random
import time

import requests
from PIL import Image, ImageDraw

HOUSE_STYLE = ("original high-fantasy strategy game art, polished stylised 3D game model, heroic proportions with "
               "slightly oversized shoulders, hands and weapons, bold readable silhouette, hand-painted textures with "
               "crisp painted highlights, rich materials of worn steel, leather, cloth, bone and carved wood, "
               "saturated but natural colours, faint glowing ley-magic accents, soft warm studio lighting, "
               "original design, no logos, no text")

FACTION_STYLES = {
    "bastion": "Bastion Legion style: disciplined human soldiery, polished steel plate with gold trim, deep blue and "
               "white heraldic cloth, lion and tower emblems, clean noble shapes",
    "horde": "Ashen Horde style: savage orc clans, scorched dark iron and rusted plates, ash-grey and ember-orange "
             "colours, furs, hide straps, bone trophies, jagged heavy shapes",
    "covenant": "Pale Covenant style: risen undead, pale bone and tarnished silver, tattered dark violet cloth, "
                "sickly green spectral glow, gaunt elongated shapes",
    "neutral": "neutral wilderness style: weathered natural materials, moss, stone and old timber, earthy colours",
}

PRESETS = {
    "character": "full body character concept, standing in a relaxed A-pose, arms slightly away from the body, "
                 "facing the viewer, whole figure visible from head to feet, single character centred, "
                 "plain white background, no shadow, no text",
    "unit": "full body army unit concept, standing pose, arms slightly away from the body, facing the viewer, "
            "whole figure visible, single unit centred, plain white background, no shadow, no text",
    "creature": "full body creature concept, standing pose, three-quarter front view, whole body visible, "
                "single creature centred, plain white background, no shadow, no text",
    "building": "single fantasy building, three-quarter view from slightly above, whole structure visible, isolated, "
                "plain white background, no ground, no text",
    "prop": "single game prop, three-quarter view, whole object visible, isolated, plain white background, "
            "no shadow, no text",
    "none": "",
}

API = "https://api.cloudflare.com/client/v4/accounts/{account}/ai/run/@cf/black-forest-labs/{model}"


def build_prompt(req):
    parts = [req["prompt"]]
    if req.get("faction") in FACTION_STYLES:
        parts.append(FACTION_STYLES[req["faction"]])
    parts.append(PRESETS.get(req.get("preset", "character"), ""))
    if req.get("style", True):
        parts.append(HOUSE_STYLE)
    return ", ".join(p for p in parts if p)


class Accounts:
    def __init__(self, env, slots=5):
        self.pairs = [(env[f"CF_ACCOUNT_ID_{i}"], env[f"CF_API_TOKEN_{i}"]) for i in range(1, slots + 1)
                      if env.get(f"CF_ACCOUNT_ID_{i}") and env.get(f"CF_API_TOKEN_{i}")]
        if not self.pairs:
            raise SystemExit("Add CF_ACCOUNT_ID_1 and CF_API_TOKEN_1 repository secrets")
        self.i = 0

    def generate(self, model, prompt, width, height, seed):
        tried = 0
        while tried < len(self.pairs):
            account, token = self.pairs[self.i]
            fields = {"prompt": (None, prompt), "width": (None, str(width)), "height": (None, str(height)),
                      "seed": (None, str(seed))}
            r = requests.post(API.format(account=account, model=model), files=fields,
                              headers={"Authorization": f"Bearer {token}"}, timeout=180)
            if r.status_code == 200:
                return _decode(r)
            if r.status_code in (429, 401, 403) or "neuron" in r.text.lower() or "limit" in r.text.lower():
                print(f"account {self.i + 1}: {r.status_code} {r.text[:160]}")
                self.i = (self.i + 1) % len(self.pairs)
                tried += 1
                continue
            raise RuntimeError(f"{r.status_code}: {r.text[:400]}")
        raise RuntimeError("every Cloudflare account is out of quota or rejected the request")


def _decode(r):
    if r.headers.get("content-type", "").startswith("image/"):
        data = r.content
    else:
        body = r.json()
        result = body.get("result", body)
        data = base64.b64decode(result["image"])
    return Image.open(io.BytesIO(data)).convert("RGB")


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
        prompt = build_prompt(req)
        base_seed = int(req.get("seed", random.randrange(2_000_000_000)))
        images, seeds = [], []
        for k in range(int(req.get("count", 1))):
            seed = base_seed + k
            im = accounts.generate(args.model, prompt, int(req.get("width", 1024)), int(req.get("height", 1024)), seed)
            im.save(os.path.join(folder, f"image_{k}.png"))
            images.append(im)
            seeds.append(seed)
        contact_sheet(images, f"{name}  -  {req['prompt'][:90]}").save(os.path.join(folder, "sheet.png"))
        with open(os.path.join(folder, "request.json"), "w") as f:
            json.dump({**req, "model": args.model, "prompt_full": prompt, "seeds": seeds}, f, indent=2)
        print(f"{name}: {len(images)} image(s) -> {folder}")


if __name__ == "__main__":
    main()
