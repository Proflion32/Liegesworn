"""Packs BVH clips from the motion factory into one GLB of animations on a skinned SOMA skeleton.

    python tools/art/motion_glb.py out.glb name=clip.bvh [name=clip.bvh ...]

Godot imports the GLB onto its humanoid profile through anim/soma_map.tres, like the other clip libraries.
"""
import argparse
import json
import struct

import numpy as np
from scipy.spatial.transform import Rotation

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


class Buffer:
    def __init__(self):
        self.data, self.views, self.accessors = bytearray(), [], []

    def add(self, array, kind, minmax=False):
        array = np.ascontiguousarray(array, dtype=np.float32)
        while len(self.data) % 4:
            self.data.append(0)
        self.views.append({"buffer": 0, "byteOffset": len(self.data), "byteLength": array.nbytes})
        self.data += array.tobytes()
        acc = {"bufferView": len(self.views) - 1, "componentType": 5126, "count": len(array), "type": kind}
        if minmax:
            acc["min"], acc["max"] = array.min(0).reshape(-1).tolist(), array.max(0).reshape(-1).tolist()
        self.accessors.append(acc)
        return len(self.accessors) - 1

    def add_raw(self, raw, count, kind, component):
        while len(self.data) % 4:
            self.data.append(0)
        self.views.append({"buffer": 0, "byteOffset": len(self.data), "byteLength": len(raw)})
        self.data += raw
        self.accessors.append({"bufferView": len(self.views) - 1, "componentType": component, "count": count, "type": kind})
        return len(self.accessors) - 1


def build(clips, out):
    joints = clips[0][1][0]
    names = [j["name"] for j in joints]
    buf = Buffer()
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
        "POSITION": buf.add(tri, "VEC3", minmax=True),
        "JOINTS_0": buf.add_raw(np.zeros((3, 4), np.uint16).tobytes(), 3, "VEC4", 5123),
        "WEIGHTS_0": buf.add(np.tile([1, 0, 0, 0], (3, 1)), "VEC4")}}]}
    skin = {"joints": list(range(len(joints))), "skeleton": 0, "inverseBindMatrices": buf.add(ibm.reshape(-1, 16), "MAT4")}
    animations = []
    for name, (clip_joints, channels, values, frame_time) in clips:
        if [j["name"] for j in clip_joints] != names:
            raise SystemExit(f"{name}: skeleton differs from the first clip")
        rots, moves = clip_tracks(clip_joints, channels, values)
        times = buf.add((np.arange(len(values)) * frame_time).reshape(-1, 1), "SCALAR", minmax=True)
        samplers, targets = [], []
        for j, q in rots.items():
            samplers.append({"input": times, "output": buf.add(q, "VEC4")})
            targets.append({"node": j, "path": "rotation"})
        for j, p in moves.items():
            samplers.append({"input": times, "output": buf.add(p, "VEC3")})
            targets.append({"node": j, "path": "translation"})
        animations.append({"name": name, "samplers": samplers,
                           "channels": [{"sampler": i, "target": t} for i, t in enumerate(targets)]})
    nodes.append({"name": "SomaBody", "mesh": 0, "skin": 0})
    nodes.append({"name": "Armature", "children": [0, len(nodes) - 1]})
    gltf = {"asset": {"version": "2.0", "generator": "liegesworn motion_glb"}, "scene": 0,
            "scenes": [{"nodes": [len(nodes) - 1]}], "nodes": nodes, "meshes": [mesh], "skins": [skin],
            "animations": animations, "buffers": [{"byteLength": len(buf.data)}], "bufferViews": buf.views,
            "accessors": buf.accessors}
    js = json.dumps(gltf, separators=(",", ":")).encode()
    js += b" " * (-len(js) % 4)
    buf.data += b"\0" * (-len(buf.data) % 4)
    with open(out, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, 28 + len(js) + len(buf.data)))
        f.write(struct.pack("<II", len(js), 0x4E4F534A) + js)
        f.write(struct.pack("<II", len(buf.data), 0x004E4942) + bytes(buf.data))


def main():
    p = argparse.ArgumentParser()
    p.add_argument("out")
    p.add_argument("clips", nargs="+", help="name=path.bvh")
    a = p.parse_args()
    build([(c.split("=", 1)[0], parse_bvh(c.split("=", 1)[1])) for c in a.clips], a.out)


if __name__ == "__main__":
    main()
