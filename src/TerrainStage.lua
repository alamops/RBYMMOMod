-- The ground a battle is fought on, in 3D.  src/TerrainScene.lua says what each
-- place is made of and src/Terrain.lua which place a fight is in; this file
-- only knows how to draw one.
--
-- A place is drawn in full once, when the fight starts: a shaped ground, trees,
-- rocks and rooms as lit models, blades of grass, soft shadows from one sun,
-- the dark where things meet, fog, and a sky.  That goes into a picture, with a
-- second one beside it saying what each pixel is (leaf, water, sky, light).
-- Every frame after is one pass over the two: the grass leans, the water runs,
-- clouds and their shadows drift, embers glow, and a few motes hang in the air.
-- So a fight costs one drawing of a scene, and then about as much as an image.
--
-- The camera is src/MoveStage.lua's, so a move's light, cracks and splashes lie
-- on this ground where they are.  Past the arena the world falls away like the
-- top of a hill, which is what brings a horizon into a camera that looks down.
--
-- Moves mark this ground (src/TerrainMarks.lua): the every-frame pass shows what
-- they have done to it, over the bare earth the grass was drawn on, and a blow
-- sends a wave through the grass and the water round it.
--
-- Every shape here is made of numbers; nothing is loaded from disk.  A machine
-- without the graphics for it says no from `ready`, and the arena is what it
-- was before.

local need, mod = ...
local Stage = need("MoveStage")
local Marks = need("TerrainMarks")

local M = {}

local sin, cos, pi = math.sin, math.cos, math.pi
local max, min, floor, sqrt = math.max, math.min, math.floor, math.sqrt
local unpack = unpack or table.unpack

M.PAD = 14                  -- arena pixels drawn past every edge, for the shake
M.BEND_FROM, M.BEND = 230, 0.0009

-- ------- shaders

local HEAD = [[
#ifdef GL_ES
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#endif
#endif
uniform vec4 uCam;      // the arena pixel under the origin, how far, sine
uniform float uCos;
uniform vec2 uBend;     // where the world starts to fall away, how fast
uniform float uPass;    // 0 its color, 1 what it is, 2 depth and facing, 3 the sun's view
uniform vec3 uSun, uSunU, uSunV;
uniform vec4 uSunBox;   // middle u, v, half width, pixels across
]]

local PLACE = [[
varying vec3 vPos;
varying vec3 vNor;
varying float vDz;
vec4 place(mat4 tp, vec3 p) {
  vPos = p;
  if (uPass > 2.5) {
    vec2 l = (vec2(dot(p, uSunU), dot(p, uSunV)) - uSunBox.xy) / uSunBox.z * 0.5 + 0.5;
    vec4 c = tp * vec4(l * uSunBox.w, 0.0, 1.0);
    vDz = dot(p, uSun);
    return vec4(c.xy, clamp(-vDz / 1400.0, -0.99, 0.99), 1.0);
  }
  float d = max(p.y - uBend.x, 0.0);
  p.z -= d * d * uBend.y;
  float dz = p.y * uCos - p.z * uCam.w;
  float w = max((uCam.z + dz) / uCam.z, 0.05);
  vDz = dz;
  vec4 c = tp * vec4(uCam.xy + vec2(p.x, -(p.y * uCam.w + p.z * uCos)) / w, 0.0, 1.0);
  return vec4(c.xy * w, clamp(dz / 2400.0, -0.99, 0.99) * w, w);
}
]]

local SHADE = [[
varying vec3 vPos;
varying vec3 vNor;
varying float vDz;
uniform Image uNoise, uDark;
uniform vec3 uSunIs, uHigh, uLow;
uniform vec4 uFog;       // rgb; how thick
uniform vec2 uFogAt;     // where it starts, how much it lies in hollows
uniform vec4 uLampAt[4];
uniform vec4 uLampIs[4];
uniform vec3 uEye;
uniform float uSnow;
vec3 lin(vec3 c) { return c * c; }
float shadow(vec3 p, vec3 n) {
  p += n * 2.0;
  vec2 l = (vec2(dot(p, uSunU), dot(p, uSunV)) - uSunBox.xy) / uSunBox.z * 0.5 + 0.5;
  if (l.x < 0.01 || l.y < 0.01 || l.x > 0.99 || l.y > 0.99) return 1.0;
  float me = dot(p, uSun) / 2800.0 + 0.5 + 0.0009, on = 0.0;
  float a = Texel(uNoise, p.xy * 0.37).g * 40.0;
  for (int i = 0; i < 14; i++) {
    float r = sqrt((float(i) + 0.5) / 14.0) * 5.5 / uSunBox.z * 0.5, t = a + float(i) * 2.39996;
    on += step(Texel(uDark, l + vec2(cos(t), sin(t)) * r).r, me);
  }
  return on / 14.0;
}
vec3 lit(vec3 skin, vec3 n, vec3 p, float shine, float thin) {
  skin = lin(skin);
  float s = shadow(p, n), d = dot(n, uSun);
  float key = mix(max(d, 0.0), clamp(d * 0.6 + 0.45, 0.0, 1.0), thin) * s;
  vec3 col = skin * (uSunIs * key + mix(uLow, uHigh, clamp(n.z * 0.5 + 0.5, 0.0, 1.0)));
  vec3 h = normalize(uSun + uEye);
  col += uSunIs * pow(max(dot(n, h), 0.0), 8.0 + shine * 60.0) * shine * 0.6 * s;
  for (int i = 0; i < 4; i++) {
    vec3 v = uLampAt[i].xyz - p; float r = length(v) + 0.01; v /= r;
    vec3 l = uLampIs[i].rgb / (1.0 + r * r / (uLampAt[i].w * uLampAt[i].w));
    col += skin * l * clamp(dot(n, v) * 0.8 + 0.2, 0.0, 1.0);
    col += l * pow(max(dot(n, normalize(v + uEye)), 0.0), 10.0 + shine * 50.0) * shine * 0.5;
  }
  return col;
}
vec3 haze(vec3 col, vec3 p) {
  float k = 1.0 - exp(-max(p.y - uFogAt.x, 0.0) * uFog.a);
  k = max(k, uFogAt.y * exp(-max(p.z, 0.0) * 0.045) * (0.35 + 0.65 * Texel(uNoise, p.xy * 0.0017).r) * smoothstep(60.0, 420.0, p.y + abs(p.x) * 0.55));
  return mix(col, lin(uFog.rgb), clamp(k, 0.0, 1.0));
}
// What every surface answers, by the pass being drawn.  `is` is how far it
// leans, how much water, how much sky, how much its own light.
vec4 answer(vec3 col, vec3 n, vec4 is) {
  if (uPass < 0.5) return vec4(haze(col, vPos), 1.0);
  if (uPass < 1.5) return is;
  if (uPass < 2.5) return vec4(vDz / 1000.0, n.x, n.y * uCam.w + n.z * uCos, 1.0);
  return vec4(vDz / 2800.0 + 0.5, 0.0, 0.0, 1.0);
}
]]

local PADS = [[
uniform vec4 uPads[2];   // the two sides' ground: middle, radii
float pad(vec2 p) {
  return min(length((p - uPads[0].xy) / uPads[0].zw), length((p - uPads[1].xy) / uPads[1].zw));
}
]]

local SRC = {}

