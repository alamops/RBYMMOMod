-- What a move leaves on the ground it lands on (src/TerrainScar.lua says what,
-- src/TerrainMarks.lua keeps it and draws it).
--
--   * every motif, type and weight leaves something bounded and the same every
--     time, in every sort of place, so two players see one battlefield;
--   * a gesture that only changes numbers leaves the ground alone;
--   * nothing burns under water, water puts a fire out, fire takes the ice;
--   * a move marks the ground once, a new fight starts clean, and marks do not
--     pile up without end;
--   * a graphics failure costs the marks, not the fight.
--
-- Run: luajit tests/terrain_scar.lua
-- What is drawn needs a graphics card; this is the half that does not.

local ROOT = (arg[0]:match("^(.*)/tests/[^/]+$")) or "."
local said = 0
local mod = {
  options = { get = function() end },
  log = { warn = function(_, f, ...) said = said + 1; string.format(f, ...) end },
}
local function loader()
  local cache = {}
  local function need(name)
    if cache[name] == nil then cache[name] = assert(loadfile(ROOT .. "/src/" .. name .. ".lua"))(need, mod) end
    return cache[name]
  end
  return need
end

local passed, failed = 0, 0
local function check(ok, label, detail)
  if ok then passed = passed + 1 return end
  failed = failed + 1
  if failed < 40 then io.stderr:write("FAIL " .. label .. (detail ~= nil and (": " .. tostring(detail)) or "") .. "\n") end
end

local need = loader()
local Scar = need("TerrainScar")

local MOTIFS = { "punch", "kick", "claw", "slash", "bite", "drill", "whip", "wing", "slam", "rush", "beam", "orb", "pulse", "stream", "bolt",
  "storm", "fall", "pillar", "darts", "quake", "tide", "bloom", "nova", "drain", "hex", "mind", "light", "sound", "gaze", "powder", "charm",
  "snare", "shield", "heal", "terrain", "aura", "weaken" }
local TYPES = { "NORMAL", "FIGHTING", "FLYING", "POISON", "GROUND", "ROCK", "BUG", "GHOST", "STEEL", "FIRE", "WATER", "GRASS", "ELECTRIC",
  "PSYCHIC", "ICE", "DRAGON", "DARK", "FAIRY", "A_MODS_OWN_TYPE" }
local PLACES = { plain = {}, grass = { grass = true }, snow = { snow = true }, hard = { hard = true }, under = { under = true }, hot = { hot = true } }

local function spec(motif, palette, weight, more)
  local s = { motif = motif, palette = palette, weight = weight, strikes = 1, seed = 5, variant = 3, x = 418, y = 135, ox = 220, oy = 135 }
  for k, v in pairs(more or {}) do s[k] = v end
  return s
