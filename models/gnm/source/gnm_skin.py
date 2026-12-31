"""Finds where each point of the head of GNM is on the texture that the heads of our makehuman bodies have, so that their skin
(lua/gnm/skin.lua) fits on it. The same for what is below the head with the texture of the bodies. Used by gnm_head.py and gnm_body.py, needs numpy and scipy.

The makehuman head is bent until it lies on the average head of GNM (Amberg et al. 2007, Optimal Step Nonrigid ICP Algorithms for Surface
Registration): every point has an affine transform of its own that wants to be like those of its neighbours, less and less so. The edges of
both have the same three holes, the eyes and the mouth, which are put onto each other from corner to corner.
Then a point of GNM has the coordinates of the place of the bent head that is the closest and faces the same way
"""
import json

import numpy as np
import scipy.sparse as sp
from scipy.sparse.csgraph import connected_components
from scipy.sparse.linalg import splu
from scipy.spatial import cKDTree

# HEAD_SIZE of lua/body/makehuman.lua, how far down the part goes that is seen from the outside, and where its middle is
SIZE, DOWN, MIDDLE = 1372, 723, 685.5
STIFFNESS = [80, 40, 20, 10, 5, 3, 2, 1.2, 0.8]
ROUNDS = 6
# what a hole counts against a point of the surface
HOLES = 12


def get_loops(faces):
    edges = {(a, b) for face in faces for a, b in zip(face, np.roll(face, -1))}
    after = {a: b for a, b in edges if (b, a) not in edges}
    loops = []
    while after:
        first = next(iter(after))
        loop, point = [first], after.pop(first)
        while point != first and point in after:
            loop.append(point)
            point = after.pop(point)
        loops.append(np.array(loop))
    return loops


def get_normals(points, triangles):
    a, b, c = (points[triangles[:, i]] for i in range(3))
    ways = np.cross(b - a, c - a)
    out = np.zeros_like(points)
    for i in range(3):
        np.add.at(out, triangles[:, i], ways)
    return out / np.maximum(np.linalg.norm(out, axis=1), 1e-20)[:, None]


def split(faces):
    return np.concatenate([faces[:, [0, 1, 2]], faces[:, [0, 2, 3]]])


def split_uvs(uvs):
    return np.concatenate([uvs[:, [0, 1, 2]], uvs[:, [0, 2, 3]]])


def closest(place, triangles_points):
    """the closest place on each of some triangles, as shares of their corners"""
    a, b, c = (triangles_points[..., i, :] for i in range(3))
    ab, ac, ap = b - a, c - a, place - a
    dot = lambda x, y: (x * y).sum(-1)
    d00, d01, d11, d20, d21 = dot(ab, ab), dot(ab, ac), dot(ac, ac), dot(ap, ab), dot(ap, ac)
    whole = np.maximum(d00 * d11 - d01 * d01, 1e-24)
    v, w = (d11 * d20 - d01 * d21) / whole, (d00 * d21 - d01 * d20) / whole
    shares = np.stack([1 - v - w, v, w], -1)
    inside = (shares >= 0).all(-1)
    best = np.where(inside[..., None], shares, 0)
    far = np.where(inside, np.linalg.norm((best[..., None] * triangles_points).sum(-2) - place, axis=-1), np.inf)
    # or on one of its sides
    for i, j in ((0, 1), (1, 2), (2, 0)):
        p, q = triangles_points[..., i, :], triangles_points[..., j, :]
        t = np.clip(dot(place - p, q - p) / np.maximum(dot(q - p, q - p), 1e-24), 0, 1)
        off = np.linalg.norm(p + (q - p) * t[..., None] - place, axis=-1)
        side = np.zeros_like(shares)
        side[..., i], side[..., j] = 1 - t, t
        nearer = off < far
        best, far = np.where(nearer[..., None], side, best), np.where(nearer, off, far)
    return best, far


def project(places, ways, points, triangles, most_turned=0.3, count=40):
    """the closest place on a surface that faces the same way: the triangle, its shares, and how far it is"""
    normals = np.cross(points[triangles[:, 1]] - points[triangles[:, 0]], points[triangles[:, 2]] - points[triangles[:, 0]])
    normals /= np.maximum(np.linalg.norm(normals, axis=1), 1e-20)[:, None]
    near = cKDTree(points[triangles].mean(1)).query(places, count)[1]
    shares, far = closest(places[:, None], points[triangles[near]])
    turned = (normals[near] * ways[:, None]).sum(-1) < most_turned
    pick = np.argmin(far + turned * 1.0, 1)
    row = np.arange(len(places))
    return near[row, pick], shares[row, pick], far[row, pick], turned[row, pick]


