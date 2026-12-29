"""Packs the base mesh of MakeHuman (CC0) into models/body/makehuman.bin, which lua/body/makehuman.lua reads, and what a face
needs to move into models/body/makehuman_face.bin.

    python3 makehuman.py <folder with the files below> ../makehuman.bin ../makehuman_face.bin

Out of https://github.com/makehumancommunity/makehuman at a8bc2d54ff0ac92e78ff71431b1023eda42bf482:
base.obj, default.mhskel, default_weights.mhw, caucasian-{male,female}-young.target and
universal-{male,female}-young-{min,average,max}muscle-{min,average,max}weight.target, and {name}-{decr,incr}.target for
those of SLIDERS. Also {name}-{side}.target for those of
FACE_SLIDERS, and {caucasian,african,asian}-{male,female}-{young,old}.target with
universal-{male,female}-old-averagemuscle-{min,average,max}weight.target for AGE and ORIGINS. In a folder faceunits in it, the targets of the pack faceunits01 (CC0) of
https://static.makehumancommunity.org/assets/assetpacks.html

The file is a line of json and then a zlib stream with these arrays after each other, all little endian. The points are the
vertices followed by the joints. An array of vectors has all x, then all y, then all z.
    positions   int16 for each body in the header, times position_scale. y is up, z is forward, x is their left. Decimeters
    uvs         uint16, over 65535: all u, then all v
    faces       uint16, 4 for each face: the vertex, as the difference from the one before
    face_uvs    the same for the uvs
    counts      uint8, how many bones each vertex has
    bones       uint8, into the bones of the header
    weights     uint8, over 255
    shapes      for each shape in the header what it adds to the points that it moves: uint16 for each of those, the point as the
                difference from the one before, and then their vectors, int16 times shape_scale
A shape is of a body with a muscle and a weight, or of a slider, for all bodies, with the side of 0 it is on

That of the face is the same kind of file, with the teeth and the tongue, which go with the head and have no weights:
    positions   as above, of the vertices of the mouth, without joints
    uvs, faces, face_uvs    as above, numbered from 0 in the mouth
    shapes      what each shape of makehuman.bin adds to the mouth, in the same order
    expressions what each of these adds at 1, by the names of ARKit. Here a point below body_vertices is the vertex of
                makehuman.bin, and the others are those of the mouth after them. The eyes are left out, as they turn
    faces       the shapes of the face in its header, numbered as expressions. They have a slider and the side of 0 it is on, and those that
                are of a body, or of one with a weight, name that. One with a second slider is there as much as both, multiplied: what
                being old changes more on one from there. The joints stay where they are
lids in its header has two rings of vertices around each eye, as points: the edge that the lashes grow from, and the inner one that
lies on the eye. Both start at the inner corner and go over the upper lid, and upper is how many are before the outer corner.
iris in it has the points around the iris of each eye, as the eyes of some bodies do not look straight ahead, and their lids are for that
"""
import json
import math
import os
import struct
import sys
import zlib

