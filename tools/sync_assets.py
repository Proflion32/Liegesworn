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
CREEPS = ["thornling", "toadstool-sprout", "puffcap-caller", "shellback-crab", "stag-beetle-brute", "mossback",
          "briar-wolf", "pond-toad", "lantern-wisp"]
# Rigs and the animation clips are imported onto Godot's humanoid bone profile so the clips play on every rig.
RETARGET = {"assets/rigged": ("res://anim/mixamo_map.tres", True), "anim": ("res://anim/ual_map.tres", False)}
IMPORT = """[remap]

importer="scene"

[params]

_subresources={{"nodes": {{"PATH:Armature/Skeleton3D": {{"retarget/bone_map": Resource("{0}"), \
"retarget/rest_fixer/fix_silhouette/enable": {1}}}}}}}
"""
ENV = ["gold-mine", "brazier", "crate-barrel", "signpost", "fence", "construction-scaffold", "gold-sack", "creep-camp"]


def wanted(src):
    files = []
    for faction, heroes in FACTIONS.items():
        for unit in heroes + ["levy"] + UNITS[faction]:
            lo = f"final/rigged-lo/{faction}/{unit}.glb" if unit not in heroes else ""
            files.append(lo if lo and os.path.exists(os.path.join(src, lo)) else f"final/rigged/{faction}/{unit}.glb")
        for hero in heroes + UNITS[faction]:
            files += [os.path.relpath(p, src) for p in glob.glob(f"{src}/final/{faction}/{hero}-*.glb")]
        files += [f"final/{faction}/{b}.glb" for b in BUILDINGS]
    files += [f"final/env/{e}.glb" for e in ENV]
    files += [f"final/rigged/monsters/{c}.glb" for c in CREEPS]
    files += [os.path.relpath(p, src) for p in glob.glob(f"{src}/final/lod/*.glb")]
    files += [os.path.relpath(p, src) for p in glob.glob(f"{src}/final/projectiles/*.glb")]
    files += [os.path.relpath(p, src) for p in glob.glob(f"{src}/textures/terrain/*.png")]
    files += [os.path.relpath(p, src) for p in glob.glob(f"{src}/anim/*.glb")]
    return files


def retarget():
    for folder, (bone_map, silhouette) in RETARGET.items():
        for glb in glob.glob(os.path.join(ROOT, folder, "**", "*.glb"), recursive=True):
            path = glb + ".import"
            if os.path.exists(path) and bone_map in open(path).read():
                continue
            with open(path, "w") as f:
                f.write(IMPORT.format(bone_map, "true" if silhouette else "false"))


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
            os.path.join(dst, rel.removeprefix("final/").replace("rigged-lo/", "rigged/"))
        os.makedirs(os.path.dirname(d), exist_ok=True)
        if not os.path.exists(d) or os.path.getmtime(d) < os.path.getmtime(s) or os.path.getsize(d) != os.path.getsize(s):
            shutil.copy2(s, d)
        copied += 1
    retarget()
    print(f"{copied} files in assets/, {missing} missing")


if __name__ == "__main__":
    main()
