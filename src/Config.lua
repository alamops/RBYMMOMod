-- Shared constants.  Anything two modules both need lives here, so the
-- resolver in main.lua never has to break a cycle.

local M = {}

M.MOD_ID = "rby_mmo"

-- Bumped when a wire change is not backward compatible.  The hub refuses a
-- client whose PROTOCOL differs, with a message naming both versions --
-- silently talking a different dialect is the worst failure mode here.
--
-- 3 added parties.  Nothing was removed, so an older client's messages would
-- all still parse -- but the failure that mattered is the other direction:
-- against a protocol-2 hub, an invite and a party chat line are message
-- types and a scope that hub has never heard of, and its handler table
-- answers an unknown type with silence.  The player would press INVITE and
-- watch nothing happen, forever, with nothing on screen to act on.  A
-- refusal that names both versions is the better sentence, so the number
-- moved.
--
-- 4 adds ranked PVP, and moved for the same reason rather than a different
-- one: a protocol-3 hub has never heard of a battle result or a leaderboard
-- request, so a newer client would report every match into silence and open
-- a RANK screen that never fills.  This number lives here and in
-- server/lib/relay.js -- bump them together.
--
-- 5 was claimed twice, by two branches that had never met: once for pace
-- (the `fast` flag on mmo.move -- "this step was taken at the fast pace",
-- set by a sprint *or* the bike, since both cost 8 frames a tile) and once
-- for co-op battles (a protocol-4 hub has never heard of mmo.coop_wait: a
-- player would press WAIT FOR <friend> and stand there while their partner
-- is never told).  Each 5 was a different vocabulary, so a client and hub
-- that both said "5" could still be talking past each other -- exactly the
-- silence this number exists to turn into a sentence.  6 is the first
-- number that means both.
--
-- And then 6 was claimed twice in exactly the same way, before it ever
-- shipped: once by that union, and once for changing character in the
-- middle of a game (mmo.sprite -- a hub that has never heard the type
-- answers it with silence, so the player who picked somebody new would be
-- the only person in the game who could see it).  7 is the first number
-- that means all of it.
--
-- 8 is mmo.party_event -- what the person you are travelling with just did,
-- fanned out by the hub to the party and to nobody else.  The rule that moved
-- every number above moves this one: a protocol-7 hub has never heard the
-- type, so its handler table answers it with silence, and a player would
-- watch their partner fight all evening and never be told a thing.  Neither
-- end could tell that from an ordinary quiet route, which is exactly the
-- silence this number exists to turn into a sentence.  This number lives here
-- and in server/lib/relay.js -- bump them together.
--
-- 9 is mmo.request_cancel -- the asker withdrawing a trade/battle request
-- before it is answered.  A protocol-8 hub has never heard the type, so
-- cancelling would clear the asker's local wait while the hub still held
-- pendingTo: the other player could still accept and pull them into a
-- session they thought they had walked away from.  Silence is worse than a
-- refusal that names both versions, so the number moved.
--
-- 10 is the mediated battle: the seven mmo.battle_* types in src/Wire.lua,
-- through which an intermediator -- the dedicated hub, or a LAN host -- owns
-- every roll in an MMO fight instead of one of the players' clients.  A
-- protocol-9 hub relays and never simulates, so it has never heard any of the
-- seven and its handler table answers each with silence.  The failure that
-- silence buys is worse than any of the ones above it: the two players agree
-- to fight, each uploads a party into nothing, and then both stand in front of
-- a battle that never starts, waiting on a mmo.battle_ready no process on the
-- other end is going to send -- and there is no local fallback left to catch
-- them, because the mediated path is a hard cut and the old lockstep handoff
-- is gone.  A refusal naming both versions is the only sentence either player
-- can act on.  This number lives here and in server/lib/relay.js -- bump them
-- together.
--
-- 11 is the mediated battle event `chose` -- a seat filed this turn's answer,
-- so peers can keep the wait line accurate without an `act` fan-out -- and
-- `unchose`, which clears that mark when a player cancels a choice they already
-- submitted.  From PROTOCOL 12, `moves` syncs the live move list after
-- Transform or Mimic (`mon` absent), and after PP is spent or restored
-- (`mon` = party index).  A protocol-10
-- intermediator never emits either kind, so a newer client's wait line would
-- name players who have already answered, or keep
-- naming players who walked their answer back, and neither failure looks like
-- lag -- both read as "still choosing".  A refusal naming both versions is the
-- only sentence either player can act on.  This number lives here and in
-- server/lib/relay.js -- bump them together.
--
-- 13 extends `mmo.battle_ruleset` with optional `specialTypes` (Gen1 phys/spec
-- by type index) and `metronomePool` (ephemeral move sheets for Metronome).
-- A protocol-12 intermediator strips both, so Special damage stays atk/def and
-- Metronome keeps saying "But nothing happened".  Refusal naming both versions
-- is the only sentence either player can act on.
--
-- 14 is the mediated FIGHT/ITEM/SWITCH/RUN surface, item targeting, `mode=wild`,
-- and catch outcomes. 15 adds an optional battle `bag` on `mmo.battle_party`
-- so the hub can refuse / debit item choices against the uploaded sheet.
-- Absent bag means empty: a protocol-14 client that never uploads one cannot
-- spend items on a 15 hub. Refusal naming both versions is the only sentence
-- either player can act on.
--
-- 17 is friends -- mmo.friend_ask, mmo.friend_answer and mmo.friend_remove.
-- Those types landed as PROTOCOL 10 on the parallel main line while this
-- branch claimed 10–16 for mediation and persistent playerId; a protocol-16
-- intermediator answers all three with silence, and this is the one feature
-- whose answer may legitimately arrive *later* -- the hub holds an ask for a
-- player who is offline -- so "nothing yet" is an ordinary state, and a player
-- would have no way at all to tell it apart from a hub that cannot do this.
--
-- 18 is Party vs Wild: mode token `coop_wild` (two humans vs one wild NPC seat)
-- and an optional `catcher` player id on `mmo.battle_outcome` so a successful
-- ball names who keeps the mon. A protocol-17 hub's closed BATTLE_MODES set
-- drops `coop_wild` opens, and its outcome cleaner strips an unknown `catcher`
-- field -- either way the partner never joins the grass fight, or both clients
-- grant (or neither does) because ownership was never named. Refusal that
-- names both versions is the only sentence either player can act on.
--
-- 20 carries two features that both claimed 19 on parallel branches:
-- (a) the generation lock on `mmo.hello` -- clients carry `generation` (1|2)
-- and the hub refuses a mismatch (Gen1 hub ↔ Gen1 clients only; Gen2 hub ↔
-- Gen2 only); (b) co-op invite-joiner rematch cleanup -- optional overworld
-- `npcId` and event-flag id on `mmo.coop_wait` / `mmo.coop_offer` /
-- `mmo.coop_battle`, taken from the waiter's engine `checkpointOrigin`. A
-- protocol-19 (or 18) hub that lacks either silently drops fields or skips
-- the gen check, so a Gold client could join a Red room, or a menu joiner
-- never learns which trainer to mark beaten. Refusal that names both
-- versions is the only sentence either player can act on.
-- 21: the referee emits `exp` battle events (facts only -- slot, species,
-- level, participants; the hub prices nothing) after a faint in wild /
-- coop_wild / coop_npc fights, and clients apply the gain to their own
-- save. A 20-vocabulary client drops the unknown kind silently, so a
-- mixed pairing would resolve the same fight with one player levelling
-- and the other not -- a turn the two players saw differently. Refusal
-- naming both versions beats invisible non-progression.
-- This number lives here and in server/lib/relay.js -- bump them together.
--
-- 22 is `speciesId`: an optional registry id on each `mmo.battle_party`
-- battler sheet, which the referee relays back on `send`, `switch` and `exp`.
-- Every other way this wire names a monster is the token the fight is
-- *narrated* under -- and that token is the **nickname** when the monster has
-- one -- so the client opposite had nothing to look a front pic, a level pill
-- or an exp base rate up by. A nicknamed monster arrived on the other player's
-- screen as an empty box at Lv 1 and fell for no exp at all. A protocol-21
-- intermediator strips the field off the upload and states none on the events,
-- which is precisely that failure, and it is the kind no player can diagnose
-- from inside the fight: the names are right, the HP bars are right, and only
-- the picture and the number under it are wrong. Refusal naming both versions
-- is the only sentence either player can act on.
-- This number lives here and in server/lib/relay.js -- bump them together.
--
-- 23 is the invite that stopped refusing itself, and it moves two fields.
-- (a) `busy` on `mmo.move` is now *read* by the hub and OR'd into the busy
-- every roster row is drawn from -- it was sent by every client and thrown
-- away by both hubs, so a player in an ordinary wild or trainer fight was
-- published as free to ask and their client refused the invite a second
-- later. (b) `mmo.decline` carries an optional `reason` from the closed
-- Wire.DECLINE_REASONS set, and `mmo.respond` carries it on the way in, so
-- an auto-refusal reads as "BOB is in a battle." instead of wearing the
-- sentence a person pressing NO earns. A protocol-22 hub keeps discarding
-- the flag and stripping the reason, which is exactly the bug: invites
-- refused with nothing on either screen to say why, and a roster nobody
-- could trust. Refusal naming both versions is the only sentence either
-- player can act on.
--
-- 24 is `maxHp`: what a bar is out of, stated by the referee on `send` -- and
-- on the `drain` an HP UP produces, which is the one thing in a fight that
-- moves the ceiling itself.  Every other reading of HP on this wire is a
-- current number, so a client had no handle on the maximum at all and took the
-- largest HP it had ever seen on a seat for it.  That is right for a monster
-- that walks out whole and wrong for every one that does not: a party monster
-- that ended the last fight on 42 of 200 opened the next one drawing a *full*
-- bar, with both HUDs printing "42/42", and it stayed wrong for the rest of
-- that fight because nothing later ever raises the guess.  A protocol-23
-- intermediator states none and a client falls back to the guess, which is
-- exactly the failure -- and it is on the player's *own* monster, which is the
-- one bar they read every turn.
--
-- 25 is the `team` battle event: a seat's party roster, as ball states -- how
-- many monsters it brought, and which of them are healthy, statused or down.
-- Every other event on this wire is about the field, and that is the right
-- scope for all of them but one question: how much does the other player have
-- left.  Both clients upload a party to the referee and neither uploads one to
-- the other, and `mmo.relay` is hard-cut for the length of a mediated fight, so
-- the referee is the only party to the exchange that can answer it.  A
-- protocol-24 intermediator emits no such kind, and `Wire.battleEvent` drops an
-- unknown one whole -- so the roster chip beside a peer's name would sit empty
-- for the entire fight while the player's own filled in normally.  That is the
-- worst shape this failure could take: not a blank screen but a *half*-drawn
-- one, which reads as "they brought nothing" rather than as a hub that cannot
-- do this.  Refusal naming both versions is the only sentence either player can
-- act on.
--
-- **This branch has now been bumped out of a number twice**, first off 23 by
-- the invite fix and then off 24 by `maxHp`, which makes four occasions this
-- file has recorded (the two 5s, the two 6s, 17/20, and these).  The rule has
-- not moved and did not need to: two branches that both say N and mean
-- different vocabularies are precisely the silence this number exists to turn
-- into a sentence, so the second to land moves rather than sharing.  25
-- therefore means *all* of it -- a client that says 25 speaks 23's and 24's
-- vocabularies too -- which is why the roster chip merges main rather than the
-- other way round.  The pattern is worth reading as a fact about the project
-- rather than as bad luck: several branches are open against this wire at any
-- time, and the number is cheap to move while a shared one is not.
--
-- 26 is `name`: an optional display name on each move of an
-- `mmo.battle_party` battler sheet, which is what the referee narrates the
-- move under.  `id` is a registry identifier and stays one -- it is what a
-- client looks a move animation and a move-menu label up by -- but it was
-- also the only spelling of the move on the wire, so every sentence the
-- referee wrote said it: "NIRE used DOUBLE_KICK", "DOUBLE_KICK is disabled",
-- "NIRE learned MIRROR_MOVE".  The screen showed the slug in the one place a
-- player reads the fight.  This is the same split `species` / `speciesId`
-- already carries (PROTOCOL 22), in the other direction: there the wire had
-- the display token and needed the id; here it had the id and needed the
-- display token.  A protocol-25 intermediator strips the field off the upload
-- and narrates under the id exactly as before -- which is the bug, not a
-- crash, so refusal naming both versions is what tells a player why their
-- fight reads wrong.
--
-- **This one asked for 23 as well**, and is the third branch in a row to be
-- moved off a number rather than share one -- which is the paragraph above
-- proving itself rather than contradicting itself.  26 means all of it: a
-- client that says 26 speaks 23's, 24's and 25's vocabularies too.
--
-- 27 is 3-player parties (`PARTY_MAX` 3) and the 3-wide mediated fields that
-- follow from it (`COOP_SIDE` / `COOP_FIGHTERS` as products of that cap).  A
-- party of three, a 3-on-3 open, or a target at field slot 4 or 5 is a closed
-- seating contract a protocol-26 hub still treats as a pair of humans, a
-- `coop_wild` of exactly two, and a `FIELD_MAX` of 0‥3 -- so the third
-- member, the third seat, or the wider target is dropped or answered with
-- silence rather than a sentence.  Refusal naming both versions is the only
-- line either player can act on.
--
-- **A parallel unmerged branch also asked for 27** (`mmo.battle_moveset` /
-- learn-move on the fix-learning tip).  If that lands first, this number
-- moves rather than sharing -- the same rule the two 5s, the two 6s, and the
-- 23s already proved.  27 on this line means the party/field widen; a later
-- tip that needs another bump takes the next free integer.
-- This number lives here and in server/lib/relay.js -- bump them together.
--
-- 30 is Gen 3: FireRed, LeafGreen and Emerald, all three on one hub, and it
-- moves three things.
-- (a) `generation` on `mmo.hello` reads 1, 2 *or 3*, and both hubs lock to
-- any of the three.  A protocol-29 hub clamps every value outside 1..2 to 1,
-- so it does not refuse a FireRed client -- it *admits* one into a Red room,
-- where every step, trade and fight afterwards is two carts talking past each
-- other with nothing on either screen to say so.  That is the worst failure
-- this number exists to turn into a sentence.  A generation a hub does not
-- know is now refused rather than clamped; a *missing* one is still Gen 1,
-- the one-release compat reading 20 made for legacy-shaped hellos.
-- (b) An optional `version` on the hello -- the cart, from the closed
-- Wire.VERSIONS set (firered, emerald, red, gold, ...) -- kept only when it
-- belongs to the generation the hub admitted, and carried on every presence.
-- One Gen 3 hub seats three carts whose overworld graphics share no player
-- name (FireRed's hero is RED_NORMAL, Emerald's is BRENDAN_NORMAL, and
-- neither name exists on the other cart), so a viewer maps a partner's
-- sprite through the version it was sent from, the way the carts' own Cable
-- Club does.  A protocol-29 hub drops the field, and every cross-version
-- avatar would fall back to a guess.
-- (c) Landing in the same release: the Gen 3 battle sheet dialect
-- (docs/plans/gen3-battle-sheet.md -- abilities, held items, natures, IVs to
-- 31) that a Gen 3 hub referees.  A protocol-29 intermediator refuses or
-- strips every field of it.
-- Refusal naming both versions is the only sentence either player can act
-- on.  This number lives here and in server/lib/relay.js -- bump them
-- together.
-- 31 carries Gen 3 mid-battle level, stats and maximum HP on battle_moveset.
-- A protocol-30 referee discards that growth and fights on starting stats.
-- 32 carries Gen 3 evolution on battle_moveset (species, types, ability,
-- weight and Beat Up stats) and the referee's `evolve` event, so the partner
-- and the referee see the evolved form for the rest of the fight.  A
-- protocol-31 referee discards those fields and keeps the uploaded pre-evo
-- sheet.
-- 33 lifts the Gen 3 sheet's speciesNum cap from 411 (the carts' own
-- SPECIES_LAST) to 65535, so a species mod's slots past 411 (WoobleDex's
-- National #387-1025 and forms) can fight.  A protocol-32 hub refuses such a
-- sheet whole, and a protocol-32 client refuses the snapshot that carries
-- one -- a fight that never starts with nothing to say why, which is what a
-- version refusal turns into a sentence.
-- 34 lifts the Gen 3 move row's `num` cap from 354 (the carts' MOVE_LAST) to
-- 65535 the same way, so a move mod's numbers past 354 (WoobleDex's new
-- moves, its new moves) can be used.  The referee resolves a move
-- from the row the sheet carries (effect, power, type ...), never from a
-- table of its own, so a number it has no list for plays by its effect.  A
-- protocol-33 hub refuses such a sheet whole, which is why this moves.
-- 35 lets a Gen 3 `mmo.battle_party` carry its seat's own `typeTable`, so a
-- move mod's type (WoobleDex's Fairy) fights on its owner's chart and borrows
-- rows a vanilla copy lacks; the chart cap goes 150 -> 200 triples.  A
-- protocol-34 hub would drop the chart and fight Fairy as neutral.
-- 36 reads a Gen 3 sheet's `heldItem` and `ability` (and the events that name
-- them) to 65535 rather than 376 / 77, so item and ability mods ride whole;
-- a protocol-35 hub refuses such a sheet.  It also fixes the order Red and
-- Gold count their types in (MediatedBattle.typeOrder): the carts' own types
-- first, a mod's after, so a player with a type mod and one without mean the
-- same type by the same index.  An older client counts them alphabetically.
-- 37 lets a move row carry `extra`, a content mod's own effect as data
-- (src/MoveExtra.lua): stages, a status, flinch, drain or recoil, healing,
-- strikes.  A protocol-36 hub drops the field and fights the plain hit.
-- It also lets a Red or Gold `mmo.battle_party` carry its player's own type
-- axis and a mod's matchups (`typeChart`), so a type only one player's game
-- knows fights with its real matchups for everybody (BattleSim/TypeShare).  A
-- protocol-36 hub would drop it and fight that type as neutral, or as whatever
-- the host's mod keeps at the same index.
-- 38 lets an `item` choice name a co-op teammate: `target` is their field slot
-- and `slot` then counts in the party they uploaded, for a medicine alone.  A
-- protocol-37 hub ignores `target` and would use the item on the chooser's own
-- monster.  HP, status and PP events about a monster that is not standing now
-- say which (`mon`); a protocol-37 client reads them as the one on the field.
M.PROTOCOL = 38

