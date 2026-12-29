-- The marks moves leave on a 3D place, drawn.  src/TerrainScar.lua says what
-- they are; src/TerrainStage.lua's ground shows them.
--
-- The ground round the two sides has a map of its own, three pictures seen from
-- straight above: how charred, frozen and wet it is; how high it stands, how
-- much of the grass is gone and how hot it is; and what color it is stained.
-- A mark is painted into those, over what was there, so water puts out a fire
-- and a fire melts ice because one is painted over the other.  The place's
-- every-frame pass then reads the map where each pixel's ground is (`LAND`) and
-- shades it: a crater has a lit side, a puddle holds the sky, embers glow.
--
-- What stands up is drawn after: stones thrown out, ice, shoots and flowers,
-- flames, smoke.  All of it is made of numbers here.

local need = ...
local Stage = need("MoveStage")
local Scar = need("TerrainScar")

local M = {}

local sin, cos, pi, max, min, floor, sqrt = math.sin, math.cos, math.pi, math.max, math.min, math.floor, math.sqrt
local unpack = unpack or table.unpack

-- The piece of the world the map covers.
local X0, Y0, WIDE, DEEP = -330, -125, 660, 360
M.BOX = { X0, Y0, WIDE, DEEP }
M.MOST = 40                 -- marks kept; the oldest give way
local FLYING = 0.55         -- how long a stone is in the air

local function clamp(v, a, b) return v < a and a or (v > b and b or v) end
local function chance(seed, i) return (sin(seed * 12.9898 + i * 78.233) * 43758.5453) % 1 end

-- ------- shaders

local PRECISE = [[
#ifdef GL_ES
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#endif
#endif
]]

-- For the ground's own shaders: they have uCam, uCos, uNoise and uNow.
M.LAND = [[
uniform Image uMarkA, uMarkB, uMarkC, uBare;
uniform vec4 uMarkBox;   // corner, size
uniform float uMarked;   // 0: nothing has happened here yet
uniform vec3 uSoilIs, uSootIs, uIceIs, uAirIs;   // as they look in this light
uniform vec3 uLight;     // where the light comes from on the ground, how strong
// The spot on the ground under a pixel whose picture stands z above it.
vec2 root(vec2 px, float z) {
  float sy = uCam.y - px.y;
  float y = (sy * (1.0 - z * uCam.w / uCam.z) - z * uCos) / max(uCam.w - sy * uCos / uCam.z, 0.08);
  return vec2((px.x - uCam.x) * (1.0 + (y * uCos - z * uCam.w) / uCam.z), y);
}
vec4 marksAt(vec2 g) { return Texel(uMarkB, (g - uMarkBox.xy) / uMarkBox.zw); }
float iceAt(vec2 g) { return Texel(uMarkA, (g - uMarkBox.xy) / uMarkBox.zw).g; }
// How much of this spot the map speaks for: not its edges, nor what stands tall.
float marked(vec2 g, float z) {
  vec2 u = (g - uMarkBox.xy) / uMarkBox.zw; vec2 e = min(u, 1.0 - u);
  return uMarked * smoothstep(0.0, 0.03, min(e.x, e.y)) * (1.0 - smoothstep(13.0, 24.0, z));
}
vec3 land(vec3 col, vec2 g, vec2 uv, float here, float wet, float now) {
  vec2 u = (g - uMarkBox.xy) / uMarkBox.zw;
  vec4 a = Texel(uMarkA, u) * here, b = marksAt(g), c = Texel(uMarkC, u); c.a *= here;
  float h = b.r, bare = clamp(b.g, 0.0, 1.0) * here, heat = max(b.b, 0.0) * here;
  vec2 dh = vec2(marksAt(g + vec2(1.3, 0.0)).r - marksAt(g - vec2(1.3, 0.0)).r, marksAt(g + vec2(0.0, 1.3)).r - marksAt(g - vec2(0.0, 1.3)).r) * here;
  vec4 n = Texel(uNoise, g * 0.0085), f = Texel(uNoise, g * 0.036), q = Texel(uNoise, g * 0.011 + 0.37);
  float dry = 1.0 - wet;
  col = mix(col, Texel(uBare, uv).rgb, bare);
  // The colour of the ground there, kept lighter and darker as it was.
  float l = dot(col, vec3(0.35, 0.5, 0.15));
  float soil = clamp(c.a, 0.0, 1.0);
  col = mix(col, c.rgb * (0.62 + 0.45 * f.g + 0.45 * n.g) * mix(1.0, 0.55 + 0.9 * l, 0.4), soil * mix(1.0, 0.55, wet));
  // Burnt: black, with ash in it.
  float burn = clamp(a.r, 0.0, 1.0) * dry;
  vec3 soot = uSootIs * (0.55 + 0.9 * f.g) + uAirIs * 0.30 * smoothstep(0.56, 0.72, f.r) * smoothstep(0.4, 0.8, burn);
  col = mix(col, soot * (0.7 + 0.6 * l), burn * 0.93);
  // Wet: darker, and where it stands, a mirror.
  float damp = clamp(a.b, 0.0, 1.0) * dry;
  col *= 1.0 - 0.36 * smoothstep(0.0, 0.5, damp);
  float pool = smoothstep(0.50, 0.62, damp * 0.72 + (n.r - 0.5) * 0.9 - h * 0.35) * smoothstep(0.0, 0.12, damp);
  vec4 r = Texel(uNoise, g * vec2(0.006, 0.012) + vec2(now * 0.008, -now * 0.011));
  col = mix(col, col * 0.42 + mix(uAirIs, uIceIs, 0.55) * vec3(0.40, 0.56, 0.74) * (0.50 + 0.55 * r.g), pool * 0.84);
  col += uAirIs * 0.9 * pool * smoothstep(0.68, 0.80, r.g * 0.6 + r.r * 0.5);
  float edge = pool * (1.0 - pool) * 4.0;
  col *= 1.0 - 0.18 * edge;
  // How it stands: lit on the side that faces the light, dark in the holes.
  dh *= 1.0 - 0.7 * pool;
  float lean = -dot(dh, uLight.xy) * uLight.z * 3.6;
  lean /= 1.0 + abs(lean) * 1.15;
  col *= clamp(1.0 + lean * (lean > 0.0 ? 0.42 : 0.85), 0.30, 1.40);
  col = mix(col, c.a > 0.05 ? c.rgb * 0.16 : col * 0.22, smoothstep(0.18, 0.85, -h) * 0.88 * here * dry);
  // Frozen over.
  float ice = clamp(a.g, 0.0, 1.0);
  if (ice > 0.01) {
    float rime = smoothstep(0.28, 0.60, ice * 1.05 + (n.g - 0.5) * 0.7);
    float vein = 1.0 - smoothstep(0.03, 0.13, q.a);
    vec3 sheet = uIceIs * (0.66 + 0.34 * n.r + 0.18 * f.g) * mix(vec3(1.0), vec3(0.62, 0.86, 1.06), smoothstep(0.35, 0.8, q.r));
    sheet += uAirIs * vein * 0.34 + uAirIs * 0.35 * smoothstep(0.60, 0.74, Texel(uNoise, g * vec2(0.004, 0.011)).g);
    col = mix(col, sheet * (0.90 + 0.35 * clamp(lean, -0.6, 0.8)), rime * mix(0.80, 0.90, wet));
    float glit = smoothstep(0.80, 0.90, Texel(uNoise, g * 0.071).g) * (0.5 + 0.5 * sin(now * 2.6 + q.r * 60.0));
    col += uAirIs * glit * rime * 0.9;
  }
  // Still hot: brightest in the cracks and where the embers are.
  if (heat > 0.004) {
    float e = smoothstep(0.30, 0.75, f.g * 0.55 + (1.0 - q.a) * 0.42 + clamp(-h, 0.0, 1.0) * 0.45);
    float k = heat * (0.25 + 1.35 * e) * (0.82 + 0.18 * sin(now * 3.1 + n.r * 30.0) * sin(now * 1.7 + n.g * 21.0));
    k *= dry;
    col += vec3(1.55, 0.38, 0.05) * k * k * 1.5 + vec3(1.2, 0.9, 0.42) * max(k - 0.72, 0.0) * 1.6;
  }
  return col;
}
]]

