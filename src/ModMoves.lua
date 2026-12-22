-- What a move mod's own move does, asked of the mod that added it.
--
-- The referee has no move table and runs no mod's code, so it can only play an
-- effect that travels on the move row (src/MoveExtra.lua, PROTOCOL 37).  A
-- move mod describes its moves to other mods through its exports; this module
-- reads those descriptions at runtime and turns them into that shape.  No
-- move data is kept here: a player without the mod sends none.
--
-- The exports it reads, from each mod in Config.MOVE_MOD_IDS (WoobleDex's, and
-- any provider of the same ones):
--
--   Gen 3     moveExtra(num) -> { self = { stat = n }, foe = { stat = n },
--             chance, ailment, ailmentChance, flinch, drain, heal, healTarget,
--             sandHeal } | nil, and moveRule(num) -> rule, hits
--   Gen 1/2   moveById(id) -> PokeAPI's facts for the move: category, target,
--             statChanges = { { stat, change } }, statChance, ailment,
--             ailmentChance, flinchChance, drain, healing, minHits, maxHits,
--             critRate
--
-- Values past MoveExtra's bounds are brought inside them, so a description
-- cannot give a move more than the official games gave one.  Nothing here
-- raises: a mod that throws costs its own effect, never the battle.

local need, mod = ...
local Config = need("Config")
local MoveExtra = need("MoveExtra")

local M = {}

-- Stat names as the exports spell them -> the sheet's keys, per generation.
local STATS = {
  attack = "atk", defense = "def", spAtk = "spa", spDef = "spd", speed = "spe",
  ["special-attack"] = "spa", ["special-defense"] = "spd",
  accuracy = "acc", evasion = "eva",
}
-- Gen 1's one Special, and `spd` is its Speed (Wire STAT_KEYS_GEN1).
local STATS1 = {
  attack = "atk", defense = "def", speed = "spd",
  ["special-attack"] = "spc", ["special-defense"] = "spc",
  accuracy = "acc", evasion = "eva",
}

local STATUS = {
  BURN = "BRN", FREEZE = "FRZ", PARALYSIS = "PAR", POISON = "PSN", TOXIC = "TOX",
  SLEEP = "SLP", CONFUSION = "CNF",
}

-- moveExtra's companion: the rules the referee can play as data.  A rule that
-- is not here (switching out, hazards, terrain, rooms ...) is not sent, and
-- the move keeps the rest of its description.
local RULES = {
  STORM_THROW = { crit = true }, FROST_BREATH = { crit = true }, WICKED_BLOW = { crit = true },
  SURGING_STRIKES = { crit = true }, FLOWER_TRICK = { crit = true },
  HEX = { double = "status" }, VENOSHOCK = { double = "poison" },
  WAKE_UP_SLAP = { double = "sleep" }, BRINE = { double = "half" },
  ACROBATICS = { double = "noItem" },
  STORED_POWER = { boosts = true }, POWER_TRIP = { boosts = true },
  SUCKER_PUNCH = { needs = "attack" }, FIRST_IMPRESSION = { needs = "first" },
  MIND_BLOWN = { cost = 50 }, CHLOROBLAST = { cost = 50 },
}

local function whole(value)
  local n = tonumber(value)
  if not n or n ~= n then return nil end
  n = n < 0 and -math.floor(-n) or math.floor(n)
  if n == 0 then return nil end
  return n
end

-- A number inside MoveExtra's range for `key`; nil for none, or for one under
-- the range (a -5% heal says nothing this can play).
local function bounded(key, value)
  local n, range = whole(value), MoveExtra.NUMBERS[key]
  if not n then return nil end
  if n > range[2] then n = range[2] end
  if n < range[1] then
    if range[1] >= 0 then return nil end
    n = range[1]
  end
  return n
end

