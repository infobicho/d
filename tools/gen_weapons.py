#!/usr/bin/env python3
"""Procedural weapon asset pipeline.

Builds three production weapon models as real glTF 2.0 (.glb) assets for the Godot
project, plus offline preview renders (own z-buffer rasteriser, numpy only) so the
geometry can be inspected without a GPU.

Authoring convention (matches Godot): +Y up, -Z forward (muzzle direction),
+X right. Origin of every weapon sits at the top of the pistol grip, i.e. where the
shooting hand's web rests, so a view model can be placed with a single transform.

Outputs:
  imports/weapons/akm.glb
  imports/weapons/pistol_m9.glb
  imports/weapons/shotgun_m870.glb
  tools/previews/<name>.png      (turntable sheet)
"""
import json
import math
import os
import struct
import sys
import zlib

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.path.join(ROOT, "imports", "weapons")
PREVIEW_DIR = os.path.join(ROOT, "tools", "previews")

# --------------------------------------------------------------------------------------
#  Mesh helpers
# --------------------------------------------------------------------------------------


class Part:
    """A flat list of triangles with a material name."""

    __slots__ = ("v", "f", "mat")

    def __init__(self, v, f, mat):
        self.v = np.asarray(v, dtype=np.float64)
        self.f = np.asarray(f, dtype=np.int64)
        self.mat = mat


def _grid_faces(nu, nv, wrap_u=False):
    faces = []
    for i in range(nu - (0 if wrap_u else 1)):
        i2 = (i + 1) % nu
        for j in range(nv - 1):
            a = i * nv + j
            b = i2 * nv + j
            c = i2 * nv + j + 1
            d = i * nv + j + 1
            faces.append((a, b, c))
            faces.append((a, c, d))
    return faces


def rounded_box(size, center=(0, 0, 0), bevel=0.004, seg=4):
    """Box with rounded edges/feet, built by projecting a subdivided cube onto an SDF."""
    hx, hy, hz = (np.asarray(size, dtype=np.float64) * 0.5)
    r = min(bevel, hx * 0.9, hy * 0.9, hz * 0.9)
    inner = np.array([hx - r, hy - r, hz - r])
    verts = []
    # faces: (axis, sign)
    for axis in range(3):
        for sgn in (-1.0, 1.0):
            n = seg + 1
            for i in range(n):
                for j in range(n):
                    u = -1.0 + 2.0 * i / (n - 1)
                    v = -1.0 + 2.0 * j / (n - 1)
                    p = np.zeros(3)
                    p[axis] = sgn
                    p[(axis + 1) % 3] = u
                    p[(axis + 2) % 3] = v
                    q = p * np.array([hx, hy, hz])
                    # clamp into the inner box, then push out by r along the normal
                    d = np.clip(q, -inner, inner)
                    nrm = q - d
                    ln = np.linalg.norm(nrm)
                    if ln > 1e-9:
                        pos = d + nrm / ln * r
                    else:
                        pos = q
                    verts.append(pos + np.asarray(center, dtype=np.float64))
    faces = []
    n = seg + 1
    for k in range(6):
        base = k * n * n
        for i in range(n - 1):
            for j in range(n - 1):
                a = base + i * n + j
                b = base + i * n + j + 1
                c = base + (i + 1) * n + j + 1
                d = base + (i + 1) * n + j
                if k % 2 == 0:
                    faces += [(a, b, c), (a, c, d)]
                else:
                    faces += [(a, c, b), (a, d, c)]
    return Part(verts, faces, "steel")


def box(size, center=(0, 0, 0), mat="steel", bevel=0.0, seg=2):
    p = rounded_box(size, center, max(bevel, 1e-4), seg)
    p.mat = mat
    return p


def cylinder(radius, length, center=(0, 0, 0), axis="z", segments=20, mat="steel", r2=None):
    """Closed cylinder (or cone when r2 given) along `axis`."""
    r2 = radius if r2 is None else r2
    verts = []
    for i in range(segments):
        a = 2 * math.pi * i / segments
        ca, sa = math.cos(a), math.sin(a)
        for sgn, rr in ((-1.0, radius), (1.0, r2)):
            pos = np.array([ca * rr, sa * rr, sgn * length * 0.5])
            verts.append(_axis_place(pos, axis, center))
    faces = []
    for i in range(segments):
        i2 = (i + 1) % segments
        a0 = i * 2
        a1 = i * 2 + 1
        b0 = i2 * 2
        b1 = i2 * 2 + 1
        faces += [(a0, b0, b1), (a0, b1, a1)]
    # caps
    c0 = len(verts)
    verts.append(_axis_place(np.array([0, 0, -length * 0.5]), axis, center))
    c1 = len(verts)
    verts.append(_axis_place(np.array([0, 0, length * 0.5]), axis, center))
    for i in range(segments):
        i2 = (i + 1) % segments
        faces.append((c0, i2 * 2, i * 2))
        faces.append((c1, i * 2 + 1, i2 * 2 + 1))
    return Part(verts, faces, mat)


def tube(r_out, r_in, length, center=(0, 0, 0), axis="z", segments=20, mat="steel"):
    verts = []
    for i in range(segments):
        a = 2 * math.pi * i / segments
        ca, sa = math.cos(a), math.sin(a)
        for rr in (r_out, r_in):
            for sgn in (-1.0, 1.0):
                verts.append(_axis_place(np.array([ca * rr, sa * rr, sgn * length * 0.5]), axis, center))
    faces = []
    for i in range(segments):
        i2 = (i + 1) % segments
        o0, i_0 = i * 4, i * 4 + 1
        o1, i_1 = i * 4 + 2, i * 4 + 3
        o2, i_2 = i2 * 4, i2 * 4 + 1
        o3, i_3 = i2 * 4 + 2, i2 * 4 + 3
        faces += [(o0, o2, o3), (o0, o3, o1)]            # outer wall
        faces += [(i_0, i_3, i_2), (i_0, i_1, i_3)]      # inner wall
        faces += [(o0, o1, i_0)]                          # front rim
        faces += [(o1, o3, i_3), (o1, i_3, i_0)]
        faces += [(o2, i_2, i_3)]                         # back rim
        faces += [(o2, o3, i_3), (o3, i_2, i_2)]
    return Part(verts, faces, mat)


