#!/usr/bin/env python3
"""Render the real soldier (Diesel.glb) in the poses dumped by tools/dump_poses.gd.

Godot can compute skeleton poses headlessly but has no GPU here, so this script closes the
loop: it linear-blend-skins the imported mesh with the exact bone matrices the game produced
and rasterises the result with numpy. What you see is what the engine poses, not an artist's
impression of it.

    /tmp/venv/bin/python tools/render_character.py

Writes tools/previews/character_poses.png
"""

import json
import math
import os
import struct
import sys

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from gen_weapons import write_png  # noqa: E402  (reuse the PNG writer)

CHARACTER = os.path.join(ROOT, "assets", "characters", "diesel", "Diesel.glb")
WEAPON = os.path.join(ROOT, "imports", "weapons", "akm.glb")
POSES = os.path.join(ROOT, "tools", "poses.json")
OUT = os.path.join(ROOT, "tools", "previews", "character_poses.png")

COMP = {5120: ("b", 1), 5121: ("B", 1), 5122: ("h", 2), 5123: ("H", 2),
        5125: ("I", 4), 5126: ("f", 4)}
NCOMP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


# --------------------------------------------------------------------------------------
#  glTF loading
# --------------------------------------------------------------------------------------

def load_glb(path):
    with open(path, "rb") as f:
        data = f.read()
    _, _, _ = struct.unpack("<III", data[:12])
    off = 12
    js = None
    binchunk = b""
    while off < len(data):
        clen, ctype = struct.unpack("<II", data[off:off + 8])
        off += 8
        chunk = data[off:off + clen]
        off += clen
        if ctype == 0x4E4F534A:
            js = json.loads(chunk.decode("utf-8"))
        elif ctype == 0x004E4942:
            binchunk = chunk
    return js, binchunk


def accessor(gltf, binchunk, index):
    acc = gltf["accessors"][index]
    n = NCOMP[acc["type"]]
    fmt, size = COMP[acc["componentType"]]
    count = acc["count"]
    bv = gltf["bufferViews"][acc["bufferView"]]
    start = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    stride = bv.get("byteStride", n * size)
    out = np.zeros((count, n), dtype=np.float64)
    for i in range(count):
        o = start + i * stride
        out[i] = struct.unpack_from("<" + fmt * n, binchunk, o)
    if acc.get("normalized"):
        out /= (2 ** (size * 8 - 1)) - 1.0
    return out


def node_local(node):
    if "matrix" in node:
        m = np.array(node["matrix"], dtype=np.float64).reshape(4, 4).T
        return m
    t = np.array(node.get("translation", [0, 0, 0]), dtype=np.float64)
    r = np.array(node.get("rotation", [0, 0, 0, 1]), dtype=np.float64)
    s = np.array(node.get("scale", [1, 1, 1]), dtype=np.float64)
    x, y, z, w = r
    R = np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
    ])
    m = np.eye(4)
    m[:3, :3] = R * s[None, :]
    m[:3, 3] = t
    return m


def node_globals(gltf):
    nodes = gltf["nodes"]
    parent = {}
    for i, n in enumerate(nodes):
        for c in n.get("children", []):
            parent[c] = i
    cache = {}

    def glob(i):
        if i in cache:
            return cache[i]
        m = node_local(nodes[i])
        if i in parent:
            m = glob(parent[i]) @ m
        m = m.copy()
        cache[i] = m
        return m

    return [glob(i) for i in range(len(nodes))]


def materials_of(gltf):
    palette = {
        "Diesel body": ((0.52, 0.38, 0.29), 0.0, 0.65),
        "Diesel Clothes": ((0.115, 0.130, 0.150), 0.0, 0.80),
        "Hairs eye etc": ((0.055, 0.038, 0.026), 0.0, 0.55),
        "steel": ((0.120, 0.124, 0.132), 1.0, 0.30),
        "steel_dark": ((0.068, 0.071, 0.078), 1.0, 0.42),
        "steel_worn": ((0.215, 0.218, 0.225), 1.0, 0.22),
        "wood": ((0.255, 0.112, 0.042), 0.0, 0.46),
        "glove": ((0.095, 0.100, 0.098), 0.0, 0.78),
        "glove_pad": ((0.058, 0.063, 0.060), 0.0, 0.62),
        "sight": ((0.028, 0.029, 0.031), 1.0, 0.38),
        "brass": ((0.38, 0.275, 0.085), 1.0, 0.26),
        "polymer": ((0.052, 0.053, 0.057), 0.0, 0.55),
        "bakelite": ((0.235, 0.082, 0.038), 0.0, 0.40),
    }
    out = []
    for m in gltf.get("materials", []):
        name = m.get("name", "")
        col = palette.get(name, ((0.30, 0.30, 0.32), 0.0, 0.6))
        out.append(col)
    return out


