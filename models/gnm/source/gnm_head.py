"""Packs the head of GNM Body (https://github.com/google/GNM, Apache 2.0) into models/gnm/head.bin for gnm_fine.py,
the game only needs body.bin. Needs numpy and scipy.

    OUT=game.json luajit glw lua addons/goluwa-assets/models/gnm/source/makehuman.lua
    python3 gnm_head.py <gnm_body.npz> <game.json> <human.json of photohuman> ../head.bin

gnm_body.npz is https://huggingface.co/google/gnm-v4/resolve/main/v4_0/gnm_body.npz, sha256
262c7a3ff1a3b28926b3b251324a58c465eace7a8d1950c9da28f41db3556353

What makes the heads of people different is in three sets of shapes there, how long the bones are (skel), the body and what is left
of the face, and most of it is in the first two. Here they are one: the principal components of all of them on the head, seen from its joint,
the largest first. As those of GNM a component is one standard deviation at 1, and they are independent of each other.

The file is a line of json and then a zlib stream with these arrays after each other, all little endian. The points are those of the
skin, then the middle of the left and of the right eyeball, then one that is not a place but {radius of the left one, that of the right one, 0},
and then those of the teeth, the gums and the tongue.
Meters from the joint of the head, x is their left, y up, z forward.
    mean        float32, x y z of each point: the average head
    scales      float32 for each component
    basis       int16 times the scale of its component: for each point, for x, y and z, all components
    mirror      uint16, for each point the one on the other side
    corners     uint16, for each vertex that is drawn the point it is at
    uvs         float32, u and v of each of those. v goes up
    skin_uvs    float32, the same on the texture of the heads of our makehuman bodies (gnm_skin.py), as their vertices have it
    quads       uint16, 4 vertices each, counterclockwise seen from outside
    to_gnm      float32, for each component how much it is of each identity parameter of GNM (parameters in the header)
    and what gnm_face.py says
"""
import json
import sys
import zlib

import numpy as np

import gnm_face
import gnm_skin

COMPONENTS = 128

data = np.load(sys.argv[1])
names = [str(name) for name in data["vertex_group_names"]]
groups = data["vertex_groups"] > 0
group = lambda name: groups[names.index(name)]
joints = [str(name) for name in data["joint_names"]]
template = data["template_vertex_positions"].astype(np.float64)
joint_template = data["template_joint_positions"].astype(np.float64)
head = joints.index("head")
origin = joint_template[head]
# what is seen from the head, so that a longer spine does not move it
moves = data["joint_identity_basis"][:, head][:, None].astype(np.float64)
vertex_basis = data["vertex_identity_basis"] - moves
joint_basis = data["joint_identity_basis"] - moves

skin = np.nonzero(group("head") & group("skin"))[0]
mean = [template[skin] - origin]
basis = [vertex_basis[:, skin]]
radii, radii_basis = np.zeros((1, 3)), np.zeros((len(vertex_basis), 1, 3))

for index, side in enumerate(("left_eye", "right_eye")):
    joint = joints.index(side)
    mean.append((joint_template[joint] - origin)[None])
    basis.append(joint_basis[:, joint][:, None])
    # the sphere without the cornea
    ball = np.nonzero(group(side) & group("scleras"))[0]
    out = template[ball] - joint_template[joint]
    length = np.linalg.norm(out, axis=1)
    radii[0, index] = length.mean()
    way = out / length[:, None]
    radii_basis[:, 0, index] = ((vertex_basis[:, ball] - joint_basis[:, joint][:, None]) * way).sum(2).mean(1)

mean = np.concatenate(mean + [radii])
basis = np.concatenate(basis + [radii_basis], axis=1)
points = len(mean)
mouth, mouth_quads, mouth_kinds = gnm_face.get_mouth(data)

