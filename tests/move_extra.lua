-- A move mod's own effects in MMO battles (PROTOCOL 37, src/MoveExtra.lua).
--
--   * MoveExtra.read's bounds, and the three referees playing every field;
--   * ModMoves turning a mod's published descriptions into that shape;
--   * Wire keeping an effect and refusing one past the bounds.
--
-- tests/fixtures/move_extra_vectors.json is what this file produces: the
-- readings, and each fight's `create`, turns, events and end state.
-- server/move_extra.test.js replays it on the Node twins.
--
-- Run: luajit tests/move_extra.lua [--update]
-- Synthetic throughout: every monster, move and number is invented.

local ROOT = (arg[0]:match("^(.*)/tests/[^/]+$")) or "."
local UPDATE = arg[1] == "--update"
local exportsOf = {}
local mod = { id = "rby_mmo", log = { warn = function() end, info = function() end, error = function() end },
  options = { get = function() end },
  find = function(id) return exportsOf[id] and { exports = exportsOf[id] } or nil end }
local cache = {}
local function need(name)
  if cache[name] == nil then
    cache[name] = assert(loadfile(ROOT .. "/src/" .. name .. ".lua"))(need, mod)
  end
  return cache[name]
end

local passed, failed = 0, 0
local function check(ok, label, detail)
  if ok then passed = passed + 1 return end
  failed = failed + 1
  io.stderr:write("FAIL " .. label .. (detail and (": " .. tostring(detail)) or "") .. "\n")
end
local function eq(a, b, label) check(a == b, label, "expected " .. tostring(b) .. ", got " .. tostring(a)) end

-- ------- canonical JSON (sorted keys)
local function encode(v)
  local t = type(v)
  if t == "boolean" or t == "nil" then return t == "nil" and "null" or tostring(v) end
  if t == "number" then return v == math.floor(v) and string.format("%d", v) or string.format("%.17g", v) end
  if t == "string" then
    return '"' .. v:gsub('[%c"\\]', function(c)
      if c == '"' or c == "\\" then return "\\" .. c end
      if c == "\n" then return "\\n" end
      return string.format("\\u%04x", c:byte())
    end) .. '"'
  end
  local parts = {}
  if next(v) == nil then return "[]" end
  if #v > 0 then
    for i = 1, #v do parts[i] = encode(v[i]) end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys)
  for i, k in ipairs(keys) do parts[i] = encode(k) .. ":" .. encode(v[k]) end
  return "{" .. table.concat(parts, ",") .. "}"
end

local MoveExtra, ModMoves, Wire = need("MoveExtra"), need("ModMoves"), need("Wire")

