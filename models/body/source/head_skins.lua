-- splits skins for MakeHuman (CC0) into the layers that lua/body/head_skin.lua makes the skin of a head out of:
-- FACES=<folder with the files below> luajit glw --3d --background --exit-on-error --no-audio lua addons/goluwa-assets/models/body/source/head_skins.lua
--
-- Out of the asset packs at https://static.makehumancommunity.org/assets/assetpacks.html
-- makehuman_system_assets: young_ and old_ with lightskinned_ and darkskinned_ and male_ and female_diffuse.png
-- skins02: young_lightskinned_male_diffuse_Freckles.png, _Ginger.png and _GothMakeup.png, Aksel_Skin_NRM.png
--
-- textures/body/head_male.dds, head_female.dds: what is uneven in the color of young skin, 0.5 (linear) is as the skin is. Without
-- hair, the color of the lips and what is painted between the lids
-- textures/body/skin_young_male.dds, skin_young_female.dds: the same of what outfits leave bare of the rest of the body, laid out as
-- by skins.py
-- textures/body/skin_young_normal.dds: how that is bent
-- textures/body/head_layers.dds: where the lips, freckles and moles are, and in alpha the hair of the head
-- textures/body/head_wrinkles.dds: how high old skin is, 0.5 is even: of a man in red and of a woman in green
local ffi = require("ffi")
local fs = import("goluwa/filesystem/fs.lua")
local codec = import("goluwa/codec.lua")
local texture_compress = import("goluwa/render/texture_compress.lua")
local FROM = assert(os.getenv("FACES"), "FACES is the folder of the skins")
local OUT = "addons/goluwa-assets/textures/body/"
-- where the outside of the head is on a skin, in pixels from the top left. It is on its side: up is to the left
local X, Y, WIDTH, HEIGHT = 1312, 372, 724, 1372
-- the row of the middle of the face, and the columns between the eyes and the mouth
local MIDDLE, EYES, MOUTH = 683, 396, 535
local COUNT = WIDTH * HEIGHT
local floats = ffi.typeof("float[?]")
local min, max, exp, log = math.min, math.max, math.exp, math.log
local to_linear = {}

for i = 0, 255 do
	local c = i / 255
	to_linear[i] = c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
end

local function smoothstep(from, to, x)
	local t = max(min((x - from) / (to - from), 1), 0)
	return t * t * (3 - 2 * t)
end

local function map(get)
	local out = floats(COUNT)

	for y = 0, HEIGHT - 1 do
		for x = 0, WIDTH - 1 do
			out[y * WIDTH + x] = get(y * WIDTH + x, x, y)
		end
	end

	return out
end

local function read_image(name)
	local path = FROM .. "/" .. name .. ".png"
	local image = assert(codec.DecodeData("skin.png", (assert(fs.read_file(path), path))))
	return ffi.cast("uint8_t *", image.buffer:GetBuffer()), image
end

-- {red, green, blue}, linear
local function read(name)
	local pixels, image = read_image(name)
	local out = {}

	for channel = 1, 3 do
		out[channel] = map(function(i, x, y)
			-- the lowest row is the first
			return to_linear[pixels[((image.height - 1 - y - Y) * image.width + x + X) * 4 + channel - 1]]
		end)
	end

	return out
end

-- three passes of a box, which is close to a gaussian that is size pixels wide
local function blur(values, size)
	local radius = max(math.floor(size + 0.5), 1)

	local function pass(from, count, lines, step, line_step)
		local out = floats(COUNT)

		for line = 0, lines - 1 do
			local at, sum = line * line_step, 0

			for i = -radius, radius do
				sum = sum + from[at + max(min(i, count - 1), 0) * step]
			end

			for i = 0, count - 1 do
				out[at + i * step] = sum / (radius * 2 + 1)
				sum = sum + from[at + min(i + radius + 1, count - 1) * step] - from[at + max(i - radius, 0) * step]
			end
		end

		return out
	end

	for _ = 1, 3 do
		values = pass(pass(values, WIDTH, HEIGHT, 1, WIDTH), HEIGHT, WIDTH, WIDTH, 1)
	end

	return values
end

local function get_light(skin)
	return map(function(i)
		return skin[1][i] * 0.3 + skin[2][i] * 0.6 + skin[3][i] * 0.1
	end)
end