GROUPS = ("body", "helper-l-eye", "helper-r-eye")
MOUTH = ("helper-upper-teeth", "helper-lower-teeth", "helper-tongue")
# two neighbours on each ring of the lids of the left eye, from which it is followed around. The right one is its mirror
LID_RINGS = {"edge": (11480, 11479), "inner": (7762, 7763)}
# how far those around the iris are from the middle of the front of the eye, in degrees
IRIS_FROM, IRIS_TO = 15, 30
BODIES = ("male", "female")
AMOUNTS = ("min", "average", "max")
# by the names they have in lua. The ones that only make something longer are of no use, as the bones stay where they are
SLIDERS = {
    "torso_neck": "measure-neck-circ",
    "torso_shoulders": "measure-shoulder-dist",
    "torso_v_shape": "torso-vshape",
    "torso_back": "torso-muscle-dorsi",
    "torso_chest": "measure-bust-circ",
    "torso_pectorals": "torso-muscle-pectoral",
    "torso_ribs": "measure-underbust-circ",
    "torso_waist": "measure-waist-circ",
    "torso_belly": "stomach-pregnant",
    "torso_tone": "stomach-tone",
    "torso_hips": "measure-hips-circ",
    "torso_buttocks": "buttocks-volume",
    "arms_upper": "measure-upperarm-circ",
    "arms_wrists": "measure-wrist-circ",
    "legs_thighs": "measure-thigh-circ",
    "legs_knees": "measure-knee-circ",
    "legs_calves": "measure-calf-circ",
}
# what the sliders of the face are called in lua, by the part of it they start with: the name there and what it has below and above 0,
# nothing for one that only goes one way. {s} is the side, for the two that go together
FACE_SLIDERS = """
head_fat head-fat decr incr
head_width head-scale-horiz decr incr
head_height head-scale-vert decr incr
head_depth head-scale-depth decr incr
head_back head-back-scale-depth decr incr
head_angle head-angle in out
head_oval head - oval
head_round head - round
head_rectangular head - rectangular
head_square head - square
head_triangular head - triangular
head_heart head - invertedtriangular
head_diamond head - diamond
head_double_chin neck-double decr incr
forehead_height forehead-scale-vert decr incr
forehead_forward forehead-trans backward forward
forehead_bulge forehead-nubian decr incr
forehead_temples forehead-temple decr incr
brows_height eyebrows-trans down up
brows_forward eyebrows-trans backward forward
brows_angle eyebrows-angle down up
eyes_size {s}-eye-scale decr incr
eyes_apart {s}-eye-trans in out
eyes_height {s}-eye-trans down up
eyes_open_inner {s}-eye-height1 decr incr
eyes_open {s}-eye-height2 decr incr
eyes_open_outer {s}-eye-height3 decr incr
eyes_inner_corner {s}-eye-corner1 down up
eyes_outer_corner {s}-eye-corner2 down up
eyes_inner_width {s}-eye-push1 in out
eyes_outer_width {s}-eye-push2 in out
eyes_epicanthus {s}-eye-epicanthus in out
eyes_fold {s}-eye-eyefold concave convex
eyes_fold_height {s}-eye-eyefold down up
eyes_fold_angle {s}-eye-eyefold-angle down up
eyes_bags {s}-eye-bag decr incr
eyes_bags_depth {s}-eye-bag in out
eyes_bags_height {s}-eye-bag-height decr incr
nose_length nose-scale-vert decr incr
nose_width nose-scale-horiz decr incr
nose_depth nose-scale-depth decr incr
nose_height nose-trans down up
nose_forward nose-trans backward forward
nose_size nose-volume decr incr
nose_bridge_width nose-width1 decr incr
nose_middle_width nose-width2 decr incr
nose_lower_width nose-width3 decr incr
nose_tip_width nose-point-width decr incr
nose_tip_height nose-point down up
nose_base nose-base down up
nose_curve nose-curve concave convex
nose_hump nose-hump decr incr
nose_greek nose-greek decr incr
nose_compression nose-compression compress uncompress
nose_nostrils_width nose-nostrils-width decr incr
nose_nostrils_angle nose-nostrils-angle down up
nose_flaring nose-flaring decr incr
nose_septum nose-septumangle decr incr
mouth_width mouth-scale-horiz decr incr
mouth_thickness mouth-scale-vert decr incr
mouth_depth mouth-scale-depth decr incr
mouth_height mouth-trans down up
mouth_forward mouth-trans backward forward
mouth_corners mouth-angles down up
mouth_upper_height mouth-upperlip-height decr incr
mouth_upper_width mouth-upperlip-width decr incr
mouth_upper_volume mouth-upperlip-volume decr incr
mouth_upper_middle mouth-upperlip-middle down up
mouth_upper_ends mouth-upperlip-ext down up
mouth_lower_height mouth-lowerlip-height decr incr
mouth_lower_width mouth-lowerlip-width decr incr
mouth_lower_volume mouth-lowerlip-volume decr incr
mouth_lower_middle mouth-lowerlip-middle down up
mouth_lower_ends mouth-lowerlip-ext down up
mouth_bow mouth-cupidsbow decr incr
mouth_bow_width mouth-cupidsbow-width decr incr
mouth_philtrum mouth-philtrum-volume decr incr
mouth_dimples mouth-dimples in out
mouth_laugh_lines mouth-laugh-lines in out
chin_height chin-height decr incr
chin_width chin-width decr incr
chin_forward chin-prominent decr incr
chin_cleft chin-cleft decr incr
chin_jaw_width chin-bones decr incr
chin_jaw_drop chin-jaw-drop decr incr
chin_underbite chin-prognathism decr incr
chin_triangle chin - triangle
cheeks_volume {s}-cheek-volume decr incr
cheeks_bones {s}-cheek-bones decr incr
cheeks_inner {s}-cheek-inner decr incr
cheeks_height {s}-cheek-trans down up
ears_size {s}-ear-scale decr incr
ears_height {s}-ear-scale-vert decr incr
ears_depth {s}-ear-scale-depth decr incr
ears_up {s}-ear-trans down up
ears_forward {s}-ear-trans backward forward
ears_angle {s}-ear-rot backward forward
ears_wing {s}-ear-wing decr incr
ears_flap {s}-ear-flap decr incr
ears_lobe {s}-ear-lobe decr incr
ears_pointed {s}-ear-shape triangle pointed
ears_round {s}-ear-shape square round
uneven_nose nose-trans in out
uneven_mouth mouth-trans in out
""" + "".join(
    "uneven_%s_%d asym-%s-%d l r\n" % (ours, i, name, i)
    for ours, name, count in (
        ("brows", "brown", 2), ("cheeks", "cheek", 2), ("ears", "ear", 4), ("eyes", "eye", 8), ("jaw", "jaw", 3),
        ("mouth", "mouth", 2), ("nose", "nose", 4), ("temples", "temple", 2), ("skull", "top", 2),
    )
    for i in range(1, count + 1)
)
# nothing below this height is moved by those, in decimeters
FACE_LOWEST = 4
AGE, ORIGINS = "age", ("african", "asian")
# the shapes of the last two are of a whole body, and only what goes with the head is taken. It is evened out this often down the neck
HEAD_BONES = ("head", "jaw", "eye", "tongue", "levator", "oculi", "oris", "risorius", "special", "temporalis", "orbicularis")
HEAD_ROUNDS = 40
# a big chest pushes out the back even more than the front, which has a slider of its own. So much of that is left behind z
# BACK_FROM, and all of it in front of BACK_TO, in decimeters
CALM_BACK, BACK_SHARE, BACK_FROM, BACK_TO = "torso_chest", 0.3, -0.3, 0.6
# the joints that go with a slider. Wider shoulders take the arms with them, which the lua code moves back to the bones: the
# shoulder and the hip stay behind, so that the limb is wider apart at its start and as before at the elbow or knee
SLIDER_JOINTS = ("lowerarm", "wrist", "metacarpal", "finger", "lowerleg", "foot", "toe")
POSITION_SCALE, SHAPE_SCALE = 0.0005, 0.001
# around the tips of the chest, in decimeters
TIP_FROM, TIP_TO, TIP_ROUNDS = 0.25, 0.5, 30

