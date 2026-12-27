-- The stage the battle effects are lit and filmed on: a small 3D renderer over
-- the painted arena.  src/MoveScene.lua says what happens in each effect; this
-- file knows nothing about moves.
--
-- What it has:
--   * a perspective camera laid over the painting, so a point on the painted
--     ground and a monster standing on it are places in one 3D space;
--   * lit solid models, with a depth buffer the monsters are in too, so a rock
--     or a ribbon passes behind one and in front of the other;
--   * particles worked out on the graphics card (thousands for one draw);
--   * smoke and fire from a baked volume, lit like the rest;
--   * lights that fall on the painted ground and on the monsters, which throw
--     shadows across it;
--   * glow, bent light and a soft shoulder for the brights.
--
-- One frame: `open` turns the field layer's drawing into a texture, the field
-- is drawn as ever, `mons` keeps the monsters' outline, the scene is queued,
-- and `close` draws all of it back where the field was going.
--
-- Everything is an original shape made of numbers; nothing is loaded from disk.
-- A machine without shaders or half-float canvases says no from `ready`, and
-- src/MoveArt.lua's flat drawings are used instead.

local M = {}

local sin, cos, pi = math.sin, math.cos, math.pi
local unpack = unpack or table.unpack
local max, min, floor, sqrt = math.max, math.min, math.floor, math.sqrt

-- ------- the camera
--
-- World: x right, y away from the viewer, z up, in arena pixels.  (CX, CY) is
-- the arena pixel the world's origin sits on.
M.CX, M.CY, M.DIST = 320, 190, 760
M.WIDE, M.TALL = 640, 360      -- the arena
M.SIN, M.COS = 0.5, 0.8660254

-- The place on the ground a painted pixel shows.
function M.ground(px, py)
  local sy = py - M.CY
  local y = -sy / (M.SIN + sy * M.COS / M.DIST)
  return (px - M.CX) * (1 + y * M.COS / M.DIST), y
end

-- Where a world point is painted.
function M.project(x, y, z)
  local w = max(0.05, 1 + (y * M.COS - z * M.SIN) / M.DIST)
  return M.CX + x / w, M.CY - (y * M.SIN + z * M.COS) / w, w
end

-- ------- shaders

local HEAD = [[
#ifdef GL_ES
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#endif
#endif
]]

local CAMERA = HEAD .. [[
uniform vec4 uCam;
uniform float uCos;
vec4 filmed(mat4 tp, vec3 p) {
  float dz = p.y * uCos - p.z * uCam.w;
  float w = max((uCam.z + dz) / uCam.z, 0.05);
  vec4 c = tp * vec4(uCam.xy + vec2(p.x, -(p.y * uCam.w + p.z * uCos)) / w, 0.0, 1.0);
  return vec4(c.xy * w, clamp(dz / 1500.0, -0.99, 0.99) * w, w);
}
vec3 facing(vec2 o) { return vec3(o.x, o.y * uCam.w, o.y * uCos); }
]]

local LIGHTS = [[
uniform vec4 uLightAt[4];
uniform vec4 uLightIs[4];
]]

local SRC = {}

-- Tiling noise: r clouds, g finer clouds, b ridges, a cells.
SRC.noise = { pixel = HEAD .. [[
float hash(vec2 p, float per) {
  p = mod(p, per);
  vec3 q = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
  q += dot(q, q.yzx + 33.33);
  return fract((q.x + q.y) * q.z);
}
float value(vec2 p, float per) {
  vec2 i = floor(p), f = fract(p);
  f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  return mix(mix(hash(i, per), hash(i + vec2(1.0, 0.0), per), f.x),
    mix(hash(i + vec2(0.0, 1.0), per), hash(i + vec2(1.0, 1.0), per), f.x), f.y);
}
float cells(vec2 p, float per) {
  vec2 i = floor(p), f = fract(p);
  float a = 8.0, b = 8.0;
  for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
    vec2 g = vec2(float(x), float(y));
    vec2 o = vec2(hash(i + g, per), hash(i + g + 17.0, per));
    float d = length(g + o - f);
    if (d < a) { b = a; a = d; } else if (d < b) { b = d; }
  }
  return b - a;
}
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  float n = 0.0, m = 0.0, r = 0.0, amp = 0.5, per = 4.0;
  for (int i = 0; i < 6; i++) {
    n += amp * value(uv * per, per);
    m += amp * value(uv * per * 2.0 + 5.0, per * 2.0);
    r += amp * (1.0 - abs(2.0 * value(uv * per + 9.0, per) - 1.0));
    amp *= 0.5; per *= 2.0;
  }
  return vec4(n, m, r * r, clamp(cells(uv * 6.0, 6.0) * 1.6, 0.0, 1.0));
}
]] }

M.NOISE = SRC.noise.pixel   -- src/TerrainStage.lua's ground is grained with it too

-- Sixteen frames of a ball of smoke coming apart: r how thick, gb which way
-- its surface faces, a how deep the light gets.
SRC.puff = { pixel = HEAD .. [[
float hash(vec3 p) {
  p = fract(p * 0.1031); p += dot(p, p.zyx + 31.32);
  return fract((p.x + p.y) * p.z);
}
float value(vec3 p) {
  vec3 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
  return mix(mix(mix(hash(i), hash(i + vec3(1,0,0)), f.x), mix(hash(i + vec3(0,1,0)), hash(i + vec3(1,1,0)), f.x), f.y),
    mix(mix(hash(i + vec3(0,0,1)), hash(i + vec3(1,0,1)), f.x), mix(hash(i + vec3(0,1,1)), hash(i + vec3(1,1,1)), f.x), f.y), f.z);
}
float thick(vec3 p, float age, float seed) {
  float n = 0.0, a = 0.5; vec3 q = p * 2.3 + vec3(seed * 7.0, age * 1.1, seed * 3.0);
  for (int i = 0; i < 4; i++) { n += a * value(q); q = q * 2.07 + 1.7; a *= 0.5; }
  return clamp((0.80 - length(p)) * 1.5 + (n - 0.5) * (2.0 + age * 1.6) - age * 0.25, 0.0, 1.0);
}
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  vec2 g = uv * 4.0; vec2 cell = floor(g);
  vec2 p = fract(g) * 2.0 - 1.0; p *= 1.06;
  float age = mod(cell.x, 4.0) / 3.0, seed = cell.y;
  float left = 1.0, deep = 0.0; vec3 n = vec3(0.0);
  for (int i = 0; i < 20; i++) {
    vec3 q = vec3(p, 1.0 - float(i) / 10.0);
    float d = thick(q, age, seed);
    if (d > 0.01) {
      vec3 e = vec3(thick(q + vec3(0.12, 0, 0), age, seed), thick(q + vec3(0, 0.12, 0), age, seed), 0.0) - d;
      float take = left * (1.0 - exp(-d * 0.55));
      n -= vec3(e.xy, 0.0) * take; deep += take * float(i) / 20.0; left -= take;
    }
  }
  float edge = smoothstep(1.0, 0.86, max(abs(p.x), abs(p.y)));
  return vec4((1.0 - left) * edge, clamp(n.xy * 1.6 * 0.5 + 0.5, 0.0, 1.0), clamp(1.0 - deep * 1.3, 0.0, 1.0));
}
]] }

