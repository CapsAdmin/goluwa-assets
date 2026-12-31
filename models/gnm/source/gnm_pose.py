"""Puts the people of GNM on the skeleton that the characters of the game share (lua/body/skeleton.lua).

The bones of that skeleton are as long for everybody. First comes somebody whose bones are about that long, turned like its bones. What
is still off is made up for by an affine map for each bone, which takes the joints at its ends to where they have to be. The same is done with
every way in which people differ, so none of them moves a joint, and as the pose is the same for all, a person on the skeleton is still a sum
of shapes. Used by gnm_body.py, needs numpy and scipy.
"""
import numpy as np
from scipy.optimize import least_squares
from scipy.spatial.transform import Rotation

# the characters are this much of the size of a person (Scale in lua/body/shape.lua)
SCALE = 0.75
FINGERS = ("thumb", "index", "middle", "ring", "pinky")
# the bone of each joint of gnm, with L_ or R_ before those that are on a side
BONES = {
    "hips": "Pelvis", "spine_1": "Spine", "spine_2": "Spine1", "spine_3": "Spine2", "neck": "Neck1", "head": "Head1",
    "shoulder": "Clavicle", "arm": "UpperArm", "elbow": "Forearm", "hand": "Hand",
    "leg": "Thigh", "knee": "Calf", "foot": "Foot", "toe_base": "Toe0",
    # not a joint of gnm, see add_heels
    "heel": "Foot",
}
for i, finger in enumerate(FINGERS):
    for k in range(4):
        # the last one is the tip
        BONES["hand_%s_%d" % (finger, k + 1)] = "Finger%d%s" % (i, "" if k == 0 else min(k, 2))
# how closely the joints are to be where those bones are, in meters. The bones of the trunk are at its back, and only have to be about there
CLOSE = 0.003
LOOSE = {"hips": None, "spine_1": None, "spine_2": None, "spine_3": None, "neck": None, "shoulder": None, "head": 0.015}
# the shoulder is around a place that is lower and further out than its bone (SHOULDER of lua/body/shape.lua)
SHOULDER = {"male": (0.023, 0), "female": (0.044, 0.015)}
# how far a joint turns easily, in radians: those of the trunk hardly do
TURN, TRUNK_TURN = 0.6, 0.06
# what the affine map of a bone goes by, besides the joint and the next ones
ANCHORS = {"spine_3": ("neck", "left_arm", "right_arm"), "shoulder": ("arm",)}


def split_side(name):
    for side in ("left", "right"):
        if name.startswith(side + "_"):
            return side, name[len(side) + 1 :]
    return None, name


def get_bone(name):
    side, part = split_side(name)
    if part in ("eye",):
        return "Head1"
    return ({"left": "L_", "right": "R_"}[side] if side else "") + BONES[part]


def add_heels(names, parents, joints, points):
    """the point below each ankle as one more joint that nothing is on, so that people stand on the floor however high their ankles are. Returns the
    names, the parents and the points"""
    names, parents, found = list(names), list(parents), []
    for side in ("left", "right"):
        foot = names.index(side + "_foot")
        found.append(int(np.argmin(np.linalg.norm(points - [joints[foot][0], 0, joints[foot][2]], axis=1))))
        names.append(side + "_heel")
        parents.append(foot)
    return names, parents, found


