import argparse
import base64
import json
import shutil
import os
import re
import subprocess
import sys
import tempfile
import urllib.request

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding

import nbformat

import build_notebooks

SLUGS = {"model": "model-factory", "rig": "rig-factory", "music": "music-factory", "motion": "motion-factory"}
SHAPES = {"model": "NvidiaTeslaT4", "music": "NvidiaTeslaT4", "motion": "NvidiaTeslaT4"}


def kaggle(*args):
    r = subprocess.run(["kaggle", *args], capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(r.stdout + r.stderr)
    return r.stdout


def username():
    lines = kaggle("kernels", "list", "--mine", "--csv", "--page-size", "1").splitlines()
    if len(lines) < 2:
        sys.exit("No kernels on this account yet; import a factory notebook once in Kaggle first")
    return lines[1].split("/")[0]


def kernel_id(notebook, slug):
    return f"{username()}/{slug or SLUGS[notebook]}"


INJECTED = ["HF_TOKEN", "NGROK_TOKEN_1", "NGROK_TOKEN_2", "NGROK_TOKEN_3"]


def inject_tokens(path):
    nb = nbformat.read(path, as_version=4)
    lines = ["import os"] + [f"os.environ[{k!r}] = {os.environ[k]!r}" for k in INJECTED if os.environ.get(k)]
    cell = nbformat.v4.new_code_cell("\n".join(lines))
    cell.id = "cell-env"
    nb.cells.insert(1, cell)
    nbformat.write(nb, path)


def push(notebook, slug, temporary=False):
    out = tempfile.mkdtemp()
    build_notebooks.build(out)
    for f in os.listdir(out):
        if f != f"{notebook}_factory.ipynb":
            os.remove(os.path.join(out, f))
    if temporary:
        slug = f"{SLUGS[notebook]}-tmp"
        inject_tokens(os.path.join(out, f"{notebook}_factory.ipynb"))
    meta = {"id": kernel_id(notebook, slug), "title": slug or SLUGS[notebook], "code_file": f"{notebook}_factory.ipynb", "language": "python",
            "kernel_type": "notebook", "is_private": True, "enable_gpu": True, "enable_internet": True}
    if notebook in SHAPES:
        meta["machine_shape"] = SHAPES[notebook]
    json.dump(meta, open(os.path.join(out, "kernel-metadata.json"), "w"))
    print(kaggle("kernels", "push", "-p", out))
    shutil.rmtree(out)


def delete(notebook, slug):
    print(kaggle("kernels", "delete", kernel_id(notebook, slug), "-y"))


def kernels(notebook, slug):
    print(kaggle("kernels", "list", "--mine"))
    from kaggle.api.kaggle_api_extended import KaggleApi
    from kagglesdk.kernels.types.kernels_api_service import ApiGetAcceleratorQuotaStatisticsRequest
    api = KaggleApi()
    api.authenticate()
    with api.build_kaggle_client() as client:
        print(client.kernels.kernels_api_client.get_accelerator_quota_statistics(ApiGetAcceleratorQuotaStatisticsRequest()))


def status(notebook, slug):
    print(kaggle("kernels", "status", kernel_id(notebook, slug)))


def log(notebook, slug):
    out = tempfile.mkdtemp()
    kaggle("kernels", "output", kernel_id(notebook, slug), "-p", out)
    for f in os.listdir(out):
        if f.endswith(".log"):
            entries = json.load(open(os.path.join(out, f)))
            text = "".join(e.get("data", "") for e in entries)
            print(re.sub(r"token=[\w-]+", "token=<hidden>", re.sub(r"https://\S+", "<link>", text))[-6000:])


def seal(key, text):
    sealed = key.encrypt(text.encode(), padding.OAEP(padding.MGF1(hashes.SHA256()), hashes.SHA256(), None))
    return base64.b64encode(sealed).decode()


def live_log(notebook, slug, pubkey):
    key = serialization.load_pem_public_key(base64.b64decode(pubkey))
    try:
        r = subprocess.run(["kaggle", "kernels", "logs", "-f", kernel_id(notebook, slug)],
                           capture_output=True, text=True, timeout=45)
        text = r.stdout + r.stderr
    except subprocess.TimeoutExpired as e:
        text = "".join(x.decode() if isinstance(x, bytes) else x for x in (e.stdout, e.stderr) if x)
    for link in sorted(set(re.findall(r"https://[\w.-]+\.(?:trycloudflare\.com|ngrok-free\.dev|ngrok\.app)/\?token=[\w-]+", text))):
        print("link:", seal(key, link))
    print(re.sub(r"https://\S+", "<link>", text)[-4000:])


def links(pubkey):
    key = serialization.load_pem_public_key(base64.b64decode(pubkey))
    found = 0
    for i in range(1, 6):
        api_key = os.environ.get(f"NGROK_API_KEY_{i}")
        if not api_key:
            continue
        req = urllib.request.Request("https://api.ngrok.com/tunnels",
                                     headers={"Authorization": f"Bearer {api_key}", "Ngrok-Version": "2"})
        for t in json.load(urllib.request.urlopen(req, timeout=30)).get("tunnels", []):
            link = t["public_url"] + (f"/?token={t['metadata']}" if t.get("metadata") else "")
            print(f"ngrok {i} started {t.get('started_at')}: {seal(key, link)}")
            found += 1
    print(f"{found} tunnel(s) live")


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("action", choices=["push", "push_temp", "status", "kernels", "log", "live_log", "links", "delete"])
    p.add_argument("--notebook", default="model", choices=sorted(SLUGS))
    p.add_argument("--slug", default="")
    p.add_argument("--pubkey", default="")
    a = p.parse_args()
    if a.action == "links":
        links(a.pubkey)
    elif a.action == "live_log":
        live_log(a.notebook, a.slug, a.pubkey)
    elif a.action == "push_temp":
        push(a.notebook, a.slug, temporary=True)
    else:
        globals()[a.action](a.notebook, a.slug)
