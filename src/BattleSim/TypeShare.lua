-- One fight, several type charts (Gen 1 / Gen 2, PROTOCOL 38).
--
-- A Red or Gold ruleset is the host's chart, and every index on the host's
-- uploads is a place on the host's axis.  A type only another player's mod
-- adds had no row there and fought as neutral, and two mods could give one
-- number to two types.  Each human party therefore states its own axis by
-- name and the matchups of the types a mod added (`typeChart`,
-- Wire.battleParty); this file folds them into one field before the referee
-- is created:
--
--   * one axis -- the host's, then the types only the others know, up to
--     Config.BATTLE_TYPE_MAX.  Each seat's sheets are renumbered onto it, and
--     a type that does not fit takes the index past every chart, which the
--     referee reads as neutral;
--   * one base chart -- the host's cells, plus the matchups of every type the
--     host does not know.  The computer's moves fight on it;
--   * one set of rules per seat whose copy says something else about a mod's
--     type: a player's moves use that player's own matchups, so when two mods
--     disagree the attacker's version decides.
--
-- **A matchup between two of the cart's own types is always the host's.**  A
-- party that states one is not believed, so nobody can rewrite the game's own
-- chart from the guest's seat.  Seats that know the same types change nothing:
-- the ruleset comes back as it went in.
--
-- Twin of server/lib/battle/TypeShare.js, line for line.  Nothing raises; no
-- engine, no Config: the caller passes the width.

local M = {}

-- The types each cart has, by registry id.  Ids only: every matchup and
-- category comes from the players' own games.  Red has no Dark or Steel, so
-- there a mod that adds them owns them.
local GEN1 = { NORMAL = true, FIGHTING = true, FLYING = true, POISON = true,
  GROUND = true, ROCK = true, BUG = true, GHOST = true, FIRE = true, WATER = true,
  GRASS = true, ELECTRIC = true, PSYCHIC_TYPE = true, ICE = true, DRAGON = true,
  BIRD = true }
local GEN2 = { DARK = true, STEEL = true, CURSE_TYPE = true }
for id in pairs(GEN1) do GEN2[id] = true end
M.CART = { GEN1, GEN2 }

function M.isCart(generation, id)
  return (generation == 2 and GEN2 or GEN1)[id] == true
end

local function copyList(list)
  local out = {}
  for i = 1, #(list or {}) do out[i] = list[i] end
  return out
end

local function copyChart(chart)
  local out = {}
  for i = 1, #chart do out[i] = copyList(chart[i]) end
  return out
end

local function setOf(list)
  local out = {}
  for i = 1, #(list or {}) do out[list[i]] = true end
  return out
end

