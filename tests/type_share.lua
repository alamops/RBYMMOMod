-- One fight, several type charts on Red and Gold (PROTOCOL 37):
-- src/BattleSim/TypeShare.lua, and src/Hub.lua refereeing with it.
--
-- Run: luajit tests/type_share.lua            the checks
--      luajit tests/type_share.lua digest     the same fights as lines, which
--        server/battle_type_share.test.js holds the Node hub to
--
-- Standalone and synthetic: the mod types and every matchup here are invented.

local ROOT = "."
do
  local dir = arg and arg[0] and arg[0]:match("^(.*)[/\\]tests[/\\][^/\\]+$")
  if dir and dir ~= "" then ROOT = dir end
end
local cache = {}
local function need(name)
  if cache[name] == nil then
    cache[name] = assert(loadfile(ROOT .. "/src/" .. name .. ".lua"))(need)
  end
  return cache[name]
end
local Config, Wire, Hub = need("Config"), need("Wire"), need("Hub")
local TypeShare = need("BattleSim/TypeShare")
local DIGEST = arg and arg[1] == "digest"

local passed, failed = 0, 0
local function eq(got, want, what)
  if got == want then passed = passed + 1 else
    failed = failed + 1
    io.stderr:write(("FAIL %s: got %s, want %s\n"):format(what, tostring(got), tostring(want)))
  end
end

