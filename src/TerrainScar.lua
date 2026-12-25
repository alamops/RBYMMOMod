-- What a move does to the ground it is fought on.
--
-- src/MoveMotif.lua has already read a move into a motif (a beam, a quake, a
-- claw), a type and a weight.  This turns those into marks: a beam scorches a
-- line from one monster to the other, a claw leaves three furrows, a quake
-- opens the ground.  The motif is the shape of the marks and the type is what
-- they are made of, so any move, a mod's too, leaves something that fits it,
-- and no move is named here.
--
-- What the ground is matters as well.  Grass burns and goes on burning; snow
-- melts down to the earth; a wooden floor cracks but does not hold a crater;
-- nothing burns under water.
--
-- This half is numbers only.  src/TerrainMarks.lua draws what it answers.  It
-- is for the eye alone: nothing here is told to the referee or to the hub, and
-- no rule of a battle reads it.

local need = ...
local Stage = need("MoveStage")

local M = {}

local sin, cos, pi, max, min, floor, sqrt = math.sin, math.cos, math.pi, math.max, math.min, math.floor, math.sqrt
local atan2 = math.atan2 or math.atan

M.SHAPES = { blot = 0, trail = 1, cracks = 2, gouges = 3, rings = 4, swirl = 5 }

local function chance(seed, i) return (sin(seed * 12.9898 + i * 78.233) * 43758.5453) % 1 end

-- ------- what a type leaves
--
-- burn / ice / wet: how charred, frozen, soaked (nil leaves what was there).
-- stain: a color and how much of it.  bare: how much of the grass is gone.
-- heat glows for `cool` seconds; wet dries in `dry`, ice goes in `thaw`.
-- flames, smoke, mist: how many, for as long as it is hot (or cold).
-- litter: what is left lying or standing there.
local PAINT = {
  FIRE = function(p)
    if p.under then return { burn = 0.55, bare = 0.3, bubbles = 5 } end
    if p.snow then return { burn = 0.12, ice = 0, wet = 0.8, dry = 50, bare = 1, heat = 0.35, cool = 3, soil = 0.85, smoke = 5, pale = true } end
    return { burn = 0.95, ice = 0, wet = 0, bare = 0.45, heat = 1, cool = p.grass and 13 or 9, flames = p.grass and 9 or 4, smoke = 4 }
  end,
  DRAGON = function(p) return { burn = 0.85, ice = 0, wet = 0, bare = 0.6, heat = 0.9, cool = 8, flames = not p.under and 4 or nil, smoke = 3 } end,
  ELECTRIC = function() return { burn = 0.75, bare = 0.3, heat = 0.9, cool = 3.5, smoke = 3 } end,
  WATER = function(p)
    if p.under then return { bare = 0.2, bubbles = 9 } end
    return { wet = 1, dry = 60, heat = 0, stain = p.snow and { 0.50, 0.62, 0.76, 0.6 } or nil }
  end,
  ICE = function(p) return { ice = 1, wet = 0, thaw = p.hot and 14 or 80, heat = 0, mist = 5, litter = "spike", stain = p.snow and { 0.62, 0.82, 0.96, 0.6 } or nil } end,
  GRASS = function(p) return { stain = { 0.26, 0.50, 0.16, p.grass and 0.25 or 0.55 }, burn = 0, litter = "sprout" } end,
  BUG = function() return { stain = { 0.50, 0.56, 0.18, 0.35 }, litter = "sprout" } end,
  FAIRY = function() return { stain = { 0.92, 0.62, 0.80, 0.22 }, litter = "bloom" } end,
  POISON = function() return { stain = { 0.44, 0.16, 0.52, 0.85 }, wet = 0.65, dry = 90, bare = 0.5, bubbles = 5 } end,
  GROUND = function() return { bare = 1, soil = 0.75, litter = "stone" } end,
  ROCK = function() return { bare = 0.9, soil = 0.5, litter = "stone" } end,
  STEEL = function() return { bare = 0.7, soil = 0.35 } end,
  GHOST = function() return { stain = { 0.17, 0.10, 0.28, 0.75 }, bare = 0.35, smoke = 4 } end,
  DARK = function() return { stain = { 0.10, 0.07, 0.13, 0.75 }, bare = 0.4, smoke = 3 } end,
  PSYCHIC = function() return { stain = { 0.80, 0.42, 0.72, 0.28 }, bare = 0.55 } end,
  FLYING = function(p) return { bare = 0.35, soil = p.grass and 0 or 0.3 } end,
  HEAL = function() return { stain = { 0.36, 0.66, 0.28, 0.25 }, burn = 0, litter = "bloom" } end,
}
local PLAIN = function() return { bare = 0.75, soil = 0.45 } end     -- a blow: turned earth

