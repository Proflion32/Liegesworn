# Asset and Music Factory

| Notebook | Makes | Runs on |
|---|---|---|
| `asset_factory.ipynb` | Concept art (FLUX.2 klein), game-ready 3D models (TRELLIS.2) and rigged humanoids (Make-It-Animatable) | Kaggle GPU T4 x2, or Colab T4 |
| `music_factory.ipynb` | Soundtrack (ACE-Step 1.5) | Kaggle or Colab, one T4 |

Build them with `python tools/asset-factory/build_notebooks.py`; they land in `tools/asset-factory/dist/`
and carry the code they need from `src/`.

## Run
- Kaggle: Create -> New Notebook -> File -> Import Notebook. Settings: Accelerator GPU T4 x2, Internet on.
- Colab: File -> Upload notebook. Runtime -> Change runtime type -> T4 GPU.

Run all. The cell that starts the factory prints the page link; jobs queue until the models finish loading.
The last cell stops the session after `IDLE_STOP_MIN` idle minutes.

Rigging needs an `HF_TOKEN` secret from an account that accepted the terms at
huggingface.co/datasets/jasongzy/Mixamo.

Character and unit pipelines rig automatically: the rigged model is a T-pose GLB with a Mixamo-standard skeleton,
which Godot retargets animations onto. Set `ENABLE_RIG = False` to skip it.