def walk(points, loop, corners, others):
    """the places on a loop, cut at two corners, that are as far along it as each point of another loop: positions for others"""
    out = np.zeros((len(others[1]), 3))
    halves = []
    for positions, cycle, cuts in ((points, loop, corners), (others[0], others[1], others[2])):
        start, end = (int(np.nonzero(cycle == cut)[0][0]) for cut in cuts)
        count = len(cycle)
        ways = [
            [(start + i) % count for i in range((end - start) % count + 1)],
            [(start - i) % count for i in range((start - end) % count + 1)],
        ]
        # the upper one first
        ways.sort(key=lambda way: -positions[cycle[way]][:, 1].mean())
        halves.append([])
        for way in ways:
            line = positions[cycle[way]]
            along = np.r_[0, np.cumsum(np.linalg.norm(np.diff(line, axis=0), axis=1))]
            halves[-1].append((way, line, along / along[-1]))
    for (_, line, along), (way, _, wanted) in zip(*halves):
        for axis in range(3):
            out[way, axis] = np.interp(wanted, along, line[:, axis])
    return out


def bend(points, faces, target, target_triangles, held, held_at, loose, stiffnesses=STIFFNESS, reach=0.03):
    """a surface bent until it lies on another. held are points that go to held_at, loose are those that hardly count"""
    triangles = split(faces)
    middle_at = points.mean(0)
    count = len(points)
    is_used = np.zeros(count, bool)
    is_used[np.unique(triangles)] = True
    edges = np.unique(np.sort(np.concatenate([faces[:, [i, (i + 1) % 4]] for i in range(4)]), axis=1), axis=0)
    incidence = sp.csr_matrix(
        (np.r_[np.full(len(edges), -1.0), np.ones(len(edges))], (np.tile(np.arange(len(edges)), 2), edges.T.reshape(-1))),
        (len(edges), count),
    )
    # in units of 5 cm, so that turning and moving count about the same
    unit = 0.05
    homogeneous = np.c_[(points - middle_at) / unit, np.ones(count)]
    place = sp.csr_matrix(
        (homogeneous.reshape(-1), (np.repeat(np.arange(count), 4), np.arange(count * 4))), (count, count * 4)
    )
    smooth = sp.kron(incidence, sp.eye(4)).tocsr()
    now = points.copy()

    for stiffness in stiffnesses:
        for _ in range(ROUNDS):
            ways = get_normals(now, triangles)
            found, shares, far, wrong = project(now, ways, target, target_triangles, 0.5)
            goal = (target[target_triangles[found]] * shares[..., None]).sum(1)
            weight = (is_used & ~wrong & (far < reach)).astype(float)
            weight[held] = 0
            weight[loose] *= 0.2
            weights = np.r_[weight, np.full(len(held), HOLES), np.full(count, 1e-4)]
            rows = sp.vstack([smooth * stiffness * 0.3, sp.diags(weights) @ sp.vstack([place, place[held], place])])
            goals = np.r_[(goal - middle_at) / unit, (held_at - middle_at) / unit, (now - middle_at) / unit] * weights[:, None]
            goals = np.r_[np.zeros((smooth.shape[0], 3)), goals]
            solved = splu((rows.T @ rows + sp.eye(count * 4) * 1e-9).tocsc()).solve(rows.T @ goals)
            now = (place @ solved) * unit + middle_at
    print("the surface is %.2f mm off, %.2f for 99%%" % (far[weight > 0].mean() * 1000, np.percentile(far[weight > 0], 99) * 1000))
    return now


