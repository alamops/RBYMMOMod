-- Sprite mods on the MMO battle screens (issue #115).
--
-- WoobleDex adds species past #151 with a "?" placeholder pic, and
-- WoobleSpritePack draws their real art by wrapping the engine's own battle
-- screen -- which the arena and the classic stage are not. src/MonArt.lua asks
-- the sprite mod directly instead. This suite pins the three ways a player can
-- show up, which is the whole point of the change:
--
--   * no sprite mod at all      -- nothing answers, every caller keeps the
--                                  vanilla pic it resolved before;
--   * a sprite mod installed    -- its art is used, from the `battle.mon_pic`
--                                  hook or its `frontArt` export, fitted to
--                                  the cart's box on the classic stage;
--   * a peer's species unknown  -- this copy draws the stand-in (DITTO), not
--                                  an empty seat.
--
-- Run: luajit mods/rby_mmo/tests/sprite_mods.lua   (from the engine checkout root)

package.path = "./?.lua;./?/init.lua;" .. package.path

local T = require("tests.modkit")
local check, eq = T.check, T.eq

local MOD_PATH = "mods/rby_mmo"
do
  local invoked = arg and arg[0]
  local dir = invoked and invoked:match("^(.*)[/\\]tests[/\\][^/\\]+$")
  if dir and dir ~= "" then
    local handle = io.open(dir .. "/src/Gen.lua", "rb")
    if handle then
      handle:close()
      MOD_PATH = dir
    end
  end
end

-- ------------------------------------------------------------------
-- a headless LOVE just big enough for MonArt.fit
-- ------------------------------------------------------------------

local function fakeImage(w, h)
  return {
    w = w, h = h,
    getDimensions = function(self) return self.w, self.h end,
    getWidth = function(self) return self.w end,
    getHeight = function(self) return self.h end,
    setFilter = function() end,
  }
end

local drawn = {}
local graphicsDepth = 0
local fakeLove = {
  graphics = {
    newCanvas = function(w, h) return fakeImage(w, h) end,
    push = function() graphicsDepth = graphicsDepth + 1 end,
    pop = function() graphicsDepth = graphicsDepth - 1 end,
    setCanvas = function() end,
    clear = function() end,
    setColor = function() end,
    origin = function() end,
    draw = function(img, x, y, r, sx, sy)
      drawn[#drawn + 1] = { img = img, x = x, y = y, sx = sx, sy = sy }
    end,
  },
}

-- ------------------------------------------------------------------
-- the hook chain and the other mods, under test control
-- ------------------------------------------------------------------

local hookChain = nil  -- function(img, ctx) -> img, or nil for "no subscriber"
local hookCtxs = {}
package.loaded["src.mods.Runtime"] = {
  wantsHook = function(name) return name == "battle.mon_pic" and hookChain ~= nil end,
  call = function(name, vanilla, img, ctx)
    hookCtxs[#hookCtxs + 1] = ctx
    if name == "battle.mon_pic" and hookChain then return hookChain(img, ctx) end
    return vanilla(img, ctx)
  end,
}

local installed = {}  -- id -> exports
local stubMod = {
  id = "rby_mmo",
  path = MOD_PATH,
  exports = {},
  log = { info = function() end, warn = function() end, error = function() end },
  find = function(first, second)
    local id = second == nil and first or second
    local ex = installed[id]
    if not ex then return nil end
    return { id = id, version = "1.0.0", exports = ex }
  end,
}

local function resolver()
  local loadstr = loadstring or load
  local cache = {}
  local function need(name)
    if cache[name] then return cache[name] end
    local handle = io.open(MOD_PATH .. "/src/" .. name .. ".lua", "rb")
    if not handle then error("missing module " .. name, 0) end
    local body = handle:read("*a")
    handle:close()
    local chunk = assert(loadstr(body, "@" .. name .. ".lua"))
    cache[name] = chunk(need, stubMod)
    return cache[name]
  end
  return need
end

local need = resolver()
local Config = need("Config")
local MonArt = need("MonArt")

local DATA = {
  pokemon = {
    PIKACHU = { name = "PIKACHU", spriteFront = "front/pikachu.png" },
    DITTO = { name = "DITTO", spriteFront = "front/ditto.png" },
    SPRIGATITO = { name = "SPRIGATITO", spriteFront = "wooble/placeholder.png" },
  },
}

local function reset()
  MonArt.reset()
  hookChain, hookCtxs, installed, drawn = nil, {}, {}, {}
end

-- ------------------------------------------------------------------
-- 1. no sprite mod: nothing answers, nothing is drawn
-- ------------------------------------------------------------------

rawset(_G, "love", fakeLove)
reset()
eq(MonArt.modPic("PIKACHU", { data = DATA }), nil,
  "no sprite mod: no art, the caller keeps its vanilla pic")
eq(MonArt.stagePic("PIKACHU", 1, { side = "front", data = DATA }), nil,
  "no sprite mod: the classic stage keeps its vanilla pic")
eq(MonArt.arenaPic("PIKACHU", { data = DATA }), nil,
  "no sprite mod: the arena keeps its vanilla pic")
eq(#hookCtxs, 0, "no subscriber: the hook is never raised (Runtime.wantsHook)")
eq(#drawn, 0, "no sprite mod: no canvas is drawn")

-- ------------------------------------------------------------------
-- 2. the stand-in for a monster this copy has never heard of
-- ------------------------------------------------------------------

eq(MonArt.drawKey(DATA, "PIKACHU"), "PIKACHU", "a known species draws as itself")
local key, standIn = MonArt.drawKey(DATA, "MEOWSCARADA")
eq(key, "DITTO", "a species this dex lacks draws as the stand-in")
eq(standIn, true, "...and says so")
eq(MonArt.drawKey({ pokemon = { PIKACHU = {} } }, "MEOWSCARADA"), "MEOWSCARADA",
  "no stand-in in this dex either: the key is handed back unchanged")
eq(MonArt.drawKey(nil, "PIKACHU"), "PIKACHU", "no data: the key is handed back")
eq(Config.STAND_IN_SPECIES[1], "DITTO", "DITTO is the first stand-in")

-- ------------------------------------------------------------------
-- 3. a sprite mod answering the battle.mon_pic hook
-- ------------------------------------------------------------------

reset()
local art = fakeImage(96, 80)
hookChain = function(img, ctx)
  if ctx.natural == true and ctx.species == "SPRIGATITO" then return art end
  return img
end
eq(MonArt.arenaPic("SPRIGATITO", { data = DATA }), art,
  "hook: the arena gets the sprite mod's art at its own size")
local ctx = hookCtxs[1]
check(ctx and ctx.natural == true, "hook: asked at natural size, the seam's contract")
check(ctx and ctx.side == "front" and ctx.kind == "battle",
  "hook: a battle front pic was asked for")
check(ctx and type(ctx.mon) == "table" and ctx.mon.species == "SPRIGATITO",
  "hook: a mon-shaped ctx.mon for a seat with no save mon behind it")
eq(ctx and ctx.shiny, nil, "hook: shiny left to the sprite mod when unknown")
eq(MonArt.arenaPic("PIKACHU", { data = DATA }), nil,
  "hook: a species the sprite mod passes on keeps the vanilla pic")
local asked = #hookCtxs
MonArt.arenaPic("SPRIGATITO", { data = DATA })
MonArt.arenaPic("PIKACHU", { data = DATA })
eq(#hookCtxs, asked, "hits and misses are cached: not asked again every frame")

local front = MonArt.stagePic("SPRIGATITO", 1, { side = "front", data = DATA })
check(front ~= nil and front ~= art, "stage: a canvas, not the raw art")
eq(front and front.w, 56, "stage: Red's front box is 56 wide")
eq(front and front.h, 56, "stage: ...and 56 tall")
check(MonArt.isNative(front), "stage: marked as drawn at 1x")
check(not MonArt.isNative(art), "the raw art is not marked")
local blit = drawn[#drawn]
check(blit and blit.img == art, "stage: the art is drawn into the canvas")
eq(blit and blit.sx, 56 / 96, "stage: scaled down to fit the wider side")
eq(blit and blit.y + 80 * blit.sx, 56, "stage: feet on the box's bottom row")
eq(graphicsDepth, 0, "stage: the graphics state is popped")

local back = MonArt.stagePic("SPRIGATITO", 1, { side = "back", data = DATA })
eq(back and back.w, 64, "stage: Red's back pic box is 64 (the cart's 28x28 at 2x)")
local back2 = MonArt.stagePic("SPRIGATITO", 2, { side = "back", data = DATA })
eq(back2 and back2.w, 48, "stage: Gold's back pic box is 48")
eq(hookCtxs[#hookCtxs].side, "back", "stage: the back is asked for as a back")
eq(MonArt.stagePic("SPRIGATITO", 3, { side = "front", data = DATA }), nil,
  "Gen 3: no classic box here (its sprite mods wrap the pics Gen3 draws)")

-- small art is never blown up
reset()
local small = fakeImage(40, 30)
hookChain = function() return small end
MonArt.stagePic("PIKACHU", 1, { side = "front", data = DATA })
eq(drawn[#drawn] and drawn[#drawn].sx, 1, "stage: art smaller than the box keeps 1x")
eq(drawn[#drawn] and drawn[#drawn].x, 8, "stage: ...centred across")

-- the save mon and its shiny flag ride the ctx for the seats this client owns
reset()
hookChain = function(img) return art end
local own = { species = "PIKACHU", shiny = true }
MonArt.arenaPic("PIKACHU", { mon = own, shiny = true, data = DATA })
eq(hookCtxs[1].mon, own, "own seat: the save mon is ctx.mon")
eq(hookCtxs[1].shiny, true, "own seat: shiny stated")
MonArt.arenaPic("DITTO", { mon = own, data = DATA })
check(hookCtxs[2].mon ~= own and hookCtxs[2].mon.species == "DITTO",
  "a save mon of another species is not handed in as ctx.mon")

-- ------------------------------------------------------------------
-- 4. a sprite mod with the frontArt export and no hook
-- ------------------------------------------------------------------

reset()
local exported = fakeImage(64, 64)
installed["g9-battle-sprites"] = {
  frontArt = function(mon)
    if mon.species == "SPRIGATITO" then return exported, 64, 64 end
    return nil
  end,
}
eq(MonArt.arenaPic("SPRIGATITO", { data = DATA }), exported,
  "export: frontArt answers when no mod answers the hook")
eq(MonArt.stagePic("SPRIGATITO", 1, { side = "back", data = DATA }), nil,
  "export: frontArt is a front, never handed out as a back")

-- ------------------------------------------------------------------
-- 5. a sprite mod that throws costs its own art, never the seat
-- ------------------------------------------------------------------

reset()
hookChain = function() error("boom") end
installed["g9-battle-sprites-gen3"] = { frontArt = function() error("boom") end }
local ok, got = pcall(MonArt.arenaPic, "SPRIGATITO", { data = DATA })
check(ok, "a throwing sprite mod does not raise")
eq(got, nil, "...and answers nothing, so the vanilla pic stays")
hookChain = function() return "not an image" end
MonArt.reset()
eq(MonArt.arenaPic("SPRIGATITO", { data = DATA }), nil,
  "a hook answering something that is not an image is ignored")

-- no LOVE (the headless loader): the stage keeps its vanilla pic
reset()
hookChain = function() return art end
rawset(_G, "love", nil)
eq(MonArt.stagePic("SPRIGATITO", 1, { side = "front", data = DATA }), nil,
  "no LOVE: nothing to fit into, the stage keeps its vanilla pic")
rawset(_G, "love", fakeLove)

-- ------------------------------------------------------------------
-- 6. MediatedBattle's classic stage takes it
-- ------------------------------------------------------------------

local okM, Mediated = pcall(need, "MediatedBattle")
check(okM and type(Mediated) == "table", "MediatedBattle loads with MonArt in its graph")
if okM and type(Mediated) == "table" then
  reset()
  hookChain = function(img, c)
    if c.species == "SPRIGATITO" or c.species == "DITTO" then return art end
    return img
  end
  local function screen(slot)
    return setmetatable({
      game = { data = DATA, save = { party = {} } },
      slots = { slot },
      mine = {},
      active = 1,
      _generation = 1,
    }, { __index = Mediated })
  end
  local foe = { species = "SPRIGATITO", speciesId = "SPRIGATITO", hp = 10, maxHp = 10 }
  local s = screen(foe)
  local okR, err = pcall(Mediated.refreshSlotSprite, s, 1, false)
  check(okR, "refreshSlotSprite runs: " .. tostring(err))
  check(foe.sprite ~= nil and MonArt.isNative(foe.sprite),
    "classic stage: a WoobleDex foe wears the sprite mod's art, not the placeholder")
  eq(foe.sprite and foe.sprite.w, 56, "classic stage: in the cart's front box")
  local x, y, scale = Mediated.playerPicXY(s, foe.sprite)
  eq(scale, 1, "classic stage: a fitted pic is drawn at 1x, not Red's 2x back scale")

  -- the arena seat: the art at its own size
  local seatSlot = { species = "SPRIGATITO", hp = 10, maxHp = 10 }
  local okF, pic = pcall(Mediated.seatFront, s, "SPRIGATITO", nil, seatSlot, false)
  check(okF, "seatFront runs: " .. tostring(pic))
  eq(pic, art, "arena: a WoobleDex foe wears the sprite mod's art")

  -- a peer's species this copy has no record of: the stand-in is asked for
  reset()
  hookChain = function(img, c)
    if c.species == "DITTO" then return art end
    return img
  end
  local stranger = { species = "MEOWSCARADA", speciesId = "MEOWSCARADA", hp = 10, maxHp = 10 }
  local s2 = screen(stranger)
  pcall(Mediated.refreshSlotSprite, s2, 1, false)
  check(stranger.sprite ~= nil, "unknown species: the seat is drawn, not left empty")
  eq(hookCtxs[1] and hookCtxs[1].species, "DITTO", "unknown species: drawn as the stand-in")
end

-- ------------------------------------------------------------------
-- 7. Gold / Silver / Crystal: the same ladder, Gold's boxes
-- ------------------------------------------------------------------

if okM and type(Mediated) == "table" then
  local function screen2(slot)
    return setmetatable({
      game = { data = DATA, save = { party = {} }, generation = 2 },
      slots = { slot },
      mine = {},
      active = 1,
      _generation = 2,
    }, { __index = Mediated })
  end
  reset()
  hookChain = function(img, c)
    if c.species == "SPRIGATITO" or c.species == "DITTO" then return art end
    return img
  end
  local foe2 = { species = "SPRIGATITO", speciesId = "SPRIGATITO", hp = 10, maxHp = 10 }
  local g2 = screen2(foe2)
  local okR2, err2 = pcall(Mediated.refreshSlotSprite, g2, 1, false)
  check(okR2, "Gen 2 refreshSlotSprite runs: " .. tostring(err2))
  check(foe2.sprite ~= nil and MonArt.isNative(foe2.sprite),
    "Gen 2 classic stage: the foe wears the sprite mod's art")
  eq(foe2.sprite and foe2.sprite.w, 56, "Gen 2 classic stage: Gold's 56 front box")

  local mine2 = { species = "SPRIGATITO", speciesId = "SPRIGATITO", hp = 10, maxHp = 10 }
  local g2b = screen2(mine2)
  pcall(Mediated.refreshSlotSprite, g2b, 1, true)
  eq(mine2.sprite and mine2.sprite.w, 48, "Gen 2 classic stage: our back in Gold's 48 box")
  local _, _, scale2 = Mediated.playerPicXY(g2b, mine2.sprite)
  eq(scale2, 1, "Gen 2 classic stage: drawn at 1x")

  local okF2, pic2 = pcall(Mediated.seatFront, g2, "SPRIGATITO", nil,
    { species = "SPRIGATITO", hp = 10, maxHp = 10 }, false)
  check(okF2, "Gen 2 seatFront runs: " .. tostring(pic2))
  eq(pic2, art, "Gen 2 arena: the sprite mod's art")

  reset()
  hookChain = function(img, c)
    if c.species == "DITTO" then return art end
    return img
  end
  local stranger2 = { species = "MEOWSCARADA", speciesId = "MEOWSCARADA", hp = 10, maxHp = 10 }
  pcall(Mediated.refreshSlotSprite, screen2(stranger2), 1, false)
  check(stranger2.sprite ~= nil, "Gen 2 unknown species: the seat is drawn")
  eq(hookCtxs[1] and hookCtxs[1].species, "DITTO", "Gen 2 unknown species: as the stand-in")

  -- no sprite mod on Gold: nothing from MonArt, the vanilla ladder runs
  reset()
  local plain = { species = "PIKACHU", speciesId = "PIKACHU", hp = 10, maxHp = 10 }
  pcall(Mediated.refreshSlotSprite, screen2(plain), 1, false)
  check(not MonArt.isNative(plain.sprite), "Gen 2, no sprite mod: the vanilla pic path, untouched")
  eq(#hookCtxs, 0, "Gen 2, no sprite mod: the hook is never raised")
end

rawset(_G, "love", nil)
T.finish("rby_mmo sprite mods")