-- `rules`: { chart, typeIds, specialTypes?, chartOrder? } as the host sent it.
-- `seats`: a list of { id, typeChart } -- the human seats, in field order.
-- Returns nil when there is nothing to share (no axis by name, or a chart of
-- another width), else { rules, maps, own }:
--   rules  the ruleset's four fields for the merged field (never the input
--          tables when anything was added)
--   maps   seat id -> { [seat index] = merged index }, only where they differ
--   own    seat id -> { chart, chartOrder, specialTypes }, only where that
--          player's copy disagrees with the base about a mod's type
function M.merge(generation, rules, seats, width)
  if type(rules) ~= "table" or type(rules.typeIds) ~= "table"
      or type(rules.chart) ~= "table" or #rules.typeIds ~= #rules.chart then
    return nil
  end
  local ids, index = copyList(rules.typeIds), {}
  for i = 1, #ids do
    if index[ids[i]] == nil then index[ids[i]] = i - 1 end
  end
  local chart = copyChart(rules.chart)
  local order = rules.chartOrder and copyList(rules.chartOrder) or nil
  local special = copyList(rules.specialTypes)
  local maps, own, added = {}, {}, false

  -- The axis and the base chart.
  for _, seat in ipairs(seats) do
    local tc = seat.typeChart
    if tc then
      local map, fresh, moved = {}, {}, false
      for i = 1, #tc.ids do
        local id = tc.ids[i]
        if index[id] == nil and #ids < width then
          ids[#ids + 1] = id
          index[id] = #ids - 1
          fresh[#ids - 1] = true
          added = true
          for r = 1, #chart do chart[r][#ids] = 100 end
          local row = {}
          for c = 1, #ids do row[c] = 100 end
          chart[#ids] = row
        end
        map[i - 1] = index[id] or width
        if map[i - 1] ~= i - 1 then moved = true end
      end
      if moved then maps[seat.id] = map end
      seat.map = map
      for i = 1, #tc.rows - 2, 3 do
        local a, d = map[tc.rows[i]], map[tc.rows[i + 1]]
        if a < width and d < width and (fresh[a] or fresh[d]) then
          chart[a + 1][d + 1] = tc.rows[i + 2]
          if order then
            order[#order + 1] = a
            order[#order + 1] = d
          end
        end
      end
      for i = 1, #tc.special do
        local t = map[tc.special[i]]
        if fresh[t] then special[#special + 1] = t end
      end
    end
  end

  -- What each seat's own copy says about the types a mod added.
  local baseSpecial = setOf(special)
  for _, seat in ipairs(seats) do
    local tc, map = seat.typeChart, seat.map
    if tc then
      local mine = {}
      for i = 1, #tc.rows - 2, 3 do
        mine[tc.rows[i] * 256 + tc.rows[i + 1]] = tc.rows[i + 2]
      end
      local says = setOf(tc.special)
      local rows, differs, owned = nil, false, {}
      local sort, sortDiffers = {}, false
      for a = 0, #tc.ids - 1 do
        local modA = not M.isCart(generation, tc.ids[a + 1])
        if modA and map[a] < width then
          sort[map[a]] = says[a] == true
          if (says[a] == true) ~= (baseSpecial[map[a]] == true) then sortDiffers = true end
        end
        for d = 0, #tc.ids - 1 do
          if (modA or not M.isCart(generation, tc.ids[d + 1]))
              and map[a] < width and map[d] < width then
            local pct = mine[a * 256 + d]
            local ma, md = map[a], map[d]
            owned[ma * 256 + md] = pct or false
            if chart[ma + 1][md + 1] ~= (pct or 100) then
              rows = rows or copyChart(chart)
              rows[ma + 1][md + 1] = pct or 100
              differs = true
            end
          end
        end
      end
      if differs or sortDiffers then
        local out = { chart = rows or chart, chartOrder = order, specialTypes = special }
        -- Red's walk: the rows this copy does not state drop out, the ones it
        -- adds go last, and everything else keeps its place.
        if differs and order then
          local walk, seen = {}, {}
          for i = 1, #order - 1, 2 do
            local key = order[i] * 256 + order[i + 1]
            if owned[key] ~= false then
              walk[#walk + 1] = order[i]
              walk[#walk + 1] = order[i + 1]
              seen[key] = true
            end
          end
          for i = 1, #tc.rows - 2, 3 do
            local ma, md = map[tc.rows[i]], map[tc.rows[i + 1]]
            local key = ma * 256 + md
            if owned[key] and not seen[key] then
              seen[key] = true
              walk[#walk + 1] = ma
              walk[#walk + 1] = md
            end
          end
          out.chartOrder = walk
        end
        if sortDiffers then
          local list = {}
          for i = 1, #special do
            if sort[special[i]] == nil then list[#list + 1] = special[i] end
          end
          for a = 0, #tc.ids - 1 do
            if sort[map[a]] then list[#list + 1] = map[a] end
          end
          out.specialTypes = list
        end
        own[seat.id] = out
      end
    end
    seat.map = nil
  end

  local merged = rules
  if added then
    merged = { chart = chart, typeIds = ids, chartOrder = order,
      specialTypes = (rules.specialTypes or #special > 0) and special or nil }
  end
  return { rules = merged, maps = maps, own = own }
end

-- Move rows with their types on the merged axis: copies, never the input.
function M.moves(list, map, width)
  if not map or type(list) ~= "table" then return list end
  local out = {}
  for i = 1, #list do
    local move = {}
    for k, v in pairs(list[i]) do move[k] = v end
    move.type = map[move.type] or width
    out[i] = move
  end
  return out
end

-- ...and a whole party.
function M.mons(list, map, width)
  if not map or type(list) ~= "table" then return list end
  local out = {}
  for i = 1, #list do
    local mon = {}
    for k, v in pairs(list[i]) do mon[k] = v end
    if type(mon.types) == "table" then
      local types = {}
      for t = 1, #mon.types do types[t] = map[mon.types[t]] or width end
      mon.types = types
    end
    mon.moves = M.moves(mon.moves, map, width)
    out[i] = mon
  end
  return out
end

return M
