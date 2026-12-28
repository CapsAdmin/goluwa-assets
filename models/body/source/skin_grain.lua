-- makes textures/body/skin_pores.dds and skin_lines.dds, a patch of skin that repeats and that all faces share, see material/skin_detail.lua:
-- luajit glw --3d --background --exit-on-error --no-audio lua addons/goluwa-assets/models/body/source/skin_grain.lua
-- red and green are the slopes along x and y, blue how deep a pore is or how high the skin between the lines is.
--
-- How pores and lines lie, their sizes and the profile of a pore are those of https://github.com/EddizEge/nobody (MIT, (c) 2026 Ediz Ege
-- Mercan): points that keep a distance from each other, of which some are pores that are seen, and lines between neighbors with nothing
-- between them
local ffi = require("ffi")
local fs = import("goluwa/filesystem/fs.lua")
local texture_compress = import("goluwa/render/texture_compress.lua")
local OUT = os.getenv("OUT") or "addons/goluwa-assets/textures/body/"
local SIZE = 1024
-- millimeters from here on. TILE is SKIN_GRAIN_TILE in the shader
local TILE = 32
local PIXEL = TILE / SIZE
local SPACING = 0.375
local PORE = 0.32
-- the slopes that are 1 in the texture, for pores of 0.1 mm and lines of 0.02 mm, the same as in the shader
local PORE_DEPTH, PORE_SLOPE = 0.1, 0.8
local LINE_DEPTH, LINE_SLOPE = 0.02, 0.5
-- SKIN_LINES_MIDDLE in the shader
local LINES_MIDDLE = 0.481
local floor, sqrt, exp, max, min, random = math.floor, math.sqrt, math.exp, math.max, math.min, math.random
math.randomseed(7)

local function around(d)
	return d - floor(d / TILE + 0.5) * TILE
end

local function normal()
	return sqrt(-2 * math.log(max(random(), 1e-6))) * math.cos(2 * math.pi * random())
end

-- noise that repeats, about -1 to 1, count cells along a side
local function new_noise(count)
	local values = {}

	for i = 0, count * count - 1 do
		values[i] = random() * 2 - 1
	end

	return function(x, y)
		x, y = x / TILE * count, y / TILE * count
		local ix, iy = floor(x), floor(y)
		local fx, fy = x - ix, y - iy
		fx, fy = fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy)
		local x0, x1, y0, y1 = ix % count, (ix + 1) % count, iy % count, (iy + 1) % count
		local a = values[y0 * count + x0] * (1 - fx) + values[y0 * count + x1] * fx
		local b = values[y1 * count + x0] * (1 - fx) + values[y1 * count + x1] * fx
		return a * (1 - fy) + b * fy
	end
end

-- points in cells, to find those near a place
local CELLS = 64
local CELL = TILE / CELLS
local cells, points = {}, {}

for i = 0, CELLS * CELLS - 1 do
	cells[i] = {}
end

local function each_near(x, y, radius, callback)
	local reach = math.ceil(radius / CELL)
	local cx, cy = floor(x / CELL), floor(y / CELL)

	for iy = cy - reach, cy + reach do
		for ix = cx - reach, cx + reach do
			for _, point in ipairs(cells[(iy % CELLS) * CELLS + ix % CELLS]) do
				local dx, dy = around(point.x - x), around(point.y - y)

				if dx * dx + dy * dy < radius * radius and callback(point, dx, dy) then return true end
			end
		end
	end

	return false
end

local wide, narrow, sizes = new_noise(6), new_noise(12), new_noise(7)

for _ = 1, 90000 do
	local x, y = random() * TILE, random() * TILE

	if not each_near(x, y, SPACING * (1 + 0.2 * narrow(x, y)), function() return true end) then
		local point = {x = x, y = y, rank = random(), reach = 0.5 + random()}
		table.insert(points, point)
		table.insert(cells[floor(y / CELL) % CELLS * CELLS + floor(x / CELL) % CELLS], point)
	end
end

local function new_map()
	return ffi.new("float[?]", SIZE * SIZE)
end

-- calls back for the pixels around a place, with how far they are from it
local function each_pixel(x, y, radius, callback)
	for iy = floor((y - radius) / PIXEL), floor((y + radius) / PIXEL) do
		for ix = floor((x - radius) / PIXEL), floor((x + radius) / PIXEL) do
			callback((iy % SIZE) * SIZE + ix % SIZE, (ix + 0.5) * PIXEL - x, (iy + 0.5) * PIXEL - y)
		end
	end
end

-- a wide mouth, a funnel and a narrow hole: how wide and how much of the depth
local PROFILE = {{1.35, 0.36}, {0.85, 0.34}, {0.42, 0.3}}
local pores = new_map()
local pore_count = 0

