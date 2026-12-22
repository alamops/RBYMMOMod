-- One fight, several type charts (Gen 1 / Gen 2, PROTOCOL 37).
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
-- **A fight between players is ranked, and there a mod's type is neutral**, the
-- host's as well as the guest's (`neutral`): it attacks and defends at 100
-- percent, so no mod can add a type nothing damages.  Its same-type bonus and
-- its Physical / Special split still hold, one split for everybody.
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

-- The modes that settle rating points: the ones with players on both sides.
M.RANKED = { ["1v1"] = true, coop_pvp = true }

function M.isCart(generation, id)
  return (generation == 2 and GEN2 or GEN1)[id] == true
end

-- `chart` as an n by n copy: a cell a narrow row left out is neutral.
local function copyChart(chart, n)
  local out = {}
  for r = 1, n do
    out[r] = {}
    for c = 1, n do out[r][c] = chart[r][c] or 100 end
  end
  return out
end

local function setOf(list)
  local out = {}
  for i = 1, #(list or {}) do out[list[i]] = true end
  return out
end

-- `rules`: { chart, typeIds, specialTypes?, chartOrder? } as the host sent it.
-- `seats`: a list of { id, typeChart } -- every seat, in field order.  A seat
-- with no `typeChart` (the computer's, or a copy that stated none) is read on
-- the host's axis.
-- `neutral`: a ranked fight, where no matchup of a mod's type counts.
-- Returns nil when there is nothing to share (no axis by name, or a chart of
-- another height), else { rules, maps, own, host }:
--   rules  the ruleset's four fields for the merged field (never the input
--          tables when anything was added)
--   maps   seat id -> { [seat index] = merged index }, for every seat once a
--          type was added (an index past a seat's own axis is no type of
--          anybody's), and otherwise only where they differ
--   host   the map of the host's own indices (its Metronome pool), once a type
--          was added
--   own    seat id -> { chart, chartOrder, specialTypes }, only where that
--          player's copy disagrees with the base about a mod's type
function M.merge(generation, rules, seats, width, neutral)
  if type(rules) ~= "table" or type(rules.typeIds) ~= "table"
      or type(rules.chart) ~= "table" or #rules.typeIds ~= #rules.chart then
    return nil
  end
  local ids, index, base = {}, {}, #rules.typeIds
  for i = 1, base do
    ids[i] = rules.typeIds[i]
    if index[ids[i]] == nil then index[ids[i]] = i - 1 end
  end
  local chart = copyChart(rules.chart, base)
  -- An index past the host's own axis named no type, and must not come to name
  -- one a guest adds.
  local order, special = rules.chartOrder and {} or nil, {}
  for i = 1, #(order and rules.chartOrder or {}) - 1, 2 do
    local a, d = rules.chartOrder[i], rules.chartOrder[i + 1]
    if a < base and d < base then
      order[#order + 1] = a
      order[#order + 1] = d
    end
  end
  for _, t in ipairs(rules.specialTypes or {}) do
    if t < base then special[#special + 1] = t end
  end
  local maps, own, added = {}, {}, false
  if neutral then
    local kept = order and {} or nil
    for a = 1, base do
      for d = 1, base do
        if not (M.isCart(generation, ids[a]) and M.isCart(generation, ids[d])) then
          chart[a][d] = 100
        end
      end
    end
    for i = 1, #(order or {}) - 1, 2 do
      if M.isCart(generation, ids[order[i] + 1]) and M.isCart(generation, ids[order[i + 1] + 1]) then
        kept[#kept + 1] = order[i]
        kept[#kept + 1] = order[i + 1]
      end
    end
    order = kept
  end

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
          chart[#ids] = {}
          chart = copyChart(chart, #ids)
        end
        map[i - 1] = index[id] or width
        if map[i - 1] ~= i - 1 then moved = true end
      end
      if moved or #tc.ids < #ids then maps[seat.id] = map end
      seat.map = map
      local stated = {}
      for i = 1, neutral and 0 or #tc.rows - 2, 3 do
        local a, d = map[tc.rows[i]], map[tc.rows[i + 1]]
        -- A cart type the host's axis lacks is still the cart's.
        if a < width and d < width and (fresh[a] or fresh[d])
            and not (M.isCart(generation, ids[a + 1]) and M.isCart(generation, ids[d + 1])) then
          chart[a + 1][d + 1] = tc.rows[i + 2]
          if order and not stated[a * 256 + d] then
            stated[a * 256 + d] = true
            order[#order + 1] = a
            order[#order + 1] = d
          end
        end
      end
      for i = 1, #tc.special do
        local t = map[tc.special[i]]
        if fresh[t] and not M.isCart(generation, ids[t + 1]) then special[#special + 1] = t end
      end
    end
  end
  local host = nil
  if added then
    host = {}
    for i = 0, base - 1 do host[i] = i end
    for _, seat in ipairs(seats) do
      if not maps[seat.id] then maps[seat.id] = seat.map or host end
    end
  end

  -- What each seat's own copy says about the types a mod added.
  local baseSpecial = setOf(special)
  for _, seat in ipairs(seats) do
    local tc, map = seat.typeChart, seat.map
    if tc then
      local mine = {}
      for i = 1, neutral and 0 or #tc.rows - 2, 3 do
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
              rows = rows or copyChart(chart, #ids)
              rows[ma + 1][md + 1] = pct or 100
              differs = true
            end
          end
        end
      end
      -- In a ranked fight everybody shares one split: the host's, or the first
      -- player's who brings a type the host does not know.
      if differs or (sortDiffers and not neutral) then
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
  if added or neutral then
    merged = { chart = chart, typeIds = ids, chartOrder = order,
      specialTypes = (rules.specialTypes or #special > 0) and special or nil }
  end
  return { rules = merged, maps = maps, own = own, host = host }
end

-- Move rows with their types on the merged axis: copies, never the input.  A
-- type off the seat's own axis is `width`, which is past every chart.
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

-- ...and a whole party.  A monster's type off the axis is one further out than
-- a move's, so two types that did not fit never read as the same one (STAB).
function M.mons(list, map, width)
  if not map or type(list) ~= "table" then return list end
  local out = {}
  for i = 1, #list do
    local mon = {}
    for k, v in pairs(list[i]) do mon[k] = v end
    if type(mon.types) == "table" then
      local types = {}
      for t = 1, #mon.types do
        local type_ = map[mon.types[t]] or width
        types[t] = type_ < width and type_ or width + 1
      end
      mon.types = types
    end
    mon.moves = M.moves(mon.moves, map, width)
    out[i] = mon
  end
  return out
end

return M
