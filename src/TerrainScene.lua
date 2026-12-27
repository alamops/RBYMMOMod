-- What each place a battle can be fought in is made of: the lie of the land,
-- what it is covered in, what stands on it, the light, the sky and the air.
-- src/TerrainStage.lua draws it; src/Terrain.lua picks the place.
--
-- `M.build(kind, spec)` answers a table for the stage.  spec: seed (a number;
-- one map always grows the same trees), light ("day" | "dusk" | "night"),
-- accent (a color, for the rooms that wear one).
--
-- World: x right, y away, z up, in arena pixels; the sides' ground is at
-- Stage.PADS, trainers stand further out along the same rows.  So nothing tall
-- stands nearer than y = 215, and nothing at all on the pads.

local need = ...
local Stage = need("TerrainStage")
local Shape = Stage.Shape

local M = {}

local sin, cos, pi, floor, sqrt = math.sin, math.cos, math.pi, math.floor, math.sqrt
local max, min, abs = math.max, math.min, math.abs
local chance = Shape.chance

-- ------- models: every one stands on z = 0 at its own size

local MODELS = {}
Stage.models = MODELS

local BARK, BARK2 = { 0.42, 0.30, 0.22 }, { 0.50, 0.40, 0.32 }
local STONE, WHITE = { 0.56, 0.55, 0.55 }, { 1, 1, 1 }
local LEAF = { 1, 1, 1 }           -- a scene's tint colors it

local function broad(t, seed, wide)
  local x = (chance(seed, 1) - 0.5) * 8
  Shape.tube(t, 9, { { 0, 0, -4, 8 }, { 0, 0, 3, 5.4 }, { x * 0.4, 0, 22, 4.2 }, { x, 1, 44, 3.2 } }, BARK, { lean = 0.1 })
  Shape.tube(t, 6, { { x * 0.4, 0, 24, 2.6 }, { x * 0.4 + 14, 2, 46, 1.2 } }, BARK, { lean = 0.2 })
  Shape.tube(t, 6, { { x * 0.4, 0, 27, 2.4 }, { x * 0.4 - 15, -2, 48, 1.1 } }, BARK, { lean = 0.2 })
  for i, b in ipairs({ { 0, 0, 64, 27 }, { 19, 3, 54, 19 }, { -20, 0, 56, 20 }, { 5, -9, 50, 18 }, { -7, 3, 80, 18 }, { 12, 2, 76, 15 } }) do
    local k = 0.9 + chance(seed + i, 2) * 0.25
    Shape.stone(t, x + b[1] * wide, b[2], b[3], b[4] * 0.74 * wide * k, b[4] * 0.70, b[4] * 0.66 * k, seed + i, { 0.15, 0.23, 0.12 }, { lean = 0.4, shine = 0 })
    Shape.leaves(t, floor(b[4] * 4.6), x + b[1] * wide, b[2], b[3], b[4] * wide * k, b[4] * 0.9, b[4] * 0.86 * k, 5.6, LEAF, { lean = 0.75, shine = 0.04 })
  end
end
MODELS.tree = function(t) broad(t, 3, 1) end
MODELS.tree2 = function(t) broad(t, 11, 1.16) end
MODELS.bush = function(t)
  for i, b in ipairs({ { 0, 0, 7, 12 }, { 11, 2, 5, 9 }, { -11, 1, 5, 9 }, { 3, -5, 4, 8 } }) do
    Shape.stone(t, b[1], b[2], b[3], b[4] * 0.8, b[4] * 0.75, b[4] * 0.72, i, { 0.14, 0.22, 0.11 }, { lean = 0.2, shine = 0 })
    Shape.leaves(t, b[4] * 7, b[1], b[2], b[3], b[4], b[4] * 0.9, b[4] * 0.88, 3.8, LEAF, { lean = 0.5, shine = 0.05 })
  end
end
MODELS.pine = function(t)
  Shape.tube(t, 8, { { 0, 0, -4, 6 }, { 0, 0, 8, 4 }, { 0, 0, 92, 0.6 } }, BARK, { lean = 0.1 })
  for k = 0, 8 do
    local z, r = 17 + k * 9.6, 28 * (1 - k / 9.4) ^ 0.85 + 1.5
    local n = 12 + floor(r)
    for i = 1, n do
      local a = i / n * 2 * pi + k * 0.7 + chance(i, k) * 0.25
      local ca, sa, w = cos(a), sin(a), 2.7 + r * 0.10
      local long = r * (0.82 + chance(i, k + 20) * 0.3)
      local shade = 0.78 + 0.34 * chance(i, k + 40)
      for q = 0, 1 do
        local u0, u1 = q / 2, (q + 1) / 2
        local function at(u, s) return { ca * long * u - sa * s * w * (1.1 - u), sa * long * u + ca * s * w * (1.1 - u), z + 5 - u * u * (7 + r * 0.32) - abs(s) * 1.4 } end
        local up = #t
        Shape.quad(t, at(u0, -1), at(u0, 0), at(u1, 0), at(u1, -1), { shade, shade, shade }, { lean = 0.6 * u1 })
        Shape.quad(t, at(u0, 0), at(u0, 1), at(u1, 1), at(u1, 0), { shade, shade, shade }, { lean = 0.6 * u1 })
        for j = up + 1, #t do
          local c = t[j]
          if c[6] < 0 then c[4], c[5], c[6] = -c[4], -c[5], -c[6] end
          -- Mark it a leaf that is solid all over, so it takes the scene's tint.
          c[13], c[14] = -1, -1
        end
      end
    end
  end
end
MODELS.palm = function(t)
  local rings = {}
  for i = 0, 9 do local v = i / 9; rings[i + 1] = { 20 * v * v, 0, -4 + 78 * v, 4.6 - 2.2 * v + (i % 2) * 0.6 } end
  Shape.tube(t, 9, rings, { 0.56, 0.44, 0.31 }, { lean = 0.25 })
  for i = 1, 12 do
    local a = i / 12 * 2 * pi + chance(i, 1) * 0.3
    local ca, sa, long, up = cos(a), sin(a), 40 + chance(i, 2) * 10, 10 + chance(i, 3) * 14
    local shade = 0.75 + chance(i, 4) * 0.35
    local from = #t
    for s = -1, 1, 2 do
      Shape.strip(t, 8, -sa * 0.8, ca * 0.8, function(v)
        local w = 5.4 * sin(min(1, v * 1.15 + 0.08) * pi) ^ 0.6 * (0.75 + 0.25 * (floor(v * 8) % 2))
        return 20 + ca * long * v - sa * s * w * 0.7, sa * long * v + ca * s * w * 0.7, 74 + up * sin(v * 2.6) - 30 * v * v - 1.5, max(0.2, w)
      end, { shade, shade, shade }, { lean = 0.9, shine = 0.2 })
    end
    for j = from + 1, #t do local c = t[j]; if c[6] < 0 then c[4], c[5], c[6] = -c[4], -c[5], -c[6] end; c[13], c[14] = -1, -1 end
  end
  for i = 1, 4 do Shape.stone(t, 20 + cos(i * 1.6) * 4, sin(i * 1.6) * 4, 70, 3.4, 3.4, 3.6, i, { 0.38, 0.25, 0.16 }) end
end
MODELS.rock = function(t) Shape.stone(t, 0, 0, 6, 20, 17, 16, 2, STONE) end
MODELS.rock2 = function(t) Shape.stone(t, 0, 0, 7, 17, 15, 21, 9, STONE); Shape.stone(t, 15, -5, 1, 9, 8, 8, 4, STONE) end
MODELS.pebbles = function(t)
  for i = 1, 6 do Shape.stone(t, (chance(i, 1) - 0.5) * 26, (chance(i, 2) - 0.5) * 20, 0.6, 1.6 + chance(i, 3) * 2.6, 1.6 + chance(i, 4) * 2, 1.4 + chance(i, 5) * 1.6, i, STONE) end
end
MODELS.crag = function(t)
  for i, b in ipairs({ { 0, 0, 34, 46, 34, 62 }, { 38, -6, 16, 28, 24, 34 }, { -36, 4, 20, 26, 24, 44 }, { 12, -24, 4, 22, 16, 18 } }) do
    Shape.stone(t, b[1], b[2], b[3], b[4], b[5], b[6], i * 3 + 1, STONE)
  end
end
MODELS.spire = function(t)
  local function one(x, y, r, h, s)
    local rings = {}
    for i = 0, 10 do local v = i / 10; rings[i + 1] = { x + sin(v * 4 + s) * 1.6, y, -4 + (h + 4) * v, r * (1 - v) ^ 1.25 * (1 + 0.13 * sin(v * 26 + s)) + 0.4 } end
    Shape.tube(t, 11, rings, STONE, { shine = 0.22 })
  end
  one(0, 0, 13, 62, 1); one(16, -5, 8, 30, 2); one(-14, -3, 7, 23, 3); one(5, -12, 5, 13, 4)
end
local function crystal(t, x, y, h, r, lx, ly, c)
  local n = 6
  local function at(i, k, z) local a = i / n * 2 * pi + x; return { x + cos(a) * r * k + lx * z, y + sin(a) * r * k + ly * z, z } end
  for i = 0, n - 1 do
    local s = 0.78 + 0.3 * chance(i, h)
    local col = { c[1] * s, c[2] * s, c[3] * s, 0.42 * s }
    Shape.quad(t, at(i, 0.8, -3), at(i + 1, 0.8, -3), at(i + 1, 1, h * 0.72), at(i, 1, h * 0.72), col, { shine = 0.9 })
    Shape.tri(t, at(i, 1, h * 0.72), at(i + 1, 1, h * 0.72), at(0, 0.05, h), col, { shine = 0.9 })
  end
