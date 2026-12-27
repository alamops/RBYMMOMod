-- Which place a battle is in, and that place kept for as long as it is wanted.
--
-- The game says where the player stands: the map's own name, its tileset or
-- battle background, whether it is a town, a route, a cave or a room, whether
-- the player is on the water, and the hour.  `M.place` reads those into one of
-- src/TerrainScene.lua's places.  It reads plain words ("CAVE", "FOREST",
-- "GYM"), not a list of maps, so a map a mod adds is read the same way, and
-- nothing about any one place in the games is written here.  Rooms that wear a
-- color take it from the game's own picture of the room.
--
-- Each copy shows its own place: nothing here is on the wire, as nothing about
-- the arena has ever been.

local need, mod = ...
local Stage = need("TerrainStage")
local Scene = need("TerrainScene")

local M = {}
M.Stage, M.Scene = Stage, Scene

M.OPTION = "terrain"
M.OPTION_LABEL = "3D TERRAIN"

function M.wanted()
  local ok, on = pcall(function() return mod.options:get(M.OPTION) end)
  return not (ok and on == false)
end

-- ------- reading the place

-- Is one of `words` a word of `name` ("DARK_CAVE_1F" has CAVE, "CAVERN" has
-- not)?  A word ending in * may go on ("ICE" against "ICE*": ICEFALL).
local function says(name, words)
  if type(name) ~= "string" then return false end
  local s = "_" .. name:upper():gsub("[^A-Z]+", "_") .. "_"
  for _, w in ipairs(words) do
    local open_ = w:sub(-1) == "*"
    if s:find("_" .. (open_ and w:sub(1, -2) or w .. "_"), 1, true) then return true end
  end
  return false
end
M.says = says

local WORDS = {
  hall = { "ELITE", "CHAMPION*", "LEAGUE", "HALL", "PALACE", "CASTLE" },
  machines = { "LAB*", "PLANT", "POWER", "HIDEOUT", "FACTORY", "FACILITY", "GENERATOR", "OFFICE", "HQ", "MACHINE*", "SUBMARINE" },
  graveyard = { "CEMETERY", "GRAVE*", "CRYPT", "TOMB*", "PYRE" },
  icecave = { "ICE", "ICY", "ICEFALL", "FROST*", "FROZEN", "GLACIER" },
  volcano = { "VOLCAN*", "LAVA", "MAGMA", "FIERY", "EMBER", "CRATER" },
  forest = { "FOREST*", "WOODS", "WOOD", "JUNGLE", "GROVE" },
  snow = { "SNOW*", "TUNDRA", "GLACIER" },
  desert = { "DESERT*", "DUNE*", "BADLANDS" },
  beach = { "BEACH*", "SHORE", "SHOAL", "COAST*", "SEASIDE" },
  mountain = { "MOUNTAIN*", "MT", "PEAK", "SUMMIT", "CLIFF*", "CANYON", "PLATEAU", "RIDGE" },
  town = { "TOWN", "CITY", "VILLAGE" },
  cave = { "CAVE*", "TUNNEL", "UNDERGROUND", "MINE", "DUNGEON", "GROTTO", "CHAMBER" },
}

local function any(ctx, kind) return says(ctx.map, WORDS[kind]) or says(ctx.tileset, WORDS[kind]) end

local function first(ctx, kinds, other)
  for _, k in ipairs(kinds) do if any(ctx, k) then return k end end
  return other
end

-- What each of a Gen 3 cart's battle backgrounds is a picture of.
local SHEET = {
  grass = "field", long_grass = "tallgrass", plain = "field", sand = "sand", underwater = "underwater", water = "sea",
  pond = "pond", mountain = "mountain", cave = "cave", building = "room", indoor_1 = "room", indoor_2 = "room",
  gym = "gym", leader = "gym",
}

-- ctx: map (its id), tileset, sheet (Gen 3's background), kind (the arena's
-- "wild" | "indoor" | "gym"), town, cave, surfing (booleans).
function M.place(ctx)
  if type(ctx) ~= "table" then return "meadow" end
  local at = SHEET[ctx.sheet]
  if not at then
    if ctx.kind == "gym" then at = ctx.sheet and "hall" or "gym"
    elseif ctx.cave then at = "cave"
    elseif ctx.kind == "indoor" then at = "room"
    elseif any(ctx, "cave") then at = "cave"
    else at = ctx.surfing and "sea" or "field" end
  end
  if at == "gym" then return any(ctx, "hall") and "hall" or "gym" end
  if at == "cave" or (ctx.cave and at ~= "sea" and at ~= "underwater") then
    return first(ctx, { "icecave", "volcano", "graveyard", "forest", "machines" }, "cave")
  end
  if at == "room" then return first(ctx, { "graveyard", "machines", "hall", "volcano" }, "house") end
  if at == "sand" then return any(ctx, "desert") and "desert" or "beach" end
  if at == "sea" then return first(ctx, { "forest", "town" }) and "pond" or "sea" end
  if at == "field" then
    if ctx.town or any(ctx, "town") then return ctx.sheet == "grass" and "meadow" or "town" end
    return first(ctx, { "graveyard", "forest", "snow", "desert", "volcano", "beach", "mountain" }, "meadow")
  end
  return at
end

