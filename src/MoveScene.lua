-- What happens in each signature effect, in the 3D space of src/MoveStage.lua.
-- src/MoveMotif.lua says which of these a move is; this says how it plays: a
-- wind-up, a blow that lands at `hit` seconds, and what it leaves.
--
-- Two halves.  The first is matter: what each type throws about (flame, spray,
-- leaves, sparks, stone) and the parts every effect shares, chiefly `impact`.
-- The second is one function per motif, built out of those.
--
-- A frame depends on the clock alone, so nothing is remembered between two.

local need = ...
local Stage = need("MoveStage")
local Vfx = need("Vfx")

local M = {}

local sin, cos, pi, floor, sqrt, abs = math.sin, math.cos, math.pi, math.floor, math.sqrt, math.abs
local max, min, atan2 = math.max, math.min, math.atan2 or math.atan
local TAU = pi * 2
local unpack = unpack or table.unpack

local function clamp(v, a, b) return v < a and a or (v > b and b or v) end
local function lerp(a, b, k) return a + (b - a) * k end
-- 0..1 between two times, and eased.
local function span(t, a, b) return clamp((t - a) / (b - a), 0, 1) end
local function smooth(k) return k * k * (3 - 2 * k) end
local function out(k) return 1 - (1 - k) ^ 3 end
local function rush(k) return k * k * k end

local E                     -- the effect being played this frame

local function rnd(i, salt)
  local h = (i * 7919 + (salt or 0) * 104729 + E.seed * 1299709 + 1013) % 2147483647
  for _ = 1, 3 do
    local high = floor(h / 32768)
    h = (h * 48271 + (h - high * 32768) * high) % 2147483647
  end
  return h / 2147483647
end

local WHITE = { 1, 1, 1 }
local function mul(c, k, a) return { c[1] * k, c[2] * k, c[3] * k, a or 0 } end
local function mix(a, b, k) return { lerp(a[1], b[1], k), lerp(a[2], b[2], k), lerp(a[3], b[3], k) } end

-- ------- matter
--
-- Light is not limited to 1 here: what is over it is what glows.  hot / mid /
-- cold for a type where its flat colours would not do.
local LIGHT = {
  FIRE     = { { 3.2, 2.3, 0.95 }, { 2.3, 0.95, 0.13 }, { 0.60, 0.10, 0.02 } },
  ELECTRIC = { { 3.2, 2.9, 1.7 },  { 2.4, 1.6, 0.25 },  { 0.75, 0.36, 0.03 } },
  WATER    = { { 1.5, 2.3, 2.8 },  { 0.25, 0.95, 2.1 }, { 0.03, 0.22, 0.75 } },
  ICE      = { { 1.9, 2.7, 3.0 },  { 0.45, 1.5, 2.1 },  { 0.08, 0.42, 0.80 } },
  GRASS    = { { 1.8, 2.7, 1.0 },  { 0.40, 1.6, 0.32 }, { 0.05, 0.48, 0.12 } },
  POISON   = { { 2.4, 1.2, 2.9 },  { 1.25, 0.32, 1.8 }, { 0.32, 0.04, 0.50 } },
  PSYCHIC  = { { 3.0, 1.5, 2.6 },  { 2.2, 0.38, 1.35 }, { 0.60, 0.05, 0.50 } },
  GHOST    = { { 2.0, 1.5, 3.1 },  { 0.85, 0.42, 1.9 }, { 0.16, 0.06, 0.42 } },
  DARK     = { { 2.3, 0.9, 1.5 },  { 0.90, 0.18, 0.62 }, { 0.10, 0.03, 0.12 } },
  DRAGON   = { { 1.8, 1.9, 3.3 },  { 0.62, 0.48, 2.4 }, { 0.14, 0.08, 0.70 } },
  FAIRY    = { { 3.0, 2.0, 2.6 },  { 2.2, 0.80, 1.6 },  { 0.62, 0.14, 0.44 } },
  FIGHTING = { { 3.1, 2.1, 1.2 },  { 2.2, 0.72, 0.24 }, { 0.60, 0.12, 0.05 } },
  NORMAL   = { { 2.8, 2.4, 1.7 },  { 1.7, 1.15, 0.55 }, { 0.50, 0.28, 0.12 } },
  FLYING   = { { 2.3, 2.6, 3.0 },  { 0.95, 1.45, 2.1 }, { 0.28, 0.46, 0.80 } },
  GROUND   = { { 2.6, 1.9, 0.9 },  { 1.6, 0.90, 0.32 }, { 0.44, 0.22, 0.08 } },
  ROCK     = { { 2.5, 2.0, 1.3 },  { 1.35, 0.92, 0.48 }, { 0.36, 0.23, 0.12 } },
  BUG      = { { 2.3, 2.8, 0.9 },  { 1.05, 1.6, 0.22 }, { 0.24, 0.42, 0.04 } },
  STEEL    = { { 2.6, 2.8, 3.0 },  { 1.15, 1.35, 1.7 }, { 0.32, 0.38, 0.52 } },
  HEAL     = { { 1.8, 2.8, 1.7 },  { 0.40, 1.9, 0.75 }, { 0.05, 0.60, 0.22 } },
}

-- What a type is made of, as layers of particles.  Sizes are shares of a
-- monster; `hide` is how much a layer covers what is behind it; `rise` lifts.
local KIT = {
  fire = {
    { kind = "puff", n = 0.40, size = { 0.34, 0.62 }, rise = 0.9, hide = 0.30, erode = 0.75, drag = 2.2, life = 0.9 },
    { kind = "streak", n = 0.55, size = { 0.045, 0.02 }, stretch = 1.4, fall = -0.3, drag = 1.2, speed = 1.5, rough = 0.12 },
    { kind = "glow", n = 0.30, size = { 0.07, 0.02 }, rise = 0.7, drag = 1.5, speed = 1.1, rough = 0.3, life = 1.4 } },
  water = {
    { kind = "drop", n = 1.0, size = { 0.09, 0.04 }, fall = 1.5, drag = 0.5, speed = 1.25 },
    { kind = "puff", n = 0.20, size = { 0.26, 0.60 }, hide = 0.35, erode = 0.8, drag = 2.6, life = 0.8, pale = 0.55 },
    { kind = "streak", n = 0.30, size = { 0.03, 0.02 }, stretch = 1.6, fall = 1.2, drag = 0.4, speed = 1.7 } },
  leaf = {
    { kind = "leaf", n = 0.75, size = { 0.13, 0.10 }, hide = 1, flat = true, fall = 0.25, drag = 1.6, speed = 1.1, rough = 0.35, life = 1.35 },
    { kind = "glow", n = 0.55, size = { 0.055, 0.015 }, rise = 0.4, drag = 1.6, rough = 0.3, life = 1.3 },
    { kind = "streak", n = 0.25, size = { 0.03, 0.01 }, stretch = 1.2, drag = 1.8, speed = 1.5 } },
  spark = {
    { kind = "streak", n = 1.0, size = { 0.04, 0.012 }, stretch = 1.5, fall = 0.9, drag = 1.4, speed = 1.9, life = 0.75 },
    { kind = "glow", n = 0.45, size = { 0.07, 0.01 }, drag = 2.0, speed = 1.1, rough = 0.25 },
    { kind = "puff", n = 0.12, size = { 0.30, 0.62 }, hide = 0.30, erode = 0.7, drag = 2.8, dim = 0.35 } },
  ice = {
    { kind = "sliver", n = 0.75, size = { 0.12, 0.07 }, hide = 0.85, flat = true, fall = 0.9, drag = 1.0, speed = 1.35 },
    { kind = "puff", n = 0.24, size = { 0.30, 0.75 }, hide = 0.30, erode = 0.8, drag = 2.8, pale = 0.5, life = 1.1 },
    { kind = "glint", n = 0.35, size = { 0.12, 0.05 }, drag = 1.6, rough = 0.2, life = 1.4 } },
  stone = {
    { kind = "puff", n = 0.36, size = { 0.32, 0.85 }, hide = 0.80, erode = 0.55, drag = 2.6, smoke = true, life = 1.25 },
    { kind = "sliver", n = 0.55, size = { 0.07, 0.05 }, hide = 1, flat = true, dim = 0.45, fall = 1.7, drag = 0.4, speed = 1.35 },
    { kind = "streak", n = 0.25, size = { 0.03, 0.01 }, stretch = 1.3, drag = 1.6, speed = 1.7, life = 0.6 } },
  murk = {
    { kind = "puff", n = 0.28, size = { 0.30, 0.80 }, rise = 0.35, hide = 0.55, erode = 0.7, drag = 2.2, dim = 0.45, life = 1.2 },
    { kind = "glow", n = 0.55, size = { 0.075, 0.02 }, rise = 0.5, drag = 1.5, rough = 0.4, life = 1.3 },
    { kind = "streak", n = 0.30, size = { 0.035, 0.01 }, stretch = 1.5, drag = 1.6, speed = 1.5 } },
  venom = {
    { kind = "drop", n = 0.80, size = { 0.11, 0.05 }, fall = 1.3, drag = 0.7, speed = 1.1 },
    { kind = "puff", n = 0.24, size = { 0.28, 0.80 }, rise = 0.25, hide = 0.40, erode = 0.7, drag = 2.4, dim = 0.6, life = 1.2 },
    { kind = "glow", n = 0.30, size = { 0.06, 0.02 }, rise = 0.4, drag = 1.4, rough = 0.3 } },
  air = {
    { kind = "leaf", n = 0.30, size = { 0.13, 0.10 }, hide = 0.9, flat = true, pale = 0.8, fall = 0.15, drag = 1.6, rough = 0.4, life = 1.4 },
    { kind = "puff", n = 0.24, size = { 0.30, 0.80 }, hide = 0.25, erode = 0.85, drag = 2.4, pale = 0.6 },
    { kind = "streak", n = 0.60, size = { 0.03, 0.012 }, stretch = 2.4, drag = 1.2, speed = 1.8, life = 0.7 } },
  mind = {
    { kind = "glow", n = 0.90, size = { 0.09, 0.02 }, drag = 1.8, rough = 0.35, life = 1.2 },
    { kind = "glint", n = 0.35, size = { 0.14, 0.05 }, drag = 1.6, rough = 0.2 },
    { kind = "streak", n = 0.40, size = { 0.03, 0.01 }, stretch = 1.6, drag = 1.6, speed = 1.6 } },
  charm = {
    { kind = "heart", n = 0.30, size = { 0.13, 0.10 }, hide = 1, flat = true, rise = 0.35, drag = 1.9, rough = 0.25, life = 1.35 },
    { kind = "glint", n = 0.60, size = { 0.13, 0.04 }, rise = 0.2, drag = 1.5, rough = 0.3, life = 1.2 },
    { kind = "glow", n = 0.60, size = { 0.07, 0.015 }, rise = 0.3, drag = 1.6, rough = 0.3, life = 1.2 } },
  drake = {
    { kind = "puff", n = 0.40, size = { 0.34, 0.66 }, rise = 0.6, hide = 0.35, erode = 0.75, drag = 2.2 },
    { kind = "streak", n = 0.55, size = { 0.045, 0.015 }, stretch = 1.6, drag = 1.3, speed = 1.7 },
    { kind = "sliver", n = 0.25, size = { 0.10, 0.06 }, hide = 0.8, flat = true, fall = 0.6, drag = 1.0, speed = 1.2 } },
}
local MADE_OF = {
  FIRE = "fire", WATER = "water", GRASS = "leaf", BUG = "leaf", ELECTRIC = "spark", STEEL = "spark",
  NORMAL = "spark", FIGHTING = "spark", ICE = "ice", ROCK = "stone", GROUND = "stone", GHOST = "murk",
  DARK = "murk", POISON = "venom", FLYING = "air", PSYCHIC = "mind", FAIRY = "charm", DRAGON = "drake",
}

-- Throw the type's matter.  p: n, at, to, room, dir, speed (a monster's width a
-- second), cone, t0, t1, life, size, aim, draw, swirl, axis, only (one layer)
local function throw(p)
  local kit = KIT[p.kit or E.kit]
  for i, l in ipairs(kit) do
    if not p.only or p.only == l.kind then
      local U, dim = E.U, l.dim or 1
      local hot, mid, cold = E.hot, E.mid, E.cold
      if l.pale then hot, mid, cold = mix(hot, { 1.5, 1.6, 1.7 }, l.pale), mix(mid, { 0.8, 0.9, 1.0 }, l.pale), mix(cold, { 0.5, 0.6, 0.7 }, l.pale) end
      local hide = l.hide or (l.kind == "drop" and 1 or 0)
      local up
      if l.smoke then
        hot, mid, cold = mul(E.dust, 0.30), mul(E.dust, 0.26), mul(E.dust, 0.20)
        up = mul(E.dust, 0.75, l.erode)
      elseif l.kind == "puff" then up = mul(mid, 0.10, l.erode) end
      if l.flat then hot, mid, cold = mul(E.skin, 1.05), mul(E.skin, 0.95), mul(E.skin, 0.8) end
      if l.flat and l.pale then hot, mid, cold = { 1, 1.02, 1.08 }, { 0.92, 0.96, 1.04 }, { 0.8, 0.86, 1 } end
      local k = (p.size or 1) * U
      local speed = (p.speed or 0) * U * (l.speed or (l.kind == "puff" and 1.45) or 1)
      Stage.dots({
        n = p.n * l.n, kind = l.kind, now = p.now or E.now, seed = E.seed + i * 7 + (p.salt or 0) * 13,
        born = { p.t0, p.t1 or p.t0, (p.life or 0.7) * (l.life or 1), 0.45 },
        from = p.at, to = p.to, room = p.room, dir = p.dir, aim = p.aim, axis = p.axis,
        fly = { speed, 0.65, p.cone or 1, p.drag or l.drag or 1 },
        force = { ((l.fall or 0) - (l.rise or 0)) * U * (p.fall or 1) * 4, p.swirl or 0, p.draw or 0, (l.rough or 0.05) * U },
        size = { l.size[1] * k, l.size[2] * k, 0.55, l.stretch or 0 },
        hot = mul(hot, dim, hide), mid = mul(mid, dim, hide), cold = mul(cold, dim, hide),
        erode = l.erode, up = up,
      })
    end
  end
end

-- Plain dots of light, for what every type shares.
local function motes(p)
  Stage.dots({
    n = p.n, kind = p.kind or "glow", now = p.now or E.now, seed = E.seed + (p.salt or 0) * 17,
    born = { p.t0, p.t1 or p.t0, p.life or 0.5, p.vary or 0.45 }, from = p.at, to = p.to, room = p.room, dir = p.dir,
    aim = p.aim, axis = p.axis, fly = { (p.speed or 0) * E.U, 0.6, p.cone or 1, p.drag or 1.2 },
    force = { (p.fall or 0) * E.U * 4, p.swirl or 0, p.draw or 0, (p.rough or 0) * E.U },
    size = { p.size[1] * E.U, (p.size[2] or p.size[1]) * E.U, p.spread or 0.5, p.stretch or 0 },
    hot = mul(p.hot or E.hot, p.k or 1, p.hide), mid = mul(p.mid or E.mid, p.k or 1, p.hide),
    cold = mul(p.cold or E.cold, p.k or 1, p.hide),
  })
end

-- One soft light in the air, as bright as asked.
local function halo(at, size, c, k)
  if k <= 0.01 or size <= 0.01 then return end
  Stage.dots({ n = 8, kind = "glow", now = 0.5, seed = 1, born = { 0, 0, 1.2, 0 }, from = at, size = { size, size, 0, 0 },
    hot = mul(c, k / 14), mid = mul(c, k / 14), cold = mul(c, k / 14) })
end

local function lamp(at, c, k, reach) c = mix(c, { 1.3, 1.25, 1.15 }, 0.3); Stage.light(at[1], at[2], at[3], c, k * 0.55, (reach or 2) * E.U) end

local function cloud(p)
  Stage.dots({
    n = p.n, kind = "puff", now = p.now or E.now, seed = E.seed + (p.salt or 0) * 11, born = { p.t0, p.t1 or p.t0, p.life, 0.4 },
    from = p.at, to = p.to, room = p.room, dir = p.dir or { 0, 0, 1 }, aim = p.aim, axis = p.axis,
    fly = { (p.speed or 0) * E.U, 0.6, p.cone or 1, p.drag or 2 },
    force = { -(p.rise or 0) * E.U * 4, p.swirl or 0, p.draw or 0, (p.rough or 0.1) * E.U },
    size = { p.size[1] * E.U, p.size[2] * E.U, 0.45, 0 },
    hot = mul(p.c, p.k or 0.35, p.hide or 0.8), mid = mul(p.c2 or p.c, p.k or 0.3, p.hide or 0.8), cold = mul(p.c3 or p.c, (p.k or 0.3) * 0.6, p.hide or 0.8),
    up = mul(p.lit or p.c, p.up or 0.6, p.erode or 0.6),
  })
end

local function ring(at, wide, tilt, turn, k, c, thick)
  if k <= 0.02 then return end
  Stage.model({ name = "ring", at = at, size = { wide, wide, wide * (thick or 1) }, yaw = turn or 0, pitch = tilt or 0, solid = 0, base = WHITE,
    rim = mul(c or E.mid, k * 0.7, 1.2), core = mul(c or E.mid, k * 0.8, 0.3), now = E.now })
