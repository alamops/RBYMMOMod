-- Monster pics for the MMO battle screens, whatever art the player installed.
--
-- The arena and the classic stage do not run on the engine's own battle
-- screen, so a sprite mod that draws by wrapping that screen never reaches
-- them. WoobleSpritePack (g9-battle-sprites-gen3) is the case that showed it
-- (issue #115): on Red / Gold it swaps `battler.sprite` inside
-- `BattleState.drawPicsLayer` and answers nothing through `pokemon.sprite`,
-- so the pic `BattleState.makeBattler` hands back is the species record's own
-- -- for a WoobleDex species past #151 that is WoobleDex's "?" placeholder.
--
-- The ladder, best first, and every rung optional:
--
--   1. The `battle.mon_pic` hook chain, asked at natural size
--      (`ctx.natural = true`). Not an engine hook: the community seam sprite
--      mods answer for screens that are not the game's own (WoobleSpritePack
--      on every generation, NaviPlay asks it). Whoever subscribes answers;
--      with no subscriber nothing is allocated (`Runtime.wantsHook`).
--   2. `exports.frontArt(mon)` of a known sprite mod (Config.SPRITE_MOD_IDS)
--      -- the export g9-battle-sprites gave its readers -- for a front pic
--      when no mod answered the hook.
--   3. nil: the caller keeps the pic it already resolves (`makeBattler`,
--      `pokemon.sprite`), which is the vanilla look with no sprite mod.
--
-- And for a monster this copy has no record of at all -- a peer runs a
-- species mod (WoobleDex) and this player does not -- `standIn` names the
-- local species drawn in its place (Config.STAND_IN_SPECIES, DITTO first), so
-- the seat shows a monster rather than an empty box. Its nameplate still
-- prints the real name, which rides the wire as prose.
--
-- Nothing here raises: a sprite mod that throws costs its own art, never the
-- seat.

local need, mod = ...
local Config = need("Config")

local M = {}

-- Pics this module made for a classic-stage box: they are already at the
-- size the stage draws, so the 2x a Gen 1 back pic gets would double them
-- (`M.isNative`, read by MediatedBattle:playerPicXY).
local native = setmetatable({}, { __mode = "k" })

-- "species|side|shiny|box" -> Image | false. A miss is remembered so a seat
-- with no art does not ask every sprite mod again every frame.
local cache = {}

function M.reset()
  cache = {}
end

local function runtime()
  local ok, Runtime = pcall(require, "src.mods.Runtime")
  if ok and type(Runtime) == "table" and type(Runtime.call) == "function" then
    return Runtime
  end
  return nil
end

local function isImage(v)
  if type(v) == "userdata" then return true end
  return type(v) == "table" and type(v.getDimensions) == "function"
end

local function passThrough(img) return img end

-- The species record a key names on this copy, or nil.
function M.known(data, species)
  if type(species) ~= "string" or species == "" then return false end
  local dex = type(data) == "table" and data.pokemon or nil
  return type(dex) == "table" and type(dex[species]) == "table" or false
end

-- The local species drawn for a monster this copy does not know. nil when
-- none of the stand-ins is in this dex either.
function M.standIn(data)
  for _, id in ipairs(Config.STAND_IN_SPECIES or {}) do
    if M.known(data, id) then return id end
  end
  return nil
end

-- The key to draw `species` under: itself when this copy knows it, else the
-- stand-in. Second return is true when it is a stand-in.
function M.drawKey(data, species)
  if M.known(data, species) then return species, false end
  local alt = M.standIn(data)
  if alt then return alt, true end
  return species, false
end

-- Rung 1: the `battle.mon_pic` chain.
local function hookPic(ctx)
  local Runtime = runtime()
  if not Runtime then return nil end
  if type(Runtime.wantsHook) == "function" then
    local ok, wants = pcall(Runtime.wantsHook, "battle.mon_pic")
    if not (ok and wants) then return nil end
  end
  local ok, img = pcall(Runtime.call, "battle.mon_pic", passThrough, nil, ctx)
  if ok and isImage(img) then return img end
  return nil
end