-- The ground, and the water lying on it: the same sheet twice.
SRC.ground = { vertex = HEAD .. PLACE .. [[
attribute vec3 aNor;
attribute float aDeep;
uniform float uWater;    // 1: the sheet is flat, at uLevel
uniform float uLevel;
varying float vDeep;
vec4 position(mat4 tp, vec4 at) {
  vDeep = aDeep; vNor = aNor;
  vec3 p = at.xyz;
  if (uWater > 0.5) { p.z = uLevel; vNor = vec3(0.0, 0.0, 1.0); }
  return place(tp, p);
}
]], pixel = HEAD .. SHADE .. PADS .. [[
varying float vDeep;
uniform float uWater;
uniform float uKind;
uniform vec3 uA, uB, uC, uPadIs, uEdge;   // two grounds mixed, steep faces, the sides' ground, its rim
uniform vec4 uGlow;      // light in the cracks; a how wide
uniform vec3 uDeepIs, uShoalIs;
uniform vec3 uSkyIs;
uniform vec2 uGrain;     // size of the pattern, how deep it is cut
float hash(vec2 p) { vec3 q = fract(vec3(p.xyx) * 0.1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
vec4 noise(vec2 p) { return Texel(uNoise, p); }
// The nearest stone of a laid floor: x how far from its edge, y which stone.
vec2 stones(vec2 p) {
  vec2 i = floor(p), f = fract(p); float a = 8.0, b = 8.0, id = 0.0;
  for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
    vec2 g = vec2(float(x), float(y)); float h = hash(i + g);
    vec2 o = 0.5 + 0.34 * vec2(cos(h * 40.0), sin(h * 57.0));
    vec2 e = abs(g + o - f); float d = mix(length(e), max(e.x, e.y), 0.5);
    if (d < a) { b = a; a = d; id = h; } else if (d < b) b = d;
  }
  return vec2(b - a, id);
}
// How high the pattern stands at p (0..1), and in y which piece of it.
vec2 relief(vec2 p) {
  vec2 q = p / uGrain.x; float n = noise(p * 0.011).g, f = noise(p * 0.043).g;
  if (uKind < 0.5) return vec2(n * 0.6 + f * 0.5, 0.0);                       // turf, soil
  if (uKind < 1.5) {                                                          // sand, snow
    float w = sin(q.y * 6.28 + noise(p * 0.0035).r * 26.0 + noise(p * 0.009).g * 7.0);
    return vec2(w * 0.32 * smoothstep(0.35, 0.65, noise(p * 0.0023 + 0.4).r) + n * 0.5 + f * 0.25, 0.0);
  }
  if (uKind < 2.5) {                                                          // rock
    vec4 a = noise(p * 0.0042), b = noise(p * 0.015);
    float crack = smoothstep(0.0, 0.16, noise(p * 0.0028 + (a.rg - 0.5) * 0.07).a);
    return vec2(crack * 0.36 + a.g * 0.9 + b.b * 0.35 + f * 0.2, a.a);
  }
  if (uKind < 3.5) { vec2 s = stones(q); return vec2(smoothstep(0.03, 0.22, s.x) + f * 0.25, s.y); }   // cobbles
  if (uKind < 4.5) {                                                          // boards
    float row = floor(q.y), x = q.x * 0.16 + hash(vec2(row, 3.0)) * 7.0; vec2 k = vec2(fract(x), fract(q.y));
    float gap = min(min(k.y, 1.0 - k.y) * 9.0, min(k.x, 1.0 - k.x) * 60.0);
    float g = noise(vec2(p.x * 0.004 + row * 0.37, p.y * 0.055)).g;
    return vec2(clamp(gap, 0.0, 1.0) + g * 0.35, hash(vec2(row, floor(x))));
  }
  if (uKind < 5.5) {                                                          // a laid floor of squares
    vec2 k = fract(q), c = floor(q); float e = min(min(k.x, 1.0 - k.x), min(k.y, 1.0 - k.y));
    return vec2(smoothstep(0.0, 0.03, e), mod(c.x + c.y, 2.0));
  }
  vec2 c = floor(q), k = fract(q); float e = min(min(k.x, 1.0 - k.x), min(k.y, 1.0 - k.y));   // plates
  float bolt = 1.0 - smoothstep(0.022, 0.034, length(abs(k - 0.5) - 0.43));
  float tread = step(0.62, hash(c)) * step(0.08, e) * smoothstep(0.1, 0.4, sin((p.x + p.y) * 0.9) * sin((p.x - p.y) * 0.9));
  return vec2(smoothstep(0.0, 0.025, e) + bolt * 0.5 + tread * 0.4, hash(c + 7.0));
}
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  vec3 p = vPos;
  if (uWater > 0.5) {
    if (vDeep < 0.0) discard;
    vec4 a = noise(p.xy * vec2(0.0035, 0.0060)), b = noise(p.xy * vec2(0.012, 0.020) + 0.3);
    vec3 n = normalize(vec3((a.r - 0.5) * 0.35 + (b.g - 0.5) * 0.22, (a.g - 0.5) * 0.5 + (b.r - 0.5) * 0.3, 1.0));
    float dep = 1.0 - exp(-vDeep * 0.055);
    vec3 col = lin(mix(uShoalIs, uDeepIs, dep));
    float s = shadow(p, n);
    col *= uHigh * 0.9 + uSunIs * (0.25 + 0.45 * s) * max(uSun.z, 0.2);
    float far = clamp((p.y + 200.0) / 900.0, 0.0, 1.0);
    float fres = 0.05 + 0.75 * pow(1.0 - clamp(dot(n, uEye) - far * 0.28, 0.0, 1.0), 3.2);
    col = mix(col, lin(uSkyIs) * 1.05, clamp(fres, 0.0, 0.85));
    col += uSunIs * pow(max(dot(n, normalize(uSun + uEye)), 0.0), 90.0) * 1.2 * s;
    float edge = vDeep + (a.g - 0.5) * 7.0 + (b.r - 0.5) * 6.0;
    float foam = (1.0 - smoothstep(0.6, 3.2, edge)) + 0.45 * (1.0 - smoothstep(0.0, 1.1, abs(edge - 7.5))) * b.g;
    col = mix(col, vec3(0.92) * (uHigh + uSunIs * 0.6 * s), clamp(foam, 0.0, 1.0) * 0.8);
    float a_ = clamp(0.35 + dep * 0.75 + foam, 0.0, 1.0);
    if (uPass < 0.5) return vec4(haze(col, p), a_);
    return answer(col, n, vec4(0.0, clamp(0.15 + vDeep / 40.0, 0.0, 1.0), 0.0, 0.0));
  }
  vec3 n = normalize(vNor);
  float steep = smoothstep(0.90, 0.70, n.z);
  vec2 h = relief(p.xy);
  vec2 e = vec2(relief(p.xy + vec2(1.2, 0.0)).x, relief(p.xy + vec2(0.0, 1.2)).x) - h.x;
  vec4 big = noise(p.xy * 0.0016 + 0.2), mid = noise(p.xy * 0.0075), fine = noise(p.xy * 0.05);
  float k = clamp((big.r - 0.5) * 2.4 + (mid.g - 0.5) * 1.2 + 0.5, 0.0, 1.0);
  vec3 skin = mix(uA, uB, k);
  if (uKind > 2.5) skin = mix(uA, uB, h.y);
  float r = pad(p.xy) + (mid.r - 0.5) * (uKind < 2.5 ? 0.16 : 0.0) + (fine.g - 0.5) * (uKind < 2.5 ? 0.07 : 0.0);
  float in_ = 1.0 - smoothstep(0.93, 0.98, r), rim = smoothstep(0.90, 0.95, r) * (1.0 - smoothstep(1.02, 1.08, r));
  if (uKind > 2.5) rim = smoothstep(0.945, 0.955, r) * (1.0 - smoothstep(0.985, 0.995, r));
  vec3 own = uPadIs * (uKind > 2.5 ? 0.90 + 0.2 * h.y : 0.88 + 0.24 * k);
  skin = mix(skin, own, in_ * (1.0 - steep)); skin = mix(skin, uEdge, rim * (1.0 - steep));
  float cut = uGrain.y * (1.0 - 0.55 * in_);
  skin *= 0.80 + 0.40 * mix(0.5, h.x, min(cut, 1.0)) ;
  skin *= 0.90 + 0.20 * fine.g;
  vec4 wx = noise(p.yz * 0.006), wy = noise(p.xz * 0.006);
  float wall = mix(wx.b * 0.6 + wx.g * 0.6, wy.b * 0.6 + wy.g * 0.6, step(abs(n.x), abs(n.y)));
  skin = mix(skin, uC * (0.55 + 0.75 * wall), steep);
  n = normalize(n + vec3(-e * cut * 1.6, 0.0) * (1.0 - steep) + vec3(wy.g - 0.5, (wx.r - 0.5) * 0.6, wx.g - 0.5) * steep * 1.3);
  float gloss = uKind > 4.5 ? 0.55 : (uKind > 3.5 ? 0.30 : 0.04);
  float g = 0.0; vec3 fire = vec3(0.0);
  if (uGlow.a > 0.0) {
    float gap = noise(p.xy * 0.0021 + (mid.rg - 0.5) * 0.05).a, open = uGlow.a * smoothstep(1.02, 1.30, r) * smoothstep(0.30, 0.75, big.g);
    g = (1.0 - smoothstep(open * 0.45, open, gap)) * step(0.004, open) * (1.0 - steep);
    fire = uGlow.rgb * mix(vec3(0.7, 0.35, 0.3), vec3(1.0, 1.35, 1.2), clamp(mid.b * 1.3 * (1.0 - gap / max(open, 0.01)) + 0.1, 0.0, 1.0)) * g + uGlow.rgb * 0.07 * (1.0 - steep) * step(0.004, open) * (1.0 - smoothstep(open, open * 2.6, gap));
    skin *= 1.0 - 0.5 * g;
  }
  vec3 col = lit(skin, n, p, gloss, 0.0);
  if (uKind > 4.5) {     // a polished floor holds a little of the room
    float w = 0.10 + 0.10 * h.x;
    col += lin(uSkyIs) * w * smoothstep(-260.0, 330.0, p.y);
  }
  return answer(col + fire, n, vec4(0.0, 0.0, 0.0, clamp(g, 0.0, 1.0)));
}
]] }