end

-- A thin shell of light swelling out.
local function shell(at, size, k, c, gone)
  if k <= 0.02 then return end
  Stage.model({ name = "ball", at = at, size = size, solid = 0, base = WHITE, rim = mul(c or E.mid, k, 3.2),
    core = mul(c or E.cold, k * 0.35, 1), gone = gone or 0, now = E.now })
end

local function groundRing(x, y, reach, k, wide, c)
  Stage.decal({ kind = "ring", x = x, y = y, z = 0.5, wide = wide * E.U, reach = reach, width = 0.035 + 0.05 * (1 - reach),
    k = k, hot = mul(E.hot, 1), mid = c and mul(c, 1) or mul(E.mid, 0.9), cold = mul(E.cold, 0.5, 0), seed = E.seed, now = E.now })
end

local function cracks(x, y, open, k, wide, salt)
  Stage.decal({ kind = "cracks", x = x, y = y, z = 0.2, wide = wide * E.U, reach = open * 1.25, width = 0.24, k = k,
    turn = E.var + (salt or 0), hot = mul(E.mid, 0.9), mid = mul(E.mid, 0.55), cold = mul(E.cold, 0.4), seed = E.seed + (salt or 0), now = E.now })
end

-- The blow.  p: at, t0 (seconds), size, soft, ground (it strikes down),
-- burst (matter), dir
local function impact(p)
  local t, at, U = E.now - p.t0, p.at or E.T, E.U
  if t < 0 or t > 1.6 then return end
  local s = (p.size or 1) * (0.75 + E.power * 0.65)
  local f = span(t, 0, 0.16)
  local base = { at[1], at[2], 0 }
  if not p.soft then
    halo(at, U * s * (0.9 + f * 0.8), E.hot, 1.5 * (1 - f) ^ 1.5)
    motes({ kind = "streak", n = 26 + E.power * 40, t0 = p.t0, life = 0.34, at = at, room = { 3, 3, 3 }, speed = 8 * s, drag = 5,
      size = { 0.05, 0.015 }, stretch = 2.4, k = 1.5, salt = (p.salt or 0) + 3 })
  end
  halo(at, U * s * 2.3, E.mid, 0.55 * (1 - span(t, 0, 0.42)) ^ 2)
  lamp({ at[1], at[2] - 12, at[3] + 12 }, mix(E.mid, E.hot, 0.35), (p.soft and 1.1 or 2.1) * s * (1 - span(t, 0.02, 0.6)) ^ 2, 2.6 * s)
  local v = span(t, 0, 0.42)
  if v < 1 then
    if p.ground or E.weight >= 4 then groundRing(at[1], at[2], 0.1 + out(v) * 0.85, (1 - v) ^ 2 * 0.6, 2.7 * s) end
    Stage.warp(at[1], at[2], at[3], U * 3.4 * s, 0.05 + out(v) * 0.85, 0.12, (p.soft and 0.008 or 0.015) * (1 - v) * (0.6 + E.power), 0)
  end
  throw({ n = (p.burst or 60) * (0.7 + E.power * 0.8), t0 = p.t0, t1 = p.t0 + 0.05, at = at, room = { U * 0.15, U * 0.15, U * 0.15 },
    dir = p.dir or { E.dx * 0.5, E.dy * 0.5, 0.75 }, cone = 0.72, speed = 3.6 * s, life = 0.75, size = 0.8 + 0.35 * s, salt = p.salt })
  if p.ground then
    cloud({ n = 26 * s, t0 = p.t0, t1 = p.t0 + 0.08, life = 0.95, at = base, room = { U * 0.5, U * 0.4, 3 }, dir = { 0, 0, 0.35 }, cone = 0.85,
      speed = 3.4 * s, drag = 3, size = { 0.30, 0.85 }, c = E.dust, k = 0.22, up = 0.6, hide = 0.75, salt = 21, erode = 0.6 })
  end
  if E.power > 0.55 and not p.soft then
    Stage.push(0.05 * E.power * (1 - span(t, 0, 0.25)) ^ 2, at[1], at[2])
    Stage.split(0.016 * E.power * (1 - span(t, 0, 0.22)))
    if E.weight >= 5 then Stage.flash(0.18 * (1 - span(t, 0, 0.09))) end
  end
end

-- Power drawn in to a point before it is let go.
local function gather(at, t0, t1, size)
  if E.now > t1 + 0.1 then return end
  local k, U = span(E.now, t0, t1), E.U
  motes({ kind = "streak", n = 60 + 50 * E.power, t0 = t0, t1 = t1 - 0.12, life = 0.32, vary = 0.2, at = at, aim = at, draw = 1,
    room = { U * size * 1.6, U * size * 1.6, U * size * 1.6 }, size = { 0.035, 0.02 }, stretch = 1.3, k = 1.1, salt = 5 })
  motes({ n = 30, t0 = t0, t1 = t1 - 0.1, life = 0.4, at = at, aim = at, draw = 1, swirl = 5,
    room = { U * size, U * size, U * size }, size = { 0.08, 0.04 }, salt = 6 })
  local pulse = 0.8 + 0.2 * sin(E.now * 50)
  if E.now < t1 then
    halo(at, U * size * (0.25 + k * 0.7) * pulse, E.mid, 0.9 * k)
    halo(at, U * size * (0.10 + k * 0.30) * pulse, mix(E.hot, WHITE, 0.3), 1.6 * k)
    lamp(at, E.mid, 1.4 * k, 1.8)
    for i = 0, 1 do
      local r = (1 - ((k * 2 + i * 0.5) % 1))
      ring(at, U * size * r * 1.5, E.now * 4 + i * 1.7, E.now * 3 + i, (1 - r) * k * 0.7, E.mid, 0.6)
    end
  end
end

-- A point on the way over, `bow` high (and to the side).
local function along(k, bow, side, a, b)
  a, b = a or E.O, b or E.T
  local h = sin(k * pi)
  return { lerp(a[1], b[1], k) - E.dy * (side or 0) * h, lerp(a[2], b[2], k) + E.dx * (side or 0) * h, lerp(a[3], b[3], k) + (bow or 0) * h }
end

local function band(p)
  p.hot, p.mid, p.cold = mul(p.hot or E.hot, p.k or 1), mul(p.mid or E.mid, p.k or 1), mul(p.cold or E.cold, p.k or 1, (p.hide or 0) * min(1, p.k or 1))
  p.now = E.now
  Stage.ribbon(p)
end