-- the values with what is around it where the mask is 1: what is close if there is any, and the mean of all far from everything
local function fill(values, mask)
	local sum, count = 0, 0

	for i = 0, COUNT - 1 do
		sum, count = sum + values[i] * (1 - mask[i]), count + 1 - mask[i]
	end

	local filled = map(function() return sum / count end)

	for _, size in ipairs{100, 50, 24, 12, 5, 2} do
		local weight = blur(map(function(i) return 1 - mask[i] end), size)
		local around = blur(map(function(i) return values[i] * (1 - mask[i]) end), size)

		for i = 0, COUNT - 1 do
			local share = smoothstep(0.03, 0.4, weight[i])

			if share > 0 then filled[i] = filled[i] + (around[i] / weight[i] - filled[i]) * share end
		end
	end

	return map(function(i) return values[i] + (filled[i] - values[i]) * mask[i] end)
end

local function get_mask(low, high, values)
	return map(function(i) return smoothstep(low, high, values[i]) end)
end

local function either(...)
	local masks = {...}
	return map(function(i)
		local most = 0

		for _, mask in ipairs(masks) do
			most = max(most, mask[i])
		end

		return most
	end)
end

local young = {male = read("young_lightskinned_male_diffuse"), female = read("young_lightskinned_female_diffuse")}
local plain = get_light(young.male)

-- how much darker one that was painted over is
local function get_change(name)
	local light = get_light(read("young_lightskinned_male_diffuse_" .. name))
	local change = map(function(i) return light[i] / max(plain[i], 0.01) end)
	-- the whole of it is of another tone
	local around = blur(change, 40)
	return map(function(i) return change[i] / max(around[i], 0.01) end), change
end

local _, makeup = get_change("GothMakeup")
makeup = blur(makeup, 1)
local painted = get_mask(-0.72, -0.5, map(function(i) return -makeup[i] end))
local lips = map(function(i, x) return x > (EYES + MOUTH) / 2 and painted[i] or 0 end)
local eyes = map(function(i, x) return x <= (EYES + MOUTH) / 2 and painted[i] or 0 end)
-- hair is black on dark skin
local hair = {}

for body in pairs(young) do
	for _, age in ipairs{"young", "old"} do
		local light = blur(get_light(read(age .. "_darkskinned_" .. body .. "_diffuse")), 5)
		-- the skin of the cheek next to it
		local skin = light[(MIDDLE + 90) * WIDTH + 470]
		hair[age .. body] = map(function(i, x, y)
			-- the sockets of the eyes are dark too
			local inside = 1 - smoothstep(0.85, 1.1, math.sqrt(((x - 430) / 125) ^ 2 + ((y - MIDDLE) / 170) ^ 2))
			return x < 470 and (1 - smoothstep(0.35, 0.75, light[i] / skin)) * (1 - inside) or 0
		end)
	end
end