local function playerId(seed)
  local out = {}
  for i = 1, 32 do out[i] = ("%x"):format((seed:byte((i - 1) % #seed + 1) + i) % 16) end
  return table.concat(out)
end

local function join(hub, name, generation)
  local peer = { outbox = {} }
  function peer:send(msg) self.outbox[#self.outbox + 1] = msg return true end
  function peer:close() end
  local client = hub:accept(peer)
  hub:receive(client, { type = Wire.HELLO, proto = Config.PROTOCOL, name = name,
    map = "TOWN", x = 5, y = 5, facing = "down", generation = generation,
    version = generation == 2 and "gold" or "red", playerId = playerId(name) })
  return client, peer
end

-- `second`: a stronger NORMAL move beside the first.  `counter`: Gold's COUNTER.
-- `extra`: a move mod's own effect on the first move.
local function sheet(generation, monType, moveType, spc, second, counter, extra)
  local stats = generation == 2 and { atk = 100, def = 100, spe = 50, spa = 60, spd = 140 }
    or { atk = 100, def = 100, spd = 50, spc = spc or 60 }
  local moves = { { id = "thump", pp = 20, power = counter and 1 or 60, accuracy = 255,
    type = moveType, effect = counter and 122 or 0, chance = 0, extra = extra } }
  if second then
    moves[2] = { id = "bump", pp = 20, power = 70, accuracy = 255, type = 0, effect = 0, chance = 0 }
  end
  return { species = "ALPHA", level = 50, hp = 900, maxHp = 900, stats = stats,
    types = { monType }, moves = moves }
end

-- The host's axis is three of the cart's types; ROCK beats FIRE on it.
local function rules(generation, ids, rows)
  ids = ids or { "NORMAL", "ROCK", "FIRE" }
  local out = { type = Wire.BATTLE_RULESET, typeIds = ids, specialTypes = { 2 }, chart = {} }
  for r = 1, #ids do
    out.chart[r] = {}
    for c = 1, #ids do out.chart[r][c] = 100 end
  end
  local order = {}
  for _, row in ipairs(rows or { { 1, 2, 200 } }) do
    out.chart[row[1] + 1][row[2] + 1] = row[3]
    order[#order + 1] = row[1]
    order[#order + 1] = row[2]
  end
  if generation == 1 then out.chartOrder = order end
  return out
end

-- One turn of ANN (host) against BOB; what each was dealt, "a/b".
local function duel(generation, ruleset, ann, bob)
  local hub = Hub.new({ maxPlayers = 4, generation = generation })
  hub.forceBattleSeed = 11
  local a, peer = join(hub, "ANN", generation)
  local b = join(hub, "BOB", generation)
  hub:receive(a, { type = Wire.REQUEST, to = b.id, kind = "battle" })
  hub:receive(b, { type = Wire.RESPOND, to = a.id, kind = "battle", accept = true })
  local id = a.sessionId
  ruleset.battle = id
  hub:receive(a, ruleset)
  for client, seat in pairs({ [a] = ann, [b] = bob }) do
    hub:receive(client, { type = Wire.BATTLE_PARTY, battle = id, typeChart = seat.chart,
      mons = { sheet(generation, seat.mon, seat.move, seat.spc, seat.second, seat.counter, seat.extra) } })
  end
  local sim = hub.battles[id].sim
  local auto = sim:_autoChoice(sim.byId[b.id])
  peer.outbox = {}
  hub:receive(a, { type = Wire.BATTLE_CHOICE, battle = id, action = "fight", move = 0 })
  hub:receive(b, { type = Wire.BATTLE_CHOICE, battle = id, action = "fight", move = 0 })
  local dealt = { a = 0, b = 0, drain = 0 }
  for _, msg in ipairs(peer.outbox) do
    if msg.type == Wire.BATTLE_EVENT and msg.t == "damage" then dealt[msg.side] = msg.amount end
    if msg.type == Wire.BATTLE_EVENT and msg.t == "msg" and tostring(msg.text):find("Sucked health", 1, true) then
      dealt.drain = 1
    end
  end
  dealt.auto = auto and auto.move
  return dealt.a .. "/" .. dealt.b .. "/" .. tostring(dealt.auto) .. "/" .. dealt.drain, dealt
end

local CART = { ids = { "NORMAL", "ROCK", "FIRE" } }
-- BOB's mod: GLOW beats ROCK, FIRE does nothing to GLOW, and it claims NORMAL
-- beats ROCK, which is the cart's business and not his.
local GLOW = { ids = { "NORMAL", "ROCK", "FIRE", "GLOW" },
  rows = { 3, 1, 200, 2, 3, 0, 0, 1, 400 } }
local GLOW_SPECIAL = { ids = GLOW.ids, rows = GLOW.rows, special = { 3 } }
-- ANN's: another type in the same place, and her own idea of GLOW after it.
local MIST = { ids = { "NORMAL", "ROCK", "FIRE", "MIST", "GLOW" },
  rows = { 3, 1, 50, 4, 1, 50, 1, 4, 200 } }
local function mistRules(g)
  return rules(g, MIST.ids, { { 1, 2, 200 }, { 3, 1, 50 }, { 4, 1, 50 }, { 1, 4, 200 } })
end

-- The duels are 1v1s, which are ranked; a co-op or wild fight reads the same
-- parties by its mode alone, so the first ones run with ranking switched off.
eq(TypeShare.RANKED["1v1"] and TypeShare.RANKED.coop_pvp and not TypeShare.RANKED.coop_wild
   and not TypeShare.RANKED.coop_npc and not TypeShare.RANKED.wild, true, "PvP is ranked, and nothing else is")
local lines = {}
for generation = 1, 2 do
  TypeShare.RANKED["1v1"] = nil
  local tag = "Gen " .. generation .. ": "
  local function run(name, ruleset, ann, bob)
    local line, dealt = duel(generation, ruleset, ann, bob)
    lines[#lines + 1] = generation .. " " .. name .. " " .. line
    return dealt
  end
  local plain = run("plain", rules(generation), { chart = CART, mon = 1, move = 0 }, { chart = CART, mon = 1, move = 0 })
  local before = run("absent", rules(generation), { mon = 1, move = 0 }, { mon = 1, move = 0 })
  eq(plain.a .. "/" .. plain.b, before.a .. "/" .. before.b, tag .. "copies with the same types fight as they always did")
  local glow = run("glow", rules(generation), { chart = CART, mon = 1, move = 2 }, { chart = GLOW, mon = 3, move = 3 })
  eq(glow.a > plain.a * 1.8, true, tag .. "the partner's mod type is super effective")
  eq(glow.b, 0, tag .. "and the host's FIRE does nothing to it")
  local forged = run("forged", rules(generation), { chart = CART, mon = 1, move = 0 }, { chart = GLOW, mon = 3, move = 0 })
  eq(forged.a, plain.a, tag .. "a party cannot rewrite the cart's own matchups")
  local special = run("special", rules(generation), { chart = CART, mon = 1, move = 0, spc = 140 }, { chart = GLOW_SPECIAL, mon = 3, move = 3 })
  eq(special.a ~= glow.a and special.a > 0, true, tag .. "and its Special split travels with it")
  -- Both name GLOW, differently: each one's moves use their own copy's.
  local ownA = run("ownA", mistRules(generation), { chart = MIST, mon = 1, move = 4 }, { chart = GLOW, mon = 1, move = 3 })
  eq(ownA.a > plain.a * 1.8 and ownA.b < plain.b * 0.6, true, tag .. "when two mods disagree the attacker's version decides")
  local axis = run("axis", mistRules(generation), { chart = MIST, mon = 4, move = 0 }, { chart = GLOW, mon = 3, move = 1 })
  eq(axis.a, run("axis1", mistRules(generation), { chart = MIST, mon = 0, move = 0 }, { chart = GLOW, mon = 3, move = 1 }).a,
     tag .. "BOB's copy states no ROCK > GLOW row, so his ROCK move is neutral on GLOW")
  local late = run("late", mistRules(generation), { chart = MIST, mon = 1, move = 4 },
    { chart = GLOW, mon = 1, move = 3, second = true })
  eq(late.auto, 1, tag .. "a player who runs out of time gets the pick their own matchups make")
  local stray = run("stray", rules(generation), { chart = CART, mon = 3, move = 0 }, { chart = GLOW, mon = 3, move = 2 })
  eq(stray.a > 0, true, tag .. "an index past the host's axis is not the guest's new type")
  local unnamed = run("unnamed", mistRules(generation), { chart = MIST, mon = 1, move = 0 }, { mon = 3, move = 4 })
  eq(unnamed.a > 0, true, tag .. "a party with no chart is read on the host's axis")
  -- A move mod's type and effect on one row: renumbered, it keeps its effect.
  local sip = run("sip", rules(generation), { chart = CART, mon = 1, move = 2 },
    { chart = GLOW, mon = 3, move = 3, extra = { drain = 50 } })
  eq(sip.a, glow.a, tag .. "a mod type's move with a mod effect hits as super effective")
  eq(sip.drain, 1, tag .. "and plays the effect")
  if generation == 2 then
    -- ANN's GLOW is Physical and BOB's Special: her move is what she says it is.
    local back = run("counter", mistRules(2), { chart = MIST, mon = 1, move = 4 },
      { chart = GLOW_SPECIAL, mon = 1, move = 0, counter = true })
    eq(back.a, back.b * 2, tag .. "COUNTER reads the move on its own user's split")
  end
  TypeShare.RANKED["1v1"] = true
  local guest = run("rankedGuest", rules(generation), { chart = CART, mon = 1, move = 2 }, { chart = GLOW, mon = 3, move = 3 })
  eq(guest.b > 0 and guest.a < glow.a * 0.6, true, tag .. "ranked: the guest's mod type is neutral both ways")
  local rankedSip = run("rankedSip", rules(generation), { chart = CART, mon = 1, move = 0 },
    { chart = GLOW, mon = 3, move = 3, extra = { drain = 50 } })
  eq(rankedSip.a < glow.a * 0.6 and rankedSip.drain == 1, true, tag .. "ranked: neutral, and its effect still plays")
  local host = run("rankedHost", mistRules(generation), { chart = MIST, mon = 1, move = 3 }, { chart = CART, mon = 1, move = 0 })
  eq(host.b > plain.b * 0.8, true, tag .. "ranked: and so is the host's")
  local cart = run("rankedCart", rules(generation), { chart = CART, mon = 2, move = 0 }, { chart = GLOW, mon = 3, move = 1 })
  eq(cart.a > plain.a * 1.8, true, tag .. "ranked: the cart's own matchups stand")
end

-- ------- merge itself: seeded cases, one line each
local seed = 7
local function roll(n) seed = seed * 16807 % 2147483647 return seed % n end
local POOL = { "NORMAL", "FIRE", "WATER", "DARK", "GLOW", "MIST", "SOUND", "VOID" }
local PCT = { 0, 50, 100, 200 }
local function list(t) return table.concat(t or {}, ",") end
local function chartLine(c)
  local out = {}
  for i = 1, #c do out[i] = list(c[i]) end
  return table.concat(out, ";")
end
local function axisOf()
  local ids = {}
  for _, id in ipairs(POOL) do if roll(3) > 0 then ids[#ids + 1] = id end end
  if #ids == 0 then ids[1] = "NORMAL" end
  if roll(2) == 0 then ids[1], ids[#ids] = ids[#ids], ids[1] end
  return ids
end
local function rowsOf(ids)
  local rows = {}
  for _ = 1, roll(7) do
    rows[#rows + 1] = roll(#ids)
    rows[#rows + 1] = roll(#ids)
    rows[#rows + 1] = PCT[roll(4) + 1]
  end
  return rows
end
for case = 1, 200 do
  local generation, width = 1 + case % 2, 5 + case % 4
  local ids = axisOf()
  while #ids > width do ids[#ids] = nil end
  local rows, ruleset = rowsOf(ids), { typeIds = ids, chart = {}, specialTypes = { roll(#ids) } }
  for r = 1, #ids do
    ruleset.chart[r] = {}
    for c = 1, #ids do ruleset.chart[r][c] = 100 end
  end
  local order = {}
  for i = 1, #rows, 3 do
    ruleset.chart[rows[i] + 1][rows[i + 1] + 1] = rows[i + 2]
    order[#order + 1] = rows[i]
    order[#order + 1] = rows[i + 1]
  end
  if generation == 1 and #order > 0 then ruleset.chartOrder = order end
  -- Every fifth host sends a chart a column short of its axis.
  if case % 5 == 0 and #ids > 1 then
    for r = 1, #ids do ruleset.chart[r][#ids] = nil end
  end
  local seats = {}
  for s = 1, 3 do
    local axis = axisOf()
    while #axis > width do axis[#axis] = nil end
    seats[s] = { id = "p" .. s, typeChart = { ids = axis, rows = rowsOf(axis), special = { roll(#axis) } } }
    if roll(6) == 0 then seats[s].typeChart = nil end
  end
  local snapshot = chartLine(ruleset.chart)
  local got = TypeShare.merge(generation, ruleset, seats, width, case % 4 == 0)
  eq(chartLine(ruleset.chart), snapshot, "merge never writes into the ruleset, case " .. case)
  eq(#got.rules.typeIds <= width, true, "the axis stays within its width, case " .. case)
  if case % 4 == 0 then
    local ranked = 0
    for a, from in ipairs(got.rules.typeIds) do
      for d, to in ipairs(got.rules.typeIds) do
        if not (TypeShare.isCart(generation, from) and TypeShare.isCart(generation, to)) then
          if got.rules.chart[a][d] ~= 100 then ranked = ranked + 1 end
          for _, own in pairs(got.own) do if own.chart[a][d] ~= 100 then ranked = ranked + 1 end end
        end
      end
    end
    eq(ranked, 0, "ranked: nobody's mod type has a matchup, case " .. case)
    for _, own in pairs(got.own) do
      eq(list(own.specialTypes), list(got.rules.specialTypes), "ranked: one Special split for everybody, case " .. case)
    end
  end
  local index = {}
  for i, id in ipairs(got.rules.typeIds) do index[id] = i end
  local dark = index.DARK
  if generation == 2 and dark and dark > #ids then
    eq(got.rules.chart[dark][index.NORMAL or dark], 100, "a cart type the host lacks is still the cart's, case " .. case)
  end
  local line = { "merge", case, list(got.rules.typeIds), chartLine(got.rules.chart),
                 list(got.rules.chartOrder), list(got.rules.specialTypes) }
  for _, seat in ipairs(seats) do
    local map, own = got.maps[seat.id], got.own[seat.id]
    local flat = {}
    if map then
      for i = 0, (seat.typeChart and #seat.typeChart.ids or #ids) - 1 do flat[#flat + 1] = map[i] end
    end
    line[#line + 1] = list(flat)
    line[#line + 1] = own and (chartLine(own.chart) .. "!" .. list(own.chartOrder) .. "!" .. list(own.specialTypes)) or "-"
  end
  lines[#lines + 1] = table.concat(line, "|")
end

-- ------- an index past a list names no type
do
  local function chartOf(n)
    local c = {}
    for r = 1, n do c[r] = {}; for d = 1, n do c[r][d] = 100 end end
    return c
  end
  local function read(ids, guest)
    return TypeShare.merge(1, { typeIds = ids, chart = chartOf(#ids) },
      { { id = "b", typeChart = { ids = guest, rows = {}, special = {} } } }, 20)
  end
  local short = read(MIST.ids, CART.ids)
  eq(TypeShare.moves({ { type = 3 } }, short.maps.b, 20)[1].type, 20, "a guest's, on a longer host axis")
  eq(short.host, nil, "nothing added: the host's pool is as it was")
  eq(TypeShare.moves({ { type = 3 } }, read(CART.ids, GLOW.ids).host, 20)[1].type, 20,
     "the host's Metronome pool, once a guest's type is there")
end

-- ------- two copies that sort a mod's type differently
do
  local function seat(id, special)
    return { id = id, typeChart = { ids = { "NORMAL", "GLOW" }, rows = {}, special = special } }
  end
  local function merge(neutral)
    return TypeShare.merge(1, { typeIds = { "NORMAL" }, chart = { { 100 } }, specialTypes = {} },
      { seat("p1", { 1 }), seat("p2", {}) }, 20, neutral)
  end
  local ranked = merge(true)
  eq(list(ranked.rules.specialTypes), "1", "ranked: the first player's split")
  eq(next(ranked.own), nil, "...is everybody's")
  eq(merge(false).own.p2 ~= nil, true, "elsewhere each keeps its own")
end

-- ------- two of a guest's types that did not fit are not one type
do
  local map = { [0] = 0, [1] = 5, [2] = 5 }
  local mon = TypeShare.mons({ { types = { 1, 0 }, moves = { { type = 2 }, { type = 0 } } } }, map, 5)[1]
  eq(list(mon.types), "6,0", "a monster's type past the axis")
  eq(mon.moves[1].type .. "," .. mon.moves[2].type, "5,0", "...is never a move's")
end

-- ------- Red's order past an upload's 256 rows: the referee keeps it whole
do
  local ids, full, rows = { "A1", "A2" }, {}, {}
  for i = 1, 128 do full[#full + 1] = { 0, 1, 200 }; full[#full + 1] = { 1, 0, 50 } end
  local host = rules(1, ids, full)
  host.specialTypes = nil
  for d = 0, 2 do rows[#rows + 1] = 2; rows[#rows + 1] = d; rows[#rows + 1] = 200 end
  local got = TypeShare.merge(1, host, { { id = "p1", typeChart =
    { ids = { "A1", "A2", "B1" }, rows = rows, special = {} } } }, 20)
  eq(#got.rules.chartOrder / 2, 259, "every row is on the merged walk")
  local party = { sheet(1, 0, 0) }
  local sim = need("BattleSim/Turn").create({ id = "x", mode = "1v1", seed = 1,
    chart = got.rules.chart, chartOrder = got.rules.chartOrder, typeIds = got.rules.typeIds,
    sides = { a = { { playerId = "p1", name = "A", mons = party } },
              b = { { playerId = "p2", name = "B", mons = party } } } })
  eq(sim and sim.chartRows and #sim.chartRows, 259, "...and the referee's")
end

-- ------- the sanitiser: whole or not at all, and never the party's refusal
local function read(chart)
  local party = Wire.battleParty({ battle = "s1", mons = { sheet(1, 0, 0) }, typeChart = chart }, 1)
  eq(party ~= nil, true, "the party survives its type chart")
  return party and party.typeChart
end
eq(read(GLOW) ~= nil and list(read(GLOW).rows), list(GLOW.rows), "a readable chart is kept")
eq(read({ ids = { "NORMAL", "NORMAL" } }), nil, "an id twice")
eq(read({ ids = { "NORMAL" }, rows = { 0, 1, 200 } }), nil, "a row past the axis")
eq(read({ ids = { "NORMAL" }, rows = { 0, 0 } }), nil, "half a row")
eq(read({ ids = { "NORMAL" }, rows = { 0, 0, 401 } }), nil, "a percent past the cap")

if DIGEST then print(table.concat(lines, "\n")) else
  print(("%d/%d checks passed  (type_share)"):format(passed, passed + failed))
end
if failed > 0 then os.exit(1) end