def _axis_place(p, axis, center):
    if axis == "x":
        p = np.array([p[2], p[1], p[0]])
    elif axis == "y":
        p = np.array([p[0], p[2], p[1]])
    return p + np.asarray(center, dtype=np.float64)


def capsule(radius, p0, p1, segments=12, rings=4, mat="steel"):
    p0 = np.asarray(p0, dtype=np.float64)
    p1 = np.asarray(p1, dtype=np.float64)
    d = p1 - p0
    ln = np.linalg.norm(d)
    if ln < 1e-9:
        return Part([], [], mat)
    axis = d / ln
    up = np.array([0.0, 1.0, 0.0])
    if abs(np.dot(axis, up)) > 0.95:
        up = np.array([1.0, 0.0, 0.0])
    e1 = np.cross(axis, up)
    e1 /= np.linalg.norm(e1)
    e2 = np.cross(axis, e1)
    verts = []
    for j in range(rings + 1):
        t = j / rings
        c = p0 + d * t
        verts.append(c)
        for i in range(segments):
            a = 2 * math.pi * i / segments
            verts.append(c + (e1 * math.cos(a) + e2 * math.sin(a)) * radius)
    faces = []
    for j in range(rings):
        base = j * (segments + 1)
        nxt = (j + 1) * (segments + 1)
        for i in range(segments):
            i2 = (i + 1) % segments
            faces.append((base + 1 + i, nxt + 1 + i, nxt + 1 + i2))
            faces.append((base + 1 + i, nxt + 1 + i2, base + 1 + i2))
    return Part(verts, faces, mat)


def sweep(profile, path, mat="steel"):
    """Sweep a closed 2D profile (x,y) along a list of (center, basis) frames."""
    n = len(profile)
    verts = []
    frames = []
    for k in range(len(path)):
        c = np.asarray(path[k], dtype=np.float64)
        if k == 0:
            t = np.asarray(path[1], dtype=np.float64) - c
        elif k == len(path) - 1:
            t = c - np.asarray(path[k - 1], dtype=np.float64)
        else:
            t = np.asarray(path[k + 1], dtype=np.float64) - np.asarray(path[k - 1], dtype=np.float64)
        t = t / (np.linalg.norm(t) + 1e-12)
        up = np.array([0.0, 1.0, 0.0])
        right = np.cross(up, t)
        if np.linalg.norm(right) < 1e-6:
            right = np.array([1.0, 0.0, 0.0])
        right /= np.linalg.norm(right)
        up2 = np.cross(t, right)
        frames.append((c, right, up2))
    for (c, right, up2) in frames:
        for (px, py) in profile:
            verts.append(c + right * px + up2 * py)
    faces = []
    for k in range(len(path) - 1):
        a = k * n
        b = (k + 1) * n
        for i in range(n):
            i2 = (i + 1) % n
            faces.append((a + i, b + i, b + i2))
            faces.append((a + i, b + i2, a + i2))
    # caps
    for k, flip in ((0, True), (len(path) - 1, False)):
        base = k * n
        cidx = len(verts)
        verts.append(frames[k][0])
        for i in range(n):
            i2 = (i + 1) % n
            if flip:
                faces.append((cidx, base + i2, base + i))
            else:
                faces.append((cidx, base + i, base + i2))
    return Part(verts, faces, mat)


def merge(parts):
    vs = []
    fs = []
    off = 0
    for p in parts:
        if len(p.v) == 0:
            continue
        vs.append(p.v)
        fs.append(p.f + off)
        off += len(p.v)
    if not vs:
        return np.zeros((0, 3)), np.zeros((0, 3), dtype=np.int64)
    return np.concatenate(vs), np.concatenate(fs)


def transform(part, translate=(0, 0, 0), rotate=None, scale=1.0):
    v = part.v * scale
    if rotate is not None:
        v = v @ np.asarray(rotate, dtype=np.float64).T
    v = v + np.asarray(translate, dtype=np.float64)
    return Part(v, part.f, part.mat)


def mirror_x(part):
    v = part.v.copy()
    v[:, 0] *= -1.0
    f = part.f[:, ::-1]
    return Part(v, f, part.mat)


def vertex_normals(v, f):
    n = np.zeros_like(v)
    if len(f) == 0:
        return n
    tri = v[f]
    fn = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
    for k in range(3):
        np.add.at(n, f[:, k], fn)
    ln = np.linalg.norm(n, axis=1)
    ln[ln < 1e-12] = 1.0
    return n / ln[:, None]


def rot_x(deg):
    a = math.radians(deg)
    c, s = math.cos(a), math.sin(a)
    return np.array([[1, 0, 0], [0, c, -s], [0, s, c]], dtype=np.float64)


def rot_y(deg):
    a = math.radians(deg)
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]], dtype=np.float64)


def rot_z(deg):
    a = math.radians(deg)
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]], dtype=np.float64)


# --------------------------------------------------------------------------------------
#  Materials
# --------------------------------------------------------------------------------------

MATERIALS = {
    # name: (base_color rgb, metallic, roughness)
    # Blued steel is dark but never black: a slightly lifted albedo plus low roughness is
    # what makes the edges catch the light and the shape readable in the first person view.
    "steel":      ((0.120, 0.124, 0.132), 1.0, 0.30),
    "steel_dark": ((0.068, 0.071, 0.078), 1.0, 0.42),
    "steel_worn": ((0.215, 0.218, 0.225), 1.0, 0.22),
    "polymer":    ((0.052, 0.053, 0.057), 0.0, 0.55),
    "bakelite":   ((0.235, 0.082, 0.038), 0.0, 0.40),
    "wood":       ((0.255, 0.112, 0.042), 0.0, 0.46),
    "glove":      ((0.095, 0.100, 0.098), 0.0, 0.78),
    "glove_pad":  ((0.058, 0.063, 0.060), 0.0, 0.62),
    "brass":      ((0.380, 0.275, 0.085), 1.0, 0.26),
    "sight":      ((0.028, 0.029, 0.031), 1.0, 0.38),
}


