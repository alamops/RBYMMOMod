-- A move mod's types and effects in Gen 3 MMO battles (PROTOCOL 35).
--
--   * each seat's moves fight on its owner's type chart, and a type only one
--     copy knows borrows that copy's rows (BattleSim3 Types.mergeCharts);
--   * two copies that know the same types fight exactly as before;
--   * Wire keeps a Gen 3 party's own chart, and drops (never refuses) a bad one;
--   * Sheet3 sends a mod's type id as it is and a mod's own effect id as a
--     plain hit / Splash, and reads a type the engine keeps outside its table.
--
-- Every chart here is invented (types 16 and 18 stand for "a cart type" and
-- "a mod's type"); nothing is read from a cart.
local ROOT = (arg[0]:match('^(.*)/tests/[^/]+$')) or '.'
local mod = { generation = 3, game = { generation = 3 }, id = 'rby_mmo',
  log = { warn = function() end, info = function() end, error = function() end },
  options = { get = function() end } }
local cache = {}
local function need(name)
  if cache[name] then return cache[name] end
  cache[name] = assert(loadfile(ROOT .. '/src/' .. name .. '.lua'))(need, mod)
  return cache[name]
end
local passed = 0
local function eq(a, b, label)
  assert(a == b, label .. ': expected ' .. tostring(b) .. ', got ' .. tostring(a))
  passed = passed + 1
