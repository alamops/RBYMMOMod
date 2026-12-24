-- The signature effects: what each motif of src/MoveMotif.lua looks like.
--
-- src/Battlefield.lua calls in twice a frame for a `vfx` record that carries a
-- `motif`: `backdrop` under the monsters (the field darkening, cracks, the pool
-- a hex opens) and `draw` over them.  Everything is original vector work, drawn
-- from the move's palette -- no texture, no frame and no table comes from a
-- cart, and none ships.
--
-- **One clock.**  `t` is 0..1 over the record's life and `hit` is where in it
-- the blow lands.  Every motif reads the same two numbers off that: `w`, the
-- wind-up, 0..1 up to the hit; and `p`, the aftermath, 0..1 from it (negative
-- before).  The screens flash the defender at the hit, so a motif that lands
-- at w == 1 lands on the flash.
--
-- **Deterministic**, like the catalogue: every scatter is a hash of the
-- emission's seed, so everybody in a fight sees one picture.
--
-- **Gentle on the eyes.**  The brightening at a hit is one swell per blow,
-- never a strobe, and its strength is capped (FLASH_MAX).
--
-- Pure of the engine and the mod facade; `gfx` is love.graphics or a stand-in.
-- A stand-in without newMesh gets stacked circles for a glow.

local need = ...
local Vfx = need("Vfx")

local M = {}

local sin, cos, pi, abs = math.sin, math.cos, math.pi, math.abs
local floor, max, min, sqrt = math.floor, math.max, math.min, math.sqrt
local atan2 = math.atan2 or math.atan
local TAU = pi * 2

M.FLASH_MAX = 0.42

local function clamp(v, lo, hi) return v < lo and lo or (v > hi and hi or v) end
-- 0..1 as `v` runs from `a` to `b`.
local function span(v, a, b) return clamp((v - a) / (b - a), 0, 1) end
local function lerp(a, b, u) return a + (b - a) * u end
local function out3(u) u = 1 - u; return 1 - u * u * u end
local function in2(u) return u * u end
-- Up fast, down slow: 0 at both ends.
local function swell(u, peak)
  if u <= 0 or u >= 1 then return 0 end
  if u < peak then return u / peak end
  return 1 - (u - peak) / (1 - peak)
end

-- ------- state for one call
--
-- One table, refilled by `begin`: a frame can hold several effects and each
-- primitive below is called hundreds of times, so nothing here allocates per
-- particle.
local A = {}
local gfx

local WHITE = { 1, 1, 1 }

local function color(c, a) gfx.setColor(c[1], c[2], c[3], clamp(a, 0, 1)) end
local function width(w) if gfx.setLineWidth then gfx.setLineWidth(max(0.5, w)) end end
local function additive() if gfx.setBlendMode then gfx.setBlendMode("add", "alphamultiply") end end
local function normal() if gfx.setBlendMode then gfx.setBlendMode("alpha", "alphamultiply") end end
-- A scatter for particle `i`.  Vfx.rand01 is linear in its inputs, so a run of
-- neighbours falls on a line; the product of the two halves breaks that up.
-- Whole numbers under 2^53 throughout, so exact on every interpreter.
local function rnd(i, salt)
  local h = (i * 7919 + salt * 104729 + A.seed * 1299709 + 1013) % 2147483647
  for _ = 1, 3 do
    local high = floor(h / 32768)
    h = (h * 48271 + (h - high * 32768) * high) % 2147483647
  end
  return h / 2147483647
end

-- ------- soft light
--
-- Two unit meshes, built once per graphics module: a disc and a bar whose
-- alpha runs out to nothing at the rim.

local discMesh, barMesh, taperMesh, meshFor = nil, nil, nil, nil