-- Particles.  Each is born, flies and dies by arithmetic on its own four
-- random numbers, so a frame is a function of the clock and nothing is kept.
SRC.dots = { vertex = CAMERA .. [[
attribute vec4 aSeed;
attribute vec4 aMore;
uniform float uNow, uSeed;
uniform vec4 uBorn;   // first, last, life, life's spread
uniform vec3 uFrom, uTo, uRoom, uDir, uAim, uPull;
uniform vec4 uFly;    // speed, its spread, cone, drag
uniform vec4 uForce;  // gravity, swirl, draw to uAim, turbulence
uniform vec4 uSize;   // at birth, at death, spread, stretch
varying vec4 vLife;   // age 0..1, random, random, brightness
varying vec2 vAt;
varying vec4 vTurn;
vec3 ball(vec2 r) {
  float z = r.x * 2.0 - 1.0, a = r.y * 6.28318, s = sqrt(max(0.0, 1.0 - z * z));
  return vec3(s * cos(a), s * sin(a), z);
}
vec3 where(float age, float life, vec4 r, vec4 q) {
  float u = clamp(age / life, 0.0, 1.0);
  vec3 s = mix(uFrom, uTo, r.x) + ball(q.xy) * uRoom * pow(q.z, 0.4);
  vec3 dir = mix(uDir, ball(q.wz), uFly.z);
  vec3 v = dir * uFly.x * (1.0 - uFly.y * r.y);
  float k = max(uFly.w, 0.01);
  vec3 p = s + v * (1.0 - exp(-k * age)) / k;
  p.z -= 0.5 * uForce.x * age * age;
  vec3 w = vec3(sin(age * 5.1 + q.x * 40.0) + sin(age * 9.7 + q.y * 31.0) * 0.5,
    cos(age * 4.3 + q.z * 37.0) + sin(age * 8.3 + q.w * 23.0) * 0.5, sin(age * 6.1 + r.w * 29.0));
  p += w * uForce.w * u;
  float a = uForce.y * age; vec2 o = p.xy - uPull.xy;
  p.xy = uPull.xy + vec2(o.x * cos(a) - o.y * sin(a), o.x * sin(a) + o.y * cos(a));
  p = mix(p, uAim, uForce.z * u * u);
  if (p.z < 0.0 && uForce.x > 0.0) p.z = -p.z * 0.35;
  return p;
}
vec4 position(mat4 tp, vec4 at) {
  vec4 r = fract(aSeed + uSeed * vec4(0.731, 0.317, 0.553, 0.179));
  vec4 q = fract(aMore + uSeed * vec4(0.419, 0.867, 0.241, 0.613));
  float life = uBorn.z * (1.0 - uBorn.w * q.w);
  float age = uNow - mix(uBorn.x, uBorn.y, r.z);
  vAt = at.xy;
  float u = age / life;
  vLife = vec4(clamp(u, 0.0, 1.0), r.w, q.x, 0.0);
  vTurn = vec4(1.0, 0.0, q.y, 0.0);
  if (age <= 0.0 || age >= life) return vec4(2.0, 2.0, 2.0, 1.0);
  vec3 p = where(age, life, r, q);
  float size = mix(uSize.x, uSize.y, u) * (1.0 - uSize.z * r.w);
  vec2 o = at.xy;
  if (uSize.w > 0.0) {
    vec3 b = where(max(age - 0.02, 0.0), life, r, q);
    vec3 v = p - b;
    vec2 d = vec2(v.x, v.y * uCam.w + v.z * uCos);
    float l = length(d); d = l > 0.001 ? d / l : vec2(1.0, 0.0);
    o = vec2(d.x * o.x * (size + l * uSize.w) - d.y * o.y * size, d.y * o.x * (size + l * uSize.w) + d.x * o.y * size);
  } else {
    float a = q.x * 6.28 + (q.y - 0.5) * age * 5.0; float ca = cos(a), sa = sin(a);
    vTurn.xy = vec2(ca, sa);
    o = vec2(o.x * ca - o.y * sa, o.x * sa + o.y * ca) * size;
  }
  vLife.w = smoothstep(0.0, 0.06, u) * (1.0 - smoothstep(0.6, 1.0, u));
  vTurn.w = p.z;
  return filmed(tp, p + facing(o));
}
]], pixel = HEAD .. [[
varying vec4 vLife;
varying vec2 vAt;
varying vec4 vTurn;
uniform Image uPuff;
uniform float uKind;
uniform vec4 uHot, uMid, uCold;  // rgb light; a how much it hides what is behind
uniform vec3 uSun;               // where the light comes from, on screen
uniform vec4 uGlowUp;            // rgb the light on smoke, a how much it erodes
float ell(vec2 p, vec2 r) { return length(p / r) - 1.0; }
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  float u = vLife.x;
  vec4 ramp = u < 0.4 ? mix(uHot, uMid, u / 0.4) : mix(uMid, uCold, (u - 0.4) / 0.6);
  float d = length(vAt);
  if (uKind < 0.5) {                       // a point of light
    float g = max(0.0, 1.0 - d); g = g * g * (0.35 + 3.0 * g * g * g);
    return vec4(ramp.rgb * g * vLife.w, ramp.a * g * vLife.w);
  }
  if (uKind < 1.5) {                       // a streak
    float along = clamp(vAt.x * 0.5 + 0.5, 0.0, 1.0);
    float w = max(0.0, 1.0 - abs(vAt.y)); w = w * w * w;
    float g = w * along * along * (1.0 - smoothstep(0.9, 1.0, along));
    return vec4(ramp.rgb * g * vLife.w, 0.0);
  }
  if (uKind < 2.5) {                       // smoke, flame
    vec2 p = clamp(vAt * 0.5 + 0.5, 0.01, 0.99);
    float f = u * 2.99, row = floor(vLife.y * 3.99);
    vec4 a = Texel(uPuff, (vec2(floor(f), row) + p) * 0.25);
    vec4 b = Texel(uPuff, (vec2(floor(f) + 1.0, row) + p) * 0.25);
    vec4 s = mix(a, b, fract(f));
    float thick = smoothstep(uGlowUp.a * u, uGlowUp.a * u + 0.35, s.r) * vLife.w;
    vec2 n = (s.gb - 0.5) * 2.0;
    n = vec2(n.x * vTurn.x - n.y * vTurn.y, n.x * vTurn.y + n.y * vTurn.x);
    float lit = clamp(dot(vec3(n, 0.55), uSun), 0.0, 1.2);
    float heat = clamp(s.r * s.a * 1.5 - u * 0.9 + 0.25, 0.0, 1.0);
    vec4 fire = heat > 0.5 ? mix(uMid, uHot, heat * 2.0 - 1.0) : mix(uCold, uMid, heat * 2.0);
    vec3 col = fire.rgb * (0.55 + 0.45 * lit) + uGlowUp.rgb * lit * fire.a;
    return vec4(col * thick, fire.a * thick);
  }
  // Small solid things, turning as they fall: the light runs over them.
  float spin = vLife.y * 20.0 + u * (6.0 + vLife.z * 14.0);
  float flat_ = cos(spin); vec2 p = vAt; float e = 1.0; vec3 n = vec3(0.0, 0.0, 1.0);
  if (uKind < 3.5) {                       // drop of water
    e = d - 0.8; n = normalize(vec3(p, sqrt(max(0.05, 1.0 - d * d))));
    float rim = pow(1.0 - n.z, 2.0), hi = pow(max(dot(n, normalize(vec3(-0.4, 0.6, 0.7))), 0.0), 30.0);
    float m = 1.0 - smoothstep(-0.12, 0.0, e);
    return vec4((ramp.rgb * (0.35 + rim * 1.6) + hi * 3.0) * m * vLife.w, (0.30 + rim * 0.5) * m * vLife.w);
  }
  if (uKind < 4.5) {                       // leaf, petal, feather
    p.y /= max(0.18, abs(flat_));
    float w = 0.46 * (1.0 - p.x * p.x) * (1.0 + 0.35 * p.x);
    e = max(abs(p.y) - w, abs(p.x) - 0.95) * 2.0;
    n = normalize(vec3(p.y * 1.6, flat_, 0.7)); ramp.rgb *= 0.75 + 0.5 * smoothstep(0.0, 0.08, abs(p.y));
  } else if (uKind < 5.5) {                // sliver of ice, glass or stone
    p.y /= max(0.25, abs(flat_));
    e = (abs(p.y) * 1.9 + abs(p.x) - 0.9);
    n = normalize(vec3(p.x * 0.4, sign(p.y) * 0.9, 0.6 + flat_ * 0.5));
  } else if (uKind < 6.5) {                // heart
    p.x /= max(0.3, abs(flat_)); p *= 1.15; p.y = p.y * 1.05 + 0.1;
    float h = p.x * p.x + p.y * p.y - 0.42;
    e = (h * h * h - p.x * p.x * p.y * p.y * p.y) * 14.0; n = normalize(vec3(p * 1.4, 0.8));
  } else if (uKind < 7.5) {                // four-pointed glint
    float g = 0.05 / (abs(p.x * p.y) * 9.0 + 0.05) * max(0.0, 1.0 - d);
    return vec4(ramp.rgb * g * vLife.w * (0.5 + 0.5 * abs(flat_)), 0.0);
  } else if (uKind < 8.5) {                // plus
    e = min(max(abs(p.x) - 0.24, abs(p.y) - 0.75), max(abs(p.y) - 0.24, abs(p.x) - 0.75)) * 3.0;
    n = normalize(vec3(p, 0.8));
  } else if (uKind < 9.5) {                // arrow, pointing down
    p = vec2(vTurn.x * vAt.x - vTurn.y * vAt.y, vTurn.y * vAt.x + vTurn.x * vAt.y);
    e = min(max(abs(p.x) - 0.2, abs(p.y - 0.4) - 0.45), max(abs(p.x) * 0.9 - (p.y + 0.85), p.y)) * 3.0;
    n = normalize(vec3(p, 0.8));
  } else {                                 // a note
    p = vec2(vTurn.x * vAt.x - vTurn.y * vAt.y, vTurn.y * vAt.x + vTurn.x * vAt.y);
    vec2 h = p - vec2(-0.2, -0.55); h.y -= h.x * 0.35;
    e = min(ell(h, vec2(0.36, 0.26)), max(abs(p.x - 0.12) - 0.07, abs(p.y - 0.12) - 0.68));
    e = min(e, max(abs(p.y - 0.62 + p.x * 0.5) - 0.16, abs(p.x - 0.34) - 0.28)) * 2.0;
    n = normalize(vec3(p, 0.8));
  }
  float m = 1.0 - smoothstep(-0.10, 0.02, e);
  float lit = 0.45 + 0.75 * max(dot(n, uSun), 0.0);
  float hi = pow(max(dot(n, normalize(uSun + vec3(0.0, 0.0, 1.0))), 0.0), 24.0);
  return vec4((ramp.rgb * lit + hi * 1.4) * m * vLife.w, m * vLife.w * ramp.a);
}
]] }

-- Models.  uLook: x how solid it is (0 light only, 1 opaque), y shine, z how
-- much of it is grain, w how far it has burned away.
local MODEL_PIXEL = HEAD .. LIGHTS .. [[
varying vec3 vPos;
varying vec3 vNor;
varying vec3 vOwn;
varying float vPart;
uniform Image uNoise;
uniform vec4 uLook;
uniform vec4 uBase, uRim, uCore;   // skin; edge light, a its power; light from inside, a cracks
uniform float uNow;
uniform vec3 uEye;
vec3 grain(vec3 p, vec3 n) {
  vec3 w = abs(n); w /= w.x + w.y + w.z + 0.001;
  return Texel(uNoise, p.yz).rgb * w.x + Texel(uNoise, p.xz).rgb * w.y + Texel(uNoise, p.xy).rgb * w.z;
}
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  vec3 n = normalize(vNor), own = vOwn * 0.33 + vPart * 1.7;
  if (dot(n, uEye) < 0.0) n = -n;
  vec3 g = grain(own + vec3(0.0, 0.0, uNow * 0.15 * (1.0 - uLook.x)), n);
  float gone = g.x * 0.75 + g.y * 0.25 - uLook.w * 1.15 + 0.08;
  if (gone < 0.0) discard;
  float ember = uLook.w > 0.001 ? 1.0 - smoothstep(0.0, 0.09, gone) : 0.0;
  n = normalize(n + (g - 0.45) * uLook.z * 0.9);
  float edge = pow(1.0 - clamp(dot(n, uEye), 0.0, 1.0), uRim.a);
  vec3 skin = uBase.rgb * (1.0 - uLook.z * 0.6 + g.y * uLook.z * 1.2);
  vec3 lit = skin * (0.34 + 0.40 * clamp(n.z * 0.6 + 0.4, 0.0, 1.0) + 0.22 * clamp(-n.x * 0.5 - n.y * 0.4, 0.0, 1.0));
  vec3 shine = vec3(pow(max(dot(n, normalize(vec3(-0.35, -0.55, 0.75) + uEye)), 0.0), 36.0)) * uLook.y;
  for (int i = 0; i < 4; i++) {
    vec3 d = uLightAt[i].xyz - vPos; float r = length(d) + 0.01; d /= r;
    float f = 1.0 / (1.0 + r * r / (uLightAt[i].w * uLightAt[i].w));
    vec3 l = uLightIs[i].rgb * f;
    lit += skin * l * max(dot(n, d), 0.0);
    shine += l * pow(max(dot(n, normalize(d + uEye)), 0.0), 28.0) * uLook.y;
  }
  float vein = pow(clamp(g.z * 1.5 - 0.15, 0.0, 1.0), 3.0);
  vec3 light = uRim.rgb * edge + uCore.rgb * mix(1.0, vein * 2.2, uCore.a) + uRim.rgb * ember * 3.0;
  return vec4((lit + shine) * uBase.a + light, max(uLook.x, 0.0));
}
]]

SRC.model = { vertex = CAMERA .. [[
attribute vec3 aNor;
uniform vec3 uAt, uX, uY, uZ;
varying vec3 vPos;
varying vec3 vNor;
varying vec3 vOwn;
varying float vPart;
vec4 position(mat4 tp, vec4 at) {
  vOwn = at.xyz; vPart = 0.0;
  vPos = uAt + uX * at.x + uY * at.y + uZ * at.z;
  vNor = uX * aNor.x / dot(uX, uX) + uY * aNor.y / dot(uY, uY) + uZ * aNor.z / dot(uZ, uZ);
  return filmed(tp, vPos);
}
]], pixel = MODEL_PIXEL }