# --------------------------------------------------------------------------------------
#  Hands
# --------------------------------------------------------------------------------------


def grip_hand(anchor, axis, radius, side=1.0, scale=1.0, thumb=True, mat="glove"):
    """Gloved hand wrapping a cylindrical grip.

    anchor: point on the grip axis where the web of the hand sits.
    axis:   direction the grip runs towards the fingers (down the grip).
    radius: radius of the thing being held, so the fingers close on it.
    side:   +1 right hand (palm on +X), -1 mirrored.
    Built in a local frame (x = outward from the palm, y = across, z = along the grip)
    so it always looks like an actual grip, then placed in weapon space.
    """
    z = np.asarray(axis, dtype=np.float64)
    z = z / np.linalg.norm(z)
    hint = np.array([0.0, 0.0, 1.0]) if abs(z[2]) < 0.8 else np.array([0.0, 1.0, 0.0])
    y = np.cross(z, hint)
    y /= np.linalg.norm(y) + 1e-12
    x = np.cross(y, z) * (1.0 if side >= 0 else -1.0)
    basis = np.stack([x, y, z], axis=1)

    def place(part):
        v = part.v @ basis.T + np.asarray(anchor, dtype=np.float64)
        return Part(v, part.f, part.mat)

    parts = []
    r = radius
    # palm: a slab resting against the outside of the grip
    palm = rounded_box((0.026 * scale, 0.070 * scale, 0.090 * scale),
                       (r + 0.012 * scale, -0.006 * scale, 0.046 * scale), 0.011 * scale, 3)
    palm.mat = mat
    parts.append(palm)
    # knuckle ridge
    knuckle = rounded_box((0.024 * scale, 0.062 * scale, 0.024 * scale),
                          (r + 0.006 * scale, -0.006 * scale, 0.092 * scale), 0.010 * scale, 3)
    knuckle.mat = "glove_pad"
    parts.append(knuckle)

    # four fingers closing around the grip: three capsules each, on an arc
    for i in range(4):
        along = (0.006 + i * 0.0195) * scale
        rr = r + 0.0075 * scale
        arc = 4
        pts = []
        for k in range(arc + 1):
            a = math.radians(-38.0 + 250.0 * k / arc)
            pts.append(np.array([
                r + 0.019 * scale + math.cos(a) * 0.020 * scale,
                math.sin(a) * rr,
                along,
            ]))
        for k in range(arc):
            parts.append(capsule(0.0092 * scale, pts[k], pts[k + 1], 7, 1, mat))
    if thumb:
        t0 = np.array([r + 0.020 * scale, 0.030 * scale, 0.010 * scale])
        t1 = t0 + np.array([-0.030 * scale, 0.020 * scale, 0.030 * scale])
        t2 = t1 + np.array([-0.026 * scale, 0.006 * scale, 0.026 * scale])
        parts.append(capsule(0.0115 * scale, t0, t1, 8, 1, mat))
        parts.append(capsule(0.0098 * scale, t1, t2, 8, 1, mat))
    # wrist and forearm stub running back off-screen
    w0 = np.array([r + 0.026 * scale, -0.008 * scale, 0.036 * scale])
    w1 = w0 + np.array([0.040 * scale, -0.014 * scale, -0.060 * scale])
    parts.append(capsule(0.020 * scale, w0, w1, 10, 2, mat))
    w2 = w1 + np.array([0.014 * scale, -0.006 * scale, -0.055 * scale])
    parts.append(capsule(0.0215 * scale, w1, w2, 10, 2, "glove_pad"))
    # sleeve cuff: a slightly wider band at the wrist reads as fabric, not plastic
    cuff = w0 + np.array([0.026 * scale, -0.009 * scale, -0.038 * scale])
    parts.append(capsule(0.0235 * scale, w0, cuff, 10, 2, "glove_pad"))

    v, f = merge(parts)
    return place(Part(v, f, mat))


# --------------------------------------------------------------------------------------
#  AKM
# --------------------------------------------------------------------------------------