-- Some types only show in what they throw up; the others spoil the ground.
local SOFT = { GRASS = true, BUG = true, FAIRY = true, HEAL = true, FLYING = true, PSYCHIC = true, WATER = true }

-- ------- what a motif's marks look like
--
-- c: the blow. at (x, y), from (ox, oy), R a radius fit to its weight, w weight,
-- n strikes, r(i) chance, add(mark).  A mark's `dig` is how deep, `lip` how
-- high the earth is thrown up round it.
local SHAPE = {}

local function hollow(c, x, y, r, dig, more)
  local m = { shape = "blot", x = x, y = y, rx = r, ry = r * 0.82, wild = 0.5, dig = dig, lip = dig * 0.8 }
  for k, v in pairs(more or {}) do m[k] = v end
  return c.add(m)
end

local function split(c, x, y, r, rays, deep, more)
  local m = { shape = "cracks", x = x, y = y, rx = r, ry = r * 0.85, rays = rays, dig = deep, thick = 3.2 + c.w * 0.5, turn = c.r(41) * 6 }
  for k, v in pairs(more or {}) do m[k] = v end
  return c.add(m)
end

local function line(c, half, more)
  local dx, dy = c.x - c.ox, c.y - c.oy
  local d = max(1, sqrt(dx * dx + dy * dy))
  local m = { shape = "trail", x = (c.x + c.ox) / 2 + dx * 0.06, y = (c.y + c.oy) / 2, rx = d / 2 * 0.92, ry = half, turn = atan2(dy, dx), wild = 0.6, dig = 0 }
  for k, v in pairs(more or {}) do m[k] = v end
  return c.add(m)
end

local function blow(c)
  local deep = c.w * 0.16
  for i = 1, c.n do
    local off = c.n > 1 and c.R * 0.75 or 0
    hollow(c, c.x + (c.r(i) - 0.5) * 2 * off, c.y + (c.r(i + 9) - 0.5) * 1.4 * off, c.R * (c.n > 1 and 0.62 or 0.9), deep, { delay = (i - 1) * 0.12 })
  end
  if c.w >= 3 then split(c, c.x, c.y, c.R * (0.9 + c.w * 0.16), 4 + c.w, 0.5 + c.w * 0.08) end
end
for _, k in ipairs({ "punch", "kick", "slam", "bite", "drill" }) do SHAPE[k] = blow end

function SHAPE.rush(c)
  line(c, 11 + c.w, { wild = 1, dig = 0.25, lip = 0.2, quiet = true }); blow(c)
end

local function burst(c)
  hollow(c, c.x, c.y, c.R * 1.2, 0.22 + c.w * 0.17, { wild = 1 })
  if c.w >= 4 then split(c, c.x, c.y, c.R * 1.7, 9, 0.6) end
end
SHAPE.orb = burst
function SHAPE.nova(c)
  hollow(c, c.x, c.y, c.R * 1.7, 0.35 + c.w * 0.17, { wild = 1 })
  if c.w >= 3 then split(c, c.x, c.y, c.R * 2.3, 11, 0.7) end
end

function SHAPE.beam(c)
  line(c, 13 + c.w * 2.4, { dig = 0.15 + c.w * 0.07, lip = 0.25 })
  hollow(c, c.x, c.y, c.R * 1.15, 0.15 + c.w * 0.13, { wild = 1, delay = 0.05 })
end
function SHAPE.stream(c)
  line(c, 12 + c.w * 2, { wild = 1 }); hollow(c, c.x, c.y, c.R * 1.2, c.w * 0.05, { wild = 1, delay = 0.05 })
end
function SHAPE.tide(c)
  line(c, 40 + c.w * 6, { wild = 0.8 }); hollow(c, c.x, c.y, c.R * 1.9, c.w * 0.04, { wild = 0.8, delay = 0.08 })
end

function SHAPE.slash(c)
  for i = 1, c.n do
    c.add({ shape = "gouges", x = c.x + (c.r(i) - 0.5) * 24 * (c.n - 1), y = c.y + (c.r(i + 5) - 0.5) * 14 * (c.n - 1), rx = c.R * 1.25, ry = 13, rays = 1, thick = 3 + c.w * 0.8,
      turn = (c.r(i + 20) - 0.5) * 1.6, dig = 0.6 + c.w * 0.1, lip = 0.5, delay = (i - 1) * 0.12 })
  end