-- The port an in-game host binds, and the one a bare address is completed
-- with.
--
-- Overridable, which is not only a test affordance: 7788 is a guess, and a
-- player whose router or another program already has it needs a way out that
-- is not editing the mod. It is also what lets two end-to-end runs -- two
-- agents, two worktrees -- host at the same time on one machine instead of one
-- silently joining the other's game.
--
-- **The override used to be RBY_MMO_PORT and cannot be any more.** The mod
-- sandbox removes the environment reader, and this file read its value at
-- load -- so the old line was not merely a lost setting: it ran while Config
-- was still being required, and a sandbox that raises rather than returning
-- nil would have taken the whole mod down through main.lua's resolver.
--
-- The replacement is the
-- PORT row in the options schema (src/Client.lua's install), which is the
-- better channel anyway -- an env var is invisible to the player who needs it,
-- and options.lua is where the end-to-end drivers already write this mod's
-- settings per instance.
--
-- 7788 until applyPort is told otherwise, and validated there: a junk value
-- falls back rather than producing an address nothing can dial.
M.DEFAULT_PORT_FALLBACK = 7788
M.DEFAULT_PORT = M.DEFAULT_PORT_FALLBACK
M.DEFAULT_HUB = ("127.0.0.1:%d"):format(M.DEFAULT_PORT)

-- Called once, from install, before the options schema is defined -- because
-- the schema's JOIN row defaults to DEFAULT_HUB and would otherwise offer the
-- player an address on a port this copy is not listening on.
--
-- A mutable constant is the smaller change than a Config.defaultPort() every
-- one of the nine call sites has to learn: this value was already decided at
-- runtime, and all that moves is which channel decides it. Returns the port in
-- force so the caller can log it.
function M.applyPort(value)
  local n = tonumber(value or "")
  if n and n == math.floor(n) and n > 0 and n < 65536 then
    M.DEFAULT_PORT = n
  else
    M.DEFAULT_PORT = M.DEFAULT_PORT_FALLBACK
  end
  M.DEFAULT_HUB = ("127.0.0.1:%d"):format(M.DEFAULT_PORT)
  return M.DEFAULT_PORT
end

-- The player cap the host picks when starting a game.
--
-- 2 is the floor because a one-player multiplayer session is not a thing.
-- 64 is the ceiling, and it is enforced in three places on purpose: the
-- option row clamps what can be typed, Hub clamps what it is constructed
-- with, and hub.js clamps its env var. A limit that only the UI enforced
-- would be no limit at all against a modified client.
--
-- The host occupies a slot, so MAX_PLAYERS = 4 is the host plus three
-- friends.
M.MIN_PLAYERS = 2
M.MAX_PLAYERS = 64
M.DEFAULT_PLAYERS = 4

function M.clampPlayers(value)
  local n = tonumber(value)
  if not n or n ~= n then return M.DEFAULT_PLAYERS end
  n = math.floor(n)
  if n < M.MIN_PLAYERS then return M.MIN_PLAYERS end
  if n > M.MAX_PLAYERS then return M.MAX_PLAYERS end
  return n
end

-- How often presence is pushed while moving.  The overworld steps on a
-- fixed tick, and a tile takes 16 frames, so ~8 updates a second is two per
-- tile at walking pace: enough for remote avatars to look continuous
-- without turning every step into four packets.
M.PRESENCE_INTERVAL = 0.125

-- A remote avatar more than this many tiles from where the network says it
-- should be has lost the thread (packet loss, a warp we never saw, a long
-- stall).  Walking it back one tile at a time would take longer than the
-- drift lasts, so it is despawned and respawned at the true cell instead.
M.RESYNC_DISTANCE = 6

-- How far an avatar is pushed up the draw order so the local player always
-- wins a shared tile.  The overworld sorts entities by their pixel `py`, and
-- that sort is unstable, so on a tie the two characters swap places from
-- frame to frame -- a hundredth of a pixel is the smallest thing that
-- decides it and the largest thing nobody can see.
--
-- It rests on two facts, and stops being safe without either.  Engine `py`
-- values are always whole pixels (a step's progress is floored and a landing
-- snaps to `cell * 16`), so any fraction at all breaks the tie in the
-- player's favour.  And the nudge is only ever applied when `py % 1 == 0`,
-- which is what keeps an avatar standing still from drifting up the screen
-- a hundredth of a pixel per frame.
--
-- "Nobody can see it" is only true because it never leaves the sort.  The
-- renderer floors `py - camY` against a whole camera, so a hundredth of a
-- pixel there is a whole pixel on screen -- so src/Avatars.lua adds this
-- back on the two ways out of the avatar layer, the pose the renderer draws
-- from and the cell cellOf reports.  Subtracting and re-adding it is exact
-- in doubles at overworld magnitudes, so a compensated position is equal to
-- the original, not merely close.
M.AVATAR_DEPTH_NUDGE = 0.01

-- Running: hold B on foot and a tile takes half as long.
--
-- A divisor rather than a frame count, because the walk speed it divides is
-- not ours to know: 16 is vanilla, but a data pack may say otherwise, and
-- hardcoding 8 here would quietly *slow a modded runner down*.  Two is the
-- Gen 3+ figure -- running is bike-fast, which is what makes the bike still
-- worth getting on for its own reasons rather than for its speed.
M.RUN_DIVISOR = 2

-- What a remote avatar moving at the fast pace has its npc.stepFrames set
-- to.  One number for two ways of getting there: a sprinter and a cyclist
-- both cover a tile in 8 frames, so the wire says "fast" rather than "which"
-- and this count serves both.
--
-- NPCs get no movement.speed hook to divide: their pace is a field read
-- fresh each frame, and its unset default is NPC.lua's hardcoded
-- STEP_FRAMES = 16 -- the engine's NPC walk default, *not* the player's walk
-- speed, which the divisor above is deliberately never told.  So the count
-- is derived from that 16 rather than written out beside it: tuning
-- RUN_DIVISOR then moves the local runner and the remote avatar together,
-- and one speed stays one speed.  Two independent numbers would drift apart
-- on the first tune, and avatars pacing faster than the presence stream
-- describes strobe past RESYNC_DISTANCE -- which is exactly what remote
-- cyclists did for as long as the wire had no way to say they were fast.
M.FAST_STEP_FRAMES = math.max(1, math.floor(16 / M.RUN_DIVISOR))

-- Parties: up to three players travelling together.
--
-- Three is the cap, not a first step towards six.  A party here is a standing
-- group -- one marker over each head, one extra chat scope, one members list
-- that fits in a command box -- and the rules that make it feel solid follow
-- from that size: a pair may invite a third when the target is unattached and
-- the asker's party still has room; one of three leaving leaves a remainder
-- party of two; the group dissolves only when fewer than two remain, because
-- a remainder of one is not a party.  Raising this number further would not
-- widen the same feature, it would make the invite-with-room and remainder-
-- leave rules a different design.
M.PARTY_MAX = 3

-- ------- co-op battles
--
-- Players from one party fighting one battle together, and then two parties
-- fighting each other.  Three files: src/Coop.lua is the agreement (who is
-- waiting, who may join, what a no costs), src/CoopSim.lua is the field, and
-- src/CoopBattle.lua is the screen it is drawn on.
--
-- The field is the mod's own, because the engine has none: BattleState carries
-- exactly one active battler per side and TurnOrder compares a pair.  What sits
-- *under* the field is still the engine's -- damage, crits, types, STAB, the
-- badge boosts, the status records -- so a mon hits for the same number here as
-- it does in a wild battle.
--
-- Cap on fighters: two parties of PARTY_MAX (six at the current cap). Written
-- as a product rather than the literal so that the day PARTY_MAX moves, the
-- side that has to move with it is not a number somebody has to remember.
-- NPC and wild fights may use fewer foe seats (human count on one side, or a
-- single wild opposite the party).
M.COOP_SIDE = M.PARTY_MAX
M.COOP_FIGHTERS = M.PARTY_MAX * 2

-- What identifies "the same fight" to two different clients.
--
-- Two partners standing in front of one trainer have to agree they are
-- talking about *that* trainer and not merely about some battle, or a player
-- crossing a route would be asked to join a fight three screens away.  The key
-- is built by Coop.battleKey from the map and the trainer's own identifiers,
-- so it is derived on both sides from the world rather than passed around and
-- trusted.
-- How many badge ids a client may claim. Gen 1 has eight and only four of
-- them boost a stat, so this is a bound on a payload rather than a rule about
-- the game -- generous enough that a mod adding badges is not cut off.
-- The most POKeMON a slot may bring, which is Gen 1's party size.
--
-- A bound on a *relayed* list rather than a rule about the game: the field
-- description crosses the wire from another player's client, and a party
-- length nobody checked is a battle that never ends -- every faint answered by
-- another monster, for as many as the sender felt like sending.
M.COOP_TEAM_MAX = 6

M.COOP_BADGES_MAX = 32

M.COOP_KEY_MAX = 64

-- What a fight is *called*, as opposed to what identifies it.
--
-- Its own limit rather than NAME_MAX, and the difference is not cosmetic: a
-- trainer class is not a trainer name, and at ten characters "BUG CATCHER"
-- arrives as "BUG CATCHE" -- a box asking whether to join a friend against a
-- misspelt opponent. Sixteen is what the sentence has room for, since the
-- label shares a line with nothing (the box reads "Join ANN against" and then
-- the label on its own row, and a text box is eighteen columns).
M.COOP_LABEL_MAX = 16

-- How long an unanswered co-op offer stands before it is dropped.
--
-- Long, and deliberately so: the whole point of WAIT FOR <friend> is that a
-- player is prepared to stand still until their partner walks over, and a
-- partner crossing two maps is an ordinary three minutes.  It exists at all so
-- that an offer whose owner wandered off and forgot it cannot sit on the
-- partner's client forever -- not to hurry anybody.
M.COOP_OFFER_TIMEOUT = 300

-- How long a PARTY BATTLE ask waits for everyone except the asker.  Shorter
-- than an offer because every one of them is looking at a box right now, and
-- an ask that outlives the moment it was made is an ask somebody answers yes
-- to long after they stopped meaning it.
M.COOP_ASK_TIMEOUT = 60

-- How much longer a *client* waits before giving up on an ask than the hub
-- does.
--
-- The two clocks used to be the same number, and the asker's starts when it
-- sends while the hub's starts a round trip later -- so the client reliably
-- expired first, cleared its own `ask`, and said "nobody answered". The hub
-- still held one. The player could then pick PARTY BATTLE again, the hub would
-- drop it as a duplicate, and they were left pressing a button that did
-- nothing until the hub's own clock caught up.
--
-- A margin rather than a smaller number, because the hub is the one that has
-- to speak: it tells all four. The client giving up first is the case worth
-- ruling out.
M.COOP_ASK_GRACE = 10

-- How long a co-op battle's relay group may live before the hub reclaims it.
--
-- The belt to mmo.coop_leave's braces. A client that crashes mid-battle never
-- sends the goodbye and never disconnects cleanly enough to be dropped, and
-- without this its group would sit in the table for the life of the process.
-- An hour is far longer than any battle and far shorter than an uptime.
M.COOP_BATTLE_MAX = 3600

-- How long the host waits on a player who is connected but silent.
--
-- Generous, because it is a human choosing a move and the whole battle stops
-- until they do -- but finite, because a connected client that has stopped
-- answering (a wedged game, a laptop lid) is indistinguishable from one
-- thinking, and the other three cannot be made to wait on it forever. A slot
-- that misses this forfeits, which is the same thing that happens when its
-- player disconnects outright.
-- How long the field waits for a player to send out their next POKeMON.
--
-- Half the turn clock, and deliberately not the same number. A player still
-- picking a *move* blocks one turn; a player who has not answered a faint
-- blocks **everything** -- the field refuses to resolve while any slot is
-- awaiting, so the other three are sitting in front of a battle that cannot
-- move at all. It is also the easier decision of the two: a short list, and
-- one button. So the pause that costs the most is given the least rope.
M.COOP_CHOICE_TIMEOUT = 30

-- How long a wait may look like nothing before it starts explaining itself.
--
-- Under this, nothing is drawn: an ordinary turn has all four players deciding
-- at once and a clock that flashed up every turn would be noise. Past it, the
-- box says who is being waited for and counts down, because the difference
-- between "somebody is thinking" and "this has hung" is the whole of what a
-- player cannot tell from an empty screen.
M.COOP_WAIT_HINT = 5
-- Seconds between rotating which name the mediated/host-sim wait line shows
-- while several players are still choosing.
M.COOP_WAIT_ROTATE = 3

-- How long an agreed co-op battle may take to assemble (every party in, the
-- field built) before it is called off, and how long its screen may then wait
-- for the hub to open it. Both are a second on a working connection.
M.COOP_ASSEMBLE_TIMEOUT = 15
M.COOP_READY_TIMEOUT = 20

M.COOP_TURN_TIMEOUT = 60

-- How long a replayer waits on a silent host.
--
-- **Longer than the turn deadline, and that is the whole rule.** This clock
-- asks "has the client that decides everything said anything at all", and the
-- answer only means something once a healthy host would have had to speak. The
-- turn deadline is that guarantee: a turn opens, and within COOP_TURN_TIMEOUT
-- the host either resolves it or auto-picks for whoever is late and resolves it
-- anyway -- so a `res` lands inside 60 seconds of every turn opening. Silence
-- past that really is silence.
--
-- It used to be 30, which is *under* the turn budget, so a legitimately quiet
-- turn -- four players thinking, nobody late enough to be picked for -- tripped
-- every replayer into a warning and a resync as an **expected** state: a log
-- full of "the co-op battle has gone quiet" about a battle that was fine, and
-- three snapshot requests the host had to answer every slow turn.
--
-- The cost is honest and it is paid on the one path that matters: a host that
-- really has died is now declared after two expiries rather than one plus a
-- resync, so up to 150 seconds worst case (75 to ask, 75 to give up) instead of
-- 60. That is the right trade -- a dead host is rare and ends the battle either
-- way, while a quiet turn is ordinary and used to cost a false alarm every time.
M.COOP_STALL_TIMEOUT = 75

-- ------- mediated battles
--
-- The fight an *intermediator* runs: the dedicated hub, or a LAN host, owning
-- hit, crit, damage, status and the outcome, with both clients reduced to
-- sending choices and drawing what they are told.  The vocabulary is the seven
-- mmo.battle_* types in src/Wire.lua and the shapes beside them; these are the
-- numbers that vocabulary is bounded by.
--
-- Every one of them is mirrored in the JS twin under server/lib/, for the same
-- reason the rank dials are: two intermediators that time out differently are
-- two different games, and a client that accepts a party the hub refused would
-- upload a team into a battle that never opens.  They move together or not at
-- all.

-- Which co-op battle modes go through the intermediator rather than being
-- simulated by the host client.
--
-- **A co-op fight becomes mediated the moment its ruleset and every party have
-- arrived**, and nothing else engages the cut: both hubs keep forwarding
-- mmo.coop_relay until `record.sim` exists and refuse it from then on (see
-- src/Hub.lua's COOP_RELAY handler).  So the decision about whether a mode is
-- refereed is the decision about whether its clients upload, and this is where
-- that is written down rather than a branch inside the battle screen.
--
-- `coop_pvp` is on.  Four players, four seats, four connections that submit
-- choices -- and it is the mode where the host-authoritative arithmetic was the
-- real trust problem, because a modified host was deciding a ranked match
-- against players it was fighting.
--
-- `coop_npc` is on too, and it took the two things the intermediator was missing
-- rather than anything in this client:
--
--   1. *Two npc seats, not one.*  `openMediatedBattle` seats side b of a
--      coop_npc as two synthetic ids (`n<battle>a`, `n<battle>b`), and the
--      trainer's party -- uploaded by the host as one list, in send-out order --
--      is dealt back across them alternately, which is the inverse of the deal
--      src/Coop.lua made when it built the field.  One seat was a 2-on-1 where
--      the screen draws a 2-on-2, with the fourth box mapping to nothing.
--   2. *Something chooses for the npc.*  Both intermediators call the turn
--      machine's own auto-pick for every npc seat the moment a turn opens, so
--      the trainer answers in the same breath the field does.  It used to wait
--      out BATTLE_CHOICE_TIMEOUT and then auto-pick anyway -- a minute a turn,
--      which is not a battle.
--
-- Both are in src/Hub.lua and its twin in server/lib/relay.js, and they moved
-- together: a client on this line talking to a hub without them is the 2-on-1
-- that never resolves, which is what PROTOCOL is for.
--
-- **Not a host toggle.** coop_pvp / coop_npc / coop_wild are always hub-refereed.
-- The host-sim CoopSim path for those modes was removed so BattleSim and engine
-- ItemEffects cannot diverge mid-match. `CoopBattle.mediates` hard-codes the
-- mediated modes; this table stays as the documented surface for e2e / docs.
M.MEDIATED_COOP = { coop_pvp = true, coop_npc = true, coop_wild = true }

-- How long a battle waits for a player who has dropped mid-fight.
--
-- The window in which a crash, a dropped wifi or a closed lid is still
-- recoverable: the side is marked absent, the turn clock stops, and a
-- mmo.battle_reconnect inside this many seconds resumes the fight where it
-- stood.  Past it the side forfeits, which is the whole reason the window is
-- finite -- the other player cannot be made to sit in front of a frozen field
-- forever on the chance somebody is rebooting.
--
-- Sixty, which is RANK_REPORT_GRACE's number and chosen the same way: long
-- enough to cover the reconnect a player can actually achieve (the client
-- redials the hub it already knows and replays one message), short enough that
-- the opponent reads it as an interruption rather than an abandonment.
M.BATTLE_RECONNECT_GRACE = 60

-- How long the intermediator waits on a connected player's choice before it
-- picks for them.
--
-- Its own constant rather than COOP_TURN_TIMEOUT, and the two happening to be
-- 60 is not the reason to merge them.  COOP_TURN_TIMEOUT is a *client* clock:
-- the host client running CoopSim used it to decide when to auto-pick, and the
-- replayers used COOP_STALL_TIMEOUT to decide when that host had died.  This
-- one is the intermediator's, on the far side of the wire, and it is the only
-- clock in a mediated fight that decides anything -- nothing is waiting on a
-- player's client to be alive, so there is no stall clock above it and no
-- grace margin below it.  Keeping them separate is what lets the co-op numbers
-- be retuned for the screen while this one is retuned for the hub.
M.BATTLE_CHOICE_TIMEOUT = 60

-- How long a turn may sit in `resolving` before the intermediator aborts.
--
-- Resolution is normally a single call with no player wait, so this is a wedge
-- detector rather than a clock anybody watches: half of BATTLE_CHOICE_TIMEOUT,
-- long enough that a slow host is not punished, short enough that a throw left
-- mid-resolve (Hub `receive` is pcall'd) cannot freeze the field forever. The
-- abort reason is the existing `timeout` token -- Wire already has a sentence
-- for it, and inventing `stuck` would be a phrasebook change for a case the
-- player cannot tell apart from "nobody answered".
M.BATTLE_RESOLVE_TIMEOUT = 30

-- The most POKeMON one combatant may bring, which is Gen 1's party size.
--
-- COOP_TEAM_MAX's number and COOP_TEAM_MAX's argument -- a bound on a list
-- that crossed the wire from a stranger's process, because a party length
-- nobody checked is a battle that never ends.  Its own name because the thing
-- it bounds is a different message (mmo.battle_party, not a relayed co-op
-- field) and the two are read by different code on both ends.
M.BATTLE_MON_MAX = 6

-- The most distinct item stacks a combatant may claim on `mmo.battle_party`.
-- Cap is about payload size, not Gen 1 bag length: the sheet is ephemeral and
-- thrown away with the fight. Count per stack is bounded separately.
M.BATTLE_BAG_MAX = 40

-- Cap on one stack's count in an uploaded battle bag. Gen 1 bags stop at 99;
-- the hub refuses anything past this rather than truncating (truncation would
-- let a client claim 200 and keep 99 silently).
M.BATTLE_BAG_COUNT_MAX = 99

-- The most moves one of those POKeMON may carry.  Gen 1's four, and a hard
-- bound rather than a convention: the choice message names a move by index
-- into this list, so a party that carried more would be a party with slots no
-- mmo.battle_choice can reach and no screen has a button for.
M.BATTLE_MOVE_MAX = 4

-- The display name of one of those moves, as the referee narrates it.
--
-- Its own limit for the same reason COOP_LABEL_MAX is: a move name is not a
-- trainer name, and at ten characters NAME_MAX cuts "THUNDERSHOCK" to
-- "THUNDERSHO" -- a fight narrated under a move nobody owns. Sixteen clears
-- the longest name either generation ships (twelve) with room for a data
-- pack's own, and still bounds a field a stranger sends.
M.MOVE_NAME_MAX = 16

-- The widest type chart an ephemeral ruleset may upload.
--
-- How many *types* a chart may describe, which is not the same number as the
-- largest value one of its cells may hold (Wire.CHART_MAX) nor the widest type a
-- *move* may name (bounded separately, and deliberately wider: a party naming a
-- type the uploaded chart has no row for is still a well-formed party, and the
-- sim reads that gap as neutral rather than refusing somebody's whole team over
-- one index).
--
-- This caps both axes, so 20 is 400 cells -- comfortably inside
-- PAYLOAD_MAX_NODES while still being a real
-- ceiling on a nested table a stranger sends.  Gen 1 has fifteen types, and
-- the five spare rows are the point: the chart arrives from the *player's own*
-- decoded ROM rather than shipping here (see the legal posture in CLAUDE.md),
-- so a data pack that adds a type has to fit, and a cap of exactly fifteen
-- would refuse the modded ruleset instead of the malformed one.
M.BATTLE_TYPE_MAX = 20
-- How many matchups of mod-added types a Gen 1 / Gen 2 party may state
-- (PROTOCOL 37, BattleSim/TypeShare): every cell of the widest chart, each
-- stated once.  Mirrored in server/lib/sanitize.js.
M.BATTLE_TYPE_SHARE_MAX = 400

-- Cap on the ephemeral Metronome pick list uploaded with a ruleset.  Gen 1 has
-- 165 moves and Gold 251; the spare is for data packs.  The pool is
-- ROM-derived at runtime from the host's own decode and is thrown away with
-- the battle -- it does not ship in this repo.
--
-- 256 rather than 200 (contract K13 of docs/plans/gen12-referee-gaps-fix.md):
-- at 200 the client's sorted walk stopped before Gold's last ~50 ids, so
-- METRONOME could never call them.  Not more, because the pool is the bulk of
-- one newline-JSON line and both hubs close a connection that sends a line
-- past 64 KiB ("Message too long."; MAX_LINE in server/lib/server.js,
-- HostServer.MAX_LINE).  Measured with src/link/Json.lua
-- on a 20-type chart: Gold's own 249-row pool with every K8 field is ~36 KB
-- (55%); 256 rows of 12-character ids ~39 KB (60%); 256 rows with every id at
-- its 40-character cap, every name at MOVE_NAME_MAX and every number at its
-- widest ~54 KB (82%) -- where 300 such rows would be ~62 KB (95%), too close
-- to a limit whose failure is a dropped connection.  Twin of
-- server/lib/sanitize.js METRONOME_POOL_MAX (server/twin_parity.test.js).
M.BATTLE_METRONOME_POOL_MAX = 256
-- ...and how many bytes of that line the pool may fill once a move mod's own
-- effects (`extra`, PROTOCOL 37) ride on its rows: past it the last rows go
-- without theirs (MediatedBattle fitPool).  The rest of the 64 KiB is the chart
-- and its names, under 6 KB at their widest.
M.BATTLE_METRONOME_POOL_BYTES = 56 * 1024

-- The Gen 3 ruleset's two lists (docs/plans/gen3-battle-sheet.md §3).
--
-- Gen 3's chart is not a rectangle but the cart's ORDERED list of
-- `atk, def, mult` triples (the order is where the floors fall), so it has its
-- own cap in triples rather than a width: the cart has 112.  150 left the
-- same data-pack slack BATTLE_TYPE_MAX leaves; PROTOCOL 35 widens it to 200
-- (600 integers) because a type mod adds rows (WoobleDex's Fairy is ~14) and a
-- chart cut short loses its Foresight tail.
--
-- The move pool is Metronome's / Nature Power's / Sketch's source, one packed
-- string per move ("num:effect:power:type:accuracy:pp:chance:target:priority:
-- flags:id") rather than a row table -- ~340 rows as tables would be ~4000
-- nodes, over PAYLOAD_MAX_NODES with the rest of a battle start; as strings it
-- is one node each and ~13 KB, well inside the 64 KiB line.  Both are thrown
-- away with the battle, like every ruleset list.  Gen 1 / Gen 2 keep
-- BATTLE_TYPE_MAX and BATTLE_METRONOME_POOL_MAX untouched.
M.BATTLE_TYPE_TABLE3_MAX = 200
M.BATTLE_MOVE_POOL3_MAX = 360

-- ------- solo battles
--
-- The same referee with nobody on the other end of a socket: one player's
-- ordinary wild encounters and every trainer they walk into, run by
-- src/BattleSim in this process instead of by a hub.  src/SoloBattle.lua owns
-- the fight; the opponent is answered by the referee's own computer (`autoPick`:
-- the carts' trainer AI on Red / Gold) or, on Gen 3 and for a Red trainer with a
-- mod-registered `brain`, by src/SoloBrain.lua; the screen is the mediated one,
-- because from a client's side a battle it does not referee looks the same
-- whether the referee is across a wire or a table away.
--
-- Nothing here is on the wire.  No message type, no PROTOCOL, no server/ twin,
-- no new BattleSim mode -- the turn machine has never needed a socket to run
-- (src/BattleSim/Turn.lua requires nothing at all), so a solo fight is a Turn
-- built locally and pumped locally, and the numbers below are the only new
-- vocabulary the feature has.

-- Whether the mod takes a lone player's battles at all.
--
-- Off, and a mod-manager row rather than a decision made here, because this is
-- the one thing this mod does that changes a fight the player was going to
-- have anyway.  Everything else is an addition -- a nameplate over a stranger,
-- a bubble, a partner in a battle that could not otherwise exist -- and a copy
-- with nobody to talk to is meant to be as close to absent as it can be.  With
-- this on, the screen a single-player game shows for every wild and every
-- trainer is this mod's, which is a different game than the one that was
-- installed: worth offering, not worth assuming.
--
-- Read at the encounter rather than at install, like every row but `port`, so
-- a player who flips it mid-session gets it on the next battle and not on the
-- next launch.
M.SOLO_BATTLES_DEFAULT = false

-- Classic 160×144 battle chrome (engine Font / HudTiles from the player's
-- ROM) instead of the 640×360 Battlefield theatre.
--
-- Off, and a mod-manager row rather than a decision made here, because the
-- theatre is what every current fight draws. A player who installed this for
-- the arena should never meet the GB skin without asking. Read at battle
-- construct (latched for that fight) so a flip mid-session lands on the next
-- battle and a flip mid-fight cannot swap chrome under a live turn.
M.CLASSIC_BATTLE_UI_DEFAULT = false

-- Party-menu toggles for co-op divert: whether a partied player pulls (and
-- is pulled into) wild encounters and NPC trainers.
--
-- On by default, because forming the party is still the consent -- these
-- rows are the out for a player who wants to walk together and fight grass
-- or gyms alone, without dissolving the party. Read at the encounter (and
-- at auto-join), so a flip on PARTY takes effect on the next fight rather
-- than on the next launch. Independent of each other, and of SOLO BATTLES:
-- a partnered player with WILD: OFF still fights the engine's own grass,
-- whatever that row says.
M.COOP_WILD_DEFAULT = true
M.COOP_NPC_DEFAULT = true

-- Which BattleSim mode each solo fight is seated as.
--
-- Two modes rather than one, and the difference is mechanical rather than
-- descriptive: BattleSim reads the mode's *name*.  Effects.isWildMode and
-- Effects.teleportRunAllowed both gate catching and fleeing on
-- mode:find("wild"), so a trainer fight seated as `wild` is a fight where a
-- Poke Ball lands on Brock's ONIX and keeps it.  Under `coop_npc` the same
-- throw hits Turn.lua's refusal instead -- and the *mechanics* of that refusal
-- are vanilla's, obtained without a line of the referee or its JS twin moving:
-- the ball is debited (src/ui/BagMenu.lua:167-169 on the engine side,
-- MediatedBattle:confirmPendingItem here), the throw does not catch, and the
-- turn is spent -- which is exactly what BattleState:throwBall's non-wild arm
-- does (src/battle/BattleState.lua:4886-4922: animate the block, then
-- executeAction / queueResidual / endOfTurn).
--
-- **The wording is not vanilla's, and this is the one place that is written
-- down.**  The cart prints "The trainer blocked the BALL!" and then "Don't be
-- a thief!"; the referee narrates its own generic refusal -- "used an item",
-- "But it failed".  A player loses the same ball and the same turn either way
-- and reads a different sentence about it, so nobody should take the line
-- above for a fidelity test that was passed.
--
-- `coop_npc` rather than `1v1` for the trainer, which is the shape it looks
-- like, for the other half of the same argument: Turn's EXP_MODES pays the
-- winning side in wild, coop_wild and coop_npc and deliberately not in 1v1 or
-- coop_pvp, because paying a player for beating another player is a farming
-- loop.  A solo trainer fight is not that -- it is the game's own trainer, and
-- it owes exp.  coop_npc is also already the mode meaning "humans on a,
-- something synthetic on b", which is the seating either way.
M.SOLO_WILD_MODE = "wild"
M.SOLO_TRAINER_MODE = "coop_npc"

-- How long the local referee waits on the player's choice.  Zero, which Turn
-- reads as "no deadline at all" rather than as "immediately".
--
-- BATTLE_CHOICE_TIMEOUT exists so that one player thinking cannot freeze
-- another player's screen; in a solo fight there is no other player, and the
-- opponent answers in the same breath the turn opens.  Every second of that
-- clock would therefore be spent doing the one thing single-player games have
-- never done -- picking a move for someone who paused to read their party, or
-- put the game down mid-route.  The vanilla battle menu waits forever, so this
-- one does too.
M.SOLO_CHOICE_TIMEOUT = 0

-- The battles this mod hands straight back to the engine.
--
-- Which kinds it *takes* is a whitelist read off the pushed state (`wild` and
-- `trainer`, and nothing else -- a link battle is excluded by not being
-- either).  These are the exceptions inside that whitelist: fights the engine
-- spells as an ordinary wild encounter and then mutates into something
-- BattleSim has no model for.  Safari swaps the whole menu for BALL / BAIT /
-- ROCK / RUN over a step and ball budget; the Marowak ghost is uncatchable and
-- unhittable until the Silph Scope; the Viridian old man is a scripted
-- demonstration whose throw is meant to succeed (or, once, to fail) on cue.
-- Running any of them through a referee that models none of it would not be a
-- worse battle, it would be a wrong one.
--
-- Refusal is silent and the vanilla battle simply proceeds -- the player is
-- told nothing, because from where they are standing nothing happened.
--
-- ------- the same list is not the same list on Gold
--
-- The first four names are Gen 1's, and for a while this list stopped there on
-- the theory that a Gen 2 battle "carries none of these fields, which is the
-- right answer there too".  That was simply false.  Gold has every one of
-- these fights; it spells them differently:
--
--   * `contest` -- the Bug-Catching Contest (src/ui/gen2/BattleState.lua:225).
--     PARK BALLs only, a ball budget, the caught mon HELD rather than added,
--     and a draw on the last ball.  Gold's Safari Zone in all but name, and
--     BattleSim models not one part of it.
--   * `tutorial` -- BATTLETYPE_TUTORIAL, the DUDE's catching demonstration
--     (src/core/gen2/CatchTutorial.lua).  An empty player party, his pack, and
--     a throw that cannot fail.  The exact twin of Gen 1's `demo`.
--   * `roaming` -- Raikou, Entei and Suicune.  Two things ride on it that the
--     referee has no idea about: the beast flees on its own first turn
--     (TryEnemyFlee's AlwaysFleeMons), and the end of the battle banks its
--     remaining HP back into the save's roam slot.  Refereed here it would
--     stand and fight, and its wounds would not follow it.
--
-- ------- and one of them is a number, not a field
--
-- wBattleType is a byte.  BATTLETYPE_FORCESHINY (7, the Lake of Rage Gyarados)
-- and BATTLETYPE_TRAP (9, the Rocket base) are battles vanilla refuses to let
-- you run from at all (src/battle/gen2/Battle.lua:3787-3792 -- running from the
-- Gyarados used to forfeit the one-shot shiny), and a referee that ends a fight
-- on any `run` cannot honour that.  A numeric value is truthy for every number
-- including zero, so the field loop above cannot be asked the question: it
-- needs its own set, keyed by value.
--
-- The two spellings overlap on purpose.  `contest` / `tutorial` / `roaming` are
-- how *this engine* marks those fights, and 6 / 3 / 5 are the cart's byte for
-- the same three -- so a script (or a later engine version) that arms the byte
-- instead of the field is refused by the other half of the pair.
--
-- Audited and deliberately **not** listed: CANLOSE (1, the Cherrygrove rival),
-- because the "do not white out" exception lives inside the engine's own
-- post-battle closure and this mod hands the result to exactly that closure;
-- FORCEITEM (10) and FISH ("fish"), because the held item and the fishing flag
-- are both stamped on the wild monster before the battle exists, so what the
-- referee is handed is already correct (the one loss is the LURE BALL's
-- fishing multiplier, which the referee's catch maths does not read); TREE (8)
-- and DEBUG (2), which this engine never arms.
M.SOLO_REFUSED = {
  "safari", "ghost", "noCatch", "demo",      -- Gen 1
  "contest", "tutorial", "roaming",          -- Gen 2
}
M.SOLO_REFUSED_BATTLE_TYPES = {
  [3] = true,   -- BATTLETYPE_TUTORIAL   (the DUDE's demonstration)
  [5] = true,   -- BATTLETYPE_ROAMING    (the three beasts)
  [6] = true,   -- BATTLETYPE_CONTEST    (the Bug-Catching Contest)
  [7] = true,   -- BATTLETYPE_FORCESHINY (the Red Gyarados)
  [9] = true,   -- BATTLETYPE_TRAP       (no escape, Rocket base)
}

-- ------- and Gen 3's, which are two lists of their own
--
-- Two lists rather than more names on the first, because the first two are
-- pinned (tests/solo_battle.lua counts seven names and five bytes) and because
-- none of these names means anything on a Gen 1 or Gen 2 battle: they are the
-- fields the game3 engine spells its fights with.  Every one is a key of the
-- battle start opts, the wild `foe`, the battle state (st), or st.kinds --
-- src/core/game3/battle_bridge.lua BattleBridge.EXTRA_KINDS and its
-- `standardWild` test, src/core/game3/battle/init.lua (st.safari, st.roamer,
-- st.firstBattle, st.oldManTutorial, st.pokedude, st.ghostBattle, ...),
-- battle/kinds.lua (BOOLEAN_KINDS / EXTRA_KINDS).  A divert asks all four
-- places, the way SoloBattle.refused asks two.
--
-- There is no byte-keyed half: the cart's gBattleTypeFlags is a bitfield, but
-- this engine never exposes it -- it splits every bit into its own boolean --
-- so a value set would be refusing numbers no Gen 3 fight carries.
--
-- Two lists because two takers ask (docs/plans/gen3-solo-remaining-fights.md
-- C1).  CoopField builds one stand-in per fight and stamps it with the kind
-- the engine spelled (`stand.kind3`, CoopField.classify3); co-op is offered
-- only what COOP_REFUSED_GEN3 does not name *and* a plain "wild" / "trainer"
-- kind, solo everything SOLO_REFUSED_GEN3 does not name.  A name on the solo
-- list is the cart's for everybody; a name only on the co-op list is solo's.

-- What co-op will not fight: everything it refused before solo took the rest
-- over, unchanged.  Each of these is a fight the cart has no two-player shape
-- for, so a co-op version would invent its rules -- and need the hub to
-- referee them and a PROTOCOL bump to say so -- and co-op's own finish
-- (CoopField Stand:finish) speaks only the standard wild/trainer endings
-- (win / lose / draw and the plain escape words), not the caught / forfeited
-- / out-of-balls / scripted words these fights end in:
--
--   * Not a standard wild: `safari` (BALL / BAIT / ROCK, a step budget),
--     `roamer` (Raikou / Entei / Suicune, Latios / Latias -- flees on its own
--     and banks its HP back into the save), `wildScripted` / `legendary` and
--     the Emerald legend kinds (`kyogreGroudon`, `regi`, `groudon`, `kyogre`,
--     `rayquaza`) -- a map script is waiting on the cart's B_OUTCOME and the
--     presentation (weather, music) is the event -- and `ghost` /
--     `ghostBattle`, the Silph Scope Marowak.  battle_bridge's own
--     `standardWild` excludes exactly these.  The Safari Zone and the
--     POKeMON TOWER ghosts are also spelled by no key at all on a step
--     encounter (a session flag, a map without the SILPH SCOPE): those are
--     stand kinds, refused by co-op as kinds (CoopField.coopRefusal3).
--   * Scripted lessons: `firstBattle` / `firstBattleKind` (FireRed's rival
--     in Oak's lab, Emerald's Birch rescue -- the profiles' "oak" / "birch"
--     kinds, fights the cart lets you lose and carry on), `oldManTutorial`
--     (Viridian), `tutorialKind` / `tutorial` (the "oldman" / "wally" catch
--     lessons), `pokedude` (the TEACHY TV demonstrations).  All of them are
--     meant to go one way, on cue, for one player.
--   * Facilities, whose rules are their own and whose results feed one save's
--     streak: `frontier` and its halls (`dome`, `palace`, `arena`, `factory`,
--     `pike`, `pyramid`), `battleTower`, `trainerTower`, `trainerHill`,
--     `secretBase`, `eReader`.  Both carts would have to fight the same two
--     trainers their own RNG rolls apart.
--   * Link and recorded fights, which are another player's or a replay:
--     `link`, `multi`, `unionRoom`, `spectate`, `recordedLink`,
--     `towerLinkMulti` (the solo list's, below).
--   * Sides co-op does not seat: `partner` (Steven fights beside you under
--     the cart's AI) and `twoOpponents` (two trainers, two parties and two
--     AIs on one side, each with its own defeat flag).
--
-- Audited and deliberately **not** listed: `double` (a trainer's own
-- double-battle flag: a *lone* double -- one trainer, one party, one AI --
-- is fought, two seats a side over one shared team each; co-op seats it as
-- its 2v2, solo when the player has two usable monsters --
-- SoloBattle.gen3TakesDouble decides), `trainer` and `wild` themselves, and
-- `autoFight` / `headless` (the engine's own test-driver switches, never
-- armed by a fight a player walks into).
M.COOP_REFUSED_GEN3 = {
  "safari", "roamer", "wildScripted", "legendary", "ghost", "ghostBattle",
  "kyogreGroudon", "regi", "groudon", "kyogre", "rayquaza",
  "firstBattle", "firstBattleKind", "oldManTutorial", "tutorialKind",
  "tutorial", "pokedude",
  "frontier", "dome", "palace", "arena", "factory", "pike", "pyramid",
  "battleTower", "trainerTower", "trainerHill", "secretBase", "eReader",
  "link", "multi", "unionRoom", "spectate", "recordedLink", "towerLinkMulti",
  "partner", "twoOpponents",
}

-- What stays on the cart even with SOLO BATTLES on: only the fights there is
-- nothing of this cart's to referee in.  Every other kind above is solo's,
-- each with its own module behind SoloBattle.registerKind3.
--
--   * `link`, `unionRoom`, `spectate`: another cart fighting this one in
--     lockstep over the engine's relay.  Taking them would make this mod a
--     party to the link -- the one thing `affects_link: false` promises it
--     never is.
--   * `multi`: the link multi.  battle_bridge passes it only beside `link`
--     (`startOpts.multi = opts.link and opts.multi`); Steven's multi is
--     spelled `partner` + `twoOpponents`, never `multi`.
--   * `towerLinkMulti`: two humans over link against two frontier trainers
--     -- link and facility at once (pret BATTLE_TYPE_TOWER_LINK_MULTI).
--   * `recordedLink`: a replay of the cart's own recorded inputs against its
--     own RNG.  There is nothing to decide, and the engine records none
--     (scripting/natives_frontier.lua: recorded battles are missing).
--   * `eReader`: Emerald's e-Reader trainer is not implemented by the engine
--     (natives_frontier.lua logs it as missing), and FireRed / LeafGreen's
--     needs a scanned e-Card (session.ereaderTrainer) that no player or
--     driver can reach.  CoopField still classifies it (a "facility" stand,
--     `facility3 = "eReader"`), so taking it is dropping this one name once a
--     driver can stage it.
M.SOLO_REFUSED_GEN3 = {
  "link", "multi", "unionRoom", "spectate", "recordedLink", "towerLinkMulti",
  "eReader",
}

-- How many frames in a row the local referee may fail before the fight is
-- handed back.
--
-- `SoloBattle:_pump` contains a throw out of `tick` or `drainEvents` rather
-- than letting it reach the mod's own pcall in src/Client.lua, because one bad
-- event should not take a whole battle down.  The failure that is *not*
-- survivable is the deterministic one: the same throw, every frame, forever.
-- The turn never resolves, no outcome is ever produced, SOLO_CHOICE_TIMEOUT is
-- zero so no deadline saves it -- and in a trainer fight RUN is refused, so the
-- player is standing in front of a battle screen with no way out of it at all.
--
-- Small on purpose.  A referee that has thrown three times running is not
-- having a bad frame, and the honest answer at that point is to put the
-- engine's own battle back on screen (SoloBattle:reset does exactly that) and
-- let the player fight it the ordinary way.  A count of one would give up on a
-- single unlucky frame that the next tick would have walked straight past.
M.SOLO_FAULT_LIMIT = 3

-- Chat.  "party" is delivered to the other member wherever they are, so it
-- is the one scope with neither a radius nor a name to type.
M.CHAT_SCOPES = { "global", "local", "private", "party" }
M.LOCAL_RADIUS = 12          -- tiles, and same map
M.CHAT_HISTORY = 64          -- lines kept for the chat screen
M.MESSAGE_MAX = 60           -- longest message accepted off the wire
-- A Red / Gold referee's battle line (contract K18 of
-- docs/plans/gen12-referee-remaining-gaps.md), counted in glyphs with its
-- name marks (`^a` / `^b`, K17) and its `\n` breaks included -- Wire.battleLine,
-- lib/sanitize.js's BATTLE_LINE_MAX.  Wider than MESSAGE_MAX because the line
-- is one paragraph of the cart's own box text, not something a player typed:
-- `line` and `cont` run it over several rows of the 18-glyph text box
-- (pokered / pokecrystal TEXTBOX_INNERW), every row break and every mark is
-- a glyph of its own here, and MESSAGE_MAX cut lines the cart prints whole.
-- Chat keeps MESSAGE_MAX.
M.BATTLE_LINE_MAX = 80
-- What the naming grid will let you type.  Shorter than MESSAGE_MAX on
-- purpose: the grid shows the line being typed on one 20-tile row, and a
-- line that has to be truncated to be shown is worse than one the player was
-- asked to split themselves.
M.COMPOSE_MAX = 16
-- A hub's message of the day: one line an operator writes once and every
-- arrival reads, delivered on the welcome and shown in the scrollback as a
-- HUB line.  Double a chat line's room because it is doing a different job
-- -- the house rules, where the Discord is, what time the hub goes down
-- tonight -- and none of those is a sentence that fits in sixty characters.
-- The hub cleans it to the same single-line charset chat uses
-- (server/lib/sanitize.js), so nothing can arrive here that a chat line
-- could not also carry; this number is the only thing that differs.
--
-- PROTOCOL did not move for it, and the rule at the top of this file is why:
-- a bump is for a *client* saying something an older hub answers with
-- silence.  This field only ever travels hub -> client, an older hub simply
-- never sends it, and an older client drops a key it has never heard of and
-- is exactly as connected as before.  Nothing goes unexplained on any
-- screen, so nothing is owed a refusal.
M.MOTD_MAX = 120

-- ------- friends
--
-- The standing list of people you have agreed to keep, per hub.  src/Friends.lua
-- is the store and the handshake; the argument for what a friendship *is* here
-- -- a pair of trainer names on one hub, agreed by both -- lives in that file's
-- header rather than being restated.

-- How many friends one list may hold.
--
-- A bound on a file this copy writes and a menu it scrolls, not a rule about
-- how many people anyone may like.  Sixty-four is the biggest hub this mod
-- will open (MAX_PLAYERS), so a player who befriended a full server twice over
-- still fits, and the list stays something a d-pad can reach the end of.
M.FRIENDS_MAX = 64

-- How long a hub holds a friend ask (or an answer to one) for a player who is
-- not connected, in seconds.
--
-- The whole point of the ask surviving a disconnect is that it is answered
-- when they next log in, which may be tomorrow -- so this is long.  It exists
-- at all because a hub that ran for a month would otherwise accumulate one
-- unanswerable ask per player who was asked once and never came back.  A week
-- is longer than any "they'll be on later" and shorter than a season.
M.FRIEND_HOLD = 7 * 24 * 3600
-- How many held notifications one name may accumulate before the oldest is
-- dropped, and how many the hub keeps across every name.  Both are ceilings on
-- what a stranger can make a hub remember, not on play: a player with eight
-- unanswered asks waiting has not been ignoring one friend, they have been
-- ignoring eight.
M.FRIEND_HOLD_PER_NAME = 8
M.FRIEND_HOLD_MAX = 1024

-- Where the list is kept: a mod.storage key of its own, beside the server list
-- and the rank tickets, rather than a corner of mod.save -- for the reason
-- SERVERS_KEY is, that friendship has to survive a CONTINUE and mod.save is
-- the half a CONTINUE rewinds.
--
-- This was rby_mmo_friends.json until the mod sandbox took love's filesystem
-- module away, and one thing changed with it that the sentence above used to
-- also claim: a file belonged to every save slot on this copy at once, and a
-- storage key belongs to one playthrough.  See src/Store.lua.
M.FRIENDS_KEY = "friends"

-- What a friend is drawn in: the nameplate over their head and the line in the
-- corner when they arrive.
--
-- Here rather than in either of the two files that draw it, which is this
-- file's whole rule -- src/Overlay.lua paints the plate and src/Toast.lua
-- paints the notification, and two copies of "smooth blue" would drift apart
-- on the first tweak.  Pitched beside the party green: bright enough to read
-- over pale tiles, soft enough that it reads as a friendly mark rather than as
-- an alert.
M.FRIEND_BLUE = { 0.48, 0.76, 1.0 }

-- ------- toasts
--
-- The transient lines src/Toast.lua stacks in the corner: what somebody
-- said, who arrived, what your partner just beat.  Five seconds is long
-- enough to read a sentence while walking and short enough that a busy hub
-- does not leave a wall of text on screen; five lines is what the stack may
-- hold before the oldest is dropped, and dropping the oldest is right
-- because the newest line is the one the player has not read yet.
M.TOAST_SECONDS = 5
M.TOAST_MAX = 5

-- Rajdhani Regular, SIL Open Font License 1.1 (assets/fonts/OFL.txt).
--
-- Its own face rather than the game's, and that is the point: the ROM font
-- is extracted from the player's cartridge and carries no lowercase and
-- almost no punctuation, so a chat line drawn with it loses characters
-- silently.  A toast has to be able to show a sentence somebody typed.
--
-- Size is in window pixels and deliberately small -- toasts are read in
-- passing, not as a second HUD.  The path is relative to the mod root,
-- which is what mod.assets:path expects -- the same shape as OWN_CHARS'
-- `dir` above.
M.TOAST_FONT = "assets/fonts/Rajdhani-Regular.ttf"
M.TOAST_SIZE = 12

-- Co-op status name/level: 1-bit ImageFont sheets (assets/fonts/battle_hud*.png).
-- Solid ink on the GB canvas (no FreeType AA washout). Glyph string must match
-- the strips packed by tools/gen_battle_hud_font.py.
--
-- Two faces on purpose: scaling a bitmap sheet by 0.75 turns into mush on the
-- 160×144 canvas, so level / HP numbers use a separate 4×5 sheet drawn 1:1.
M.BATTLE_HUD_FONT = "assets/fonts/battle_hud.png"
M.BATTLE_HUD_META_FONT = "assets/fonts/battle_hud_meta.png"
-- Includes `/` so cur/max HP prints as 100/100 (unknown glyphs used to become '.').
M.BATTLE_HUD_GLYPHS = " ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789./-'?!"
M.BATTLE_HUD_ADVANCE = 5
M.BATTLE_HUD_META_ADVANCE = 4
M.BATTLE_HUD_META_HEIGHT = 5

-- Top-down battlefield theatre (Gen1 CoopBattle / MediatedBattle).
-- Live fights stamp the player's own tileset (assets/generated after a
-- ROM import -- never shipped). These paths are the no-ROM fallbacks,
-- original pixel art from tools/gen_outdoor_grass_arena.py and
-- tools/gen_indoor_house_arena.py. Canvas is 16:9 within Renderer uiSize
-- caps so fill-scale can stretch it to the window.
M.BATTLEFIELD_ARENA = "assets/battle/outdoor_grass_arena.png"
M.BATTLEFIELD_ARENA_INDOOR = "assets/battle/indoor_house_arena.png"
-- Player drop-ins. A present file beats ROM compose for that kind; a missing
-- file is not an error. `{kind}.png` is the full 640×360 arena; optional
-- `{kind}_field.png` is drawn on top (ROM / authored fallback underneath
-- when only the field file exists).
M.BATTLEFIELD_ARENA_CUSTOM = {
  wild = "assets/battle/custom/wild.png",
  indoor = "assets/battle/custom/indoor.png",
  gym = "assets/battle/custom/gym.png",
}
M.BATTLEFIELD_ARENA_CUSTOM_FIELD = {
  wild = "assets/battle/custom/wild_field.png",
  indoor = "assets/battle/custom/indoor_field.png",
  gym = "assets/battle/custom/gym_field.png",
}
M.BATTLEFIELD_WIDTH = 640
M.BATTLEFIELD_HEIGHT = 360

-- Presence liveness.  The hub drops a client that stops pinging; the client
-- gives up on a hub that stops answering.
M.PING_INTERVAL = 10
M.TIMEOUT = 30

-- Connections that have not said hello yet.
--
-- A peer gets a slot the moment its socket lands, before it has identified
-- itself. Counting those against the host's player cap let four idle TCP
-- connections lock everyone out of a 4-player game, so un-greeted peers get
-- their own, larger allowance and a deadline to introduce themselves.
M.MAX_PENDING = 8
-- **Ten seconds for the whole handshake, measured from when the connection
-- landed** -- hello, and on a coded hub the challenge and its answer too.
-- Not ten for hello plus another ten for the answer: server/lib/limits.js
-- anchors one 10s budget at register and never extends it for the challenge
-- leg, and the same client dialling the two hosting paths must not get two
-- different deadlines.  Ten is generous for the work involved -- a real
-- client sends hello the instant its socket opens and answers a challenge
-- with one HMAC over 32 bytes, which is milliseconds -- and a client that
-- has to stop and ask its player to type a code hangs up first rather than
-- holding the socket open (src/Client.lua's mmo.challenge handler), so
-- nothing legitimate is racing this.
M.HANDSHAKE_TIMEOUT = 10

-- Join codes.  Kept in lockstep with server/lib/auth.js -- both ends derive
-- the HMAC key from the same normalised bytes, so a drift here locks
-- players out with no error to read.
--
-- Crockford-style: I, L, O and U are gone, so nothing is mistyped off a
-- screenshot (1/I, 0/O) and no code spells anything.  The deeper reason the
-- alphabet is this and not base32 or hex is that every character here is on
-- the mod's own naming grid (src/Ui.lua:51-64), on both pages -- a code has
-- to be typeable with a d-pad, without a page flip.
M.CODE_ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
M.CODE_LEN = 6              -- 6 symbols of 5 bits = 30 bits of secret
-- 30 bits is the whole of it, and it is a chosen trade: six characters, no
-- dashes (A7K3P9), is what a host can read out over voice once and a guest
-- can type on a d-pad without giving up.  Be honest about what that buys.
-- Online it is not the weak link: the hub rate limits connects (60 a minute
-- by default, server/lib/limits.js), so walking 2^30 codes past it takes
-- decades.  Offline it is: nothing here is under TLS, so anyone who can
-- capture one challenge and the response to it can grind the same 2^30
-- against that pair at their own speed, where no limit reaches them, and
-- recover the code.  A code is a door lock on a session, not a secret.
--
-- What the naming grid will let you type for a code: six characters plus
-- slop, because a player pasting from a chat message may bring spare
-- punctuation or spaces that normalisation drops anyway.
M.CODE_ENTRY_MAX = 12

-- The challenge nonce is 16 random bytes, lowercase hex on the wire...
M.NONCE_HEX = 32
-- ...and the answer is an HMAC-SHA256 digest, likewise lowercase hex.
M.DIGEST_HEX = 64

-- Relay payloads are forwarded unread, so their *shape* is all that can be
-- checked. A packed party is five or six levels deep; these leave enormous
-- headroom while refusing the nesting that breaks the encoder.
M.PAYLOAD_MAX_DEPTH = 32
M.PAYLOAD_MAX_NODES = 4096

-- Smallest gap between two chat messages from one player.  Not moderation
-- -- just enough that nobody can fill everyone else's scrollback faster
-- than it can be read.  Mirrors the 500ms gate in server/hub.js.
M.CHAT_GATE = 0.5

-- Avatar sprites offered in options, keyed to ids the engine's sprite table
-- always carries.  A player whose chosen sprite is absent from a modded
-- catalog falls back to the first entry rather than failing to spawn.
M.SPRITES = {
  { "RED", "SPRITE_RED" },
  { "BLUE", "SPRITE_BLUE" },
  { "YOUNGSTER", "SPRITE_YOUNGSTER" },
  { "LASS", "SPRITE_LITTLE_GIRL" },
  { "COOLTRAINER", "SPRITE_COOLTRAINER_M" },
}
-- Gen 1 hub / Wire fallback when a hello omits sprite. Gen 2 hubs use
-- DEFAULT_SPRITE_GEN2 (Chris) via defaultSpriteFor — never stamp Red into a
-- Gold-locked room.
M.DEFAULT_SPRITE = "SPRITE_RED"
M.DEFAULT_SPRITE_GEN2 = "SPRITE_CHRIS"

-- Gen 3's fallback is not an engine name at all, and that is the point.
--
-- A Gen 3 hub admits FireRed, LeafGreen and Emerald together, and their
-- overworld graphics share no player name: FireRed draws its hero as
-- OBJ_EVENT_GFX_RED_NORMAL (id 0), Emerald has no such name and draws its own
-- as OBJ_EVENT_GFX_BRENDAN_NORMAL (also id 0).  Whatever real name a hub
-- stamped into a sprite-less hello would be the wrong one for a third of the
-- room.  So the hub stamps this token, and each *viewer* resolves it on its
-- own cart through the engine's link-player rule, by the sender's version and
-- gender (Gen3.viewerGfxFor -> Family.linkPlayerGfx) -- which is exactly how
-- the carts themselves draw a Cable Club partner.  It passes Wire.spriteId
-- (word characters, under 40) like any other id, and it never reaches an
-- engine lookup: a client always sends its real graphic (Gen3.playerGfxName).
M.DEFAULT_SPRITE_GEN3 = "GEN3_PLAYER"

function M.defaultSpriteFor(generation)
  local g = tonumber(generation)
  if g == 2 then return M.DEFAULT_SPRITE_GEN2 end
  if g == 3 then return M.DEFAULT_SPRITE_GEN3 end
  return M.DEFAULT_SPRITE
end

-- 1, 2 or 3 from a number (or its string) or a manifest-style "gen3" token;
-- nil for anything else.  The generation gates below used to read an
-- unparseable generation as Gen 1 (`tonumber(g) or 1`), which is the one
-- answer a gate must not guess: "gen3" became 1 and a Gen 1-only row opened
-- on a FireRed boot.  Unknown is unknown, and a row that names its
-- generations stays shut to it.
local function knownGeneration(value)
  local n = tonumber(value)
  if n == nil and type(value) == "string" then
    n = tonumber(value:match("^gen(%d)$"))
  end
  if n == 1 or n == 2 or n == 3 then return n end
  return nil
end
M.knownGeneration = knownGeneration

-- Whether a `gens` list admits `generation`.  An empty or missing list admits
-- every generation (that is what omitting it means); a list admits only the
-- generations it names, and never an unknown one.
local function gensAllow(gens, generation)
  if type(gens) ~= "table" or #gens == 0 then return true end
  local g = knownGeneration(generation)
  if g == nil then return false end
  for i = 1, #gens do
    if gens[i] == g then return true end
  end
  return false
end

-- ------- the characters this mod brings of its own
--
-- The dial board for src/Cast.lua; the argument for every number is in that
-- file's header.  These are the only sprite ids in this file that the
-- engine's catalog does *not* already carry -- Cast registers them, which is
-- why they can be offered in the options row above alongside ids the ROM
-- guarantees.
--
-- `gens` lists which boots may wear them. Omit it to allow every generation.
-- Gen 2 art / palettes / battle pics are not ready yet, so both NIREs stay
-- Gen 1-only until that work lands (Chars / Gen / Cast all honour this).
-- Gen 3 is shut to them for the same reason and one more: a Gen 3 overworld
-- figure is an OBJ_EVENT_GFX_* graphic drawn by the engine, not a SPRITE_*
-- sheet, so there is nothing for this art to be registered as there yet.
--
-- `dir` holds four files, all original art shaped like the engine's own:
-- walk.png (16x96, six 16x16 frames), bike.png (the same sheet, riding),
-- front.png (56x56, the trainer-card and intro pic) and back.png (48x48, the
-- battle back pic).
--
-- bike.png is the mount, not a character. The engine reads exactly one bike
-- sheet, field.playerSprites.bike, resolved once in Player.new -- so a
-- character wearing a bike is not a catalog entry anybody can pick, it is a
-- second renderer put on the live player next to the first (Cast.bikeDef,
-- Client.applyLook). Six frames in the same order as walk.png, because the
-- renderer poses both through the same STAND / WALK tables.
--
-- walk.png is original-ish silhouette work: modkit MK302 rejects perceptual
-- near-duplicates of the player's ROM-derived cache (blue.png / fisher.png
-- were Hamming ≤ 4 against earlier sheets). If you redraw these, re-run
-- `python3 tools/modkit.py lint mods/rby_mmo` before packing.
--
-- backScale is what a 48x48 back pic has to draw at, and it has to be a whole
-- number.  The plain battle view hands the registered scale to the draw call
-- verbatim, onto a nearest-neighbour canvas: at a fractional scale a source
-- pixel lands on one destination pixel in some columns and two in others, so
-- the sprite comes out visibly uneven rather than merely smaller or larger.
-- This mod shipped exactly that bug -- 64/48, chosen so 48x48 art would keep
-- the 64-pixel footprint the engine's own 32x32 back pics get from their
-- default 2x, because a taller trainer stands in the text box.  The footprint
-- was right and every third column was a pixel wide twice over.
--
-- 1 is the only whole number that works at this art size.  The feet sit on
-- the text-box top at every scale and the pic grows upward from there, so at
-- 2 it is 96 pixels tall and covers the whole field above the text box,
-- enemy pic and status boxes included; at 1 it is 48, the size a back pic
-- can actually be.  It also settles a disagreement between the two
-- battle views: the alternate 3D view already rounds every battle scale to
-- the nearest integer before drawing, so it has been showing these back pics
-- at 1x all along.  Both views now draw the same pic at the same size.
M.OWN_CHARS = {
  { id = "SPRITE_NIRE", label = "NIRE",
    dir = "assets/chars/nire", backScale = 1, gens = { 1 } },
  { id = "SPRITE_NIRE_HOOD", label = "NIRE HOOD",
    dir = "assets/chars/nire_hood", backScale = 1, gens = { 1 } },
}

-- True when this OWN_CHARS row may be offered / worn on `generation`.
function M.ownCharAllowed(char, generation)
  if type(char) ~= "table" then return false end
  return gensAllow(char.gens, generation)
end

function M.ownCharId(id)
  if type(id) ~= "string" then return nil end
  for _, char in ipairs(M.OWN_CHARS) do
    if char.id == id then return char end
  end
  return nil
end

-- Offered in the options row like any other character.  Built from the table
-- above rather than written out twice: a character added there and forgotten
-- here would be wearable from the CHARACTER screen and invisible in options,
-- which is the kind of split nobody notices until a player reports it.
-- Gen gating happens at wear time (Chars / Gen), not here — the static list
-- still names them so Gen 1 options and the suite keep a stable vocabulary.
for _, char in ipairs(M.OWN_CHARS) do
  M.SPRITES[#M.SPRITES + 1] = { char.label, char.id }
end

-- Six 16x16 frames, the shape SpriteRenderer reads an overworld sheet in.
M.CHAR_FRAMES = 6

-- Mod art may opt into a ROM sprite's Advanced-mode OBJ palette assignment
-- without claiming the pixels came from the ROM (sprites.paletteSource).
-- Index 0 of the sprite-sheet table is the player's own, which is the one
-- these characters are drawn to wear -- and the palette the sheets they came
-- from were coloured with.
M.CHAR_PALETTE_SOURCE = "ROM:SpriteSheetPointerTable[0]"

M.NAME_MAX = 10

-- What the nickname grid a catch opens will let you type (Gen 1).
--
-- The engine's own catch prompt opens NamingScreen with maxLen 10
-- (BattleState:askNicknameUI), and a name typed in an MMO fight has to fit
-- the same box every other nickname in the save does.  Gold carries its own
-- limit on the screen's `nickname` type and is left to it.
M.NICKNAME_MAX = 10

-- ------- ranked PVP
--
-- The arithmetic these feed is in src/Rank.lua, and the reasoning about what
-- the numbers buy is in its header rather than here -- this is the dial
-- board, that is the argument. Every one of them is mirrored in
-- server/lib/rank.js: two hubs that price a win differently are two
-- rankings, so they move together or not at all.

-- The most one match can move a rating, before the rematch discount. 32 is
-- Elo's usual figure for a pool that turns over, and at RANK_START = 0 it
-- means an even first match is worth 16 -- enough that one win puts you on
-- the board, small enough that ten do not decide the season.
M.RANK_K = 32
-- The rating gap at which a win is worth roughly a tenth of RANK_K. Elo's
-- 400 again: it is the number the curve was drawn for.
M.RANK_SCALE = 400
-- Everybody starts unranked, and the board only lists points > 0, so a
-- player appears on it by winning rather than by connecting.
M.RANK_START = 0
-- Four digits is what a trainer-card row has room for beside the badge
-- count, and no realistic season reaches it.
M.RANK_MAX = 9999
-- How many rows the RANK screen asks for, and the brief's number.
M.RANK_TOP = 10
-- Persistent player identity (PROTOCOL 16): 16 random bytes as lowercase hex.
-- Closer to an account than a per-hub claim ticket. Sent on every hello; the
-- hub uses it as client.id and as the rank-board key. Duplicate live
-- connections with the same id are refused.
--
-- It was one id per LOVE install / save folder while it lived in
-- rby_mmo_player_id.json. The mod sandbox took love's filesystem module away
-- and the replacement is scoped to a playthrough, so it is one id per
-- playthrough now -- the sharpest edge of that change anywhere in the mod,
-- because it is what a rank history is filed under. The mod.save mirror is
-- read first and carries an existing id forward, so no player loses one by
-- upgrading; a player who starts a second game gets a second identity.
-- src/Store.lua.
M.PLAYER_ID_HEX = 32
M.PLAYER_ID_KEY = "identity"

-- Whether this playthrough has been told about SOLO BATTLES (src/SoloTip.lua).
M.SOLO_TIP_KEY = "solotip"
-- How long a pairing stays "recently played" for the rematch discount, and
-- how many meetings inside it take a win to nothing (halving each time, so
-- the sixth rematch in the window is already worth zero).
M.RANK_REPEAT_WINDOW = 3600
M.RANK_REPEAT_FADE = 6
-- Smallest gap between two leaderboard requests from one player. Answering
-- one means sorting every rating the hub holds, and a screen that asks on
-- open is a screen somebody can hold open -- so it is gated like chat is.
M.RANK_QUERY_GATE = 1
-- When the per-pair table is bigger than this, expired pairings are swept.
-- A ceiling on bookkeeping, not on play: nothing is refused when it is hit.
M.RANK_PAIRS_MAX = 512
-- How long a finished battle stays reportable after the hub tears its
-- session down. Both players must report before anything is scored, and
-- their two reports are separated by however long each side spends on the
-- end-of-battle messages -- plus a hub round trip. Sixty seconds is far more
-- than that gap and far less than a session.
M.RANK_REPORT_GRACE = 60

-- ------- the hubs you have played on
--
-- src/Servers.lua keeps the list behind START > MMO > SERVERS; the argument
-- for what it is and where it is written is in that file's header.

-- Product-owned rows at the top of that list. Ports are explicit rather
-- than derived from DEFAULT_PORT: changing the port used by a local host must
-- not quietly point an official row at a different service. Servers projects
-- each into the menu without putting it in either persistence mirror.
--
-- `gens` is which boots may see / dial that row. RBY Official is Gen 1 only;
-- GSC Official is Gen 2 only; RSE Official is Gen 3 only (FireRed, LeafGreen
-- and Emerald). A boot never sees another generation's hub.
M.FEATURED_SERVERS = {
  {
    name = "RBY MMO OFFICIAL",
    host = "play.rbymmo.com:7788",
    code = "QG0251",
    gens = { 1 },
  },
  {
    name = "GSC MMO OFFICIAL",
    host = "play2.rbymmo.com:25565",
    code = "NWH9PT",
    gens = { 2 },
  },
  {
    name = "RSE MMO OFFICIAL",
    host = "play3.rbymmo.com:7788",
    code = "FAVX43",
    gens = { 3 },
  },
}

-- Back-compat aliases: the Gen 1 official, which is what every existing
-- caller and test means by FEATURED_SERVER_*.
M.FEATURED_SERVER_NAME = M.FEATURED_SERVERS[1].name
M.FEATURED_SERVER_HOST = M.FEATURED_SERVERS[1].host
M.FEATURED_SERVER_CODE = M.FEATURED_SERVERS[1].code
M.FEATURED_SERVER_GENS = M.FEATURED_SERVERS[1].gens

-- The configured official matching `address`, or nil. Portless forms only
-- match a featured host whose port is DEFAULT_PORT -- GSC's 25565 is not
-- that, so "play2.rbymmo.com" without a port is not the official row.
function M.featuredServer(address)
  if type(address) ~= "string" then return nil end
  local needle = address:gsub("%s+", ""):lower()
  if needle == "" then return nil end
  if not needle:find(":", 1, true) then
    needle = needle .. ":" .. tostring(M.DEFAULT_PORT)
  end
  for i = 1, #M.FEATURED_SERVERS do
    local spec = M.FEATURED_SERVERS[i]
    if type(spec.host) == "string" and spec.host:lower() == needle then
      return spec
    end
  end
  return nil
end

-- Whether this boot may see / dial an official hub.
--
-- With `address`: that specific official, or true when the address is not
-- one (the generation gate is only for product-owned hosts).
-- Without `address`: whether any official row is offered on this generation.
function M.featuredServerAllowed(generation, address)
  if address ~= nil then
    local spec = M.featuredServer(address)
    if not spec then return true end
    return gensAllow(spec.gens, generation)
  end
  for i = 1, #M.FEATURED_SERVERS do
    if gensAllow(M.FEATURED_SERVERS[i].gens, generation) then return true end
  end
  return false
end

-- How long a row's name may be. Sixteen is what the list menu has room for
-- beside its favourite marker at Game Boy width, and it is COMPOSE_MAX's
-- number for the same reason -- a label that overflows its row is worse than
-- one the player has to shorten themselves.
M.SERVER_NAME_MAX = 16
-- How many hubs are remembered before the least recently connected
-- non-favourite is dropped. A ceiling on a convenience list, not on play:
-- sixteen is twice the menu's visible rows, so a player who scrolls one screen
-- has not yet reached the end of what is kept, and nobody realistically plays
-- on more hubs than that without favouriting the ones they mean to keep.
M.SERVER_LIST_MAX = 16
-- Where the list is kept: a mod.storage key of its own rather than a corner of
-- mod.save, because a recents list must survive a CONTINUE and mod.save is
-- exactly the half a CONTINUE rewinds.
--
-- This was rby_mmo_servers.json in the LOVE save directory until the mod
-- sandbox took love's filesystem module away. One promise did not survive the
-- move: a file belonged to every save slot on this copy at once, and a storage
-- key belongs to one playthrough. src/Store.lua carries the whole of that
-- story.
M.SERVERS_KEY = "servers"

-- ------- Gen 3 (FireRed / LeafGreen / Emerald)
--
-- The numbers the Gen 3 arms agree on, declared once so no two of them can
-- disagree.  src/Gen3.lua is where the engine is reached; this is only the
-- dial board.  None of it is on the wire except where a line says so, and
-- none of it moves PROTOCOL.

-- The first event-object localId an avatar is injected under, counting up by
-- one per remote player (so MAX_PLAYERS of them fit under 0x1100).
--
-- Map templates use small ids, the player is 0xFF (Objects.PLAYER_LOCAL_ID)
-- and a seamless map edge renumbers carried objects into 0xC0..0xFE
-- (objects.lua FOREIGN_BASE).  Script opcodes address objects by a byte, so an
-- id past 0xFF is one no map script can ever move, hide or talk to by
-- accident -- the avatar is the mod's, and nothing on the cart can reach it.
M.GEN3_AVATAR_LOCAL_ID_BASE = 0x1000

-- The GBA canvas every Gen 3 layer draws into (src/core/game3/display.lua
-- Display.W / Display.H): the UI pass renders at native size and the engine
-- scales the result, so a mod layer lays itself out in these pixels.
M.GEN3_SCREEN_W = 240
M.GEN3_SCREEN_H = 160

-- The game3 modal stack keys layers by a string, and a same-id push replaces
-- the layer (stack.lua).  Every mod layer is "rby_mmo:<ScreenId>", so none can
-- ever replace an engine layer ("start", "naming", "bag", ...) or be replaced
-- by one, and a driver can tell the mod's layers apart by prefix.
M.GEN3_LAYER_PREFIX = "rby_mmo:"

-- The START row this mod adds (ui.start_menu.items), and the row it sits
-- before.  Anchored on the row *id*, because Gen 3 row labels are the
-- cart's own text (RomText) and a label anchor would miss on every language
-- the cart ships in.
M.GEN3_START_ROW_ID = "rby_mmo"
M.GEN3_START_ANCHOR_ID = "save"

-- The bounds of a Gen 3 POKeMON on a battle sheet or a trade, as the carts
-- define them -- pret constants via the engine's own Gen 3 codec
-- (src/link/Protocol.lua unpackMon3).  Species is the one exception: the
-- carts' own internal ids stop at 411 (SPECIES_LAST; Hoenn species are 277+
-- internally), but a species mod numbers past it -- WoobleDex puts National
-- #387-1025 at internal slot dex + 64 (451-1089) and its forms from 1090 --
-- and the hub holds no species table to tell a mod's slot from a forged one.
-- So a sheet's speciesNum is bounded by the word the cart stores it in (pret
-- PokemonSubstruct0's u16 `species`), 65535; whether this copy can describe
-- the species is the client's question (Sheet3 asks Gen3.speciesInfo).
-- Moves are the same case: the carts stop at 354 (MOVE_LAST, kept below as
-- GEN3_MOVE_LAST for the Metronome / Sketch pool, which is the cart's own
-- table), but a move mod numbers past it (WoobleDex's new moves), so a move
-- row's `num` is bounded by the cart's u16 move word (pret
-- PokemonSubstruct1 `moves[4]`), 65535.  Items (the carts stop at 376,
-- Emerald's ITEMS_COUNT - 1; FireRed stops at 374 and every FireRed id is an
-- Emerald id) and abilities (77) are the same case again.  Natures are
-- personality % 25.  IVs are 0..31 per stat, EVs 0..255 per stat and 510
-- in all -- the Gen 1 / Gen 2 caps (15 and 65535 Stat Exp) do not apply.
M.GEN3_SPECIES_MAX = 65535
M.GEN3_MOVE_MAX = 65535
M.GEN3_MOVE_LAST = 354
-- What a move mod adds past the carts' own tables (PROTOCOL 35).  Types: the
-- carts stop at 17 (DARK); a type mod's ids follow (WoobleDex's Fairy is 18)
-- and ride the wire up to Wire.MOVE_TYPE_MAX (31).  Effects: the referee plays
-- the carts' EFFECT_* 0..213 and nothing else, so a mod's own effect id
-- (WoobleDex's 250) fights as a plain hit when the move has power, and as
-- Splash ("But nothing happened!") when it has none -- never as some other
-- cart effect that happens to share the clamped number.
M.GEN3_TYPE_LAST = 17
M.GEN3_EFFECT_LAST = 213
M.GEN3_EFFECT_HIT = 0
M.GEN3_EFFECT_SPLASH = 85
-- Items and abilities ride whole (PROTOCOL 36), for the reason species and
-- moves do: a mod numbers past the carts' last (WoobleDex's items from 900 and
-- 1300, its abilities from 78).  Cut to the carts' own maximum, a modded
-- ability fought as AIR LOCK (77) and a modded held item came home as item 376.
-- The referee plays an item from the hold effect its sheet states and an
-- ability from its own 1..77 list; one past that list has no effect in the
-- fight.  *_LAST is the carts' own last id: up to there a number means the same
-- thing on every copy.
M.GEN3_ITEM_MAX = 65535
M.GEN3_ITEM_LAST = 376
M.GEN3_ABILITY_MAX = 65535
M.GEN3_ABILITY_LAST = 77
M.GEN3_SPECIES_LAST = 411
M.GEN3_NATURE_COUNT = 25
M.GEN3_IV_MAX = 31
M.GEN3_EV_MAX = 255
M.GEN3_EV_TOTAL_MAX = 510

-- Monster art from sprite mods (src/MonArt.lua, issue #115).
--
-- SPRITE_MOD_IDS: mods whose `exports.frontArt(mon)` (the export
-- g9-battle-sprites gave its readers) is asked for a front pic when nothing
-- answered the `battle.mon_pic` hook. Order is preference. A mod that is not
-- installed is skipped; none installed is the vanilla look.
M.SPRITE_MOD_IDS = { "g9-battle-sprites-gen3", "g9-battle-sprites" }

-- MOVE_MOD_IDS: move mods whose exports describe what their moves do
-- (src/ModMoves.lua names the exports). Order is preference; one that is not
-- installed is skipped.
M.MOVE_MOD_IDS = { "national_dex_gen3" }

-- The box a sprite mod's pic is fitted into on the classic stage, per
-- generation and side, at the size the stage draws it: Red's 7x7-tile front
-- box and its back pic's 64 (WoobleSpritePack's own BACK_BOX: the cart's 28x28
-- at 2x), Gold's 7x7 front and 6x6 back.
M.MOD_PIC_BOX = {
  [1] = { front = 56, back = 64 },
  [2] = { front = 56, back = 48 },
}

-- Drawn in place of a monster this copy has no record of (a peer's species
-- mod adds it, this player runs none): the first of these the local dex
-- holds. The nameplate keeps the real name.
M.STAND_IN_SPECIES = { "DITTO" }
-- The same on Gen 3, where a species is a number: by National Dex number.
M.STAND_IN_NATIONAL = { 132 }
-- The most experience yield another copy may state for a monster this one has
-- no record of (PeerMon): above every published species, below a windfall.
M.PEER_YIELD_MAX = 1000

return M