for _, point in ipairs(points) do
	local x, y = point.x, point.y
	-- close together in some places and far apart in others
	local density = 0.95 * max(0.35, min(1.8, 1 + 0.9 * wide(x, y) + 0.5 * narrow(x, y)))
	local radius = min(1.45, 1 / sqrt(math.pi * density))
	local hidden = each_near(x, y, radius * 1.5, function(other, dx, dy)
		local reach = radius * other.reach
		return other ~= point and other.rank > point.rank and dx * dx + dy * dy < reach * reach
	end)
	local across

	if not hidden then
		across = max(0.12, min(0.55, PORE * exp(0.5 * max(-2.2, min(1.7, normal())) + 0.35 * sizes(x, y) - 0.07)))
	elseif random() < 0.3 then
		across = 0.09 + 0.06 * random()
	end

	if across then
		pore_count = pore_count + 1
		local deep = (across / PORE) ^ 0.8 * (0.75 + 0.5 * random())

		-- a fifth is filled and stands out a little
		if across > 0.18 and random() < 0.22 then deep = deep * (-0.12 - 0.3 * random()) end

		local long = 1 + 0.45 * random()
		-- most are drawn out along the same way
		local angle = 0.3 + normal() * 0.6
		local c, s = math.cos(angle), math.sin(angle)
		local scale = across / 2.6

		each_pixel(x, y, scale * 1.35 * 3.4 * sqrt(long) + PIXEL * 2, function(i, dx, dy)
			local along, side = dx * c + dy * s, dy * c - dx * s
			local sum = 0

			for _, part in ipairs(PROFILE) do
				local n = part[1] * part[1] * scale * scale
				local blur = PIXEL * PIXEL / 6
				local v1, v2 = n * long + blur, n / long + blur
				sum = sum + part[2] * n / sqrt(v1 * v2) * exp(-0.5 * (along * along / v1 + side * side / v2))
			end

			pores[i] = pores[i] - deep * sum
		end)
	end
end

-- the net of fine lines. In every small area those of one direction are deeper, so that they go on from one to the next
local lines = new_map()
local way_x, way_y, deeper = new_noise(20), new_noise(20), new_noise(9)
local line_count = 0

for _, a in ipairs(points) do
	local near = {}

	each_near(a.x, a.y, SPACING * 3.2, function(point, dx, dy)
		if point ~= a then table.insert(near, {point = point, x = dx, y = dy}) end
	end)

	for _, b in ipairs(near) do
		local free = a.rank < b.point.rank

		for _, c in ipairs(near) do
			if not free then break end

			if c ~= b and c.x * (c.x - b.x) + c.y * (c.y - b.y) < 0 then free = false end
		end

		-- some are too shallow to be seen
		if free and random() < 0.75 then
			line_count = line_count + 1
			local length2 = b.x * b.x + b.y * b.y
			local mx, my = a.x + b.x / 2, a.y + b.y / 2
			local deep = exp(
				0.32 * max(-2.2, min(2, normal())) + 1.1 * (
						way_x(mx, my) * (b.x * b.x - b.y * b.y) + way_y(mx, my) * 2 * b.x * b.y
					) / length2 - 0.25
			) * (1 + 0.5 * deeper(mx, my))
			deep = deep / (1 + (deep / 2.2) ^ 2) ^ 0.5

			each_pixel(mx, my, sqrt(length2) / 2 + 0.2, function(i, dx, dy)
				dx, dy = dx + b.x / 2, dy + b.y / 2
				local t = max(0, min(1, (dx * b.x + dy * b.y) / length2))
				local ox, oy = dx - b.x * t, dy - b.y * t
				local d2 = ox * ox + oy * oy
				-- the deepest counts, as lines that meet are not deeper there
				lines[i] = min(lines[i], -deep * (0.6 * exp(-d2 / (2 * 0.034 ^ 2)) + 0.4 * exp(-d2 / (2 * 0.07 ^ 2))))
			end)
		end
	end
end

-- soft mounds of half a millimeter to one with narrow valleys between them, which break up the shine. There are more of them in some places
local COLUMNS = 40
local WIDTH = TILE / COLUMNS
local mounds = {}

for i = 0, COLUMNS * COLUMNS - 1 do
	mounds[i] = {
		x = (i % COLUMNS + 0.5 + (random() - 0.5) * 0.9) * WIDTH,
		y = (floor(i / COLUMNS) + 0.5 + (random() - 0.5) * 0.9) * WIDTH,
		high = 0.5 + random(),
	}
end

local clear, wavy, swell = new_noise(9), new_noise(26), new_noise(22)

