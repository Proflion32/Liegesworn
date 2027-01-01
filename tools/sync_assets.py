"""Copy the models, textures and animation clips the game uses from an `assets` branch checkout into the project."""
import argparse
import glob
import os
import shutil

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FACTIONS = {
    "bastion": ["warden", "captain", "archer", "knight", "lightcaller"],
    "horde": ["grunt", "warchief", "slinger", "bruiser", "bonemender"],
    "covenant": ["golem", "commander", "archer", "footsoldier", "healer"],
}
UNITS = {
    "bastion": ["worker", "pikeman", "crossbow", "shieldbearer", "cleric", "lancer", "sapper"],
    "horde": ["worker", "brawler", "spearthrower", "charger", "drummer", "ravager", "hurler"],
    "covenant": ["worker", "ravenblade", "owlarcher", "catknight", "mothmage", "shadowblade", "hexcaster"],
}
BUILDINGS = ["keep", "watchtower", "barracks", "shrine", "banner", "supply", "workshop", "tower"]
CREATURES = ["bramblefox", "mosshound", "moonhind", "stonehide", "thunderhorn", "elderwood", "briar-wolf", "grimfang", "kelpie"]
# Rigs and the animation clips are imported onto Godot's humanoid bone profile so the clips play on every rig.
RETARGET = {"assets/rigged": "res://anim/ual_map.tres", "anim": "res://anim/ual_map.tres",
            "anim/motion": "res://anim/soma_map.tres"}
IMPORT = """[remap]

importer="scene"

[params]

_subresources={{"nodes": {{"PATH:Armature/Skeleton3D": {{"retarget/bone_map": Resource("{0}")}}}}}}
"""
# Textures are compressed for the graphics card by default (importer_defaults in project.godot). Icons stay exact, and the
# rigs' normal maps, the second image in each, use the format made for them.
TEXTURE = """[remap]

importer="texture"

[params]

{}
"""
ICON, NORMAL_MAP = "compress/mode=0", "compress/mode=2\ncompress/normal_map=1\nmipmaps/generate=true"
ENV = ["gold-mine", "crate-barrel", "signpost", "fence", "construction-scaffold", "gold-sack"]


def wanted(src):
    files = []
    for faction, heroes in FACTIONS.items():
        for unit in heroes + ["levy"] + UNITS[faction]:
            files.append(f"final/rigged/{faction}/{unit}.glb")
            files += [os.path.relpath(p, src) for p in glob.glob(f"{src}/final/{faction}/{unit}-*.glb")]
        files += [f"final/{faction}/{b}.glb" for b in BUILDINGS]
        files += [os.path.relpath(p, src) for p in glob.glob(f"{src}/final/{faction}/dress/*.glb")]
    files += [f"final/env/{e}.glb" for e in ENV]
    files += [f"final/creatures/{c}.glb" for c in CREATURES]
    files += [os.path.relpath(p, src) for p in glob.glob(f"{src}/final/lod/*.glb")]
    files += [os.path.relpath(p, src) for p in glob.glob(f"{src}/final/projectiles/*.glb")]
    files += [os.path.relpath(p, src) for p in glob.glob(f"{src}/textures/terrain/*.png")]
    files += [os.path.relpath(p, src) for p in glob.glob(f"{src}/effects/**/*.*", recursive=True)]
    files += [os.path.relpath(p, src) for p in glob.glob(f"{src}/anim/*.glb")]
    files += [os.path.relpath(p, src) for p in glob.glob(f"{src}/anim/motion/*.glb")]
    files += [os.path.relpath(p, src) for p in glob.glob(f"{src}/anim/units/*/*.res")]
    return files


def bone_map_for(glb):
    rel = os.path.relpath(glb, ROOT)
    folders = [f for f in RETARGET if rel.startswith(f + os.sep)]
    return RETARGET[max(folders, key=len)] if folders else None


def retarget():
    for folder in RETARGET:
        for glb in glob.glob(os.path.join(ROOT, folder, "**", "*.glb"), recursive=True):
            bone_map = bone_map_for(glb)
            if bone_map != RETARGET[folder]:
                continue
            path = glb + ".import"
            if os.path.exists(path):
                text = open(path).read()
                if bone_map in text and 'fix_silhouette/enable": true' not in text:
                    continue
            with open(path, "w") as f:
                f.write(IMPORT.format(bone_map))


def texture_settings():
    settings = {png: ICON for png in glob.glob(os.path.join(ROOT, "ui", "icons", "*.png"))}
    settings |= {glb[:-4] + "_1.jpg": NORMAL_MAP for glb in glob.glob(os.path.join(ROOT, "assets", "rigged", "*", "*.glb"))}
    for image, params in settings.items():
        if not os.path.exists(image + ".import"):
            with open(image + ".import", "w") as f:
                f.write(TEXTURE.format(params))


def main():
    p = argparse.ArgumentParser()
    p.add_argument("src", help="path to a checkout of the assets branch")
    a = p.parse_args()
    dst = os.path.join(ROOT, "assets")
    copied = missing = 0
    for rel in wanted(a.src):
        s = os.path.join(a.src, rel)
        if not os.path.exists(s):
            print("missing", rel)
            missing += 1
            continue
        d = os.path.join(ROOT, rel) if rel.startswith("anim/") else \
            os.path.join(dst, rel.removeprefix("final/"))
        os.makedirs(os.path.dirname(d), exist_ok=True)
        if not os.path.exists(d) or os.path.getmtime(d) < os.path.getmtime(s) or os.path.getsize(d) != os.path.getsize(s):
            shutil.copy2(s, d)
        copied += 1
    retarget()
    texture_settings()
    print(f"{copied} files in assets/, {missing} missing")


if __name__ == "__main__":
    main()