end
local function same(a, b, label)
  eq(#a, #b, label .. ' (length)')
  for i = 1, #a do eq(a[i], b[i], label .. ' [' .. i .. ']') end
end

local Types, Turn, Wire = need('BattleSim3/Types'), need('BattleSim3/Turn'), need('Wire')
local Sheet3, Config = need('Sheet3'), need('Config')

-- A cart chart (type 11 > 10 super, the sentinel, 0 > 7 immune) and the same
-- chart from a copy whose mod adds type 18 (18 > 16 super, 16 > 18 immune) and
-- drops the 0 > 7 row (it keeps a 7 > 0 row, so it still names both types).
local V = { 11, 10, 20, -1, -1, 0, 0, 7, 0 }
local M = { 11, 10, 20, 18, 16, 20, 16, 18, 0, 7, 0, 0, -1, -1, 0 }

-- ------- mergeCharts
eq(Types.mergeCharts(V, V), V, 'same chart: own, untouched')
eq(Types.mergeCharts(V, nil), V, 'no other chart: own')
eq(Types.mergeCharts(nil, V), nil, 'no own chart: nil')
same(Types.mergeCharts(V, M), { 11, 10, 20, 18, 16, 20, 16, 18, 0, -1, -1, 0, 0, 7, 0 },
  'a vanilla chart borrows only the rows naming type 18, ahead of the sentinel')
same(Types.mergeCharts(M, V), M, 'a modded chart borrows nothing it already has a type for')

-- ------- cartChart, and the hub cutting a ranked fight's charts with it
eq(Types.cartChart(V), V, 'a cart chart is untouched')
eq(Types.cartChart(nil), nil, 'no chart')
same(Types.cartChart(M), { 11, 10, 20, 7, 0, 0, -1, -1, 0 }, 'every row naming type 18 is dropped')

same(Types.cartChart({ 0, 9, 0, 9, 9, 0, 11, 10, 20 }), { 11, 10, 20 }, 'and so is every row naming MYSTERY')
eq(Types.unknownTo(V, 18, 18), true, 'a type no chart names')
eq(Types.unknownTo(M, 18, 18), false, '...one it does')
eq(Types.unknownTo(V, 18, 8), false, '...and a cart type beside it')
eq(Types.unknownTo(nil, 18), true, '...with no chart at all')

-- ------- the referee
local function row(num, t)
  return { id = 'MOVE_' .. num, num = num, effect = 0, power = 60, accuracy = 100, pp = 15,
    maxPp = 15, type = t, chance = 0, target = 0, priority = 0, flags = 0 }
end
local function mon(t, moveType)
  return { generation = 3, species = 'MON', speciesNum = 1, level = 50, hp = 300, maxHp = 300,
    stats = { atk = 100, def = 100, spe = 100, spa = 100, spd = 100 }, types = { t },
    ability = 0, heldItem = 0, gender = 'M', moves = { row(t + 100, moveType or t) } }
end
local function fight(ruleset, chartA, chartB, monA, monB)
  local b = assert(Turn.create({ id = 'x', mode = 'pvp', seed = 7, typeTable = ruleset,
    sides = { a = { { playerId = 'a', typeTable = chartA, mons = { monA } } },
      b = { { playerId = 'b', typeTable = chartB, mons = { monB } } } } }))
  b:drainEvents()
  b:submitChoice('a', { action = 'fight', move = 0 })
  b:submitChoice('b', { action = 'fight', move = 0 })
  local out = {}
  for _, e in ipairs(b:drainEvents()) do
    if e.t == 'msg' or e.t == 'damage' then out[#out + 1] = e.t .. ':' .. tostring(e.text or e.amount) end
  end
  return table.concat(out, '|')
end
local function has(text, needle) return text:find(needle, 1, true) ~= nil end

-- A vanilla host (ruleset V), a modded guest (b, chart M).
local mixed = fight(V, V, M, mon(16), mon(18))
eq(has(mixed, "It's super effective!"), true, "the mod's type-18 move is super effective on 16")
eq(has(mixed, "It doesn't affect"), true, "the vanilla player's 16 move borrows the mod's 16 > 18 immunity")

-- The vanilla player's own rows stand even when the host runs the mod: their
-- type-0 move still cannot touch a type-7 monster, though M dropped that row.
local hostModded = fight(M, V, M, mon(0), mon(7, 11))
eq(has(hostModded, "It doesn't affect"), true, "a vanilla seat's moves keep its own chart")

-- Two copies with the same chart: identical to a fight with no seat charts.
eq(fight(V, V, V, mon(11), mon(10)), fight(V, nil, nil, mon(11), mon(10)),
  'same charts on both seats fight exactly as before')
eq(fight(nil, M, M, mon(18), mon(16)), fight(nil, nil, nil, mon(18), mon(16)),
  'no ruleset chart stays neutral whatever the seats send')

-- ------- the wire
local function sheet()
  local m = mon(18)
  m.speciesId, m.abilityName, m.weight = '1', 'BLAZE', 100
  m.beatUp, m.holdEffect, m.holdEffectParam = { atk = 20, def = 20 }, 0, 0
  m.friendship, m.nature, m.hiddenPower = 70, 0, { type = 1, power = 50 }
  return m
end
local function party(chart)
  return { battle = 'b1', generation = 3, typeTable = chart, mons = { sheet() } }
end
local p = Wire.battleParty(party(M), 3)
eq(p ~= nil, true, 'a Gen 3 party with its own chart reads')
same(p.typeTable, M, 'and keeps the chart')
local bad = Wire.battleParty(party({ 1, 2 }), 3)
eq(bad ~= nil and bad.typeTable == nil, true, 'a malformed chart is dropped, the party still reads')
eq(Config.BATTLE_TYPE_TABLE3_MAX, 200, 'the chart cap leaves room for a type mod')

-- ------- a real fight through the hub: ANN and BOB, one of them modded
do
  local Hub, TypeShare = need('Hub'), need('BattleSim/TypeShare')
  local function duel(chartA, chartB, a, b, ability, extra)
    local hub = Hub.new({ maxPlayers = 4, generation = 3 })
    hub.forceBattleSeed = 11
    local function join(name, fill)
      local peer = { outbox = {} }
      function peer:send(msg) self.outbox[#self.outbox + 1] = msg return true end
      function peer:close() end
      local client = hub:accept(peer)
      hub:receive(client, { type = Wire.HELLO, proto = Config.PROTOCOL, name = name, map = 'FR_TOWN',
        x = 5, y = 5, facing = 'down', generation = 3, version = 'firered', playerId = fill:rep(32) })
      return client, peer
    end
    local ann, peer = join('ANN', 'a')
    local bob = join('BOB', 'b')
    hub:receive(ann, { type = Wire.REQUEST, to = bob.id, kind = 'battle' })
    hub:receive(bob, { type = Wire.RESPOND, to = ann.id, kind = 'battle', accept = true })
    local id = ann.sessionId
    hub:receive(ann, { type = Wire.BATTLE_RULESET, battle = id, generation = 3, typeTable = chartA })
    for client, seat in pairs({ [ann] = { chartA, a }, [bob] = { chartB, b } }) do
      local p = party(seat[1])
      p.type, p.battle, p.mons[1].types, p.mons[1].moves[1].type = Wire.BATTLE_PARTY, id, { seat[2] }, seat[2]
      if client == bob and ability then p.mons[1].ability, p.mons[1].abilityName = ability, 'WONDER_GUARD' end
      if client == bob then p.mons[1].moves[1].extra = extra end
      hub:receive(client, p)
    end
    eq(hub.battles[id].sim ~= nil, true, 'the fight starts')
    peer.outbox = {}
    hub:receive(ann, { type = Wire.BATTLE_CHOICE, battle = id, action = 'fight', move = 0 })
    hub:receive(bob, { type = Wire.BATTLE_CHOICE, battle = id, action = 'fight', move = 0 })
    local out, hits = {}, 0
    for _, e in ipairs(peer.outbox) do
      if e.type == Wire.BATTLE_EVENT then
        out[#out + 1] = tostring(e.text)
        if e.t == 'damage' then hits = hits + 1 end
      end
    end
    return table.concat(out, '|'), hits
  end
  for name, charts in pairs({ guest = { V, M }, host = { M, V }, both = { M, M } }) do
    local said, hits = duel(charts[1], charts[2], 16, 18)
    eq(has(said, 'effective') or has(said, "doesn't affect"), false, 'ranked: neutral, modded ' .. name)
    eq(hits, 2, 'ranked: both hit, modded ' .. name)
  end
  eq(has((duel(V, M, 11, 10)), 'super effective'), true, "ranked: the cart's own matchups stand")
  local cheat = { 11, 10, 20, 10, 11, 20, -1, -1, 0, 0, 7, 0 }
  eq(select(2, (duel(V, cheat, 11, 10)):gsub('super effective', '')), 1,
    "ranked: a player's own copy cannot rewrite the cart's matchups")
  local said, hits = duel(V, M, 16, 18, 25)
  eq(hits, 2, 'ranked: WONDER GUARD on a mod type does not stop everything')
  said, hits = duel(V, M, 16, 16, 25)
  eq(has(said, 'WONDER GUARD') and hits, 1, 'ranked: ...and on a cart type it is what it was')
  -- A move mod's effect on a mod type's move (PROTOCOL 37).
  said, hits = duel(V, M, 16, 18, nil, { drain = 50 })
  eq(has(said, 'energy drained') and hits == 2 and not has(said, 'effective'), true,
    'ranked: the type is neutral and the effect still plays')
  -- The rule goes by the fight's mode alone: the same parties, not ranked.
  TypeShare.RANKED['1v1'] = nil
  eq(has((duel(V, M, 16, 18)), 'super effective'), true, 'not ranked: the mod type keeps its matchups')
  said = duel(V, M, 16, 18, nil, { drain = 50 })
  eq(has(said, 'super effective') and has(said, 'energy drained'), true, 'not ranked: both count')
  TypeShare.RANKED['1v1'] = true
end

-- ------- the sheet
eq(Sheet3.wireType(18, 0), 18, "a mod's type id rides as it is")
eq(Sheet3.wireType(17, 0), 17, "a cart type rides as it is")
eq(Sheet3.wireType(40, 0), 0, 'a type past the wire cap fights as the fallback')
eq(Sheet3.wireType(nil, 9), 9, 'no type: the fallback')
eq(Sheet3.refereeEffect(85, 0), 85, 'a cart effect is kept')
eq(Sheet3.refereeEffect(213, 0), 213, 'the last cart effect is kept')
eq(Sheet3.refereeEffect(250, 0), Config.GEN3_EFFECT_SPLASH, "a mod's status effect fights as Splash")
eq(Sheet3.refereeEffect(250, 90), Config.GEN3_EFFECT_HIT, "a mod's attack effect fights as a plain hit")

-- An engine whose mod type (18) lives outside Types.TABLE.
local CART = { 11, 10, 20, -1, -1, 0, 0, 7, 0 }
local engineTypes = {
  name = function(t)
    if t == 18 then return 'MODTYPE' end
    if t <= 17 then return 'T' .. t end
    return nil
  end,
  typeCalc = function(atk, def)
    if atk == 18 and def == 16 then return nil, nil, 2 end
    if atk == 16 and def == 18 then return nil, nil, 0 end
    if atk == 11 and def == 10 then return nil, nil, 2 end
    return nil, nil, 1
  end,
}
same(Sheet3.withModTypes(CART, engineTypes),
  { 11, 10, 20, 18, 16, 20, 16, 18, 0, -1, -1, 0, 0, 7, 0 },
  "a type the engine names past 17 gets its matchups, ahead of the sentinel")
eq(Sheet3.withModTypes(CART, { name = function(t) return t <= 17 and 'T' or nil end,
  typeCalc = engineTypes.typeCalc }), CART, 'no mod type: the cart table, untouched')
eq(Sheet3.withModTypes(M, engineTypes), M, 'a table that already names the type is untouched')
same(Sheet3.withModTypes(CART, { name = engineTypes.name, typeCalc = function() return nil, nil, 1 end }),
  { 11, 10, 20, 18, 18, 10, -1, -1, 0, 0, 7, 0 },
  'a mod type with only neutral matchups is still named, by one neutral row')
-- ...so a chart naming it that way borrows nobody's rows for it.
local NEUTRAL18 = { 11, 10, 20, 16, 16, 5, 18, 18, 10, -1, -1, 0, 0, 7, 0 }
eq(Types.mergeCharts(NEUTRAL18, M), NEUTRAL18, 'a named neutral type borrows nothing')
eq(Wire.battleParty({ battle = 'b1', generation = 3, mons = { (function()
  local m = sheet(); m.types = { 25 }; return m end)() } }, 3) ~= nil, true,
  'a Gen 3 sheet with a mod type past 19 reads')

print(passed .. '/' .. passed .. ' checks passed (gen3_mod_types)')