-- A burst of one model: each copy flies, tumbles and settles on its own.
SRC.debris = { vertex = CAMERA .. [[
attribute vec3 aNor;
attribute vec4 aSeed;
uniform float uClock, uSeed;
uniform vec3 uAt, uRoom, uDir;
uniform vec4 uFly;    // speed, spread, cone, gravity
uniform vec4 uBorn;   // first, last, life, size
uniform float uFloat; // rises and hangs instead of falling
varying vec3 vPos;
varying vec3 vNor;
varying vec3 vOwn;
varying float vPart;
vec3 turn(vec3 p, vec3 k, float a) { return p * cos(a) + cross(k, p) * sin(a) + k * dot(k, p) * (1.0 - cos(a)); }
vec4 position(mat4 tp, vec4 at) {
  vec4 r = fract(aSeed + uSeed * vec4(0.731, 0.317, 0.553, 0.179));
  float age = uClock - mix(uBorn.x, uBorn.y, r.w);
  vPart = r.x; vOwn = at.xyz; vNor = aNor; vPos = vec3(0.0);
  if (age <= 0.0 || age >= uBorn.z) return vec4(2.0, 2.0, 2.0, 1.0);
  float a = r.x * 6.28318, z = r.y * 2.0 - 1.0, s = sqrt(max(0.0, 1.0 - z * z));
  vec3 b = vec3(cos(a) * s, sin(a) * s, z);
  vec3 v = mix(uDir, b, uFly.z) * uFly.x * (1.0 - uFly.y * r.z);
  vec3 p = uAt + b * uRoom + v * age;
  p.z -= 0.5 * uFly.w * age * age;
  float size = uBorn.w * (0.45 + 0.75 * r.z);
  float spin = (4.0 + r.y * 9.0) * age;
  if (uFloat > 0.5) { p.z = uAt.z + (uRoom.z + v.z) * (1.0 - exp(-age * 3.0)) * (0.5 + r.y) + sin(age * 5.0 + a) * 3.0; spin *= 0.35; }
  else if (p.z < size * 0.4) { p.z = size * 0.4 + abs(fract((size * 0.4 - p.z) * 0.02) - 0.5) * 6.0 * exp(-age * 4.0); spin *= 0.5; }
  size *= smoothstep(0.0, 0.05, age) * (1.0 - smoothstep(0.72, 1.0, age / uBorn.z));
  vec3 k = normalize(vec3(cos(a * 3.0), sin(a * 5.0), 0.4 + r.w));
  vPos = p + turn(at.xyz, k, spin + a) * size; vNor = turn(aNor, k, spin + a);
  return filmed(tp, vPos);
}
]], pixel = MODEL_PIXEL }

-- Ribbons: a beam, the trail of a blade, a bolt.
SRC.ribbon = { vertex = CAMERA .. [[
varying vec2 vUv;
vec4 position(mat4 tp, vec4 at) { vUv = VertexTexCoord.xy; return filmed(tp, at.xyz); }
]], pixel = HEAD .. [[
varying vec2 vUv;
uniform Image uNoise;
uniform float uNow, uKind;
uniform vec4 uHot, uMid, uCold;
uniform vec4 uRun;   // head, tail, grain along, speed
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  float v = clamp(vUv.y, -1.0, 1.0), x = clamp(vUv.x, 0.0, 1.0), side = abs(v);
  vec4 n = Texel(uNoise, vec2(x * uRun.z - uNow * uRun.w, v * 0.22 + 0.31));
  vec4 m = Texel(uNoise, vec2(x * uRun.z * 2.3 - uNow * uRun.w * 1.7, v * 0.4 + 0.7));
  float on = smoothstep(uRun.y, uRun.y + 0.10, x) * (1.0 - smoothstep(uRun.x - 0.05, uRun.x, x));
  if (uKind < 0.5) {                      // a beam
    float body = 1.0 - smoothstep(0.25 + n.r * 0.55, 0.45 + n.r * 0.6, side);
    float core = exp(-side * side * 26.0);
    float wisps = pow(m.b, 2.0) * (1.0 - smoothstep(0.3, 1.0, side));
    vec3 col = uCold.rgb * body * 0.55 + uMid.rgb * (body * n.g * 0.9 + wisps * 1.6) + uHot.rgb * core * (0.8 + m.r * 0.6);
    float halo = pow(1.0 - side, 3.0) * 0.35;
    return vec4((col + uCold.rgb * halo) * on, body * uCold.a * on);
  }
  if (uKind < 1.5) {                      // the arc a blade leaves
    float fall = (x - uRun.y) / max(0.001, uRun.x - uRun.y);
    fall = clamp(fall, 0.0, 1.0);
    float lip = smoothstep(-1.0, 0.86, v) * (1.0 - smoothstep(0.90, 1.0, v));
    float cut = smoothstep(0.55 - fall * 0.55, 1.0 - fall * 0.4, n.r * 0.7 + lip * 0.75);
    float edge = smoothstep(0.62, 0.88, v) * (1.0 - smoothstep(0.90, 1.0, v));
    vec3 col = mix(uCold.rgb, uMid.rgb, lip) * cut * lip * (0.4 + m.b) + uHot.rgb * edge * fall;
    return vec4(col * on * fall, uCold.a * cut * lip * on * fall);
  }
  if (uKind < 2.5) {                      // lightning
    float core = exp(-side * side * 60.0), glow = pow(1.0 - side, 4.0);
    return vec4((uHot.rgb * core + uMid.rgb * glow * 0.5) * on, 0.0);
  }
  // A band of light, thin at both ends.
  float w = pow(max(0.0, 1.0 - side), 1.6);
  vec3 col = mix(uCold.rgb, uMid.rgb, w) * w * (0.5 + n.g) + uHot.rgb * pow(w, 5.0);
  return vec4(col * on, uCold.a * w * on);
}
]] }

-- Things painted on the ground: rings, cracks with a floor to them, a sigil.
SRC.decal = { vertex = CAMERA .. [[
uniform vec3 uAt;
uniform vec4 uBox;   // size x, size y, cos, sin
varying vec2 vUv;
varying vec2 vSee;
vec4 position(mat4 tp, vec4 at) {
  vUv = at.xy; vec2 p = at.xy * uBox.xy;
  p = vec2(p.x * uBox.z - p.y * uBox.w, p.x * uBox.w + p.y * uBox.z);
  vSee = vec2(uBox.w, uBox.z) / uBox.xy;
  return filmed(tp, uAt + vec3(p, 0.0));
}
]], pixel = HEAD .. [[
varying vec2 vUv;
varying vec2 vSee;
uniform Image uNoise;
uniform float uNow, uKind, uSeed;
uniform vec4 uHot, uMid, uCold;
uniform vec4 uRun;   // reach 0..1, width, strength, count
float line(float d, float w) { return exp(-d * d / (w * w)); }
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  float d = length(vUv), a = atan(vUv.y, vUv.x);
  if (d > 1.0) discard;
  vec4 n = Texel(uNoise, vUv * 0.9 + uSeed);
  if (uKind < 0.5) {                      // a wave running out
    float r = d + (n.r - 0.5) * 0.10;
    float w = line(r - uRun.x, uRun.y), in_ = smoothstep(uRun.x - uRun.y * 5.0, uRun.x, r) * step(r, uRun.x);
    return vec4((uHot.rgb * w * w + uMid.rgb * w + uCold.rgb * in_ * n.b) * uRun.z, uCold.a * w * uRun.z);
  }
  if (uKind < 1.5) {                      // cracks, seen down into
    float some = smoothstep(0.38, 0.62, Texel(uNoise, vUv * 0.35 + uSeed * 1.7).r + (0.45 - d) * 0.5);
    float open = clamp((uRun.x - d) * 3.0, 0.0, 1.0) * (1.0 - d * 0.75) * uRun.y * some;
    float wall = 0.0, hot = 0.0;
    for (int i = 0; i < 7; i++) {
      float k = float(i) / 6.0;
      vec2 p = vUv * 0.62 + vSee * k * 4.0 + uSeed + (n.rg - 0.5) * 0.05;
      float gap = Texel(uNoise, p).a;
      if (gap < open * (1.0 - k * 0.45)) { wall = 1.0; hot = k; } else if (wall > 0.5) { break; }
    }
    float lip = wall < 0.5 ? smoothstep(open + 0.10, open, Texel(uNoise, vUv * 0.62 + uSeed + (n.rg - 0.5) * 0.05).a) * step(0.01, open) : 0.0;
    vec3 col = mix(uCold.rgb * 0.15, uMid.rgb, hot * hot) + uHot.rgb * pow(hot, 6.0);
    return vec4((col * wall + uMid.rgb * lip * 0.10) * uRun.z, max(wall, lip * 0.4) * uRun.z);
  }
  if (uKind < 2.5) {                      // soft pool, eaten at the edge
    float m = 1.0 - smoothstep(uRun.x * (0.55 + n.r * 0.4), uRun.x, d);
    float rim = m * smoothstep(uRun.x * 0.45, uRun.x * 0.9, d);
    vec4 f = Texel(uNoise, vec2(a * 0.32 + uNow * 0.12, d * 0.8 - uNow * 0.5));
    return vec4((uMid.rgb * f.b * m + uHot.rgb * rim * f.r) * uRun.z, uCold.a * m * uRun.z);
  }
  if (uKind < 3.5) {                      // a drawn circle, turning
    float r = d / max(uRun.x, 0.01), s = a + uNow * 0.7, k = uRun.w;
    float w = uRun.y * 0.32;
    float g = line(r - 0.96, w) + line(r - 0.86, w * 0.7) + line(r - 0.5, w * 0.8);
    float seg = pi_k(s, k);
    g += line(r * seg - 0.86 * cos(3.14159 / k), w * 0.8) * step(r, 0.88);
    float seg2 = pi_k(-s * 1.0 + 0.5236, k);
    g += line(r * seg2 - 0.5 * cos(3.14159 / k), w * 0.8) * step(r, 0.52);
    float tick = step(0.6, fract(s * k * 6.0 / 6.28318)) * step(0.885, r) * step(r, 0.935);
    float fill = (1.0 - smoothstep(0.0, 1.0, r)) * 0.12 + n.b * 0.10 * step(r, 0.96);
    return vec4((uHot.rgb * g + uMid.rgb * (tick * 0.7 + fill)) * uRun.z, 0.0);
  }
  // Rings on water.
  float r = d * uRun.w - uNow * 1.6;
  float w = pow(0.5 + 0.5 * sin(r * 6.28318 + n.r * 2.0), 6.0) * (1.0 - d) * step(d, uRun.x);
  return vec4((uMid.rgb * w + uHot.rgb * w * w * 0.6) * uRun.z, uCold.a * w * uRun.z);
}
]] }
SRC.decal.pixel = SRC.decal.pixel:gsub("float line%(", [[
float pi_k(float a, float k) { float s = 6.28318 / k; return cos(mod(a, s) - s * 0.5); }
float line(]], 1)

-- A wall of water: one sheet, bent into a breaking wave.
SRC.wave = { vertex = CAMERA .. [[
uniform vec3 uAt;
uniform vec4 uBox;   // along x, along y, height, half its width
uniform float uNow, uCurl, uSeed;
varying vec3 vPos;
varying vec3 vNor;
varying vec2 vUv;
vec3 sheet(vec2 q) {
  float s = q.y * 2.0 - 1.0, v = q.x;
  float tall = uBox.z * (1.0 - 0.50 * s * s) * (0.93 + 0.09 * sin(s * 7.0 + uNow * 3.0 + uSeed) + 0.05 * sin(s * 17.0 - uNow * 5.0));
  float x, z;
  if (v < 0.62) { float k = v / 0.62; x = -2.6 * (1.0 - k); z = pow(k, 2.1); }
  else {
    float a = (v - 0.62) / 0.38 * (1.6 + uCurl * 2.1);
    x = sin(a) * (0.34 + 0.20 * uCurl) + a * 0.05; z = 1.0 - (1.0 - cos(a)) * (0.42 - 0.05 * uCurl);
  }
  z += 0.035 * sin(v * 23.0 - uNow * 9.0 + s * 5.0) * (1.0 - v);
  x += 0.10 * sin(s * 5.0 + uNow * 2.0);
  vec3 o = vec3(x * tall + s * s * -0.35 * uBox.z, s * uBox.w, max(z, 0.0) * tall);
  return uAt + vec3(uBox.xy * o.x + vec2(-uBox.y, uBox.x) * o.y, o.z);
}
vec4 position(mat4 tp, vec4 at) {
  vUv = at.xy; vPos = sheet(at.xy);
  vec3 a = sheet(at.xy + vec2(0.01, 0.0)) - vPos, b = sheet(at.xy + vec2(0.0, 0.01)) - vPos;
  vNor = cross(a, b);
  return filmed(tp, vPos);
}
]], pixel = HEAD .. LIGHTS .. [[
varying vec3 vPos;
varying vec3 vNor;
varying vec2 vUv;
uniform Image uNoise;
uniform float uNow, uFade;
uniform vec3 uEye;
uniform vec4 uHot, uMid, uCold;
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  vec3 n = normalize(vNor + vec3(0.0001));
  if (dot(n, uEye) < 0.0) n = -n;
  vec4 a = Texel(uNoise, vec2(vUv.x * 1.3 - uNow * 0.55, vUv.y * 1.6));
  vec4 b = Texel(uNoise, vec2(vUv.x * 3.1 - uNow * 0.9, vUv.y * 3.4 + 0.4));
  n = normalize(n + vec3(a.r - 0.5, b.r - 0.5, a.g - 0.5) * 0.75);
  float edge = pow(1.0 - clamp(dot(n, uEye), 0.0, 1.0), 3.0);
  float up = smoothstep(0.15, 0.75, vUv.x);
  vec3 col = mix(uCold.rgb * 0.45, uMid.rgb * 0.75, up * (0.45 + a.g * 0.6));
  col += uMid.rgb * up * up * up * 0.45 + mix(uMid.rgb, vec3(1.0), 0.5) * edge * 0.55;
  col += pow(max(dot(n, normalize(vec3(-0.4, -0.45, 0.9) + uEye)), 0.0), 60.0) * 1.6;
  for (int i = 0; i < 2; i++) {
    vec3 d = uLightAt[i].xyz - vPos; float r = length(d) + 0.01;
    col += uLightIs[i].rgb * pow(max(dot(n, normalize(d / r + uEye)), 0.0), 20.0) / (1.0 + r * r / (uLightAt[i].w * uLightAt[i].w));
  }
  float lip = smoothstep(0.72, 1.0, vUv.x), streak = pow(b.b, 1.6) * smoothstep(0.25, 0.65, vUv.x) * 0.9;
  float foam = clamp(smoothstep(0.62 - lip * 0.55, 0.85 - lip * 0.4, a.g * 0.6 + b.g * 0.5) * (0.35 + lip) + streak * 0.55
    + smoothstep(0.12, 0.0, vUv.x) * b.g, 0.0, 1.0);
  col = mix(col, vec3(0.93, 0.97, 1.0) * (0.72 + 0.35 * max(n.z, 0.0)), foam);
  float s = abs(vUv.y * 2.0 - 1.0);
  float body = smoothstep(1.0, 0.82, s + (a.r - 0.5) * 0.3) * smoothstep(0.0, 0.10, vUv.x + (b.r - 0.5) * 0.08);
  if (vUv.x > 0.86 && b.g < (vUv.x - 0.86) * 3.6) discard;
  float all = body * uFade; if (all < 0.01) discard;
  return vec4(col * all, all * mix(0.86, 1.0, foam));
}
]] }

