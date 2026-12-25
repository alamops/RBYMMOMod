-- The 3D places battles stand in (src/Terrain.lua picks one,
-- src/TerrainScene.lua lays it out, src/TerrainStage.lua draws it).
--
--   * a map is read by its words and its kind, on every cart, and a map a mod
--     adds is read the same way;
--   * every place can be laid out at every hour, the same way each time, out of
--     models that exist, with nothing standing where a monster stands;
--   * where a monster stands is ground, not water;
--   * a machine that cannot draw them, the option turned off, and a failure
--     half way all leave the older arena, and the graphics as they were.
--
-- Run: luajit tests/terrain.lua
-- What is drawn needs a graphics card; this is the half that does not.

local ROOT = (arg[0]:match("^(.*)/tests/[^/]+$")) or "."
local option, said = nil, 0
local mod = {
  options = { get = function(_, key) if key == "terrain" then return option end end },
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
  if failed < 40 then io.stderr:write("FAIL " .. label .. (detail and (": " .. tostring(detail)) or "") .. "\n") end
end

local need = loader()
local Terrain, Scene, Stage, Camera = need("Terrain"), need("TerrainScene"), need("TerrainStage"), need("MoveStage")

-- ------- which place
local function is(want, ctx, label)
  local got = Terrain.place(ctx)
  check(got == want, label or want, got)
end
is("meadow", nil, "nothing known")
is("meadow", { map = "ANY_ROUTE", tileset = "OVERWORLD", kind = "wild" }, "a route")
is("town", { map = "SOME_TOWN", tileset = "OVERWORLD", kind = "wild" }, "a town by its name")
is("town", { map = "SOMEWHERE", kind = "wild", town = true }, "a town by its kind")
is("forest", { map = "MY_MOD_FOREST_2", tileset = "OVERWORLD", kind = "wild" }, "a mod's forest")
is("forest", { map = "X", tileset = "FOREST", kind = "wild" })
is("cave", { map = "X", tileset = "CAVERN", kind = "wild" })
is("cave", { map = "X", kind = "wild", cave = true })
is("icecave", { map = "ICE_X", kind = "wild", cave = true })
is("volcano", { map = "MAGMA_X", kind = "wild", cave = true })
is("graveyard", { map = "X_1F", tileset = "CEMETERY", kind = "indoor" })
is("machines", { map = "POWER_X", kind = "indoor" })
is("machines", { map = "X", tileset = "LAB", kind = "indoor" })
is("house", { map = "X_HOUSE", tileset = "HOUSE", kind = "indoor" })
is("house", { map = "X_LEAGUEISH", kind = "indoor" }, "a word inside another is not the word")
is("gym", { map = "X_GYM", tileset = "GYM", kind = "gym" })
is("hall", { map = "CHAMPIONS_X", tileset = "GYM", kind = "gym" })
is("sea", { map = "ANY_ROUTE", kind = "wild", surfing = true })
is("pond", { map = "X_CITY", kind = "wild", surfing = true }, "surfing in a town")
is("snow", { map = "SNOWY_X", kind = "wild" })
is("desert", { map = "DESERT_X", kind = "wild" })
is("beach", { map = "X_BEACH", kind = "wild" })
is("mountain", { map = "MT_X", kind = "wild" })
for sheet, want in pairs({ grass = "meadow", long_grass = "tallgrass", plain = "meadow", sand = "beach", underwater = "underwater",
    water = "sea", pond = "pond", mountain = "mountain", cave = "cave", building = "house", indoor_1 = "house", gym = "gym", leader = "gym" }) do
  is(want, { map = "FR_X", sheet = sheet, kind = "wild" }, "the background " .. sheet)
end
is("desert", { map = "EM_DESERT_X", sheet = "sand" })
is("hall", { map = "FR_X", sheet = "somebody_important", kind = "gym" }, "a gym-kind background of its own")
is("cave", { map = "X", sheet = "cave", cave = true })
is("sea", { map = "X", sheet = "water", cave = true }, "water in a cave")
for _, junk in ipairs({ 3, "x", true, {}, { map = 4, tileset = {}, sheet = false, kind = 1 } }) do
  local ok, got = pcall(Terrain.place, junk)
  check(ok and Scene.has(got), "junk is some place", got)
end
check(Terrain.light("DAY") == "day" and Terrain.light("NITE") == "night" and Terrain.light("MORN") == "dusk"
  and Terrain.light(nil) == "day" and Terrain.light({}) == "day", "the hour")
check(Terrain.seed("A") == Terrain.seed("A") and Terrain.seed("A") ~= Terrain.seed("B") and Terrain.seed(nil), "a map keeps its look")

-- ------- every place, laid out
local function walk(v, seen, path)
  if type(v) == "number" then check(v == v and math.abs(v) < 1e6, "a finite number", path)
  elseif type(v) == "table" and not seen[v] then
    seen[v] = true
    for k, x in pairs(v) do walk(x, seen, path .. "." .. tostring(k)) end
  end
end
local function flat(v)
  if type(v) ~= "table" then return type(v) == "function" and "f" or tostring(v) end
  local keys, out = {}, {}
  for k in pairs(v) do keys[#keys + 1] = tostring(k) end
  table.sort(keys)
  for _, k in ipairs(keys) do local x = v[k]; if x == nil then x = v[tonumber(k)] end; out[#out + 1] = k .. "=" .. flat(x) end
  return "{" .. table.concat(out, ",") .. "}"
end

local tall = {}
local function height(name)
  if tall[name] == nil then
    local t = {}
    local make = Stage.models and Stage.models[name]
    check(type(make) == "function", "a model by this name", name)
    if make then make(t) end
    check(#t > 0 and #t % 3 == 0, "whole triangles", name)
    local top = 0
    for _, v in ipairs(t) do top = math.max(top, v[3]); walk(v, {}, name) end
    tall[name] = top
  end
  return tall[name]
end

local count = 0
for _, kind in ipairs(Scene.KINDS) do
  count = count + 1
  check(Scene.has(kind), "is a place", kind)
  for _, light in ipairs({ "day", "dusk", "night" }) do
    for _, seed in ipairs({ 1, 77, 9001 }) do
      local label = kind .. " " .. light .. " " .. seed
      local spec = function() return { seed = seed, light = light, accent = { 0.3, 0.5, 0.7 } } end
      local ok, s = pcall(Scene.build, kind, spec())
      check(ok and type(s) == "table", label .. " is laid out", s)
      if ok and s then
        walk(s, {}, label)
        check(flat(s) == flat(Scene.build(kind, spec())), label .. " is the same every time")
        check(s.sun and s.ground and s.fog and s.high and s.low and (s.inside or s.sky), label .. " has its light and ground")
        for _, p in ipairs(s.props) do
          local size = type(p.size) == "table" and math.max(unpack(p.size)) or p.size
          check(height(p.name) * size < 14 or Stage.padAt(p[1], p[2]) > 1, label .. ": nothing stands on a monster's ground", p.name)
        end
        -- Feet: one or two rows of them on the pad, and the outer two of three
        -- rows at least on dry ground.
        for _, x in ipairs({ 220, 418 }) do
          for _, y in ipairs({ 107, 149, 191 }) do
            local gx, gy = Camera.ground(x, y)
            check(Stage.padAt(gx, gy) <= 1, label .. ": feet on the pad", x .. "," .. y)
            local h = s.height(gx, gy)
            check(h > -4 and h < 14, label .. ": level ground", h)
          end
          for _, y in ipairs({ 97, 149, 200, 248 }) do
            if s.water then check(s.height(Camera.ground(x, y)) > s.water.level, label .. ": dry ground", x .. "," .. y) end
          end
        end
      end
    end
  end
end
check(count == 19, "every place was tried", count)

-- ------- machines without the graphics, and failures half way
local function where() return { map = "ANY_ROUTE", kind = "wild" } end
local bare = loader()("Terrain")
said = 0
check(bare.prepare({}, 2, where) == false and bare.draw(0) == false, "no shaders, no place")
check(said == 1, "says so once", said)
bare.reset()
check(bare.prepare({}, 2, where) == false and said == 1, "and once only")

option = false
local off = loader()("Terrain")
check(off.prepare({}, 2, where) == false and said == 1, "the option off is no failure")
option = nil

-- Enough of a graphics card to count what is done to it.
local depth, shy, made, let = 0, false, 0, 0
local function card()
  depth, shy, made, let = 0, false, 0, 0
  local sent = newproxy(true)
  getmetatable(sent).__index = function() return function() return true end end
  local canvas = { __index = function(_, k)
    if k == "release" then return function() let = let + 1 end end
    return function() end
  end }
  return setmetatable({
    getCanvasFormats = function() return { rgba16f = true } end, -- the one it draws on
    getSupported = function() return { glsl3 = true, instancing = true } end,
    newShader = function() return sent end,
    newMesh = function() return setmetatable({}, { __index = function() return function() end end }) end,
    newCanvas = function()
      if shy then error("out of memory", 0) end
      made = made + 1
      return setmetatable({}, canvas)
    end,
    push = function() depth = depth + 1 end, pop = function() depth = depth - 1 end,
    transformPoint = function(x, y) return x, y end,
  }, { __index = function() return function() end end })
end

local T = loader()("Terrain")
local g = card()
check(T.prepare(g, 2, function() end) == false and T.Stage.fault == nil, "not until the map is known")
check(T.prepare(g, 2, where) == true, "then it is made", T.Stage.fault)
check(T.kind() == "meadow" and depth == 0, "and leaves the graphics as they were", depth)
local before = made
check(T.prepare(g, 2, where) == true and made == before, "once")
check(T.draw(1) == true and depth == 0, "drawn", T.Stage.fault)
T.reset()
check(T.prepare(g, 2, where) == true and made == before, "the same place is kept for the next fight")
T.reset()
local gone = let
check(T.prepare(g, 2, function() return { map = "X", kind = "wild", cave = true } end) and T.kind() == "cave", "another place is made")
check(let >= gone + 2, "and the last one let go of")
check(T.prepare(g, 3, where) and T.kind() == "cave", "a bigger window makes it again, in the same place")
T.reset(); shy = true; said = 0
check(T.prepare(g, 3, function() return { map = "X_TOWN", kind = "wild" } end) == false and depth == 0, "out of memory: the older arena")
check(said == 1 and T.draw(2) == false, "says so, and draws nothing")

-- Slow machines get the picture without its movement.
local S = loader()("TerrainStage")
for _ = 1, 200 do S.feel(1 / 60) end
check(S.level == 2, "moves where there is time for it")
for _ = 1, 90 do S.feel(1 / 12) end
check(S.level == 1, "stands still where there is not")

if failed > 0 then io.stderr:write(("terrain: %d failed, %d passed\n"):format(failed, passed)); os.exit(1) end
print(("terrain: %d checks passed"):format(passed))
