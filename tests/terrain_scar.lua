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
local depth, shy = 0, false
local function thing()
  return setmetatable({}, { __index = function(_, k) if k == "release" then return function() end end return function() return true end end })
end
local shader = newproxy(true)
getmetatable(shader).__index = function() return function() return true end end
local card = setmetatable({
  getCanvasFormats = function() return { rgba16f = true } end,
  getSupported = function() return { glsl3 = true, instancing = true } end,
  newShader = function() return shader end, newMesh = thing,
  newCanvas = function() if shy then error("out of memory", 0) end return thing() end,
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

-- No memory for the map of marks: the fight goes on.
Terrain.reset(); said = 0
Terrain.prepare(card, 2, where)
Terrain.land("e", spec("slam", "NORMAL", 4), now + 9100)
shy = true
local ok, why = pcall(Terrain.draw, now + 9101)
check(ok and depth == 0, "out of memory is no crash", why)
check(why == true, "and the place itself is still drawn", Terrain.Stage.fault)
check(said == 1, "it says so once", said)
Terrain.land("f", spec("slam", "NORMAL", 4), now + 9110)
check(Terrain.draw(now + 9111) == true and said == 1, "and does not try again", said)

if failed > 0 then io.stderr:write(("terrain_scar: %d failed, %d passed\n"):format(failed, passed)); os.exit(1) end
print(("terrain_scar: %d checks passed"):format(passed))