-- A spinning funnel, or the skin of a dome: a turned surface eaten by noise.
SRC.funnel = { vertex = CAMERA .. [[
uniform vec3 uAt;
uniform vec4 uBox;   // radius at the foot, at the top, height, lean
uniform float uNow, uTwist;
varying vec2 vUv;
varying float vBack;
varying float vEdge;
vec4 position(mat4 tp, vec4 at) {
  float h = at.y, a = at.x * 6.28318;
  float r = mix(uBox.x, uBox.y, pow(h, 1.35)) * (1.0 + 0.10 * sin(h * 11.0 - uNow * 7.0) + 0.06 * sin(a * 3.0 + uNow * 9.0));
  vec3 o = vec3(cos(a) * r, sin(a) * r, h * uBox.z);
  o.x += uBox.w * sin(h * 3.4 + uNow * 3.1) * h; o.y += uBox.w * 0.6 * cos(h * 2.7 + uNow * 2.6) * h;
  vUv = vec2(at.x, h); vBack = sin(a); vEdge = abs(cos(a));
  return filmed(tp, uAt + o);
}
]], pixel = HEAD .. [[
varying vec2 vUv;
varying float vBack;
varying float vEdge;
uniform Image uNoise;
uniform float uNow, uTwist, uFade;
uniform vec4 uHot, uMid, uCold;
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  vec2 p = vec2(vUv.x * 2.0 + vUv.y * uTwist - uNow * 1.1, vUv.y * 1.1 - uNow * 0.22);
  vec4 a = Texel(uNoise, p * vec2(1.0, 0.8)), b = Texel(uNoise, p * vec2(2.0, 2.4) + 0.37);
  float band = a.r * 0.65 + b.g * 0.45;
  float on = smoothstep(0.50, 0.72, band + vEdge * 0.10);
  on *= smoothstep(0.0, 0.08, vUv.y) * (1.0 - smoothstep(0.72, 1.0, vUv.y + (a.g - 0.5) * 0.3)) * uFade;
  float lit = 0.35 + 0.65 * smoothstep(0.9, -0.7, vBack);
  vec3 col = mix(uCold.rgb, uMid.rgb, band) * lit + uHot.rgb * pow(b.b, 3.0) * 0.9 * lit + uHot.rgb * pow(clamp(vEdge, 0.0, 1.0), 8.0) * 0.12;
  return vec4(col * on, on * uCold.a);
}
]] }

-- The monsters' outlines, stood up in the depth buffer.
SRC.stand = { vertex = CAMERA .. [[
uniform vec4 uSeat;   // x, y on the ground; painted foot x, y
uniform vec2 uField;
varying vec2 vUv;
vec4 position(mat4 tp, vec4 at) {
  vec4 c = tp * vec4(uSeat.z + at.x * 46.0, uSeat.w + at.y * 48.0 - 34.0, 0.0, 1.0);
  vUv = c.xy * 0.5 + 0.5;
  float dz = uSeat.y * uCos;
  return vec4(c.xy, clamp((dz - 4.0) / 1500.0, -0.99, 0.99), 1.0);
}
]], pixel = HEAD .. [[
varying vec2 vUv;
uniform Image uMons;
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  if (Texel(uMons, sc / love_ScreenSize.xy).a < 0.6) discard;
  return vec4(0.0);
}
]] }

SRC.warp = { vertex = CAMERA .. [[
uniform vec3 uAt;
uniform float uWide;
varying vec2 vUv;
vec4 position(mat4 tp, vec4 at) { vUv = at.xy; return filmed(tp, uAt + facing(at.xy * uWide)); }
]], pixel = HEAD .. [[
varying vec2 vUv;
uniform Image uNoise;
uniform vec4 uRun;   // ring's reach, width, push, heat
uniform float uNow;
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  float d = length(vUv); if (d > 1.0) discard;
  float k = (d - uRun.x) / uRun.y;
  vec2 o = vUv / max(d, 0.01) * k * exp(-k * k) * uRun.z * 1.8;
  vec2 h = Texel(uNoise, vUv * 0.5 + vec2(0.0, -uNow * 0.7)).rg - 0.5;
  o += h * uRun.w * (1.0 - d) * (1.0 - d) * 2.0;
  o *= 1.0 - smoothstep(0.8, 1.0, d);
  return vec4(o, 0.0, 1.0);
}
]] }

SRC.shrink = { pixel = HEAD .. [[
uniform vec2 uStep;
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  vec3 s = Texel(t, uv).rgb * 4.0;
  s += Texel(t, uv + uStep * vec2(-1.0, -1.0)).rgb + Texel(t, uv + uStep * vec2(1.0, -1.0)).rgb;
  s += Texel(t, uv + uStep * vec2(-1.0, 1.0)).rgb + Texel(t, uv + uStep).rgb;
  return vec4(min(s / 8.0, vec3(24.0)), 1.0);
}
]] }
SRC.grow = { pixel = HEAD .. [[
uniform vec2 uStep;
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  vec3 s = Texel(t, uv + vec2(-uStep.x * 2.0, 0.0)).rgb + Texel(t, uv + vec2(uStep.x * 2.0, 0.0)).rgb;
  s += Texel(t, uv + vec2(0.0, -uStep.y * 2.0)).rgb + Texel(t, uv + vec2(0.0, uStep.y * 2.0)).rgb;
  s += (Texel(t, uv + uStep * vec2(-1.0, 1.0)).rgb + Texel(t, uv + uStep).rgb
    + Texel(t, uv + uStep * vec2(-1.0, -1.0)).rgb + Texel(t, uv + uStep * vec2(1.0, -1.0)).rgb) * 2.0;
  return vec4(s / 12.0 * c.rgb, 1.0);
}
]] }

