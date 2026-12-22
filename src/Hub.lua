-- The hub, as pure logic.
--
-- This is the same relay `server/hub.js` implements, ported to Lua so a
-- player can host from inside the game. It owns who is connected, where
-- they last said they were, which two players are paired, and the player
-- cap the host chose. Trade still runs inside the two clients on the
-- engine's own link code, and its `mmo.relay` payloads pass through unread.
--
-- **Battle does not.** From PROTOCOL 10 a battle this hub brokers is
-- resolved *here*, by BattleSim/Turn (Gen1), BattleSim2/Turn (Gen2) or
-- BattleSim3/Turn (Gen 3: FireRed, LeafGreen, Emerald -- PROTOCOL 30) per
-- `opts.generation`, and the clients receive an ordered stream of events
-- they draw rather than rolling their own. The mediated-battles section
-- below is that plumbing, and server/lib/relay.js runs the same one over
-- the same message types -- a client cannot tell which of the two hosting
-- paths refereed its fight.
--
-- **No sockets appear anywhere below.** Everything talks to *peer handles*
-- -- any table answering `:send(msg)` and `:close()`. `HostServer` supplies
-- socket-backed ones; the host's own client supplies an in-process one; the
-- suite supplies fakes. That is what lets the cap, the scope routing and
-- the session pairing be tested under plain luajit, which has no luasocket
-- and no LOVE.
--
-- Every hub carries a join code.  Hello is answered with a nonce and the
-- peer owes an HMAC of it keyed by the code (plan §3.2); the code itself
-- never crosses the wire, and a peer that has not answered is on nobody's
-- roster.  server/lib/relay.js runs the same handshake message for message,
-- so a joining client cannot tell the two hosting paths apart.
--
-- This file will still build a hub with no code, and that is on purpose:
-- it is pure logic, and the uncoded path is the only way the suite can
-- exercise admit-at-hello alongside admit-after-challenge under plain
-- luajit.  **Only the suite may make one.**  Every hub a player can reach
-- comes from HostServer:start, which refuses outright without a code, so
-- an uncoded hub means "a fixture", never "a LAN game left open" -- there
-- is no longer any way for a host to ask for one.
--
-- Everything arriving here is untrusted -- it comes from another player's
-- process, and a modified one is a normal thing to meet -- so every field
-- is re-derived through Wire before it is believed.

local need = ...
local Config = need("Config")
local Wire = need("Wire")
local Sha256 = need("Sha256")
local Rank = need("Rank")
local TypeShare = need("BattleSim/TypeShare")

-- Wave 2 T2d: pick the mediated-battle twin at Hub.new from hub generation.
-- Gen1 (default) keeps BattleSim; Gen2 never loads Gen1 Turn for refereeing.
-- Gen 3 referees on BattleSim3, whose bag catalog is Items.bagEffect keyed by
-- numeric pret item id -- Wire.effectsFor(3) puts it behind the one
-- `itemEffect` the bag paths below call, the same adapter Wire proves an
-- upload against, so the proof and the spend read one table.
local function battleSimFor(generation)
  if generation == 3 then
    return need("BattleSim3/Turn"), Wire.effectsFor(3)
  end
  if generation == 2 then
    return need("BattleSim2/Turn"), need("BattleSim2/Effects")
  end
  return need("BattleSim/Turn"), need("BattleSim/Effects")
end

local M = {}
M.__index = M

-- ------- the entropy pool
--
-- Both credentials this mod mints are drawn from here: the challenge nonces
-- below, and the join code src/Client.lua offers on the HOST screen.  One
-- pool, because they are one process's worth of unpredictability and
-- splitting it would halve both.  It lives in this file rather than one of
-- its own because Client already reaches Hub (through HostServer) while Hub
-- must never reach Client -- this is the only side of that edge a shared
-- pool can sit on without a cycle.
--
-- **What it is.** A 256-bit SHA-256 state that varying material is folded
-- into over the whole session -- frame durations, os.clock() and its
-- deltas, live heap size, love.math.random() where it exists, the timing of
-- the player's own button presses -- plus a short burst of os.clock()
-- scheduling jitter taken at the moment of a draw.  Every draw hashes the
-- state with a counter and then ratchets the state forward, so no two draws
-- repeat and a leaked draw does not give up the state that made it.
--
-- **What it is not: a CSPRNG.** There is no such source reachable from a
-- mod that declares only `network` -- LOVE ships no randomBytes,
-- love.math.random is a seeded xorshift, and /dev/urandom would mean a
-- filesystem permission this mod does not have.  Honest numbers, since the
-- format of a join code implies 80 bits and this does not deliver them:
--
--   * Drawn cold, before anything has been stirred in, the pool holds only
--     an instantaneous sample -- heap size, a fresh table's address, the
--     wall clock to the second, the CPU clock.  That is roughly 35-45 bits
--     against someone who knows the machine and roughly when it started.
--   * Drawn from a game that has been playing for even a few seconds, the
--     pool has absorbed hundreds of frame-timing and clock samples whose
--     low microseconds are genuine scheduling noise.  The input entropy
--     there runs well past 80 bits; what we are willing to *claim* is 64,
--     because the per-sample jitter is an estimate rather than a
--     measurement and nothing here health-tests the pool.
--
-- So: substantially better than one os.time() sample, and still not what a
-- hub facing the open internet should rely on -- that one is the dedicated
-- server in server/, whose nonces come from crypto.randomBytes.

local Entropy = {}
Entropy.__index = Entropy

-- Samples are parked in a table that is allocated once and written in place
-- for the life of the process: stirring happens on the game's fixed step,
-- and a hot path that allocates every frame is exactly what the engine's
-- rules forbid.  Four numbers a stir, 96 slots, so the fold -- which does
-- allocate, and hashes -- runs once every 24 stirs rather than every frame.
local POOL_SLOTS = 96
local STIR_WIDTH = 4
-- %.17g, not tostring: tostring rounds a double to 14 significant digits
-- and the low digits of a clock sample are the whole point of taking it.
local FOLD_FORMAT = string.rep("%.17g|", POOL_SLOTS)
local unpack = unpack or table.unpack

-- How far the draw-time burst goes: stop after this many observed clock
-- ticks, and never spin longer than the cap regardless.  On a platform
-- whose os.clock() has microsecond resolution this is tens of
-- microseconds; on one with a 10ms tick it falls out at the cap having
-- learnt nothing, which is a shrug, not a hang.
local BURST_TICKS = 32
local BURST_SPINS = 20000