def build_akm():
    parts = []
    # ---- receiver group -------------------------------------------------------------
    # Stamped receiver: a real AKM body is ~45 mm wide and ~62 mm tall, with a rounded
    # dust cover sitting on top. The old block was too tall and read as a plank.
    parts.append(box((0.055, 0.062, 0.235), (0, 0.020, -0.108), "steel", 0.006))       # body
    parts.append(box((0.051, 0.016, 0.208), (0, 0.058, -0.105), "steel_dark", 0.004))  # dust cover
    parts.append(cylinder(0.0245, 0.208, (0, 0.050, -0.105), "z", 20, "steel"))       # cover round top
    parts.append(box((0.058, 0.010, 0.060), (0, -0.030, -0.020), "steel_dark", 0.003))  # trigger housing
    # rivets
    for z in (-0.030, -0.075, -0.150, -0.195):
        parts.append(cylinder(0.0042, 0.060, (0, 0.006, z), "x", 10, "steel_worn"))
    # rear sight block
    parts.append(box((0.040, 0.016, 0.045), (0, 0.070, -0.205), "steel_dark", 0.004))
    parts.append(box((0.030, 0.010, 0.010), (0, 0.082, -0.205), "sight", 0.002))
    parts.append(box((0.006, 0.014, 0.006), (0, 0.086, -0.196), "sight", 0.001))
    # selector lever (right side)
    parts.append(box((0.006, 0.030, 0.090), (0.032, 0.030, -0.090), "steel_worn", 0.003))
    parts.append(cylinder(0.010, 0.010, (0.036, 0.040, -0.056), "x", 12, "steel_worn"))
    # ejection port lip
    parts.append(box((0.010, 0.030, 0.070), (0.030, 0.040, -0.150), "steel_dark", 0.003))
    # charging handle
    parts.append(cylinder(0.006, 0.030, (0.046, 0.045, -0.175), "x", 10, "steel_worn"))
    parts.append(box((0.012, 0.020, 0.010), (0.060, 0.045, -0.175), "steel_worn", 0.003))

    # ---- barrel group ---------------------------------------------------------------
    parts.append(cylinder(0.0135, 0.370, (0, 0.042, -0.415), "z", 20, "steel_dark"))   # barrel
    parts.append(cylinder(0.022, 0.120, (0, 0.042, -0.255), "z", 20, "steel_dark"))    # trunnion collar
    parts.append(tube(0.0165, 0.0075, 0.055, (0, 0.042, -0.595), "z", 20, "steel_dark"))
    # gas tube + upper handguard
    parts.append(cylinder(0.0125, 0.230, (0, 0.080, -0.335), "z", 18, "steel_dark"))
    upper = rounded_box((0.042, 0.034, 0.150), (0, 0.080, -0.330), 0.010, 3)            # upper handguard
    upper.mat = "wood"
    parts.append(upper)
    parts.append(box((0.030, 0.020, 0.020), (0, 0.080, -0.235), "steel", 0.004))       # gas block
    parts.append(box((0.026, 0.050, 0.024), (0, 0.062, -0.245), "steel", 0.004))
    # front sight block + post + ears
    parts.append(box((0.034, 0.060, 0.032), (0, 0.058, -0.545), "steel", 0.005))
    parts.append(cylinder(0.0035, 0.028, (0, 0.098, -0.545), "y", 10, "sight"))
    parts.append(box((0.030, 0.026, 0.012), (0, 0.086, -0.552), "steel", 0.004))
    parts.append(box((0.007, 0.030, 0.010), (-0.014, 0.086, -0.552), "steel", 0.002))
    parts.append(box((0.007, 0.030, 0.010), (0.014, 0.086, -0.552), "steel", 0.002))
    # sling loop
    parts.append(tube(0.010, 0.006, 0.010, (0, 0.030, -0.470), "x", 14, "steel_worn"))
    # AKM slant muzzle brake: the unmistakable angled cut at the end of the barrel.
    parts.append(cylinder(0.0175, 0.052, (0, 0.042, -0.596), "z", 18, "steel_dark"))
    # Rotate around the part's own centre, then move it into place: transforming a box that
    # already carries its position would swing it around the weapon origin instead.
    parts.append(transform(box((0.030, 0.030, 0.016), (0, 0, 0), "steel_dark", 0.004),
                           (0, 0.042, -0.622), rot_x(14)))
    # cleaning rod under the barrel
    parts.append(cylinder(0.0038, 0.300, (0, 0.020, -0.500), "z", 10, "steel_worn"))
    # rear sling loop on the receiver
    parts.append(tube(0.009, 0.0055, 0.009, (0.030, -0.010, 0.020), "x", 12, "steel_worn"))

    # ---- handguards ---------------------------------------------------------------
    lower = rounded_box((0.054, 0.058, 0.175), (0, 0.010, -0.345), 0.015, 4)            # lower handguard
    lower.mat = "wood"
    parts.append(lower)
    parts.append(box((0.050, 0.012, 0.150), (0, 0.044, -0.345), "steel_dark", 0.004))
    parts.append(box((0.056, 0.012, 0.020), (0, 0.012, -0.262), "steel", 0.004))
    parts.append(box((0.050, 0.012, 0.016), (0, 0.012, -0.432), "steel", 0.004))

    # ---- magazine (separate node) --------------------------------------------------
    # 30-round AK magazine: a flat, wide box swept along the characteristic curve
    # (radius ~300 mm) with pressed ribs simulated by a subtle profile swell.
    # A 30 round 7.62 magazine is long and strongly curved (radius ~260 mm). The previous
    # sweep was too short and too straight, which read as a stubby box.
    stations = 15
    mag_path = []
    for i in range(stations):
        t = i / (stations - 1.0)
        ang = t * 0.98
        z = -0.118 - 0.260 * math.sin(ang)
        y = -0.028 - 0.260 * (1.0 - math.cos(ang))
        mag_path.append((0.0, y, z))
    profile = []
    corners = [(-0.034, -0.031), (0.034, -0.031), (0.034, 0.031), (-0.034, 0.031)]
    for (px, pz) in corners:
        for k in range(5):
            t = k / 5.0
            nx = px + (0.0 - px) * 0.10 * t
            nz = pz + (0.0 - pz) * 0.10 * t
            profile.append((nx, nz))
    # profile in (x, z) of the sweep frame -> maps to gun X (width) and gun Z (depth)
    mag_parts = []
    # one continuous sweep: rounded rectangle cross-section, 0.064 wide x 0.070 deep
    base_prof = [(-0.029, -0.040), (-0.022, -0.040), (0.022, -0.040), (0.029, -0.040),
                 (0.029, -0.009), (0.029, 0.009), (0.029, 0.040), (0.022, 0.040),
                 (-0.022, 0.040), (-0.029, 0.040), (-0.029, 0.009), (-0.029, -0.009)]
    mag_parts.append(sweep(base_prof, mag_path, "steel_dark"))
    # magazine body plus floor plate and locking lugs
    fp = transform(box((0.068, 0.016, 0.070), (0, 0, 0), "steel_dark", 0.004),
                   (0.0, mag_path[-1][1] - 0.004, mag_path[-1][2] + 0.004), rot_x(24))
    mag_parts.append(fp)
    for side_sign in (-1.0, 1.0):
        lug = box((0.006, 0.018, 0.030), (0.030 * side_sign, -0.052, -0.112), "steel_worn", 0.002)
        mag_parts.append(lug)
    v2, f2 = merge(mag_parts)
    magazine = Part(v2, f2, "steel_dark")
    # magwell collar on the receiver
    parts.append(box((0.060, 0.030, 0.060), (0, -0.030, -0.115), "steel_dark", 0.005))

    # ---- pistol grip / trigger -----------------------------------------------------
    grip_rot = rot_x(-16)
    grip = box((0.038, 0.130, 0.058), (0, 0, 0), "bakelite", 0.012)
    grip = transform(grip, (0, -0.078, 0.012), grip_rot)
    parts.append(grip)
    parts.append(transform(box((0.040, 0.014, 0.046), (0, 0, 0), "steel_dark", 0.004),
                           (0, -0.012, 0.004), grip_rot))
    # trigger guard
    guard = box((0.010, 0.010, 0.070), (0, -0.052, -0.040), "steel", 0.003)
    parts.append(guard)
    parts.append(box((0.010, 0.030, 0.010), (0, -0.036, -0.074), "steel", 0.003))
    parts.append(box((0.010, 0.028, 0.010), (0, -0.038, -0.006), "steel", 0.003))
    parts.append(transform(box((0.008, 0.026, 0.012), (0, 0, 0), "steel_worn", 0.003), (0, -0.030, -0.026), rot_x(-12)))

    # ---- underfolder stock ---------------------------------------------------------
    # The rods must actually reach the buttplate: the old ones stopped 9 cm short, which
    # left the plate floating behind the gun.
    for sx in (-1.0, 1.0):
        parts.append(cylinder(0.0078, 0.300, (0.022 * sx, 0.012, 0.145), "z", 12, "steel_worn"))
        parts.append(box((0.014, 0.024, 0.036), (0.022 * sx, 0.014, 0.002), "steel", 0.003))
        parts.append(box((0.014, 0.036, 0.024), (0.022 * sx, 0.002, 0.286), "steel", 0.003))
    parts.append(box((0.030, 0.070, 0.018), (0, 0.006, 0.300), "steel_dark", 0.006))
    parts.append(transform(box((0.030, 0.096, 0.026), (0, 0, 0), "polymer", 0.009),
                           (0, -0.004, 0.306), rot_x(6)))
    parts.append(box((0.030, 0.026, 0.030), (0, 0.034, 0.012), "steel_worn", 0.005))
    # stock hinge block
    parts.append(box((0.050, 0.058, 0.038), (0, 0.020, 0.012), "steel", 0.006))

    v, f = merge(parts)
    body = Part(v, f, "steel")

    # ---- hands (view-model pose) ----------------------------------------------------
    grip_axis = rot_x(-16) @ np.array([0.0, -1.0, 0.0])
    right_hand = grip_hand((0.0, -0.030, 0.006), grip_axis, 0.026, 1.0, 1.0)
    left_hand = grip_hand((0.0, 0.050, -0.345), (0.0, -1.0, 0.18), 0.032, -1.0, 1.0)
    hv, hf = merge([right_hand, left_hand])
    hands = Part(hv, hf, "glove")

    markers = {
        "Muzzle": (0.0, 0.042, -0.615),
        "SightRear": (0.0, 0.090, -0.196),
        "SightFront": (0.0, 0.098, -0.552),
        "EjectPort": (0.040, 0.045, -0.160),
        "Magwell": (0.0, -0.030, -0.115),
        "GripRight": (0.0, -0.078, 0.012),
        "GripLeft": (0.0, -0.030, -0.112),
    }
    return body, magazine, hands, markers