def load_mesh(path, want_skin=True, skip_nodes=()):
    """Returns (parts, skin) where each part is (pos, tri, color, metal, rough)."""
    gltf, binchunk = load_glb(path)
    mats = materials_of(gltf)
    glob = node_globals(gltf)
    parts = []
    skin = None
    if want_skin and gltf.get("skins"):
        sk = gltf["skins"][0]
        ibm = accessor(gltf, binchunk, sk["inverseBindMatrices"])
        ibm = [ibm[i].reshape(4, 4).T for i in range(len(ibm))]
        skin = {"joints": sk["joints"], "ibm": ibm,
                "joint_globals": [glob[j] for j in sk["joints"]]}
    for node in gltf["nodes"]:
        if "mesh" not in node:
            continue
        if node.get("name", "") in skip_nodes:
            continue
        ng = glob[gltf["nodes"].index(node)] if False else None
        for prim in gltf["meshes"][node["mesh"]]["primitives"]:
            pos = accessor(gltf, binchunk, prim["attributes"]["POSITION"])
            if gltf.get("skins") and "JOINTS_0" in prim["attributes"]:
                j = accessor(gltf, binchunk, prim["attributes"]["JOINTS_0"]).astype(int)
                w = accessor(gltf, binchunk, prim["attributes"]["WEIGHTS_0"])
            else:
                j = None
                w = None
            idx = accessor(gltf, binchunk, prim["indices"]).astype(int).ravel() \
                if "indices" in prim else np.arange(len(pos), dtype=int)
            tidx = idx.reshape(-1, 3)
            mi = prim.get("material", 0)
            col = mats[mi] if mi < len(mats) else ((0.3, 0.3, 0.32), 0.0, 0.6)
            parts.append((pos, tidx, j, w, col))
    return parts, skin, gltf, binchunk


# --------------------------------------------------------------------------------------
#  Skinning
# --------------------------------------------------------------------------------------

def mat12_to_4x4(m):
    """Godot dump is row-major 3x4: rows are basis.x, basis.y, basis.z, then origin."""
    out = np.eye(4)
    arr = np.array(m, dtype=np.float64).reshape(4, 3)
    out[:3, :3] = arr[:3, :].T
    out[:3, 3] = arr[3]
    return out


def build_bone_map(skin, gt_names, gt_rest):
    """Match glTF joints to Godot bone indices by their rest-pose world position."""
    mapping = {}
    for gi, joint_global in enumerate(skin["joint_globals"]):
        origin = joint_global[:3, 3]
        best = -1
        best_d = 1e9
        for bi, rest in enumerate(gt_rest):
            d = float(np.linalg.norm(rest[:3, 3] - origin))
            if d < best_d:
                best_d = d
                best = bi
        mapping[gi] = (best, best_d)
    return mapping


def skin_parts(parts, skin, mapping, gt_pose, gt_rest, bind_offset):
    out = []
    for pos, tidx, joints, weights, col in parts:
        if joints is None:
            v = (bind_offset @ np.hstack([pos, np.ones((len(pos), 1))]).T).T[:, :3]
            out.append((v, tidx, col))
            continue
        skin_mats = np.zeros((len(skin["ibm"]), 4, 4))
        for gi, ibm in enumerate(skin["ibm"]):
            bi, _ = mapping[gi]
            if bi < 0:
                skin_mats[gi] = np.eye(4)
            else:
                # Godot: skin matrix = pose * inverse(rest), in skeleton space.
                skin_mats[gi] = gt_pose[bi] @ np.linalg.inv(gt_rest[bi])
        v4 = np.hstack([pos, np.ones((len(pos), 1))])
        acc = np.zeros((len(pos), 4))
        for k in range(4):
            wk = weights[:, k:k + 1]
            jk = joints[:, k]
            m = skin_mats[jk]
            acc += wk * np.einsum("nij,nj->ni", m, v4)
        v = acc[:, :3]
        # glTF meshes are in their node space; the character mesh node is the Armature.
        v = (bind_offset @ np.hstack([v, np.ones((len(v), 1))]).T).T[:, :3]
        out.append((v, tidx, col))
    return out