folder, out_path, face_path = sys.argv[1:4]


def read(name):
    with open(folder + "/" + name) as file:
        return file.read()


def read_target(name):
    out = {}
    for line in read(name + ".target").splitlines():
        if line and line[0] not in "#\n":
            i, x, y, z = line.split()
            out[int(i)] = (float(x), float(y), float(z))
    return out


positions, uvs, groups, group = [], [], {name: [] for name in GROUPS + MOUTH}, None
for line in read("base.obj").splitlines():
    kind, _, rest = line.partition(" ")
    if kind == "v":
        positions.append([float(n) for n in rest.split()])
    elif kind == "vt":
        uvs.append([float(n) for n in rest.split()[:2]])
    elif kind == "g":
        group = rest.strip()
    elif kind == "f" and group in groups:
        corners = [corner.split("/") for corner in rest.split()]
        assert len(corners) == 4
        groups[group].append([(int(v) - 1, int(t) - 1) for v, t in corners])


def number(names):
    """the vertices and uvs of some groups as they are numbered in a file, and the faces with those"""
    vertex_ids, uv_ids, faces, face_uvs = {}, {}, [], []
    for name in names:
        for face in groups[name]:
            for v, t in face:
                faces.append(vertex_ids.setdefault(v, len(vertex_ids)))
                face_uvs.append(uv_ids.setdefault(t, len(uv_ids)))
    return vertex_ids, uv_ids, faces, face_uvs


vertex_ids, uv_ids, faces, face_uvs = number(GROUPS)
mouth_ids, mouth_uv_ids, mouth_faces, mouth_face_uvs = number(MOUTH)

skeleton = json.loads(read("default.mhskel"))
joints = {}
for name, bone in skeleton["bones"].items():
    for end in ("head", "tail"):
        joints[name + "/" + end] = skeleton["joints"][bone[end]]
joint_names = sorted(joints)

weights = [[] for _ in vertex_ids]
bones = []
for name, pairs in sorted(json.loads(read("default_weights.mhw"))["weights"].items()):
    used = False
    for v, weight in pairs:
        weight = round(weight * 255)
        if v in vertex_ids and weight > 0:
            weights[vertex_ids[v]].append((len(bones), weight))
            used = True
    if used:
        bones.append(name)
