"""Cuts what outfits leave bare out of skins for MakeHuman (CC0) and packs it: the first step to textures/body/skin_*.dds,
skins.lua is the second. Only what is on the skin, without its tone, which the materials in lua/body/body.lua give it. Needs
ImageMagick.

    python3 skins.py <folder with the files below> <folder for the result>

Out of the asset packs at https://static.makehumancommunity.org/assets/assetpacks.html
makehuman_system_assets: old_lightskinned_male_diffuse.png, middleage_lightskinned_female_diffuse.png
skins02: Aksel_Skin_NRM.png
"""
import subprocess
import sys

# with the mean of the hands in linear light. That becomes a gray of 0.5, so a material has twice the color of its skin
SKINS = {
    "skin_male": ("old_lightskinned_male_diffuse", (0.7497, 0.4448, 0.2839)),
    "skin_female": ("middleage_lightskinned_female_diffuse", (0.6840, 0.4413, 0.3252)),
}
NORMAL = "Aksel_Skin_NRM"
# x, y, width, height on the skin and x, y on the result, in pixels from the top left: a hand, a forearm, half of the neck, the
# lower end of a leg and a foot, all of the right side, which the left one mirrors. The bodies that this was made for were in lua/body/makehuman.lua until December 2026
SIZE = (1024, 512)
BARE = ((728, 1632, 416, 416, 0, 0), (0, 248, 264, 272, 432, 0), (548, 36, 232, 280, 712, 0),
    (246, 1606, 224, 172, 432, 296), (50, 1690, 256, 216, 664, 288))
folder, out = sys.argv[1:3]


def pack(source, name, background, options=()):
    command = ["magick", "-size", "%dx%d" % SIZE, "xc:" + background]
    for x, y, width, height, to_x, to_y in BARE:
        command += ["(", "%s/%s.png" % (folder, source), "-alpha", "off", "-crop", "%dx%d+%d+%d" % (width, height, x, y), "+repage"]
        command += [*options, ")", "-geometry", "+%d+%d" % (to_x, to_y), "-composite"]
    subprocess.run(command + ["-depth", "8", "-strip", "PNG24:%s/%s.png" % (out, name)], check=True)


for name, (source, mean) in SKINS.items():
    scale = ["-colorspace", "RGB"]
    for channel, value in zip("RGB", mean):
        scale += ["-channel", channel, "-evaluate", "multiply", str(0.5 / value)]
    # 188 is 0.5 in linear light
    pack(source, name, "rgb(188,188,188)", scale + ["+channel", "-colorspace", "sRGB"])
pack(NORMAL, "skin_normal", "rgb(128,128,255)")