-- The same doors with nothing behind them, for a card that cannot take LAND: the
-- place is drawn as if nothing had ever landed on it.
M.BARE = [[
uniform float uMarked;
vec2 root(vec2 px, float z) { return px; }
vec4 marksAt(vec2 g) { return vec4(0.0); }
float iceAt(vec2 g) { return 0.0; }
float marked(vec2 g, float z) { return 0.0; }
vec3 land(vec3 col, vec2 g, vec2 uv, float here, float wet, float now) { return col; }
]]

-- One mark, into one of the map's pictures.
local MARK = { pixel = PRECISE .. [[
uniform Image uNoise;
uniform float uLayer;    // 0 cover with uPaint, 1 how high
uniform float uShape, uRays, uThick, uWild, uSeed, uGrown;
uniform vec2 uSize;
uniform vec4 uPaint;
uniform vec2 uDig;       // how deep, how high the lip
uniform float uWhole;    // 1: the paint fills a crack's surroundings too
float hash(float n) { return fract(sin(n * 78.233 + uSeed) * 43758.5453); }
vec4 noise(vec2 p) { return Texel(uNoise, p + uSeed * 0.37); }
vec4 effect(vec4 col, Image t, vec2 uv, vec2 sc) {
  vec2 p = (uv * 2.0 - 1.0) * 1.35, q = p * uSize;
  float r = length(p), m = 0.0, h = 0.0, g = max(uGrown, 0.02);
  vec4 n = noise(q * 0.0062), f = noise(q * 0.024);
  vec2 dir = p / max(r, 0.001);
  if (uShape < 0.5) {                                        // a blot, a crater
    float R = (0.80 + (noise(dir * 0.13).g - 0.5) * 1.1 * uWild) * g;
    float e = r + (n.r - 0.5) * 0.34 + (f.g - 0.5) * 0.16;
    m = 1.0 - smoothstep(R * 0.72, R, e);
    m = max(m, smoothstep(0.60, 0.66, f.g + 0.10 * (1.0 - r)) * (1.0 - smoothstep(R, R * 1.45 + 0.02, r)) * uWild * 0.9);
    float k = e / (R * 0.86);
    h = -(1.0 - smoothstep(0.05, 0.95, k)) * uDig.x + exp(-(k - 1.02) * (k - 1.02) * 26.0) * uDig.y * (0.55 + 0.9 * f.g);
    h += (f.g - 0.5) * 0.35 * uDig.x * m;
  } else if (uShape < 1.5) {                                 // along a line
    float w = 0.62 + (n.g - 0.5) * 1.1 * uWild + (f.g - 0.5) * 0.4;
    float d = abs(p.y + (n.r - 0.5) * 0.5) / max(w, 0.12);
    float ends = smoothstep(-1.12, -0.80, p.x + (f.r - 0.5) * 0.3) * (1.0 - smoothstep(0.86, 1.10, p.x)) * step((p.x + 1.35) / 2.7, g + 0.02);
    m = (1.0 - smoothstep(0.72, 1.05, d)) * ends;
    h = (-(1.0 - smoothstep(0.0, 0.9, d)) * uDig.x + exp(-(d - 1.05) * (d - 1.05) * 22.0) * uDig.y * (0.5 + f.g)) * ends;
  } else if (uShape < 2.5) {                                 // cracks from a middle
    // Bent by the lie of the ground, so no two run straight.
    vec2 v = q + ((noise(q * 0.0019).rg - 0.5) * 60.0 + (noise(q * 0.0062).gr - 0.5) * 16.0) * smoothstep(4.0, 40.0, length(q));
    vec2 e = v / uSize; float turn = atan(e.y, e.x) / 6.28318 + 0.5, best = 0.0, plate = hash(floor(turn * uRays) + 51.0), to = length(e);
    for (int k = 0; k < 2; k++) {
      float two = float(k), rays = uRays * (1.0 + two), a = fract(turn + two * 0.041) * rays;
      float cell = floor(a), way = fract(a) - (0.25 + 0.5 * hash(cell + two * 31.0));
      float len = (0.55 + 0.45 * hash(cell + 7.0 + two * 13.0)) * g, from = two * (0.30 + 0.25 * hash(cell + 3.0));
      float across = abs(way) * 6.28318 / rays * length(v);
      float wide = uThick * (1.0 - to / max(len, 0.01)) * (0.75 + 0.6 * f.b) * (1.0 - 0.45 * two) * smoothstep(from, from + 0.08 * two + 0.001, to + 0.001);
      best = max(best, (1.0 - smoothstep(wide * 0.40, wide, across)) * step(to, len) * step(0.12, wide));
    }
    float broken = (1.0 - smoothstep(0.03, 0.10, noise(q * 0.0068).a)) * (1.0 - smoothstep(0.34 * g, 0.52 * g, r));
    m = max(best, broken);
    float disc = 1.0 - smoothstep(0.45 * g, 0.95 * g, r);
    h = -m * uDig.x * 1.25 + (plate - 0.35) * 0.55 * uDig.x * disc * (1.0 - m);
    m = max(m, uWhole * disc);
  } else if (uShape < 3.5) {                                 // furrows side by side
    float d = 9.0, x = clamp(p.x, -1.0, 1.0);
    for (int k = 0; k < 4; k++) {
      if (float(k) >= uRays) break;
      float y = (float(k) - (uRays - 1.0) * 0.5) * uSize.y * 0.62 + (x * x - 0.4) * uSize.y * 0.55;
      float w = uThick * sqrt(max(0.0, 1.0 - x * x)) * (0.75 + 0.6 * f.g);
      d = min(d, abs(q.y - y + (n.g - 0.5) * 5.0) / max(w, 0.05));
    }
    float on = step((p.x + 1.0) * 0.5, g) * step(abs(p.x), 1.0);
    m = (1.0 - smoothstep(0.75, 1.05, d)) * on;
    h = (-(1.0 - smoothstep(0.0, 1.0, d)) * uDig.x + exp(-(d - 1.5) * (d - 1.5) * 5.0) * uDig.y * (0.4 + f.g)) * on;
  } else if (uShape < 4.5) {                                 // rings
    float e = r + (n.r - 0.5) * 0.10, k = e * uRays / 0.95, d = abs(fract(k) - 0.72) / uRays * 0.95 * uSize.x;
    float w = uThick * (0.8 + 0.7 * f.g);
    m = (1.0 - smoothstep(w * 0.7, w * 1.15, d)) * step(k, uRays) * (1.0 - smoothstep(g - 0.05, g, r)) * smoothstep(0.30, 0.42, f.g + 0.25);
    h = -m * uDig.x;
  } else {                                                   // wound round
    float a = atan(p.y, p.x) / 6.28318, arm = fract(a * 2.0 + r * 2.1 + (n.r - 0.5) * 0.5);
    float s = smoothstep(0.10, 0.45, arm) * (1.0 - smoothstep(0.55, 0.95, arm));
    float in_ = (1.0 - smoothstep(0.70 * g, 1.0 * g, r + (n.g - 0.5) * 0.4)) * smoothstep(0.0, 0.10, r);
    m = in_ * smoothstep(0.25, 0.75, s + (f.g - 0.5) * uWild);
    h = (0.35 - s) * uDig.x * in_;
  }
  if (uLayer > 0.5) return vec4(h, 0.0, 0.0, 0.0);
  m = clamp(m, 0.0, 1.0) * uPaint.a;
  return vec4(uPaint.rgb * m, m);
}
]] }

