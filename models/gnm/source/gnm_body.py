"""Packs all of GNM Body (https://github.com/google/GNM, Apache 2.0) into models/gnm/body.bin, which
lua/gnm/body_model.lua of the addon gnm_head reads. Needs numpy and scipy, and the same files as gnm_head.py.

    OUT=game.json luajit glw lua addons/goluwa-assets/models/gnm/source/makehuman.lua
    python3 gnm_body.py <gnm_body.npz> <game.json> <human.json of photohuman> ../body.bin

It is as head.bin (gnm_head.py says what that is), with components of the whole body, and what puts it on the skeleton of the
characters of the game (gnm_pose.py). The people in it stand as they do in GNM, each with joints of their own, and what the header has for a body brings
them onto the bones of that. Meters from the middle between the hips on the floor, x is their left, y up, z forward.

A line of json, then a zlib stream with these arrays, all little endian. The points are those of the skin, the middle of the left and of the right eyeball,
one that is {radius of the left one, that of the right one, 0}, those of the teeth, the gums and the tongue, and then the joints, with the heels as two more.
    mean        float32, x y z of each point: the average person
    scales      float32 for each component
    basis       int16 times the scale of its component: for each point, for x, y and z, all components
    mirror      uint16, for each point the one on the other side
    joints      uint8, for each point of the skin the 4 joints that move it most
    shares      uint8, how much each of those does, 255 in all
    corners     uint16, for each vertex that is drawn the point it is at
    skin_uvs    float32, u and v of each of those on the texture of the heads or of the bodies of our makehuman bodies. v goes up
    quads       uint16, 4 vertices each, counterclockwise seen from outside. The first head_quads of them have the texture of the heads
    and what gnm_face.py says
"""
import json
import sys
import zlib

import numpy as np

import gnm_face
import gnm_pose
import gnm_skin

COMPONENTS = 128
# how much more the head counts when it is chosen what is left out, as it is looked at the most
HEAD = 3
# how far their head can be from ours where its texture still goes, in meters
REACH = 0.004
# how close somebody is to be to our bodies, in meters, and for how many places that counts, against how likely they are
CLOSE, SURE = 0.01, 300

data = np.load(sys.argv[1])
names = [str(name) for name in data["vertex_group_names"]]
groups = data["vertex_groups"] > 0
group = lambda name: groups[names.index(name)]
joints = [str(name) for name in data["joint_names"]]
template = data["template_vertex_positions"].astype(np.float64)
joint_template = data["template_joint_positions"].astype(np.float64)
identity = [str(name) for name in data["identity_names"]]
used = [i for i, name in enumerate(identity) if name.startswith(("skel_", "body_", "face_"))]
bones = len(data["skeletal_pca_mapping"])


def get_ways(array):
    """what is one standard deviation of each way in which people differ: the lengths of the bones have their own"""
    ways = array[used].astype(np.float64)
    ways[:bones] = np.tensordot(data["skeletal_pca_mapping"], ways[:bones], 1)
    return ways


skin = np.nonzero(group("skin"))[0]
vertex_ways = get_ways(data["vertex_identity_basis"])
joints, parents, heels = gnm_pose.add_heels(joints, data["joint_parent_indices"], joint_template, template)
joint_template = np.concatenate([joint_template, template[heels]])
all_joints = np.concatenate([get_ways(data["joint_identity_basis"]), vertex_ways[:, heels]], axis=1)
mean, basis = [template[skin]], [vertex_ways[:, skin]]
radii, radii_basis = np.zeros((1, 3)), np.zeros((len(used), 1, 3))

for index, side in enumerate(("left_eye", "right_eye")):
    joint = joints.index(side)
    mean.append(joint_template[joint][None])
    basis.append(all_joints[:, joint][:, None])
    # the sphere without the cornea
    ball = np.nonzero(group(side) & group("scleras"))[0]
    out = template[ball] - joint_template[joint]
    length = np.linalg.norm(out, axis=1)
    radii[0, index] = length.mean()
    radii_basis[:, 0, index] = ((vertex_ways[:, ball] - all_joints[:, joint][:, None]) * (out / length[:, None])).sum(2).mean(1)