function M.light(hour)
  if type(hour) ~= "string" then return "day" end
  hour = hour:upper()
  if hour:find("NIT", 1, true) or hour:find("NIGHT", 1, true) then return "night" end
  if hour:find("MORN", 1, true) or hour:find("EVE", 1, true) or hour:find("DUSK", 1, true) or hour:find("DAWN", 1, true) then return "dusk" end
  return "day"
end

-- A number out of a name: a map keeps its trees.
function M.seed(name)
  local n = 7
  for i = 1, #tostring(name or "") do n = (n * 31 + tostring(name):byte(i)) % 9973 end
  return n
end

local COLORS = { { 0.24, 0.46, 0.74 }, { 0.74, 0.30, 0.26 }, { 0.28, 0.56, 0.38 }, { 0.78, 0.58, 0.22 }, { 0.50, 0.34, 0.70 }, { 0.22, 0.56, 0.60 } }

-- The color a room wears: the strongest in the game's own picture of it (the
-- arena's older backdrop, already made for this fight), evened out so every
-- one of them reads as paint.  Without a picture, one from the map's name.
function M.accent(gfx, picture, seed)
  local own = COLORS[seed % #COLORS + 1]
  if not picture then return own end
  local r, g, b, all = 0, 0, 0, 0
  gfx.push("all")
  local ok = pcall(function()
    gfx.reset()
    local n = 24
    local c = gfx.newCanvas(n, n, { dpiscale = 1 })
    gfx.setCanvas(c); gfx.clear(0, 0, 0, 1)
    gfx.draw(picture, 0, 0, 0, n / picture:getWidth(), n / picture:getHeight())
    gfx.setCanvas()
    local d = c:newImageData()
    for y = 0, n - 1 do for x = 0, n - 1 do
      local pr, pg, pb = d:getPixel(x, y)
      local s = math.max(pr, pg, pb) - math.min(pr, pg, pb)
      if s > 0.15 then r, g, b, all = r + pr * s, g + pg * s, b + pb * s, all + s end
    end end
    c:release()
  end)
  gfx.pop()
  if not ok or all < 6 then return own end
  r, g, b = r / all, g / all, b / all
  local hi, lo = math.max(r, g, b), math.min(r, g, b)
  if hi - lo < 0.08 then return own end
  local function even(v) return 0.24 + 0.48 * (v - lo) / (hi - lo) end
  return { even(r), even(g), even(b) }
end

-- ------- the place a fight is in

local at                    -- the place drawn
local asked                 -- what the fight now on asked for: a table, or false

-- A new fight: ask again where it is.  What is drawn is kept, for the next
-- fight is often in the same place.
function M.reset()
  asked = nil
  M.landed = {}
  if at then Stage.clear(at) end       -- it is a new fight's ground
end

-- The 3D place failed on this machine: the older arena stands in from here on,
-- and the log says so once.
local told = false
local function without()
  asked = false
  if told then return false end
  told = true
  if mod.log then
    mod.log:warn("the 3D battle terrain cannot be drawn here (%s); battles keep the arena made from the "
      .. "game's own tiles. Update the graphics driver, or turn \"%s\" off in the mod's options to stop trying",
      tostring(Stage.fault), M.OPTION_LABEL)
  end
  return false
end

-- Make the fight's place ready, at `k` screen pixels to an arena pixel.
-- `where` answers the ctx of M.place, or nil while the map is not known yet;
-- `picture` answers the older backdrop.  True when `draw` will show one.
function M.prepare(gfx, k, where, picture)
  if asked == false then return false end
  if asked == nil and not M.wanted() then asked = false; return false end
  if not Stage.ready(gfx) then return without() end
  if asked == nil then
    local ctx = where()
    if not ctx then return false end
    local seed = M.seed(ctx.map or ctx.tileset or ctx.sheet)
    asked = { kind = M.place(ctx), light = M.light(ctx.hour), seed = seed, key = nil }
    asked.accent = M.accent(gfx, picture and picture(), seed)
  end
  k = math.max(1, math.min(3, math.ceil(k * 2 - 0.1) / 2))
  local c = asked.accent
  asked.key = asked.key or ("%s|%s|%d|%.2f|%.2f|%.2f"):format(asked.kind, asked.light, asked.seed, c[1], c[2], c[3])
  if at and at.key == asked.key and at.picture and at.k >= k then return true end
  -- The same fight in a bigger window keeps what its moves did to the ground.
  local marks = at and at.key == asked.key and Stage.take(at) or nil
  if at then Stage.release(at); at = nil end
  local ok, s = pcall(Scene.build, asked.kind, asked)
  if not (ok and s) then
    Stage.off(s or asked.kind)
    return without()
  end
  if not Stage.paint(s, k) then return without() end
  s.key, s.scars, at = asked.key, marks, s
  return true
end

-- Moves mark the ground when they land.  `key` names one playing of one move, so
-- it is marked once however many frames show it; `spec` is what plays.
M.landed = {}
function M.land(key, spec, now)
  local last = M.landed[key]
  M.landed[key] = now
  if at == nil or (last and now - last < 4) then return false end
  return Stage.land(at, spec, now)
end

function M.draw(now) return at ~= nil and Stage.show(at, now) end
function M.kind() return asked and asked.kind or nil end

return M
