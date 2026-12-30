-- makes animations/biped/male.clips and female.clips out of the Universal Animation Library Pro (CC0, https://quaternius.com):
-- UAL=<folder with UAL1.glb and UAL1_RM.glb> luajit glw --cli --exit-on-error lua addons/goluwa-assets/animations/source/biped.lua
--
-- Each clip is put on the bones of the body, tweaked as RECIPES says and written with the speed it moves at.
local ffi = require("ffi")
local fs = import("goluwa/filesystem/fs.lua")
local clip_bank = import("goluwa/codecs/clip_bank.lua")
local animation_bank = import("goluwa/render3d/animation/bank.lua")
local retarget = import("goluwa/render3d/animation/retarget.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local pose_variation = import("lua/pose_variation.lua")
local Quat, Vec3 = import("goluwa/structs/quat.lua"), import("goluwa/structs/vec3.lua")
local UAL = assert(os.getenv("UAL"), "UAL is the folder with UAL1.glb and UAL1_RM.glb")
local OUT = "addons/goluwa-assets/animations/biped/"
local FPS = 30
local SOURCE = "ValveBiped.Bip01_"
-- right and forward
local DIRECTIONS = {
	fwd = {0, 1},
	fwd_r = {1, 1},
	right = {1, 0},
	bwd_r = {1, -1},
	bwd = {0, -1},
	bwd_l = {-1, -1},
	left = {-1, 0},
	fwd_l = {-1, 1},
}
-- Source: the clip it is made of
-- Mirror: left and right change places
-- Loop, From and To (seconds)
-- Lift: the whole body up, in meters, as are all of these on a male body
-- Raise: the hips up, the feet stay where they are
-- Bounce: how much of the way the hips go up and down is kept
-- Settle: the hips are kept that way from where they end up instead of from the middle
-- Step: how much of the height the feet are lifted to is kept
-- Sway: how much of what the torso and the shoulders turn over the cycle is kept
-- Contact: the part of the cycle each foot is on the ground. It is brought down to it for that long and moves with it
-- Speed: meters a second it should move at, the strides are made longer or shorter for it. Seconds: how long it takes then
-- Spine, Head: degrees to bend forward
-- Raise, Spine and Head can be {at the start, at the end}
-- Upper: {source, weight} another clip for what is above the hips
local RECIPES = {
	biped_idle = {Source = "Idle_Loop", Loop = true, Spine = 3},
	biped_crouch_idle = {Source = "Crouch_Idle_Loop", Loop = true, Raise = 0.06, Spine = -8, Head = -18},
	biped_jump_start = {Source = "Jump_Start", From = 0.13},
	biped_jump_loop = {Source = "Jump_Loop", Loop = true},
	-- how far the legs give is up to the game, which knows how hard it was
	biped_land = {Source = "Jump_Land", From = 0.07, Bounce = 0.25, Settle = true},
	-- a dive, over the shoulders and up again
	biped_roll = {Source = "Roll", To = 1.3},
	-- between biped_idle and biped_crouch_idle, tweaked like the one at each end
	biped_crouch_down = {Source = "Crouch_Enter", From = 0.03, Raise = {0, 0.06}, Spine = {3, -8}, Head = {0, -18}},
	biped_crouch_up = {Source = "Crouch_Exit", From = 0.03, Raise = {0.06, 0}, Spine = {-8, 3}, Head = {-18, 0}},
	-- from where it pushes off, the squat before that would only be in the way
	biped_sprint_start = {Source = "Sprint_Enter", From = 0.46},
	-- it slides half a meter from here, which is what is left of a sprint in the game then
	biped_sprint_stop = {Source = "Sprint_Exit", From = 0.17, To = 1.4, Bounce = 0.45, Settle = true},
	-- the game turns the body, evenly over the first second
	biped_turn_left = {Source = "Turn90_L", To = 1.13, Spine = 3},
	biped_turn_right = {Source = "Turn90_R", To = 1.13, Spine = 3},
	biped_swim = {Source = "Swim_Fwd_Loop", Loop = true, Lift = 0.76},
	biped_swim_idle = {Source = "Swim_Idle_Loop", Loop = true, Lift = 1},
}

-- one clip for each direction, named after it. With crouching all directions are as fast, otherwise as pose_variation has it
local function add_directions(name, source, speed, crouching, recipe, special)
	for direction, d in pairs(DIRECTIONS) do
		local info = {Source = source .. direction .. "_Loop", Loop = true, Align = name .. "_fwd"}

		for key, value in pairs(recipe) do
			info[key] = value
		end

		if special and special[direction] then
			for key, value in pairs(special[direction]) do
				info[key] = value
			end
		end

		info.Direction = d
		info.Speed = speed / pose_variation.GetStrideScale(d[2], d[1], crouching)
		RECIPES[name .. "_" .. direction] = info
	end
end

add_directions("biped_run", "Jog_", 3, false, {Bounce = 0.45, Step = 0.85, Sway = 0.42, Contact = 0.25})

for side, source in pairs{left = "Jog_Fwd_LeanL_Loop", right = "Jog_Fwd_LeanR_Loop"} do
	local info = table.copy(RECIPES.biped_run_fwd)
	info.Source = source
	RECIPES["biped_run_lean_" .. side] = info
end

-- there is only a sprint forward, the other directions are long and quick steps of the jog
add_directions(
	"biped_sprint",
	"Jog_",
	6.61,
	false,
	{Bounce = 0.45, Seconds = 2 / 3, Sway = 0.42, Contact = 0.24},
	{fwd = {Source = "Sprint_Loop", Bounce = 0.8, Sway = 0.7}}
)
add_directions("biped_crouch", "Crouch_", 0.8, true, {Raise = 0.16, Spine = -4, Head = -10})
-- its own does not go anywhere and does not loop
RECIPES.biped_crouch_bwd_r.Source = "Crouch_Bwd_L_Loop"
RECIPES.biped_crouch_bwd_r.Mirror = true
-- there is only one walk, the other directions are small and calm steps of the jog
add_directions(
	"biped_walk",
	"Jog_",
	1.05,
	false,
	{Bounce = 0.2, Step = 0.4, Seconds = 4 / 3, Upper = {"Walk_Loop", 0.75}},
	{fwd = {Source = "Walk_Loop", Bounce = 1, Step = 1, Upper = false}}
)
local map

do
	local bones = {
		pelvis = "Pelvis",
		spine_01 = "Spine",
		spine_02 = "Spine1",
		spine_03 = "Spine2",
		neck_01 = "Neck1",
		Head = "Head1",
	}
	local LIMBS = {
		clavicle = "Clavicle",
		upperarm = "UpperArm",
		lowerarm = "Forearm",
		hand = "Hand",
		thigh = "Thigh",
		calf = "Calf",
		foot = "Foot",
		ball = "Toe0",
	}
	local FINGERS = {thumb = "Finger0", index = "Finger1", middle = "Finger2", ring = "Finger3", pinky = "Finger4"}

	for side, other in pairs{l = "L", r = "R"} do
		for from, to in pairs(LIMBS) do
			bones[from .. "_" .. side] = other .. "_" .. to
		end

		for from, to in pairs(FINGERS) do
			for joint = 1, 3 do
				bones[from .. "_0" .. joint .. "_" .. side] = other .. "_" .. to .. (joint == 1 and "" or joint - 1)
			end
		end
	end

	for from, to in pairs(bones) do
		bones[from] = SOURCE .. to
	end

	map = {
		bones = bones,
		hips = "pelvis",
		feet = {"foot_l", "foot_r"},
		toes = {"ball_l", "ball_r"},
		aim = {hand_l = "middle_01_l", hand_r = "middle_01_r"},
		chain = {
			source = {"pelvis", "spine_01", "spine_02", "spine_03", "neck_01"},
			target = {
				SOURCE .. "Pelvis",
				SOURCE .. "Spine",
				SOURCE .. "Spine1",
				SOURCE .. "Spine2",
				SOURCE .. "Spine4",
				SOURCE .. "Neck1",
			},
		},
		align = function(name)
			for _, part in ipairs{"upperarm", "lowerarm", "hand", "thumb", "index", "middle", "ring", "pinky"} do
				if name:find("^" .. part) then return true end
			end
		end,
	}
end

local in_place = animation_bank.FromGltf(UAL .. "/UAL1.glb", FPS, "")
local moving = {}

for _, clip in ipairs(animation_bank.FromGltf(UAL .. "/UAL1_RM.glb", FPS, "").clips) do
	moving[clip.name:lower()] = clip
end

local function get_rotation_between(a, b)
	local axis = a:GetCross(b)
	return Quat(axis.x, axis.y, axis.z, 1 + a:Dot(b)):GetNormalized()
end

local function bake(body)
	local skeleton = body_skeleton.New(body)
	assert(retarget.AddBank(skeleton, in_place, map) == #in_place.clips)
	local count, parents = skeleton.BoneCount, skeleton.parents
	local index = {}

	for i, name in ipairs(skeleton.BoneNames) do
		index[name:gsub("^ValveBiped%.Bip01_", "")] = i - 1
	end

	local LEGS = {
		{index.L_Thigh, index.L_Calf, index.L_Foot},
		{index.R_Thigh, index.R_Calf, index.R_Foot},
	}
	local size = skeleton.ClipsByName.idle_loop.plan.scale / 0.8014618
	local is_under = {}

	for _, root in ipairs{index.Spine, index.Neck1, index.L_Thigh, index.R_Thigh, index.L_Calf, index.R_Calf, index.L_Foot, index.R_Foot} do
		is_under[root] = {}

		for i = 0, count - 1 do
			local bone = i

			while bone >= 0 and bone ~= root do
				bone = parents[bone]
			end

			is_under[root][i] = bone == root
		end
	end

	-- a pose is {positions, rotations} in the model, from what is on the parents
	local function to_model(data)
		local positions, rotations = {}, {}

		for i = 0, count - 1 do
			local o = i * 7
			local p = Vec3(data[o], data[o + 1], data[o + 2])
			local q = Quat(data[o + 3], data[o + 4], data[o + 5], data[o + 6])
			local parent = parents[i]

			if parent >= 0 then
				p = positions[parent] + rotations[parent]:VecMul(p)
				q = rotations[parent] * q
			end

			positions[i], rotations[i] = p, q
		end

		return {positions, rotations}
	end

	local function to_local(pose, out)
		for i = 0, count - 1 do
			local o = i * 7
			local p, q, parent = pose[1][i], pose[2][i], parents[i]

			if parent >= 0 then
				local inverse = pose[2][parent]:GetConjugated()
				p, q = inverse:VecMul(p - pose[1][parent]), inverse * q
			end

			q = q:GetNormalized()
			out[o], out[o + 1], out[o + 2] = p.x, p.y, p.z
			out[o + 3], out[o + 4], out[o + 5], out[o + 6] = q.x, q.y, q.z, q.w
		end
	end

	local mirror

	do
		local bind = to_model(skeleton.BindLocal)
		local ahead = bind[1][index.L_Toe0] - bind[1][index.L_Foot] + bind[1][index.R_Toe0] - bind[1][index.R_Foot]
		-- at rest it does not face the way it does in a clip
		local facing = get_rotation_between(Vec3(ahead.x, 0, ahead.z):GetNormalized(), Vec3(0, 0, -1))
		local rest, other = {}, {}

		for name, i in pairs(index) do
			local side, part = name:match("^([LR])(_.+)$")
			other[i] = side and index[(side == "L" and "R" or "L") .. part] or i
			rest[i] = facing * bind[2][i]
		end

		function mirror(pose)
			local positions, rotations = {}, {}

			for i = 0, count - 1 do
				local p, turned = pose[1][other[i]], pose[2][other[i]] * rest[other[i]]:GetConjugated()
				positions[i] = Vec3(-p.x, p.y, p.z)
				rotations[i] = Quat(turned.x, -turned.y, -turned.z, turned.w) * rest[i]
			end

			return {positions, rotations}
		end
	end

	local function turn(pose, root, rotation)
		local pivot = pose[1][root]

		for i = 0, count - 1 do
			if is_under[root][i] then
				pose[1][i] = pivot + rotation:VecMul(pose[1][i] - pivot)
				pose[2][i] = rotation * pose[2][i]
			end
		end
	end

	local function bend_forward(pose, root, degrees)
		local angle = -math.rad(degrees) / 2
		turn(pose, root, Quat(math.sin(angle), 0, 0, math.cos(angle)))
	end

	-- puts the ankle at a place, the knee stays on the side it is on and the foot turned as it is
	local function solve_leg(pose, leg, target)
		local positions, rotations = unpack(pose)
		local thigh, calf, foot = unpack(leg)
		local hip, knee, ankle = positions[thigh], positions[calf], positions[foot]
		local upper, lower = (knee - hip):GetLength(), (ankle - knee):GetLength()
		local reach = target - hip
		local distance = math.min(reach:GetLength(), (upper + lower) * 0.995)
		local direction = reach:GetNormalized()
		local along = (upper * upper - lower * lower + distance * distance) / (2 * distance)
		local out = math.sqrt(math.max(upper * upper - along * along, 0))
		-- which side the knee is on is told by the leg as it was and turns along with it. Against where the ankle goes, the
		-- knee of a leg that is almost straight can end up behind it. Such a leg has no side of its own, forward is -z
		local before = (ankle - hip):GetNormalized()
		local pole = knee - hip + Vec3(0, 0, -0.02)
		pole = (pole - before * pole:Dot(before)):GetNormalized()
		pole = get_rotation_between(before, direction):VecMul(pole)
		pole = (pole - direction * pole:Dot(direction)):GetNormalized()
		local foot_rotation = rotations[foot]
		local new_knee = hip + direction * along + pole * out
		local new_ankle = hip + direction * distance
		turn(pose, thigh, get_rotation_between((knee - hip):GetNormalized(), (new_knee - hip):GetNormalized()))
		turn(
			pose,
			calf,
			get_rotation_between(
				(positions[foot] - positions[calf]):GetNormalized(),
				(new_ankle - positions[calf]):GetNormalized()
			)
		)
		turn(pose, foot, foot_rotation * rotations[foot]:GetConjugated())
	end

	local cache = {}

	local function sample(name, from, to, frame_count)
		local clip = assert(skeleton.ClipsByName[name:lower()], name)
		local data, frames = skeleton:CreatePose(), {}

		for f = 0, frame_count - 1 do
			clip:Sample((from + (to - from) * f / (frame_count - 1)) / clip.Duration, {}, data)
			frames[f] = to_model(data)
		end

		return frames, clip
	end

	-- how much higher the left foot is than the right over the cycle, to find out where in the stride a clip is
	local function get_shift(frames, others, frame_count)
		local steps, best, shift = 60, -math.huge, 0

		local function get(list, cycle)
			local pose = list[math.floor(cycle % 1 * (frame_count - 1) + 0.5) % (frame_count - 1)]
			return pose[1][index.L_Foot].y - pose[1][index.R_Foot].y
		end

		for s = 0, steps - 1 do
			local sum = 0

			for i = 0, steps - 1 do
				sum = sum + get(frames, (i + s) / steps) * get(others, i / steps)
			end

			if sum > best then best, shift = sum, s / steps end
		end

		return shift
	end

	local TOES = {index.L_Toe0, index.R_Toe0}

	-- a foot is on the ground for a part of the cycle, there it neither hovers nor slides
	local function plant_feet(frames, targets, part, velocity, seconds, frame_count)
		local count = frame_count - 1
		local ground = Vec3(velocity[1], 0, -velocity[2]) * -(seconds / count)

		for i, leg in ipairs(LEGS) do
			local toes, heights = {}, {}
			local low_toe, low_ankle = math.huge, math.huge

			for f = 0, count - 1 do
				toes[f] = targets[f][i] + frames[f][1][TOES[i]] - frames[f][1][leg[3]]
				low_toe = math.min(low_toe, toes[f].y)
				low_ankle = math.min(low_ankle, targets[f][i].y)
			end

			local lowest = 0

			for f = 0, count - 1 do
				heights[f] = math.min(toes[f].y - low_toe, targets[f][i].y - low_ankle)

				if heights[f] < heights[lowest] then lowest = f end
			end

			-- grown to the side where the foot is lower
			local first, last = lowest, lowest

			while last - first + 1 < part * count do
				if heights[(first - 1) % count] < heights[(last + 1) % count] then
					first = first - 1
				else
					last = last + 1
				end
			end

			local length, offset = last - first, Vec3()

			for k = 0, length do
				offset = offset + (toes[(first + k) % count] - ground * k) / (length + 1)
			end

			local function get_correction(k)
				local toe = toes[(first + k) % count]
				local wanted = offset + ground * k
				return Vec3(wanted.x - toe.x, -heights[(first + k) % count], wanted.z - toe.z)
			end

			local at_start, at_end = get_correction(0), get_correction(length)

			for k = 0, count - 1 do
				local f = (first + k) % count
				local correction

				if k <= length then
					correction = get_correction(k)
				else
					-- let go of over a third of the swing on each side of it
					local t = (k - length) / (count - length)
					local a, b = math.max(1 - t * 3, 0), math.max(t * 3 - 2, 0)
					correction = at_end * (a * a * (3 - 2 * a)) + at_start * (b * b * (3 - 2 * b))
				end

				targets[f][i] = targets[f][i] + correction
			end

			targets[count][i] = targets[0][i]:Copy()
		end
	end

	local function make(name)
		if cache[name] then return cache[name] end

		local recipe = RECIPES[name]
		local clip = assert(skeleton.ClipsByName[recipe.Source:lower()], recipe.Source)
		local from, to = recipe.From or 0, math.min(recipe.To or clip.Duration, clip.Duration)
		local seconds = recipe.Seconds or to - from
		local frame_count = math.floor(seconds * FPS + 0.5) + 1
		local frames = sample(recipe.Source, from, to, frame_count)

		-- a tweak that changes from the start to the end of the clip
		local function get(key, f)
			local value = recipe[key] or 0

			if type(value) ~= "table" then return value end

			local t = f / (frame_count - 1)
			return value[1] + (value[2] - value[1]) * t * t * (3 - 2 * t)
		end

		if recipe.Mirror then
			for f = 0, frame_count - 1 do
				frames[f] = mirror(frames[f])
			end
		end

		if recipe.Align and recipe.Align ~= name then
			local other = make(recipe.Align)
			assert(other.frame_count == frame_count, name .. " is not as long as " .. recipe.Align)
			local shift = math.floor(get_shift(frames, other.models, frame_count) * (frame_count - 1) + 0.5)
			local shifted = {}

			for f = 0, frame_count - 1 do
				local pose = frames[(f + shift) % (frame_count - 1)]
				shifted[f] = {table.copy(pose[1]), table.copy(pose[2])}
			end

			frames = shifted
			recipe.shifted = shift
		end

		if recipe.Upper then
			local others = sample(recipe.Upper[1], 0, skeleton.ClipsByName[recipe.Upper[1]:lower()].Duration, frame_count)
			local a, b = skeleton:CreatePose(), skeleton:CreatePose()
			local mask = skeleton:CreateBoneMask({SOURCE .. "Spine"}, recipe.Upper[2])

			for f = 0, frame_count - 1 do
				to_local(frames[f], a)
				to_local(others[f], b)
				skeleton:BlendPosesMasked(a, b, mask, a)
				frames[f] = to_model(a)
			end
		end

		if recipe.Sway then
			local torso, means, locals = {}, {}, {}

			for i, name in ipairs{"Spine", "Spine1", "Spine2", "Spine4", "Neck1", "Head1", "L_Clavicle", "R_Clavicle"} do
				torso[i] = index[name]
			end

			-- as they are in the model, what the torso does against the hips stays
			for _, bone in ipairs(torso) do
				local mean = Quat(0, 0, 0, 0)

				for f = 0, frame_count - 2 do
					local q = frames[f][2][bone]
					local sign = q:Dot(mean) < 0 and -1 or 1
					mean:Set(mean.x + q.x * sign, mean.y + q.y * sign, mean.z + q.z * sign, mean.w + q.w * sign)
				end

				means[bone] = mean:GetNormalized()
			end

			for f = 0, frame_count - 1 do
				local pose = frames[f]
				local data = skeleton:CreatePose()
				to_local(pose, data)
				local turned = {}

				for _, bone in ipairs(torso) do
					local mean, q = means[bone], pose[2][bone]
					local keep, rest = recipe.Sway * (q:Dot(mean) < 0 and -1 or 1), 1 - recipe.Sway
					turned[bone] = Quat(
						mean.x * rest + q.x * keep,
						mean.y * rest + q.y * keep,
						mean.z * rest + q.z * keep,
						mean.w * rest + q.w * keep
					):GetNormalized()
				end

				for bone, rotation in pairs(turned) do
					local parent = parents[bone]
					local new = (turned[parent] or pose[2][parent]):GetConjugated() * rotation
					local o = bone * 7 + 3
					data[o], data[o + 1], data[o + 2], data[o + 3] = new.x, new.y, new.z, new.w
				end

				locals[f] = data
			end

			for f = 0, frame_count - 1 do
				frames[f] = to_model(locals[f])
			end
		end

		local velocity, stride = {0, 0}, 1
		local root, native = moving[recipe.Source:lower()], 0

		if root then
			local size = #in_place.bone_names * 7
			local last, first = math.floor(to * FPS + 0.5) * size, math.floor(from * FPS + 0.5) * size
			local dx, dz = root.frames[last] - root.frames[first], root.frames[last + 2] - root.frames[first + 2]
			native = math.sqrt(dx * dx + dz * dz) * clip.plan.scale / seconds
		else
			assert(not recipe.Speed, recipe.Source .. " has no speed in UAL1_RM.glb")
		end

		if recipe.Loop and native > 0.01 then
			local d = recipe.Direction or {0, 1}
			local length = math.sqrt(d[1] ^ 2 + d[2] ^ 2)
			local speed = recipe.Speed and recipe.Speed * size or native
			stride = speed / native
			velocity = {d[1] / length * speed, d[2] / length * speed}
		end

		local hips, feet, lows = 0, {Vec3(), Vec3()}, {math.huge, math.huge}

		for f = 0, frame_count - 2 do
			hips = hips + frames[f][1][index.Pelvis].y / (frame_count - 1)

			for i, leg in ipairs(LEGS) do
				feet[i] = feet[i] + frames[f][1][leg[3]] / (frame_count - 1)
				lows[i] = math.min(lows[i], frames[f][1][leg[3]].y)
			end
		end

		if recipe.Settle then hips = frames[frame_count - 1][1][index.Pelvis].y end

		local bends_legs = stride ~= 1 or recipe.Raise or recipe.Bounce or recipe.Step or recipe.Contact
		local data = ffi.new("float[?]", frame_count * count * 7)

		local all_targets = {}

		for f = 0, frame_count - 1 do
			local pose = frames[f]
			local targets = {}
			all_targets[f] = targets

			if bends_legs then
				local direction = Vec3(velocity[1], 0, -velocity[2]):GetNormalized()

				for i, leg in ipairs(LEGS) do
					local ankle = pose[1][leg[3]]
					local moved = ankle - feet[i]
					local target = ankle

					if stride ~= 1 then
						target = target + direction * ((moved.x * direction.x + moved.z * direction.z) * (stride - 1))
					end

					targets[i] = Vec3(target.x, lows[i] + (ankle.y - lows[i]) * (recipe.Step or 1), target.z)
				end
			end
		end

		if recipe.Contact then plant_feet(frames, all_targets, recipe.Contact, velocity, seconds, frame_count) end

		for f = 0, frame_count - 1 do
			local pose = frames[f]
			local targets = all_targets[f]
			local y = pose[1][index.Pelvis].y
			local up = Vec3(
				0,
				(y - hips) * ((recipe.Bounce or 1) - 1) + (get("Raise", f) + (recipe.Lift or 0)) * size,
				0
			)

			for i = 0, count - 1 do
				pose[1][i] = pose[1][i] + up
			end

			if recipe.Spine then bend_forward(pose, index.Spine, get("Spine", f)) end

			if recipe.Head then bend_forward(pose, index.Neck1, get("Head", f)) end

			for i, target in pairs(targets) do
				solve_leg(pose, LEGS[i], target)
			end

			to_local(pose, data + f * count * 7)
		end

		cache[name] = {
			name = name,
			fps = (frame_count - 1) / seconds,
			frame_count = frame_count,
			loop = recipe.Loop or false,
			velocity = velocity,
			frames = data,
			models = frames,
		}
		local gap = 0

		for i = 0, count - 1 do
			gap = math.max(gap, (frames[0][1][i] - frames[frame_count - 1][1][i]):GetLength())
		end

		logn(
			string.format(
				"%s %-20s %.2fs %.2f m/s, was %.2f, stride %.2f, shift %d%s",
				body,
				name,
				seconds,
				math.sqrt(velocity[1] ^ 2 + velocity[2] ^ 2),
				native,
				stride,
				recipe.shifted or 0,
				recipe.Loop and gap > 0.02 and string.format(" DOES NOT LOOP, off by %.3f m", gap) or ""
			)
		)
		return cache[name]
	end

	local names, clips, bone_parents = {}, {}, {}

	for name in pairs(RECIPES) do
		names[#names + 1] = name
	end

	table.sort(names)

	for i, name in ipairs(names) do
		clips[i] = make(name)
	end

	for i = 1, count do
		bone_parents[i] = parents[i - 1]
	end

	local data = clip_bank.Encode{
		bone_names = skeleton.BoneNames,
		parents = bone_parents,
		bind = skeleton.BindLocal,
		clips = clips,
	}
	assert(fs.write_file(OUT .. body .. ".clips", data))
	logn(OUT .. body .. ".clips ", #data, " bytes")
end

bake("male")
bake("female")
os.exit(0)