# --------------------------------------------------------------------------------------
#  Raster
# --------------------------------------------------------------------------------------

KEY = np.array([-0.48, 0.74, 0.47]);  KEY /= np.linalg.norm(KEY)
FILL = np.array([0.75, 0.12, 0.65]);  FILL /= np.linalg.norm(FILL)


def render(parts, w, h, eye, target, fov_deg=32.0, width_total=None, x_offset=0, img=None):
    fwd = target - eye
    fwd /= np.linalg.norm(fwd)
    up = np.array([0.0, 1.0, 0.0])
    right = np.cross(fwd, up)
    right /= np.linalg.norm(right)
    cam_up = np.cross(right, fwd)
    f = 1.0 / math.tan(math.radians(fov_deg) * 0.5) * (h * 0.5)

    if img is None:
        img = np.zeros((h, w, 3), dtype=np.float32)
    zbuf = np.full((h, w), 1e9, dtype=np.float32)

    for v, tidx, (base, metal, rough) in parts:
        rel = v - eye
        cx = rel @ right
        cy = rel @ cam_up
        cz = rel @ fwd
        sx = w * 0.5 + cx / np.maximum(cz, 1e-6) * f
        sy = h * 0.5 - cy / np.maximum(cz, 1e-6) * f
        tri = v[tidx]
        e1 = tri[:, 1] - tri[:, 0]
        e2 = tri[:, 2] - tri[:, 0]
        fn = np.cross(e1, e2)
        ln = np.linalg.norm(fn, axis=1)
        ln[ln < 1e-12] = 1
        fn = fn / ln[:, None]
        base = np.array(base, dtype=np.float32)
        ndl = np.clip(fn @ KEY, 0, 1) * 1.25
        ndl2 = np.clip(fn @ FILL, 0, 1) * 0.40
        ndy = 0.5 + 0.5 * fn[:, 1]
        ambient = 0.26 + 0.15 * ndy
        halfv = KEY + (-fwd)
        halfv /= np.linalg.norm(halfv)
        spec = np.clip(fn @ halfv, 0, 1) ** (2.0 + 60.0 * (1.0 - rough))
        shade = base[None, :] * (ambient[:, None] + ndl[:, None] + ndl2[:, None]) \
            + (0.25 + 0.75 * metal) * spec[:, None] * 0.5
        shade = np.clip(shade, 0, 1)

        for t in range(len(tidx)):
            vv = v[tidx[t]]
            if np.any(cz[tidx[t]] <= 0.05):
                continue
            xs = sx[tidx[t]]; ys = sy[tidx[t]]; zs = cz[tidx[t]]
            x0 = max(int(np.floor(xs.min())), 0); x1 = min(int(np.ceil(xs.max())) + 1, w)
            y0 = max(int(np.floor(ys.min())), 0); y1 = min(int(np.ceil(ys.max())) + 1, h)
            if x1 <= x0 or y1 <= y0:
                continue
            PX, PY = np.meshgrid(np.arange(x0, x1) + 0.5, np.arange(y0, y1) + 0.5)
            d = (ys[1] - ys[2]) * (xs[0] - xs[2]) + (xs[2] - xs[1]) * (ys[0] - ys[2])
            if abs(d) < 1e-9:
                continue
            w0 = ((ys[1] - ys[2]) * (PX - xs[2]) + (xs[2] - xs[1]) * (PY - ys[2])) / d
            w1 = ((ys[2] - ys[0]) * (PX - xs[2]) + (xs[0] - xs[2]) * (PY - ys[2])) / d
            w2 = 1.0 - w0 - w1
            mask = (w0 >= 0) & (w1 >= 0) & (w2 >= 0)
            if not mask.any():
                continue
            z = w0 * zs[0] + w1 * zs[1] + w2 * zs[2]
            sub = zbuf[y0:y1, x0:x1]
            upd = mask & (z < sub)
            if not upd.any():
                continue
            sub[upd] = z[upd]
            img[y0:y1, x0:x1][upd] = shade[t]
    return img, zbuf