-- the edge of the lids on the texture of the head: {off the middle of the face, down it}, as measured on the mesh. What is in it is
-- painted eyeball
local LIDS = {
	{46.5, 410}, {45.5, 407}, {50.5, 402}, {59.5, 397}, {65.5, 395}, {71.5, 394}, {77.5, 395}, {85.5, 398},
	{89.5, 401}, {89.5, 406}, {86.5, 412}, {80.5, 416}, {74.5, 417}, {62.5, 417}, {54.5, 415},
}
local lids = map(function(_, x, y)
	local across, inside = math.abs(y - (HEIGHT - 1) / 2), false

	for i, a in ipairs(LIDS) do
		local b = LIDS[i % #LIDS + 1]

		if (a[2] > x) ~= (b[2] > x) and across < (b[1] - a[1]) * (x - a[2]) / (b[2] - a[2]) + a[1] then
			inside = not inside
		end
	end

	return inside and 1 or 0
end)

local function widen(mask, size)
	return get_mask(0.02, 0.3, blur(mask, size))
end

local function write(name, format, kind, get)
	local pixels = ffi.new("uint8_t[?]", COUNT * 4)

	for i = 0, COUNT - 1 do
		for channel = 0, 3 do
			-- as they were read
			local to = (HEIGHT - 1 - math.floor(i / WIDTH)) * WIDTH + i % WIDTH
			pixels[to * 4 + channel] = max(min(get(i, channel + 1), 1), 0) * 255 + 0.5
		end
	end

	assert(fs.write_file("tmp/skin/" .. name .. ".rgba", ffi.string(pixels, COUNT * 4)))
	local data = texture_compress.Recompress{
		sources = {{pixels = pixels, width = WIDTH, height = HEIGHT}},
		format = format,
		kind = kind,
	}
	assert(fs.write_file(OUT .. name .. ".dds", data))
	logn(name, " ", #data, " bytes")
end

-- outside of the head there is nothing to take
local function is_face(x, y)
	local across = math.abs(y - MIDDLE)
	return across < 420 and x > 200 and x < 700 - max(across - 80, 0) * 0.55
end

local outside = map(function(_, x, y) return is_face(x, y) and 0 or 1 end)
local heights = {}

for body, skin in pairs(young) do
	local mask = either(widen(hair["young" .. body], 22), widen(lids, 1), widen(lips, 4), outside, map(function(_, x, y)
		-- the hairline, and what is painted at the outer corners of the eyes
		local corner = body == "female" and
			1 - smoothstep(7, 17, math.sqrt((x - 402) ^ 2 + ((math.abs(y - 685.5) - 101) / 1.5) ^ 2)) or
			0
		return max(1 - smoothstep(265, 330, x), corner)
	end))
	local out = {}

	for channel = 1, 3 do
		out[channel] = fill(skin[channel], mask)

		do
			-- the folds of the lips without their color, which is a setting. Nor the teeth, which are painted between them
			local inside = blur(lips, 1)
			local weight = blur(lips, 12)
			local around = blur(map(function(i) return skin[channel][i] * lips[i] end), 12)

			for i = 0, COUNT - 1 do
				if inside[i] > 0.01 then
					local fold = skin[channel][i] / max(around[i] / max(weight[i], 0.01), 0.01)
					out[channel][i] = out[channel][i] * (1 + (max(min(fold, 1.12), 0.72) - 1) * inside[i])
				end
			end
		end

		local wide = blur(out[channel], 40)
		-- the mean of the neck, where the head ends
		local sum, count = 0, 0

		for y = MIDDLE - 200, MIDDLE + 200, 4 do
			for x = 560, 640, 4 do
				local i = y * WIDTH + x

				if mask[i] < 0.01 then sum, count = sum + out[channel][i], count + 1 end
			end
		end

		local mean = sum / count

		for i = 0, COUNT - 1 do
			-- even around where the head ends, so that it goes on as the body does
			local x, across = i % WIDTH, math.abs(math.floor(i / WIDTH) - MIDDLE)
			local ends = max(smoothstep(-190, -20, x - 700 + max(across - 80, 0) * 0.55), smoothstep(300, 380, across))
			out[channel][i] = out[channel][i] / (mean + (wide[i] - mean) * ends) * 0.5
		end
	end

	write("head_" .. body, "bc7", "srgb", function(i, channel)
		if channel == 4 then return 1 end

		local c = max(out[channel][i], 0)
		return c <= 0.0031308 and c * 12.92 or 1.055 * c ^ (1 / 2.4) - 0.055
	end)

	-- light comes from everywhere in those photos, so what is dark is deep
	local function get_height(name)
		local light = get_light(read(name .. "_lightskinned_" .. body .. "_diffuse"))
		local value = map(function(i) return log(max(light[i], 0.01)) end)
		local fine, wide = blur(value, 0.6), blur(value, 14)
		return map(function(i) return fine[i] - wide[i] end)
	end

	local old, now = get_height("old"), get_height("young")
	local covered = blur(either(widen(hair["old" .. body], 16), widen(lids, 4), widen(lips, 3), widen(outside, 12)), 3)
	heights[body] = map(function(i, x, y)
		-- the holes of the nose
		local nose = exp(-((x - 480) / 16) ^ 2 - ((math.abs(y - MIDDLE) - 14) / 22) ^ 2)
		local ears = 1 - smoothstep(45, 65, math.sqrt((x - 425) ^ 2 + (math.abs(y - MIDDLE) - 288) ^ 2))
		-- light spots are what was painted, not skin
		return max(min(old[i] - now[i], 0.12), -0.3) * (1 - covered[i]) * (1 - min(nose * 1.5, 1)) * (1 - ears)
	end)
end

write("head_wrinkles", "bc7", "linear", function(i, channel)
	return channel == 1 and heights.male[i] + 0.5 or channel == 2 and heights.female[i] + 0.5 or channel == 3 and 0 or 1
end)

local freckles, moles = get_change("Ginger"), get_change("Freckles")
write("head_layers", "bc7", "linear", function(i, channel)
	if channel == 1 then return lips[i] end

	if channel == 4 then return hair.youngmale[i] end

	-- not on what is painted into the eyes
	return (1 - (channel == 2 and freckles or moles)[i] - 0.04) * 2.2 * (1 - eyes[i]) * (1 - lips[i])
end)

do
	-- as BARE in skins.py, how much of the normal map is left of each
	local OUT_WIDTH, OUT_HEIGHT, MARGIN = 1024, 512, 60
	local BARE = {
		{728, 1632, 416, 416, 0, 0, 1},
		{0, 248, 264, 272, 432, 0, 0.6},
		{548, 36, 232, 280, 712, 0, 0.25},
		{246, 1606, 224, 172, 432, 296, 1},
		{50, 1690, 256, 216, 664, 288, 1},
	}

	local function write_body(name, format, kind, plain, get)
		local pixels = ffi.new("uint8_t[?]", OUT_WIDTH * OUT_HEIGHT * 4)

		for i = 0, OUT_WIDTH * OUT_HEIGHT - 1 do
			for channel = 0, 3 do
				pixels[i * 4 + channel] = plain[channel + 1]
			end
		end

		for _, part in ipairs(BARE) do
			local x, y, width, height, to_x, to_y, share = unpack(part)

			for channel = 0, 2 do
				local value = get(part, channel, share)

				for row = 0, height - 1 do
					for column = 0, width - 1 do
						local to = (OUT_HEIGHT - 1 - row - to_y) * OUT_WIDTH + column + to_x
						pixels[to * 4 + channel] = max(min(value(column, row), 1), 0) * 255 + 0.5
					end
				end
			end
		end

		local data = texture_compress.Recompress{
			sources = {{pixels = pixels, width = OUT_WIDTH, height = OUT_HEIGHT}},
			format = format,
			kind = kind,
		}
		assert(fs.write_file(OUT .. name .. ".dds", data))
		logn(name, " ", #data, " bytes")
	end

	local outlines, kept = read_image("young_lightskinned_male_diffuse")

	for body in pairs(young) do
		local pixels, image = read_image("young_lightskinned_" .. body .. "_diffuse")
		write_body("skin_young_" .. body, "bc7", "srgb", {188, 188, 188, 255}, function(part, channel)
			local size = image.width

			-- on a map as large as that of the head, which all of them fit on
			local function get_pixel(pixels, column, row)
				local x = max(min(part[1] + min(column - MARGIN, part[3] + MARGIN), size - 1), 0)
				local y = max(min(part[2] + min(row - MARGIN, part[4] + MARGIN), size - 1), 0)
				return pixels + ((size - 1 - y) * size + x) * 4
			end

			-- what is between the parts is not skin: with it in the mean the skin next to it would be darker, as where the neck goes on as the
			-- head. The photo of the man has one color there, and both have the same parts. The last pixels before it are not clean
			local is_skin = blur(map(function(_, column, row)
				local pixel = get_pixel(outlines, column, row)
				return max(math.abs(pixel[0] - 237), math.abs(pixel[1] - 187), math.abs(pixel[2] - 152)) > 2 and 1 or 0
			end), 5)

			for i = 0, COUNT - 1 do
				is_skin[i] = smoothstep(0.88, 1, is_skin[i])
			end

			local value = map(function(i, column, row)
				return to_linear[get_pixel(pixels, column, row)[channel]] * is_skin[i]
			end)
			local wide, weight = blur(value, 30), blur(is_skin, 30)
			return function(column, row)
				local i = (row + MARGIN) * WIDTH + column + MARGIN
				local c = (value[i] / max(wide[i] / max(weight[i], 1e-4), 1e-4) + 1 - is_skin[i]) * 0.5
				return c <= 0.0031308 and c * 12.92 or 1.055 * c ^ (1 / 2.4) - 0.055
			end
		end)
	end

	assert(kept.width == 2048)
	local pixels, image = read_image("Aksel_Skin_NRM")
	write_body("skin_young_normal", "bc5", "normal", {128, 128, 255, 255}, function(part, channel, share)
		return function(column, row)
			local value = pixels[((image.height - 1 - row - part[2]) * image.width + column + part[1]) * 4 + channel] / 255
			return channel == 2 and value or 0.5 + (value - 0.5) * share
		end
	end)
end

import("goluwa/system.lua").ShutDown(0)