-- The instantaneous sample a pool starts from, and all a cold draw has.
local function coldSample()
  local parts = {
    tostring(collectgarbage("count")),   -- live heap, in KB with a fraction
    tostring({}),                        -- where a fresh table landed
  }
  if os then
    if os.time then parts[#parts + 1] = tostring(os.time()) end
    if os.clock then parts[#parts + 1] = string.format("%.17g", os.clock()) end
  end
  return table.concat(parts, "|")
end

-- Both arguments are for the suite, and the game passes neither: `seed`
-- starts two pools in the same state, and `clock` drives the draw-time
-- burst off something repeatable.  Together they make a pool a pure
-- function of what is stirred into it, which is what lets the suite prove
-- the stirred material is what makes two pools' draws differ -- the exact
-- property the one-instantaneous-sample code this replaced did not have.
function Entropy.new(seed, clock)
  local self = setmetatable({
    state = nil,
    samples = {},
    cursor = 0,
    stirs = 0,
    draws = 0,
    clockFn = type(clock) == "function" and clock or (os and os.clock),
  }, Entropy)
  for i = 1, POOL_SLOTS do self.samples[i] = 0 end
  self.state = Sha256.bytes("rby_mmo/entropy/1|"
    .. (type(seed) == "string" and seed or coldSample()))
  return self
end

-- Fold the parked samples into the state.  Slots untouched since the last
-- fold simply go round again; re-hashing a value cannot subtract from what
-- the state already knows.
function Entropy:fold()
  if type(self.state) ~= "string" then return end
  local mixed = Sha256.bytes(self.state
    .. string.format(FOLD_FORMAT, unpack(self.samples, 1, POOL_SLOTS)))
  if type(mixed) == "string" then self.state = mixed end
  self.cursor = 0
end

-- Four numbers, written in place.  Callers pass whatever varies cheaply
-- where they stand; nil counts as zero rather than being an error, because
-- a caller on a platform missing one of its sources should keep stirring
-- the others rather than stop.
function Entropy:stir(a, b, c, d)
  local samples, n = self.samples, self.cursor
  samples[n + 1] = tonumber(a) or 0
  samples[n + 2] = tonumber(b) or 0
  samples[n + 3] = tonumber(c) or 0
  samples[n + 4] = tonumber(d) or 0
  n = n + STIR_WIDTH
  self.stirs = self.stirs + 1
  if n >= POOL_SLOTS then self:fold() else self.cursor = n end
end

-- Spin on os.clock() until it moves, a bounded number of times, stirring in
-- how long each move took to arrive.  The gap between two clock ticks is
-- scheduler noise, which is the one genuinely unpredictable thing a process
-- with no random device can still observe about the machine it is on.
function Entropy:burst()
  local clock = self.clockFn
  if not clock then return end
  local previous, ticks, spins = clock(), 0, 0
  while ticks < BURST_TICKS and spins < BURST_SPINS do
    spins = spins + 1
    local now = clock()
    if now ~= previous then
      ticks = ticks + 1
      self:stir(now, spins, ticks, now - previous)
      previous = now
    end
  end
end

-- `count` raw bytes off the pool, or nil plus a reason -- never a raise, so
-- a caller inside a mod callback can log it and name a remediation.  32 is
-- the ceiling because one draw is one SHA-256 output; nothing here wants
-- more, and stretching would be inventing a KDF nobody asked for.
function Entropy:bytes(count)
  local n = tonumber(count)
  if not n or n < 1 or n > 32 or n ~= math.floor(n) then
    return nil, "entropy: 1..32 bytes, asked for " .. tostring(count)
  end
  self.draws = self.draws + 1
  self:burst()
  self:fold()
  if type(self.state) ~= "string" then
    return nil, "entropy: the pool has no state to draw from"
  end
  local out = Sha256.bytes(self.state .. "|draw|" .. self.draws)
  -- Ratchet: the state that produced `out` is destroyed in the same breath,
  -- so recovering one draw says nothing about the next.
  local moved = Sha256.bytes(self.state .. "|step|" .. self.draws)
  if type(out) ~= "string" or type(moved) ~= "string" then
    return nil, "entropy: the pool could not be hashed"
  end
  self.state = moved
  return out:sub(1, n)
end

-- A join code in normalised form (no dashes -- Wire.formatCode puts those
-- in for display).  256 is exactly 8 * 32, so folding a byte into the
-- alphabet is even and no character is likelier than another.
function Entropy:code()
  local raw, why = self:bytes(Config.CODE_LEN)
  if not raw then return nil, why end
  local alphabet, out = Config.CODE_ALPHABET, {}
  for i = 1, Config.CODE_LEN do
    local index = raw:byte(i) % #alphabet
    out[i] = alphabet:sub(index + 1, index + 1)
  end
  return table.concat(out)
end

-- One pool per process, which is the point of a pool.  Client stirs this
-- one on every fixed step and draws join codes from it; every hub that is
-- not handed its own draws its nonces from it.
Entropy.shared = Entropy.new()

M.Entropy = Entropy

function M.new(opts)
  opts = opts or {}
  -- PROTOCOL 20 generation lock, 1, 2 or 3 (3 from PROTOCOL 30: FireRed,
  -- LeafGreen and Emerald share one Gen 3 hub).  Default 1 when omitted so
  -- existing Gen 1 fixtures and deploys keep working; Gen 2 and Gen 3 hubs
  -- MUST pass their generation (HostServer passes the boot's -- twin of
  -- server/lib/relay.js opts.generation).  Read with Wire.int rather than
  -- Wire.generation: this is the host's own number, not a stranger's hello,
  -- and a value outside 1..3 here is an embedding bug that the fixture
  -- default covers the same way the Node constructor does.
  local generation = Wire.int(opts.generation, 1, Wire.GENERATION_MAX) or 1
  local Turn, Effects = battleSimFor(generation)
  return setmetatable({
    limit = Config.clampPlayers(opts.maxPlayers),
    -- Absent is nil, never "": a hub with no code admits anyone who says
    -- hello, which is a fixture, not a hosting mode -- see the header.
    -- Re-normalised on the way in because a code that does not survive
    -- normalisation is a code no player could type; Wire.code is
    -- idempotent, so a caller that already normalised loses nothing by it.
    joinCode = Wire.code(opts.joinCode),
    generation = generation,
    -- Mediated-battle twin selected above; every open/turn path uses these.
    Turn = Turn,
    Effects = Effects,
    clients = {},     -- id -> client (greeted or not)
    count = 0,        -- connections
    players = 0,      -- of those, the ones that have been admitted
    sessions = {},    -- sessionId -> { a, b, kind }
    parties = {},     -- partyId -> { memberId, ... }
    -- Ranked PVP.  The board is what a rating *is* -- the hub owns it,
    -- because a client that owned its own score would simply write itself a
    -- better one -- and `matches` is the paperwork for one battle: who was
    -- in it and what each side has said about how it ended.  A caller may
    -- hand over a board that was loaded from somewhere (the dedicated hub
    -- does; a hosted game starts fresh each time it is opened).
    board = opts.board or Rank.newBoard(),
    matches = {},     -- sessionId -> { a, b, aName, bName, reports, endedAt }
    nextId = 1,
    nextSession = 1,
    nextParty = 1,
    -- The four-way PARTY BATTLE asks in flight: id -> { asker, sideA, sideB,
    -- everyone, answers, needed, startedAt }.  Kept here rather than on the
    -- asker because three other clients are holding a box for it, and a state
    -- four connections can invalidate belongs to the thing that outlives all
    -- four.
    coopAsks = {},
    -- id -> { clientId, ... }: who mmo.coop_relay fans out to. Separate from
    -- coopAsks because it starts where an ask *ends*, and outlives it.
    coopBattles = {},
    -- Paperwork for a party-vs-party co-op battle: id -> { pairs, reports,
    -- startedAt }. Kept apart from `matches` because a co-op battle is four
    -- reports rather than two, and folding them into one table would mean
    -- every settlement had to ask which shape it was looking at.
    coopMatches = {},
    -- The fights this hub is *running*: id -> the record openMediatedBattle
    -- builds. Keyed by the id the fight was already known under -- a session
    -- id for a 1v1, a co-op group id for a 2v2 -- rather than by an id of its
    -- own, because every message about a battle already carries one of those
    -- and a second numbering would be a mapping to keep in step for no gain.
    -- Those two numberings are minted by two counters that know nothing of each
    -- other, which is why each stamps a letter of its own on what it mints -- one
    -- table, two id spaces, and no way for the second "1" to land on the first's
    -- record.
    --
    -- A record exists from the moment the fight is agreed and holds nothing
    -- but a roster until a ruleset and every party arrive; `sim` is what says
    -- the hub has taken it over, and it is the flag every hard cut in this
    -- file is gated on.
    battles = {},
    -- Friend traffic the hub is holding for somebody who is not here.
    --
    -- nameKey -> { { kind, name, accept, at }, ... }, oldest first.  Keyed by
    -- *name* and not by connection, which is the whole reason this table
    -- exists: an ask whose target logs out before answering has to be asked
    -- again when they come back, and there is no connection left to hang it
    -- on.  See the friend handlers for what each kind is and why an answer is
    -- the only one the hub checks before passing on.
    friendHolds = {},
    friendHeld = 0,
    nextCoopAsk = 1,
    nextNonce = 0,
    -- The process-wide pool unless a caller hands over its own; only the
    -- suite does, so that two hubs can be started from identical pools and
    -- fed different material.
    entropy = opts.entropy or Entropy.shared,
    -- Optional. Called as onDrop(reason, clientId, total) the *first* time a
    -- relay payload is refused for a given connection, and never again for
    -- it. This file stays pure logic with no logger of its own, so the seam
    -- hands the fact to a caller inside a mod callback that can name a
    -- remediation -- and the once-per-connection rule is why it is safe to
    -- wire to a log at all: a peer that sends nothing but junk costs one
    -- line, not a flooded terminal.
    onDrop = opts.onDrop,
    -- Optional, same shape as onDrop: a handler that threw. Hub stays pure
    -- logic with no logger of its own, so the seam hands the fact to HostServer
    -- (or a suite) that can name a remediation. Mirror of relay.js handle()'s
    -- try/catch -- a Turn throw must not take the LAN host down with it.
    onHandlerError = opts.onHandlerError,
    clock = 0,
  }, M)
end

-- A refused relay payload used to be four bare `return`s. Trade and battle
-- ride that path and nothing else does, so a silent refusal there is a trade
-- that half-happened: one side applied it, the other never heard. Whatever
-- the cause turns out to be, it should never again be invisible.
local function noteDrop(self, client, reason)
  client.relayDrops = (client.relayDrops or 0) + 1
  if client.relayDrops == 1 and self.onDrop then
    self.onDrop(reason, client.id, client.relayDrops)
  end
end

-- Full means no room for another *player*. A connection that has not said
-- hello is not a player, and must not be able to hold a seat.
function M:isFull()
  return self.players >= self.limit
end

function M:pendingCount()
  return self.count - self.players
end

-- Is this playerId already seated on a ready connection?
function M:idInUse(playerId, except)
  if not playerId then return false end
  for id, other in pairs(self.clients) do
    if other ~= except and other.ready and other.id == playerId then
      return true
    end
  end
  return false
end

-- Rekey a pre-hello ephemeral id to the persistent playerId.
function M:rekeyClient(client, playerId)
  if not client or not playerId or client.id == playerId then return true end
  if self.clients[playerId] and self.clients[playerId] ~= client then
    return false
  end
  -- Keep the ephemeral accept-id as an alias index so callers that still hold
  -- the pre-hello id (HostServer) can find this client after rekey. Not stored
  -- in self.clients under both keys -- that would double-count.
  local oldId = client.id
  self.clients[oldId] = nil
  client.ephemeralId = oldId
  client.id = playerId
  self.clients[playerId] = client
  self.byEphemeral = self.byEphemeral or {}
  self.byEphemeral[oldId] = client
  return true
end

-- Resume a mediated fight paused in reconnect grace for this playerId.
function M:reattachBattle(client)
  if not client or not client.ready then return end
  for _, record in pairs(self.battles) do
    if record.sim and not record.settled then
      local member = false
      for _, mid in ipairs(record.memberIds or {}) do
        if mid == client.id then member = true; break end
      end
      if member and record.sim:reconnect(client.id) then
        client.battleId = record.id
        self:flushBattle(record)
        return
      end
    end
  end
end

-- Is this hub asking for a join code?  Unchanged in meaning, and still
-- asked rather than assumed, because a hub built without one is still a
-- thing this file can be handed -- by the suite, and by nobody else.  The
-- code itself stays here: nothing outside needs it, and the fewer places
-- hold it the fewer can leak it.
function M:requiresCode()
  return self.joinCode ~= nil
end

-- A fresh challenge nonce, 16 bytes as lowercase hex -- the same shape
-- server/lib/auth.js emits, so both hosting paths challenge identically.
--
-- The bytes come off the session's entropy pool (see its header for what
-- that is worth, and what it is not: it is not crypto.randomBytes, and the
-- comment above does not pretend otherwise).  The counter and the host's
-- uptime go in on top of the draw so that two nonces in one run cannot
-- collide even in the hypothetical where the pool repeats itself -- a
-- repeated nonce is the one failure that would reopen the replay window
-- this whole exchange exists to close.
function M:newNonce()
  self.nextNonce = self.nextNonce + 1
  local raw = self.entropy and self.entropy:bytes(Config.NONCE_HEX / 2)
  -- Both calls answer nil plus a reason rather than raising; the caller
  -- turns a nil nonce into a refusal the player can read.
  if type(raw) ~= "string" then return nil end
  local digest = Sha256.hex(raw .. "|" .. self.nextNonce .. "|" .. self.clock)
  if type(digest) ~= "string" then return nil end
  return digest:sub(1, Config.NONCE_HEX)
end

-- ------- plumbing

local function send(client, msgType, payload)
  if not client or not client.peer then return end
  local msg = {}
  if type(payload) == "table" then
    for k, v in pairs(payload) do msg[k] = v end
  end
  msg.type = msgType
  client.peer:send(msg)
end

-- Can this player be asked for a trade or a battle right now?
--
-- Two authorities, OR'd, because neither can see the whole answer.  The hub
-- owns the sessions it brokered and is the only party that can be trusted
-- about them; everything else that would bounce an invite -- a wild fight, a
-- trainer, a co-op handoff, an invite already on their screen -- happens
-- entirely inside one client and reaches here only because that client says
-- so.  Publishing the hub's half alone is what let a player in an ordinary
-- battle be listed as free, asked, and refused in the same second.
--
-- The client half is advisory and cannot be otherwise: a client that lies
-- says only "do not ask me", which is a thing it can already achieve by
-- refusing.  It is deliberately not consulted where a session is *started*
-- (see the REQUEST handler) -- that gate stays on the hub's own view, so a
-- stale flag costs at most one honest refusal rather than a battle nobody
-- could arrange.
--
-- Hub-owned occupancy is more than sessionId.  A 1v1 battle takes a session
-- *and* a battleId (SESSION_LEAVE keeps battleId through reconnect grace);
-- a co-op mediated fight takes coopBattleId and may never have a sessionId.
-- Leaving those out published a fighter as free, and REQUEST delivered a
-- second ask a modified client could accept.  Fight occupancy goes through
-- unsettledBattle so a stale pointer is healed the same way REQUEST /
-- startSession heal one, rather than publishing busy while an ask would
-- still be forwarded.  coopBattleId is occupancy on its own: the group can
-- outlive a cleared fight pointer.
local function hubBusy(hub, client)
  return client.sessionId ~= nil
      or client.coopBattleId ~= nil
      or hub:unsettledBattle(client) ~= nil
end

local function busyNow(hub, client)
  return hubBusy(hub, client) or client.busy == true
end

local function presenceOf(hub, client)
  return {
    id = client.id,
    name = client.name,
    sprite = client.sprite,
    map = client.map,
    x = client.x,
    y = client.y,
    facing = client.facing,
    busy = busyNow(hub, client),
    -- Whether, not which.  Everyone needs this -- it is what decides
    -- whether their menus offer to invite this player -- and nobody outside
    -- the party needs the id, so the id does not leave the hub.
    party = client.partyId ~= nil,
    -- One question only: was that step a fast one.  Not "why" -- a sprint on
    -- foot and a bike both cover a tile in 8 frames, so both set this and
    -- neither is told apart, which is all a watcher can draw anyway.  Like
    -- the client's half of busy, this hub cannot work it out: it never sees
    -- the B button or the bike, so the client is the only authority and this
    -- is what it last reported.
    fast = client.fast == true,
    -- The cart they said hello from (PROTOCOL 30), fixed for the session.
    -- With presence because it is how a viewer reads `sprite`: on a Gen 3
    -- hub a FireRed and an Emerald player draw from two graphics tables that
    -- share no player name.  Nil when the hello carried none.
    version = client.version,
    profile = client.profile,
    -- Carried with presence rather than with the card: a rating moves while
    -- the player is standing there, and the card is a snapshot of their
    -- hello. Every roster row and every trainer card reads this field.
    points = client.points or Config.RANK_START,
  }
end

-- Same broadcast startSession uses when a pairing opens: other players'
-- menus read the last MOVE, not the hub's live table, so a co-op fight
-- that never steps would otherwise stay listed as free until someone walked.
local function publishOccupancy(hub, memberIds)
  for _, memberId in ipairs(memberIds or {}) do
    local member = hub.clients[memberId]
    if member and member.ready then
      hub:broadcast(Wire.MOVE, presenceOf(hub, member), member.id)
    end
  end
end

function M:broadcast(msgType, payload, exceptId)
  for id, client in pairs(self.clients) do
    if id ~= exceptId and client.ready then send(client, msgType, payload) end
  end
end

-- One sentence, one place.  Both the courtesy refusal at hello and the
-- authoritative one in admit say it, and a player must not be able to tell
-- which of the two turned them away.
function M:fullMessage()
  return ("This hub is full (%d players)."):format(self.limit)
end

function M:refuse(peer, message)
  peer:send({ type = Wire.ERROR, message = message })
  peer:close()
end

-- Refuse someone who has a client record, and drop it in the same breath.
-- A connection turned away at hello will never become a player, so leaving
-- it in the table would hold a pending slot until the reaper came round.
function M:refuseClient(client, message)
  self:refuse(client.peer, message)
  self:drop(client)
end

-- ------- connection lifecycle

-- A peer that got this far has a socket (or a loopback) but has not said
-- hello yet, so it is not a player and does not appear on anyone's roster.
--
-- The player cap is therefore NOT applied here -- that is checked at hello.
-- Charging it on connect meant a peer that connected and said nothing held
-- a seat forever, so four silent sockets could lock everyone out of a
-- four-player game. What is bounded here is the number of un-greeted
-- connections, and update() reaps the ones that never introduce themselves.
--
-- `trusted` is the one exemption from the join code, and only HostServer's
-- in-process peer gets it: that handle is created inside this process and
-- cannot be reached from a socket, and challenging it would mean asking the
-- host to type the code they just chose in order to enter their own game.
function M:accept(peer, trusted)
  if self:pendingCount() >= Config.MAX_PENDING then
    self:refuse(peer, "Too many connections. Try again.")
    return nil
  end
  local client = {
    since = self.clock,
    id = tostring(self.nextId),
    peer = peer,
    trusted = trusted and true or false,
    ready = false,
    name = nil,
    sprite = Config.defaultSpriteFor(self.generation),
    map = nil, x = nil, y = nil, facing = "down",
    fast = false,     -- nobody arrives mid-stride; the first move says otherwise
    -- What the client last said about its own availability: a fight on its
    -- screen, an invite it is already holding.  Nobody arrives mid-battle
    -- either, and a client that never reports it stays askable -- which is
    -- exactly the behaviour every build before this one had.
    busy = false,
    sessionId = nil,
    pendingTo = nil,
    -- ...and what it asked for, so two asks that crossed can be told from a
    -- trade crossing a battle (see the REQUEST handler).
    pendingKind = nil,
    partyId = nil,
    partyPendingTo = nil,   -- the invite this client is waiting on an answer to
    lastChat = -math.huge,
    -- gated on the chat window too: it is prose on a partner's screen
    lastPartyEvent = -math.huge,
    lastSprite = -math.huge,   -- last mid-session character change
    -- gated on the same window: a friend ask is a modal on somebody else's
    -- screen, so it is rationed like the other things that are
    lastFriendAsk = -math.huge,
    hello = nil,      -- what it said, held until it is admitted
    nonce = nil,      -- the challenge it still owes an answer to
  }
  self.nextId = self.nextId + 1
  self.clients[client.id] = client
  self.count = self.count + 1
  return client
end

-- Take the seat: publish the presence captured at hello and tell everyone.
--
-- Reached straight from hello on a hub with no code, and from a passing
-- mmo.auth on one with a code.  It is the only way onto the roster, which
-- is the point: a peer that still owes an answer must not be visible to,
-- or addressable by, the players already in the game.
--
-- **The cap is charged here, so it is checked here.** Checking it only at
-- hello held on a hub with no code, where hello admits in the same breath,
-- and failed on one with a code: every peer that greeted while there was
-- room passed a check nobody repeated, then all of them answered and all of
-- them were seated -- six players on a hub built for two.  The hello check
-- stays as a courtesy, so a peer arriving at an already-full hub hears so
-- at once instead of after a challenge round trip, but this is the gate.
-- server/lib/relay.js puts its check in the same place for the same reason.
--
-- Returns true when the client was seated.
function M:admit(client)
  if self:isFull() then
    self:refuseClient(client, self:fullMessage())
    return false
  end
  local hello = client.hello or {}
  local playerId = hello.playerId
  if not playerId then
    self:refuseClient(client, "That player id can't be used here.")
    return false
  end
  if self:idInUse(playerId, client) then
    self:refuseClient(client, "You're already connected.")
    return false
  end
  if not self:rekeyClient(client, playerId) then
    self:refuseClient(client, "You're already connected.")
    return false
  end

  client.name = hello.name
  client.sprite = hello.sprite or Config.defaultSpriteFor(self.generation)
  client.version = hello.version
  client.profile = hello.profile
  client.map, client.x, client.y = hello.map, hello.x, hello.y
  client.facing = hello.facing or "down"
  client.hello, client.nonce = nil, nil
  client.ready = true
  -- PROTOCOL 16: playerId is the account-shaped identity. Everyone with a
  -- valid id scores; display name is cosmetic on the board.
  client.ranked = true
  client.mintedToken = nil
  self.board:seen(client.id, client.name, client.sprite)
  client.points = self.board:points(client.id)
  self.players = self.players + 1

  self:reattachBattle(client)

  local players = {}
  for id, other in pairs(self.clients) do
    if other.ready and id ~= client.id then
      players[#players + 1] = presenceOf(self, other)
    end
  end
  send(client, Wire.WELCOME, {
    id = client.id, players = players, points = client.points,
    ranked = true,
  })
  self:broadcast(Wire.JOIN, { player = presenceOf(self, client) }, client.id)
  -- Last, and after the welcome on purpose: a friend ask the hub has been
  -- holding is a box in front of this player, and a box needs a client that
  -- already knows who it is and which list it is answering from.  Also after
  -- the broadcast, so nothing that could throw sits between the join
  -- announcement and the rest of the game hearing it.
  self:flushFriendHolds(client)
  return true
end

function M:drop(client)
  if not client or not self.clients[client.id] then return false end
  self:endSession(client, "peer_left")
  -- Before endParty, deliberately: clearCoopOffer finds the partner *through*
  -- the party, so withdrawing after the party is gone would withdraw into
  -- nothing and leave the partner holding an offer for somebody who has left
  -- the game.
  self:clearCoopOffer(client, "gone")
  self:clearCoopAsks(client, "gone")
  -- A fight the hub is *running* does not end because one of its players
  -- vanished: it pauses on the reconnect grace and forfeits when that runs
  -- out.  leaveBattle answers true only in that case, and only then is the
  -- group left standing.  Everything else -- a fight still collecting parties,
  -- a co-op group on the legacy client-simulated path -- closes exactly as it
  -- always did, because the three left would otherwise keep relaying into an
  -- id that includes somebody who is not there.
  local fighting = self:leaveBattle(client)
  if client.coopBattleId and not fighting then
    self:closeCoopBattle(client.coopBattleId)
  end
  -- A party outlives a trade but not a connection: leaveParty keeps a
  -- remainder of 2+ and only dissolves when fewer than two would remain.
  -- The leaver is still in the table so presence goes out without them.
  self:leaveParty(client, "peer_left")
  self.clients[client.id] = nil
  if client.ephemeralId and self.byEphemeral then
    self.byEphemeral[client.ephemeralId] = nil
  end
  self.count = self.count - 1
  if client.ready then self.players = self.players - 1 end
  -- an outstanding request pointed at a player who just left would let the
  -- asker wait forever for an answer nobody can give
  for _, other in pairs(self.clients) do
    if other.pendingTo == client.id then
      other.pendingTo, other.pendingKind = nil, nil
    end
    if other.partyPendingTo == client.id then other.partyPendingTo = nil end
  end
  if client.ready then
    self:broadcast(Wire.PART, { id = client.id }, client.id)
  end
  return true
end

-- ------- sessions

function M:peerOf(client)
  local session = client.sessionId and self.sessions[client.sessionId]
  if not session then return nil end
  local otherId = session.a == client.id and session.b or session.a
  return self.clients[otherId]
end

function M:endSession(client, reason)
  local id = client.sessionId
  if not id then return end
  -- Leaving the session is leaving the field, not conceding it. A mediated
  -- fight starts its reconnect grace here rather than ending on the spot, so
  -- a player who backed out by accident gets the same window a dropped
  -- socket does -- and a player who backed out on purpose still has to sit
  -- out the grace rather than voiding a battle they were losing.
  -- battleId stays until that fight settles: startSession / openMediatedBattle
  -- refuse a second pairing while it does, so SESSION_LEAVE cannot mint a
  -- new match beside the one still ticking toward forfeit.
  self:leaveBattle(client)
  local session = self.sessions[id]
  self.sessions[id] = nil
  client.sessionId = nil

  -- A battle's paperwork outlives its session, briefly.
  --
  -- The two players do not finish at the same instant -- each is reading
  -- its own end-of-battle messages -- and whichever leaves first takes the
  -- session down with it, so scoring only while the session is live would
  -- score nothing at all. The match therefore starts a clock here instead
  -- (Config.RANK_REPORT_GRACE) and update() reaps it.
  local match = self.matches[id]
  if match and not match.endedAt then match.endedAt = self.clock end

  if session then
    local otherId = session.a == client.id and session.b or session.a
    local other = self.clients[otherId]
    if other and other.sessionId == id then
      other.sessionId = nil
      send(other, Wire.SESSION_END, { reason = reason })
      self:broadcast(Wire.MOVE, presenceOf(self, other), other.id)
    end
  end
  if self.clients[client.id] then
    self:broadcast(Wire.MOVE, presenceOf(self, client), client.id)
  end
end

function M:startSession(a, b, kind)
  -- Prefixed, because two counters mint into one `battles` table.
  --
  -- A session and a co-op battle are numbered by two independent counters and
  -- both open a mediated record under their own id, so the plain "1" the second
  -- of them minted used to land on the first one's record -- a co-op fight
  -- inheriting a 1v1's parties, or a battle_choice from one filed into the
  -- other.  The letter is what keeps the two id spaces apart, and it is a letter
  -- rather than a colon because these ids cross the wire and Wire.id refuses
  -- anything outside [%w_-].
  if self:unsettledBattle(a) or self:unsettledBattle(b) then return end
  local id = "s" .. tostring(self.nextSession)
  self.nextSession = self.nextSession + 1
  self.sessions[id] = { a = a.id, b = b.id, kind = kind }
  a.sessionId, b.sessionId = id, id

  -- Only a battle can be scored, so only a battle gets paperwork. The names
  -- are copied *now*, from what each player was admitted under, so the
  -- rating lands on whoever actually fought even if one of them is gone by
  -- the time the second report arrives.
  if kind == "battle" then
    self.matches[id] = {
      a = a.id, b = b.id, aName = a.name, bName = b.name,
      -- taken now, from the players in the battle: whether a result may
      -- touch the board is a fact about who they are, not about what they
      -- report afterwards
      aRanked = a.ranked ~= false, bRanked = b.ranked ~= false,
      reports = {}, startedAt = self.clock,
    }
  end

  -- The requester hosts. Someone has to deal the battle's shared RNG seed,
  -- and picking the side that asked keeps it deterministic rather than
  -- racing on who answers first.
  send(a, Wire.SESSION,
    { peer = b.id, peerName = b.name, kind = kind, role = "host", id = id })
  send(b, Wire.SESSION,
    { peer = a.id, peerName = a.name, kind = kind, role = "guest", id = id })

  self:broadcast(Wire.MOVE, presenceOf(self, a), a.id)
  self:broadcast(Wire.MOVE, presenceOf(self, b), b.id)

  -- A battle session is also a mediated fight from the moment it opens, and
  -- the requester is its authority for the reason they were made host above.
  -- Trade is untouched: there is no trade sim here and there is not going to
  -- be one.
  if kind == "battle" then
    self:openMediatedBattle(id, {
      mode = "1v1",
      hostId = a.id,
      memberIds = { a.id, b.id },
      sides = { a = { a.id }, b = { b.id } },
    })
  end
end

-- ------- parties
--
-- Membership lives here and only here.  A client is told the whole list
-- whenever it changes, which is what stops a client and the hub disagreeing
-- about who is in a party -- there is no delta to miss.

function M:partyMembers(partyId)
  local out = {}
  for _, id in ipairs(self.parties[partyId] or {}) do
    local member = self.clients[id]
    if member and member.ready then out[#out + 1] = member end
  end
  return out
end

-- Create a brand-new 2-person party.  A third joins through joinParty, not here.
function M:startParty(a, b)
  local id = tostring(self.nextParty)
  self.nextParty = self.nextParty + 1
  self.parties[id] = { a.id, b.id }
  a.partyId, b.partyId = id, id
  -- Neither of them can be waiting on another answer now, and an invite
  -- left armed would be answered by a player who is no longer free.
  a.partyPendingTo, b.partyPendingTo = nil, nil

  local members = {
    { id = a.id, name = a.name },
    { id = b.id, name = b.name },
  }
  send(a, Wire.PARTY, { id = id, members = members })
  send(b, Wire.PARTY, { id = id, members = members })

  -- ...and everyone else learns these two are spoken for, so the INVITE row
  -- stops being offered against them.  Same shape as startSession: presence
  -- changed, so presence goes out.
  self:broadcast(Wire.MOVE, presenceOf(self, a), a.id)
  self:broadcast(Wire.MOVE, presenceOf(self, b), b.id)
end

-- Append an unattached player to an existing party that still has room.
-- Every member (including the newbie) is handed the FULL new list -- there
-- is no delta to miss -- and presence goes out so INVITE rows update.
function M:joinParty(partyId, newbie)
  if not partyId or not newbie or newbie.partyId then return false end
  local ids = self.parties[partyId]
  if not ids then return false end
  if #ids >= Config.PARTY_MAX then return false end
  if #self:partyMembers(partyId) >= Config.PARTY_MAX then return false end

  ids[#ids + 1] = newbie.id
  newbie.partyId = partyId
  newbie.partyPendingTo = nil

  local members = {}
  for _, member in ipairs(self:partyMembers(partyId)) do
    members[#members + 1] = { id = member.id, name = member.name }
  end
  for _, member in ipairs(self:partyMembers(partyId)) do
    send(member, Wire.PARTY, { id = partyId, members = members })
  end
  self:broadcast(Wire.MOVE, presenceOf(self, newbie), newbie.id)
  return true
end

-- One member leaves.  When two or more ready members remain, the party id
-- stays and only the leaver is told party_end; when fewer than two would
-- remain, dissolve via endParty (a party of one is not a party).
function M:leaveParty(client, reason)
  local id = client.partyId
  if not id then return end
  -- Remainder leave is still a lost seat on any in-flight PARTY BATTLE ask.
  -- (Harmless when drop already cleared asks before calling leaveParty.)
  self:clearCoopAsks(client, "gone")
  local memberIds = self.parties[id] or {}
  local remaining = 0
  for _, memberId in ipairs(memberIds) do
    if memberId ~= client.id then
      local other = self.clients[memberId]
      if other and other.ready and other.partyId == id then
        remaining = remaining + 1
      end
    end
  end
  if remaining < 2 then
    return self:endParty(client, reason)
  end

  -- Remainder stays: clear this client's offer while the party still exists
  -- so partnersOf can still find the others to tell.
  self:clearCoopOffer(client, "gone")
  local kept = {}
  for _, memberId in ipairs(memberIds) do
    if memberId ~= client.id then kept[#kept + 1] = memberId end
  end
  self.parties[id] = kept
  client.partyId = nil
  client.partyPendingTo = nil

  local members = {}
  for _, member in ipairs(self:partyMembers(id)) do
    members[#members + 1] = { id = member.id, name = member.name }
  end
  for _, member in ipairs(self:partyMembers(id)) do
    send(member, Wire.PARTY, { id = id, members = members })
  end
  -- Remaining members are NOT sent party_end -- only the updated roster.
  if self.clients[client.id] then
    send(client, Wire.PARTY_END, { reason = "left" })
    self:broadcast(Wire.MOVE, presenceOf(self, client), client.id)
  end
end

-- Dissolve the whole party.  leaveParty calls this when fewer than two
-- ready members would remain; a "party" of one that still showed a PARTY
-- row and a party chat scope with nowhere to send would be worse than none.
function M:endParty(client, reason)
  local id = client.partyId
  if not id then return end
  -- All offers go with the party, and while it still exists: an offer is only
  -- ever shown to a party member, so one that outlived its party would be a box
  -- on somebody's screen that nothing left alive could ever take down.
  self:clearCoopOffer(client, "gone")
  for _, member in ipairs(self:partyMembers(id)) do
    if member.id ~= client.id then self:clearCoopOffer(member, "gone") end
  end
  local memberIds = self.parties[id]
  self.parties[id] = nil
  client.partyId = nil

  for _, memberId in ipairs(memberIds or {}) do
    local other = self.clients[memberId]
    if other and other.id ~= client.id and other.partyId == id then
      other.partyId = nil
      send(other, Wire.PARTY_END, { reason = reason })
      self:broadcast(Wire.MOVE, presenceOf(self, other), other.id)
    end
  end
  -- The leaver is told too, so a client that did not initiate this locally
  -- -- one whose party ended because the hub said so -- still converges.
  -- Guarded the way endSession guards its own: on a drop there is nothing
  -- left to tell.
  if self.clients[client.id] then
    send(client, Wire.PARTY_END, { reason = "left" })
    self:broadcast(Wire.MOVE, presenceOf(self, client), client.id)
  end
end

-- ------- co-op battles
--
-- The hub owns two things here and deliberately not a third.
--
--   * **Who may hear about an offer.**  A co-op offer reaches every other
--     member of its owner's party (partnersOf), because the hub is the only
--     party to the exchange that knows who that is.  A client asking to tell
--     "everyone at this fight" would be a client choosing its own audience.
--   * **Whether all four agreed.**  A PARTY BATTLE needs three yesses, and
--     collecting them anywhere else means one client deciding that the other
--     three consented.
--
-- What it does *not* own is the battle.  Nothing below simulates a turn; the
-- hub says who agreed and stops, exactly as it does for a 1v1 session.

-- The first other member of this client's party, or nil.  Kept for
-- 2-person offer paths that name a single partner; prefer partnersOf when
-- a 3-person party must hear about a wait or a withdrawn offer.
function M:partnerOf(client)
  if not client.partyId then return nil end
  for _, member in ipairs(self:partyMembers(client.partyId)) do
    if member.id ~= client.id then return member end
  end
  return nil
end

-- Every other ready member of this client's party (0..PARTY_MAX-1).
function M:partnersOf(client)
  local out = {}
  if not client or not client.partyId then return out end
  for _, member in ipairs(self:partyMembers(client.partyId)) do
    if member.id ~= client.id then out[#out + 1] = member end
  end
  return out
end

-- Drop this client's standing offer and tell every other member who was
-- being shown it.  A 3-person party waiting at a trainer has told both
-- partners, so both must hear the end -- partnerOf alone would leave one
-- holding a box for a fight that is no longer on offer.
--
-- Called from four places -- the client withdrawing, the offer being taken,
-- the party dissolving, the connection dropping -- because all four leave the
-- partners holding a box, and a box that can only be answered into nothing is
-- the failure this whole message exists to prevent.
function M:clearCoopOffer(client, reason)
  if not client or not client.coopOffer then return false end
  client.coopOffer = nil
  for _, partner in ipairs(self:partnersOf(client)) do
    send(partner, Wire.COOP_OFFER_END, { reason = reason or "left" })
  end
  return true
end

-- Every ask this client is part of is void.  A four-way that has lost a player
-- cannot be completed and must not be left to time out, because the other
-- three are looking at a box right now.
function M:clearCoopAsks(client, reason)
  local doomed
  for id, ask in pairs(self.coopAsks or {}) do
    for _, memberId in ipairs(ask.everyone) do
      if memberId == client.id then
        doomed = doomed or {}
        doomed[#doomed + 1] = id
        break
      end
    end
  end
  for _, id in ipairs(doomed or {}) do
    self:endCoopAsk(id, client.name, reason or "gone")
  end
end

function M:endCoopAsk(id, name, reason)
  local ask = self.coopAsks and self.coopAsks[id]
  if not ask then return false end
  self.coopAsks[id] = nil
  for _, memberId in ipairs(ask.everyone) do
    local member = self.clients[memberId]
    if member then
      member.coopAskId = nil
      send(member, Wire.COOP_DECLINE, { name = name, reason = reason })
    end
  end
  return true
end

-- Open a co-op battle's fan-out group.
--
-- One id, however the battle was agreed: two partners against an NPC pair use
-- it exactly as four players against each other do, so mmo.coop_relay has one
-- routing rule rather than two that have to be kept in step.
--
-- `plan` is what the mediated record is built from -- the mode, who the
-- authority is, and which side each member is on.  It is passed by the caller
-- rather than worked out here because only the caller knows: the four-way
-- knows its two parties from the ask it just settled, and the pair knows which
-- of them walked up to the trainer.  When it is absent the shape is inferred,
-- and openMediatedBattle says how.
function M:openCoopBattle(id, memberIds, plan)
  local members = {}
  for _, memberId in ipairs(memberIds or {}) do
    local member = self.clients[memberId]
    if member then
      local bound = self:unsettledBattle(member)
      if bound and bound.id ~= id then return nil end
      members[#members + 1] = memberId
    end
  end
  -- The mediated record first: a refused open must not leave a group or
  -- seat marks for a fight that does not exist.
  local shape = { memberIds = members }
  for key, value in pairs(plan or {}) do shape[key] = value end
  if not self:openMediatedBattle(id, shape) then return nil end
  for _, memberId in ipairs(members) do
    local member = self.clients[memberId]
    if member then member.coopBattleId = id end
  end
  self.coopBattles[id] = { members = members, startedAt = self.clock }
  publishOccupancy(self, members)
  return id
end

-- Forget it, and let the members out.  A battle whose group survived its
-- players would keep forwarding into a set of ids that no longer connect.
function M:closeCoopBattle(id)
  local group = self.coopBattles[id]
  if not group then return false end
  self.coopBattles[id] = nil
  local members = group.members or {}
  for _, memberId in ipairs(members) do
    local member = self.clients[memberId]
    if member and member.coopBattleId == id then member.coopBattleId = nil end
  end
  -- The group and the fight are the same event seen from two sides, so they
  -- end together.  A sim still holding a field here is one whose players have
  -- all gone (the max-age sweep, a member dropping mid-setup); the fight is
  -- called off rather than left refereeing an empty room.
  local record = self.battles[id]
  if record then self:abortMediatedBattle(record, "gone") end
  publishOccupancy(self, members)
  return true
end

-- All four said yes.  Each is told its own side and both rosters, so no client
-- has to work out who its allies are from a list it was not given.
function M:startCoopBattle(id)
  local ask = self.coopAsks and self.coopAsks[id]
  if not ask then return false end
  self.coopAsks[id] = nil

  local function roster(ids)
    local out = {}
    for _, memberId in ipairs(ids) do
      local member = self.clients[memberId]
      if not member or not member.ready then return nil end
      out[#out + 1] = { id = member.id, name = member.name }
    end
    return out
  end

  local sideA, sideB = roster(ask.sideA), roster(ask.sideB)
  -- Re-checked at the moment of starting rather than only when the ask went
  -- out: somebody may have dropped between the third yes and this line, and
  -- four players agreeing is only worth anything if all four are still here.
  if not (sideA and sideB) then
    self.coopAsks[id] = ask
    return self:endCoopAsk(id, nil, "gone")
  end

  -- The membership outlives the ask, because the battle traffic is about to
  -- need it: mmo.coop_relay is fanned out to exactly these four and nobody
  -- else, and the hub is the only party that knows who they are.  The two
  -- sides go with it -- this is the moment they are known, and a mediated
  -- field cannot be assembled from a flat list of four.
  local opened = self:openCoopBattle(id, ask.everyone, {
    mode = "coop_pvp", hostId = ask.asker,
    sides = { a = ask.sideA, b = ask.sideB },
  })
  if not opened then
    self.coopAsks[id] = ask
    -- `gone` is the closest closed coop_decline token; a seat is in another fight.
    return self:endCoopAsk(id, nil, "gone")
  end

  -- The paperwork for a ranked 2-on-2.
  --
  -- **Two sides, not two pairs.** A four-way is scored as one team match --
  -- each player against the other pair's combined strength -- because that is
  -- the match they played. See Rank.lua's `recordTeam` for why pairing them
  -- off by slot index was the wrong answer.
  local function side(ids)
    local out = {}
    for _, memberId in ipairs(ids) do
      local member = self.clients[memberId]
      if member then
        out[#out + 1] = { id = member.id, name = member.name,
                          ranked = member.ranked ~= false }
      end
    end
    return out
  end
  self.coopMatches[id] = {
    a = side(ask.sideA), b = side(ask.sideB),
    reports = {}, everyone = ask.everyone, startedAt = self.clock,
  }

  for _, memberId in ipairs(ask.sideA) do
    local member = self.clients[memberId]
    member.coopAskId = nil
    send(member, Wire.COOP_BATTLE,
      { id = id, side = "a", allies = sideA, foes = sideB, host = ask.asker })
  end
  for _, memberId in ipairs(ask.sideB) do
    local member = self.clients[memberId]
    member.coopAskId = nil
    send(member, Wire.COOP_BATTLE,
      { id = id, side = "b", allies = sideB, foes = sideA, host = ask.asker })
  end
  return true
end

-- ------- ranked PVP

-- Tell the whole hub what somebody is worth now.
--
-- Broadcast with no exception, so the player it is about hears it too: their
-- own score is not in their own roster (a client drops its own presence),
-- and a menu that only updated for other people would be the one place the
-- number was stale.
function M:publishPoints(clientId, points)
  local client = self.clients[clientId]
  if not client then return end
  client.points = points
  self:broadcast(Wire.RANK, { id = clientId, points = points })
end

-- Score a battle, but only once both sides have said the same thing about
-- it.
--
-- **This is the whole anti-cheat story, and it is deliberately small.** A
-- result is a claim by a stranger's process; the only cheap thing that makes
-- it worth more is a second, independent claim that agrees. So a lone report
-- scores nothing, two reports that disagree score nothing, and the first
-- answer from a given player is the one that counts -- otherwise a client
-- could keep re-reporting until its opponent's answer happened to match.
--
-- What that leaves open is stated rather than papered over: a player who
-- quits mid-battle is a draw for the side still standing (the engine's own
-- LinkBattle ends a dead link that way), so rage-quitting avoids the loss.
-- Deciding otherwise would mean believing one side alone, which is the
-- larger hole -- anyone could then mint wins against a player who never
-- connected.
function M:settleMatch(id)
  local match = self.matches[id]
  if not match then return nil end
  local first, second = match.reports[match.a], match.reports[match.b]
  if not (first and second) then return nil end

  -- One match, one settlement: the paperwork goes whatever the verdict is,
  -- so a pair cannot re-report their way to a second payout.
  self.matches[id] = nil

  local winner, loser
  if first == "win" and second == "loss" then
    winner, loser = match.aName, match.bName
  elseif first == "loss" and second == "win" then
    winner, loser = match.bName, match.aName
  else
    -- Agreed draw, or two clients telling different stories. Neither is
    -- worth points, and neither is worth a sentence on anybody's screen.
    return nil
  end

  -- A battle is only worth points when both players are who they say they
  -- are. One impostor and the whole match scores nothing: paying out half of
  -- it would move a rating that belongs to somebody who was not playing.
  if not (match.aRanked and match.bRanked) then return nil end

  local winnerId = (winner == match.aName) and match.a or match.b
  local loserId = (winnerId == match.a) and match.b or match.a
  local settled = self.board:record(winnerId, loserId, self.clock)
  if not settled then return nil end
  self.board:seen(winnerId, winner)
  self.board:seen(loserId, loser)
  self:publishPoints(winnerId, settled.winner.points)
  self:publishPoints(loserId, settled.loser.points)
  return settled
end

-- One player's report on a 2-on-2.
--
-- Same rule as a 1v1, one player wider: the first answer from each of the four
-- stands, and nothing is scored until all four have spoken and agree. A side
-- that cannot get its own two members to say the same thing has not won
-- anything.
function M:reportCoop(id, client, outcome)
  local match = self.coopMatches[id]
  if not match then return nil end
  local inIt = false
  for _, memberId in ipairs(match.everyone) do
    if memberId == client.id then inIt = true break end
  end
  if not inIt then return nil end
  if match.reports[client.id] then return nil end
  match.reports[client.id] = outcome

  for _, memberId in ipairs(match.everyone) do
    if not match.reports[memberId] then return nil end
  end
  return self:settleCoopMatch(id)
end

function M:settleCoopMatch(id)
  local match = self.coopMatches[id]
  if not match then return nil end
  -- One battle, one settlement, whatever the verdict.
  self.coopMatches[id] = nil

  -- What each side says happened, and it has to be unanimous *within* a side
  -- before it is worth reading across sides. Two team-mates who cannot agree
  -- whether they won have not won anything -- and neither has anybody else,
  -- because a four-way has one result and this is it.
  local function verdict(members)
    local said
    for _, member in ipairs(members) do
      local report = match.reports[member.id]
      if not report then return nil end
      if said == nil then said = report elseif said ~= report then return nil end
    end
    return said
  end

  local saidA, saidB = verdict(match.a), verdict(match.b)
  local winners, losers
  if saidA == "win" and saidB == "loss" then
    winners, losers = match.a, match.b
  elseif saidA == "loss" and saidB == "win" then
    winners, losers = match.b, match.a
  else
    -- An agreed draw, or four players telling two different stories. Neither
    -- is worth points and neither is worth a sentence on anybody's screen.
    return nil
  end

  -- One unclaimed name anywhere in the four and the whole battle scores
  -- nothing, for the reason a 1v1 does: paying out would move a rating that
  -- belongs to somebody who was not playing. All four or none -- paying out
  -- the half that is claimed would rate a team against opponents whose
  -- ratings are not moving.
  for _, member in ipairs(match.everyone) do
    local client = self.clients[member]
    if client and client.ranked == false then return nil end
  end

  local function ids(members)
    local out = {}
    for _, member in ipairs(members) do out[#out + 1] = member.id end
    return out
  end
  local settled = self.board:recordTeam(ids(winners), ids(losers), self.clock)
  if not settled then return nil end

  -- Everyone's new number goes out, winners and losers alike: four ratings
  -- moved, and a hub that announced two of them would leave two screens stale.
  local byKey = {}
  for _, row in ipairs(settled.winners) do byKey[row.key] = row.points end
  for _, row in ipairs(settled.losers) do byKey[row.key] = row.points end
  for _, member in ipairs(winners) do
    if byKey[member.id] then self:publishPoints(member.id, byKey[member.id]) end
  end
  for _, member in ipairs(losers) do
    if byKey[member.id] then self:publishPoints(member.id, byKey[member.id]) end
  end
  return settled
end

-- ------- mediated battles (BattleSim/Turn plumbing)
--
-- The hub referees.  A record exists for every battle it brokers from the
-- moment the fight is agreed, holding nothing but a roster; a ruleset and one
-- party per seat turn it into a running sim, and from that instant the hub is
-- the only party that rolls anything.  `record.sim` is the flag: every hard
-- cut below is gated on it and not on the record, because until the sim exists
-- the two clients are still on the engine's own lockstep path and taking that
-- away from a build that has not been rewritten yet would be a battle screen
-- that never advances.
--
-- server/lib/relay.js runs this same plumbing over the same message types, so
-- the two hosting paths referee a fight identically.  Keep them in step: a
-- difference here is one client's copy of the game disagreeing with another's
-- about a battle neither of them resolved.

-- The sim counts in whole seconds; this hub's clock is fractional seconds of
-- uptime.  One place to convert, so a deadline cannot be compared against a
-- different unit than it was set in.
local function battleSeconds(clock)
  return math.floor(tonumber(clock) or 0)
end

-- The fights whose outcome may carry Pay Day coins: the sim's own EXP_MODES
-- (src/BattleSim3/Turn.lua `_checkOver`; the Gen 1 / Gen 2 referees' K11
-- coins follow the same rule), the three where side a is players and side b
-- is the hub's NPC seats.  1v1 / coop_pvp are link rules and pay none.  Twin
-- of relay.js PAY_DAY_MODES.
local PAY_DAY_MODES = { wild = true, coop_wild = true, coop_npc = true }

-- The fights a mid-fight learn or level-up (`mmo.battle_moveset`) is heard
-- in: the fights against the computer, the referees' EXP_MODES again.  No
-- cart gains experience in a link battle -- pokered GainExperience (engine/
-- battle/experience.asm) returns at once on LINK_STATE_BATTLING, pokecrystal /
-- pokegold GiveExperiencePoints (engine/battle/core.asm) on a non-zero
-- wLinkMode, pokeemerald / pokefirered Cmd_getexp (battle_script_commands.c)
-- skips to its last state under BATTLE_TYPE_LINK -- and a battle learns a
-- move only from a level-up's learnset or the evolution one brings, so in a
-- 1v1 / coop_pvp fight no monster's level, stats or moves ever change.  An
-- honest client sends nothing there (the referees emit no `exp` in a link
-- fight, and the client's level-up path is the only sender); a message that
-- arrives anyway is a forgery -- 999 stats re-sent every turn, or a one-slot
-- "learn" of a move it never had -- against another player, and is dropped
-- whole.  Twin of relay.js LEARN_MODES.
local LEARN_MODES = { wild = true, coop_wild = true, coop_npc = true }

-- Whether a referee's verdict carries its Pay Day coins onto the broadcast
-- (contract K11 of docs/plans/gen12-referee-gaps-fix.md).  Every generation's
-- outcome -- a knockout, a catch, a run, a forfeit -- reaches one copy, in
-- M:settleMediated, so this is the whole rule:
--
--   * a positive count only: Lua reads a 0 as true where the JS twin reads it
--     as false, so "no coins" is spelled as the field's absence on both
--     (every reader reads a 0 as absent anyway);
--   * a fight against the computer only (PAY_DAY_MODES): the mode test keeps
--     the field off a player-vs-player fight even if a sim ever set it;
--   * an escape (reason `run`) pays on Red alone.  pokered's EndOfBattle adds
--     wTotalPayDayMoney whenever wBattleResult is still 0, and a Teleport /
--     Whirlwind / Roar (SwitchAndTeleportEffect) or POKE DOLL escape only
--     sets wEscapedFromBattle -- so the Gen 1 referee reports coins on those.
--     Gold calls every escape a DRAW (SetBattleDraw from Teleport and
--     Whirlwind / Roar, PokeDollEffect's own, the run command's in
--     TryToRunAwayFromBattle, WildFled_EnemyFled_LinkBattleCanceled), and
--     ExitBattle skips CheckPayDay unless wBattleResult is WIN; Gen 3 gives
--     the money only from HandleEndTurn_BattleWon.  Their referees never
--     report coins on a run, and this keeps the field off one even if a sim
--     ever set it.
--
-- `generation` is the hub's own.  Twin of paysDay in server/lib/relay.js.
local function paysDay(generation, mode, outcome)
  local coins = tonumber(outcome.payDay)
  if not (coins and coins > 0 and PAY_DAY_MODES[mode]) then return false end
  if outcome.reason == "run" then return generation == 1 end
  return true
end

-- The cart family a fighter entry's `family` names, keyed by the cart the
-- player's hello named (Wire.VERSIONS).  Gen 3 (BattleSim3 Turn.FAMILIES,
-- docs/plans/gen3-battle-sheet.md §1.1): obedience reads it for one rule --
-- FireRed / LeafGreen exempt Focus Punch from the random-move branch, Emerald
-- does not -- so one Gen 3 hub seating both carts has to say whose mon is
-- whose, or every Emerald mon in a co-op fight plays FireRed's rule.  Gen 2
-- (contract K6 of docs/plans/gen12-referee-fidelity.md, Gen.family's names):
-- BattleSim2 reads side a's first fighter for the rule Gold / Silver and
-- Crystal disagree on -- TruncateHL_BC loops on Crystal outside a link battle
-- and makes one pass on Gold / Silver (pokegold effect_commands.asm) -- so a
-- Gold hub seating a Crystal player has to say so.  The hub's own word, from
-- the hello it admitted, never a field off the wire: a party carries no
-- `family` and none is read.  A cart not listed (no version in the hello;
-- every Gen 1 cart) leaves the field off, and the referee plays its default
-- (frlg, gs).  The hello admitted only a cart of this hub's generation
-- (Wire.version), so a key is always this hub's own.  Twin of relay.js
-- CART_FAMILY.
local CART_FAMILY = {
  gold = "gs", silver = "gs", crystal = "crystal",
  firered = "frlg", leafgreen = "frlg", emerald = "rse",
}

-- The fight this connection is in, when the hub is the one running it.  nil
-- for a player who is not fighting, and for a co-op group still on the legacy
-- client-simulated path.
--
-- Every battle_* handler finds its record through `client.battleId` rather
-- than through the id on the message.  The id is still checked where the
-- sanitiser carries one, but it is checked *against* the connection's own
-- fight: a client naming somebody else's battle is naming a fight it is not
-- in, and trusting the field would let a spectator file choices into a match
-- they were never at.
local function mediatedOf(self, client)
  if not client.ready or not client.battleId then return nil end
  return self.battles[client.battleId]
end

-- A seed for a fight whose ruleset did not name one.
--
-- Off the session's entropy pool, which is honest about being weaker than a
-- CSPRNG (see its header) and is far more than this needs: nobody is
-- predicting a damage roll for profit, and the property that matters is that
-- two fights in one session do not replay each other.  The clock is the
-- fallback for a pool that cannot answer, because a fight with a predictable
-- seed is still a fight and refusing to start one would be worse.
function M:battleSeed()
  local raw = self.entropy and self.entropy:bytes(4)
  if type(raw) == "string" and #raw == 4 then
    local n = 0
    for i = 1, 4 do n = n * 256 + raw:byte(i) end
    return (n % Wire.SEED_MAX) + 1
  end
  return (math.floor(self.clock * 1000) % Wire.SEED_MAX) + 1
end

-- Open the hub's record of a fight.  The sim is still nil: a ruleset and every
-- required party have to arrive before tryStartSim takes it over.
--
-- `npcIds` is set for coop_npc (**one synthetic seat per human** in this
-- fight — not always COOP_SIDE / two) and for wild / coop_wild (**one** seat).
-- Coop_npc: N players meet up to N monsters (empty trainer seats still
-- dropped later by fillBattleParty). Wild: one player meets one wild mon on
-- a hub NPC seat (protocol-only — no overworld divert). Coop_wild: N humans
-- (2 or 3) on side a, one wild seat on side b (overworld divert is
-- client-side). The host uploads the NPC / wild team as side "b".
--
-- They are ids a client could in principle type, and that is safe rather than
-- sloppy: client ids are minted as decimal counters, these carry a letter and
-- the battle's own id, and nothing addresses a seat by name anyway -- a choice
-- is attributed to the connection it arrived on.  It has to be spellable,
-- because tryStartSim advertises them and Wire.id refuses a colon.
function M:openMediatedBattle(id, plan)
  plan = plan or {}
  local memberIds, seen = {}, {}
  for _, memberId in ipairs(plan.memberIds or {}) do
    if type(memberId) == "string" and not seen[memberId] then
      seen[memberId] = true
      memberIds[#memberIds + 1] = memberId
    end
  end
  if #memberIds == 0 then return nil end

  -- A player already bound to a different unsettled fight cannot be seated
  -- here: overwriting member.battleId used to leave the old sim ticking
  -- (grace → forfeit) while they were in a new match.
  for _, memberId in ipairs(memberIds) do
    local member = self.clients[memberId]
    local bound = member and self:unsettledBattle(member)
    if bound and bound.id ~= id then return nil end
  end

  -- Accept coop_wild explicitly so seating works before Turn.MODES gains it (T3).
  local mode = (self.Turn.MODES[plan.mode] or plan.mode == "coop_wild") and plan.mode
    or ((#memberIds <= 2) and "1v1" or "coop_pvp")
  -- coop_wild is N humans vs 1 wild (exactly 2 or 3 humans, one wild seat).
  if mode == "coop_wild" and #memberIds ~= 2 and #memberIds ~= 3 then return nil end
  local hostId = plan.hostId or memberIds[1]
  local npcIds = nil
  if mode == "coop_npc" then
    -- Foe seats = this fight's human count, not COOP_SIDE blindly (2v2 stays
    -- 2-wide; a 3-person party is 3v3). Empty seats still dropped later.
    npcIds = {}
    for i = 1, #memberIds do
      npcIds[i] = "n" .. tostring(id) .. string.char(96 + i)
    end
  elseif mode == "wild" or mode == "coop_wild" then
    -- One synthetic wild seat. Wild: one human. Coop_wild: 2 or 3 humans.
    -- Protocol-only here — overworld divert for coop_wild is client-side.
    npcIds = { "n" .. tostring(id) .. "a" }
  end

  local sides = type(plan.sides) == "table" and plan.sides or nil
  if not sides then
    if mode == "1v1" then
      sides = { a = { memberIds[1] }, b = { memberIds[2] or memberIds[1] } }
    elseif mode == "coop_npc" or mode == "wild" or mode == "coop_wild" then
      sides = { a = memberIds, b = npcIds }
    else
      local mid = math.ceil(#memberIds / 2)
      local a, b = {}, {}
      for i, memberId in ipairs(memberIds) do
        if i <= mid then a[#a + 1] = memberId else b[#b + 1] = memberId end
      end
      sides = { a = a, b = b }
    end
  end

  -- Copied rather than referenced: `sides` here is usually the caller's own
  -- ask, which endCoopAsk is about to forget, and a record holding somebody
  -- else's table is a field that changes underneath the fight.
  local function copy(list)
    local out = {}
    for _, value in ipairs(list or {}) do out[#out + 1] = value end
    return out
  end

  local record = {
    id = id,
    mode = mode,
    hostId = hostId,
    memberIds = memberIds,
    sides = { a = copy(sides.a), b = copy(sides.b) },
    npcIds = npcIds,
    ruleset = nil,
    parties = {},      -- seat id -> the sanitised party that filled it
    bags = {},         -- player id -> { [itemId] = count } from party.bag
    bagNames = {},     -- Gen 3: player id -> { [itemId] = display name }
    bagHold = {},      -- player id -> itemId held until turn resolves
    sim = nil,
    settled = false,
  }
  self.battles[id] = record
  for _, memberId in ipairs(memberIds) do
    local member = self.clients[memberId]
    if member then member.battleId = id end
  end
  return record
end

-- Is this seat one of the trainer's rather than a player's?
function M:isNpcSeat(record, seat)
  for _, npcId in ipairs((record and record.npcIds) or {}) do
    if npcId == seat then return true end
  end
  return false
end

-- Is this seat wildlife rather than a trainer?  Wild / coop_wild seat their one
-- synthetic fighter with a wild monster, and a wild monster carries no bag --
-- so it is never handed a bag. Trainer seats carry the kit the host
-- uploaded with the side-"b" party (the trainer's own items), not the
-- generic gym kit DEFAULT_NPC_BAG used to seed.
-- BattleSim refuses an item from that seat as well (`isWildSeat` in
-- BattleSim/Turn.lua): this only keeps the bag from existing in the first place.
function M:isWildSeat(record, seat)
  if not record then return false end
  if record.mode ~= "wild" and record.mode ~= "coop_wild" then return false end
  return self:isNpcSeat(record, seat)
end

-- Which seat a party fills.  Normally the sender's own id.
--
-- NPC fights (wild / coop_wild / coop_npc): only the initiator (host) may
-- upload side "b" -- that is the NPC team and, for a trainer, the items from
-- *their* game data. A guest side-"b" is refused rather than applied to the
-- guest's own seat.
function M:battleSeat(record, client, party)
  local member = false
  for _, memberId in ipairs(record.memberIds) do
    if memberId == client.id then member = true break end
  end
  if not member then return nil end
  local npcSide = record.mode == "coop_npc"
    or record.mode == "wild" or record.mode == "coop_wild"
  if npcSide and party.side == "b" then
    if client.id ~= record.hostId or not record.npcIds then return nil end
    return record.npcIds[1]
  end
  return client.id
end

-- Store an uploaded party against the seat or seats it fills.
--
-- The trainer's team arrives as one list, because that is what it is on the
-- host's screen -- src/CoopBattle.lua's `npcMons` re-interleaves the two
-- ownerless slots back into the order the trainer would send them out.  Two
-- seats fight it, so it is dealt back out here, alternately, which is the
-- inverse of that interleave: the deal src/Coop.lua made when it built the field
-- is the deal the field gets back.
--
-- A trainer with fewer monsters than seats leaves one empty, and an empty seat
-- is a field Turn.create refuses -- so the spare seat is given up instead and
-- the fight opens as the 2-on-1 the trainer actually brought.  Refusing would
-- mean a lone-monster trainer could not be fought at all.
function M:fillBattleParty(record, client, party)
  local seat = self:battleSeat(record, client, party)
  if not seat then return false end
  if not self:isNpcSeat(record, seat) then
    record.parties[seat] = party
    -- Bag always keys off the connection: a host uploading side b for an NPC
    -- never reaches this branch, so their own bag is not wiped by that upload.
    record.bags = record.bags or {}
    record.bags[client.id] = self:bagMap(party.bag)
    self:noteBagNames(record, client.id, party.bag)
    return true
  end

  local dealt = {}
  for index, mon in ipairs(party.mons) do
    local at = ((index - 1) % #record.npcIds) + 1
    dealt[at] = dealt[at] or {}
    local hand = dealt[at]
    hand[#hand + 1] = mon
  end

  -- One trainer, so every seat it is dealt across is that trainer: each
  -- carries the party's display name and Red move-choice layers (Wire.battleParty
  -- reads `name` on Red / Gold and `aiMods` on Red, wave 6 of
  -- docs/plans/gen12-referee-gaps-fix.md) -- tryStartSim names the seat and
  -- hands the layers to the referee from here.  K16 of
  -- docs/plans/gen12-referee-remaining-gaps.md rides the same way: Red's
  -- `aiClass` and Gold's `trainerItems`, `aiFlags`, `itemSwitch` and
  -- `baseReward`.  The same tables on every seat, as `aiMods` is -- one
  -- trainer, one record; what a 2v2 shares is the referee's to say.
  --
  -- Gold's `countSpeciesTypes` (K23) is the one fact about the party rather
  -- than the trainer: the types of the species numbered the uploaded party's
  -- size, which the referee reads as BaseData[wOTPartyCount] for the seat it
  -- sits on.  So it rides only onto a seat dealt the whole party -- the count
  -- it was stated for; a seat holding part of a 2v2's deal has another count,
  -- and carries none (the referee then reads slot 1's own types, Crystal's
  -- walk, rather than a species for a count that is not this seat's).
  local kept, dropped = {}, {}
  for at, npcId in ipairs(record.npcIds) do
    if dealt[at] and #dealt[at] > 0 then
      kept[#kept + 1] = npcId
      local whole = #dealt[at] == #party.mons
      record.parties[npcId] = {
        battle = party.battle, side = party.side,
        badges = party.badges, mons = dealt[at],
        name = party.name, aiMods = party.aiMods,
        aiClass = party.aiClass, trainerItems = party.trainerItems,
        aiFlags = party.aiFlags, itemSwitch = party.itemSwitch,
        baseReward = party.baseReward,
        countSpeciesTypes = whole and party.countSpeciesTypes or nil,
      }
    else
      dropped[npcId] = true
      record.parties[npcId] = nil
    end
  end
  record.npcIds = kept
  -- Filtered rather than replaced: the side is the caller's description of the
  -- field and may hold more than these seats one day, so only the seats actually
  -- given up are taken out of it.
  local sideB = {}
  for _, seat in ipairs(record.sides.b) do
    if not dropped[seat] then sideB[#sideB + 1] = seat end
  end
  record.sides.b = sideB
  -- One trainer, one bag. Applied to the first remaining seat; shareNpcBags
  -- aliases the rest after the sim is built so a 2v2 does not duplicate the
  -- kit (two DEFAULT_NPC_BAG copies was eight healing items).
  record.bags = record.bags or {}
  if kept[1] and not self:isWildSeat(record, kept[1]) then
    record.bags[kept[1]] = self:bagMap(party.bag)
    self:noteBagNames(record, kept[1], party.bag)
  end
  return true
end

-- A mid-fight learn may append one slot or change exactly one id. Same
-- length with zero id changes is an idempotent retry. Twin of
-- movesetDeltaOk in server/lib/relay.js.
local function movesetDeltaOk(old, incoming)
  local prevLen = type(old) == "table" and #old or 0
  local nextLen = #incoming
  if nextLen == prevLen then
    local changed = 0
    for i = 1, nextLen do
      local prev = old[i]
      if not (prev and prev.id == incoming[i].id) then
        changed = changed + 1
      end
    end
    return changed <= 1
  end
  if nextLen == prevLen + 1 then
    for i = 1, prevLen do
      local prev = old[i]
      if not (prev and prev.id == incoming[i].id) then return false end
    end
    return true
  end
  return false
end

-- Gen 3's moveset apply.  BattleSim3 keeps the battler apart from the party
-- mon (`fighter.b`, whose `moves` is the mon's list until Transform / Mimic
-- lays an overlay copy over it), and its rows carry the four fields the Gen 3
-- sim branches on (num, target, priority, flags).  So the party list is always
-- rewritten -- it is what the fight goes on with after the next switch and
-- what the overlay drops back to -- and the active battler takes the new list
-- only when it is not wearing an overlay: a Transform is left alone exactly as
-- the older sims leave a transformed mon alone.  Twin of relay.js.
local function moveRow3(prev, nm)
  if prev and prev.id == nm.id then
    return {
      id = prev.id, name = prev.name ~= nil and prev.name or nm.name,
      num = prev.num ~= nil and prev.num or nm.num,
      pp = prev.pp, maxPp = prev.maxPp ~= nil and prev.maxPp or nm.maxPp,
      power = prev.power, accuracy = prev.accuracy,
      type = prev.type ~= nil and prev.type or nm.type,
      effect = prev.effect, chance = prev.chance,
      target = prev.target ~= nil and prev.target or nm.target,
      priority = prev.priority ~= nil and prev.priority or nm.priority,
      flags = prev.flags ~= nil and prev.flags or nm.flags,
      extra = prev.extra,
    }
  end
  return {
    id = nm.id, name = nm.name, num = nm.num, pp = nm.pp,
    maxPp = nm.maxPp ~= nil and nm.maxPp or nm.pp,
    power = nm.power, accuracy = nm.accuracy, type = nm.type,
    effect = nm.effect, chance = nm.chance, target = nm.target,
    priority = nm.priority, flags = nm.flags, extra = nm.extra,
  }
end

local function applyBattleMoveset3(fighter, payload)
  local mon = fighter.mons[payload.mon + 1]
  if not mon then return false end
  local incoming = payload.moves
  if type(incoming) ~= "table" or #incoming == 0 then return false end
  local old = type(mon.moves) == "table" and mon.moves or {}
  if not movesetDeltaOk(old, incoming) then return false end
  local nextMoves = {}
  for i, nm in ipairs(incoming) do nextMoves[i] = moveRow3(old[i], nm) end
  local b = fighter.b
  local active = b ~= nil and b.mon == mon
  mon.moves = nextMoves
  if active and not b.overlay then b.moves = nextMoves end
  return true
end

-- The Gen 1 / Gen 2 move list a learn leaves on a live battler.  Unchanged
-- ids keep the hub's PP and combat fields -- `highCrit` among them -- with
-- only what the hub's row never stated (a name, a max PP, a type, the K8
-- PP Ups and Gold priority) filled from the client's; a new id takes the
-- client's row whole.  `highCrit` is carried as the sims' copyMove spells it
-- (a boolean): before contract K8 this rebuild named only the nine core
-- fields, so a learn silently cost every move on the mon its high-crit flag.
-- Twin of nextMoves12 in server/lib/relay.js.
local function nextMoves12(old, incoming)
  local nextMoves = {}
  for i, nm in ipairs(incoming) do
    local prev = old[i]
    if prev and prev.id == nm.id then
      nextMoves[i] = {
        id = prev.id, name = prev.name ~= nil and prev.name or nm.name,
        pp = prev.pp,
        maxPp = prev.maxPp ~= nil and prev.maxPp or nm.maxPp,
        power = prev.power, accuracy = prev.accuracy,
        type = prev.type ~= nil and prev.type or nm.type,
        effect = prev.effect, chance = prev.chance,
        highCrit = prev.highCrit,
        ppUps = prev.ppUps ~= nil and prev.ppUps or nm.ppUps,
        priority = prev.priority ~= nil and prev.priority or nm.priority,
        -- The referee's own note, never the wire's: the base PP its maximum
        -- is a GetMaxPP over (Red's copyMove, BattleSim Effects.basePpOf), or
        -- the base a Gold MIMIC / TRANSFORM / SKETCH copy came from
        -- (BattleSim2 Effects.basePp).  Dropped, a level-up's re-send left a
        -- Red row whose next 63-PP wrap (stepPp's borrow) kept the old
        -- maximum instead of re-reading GetMaxPP over the moved PP Up bits.
        basePp = prev.basePp,
        extra = prev.extra,
      }
    else
      nextMoves[i] = {
        id = nm.id, name = nm.name, pp = nm.pp, maxPp = nm.maxPp,
        power = nm.power, accuracy = nm.accuracy, type = nm.type,
        effect = nm.effect, chance = nm.chance,
        highCrit = nm.highCrit == true,
        ppUps = nm.ppUps, priority = nm.priority, extra = nm.extra,
      }
    end
  end
  return nextMoves
end
-- Exported with the delta rule above so a referee that runs without a hub --
-- the solo path, src/SoloBattle.lua -- applies a learn by the same two rules
-- rather than a third copy of them.  Twin exports in server/lib/relay.js.
M.movesetDeltaOk = movesetDeltaOk
M.nextMoves12 = nextMoves12

-- Every id the same, in the same slots: nothing for the carts' LearnMove to
-- do.  A level-up with no new move at that level still re-sends the list the
-- client already had (contract K9 rides the moveset), and LearnMove runs only
-- for a new move -- pokered LearnMoveFromLevelUp (evos_moves.asm) and
-- pokecrystal LearnLevelMoves (evolve.asm) call it only on a learnset row of
-- the new level -- so such a re-send is no learn at all.
local function sameIds12(old, incoming)
  if #old ~= #incoming then return false end
  for i = 1, #incoming do
    local prev = old[i]
    if not (prev and prev.id == incoming[i].id) then return false end
  end
  return true
end

-- The party's own move list beneath a live battler's MIMIC: `base` (the
-- battle list, or the one put aside at a Transform) with every slot a MIMIC
-- wrote while the monster was itself given back the row it held
-- (`mon.preMimic`, keyed by the 1-based slot -- BattleSim Effects'
-- MIMIC_EFFECT keeps it and `restoreMoves` gives it back at a switch-out).
-- The carts' MIMIC writes the battle struct alone (pokered MimicEffect,
-- pokecrystal BattleCommand_Mimic), so the party slot still holds MIMIC, and
-- its PP is the cart's:
--
--   * Red: DecrementPP writes the battle and the party PP alike while the
--     monster is not TRANSFORMed, so the party's MIMIC has the slot's PP --
--     the one the copy is spending (`restoreMoves` reads it the same way);
--   * Gold: CheckMimicUsed stops BattleCommand_DoTurn's party spend on a
--     slot whose party move is MIMIC (the copy has its own 5 PP), so the
--     party's MIMIC keeps the PP the saved row was taken with.
--
-- No saved rows: `base` itself.  Twin of partyMoves12 in server/lib/relay.js.
local function partyMoves12(generation, base, mimic)
  if type(mimic) ~= "table" then return base end
  local out = {}
  for i, row in ipairs(base) do
    local own = mimic[i]
    if type(own) == "table" then
      local back = {}
      for k, v in pairs(own) do back[k] = v end
      if generation == 1 and row.pp ~= nil then back.pp = row.pp end
      out[i] = back
    else
      out[i] = row
    end
  end
  return out
end

-- Where a Gen 1 / Gen 2 learn lands on a live battler, and whether it did.
--
-- A learn is judged against the PARTY list, the one the client's sheet is --
-- never the battle list a Transform or a MIMIC laid over it, against which an
-- honest learn reads as two changes and was refused:
--
--   * Transformed, the party list is the one the referee put aside at
--     Transform -- `mon.preTransform.moves` (BattleSim2 Effects
--     TRANSFORM_EFFECT, BattleSim Effects.applyPrimary's TransformEffect_) --
--     which a switch-out or a faint gives back (BattleSim2 Turn
--     `_undoTransform`, BattleSim Effects.untransform), the way the carts
--     reload the battle struct from the party (InitBattleMon /
--     LoadBattleMonFromParty);
--   * under a MIMIC used while the monster was itself, the slots it wrote
--     are given back their own rows (`partyMoves12`).
--
-- The learn is written into the party list -- the one put aside when there
-- is one, so the switch-out restores the learned list rather than the one
-- from before it; a Mimic'd slot's saved row is folded into it then, so
-- nothing gives the old row back over the learned list.  What the battle
-- struct does is the cart's LearnMove, which runs only for a new move
-- (`sameIds12`: a re-send of the same ids leaves the fight as it is):
--
--   * Red: pokered LearnMove (learn_move.asm) copies the whole party list
--     and its PP over wBattleMonMoves / wBattleMonPP whenever the learner is
--     the monster out -- no TRANSFORMED check -- so a transformed monster
--     fights on with its own (learned) moves and their party PP under the
--     copied types and stats, and a MIMIC's copy is gone.  Reproduced: the
--     battle list becomes a copy of the party's, and while TRANSFORMed the
--     PP it spends never reaches the party list (DecrementPP stops before the
--     party copy), so the two are separate tables;
--   * Gold: pokecrystal / pokegold LearnMove (learn.asm) makes the same copy
--     only when SUBSTATUS_TRANSFORMED is clear: an untransformed monster's
--     MIMIC copy is gone too, while a transformed one's copied moves stay in
--     the fight until the switch-out.
--
-- Before wave 4 a Red re-send overwrote a transformed battler's copied moves
-- (a level-up with no new move ended the Transform's moveset), and a learn
-- under a MIMIC was refused.  A transformed battler with no list put aside
-- (a referee that keeps none) is left alone: replacing its copies would end
-- the Transform a turn early.  Twin of learnTo in server/lib/relay.js.
local function learnTo(generation, mon, incoming)
  if type(incoming) ~= "table" or #incoming == 0 then return false end
  local saved = nil
  if mon.transformed then
    saved = mon.preTransform
    if type(saved) ~= "table" then return false end
  end
  local list = mon.moves
  if saved then list = saved.moves end
  local base = type(list) == "table" and list or {}
  local mimic = type(mon.preMimic) == "table" and mon.preMimic or nil
  local party = partyMoves12(generation, base, mimic)
  if not movesetDeltaOk(party, incoming) then return false end
  local learnt = not sameIds12(party, incoming)
  if saved then
    saved.moves = nextMoves12(party, incoming)
    if mimic then mon.preMimic = nil end
    if generation == 1 and learnt then mon.moves = nextMoves12(party, incoming) end
    return true
  end
  -- Itself, the battle list is the party list but for a MIMIC's slots: with
  -- none, the re-send rewrites it as it always did (unchanged ids keep the
  -- hub's rows, nextMoves12); with one, only a learn replaces it.
  if learnt or not mimic then
    mon.moves = nextMoves12(party, incoming)
    if mimic then mon.preMimic = nil end
  end
  return true
end
-- Exported beside the two rules it is built from, for the same caller: a
-- referee with no hub (src/SoloBattle.lua) lands a learn where a hub would.
M.learnTo = learnTo

-- Mid-fight learn / replace (PROTOCOL 28) and level-up (contract K9 of
-- docs/plans/gen12-referee-gaps-fix.md). Twin of Relay.applyBattleMoveset.
--
-- Moves: unchanged ids keep the hub's PP and combat fields (nextMoves12); a
-- learn is judged against, and lands in, the party list -- the one a
-- Transform put aside (`preTransform.moves`), a MIMIC's slots given back
-- (`preMimic`) -- and reaches the battle list only as the cart's LearnMove
-- does: for a new move alone, on Red whatever the Transform, on Gold only
-- untransformed.  learnTo has the rule and the carts' reasons.
--
-- Level-up: when the payload states a `level`, `stats` or `maxHp`, the hub forwards
-- them to the referee's K9 API once the moves are settled:
--
--   record.sim:levelUp(playerId, monIndex, level, stats, maxHp)
--
--     playerId  the sender's seat (`client.id`, the sim's byId key)
--     monIndex  1-BASED party index -- the sim's own convention on both
--               twins (fighter.mons[i] here, monAt(fighter, i) in JS) --
--               so the wire's 0-based `mon` plus one
--     level     1..LEVEL_MAX, or nil when the payload stated none
--     stats     the dialect's `stats` block (Wire.battleMoveset), or nil
--     maxHp     1..HP_MAX, or nil
--
-- always forwarded whatever became of the moves -- a transformed mon still
-- grew, and a learn refused as a rewrite does not undo the level it came
-- with.  Guarded on the method existing: the Gen 1 / Gen 2 referees
-- implement it, BattleSim3 never does, and a hub whose sim predates it
-- simply applies the moves as before.
--
-- Who judges what, layer by layer:
--
--   * Wire.battleMoveset (the sanitiser) checks shape and bounds alone: the
--     dialect's move rows, a level within 1..LEVEL_MAX, a `stats` block of
--     the dialect's keys within the sheet's stat bounds, a max HP within
--     1..HP_MAX.  It judges no claim;
--   * this hub decides whether the message is heard at all -- only in the
--     fights against the computer (LEARN_MODES: no cart levels or learns in
--     a link battle, so in a 1v1 / coop_pvp fight it is dropped whole, on
--     every generation) and only for the sender's own seat -- and what a
--     move list may change (learnTo: one slot appended or replaced, every
--     unchanged row keeping the hub's PP and combat fields);
--   * the referee's levelUp decides what a level claim rebuilds (the cart's
--     in-battle CalcStats, the stages, badge boosts, the HP step) and which
--     claims it refuses -- each generation's Turn.levelUp says which.
--
-- Returns whether anything reached the referee (a move list or a level-up).
function M:applyBattleMoveset(record, client, payload)
  if not (record and record.sim and payload) then return false end
  if not LEARN_MODES[record.mode] then return false end
  local fighter = record.sim.byId and record.sim.byId[client.id]
  if not (fighter and type(fighter.mons) == "table") then return false end
  local mon = fighter.mons[payload.mon + 1]
  if not mon then return false end
  local applied
  if self.generation == 3 then applied = applyBattleMoveset3(fighter, payload)
  else
    -- The rows name types on the sender's own axis (tryStartSim's typeMaps).
    local map = record.typeMaps and record.typeMaps[client.id]
    applied = learnTo(self.generation, mon,
      TypeShare.moves(payload.moves, map, Config.BATTLE_TYPE_MAX))
  end
  local evolved = self.generation == 3 and (
    payload.speciesNum ~= nil or payload.species ~= nil or payload.speciesId ~= nil
    or payload.types ~= nil or payload.ability ~= nil or payload.abilityName ~= nil
    or payload.weight ~= nil or payload.beatUp ~= nil)
  if evolved and type(record.sim.evolve) == "function" then
    local taken = record.sim:evolve(client.id, payload.mon + 1, payload)
    applied = taken == true or applied
  end
  local grew = payload.level ~= nil or payload.stats ~= nil or payload.maxHp ~= nil
  if grew and type(record.sim.levelUp) == "function" then
    local taken = record.sim:levelUp(client.id, payload.mon + 1, payload.level, payload.stats, payload.maxHp)
    applied = self.generation ~= 3 or taken == true or applied
  end
  return applied
end

-- List of `{id, count}` → lookup map. Empty / nil → empty map (no items).
--
-- Keys are strings on every generation, because that is how a choice names
-- an item (Wire.battleChoice's `item` is an id-shaped string).  A Gen 3 bag
-- arrives with numeric pret ids (Wire.battleBag) and a Gen 3 choice spells
-- the same id as a numeric string ("13"), so a number is keyed by its
-- tostring -- which is also exactly how the JS twin's object keys spell it.
function M:bagMap(entries)
  local map = {}
  for _, entry in ipairs(entries or {}) do
    if type(entry) == "table" and type(entry.count) == "number" and entry.count > 0 then
      if type(entry.id) == "string" then
        map[entry.id] = entry.count
      elseif type(entry.id) == "number" then
        map[tostring(entry.id)] = entry.count
      end
    end
  end
  return map
end

-- Gen 3's display names for one seat's bag (`name` on a Wire.battleBag entry),
-- keyed like bagMap, so the referee can say "Ann used POTION!" rather than
-- "Ann used an item!" (BattleSim3 Turn's fallback): a Gen 3 bag id is a pret
-- number, which names nothing.  Nothing on the older generations: a Red /
-- Gold bag id is the item's own name in the cart's words, and their referees
-- spell the line from it themselves (BattleSim / BattleSim2 Turn `itemLabel`
-- -- underscores as spaces, POKé, GUARD SPEC.'s stop), "TWINS AMY & MAY used
-- X ATTACK on FOE!" on Gold, so there is no name for a hub to keep.
function M:noteBagNames(record, seat, entries)
  if self.generation ~= 3 then return end
  local names = {}
  for _, entry in ipairs(entries or {}) do
    if type(entry) == "table" and type(entry.name) == "string" and entry.id ~= nil then
      names[tostring(entry.id)] = entry.name
    end
  end
  record.bagNames = record.bagNames or {}
  record.bagNames[seat] = names
end

-- Shallow copy of an id→count bag map (or nil when empty / absent).  A Gen 3
-- fighter's bag is keyed by the numeric id inside BattleSim3; it comes back
-- keyed by string, the hub's spelling (see bagMap).
function M:cloneBagMap(src)
  if type(src) ~= "table" then return nil end
  local out, any = {}, false
  for id, count in pairs(src) do
    if type(id) == "number" then id = tostring(id) end
    if type(id) == "string" and type(count) == "number" and count > 0 then
      out[id] = count
      any = true
    end
  end
  if not any then return nil end
  return out
end

-- The bag a Gen 3 fighter opens with: BattleSim3's list form, numeric ids in
-- id order, each with the display name its owner uploaded.  nil for none.
function M:simBag3(record, seat, bag)
  local names = record.bagNames and record.bagNames[seat] or {}
  local list = {}
  for id, count in pairs(bag or {}) do
    local n = Wire.itemId3(id)
    if n and type(count) == "number" and count > 0 then
      list[#list + 1] = { id = n, count = count, name = names[id] }
    end
  end
  if #list == 0 then return nil end
  table.sort(list, function(a, b) return a.id < b.id end)
  return list
end

-- One trainer, one bag. After Turn.create each NPC fighter holds a clone, so
-- a 2v2 would otherwise drink the kit twice. Alias the remaining seats onto
-- the first fighter's bag (and the hub sheet) so a potion spent on either
-- box is spent once. Wildlife is skipped: those seats carry no bag.
--
-- The kit's names go with it (Gen 3): only the first seat was ever given the
-- bag, so only its fighter holds the display names noteBagNames kept, and a
-- second seat drinking the shared potion was narrated "TRAINER used an
-- item!" beside the first seat's "TRAINER used POTION!".  The older sims keep
-- no names, and nothing is written for them.
function M:shareNpcBags(record)
  local seats = record and record.npcIds
  if not (record and record.sim and type(seats) == "table" and #seats >= 2) then
    return
  end
  if self:isWildSeat(record, seats[1]) then return end
  local primary = record.sim.byId[seats[1]]
  if not primary then return end
  record.bags = record.bags or {}
  for i = 2, #seats do
    local other = record.sim.byId[seats[i]]
    if other then
      other.bag = primary.bag
      if primary.bagNames ~= nil then other.bagNames = primary.bagNames end
    end
    record.bags[seats[i]] = record.bags[seats[1]]
  end
end

-- Items proved present but never decremented (BattleSim noConsume, e.g. Poké Flute).
function M:canSpendBag(record, clientId, itemId)
  if type(itemId) ~= "string" then return false end
  local bag = record and record.bags and record.bags[clientId]
  if not bag then return false end
  return (bag[itemId] or 0) >= 1
end

function M:spendBag(record, clientId, itemId)
  if not self:canSpendBag(record, clientId, itemId) then return false end
  local effect = self.Effects.itemEffect(itemId)
  if effect and effect.noConsume then return true end
  local bag = record.bags[clientId]
  bag[itemId] = bag[itemId] - 1
  if bag[itemId] <= 0 then bag[itemId] = nil end
  return true
end

-- Item stacks are held on choice accept and spent only when the turn leaves
-- the choice phase — so cancel/unchose drops the hold and never refunds.
function M:commitBagHolds(record)
  local holds = record.bagHold
  if not holds then return end
  record.bagHold = {}
  for clientId, itemId in pairs(holds) do
    self:spendBag(record, clientId, itemId)
  end
end

-- After the sim leaves choice, fighter.bag is authoritative (auto-pick and
-- human items both spend there). Mirror it onto the hub sheet and drop holds
-- so we never double-spend with commitBagHolds.
function M:syncBagsFromSim(record)
  record.bagHold = {}
  if not (record and record.sim and record.bags) then return end
  for _, fighter in ipairs(record.sim.fighters or {}) do
    record.bags[fighter.playerId] = self:cloneBagMap(fighter.bag) or {}
  end
end

function M:clearBagHold(record, clientId)
  if not (record and record.bagHold) then return end
  record.bagHold[clientId] = nil
end

function M:holdBag(record, clientId, itemId)
  record.bagHold = record.bagHold or {}
  record.bagHold[clientId] = itemId
end

-- Every seat that owes a party before the fight can open.
function M:seatsNeeded(record)
  local seats = {}
  for _, memberId in ipairs(record.memberIds) do seats[#seats + 1] = memberId end
  for _, npcId in ipairs(record.npcIds or {}) do seats[#seats + 1] = npcId end
  return seats
end

-- The ruleset and every party are in: build the field and start refereeing.
--
-- Answers false and changes nothing when anything is still missing, so it is
-- safe to call from every message that could have been the last one needed.
-- A field the turn machine refuses is the other false: the record is aborted
-- rather than left in battles with sim = nil, which kept every seat marked
-- in a pairing that will never send battle_ready.
function M:tryStartSim(record)
  if not record or record.sim or record.settled then return false end
  if not record.ruleset then return false end
  for _, seat in ipairs(self:seatsNeeded(record)) do
    if not record.parties[seat] then return false end
  end

  local rules = record.ruleset
  -- PROTOCOL 37: on Red and Gold, one type axis for every player's copy, and
  -- each player's own matchups for the types a mod added.  An NPC seat's sheet
  -- is the host's, on the host's axis, and states no chart of its own.
  local shared = nil
  if self.generation ~= 3 then
    local seats = {}
    for _, side in ipairs({ "a", "b" }) do
      for _, seat in ipairs(record.sides[side] or {}) do
        local party = record.parties[seat]
        if party then
          seats[#seats + 1] = { id = seat,
            typeChart = not self:isNpcSeat(record, seat) and party.typeChart or nil }
        end
      end
    end
    shared = TypeShare.merge(self.generation, rules, seats, Config.BATTLE_TYPE_MAX,
      TypeShare.RANKED[record.mode] == true)
    record.typeMaps = shared and shared.maps or nil
  end

  local function fighterOf(seat)
    local party = record.parties[seat]
    if not party then return nil end
    local client = self.clients[seat]
    -- Trainer bags come from the host's side-"b" upload (the trainer's own
    -- kit). An unclaimed seat is empty -- not DEFAULT_NPC_BAG -- so a
    -- Youngster does not spam potions they never carried.
    record.bags = record.bags or {}
    local bag = record.bags[seat]
    if self.generation == 3 then bag = self:simBag3(record, seat, bag)
    else bag = bag and self:cloneBagMap(bag) or nil end
    -- A human seat is named by its connection, never by a payload; an NPC seat
    -- by the trainer's display name its party brought (wave 6: Wire.npcName,
    -- Red / Gold, which the referee prints -- pokered's AI item line is
    -- "<wTrainerName> used <ITEM> on <MON>!"), else "TRAINER" as before.  Its
    -- Red move-choice layers (`aiMods`) ride on the NPC seat alone: the Red
    -- referee reads them for a computer trainer seat (BattleSim Turn
    -- `copyAiMods`), and a human's party has no business naming any.  So do
    -- the computer's item / switch facts (K16 of
    -- docs/plans/gen12-referee-remaining-gaps.md): Red's TrainerAI record
    -- (`aiClass`) and Gold's TrainerClassAttributes bytes (`trainerItems`,
    -- `aiFlags`, `itemSwitch`, `baseReward`), each as Wire.battleParty read it.
    local npc = self:isNpcSeat(record, seat)
    return {
      playerId = seat,
      name = (client and client.name)
        or (npc and (party.name or "TRAINER") or seat),
      aiMods = npc and party.aiMods or nil,
      aiClass = npc and party.aiClass or nil,
      trainerItems = npc and party.trainerItems or nil,
      aiFlags = npc and party.aiFlags or nil,
      itemSwitch = npc and party.itemSwitch or nil,
      baseReward = npc and party.baseReward or nil,
      -- Gold's count-as-species types (K23), as fillBattleParty left them on
      -- this seat (a seat dealt the whole party alone).
      countSpeciesTypes = npc and party.countSpeciesTypes or nil,
      -- PROTOCOL 35: a Gen 3 human seat's own type chart, as Wire.battleParty
      -- read it; its moves fight on it (BattleSim3 Types.mergeCharts).
      -- A ranked fight has one chart for everybody, the ruleset's (below).
      typeTable = (self.generation == 3 and not npc and not TypeShare.RANKED[record.mode])
        and party.typeTable or nil,
      typeRules = shared and shared.own[seat] or nil,
      mons = TypeShare.mons(party.mons, shared and shared.maps[seat], Config.BATTLE_TYPE_MAX),
      badges = party.badges,
      bag = bag,
      -- Gen 2 and Gen 3 only, and only a human seat's: an NPC seat has no
      -- connection and so no cart, and the referees read side a's anyway.
      -- Every human is still connected here -- a seat that drops while the
      -- field is assembling calls the fight off (leaveBattle).
      family = ((self.generation == 2 or self.generation == 3) and client)
        and CART_FAMILY[client.version] or nil,
    }
  end

  local function roster(seats)
    local out = {}
    for _, seat in ipairs(seats or {}) do
      local fighter = fighterOf(seat)
      if fighter then out[#out + 1] = fighter end
    end
    return out
  end

  -- The seed is the intermediator's and nobody else's.
  --
  -- A client may still *send* one -- the message has carried the field since the
  -- lockstep days and refusing it now would drop the whole ruleset over a value
  -- nothing reads -- but a fight whose seed came off the wire is a fight the
  -- authority can replay offline until it finds a run it likes, and then ask for
  -- that run.  Every roll in a mediated battle is drawn from this stream, so
  -- choosing it is the whole of what the intermediator is for.
  --
  -- `forceBattleSeed` is the one way in, and it is a *hub* field rather than a
  -- message: a suite that needs a reproducible fight sets it on the hub it
  -- constructed, which is not something a connection can reach.
  local seed = (type(self.forceBattleSeed) == "number")
    and self.forceBattleSeed or self:battleSeed()
  local typed = shared and shared.rules or rules
  local createOpts = {
    id = record.id,
    mode = record.mode,
    seed = seed,
    chart = typed.chart,
    specialTypes = typed.specialTypes,
    -- Gen 1 / Gen 2: the chart's axis by name, which the referee names a move's
    -- type through -- Gold's badge type boost and side-effect type checks
    -- (BattleSim2 `_typeIdOf`), Red's POISON immunity and FIRE thaw (BattleSim
    -- `typeIndexOf`); never on Gen 3.
    typeIds = typed.typeIds,
    metronomePool = TypeShare.moves(rules.metronomePool, shared and shared.host, Config.BATTLE_TYPE_MAX),
    choiceTimeout = Config.BATTLE_CHOICE_TIMEOUT,
    reconnectGrace = Config.BATTLE_RECONNECT_GRACE,
    resolveTimeout = Config.BATTLE_RESOLVE_TIMEOUT,
    now = battleSeconds(self.clock),
    sides = { a = roster(record.sides.a), b = roster(record.sides.b) },
  }
  -- Gen 3's ruleset is the ordered type table and the packed move pool, plus
  -- the field a wild fight opens on (docs/plans/gen3-battle-sheet.md §3).
  if self.generation == 3 then
    createOpts.typeTable = rules.typeTable
    -- Ranked, no mod's type has a matchup, and the cart's are the host's for
    -- everybody, as TypeShare.merge has it on Red and Gold.
    if TypeShare.RANKED[record.mode] then
      createOpts.typeTable = need("BattleSim3/Types").cartChart(rules.typeTable)
    end
    createOpts.movePool = rules.movePool
    createOpts.terrain = rules.terrain
    createOpts.weather = rules.weather
    createOpts.underwater = rules.underwater
  end
  -- Gold's wTimeOfDay, the host's cart clock (Wire.battleRuleset reads it on
  -- a Gen 2 hub alone), for MORNING SUN / SYNTHESIS / MOONLIGHT
  -- (BattleSim2 Turn.create's `opts.timeOfDay`; absent is its link reading).
  if self.generation == 2 then
    createOpts.timeOfDay = rules.timeOfDay
  end
  -- Gold's wBattleType (K21 of docs/plans/gen12-referee-remaining-gaps.md;
  -- Wire.battleRuleset reads it on a Gen 2 hub alone), for the LURE BALL's
  -- BATTLETYPE_FISH (BattleSim2 Turn.create's `opts.battleType`; absent reads
  -- as no fishing fight).
  if self.generation == 2 then
    createOpts.battleType = rules.battleType
  end
  -- Red's TypeEffects order (Wire.battleRuleset reads `chartOrder` on a Gen 1
  -- hub alone, wave 5), which decides a dual type's effectiveness line and
  -- its "doesn't affect" / "missed" -- the last row AdjustDamageForMoveType
  -- applied (BattleSim Turn.create's `opts.chartOrder`; absent is its
  -- product reading).
  if self.generation == 1 then
    createOpts.chartOrder = typed.chartOrder
  end
  local battle, why = self.Turn.create(createOpts)
  if not battle then
    -- Turn.create answers a reason rather than raising, and this file owns no
    -- logger, so the refusal goes out the seam that already exists for "a
    -- message from this connection was not acted on" -- once per connection,
    -- charged to the authority whose ruleset and parties made the field.
    -- Then the record is called off: leaving it half-open kept every seat
    -- marked in a fight that will never start.
    local host = self.clients[record.hostId]
    if host then
      noteDrop(self, host,
        "this battle could not be assembled: " .. tostring(why))
    end
    self:failMediatedAssembly(record)
    return false
  end
  record.sim = battle
  self:shareNpcBags(record)

  -- The npc seats are advertised under their own ids, not hidden behind the
  -- host's.
  --
  -- They used to be filtered out and the emptied side announced as the host,
  -- because the seat was not an id a client could address -- and src/CoopBattle's
  -- `medMap` then had to guess that an advertised id owning no slot on that side
  -- meant the ownerless ones.  Two seats is one guess too many: with both named,
  -- the map is a lookup again and the trainer's second box has a field slot
  -- rather than being drawn and never spoken about.  Nothing is opened up by
  -- naming them, because a choice is attributed to the connection it arrived on
  -- and no connection is either of these.
  local function advertise(seats)
    local out = {}
    for _, seat in ipairs(seats) do out[#out + 1] = seat end
    -- Wire.battleReady refuses an empty side, so a side that somehow lost every
    -- seat is announced as the host rather than as a message no client reads.
    if #out == 0 and record.hostId then out[1] = record.hostId end
    return out
  end
  self:broadcastBattle(record, Wire.BATTLE_READY, {
    battle = record.id,
    mode = record.mode,
    sides = { a = advertise(record.sides.a), b = advertise(record.sides.b) },
  })
  self:flushBattle(record)
  return true
end

-- Answer for the trainer, for as long as it owes an answer.
--
-- The npc seats have no connection to send mmo.battle_choice, so without this
-- every turn of a coop_npc would sit out BATTLE_CHOICE_TIMEOUT and then be
-- auto-picked anyway -- a minute a turn, which is not a battle.  The pick is the
-- turn machine's own (first move with PP, at the first living foe), so what
-- happens here is exactly what used to happen a minute later.
--
-- The loop is what carries the fight forward rather than a retry: filing the
-- last outstanding choice resolves the turn and opens the next one, where the
-- trainer owes again.  It is bounded because a machine that opened a turn it
-- cannot close is a hub that stops answering anything, and that is a worse
-- failure than a fight that pauses.
function M:fillNpcChoices(record)
  if not record or not record.sim or record.settled then return false end
  local seats = record.npcIds
  if not seats or #seats == 0 then return false end

  local filed = false
  for _ = 1, Config.BATTLE_MON_MAX * Config.COOP_FIGHTERS do
    local any = false
    for _, seat in ipairs(seats) do
      if record.sim:autoPick(seat) then any, filed = true, true end
    end
    if not any then break end
  end
  return filed
end

-- Everyone in the fight, and nobody else.  A member who has dropped is skipped
-- rather than removed: the sim is still holding their grace open.
function M:broadcastBattle(record, msgType, payload)
  for _, memberId in ipairs(record.memberIds) do
    local member = self.clients[memberId]
    if member and member.ready then send(member, msgType, payload) end
  end
end

-- Everything the sim has produced since the last look, then the verdict if it
-- has one.  Called after every message that can move the fight, because the
-- sim buffers and nothing else drains it.
function M:flushBattle(record)
  if not record or not record.sim or record.settled then return end
  -- Before the drain rather than after it: the trainer's answer can be the one
  -- that closes the turn, and the events that turn produced have to go out in
  -- this same pass or nothing else would send them until somebody else spoke.
  -- Nothing here calls back into this function, so the two cannot chase each
  -- other.
  self:fillNpcChoices(record)
  -- Fighter bags are authoritative after resolve (Turn spends on item use,
  -- including NPC auto-pick). Sync the hub sheet and drop holds so we never
  -- double-spend with commitBagHolds.
  --
  -- On Gen 3 the sheet also follows the sim after every turn that resolved,
  -- not only when the phase is caught outside choice: a turn that resolves and
  -- opens the next one inside the same call is back in choice by the time this
  -- runs, and the sheet would go on proving a potion the sim already spent.
  -- (The older generations keep their behaviour byte for byte; the sim still
  -- refuses an overdrawn item there, so the gap is a stale sheet, not a free
  -- heal.)
  if record.sim.phase ~= "choice"
     or (self.generation == 3 and record.bagTurn ~= record.sim.turn) then
    self:syncBagsFromSim(record)
    record.bagTurn = record.sim.turn
  end
  for _, event in ipairs(record.sim:drainEvents()) do
    self:broadcastBattle(record, Wire.BATTLE_EVENT, event)
  end
  local outcome = record.sim:outcome()
  if outcome then self:settleMediated(record, outcome) end
end

-- The clock, for every fight at once.
--
-- Called from update() below, so a host that already pumps the hub pumps the
-- battles too and there is nothing new for src/Client.lua to remember. This is
-- the only thing that fires a choice timeout or expires a reconnect grace: a
-- fight whose players have all gone quiet has no other source of time.
function M:tickBattles(now)
  self:sweepOrphanBattles()
  local seconds = battleSeconds(now or self.clock)
  for _, record in pairs(self.battles) do
    if record.sim and not record.settled then
      record.sim:tick(seconds)
      self:flushBattle(record)
    end
  end
end

-- The fight this connection is still bound to, or nil.
--
-- SESSION_LEAVE of a live sim keeps battleId through reconnect grace so the
-- player can resume -- and so startSession cannot mint a second match beside
-- the one still ticking. A stale pointer (record gone or already settled) is
-- forgotten here rather than blocking them forever.
function M:unsettledBattle(client)
  if not client or not client.battleId then return nil end
  local record = self.battles[client.battleId]
  if not record or record.settled then
    client.battleId = nil
    return nil
  end
  return record
end

-- Abort a fight whose live members no longer point at it.
--
-- A stolen seat (connected, battleId elsewhere) is disconnected from this
-- sim so the partner still bound keeps the field -- a drop, not a wipe.
-- Abort only when no connected member still points here *and* at least one
-- connected member was stolen. Everyone dropped is not an orphan: grace
-- must still run toward forfeit. A coop group is the same event, so the
-- abort goes through closeCoopBattle.
function M:sweepOrphanBattles()
  local records = {}
  for _, record in pairs(self.battles) do
    records[#records + 1] = record
  end
  local doomed
  for _, record in ipairs(records) do
    if not record.settled then
      local stillBound, stolen = false, nil
      for _, memberId in ipairs(record.memberIds or {}) do
        local member = self.clients[memberId]
        if member then
          if member.battleId == record.id then
            stillBound = true
          elseif member.battleId and member.battleId ~= record.id then
            stolen = stolen or {}
            stolen[#stolen + 1] = memberId
          end
        end
      end
      for _, memberId in ipairs(stolen or {}) do
        if record.sim and not record.settled then
          if record.sim:disconnect(memberId) then self:flushBattle(record) end
        end
      end
      if not record.settled and not stillBound and stolen then
        doomed = doomed or {}
        doomed[#doomed + 1] = record
      end
    end
  end
  for _, record in ipairs(doomed or {}) do
    if self.coopBattles[record.id] then
      self:closeCoopBattle(record.id)
    else
      self:abortMediatedBattle(record, "gone")
    end
  end
  for _, client in pairs(self.clients) do
    if client.battleId and not self.battles[client.battleId] then
      client.battleId = nil
    end
  end
end

-- A connection left the field.  Answers true when a live sim started its
-- reconnect grace (the fight continues), false when the record was called off
-- or there was nothing to leave.
function M:leaveBattle(client)
  if not client or not client.battleId then return false end
  local record = self.battles[client.battleId]
  if not record then
    client.battleId = nil
    return false
  end
  if record.sim and not record.settled then
    if record.sim:disconnect(client.id) then self:flushBattle(record) end
    return true
  end
  -- Still collecting parties or a ruleset: there is no fight to pause, so the
  -- one that was being assembled is called off.
  self:abortMediatedBattle(record, "gone")
  return false
end

-- Parties and a ruleset arrived, the turn machine still refused the field.
-- abortMediatedBattle clears battleId; a 1v1 still holds sessionId (busyNow)
-- and a co-op still holds coopBattleId. Those go too, or the seats stay
-- hub-busy waiting for a battle_ready that will never come.
--
-- `agree` is the phrasebook token the screens already have a sentence for
-- ("The battle was called off.") -- `gone` prints as a silent draw.
--
-- Drop matches/coopMatches before the abort broadcast: RESULT is gated on
-- mediated.sim, then leftover paperwork. A failed assembly never had a sim,
-- so a leftover record would still take a vote.
function M:failMediatedAssembly(record)
  if not record then return end
  local id, hostId = record.id, record.hostId
  self.matches[id] = nil
  self.coopMatches[id] = nil
  self:abortMediatedBattle(record, "agree")
  local host = hostId and self.clients[hostId]
  if host and host.sessionId == id then self:endSession(host, "gone") end
  if self.coopBattles[id] then self:closeCoopBattle(id) end
end

-- Call the fight off.  Everybody still owed a grace is disconnected and the
-- clock pushed past it, so the sim reaches its own verdict where it can --
-- a forfeit by the side that is still there beats a draw invented here.
function M:abortMediatedBattle(record, reason)
  if not record or record.settled then return end
  if record.sim then
    for _, memberId in ipairs(record.memberIds) do
      record.sim:disconnect(memberId)
    end
    record.sim:tick(battleSeconds(self.clock) + Config.BATTLE_RECONNECT_GRACE + 1)
    self:flushBattle(record)
    if record.settled then return end
  end
  record.settled = true
  -- No winners and no losers, spelled as their absence: Wire.battleOutcome
  -- refuses an empty id list, so two empty lists would be an outcome no client
  -- would read -- a battle screen with no way out.
  self:broadcastBattle(record, Wire.BATTLE_OUTCOME, {
    battle = record.id,
    outcome = "draw",
    reason = Wire.battleReason(reason) or "agree",
  })
  self:clearBattle(record)
end

-- The verdict, and the only account of the fight anybody gets.
--
-- **This replaces the two-client vote.** mmo.result exists because neither
-- peer in a relayed battle could be believed about its own win, so two
-- agreeing claims stood in for a witness.  Here there *is* a witness -- it did
-- every roll -- so the rating moves on its word alone and a client's report
-- about a mediated fight is ignored rather than weighed.
function M:settleMediated(record, outcome)
  if not record or record.settled then return nil end
  record.settled = true

  local payload = { battle = record.id, outcome = outcome.outcome }
  -- Present only when there is somebody in them, for the reason
  -- abortMediatedBattle gives: an empty list refuses the whole message.
  if outcome.winners and #outcome.winners > 0 then
    payload.winners = outcome.winners
  end
  if outcome.losers and #outcome.losers > 0 then
    payload.losers = outcome.losers
  end
  if outcome.reason then payload.reason = outcome.reason end
  if outcome.how then payload.how = outcome.how end
  if outcome.by then payload.by = outcome.by end
  if outcome.caught then payload.caught = outcome.caught end
  if outcome.catcher then payload.catcher = outcome.catcher end
  -- Pay Day coins: side a's total on a knockout win (BattleSim3 `_checkOver`;
  -- the Gen 1 / Gen 2 referees' `outcome().payDay` from contract K11 of
  -- docs/plans/gen12-referee-gaps-fix.md; none under link rules), and on Red
  -- on an escape too -- `paysDay` has the rule.  A broadcast is already side
  -- a only here: in the three NPC modes every member is a human seated on
  -- side a (`openMediatedBattle` puts the npc seats alone on side b).  On a
  -- run, side a may be the losers list (the referee calls the side that fled
  -- the loser) and is still the side the coins are for.
  if paysDay(self.generation, record.mode, outcome) then payload.payDay = outcome.payDay end
  self:broadcastBattle(record, Wire.BATTLE_OUTCOME, payload)

  local match = self.matches[record.id]
  if match and record.mode == "1v1" then
    -- One battle, one settlement, whatever the verdict: the paperwork goes
    -- either way so nothing can be paid out twice.
    self.matches[record.id] = nil
    self:payMediated(match, payload)
  elseif record.mode == "coop_pvp" and self.coopMatches[record.id] then
    self:payMediatedCoop(self.coopMatches[record.id], record.id, payload)
  end

  self:clearBattle(record)
  return payload
end

-- Pay a 1v1 out of the intermediator's verdict.
--
-- The winners list is player ids and the board deals in names, so the two are
-- joined through the paperwork startSession copied at the first turn -- which
-- is also what makes a rating land on whoever actually fought even if one of
-- them has since left. Every guard settleMatch applies still applies: an
-- impostor anywhere voids the payout, and so does a claim that changed hands
-- between the first turn and this line.
function M:payMediated(match, payload)
  if payload.outcome ~= "win" and payload.outcome ~= "loss"
     and payload.outcome ~= "forfeit" then
    return nil
  end
  local winners, losers = payload.winners or {}, payload.losers or {}
  local winnerId, loserId
  if winners[1] == match.a then
    winnerId, loserId = match.a, match.b
  elseif winners[1] == match.b then
    winnerId, loserId = match.b, match.a
  elseif losers[1] == match.a then
    winnerId, loserId = match.b, match.a
  elseif losers[1] == match.b then
    winnerId, loserId = match.a, match.b
  end
  if not (winnerId and loserId) then return nil end
  if not (match.aRanked and match.bRanked) then return nil end

  local settled = self.board:record(winnerId, loserId, self.clock)
  if not settled then return nil end
  if winnerId == match.a then
    self.board:seen(winnerId, match.aName)
    self.board:seen(loserId, match.bName)
  else
    self.board:seen(winnerId, match.bName)
    self.board:seen(loserId, match.aName)
  end
  self:publishPoints(winnerId, settled.winner.points)
  self:publishPoints(loserId, settled.loser.points)
  return settled
end

-- ...and a 2-on-2, the same way.  The four reports the client-simulated path
-- collected are synthesised from the verdict instead, so settleCoopMatch --
-- which already knows how to rate two sides as teams -- is reached with the
-- unanimity it expects rather than being taught a second entry point.
function M:payMediatedCoop(coop, id, payload)
  if payload.outcome == "draw" then
    self.coopMatches[id] = nil
    return nil
  end
  local won = {}
  for _, memberId in ipairs(payload.winners or {}) do won[memberId] = true end
  for _, memberId in ipairs(coop.everyone or {}) do
    coop.reports[memberId] = won[memberId] and "win" or "loss"
  end
  return self:settleCoopMatch(id)
end

-- Forget the fight and let its players out of it.  A record that outlived its
-- battle would keep every member's battleId pointed at something settled, and
-- the next fight they were offered would find a seat already taken.
-- Dropping the record drops bags with it: a client sheet for this fight,
-- never a hub inventory.
function M:clearBattle(record)
  if not record then return end
  for _, memberId in ipairs(record.memberIds) do
    local member = self.clients[memberId]
    if member and member.battleId == record.id then member.battleId = nil end
  end
  self.battles[record.id] = nil
end

-- ------- friends
--
-- The hub owns exactly one part of this feature: carrying a friend ask to the
-- player it names, and *keeping* it when that player is not here.  The lists
-- themselves live in the two clients (src/Friends.lua's header says why they
-- cannot live here), so nothing below records who is friends with whom -- it
-- records who still owes an answer to whom.
--
-- Everything is keyed by trainer name rather than connection id, because a
-- friendship outlives the connection that made it and a held ask has, by
-- definition, no connection left to hang on.  Wire.nameKey is the fold -- trainer names, upper-cased -- not
-- Rank.keyOf (playerId), because friendships are keyed by the name you play as, so "the same name" means one thing on this hub.
--
-- Kept in step with server/lib/relay.js, which does all of this over its own
-- client table: the same client dials a dedicated hub and a game hosted from
-- inside somebody's copy, so a rule only one of them enforces is a rule that
-- holds on one of the two hosting paths and not the other.

-- Whoever is connected under this name right now, or nil.
--
-- First match wins, and the iteration order of self.clients decides which --
-- which is fine and is why nothing here is drawn from it: two players wearing
-- one unclaimed name is a real state, and either of them is an equally correct
-- answer to "deliver this now rather than holding it".  A wrong guess costs a
-- misdelivered box, not a friendship: the receiving client answers under its
-- own name, and the answer is matched back against the hold by name.
function M:byName(nameKey)
  if not nameKey then return nil end
  for _, client in pairs(self.clients) do
    if client.ready and Wire.nameKey(client.name) == nameKey then return client end
  end
  return nil
end

-- Drop everything this hub has been holding for longer than a week.
--
-- Cheap and lazy: run when something is added rather than on the tick, because
-- the table is empty on nearly every hub and a sweep nobody needs is a sweep
-- that runs sixty times a second for an answer that has not changed.
function M:sweepFriendHolds()
  for key, holds in pairs(self.friendHolds) do
    local kept = {}
    for _, hold in ipairs(holds) do
      if (self.clock - (hold.at or 0)) <= Config.FRIEND_HOLD then
        kept[#kept + 1] = hold
      else
        self.friendHeld = self.friendHeld - 1
      end
    end
    self.friendHolds[key] = #kept > 0 and kept or nil
  end
end

-- Hold one notification for a name, replacing whatever it supersedes.
--
-- One entry per (kind, sender), because all three kinds are idempotent: asking
-- twice is one ask, and a second answer to a question already answered is not
-- a thing that exists.  Without that a client could stack a player's inbox
-- full of the same box by pressing one button repeatedly -- the caps below
-- would bound it, but the player would still be answering the same question
-- eight times.
--
-- Refused rather than trimmed at the global cap: dropping somebody else's
-- held ask to make room for this one would let a flood erase the one
-- notification that mattered.  Per name it is the oldest that goes, which is
-- the other way round on purpose -- eight unanswered asks in one inbox is one
-- player ignoring eight people, and the newest is the one still worth asking.
function M:holdFriend(nameKey, hold)
  if not nameKey then return false end
  self:sweepFriendHolds()
  local holds = self.friendHolds[nameKey]
  if not holds then
    if self.friendHeld >= Config.FRIEND_HOLD_MAX then return false end
    holds = {}
    self.friendHolds[nameKey] = holds
  end

  local fromKey = Wire.nameKey(hold.name)
  for index, held in ipairs(holds) do
    if held.kind == hold.kind and Wire.nameKey(held.name) == fromKey then
      table.remove(holds, index)
      self.friendHeld = self.friendHeld - 1
      break
    end
  end

  if #holds >= Config.FRIEND_HOLD_PER_NAME then
    table.remove(holds, 1)
    self.friendHeld = self.friendHeld - 1
  end
  if self.friendHeld >= Config.FRIEND_HOLD_MAX then return false end

  hold.at = self.clock
  holds[#holds + 1] = hold
  self.friendHeld = self.friendHeld + 1
  return true
end

-- Take one held notification off a name's list, and say whether there was one.
--
-- This is the check that makes an answer safe to forward: only the player an
-- ask was actually addressed to is holding it, so a client that answers a
-- question nobody asked it finds nothing here and is dropped.  Without it any
-- client could send "they said yes" about anybody and write itself onto a
-- stranger's friends list.
function M:takeFriendHold(nameKey, kind, fromKey)
  local holds = nameKey and self.friendHolds[nameKey]
  if not holds then return nil end
  for index, held in ipairs(holds) do
    if held.kind == kind and Wire.nameKey(held.name) == fromKey then
      table.remove(holds, index)
      self.friendHeld = self.friendHeld - 1
      if #holds == 0 then self.friendHolds[nameKey] = nil end
      return held
    end
  end
  return nil
end

-- Send one notification, or hold it for the next time that name is seen.
local function deliverFriend(self, nameKey, kind, payloadType, payload, hold)
  local target = self:byName(nameKey)
  if target then
    send(target, payloadType, payload)
    -- An ask stays held even when it was delivered: the player it reached may
    -- close the game without answering, and "asked once, into a session that
    -- ended" is exactly the case this whole table exists for.  Everything else
    -- is spent on delivery.
    if kind ~= "ask" then return true end
  end
  return self:holdFriend(nameKey, hold)
end

-- Everything this hub has been keeping for the player who just walked in.
--
-- Called from admit, after the welcome and the join broadcast: the client has
-- to have its own id and its roster before a box can be put in front of it,
-- and an ask arriving ahead of the welcome would reach a client with no
-- friends list open to answer from (src/Friends.lua's onAsk refuses one).
--
-- Asks are re-delivered and *kept*; answers and removals are spent.  That
-- asymmetry is the feature: an ask is outstanding until it is answered, so a
-- player who logs out mid-prompt is asked again next time, whereas an answer
-- is news that has now been delivered.
function M:flushFriendHolds(client)
  local key = Wire.nameKey(client.name)
  local holds = key and self.friendHolds[key]
  if not holds then return 0 end
  self:sweepFriendHolds()
  holds = self.friendHolds[key]
  if not holds then return 0 end

  local kept, sent = {}, 0
  for _, hold in ipairs(holds) do
    if hold.kind == "ask" then
      -- No `from` id: the asker may not be here, and inventing one would give
      -- the receiving client an id to answer to that means somebody else's
      -- connection.  The name is what the answer travels by anyway.
      local asker = self:byName(Wire.nameKey(hold.name))
      send(client, Wire.FRIEND_ASK,
        { from = asker and asker.id or nil, name = hold.name })
      kept[#kept + 1] = hold
    elseif hold.kind == "answer" then
      send(client, Wire.FRIEND_ANSWER,
        { name = hold.name, accept = hold.accept == true })
      self.friendHeld = self.friendHeld - 1
    else
      send(client, Wire.FRIEND_REMOVE, { name = hold.name })
      self.friendHeld = self.friendHeld - 1
    end
    sent = sent + 1
  end
  self.friendHolds[key] = #kept > 0 and kept or nil
  return sent
end

-- ------- handlers

local handlers = {}

handlers[Wire.HELLO] = function(self, client, msg)
  if client.ready then return end
  if Wire.int(msg.proto, 0, 9999) ~= Config.PROTOCOL then
    return self:refuseClient(client, ("This game speaks protocol %d; yours "
      .. "speaks %s."):format(Config.PROTOCOL, tostring(msg.proto)))
  end
  -- PROTOCOL 20: missing generation defaults to 1 (Wire.generation); 3 is a
  -- generation from PROTOCOL 30, so a FireRed or Emerald client is refused by
  -- a Gen 1 or Gen 2 hub here instead of being read as Gen 1.  A generation
  -- this hub has never heard of is refused too, never guessed.  Same
  -- sentences as server/lib/relay.js so a client cannot tell which path
  -- refused it.
  local generation = Wire.generation(msg.generation)
  if generation == nil then
    return self:refuseClient(client, ("This hub is for generation %d; yours "
      .. "is not a generation it knows."):format(self.generation))
  end
  if generation ~= self.generation then
    return self:refuseClient(client, ("This hub is for generation %d; yours "
      .. "is generation %d."):format(self.generation, generation))
  end
  local name = Wire.name(msg.name)
  if not name then
    return self:refuseClient(client, "That trainer name can't be used here.")
  end
  local playerId = Wire.playerId(msg.playerId)
  if not playerId then
    return self:refuseClient(client, "That player id can't be used here.")
  end
  -- A courtesy, not the gate: admit() re-checks, because on a coded hub the
  -- seat is not charged until the challenge is answered and everything that
  -- greeted in between would otherwise sail past this.
  if self:isFull() then
    return self:refuseClient(client, self:fullMessage())
  end

  -- Held rather than applied: on a hub with a code this peer is not a
  -- player yet, and half-applied fields would be a player nobody admitted.
  client.hello = {
    name = name,
    playerId = playerId,
    generation = generation,
    -- Only a cart of the generation just admitted (Wire.version): a viewer
    -- maps this player's sprite through it, and a version that contradicts
    -- the room would map it for a cart nobody here is playing.
    version = Wire.version(msg.version, generation),
    sprite = Wire.spriteId(msg.sprite) or Config.defaultSpriteFor(self.generation),
    profile = Wire.profile(msg.profile),
    map = Wire.mapId(msg.map),
    x = Wire.int(msg.x, 0, 4096),
    y = Wire.int(msg.y, 0, 4096),
    facing = Wire.facing(msg.facing) or "down",
  }

  if client.trusted or not self:requiresCode() then
    return self:admit(client)
  end

  -- Challenging after hello rather than on connect keeps the client's
  -- send-hello-immediately flow intact, and spends no nonce on a peer whose
  -- protocol did not match anyway.
  local nonce = self:newNonce()
  if not nonce then
    return self:refuseClient(client, "This game can't take players right now.")
  end
  client.nonce = nonce
  send(client, Wire.CHALLENGE, { nonce = nonce })
end

handlers[Wire.AUTH] = function(self, client, msg)
  -- Only while a challenge is outstanding, and the nonce is spent the moment
  -- it is read -- pass or fail -- so neither a captured response nor a second
  -- guess can be tried against the same challenge.
  if client.ready or not client.nonce then return end
  local nonce = client.nonce
  client.nonce = nil

  local response = Wire.hex(msg.response, Config.DIGEST_HEX)
  local expected = self.joinCode and Sha256.hmacHex(self.joinCode, nonce)
  -- Sha256.equals, never ==: a plain compare on a digest returns as soon as
  -- two bytes differ, and a peer that can time this hub's answer recovers a
  -- valid response one byte at a time.
  if not (response and expected and Sha256.equals(expected, response)) then
    return self:refuseClient(client, "That join code was not accepted.")
  end
  self:admit(client)
end

handlers[Wire.MOVE] = function(self, client, msg)
  if not client.ready then return end
  local map = Wire.mapId(msg.map)
  local x, y = Wire.int(msg.x, 0, 4096), Wire.int(msg.y, 0, 4096)
  if map and x and y then
    client.map, client.x, client.y = map, x, y
  else
    -- no cell means "not in the world right now" (a battle, a menu): the
    -- player stays on the roster but stops being placeable
    client.map, client.x, client.y = nil, nil, nil
  end
  if Wire.facing(msg.facing) then client.facing = msg.facing end
  -- Client-truth, and strict on purpose: only a literal boolean true counts
  -- as a fast step -- a sprint or a bike, the sender's business which --
  -- and everything else -- absent, 0, "", "yes", null -- is walking pace.
  -- The rule is strictness rather than coercion because this hub and the
  -- Node hub (server/lib/relay.js) have to broadcast the same thing for the
  -- same wire bytes, and Lua and JS truthiness disagree on exactly the
  -- values a malformed client sends: 0 and "" are true to Lua's `and` and
  -- false to JS's Boolean().  Comparing against true is the one test both
  -- languages answer identically for every JSON value.
  client.fast = msg.fast == true
  -- Client-truth, and strict for exactly the reason `fast` is: the two hubs
  -- have to publish the same roster for the same wire bytes, and comparing
  -- against true is the one test Lua and JS answer identically for every
  -- JSON value a malformed client can send.
  client.busy = msg.busy == true
  self:broadcast(Wire.MOVE, presenceOf(self, client), client.id)
end

-- Smallest gap between two character changes from one player.  The chat
-- gate's window (Config.CHAT_GATE, half a second), for a sharper reason
-- than scrollback: an avatar bakes its sheet when it spawns, so every other
-- client in the game despawns and respawns this player to redraw them, and
-- an ungated change is one client making everyone else's world flicker for
-- free.  A literal rather than Config.CHAT_GATE itself, and fixed rather
-- than a host setting, because server/lib/relay.js has to refuse at exactly
-- the same moment for the same bytes -- one number moving would leave the
-- two hosting paths gating differently.
local SPRITE_GATE = 0.5

-- The character a player is wearing, changed mid-session.
--
-- The one field of a presence that used to be settled at hello and never
-- again.  It is stored here and said once; from then on presenceOf carries
-- the new value in every MOVE, JOIN and WELCOME by itself, so a client that
-- missed this message -- or joined after it -- is healed by the player's
-- next step rather than by anything extra sent from here.
handlers[Wire.SPRITE] = function(self, client, msg)
  if not client.ready then return end
  -- The identifier sanitiser, exactly as hello uses it (Wire.spriteId, never
  -- Wire.text -- prose rules eat the underscore).  An id this hub cannot
  -- make sense of costs its sender the message and nothing more.
  local sprite = Wire.spriteId(msg.sprite)
  if not sprite or sprite == client.sprite then return end

  -- Checked after the no-op above, so a client re-sending the character it
  -- is already wearing does not arm the gate against the next real change.
  if self.clock - client.lastSprite < SPRITE_GATE then return end
  client.lastSprite = self.clock

  client.sprite = sprite
  -- Broadcast with no exception, like publishPoints: the player it is about
  -- hears it too.  Their own presence is not in their own roster, so this is
  -- the message that confirms the hub took the change.
  --
  -- **Nothing fallible sits between the store above and this line, and the
  -- announcement goes out before anything else that could throw.** The store
  -- is what arms the no-op guard at the top of this handler, so a store that
  -- was never announced is not a lost message -- it is a permanently lost
  -- one: the client's reconcile loop (src/Client.lua's SPRITE_RETRY) re-sends
  -- the same id for the rest of the session and every retry is eaten by
  -- `sprite == client.sprite`, with nobody else ever told. That is a whole
  -- session's worth of silence bought by one throw, so the order is the
  -- invariant: say it, then do the rest.
  self:broadcast(Wire.SPRITE, { id = client.id, sprite = sprite })
  -- The board learns the new face too, so a RANKING answer given after this
  -- draws the character the player is wearing now rather than the one they
  -- greeted in.  The same call admit() makes, under the same guard: a player
  -- who does not own the name has no business writing to its row.  Last,
  -- because it is the one call here that reaches state this handler does not
  -- own, and a leaderboard portrait is not worth anyone's announcement.
  if client.ranked then self.board:seen(client.id, client.name, client.sprite) end
end

handlers[Wire.CHAT] = function(self, client, msg)
  if not client.ready then return end
  local scope = Wire.SCOPES[msg.scope] and msg.scope or nil
  local text = Wire.text(msg.text, Config.MESSAGE_MAX)
  if not (scope and text) then return end

  if self.clock - client.lastChat < Config.CHAT_GATE then return end
  client.lastChat = self.clock

  local payload = { from = client.id, name = client.name,
                    scope = scope, text = text }

  if scope == "private" then
    local target = self.clients[Wire.id(msg.to) or ""]
    if target and target.ready then send(target, Wire.CHAT, payload) end
    return
  end

  -- A party line reaches the party wherever they are: no radius, no map,
  -- no target to type.  A client that is not in one is dropped rather than
  -- broadcast -- a scope that quietly widened to everybody would be the
  -- worst possible failure for a message somebody meant privately.
  if scope == "party" then
    if not client.partyId then return end
    for _, member in ipairs(self:partyMembers(client.partyId)) do
      if member.id ~= client.id then send(member, Wire.CHAT, payload) end
    end
    return
  end

  if scope == "local" then
    if not client.map then return end
    for id, other in pairs(self.clients) do
      if id ~= client.id and other.ready and other.map == client.map then
        local distance = math.max(math.abs(other.x - client.x),
                                  math.abs(other.y - client.y))
        if distance <= Config.LOCAL_RADIUS then
          send(other, Wire.CHAT, payload)
        end
      end
    end
    return
  end

  self:broadcast(Wire.CHAT, payload, client.id)
end

handlers[Wire.REQUEST] = function(self, client, msg)
  if not client.ready or client.sessionId then return end
  local kind = Wire.KINDS[msg.kind] and msg.kind or nil
  if not kind then return end
  -- Silence here strands the asker the same way a vanished target used to:
  -- the client holds `outgoing` until a decline or session lands.  Kind is
  -- already known, so the reply can name the ask it is refusing.  A live
  -- fight or co-op group is occupancy without a trade session, so it must
  -- decline rather than drop.
  if self:unsettledBattle(client) or client.coopBattleId then
    return send(client, Wire.DECLINE,
      { name = client.name, kind = kind, reason = "busy" })
  end
  local target = self.clients[Wire.id(msg.to) or ""]
  -- Asking somebody who is not here any more is answered, not dropped.
  --
  -- Silence was the old answer, and it is the worst one available: the asker
  -- holds an `outgoing` that nothing will ever clear, which marks them busy
  -- for the rest of the session -- refusing every invite they receive and
  -- turning away every one they try to send.  A roster row goes stale for
  -- the length of one broadcast, so this is reachable by simply pressing
  -- BATTLE at the wrong moment.
  --
  -- No name on it: there is no client left to read one off, and the asker
  -- falls back to the name it asked under (see Sessions:onDecline).
  if not (target and target.ready) then
    return send(client, Wire.DECLINE, { kind = kind, reason = "gone" })
  end
  if target.id == client.id then return end
  if hubBusy(self, target) then
    return send(client, Wire.DECLINE,
      { name = target.name, kind = kind, reason = "busy" })
  end

  -- Two invites that crossed are an agreement, not a collision.
  --
  -- Both of them pressed BATTLE inside one round trip, which is exactly what
  -- two friends who just agreed to fight do.  Each client marks itself busy
  -- the moment it asks, so each refused the other's invite as it landed and
  -- both players read "they refused" about somebody who had in fact just
  -- asked them.  Nothing is missing here that a yes/no box would add: both
  -- sides asked for this fight, unprompted, and the box would only be asking
  -- one of them to confirm a thing they had already chosen.
  --
  -- Resolved on the hub rather than by a rule on each client because only
  -- the hub sees both asks, and a tie-break the two clients derive
  -- separately is a tie-break that can disagree.  The kind has to match --
  -- a trade crossing a battle is two different requests, not one agreement,
  -- and it falls through to the ordinary path.  `target` hosts: they asked
  -- first, which is the same rule the ordinary path uses.
  if target.pendingTo == client.id and target.pendingKind == kind then
    target.pendingTo, target.pendingKind = nil, nil
    return self:startSession(target, client, kind)
  end

  client.pendingTo = target.id
  client.pendingKind = kind
  send(target, Wire.REQUEST,
    { from = client.id, name = client.name, kind = kind })
end

handlers[Wire.RESPOND] = function(self, client, msg)
  if not client.ready then return end
  local kind = Wire.KINDS[msg.kind] and msg.kind or nil
  local asker = self.clients[Wire.id(msg.to) or ""]
  if not (kind and asker and asker.ready) then return end

  -- only the player who was actually asked can answer, and only while the
  -- ask is still outstanding
  if asker.pendingTo ~= client.id then return end
  asker.pendingTo, asker.pendingKind = nil, nil

  if not msg.accept then
    -- Carried through rather than read: the reason belongs to the client
    -- that refused -- only it knows whether a person pressed NO or its own
    -- guard answered for them -- and the closed set is what stops a forged
    -- one putting an invented sentence on the asker's screen.  Absent stays
    -- absent, which is how a human no still reads as one.
    return send(asker, Wire.DECLINE, { name = client.name, kind = kind,
                                       reason = Wire.declineReason(msg.reason) })
  end
  if hubBusy(self, client) or hubBusy(self, asker) then
    return send(asker, Wire.DECLINE,
      { name = client.name, kind = kind, reason = "busy" })
  end
  self:startSession(asker, client, kind)
end

-- The asker takes the request back before it is answered.  Only they can:
-- pendingTo lives on their connection, and a forged cancel from somebody
-- else has nothing to clear.  The player holding the yes/no box is told,
-- so they are not left answering an ask nobody is waiting on any more.
handlers[Wire.REQUEST_CANCEL] = function(self, client)
  if not client.ready then return end
  local targetId = client.pendingTo
  if not targetId then return end
  client.pendingTo, client.pendingKind = nil, nil
  local target = self.clients[targetId]
  if target and target.ready then
    send(target, Wire.REQUEST_CANCEL, { from = client.id, name = client.name })
  end
end

-- The invite, and the two answers to it.
--
-- Deliberately the same shape as the trade/battle request above -- one
-- outstanding ask per client, only the player who was asked may answer it,
-- and the ask is spent on the first answer -- because it is the same
-- problem, and a second, subtly different handshake living beside the first
-- would be two things to keep right instead of one.
--
-- What is *not* shared is the state it guards: a party is independent of a
-- session, so two friends may team up while one of them is mid-trade.  Being
-- busy stops you battling, not travelling together.
handlers[Wire.PARTY_INVITE] = function(self, client, msg)
  if not client.ready then return end
  -- Asker may already have a partyId when that party still has room
  -- (# < PARTY_MAX).  Do not silent-drop an asker who is in a 2-person party.
  if client.partyId then
    if #self:partyMembers(client.partyId) >= Config.PARTY_MAX then return end
  end
  local target = self.clients[Wire.id(msg.to) or ""]
  if not (target and target.ready) or target.id == client.id then return end
  -- Answered here rather than forwarded: the asker learns at once that this
  -- player is taken, instead of waiting on a prompt nobody will ever see.
  -- Target must be unattached.
  if target.partyId then
    return send(client, Wire.PARTY_DECLINE,
      { name = target.name, reason = "in_party" })
  end
  client.partyPendingTo = target.id
  send(target, Wire.PARTY_INVITE, { from = client.id, name = client.name })
end

handlers[Wire.PARTY_RESPOND] = function(self, client, msg)
  if not client.ready then return end
  local asker = self.clients[Wire.id(msg.to) or ""]
  if not (asker and asker.ready) then return end

  -- only the player who was actually asked can answer, and only while the
  -- ask is still outstanding
  if asker.partyPendingTo ~= client.id then return end
  asker.partyPendingTo = nil

  if not msg.accept then
    return send(asker, Wire.PARTY_DECLINE, { name = client.name, reason = "no" })
  end
  -- Re-checked at the moment of forming, not only when the invite went out:
  -- either of them could have joined somebody else's party while this one
  -- sat on screen waiting for a human to read it.
  -- Invitee must be unattached; asker's party must have room (or both free).
  if client.partyId then
    return send(asker, Wire.PARTY_DECLINE,
      { name = client.name, reason = "in_party" })
  end
  if asker.partyId then
    if #self:partyMembers(asker.partyId) >= Config.PARTY_MAX then
      return send(asker, Wire.PARTY_DECLINE,
        { name = client.name, reason = "in_party" })
    end
    return self:joinParty(asker.partyId, client)
  end
  self:startParty(asker, client)
end

handlers[Wire.PARTY_LEAVE] = function(self, client)
  if not client.ready then return end
  self:leaveParty(client, "peer_left")
end

-- What the person you are travelling with just did in a fight.  Party-only,
-- same fan-out as a party chat line: the sender already knows, so they are
-- not told again.  `name` is stamped from the connection -- a client that
-- supplied its own would be writing lines on its partner's screen under
-- somebody else's nick.  Kept in step with server/lib/relay.js.
handlers[Wire.PARTY_EVENT] = function(self, client, msg)
  if not client.ready or not client.partyId then return end
  local event = Wire.partyEvent({
    kind = msg.kind,
    species = msg.species,
    level = msg.level,
    trainer = msg.trainer,
    -- Wire.partyEvent requires name; stamp the real one before sanitising so
    -- a forged outbound name cannot pass validation and then get overwritten.
    name = client.name,
    from = client.id,
  })
  if not event then return end

  -- The chat gate, on the chat window, for the same reason chat has one:
  -- this is prose appearing unasked-for in the corner of somebody else's
  -- screen, and a modified client sending it in a loop is the whole attack.
  -- Honest traffic is at most one per battle, so half a second costs a
  -- legitimate partner nothing.  server/lib/relay.js gates it at the same
  -- moment, on the same interval.
  if self.clock - (client.lastPartyEvent or -math.huge) < Config.CHAT_GATE then
    return
  end
  client.lastPartyEvent = self.clock

  local payload = {
    kind = event.kind,
    species = event.species,
    level = event.level,
    trainer = event.trainer,
    from = client.id,
    -- The sanitised value, not the raw field it was stamped from: the two
    -- agree today, and reading the one Wire vouched for is what keeps them
    -- agreeing if the sanitiser ever normalises a name on the way through.
    name = event.name,
  }
  for _, member in ipairs(self:partyMembers(client.partyId)) do
    if member.id ~= client.id then send(member, Wire.PARTY_EVENT, payload) end
  end
end

-- ------- friends
--
-- Three handlers, and the asymmetry between them is the security model.  The
-- ask is forwarded on the sender's say-so, because the worst it can do is put
-- a yes/no box in front of somebody who says no.  The *answer* is not: a
-- client that could send one to anybody would be a client that adds itself to
-- a stranger's list without ever being agreed to, so it is only passed on when
-- this hub is holding the matching ask.  The removal needs no check at all,
-- because the hub stamps the sender's own name on it -- the only thing a
-- forged one achieves is taking its sender off somebody's list, which is what
-- the message says it does.

handlers[Wire.FRIEND_ASK] = function(self, client, msg)
  if not client.ready then return end
  local target = self.clients[Wire.id(msg.to) or ""]
  if not (target and target.ready) or target.id == client.id then return end

  local mine = Wire.nameKey(client.name)
  local theirs = Wire.nameKey(target.name)
  -- Two connections wearing one name on a hub that never claimed it.  There is
  -- no friendship to form between a name and itself, and the hold table is
  -- keyed by name, so an ask filed here would be one this player could answer
  -- on the asker's behalf.
  if not (mine and theirs) or mine == theirs then return end

  -- Gated on the chat window, for the reason mmo.party_event is: this puts
  -- prose and a modal on somebody else's screen unasked, and a modified client
  -- pressing it in a loop is the whole attack.  Honest traffic is one ask per
  -- friendship, so half a second costs nobody anything.
  if self.clock - (client.lastFriendAsk or -math.huge) < Config.CHAT_GATE then
    return
  end
  client.lastFriendAsk = self.clock

  deliverFriend(self, theirs, "ask", Wire.FRIEND_ASK,
    { from = client.id, name = client.name },
    { kind = "ask", name = client.name })
end

handlers[Wire.FRIEND_ANSWER] = function(self, client, msg)
  if not client.ready then return end
  local mine = Wire.nameKey(client.name)
  local asker = Wire.nameKey(msg.toName)
  if not (mine and asker) then return end

  -- The gate: only somebody who is actually holding an ask from this name may
  -- answer it, and the ask is spent on the first answer.
  if not self:takeFriendHold(mine, "ask", asker) then return end

  local accept = msg.accept == true
  deliverFriend(self, asker, "answer", Wire.FRIEND_ANSWER,
    { name = client.name, accept = accept },
    { kind = "answer", name = client.name, accept = accept })
end

handlers[Wire.FRIEND_REMOVE] = function(self, client, msg)
  if not client.ready then return end
  local mine = Wire.nameKey(client.name)
  local theirs = Wire.nameKey(msg.toName)
  if not (mine and theirs) or mine == theirs then return end

  -- Anything still outstanding between the two of them goes with it, in both
  -- directions: an ask that outlived the friendship it was about is a box
  -- somebody would be answering about a decision already made.
  self:takeFriendHold(mine, "ask", theirs)
  self:takeFriendHold(theirs, "ask", mine)

  deliverFriend(self, theirs, "remove", Wire.FRIEND_REMOVE,
    { name = client.name }, { kind = "remove", name = client.name })
end

-- ------- co-op

-- "I am standing at this fight, waiting."  Forwarded to every other member
-- of this client's party -- a 3-person party waiting at a trainer must tell
-- both partners -- and refused outright for a client with no party, because
-- an offer nobody can accept is a message with nowhere to go.
handlers[Wire.COOP_WAIT] = function(self, client, msg)
  if not client.ready or not client.partyId then return end
  local battle = Wire.battleKey(msg.battle)
  if not battle then return end
  local partners = self:partnersOf(client)
  if #partners == 0 then return end

  -- Optional mode: only coop_wild is stored (Party vs Wild auto-join). Absent
  -- keeps the trainer WAIT/JOIN invite path.
  local mode = Wire.coopOfferMode(msg.mode)
  -- Optional overworld npcId / event (PROTOCOL 20): invite joiners need the
  -- waiter's concrete trainer to mark beaten. Dropped when absent or wild.
  local npcId = (not mode) and Wire.npcId(msg.npcId) or nil
  local event = (not mode) and Wire.eventFlag(msg.event) or nil
  client.coopOffer = {
    battle = battle,
    label = Wire.label(msg.label),
    map = Wire.mapId(msg.map),
    mode = mode,
    npcId = npcId,
    event = event,
    -- Stamped so the sweep can expire it on the same clock the partner's
    -- client already uses; without one the two ends disagreed about whether
    -- the fight was still joinable.
    startedAt = self.clock,
  }
  local offer = {
    from = client.id,
    name = client.name,
    battle = battle,
    label = client.coopOffer.label,
    map = client.coopOffer.map,
  }
  if mode then offer.mode = mode end
  if npcId then offer.npcId = npcId end
  if event then offer.event = event end
  for _, partner in ipairs(partners) do
    send(partner, Wire.COOP_OFFER, offer)
  end
end

handlers[Wire.COOP_CANCEL] = function(self, client, msg)
  if not client.ready then return end
  local reason = Wire.coopReason(msg and msg.reason) or "left"
  -- Own standing offer withdrawn (STOP / timeout).
  if client.coopOffer then
    return self:clearCoopOffer(client, reason)
  end
  -- Partner opted out of this wait (PARTY WILD/NPC off). Record them on the
  -- waiter's offer so COOP_JOIN does not seat them, but do not clear the
  -- offer and do not tell the host -- another partner can still join.
  -- Must not reuse `no`: that would force the host solo.
  if reason == "skip" then
    for _, partner in ipairs(self:partnersOf(client)) do
      if partner.coopOffer then
        partner.coopOffer.skip = partner.coopOffer.skip or {}
        partner.coopOffer.skip[client.id] = true
        return
      end
    end
    return
  end
  -- Partner declined our invite: clear the waiter's offer and tell them so
  -- they can go in alone. Only `no` takes this path -- other reasons without
  -- an own offer are noise from a client that is not waiting.  Walk every
  -- other member: partnerOf alone can miss the waiter in a 3-person party.
  if reason == "no" then
    for _, partner in ipairs(self:partnersOf(client)) do
      if partner.coopOffer then
        partner.coopOffer = nil
        send(partner, Wire.COOP_DECLINE, { name = client.name, reason = "no" })
        break
      end
    end
  end
end

-- "Yes, I'll join you."  The one message that ends a wait.
--
-- Every condition is re-checked here and not taken on the client's word: that
-- the two are actually in one party, that the offer still stands, and that it
-- is the *same* fight.  The last is what stops a modified client dragging its
-- partner out of wherever they are into a battle they never walked up to.
handlers[Wire.COOP_JOIN] = function(self, client, msg)
  if not client.ready or not client.partyId then return end
  local host = self.clients[Wire.id(msg.to) or ""]
  if not (host and host.ready) or host.id == client.id then return end
  if host.partyId ~= client.partyId then return end

  local offer = host.coopOffer
  local battle = Wire.battleKey(msg.battle)
  if not (offer and battle and offer.battle == battle) then
    -- Too late: the waiter already went in alone (or walked off). Tell the
    -- joiner so a yes that raced a withdraw is not silence -- same sentence
    -- their confirm would have gotten from onOfferEnd.
    send(client, Wire.COOP_OFFER_END, { reason = "alone" })
    return
  end

  -- Taken off the table before either side is told, so a second join racing
  -- this one finds nothing to accept rather than starting the fight twice.
  host.coopOffer = nil
  client.coopOffer = nil

  -- Seat host + joiner + every other party member who has not opted out of
  -- this wait (`offer.skip`). The joiner is always seated -- JOIN is the
  -- override after a skip. All-ON 3-person parties still seat everyone:
  -- nobody skipped. A silent 2vN for an all-ON trio is the bug this keeps.
  local skip = offer.skip or {}
  local members = {}
  local memberIds = {}
  local seated = {}
  local function seat(who)
    if not who or seated[who.id] then return end
    seated[who.id] = true
    members[#members + 1] = { id = who.id, name = who.name }
    memberIds[#memberIds + 1] = who.id
  end
  seat(host)
  seat(client)
  for _, member in ipairs(self:partyMembers(client.partyId)) do
    if not skip[member.id] then seat(member) end
  end

  -- The two sides of one agreement, told differently on purpose: the player
  -- who was waiting learns *who* joined (it is the answer they have been
  -- standing there for), and the player who joined is handed the roster,
  -- because they never had one.
  --
  -- The mode is taken from the offer when the waiter named one: coop_wild for
  -- Party vs Wild (auto-join grass), otherwise coop_npc for the trainer path.
  -- The four-way path is the only one that makes a `coop_pvp`, because it is
  -- the only one where both sides are players.
  -- "c", for startSession's reason: sessions and co-op battles share the
  -- `battles` table and are numbered by two counters that know nothing of each
  -- other.
  local id = "c" .. tostring(self.nextCoopAsk)
  self.nextCoopAsk = self.nextCoopAsk + 1
  local mode = offer.mode == "coop_wild" and "coop_wild" or "coop_npc"
  if not self:openCoopBattle(id, memberIds,
    { mode = mode, hostId = host.id }) then
    host.coopOffer = offer
    -- `alone` is the closest closed COOP_OFFER_END token; there is no `busy`.
    send(client, Wire.COOP_OFFER_END, { reason = "alone" })
    return
  end

  -- `plan` is the hub's mediated battle id (`c*`). Without it the waiting
  -- host's CoopBattle has no battleId, uploadMediated is a no-op, and the
  -- fight silently stays on host CoopSim while the joiner alone holds `c*`.
  -- `id` remains the joiner (who joined), matching what clients already read.
  send(host, Wire.COOP_JOINED,
    { id = client.id, name = client.name, plan = id, allies = members })
  -- `host` names the client that simulates. It is the player who was already
  -- standing at the fight, because they are the one *guaranteed* to have
  -- walked into the encounter -- the joiner usually has too, but a join taken
  -- from the ACTIONS menu never went near them. `mode` rides so the joiner's
  -- CoopBattle opens as coop_wild without re-deriving from a cleared offer.
  -- `npcId` / `event` (PROTOCOL 20) ride so a menu joiner can finish the
  -- trainer off without a local BattleState -- never fuzzy-matched by class.
  -- Every seated non-host gets COOP_BATTLE so a third seat is not left
  -- holding a mediated id with no screen -- and an opted-out member is
  -- not handed one they turned off.
  local battleMsg = {
    id = id, side = "a", allies = members, battle = battle, host = host.id,
    mode = mode,
  }
  if offer.npcId then battleMsg.npcId = offer.npcId end
  if offer.event then battleMsg.event = offer.event end
  for _, memberId in ipairs(memberIds) do
    if memberId ~= host.id then
      local member = self.clients[memberId]
      if member and member.ready then send(member, Wire.COOP_BATTLE, battleMsg) end
    end
  end
end

-- Battle traffic, fanned out to everyone else in the same battle.
--
-- The payload is forwarded unread, exactly as mmo.relay's is -- the hub does
-- not simulate a battle here any more than it does a 1v1 -- so its *shape* is
-- the only thing that can be judged, and Wire.payloadOk is what judges it.
handlers[Wire.COOP_RELAY] = function(self, client, msg)
  if not client.ready or not client.coopBattleId then return end

  -- ...unless the hub is running this one, in which case the same cut
  -- mmo.relay gets applies and for the same reason.
  --
  -- **The cut engages when the sim does, not when the group opens**, and that
  -- is the one place the co-op path deliberately differs from the 1v1.  A
  -- group exists from the moment two players agree; the fight only becomes
  -- mediated when a ruleset and every party have arrived.  Cutting at the
  -- group would take the client-simulated path away from a client that has
  -- not been rewritten to upload one yet, and would take it away *silently*
  -- -- a partner watching a battle screen that never advances.  So the two
  -- coexist for exactly as long as it takes one fight to become mediated, and
  -- no longer: the moment an intermediator owns the rolls, a second set of
  -- them fanned out from a client is the desync it looks like.
  local mediated = self.battles[client.coopBattleId]
  if mediated and mediated.sim then
    return noteDrop(self, client,
      "this co-op battle is mediated -- the battle_* types are the way in")
  end

  if not Wire.payloadOk(msg.payload) then
    return noteDrop(self, client, "the co-op payload is not a shape we forward")
  end
  local group = self.coopBattles[client.coopBattleId]
  for _, memberId in ipairs((group and group.members) or {}) do
    if memberId ~= client.id then
      local member = self.clients[memberId]
      if member and member.ready then
        send(member, Wire.COOP_MSG, { from = client.id, payload = msg.payload })
      end
    end
  end
end

-- The four-way ask.  Two parties, four players, and three answers to collect.
-- A player says their co-op battle is finished.
--
-- One goodbye closes the whole group rather than removing one member: a co-op
-- battle ends for everybody at the same moment, so a group that outlived one
-- of its players would be a group with nothing left to carry.
handlers[Wire.COOP_LEAVE] = function(self, client)
  if not client.ready or not client.coopBattleId then return end
  -- ...except while the hub is refereeing it, where one player walking out is
  -- a disconnection and not a verdict.  The others keep fighting, and the
  -- leaver's grace decides whether they come back or forfeit -- ending the
  -- whole thing on their say-so would hand any of the four a way to void a
  -- battle they were losing.
  local record = self.battles[client.coopBattleId]
  if record and record.sim then
    if record.sim:disconnect(client.id) then self:flushBattle(record) end
    return
  end
  self:closeCoopBattle(client.coopBattleId)
end

handlers[Wire.COOP_CHALLENGE] = function(self, client, msg)
  if not client.ready or not client.partyId then return end
  if client.coopAskId then return end
  local target = self.clients[Wire.id(msg.to) or ""]
  if not (target and target.ready) or target.id == client.id then return end
  -- Not in a party, or in *ours*: a party cannot challenge itself, and the
  -- client already refuses both with a sentence -- this is the hub declining
  -- to take a modified one at its word.
  if not target.partyId or target.partyId == client.partyId then return end
  if target.coopAskId then return end

  local mine = self:partyMembers(client.partyId)
  local theirs = self:partyMembers(target.partyId)
  -- Square-only PvP: equal sizes, and that size is 2 or 3 (not == PARTY_MAX).
  -- On mismatch or a size-1 party, decline with reason mismatch -- NEVER a
  -- silent return (that left the asker hanging on "Nobody answered in time").
  local n = #mine
  if n ~= #theirs or (n ~= 2 and n ~= 3) then
    return send(client, Wire.COOP_DECLINE,
      { name = target.name, reason = "mismatch" })
  end

  local id = "c" .. tostring(self.nextCoopAsk)
  self.nextCoopAsk = self.nextCoopAsk + 1

  local sideA, sideB, everyone = {}, {}, {}
  for _, member in ipairs(mine) do
    sideA[#sideA + 1] = member.id
    everyone[#everyone + 1] = member.id
  end
  for _, member in ipairs(theirs) do
    sideB[#sideB + 1] = member.id
    everyone[#everyone + 1] = member.id
  end

  self.coopAsks[id] = {
    asker = client.id, name = client.name,
    sideA = sideA, sideB = sideB, everyone = everyone,
    -- The asker's own yes is implied by asking; needed scales with size
    -- (3 for 2v2, 5 for 3v3).
    answers = { [client.id] = true },
    needed = #everyone - 1,
    startedAt = self.clock,
  }
  for _, memberId in ipairs(everyone) do
    local member = self.clients[memberId]
    if member then member.coopAskId = id end
  end

  for _, memberId in ipairs(everyone) do
    if memberId ~= client.id then
      local member = self.clients[memberId]
      local side = member.partyId == client.partyId and "a" or "b"
      send(member, Wire.COOP_ASK,
        { id = id, from = client.id, name = client.name, side = side })
    end
  end
end

handlers[Wire.COOP_ANSWER] = function(self, client, msg)
  if not client.ready then return end
  local id = Wire.id(msg.id)
  local ask = id and self.coopAsks[id]
  if not ask then return end
  -- Only somebody actually in this ask can answer it, and the asker cannot
  -- answer their own -- their yes was spent on asking.
  if client.coopAskId ~= id or client.id == ask.asker then return end

  if not msg.accept then
    return self:endCoopAsk(id, client.name, "no")
  end
  -- Counted rather than incremented, so a client that sends yes twice cannot
  -- talk the hub into starting a battle its fourth player never agreed to.
  if ask.answers[client.id] then return end
  ask.answers[client.id] = true

  local yes = 0
  for _ in pairs(ask.answers) do yes = yes + 1 end
  if yes > ask.needed then self:startCoopBattle(id) end
end

-- ------- the four things a client says during a fight the hub is running
--
-- What comes back -- mmo.battle_ready, mmo.battle_event, mmo.battle_outcome --
-- is sent from the methods above rather than from here, because it is the
-- sim's word rather than an answer to any one message.

-- The ephemeral ruleset: the type chart this one match runs under.
--
-- A `seed` still parses, because the field has ridden this message since the
-- lockstep days, but tryStartSim does not read it -- see the note there for why
-- the RNG is the intermediator's alone.
--
-- The authority's to upload and nobody else's -- the asker in a 1v1, the
-- player who was already standing at the trainer in a co-op fight.  Not
-- because a guest's chart would be worse, but because two charts is a fight
-- with no answer to "which", and taking the second to arrive would let either
-- side re-roll the matchups by sending one late.
handlers[Wire.BATTLE_RULESET] = function(self, client, msg)
  local record = mediatedOf(self, client)
  if not record or record.sim then return end
  if client.id ~= record.hostId then return end

  local ruleset = Wire.battleRuleset(msg, self.generation)
  if not ruleset then
    return noteDrop(self, client,
      "the ruleset is not a shape we can fight under")
  end
  record.ruleset = ruleset
  self:tryStartSim(record)
end

-- One combatant's team.  Stored under the seat it belongs to -- normally the
-- sender's own -- and the fight opens on the message that completes the set.
handlers[Wire.BATTLE_PARTY] = function(self, client, msg)
  local record = mediatedOf(self, client)
  if not record or record.sim then return end

  local party = Wire.battleParty(msg, self.generation)
  if not party then
    return noteDrop(self, client, "the party is not a shape we can fight with")
  end
  -- The battle it names has to be the one this connection is in.  A party for
  -- another fight is not a party that was mis-addressed, it is a sheet whose
  -- sender believes it is being used somewhere else.
  if party.battle ~= record.id then return end

  if not self:fillBattleParty(record, client, party) then return end
  self:tryStartSim(record)
end

-- One turn's intent.  Who it is from is the connection it arrived on and never
-- a field, so there is nothing here for a modified client to spend somebody
-- else's turn with.
handlers[Wire.BATTLE_CHOICE] = function(self, client, msg)
  local record = mediatedOf(self, client)
  if not record or not record.sim then return end

  -- The hub's generation, so each field is read where its cart has it: Gen
  -- 3's `dexCaught` on a Gen 3 hub, BATON PASS's `pass` on a Gen 2 or Gen 3
  -- hub (wave 5: Gold's too), Red's MIMIC pick `mimic` on a Gen 1 hub.
  local choice = Wire.battleChoice(msg, self.generation)
  if not choice or choice.battle ~= record.id then return end
  -- Item choices are proved against the bag uploaded with the party
  -- (PROTOCOL 15). A missing stack costs the message and nothing else —
  -- same silence as a refused choice — so the turn clock keeps running.
  -- The stack is *held* until the turn resolves; cancel clears the hold.
  if choice.action == "item"
     and not self:canSpendBag(record, client.id, choice.item) then
    return
  end
  if not record.sim:submitChoice(client.id, choice) then return end
  if choice.action == "item" then
    self:holdBag(record, client.id, choice.item)
  elseif choice.action == "cancel" then
    self:clearBagHold(record, client.id)
  end
  self:flushBattle(record)
end

-- Back inside the grace.
--
-- What this covers is a client that left the *field* -- backed out to the
-- overworld, dropped its session, lost the battle screen to a crash it
-- recovered from -- and still holds the connection it was fighting on.  A peer
-- whose socket actually died cannot come back through here at all: identity on
-- this hub is the connection, so the returning process is a new client with a
-- new id and its fight forfeits when the grace runs out.
handlers[Wire.BATTLE_MOVESET] = function(self, client, msg)
  local record = mediatedOf(self, client)
  if not record or not record.sim then return end
  local payload = Wire.battleMoveset(msg, self.generation)
  if not payload or payload.battle ~= record.id then return end
  if self:applyBattleMoveset(record, client, payload) then self:flushBattle(record) end
end

handlers[Wire.BATTLE_RECONNECT] = function(self, client, msg)
  local record = mediatedOf(self, client)
  if not record or not record.sim then return end
  local rejoin = Wire.battleReconnect(msg)
  if not rejoin or rejoin.battle ~= record.id then return end
  record.sim:reconnect(client.id)
  self:flushBattle(record)
end

handlers[Wire.RELAY] = function(self, client, msg)
  if not client.ready or not client.sessionId then
    return noteDrop(self, client, "sender is not in a session")
  end
  -- PROTOCOL 10's hard cut, and it is a cut rather than a preference.
  --
  -- A mediated battle exists for every battle session this hub brokers, so
  -- from here on the engine's lockstep vocabulary has nowhere to go: the two
  -- clients would agree a seed between themselves and fight a second,
  -- invisible battle beside the one the hub is resolving, and the first
  -- disagreement would be a player watching their own screen contradict the
  -- outcome they are about to be sent.  Trade sessions are untouched -- there
  -- is no trade sim here and there is not going to be one.
  if self.battles[client.sessionId] then
    return noteDrop(self, client,
      "this battle is mediated -- the battle_* types are the way in")
  end
  local peer = self:peerOf(client)
  if not peer then
    return noteDrop(self, client, "the session has no other side")
  end
  if Wire.id(msg.to) ~= peer.id then
    return noteDrop(self, client, "addressed to someone who is not the peer")
  end
  if not Wire.payloadOk(msg.payload) then
    return noteDrop(self, client, "payload is deeper or larger than the cap")
  end
  -- The hub does not read the payload. It is the engine's own link
  -- vocabulary, and interpreting it here would couple this to a protocol
  -- the game already owns.
  send(peer, Wire.RELAY, { from = client.id, payload = msg.payload })
end

handlers[Wire.SESSION_LEAVE] = function(self, client)
  self:endSession(client, "peer_left")
end

handlers[Wire.RESULT] = function(self, client, msg)
  if not client.ready then return end
  local id = Wire.id(msg.session)
  local outcome = Wire.outcome(msg.outcome)
  if not (id and outcome) then return end

  -- A fight the hub itself resolved has no use for a vote.  settleMediated
  -- paid out from the witness's verdict already; an honest report here is
  -- redundant and a dishonest one is the whole thing that path removes.
  --
  -- Gated on the sim rather than on the record, because a record exists for
  -- every battle session from the moment it opens.  Until a ruleset and both
  -- parties arrive the two clients are still on the lockstep path and their
  -- vote is still the only account of the fight there is.
  local mediated = self.battles[id]
  if mediated and mediated.sim then return end

  -- A co-op battle files under its own paperwork, because four players report
  -- one battle rather than two.
  if self.coopMatches[id] then
    return self:reportCoop(id, client, outcome)
  end

  local match = self.matches[id]
  -- No paperwork means the battle was never here, was scored already, or
  -- finished longer ago than the grace period. All three are the same
  -- answer: nothing happens, and nobody is told off for it.
  if not match then return end
  if client.id ~= match.a and client.id ~= match.b then return end
  -- First answer stands. A client that could revise its report could keep
  -- trying until it matched whatever its opponent said.
  if match.reports[client.id] then return end

  match.reports[client.id] = outcome
  self:settleMatch(id)
end

handlers[Wire.RANKS] = function(self, client)
  if not client.ready then return end
  -- Gated like chat: answering means sorting every rating this hub holds,
  -- and the screen that asks is one a player can sit on.
  if self.clock - (client.lastRanks or -math.huge) < Config.RANK_QUERY_GATE then
    return
  end
  client.lastRanks = self.clock
  send(client, Wire.RANKING, { entries = self.board:top(Config.RANK_TOP) })
end

handlers[Wire.PING] = function(self, client)
  send(client, Wire.PONG, {})
end

-- ------- entry points

function M:receive(client, msg)
  if not client then return end
  if not self.clients[client.id]
     and not (client.ephemeralId and self.byEphemeral
              and self.byEphemeral[client.ephemeralId] == client) then
    return
  end
  if type(msg) ~= "table" or type(msg.type) ~= "string" then return end
  local handler = handlers[msg.type]
  if not handler then return end
  -- Contained, matching server/lib/relay.js handle(): a Turn/Damage throw must
  -- not take the LAN host down. The next message still lands; the fight's own
  -- resolveDeadline is what finishes a wedge left mid-resolve.
  local ok, err = pcall(handler, self, client, msg)
  if not ok and self.onHandlerError then
    self.onHandlerError(msg.type, client.id, err)
  end
end

function M:update(dt)
  self.clock = self.clock + (dt or 0)

  -- Before the sweeps, deliberately: a fight that ends on this tick should be
  -- told to its players from the clock that ended it, not from whatever the
  -- next message to arrive happens to be. src/HostServer.lua already calls
  -- this every frame, so a host that pumps the hub pumps its battles too and
  -- there is nothing new for src/Client.lua to remember.
  self:tickBattles(self.clock)

  -- Reap connections that never finished introducing themselves. Without
  -- this a peer can hold a slot indefinitely simply by saying nothing.
  --
  -- **One budget for the whole handshake** (Config.HANDSHAKE_TIMEOUT, ten
  -- seconds), anchored at accept and never extended: being challenged buys
  -- a peer no extra time, so an unanswered challenge is exactly as reapable
  -- as an unspoken hello and re-sending hello for a fresh nonce cannot renew
  -- anything.  server/lib/limits.js measures the same ten seconds from the
  -- same moment, which is the point -- one client dialling the two hosting
  -- paths must not meet two different deadlines.
  local stale
  for _, client in pairs(self.clients) do
    if not client.ready
       and (self.clock - (client.since or 0)) > Config.HANDSHAKE_TIMEOUT then
      stale = stale or {}
      stale[#stale + 1] = client
    end
  end
  for _, client in ipairs(stale or {}) do
    if client.peer then
      client.peer:send({ type = Wire.ERROR, message = "Took too long to join." })
      client.peer:close()
    end
    self:drop(client)
  end

  -- Finished battles nobody ever agreed on. Dropped rather than guessed at:
  -- one report is not a result, and a hub that kept them would grow a table
  -- of unfinished arguments for as long as it ran.
  local expired
  for id, match in pairs(self.matches) do
    if match.endedAt
       and (self.clock - match.endedAt) > Config.RANK_REPORT_GRACE then
      expired = expired or {}
      expired[#expired + 1] = id
    end
  end
  for _, id in ipairs(expired or {}) do self.matches[id] = nil end

  -- Four-way asks nobody finished answering.  Reaped rather than left, because
  -- three players are holding a box for each one and coopAskId is what stops
  -- them being asked anything else -- an ask that never resolved would lock
  -- all four out of the feature for as long as the hub ran.
  local cold
  for id, ask in pairs(self.coopAsks) do
    if (self.clock - (ask.startedAt or 0)) > Config.COOP_ASK_TIMEOUT then
      cold = cold or {}
      cold[#cold + 1] = id
    end
  end
  for _, id in ipairs(cold or {}) do self:endCoopAsk(id, nil, "timeout") end

  -- Co-op battles nobody finished reporting, on the same grace the 1v1
  -- paperwork gets and for the same reason: an argument nobody settled is not
  -- a table the hub should carry for as long as it runs.
  local stale2
  for id, match in pairs(self.coopMatches) do
    if (self.clock - (match.startedAt or 0)) > Config.RANK_REPORT_GRACE then
      stale2 = stale2 or {}
      stale2[#stale2 + 1] = id
    end
  end
  for _, id in ipairs(stale2 or {}) do self.coopMatches[id] = nil end

  -- Relay groups whose battle never said goodbye -- a client that crashed
  -- rather than disconnected. Closed properly rather than dropped, so the
  -- members are let out of it too.
  local dead
  for id, group in pairs(self.coopBattles) do
    if (self.clock - (group.startedAt or 0)) > Config.COOP_BATTLE_MAX then
      dead = dead or {}
      dead[#dead + 1] = id
    end
  end
  for _, id in ipairs(dead or {}) do self:closeCoopBattle(id) end
end

-- Tell everyone the game is over, then forget them. Called when the host
-- stops hosting or leaves: there is no host migration, so the honest thing
-- is to say so rather than leave clients talking to a dead listener.
function M:shutdown(message)
  for _, client in pairs(self.clients) do
    if client.peer then
      client.peer:send({
        type = Wire.ERROR,
        message = message or "The host ended the game.",
      })
      client.peer:close()
    end
  end
  self.clients, self.count, self.players = {}, 0, 0
  self.sessions, self.parties = {}, {}
  -- The asks and the battles go with the connections they were between; there
  -- is nobody left to answer one or to fight the other.  A fight in progress
  -- does not survive the process that was refereeing it.
  self.coopAsks, self.coopBattles, self.coopMatches = {}, {}, {}
  self.battles = {}
  -- The board survives: it is the hub's record, not the connection's, and a
  -- host who stops and starts a game has not un-won anybody's battles. The
  -- half-reported matches do not -- their sessions are gone.
  self.matches = {}
end

M.presenceOf = presenceOf

return M