# --------------------------------------------------------------------------------------
#  Pistol (M9 style)
# --------------------------------------------------------------------------------------


def build_pistol():
    parts = []
    # slide
    parts.append(box((0.030, 0.040, 0.198), (0, 0.036, -0.090), "steel", 0.006))
    parts.append(box((0.026, 0.012, 0.200), (0, 0.056, -0.098), "steel_dark", 0.004))
    # serrations
    for k in range(5):
        parts.append(box((0.0302, 0.026, 0.004), (0, 0.036, -0.014 + k * 0.008), "steel_worn", 0.001))
    # frame
    parts.append(box((0.028, 0.030, 0.180), (0, 0.008, -0.075), "steel_dark", 0.005))
    parts.append(box((0.026, 0.012, 0.150), (0, -0.008, -0.070), "polymer", 0.004))
    # barrel through the slide front
    parts.append(tube(0.0095, 0.0060, 0.030, (0, 0.040, -0.198), "z", 16, "steel_dark"))
    parts.append(cylinder(0.0085, 0.020, (0, 0.038, -0.198), "z", 16, "steel_worn"))
    # front/rear sights
    parts.append(box((0.006, 0.010, 0.008), (0, 0.064, -0.190), "sight", 0.001))
    parts.append(box((0.026, 0.012, 0.010), (0, 0.064, -0.010), "sight", 0.002))
    parts.append(box((0.008, 0.010, 0.010), (0.007, 0.064, -0.010), "steel", 0.001))
    parts.append(box((0.008, 0.010, 0.010), (-0.007, 0.064, -0.010), "steel", 0.001))
    # trigger guard + trigger
    parts.append(box((0.022, 0.008, 0.070), (0, -0.036, -0.040), "steel_dark", 0.003))
    parts.append(box((0.008, 0.030, 0.008), (0, -0.020, -0.072), "steel_dark", 0.002))
    parts.append(transform(box((0.006, 0.024, 0.010), (0, 0, 0), "steel_worn", 0.002), (0, -0.018, -0.028), rot_x(-14)))
    # grip
    parts.append(transform(box((0.032, 0.098, 0.056), (0, 0, 0), "polymer", 0.010), (0, -0.058, 0.008), rot_x(-14)))
    for k in range(4):
        parts.append(transform(box((0.034, 0.005, 0.038), (0, -0.028 - k * 0.015, 0.010), "polymer", 0.002),
                               (0, 0, 0), rot_x(-14)))
    # hammer, safety, slide catch
    parts.append(box((0.012, 0.018, 0.014), (0, 0.044, 0.012), "steel_worn", 0.003))
    parts.append(cylinder(0.006, 0.010, (0.018, 0.020, -0.020), "x", 10, "steel_worn"))
    parts.append(box((0.008, 0.010, 0.030), (0.016, 0.010, -0.050), "steel_worn", 0.002))
    # magazine base
    parts.append(box((0.028, 0.010, 0.048), (0, -0.108, 0.016), "steel_dark", 0.003))
    v, f = merge(parts)
    body = Part(v, f, "steel")

    mag = box((0.024, 0.090, 0.042), (0, -0.070, 0.008), "steel_dark", 0.004)
    magazine = mag

    grip_axis = rot_x(-14) @ np.array([0.0, -1.0, 0.0])
    right_hand = grip_hand((0.0, -0.026, 0.004), grip_axis, 0.021, 1.0, 0.95)
    left_hand = grip_hand((-0.020, -0.052, 0.004), grip_axis, 0.030, -1.0, 0.95, False)
    hv, hf = merge([right_hand, left_hand])
    hands = Part(hv, hf, "glove")

    markers = {
        "Muzzle": (0.0, 0.038, -0.216),
        "SightRear": (0.0, 0.070, -0.010),
        "SightFront": (0.0, 0.069, -0.190),
        "EjectPort": (0.016, 0.046, -0.100),
        "Magwell": (0.0, -0.130, 0.020),
        "GripRight": (0.0, -0.070, 0.010),
        "GripLeft": (-0.030, -0.070, 0.000),
    }
    return body, magazine, hands, markers


