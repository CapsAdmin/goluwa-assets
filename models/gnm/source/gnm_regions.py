"""Writes which part of the face each point of the skin of models/gnm/body.bin is in, for gnm_styles.lua. Needs nothing but python.

    python3 gnm_regions.py <gnm_body.npz> <regions.json>

names    of the parts, "" is the rest of the outside of the head
parts    for each point of the skin the number of its part in names, from 0, or -1 for what is inside the mouth and the sockets of the eyes and for the body
lips     the points where the outside ends between the lips, in no order
"""
import ast
import json
import sys
import zipfile
from collections import Counter

PARTS = {
    "forehead": ["forehead_region", "left_temple_region", "right_temple_region"],
    "brows": ["left_brow_region", "middle_brow_region", "right_brow_region"],
    "eyes": ["left_orbital_region", "right_orbital_region"],
    "nose": ["nose_region"],
    "mouth": ["upper_lip_region", "lower_lip_region"],
    "chin": ["chin_region"],
    "cheeks": [side + part for side in ("left_", "right_") for part in ("cheek_region", "zygomatic_region", "infraorbital_region", "parotid_region")],
    # these are parts of others as well
    "lips": ["upper_lip", "lower_lip"],
    "ears": ["ears"],
}
archive = zipfile.ZipFile(sys.argv[1])


def read(name):
    data = archive.read(name + ".npy")
    start, width = (10, 2) if data[6] == 1 else (12, 4)
    length = int.from_bytes(data[8 : 8 + width], "little")
    return ast.literal_eval(data[start : start + length].decode()), data[start + length :]


def read_names(name):
    header, data = read(name)
    size = int(header["descr"][2:]) * 4
    return [data[i : i + size].decode("utf-32-le").rstrip("\0") for i in range(0, len(data), size)]


names = read_names("vertex_group_names")
header, groups = read("vertex_groups")
count = header["shape"][1]
groups = memoryview(groups).cast("f")


def group(name):
    row = names.index(name) * count
    return [groups[row + i] > 0 for i in range(count)]


skin, head, inside, sockets = (group(name) for name in ("skin", "head", "mouth_sock", "eye_sockets"))
outside = [skin[i] and head[i] and not inside[i] and not sockets[i] for i in range(count)]
part_of = [0 if is_outside else -1 for is_outside in outside]

for number, (part, members) in enumerate(PARTS.items(), 1):
    for name in members:
        for i, is_in in enumerate(group(name)):
            if is_in and outside[i] and (part_of[i] == 0 or part in ("lips", "ears")):
                part_of[i] = number

place = {}

for i in range(count):
    if skin[i]:
        place[i] = len(place)

quads = memoryview(read("quads")[1]).cast("i")
edges = Counter()

for first in range(0, len(quads), 4):
    corners = quads[first : first + 4].tolist()

    if all(outside[i] for i in corners):
        for k in range(4):
            edges[tuple(sorted((corners[k - 1], corners[k])))] += 1

# the outside ends at the lids, the neck and the lips
ends = {i for edge, used in edges.items() if used == 1 for i in edge}
touching = set()

for first in range(0, len(quads), 4):
    corners = quads[first : first + 4].tolist()

    if any(inside[i] for i in corners):
        touching.update(corners)

lips = sorted(place[i] for i in ends if i in touching)
with open(sys.argv[2], "w") as file:
    json.dump({"names": ["", *PARTS], "parts": [part_of[i] for i in range(count) if skin[i]], "lips": lips}, file)
print(len(place), "points,", len(lips), "between the lips,", Counter(part_of))
