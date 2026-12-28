-- Wiring: options, the hooks and events the mod subscribes to, and the
-- dispatch table that turns hub messages into state changes.
--
-- One rule runs through all of it: the mod never takes over a frame it does
-- not own.  Every hook calls next() and returns what the chain gave it, and
-- every per-tick cost is skipped outright when the player is not connected,
-- so an installed-but-offline copy of this mod is as close to absent as it
-- can be.

local need, mod = ...
local Config = need("Config")
local Wire = need("Wire")
local Store = need("Store")
local Sha256 = need("Sha256")
local Transport = need("Transport")
local Roster = need("Roster")
local Servers = need("Servers")
local Avatars = need("Avatars")
local Chat = need("Chat")
local Toast = need("Toast")
local Party = need("Party")
local Friends = need("Friends")
local Coop = need("Coop")
-- For one flag it owns. Required rather than reached through `coop.state`,
-- which is an *instance* and is nil between battles -- which is exactly when
-- a save is loaded.
local CoopBattle = need("CoopBattle")
-- Gen 3's encounter divert: the stand-in for the cart's battle a divert
-- cancels, and the BattleBridge.start wrap trainers are taken at (see the Gen
-- 3 section of src/CoopField.lua, and the wiring in M.install below).
local CoopField = need("CoopField")
-- What a Gen 3 fight borrows from the save, and the `save.write` link that
-- keeps a borrow out of the file (installed in M.install, Gen 3 only).
local Borrow3 = need("Borrow3")
-- The mod's own battle system for a player with nobody to play with. The one
-- module in here that *substitutes* for a piece of the game instead of adding
-- to it, and so the one gated on an option row rather than on a connection --
-- src/SoloBattle.lua's header carries the whole argument.
local SoloBattle = need("SoloBattle")
-- Classic 160×144 battle chrome. Owns the option key/label the row below
-- defines and the two battle screens read.
local ClassicBattle = need("ClassicBattle")
local Terrain = need("Terrain")
local Ui = need("Ui")
local Overlay = need("Overlay")
local Sessions = need("Sessions")
local World = need("World")
local Gen = need("Gen")
-- The Gen 3 engine adapter.  Every FireRed / LeafGreen / Emerald detail this
-- file needs -- the live session, the start layer, the player's step -- is
-- asked of it rather than required here, because a src.core.game3.* require
-- on a Gen 1 or Gen 2 boot throws (src/Gen3.lua's header has the whole of
-- why).  Off Gen 3 every function it has answers nil / false.
local Gen3 = need("Gen3")
local HostServer = need("HostServer")
local Chars = need("Chars")
local Cast = need("Cast")
-- Only for its entropy pool: this file mints join codes and Hub mints
-- challenge nonces, and both have to come off one pool (see Hub.lua's
-- "the entropy pool" header for why it lives there and what it is worth).
-- Hub is already in this file's dependency graph through HostServer, so
-- naming it costs nothing.
local Hub = need("Hub")

local M = {}

local ctx = {
  game = nil,
  roster = Roster.new(),
  chat = Chat.new(),
  avatars = Avatars.new(),
}

local transport = Transport.new()
local server = HostServer.new()
-- Handed its own one-field table rather than the ctx above: the store wants
-- the mod facade and nothing else, which is what lets the suite construct one
-- against a stub without standing up a client first.
local servers = Servers.new({ mod = mod })
local ui = Ui.new(ctx)
local overlay = Overlay.new(ctx)
-- The corner of the screen, and the one place in this mod that may speak
-- without being asked to.  Everything that used to have nowhere to go --
-- somebody arriving, a whisper from another map, what your partner just
-- fought -- ends up here, because none of it is worth a modal and none of it
-- survives being put behind a menu nobody opened.
local toast = Toast.new(ctx)
local sessions = Sessions.new(transport, ui)
local party = Party.new(transport, ui, ctx.chat)
-- The people this copy keeps between sessions, for the hub it is on. Handed
-- the mod facade because it owns a file (and the mod.save mirror behind it),
-- which is the one thing Party does not need.
local friends = Friends.new(transport, ui, { mod = mod })
-- When a friend ask has to wait. A yes/no box over a live battle, a trade or
-- another prompt is the failure Sessions already refuses invites to avoid --
-- and unlike an invite, a friend ask can afford to wait: the hub is holding
-- it, so nothing is lost by asking a minute later. Wired here rather than
-- inside Friends because "busy" is a fact about the session and the stack,
-- which is exactly what Sessions is for and what Friends deliberately has no
-- engine dependency to see.
--
-- Gen 3 adds one more way to be busy, and it is about the screen rather than
-- the session.  Gen 1 and Gen 2 put every menu, text box and script on one
-- stack, so a box pushed over an NPC's dialogue simply waits on top of it.
-- Game3 does not: the bag, party, dex and trainer card are module menus drawn
-- while the modal stack is *empty*, and an NPC's message is drawn after the
-- stack -- so a yes/no layer pushed over either is a box the cart's own
-- screen draws across, or one that and the menu under it both answer.
-- The ask is held, not lost (see above), so it waits for the player to be
-- back in the field -- or in this mod's own menus, which are layers on that
-- stack like the box itself.
local function gen3Occupied()
  if not Gen3.active() then return false end
  if Gen3.freeRoam() then return false end
  local Stack = Gen3.stack()
  local top = Stack and type(Stack.top) == "function" and Stack.top() or nil
  local id = type(top) == "table" and top.id or nil
  local prefix = Config.GEN3_LAYER_PREFIX
  if type(id) == "string" and id:sub(1, #prefix) == prefix then return false end
  return true
end

friends.busy = function(game)
  return sessions:isBusy() or sessions.incoming ~= nil
    or sessions:inFight(game or ctx.game)
    or gen3Occupied()
end
local coop = Coop.new(transport, ui, party, ctx.roster, ctx.chat)
-- Co-op can be mid-handoff with no screen yet (running/state set, stack
-- still overworld). Sessions asks this so a 1v1 invite is refused there
-- the same way a wild battle on the stack is.
sessions.fighting = function()
  return coop.running == true or coop.state ~= nil
end
-- The other direction, and the same reason. A co-op join pushes a battle over
-- whatever is on screen with nobody asked first, so it has to know about a
-- trade the way Sessions knows about a fight -- a battle dropped on top of a
-- live trade is a third player watching a screen that stopped answering.
-- Wired here because "busy" is a fact about the session, which Coop holds no
-- dependency on; the join is deferred rather than lost (Coop:retryOffer).
coop.busy = function()
  return sessions:isBusy()
end
-- Where this player is standing, for that same retry. Coop is handed the map
-- at every other call site (onOffer, map.entered) and cannot ask the world
-- itself -- see Coop:challenge's header -- but the fixed step has nobody to
-- hand it one, so it gets a way to ask.
coop.here = function()
  local current = World.current()
  return current and current.mapId
end
-- The corner, for the one co-op line that has no time to be found anywhere
-- else. Wired the same way and for the same reason as the two above: Coop owns
-- no renderer, and the toast queue is built here. The join is the only line
-- that takes this door -- it is said in the last fraction of a second before a
-- battle nobody asked for covers this player's overworld, which is also the
-- last fraction of a second the partner's "!" mark is drawable (see
-- Overlay.ALERT_MIN). A toast is drawn after the overlay inside the same
-- render.hud wrap and behind no free-roam gate, so it is the half of that
-- signal that survives the push.
coop.toast = function(text)
  toast:push(text)
end
-- The same door, for the same reason, one module over. Sessions refuses an
-- invite that arrives mid-fight or mid-trade rather than stacking a yes/no
-- over it -- correct, and until now completely silent on this side: the
-- player never learned somebody had asked. A box is the interruption the
-- refusal exists to avoid, so the corner is the only place the line fits.
sessions.toast = function(text)
  toast:push(text)
end
-- The fights nobody else is in: an ordinary wild encounter and every trainer,
-- refereed in this process and fought on the mod's own screen, for a player
-- with no hub and no partner.
--
-- Built unconditionally and costing nothing until it is used. It holds no
-- fight, no referee and no state until an encounter is handed to it, and it is
-- handed nothing while the row is off -- which is why constructing it here,
-- beside modules that do need a connection, does not break the promise at the
-- top of this file (see the pump in tick(), which is where that promise really
-- is bent, and why).
--
-- Handed the same `ui` its siblings get and nothing else: it speaks to no
-- transport, sends no message and does not know the hub exists.
local solo = SoloBattle.new(ui, {
  -- Asked through a function so it is asked *late* -- at the encounter, not
  -- here. mod.options:get answers from the player's live options, so this
  -- closure is the whole of "flipping the row mid-session takes effect on the
  -- next battle", with no relaunch and nothing to invalidate.
  enabled = function() return mod.options:get(SoloBattle.OPTION) == true end,
})

-- The one-time tip pointing at that row (src/SoloTip.lua).
ctx.soloTip = need("SoloTip").new(ui, function() return solo:isOn() end)

ctx.client = M
ctx.ui = ui
ctx.toast = toast
ctx.sessions = sessions
ctx.party = party
ctx.friends = friends
ctx.coop = coop
ctx.solo = solo
ctx.server = server
ctx.servers = servers

local presenceClock = 0
local lastSent =
  { map = nil, x = nil, y = nil, facing = nil, busy = nil, fast = nil }

-- Whether the last step this player committed was a fast one -- sprinted
-- with B on foot, *or* taken on the bike.  Not "was it a run": a run and a
-- bike both cost 8 frames a tile, so one boolean says everything a watcher
-- needs and asking which would only give them a distinction they cannot
-- draw.  Written by the movement.speed wrap, which is the only place that
-- can know it -- held B is a fact about the local keyboard and moveCtx.onBike
-- is a fact about the step, and nothing else in the process sees either.
-- Read by pushPresence, so everyone else's copy paces the avatar to match.
--
-- Surfing is not fast: it is a 16-frame step like walking, so it stays
-- false and a surfer's avatar keeps the engine's own default pace.
--
-- It is deliberately "the last step", not "B is down right now": a stale
-- true while standing still costs nothing, because an avatar that is not
-- stepping has no step to speed up, and the next ordinary step clears it.
M.fastNow = false

-- Ranked PVP, as this client sees it.
--
-- Both are the hub's answers held for the screens to draw, never worked out
-- locally: the hub owns every rating, so a client that computed its own
-- would be showing the player a number nobody else agrees with. `myPoints`
-- arrives in the welcome and moves on mmo.rank; `ranking` is whatever the
-- last mmo.ranks request came back with. The two flags are what let the RANK
-- screen tell three silences apart -- not in a game, waiting on the hub, and
-- a hub where nobody has won anything yet -- which are one empty list to
-- anything that only counts rows.
local myPoints = Config.RANK_START
local ranking = {}
local rankingAsked = false
local rankingSeen = false
-- Whether this hub is scoring us at all. False means the trainer name we
-- joined under is claimed by somebody else's copy, which is a thing the RANK
-- screen says out loud rather than leaving to be inferred from a zero.
local rankedHere = true

-- Whether the hub considers this connection an operator's.
--
-- Derived by the hub from the credential the connection authenticated with,
-- never from anything this client sent -- a client that could assert it
-- would be a client that promotes itself. Older hubs and ordinary player
-- codes send nothing, and both read as false, which is the honest answer in
-- either case.
--
-- Nothing in the mod uses it yet. It exists so the operator features that
-- arrive later have one fact to check instead of each inventing its own
-- notion of who is in charge.
local myAdmin = false

-- Which hub this connection is talking to, and whether its challenge has
-- already been answered.  Both belong to exactly one connection: an
-- mmo.error means "wrong join code" only when it lands after we answered a
-- challenge and before we were welcomed, and only the hub we dialled may be
-- offered the code stored for it.  nil while hosting -- the local net has no
-- address, so the host's own copy answers with the option row's code.
local dialled = nil
local authSent = false
-- Survives drop teardown (disconnect) so a rejoin after a lost transport
-- stays silent; cleared only on intentional leave / stopHosting.
local connectedAnnounced = false

-- ------- auto-join
--
-- One hub, dialled by this file rather than by four menu presses. Which hub
-- is src/Servers.lua's answer (one key, so "only one server auto-joins" is
-- structural rather than enforced); *when* is this table.
--
-- `armed` is set when a world takes over -- CONTINUE and NEW GAME, which are
-- the two ways a player enters a game -- and spent on the first tick that
-- finds them actually standing in it. It is deliberately not set at load: a
-- copy sitting on the title screen has not entered anything, and dialling a
-- hub for a save nobody has opened would put this player on somebody's roster
-- while they read the menu.
--
-- `dialling` is true from the dial until the hub either welcomes us or
-- refuses, and it is what turns every failure sentence on that path into one
-- that names the auto-join. A player who pressed nothing and is handed
-- "could not reach 10.0.0.4:7788" has no way to know why their game tried.
--
-- `quiet` diverts the connect path's own sentence into `message` for exactly
-- that rewrite, rather than letting two boxes stack up over a game that has
-- only just come up.
local autoJoin = {
  armed = false,
  dialling = false,
  name = nil,
  quiet = false,
  message = nil,
}

-- ------- helpers

-- Every entry point below is reachable both ways: menu code calls
-- client:foo(x) and internal code calls M.foo(x). The colon form passes M
-- as the first argument, so anything taking a value has to shift it or the
-- value silently becomes the module table. Declared first because several
-- functions below close over it.
local function arg1(a, b)
  if a == M then return b end
  return a
end

-- Put one of the mod's screens up.
--
-- src/Ui.lua's Ui.push is the generation-aware door: on Gen 1 and Gen 2 it is
-- mod.ui.push, and on a Gen 3 boot -- where mod.ui.push would reach for a
-- game.stack Game3 does not have -- it is a layer on the game3 modal stack
-- (src/Gen3Ui.lua).  mod.ui.push is kept behind it only for a Ui build that
-- predates the door, which is the Gen 1 / Gen 2 path it always was.
local function pushScreen(game, id, opts)
  if type(Ui.push) == "function" then return Ui.push(game, id, opts) end
  return mod.ui.push(game, id, opts)
end

-- The save the trainer-card fields are read from.
--
-- Gen 1 and Gen 2 read game.save, which is the live save.  Gen 3's game.save
-- is only a snapshot (Schema.toSaveTable, rebuilt when the player saves), so
-- a card built from it would show the badges and dex of the last SAVE rather
-- than of the player standing here; the runtime session is the live one, and
-- the snapshot is only the fallback for a boot whose runtime is not up.
local function saveOf(game)
  if Gen3.active() then
    local session = Gen3.session()
    if session then return session end
    if type(game) == "table" then
      if type(game.session) == "table" then return game.session end
      return game.save
    end
    return nil
  end
  return game and game.save
end

function M.isConnected()
  return transport:isReady()
end

function M.isHosting()
  return server.running == true
end

-- what the host reads out to their friends, once hosting
function M.hostAddress()
  return server:address()
end

function M.hostLimit()
  return server:limit()
end

-- The hubs this copy has been welcomed by.
--
-- The store itself, not a copy of its rows: its readers both read it and
-- write to it (rename, favourite, edit), and two lists that could disagree
-- would be one bug waiting for a player to reopen a menu. The screens reach
-- it as ctx.servers; this is the same object for anything holding the Client
-- instead -- the suite, and any caller that has no ctx.
--
-- Outside this mod it is the rows and not the store: mod.exports.servers,
-- below, so nothing else can rename or evict what the player collected.
function M.servers()
  return servers
end

-- The friends store for the hub this copy is on.
--
-- The store itself and not a copy of its rows, for the reason M.servers hands
-- back the store: its readers both read it and write to it (ask, remove), and
-- two lists that could disagree would be one bug waiting for a player to
-- reopen a menu. The screens reach it as ctx.friends; this is the same object
-- for anything holding the Client instead -- the suite, and any caller with no
-- ctx. Outside the mod it is the rows and not the store (mod.exports.friends).
function M.friends()
  return friends
end

-- Settings that the player can change from inside the game.
--
-- mod.options is READ-ONLY to a mod -- the loader exposes define and get
-- and nothing else -- so the option row is the persisted *default*, edited
-- in the mod manager, and an in-game change is written to mod.save, which
-- mods may write and which persists with the save file. Reads prefer the
-- in-game value and fall back to the option.
function M.maxPlayers()
  local stored = mod.save:get("maxplayers")
  if stored ~= nil then return Config.clampPlayers(stored) end
  return Config.clampPlayers(mod.options:get("maxplayers"))
end

-- arg1 so the colon form the menus use (client:setMaxPlayers(n)) does not
-- land `self` in the value slot, where clampPlayers would quietly turn the
-- host's choice back into the default
function M.setMaxPlayers(a, b)
  local limit = Config.clampPlayers(arg1(a, b))
  mod.save:set("maxplayers", limit)
  return limit
end

-- An address with its port filled in.
--
-- An IP and a hostname both reach the socket untouched -- Net:connectTCP
-- splits a trailing ":<digits>" off and hands the rest to luasocket, which
-- resolves a name -- so the only half this mod has to supply is the port a
-- bare "mybox" does not carry. It matters which: Net's own fallback is
-- 7778, the *pokeserver relay's*, and a player who typed the name they were
-- read out would dial a port nothing is listening on and be told the relay
-- was unreachable. Applied on every read and every write, so the string
-- that is dialled is also the string a join code is filed under.
--
-- The question is not "is there a colon" but "is there a port behind it".
-- The grid carries a space glyph, a colon and no obligation to use either
-- well, so a player types "mybox:" as readily as "mybox", and both mean the
-- same thing: they did not choose a port. Detecting only ":<digits>" turned
-- the first into "mybox::7788" -- a *different* broken address, dialled at
-- host "mybox:", which reads to the player as the hub being down. So the
-- slot after the last colon is checked rather than merely spotted, and
-- anything that is not a number luasocket can dial -- empty, non-numeric,
-- or out of range -- means no port was given and 7788 fills it in. An
-- explicit, dialable port is never touched.
--
-- Every space goes, not just the ones on the ends, because codeKey (below)
-- already strips whitespace and this did not: a space anywhere filed the
-- passcode under one string and dialled another. No address wants one --
-- neither a hostname nor an IP may contain a space, so a space is only ever
-- something the grid made easy to type. Taking them all out is also what
-- lets "mybox: 7788" keep the port it plainly means, rather than reading as
-- a port that was never given. An address with no host at all (":7788") is
-- refused rather than completed, because there is nothing there to dial and
-- nothing this function could invent -- the same answer "" already gets.
local function withPort(address)
  if type(address) ~= "string" then return nil end
  local clean = address:gsub("%s+", "")
  if clean == "" then return nil end

  local host, slot = clean:match("^(.*):([^:]*)$")
  if not host then return ("%s:%d"):format(clean, Config.DEFAULT_PORT) end
  if host == "" then return nil end

  -- Digits first, then the number: tonumber alone accepts "0x1E", "1e3" and
  -- "+7788", none of which Net's own ":%d+" would match on the way back out.
  -- Reading the slot more liberally than the code downstream of it is how an
  -- address gets called complete and then dialled on 7778.
  local port = slot:match("^%d+$") and tonumber(slot)
  if port and port > 0 and port < 65536 then return clean end
  return ("%s:%d"):format(host, Config.DEFAULT_PORT)
end

function M.joinAddress()
  local stored = withPort(mod.save:get("hub"))
  if stored then return stored end
  local option = withPort(mod.options:get("hub"))
  if option then return option end
  return Config.DEFAULT_HUB
end

function M.setJoinAddress(a, b)
  local address = withPort(arg1(a, b))
  if not address then return nil end
  mod.save:set("hub", address)
  return address
end

-- Where a hub's join code is kept.
--
-- One key per hub, because a player who plays on two of them should not have
-- to retype either -- and because the code is a secret that belongs to one
-- hub: keying it to the address it was typed for is what stops one hub being
-- handed another's. The address is lower-cased and stripped of spaces so the
-- same hub, typed twice, is one key; nothing else is inferred from it (a
-- guessed default port would key a hub the transport never dials).
local function codeKey(address)
  if type(address) ~= "string" then return nil end
  local clean = address:lower():gsub("%s+", "")
  if clean == "" then return nil end
  return "code:" .. clean
end

-- The join code for a hub, normalised into the bytes the HMAC is keyed with.
--
-- No address means no per-hub code -- hosting, where the local net has no
-- address -- and falls through to the option row, which is the standing code
-- for a player who only ever plays on one hub. Same shape as joinAddress:
-- the in-game value wins, the option is the default.
function M.joinCode(a, b)
  local key = codeKey(arg1(a, b))
  local stored = key and mod.save:get(key)
  return Wire.code(stored) or Wire.code(mod.options:get("code"))
end

-- Stores the *normalised* form, never what was typed: the dashes, the case
-- and any punctuation that came with a pasted code are all noise the HMAC
-- key must not carry. Refuses anything that is not a code rather than
-- storing a half-code that would fail every challenge silently.
function M.setJoinCode(a, b, c)
  local address, value
  if a == M then address, value = b, c else address, value = a, b end
  local code = Wire.code(value)
  local key = codeKey(address)
  if not (code and key) then return nil end
  mod.save:set(key, code)
  return code
end

