import argparse
import os
import shutil
import sys

parser = argparse.ArgumentParser()
parser.add_argument("--repo", required=True)
parser.add_argument("--input", required=True)
parser.add_argument("--output", required=True)
parser.add_argument("--fingers", action="store_true")
parser.add_argument("--free-orientation", action="store_true",
                    help="let the rigger turn the model to face forward from its first guess at the hips")
args = parser.parse_args()

work = os.path.join(os.path.dirname(os.path.abspath(args.output)), "mia")
os.makedirs(work, exist_ok=True)
source = os.path.join(work, "model.glb")
shutil.copy(args.input, source)

sys.path.insert(0, args.repo)
os.chdir(args.repo)
import app
import gradio.helpers
import torch


# Models come upright and facing forward, so only move the hips to the origin. Turning the model by the first
# guess at the hips flips models whose tails sit low behind the legs.
def _hips_to_origin(hips, rightupleg, leftupleg):
    m = torch.eye(4, dtype=hips.dtype, device=hips.device).repeat(hips.shape[0], 1, 1)
    m[:, :3, 3] = -hips
    return m


if not args.free_orientation:
    app.get_hips_transform = _hips_to_origin

gradio.helpers.log_message = lambda message, *_, **__: print(message)
for name in ("state", "output_joints_coarse", "output_normed_input", "output_sample", "output_joints", "output_bw",
             "output_rest_vis", "output_rest_lbs", "output_anim_vis", "output_anim"):
    setattr(app, name, name)
app.init_models()
db = app.DB()
# Models are generated standing in a T-pose, so the mesh is kept exactly as given rather than bent into
# the predicted rest pose, which tears parts that have no bones of their own such as tails.
for _ in app._pipeline(source, no_fingers=not args.fingers, rest_pose_type="T-pose", bw_fix=True,
                       bw_vis_bone="Head", db=db):
    pass
if not db.rest_vis_path or not os.path.exists(db.rest_vis_path):
    raise SystemExit("rigging produced no rest-pose model")
shutil.copy(db.rest_vis_path, args.output)
sys.stdout.flush()
os._exit(0)
