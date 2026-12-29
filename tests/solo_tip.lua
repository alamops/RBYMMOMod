-- The one-time SOLO BATTLES tip (src/SoloTip.lua): which fights earn it, when
-- the box goes up, and that it goes up once a playthrough.
--
--   luajit mods/rby_mmo/tests/solo_tip.lua     (from the engine checkout root)

local passed, failed = 0, 0
local function eq(got, want, what)
  if got == want then passed = passed + 1 return end
  failed = failed + 1
  print(("FAIL %s: got %s, want %s"):format(what, tostring(got), tostring(want)))
end

local function world()
  local w = { free = true, on = false, said = {}, save = {}, store = {}, storage = true }
  local mod = { save = {
    get = function(_, k) return w.save[k] end,
    set = function(_, k, v) w.save[k] = v end,
  } }
  local parts = {
    Config = { SOLO_TIP_KEY = "solotip" },
    Gen = { freeRoam = function() return w.free end },
    Store = {
      read = function(_, k) return w.store[k], false end,
      write = function(_, k, v) if w.storage then w.store[k] = v end return w.storage end,
    },
  }
  local chunk = assert(loadfile("mods/rby_mmo/src/SoloTip.lua"))
  w.Tip = chunk(function(name) return parts[name] end, mod)
  function w.launch()
    w.tip = w.Tip.new({ say = function(_, text)
      if w.shut then return nil end
      w.said[#w.said + 1] = text
      return {}
    end },
      function() return w.on end)
  end
  function w.run(seconds)
    for _ = 1, math.floor(seconds * 60 + 0.5) do w.tip:update(1 / 60, {}) end
  end
  w.launch()
  return w
end

local WILD = { battle = { kind = "wild" }, result = "win" }

do
  local w = world()
  w.run(3)
  eq(#w.said, 0, "nothing without a fight")
  w.free = false
  eq(w.tip:battleEnded(WILD), true, "a fight on the game's own screen earns it")
  w.run(5)
  eq(#w.said, 0, "never over a screen that is still up")
  w.free = true
  w.run(0.5)
  w.free = false
  w.run(0.1)
  w.free = true
  w.run(0.6)
  eq(#w.said, 0, "not in the gap between two boxes")
  w.run(1)
  eq(#w.said, 1, "once the field is the player's")
  w.tip:battleEnded(WILD)
  w.run(3)
  eq(#w.said, 1, "and never again this launch")
  w.launch()
  w.tip:battleEnded(WILD)
  w.run(3)
  eq(#w.said, 1, "nor on the next one")
  w.save = {}
  w.launch()
  w.tip:battleEnded(WILD)
  w.run(3)
  eq(#w.said, 1, "nor after a CONTINUE rewinds the save's copy")
  for page in (w.Tip.TEXT .. "\f"):gmatch("(.-)\f") do
    local lines = 0
    for line in (page .. "\n"):gmatch("(.-)\n") do
      lines = lines + 1
      eq(#line <= 18, true, "eighteen columns: " .. line)
    end
    eq(lines <= 2, true, "two lines a page")
  end
end

do
  local w = world()
  w.storage = false
  w.tip:battleEnded(WILD)
  w.run(2)
  w.launch()
  w.tip:battleEnded(WILD)
  w.run(2)
  eq(#w.said, 1, "with no storage, the save's copy is enough")
end

for what, battle in pairs({
  ["a solo fight of the mod's"] = { rbyMmoSolo = true },
  ["a co-op fight of the mod's"] = { rbyMmoCoop = true },
  ["a Gen 1 link battle"] = { kind = "link" },
  ["a Gen 3 link battle"] = { link = true },
}) do
  local w = world()
  eq(w.tip:battleEnded({ battle = battle }), false, what .. " earns nothing")
end

do
  local w = world()
  w.on = true
  eq(w.tip:battleEnded(WILD), false, "nothing with SOLO BATTLES on")
  w.on = false
  w.tip:battleEnded(WILD)
  w.on = true
  w.run(3)
  eq(#w.said, 0, "nor when it is turned on before the box goes up")
  w.on = false
  w.tip:battleEnded(WILD)
  w.tip:reset()
  w.run(3)
  eq(#w.said, 0, "nor in another save than the one that earned it")
end

do
  local w = world()
  w.shut = true
  w.tip:battleEnded(WILD)
  w.run(2)
  w.shut = false
  w.tip:battleEnded(WILD)
  w.run(2)
  eq(#w.said, 1, "a box that would not open is still owed")
  w.save, w.store = {}, {}
  w.tip:reset()
  w.tip:battleEnded(WILD)
  w.run(2)
  eq(#w.said, 2, "and another playthrough in the same launch gets its own")
end

print(("solo_tip: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
