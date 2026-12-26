"""Packs the base mesh of MakeHuman (CC0) into models/body/makehuman.bin, which lua/body/makehuman.lua reads.

    python3 makehuman.py <folder with the files below> ../makehuman.bin

Out of https://github.com/makehumancommunity/makehuman at a8bc2d54ff0ac92e78ff71431b1023eda42bf482:
base.obj, default.mhskel, default_weights.mhw, caucasian-male-young.target and
universal-male-young-{min,average,max}muscle-{min,average,max}weight.target

The file is a line of json and then a zlib stream with these arrays after each other, all little endian. The points are the
vertices followed by the joints. An array of vectors has all x, then all y, then all z.
    positions   int16, times position_scale. y is up, z is forward, x is their left. Decimeters
    uvs         uint16, over 65535: all u, then all v
    faces       uint16, 4 for each face: the vertex, as the difference from the one before
    face_uvs    the same for the uvs
    counts      uint8, how many bones each vertex has
    bones       uint8, into the bones of the header
    weights     uint8, over 255
    shapes      int16 for each shape in the header, times its scale: what it adds to each point
"""
import json
import struct
import sys
import zlib

GROUPS = ("body", "helper-l-eye", "helper-r-eye")
AMOUNTS = ("min", "average", "max")
POSITION_SCALE, SHAPE_SCALE = 0.0005, 0.001

folder, out_path = sys.argv[1], sys.argv[2]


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


positions, uvs, groups, group = [], [], {name: [] for name in GROUPS}, None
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

for i, delta in read_target("caucasian-male-young").items():
    positions[i] = [a + b for a, b in zip(positions[i], delta)]

vertex_ids, uv_ids, faces, face_uvs = {}, {}, [], []
for name in GROUPS:
    for face in groups[name]:
        for v, t in face:
            faces.append(vertex_ids.setdefault(v, len(vertex_ids)))
            face_uvs.append(uv_ids.setdefault(t, len(uv_ids)))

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


def pack_differences(numbers):
    last, out = 0, []
    for n in numbers:
        out.append((n - last) & 0xFFFF)
        last = n
    return struct.pack("<%dH" % len(out), *out)


packed_positions = pack_vectors(to_points(lambda v: positions[v]), POSITION_SCALE)
data = [
    packed_positions,
    struct.pack(
        "<%dH" % (len(uv_ids) * 2),
        *[round(min(max(uvs[t][axis], 0), 1) * 65535) for axis in range(2) for t in uv_ids],
    ),
    pack_differences(faces),
    pack_differences(face_uvs),
    bytes(len(list_) for list_ in weights),
    bytes(bone for list_ in weights for bone, _ in list_),
    bytes(weight for list_ in weights for _, weight in list_),
]
shapes = []
for muscle in AMOUNTS:
    for weight in AMOUNTS:
        target = read_target("universal-male-young-%smuscle-%sweight" % (muscle, weight))
        data.append(pack_vectors(to_points(lambda v: target.get(v, (0, 0, 0))), SHAPE_SCALE))
        shapes.append({"muscle": muscle, "weight": weight, "scale": SHAPE_SCALE})

header = {
    "version": 1,
    "vertices": len(vertex_ids),
    "uvs": len(uv_ids),
    "faces": {name: len(groups[name]) for name in GROUPS},
    "influences": sum(len(list_) for list_ in weights),
    "position_scale": POSITION_SCALE,
    "joints": joint_names,
    "bones": bones,
    "shapes": shapes,
}
data = b"".join(data)
packed = zlib.compress(data, 9)
with open(out_path, "wb") as file:
    file.write(json.dumps(header, separators=(",", ":")).encode() + b"\n" + packed)
print(header["vertices"], "vertices", len(data), "bytes", len(packed), "packed", "unweighted", sum(not w for w in weights))
