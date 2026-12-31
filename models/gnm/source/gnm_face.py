"""What gnm_head.py and gnm_body.py have in common of what moves in a face: the teeth, the gums and the tongue, and the expressions.

GNM Body has expressions, but as components without a meaning. Those of its variant for headsets are single muscles with names, and photohuman
(MIT, https://github.com/xl0/photohuman) has them on the same mesh in assets/human.json and human.bin.

What they add to the end of a file:
    mouth_quads     uint16, 4 points each, counterclockwise seen from outside
    mouth_kinds     uint8, for each of those 0 for teeth, 1 for gums and 2 for the tongue
    for each expression of the header
        points      uint16, those that it moves
        moves       int16 times its scale, x y z for each of those
"""
import json
import os

import numpy as np


def get_mouth(data):
    """the points, quads of points and what each quad is"""
    names = [str(name) for name in data["vertex_group_names"]]
    group = lambda name: data["vertex_groups"][names.index(name)] > 0
    teeth, gums, tongue = group("teeth"), group("gums"), group("tongue")
    # some of them are in neither
    mouth = group("upper_teeth_and_gums") | group("lower_teeth_and_gums") | tongue
    quads = data["quads"][mouth[data["quads"]].all(1)]
    kinds = np.where(tongue[quads].all(1), 2, np.where(teeth[quads].sum(1) >= 3, 0, 1))
    return np.nonzero(mouth)[0], quads, kinds


def get_ears(data, place):
    """the points of the ears, on which no hair of the head grows. place has the point of each vertex of gnm, or -1"""
    names = [str(name) for name in data["vertex_group_names"]]
    points = place[data["vertex_groups"][names.index("ears")] > 0.5]
    return np.sort(points[points >= 0]).tolist()


def get_expressions(path, data):
    """{name: (vertices of gnm, how each moves in meters)} from human.json of photohuman"""
    with open(path) as file:
        info = json.load(file)
    with open(os.path.join(os.path.dirname(path), "human.bin"), "rb") as file:
        raw = file.read()

    def take(name):
        entry = info["arrays"][name]
        out = np.frombuffer(raw, entry["dtype"], int(np.prod(entry["shape"])), entry["off"]).reshape(entry["shape"])
        return out * entry["scale"] if "scale" in entry else out

    # its first vertices are all that move, in the order of gnm
    from scipy.spatial import cKDTree

    template = data["template_vertex_positions"].astype(np.float64)
    vertices = np.sort(cKDTree(template).query(take("base")[: info["nMove"]])[1])
    assert len(np.unique(vertices)) == len(vertices)
    off = np.linalg.norm(template[vertices] - take("base")[: info["nMove"]], axis=1)
    assert off.max() < 0.005, "another mesh"
    first, index, moves = take("exprOff"), take("exprIdx"), take("exprDelta")
    return {name: (vertices[index[first[i] : first[i + 1]]], moves[first[i] : first[i + 1]]) for i, name in enumerate(info["expressions"])}


def pack(expressions, place, quads, kinds):
    """for the header, and the arrays. place has the point of each vertex of gnm, or -1"""
    header, arrays = [], [place[quads].astype("<u2"), kinds.astype("u1")]
    assert (place[quads] >= 0).all()
    for name, (vertices, moves) in expressions.items():
        used = place[vertices] >= 0
        scale = np.abs(moves).max() / 32767
        header.append({"name": name, "points": int(used.sum()), "scale": float(scale)})
        arrays += [place[vertices][used].astype("<u2"), np.round(moves[used] / scale).astype("<i2")]
    return header, arrays