local EYE = PRECISE .. [[
uniform vec4 uCam;
uniform float uCos;
vec4 seen(mat4 tp, vec3 p) {
  float w = max((uCam.z + p.y * uCos - p.z * uCam.w) / uCam.z, 0.05);
  return tp * vec4(uCam.xy + vec2(p.x, -(p.y * uCam.w + p.z * uCos)) / w, 0.0, 1.0);
}
]]

-- A stone, a spike of ice, a shoot, a flower: whole shapes with no hollows, so
-- the faces turned away are dropped and nothing needs a depth buffer.
local LITTER = { vertex = EYE .. [[
attribute vec3 aNor;
attribute vec4 aCol;     // rgb; 1: takes the place's tint
uniform vec3 uAt;
uniform vec4 uTurn;      // cos, sin, size, how tall
uniform vec4 uLean;      // which way it leans; how far a tip sways; both sides show
varying vec3 vNor;
varying vec4 vCol;
vec4 position(mat4 tp, vec4 at) {
  vec3 p = at.xyz * vec3(uTurn.z, uTurn.z, uTurn.z * uTurn.w), n = aNor / vec3(1.0, 1.0, uTurn.w);
  p = vec3(p.x * uTurn.x - p.y * uTurn.y, p.x * uTurn.y + p.y * uTurn.x, p.z);
  n = normalize(vec3(n.x * uTurn.x - n.y * uTurn.y, n.x * uTurn.y + n.y * uTurn.x, n.z));
  p.xy += (uLean.xy + vec2(uLean.z, 0.0)) * p.z;
  vNor = n; vCol = aCol;
  if (uLean.w < 0.5 && dot(n, vec3(0.0, -uCos, uCam.w)) <= 0.0) return vec4(3.0, 3.0, 3.0, 1.0);
  return seen(tp, uAt + p);
}
]], pixel = PRECISE .. [[
varying vec3 vNor;
varying vec4 vCol;
uniform vec3 uSun, uSunIs, uHigh, uLow, uTint;
uniform vec2 uLook;      // how bright, how much it shines
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  vec3 n = normalize(vNor), skin = vCol.rgb * mix(vec3(1.0), uTint, vCol.a);
  vec3 l = skin * skin * (uSunIs * max(dot(n, uSun) * 0.85 + 0.15, 0.0) + mix(uLow, uHigh, n.z * 0.5 + 0.5)) * uLook.x;
  l += uSunIs * pow(max(dot(n, normalize(uSun + vec3(0.0, -0.866, 0.5))), 0.0), 18.0) * uLook.y;
  l = l * (1.0 + l * 0.10) / (1.0 + l * 0.55);
  return vec4(sqrt(l), 1.0);
}
]] }