# --------------------------------------------------------------------------------------
#  Shotgun (M870 style pump)
# --------------------------------------------------------------------------------------


def build_shotgun():
    parts = []
    # receiver
    parts.append(box((0.052, 0.070, 0.190), (0, 0.022, -0.075), "steel", 0.007))
    parts.append(box((0.048, 0.014, 0.185), (0, 0.062, -0.075), "steel_dark", 0.004))
    parts.append(box((0.050, 0.040, 0.030), (0, 0.020, -0.170), "steel_dark", 0.005))
    # ejection port
    parts.append(box((0.008, 0.036, 0.060), (0.026, 0.030, -0.085), "steel_dark", 0.003))
    # barrel + mag tube
    parts.append(cylinder(0.0145, 0.480, (0, 0.052, -0.410), "z", 20, "steel_dark"))
    parts.append(cylinder(0.0125, 0.360, (0, 0.014, -0.360), "z", 20, "steel_dark"))
    parts.append(cylinder(0.0165, 0.040, (0, 0.052, -0.660), "z", 20, "steel"))
    # bead sight
    parts.append(cylinder(0.0045, 0.010, (0, 0.070, -0.630), "y", 10, "brass"))
    # pump handguard (separate node so it can cycle)
    # Ribbed wooden fore-end. The previous version stuck rings out around a cylinder and
    # read as a coil spring; a real 870 fore-end is a rounded slab with cut grooves.
    pump = []
    fore = rounded_box((0.060, 0.058, 0.162), (0, 0.012, -0.300), 0.018, 4)
    fore.mat = "wood"
    pump.append(fore)
    for k in range(5):
        groove = box((0.0605, 0.0585, 0.0055), (0, 0.012, -0.250 - k * 0.026),
                     "steel_dark", 0.001)
        pump.append(groove)
    pv, pf = merge(pump)
    pump_part = Part(pv, pf, "wood")

    # trigger group + guard
    parts.append(box((0.046, 0.030, 0.080), (0, -0.020, -0.040), "steel_dark", 0.006))
    parts.append(box((0.010, 0.008, 0.066), (0, -0.046, -0.038), "steel", 0.003))
    parts.append(box((0.010, 0.028, 0.010), (0, -0.030, -0.070), "steel", 0.003))
    parts.append(transform(box((0.007, 0.026, 0.012), (0, 0, 0), "steel_worn", 0.002), (0, -0.026, -0.026), rot_x(-12)))
    # grip (polymer stock wrist)
    parts.append(transform(box((0.036, 0.120, 0.060), (0, 0, 0), "wood", 0.010), (0, -0.072, 0.020), rot_x(-18)))
    # stock
    parts.append(transform(box((0.044, 0.100, 0.230), (0, 0, 0), "wood", 0.012), (0, -0.020, 0.140), rot_x(-6)))
    parts.append(transform(box((0.044, 0.110, 0.020), (0, 0, 0), "wood", 0.008), (0, -0.045, 0.258), rot_x(-6)))
    # shell carrier / loading gate
    parts.append(box((0.030, 0.010, 0.060), (0, -0.010, -0.070), "steel_dark", 0.003))
    # loading port lip and elevator
    parts.append(box((0.024, 0.014, 0.040), (0, -0.018, -0.080), "steel", 0.003))
    parts.append(box((0.020, 0.008, 0.030), (0, -0.026, -0.082), "steel_worn", 0.002))
    # vent rib along the barrel
    for k in range(9):
        parts.append(box((0.012, 0.006, 0.028), (0, 0.068, -0.250 - k * 0.042), "steel_dark", 0.002))
    parts.append(box((0.010, 0.010, 0.400), (0, 0.066, -0.430), "steel_dark", 0.003))
    # magazine cap, sling swivel, safety button
    parts.append(cylinder(0.0165, 0.014, (0, 0.014, -0.535), "z", 16, "steel_worn"))
    parts.append(tube(0.011, 0.007, 0.010, (0, -0.020, -0.150), "x", 12, "steel_worn"))
    parts.append(cylinder(0.006, 0.008, (0.020, 0.006, 0.010), "x", 10, "steel_worn"))
    # bolt handle and ejection port detail
    parts.append(cylinder(0.005, 0.030, (0.030, 0.040, -0.030), "x", 10, "steel_worn"))
    parts.append(box((0.012, 0.016, 0.050), (0.028, 0.036, -0.055), "steel", 0.003))

    v, f = merge(parts)
    body = Part(v, f, "steel")

    # a shotgun shell for the reload animation
    shell = cylinder(0.0105, 0.055, (0, 0, 0), "z", 14, "polymer")
    brass = cylinder(0.0112, 0.016, (0, 0, 0.030), "z", 14, "brass")
    sv, sf = merge([shell, brass])
    magazine = Part(sv, sf, "polymer")

    grip_axis = rot_x(-18) @ np.array([0.0, -1.0, 0.0])
    right_hand = grip_hand((0.0, -0.028, 0.008), grip_axis, 0.023, 1.0, 1.0)
    left_hand = grip_hand((0.0, 0.046, -0.300), (0.0, -1.0, 0.10), 0.036, -1.0, 1.05)
    hv, hf = merge([right_hand, left_hand])
    hands = Part(hv, hf, "glove")

    markers = {
        "Muzzle": (0.0, 0.052, -0.690),
        "SightRear": (0.0, 0.070, -0.170),
        "SightFront": (0.0, 0.075, -0.630),
        "EjectPort": (0.030, 0.035, -0.085),
        "Magwell": (0.0, 0.000, -0.120),
        "GripRight": (0.0, -0.072, 0.020),
        "GripLeft": (0.0, 0.004, -0.150),
    }
    return body, magazine, hands, markers, pump_part


