-- The move effects in 3D (src/MoveScene.lua, on src/MoveStage.lua's stage).
--
--   * every motif the resolver can name has a scene, and every scene plays from
--     start to end, both ways and on the thrower itself, at every weight and in
--     every type, asking the stage for nothing it cannot draw;
--   * a frame is a function of the clock, so every copy sees the same one;
--   * the camera agrees with the painting;
--   * a machine without the graphics for it says so and nothing throws, and the
--     arena then draws the flat effects of src/MoveArt.lua.
--
-- Run: luajit tests/move_stage.lua
-- What the stage draws needs a graphics card; this is the half that does not.

local ROOT = (arg[0]:match("^(.*)/tests/[^/]+$")) or "."
local over = {}
local function loader()
  local cache = {}
  local function need(name)
    if cache[name] == nil then
      cache[name] = over[name] or assert(loadfile(ROOT .. "/src/" .. name .. ".lua"))(need, {})
    end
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

local Stage = loader()("MoveStage")

-- ------- the camera
for _, at in ipairs({ { 320, 190 }, { 108, 250 }, { 540, 130 }, { 20, 330 } }) do
  local x, y = Stage.ground(at[1], at[2])
  local px, py = Stage.project(x, y, 0)
  check(math.abs(px - at[1]) < 0.01 and math.abs(py - at[2]) < 0.01, "a painted spot is a spot on the ground")
  local _, up = Stage.project(x, y, 40)
  check(up < py, "up is up")
end
local _, near = Stage.ground(320, 300)
local _, far = Stage.ground(320, 120)
check(far > near, "higher on the painting is further off")

-- ------- without a graphics card
check(Stage.ready(nil) == false, "no graphics, no stage")
local bare = loader()("MoveStage")
check(bare.ready({}) == false and bare.fault ~= nil, "says why")
local poor = loader()("MoveStage")
local stub = setmetatable({ getCanvasFormats = function() return { rgba8 = true } end }, { __index = function() return function() end end })
check(poor.ready(stub) == false, "no half-float canvases, no stage")
local broken = loader()("MoveStage")
local depth = 0
stub = setmetatable({
  getCanvasFormats = function() return { rgba16f = true, rg16f = true } end,
  newShader = function() error("will not compile", 0) end,
  push = function() depth = depth + 1 end, pop = function() depth = depth - 1 end,
}, { __index = function() return function() end end })
check(broken.ready(stub) == false and broken.ready(stub) == false, "a shader it cannot build")
check(depth == 0, "leaves the graphics state as it was")
check(broken.close() == false, "closing what never opened")

-- A canvas that cannot be made once the stage is built.
local short = loader()("MoveStage")
local sent = newproxy and newproxy() or io.stdout
local shy = false
depth = 0
stub = setmetatable({
  getCanvasFormats = function() return { rgba16f = true, rg16f = true } end,
  newShader = function() return sent end,
  newMesh = function() return {} end,
  newCanvas = function()
    if shy then error("out of memory", 0) end
    return { setFilter = function() end, setWrap = function() end }
  end,
  getPixelDimensions = function() return 640, 360 end, getCanvas = function() end,
  transformPoint = function(x, y) return x, y end,
  push = function() depth = depth + 1 end, pop = function() depth = depth - 1 end,
}, { __index = function() return function() end end })
check(short.ready(stub) == true, "a stage that builds", short.fault)
shy = true
check(short.open(stub, 3, 0) == false, "cannot open without its canvases")
check(depth == 0, "and leaves the graphics state as it was")
check(short.ready(stub) == false and short.close() == false, "and is off from then on")

local tired = loader()("MoveStage")
for _ = 1, 40 do tired.feel(1 / 60) end
check(tired.level == 3, "a smooth game keeps the full stage")
for _ = 1, 16 do tired.feel(1 / 12) end
check(tired.level == 2, "a slow one steps down")

-- ------- every scene
local log
local function note(name, v, path)
  if type(v) == "number" then
    check(v == v and v ~= math.huge and v ~= -math.huge, name .. " " .. path .. " is a number")
    log[#log + 1] = v
  elseif type(v) == "table" then
    for i = 1, #v do note(name, v[i], path .. "." .. i) end
  end
end
local WANTS = {
  dots = { "n", "now", "born", "from", "size", "hot" }, model = { "name", "at", "size", "base" },
  debris = { "name", "n", "now", "at", "fly", "born", "base" }, ribbon = { "kind", "points", "hot", "mid" },
  decal = { "kind", "x", "y", "wide", "hot", "mid" }, wave = { "at", "tall", "wide", "fade", "hot", "mid", "cold" },
  funnel = { "at", "foot", "top", "tall", "fade", "hot", "mid", "cold" },
}
local calls
over.MoveStage = setmetatable({ ground = Stage.ground, project = Stage.project, COS = Stage.COS, SIN = Stage.SIN }, {
  __index = function(_, name)
    check(type(Stage[name]) == "function", "the stage has " .. name)
    return function(p, ...)
      calls = calls + 1
      for _, key in ipairs(WANTS[name] or {}) do check(p[key] ~= nil, name .. " needs " .. key) end
      if WANTS[name] then
        for _, key in ipairs({ "n", "now", "born", "from", "to", "at", "size", "hot", "mid", "cold", "points", "fly", "force", "room",
          "dir", "aim", "axis", "k", "reach", "wide", "tall", "fade", "gone", "rim", "core", "yaw", "pitch", "roll" }) do
          note(name, p[key], key)
        end
        if name == "dots" then check(#p.born == 4 and #p.size == 4 and (not p.fly or #p.fly == 4) and (not p.force or #p.force == 4), "dots' fours") end
        if name == "debris" then check(#p.born == 4 and #p.fly == 4, "debris' fours") end
      else note(name, { p, ... }, "arg") end
    end
  end })
local need = loader()
local Scene, Motif, Vfx = need("MoveScene"), need("MoveMotif"), need("Vfx")

local TYPES = { "NORMAL", "FIRE", "WATER", "GRASS", "ELECTRIC", "ICE", "FIGHTING", "POISON", "GROUND", "FLYING", "PSYCHIC",
  "BUG", "ROCK", "GHOST", "DRAGON", "DARK", "STEEL", "FAIRY", "SOMETHING" }
for motif in pairs(Motif.KINDS) do
  check(Scene.has(motif), "a scene for " .. motif)
  local seen = 0
  for i = 0, 40 do
    local type_ = TYPES[i % #TYPES + 1]
    for way = 1, 3 do
      local a, b = { 150, 190 }, { 470, 160 }
      if way == 2 then a, b = b, a elseif way == 3 then b = a end
      local weight = i % 6
      local spec = { motif = motif, t = i / 40, hit = 0.42, ox = a[1], oy = a[2], x = b[1], y = b[2], palette = type_, scale = 1,
        weight = weight, strikes = i % 4 + 1, variant = i * 37 % 256, seed = i, span = Motif.spanOf(weight), delivery = way == 3 and "self" or "burst" }
      calls, log = 0, {}
      local ok, why = pcall(Scene.play, spec)
      check(ok, motif .. " as " .. type_ .. " at " .. spec.t, why)
      seen = seen + calls
      if i % 10 == 3 and ok then
        local first = log
        log = {}
        local again, trouble = pcall(Scene.play, spec)
        check(again, motif .. " plays again", trouble)
        local same = #first == #log
        for k = 1, #first do same = same and first[k] == log[k] end
        check(same, motif .. " is the same frame twice")
      end
    end
  end
  check(seen > 100, motif .. " shows something")
end
check(not Scene.has("nonsense") and not Scene.has(nil), "no scene for what is not one")
check(Vfx.palette("FIRE") ~= nil, "types have their colors")

print(("move_stage: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