assert len(bones) < 256


def to_points(get):
    """of the vertices that are used, and of the joints, which are in the middle of a few of all"""
    out = [get(v) for v in vertex_ids]
    for name in joint_names:
        around = [get(v) for v in joints[name]]
        out.append([sum(column) / len(around) for column in zip(*around)])
    return out


def pack_vectors(points, scale):
    """in steps of scale, no finer than the files of makehuman"""
    numbers = [round(point[axis] / scale) for axis in range(3) for point in points]
    return struct.pack("<%dh" % len(numbers), *numbers)


def pack_shape(points):
    """only the points that it moves, returns how many those are too"""
    moved = [i for i, point in enumerate(points) if any(round(n / SHAPE_SCALE) for n in point)]
    return len(moved), pack_differences(moved) + pack_vectors([points[i] for i in moved], SHAPE_SCALE)


def pack_uvs(uv_ids):
    return struct.pack(
        "<%dH" % (len(uv_ids) * 2),
        *[round(min(max(uvs[t][axis], 0), 1) * 65535) for axis in range(2) for t in uv_ids],
    )


def write(path, header, data):
    data = b"".join(data)
    packed = zlib.compress(data, 9)
    with open(path, "wb") as file:
        file.write(json.dumps(header, separators=(",", ":")).encode() + b"\n" + packed)
    print(path, len(data), "bytes", len(packed), "packed")


def pack_differences(numbers):
    last, out = 0, []
    for n in numbers:
        out.append((n - last) & 0xFFFF)
        last = n
    return struct.pack("<%dH" % len(out), *out)


# the tips of the chest are evened out, so that they do not show through clothes
neighbours = {}
for face in groups["body"]:
    for k in range(4):
        a, b = face[k][0], face[(k + 1) % 4][0]
        neighbours.setdefault(a, set()).add(b)
        neighbours.setdefault(b, set()).add(a)


def get_tips():
    """how much of each round every vertex there takes part in"""
    target = read_target("caucasian-female-young")
    out = {}
    for bone in ("breast.L", "breast.R"):
        own = [v for v, weight in json.loads(read("default_weights.mhw"))["weights"][bone] if weight > 0.3 and v in neighbours]
        at = {v: add(positions[v], target.get(v, (0, 0, 0))) for v in own}
        tip = at[max(own, key=lambda v: at[v][2])]
        for v in own:
            distance = sum((a - b) ** 2 for a, b in zip(at[v], tip)) ** 0.5
            out[v] = max(0, min(1, (TIP_TO - distance) / (TIP_TO - TIP_FROM)))
    return {v: share for v, share in out.items() if share > 0}


def even_out(points):
    """which gives the same for a sum of points as for each of them, so shapes can be done on their own"""
    points = dict(points)
    for _ in range(TIP_ROUNDS):
        new = {}
        for v, share in tips.items():
            around = [points.get(n, (0, 0, 0)) for n in neighbours[v]]
            middle = [sum(column) / len(around) for column in zip(*around)]
            new[v] = [a + (b - a) * share * 0.5 for a, b in zip(points.get(v, (0, 0, 0)), middle)]
        points.update(new)
    return points


def add(a, b):
    return [x + y for x, y in zip(a, b)]


tips = get_tips()
data = []
mouth_positions, mouth_shapes, mouth_counts = [], [], []
for body in BODIES:
    target = read_target("caucasian-%s-young" % body)
    points = even_out({v: add(position, target.get(v, (0, 0, 0))) for v, position in enumerate(positions)})
    data.append(pack_vectors(to_points(points.__getitem__), POSITION_SCALE))
    mouth_positions.append(pack_vectors([points[v] for v in mouth_ids], POSITION_SCALE))
data += [
    pack_uvs(uv_ids),
    pack_differences(faces),
    pack_differences(face_uvs),
    bytes(len(list_) for list_ in weights),
    bytes(bone for list_ in weights for bone, _ in list_),
    bytes(weight for list_ in weights for _, weight in list_),
]
shapes = []


def calm_back(target):
    out = {}
    for v, (x, y, z) in target.items():
        t = max(0, min(1, (positions[v][2] - BACK_FROM) / (BACK_TO - BACK_FROM)))
        out[v] = (x, y, z * (BACK_SHARE + (1 - BACK_SHARE) * t * t * (3 - 2 * t)))
    return out