-- Everything that stands on it.  A corner carries its color and its own light,
-- how it leans, how it shines, and where on a leaf it is.
SRC.prop = { vertex = HEAD .. PLACE .. [[
attribute vec3 aNor;
attribute vec4 aCol;     // rgb, its own light
attribute vec4 aBit;     // leans, shines, across a leaf, along it (9: not a leaf)
uniform vec3 uAt, uSize;
uniform vec4 uTurn;      // cos, sin, lean x, lean y
varying vec4 vCol;
varying vec4 vBit;
varying vec3 vOwn;
vec4 position(mat4 tp, vec4 at) {
  vec3 p = at.xyz * uSize, n = aNor / uSize;
  p.xy += uTurn.zw * p.z;
  vNor = normalize(vec3(n.x * uTurn.x - n.y * uTurn.y, n.x * uTurn.y + n.y * uTurn.x, n.z));
  vCol = aCol; vBit = aBit; vOwn = p;
  return place(tp, uAt + vec3(p.x * uTurn.x - p.y * uTurn.y, p.x * uTurn.y + p.y * uTurn.x, p.z));
}
]], pixel = HEAD .. SHADE .. [[
varying vec4 vCol;
varying vec4 vBit;
varying vec3 vOwn;
uniform Image uLeaf;
uniform vec3 uTint, uTint2, uWash;   // leaves; and everything else
uniform vec3 uShone;
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  vec3 n = normalize(vNor), skin = vCol.rgb; float thin = 0.0;
  vec4 g = Texel(uNoise, vPos.xy * 0.004 + vPos.z * 0.0031);
  if (vBit.z < -0.5) {           // a blade or a painted thing: the tint, no cut-out
    skin *= mix(uTint, uTint2, clamp(g.r * 1.8 - 0.4, 0.0, 1.0)) * (0.86 + 0.28 * g.g); thin = min(vBit.x * 4.0, 1.0);
  } else if (vBit.z < 5.0) {
    vec4 l = Texel(uLeaf, vBit.zw);
    if (l.a < 0.5) discard;
    skin *= mix(uTint, uTint2, clamp(g.r * 1.8 - 0.4, 0.0, 1.0)) * (0.62 + 0.55 * l.r); thin = 1.0;
    n = normalize(n + vec3(l.gb - 0.5, 0.0) * 0.9);
  } else {
    vec3 w = abs(n); w /= w.x + w.y + w.z;
    vec4 a = Texel(uNoise, vOwn.yz * 0.013) * w.x + Texel(uNoise, vOwn.xz * 0.013) * w.y + Texel(uNoise, vOwn.xy * 0.013) * w.z;
    float rough = 1.0 - min(vBit.y * 1.6, 0.9);
    skin *= uWash * (1.0 + (a.g - 0.5) * 0.9 * rough + (a.b - 0.35) * 0.35 * rough);
    n = normalize(n + (a.rgb - 0.45) * 0.55 * rough);
    if (dot(n, uEye) < -0.3) n = -n;
  }
  float white = uSnow * smoothstep(0.35, 0.75, n.z + (g.g - 0.5) * 0.5);
  skin = mix(skin, vec3(0.93, 0.96, 1.0), white);
  vec3 col = lit(skin, n, vPos, vBit.y, thin) + lin(vCol.rgb) * uShone * vCol.a * (1.0 - white);
  return answer(col, n, vec4(vBit.x, 0.0, 0.0, min(vCol.a, 1.0)));
}
]] }

-- A square patch of blades, laid over the ground tile by tile.
SRC.grass = { vertex = HEAD .. PLACE .. PADS .. [[
attribute vec4 aRoot;    // where in the patch, which way it leans, how tall
attribute vec2 aAlong;   // which side, how far up
uniform vec3 uTile;      // corner x, y, size
uniform vec4 uCorner;    // the ground under its corners
uniform vec4 uBlade;     // tall, wide, how many are left out, on the pads
uniform float uFloor;    // none below this height
uniform float uRise;     // how proud the pads stand
varying vec2 vAlong;
varying float vPick;
vec4 position(mat4 tp, vec4 at) {
  vec2 q = aRoot.xy, w = uTile.xy + q * uTile.z;
  float z = mix(mix(uCorner.x, uCorner.y, q.x), mix(uCorner.z, uCorner.w, q.x), q.y);
  float r = pad(w) + (fract(aRoot.w * 13.7) - 0.5) * 0.12;
  float some = sin(w.x * 0.024 + 1.3 + 1.5 * sin(w.y * 0.019)) * sin(w.y * 0.029 + 1.4 * sin(w.x * 0.017 + 0.6)) + 0.45 * sin(w.x * 0.061 + 2.0 * sin(w.y * 0.047));
  float tall = uBlade.x * (0.55 + 0.75 * aRoot.w) * (0.80 + 0.30 * some);
  tall *= mix(uBlade.w, 1.0, smoothstep(1.02, 1.30, r));
  if (r > 0.92 && r < 1.05) tall *= 0.35;
  float thin = (some - uBlade.z) + (fract(aRoot.w * 7.31) - 0.5) * 1.1;   // it peters out
  tall *= smoothstep(-0.1, 0.9, thin);
  if (thin < 0.0 || z < uFloor) tall = 0.0;
  z += uRise * (1.0 - smoothstep(0.94, 1.06, pad(w)));
  float a = aRoot.z * 6.28318, u = aAlong.y;
  vec2 lean = vec2(cos(a), sin(a)) * tall * 0.42 * u * u;
  vec2 side = vec2(cos(a * 3.0) * 0.4 + 0.9, sin(a * 3.0) * 0.4) * uBlade.y * aAlong.x * (1.0 - u * u) * step(0.01, tall);
  vAlong = vec2(u, tall / max(uBlade.x, 0.01)); vPick = aRoot.w;
  vNor = normalize(vec3(cos(a) * 0.45, sin(a) * 0.45 - 0.25, 1.0));
  if (tall <= 0.0) { vPos = vec3(0.0); vDz = 0.0; return vec4(3.0, 3.0, 3.0, 1.0); }
  return place(tp, vec3(w + lean + side, z + tall * u * (1.0 - 0.12 * u)));
}
]], pixel = HEAD .. SHADE .. [[
varying vec2 vAlong;
varying float vPick;
uniform vec3 uRoot, uTip, uTip2;
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  float k = Texel(uNoise, vPos.xy * 0.0021).r;
  vec3 tip = mix(uTip, uTip2, clamp((k - 0.5) * 2.5 + vPick, 0.0, 1.0));
  vec3 skin = mix(uRoot, tip, smoothstep(0.0, 0.9, vAlong.x));
  vec3 n = normalize(vNor);
  vec3 col = lit(skin, n, vPos, 0.02, 0.8) * (0.55 + 0.45 * vAlong.x);
  return answer(col, vec3(0.0, 0.0, 1.0), vec4(vAlong.x * min(vAlong.y, 1.0), 0.0, 0.0, 0.0));
}
]] }

-- The sky, and hills too far off to be models.
SRC.sky = { pixel = HEAD .. [[
uniform Image uNoise;
uniform vec3 uTop, uSkyLow, uHill, uDisc;
uniform vec4 uHills;     // foot, how high, how rough, how many
uniform vec4 uDiscAt;    // x, y, size, 1 a sun 0 a moon
uniform vec4 uView;      // arena = pixel * xy + zw
uniform float uStars;
float hash(vec2 p) { vec3 q = fract(vec3(p.xyx) * 0.1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  if (uPass > 0.5 && uPass < 1.5) return vec4(0.0, 0.0, 1.0, 0.0);
  if (uPass > 1.5) return vec4(4.0, 0.0, 0.0, 1.0);
  vec2 p = sc * uView.xy + uView.zw;
  vec3 col = mix(uTop * uTop, uSkyLow * uSkyLow, smoothstep(-20.0, uHills.x + 6.0, p.y));
  float d = length(p - uDiscAt.xy);
  col += uDisc * exp(-d / (uDiscAt.z * 5.0)) * 0.35;
  col = mix(col, uDisc * 1.6, (1.0 - smoothstep(uDiscAt.z - 0.8, uDiscAt.z, d)) * step(0.5, uDiscAt.z));
  vec2 s = floor(p * 1.5); float h = hash(s);
  col += vec3(0.9, 0.95, 1.0) * step(0.9965, h) * uStars * (0.4 + 0.6 * fract(h * 7919.0));
  for (int i = 0; i < 4; i++) {
    float k = float(i); if (k >= uHills.w) break;
    float x = p.x * (0.00062 + k * 0.00022) + k * 0.37;
    float n = Texel(uNoise, vec2(x, 0.13 + k * 0.21)).r * 1.5 - 0.35 + (Texel(uNoise, vec2(x * 4.0, 0.7)).b - 0.4) * uHills.z;
    float top = uHills.x - uHills.y * (1.0 - k * 0.22) * n - 4.0 + k * 5.0;
    float on = smoothstep(top - 0.5, top + 0.5, p.y);
    vec3 hill = mix(uSkyLow * uSkyLow, uHill * uHill, 0.28 + k * 0.20);
    hill *= 0.92 + 0.22 * Texel(uNoise, p * vec2(0.004, 0.011) + k).g;
    col = mix(col, hill, on);
  }
  return vec4(col, 1.0);
}
]] }

-- One clump of leaves: a how solid, r how light, gb which way it faces.
SRC.leaf = { pixel = HEAD .. [[
float hash(float n) { return fract(sin(n * 78.233) * 43758.5453); }
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  vec2 p = uv * 2.0 - 1.0; vec4 o = vec4(0.0);
  for (int i = 0; i < 15; i++) {
    float k = float(i), a = hash(k + 1.0) * 6.283, r = sqrt(hash(k + 31.0)) * 0.60, b = a + (hash(k + 9.0) - 0.5) * 1.8;
    vec2 q = p - vec2(cos(a), sin(a)) * r; q = vec2(q.x * cos(b) + q.y * sin(b), -q.x * sin(b) + q.y * cos(b));
    float w = 0.155 * (1.0 - q.x * q.x / 0.12);
    if (abs(q.y) < w && abs(q.x) < 0.35) {
      float side = q.y > 0.0 ? 1.0 : -1.0;
      o = vec4(0.45 + 0.55 * hash(k + 77.0) + side * 0.10, 0.5 + 0.35 * cos(b + 1.57 * side), 0.5 + 0.35 * sin(b + 1.57 * side), 1.0);
    }
  }
  return o;
}
]] }

