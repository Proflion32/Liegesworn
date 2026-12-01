import os
import sys

import nbformat as nbf

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "src")
CODE_DIR = "/tmp/factory-src"

SETUP = '''import os, sys

def secret(name):
    try:
        if os.path.exists("/kaggle"):
            from kaggle_secrets import UserSecretsClient
            return UserSecretsClient().get_secret(name)
        from google.colab import userdata
        return userdata.get(name)
    except Exception:
        return os.environ.get(name, "")

REPO, TOKEN, HF_TOKEN = secret("GITHUB_REPO"), secret("GITHUB_TOKEN"), secret("HF_TOKEN")
sys.path.insert(0, "{code}")
%pip -q install -r {code}/requirements.txt'''

META = {"kernelspec": {"name": "python3", "display_name": "Python 3", "language": "python"},
        "language_info": {"name": "python"}, "accelerator": "GPU", "colab": {"gpuType": "T4", "provenance": []},
        "kaggle": {"accelerator": "nvidiaTeslaT4", "isInternetEnabled": True, "isGpuEnabled": True}}

NOTEBOOKS = {
    "asset_factory.ipynb": {
        "title": "Liegesworn Asset Factory",
        "settings": "ENABLE_IMAGE = True\nENABLE_3D = True\nENABLE_RIG = True\nQUANT = \"q8\"\nDEFAULT_RES = 512\n"
                    "FACE_BUDGET = 15000\nKEEP_RAW_IN_REPO = False\nIDLE_STOP_MIN = 30\nMAX_HOURS = 6",
        "extra": "\nif ENABLE_IMAGE:\n    %pip -q install git+https://github.com/huggingface/diffusers.git transformers accelerate",
        "run": "import common, factory_api\n\nrt = common.Runtime.detect()\nsink = common.GitHubSink(REPO, TOKEN)\n"
               "factory = factory_api.launch(rt, sink, ENABLE_IMAGE, ENABLE_3D, ENABLE_RIG, QUANT, DEFAULT_RES, FACE_BUDGET,\n"
               "                             keep_raw=KEEP_RAW_IN_REPO, hf_token=HF_TOKEN)",
    },
    "music_factory.ipynb": {
        "title": "Liegesworn Music Factory",
        "settings": "DIT_MODEL = \"acestep-v15-turbo\"\nLM_MODEL = \"acestep-5Hz-lm-1.7B\"\nLM_BACKEND = \"pt\"\n"
                    "IDLE_STOP_MIN = 30\nMAX_HOURS = 6",
        "extra": "",
        "run": "import common, music_api\n\nrt = common.Runtime.detect()\nsink = common.GitHubSink(REPO, TOKEN)\n"
               "factory = music_api.launch(rt, sink, DIT_MODEL, LM_MODEL, LM_BACKEND)",
    },
}


def source_cells():
    files = sorted(f for f in os.listdir(SRC) if f.endswith(".py")) + ["../requirements.txt"]
    cells = []
    for f in files:
        name = os.path.basename(f)
        body = open(os.path.join(SRC, f)).read().rstrip("\n")
        cells.append(nbf.v4.new_code_cell(f"%%writefile {CODE_DIR}/{name}\n{body}", metadata={"jupyter": {"source_hidden": True}}))
    mkdir = nbf.v4.new_code_cell(f"import os\nos.makedirs(\"{CODE_DIR}\", exist_ok=True)")
    return [mkdir] + cells


def build(out_dir):
    os.makedirs(out_dir, exist_ok=True)
    code = source_cells()
    for fname, nb_def in NOTEBOOKS.items():
        nb = nbf.v4.new_notebook()
        nb.metadata.update(META)
        nb.cells = [nbf.v4.new_markdown_cell(
                        f"# {nb_def['title']}\nGPU T4 (x2 on Kaggle), Internet on, then Run all. "
                        "The page link is printed under the cell that starts the factory. Setup: `tools/asset-factory/SETUP.md`."),
                    nbf.v4.new_code_cell(nb_def["settings"]),
                    *code,
                    nbf.v4.new_code_cell(SETUP.format(code=CODE_DIR) + nb_def["extra"]),
                    nbf.v4.new_code_cell(nb_def["run"]),
                    nbf.v4.new_code_cell("common.keep_alive(factory.board, IDLE_STOP_MIN, MAX_HOURS, rt.colab)")]
        for i, cell in enumerate(nb.cells):
            cell.id = f"cell-{i}"
        nbf.write(nb, os.path.join(out_dir, fname))
        print(os.path.join(out_dir, fname))


if __name__ == "__main__":
    build(sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "dist"))