-- Flame, smoke, mist and bubbles: one card each, all of it in the shader.
local WISP = { vertex = EYE .. [[
uniform vec3 uAt;
uniform vec2 uSize;
varying vec2 vAt;
varying vec3 vBy;       // where across the ground, how wide, how tall
vec4 position(mat4 tp, vec4 at) {
  vBy = vec3(uAt.x, uSize);
  vAt = at.xy * 2.0 - 1.0; vAt.y = -vAt.y;
  float w = max((uCam.z + uAt.y * uCos - uAt.z * uCam.w) / uCam.z, 0.05);
  vec2 p = uCam.xy + vec2(uAt.x, -(uAt.y * uCam.w + uAt.z * uCos)) / w;
  return tp * vec4(p + vec2(vAt.x * uSize.x, -(vAt.y * 0.5 + 0.5) * uSize.y) / w, 0.0, 1.0);
}
]], pixel = PRECISE .. [[
varying vec2 vAt;
varying vec3 vBy;
uniform Image uNoise;
uniform float uKind, uNow, uSeed, uForce;
uniform vec3 uIs;
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  float y = vAt.y * 0.5 + 0.5, x = vAt.x;
  if (uKind < 0.5) {         // fire: tongues that rise, lick and break off
    y = max(y - 0.09 - 0.07 * x * x, 0.0) / 0.91;   // the foot is round, and soft
    float wx = vBy.x + x * vBy.y, wy = y * vBy.z;
    float sway = Texel(uNoise, vec2(wx * 0.006 + uSeed, wy * 0.009 - uNow * 0.30)).r - 0.5;
    wx += sway * 26.0 * y; x += sway * 0.9 * y;
    float tongue = Texel(uNoise, vec2(wx * 0.021 + uSeed * 3.1, uNow * 0.21 + uSeed)).r;
    float n = Texel(uNoise, vec2(wx * 0.024 + uSeed, wy * 0.012 - uNow * 0.62)).r * 0.6 + Texel(uNoise, vec2(wx * 0.060, wy * 0.028 - uNow * 1.05 + uSeed)).g * 0.4;
    float side = max(1.0 - x * x * 1.25, 0.0), high = side * clamp(0.18 + (tongue - 0.30) * 2.1, 0.16, 1.0);
    float k = 1.0 - y / max(high, 0.02) + (n - 0.5) * 2.3 * smoothstep(0.0, 0.30, y);
    k = clamp(k, 0.0, 1.0) * smoothstep(0.0, 0.10, side) * (1.0 - smoothstep(0.80, 1.0, y));
    k *= smoothstep(0.0, 0.16, y + (n - 0.5) * 0.10 * step(0.001, y));
    float a = smoothstep(0.02, 0.42, k), heat = k * (1.15 - 0.55 * y);
    vec3 col = mix(vec3(0.72, 0.09, 0.01), vec3(1.0, 0.44, 0.05), smoothstep(0.05, 0.45, heat));
    col = mix(col, vec3(1.0, 0.86, 0.42), smoothstep(0.42, 0.92, heat));
    vec2 h = vec2(vAt.x * 1.1, (y - 0.25) * 2.0);
    float halo = exp(-dot(h, h) * 3.0) * (1.0 - smoothstep(0.7, 1.0, max(abs(vAt.x), abs(vAt.y))));
    return vec4(col * a * 0.92 + vec3(0.30, 0.10, 0.02) * halo, a * 0.62) * uForce;
  }
  if (uKind < 1.5) {         // smoke or mist, climbing and coming apart
    float life = fract(uNow * 0.16 + uSeed), up = y;
    vec2 q = vec2(x * 0.16 + uSeed * 1.7, y * 0.24 - uNow * 0.045);
    float n = Texel(uNoise, q).r * 0.65 + Texel(uNoise, q * 2.3 + vec2(0.0, -uNow * 0.03)).g * 0.45;
    float body = 1.0 - smoothstep(0.15, 0.95, abs(x + (n - 0.5) * 1.1 * y) / (0.34 + 0.60 * y));
    float a = body * smoothstep(0.42, 0.78, n + 0.12) * smoothstep(0.0, 0.25, y) * (1.0 - smoothstep(0.45, 1.0, y)) * uForce;
    return vec4(uIs * (0.75 + 0.5 * n) * a, a);
  }
  float s = fract(uNow * 0.35 + uSeed);                      // a bubble on its way up
  vec2 p = vec2(x * 1.0 - sin(uNow * 2.0 + uSeed * 40.0) * 0.25, (y - s) * 5.0);
  float d = length(p) / (0.18 + 0.10 * fract(uSeed * 17.0));
  float a = (smoothstep(0.62, 0.84, d) * (1.0 - smoothstep(0.90, 1.0, d)) + 0.18 * (1.0 - smoothstep(0.9, 1.0, d))) * (1.0 - smoothstep(0.8, 1.0, s)) * uForce;
  return vec4(uIs * a, a);
}
]] }

-- ------- the graphics card's things