-- The arc a blade cuts round `at`: in a plane turned by roll, from a0 to a1.
local function arc(at, r, roll, yaw, a0, a1, wide, n)
  local pts = {}
  local cr, sr, cy, sy = cos(roll), sin(roll), cos(yaw), sin(yaw)
  for i = 0, n or 28 do
    local k = i / (n or 28)
    local a = lerp(a0, a1, k)
    local x, d = cos(a), sin(a)
    -- In the plane (e1 to the right and up by roll, e2 towards the viewer).
    local ex, ey, ez = cr * cy, sy, sr
    local fx, fy, fz = -sy * 0.4 - sr * 0.8, cy * -0.45, cr * 0.9
    local ox, oy, oz = ex * x + fx * d, ey * x + fy * d, ez * x + fz * d
    local w = wide * (0.35 + 0.65 * sin(k * pi))
    pts[#pts + 1] = { at[1] + ox * (r - w), at[2] + oy * (r - w), at[3] + oz * (r - w), w, ox = ox, oy = oy, oz = oz }
  end
  return pts
end

-- When each blow of a many-times move lands; one blow lands at `hit`.
local function blows(fn)
  local n = E.strikes
  for i = 1, n do
    local t0 = E.hit + (i - 1) * 0.17
    fn(i, t0, n)
  end
end

local function energy(p)
  p.solid = p.solid or 0.55
  p.base, p.now = p.base or E.skin, E.now
  p.shine = p.shine or 0.9
  p.rim = p.rim or mul(E.mid, (p.k or 1) * 1.25, 2.0)
  p.core = p.core or mul(E.cold, (p.k or 1) * 0.55, 0.9)
  Stage.model(p)
end

local function solid(p)
  p.solid, p.base, p.now = 1, p.base or E.skin, E.now
  Stage.model(p)
end

-- ------- the motifs

local MOTIF = {}

MOTIF.punch = function()
  blows(function(i, t0, n)
    local lead = n > 1 and 0.22 or min(0.34, E.hit * 0.8)
    local t = E.now
    if t < t0 - lead or t > t0 + 0.5 then return end
    local k = rush(span(t, t0 - lead, t0))
    local side = (i % 2 == 0 and 1 or -1) * (n > 1 and 26 or 14)
    local from = { E.O[1] + E.dx * E.U * 0.7, E.O[2] + E.dy * E.U * 0.7, E.O[3] + 14 }
    local at = along(k, 16, side, from, E.T)
    local a = t - t0
    local big = E.U * (0.62 + E.power * 0.30) * (0.6 + 0.4 * span(t, t0 - lead, t0 - lead * 0.6)) * (1 + max(0, a) * 1.5)
    at[1], at[2] = at[1] - E.dx * big * 0.35, at[2] - E.dy * big * 0.35
    energy({ name = "fist", at = at, size = big, yaw = E.yaw, pitch = lerp(0.35, 0, k), roll = (i % 2 == 0 and 0.4 or -0.25) + (1 - k) * 1.2,
      gone = span(a, 0.04, 0.32), solid = 1, grain = 0.25, core = mul(E.mid, 0.30, 0.9), rim = mul(E.mid, 1.5, 1.8) })
    lamp({ at[1], at[2] - 10, at[3] + 10 }, E.mid, 0.9 * (1 - span(a, 0, 0.3)), 1.8)
    if a < 0.2 then
      local pts = {}
      for j = 0, 16 do local q = along(k * j / 16, 16, side, from, E.T); q[4] = big * 0.62 * (j / 16); pts[#pts + 1] = q end
      band({ kind = "beam", points = pts, k = 0.55 * k * (1 - span(a, 0, 0.2)), grain = 0.8, speed = 3 })
    end
    throw({ n = 42, t0 = t0 - lead, t1 = t0, at = from, to = E.T, room = { 7, 7, 7 }, dir = { -E.dx, -E.dy, 0.3 }, cone = 0.5, speed = 0.8, life = 0.4,
      size = 0.75, salt = i, now = min(E.now, 99) })
    impact({ t0 = t0, size = n > 1 and 0.72 or 1, salt = i })
  end)
end

MOTIF.kick = function()
  blows(function(i, t0, n)
    local t, s = E.now, i % 2 == 0 and -1 or 1
    local head = span(t, t0 - 0.16, t0 + 0.05)
    if t < t0 - 0.2 or t > t0 + 0.5 then return end
    local fade = 1 - span(t, t0 + 0.12, t0 + 0.46)
    local r = E.U * (1.25 + 0.35 * E.power)
    local roll, yaw = (0.5 + E.tilt) * s * E.face, 0.25 * s
    for j = 0, 1 do
      band({ kind = "blade", points = arc(E.T, r * (1 - j * 0.2), roll, yaw + j * 0.18, -0.6, 3.5, r * (0.42 - j * 0.12)), k = 1.25 * fade,
        head = -0.05 + smooth(head) * 1.1, tail = -0.12 + span(t, t0, t0 + 0.45) * 0.8, grain = 1.2, speed = 2, hide = 0.25 })
    end
    local tip = arc(E.T, r, roll, yaw, -0.6, 3.5, 1)[1 + floor(smooth(head) * 28)]
    if t < t0 + 0.12 then
      halo(tip, E.U * 0.55, E.hot, 0.9 * fade); lamp(tip, E.mid, 1.1 * fade, 1.7)
    end
    impact({ t0 = t0, size = n > 1 and 0.75 or 1.1, salt = i, dir = { E.dx * 0.6, E.dy * 0.6, 0.8 } })
  end)
end

MOTIF.claw = function()
  blows(function(i, t0, n)
    local t, s = E.now, (i % 2 == 0 and -1 or 1) * E.face
    if t < t0 - 0.26 or t > t0 + 0.55 then return end
    local k = smooth(span(t, t0 - 0.12, t0 + 0.07))
    local fade = 1 - span(t, t0 + 0.08, t0 + 0.40)
    local U = E.U
    for j = -1, 1 do
      local off = j * U * 0.40
      local function path(v)
        return { E.T[1] + s * lerp(-0.95, 0.75, v) * U + off * 0.75, E.T[2] - U * (0.25 + 0.75 * sin(v * pi)) + j * 4,
          E.T[3] + lerp(1.15, -0.55, v) * U + off * 0.55 * s }
      end
      local tip = path(k)
      if t < t0 + 0.2 then
        energy({ name = "claw", at = { tip[1] - s * U * 0.12, tip[2], tip[3] + U * 0.42 }, size = { U * 0.62 * s, U * 0.55, U * 0.62 }, yaw = 0,
          roll = 0, pitch = -0.25, gone = span(t, t0 + 0.05, t0 + 0.2) + (1 - span(t, t0 - 0.26, t0 - 0.12)), solid = 1, grain = 0.1, shine = 1.2,
          base = mix(E.skin, { 0.95, 0.95, 1 }, 0.4) })
      end
      local pts = {}
      for q = 0, 20 do local v = q / 20; local p = path(v); p[4] = U * 0.17 * sin(v * pi) ^ 0.6; pts[#pts + 1] = p end
      band({ kind = "band", points = pts, k = 1.5 * fade, head = k * 1.1, tail = -0.1 + span(t, t0 + 0.05, t0 + 0.35), hide = 0.5, grain = 1 })
      throw({ n = 14, t0 = t0 - 0.04, t1 = t0 + 0.06, at = path(0.1), to = path(0.9), room = { 2, 2, 2 }, dir = { s * 0.4, -0.5, 0.2 }, cone = 0.6, speed = 2.2,
        life = 0.45, size = 0.7, salt = i * 4 + j })
    end
    impact({ t0 = t0, size = n > 1 and 0.6 or 0.8, salt = i, burst = 30 })
  end)
end

MOTIF.slash = function()
  blows(function(i, t0, n)
    local cuts = n == 1 and E.power > 0.5 and 2 or 1
    for c = 1, cuts do
      local at0 = t0 + (c - 1) * 0.10
      local t, s = E.now, ((i + c) % 2 == 0 and -1 or 1) * E.face
      if t >= at0 - 0.2 and t < at0 + 0.6 then
        local k, U = smooth(span(t, at0 - 0.10, at0 + 0.05)), E.U
        local fade = 1 - span(t, at0 + 0.16, at0 + 0.60)
        local r = U * (1.45 + 0.45 * E.power)
        local roll = (0.75 + E.tilt * 0.6) * s
        for j = 0, 2 do
          band({ kind = "blade", points = arc(E.T, r * (1 - j * 0.14), roll + j * 0.10, j * 0.16 * s, 3.5, -0.4, r * (0.46 - j * 0.09)),
            k = (1.5 - j * 0.4) * fade, head = -0.05 + k * 1.12, tail = -0.12 + span(t, at0 + 0.06, at0 + 0.55), grain = 1.4, speed = 1.4, hide = 0.35 })
        end
        local line = arc(E.T, r, roll, 0, 3.5, -0.4, 1)
        throw({ n = 40, t0 = at0 - 0.06, t1 = at0 + 0.05, at = line[6], to = line[24], room = { 4, 4, 4 }, dir = { s * 0.5, -0.4, 0.5 }, cone = 0.55, speed = 2.6,
          life = 0.55, size = 0.75, salt = c * 3 + i })
        lamp({ E.T[1], E.T[2] - 25, E.T[3] + 10 }, E.mid, 1.3 * fade * k, 2.2)
      end
      impact({ t0 = at0, size = (n > 1 or c > 1) and 0.6 or 0.85, salt = i + c * 5, burst = 26 })
    end
    local glint = span(E.now, t0 - 0.34, t0 - 0.12)
    if glint > 0 and glint < 1 then
      local g = { E.T[1] - E.face * E.U * 0.9, E.T[2] - 20, E.T[3] + E.U * 1.1 }
      motes({ kind = "glint", n = 1, t0 = t0 - 0.34, life = 0.24, vary = 0, at = g, size = { 0.5, 0.7 }, k = 2.2, spread = 0 })
    end
  end)
end

MOTIF.bite = function()
  blows(function(i, t0, n)
    local t, U = E.now, E.U * (0.92 + 0.35 * E.power)
    if t < t0 - 0.42 or t > t0 + 0.55 then return end
    local open = 1 - rush(span(t, t0 - 0.16, t0))
    open = open * (0.4 + 0.6 * out(span(t, t0 - 0.42, t0 - 0.2)))
    local gone = max(1 - span(t, t0 - 0.42, t0 - 0.24), span(t, t0 + 0.12, t0 + 0.40))
    local shake = t > t0 and sin(t * 70) * 2.5 * (1 - span(t, t0, t0 + 0.15)) or 0
    for s = -1, 1, 2 do
      local at = { E.T[1] + shake, E.T[2] + 2, E.T[3] + s * (U * 0.42 + open * U * 1.0) + 2 }
      local tooth = mix({ 1, 0.98, 0.93 }, E.skin, 0.12)
      solid({ name = "jaw", at = at, size = { U, U, U * s }, yaw = 0, pitch = 0, roll = -s * open * 0.35, base = tooth, shine = 0.9, grain = 0.12,
        gone = gone, rim = mul(E.mid, 0.7, 2.4), core = mul(E.cold, 0.10, 0) })
      solid({ name = "gum", at = at, size = { U, U, U * s }, roll = -s * open * 0.35, base = mul(E.skin, 0.55), shine = 0.7, grain = 0.5,
        gone = gone, rim = mul(E.mid, 1.2, 2.0), core = mul(E.mid, 0.25, 1) })
    end
    lamp({ E.T[1], E.T[2] - 34, E.T[3] }, E.mid, 0.8 * (1 - gone), 1.8)
    motes({ n = 26, t0 = t0 - 0.36, t1 = t0 - 0.05, life = 0.35, at = E.T, room = { U, U * 0.6, U }, aim = E.T, draw = 1, size = { 0.05, 0.03 }, salt = i })
    impact({ t0 = t0, size = n > 1 and 0.65 or 0.95, salt = i })
  end)
end

MOTIF.drill = function()
  local t, U = E.now, E.U * (0.75 + 0.35 * E.power)
  local lead = min(0.42, E.hit * 0.85)
  local k = rush(span(t, E.hit - lead, E.hit))
  local grind = span(t, E.hit, E.hit + 0.42)
  local gone = max(1 - span(t, E.hit - lead, E.hit - lead * 0.6), span(t, E.hit + 0.34, E.hit + 0.55))
  local at = along(k, 10)
  at[1] = at[1] - E.dx * U * (1.05 - grind * 0.5) + (grind > 0 and grind < 1 and sin(t * 90) * 1.5 or 0)
  at[2] = at[2] - E.dy * U * (1.05 - grind * 0.5)
  if t > E.hit - lead and gone < 1 then
    energy({ name = "drill", at = at, size = U * 1.05, yaw = E.yaw, pitch = (E.T[3] - E.O[3]) * 0.002, roll = t * 34, solid = 1, shine = 1.3, grain = 0.15,
      base = mix(E.skin, { 0.85, 0.86, 0.9 }, 0.75), gone = gone, rim = mul(E.mid, 1.1, 2.2), core = mul(E.mid, 0.12, 1) })
    lamp({ at[1], at[2] - 14, at[3] + 14 }, E.mid, 1.0 * (1 - gone), 1.9)
    for s = 0, 1 do
      local pts = {}
      for j = 0, 34 do
        local v = j / 34
        local a = v * 13 + t * 26 + s * pi
        local r = U * (0.62 - v * 0.44)
        local x = lerp(-1.4, 1.0, v) * U
        pts[#pts + 1] = { at[1] + E.dx * x - E.dy * cos(a) * r, at[2] + E.dy * x + E.dx * cos(a) * r, at[3] + sin(a) * r, U * 0.09 * sin(v * pi) }
      end
      band({ kind = "band", points = pts, k = 1.1 * (1 - gone), grain = 2 })
    end
  end
  throw({ n = 90, t0 = E.hit, t1 = E.hit + 0.40, at = E.T, room = { 4, 4, 4 }, dir = { -E.dx * 0.8, -E.dy * 0.8, 0.6 }, cone = 0.55, speed = 4.2, life = 0.5, size = 0.75 })
  motes({ kind = "streak", n = 110, t0 = E.hit, t1 = E.hit + 0.40, life = 0.3, at = E.T, dir = { -E.dx, -E.dy, 0.5 }, cone = 0.6, speed = 8, drag = 3,
    fall = 1.4, size = { 0.04, 0.015 }, stretch = 1.8, k = 1.4 })
  impact({ t0 = E.hit, size = 0.8 }); impact({ t0 = E.hit + 0.40, size = 0.95, salt = 9 })
end

MOTIF.whip = function()
  blows(function(i, t0, n)
    local t, U = E.now, E.U
    local s = i % 2 == 0 and -1 or 1
    local k = out(span(t, t0 - 0.26, t0))
    local back = span(t, t0 + 0.16, t0 + 0.42)
    if t < t0 - 0.26 or back >= 1 then impact({ t0 = t0, size = 0.8, salt = i }); return end
    local from = { E.O[1] + E.dx * U * 0.5, E.O[2] + E.dy * U * 0.5, E.O[3] - 4 }
    local prev
    local wound = t > t0 and span(t, t0, t0 + 0.12) or 0
    local segs = 34
    for j = 0, segs do
      local v = j / segs * k * (1 - back)
      local p = along(min(1, v * 1.25), 34 * (1 - k * 0.55) + 10, s * 40 * (1 - k * 0.6), from, E.T)
      local wave = sin(v * 9 - t * 26) * 11 * (1 - k * 0.7) * v
      p[3] = p[3] + wave; p[2] = p[2] + wave * s
      if v > 0.8 then
        -- The end takes a turn round the target.
        local a = (v - 0.8) / 0.2 * 5.2 * wound * s + E.yaw + pi
        local r = U * 0.62
        p = { lerp(p[1], E.T[1] + cos(a) * r, wound), lerp(p[2], E.T[2] + sin(a) * r, wound), lerp(p[3], E.T[3] - 6 + (v - 0.8) * 60, wound) }
      end
      if prev then
        local dx, dy, dz = p[1] - prev[1], p[2] - prev[2], p[3] - prev[3]
        local l = sqrt(dx * dx + dy * dy + dz * dz)
        if l > 0.2 then
          local thick = U * lerp(0.13, 0.035, j / segs)
          solid({ name = "ball", at = { (p[1] + prev[1]) / 2, (p[2] + prev[2]) / 2, (p[3] + prev[3]) / 2 }, size = { l * 1.5, thick, thick },
            yaw = atan2(dy, dx), pitch = math.asin(clamp(dz / l, -1, 1)), shine = 0.7, grain = 0.5, rim = mul(E.mid, 0.7, 2.2), core = mul(E.mid, 0.10, 1) })
        end
      end
      prev = p
    end
    lamp({ prev[1], prev[2] - 16, prev[3] + 8 }, E.mid, 0.8, 1.6)
    halo(prev, U * 0.32, E.mid, 0.7 * (1 - wound))
    throw({ n = 34, t0 = t0 - 0.2, t1 = t0 + 0.05, at = from, to = E.T, room = { 5, 5, 8 }, dir = { 0, 0, 1 }, cone = 0.8, speed = 0.9, life = 0.5, size = 0.7, salt = i })
    impact({ t0 = t0, size = n > 1 and 0.65 or 0.9, salt = i })
  end)
end

MOTIF.wing = function()
  local t, U = E.now, E.U * (1.05 + 0.35 * E.power)
  local up = out(span(t, 0, E.hit * 0.5))
  local k = rush(span(t, E.hit * 0.45, E.hit))
  local shut = span(t, E.hit - 0.10, E.hit + 0.10)
  local gone = max(1 - up, span(t, E.hit + 0.10, E.hit + 0.42))
  local at = along(k, 26 * (1 - k) + 14, 0, { E.O[1], E.O[2], E.O[3] + 10 }, { E.T[1] - E.dx * U * 0.2, E.T[2] - E.dy * U * 0.2 - 10, E.T[3] })
  local beat = sin(t * 15) * 0.22 * (1 - shut)
  if gone < 1 then
    for s = -1, 1, 2 do
      energy({ name = "wing", at = { at[1] + s * 3, at[2], at[3] - U * 0.1 }, size = { U * s, U, U }, yaw = (0.35 - shut * 1.05) * s,
        pitch = 0, roll = 0.0, solid = 1, grain = 0.15, shine = 0.35, base = mix(E.skin, { 0.96, 0.98, 1.05 }, E.kit == "air" and 0.75 or 0.25),
        gone = gone, rim = mul(E.mid, 1.0, 2.2), core = mul(E.mid, 0.12 + beat * 0.2, 0.6) })
    end
    halo(at, U * 1.1, E.mid, 0.35 * up * (1 - gone)); lamp({ at[1], at[2] - 24, at[3] + 8 }, E.mid, 1.0 * (1 - gone), 2.2)
  end
  throw({ n = 80, t0 = E.hit * 0.35, t1 = E.hit, at = E.O, to = E.T, room = { U * 0.5, 8, U * 0.4 }, dir = { -E.dx, -E.dy, 0.3 }, cone = 0.6, speed = 1.2, life = 0.6, size = 0.9 })
  for s = 0, 1 do
    local fade = 1 - span(t, E.hit + 0.08, E.hit + 0.4)
    band({ kind = "blade", points = arc(E.T, U * 1.35, (0.55 + s * 0.2) * (s == 0 and 1 or -1), 0.1, 3.4, -0.3, U * 0.42), k = 1.2 * fade,
      head = -0.05 + smooth(span(t, E.hit - 0.06, E.hit + 0.10)) * 1.1, tail = -0.12 + span(t, E.hit + 0.04, E.hit + 0.36), grain = 1.3, speed = 1.5, hide = 0.2 })
  end
  impact({ t0 = E.hit, size = 1.05, burst = 90 })
end

MOTIF.slam = function()
  blows(function(i, t0, n)
    local t, U = E.now, E.U * (0.72 + 0.42 * E.power) * (n > 1 and 0.7 or 1)
    if t < t0 - 0.4 then return end
    local k = rush(span(t, t0 - 0.28, t0))
    local grow = out(span(t, t0 - 0.4, t0 - 0.22))
    local gone = max(1 - grow, span(t, t0 + 0.12, t0 + 0.42))
    local at = { E.T[1] + (i - 1) * 9, E.T[2] - 2, lerp(E.U * 4.6, U * 0.5 + 10, k) }
    if gone < 1 then
      solid({ name = E.kit == "stone" and "rock" or "slab", at = at, size = { U, U, U * (1 - 0.16 * span(t, t0, t0 + 0.05) * (1 - span(t, t0 + 0.05, t0 + 0.15))) },
        yaw = E.var + (1 - k) * 2, pitch = (1 - k) * 0.35, roll = 0, shine = 0.8, grain = 0.75, gone = gone, rim = mul(E.mid, 1.3, 2.4), core = mul(E.mid, 0.9, 1) })
      lamp({ at[1], at[2] - 20, at[3] }, E.mid, 1.2 * (1 - gone), 2)
      if t < t0 + 0.08 then
        for j = -2, 2 do
          band({ kind = "band", points = { { at[1] + j * U * 0.4, at[2], at[3] + U * 0.3, U * 0.05 }, { at[1] + j * U * 0.4, at[2], at[3] + U * 1.4, U * 0.07 },
            { at[1] + j * U * 0.4, at[2], at[3] + U * (2.6 + (j % 2)), 0 } }, k = 0.9 * k })
        end
      end
    end
    cracks(E.T[1], E.T[2], out(span(t, t0, t0 + 0.12)), (1 - span(t, E.span - 0.45, E.span)) * (t > t0 and 1 or 0), 2.0 + E.power, i)
    Stage.debris({ name = "rock2", n = 12 + 10 * E.power, now = E.now, seed = E.seed + i, at = { E.T[1], E.T[2], 4 }, room = { U * 0.5, U * 0.4, 2 }, dir = { 0, 0, 1 },
      fly = { U * 6.5, 0.6, 0.55, U * 17 }, born = { t0, t0 + 0.03, 0.95, U * 0.17 }, base = E.dust, grain = 0.8, shine = 0.1, rim = mul(E.mid, 0.3, 2) })
    impact({ t0 = t0, size = n > 1 and 0.75 or 1.15, ground = true, salt = i })
  end)
end

MOTIF.rush = function()
  blows(function(i, t0, n)
    local lead = n > 1 and 0.24 or min(0.36, E.hit * 0.8)
    local t, U = E.now, E.U * (0.62 + 0.3 * E.power)
    local k = rush(span(t, t0 - lead, t0))
    local fade = 1 - span(t, t0, t0 + 0.14)
    local side = n > 1 and (i % 2 == 0 and 30 or -30) or 0
    if t > t0 - lead and fade > 0 then
      local at = along(k, 6, side)
      energy({ name = "ball", at = at, size = { U * 1.65, U * 0.95, U * 0.95 }, yaw = E.yaw, solid = 0, rim = mul(E.mid, 1.3 * fade, 2.2), core = mul(E.mid, 0.7 * fade, 1) })
      energy({ name = "ball", at = { at[1] - E.dx * U * 0.25, at[2] - E.dy * U * 0.25, at[3] }, size = { U * 2.2, U * 1.15, U * 1.15 }, yaw = E.yaw, solid = 0,
        rim = mul(E.cold, 1.2 * fade, 2.6), core = mul(E.cold, 0.5 * fade, 1), gone = 0.52 })
      halo({ at[1] + E.dx * U, at[2] + E.dy * U, at[3] }, U * 0.9, E.hot, 0.8 * fade)
      lamp({ at[1], at[2] - 14, at[3] + 8 }, E.mid, 1.7 * fade, 2.1)
      for j = 1, 7 do
        local a = j / 7 * TAU + E.var
        local pts = {}
        for q = 0, 10 do
          local v = q / 10
          local p = along(max(0, k - (1 - v) * 0.55 * (0.6 + 0.4 * rnd(j, 2))), 6, side)
          local r = U * (0.25 + 0.75 * rnd(j, 3)) * (0.5 + 0.5 * v)
          pts[#pts + 1] = { p[1] - E.dy * cos(a) * r, p[2] + E.dx * cos(a) * r, p[3] + sin(a) * r, U * 0.09 * v }
        end
        band({ kind = "band", points = pts, k = 0.9 * fade, grain = 1.5, speed = 3 })
      end
      Stage.warp(at[1], at[2], at[3], U * 2.4, 0.5, 0.3, 0.008 * k, 0.01)
    end
    throw({ n = 90, t0 = t0 - lead, t1 = t0, at = E.O, to = E.T, room = { U * 0.4, U * 0.4, U * 0.4 }, dir = { -E.dx, -E.dy, 0.35 }, cone = 0.55, speed = 1.1, life = 0.5, size = 0.85, salt = i })
    impact({ t0 = t0, size = n > 1 and 0.75 or 1.1, salt = i })
  end)
end

MOTIF.beam = function()
  local t, U = E.now, E.U
  local from = { E.O[1] + E.dx * U * 0.75, E.O[2] + E.dy * U * 0.75, E.O[3] + 4 }
  local t0 = E.hit - 0.14
  gather(from, 0.02, t0, 1.0 + 0.5 * E.power)
  local stop = E.hit + 0.30 + 0.25 * E.power
  local on, off_ = out(span(t, t0, E.hit)), 1 - smooth(span(t, stop, stop + 0.2))
  if t > t0 and off_ > 0 then
    local w = U * (0.24 + 0.36 * E.power) * (1 + 0.08 * sin(t * 80)) * (0.25 + 0.75 * off_)
    local pts = {}
    for i = 0, 22 do
      local v = i / 22 * on
      local p = along(v, 0, 0, from, { E.T[1], E.T[2] - 4, E.T[3] })
      p[4] = w * (0.55 + 0.45 * min(1, v * 6)) * 1.5
      p[3] = p[3] + sin(v * 9 - t * 40) * w * 0.05
      pts[#pts + 1] = p
    end
    band({ kind = "beam", points = pts, k = 1.25 * off_, grain = 1.6, speed = 3.4, hide = 0.35 })
    for s = 0, 2 do
      local coil = {}
      for i = 0, 60 do
        local v = i / 60 * on
        local p, a = along(v, 0, 0, from, E.T), v * 8 - t * 20 + s * TAU / 3
        local r = w * (1.05 + 0.15 * sin(v * 9 + t * 11))
        coil[#coil + 1] = { p[1] - E.dy * cos(a) * r, p[2] + E.dx * cos(a) * r, p[3] + sin(a) * r, U * 0.055 * (0.5 + E.power) }
      end
      band({ kind = "band", points = coil, k = 0.75 * off_, grain = 2 })
    end
    for i = 0, 3 do
      local v = (t * 3.2 + i / 4) % 1
      if v < on then ring(along(v, 0, 0, from, E.T), w * (1.2 + v * 0.8), pi / 2, E.yaw + 0.65 * E.face, (1 - v) * 1.1 * off_, E.mid) end
    end
    halo(from, w * 2.6, E.mid, 0.6 * off_); halo(from, w * 1.2, E.hot, 0.8 * off_)
    halo({ E.T[1], E.T[2] - 10, E.T[3] }, w * 3.0, E.mid, 0.6 * off_ * on)
    for i = 1, 3 do local p = along(i / 3 * on, 0, 0, from, E.T); lamp({ p[1], p[2] - 10, p[3] + 10 }, E.mid, 1.25 * off_, 1.9) end
    Stage.warp(E.T[1], E.T[2], E.T[3], U * 2.4, 0.2, 0.4, 0.006, 0.022 * off_)
  end
  throw({ n = 110, t0 = t0 + 0.05, t1 = stop, at = from, to = E.T, room = { 7, 7, 7 }, dir = { E.dx, E.dy, 0.1 }, cone = 0.35, speed = 3.2, life = 0.42, size = 0.75 })
  throw({ n = 90, t0 = E.hit, t1 = stop, at = E.T, room = { 8, 8, 8 }, dir = { -E.dx * 0.3, -E.dy * 0.3, 0.6 }, cone = 0.85, speed = 3.6, life = 0.55, size = 0.9, salt = 4 })
  impact({ t0 = E.hit, size = 1.0 }); impact({ t0 = stop - 0.05, size = 1.15, salt = 8, burst = 90 })
end

MOTIF.orb = function()
  local t, U = E.now, E.U
  local from = { E.O[1] + E.dx * U * 0.6, E.O[2] + E.dy * U * 0.6, E.O[3] + U * 0.55 }
  local go = E.hit * 0.52
  gather(from, 0, go, 0.9)
  local r = U * (0.34 + 0.26 * E.power)
  local k = span(t, go, E.hit); k = k * k * (1.6 - 0.6 * k)
  if t < E.hit then
    local at = along(k, 24, E.spin * 14, from, E.T)
    local s = r * out(span(t, 0.05, go))
    solid({ name = "ball", at = at, size = s, yaw = t * 7, pitch = t * 5, base = mul(E.cold, 0.7), grain = 0.9, shine = 0.6, core = mul(E.mid, 1.25, 1), rim = mul(E.hot, 0.9, 2.0) })
    shell(at, s * 1.35, 0.9, E.mid, 0.30 + 0.1 * sin(t * 20))
    halo(at, s * 2.6, E.mid, 0.6); lamp({ at[1], at[2] - 10, at[3] + 6 }, E.mid, 1.7, 2.2)
    for i = 0, 2 do ring(at, s * (1.5 + i * 0.18), t * 6 + i * 1.1, t * 4 + i * 2.1, 0.8, E.hot, 0.55) end
    if k > 0 then
      local pts = {}
      for i = 0, 18 do local p = along(max(0, k - (1 - i / 18) * 0.45), 24, E.spin * 14, from, E.T); p[4] = s * 0.95 * i / 18; pts[#pts + 1] = p end
      band({ kind = "beam", points = pts, k = 0.6, grain = 1, speed = 2 })
    end
    Stage.warp(at[1], at[2], at[3], s * 3.4, 0.4, 0.2, 0.010, 0.006)
  end
  throw({ n = 110, t0 = go, t1 = E.hit, at = from, to = E.T, room = { r * 0.5, r * 0.5, r * 0.5 + 10 }, dir = { -E.dx, -E.dy, 0.2 }, cone = 0.7, speed = 0.9, life = 0.5, size = 0.85 })
  throw({ n = 70, t0 = E.hit, t1 = E.hit + 0.10, at = E.T, room = { r, r, r }, axis = E.T, swirl = 5 * E.spin, dir = { 0, 0, 1 }, speed = 2.8, life = 0.9, size = 1.1, salt = 7 })
  impact({ t0 = E.hit, size = 1.3, burst = 110 })
end

MOTIF.pulse = function()
  local t, U = E.now, E.U
  local from = { E.O[1] + E.dx * U * 0.5, E.O[2] + E.dy * U * 0.5, E.O[3] + 4 }
  gather(from, 0, E.hit * 0.4, 0.8)
  local n = 5 + floor(E.power * 3)
  for i = 0, n - 1 do
    local t0 = E.hit * 0.36 + i * 0.055
    local k = span(t, t0, t0 + E.hit * 0.62)
    if k > 0 and k < 1 then
      local at = along(k, 0, 0, from, { E.T[1] + E.dx * U * 0.5, E.T[2] + E.dy * U * 0.5, E.T[3] })
      local size = U * lerp(0.25, 1.15 + 0.35 * E.power, k)
      local a = sin(k * pi) ^ 0.5
      ring(at, size, pi / 2 + sin(t * 9 + i) * 0.08, E.yaw + 0.65 * E.face, 1.5 * a, i % 2 == 0 and E.mid or E.hot, 1.6)
      energy({ name = "ball", at = at, size = { size * 0.22, size, size }, yaw = E.yaw + 0.65 * E.face, solid = 0, rim = mul(E.mid, 0.6 * a, 2.6), core = mul(E.cold, 0.28 * a, 1), gone = 0.2 })
      Stage.warp(at[1], at[2], at[3], size * 1.5, 0.62, 0.16, 0.013 * a, 0)
      if i % 2 == 0 then lamp({ at[1], at[2] - 10, at[3] }, E.mid, 0.9 * a, 2) end
    end
  end
  throw({ n = 90, t0 = E.hit * 0.4, t1 = E.hit, at = from, to = E.T, room = { 12, 12, 12 }, dir = { E.dx, E.dy, 0.1 }, cone = 0.4, speed = 2.5, life = 0.45, size = 0.8 })
  impact({ t0 = E.hit, size = 1.0 })
  impact({ t0 = E.hit + 0.12, size = 0.8, salt = 5, soft = true })
end

MOTIF.stream = function()
  local t, U = E.now, E.U
  local from = { E.O[1] + E.dx * U * 0.65, E.O[2] + E.dy * U * 0.65, E.O[3] + 6 }
  local t0, stop = E.hit * 0.42, E.hit + 0.28 + 0.2 * E.power
  gather(from, 0, t0, 0.6)
  local w = 0.8 + 0.7 * E.power
  local fly = E.hit - t0
  local to = { E.T[1] + E.dx * 6, E.T[2] + E.dy * 6, E.T[3] }
  local function jet(kind, n, size, room, life, p)
    p = p or {}
    Stage.dots({ n = n, kind = kind, now = t, seed = E.seed + (p.salt or 0), born = { t0, stop, life or fly, 0.25 }, from = from, room = { 3, 3, 3 },
      dir = { E.dx, E.dy, 0.15 }, fly = { U * room * 2.4, 0.8, 0.75, 1.2 }, aim = to, force = { p.g or 0, 0, 1, U * 0.16 * room }, axis = to,
      size = { size[1] * U * w, size[2] * U * w, 0.4, p.stretch or 0 }, hot = p.hot or mul(E.hot, 1, p.hide), mid = p.mid or mul(E.mid, 1, p.hide),
      cold = p.cold or mul(E.cold, 1, p.hide), up = p.up })
  end
  if E.kit == "fire" or E.kit == "drake" or E.kit == "murk" then
    jet("puff", 150, { 0.16, 0.95 }, 0.9, fly * 1.15, { hide = E.kit == "murk" and 0.75 or 0.25, up = { 0, 0, 0, 0.55 }, salt = 1,
      cold = E.kit ~= "murk" and mul(E.mid, 0.55, 0.3) or nil })
    jet("puff", 90, { 0.10, 0.48 }, 0.4, fly, { up = { 0, 0, 0, 0.4 }, salt = 2, cold = mul(E.mid, 1, 0.1) })
    jet("streak", 90, { 0.05, 0.03 }, 1.1, fly, { stretch = 1.6, salt = 3 })
  elseif E.kit == "water" or E.kit == "venom" then
    local pts = {}
    local on, off_ = span(t, t0, E.hit), span(t, stop, stop + 0.18)
    for i = 0, 26 do
      local v = lerp(off_, on, i / 26)
      local p = along(v, 8, 0, from, to); p[4] = U * (0.16 + 0.24 * v) * w * (0.85 + 0.2 * sin(v * 20 - t * 45)); pts[#pts + 1] = p
    end
    if on > off_ then band({ kind = "beam", points = pts, k = 0.8, grain = 2.4, speed = 4, hide = 0.75, hot = mix(E.hot, WHITE, 0.3) }) end
    jet("drop", 260, { 0.06, 0.10 }, 0.75, fly, { hide = 1, salt = 1, g = U * 2 })
    jet("puff", 60, { 0.12, 0.65 }, 0.7, fly * 1.1, { salt = 2, hot = { 0.9, 1.0, 1.1, 0.3 }, mid = mul(mix(E.mid, WHITE, 0.4), 0.5, 0.3), cold = mul(mix(E.mid, WHITE, 0.4), 0.4, 0.25), up = { 0.2, 0.2, 0.2, 0.7 } })
    jet("streak", 110, { 0.035, 0.02 }, 0.9, fly, { stretch = 1.6, salt = 3 })
  else
    jet("puff", 90, { 0.14, 0.85 }, 0.85, fly * 1.1, { hide = 0.35, up = mul(E.mid, 0.2, 0.7), salt = 1, hot = mul(E.mid, 0.6, 0.35), mid = mul(E.mid, 0.45, 0.35), cold = mul(E.cold, 0.6, 0.3) })
    jet("streak", 160, { 0.045, 0.02 }, 0.9, fly, { stretch = 2, salt = 2 })
    throw({ n = 200, t0 = t0, t1 = stop, at = from, room = { 3, 3, 3 }, dir = { E.dx, E.dy, 0.1 }, cone = 0.6, speed = 2.0, life = fly * 1.3, aim = to, draw = 1, fall = 0, size = 1.0, salt = 3 })
  end
  local live = span(t, t0, E.hit) * (1 - span(t, stop, stop + 0.2))
  for i = 1, 3 do local p = along(i / 3 * span(t, t0, E.hit), 0, 0, from, to); lamp({ p[1], p[2] - 8, p[3] + 12 }, E.mid, (1.0 + 0.2 * sin(t * 37 + i)) * live, 1.8) end
  Stage.warp(E.T[1], E.T[2], E.T[3] + 10, U * 2.2, 0.3, 0.4, 0, (E.kit == "fire" and 0.035 or 0.014) * live)
  throw({ n = 130, t0 = E.hit - 0.02, t1 = stop + 0.05, at = E.T, room = { U * 0.3, U * 0.2, U * 0.3 }, dir = { E.dx * 0.4, E.dy * 0.4, 0.7 }, cone = 0.7, speed = 2.6, life = 0.65, size = 1.15, salt = 6 })
  impact({ t0 = E.hit, size = 0.95 })
end

-- A jagged way down (or across), and its branches.
local function jag(a, b, rough, salt, n, wide)
  local pts = {}
  for i = 0, n do
    local v = i / n
    local e = sin(v * pi) ^ 0.5
    local j = rough * e
    pts[#pts + 1] = { lerp(a[1], b[1], v) + (rnd(i, salt) - 0.5) * 2 * j + (rnd(floor(i / 4), salt + 5) - 0.5) * 2 * j,
      lerp(a[2], b[2], v) + (rnd(i, salt + 1) - 0.5) * 1.2 * j, lerp(a[3], b[3], v) + (rnd(i, salt + 2) - 0.5) * 1.2 * j, wide }
  end
  return pts
end

MOTIF.bolt = function()
  local t, U = E.now, E.U
  local n = max(E.strikes, 1 + floor(E.power * 3))
  local high = U * 4.7
  local gloom = smooth(span(t, 0, E.hit * 0.7)) * (1 - span(t, E.hit + 0.35, E.hit + 0.7))
  cloud({ n = 46, t0 = -0.35, t1 = E.hit * 0.4, life = E.hit + 0.95, at = { E.T[1], E.T[2] + 12, high }, room = { U * 2.6, U * 0.9, U * 0.35 }, dir = { E.dx, 0, 0 }, cone = 0.7,
    speed = 0.25, drag = 0.6, size = { 0.7, 1.35 }, c = { 0.30, 0.32, 0.42 }, k = 0.35, up = 0.55, hide = 0.92 * 1, erode = 0.35 })
  local fire = 0
  for i = 1, n do
    local t0 = E.hit + (i - 1) * (E.strikes > 1 and 0.17 or 0.11)
    local a = t - t0
    if a > -0.02 and a < 0.34 then
      local flick = (a < 0.05 and 1) or (floor(a * 60) % 3 ~= 0 and (1 - a / 0.34) ^ 1.5) or 0.15
      fire = max(fire, flick)
      local foot = { E.T[1] + (i > 1 and (rnd(i, 7) - 0.5) * U * 1.1 or 0), E.T[2] - 4, 2 }
      local top = { E.T[1] + (rnd(i, 8) - 0.5) * U * 2.4, E.T[2] + 8, high }
      local shape = i * 20 + floor(max(0, a) * 24)
      local main = jag(top, foot, U * 0.36, shape, 26, U * (0.24 + 0.22 * E.power))
      band({ kind = "bolt", points = main, k = 2.2 * flick })
      for b = 1, 4 do
        local p = main[4 + floor(rnd(b, shape) * 18)]
        band({ kind = "bolt", points = jag(p, { p[1] + (rnd(b, shape + 3) - 0.5) * U * 2.6, p[2] - 8, max(2, p[3] - U * (0.7 + rnd(b, shape + 4)))},
          U * 0.22, shape + b * 7, 10, U * 0.13), k = 1.5 * flick })
      end
      halo({ foot[1], foot[2], 12 }, U * 1.5, E.mid, 0.9 * flick); halo({ top[1], top[2], high }, U * 2.0, E.mid, 0.6 * flick)
      lamp({ foot[1], foot[2] - 16, 22 }, mix(E.mid, E.hot, 0.5), 3.0 * flick, 3.2)
      lamp({ top[1], top[2], high * 0.75 }, E.mid, 1.4 * flick, 3)
      if i == 1 and a < 0.05 then Stage.flash(0.06 + 0.10 * E.power) end
    end
    impact({ t0 = t0, size = i == 1 and 1.1 or 0.7, salt = i, ground = i == 1 })
    -- What is left runs over the target.
    for b = 1, 4 do
      local at0 = t0 + 0.05 + b * 0.07
      if t > at0 and t < at0 + 0.10 then
        local a1, a2 = rnd(b, i) * TAU, rnd(b, i + 9) * TAU
        band({ kind = "bolt", points = jag({ E.T[1] + cos(a1) * U * 0.8, E.T[2] + sin(a1) * U * 0.6, 4 + rnd(b, 3) * U * 0.5 },
          { E.T[1] + cos(a2) * U * 0.7, E.T[2] + sin(a2) * U * 0.6, U * (0.6 + rnd(b, 4) * 0.7) }, U * 0.2, b * 31 + floor(t * 30), 9, U * 0.12), k = 1.6 })
      end
    end
  end
  Stage.mood(gloom * (0.35 + 0.25 * E.power) * (1 - fire * 0.7), { 0.30, 0.32, 0.48 })
  Stage.decal({ kind = "pool", x = E.T[1], y = E.T[2], wide = U * 1.7, reach = 0.4 + 0.5 * span(t, E.hit, E.hit + 0.15), k = (t > E.hit and 1 or 0) * (1 - span(t, E.hit + 0.3, E.hit + 0.8)) * 0.8,
    hot = E.hot, mid = mul(E.mid, 0.6), cold = { 0, 0, 0, 0.35 }, now = t, seed = E.seed })
end

MOTIF.storm = function()
  local t, U = E.now, E.U
  local stop = E.hit + 0.30 + 0.25 * E.power
  local k = smooth(span(t, 0, E.hit * 0.75))
  local fade = k * (1 - smooth(span(t, stop, stop + 0.4)))
  local at = { lerp(E.O[1], E.T[1], smooth(span(t, 0, E.hit * 0.9)) * 0.75 + 0.25), lerp(E.O[2], E.T[2], smooth(span(t, 0, E.hit * 0.9)) * 0.75 + 0.25), 0 }
  local tall, top = U * (3.0 + E.power * 1.4), U * (1.0 + 0.55 * E.power)
  local body = mix(E.mid, { 0.9, 1.0, 1.1 }, (E.kit == "air" or E.kit == "ice") and 0.55 or 0.1)
  local function skin(r, a, twist, now)
    Stage.funnel({ at = at, foot = U * 0.30 * r, top = top * r, tall = tall, lean = U * 0.22, now = now, twist = twist, fade = fade * a,
      hot = mul(E.hot, 0.55), mid = mul(body, 0.62), cold = mul(E.cold, 0.7, 0.62) })
  end
  skin(1.25, 0.6, 1.2, t * 1.7 * E.spin); skin(0.95, 0.9, 1.9, t * 2.3 * E.spin); skin(0.6, 1, 2.6, t * 3.1 * E.spin)
  for i = 1, 5 do
    local pts, a0, h0 = {}, rnd(i, 1) * TAU, rnd(i, 2) * 0.7
    for j = 0, 22 do
      local v = j / 22
      local h = clamp(h0 + v * 0.30, 0, 1)
      local a = a0 + (v * 4.2 + t * (9 + i)) * E.spin
      local r = lerp(U * 0.3, top, h ^ 1.35) * 1.22
      pts[#pts + 1] = { at[1] + cos(a) * r, at[2] + sin(a) * r, h * tall, U * 0.10 * sin(v * pi) }
    end
    band({ kind = "band", points = pts, k = 0.8 * fade, grain = 2, speed = 2 })
  end
  throw({ n = 260, t0 = 0, t1 = stop, at = { at[1], at[2], 4 }, to = { at[1], at[2], tall * 0.8 }, room = { top * 0.9, top * 0.9, 6 }, axis = at, swirl = 9 * E.spin,
    dir = { 0, 0, 1 }, cone = 0.3, speed = 1.0, life = 0.7, size = 1.0, fall = 0 })
  cloud({ n = 40, t0 = E.hit * 0.2, t1 = stop, life = 0.7, at = { at[1], at[2], 3 }, room = { U * 0.7, U * 0.6, 2 }, dir = { 0, 0, 0.3 }, speed = 1.6, axis = at, swirl = 5 * E.spin,
    size = { 0.3, 0.9 }, c = E.dust, k = 0.2, up = 0.5, hide = 0.55, salt = 3 })
  Stage.debris({ name = E.kit == "ice" and "crystal" or "rock2", n = 14, now = t, seed = E.seed, at = { at[1], at[2], 6 }, room = { U * 0.8, U * 0.8, U }, dir = { 0, 0, 1 },
    fly = { U * 3, 0.5, 0.3, 0 }, born = { E.hit * 0.4, stop, 0.8, U * 0.13 }, float = true, base = E.kit == "ice" and E.skin or E.dust, grain = 0.5, shine = 0.6 })
  Stage.mood(0.35 * fade, { 0.42, 0.46, 0.58 })
  lamp({ at[1], at[2] - U, U }, E.mid, 0.9 * fade, 2.4)
  Stage.warp(at[1], at[2], tall * 0.45, U * 2.6, 0.5, 0.4, 0.006 * fade, 0.018 * fade)
  impact({ t0 = E.hit, size = 0.95 }); impact({ t0 = stop - 0.08, size = 0.95, salt = 5 })
end

MOTIF.fall = function()
  local t, U = E.now, E.U
  local n = E.strikes > 1 and E.strikes + 1 or (3 + floor(E.power * 4))
  local ice, star = E.kit == "ice", E.kit == "charm" or E.kit == "mind" or E.kit == "spark"
  for i = 1, n do
    local main = i == 1
    local t0 = main and E.hit or E.hit - 0.14 + (i / n) * 0.46
    local lead = 0.40
    local foot = main and { E.T[1], E.T[2], 8 } or { E.T[1] + (rnd(i, 1) - 0.5) * U * 3.4, E.T[2] + (rnd(i, 2) - 0.45) * U * 1.8, 4 }
    local top = { foot[1] - E.face * U * (2.2 + rnd(i, 3)), foot[2] + U * 0.6, U * 6 }
    local size = U * (main and 0.52 + 0.30 * E.power or 0.20 + rnd(i, 4) * 0.20)
    local k = span(t, t0 - lead, t0)
    if k > 0 and k < 1 then
      local at = { lerp(top[1], foot[1], k), lerp(top[2], foot[2], k), lerp(top[3], foot[3], k) }
      solid({ name = ice and "crystal" or (i % 2 == 0 and "rock2" or "rock"), at = at, size = size * (ice and 1.6 or 1), yaw = t * 6 + i, pitch = ice and 2.4 or t * 5, roll = i,
        base = (E.kit == "stone" or E.kit == "fire") and mul(E.dust, 0.8) or E.skin, grain = 0.9, shine = ice and 1.4 or 0.3, core = mul(E.mid, star and 1.3 or 0.85, 1), rim = mul(E.mid, 1.2, 2.0) })
      halo(at, size * 2.4, E.mid, 0.6); if i <= 3 then lamp({ at[1], at[2] - 8, max(at[3], 14) }, E.mid, 1.3 * k, 2.2) end
      local pts = {}
      for j = 0, 12 do local v = max(0, k - (1 - j / 12) * 0.42); pts[#pts + 1] = { lerp(top[1], foot[1], v), lerp(top[2], foot[2], v), lerp(top[3], foot[3], v), size * 1.15 * (j / 12) ^ 0.7 } end
      band({ kind = "beam", points = pts, k = 0.9, grain = 1.2, speed = -3, hide = 0.2 })
    end
    throw({ n = main and 90 or 34, t0 = t0 - lead, t1 = t0, at = top, to = foot, room = { size * 0.3, size * 0.3, size * 0.3 }, dir = { -E.face * 0.4, 0, 1 }, cone = 0.4, speed = 0.8,
      life = 0.5, size = main and 0.95 or 0.6, salt = i, fall = 0.3 })
    if t > t0 then
      cracks(foot[1], foot[2], out(span(t, t0, t0 + 0.1)), 1 - span(t, E.span - 0.4, E.span), main and 1.9 + E.power or 0.9, i)
      Stage.debris({ name = ice and "splinter" or "rock2", n = main and 18 or 6, now = t, seed = E.seed + i, at = foot, room = { size * 0.6, size * 0.6, 2 }, dir = { 0, 0, 1 },
        fly = { U * 5.5, 0.6, 0.55, U * 15 }, born = { t0, t0 + 0.02, 0.8, size * 0.30 }, base = E.kit == "ice" and E.skin or E.dust, grain = 0.8, shine = ice and 1.2 or 0.1,
        core = mul(E.mid, 0.4, 1), rim = mul(E.mid, 0.5, 2) })
    end
    impact({ t0 = t0, at = { foot[1], foot[2], main and E.T[3] or 8 }, size = main and 1.25 or 0.5, salt = i, ground = main, burst = main and 80 or 24 })
  end
  Stage.mood(0.45 * span(t, 0, 0.25) * (1 - span(t, E.hit + 0.35, E.hit + 0.8)) * (0.5 + E.power * 0.5), { 0.40, 0.36, 0.46 })
end

MOTIF.pillar = function()
  local t, U = E.now, E.U
  local stop = E.hit + 0.35 + 0.2 * E.power
  local warn = smooth(span(t, 0, E.hit * 0.8)) * (1 - span(t, stop, stop + 0.35))
  Stage.decal({ kind = "sigil", x = E.T[1], y = E.T[2], wide = U * 1.5, reach = 0.4 + 0.6 * warn, k = warn * 0.8 * (1 - span(t, E.hit, E.hit + 0.2)), count = 6, now = t, hot = E.hot, mid = E.mid })
  cracks(E.T[1], E.T[2], warn, warn, 1.7 + 0.6 * E.power)
  motes({ n = 60, t0 = 0.05, t1 = E.hit, life = 0.45, at = { E.T[1], E.T[2], 2 }, room = { U * 0.9, U * 0.7, 1 }, dir = { 0, 0, 1 }, cone = 0.15, speed = 1.8, size = { 0.06, 0.02 } })
  lamp({ E.T[1], E.T[2] - 8, 10 }, E.mid, 1.1 * warn, 1.8)
  local up = out(span(t, E.hit - 0.05, E.hit + 0.14))
  local fade = 1 - smooth(span(t, stop, stop + 0.28))
  if up > 0 and fade > 0 then
    local tall = U * (3.4 + 1.5 * E.power) * up
    for i = 0, 2 do
      Stage.funnel({ at = { E.T[1], E.T[2], 0 }, foot = U * (0.72 - i * 0.2), top = U * (0.95 - i * 0.24) * (0.6 + 0.4 * up), tall = tall * (1 - i * 0.05), now = t * (2.2 + i) * E.spin, twist = 0.7,
        fade = fade * (0.7 + i * 0.15), hot = mul(E.hot, 0.8), mid = mul(E.mid, 0.9), cold = mul(E.cold, 1.0, 0.45) })
    end
    band({ kind = "beam", points = { { E.T[1], E.T[2], 0, U * 0.75 }, { E.T[1], E.T[2], tall * 0.5, U * 0.6 }, { E.T[1], E.T[2], tall, U * 0.35 } }, k = 0.65 * fade, grain = 0.8, speed = 3.5 })
    lamp({ E.T[1], E.T[2] - 14, U }, E.mid, 2.4 * fade * up, 3); lamp({ E.T[1], E.T[2], tall }, E.mid, 1.0 * fade, 2.6)
    Stage.warp(E.T[1], E.T[2], tall * 0.5, U * 2.4, 0.4, 0.4, 0, 0.03 * fade)
  end
  throw({ n = 300, t0 = E.hit - 0.05, t1 = stop, at = { E.T[1], E.T[2], 2 }, room = { U * 0.45, U * 0.35, 2 }, dir = { 0, 0, 1 }, cone = 0.13, speed = 7.5, drag = 1.6, life = 0.62, size = 1.35, axis = E.T, swirl = 3 * E.spin })
  Stage.debris({ name = "rock2", n = 14, now = t, seed = E.seed, at = { E.T[1], E.T[2], 3 }, room = { U * 0.4, U * 0.4, 2 }, dir = { 0, 0, 1 }, fly = { U * 8, 0.5, 0.3, U * 16 },
    born = { E.hit - 0.03, E.hit + 0.15, 0.95, U * 0.15 }, base = E.dust, grain = 0.8, core = mul(E.mid, 0.4, 1) })
  impact({ t0 = E.hit, size = 1.1, ground = true })
end

MOTIF.darts = function()
  local t, U = E.now, E.U
  local n = 7 + floor(E.power * 6) + (E.strikes - 1) * 3
  for i = 1, n do
    local t0 = E.hit + ((i - 1) / n - 0.35) * (0.34 + 0.12 * E.strikes)
    local lead = 0.34
    local k = span(t, t0 - lead, t0); k = k * k * (1.5 - 0.5 * k)
    local a = rnd(i, 1) * TAU
    local from = { E.O[1] + cos(a) * U * 0.9, E.O[2] + sin(a) * U * 0.7, E.O[3] + U * (0.4 + rnd(i, 2) * 0.9) }
    local to = { E.T[1] + (rnd(i, 3) - 0.5) * U * 0.6, E.T[2] - 6, E.T[3] + (rnd(i, 4) - 0.5) * U * 0.7 }
    local bow, side = U * (0.2 + rnd(i, 5) * 0.6), (rnd(i, 6) - 0.5) * U * 1.3
    local wait = span(t, t0 - lead - 0.18, t0 - lead)
    if wait > 0 and k < 1 then
      local p, q = along(k, bow, side, from, to), along(min(1, k + 0.03), bow, side, from, to)
      if k > 0.96 then q = { to[1] + (to[1] - p[1]) * 0.1, to[2], to[3] } end
      local dx, dy, dz = q[1] - p[1], q[2] - p[2], q[3] - p[3]
      local l = sqrt(dx * dx + dy * dy + dz * dz) + 1e-6
      energy({ name = "splinter", at = p, size = U * (0.46 + 0.18 * E.power) * wait, yaw = atan2(dy, dx), pitch = math.asin(clamp(dz / l, -1, 1)), roll = t * 12, solid = 1, shine = 1.2, grain = 0.2,
        core = mul(E.mid, 0.45, 0.5), rim = mul(E.mid, 1.3, 1.6) })
      if i <= 4 then lamp(p, E.mid, 0.6 * wait, 1.4) end
      if k > 0.02 then
        local pts = {}
        for j = 0, 10 do local v = along(max(0, k - (1 - j / 10) * 0.35), bow, side, from, to); v[4] = U * 0.085 * j / 10; pts[#pts + 1] = v end
        band({ kind = "band", points = pts, k = 1.0 })
      end
    end
    local h = t - t0
    if h > 0 and h < 0.4 then
      halo(to, U * (0.35 + h), E.hot, 0.9 * (1 - span(h, 0, 0.16)))
      throw({ n = 16, t0 = t0, at = to, dir = { -E.dx * 0.5, -E.dy * 0.5, 0.5 }, cone = 0.7, speed = 2.8, life = 0.45, size = 0.65, salt = i })
    end
  end
  impact({ t0 = E.hit, size = 0.75, burst = 30 })
end

MOTIF.quake = function()
  local t, U = E.now, E.U
  local pre = span(t, 0.05, E.hit)
  local open = pre * 0.35 + out(span(t, E.hit, E.hit + 0.18)) * 0.65
  local close = 1 - span(t, E.span - 0.45, E.span)
  cracks(E.T[1], E.T[2], open, close, 5.2 + 1.5 * E.power)
  local late = t - E.hit
  for i = 0, 2 do local v = span(late, i * 0.12, 0.55 + i * 0.12); if v > 0 and v < 1 then groundRing(E.T[1], E.T[2], 0.06 + out(v) * 0.9, 1.1 * (1 - v), 5.5) end end
  local n = 9 + floor(E.power * 7)
  for i = 1, n do
    local a = i / n * TAU + rnd(i, 1) * 0.5
    local d = U * (0.9 + rnd(i, 2) * 1.7)
    local t0 = E.hit + 0.02 + d / U * 0.045
    local k = out(span(t, t0, t0 + 0.10)) * (1 - smooth(span(t, E.span - 0.42, E.span - 0.08)))
    if k > 0 then
      local size = U * (0.55 + rnd(i, 3) * 0.75) * (0.7 + E.power * 0.5)
      solid({ name = "crystal", at = { E.T[1] + cos(a) * d, E.T[2] + sin(a) * d * 0.8, -size * (1 - k) }, size = { size * 1.25, size * 1.25, size }, yaw = a, pitch = 0.32, roll = rnd(i, 4),
        base = mul(E.dust, 0.85), grain = 1.0, shine = 0.15, core = mul(E.mid, 0.30, 1), rim = mul(E.mid, 0.35, 3) })
    end
  end
  Stage.debris({ name = "rock", n = 34, now = t, seed = E.seed, at = { E.T[1], E.T[2], 2 }, room = { U * 2.0, U * 1.5, 1 }, dir = { 0, 0, 1 }, fly = { U * 7.5, 0.7, 0.25, U * 16 },
    born = { E.hit, E.hit + 0.16, 1.0, U * 0.24 }, base = E.dust, grain = 0.9, shine = 0.1, rim = mul(E.mid, 0.3, 2) })
  Stage.debris({ name = "rock2", n = 20, now = t, seed = E.seed + 3, at = { E.T[1], E.T[2], 2 }, room = { U * 1.6, U * 1.2, 1 }, dir = { 0, 0, 1 }, fly = { U * 1.2, 0.5, 0.2, 0 },
    born = { 0.05, E.hit * 0.6, 0.7, U * 0.10 }, float = true, base = E.dust, grain = 0.9, shine = 0.1 })
  cloud({ n = 80, t0 = E.hit, t1 = E.hit + 0.2, life = 1.05, at = { E.T[1], E.T[2], 2 }, room = { U * 2.2, U * 1.4, 2 }, dir = { 0, 0, 0.7 }, cone = 0.7, speed = 2.2, size = { 0.4, 1.15 },
    c = E.dust, k = 0.2, up = 0.6, hide = 0.7 })
  lamp({ E.T[1], E.T[2] - 6, 8 }, E.mid, 1.4 * open * close * (t > E.hit and 1.5 - span(late, 0, 0.6) or 1), 3)
  impact({ t0 = E.hit, at = { E.T[1], E.T[2], 12 }, size = 1.2, ground = true })
end

MOTIF.tide = function()
  local t, U = E.now, E.U
  local k = span(t, 0, E.hit)
  local go = k < 1 and k * k * (1.35 - 0.35 * k) or 1 + span(t, E.hit, E.hit + 0.6) * 0.42
  local reach = E.dist + U * 2.6
  local base = { E.O[1] - E.dx * U * 2.4 + E.dx * reach * go, E.O[2] - E.dy * U * 2.4 + E.dy * reach * go - 6, 0 }
  local after = span(t, E.hit + 0.05, E.hit + 0.6)
  local tall = U * (2.3 + 1.0 * E.power) * smooth(span(t, 0, E.hit * 0.6)) * (1 - after * 0.8)
  local fade = min(1, span(t, 0, 0.12)) * (1 - span(t, E.hit + 0.28, E.hit + 0.68))
  local curl = clamp(span(t, E.hit * 0.45, E.hit * 1.1) + after * 0.3, 0, 1)
  Stage.wave({ at = base, dx = E.dx, dy = E.dy, tall = tall, wide = U * (2.5 + E.power), curl = curl, now = t, fade = fade, seed = E.var, hot = E.hot, mid = { 0.10, 0.52, 0.92 }, cold = { 0.03, 0.20, 0.62 } })
  local lip = { base[1] + E.dx * tall * 0.62, base[2] + E.dy * tall * 0.62, tall * 0.80 }
  local wide = U * 2.0
  Stage.dots({ n = 230, kind = "drop", now = t, seed = E.seed, born = { E.hit * 0.3, E.hit + 0.35, 0.5, 0.4 }, from = { lip[1] - E.dy * wide, lip[2] + E.dx * wide, lip[3] },
    to = { lip[1] + E.dy * wide, lip[2] - E.dx * wide, lip[3] }, room = { 6, 6, 8 }, dir = { E.dx, E.dy, 0.5 }, fly = { U * 2.6, 0.7, 0.45, 0.5 }, force = { U * 7, 0, 0, 0 },
    size = { U * 0.085, U * 0.05, 0.6, 0 }, hot = { 0.8, 1.1, 1.3, 1 }, mid = mul(E.mid, 0.7, 1), cold = mul(E.mid, 0.5, 1) })
  cloud({ n = 90, t0 = E.hit * 0.35, t1 = E.hit + 0.35, life = 0.5, at = { lip[1] - E.dy * wide, lip[2] + E.dx * wide, lip[3] }, to = { lip[1] + E.dy * wide, lip[2] - E.dx * wide, lip[3] * 0.9 }, room = { 8, 8, 8 },
    dir = { E.dx, E.dy, 0.2 }, cone = 0.5, speed = 1.3, size = { 0.18, 0.62 }, c = { 0.85, 0.95, 1.05 }, k = 0.45, up = 0.5, hide = 0.6, erode = 0.8 })
  cloud({ n = 70, t0 = E.hit * 0.2, t1 = E.hit + 0.35, life = 0.6, at = { base[1] + E.dx * tall * 0.5 - E.dy * wide, base[2] + E.dx * wide, 4 }, to = { base[1] + E.dx * tall * 0.5 + E.dy * wide, base[2] - E.dx * wide, 4 }, room = { 9, 7, 3 },
    dir = { E.dx, E.dy, 0.3 }, cone = 0.5, speed = 1.2, size = { 0.25, 0.8 }, c = { 0.85, 0.95, 1.05 }, k = 0.45, up = 0.5, hide = 0.6, salt = 4, erode = 0.8 })
  Stage.decal({ kind = "ripple", x = E.T[1], y = E.T[2], wide = U * 3.2, reach = 1, count = 4, now = t, k = span(t, E.hit, E.hit + 0.2) * (1 - span(t, E.span - 0.5, E.span)) * 0.6, hot = E.hot, mid = mul(E.mid, 0.5), cold = { 0, 0, 0, 0.1 } })
  Stage.mood(0.22 * fade, { 0.45, 0.60, 0.85 }); lamp({ lip[1], lip[2] - 20, lip[3] }, { 0.5, 0.9, 1.3 }, 0.9 * fade, 3)
  Stage.warp(E.T[1], E.T[2], U, U * 2.6, 0.3, 0.5, 0, 0.02 * span(t, E.hit, E.hit + 0.1) * (1 - span(t, E.hit + 0.3, E.hit + 0.7)))
  throw({ n = 170, t0 = E.hit, t1 = E.hit + 0.12, at = { E.T[1], E.T[2], 8 }, room = { U * 0.7, U * 0.5, 4 }, dir = { E.dx * 0.3, E.dy * 0.3, 1 }, cone = 0.35, speed = 5.5, life = 0.8, size = 1.2 })
  impact({ t0 = E.hit, size = 1.1, soft = true })
end

MOTIF.bloom = function()
  local t, U = E.now, E.U
  local k = span(t, 0, E.hit)
  local stop = E.hit + 0.15
  local c = E.T
  Stage.dots({ n = 320, kind = "leaf", now = t, seed = E.seed, born = { 0, E.hit * 0.75, E.hit * 0.75, 0.2 }, from = { c[1], c[2], 6 }, to = { c[1], c[2], U * 2.0 }, room = { U * 2.6, U * 2.2, U * 0.5 },
    dir = { 0, 0, 1 }, axis = c, aim = c, fly = { U * 0.5, 0.5, 1, 1 }, force = { 0, 6.5 * E.spin, 0.8, U * 0.1 }, size = { U * 0.15, U * 0.12, 0.4, 0 },
    hot = mul(E.skin, 1.1, 1), mid = mul(E.skin, 1.0, 1), cold = mul(E.skin, 0.85, 1) })
  for i = 1, 6 do
    local pts, a0 = {}, i / 6 * TAU
    for j = 0, 20 do
      local v = j / 20
      local r = U * lerp(2.3, 0.35, smooth(k)) * (0.8 + v * 0.3)
      local a = a0 + (v * 1.7 + t * 6.5) * E.spin
      pts[#pts + 1] = { c[1] + cos(a) * r, c[2] + sin(a) * r, U * (0.25 + i * 0.22) + v * 10, U * 0.08 * sin(v * pi) }
    end
    band({ kind = "band", points = pts, k = 0.8 * sin(k * pi) ^ 0.5, grain = 2 })
  end
  -- It opens: petals of light laid round the target.
  local open, fade = out(span(t, E.hit - 0.04, E.hit + 0.22)), 1 - smooth(span(t, E.hit + 0.35, E.hit + 0.75))
  if open > 0 and fade > 0 then
    for ringN = 0, 1 do
      local n = 7 - ringN
      for i = 1, n do
        local a = (i + ringN * 0.5) / n * TAU + E.var + t * 0.4 * E.spin
        local lift = lerp(1.35, 0.30 + ringN * 0.45, open)
        local r = U * 0.25
        energy({ name = "ball", at = { c[1] + cos(a) * (r + U * (0.62 - ringN * 0.2) * cos(lift)), c[2] + sin(a) * (r + U * (0.62 - ringN * 0.2) * cos(lift)), 5 + U * 0.62 * sin(lift) },
          size = { U * (0.72 - ringN * 0.16) * open, U * 0.32, U * 0.045 }, yaw = a, pitch = lift, solid = 1, grain = 0.35, shine = 0.5,
          gone = 1 - fade, core = mul(E.mid, 0.25, 0.6), rim = mul(E.hot, 0.7, 2.0) })
      end
    end
    lamp({ c[1], c[2] - 8, 22 }, E.mid, 1.6 * open * fade, 2.4)
  end
  throw({ n = 170, t0 = E.hit, t1 = stop, at = c, room = { U * 0.3, U * 0.3, U * 0.3 }, axis = c, swirl = 3 * E.spin, dir = { 0, 0, 1 }, cone = 0.75, speed = 3.6, life = 1.0, size = 1.15, salt = 2 })
  lamp({ c[1], c[2] - 20, U }, E.mid, 0.8 * k * (1 - span(t, E.hit, E.hit + 0.1)), 2.2)
  impact({ t0 = E.hit, size = 1.0 })
end

MOTIF.nova = function()
  local t, U = E.now, E.U
  local at = E.own and { E.O[1], E.O[2], E.O[3] } or E.T
  local big = (E.own and 1.5 or 1.12) * (0.8 + 0.5 * E.power)
  if E.own then gather(at, 0, E.hit, 1.6)
  else
    -- A spark thrown over; then the air goes in, and out.
    local k = span(t, 0.02, E.hit * 0.66)
    if k < 1 then
      local p = along(k, U * 0.9)
      halo(p, U * 0.75, E.mid, 0.9); halo(p, U * 0.32, E.hot, 1.4); lamp(p, E.mid, 1.4, 2)
      throw({ n = 60, t0 = 0.02, t1 = E.hit * 0.66, at = E.O, to = E.T, room = { 3, 3, 14 }, speed = 0.6, life = 0.4, size = 0.6 })
      local pts = {}
      for i = 0, 14 do local q = along(max(0, k - (1 - i / 14) * 0.4), U * 0.9); q[4] = U * 0.24 * i / 14; pts[#pts + 1] = q end
      band({ kind = "beam", points = pts, k = 0.9, speed = 2 })
    end
    gather(at, E.hit * 0.55, E.hit, 1.0)
  end
  local a = t - E.hit
  Stage.mood(0.5 * span(t, 0, E.hit * 0.9) * (1 - span(a, 0.35, 0.9)), { 0.36, 0.30, 0.36 })
  if a < 0 then return end
  local ground = { at[1], at[2], at[3] * 0.8 }
  local flame = E.kit == "fire" or E.kit == "spark" or E.kit == "stone" or E.kit == "drake"
  local hot, mid, cold = E.hot, E.mid, E.cold
  if E.type == "NORMAL" or E.kit == "stone" then hot, mid, cold = unpack(LIGHT.FIRE) end
  -- Smoke first, then the fire inside it.
  cloud({ n = 90, t0 = E.hit + 0.06, t1 = E.hit + 0.26, life = E.span - E.hit - 0.1, at = ground, room = { U * 0.9 * big, U * 0.7 * big, U * 0.6 * big }, dir = { 0, 0, 1 }, cone = 0.8, speed = 2.4 * big, drag = 2.2, rise = 0.28,
    size = { 0.55 * big, 1.35 * big }, c = flame and { 0.20, 0.17, 0.16 } or mix(cold, { 0.2, 0.2, 0.25 }, 0.5), k = 0.6, lit = flame and { 0.55, 0.45, 0.40 } or mid, up = 0.35, hide = 0.85, erode = 0.6 })
  Stage.dots({ n = 170, kind = "puff", now = t, seed = E.seed + 1, born = { E.hit, E.hit + 0.13, 0.62 + 0.2 * E.power, 0.4 }, from = ground, room = { U * 0.45 * big, U * 0.4 * big, U * 0.4 * big }, dir = { 0, 0, 1 },
    fly = { U * 5.6 * big, 0.75, 0.88, 4.2 }, force = { -U * 1.6, 0, 0, U * 0.12 }, size = { U * 0.55 * big, U * 1.05 * big, 0.45, 0 }, hot = mul(hot, 0.62, 0.75), mid = mul(mid, 0.48, 0.9), cold = mul(cold, 0.18, 0.95), up = { 0, 0, 0, 0.62 } })
  motes({ kind = "streak", n = 220, t0 = E.hit, t1 = E.hit + 0.05, life = 0.75, at = ground, room = { 8, 8, 8 }, dir = { 0, 0, 1 }, cone = 0.85, speed = 11 * big, drag = 2.4, fall = 1.1, size = { 0.055, 0.02 }, stretch = 1.6, k = 1.4, hot = hot, mid = mid, cold = mid })
  motes({ n = 90, t0 = E.hit, t1 = E.hit + 0.3, life = 1.0, at = ground, room = { U, U, U * 0.5 }, dir = { 0, 0, 1 }, cone = 0.7, speed = 2.5, fall = -0.25, rough = 0.4, size = { 0.07, 0.02 }, hot = hot, mid = mid, cold = mid })
  if not flame then throw({ n = 200, t0 = E.hit, t1 = E.hit + 0.08, at = ground, room = { U * 0.4, U * 0.4, U * 0.4 }, dir = { 0, 0, 1 }, cone = 0.85, speed = 5 * big, life = 1.0, size = 1.3 }) end
  local v = span(a, 0, 0.5)
  shell(at, U * big * (0.5 + out(v) * 2.4), (1 - v) ^ 3 * 0.6, mid, v * 0.9)
  ring({ at[1], at[2], 6 }, U * big * (0.5 + out(v) * 3.2), 0, 0, (1 - v) ^ 2.5 * 0.9, hot, 0.8)
  halo(at, U * 2.6 * big, mid, 1.0 * (1 - span(a, 0, 0.5)) ^ 1.5); halo(at, U * 1.5 * big, hot, 1.7 * (1 - span(a, 0, 0.13)))
  lamp({ at[1], at[2] - 24, at[3] + 24 }, mix(mid, hot, 0.3), 3.2 * big * (1 - span(a, 0.05, 0.85)) ^ 1.6, 4)
  groundRing(at[1], at[2], 0.05 + out(span(a, 0, 0.6)) * 0.9, 0.7 * (1 - span(a, 0, 0.6)) ^ 1.5, 5.5 * big, mid)
  cracks(at[1], at[2], out(span(a, 0, 0.12)), 1 - span(t, E.span - 0.4, E.span), 2.6 * big)
  Stage.debris({ name = "rock2", n = 30, now = t, seed = E.seed, at = { at[1], at[2], 4 }, room = { U * 0.5, U * 0.4, 3 }, dir = { 0, 0, 1 }, fly = { U * 9 * big, 0.6, 0.6, U * 16 }, born = { E.hit, E.hit + 0.03, 1.0, U * 0.19 },
    base = E.dust, grain = 0.9, shine = 0.1, core = mul(mid, 0.6, 1), rim = mul(mid, 0.5, 2) })
  Stage.warp(at[1], at[2], at[3], U * 6 * big, 0.04 + out(v) * 0.9, 0.09, 0.026 * (1 - v), 0.010 * (1 - v))
  Stage.push(0.07 * (1 - span(a, 0, 0.3)) ^ 2, at[1], at[2]); Stage.split(0.02 * (1 - span(a, 0, 0.25)))
  Stage.flash((0.12 + 0.20 * E.power) * (1 - span(a, 0, 0.12)))
end

MOTIF.drain = function()
  local t, U = E.now, E.U
  local t0, stop = E.hit * 0.55, E.hit + 0.35
  local hold = smooth(span(t, 0, t0)) * (1 - span(t, stop, stop + 0.25))
  Stage.decal({ kind = "pool", x = E.T[1], y = E.T[2], wide = U * 1.5, reach = 0.95 * hold, k = hold, hot = E.mid, mid = mul(E.mid, 0.6), cold = { 0, 0, 0, 0.6 }, now = t, seed = E.seed })
  shell(E.T, U * (1.1 - 0.15 * sin(t * 11)), 0.7 * hold, E.mid, 0.25)
  for i = 1, 6 do
    local bow, side = U * (0.3 + rnd(i, 1) * 1.1), (rnd(i, 2) - 0.5) * U * 2.4
    local pts = {}
    for j = 0, 30 do
      local v = j / 30
      local p = along(v, bow, side, E.T, E.O)
      p[3] = p[3] + sin(v * 12 - t * 14 + i) * U * 0.10; p[2] = p[2] + cos(v * 10 - t * 12 + i) * U * 0.10
      p[4] = U * (0.10 + 0.05 * sin(v * 18 - t * 24 + i)) * (0.4 + sin(v * pi))
      pts[#pts + 1] = p
    end
    band({ kind = "band", points = pts, k = 1.0 * hold, head = span(t, t0 * 0.8, E.hit) * 1.15, tail = -0.12 + span(t, stop - 0.1, stop + 0.2) * 1.1, grain = 2, speed = 3 })
    for j = 0, 3 do
      local v = (t * 1.9 + j / 4 + i * 0.13) % 1
      if v < span(t, t0, E.hit) and t < stop + 0.1 then
        local p = along(v, bow, side, E.T, E.O)
        energy({ name = "ball", at = p, size = U * 0.115 * (1 + 0.3 * sin(v * pi)), solid = 0, rim = mul(E.mid, 1.2 * hold, 1.5), core = mul(E.hot, 0.8 * hold, 0) })
        halo(p, U * 0.34, E.mid, 0.7 * hold)
      end
    end
  end
  lamp({ E.T[1], E.T[2] - 16, E.T[3] }, E.mid, 1.1 * hold, 2)
  local fed = span(t, E.hit, E.hit + 0.15) * (1 - span(t, stop + 0.1, stop + 0.45))
  halo(E.O, U * 1.5, E.mid, 0.7 * fed); shell(E.O, U * 1.05, 0.9 * fed, E.mid, 0.2); lamp({ E.O[1], E.O[2] - 16, E.O[3] }, E.mid, 1.4 * fed, 2)
  motes({ n = 80, t0 = E.hit, t1 = stop + 0.1, life = 0.7, at = { E.O[1], E.O[2], 3 }, room = { U * 0.7, U * 0.6, 3 }, dir = { 0, 0, 1 }, cone = 0.1, speed = 2.0, size = { 0.08, 0.02 }, salt = 3 })
  throw({ n = 80, t0 = t0, t1 = stop, at = E.T, room = { U * 0.5, U * 0.4, U * 0.5 }, aim = E.O, draw = 1, dir = { 0, 0, 1 }, speed = 1.6, life = 0.6, size = 0.85, fall = 0 })
  impact({ t0 = E.hit, size = 0.75, soft = true })
end

MOTIF.hex = function()
  local t, U = E.now, E.U
  local up = smooth(span(t, 0.05, E.hit * 0.85))
  local stop = E.hit + 0.35
  local fade = 1 - smooth(span(t, stop, stop + 0.35))
  local c = { E.T[1], E.T[2], 0 }
  Stage.mood(0.62 * up * fade, { 0.22, 0.18, 0.34 })
  Stage.decal({ kind = "pool", x = c[1], y = c[2], wide = U * 2.0, reach = up * 0.98, k = fade * min(1, up * 3), hot = E.mid, mid = mul(E.mid, 0.55), cold = { 0, 0, 0, 0.97 }, now = t, seed = E.seed })
  local n = 9
  for i = 1, n do
    local a = i / n * TAU + E.var
    local tall = U * (1.7 + rnd(i, 1) * 1.1) * up * fade
    local close = smooth(span(t, E.hit - 0.12, E.hit + 0.04))
    local prev
    for j = 0, 20 do
      local v = j / 20
      local r = U * (1.15 + 0.25 * sin(v * 3 + t * 3 + i)) * (1 - close * 0.72 * v) * (1 - 0.35 * v * v)
      local b = a + sin(v * 4 + t * 4 + i * 2) * 0.28 + v * 0.7 * E.spin
      local p = { c[1] + cos(b) * r, c[2] + sin(b) * r * 0.9, v * tall }
      if prev and tall > 3 then
        local dx, dy, dz = p[1] - prev[1], p[2] - prev[2], p[3] - prev[3]
        local l = sqrt(dx * dx + dy * dy + dz * dz) + 1e-6
        local thick = U * 0.13 * (1 - v) ^ 0.7 + 0.4
        solid({ name = "ball", at = { (p[1] + prev[1]) / 2, (p[2] + prev[2]) / 2, (p[3] + prev[3]) / 2 }, size = { l * 1.5, thick, thick }, yaw = atan2(dy, dx),
          pitch = math.asin(clamp(dz / l, -1, 1)), base = { 0.05, 0.035, 0.08 }, shine = 0.9, grain = 0.4, rim = mul(E.mid, 0.95, 2.4), core = { 0, 0, 0, 0 } })
      end
      prev = p
    end
  end
  -- Something looks out of it.
  local look = up * fade * (1 - span(t, E.hit + 0.05, E.hit + 0.3))
  if look > 0.05 then
    for s = -1, 1, 2 do
      local e = { c[1] + s * U * 0.42, c[2] - U * 0.2, U * 2.05 }
      energy({ name = "ball", at = e, size = { U * 0.25, U * 0.06, U * 0.09 * look }, yaw = 0, pitch = s * -0.38, solid = 0, rim = mul(E.hot, 1.6 * look, 1), core = mul(E.hot, 1.6 * look, 0) })
      halo(e, U * 0.6, E.mid, 0.6 * look)
    end
    lamp({ c[1], c[2] - U * 0.6, U * 1.8 }, E.mid, 1.5 * look, 2)
  end
  cloud({ n = 90, t0 = 0.05, t1 = stop, life = 0.8, at = { c[1], c[2], 3 }, room = { U * 1.3, U * 1.0, 3 }, dir = { 0, 0, 1 }, cone = 0.4, speed = 1.4, rise = 0.15, swirl = 1.5 * E.spin, axis = c, size = { 0.35, 0.95 },
    c = { 0.07, 0.05, 0.11 }, k = 0.9, lit = E.mid, up = 0.16, hide = 0.8, erode = 0.7 })
  motes({ n = 100, t0 = 0.1, t1 = stop, life = 0.8, at = { c[1], c[2], 2 }, room = { U * 1.3, U, 2 }, dir = { 0, 0, 1 }, cone = 0.2, speed = 2.0, rough = 0.3, size = { 0.07, 0.02 } })
  impact({ t0 = E.hit, size = 1.05 })
end

MOTIF.mind = function()
  local t, U = E.now, E.U
  local k, stop = smooth(span(t, 0, E.hit)), E.hit + 0.25
  local fade = 1 - smooth(span(t, stop, stop + 0.4))
  local c = E.T
  local tight = 1 - rush(span(t, E.hit * 0.4, E.hit)) * 0.6 + out(span(t, E.hit, E.hit + 0.3)) * 1.0
  Stage.mood(0.40 * k * fade, { 0.42, 0.28, 0.46 })
  Stage.decal({ kind = "sigil", x = c[1], y = c[2], wide = U * 1.9, reach = 0.3 + 0.7 * k, k = k * fade * 0.9, count = 5 + E.variant % 3, now = t * E.spin * 1.5, hot = E.hot, mid = E.mid })
  for i = 0, 4 do
    local r = U * (0.95 + i * 0.16) * tight
    ring(c, r, t * (2.2 + i * 0.5) * E.spin + i * 0.9, t * (1.4 + i * 0.3) + i * 1.7, k * fade * 1.1, i % 2 == 0 and E.mid or E.hot, 0.5)
  end
  for i = 1, 8 do
    local a = i / 8 * TAU + t * 2.6 * E.spin
    local r = U * 1.35 * tight
    local p = { c[1] + cos(a) * r, c[2] + sin(a) * r, c[3] + sin(a * 2 + t * 3) * U * 0.35 }
    energy({ name = "crystal", at = p, size = { U * 0.42, U * 0.42, U * 0.42 }, yaw = a, pitch = 0, roll = t * 3 + i, solid = 1, grain = 0.15, shine = 1.3, gone = max(1 - k * 1.3, 1 - fade), core = mul(E.mid, 0.6, 0.5), rim = mul(E.hot, 0.8, 1.6) })
  end
  shell(c, U * 1.05 * tight, 0.8 * k * fade, E.mid, 0.12)
  halo(c, U * 1.2, E.mid, 0.45 * k * fade); lamp({ c[1], c[2] - 24, c[3] + 6 }, E.mid, 1.6 * k * fade, 2.4)
  for i = 0, 2 do
    local v = (t * 1.6 + i / 3) % 1
    Stage.warp(c[1], c[2], c[3], U * 3.2, t < E.hit and 1 - v or v, 0.10, 0.018 * k * fade * sin(v * pi), 0.008 * k * fade)
  end
  motes({ n = 120, t0 = 0, t1 = E.hit - 0.1, life = 0.5, at = c, room = { U * 2.0, U * 1.6, U * 1.4 }, aim = c, draw = 1, axis = c, swirl = 4 * E.spin, size = { 0.08, 0.04 } })
  impact({ t0 = E.hit, size = 1.1, burst = 100 })
end

MOTIF.light = function()
  local t, U = E.now, E.U
  local orb = { E.O[1] + E.dx * U * 0.3, E.O[2] + U * 0.4, U * 2.7 }
  local up, stop = out(span(t, 0, E.hit * 0.6)), E.hit + 0.35
  local fade = 1 - smooth(span(t, stop, stop + 0.4))
  Stage.mood(0.50 * up * fade, { 0.34, 0.34, 0.55 })
  local r = U * (0.55 + 0.22 * E.power) * up
  if fade > 0 and r > 1 then
    solid({ name = "ball", at = orb, size = r, yaw = t * 0.5, base = { 0.9, 0.9, 0.95 }, grain = 0.8, shine = 0.1, gone = 1 - fade, core = mul(mix(E.mid, WHITE, 0.55), 0.55, 0.35), rim = mul(E.hot, 0.8, 1.6) })
    halo(orb, r * 2.6, E.mid, 0.6 * fade); halo(orb, r * 4.2, E.mid, 0.25 * fade); lamp({ orb[1], orb[2] - 10, orb[3] }, mix(E.mid, WHITE, 0.4), 1.4 * up * fade, 4)
    ring(orb, r * 1.55, 0.4, t, 0.6 * fade * up, E.hot, 0.5)
  end
  gather(orb, E.hit * 0.25, E.hit - 0.12, 1.1)
  local on = out(span(t, E.hit - 0.12, E.hit))
  if on > 0 and fade > 0 then
    for i = 0, 2 do
      local w = U * (0.45 + 0.35 * E.power) * (1 - i * 0.28)
      local to = { E.T[1] + (i - 1) * 6, E.T[2], 4 }
      band({ kind = "beam", points = { { orb[1], orb[2], orb[3], r * 0.7 }, { lerp(orb[1], to[1], 0.5 * on), lerp(orb[2], to[2], 0.5 * on), lerp(orb[3], to[3], 0.5 * on), w * 0.95 },
        { lerp(orb[1], to[1], on), lerp(orb[2], to[2], on), lerp(orb[3], to[3], on), w * 1.3 } }, k = 0.62 * fade, grain = 0.5 + i * 0.4, speed = 1.8 + i, tail = -0.2 })
    end
    lamp({ E.T[1], E.T[2] - 16, 26 }, E.mid, 2.0 * on * fade, 2.6)
    Stage.decal({ kind = "sigil", x = E.T[1], y = E.T[2], wide = U * 1.5, reach = on, k = fade * 0.8, count = 6, now = t, hot = E.hot, mid = E.mid })
  end
  motes({ kind = "glint", n = 60, t0 = E.hit - 0.05, t1 = stop + 0.1, life = 0.6, at = orb, to = E.T, room = { U * 0.5, U * 0.4, U * 0.4 }, dir = { E.dx, E.dy, -0.5 }, cone = 0.6, speed = 1.2, size = { 0.16, 0.08 }, k = 1.2 })
  throw({ n = 140, t0 = E.hit, t1 = stop, at = E.T, room = { U * 0.5, U * 0.4, U * 0.4 }, dir = { 0, 0, 1 }, cone = 0.5, speed = 2.2, life = 0.9, size = 1.1 })
  impact({ t0 = E.hit, size = 1.05 })
end

-- ------- with no blow

MOTIF.weaken = function()
  local t, U = E.now, E.U
  local a = smooth(span(t, 0, 0.2)) * (1 - smooth(span(t, E.span - 0.4, E.span)))
  for i = 0, 3 do
    local v = (t * 1.1 + i / 4) % 1
    ring({ E.T[1], E.T[2], lerp(U * 2.0, 2, v) }, U * (0.75 + 0.25 * v), 0, 0, a * sin(v * pi) * 1.0, E.mid, 1.4)
  end
  Stage.dots({ n = 26, kind = "arrow", now = t, seed = E.seed, born = { 0.02, E.span - 0.65, 0.65, 0.2 }, from = { E.T[1], E.T[2] - 6, U * 1.9 }, room = { U * 0.85, U * 0.6, 6 }, dir = { 0, 0, -1 }, fly = { U * 2.6, 0.4, 0, 0.3 },
    size = { U * 0.20, U * 0.18, 0.4, 0 }, hot = mul(E.mid, 0.9, 1), mid = mul(E.mid, 0.8, 1), cold = mul(E.cold, 1.2, 1) })
  Stage.decal({ kind = "pool", x = E.T[1], y = E.T[2], wide = U * 1.3, reach = 0.95, k = a * 0.8, hot = E.mid, mid = mul(E.mid, 0.5), cold = { 0, 0, 0, 0.45 }, now = t, seed = E.seed })
  Stage.mood(0.25 * a, { 0.45, 0.42, 0.60 }); lamp({ E.T[1], E.T[2] - 20, U }, E.mid, 0.9 * a, 2)
  cloud({ n = 26, t0 = 0, t1 = E.span - 0.7, life = 0.7, at = { E.T[1], E.T[2], 4 }, room = { U * 0.8, U * 0.6, 2 }, dir = { 0, 0, 0.3 }, speed = 0.5, size = { 0.3, 0.7 }, c = mul(E.cold, 0.8), k = 0.5, lit = E.mid, up = 0.12, hide = 0.5 })
end

MOTIF.sound = function()
  local t, U = E.now, E.U
  local from = { E.O[1] + E.dx * U * 0.5, E.O[2] + E.dy * U * 0.5, E.O[3] + 4 }
  for i = 0, 6 do
    local t0 = 0.04 + i * 0.09
    local k = span(t, t0, t0 + E.hit * 1.15)
    if k > 0 and k < 1 then
      local at, size, a = along(k, 0, 0, from, E.T), U * lerp(0.2, 1.1, k), sin(k * pi) ^ 0.7
      ring(at, size, pi / 2, E.yaw + 0.65 * E.face, 1.1 * a, E.mid, 1.2)
      Stage.warp(at[1], at[2], at[3], size * 1.5, 0.62, 0.14, 0.012 * a, 0)
    end
  end
  Stage.dots({ n = 16, kind = "note", now = t, seed = E.seed, born = { 0.03, E.hit + 0.25, 0.85, 0.15 }, from = { from[1], from[2], from[3] + 6 }, aim = { E.T[1], E.T[2], E.T[3] + U * 0.6 }, room = { 6, 6, 8 }, dir = { 0, 0, 1 },
    fly = { U * 1.4, 0.6, 0.6, 1 }, force = { 0, 0, 0.9, U * 0.16 }, size = { U * 0.24, U * 0.22, 0.3, 0 }, hot = mul(mix(E.mid, WHITE, 0.4), 0.8, 1), mid = mul(E.mid, 0.8, 1), cold = mul(E.mid, 0.7, 1) })
  motes({ n = 60, t0 = 0, t1 = E.hit + 0.2, life = 0.6, at = from, to = E.T, room = { 10, 10, 14 }, speed = 0.6, size = { 0.07, 0.02 } })
  lamp({ from[1], from[2] - 12, from[3] }, E.mid, 1.0 * (1 - span(t, E.hit, E.hit + 0.5)), 2)
  local a = span(t, E.hit, E.hit + 0.1) * (1 - span(t, E.span - 0.35, E.span))
  shell(E.T, U * (1.0 + 0.06 * sin(t * 40)), 0.7 * a, E.mid, 0.25); lamp({ E.T[1], E.T[2] - 14, E.T[3] }, E.mid, 0.8 * a, 1.8)
end

MOTIF.gaze = function()
  local t, U = E.now, E.U
  local a = out(span(t, 0, 0.22)) * (1 - smooth(span(t, E.span - 0.35, E.span)))
  local at = { E.O[1], E.O[2] + U * 0.3, U * 2.55 }
  local lid = a * (1 - 0.9 * max(0, 1 - abs(t - E.hit * 0.6) * 12))
  Stage.mood(0.45 * a, { 0.36, 0.30, 0.42 })
  local yaw = atan2(E.T[2] - at[2] - U * 3.4, E.T[1] - at[1]) + pi / 2
  solid({ name = "eye", at = at, size = { U * 0.95, U * 0.42, U * 1.05 * lid }, yaw = yaw * 0.5, base = { 0.92, 0.90, 0.95 }, grain = 0.1, shine = 1.0, gone = 1 - a, rim = mul(E.mid, 0.8, 3.0) })
  local look = { at[1] + sin(yaw * 0.5) * U * 0.36, at[2] - U * 0.38, at[3] + U * 0.10 * lid }
  energy({ name = "ball", at = look, size = { U * 0.33, U * 0.10, U * 0.42 * lid }, solid = 1, base = mul(E.skin, 0.8), shine = 1.4, grain = 0.7, gone = 1 - a, core = mul(E.mid, 0.9, 0.8) })
  solid({ name = "ball", at = { look[1], look[2] - U * 0.08, look[3] + U * 0.03 }, size = { U * 0.10, U * 0.06, U * 0.25 * lid }, base = { 0.02, 0.02, 0.03 }, shine = 1.6, grain = 0, gone = 1 - a })
  halo(at, U * 1.7, E.mid, 0.4 * a); lamp({ at[1], at[2] - 18, at[3] }, E.mid, 1.1 * a, 2.6)
  local on = out(span(t, E.hit * 0.55, E.hit)) * a
  for i = 0, 1 do
    band({ kind = "beam", points = { { look[1], look[2], look[3], U * 0.12 }, { lerp(look[1], E.T[1], 0.5), lerp(look[2], E.T[2], 0.5), lerp(look[3], E.T[3], 0.5), U * 0.5 }, { E.T[1], E.T[2], E.T[3], U * (0.95 - i * 0.3) } },
      k = 0.34 * on, grain = 0.4, speed = 0.8 + i, head = on * 1.1 })
  end
  for i = 0, 2 do local v = (t * 1.5 + i / 3) % 1; ring(E.T, U * lerp(1.3, 0.5, v), pi / 2 + 0.3, E.yaw + 0.6, 0.9 * on * sin(v * pi), E.mid) end
  lamp({ E.T[1], E.T[2] - 18, E.T[3] }, E.mid, 1.2 * on, 2)
end

MOTIF.powder = function()
  local t, U = E.now, E.U
  local top = { E.T[1], E.T[2], U * 1.9 }
  local from = { E.O[1] + E.dx * U * 0.4, E.O[2] + E.dy * U * 0.4, E.O[3] + U * 0.3 }
  cloud({ n = 80, t0 = 0, t1 = E.hit * 0.9, life = E.hit * 1.2, at = from, aim = top, draw = 1, room = { 6, 6, 6 }, dir = { E.dx, E.dy, 0.8 }, cone = 0.6, speed = 1.6, size = { 0.18, 0.6 }, c = mix(E.mid, WHITE, 0.3), k = 0.30, lit = E.mid, up = 0.18, hide = 0.5, erode = 0.6 })
  cloud({ n = 110, t0 = E.hit * 0.7, t1 = E.hit + 0.35, life = 0.95, at = { E.T[1], E.T[2] - 6, U * 1.5 }, room = { U * 0.9, U * 0.7, U * 0.4 }, dir = { 0, 0, -1 }, cone = 0.45, speed = 1.2, drag = 1.2, size = { 0.35, 0.85 }, c = mix(E.mid, WHITE, 0.3), k = 0.28, lit = E.mid, up = 0.18, hide = 0.5, salt = 2, erode = 0.65, axis = E.T, swirl = 1.2 * E.spin })
  motes({ kind = "glint", n = 90, t0 = E.hit * 0.3, t1 = E.hit + 0.4, life = 0.8, at = { E.T[1], E.T[2] - 8, U * 1.8 }, room = { U * 0.9, U * 0.7, U * 0.3 }, dir = { 0, 0, -1 }, cone = 0.25, speed = 1.8, size = { 0.12, 0.05 }, k = 1.1 })
  motes({ n = 260, t0 = 0, t1 = E.hit + 0.4, life = 0.8, at = { E.T[1], E.T[2] - 8, U * 1.7 }, room = { U, U * 0.8, U * 0.4 }, dir = { 0, 0, -1 }, cone = 0.35, speed = 1.7, rough = 0.2, size = { 0.05, 0.03 }, salt = 3 })
  lamp({ E.T[1], E.T[2] - 20, U * 1.3 }, E.mid, 1.0 * span(t, E.hit * 0.5, E.hit) * (1 - span(t, E.span - 0.5, E.span)), 2.2)
end

MOTIF.charm = function()
  local t, U = E.now, E.U
  local a = smooth(span(t, 0, 0.2)) * (1 - span(t, E.span - 0.35, E.span))
  local heart = E.kit == "charm" or E.kit == "spark"
  Stage.dots({ n = 36, kind = heart and "heart" or "glint", now = t, seed = E.seed, born = { 0, E.hit + 0.1, 0.8, 0.2 }, from = { E.O[1], E.O[2] - 4, E.O[3] + 10 }, aim = E.T, room = { U * 0.3, U * 0.3, U * 0.3 }, dir = { E.dx, E.dy, 1.2 },
    fly = { U * 2.4, 0.5, 0.5, 1.2 }, force = { 0, 0, 1, U * 0.14 }, axis = E.T, size = { U * 0.24, U * 0.20, 0.45, 0 }, hot = mul(E.mid, 0.75, heart and 1 or 0), mid = mul(E.mid, 0.7, heart and 1 or 0), cold = mul(E.mid, 0.6, heart and 1 or 0) })
  for s = 0, 2 do
    local pts = {}
    for i = 0, 36 do
      local v = i / 36
      local p, w = along(v, U * 0.6), v * 9 - t * 8 + s * TAU / 3
      p[1] = p[1] - E.dy * cos(w) * U * 0.34; p[2] = p[2] + E.dx * cos(w) * U * 0.34; p[3] = p[3] + sin(w) * U * 0.34; p[4] = U * 0.06
      pts[#pts + 1] = p
    end
    band({ kind = "band", points = pts, k = 0.9 * a, head = span(t, 0, E.hit) * 1.15, tail = -0.12 + span(t, E.hit + 0.05, E.hit + 0.45), grain = 2 })
  end
  motes({ n = 120, t0 = 0, t1 = E.hit + 0.2, life = 0.8, at = E.O, to = E.T, room = { 12, 12, 20 }, speed = 0.5, rough = 0.2, size = { 0.08, 0.02 } })
  local on = span(t, E.hit * 0.8, E.hit) * a
  halo(E.T, U * 1.4, E.mid, 0.45 * on); shell(E.T, U * 1.05, 0.6 * on, E.mid, 0.2); lamp({ E.T[1], E.T[2] - 18, E.T[3] }, E.mid, 1.2 * on, 2)
  lamp({ E.O[1], E.O[2] - 18, E.O[3] }, E.mid, 0.8 * a * (1 - on), 1.8)
  motes({ kind = "glint", n = 40, t0 = E.hit * 0.9, t1 = E.hit + 0.35, life = 0.6, at = E.T, room = { U * 0.8, U * 0.6, U * 0.8 }, dir = { 0, 0, 1 }, speed = 0.8, size = { 0.18, 0.06 }, k = 1.2, salt = 4 })
end

MOTIF.snare = function()
  local t, U = E.now, E.U
  local a = 1 - smooth(span(t, E.span - 0.35, E.span))
  local n = 7
  for i = 1, n do
    local t0 = 0.02 + i * 0.035
    local k = out(span(t, t0, t0 + E.hit * 0.65))
    local ang = i / n * TAU + E.var
    local anchor = { E.T[1] + cos(ang) * U * 1.7, E.T[2] + sin(ang) * U * 1.35, (i % 2) * U * 1.5 }
    local pts = {}
    for j = 0, 16 do
      local p = along(j / 16 * k, U * 0.7, (rnd(i, 1) - 0.5) * U * 2, E.O, anchor); p[4] = U * 0.05; pts[#pts + 1] = p
    end
    band({ kind = "band", points = pts, k = 1.0 * (1 - span(t, E.hit, E.hit + 0.25)), hide = 0.4 })
  end
  local grow = smooth(span(t, E.hit * 0.6, E.hit * 1.05)) * a
  -- Coils that draw tight.
  local pull = 1.45 - 0.62 * out(span(t, E.hit, E.hit + 0.14))
  for i = 0, 4 do
    ring({ E.T[1], E.T[2], 8 + i * U * 0.33 }, U * (0.80 + 0.10 * sin(i * 2.1)) * pull, 0.22 * sin(i * 1.9 + E.var), t * 2 * (i % 2 == 0 and 1 or -1), 1.3 * grow, i % 2 == 0 and E.mid or E.hot, 1.6)
  end
  for i = 1, 6 do
    local ang = i / 6 * TAU + t * 0.6
    local pts = {}
    for j = 0, 14 do
      local v = j / 14
      local r = U * 0.82 * pull * sin(0.25 + v * 2.6)
      pts[#pts + 1] = { E.T[1] + cos(ang + v * 0.8) * r, E.T[2] + sin(ang + v * 0.8) * r, 2 + v * U * 1.75, U * 0.045 }
    end
    band({ kind = "band", points = pts, k = 1.0 * grow, hide = 0.4 })
  end
  Stage.decal({ kind = "sigil", x = E.T[1], y = E.T[2], wide = U * 1.4, reach = max(0.1, grow), k = grow * 0.8, count = 6, now = t, hot = E.hot, mid = E.mid })
  lamp({ E.T[1], E.T[2] - 18, U * 0.8 }, E.mid, 1.2 * grow, 2)
  throw({ n = 50, t0 = E.hit, t1 = E.hit + 0.08, at = E.T, room = { U * 0.6, U * 0.5, U * 0.5 }, dir = { 0, 0, 1 }, speed = 1.8, life = 0.7, size = 0.8 })
  impact({ t0 = E.hit, size = 0.6, soft = true, burst = 10 })
end

MOTIF.shield = function()
  local t, U = E.now, E.U
  local fade = 1 - smooth(span(t, E.span - 0.4, E.span))
  local c = { E.T[1], E.T[2], U * 0.72 }
  local away = E.dir2
  for row = -2, 2 do
    local n = 9 - abs(row)
    for i = 1, n do
      local up = row * 0.40
      local ang = away + (i - (n + 1) / 2) * 0.40
      local far = abs(i - (n + 1) / 2) * 0.05 + abs(row) * 0.05
      local t0 = 0.05 + far
      local k = out(span(t, t0, t0 + 0.22))
      if k > 0 then
        local r = U * (1.45 + (1 - k) * 1.3)
        local cu = cos(up)
        local flick = 1 + 1.6 * max(0, 1 - abs(span(t, 0.2, E.span * 0.75) * 1.4 - 0.2 - far) * 7)
        Stage.model({ name = "plate", at = { c[1] + cos(ang) * cu * r, c[2] + sin(ang) * cu * r, c[3] + sin(up) * r }, size = U * 0.29 * k, yaw = ang + pi / 2, pitch = 0, roll = -up, solid = 0.35, base = mul(E.skin, 0.35),
          shine = 1.3, grain = 0.05, gone = 1 - fade, rim = mul(E.mid, 1.0 * flick * k, 1.4), core = mul(E.mid, 0.30 * flick * k, 0.5), now = t })
      end
    end
  end
  local k = span(t, 0.05, 0.3) * fade
  shell(c, U * 1.55, 0.55 * k, E.mid, 0.15)
  Stage.decal({ kind = "sigil", x = E.T[1], y = E.T[2], wide = U * 1.75, reach = 0.4 + 0.6 * k, k = k * 0.8, count = 6, now = t, hot = E.hot, mid = E.mid })
  lamp({ c[1] + cos(away) * U, c[2] + sin(away) * U - 6, c[3] }, E.mid, 1.4 * k, 2.4); halo(c, U * 1.7, E.mid, 0.22 * k)
  motes({ n = 70, t0 = 0.1, t1 = E.span - 0.5, life = 0.7, at = { c[1], c[2], 3 }, room = { U * 1.4, U * 1.1, 2 }, dir = { 0, 0, 1 }, cone = 0.1, speed = 1.8, size = { 0.07, 0.02 } })
end

local function rising(flame)
  local t, U = E.now, E.U
  local a = smooth(span(t, 0, 0.18)) * (1 - smooth(span(t, E.span - 0.4, E.span)))
  local c = { E.T[1], E.T[2], 0 }
  for i = 0, 1 do
    Stage.funnel({ at = c, foot = U * (0.95 - i * 0.2), top = U * (1.15 - i * 0.2), tall = U * (2.6 + i * 0.4), now = t * (1.5 + i * 0.7) * E.spin, twist = 0.6, fade = a * flame, hot = mul(E.hot, 0.45), mid = mul(E.mid, 0.6), cold = mul(E.cold, 0.7, 0.10) })
  end
  for i = 0, 2 do
    local v = (t * 1.25 + i / 3) % 1
    ring({ c[1], c[2], v * U * 2.1 }, U * (1.05 - 0.15 * v), 0, 0, a * sin(v * pi) * 1.0, E.mid)
  end
  motes({ kind = "streak", n = 110, t0 = 0.02, t1 = E.span - 0.45, life = 0.5, at = { c[1], c[2], 2 }, room = { U * 1.0, U * 0.8, 2 }, dir = { 0, 0, 1 }, cone = 0.03, speed = 5.5, drag = 0.6, size = { 0.045, 0.03 }, stretch = 2.6, k = 1.0 })
  motes({ n = 110, t0 = 0, t1 = E.span - 0.5, life = 0.8, at = { c[1], c[2], 2 }, room = { U * 1.0, U * 0.8, 2 }, dir = { 0, 0, 1 }, cone = 0.15, speed = 2.2, rough = 0.2, size = { 0.08, 0.02 }, salt = 2 })
  halo({ c[1], c[2], U * 0.8 }, U * 1.7, E.mid, 0.35 * a); lamp({ c[1], c[2] - 24, U * 0.7 }, E.mid, 1.6 * a, 2.4)
  return a
end

MOTIF.aura = function()
  local a = rising(1)
  local v = span(E.now, E.hit - 0.05, E.hit + 0.35)
  Stage.decal({ kind = "sigil", x = E.T[1], y = E.T[2], wide = E.U * 1.6, reach = 0.5 + 0.5 * a, k = a * 0.7, count = 5 + E.variant % 4, now = E.now * E.spin, hot = E.hot, mid = E.mid })
  if v > 0 and v < 1 then
    shell(E.T, E.U * (0.9 + out(v) * 0.9), (1 - v) ^ 1.5, E.mid, v * 0.5); groundRing(E.T[1], E.T[2], 0.2 + out(v) * 0.7, 1 - v, 2.6)
    Stage.warp(E.T[1], E.T[2], E.T[3], E.U * 3, 0.1 + out(v) * 0.8, 0.12, 0.014 * (1 - v), 0)
  end
  throw({ n = 60, t0 = 0.05, t1 = E.span - 0.6, at = { E.T[1], E.T[2], 3 }, room = { E.U * 0.8, E.U * 0.6, 2 }, dir = { 0, 0, 1 }, cone = 0.15, speed = 2.0, life = 0.7, size = 0.75, fall = 0, axis = E.T, swirl = 2 * E.spin })
end

MOTIF.heal = function()
  local t, U = E.now, E.U
  local a = rising(0.35)
  Stage.decal({ kind = "sigil", x = E.T[1], y = E.T[2], wide = U * 1.7, reach = 0.4 + 0.6 * a, k = a, count = 6, now = t * 0.7, hot = E.hot, mid = E.mid })
  for s = 0, 2 do
    local pts = {}
    for i = 0, 40 do
      local v = i / 40
      local w = v * 8.5 * E.spin + t * 3 * E.spin + s * TAU / 3
      pts[#pts + 1] = { E.T[1] + cos(w) * U * (0.95 - v * 0.25), E.T[2] + sin(w) * U * (0.85 - v * 0.2), v * U * 2.4, U * 0.075 * sin(v * pi) }
    end
    band({ kind = "band", points = pts, k = 1.1 * a, head = span(t, 0, E.hit) * 1.15, tail = -0.12 + span(t, E.hit + 0.1, E.span) * 1.1, grain = 2 })
  end
  Stage.dots({ n = 26, kind = "plus", now = t, seed = E.seed, born = { 0.05, E.span - 0.75, 0.8, 0.2 }, from = { E.T[1], E.T[2] - 10, 6 }, room = { U * 0.9, U * 0.5, 3 }, dir = { 0, 0, 1 }, fly = { U * 2.0, 0.4, 0.05, 0.4 }, size = { U * 0.17, U * 0.15, 0.4, 0 },
    hot = mul(E.mid, 0.9, 1), mid = mul(E.mid, 0.8, 1), cold = mul(E.mid, 0.7, 1) })
  motes({ kind = "glint", n = 36, t0 = E.hit * 0.6, t1 = E.span - 0.6, life = 0.55, at = E.T, room = { U * 0.8, U * 0.6, U * 0.9 }, dir = { 0, 0, 1 }, speed = 0.6, size = { 0.18, 0.06 }, k = 1.1, salt = 5 })
end

MOTIF.terrain = function()
  local t, U = E.now, E.U
  local a = smooth(span(t, 0, 0.35)) * (1 - smooth(span(t, E.span - 0.4, E.span)))
  local x, y = (E.O[1] + E.T[1]) / 2, (E.O[2] + E.T[2]) / 2
  if E.own then x, y = Stage.ground(320, 185) end
  Stage.mood(0.42 * a, mix({ 0.35, 0.38, 0.55 }, E.cold, 0.35))
  local reach = out(span(t, 0, 0.45))
  Stage.decal({ kind = "sigil", x = x, y = y, wide = U * 6.0, reach = 0.15 + 0.85 * reach, width = 0.022, k = a * 0.45, count = 6, now = t * 0.5, hot = E.hot, mid = E.mid })
  groundRing(x, y, 0.05 + reach * 0.9, 1.1 * (1 - reach), 6.4)
  if E.kit == "water" then Stage.decal({ kind = "ripple", x = x, y = y, wide = U * 6, reach = 1, count = 14, now = t, k = a * 0.6, hot = E.hot, mid = mul(E.mid, 0.5), cold = { 0, 0, 0, 0.1 } }) end
  local fall = E.kit == "water" or E.kit == "ice"
  if fall then
    local rain = E.kit == "water"
    Stage.dots({ n = rain and 900 or 500, kind = rain and "streak" or "glow", now = t, seed = E.seed, born = { 0.02, E.span - 0.5, rain and 0.42 or 0.9, 0.2 }, from = { x, y, U * 6 }, room = { U * 8, U * 4, U }, dir = { 0.12, 0, -1 }, fly = { U * (rain and 15 or 6), 0.3, 0, 0.1 },
      size = { U * (rain and 0.04 or 0.07), U * 0.04, 0.4, rain and 1.4 or 0 }, hot = mul(E.hot, 0.5), mid = mul(E.hot, 0.45), cold = mul(E.hot, 0.4) })
  end
  throw({ n = 240, t0 = 0.05, t1 = E.span - 0.6, at = { x, y, 3 }, room = { U * 5, U * 2.8, 3 }, dir = { 0, 0, 1 }, cone = 0.2, speed = 1.6, life = 0.8, size = 0.9, fall = 0.2 })
  motes({ n = 260, t0 = 0, t1 = E.span - 0.5, life = 0.9, at = { x, y, 2 }, room = { U * 5.5, U * 3, 2 }, dir = { 0, 0, 1 }, cone = 0.1, speed = 1.8, rough = 0.2, size = { 0.08, 0.02 } })
  for i = 0, 2 do lamp({ x + (i - 1) * U * 3, y - 10, U * 0.8 }, E.mid, 0.9 * a, 2.6) end
end

-- ------- in

function M.has(motif) return type(motif) == "string" and MOTIF[motif] ~= nil end

-- Queue one effect's frame.  `spec` is Battlefield.motifSpec's.
function M.play(spec)
  if not M.has(spec.motif) then return false end
  local weight = clamp(tonumber(spec.weight) or 3, 0, 5)
  local total = tonumber(spec.span) or 1.2
  local ax, ay = Stage.ground(spec.ox, spec.oy + 27)
  local bx, by = Stage.ground(spec.x, spec.y + 27)
  local high = 27 / Stage.COS
  local dx, dy = bx - ax, by - ay
  local d = sqrt(dx * dx + dy * dy)
  local own = d < 1
  if own then dx, dy, d = spec.facing or 1, 0, 1 end
  local variant = floor(tonumber(spec.variant) or 0) % 256
  local type_ = spec.palette or "NORMAL"
  local flat = Vfx.palette(type_)
  local light = LIGHT[type_]
  local hue = ((variant % 11) / 10 - 0.5) * 0.22
  local function turn(c) return { c[1] * (1 + hue * 0.6), c[2] * (1 - abs(hue) * 0.25), c[3] * (1 - hue * 0.6) } end
  E = {
    now = clamp(spec.t, 0, 1) * total, span = total, hit = clamp(tonumber(spec.hit) or 0.42, 0.1, 0.9) * total,
    U = 43 * clamp(tonumber(spec.scale) or 1, 0.8, 1.35), weight = weight, power = weight / 5,
    strikes = clamp(floor(tonumber(spec.strikes) or 1), 1, 4),
    variant = variant, var = variant / 256 * TAU, spin = variant % 2 == 0 and 1 or -1, tilt = ((variant % 7) / 6 - 0.5) * 0.7,
    seed = floor(tonumber(spec.seed) or 0) + variant, own = own or spec.delivery == "self",
    O = { ax, ay, high }, T = { bx, by, high }, dist = d, dx = dx / d, dy = dy / d, yaw = atan2(dy, dx), face = dx < 0 and -1 or 1,
    type = type_, kit = MADE_OF[type_] or "mind",
    hot = turn(light and light[1] or mul(flat[1], 2.4)), mid = turn(light and light[2] or mul(flat[2], 1.8)), cold = turn(light and light[3] or mul(flat[3], 1.0)),
    skin = turn(mix(flat[2], flat[1], 0.25)), dust = { 0.62, 0.50, 0.36 },
  }
  -- The way the foe is, for a wall between the two.
  E.dir2 = own and (E.face > 0 and -0.35 or pi + 0.35) or E.yaw + pi
  Stage.mood((0.10 + 0.30 * E.power) * span(E.now, 0, 0.2) * (1 - span(E.now, E.span - 0.35, E.span)), { 0.42, 0.42, 0.54 })
  Stage.time(E.now)
  MOTIF[spec.motif]()
  return true
end

return M
