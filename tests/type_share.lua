-- One fight, several type charts on Red and Gold (PROTOCOL 38):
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

local function sheet(generation, monType, moveType, spc)
  local stats = generation == 2 and { atk = 100, def = 100, spe = 50, spa = 60, spd = 140 }
    or { atk = 100, def = 100, spd = 50, spc = spc or 60 }
  return { species = "ALPHA", level = 50, hp = 900, maxHp = 900, stats = stats, types = { monType },
    moves = { { id = "thump", pp = 20, power = 60, accuracy = 255, type = moveType,
                effect = 0, chance = 0 } } }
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
      mons = { sheet(generation, seat.mon, seat.move, seat.spc) } })
  end
  peer.outbox = {}
  hub:receive(a, { type = Wire.BATTLE_CHOICE, battle = id, action = "fight", move = 0 })
  hub:receive(b, { type = Wire.BATTLE_CHOICE, battle = id, action = "fight", move = 0 })
  local dealt = { a = 0, b = 0 }
  for _, msg in ipairs(peer.outbox) do
    if msg.type == Wire.BATTLE_EVENT and msg.t == "damage" then dealt[msg.side] = msg.amount end
  end
  return dealt.a .. "/" .. dealt.b, dealt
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

local lines = {}
for generation = 1, 2 do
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
  local seats = {}
  for s = 1, 3 do
    local axis = axisOf()
    while #axis > width do axis[#axis] = nil end
    seats[s] = { id = "p" .. s, typeChart = { ids = axis, rows = rowsOf(axis), special = { roll(#axis) } } }
  end
  local snapshot = chartLine(ruleset.chart)
  local got = TypeShare.merge(generation, ruleset, seats, width)
  eq(chartLine(ruleset.chart), snapshot, "merge never writes into the ruleset, case " .. case)
  eq(#got.rules.typeIds <= width, true, "the axis stays within its width, case " .. case)
  local line = { "merge", case, list(got.rules.typeIds), chartLine(got.rules.chart),
                 list(got.rules.chartOrder), list(got.rules.specialTypes) }
  for _, seat in ipairs(seats) do
    local map, own = got.maps[seat.id], got.own[seat.id]
    local flat = {}
    if map then for i = 0, #seat.typeChart.ids - 1 do flat[#flat + 1] = map[i] end end
    line[#line + 1] = list(flat)
    line[#line + 1] = own and (chartLine(own.chart) .. "!" .. list(own.chartOrder) .. "!" .. list(own.specialTypes)) or "-"
  end
  lines[#lines + 1] = table.concat(line, "|")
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