-- The scene's light brought down to a picture: the dark where things meet, a
-- glow round what is bright, and the color it is seen in.
SRC.develop = { pixel = HEAD .. [[
uniform Image uData, uHalo, uNoise;
uniform vec4 uView;
uniform vec2 uTexel;
uniform vec4 uGrade;     // exposure, glow, how rich, how dark the corners
uniform vec3 uShade;
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  vec3 col = Texel(t, uv).rgb;
  vec4 me = Texel(uData, uv);
  vec2 px = sc * uView.xy + uView.zw;
  float occ = 0.0;
  // How high this pixel's thing stands, kept beside the color for the marks.
  float w0 = 1.0 + me.x * 1000.0 / uCam.z, high = me.x < 3.0 ? (uCam.y - px.y) * w0 * uCos - me.x * 1000.0 * uCam.w : 90.0;
  if (me.x < 3.0) {
    float w = 1.0 + me.x * 1000.0 / uCam.z;
    vec3 p = vec3((px.x - uCam.x) * w, (uCam.y - px.y) * w, me.x * 1000.0);
    vec3 n = vec3(me.yz, 0.0); n.z = -sqrt(max(0.0, 1.0 - dot(n.xy, n.xy)));
    float a = Texel(uNoise, sc * 0.0171).g * 50.0;
    for (int i = 0; i < 20; i++) {
      float r = (float(i) + 0.7) / 20.0, s = a + float(i) * 2.39996;
      vec2 o = vec2(cos(s), sin(s)) * r * 17.0 / w;
      vec4 d = Texel(uData, uv + o / uView.xy * uTexel);
      if (d.x < 3.0) {
        float w2 = 1.0 + d.x * 1000.0 / uCam.z; vec2 q = px + o;
        vec3 v = vec3((q.x - uCam.x) * w2, (uCam.y - q.y) * w2, d.x * 1000.0) - p;
        float l = length(v) + 0.01;
        occ += max(dot(n, v / l) - 0.12, 0.0) * (1.0 - smoothstep(14.0, 36.0, l));
      }
    }
    occ = clamp(occ / 20.0 * 2.6, 0.0, 0.85);
  }
  col *= mix(vec3(1.0), uShade, occ);
  col = (col + Texel(uHalo, uv).rgb * uGrade.y) * uGrade.x;
  float l = dot(col, vec3(0.3, 0.6, 0.1)); col = max(mix(vec3(l), col, uGrade.z), 0.0);
  float top = max(col.r, max(col.g, col.b));
  col = mix(col, vec3(top), 0.40 * smoothstep(2.0, 9.0, top));       // what is far too bright goes to white, not to a pure color
  col = col * (1.0 + col * 0.10) / (1.0 + col * 0.55);
  vec2 v = (px - vec2(320.0, 170.0)) / vec2(420.0, 270.0);
  col *= 1.0 - uGrade.w * smoothstep(0.45, 1.25, dot(v, v));
  col = sqrt(col) + (Texel(uNoise, sc * 0.013).g - 0.5) * 0.008;
  return vec4(clamp(col, 0.0, 1.0), clamp((high + 8.0) / 64.0, 0.0, 1.0));
}
]] }

SRC.soft = { pixel = HEAD .. [[
uniform vec2 uStep;
uniform float uOver;
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  vec3 s = vec3(0.0); float w = 0.0;
  for (int i = -6; i <= 6; i++) {
    float k = float(i), g = exp(-k * k / 14.0);
    s += max(Texel(t, uv + uStep * k).rgb - uOver, vec3(0.0)) * g; w += g;
  }
  return vec4(min(s / w, vec3(8.0)), 1.0);
}
]] }

-- Every frame: the two pictures, alive.
SRC.live = { pixel = HEAD .. [[
uniform Image uIs, uNoise;
uniform vec4 uView;
uniform vec2 uTexel;     // one arena pixel, in the picture
uniform float uNow;
uniform vec4 uAir;       // wind, clouds, their shadows, light on the sea bed
uniform vec4 uBeams;     // rgb, how strong
uniform vec3 uCloud, uGlint;
uniform float uBeat;
uniform vec4 uHits[4];   // blows: where, how far the wave has run, how strong
]] .. Marks.LAND .. [[
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  vec2 px = uv / uTexel + uView.zw;
  vec4 is = Texel(uIs, uv);
  float sy = px.y - uCam.y, gy = -sy / max(uCam.w + sy * uCos / uCam.z, 0.10);
  vec2 g = vec2((px.x - uCam.x) * (1.0 + gy * uCos / uCam.z), gy);
  vec2 off = vec2(0.0);
  float gust = Texel(uNoise, g * 0.0011 - vec2(uNow * 0.035, uNow * 0.012)).r;
  off.x += is.r * uAir.x * (sin(uNow * 1.9 + g.x * 0.021 + g.y * 0.013) * 0.6 + (gust - 0.45) * 5.0 + sin(uNow * 4.7 + g.x * 0.11) * 0.25);
  vec4 r1 = vec4(0.5), r2 = vec4(0.5);
  if (is.g > 0.01) {
    r1 = Texel(uNoise, g * vec2(0.0042, 0.0085) + vec2(uNow * 0.012, -uNow * 0.021));
    r2 = Texel(uNoise, g * vec2(0.0095, 0.019) + vec2(-uNow * 0.017, -uNow * 0.013) + 0.4);
    off += (vec2(r1.r + r2.g, r1.g + r2.r) - 1.0) * vec2(9.0, 5.0) * min(is.g * 2.0, 1.0);
  }
  if (uAir.w > 0.0) off += vec2(sin(px.y * 0.045 + uNow * 1.1), cos(px.x * 0.031 + uNow * 0.9)) * 0.7;
  // A wave runs out from a blow: the grass bows before it, the water rises.
  float swell = 0.0;
  for (int i = 0; i < 4; i++) {
    if (uHits[i].w > 0.0) {
      vec2 v = g - uHits[i].xy; float d = length(v) + 0.01, k = (d - uHits[i].z) / 26.0;
      float wave = exp(-k * k) * uHits[i].w;
      off.x -= v.x / d * is.r * wave * 9.0; off.y += v.y / d * is.r * wave * 4.0;
      float ring = sin((d - uHits[i].z) * 0.30) * exp(-k * k * 0.35) * uHits[i].w * smoothstep(0.02, 0.2, is.g);
      off += vec2(-v.x, v.y * 0.6) / d * ring * 4.0; swell += ring;
    }
  }
  float z = Texel(t, uv).a * 64.0 - 8.0;
  vec2 ground = root(px, is.g > 0.01 ? 0.0 : z);
  float here = is.b > 0.5 ? 0.0 : marked(ground, z), frozen = 0.0;
  if (here > 0.0) {
    frozen = smoothstep(0.35, 0.6, iceAt(ground)) * here;
    off *= 1.0 - max(frozen, marksAt(ground).g * step(is.g, 0.01));
  }
  vec2 at = uv + off * uTexel;
  // What leans or runs must not drag in what stands still beside it.
  if (is.g > 0.01 && Texel(uIs, at).g < 0.01) at = uv;
  vec3 col = Texel(t, at).rgb;
  if (is.g > 0.01 && frozen < 0.99) {
    vec3 still = col;
    float s = pow(clamp(r1.g * r2.r * 2.3 - 0.16, 0.0, 1.0), 9.0) * 2.0;
    float line = smoothstep(0.86, 1.0, sin(is.g * 38.0 + uNow * 1.3 + r1.r * 6.0)) * (1.0 - smoothstep(0.16, 0.42, is.g));
    s *= smoothstep(0.52, 0.66, Texel(uNoise, g * vec2(0.021, 0.055) + vec2(uNow * 0.03, uNow * 0.02)).g);
    s *= 0.25 + 0.75 * smoothstep(420.0, 60.0, gy);
    col += uGlint * (min(s, 0.8) + line * 0.30 * r2.g);
    col *= 0.94 + 0.12 * r1.r;
    col += uGlint * max(swell, 0.0) * 0.22; col *= 1.0 + min(swell, 0.0) * 0.18;
    col = mix(col, still, frozen);
  }
  if (is.b > 0.01 && uAir.y > 0.0) {
    vec2 s = vec2((px.x - 320.0) / (1.0 + (90.0 - px.y) * 0.004), px.y * 2.6) * 0.0022;
    float n = Texel(uNoise, s + vec2(uNow * 0.0021, 0.0)).r * 0.72 + Texel(uNoise, s * 2.7 + vec2(uNow * 0.0035, 0.2)).g * 0.38;
    float k = smoothstep(0.60 - uAir.y * 0.14, 0.78 - uAir.y * 0.10, n);
    float under = Texel(uNoise, s + vec2(uNow * 0.0021, 0.028)).r;
    col = mix(col, uCloud * (0.84 + 0.30 * clamp((n - under) * 3.0 + 0.5, 0.0, 1.0)), k * is.b * 0.85 * smoothstep(74.0, 30.0, px.y));
  }
  if (here > 0.0) col = land(col, ground, at, here, smoothstep(0.0, 0.05, is.g), uNow);
  float on = 1.0 - is.b;
  if (uAir.z > 0.0) col *= 1.0 - uAir.z * on * smoothstep(0.50, 0.66, Texel(uNoise, g * vec2(0.00055, 0.0007) + vec2(uNow * 0.006, uNow * 0.002)).r);
  if (uAir.w > 0.0) {
    vec4 w = Texel(uNoise, g * 0.0036 + uNow * 0.011);
    vec2 q = g * 0.0036 + (w.rg - 0.5) * 0.16;
    float a = Texel(uNoise, q + uNow * vec2(0.013, 0.009)).a, b = Texel(uNoise, q * 1.31 + uNow * vec2(-0.011, 0.012) + 0.5).a;
    float net = pow(1.0 - a, 5.0) * 0.55 + pow(1.0 - b, 5.0) * 0.45;
    col += uGlint * net * net * 1.6 * uAir.w * on * smoothstep(0.30, 0.62, Texel(uNoise, g * 0.0013 - uNow * 0.008).r) * smoothstep(520.0, 60.0, gy);
  }
  if (uBeams.a > 0.0) {
    float x = px.x + px.y * 0.55, k = Texel(uNoise, vec2(x * 0.0021 + uNow * 0.0016, 0.35)).r * Texel(uNoise, vec2(x * 0.0052 - uNow * 0.0023, 0.8)).g;
    col += uBeams.rgb * smoothstep(0.20, 0.42, k) * uBeams.a * smoothstep(330.0, 20.0, px.y);
  }
  float f = is.a * (0.05 * sin(uNow * 2.3 + px.x * 0.05) + 0.04 * sin(uNow * 5.9 + px.y * 0.09 + px.x * 0.02));
  col *= 1.0 + f * uBeat;
  return vec4(col, 1.0);
}
]] }