for y = 0, SIZE - 1 do
	for x = 0, SIZE - 1 do
		local px, py = (x + 0.5) * PIXEL, (y + 0.5) * PIXEL
		-- the valleys are not straight
		local wx, wy = px + wavy(px, py) * 0.3, py + wavy(py, px) * 0.3
		local cx, cy = floor(wx / WIDTH), floor(wy / WIDTH)
		local nearest, a, ax, ay = 1e9

		for iy = cy - 1, cy + 1 do
			for ix = cx - 1, cx + 1 do
				local mound = mounds[(iy % COLUMNS) * COLUMNS + ix % COLUMNS]
				local dx, dy = around(mound.x - wx), around(mound.y - wy)
				local d = dx * dx + dy * dy

				if d < nearest then nearest, a, ax, ay = d, mound, dx, dy end
			end
		end

		-- to the closest of the lines halfway to those around it
		local from_edge = 1e9

		for iy = cy - 2, cy + 2 do
			for ix = cx - 2, cx + 2 do
				local mound = mounds[(iy % COLUMNS) * COLUMNS + ix % COLUMNS]

				if mound ~= a then
					local dx, dy = around(mound.x - wx), around(mound.y - wy)
					from_edge = min(from_edge, (dx * dx + dy * dy - nearest) / (2 * sqrt((ax - dx) ^ 2 + (ay - dy) ^ 2)))
				end
			end
		end

		local t = min(1, from_edge / (WIDTH * 0.5))
		local dome = t * t * (3 - 2 * t) * a.high
		local i = y * SIZE + x
		lines[i] = lines[i] * 0.6 + dome * 2.6 * max(0.15, 0.7 + 0.6 * clear(px, py)) + swell(px, py) * 1.6
	end
end

-- the mean of what is around each pixel, so that how high it is does not go by waves that are wider than a mound: they are blotches from afar
local function blur(map, radius)
	for _, step in ipairs{{1, SIZE}, {SIZE, 1}, {1, SIZE}, {SIZE, 1}} do
		local out = new_map()

		for row = 0, SIZE - 1 do
			local start, sum = row * step[2], 0

			for i = -radius, radius do
				sum = sum + map[start + (i % SIZE) * step[1]]
			end

			for i = 0, SIZE - 1 do
				out[start + i * step[1]] = sum / (radius * 2 + 1)
				sum = sum + map[start + ((i + radius + 1) % SIZE) * step[1]] - map[start + ((i - radius) % SIZE) * step[1]]
			end
		end

		map = out
	end

	return map
end

local function write(name, map, depth, slope, blue)
	local pixels = ffi.new("uint8_t[?]", SIZE * SIZE * 4)
	local cut, sum = 0, 0

	local function byte(value)
		if value < 0 or value > 1 then cut = cut + 1 end

		return floor(max(0, min(1, value)) * 255 + 0.5)
	end

	for y = 0, SIZE - 1 do
		for x = 0, SIZE - 1 do
			local i = y * SIZE + x
			local sx = (map[y * SIZE + (x + 1) % SIZE] - map[y * SIZE + (x - 1) % SIZE]) * depth / (2 * PIXEL)
			local sy = (map[(y + 1) % SIZE * SIZE + x] - map[(y - 1) % SIZE * SIZE + x]) * depth / (2 * PIXEL)
			sum = sum + sx * sx + sy * sy
			pixels[i * 4] = byte((sx / slope * 127 + 128) / 255)
			pixels[i * 4 + 1] = byte((sy / slope * 127 + 128) / 255)
			pixels[i * 4 + 2] = floor(max(0, min(1, blue(map[i], i))) * 255 + 0.5)
			pixels[i * 4 + 3] = 255
		end
	end

	local data = texture_compress.Recompress{
		sources = {{pixels = pixels, width = SIZE, height = SIZE}},
		format = "bc7",
		kind = "linear",
	}
	assert(fs.write_file(OUT .. name .. ".dds", data))
	logn(string.format("GRAIN %s %d bytes, mean square of the slope %.4f, %d cut", name, #data, sum / SIZE / SIZE, cut))

	if os.getenv("RAW") then fs.write_file(os.getenv("RAW") .. "/" .. name .. ".rgba", ffi.string(pixels, SIZE * SIZE * 4)) end
end

write("skin_pores", pores, PORE_DEPTH, PORE_SLOPE, function(h) return -h / 2 end)
local level = blur(lines, 14)
write("skin_lines", lines, LINE_DEPTH, LINE_SLOPE, function(h, i) return (h - level[i]) / 7 + LINES_MIDDLE end)
logn("GRAIN ", #points, " points, ", pore_count, " pores, ", line_count, " lines")
import("goluwa/system.lua").ShutDown(0)
