"""Puts the fine skin of photohuman (MIT, see its docs/CREDITS.md) on the texture that the heads of gnm have, for gnm_fine.lua, which
compresses it. All of it is computed there (tools/bake_fine.py), nothing is a photo. Needs numpy, scipy and ImageMagick.

    python3 gnm_fine.py <assets/tex of photohuman> <head.bin> <folder for what is in between>
    FINE=<that folder> luajit glw --3d --background --no-audio --exit-on-error lua addons/goluwa-assets/models/gnm/source/gnm_fine.lua

Its square of a head is that of GNM twice as large: u * 2, v * 2 - 1.

skin_pored, skin_net    512, 16 mm of skin that repeat: the slopes along x and y (0.5 is flat, 1 is a slope of 1), how deep a pore or a line is,
                        and the square of the slope, by whose smaller mips it is known how rough what is gone from them was
skin_lips               the grooves of the lips, on a part of the texture (printed): the slopes along u and off it, of LIPS_SLOPE, the depth and the
                        square of the slope
skin_ways.png           never to be filtered, as the lines have no direction and it can flip from one pixel to the next. Upper half: how many
                        millimeters along the lines and across them a unit of u and v is, (byte - 128) / 127 * WAYS. Lower half: the share of
                        skin with pores, how strong it is / 2, how large / 1.5
"""
import json
import subprocess
import sys
import zlib

import numpy as np
from scipy.ndimage import distance_transform_edt, gaussian_filter, map_coordinates

TILE, LOW, HIGH = 16.0, -0.17, 0.07
LIPS, LIPS_LOW, LIPS_HIGH, LIPS_SLOPE = (0.434, 0.566, 0.437, 0.512), -0.24, 0.08, 0.6
LIPS_WIDTH, LIPS_HEIGHT = 512, 1024
WAYS, WAYS_SIZE = 1400.0, 128


def read(name, width, height):
    raw = subprocess.run(["magick", f"{sys.argv[1]}/{name}", "-depth", "8", "RGBA:-"], check=True, capture_output=True).stdout
    return np.frombuffer(raw, np.uint8).reshape(height, width, 4).astype(np.float64)


def write(name, image):
    out = np.clip(np.round(image * 255), 0, 255).astype(np.uint8)
    out.tofile(f"{sys.argv[3]}/{name}.rgba")
    print(name, out.shape)
    return out


raw = open(sys.argv[2], "rb").read()
end = raw.index(b"\n")
header, data = json.loads(raw[:end]), zlib.decompress(raw[end + 1 :])
offset = 0


def take(kind, count):
    global offset
    out = np.frombuffer(data, kind, count, offset)
    offset += out.nbytes
    return out


points, components, vertices = header["points"], header["components"], header["vertices"]
mean = take("<f4", points * 3).reshape(-1, 3).astype(np.float64) * 1000
take("<f4", components), take("<i2", points * 3 * components), take("<u2", points)
corners = take("<u2", vertices)
theirs = take("<f4", vertices * 2).reshape(-1, 2) * 2.0 - [0, 1]
ours = take("<f4", vertices * 2).reshape(-1, 2).astype(np.float64)
quads = take("<u2", header["quads"] * 4).reshape(-1, 4)
triangles = np.concatenate([quads[:, [0, 1, 2]], quads[:, [0, 2, 3]]])
# for each vertex its place in millimeters and where it is on their texture
values = np.concatenate([mean[corners], theirs], 1)