# rows are independent and of one standard deviation: the lengths of the bones through their own components, the body and the face
bones = len(data["skeletal_pca_mapping"])
identity = [str(name) for name in data["identity_names"]]
used = [i for i, name in enumerate(identity) if name.startswith(("skel_", "body_", "face_"))]
to_identity = np.eye(len(used))
to_identity[:bones, :bones] = data["skeletal_pca_mapping"]
shapes = to_identity @ basis[used].reshape(len(used), -1)
mixes, sizes, ways = np.linalg.svd(shapes, full_matrices=False)
shapes = (sizes[:, None] * ways)[:COMPONENTS]
to_gnm = (mixes.T @ to_identity)[:COMPONENTS]

left_out = (sizes[COMPONENTS:, None] * ways[COMPONENTS:]).reshape(-1, points, 3)
error = np.sqrt((left_out**2).sum((0, 2))) * 1000
print("left out: %.2f mm, at most %.2f mm" % (np.sqrt((error**2).mean()), error.max()))

# the teeth and the tongue go along with that, and do not count for what the components are
mouth_shapes = mixes.T @ to_identity @ vertex_basis[used][:, mouth].reshape(len(used), -1)
shapes = np.concatenate([shapes, mouth_shapes[:COMPONENTS]], axis=1)
mean = np.concatenate([mean, template[mouth] - origin])
first_mouth, points = points, len(mean)
scales = np.abs(shapes).max(1) / 32767
packed = np.round(shapes / scales[:, None]).astype("<i2")
# all components of a point next to each other
packed = packed.reshape(COMPONENTS, points, 3).transpose(1, 2, 0)

place = np.full(len(template), -1)
place[skin] = np.arange(len(skin))
place[mouth] = np.arange(len(mouth)) + first_mouth
mirror = np.concatenate([place[data["mirror_indices"][skin]], [len(skin) + 1, len(skin), len(skin) + 2], place[data["mirror_indices"][mouth]]])
assert (mirror >= 0).all() and (mirror[mirror] == np.arange(points)).all()

inside = ((place[data["quads"]] >= 0) & (place[data["quads"]] < len(skin))).all(1)
skin_uvs = gnm_skin.get_corners(gnm_skin.get_coordinates(data, sys.argv[2])[0], data["quads"][inside])
corners = np.concatenate(
    [
        place[data["quads"][inside]].reshape(-1, 1),
        np.round(data["quad_uvs"][inside].reshape(-1, 2) * 65536),
        np.round(skin_uvs.reshape(-1, 2) * 65536),
    ],
    axis=1,
)
vertices, quads = np.unique(corners, axis=0, return_inverse=True)

edge, inner = (place[row] for row in gnm_skin.get_lids(data))
assert (edge >= 0).all() and (inner >= 0).all()

expressions, moves = gnm_face.pack(gnm_face.get_expressions(sys.argv[3], data), place, mouth_quads, mouth_kinds)
header = {
    "version": 4,
    "points": points,
    "skin": len(skin),
    "mouth_quads": len(mouth_quads),
    "expressions": expressions,
    "components": COMPONENTS,
    "vertices": len(vertices),
    "quads": int(inside.sum()),
    "parameters": [identity[i] for i in used],
    # the middle between the hips is the origin of gnm, this is where the head is there
    "origin": origin.tolist(),
    # around the opening, points of the left eye and of the right one
    "ears": gnm_face.get_ears(data, place),
    "lids": [
        {"edge": edge.tolist(), "inner": inner.tolist()},
        {"edge": mirror[edge].tolist(), "inner": mirror[inner].tolist()},
    ],
}
arrays = [
    mean.astype("<f4"),
    scales.astype("<f4"),
    packed,
    mirror.astype("<u2"),
    vertices[:, 0].astype("<u2"),
    (vertices[:, 1:3] / 65536).astype("<f4"),
    (vertices[:, 3:] / 65536).astype("<f4"),
    quads.reshape(-1).astype("<u2"),
    to_gnm.astype("<f4"),
    *moves,
]
with open(sys.argv[4], "wb") as file:
    file.write(json.dumps(header).encode() + b"\n")
    file.write(zlib.compress(b"".join(array.tobytes() for array in arrays), 9))
print({key: value for key, value in header.items() if key not in ("parameters", "lids", "expressions")}, "radius", radii)