-- Forgets what this copy is holding *for* a hub, when its row is deleted.
--
-- Today that is exactly the join code. The code is the hub's secret rather
-- than the player's: they were read it out, it is filed under the address it
-- was typed for, and a player who deletes the row has said they are done with
-- that hub -- so keeping it would be keeping somebody else's passcode for a
-- server no longer on the list. Cleared with a nil set, the same way
-- setHostJoinCode drops its code.
--
-- The rank claim ticket is deliberately NOT cleared — PROTOCOL 16 identity
-- is the persistent playerId (PLAYER_ID_KEY / mod.save), not a per-hub
-- ticket. Deleting a bookmark must not cost a rating.
--
-- arg1 for the reason the setters above give: reached as
-- client:forgetHub(address) from the menus, and as M.forgetHub(address) from
-- the suite.
function M.forgetHub(a, b)
  local key = codeKey(arg1(a, b))
  if not key then return nil end
  mod.save:set(key, nil)
  return true
end

-- ------- persistent playerId (PROTOCOL 16)
--
-- One UUID-shaped hex string, durable across CONTINUE (a mod.storage key plus
-- the mod.save mirror). The hub seats you under this id; ranking keys on it; a
-- second live connection with the same id is refused.
--
-- It was one id per LOVE save folder while it lived in a JSON file of its own.
-- The mod sandbox removed love's filesystem module, and mod.storage -- the
-- replacement -- is scoped to a playthrough, so it is one id per playthrough
-- now. That is the sharpest edge of the sandbox change anywhere in this mod,
-- because a player's rank history is filed under this string: a second game on
-- the same copy is a second player as far as any hub is concerned. The mirror
-- below is what keeps it from being worse than that -- it is read first, so
-- nobody loses the id they already have by updating the mod, and src/Store.lua
-- carries the upstream note.

local playerIdStore = { loaded = false, id = nil, unreadable = false }

local function loadPlayerIdStore()
  if playerIdStore.loaded then
    return playerIdStore.id, playerIdStore.unreadable
  end
  playerIdStore.loaded = true
  local stored, unreadable = Store.read(mod, Config.PLAYER_ID_KEY)
  if unreadable then
    playerIdStore.unreadable = true
    mod.log:warn("this playthrough's stored player id could not be read -- "
      .. "this copy will keep an id in mod.save only until the store is "
      .. "readable again, so a rank history may not follow you until it is")
    return nil, true
  end
  if type(stored) ~= "table" then return nil, false end
  local id = Wire.playerId(stored.id)
  playerIdStore.id = id
  return id, false
end

local function storePlayerId(id)
  if playerIdStore.unreadable then return false end
  if not Store.write(mod, Config.PLAYER_ID_KEY, { id = id }) then return false end
  playerIdStore.loaded, playerIdStore.id = true, id
  return true
end

-- Drop what the cache above is holding, so the next playerId() asks the store
-- again.
--
-- **The cache is per process and what it caches is per playthrough**, and
-- those were the same thing until the mod sandbox moved this out of a file the
-- whole copy shared. Without this, a player who loads a different save -- or
-- starts a new game -- and has no id mirrored in it is handed the *previous*
-- playthrough's id, which is then written into the new save's mirror: two
-- games playing as one player, on the one value a hub refuses duplicates of
-- and a rank board files history under. It is also never written to the new
-- playthrough's store, so the second game's identity would live only in the
-- half a CONTINUE rewinds.
--
-- Reached from M.saveLoaded (save.loaded and save.created both) and from the
-- suite, which has no other way in: playerIdStore is a local by design.
function M.resetPlayerIdCache()
  playerIdStore.loaded = false
  playerIdStore.id = nil
  playerIdStore.unreadable = false
  return true
end

local playerIdSeq = 0

-- Mint or recall the persistent player id. Never raises.
function M.playerId()
  local fromSave = Wire.playerId(mod.save:get("playerId"))
  if fromSave then
    -- Carry an id forward into the store, once. A player arriving from a build
    -- that kept this in a JSON file has it in the mirror and nowhere this copy
    -- can still open, and the mirror is the half a CONTINUE rewinds -- so
    -- leaving it there would mean losing the identity, and the rank history
    -- filed under it, at the first save reload. loadPlayerIdStore caches and
    -- storePlayerId fills that cache, so a write that lands happens once per
    -- playthrough; one that cannot land is retried on the next call, which is
    -- what carries the id in as soon as the store will take it.
    if not loadPlayerIdStore() then storePlayerId(fromSave) end
    return fromSave
  end
  local fromStore = loadPlayerIdStore()
  if fromStore then
    mod.save:set("playerId", fromStore)
    return fromStore
  end
  playerIdSeq = playerIdSeq + 1
  local raw = Hub.Entropy.shared:bytes(16)
  local digest
  if type(raw) == "string" then
    digest = Sha256.hex(raw .. "|playerid|" .. tostring(playerIdSeq)
      .. "|" .. tostring(os.time()) .. "|" .. tostring(os.clock()))
  end
  if type(digest) ~= "string" then
    digest = Sha256.hex("playerid|fallback|" .. tostring(playerIdSeq)
      .. "|" .. tostring(os.clock()))
  end
  local id = type(digest) == "string" and digest:sub(1, Config.PLAYER_ID_HEX) or nil
  id = Wire.playerId(id)
  if not id then
    mod.log:warn("could not mint a player id -- reconnecting may fail until "
      .. "the entropy pool has more state; keep playing a moment and retry")
    return nil
  end
  mod.save:set("playerId", id)
  storePlayerId(id)
  return id
end

-- The code this copy asks for when it hosts.
--
-- One key, not one per address: there is only ever one game this copy is
-- running. A code is required now rather than optional, so absent is not a
-- setting -- it is a game that cannot start, and the host screen mints one
-- on the way in so the usual answer is six characters nobody had to invent.
function M.hostJoinCode()
  return Wire.code(mod.save:get("hostcode"))
end

-- nil or "" clears the stored code; anything else is stored normalised or
-- refused. No screen clears it any more, but the path stays: a code left by
-- an older build that will not normalise has to be droppable, and clearing
-- it stops a game rather than opening one. Refused, never stored
-- half-formed: a host who believes their game is locked and finds it open
-- is the failure this whole feature exists to prevent.
function M.setHostJoinCode(a, b)
  local value = arg1(a, b)
  if value == nil or value == "" then
    mod.save:set("hostcode", nil)
    return nil
  end
  local code = Wire.code(value)
  if not code then return nil end
  mod.save:set("hostcode", code)
  return code
end

-- A fresh code for the host to read out, so nobody has to invent one on a
-- d-pad.
--
-- The code *is* the credential, and the attack on a weak one is offline:
-- anyone who captures a single mmo.challenge/mmo.auth pair can grind
-- candidate codes locally against HMAC(code, nonce) at hardware speed, where
-- none of the hub's connect-rate or per-IP limits apply. So the bytes come
-- off the session entropy pool -- fed on every fixed step with frame
-- timings, clock deltas, heap size and the player's own button presses --
-- and not from one instantaneous sample the way they used to.
--
-- **It is still not a CSPRNG**, and the honest numbers are in Hub.lua's pool
-- header rather than here so there is one copy of them: about 35-45 bits if
-- something contrives to draw before a single frame has run, and a claimed
-- 64 from a game that has been playing for more than a moment, which is
-- every game that has reached this screen. At six characters the code
-- itself carries 30 bits (Config.CODE_LEN), so on that second path the
-- length is the binding constraint and not the pool -- what a code is worth
-- is argued out in Config, next to the number that decides it. A host who
-- wants a code they chose types their own.
function M.newJoinCode()
  local code, why = Hub.Entropy.shared:code()
  -- The pool answers nil plus a reason rather than raising. `why` never
  -- carries a drawn byte, and the code itself never reaches a log -- here or
  -- anywhere else -- which is the whole reason this returns it instead of
  -- reporting it.
  if type(code) ~= "string" then
    mod.log:warn("could not generate a join code (%s) -- type one instead "
      .. "from START > MMO > HOST GAME > JOIN CODE", tostring(why))
    return nil
  end
  return code
end

-- Put the player in front of the code screen.
--
-- The fallback, not the main road: JOIN GAME now asks for a code straight
-- after the address, so this is what a mistyped one lands on -- a hub asking
-- for a code this copy does not have, or refusing the one it does. Either
-- way the alternative is a connection that simply stops, with nothing on
-- screen to act on.
function M.askJoinCode(game, address, reconnect)
  game = game or ctx.game
  if not game then return false end
  pushScreen(game, Ui.SCREEN.JOINCODE, {
    address = address,
    connect = reconnect and true or false,
  })
  return true
end

-- The name other players see.
--
-- Separate from the save's trainer name on purpose: character creation lets
-- someone be "ASH" online without renaming their single-player file. It
-- falls back to the save name, so a player who never opens the creator is
-- still recognisable.
-- arg1 for the same reason setMaxPlayers has it: the menus call
-- client:playerName(game), which would otherwise land the module table in
-- the game slot and lose the save-name fallback to "PLAYER".
function M.playerName(a, b)
  local chosen = mod.save:get("name")
  if type(chosen) == "string" and chosen ~= "" then
    return Wire.name(chosen) or "PLAYER"
  end
  local game = arg1(a, b) or ctx.game
  -- Gen 3 keeps the trainer's name on the session itself (session.name), not
  -- under a save.player table -- the snapshot has none, so the Gen 1 read
  -- below would name every FireRed and Emerald player PLAYER.
  if Gen3.active() then
    local who = Gen3.player()
    return Wire.name(who and who.name) or "PLAYER"
  end
  local name = game and game.save and game.save.player and game.save.player.name
  return Wire.name(name) or "PLAYER"
end

function M.setPlayerName(a, b)
  local name = Wire.name(arg1(a, b))
  if not name then return nil end
  mod.save:set("name", name)
  return name
end

-- The character other players see you as. Resolved against this game's own
-- catalog, so a value carried over from a save made against a different ROM
-- degrades to RED instead of failing to draw.
function M.spriteChoice()
  local chosen = mod.save:get("sprite")
  if type(chosen) ~= "string" or chosen == "" then
    chosen = mod.options:get("sprite")
  end
  return Chars.resolve(chosen)
end

-- The same choice, but nil when the player is not asking to be anybody else.
--
-- spriteChoice always has an answer, because everybody has to be drawn as
-- somebody. This one separates "asked for a character" from "left it to the
-- game", which is what decides whether a look is worn outside a session at
-- all: a save that says nothing and a global option still sitting on the
-- default mean this player never touched the character side of the mod, and
-- their single-player game keeps the renderer the engine built for it.
-- Installing the mod must not silently swap anybody's trainer.
--
-- The rule is that explicitness is a property of what would actually be
-- *worn*, not of the string as it was typed. Whichever of the two sources
-- answers is resolved first, and a value that resolves to RED comes back as
-- nil -- because RED is the trainer the engine already draws, so putting it
-- on is a restore rather than a wear, and syncLook reads that nil as exactly
-- the restore it is. That is what makes picking RED in the creator really
-- hand the engine's own renderer back, which is what the card and the README
-- promise. Deciding it after the resolve is also what keeps a value carried
-- over from another ROM honest: an id this catalog cannot draw degrades to
-- RED, and "leave them alone" is the right reading of it, not "explicitly
-- RED" -- a choice nobody here ever made.
--
-- Resolved like spriteChoice, so what does come back is always a character
-- this game can actually draw.
function M.explicitChoice()
  local chosen = mod.save:get("sprite")
  if type(chosen) ~= "string" or chosen == "" then
    chosen = mod.options:get("sprite")
  end
  if type(chosen) ~= "string" or chosen == "" then return nil end
  local id = Chars.resolve(chosen)
  local fallback = Gen.defaultSprite(ctx.game, mod.content and mod.content.sprites)
  if id == fallback or id == Config.DEFAULT_SPRITE then return nil end
  return id
end