def get_coordinates(data, path):
    """u and v for each point of gnm that is on the head, nan for the others, and how far the bent head is from each"""
    names = [str(name) for name in data["vertex_group_names"]]
    groups = data["vertex_groups"] > 0
    group = lambda name: groups[names.index(name)]
    target = data["template_vertex_positions"].astype(np.float64)
    outside = group("head") & group("skin") & ~group("mouth_sock") & ~group("eye_sockets")
    quads = data["quads"][outside[data["quads"]].all(1)]
    target_triangles = split(quads)
    target_normals = get_normals(target, target_triangles)
    target_loops = [loop for loop in get_loops(quads) if target[loop][:, 1].min() > 1.5]

    with open(path) as file:
        game = json.load(file)

    source = game["head"]
    uvs = np.array(source["uvs"])
    down = uvs[:, 0] * SIZE
    faces = np.array(source["faces"])
    faces = faces[(down[faces] < DOWN + 1).all(1)]
    # the average head is between the two. Forward is x there, and their left is -z
    average = (np.array(game["bodies"]["male"]) + np.array(game["bodies"]["female"])) / 2
    average = np.stack([-average[:, 2], average[:, 1], average[:, 0]], 1)
    # a point that is more than once on the texture is one
    _, first, same = np.unique(np.array(source["points"]), return_index=True, return_inverse=True)
    points = average[np.array(source["points"])[first]]
    welded = same[faces]
    triangles = split(welded)
    used = np.unique(triangles)
    source_loops = [loop for loop in get_loops(welded) if points[loop][:, 1].min() > points[used][:, 1].min() + 0.03]
    assert len(source_loops) == 3 and len(target_loops) == 3

    # the holes from the right to the left: an eye, the mouth, an eye
    by_side = lambda positions: lambda loop: positions[loop][:, 0].mean()
    source_loops.sort(key=by_side(points))
    target_loops.sort(key=by_side(target))
    corners = lambda positions, loop: (loop[np.argmin(positions[loop][:, 0])], loop[np.argmax(positions[loop][:, 0])])
    held, held_at = [], []
    for ours, theirs in zip(source_loops, target_loops):
        held.append(ours)
        held_at.append(walk(target, theirs, corners(target, theirs), (points, ours, corners(points, ours))))
    held, held_at = np.concatenate(held), np.concatenate(held_at)

    # to about the same place and size
    middle, middle_at = points[held].mean(0), held_at.mean(0)
    size = np.sqrt(((held_at - middle_at) ** 2).sum() / ((points[held] - middle) ** 2).sum())
    turned = np.linalg.svd((held_at - middle_at).T @ (points[held] - middle))
    rotation = turned[0] @ np.diag([1, 1, np.linalg.det(turned[0] @ turned[2])]) @ turned[2]
    points = (points - middle) @ rotation.T * size + middle_at

    # their edge at the neck may be anywhere on the neck
    bottom = np.concatenate([loop for loop in get_loops(welded) if points[loop][:, 1].min() < points[used][:, 1].min() + 0.02])
    now = bend(points, welded, target, target_triangles, held, held_at, bottom)

    # back from each point of gnm
    ids = np.nonzero(outside)[0]
    found, shares, far, wrong = project(target[ids], target_normals[ids], now, triangles, 0.2)
    corner_uvs = uvs[split(faces)[found]]
    out = np.full((len(target), 2), np.nan)
    out[ids] = (corner_uvs * shares[..., None]).sum(1)
    away = np.full(len(target), np.inf)
    away[ids] = np.where(wrong, np.inf, far)
    print("%d of %d points face another way" % (wrong.sum(), len(ids)))

    # both sides the same: how far off the middle a place is, and the same way down
    mirror = data["mirror_indices"]
    middle_v = 1 - MIDDLE / SIZE
    off = out[:, 1] - middle_v
    left = np.sign(target[:, 0] - target[mirror][:, 0])
    across = np.abs(off)
    # at the middle the other one can be on the other side of the seam at the back or of the nose
    fits = ids[outside[mirror[ids]]]
    out[fits, 0] = (out[fits, 0] + out[mirror[fits], 0]) / 2
    even = (across[fits] + across[mirror[fits]]) / 2
    # which way v goes there
    way = np.sign(np.median(off[ids] * left[ids]))
    out[fits, 1] = middle_v + np.where(fits == mirror[fits], 0, way * left[fits]) * even
    # those on the middle at the back are at the seam, where all are far off it
    centre = fits[fits == mirror[fits]]
    out[centre, 1] = middle_v + np.where(even[fits == mirror[fits]] > 0.25, even[fits == mirror[fits]], 0)

    # what is in the mouth and behind the lids has the color of the edge
    inner = np.nonzero(group("head") & group("skin") & ~outside)[0]
    edge = np.concatenate(target_loops)
    out[inner] = out[edge[cKDTree(target[edge]).query(target[inner])[1]]]
    away[inner] = 0
    return out, away


