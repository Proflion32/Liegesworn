# Asset and Music Factory

| Notebook | Makes | Runs on |
|---|---|---|
| `asset_factory.ipynb` | Concept art (FLUX.2 klein), game-ready 3D models (TRELLIS.2) and rigged humanoids (Make-It-Animatable) | Kaggle GPU T4 x2, or Colab T4 |
| `music_factory.ipynb` | Soundtrack (ACE-Step 1.5) | Kaggle or Colab, one T4 |

Build them with `python tools/asset-factory/build_notebooks.py`; they land in `tools/asset-factory/dist/`.
Each notebook carries the code from `src/`, so it runs without access to this repo.

## Open
- Kaggle: Create -> New Notebook -> File -> Import Notebook. Settings: Accelerator GPU T4 x2, Internet on.
- Colab: File -> Upload notebook. Runtime -> Change runtime type -> T4 GPU.

## Run
Run all. The cell that starts the factory prints the page link; jobs queue until the models finish loading.
The last cell keeps the session alive and stops it after `IDLE_STOP_MIN` idle minutes.

## Optional secrets
| Secret | Enables |
|---|---|
| `HF_TOKEN` | Rigging. Accept the terms at huggingface.co/datasets/jasongzy/Mixamo with the same account |
| `GITHUB_REPO`, `GITHUB_TOKEN` | Pushing results to the `assets-inbox` branch and taking queued requests from it. Token: fine-grained, this repo only, Contents read and write |

## Output
With GitHub enabled, results land on `assets-inbox` under `assets/`: `images/`, `3d/`, `rigged/` and `music/`,
each as `<name>/<job>/`. Requests can be queued as JSON under `assets/queue/<image|3d|pipeline|rig|music>/`.

Character and unit pipelines rig automatically: the rigged model is a T-pose GLB with a Mixamo-standard skeleton,
which Godot retargets animations onto. Set `ENABLE_RIG = False` to skip it.
