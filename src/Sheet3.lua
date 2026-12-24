-- The Gen 3 battle sheet, ruleset and bag: what a FireRed / LeafGreen /
-- Emerald client uploads before a mediated fight.
--
-- One builder, three screens.  src/MediatedBattle.lua (1v1, and the wild /
-- 1xNPC fights SoloBattle puts on it), src/CoopBattle.lua (2v2) and
-- src/SoloBattle.lua all describe a Gen 3 monster through here, so a monster
-- cannot be one thing in a 1v1 and another in a co-op fight.  The contract is
-- C4 in docs/plans/gen3-battle-sheet.md (§2 the sheet, §3 the ruleset, §4 the
-- bag); src/BattleSim3/ is its reference reader and `Wire.battleMon`'s Gen 3
-- dialect (T7) its sanitiser.
--
-- ------- why the client builds it
--
-- The hub holds no ROM tables (CLAUDE.md, legal posture): every number a
-- formula needs rides on the sheet or the ruleset, decoded by *this* client
-- from *this* player's cart and thrown away with the battle.  So everything
-- below is read out of the running engine through src/Gen3.lua -- species
-- rows, move rows, item hold effects, the type chart -- and nothing is ever
-- written down here except pret enum values the battle code itself branches
-- on (the bag ids of §4, the Deoxys species number).
--
-- ------- the shape of a Gen 3 mon (read, never assumed)
--
-- A party mon is a plain table (src/core/game3/party.lua giveMon,
-- save_mon.normalize, Protocol.unpackMon3): numeric internal `species`,
-- numeric `moves` with parallel `pp` / `maxPp`, `ivs` / `evs` keyed
-- hp/atk/def/spe/spa/spd, `personality`, numeric `ability`, `gender`
-- "M"/"F"/"U", `heldItem` (or `item`), `friendship` (or `happiness`), the
-- battle stats flat on the mon (`maxHp attack defense speed spAtk spDef`,
-- Pokemon.applyStats) and sometimes again under `stats`.  Every read below
-- tries the shapes the engine writes and falls back to computing the number
-- through Pokemon.calcStats when a mon arrives without it.
--
-- ------- the API (T11 / T12 call these too)
--
--   Sheet3.mon(session, mon, slot, opts)   one C4 sheet, or nil + reason
--   Sheet3.mons(game, party, opts)         any party (NPC trainer, wild mon)
--   Sheet3.party(game, opts)               this player's own session party
--   Sheet3.moves(mon, opts)                C4 move rows for a party mon
--   Sheet3.moveRow(moveId, pp, maxPp, opts) one move row
--   Sheet3.arenaMind(moveId)               the cart's Battle Arena mind rating (Emerald), or nil
--   Sheet3.stampArenaMind(sheets)          ...stamped on built sheets' move rows
--   Sheet3.ruleset(game, opts)             { generation, typeTable, movePool, terrain?, weather?, underwater? }
--   Sheet3.typeTable()  Sheet3.movePool()  the two halves of the ruleset
--   Sheet3.bag(game)                       the §4 bag upload ({ id, count, name })
--   Sheet3.bagEffect(id)                   the sim's own catalog row for an id
--   Sheet3.itemEffect(id)                  the menu's reading of it (ball / needsParty / ...)
--   Sheet3.itemFailsOnFainted(effect)
--   Sheet3.trainerBag(trainer)             an NPC's kit, §4 ids only
--   Sheet3.monFromSheet(sheet, session)    rebuild a party mon from a caught sheet
--   Sheet3.applyToMon(mon, sheet)          write a referee's hp / status / pp onto a party mon
--   Sheet3.hiddenPower(ivs)                (type, power), pret Cmd_hiddenpowercalc
--   Sheet3.displayName(mon, species)       the name the sheet uploads (wire alphabet)
--   Sheet3.localName(mon, species)         the cart's own spelling, for local text
--   Sheet3.wireName(text, limit)           a cart string in the wire's alphabet
--
-- opts: { wild = true } stamps `catchRate`, `safariFleeRate` and `fateful`
-- (the wild seat's sheet only); { arena = true } stamps each move row's
-- `arenaMind` (the Battle Arena's judge, contract C3 of
-- docs/plans/gen3-solo-remaining-fights.md);
-- { link = true } gives Deoxys its link-battle stats -- a fight between two
-- players' carts only (see `statsFor`); every other fight, and the default,
-- is the forme this cart's own battles use.  { own = true } marks this
-- player's own monsters (Sheet3.party sets it): off the link, their sheets
-- carry the obedience check's `traded` / `unfateful` (contract K2 of
-- docs/plans/gen3-badge-rules.md).
--
-- Names that ride the wire are the cart's names spelled in the wire's
-- alphabet (`M.wireName`: é is E, ♂ / ♀ are M / F); the cart's own spelling
-- stays on this client for its own boxes (`M.localName`).
--
-- Nothing here raises: an engine read that throws is a missing field, and a
-- monster this client cannot describe is skipped with a reason rather than
-- taking the party with it.

local need, mod = ...
local Config = need("Config")
local Wire = need("Wire")
local Gen3 = need("Gen3")
local ModMoves = need("ModMoves")

local M = {}

local floor, max, min = math.floor, math.max, math.min

M.GENERATION = 3

-- The two new caps of docs/plans/gen3-battle-sheet.md §3.  Config spells them
-- once T7's Wire dialect lands; until then the spec's numbers stand here.
M.MOVE_POOL_MAX = tonumber(Config.BATTLE_MOVE_POOL3_MAX) or 360
M.TYPE_TABLE_MAX = tonumber(Config.BATTLE_TYPE_TABLE3_MAX) or 150   -- triples

-- pret SPECIES_DEOXYS (pokefirered/include/constants/species.h:419).
M.SPECIES_DEOXYS = 410

-- pret SPECIES_EGG.  An egg is not a fighter.
local SPECIES_EGG = 412
-- pret include/constants/hold_effects.h: the last HOLD_EFFECT_*.
local HOLD_EFFECT_LAST = 66

-- Mew and Deoxys: the two species the obedience check asks about their
-- fateful-encounter bit (battle/engine.lua:1299, pret
-- IsBattlerModernFatefulEncounter).
local FATEFUL_SPECIES = { [151] = true, [M.SPECIES_DEOXYS] = true }

local STAT_KEYS = { "hp", "atk", "def", "spe", "spa", "spd" }

local function int(value, fallback)
  local n = tonumber(value)
  if not n or n ~= n then return fallback end
  return floor(n)