def get_body_corners(points, triangles, quads, path, body):
    """u and v on the texture of the bodies for each corner of each quad, for points that stand as that body does. Its parts are apart on
    the texture, and a quad is on one of them as a whole. Most of the trunk, the upper arms and the thighs are one place there without anything on it.
    Also where the points are on each of the bodies"""
    with open(path) as file:
        game = json.load(file)

    source = game["skin"]
    uvs, faces = np.array(source["uvs"]), np.array(source["faces"])
    places = np.array(game["bodies"][body])
    places = np.stack([-places[:, 2], places[:, 1], places[:, 0]], 1)
    _, first, same = np.unique(np.array(source["points"]), return_index=True, return_inverse=True)
    welded, places = same[faces], places[np.array(source["points"])[first]]
    _, first, again = np.unique(places.round(6), axis=0, return_index=True, return_inverse=True)
    welded, places = again.reshape(-1)[welded], places[first]
    top = np.nonzero(places[:, 1] > places[:, 1].max() - 0.03)[0]
    now = bend(places, welded, points, triangles, np.zeros(0, int), np.zeros((0, 3)), top, [40, 20, 10, 6, 4], 0.05)
    # the parts of the texture, by what hangs together on it. A face without anything has all of its corners at one place
    face_uvs = uvs[faces]
    empty = np.ptp(face_uvs, axis=1).max(1) < 1e-6
    edges = np.concatenate([faces[~empty][:, [i, (i + 1) % 4]] for i in range(4)])
    links = sp.coo_matrix((np.ones(len(edges)), (edges[:, 0], edges[:, 1])), (len(uvs), len(uvs)))
    part_of = connected_components(links, directed=False)[1][faces[:, 0]]
    part_of[empty] = -1
    source_triangles, triangle_uvs = split(welded), split_uvs(face_uvs)
    normals = get_normals(points, triangles)
    middle, ways = points[quads].mean(1), normals[quads].sum(1)
    ways /= np.linalg.norm(ways, axis=1)[:, None]
    found, _, far, wrong = project(middle, ways, now, source_triangles, 0.2)
    print("%d of %d quads of the body face another way, %.1f mm off" % (wrong.sum(), len(quads), far[~wrong].mean() * 1000))
    parts = np.tile(part_of, 2)
    out = np.zeros((len(quads), 4, 2))
    out[:] = face_uvs[empty][0, 0] if empty.any() else 0
    for part in np.unique(part_of):
        some = np.nonzero(parts[found] == part)[0]
        if part < 0 or not len(some):
            continue
        ids = np.unique(quads[some])
        own = parts == part
        count = min(40, own.sum())
        at, shares, _, _ = project(points[ids], normals[ids], now, source_triangles[own], 0.2, count)
        at_uvs = np.zeros((len(points), 2))
        at_uvs[ids] = (triangle_uvs[own][at] * shares[..., None]).sum(1)
        out[some] = at_uvs[quads[some]]
    print("%d parts, %.0f%% of the quads have nothing on them" % (len(np.unique(part_of)) - 1, (parts[found] < 0).mean() * 100))
    # where the points of the average are on the bodies as they are, nan for the head
    found, shares, far, wrong = project(points, normals, now, source_triangles, 0.2)
    good = ~wrong & (far < 0.003) & (points[:, 1] < now[:, 1].max() - 0.02)
    on = {}
    for name, own in game["bodies"].items():
        own = np.array(own)
        own = np.stack([-own[:, 2], own[:, 1], own[:, 0]], 1)[np.array(source["points"])]
        own = own[split(faces)]
        on[name] = np.where(good[:, None], (own[found] * shares[..., None]).sum(1), np.nan)
    return out, on


def get_lids(data):
    """the edge of the lids of the left eye that is seen, and next to each point of it the one that lies against the eyeball"""
    names = [str(name) for name in data["vertex_group_names"]]
    groups = data["vertex_groups"] > 0
    group = lambda name: groups[names.index(name)]
    points = data["template_vertex_positions"].astype(np.float64)
    skin = group("head") & group("skin")
    outside = skin & ~group("mouth_sock") & ~group("eye_sockets")
    # the row between the two is the end of the outside
    middle = max(get_loops(data["quads"][outside[data["quads"]].all(1)]), key=lambda loop: points[loop][:, 0].mean() if points[loop][:, 1].min() > 1.5 else -1)
    near = {}
    for quad in data["quads"][skin[data["quads"]].all(1)]:
        for i in range(4):
            near.setdefault(quad[i], set()).update((quad[i - 1], quad[(i + 1) % 4]))
    rows = []
    for allowed in (outside, ~outside):
        row = [[other for other in near[point] if allowed[other] and other not in middle] for point in middle]
        for i, found in enumerate(row):
            if len(found) != 1:
                # in the corners there can be more than one, or none
                around = [points[row[j % len(row)][0]] for j in (i - 1, i + 1) if len(row[j % len(row)]) == 1]
                found = found or [middle[i]]
                goal = np.mean(around, 0) if around else points[middle[i]]
                row[i] = [min(found, key=lambda other: np.linalg.norm(points[other] - goal))]
        rows.append([found[0] for found in row])
    return rows


def get_corners(coordinates, quads):
    """the coordinates for each corner of each quad: at the seam at the back they go on over the edge"""
    out = coordinates[quads].copy()
    middle_v = 1 - MIDDLE / SIZE
    apart = (out[..., 1].max(1) - out[..., 1].min(1)) > 0.5
    for quad in np.nonzero(apart)[0]:
        off = out[quad, :, 1] - middle_v
        side = 1 if (off > 0).sum() >= 2 else -1
        out[quad, :, 1] = middle_v + side * np.abs(off)
    return out