-- ------------------------------------------------------------------
-- the reader
-- ------------------------------------------------------------------
local reads = {}
local function read(raw, okWant, want, label)
  local ok, extra = MoveExtra.read(raw)
  eq(ok, okWant, label .. " (ok)")
  eq(encode(extra), encode(want), label)
  reads[#reads + 1] = { name = label, raw = raw, ok = ok, extra = extra }
end
read({ self = { atk = 1, spe = -2 }, chance = 30 }, true, { self = { atk = 1, spe = -2 }, chance = 30 }, "stages and their odds")
read({ foe = { def = 4 } }, false, nil, "four stages at once is refused")
read({ foe = { def = 1.5 } }, false, nil, "half a stage is refused")
read({ foe = { hp = 2 } }, true, nil, "a stat nobody has says nothing")
read({ foe = "def" }, false, nil, "stages that are not a table are refused")
read({ status = "BRN", statusChance = 10 }, true, { status = "BRN", statusChance = 10 }, "a status")
read({ status = "KO" }, false, nil, "an unknown status is refused")
read({ statusChance = 10, chance = 5 }, true, nil, "odds of nothing say nothing")
read({ statusChance = 101, status = "BRN" }, false, nil, "odds past 100 are refused")
read({ drain = 75 }, true, { drain = 75 }, "the largest drain")
read({ drain = 76 }, false, nil, "a drain past it is refused")
read({ drain = -100 }, true, { drain = -100 }, "the largest recoil")
read({ heal = 100 }, false, nil, "a full heal is refused")
read({ hits = 10, crit = true }, true, { hits = 10, crit = true }, "ten strikes")
read({ hits = 11 }, false, nil, "eleven are refused")
read({ multi = false, crit = false }, true, nil, "false flags say nothing")
read({ multi = 1 }, false, nil, "a flag that is not one is refused")
read({ double = "half", needs = "attack", cost = 50, boosts = true }, true,
  { double = "half", needs = "attack", cost = 50, boosts = true }, "the Gen 3 rules")
read({ double = "always" }, false, nil, "an unknown rule is refused")
read({ newer = 3, flinch = 20 }, true, { flinch = 20 }, "an unknown key is dropped")

-- ------------------------------------------------------------------
-- the fights
-- ------------------------------------------------------------------
local fights = {}
local SPLASH = 85

local function row(gen, id, extra, o)
  o = o or {}
  local r = { id = id, pp = 20, maxPp = 20, power = o.power or 0, type = o.type or 0, effect = 0, chance = 0,
    accuracy = gen == 3 and 100 or 255, extra = extra }
  if gen == 3 then
    r.num = o.num or 900; r.target = o.target or 0; r.priority = o.priority or 0; r.flags = 0
    if r.power == 0 then r.effect = SPLASH end
  end
  return r
end
local STATS = {
  { atk = 60, def = 60, spd = 60, spc = 60 },
  { atk = 60, def = 60, spe = 60, spa = 60, spd = 60 },
  { atk = 60, def = 60, spe = 60, spa = 60, spd = 60 },
}
local function mon(gen, name, moves, over)
  local out = { species = name, level = 50, hp = 300, maxHp = 300, stats = {}, types = { 0 }, moves = moves }
  for k, v in pairs(STATS[gen]) do out.stats[k] = v end
  if gen == 3 then
    out.speciesNum = 1; out.ability = 0; out.heldItem = 0; out.holdEffect = 0; out.gender = "M"; out.generation = 3
  end
  for k, v in pairs(over or {}) do
    if k == "fast" then out.stats[gen == 1 and "spd" or "spe"] = 200 else out[k] = v end
  end
  return out
end

-- Seat "a" (always first to move) uses `move` against "b", who uses `reply`
-- (a move that does nothing, unless the case says).  opts: seed, a, b (mon
-- fields), turns, reply, mode, partner (a second seat on side a).
local function fight(gen, name, move, opts)
  opts = opts or {}
  local idle = row(gen, "IDLE")
  local aMon = { fast = true }
  for k, v in pairs(opts.a or {}) do aMon[k] = v end
  local create = { id = "x", mode = opts.mode or "1v1", seed = opts.seed or 7, generation = gen,
    typeIds = { "NORMAL", "FIRE", "WATER", "POISON" }, typeTable = opts.typeTable, sides = {
    a = { { playerId = "a", name = "Ann", mons = { mon(gen, "ALPHA", { move }, aMon) } } },
    b = { { playerId = "b", name = "Bob", mons = { mon(gen, "BETA", { opts.reply or idle }, opts.b) } } } } }
  if opts.mode then
    create.sides.a[2] = { playerId = "a2", name = "Abe", mons = { mon(gen, "GAMMA", { idle }) } }
    create.sides.b[2] = { playerId = "b2", name = "Ben", mons = { mon(gen, "DELTA", { idle }) } }
  end
  local label = "gen " .. gen .. ": " .. name
  local battle, why = need(gen == 1 and "BattleSim/init" or ("BattleSim" .. gen .. "/init")).Turn.create(create)
  check(battle ~= nil, label .. " starts", why)
  if not battle then return nil end
  local out = { events = {} }
  local function drain()
    for _, e in ipairs(battle:drainEvents()) do
      out.events[#out.events + 1] = e
          end
  end
  drain()
  for _ = 1, opts.turns or 1 do
    for _, id in ipairs(opts.mode and { "a", "a2", "b", "b2" } or { "a", "b" }) do
      battle:submitChoice(id, { action = "fight", move = 0, target = opts.mode and id:sub(1, 1) == "a" and 3 or nil })
    end
    drain()
  end
  local function seat(id)
    for _, f in ipairs(battle.fighters) do if f.playerId == id then return f end end
  end
  local function monOf(id) return seat(id).mons[1] end
  out.a, out.b = monOf("a"), monOf("b")
  -- Gen 3 keeps the stages on the battler, Gen 1 and 2 on the monster.
  local function stagesOf(id)
    local f = seat(id)
    return f.b and f.b.stages or f.mons[1].stages
  end
  out.aStages, out.bStages = stagesOf("a"), stagesOf("b")
  out.battle = battle
  fights[#fights + 1] = { name = label, gen = gen, create = create, turns = opts.turns or 1,
    events = out.events, rng = battle:snapshot().rngState, hp = { out.a.hp, out.b.hp } }
  return out
end

-- The referees' own spellings, as the sheet's code.
local CODES = { sleep = "SLP", poison = "PSN", toxic = "TOX", burn = "BRN", freeze = "FRZ", paralysis = "PAR" }
local function statusOf(m)
  if m.status == nil or m.status == "OK" then return nil end
  return CODES[m.status] or m.status
end

local function hits(f)
  local n = 0
  for _, e in ipairs(f.events) do
    if e.t == "damage" and e.slot == 3 then n = n + 1 end
  end
  return n
end

for gen = 1, 3 do
  local G = "gen " .. gen .. ": "
  local spa = gen == 1 and "spc" or "spa"
  local spe = gen == 1 and "spd" or "spe"
  local plain = fight(gen, "a plain hit", row(gen, "PLAIN", nil, { power = 40 }))
  local dealt = 300 - plain.b.hp
  check(dealt > 0, G .. "the plain hit lands")

  -- power-0 moves
  local f = fight(gen, "raises its user", row(gen, "BULK", { self = { atk = 1, [spa] = 2 } }))
  eq(f.aStages.atk, 1, G .. "one stage of Attack")
  eq(f.aStages[spa], 2, G .. "two of Special")
  eq(f.b.hp, 300, G .. "and no damage")
  f = fight(gen, "lowers its target", row(gen, "TICKLE", { foe = { def = -2 } }))
  eq(f.bStages.def, -2, G .. "two stages off the target")
  -- (a target of another type: Red's added burn does not take on the move's own)
  for _, status in ipairs({ "PAR", "PSN", "BRN", "SLP", "TOX" }) do
    f = fight(gen, "inflicts " .. status, row(gen, "MIST", { status = status }), { b = { types = { 1 } } })
    eq(statusOf(f.b), status, G .. status .. " is inflicted")
  end
  f = fight(gen, "heals its user", row(gen, "REST", { heal = 50 }), { a = { hp = 100 } })
  eq(f.a.hp, 250, G .. "half the maximum HP back")
  f = fight(gen, "heals its target", row(gen, "PULSE", { heal = 50, healFoe = true }), { b = { hp = 100 } })
  eq(f.b.hp, 250, G .. "the target's instead")

  -- moves that hit
  f = fight(gen, "drains", row(gen, "SIP", { drain = 50 }, { power = 40 }), { a = { hp = 100 } })
  eq(300 - f.b.hp, dealt, G .. "a drain's damage is the plain hit's")
  eq(f.a.hp, 100 + math.floor(dealt / 2), G .. "half of it is healed")
  f = fight(gen, "recoils", row(gen, "RAM", { drain = -50 }, { power = 40 }))
  eq(f.a.hp, 300 - math.floor(dealt / 2), G .. "half of it is recoil")
  f = fight(gen, "strikes three times", row(gen, "TRIPLE", { hits = 3 }, { power = 20 }))
  eq(hits(f), 3, G .. "three strikes")
  f = fight(gen, "strikes two to five times", row(gen, "FLURRY", { multi = true }, { power = 20 }))
  check(hits(f) >= 2 and hits(f) <= 5, G .. "two to five strikes", hits(f))
  f = fight(gen, "hits and drops its user", row(gen, "RECKLESS", { self = { def = -1, [spe] = -1 } }, { power = 40 }))
  eq(f.aStages.def, -1, G .. "the drawback is paid")
  eq(f.aStages[spe], -1, G .. "in full")
  f = fight(gen, "hits and drops its target", row(gen, "CRUSH", { foe = { def = -1 } }, { power = 40 }))
  eq(f.bStages.def, -1, G .. "a sure drop on a hit")
  f = fight(gen, "hits and poisons", row(gen, "STING", { status = "PSN" }, { power = 40 }))
  eq(statusOf(f.b), "PSN", G .. "poisoned")
  f = fight(gen, "hits and badly poisons", row(gen, "FANG", { status = "TOX" }, { power = 40 }), { b = { types = { 1 } } })
  eq(statusOf(f.b), "TOX", G .. "badly poisoned")
  -- a flinch: the slower side never gets its hit in
  f = fight(gen, "flinches", row(gen, "FAKE", { flinch = 100 }, { power = 40 }),
    { reply = row(gen, "PLAIN", nil, { power = 40 }) })
  local open = fight(gen, "does not flinch", row(gen, "PLAIN", nil, { power = 40 }),
    { reply = row(gen, "PLAIN", nil, { power = 40 }) })
  check(open.a.hp < 300, G .. "the reply lands without a flinch")
  -- Gen 1 rolls against 255 of 256, so the odd turn gets through there.
  eq(f.a.hp, 300, G .. "and not through one")

  -- odds are rolled, both ways
  local landed = 0
  for seed = 1, 40 do
    f = fight(gen, "30% burn, seed " .. seed, row(gen, "SINGE", { status = "BRN", statusChance = 30 }, { power = 40 }),
      { seed = seed * 7919, b = { types = { 1 } } })
    if statusOf(f.b) == "BRN" then landed = landed + 1 end
  end
  check(landed >= 4 and landed <= 22, G .. "a 30% burn lands about that often", landed)

  -- a power-0 move's status has odds too
  landed = 0
  for seed = 1, 40 do
    f = fight(gen, "30% powder, seed " .. seed, row(gen, "POWDER", { status = "PAR", statusChance = 30 }),
      { seed = seed * 7919, b = { types = { 1 } } })
    if statusOf(f.b) == "PAR" then landed = landed + 1 end
  end
  check(landed >= 4 and landed <= 22, G .. "a 30% powder lands about that often", landed)

  -- what already answers a cart's effect answers these
  f = fight(gen, "a type's immunity", row(gen, "STING", { status = "PSN" }, { power = 40 }),
    { b = { types = { 3 } } })
  eq(statusOf(f.b), nil, G .. "a Poison type is not poisoned")
  f = fight(gen, "one status at a time", row(gen, "MIST", { status = "PAR" }), { b = { status = "BRN" } })
  eq(statusOf(f.b), "BRN", G .. "a second status does not replace the first")

  -- the cart's own effects are untouched by the field
  if gen < 3 then
    local cart = row(gen, "CART", { foe = { def = -3 } }, { power = 40 })
    cart.effect = 4; cart.chance = 1
    f = fight(gen, "a cart effect wins", cart)
    eq(f.bStages.def, 0, G .. "a row with a cart effect ignores `extra`")
  end

  -- co-op: the same row from one of two partners
  f = fight(gen, "co-op", row(gen, "CRUSH", { foe = { def = -1 }, self = { atk = 1 }, drain = 50 }, { power = 40 }),
    { mode = "coop_pvp", a = { hp = 100 } })
  eq(f.bStages.def, -1, G .. "co-op: the target's stage")
  eq(f.aStages.atk, 1, G .. "co-op: the user's stage")
  check(f.a.hp > 100, G .. "co-op: the drain")
  f = fight(gen, "co-op against a trainer", row(gen, "BULK", { self = { atk = 2 } }), { mode = "coop_npc" })
  eq(f.aStages.atk, 2, G .. "co-op against a trainer")

  -- a drain and a recoil are a share of every strike together
  f = fight(gen, "three strikes drain", row(gen, "TRIPLE", { hits = 3, drain = 50 }, { power = 20 }), { a = { hp = 50 } })
  eq(f.a.hp, 50 + math.floor((300 - f.b.hp) / 2), G .. "half of all three strikes")
  -- a substitute takes the hit: recoil is still paid, a drain is not
  local function behindDoll(name, extra)
    local doll = row(gen, "DOLL"); doll.effect = 79
    if gen == 3 then doll.num = 164; doll.target = 16 end
    return fight(gen, name, row(gen, "RAM", extra, { power = 20 }),
      { a = { hp = 100 }, reply = doll, turns = 2 })
  end
  local none = behindDoll("a plain hit on a substitute", nil)
  check(encode(none.events):upper():find("SUBSTITUTE", 1, true) ~= nil, G .. "the doll stood")
  local ram = behindDoll("a recoil on a substitute", { drain = -50 })
  local before = fight(gen, "one recoil", row(gen, "RAM", { drain = -50 }, { power = 20 }), { a = { hp = 100 } }).a.hp
  check(ram.a.hp < before, G .. "a substitute does not save the user its recoil", ram.a.hp .. " vs " .. before)
  local sip = behindDoll("a drain on a substitute", { drain = 50 })
  local once = fight(gen, "one drain", row(gen, "SIP", { drain = 50 }, { power = 20 }), { a = { hp = 100 } }).a.hp
  eq(sip.a.hp, once, G .. "a drain takes nothing from one")

  -- a move that knocks its target out
  f = fight(gen, "a knockout", row(gen, "CRUSH", { foe = { def = -1 }, status = "PSN", flinch = 50, drain = 50 },
    { power = 200 }), { a = { hp = 100 }, b = { hp = 5 } })
  eq(f.b.hp, 0, G .. "the target is down")
  check(f.battle:outcome() ~= nil, G .. "and the fight is over")
  for _, e in ipairs(f.events) do
    check(encode(e):find('"extra"', 1, true) == nil, G .. "no event carries the field")
  end
end

local function says(f, text)
  local n = 0
  for _, e in ipairs(f.events) do
    if e.t == "msg" and tostring(e.text):find(text, 1, true) then n = n + 1 end
  end
  return n
end

-- A stat at 999 still takes one of two stages, and the players' copies hear it.
for gen = 1, 2 do
  local f = fight(gen, "a stat at its cap", row(gen, "BULK", { self = { atk = 2 } }),
    { a = { stats = { atk = 999, def = 60, spd = 200, spc = 60, spe = 200, spa = 60 } } })
  local told
  for _, e in ipairs(f.events) do if e.t == "stat" then told = e.stage end end
  eq(told or 0, f.aStages.atk, "gen " .. gen .. ": the stage kept is the stage told")
  eq(f.aStages.atk, 1, "gen " .. gen .. ": one of the two")
end

-- A berry that cures the status again: the move still worked.
do
  local f = fight(2, "a berry cures it", row(2, "MIST", { status = "PAR", heal = 50 }),
    { b = { heldItem = "HEAL_ALL", holdEffect = "HELD_HEAL_STATUS" } })
  eq(statusOf(f.b), nil, "gen 2: cured at once")
  eq(says(f, "But it failed"), 0, "gen 2: and the move did not fail")
end

-- Gen 3's own rules
do
  local function power(name, extra, opts)
    return 300 - fight(3, name, row(3, "RULE", extra, { power = 40 }), opts).b.hp
  end
  local base = power("rule base", nil)
  local burned = power("double on a status", { double = "status" }, { b = { status = "PAR" } })
  check(burned > base * 1.8, "gen 3: doubled against a status", burned .. " vs " .. base)
  eq(power("double without one", { double = "status" }), base, "gen 3: and not without one")
  local half = 100 - fight(3, "double at half HP", row(3, "RULE", { double = "half" }, { power = 40 }), { b = { hp = 100 } }).b.hp
  check(half > base * 1.8, "gen 3: doubled at half HP", half)
  check(power("always critical", { crit = true }) > base * 1.7, "gen 3: always critical")
  local cost = fight(3, "costs HP", row(3, "RULE", { cost = 50 }, { power = 40 }))
  eq(cost.a.hp, 150, "gen 3: half the user's HP")
  -- co-op: a cost that knocks the user out waits for the last target
  local blast = fight(3, "a spread move's cost", row(3, "BLAST", { cost = 50 }, { power = 40, target = 32 }),
    { mode = "coop_pvp", a = { hp = 100 } })
  eq(blast.a.hp, 0, "gen 3: the cost knocks the user out")
  for _, id in ipairs({ "a2", "b", "b2" }) do
    check(blast.battle.byId[id].mons[1].hp < 300, "gen 3: after the blast reached " .. id)
  end
  -- the cost is paid whatever the target's type or ability makes of the hit
  local immune = fight(3, "a cost against an immune type", row(3, "RULE", { cost = 50 }, { power = 40, type = 13 }),
    { b = { types = { 4 } }, typeTable = { 13, 4, 0 } })
  eq(immune.b.hp .. "/" .. immune.a.hp, "300/150", "gen 3: an immune type does not save the user its cost")
  local soaked = fight(3, "a cost against an absorbing ability", row(3, "RULE", { cost = 50 }, { power = 40, type = 11 }),
    { b = { ability = 11 } })
  eq(soaked.b.hp .. "/" .. soaked.a.hp, "300/150", "gen 3: nor does an ability that absorbs it")
  -- the blow that wakes its target is no added effect
  local woken = fight(3, "wakes a dusted target", row(3, "RULE", { double = "sleep" }, { power = 40 }),
    { b = { status = "SLP", sleepTurns = 4, ability = 19 } })
  eq(statusOf(woken.b), nil, "gen 3: SHIELD DUST does not keep it asleep")
  -- a drain is a share of the strikes no substitute took
  local doll = row(3, "DOLL"); doll.effect = 79; doll.num = 164; doll.target = 16
  local through = fight(3, "a drain through a breaking substitute", row(3, "TRIPLE", { hits = 5, drain = 50 }, { power = 60 }),
    { a = { hp = 50 }, b = { stats = { atk = 60, def = 60, spe = 250, spa = 60, spd = 60 } }, reply = doll })
  local lost = 300 - 75 - through.b.hp
  check(lost > 0, "gen 3: the substitute broke", lost)
  eq(through.a.hp, 50 + math.floor(lost / 2), "gen 3: only what reached the target is drained")
  -- a row whose own effect drains does it once
  local twice = row(3, "SIP", { drain = 50 }, { power = 40 }); twice.effect = 3
  local sipped = fight(3, "a drain on a draining effect", twice, { a = { hp = 50 } })
  eq(sipped.a.hp, 50 + math.floor((300 - sipped.b.hp) / 2), "gen 3: drained once")
  -- a power-0 move that changed nothing says why, and only that
  local full = fight(3, "a heal at full HP", row(3, "RULE", { heal = 50 }))
  eq(says(full, "HP is full"), 1, "gen 3: full HP says so")
  eq(says(full, "But it failed"), 0, "gen 3: once")
  -- paralysis asks the chart about the move, as the cart's does
  local grounded = fight(3, "paralysis on an immune type", row(3, "WAVE", { status = "PAR" }, { type = 13 }),
    { b = { types = { 4 } }, typeTable = { 13, 4, 0 } })
  eq(statusOf(grounded.b), nil, "gen 3: an immune type is not paralyzed")
  local idle = fight(3, "needs an attack", row(3, "RULE", { needs = "attack" }, { power = 40 }))
  eq(idle.b.hp, 300, "gen 3: fails against a target that does not attack")
  local open = fight(3, "gets its attack", row(3, "RULE", { needs = "attack" }, { power = 40 }),
    { reply = row(3, "PLAIN", nil, { power = 40 }) })
  check(open.b.hp < 300, "gen 3: lands on one that does")
  local first = fight(3, "first turn only", row(3, "RULE", { needs = "first" }, { power = 40 }), { turns = 2 })
  eq(300 - first.b.hp, base, "gen 3: lands on the first turn and fails on the second")
end

-- ------------------------------------------------------------------
-- the wire
-- ------------------------------------------------------------------
local wire = {}
for gen = 1, 3 do
  local function sheet(extra)
    local m = mon(gen, "ALPHA", { row(gen, "BULK", extra) })
    m.generation = gen
    if gen == 3 then
      m.speciesId = "1"; m.nature = 0; m.friendship = 70; m.weight = 100
      m.abilityName = "KNACK"; m.holdEffectParam = 0
      m.beatUp = { atk = 20, def = 20 }; m.hiddenPower = { type = 1, power = 50 }
    end
    return m
  end
  local function clean(extra)
    local raw = sheet(extra)
    local out = Wire.battleMon(raw, gen)
    wire[#wire + 1] = { gen = gen, mon = raw, ok = out ~= nil, extra = out and out.moves[1].extra or nil }
    return out
  end
  local kept = clean({ self = { atk = 1 }, newer = 4 })
  check(kept ~= nil, "gen " .. gen .. ": Wire keeps the sheet")
  eq(encode(kept and kept.moves[1].extra), encode({ self = { atk = 1 } }), "gen " .. gen .. ": Wire keeps the effect")
  eq(clean({ self = { atk = 6 } }), nil, "gen " .. gen .. ": Wire refuses one past the bounds")
  check(clean(nil) ~= nil, "gen " .. gen .. ": and needs none")
end

-- ------------------------------------------------------------------
-- a mod's description -> the row
-- ------------------------------------------------------------------
local function maps(got, want, label) eq(encode(got), encode(want), label) end
maps(ModMoves.fromExtra({ self = { attack = 1, spAtk = 1 }, chance = 30 }), { self = { atk = 1, spa = 1 }, chance = 30 }, "stat names")
maps(ModMoves.fromExtra({ foe = { attack = -12 } }), { foe = { atk = -3 } }, "a drop past the bounds is brought inside them")
maps(ModMoves.fromExtra({ ailment = "BURN", ailmentChance = 10, flinch = 10 }), { status = "BRN", statusChance = 10, flinch = 10 }, "a status and a flinch")
maps(ModMoves.fromExtra({ heal = 50, healTarget = "foe" }), { heal = 50, healFoe = true }, "a heal for the target")
maps(ModMoves.fromExtra(nil, nil, true), { multi = true }, "two to five")
maps(ModMoves.fromExtra(nil, nil, 3), { hits = 3 }, "three")
maps(ModMoves.fromExtra(nil, "HEX", 1), { double = "status" }, "a rule")
maps(ModMoves.fromExtra(nil, "SOMETHING_ELSE"), nil, "a rule this build cannot play")
maps(ModMoves.fromExtra({ ailment = "TRAP" }), nil, "a status it has none for")

local function facts(rec, gen) return (ModMoves.fromFacts(rec, gen)) end
local calm = { category = "net-good-stats", target = "user",
  statChanges = { { stat = "special-attack", change = 1 }, { stat = "special-defense", change = 1 }, { stat = "speed", change = 1 } } }
maps(facts(calm, 2), { self = { spa = 1, spd = 1, spe = 1 } }, "Gold keeps the two Specials")
maps(facts(calm, 1), { self = { spc = 1, spd = 1 } }, "Red folds them into one, once")
maps(facts({ category = "damage-lower", target = "selected-pokemon", statChance = 0,
  statChanges = { { stat = "defense", change = -1 } } }, 2), { foe = { def = -1 } }, "a sure drop on a hit")
maps(facts({ category = "damage-ailment", ailment = "burn", ailmentChance = 30, flinchChance = 10, drain = -33 }, 2),
  { status = "BRN", statusChance = 30, flinch = 10, drain = -33 }, "a damage move's extras")
maps(facts({ category = "damage", minHits = 2, maxHits = 5 }, 1), { multi = true }, "2-5 hits")
maps(facts({ category = "damage", minHits = 2, maxHits = 2 }, 1), { hits = 2 }, "always two")
maps(facts({ category = "heal", target = "selected-pokemon", healing = 50 }, 2), { heal = 50, healFoe = true }, "a heal by target")
maps(facts({ category = "damage+ailment", ailment = "burn", ailmentChance = 10 }, 2),
  { status = "BRN", statusChance = 10 }, "PokeAPI's own spelling of a category")
for _, target in ipairs({ "ally", "all-pokemon", "entire-field" }) do
  maps(facts({ category = "net-good-stats", target = target,
    statChanges = { { stat = "defense", change = 1 } } }, 2), nil, "a boost for " .. target .. " never reaches the foe")
end
maps(facts({ category = "whole-field-effect" }, 2), nil, "a field move says nothing")
maps(facts("junk", 2), nil, "junk says nothing")
eq(select(2, ModMoves.fromFacts({ category = "damage", critRate = 1 }, 2)), true, "a high critical rate")

eq(ModMoves.forNumber(900), nil, "no move mod: nothing")
exportsOf.national_dex_gen3 = {
  moveExtra = function(num) if num == 900 then return { drain = 50 } end end,
  moveRule = function() error("broken") end,
  moveById = function(id) if id == "BULK" then return calm end end,
}
maps(ModMoves.forNumber(900), { drain = 50 }, "asked by number; a call that throws costs only itself")
maps((ModMoves.forId("BULK", 1)), { self = { spc = 1, spd = 1 } }, "asked by id")
eq((ModMoves.forId("OTHER", 1)), nil, "a move the mod does not know")

-- Sheet3 asks for a move past the carts' last, and only for one.
do
  local Gen3, Sheet3, Config = need("Gen3"), need("Sheet3"), need("Config")
  local own = Gen3.moveInfo
  Gen3.moveInfo = function(id)
    return { id = id, name = "SIP", effect = 250, power = 60, type = 0, accuracy = 100, pp = 10 }
  end
  local asked = {}
  exportsOf.national_dex_gen3.moveExtra = function(num) asked[#asked + 1] = num; return { drain = 50 } end
  local modded = Sheet3.moveRow(900, 5, 10)
  maps(modded and modded.extra, { drain = 50 }, "Sheet3 puts the effect on a mod move's row")
  eq(modded and modded.effect, 0, "beside the plain hit an older hub would play")
  local cart = Sheet3.moveRow(Config.GEN3_MOVE_LAST, 5, 10)
  eq(cart and cart.extra, nil, "a cart move carries none")
  eq(#asked, 1, "and the mod is not asked about it")
  Gen3.moveInfo = own
end

-- ------------------------------------------------------------------
local path = ROOT .. "/tests/fixtures/move_extra_vectors.json"
local function lines(list)
  local out = {}
  for i, v in ipairs(list) do out[i] = encode(v) end
  return "[\n" .. table.concat(out, ",\n") .. "\n]"
end
local body = '{"reads":' .. lines(reads) .. ',\n"wire":' .. lines(wire) .. ',\n"fights":' .. lines(fights) .. "}\n"
if UPDATE then
  local handle = assert(io.open(path, "wb"))
  handle:write(body); handle:close()
else
  local handle = io.open(path, "rb")
  local have = handle and handle:read("*a")
  if handle then handle:close() end
  check(have == body, "the committed fixture is what this build produces",
    "regenerate with `luajit tests/move_extra.lua --update` after a deliberate change")
end
print(string.format("%d/%d checks passed  (move_extra)", passed, passed + failed))
os.exit(failed == 0 and 0 or 1)
