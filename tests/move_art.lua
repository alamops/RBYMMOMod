-- The signature move effects (src/MoveMotif.lua picks, src/MoveArt.lua draws).
--
--   * every motif the resolver can name is one the drawer has, and every one
--     draws from start to end, both ways, at every weight, without a throw;
--   * the graphics state comes back as it was found, a throw included;
--   * a move is read from its name, effect, type and a move mod's description,
--     the same on every copy;
--   * an unknown move still gets an effect.
--
-- Run: luajit tests/move_art.lua
-- Synthetic throughout: every move is invented out of ordinary words.

local ROOT = (arg[0]:match("^(.*)/tests/[^/]+$")) or "."
local cache = {}
local function need(name)
  if cache[name] == nil then
    cache[name] = assert(loadfile(ROOT .. "/src/" .. name .. ".lua"))(need, {})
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

local Motif, Art, Vfx = need("MoveMotif"), need("MoveArt"), need("Vfx")

-- A graphics surface that refuses what LOVE would: a number that is not one.
local calls, state, breakAt = 0, {}, nil
local function finite(name, ...)
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    if type(v) == "number" and (v ~= v or v == math.huge or v == -math.huge) then
      error(name .. ": argument " .. i .. " is not finite", 0)
    end
    if type(v) == "table" then finite(name, unpack(v)) end
  end
end
local gfx = setmetatable({
  setColor = function(...) finite("setColor", ...) state.color = { ... } end,
  setBlendMode = function(mode, alpha) state.blend, state.alpha = mode, alpha or "alphamultiply" end,
  setLineWidth = function(w) finite("setLineWidth", w) check(w > 0, "line width") state.width = w end,
  getLineWidth = function() return state.width end,
  setLineJoin = function(j) state.join = j end,
  getLineJoin = function() return state.join end,
  getBlendMode = function() return state.blend, state.alpha end,
  getColor = function() return unpack(state.color) end,
  push = function() state.depth = state.depth + 1 end,
  pop = function() state.depth = state.depth - 1 end,
}, { __index = function(t, key)
  local fn = function(...)
    finite(key, ...)
    calls = calls + 1
    if breakAt and calls >= breakAt then error("broken on purpose", 0) end
  end
  rawset(t, key, fn)
  return fn
end })

local function spec(motif, palette, t, weight, left, strikes, variant)
  local a, b = { 230, 126 }, { 420, 118 }
  if left then a, b = b, a end
  return { motif = motif, palette = palette, t = t, hit = 0.45, weight = weight, strikes = strikes,
    variant = variant, seed = 9, ox = a[1], oy = a[2], x = b[1], y = b[2], scale = 1,
    left = 0, top = 0, width = 640, bottom = 360, facing = left and -1 or 1, delivery = "projectile" }
end
local function reset() calls = 0; state = { depth = 0, width = 3, blend = "screen", alpha = "premultiplied", join = "bevel", color = { 0.2, 0.4, 0.6, 0.8 } } end
local function settled(label)
  eq(state.depth, 0, label .. " leaves the stack level")
  eq(state.blend .. state.alpha, "screenpremultiplied", label .. " leaves the blend mode")
  eq(state.join, "bevel", label .. " leaves the line join")
  eq(state.width, 3, label .. " leaves the line width")
  check(state.color[1] == 0.2 and state.color[4] == 0.8, label .. " leaves the color")
end

-- ------- every motif, end to end
for kind in pairs(Motif.KINDS) do check(Art.has(kind), "drawn: " .. kind) end
check(not Art.has("nothing") and not Art.has(nil), "an unknown motif is not claimed")

local TYPES = { "NORMAL", "FIRE", "WATER", "GRASS", "ELECTRIC", "ICE", "FIGHTING", "POISON", "GROUND",
  "FLYING", "PSYCHIC", "BUG", "ROCK", "GHOST", "DRAGON", "DARK", "STEEL", "FAIRY" }