local function addStage(set, stat, change)
  local n = whole(change)
  if not (stat and n) then return set end
  local cap = MoveExtra.STAGE_LIMIT
  n = math.max(-cap, math.min(cap, n))
  set = set or {}
  -- Two of the mod's stats can be one of the sheet's (Red's Special): the
  -- larger change stands, not their sum.
  local now = set[stat]
  if now == nil or math.abs(n) > math.abs(now) then set[stat] = n end
  return set
end

local function ask(ex, name, arg)
  if type(ex[name]) ~= "function" then return nil end
  local ok, a, b = pcall(ex[name], arg)
  if ok then return a, b end
  return nil
end

-- Every known move mod's exports, in the config's order.
local function eachMod()
  local out = {}
  if not (mod and type(mod.find) == "function") then return out end
  for _, id in ipairs(Config.MOVE_MOD_IDS or {}) do
    local ok, handle = pcall(mod.find, id)
    local ex = ok and type(handle) == "table" and handle.exports or nil
    if type(ex) == "table" then out[#out + 1] = ex end
  end
  return out
end

-- The one door out: what the referee's own reader makes of it, or nil.
local function finish(out)
  return MoveExtra.copy(out)
end

-- moveExtra / moveRule's shape -> a row's `extra`.
function M.fromExtra(spec, rule, hits)
  local out = {}
  if type(spec) == "table" then
    for _, side in ipairs({ "self", "foe" }) do
      if type(spec[side]) == "table" then
        for name, change in pairs(spec[side]) do
          out[side] = addStage(out[side], STATS[name], change)
        end
      end
    end
    out.chance = bounded("chance", spec.chance)
    out.status = type(spec.ailment) == "string" and STATUS[spec.ailment:upper()] or nil
    if out.status then out.statusChance = bounded("statusChance", spec.ailmentChance) end
    out.flinch = bounded("flinch", spec.flinch)
    out.drain = bounded("drain", spec.drain)
    out.heal = bounded("heal", spec.heal)
    if out.heal then
      out.sandHeal = bounded("sandHeal", spec.sandHeal)
      if spec.healTarget == "foe" then out.healFoe = true end
    end
  end
  if hits == true then
    out.multi = true
  else
    local n = whole(hits)
    if n and n >= 2 then out.hits = bounded("hits", n) end
  end
  for key, value in pairs(type(rule) == "string" and RULES[rule] or {}) do out[key] = value end
  return finish(out)
end

-- PokeAPI targets that are the user's own side.
local OWN = {
  user = true, ["users-field"] = true, ["user-and-allies"] = true,
  ["user-or-ally"] = true, ["all-allies"] = true,
}

-- ...and the ones that reach the opponent.  A power-0 move aimed at neither (an
-- ally, everybody, the field) sends nothing: the row has no way to say it.
local FOE = {
  ["selected-pokemon"] = true, ["selected-pokemon-me-first"] = true,
  ["random-opponent"] = true, ["all-opponents"] = true,
  ["all-other-pokemon"] = true, ["opponents-field"] = true,
}

-- moveById's shape -> a row's `extra`, and whether the move crits more often.
-- An odds of 0 on a move whose category says it has the effect is PokeAPI's
-- "always".
function M.fromFacts(rec, generation)
  if type(rec) ~= "table" or type(rec.category) ~= "string" then return nil, false end
  local names = generation == 1 and STATS1 or STATS
  -- PokeAPI's own spelling is "damage+lower"; WoobleDex's is "damage-lower".
  local kind, own, out = rec.category:gsub("+", "-"), OWN[rec.target] == true, {}
  if kind:sub(1, 6) ~= "damage" and not own and not FOE[rec.target] then return nil, false end
  local side
  if kind == "net-good-stats" then side = own and "self" or "foe"
  elseif kind == "damage-raise" then side = "self"
  elseif kind == "damage-lower" or kind == "swagger" then side = "foe" end
  if side and type(rec.statChanges) == "table" then
    for _, row in ipairs(rec.statChanges) do
      if type(row) == "table" then
        out[side] = addStage(out[side], names[row.stat], row.change)
      end
    end
    out.chance = bounded("chance", rec.statChance)
  end
  if (kind == "ailment" or kind == "swagger" or kind == "damage-ailment")
      and type(rec.ailment) == "string" then
    out.status = STATUS[rec.ailment:upper()]
    if out.status then out.statusChance = bounded("statusChance", rec.ailmentChance) end
  end
  if kind == "heal" then
    out.heal = bounded("heal", rec.healing)
    if out.heal and not own then out.healFoe = true end
  end
  if kind:sub(1, 6) == "damage" then
    out.flinch = bounded("flinch", rec.flinchChance)
    out.drain = bounded("drain", rec.drain)
    local low, high = whole(rec.minHits), whole(rec.maxHits)
    if high and high >= 2 then
      if low == high then out.hits = bounded("hits", high) else out.multi = true end
    end
  end
  return finish(out), (tonumber(rec.critRate) or 0) >= 1
end

-- A Gen 3 move number's `extra`, or nil.
function M.forNumber(num)
  for _, ex in ipairs(eachMod()) do
    local spec = ask(ex, "moveExtra", num)
    local rule, hits = ask(ex, "moveRule", num)
    local extra = M.fromExtra(spec, rule, hits)
    if extra then return extra end
  end
  return nil
end

-- A Red / Gold move id's `extra` and high-crit flag; nil, false for none.
function M.forId(id, generation)
  for _, ex in ipairs(eachMod()) do
    local extra, crit = M.fromFacts(ask(ex, "moveById", id), generation)
    if extra or crit then return extra, crit end
  end
  return nil, false
end

return M