mouth, mouth_quads, mouth_kinds = gnm_face.get_mouth(data)
mean = np.concatenate(mean + [radii, template[mouth], joint_template])
basis = np.concatenate(basis + [radii_basis, vertex_ways[:, mouth], all_joints], axis=1)
points, count = len(mean), len(skin)
first_mouth = count + 3
first_joint = first_mouth + len(mouth)

counts = np.ones(points)
counts[:count][group("head")[skin]] = HEAD
# they go along with the rest, and do not count for what the components are
counts[first_mouth:first_joint] = 0
flat = basis.reshape(len(used), -1)
weighted = (basis * counts[None, :, None]).reshape(len(used), -1)
# the principal components, largest first. Any turn of the ways is again one standard deviation of each
_, mixes = np.linalg.eigh(weighted @ weighted.T)
mixes = mixes[:, ::-1]
left_out = (mixes[:, COMPONENTS:].T @ flat).reshape(-1, points, 3)
shapes = mixes[:, :COMPONENTS].T @ flat
error = np.sqrt((left_out[:, :count] ** 2).sum((0, 2))) * 1000
on_head = group("head")[skin]
for name, some in (("head", on_head), ("body", ~on_head)):
    print("left out of the %s: %.2f mm, at most %.2f mm" % (name, np.sqrt((error[some] ** 2).mean()), error[some].max()))

scales = np.abs(shapes).max(1) / 32767
packed = np.round(shapes / scales[:, None]).astype("<i2").reshape(COMPONENTS, points, 3).transpose(1, 2, 0)

place = np.full(len(template), -1)
place[skin] = np.arange(count)
place[mouth] = np.arange(len(mouth)) + first_mouth
other_side = [joints.index(name.replace("left", "?").replace("right", "left").replace("?", "right")) for name in joints]
mirror = np.concatenate([place[data["mirror_indices"][skin]], [count + 1, count, count + 2], place[data["mirror_indices"][mouth]], np.array(other_side) + first_joint])
assert (mirror >= 0).all() and (mirror[mirror] == np.arange(points)).all()

weights = data["skinning_weights"][:, skin].T.astype(np.float64)
order = np.argsort(-weights, axis=1)[:, :4]
most = np.take_along_axis(weights, order, 1)
print("joints left out of the points: at most %.3f" % (1 - most.sum(1) / weights.sum(1)).max())
most /= most.sum(1)[:, None]
shares = np.round(most * 255)
shares[:, 0] += 255 - shares.sum(1)

with open(sys.argv[2]) as file:
    skeletons = json.load(file)["bones"]

four = np.zeros((len(joints), count))
np.put_along_axis(four, order.T, (shares / 255).T, 0)
poses = {body: gnm_pose.Pose(joints, parents, joint_template, skeletons, body) for body in ("male", "female")}
amounts = {body: pose.fit(all_joints) for body, pose in poses.items()}
components = shapes.reshape(COMPONENTS, points, 3)


def stand(body, some, moves, joint_moves):
    """the person who has the bones of a body on its skeleton, and what moves do to that"""
    person = template[skin][some] + np.tensordot(amounts[body], vertex_ways[:, skin[some]], 1)
    return poses[body].apply(four[:, some], person, moves, joint_moves)