# --------------------------------------------------------------------------------------
#  glTF export
# --------------------------------------------------------------------------------------


def write_glb(path, groups, markers):
    """groups: dict node_name -> list[Part] (each Part = separate primitive/material)."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    buffer = bytearray()
    buffer_views = []
    accessors = []
    meshes = []
    nodes = []
    mat_names = sorted({p.mat for parts in groups.values() for p in parts})
    material_index = {n: i for i, n in enumerate(mat_names)}

    def add_view(data, target):
        while len(buffer) % 4:
            buffer.append(0)
        offset = len(buffer)
        buffer.extend(data)
        buffer_views.append({
            "buffer": 0, "byteOffset": offset, "byteLength": len(data), "target": target,
        })
        return len(buffer_views) - 1

    def add_accessor(view, comp_type, count, atype, mins=None, maxs=None):
        acc = {"bufferView": view, "componentType": comp_type, "count": count, "type": atype}
        if mins is not None:
            acc["min"] = mins
            acc["max"] = maxs
        accessors.append(acc)
        return len(accessors) - 1

    for node_name, parts in groups.items():
        usable = [p for p in parts if len(p.v) > 0 and len(p.f) > 0]
        if not usable:
            continue
        primitives = []
        for part in usable:
            if len(part.v) == 0 or len(part.f) == 0:
                continue
            v, f = part.v.astype(np.float32), part.f.astype(np.uint32)
            n = vertex_normals(v, f).astype(np.float32)
            pos_view = add_view(v.tobytes(), 34962)
            nrm_view = add_view(n.tobytes(), 34962)
            idx_view = add_view(f.reshape(-1).tobytes(), 34963)
            pos_acc = add_accessor(pos_view, 5126, len(v), "VEC3",
                                   v.min(axis=0).tolist(), v.max(axis=0).tolist())
            nrm_acc = add_accessor(nrm_view, 5126, len(n), "VEC3")
            idx_acc = add_accessor(idx_view, 5125, f.size, "SCALAR")
            primitives.append({
                "attributes": {"POSITION": pos_acc, "NORMAL": nrm_acc},
                "indices": idx_acc,
                "material": material_index[part.mat],
            })
        meshes.append({"name": node_name, "primitives": primitives})
        nodes.append({"name": node_name, "mesh": len(meshes) - 1})

    for marker_name, pos in sorted(markers.items()):
        nodes.append({"name": marker_name, "translation": [float(x) for x in pos]})

    root_index = len(nodes)
    nodes.append({"name": "Root", "children": list(range(len(nodes)))})

    materials = []
    for name in mat_names:
        color, metallic, rough = MATERIALS[name]
        materials.append({
            "name": name,
            "doubleSided": False,
            "pbrMetallicRoughness": {
                "baseColorFactor": [color[0], color[1], color[2], 1.0],
                "metallicFactor": metallic,
                "roughnessFactor": rough,
            },
        })

    gltf = {
        "asset": {"version": "2.0", "generator": "procedural weapon pipeline"},
        "scene": 0,
        "scenes": [{"nodes": [root_index]}],
        "nodes": nodes,
        "meshes": meshes,
        "materials": materials,
        "bufferViews": buffer_views,
        "accessors": accessors,
        "buffers": [{"byteLength": len(buffer)}],
    }
    while len(buffer) % 4:
        buffer.append(0)
    gltf["buffers"][0]["byteLength"] = len(buffer)
    json_chunk = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    while len(json_chunk) % 4:
        json_chunk += b" "
    bin_chunk = bytes(buffer)
    total = 12 + 8 + len(json_chunk) + 8 + len(bin_chunk)
    with open(path, "wb") as fh:
        fh.write(struct.pack("<III", 0x46546C67, 2, total))
        fh.write(struct.pack("<II", len(json_chunk), 0x4E4F534A))
        fh.write(json_chunk)
        fh.write(struct.pack("<II", len(bin_chunk), 0x004E4942))
        fh.write(bin_chunk)
    return total


# --------------------------------------------------------------------------------------
#  Offline preview renderer (z-buffer, Lambert + Blinn-Phong, soft key light)
# --------------------------------------------------------------------------------------


def render_preview(groups, path, width=1280, height=440, views=4, name=""):
    all_parts = [p for parts in groups.values() for p in parts if len(p.v)]
    if not all_parts:
        return
    lo = np.min([p.v.min(axis=0) for p in all_parts], axis=0)
    hi = np.max([p.v.max(axis=0) for p in all_parts], axis=0)
    center = (lo + hi) * 0.5
    radius = float(np.linalg.norm(hi - lo)) * 0.5

    img = np.zeros((height, width, 3), dtype=np.float32)
    # vertical studio gradient
    yy = np.linspace(0, 1, height)[:, None]
    top = np.array([0.115, 0.125, 0.145], dtype=np.float32)
    bot = np.array([0.030, 0.032, 0.038], dtype=np.float32)
    img += (top[None, None, :] * (1 - yy[:, :, None]) + bot[None, None, :] * yy[:, :, None]).astype(np.float32)
    img = np.repeat(img, 1, axis=1)
    img = np.broadcast_to(img, (height, width, 3)).copy()

    key = np.array([-0.45, 0.72, 0.53], dtype=np.float32)
    key /= np.linalg.norm(key)
    fill = np.array([0.70, 0.15, 0.70], dtype=np.float32)
    fill /= np.linalg.norm(fill)

    panel_w = width // views
    for vi in range(views):
        yaw = math.radians(-35 + vi * (360.0 / max(views, 1)) * 0.0 + vi * 62.0)
        pitch = math.radians(16)
        dist = radius * 2.55
        eye = center + np.array([
            math.sin(yaw) * math.cos(pitch),
            math.sin(pitch),
            math.cos(yaw) * math.cos(pitch),
        ]) * dist
        fwd = center - eye
        fwd /= np.linalg.norm(fwd)
        up = np.array([0.0, 1.0, 0.0])
        right = np.cross(fwd, up)
        right /= np.linalg.norm(right)
        cam_up = np.cross(right, fwd)
        fov = math.radians(30)
        f = 1.0 / math.tan(fov * 0.5) * (panel_w * 0.5)

        zbuf = np.full((height, panel_w), 1e9, dtype=np.float32)
        panel = img[:, vi * panel_w:(vi + 1) * panel_w]

        for part in all_parts:
            v = part.v.astype(np.float32)
            f_idx = part.f
            if len(f_idx) == 0:
                continue
            rel = v - eye
            cx = rel @ right
            cy = rel @ cam_up
            cz = rel @ fwd
            valid = cz > 0.05
            sx = panel_w * 0.5 + cx / np.maximum(cz, 1e-6) * f
            sy = height * 0.5 - cy / np.maximum(cz, 1e-6) * f
            nrm = vertex_normals(v, f_idx)
            tri = v[f_idx]
            e1 = tri[:, 1] - tri[:, 0]
            e2 = tri[:, 2] - tri[:, 0]
            fn = np.cross(e1, e2)
            ln = np.linalg.norm(fn, axis=1)
            ln[ln < 1e-12] = 1
            fn /= ln[:, None]
            base = np.array(MATERIALS[part.mat][0], dtype=np.float32)
            metal = MATERIALS[part.mat][1]
            rough = MATERIALS[part.mat][2]
            view_dir = -fwd
            ndl = np.clip((fn @ key), 0, 1) * 1.35
            ndl2 = np.clip((fn @ fill), 0, 1) * 0.45
            halfv = key + view_dir
            halfv /= np.linalg.norm(halfv)
            spec = np.clip(fn @ halfv, 0, 1) ** (2.0 + 60.0 * (1.0 - rough))
            # Sky/ground ambient so the dark blued steel still shows its form.
            ndy = 0.5 + 0.5 * fn[:, 1]
            ambient = 0.20 + 0.17 * ndy
            shade = base[None, :] * (ambient[:, None] + ndl[:, None] + ndl2[:, None]) \
                + (0.25 + 0.75 * metal) * spec[:, None] * 0.55
            # simple rim light for silhouette readability
            ndv = np.clip(np.abs(fn @ view_dir), 0, 1)
            shade += (1.0 - ndv)[:, None] ** 3 * 0.10

            for t in range(len(f_idx)):
                if not (valid[f_idx[t, 0]] and valid[f_idx[t, 1]] and valid[f_idx[t, 2]]):
                    continue
                xs = sx[f_idx[t]]
                ys = sy[f_idx[t]]
                zs = cz[f_idx[t]]
                x0 = max(int(np.floor(xs.min())), 0)
                x1 = min(int(np.ceil(xs.max())) + 1, panel_w)
                y0 = max(int(np.floor(ys.min())), 0)
                y1 = min(int(np.ceil(ys.max())) + 1, height)
                if x1 <= x0 or y1 <= y0:
                    continue
                if (x1 - x0) * (y1 - y0) > panel_w * height * 0.5:
                    continue
                px = np.arange(x0, x1) + 0.5
                py = np.arange(y0, y1) + 0.5
                PX, PY = np.meshgrid(px, py)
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
                sub_z = zbuf[y0:y1, x0:x1]
                upd = mask & (z < sub_z)
                if not upd.any():
                    continue
                sub_z[upd] = z[upd]
                col = shade[t]
                subp = panel[y0:y1, x0:x1]
                subp[upd] = col

        # vignette
        vx = np.linspace(-1, 1, panel_w)[None, :]
        vy = np.linspace(-1, 1, height)[:, None]
        vig = np.clip(1.0 - 0.35 * (vx ** 2 + vy ** 2), 0, 1)[:, :, None]
        panel *= vig

    # tone map + gamma
    out = np.clip(img, 0, None)
    out = out / (1.0 + out * 0.85)
    out = np.clip(out, 0, 1) ** (1 / 2.2)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    write_png(path, (out * 255).astype(np.uint8))


def write_png(path, arr):
    h, w, _ = arr.shape
    raw = b"".join(b"\x00" + arr[y].tobytes() for y in range(h))

    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 6))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


# --------------------------------------------------------------------------------------
#  Main
# --------------------------------------------------------------------------------------


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    os.makedirs(PREVIEW_DIR, exist_ok=True)

    akm_body, akm_mag, akm_hands, akm_markers = build_akm()
    write_glb(os.path.join(OUT_DIR, "akm.glb"),
              {"Body": [akm_body], "Magazine": [akm_mag], "Hands": [akm_hands], "Pump": []},
              akm_markers)
    render_preview({"Body": [akm_body], "Magazine": [akm_mag], "Hands": [akm_hands]},
                   os.path.join(PREVIEW_DIR, "akm.png"), name="akm")

    p_body, p_mag, p_hands, p_markers = build_pistol()
    write_glb(os.path.join(OUT_DIR, "pistol_m9.glb"),
              {"Body": [p_body], "Magazine": [p_mag], "Hands": [p_hands], "Pump": []},
              p_markers)
    render_preview({"Body": [p_body], "Magazine": [p_mag], "Hands": [p_hands]},
                   os.path.join(PREVIEW_DIR, "pistol_m9.png"), name="pistol")

    s_body, s_mag, s_hands, s_markers, s_pump = build_shotgun()
    write_glb(os.path.join(OUT_DIR, "shotgun_m870.glb"),
              {"Body": [s_body], "Magazine": [], "Hands": [s_hands], "Pump": [s_pump]},
              s_markers)
    render_preview({"Body": [s_body], "Pump": [s_pump], "Hands": [s_hands]},
                   os.path.join(PREVIEW_DIR, "shotgun_m870.png"), name="shotgun")

    for f in sorted(os.listdir(OUT_DIR)):
        p = os.path.join(OUT_DIR, f)
        print(f"{f}: {os.path.getsize(p) / 1024:.1f} KB")
    print("previews in", PREVIEW_DIR)


if __name__ == "__main__":
    main()