end

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function try(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, value = pcall(fn, ...)
  if ok then return value end
  return nil
end

-- The engine module, only ever on a Gen 3 boot (Gen3.engine answers nil
-- everywhere else, so no src.core.game3.* require can reach Red or Gold).
local function engine(name)
  return Gen3.engine(name)
end

-- The sim's own tables, loaded the first time a Gen 3 path asks: a Gen 1 or
-- Gen 2 boot never pays for the Gen 3 intermediator's modules.
local simItems
local function SimItems()
  if simItems == nil then
    local ok, got = pcall(need, "BattleSim3/Items")
    simItems = (ok and type(got) == "table") and got or false
  end
  return simItems or nil
end

-- ------------------------------------------------------------------
-- small readers
-- ------------------------------------------------------------------

local function speciesOf(mon)
  if type(mon) ~= "table" then return nil end
  local sp = tonumber(mon.species) or tonumber(mon.speciesId)
  if sp then return floor(sp) end
  local P = engine("src.core.game3.pokemon")
  local got = P and try(P.speciesOf, mon)
  return tonumber(got)
end
M.speciesOf = speciesOf

local function isEgg(mon)
  if mon.isEgg == true then return true end
  return speciesOf(mon) == SPECIES_EGG
end

local function statusOf(mon)
  local s = mon.status
  if type(s) ~= "string" or s == "" then return nil end
  s = s:upper()
  if s == "SLP" or s == "PSN" or s == "BRN" or s == "FRZ" or s == "PAR" or s == "TOX" then
    return s
  end
  return nil
end

local function heldItemOf(mon)
  local id = mon.heldItem
  if id == nil or id == 0 then id = mon.item end
  local n = tonumber(id)
  if n then return max(0, floor(n)) end
  if type(id) == "string" and id ~= "" then
    local ItemsData = engine("src.core.game3.items_data")
    local num = ItemsData and try(ItemsData.toNumericId, id)
    return tonumber(num) or 0
  end
  return 0
end
M.heldItemOf = heldItemOf

-- The move id at 1-based slot `i`, whichever shape the mon keeps its moves in.
local function moveAt(mon, i)
  local list = type(mon) == "table" and mon.moves or nil
  if type(list) ~= "table" then return nil end
  local entry = list[i]
  if type(entry) == "table" then return tonumber(entry.id or entry.num or entry.move) end
  return tonumber(entry)
end

local function ppAt(mon, i, which)
  local list = mon[which]
  if type(list) == "table" and tonumber(list[i]) then return int(list[i], 0) end
  local entry = type(mon.moves) == "table" and mon.moves[i] or nil
  if type(entry) == "table" then
    local v = which == "maxPp" and (entry.maxPp or entry.pp) or entry.pp
    if tonumber(v) then return int(v, 0) end
  end
  return nil
end

-- ------------------------------------------------------------------
-- Hidden Power (the only IV-derived value a formula reads)
-- ------------------------------------------------------------------

-- pret Cmd_hiddenpowercalc (pokefirered/src/battle_script_commands.c:8503),
-- the engine's Damage.hiddenPower: the power bits are each IV's second bit,
-- the type bits its first, in hp/atk/def/spe/spa/spd order; the type skips
-- MYSTERY (9).  Arithmetic, not data -- written out so it answers headless.
function M.hiddenPower(ivs)
  ivs = type(ivs) == "table" and ivs or {}
  local function iv(a, b) return max(0, int(ivs[a] or ivs[b], 0)) end
  local order = {
    iv("hp", "HP"), iv("atk", "attack"), iv("def", "defense"),
    iv("spe", "speed"), iv("spa", "spAtk"), iv("spd", "spDef"),
  }
  local powerBits, typeBits, weight = 0, 0, 1
  for i = 1, 6 do
    powerBits = powerBits + weight * (floor(order[i] / 2) % 2)
    typeBits = typeBits + weight * (order[i] % 2)
    weight = weight * 2
  end
  local power = floor(40 * powerBits / 63) + 30
  local t = floor(15 * typeBits / 63) + 1
  if t >= 9 then t = t + 1 end
  return t, power
end

-- ------------------------------------------------------------------
-- stats
-- ------------------------------------------------------------------

-- The engine's link-battle stat rule for Deoxys (pokefirered/src/pokemon.c:6163,
-- engine link/battle.lua LB.applyLinkStats): FireRed, LeafGreen and Emerald
-- each carry a different forme's base stats, so a cross-version fight uses the
-- ROM's `linkStats` row instead.  Applied to a *copy* -- the party mon keeps
-- the stats its own cart gives it.  nil when there is no link row to use.
local function deoxysLinkStats(mon)
  local LB = engine("src.core.game3.link.battle")
  if not (LB and type(LB.applyLinkStats) == "function") then return nil end
  local copy = {}
  for k, v in pairs(mon) do copy[k] = v end
  local ok, got = pcall(LB.applyLinkStats, copy)
  if not (ok and type(got) == "table") then return nil end
  return {
    atk = int(got.attack or got.atk, nil), def = int(got.defense or got.def, nil),
    spe = int(got.speed or got.spe, nil), spa = int(got.spAtk or got.spa, nil),
    spd = int(got.spDef or got.spd, nil),
  }
end

-- The five battle stats and the maximum HP, final (nature, IVs, EVs applied).
local function statsFor(mon, species, opts)
  local s = type(mon.stats) == "table" and mon.stats or {}
  local out = {
    hp = int(mon.maxHp or s.hp or s.maxHp, nil),
    atk = int(mon.attack or s.attack or s.atk or mon.atk, nil),
    def = int(mon.defense or s.defense or s.def or mon.def, nil),
    spe = int(mon.speed or s.speed or s.spe or mon.spe, nil),
    spa = int(mon.spAtk or s.spAtk or s.specialAttack or s.spa or mon.spa, nil),
    spd = int(mon.spDef or s.spDef or s.specialDefense or s.spd or mon.spd, nil),
  }
  local missing = false
  for _, k in ipairs(STAT_KEYS) do
    if out[k] == nil then missing = true end
  end
  if missing then
    local P = engine("src.core.game3.pokemon")
    local calc = P and try(P.calcStats, species, mon.level, mon.ivs, mon.evs, mon.personality)
    if type(calc) == "table" then
      out.hp = out.hp or int(calc.maxHp, nil)
      out.atk = out.atk or int(calc.attack, nil)
      out.def = out.def or int(calc.defense, nil)
      out.spe = out.spe or int(calc.speed, nil)
      out.spa = out.spa or int(calc.spAtk, nil)
      out.spd = out.spd or int(calc.spDef, nil)
    end
  end
  -- Link stats are for a fight between two carts only: a solo, wild or NPC
  -- fight is this cart's own battle, which reads the forme this cart carries.
  if species == M.SPECIES_DEOXYS and opts and opts.link == true then
    local link = deoxysLinkStats(mon)
    if link then
      for k, v in pairs(link) do if v then out[k] = v end end
    end
  end
  for _, k in ipairs(STAT_KEYS) do
    if out[k] == nil then return nil end
  end
  return out
end

-- Beat Up's base Attack / Defense (the species row; Deoxys in a fight between
-- two carts: its link row, as `statsFor`).
local function beatUpOf(species, info, opts)
  local base = info and info.baseStats or {}
  local atk, def = int(base.atk, nil), int(base.def, nil)
  if species == M.SPECIES_DEOXYS and opts and opts.link == true then
    local P = engine("src.core.game3.pokemon")
    local meta = P and try(P.speciesMeta, species)
    local row = type(meta) == "table" and meta.linkStats or nil
    if type(row) == "table" and #row >= 6 then
      atk, def = int(row[2], atk), int(row[3], def)
    end
  end
  if not (atk and def) then return nil end
  return { atk = clamp(atk, 1, 255), def = clamp(def, 1, 255) }
end

-- ------------------------------------------------------------------
-- moves
-- ------------------------------------------------------------------

-- A token the sim and Wire both take (`^[%w_%-]+$`, at most 40): the engine's
-- own constant name (THUNDERBOLT), else the display name spelled as one, else
-- the number.
local function tokenFor(info, id)
  local token = info and info.constName
  if type(token) == "string" then
    token = token:gsub("^MOVE_", "")
    if token:match("^[%w_%-]+$") and #token <= 40 then return token end
  end
  local name = info and info.name
  if type(name) == "string" and name ~= "" then
    token = name:upper():gsub("[^%w]+", "_"):gsub("^_+", ""):gsub("_+$", "")
    if token ~= "" and #token <= 40 then return token end
  end
  return "MOVE_" .. tostring(id)
end
M.tokenFor = tokenFor