local kinds, n = {}, 0
for kind in pairs(Motif.KINDS) do kinds[#kinds + 1] = kind end
table.sort(kinds)
for _, kind in ipairs(kinds) do
  local drawn = 0
  for step = 0, 20 do
    n = n + 1
    reset()
    local s = spec(kind, TYPES[n % #TYPES + 1], step / 20, n % 6, n % 2 == 0, n % 4 + 1, n * 37 % 256)
    if n % 5 == 0 then s.ox, s.oy = s.x, s.y end   -- aimed at itself
    local okB, errB = Art.backdrop(gfx, s)
    local okD, errD = Art.draw(gfx, s)
    check(okB, kind .. " backdrop at " .. step, errB)
    check(okD, kind .. " at " .. step, errD)
    settled(kind)
    drawn = drawn + calls
  end
  check(drawn > 200, kind .. " draws something", drawn)
end
for _, palette in ipairs(TYPES) do
  reset()
  local ok, err = Art.draw(gfx, spec("orb", palette, 0.5, 5, false, 1, 3))
  check(ok, "made of " .. palette, err)
end

-- A driver that throws half way costs that effect, not the state after it.
reset(); breakAt = 5
check(Art.draw(gfx, spec("nova", "FIRE", 0.5, 5)) ~= true, "a throw is reported")
breakAt = nil
settled("a throw")
reset()
check(not Art.draw(gfx, { motif = "nova" }), "a spec with no seats is refused, not thrown")
settled("a refused spec")

-- ------- what a move is read as
local function motif(id, power, more)
  local f = { power = power, type = "NORMAL", delivery = "projectile" }
  for k, v in pairs(more or {}) do f[k] = v end
  return Motif.resolve(id, f)
end
for id, want in pairs({
  PLAID_PUNCH = "punch", PLAID_CLAW = "claw", PLAID_BEAM = "beam", ["plaid-storm"] = "storm",
  PLAIDCANNON = "beam", PLAID_ATTACK = "rush", FEATHER_ATTACK = "wing", MOONPLAID = "light",
}) do eq(motif(id, 60).motif, want, id) end
eq(motif("PLAIDPOWDER", 0).motif, "powder", "a powder")
eq(motif("PLAID", 0, { style = "debuff" }).motif, "weaken", "a stat drop")
eq(motif("PLAID_WALL", 0, { delivery = "self" }).motif, "shield", "a wall")
eq(motif("PLAID", 0, { delivery = "field" }).motif, "terrain", "a field")
eq(motif("PLAID", 60, { effect = "DRAIN_HP_EFFECT" }).motif, "drain", "by its effect")
eq(motif("PLAID", 120, { type = "WATER" }).motif, "tide", "a strong water move is a wave")
eq(motif("PLAID", 100, { type = "GROUND", physical = true }).motif, "quake", "a strong ground move is a quake")
eq(motif("PLAID", 0, { style = "bubble" }).motif, "powder", "a poisoning")
eq(motif("PLAID", 60, { effect = 3 }).motif, "drain", "by its Gen 3 effect")
eq(motif("PLAID", 60, { extra = { drain = 50 } }).motif, "drain", "by a move mod's word")
eq(motif("PLAID", 60, { effect = "TWO_TO_FIVE_ATTACKS_EFFECT" }).strikes, 3, "several blows")
eq(motif("PLAID", 60, { extra = { hits = 2 } }).strikes, 2, "a move mod's two blows")
for _, name in ipairs(TYPES) do
  local a, b = motif("PLAID", 60, { type = name }), motif("PLAID", 60, { type = name })
  eq(Motif.KINDS[a.motif], "hit", name .. " alone gives a blow")
  eq(a.motif .. a.variant, b.motif .. b.variant, name .. " the same every time")
end
local last = 0
for _, power in ipairs({ 20, 50, 80, 100, 150 }) do
  local m = motif("PLAID_PUNCH", power)
  check(m.weight > last and m.hold < m.span, "power " .. power .. " weighs more")
  last = m.weight
end
check(motif("PLAID_ONE", 60).variant ~= motif("PLAID_TWO", 60).variant, "two moves differ")
for _, junk in ipairs({ "", "___", "\255\1", 7, false }) do
  check(Art.has(motif(junk, 60).motif) and Art.has(motif(junk, 0).motif), "junk id: " .. tostring(junk))
end
check(Art.has(Motif.resolve(nil, nil).motif), "nothing at all")

-- ------- through the catalogue the battles use
local plain = Vfx.forMove("PLAID_FIST", { type = "FIRE", power = 75 })
eq(plain.motif, "punch", "forMove carries the motif")
eq(plain.palette, "FIRE", "in its type's colors")
check(plain.hit > 0 and plain.hit < 1, "and where the blow lands")
local unknown = Vfx.forMove("FROST_PLAID", nil)
eq(unknown.palette, "ICE", "a move this copy lacks takes its name's element")
eq(Motif.KINDS[unknown.motif], "hit", "and plays as a blow")
eq(Vfx.typeKey("mymod.FAIRY"), "FAIRY", "a mod's own type prefix")
for cut, whole in pairs({ FIGHT = "FIGHTING", ELECTR = "ELECTRIC", PSYCHC = "PSYCHIC" }) do
  eq(Vfx.typeKey(cut), whole, "the cart's short type name")
end
local lift = Vfx.forMove("PLAID", { type = "NORMAL", power = 0 }, nil, { heal = 50 })
eq(lift.motif, "heal", "a move mod's heal")
local given = Vfx.forMove("PLAID", { type = "NORMAL", power = 0 }, nil, { heal = 50, healFoe = true })
eq(given.motif, "heal", "a move mod's heal for somebody else")
check(given.delivery ~= "self", "on whoever it heals")
eq(Vfx.forMove3("PLAID", { power = 0, target = 16, effect = 0, category = "status", extra = { heal = 50 } }, "NORMAL").motif,
  "heal", "a Gen 3 move mod's heal on its user")
eq(Vfx.forMove3("PLAID", { power = 0, target = 16, effect = 0, category = "status" }, "NORMAL").motif,
  "aura", "any other on its user")
check(Vfx.shakeFor({ weight = 5 }).amp > Vfx.shakeFor({ weight = 1 }).amp, "a heavy blow shakes more")
eq(Vfx.shakeFor({ weight = 0 }), nil, "a status move does not")

print(("move_art: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