end
local function cluster(c)
  return function(t)
    crystal(t, 0, 0, 40, 6, 0.05, 0, c); crystal(t, 9, -2, 26, 4.6, 0.35, -0.1, c); crystal(t, -9, 1, 30, 5, -0.30, 0, c)
    crystal(t, 4, -8, 15, 3.6, 0.2, -0.5, c); crystal(t, -6, -7, 12, 3, -0.4, -0.4, c)
    Shape.stone(t, 0, 0, -1, 15, 11, 5, 3, STONE)
  end
end
MODELS.crystal = cluster({ 0.42, 0.78, 1.0 })
MODELS.crystal2 = cluster({ 0.80, 0.50, 1.0 })
MODELS.ice = cluster({ 0.72, 0.90, 1.0 })
MODELS.flower = function(t)
  for i = 1, 7 do
    local x, y, h = (chance(i, 1) - 0.5) * 26, (chance(i, 2) - 0.5) * 20, 6 + chance(i, 3) * 5
    Shape.strip(t, 2, 1, 0, function(v) return x + v * v * 1.5, y, h * v, 0.35 end, { 0.30, 0.52, 0.20 }, { lean = 0.5 })
    for k = 0, 4 do
      local a = k / 5 * 2 * pi + i
      local from = #t
      Shape.quad(t, { x + 1.5, y, h }, { x + 1.5 + cos(a - 0.5) * 1.9, y + sin(a - 0.5) * 1.9, h + 0.6 }, { x + 1.5 + cos(a) * 2.9, y + sin(a) * 2.9, h + 0.9 },
        { x + 1.5 + cos(a + 0.5) * 1.9, y + sin(a + 0.5) * 1.9, h + 0.6 }, WHITE, { lean = 0.8 })
      for j = from + 1, #t do t[j][4], t[j][5], t[j][6], t[j][13], t[j][14] = 0, -0.3, 0.95, -1, -1 end
    end
    Shape.stone(t, x + 1.5, y, h + 0.7, 0.9, 0.9, 0.7, i, { 0.95, 0.75, 0.2 }, { lean = 0.8 })
  end
end
MODELS.fern = function(t)
  for i = 1, 11 do
    local a = i * 2.4
    local ca, sa, long = cos(a), sin(a), 14 + chance(i, 1) * 9
    local s, from = 0.75 + chance(i, 2) * 0.4, #t
    Shape.strip(t, 6, -sa, ca, function(v) return ca * long * v, sa * long * v, 13 * sin(v * 2.3), 2.6 * (1 - v) * (0.6 + 0.4 * (floor(v * 6) % 2)) + 0.15 end, { s, s, s }, { lean = 0.6 })
    for j = from + 1, #t do local c = t[j]; if c[6] < 0 then c[4], c[5], c[6] = -c[4], -c[5], -c[6] end; c[13], c[14] = -1, -1 end
  end
end
MODELS.reed = function(t)
  for i = 1, 14 do
    local x, y, h, b = (chance(i, 1) - 0.5) * 20, (chance(i, 2) - 0.5) * 12, 18 + chance(i, 3) * 18, (chance(i, 4) - 0.5) * 12
    Shape.strip(t, 4, 1, 0, function(v) return x + b * v * v, y, h * v, 0.9 * (1 - v) + 0.15 end, { 0.36, 0.52, 0.24 }, { lean = 0.9 })
    if i % 4 == 0 then Shape.tube(t, 6, { { x + b, y, h - 1, 1.3 }, { x + b, y, h + 6, 1.3 } }, { 0.40, 0.26, 0.15 }, { lean = 1 }) end
  end
end
MODELS.mushroom = function(t)
  for _, b in ipairs({ { 0, 0, 13, 7 }, { 9, -3, 8, 5 }, { -7, -4, 6, 4 } }) do
    Shape.tube(t, 8, { { b[1], b[2], -1, b[4] * 0.32 }, { b[1], b[2], b[3], b[4] * 0.24 } }, { 0.90, 0.84, 0.72 })
    local r = {}
    for i = 0, 6 do local v = i / 6; r[i + 1] = { b[1], b[2], b[3] - 1.5 + v * b[4] * 0.75, b[4] * sqrt(max(0, 1 - v * v)) + 0.05 } end
    Shape.tube(t, 12, r, { 0.78, 0.30, 0.22 }, { shine = 0.3 })
  end
end
MODELS.log = function(t)
  local from = #t
  Shape.tube(t, 11, { { 0, 0, -34, 7 }, { 0, 0, -10, 7.6 }, { 1, 0, 34, 6.4 } }, BARK)
  Shape.tube(t, 11, { { 1, 0, 34, 5.4 }, { 1, 0, 34.4, 5.2 } }, { 0.74, 0.58, 0.40 })
  for i = from + 1, #t do local c = t[i]; c[1], c[3], c[4], c[6] = c[3], c[1] + 5, c[6], c[4] end
end
MODELS.kelp = function(t)
  for i = 1, 6 do
    local x, y, h, s = (chance(i, 1) - 0.5) * 24, (chance(i, 2) - 0.5) * 14, 60 + chance(i, 3) * 60, chance(i, 4) * 6
    local from = #t
    Shape.strip(t, 14, 1, 0.2, function(v) return x + sin(v * 7 + s) * 5 * v, y, h * v, (2.6 + sin(v * 22) * 1.0) * (1 - v * 0.7) end, { 0.9, 0.9, 0.9 }, { lean = 1.6 })
    for j = from + 1, #t do local c = t[j]; c[13], c[14] = -1, -1 end
  end
end
MODELS.coral = function(t)
  local function arm(x, y, z, a, b, l, r, d)
    local x2, y2, z2 = x + cos(a) * cos(b) * l, y + sin(a) * cos(b) * l * 0.6, z + sin(b) * l
    Shape.tube(t, 6, { { x, y, z, r }, { x2, y2, z2, r * 0.72 } }, LEAF, { shine = 0.2 })
    if d > 0 then for k = -1, 1, 2 do arm(x2, y2, z2, a + k * 0.5, b + k * 0.42, l * 0.76, r * 0.72, d - 1) end end
  end
  for i = 0, 2 do arm(i * 7 - 7, i % 2 * 4, -1, i * 2.1, 1.35 + (i - 1) * 0.3, 11, 2.3, 3) end
  for j = 1, #t do t[j][13], t[j][14] = -1, -1 end
end
MODELS.grave = function(t)
  Shape.box(t, -9, -4, -3, 9, 4, 3, STONE)
  local c = { 0.62, 0.62, 0.66 }
  Shape.box(t, -6.5, -2, 3, 6.5, 2, 17, c)
  for i = 0, 7 do
    local a, b = i / 8 * pi, (i + 1) / 8 * pi
    for s = -1, 1, 2 do Shape.tri(t, { 0, 2 * s, 17 }, { cos(a) * 6.5, 2 * s, 17 + sin(a) * 6.5 }, { cos(b) * 6.5, 2 * s, 17 + sin(b) * 6.5 }, c) end
    Shape.quad(t, { cos(a) * 6.5, -2, 17 + sin(a) * 6.5 }, { cos(b) * 6.5, -2, 17 + sin(b) * 6.5 }, { cos(b) * 6.5, 2, 17 + sin(b) * 6.5 }, { cos(a) * 6.5, 2, 17 + sin(a) * 6.5 }, c)
  end
  for k = 0, 2 do Shape.box(t, -4, -2.4, 10 + k * 3, 4 - k, -1.9, 10.8 + k * 3, { 0.36, 0.36, 0.40 }) end
end
MODELS.deadtree = function(t)
  local function arm(x, z, a, l, r, d)
    local x2, z2 = x + sin(a) * l, z + cos(a) * l
    Shape.tube(t, 7, { { x, 0, z, r }, { (x + x2) / 2 + l * 0.05, (chance(d, l) - 0.5) * l * 0.3, (z + z2) / 2, r * 0.8 }, { x2, 0, z2, r * 0.55 } }, { 0.30, 0.26, 0.27 }, { lean = 0.1 })
    if d > 0 then arm(x2, z2, a + 0.5, l * 0.72, r * 0.55, d - 1); arm(x2, z2, a - 0.62, l * 0.66, r * 0.5, d - 1) end
  end
  arm(0, -4, 0.06, 38, 6, 4)
end
MODELS.candle = function(t)
  for i, b in ipairs({ { 0, 0, 12 }, { 5, -2, 8 }, { -5, -1, 6 } }) do
    Shape.tube(t, 8, { { b[1], b[2], -1, 1.8 }, { b[1], b[2], b[3], 1.6 } }, { 0.92, 0.88, 0.78, 0.15 })
    Shape.tube(t, 6, { { b[1], b[2], b[3], 0.5 }, { b[1], b[2], b[3] + 2, 1.2 }, { b[1], b[2], b[3] + 6, 0.05 } }, { 1, 0.72, 0.30, 1 })
  end
end
MODELS.column = function(t)
  local c = { 0.86, 0.85, 0.84 }
  Shape.box(t, -13, -13, -2, 13, 13, 7, c, { shine = 0.4 })
  local n = 20
  local function at(i, z) local a = i / n * 2 * pi; local r = (i % 2 == 0) and 9.6 or 8.4; return { cos(a) * r, sin(a) * r, z } end
  for i = 0, n - 1 do Shape.quad(t, at(i, 9), at(i + 1, 9), at(i + 1, 170), at(i, 170), c, { shine = 0.4 }) end
  Shape.tube(t, 18, { { 0, 0, 7, 11.5 }, { 0, 0, 10, 10.5 } }, c, { shine = 0.4 })