# those on a part of our texture, first row at the least v. What is outside of the mesh has that of the nearest place on it
def draw(width, height, window):
    out, there = np.zeros((height, width, values.shape[1])), np.zeros((height, width), bool)
    place = (ours - window[:2]) / (window[2:] - window[:2]) * [width, height] - 0.5

    for ids in triangles:
        a, b, c = place[ids]
        low = np.maximum(np.floor(np.minimum(np.minimum(a, b), c)).astype(int), 0)
        high = np.minimum(np.ceil(np.maximum(np.maximum(a, b), c)).astype(int), [width - 1, height - 1])
        area = (b[0] - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (b[1] - a[1])

        if (high < low).any() or abs(area) < 1e-12:
            continue

        x, y = np.meshgrid(np.arange(low[0], high[0] + 1), np.arange(low[1], high[1] + 1))
        s = ((x - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (y - a[1])) / area
        r = ((b[0] - a[0]) * (y - a[1]) - (x - a[0]) * (b[1] - a[1])) / area
        inside = (s >= -0.01) & (r >= -0.01) & (s + r <= 1.01)
        s, r = s[inside][:, None], r[inside][:, None]
        v = values[ids]
        out[y[inside], x[inside]] = v[0] + (v[1] - v[0]) * s + (v[2] - v[0]) * r
        there[y[inside], x[inside]] = True

    nearest = distance_transform_edt(~there, return_distances=False, return_indices=True)
    return out[nearest[0], nearest[1]], there


def get_slopes(image, width, height, window):
    size = window[2:] - window[:2]
    return np.gradient(image, axis=1) * width / size[0], np.gradient(image, axis=0) * height / size[1]


def pack(x, y, depth):
    return np.stack([x * 0.5 + 0.5, y * 0.5 + 0.5, depth, np.minimum(x * x + y * y, 1)], -1)


fine = read("skin_fine.webp", 512, 512)

for name, channel in (("skin_pored", 0), ("skin_net", 1)):
    height = fine[..., channel] / 255 * (HIGH - LOW) + LOW
    step = 2 * TILE / 512
    write(
        name,
        pack(
            (np.roll(height, -1, 1) - np.roll(height, 1, 1)) / step,
            (np.roll(height, -1, 0) - np.roll(height, 1, 0)) / step,
            np.clip((-height - 0.012) / 0.09, 0, 1) ** 1.1,
        ),
    )

# the part of the texture that the lips have
inside = (theirs[:, 0] > LIPS[0]) & (theirs[:, 0] < LIPS[1]) & (theirs[:, 1] > LIPS[2]) & (theirs[:, 1] < LIPS[3])
window = np.concatenate([ours[inside].min(0) - 0.002, ours[inside].max(0) + 0.002])
drawn, _ = draw(LIPS_WIDTH, LIPS_HEIGHT, window)
grey = read("skin_lips.webp", 1024, 512)[..., 0] / 255 * (LIPS_HIGH - LIPS_LOW) + LIPS_LOW
x = (drawn[..., 3] - LIPS[0]) / (LIPS[1] - LIPS[0]) * 1024 - 0.5
y = (LIPS[3] - drawn[..., 4]) / (LIPS[3] - LIPS[2]) * 512 - 0.5
height = map_coordinates(grey, [y, x], order=1, mode="constant", cval=0)
place = gaussian_filter(drawn[..., :3], (6, 6, 0))
along_u, along_v = get_slopes(place, LIPS_WIDTH, LIPS_HEIGHT, window)
rise_u, rise_v = get_slopes(height, LIPS_WIDTH, LIPS_HEIGHT, window)
a = np.linalg.norm(along_u, axis=-1)
b = (along_u * along_v).sum(-1) / a
c = np.sqrt((along_v**2).sum(-1) - b * b)
slope_x = rise_u / a
slope_y = (rise_v - b * slope_x) / c
# where the skin is folded onto itself, inside of the mouth and in its corners, nothing of it is known
steep = gaussian_filter((np.hypot(slope_x, slope_y) > 1).astype(np.float64), 3)
known = np.clip(1 - steep * 8, 0, 1)
slope_x, slope_y, height = slope_x * known, slope_y * known, height * known
print("lips: from u %.5f v %.5f, large %.5f %.5f, slopes to" % (*window[:2], *(window[2:] - window[:2])), np.abs(slope_x).max(), np.abs(slope_y).max())
write("skin_lips", pack(slope_x / LIPS_SLOPE, slope_y / LIPS_SLOPE, np.clip(-height / 0.12, 0, 1)))

# the way the lines run
whole = np.array([0.0, 0.0, 1.0, 1.0])
scale = 4
drawn, there = draw(WAYS_SIZE * scale, WAYS_SIZE * scale, whole)
at = gaussian_filter(drawn[..., 3:], (3, 3, 0))
per_u, per_v = get_slopes(at, WAYS_SIZE * scale, WAYS_SIZE * scale, whole)
middle = slice(scale // 2, None, scale)
at, per_u, per_v, there = at[middle, middle], per_u[middle, middle], per_v[middle, middle], there[middle, middle]
source = read("skin_lines.png", 128, 256)
row = np.clip(((1 - at[..., 1]) * 128).astype(int), 0, 127)
column = np.clip((at[..., 0] * 128).astype(int), 0, 127)
ways = (source[row, column] - 128) / 127 * 1400
kinds = source[row + 128, column].copy()
# from u and v there to those here
own = np.stack(
    [
        ways[..., 0] * per_u[..., 0] + ways[..., 1] * per_u[..., 1],
        ways[..., 0] * per_v[..., 0] + ways[..., 1] * per_v[..., 1],
        ways[..., 2] * per_u[..., 0] + ways[..., 3] * per_u[..., 1],
        ways[..., 2] * per_v[..., 0] + ways[..., 3] * per_v[..., 1],
    ],
    -1,
)
print("millimeters for a unit, of those on the head:", np.percentile(np.abs(own[there]), [50, 90, 99, 100]).round(), "too large:", (np.abs(own[there]) > WAYS).mean())
kinds[..., 3] = 255
# the engine has the rows of a png the other way around
out = np.concatenate([np.clip(np.round(own / WAYS * 127 + 128), 1, 255), kinds]).astype(np.uint8)
subprocess.run(
    ["magick", "-size", f"{WAYS_SIZE}x{WAYS_SIZE * 2}", "-depth", "8", "RGBA:-", f"PNG32:{sys.argv[3]}/skin_ways.png"], input=out[::-1].tobytes(), check=True
)
