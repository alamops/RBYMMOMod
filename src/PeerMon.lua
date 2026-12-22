-- Another seat's monsters in a co-op fight, whatever mods brought them.
--
-- A 2-on-2 opens by everybody posting their party in the engine's own link
-- codec and everybody rebuilding the other seats from it (src/Coop.lua
-- `startBattle`).  That codec is a cable trade's: it refuses what the
-- receiving copy cannot hold.  Gen 3's stops at the carts' last species, move
-- and item and wants the ability to be one of the local species' two; Red's
-- and Gold's want a local species record.  So one modded monster on any seat
-- -- a WoobleDex Pokemon, a cart one with a newer move or ability, the wild
-- one a party walked into -- ended the whole fight before it began ("Someone's
-- team couldn't be read"), even with the mod on every side.
--
-- The seats rebuilt here are only looked at.  The hub referees the fight off
-- the sheet each owner uploads (Sheet3 / MediatedBattle.snapshotMons), a
-- trade never comes through here, and what a fight writes home it writes to
-- its owner's own party.  So the rule can be the opposite of a trade's: a
-- monster this copy cannot fully describe is described as well as it can be.
--
--   * the engine's codec first, and its answer kept whenever it has one: a
--     fight between copies without content mods never gets past this line;
--   * else, when this copy has the species, the monster rebuilt from its own
--     tables (on Gen 3 matched by National Dex number, Sheet3.localSpecies --
--     two species mods may use one slot for two Pokemon);
--   * else a stand-in: a local species' picture (Config.STAND_IN_*) under the
--     monster's real name, with the HP its owner states.
--
-- What the last two need and the codec does not carry rides beside it in one
-- extra key, `mmo` (`describe`), written only for a monster past the carts'
-- own tables.  Every value in it is read from the sender's running game; none
-- is listed here.  The engine's codec ignores the key.
--
-- A rebuilt Gen 3 monster is stamped `speciesNum` / `speciesNational`, the
-- numbers its owner calls it by, because those are what the referee's events
-- name.  A stand-in also carries `foreign`, what an award needs to price it
-- on a copy that has no species record to read.

local need, mod = ...
local Config = need("Config")
local Wire = need("Wire")
local Gen = need("Gen")
local Gen3 = need("Gen3")
local Sheet3 = need("Sheet3")
local MonArt = need("MonArt")

local M = {}

local function whole(value, low, high)
  local n = tonumber(value)
  if not n or n ~= n or n ~= math.floor(n) or n < low or n > high then return nil end
  return n
end

-- The last National Dex number of the Red and Gold carts: a species past it
-- (or with none) is a mod's.
local CART_DEX = { [1] = 151, [2] = 251 }

-- Whether another species holds this one's Dex number: a mod's regional form
-- keeps its base's.  Which of the two is the cart's is not on the record, so
-- both are described; for the cart one the extra key is simply never read.
local function sharesDex(dex, species, number)
  for id, def in pairs(dex) do
    if id ~= species and type(def) == "table" and tonumber(def.dex) == number then
      return true
    end
  end
  return false
end

-- The experience yield a peer states, held to the most this copy will pay.
local function yieldOf(value)
  local n = whole(value, 0, math.huge)
  return n and math.min(n, Config.PEER_YIELD_MAX) or nil
end

-- ------- the sender's half

-- Gen 3: is there anything about this monster the codec drops or another copy
-- may refuse?
local function pastCart3(mon, species)
  if species > Config.GEN3_SPECIES_LAST then return true end
  if Sheet3.heldItemOf(mon) > Config.GEN3_ITEM_LAST then return true end
  if Sheet3.abilityOf(mon, species, Gen3.speciesInfo(species)) > Config.GEN3_ABILITY_LAST then
    return true
  end
  for i = 1, 4 do
    local id = Sheet3.moveAt(mon, i)
    if id and id > Config.GEN3_MOVE_LAST then return true end
  end
  return false
end

local function describe3(mon)
  local species = Sheet3.speciesOf(mon)
  if not species or not pastCart3(mon, species) then return nil end
  local info = Gen3.speciesInfo(species)
  if not info then return nil end
  local item = Sheet3.heldItemOf(mon)
  return {
    nat = Gen3.national(species),
    name = Sheet3.wireName(info.name or ""),
    maxHp = whole(mon.maxHp, 1, Wire.HP_MAX),
    ability = Sheet3.abilityOf(mon, species, info),
    item = item,
    itemName = item > 0 and Sheet3.wireName(Gen3.itemName(item) or "", "move") or nil,
    yield = yieldOf(info.expYield),
  }
end

local function describe12(game, mon, generation)
  local dex = game and game.data and game.data.pokemon
  local def = type(dex) == "table" and dex[mon.species] or nil
  if type(def) ~= "table" then return nil end
  local number = tonumber(def.dex)
  if number and number >= 1 and number <= CART_DEX[generation]
      and not sharesDex(dex, mon.species, number) then
    return nil
  end
  local base = {}
  for key, value in pairs(type(def.baseStats) == "table" and def.baseStats or {}) do
    if type(key) == "string" then base[key] = whole(value, 1, 255) end
  end
  return {
    name = Wire.name(def.name or mon.species),
    maxHp = whole(type(mon.stats) == "table" and mon.stats.hp, 1, Wire.HP_MAX),
    yield = yieldOf(def.baseExp),
    base = base,
  }
end

-- What the codec's `packed` leaves out about `mon`, or nil when it says it all.
function M.describe(game, mon)
  if type(mon) ~= "table" then return nil end
  local generation = Gen.generation(game)
  local ok, out
  if generation == 3 then
    ok, out = pcall(describe3, mon)
  else
    ok, out = pcall(describe12, game, mon, generation)
  end
  return ok and out or nil
end

-- ------- the receiver's half

-- The extra key off the wire, every field re-read; nil when there is none.
local function readExtra(packed)
  local raw = packed.mmo
  if type(raw) ~= "table" then return nil end
  local base
  if type(raw.base) == "table" then
    base = {}
    for _, key in ipairs({ "hp", "attack", "defense", "speed", "special",
                           "specialAttack", "specialDefense" }) do
      base[key] = whole(raw.base[key], 1, 255)
    end
  end
  return {
    nat = whole(raw.nat, 1, Config.GEN3_SPECIES_MAX),
    name = Wire.name(raw.name),
    maxHp = whole(raw.maxHp, 1, Wire.HP_MAX),
    ability = whole(raw.ability, 0, Config.GEN3_ABILITY_MAX),
    item = whole(raw.item, 0, Config.GEN3_ITEM_MAX),
    itemName = Wire.moveName(raw.itemName),
    yield = yieldOf(raw.yield),
    base = base,
  }
end

-- The local species number drawn for a Gen 3 monster this copy does not have.
function M.standIn3()
  for _, nat in ipairs(Config.STAND_IN_NATIONAL or {}) do
    local species = Gen3.speciesFromNational(nat)
    if species and Gen3.speciesInfo(species) then return species end
  end
  return nil
end

-- The local number to draw and describe the owner's species `num` under, and
-- whether it is a stand-in.  nil when even the stand-in is missing.
function M.localSpecies3(num, nat, name)
  local here = Sheet3.localSpecies({ speciesNum = num, speciesNational = nat, speciesName = name })
  if here then return here, false end
  here = M.standIn3()
  return here, here ~= nil
end

local function setHp(mon, maxHp, hp)
  if maxHp then
    mon.maxHp = maxHp
    if type(mon.stats) == "table" then mon.stats.hp = maxHp end
  end
  local top = tonumber(mon.maxHp) or (type(mon.stats) == "table" and tonumber(mon.stats.hp)) or 1
  mon.hp = math.max(0, math.min(top, math.floor(tonumber(hp) or top)))
end

local function rebuild3(packed, extra)
  local num = whole(packed.species, 1, Config.GEN3_SPECIES_MAX)
  if not num or packed.isEgg then return nil end
  extra = extra or {}
  local here, standIn = M.localSpecies3(num, extra.nat, extra.name)
  if not here then return nil end
  -- The codec's rows are { id, pp, ppUps }; a plain id list is read too.
  local moves = {}
  for i, row in ipairs(type(packed.moves) == "table" and packed.moves or {}) do
    if i > 4 then break end
    local entry = type(row) == "table" and row or { id = row }
    local id = whole(entry.id, 1, Config.GEN3_MOVE_MAX)
    local info = id and Gen3.moveInfo(id)
    if info then
      local base = math.floor(tonumber(info.pp) or 0)
      local top = base + math.floor(base * 20 * (whole(entry.ppUps, 0, 3) or 0) / 100)
      moves[#moves + 1] = { num = id, maxPp = top,
        pp = math.min(top, whole(entry.pp, 0, 255) or top) }
    end
  end
  local status = packed.status
  if type(status) ~= "string" or status == "" then status = nil end
  local mon = Sheet3.monFromSheet({
    speciesNum = here,
    speciesNational = Gen3.national(here),
    speciesName = Gen3.speciesName(here),
    level = packed.level,
    personality = packed.personality,
    ivs = packed.ivs, evs = packed.evs,
    moves = moves,
    ability = extra.ability or packed.ability,
    heldItem = extra.item or packed.item,
    itemName = extra.itemName,
    gender = packed.gender,
    friendship = packed.friendship,
    otId = packed.otId,
    status = status,
  }, nil, { looksOnly = true })
  if not mon then return nil end
  mon.otSecretId = whole(packed.otSecretId, 0, 65535)
  mon.nickname = Wire.name(packed.nickname) or ""
  setHp(mon, extra.maxHp, packed.hp)
  mon.speciesNum, mon.speciesNational, mon.speciesName = num, extra.nat, extra.name
  if standIn then
    if mon.nickname == "" then mon.nickname = extra.name or "POKEMON" end
    mon.foreign = { id = num, yield = extra.yield }
  end
  return mon
end

-- One Gen 3 seat's monster, or nil when nothing can be drawn for it.
function M.unpack3(Protocol, game, packed)
  if type(packed) ~= "table" then return nil end
  local extra = readExtra(packed)
  if not extra then
    local ok, mon = pcall(Protocol.unpackMon3, game and game.data, packed, { strict = true })
    if ok and type(mon) == "table" then return mon end
  end
  local ok, mon = pcall(rebuild3, packed, extra)
  return ok and mon or nil
end

-- One Red / Gold seat's monster.  `unpack` is the engine's codec for this
-- boot.  It already drops a move this copy has no record of (TACKLE for a
-- monster left with none) and rebuilds the rest, so only a missing species
-- needs anything more.
function M.unpack12(unpack, game, packed)
  if type(packed) ~= "table" then return nil end
  local data = game and game.data
  local ok, mon = pcall(unpack, data, packed, {})
  if ok and type(mon) == "table" then return mon end
  local species = packed.species
  if type(species) ~= "string" or species == "" or MonArt.known(data, species) then return nil end
  local alt = MonArt.standIn(data)
  if not alt then return nil end
  local copy = {}
  for key, value in pairs(packed) do copy[key] = value end
  copy.species = alt
  ok, mon = pcall(unpack, data, copy, {})
  if not (ok and type(mon) == "table") then return nil end
  local extra = readExtra(packed) or {}
  local name = extra.name or Wire.name(species) or alt
  if mon.name ~= nil then mon.name = name end
  if mon.nickname == nil or mon.nickname == "" then mon.nickname = name end
  setHp(mon, extra.maxHp, packed.hp)
  mon.foreign = { id = species, yield = extra.yield, base = extra.base }
  return mon
end

-- ------- reading a rebuilt monster back

-- The first monster on these seats `test` answers true for.
local function find(slots, test)
  for _, slot in ipairs(type(slots) == "table" and slots or {}) do
    for _, mon in ipairs(type(slot.party) == "table" and slot.party or {}) do
      if type(mon) == "table" and test(mon) then return mon end
    end
  end
  return nil
end

-- The monster on these seats its owner calls species `num` (Gen 3), or nil.
-- One of this copy's own, or one the engine's codec rebuilt, carries no stamp:
-- its number is the local one.
function M.bySpeciesNum(slots, num)
  num = tonumber(num)
  if not num then return nil end
  return find(slots, function(mon) return tonumber(mon.speciesNum or mon.species) == num end)
end

-- What Red's and Gold's award reads off a fallen species' record, for one
-- this copy has no record of: { baseExp, baseStats }.  nil when its owner did
-- not say, and the award is then not paid, as before.
function M.foreignDef(slots, id)
  if type(id) ~= "string" then return nil end
  local mon = find(slots, function(m)
    return type(m.foreign) == "table" and m.foreign.id == id
  end)
  local foreign = mon and mon.foreign
  if not (foreign and foreign.yield and foreign.base) then return nil end
  local base = foreign.base
  for _, key in ipairs({ "hp", "attack", "defense", "speed" }) do
    if not base[key] then return nil end
  end
  local special = base.special or base.specialAttack
  if not special then return nil end
  return { baseExp = foreign.yield, baseStats = {
    hp = base.hp, attack = base.attack, defense = base.defense, speed = base.speed,
    special = special,
    specialAttack = base.specialAttack or special,
    specialDefense = base.specialDefense or special,
  } }
end

return M