standing = stand("male", np.arange(count), np.zeros((1, count, 3)), np.zeros((1, len(joints), 3)))[0]
quads = place[data["quads"]]
quads = quads[((quads >= 0) & (quads < count)).all(1)]
head_coordinates, away = gnm_skin.get_coordinates(data, sys.argv[2])
is_head = (away[skin][quads] < REACH).all(1)
# without holes where a place is a little further off
lowest = template[skin][quads[is_head]][:, :, 1].min()
is_head |= group("head")[skin][quads].all(1) & (template[skin][quads][:, :, 1].min(1) > lowest + 0.05)
quads = np.concatenate([quads[is_head], quads[~is_head]])
head_quads = int(is_head.sum())
triangles = gnm_skin.split(quads)
head_uvs = gnm_skin.get_corners(head_coordinates[skin], quads[:head_quads])
body_uvs, ours = gnm_skin.get_body_corners(standing, triangles, quads[head_quads:], sys.argv[2], "male")
assert not np.isnan(head_uvs).any()
corners = np.c_[
    quads.reshape(-1),
    np.round(np.concatenate([head_uvs, body_uvs]).reshape(-1, 2) * 65536),
    # one with the texture of the head is never also one of the body
    np.repeat(np.arange(len(quads)) >= head_quads, 4),
]
vertices, numbers = np.unique(corners, axis=0, return_inverse=True)


def get_typical(body):
    """gnm does not know men from women. The most likely person who looks like our makehuman body, as weights of the components"""
    some = np.nonzero(~np.isnan(ours[body][:, 0]))[0][::4]
    base, moves = stand(body, some, components[:, some], components[:, first_joint:])
    base -= np.tensordot(amounts[body] @ mixes[:, :COMPONENTS], moves, 1)
    rows = moves.reshape(COMPONENTS, -1) * np.sqrt(SURE / len(some)) / CLOSE
    goal = (ours[body][some] - base).reshape(-1) * np.sqrt(SURE / len(some)) / CLOSE
    found = np.linalg.solve(rows @ rows.T + np.eye(COMPONENTS), rows @ goal)
    off = np.linalg.norm(base + np.tensordot(found, moves, 1) - ours[body][some], axis=1) * 1000
    print("%s: %.1f mm off, %.1f away from the average, at most %.1f in one way" % (body, off.mean(), np.linalg.norm(found), np.abs(found).max()))
    return found


bodies = {}
for body, pose in poses.items():
    bodies[body] = {
        "typical": get_typical(body).tolist(),
        "fitted": pose.fitted.tolist(),
        "final": pose.final.tolist(),
        "turned": pose.turned.reshape(-1, 9).tolist(),
        "anchors": pose.anchors,
        "ways": [pose.get_ways(joint).tolist() for joint in range(len(joints))],
        # the weights of who it was fitted with
        "weights": (amounts[body] @ mixes[:, :COMPONENTS]).tolist(),
    }

edge, inner = (place[row] for row in gnm_skin.get_lids(data))
expressions, moves = gnm_face.pack(gnm_face.get_expressions(sys.argv[3], data), place, mouth_quads, mouth_kinds)
header = {
    "version": 2,
    "mouth_quads": len(mouth_quads),
    "expressions": expressions,
    "points": points,
    "skin": count,
    "components": COMPONENTS,
    "vertices": len(vertices),
    "quads": len(quads),
    "head_quads": head_quads,
    "joints": joints,
    # their name on the skeleton of the game, without ValveBiped.Bip01_
    "bones": [gnm_pose.get_bone(name) for name in joints],
    "ears": gnm_face.get_ears(data, place),
    "lids": [
        {"edge": edge.tolist(), "inner": inner.tolist()},
        {"edge": mirror[edge].tolist(), "inner": mirror[inner].tolist()},
    ],
    "bodies": bodies,
}
arrays = [
    mean.astype("<f4"),
    scales.astype("<f4"),
    packed,
    mirror.astype("<u2"),
    order.astype("u1"),
    shares.astype("u1"),
    vertices[:, 0].astype("<u2"),
    (vertices[:, 1:3] / 65536).astype("<f4"),
    numbers.reshape(-1).astype("<u2"),
    *moves,
]
with open(sys.argv[4], "wb") as file:
    file.write(json.dumps(header).encode() + b"\n")
    file.write(zlib.compress(b"".join(array.tobytes() for array in arrays), 6))
print({key: value for key, value in header.items() if isinstance(value, int)})