end
MODELS.lamp = function(t)
  local iron = { 0.22, 0.24, 0.28 }
  Shape.tube(t, 9, { { 0, 0, -2, 4.4 }, { 0, 0, 4, 3.2 }, { 0, 0, 7, 1.7 }, { 0, 0, 58, 1.4 } }, iron, { shine = 0.5 })
  Shape.tube(t, 9, { { 0, 0, 58, 2 }, { 0, 0, 60, 5.4 }, { 0, 0, 72, 6.4 }, { 0, 0, 74, 5 } }, { 1, 0.88, 0.60, 1 })
  Shape.tube(t, 9, { { 0, 0, 73, 8 }, { 0, 0, 79, 1.2 } }, iron, { shine = 0.5 })
end
MODELS.fence = function(t)
  local c = { 0.86, 0.80, 0.70 }
  for i = 0, 3 do Shape.box(t, -30 + i * 20 - 2, -2, -3, -30 + i * 20 + 2, 2, 19, c) end
  Shape.box(t, -31, -1, 12, 31, 1, 15, c); Shape.box(t, -31, -1, 5, 31, 1, 8, c)
end
-- A small house: its roof takes the scene's tint.
MODELS.house = function(t)
  local wall, trim, w, d, h = { 0.98, 0.94, 0.86 }, { 0.52, 0.40, 0.32 }, 44, 26, 40
  Shape.box(t, -w, -d, -4, w, d, h, wall, { shine = 0.42 })
  Shape.box(t, -w - 1, -d - 1, -4, w + 1, d + 1, 5, { 0.60, 0.58, 0.56 })
  local from = #t
  for s = -1, 1, 2 do
    for k = 0, 6 do
      local a, b = k / 7, (k + 1) / 7
      local y0, z0, y1, z1 = s * (d + 7) * (1 - a), h - 4 + 36 * a, s * (d + 7) * (1 - b), h - 4 + 36 * b
      Shape.quad(t, { -w - 6, y0, z0 + 2 }, { w + 6, y0, z0 + 2 }, { w + 6, y1, z1 }, { -w - 6, y1, z1 }, LEAF, { shine = 0.12 })
      Shape.quad(t, { -w - 6, y0, z0 - 1 }, { w + 6, y0, z0 - 1 }, { w + 6, y0, z0 + 2 }, { -w - 6, y0, z0 + 2 }, { 0.7, 0.7, 0.7 })
    end
  end
  for j = from + 1, #t do local c = t[j]; if c[6] < 0 then c[4], c[5], c[6] = -c[4], -c[5], -c[6] end; c[13], c[14] = -1, -1 end
  for s = -1, 1, 2 do Shape.tri(t, { s * w, -d, h }, { s * w, d, h }, { s * w, 0, h + 28 }, wall) end
  for _, x in ipairs({ -26, 26 }) do
    Shape.box(t, x - 10, -d - 1.4, 13, x + 10, -d, 31, trim)
    Shape.box(t, x - 8, -d - 2, 15, x - 0.7, -d - 1, 29, { 0.62, 0.82, 0.95, 0.12 }, { shine = 0.9 })
    Shape.box(t, x + 0.7, -d - 2, 15, x + 8, -d - 1, 29, { 0.62, 0.82, 0.95, 0.12 }, { shine = 0.9 })
  end
  Shape.box(t, -8, -d - 1.5, -2, 8, -d, 26, trim); Shape.box(t, 4, -d - 2.4, 11, 5.6, -d - 1.4, 13, { 0.9, 0.75, 0.3 }, { shine = 0.8 })
end
-- Room things.  Each stands against a wall behind it.
MODELS.window = function(t)
  local frame, pane = { 0.55, 0.38, 0.26 }, { 0.72, 0.90, 1.0, 1 }
  Shape.box(t, -31, -3, 0, 31, 0, 56, frame, { shine = 0.3 })
  for i = 0, 1 do for j = 0, 1 do Shape.box(t, -28 + i * 29, -4, 3 + j * 26, -1 + i * 29, -3, 27 + j * 26, pane) end end
  Shape.box(t, -35, -8, -4, 35, 0, 0, frame, { shine = 0.3 })
  for s = -1, 1, 2 do
    local from = #t
    for k = 0, 5 do
      local a, b = s * (30 + k * 3), s * (33 + k * 3)
      local da, db = (k % 2) * 3, ((k + 1) % 2) * 3
      Shape.quad(t, { a, -4 - da, -8 }, { b, -4 - db, -8 }, { b, -4 - db, 61 }, { a, -4 - da, 61 }, LEAF)
    end
    for j = from + 1, #t do local c = t[j]; if c[5] > 0 then c[4], c[5], c[6] = -c[4], -c[5], -c[6] end; c[13], c[14] = -1, -1 end
  end
end
MODELS.shelf = function(t)
  local w = { 0.50, 0.34, 0.22 }
  Shape.box(t, -32, -13, 0, -29, 0, 78, w, { shine = 0.25 }); Shape.box(t, 29, -13, 0, 32, 0, 78, w, { shine = 0.25 })
  Shape.box(t, -30, -2, 0, 30, 0, 78, { 0.34, 0.23, 0.15 })
  for j = 0, 4 do
    Shape.box(t, -32, -13, j * 19, 32, 0, j * 19 + 2.4, w, { shine = 0.25 })
    local x = -28
    local i = 0
    while j < 4 and x < 25 do
      i = i + 1
      local bw, bh = 2.4 + chance(i, j) * 2.6, 10 + chance(i, j + 9) * 5
      local h = chance(i, j + 20)
      if h > 0.12 then
        Shape.box(t, x, -11, j * 19 + 2.4, x + bw, -3, j * 19 + 2.4 + bh, { 0.35 + 0.45 * chance(i, j + 31), 0.30 + 0.35 * chance(i, j + 32), 0.30 + 0.4 * chance(i, j + 33) }, { shine = 0.15 })
      end
      x = x + bw + 0.4
    end
  end
end
MODELS.pot = function(t)
  Shape.tube(t, 12, { { 0, 0, 0, 6 }, { 0, 0, 12, 8.4 }, { 0, 0, 13, 9 }, { 0, 0, 15, 9 }, { 0, 0, 15, 7.6 } }, { 0.72, 0.42, 0.28 }, { shine = 0.3 })
  for i = 1, 14 do
    local a, s, long = i * 2.4, 0.7 + chance(i, 2) * 0.45, 16 + chance(i, 1) * 9
    local ca, sa, from = cos(a), sin(a), #t
    Shape.strip(t, 6, -sa, ca, function(v) return ca * long * v * 0.8, sa * long * v * 0.8, 14 + 27 * sin(v * 2.1) * (0.6 + 0.4 * chance(i, 5)), 3.3 * sin(min(1, v + 0.12) * pi) + 0.2 end, { s, s, s }, { shine = 0.25 })
    for j = from + 1, #t do local c = t[j]; if c[6] < 0 then c[4], c[5], c[6] = -c[4], -c[5], -c[6] end; c[13], c[14] = -1, -1 end
  end
end
-- A stand of seats, two rows of people-shaped colors on it.
MODELS.stand = function(t)
  for r = 0, 2 do
    Shape.box(t, -70, r * 13, 0, 70, r * 13 + 13, 9 + r * 11, { 0.30 + r * 0.03, 0.32 + r * 0.03, 0.38 + r * 0.03 }, { shine = 0.25 })
    for i = 0, 11 do
      if chance(i, r + 3) > 0.16 then
        local x, z = -64 + i * 11.6 + chance(i, r) * 3, 9 + r * 11
        local c = { 0.35 + 0.55 * chance(i, r + 4), 0.32 + 0.5 * chance(i, r + 5), 0.35 + 0.55 * chance(i, r + 6) }
        Shape.stone(t, x, r * 13 + 6, z + 4, 4, 3, 6, 1, c); Shape.stone(t, x, r * 13 + 5.5, z + 12, 2.7, 2.7, 3, 1, { 0.88, 0.68, 0.54 })
        Shape.stone(t, x, r * 13 + 6.6, z + 13.4, 2.9, 2.6, 2.5, 1, { 0.15 + 0.5 * chance(i, r + 8), 0.12 + 0.25 * chance(i, r + 8), 0.12 })
      end
    end
  end
end
MODELS.beam = function(t)     -- a floodlight on its mast
  Shape.tube(t, 8, { { 0, 0, 0, 3 }, { 0, 0, 108, 2 } }, { 0.30, 0.32, 0.37 }, { shine = 0.5 })
  Shape.box(t, -20, -3, 100, 20, 1, 122, { 0.24, 0.26, 0.30 }, { shine = 0.5 })
  for i = 0, 3 do for j = 0, 1 do Shape.box(t, -18 + i * 9.4, -4.4, 102 + j * 10, -10.4 + i * 9.4, -3, 110 + j * 10, { 1, 0.97, 0.88, 1 }) end end
end
MODELS.banner = function(t)
  Shape.box(t, -13, -3, 74, 13, -1, 77, { 0.72, 0.60, 0.32 }, { shine = 0.7 })
  local from = #t
  for i = 0, 7 do
    local a, b = i / 8, (i + 1) / 8
    local function at(x, v) return { x, -3 - sin(v * 5 + x * 0.12) * 1.2, 75 - v * 48 } end
    for s = 0, 3 do Shape.quad(t, at(-11 + s * 5.5, b), at(-5.5 + s * 5.5, b), at(-5.5 + s * 5.5, a), at(-11 + s * 5.5, a), LEAF) end
  end
  Shape.tri(t, { -11, -2.5, 27 }, { 0, -2.5, 16 }, { 0, -2.5, 27 }, LEAF); Shape.tri(t, { 0, -2.5, 27 }, { 0, -2.5, 16 }, { 11, -2.5, 27 }, LEAF)
  for j = from + 1, #t do local c = t[j]; if c[5] > 0 then c[4], c[5], c[6] = -c[4], -c[5], -c[6] end; c[13], c[14] = -1, -1 end
  Shape.tube(t, 4, { { 0, -5, 46, 0.4 }, { 0, -5, 52, 6 }, { 0, -5, 58, 0.4 } }, { 0.92, 0.80, 0.42 }, { shine = 0.8 })