-- ------- the Battle Arena's mind ratings (Emerald)
--
-- pret pokeemerald src/battle_arena.c sMindRatings: one signed byte per move
-- (mostly 1; PROTECT / DETECT / ENDURE -1; a few 0), the Mind points a move
-- earns its user when used in the Arena or the Fallarbor tent
-- (battle_util.c:288 `gBattleStruct->arenaMindPoints[battler] +=
-- sMindRatings[move]`).  A cart table, so it is read from the player's own
-- cart at run time -- the engine decodes it into the Frontier manifest
-- (src/import/gba/rse/frontier_f2_extract.lua `mindRatings`, indexed move
-- number + 1, read by battle/facility_arena.lua addMind) -- and rides on the
-- move row as `arenaMind` for the referee's judge (contract C3 `rules.arena`
-- of docs/plans/gen3-solo-remaining-fights.md, wave 3).  FireRed / LeafGreen
-- and a cart without the manifest
-- have none: nil, and no row carries the field.  Read once per cart.
local arenaMinds, arenaMindsFor = nil, nil
function M.arenaMindTable()
  local version = Gen3.version()
  if arenaMindsFor == version and arenaMinds ~= nil then return arenaMinds or nil end
  arenaMindsFor = version
  arenaMinds = false
  local F2 = engine("src.core.game3.rse.frontier.f2_data")
  local arena = F2 and try(F2.arena)
  local ratings = type(arena) == "table" and arena.mindRatings or nil
  if type(ratings) == "table" then arenaMinds = ratings end
  return arenaMinds or nil
end

-- Forget the cart's table (a suite that swaps carts under one version).
function M.resetArenaMinds() arenaMinds, arenaMindsFor = nil, nil end

-- One move's mind rating (-128..127), or nil when this cart has none.
function M.arenaMind(moveId)
  local id = int(moveId, nil)
  if not id or id < 0 then return nil end
  local ratings = M.arenaMindTable()
  if not ratings then return nil end
  return clamp(int(ratings[id + 1], 0), -128, 127)
end

-- Stamp `arenaMind` on every move row of already-built sheets (a party the
-- screen uploaded before the fight knew it was the Arena's).  How many rows.
function M.stampArenaMind(sheets)
  local n = 0
  if not M.arenaMindTable() then return n end
  for _, sheet in ipairs(type(sheets) == "table" and sheets or {}) do
    for _, row in ipairs(type(sheet) == "table" and type(sheet.moves) == "table" and sheet.moves or {}) do
      if type(row) == "table" then
        local mind = M.arenaMind(row.num)
        if mind ~= nil then row.arenaMind = mind; n = n + 1 end
      end
    end
  end
  return n
end

-- A type id as the wire carries it (PROTOCOL 35): the carts' 0..17 and a type
-- mod's ids after them (WoobleDex's Fairy is 18), up to Wire.MOVE_TYPE_MAX.
-- An id past that is one the hub would refuse the whole sheet over, so it
-- fights as `fallback` instead: NORMAL (0) for a move, the typeless MYSTERY
-- (9) for a species.
function M.wireType(value, fallback)
  local t = int(value, nil)
  if t == nil or t < 0 or t > (Wire.MOVE_TYPE_MAX or 31) then return fallback end
  return t
end

-- A move's effect as the referee can play it: the carts' EFFECT_* 0..213 as
-- they are; a move mod's own effect id (past 213, WoobleDex's 250) is code
-- this copy runs and the referee cannot, so it fights as a plain hit when the
-- move has power and as Splash when it has none (Config.GEN3_EFFECT_*) -- and
-- what the mod says it does rides beside it as the row's `extra` (moveRow).
function M.refereeEffect(effect, power)
  local e = int(effect, 0)
  if e >= 0 and e <= (Config.GEN3_EFFECT_LAST or 213) then return e end
  if int(power, 0) > 0 then return Config.GEN3_EFFECT_HIT or 0 end
  return Config.GEN3_EFFECT_SPLASH or 85
end

-- One move row (docs/plans/gen3-battle-sheet.md §2, "Move row").  nil for an
-- empty slot or a move this cart has no row for.  opts: { arena = true }
-- stamps the cart's `arenaMind` (above).
function M.moveRow(moveId, pp, maxPp, opts)
  local id = int(moveId, 0)
  if id <= 0 then return nil end
  local info = Gen3.moveInfo(id)
  if not info then return nil end
  local full = clamp(int(maxPp, info.pp) or 0, 0, 64)
  local left = clamp(int(pp, full) or 0, 0, 64)
  if left > full then full = left end
  local row = {
    id = tokenFor(info, id),
    name = M.wireName(info.name, "move") or nil,
    num = id,
    pp = left,
    maxPp = full,
    power = clamp(int(info.power, 0), 0, 255),
    type = M.wireType(info.type, 0),
    accuracy = clamp(int(info.accuracy, 0), 0, 100),
    effect = M.refereeEffect(info.effect, info.power),
    chance = clamp(int(info.secondaryChance, 0), 0, 100),
    target = max(0, int(info.target, 0)),
    priority = clamp(int(info.priority, 0), -7, 7),
    flags = clamp(int(info.flags, 0), 0, 63),
  }
  -- A move mod's move: what it does beyond its damage, as the mod tells it.
  if id > (Config.GEN3_MOVE_LAST or 354) then row.extra = ModMoves.forNumber(id) end
  if type(opts) == "table" and opts.arena then row.arenaMind = M.arenaMind(id) end
  return row
end