-- The same without any of it moving, for a machine that is short of time.
SRC.still = { pixel = HEAD .. [[
uniform Image uIs, uNoise;
uniform vec4 uView;
uniform vec2 uTexel;
]] .. Marks.LAND .. [[
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  vec4 col = Texel(t, uv), is = Texel(uIs, uv);
  float z = col.a * 64.0 - 8.0;
  vec2 g = root(uv / uTexel + uView.zw, is.g > 0.01 ? 0.0 : z);
  float here = is.b > 0.5 ? 0.0 : marked(g, z);
  if (here > 0.0) col.rgb = land(col.rgb, g, uv, here, smoothstep(0.0, 0.05, is.g), 0.0);
  return vec4(col.rgb, 1.0);
}
]] }

-- What hangs in the air: a function of the clock, as the moves' particles are.
SRC.motes = { vertex = HEAD .. [[
attribute vec4 aSeed;
uniform float uNow;
uniform vec4 uRun;       // drift x, fall, sway, size
varying vec2 vAt;
varying float vDim;
varying float vSpin;
vec4 position(mat4 tp, vec4 at) {
  float z = 0.45 + aSeed.z * 0.9;
  vec2 p = vec2(fract(aSeed.x + uNow * uRun.x * z / 640.0), fract(aSeed.y + uNow * uRun.y * z / 360.0));
  vDim = smoothstep(0.0, 0.10, p.y) * smoothstep(1.0, 0.85, p.y) * smoothstep(0.0, 0.05, p.x) * smoothstep(1.0, 0.95, p.x);
  vDim *= 0.55 + 0.45 * sin(uNow * (0.8 + aSeed.w * 1.9) + aSeed.x * 40.0);
  vec2 q = p * vec2(660.0, 300.0) - vec2(10.0, 6.0);
  q += vec2(sin(uNow * (0.5 + aSeed.w) + aSeed.y * 30.0), cos(uNow * (0.4 + aSeed.x) + aSeed.z * 30.0) * 0.6) * uRun.z;
  vSpin = uNow * (1.0 + aSeed.w * 2.0) + aSeed.x * 20.0; vAt = at.xy;
  float a = vSpin * 0.6; vec2 o = vec2(at.x * cos(a) - at.y * sin(a), at.x * sin(a) + at.y * cos(a));
  return tp * vec4(q + o * uRun.w * z, 0.0, 1.0);
}
]], pixel = HEAD .. [[
varying vec2 vAt;
varying float vDim;
varying float vSpin;
uniform vec4 uIs;        // rgb; a 1 hides, 0 is light
uniform float uShape;
vec4 effect(vec4 c, Image t, vec2 uv, vec2 sc) {
  float d = length(vAt), m;
  if (uShape < 0.5) { m = max(0.0, 1.0 - d); m = m * m * (0.4 + 2.2 * m * m); }           // a speck of light
  else if (uShape < 1.5) { vec2 p = vAt; p.y /= max(0.25, abs(cos(vSpin))); m = 1.0 - smoothstep(0.30, 0.42, abs(p.y) + p.x * p.x * 0.42); }   // a leaf
  else if (uShape < 2.5) m = 1.0 - smoothstep(0.35, 0.95, d);                              // a flake
  else m = smoothstep(0.62, 0.80, d) * (1.0 - smoothstep(0.88, 1.0, d)) + 0.8 * (1.0 - smoothstep(0.10, 0.22, length(vAt - vec2(-0.35, -0.35))));   // a bubble
  m *= vDim; return vec4(uIs.rgb * m, m * uIs.a);
}
]] }

-- ------- the graphics card's things

local G
local made, broken
local shaders, known, mesh, tex = {}, {}, {}, {}
M.fault = nil

local function send(name, what, ...)
  local k = known[name]
  if k[what] == nil then k[what] = shaders[name]:hasUniform(what) and true or false end
  if k[what] then shaders[name]:send(what, ...) end
end

-- ------- shapes
--
-- A corner is { x, y, z, nx, ny, nz, r, g, b, glow, leans, shines, leaf u, v }.

local Shape = {}
M.Shape = Shape