end
function SHAPE.claw(c)
  for i = 1, c.n do
    c.add({ shape = "gouges", x = c.x + (c.r(i) - 0.5) * 24 * (c.n - 1), y = c.y + (c.r(i + 5) - 0.5) * 14 * (c.n - 1), rx = c.R * 1.05, ry = 24, rays = 3, thick = 2.6 + c.w * 0.5,
      turn = 0.5 + (c.r(i + 20) - 0.5) * 1.4, dig = 0.55 + c.w * 0.1, lip = 0.45, delay = (i - 1) * 0.12 })
  end
end
function SHAPE.whip(c)
  for i = 1, max(c.n, 2) do
    c.add({ shape = "gouges", x = c.x, y = c.y + (i - 1.5) * 9, rx = c.R * 1.2, ry = 12, rays = 1, thick = 3, turn = (c.r(i) - 0.5) * 1.2, dig = 0.35, lip = 0.25, delay = (i - 1) * 0.12 })
  end
end

function SHAPE.quake(c)
  split(c, c.x, c.y, c.R * 2.5, 6 + c.w, 1.1, { thick = 6 + c.w * 0.9, grow = 0.5 })
  split(c, (c.x * 2 + c.ox) / 3, c.y - 26, c.R * 1.5, 7, 0.8, { delay = 0.15, quiet = true })
  hollow(c, c.x, c.y, c.R * 1.1, 0.3, { quiet = true })
end

function SHAPE.fall(c)
  hollow(c, c.x, c.y, c.R * 1.15, 0.5 + c.w * 0.18, { wild = 0.8 })
  split(c, c.x, c.y, c.R * 1.6, 8, 0.6)
  for i = 1, 2 + c.w do
    local a = c.r(i + 60) * 2 * pi
    local d = c.R * (1.3 + c.r(i + 70) * 0.7)
    hollow(c, c.x + cos(a) * d, c.y + sin(a) * d * 0.7, 13 + c.r(i + 80) * 9, 0.5, { delay = i * 0.07, quiet = i > 2 })
  end
end

function SHAPE.storm(c)
  c.add({ shape = "swirl", x = c.x, y = c.y, rx = c.R * 1.7, ry = c.R * 1.35, turn = c.r(3) * 6, dig = 0.45, wild = 0.6, grow = 0.7 })
end

function SHAPE.bolt(c)
  split(c, c.x, c.y, c.R * 1.55, 9, 0.35, { thick = 2.6 + c.w * 0.3, grow = 0.12 })
  hollow(c, c.x, c.y, c.R * 0.6, 0.15 + c.w * 0.1, { wild = 1 })
end

function SHAPE.pillar(c)
  hollow(c, c.x, c.y, c.R * 1.05, 0.3 + c.w * 0.16, { wild = 0.3 })
  c.add({ shape = "rings", x = c.x, y = c.y, rx = c.R * 1.5, ry = c.R * 1.25, rays = 1, thick = 5, dig = -0.3, quiet = true })
end

function SHAPE.darts(c)
  for i = 1, 4 + c.w + c.n do
    hollow(c, c.x + (c.r(i) - 0.5) * c.R * 2.1, c.y + (c.r(i + 30) - 0.5) * c.R * 1.5, 7 + c.r(i + 50) * 5, 0.5, { delay = i * 0.04, quiet = i > 3 })
  end
end

local function hoops(c)
  c.add({ shape = "rings", x = c.x, y = c.y, rx = c.R * 1.7, ry = c.R * 1.4, rays = 3, thick = 4.5, dig = 0.35, grow = 0.4 })
end
SHAPE.pulse, SHAPE.mind, SHAPE.sound = hoops, hoops, hoops

function SHAPE.wing(c)
  c.add({ shape = "swirl", x = c.x, y = c.y, rx = c.R * 1.4, ry = c.R * 1.1, turn = c.r(3) * 6, dig = 0.3, wild = 0.8 })
end
function SHAPE.bloom(c) hollow(c, c.x, c.y, c.R * 1.4, 0, { wild = 1 }) end
SHAPE.drain, SHAPE.light = SHAPE.bloom, function(c) hollow(c, c.x, c.y, c.R, c.w * 0.08, { wild = 1 }) end
SHAPE.hex = SHAPE.bloom

-- Moves that do no damage.  Most leave the ground alone.
local STATUS = {}
function STATUS.terrain(c)      -- the whole field changes
  hollow(c, 0, 60, 215, 0, { wild = 0.9, ry = 120, grow = 1.2, calm = true })