end
local function flat(v)
  if type(v) ~= "table" then return tostring(v) end
  local keys, out = {}, {}
  for k in pairs(v) do keys[#keys + 1] = tostring(k) end
  table.sort(keys)
  for _, k in ipairs(keys) do out[#out + 1] = k .. "=" .. flat(v[k] == nil and v[tonumber(k)] or v[k]) end
  return "{" .. table.concat(out, ",") .. "}"
end
local function finite(v, label)
  if type(v) == "number" then check(v == v and math.abs(v) < 1e4, label .. ": a number that can be drawn", v)
  elseif type(v) == "table" then for _, x in pairs(v) do finite(x, label) end end
end

-- ------- every move, everywhere
for _, motif in ipairs(MOTIFS) do
  for _, palette in ipairs(TYPES) do
    for where, place in pairs(PLACES) do
      for weight = 0, 5 do
        local label = table.concat({ motif, palette, where, weight }, " ")
        local ok, marks, push, x, y = pcall(Scar.marks, spec(motif, palette, weight, { strikes = 1 + weight % 5 }), place)
        check(ok, label, marks)
        if ok then
          check(#marks <= 12, label .. ": a few marks", #marks)
          check(push >= 0 and push < 2.2, label .. ": a push the grass can take", push)
          finite({ x, y, marks }, label)
          for _, m in ipairs(marks) do
            check(Scar.SHAPES[m.shape] ~= nil, label .. ": a shape there is", m.shape)
            check(m.rx > 0 and m.rx < 260 and m.ry > 0 and m.ry < 200, label .. ": fits the arena", m.rx .. "x" .. m.ry)
            check((m.dig or 0) <= 2 and m.grow > 0 and m.delay >= 0 and m.delay < 1.5, label .. ": in good time")
            if place.under then check(not m.flames, label .. ": no fire under water") end
            for _, k in ipairs({ "flames", "smoke", "mist", "bubbles" }) do check((m[k] or 0) <= 24, label .. ": not too many " .. k, m[k]) end
          end
        end
      end
    end
  end
end
check(flat({ Scar.marks(spec("quake", "GROUND", 5), {}) }) == flat({ Scar.marks(spec("quake", "GROUND", 5), {}) }), "two players see the same marks")
check(flat({ Scar.marks(spec("quake", "GROUND", 5), {}) }) ~= flat({ Scar.marks(spec("quake", "GROUND", 5, { seed = 6 }), {}) }), "and two blows do not look alike")
for _, motif in ipairs({ "aura", "weaken", "gaze", "charm", "shield" }) do
  check(#Scar.marks(spec(motif, "NORMAL", 0), { grass = true }) == 0, "a gesture leaves the ground alone", motif)
end
check(#Scar.marks({ motif = "nobody_knows", weight = 0 }, nil) == 0, "nor does what is not known")
check(#Scar.marks({ motif = "nobody_knows", weight = 4 }, nil) <= 8, "not known, and heavy")
local function widest(w) local r = 0; for _, m in ipairs((Scar.marks(spec("slam", "NORMAL", w), {}))) do r = math.max(r, m.rx) end return r end
check(widest(5) > widest(1), "a heavier blow leaves a bigger mark")

-- ------- kept, and drawn, on a card that only counts
local depth, shy, fails, drawn = 0, false, nil, 0
local function thing()
  return setmetatable({}, { __index = function(_, k) if k == "release" then return function() end end return function() return true end end })
end
local shader = newproxy(true)
getmetatable(shader).__index = function() return function() return true end end
local card = setmetatable({
  getCanvasFormats = function() return { rgba16f = true } end,
  getSupported = function() return { glsl3 = true, instancing = true } end,
  newShader = function(pixel) if fails and fails(pixel) then error("too much for this card", 0) end return shader end, newMesh = thing,
  newCanvas = function() if shy then error("out of memory", 0) end return thing() end,
  draw = function() drawn = drawn + 1; if fails and fails(drawn) then error("the card gave up", 0) end end,
  push = function() depth = depth + 1 end, pop = function() depth = depth - 1 end,
  transformPoint = function(x, y) return x, y end,
}, { __index = function() return function() end end })

local Terrain = loader()("Terrain")
local now, place = 10, nil
local keep = Terrain.Stage.land
Terrain.Stage.land = function(s, ...) place = s; return keep(s, ...) end
local function where() return { map = "ANY_ROUTE", kind = "wild" } end
check(not Terrain.land("early", spec("beam", "FIRE", 4), now), "no place yet, nothing to mark")
check(Terrain.prepare(card, 2, where), "a place", Terrain.Stage.fault)

Terrain.land("a", spec("beam", "FIRE", 4), now)
local list = place and place.scars and place.scars.list or {}
local first = #list
check(first > 0, "a move marks the ground")
for i = 1, 100 do Terrain.land("a", spec("beam", "FIRE", 4), now + i / 60) end
check(#list == first, "once, however many frames it shows for", #list)
check(Terrain.draw(now + 0.5) and depth == 0, "drawn, and the graphics left as they were", Terrain.Stage.fault)

local function burning(at)
  local n = 0
  for _, m in ipairs(list) do for _, p in ipairs(m.stands) do if p.wisp == 0 and not (p.gone and p.gone <= at) then n = n + 1 end end end
  return n
end
check(burning(now + 2) > 0, "grass burns")
Terrain.land("b", spec("tide", "WATER", 5), now + 1)
check(burning(now + 4) < burning(now + 1), "water puts it out", burning(now + 4))
Terrain.land("c", spec("beam", "ICE", 5), now + 5)
local function spikes(at)
  local n = 0
  for _, m in ipairs(list) do for _, p in ipairs(m.stands) do if (p.model == "spike" or p.model == "spike2") and not (p.gone and p.gone <= at) then n = n + 1 end end end
  return n
end
local stood = spikes(now + 6)
check(stood > 0, "ice stands up")
Terrain.land("d", spec("beam", "FIRE", 5), now + 7)
check(spikes(now + 9) < stood, "and fire takes it down")
check(Terrain.draw(now + 9) and depth == 0, "drawn with all that on it", Terrain.Stage.fault)

for i = 1, 60 do Terrain.land("many" .. i, spec("quake", "ROCK", 5, { seed = i }), now + 20 + i) end
check(#list <= 40, "the oldest give way", #list)
check(Terrain.draw(now + 90) and Terrain.draw(now + 9000), "and it all still draws, long after", Terrain.Stage.fault)

Terrain.reset()
check(place.scars == nil, "a new fight starts on clean ground")
check(Terrain.prepare(card, 2, where), "in the same place")
Terrain.land("a", spec("beam", "FIRE", 4), now + 9001)
check(place.scars and #place.scars.list == first, "where the same move marks it again")

-- A bigger window in the middle of a fight: the place is drawn again, marks and all.
local old, had = place, place.scars
check(Terrain.prepare(card, 3, where), "drawn again, bigger")
check(Terrain.draw(now + 9002) and depth == 0, "and shown")
Terrain.land("a2", spec("claw", "NORMAL", 3), now + 9003)
check(place ~= old and place.scars == had and #had.list > first, "with the marks it had")
Terrain.reset()
check(place.scars == nil and Terrain.prepare(card, 3, where), "and the next fight still starts clean")
check(place.scars == nil, "with none carried over")

-- No memory for the map of marks: the fight goes on.
Terrain.reset(); said = 0
Terrain.prepare(card, 3, where)
Terrain.land("e", spec("slam", "NORMAL", 4), now + 9100)
shy = true
local ok, why = pcall(Terrain.draw, now + 9101)
check(ok and depth == 0, "out of memory is no crash", why)
check(why == true, "and the place itself is still drawn", Terrain.Stage.fault)
check(said == 1, "it says so once", said)
Terrain.land("f", spec("slam", "NORMAL", 4), now + 9110)
check(Terrain.draw(now + 9111) == true and said == 1, "and does not try again", said)

shy = false

-- Whatever else goes wrong with the marks costs only the marks.
local function afresh() local t = loader()("Terrain"); said, fails = 0, nil; return t end
local function survives(t, label)
  check(t.prepare(card, 2, where), label .. ": the place is made", t.Stage.fault)
  t.land("x", spec("quake", "ROCK", 5), 1); t.land("y", spec("beam", "FIRE", 5), 1)
  check(t.draw(2) and t.draw(3) and depth == 0, label .. ": and drawn", t.Stage.fault or depth)
  check(t.Stage.unmarked ~= nil and said == 1, label .. ": the log says so once", said)
end
local t = afresh()
fails = function(pixel) return type(pixel) == "string" and pixel:find("uMarkBox", 1, true) end
survives(t, "a shader too big")
t = afresh()
fails = function(pixel) return type(pixel) == "string" and pixel:find("uGrown", 1, true) end
survives(t, "no brush for the marks")
fails = nil
for _, nth in ipairs({ 1, 2 }) do                -- the brush, then what stands on the ground
  t = afresh()
  t.prepare(card, 2, where); drawn = 0
  t.land("x", spec("quake", "ROCK", 5), 1)
  if nth == 2 then t.draw(1.01); t.draw(4); drawn = 0 end
  fails = function(n) return type(n) == "number" and n == nth end
  check(t.draw(nth == 1 and 2 or 5) and depth == 0, "a failure while drawing marks, " .. nth, t.Stage.fault or depth)
  check(t.Stage.unmarked ~= nil and said == 1 and t.Stage.fault == nil, "costs only the marks, " .. nth, t.Stage.fault or said)
  fails = nil
  check(t.draw(6) and depth == 0, "and the place goes on, " .. nth)
end

-- What stands along a slanting trail goes out from end to end; stones stay.
local M2 = loader()("TerrainMarks")
local s = { ground = {}, sun = { dir = { 0, 0, 1 }, is = { 1, 1, 1 } }, high = { 1, 1, 1 }, low = { 1, 1, 1 }, height = function() return 0 end }
local slant = { x = 418, y = 100, ox = 220, oy = 190 }
M2.land(s, spec("beam", "FIRE", 5, slant), 0)
local flames = {}
for _, m in ipairs(s.scars.list) do if m.shape == "trail" then for _, p in ipairs(m.stands) do if p.wisp == 0 then flames[#flames + 1] = p end end end end
M2.land(s, spec("beam", "WATER", 5, slant), 1)
local out = 0
for _, p in ipairs(flames) do if p.gone then out = out + 1 end end
check(#flames > 0 and out == #flames, "water along a burning trail puts all of it out", out .. " of " .. #flames)
M2.clear(s)
M2.land(s, spec("beam", "FIRE", 5), 0)
M2.land(s, spec("pulse", "WATER", 5), 1)
local lit, doused = 0, 0
for _, m in ipairs(s.scars.list) do for _, p in ipairs(m.stands) do if p.wisp == 0 and m.born < 1 then lit = lit + 1; if p.gone then doused = doused + 1 end end end end
check(lit > 0 and doused > 0, "a pulse of water puts fire out", doused .. " of " .. lit)
M2.clear(s)
M2.land(s, spec("quake", "ROCK", 5), 0)
M2.land(s, spec("quake", "FIRE", 5), 1)
local stones, lost = 0, 0
for _, m in ipairs(s.scars.list) do for _, p in ipairs(m.stands) do if p.model == "stone" or p.model == "stone2" then stones = stones + 1; if p.gone then lost = lost + 1 end end end end
check(stones > 1 and lost == 0, "stones are not burnt away", lost .. " of " .. stones)

if failed > 0 then io.stderr:write(("terrain_scar: %d failed, %d passed\n"):format(failed, passed)); os.exit(1) end
print(("terrain_scar: %d checks passed"):format(passed))
