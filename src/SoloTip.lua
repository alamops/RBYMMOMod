-- The one-time tip that says where the 3D battles are.
--
-- The arena -- the 3D places, the move effects -- is drawn for the fights this
-- mod runs: online, co-op, and a lone player's own once SOLO BATTLES is on.
-- That row is off by default (Config.SOLO_BATTLES_DEFAULT says why), so a
-- player who installed the mod for the battles they were shown can fight the
-- game's own screen for hours and conclude the mod is broken.  So the first
-- time a fight ends on the game's own screen with the row off, the player is
-- told once, in a text box, when they are back in the field.
--
-- A box and not a toast: a toast is five seconds in a corner, and this is the
-- one line worth waiting for A.  Once a playthrough, kept in the two places
-- the rest of the mod keeps such things (src/Store.lua, mirrored in mod.save).

local need, mod = ...
local Config = need("Config")
local Gen = need("Gen")
local Store = need("Store")

local M = {}
M.__index = M

-- How long the field has to have been the player's, in one piece, before the
-- box goes up: a trainer's last words and the script behind them come back to
-- the field between boxes for a moment.
M.SETTLE = 1.0

-- Eighteen columns, two lines a page: the narrowest text box of the three.
M.TEXT = "Want the 3D battle\nscenes and moves?\f"
  .. "Open MODS (or F10)\nthen RBY MMO, turn\f"
  .. "on SOLO BATTLES."

-- ui: src/Ui.lua (`say`).  isOn(): is the SOLO BATTLES row on?
function M.new(ui, isOn)
  return setmetatable({ ui = ui, isOn = isOn, pending = false, free = 0 }, M)
end

-- `battle.ended`.  Only a fight the game's own screen ran counts: one of this
-- mod's says so on its state, and a link battle is never SOLO BATTLES' to take.
function M:battleEnded(payload)
  local battle = type(payload) == "table" and payload.battle or nil
  if type(battle) ~= "table" then return false end
  if battle.rbyMmoSolo or battle.rbyMmoCoop then return false end
  if battle.link or battle.kind == "link" then return false end
  if self.isOn() then return false end
  self.pending, self.free = true, 0
  return true
end

-- Another save took over: what was owed was owed to the last one.
function M:reset()
  self.pending, self.free = false, 0
end

function M:_seen()
  if mod.save:get(Config.SOLO_TIP_KEY) == true then return true end
  return type((Store.read(mod, Config.SOLO_TIP_KEY))) == "table"
end

function M:_remember()
  mod.save:set(Config.SOLO_TIP_KEY, true)
  Store.write(mod, Config.SOLO_TIP_KEY, { shown = true })
end

-- Once a tick, connected or not.  One field read unless a tip is owed.
function M:update(dt, game)
  if not self.pending then return false end
  if self.isOn() then self:reset(); return false end
  local stack = type(game) == "table" and game.stack or nil
  local top = type(stack) == "table" and type(stack.top) == "function" and stack:top() or nil
  if not Gen.freeRoam(game, top) then self.free = 0; return false end
  self.free = self.free + (tonumber(dt) or 0)
  if self.free < M.SETTLE then return false end
  self.pending = false
  if self:_seen() then return false end
  -- A box that would not open is not a tip given: the next fight owes it again.
  if not self.ui:say(M.TEXT) then return false end
  self:_remember()
  return true
end

return M