-- The painting, lit; then the scene and its glow over it.
SRC.finish = { pixel = HEAD .. LIGHTS .. [[
uniform Image uScene, uMons, uGlow, uWarp;
uniform vec4 uToArena;  // arena = pixel * xy + zw
uniform vec4 uCam;
uniform float uCos;
uniform vec4 uMood;     // how dark, glow, split of colour, how close
uniform vec4 uTint;     // the dark's colour; a the flash
uniform vec2 uFocus;
uniform vec4 uSeats[6]; // painted foot x, y; its y on the ground; 1 if there
uniform float uShadow;
// Brights keep their colour: the whole of it is brought down together, and only
// what is far over goes towards white.
vec3 shoulder(vec3 c) {
  float top = max(c.r, max(c.g, c.b));
  if (top <= 0.75) return c;
  float to = 0.75 + 0.25 * (1.0 - exp(-(top - 0.75) * 1.6));
  vec3 each = min(c, vec3(0.75)) + 0.25 * (1.0 - exp(-max(c - 0.75, 0.0) * 1.6));
  return mix(c * to / top, each, 0.55 + 0.45 * smoothstep(1.5, 6.0, top));
}
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  uv = uFocus + (uv - uFocus) * (1.0 - uMood.w);
  vec2 bend = Texel(uWarp, uv).rg;
  vec2 at = clamp(uv - bend, 0.001, 0.999);
  vec4 scene = Texel(uScene, at);
  if (uMood.z > 0.0) {
    vec2 s = (uv - uFocus) * uMood.z;
    scene.r = Texel(uScene, clamp(at + s, 0.001, 0.999)).r; scene.b = Texel(uScene, clamp(at - s, 0.001, 0.999)).b;
  }
  vec2 px = at * love_ScreenSize.xy * uToArena.xy + uToArena.zw;
  float mon = smoothstep(0.55, 0.8, Texel(uMons, at).a);
  float sy = px.y - uCam.y;
  float gy = -sy / max(uCam.w + sy * uCos / uCam.z, 0.05);
  vec3 p = vec3((px.x - uCam.x) * (1.0 + gy * uCos / uCam.z), gy, 0.0);
  vec3 n = vec3(0.0, 0.0, 1.0);
  vec2 e = vec2(1.5) / (love_ScreenSize.xy * uToArena.xy);
  vec3 lum = vec3(0.3, 0.6, 0.1);
  if (mon > 0.01) {
    vec4 s = uSeats[0]; float best = 1.0e6;
    for (int i = 0; i < 6; i++) {
      float d = uSeats[i].w > 0.5 ? abs(uSeats[i].x - px.x) + abs(uSeats[i].y - 28.0 - px.y) : 1.0e6;
      if (d < best) { best = d; s = uSeats[i]; }
    }
    float w = 1.0 + s.z * uCos / uCam.z;
    vec3 q = vec3((px.x - uCam.x) * w, s.z - 6.0, max(0.0, (s.y - px.y) / uCos));
    vec2 g = vec2(Texel(uMons, at + vec2(e.x * 2.0, 0.0)).a - Texel(uMons, at - vec2(e.x * 2.0, 0.0)).a,
      Texel(uMons, at + vec2(0.0, e.y * 2.0)).a - Texel(uMons, at - vec2(0.0, e.y * 2.0)).a);
    p = mix(p, q, mon);
    n = normalize(mix(n, normalize(vec3(-g.x * 1.6, -0.55, g.y * 1.6 + 0.15)), mon));
  } else {
    float a = dot(Texel(uScene, at + vec2(e.x, 0.0)).rgb - Texel(uScene, at - vec2(e.x, 0.0)).rgb, lum);
    float b = dot(Texel(uScene, at + vec2(0.0, e.y)).rgb - Texel(uScene, at - vec2(0.0, e.y)).rgb, lum);
    n = normalize(vec3(-a * 1.8, b * 1.8, 1.0));
  }
  vec3 light = vec3(0.0);
  for (int i = 0; i < 4; i++) {
    vec3 d = uLightAt[i].xyz - p; float r = length(d) + 0.01;
    float f = max(dot(n, d / r), 0.0) / (1.0 + r * r / (uLightAt[i].w * uLightAt[i].w));
    if (i == 0 && uShadow > 0.0 && mon < 0.5) {
      // Does a monster stand between this ground and the light?
      float dark = 0.0;
      for (int k = 0; k < 6; k++) if (uSeats[k].w > 0.5) {
        float j = (uSeats[k].z - p.y) / (abs(d.y) < 0.5 ? 0.5 : d.y);
        if (j > 0.02 && j < 0.96) {
          vec3 h = p + d * j; float w = 1.0 + (h.y * uCos - h.z * uCam.w) / uCam.z;
          vec2 s = vec2(uCam.x + h.x / w, uCam.y - (h.y * uCam.w + h.z * uCos) / w);
          if (abs(s.x - uSeats[k].x) < 46.0 && s.y < uSeats[k].y + 6.0) {
            vec2 q = (s - uToArena.zw) / uToArena.xy / love_ScreenSize.xy;
            dark = max(dark, smoothstep(0.4, 0.8, Texel(uMons, q).a));
          }
        }
      }
      f *= 1.0 - dark * uShadow;
    }
    light += uLightIs[i].rgb * f;
  }
  vec3 col = scene.rgb * (mix(vec3(1.0), uTint.rgb, uMood.x) + min(light, vec3(3.0)));
  col += light * light * 0.012 * (1.0 + mon * 5.0);
  vec4 fx = Texel(t, uv - bend * 0.35);
  col = col * (1.0 - clamp(fx.a, 0.0, 1.0)) + fx.rgb + Texel(uGlow, uv).rgb * uMood.y;
  col = mix(col, vec3(1.0), uTint.a);
  return vec4(shoulder(col), scene.a);
}
]] }

-- ------- the graphics card's things

local G                     -- the graphics module they were made with
local made, broken = nil, nil
local shaders, known = {}, {}
local mesh = {}
local tex = {}
local size = {}             -- canvases for the target's size

M.fault = nil               -- why the stage is off, for the log

local function compile(gfx)
  for name, src in pairs(SRC) do
    local sh
    if src.vertex then sh = gfx.newShader(src.pixel, src.vertex) else sh = gfx.newShader(src.pixel) end
    if type(sh) ~= "userdata" then error("no shaders here", 0) end
    shaders[name], known[name] = sh, {}
  end
end

-- A colour is four numbers to a shader; a caller may leave off the last.
local function full(c) return c[4] and c or { c[1], c[2], c[3], 0 } end

local function send(name, what, ...)
  local k = known[name]
  if k[what] == nil then k[what] = shaders[name]:hasUniform(what) and true or false end
  if k[what] then shaders[name]:send(what, ...) end
end

-- ------- models
--
-- Each is a list of triangles with a normal per corner: smooth where the
-- shape's own formula gives one, flat where it is cut.

