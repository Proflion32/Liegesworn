# Asset and Music Factory

| Notebook | Makes | Runs on |
|---|---|---|
| `asset_factory.ipynb` | Concept art (FLUX.2 klein), game-ready 3D models (TRELLIS.2) and rigged humanoids (Make-It-Animatable) | Kaggle GPU T4 x2, or Colab T4 |
| `music_factory.ipynb` | Soundtrack (ACE-Step 1.5) | Kaggle or Colab, one T4 |

Run each in its own session. The notebooks clone this repo and load the code from `src/`, so changes pushed here apply on the next run.

## Open
- Kaggle: Create -> New Notebook -> File -> Import Notebook. Settings: Accelerator GPU T4 x2, Internet on.
- Colab: File -> Upload notebook. Runtime -> Change runtime type -> T4 GPU.

## Secrets
| Secret | Value |
|---|---|
| `GITHUB_REPO` | `Proflion32/Liegesworn` |
| `GITHUB_TOKEN` | Fine-grained token with access to this repo only and Contents: Read and write |
| `HF_TOKEN` | Hugging Face read token. Needed for rigging: accept the terms at huggingface.co/datasets/jasongzy/Mixamo with the same account |

- Kaggle: Add-ons -> Secrets, add each and attach it to the notebook.
- Colab: key icon in the sidebar, add each and turn on notebook access.

## Run
Run all. The page link is printed by the third cell; jobs queue until the models finish loading.
The last cell keeps the session alive and stops it after `IDLE_STOP_MIN` idle minutes.

## Output
Branch `assets-inbox`, folder `assets/`: `images/`, `3d/`, `rigged/` and `music/`, each as `<name>/<job>/`.
Jobs can be queued by adding JSON files under `assets/queue/<image|3d|pipeline|rig|music>/` on that branch.

Character and unit pipelines rig automatically: the rigged model is a T-pose GLB with a Mixamo-standard skeleton,
which Godot retargets animations onto. Set `ENABLE_RIG = False` to skip it.