local function corner(t, x, y, z, nx, ny, nz, c, o, u, v)
  t[#t + 1] = { x, y, z, nx, ny, nz, c[1], c[2], c[3], c[4] or 0, o and o.lean or 0, o and o.shine or 0.05, u or 9, v or 9 }
end

function Shape.tri(t, a, b, c, col, o)
  local ux, uy, uz, vx, vy, vz = b[1] - a[1], b[2] - a[2], b[3] - a[3], c[1] - a[1], c[2] - a[2], c[3] - a[3]
  local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
  local l = sqrt(nx * nx + ny * ny + nz * nz)
  if l < 1e-9 then return end
  for _, p in ipairs({ a, b, c }) do corner(t, p[1], p[2], p[3], nx / l, ny / l, nz / l, col, o) end
end

function Shape.quad(t, a, b, c, d, col, o) Shape.tri(t, a, b, c, col, o); Shape.tri(t, a, c, d, col, o) end

function Shape.box(t, x0, y0, z0, x1, y1, z1, col, o)
  local function p(i, j, k) return { i > 0 and x1 or x0, j > 0 and y1 or y0, k > 0 and z1 or z0 } end
  Shape.quad(t, p(0, 0, 0), p(1, 0, 0), p(1, 0, 1), p(0, 0, 1), col, o)
  Shape.quad(t, p(1, 1, 0), p(0, 1, 0), p(0, 1, 1), p(1, 1, 1), col, o)
  Shape.quad(t, p(1, 0, 0), p(1, 1, 0), p(1, 1, 1), p(1, 0, 1), col, o)
  Shape.quad(t, p(0, 1, 0), p(0, 0, 0), p(0, 0, 1), p(0, 1, 1), col, o)
  Shape.quad(t, p(0, 0, 1), p(1, 0, 1), p(1, 1, 1), p(0, 1, 1), col, o)
end

-- A turned post along a line: rings of { x, y, z, radius }.
function Shape.tube(t, sides, rings, col, o)
  local function at(i, j)
    local r, a = rings[j], i / sides * 2 * pi
    return { r[1] + cos(a) * r[4], r[2] + sin(a) * r[4], r[3] }, cos(a), sin(a)
  end
  for j = 1, #rings - 1 do
    local slope = (rings[j][4] - rings[j + 1][4]) / max(0.01, math.abs(rings[j + 1][3] - rings[j][3]))
    for i = 0, sides - 1 do
      local a, ax, ay = at(i, j)
      local b, bx, by = at(i + 1, j)
      local c = at(i + 1, j + 1)
      local d = at(i, j + 1)
      local l = sqrt(1 + slope * slope)
      local z = slope / l
      for _, q in ipairs({ { a, ax, ay }, { b, bx, by }, { c, bx, by }, { a, ax, ay }, { c, bx, by }, { d, ax, ay } }) do
        corner(t, q[1][1], q[1][2], q[1][3], q[2] / l, q[3] / l, z, col, o)
      end
    end
  end
  local top = rings[#rings]
  if top[4] > 0.3 then
    for i = 0, sides - 1 do Shape.tri(t, (at(i, #rings)), (at(i + 1, #rings)), { top[1], top[2], top[3] }, col, o) end
  end
end

local function chance(i, salt) return (sin(i * 127.1 + salt * 311.7) * 43758.5453) % 1 end
Shape.chance = chance

local ICO, FACE
do
  local p = (1 + sqrt(5)) / 2
  ICO = { { -1, p, 0 }, { 1, p, 0 }, { -1, -p, 0 }, { 1, -p, 0 }, { 0, -1, p }, { 0, 1, p }, { 0, -1, -p }, { 0, 1, -p },
    { p, 0, -1 }, { p, 0, 1 }, { -p, 0, -1 }, { -p, 0, 1 } }
  FACE = { { 1, 12, 6 }, { 1, 6, 2 }, { 1, 2, 8 }, { 1, 8, 11 }, { 1, 11, 12 }, { 2, 6, 10 }, { 6, 12, 5 }, { 12, 11, 3 },
    { 11, 8, 7 }, { 8, 2, 9 }, { 4, 10, 5 }, { 4, 5, 3 }, { 4, 3, 7 }, { 4, 7, 9 }, { 4, 9, 10 }, { 5, 10, 6 }, { 3, 5, 12 },
    { 7, 3, 11 }, { 9, 7, 8 }, { 10, 9, 2 } }
end

-- A stone: a ball knocked about, its faces left flat.
function Shape.stone(t, x, y, z, sx, sy, sz, seed, col, o)
  local v, f = {}, FACE
  for i, p in ipairs(ICO) do v[i] = p end
  for _ = 1, 2 do
    local seen, out = {}, {}
    local function mid(a, b)
      local k = min(a, b) * 4096 + max(a, b)
      if not seen[k] then
        v[#v + 1] = { (v[a][1] + v[b][1]) / 2, (v[a][2] + v[b][2]) / 2, (v[a][3] + v[b][3]) / 2 }
        seen[k] = #v
      end
      return seen[k]
    end
    for _, q in ipairs(f) do
      local a, b, c = mid(q[1], q[2]), mid(q[2], q[3]), mid(q[3], q[1])
      out[#out + 1] = { q[1], a, c }; out[#out + 1] = { q[2], b, a }; out[#out + 1] = { q[3], c, b }; out[#out + 1] = { a, b, c }
    end
    f = out
  end
  local w = {}
  for i, p in ipairs(v) do
    local l = sqrt(p[1] ^ 2 + p[2] ^ 2 + p[3] ^ 2)
    local a, b, c = p[1] / l, p[2] / l, p[3] / l
    local k = 0.86 + 0.16 * sin(a * 3.1 + seed * 7) * cos(b * 2.7 + seed * 3) + 0.10 * sin(c * 5.3 + a * 4.1 + seed) + (chance(i, seed) - 0.5) * 0.13
    -- Cut a few flat faces into it.
    for q = 1, 5 do
      local e, g = chance(q, seed + 2) * 2 * pi, chance(q, seed + 5) * 1.6 - 0.4
      local d = a * cos(e) * cos(g) + b * sin(e) * cos(g) + c * sin(g)
      if d * k > 0.74 then k = 0.74 / d end
    end
    w[i] = { x + a * k * sx, y + b * k * sy, z + c * k * sz }
  end
  for _, q in ipairs(f) do Shape.tri(t, w[q[1]], w[q[2]], w[q[3]], col, o) end
end

-- Leaves over a ball: cards facing every way, lit as the ball is.
function Shape.leaves(t, n, x, y, z, rx, ry, rz, size, col, o)
  for i = 1, n do
    local k = (i - 0.5) / n
    local up, a = 1 - 1.75 * k, i * 2.39996
    local s = sqrt(max(0, 1 - up * up))
    local nx, ny, nz = cos(a) * s, sin(a) * s, up
    local j = 0.80 + chance(i, x + z) * 0.28
    local px, py, pz = x + nx * rx * j, y + ny * ry * j, z + nz * rz * j
    local w = size * (0.75 + chance(i, 3) * 0.6)
    -- Turned mostly to the viewer, some way towards how the ball faces.
    local fx, fy, fz = nx * 0.7, ny * 0.5 - 0.75, nz * 0.7 + 0.45
    local l = sqrt(fx * fx + fy * fy + fz * fz); fx, fy, fz = fx / l, fy / l, fz / l
    local ax, ay = -fy, fx
    l = sqrt(ax * ax + ay * ay) + 1e-6; ax, ay = ax / l, ay / l
    local bx, by, bz = -fz * ay, fz * ax, fx * ay - fy * ax
    local spin = chance(i, 11) * 2 * pi
    local ca, sa = cos(spin) * w, sin(spin) * w
    local shade = 0.72 + 0.34 * (nz * 0.5 + 0.5)
    local c = { col[1] * shade, col[2] * shade, col[3] * shade }
    local q = {}
    for m, e in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
      local u, v = e[1] * ca - e[2] * sa, e[1] * sa + e[2] * ca
      q[m] = { px + ax * u + bx * v, py + ay * u + by * v, pz + bz * v, (e[1] + 1) / 2, (e[2] + 1) / 2 }
    end
    for _, m in ipairs({ 1, 2, 3, 1, 3, 4 }) do
      local p = q[m]
      corner(t, p[1], p[2], p[3], nx * 0.85, ny * 0.85 - 0.1, nz * 0.85 + 0.25, c, o, p[4], p[5])
    end
  end
end

-- A flat strip bent along f(v) -> x, y, z, half width across (ax, ay).
function Shape.strip(t, steps, ax, ay, f, col, o)
  for i = 0, steps - 1 do
    local a, b = { f(i / steps) }, { f((i + 1) / steps) }
    Shape.quad(t, { a[1] - ax * a[4], a[2] - ay * a[4], a[3] }, { a[1] + ax * a[4], a[2] + ay * a[4], a[3] },
      { b[1] + ax * b[4], b[2] + ay * b[4], b[3] }, { b[1] - ax * b[4], b[2] - ay * b[4], b[3] }, col, o)
  end
end

local PROP_FORMAT = { { "VertexPosition", "float", 3 }, { "aNor", "float", 3 }, { "aCol", "float", 4 }, { "aBit", "float", 4 } }
local GROUND_FORMAT = { { "VertexPosition", "float", 3 }, { "aNor", "float", 3 }, { "aDeep", "float", 1 } }

local BLADES = 1100
local function patch(gfx)
  local v = {}
  for i = 1, BLADES do
    local a, b, c, d = chance(i, 1), chance(i, 2), chance(i, 3), chance(i, 4)
    for _, q in ipairs({ { -1, 0 }, { 1, 0 }, { 1, 0.5 }, { -1, 0 }, { 1, 0.5 }, { -1, 0.5 }, { -1, 0.5 }, { 1, 0.5 }, { 0, 1 } }) do
      v[#v + 1] = { 0, 0, a, b, c, d, q[1], q[2] }
    end
  end
  return gfx.newMesh({ { "VertexPosition", "float", 2 }, { "aRoot", "float", 4 }, { "aAlong", "float", 2 } }, v, "triangles", "static")
end

local function page(w, h, format, extra)
  local s = { format = format, dpiscale = 1 }
  for k, v in pairs(extra or {}) do s[k] = v end
  local c = G.newCanvas(max(1, floor(w)), max(1, floor(h)), s)
  c:setFilter("linear", "linear"); c:setWrap("clamp", "clamp")
  return c
end

-- Moves mark the ground, and nothing of the battle hangs on it: a machine that
-- cannot make the marks keeps the place without them.  `unmarked` says why.
M.unmarked = nil
local function spare(s, why)
  Marks.clear(s)
  if M.unmarked then return end
  M.unmarked = tostring(why)
  if mod.log then
    mod.log:warn("moves cannot mark the battle terrain here (%s); the terrain itself is unchanged, and updating the graphics driver may bring the marks back", M.unmarked)
  end
end

local function build(gfx)
  G = gfx
  M.unmarked = nil
  for name, src in pairs(SRC) do
    local sh
    local function compile(pixel) if src.vertex then return gfx.newShader(pixel, src.vertex) end return gfx.newShader(pixel) end
    local from, to = src.pixel:find(Marks.LAND, 1, true)
    if from then
      local ok, got = pcall(compile, src.pixel)
      if ok then sh = got else
        sh = compile(src.pixel:sub(1, from - 1) .. Marks.BARE .. src.pixel:sub(to + 1))
        spare(nil, got)
      end
    else sh = compile(src.pixel) end
    if type(sh) ~= "userdata" then error("no shaders here", 0) end
    shaders[name], known[name] = sh, {}
  end
  local noise = gfx.newShader(Stage.NOISE)
  mesh.page = gfx.newMesh({ { 0, 0, 0, 0 }, { 1, 0, 1, 0 }, { 1, 1, 1, 1 }, { 0, 1, 0, 1 } }, "fan", "static")
  local function bake(name, sh, wide)
    local c = page(wide, wide, "rgba8")
    gfx.setCanvas(c); gfx.clear(0, 0, 0, 0); gfx.setBlendMode("replace", "premultiplied"); gfx.setShader(sh)
    gfx.draw(mesh.page, 0, 0, 0, wide, wide)
    tex[name] = c
    return c
  end
  bake("noise", noise, 256):setWrap("repeat", "repeat")
  bake("leaf", shaders.leaf, 128)
  mesh.grass = patch(gfx)
  local ok, why = pcall(Marks.build, gfx, tex.noise)
  if not ok then spare(nil, why) end
  local motes = {}
  for i = 1, 90 do
    for _, q in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, -1 }, { 1, 1 }, { -1, 1 } }) do
      motes[#motes + 1] = { q[1], q[2], chance(i, 5), chance(i, 6), chance(i, 7), chance(i, 8) }
    end
  end
  mesh.motes = gfx.newMesh({ { "VertexPosition", "float", 2 }, { "aSeed", "float", 4 } }, motes, "triangles", "static")
end

function M.ready(gfx)
  if made and G == gfx then return true end
  if broken then return false end
  local ok, why = pcall(Stage.supported, gfx, { "rgba16f" })
  if ok and why == true then
    ok, why = pcall(gfx.push, "all")
    if ok then
      ok, why = pcall(function() gfx.reset(); build(gfx) end)
      gfx.pop()
    end
  else
    ok, why = false, "no shaders or half-float canvases"
  end
  if not ok then M.off(why); return false end
  made = true
  return true
end

function M.off(why) broken, made, M.fault = true, nil, tostring(why) end

-- ------- drawing a place once

-- The two sides' ground, as places in the world: middle and radii.  Under
-- Battlefield's monster columns (x 220 and 418), and deep enough that one,
-- two or three rows of feet all stand on it.
M.PADS = (function()
  local pads = {}
  for i, x in ipairs({ 220, 418 }) do
    local _, near = Stage.ground(x, 215)
    local _, far = Stage.ground(x, 99)
    local gx = Stage.ground(x, 160)
    pads[i] = { gx, (near + far) / 2, 96, (far - near) / 2 }
  end
  return pads
end)()

function M.padAt(x, y)
  local best = 1e9
  for _, p in ipairs(M.PADS) do best = min(best, sqrt(((x - p[1]) / p[3]) ^ 2 + ((y - p[2]) / p[4]) ^ 2)) end
  return best
end

local GX, GY, X0, X1, Y0, Y1 = 92, 84, -780, 780, -330, 1000

local function groundMesh(height, level)
  -- Finer near the arena than far off.
  local xs, ys, h = {}, {}, {}
  for i = 0, GX do local u = i / GX * 2 - 1; xs[i] = (u * 0.62 + u * u * u * 0.38) * X1 end
  for j = 0, GY do local v = j / GY; ys[j] = Y0 + (v * 0.6 + v * v * 0.4) * (Y1 - Y0) end
  for i = 0, GX do h[i] = {}; for j = 0, GY do h[i][j] = height(xs[i], ys[j]) end end
  local v, map = {}, {}
  for j = 0, GY do
    for i = 0, GX do
      local a, b, c, d = max(0, i - 1), min(GX, i + 1), max(0, j - 1), min(GY, j + 1)
      local nx, ny = -(h[b][j] - h[a][j]) / (xs[b] - xs[a]), -(h[i][d] - h[i][c]) / (ys[d] - ys[c])
      local l = sqrt(nx * nx + ny * ny + 1)
      v[#v + 1] = { xs[i], ys[j], h[i][j], nx / l, ny / l, 1 / l, level and level - h[i][j] or -1 }
    end
  end
  for j = 0, GY - 1 do
    for i = 0, GX - 1 do
      local a = j * (GX + 1) + i + 1
      local n = #map
      map[n + 1], map[n + 2], map[n + 3], map[n + 4], map[n + 5], map[n + 6] = a, a + 1, a + GX + 2, a, a + GX + 2, a + GX + 1
    end
  end
  local m = G.newMesh(GROUND_FORMAT, v, "triangles", "static")
  m:setVertexMap(map)
  return m
end

local function unit(v) local l = sqrt(v[1] ^ 2 + v[2] ^ 2 + v[3] ^ 2); return { v[1] / l, v[2] / l, v[3] / l } end
local function cross(a, b) return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] } end
local function full(c, a) return { c[1], c[2], c[3], c[4] or a or 0 } end

local SUN_WIDE = 620

local function paint(s, k)
  local wide, tall = floor((Stage.WIDE + M.PAD * 2) * k), floor((Stage.TALL + M.PAD * 2) * k)
  local ground = groundMesh(s.height, s.water and s.water.level)
  local sun = unit(s.sun.dir)
  local u = unit(cross({ 0, 0, 1 }, sun))
  local v = cross(sun, u)
  local across = 2048
  local mid = { 0 * u[1] + 170 * u[2], 0 * v[1] + 170 * v[2] }
  local view = { 1 / k, 1 / k, -M.PAD, -M.PAD }
  for name in pairs(shaders) do
    send(name, "uCam", { Stage.CX, Stage.CY, Stage.DIST, Stage.SIN }); send(name, "uCos", Stage.COS)
    send(name, "uBend", { M.BEND_FROM, s.inside and 0 or M.BEND })
    send(name, "uSun", sun); send(name, "uSunU", u); send(name, "uSunV", v)
    send(name, "uSunBox", { mid[1], mid[2], SUN_WIDE, across })
    send(name, "uNoise", tex.noise); send(name, "uLeaf", tex.leaf); send(name, "uView", view)
    send(name, "uEye", { 0, -Stage.COS, Stage.SIN })
    send(name, "uSunIs", s.sun.is); send(name, "uHigh", s.high); send(name, "uLow", s.low)
    send(name, "uFog", full(s.fog)); send(name, "uFogAt", { s.fogFrom or 260, s.mist or 0 })
    send(name, "uPads", unpack(M.PADS)); send(name, "uSnow", s.snow or 0); send(name, "uShone", s.shone or { 2.2, 2.2, 2.2 })
    local at, is = {}, {}
    for i = 1, 4 do
      local l = s.lamps and s.lamps[i]
      at[i] = l and { l[1], l[2], l[3], l[4] } or { 0, 0, 0, 1 }
      is[i] = l and { l[5], l[6], l[7], 1 } or { 0, 0, 0, 0 }
    end
    send(name, "uLampAt", unpack(at)); send(name, "uLampIs", unpack(is))
  end

  local bald = false          -- leave the grass out
  local function solid(pass)
    for _, name in ipairs({ "ground", "prop", "grass" }) do send(name, "uPass", pass) end
    local n = "ground"
    G.setShader(shaders[n])
    local e = s.ground
    send(n, "uWater", 0); send(n, "uKind", e.kind); send(n, "uA", e.a); send(n, "uB", e.b); send(n, "uC", e.steep or e.b)
    send(n, "uPadIs", e.pad or e.a); send(n, "uEdge", e.edge or e.b); send(n, "uGrain", e.grain or { 30, 0.6 })
    send(n, "uGlow", full(e.glow or { 0, 0, 0, 0 })); send(n, "uSkyIs", s.sky.low)
    G.draw(ground)
    G.setShader(shaders.prop)
    for _, p in ipairs(s.props) do
      local m = M.model(p.name)
      if m then
        local a, z = p.yaw or 0, type(p.size) == "table" and p.size or { p.size, p.size, p.size }
        send("prop", "uAt", { p[1], p[2], p[3] or s.height(p[1], p[2]) }); send("prop", "uSize", z)
        send("prop", "uTurn", { cos(a), sin(a), p.lean or 0, p.lean2 or 0 })
        send("prop", "uTint", p.tint or s.tint or { 1, 1, 1 }); send("prop", "uTint2", p.tint2 or s.tint2 or p.tint or s.tint or { 1, 1, 1 })
        send("prop", "uWash", p.wash or s.wash or { 1, 1, 1 })
        G.draw(m)
      end
    end
    local b = s.grass
    if b and pass < 2.5 and not bald then
      n = "grass"
      G.setShader(shaders[n])
      send(n, "uBlade", { b.tall, b.wide or 1.1, b.sparse or -2, b.pads or 0.3 }); send(n, "uFloor", b.floor or -1e4); send(n, "uRise", s.rise or 0)
      send(n, "uRoot", b.root); send(n, "uTip", b.tip); send(n, "uTip2", b.tip2 or b.tip)
      local size = b.tile or 58
      for y = -260, 470, size do
        local half = 330 * (1 + y * Stage.COS / Stage.DIST) + size
        for x = -math.ceil(half / size) * size, half, size do
          local h = s.lie or s.height
          send(n, "uTile", { x, y, size })
          send(n, "uCorner", { h(x, y), h(x + size, y), h(x, y + size), h(x + size, y + size) })
          G.draw(mesh.grass)
        end
      end
    end
  end
  local function water(pass)
    if not s.water then return end
    G.setShader(shaders.ground)
    send("ground", "uPass", pass); send("ground", "uWater", 1); send("ground", "uLevel", s.water.level)
    send("ground", "uDeepIs", s.water.deep); send("ground", "uShoalIs", s.water.shoal)
    G.draw(ground)
  end
  local function sky(pass)
    if s.inside then return end
    local n = "sky"
    G.setShader(shaders[n])
    local e = s.sky
    send(n, "uPass", pass); send(n, "uTop", e.top); send(n, "uSkyLow", e.low); send(n, "uHill", e.hill or e.low)
    send(n, "uHills", e.hills or { 74, 0, 0, 0 }); send(n, "uDisc", e.disc or { 0, 0, 0 }); send(n, "uDiscAt", e.discAt or { 0, -200, 0, 0 })
    send(n, "uStars", e.stars or 0)
    G.setDepthMode(); G.push(); G.origin(); G.draw(mesh.page, 0, 0, 0, wide, tall); G.pop()
    G.setDepthMode("lequal", true)
  end
  local function lens() G.origin(); G.scale(k, k); G.translate(M.PAD, M.PAD) end

  local trash = {}
  local function temp(...) local c = page(...); trash[#trash + 1] = c; return c end
  local ok, why = pcall(function()
    G.setBlendMode("replace", "premultiplied"); G.setColor(1, 1, 1, 1)
    if G.setMeshCullMode then G.setMeshCullMode("none") end
    -- What the sun sees.
    local dark = temp(across, across, "rgba16f")
    dark:setFilter("nearest", "nearest")
    G.setCanvas({ dark, depth = true }); G.clear(0, 0, 0, 0, true, 1); G.origin(); G.setDepthMode("lequal", true)
    solid(3)
    for _, name in ipairs({ "ground", "prop", "grass" }) do send(name, "uDark", dark) end
    local function picture()
      G.setBlendMode("replace", "premultiplied"); G.setDepthMode("lequal", true)
      -- How deep, and facing where.
      local data = temp(wide, tall, "rgba16f")
      data:setFilter("nearest", "nearest")
      G.setCanvas({ data, depth = true }); G.clear(4, 0, 0, 1, true, 1); lens()
      sky(2); lens(); solid(2); water(2)
      -- What it is.
      local is
      if not bald then
        is = page(wide, tall, "rgba8", { msaa = 4 })
        G.setCanvas({ is, depth = true }); G.clear(0, 0, 0, 0, true, 1); lens()
        sky(1); lens(); solid(1); water(1)
      end
      -- Its color.
      local scene = temp(wide, tall, "rgba16f", { msaa = 4 })
      G.setCanvas({ scene, depth = true }); G.clear(s.fog[1] ^ 2, s.fog[2] ^ 2, s.fog[3] ^ 2, 1, true, 1); lens()
      sky(0); lens(); solid(0)
      G.setBlendMode("alpha", "alphamultiply"); G.setDepthMode("lequal", false); water(0)
      G.setDepthMode(); G.setBlendMode("replace", "premultiplied"); G.origin()
      -- The glow.
      local hw, hh = floor(wide / 4), floor(tall / 4)
      local one, two = temp(hw, hh, "rgba16f"), temp(hw, hh, "rgba16f")
      G.setShader(shaders.soft)
      G.setCanvas(one); send("soft", "uStep", { 1.3 / hw, 0 }); send("soft", "uOver", s.glowOver or 0.9)
      G.draw(scene, 0, 0, 0, hw / wide, hh / tall)
      G.setCanvas(two); send("soft", "uStep", { 0, 1.3 / hh }); send("soft", "uOver", 0)
      G.draw(one)
      -- The picture.
      local out = page(wide, tall, "rgba8")
      local n = "develop"
      G.setCanvas(out); G.setShader(shaders[n])
      send(n, "uData", data); send(n, "uHalo", two); send(n, "uTexel", { 1 / wide, 1 / tall })
      local g = s.grade or {}
      send(n, "uGrade", { g.light or 1, g.glow or 0.5, g.rich or 1.1, g.corners or 0.35 }); send(n, "uShade", g.shade or { 0.10, 0.12, 0.22 })
      G.draw(scene)
      return out, is
    end
    s.picture, s.is = picture()
    -- The same place with the grass gone, for where a move takes it off.
    -- Without it the grass stays under the marks.
    if s.grass and not M.unmarked then
      bald = true
      local got, bare = pcall(picture)
      s.bare = got and bare or nil
    end
  end)
  G.setCanvas()
  for _, c in ipairs(trash) do pcall(c.release, c) end
  pcall(ground.release, ground)
  if not ok then error(why, 0) end
  s.k, s.wide, s.tall = k, wide, tall
  return s
end

function M.model(name)
  if mesh[name] == nil then
    local make = M.models and M.models[name]
    local t = {}
    if make then make(t) end
    mesh[name] = #t > 0 and G.newMesh(PROP_FORMAT, t, "triangles", "static") or false
  end
  return mesh[name] or nil
end

-- Draw the place `s` into its pictures at `k` pixels to the arena's one.
-- False, and nothing drawn after, when the machine cannot.
function M.paint(s, k)
  G.push("all")
  local ok, why = pcall(function() G.reset(); paint(s, k) end)
  G.pop()
  if not ok then M.off(why) end
  return ok
end

function M.release(s)
  Marks.clear(s)
  for _, key in ipairs({ "picture", "is", "bare" }) do
    if s and s[key] then pcall(s[key].release, s[key]); s[key] = nil end
  end
end

-- ------- every frame

M.level = 2                 -- 2 alive, 1 the still picture
local slow = 0
function M.feel(dt)
  if type(dt) ~= "number" or M.level < 2 then return end
  slow = dt > 1 / 24 and dt < 0.5 and slow + 1 or max(0, slow - 0.5)
  if slow > 45 then M.level = 1 end
end

local MOTE = { light = 0, leaf = 1, flake = 2, bubble = 3 }

-- A move lands on the place: mark it.
function M.land(s, spec, now)
  if M.unmarked then return false end
  local ok, why = pcall(Marks.land, s, spec, now)
  if not ok then spare(s, why) end
  return ok
end

function M.clear(s) Marks.clear(s) end
function M.take(s) return Marks.take(s) end

-- Over the arena, wherever the caller's transform puts it.
function M.show(s, now)
  if not (s and s.picture) then return false end
  local kept, lost = pcall(Marks.update, s, now)
  if not kept then spare(s, lost) end
  G.push("all")
  local ok, why = pcall(function()
    G.setColor(1, 1, 1, 1)
    local n, e = M.level < 2 and "still" or "live", s.live or {}
    G.setShader(shaders[n]); G.setBlendMode("replace", "premultiplied")
    send(n, "uCam", { Stage.CX, Stage.CY, Stage.DIST, Stage.SIN }); send(n, "uCos", Stage.COS)
    send(n, "uIs", s.is); send(n, "uNoise", tex.noise); send(n, "uNow", now % 3600)
    send(n, "uTexel", { s.k / s.wide, s.k / s.tall }); send(n, "uView", { 1 / s.k, 1 / s.k, -M.PAD, -M.PAD })
    send(n, "uAir", { e.wind or 0, e.clouds or 0, e.shadows or 0, e.caustics or 0 })
    send(n, "uBeams", full(e.beams or { 0, 0, 0, 0 })); send(n, "uCloud", e.cloud or { 1, 1, 1 }); send(n, "uGlint", e.glint or { 1, 1, 1 })
    send(n, "uBeat", e.beat or 1)
    local function tell(what, ...) send(n, what, ...) end
    local told, lost2 = pcall(Marks.tell, s, tell, now)
    if not told then spare(s, lost2); Marks.tell(s, tell, now) end      -- with none left: nothing marked
    G.draw(s.picture, -M.PAD, -M.PAD, 0, 1 / s.k, 1 / s.k)
    if s.scars then
      G.push("all")
      local stood, lost3 = pcall(Marks.over, s, now, M.level < 2)
      G.pop()
      if not stood then spare(s, lost3) end
    end
    local m = M.level >= 2 and e.motes
    if m then
      n = "motes"
      G.setShader(shaders[n]); G.setBlendMode("alpha", "premultiplied")
      send(n, "uNow", now % 3600); send(n, "uRun", { m.drift or 0, m.fall or 0, m.sway or 6, m.size or 2 })
      send(n, "uIs", { m.is[1], m.is[2], m.is[3], m.hides or 0 }); send(n, "uShape", MOTE[m.shape or "light"])
      mesh.motes:setDrawRange(1, min(90, m.n or 40) * 6)
      G.draw(mesh.motes)
    end
  end)
  G.pop()
  if not ok then M.off(why) end
  return ok
end

return M