def add_shape(name, info):
    target = even_out(read_target(name))
    slider = info.get("slider")
    if slider == CALM_BACK:
        target = calm_back(target)
    points = to_points(lambda v: target.get(v, (0, 0, 0)))
    if slider:
        for i, joint in enumerate(joint_names):
            if not joint.startswith(SLIDER_JOINTS):
                points[len(vertex_ids) + i] = (0, 0, 0)
    info["points"], packed = pack_shape(points)
    data.append(packed)
    shapes.append(info)
    count, packed = pack_shape([target.get(v, (0, 0, 0)) for v in mouth_ids])
    mouth_counts.append(count)
    mouth_shapes.append(packed)


for body in BODIES:
    for muscle in AMOUNTS:
        for weight in AMOUNTS:
            name = "universal-%s-young-%smuscle-%sweight" % (body, muscle, weight)
            add_shape(name, {"body": body, "muscle": muscle, "weight": weight})
for slider, name in SLIDERS.items():
    add_shape(name + "-decr", {"slider": slider, "side": -1})
    add_shape(name + "-incr", {"slider": slider, "side": 1})

header = {
    "version": 3,
    "bodies": BODIES,
    "vertices": len(vertex_ids),
    "uvs": len(uv_ids),
    "faces": {name: len(groups[name]) for name in GROUPS},
    "influences": sum(len(list_) for list_ in weights),
    "position_scale": POSITION_SCALE,
    "shape_scale": SHAPE_SCALE,
    "joints": joint_names,
    "bones": bones,
    "shapes": shapes,
}
print(len(vertex_ids), "vertices, unweighted", sum(not w for w in weights))
write(out_path, header, data)


def get_ring(first, second):
    """the vertices of the body around an eye: from one to the next across each vertex, where four faces meet"""
    ring = [first, second]
    while True:
        last, here = ring[-2:]
        beside = {v for face in faces_of[here] if last in face for v in face}
        (after,) = neighbours[here] - beside
        if after == first:
            return ring
        ring.append(after)
        assert len(ring) < 100


def get_lids(ring):
    """from the inner corner over the upper lid, and how many there are before the outer corner"""
    inner = min(range(len(ring)), key=lambda i: abs(positions[ring[i]][0]))
    ring = ring[inner:] + ring[:inner]
    outer = max(range(len(ring)), key=lambda i: abs(positions[ring[i]][0]))
    over, under = ring[1:outer], ring[outer + 1 :]
    if sum(positions[v][1] for v in over) / len(over) < sum(positions[v][1] for v in under) / len(under):
        ring, outer = ring[:1] + ring[:0:-1], len(ring) - outer
    return {"points": [vertex_ids[v] for v in ring], "upper": outer}


faces_of = {}
for face in groups["body"]:
    around = {v for v, _ in face}
    for v in around:
        faces_of.setdefault(v, []).append(around)
at = {tuple(round(n, 3) for n in positions[v]): v for v in faces_of}
lids = {"left": {}, "right": {}}
for name, start in LID_RINGS.items():
    ring = get_ring(*start)
    lids["left"][name] = get_lids(ring)
    lids["right"][name] = get_lids([at[tuple(round(n, 3) for n in (-positions[v][0], *positions[v][1:]))] for v in ring])


def get_iris(group):
    """the vertices around the iris of an eye, by where they are on the base mesh, whose eyes look straight ahead"""
    own = sorted({v for face in groups[group] for v, _ in face})
    middle = [(min(column) + max(column)) / 2 for column in zip(*(positions[v][:3] for v in own))]
    ring = []
    for v in own:
        x, y, z = (a - b for a, b in zip(positions[v], middle))
        if IRIS_FROM < math.degrees(math.atan2(math.hypot(x, y), z)) < IRIS_TO:
            ring.append(vertex_ids[v])
    assert len(ring) >= 8
    return ring


iris = {"left": get_iris("helper-l-eye"), "right": get_iris("helper-r-eye")}


def subtract(a, b):
    return {v: [x - y for x, y in zip(a.get(v, (0, 0, 0)), b.get(v, (0, 0, 0)))] for v in a.keys() | b.keys()}


def get_head_shares():
    """how much of each vertex belongs to the head, evened out down the neck"""
    share = {}
    for name, pairs in json.loads(read("default_weights.mhw"))["weights"].items():
        if name.startswith(HEAD_BONES):
            for v, weight in pairs:
                share[v] = share.get(v, 0) + weight
    share = {v: min(share.get(v, 0), 1) for v in range(len(positions))}
    core = {v for v, s in share.items() if s > 0.999}
    for _ in range(HEAD_ROUNDS):
        share.update({
            v: sum(share[n] for n in around) / len(around)
            for v, around in neighbours.items() if v not in core
        })
    return share


