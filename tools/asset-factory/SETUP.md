# Factories

| Notebook | Makes | Runs on |
|---|---|---|
| `model_factory.ipynb` | Game-ready 3D models from images (TRELLIS.2) | Kaggle GPU T4 x2, or Colab T4 |
| `rig_factory.ipynb` | Rigged humanoids from models (Make-It-Animatable) | Kaggle or Colab, one T4 |
| `motion_factory.ipynb` | Animations from text (NVIDIA Kimodo) | Kaggle or Colab, one T4, about 30 GB RAM |
| `music_factory.ipynb` | Soundtrack (ACE-Step 1.5) | Kaggle or Colab, one T4 |

Build them with `python tools/asset-factory/build_notebooks.py`; they land in `tools/asset-factory/dist/`
and carry the code they need from `src/`.

## Run
- Kaggle: Create -> New Notebook -> File -> Import Notebook. Settings: Accelerator GPU T4, Internet on.
- Colab: File -> Upload notebook. Runtime -> Change runtime type -> T4 GPU.

Run all. The cell that starts the factory prints the page link; jobs queue until the models finish loading.
The last cell stops the session after `IDLE_STOP_MIN` idle minutes.

The link comes from ngrok when an `NGROK_TOKEN` secret (or `NGROK_TOKEN_1` to `_5`) is set, trying each token
in turn; without one it falls back to a Cloudflare quick tunnel, which Kaggle's shared addresses often get
rate-limited on. Each free ngrok account runs one tunnel at a time, so two factories at once need two tokens.

The rig factory needs an `HF_TOKEN` secret from an account that accepted the terms at
huggingface.co/datasets/jasongzy/Mixamo. It outputs a T-pose GLB with a Mixamo-standard skeleton,
which Godot retargets animations onto.

The motion factory's text encoder is built on Llama-3-8B-Instruct. `LLAMA` in its settings names where to get it:
the default is NousResearch's ungated copy; `meta-llama/Meta-Llama-3-8B-Instruct` is Meta's own, which needs an
`HF_TOKEN` from an account granted access. Both are under Meta's Llama 3 licence. The encoder runs on the
CPU in bfloat16 (about 16 GB of RAM) so the T4 only holds the motion model. Each job is a prompt and a duration
and returns BVH and NPZ clips on Kimodo's SOMA skeleton, with a standard T-pose rest.

## Concept art
Images come from the `art` GitHub Actions workflow (FLUX.2 klein on Cloudflare Workers AI), which commits them
to the `art` branch. It needs repository secrets `CF_API_TOKEN_1` and `CF_ACCOUNT_ID_1`, and optionally `_2` to `_5` for
more Cloudflare accounts, which are used in turn as their daily allowance runs out. Workers AI tokens usually
cannot look up their own account, so set the account ID next to each token.

    gh workflow run art.yml -f requests='[{"name": "knight", "prompt": "...", "count": 4}]'

Each prompt is sent as written. `refs` takes up to four earlier images from the art branch
(`"<name>/<run>/image_0.png"`) as style and design references. `"smooth": true` flattens fur, grain and
reflections inside the character's outline so the image converts to 3D cleanly; `tools/art/smooth.py` does the
same for existing images. Banners skip TRELLIS: `tools/art/banner.py` cuts the flat banner art out of its
background and maps it onto a double-sided panel GLB. Bows come from `tools/art/bow.py`, which builds the limb,
grip, tips and string from a colour scheme, since image models draw bows badly.

## Moving files
The `courier` workflow carries files between the repo and a running factory, using the factory link:

    send     art branch images -> factory jobs    payload: [{"file": "<name>/<run>/image_0.png", "kind": "3d", "name": "<name>"}]
    collect  finished jobs -> assets branch       payload: ["<job id>", ...]


## Kaggle from GitHub
The `kaggle` workflow starts a factory on a Kaggle account without opening Kaggle. It needs repository secrets
`KAGGLE_API_TOKEN_<n>` (Kaggle Settings -> API Tokens) and `NGROK_API_KEY_<n>` (ngrok dashboard -> API Keys) for
each ngrok account. The notebook on Kaggle keeps its own `HF_TOKEN` and `NGROK_TOKEN_<n>` in Kaggle Secrets.

    gh workflow run kaggle.yml -f action=push -f account=1 -f notebook=model
    gh workflow run kaggle.yml -f action=links -f pubkey="$(base64 -w0 key.pub)"

`push` rebuilds the notebook and runs it as a new version of the account's existing factory notebook. The factory
tags its ngrok tunnel with its page token, so `links` can rebuild each live link from the ngrok API; links are
sealed with the given public key so they never appear in the logs.
