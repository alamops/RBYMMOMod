-- A move row's `extra` (PROTOCOL 37): what a content mod's move does besides
-- its damage, as data.
--
-- The referee holds no move table and runs no mod's code, so a move whose
-- effect is a mod's own used to fight as a plain hit (or as nothing at all,
-- at power 0).  A mod that *describes* the effect -- src/ModMoves.lua asks it
-- -- has the description ride on the row here, and the three intermediators
-- play it with their own stat, status and healing routines, so everything
-- that answers a cart's effect (Substitute, Safeguard, Mist, abilities, type
-- immunities) answers this one too.
--
--   self, foe      { <stat> = -3..3 }  stages on the user / on the target,
--                  in the generation's own sheet keys (Gen 1 spd is Speed;
--                  a key the generation has no stat for is ignored)
--   chance         1..100  odds of `self` and of `foe` on a move that hits
--   status         SLP PSN TOX BRN FRZ PAR CNF
--   statusChance   1..100
--   flinch         1..100
--   drain          1..75 heals that percent of the damage dealt,
--                  -100..-1 costs the user that percent as recoil
--   heal           1..75   percent of maximum HP
--   healFoe        true    `heal` is the target's, not the user's
--   sandHeal       1..75   `heal` in a sandstorm
--   hits           2..10   strikes
--   multi          true    two to five strikes, at the cart's own odds
-- Gen 3 only:
--   crit           true    always a critical hit
--   double         power x2 while: status | poison | sleep | half (the
--                  target's), noItem (the user's)
--   boosts         true    20 more power for each stage the user is up
--   needs          attack (the target is about to attack) | first (the user's
--                  first turn out); the move fails otherwise
--   cost           1..50   percent of maximum HP the move costs its user
--
-- The bounds are the balance rule too: no description can ask for more than
-- the official games ever gave one move.  Everything is optional.  Pure: no
-- engine, no state.  Twin of server/lib/moveExtra.js, held to it by
-- tests/fixtures/move_extra_vectors.json.

local M = {}

-- The order stages are applied and announced in.
M.STATS = { "atk", "def", "spa", "spd", "spc", "spe", "acc", "eva" }
M.STATUSES = { SLP = true, PSN = true, TOX = true, BRN = true, FRZ = true, PAR = true, CNF = true }
M.DOUBLES = { status = true, poison = true, sleep = true, half = true, noItem = true }
M.NEEDS = { attack = true, first = true }

-- field -> { lowest, highest }; 0 is never a value (it says nothing).
M.NUMBERS = {
  chance = { 1, 100 }, statusChance = { 1, 100 }, flinch = { 1, 100 },
  drain = { -100, 75 }, heal = { 1, 75 }, sandHeal = { 1, 75 },
  hits = { 2, 10 }, cost = { 1, 50 },
}
M.FLAGS = { "healFoe", "multi", "crit", "boosts" }
M.STAGE_LIMIT = 3

local function whole(value, lo, hi)
  if type(value) ~= "number" or value ~= value or value % 1 ~= 0 then return nil end
  if value < lo or value > hi or value == 0 then return nil end
  return value
end

-- { ok, stages | nil }: nil stages when the table names none.
local function stages(raw)
  if type(raw) ~= "table" then return false end
  local out = nil
  for _, stat in ipairs(M.STATS) do
    if raw[stat] ~= nil then
      local n = whole(raw[stat], -M.STAGE_LIMIT, M.STAGE_LIMIT)
      if n == nil then return false end
      out = out or {}
      out[stat] = n
    end
  end
  return true, out
end

-- Reads a row's `extra` into a fresh, bounded copy.  Returns ok, extra: ok is
-- false for anything present and unreadable (the sanitisers refuse the row
-- over it), and extra is nil when it says nothing this build knows.  An
-- unknown key is dropped.
function M.read(raw)
  if raw == nil then return true, nil end
  if type(raw) ~= "table" then return false, nil end
  local out, any = {}, false
  for _, key in ipairs({ "self", "foe" }) do
    if raw[key] ~= nil then
      local ok, set = stages(raw[key])
      if not ok then return false, nil end
      if set then out[key] = set; any = true end
    end
  end
  for key, range in pairs(M.NUMBERS) do
    if raw[key] ~= nil then
      local n = whole(raw[key], range[1], range[2])
      if n == nil then return false, nil end
      out[key] = n
      if key ~= "chance" and key ~= "statusChance" and key ~= "sandHeal" then any = true end
    end
  end
  for key, set in pairs({ status = M.STATUSES, double = M.DOUBLES, needs = M.NEEDS }) do
    if raw[key] ~= nil then
      if type(raw[key]) ~= "string" or not set[raw[key]] then return false, nil end
      out[key] = raw[key]
      any = true
    end
  end
  for _, key in ipairs(M.FLAGS) do
    if raw[key] ~= nil then
      if type(raw[key]) ~= "boolean" then return false, nil end
      if raw[key] then
        out[key] = true
        if key ~= "healFoe" then any = true end
      end
    end
  end
  if not any then return true, nil end
  return true, out
end

-- Whether a set of stages lowers any (what Mist and the computer's extra miss
-- answer on Gen 1 and 2).
function M.lowers(set)
  for _, n in pairs(set) do
    if n < 0 then return true end
  end
  return false
end

-- The copy a referee's own row copy makes: unreadable is absent.
function M.copy(raw)
  local ok, extra = M.read(raw)
  if ok then return extra end
  return nil
end

return M