-- ------- telling the hub which character you are
--
-- The character the hub has confirmed for us, and how long ago we last said
-- it.
--
-- A push is one message into a gate: both hubs refuse a second character
-- change from one client inside half a second (src/Hub.lua's SPRITE_GATE and
-- server/lib/relay.js, both the CHAT_GATE window), and a refused one is
-- silent. Fire and forget therefore had a permanent failure in it -- the
-- player wears the new character in their own game while the hub goes on
-- putting the old one in every mmo.move, for the rest of the session, with
-- nothing that would ever say it again.
--
-- So the character is reconciled rather than announced. `spriteAcked` is what
-- we know the hub is holding; the tick re-pushes while the choice has moved
-- away from it and stops the moment the two agree. Only two things write it
-- -- the hello that seeds it, and the hub's own broadcast of our change --
-- so it is always the hub's answer and never our own optimism, which is what
-- keeps the loop from chasing itself.
--
-- The same loop is also the only thing that carries a change made from the
-- global MY SPRITE row in the mod manager: that writes the option and calls
-- nothing, so without this a player who changed character there told nobody.
-- Anything else that moves spriteChoice in future is carried for free.
--
-- The clock is seconds since the last push, not a running session time: every
-- push resets it, so a retry can never land inside the window that refused
-- the last one. It also paces how often the choice is *read* -- resolving one
-- costs a pcall through the sprite registry (Chars.available), which is not
-- something to do sixty times a second for an answer that only changes when
-- the player does something.
local spriteAcked = nil
local spriteClock = 0
-- Twice the gate, so a re-push is always clear of it rather than racing it.
-- Named off CHAT_GATE because that is the window both hubs actually gate a
-- character change with (Hub.lua's SPRITE_GATE header says so out loud), and
-- a retry paced off anything else would drift away from it silently.
local SPRITE_RETRY = Config.CHAT_GATE * 2

-- Tell the hub which character you are now.
--
-- Sent at the moment of the change, and re-sent by the tick for as long as
-- the hub has not confirmed it. Not presence, though: there is nothing
-- periodic here, because once the hub has stored a character every later
-- broadcast carries it anyway -- a player who joins afterwards is told by the
-- ordinary presence stream, with nothing extra sent from here.
--
-- What goes on the wire is always the *resolved choice* (M.spriteChoice()),
-- never the worn/not-worn distinction M.explicitChoice() draws. Picking RED
-- mid-session broadcasts SPRITE_RED to everyone else while syncLook hands the
-- engine's own renderer back locally -- the two are assumed to draw the same
-- picture, which is the assumption explicitChoice's header states and this is
-- its echo at the wire boundary. If those two ever stop matching, they stop
-- matching here first.
--
-- Offline is silence, not a failure: picking a character outside a game is
-- the ordinary case, the choice is saved and worn either way, and there is
-- simply nobody to tell.
function M.pushSprite()
  if not transport:isReady() then return false end
  -- before the send, so a send that throws still costs the retry its full
  -- window rather than re-firing on the next tick
  spriteClock = 0
  transport:send(Wire.SPRITE, { sprite = M.spriteChoice() })
  return true
end

-- Choosing a character wears it there and then, and tells the hub.
--
-- The picker is reachable outside a game now, so a screen that changed who
-- you are without changing what you see would read as broken -- and the
-- older path, where the look only appeared at connect time, was that same
-- delay in a place nobody noticed it. The same argument reaches one step
-- further: the hub used to learn your character once, in your hello, so a
-- character picked mid-game was one only you could see. Three lines in one
-- order -- save it, wear it, say it -- so that what goes on the wire is the
-- choice that was actually kept. The contract callers rely on is unchanged
-- (the id on success, nil for a character this game does not have), so no
-- screen has to know a look was applied or a message sent.
function M.setSpriteChoice(a, b)
  local id = arg1(a, b)
  if not Chars.available(id) then return nil end
  mod.save:set("sprite", id)
  M.syncLook()
  M.pushSprite()
  return id
end

-- Gen 3 play time: session.playtime is { hours, minutes, seconds } (the
-- engine's own accumulator, src/core/game3/runtime.lua pumpRtc), where the
-- wire wants the seconds Gen 1's playTime already is.  A number is taken as
-- it stands, so a snapshot written some other way still reads.
local function playSeconds(pt)
  if type(pt) == "number" then return pt end
  if type(pt) ~= "table" then return 0 end
  return (tonumber(pt.hours) or 0) * 3600 + (tonumber(pt.minutes) or 0) * 60
    + (tonumber(pt.seconds) or 0)
end

-- The same card off a Gen 3 session.
--
-- Every number is the engine's own answer through Gen / Gen3: badges are
-- event flags on these carts (Gen3.badgeCount counts the running cart's own
-- badge list), the dex is counted in national mode (a Hoenn mon a trade
-- brought to FireRed has been seen), and the id is session.trainerId -- the
-- visible sixteen bits the cart's own trainer card prints as five
-- zero-padded digits, which is the number another player is shown.
local function profile3(game)
  local session = saveOf(game)
  if type(session) ~= "table" then return nil end
  local seen, owned = Gen.dexCounts(session)
  local who = Gen3.player()
  local id = tonumber(who and who.trainerId) or tonumber(session.trainerId)
  return {
    idNo = id and (math.floor(id) % 0x10000) or 0,
    badges = Gen.badgeCount(game, session),
    seen = seen,
    owned = owned,
    playtime = math.floor(playSeconds(session.playtime or session.playTime)),
  }
end

-- The trainer-card fields this player shows to others. Read from the save
-- at hello time, so it is a snapshot of who you were when you joined.
function M.profile(a, b)
  local game = arg1(a, b) or ctx.game
  if Gen3.active() then return profile3(game) end
  local save = game and game.save
  if not save then return nil end
  local seen, owned = Gen.dexCounts(save)
  local badges = Gen.badgeCount(game, save)

  -- Deliberately no money: the card does not show another player's wallet,
  -- so there is no reason to put it on the wire.
  --
  -- playTime, not playtime: the engine's field is camel-cased
  -- (src/core/SaveData.lua, and every screen that shows a clock reads it
  -- that way). The lowercase spelling read nil, so every card this mod
  -- ever sent said TIME/  0:00. The old key is still consulted so a save
  -- written by something that used it is not thrown away.
  return {
    idNo = tonumber(save.player and save.player.id) or 0,
    badges = badges,
    seen = seen,
    owned = owned,
    playtime = math.floor(tonumber(save.playTime or save.playtime) or 0),
  }
end

-- Your own trainer card, shaped like a roster entry so the same screen can
-- draw it.
--
-- Built here rather than looked up: the roster deliberately drops your own
-- presence (Roster:isSelf) so you are not spawned as your own avatar, which
-- leaves nothing to point the card screen at.
--
-- Money rides along, and only here. It is the one field Wire.profile
-- refuses to carry, so it can never arrive from the wire -- which is what
-- makes its presence the honest test for "this card is mine", and keeps
-- another player's wallet unreachable by construction.
--
-- Two callers now, arrived at independently and wanting the same thing:
-- MY PROFILE on the MMO menu, and the party members list, which lists both
-- members and would otherwise open "they just went offline" against
-- yourself. The party branch built a second copy of this without the money
-- row; there is one, and it is this one, because a card that is missing the
-- field that identifies it as yours is the weaker of the two.
function M.ownCard(a, b)
  local game = arg1(a, b) or ctx.game
  -- The live session on Gen 3, for the reason profile3 reads it: a wallet read
  -- off the save snapshot is the money of the last SAVE.
  local save = saveOf(game)
  return {
    id = ctx.roster.selfId,
    name = M.playerName(game),
    sprite = M.spriteChoice(),
    profile = M.profile(game),
    money = Gen.money.get(save),
    -- the hub's number, not a local one: this is the row everybody else is
    -- reading off your card
    points = myPoints,
  }
end

-- ------- ranked PVP

-- What this player is worth on the hub they are on.  Zero while offline: a
-- rating is a fact about a hub, and there is no hub to have one on.
function M.points()
  return myPoints
end

-- The last leaderboard the hub sent, newest first, and whether one has been
-- asked for yet.  The screen draws from here every frame, so an answer that
-- arrives while it is open simply appears.
function M.ranking()
  return ranking, rankingAsked, rankingSeen
end

-- Is this hub scoring us?  False only when the name we joined under belongs
-- to somebody else's copy here.
function M.isRanked()
  return rankedHere
end

function M.requestRanking()
  if not transport:isReady() then return false end
  rankingAsked = true
  transport:send(Wire.RANKS, {})
  return true
end

-- Tell the hub how a ranked battle ended.
--
-- Sent by both players, and worth nothing on its own: the hub scores a match
-- only when the two reports agree (see Hub:settleMatch), so this is a vote,
-- not a verdict. Reported even when it is a loss -- a client that could
-- withhold one would be a client that never loses points.
-- The transport is checked *before* the claim, not after: claiming is what
-- spends it, so asking a closed connection to carry a report would throw the
-- battle away rather than leaving it reportable.
function M.reportBattle(state, result)
  if not transport:isReady() then return false end
  local battle = sessions:claimBattle(state)
  if not (battle and battle.id) then return false end
  local outcome = "draw"
  if result == "win" then outcome = "win"
  elseif result == "lose" then outcome = "loss" end
  transport:send(Wire.RESULT, { session = battle.id, outcome = outcome })
  return true
end

-- ------- telling your partner what you just fought
--
-- Solo battles produce no peer traffic at all -- a wild encounter is entirely
-- a fact about one client -- so travelling together used to mean walking
-- beside somebody whose evening you knew nothing about.  What follows is the
-- whole of the fix: the engine's own battle events, turned into the five
-- sentences src/Toast.lua knows how to draw, sent to the hub, and fanned out
-- to the one person who is travelling with us.
--
-- Nothing here toasts locally.  The fighter watched the battle happen; a line
-- in their own corner saying so would be the game narrating what is already
-- on screen, and both hubs deliberately leave the sender out of the fan-out
-- for the same reason.

-- The gate every party event passes.
--
-- A party is checked here as well as at the hub, and not out of distrust: an
-- unpartied player fights most of the battles anybody ever fights, and every
-- one of them would be a packet built, encoded and sent for a hub to drop on
-- arrival.  `partner()` as well as `has()`, because the two answer different
-- questions: a members list that came back holding nobody but us is still a
-- party, and there is no one in it to tell.  The hub fans the event to every
-- partner; this gate only needs "at least one".
local function sendPartyEvent(fields)
  if not transport:isReady() then return false end
  if not (party:has() and party:partner()) then return false end
  transport:send(Wire.PARTY_EVENT, fields)
  return true
end

-- The species and level on the other side of a battle, as the game spells
-- them.
--
-- `def.name` rather than the battler's own `name`, and the difference is a
-- capture: a battler is named for its nickname when it has one, and the
-- nickname prompt runs on the way out of the very battle this is read for --
-- so a player who renames their new MEWTWO would otherwise tell their partner
-- they caught somebody called BOB.  The species id is the fallback for a
-- build whose battler carries no def, which is the same word in capitals for
-- every vanilla species.
local function enemyMon(battle)
  if type(battle) ~= "table" or type(battle.enemy) ~= "table" then
    return nil, nil
  end
  local enemy = battle.enemy
  local mon = type(enemy.mon) == "table" and enemy.mon or nil
  local def = type(enemy.def) == "table" and enemy.def or nil
  local species = (def and def.name) or (mon and mon.species)
  if type(species) ~= "string" then species = nil end
  return species, mon and tonumber(mon.level) or nil
end

-- ...and the name on the other side of a trainer battle.
--
-- The record's own name, which is what the intro text says out loud ("%s
-- wants to fight!"), so the sentence a partner reads names the opponent the
-- fighter actually saw.  A battle whose trainer record cannot be read still
-- gets a sentence rather than none: the fight happened either way, and "was
-- defeated by Trainer" is a true thing to say about it.
local function trainerName(battle)
  local trainer = type(battle) == "table" and battle.trainer
  if type(trainer) == "table" and type(trainer.name) == "string"
     and trainer.name ~= "" then
    return trainer.name
  end
  return "Trainer"
end

-- ------- the same two readers, for a Gen 3 battle
--
-- Gen 3's battle.ended carries the engine's own battle state
-- (src/core/game3/battle_bridge.lua: { battle = Battle.getState(), result }),
-- and it is not Gen 1's shape: there is no `kind` -- the state says `wild`
-- and `link` -- the foe is `enemy.mon` with a *numeric* internal species and
-- no def, and a trainer is two fields, `trainerClassName` and `trainerName`
-- (Battle.start copies both off Trainers.info).  Read through Gen3 so the
-- species is the name the cart shows, not its number.

-- The foe's species name and level.  The species, never the mon's own
-- nickname, for the reason enemyMon gives on Gen 1 (a nickname is only ever
-- the display name of the moment -- on Gen 3 the Pokemon Tower ghost's
-- "GHOST" is one).
local function enemyMon3(battle)
  local enemy = type(battle) == "table" and battle.enemy
  local mon = type(enemy) == "table" and type(enemy.mon) == "table" and enemy.mon or nil
  if not mon then return nil, nil end
  local species = tonumber(mon.species or mon.speciesId)
  return species and Gen3.speciesName(species) or nil, tonumber(mon.level)
end

-- "LEADER BROCK", the way the cart's own intro line puts the two together,
-- when that fits the label the hub carries (Wire.label, COOP_LABEL_MAX);
-- the name alone when it does not ("TEAM ROCKET GRUNT" is one over), then
-- the class alone for a trainer the cart names by class only.  Sanitised
-- here with the same rule the hub applies, so what is measured is what
-- arrives.
local function trainerName3(battle)
  local class = type(battle.trainerClassName) == "string"
    and Wire.text(battle.trainerClassName, 64) or nil
  local name = type(battle.trainerName) == "string"
    and Wire.text(battle.trainerName, 64) or nil
  if class and name then
    local both = class .. " " .. name
    if #both <= Config.COOP_LABEL_MAX then return both end
  end
  return name or class or "Trainer"
end

-- narrateBattle on a Gen 3 boot.  The same four sentences and the same three
-- silences; the only Gen 3 addition is the POKe DUDE's lesson (st.pokedude,
-- FireRed's scripted tutorial fight), which is a demonstration and not a
-- fight the player had.
local function narrateBattle3(battle, result)
  if battle.link or battle.pokedude then return false end
  if not (result == "win" or result == "lose") then return false end
  local won = result == "win"
  if not battle.wild then
    return sendPartyEvent({
      kind = won and "defeat_trainer" or "defeated_by_trainer",
      trainer = trainerName3(battle),
    })
  end
  local species, level = enemyMon3(battle)
  if not (species and level) then return false end
  return sendPartyEvent({
    kind = won and "defeat_wild" or "defeated_by_wild",
    species = species,
    level = level,
  })
end

-- narrateCatch on a Gen 3 boot.  pokemon.caught there
-- (src/core/game3/battle/catching.lua emit_caught) carries the caught mon,
-- its numeric `speciesId`, and a `species` that is the engine's *key* name
-- (Pokemon.keyName: MR_MIME rather than MR. MIME) -- so the display name is
-- looked up from the id first, and the key is only the fallback for a build
-- whose name table is not there.
local function narrateCatch3(payload)
  local battle = payload.battle
  if type(battle) == "table" and battle.link then return false end
  local mon = type(payload.mon) == "table" and payload.mon or nil
  local id = tonumber(payload.speciesId) or (mon and tonumber(mon.species))
  local species = id and Gen3.speciesName(id) or nil
  if not species and type(payload.species) == "string" then
    species = payload.species
  end
  local level = mon and tonumber(mon.level)
  if not level then
    local _, lv = enemyMon3(battle)
    level = lv
  end
  if not (species and level) then return false end
  return sendPartyEvent({ kind = "capture", species = species, level = level })
end

-- Tell your partner how a fight went.
--
-- Which of the four sentences is picked comes entirely off the battle the
-- engine just finished -- `kind` says wild or trainer, `result` says which way
-- it went -- rather than off anything this mod was tracking alongside it.
--
-- Three endings are deliberately silent.  A run is not a defeat.  A capture
-- is not one either, and it has already been narrated by pokemon.caught,
-- which is the event that knows *what* was caught; sending from both would
-- put one capture on the partner's screen twice.  And a link battle belongs
-- to Sessions -- M.reportBattle above is what that one is worth -- so it is
-- ruled out here by name rather than left to fall through the wild branch as
-- a "wild" fight against another trainer's lead.
function M.narrateBattle(battle, result)
  if type(battle) ~= "table" then return false end
  if Gen3.active() then return narrateBattle3(battle, result) end
  if battle.kind == "link" then return false end
  if not (result == "win" or result == "lose") then return false end
  local won = result == "win"

  if battle.kind == "trainer" then
    return sendPartyEvent({
      kind = won and "defeat_trainer" or "defeated_by_trainer",
      trainer = trainerName(battle),
    })
  end

  -- Everything that is not a trainer or a link is fought against a single
  -- wild mon -- the Safari Zone and the old man's demo are both kind ==
  -- "wild" in the engine -- so a species and a level is the whole of what
  -- there is to say. Missing either is silence: the hub refuses a half-filled
  -- event anyway, and a sentence that stops mid-way is the one failure of
  -- this feature a player would actually see.
  local species, level = enemyMon(battle)
  if not (species and level) then return false end
  return sendPartyEvent({
    kind = won and "defeat_wild" or "defeated_by_wild",
    species = species,
    level = level,
  })
end

-- ...and what you just caught.
--
-- Read from the battle first and the payload second, because the two answer
-- different halves well: the battle knows the name the game shows, while the
-- event carries the species id and the mon itself and still answers on a
-- build that hands over one without the other.
function M.narrateCatch(payload)
  if type(payload) ~= "table" then return false end
  if Gen3.active() then return narrateCatch3(payload) end
  -- Ruled out by name, exactly as narrateBattle rules it out: a link battle
  -- belongs to Sessions, and nothing is caught in one anyway -- a build that
  -- fired pokemon.caught during one would put a sentence about a capture that
  -- did not happen on a partner's screen.
  local battle = payload.battle
  if type(battle) == "table" and battle.kind == "link" then return false end
  local species, level = enemyMon(payload.battle)
  local mon = type(payload.mon) == "table" and payload.mon or nil
  if not species and type(payload.species) == "string" then
    species = payload.species
  end
  if not level and mon then level = tonumber(mon.level) end
  if not (species and level) then return false end
  return sendPartyEvent({ kind = "capture", species = species, level = level })
end

-- ------- your own look, in your own game
--
-- Choosing a character has to change what *you* see too, not just what
-- everyone else sees, or the creator reads as broken.
--
-- The overworld player takes its sheet from field.playerSprites at
-- Player.new time (src/world/Player.lua), so there is no option to flip
-- once the player exists -- the renderer has to be swapped on the live
-- object. The original is kept because the look is not always on: a player
-- who never chose a character has theirs put back the moment there is
-- nothing standing to wear (M.syncLook), rather than being left dressed as a
-- Rocket grunt in a single-player game they never asked to change.
--
-- It is kept *against the entity it was taken from*. The overworld reuses
-- one player object across map changes -- OverworldController:setMap only
-- calls Player.new when it has none -- so re-wearing the look on map.entered
-- reads back the renderer this mod installed a moment ago. Stashing that as
-- "the original" is what used to hand a leaving player their hub character
-- instead of their trainer; the owner is what tells a genuinely rebuilt
-- player, from a new save or a new controller, apart from the same one
-- walking through a door.
local originalLook = nil
local lookOwner = nil
-- The bicycle is a second sheet on the same object (Player.new reads
-- field.playerSprites.bike into player.bikeSprite, and Player:pose picks it
-- over the walking one while onBike), so wearing a character means swapping
-- two renderers, not one -- and putting a character back means putting both
-- back. It rides the same owner pin as originalLook -- stashed and cleared
-- with it, never on its own -- so nil is never ambiguous here: it can only
-- mean "this boot's player had no bike sheet", which is a thing a Gen 2 boot
-- and a stubbed player both are.
local originalBike = nil

local function playerEntity()
  local world = mod.world
  local ow = world and type(world.overworld) == "function" and world:overworld() or nil
  return ow and ow.player or nil
end

-- A renderer for the character's own bike sheet, or nil for a character
-- that has none -- which is every vanilla one, and every one of ours on a
-- boot it is not ready for (Cast.bikeDef decides both).
--
-- A failure here is a cosmetic one and is treated as such: warn once and
-- answer nil, so the player keeps the engine's bicycle instead of losing the
-- character they actually chose over art that would not load.
local bikeWarned = {}
local function bikeRenderer(id)
  local def = Cast.bikeDef(id)
  if not def then return nil end
  local ok, renderer = pcall(function()
    local SpriteRenderer = require("src.render.SpriteRenderer")
    return SpriteRenderer.new(def, "player")
  end)
  if ok and renderer then return renderer end
  if not bikeWarned[id] then
    bikeWarned[id] = true
    mod.log:warn("could not load %s's bicycle sheet; you will ride the "
      .. "game's own -- reinstall the mod folder so %s is present",
      tostring(id), tostring(def.image))
  end
  return nil
end

-- ------- your own look on a Gen 3 boot
--
-- There is no renderer to swap.  The game3 overworld draws the player from an
-- event-object graphic chosen by number (OwSprites.playerGraphicsId, per
-- bike / surf / run state), player.sprite never fires there, and
-- mod.world:overworld() is a Gen3Compat facade whose `player` has no sprite
-- this file could replace -- so the Gen 1 / Gen 2 path above would write a
-- renderer onto nothing, and its Gold palette arm would require
-- src.world.gen2.Palettes, which the loader refuses on Gen 3.
--
-- What does the wearing on Gen 3 is src/Cast.lua's wrap of that one
-- function (Cast.installLook3, installed with the cast at load): it answers
-- the chosen look wherever the engine would have drawn the plain walking
-- graphic, and reads the choice itself, frame by frame, under the same rule
-- M.explicitChoice states -- so a player who never chose anybody is drawn
-- exactly as the cart draws them.  This file's part is the on / off: wearing
-- wakes the wrap (Cast.installLook3 is idempotent, and wakes one that
-- restoreLook retired), and restoring retires it (Cast.restoreLook3), which
-- puts the engine's own function back.
--
-- `lookOwner` is the entity the original was stashed against on Gen 1 and
-- Gen 2.  Gen 3 has no entity, so it holds this sentinel instead -- which is
-- what keeps wornLook, refreshLook's "already wearing one" gate and
-- restoreLook meaning the same thing on all three generations.
local GEN3_LOOK = {}
-- A build with no player-graphic seam says so once, from Cast, at load; this
-- latch stops every later map entry asking again and repeating the warning.
local look3Missing = false

local function applyLook3()
  if look3Missing then return false end
  local ok, installed = pcall(Cast.installLook3)
  if not (ok and installed) then
    look3Missing = true
    if not ok then
      mod.log:warn("could not put on your character (%s); you keep the "
        .. "game's own look -- pick another under START > MMO > CHARACTER",
        tostring(installed))
    end
    return false
  end
  lookOwner = GEN3_LOOK
  originalLook, originalBike = nil, nil
  return true
end

function M.applyLook(game)
  if Gen3.active() then return applyLook3() end
  local player = playerEntity()
  if not player then return false end
  local id = M.spriteChoice()
  local record = mod.content.sprites and mod.content.sprites:get(id)
  if not record then return false end

  local ok, renderer = pcall(function()
    local SpriteRenderer = require("src.render.SpriteRenderer")
    return SpriteRenderer.new(record, "player")
  end)
  if not (ok and renderer) then
    mod.log:warn("could not wear %s; staying as you are", tostring(id))
    return false
  end
  if lookOwner ~= player then
    originalLook = player.sprite
    originalBike = player.bikeSprite
    lookOwner = player
  end
  player.sprite = renderer
  -- The bicycle, from the same choice and in the same breath.  Written on
  -- every apply and not only when there is a sheet to write: this is also
  -- the path from one character to another on a player already wearing one,
  -- and a character without bike art of its own has to hand the engine's own
  -- bike sheet back rather than keep pedalling as whoever came before.
  player.bikeSprite = bikeRenderer(id) or originalBike
  -- Gen 2 World:applySpritePalette reads spriteDef; without it the worn
  -- sheet stays DMG greyscale (same class of bug as Chars.portrait).
  player.spriteDef = record
  if Gen.generation(game) == 2 and type(renderer.setObjPalette) == "function" then
    local ow = mod.world and type(mod.world.overworld) == "function"
      and mod.world:overworld() or nil
    local pals = game and game.data and game.data.gen2Palettes
    if type(pals) == "table" then
      local okPal, Palettes = pcall(require, "src.world.gen2.Palettes")
      if okPal and Palettes and type(Palettes.spritePalette) == "function" then
        local daytime = "DAY"
        if ow and type(ow.daytime) == "string" then daytime = ow.daytime end
        local colors = Palettes.spritePalette(pals, daytime, record)
        if colors then
          local pid = tonumber(record.paletteId) or 0
          renderer:setObjPalette(colors,
            ("gen2:%s:%d"):format(tostring(daytime), pid))
        end
      end
    end
    if ow and type(ow.applySpritePalette) == "function" then
      pcall(function() ow:applySpritePalette(player) end)
    end
  end
  return true
end

-- Entering a map can rebuild the player, taking the chosen look with it, so
-- the look is re-worn from map.entered rather than watched for.
--
-- It is a named function and not a line inside that listener because this is
-- where the bug was: the listener used to clear the stashed original first,
-- and since the overworld usually hands back the *same* player object, what
-- applyLook then stashed was the mod's own renderer. One door and the real
-- trainer was gone. applyLook re-reads the original only when the entity
-- really changed, so the re-wear is safe now -- and the suite can say so.
--
-- The gate is "already wearing one, in a game and meant to be, or standing
-- on a choice". The middle clause keeps a look that failed to apply at
-- connect time retrying on the next map, which is what the transport check
-- here used to do alone. The last one is how an offline save gets dressed at
-- all: nothing is worn yet and no transport will ever open, but the choice
-- was made long ago and the first map is the first moment there is a player
-- object to put it on.
function M.refreshLook()
  if lookOwner == nil and not transport:isReady()
     and not M.explicitChoice() then
    return false
  end
  return M.applyLook(ctx.game)
end

function M.restoreLook()
  -- Gen 3: the cart's own look back through the same seam that took it off
  -- (applyLook3), and only when this file put one on -- a player who never
  -- wore anything has nothing to hand back.
  if lookOwner == GEN3_LOOK then
    pcall(Cast.restoreLook3)
    originalLook, originalBike, lookOwner = nil, nil, nil
    return
  end
  -- Only onto the entity the original was taken from: a player rebuilt
  -- since then is already wearing its own sheet, and writing a stale
  -- renderer over it would be this same bug pointing the other way.
  if lookOwner and originalLook ~= nil and playerEntity() == lookOwner then
    lookOwner.sprite = originalLook
    -- The bicycle goes back in the same breath, and unconditionally: nil is
    -- a legitimate original here (a boot with no bike sheet), so gating this
    -- on it the way the walking sheet is gated would leave the mod's bicycle
    -- under a restored trainer.
    lookOwner.bikeSprite = originalBike
  end
  originalLook, originalBike, lookOwner = nil, nil, nil
end

-- Put the player in whatever their standing choice says they are.
--
-- The one place that policy lives, so every path that could change the
-- answer -- leaving a game, picking a character, another save taking over --
-- asks the same question instead of each deciding for itself. Named, and
-- not a line inside the callers, because the rule is the interesting part
-- and the suite has to be able to state it.
--
-- The rule: a choice outlives the session that first wore it. Leaving used
-- to hand every player their trainer back, which meant a character chosen in
-- the creator existed only while connected -- you could not see your own
-- character in your own game. Now only a player with no choice at all is
-- undressed, and for them this is exactly the restore it replaced.
--
-- Answers true when a chosen look is on the player afterwards.
function M.syncLook()
  if not M.explicitChoice() then
    M.restoreLook()
    return false
  end
  return M.applyLook(ctx.game)
end

-- The character you are wearing right now, or nil.
--
-- Not the same question as M.spriteChoice(): the choice is what you picked
-- and keeps its answer forever, while this is only true between applyLook
-- and restoreLook -- that is, whenever a look is actually installed on the
-- player, which now includes a single-player game nobody ever connected in.
-- The battle and trainer-card pics below hang off *this* one, so a save
-- whose player never chose a character still draws exactly what vanilla
-- draws, and one that did carries the character everywhere the pics go.
function M.wornLook()
  if lookOwner == nil then return nil end
  return M.spriteChoice()
end

-- ------- connect / disconnect

-- What a refused dial says, and to whom.
--
-- Ordinarily the player, in a box, exactly as before. During an auto-join the
-- sentence is kept instead, so autoJoinFailed below can put it under a line
-- that says which server this was and that nobody asked for it -- one box
-- rather than two, and one that makes sense to a player who has just pressed
-- CONTINUE and pressed nothing since.
local function connectSay(text)
  if autoJoin.quiet then
    autoJoin.message = text
    return
  end
  ui:say(text)
end

-- Why this boot may not dial an official hub, in words the player can act on.
--
-- Keyed by the generation the refused row is *for* (its gens[1]), so every
-- official names its own carts -- the old two-way branch described anything
-- that was not the Gen 1 row as "Gen 2 only", which a Gen 3 row would have
-- inherited.  The Gen 1 and Gen 2 sentences are the ones those boots have
-- always read.
--
-- If a Gen 3 build has no `gens = { 3 }` row configured, naming another
-- generation's carts is no help, so it falls back to telling the player to
-- join by address. With `RSE MMO OFFICIAL` configured in FEATURED_SERVERS,
-- Config.featuredServerAllowed(3) is true and this falls through to the
-- by-generation sentence on its own.
local OFFICIAL_ONLY = {
  [1] = "Official server is\nGen 1 only.\nPlay Red, Blue\nor Yellow.",
  [2] = "Official server is\nGen 2 only.\nPlay Gold, Silver\nor Crystal.",
  [3] = "Official server is\nGen 3 only.\nPlay FireRed,\nLeafGreen or\nEmerald.",
}

local function officialRefusal(generation, want)
  if generation == 3 and not Config.featuredServerAllowed(3) then
    return "There is no official\nGen 3 server yet.\nJoin a Gen 3 hub\nby its address."
  end
  return OFFICIAL_ONLY[want] or OFFICIAL_ONLY[1]
end

-- The auto-join dial is over, one way or another.
--
-- Called from the success path and from every refusal, and by M.leave, so
-- `dialling` can never outlive the connection it describes -- a stale one
-- would put "Couldn't auto-join" in front of a failure the player caused
-- themselves an hour later.
local function autoJoinSettled()
  autoJoin.dialling, autoJoin.name = false, nil
  autoJoin.quiet, autoJoin.message = false, nil
end

-- The one dismissible box the whole feature can produce.
--
-- Everything a hub can refuse a connection with funnels here -- an address
-- that will not dial, a socket that will not open, a challenge we have no
-- code for, an mmo.error, a hang-up mid-handshake -- because the player did
-- not ask for any of it and the only useful thing to tell them is which
-- server it was and what it said. The remediation goes to the log beside it,
-- which is where a sentence too long for a text box belongs.
local function autoJoinFailed(reason)
  local name = autoJoin.name
  autoJoinSettled()
  mod.log:warn("auto-join to %s failed (%s) -- open START > MMO > SERVERS and "
    .. "either fix that row's address and join code or turn its AUTOJOIN row "
    .. "off", tostring(name or "the saved server"),
    tostring(reason or "no reason given"))
  local text = ("Couldn't auto-join\n%s."):format(name or "that server")
  local why = reason and tostring(reason) or nil
  if why and why ~= "" then text = text .. "\n" .. why end
  ui:say(text)
end

-- connect(game) / connect(game, address), and the colon form of both.
--
-- `address` is optional and is dialled *without* being stored -- see the
-- comment on `address` below for why that distinction exists at all. The
-- argument shuffle is arg1's, done by hand because there are two values to
-- shift rather than one.
function M.connect(a, b, c)
  local game, wanted
  if a == M then game, wanted = b, c else game, wanted = a, b end
  game = game or ctx.game
  if not game then return false end
  -- Any dial the player asked for cancels whatever the auto-join was in the
  -- middle of: it is the same transport, so a connection that is theirs must
  -- not be reported as this feature's when it goes wrong.
  if not autoJoin.quiet then autoJoinSettled() end
  if transport:isOpen() or M.isHosting() then
    connectSay("You're already in\na game.")
    return false
  end

  -- Dial *this* address, without adopting it.
  --
  -- The stored one is the default and stays the default: every caller that
  -- has always dialled "wherever JOIN GAME points" passes nothing and gets
  -- exactly that, and the two menu paths that pick a hub deliberately write
  -- it first (setJoinAddress) because choosing a row *is* the player saying
  -- where they join from now on.
  --
  -- What needs the other answer is the dial nobody pressed: auto-join runs
  -- unattended on every entry into a game, and writing its row through would
  -- silently replace whatever the player last typed into JOIN GAME with a
  -- hub they never chose as their default.
  local address = withPort(wanted) or M.joinAddress()
  -- Official hubs are generation-locked. Refuse here (not only by hiding
  -- the SERVERS row) so a typed / options JOIN to the other generation's
  -- official gets a clear sentence instead of a generation mismatch from
  -- the hub.
  local generation = Gen.generation(game)
  if Servers.isFeaturedAddress(address)
      and not Config.featuredServerAllowed(generation, address) then
    local spec = Config.featuredServer(address)
    local want = spec and spec.gens and spec.gens[1] or 1
    connectSay(officialRefusal(generation, want))
    return false
  end

  local ok, err = transport:connect(address)
  if not ok then
    connectSay(tostring(err or "Couldn't connect."))
    return false
  end

  dialled, authSent = address, false
  M.sendHello(game)
  M.applyLook(game)
  return true
end

-- The dial nobody pressed.
--
-- Runs off the fixed step rather than off the save event that armed it,
-- because "entered the game" is not a thing an event can prove: save.loaded
-- lands while the world is still being built (M.applyLook above says the same
-- about the same moment), and NEW GAME fires save.created before Oak has
-- finished asking who you are. World.current() answering is the proof --
-- there is an overworld and this player is standing in it -- and it costs one
-- field read on the ticks between a save landing and a world coming up.
--
-- Spent whatever happens, including when there is nothing to do: the flag
-- means "a world was entered and the dial has not been considered yet", so
-- leaving it set after a decision would re-dial on the next map, and after a
-- LEAVE it would drag the player back into the game they just walked out of.
--
-- CONNECT's own pre-flight is deliberately not repeated here beyond the two
-- that decide whether to try at all -- M.connect refuses an open transport
-- and a boot dialling the other generation's official hub, and its sentences
-- are the ones the box ends up carrying.
local function tryAutoJoin(game)
  if not World.current() then return end
  autoJoin.armed = false
  -- Already somewhere: a player who hosted or joined between the save landing
  -- and their feet hitting the ground has answered this question themselves.
  if transport:isOpen() or M.isHosting() then return end

  local entry, armed
  local ok, why = pcall(function()
    entry = servers:autoJoinEntry(game)
    armed = servers:autoJoinKey()
  end)
  if not ok then
    mod.log:warn("could not read the auto-join server (%s) -- nothing was "
      .. "dialled; set it again under START > MMO > SERVERS", tostring(why))
    return
  end
  if not entry then
    -- Armed, but at a row this boot cannot resolve: the other generation's
    -- official, which the menu hides and menuGet refuses for the same reason
    -- M.connect would refuse the dial. Doing nothing is the right answer --
    -- there is nothing to reach -- but doing it *silently* leaves a player
    -- who set this on Red wondering why Gold never connects, with nothing
    -- in the log to find. No box: nobody pressed anything, and this is a
    -- standing condition rather than a failure of this launch.
    if armed then
      mod.log:warn("auto-join is set to %s, which this game cannot reach -- "
        .. "that official server is for a different generation; point "
        .. "AUTOJOIN at another row under START > MMO > SERVERS",
        tostring(armed))
    end
    return
  end

  autoJoin.name = entry.name
  -- Normalised but deliberately NOT stored: the port has to be filled in
  -- before the join code is filed, because the code is keyed on exactly the
  -- string the transport dials. What the SERVERS menu's CONNECT does here
  -- instead is setJoinAddress -- adopting the row as the standing JOIN GAME
  -- target -- which is right for a row the player just chose and wrong for a
  -- dial that happens by itself on every entry into a game.
  local target = withPort(entry.address)
  if not target then
    return autoJoinFailed("That address is\nno good.")
  end
  if entry.code then M.setJoinCode(target, entry.code) end

  autoJoin.quiet, autoJoin.message = true, nil
  local dialledOk = M.connect(game, target)
  autoJoin.quiet = false
  if not dialledOk then
    local said = autoJoin.message
    autoJoin.message = nil
    return autoJoinFailed(said)
  end
  -- The socket is open and the hello is away. Everything that can still go
  -- wrong -- a challenge with no code, an mmo.error, a hang-up -- is a
  -- message away, so the flag stays up until the welcome lands.
  autoJoin.dialling = true
end

-- ------- hosting
--
-- Start a listener, then join it as an ordinary player over loopback. From
-- the moment the local net is attached, nothing downstream knows or cares
-- that this copy of the game is also the server: the host walks around,
-- chats, trades and battles through exactly the same client code a joining
-- player runs.
function M.host(a, b)
  local game = arg1(a, b) or ctx.game
  if not game then return false end
  if transport:isOpen() or M.isHosting() then
    ui:say("You're already in\na game.")
    return false
  end

  local limit = M.maxPlayers()
  -- The code goes in at start, so the hub is locked from its first accept
  -- rather than from whenever the host got round to it. HostServer refuses
  -- to open the port at all on a code that is missing or unusable, which is
  -- the right answer -- a game the host believes is locked and is not would
  -- be worse than one that did not start -- so its sentence is read out on
  -- screen like any other refusal rather than failing silently. The host
  -- screen mints a code before START is reachable, so a player only meets
  -- that sentence when the entropy pool could not produce one.
  -- HostServer locks the hub from Gen.generation(game); pass the live boot
  -- so Gold cannot bind a Gen 1 hub and refuse its own hello.
  ctx.game = game
  local ok, err = server:start(Config.DEFAULT_PORT, limit, M.hostJoinCode(), game)
  if not ok then
    ui:say(tostring(err or "Couldn't start hosting."))
    return false
  end

  local net, netErr = server:localNet()
  if not net then
    server:stop()
    ui:say(tostring(netErr or "Couldn't join your own game."))
    return false
  end

  transport:attach(net)
  dialled, authSent = nil, false
  M.sendHello(game)
  M.applyLook(game)
  return true
end

function M.stopHosting()
  if not M.isHosting() then return false end
  -- tear the local client down first, so the host leaves its own roster
  -- cleanly before the hub tells everyone else the game is over
  M.disconnect()
  connectedAnnounced = false
  server:stop("The host ended the game.")
  return true
end

-- The one hello, used by both paths -- a host and a joiner introduce
-- themselves identically, because to the hub they are the same thing.
function M.sendHello(game)
  local current = World.current()
  -- Read once and used twice on purpose: the ticket is filed under the name
  -- it was minted for, so the name claimed and the name the ticket is looked
  -- up by have to be the same string, not two calls that could disagree.
  local name = M.playerName(game)
  -- Read once and sent once, for the same reason the name above is: this is
  -- also the value spriteAcked starts at, and seeding it from a second call
  -- would be seeding it with an answer we did not actually send.
  --
  -- The hub stores what hello says and broadcasts nothing back for it, so
  -- this is the one write to spriteAcked that is not the hub's own word --
  -- and it is the hub's state all the same, because storing it is all the
  -- hub does with it. Without the seed the reconcile below would open every
  -- session by re-pushing a character the hub already has.
  local sprite = M.spriteChoice()
  spriteAcked, spriteClock = sprite, 0
  local generation = Gen.generation(game)
  transport:send(Wire.HELLO, {
    proto = Config.PROTOCOL,
    -- Hub generation lock (PROTOCOL 20; 3 from PROTOCOL 30). 1 = Red/Blue/
    -- Yellow, 2 = Gold/Silver/Crystal, 3 = FireRed/LeafGreen/Emerald.
    generation = generation,
    -- The cart (PROTOCOL 30): "firered", "leafgreen" or "emerald".  One Gen 3
    -- hub seats all three, and their overworld graphics share no player name
    -- -- FireRed's hero is OBJ_EVENT_GFX_RED_NORMAL, Emerald has no such
    -- graphic -- so everyone else's copy reads our `sprite` against the cart
    -- it came from (Gen3.viewerGfxFor, contract C3). Gen 2 also names its cart
    -- so the referee can distinguish Crystal's damage rules from Gold/Silver.
    -- Gen 1 keeps its existing hello.
    version = generation >= 2 and Gen.version(game) or nil,
    name = name,
    -- Persistent identity (PROTOCOL 16). Hub uses this as client.id and the
    -- rank-board key. Minted once per install; survives CONTINUE via file.
    playerId = M.playerId(),
    sprite = sprite,
    profile = M.profile(game),
    map = current and current.mapId,
    x = current and current.x,
    y = current and current.y,
    facing = current and current.facing,
  })
end

function M.disconnect()
  -- Not a plain restore any more: the character belongs to the player, not
  -- to the session, so every way out of a game -- walking out, stopping a
  -- host, or the tick funnelling a dropped transport through here -- leaves
  -- it on. A player who never chose one still gets their trainer back,
  -- because for them syncLook *is* the restore.
  M.syncLook()
  sessions:endSession(nil)
  party:reset()
  -- The list itself is on disk and stays there; what goes is the *open*
  -- bucket, because which list is open is a fact about one connection. Leaving
  -- it open offline would let a stale prompt answer to a hub that is no longer
  -- listening, and would leave FRIENDS drawing one hub's people while the
  -- player is on their way to another.
  friends:reset()
  coop:reset()
  ctx.avatars:clear()
  ctx.roster:reset()
  ctx.chat:clear()
  -- With the scrollback, and for the same reason: every toast this session
  -- put up is news about a hub this copy is no longer on, so leaving one
  -- floating over a single-player game would be the mod narrating a world
  -- that is gone.
  toast:clear()
  transport:close()
  lastSent =
    { map = nil, x = nil, y = nil, facing = nil, busy = nil, fast = nil }
  -- Cleared for the same reason lastSent is: what a hub is holding for us is
  -- a fact about one connection. Carrying it across would have the next
  -- session's reconcile weigh the choice against a hub that never heard it --
  -- silent when it should push, if the two happened to agree. The next hello
  -- seeds it again, so nil is only ever read while offline, where the tick
  -- that would read it does not run.
  spriteAcked, spriteClock = nil, 0
  -- Cleared with the rest of it, because "the last step was a fast one" is
  -- only true of a session: a player who sprinted or cycled, left, and
  -- rejoined standing still would otherwise advertise fast=true in their
  -- hello and go on doing so until they took a step to clear it.
  M.fastNow = false
  dialled, authSent = nil, false
  -- A rating belongs to the hub that keeps it, so leaving takes it off the
  -- screen rather than leaving a stale number on your own card in
  -- single-player.
  myPoints, ranking = Config.RANK_START, {}
  rankingAsked, rankingSeen = false, false
  rankedHere = true
  -- Cleared with the rating, and for a sharper reason: being an operator is
  -- a fact about one connection's credential, so carrying it out of that
  -- connection would let a code used once quietly grant powers on the next
  -- hub -- or in single-player -- until something happened to overwrite it.
  myAdmin = false
end

-- Leaving covers both shapes so callers never have to ask which they are:
-- a host stops the game for everyone, a guest just walks out.
function M.leave()
  -- Walking out is an answer to the auto-join too: the dial it describes is
  -- the one being torn down, and a flag left standing would flavour the next
  -- unrelated failure as this feature's. The *setting* is untouched -- it is
  -- about the next time a world comes up, not about this session.
  autoJoinSettled()
  if M.isHosting() then return M.stopHosting() end
  M.disconnect()
  connectedAnnounced = false
  return true
end

-- Another save has taken over the world.
--
-- Reached from save.loaded and save.created both, which is what makes this
-- the place every per-playthrough reset belongs: a fresh file arrives here
-- and nowhere else, so anything wired to one event alone silently skips NEW
-- GAME.
--
-- Four steps, and the order is the whole of it. A solo battle is refereeing
-- a party that has just stopped existing, so it is dropped before anything
-- else runs. The session belongs to the world that is going away, so it
-- comes down next. The stashed original
-- belongs to *that* world's player entity, so it is dropped rather than
-- carried across -- restoreLook writes back only onto the entity it was
-- taken from, which makes a torn-down world a no-op and clears the stale
-- stash either way. Only then does the freshly loaded save get to say who it
-- is, which may be a different character, or nobody.
--
-- applyLook can come up empty here, because the new world often does not
-- exist yet when the event lands. That is not a failure worth reporting:
-- refreshLook wears the choice on the first map.entered instead.
function M.saveLoaded()
  -- A solo battle in flight does not survive the file changing underneath
  -- it, and is dropped rather than allowed to try.
  --
  -- Loading (F2, or CONTINUE from the title) is a hard SaveData.load plus a
  -- restore, and NEW GAME builds a save from nothing: either way the party
  -- this fight opened against stops being the party the game is playing.
  -- What the fight still owes that party is HP, PP and status, and writing a
  -- lost playthrough's damage onto a freshly loaded -- or freshly created --
  -- one is the kind of corruption nobody would ever trace back to a battle.
  -- SoloBattle does hold the save table it opened against and refuses to
  -- write across it, but refusing to write is only half an answer -- the
  -- screen would still be up, refereeing a fight about monsters that no
  -- longer exist. reset() ends it and puts the engine's own battle back.
  --
  -- pcall'd for the reason every reset on this path is: tearing a fight down
  -- must never be the thing that takes the save path with it.
  --
  -- Ahead of everything below and outside everything any of it gates on:
  -- this is true of a single-player copy that never saw a hub, which is
  -- exactly the copy most likely to be in one of these fights.
  pcall(solo.reset, solo)
  ctx.soloTip:reset()
  -- Gen 3: what a finished divert still owed the field it was fought on (a
  -- trainer script's resume, a whiteout's warp) is dropped with the file it
  -- was owed to -- a Gen 3 CONTINUE raises this *after* the new map is up, and
  -- the queue would otherwise run the old save's steps in it. The session
  -- check inside the queue says the same for a return to the title, which
  -- raises no event; this is the prompt answer. (Any stand-in co-op still
  -- holds is let go by the leave below, and does nothing to a save it was not
  -- met in -- CoopField's Stand:fightAlone.)
  if Gen3.active() then pcall(CoopField.resetDeferred3) end
  M.leave()
  M.restoreLook()
  M.syncLook()
  -- A world is taking over, which is the one thing "entered the game" can
  -- mean: CONTINUE and NEW GAME both arrive here, and nothing else does. The
  -- dial itself waits for the tick that finds the player standing in it --
  -- see tryAutoJoin for why the event is too early to act on.
  --
  -- After M.leave above, deliberately: leaving is what clears the last
  -- session's flag, and arming before it would be armed and then spent on a
  -- teardown that has nothing to do with this save.
  autoJoin.armed = true
  -- "Once per session" for the unranked explanation meant once per
  -- *process*, so a player who loaded a different save was never told why a
  -- co-op trainer win paid nothing -- which is precisely the player who has
  -- not heard it. Reset with the save -- and a fresh file counts: NEW GAME
  -- routes through here too, and its player has heard nothing at all.
  CoopBattle.saidUnranked = nil
  -- The same mistake, on state that costs more than a missing sentence.
  --
  -- Both of these cache something the mod sandbox made per playthrough, in an
  -- object that lives as long as the process. Left alone, the game the player
  -- just opened would show the previous one's hub list and write it back into
  -- its store, and could be handed the previous one's player id -- which is
  -- what a hub seats them under and what a rank board files their history
  -- against. Each holds the argument in full; both belong here because here is
  -- where the engine says the save underneath us changed.
  servers:reset()
  M.resetPlayerIdCache()
end

-- ------- outgoing chat

function M.say(a, b, c, d)
  local scope, text, to
  if a == M then scope, text, to = b, c, d else scope, text, to = a, b, c end
  if not transport:isReady() then return false end
  if not Wire.SCOPES[scope] then return false end
  -- The hub drops a party line from somebody with no party, which is right
  -- -- but the local echo below would still put it in the scrollback, so the
  -- player would watch their own message land and assume it went somewhere.
  if scope == "party" and not party:has() then
    ui:say("You're not in\na party.")
    return false
  end

  local clean = Wire.text(text, Config.MESSAGE_MAX)
  if not clean then
    ui:say("Nothing to say.")
    return false
  end

  transport:send(Wire.CHAT, { scope = scope, to = to, text = clean })

  -- Echoed locally rather than waiting for the hub to reflect it back: the
  -- player should see their own line the instant they send it, and the hub
  -- does not echo (which would double every message).
  local name = M.playerName(ctx.game)
  ctx.chat:push({
    name = name,
    scope = scope,
    text = clean,
    outgoing = true,
  })
  -- The same line in the corner, in the same breath and for the same reason:
  -- the scrollback is behind a menu, so a message that appears nowhere until
  -- somebody answers it reads as one that was never sent.  Your own name on
  -- your own toast, rather than a bare line, so that a conversation reads as
  -- a conversation on the one surface both halves of it appear on.
  toast:push(Toast.chatLine(name, clean))
  return true
end

-- ------- running

-- One-shot latch for the failure warn below, in the shape Avatars uses for
-- an unknown sprite.  A step's speed is asked for several times a second,
-- and everything that can make runSpeed throw -- an options table that no
-- longer answers, a moveCtx of an unexpected shape -- is a standing
-- condition rather than a blip, so an unlatched warn would say the same
-- sentence a few times a second for as long as the game is open.  Once is
-- the whole message; the fallback below keeps working either way.
local runSpeedWarned = false

-- What a step should cost in frames, and whether that is a sprint.
--
-- Declared out here rather than inside the wrap so the hot path can pcall it
-- by name and allocate nothing per step. The arithmetic is deliberately
-- relative: the engine hands us this game's walk speed, and dividing it is
-- the only way that stays true on a data pack that says a tile is not 16
-- frames. `frames` is frames-per-tile, so lower is faster.
--
-- Everything that is not a plain on-foot step falls through untouched. The
-- bike is excluded because it is already this fast and because held B is
-- taken there -- it is Cycling Road's brake -- and surfing because a sprint
-- across water is not a thing any of these games has.
--
-- "Untouched" is about the *speed*, not about the wire: a bike step still
-- goes out as a fast one, because it is one. The wrap below is what ORs the
-- two together, so this function stays the one answer to "how long does this
-- step take" and never has to say why.
local function runSpeed(frames, moveCtx)
  if mod.options:get("run") == false then return frames, false end
  if type(frames) ~= "number" then return frames, false end
  if not moveCtx or moveCtx.onBike or moveCtx.surfing then return frames, false end
  local input = moveCtx.input
  if not (input and input.isDown and input:isDown("b")) then
    return frames, false
  end
  return math.max(1, math.floor(frames / Config.RUN_DIVISOR)), true
end

-- ------- running, on a Gen 3 boot
--
-- movement.speed never fires on Gen 3, and there is nothing for it to do
-- there: FireRed, LeafGreen and Emerald have running shoes and a bike of
-- their own, so the cart already decides the pace.  What the wire still needs
-- is the *flag* -- remote avatars take 8 frames a tile on a fast step
-- (Config.FAST_STEP_FRAMES) and 16 otherwise -- so it is read off the step
-- the game3 player module is taking instead of written by a wrap.
--
-- The module's fields (src/core/game3/player.lua beginStep): `running` is
-- set for a run and for a FireRed bike step (Emerald's bikeStep clears it),
-- `biking` for the whole ride on either cart, `stepFrames` is this step's
-- length (16 walk, 8 run, 4 bike, 32 a ledge).
-- `running` is cleared the moment the step lands, before world.stepped is
-- raised, so the flag can only be read *during* a step -- which is why this
-- samples on the fixed step while `moving` is true rather than on the event.
--
-- Answers nil while no step is under way, so the last step's pace stands --
-- the same "the last step, not the button" rule the Gen 1 wrap keeps.  A
-- ledge hop and a surf mount / dismount are neither fast nor worth a pace
-- change (the 32-frame jump is the engine's, and an avatar replaying it as a
-- walk is the honest approximation); surfing is a 16-frame step like
-- walking, exactly as on Gen 1.
local GEN3_WALK_FRAMES = 16

function M.gen3StepPace(player)
  if type(player) ~= "table" or player.moving ~= true then return nil end
  if player.jumping or player.surfHopping or player.dismounting then return false end
  if player.surfing then return false end
  if player.biking == true or player.running == true then return true end
  local frames = tonumber(player.stepFrames)
  return frames ~= nil and frames < GEN3_WALK_FRAMES
end

local function sampleGen3Pace()
  if not Gen3.inField() then return end
  local fast = M.gen3StepPace(Gen3.engine("src.core.game3.player"))
  if fast ~= nil then M.fastNow = fast end
end
-- For the suite, which drives it against the engine's own player module.
M.sampleGen3Pace = sampleGen3Pace

-- ------- presence

local function presenceChanged(current, busy, fast)
  local mapId = current and current.mapId
  local x = current and current.x
  local y = current and current.y
  local facing = current and current.facing
  return lastSent.map ~= mapId or lastSent.x ~= x or lastSent.y ~= y
    or lastSent.facing ~= facing or lastSent.busy ~= busy
    -- Compared like the rest of them, defensively rather than because a
    -- known path needs it.  Every write to fastNow happens outside this
    -- function, in the movement.speed wrap, and that wrap only runs for a
    -- step the engine has committed -- a turn on the spot and a step into a
    -- wall are answered "turned"/"blocked" before the speed is ever asked
    -- for, so neither can flip the flag.  A committed step changes the cell
    -- too, so today the checks above would carry it; the field is compared
    -- anyway so that a future writer of fastNow cannot silently strand a
    -- pace change until the next move.
    or lastSent.fast ~= fast
end

local function pushPresence(force)
  if not transport:isReady() then return end
  local current = World.current()
  -- Everything that would make an invite bounce, not just a hub session.
  --
  -- This used to be `sessions:isBusy()`, which knows about trades and 1v1s
  -- and nothing else -- so a player in an ordinary wild or trainer fight was
  -- published to every roster in the game as free to ask, and their client
  -- refused the invite that arrived a second later. The roster row is the
  -- only thing an asker has to go on; it now answers the same question the
  -- refusal does. See Sessions:busyReason.
  local busy = sessions:busyReason(ctx.game) ~= nil
  local fast = M.fastNow and true or false
  if not force and not presenceChanged(current, busy, fast) then return end

  lastSent = {
    map = current and current.mapId,
    x = current and current.x,
    y = current and current.y,
    facing = current and current.facing,
    busy = busy,
    fast = fast,
  }
  transport:send(Wire.MOVE, {
    map = lastSent.map,
    x = lastSent.x,
    y = lastSent.y,
    facing = lastSent.facing,
    busy = busy,
    fast = fast,
  })
end

-- ------- inbound dispatch

local handlers = {}

-- The hub wants a join code before it will let anyone in.
--
-- It sends a nonce; the answer is an HMAC of that nonce keyed by the code,
-- so the code itself never crosses the wire -- a capture cannot be replayed
-- (the nonce is single-use) and cannot be turned back into the code. The
-- exact contract is mirrored by server/lib/auth.js: key is the normalised
-- code as ASCII, message is the nonce as its lowercase-hex *string*, and a
-- drift in either reaches the player as nothing but "wrong join code".
--
-- Every hub this mod ships now requires a code, and the join flow asks for
-- one before it dials, so in the ordinary case this arrives with an answer
-- already in hand and the player never sees it. What it still handles is
-- the case that made it: a stored code that is absent or wrong, and a
-- third-party hub that runs without one and never sends this at all.
handlers[Wire.CHALLENGE] = function(game, msg)
  -- the hub is a stranger's process like every other peer, so its framing
  -- is checked exactly as hard as a player's
  local nonce = Wire.hex(msg.nonce, Config.NONCE_HEX)
  if not nonce then
    mod.log:warn("the hub sent a challenge we cannot read; ignoring it -- if "
      .. "joining keeps failing, the hub is running a different build")
    return
  end

  local address = dialled
  local code = M.joinCode(address)
  if not code then
    -- Nothing to answer with. Hang up first: a hub gives the whole handshake
    -- ten seconds (Config.HANDSHAKE_TIMEOUT), measured from when the socket
    -- landed and not extended for the challenge -- both hosting paths, the
    -- one in src/Hub.lua and the one in server/lib/limits.js, hold to that
    -- same budget. Some of it is already spent by the time this arrives, and
    -- even six characters on a d-pad is not reliably under what is left, so
    -- holding the socket open only buys the player a connection that dies
    -- behind the screen they are still typing on.
    M.disconnect()
    -- An auto-join is told, not asked. The code grid is the right answer for
    -- a player who just pressed CONNECT and is standing in front of the
    -- screen; dropping it in front of somebody who pressed CONTINUE and got
    -- a world is a demand for six characters they did not come here to type.
    -- The row is theirs to fix under SERVERS, and the box says so.
    if autoJoin.dialling then
      return autoJoinFailed("It needs a join\ncode.")
    end
    ui:say("This game needs a\njoin code.", function()
      M.askJoinCode(game, address, address ~= nil)
    end)
    return
  end

  local response, why = Sha256.hmacHex(code, nonce)
  if not response then
    -- `why` names the argument, never its value: the code does not go to the
    -- log, here or anywhere else
    mod.log:warn("could not answer the hub's challenge (%s) -- re-enter the "
      .. "code from START > MMO > JOIN GAME", tostring(why))
    M.disconnect()
    if autoJoin.dialling then
      return autoJoinFailed("Couldn't answer\nits join code.")
    end
    ui:say("Couldn't answer\nthis game's code.")
    return
  end

  authSent = true
  transport:send(Wire.AUTH, { response = response })
end

handlers[Wire.WELCOME] = function(game, msg)
  local id = Wire.id(msg.id)
  if not id then
    transport:fail("the hub sent a malformed welcome")
    return
  end
  ctx.roster:reset()
  ctx.roster:setSelf(id)
  -- A party never survives a connection, so it starts empty -- but the party
  -- has to be told which id is ours, because it is the one list that
  -- includes us and the roster deliberately does not.
  party:reset()
  party:setSelf(id)
  coop:reset()
  -- Which friends list this session is about. It is filed under the hub and
  -- the trainer name we joined as -- the same two halves the rank ticket is,
  -- and for the same reason: a name is what a friendship is keyed on, and one
  -- hub's ANN is not another's. Opened here rather than at connect because
  -- until the welcome lands there is no proof this hub let us in at all, and a
  -- list opened against a hub that refused us is a list nothing would ever
  -- write to.
  --
  -- Before the hub's own held friend traffic can arrive, which it does
  -- immediately after this welcome: Friends.onAsk refuses an ask with no list
  -- open, so opening it late would silently drop the very asks that were held
  -- for this player while they were away.
  friends:setHub(dialled, M.playerName(game))
  -- your own rating, which cannot come from the roster: it has no entry for
  -- you, by design
  myPoints = Wire.points(msg.points)
  ranking, rankingAsked, rankingSeen = {}, false, false
  -- Absent means an older hub that does not score at all, which is not the
  -- same as being refused a name; treat silence as ranked and let the empty
  -- leaderboard speak for itself. PROTOCOL 16 hubs always send ranked=true.
  rankedHere = msg.ranked ~= false
  -- Kept exactly as sent and compared rather than coerced: only a literal
  -- true is an operator. Absent -- an older hub, or a plain player code --
  -- is false, and so is anything else that arrives in the field.
  myAdmin = msg.admin == true
  for _, raw in ipairs(msg.players or {}) do
    ctx.roster:put(Wire.presence(raw))
  end
  transport:markReady()
  -- The auto-join, if this was one, is over and it worked: nothing after this
  -- point is a failure of it, and the player is told they are connected by
  -- the same toast every other arrival gets.
  autoJoinSettled()
  pushPresence(true)
  -- A mediated fight that survived a brief drop asks the intermediator to
  -- resume: both hubs already honour mmo.battle_reconnect inside the grace.
  sessions:onTransportReady()
  coop:onTransportReady()
  -- Remember the hub, now that it has actually let us in.
  --
  -- Here and not in M.connect, because a dial is not a connection: recording
  -- there would fill the SERVERS list with addresses that refused us, timed
  -- out, or wanted a code we did not have. And after markReady rather than
  -- before, because until then the welcome could still turn out to be
  -- malformed and this connection never happened.
  --
  -- Only a dialled address: hosting has none -- the local net is in-process --
  -- and a row that reconnects you to yourself is not a hub anybody wants
  -- listed.
  --
  -- A code goes on the row only when this connection actually answered a
  -- challenge with one, which is what authSent records. M.joinCode falls back
  -- to the standing JOIN CODE option when a hub has no code of its own, so
  -- recording its answer unconditionally would stamp that option onto every
  -- open hub the player ever joins -- and the row's copy is then pinned under
  -- the per-hub key, where it outranks the option it came from. A hub that
  -- never asked for a code gets nil, and the store leaves entry.code alone on
  -- nil, so a code the player typed themselves still survives.
  --
  -- Wrapped, and the whole point of the wrapping is that this is bookkeeping
  -- on the one path every single connection takes. The store refuses rather
  -- than raises, so nothing here is expected to throw -- but a store this copy
  -- cannot write must never be the reason a player is not in the game they
  -- just joined.
  if dialled then
    local kept, why = pcall(function()
      servers:record(dialled, authSent and M.joinCode(dialled) or nil)
    end)
    if not kept then
      mod.log:warn("could not add %s to the server list (%s) -- it will not "
        .. "appear under START > MMO > SERVERS; rejoin it with JOIN GAME",
        tostring(dialled), tostring(why))
    end
  end
  -- The hub gets the first word: its message of the day goes into the
  -- scrollback above the connection's own status line, so the first thing
  -- read on arrival is what the operator wrote rather than a count.
  --
  -- Pushed with no `from` on purpose: the hub is not a player.  It stands on
  -- no map, owns no avatar and has no roster row, so anything that draws
  -- against a sender id has nobody to draw it against, and the honest place
  -- for what it says is the log.  A hub with nothing to say, or one too old
  -- to have the field at all, sends nothing and this does nothing.
  local motd = Wire.text(msg.motd, Config.MOTD_MAX)
  if motd and motd ~= "" then
    ctx.chat:push({ name = "HUB", scope = "global", text = motd })
  end
  -- Deliberately not a text box. ui:say pushes a modal that sits over the
  -- world until someone presses A, and a routine status line is not worth
  -- interrupting play for -- the first real run left "Connected." covering
  -- the bottom third of the screen for the whole session. Toast + HUB
  -- scrollback below are the replacement; the player count is already on
  -- the MMO menu's PLAYERS row. Errors still get a box; this does not.
  if not connectedAnnounced then
    local line = Toast.connectedLine()
    toast:push(line)
    ctx.chat:push({ name = "HUB", scope = "global", text = line })
    connectedAnnounced = true
  end
  mod.log:info("connected -- %d other player(s) on", ctx.roster.count)
end

-- Somebody arrived.  Announced in the corner as well as recorded, because
-- "who else is here" is otherwise a menu the player has to think to open --
-- and the moment a friend walks in is precisely the moment nobody is looking
-- at a menu.
--
-- The roster's own answer decides it rather than a second check of our own:
-- Roster:put drops our own presence, so a welcome echo of ourselves is not
-- somebody arriving and is not announced as one.
handlers[Wire.JOIN] = function(_, msg)
  local presence = Wire.presence(msg.player)
  if not presence then return end
  if not ctx.roster:put(presence) then return end
  -- Same sentence for everybody, and the blue is the whole difference: on a
  -- busy hub the corner is a stream of names, and "was that anybody I know" is
  -- the one question worth answering there without being read.
  toast:push(Toast.joinLine(presence.name),
             Toast.joinColor(friends:isFriend(presence.name)))
end

handlers[Wire.PART] = function(_, msg)
  local id = Wire.id(msg.id)
  if not id then return end
  -- Removed first and read from what came back, because the name only exists
  -- while the row does: an id on its own is not a sentence anybody can read,
  -- and asking the roster after the row is gone would answer nil every time.
  -- A player nobody had a row for -- one who left before their join was
  -- processed, or our own id, which the roster never stores -- simply is not
  -- announced, rather than being announced as somebody with no name.
  local gone = ctx.roster:remove(id)
  if gone then toast:push(Toast.partLine(gone.name)) end
  ctx.avatars:despawn(id)
  -- An invite in flight to somebody who just left will never be answered,
  -- and a client that kept waiting for that answer could never invite
  -- anybody again.
  party:onPeerGone(id)
  -- Same shape, one feature along: an offer from somebody who is gone can
  -- never be joined, and a four-way ask is short a player.
  coop:onPeerGone(id)
  -- And the same again for a trade/battle ask: without this the asker stays
  -- busy forever after the person they asked disconnects, because the hub
  -- clears pendingTo in silence and never sends a decline.
  sessions:onPeerGone(id)
end

handlers[Wire.MOVE] = function(_, msg)
  local id = Wire.id(msg.id)
  if not id then return end
  local map = Wire.mapId(msg.map)
  local x, y = Wire.int(msg.x, 0, 4096), Wire.int(msg.y, 0, 4096)
  local facing = Wire.facing(msg.facing)
  ctx.roster:setBusy(id, msg.busy)
  ctx.roster:setParty(id, msg.party)
  -- Coerced here rather than trusted: this is the raw message, and the
  -- roster stores what it is given.  Strict, the way Wire.presence and both
  -- hubs are -- only a literal true is a fast step, so a client sending 0 or
  -- "" is read the same here as it is everywhere else on the wire.
  local fast = msg.fast == true
  if map and x and y then
    ctx.roster:move(id, map, x, y, facing, fast)
  else
    -- no cell: the player is in a battle or a menu, so they leave the world
    -- without leaving the roster
    ctx.roster:move(id, nil, nil, nil, facing, fast)
    ctx.avatars:despawn(id)
  end
end

handlers[Wire.CHAT] = function(_, msg)
  local from = Wire.id(msg.from)
  local name = Wire.name(msg.name)
  local text = Wire.text(msg.text, Config.MESSAGE_MAX)
  local scope = Wire.SCOPES[msg.scope] and msg.scope or nil
  if not (name and text and scope) then return end
  ctx.chat:push({ from = from, name = name, scope = scope, text = text })
  -- ...and in the corner, where it is read without opening anything.  Every
  -- scope, the whisper included -- which is the one a bubble could never
  -- carry, because a bubble is drawn over the sender's head in a world other
  -- people are standing in.  A toast is drawn in this player's own corner and
  -- nowhere else, so a private line stays private.
  toast:push(Toast.chatLine(name, text))
end

handlers[Wire.PARTY_INVITE] = function(game, msg) party:onInvite(game, msg) end
handlers[Wire.PARTY_DECLINE] = function(_, msg) party:onDecline(msg) end
handlers[Wire.PARTY] = function(_, msg) party:onParty(msg) end

-- The party ending takes the co-op state with it, and in that order: an offer
-- outliving the party it was made inside is an offer with nobody left who
-- could accept it.
handlers[Wire.PARTY_END] = function(_, msg)
  party:onEnd(msg)
  coop:onPartyEnd()
end

-- What the person you are travelling with just did in a fight.
--
-- Straight to the corner and nowhere else.  It is news about somebody who is
-- not on this screen -- they are in a battle of their own, which is exactly
-- why their avatar is not standing anywhere to draw it over -- and it is not
-- worth a box: a partner who fights ten trainers on a route would otherwise
-- hand their friend ten modals to dismiss.
--
-- The hub already fanned this to the party and left the fighter out, so
-- arriving at all is the whole of the audience check.  The sanitiser is the
-- gate on the words: an event whose kind this build has never heard of, or
-- one missing the field its sentence needs, draws nothing rather than a line
-- that stops half way.
handlers[Wire.PARTY_EVENT] = function(_, msg)
  local event = Wire.partyEvent(msg)
  if not event then return end
  toast:push(Toast.partyLine(event))
end

-- Friends.  Three types, and the client half of each is one line, because the
-- interesting parts are elsewhere: the hub decides whether an ask may be
-- carried and holds it for somebody who is offline, and Friends decides
-- whether this is a moment to ask a human anything.
handlers[Wire.FRIEND_ASK] = function(game, msg) friends:onAsk(game, msg) end
handlers[Wire.FRIEND_ANSWER] = function(_, msg) friends:onAnswer(msg) end
handlers[Wire.FRIEND_REMOVE] = function(_, msg) friends:onRemoved(msg) end

handlers[Wire.COOP_OFFER] = function(game, msg)
  local current = World.current()
  coop:onOffer(game, msg, current and current.mapId)
end
handlers[Wire.COOP_OFFER_END] = function(_, msg) coop:onOfferEnd(msg) end
handlers[Wire.COOP_JOINED] = function(game, msg) coop:onJoined(game, msg) end
handlers[Wire.COOP_ASK] = function(game, msg) coop:onAsk(game, msg) end
handlers[Wire.COOP_DECLINE] = function(_, msg) coop:onDecline(msg) end
handlers[Wire.COOP_BATTLE] = function(game, msg) coop:onBattle(game, msg) end
-- Battle traffic from one of the other three. Coop keeps the party exchange
-- and hands everything else to the live battle's inbox.
handlers[Wire.COOP_MSG] = function(game, msg) coop:onMessage(game, msg) end

-- A rating moved -- ours or somebody else's.  One message covers both, so a
-- battle's two halves land on every screen in the same frame.
handlers[Wire.RANK] = function(_, msg)
  local id = Wire.id(msg.id)
  if not id then return end
  local points = Wire.points(msg.points)
  if ctx.roster:isSelf(id) then
    myPoints = points
  else
    ctx.roster:setPoints(id, points)
  end
end

-- Somebody changed character in the middle of the game.
--
-- Broadcast with no exception, the way a rating is, so the player it is about
-- hears it too -- and that copy is not a curiosity, it is the acknowledgement.
-- Nothing else on the wire says "the hub took your change": a push that hit
-- the half-second gate is refused in silence, so the one thing that tells the
-- two apart is whether this message came back. The self branch records it and
-- stops there. There is nothing to draw -- our own copy is already wearing
-- the new character, because setSpriteChoice puts it on before it tells the
-- hub -- and nothing to spawn, because our own presence is not in our own
-- roster.
--
-- The refresh is the part that is not optional. An avatar reads its sprite
-- once, when it is spawned, and neither advance nor sync ever looks again --
-- so writing the roster alone would move every screen that draws from the
-- roster and leave the character walking around the overworld as whoever they
-- used to be. Avatars:refresh is a no-op unless that player's avatar is
-- actually up, so a player standing on another map costs nothing here and
-- simply spawns as their new self when they come into view.
handlers[Wire.SPRITE] = function(_, msg)
  local id = Wire.id(msg.id)
  if not id then return end
  -- an identifier, so the identifier sanitiser -- Wire.text would eat the
  -- underscore and quietly turn everyone into RED; see Wire.spriteId
  local sprite = Wire.spriteId(msg.sprite)
  if not sprite then return end
  if ctx.roster:isSelf(id) then
    -- the hub's word on what it is holding for us, which is what the tick
    -- reconciles the choice against
    spriteAcked = sprite
    return
  end
  local player = ctx.roster:setSprite(id, sprite)
  if player then ctx.avatars:refresh(player) end
end

handlers[Wire.RANKING] = function(_, msg)
  ranking = Wire.ranking(msg.entries)
  rankingAsked, rankingSeen = true, true
end

handlers[Wire.REQUEST] = function(game, msg) sessions:onRequest(game, msg) end
handlers[Wire.DECLINE] = function(_, msg) sessions:onDecline(msg) end
handlers[Wire.REQUEST_CANCEL] = function(_, msg) sessions:onCancel(msg) end
handlers[Wire.SESSION] = function(game, msg) sessions:onSession(game, msg) end
handlers[Wire.RELAY] = function(_, msg) sessions:onRelay(msg) end

handlers[Wire.SESSION_END] = function(_, msg)
  sessions:onSessionEnd(msg and msg.reason)
end

-- The three things an intermediator says during a mediated fight. There is no
-- inbound handler for the ruleset, the party or a choice: those travel the
-- other way, and a client that received one would be receiving a message the
-- hub has no reason to send it.
--
-- Offered to both, because there are two kinds of refereed fight -- the 1v1 that
-- Sessions holds and the 2-on-2 that Coop does -- and this message names which
-- one it is about. Both ends check that name against the battle they uploaded to
-- and ignore anything else, which is what makes offering it to both correct
-- rather than merely harmless: the id on the message decides, not the order of
-- these two lines.
handlers[Wire.BATTLE_READY] = function(_, msg)
  sessions:onBattleReady(msg)
  coop:onBattleReady(msg)
end
handlers[Wire.BATTLE_EVENT] = function(_, msg)
  sessions:onBattleEvent(msg)
  coop:onBattleEvent(msg)
end
handlers[Wire.BATTLE_OUTCOME] = function(_, msg)
  sessions:onBattleOutcome(msg)
  coop:onBattleOutcome(msg)
end

handlers[Wire.ERROR] = function(game, msg)
  local text = Wire.text(msg.message, 120) or "The hub refused the connection."
  -- A refusal that lands after we answered a challenge and before we were
  -- welcomed is the wrong join code, whatever sentence the hub chose to say
  -- it in -- so the hub's words are shown, and then the code screen, rather
  -- than a refusal with nowhere to go from. The stored code is kept: a typo
  -- is likelier than a rotated code, and clearing it would cost the player
  -- the one they had.
  local wrongCode = authSent and not transport:isReady()
  local address = dialled
  transport:fail(text)
  -- An auto-join says nothing here on purpose. transport:fail has closed the
  -- socket, so the tick that is running this handler falls straight into its
  -- own lost-connection branch a few lines later -- which is the one place
  -- that turns a dead transport into the auto-join's single box, and saying
  -- it twice would stack two boxes over a game that has only just come up.
  if autoJoin.dialling then return end
  if wrongCode then
    ui:say(text, function() M.askJoinCode(game, address, address ~= nil) end)
  else
    ui:say(text)
  end
end

-- ------- the tick

-- Feeding the entropy pool.
--
-- The pool is only worth what goes into it, and the cheapest genuinely
-- varying material this process can see is right here: how long the last
-- step took, where the CPU clock stands and how far it moved, and how big
-- the heap is -- plus love.math.random() in game, which is a seeded xorshift
-- and worth little on its own but whose position in its own sequence is not
-- something an outsider knows.
--
-- This runs on every fixed step whether or not the player is connected, so
-- by the time anyone reaches the HOST screen the pool has absorbed thousands
-- of samples. It therefore obeys the hot-path rule: four numbers written
-- into a table the pool allocated once, no strings, no garbage. The hashing
-- happens on the pool's own schedule (one fold per 24 stirs), not here.
--
-- Nothing below can raise: every source is looked up before it is called and
-- a missing one is simply not stirred.
local lastClock = 0
local loveRandom = nil
local loveChecked = false

local function stirEntropy(dt)
  if not loveChecked then
    loveChecked = true
    if type(love) == "table" and type(love.math) == "table"
       and type(love.math.random) == "function" then
      loveRandom = love.math.random
    end
  end
  local clock = (os and os.clock) and os.clock() or 0
  local delta = clock - lastClock
  lastClock = clock
  -- The fourth slot is love.math.random() where there is a LOVE to ask, and
  -- the step-to-step clock delta where there is not (the headless suite):
  -- the delta is derivable from consecutive clock samples the pool already
  -- has, so nothing is lost by trading it for the one that is not.
  Hub.Entropy.shared:stir(dt, clock, collectgarbage("count"),
    loveRandom and loveRandom() or delta)
end

-- ------- Gen 3: taking the cart's fights over
--
-- A Gen 1 / Gen 2 boot diverts on `screen.pushed` (see the listener in
-- M.install): the engine pushes its battle and co-op / solo stand in for it.
-- A Gen 3 boot raises no screen events and runs its battles as modules, so the
-- divert happens where the fight is *started* instead, one step earlier:
--
--   * a wild at `encounter.roll` (the public hook the step encounter goes
--     through, src/core/game3/encounters.lua): the hook answers nil and the
--     cart never starts the fight;
--   * a trainer at BattleBridge.start (the trainerbattle opcode's fight
--     entry, wrapped by CoopField.installStart3 -- see its header for why the
--     `script.command` hook cannot do this alone): the wrapper takes the
--     fight and hands the opcode's own `done(result)` the mod's result.
--
-- Both build CoopField's stand-in (kind, enemyParty, trainer, onFinish,
-- fightAlone -- the buried BattleState's shape) and offer it exactly as the
-- Gen 1 / Gen 2 listener offers a pushed battle: co-op first, solo over what
-- co-op handed back. The stand-in goes up as a cover layer first, so co-op's
-- wait for the partner has a frozen field and the cart's own "Wild X
-- appeared!" in front of it, as the engine's intro is on Gen 1 / Gen 2.
-- Declined by both, the cover comes down and the cart's fight runs untouched:
-- the hook returns the encounter it rolled, the wrapper calls the original.
local gen3Divert = { on = false, installed = false, tried = 0, rolled = false }

-- Would anybody take a fight of this kind, met on `mapId`, right now?  Asked
-- before anything is built, so a player nobody would divert for never has a
-- foe rolled twice: a wild asks co-op's own gates (Coop:wouldTakeWild -- every
-- partner here and free), because a partied player whose partner is on
-- another map is exactly the one co-op declines after the monster is built.
-- A trainer is still offered to co-op whenever NPC is on: a partner who is
-- away is *told* so ("was too far to join!"), and building a trainer's team
-- takes nothing from the RNG (the cart's name-hash personalities, the row's
-- own IVs).
--
-- The answer says who is listening (CoopField's doors read it): "solo" when
-- SOLO BATTLES is on -- every kind solo takes is built, and co-op is still
-- offered first the plain ones it fights -- and `true` when only co-op is, so
-- a Safari wild, a legend, a facility or a lesson (Config.COOP_REFUSED_GEN3)
-- is refused before its monster is rolled and stays the cart's.
local function wantsDivert3(kind, mapId)
  if solo:isOn() then return "solo" end
  if not (transport:isReady() and party:has()) then return false end
  -- On the way into a co-op battle: every encounter is held until it is over.
  if coop:pulledIn() then return true end
  if coop.running then return false end
  if kind == "wild" then
    if mapId == nil then
      local current = World.current()
      mapId = current and current.mapId
    end
    return coop:wouldTakeWild(mapId)
  end
  return coop:wantsNpc()
end

-- The Gen 3 twin of offerFight (M.install): true when co-op or solo took the
-- fight, which is then theirs to finish (or hand back).
--
-- Co-op is offered the stand-in itself (the buried-battle shape its whole
-- flow is written against) -- and only a stand-in of a kind it fights: one
-- CoopField marked `coopRefused3` (a Safari wild, a roamer, a legend, a
-- facility, a lesson, a pair, Steven) goes straight to solo, with no cover
-- and no wait, because nothing would come of either.  Solo is offered what
-- src/SoloBattle.lua's Gen 3 entries take -- the rolled encounter, or the
-- trainer's foe record and the engine's battle opts -- with `done` (the
-- engine's own continuation: the trainer script's resume, which it calls
-- once, after its rewards and whiteout), `fallback` (the stand-in's
-- fightAlone, the one way it hands a fight back) and `stand3` (the stand-in
-- itself: `kind3`, `facility3`, `tutorial3` and each kind's fields -- see
-- CoopField's door builders). The cover is down before solo is asked: its
-- screen is its own.
local function offerFight3(stand, kind, soloArgs)
  local game = ctx.game
  local coopMay = not stand.coopRefused3
  if coopMay and not stand:push(game) then
    mod.log:warn("could not hold the field for a %s divert; this one is fought "
      .. "the ordinary way", kind)
    return false
  end
  local current = World.current()
  local mapId = stand.mapId or (current and current.mapId)
  local connected = transport:isReady()
  local taken = false
  if connected and coopMay then
    local ok, err = pcall(function()
      if kind == "trainer" then
        taken = coop:onTrainerBattle(game, stand, mapId) == true
      else
        taken = coop:onWildEncounter(game, stand, mapId) == true
      end
    end)
    if not ok then
      -- Not read as a refusal when co-op had already claimed the stand-in
      -- (its wait is out, and its own clock hands the fight back through
      -- Coop:release) -- the listener's posture on Gen 1 / Gen 2, for the
      -- same reason: a second owner is worse than the ordinary fight.
      local claimed = coop.encounter ~= nil and coop.encounter.engine == stand
      mod.log:warn("the co-op divert failed (%s); this %s is fought the "
        .. "ordinary way -- the battle itself is unaffected", tostring(err),
        kind == "trainer" and "trainer" or "encounter")
      if claimed then return true end
      taken = false
    end
  end
  if taken then return true end
  if coopMay then stand:takeDown() end
  if not solo:isOn() then return false end
  local ok, err = pcall(function()
    local opts = {}
    for k, v in pairs(soloArgs.opts or {}) do opts[k] = v end
    opts.mapId = mapId
    opts.done = soloArgs.done or function() end
    opts.fallback = function() stand:fightAlone() end
    -- The monsters the stand-in already built (`opts.party`, and a wild's
    -- `enc.mon`), so solo fights the very ones the cover announced and the
    -- RNG is rolled for them once -- not once here and again in SoloBattle.
    opts.party = stand.enemyParty
    -- What kind of fight it is, and everything the kind carries
    -- (docs/plans/gen3-solo-remaining-fights.md C1).
    opts.stand3 = stand
    -- The Safari Zone puts no key on a step encounter (battle_bridge derives
    -- it from the session): the stand-in says so, and solo is told in the
    -- words the engine's own start would have used.
    if stand.safari then opts.safari = true end
    if kind == "trainer" then
      taken = solo:fromGen3Trainer(game, soloArgs.foe, opts) == true
    else
      local enc = soloArgs.enc
      local lead = stand.enemyParty and stand.enemyParty[1]
      if type(enc) == "table" and lead then
        local withMon = {}
        for k, v in pairs(enc) do withMon[k] = v end
        withMon.mon = lead
        if stand.safari then withMon.safari = true end
        enc = withMon
      end
      taken = solo:fromGen3Encounter(game, enc, opts) == true
    end
  end)
  if not ok then
    mod.log:warn("the solo battle divert failed (%s); this %s is fought on "
      .. "the game's own battle screen instead -- the battle itself is "
      .. "unaffected; turn SOLO BATTLES off in the mod manager (F10) if it "
      .. "keeps happening", tostring(err),
      kind == "trainer" and "trainer" or "encounter")
    taken = false
  end
  -- Solo's fight begins as it is taken; co-op's begins when the join lands
  -- (Coop:startBattle). Either way the start's bookkeeping runs once, for a
  -- fight the mod is actually fighting (CoopField's Stand:begin3).
  if taken then pcall(stand.begin3, stand, "solo") end
  return taken
end

-- The wild door: `encounter.roll`'s own result, and whether to cancel it.
-- `want` is wantsDivert3's answer ("solo": SOLO BATTLES is listening).
local function divertWild3(enc, rollCtx, want)
  local game = ctx.game
  local stand
  stand = CoopField.wildStand3(enc, {
    game = game,
    mapId = rollCtx and rollCtx.mapId,
    solo = want == "solo",
    -- Handing the encounter back is starting the cart's fight with the very
    -- monster the cover announced, the way the step that rolled it would
    -- have: its personality, IVs, nature, held item and moves ride on the foe
    -- row (SoloBattle.gen3HandedFoe, the row solo's own hand-back builds) --
    -- the engine re-rolls whatever the row leaves out, and a monster the
    -- player may already have fought would come back a different one.
    --
    -- Marked as a hand-back (CoopField.HANDBACK3): startWild calls the
    -- module's `start`, which is CoopField's own wrapper, and the wrapper
    -- would otherwise offer the fight to a divert again -- a co-op wait that
    -- timed out opened the same wait, and timed out, and opened it again.
    fightAlone = function()
      local BB = Gen3.engine("src.core.game3.battle_bridge")
      local Runtime = Gen3.engine("src.core.game3.runtime")
      if not (BB and type(BB.startWild) == "function") then
        error("no BattleBridge.startWild on this build")
      end
      local lead = stand and stand.enemyParty and stand.enemyParty[1]
      local foe = SoloBattle.gen3HandedFoe({
        species = tonumber(enc.speciesId) or tonumber(enc.species),
        level = enc.level, item = enc.item,
        personality = enc.personality, moves = enc.moves,
      }, lead)
      -- A roamer goes back as one (LEG §3.4): the engine's finish banks its
      -- HP and moves it on only for a start that says `roamer`
      -- (battle_bridge.lua Roamer.onBattleEnd), with the save's descriptor
      -- as the encounter carried it -- and the HP and status the monster the
      -- cover announced was built with.
      if enc.roamer and lead then
        foe.roamer, foe.foe = true, enc.foe
        foe.hp, foe.status, foe.sleep = lead.hp, lead.status, lead.sleep
      end
      return BB.startWild(Runtime and Runtime._mod, (Runtime and Runtime._game) or game,
        foe, { [CoopField.HANDBACK3] = true })
    end,
  })
  if not stand then return false end
  -- The cart resets its encounter rate modifiers whenever a battle starts; a
  -- fight the hook cancelled never reaches that line.
  local Encounters = Gen3.engine("src.core.game3.encounters")
  if Encounters and type(Encounters.resetRateModifiers) == "function" then
    pcall(Encounters.resetRateModifiers)
  end
  return offerFight3(stand, "wild", { enc = enc })
end

-- The trainer door, handed to CoopField.installStart3.
local startHandler3 = {
  wants = function(kind, mapId) return wantsDivert3(kind, mapId) end,
  -- A step encounter `encounter.roll` just offered and handed back reaches
  -- BattleBridge.startWild next, in the same call: it is not offered twice.
  skipWild = function()
    local rolled = gen3Divert.rolled
    gen3Divert.rolled = false
    return rolled
  end,
  take = function(stand, foe, opts, kind)
    if kind == "wild" then
      return offerFight3(stand, "wild", { enc = foe, opts = opts, done = opts and opts.done })
    end
    return offerFight3(stand, "trainer", { foe = foe, opts = opts, done = opts and opts.done })
  end,
}

-- The TEACHY TV's door (CoopField.installPokedude3): the POKe DUDE's
-- demonstrations start through battle/pokedude.lua, never BattleBridge.start,
-- so they have a door of their own.  Solo's alone -- nobody joins a cutscene
-- -- and only with SOLO BATTLES on; otherwise the TEACHY TV plays its own.
local pokedudeHandler3 = {
  wants = function() return solo:isOn() end,
  game = function() return ctx.game end,
  -- The screen solo is fighting this stand on, while it is (CoopField's
  -- Stand:fightLive3 asks whether that screen is still on the modal stack):
  -- what tells src/Borrow3.lua's save guard a borrowed party is really in a
  -- fight, rather than left behind by one whose screen died.
  holds = function(stand)
    local g = solo.gen3
    if type(g) == "table" and g.stand == stand and solo.fight ~= nil then return solo.fight end
    return nil
  end,
  take = function(stand)
    local enc = {}
    for k, v in pairs(stand.encounter or {}) do enc[k] = v end
    return offerFight3(stand, "wild", { enc = enc, opts = stand.opts, done = stand.doneFn })
  end,
}

-- Per tick on Gen 3: the stand-ins' deferred work, and the BattleBridge wrap
-- -- installed from the field rather than at load, because a headless load or
-- a boot still on its menus has no battle bridge to reach (and Gen3.engine
-- remembers a miss for the rest of the session).  The TEACHY TV wrap goes on
-- in the same tick; a build without the TEACHY TV answers no, and nothing is
-- lost.
local function tickDivert3(game, dt)
  pcall(CoopField.pump3, dt)
  if gen3Divert.installed or gen3Divert.tried >= 3 then return end
  if not (Gen3.inField() and type(game) == "table" and game.phase == "field") then return end
  gen3Divert.tried = gen3Divert.tried + 1
  local ok, installed = pcall(CoopField.installStart3, startHandler3)
  gen3Divert.installed = ok and installed == true
  if gen3Divert.installed then pcall(CoopField.installPokedude3, pokedudeHandler3) end
end

local function tick(game, dt)
  ctx.game = game
  dt = dt or 0
  stirEntropy(dt)

  -- The server pumps first. Reading sockets and running the hub is what
  -- fills the host's own loopback inbox, so doing it after the client poll
  -- would put every hosted message one tick behind.
  if server.running then server:update(dt) end

  -- One field read on every step this mod is installed for, and false on all
  -- but the handful that follow a save landing. It has to sit above the
  -- "not open" return: a copy with no connection is exactly the copy this is
  -- for.
  if autoJoin.armed then tryAutoJoin(game) end

  -- The mod's own battle, refereed here, one frame at a time.
  --
  -- **This is the deliberate exception to the rule at the top of this file.**
  -- Everything else per-tick is skipped outright when the player is not
  -- connected, so an installed-but-offline copy is as close to absent as it
  -- can be. A solo battle is *for* the offline copy; hanging its pump off the
  -- transport would mean the one feature written for players with nobody to
  -- play with only ran for players who had somebody. So it sits above the "not
  -- open" return on purpose, and it is the only thing here that does.
  --
  -- Pumped unconditionally rather than only while a fight is up, because the
  -- fight is not the longest thing it owns: a lost battle heals the party,
  -- takes half the money and parks a warp to a POKéMON CENTER that waits for
  -- the overworld to come back, and that wait outlives the battle that caused
  -- it (Coop.pumpBlackout, from SoloBattle:update). A pump that stopped when
  -- the fight did would leave a player who blacked out healed, charged, and
  -- standing exactly where they fainted.
  --
  -- With the row off it is one field read and a return -- SoloBattle:update
  -- pumps nothing when it holds no warp and no referee -- which is as close to
  -- absent as an exception to that rule can be.
  --
  -- pcall'd, unlike its neighbours, and for a reason peculiar to it: this
  -- tick's own failure handler leaves the hub, and a bug in a single-player
  -- battle has no business dropping a connection it never used. A throw costs
  -- the fight instead of the session -- reset() puts the engine's own battle
  -- back on top of the stack, so the player finishes what they walked into the
  -- ordinary way, and the cleared state stops the warning repeating every
  -- frame.
  local pumped, soloErr = pcall(solo.update, solo, dt, game)
  if not pumped then
    mod.log:warn("the solo battle pump failed (%s); this battle is handed back "
      .. "to the game to finish -- turn SOLO BATTLES off in the mod manager "
      .. "(F10) if it happens again", tostring(soloErr))
    pcall(solo.reset, solo)
  end

  -- Gen 3's half of the same exception, for the same reason: what a divert
  -- owes the cart after the mod's fight (the trainer's script carried on, the
  -- whiteout's warp) waits for the screen to be the field's again, and that
  -- wait is not a hub's business. One table read on an empty queue.
  if gen3Divert.on then tickDivert3(game, dt) end

  -- The one-time SOLO BATTLES tip, for the offline player most of all.  Its own
  -- pcall: a tip has no business dropping a connection.
  local tipped, tipErr = pcall(ctx.soloTip.update, ctx.soloTip, dt, game)
  if not tipped then
    ctx.soloTip:reset()
    mod.log:warn("the SOLO BATTLES tip could not be shown (%s); nothing else is affected -- "
      .. "the row is in the mod manager (F10) under MMO", tostring(tipErr))
  end

  if not transport:isOpen() then return end

  for _, msg in ipairs(transport:update(dt)) do
    local handler = handlers[msg.type]
    if handler then handler(game, msg) end
  end

  -- A failure surfaced inside update (timeout, socket error, the hub
  -- hanging up) is a leave the player did not choose, so it tears down
  -- exactly what an asked-for leave does -- their own trainer back
  -- included. Tearing down only part of it left a dropped player standing
  -- in single-player wearing whoever they picked for the hub, and a trade
  -- session still open on a socket that is gone.
  if not transport:isOpen() then
    -- M.disconnect(), not a partial teardown. Both sides of the merge were
    -- fixing the same shape of bug -- a dropped player left holding state a
    -- deliberate LEAVE would have cleared -- and main's answer subsumes the
    -- party branch's: the party reset this used to do inline lives inside
    -- disconnect() with the roster, the avatars, the session and the
    -- restored look, so there is now one teardown and no second list to
    -- keep in step with it.
    local reason = transport.error
    -- Read up front, beside the reason, so the two halves of the sentence
    -- this branch may have to say are taken from the same instant.
    local wasAutoJoin = autoJoin.dialling
    -- Logged so a headless / e2e run can see *why* the socket went away --
    -- hub hang-up, idle timeout, write error -- rather than only noticing
    -- later that a co-op prompt never appeared over a solo trainer fight.
    if reason then
      mod.log:warn("hub connection lost: %s", tostring(reason))
    else
      mod.log:warn("hub connection lost (no reason from the transport)")
    end
    M.disconnect()
    -- Every way a hub can refuse a connection it never welcomed arrives here
    -- -- mmo.error, a hang-up, a handshake that ran out -- so this is the one
    -- place the auto-join has to speak, and it speaks even when the transport
    -- gave no reason at all: the player pressed nothing, so silence would
    -- leave them in a single-player game with no idea the dial happened.
    if wasAutoJoin then
      autoJoinFailed(reason)
    elseif reason then
      ui:say(tostring(reason))
    end
    return
  end

  if not transport:isReady() then return end

  -- Gen 3's pace flag, read off the step in flight (see sampleGen3Pace).
  -- Behind the ready gate like everything else here: nobody is told how fast
  -- an offline player walks, and an installed-but-offline copy should cost
  -- nothing.  One flag read on Gen 1 and Gen 2.
  if Gen3.active() then sampleGen3Pace() end

  -- Ageing the corner, where the bubbles used to be aged.  Toasts expire on
  -- the fixed step rather than on drawn frames, so a line stays up for the
  -- five seconds Config says and not for however many frames the machine
  -- managed in them.
  toast:update(dt)
  -- And the partner's "!", for the same reason: the mark over a friend's
  -- trainer bobs on the fixed step, and -- more to the point -- it has to keep
  -- ageing while the world is *not* being drawn, because the overlay's draw
  -- bails at the free-roam gate and a partner sitting in a menu would
  -- otherwise meet a full-length mark on closing it.
  overlay:update(dt)
  sessions:update(game, dt)
  -- Handed the stack as well as the clock: a partner's offer that landed while
  -- this player was busy is re-attempted from in there, and the only way to
  -- know they are free again is to look. Two field reads on a tick with no
  -- offer standing -- see Coop:retryOffer.
  coop:update(dt, game)
  -- A friend ask that arrived mid-battle, put on screen now that the battle is
  -- over. Two field reads on every other tick: the queue is empty on all but a
  -- handful of them, and _drain answers on the first one.
  friends:update(game, dt)

  presenceClock = presenceClock + dt
  if presenceClock >= Config.PRESENCE_INTERVAL then
    presenceClock = 0
    pushPresence(false)
  end

  -- The character, reconciled rather than resent. Shaped like the presence
  -- block above it -- accumulate, cross, reset -- and quiet in exactly the
  -- same way: the send happens only when the hub's answer and the choice
  -- actually disagree, which is never, apart from the seconds after a push
  -- the gate refused or an option row nobody told the hub about. Two numbers
  -- and a string compare on the ticks in between; no closure, no table.
  spriteClock = spriteClock + dt
  if spriteClock >= SPRITE_RETRY then
    spriteClock = 0
    if M.spriteChoice() ~= spriteAcked then M.pushSprite() end
  end

  ctx.avatars:sync(ctx.roster, World.current())
end

-- ------- Gen 3's window-space battle pass
--
-- src/Gen3Ui.lua owns the widescreen battle states on a Gen 3 boot and draws
-- them in window space from render.hud (see the wrap below).  Resolved on the
-- first Gen 3 frame rather than at the top of this file, so a Gen 1 or Gen 2
-- boot never has to load the Gen 3 toolkit to install the mod, and resolved
-- once: a toolkit that is missing or has no drawWidescreen is remembered as
-- such instead of being looked for sixty times a second.
local gen3Ui, gen3UiTried = nil, false
local widescreenWarned = false

local function drawWidescreen3(viewport)
  if not gen3UiTried then
    gen3UiTried = true
    local ok, toolkit = pcall(need, "Gen3Ui")
    if ok and type(toolkit) == "table" and type(toolkit.drawWidescreen) == "function" then
      gen3Ui = toolkit
    end
  end
  if not gen3Ui then return end
  local ok, err = pcall(gen3Ui.drawWidescreen, viewport)
  if not ok and not widescreenWarned then
    -- Once: a draw that throws throws every frame, and the arena it would
    -- have drawn is the whole of the damage -- the battle underneath is
    -- still being fought and still takes input.
    widescreenWarned = true
    mod.log:warn("could not draw the widescreen battle view (%s); the battle "
      .. "carries on underneath -- turn CLASSIC BATTLE UI on in the mod "
      .. "manager (F10) to fight on the cart's own screen", tostring(err))
  end
end

-- ------- the MMO row on a Gen 3 START menu
--
-- src/ui/game3/start_menu.lua runs ui.start_menu.items over its freshly
-- built rows on every open and dispatches a row's own onSelect(game,
-- session) when it has one.  Its rows are { id, label } where the label is
-- the cart's own text (RomText), so the MMO row is anchored on the SAVE row's
-- *id* (Config.GEN3_START_ANCHOR_ID) -- a label anchor would miss on every
-- language the cart ships in.
--
-- Only where that anchor exists.  The normal field menu has SAVE on both
-- carts; the cable club, the Union Room, the Safari Zone and Emerald's
-- Battle Pike / Pyramid / multi-partner rooms do not, and they are either the
-- cart's own link session or a challenge the cart deliberately trims the menu
-- for -- no place to open a second online session from.  Never on a
-- *tutorial* menu (StartMenu.show{ tutorial = true }, the script-driven
-- "which item?" menu -- Emerald builds it from tutorialEntries, FireRed from
-- its ordinary rows, SAVE included): that one hands the script the cursor
-- index, and a row slipped into it would shift every answer after it.
local function gen3StartRows(rows)
  local StartMenu = Gen3.engine("src.ui.game3.start_menu")
  if StartMenu and (StartMenu._tutorial == true or StartMenu._kind == "tutorial") then
    return rows
  end
  local anchor
  for i, row in ipairs(rows) do
    if type(row) == "table" then
      -- already there (another pass of this hook over the same list)
      if row.id == Config.GEN3_START_ROW_ID then return rows end
      if anchor == nil and row.id == Config.GEN3_START_ANCHOR_ID then anchor = i end
    end
  end
  if not anchor then return rows end
  table.insert(rows, anchor, {
    id = Config.GEN3_START_ROW_ID,
    label = "MMO",
    onSelect = function(game) M.openFromStartMenu(game) end,
  })
  return rows
end

-- The row's action: take START down, put MAIN up.
--
-- The start menu stays open under a row that has its own onSelect (it only
-- closes itself for the rows it handles), so it is closed here -- silently,
-- because confirm() already played the select sound -- and then MAIN goes up
-- as the top layer.  Leaving START under it would put two menus on the stack
-- with only the top one answering, and MAIN's own B (Ui.reopenStartMenu)
-- would then find a START that is already "open" and leave the player with
-- nothing to press.  The layer is popped by id as well, for a start menu
-- module that answered close() without taking its layer down.
function M.openFromStartMenu(a, b)
  local game = arg1(a, b) or ctx.game
  local StartMenu = Gen3.engine("src.ui.game3.start_menu")
  if StartMenu and type(StartMenu.close) == "function" then
    local ok, err = pcall(StartMenu.close, true)
    if not ok then
      mod.log:warn("could not close the START menu (%s); the MMO menu opens "
        .. "over it -- press B twice to get back to the field", tostring(err))
    end
  end
  local Stack = Gen3.stack()
  local startId = Gen.startMenuId(game)
  if Stack and type(Stack.has) == "function" and Stack.has(startId) then
    Stack.pop(startId)
  end
  local ok, err = pcall(pushScreen, game, Ui.SCREEN.MAIN)
  if not ok then
    mod.log:warn("could not open the MMO menu (%s) -- reinstall the mod "
      .. "folder so src/Gen3Ui.lua is present, then open START > MMO again",
      tostring(err))
    return false
  end
  return true
end

-- ------- Gen 3 map entry, and the order Game3 raises it in
--
-- On Gen 1 and Gen 2 a CONTINUE says save.loaded and *then* map.entered, so
-- everything that tears the last world down runs before anything that wears
-- the new one.  Game3 says them the other way round: _enterField loads the
-- map (map.entered) and only then emits save.loaded (Game3.lua continue path)
-- -- unless FireRed's quest-log recap plays first, which puts them back in
-- the Gen 1 order.  So on Gen 3 the map-entry work is run again after the
-- save's teardown whenever the field is already up by then; with the recap,
-- the field is not up yet (phase "quest_log"), World.current() answers nil,
-- and the ordinary map.entered that follows does the work instead.
local function enteredMap()
  pushPresence(true)
  M.refreshLook()
  -- A partner's NPC invite that arrived while we were off-map (or that we
  -- walked onto) becomes the same confirm a same-map offer raises on sight.
  local current = World.current()
  if current and ctx.game then
    coop:considerOffer(ctx.game, current.mapId)
  end
end

-- ------- install

function M.install()
  -- First, because everything that reads the character catalog reads it
  -- after this: the options row built two lines down offers these ids, and
  -- the CHARACTER screen lists whatever the catalog holds when it opens.
  Cast.install()

  -- Prefer the live catalog (Gold walkers + Cast chars) over the Gen1-only
  -- Config.SPRITES list — CHARACTER already uses Chars.list; options must match.
  local spriteChoices = {}
  for _, id in ipairs(Chars.list(ctx.game)) do
    spriteChoices[#spriteChoices + 1] = { Chars.label(id), id }
  end
  if #spriteChoices == 0 then
    for _, row in ipairs(Config.SPRITES) do
      spriteChoices[#spriteChoices + 1] = { row[1], row[2] }
    end
  end

  -- Before the schema below, not after: the JOIN row defaults to
  -- Config.DEFAULT_HUB, and defining it first would offer the player an
  -- address on a port this copy is not about to listen on.
  --
  -- mod.options:get answers from the stored options.lua value whether or not a
  -- schema has been defined yet -- the row two lines down exists so the player
  -- can see and change it, not so this read works.
  Config.applyPort(mod.options:get("port"))

  local rows = {
    -- The cap the host picks. min/max make the row itself refuse anything
    -- outside 2..64, so the clamp in Config is a backstop against a hand
    -- edited options file rather than the only guard.
    { key = "maxplayers", label = "MAX PLAYERS", type = "number",
      default = Config.DEFAULT_PLAYERS,
      min = Config.MIN_PLAYERS, max = Config.MAX_PLAYERS, step = 1 },
    -- The port an in-game host binds. This replaced the RBY_MMO_PORT
    -- environment variable, which the mod sandbox made unreadable -- and it is
    -- the better home for it: 7788 is a guess, and the player whose router or
    -- second program already holds it is exactly the player who cannot be
    -- expected to set an env var. Changing it takes effect on the next launch,
    -- because Config reads it once at install.
    --
    -- **Text, not a number row, and that is not a style choice.** The
    -- manager's number row steps by one per press, and pressing A on it opens
    -- QuantityBox -- which also steps by one and draws its value behind the
    -- multiply glyph, so a port would read as "x7788" and 7788 would be seven
    -- thousand presses from 1. The JOIN row above already takes a whole
    -- host:port as text through the naming grid; this is the same input, and
    -- Config.applyPort validates the string it gets (range, whole numbers,
    -- junk) exactly as it would validate a number.
    { key = "port", label = "HOST PORT", type = "text",
      default = tostring(Config.DEFAULT_PORT_FALLBACK), maxLen = 5 },
    { key = "hub", label = "JOIN", type = "text", default = Config.DEFAULT_HUB },
    -- The standing join code, so it can be seen and changed deliberately
    -- rather than only when a hub happens to ask for it -- and, since the
    -- MMO menu no longer carries a JOIN CODE row of its own, the only place
    -- a code is set without dialling something. A code typed for a
    -- particular hub is stored against that hub (see M.joinCode); this row
    -- is the fallback, and the one a player who only ever plays on one hub
    -- ever needs. maxLen so the manager's own naming screen -- which
    -- defaults to seven -- takes a whole code plus whatever punctuation a
    -- pasted one brings, rather than cutting it short.
    { key = "code", label = "JOIN CODE", type = "text", default = "",
      maxLen = Config.CODE_ENTRY_MAX },
    { key = "sprite", label = "MY SPRITE", type = "choice",
      default = Gen.defaultSprite(ctx.game, mod.content and mod.content.sprites),
      choices = spriteChoices },
    -- Holding B to run.  On by default because it is the reason the feature
    -- exists, and a row at all because B already means "cancel" everywhere
    -- else -- a player who finds their walk unexpectedly fast should have
    -- somewhere to turn it off without uninstalling the mod.
    { key = "run", label = "B TO RUN", type = "toggle", default = true },
    -- The game's own battles, fought on this mod's screen, with nobody else
    -- involved.
    --
    -- **Off by default, and that is not timidity.** Every other row here
    -- changes something the mod added -- who can join, what you look like,
    -- what B does. This one changes something the game already did: with it
    -- on, an ordinary wild encounter and every trainer stop being the engine's
    -- own battle and become a fight refereed by src/BattleSim on the same
    -- screen a mediated online fight uses. A player who installed this for
    -- nameplates and chat should never meet that without having asked for it.
    --
    -- Read at the encounter rather than at install (the `solo` singleton near
    -- the top of this file holds the closure that reads it), so flipping it
    -- takes effect on the very next battle -- no relaunch, unlike HOST PORT,
    -- which Config can only read once. The key and the label come from
    -- SoloBattle rather than being spelled here, because the file that defines
    -- the row and the file that reads it are the only two things that have to
    -- agree on them, and this way they agree by construction.
    { key = SoloBattle.OPTION, label = SoloBattle.OPTION_LABEL,
      type = "toggle", default = Config.SOLO_BATTLES_DEFAULT },
    -- The 160×144 GB battle skin: engine Font.drawBox / HudTiles from the
    -- player's ROM, guild-focus thumbnails for 2x2 / 3x3. Off by default
    -- because the 640×360 theatre is what every current fight draws; a
    -- player who wants the cart look has to ask. Latched per fight (see
    -- ClassicBattle.latched) so flipping mid-battle cannot swap chrome.
    -- Key and label come from ClassicBattle so the row and the two screens
    -- that read it cannot drift.
    { key = ClassicBattle.OPTION, label = ClassicBattle.OPTION_LABEL,
      type = "toggle", default = Config.CLASSIC_BATTLE_UI_DEFAULT },
    -- The arena's 3D places (src/Terrain.lua). On by default; off is the
    -- arena made from the game's own tiles or battle background. Read at the
    -- start of each fight.
    { key = Terrain.OPTION, label = Terrain.OPTION_LABEL, type = "toggle", default = true },
  }
  -- No B TO RUN row on a Gen 3 boot.  The row is the switch for the
  -- movement.speed wrap below, which FireRed, LeafGreen and Emerald never
  -- call -- those carts have Running Shoes of their own, so the row would be
  -- a switch wired to nothing, offered to exactly the players whose B already
  -- runs.  A stored value is left alone: dropping a row from the schema drops
  -- nothing from the player's options, and a Gen 1 boot of the same copy
  -- reads it back.
  if Gen3.active() then
    for i = #rows, 1, -1 do
      if rows[i].key == "run" then table.remove(rows, i) end
    end
  end
  mod.options:define(rows)

  ui:install()

  -- Gen 3's solo fight families (src/Solo3/*.lua: the legends, the
  -- facilities, the pairs, the first battles...) read now, at boot, rather
  -- than the first time a Safari wild or a Frontier hall is met -- so a
  -- family that does not load is said once here, naming its file and what to
  -- do, not in the middle of the fight it was meant for.  A family whose
  -- file is not there is skipped silently (SoloBattle reads a file through
  -- mod:read before it asks the resolver for it), and one that fails is
  -- skipped with its warning: its fights are the cart's.  Guarded twice over,
  -- because nothing about an optional family may stop the mod installing.
  if Gen3.active() and type(SoloBattle.loadKinds3) == "function" then
    local ok, err = pcall(SoloBattle.loadKinds3)
    if not ok then
      mod.log:warn("the solo battle families could not be read at start-up (%s); those "
        .. "fights are fought the ordinary way -- reinstall the mod folder so every file "
        .. "under src/Solo3/ is present", tostring(err))
    end
  end

  -- Gen 3: the save backstop for what a fight borrowed from the save (the
  -- TEACHY TV's party and bag, the tutorials' bags -- src/Borrow3.lua).  A
  -- `save.write` link that gives back a borrow whose fight is gone before the
  -- file is written, and refuses the write while one is really still running.
  -- Once, at load: a hot reload is a new load, whose link replaces this one
  -- and whose ledger epoch makes every record of this load stale.  Gen 3 only:
  -- Red and Gold borrow nothing from the save, and their saves stay off the
  -- hooked path.
  if Gen3.active() then
    local ok, err = pcall(Borrow3.install)
    if not ok then
      mod.log:warn("the save guard for battles could not be installed (%s); do not save "
        .. "during a TEACHY TV demonstration or a tutorial battle -- reinstall the mod "
        .. "folder so src/Borrow3.lua is present", tostring(err))
    end
  end

  -- One game-logic tick.  This runs before queued button edges are
  -- promoted, which is the documented place for a tool that has to act once
  -- per fixed step rather than once per drawn frame.
  mod.hooks:wrap("input.step", function(next, game, dt)
    local ok, err = pcall(tick, game, dt)
    if not ok then
      mod.log:warn("multiplayer tick failed (%s); leaving the game to keep "
        .. "playing", tostring(err))
      pcall(M.leave)
    end
    return next(game, dt)
  end)

  -- Co-op against an NPC: hand the trainer to Coop before the player presses
  -- anything.
  --
  -- **Watched rather than intercepted, and that is what makes it reach every
  -- trainer.** An earlier version wrapped `script.command` and yielded the
  -- script runner's coroutine, which worked -- and only for script-driven
  -- battles. The other way a trainer starts, walking into one in the
  -- overworld, goes through `OverworldState:engageTrainer`, which emits an
  -- event and cannot be cancelled; there is no seam there to hold at.
  --
  -- Both paths end in the same place: `game.stack:push(battle)`. So this
  -- listens for the push instead of trying to prevent it. There is no cover
  -- pushed over what just arrived any more (round 13 deleted it): a partied
  -- player's wait runs invisibly behind the engine's own encounter, which is
  -- why a player who is not in a party -- or whose partner is on some other
  -- map -- never notices any of this happened, or is told once and left to
  -- fight what is already on screen.
  --
  -- src/Coop.lua's onTrainerBattle / onWildEncounter is where the answers
  -- diverge, and their headers explain what the co-op path does with the
  -- battle it took. Both refuse an off-map partner outright now; wild's
  -- divert is otherwise the same same-map auto-join into coop_wild, else the
  -- engine wild is left alone.
  -- Gen 2's ui/gen2/BattleState has no `.kind` (Gen 1 BattleState does).  The
  -- fight shape lives on `state.battle` instead: `.wild` / `.trainer`.  Stamp
  -- Gen1-shaped aliases so Coop's onTrainerBattle / onWildEncounter and
  -- consume()'s onFinish path keep working without a Gen2 fork at every gate.
  local function stampGen2FightAliases(state)
    local battle = state.battle
    if type(battle) ~= "table" then return end
    if state.kind == nil then
      if battle.wild then
        state.kind = "wild"
      elseif battle.trainer then
        state.kind = "trainer"
      end
    end
    if state.kind == "trainer" and battle.trainer then
      if state.oppClass == nil then
        state.oppClass = battle.trainer.classId or battle.trainer.class
      end
      if state.trainer == nil then
        state.trainer = battle.trainer
      end
    end
    if state.enemyParty == nil and battle.enemyParty then
      state.enemyParty = battle.enemyParty
    end
    -- Gen 2 keeps the face on enemyTrainerImage; CoopBattle reads trainerPic.
    if state.trainerPic == nil and state.enemyTrainerImage then
      state.trainerPic = state.enemyTrainerImage
    end
    -- Gen 2 finishes via onDone; Coop.consume calls onFinish.  Alias, keep both.
    if state.onFinish == nil and type(state.onDone) == "function" then
      state.onFinish = state.onDone
    end
  end

  -- One encounter, offered to co-op and then to solo.
  --
  -- Both diverts answer the same question the same way -- true means "this
  -- fight is mine now, the engine's battle is buried and I will hand it its
  -- result", false means "not mine, leave it completely alone" -- so the order
  -- below *is* the policy: co-op first, on exactly the terms it has always
  -- had, and solo only over what co-op handed back. A partnered player with a
  -- partner standing on this map never reaches the second call, whatever the
  -- SOLO BATTLES row says.
  --
  -- Co-op is only ever called when the transport is ready, which is where the
  -- gate that used to guard this whole listener now lives. Solo has no
  -- transport to be ready -- a player with no hub at all is the population it
  -- was written for -- so it sits outside that gate, and outside it is the
  -- only place it could sit.
  --
  -- The pcall around each is the posture this listener has had since the co-op
  -- divert landed: a divert that throws warns, names what the player should
  -- expect instead, and leaves the engine's own battle -- already on screen --
  -- to be fought. A throw is deliberately *not* read as a refusal: co-op may
  -- have claimed the encounter before it failed, and a second screen over a
  -- battle that already has one is a worse ending than the ordinary fight the
  -- warning just promised.
  local function offerFight(state, mapId, connected, kind)
    local taken = false
    if connected then
      local ok, err = pcall(function()
        if kind == "trainer" then
          taken = coop:onTrainerBattle(ctx.game, state, mapId) == true
        else
          taken = coop:onWildEncounter(ctx.game, state, mapId) == true
        end
      end)
      if not ok then
        if kind == "trainer" then
          mod.log:warn("the co-op prompt failed (%s); this trainer is fought "
            .. "the ordinary way -- the battle itself is unaffected",
            tostring(err))
        else
          mod.log:warn("the party wild divert failed (%s); this encounter is "
            .. "fought the ordinary way -- the battle itself is unaffected",
            tostring(err))
        end
        return
      end
      if taken then return end
    end
    -- Silent when it declines, always: SoloBattle returns false for a row that
    -- is off, a battle kind it does not model (Safari, the ghost, the old
    -- man's demo) and a party it could not describe, and in every one of those
    -- cases nothing has happened from where the player is standing -- the
    -- engine's battle is on screen and about to be fought exactly as it always
    -- was. Only a throw is worth a line.
    local ok, err = pcall(function()
      if kind == "trainer" then
        solo:onTrainerBattle(ctx.game, state, mapId)
      else
        solo:onWildEncounter(ctx.game, state, mapId)
      end
    end)
    if not ok then
      mod.log:warn("the solo battle divert failed (%s); this %s is fought on "
        .. "the game's own battle screen instead -- the battle itself is "
        .. "unaffected; turn SOLO BATTLES off in the mod manager (F10) if it "
        .. "keeps happening", tostring(err),
        kind == "trainer" and "trainer" or "encounter")
    end
  end

  -- Gen 3: the step encounter's own hook (see "Gen 3: taking the cart's
  -- fights over" above). Registered on a Gen 3 boot only: on Gen 1 / Gen 2 a
  -- wrap here would put the encounter path onto the hooked branch for a hook
  -- that has nothing to do there.
  if Gen3.active() then
    gen3Divert.on = true
    mod.hooks:wrap("encounter.roll", function(next, tbl, rollCtx)
      local enc = next(tbl, rollCtx)
      if enc == nil then return nil end
      gen3Divert.rolled = false
      local want = wantsDivert3("wild", rollCtx and rollCtx.mapId)
      if want then
        local ok, taken = pcall(divertWild3, enc, rollCtx, want)
        if not ok then
          mod.log:warn("the wild divert failed (%s); this encounter is fought "
            .. "the ordinary way", tostring(taken))
        elseif taken then
          return nil
        end
      end
      -- Handed back: the step starts the cart's fight with it in a moment,
      -- through BattleBridge.startWild -- which the start wrap must not offer
      -- a second time.
      gen3Divert.rolled = true
      return enc
    end)
  end

  mod.events:on("screen.pushed", function(payload)
    local state = payload and payload.state
    if not state then return end
    -- Read once and handed down, so the two branches below cannot disagree
    -- about whether there was a hub at the moment the fight started.
    local connected = transport:isReady()
    -- Nothing to offer anybody: no connection for co-op and the row off for
    -- solo. Two field reads and a return on every screen a disconnected copy
    -- with the row off ever pushes -- a menu, a text box, the pause screen --
    -- and it leaves without touching the pushed state at all.
    if not connected and not solo:isOn() then return end
    stampGen2FightAliases(state)
    local current = World.current()
    local mapId = current and current.mapId
    if state.kind == "trainer" or state.kind == "wild" then
      offerFight(state, mapId, connected, state.kind)
    end
  end)

  -- Palette zones for mediated battle screens (1v1 and 2-on-2).
  --
  -- Game.lua prefers a top state's sgbPalettes when present (MediatedBattle
  -- supplies that). This hook still covers CoopBattle, which only exposes
  -- zones(), and backs 1v1 if a build ever relies on the hook alone.
  --
  -- Without the opt-out, OG / CLASSIC invent a GRAYS whole-screen remap over
  -- already-paletted pics -- pink paper and black outlines on one client while
  -- another (different COLORS mode) looked fine. WideBattle takes the same
  -- `colors = false` escape for the same reason.
  mod.hooks:wrap("render.zones", function(next, game, zones)
    local out = next(game, zones)
    local top = game and game.stack and game.stack:top()
    -- CoopBattle has .sim; MediatedBattle has .refreshSlotSprite.
    if top and top.zones and (top.sim or top.refreshSlotSprite) then
      local ok, mine = pcall(top.zones, top)
      if ok and mine then return mine end
    end
    return out
  end)

  -- One committed step's speed.  The engine asks once per step, never per
  -- frame, and floors whatever comes back to at least 1.
  --
  -- Not gated on being connected: running is a movement feature that the
  -- network happens to report, not a multiplayer one, so it works the same
  -- in a single-player game with the hub switched off. What crosses the wire
  -- is only the flag recorded here.
  --
  -- The flag is "this step was fast", not "B was held": a bike step is fast
  -- without a sprint and without this wrap changing its speed at all, so it
  -- is ORed in below. Reading onBike out here rather than inside runSpeed is
  -- what keeps it true of the step whatever runSpeed decided -- including
  -- the failure branch, where the pace is still known even though the speed
  -- was not -- and the type test is what stops a moveCtx of an unexpected
  -- shape turning a field read into a throw of its own.
  mod.hooks:wrap("movement.speed", function(next, frames, moveCtx)
    local onBike = type(moveCtx) == "table" and moveCtx.onBike == true
    local ok, speed, sprint = pcall(runSpeed, frames, moveCtx)
    if not ok then
      -- pcall has put the error where the speed would have been. Whatever
      -- went wrong, the step still has to happen at *some* speed, and the
      -- honest one is the speed we were handed.
      if not runSpeedWarned then
        runSpeedWarned = true
        mod.log:warn("could not work out a running speed (%s); walking this "
          .. "step -- turn B TO RUN off under START > OPTIONS if it repeats",
          tostring(speed))
      end
      M.fastNow = onBike
      return next(frames, moveCtx)
    end
    M.fastNow = sprint == true or onBike
    return next(speed, moveCtx)
  end)

  -- The two things this mod draws over a finished frame: the nameplates that
  -- annotate the world, and the toasts that annotate the session.
  --
  -- Neither is behind an option any more.  A nameplate only appears when
  -- another player is standing in front of you, and a toast only when
  -- something happened -- so the switch that used to gate them was a switch
  -- for turning off the only evidence that anyone else is in the game.
  --
  -- Toasts last, so a line the player is meant to read is never underneath a
  -- nameplate: they share the top-left corner in the fallback layout, and the
  -- transient one has to win.
  --
  -- Gen 3 hands this hook a thinner viewport and one extra job.  Game3's
  -- _drawHud builds it from Display.fit with no dpiX / dpiY (Gen 1 and
  -- Gen 2 carry both), so they are filled with 1 -- the letterbox scale is
  -- already the whole of the pixel ratio there -- before anything reads them.
  -- And the widescreen battle states Gold draws through its own seam are
  -- drawn from here on Gen 3 (Gen3Ui.drawWidescreen): render.hud is the one
  -- window-space surface a Game3 frame offers, and it runs after the 240x160
  -- UI pass, so an arena drawn here sits over the stack layer that is
  -- holding the field still underneath it.  Nameplates and toasts come after
  -- it, as they come after Gold's arena.  It also fires on the title screen
  -- there, which every draw below already answers with nothing.
  mod.hooks:wrap("render.hud", function(next, game, viewport)
    local result = next(game, viewport)
    if Gen3.active() then
      if type(viewport) == "table" then
        if viewport.dpiX == nil then viewport.dpiX = 1 end
        if viewport.dpiY == nil then viewport.dpiY = 1 end
      end
      drawWidescreen3(viewport)
    end
    overlay:draw(game, viewport)
    toast:draw(viewport)
    return result
  end)

  -- The rest of the character, for the three screens the sprite catalog does
  -- not reach: the battle back pic, the trainer card and Oak's intro all ask
  -- Sprites.playerPath for a pic, and this hook is the last word on what it
  -- answers. Only while you are wearing one of the mod's own characters --
  -- Cast.pic returns nil for every vanilla id, so picking COOLTRAINER still
  -- fights as Red, exactly as it always has.
  --
  -- Decorating after next() rather than instead of it: a mod that replaced
  -- the pic for a reason of its own still runs, and still wins whenever this
  -- player is not wearing a NIRE.
  mod.hooks:wrap("player.sprite", function(next, path, ctx)
    local drawn = next(path, ctx)
    local mine = Cast.pic(M.wornLook(), ctx and ctx.side)
    return mine or drawn
  end)

  mod.hooks:wrap("ui.start_menu.items", function(next, game, items)
    local out = next(game, items)
    if type(out) ~= "table" then return out end
    -- Gen 3 rows are { id, label, onSelect(game, session) } with ROM-text
    -- labels; see gen3StartRows for the anchor and where the row is left out.
    if Gen3.active() then return gen3StartRows(out) end
    return mod.ui.insertBefore(out, "SAVE", {
      label = "MMO",
      -- Gen 2 Menu Account draws desc for the highlighted row; without it the
      -- previous entry's box stays on screen when the cursor lands on MMO.
      desc = { "Play with", "friends" },
      onSelect = function()
        -- Gen 1's StartMenu pops itself before onSelect; Gen 2's leaves the
        -- menu under the mod row. Pop it first so MAIN's cancel reopens one
        -- StartMenu with a real onClose, instead of stacking a second
        -- Gen2StartMenu that cannot leave the stack (Ui.reopenStartMenu).
        if Gen.generation(game) == 2 and game and game.stack
            and type(game.stack.top) == "function" then
          local top = game.stack:top()
          if top and type(top.close) == "function"
              and type(top.onClose) == "function" and top.list ~= nil then
            pcall(function() top:close() end)
          end
        end
        pushScreen(game, Ui.SCREEN.MAIN)
      end,
    })
  end)

  -- A warp is the one movement the tile-by-tile presence stream cannot
  -- describe, so it is announced the moment it lands instead of waiting for
  -- the next interval.
  mod.events:on("player.warped", function() pushPresence(true) end)
  mod.events:on("map.entered", function() enteredMap() end)

  -- Facing a remote player and pressing A opens the same menu the roster
  -- does.  The engine's talkTo has already run by this point and found
  -- nothing to say (these NPCs carry no text), so this adds the interaction
  -- rather than replacing one.
  --
  -- Gen 2 nuance: World:interactBody only emits kind="npc" when the object
  -- has a scriptKey. Avatar NPCs are scriptless, so Gold falls through to
  -- kind="none" after freezing them -- still the face-cell coords. Accept
  -- both; roster:at decides whether a remote player is there.
  --
  -- Gen 3 reaches here with kind="npc" at the avatar's own cell
  -- (src/core/game3/field.lua raises it after world.talk for an object that
  -- has a script; src/Avatars.lua gives every avatar one and answers that
  -- talk itself, so the cart runs nothing), which is the same lookup.
  mod.events:on("world.interacted", function(payload)
    -- An A-press is a human deciding to press A, which is the least
    -- predictable timing this process ever sees; it goes into the pool
    -- before anything else here can return early.
    stirEntropy(0)
    if not payload then return end
    if payload.kind ~= "npc" and payload.kind ~= "none" then return end
    if not transport:isReady() then return end
    local player = ctx.roster:at(payload.mapId, payload.x, payload.y)
    if player and ctx.game then
      pushScreen(ctx.game, Ui.SCREEN.ACTIONS, { playerId = player.id })
    end
  end)

  -- A ranked battle just ended, so tell the hub how it went.
  --
  -- The engine's own event, carrying the state that finished and the result
  -- its simulation reached -- so what is reported is what the game decided,
  -- not what this mod thought was happening. Sessions matches the state
  -- against the one it handed over, so a wild encounter or a cable-club link
  -- fought while connected reports nothing.
  --
  -- The same event carries the second half of this, and the two are kept in
  -- one listener rather than two so that the order is stated rather than left
  -- to registration: the ranked report claims the battle from Sessions, which
  -- is what spends it, and the party line below reads the battle without
  -- claiming anything -- which is why a link battle is ruled out by name in
  -- there rather than by whether a claim succeeded.
  mod.events:on("battle.ended", function(payload)
    if not (payload and payload.battle) then return end
    ctx.soloTip:battleEnded(payload)
    -- A co-op fight's own end (CoopField's Stand:announce3): everybody who
    -- would be told was in it.
    if payload.battle.rbyMmoCoop then return end
    if not transport:isReady() then return end
    M.reportBattle(payload.battle, payload.result)
    M.narrateBattle(payload.battle, payload.result)
  end)

  -- A capture, told from the catch rather than from the battle that ended.
  --
  -- This is the event that knows what was caught; battle.ended's "caught"
  -- result says only that the battle stopped that way, and by then the
  -- interesting half is a nickname prompt away from being renamed. One
  -- capture is one line on a partner's screen, which is why narrateBattle
  -- answers to nothing but a win and a loss.
  mod.events:on("pokemon.caught", function(payload)
    if not transport:isReady() then return end
    M.narrateCatch(payload)
  end)

  -- Leaving to the title screen or loading another save must not leave a
  -- stale roster pointing at a world that is gone -- and if this copy was
  -- hosting, the listener has to come down with it rather than serving a
  -- world nobody is standing in. The character goes with the save too: the
  -- one being loaded may have chosen somebody else, or nobody.
  --
  -- Gen 3 raises save.loaded *after* the continue's map.entered (see
  -- enteredMap), so the map-entry work that teardown just undid -- the look
  -- above all -- is done again once it has run, if the field is already up.
  mod.events:on("save.loaded", function()
    M.saveLoaded()
    if Gen3.active() and World.current() then enteredMap() end
  end)

  -- NEW GAME needs the very same resync, and it does not announce itself the
  -- same way: starting a fresh file emits save.created, never save.loaded, so
  -- listening for one alone leaves the other world half torn down. It matters
  -- here because the overworld keeps *one* player entity for the life of the
  -- process -- setMap only builds a new one when it has none -- so a stash
  -- taken before QUIT is still standing after the title screen, and the mod's
  -- own renderer still on the player. The fresh save has chosen nobody, and
  -- dropping the stash is what lets that non-choice be honoured instead of
  -- refreshLook re-wearing the last game's character on the first map.
  mod.events:on("save.created", function() M.saveLoaded() end)

  mod.exports.isConnected = M.isConnected
  mod.exports.isHosting = M.isHosting
  -- Drivers (and any peer mod) leave the same way the LEAVE row does —
  -- intentional teardown, not a dropped transport.
  mod.exports.leave = function() return M.leave() end
  -- nil unless this copy is hosting; a mod that wants to show the address
  -- somewhere of its own should not have to reach into HostServer for it
  mod.exports.hostAddress = function() return M.isHosting() and server:address() end
  -- The hubs this copy has been welcomed by, in the order SERVERS draws them.
  -- The rows and not the store, so nothing outside this mod can rename or
  -- evict what the player collected -- and so the end-to-end driver can assert
  -- that connecting actually recorded a hub, which is otherwise only visible
  -- by opening a menu.
  mod.exports.servers = function() return servers:list() end
  -- Which hub this copy dials on the way into a game, or nil. The key rather
  -- than the row, because that is the whole of the setting -- and because it
  -- is the one thing about auto-join a test can read without a world: whether
  -- it *fired* is visible in isConnected, but whether it was ever armed is
  -- otherwise only visible by opening a menu.
  mod.exports.autoJoinServer = function() return servers:autoJoinKey() end
  mod.exports.players = function() return ctx.roster:sorted() end
  -- The people this copy keeps on the hub it is on, newest friend first --
  -- rows, never the store, so nothing outside this mod can add to or empty
  -- what the player agreed to. Empty offline, because a friends list is a fact
  -- about one hub and there is no hub to have one on. The end-to-end driver
  -- reads it to tell "the ask was accepted" from "the box appeared".
  mod.exports.friends = function() return friends:list() end
  -- Who you are travelling with, you included, in the order the hub listed
  -- them -- empty when you are not in a party. The end-to-end driver reads
  -- this to tell "the invite was accepted" from "the box appeared".
  mod.exports.party = function() return party:list() end
  -- Leave the standing party the same way the PARTY > LEAVE row does. The
  -- Gen2 e2e falls back here when Start → MMO → PARTY is unscannable after a
  -- long fight stack (same role as exports.leave when LEAVE misses).
  mod.exports.leaveParty = function() return party:leave() end
  -- Co-op, as the end-to-end driver has to be able to read it: whether this
  -- client is standing at a fight waiting, what its partner is offering, and
  -- the plan the last agreement produced. Three separate answers because the
  -- three failures they catch are separate -- an offer that was never sent, an
  -- offer that arrived and was never shown, and an agreement that was reached
  -- and never handed over.
  mod.exports.coopWaiting = function()
    local waiting = coop.waiting
    if not waiting then return nil end
    return { battle = waiting.battle, label = waiting.label, map = waiting.map }
  end
  mod.exports.coopOffer = function()
    local offer = coop:pendingOffer()
    if not offer then return nil end
    return {
      from = offer.from, name = offer.name,
      battle = offer.battle, label = offer.label,
      -- Where the fight is, and what kind it is. `map` is the gate the
      -- overlay's "!" is placed behind (src/Overlay.lua's offerMark): without
      -- it a driver watching the bubble can see it appear but not that it
      -- appeared for the right reason. `npcId` renders nothing -- the mark
      -- anchors to the waiter's avatar, never to a ROM-derived object -- and is
      -- carried only so a failed synthetic finish can be diagnosed against the
      -- id the plan actually named.
      map = offer.map, mode = offer.mode, npcId = offer.npcId,
    }
  end
  mod.exports.coopPlan = function() return coop.lastPlan end
  -- The four-way PARTY BATTLE ask, while it is in flight.
  --
  -- One player asks and the other three are put a question; the asker is
  -- never asked. Without this there is no way for a test to tell "the ask
  -- reached all three" from "the ask reached nobody and the battle started
  -- for an unrelated reason", nor to see a refusal clear it -- both of which
  -- are the whole of the four-way handshake.
  mod.exports.coopAsk = function()
    local ask = coop.ask
    if not ask then return nil end
    return { role = ask.role, name = ask.name, side = ask.side }
  end
  -- Whether the 2-on-2 screen ever failed to draw.
  --
  -- draw() is guarded so a broken renderer cannot stop the game, and that
  -- guard is exactly why this export has to exist: without it a layout bug
  -- degrades to one log line and a blank battle, and an end-to-end run sails
  -- past it green. That is precisely what happened -- a dangling PANEL_POS
  -- drew nothing for a whole battle and the run never said so.
  -- How the last co-op battle held together on the wire: turns missed, and
  -- turns that arrived but left this copy disagreeing with the host. Both
  -- should be zero on a healthy connection, and both are silent by design --
  -- the battle recovers rather than stopping -- so without an export nothing
  -- could ever assert they did not happen.
  mod.exports.coopSync = function()
    local state = coop.state
    return {
      gaps = (state and state.gaps) or 0,
      desyncs = (state and state.desyncs) or 0,
      resyncs = (state and state.resyncs) or 0,
      -- How many experience awards this copy actually applied.
      --
      -- Exp is the one part of a refereed fight with no visible artefact a
      -- driver can wait for: the referee emits facts (it holds no species
      -- table and can never price a faint), the client prices them, and the
      -- result lands in a save field. Watching `save.party[i].experience`
      -- climb is weaker than it looks -- it would pass on a fight that never
      -- emitted anything and would *fail* on one that ended by catch, where
      -- paying nothing is right. This is the count of awards applied, which
      -- is the fact an e2e wants to assert. Zero offline and zero in the
      -- non-paying modes (1v1, coop_pvp) by design.
      --
      -- **Unlike its siblings above, this one survives the fight.** They read
      -- `coop.state`, which is nil the moment the battle leaves the stack, so
      -- they answer 0 for the whole window in which somebody would naturally
      -- ask. `Coop.finish` latches this count on the way out, so a caller can
      -- read it during the fight OR after it and get the same number.
      expPaid = (state and tonumber(state.expPaid))
        or (coop and tonumber(coop.lastExpPaid)) or 0,
    }
  end
  mod.exports.coopDrawFailed = function()
    return coop.state ~= nil and coop.state.drawFailed or false
  end
  mod.exports.say = function(scope, text, to) return M.say(scope, text, to) end
  -- ranked PVP: this player's points, and the hub's top ten as last asked
  -- for. A mod that wants a leaderboard of its own reads these rather than
  -- inventing a second scoring system.
  mod.exports.points = function() return myPoints end
  mod.exports.isRanked = function() return rankedHere end
  mod.exports.ranking = function() return ranking end
  -- Whether the hub this copy is on treats it as an operator's connection.
  -- False offline, false on every hub that was joined with a player code --
  -- a mod building an operator feature gates on this rather than on a list
  -- of names it keeps itself.
  mod.exports.isAdmin = function() return myAdmin == true end
  mod.exports.requestRanking = function() return M.requestRanking() end
  -- newest last, same order the chat screen scrolls
  mod.exports.chat = function() return ctx.chat:recent() end
  -- Where each remote player is according to the roster, and where their
  -- avatar actually stands. The two diverging is the signature of the
  -- avatar layer falling behind the network, which is invisible from the
  -- roster alone -- the end-to-end driver reads this to tell the two apart.
  mod.exports.traceAvatars = function(on) Avatars.TRACE = on and true or false end
  mod.exports.overlayState = function() return overlay:state() end
  -- What is in the corner right now, and what the last draw of it decided.
  --
  -- The queue is the only record a toast leaves: it is not a screen anything
  -- can be pushed onto and it is gone five seconds later, so without this the
  -- one way to assert that a chat line, an arrival or a partner's battle
  -- actually reached the player would be reading pixels off a screenshot.
  -- A copy of the lines, never the queue itself -- a reader that held the
  -- live list could age or empty it by accident.
  mod.exports.toasts = function() return ctx.toast:state() end
  -- Whether a trade/battle ask is sitting unanswered on this client, and
  -- whether a fight is on screen (or a co-op handoff is in flight). The
  -- invite-refuse e2e reads both: a request that arrived mid-fight must
  -- leave neither an incoming prompt nor a held ask.
  mod.exports.hasIncomingRequest = function()
    return sessions.incoming ~= nil
  end
  mod.exports.isFighting = function()
    return sessions:inFight(ctx.game)
  end
  mod.exports.isSessionBusy = function()
    return sessions:isBusy()
  end
  -- what this player looks like in their own game, for tests and for a mod
  -- that wants to know
  mod.exports.myLook = function() return M.spriteChoice() end
  -- What you are wearing rather than what you picked -- nil until a look is
  -- actually on the player, which happens offline too once a character has
  -- been chosen. The end-to-end driver reads this to tell "the character was
  -- chosen" from "the character is actually being worn", which is the
  -- difference the battle and trainer-card pics hang off.
  mod.exports.wornLook = function() return M.wornLook() end
  mod.exports.avatarState = function()
    local out = {}
    for _, player in ipairs(ctx.roster:sorted()) do
      local ax, ay = ctx.avatars:cellOf(player.id)
      out[#out + 1] = {
        id = player.id, name = player.name, map = player.map,
        rosterX = player.x, rosterY = player.y,
        avatarX = ax, avatarY = ay,
        spawned = ctx.avatars.spawned[player.id] ~= nil,
        walking = ctx.avatars:isWalking(player.id),
        -- the roster's word, not the NPC's: this is what the sender said
        -- about the pace of their own last step, which is what the drivers
        -- assert on
        fast = player.fast and true or false,
        -- Who this avatar is drawn as. The roster's word again, and honest
        -- about it: the avatar layer bakes the sprite in at spawn and is
        -- rebuilt whenever this value moves (Avatars:refresh), so for a
        -- spawned player the two agree by construction -- what the roster
        -- says is what was last spawned with. The one gap is a sprite this
        -- game's catalog does not carry, which spriteFor draws as the
        -- fallback while the roster keeps the id its owner actually chose.
        -- Read it beside `spawned`: a character change is only on screen
        -- when both have moved.
        sprite = player.sprite,
        avatarMap = ctx.avatars.mapId,
      }
    end
    return out
  end
end

M.ctx = ctx
M.transport = transport

return M
