import io
import threading
import time

import common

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
                 "facing the viewer, whole figure visible from head to feet, single character centred, plain white background, no shadow, no text",
    "unit": "full body army unit concept, standing pose, arms slightly away from the body, facing the viewer, whole figure visible, "
            "single unit centred, plain white background, no shadow, no text",
    "creature": "full body creature concept, standing pose, three-quarter front view, whole body visible, single creature centred, "
                "plain white background, no shadow, no text",
    "building": "single fantasy building, three-quarter view from slightly above, whole structure visible, isolated, "
                "plain white background, no ground, no text",
    "prop": "single game prop, three-quarter view, whole object visible, isolated, plain white background, no shadow, no text",
    "none": "",
}


class ImageWorker:
    def __init__(self, gpu=0, log=print):
        self.gpu, self.log = gpu, log
        self.pipe = None
        self.dtype_name = ""
        self.lock = threading.Lock()
        self.ready = False

    def setup(self, model_id="black-forest-labs/FLUX.2-klein-4B", hf_token=None):
        import torch
        from diffusers import Flux2KleinPipeline
        t0 = time.time()
        bf16_ok = torch.cuda.is_available() and torch.cuda.is_bf16_supported(including_emulation=False)
        dtype = torch.bfloat16 if bf16_ok else torch.float16
        self.dtype_name = "bfloat16" if bf16_ok else "float16"
        last = None
        for mid in (model_id, "unsloth/FLUX.2-klein-4B"):
            try:
                self.pipe = Flux2KleinPipeline.from_pretrained(mid, torch_dtype=dtype, token=hf_token or None)
                self.model_id = mid
                break
            except Exception as e:
                last = e
                self.log(f"image: could not load {mid}: {str(e)[:200]}")
        if self.pipe is None:
            raise RuntimeError(f"could not load FLUX.2 klein: {last}")
        self.pipe.enable_model_cpu_offload(gpu_id=self.gpu)
        self.ready = True
        self.log(f"image: {self.model_id} loaded as {self.dtype_name} on GPU {self.gpu} in {time.time() - t0:.0f}s")

    def build_prompt(self, prompt, preset="character", style=True, faction=""):
        parts = [prompt.strip()]
        if FACTION_STYLES.get(faction):
            parts.append(FACTION_STYLES[faction])
        if PRESETS.get(preset):
            parts.append(PRESETS[preset])
        if style:
            parts.append(HOUSE_STYLE)
        return ", ".join(p for p in parts if p)

    def run(self, prompt, preset="character", count=1, seed=None, width=1024, height=1024, steps=4,
            refs=(), style=True, faction=""):
        import numpy as np
        import torch
        from PIL import Image
        full = self.build_prompt(prompt, preset, style, faction)
        ref_imgs = [Image.open(io.BytesIO(common.fetch(u))).convert("RGB") for u in refs or ()]
        seed = int(seed) if seed not in (None, "", -1) else int(time.time()) % 2_000_000_000
        images, notes = [], []
        with self.lock:
            t0 = time.time()
            for i in range(int(count)):
                kw = dict(prompt=full, height=int(height), width=int(width), guidance_scale=1.0,
                          num_inference_steps=int(steps), generator=torch.Generator(device="cpu").manual_seed(seed + i))
                if ref_imgs:
                    kw["image"] = ref_imgs if len(ref_imgs) > 1 else ref_imgs[0]
                img = self.pipe(**kw).images[0]
                a = np.asarray(img)
                if a.max() < 8:
                    notes.append(f"image {i} came out black (numeric overflow in {self.dtype_name})")
                images.append(img)
            secs = time.time() - t0
        return images, full, {"seed": seed, "seconds": round(secs, 1), "dtype": self.dtype_name,
                              "model": getattr(self, "model_id", ""), "notes": notes, "refs": list(refs or ())}