local G, noise
local shaders, known, mesh = {}, {}, {}

local function send(name, what, ...)
  local k = known[name]
  if k[what] == nil then k[what] = shaders[name]:hasUniform(what) and true or false end
  if k[what] then shaders[name]:send(what, ...) end
end

local FORMAT = { { "VertexPosition", "float", 3 }, { "aNor", "float", 3 }, { "aCol", "float", 4 } }

local function face(t, a, b, c, col, tint, up)
  local ux, uy, uz, vx, vy, vz = b[1] - a[1], b[2] - a[2], b[3] - a[3], c[1] - a[1], c[2] - a[2], c[3] - a[3]
  local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
  local l = sqrt(nx * nx + ny * ny + nz * nz)
  if l < 1e-9 then return end
  if up then nx, ny, nz = nx / l * 0.3, ny / l * 0.3 - 0.2, 0.9; l = 1 end
  for _, p in ipairs({ a, b, c }) do t[#t + 1] = { p[1], p[2], p[3], nx / l, ny / l, nz / l, col[1], col[2], col[3], tint } end
end

M.models = {}
-- A turned solid of uneven rings, and a point on top.
local function solid(seed, sides, rings, peak, col, tint)
  return function(t)
    local function at(i, j)
      local e = rings[j]
      local a = (i % sides) / sides * 2 * pi + chance(seed, i % sides) * 0.5
      local r = e[1] * (0.78 + 0.40 * chance(seed + j, i % sides + 3))
      return { cos(a) * r, sin(a) * r, e[2] }
    end
    for i = 0, sides - 1 do
      for j = 1, #rings - 1 do
        face(t, at(i, j), at(i + 1, j), at(i + 1, j + 1), col, tint); face(t, at(i, j), at(i + 1, j + 1), at(i, j + 1), col, tint)
      end
      face(t, at(i, #rings), at(i + 1, #rings), peak, col, tint)
    end
  end
end
M.models.stone = solid(3, 6, { { 0.75, -0.2 }, { 1.0, 0.35 }, { 0.62, 0.95 } }, { 0.1, 0, 1.1 }, { 1, 1, 1 }, 1)
M.models.stone2 = solid(8, 5, { { 0.9, -0.2 }, { 0.95, 0.3 }, { 0.40, 0.72 } }, { -0.1, 0.1, 0.85 }, { 1, 1, 1 }, 1)
M.models.spike = solid(5, 6, { { 0.42, -0.2 }, { 0.36, 0.8 }, { 0.20, 1.9 } }, { 0.05, 0, 2.7 }, { 1, 1, 1 }, 1)
M.models.spike2 = solid(11, 5, { { 0.50, -0.2 }, { 0.36, 0.5 } }, { -0.12, 0.05, 1.5 }, { 1, 1, 1 }, 1)

local function blades(t, n, tall, wide, col)
  for i = 1, n do
    local a = i / n * 2 * pi + chance(i, 2)
    local c, s, k = cos(a), sin(a), 0.75 + 0.4 * chance(i, 5)
    local function p(u, side) return { c * tall * 0.45 * u * u - s * side * wide * (1 - u * 0.9), s * tall * 0.45 * u * u + c * side * wide * (1 - u * 0.9), tall * k * u * (1 - 0.25 * u) } end
    local shade = 0.8 + 0.35 * chance(i, 7)
    local col_ = { col[1] * shade, col[2] * shade, col[3] * shade }
    for j = 0, 2 do
      face(t, p(j / 3, -1), p(j / 3, 1), p((j + 1) / 3, 1), col_, 0, true); face(t, p(j / 3, -1), p((j + 1) / 3, 1), p((j + 1) / 3, -1), col_, 0, true)
    end
  end
end
function M.models.sprout(t) blades(t, 7, 2.3, 0.24, { 0.42, 0.74, 0.24 }) end
function M.models.bloom(t)
  blades(t, 4, 1.1, 0.20, { 0.36, 0.64, 0.24 })
  face(t, { -0.07, 0, 0 }, { 0.07, 0, 0 }, { 0, 0, 1.9 }, { 0.36, 0.62, 0.24 }, 0, true)
  for i = 1, 6 do
    local a, b = i / 6 * 2 * pi, 0.42
    local function q(r, d, z) return { cos(a + d) * r, sin(a + d) * r, z } end
    face(t, { 0, 0, 1.85 }, q(0.75, -b, 2.0), q(0.95, 0, 2.05), { 1, 1, 1 }, 1, true); face(t, { 0, 0, 1.85 }, q(0.95, 0, 2.05), q(0.75, b, 2.0), { 1, 1, 1 }, 1, true)
  end
  for i = 1, 5 do
    local a, b = i / 5 * 2 * pi, (i + 1) / 5 * 2 * pi
    face(t, { cos(a) * 0.24, sin(a) * 0.24, 2.05 }, { cos(b) * 0.24, sin(b) * 0.24, 2.05 }, { 0, 0, 2.2 }, { 1.0, 0.80, 0.25 }, 0, true)
  end
end

function M.build(gfx, noiseTex)
  G, noise = gfx, noiseTex
  for name, src in pairs({ mark = MARK, litter = LITTER, wisp = WISP }) do
    shaders[name] = src.vertex and gfx.newShader(src.pixel, src.vertex) or gfx.newShader(src.pixel)
    known[name] = {}
  end
  mesh = { page = gfx.newMesh({ { 0, 0, 0, 0 }, { 1, 0, 1, 0 }, { 1, 1, 1, 1 }, { 0, 1, 0, 1 } }, "fan", "static") }
  for name, make in pairs(M.models) do
    local t = {}
    make(t)
    mesh[name] = gfx.newMesh(FORMAT, t, "triangles", "static")
  end
end

-- ------- what has happened to a place
--
-- `s` is a place of TerrainStage's.  s.scars: { list, hits, a, b, c, ... }.

-- What sort of ground a place is, for TerrainScar.
function M.sort(s)
  if not s.sort then
    s.sort = { grass = s.grass ~= nil, snow = (s.snow or 0) > 0, hard = (s.ground and s.ground.kind or 0) > 2.5,
      under = s.kind == "underwater", hot = s.kind == "volcano" }
  end
  return s.sort
end

-- How a color looks lying flat in this place's light, as the picture has it.
local function seen(s, c)
  local d, out = s.sun.dir, {}
  local up = max(0, d[3] / sqrt(d[1] ^ 2 + d[2] ^ 2 + d[3] ^ 2))
  for i = 1, 3 do
    local l = c[i] * c[i] * (s.high[i] + s.sun.is[i] * up * 0.9) * ((s.grade and s.grade.light) or 1)
    out[i] = min(1, sqrt(l * (1 + l * 0.10) / (1 + l * 0.55)))
  end
  return out
end

local function wetAt(s, x, y) return s.water ~= nil and s.height ~= nil and s.height(x, y) < s.water.level - 1 end

function M.land(s, spec, now)
  local marks, push, hx, hy = Scar.marks(spec, M.sort(s))
  if #marks == 0 and push <= 0 then return end
  local all = s.scars or { list = {}, hits = {}, stale = true }
  s.scars = all
  if push > 0 then
    table.insert(all.hits, 1, { hx, hy, push, now })
    all.hits[5] = nil
  end
  local soil = s.ground and (s.ground.earth or s.ground.steep or s.ground.b) or { 0.5, 0.4, 0.3 }
  if s.grass then soil = s.ground.earth or { 0.46, 0.34, 0.23 } end
  if s.snow then soil = s.ground.earth or { 0.40, 0.34, 0.31 } end
  for _, m in ipairs(marks) do
    m.born = now + m.delay
    m.stands = {}
    -- What this puts out, and what it knocks down.
    -- Rings pass over the ground: they put fires out, and knock nothing down.
    local ripple = m.shape == "rings"
    for _, old in ipairs(all.list) do
      for _, p in ipairs(old.stands) do
        local dx, dy = p.x - m.x, p.y - m.y
        if m.shape == "trail" then   -- it lies along its turn, as what stands on it does
          local c, d = cos(m.turn), sin(m.turn)
          dx, dy = dx * c + dy * d, dy * c - dx * d
        end
        local near = (dx / m.rx) ^ 2 + (dy / m.ry) ^ 2 < 1.1
        if near and not p.gone then
          if p.hot and (m.heat == 0) then p.gone = m.born
          elseif not ripple and p.model and p.model ~= "stone" and p.model ~= "stone2" and ((m.heat or 0) > 0.5 or (m.dig or 0) > 0.45) then p.gone = m.born end
        end
      end
    end
    if m.stain then
      local c = seen(s, m.stain)
      m.color = { c[1], c[2], c[3], m.stain[4] }
    elseif (m.soil or 0) > 0 then
      local c = seen(s, soil)
      m.color = { c[1], c[2], c[3], m.soil }
    end
    local function spots(n, salt, inner, outer, make)
      for i = 1, n or 0 do
        local a, d = (i + chance(m.seed, i + salt) * 0.8) / n * 2 * pi, inner + (outer - inner) * sqrt(chance(m.seed, i + salt + 40))
        local lx, ly = cos(a) * d * m.rx, sin(a) * d * m.ry
        if m.shape == "trail" then lx, ly = ((i - 0.5) / n * 2 - 1) * m.rx * 0.95, (chance(m.seed, i + salt) - 0.5) * m.ry end
        local x, y = m.x + lx * cos(m.turn) - ly * sin(m.turn), m.y + lx * sin(m.turn) + ly * cos(m.turn)
        if m.shape ~= "trail" then x, y = m.x + lx, m.y + ly end
        local p = make(i, x, y)
        if p and not (wetAt(s, x, y) and not p.floats) then
          p.x, p.y, p.z = x, y, s.height and max(s.height(x, y), s.water and s.water.level or -1e9) or 0
          p.seed, p.born = chance(m.seed, i + salt + 90), m.born + chance(m.seed, i + salt + 12) * 0.12
          m.stands[#m.stands + 1] = p
        end
      end
    end
    local cool = m.cool or 6
    spots(m.flames, 100, 0.15, 0.85, function(i) return { wisp = 0, hot = true, life = cool * (0.45 + 0.6 * chance(m.seed, i + 7)), wide = 17 + 9 * chance(m.seed, i + 8), tall = 34 + 26 * chance(m.seed, i + 9) } end)
    spots(m.smoke, 200, 0.0, 0.6, function() return { wisp = 1, hot = not not m.heat, up = (m.flames and 20 or 2), life = cool + 3, wide = 22, tall = 66, is = m.pale and { 0.85, 0.88, 0.92 } or (m.stain and seen(s, { m.stain[1] * 1.6, m.stain[2] * 1.6, m.stain[3] * 1.6 })) or { 0.20, 0.19, 0.19 }, force = m.pale and 0.5 or 0.42 } end)
    spots(m.mist, 300, 0.1, 0.9, function() return { wisp = 1, life = 14, wide = 28, tall = 34, is = seen(s, { 0.90, 0.96, 1.0 }), force = 0.38, floats = true } end)
    spots(m.bubbles, 400, 0.0, 0.8, function() return { wisp = 2, life = 16, wide = 9, tall = M.sort(s).under and 70 or 16, is = m.stain and seen(s, { 0.86, 0.50, 0.95 }) or { 0.75, 0.95, 1.0 }, force = 0.9 } end)
    local l = m.litter
    if l then
      spots(l.n, 500, 0.55, 1.0, function(i)
        local k = chance(m.seed, i + 60)
        if l.kind == "stone" then return { model = i % 2 == 0 and "stone" or "stone2", size = 2.4 + 4.2 * k * k, tint = soil, from = { m.x, m.y }, high = 16 + 26 * chance(m.seed, i + 61), shine = 0.02 } end
        if l.kind == "spike" then return { model = i % 3 == 0 and "spike2" or "spike", size = 4.0 + 4.6 * k, tint = { 0.66, 0.88, 1.0 }, life = m.thaw, shine = 0.7, bright = 1.25, floats = true, lean = 0.32 } end
        if l.kind == "bloom" and i % 3 ~= 0 then
          return { model = "bloom", size = 4.6 + 2.4 * k, tint = ({ { 1.0, 0.56, 0.70 }, { 1.0, 0.95, 0.90 }, { 0.98, 0.82, 0.36 }, { 0.74, 0.62, 1.0 } })[1 + floor(k * 3.99)], sways = 1, shine = 0 }
        end
        return { model = "sprout", size = 4.4 + 3.2 * k, tint = { 1, 1, 1 }, sways = 1, shine = 0 }
      end)
    end
    all.list[#all.list + 1] = m
  end
  while #all.list > M.MOST do table.remove(all.list, 1) end
  all.stale, all.busy = true, now + 1.6
end

function M.clear(s)
  local all = s and s.scars
  if not all then return end
  for _, k in ipairs({ "a", "b", "c" }) do if all[k] then pcall(all[k].release, all[k]); all[k] = nil end end
  s.scars = nil
end

-- The marks without their pictures, for the same place drawn again at another
-- size in the middle of a fight.  `s` is left with none.
function M.take(s)
  local all = s and s.scars
  M.clear(s)
  if all then all.stale, all.look = true, nil end
  return all
end

-- 1 to 0 over a mark's last third.
local function left(born, life, now)
  if not life then return 1 end
  return 1 - clamp((now - born - life * 0.35) / (life * 0.65), 0, 1)
end

local MELTWATER = 60         -- seconds until what the ice left has dried

local function stamp(m, now, layer, paint, whole)
  send("mark", "uLayer", layer); send("mark", "uShape", Scar.SHAPES[m.shape] or 0)
  send("mark", "uPaint", paint); send("mark", "uWhole", whole or 0)
  local k = clamp((now - m.born) / m.grow, 0, 1)
  send("mark", "uGrown", 1 - (1 - k) ^ 3)
  send("mark", "uRays", m.rays); send("mark", "uThick", m.thick); send("mark", "uWild", m.wild); send("mark", "uSeed", m.seed)
  send("mark", "uSize", { m.rx, m.ry }); send("mark", "uDig", { m.dig or 0, m.lip or 0 })
  G.draw(mesh.page, m.x, m.y, m.turn, m.rx * 1.35 * 2, m.ry * 1.35 * 2, 0.5, 0.5)
end

-- Bring the map up to date.  Every frame while something is spreading, a few
-- times a second while something cools or dries, and otherwise not at all.
function M.update(s, now)
  local all = s.scars
  if not all then return end
  -- Once more after the last has finished growing, however long the frame took.
  local due = all.stale or (all.drawn or 0) <= all.busy
  if not due and all.fading and now - (all.drawn or 0) > 0.12 then due = true end
  if not due then return end
  if not all.a then
    local k = clamp((s.k or 2) * 1.05, 1, 2.1)
    local function page(format)
      local c = G.newCanvas(floor(WIDE * k), floor(DEEP * k), { format = format, dpiscale = 1 })
      c:setFilter("linear", "linear"); c:setWrap("clamp", "clamp")
      return c
    end
    all.a, all.b, all.c, all.k = page("rgba8"), page("rgba16f"), page("rgba8"), k
  end
  all.stale, all.drawn, all.fading = false, now, false
  G.push("all")
  local ok, why = pcall(function()
    G.reset(); G.setShader(shaders.mark); send("mark", "uNoise", noise)
    local function into(canvas, each)
      G.setCanvas(canvas); G.clear(0, 0, 0, 0); G.origin(); G.scale(all.k, all.k); G.translate(-X0, -Y0)
      for _, m in ipairs(all.list) do if now >= m.born then each(m) end end
      G.setColorMask(true, true, true, true)
    end
    into(all.a, function(m)
      local burn, ice, wet = m.burn, m.ice, m.wet
      if not (burn or ice or wet) then return end
      local melt, dry = left(m.born, m.thaw, now), left(m.born, m.dry, now)
      local drain = m.thaw and left(m.born + m.thaw, MELTWATER, now) or 1
      if (ice or 0) > 0 and m.thaw and drain > 0 or (wet or 0) > 0 and dry > 0 then all.fading = true end
      G.setBlendMode("alpha", "premultiplied"); G.setColorMask(burn ~= nil, ice ~= nil, wet ~= nil, true)
      -- What thaws is left wet, and dries in its turn.
      local soaked = wet or 0
      if (ice or 0) > 0 then soaked = max(soaked, (1 - melt) * 0.55 * drain) end
      stamp(m, now, 0, { burn or 0, (ice or 0) * melt, soaked * ((wet or 0) > 0 and dry or 1), 1 }, ice and 1 or 0)
    end)
    into(all.b, function(m)
      if (m.dig or 0) ~= 0 or (m.lip or 0) ~= 0 then
        G.setBlendMode("add", "premultiplied"); G.setColorMask(true, false, false, false); stamp(m, now, 1, { 0, 0, 0, 0 })
      end
      if m.bare or m.heat then
        local hot = (m.heat or 0) * left(m.born, m.cool, now)
        if hot > 0 then all.fading = true end
        G.setBlendMode("alpha", "premultiplied"); G.setColorMask(false, m.bare ~= nil, m.heat ~= nil, false)
        stamp(m, now, 0, { 0, m.bare or 0, hot, 1 })
      end
    end)
    into(all.c, function(m)
      if not m.color then return end
      G.setBlendMode("alpha", "premultiplied"); G.setColorMask(true, true, true, true)
      stamp(m, now, 0, m.color)
    end)
  end)
  G.pop()
  if not ok then error(why, 0) end
end

-- Tell a shader that has LAND in it what this place's marks are.  `tell` is
-- (uniform, ...).
function M.tell(s, tell, now)
  local all = s.scars
  local on = all and all.a and true or false
  tell("uMarked", on and 1 or 0)
  tell("uMarkBox", M.BOX)
  local hits = {}
  for i = 1, 4 do
    local h = all and all.hits[i]
    local age = h and now - h[4] or 9
    hits[i] = (h and age >= 0 and age < 2.4) and { h[1], h[2], 10 + age * 190, h[3] * (1 - age / 2.4) ^ 2 } or { 0, 0, 0, 0 }
  end
  tell("uHits", unpack(hits))
  if not on then return end
  local look = all.look
  if not look then
    local d = s.sun.dir
    local flat = sqrt(d[1] ^ 2 + d[2] ^ 2) + 1e-6
    look = { soil = seen(s, { 0.44, 0.33, 0.23 }), soot = seen(s, { 0.115, 0.105, 0.10 }), ice = seen(s, { 0.74, 0.90, 0.99 }), air = seen(s, { 0.90, 0.95, 1.0 }),
      -- A room is lit from above: lean its light a little, or nothing would show.
      light = { d[1] / flat, d[2] / flat, s.inside and 0.9 or 1.25 } }
    all.look = look
  end
  tell("uMarkA", all.a); tell("uMarkB", all.b); tell("uMarkC", all.c); tell("uBare", s.bare or s.picture)
  tell("uSoilIs", look.soil); tell("uSootIs", look.soot); tell("uIceIs", look.ice); tell("uAirIs", look.air); tell("uLight", look.light)
end

-- What stands on the marks: furthest first.
function M.over(s, now, still)
  local all = s.scars
  if not all then return end
  local list = {}
  for _, m in ipairs(all.list) do
    for _, p in ipairs(m.stands) do
      local gone = p.gone and clamp((now - p.gone) / 0.35, 0, 1) or 0
      local rest = p.life and 1 - clamp((now - p.born - p.life * 0.6) / (p.life * 0.4), 0, 1) or 1
      if now >= p.born and gone < 1 and rest > 0 and not (still and p.wisp) then
        list[#list + 1] = p; p.k = (1 - gone) * rest
      end
    end
  end
  if #list == 0 then return end
  table.sort(list, function(a, b) if a.y ~= b.y then return a.y > b.y end return a.seed < b.seed end)
  local cam = { Stage.CX, Stage.CY, Stage.DIST, Stage.SIN }
  local d = s.sun.dir
  local l = sqrt(d[1] ^ 2 + d[2] ^ 2 + d[3] ^ 2)
  for _, n in ipairs({ "litter", "wisp" }) do send(n, "uCam", cam); send(n, "uCos", Stage.COS) end
  send("litter", "uSun", { d[1] / l, d[2] / l, d[3] / l }); send("litter", "uSunIs", s.sun.is); send("litter", "uHigh", s.high); send("litter", "uLow", s.low)
  send("wisp", "uNoise", noise); send("wisp", "uNow", now % 3600)
  G.setBlendMode("alpha", "premultiplied")
  local wind = (s.live and s.live.wind or 0) * 0.05
  -- Where each touches the ground, under all of them.
  G.setShader()
  for _, p in ipairs(list) do
    if p.model then
      local px, py, w = Stage.project(p.x, p.y, p.z)
      G.setColor(0, 0, 0, 0.26 * min(1, (now - p.born) / 0.4))
      G.ellipse("fill", px + p.size * 0.25, py, p.size * 1.15 / w, p.size * 0.55 / w)
    end
  end
  G.setColor(1, 1, 1, 1)
  for _, p in ipairs(list) do
    local age = now - p.born
    if p.model then
      G.setShader(shaders.litter)
      local x, y, z, grow, spin = p.x, p.y, p.z, 1, p.seed * 6.28
      if p.from then             -- thrown out of the hole
        local k = clamp(age / FLYING, 0, 1)
        x, y, z = p.from[1] + (p.x - p.from[1]) * k, p.from[2] + (p.y - p.from[2]) * k, p.z + 4 * p.high * k * (1 - k)
        spin = spin + (1 - k) * 7
      else
        local k = clamp(age / (p.sways and 0.7 or 0.28), 0, 1)
        grow = 1 - (1 - k) ^ 3; grow = grow + sin(k * pi) * 0.18
      end
      grow = max(0.02, grow * p.k)
      send("litter", "uAt", { x, y, z }); send("litter", "uTurn", { cos(spin), sin(spin), p.size, grow })
      local a = p.seed * 40
      local lean = p.lean or 0
      send("litter", "uLean", { cos(a) * lean, sin(a) * lean, p.sways and wind * sin(now * 1.9 + p.x * 0.04) * 2 or 0, p.sways and 1 or 0 })
      send("litter", "uTint", p.tint); send("litter", "uLook", { ((s.grade and s.grade.light) or 1) * (p.bright or 1), p.shine or 0 })
      G.draw(mesh[p.model])
    else
      G.setShader(shaders.wisp)
      local up = min(1, age / 0.25)
      send("wisp", "uKind", p.wisp); send("wisp", "uSeed", p.seed); send("wisp", "uIs", p.is or { 1, 1, 1 })
      send("wisp", "uForce", (p.force or 1) * min(1, p.k * 1.6) * up)
      send("wisp", "uAt", { p.x, p.y, p.z + (p.up or 0) })
      local tall = p.wisp == 0 and p.tall * (0.35 + 0.65 * p.k) * up or p.tall
      send("wisp", "uSize", { p.wide, tall })
      G.draw(mesh.page)
    end
  end
  G.setShader()
end

return M
