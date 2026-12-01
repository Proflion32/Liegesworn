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
    "asset_factory.ipynb": {
        "title": "Liegesworn Asset Factory",
        "settings": "ENABLE_IMAGE = True\nENABLE_3D = True\nENABLE_RIG = True\nQUANT = \"q8\"\nDEFAULT_RES = 512\n"
                    "FACE_BUDGET = 15000\nIDLE_STOP_MIN = 30\nMAX_HOURS = 6",
        "modules": ["common", "jobboard", "factory_api", "image_worker", "trellis_worker", "rig_worker", "mia_runner",
                    "render_preview"],
        "packages": "fastapi uvicorn python-multipart trimesh moderngl hf_transfer",
        "extra": "\nif ENABLE_IMAGE:\n    %pip -q install git+https://github.com/huggingface/diffusers.git transformers accelerate",
        "run": "import common, factory_api\n\nrt = common.Runtime.detect()\n"
               "factory = factory_api.launch(rt, ENABLE_IMAGE, ENABLE_3D, ENABLE_RIG, QUANT, DEFAULT_RES, FACE_BUDGET,\n"
               "                             hf_token=common.hf_token())",
    },
    "music_factory.ipynb": {
        "title": "Liegesworn Music Factory",
        "settings": "DIT_MODEL = \"acestep-v15-turbo\"\nLM_MODEL = \"acestep-5Hz-lm-1.7B\"\nLM_BACKEND = \"pt\"\n"
                    "IDLE_STOP_MIN = 30\nMAX_HOURS = 6",
        "modules": ["common", "jobboard", "music_api"],
        "packages": "fastapi uvicorn python-multipart",
        "extra": "",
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
                    nbf.v4.new_code_cell(SETUP.format(code=CODE_DIR, packages=nb_def["packages"]) + nb_def["extra"]),
                    nbf.v4.new_code_cell(nb_def["run"]),
                    nbf.v4.new_code_cell("common.keep_alive(factory.board, IDLE_STOP_MIN, MAX_HOURS, rt.colab)")]
        for i, cell in enumerate(nb.cells):
            cell.id = f"cell-{i}"
        nbf.write(nb, os.path.join(out_dir, fname))
        print(os.path.join(out_dir, fname))


if __name__ == "__main__":
    build(sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "dist"))