end
MODELS.torch = function(t)
  local iron = { 0.25, 0.22, 0.22 }
  Shape.tube(t, 9, { { 0, 0, 0, 7 }, { 0, 0, 3, 5 }, { 0, 0, 5, 1.8 }, { 0, 0, 34, 1.8 }, { 0, 0, 38, 7 }, { 0, 0, 43, 8.4 } }, iron, { shine = 0.4 })
  for i = 1, 5 do
    local x, y = cos(i * 1.3) * 3.2, sin(i * 1.3) * 2.4
    Shape.tube(t, 6, { { x, y, 41, 2.8 }, { x * 0.9, y, 47, 3.4 }, { x * 0.4 + 0.6, y, 54, 1.7 }, { x * 0.2, y, 62 + i, 0.1 } }, { 1, 0.62, 0.20, 1 })
  end
end
MODELS.machine = function(t)
  local steel, dark = { 0.62, 0.66, 0.72 }, { 0.26, 0.29, 0.34 }
  Shape.box(t, -28, -18, 0, 28, 0, 66, steel, { shine = 0.6 }); Shape.box(t, -30, -20, 0, 30, 0, 5, dark, { shine = 0.4 })
  Shape.box(t, -23, -19.4, 38, 9, -18, 60, { 0.10, 0.22, 0.26, 0.2 }, { shine = 0.9 })
  for i = 0, 5 do Shape.box(t, -21 + i * 5, -20, 40, -18 + i * 5, -19.2, 43 + chance(i, 2) * 14, { 0.30, 0.95, 0.85, 1 }) end
  for i = 0, 2 do for j = 0, 3 do
    local c = ({ { 1, 0.35, 0.30, 1 }, { 0.4, 1, 0.5, 1 }, { 1, 0.82, 0.3, 1 }, { 0.45, 0.65, 1, 1 } })[(i * 3 + j * 2) % 4 + 1]
    Shape.box(t, 13 + i * 4.6, -19.4, 40 + j * 5, 16 + i * 4.6, -18, 43 + j * 5, c)
  end end
  for i = 0, 4 do Shape.box(t, -22, -19, 12 + i * 4, 22, -18, 14 + i * 4, dark) end
  Shape.tube(t, 9, { { -18, -9, 66, 4 }, { -18, -9, 170, 4 } }, { 0.70, 0.52, 0.34 }, { shine = 0.7 })
  Shape.tube(t, 9, { { 16, -9, 66, 3 }, { 16, -9, 170, 3 } }, { 0.50, 0.60, 0.66 }, { shine = 0.7 })
end
MODELS.tank = function(t)
  local steel = { 0.58, 0.62, 0.68 }
  Shape.tube(t, 18, { { 0, 0, 0, 17 }, { 0, 0, 8, 17 }, { 0, 0, 8, 14.5 } }, steel, { shine = 0.7 })
  Shape.tube(t, 18, { { 0, 0, 8, 14 }, { 0, 0, 58, 14 } }, { 0.35, 0.95, 0.80, 0.55 }, { shine = 0.95 })
  Shape.tube(t, 18, { { 0, 0, 58, 17 }, { 0, 0, 66, 17 }, { 0, 0, 72, 9 }, { 0, 0, 160, 5 } }, steel, { shine = 0.7 })
end
MODELS.strip = function(t) Shape.box(t, -60, -3, 0, 60, 0, 4, { 0.85, 0.95, 1, 1 }) end
MODELS.cactus = function(t)
  local c = { 0.34, 0.52, 0.27 }
  local function limb(r) Shape.tube(t, 10, r, c, { shine = 0.1 }) end
  limb({ { 0, 0, -3, 6 }, { 0, 0, 20, 6.8 }, { 0, 0, 44, 6 }, { 0, 0, 50, 3.6 }, { 0, 0, 52, 0.4 } })
  limb({ { 5, 0, 20, 3 }, { 15, 0, 23, 3.6 }, { 17, 0, 38, 3.6 }, { 17, 0, 42, 0.4 } })
  limb({ { -5, 0, 26, 3 }, { -13, 0, 29, 3.2 }, { -15, 0, 41, 3 }, { -15, 0, 45, 0.4 } })
end
MODELS.arch = function(t)
  local c = STONE
  for i = 0, 10 do
    local a = i / 10 * pi
    Shape.stone(t, cos(a) * 58, 0, sin(a) * 58, 19 - 5 * sin(a), 20, 19 - 4 * sin(a), i + 2, c)
  end
end
MODELS.bone = function(t)
  for i = -2, 2 do
    local h = 20 - abs(i) * 3
    local r = {}
    for k = 0, 7 do local v = k / 7; r[k + 1] = { i * 8 + v * 3, -11 * cos(v * 2), -2 + h * v, 1.5 * (1 - v * 0.7) } end
    Shape.tube(t, 6, r, { 0.90, 0.87, 0.78 }, { shine = 0.2 })
  end
end

-- ------- the lie of the land

local function smooth(a, b, x) x = max(0, min(1, (x - a) / (b - a))); return x * x * (3 - 2 * x) end

-- A slow roll that is flat where the fight is.
local function roll(x, y, s) return sin(x * 0.0091 + s) * cos(y * 0.0083 + s * 1.7) + 0.5 * sin(x * 0.021 + y * 0.013 + s * 2.3) end

-- How far it is from land where the fight is on the water: the pads, and the
-- ground before and behind them that the outer two of three monsters stand on.
local function stretch(y) local mid = Stage.PADS[1][2]; return mid + (y - mid) * (y < mid and 0.62 or 0.82) end
local function shore(x, y) return Stage.padAt(x, stretch(y)) end

local function open_(x, y) return smooth(1.05, 2.4, Stage.padAt(x, y)) end

-- The ground without the pads' rise is the grass's to stand on.
local function field(s, q, high)
  s.rise = 3.2
  local function lie(x, y)
    local k = open_(x, y)
    return k * (roll(x, y, q) * 5 + smooth(230, 520, y) * high * (1 + 0.6 * roll(x * 0.8, y, q + 4))
      + smooth(300, 520, abs(x)) * high * 0.8)
  end
  s.lie = lie
  s.height = function(x, y) return lie(x, y) + 3.2 * (1 - smooth(0.94, 1.06, Stage.padAt(x, y))) end
end

-- ------- light

local LIGHTS = {
  day = { sun = { dir = { -0.50, -0.46, 0.76 }, is = { 1.42, 1.28, 1.02 } }, high = { 0.42, 0.52, 0.68 }, low = { 0.22, 0.22, 0.17 },
    top = { 0.30, 0.56, 0.90 }, bottom = { 0.80, 0.91, 0.98 }, fog = { 0.72, 0.85, 0.94, 0.0011 }, cloud = { 1, 1, 1 } },
  dusk = { sun = { dir = { -0.80, 0.10, 0.44 }, is = { 1.75, 0.98, 0.50 } }, high = { 0.36, 0.34, 0.52 }, low = { 0.24, 0.17, 0.15 },
    top = { 0.33, 0.38, 0.66 }, bottom = { 1.0, 0.74, 0.52 }, fog = { 0.95, 0.70, 0.55, 0.0013 }, cloud = { 1.0, 0.80, 0.70 }, disc = { 1.3, 0.75, 0.35 }, discAt = { 92, 50, 10, 1 } },
  night = { sun = { dir = { -0.40, -0.35, 0.80 }, is = { 0.36, 0.46, 0.72 } }, high = { 0.10, 0.14, 0.27 }, low = { 0.05, 0.06, 0.10 },
    top = { 0.05, 0.08, 0.20 }, bottom = { 0.17, 0.25, 0.42 }, fog = { 0.15, 0.22, 0.38, 0.0016 }, cloud = { 0.20, 0.26, 0.40 }, disc = { 0.85, 0.90, 1.0 }, discAt = { 352, 24, 9, 0 }, stars = 1 },
}

local function outside(s, spec, hills)
  local l = LIGHTS[spec.light] or LIGHTS.day
  s.sun, s.high, s.low, s.fog = l.sun, l.high, l.low, { l.fog[1], l.fog[2], l.fog[3], l.fog[4] }
  s.sky = { top = l.top, low = l.bottom, disc = l.disc, discAt = l.discAt, stars = l.stars, hills = hills or { 74, 26, 0.12, 3 },
    hill = spec.light == "night" and { 0.10, 0.17, 0.24 } or (spec.light == "dusk" and { 0.42, 0.38, 0.42 } or { 0.34, 0.54, 0.46 }) }
  s.live = { wind = 1.5, clouds = spec.light == "night" and 0.4 or 1, shadows = spec.light == "night" and 0 or 0.16, cloud = l.cloud,
    glint = spec.light == "night" and { 0.5, 0.6, 0.8 } or { 1, 0.97, 0.88 } }
  if spec.light == "night" then
    s.live.motes = { n = 26, is = { 0.75, 1.0, 0.35 }, size = 3.6, sway = 16, drift = 2, fall = -1 }
    s.grade = { light = 1.08, rich = 1.05, corners = 0.5 }
  else
    s.live.motes = { n = 22, is = { 0.55, 0.52, 0.36 }, size = 1.9, sway = 12, drift = 7, fall = -3 }
  end
  return l
end

local function inside(s, sun, high, low, back)
  s.inside = true
  s.sun, s.high, s.low = sun, high, low
  s.fog = { back[1], back[2], back[3], 0.0004 }
  s.sky = { top = back, low = back }
  s.live = {}
end

-- ------- setting things out

local function rnd(seed)
  local n = floor(seed) % 233280
  return function(a, b)
    n = (n * 9301 + 49297) % 233280
    local v = n / 233280
    return a and a + (b - a) * v or v
  end
end

