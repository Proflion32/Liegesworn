import argparse
import json
import os
import sys

import torch
from kimodo import load_model
from kimodo.exports.bvh import save_motion_bvh
from kimodo.exports.motion_io import save_kimodo_npz
from kimodo.skeleton import SOMASkeleton30, global_rots_to_local_rots
from kimodo.tools import seed_everything

TAG = "@@"
DEVICE = "cuda:0"


def reply(**msg):
    print(TAG + json.dumps(msg), flush=True)


def generate(model, skeleton, req):
    seed_everything(int(req["seed"]))
    out = model([req["prompt"]], [int(float(req["duration"]) * model.fps)], num_denoising_steps=int(req["steps"]),
                num_samples=int(req["samples"]), multi_prompt=True, post_processing=True, return_numpy=True)
    n = int(out["posed_joints"].shape[0])
    files = []
    for i in range(n):
        stem = os.path.join(req["dir"], f"motion_{i:02d}")
        save_kimodo_npz(stem + ".npz", {k: v[i] if getattr(v, "ndim", 0) and v.shape[0] == n else v for k, v in out.items()})
        joints = torch.from_numpy(out["posed_joints"][i]).to(DEVICE)
        rots = global_rots_to_local_rots(torch.from_numpy(out["global_rot_mats"][i]).to(DEVICE), skeleton)
        save_motion_bvh(stem + ".bvh", rots, joints[:, skeleton.root_idx, :], skeleton=skeleton, fps=model.fps,
                        standard_tpose=True)
        files += [os.path.basename(stem) + ".bvh", os.path.basename(stem) + ".npz"]
    return files


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--model", required=True)
    model = load_model(p.parse_args().model, device=DEVICE)
    skeleton = model.skeleton
    if isinstance(skeleton, SOMASkeleton30):
        skeleton = skeleton.somaskel77.to(DEVICE)
    reply(ready=True, fps=model.fps)
    for line in sys.stdin:
        req = json.loads(line)
        try:
            reply(ok=True, files=generate(model, skeleton, req))
        except Exception as e:
            reply(ok=False, error=repr(e))


if __name__ == "__main__":
    main()