local function meshes()
  if meshFor == gfx then return end
  meshFor, discMesh, barMesh, taperMesh = gfx, nil, nil, nil
  if type(gfx.newMesh) ~= "function" then return end
  pcall(function()
    local fan = { { 0, 0, 0, 0, 1, 1, 1, 1 } }
    -- A mid ring keeps the falloff round-shouldered rather than a cone.
    for i = 0, 32 do
      local a = i / 32 * TAU
      fan[#fan + 1] = { cos(a), sin(a), 0, 0, 1, 1, 1, 0 }
    end
    local made = gfx.newMesh(fan, "fan", "static")
    if type(made) == "userdata" then discMesh = made end
    local bar = gfx.newMesh({
      { 0, -1, 0, 0, 1, 1, 1, 0 }, { 1, -1, 0, 0, 1, 1, 1, 0 },
      { 0, 0, 0, 0, 1, 1, 1, 1 }, { 1, 0, 0, 0, 1, 1, 1, 1 },
      { 0, 1, 0, 0, 1, 1, 1, 0 }, { 1, 1, 0, 0, 1, 1, 1, 0 },
    }, "strip", "static")
    if type(bar) == "userdata" then barMesh = bar end
    -- The same bar with soft ends, for one wide enough to show them.
    local tri = {}
    local stops = { { 0, 0 }, { 0.12, 1 }, { 0.92, 1 }, { 1, 0 } }
    for i = 1, 3 do
      local a, b = stops[i], stops[i + 1]
      for side = -1, 1, 2 do
        local a0, b0 = { a[1], 0, 0, 0, 1, 1, 1, a[2] }, { b[1], 0, 0, 0, 1, 1, 1, b[2] }
        local a1, b1 = { a[1], side, 0, 0, 1, 1, 1, 0 }, { b[1], side, 0, 0, 1, 1, 1, 0 }
        for _, v in ipairs({ a0, b0, a1, a1, b0, b1 }) do tri[#tri + 1] = v end
      end
    end
    local tapered = gfx.newMesh(tri, "triangles", "static")
    if type(tapered) == "userdata" then taperMesh = tapered end
  end)
end

local function glow(x, y, r, c, a, ry)
  if a <= 0.01 or r <= 0.5 then return end
  if discMesh then
    color(c, a)
    gfx.draw(discMesh, x, y, 0, r, ry or r)
    color(c, a * 0.6)
    gfx.draw(discMesh, x, y, 0, r * 0.55, (ry or r) * 0.55)
  else
    for i = 1, 4 do
      color(c, a * 0.3)
      gfx.ellipse("fill", x, y, r * i / 4, (ry or r) * i / 4)
    end
  end
end

local function softLine(x0, y0, x1, y1, w, c, a)
  if a <= 0.01 or w <= 0.2 then return end
  color(c, a)
  if barMesh then
    local dx, dy = x1 - x0, y1 - y0
    gfx.draw(w > 9 and taperMesh or barMesh, x0, y0, atan2(dy, dx), sqrt(dx * dx + dy * dy), w)
  else
    width(w)
    gfx.line(x0, y0, x1, y1)
  end
end

local function ring(x, y, r, w, c, a, ry)
  if a <= 0.01 or r <= 0.5 then return end
  width(w)
  color(c, a)
  gfx.ellipse("line", x, y, r, ry or r)
end

-- ------- solid shapes

local function rot(x, y, lx, ly, c, s) return x + lx * c - ly * s, y + lx * s + ly * c end

-- A spindle: closed at both ends, `w` thick at `at` of its length.
local function spindle(x0, y0, x1, y1, w, at)
  local dx, dy = x1 - x0, y1 - y0
  local len = sqrt(dx * dx + dy * dy)
  if len < 0.5 then return end
  local nx, ny = -dy / len * w, dx / len * w
  local mx, my = x0 + dx * at, y0 + dy * at
  gfx.polygon("fill", x0, y0, mx + nx, my + ny, x1, y1, mx - nx, my - ny)
end

-- A crescent from angle a0 to a1, thickest in the middle.
local function crescent(x, y, r, a0, a1, thick, c, a, ry)
  if a <= 0.01 then return end
  color(c, a)
  ry = ry or r
  local n = 14
  local px, py, qx, qy
  for i = 0, n do
    local u = i / n
    local ang = a0 + (a1 - a0) * u
    local half = sin(u * pi) * thick * 0.5
    local ox, oy = x + cos(ang) * (r + half), y + sin(ang) * (ry + half)
    local ix, iy = x + cos(ang) * (r - half), y + sin(ang) * (ry - half)
    if px then
      -- Two triangles: a closed end is a triangle, which polygon() refuses as
      -- a quad with a repeated corner on some drivers.
      if i > 1 then gfx.polygon("fill", px, py, ox, oy, qx, qy) end
      if i < n then gfx.polygon("fill", qx, qy, ox, oy, ix, iy) end
    end
    px, py, qx, qy = ox, oy, ix, iy
  end
end

-- One jagged discharge: a soft body, a mid stroke and a white core.
local BOLT = {}
local function bolt(x0, y0, x1, y1, kick, salt, w, a)
  if a <= 0.02 then return end
  local dx, dy = x1 - x0, y1 - y0
  local len = sqrt(dx * dx + dy * dy)
  if len < 1 then return end
  local nx, ny = -dy / len, dx / len
  local segs = clamp(floor(len / 14), 4, 14)
  for i = 0, segs do
    local u = i / segs
    local off = (i == 0 or i == segs) and 0 or (rnd(i, salt) - 0.5) * 2 * kick
    BOLT[i * 2 + 1], BOLT[i * 2 + 2] = x0 + dx * u + nx * off, y0 + dy * u + ny * off
  end
  for i = #BOLT, segs * 2 + 3, -1 do BOLT[i] = nil end
  if gfx.setLineJoin then gfx.setLineJoin("bevel") end
  for i = 0, segs - 1 do
    softLine(BOLT[i * 2 + 1], BOLT[i * 2 + 2], BOLT[i * 2 + 3], BOLT[i * 2 + 4], w * 4.5, A.mid, a * 0.35)
  end
  width(w * 1.9); color(A.mid, a * 0.8); gfx.line(BOLT)
  width(w * 0.8); color(WHITE, a); gfx.line(BOLT)
  if gfx.setLineJoin then gfx.setLineJoin("miter") end
  return BOLT
end

local STAR = {}
local function star(x, y, r, ang, points, inner)
  points = points or 4
  inner = inner or 0.26
  -- Concave, so drawn as spokes about the centre rather than one polygon.
  local step = pi / points
  for i = 0, points - 1 do
    local a = ang + i * step * 2
    STAR[1], STAR[2] = x + cos(a) * r, y + sin(a) * r
    STAR[3], STAR[4] = x + cos(a + step) * r * inner, y + sin(a + step) * r * inner
    STAR[5], STAR[6] = x, y
    STAR[7], STAR[8] = x + cos(a - step) * r * inner, y + sin(a - step) * r * inner
    gfx.polygon("fill", STAR)
  end
end

-- ------- matter
--
-- One piece of what the type is made of.  Every motif throws, trails and
-- scatters this rather than a dot, so a WATER punch splashes and a GRASS one
-- sheds leaves.  `ang` is where it points.

local MATTER = {}

MATTER.flame = function(x, y, r, ang, a)
  local c, s = cos(ang + pi / 2), sin(ang + pi / 2)
  local function tongue(k, col, al)
    color(col, al)
    local tx, ty = rot(x, y, 0, -r * 1.9 * k, c, s)
    local lx, ly = rot(x, y, -r * 0.78 * k, r * 0.1, c, s)
    local rx, ry = rot(x, y, r * 0.78 * k, r * 0.1, c, s)
    gfx.polygon("fill", tx, ty, rx, ry, lx, ly)
    gfx.circle("fill", x, y + 0, r * 0.8 * k)
  end
  tongue(1, A.mid, a * 0.75)
  tongue(0.55, A.core, a)
end

MATTER.drop = function(x, y, r, ang, a)
  color(A.mid, a * 0.9)
  local c, s = cos(ang), sin(ang)
  gfx.circle("fill", x, y, r * 0.8)
  local tx, ty = rot(x, y, -r * 2.1, 0, c, s)
  local lx, ly = rot(x, y, 0, r * 0.78, c, s)
  local rx, ry = rot(x, y, 0, -r * 0.78, c, s)
  gfx.polygon("fill", tx, ty, lx, ly, rx, ry)
  color(WHITE, a * 0.85)
  gfx.circle("fill", x - r * 0.2, y - r * 0.25, r * 0.28)
end

MATTER.leaf = function(x, y, r, ang, a)
  local c, s = cos(ang), sin(ang)
  local tx, ty = rot(x, y, r * 1.7, 0, c, s)
  local bx, by = rot(x, y, -r * 1.3, 0, c, s)
  local ux, uy = rot(x, y, 0.1 * r, -r * 0.72, c, s)
  local lx, ly = rot(x, y, 0.1 * r, r * 0.72, c, s)
  color(A.mid, a); gfx.polygon("fill", tx, ty, ux, uy, bx, by)
  color(A.edge, a); gfx.polygon("fill", tx, ty, lx, ly, bx, by)
  width(max(0.8, r * 0.16)); color(A.core, a * 0.9); gfx.line(bx, by, tx, ty)
end

MATTER.spark = function(x, y, r, ang, a)
  color(A.mid, a * 0.6); star(x, y, r * 1.7, ang, 4, 0.2)
  color(WHITE, a); star(x, y, r * 0.95, ang, 4, 0.25)
end

MATTER.shard = function(x, y, r, ang, a)
  local c, s = cos(ang), sin(ang)
  local tx, ty = rot(x, y, r * 1.9, 0, c, s)
  local bx, by = rot(x, y, -r * 1.1, 0, c, s)
  local ux, uy = rot(x, y, 0, -r * 0.6, c, s)
  local lx, ly = rot(x, y, 0, r * 0.6, c, s)
  color(A.core, a); gfx.polygon("fill", tx, ty, ux, uy, bx, by)
  color(A.mid, a); gfx.polygon("fill", tx, ty, bx, by, lx, ly)
end

MATTER.chunk = function(x, y, r, ang, a)
  local c, s = cos(ang), sin(ang)
  local x1, y1 = rot(x, y, r * 1.1, r * 0.1, c, s)
  local x2, y2 = rot(x, y, r * 0.4, r, c, s)
  local x3, y3 = rot(x, y, -r * 0.8, r * 0.7, c, s)
  local x4, y4 = rot(x, y, -r, -r * 0.5, c, s)
  local x5, y5 = rot(x, y, r * 0.3, -r, c, s)
  color(A.edge, a); gfx.polygon("fill", x1, y1, x2, y2, x3, y3, x4, y4, x5, y5)
  color(A.mid, a); gfx.polygon("fill", x1, y1, x, y, x4, y4, x5, y5)
  color(A.core, a * 0.7); gfx.polygon("fill", x5, y5, x1, y1, x, y)
end

MATTER.bubble = function(x, y, r, ang, a)
  color(A.mid, a * 0.5); gfx.circle("fill", x, y, r)
  width(max(0.8, r * 0.2)); color(A.core, a * 0.9); gfx.circle("line", x, y, r)
  color(WHITE, a); gfx.circle("fill", x - r * 0.35, y - r * 0.35, r * 0.25)
end

MATTER.wisp = function(x, y, r, ang, a)
  local c, s = cos(ang), sin(ang)
  for i = 3, 1, -1 do
    color(i == 1 and A.core or A.mid, a * (0.75 - i * 0.18))
    gfx.circle("fill", x - c * r * 0.75 * (i - 1), y - s * r * 0.75 * (i - 1), r * (1.15 - i * 0.22))
  end
end

MATTER.smoke = function(x, y, r, ang, a)
  glow(x, y, r * 2.4, A.dark, a)
  glow(x - r * 0.3, y - r * 0.4, r * 1.5, A.mid, a * 0.8)
end

MATTER.mote = function(x, y, r, ang, a)
  glow(x, y, r * 2.2, A.mid, a * 0.6)
  color(A.core, a); gfx.circle("fill", x, y, r * 0.55)
end

MATTER.heart = function(x, y, r, ang, a)
  color(A.mid, a)
  gfx.circle("fill", x - r * 0.42, y - r * 0.25, r * 0.52)
  gfx.circle("fill", x + r * 0.42, y - r * 0.25, r * 0.52)
  gfx.polygon("fill", x - r * 0.88, y - r * 0.02, x + r * 0.88, y - r * 0.02, x, y + r)
  color(WHITE, a * 0.8); gfx.circle("fill", x - r * 0.42, y - r * 0.4, r * 0.18)
end

MATTER.feather = function(x, y, r, ang, a)
  local c, s = cos(ang), sin(ang)
  local tx, ty = rot(x, y, r * 2, 0, c, s)
  local bx, by = rot(x, y, -r * 1.8, 0, c, s)
  local ux, uy = rot(x, y, r * 0.5, -r * 0.55, c, s)
  local lx, ly = rot(x, y, r * 0.2, r * 0.45, c, s)
  color(A.core, a); gfx.polygon("fill", tx, ty, ux, uy, bx, by, lx, ly)
  width(max(0.8, r * 0.14)); color(A.edge, a * 0.8); gfx.line(bx, by, tx, ty)
end

MATTER.bit = function(x, y, r, ang, a)
  color(A.mid, a)
  local c, s = cos(ang) * r * 2.4, sin(ang) * r * 2.4
  spindle(x - c, y - s, x + c * 0.5, y + s * 0.5, r * 0.45, 0.8)
  color(WHITE, a * 0.9); gfx.circle("fill", x, y, r * 0.35)
end

MATTER.scale = function(x, y, r, ang, a)
  local c, s = cos(ang), sin(ang)
  local x1, y1 = rot(x, y, r * 1.5, 0, c, s)
  local x2, y2 = rot(x, y, 0, r * 0.8, c, s)
  local x3, y3 = rot(x, y, -r, 0, c, s)
  local x4, y4 = rot(x, y, 0, -r * 0.8, c, s)
  color(A.mid, a); gfx.polygon("fill", x1, y1, x2, y2, x3, y3, x4, y4)
  color(A.core, a); gfx.polygon("fill", x1, y1, x, y, x4, y4)
end

-- palette -> what flies, and whether it is light (drawn additively).
local MADE_OF = {
  NORMAL = "spark", FIGHTING = "bit", FLYING = "feather", POISON = "bubble",
  GROUND = "chunk", ROCK = "chunk", BUG = "scale", GHOST = "wisp",
  STEEL = "shard", FIRE = "flame", WATER = "drop", GRASS = "leaf",
  ELECTRIC = "spark", PSYCHIC = "mote", ICE = "shard", DRAGON = "scale",
  DARK = "smoke", FAIRY = "heart", HEAL = "spark", CURE = "mote",
  BUFF = "spark", DEBUFF = "smoke",
}
local LIGHT = { flame = true, spark = true, mote = true, bit = true }

local function matter(x, y, r, ang, a)
  if a > 0.02 and r > 0.3 then A.matter(x, y, r, ang, a) end
end
-- Solid matter is painted; light is added.
local function matterMode() if A.isLight then additive() else normal() end end

-- ------- shared phrases

-- Light and matter drawn in to a point: something is about to happen.
local function gather(x, y, r, u, n)
  if u <= 0 or u >= 1 then return end
  additive()
  glow(x, y, r * (0.3 + u * 0.7), A.mid, 0.5 * u)
  glow(x, y, r * 0.4 * u, WHITE, 0.8 * u)
  for i = 1, n or 12 do
    local v = (u * 1.6 + rnd(i, 11)) % 1
    local ang = rnd(i, 12) * TAU + v * 1.5 * A.spin
    local d = r * (1.9 - v * 1.8)
    local px, py = x + cos(ang) * d, y + sin(ang) * d
    softLine(px, py, x + cos(ang) * (d + r * 0.35), y + sin(ang) * (d + r * 0.35), 1.6, A.core, v * 0.8 * u)
  end
  ring(x, y, r * (1.7 - u * 1.3), 1.5, A.core, u * 0.5)
end

-- Pieces thrown from a point and pulled back down.
local function scatter(x, y, u, n, reach, opt)
  if u <= 0 or u >= 1 then return end
  matterMode()
  local up = opt and opt.up or 0.5
  local gravity = opt and opt.gravity or 1.1
  local size = (opt and opt.size or 1) * A.piece
  local salt = opt and opt.salt or 20
  n = floor(n * 1.6)
  for i = 1, n do
    local ang = i / n * TAU + rnd(i, salt) * 0.9
    local v = reach * (0.45 + rnd(i, salt + 1) * 0.75)
    local d = 0.2 + 0.8 * out3(u)
    local px = x + cos(ang) * v * d
    local py = y + sin(ang) * v * d * 0.8 - up * v * d + gravity * reach * u * u
    matter(px, py, size * (0.6 + rnd(i, salt + 2) * 0.8) * (1 - u * 0.5),
      ang + u * (rnd(i, salt + 3) - 0.5) * 9, (1 - u * u) * min(1, u * 14))
  end
end

-- The blow itself.  `u` is time since it landed, 0..1 over the aftermath.
local function impact(x, y, u, k, opt)
  if u <= 0 or u >= 1 then return end
  local r = A.U * k
  local f = span(u, 0, 0.55)
  additive()
  local flash = min(M.FLASH_MAX, 0.22 + A.power * 0.2) * swell(u, 0.06)
  glow(x, y, r * 3.4, A.mid, flash)
  glow(x, y, r * (1.7 + f), A.mid, 0.8 * (1 - f))
  glow(x, y, r * (0.65 + f * 0.5), WHITE, 0.7 * (1 - f) * (1 - f))
  if not (opt and opt.soft) then
    local n = 9 + floor(A.power * 7)
    for i = 1, n do
      local ang = i / n * TAU + rnd(i, 31) * 0.5 + A.var
      local d0 = r * (0.35 + out3(f) * (0.9 + rnd(i, 32) * 0.7))
      local d1 = d0 + r * (0.5 + rnd(i, 33) * 0.9) * (1 - f)
      color(i % 2 == 0 and WHITE or A.core, (1 - f) * 0.95)
      spindle(x + cos(ang) * d0, y + sin(ang) * d0, x + cos(ang) * d1, y + sin(ang) * d1,
        r * 0.075 * (1 - f * 0.6), 0.3)
    end
  end
  ring(x, y, r * (0.4 + out3(f) * 1.9), 5 * (1 - f) + 0.6, A.core, (1 - f) * 0.9)
  if A.power > 0.45 then
    local g = span(u, 0.08, 0.75)
    ring(x, y, r * (0.3 + out3(g) * 2.9), 3 * (1 - g) + 0.5, A.mid, (1 - g) * 0.7)
  end
  normal()
end

-- What hangs in the air once it is over.
local function linger(x, y, u, n, r, rise)
  if u <= 0 or u >= 1 then return end
  matterMode()
  for i = 1, n do
    local born = rnd(i, 41) * 0.5
    local v = span(u, born, born + 0.5)
    if v > 0 and v < 1 then
      local px = x + (rnd(i, 42) - 0.5) * 2 * r + sin(v * 5 + i) * 4
      local py = y + (rnd(i, 43) - 0.5) * r - (rise or 0.8) * r * v
      matter(px, py, A.piece * (0.35 + rnd(i, 44) * 0.4), -pi / 2 + sin(v * 6 + i) * 0.4, sin(v * pi) * 0.8)
    end
  end
  normal()
end

-- The type's own stuff streaming off something on the move: `dx, dy` is where
-- it is headed, so this trails the other way.
local function wreath(x, y, r, dx, dy, a, n)
  if a <= 0.02 then return end
  matterMode()
  for i = 1, n or 16 do
    local v = (rnd(i, 45) + A.t * (3 + rnd(i, 46) * 2)) % 1
    local o = (rnd(i, 47) - 0.5) * 2 * r * (1 - v * 0.4)
    matter(x - dx * v * r * 3.2 - dy * o, y - dy * v * r * 3.2 + dx * o,
      A.piece * (1.15 - v * 0.7), atan2(dy, dx) + (A.isLight and pi or v * 5), a * (1 - v))
  end
end

-- Dust pushed out along the ground.
local function dust(x, y, u, r)
  if u <= 0 or u >= 1 then return end
  normal()
  for i = 1, 12 do
    local side = i % 2 == 0 and 1 or -1
    local d = out3(u) * r * (0.5 + rnd(i, 51) * 1.1)
    glow(x + side * d, y - rnd(i, 52) * r * 0.3 * u,
      r * (0.16 + rnd(i, 53) * 0.2) * (0.6 + u), i % 3 == 0 and A.core or A.sand, (1 - u) * 0.6,
      r * (0.12 + rnd(i, 53) * 0.14) * (0.6 + u))
  end
end

-- Runs `fn(x, y, u, k)` once per blow: a single strike at the hit, or a flurry
-- walking round the target.  `u` is that blow's own aftermath.
local function blows(fn)
  local n = A.strikes
  if n <= 1 then return fn(A.x, A.y, A.p, 1, A.w, 0) end
  for i = 1, n do
    local lead = (i - 1) / n * 0.55
    local ang = i * 2.4 + A.var
    fn(A.x + cos(ang) * A.U * 0.45, A.y + sin(ang) * A.U * 0.4,
      (A.p - lead) / (1 - lead), 0.72, A.w + (i > 1 and min(0, A.p - lead) or 0), i)
  end
end

-- ------- the motifs

local MOTIF = {}
-- What lies under the monsters, for the few that need the ground.
local UNDER = {}

MOTIF.punch = function()
  blows(function(x, y, u, k, w, n)
    local r = A.U * 0.62 * k
    local arrive = in2(span(w, 0.35, 1))
    local a = u > 0 and 1 - span(u, 0.22, 0.45) or span(w, 0.25, 0.5)
    local side = (n % 2 == 0) and 0 or -0.5
    local d = (1 - arrive) * A.U * 3.4
    local dx, dy = cos(A.ang + side), sin(A.ang + side)
    local fx, fy = x - dx * d, y - dy * d
    if u <= 0 then
      additive()
      for i = 1, 7 do
        local o = (i - 4) * r * 0.32
        softLine(fx - dy * o - dx * r, fy + dx * o - dy * r,
          fx - dy * o - dx * r * (2 + rnd(i, 61) * 3) , fy + dx * o - dy * r * (2 + rnd(i, 61) * 3),
          2.2, A.core, arrive * 0.8)
      end
      glow(fx, fy, r * 2.4, A.mid, 0.55 * a)
    end
    wreath(fx, fy, r, dx, dy, a * (u > 0 and 0.6 or arrive), 20)
    impact(x, y, u, 1.15 * k)
    normal()
    -- The fist: a block of knuckles facing the way it travels.
    local pop = r * (1 + (u > 0 and out3(span(u, 0, 0.12)) * 0.35 or 0))
    local c, s = dx, dy
    local flip = dx < 0 and -1 or 1
    for pass = 1, 2 do
      local g = pass == 1 and 1.16 or 1
      color(pass == 1 and A.edge or A.mid, a)
      local x1, y1 = rot(fx, fy, -pop * 0.9 * g, -pop * 0.72 * g, c, s)
      local x2, y2 = rot(fx, fy, pop * 0.4 * g, -pop * 0.86 * g, c, s)
      local x3, y3 = rot(fx, fy, pop * 0.4 * g, pop * 0.86 * g, c, s)
      local x4, y4 = rot(fx, fy, -pop * 0.9 * g, pop * 0.72 * g, c, s)
      gfx.polygon("fill", x1, y1, x2, y2, x3, y3, x4, y4)
      for i = 0, 3 do
        local kx, ky = rot(fx, fy, pop * 0.42, (i - 1.5) * pop * 0.46, c, s)
        color(pass == 1 and A.edge or A.core, a)
        gfx.circle("fill", kx, ky, pop * 0.29 * g)
      end
    end
    color(A.edge, a)
    local tx, ty = rot(fx, fy, -pop * 0.25, flip * pop * 0.5, c, s)
    local ux, uy = rot(fx, fy, pop * 0.4, flip * pop * 0.12, c, s)
    width(pop * 0.42); gfx.line(tx, ty, ux, uy)
    color(A.core, a); width(pop * 0.24); gfx.line(tx, ty, ux, uy)
    scatter(x, y, u, 9, A.U * 2.1 * k)
  end)
end

MOTIF.kick = function()
  blows(function(x, y, u, k, w)
    local r = A.U * 1.55 * k
    local sweep = u > 0 and 1 or in2(span(w, 0.45, 1))
    local a = u > 0 and 1 - span(u, 0.1, 0.5) or 1
    local a0 = pi * 0.85
    local a1 = a0 - pi * 1.15 * sweep
    if A.dir < 0 then a0, a1 = pi - a0, pi - a1 end
    additive()
    if sweep > 0.02 then
      crescent(x, y, r * 1.06, a0, a1, r * 0.62, A.edge, a * 0.5)
      crescent(x, y, r, a0, a1, r * 0.42, A.mid, a * 0.9)
      crescent(x, y, r * 0.97, a0, a1, r * 0.16, WHITE, a)
      if u <= 0 then
        glow(x + cos(a1) * r, y + sin(a1) * r, r * 0.6, A.core, 0.9)
      end
    end
    if u <= 0 and sweep > 0.02 then
      wreath(x + cos(a1) * r, y + sin(a1) * r, r * 0.4, sin(a1) * A.dir, -cos(a1) * A.dir, 1, 18)
    end
    impact(x, y, u, 1.15 * k)
    scatter(x, y, u, 10, A.U * 2.3 * k, { up = 0.9 })
  end)
end

-- One gash along a slight curve: dark lips, colour, white heart.
local function gash(x, y, ang, len, w, grow, a)
  if grow <= 0 or a <= 0 then return end
  local c, s = cos(ang), sin(ang)
  local x0, y0 = x - c * len / 2, y - s * len / 2
  local x1, y1 = x0 + c * len * grow, y0 + s * len * grow
  normal(); color(A.edge, a * 0.75); spindle(x0, y0, x1, y1, w * 1.5, 0.62)
  additive(); softLine(x0, y0, x1, y1, w * 3.2, A.mid, a * 0.5)
  normal(); color(A.mid, a); spindle(x0, y0, x1, y1, w, 0.62)
  color(WHITE, a); spindle(x0, y0, x1, y1, w * 0.45, 0.62)
end

MOTIF.claw = function()
  blows(function(x, y, u, k, w, n)
    local r = A.U * k
    local lean = (n % 2 == 0) and A.dir or -A.dir
    local ang = pi / 2 + lean * (0.55 + A.var * 0.05)
    if u <= 0 then
      -- The glint before it comes down.
      local g = span(w, 0.5, 1)
      additive(); color(WHITE, sin(g * pi))
      star(x - cos(ang) * r * 1.3, y - sin(ang) * r * 1.3, r * 0.7 * sin(g * pi), g * 2, 4, 0.12)
    end
    impact(x, y, u, 0.9 * k, { soft = true })
    for i = -1, 1 do
      local grow = out3(span(u, (i + 1) * 0.035, 0.16 + (i + 1) * 0.035))
      gash(x + i * r * 0.62, y + abs(i) * r * 0.12, ang + i * 0.07, r * (3 - abs(i) * 0.5), r * 0.15,
        grow, 1 - span(u, 0.35, 0.7))
    end
    scatter(x, y, u, 8, A.U * 1.8 * k, { gravity = 1.4 })
  end)
end

MOTIF.slash = function()
  blows(function(x, y, u, k, w, n)
    local r = A.U * 1.9 * k
    local cuts = (A.strikes > 1 or A.weight < 3) and 1 or 2
    if u <= 0 then
      local g = span(w, 0.4, 1)
      additive()
      softLine(x - A.dir * r * 1.4, y - r * 0.8, x - A.dir * r * (1.4 - g * 0.5), y - r * (0.8 - g * 0.3), 2.5, WHITE, g)
      glow(x - A.dir * r * 1.2, y - r * 0.7, r * 0.5 * g, A.core, g * 0.8)
    end
    additive()
    for i = 1, cuts do
      local v = u - (i - 1) * 0.13
      local grow = out3(span(v, 0, 0.16))
      local a = 1 - span(v, 0.22, 0.6)
      if v > 0 and a > 0 then
        local turn = ((i + n) % 2 == 0) and 1 or -1
        -- The arc's centre sits off to one side so its belly crosses the target.
        local cx = x - turn * A.dir * r * 0.95
        local mid0 = turn * A.dir > 0 and 0 or pi
        local a0 = mid0 - 1.05 + A.tilt
        local a1 = a0 + 2.1 * grow
        normal()
        crescent(cx, y, r * 1.02, a0, a1, r * 0.40, A.edge, a * 0.85)
        crescent(cx, y, r, a0, a1, r * 0.25, A.mid, a)
        crescent(cx, y, r * 0.99, a0, a1, r * 0.09, WHITE, a)
        additive()
        crescent(cx, y, r, a0, a1, r * 0.7, A.mid, a * 0.3)
        wreath(cx + cos(a1) * r, y + sin(a1) * r, r * 0.3, -sin(a1), cos(a1), a, 12)
        additive()
        if grow < 1 then glow(cx + cos(a1) * r, y + sin(a1) * r, r * 0.45, WHITE, 0.9) end
      end
    end
    impact(x, y, u, 0.95 * k, { soft = true })
    scatter(x, y, u, 9, A.U * 2.2 * k)
  end)
end

local function jaw(x, y, r, up, a)
  local dir = up and -1 or 1
  local teeth = 5
  color(A.edge, a)
  crescent(x, y + dir * r * 0.2, r * 1.05, up and pi * 1.02 or -pi * 0.02, up and pi * 1.98 or pi * 1.02, r * 0.5, A.edge, a, r * 0.75)
  crescent(x, y + dir * r * 0.2, r * 1.05, up and pi * 1.05 or -pi * 0.05 + pi * 0.1, up and pi * 1.95 or pi * 0.95, r * 0.26, A.mid, a, r * 0.75)
  for i = 1, teeth do
    local u = (i - 0.5) / teeth * 2 - 1
    local bx = x + u * r * 0.92
    local by = y + dir * (r * 0.2 + sqrt(max(0, 1 - u * u)) * r * 0.62)
    local len = r * ((i == 1 or i == teeth) and 0.95 or 0.62)
    local half = r * 0.19
    color(A.edge, a); gfx.polygon("fill", bx - half * 1.3, by, bx + half * 1.3, by, bx, by - dir * len * 1.14)
    color(WHITE, a); gfx.polygon("fill", bx - half, by, bx + half, by, bx, by - dir * len)
  end
end

MOTIF.bite = function()
  blows(function(x, y, u, k, w)
    local r = A.U * 1.15 * k
    local shut = u > 0 and 1 or in2(span(w, 0.55, 1))
    local a = u > 0 and 1 - span(u, 0.25, 0.5) or span(w, 0.1, 0.45)
    local gap = (1 - shut) * r * 1.5
    additive(); glow(x, y, r * 2.2, A.mid, 0.4 * a)
    impact(x, y, u, k)
    normal()
    jaw(x, y - gap - r * 0.1, r, true, a)
    jaw(x, y + gap + r * 0.1, r, false, a)
    scatter(x, y, u, 9, A.U * 2.1 * k)
  end)
end

MOTIF.drill = function()
  blows(function(x, y, u, k, w)
    local r = A.U * 0.62 * k
    local go = in2(span(w, 0.3, 1))
    local a = u > 0 and 1 - span(u, 0.3, 0.55) or span(w, 0.15, 0.4)
    local push = u > 0 and out3(span(u, 0, 0.3)) * r * 0.7 or -(1 - go) * A.U * 3
    local c, s = A.dx, A.dy
    local tipx, tipy = x + c * (push + r * 0.4), y + s * (push + r * 0.4)
    additive(); glow(tipx, tipy, r * 2.6, A.mid, 0.6 * a)
    normal()
    -- A cone, then bands wound round it that slide as it turns.
    local len = r * 3.4
    local bx, by = tipx - c * len, tipy - s * len
    color(A.edge, a); gfx.polygon("fill", tipx + c * 3, tipy + s * 3, bx - s * r * 1.12, by + c * r * 1.12, bx + s * r * 1.12, by - c * r * 1.12)
    color(A.mid, a); gfx.polygon("fill", tipx, tipy, bx - s * r, by + c * r, bx + s * r, by - c * r)
    local turn = (A.t * 9) % 1
    for i = 0, 4 do
      local v = (i + turn) / 5
      local h = r * v
      local px, py = tipx - c * len * v, tipy - s * len * v
      local qx, qy = tipx - c * len * min(1, v + 0.12), tipy - s * len * min(1, v + 0.12)
      color(A.core, a * 0.95)
      width(max(1, r * 0.2 * v + 0.8))
      gfx.line(px - s * h, py + c * h, qx + s * h * 1.1, qy - c * h * 1.1)
    end
    wreath(bx, by, r, c, s, a * 0.9, 16)
    additive()
    for i = 1, 3 do
      local v = (A.t * 5 + i / 3) % 1
      local px, py = lerp(bx, tipx, v), lerp(by, tipy, v)
      ring(px, py, r * (1.7 - v), 1.6, A.core, a * (1 - v) * 0.8)
    end
    if u > 0 and u < 0.45 then
      for i = 1, 10 do
        local v = (u * 6 + rnd(i, 71)) % 1
        local g = A.ang + pi + (rnd(i, 72) - 0.5) * 2.2
        softLine(tipx + cos(g) * v * r * 3, tipy + sin(g) * v * r * 3,
          tipx + cos(g) * (v * r * 3 + r), tipy + sin(g) * (v * r * 3 + r), 2, WHITE, (1 - v) * a)
      end
    end
    impact(x, y, u, k, { soft = true })
    scatter(x, y, u, 9, A.U * 2.1 * k)
  end)
end

MOTIF.whip = function()
  blows(function(x, y, u, k, w, n)
    wreath(lerp(A.ox, x, u > 0 and 1 or out3(span(w, 0.35, 1))), lerp(A.oy, y, u > 0 and 1 or out3(span(w, 0.35, 1))),
      A.U * 0.4, A.dx, A.dy, u > 0 and 1 - span(u, 0, 0.3) or span(w, 0.35, 0.5), 14)
    local reach = u > 0 and 1 or out3(span(w, 0.35, 1))
    local a = u > 0 and 1 - span(u, 0.12, 0.5) or span(w, 0.2, 0.4)
    local bend = (n % 2 == 0) and -1 or 1
    for ghost = 2, 0, -1 do
      local e = max(0, reach - ghost * 0.12)
      local px, py
      for i = 0, 22 do
        local v = i / 22
        -- A wave runs down the lash and flattens as it lands.
        local wave = sin(v * pi * 1.6 - e * 5) * (1 - e * 0.75) * v
        local sag = sin(v * pi) * A.U * 1.5 * bend * (1 - e * 0.45)
        local lx = A.ox + (x - A.ox) * v * e
        local ly = A.oy + (y - A.oy) * v * e - sag + wave * A.U * 2.2
        if px then
          local thick = A.U * 0.36 * (1 - v * 0.7) * k
          local al = a * (ghost == 0 and 1 or 0.22)
          if ghost == 0 then
            normal(); width(thick + 3); color(A.edge, al); gfx.line(px, py, lx, ly)
            width(thick + 0.5); color(A.mid, al); gfx.line(px, py, lx, ly)
            width(max(0.8, thick * 0.35)); color(A.core, al); gfx.line(px, py, lx, ly)
          else
            additive(); softLine(px, py, lx, ly, thick * 1.6, A.mid, al)
          end
        end
        px, py = lx, ly
      end
    end
    impact(x, y, u, k)
    scatter(x, y, u, 9, A.U * 2 * k)
  end)
end

MOTIF.wing = function()
  local x, y, u = A.x, A.y, A.p
  local r = A.U * 2.1
  local open = A.w < 1 and out3(span(A.w, 0.25, 0.8)) or 1
  local fold = u > 0 and out3(span(u, 0, 0.25)) or 0
  local a = u > 0 and 1 - span(u, 0.25, 0.6) or span(A.w, 0.1, 0.4)
  -- Two spread wings behind the blow, beating down through it.
  additive()
  glow(x, y, r * 1.2, A.mid, 0.35 * a)
  for side = -1, 1, 2 do
    for i = 0, 6 do
      local v = i / 6
      local ang = -pi / 2 + side * (0.35 + v * 1.25 * open + fold * 0.8)
      local len = r * (1.25 - v * 0.62) * open
      local bx, by = x + side * r * 0.12, y - r * 0.1 + v * r * 0.18
      local tx, ty = bx + cos(ang) * len, by + sin(ang) * len
      normal(); color(A.edge, a * 0.7); spindle(bx, by, tx, ty, r * 0.13, 0.7)
      color(i % 2 == 0 and A.core or A.mid, a * 0.95); spindle(bx, by, tx, ty, r * 0.095, 0.7)
    end
  end
  impact(x, y, u, 1.1)
  additive()
  for i = 1, 5 do
    local v = span(u, i * 0.03, 0.4 + i * 0.05)
    if v > 0 and v < 1 then
      crescent(x + A.dir * v * r * 0.5, y, r * (0.5 + v * 0.9 + i * 0.06), -0.8 + A.tilt, 0.8 + A.tilt, 7 * (1 - v), A.core, (1 - v) * 0.8)
    end
  end
  scatter(x, y, u, 14, A.U * 2.6, { gravity = 0.5, up = 0.4 })
end

UNDER.cracks = function(k, a)
  -- Fissures in the dirt, forking away from where it struck.
  local x, y = A.x, A.ground
  local r = A.U * k
  normal()
  color({ 0, 0, 0 }, a * 0.35)
  gfx.ellipse("fill", x, y, r * 1.1, r * 0.34)
  local arms = 7
  for i = 1, arms do
    local ang = i / arms * TAU + rnd(i, 81) * 0.6
    local px, py = x, y
    local open = out3(span(A.p, 0, 0.22))
    for j = 1, 5 do
      local d = r * 0.5 * j * open * (0.7 + rnd(i, 82) * 0.6)
      local wob = ang + (rnd(i * 7 + j, 83) - 0.5) * 0.7
      local qx, qy = x + cos(wob) * d, y + sin(wob) * d * 0.34
      width(max(0.8, 5.5 - j)); color(A.dark, a); gfx.line(px, py, qx, qy)
      width(max(0.5, 2.2 - j * 0.35)); color(A.mid, a * 0.85); gfx.line(px, py + 0.8, qx, qy + 0.8)
      px, py = qx, qy
    end
  end
end

MOTIF.slam = function()
  blows(function(x, y, u, k, w)
    local r = A.U * 1.05 * k
    local fall = in2(span(w, 0.45, 1))
    local a = u > 0 and 1 - span(u, 0.18, 0.42) or span(w, 0.3, 0.5)
    local h = (1 - fall) * A.U * 5.5
    normal(); color({ 0, 0, 0 }, 0.4 * fall * a)
    gfx.ellipse("fill", x, A.ground, r * (0.5 + fall * 0.7), r * 0.28)
    additive()
    for i = -3, 3 do
      softLine(x + i * r * 0.3, y - h - r * 0.4, x + i * r * 0.36, y - h - r * (1.6 + rnd(i + 4, 91) * 2.4), 3, A.core, a * fall * 0.75 * (u > 0 and 0 or 1))
    end
    glow(x, y - h, r * 1.8, A.mid, 0.6 * a)
    -- The weight: a block of the type's own stuff, squashing as it lands.
    local sq = u > 0 and sin(span(u, 0, 0.3) * pi) * 0.35 or 0
    local cx, cy = x, y - h
    normal()
    local n = 9
    for ringN = 3, 1, -1 do
      local kk = ringN == 3 and 1.12 or (ringN == 2 and 1 or 0.55)
      color(ringN == 3 and A.edge or (ringN == 2 and A.mid or A.core), a * (ringN == 1 and 0.85 or 1))
      local ax, ay, fx, fy
      for i = 0, n do
        local g = (i % n) / n * TAU + 0.2
        local rr = r * kk * (0.86 + rnd(i % n + 1, 92) * 0.26)
        local qx, qy = cx + cos(g) * rr * (1 + sq) - (ringN == 1 and r * 0.2 or 0), cy + sin(g) * rr * (1 - sq) - (ringN == 1 and r * 0.22 or 0)
        if ax then gfx.polygon("fill", cx, cy, ax, ay, qx, qy) end
        ax, ay = qx, qy
      end
    end
    impact(x, y, u, 1.2 * k)
    dust(x, A.ground, u, A.U * 2.6 * k)
    scatter(x, y, u, 11, A.U * 2.4 * k, { up = 1.0, gravity = 1.6 })
  end)
end
UNDER.slam = function()
  if A.p > 0 then UNDER.cracks(1.1 + A.power * 0.6, 1 - span(A.p, 0.6, 1)) end
end

MOTIF.rush = function()
  blows(function(x, y, u, k, w)
    local go = in2(span(w, 0.3, 1))
    local hx, hy = lerp(A.ox, x, go), lerp(A.oy, y, go)
    if u <= 0 then
      additive()
      local r = A.U * 0.75 * k
      ring(A.ox, A.oy, A.U * (0.4 + span(w, 0.3, 0.8) * 1.8), 3, A.core, (1 - span(w, 0.3, 0.8)) * span(w, 0.28, 0.32))
      if go > 0 then
        for i = 5, 0, -1 do
          local b = max(0, go - i * 0.09)
          glow(lerp(A.ox, x, b), lerp(A.oy, y, b), r * (1.7 - i * 0.18), i == 0 and A.core or A.mid, 0.6 - i * 0.09)
        end
        local bx, by = lerp(A.ox, x, max(0, go - 0.5)), lerp(A.oy, y, max(0, go - 0.5))
        for i = -2, 2 do
          softLine(bx - A.dy * i * r * 0.35, by + A.dx * i * r * 0.35, hx - A.dy * i * r * 0.28, hy + A.dx * i * r * 0.28, 5 - abs(i), i == 0 and WHITE or A.mid, 0.75)
        end
        -- The bow wave.
        crescent(hx - A.dx * r * 0.6, hy - A.dy * r * 0.6, r * 1.5, A.ang - 1.1, A.ang + 1.1, r * 0.4, A.core, 0.9)
        matterMode()
        for i = 1, 12 do
          local b = max(0, go - rnd(i, 101) * 0.5)
          matter(lerp(A.ox, x, b) + (rnd(i, 102) - 0.5) * r * 1.8, lerp(A.oy, y, b) + (rnd(i, 103) - 0.5) * r * 1.8,
            A.piece * 0.6, A.ang, 1 - (go - b) * 2)
        end
      end
    end
    impact(x, y, u, 1.25 * k)
    if u > 0 then
      -- It carries on through.
      additive()
      local v = span(u, 0, 0.35)
      for i = -3, 3 do
        local o = i * A.U * 0.28
        local d = out3(v) * A.U * 3
        softLine(x - A.dy * o + A.dx * d * 0.4, y + A.dx * o + A.dy * d * 0.4, x - A.dy * o + A.dx * d, y + A.dx * o + A.dy * d, 3, A.core, (1 - v) * 0.8)
      end
    end
    scatter(x, y, u, 12, A.U * 2.3 * k)
  end)
end

MOTIF.beam = function()
  local r = A.U
  local x0, y0 = A.ox + A.dx * r * 0.7, A.oy + A.dy * r * 0.7
  gather(x0, y0, r * 1.2, span(A.w, 0, 0.72), 16)
  local open = out3(span(A.w, 0.68, 1))
  local shut = 1 - span(A.p, 0.38, 0.62)
  local live = A.w > 0.68 and shut > 0
  if live then
    local x1, y1 = lerp(x0, A.x, open), lerp(y0, A.y, open)
    local throb = 1 + sin(A.t * 70) * 0.07
    local w = r * (0.2 + A.power * 0.24) * shut * throb
    additive()
    softLine(x0 - A.dx * w, y0 - A.dy * w, x1, y1, w * 3.4, A.edge, 0.7)
    softLine(x0, y0, x1, y1, w * 1.9, A.mid, 0.9)
    softLine(x0, y0, x1, y1, w * 0.8, WHITE, 0.95)
    -- Two strands wound round it.
    local len = A.dist * open
    for strand = 0, 1 do
      local px, py
      for i = 0, 26 do
        local v = i / 26
        local o = sin(v * len / 15 - A.t * 34 + strand * pi) * w * 1.5
        local qx, qy = lerp(x0, x1, v) - A.dy * o, lerp(y0, y1, v) + A.dx * o
        if px then softLine(px, py, qx, qy, 2.6, A.core, 0.8 * shut) end
        px, py = qx, qy
      end
    end
    for i = 1, 4 do
      local v = (A.t * 4.5 + i / 4) % 1
      ring(lerp(x0, x1, v), lerp(y0, y1, v), w * (1.4 + v), 2, WHITE, (1 - v) * 0.7 * shut)
    end
    matterMode()
    for i = 1, 16 do
      local v = (rnd(i, 111) + A.t * (2 + rnd(i, 112) * 2)) % 1
      local o = (rnd(i, 113) - 0.5) * w * 4.4
      matter(lerp(x0, x1, v) - A.dy * o, lerp(y0, y1, v) + A.dx * o, A.piece * 0.55, A.ang, shut * sin(v * pi))
    end
    additive()
    glow(x0, y0, w * 3.2, A.mid, 0.7 * shut); glow(x0, y0, w * 1.4, WHITE, 0.8 * shut)
    glow(x1, y1, w * 3.6, A.mid, 0.6 * shut); glow(x1, y1, w * 1.4, WHITE, 0.7 * shut)
  end
  impact(A.x, A.y, A.p, 1.35)
  if A.p > 0 then
    scatter(A.x, A.y, A.p, 16, r * 2.8)
    scatter(A.x, A.y, span(A.p, 0.2, 1), 10, r * 2.2, { salt = 26 })
  end
end

MOTIF.orb = function()
  blows(function(x, y, u, k, w, n)
    local r = A.U * 0.72 * k
    local sx, sy = A.ox, A.oy - A.U * 1.15
    local made = span(w, 0, 0.5)
    local go = in2(span(w, 0.5, 1))
    if u <= 0 then
      if go <= 0 and n <= 1 then gather(sx, sy, r * 1.7, made * 0.99, 12) end
      local arc = sin(go * pi) * A.U * 0.7
      local ox, oy = lerp(sx, x, go), lerp(sy, y, go) - arc
      for i = 7, 1, -1 do
        local b = go - i * 0.05
        if b > 0 then
          additive()
          glow(lerp(sx, x, b), lerp(sy, y, b) - sin(b * pi) * A.U * 0.7, r * (1.5 - i * 0.14), A.mid, 0.5 - i * 0.05)
        end
      end
      local size = r * (0.25 + made * 0.75)
      additive(); glow(ox, oy, size * 2.6, A.mid, 0.8 * made)
      normal(); color(A.edge, made); gfx.circle("fill", ox, oy, size)
      color(A.mid, made); gfx.circle("fill", ox - size * 0.08, oy - size * 0.1, size * 0.84)
      -- Bands turning inside it, so it is a thing and not a dot.
      for i = 0, 2 do
        local g = A.t * 14 * A.spin + i * TAU / 3
        crescent(ox, oy, size * 0.62, g, g + 1.6, size * 0.3, A.core, made * 0.9)
      end
      additive(); glow(ox - size * 0.2, oy - size * 0.25, size * 0.8, WHITE, made * 0.9)
      matterMode()
      for i = 1, 6 do
        local g = i / 6 * TAU + A.t * 16 * A.spin
        matter(ox + cos(g) * size * 1.6, oy + sin(g) * size * 0.75, A.piece * 0.5, g + pi / 2, made)
      end
    end
    impact(x, y, u, 1.3 * k)
    if u > 0 and u < 0.7 then
      -- It comes apart in puffs of itself.
      for i = 1, 11 do
        local g = i / 11 * TAU + rnd(i, 121)
        local v = out3(span(u, 0, 0.7))
        local d = A.U * 1.7 * k * v * (0.5 + rnd(i, 122) * 0.6)
        if A.isLight then additive() else normal() end
        glow(x + cos(g) * d, y + sin(g) * d * 0.85, A.U * 0.8 * k * (1 - v * 0.5),
          i % 3 == 0 and A.core or (i % 3 == 1 and A.mid or A.edge), (1 - span(u, 0.1, 0.7)) * 0.8)
      end
    end
    scatter(x, y, u, 12, A.U * 2.6 * k)
  end)
end

-- Rings of sound or force, bowed the way they travel.
local function wavefronts(loud)
  local r = A.U
  local reach = A.p > 0 and 1 or 0
  additive()
  for i = 0, 6 do
    local v = A.w * 1.25 + max(0, A.p) * 1.3 - 0.25 - i * 0.13
    if v > 0 and v < 1.06 then
      local x, y = lerp(A.ox, A.x, v), lerp(A.oy, A.y, v)
      local size = r * (0.55 + v * (loud and 1.7 or 1.1))
      local a = min(1, v * 5) * (1 - span(v, 0.85, 1.06)) * 0.95
      crescent(x - A.dx * size * 0.6, y - A.dy * size * 0.6, size, A.ang - 0.95, A.ang + 0.95, size * 0.34, A.mid, a * 0.75)
      crescent(x - A.dx * size * 0.6, y - A.dy * size * 0.6, size, A.ang - 0.95, A.ang + 0.95, size * 0.13, i % 2 == 0 and WHITE or A.core, a)
    end
  end
  return reach
end

MOTIF.pulse = function()
  gather(A.ox + A.dx * A.U * 0.6, A.oy + A.dy * A.U * 0.6, A.U * 0.9, span(A.w, 0, 0.45), 10)
  wavefronts(true)
  matterMode()
  for i = 1, 14 do
    local v = A.w * 1.3 + max(0, A.p) * 1.2 - 0.3 - rnd(i, 131) * 0.5
    if v > 0 and v < 1 then
      local o = (rnd(i, 132) - 0.5) * A.U * (1 + v * 2.2)
      matter(lerp(A.ox, A.x, v) - A.dy * o, lerp(A.oy, A.y, v) + A.dx * o, A.piece * 0.7, A.ang + (rnd(i, 133) - 0.5), sin(v * pi))
    end
  end
  impact(A.x, A.y, A.p, 1.15)
  additive()
  for i = 0, 2 do
    local v = span(A.p, i * 0.13, 0.5 + i * 0.13)
    if v > 0 and v < 1 then
      ring(A.x, A.y, A.U * (0.5 + v * 2.6), 6 * (1 - v) + 1, i % 2 == 0 and A.core or A.mid, (1 - v) * 0.9)
    end
  end
  scatter(A.x, A.y, A.p, 9, A.U * 2.2)
end

MOTIF.stream = function()
  local r = A.U
  local x0, y0 = A.ox + A.dx * r * 0.6, A.oy + A.dy * r * 0.6
  gather(x0, y0, r * 0.8, span(A.w, 0, 0.4), 8)
  local front = span(A.w, 0.35, 1)
  local tail = span(A.p, 0.32, 0.7)
  additive()
  if front > 0 and tail < 1 then
    local x1, y1 = lerp(x0, A.x, front), lerp(y0, A.y, front)
    local bx, by = lerp(x0, A.x, tail), lerp(y0, A.y, tail)
    softLine(bx, by, x1, y1, r * (0.45 + A.power * 0.35), A.mid, 0.4)
    softLine(bx, by, x1, y1, r * 0.2, A.core, 0.6)
    glow(x1, y1, r * 1.5, A.mid, 0.5)
  end
  matterMode()
  local n = 44 + floor(A.power * 26)
  for i = 1, n do
    local v = (rnd(i, 141) + A.t * (2.6 + rnd(i, 142) * 1.4)) % 1
    if v < front and v > tail then
      -- A cone: tight at the mouth, wide at the far end, and never straight.
      local spread = r * (0.14 + v * (0.75 + A.power * 0.5))
      local o = (rnd(i, 143) - 0.5) * 2 * spread + sin(v * 11 + A.t * 22 + i) * spread * 0.18
      matter(lerp(x0, A.x, v) - A.dy * o, lerp(y0, A.y, v) + A.dx * o - (A.isLight and v * v * r * 0.2 or 0),
        A.piece * (0.55 + v * 0.9) * (0.7 + rnd(i, 144) * 0.6), A.ang + (rnd(i, 145) - 0.5) * 0.7, min(1, v * 8) * 0.95)
    end
  end
  impact(A.x, A.y, A.p, 1.1, { soft = true })
  scatter(A.x, A.y, A.p, 15, r * 2.4, { up = 0.7 })
  linger(A.x, A.y, span(A.p, 0.2, 1), 12, r * 1.3)
end

MOTIF.bolt = function()
  local x, y, r = A.x, A.y, A.U
  local top = -20
  -- The cloud it comes out of.
  local cloud = span(A.w, 0.05, 0.55) * (1 - span(A.p, 0.35, 0.8))
  normal()
  for i = 1, 13 do
    local cx = x + (i - 7) * r * 0.62 + sin(A.t * 3 + i) * 4
    glow(cx, rnd(i, 151) * 14, r * 1.7, i % 2 == 0 and A.dark or A.storm, cloud, r * (0.8 + rnd(i, 152) * 0.5))
  end
  additive()
  glow(x, 14, r * 3, A.mid, cloud * 0.35 * (0.5 + 0.5 * sin(A.t * 26)))
  -- A thin leader feels its way down first.
  local lead = span(A.w, 0.55, 1)
  if lead > 0 and A.p <= 0 then
    bolt(x + r * 0.5, top, lerp(x + r * 0.5, x, lead), lerp(top, y, lead), r * 0.3, 153, 0.9, 0.7)
  end
  local count = min(4, 1 + floor(A.power * 3)) + (A.strikes > 1 and 1 or 0)
  for i = 1, count do
    local v = span(A.p, (i - 1) * 0.12, (i - 1) * 0.12 + 0.34)
    if v > 0 and v < 1 then
      local a = (1 - v) * (1 - v * 0.3)
      local shift = (i == 1) and 0 or (rnd(i, 154) - 0.5) * r * 2.2
      local sx, tx = x + shift * 1.7 + r * 0.4, x + shift * 0.5
      additive()
      softLine(sx, top, tx, y, r * 0.8 * (1 - v), A.mid, a * 0.5)
      local path = bolt(sx, top, tx, y + r * 0.7, r * 0.46, 155 + i, 2.2 + A.power * 2, a)
      if path then
        local m = floor(#path / 4) * 2 + 1
        local bx, by, cx, cy = path[m], path[m + 1], path[m - 4] or path[1], path[m - 3] or path[2]
        bolt(bx, by, bx + r * 1.7, by + r * 1.5, r * 0.3, 165 + i, 1.1, a * 0.8)
        bolt(cx, cy, cx - r * 1.6, cy + r * 1.7, r * 0.3, 175 + i, 1.0, a * 0.7)
      end
      ring(tx, A.ground, r * (0.4 + out3(v) * 2.4), 3 * (1 - v) + 0.5, A.core, a, r * (0.4 + out3(v) * 2.4) * 0.32)
    end
  end
  impact(x, y, A.p, 1.35)
  -- Left-over charge crawling over the target.
  if A.p > 0.2 and A.p < 0.95 then
    additive()
    for i = 1, 5 do
      local tick = floor(A.p * 14)
      local g = rnd(i + tick * 5, 185) * TAU
      local g2 = g + 0.9 + rnd(i + tick, 186)
      local d = r * (0.6 + rnd(i, 187) * 0.4)
      bolt(x + cos(g) * d, y + sin(g) * d, x + cos(g2) * d, y + sin(g2) * d, r * 0.16, 190 + i + tick, 0.9, (1 - A.p) * 0.9)
    end
  end
  scatter(x, y, A.p, 14, r * 2.6)
end

MOTIF.storm = function()
  local x, r = A.x, A.U
  local grow = out3(span(A.w, 0.05, 0.8))
  local a = min(1, A.w * 3) * (1 - span(A.p, 0.5, 0.92))
  local h = r * 4.6 * grow
  local base = A.ground + 4
  -- It walks in from the user's side.
  local cx = lerp(lerp(A.ox, x, 0.45), x, out3(A.w))
  for layer = 1, 2 do
    for i = 0, 12 do
      local v = i / 12
      local rad = r * (0.35 + v * 1.75) * (0.4 + grow * 0.6)
      local sway = sin(A.t * 9 + v * 4) * r * 0.22 * v
      local spin = A.t * (26 - v * 9) * A.spin + i * 0.8
      local yy = base - v * h
      if layer == 1 then
        normal(); crescent(cx + sway, yy, rad, spin + pi, spin + pi + 2.6, 9, A.edge, a * 0.55, rad * 0.3)
      else
        additive()
        crescent(cx + sway, yy, rad, spin, spin + 2.4, 10, A.mid, a * 0.7, rad * 0.3)
        crescent(cx + sway, yy, rad * 0.97, spin + 0.3, spin + 1.9, 4, A.core, a * 0.95, rad * 0.29)
      end
    end
  end
  matterMode()
  local n = 34 + floor(A.power * 24)
  for i = 1, n do
    local v = (rnd(i, 201) + A.t * (0.7 + rnd(i, 202))) % 1
    local g = rnd(i, 203) * TAU + A.t * (19 - v * 5) * A.spin
    local rad = r * (0.45 + v * 1.95) * (0.4 + grow * 0.6) * (0.8 + rnd(i, 204) * 0.5)
    local depth = sin(g)
    matter(cx + cos(g) * rad, base - v * h + depth * rad * 0.3, A.piece * (0.6 + depth * 0.2 + rnd(i, 205) * 0.3),
      g + pi / 2 * A.spin, a * (0.7 + depth * 0.3))
  end
  impact(x, A.y, A.p, 1.05, { soft = true })
  dust(x, A.ground, A.p, r * 3)
  scatter(x, A.y, span(A.p, 0.35, 1), 14, r * 2.8, { up = 0.7 })
end

MOTIF.fall = function()
  local r = A.U
  local n = 5 + floor(A.power * 5) + A.strikes
  for i = n, 1, -1 do
    -- The first is the one that lands on the hit; the rest arrive around it.
    local main = i == 1
    local late = main and 0 or (rnd(i, 211) * 0.5 - 0.16)
    local clock = A.p > 0 and (1 + A.p * A.after) or A.w
    local v = (clock - late) / 1
    local fall = span(v, 0.42, 1)
    local size = r * (main and 0.62 + A.power * 0.35 or 0.24 + rnd(i, 212) * 0.26)
    local tx = main and A.x or A.x + (rnd(i, 213) - 0.5) * r * 5.6
    local ty = main and A.y or A.ground + (rnd(i, 214) - 0.5) * r * 0.9
    local sx, sy = tx - A.dir * r * 3.4, -r * 1.5
    if fall > 0 and fall < 1 then
      local u = in2(fall)
      local x, y = lerp(sx, tx, u), lerp(sy, ty, u)
      normal(); color({ 0, 0, 0 }, 0.35 * u); gfx.ellipse("fill", tx, main and A.ground or ty, size * (0.6 + u), size * 0.3)
      additive()
      local len = r * 2.6 * u + r * 0.6
      local bx, by = tx - sx, ty - sy
      local bl = sqrt(bx * bx + by * by)
      bx, by = bx / bl, by / bl
      for j = -1, 1 do
        softLine(x - bx * len * (1 - abs(j) * 0.3) - by * j * size * 0.5, y - by * len * (1 - abs(j) * 0.3) + bx * j * size * 0.5, x, y, size * (0.8 - abs(j) * 0.3), j == 0 and A.core or A.mid, 0.7)
      end
      glow(x, y, size * 2.4, A.mid, 0.7)
      if A.isLight then
        color(A.mid, 1); star(x, y, size * 1.5, A.t * 9 + i, 5, 0.42)
        color(WHITE, 1); star(x, y, size, A.t * 9 + i, 5, 0.42)
      else
        normal(); A.matter(x, y, size, atan2(by, bx) + (A.matterName == "chunk" and A.t * 7 or 0), 1)
      end
    elseif not main then
      local u = (v - 1) * 1.6
      if u > 0 and u < 1 then
        additive()
        glow(tx, ty, size * 2.4 * (1 - u), WHITE, 0.8 * (1 - u))
        ring(tx, ty, size * (0.6 + out3(u) * 2.2), 2.4 * (1 - u), A.core, 1 - u, size * (0.6 + out3(u) * 2.2) * 0.4)
        matterMode()
        for j = 1, 5 do
          local g = -pi * (j / 6)
          matter(tx + cos(g) * size * 2.4 * out3(u), ty + sin(g) * size * 2.4 * out3(u) + u * u * size * 2.4, size * 0.22, g + u * 5, 1 - u)
        end
      end
    end
  end
  impact(A.x, A.y, A.p, 1.35)
  dust(A.x, A.ground, A.p, r * 2.6)
  scatter(A.x, A.y, A.p, 13, r * 2.6, { up = 1, gravity = 1.6 })
end
UNDER.fall = UNDER.slam

MOTIF.pillar = function()
  local x, r, g = A.x, A.U, A.ground
  local h = (r * 5 + A.power * r * 2) * (A.p > 0 and out3(span(A.p, 0, 0.16)) or 0)
  local a = 1 - span(A.p, 0.45, 0.85)
  if A.p > 0 and a > 0 then
    local w = r * (0.95 + A.power * 0.4) * (0.6 + a * 0.4)
    additive()
    softLine(x, g, x, g - h, w * 1.9, A.edge, a * 0.7)
    softLine(x, g, x, g - h, w * 1.25, A.mid, a * 0.9)
    softLine(x, g, x, g - h * 0.96, w * 0.6, A.core, a)
    glow(x, g, w * 2.6, A.mid, a * 0.8, w * 0.9)
    glow(x, g, w * 1.3, WHITE, a, w * 0.5)
    matterMode()
    for i = 1, 44 do
      local v = (rnd(i, 221) + A.t * (1.9 + rnd(i, 222) * 1.6)) % 1
      local o = (rnd(i, 223) - 0.5) * 2 * w * (0.75 + v * 0.7) + sin(v * 9 + i) * 3
      matter(x + o, g - v * h * 1.06, A.piece * (1.15 - v * 0.5) * (0.7 + rnd(i, 224) * 0.6), -pi / 2 + o / w * 0.35, a * min(1, (1 - v) * 3))
    end
    additive()
    for i = 1, 3 do
      local v = (A.p * 2.4 + i / 3) % 1
      ring(x, g - v * h, w * (1.2 + v * 0.5), 2.4 * (1 - v) + 0.6, A.core, a * (1 - v) * 0.9, w * 0.32)
    end
  end
  impact(x, A.y, A.p, 1.15, { soft = true })
  scatter(x, g, A.p, 14, r * 2.6, { up = 1.1, gravity = 1.7 })
end
UNDER.pillar = function()
  -- The ground opens first: a glowing ring with cracks running into it.
  local u = span(A.w, 0.1, 0.9)
  local a = u * (1 - span(A.p, 0.5, 1))
  local r = A.U * (0.7 + u * 0.8)
  additive()
  glow(A.x, A.ground, r * 1.8, A.mid, a * 0.8, r * 0.65)
  ring(A.x, A.ground, r * 1.3, 2.5, A.core, a, r * 0.44)
  ring(A.x, A.ground, r * 0.85, 1.4, A.mid, a, r * 0.29)
  for i = 1, 12 do
    local g = i / 12 * TAU + A.t * 4 * A.spin
    local d0, d1 = r * 0.9, r * 1.25
    width(1.8); color(A.core, a)
    gfx.line(A.x + cos(g) * d0, A.ground + sin(g) * d0 * 0.34, A.x + cos(g) * d1, A.ground + sin(g) * d1 * 0.34)
  end
end

MOTIF.darts = function()
  local r = A.U
  local n = 9 + floor(A.power * 6) + A.strikes * 2
  local after = max(0, A.p)
  gather(A.ox, A.oy - r * 0.4, r, span(A.w, 0, 0.4), 8)
  for i = 1, n do
    local lead = (i - 1) / n * 0.75
    local v = (A.w * 1.0 - 0.38) / 0.62 + after * A.after * 1.5 - lead
    local fan = (i - (n + 1) / 2) / n
    local sx, sy = A.ox - A.dx * r * 0.4 + A.dy * fan * r * 4.4, A.oy - r * 0.5 - A.dx * fan * r * 4.4 * A.dir
    local tx, ty = A.x + (rnd(i, 231) - 0.5) * r * 1.5, A.y + (rnd(i, 232) - 0.5) * r * 1.5
    if v < 0 and A.w > 0.2 then
      -- Hanging in the air, aimed.
      local a = span(A.w, 0.2 + lead * 0.2, 0.42 + lead * 0.2)
      additive(); glow(sx, sy, A.piece * 2.6 * a, A.mid, 0.5 * a)
      matterMode(); matter(sx, sy, A.piece * 1.15 * a, atan2(ty - sy, tx - sx), a)
    elseif v >= 0 and v < 0.36 then
      local u = in2(v / 0.36)
      local x, y = lerp(sx, tx, u), lerp(sy, ty, u)
      local dx, dy = tx - sx, ty - sy
      local l = sqrt(dx * dx + dy * dy)
      additive()
      softLine(x - dx / l * r * 1.9 * u, y - dy / l * r * 1.9 * u, x, y, 4.5, A.mid, 0.9)
      softLine(x - dx / l * r * 1.0 * u, y - dy / l * r * 1.0 * u, x, y, 2, WHITE, 0.9)
      matterMode(); matter(x, y, A.piece * 1.3, atan2(dy, dx), 1)
    elseif v >= 0.36 and v < 0.75 then
      local u = (v - 0.36) / 0.39
      additive()
      glow(tx, ty, r * 0.75 * (1 - u), WHITE, 0.8 * (1 - u))
      color(A.core, 1 - u); star(tx, ty, r * (0.35 + u * 0.55), rnd(i, 233) * 3, 4, 0.14)
      ring(tx, ty, r * (0.15 + u * 0.75), 2 * (1 - u) + 0.4, A.mid, 1 - u)
    end
  end
  if A.p > 0 then
    impact(A.x, A.y, A.p, 0.85, { soft = true })
    scatter(A.x, A.y, A.p, 12, r * 2)
  end
end

UNDER.quake = function()
  local a = min(1, A.w * 2) * (1 - span(A.p, 0.65, 1))
  local reach = out3(span(A.w, 0.3, 1)) * 0.35 + (A.p > 0 and out3(span(A.p, 0, 0.3)) * 0.65 or 0)
  normal()
  for i = 1, 11 do
    local g = i / 11 * TAU + rnd(i, 241) * 0.4
    local px, py = A.x, A.ground
    for j = 1, 9 do
      local d = A.U * 1.05 * j * reach
      local wob = g + (rnd(i * 11 + j, 242) - 0.5) * 0.55
      local qx, qy = A.x + cos(wob) * d, max(A.top + 98, A.ground + sin(wob) * d * 0.36)
      width(max(1.4, 8 - j * 0.75)); color(A.dark, a); gfx.line(px, py, qx, qy)
      width(max(0.6, 3 - j * 0.28)); color(A.mid, a * 0.9); gfx.line(px, py + 1.3, qx, qy + 1.3)
      px, py = qx, qy
    end
  end
  additive(); glow(A.x, A.ground, A.U * 3 * reach, A.mid, a * 0.45, A.U * reach)
end
MOTIF.quake = function()
  local r = A.U
  for i = 0, 2 do
    local v = span(A.p, i * 0.14, 0.55 + i * 0.14)
    if v > 0 and v < 1 then
      additive()
      ring(A.x, A.ground, r * (0.6 + out3(v) * 6), 7 * (1 - v) + 1, i % 2 == 0 and A.core or A.mid, (1 - v) * 0.75, r * (0.6 + out3(v) * 6) * 0.33)
    end
  end
  -- Slabs heaved up and dropped, in a wave outward.
  normal()
  for i = 1, 26 do
    local d = (rnd(i, 251) ^ 0.7) * r * 6
    local g = rnd(i, 252) * TAU
    local born = d / (r * 6) * 0.35
    local v = span(A.p, born, born + 0.5)
    if v > 0 and v < 1 then
      local bx, by = A.x + cos(g) * d, A.ground + sin(g) * d * 0.33
      local lift = sin(v * pi) * r * (0.9 + rnd(i, 253) * 1.5)
      color({ 0, 0, 0 }, 0.3 * (1 - v)); gfx.ellipse("fill", bx, by, r * 0.3, r * 0.1)
      MATTER.chunk(bx, by - lift, r * (0.16 + rnd(i, 254) * 0.26), v * 6 + i, 1 - span(v, 0.8, 1))
    end
  end
  dust(A.x, A.ground, A.p, r * 4.6)
  dust(A.x, A.ground, span(A.p, 0.18, 1), r * 3)
  impact(A.x, A.y, A.p, 1.05, { soft = true })
end

MOTIF.tide = function()
  local r = A.U
  local go = A.w < 1 and in2(span(A.w, 0.1, 1)) * 0.8 or 0.8 + out3(span(A.p, 0, 0.7)) * 0.4
  local a = min(1, A.w * 3) * (1 - span(A.p, 0.35, 0.75))
  -- A wall of it crossing from the user's side; the crest is over the target at
  -- the hit, and falls on it.
  local head = lerp(A.ox - A.dir * r * 2.2, A.x + A.dir * r * 0.3, go / 0.8)
  local floorY = A.ground + r * 0.45
  local high = min(floorY - 34, r * (2.3 + A.power * 1.4))
    * (0.35 + 0.65 * span(go, 0, 0.6)) * (1 - span(A.p, 0.02, 0.6) * 0.75)
  local lead, back = r * 1.1, r * 5
  local function crest(v, lh)
    -- v < 0 is the hollow face ahead of the crest, v > 0 the long back.
    if v < 0 then return lh * (1 + v) ^ 2.6 end
    return lh * (1 - v) ^ 1.15 + sin(v * 15 + A.t * 26) * r * 0.1 * (1 - v)
  end
  for layer = 3, 1, -1 do
    local lag = (layer - 1) * r * 0.7
    local lh = high * (layer == 1 and 0.86 or (layer == 2 and 0.96 or 1.04))
    local px, py, pb
    normal()
    for i = -8, 22 do
      local v = i < 0 and i / 8 or i / 22
      local x = head - A.dir * (lag + (v < 0 and v * lead or v * back))
      local y = floorY - crest(v, lh)
      -- The foot follows the ground's own curve instead of a ruled line.
      local base = floorY + sin((i + 8) / 30 * pi) * r * 0.32
      if px then
        color(layer == 3 and A.edge or A.mid, a * (layer == 1 and 0.6 or 0.7))
        gfx.polygon("fill", px, py, x, y, x, base, px, pb)
        -- Light through the top of it, and foam along the lip.
        if layer == 1 then
          color(A.core, a * 0.4)
          gfx.polygon("fill", px, py, x, y, x, lerp(y, base, 0.3), px, lerp(py, pb, 0.3))
        end
        width(layer == 1 and 4.5 or 2); color(layer == 1 and WHITE or A.core, a * (1 - abs(v) * 0.75)); gfx.line(px, py, x, y)
      end
      px, py, pb = x, y, base
    end
  end
  local cx, cy = head, floorY - high * 0.86
  additive(); glow(cx, cy, r * 1.2, A.core, a * 0.5)
  normal()
  for i = 1, 16 do
    -- Foam rolling over the lip and down the face.
    local v = (rnd(i, 265) + A.t * 2.4) % 1
    glow(cx + A.dir * v * lead * 0.9 + (rnd(i, 266) - 0.5) * r * 0.3, floorY - crest(-v, high * 0.86) - r * 0.1,
      r * (0.2 + rnd(i, 267) * 0.22), WHITE, a * 0.9 * (1 - v * 0.6))
  end
  matterMode()
  for i = 1, 30 do
    local v = (rnd(i, 261) + A.t * 2.6) % 1
    matter(cx + A.dir * (rnd(i, 262) - 0.35) * r * 3 * v, cy - sin(v * pi) * r * (0.4 + rnd(i, 263)) + v * v * high * 0.6,
      A.piece * (0.4 + rnd(i, 264) * 0.6), A.ang + v * 2, a * (1 - v))
  end
  impact(A.x, A.y, A.p, 1.1, { soft = true })
  scatter(A.x, A.y, A.p, 18, r * 2.9, { up = 1, gravity = 1.7 })
end

MOTIF.bloom = function()
  local x, y, r = A.x, A.y, A.U
  -- A ribbon of petals from the user, winding round the target.
  matterMode()
  for i = 1, 40 do
    local v = A.w * 1.35 - rnd(i, 271) * 0.35
    if v > 0 and A.p < 0.25 then
      local near = span(v, 0.6, 1)
      local g = rnd(i, 272) * TAU + v * 8 * A.spin
      local d = lerp(r * 0.5 + sin(v * 9 + i) * r * 0.4, r * (1.1 + rnd(i, 273) * 0.7), near)
      local bx, by = lerp(A.ox, x, min(1, v / 0.75)), lerp(A.oy, y, min(1, v / 0.75))
      matter(bx + cos(g) * d, by + sin(g) * d * 0.7, A.piece * (0.75 + rnd(i, 274) * 0.5), g + pi / 2, min(1, v * 6) * (1 - span(A.p, 0, 0.25)))
    end
  end
  -- The flower itself opens on the blow.
  local open = out3(span(A.p, 0, 0.3))
  local a = 1 - span(A.p, 0.4, 0.8)
  if A.p > 0 and a > 0 then
    additive(); glow(x, y, r * 2.8 * open, A.mid, a * 0.5)
    normal()
    for layer = 2, 1, -1 do
      local petals = 7 + (A.variant % 3)
      for i = 1, petals do
        local g = i / petals * TAU + layer * 0.4 + A.p * A.spin * 0.8
        local len = r * (layer == 2 and 2 or 1.3) * open
        color(A.edge, a * 0.9); spindle(x, y, x + cos(g) * len * 1.05, y + sin(g) * len * 0.95, r * 0.34 * open, 0.62)
        color(layer == 2 and A.mid or A.core, a); spindle(x, y, x + cos(g) * len, y + sin(g) * len * 0.9, r * 0.26 * open, 0.62)
      end
    end
    color(WHITE, a); gfx.circle("fill", x, y, r * 0.24 * open)
  end
  impact(x, y, A.p, 1.05, { soft = true })
  scatter(x, y, span(A.p, 0.1, 1), 22, r * 3, { gravity = 0.55, up = 0.3 })
end

MOTIF.nova = function()
  local own = A.delivery == "self" or A.delivery == "field"
  local x, y = A.x, A.y
  local r = A.U * (own and 1.5 or 1.15)
  local cx, cy = own and A.ox or x, own and A.oy or y
  if own then x, y = lerp(A.ox, A.x, 0.5), lerp(A.oy, A.y, 0.5) end
  if A.p <= 0 then
    if own then
      gather(cx, cy, r * 1.5, A.w * 0.99, 20)
    else
      -- A spark thrown over, and everything pulled in to where it lands.
      local go = in2(span(A.w, 0.25, 0.8))
      gather(A.ox, A.oy, r, span(A.w, 0, 0.35), 10)
      additive()
      if A.w > 0.25 then
        glow(lerp(A.ox, x, go), lerp(A.oy, y, go) - sin(go * pi) * r, r * 0.7, A.mid, 1)
        glow(lerp(A.ox, x, go), lerp(A.oy, y, go) - sin(go * pi) * r, r * 0.3, WHITE, 1)
      end
      gather(x, y, r * 1.6, span(A.w, 0.7, 1.02), 16)
    end
    return
  end
  local u = A.p
  local v = out3(span(u, 0, 0.5))
  local a = 1 - span(u, 0.3, 0.85)
  -- Smoke behind, fire over it, white in the middle.
  normal()
  for i = 1, 20 do
    local g = i / 20 * TAU + rnd(i, 281)
    local d = r * 2.5 * v * (0.55 + rnd(i, 282) * 0.55)
    glow(x + cos(g) * d, y + sin(g) * d * 0.8 - u * r * 0.9, r * (1 + rnd(i, 283) * 0.7) * (0.6 + v * 0.5), A.dark, a * 0.8)
  end
  additive()
  for i = 1, 24 do
    local g = i / 24 * TAU + rnd(i, 284)
    local d = r * 2.0 * v * (0.3 + rnd(i, 285) * 0.7)
    local cool = span(u, 0.05, 0.5)
    glow(x + cos(g) * d, y + sin(g) * d * 0.82 - u * r * 0.5, r * (1.05 - u * 0.5) * (0.7 + rnd(i, 286) * 0.5),
      (i % 4 == 0 and cool < 0.5) and A.core or (cool > 0.6 and A.edge or A.mid), a * 0.6)
  end
  glow(x, y, r * 4.4, A.mid, min(M.FLASH_MAX, 0.4) * a)
  glow(x, y, r * (0.7 + v * 0.9), WHITE, (1 - span(u, 0.02, 0.3)) * 0.85)
  impact(x, y, u, own and 1.8 or 1.4)
  additive()
  ring(x, A.ground, r * (0.5 + v * 4.6), 8 * (1 - v) + 1, A.core, (1 - span(u, 0, 0.5)) * 0.9, r * (0.5 + v * 4.6) * 0.32)
  matterMode()
  for i = 1, 16 do
    local g = i / 16 * TAU + rnd(i, 287) * 0.4
    local d = r * (1.2 + rnd(i, 288) * 2.6) * out3(span(u, 0, 0.7))
    matter(x + cos(g) * d, y + sin(g) * d * 0.85 + u * u * r * 1.4, A.piece * 1.3 * (1 - u), g, 1 - u)
  end
end
UNDER.nova = function() if A.p > 0 then UNDER.cracks(1.5, 1 - span(A.p, 0.55, 1)) end end

MOTIF.drain = function()
  local r = A.U
  -- Tendrils go out, take hold, and pull back what they took.
  local out = out3(span(A.w, 0.1, 0.95))
  local a = 1 - span(A.p, 0.6, 0.95)
  additive()
  for s = -1, 1 do
    local px, py
    for i = 0, 20 do
      local v = i / 20 * out
      local o = sin(v * pi) * r * 1.1 * s + sin(v * 9 - A.t * 15 + s) * r * 0.16
      local x, y = lerp(A.ox, A.x, v) - A.dy * o, lerp(A.oy, A.y, v) + A.dx * o
      if px then softLine(px, py, x, y, 6, A.mid, a * 0.55); softLine(px, py, x, y, 2.2, A.core, a * 0.9) end
      px, py = x, y
    end
  end
  impact(A.x, A.y, A.p, 0.9, { soft = true })
  if A.p > 0 then
    additive()
    ring(A.x, A.y, r * (1.8 - span(A.p, 0, 0.5) * 1.5), 3, A.core, 1 - span(A.p, 0.2, 0.5))
    for i = 1, 24 do
      local born = rnd(i, 291) * 0.45
      local v = span(A.p, born, born + 0.45)
      if v > 0 and v < 1 then
        local e = in2(v)
        local s = i % 3 - 1
        local o = sin(e * pi) * r * 1.1 * s
        local x, y = lerp(A.x, A.ox, e) + A.dy * o, lerp(A.y, A.oy, e) - A.dx * o
        glow(x, y, r * 0.52, A.mid, 0.9 * sin(v * pi) + 0.1)
        color(WHITE, 0.95); gfx.circle("fill", x, y, r * 0.12)
      end
    end
    local got = span(A.p, 0.35, 0.95)
    glow(A.ox, A.oy, r * 2, { 0.45, 1, 0.55 }, sin(got * pi) * 0.7)
    ring(A.ox, A.oy, r * (0.5 + got * 1.3), 2.5, { 0.75, 1, 0.75 }, sin(got * pi) * 0.8)
  end
end

UNDER.hex = function()
  local u = out3(span(A.w, 0.05, 0.8))
  local a = 1 - span(A.p, 0.55, 0.95)
  local r = A.U * 2.1 * u
  normal()
  color({ 0.03, 0.01, 0.07 }, a * 0.85); gfx.ellipse("fill", A.x, A.ground, r, r * 0.36)
  additive()
  ring(A.x, A.ground, r, 2.5, A.mid, a, r * 0.36)
  ring(A.x, A.ground, r * 0.72, 1.2, A.core, a * 0.7, r * 0.26)
end
MOTIF.hex = function()
  local x, y, r = A.x, A.y, A.U
  local up = out3(span(A.w, 0.25, 1))
  local a = 1 - span(A.p, 0.35, 0.8)
  -- Arms of shadow climbing out of the pool and closing over the target.
  normal()
  for i = 1, 8 do
    local side = (i - 4.5) / 4.5
    local px, py
    for j = 0, 14 do
      local v = j / 14
      local grip = A.p > 0 and out3(span(A.p, 0, 0.2)) or 0
      local lx = x + side * r * 1.9 * (1 - v * (0.35 + grip * 0.55)) + sin(v * 7 + A.t * 13 + i) * r * 0.2 * v
      local ly = A.ground - v * r * (2.7 + rnd(i, 301)) * up
      if px then
        local thick = r * 0.36 * (1 - v) + 1
        width(thick + 2.5); color(A.mid, a * 0.7); gfx.line(px, py, lx, ly)
        width(thick); color(A.dark, a * 0.95); gfx.line(px, py, lx, ly)
      end
      px, py = lx, ly
    end
  end
  -- Eyes behind it.
  local look = span(A.w, 0.35, 0.65) * a
  if look > 0 then
    local ex, ey = x, y - r * 1.75
    local open = sin(min(1, look * 1.2) * pi / 2)
    additive(); glow(ex, ey, r * 2.2, A.mid, 0.45 * look)
    for side = -1, 1, 2 do
      local cx = ex + side * r * 0.62
      color(A.core, look)
      gfx.polygon("fill", cx - side * r * 0.42, ey + r * 0.2, cx + side * r * 0.45, ey - r * 0.34 * open, cx + side * r * 0.2, ey + r * 0.3 * open)
      color(WHITE, look); gfx.circle("fill", cx + side * r * 0.07, ey + r * 0.05, r * 0.1)
    end
  end
  impact(x, y, A.p, 1.1, { soft = true })
  linger(x, y, max(A.p, 0.001), 18, r * 1.7, 1.4)
  scatter(x, y, A.p, 9, r * 2.2, { gravity = -0.3 })
end

-- A many-sided ring, turning.
local function sigil(x, y, r, sides, ang, w, c, a, wobble)
  if a <= 0.01 or r < 1 then return end
  color(c, a); width(w)
  local px, py
  for i = 0, sides do
    local g = ang + (i % sides) / sides * TAU
    local rr = r * (1 + (wobble or 0) * sin(g * 3 + A.t * 20))
    local qx, qy = x + cos(g) * rr, y + sin(g) * rr * 0.9
    if px then gfx.line(px, py, qx, qy) end
    px, py = qx, qy
  end
end

MOTIF.mind = function()
  local x, y, r = A.x, A.y, A.U
  gather(A.ox, A.oy - r * 0.5, r, span(A.w, 0, 0.5), 10)
  local inn = span(A.w, 0.2, 1)
  local a = inn * (1 - span(A.p, 0.4, 0.8))
  local sides = 5 + A.variant % 4
  additive()
  for i = 1, 5 do
    -- Rings closing on the target, then flung back out by the blow.
    local rad = A.p > 0 and r * (0.4 + i * 0.3 + out3(A.p) * (1.2 + i * 0.35)) or r * ((3.6 - inn * 2.9) * (0.5 + i * 0.16))
    sigil(x, y, rad, sides, (A.t * 7 + i * 0.5) * (i % 2 == 0 and 1 or -1), 2.6, i % 2 == 0 and A.core or A.mid, a * 0.9, 0.07)
    sigil(x, y, rad * 1.02, sides, (A.t * 7 + i * 0.5) * (i % 2 == 0 and 1 or -1), 6, A.mid, a * 0.25, 0.07)
  end
  glow(x, y, r * 2.4, A.mid, a * 0.6)
  for i = 1, 12 do
    local g = i / 12 * TAU + A.t * 9 * A.spin
    local d = r * (2.5 - inn * 1.4 + max(0, A.p) * 2)
    glow(x + cos(g) * d, y + sin(g) * d * 0.6, r * 0.36, A.core, a)
  end
  impact(x, y, A.p, 1.2, { soft = true })
  scatter(x, y, A.p, 14, r * 2.6, { gravity = -0.2, up = 0.2 })
end

MOTIF.light = function()
  local x, y, r = A.x, A.y, A.U
  -- A disc of light comes up over the user, then its rays find the target.
  local up = out3(span(A.w, 0, 0.6))
  local a = 1 - span(A.p, 0.4, 0.85)
  local mx, my = A.ox, A.oy - r * 2.2 * up
  additive()
  glow(mx, my, r * 2.8, A.mid, up * a * 0.75)
  color(A.core, up * a); gfx.circle("fill", mx, my, r * 0.8 * up)
  color(WHITE, up * a); gfx.circle("fill", mx, my, r * 0.62 * up)
  ring(mx, my, r * (1.1 + sin(A.t * 9) * 0.07) * up, 1.8, A.core, up * a * 0.9)
  local reach = out3(span(A.w, 0.62, 1))
  if reach > 0 then
    local g = atan2(y - my, x - mx)
    local len = sqrt((x - mx) ^ 2 + (y - my) ^ 2) * reach * 1.12
    for i = -3, 3 do
      local gi = g + i * 0.075 + sin(A.t * 8 + i) * 0.012
      softLine(mx, my, mx + cos(gi) * len, my + sin(gi) * len, r * (0.42 - abs(i) * 0.07), i == 0 and WHITE or (i % 2 == 0 and A.core or A.mid), a * (0.75 - abs(i) * 0.1))
    end
  end
  impact(x, y, A.p, 1.25)
  additive()
  for i = 1, 22 do
    local born = rnd(i, 311) * 0.6
    local v = span(A.p, born, born + 0.35)
    if v > 0 and v < 1 then
      local g, d = rnd(i, 312) * TAU, r * (0.5 + rnd(i, 313) * 2)
      color(i % 2 == 0 and WHITE or A.core, sin(v * pi))
      star(x + cos(g) * d, y + sin(g) * d * 0.8, r * 0.42 * sin(v * pi), rnd(i, 314) * 2, 4, 0.13)
    end
  end
  scatter(x, y, A.p, 9, r * 2.2, { gravity = 0.3 })
end

-- ------- gestures

MOTIF.weaken = function()
  local x, y, r = A.x, A.y, A.U
  additive()
  local a = sin(A.t * pi)
  glow(x, y, r * 2, A.mid, a * 0.4)
  for i = 0, 3 do
    local v = (A.t * 1.5 + i / 4) % 1
    ring(x, y - r * 1.5 + v * r * 3, r * (1.5 - v * 0.6), 3, i % 2 == 0 and A.core or A.mid, a * sin(v * pi), r * (1.5 - v * 0.6) * 0.3)
  end
  normal()
  for i = 1, 7 do
    local v = (A.t * 1.4 + rnd(i, 321)) % 1
    local px, py, s = x + (rnd(i, 322) - 0.5) * r * 2.6, y - r * 1.3 + v * r * 2.6, r * 0.24
    for pass = 1, 2 do
      local g = pass == 1 and 1.35 or 1
      color(pass == 1 and A.edge or A.core, a * sin(v * pi))
      gfx.polygon("fill", px - s * g, py, px + s * g, py, px, py + s * 1.5 * g)
      gfx.polygon("fill", px - s * 0.42 * g, py - s * 1.3 * g, px + s * 0.42 * g, py - s * 1.3 * g, px + s * 0.42 * g, py, px - s * 0.42 * g, py)
    end
  end
end

MOTIF.sound = function()
  wavefronts(false)
  normal()
  for i = 1, 8 do
    local v = A.t * 1.5 - i * 0.07
    if v > 0 and v < 1 then
      local bob = sin(v * 12 + i) * A.U * 0.5
      local x, y = lerp(A.ox, A.x, v) - A.dy * bob, lerp(A.oy, A.y, v) - A.U * 0.5 + A.dx * bob
      local s, a = A.U * 0.24, sin(v * pi)
      for pass = 1, 2 do
        color(pass == 1 and A.edge or A.core, a); width(pass == 1 and 4 or 2)
        gfx.ellipse("fill", x, y, s * (pass == 1 and 1.25 or 1), s * (pass == 1 and 1 or 0.75))
        gfx.line(x + s * 0.85, y, x + s * 0.85, y - s * 3)
        gfx.line(x + s * 0.85, y - s * 3, x + s * 2, y - s * 2.2)
      end
    end
  end
  additive()
  local u = span(A.t, 0.5, 1)
  ring(A.x, A.y, A.U * (0.5 + u * 1.6), 3, A.core, sin(u * pi) * 0.8)
end

MOTIF.gaze = function()
  local r = A.U
  local open = sin(span(A.t, 0, 0.85) * pi)
  local ex, ey = A.ox, A.oy - r * 1.5
  additive()
  -- The look travels as a cone.
  for i = -3, 3 do
    local o = i * r * 0.34
    softLine(ex, ey, A.x - A.dy * o, A.y + A.dx * o, r * 0.24, i % 2 == 0 and A.core or A.mid, open * span(A.t, 0.2, 0.4) * 0.4)
  end
  glow(ex, ey, r * 2, A.mid, open * 0.6)
  normal()
  for pass = 1, 2 do
    local g = pass == 1 and 1.14 or 1
    color(pass == 1 and A.edge or WHITE, min(1, open * 1.6))
    gfx.polygon("fill", ex - r * 1.2 * g, ey, ex - r * 0.5, ey - r * 0.6 * open * g, ex + r * 0.5, ey - r * 0.6 * open * g, ex + r * 1.2 * g, ey, ex + r * 0.5, ey + r * 0.6 * open * g, ex - r * 0.5, ey + r * 0.6 * open * g)
  end
  color(A.mid, open); gfx.circle("fill", ex + A.dx * r * 0.2, ey + A.dy * r * 0.1, r * 0.5 * open)
  color(A.dark, open); gfx.ellipse("fill", ex + A.dx * r * 0.2, ey + A.dy * r * 0.1, r * 0.14, r * 0.42 * open)
  additive()
  for i = 0, 2 do
    local v = span(A.t, 0.3 + i * 0.13, 0.75 + i * 0.1)
    ring(A.x, A.y, r * (2.1 - v * 1.7), 3, A.core, sin(v * pi) * 0.9)
  end
end

MOTIF.powder = function()
  local r = A.U
  for i = 1, 60 do
    local go = out3(span(A.t, rnd(i, 331) * 0.15, 0.45 + rnd(i, 331) * 0.15))
    local fall = span(A.t, 0.35, 1)
    local a = min(1, go * 3) * (1 - span(A.t, 0.65, 1))
    local g, d = rnd(i, 332) * TAU, r * (0.2 + rnd(i, 333) * 1.7) * go
    local x = lerp(A.ox, A.x, go) + cos(g) * d + sin(A.t * 7 + i) * 4
    local y = lerp(A.oy, A.y - r * 0.7, go) - sin(go * pi) * r + sin(g) * d * 0.7 + fall * r * 1.3
    if i <= 22 then
      normal(); glow(x, y, r * (0.7 + rnd(i, 334) * 0.7), i % 2 == 0 and A.mid or A.edge, a * 0.5)
    else
      additive(); color(i % 2 == 0 and WHITE or A.core, a * (0.5 + 0.5 * sin(A.t * 16 + i)))
      star(x, y, r * 0.2, i, 4, 0.2)
    end
  end
end

MOTIF.charm = function()
  -- What the move is made of, sent over in a winding line to circle its target.
  local r = A.U
  additive()
  glow(A.x, A.y, r * 2, A.mid, sin(span(A.t, 0.3, 1) * pi) * 0.5)
  for i = 1, 18 do
    local v = A.t * 1.7 - i * 0.035
    if v > 0 and v < 1.6 then
      local go = min(1, v / 0.75)
      local turn = i / 18 * TAU + A.t * 9 * A.spin
      local near = span(v, 0.6, 0.95)
      local o = sin(go * 8 + A.t * 5) * r * 0.55 * (1 - near)
      local x = lerp(A.ox, A.x, go) - A.dy * o + cos(turn) * r * 1.35 * near
      local y = lerp(A.oy, A.y, go) + A.dx * o + sin(turn) * r * 0.6 * near
      local a = min(1, v * 6) * (1 - span(A.t, 0.75, 1))
      additive(); glow(x, y, r * 0.42, A.mid, a * 0.5)
      matterMode(); matter(x, y, A.piece * 0.95, turn + pi / 2, a)
    end
  end
  additive()
  for i = 0, 1 do
    local v = span(A.t, 0.45 + i * 0.15, 0.8 + i * 0.2)
    ring(A.x, A.y, r * (1.8 - v * 1.2), 2.5, A.core, sin(v * pi) * 0.8)
  end
end

MOTIF.snare = function()
  local x, y, r = A.x, A.y, A.U
  local go = out3(span(A.t, 0.05, 0.4))
  local a = 1 - span(A.t, 0.7, 1)
  additive()
  -- Strands thrown over, then drawn tight into a net.
  for i = 1, 8 do
    local g = i / 8 * TAU
    local pull = span(A.t, 0.4, 0.6)
    local ex, ey = x + cos(g) * r * (2 - pull * 0.5), y + sin(g) * r * (1.6 - pull * 0.4)
    softLine(lerp(A.ox, x, go), lerp(A.oy, y, go), lerp(A.ox, ex, go), lerp(A.oy, ey, go), 3, A.mid, a * 0.7)
    softLine(lerp(A.ox, x, go), lerp(A.oy, y, go), lerp(A.ox, ex, go), lerp(A.oy, ey, go), 1.3, WHITE, a * 0.9)
  end
  local net = span(A.t, 0.35, 0.6)
  for i = 1, 4 do sigil(x, y, r * i * 0.42 * net, 8, 0, 1.6, i % 2 == 0 and A.core or A.mid, a * net) end
  matterMode()
  for i = 1, 10 do
    local v = span(A.t, 0.35 + rnd(i, 341) * 0.2, 0.6 + rnd(i, 341) * 0.2)
    local px = x + (rnd(i, 342) - 0.5) * r * 4
    matter(px, lerp(-r, A.ground + (rnd(i, 343) - 0.5) * r * 0.6, in2(v)), A.piece, pi / 2, v > 0 and a or 0)
  end
end

-- ------- the user's own

local HEXES = { { 0, 0 }, { 1, 0 }, { -1, 0 }, { 0.5, 0.87 }, { -0.5, 0.87 }, { 0.5, -0.87 }, { -0.5, -0.87 },
  { 1.5, 0.87 }, { -1.5, 0.87 }, { 1.5, -0.87 }, { -1.5, -0.87 }, { 0, 1.74 }, { 0, -1.74 }, { 2, 0 }, { -2, 0 },
  { 1, 1.74 }, { -1, 1.74 }, { 1, -1.74 }, { -1, -1.74 } }
MOTIF.shield = function()
  local x, y, r = A.x, A.y, A.U
  local R = r * 1.75
  local a = 1 - span(A.t, 0.72, 1)
  additive()
  glow(x, y, R * 1.35, A.mid, a * 0.45 * out3(span(A.t, 0, 0.3)))
  -- Cells lock in from the middle, then a glint crosses the finished dome.
  local cell = R * 0.4
  for i, h in ipairs(HEXES) do
    local d = sqrt(h[1] * h[1] + h[2] * h[2]) / 2
    local v = span(A.t, d * 0.25, d * 0.25 + 0.18)
    if v > 0 then
      local cx, cy = x + h[1] * cell * 0.98 * (1 - d * 0.1), y + h[2] * cell * 0.98 * (1 - d * 0.1)
      local shine = max(0, 1 - abs((A.t - 0.45) * 5 - (h[1] + h[2]) * 0.35) * 1.4)
      local size = cell * 0.53 * (1 + (1 - v) * 0.8)
      color(A.mid, a * v * (0.22 + shine * 0.5))
      gfx.circle("fill", cx, cy, size, 6)
      width(1.6); color(shine > 0.3 and WHITE or A.core, a * v * 0.95)
      gfx.circle("line", cx, cy, size, 6)
    end
  end
  ring(x, y, R * out3(span(A.t, 0, 0.35)), 3, A.core, a)
  crescent(x, y, R * 0.92, -pi * 0.9, -pi * 0.55, r * 0.26, WHITE, a * 0.85)
  local v = span(A.t, 0.35, 0.8)
  ring(x, y, R * (1 + v * 0.6), 2.5, A.mid, sin(v * pi) * 0.8)
end

UNDER.aura = function()
  local a = sin(A.t * pi)
  additive()
  glow(A.x, A.ground, A.U * 2.4, A.mid, a * 0.8, A.U * 0.85)
  for i = 0, 1 do
    local v = (A.t * 2 + i / 2) % 1
    ring(A.x, A.ground, A.U * (0.6 + v * 1.9), 3 * (1 - v) + 0.5, A.core, a * (1 - v), A.U * (0.6 + v * 1.9) * 0.34)
  end
end
MOTIF.aura = function()
  local x, r, g = A.x, A.U, A.ground
  local a = sin(span(A.t, 0, 1) * pi)
  additive()
  softLine(x, g, x, g - r * 4.2, r * 1.5, A.mid, a * 0.45)
  -- Tongues of energy licking up either side.
  for i = 1, 16 do
    local v = (A.t * 1.9 + rnd(i, 351)) % 1
    local side = (i - 8.5) / 8.5
    local px = x + side * r * 1.35 + sin(v * 7 + i) * 4
    local h = r * (0.9 + rnd(i, 352) * 1.1)
    softLine(px, g - v * r * 2.5, px, g - v * r * 2.5 - h, 4.5, i % 2 == 0 and A.core or A.mid, a * sin(v * pi) * 0.9)
  end
  for i = 0, 2 do
    local v = (A.t * 1.6 + i / 3) % 1
    crescent(x, g - v * r * 3, r * 1.5, A.t * 12 + i * 2, A.t * 12 + i * 2 + 3.4, 7, A.core, a * sin(v * pi), r * 0.42)
  end
  matterMode()
  for i = 1, 14 do
    local v = (A.t * 1.4 + rnd(i, 353)) % 1
    matter(x + (rnd(i, 354) - 0.5) * r * 3, g - v * r * 3.6, A.piece * 0.65, -pi / 2, a * sin(v * pi))
  end
end

UNDER.heal = UNDER.aura
MOTIF.heal = function()
  local x, r, g = A.x, A.U, A.ground
  local a = sin(A.t * pi)
  additive()
  softLine(x, g + 4, x, g - r * 4.6, r * 1.7, A.mid, a * 0.5)
  softLine(x, g + 4, x, g - r * 4.6, r * 0.8, A.core, a * 0.35)
  -- A double ribbon winding up round the monster.
  for s = 0, 1 do
    local px, py
    for i = 0, 34 do
      local v = i / 34
      local head = A.t * 1.7
      local vis = v < head and max(0, 1 - (head - v) * 1.3) or 0
      local q = v * 11 + s * pi + A.t * 4
      local nx, ny = x + cos(q) * r * 1.3, g - v * r * 3.8 + sin(q) * r * 0.24
      if px and vis > 0 then
        softLine(px, py, nx, ny, 5, A.mid, vis * 0.7); softLine(px, py, nx, ny, 2, WHITE, vis * 0.95)
      end
      px, py = nx, ny
    end
  end
  for i = 1, 9 do
    local v = (A.t * 1.25 + rnd(i, 361)) % 1
    local cx, cy = x + (rnd(i, 362) - 0.5) * r * 2.8, g - v * r * 3.4
    local s, al = r * 0.22 * (0.7 + rnd(i, 363) * 0.6), a * sin(v * pi)
    glow(cx, cy, s * 3, A.mid, al * 0.6)
    color(WHITE, al)
    gfx.rectangle("fill", cx - s, cy - s * 0.32, s * 2, s * 0.64)
    gfx.rectangle("fill", cx - s * 0.32, cy - s, s * 0.64, s * 2)
  end
end

-- ------- the whole field

UNDER.terrain = function()
  local a = min(1, A.t * 4) * (1 - span(A.t, 0.7, 1))
  local cx, cy = A.left + A.wide / 2, A.ground
  local R = A.wide * 0.62 * out3(span(A.t, 0, 0.6))
  additive()
  glow(cx, cy, R, A.mid, a * 0.6, R * 0.34)
  for i = 1, 7 do ring(cx, cy, R * i / 7, 1.8, i % 2 == 0 and A.core or A.mid, a * 0.8, R * i / 7 * 0.32) end
  for i = 1, 20 do
    local g = i / 20 * TAU + A.t * 0.7 * A.spin
    softLine(cx, cy, cx + cos(g) * R, cy + sin(g) * R * 0.32, 1.6, A.core, a * 0.55)
  end
end
MOTIF.terrain = function()
  local a = min(1, A.t * 4) * (1 - span(A.t, 0.65, 1))
  matterMode()
  for i = 1, 46 do
    local v = (rnd(i, 371) + A.t * (0.7 + rnd(i, 372) * 0.6)) % 1
    local depth = rnd(i, 373)
    matter(A.left + rnd(i, 374) * A.wide + sin(v * 6 + i) * 9, A.ground + depth * 60 - v * A.U * 5, A.piece * (0.55 + depth * 0.7), -pi / 2 + sin(v * 5 + i) * 0.5, a * sin(v * pi))
  end
  additive()
  for i = 1, 6 do
    local v = span(A.t, i * 0.06, 0.5 + i * 0.07)
    softLine(A.left + (i - 0.5) / 6 * A.wide, A.ground + 20, A.left + (i - 0.5) / 6 * A.wide, A.ground - A.U * 5, A.U * 0.7, A.mid, sin(v * pi) * 0.4)
  end
end

-- ------- entry points

-- A small turn of a palette's hue, so two moves of one type are not one
-- colour.  Kept small: the type still has to read.
local function tint(c, k)
  local r, g, b = c[1], c[2], c[3]
  return clamp(r + (g - b) * k, 0, 1), clamp(g + (b - r) * k, 0, 1), clamp(b + (r - g) * k, 0, 1)
end

A.core, A.mid, A.edge, A.dark, A.sand, A.storm = { 0, 0, 0 }, { 0, 0, 0 }, { 0, 0, 0 }, { 0, 0, 0 }, { 0.80, 0.72, 0.58 }, { 0.13, 0.14, 0.22 }

local function set3(into, r, g, b) into[1], into[2], into[3] = r, g, b end

-- spec: x, y (target), ox, oy (user), t, hit, motif, palette, scale, weight,
-- strikes, variant, seed, delivery, and the field: left, top, width, bottom.
local function begin(g, spec)
  gfx = g
  meshes()
  A.t = clamp(spec.t, 0, 1)
  A.hit = clamp(tonumber(spec.hit) or 0.42, 0.1, 0.9)
  A.w = clamp(A.t / A.hit, 0, 1)
  A.p = A.t > A.hit and (A.t - A.hit) / (1 - A.hit) or 0
  -- The aftermath measured in wind-ups, for a volley that runs across both.
  A.after = (1 - A.hit) / A.hit
  A.x, A.y, A.ox, A.oy = spec.x, spec.y, spec.ox, spec.oy
  local dx, dy = A.x - A.ox, A.y - A.oy
  local d = sqrt(dx * dx + dy * dy)
  if d < 1 then
    -- Aimed at itself: borrow the way it faces.
    dx, dy, d = spec.facing or 1, 0, 1
  end
  A.dist, A.dx, A.dy, A.ang = d, dx / d, dy / d, atan2(dy, dx)
  A.dir = dx < 0 and -1 or 1
  A.U = 38 * clamp(tonumber(spec.scale) or 1, 0.8, 1.45)
  A.weight = clamp(tonumber(spec.weight) or 3, 0, 5)
  A.power = A.weight / 5
  A.piece = 6 + A.power * 3
  A.strikes = clamp(floor(tonumber(spec.strikes) or 1), 1, 4)
  A.variant = floor(tonumber(spec.variant) or 0) % 256
  A.var = A.variant / 256 * TAU
  A.spin = A.variant % 2 == 0 and 1 or -1
  A.tilt = ((A.variant % 7) / 6 - 0.5) * 0.7
  A.seed = tonumber(spec.seed) or 0
  A.delivery = spec.delivery
  A.left, A.top, A.wide, A.bottom = spec.left, spec.top, spec.width, spec.bottom
  A.ground = A.y + 27
  local pal = Vfx.palette(spec.palette)
  local k = ((A.variant % 11) / 10 - 0.5) * 0.24
  set3(A.core, tint(pal[1], k)); set3(A.mid, tint(pal[2], k)); set3(A.edge, tint(pal[3], k))
  if spec.palette == "NORMAL" then
    -- Light with no element is warm rather than white, or it is only glare.
    set3(A.core, 1, 0.95, 0.80); set3(A.mid, 0.98, 0.74 + k, 0.40); set3(A.edge, 0.72, 0.45 + k, 0.24)
  end
  set3(A.dark, A.edge[1] * 0.35, A.edge[2] * 0.35, A.edge[3] * 0.4)
  A.matterName = MADE_OF[spec.palette] or "spark"
  A.matter = MATTER[A.matterName]
  A.isLight = LIGHT[A.matterName] == true
end

-- Every call leaves the graphics state as it found it, a throw included.
local function guarded(fn)
  -- What the driver cannot report goes back to LOVE's own default.
  local function was(name, ...)
    local get = gfx["get" .. name]
    local got = type(get) == "function" and { pcall(get) } or {}
    if got[1] and got[2] ~= nil then return { unpack(got, 2) } end
    return { ... }
  end
  local line, join = was("LineWidth", 1), was("LineJoin", "miter")
  local blend, col = was("BlendMode", "alpha"), was("Color", 1, 1, 1, 1)
  local ok, err = pcall(fn)
  local function back(name, with)
    if gfx["set" .. name] then pcall(gfx["set" .. name], unpack(with)) end
  end
  back("LineWidth", line); back("LineJoin", join); back("BlendMode", blend); back("Color", col)
  return ok, err
end

function M.has(motif) return type(motif) == "string" and MOTIF[motif] ~= nil end

-- Under the monsters: the field darkens towards the move's colour so the light
-- over it reads, then whatever the motif puts on the ground.
function M.backdrop(g, spec)
  if not M.has(spec.motif) then return false end
  gfx = g
  return guarded(function()
    begin(g, spec)
    local deep = 0.16 + A.power * 0.42
    local a = deep * span(A.t, 0, 0.18) * (1 - span(A.t, 0.72, 1))
    normal()
    gfx.setColor(A.edge[1] * 0.22, A.edge[2] * 0.22, A.edge[3] * 0.30, a)
    gfx.rectangle("fill", A.left - 12, A.top - 12, A.wide + 24, A.bottom - A.top + 24)
    if A.weight >= 4 and A.p > 0 and A.p < 0.6 then
      -- Lines of force off a heavy blow.
      additive()
      local v = A.p / 0.6
      for i = 1, 22 do
        local ang = i / 22 * TAU + rnd(i, 381) * 0.25
        local d0 = A.U * (2.4 + v * 5)
        softLine(A.x + cos(ang) * d0, A.y + sin(ang) * d0, A.x + cos(ang) * (d0 + 260), A.y + sin(ang) * (d0 + 260),
          3 + rnd(i, 382) * 5, A.mid, (1 - v) * 0.4)
      end
    end
    local under = UNDER[spec.motif]
    if under then under() end
  end)
end

function M.draw(g, spec)
  if not M.has(spec.motif) then return false end
  gfx = g
  return guarded(function()
    begin(g, spec)
    MOTIF[spec.motif]()
  end)
end

M.MOTIFS = {}
for name in pairs(MOTIF) do M.MOTIFS[#M.MOTIFS + 1] = name end
table.sort(M.MOTIFS)

return M