-- Every move a party mon knows, as rows, in slot order (opts: moveRow's).
function M.moves(mon, opts)
  local out = {}
  if type(mon) ~= "table" then return out end
  for i = 1, 4 do
    local id = moveAt(mon, i)
    if id and id > 0 then
      local row = M.moveRow(id, ppAt(mon, i, "pp"), ppAt(mon, i, "maxPp"), opts)
      if row then out[#out + 1] = row end
    end
    if #out >= Config.BATTLE_MOVE_MAX then break end
  end
  return out
end

-- The party stats after an experience award, in the referee's dialect.
function M.growth(mon)
  if type(mon) ~= "table" then return nil end
  local stats = statsFor(mon, speciesOf(mon))
  if not stats then return nil end
  local out = { level = int(mon.level, nil), maxHp = stats.hp, stats = {} }
  for _, key in ipairs({ "atk", "def", "spe", "spa", "spd" }) do out.stats[key] = stats[key] end
  return out
end

-- A permanent Sketch is the only referee move rewrite written home. Transform
-- and Mimic omit the party index and must never overwrite the save's moves.
function M.sketchSlots(prior, incoming)
  if not (type(prior) == "table" and type(incoming) == "table") then
    return nil
  end
  if #prior == 0 or #prior ~= #incoming then return nil end
  local slots = {}
  for i, was in ipairs(prior) do
    local now = incoming[i]
    if type(was) ~= "table" or type(now) ~= "table" then return nil end
    if was.num ~= now.num then
      if was.num ~= 166 or not int(now.num, nil)
          or now.num < 1 or now.num > (Config.GEN3_MOVE_MAX or 65535) then return nil end
      -- From PROTOCOL 34 the foe may know a move mod's move (past MOVE_LAST)
      -- that this copy has no row for; such a move cannot be written into
      -- the save, so the Sketch stays in the fight only.
      if now.num > (Config.GEN3_MOVE_LAST or 354) and not Gen3.moveInfo(now.num) then
        return nil
      end
      slots[#slots + 1] = i
    end
  end
  if #slots == 0 then return nil end
  return slots
end

-- The referee's rows are M.moves' dense list (empty slots skipped), while a
-- save may keep all four slots with 0 for the empty ones (the engine's
-- Gen3Save.fromPortMon writes `{ 166, 0, 0, 0 }` for a Smeargle that knows
-- SKETCH alone).  So row `j` is the save's `j`-th known move, not slot `j`:
-- -> the save slot of each row, or nil when the two lists disagree on length.
local function knownSlots(mon, rows)
  local at = {}
  for i = 1, 4 do
    local id = moveAt(mon, i)
    if id and id > 0 then at[#at + 1] = i end
  end
  if #at ~= rows then return nil end
  return at
end

function M.sketchHome(mon, prior, incoming)
  if type(mon) ~= "table" or type(mon.moves) ~= "table" or type(incoming) ~= "table" then
    return nil
  end
  local at = knownSlots(mon, #incoming)
  if not at then return nil end
  local slots = M.sketchSlots(prior, incoming)
  if not slots then return nil end
  for _, j in ipairs(slots) do if moveAt(mon, at[j]) ~= 166 then return nil end end
  mon.pp, mon.maxPp = mon.pp or {}, mon.maxPp or {}
  for _, j in ipairs(slots) do
    local row, i = incoming[j], at[j]
    local pp = clamp(int(row.pp, 0), 0, 64)
    local maxPp = clamp(int(row.maxPp, pp), pp, 64)
    local entry = mon.moves[i]
    if type(entry) == "table" then
      -- A row-shaped save slot keeps its shape: the key moveAt read it by.
      local key = entry.id ~= nil and "id" or entry.num ~= nil and "num" or "move"
      entry[key] = row.num
      if entry.pp ~= nil then entry.pp = pp end
      if entry.maxPp ~= nil then entry.maxPp = maxPp end
    else
      mon.moves[i] = row.num
    end
    mon.pp[i], mon.maxPp[i] = pp, maxPp
    -- Imported/traded monsters keep PP Up bits beside the numeric moves.
    -- Sketch clears this slot's bits without changing any other slot.
    local weight = 4 ^ (i - 1)
    for _, key in ipairs({ "ppBonusesPacked", "ppBonuses" }) do
      local bonuses = mon[key]
      if type(bonuses) == "number" then
        mon[key] = bonuses - (floor(bonuses / weight) % 4) * weight
      elseif type(bonuses) == "table" then
        bonuses[i] = 0
      end
    end
  end
  return slots
end

-- ------------------------------------------------------------------
-- one monster
-- ------------------------------------------------------------------

-- The cart spells names in its own charset, which the engine hands over as
-- UTF-8: POKé BALL, NIDORAN♂, a nickname with an é in it.  The wire's
-- alphabet (Wire.text) is plain ASCII and *drops* anything else, so "POKé
-- BALL" arrived as "POK BALL" and both NIDORAN as the same "NIDORAN".
-- Spelled out before the wire sees it instead: é / É are E, ♂ is M and ♀ is
-- F -- the engine's own ASCII spelling of the two NIDORAN
-- (src/core/game3/pokemon.lua NIDORANM / NIDORANF), which both the cart font
-- and the mod's font draw.  Anything else is left for Wire to judge.
local SPELL_OUT = {
  ["\195\169"] = "E", ["\195\137"] = "E",          -- é É
  ["\226\153\130"] = "M", ["\226\153\128"] = "F", -- ♂ ♀
}

function M.spellOut(text)
  if type(text) ~= "string" then return text end
  return (text:gsub("\195[\169\137]", SPELL_OUT):gsub("\226\153[\128\130]", SPELL_OUT))
end

-- A cart string in the wire's alphabet: spelled out, then Wire's own cut
-- (`limit` is Wire.name's when nil, Wire.moveName's when "move").
function M.wireName(text, limit)
  if type(text) ~= "string" then return nil end
  local spelled = M.spellOut(text)
  if limit == "move" then return Wire.moveName(spelled) end
  return Wire.name(spelled)
end

-- The name the sheet uploads: the nickname, else the species, in the wire's
-- alphabet -- this is what the referee narrates under on *both* screens.
local function displayName(mon, species)
  local nick = mon.nickname
  if type(nick) == "string" and nick ~= "" then
    local clean = M.wireName(nick)
    if clean then return clean end
  end
  return M.wireName(Gen3.speciesName(species) or "") or M.wireName(mon.name or "")
    or "POKEMON"
end
M.displayName = displayName

-- The same name as the cart spells it, for this client's own boxes ("NIDORAN♂
-- was added to the party!"): the cart's font draws é and the gender signs, so
-- nothing is cut here.  Falls back to the wire spelling when the cart has no
-- name to give.
function M.localName(mon, species)
  mon = type(mon) == "table" and mon or {}
  local nick = mon.nickname
  if type(nick) == "string" and nick:match("%S") then return nick end
  local name = Gen3.speciesName(species or speciesOf(mon))
  if type(name) == "string" and name ~= "" then return name end
  return displayName(mon, species or speciesOf(mon))
end

local function abilityOf(mon, species, info)
  local id = int(mon.ability or mon.abilityId, nil)
  if id and id > 0 and id <= Config.GEN3_ABILITY_MAX then return id end
  local pair = info and info.abilities or {}
  local a1, a2 = int(pair[1], 0), int(pair[2], 0)
  if a2 ~= 0 and (int(mon.personality, 0) % 2) == 1 then return a2 end
  return a1
end
M.abilityOf = abilityOf
M.moveAt = moveAt

-- What a rebuilt monster holds.  An item past the cart's own list is a mod's,
-- and an item id is only that mod's business: it is kept when this copy has a
-- row for it under the name the sheet gives it, and is nothing otherwise (no
-- name included) -- never a number this save cannot read.
local function rebuiltItem(sheet)
  local id = clamp(int(sheet.heldItem, 0), 0, Config.GEN3_ITEM_MAX)
  if id <= Config.GEN3_ITEM_LAST then return id end
  if not Gen3.itemInfo(id) then return 0 end
  local here = M.wireName(Gen3.itemName(id) or "", "move")
  if not here or here ~= sheet.itemName then return 0 end
  return id
end
M.rebuiltItem = rebuiltItem

-- And its ability: a mod's (past the cart's list) is kept when it is one of
-- this copy's own two for the species; otherwise the species' slot for the
-- personality, the pick the cart makes.
local function rebuiltAbility(sheet, species)
  local id = int(sheet.ability, 0)
  if id <= Config.GEN3_ABILITY_LAST then return id end
  local info = Gen3.speciesInfo(species)
  for _, own in ipairs(info and info.abilities or {}) do
    if own == id then return id end
  end
  return abilityOf({ personality = sheet.personality }, species, info)
end

-- Contract K2's `traded` (docs/plans/gen3-badge-rules.md): the engine battle's
-- own reading, the one its obedience check asks (battle/engine.lua:1276
-- Engine.isTradedMon, pokefirered/src/pokemon.c:5965, called from
-- Engine.disobedient) -- an OT id other than the player's, or an OT name other
-- than theirs when both are known.  Not Exp3.traded: that asks
-- Pokemon.isTradedMon (pret IsOtherTrainer), which compares the names only up
-- to the end of the OT's and falls back to `mon.ot`, so where one name is a
-- prefix of the other the two answer differently; this sheet feeds the
-- obedience rule, so it takes that rule's reading.  The player is the
-- session's trainer the way the engine resolves it; a session with no trainer
-- id at all (where the engine falls back to a placeholder) is not a trade.
local function tradedOf(mon)
  if mon.otId == nil then return false end
  local s = Gen3.session()
  if type(s) ~= "table" then return false end
  local pid = s.trainerId or s.id or s.playerId
  if pid == nil then return false end
  local pname = s.name or s.playerName
  return tonumber(mon.otId) ~= tonumber(pid)
    or (mon.otName ~= nil and pname ~= nil and tostring(mon.otName) ~= tostring(pname))
end

-- Contract K2's `unfateful`: does the obedience check hold this Mew / Deoxys
-- to the always-disobey rule?  The engine reads one field for it and applies
-- the rule to an explicit false only (battle/engine.lua `disobedient`,
-- `mon.modernFatefulEncounter == false`; Gen3.fateful reads it under either
-- release's name): a link-traded or save-imported monster carries the bit as a
-- boolean (src/link/Protocol.lua unpackMon3, src/save_convert/Gen3Save.lua),
-- an event encounter sets it true (scripting/natives_events.lua,
-- natives_event_islands.lua), and a monster that never had the field obeys the
-- ordinary rules.  So the sheet names the one case that check punishes, an explicit
-- false, and says nothing otherwise: an absent flag reads as the engine's
-- nil, the ordinary rules, so a sheet that leaves it out can never cost a
-- Mew its obedience (the referee reads `unfateful == true`, not "no fateful
-- bit").  Any other species never asks, and carries nothing.
local function unfatefulOf(mon, species)
  if not FATEFUL_SPECIES[species] then return false end
  return Gen3.fateful(mon) == false
end

-- One C4 sheet.  `slot` is the 0-based party index the sheet was cut from
-- (the address every `mon` field on the wire is stated in).  nil plus a
-- reason for anything that cannot fight: an egg, an unknown species, a mon
-- with no moves this cart can describe.
function M.mon(session, mon, slot, opts)
  opts = opts or {}
  if type(mon) ~= "table" then return nil, "not a mon" end
  if isEgg(mon) then return nil, "an egg" end
  local species = speciesOf(mon)
  if not species or species < 1 or species > (Config.GEN3_SPECIES_MAX or 65535) then
    return nil, "unknown species"
  end
  local info = Gen3.speciesInfo(species)
  if not info then return nil, "no species row" end
  local level = clamp(int(mon.level, 1), 1, 100)
  local stats = statsFor(mon, species, opts)
  if not stats then return nil, "no stats" end
  local moves = M.moves(mon, opts)
  if #moves == 0 then return nil, "no moves" end

  local maxHp = clamp(stats.hp or 1, 1, 999)
  local hp = clamp(int(mon.hp, maxHp), 0, maxHp)
  local types = { M.wireType(info.types[1], 9) }
  local t2 = M.wireType(info.types[2], types[1])
  if t2 ~= types[1] then types[2] = t2 end
  local ability = abilityOf(mon, species, info)
  local held = heldItemOf(mon)
  local item = held > 0 and Gen3.itemInfo(held) or nil
  -- A hold effect past the carts' own list is a mod's code for something no
  -- referee plays: none, not whichever cart effect is last.
  local holdEffect = int(item and item.holdEffect, 0)
  if holdEffect < 0 or holdEffect > HOLD_EFFECT_LAST then holdEffect = 0 end
  local nature = int(mon.nature, nil)
  if not nature or nature < 0 or nature > 24 then nature = int(mon.personality, 0) % 25 end
  local hpType, hpPower = M.hiddenPower(mon.ivs)
  local gender = mon.gender
  if gender ~= "M" and gender ~= "F" and gender ~= "U" then
    -- A mon that carries no gender field has the one its species ratio and
    -- personality give it, the way `monFromSheet` rebuilds one.
    local P = engine("src.core.game3.pokemon")
    local got = P and try(P.gender, species, int(mon.personality, 0) % 4294967296)
    gender = (got == "M" or got == "F") and got or "U"
  end
  local status = statusOf(mon)

  local sheet = {
    generation = 3,
    species = displayName(mon, species),
    speciesId = tostring(species),
    speciesNum = species,
    speciesNational = Gen3.national(species),
    slot = clamp(int(slot, 0), 0, Wire.SLOT_MAX or 5),
    level = level,
    hp = hp,
    maxHp = maxHp,
    stats = {
      atk = clamp(stats.atk, 1, 999), def = clamp(stats.def, 1, 999),
      spe = clamp(stats.spe, 1, 999), spa = clamp(stats.spa, 1, 999),
      spd = clamp(stats.spd, 1, 999),
    },
    types = types,
    ability = clamp(ability, 0, Config.GEN3_ABILITY_MAX or 77),
    abilityName = M.wireName(Gen3.abilityName(ability) or "", "move") or nil,
    heldItem = clamp(held, 0, Config.GEN3_ITEM_MAX or 376),
    holdEffect = holdEffect,
    holdEffectParam = clamp(int(item and item.holdEffectParam, 0), 0, 255),
    itemName = held > 0 and M.wireName(Gen3.itemName(held) or "", "move") or nil,
    gender = gender,
    friendship = clamp(int(mon.friendship or mon.happiness, info.baseFriendship or 70), 0, 255),
    weight = clamp(int(info.weight, 0), 0, 9999),
    nature = nature,
    hiddenPower = { type = hpType, power = hpPower },
    beatUp = beatUpOf(species, info, opts) or { atk = 1, def = 1 },
    status = status,
    moves = moves,
  }
  if sheet.heldItem == 0 then sheet.holdEffect, sheet.holdEffectParam = 0, 0 end
  if status == "SLP" then
    local turns = int(mon.sleep or mon.sleepTurns, nil)
    if turns and turns > 0 then sheet.sleepTurns = clamp(turns, 0, 7) end
  end
  if opts.wild then
    sheet.catchRate = clamp(int(info.catchRate, 255), 0, 255)
    -- The species' Safari Zone flee rate (pret gSpeciesInfo .safariZoneFleeRate,
    -- 0..255; the engine decodes it as speciesMeta's `safariZoneFleeRate`),
    -- FireRed / LeafGreen's escape factor at a Safari fight's start
    -- (pokefirered battle_main.c:2284: `rate * 100 / 1275`, raised to 2 when
    -- <= 1) -- read by the referee's safari mode only (contract C3).
    local P = engine("src.core.game3.pokemon")
    local meta = P and try(P.speciesMeta, species)
    local flee = type(meta) == "table" and int(meta.safariZoneFleeRate, nil) or nil
    if flee then sheet.safariFleeRate = clamp(flee, 0, 255) end
    -- A wild met by seteventmon (Mew, Deoxys and the island legendaries:
    -- the engine's natives_events.lua marks it, Gen3.fateful): carried
    -- like the IVs, so a catch rebuilt from the sheet keeps the bit its
    -- obedience reads (M.monFromSheet).
    if Gen3.fateful(mon) == true then sheet.fateful = true end
  end
  -- Passthrough: never read by a formula, copied onto a caught sheet so the
  -- catcher can rebuild the exact mon (Sheet3.monFromSheet).
  if type(mon.ivs) == "table" then
    local ivs = {}
    for _, k in ipairs(STAT_KEYS) do ivs[k] = clamp(int(mon.ivs[k], 0), 0, 31) end
    sheet.ivs = ivs
  end
  if type(mon.evs) == "table" then
    local evs = {}
    for _, k in ipairs(STAT_KEYS) do evs[k] = clamp(int(mon.evs[k], 0), 0, 255) end
    sheet.evs = evs
  end
  if tonumber(mon.personality) then sheet.personality = int(mon.personality, 0) end
  if tonumber(mon.otId) then sheet.otId = int(mon.otId, 0) end
  -- The obedience check's two facts about a monster (contract K2), `true` or
  -- absent, on this player's own sheets (`own`) in a fight against the
  -- computer only: the check asks the player's side alone
  -- (Engine.disobedient: `user.side ~= "player"` obeys), so a trainer's or a
  -- wild monster's sheet never carries them, and a link battle runs no check
  -- at all (`link`; the referee ignores them there too).
  if opts.own and not opts.link then
    if tradedOf(mon) then sheet.traded = true end
    if unfatefulOf(mon, species) then sheet.unfateful = true end
  end
  return sheet
end

-- Any party, best effort: a monster that cannot be described is skipped.
-- `party` is a list of Gen 3 mons; each sheet's `slot` is its index there.
function M.mons(game, party, opts)
  local out = {}
  if type(party) ~= "table" then return out end
  local session = Gen3.session()
  for index = 1, #party do
    if #out >= Config.BATTLE_MON_MAX then break end
    local sheet = M.mon(session, party[index], index - 1, opts)
    if sheet then out[#out + 1] = sheet end
  end
  return out
end

-- This player's own team: the live session party (game.save on Gen 3 is a
-- snapshot rebuilt at save time and lags the party the player sees).  Its
-- sheets are `own` (the K2 obedience facts, see M.mon).
function M.party(game, opts)
  local party = Gen3.party()
  if not party and type(game) == "table" and type(game.session) == "table" then
    party = game.session.party
  end
  local mine = { own = true }
  for k, v in pairs(opts or {}) do
    if k ~= "own" then mine[k] = v end
  end
  return M.mons(game, party, mine)
end

-- The live fields a mid-battle Gen 3 evolution tells the referee (PROTOCOL 32
-- `battle_moveset`): the evolved species identity and every species-derived
-- value the referee's formulas read (the hub holds no ROM tables), plus the
-- level/stats/maxHp that ride the same message.  The client applies the same
-- fields to its own fight sheet; `Mediated.sendEvolve` puts them on the wire.
-- nil when the mon cannot be described (no species or no moves this cart can
-- state) -- a partial message would be refused whole and lose the evolution.
function M.evolveFields(mon)
  if type(mon) ~= "table" then return nil end
  local sp = speciesOf(mon)
  if not sp or sp < 1 or sp > (Config.GEN3_SPECIES_MAX or 65535) then return nil end
  local moves = M.moves(mon)
  if #moves == 0 then return nil end
  local out = {
    species = displayName(mon, sp),
    speciesId = tostring(sp),
    speciesNum = sp,
    moves = moves,
  }
  local growth = M.growth(mon)
  if growth then
    out.level, out.stats, out.maxHp = growth.level, growth.stats, growth.maxHp
  end
  local info = Gen3.speciesInfo(sp)
  if info then
    local types = { M.wireType(info.types[1], 9) }
    local t2 = M.wireType(info.types[2], types[1])
    if t2 ~= types[1] then types[2] = t2 end
    out.types = types
    local ability = clamp(int(abilityOf(mon, sp, info), 0), 0, Config.GEN3_ABILITY_MAX or 77)
    out.ability = ability
    local abilityName = Gen3.abilityName(ability)
    if type(abilityName) == "string" and abilityName ~= "" then
      out.abilityName = M.wireName(abilityName, "move") or nil
    end
    out.weight = clamp(int(info.weight, 0), 0, 9999)
    out.beatUp = beatUpOf(sp, info) or { atk = 1, def = 1 }
  end
  return out
end

-- Write a referee's numbers onto a party mon (a solo or co-op fight's
-- writeback; T12 / T11).  `sheet` is a sheet or a seat: hp, status, the
-- sleep counter (`sleepTurns`, a sleeping monster's turns left) and each
-- move's pp by slot.  Only ever lowers nothing it was not told about.
--
-- The sleep counter rides with SLP because the cart's status is one word:
-- pret's STATUS1 keeps the turns left in bits 0-2 (STATUS1_SLEEP), so a wild
-- monster caught asleep (Cmd_givecaughtmon -> GiveMonToPlayer copies the
-- enemy party's monster whole, status word and all) and a party monster
-- brought home sleep exactly as long as the fight left them.
function M.applyToMon(mon, sheet)
  if not (type(mon) == "table" and type(sheet) == "table") then return false end
  local maxHp = int(mon.maxHp, nil)
  local hp = int(sheet.hp, nil)
  if hp then
    if maxHp then hp = clamp(hp, 0, maxHp) end
    mon.hp = max(0, hp)
  end
  if sheet.status ~= nil or sheet.hp ~= nil then
    mon.status = statusOf(sheet)
    if mon.status ~= "SLP" then mon.sleep = nil end
  end
  if mon.status == "SLP" and statusOf(sheet) == "SLP" then
    local turns = int(sheet.sleepTurns, nil)
    if turns and turns > 0 then mon.sleep = clamp(turns, 1, 7) end
  end
  if type(sheet.moves) == "table" then
    mon.pp = type(mon.pp) == "table" and mon.pp or {}
    for i, row in ipairs(sheet.moves) do
      if type(row) == "table" and moveAt(mon, i) == int(row.num, -1) and tonumber(row.pp) then
        if type(mon.moves[i]) == "table" then
          mon.moves[i].pp = int(row.pp, 0)
        else
          mon.pp[i] = int(row.pp, 0)
        end
      end
    end
  end
  return true
end

-- This copy's internal species for a sheet another copy cut, or nil when it
-- cannot keep that species.  From PROTOCOL 33 a sheet may name a species
-- mod's slot past 411, and the partner who sent it may run a different
-- species mod (or none): the same slot can be another species here, or no
-- species at all.  The sheet's National Dex number is the identity the two
-- copies share, so:
--   * the slot is kept when this copy has a row for it and (when the sheet
--     states one) it is the same National number -- a form keeps its form;
--   * otherwise the National number is looked up in this copy's own table,
--     so a species two mods number differently still lands as itself;
--   * otherwise nil: no row, or a National number this copy does not know.
-- A sheet without a National number is read by slot only for the carts' own
-- species (1..411, the same Pokemon on every copy); a species mod's slot past
-- that needs its species name to match (`speciesName`), else it has no
-- identity to check, and is refused.
--
-- A regional form keeps its base's National number, so past 411 the number
-- alone is not the Pokemon: a form is never the cart species it is a form of,
-- and where the species name is known (a co-op seat, PeerMon) it must agree.
local CART_SPECIES_LAST = 411

-- Two mods may punctuate one name differently; letters and digits decide.
local function sameSpeciesName(species, said)
  if type(said) ~= "string" or said == "" then return nil end
  local here = Wire.name(M.wireName(Gen3.speciesName(species) or "") or "") or ""
  local function plain(text) return (text:upper():gsub("[^%w]", "")) end
  return plain(here) == plain(said)
end

function M.localSpecies(sheet)
  if type(sheet) ~= "table" then return nil end
  local species = int(sheet.speciesNum, nil) or int(sheet.speciesId, nil)
  if not species or species < 1 then return nil end
  local nat = int(sheet.speciesNational, nil)
  if nat and nat < 1 then nat = nil end
  local modded = species > CART_SPECIES_LAST
  local said = modded and sheet.speciesName or nil
  if modded and not nat and not said then return nil end
  if Gen3.speciesInfo(species) and (not nat or Gen3.national(species) == nat)
      and sameSpeciesName(species, said) ~= false then
    return species
  end
  if not nat then return nil end
  local here = Gen3.speciesFromNational(nat)
  if here and here >= 1 and Gen3.speciesInfo(here) and Gen3.national(here) == nat
      and not (modded and here <= CART_SPECIES_LAST)
      and sameSpeciesName(here, said) ~= false then
    return here
  end
  return nil
end

-- A party mon rebuilt from a caught sheet (the referee's copy of the wild
-- mon, with the IVs / EVs / personality passthrough the sheet carries).  The
-- engine recomputes its stats and exp from its own tables, so the result is
-- the cart's mon at that level, holding what the fight left it holding.
--
-- `opts.looksOnly`: the copy another player's seat is drawn from (PeerMon),
-- never a monster anybody keeps.  It holds the item and ability its owner
-- says, and may know no move this copy has a row for.
function M.monFromSheet(sheet, session, opts)
  if type(sheet) ~= "table" then return nil end
  local species = M.localSpecies(sheet)
  if not species then return nil end
  local P = engine("src.core.game3.pokemon")
  if not P then return nil end
  session = session or Gen3.session() or {}
  local level = clamp(int(sheet.level, 5), 1, 100)
  local personality = int(sheet.personality, 0) % 4294967296
  local ivs, evs = {}, {}
  for _, k in ipairs(STAT_KEYS) do
    ivs[k] = clamp(int(type(sheet.ivs) == "table" and sheet.ivs[k] or 0, 0), 0, 31)
    evs[k] = clamp(int(type(sheet.evs) == "table" and sheet.evs[k] or 0, 0), 0, 255)
  end
  local moves, pp, maxPp = {}, {}, {}
  for _, row in ipairs(type(sheet.moves) == "table" and sheet.moves or {}) do
    local num = int(type(row) == "table" and row.num, nil)
    -- From PROTOCOL 34 a sheet may carry a move mod's move this copy has no
    -- row for (the partner runs WoobleDex, this copy does not): the mon
    -- keeps the moves it can, and none it cannot describe.
    if num and num > (Config.GEN3_MOVE_LAST or 354) and not Gen3.moveInfo(num) then
      num = nil
    end
    if num and num > 0 and #moves < 4 then
      moves[#moves + 1] = num
      pp[#pp + 1] = clamp(int(row.pp, 0), 0, 64)
      maxPp[#maxPp + 1] = clamp(int(row.maxPp, pp[#pp]), pp[#pp], 64)
    end
  end
  local looksOnly = type(opts) == "table" and opts.looksOnly == true
  if #moves == 0 and not looksOnly then return nil end
  local ability = looksOnly and int(sheet.ability, 0) or rebuiltAbility(sheet, species)
  local item = looksOnly and int(sheet.heldItem, 0) or rebuiltItem(sheet)
  local meta = try(P.speciesMeta, species)
  local growth = int(type(meta) == "table" and meta.growthRate, 0) % 6
  local SummaryData = engine("src.core.game3.summary_data")
  local exp = SummaryData and try(SummaryData.expForLevel, growth, level) or 0
  local gender = sheet.gender
  if gender ~= "M" and gender ~= "F" and gender ~= "U" then
    gender = try(P.gender, species, personality) or "U"
  end
  local mon = {
    species = species,
    speciesId = species,
    speciesNumbering = P.NUMBERING_INTERNAL or "internal",
    name = try(P.name, species),
    nickname = "",
    level = level,
    metLevel = level,
    growthRate = growth,
    exp = tonumber(exp) or 0,
    moves = moves, pp = pp, maxPp = maxPp,
    personality = personality,
    nature = personality % 25,
    ivs = ivs, evs = evs,
    ability = ability, abilityId = ability,
    gender = gender,
    friendship = clamp(int(sheet.friendship, 70), 0, 255),
    happiness = clamp(int(sheet.friendship, 70), 0, 255),
    heldItem = item,
    item = item,
    pokerus = 0,
    pokeball = 4,
  }
  if tonumber(sheet.otId) then mon.otId = int(sheet.otId, 0) end
  if sheet.fateful == true then Gen3.setFateful(mon, true) end
  pcall(P.applyStats, mon)
  M.applyToMon(mon, { hp = sheet.hp, status = sheet.status, sleepTurns = sheet.sleepTurns })
  return mon
end

-- ------------------------------------------------------------------
-- the ruleset
-- ------------------------------------------------------------------

-- The ordered type chart, as flat triples in cart order, the Foresight
-- sentinel and the two ghost immunities behind it included (§3.1).  Read
-- from the engine's own table (battle/types.lua Types.TABLE, pret
-- gTypeEffectiveness) and copied, never edited: order is the contract.
function M.typeTable()
  local Types = engine("src.core.game3.battle.types")
  local src = Types and Types.TABLE
  if type(src) ~= "table" then return nil end
  local out = {}
  local limit = M.TYPE_TABLE_MAX * 3
  for i = 1, #src - (#src % 3) do
    if i > limit then break end
    local n = tonumber(src[i])
    if not n then return nil end
    out[i] = floor(n)
  end
  if #out == 0 then return nil end
  return M.withModTypes(out, Types)
end

-- A type mod's matchups (PROTOCOL 35), when the cart table read above has no
-- row naming its type: the engine keeps a mod's types (ids 18..) in an overlay
-- its own damage path reads (engine 0.3.95+, the `type_chart` registry), and
-- whether that overlay is folded into Types.TABLE is the engine's business.
-- So a type the engine names past the cart's 17 that no row mentions is asked
-- of the engine's own Types.typeCalc, one single-typed pair at a time, and
-- every answer that is not neutral becomes a row -- ahead of the Foresight
-- sentinel, since a mod's type is no Foresight immunity.  A copy with no type
-- mod names no such type and gets `rows` back untouched; an engine whose
-- typeCalc reads differently answers neutral and adds nothing.
local function typeLabel(Types, id)
  local ok, name = pcall(Types.name, id)
  if not ok or type(name) ~= "string" then return nil end
  if name == "" or name == "???" or not name:match("^[%w][%w _%-]*$") then return nil end
  return name
end

local function probeMult(Types, atk, def)
  local ok, _, _, product = pcall(Types.typeCalc, atk, def, nil, nil, false)
  local p = ok and tonumber(product) or nil
  if not p then return nil end
  local m = floor(p * 10 + 0.5)
  if m == 0 or m == 5 or m == 20 then return m end
  return nil
end

function M.withModTypes(rows, Types)
  if type(Types) ~= "table" or type(Types.name) ~= "function"
      or type(Types.typeCalc) ~= "function" then
    return rows
  end
  local last = Config.GEN3_TYPE_LAST or 17
  local known = {}
  for i = 1, #rows - 2, 3 do
    if rows[i] >= 0 then known[rows[i]] = true end
    if rows[i + 1] >= 0 then known[rows[i + 1]] = true end
  end
  local fresh, axis = {}, {}
  for t = 0, last do
    if t ~= 9 then axis[#axis + 1] = t end
  end
  for t = last + 1, (Wire.MOVE_TYPE_MAX or 31) do
    if typeLabel(Types, t) then
      axis[#axis + 1] = t
      if not known[t] then fresh[#fresh + 1] = t end
    end
  end
  if #fresh == 0 then return rows end
  local extra = {}
  local function add(a, d)
    local m = probeMult(Types, a, d)
    if m then
      extra[#extra + 1] = a; extra[#extra + 1] = d; extra[#extra + 1] = m
    end
  end
  local isFresh = {}
  for _, t in ipairs(fresh) do isFresh[t] = true end
  for _, n in ipairs(fresh) do
    local before = #extra
    for _, t in ipairs(axis) do
      add(n, t)
      if not isFresh[t] then add(t, n) end
    end
    -- A type the engine names whose every matchup is neutral still has to be
    -- named in the chart, or the referee would lend it another copy's rows
    -- (Types.mergeCharts borrows only for types a chart never mentions): one
    -- neutral row (x10) says "this copy knows it" and changes no damage.
    if #extra == before then
      extra[#extra + 1] = n; extra[#extra + 1] = n; extra[#extra + 1] = 10
    end
  end
  local cut = #rows + 1
  for i = 1, #rows - 2, 3 do
    if rows[i] == -1 then cut = i; break end
  end
  local out = {}
  for i = 1, cut - 1 do out[#out + 1] = rows[i] end
  for i = 1, #extra do out[#out + 1] = extra[i] end
  for i = cut, #rows do out[#out + 1] = rows[i] end
  if #out > M.TYPE_TABLE_MAX * 3 then
    if mod and mod.log then
      mod.log:warn("a type mod's matchups do not fit the battle chart (%d rows), so "
        .. "its types fight neutral in MMO battles -- report this with the mod list",
        math.floor(#out / 3))
    end
    return rows
  end
  return out
end

-- The Metronome / Nature Power / Sketch pool (§3.3): every move this cart has
-- a row for, packed one string per move, in move-number order.  The sim
-- filters what Metronome may not call itself; the pool is simply the table.
local poolCache = setmetatable({}, { __mode = "k" })

function M.movePool()
  local Mv = engine("src.core.game3.battle.moves")
  local key = Mv or M
  local hit = poolCache[key]
  if hit and hit.version == Gen3.version() then return hit.pool end
  local out = {}
  -- The cart's own table (MOVE_LAST), not GEN3_MOVE_MAX: Metronome only
  -- rolls under 355 (battle_script_commands.c:7519), and a move mod's numbers
  -- past it would only crowd the capped pool.
  local last = Config.GEN3_MOVE_LAST or 354
  for id = 1, last do
    if #out >= M.MOVE_POOL_MAX then break end
    local info = Gen3.moveInfo(id)
    if info then
      out[#out + 1] = table.concat({
        id, M.refereeEffect(info.effect, info.power), clamp(int(info.power, 0), 0, 255),
        M.wireType(info.type, 0), clamp(int(info.accuracy, 0), 0, 100),
        clamp(int(info.pp, 0), 0, 64), clamp(int(info.secondaryChance, 0), 0, 100),
        max(0, int(info.target, 0)), clamp(int(info.priority, 0), -7, 7),
        clamp(int(info.flags, 0), 0, 63), tokenFor(info, id),
      }, ":")
    end
  end
  poolCache[key] = { version = Gen3.version(), pool = out }
  return out
end

-- The move row a battle event names by its token (C5 `anim.text` is the
-- sheet's move `id`), for a caller holding nothing else -- the VFX catalogue
-- wants the move's type and power, and a foe's moves never reached this
-- client as rows.  Indexed once per pool, so every token the referee can
-- emit resolves; the `MOVE_<n>` fallback token reads its number back.
local tokenIndex = setmetatable({}, { __mode = "k" })

-- The same, for a move mod's moves: they are past the cart's table and so in no
-- pool, and a battle event names them by token all the same.  Their numbers
-- are the mod's to choose, so they are looked for once, up to a long run of
-- nothing.
local MOD_SCAN_LAST, MOD_SCAN_GAP = 4096, 256
local modTokens = setmetatable({}, { __mode = "k" })
local function modTokenIndex(pool)
  local index = modTokens[pool]
  if index then return index end
  index = {}
  local id = (Config.GEN3_MOVE_LAST or 354) + 1
  local missed = 0
  while id <= MOD_SCAN_LAST and missed < MOD_SCAN_GAP do
    local info = Gen3.moveInfo(id)
    if info then
      missed = 0
      local token = tokenFor(info, id)
      if index[token] == nil then index[token] = id end
    else
      missed = missed + 1
    end
    id = id + 1
  end
  modTokens[pool] = index
  return index
end

function M.rowByToken(token)
  if type(token) ~= "string" or token == "" then return nil end
  local pool = M.movePool()
  local index = tokenIndex[pool]
  if not index then
    index = {}
    for _, packed in ipairs(pool) do
      local id, tok = packed:match("^(%d+):.*:([^:]+)$")
      if id and tok then index[tok] = tonumber(id) end
    end
    tokenIndex[pool] = index
  end
  local id = index[token] or tonumber(token:match("^MOVE_(%d+)$") or "")
    or modTokenIndex(pool)[token]
  return id and M.moveRow(id) or nil
end

-- The overworld weather a fight opens under (pret battle_util.c:1709, the
-- engine's battle/init.lua overworld_weather): rain, downpour and
-- thunderstorm are RAIN, the sandstorm SAND, the drought SUN.  Read through
-- the guarded engine require: the mod sandbox hands a mod no real `package`
-- (src/mods/LegacyCompat.lua's shim, whose `loaded` is empty), so reading
-- package.loaded answered nil on every live boot.  The field has loaded the
-- weather module long before any fight is met, so asking starts nothing.
function M.fieldWeather()
  if not Gen3.active() then return nil end
  local W = Gen3.engine("src.core.game3.weather")
  if type(W) ~= "table" then return nil end
  local id = tonumber(try(W.get)) or tonumber(W.current) or 0
  if id == 3 or id == 5 or id == 13 then return "RAIN" end
  if id == 8 then return "SAND" end
  if id == 12 then return "SUN" end
  return nil
end

-- The ruleset for one match.  opts: { wild, terrain, weather, underwater }.
-- A wild fight takes the overworld's weather unless the caller named one;
-- a fight between players is fought on neutral ground (no weather, the sim's
-- default terrain), the way the Cable Club's is.
function M.ruleset(game, opts)
  opts = opts or {}
  local out = {
    generation = 3,
    typeTable = M.typeTable(),
    movePool = M.movePool(),
  }
  if #out.movePool == 0 then out.movePool = nil end
  local terrain = int(opts.terrain, nil)
  if terrain and terrain >= 0 and terrain <= 9 then out.terrain = terrain end
  local weather = opts.weather
  if weather == nil and opts.wild then weather = M.fieldWeather() end
  if weather == "RAIN" or weather == "SUN" or weather == "SAND" or weather == "HAIL" then
    out.weather = weather
  end
  if opts.underwater == true then out.underwater = true end
  if not out.typeTable and mod and mod.log then
    mod.log:warn("the Gen 3 type chart could not be read from this cart, so "
      .. "every matchup in this fight is neutral -- report this with the game "
      .. "version")
  end
  return out
end

-- ------------------------------------------------------------------
-- the bag (§4)
-- ------------------------------------------------------------------

-- The sim's own catalog row for an id (BattleSim3/Items.BAG), so the menu
-- and the referee can never disagree about what an item is.
function M.bagEffect(id)
  local Items = SimItems()
  if not Items then return nil end
  return Items.bagEffect(id)
end

-- The menu's reading of a bag item, in the vocabulary MediatedBattle's item
-- flow already speaks (ball / pokeDoll / pokeFlute / activeOnly / needsMove /
-- needsParty / faintedOnly / noConsume).  `sim` keeps the catalog row.
function M.itemEffect(id)
  local row = M.bagEffect(id)
  if not row then return nil end
  local out = { sim = row, id = tonumber(id) }
  if row.ball then out.ball = true
  elseif row.escape then out.pokeDoll = true
  elseif row.flute then out.pokeFlute = true; out.noConsume = true
  elseif row.activeOnly then out.activeOnly = true
  elseif row.needsMove then out.needsMove = true
  elseif row.revive then out.needsParty = true; out.faintedOnly = true
  else out.needsParty = true end
  return out
end

function M.itemFailsOnFainted(effect)
  local Items = SimItems()
  if not (Items and type(effect) == "table") then return false end
  return Items.failsOnFainted(effect.sim or effect)
end

-- The pockets a battle item can live in: the main pocket, the balls, the
-- berries, and the key items (FireRed's POKe FLUTE).
local BAG_POCKETS = { "ITEMS", "POKE_BALLS", "BERRY_POUCH", "KEY_ITEMS" }

local function numericId(raw)
  local n = tonumber(raw)
  if n then return floor(n) end
  local ItemsData = engine("src.core.game3.items_data")
  return tonumber(ItemsData and try(ItemsData.toNumericId, raw))
end

-- What this player may use from the bag this fight: every §4 item the
-- session's pockets hold, one entry per id, the count capped for the wire,
-- sorted by id.  `name` rides along for the referee's "X used POTION!".
function M.bag(game)
  local counts, names = {}, {}
  for _, pocket in ipairs(BAG_POCKETS) do
    for _, row in ipairs(Gen3.bag.list(pocket)) do
      local id = numericId(row.id)
      local qty = int(row.qty, 0)
      if id and qty > 0 and M.bagEffect(id) then
        counts[id] = (counts[id] or 0) + qty
        names[id] = names[id] or row.name
      end
    end
  end
  local out = {}
  for id, count in pairs(counts) do
    out[#out + 1] = {
      id = id,
      count = min(count, Config.BATTLE_BAG_COUNT_MAX),
      name = M.wireName(names[id] or Gen3.itemName(id) or "", "move") or nil,
    }
  end
  table.sort(out, function(a, b) return a.id < b.id end)
  while #out > Config.BATTLE_BAG_MAX do out[#out] = nil end
  return out
end

-- An NPC trainer's kit (the engine trainer row's `items`, up to four numeric
-- ids, one use each), restricted to §4 so an item the sim does not know can
-- never refuse the whole side.
function M.trainerBag(trainer)
  if type(trainer) ~= "table" or type(trainer.items) ~= "table" then return nil end
  local counts = {}
  for _, raw in ipairs(trainer.items) do
    local id = numericId(raw)
    if id and id > 0 and M.bagEffect(id) then counts[id] = (counts[id] or 0) + 1 end
  end
  local out = {}
  for id, count in pairs(counts) do out[#out + 1] = { id = id, count = count } end
  table.sort(out, function(a, b) return a.id < b.id end)
  if #out == 0 then return nil end
  return out
end

return M