def grid_floor(parts, y=0.0):
    """A checker plane so foot contact is readable."""
    n = 16
    span = 3.0
    for i in range(n):
        for k in range(n):
            x0 = -span / 2 + span * i / n
            z0 = -span / 2 + span * k / n
            x1 = x0 + span / n
            z1 = z0 + span / n
            v = np.array([[x0, y, z0], [x1, y, z0], [x1, y, z1], [x0, y, z1]])
            tri = np.array([[0, 1, 2], [0, 2, 3]])
            c = 0.055 if (i + k) % 2 == 0 else 0.038
            parts.append((v, tri, ((c, c * 1.05, c * 1.12), 0.0, 0.9)))


def main():
    poses = json.load(open(POSES))
    names = poses["names"]
    char_parts, skin, cgltf, cbin = load_mesh(CHARACTER)
    # The world model is built with its own glove mesh hidden: the character's real hands
    # hold the weapon in third person, so rendering the model's gloves would double them.
    weap_parts, _, wgltf, _ = load_mesh(WEAPON, want_skin=False, skip_nodes=("Hands",))

    # The mesh node space vs the skeleton space: compute the mesh node's global transform.
    cglob = node_globals(cgltf)
    mesh_node = next(i for i, n in enumerate(cgltf["nodes"]) if "mesh" in n)
    mesh_global = cglob[mesh_node]
    # Godot poses handle space relative to the skeleton; the mesh node sits under the same
    # armature, so the correction is its inverse parent transform.
    parent = np.eye(4)
    for i, n in enumerate(cgltf["nodes"]):
        if mesh_node in n.get("children", []):
            parent = cglob[i]
            break
    bind_offset = np.linalg.inv(parent) @ mesh_global
    if abs(np.linalg.det(bind_offset[:3, :3]) - 1.0) > 0.01:
        bind_offset[:3, :3] /= np.cbrt(np.linalg.det(bind_offset[:3, :3]))

    f0 = poses["frames"][0]
    gt_rest = [mat12_to_4x4(b["r"]) for b in f0["bones"]]
    mapping = build_bone_map(skin, names, gt_rest)
    errors = [d for _, d in mapping.values()]
    print("bone match: %d/%d  max rest error %.4f m" % (
        sum(1 for e in errors if e < 0.01), len(errors), max(errors)))

    labels = [f["label"] for f in poses["frames"]]
    pw, ph = 380, 620
    img = np.zeros((ph, pw * len(labels), 3), dtype=np.float32)
    # studio background per panel
    for i in range(len(labels)):
        yy = np.linspace(0, 1, ph)[:, None]
        top = np.array([0.105, 0.118, 0.135], dtype=np.float32)
        bot = np.array([0.022, 0.024, 0.030], dtype=np.float32)
        grad = top[None, :] * (1 - yy) + bot[None, :] * yy
        img[:, i * pw:(i + 1) * pw] = grad[:, None, :]

    for fi, frame in enumerate(poses["frames"]):
        gt_pose = [mat12_to_4x4(b["g"]) for b in frame["bones"]]
        parts = skin_parts(char_parts, skin, mapping, gt_pose, gt_rest, bind_offset)
        # weapon in skeleton space
        wm = mat12_to_4x4(frame["weapon"])
        wv = []
        for pos, tidx, _j, _w, col in weap_parts:
            vv = (wm @ np.hstack([pos, np.ones((len(pos), 1))]).T).T[:, :3]
            wv.append((vv, tidx, col))
        scene = parts + wv
        grid_floor(scene)

        eye = np.array([2.05, 1.52, 2.15])
        target = np.array([0.0, 0.96, 0.05])
        panel, _ = render(scene, pw, ph, eye, target, 30.0)
        img[:, fi * pw:(fi + 1) * pw] = panel
        print("rendered", frame["label"])

    out = np.clip(img, 0, None)
    out = out / (1.0 + out * 0.8)
    out = np.clip(out, 0, 1) ** (1 / 2.2)
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    write_png(OUT, (out * 255).astype(np.uint8))
    print("wrote", OUT)


if __name__ == "__main__":
    main()
