import os
import sys

import nbformat as nbf

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "src")
CODE_DIR = "/tmp/factory-src"

SETUP = '''import sys
sys.path.insert(0, "{code}")
%pip -q install {packages}'''

META = {"kernelspec": {"name": "python3", "display_name": "Python 3", "language": "python"},
        "language_info": {"name": "python"}, "accelerator": "GPU", "colab": {"gpuType": "T4", "provenance": []},
        "kaggle": {"accelerator": "nvidiaTeslaT4", "isInternetEnabled": True, "isGpuEnabled": True}}

NOTEBOOKS = {
    "model_factory.ipynb": {
        "title": "Liegesworn 3D Model Factory",
        "settings": "QUANT = \"q8\"\nDEFAULT_RES = 1024\nFACE_BUDGET = 50000\nIDLE_STOP_MIN = 30\nMAX_HOURS = 6",
        "modules": ["common", "jobboard", "factory_api", "trellis_worker", "rebake", "render_preview"],
        "packages": "fastapi uvicorn python-multipart trimesh moderngl xatlas pymeshlab scipy",
        "run": "import common, factory_api\n\nrt = common.Runtime.detect()\n"
               "factory = factory_api.launch(rt, quant=QUANT, default_res=DEFAULT_RES, faces=FACE_BUDGET)",
    },
    "rig_factory.ipynb": {
        "title": "Liegesworn Rig Factory",
        "settings": "IDLE_STOP_MIN = 30\nMAX_HOURS = 6",
        "modules": ["common", "jobboard", "factory_api", "rig_worker", "mia_runner", "render_preview"],
        "packages": "fastapi uvicorn python-multipart trimesh moderngl",
        "run": "import common, factory_api\n\nrt = common.Runtime.detect()\n"
               "factory = factory_api.launch(rt, enable_3d=False, enable_rig=True, hf_token=common.hf_token())",
    },
    "motion_factory.ipynb": {
        "title": "Liegesworn Motion Factory",
        "settings": "LLAMA = \"NousResearch/Meta-Llama-3-8B-Instruct\"\nIDLE_STOP_MIN = 30\nMAX_HOURS = 6",
        "modules": ["common", "jobboard", "factory_api", "motion_worker", "motion_runner", "render_preview"],
        "packages": "fastapi uvicorn python-multipart trimesh moderngl",
        "run": "import common, factory_api\n\nrt = common.Runtime.detect()\n"
               "factory = factory_api.launch(rt, enable_3d=False, enable_motion=True, hf_token=common.hf_token(), llama=LLAMA)",
    },
    "music_factory.ipynb": {
        "title": "Liegesworn Music Factory",
        "settings": "DIT_MODEL = \"acestep-v15-turbo\"\nLM_MODEL = \"acestep-5Hz-lm-1.7B\"\nLM_BACKEND = \"pt\"\n"
                    "IDLE_STOP_MIN = 30\nMAX_HOURS = 6",
        "modules": ["common", "jobboard", "music_api"],
        "packages": "fastapi uvicorn python-multipart",
        "run": "import common, music_api\n\nrt = common.Runtime.detect()\n"
               "factory = music_api.launch(rt, DIT_MODEL, LM_MODEL, LM_BACKEND)",
    },
}


def source_cells(modules):
    cells = [nbf.v4.new_code_cell(f"import os\nos.makedirs(\"{CODE_DIR}\", exist_ok=True)")]
    for m in modules:
        body = open(os.path.join(SRC, m + ".py")).read().rstrip("\n")
        cells.append(nbf.v4.new_code_cell(f"%%writefile {CODE_DIR}/{m}.py\n{body}", metadata={"jupyter": {"source_hidden": True}}))
    return cells


def build(out_dir):
    os.makedirs(out_dir, exist_ok=True)
    for fname, nb_def in NOTEBOOKS.items():
        nb = nbf.v4.new_notebook()
        nb.metadata.update(META)
        nb.cells = [nbf.v4.new_markdown_cell(
                        f"# {nb_def['title']}\nGPU T4 (x2 on Kaggle), Internet on, then Run all. "
                        "The page link is printed under the cell that starts the factory. Setup: `tools/asset-factory/SETUP.md`."),
                    nbf.v4.new_code_cell(nb_def["settings"]),
                    *source_cells(nb_def["modules"]),
                    nbf.v4.new_code_cell(SETUP.format(code=CODE_DIR, packages=nb_def["packages"])),
                    nbf.v4.new_code_cell(nb_def["run"]),
                    nbf.v4.new_code_cell("common.keep_alive(factory.board, IDLE_STOP_MIN, MAX_HOURS, rt.colab)")]
        for i, cell in enumerate(nb.cells):
            cell.id = f"cell-{i}"
        nbf.write(nb, os.path.join(out_dir, fname))
        print(os.path.join(out_dir, fname))


if __name__ == "__main__":
    build(sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "dist"))
