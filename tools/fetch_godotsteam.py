"""Download the GodotSteam GDExtension plug-in into addons/godotsteam (kept out of git)."""
import io
import shutil
import sys
import urllib.request
import zipfile
from pathlib import Path

URL = "https://codeberg.org/godotsteam/godotsteam/archive/363010b702c34a454178c80ead87f45127608460.zip"


def main() -> None:
    root = Path(__file__).resolve().parent.parent
    dest = root / "addons" / "godotsteam"
    data = urllib.request.urlopen(URL, timeout=120).read()
    with zipfile.ZipFile(io.BytesIO(data)) as zf:
        prefix = next((n for n in zf.namelist() if n.rstrip("/").endswith("addons/godotsteam")), None)
        if prefix is None:
            sys.exit("addons/godotsteam not found in the archive")
        prefix = prefix.rstrip("/") + "/"
        shutil.rmtree(dest, ignore_errors=True)
        for name in zf.namelist():
            if name.startswith(prefix) and not name.endswith("/"):
                out = dest / name[len(prefix):]
                out.parent.mkdir(parents=True, exist_ok=True)
                out.write_bytes(zf.read(name))
    print(f"GodotSteam installed in {dest}")


if __name__ == "__main__":
    main()