local function flat(tris, a, b, c)
  local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
  local vx, vy, vz = c[1] - a[1], c[2] - a[2], c[3] - a[3]
  local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
  local l = sqrt(nx * nx + ny * ny + nz * nz)
  if l < 1e-9 then return end
  nx, ny, nz = nx / l, ny / l, nz / l
  for _, p in ipairs({ a, b, c }) do tris[#tris + 1] = { p[1], p[2], p[3], nx, ny, nz } end
end

-- A surface from f(u, v) -> x, y, z over a grid, with smooth normals.
local function surface(tris, nu, nv, f)
  local e = 0.002
  local pts = {}
  for i = 0, nu do
    pts[i] = {}
    for j = 0, nv do
      local u, v = i / nu, j / nv
      local x, y, z = f(u, v)
      local iu, iv = u > 0.5 and -e or e, v > 0.5 and -e or e
      local ax, ay, az = f(u + iu, v)
      local bx, by, bz = f(u, v + iv)
      if (ax - x) ^ 2 + (ay - y) ^ 2 + (az - z) ^ 2 < 1e-12 then ax, ay, az = f(u + iu, v + iv * 8) end
      if (bx - x) ^ 2 + (by - y) ^ 2 + (bz - z) ^ 2 < 1e-12 then bx, by, bz = f(u + iu * 8, v + iv) end
      local ux, uy, uz, vx, vy, vz = (ax - x) / iu, (ay - y) / iu, (az - z) / iu, (bx - x) / iv, (by - y) / iv, (bz - z) / iv
      local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
      local l = sqrt(nx * nx + ny * ny + nz * nz)
      if l < 1e-9 then nx, ny, nz, l = x, y, z, sqrt(x * x + y * y + z * z) + 1e-9 end
      pts[i][j] = { x, y, z, nx / l, ny / l, nz / l }
    end
  end
  for i = 0, nu - 1 do
    for j = 0, nv - 1 do
      local a, b, c, d = pts[i][j], pts[i + 1][j], pts[i + 1][j + 1], pts[i][j + 1]
      for _, p in ipairs({ a, b, c, a, c, d }) do tris[#tris + 1] = p end
    end
  end
  return tris
end

local function pow(v, k) return v < 0 and -((-v) ^ k) or v ^ k end

-- A rounded box: a ball pushed towards its corners.
local function block(tris, cx, cy, cz, sx, sy, sz, tilt)
  local ct, st = cos(tilt or 0), sin(tilt or 0)
  return surface(tris, 14, 9, function(u, v)
    local a, b = u * 2 * pi, (v - 0.5) * pi
    local x = pow(cos(b), 0.5) * pow(cos(a), 0.5) * sx
    local y = pow(cos(b), 0.5) * pow(sin(a), 0.5) * sy
    local z = pow(sin(b), 0.5) * sz
    return cx + x * ct - z * st, cy + y, cz + x * st + z * ct
  end)
end

-- A tapering horn along a curve.  f(v) -> centre x, y, z, thickness.
local function horn(tris, sides, steps, f)
  return surface(tris, sides, steps, function(u, v)
    local x, y, z, r = f(v)
    local e = v > 0.5 and -0.01 or 0.01
    local x2, _, z2 = f(v + e)
    local tx, tz = (x2 - x) / e, (z2 - z) / e
    local l = sqrt(tx * tx + tz * tz) + 1e-9
    local a = u * 2 * pi
    -- Across the curve in its own plane, and straight out of it.
    return x - tz / l * cos(a) * r, y + sin(a) * r, z + tx / l * cos(a) * r
  end)
end

local function lump(seed)
  -- A ball of triangles with its corners knocked about: a stone.
  local t = (1 + sqrt(5)) / 2
  local v = { { -1, t, 0 }, { 1, t, 0 }, { -1, -t, 0 }, { 1, -t, 0 }, { 0, -1, t }, { 0, 1, t },
    { 0, -1, -t }, { 0, 1, -t }, { t, 0, -1 }, { t, 0, 1 }, { -t, 0, -1 }, { -t, 0, 1 } }
  local f = { { 1, 12, 6 }, { 1, 6, 2 }, { 1, 2, 8 }, { 1, 8, 11 }, { 1, 11, 12 }, { 2, 6, 10 }, { 6, 12, 5 },
    { 12, 11, 3 }, { 11, 8, 7 }, { 8, 2, 9 }, { 4, 10, 5 }, { 4, 5, 3 }, { 4, 3, 7 }, { 4, 7, 9 }, { 4, 9, 10 },
    { 5, 10, 6 }, { 3, 5, 12 }, { 7, 3, 11 }, { 9, 7, 8 }, { 10, 9, 2 } }
  local cache = {}
  local function mid(a, b)
    local k = min(a, b) * 1000 + max(a, b)
    if not cache[k] then
      v[#v + 1] = { (v[a][1] + v[b][1]) / 2, (v[a][2] + v[b][2]) / 2, (v[a][3] + v[b][3]) / 2 }
      cache[k] = #v
    end
    return cache[k]
  end
  local g = {}
  for _, q in ipairs(f) do
    local a, b, c = mid(q[1], q[2]), mid(q[2], q[3]), mid(q[3], q[1])
    g[#g + 1] = { q[1], a, c }; g[#g + 1] = { q[2], b, a }; g[#g + 1] = { q[3], c, b }; g[#g + 1] = { a, b, c }
  end
  for i, p in ipairs(v) do
    local l = sqrt(p[1] ^ 2 + p[2] ^ 2 + p[3] ^ 2)
    local h = (sin(i * 12.9898 + seed * 78.233) * 43758.5453) % 1
    local k = (0.72 + h * 0.42) / l
    v[i] = { p[1] * k, p[2] * k * 0.92, p[3] * k * 0.86 }
  end
  local tris = {}
  for _, q in ipairs(g) do flat(tris, v[q[1]], v[q[2]], v[q[3]]) end
  return tris
end

local MODEL = {}
MODEL.ball = function()
  return surface({}, 28, 16, function(u, v)
    local a, b = u * 2 * pi, (v - 0.5) * pi
    return cos(a) * cos(b), sin(a) * cos(b), sin(b)
  end)
end
MODEL.rock = function() return lump(1) end
MODEL.rock2 = function() return lump(5) end
-- A cut crystal standing on its foot.
MODEL.crystal = function()
  local tris, n = {}, 6
  local function at(i, r, z) local a = i / n * 2 * pi; return { cos(a) * r, sin(a) * r, z } end
  for i = 0, n - 1 do
    local r = 0.26 + (i % 2) * 0.05
    local s = 0.26 + ((i + 1) % 2) * 0.05
    flat(tris, at(i, r * 0.7, 0), at(i + 1, s * 0.7, 0), at(i + 1, s, 0.62)); flat(tris, at(i, r * 0.7, 0), at(i + 1, s, 0.62), at(i, r, 0.62))
    flat(tris, at(i, r, 0.62), at(i + 1, s, 0.62), { 0.04, 0.02, 1 })
    flat(tris, at(i + 1, s * 0.7, 0), at(i, r * 0.7, 0), { 0, 0, -0.12 })
  end
  return tris
end
-- A long splinter lying along x, point first.
MODEL.splinter = function()
  local tris, n = {}, 5
  local function at(i, r, x) local a = i / n * 2 * pi; return { x, cos(a) * r, sin(a) * r } end
  for i = 0, n - 1 do
    flat(tris, at(i, 0.13, -0.35), at(i + 1, 0.13, -0.35), { 1, 0, 0 })
    flat(tris, at(i + 1, 0.13, -0.35), at(i, 0.13, -0.35), { -1, 0, 0 })
  end
  return tris
end
-- A closed hand, knuckles towards +x.
MODEL.fist = function()
  local t = {}
  block(t, -0.12, 0, 0.02, 0.50, 0.50, 0.42)
  for i = 0, 3 do
    local y = -0.375 + i * 0.25
    local r = 0.03 * (i == 1 and 1 or (i == 2 and 0.7 or 0))
    block(t, 0.36 + r, y, 0.17, 0.26, 0.135, 0.20)
    block(t, 0.40 + r, y, -0.15, 0.20, 0.13, 0.19)
  end
  block(t, 0.22, -0.56, -0.02, 0.32, 0.13, 0.15, -0.35)
  block(t, -0.72, 0, 0.0, 0.30, 0.34, 0.31)
  return t
end
-- One claw: a hooked horn, point down.
MODEL.claw = function()
  return horn({}, 10, 16, function(v)
    local a = v * 1.5
    return sin(a) * 0.9 - 0.45, 0, 0.75 - (1 - cos(a)) * 0.35 - v * 0.95, 0.17 * (1 - v) ^ 0.75 + 0.002
  end)
end
-- A row of fangs in a gum, points down (turn it over for the lower jaw).
MODEL.jaw = function()
  local t = {}
  for i = -4, 4 do
    local a = i / 4 * 1.25
    local x, y = sin(a) * 0.95, -cos(a) * 0.72 + 0.2
    local tall = math.abs(i) == 3 and 1.0 or (0.55 + (i % 2) * 0.08)
    surface(t, 9, 7, function(u, v)
      local b, r = u * 2 * pi, 0.155 * (1 - v) ^ 0.8 + 0.002
      return x + cos(b) * r * 1.05, y + sin(b) * r + v * v * 0.16, 0.05 - v * tall
    end)
  end
  return t
end
MODEL.gum = function()
  return surface({}, 26, 10, function(u, v)
    local a, b = (u - 0.5) * 2.9, v * 2 * pi
    local r = 0.20
    return sin(a) * (0.98 + cos(b) * r), -cos(a) * (0.75 + cos(b) * r) + 0.2, 0.12 + sin(b) * r
  end)
end
-- A drill: a cone with a thread cut in it, point towards +x.
MODEL.drill = function()
  return surface({}, 40, 44, function(u, v)
    local a = u * 2 * pi
    local r = (1 - v) ^ 0.85 * 0.5 * (1 + 0.20 * sin(a + v * 24)) + 0.002
    return -0.75 + v * 1.9, cos(a) * r, sin(a) * r
  end)
end
-- One wing opening towards +x: three rows of feathers.
MODEL.wing = function()
  local t = {}
  for row = 0, 2 do
    local n = 9 - row * 2
    for i = 0, n - 1 do
      local k = i / (n - 1)
      local a = 1.45 - k * 1.9 + row * 0.10
      local long = (1.25 - k * 0.55) * (1 - row * 0.27)
      local x0, z0 = k * 0.12 + 0.05, 0.12 - k * 0.20
      surface(t, 3, 8, function(u, v)
        local s = (u - 0.5) * 2
        local w = 0.105 * (1 - v ^ 3) * (0.55 + v * 0.9)
        local d = v * long
        return x0 + cos(a) * d - sin(a) * s * w, 0.05 * row - 0.12 * v * v + (s * s) * -0.03 + i * 0.006,
          z0 + sin(a) * d + cos(a) * s * w - v * v * 0.10
      end)
    end
  end
  return t
end
-- A heavy weight: a cut block, wide at the foot.
MODEL.slab = function()
  local t, n = {}, 8
  local ring = { { 0.55, -0.5 }, { 0.95, -0.35 }, { 1.0, 0.05 }, { 0.8, 0.42 }, { 0.45, 0.55 } }
  local function at(i, q) local a = (i + 0.5) / n * 2 * pi; return { cos(a) * q[1], sin(a) * q[1], q[2] } end
  for i = 0, n - 1 do
    for j = 1, #ring - 1 do
      flat(t, at(i, ring[j]), at(i + 1, ring[j]), at(i + 1, ring[j + 1])); flat(t, at(i, ring[j]), at(i + 1, ring[j + 1]), at(i, ring[j + 1]))
    end
    flat(t, at(i + 1, ring[1]), at(i, ring[1]), { 0, 0, -0.5 }); flat(t, at(i, ring[5]), at(i + 1, ring[5]), { 0, 0, 0.55 })
  end
  return t
end
MODEL.ring = function()
  return surface({}, 56, 8, function(u, v)
    local a, b = u * 2 * pi, v * 2 * pi
    return cos(a) * (1 + cos(b) * 0.045), sin(a) * (1 + cos(b) * 0.045), sin(b) * 0.045
  end)
end
-- An eye: the ball, its iris raised, looking along -y.
MODEL.eye = function()
  return surface({}, 32, 20, function(u, v)
    local a, b = u * 2 * pi, v * pi
    return sin(b) * cos(a), -cos(b), sin(b) * sin(a) * 0.62
  end)
end
-- A six-sided plate, for a wall of them.
MODEL.plate = function()
  local t = {}
  local function at(i, r, y) local a = i / 6 * 2 * pi; return { cos(a) * r, y, sin(a) * r } end
  for i = 0, 5 do
    flat(t, at(i, 0.95, 0), at(i + 1, 0.95, 0), at(i + 1, 0.74, -0.10)); flat(t, at(i, 0.95, 0), at(i + 1, 0.74, -0.10), at(i, 0.74, -0.10))
    flat(t, at(i, 0.74, -0.10), at(i + 1, 0.74, -0.10), { 0, -0.10, 0 })
  end
  return t
end

local MODEL_FORMAT = { { "VertexPosition", "float", 3 }, { "aNor", "float", 3 } }
local BURST_FORMAT = { { "VertexPosition", "float", 3 }, { "aNor", "float", 3 }, { "aSeed", "float", 4 } }
M.BURST = 40

local function scatter4(i, salt)
  local out = {}
  for k = 1, 4 do out[k] = (sin(i * 127.1 + k * 311.7 + salt * 74.7) * 43758.5453) % 1 end
  return out
end

local function model(name)
  if mesh[name] == nil then mesh[name] = G.newMesh(MODEL_FORMAT, MODEL[name](), "triangles", "static") end
  return mesh[name]
end

local function burstOf(name)
  local key = name .. "*"
  if mesh[key] == nil then
    local one, all = MODEL[name](), {}
    for i = 1, M.BURST do
      local s = scatter4(i, 3)
      for _, p in ipairs(one) do all[#all + 1] = { p[1], p[2], p[3], p[4], p[5], p[6], s[1], s[2], s[3], s[4] } end
    end
    mesh[key] = G.newMesh(BURST_FORMAT, all, "triangles", "static")
    mesh[key .. "n"] = #one
  end
  return mesh[key], mesh[key .. "n"]
end

M.DOTS = 1200
local RIBBON = 260

local function build(gfx)
  G = gfx
  compile(gfx)
  local dots = {}
  for i = 1, M.DOTS do
    local a, b = scatter4(i, 1), scatter4(i, 2)
    for _, q in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, -1 }, { 1, 1 }, { -1, 1 } }) do
      dots[#dots + 1] = { q[1], q[2], a[1], a[2], a[3], a[4], b[1], b[2], b[3], b[4] }
    end
  end
  mesh.dots = gfx.newMesh({ { "VertexPosition", "float", 2 }, { "aSeed", "float", 4 }, { "aMore", "float", 4 } },
    dots, "triangles", "static")
  mesh.quad = gfx.newMesh({ { "VertexPosition", "float", 2 } }, { { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }, "fan", "static")
  mesh.ribbon = gfx.newMesh({ { "VertexPosition", "float", 3 }, { "VertexTexCoord", "float", 2 } }, RIBBON * 2, "strip", "stream")
  local function grid(nx, ny)
    local v = {}
    for i = 0, nx - 1 do
      for j = 0, ny - 1 do
        for _, q in ipairs({ { 0, 0 }, { 1, 0 }, { 1, 1 }, { 0, 0 }, { 1, 1 }, { 0, 1 } }) do
          v[#v + 1] = { (i + q[1]) / nx, (j + q[2]) / ny }
        end
      end
    end
    return gfx.newMesh({ { "VertexPosition", "float", 2 } }, v, "triangles", "static")
  end
  mesh.sheet = grid(56, 28)
  mesh.tube = grid(40, 22)
  local function bake(name, wide, format)
    local c = gfx.newCanvas(wide, wide, { format = format, dpiscale = 1 })
    gfx.setCanvas(c); gfx.clear(0, 0, 0, 0); gfx.setBlendMode("replace", "premultiplied"); gfx.setShader(shaders[name])
    gfx.draw(mesh.page, 0, 0, 0, wide, wide)
    c:setFilter("linear", "linear")
    tex[name] = c
    return c
  end
  mesh.page = gfx.newMesh({ { 0, 0, 0, 0 }, { 1, 0, 1, 0 }, { 1, 1, 1, 1 }, { 0, 1, 0, 1 } }, "fan", "static")
  bake("noise", 256, "rgba8"):setWrap("repeat", "repeat")
  bake("puff", 1024, "rgba8")
end

-- Can this machine draw on canvases of these `formats` (the stage's own, unless
-- told others)?
local function supported(gfx, formats)
  if not (gfx and gfx.newShader and gfx.newCanvas and gfx.newMesh and gfx.getCanvasFormats and gfx.getSupported) then
    return false, "no graphics"
  end
  local ok, f = pcall(gfx.getCanvasFormats)
  for _, name in ipairs(formats or { "rgba16f", "rg16f" }) do
    if not (ok and type(f) == "table" and f[name]) then return false, "no half-float canvases" end
  end
  return true
end
M.supported = supported

-- True once the stage can be used; builds it on the first call, which a battle
-- makes before its first effect so that nothing hitches in one.
function M.ready(gfx)
  if made and G == gfx then return true end
  if broken then return false end
  local ok, why = supported(gfx)
  if ok then
    ok, why = pcall(gfx.push, "all")
    if ok then
      ok, why = pcall(function() gfx.reset(); build(gfx) end)
      gfx.pop()
    end
  end
  if not ok then broken, M.fault = true, tostring(why); return false end
  made = true
  return true
end

function M.off(why) broken, made, M.fault = true, nil, tostring(why) end

-- ------- how much this machine can take
--
-- 3 everything, 2 a smaller scene, 1 smaller still with fewer particles.  Slow
-- frames while an effect plays step it down, and off in the end (the flat drawings
-- take over); it does not step back up.
M.level = 3
local slow = 0
function M.feel(dt)
  if type(dt) ~= "number" then return end
  slow = dt > 1 / 24 and slow + (dt > 0.15 and 4 or 1) or max(0, slow - 0.5)
  if slow <= 14 then return end
  if M.level > 0 then M.level, slow = M.level - 1, 0; M.drop() else M.off("too slow here") end
end
local SHARE = { [0] = 0.4, 0.5, 0.7, 1 }
local CROWD = { [0] = 0.35, 0.5, 0.75, 1 }

-- ------- a frame

local F                     -- the open frame

function M.drop()
  for _, c in pairs(size) do if type(c) == "userdata" then pcall(c.release, c) end end
  size = {}
end

local function canvases(w, h)
  if size.w == w and size.h == h then return end
  M.drop()
  size.w, size.h = w, h
  local function page(cw, ch, format, extra)
    local s = { format = format, dpiscale = 1 }
    for k, v in pairs(extra or {}) do s[k] = v end
    local c = G.newCanvas(max(1, floor(cw)), max(1, floor(ch)), s)
    c:setFilter("linear", "linear"); c:setWrap("clamp", "clamp")
    return c
  end
  local k = SHARE[M.level] * min(1, 1280 / w)
  size.scene, size.mons = page(w, h, "rgba8"), page(w * k, h * k, "rgba8")
  size.fw, size.fh = floor(w * k), floor(h * k)
  size.fx = page(size.fw, size.fh, "rgba16f", M.level >= 3 and { msaa = 4 } or nil)
  size.warp = page(size.fw / 4, size.fh / 4, "rg16f")
  size.down = {}
  local bw, bh = size.fw, size.fh
  for i = 1, 5 do
    bw, bh = max(2, floor(bw / 2)), max(2, floor(bh / 2))
    size["glow" .. i] = page(bw, bh, "rgba16f")
  end
end

local function begin(shakeX, shakeY)
  local target = G.getCanvas()
  local w, h
  if type(target) == "userdata" then w, h = target:getPixelDimensions() else target = nil; w, h = G.getPixelDimensions() end
  F = { now = 0, target = target, w = w, h = h, items = {}, warps = {}, lights = {}, seats = {},
        dark = 0, tint = { 0.2, 0.2, 0.3 }, flash = 0, glow = 1, split = 0, near = 0, fx = M.CX, fy = M.CY }
  local x0, y0 = G.transformPoint(0, 0)
  local x1, y1 = G.transformPoint(1, 1)
  local d = target and 1 or (G.getDPIScale and G.getDPIScale() or 1)
  F.sx, F.sy, F.ox, F.oy = (x1 - x0) * d, (y1 - y0) * d, x0 * d, y0 * d
  if not (F.sx > 0 and F.sy > 0) then return false end
  -- Where the arena sits with no shake: what is shown is cut to that, while the
  -- field moves behind it.
  F.left, F.top = F.ox - (shakeX or 0) * F.sx, F.oy - (shakeY or 0) * F.sy
  canvases(w, h)
  G.setScissor(); G.setCanvas(size.scene); G.clear(0, 0, 0, 0)
  G.origin(); G.translate(F.ox, F.oy); G.scale(F.sx, F.sy)
  return true
end

-- Take the field's drawing for a texture the size of what it was going to.
-- The transform stays as the caller set it; (shakeX, shakeY) is how much of it
-- is the field shaking.  False, and the graphics as they were, if it cannot.
function M.open(gfx, shakeX, shakeY)
  G.push("all")
  local ok, open = pcall(begin, shakeX, shakeY)
  if ok and open then return true end
  G.pop()
  F = nil
  if not ok then M.off(open) end
  return false
end

local function lens(kx, ky)
  G.origin(); G.scale(kx, ky); G.translate(F.ox, F.oy); G.scale(F.sx, F.sy)
end

-- The monsters again, alone, for their outline: `paint` draws them.
-- `seats` are { painted x, painted foot y }.
function M.mons(seats, paint)
  F.seats = seats
  G.push("all")
  G.setCanvas(size.mons); G.clear(0, 0, 0, 0)
  lens(size.fw / F.w, size.fh / F.h)
  pcall(paint)
  G.pop()
end

-- ------- what a scene is made of
--
-- Everything queues; `close` draws it in order: solid models first, then what
-- is light, smoke or spray, in the order it was asked for.

local function rgb(c, k, a) return { c[1] * k, c[2] * k, c[3] * k, a or 0 } end
M.rgb = rgb
M.EYE = { 0, -M.COS, M.SIN }

function M.light(x, y, z, c, power, reach)
  if power <= 0.01 then return end
  F.lights[#F.lights + 1] = { x, y, z, reach or 90, c[1] * power, c[2] * power, c[3] * power, power * (reach or 90) }
end
function M.mood(dark, tint) if dark > F.dark then F.dark, F.tint = dark, tint or F.tint end end
function M.time(now) F.now = now end
function M.flash(k) F.flash = max(F.flash, k) end
function M.push(k, x, y) if k > F.near then F.near = k; F.fx, F.fy = M.project(x, y, 30) end end
function M.split(k) F.split = max(F.split, k) end
function M.warp(x, y, z, wide, reach, width, push, heat)
  F.warps[#F.warps + 1] = { x, y, z, wide, reach, width, push, heat or 0 }
end

-- pass 1 is solid, 2 lies on the ground, 3 is everything in the air.
local function queue(pass, fn) F.items[#F.items + 1] = { pass = pass, draw = fn } end

-- How much is queued, and dropping what came after: for a scene that failed
-- half way.
function M.mark() return #F.items, #F.warps end
function M.rewind(items, warps)
  while #F.items > items do table.remove(F.items) end
  while #F.warps > warps do table.remove(F.warps) end
end

local KIND = { glow = 0, streak = 1, puff = 2, drop = 3, leaf = 4, sliver = 5, heart = 6, glint = 7, plus = 8, arrow = 9, note = 10 }

-- p: n, kind, now, seed, born {first, last, life, spread}, from, to, room,
-- dir, fly {speed, spread, cone, drag}, force {gravity, swirl, draw, rough},
-- aim, size {from, to, spread, stretch}, hot, mid, cold, erode, sun
function M.dots(p)
  local n = floor(p.n * CROWD[M.level] + 0.5)
  if n < 1 or p.now <= p.born[1] or p.now >= p.born[2] + p.born[3] then return end
  queue(3, function()
    local s = "dots"
    G.setShader(shaders[s])
    send(s, "uNow", p.now); send(s, "uSeed", (p.seed or 0) % 97 + 0.123)
    send(s, "uBorn", p.born); send(s, "uFrom", p.from); send(s, "uTo", p.to or p.from)
    send(s, "uRoom", p.room or { 0, 0, 0 }); send(s, "uDir", p.dir or { 0, 0, 1 })
    send(s, "uAim", p.aim or p.from); send(s, "uPull", p.axis or p.aim or p.from)
    send(s, "uFly", p.fly or { 0, 0, 1, 0 }); send(s, "uForce", p.force or { 0, 0, 0, 0 })
    send(s, "uSize", p.size); send(s, "uKind", KIND[p.kind or "glow"])
    send(s, "uHot", full(p.hot)); send(s, "uMid", full(p.mid or p.hot)); send(s, "uCold", full(p.cold or p.mid or p.hot))
    send(s, "uSun", p.sun or { -0.36, 0.62, 0.70 }); send(s, "uGlowUp", p.up or { 0, 0, 0, p.erode or 0.5 })
    send(s, "uPuff", tex.puff)
    mesh.dots:setDrawRange(1, min(n, M.DOTS) * 6)
    G.draw(mesh.dots)
  end)
end

-- Turn (x forward, y side, z up) by yaw about z, then pitch, then roll about
-- its own length; as three axes scaled by k.
local function axes(yaw, pitch, roll, kx, ky, kz)
  local cy, sy, cp, sp, cr, sr = cos(yaw), sin(yaw), cos(pitch), sin(pitch), cos(roll), sin(roll)
  local fx, fy, fz = cy * cp, sy * cp, sp
  local lx, ly, lz = -sy, cy, 0
  local ux, uy, uz = -cy * sp, -sy * sp, cp
  return { fx * kx, fy * kx, fz * kx },
    { (lx * cr + ux * sr) * ky, (ly * cr + uy * sr) * ky, (lz * cr + uz * sr) * ky },
    { (ux * cr - lx * sr) * kz, (uy * cr - ly * sr) * kz, (uz * cr - lz * sr) * kz }
end

local function look(s, p)
  send(s, "uLook", { p.solid or 1, p.shine or 0.5, p.grain or 0.4, p.gone or 0 })
  send(s, "uBase", { p.base[1], p.base[2], p.base[3], p.solid == 0 and 0 or 1 })
  send(s, "uRim", p.rim or { 0, 0, 0, 3 }); send(s, "uCore", p.core or { 0, 0, 0, 0 })
  send(s, "uNow", p.now or 0); send(s, "uNoise", tex.noise)
end

-- p: name, at, yaw, pitch, roll, size or {x, y, z}; solid 0..1, base, shine,
-- grain, gone, rim {r, g, b, power}, core {r, g, b, cracks}
function M.model(p)
  if (p.gone or 0) >= 0.98 then return end
  local k = p.size
  local x, y, z
  if type(k) == "table" then x, y, z = axes(p.yaw or 0, p.pitch or 0, p.roll or 0, k[1], k[2], k[3])
  else
    if k <= 0.01 then return end
    x, y, z = axes(p.yaw or 0, p.pitch or 0, p.roll or 0, k, k, k)
  end
  queue((p.solid or 1) > 0.5 and 1 or 3, function()
    G.setShader(shaders.model)
    send("model", "uAt", p.at); send("model", "uX", x); send("model", "uY", y); send("model", "uZ", z)
    look("model", p)
    G.draw(model(p.name))
  end)
end

-- p: a model's look, and n, now, at, room, dir, fly {speed, spread, cone,
-- gravity}, born {first, last, life, size}, float
function M.debris(p)
  local n = floor(p.n * CROWD[M.level] + 0.5)
  if n < 1 or p.now <= p.born[1] or p.now >= p.born[2] + p.born[3] then return end
  queue((p.solid or 1) > 0.5 and 1 or 3, function()
    local s = "debris"
    G.setShader(shaders[s])
    send(s, "uClock", p.now); send(s, "uSeed", (p.seed or 0) % 97 + 0.31); send(s, "uAt", p.at)
    send(s, "uRoom", p.room or { 4, 4, 4 }); send(s, "uDir", p.dir or { 0, 0, 1 })
    send(s, "uFly", p.fly); send(s, "uBorn", p.born); send(s, "uFloat", p.float and 1 or 0)
    look(s, p)
    local m, each = burstOf(p.name)
    m:setDrawRange(1, min(n, M.BURST) * each)
    G.draw(m)
  end)
end

local RIB = { beam = 0, blade = 1, bolt = 2, band = 3 }
-- p: kind, points {{x, y, z, half width}...}, hot, mid, cold, head, tail,
-- grain, speed, now.  A point's `ox, oy, oz` widens it that way instead of
-- square to the view.
function M.ribbon(p)
  local pts = p.points
  if #pts < 2 then return end
  local v, n = {}, min(#pts, RIBBON)
  for i = 1, n do
    local q, a, b = pts[i], pts[max(1, i - 1)], pts[min(n, i + 1)]
    local ox, oy, oz
    if q.ox then ox, oy, oz = q.ox, q.oy, q.oz
    else
      local tx = b[1] - a[1]
      local ty = (b[2] - a[2]) * M.SIN + (b[3] - a[3]) * M.COS
      local l = sqrt(tx * tx + ty * ty) + 1e-6
      local nx, ny = -ty / l, tx / l
      ox, oy, oz = nx, ny * M.SIN, ny * M.COS
    end
    local u, w = q.u or (i - 1) / (n - 1), q[4]
    v[#v + 1] = { q[1] + ox * w, q[2] + oy * w, q[3] + oz * w, u, 1 }
    v[#v + 1] = { q[1] - ox * w, q[2] - oy * w, q[3] - oz * w, u, -1 }
  end
  queue(3, function()
    local s = "ribbon"
    G.setShader(shaders[s])
    mesh.ribbon:setVertices(v); mesh.ribbon:setDrawRange(1, #v)
    send(s, "uNoise", tex.noise); send(s, "uNow", p.now or 0); send(s, "uKind", RIB[p.kind])
    send(s, "uHot", full(p.hot)); send(s, "uMid", full(p.mid)); send(s, "uCold", full(p.cold or p.mid))
    send(s, "uRun", { p.head or 1.06, p.tail or -0.11, p.grain or 1, p.speed or 1 })
    G.draw(mesh.ribbon)
    -- The next ribbon of this frame must not overwrite one not yet drawn.
    if G.flushBatch then G.flushBatch() end
  end)
end

local DECAL = { ring = 0, cracks = 1, pool = 2, sigil = 3, ripple = 4 }
-- p: kind, x, y, z, wide, tall, turn, reach, width, k, count, hot, mid, cold
function M.decal(p)
  if (p.k or 1) <= 0.004 then return end
  queue(2, function()
    local s = "decal"
    G.setShader(shaders[s])
    local a = p.turn or 0
    send(s, "uAt", { p.x, p.y, p.z or 0 }); send(s, "uBox", { p.wide, p.tall or p.wide, cos(a), sin(a) })
    send(s, "uNoise", tex.noise); send(s, "uNow", p.now or 0); send(s, "uKind", DECAL[p.kind])
    send(s, "uSeed", ((p.seed or 0) * 0.137) % 1)
    send(s, "uHot", full(p.hot)); send(s, "uMid", full(p.mid)); send(s, "uCold", full(p.cold or p.mid))
    send(s, "uRun", { p.reach or 1, p.width or 0.05, p.k or 1, p.count or 6 })
    G.draw(mesh.quad)
  end)
end

function M.wave(p)
  if p.fade <= 0.01 then return end
  queue(3, function()
    local s = "wave"
    G.setShader(shaders[s]); G.setDepthMode("lequal", true)
    send(s, "uAt", p.at); send(s, "uBox", { p.dx, p.dy, p.tall, p.wide }); send(s, "uNow", p.now)
    send(s, "uCurl", p.curl); send(s, "uSeed", p.seed or 0); send(s, "uNoise", tex.noise); send(s, "uFade", p.fade)
    send(s, "uHot", full(p.hot)); send(s, "uMid", full(p.mid)); send(s, "uCold", full(p.cold))
    G.draw(mesh.sheet)
  end)
end

function M.funnel(p)
  if p.fade <= 0.01 then return end
  queue(3, function()
    local s = "funnel"
    G.setShader(shaders[s])
    send(s, "uAt", p.at); send(s, "uBox", { p.foot, p.top, p.tall, p.lean or 0 }); send(s, "uNow", p.now)
    send(s, "uTwist", p.twist or 1.5); send(s, "uNoise", tex.noise); send(s, "uFade", p.fade)
    send(s, "uHot", full(p.hot)); send(s, "uMid", full(p.mid)); send(s, "uCold", full(p.cold))
    G.draw(mesh.tube)
  end)
end

-- ------- the frame's end

local function lit()
  table.sort(F.lights, function(a, b) return a[8] > b[8] end)
  local at, is = {}, {}
  for i = 1, 4 do
    local l = F.lights[i]
    at[i] = l and { l[1], l[2], l[3], l[4] } or { 0, 0, 0, 1 }
    is[i] = l and { l[5], l[6], l[7], 1 } or { 0, 0, 0, 0 }
  end
  return at, is
end

local function shut()
  local at, is = lit()
  local cam = { M.CX, M.CY, M.DIST, M.SIN }
  for name in pairs(shaders) do
    send(name, "uCam", cam); send(name, "uCos", M.COS); send(name, "uEye", M.EYE)
    send(name, "uLightAt", unpack(at)); send(name, "uLightIs", unpack(is))
  end
  G.setColor(1, 1, 1, 1); G.setScissor(); G.setStencilTest()
  if G.setMeshCullMode then G.setMeshCullMode("none") end
  G.setWireframe(false)

  -- The scene.
  G.setCanvas({ size.fx, depth = true }); G.clear(0, 0, 0, 0, true, 1)
  lens(size.fw / F.w, size.fh / F.h)
  G.setBlendMode("alpha", "premultiplied")
  G.setDepthMode("lequal", true)
  G.setShader(shaders.stand); send("stand", "uMons", size.mons)
  for _, s in ipairs(F.seats) do
    local gx, gy = M.ground(s[1], s[2])
    send("stand", "uSeat", { gx, gy, s[1], s[2] })
    G.draw(mesh.quad)
  end
  for pass = 1, 3 do
    for _, item in ipairs(F.items) do
      if item.pass == pass then
        G.setDepthMode("lequal", pass == 1)
        -- One part that will not draw costs that part.
        local ok, why = pcall(item.draw)
        if not ok then M.fault = tostring(why) end
      end
    end
  end
  G.setDepthMode()

  -- Bent light.
  G.setCanvas(size.warp); G.clear(0, 0, 0, 0)
  if #F.warps > 0 and M.level > 0 then
    lens(size.warp:getWidth() / F.w, size.warp:getHeight() / F.h)
    G.setBlendMode("add", "premultiplied"); G.setShader(shaders.warp); send("warp", "uNoise", tex.noise)
    for _, p in ipairs(F.warps) do
      send("warp", "uAt", { p[1], p[2], p[3] }); send("warp", "uWide", p[4])
      send("warp", "uRun", { p[5], p[6], p[7], p[8] }); send("warp", "uNow", F.now)
      G.draw(mesh.quad)
    end
  end

  -- Glow: down to a thumbnail and back up.
  G.origin(); G.setBlendMode("replace", "premultiplied")
  local from = size.fx
  G.setShader(shaders.shrink)
  for i = 1, 5 do
    local to = size["glow" .. i]
    G.setCanvas(to); send("shrink", "uStep", { 0.5 / to:getWidth(), 0.5 / to:getHeight() })
    G.draw(from, 0, 0, 0, to:getWidth() / from:getWidth(), to:getHeight() / from:getHeight())
    from = to
  end
  G.setShader(shaders.grow); G.setBlendMode("add", "premultiplied")
  for i = 4, 1, -1 do
    local to = size["glow" .. i]
    G.setCanvas(to); send("grow", "uStep", { 0.5 / from:getWidth(), 0.5 / from:getHeight() })
    G.setColor(0.72, 0.72, 0.72, 1)
    G.draw(from, 0, 0, 0, to:getWidth() / from:getWidth(), to:getHeight() / from:getHeight())
    from = to
  end
end

local function show()
  local s = "finish"
  G.setShader(shaders[s]); G.setBlendMode("alpha", "premultiplied"); G.setColor(1, 1, 1, 1)
  send(s, "uScene", size.scene); send(s, "uMons", size.mons); send(s, "uGlow", size.glow1); send(s, "uWarp", size.warp)
  send(s, "uToArena", { 1 / F.sx, 1 / F.sy, -F.ox / F.sx, -F.oy / F.sy })
  send(s, "uMood", { F.dark, 0.16 * F.glow, F.split, F.near })
  send(s, "uTint", { F.tint[1], F.tint[2], F.tint[3], F.flash })
  send(s, "uFocus", { (F.fx * F.sx + F.ox) / F.w, (F.fy * F.sy + F.oy) / F.h })
  local seats = {}
  for i = 1, 6 do
    local q = F.seats[i]
    if q then local _, gy = M.ground(q[1], q[2]); seats[i] = { q[1], q[2], gy, 1 } else seats[i] = { 0, 0, 0, 0 } end
  end
  send(s, "uSeats", unpack(seats)); send(s, "uShadow", M.level >= 2 and 0.8 or 0)
  G.origin()
  local d = F.target and 1 or (G.getDPIScale and G.getDPIScale() or 1)
  G.setScissor(max(0, F.left / d), max(0, F.top / d), M.WIDE * F.sx / d, M.TALL * F.sy / d)
  G.draw(size.fx, 0, 0, 0, F.w / size.fw / d, F.h / size.fh / d)
end

-- Put the frame where the field was going.  Whatever fails, the field itself
-- is drawn; false says the scene was not.
function M.close()
  if not F then return false end
  local ok, why = pcall(shut)
  G.reset()
  G.setCanvas(F.target)
  if ok then ok, why = pcall(show) end
  if not ok then
    G.reset(); G.setCanvas(F.target); G.setBlendMode("alpha", "premultiplied")
    local d = F.target and 1 or (G.getDPIScale and G.getDPIScale() or 1)
    G.draw(size.scene, 0, 0, 0, 1 / d, 1 / d)
    M.off(why)
  end
  G.pop()
  F = nil
  return ok
end

return M