class Pose:
    def __init__(self, names, parents, rest, skeleton, body):
        self.names, self.parents, self.rest = names, parents, rest
        self.count = len(self.names)
        places = {}
        for bone in skeleton[body]:
            # forward is x there and their right is z
            places[bone[0].replace("ValveBiped.Bip01_", "")] = np.array([-bone[4], bone[3], bone[2]]) / SCALE
        lower, out = SHOULDER[body]
        for side, sign in (("L_", 1), ("R_", -1)):
            places[side + "UpperArm"] = places[side + "UpperArm"] + [sign * out, -lower, 0]
        self.targets, self.close = np.full((self.count, 3), np.nan), np.full(self.count, np.nan)
        for i, name in enumerate(self.names):
            part = split_side(name)[1]
            close = LOOSE.get(part, CLOSE)
            if part not in ("eye", "heel") and not name.endswith("_4") and close:
                self.targets[i], self.close[i] = places[get_bone(name)], close
                if part == "toe_base":
                    # the bone can be higher than toes are thick
                    self.targets[i, 1] = self.rest[i, 1]

    def place(self, rest, turns):
        """where the joints are when each is turned on its parent, and how each is turned in all"""
        at, turned = np.zeros((self.count, 3)), np.zeros((self.count, 3, 3))
        own = Rotation.from_rotvec(turns).as_matrix()
        for i, parent in enumerate(self.parents):
            if parent < 0:
                at[i], turned[i] = rest[i], own[i]
            else:
                at[i] = at[parent] + turned[parent] @ (rest[i] - rest[parent])
                turned[i] = turned[parent] @ own[i]
        return at, turned

    def fit(self, moves):
        """moves is how one standard deviation of each way moves the joints. Returns how much there is of each"""
        ways = len(moves)
        wanted = np.nonzero(~np.isnan(self.close))[0]
        easy = np.array([TURN if split_side(name)[0] and "shoulder" not in name else TRUNK_TURN for name in self.names])
        inner = [i for i in range(self.count) if i in self.parents]
        spread = easy[inner][:, None]

        def get(values):
            rest = self.rest + np.tensordot(values[:ways], moves, 1)
            turns = np.zeros((self.count, 3))
            turns[inner] = values[ways + 3 :].reshape(-1, 3) * spread
            at, turned = self.place(rest, turns)
            return rest, at + values[ways : ways + 3], turned

        def error(values):
            _, at, _ = get(values)
            return np.concatenate([((at - self.targets)[wanted] / self.close[wanted][:, None]).ravel(), values[:ways], values[ways + 3 :]])

        found = least_squares(error, np.zeros(ways + 3 + len(inner) * 3), method="trf", x_scale=1.0, max_nfev=60)
        self.fitted, self.at, self.turned = get(found.x)
        off = np.linalg.norm((self.at - self.targets)[wanted], axis=1) * 1000
        print("joints %.1f mm off, at most %.1f at %s" % (off.mean(), off.max(), self.names[wanted[off.argmax()]]))
        # where the joints of everybody are from here on: those that are wanted exactly are there
        self.final = np.where(np.isnan(self.targets) | (self.close > CLOSE)[:, None], self.at, self.targets)
        for i, name in enumerate(self.names):
            if name.endswith("_heel"):
                self.final[i, 1] = 0
        self.anchors = []
        for i, name in enumerate(self.names):
            side, part = split_side(name)
            others = ANCHORS.get(part)
            if others:
                others = [self.names.index(o if o in self.names else side + "_" + o) for o in others]
            else:
                others = [k for k in range(self.count) if self.parents[k] == i and "eye" not in self.names[k]]
            self.anchors.append([i] + others)
        for i, name in enumerate(self.names):
            # the tip goes along with the last bone of a finger
            if name.endswith("_4"):
                parent = self.parents[i]
                self.final[i] = self.final[parent] + self.turned[parent] @ (self.fitted[i] - self.fitted[parent])
        return found.x[:ways]

    def get_ways(self, joint):
        """what gives the share of each anchor but the first from where a place is off the joint: (3, anchors - 1)"""
        d = self.fitted[self.anchors[joint][1:]] - self.fitted[joint]
        # the least that does it, softly where anchors are nearly on a line
        return np.linalg.pinv(d, rcond=0.12) if len(d) else np.zeros((3, 0))

    def apply(self, weights, places, moves, joint_moves):
        """the places and their moves (ways, places, 3) on the skeleton. weights is (joints, places)"""
        out, out_moves = np.zeros_like(places), np.zeros_like(moves)
        for joint in range(len(weights)):
            some = np.nonzero(weights[joint] > 0)[0]
            if not len(some):
                continue
            turned, anchors = self.turned[joint], self.anchors[joint]
            shares = (places[some] - self.fitted[joint]) @ self.get_ways(joint)
            shares = np.c_[1 - shares.sum(1), shares]
            weight = weights[joint, some][:, None]
            posed = (places[some] - self.fitted[joint]) @ turned.T + self.final[joint]
            ends = (self.fitted[anchors] - self.fitted[joint]) @ turned.T + self.final[joint]
            out[some] += weight * (posed + shares @ (self.final[anchors] - ends))
            left = moves[:, some] - np.einsum("pa,wax->wpx", shares, joint_moves[:, anchors])
            out_moves[:, some] += (weight * (left @ turned.T)).astype(out_moves.dtype)
        return out, out_moves
