"""Download the plug-ins the game uses into addons/ (kept out of git): GodotSteam for playing over Steam, Effekseer for spells."""
import io
import re
import shutil
import sys
import urllib.request
import zipfile
from pathlib import Path

ADDONS = {
    "godotsteam": "https://codeberg.org/godotsteam/godotsteam/archive/363010b702c34a454178c80ead87f45127608460.zip",
    "effekseer": "https://github.com/effekseer/EffekseerForGodot4/releases/download/1.70e.10/EffekseerForGodot4-170e_10.zip",
}
OTHER_SYSTEMS = re.compile(r"bin/(android|ios|macos|web)/")


def fetch(name: str, url: str) -> None:
    dest = Path(__file__).resolve().parent.parent / "addons" / name
    with zipfile.ZipFile(io.BytesIO(urllib.request.urlopen(url, timeout=120).read())) as zf:
        found = next((re.match(rf"(.*addons/{name}/)", n) for n in zf.namelist() if f"addons/{name}/" in n), None)
        if found is None:
            sys.exit(f"addons/{name} not found in the archive")
        prefix = found.group(1)
        shutil.rmtree(dest, ignore_errors=True)
        for entry in zf.namelist():
            if entry.startswith(prefix) and not entry.endswith("/") and not OTHER_SYSTEMS.search(entry):
                out = dest / entry[len(prefix):]
                out.parent.mkdir(parents=True, exist_ok=True)
                out.write_bytes(zf.read(entry))
    print(f"{name} installed in {dest}")


if __name__ == "__main__":
    for name, url in ADDONS.items():
        fetch(name, url)