head_shares = get_head_shares()
# what is only of the head, without the neck
HEAD_CORE = [v for v, share in head_shares.items() if share > 0.999 and v in neighbours]
# what is in the head goes with it as a whole
for name in ("helper-l-eye", "helper-r-eye") + MOUTH:
    for face in groups[name]:
        for v, _ in face:
            head_shares[v] = 1


def keep_head(target):
    """only the head, which stays where it is as a whole. Its joint is no measure of that: the neck of an old body goes down and
    forward with it, away from the head"""
    moved = [sum(column) / len(HEAD_CORE) for column in zip(*[target.get(v, (0, 0, 0)) for v in HEAD_CORE])]
    zero = (0, 0, 0)
    return {
        v: [(a - b) * share for a, b in zip(target.get(v, zero), moved)]
        for v, share in head_shares.items() if share > 0.001
    }


faces_info, face_data = [], []


def add_face(target, info):
    points = [target.get(v, (0, 0, 0)) for ids in (vertex_ids, mouth_ids) for v in ids]
    info["points"], packed = pack_shape(points)
    assert info["points"], info
    faces_info.append(info)
    face_data.append(packed)


for line in FACE_SLIDERS.strip().splitlines():
    slider, name, low, high = line.split()
    for side, end in ((-1, low), (1, high)):
        if end != "-":
            target = {}
            for s in "lr" if "{s}" in name else " ":
                target.update(read_target(name.format(s=s) + "-" + end))
            # some of those of makehuman have a stray vertex elsewhere on the body
            target = {v: way for v, way in target.items() if positions[v][1] > FACE_LOWEST}
            add_face(target, {"slider": slider, "side": side})
for body in BODIES:
    young = read_target("caucasian-%s-young" % body)
    for origin in ORIGINS:
        target = subtract(read_target("%s-%s-young" % (origin, body)), young)
        add_face(keep_head(target), {"slider": origin, "side": 1, "body": body})
    grown = subtract(read_target("caucasian-%s-old" % body), young)
    for origin in ORIGINS:
        # makehuman has these for old ones from everywhere, which are not the sum of the two
        own = subtract(read_target("%s-%s-old" % (origin, body)), read_target("%s-%s-young" % (origin, body)))
        add_face(keep_head(subtract(own, grown)), {"slider": origin, "second": AGE, "side": 1, "body": body})
    for weight in AMOUNTS:
        end = "averagemuscle-%sweight" % weight
        more = subtract(read_target("universal-%s-old-%s" % (body, end)), read_target("universal-%s-young-%s" % (body, end)))
        target = {v: add(grown.get(v, (0, 0, 0)), more.get(v, (0, 0, 0))) for v in grown.keys() | more.keys()}
        add_face(keep_head(target), {"slider": AGE, "side": 1, "body": body, "weight": weight})
print(len(faces_info), "shapes of the face,", sum(info["points"] for info in faces_info), "points")

eyes = {v for name in ("helper-l-eye", "helper-r-eye") for face in groups[name] for v, _ in face}
expressions, expression_data = [], []
for file_name in sorted(os.listdir(folder + "/faceunits")):
    name, extension = os.path.splitext(file_name)
    if extension != ".target":
        continue
    target = read_target("faceunits/" + name)
    points = [target.get(v, (0, 0, 0)) if v not in eyes else (0, 0, 0) for ids in (vertex_ids, mouth_ids) for v in ids]
    count, packed = pack_shape(points)
    expressions.append({"name": name, "points": count})
    expression_data.append(packed)

write(
    face_path,
    {
        "version": 3,
        "bodies": BODIES,
        "body_vertices": len(vertex_ids),
        "vertices": len(mouth_ids),
        "uvs": len(mouth_uv_ids),
        "parts": [{"name": name[len("helper-") :].replace("-", "_"), "faces": len(groups[name])} for name in MOUTH],
        "position_scale": POSITION_SCALE,
        "shape_scale": SHAPE_SCALE,
        "shapes": mouth_counts,
        "expressions": expressions,
        "faces": faces_info,
        "lids": lids,
        "iris": iris,
    },
    mouth_positions
    + [pack_uvs(mouth_uv_ids), pack_differences(mouth_faces), pack_differences(mouth_face_uvs)]
    + mouth_shapes
    + expression_data
    + face_data,
)