end
function STATUS.heal(c) hollow(c, c.x, c.y, 50, 0, { wild = 1, grow = 0.8 }) end
function STATUS.powder(c) hollow(c, c.x, c.y, 50, 0, { wild = 1, grow = 0.6, calm = true }) end
function STATUS.snare(c) hollow(c, c.x, c.y, 46, 0, { wild = 1, grow = 0.6, calm = true }) end
function STATUS.hex(c) c.add({ shape = "rings", x = c.x, y = c.y, rx = 58, ry = 48, rays = 2, thick = 4, dig = 0.15, grow = 0.6 }) end
STATUS.sound = function(c) c.add({ shape = "rings", x = c.x, y = c.y, rx = 66, ry = 54, rays = 3, thick = 4, dig = 0.25, grow = 0.5 }) end

-- ------- the marks

local LITTER = { stone = 3, spike = 3, sprout = 4, bloom = 5 }

-- spec: Battlefield.motifSpec's.  place: { grass, snow, hard, under, hot }.
-- Answers a list of marks (maybe empty), and how hard the blow shakes the
-- grass and the water round it: 0..1.6.
function M.marks(spec, place)
  place = type(place) == "table" and place or {}
  local out = {}
  local w = max(0, min(5, floor(tonumber(spec.weight) or 0)))
  local seed = floor(tonumber(spec.seed) or 0) * 7 + floor(tonumber(spec.variant) or 0)
  local make = w > 0 and SHAPE[spec.motif] or STATUS[spec.motif]
  local x, y = Stage.ground(tonumber(spec.x) or 320, (tonumber(spec.y) or 140) + 14)
  local ox, oy = Stage.ground(tonumber(spec.ox) or 320, (tonumber(spec.oy) or 140) + 14)
  local kind = spec.motif == "heal" and "HEAL" or spec.palette
  local own = (PAINT[kind] or PLAIN)(place)
  local soft = SOFT[kind]
  local c = { x = x, y = y, ox = ox, oy = oy, w = w, n = max(1, min(4, floor(tonumber(spec.strikes) or 1))), R = 33 + w * 7,
    r = function(i) return chance(seed + 1, i) end, add = function(m) out[#out + 1] = m; return m end }
  if make then make(c) end
  for i, m in ipairs(out) do
    m.seed, m.turn, m.delay, m.wild = chance(seed, i) * 7, m.turn or 0, m.delay or 0, m.wild or 0.5
    m.rays, m.thick, m.grow = m.rays or 1, m.thick or 3, m.grow or 0.22
    -- A laid floor takes a dent, not a pit; and what is gentle hardly digs.
    if m.shape == "blot" and place.hard then m.dig, m.lip = m.dig * 0.45, (m.lip or 0) * 0.3 end
    if soft then m.dig = (m.dig or 0) * 0.4; m.lip = (m.lip or 0) * 0.4 end
    m.lip = m.lip or 0
    for _, k in ipairs({ "burn", "ice", "wet", "bare", "soil", "heat", "cool", "dry", "thaw", "stain", "pale" }) do m[k] = own[k] end
    -- A crack is a hole first, whatever made it, and lava lies under some.
    if m.shape == "cracks" or m.shape == "gouges" then
      m.bare = 1
      if not own.ice and not own.burn then m.soil = max(m.soil or 0, 0.5) end
      if place.hot and (w >= 3) and not own.ice then m.heat, m.cool = 0.72, 45 end
    end
    if place.hard then m.soil = (m.soil or 0) * 0.35 end
    if not m.quiet then
      local much = min(2.2, m.rx / 45) * (m.calm and 0.6 or 1)
      for _, k in ipairs({ "flames", "smoke", "mist", "bubbles" }) do if own[k] then m[k] = max(1, floor(own[k] * much + 0.5)) end end
      if own.litter and m.shape ~= "gouges" and (w >= 2 or soft or spec.motif == "terrain") then
        m.litter = { kind = own.litter, n = min(14, floor((LITTER[own.litter] + w * 0.8) * much * (place.hard and soft and 0.5 or 1) + 0.5)) }
      end
    end
  end
  local push = w > 0 and 0.35 + w * 0.22 or ((spec.motif == "sound" or spec.motif == "terrain") and 0.4 or 0)
  if spec.motif == "quake" or spec.motif == "nova" or spec.motif == "pulse" or spec.motif == "sound" then push = push * 1.25 end
  return out, push, x, y
end

return M
