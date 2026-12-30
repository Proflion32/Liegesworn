"""Packs BVH clips from the motion factory into one GLB of animations on a skinned SOMA skeleton.

    python tools/art/motion_glb.py out.glb name=clip.bvh [name=clip.bvh ...]

Godot imports the GLB onto its humanoid profile through anim/soma_map.tres, like the other clip libraries.
"""
import argparse

import numpy as np
from scipy.spatial.transform import Rotation

from meshes import Glb

CM = 0.01


def parse_bvh(path):
    tokens = iter(open(path).read().split())
    joints, stack, channels = [], [], []
    for tok in tokens:
        if tok in ("ROOT", "JOINT"):
            joints.append({"name": next(tokens), "parent": stack[-1] if stack else None})
            stack.append(len(joints) - 1)
        elif tok == "End":
            next(tokens)
            depth = 0
            for t in tokens:
                depth += (t == "{") - (t == "}")
                if depth == 0 and t == "}":
                    break
        elif tok == "OFFSET":
            joints[stack[-1]]["offset"] = np.array([float(next(tokens)) for _ in range(3)])
        elif tok == "CHANNELS":
            names = [next(tokens) for _ in range(int(next(tokens)))]
            channels += [(stack[-1], n) for n in names]
        elif tok == "}":
            stack.pop()
        elif tok == "MOTION":
            break
    next(tokens)
    frames = int(next(tokens))
    next(tokens), next(tokens)
    frame_time = float(next(tokens))
    values = np.array([float(next(tokens)) for _ in range(frames * len(channels))]).reshape(frames, len(channels))
    return joints, channels, values, frame_time


def clip_tracks(joints, channels, values):
    n = len(joints)
    euler = {j: {} for j in range(n)}
    pos = {j: {} for j in range(n)}
    for col, (j, name) in enumerate(channels):
        (pos if name.endswith("position") else euler)[j][name[0]] = values[:, col]
    rots, moves = {}, {}
    for j in range(n):
        if euler[j]:
            order = "".join(euler[j])
            rots[j] = Rotation.from_euler(order, np.stack([euler[j][a] for a in order], 1), degrees=True).as_quat()
        if pos[j] and np.ptp(np.stack(list(pos[j].values()), 1), axis=0).max() > 0:
            moves[j] = np.stack([pos[j][a] for a in "XYZ"], 1) * CM
    return rots, moves


def build(clips, out):
    joints = clips[0][1][0]
    names = [j["name"] for j in joints]
    glb = Glb()
    nodes = [{"name": j["name"], "translation": (j["offset"] * CM).tolist(), "children": []} for j in joints]
    world = []
    for i, j in enumerate(joints):
        if j["parent"] is not None:
            nodes[j["parent"]]["children"].append(i)
        world.append(j["offset"] * CM + (world[j["parent"]] if j["parent"] is not None else 0))
    for node in nodes:
        if not node["children"]:
            del node["children"]
    ibm = np.tile(np.eye(4, dtype=np.float32), (len(joints), 1, 1))
    ibm[:, 3, :3] = -np.array(world)
    tri = np.array([[0, 0, 0], [0.01, 0, 0], [0, 0.01, 0]], np.float32) + np.array(world[0], np.float32)
    mesh = {"primitives": [{"attributes": {
        "POSITION": glb.array(tri, bounds=True), "JOINTS_0": glb.array(np.zeros((3, 4)), np.uint16), "WEIGHTS_0": glb.array(np.tile([1, 0, 0, 0], (3, 1)))}}]}
    skin = {"joints": list(range(len(joints))), "skeleton": 0, "inverseBindMatrices": glb.array(ibm.reshape(-1, 16))}
    animations = []
    for name, (clip_joints, channels, values, frame_time) in clips:
        if [j["name"] for j in clip_joints] != names:
            raise SystemExit(f"{name}: skeleton differs from the first clip")
        rots, moves = clip_tracks(clip_joints, channels, values)
        times = glb.array(np.arange(len(values)) * frame_time, bounds=True)
        samplers, targets = [], []
        for j, q in rots.items():
            samplers.append({"input": times, "output": glb.array(q)})
            targets.append({"node": j, "path": "rotation"})
        for j, p in moves.items():
            samplers.append({"input": times, "output": glb.array(p)})
            targets.append({"node": j, "path": "translation"})
        animations.append({"name": name, "samplers": samplers,
                           "channels": [{"sampler": i, "target": t} for i, t in enumerate(targets)]})
    nodes.append({"name": "SomaBody", "mesh": 0, "skin": 0})
    nodes.append({"name": "Armature", "children": [0, len(nodes) - 1]})
    glb.doc.update(scenes=[{"nodes": [len(nodes) - 1]}], nodes=nodes, meshes=[mesh], skins=[skin], animations=animations)
    glb.save(out)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("out")
    p.add_argument("clips", nargs="+", help="name=path.bvh")
    a = p.parse_args()
    build([(c.split("=", 1)[0], parse_bvh(c.split("=", 1)[1])) for c in a.clips], a.out)


if __name__ == "__main__":
    main()