-- `count` of the named things, somewhere in the box, none on a pad and none
-- closer together than `gap`.
local function strew(s, r, names, count, x0, x1, y0, y1, a, b, gap, more)
  local placed = {}
  for _ = 1, count * 5 do
    if #placed >= count then break end
    local x, y = r(x0, x1), r(y0, y1)
    local ok = Stage.padAt(x, y) > (more and more.clear or 1.16) and not (s.inside and s.height(x, y) > 14)
    for _, p in ipairs(placed) do if (p[1] - x) ^ 2 + (p[2] - y) ^ 2 < (gap or 0) ^ 2 then ok = false; break end end
    if ok then
      local k = r(a, b)
      local p = { x, y, name = names[floor(r() * #names) + 1], yaw = r(0, 6.283), size = { k, k, k * r(0.9, 1.12) } }
      if more then for key, v in pairs(more) do if key ~= "clear" and key ~= "sink" then p[key] = v end end
        if more.sink then p[3] = s.height(x, y) - more.sink * k end
        if more.any then p.tint = more.any[floor(r() * #more.any) + 1]; p.tint2 = p.tint end
      end
      placed[#placed + 1] = p; s.props[#s.props + 1] = p
    end
  end
end

-- Along the far edge, left to right, close enough to be a wall of it.
local function row(s, r, names, y, step, a, b, more)
  local half = 330 * (1 + y * 0.00114) + 50
  local x = -half + r(0, step)
  while x < half do
    local k = r(a, b)
    local p = { x, y + r(-16, 16), name = names[floor(r() * #names) + 1], yaw = r(0, 6.283), size = { k, k, k * r(0.9, 1.15) } }
    if more then for key, v in pairs(more) do p[key] = v end end
    s.props[#s.props + 1] = p
    x = x + step * r(0.7, 1.3)
  end
end

local function put(s, name, x, y, size, more)
  local p = { x, y, name = name, size = size }
  if more then for k, v in pairs(more) do p[k] = v end end
  s.props[#s.props + 1] = p
  return p
end

local BLOOMS = { { 1, 1, 1 }, { 1, 0.86, 0.30 }, { 1, 0.55, 0.62 }, { 0.72, 0.62, 1.0 } }
local GREEN, GREEN2 = { 0.36, 0.60, 0.22 }, { 0.58, 0.76, 0.28 }
local PINE, PINE2 = { 0.18, 0.42, 0.28 }, { 0.28, 0.52, 0.32 }

local KIND = {}

KIND.meadow = function(s, r, spec)
  outside(s, spec)
  field(s, spec.seed % 7, 24)
  s.ground = { kind = 0, a = { 0.31, 0.50, 0.19 }, b = { 0.44, 0.60, 0.25 }, steep = { 0.50, 0.44, 0.34 }, pad = { 0.47, 0.66, 0.27 }, edge = { 0.66, 0.54, 0.36 }, grain = { 30, 0.7 } }
  s.grass = { tall = 11, wide = 1.15, pads = 0.24, root = { 0.22, 0.40, 0.13 }, tip = { 0.52, 0.72, 0.26 }, tip2 = { 0.70, 0.80, 0.34 } }
  s.tint, s.tint2 = GREEN, GREEN2
  row(s, r, { "tree", "tree2" }, 470, 62, 0.95, 1.25)
  row(s, r, { "tree", "tree2", "bush" }, 390, 105, 0.75, 1.05)
  strew(s, r, { "bush" }, 14, -460, 460, 235, 380, 0.8, 1.4, 34)
  strew(s, r, { "flower" }, 34, -400, 400, -240, 330, 0.8, 1.2, 30, { any = BLOOMS })
  strew(s, r, { "rock", "rock2" }, 5, -420, 420, 190, 330, 0.35, 0.7, 70)
  strew(s, r, { "pebbles" }, 12, -340, 340, -220, 240, 0.6, 1.1, 40)
end

KIND.tallgrass = function(s, r, spec)
  KIND.meadow(s, r, spec)
  s.grass.tall, s.grass.wide, s.grass.pads = 21, 1.5, 0.16
  s.grass.root, s.grass.tip, s.grass.tip2 = { 0.18, 0.36, 0.12 }, { 0.40, 0.66, 0.24 }, { 0.62, 0.78, 0.32 }
end

KIND.forest = function(s, r, spec)
  local l = outside(s, spec, { 74, 34, 0.25, 4 })
  field(s, spec.seed % 7, 18)
  if spec.light == "day" then
    s.sun = { dir = { -0.55, -0.12, 0.83 }, is = { 1.55, 1.40, 0.92 } }; s.high, s.low = { 0.24, 0.36, 0.30 }, { 0.11, 0.14, 0.09 }
    s.fog = { 0.44, 0.62, 0.50, 0.0022 }; s.sky.low, s.sky.top, s.sky.hill = { 0.62, 0.80, 0.62 }, { 0.40, 0.62, 0.52 }, { 0.20, 0.38, 0.28 }
    s.live.beams = { 0.60, 0.62, 0.34, 0.34 }
  end
  s.mist = 0.22
  s.ground = { kind = 0, a = { 0.24, 0.36, 0.15 }, b = { 0.36, 0.33, 0.20 }, steep = { 0.36, 0.30, 0.22 }, pad = { 0.36, 0.50, 0.21 }, edge = { 0.46, 0.36, 0.24 }, grain = { 30, 0.9 } }
  s.grass = { tall = 9, wide = 1.2, pads = 0.3, sparse = -0.35, root = { 0.14, 0.27, 0.10 }, tip = { 0.36, 0.56, 0.20 }, tip2 = { 0.48, 0.62, 0.24 } }
  s.tint, s.tint2 = { 0.24, 0.48, 0.20 }, { 0.44, 0.64, 0.24 }
  row(s, r, { "tree", "tree2", "pine" }, 540, 46, 1.2, 1.6); row(s, r, { "tree", "tree2" }, 440, 60, 1.1, 1.5); row(s, r, { "tree", "tree2" }, 335, 120, 1.0, 1.35)
  strew(s, r, { "tree", "tree2" }, 4, -470, -330, 215, 330, 1.15, 1.45, 70); strew(s, r, { "tree", "tree2" }, 4, 330, 470, 215, 330, 1.15, 1.45, 70)
  strew(s, r, { "fern" }, 34, -420, 420, -230, 380, 0.8, 1.4, 26); strew(s, r, { "bush" }, 12, -430, 430, 225, 380, 0.8, 1.3, 36)
  strew(s, r, { "mushroom" }, 9, -330, 330, -200, 300, 0.7, 1.1, 60)
  put(s, "log", 20, 262, 1.1, { yaw = 0.25 })
  s.live.shadows, s.live.wind = 0.22, 1.1
  s.live.motes = { n = 34, is = { 0.62, 0.66, 0.30 }, size = 2.3, sway = 14, drift = 4, fall = 3 }
  if spec.light == "night" then s.live.motes = { n = 50, is = { 0.75, 1.0, 0.35 }, size = 3.8, sway = 18, drift = 2, fall = -1 } end
  return l
end

local function cavern(s, seed, near)
  s.height = function(x, y)
    local k, b = open_(x, y), roll(x, y, seed)
    local r = 3.0 * (1 - smooth(0.94, 1.06, Stage.padAt(x, y)))
    local wall = smooth(near + 14 * sin(x * 0.02 + seed) + 24 * sin(x * 0.007), near + 105, y) * (170 + 30 * sin(x * 0.03))
    return r + k * b * 6 + wall + smooth(370, 470, abs(x) - y * 0.2) * 120
  end
end

KIND.cave = function(s, r, spec)
  inside(s, { dir = { -0.30, 0.10, 0.94 }, is = { 0.92, 0.88, 0.84 } }, { 0.20, 0.24, 0.36 }, { 0.14, 0.10, 0.10 }, { 0.10, 0.11, 0.17 })
  cavern(s, spec.seed % 7, 300)
  s.mist = 0.10
  s.ground = { kind = 2, a = { 0.44, 0.38, 0.35 }, b = { 0.54, 0.46, 0.39 }, steep = { 0.44, 0.37, 0.35 }, pad = { 0.62, 0.53, 0.43 }, edge = { 0.37, 0.31, 0.29 }, grain = { 30, 1 } }
  strew(s, r, { "spire" }, 9, -420, 420, 236, 330, 0.7, 1.35, 60); strew(s, r, { "rock", "rock2" }, 15, -420, 420, 190, 320, 0.4, 1.0, 36)
  strew(s, r, { "pebbles", "rock" }, 22, -340, 340, -230, 230, 0.25, 0.5, 34)
  put(s, "crystal", -148, 268, 1.25); put(s, "crystal2", 172, 262, 1.15, { yaw = 1 }); put(s, "crystal", 330, 205, 0.8, { yaw = 2 }); put(s, "crystal2", -335, 215, 0.75, { yaw = 2.4 })
  s.lamps = { { -148, 240, 26, 88, 0.20, 0.95, 1.8 }, { 172, 234, 24, 84, 1.15, 0.42, 1.8 }, { 330, 180, 20, 50, 0.2, 0.7, 1.3 }, { -335, 190, 20, 50, 0.8, 0.3, 1.3 } }
  s.grade = { light = 1.22, glow = 0.8, rich = 1.1, corners = 0.5 }
  s.live = { beams = { 0.50, 0.55, 0.62, 0.20 }, beat = 1.3, motes = { n = 40, is = { 0.40, 0.42, 0.48 }, size = 1.8, sway = 10, drift = 3, fall = 4 } }
  s.wash = { 1.0, 0.84, 0.74 }
end

KIND.icecave = function(s, r, spec)
  KIND.cave(s, r, spec)
  s.sun.is, s.high, s.low = { 0.52, 0.66, 0.80 }, { 0.17, 0.27, 0.42 }, { 0.09, 0.13, 0.20 }
  s.fog = { 0.22, 0.34, 0.50, 0.0008 }; s.snow = 0.85
  s.ground = { kind = 2, a = { 0.60, 0.76, 0.88 }, b = { 0.76, 0.87, 0.95 }, steep = { 0.46, 0.62, 0.78 }, pad = { 0.86, 0.93, 0.98 }, edge = { 0.50, 0.68, 0.84 }, grain = { 30, 0.7 } }
  for _, p in ipairs(s.props) do if p.name:find("crystal") then p.name = "ice" end end
  s.lamps = { { -148, 240, 26, 80, 0.10, 0.50, 0.95 }, { 172, 234, 24, 76, 0.18, 0.42, 1.0 } }
  s.live.motes = { n = 60, is = { 0.8, 0.9, 1.0 }, hides = 0.6, size = 1.7, sway = 12, drift = 5, fall = 12, shape = "flake" }
  s.wash = { 0.95, 1.12, 1.3 }
end

KIND.beach = function(s, r, spec)
  outside(s, spec, { 74, 10, 0.05, 2 })
  local q = spec.seed % 7
  s.height = function(x, y)
    local p = Stage.padAt(x, y)
    local land = 9 - smooth(236 + 22 * sin(x * 0.011 + q), 345 + 22 * sin(x * 0.011 + q), y) * 46
    return land + 2.6 * (1 - smooth(0.94, 1.06, p)) + open_(x, y) * roll(x, y, q) * 2.6 + smooth(330, 480, abs(x)) * smooth(330, 150, y) * 26
  end
  s.water = { level = 0, deep = { 0.05, 0.36, 0.56 }, shoal = { 0.36, 0.80, 0.80 } }
  s.ground = { kind = 1, a = { 0.87, 0.77, 0.56 }, b = { 0.93, 0.85, 0.65 }, steep = { 0.70, 0.58, 0.42 }, pad = { 0.95, 0.88, 0.70 }, edge = { 0.76, 0.64, 0.45 }, grain = { 17, 0.9 } }
  s.tint, s.tint2 = { 0.34, 0.60, 0.24 }, { 0.54, 0.72, 0.28 }
  put(s, "palm", -372, 232, 1.35, { yaw = 0.2 }); put(s, "palm", -322, 262, 1.1, { yaw = 0.9 }); put(s, "palm", 376, 236, 1.3, { yaw = 2.7 }); put(s, "palm", 335, 200, 0.95, { yaw = 3.6 })
  strew(s, r, { "bush", "fern" }, 7, -430, -300, 150, 250, 0.7, 1.1, 22); strew(s, r, { "bush", "fern" }, 7, 300, 430, 150, 250, 0.7, 1.1, 22)
  strew(s, r, { "rock", "rock2" }, 7, -330, 330, 250, 360, 0.5, 1.1, 60); strew(s, r, { "pebbles" }, 18, -340, 340, -240, 220, 0.5, 1.0, 40, { wash = { 1.35, 1.25, 1.1 } })
  s.live.wind = 1.7
  s.wash = { 1.15, 1.05, 0.92 }
end

KIND.sea = function(s, r, spec)
  outside(s, spec, { 74, 8, 0.05, 2 })
  local q = spec.seed % 7
  s.height = function(x, y)
    local best = 1e9
    for i, p in ipairs(Stage.PADS) do
      -- An islet under each side, reaching out to where its trainer stands.
      local dx = x - p[1]
      if i == 1 and dx < 0 or i == 2 and dx > 0 then dx = max(0, abs(dx) - 90) end
      best = min(best, sqrt((dx / p[3]) ^ 2 + ((stretch(y) - p[2]) / p[4]) ^ 2))
    end
    return 7 - smooth(0.90, 1.42, best + 0.05 * sin(x * 0.05 + q) + 0.04 * sin(y * 0.06)) * 44
  end
  s.water = { level = 0, deep = { 0.04, 0.36, 0.58 }, shoal = { 0.30, 0.78, 0.80 } }
  s.ground = { kind = 1, a = { 0.84, 0.76, 0.58 }, b = { 0.90, 0.83, 0.66 }, steep = { 0.62, 0.55, 0.44 }, pad = { 0.92, 0.86, 0.69 }, edge = { 0.76, 0.67, 0.49 }, grain = { 17, 0.8 } }
  s.tint, s.tint2 = { 0.34, 0.60, 0.24 }, { 0.54, 0.72, 0.28 }
  for i = 1, 11 do put(s, i % 2 == 0 and "rock" or "rock2", -480 + i * 80 + r(-34, 34), r(290, 470), r(0.6, 1.5), { yaw = r(0, 6) })[3] = -6 end
  strew(s, r, { "rock", "rock2" }, 6, -330, 330, -230, -150, 0.35, 0.7, 60, { clear = 1.3 })
end

KIND.pond = function(s, r, spec)
  KIND.meadow(s, r, spec)
  local q = spec.seed % 7
  local land = s.height
  s.lie = nil; s.rise = 0
  s.height = function(x, y)
    local p = shore(x, y)
    local wet = smooth(1.06, 1.42, p + 0.05 * sin(x * 0.04 + q)) * smooth(330, 255, y + 14 * sin(x * 0.02)) * smooth(395, 330, abs(x))
    return land(x, y) * (1 - wet) + 4 * (1 - wet) - wet * 24
  end
  s.water = { level = 0, deep = { 0.07, 0.34, 0.42 }, shoal = { 0.34, 0.66, 0.56 } }
  s.grass.floor, s.grass.pads = 1.5, 0
  local keep = {}
  for _, p in ipairs(s.props) do if s.height(p[1], p[2]) > 2 then keep[#keep + 1] = p end end
  s.props = keep
  for _ = 1, 90 do
    local x, y = r(-360, 360), r(-200, 300)
    local h = s.height(x, y)
    if h < 0.5 and h > -7 and Stage.padAt(x, y) > 1.12 then put(s, "reed", x, y, r(0.6, 1.0), { yaw = r(0, 6) }) end
  end
end

KIND.underwater = function(s, r, spec)
  inside(s, { dir = { -0.25, 0.05, 0.96 }, is = { 0.80, 1.05, 1.08 } }, { 0.22, 0.38, 0.48 }, { 0.10, 0.15, 0.18 }, { 0.05, 0.30, 0.44 })
  s.fog[4], s.fogFrom = 0.0030, 130
  field(s, spec.seed % 7, 60)
  s.ground = { kind = 1, a = { 0.70, 0.70, 0.56 }, b = { 0.80, 0.78, 0.62 }, steep = { 0.36, 0.42, 0.44 }, pad = { 0.86, 0.84, 0.68 }, edge = { 0.56, 0.60, 0.52 }, grain = { 20, 1 } }
  s.tint, s.tint2 = { 0.36, 0.66, 0.34 }, { 0.62, 0.74, 0.32 }
  strew(s, r, { "kelp" }, 26, -480, 480, 225, 430, 0.8, 1.5, 32)
  strew(s, r, { "coral" }, 22, -400, 400, 170, 330, 0.7, 1.4, 32, { any = { { 1, 0.42, 0.44 }, { 1, 0.66, 0.34 }, { 0.92, 0.46, 0.82 }, { 0.98, 0.84, 0.46 } } })
  strew(s, r, { "coral", "pebbles", "rock" }, 18, -340, 340, -230, 190, 0.35, 0.6, 40, { any = { { 1, 0.45, 0.45 }, { 0.92, 0.5, 0.82 }, { 1, 0.75, 0.4 } } })
  strew(s, r, { "rock2", "rock", "crag" }, 9, -460, 460, 250, 420, 0.6, 1.1, 60)
  s.grade = { light = 1.15, rich = 1.15, corners = 0.5, shade = { 0.05, 0.12, 0.20 } }
  s.live = { wind = 2.4, caustics = 0.7, glint = { 0.55, 0.95, 0.95 }, beams = { 0.30, 0.66, 0.70, 0.26 }, motes = { n = 40, is = { 0.55, 0.80, 0.85 }, size = 3.4, sway = 8, drift = 2, fall = -26, shape = "bubble" } }
end

KIND.mountain = function(s, r, spec)
  outside(s, spec, { 74, 46, 0.5, 4 })
  if spec.light == "day" then s.sky.hill = { 0.42, 0.46, 0.56 } end
  field(s, spec.seed % 7, 40)
  s.ground = { kind = 2, a = { 0.60, 0.51, 0.40 }, b = { 0.68, 0.60, 0.48 }, steep = { 0.55, 0.47, 0.39 }, pad = { 0.75, 0.66, 0.51 }, edge = { 0.50, 0.42, 0.33 }, grain = { 30, 1 } }
  s.grass = { tall = 8, wide = 1.1, pads = 0.0, sparse = 0.55, root = { 0.34, 0.36, 0.17 }, tip = { 0.64, 0.64, 0.30 }, tip2 = { 0.76, 0.70, 0.38 } }
  s.tint, s.tint2 = PINE, PINE2
  row(s, r, { "crag" }, 450, 120, 0.9, 1.7); strew(s, r, { "crag" }, 5, -500, 500, 300, 380, 0.5, 0.9, 110)
  strew(s, r, { "pine" }, 12, -470, 470, 290, 420, 0.7, 1.1, 34)
  strew(s, r, { "rock", "rock2" }, 20, -430, 430, 195, 340, 0.4, 1.1, 34); strew(s, r, { "pebbles" }, 26, -340, 340, -240, 250, 0.6, 1.2, 28); strew(s, r, { "rock" }, 7, -330, 330, -230, 180, 0.2, 0.4, 50)
  s.wash = { 1.12, 0.98, 0.80 }
end

KIND.desert = function(s, r, spec)
  outside(s, spec, { 74, 40, 0.10, 3 })
  local q = spec.seed % 7
  if spec.light == "day" then
    s.sun = { dir = { -0.62, -0.10, 0.62 }, is = { 1.65, 1.32, 0.90 } }; s.sky.low, s.sky.top, s.sky.hill = { 0.98, 0.88, 0.70 }, { 0.42, 0.64, 0.86 }, { 0.78, 0.50, 0.36 }
    s.fog = { 0.96, 0.82, 0.62, 0.0014 }
  end
  s.height = function(x, y)
    local k = open_(x, y)
    local d = sin(y * 0.024 + sin(x * 0.008 + q) * 1.8)
    return 3 * (1 - smooth(0.94, 1.06, Stage.padAt(x, y))) + k * ((1 - abs(d)) * 15 * smooth(120, 330, y) + roll(x, y, q) * 4 + smooth(240, 520, y) * 30)
  end
  s.ground = { kind = 1, a = { 0.88, 0.66, 0.42 }, b = { 0.95, 0.76, 0.50 }, steep = { 0.76, 0.52, 0.34 }, pad = { 0.97, 0.81, 0.57 }, edge = { 0.76, 0.55, 0.35 }, grain = { 13, 1.1 } }
  put(s, "arch", -205, 372, 1.05, { yaw = 0.2 }); put(s, "crag", 280, 420, 1.2, { wash = nil }); put(s, "crag", 95, 460, 0.9)
  strew(s, r, { "cactus" }, 9, -440, 440, 215, 370, 0.7, 1.15, 60); strew(s, r, { "rock", "rock2" }, 10, -430, 430, 180, 330, 0.3, 0.8, 50); strew(s, r, { "pebbles" }, 16, -340, 340, -240, 220, 0.5, 1.0, 40)
  put(s, "bone", 292, 178, 0.9, { yaw = 0.5 })
  s.live.motes = { n = 46, is = { 0.75, 0.58, 0.36 }, size = 1.7, sway = 5, drift = 60, fall = 5 }
  s.live.wind = 0.6
  s.wash = { 1.42, 0.98, 0.66 }
end

KIND.snow = function(s, r, spec)
  outside(s, spec, { 74, 44, 0.45, 4 })
  if spec.light == "day" then
    s.sun = { dir = { -0.62, -0.30, 0.62 }, is = { 1.10, 1.00, 0.86 } }; s.high = { 0.34, 0.44, 0.64 }; s.low = { 0.24, 0.28, 0.36 }; s.sky.hill = { 0.62, 0.72, 0.84 }; s.fog = { 0.82, 0.89, 0.97, 0.0016 }
    s.sky.low = { 0.88, 0.94, 1.0 }
  end
  field(s, spec.seed % 7, 30)
  s.ground = { kind = 1, a = { 0.84, 0.89, 0.96 }, b = { 0.92, 0.95, 0.99 }, steep = { 0.56, 0.60, 0.68 }, pad = { 0.93, 0.96, 1.0 }, edge = { 0.68, 0.77, 0.88 }, grain = { 46, 0.55 } }
  s.tint, s.tint2, s.snow = PINE, PINE2, 0.95
  row(s, r, { "pine" }, 480, 40, 1.0, 1.5); row(s, r, { "pine" }, 380, 80, 0.8, 1.25); strew(s, r, { "pine" }, 6, -460, 460, 230, 340, 0.8, 1.1, 60)
  strew(s, r, { "rock", "rock2" }, 11, -420, 420, 180, 330, 0.4, 0.9, 44); put(s, "ice", 262, 262, 1.0); put(s, "ice", -290, 250, 0.8, { yaw = 2 })
  strew(s, r, { "pebbles", "rock" }, 9, -330, 330, -230, 180, 0.25, 0.45, 50)
  s.grade = { light = 1.16 }
  s.live.motes = { n = 90, is = { 0.95, 0.97, 1.0 }, hides = 0.9, size = 2.0, sway = 14, drift = 14, fall = 34, shape = "flake" }
  s.live.wind = 0.8
end

KIND.volcano = function(s, r, spec)
  inside(s, { dir = { -0.40, 0.20, 0.88 }, is = { 0.95, 0.66, 0.50 } }, { 0.24, 0.15, 0.17 }, { 0.32, 0.10, 0.04 }, { 0.26, 0.09, 0.06 })
  cavern(s, spec.seed % 7, 330)
  s.ground = { kind = 2, a = { 0.30, 0.25, 0.25 }, b = { 0.38, 0.31, 0.29 }, steep = { 0.36, 0.25, 0.23 }, pad = { 0.47, 0.38, 0.34 }, edge = { 0.26, 0.20, 0.20 }, grain = { 30, 1 }, glow = { 2.6, 0.62, 0.07, 0.26 } }
  strew(s, r, { "spire", "rock2" }, 16, -430, 430, 235, 350, 0.6, 1.3, 50); strew(s, r, { "rock", "pebbles" }, 20, -340, 340, -230, 230, 0.25, 0.5, 34)
  s.lamps = { { 6, 250, 14, 110, 2.6, 0.75, 0.16 }, { -330, 230, 14, 90, 2.4, 0.70, 0.15 }, { 340, 220, 14, 90, 2.4, 0.70, 0.15 }, { 0, -170, 10, 90, 1.9, 0.5, 0.1 } }
  s.grade = { light = 1.35, glow = 0.9, rich = 1.12, corners = 0.45, shade = { 0.20, 0.08, 0.08 } }
  s.live = { beat = 2.6, motes = { n = 60, is = { 1.0, 0.42, 0.10 }, size = 2.4, sway = 10, drift = 6, fall = -34 } }
  s.wash = { 0.66, 0.52, 0.50 }
end

KIND.town = function(s, r, spec)
  outside(s, spec)
  s.height = function(_, y) return smooth(330, 560, y) * 12 end
  s.ground = { kind = 3, a = { 0.70, 0.64, 0.56 }, b = { 0.80, 0.74, 0.65 }, steep = { 0.6, 0.55, 0.5 }, pad = { 0.84, 0.77, 0.66 }, edge = { 0.52, 0.46, 0.42 }, grain = { 15, 1 } }
  s.tint, s.tint2 = GREEN, GREEN2
  local roofs = { { 0.80, 0.34, 0.27 }, { 0.28, 0.46, 0.68 }, { 0.42, 0.56, 0.34 }, { 0.72, 0.50, 0.28 } }
  local first = floor(r() * 4)
  for i = 0, 3 do put(s, "house", -330 + i * 222 + r(-14, 14), 392 + r(-10, 14), 1.0, { tint = roofs[(first + i) % 4 + 1], tint2 = roofs[(first + i) % 4 + 1], yaw = r(-0.10, 0.10) }) end
  row(s, r, { "tree", "tree2" }, 520, 70, 1.1, 1.5); for i = 0, 4 do put(s, "tree", -440 + i * 222, 402, r(0.8, 1.0), { yaw = r(0, 6) }) end
  for i = -3, 3 do if abs(i) ~= 0 then put(s, "fence", i * 104 - (i > 0 and 52 or -52) + (i > 0 and 26 or -26), 296, 1) end end
  put(s, "lamp", -148, 268, 1); put(s, "lamp", 166, 262, 1); put(s, "lamp", 372, 214, 1); put(s, "lamp", -372, 222, 1)
  strew(s, r, { "bush" }, 9, -420, 420, 300, 330, 0.7, 1.0, 40); strew(s, r, { "flower" }, 16, -420, 420, 276, 318, 0.9, 1.3, 24, { any = BLOOMS })
  if spec.light ~= "day" then s.lamps = { { -148, 262, 62, 80, 2.2, 1.5, 0.75 }, { 166, 256, 62, 80, 2.2, 1.5, 0.75 }, { 372, 208, 62, 70, 2, 1.3, 0.6 }, { -372, 216, 62, 70, 2, 1.3, 0.6 } } else s.shone = { 0.5, 0.5, 0.45 } end
end

KIND.graveyard = function(s, r, spec)
  outside(s, { light = "night" }, { 74, 30, 0.5, 3 })
  s.sun = { dir = { 0.45, 0.05, 0.80 }, is = { 0.50, 0.56, 0.84 } }; s.high, s.low = { 0.17, 0.16, 0.32 }, { 0.08, 0.07, 0.13 }
  s.sky.top, s.sky.low, s.sky.hill, s.sky.discAt = { 0.10, 0.07, 0.22 }, { 0.40, 0.30, 0.54 }, { 0.17, 0.13, 0.27 }, { 350, 28, 13, 0 }
  s.fog, s.mist = { 0.40, 0.33, 0.55, 0.0016 }, 0.46
  field(s, spec.seed % 7, 22)
  s.ground = { kind = 0, a = { 0.27, 0.31, 0.27 }, b = { 0.36, 0.34, 0.31 }, steep = { 0.3, 0.28, 0.3 }, pad = { 0.44, 0.45, 0.41 }, edge = { 0.31, 0.28, 0.31 }, grain = { 30, 1 } }
  s.grass = { tall = 9, wide = 1.1, pads = 0.2, sparse = -0.1, root = { 0.18, 0.24, 0.20 }, tip = { 0.42, 0.50, 0.42 }, tip2 = { 0.52, 0.50, 0.54 } }
  for j = 0, 2 do for i = -4, 4 do
    if r() > 0.12 then put(s, "grave", i * 88 + (j % 2) * 40 + r(-9, 9), 246 + j * 58 + r(-6, 6), r(0.95, 1.3), { yaw = r(-0.22, 0.22), lean = r(-0.10, 0.10), lean2 = r(-0.08, 0.08) }) end
  end end
  put(s, "deadtree", -330, 330, 1.25, { yaw = 0.2 }); put(s, "deadtree", 262, 410, 1.4, { yaw = 0.1, size = { -1.4, 1.4, 1.4 } }); put(s, "deadtree", 40, 470, 1.1); put(s, "deadtree", 392, 262, 0.9)
  put(s, "candle", -212, 232, 1.2); put(s, "candle", 216, 228, 1.2); put(s, "candle", 300, 206, 1.1); put(s, "candle", -306, 214, 1.1)
  s.lamps = { { -212, 224, 18, 62, 2.0, 1.05, 0.36 }, { 216, 220, 18, 62, 2.0, 1.05, 0.36 }, { 300, 198, 16, 52, 1.7, 0.9, 0.3 }, { -306, 206, 16, 52, 1.7, 0.9, 0.3 } }
  s.grade = { light = 1.5, glow = 0.8, rich = 1.05, corners = 0.5 }
  s.live.motes = { n = 24, is = { 0.55, 0.55, 1.0 }, size = 4.6, sway = 22, drift = 4, fall = -7 }; s.live.beat = 2.4; s.live.shadows = 0
end

-- A room: its floor, and a wall along the back of it.
local function room(s, wall, y, trim)
  s.height = function() return 0 end
  MODELS["wall" .. wall] = MODELS["wall" .. wall] or function(t)
    Shape.box(t, -560, 0, -2, 560, 8, 170, LEAF, { shine = 0.1 })
    for j = 1, #t do t[j][13], t[j][14] = -1, -1 end
    local n = 14
    for i = 0, n do
      local x = -560 + i * 1120 / n
      if wall == "panel" then Shape.box(t, x - 1.4, -1.5, 0, x + 1.4, 0, 30, { 0.42, 0.27, 0.17 }, { shine = 0.3 })
      elseif wall == "steel" then Shape.box(t, x - 5, -4, 0, x + 5, 0, 170, { 0.40, 0.44, 0.50 }, { shine = 0.6 }) end
    end
    if wall == "panel" then
      Shape.box(t, -560, -1, 0, 560, 0, 29, { 0.56, 0.38, 0.25 }, { shine = 0.25 }); Shape.box(t, -560, -3, 29, 560, 0, 32, { 0.42, 0.27, 0.17 }, { shine = 0.3 })
    end
    Shape.box(t, -560, -3, 0, 560, 0, 6, { 0.34, 0.24, 0.18 }, { shine = 0.3 })
  end
  put(s, "wall" .. wall, 0, y, 1, { tint = trim, tint2 = trim })
end

local function mix(a, b, k) return { a[1] + (b[1] - a[1]) * k, a[2] + (b[2] - a[2]) * k, a[3] + (b[3] - a[3]) * k } end

KIND.house = function(s, r, spec)
  inside(s, { dir = { -0.42, 0.26, 0.74 }, is = { 1.10, 0.94, 0.70 } }, { 0.46, 0.44, 0.44 }, { 0.26, 0.20, 0.16 }, { 0.86, 0.76, 0.62 })
  local c = spec.accent or { 0.74, 0.30, 0.26 }
  room(s, "panel", 318, { 0.93, 0.85, 0.70 })
  s.ground = { kind = 4, a = { 0.62, 0.42, 0.26 }, b = { 0.72, 0.51, 0.32 }, pad = c, edge = { 0.94, 0.84, 0.62 }, grain = { 21, 0.9 } }
  for _, x in ipairs({ -232, 8, 248 }) do put(s, "window", x, 318, { 0.95, 1, 0.95 }, { tint = c, tint2 = mix(c, { 1, 1, 1 }, 0.15) }); s.props[#s.props][3] = 42 end
  put(s, "shelf", -114, 317, 0.95); put(s, "shelf", 130, 317, 0.95); put(s, "shelf", -352, 317, 0.95); put(s, "shelf", 370, 317, 0.95)
  local g = { tint = { 0.30, 0.58, 0.26 }, tint2 = { 0.44, 0.70, 0.32 } }
  put(s, "pot", -390, 268, 1.1, g); put(s, "pot", 392, 262, 1.1, g); put(s, "pot", 8, 288, 0.9, g)
  s.shone = { 1.5, 1.5, 1.4 }
  s.live = { beams = { 0.62, 0.50, 0.32, 0.30 }, motes = { n = 34, is = { 0.55, 0.48, 0.34 }, size = 1.6, sway = 10, drift = 3, fall = 3 } }
end

KIND.gym = function(s, r, spec)
  inside(s, { dir = { -0.30, -0.34, 0.88 }, is = { 1.30, 1.24, 1.14 } }, { 0.34, 0.37, 0.44 }, { 0.18, 0.18, 0.20 }, { 0.18, 0.20, 0.26 })
  local c = spec.accent or { 0.24, 0.46, 0.74 }
  room(s, "steel", 352, mix({ 0.42, 0.45, 0.52 }, c, 0.35))
  s.ground = { kind = 4, a = { 0.72, 0.53, 0.34 }, b = { 0.80, 0.61, 0.40 }, pad = mix(c, { 0.5, 0.5, 0.5 }, 0.12), edge = { 0.97, 0.96, 0.92 }, grain = { 15, 0.6 } }
  for i = -2, 2 do put(s, "stand", i * 172, 300, 1) end
  put(s, "beam", -258, 296, 0.95); put(s, "beam", 258, 296, 0.95); put(s, "beam", -86, 340, 1.0); put(s, "beam", 86, 340, 1.0)
  for i = -2, 2 do put(s, "banner", i * 172, 350, 0.95, { tint = mix(c, { 1, 1, 1 }, i % 2 == 0 and 0 or 0.75), tint2 = c })[3] = 12 end
  s.lamps = { { -200, 140, 120, 150, 0.55, 0.52, 0.45 }, { 200, 130, 120, 150, 0.55, 0.52, 0.45 } }
  s.live = { beams = { 0.55, 0.58, 0.66, 0.16 }, beat = 0.5, motes = { n = 18, is = { 0.5, 0.5, 0.5 }, size = 1.5, sway = 10, drift = 2, fall = 2 } }
end

KIND.hall = function(s, r, spec)
  inside(s, { dir = { -0.38, -0.12, 0.90 }, is = { 1.02, 0.95, 0.88 } }, { 0.30, 0.30, 0.42 }, { 0.17, 0.13, 0.15 }, { 0.12, 0.10, 0.18 })
  local c = spec.accent or { 0.46, 0.28, 0.66 }
  room(s, "plain", 366, mix({ 0.42, 0.38, 0.46 }, c, 0.35))
  s.ground = { kind = 5, a = mix({ 0.36, 0.34, 0.42 }, c, 0.22), b = { 0.74, 0.71, 0.74 }, pad = mix(c, { 0.2, 0.2, 0.25 }, 0.2), edge = { 0.93, 0.78, 0.42 }, grain = { 46, 0.5 } }
  for i = -3, 3 do
    if i ~= 0 then put(s, "column", i * 122, 318, 1) end
    if i == 0 or abs(i) > 1 then put(s, "banner", i * 122 + (i == 0 and 0 or (i > 0 and -61 or 61)), 364, 1.05, { tint = c, tint2 = mix(c, { 1, 1, 1 }, 0.12) })[3] = 2 end
  end
  for i, x in ipairs({ -62, 62, -336, 336 }) do
    local y = i < 3 and 282 or 232
    put(s, "torch", x, y, 1); s.lamps = s.lamps or {}; s.lamps[i] = { x, y - 8, 56, 78, 1.35, 0.68, 0.24 }
  end
  s.grade = { light = 1.22, glow = 0.8, corners = 0.5 }
  s.live = { beat = 2.8, motes = { n = 26, is = { 1.0, 0.55, 0.20 }, size = 2.0, sway = 12, drift = 3, fall = -16 } }
end

KIND.machines = function(s, r, spec)
  inside(s, { dir = { -0.28, -0.24, 0.92 }, is = { 0.96, 1.02, 1.10 } }, { 0.32, 0.37, 0.44 }, { 0.17, 0.18, 0.22 }, { 0.14, 0.19, 0.24 })
  room(s, "steel", 340, { 0.52, 0.58, 0.64 })
  s.ground = { kind = 6, a = { 0.44, 0.48, 0.54 }, b = { 0.54, 0.58, 0.64 }, pad = spec.accent and mix(spec.accent, { 0.6, 0.62, 0.66 }, 0.55) or { 0.56, 0.62, 0.68 }, edge = { 0.95, 0.76, 0.22 }, grain = { 42, 0.9 } }
  for i = -2, 2 do
    if i % 2 == 0 then put(s, "machine", i * 116, 338, 1.05) else put(s, "tank", i * 116, 318, 1.05) end
  end
  put(s, "machine", -352, 336, 1.05); put(s, "machine", 352, 336, 1.05); put(s, "tank", -420, 262, 1); put(s, "tank", 420, 262, 1)
  s.lamps = { { -116, 290, 34, 78, 0.35, 1.9, 1.5 }, { 116, 290, 34, 78, 0.35, 1.9, 1.5 }, { -410, 236, 34, 70, 0.3, 1.5, 1.2 }, { 410, 236, 34, 70, 0.3, 1.5, 1.2 } }
  s.live = { beat = 1.4, beams = { 0.4, 0.6, 0.65, 0.12 }, motes = { n = 14, is = { 0.35, 0.6, 0.6 }, size = 1.6, sway = 10, drift = 2, fall = -5 } }
end

M.KINDS = {}
for k in pairs(KIND) do M.KINDS[#M.KINDS + 1] = k end
table.sort(M.KINDS)

function M.has(kind) return KIND[kind] ~= nil end

function M.build(kind, spec)
  local make = KIND[kind]
  if not make then return nil end
  spec = { seed = tonumber(spec and spec.seed) or 1, light = spec and spec.light or "day", accent = spec and spec.accent }
  if not LIGHTS[spec.light] then spec.light = "day" end
  -- The lights are shared; a place may bend its own copy.
  local s = { kind = kind, props = {} }
  make(s, rnd(spec.seed * 7919 + 17), spec)
  return s
end

return M