-- Rung 2: a known sprite mod's `frontArt` export.
local function exportPic(mon, side)
  if side ~= "front" then return nil end
  if not (mod and type(mod.find) == "function") then return nil end
  for _, id in ipairs(Config.SPRITE_MOD_IDS or {}) do
    local okF, handle = pcall(mod.find, id)
    local ex = okF and type(handle) == "table" and handle.exports or nil
    if type(ex) == "table" and type(ex.frontArt) == "function" then
      local ok, img = pcall(ex.frontArt, mon)
      if ok and isImage(img) then return img end
    end
  end
  return nil
end

-- The art a sprite mod draws for `species`, at its own size, or nil.
-- opts: side ("front" | "back"), mon (the save mon when this client owns it;
-- its species must be `species`), shiny (boolean, when known), data.
function M.modPic(species, opts)
  if type(species) ~= "string" or species == "" then return nil end
  opts = opts or {}
  local side = opts.side == "back" and "back" or "front"
  local mon = opts.mon
  if type(mon) ~= "table" or mon.species ~= species then
    mon = { species = species }
  end
  local ctx = {
    species = species,
    side = side,
    mon = mon,
    kind = "battle",
    natural = true,
    data = opts.data,
  }
  if opts.shiny ~= nil then ctx.shiny = opts.shiny and true or false end
  return hookPic(ctx) or exportPic(mon, side)
end

-- `img` drawn into a w x h canvas: scaled down to fit (never up), centred
-- across, its feet on the bottom row -- the box a cart pic fills. Returns the
-- canvas, or nil when there is no LOVE graphics to draw with.
function M.fit(img, w, h)
  if not isImage(img) then return nil end
  local g = love and love.graphics
  if not (g and g.newCanvas and g.setCanvas and g.push and g.pop) then return nil end
  local okD, iw, ih = pcall(img.getDimensions, img)
  if not (okD and type(iw) == "number" and type(ih) == "number"
          and iw > 0 and ih > 0) then
    return nil
  end
  local s = math.min(1, w / iw, h / ih)
  local canvas = nil
  local ok = pcall(function()
    canvas = g.newCanvas(w, h)
    g.push("all")
    g.setCanvas(canvas)
    g.clear(0, 0, 0, 0)
    g.setColor(1, 1, 1, 1)
    if g.origin then g.origin() end
    if s < 1 and img.setFilter then
      pcall(function() img:setFilter("linear", "linear") end)
    end
    g.draw(img, math.floor((w - iw * s) / 2), h - ih * s, 0, s, s)
    if img.setFilter then
      pcall(function() img:setFilter("nearest", "nearest") end)
    end
    g.pop()
  end)
  if not ok then
    pcall(g.pop)
    return nil
  end
  if canvas and canvas.setFilter then
    pcall(function() canvas:setFilter("nearest", "nearest") end)
  end
  return canvas
end

-- A sprite mod's pic for the classic stage, fitted to the cart's box for the
-- side (Config.MOD_PIC_BOX[generation][side]), or nil (keep the vanilla pic).
function M.stagePic(species, generation, opts)
  opts = opts or {}
  local side = opts.side == "back" and "back" or "front"
  local boxes = Config.MOD_PIC_BOX and Config.MOD_PIC_BOX[generation]
  local box = boxes and boxes[side]
  if not box then return nil end
  local key = table.concat({ tostring(species), side,
    opts.shiny and "s" or "n", tostring(box) }, "|")
  local hit = cache[key]
  if hit ~= nil then return hit or nil end
  local pic = M.modPic(species, opts)
  local fitted = pic and M.fit(pic, box, box) or nil
  if fitted then native[fitted] = true end
  cache[key] = fitted or false
  return fitted
end

-- A sprite mod's pic for the arena, at its own size (the arena scales every
-- pic to its seat box), or nil.
function M.arenaPic(species, opts)
  opts = opts or {}
  local key = table.concat({ tostring(species), "arena",
    opts.shiny and "s" or "n" }, "|")
  local hit = cache[key]
  if hit ~= nil then return hit or nil end
  local pic = M.modPic(species, opts)
  cache[key] = pic or false
  return pic
end

-- True for a pic `stagePic` made: drawn at 1x on the classic stage.
function M.isNative(img)
  return img ~= nil and native[img] == true
end

return M
