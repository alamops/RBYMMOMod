'use strict';

/*
 * The hub, as pure logic.
 *
 * This is what server/hub.js used to be, minus the socket. It owns who is
 * connected, where they last said they were, and which two players are
 * currently paired for a trade or a battle.
 *
 * It simulates exactly one thing, and only since PROTOCOL 10: a **mediated
 * battle**. A trade is still the engine's own state machine running inside
 * the two clients with mmo.relay payloads passing through unread, but a fight
 * this hub brokered is resolved here -- see the "mediated battles" section
 * below -- because a battle decided by one of the two players is a battle
 * decided by whichever of them modified their copy first. Every roll, the
 * turn order and the sole win/loss verdict live in lib/battle/Turn.js (Gen1),
 * lib/battle2/Turn.js (Gen2) or lib/battle3/Turn.js (Gen 3: FireRed, LeafGreen,
 * Emerald -- PROTOCOL 30), selected at construction from `opts.generation`;
 * this file owns the plumbing around it: who is in which fight, whose party is
 * still missing, and where the events go.
 *
 * **No sockets appear anywhere below.** Everything talks to *peer handles*
 * -- any object answering send(msg), close() and carrying a remoteAddress
 * string. lib/server.js supplies socket-backed ones; a suite supplies
 * fakes. That is the same split src/Hub.lua uses on the Lua side, and it
 * is what lets the cap, the scope routing and the session pairing be
 * tested without binding a port.
 *
 * Authentication is a *port*, not an implementation: `auth` is either null
 * (anyone may join, which is what a LAN game wants) or an object with
 * newNonce() and verify(nonce, response). The relay knows the shape of the
 * handshake and nothing about the cryptography behind it.
 *
 * Everything arriving here is untrusted -- it comes from another player's
 * process, and a modified one is a normal thing to meet -- so every field
 * is re-derived through lib/sanitize before it is believed.
 */

const {
  cleanText, cleanId, cleanSpriteId, cleanMapId, cleanInt, cleanHex,
  cleanProfile, cleanOutcome, cleanPoints, cleanPlayerId, payloadOk, FACINGS,
  KINDS, SCOPES, NAME_MAX, MESSAGE_MAX, MOTD_MAX, LOCAL_RADIUS,
  cleanBattleKey, cleanCoopReason, cleanDeclineReason, cleanCoopOfferMode, cleanLabel,
  cleanPartyEvent, PARTY_MAX,
  cleanBattleRuleset, cleanBattleParty, cleanBattleChoice, cleanBattleReconnect,
  cleanBattleMoveset,
  BATTLE_MOVE_MAX, BATTLE_TYPE_MAX,
  cleanGeneration, cleanVersion, GENERATION_MAX,
  effectsFor, cleanItemId3,
} = require('./sanitize');
const TypeShare = require('./battle/TypeShare');
const { cartChart } = require('./battle3/Types');
const {
  Board, keyOf, RANK_START, RANK_TOP, RANK_REPORT_GRACE_MS,
  RANK_QUERY_GATE_MS,
} = require('./rank');
const { createLog, safe } = require('./log');

const DEFAULT_PLAYERS = 4;
const DEFAULT_SPRITE = 'SPRITE_RED';
const DEFAULT_SPRITE_GEN2 = 'SPRITE_CHRIS';
// Not an engine name, on purpose -- the twin of Config.DEFAULT_SPRITE_GEN3,
// where the reason is written out. One Gen 3 hub seats FireRed, LeafGreen and
// Emerald, whose overworld graphics share no player name, so any real name
// stamped into a sprite-less hello would be wrong for a third of the room.
// Each viewer resolves this token on its own cart instead.
const DEFAULT_SPRITE_GEN3 = 'GEN3_PLAYER';

function defaultSpriteFor(generation) {
  const g = Number(generation);
  if (g === 2) return DEFAULT_SPRITE_GEN2;
  if (g === 3) return DEFAULT_SPRITE_GEN3;
  return DEFAULT_SPRITE;
}
// The wire dialect this hub speaks, and the one number both suites greet
// with. 3 is where parties landed: nothing was removed, but an invite or a
// party chat line sent to a protocol-2 hub would meet a handler table that
// answers an unknown type with silence, and a player pressing INVITE and
// watching nothing happen is a worse sentence than a refusal that names both
// versions. 4 is ranked PVP, and moved for the same reason rather than a
// different one -- a protocol-3 hub has never heard of a battle result or a
// leaderboard request, so a newer client would report every match into
// silence. 5 was claimed twice, by two branches that had never met -- once
// for pace (the `fast` flag on mmo.move, which a protocol-4 hub's fixed
// field list drops without a word) and once for co-op battles (a protocol-4
// hub has never heard of mmo.coop_wait, so a player would press WAIT FOR
// <friend> while their partner is never told). Each 5 was a different
// vocabulary, so a client and hub that both said "5" could still be talking
// past each other. 6 is the first number that means both. And then 6 was
// claimed twice the same way, before it ever shipped: once by that union and
// once for the character a player is wearing -- settled at hello and never
// again until mmo.sprite, a type a hub that predates it answers with
// silence, so the player who picked somebody new would be the only one in
// the game who ever saw it. 7 is the first number that means all of it. 8 is
// mmo.party_event -- what the person a player is travelling with just did,
// fanned out from here to the party and to nobody else -- and a protocol-7 hub
// has never heard the type, so a player would watch their partner fight all
// evening and never be told a thing, which neither end can tell apart from an
// ordinary quiet route. 9 is mmo.request_cancel -- the asker withdrawing a
// trade/battle request before it is answered -- and a protocol-8 hub would
// clear the asker's local wait while still holding pendingTo, so the other
// player could accept into a session the asker thought they had left. 10 is the
// mediated battle -- mmo.battle_ruleset, _party, _ready, _choice, _event,
// _outcome and _reconnect, the seven types a fight uses once an intermediator
// owns the simulation rather than one of the two clients -- and it is the
// clearest bump of the list: a protocol-9 hub has never heard any of them, so a
// client would upload its party and its choices into silence and sit at a
// battle screen that never opens, while the hub it is talking to is still
// waiting for the two-client mmo.result vote that this path replaces. 11 is the
// mediated battle event `chose` -- a seat filed this turn's answer, so peers
// can keep the wait line accurate without an `act` fan-out -- and `unchose`,
// which clears that mark when a player cancels a choice they already submitted.
// A protocol-10 intermediator never emits either kind, so a newer client's
// wait line would name players who have already answered, or keep naming players
// who walked their answer back, and neither failure looks like lag -- both read
// as "still choosing". 12 adds `moves` for mid-fight move-list sync after
// Transform or Mimic (`mon` absent), and after PP spend/restore (`mon` =
// party index). 13–15 extend ruleset / fight surface / bag proofs; 16 is
// persistent playerId seating (claim tickets gone). 17 is friends --
// mmo.friend_ask, mmo.friend_answer and mmo.friend_remove -- which landed as
// PROTOCOL 10 on the parallel main line while this branch claimed 10–16 for
// mediation; a protocol-16 intermediator answers all three with silence, and
// this is the one feature whose answer may legitimately arrive later (the hub
// holds an ask for a player who is offline), so "nothing has happened yet" is
// an ordinary state and a player would have no way at all to tell it from a
// hub that cannot do this. 18 is Party vs Wild: mode token `coop_wild` (two
// humans vs one wild NPC seat) and an optional `catcher` player id on
// mmo.battle_outcome so a successful ball names who keeps the mon. A
// protocol-17 hub's closed BATTLE_MODES set drops `coop_wild` opens, and its
// outcome cleaner strips an unknown `catcher` -- either way the partner never
// joins the grass fight, or both clients grant (or neither) because ownership
// was never named. 20 carries two features that both claimed 19 on parallel
// branches: (a) the generation lock on mmo.hello (`generation` 1|2; hub
// refuses a mismatch); (b) co-op invite-joiner rematch cleanup — optional
// overworld `npcId` and event-flag id on mmo.coop_wait / mmo.coop_offer /
// mmo.coop_battle (from the waiter's checkpointOrigin). A protocol-19 (or
// 18) hub that lacks either silently drops fields or skips the gen check.
// The rule every bump follows is unchanged: bump whenever a client can send
// something a hub silently ignores. Kept in step with Config.PROTOCOL on
// the mod side.
// 21: referee-emitted `exp` battle events (facts only) after faints in
// wild / coop_wild / coop_npc -- a 20-vocabulary client would drop them
// and silently never level from a fight its partner levelled from.
// 22: `speciesId` -- an optional registry id on mmo.battle_party's battler
// sheets, relayed back on the `send` / `switch` / `exp` events. Everything
// else on the wire names a monster by the token the fight is *narrated*
// under, which is the nickname when it has one, so the seat opposite had
// nothing to look a front pic, a level or an exp base rate up by: a peer's
// nicknamed monster drew as an empty box at Lv 1 and fell for no exp. A
// protocol-21 hub strips the field from the upload and states none on the
// events, which is exactly that failure -- and it is one no player can
// diagnose from inside the fight, since every other part of it works.
// 23: the invite that stopped refusing itself, and it moves two fields.
// (a) `busy` on mmo.move is now *read* here and OR'd into the busy every
// roster row is drawn from -- every client already sent it and both hubs
// threw it away, so a player in an ordinary wild or trainer fight was
// published as free to ask and their client refused the invite a second
// later. (b) mmo.decline carries an optional `reason` from the closed
// DECLINE_REASONS set, and mmo.respond carries it on the way in, so an
// auto-refusal reads as "BOB is in a battle." rather than wearing the
// sentence a person pressing NO earns. A protocol-22 hub discards the flag
// and strips the reason, which is precisely the bug.
// 24: `maxHp` -- what a bar is out of, stated by the referee on `send` (and on
// the `drain` an HP UP produces, which moves the ceiling itself). An event
// carried current HP and nothing else, so a client had to take the largest HP
// it had ever seen on a seat for that seat's maximum -- right for a monster
// that walks out whole, wrong for every one that does not. A party mon that
// ended the last fight on 42 of 200 opened the next one drawing a *full* bar
// over the number 42, and both HUDs printed "42/42". A protocol-23 hub states
// none and the client falls back to that guess, which is precisely the bug --
// visible on your own monster, every fight after the first one it was hurt in.
// 25: the `team` battle event -- a seat's party roster as ball states (how
// many it brought; which are healthy / statused / down). Every other event
// here is about the field, which is the right scope for all of them but one
// question: how much does the other player have left. Both clients upload a
// party to the referee and neither uploads one to the other, and mmo.relay is
// hard-cut for the length of a mediated fight, so the referee is the only
// party that can answer it. A protocol-24 hub emits no such kind and the
// client's sanitiser drops an unknown one whole, so the roster chip beside a
// peer's name would sit empty for the whole fight while the player's own
// filled in normally -- a half-drawn screen that reads as "they brought
// nothing" rather than as a hub that cannot do this.
// 26: `name` -- an optional display name on each move of an mmo.battle_party
// battler sheet, which is what the referee narrates the move under. `id` is a
// registry key and stays one (a client looks the animation and the move-menu
// label up by it), but it was the only spelling of the move on the wire, so
// every sentence the referee wrote printed the slug: "NIRE used DOUBLE_KICK".
// The same split `species` / `speciesId` carries, in the other direction. A
// protocol-25 hub strips the field off the upload and narrates under the id
// exactly as before -- the bug rather than a crash, which is why the bump
// names it.
// The roster chip was bumped out of 23 by the invite fix and out of 24 by
// maxHp; this one asked for 23 as well and moved to 26. The second to land
// moves rather than sharing, so 26 means all of it. The fuller note is in
// src/Config.lua.
// 29: 3-player parties (`PARTY_MAX` 3) and the 3-wide mediated fields that
// follow (`COOP_SIDE` / `COOP_FIGHTERS` products). A protocol-26 hub still
// treats parties as pairs and `FIELD_MAX` as 0‥3 -- third member / wider
// open / slot 4‥5 drop or silence. Fuller note in src/Config.lua.
// 30: Gen 3 -- FireRed, LeafGreen and Emerald on one hub. (a) `generation`
// on mmo.hello reads 1, 2 or 3 and a hub locks to any of the three; a
// protocol-29 hub clamps everything outside 1..2 to 1, so it *admits* a
// FireRed client into a Red room rather than refusing it. A generation a hub
// does not know is now refused, never clamped; a missing one is still 1 (the
// compat reading 20 made). (b) An optional `version` on the hello -- the
// cart, from the closed VERSIONS set in lib/sanitize.js -- kept only when it
// belongs to the generation admitted and carried on every presence, because
// a Gen 3 room's overworld graphics share no player name and a viewer maps a
// partner's sprite through the cart it came from. (c) The Gen 3 battle sheet
// dialect a Gen 3 hub referees, landing in the same release. Fuller note in
// src/Config.lua.
// 31: Gen 3 growth on battle_moveset; a protocol-30 referee drops it.
// 32: Gen 3 evolution on battle_moveset and the referee's `evolve` event;
// a protocol-31 referee drops it and keeps the pre-evo sheet.
// 33: a Gen 3 sheet's speciesNum reads 1..65535, not 1..411, so species
// mods' slots past SPECIES_LAST can fight; a protocol-32 hub refuses those
// sheets whole. Fuller note in src/Config.lua.
// 34: a Gen 3 move row's num reads 1..65535, not 1..354, so move mods' new
// moves can be used; a protocol-33 hub refuses those sheets whole.
// 35: a Gen 3 mmo.battle_party may carry its seat's own typeTable, which that
// seat's moves fight on (a move mod's types); the chart cap is 200 triples.
// 36: a Gen 3 sheet's heldItem and ability read 0..65535, not 0..376 / 0..77,
// so item and ability mods ride whole; and Red / Gold clients count the carts'
// own types before a mod's. Fuller note in src/Config.lua.
// 37: a move row may carry `extra`, a content mod's own effect as data
// (lib/moveExtra.js), and a Red / Gold mmo.battle_party its player's own type
// axis and a mod's matchups (typeChart, lib/battle/TypeShare); a protocol-36
// hub drops both.
const PROTOCOL = 37;
// How long a four-way PARTY BATTLE ask waits for its three answers. Mirrors
// Config.COOP_ASK_TIMEOUT: every one of the four is looking at a box right
// now, and an ask that outlives the moment is one somebody answers yes to long
// after they stopped meaning it.
const COOP_ASK_TIMEOUT_MS = 60 * 1000;
// Mirrors Config.COOP_OFFER_TIMEOUT: how long a player may stand at a fight
// waiting for their partner before the hub stops brokering it. The partner's
// client already forgets a received offer on this clock, so without it the two
// ends disagreed about whether the fight was still joinable.
const COOP_OFFER_TIMEOUT_MS = 300 * 1000;
// How long a co-op battle's relay group may live unattended. The belt to
// mmo.coop_leave's braces: a client that crashes never says goodbye and never
// disconnects cleanly, and its group would otherwise sit here for the life of
// the process. Mirrors Config.COOP_BATTLE_MAX.
const COOP_BATTLE_MAX_MS = 3600 * 1000;
// A SHA-256 response is 64 hex characters; the slack is for a future digest,
// not for an unbounded field.
const RESPONSE_MAX = 128;

/*
 * The two clocks a mediated fight runs on, in **seconds** -- which is the unit
 * lib/battle/Turn.js counts in, and the reason every call into it goes through
 * battleSeconds() below rather than handing it a millisecond timestamp that
 * would make a sixty-second grace expire in sixty milliseconds.
 *
 * Mirrors Config.BATTLE_CHOICE_TIMEOUT, Config.BATTLE_RECONNECT_GRACE and
 * Config.BATTLE_RESOLVE_TIMEOUT.
 * Named here rather than imported from Turn's own defaults because they are a
 * *hub policy* -- the numbers a host could one day want to tune -- while
 * Turn's are the floor it falls back to when a caller says nothing.
 */
const BATTLE_CHOICE_TIMEOUT = 60;
const BATTLE_RECONNECT_GRACE = 60;
const BATTLE_RESOLVE_TIMEOUT = 30;

// How many fighters one side of a co-op field holds, which is Config.COOP_SIDE
// and is written as PARTY_MAX for that file's reason: two parties meet, so the
// day a party grows the side grows with it rather than a literal 2 having to be
// remembered here. coop_npc foe seats are minted from this fight's human
// count (#memberIds), not always COOP_SIDE -- empty trainer seats still drop.
const COOP_SIDE = PARTY_MAX;

// The seed range an authority client may propose, mirrored from sanitize's
// SEED_MAX so that a seed this hub deals itself is one a client's own
// sanitiser would have accepted from it.
const BATTLE_SEED_MAX = 1073741824;

// Milliseconds are what this hub's clock speaks and seconds are what the turn
// machine does. One conversion, in one place.
const battleSeconds = (ms) => Math.floor(ms / 1000);
// The fights whose outcome may carry Pay Day coins: the sim's own EXP_MODES
// (lib/battle3/Turn.js `_checkOver`; the Gen 1 / Gen 2 referees' K11 coins
// follow the same rule), the three where side a is players and side b is the
// hub's NPC seats. 1v1 / coop_pvp are link rules and pay none. Twin of Hub.lua
// PAY_DAY_MODES.
const PAY_DAY_MODES = new Set(['wild', 'coop_wild', 'coop_npc']);
// The fights a mid-fight learn or level-up (`mmo.battle_moveset`) is heard in:
// the fights against the computer, the referees' EXP_MODES again. No cart
// gains experience in a link battle -- pokered GainExperience (engine/battle/
// experience.asm) returns at once on LINK_STATE_BATTLING, pokecrystal /
// pokegold GiveExperiencePoints (engine/battle/core.asm) on a non-zero
// wLinkMode, pokeemerald / pokefirered Cmd_getexp (battle_script_commands.c)
// skips to its last state under BATTLE_TYPE_LINK -- and a battle learns a move
// only from a level-up's learnset or the evolution one brings, so in a 1v1 /
// coop_pvp fight no monster's level, stats or moves ever change. An honest
// client sends nothing there (the referees emit no `exp` in a link fight, and
// the client's level-up path is the only sender); a message that arrives
// anyway is a forgery -- 999 stats re-sent every turn, or a one-slot "learn"
// of a move it never had -- against another player, and is dropped whole.
// Twin of Hub.lua LEARN_MODES.
const LEARN_MODES = new Set(['wild', 'coop_wild', 'coop_npc']);

/*
 * Whether a referee's verdict carries its Pay Day coins onto the broadcast
 * (contract K11 of docs/plans/gen12-referee-gaps-fix.md). Every generation's
 * outcome -- a knockout, a catch, a run, a forfeit -- reaches one copy, in
 * Relay.settleMediated, so this is the whole rule:
 *
 *   - a positive count only: Lua reads a 0 as true where JS reads it as false,
 *     so "no coins" is spelled as the field's absence on both twins (every
 *     reader reads a 0 as absent anyway);
 *   - a fight against the computer only (PAY_DAY_MODES): the mode test keeps
 *     the field off a player-vs-player fight even if a sim ever set it;
 *   - an escape (reason `run`) pays on Red alone. pokered's EndOfBattle adds
 *     wTotalPayDayMoney whenever wBattleResult is still 0, and a Teleport /
 *     Whirlwind / Roar (SwitchAndTeleportEffect) or POKE DOLL escape only sets
 *     wEscapedFromBattle -- so the Gen 1 referee reports coins on those. Gold
 *     calls every escape a DRAW (SetBattleDraw from Teleport and Whirlwind /
 *     Roar, PokeDollEffect's own, the run command's in TryToRunAwayFromBattle,
 *     WildFled_EnemyFled_LinkBattleCanceled), and ExitBattle skips CheckPayDay
 *     unless wBattleResult is WIN; Gen 3 gives the money only from
 *     HandleEndTurn_BattleWon. Their referees never report coins on a run, and
 *     this keeps the field off one even if a sim ever set it.
 *
 * `generation` is the hub's own. Twin of paysDay in src/Hub.lua.
 */
function paysDay(generation, mode, outcome) {
  if (!(Number(outcome.payDay) > 0 && PAY_DAY_MODES.has(mode))) return false;
  if (outcome.reason === 'run') return generation === 1;
  return true;
}

// The cart family a fighter entry's `family` names, keyed by the cart the
// player's hello named (sanitize VERSIONS). Gen 3 (lib/battle3 Turn.FAMILIES,
// docs/plans/gen3-battle-sheet.md §1.1): obedience reads it for one rule --
// FireRed / LeafGreen exempt Focus Punch from the random-move branch, Emerald
// does not -- so one Gen 3 hub seating both carts has to say whose mon is
// whose, or every Emerald mon in a co-op fight plays FireRed's rule. Gen 2
// (contract K6 of docs/plans/gen12-referee-fidelity.md, Gen.family's names):
// lib/battle2 reads side a's first fighter for the rule Gold / Silver and
// Crystal disagree on -- TruncateHL_BC loops on Crystal outside a link battle
// and makes one pass on Gold / Silver (pokegold effect_commands.asm) -- so a
// Gold hub seating a Crystal player has to say so. The hub's own word, from the
// hello it admitted, never a field off the wire: a party carries no `family`
// and none is read. A cart not listed (no version in the hello; every Gen 1
// cart) leaves the field off, and the referee plays its default (frlg, gs). A
// Map so a version can only ever hit these keys; the hello admitted only a cart
// of this hub's generation (cleanVersion), so a key is always this hub's own.
// Twin of Hub.lua CART_FAMILY.
const CART_FAMILY = new Map([
  ['gold', 'gs'], ['silver', 'gs'], ['crystal', 'crystal'],
  ['firered', 'frlg'], ['leafgreen', 'frlg'], ['emerald', 'rse'],
]);
// Smallest gap between two character changes from one player. The chat
// gate's window (500ms), for a sharper reason than scrollback: an avatar
// bakes its sheet when it spawns, so every other client in the game despawns
// and respawns this player to redraw them, and an ungated change is one
// client making everyone else's world flicker for free. A constant rather
// than a host setting like chatIntervalMs, because src/Hub.lua has to refuse
// at exactly the same moment for the same bytes -- one number moving would
// leave the two hosting paths gating differently.
const SPRITE_GATE_MS = 500;

// ------- friends
//
// Mirrors Config.FRIEND_HOLD and its two caps, and has to: the same client
// dials this hub and a game hosted from inside somebody's copy, so an ask that
// survives a week on one and an hour on the other is one feature behaving two
// ways. A week is longer than any "they'll be on later" and shorter than a
// season; the caps are ceilings on what a stranger can make a hub remember,
// not on how many friends anybody may have.
const FRIEND_HOLD_MS = 7 * 24 * 3600 * 1000;
const FRIEND_HOLD_PER_NAME = 8;
const FRIEND_HOLD_MAX = 1024;

// Trainer-name fold for friends (mirrors Wire.nameKey). Rank.keyOf is playerId
// only under PROTOCOL 16+; friendships are still keyed by the name you play as.
function nameKey(name) {
  const cleaned = cleanText(name, NAME_MAX);
  return cleaned ? cleaned.toUpperCase() : null;
}

// The name the hub itself speaks under. A message of the day and an
// operator's broadcast both arrive as ordinary chat with this name on them
// and no sender id, so the name is the only thing telling a player that the
// hub said it -- which is why no player may wear it (see the hello handler).
// Held as a board key, because that is the "same name" the rest of the hub
// already means: case folded, trimmed.
const HUB_NAME = 'HUB';
// What a kicked player is told when the operator did not say. Honest about
// who did it and short enough to fit the error box the client draws.
const KICK_REASON = 'An operator removed you from this hub.';

// A value that came off the wire and is about to be quoted back to its
// sender. Bounded because the sentence is the point, not a faithful echo of
// however many megabytes arrived.
function shortValue(value) {
  try {
    return String(value).slice(0, 16);
  } catch (err) {
    return '?';
  }
}

// Framing, kept here so the socket layer and any in-process peer split
// lines the same way. A malformed line is dropped, never fatal.
function parseLine(line) {
  if (typeof line !== 'string' || !line) return null;
  let msg;
  try {
    msg = JSON.parse(line);
  } catch (err) {
    return null;
  }
  if (!msg || typeof msg !== 'object') return null;
  if (typeof msg.type !== 'string') return null;
  return msg;
}

/*
 * Can this player be asked for a trade or a battle right now?
 *
 * Two authorities, OR'd, because neither can see the whole answer. The hub
 * owns the sessions it brokered and is the only party that can be trusted
 * about them; everything else that would bounce an invite -- a wild fight, a
 * trainer, a co-op handoff, an invite already on their screen -- happens
 * entirely inside one client and reaches here only because that client says
 * so. Publishing the hub's half alone is what let a player in an ordinary
 * battle be listed as free, asked, and refused in the same second.
 *
 * The client half is advisory and cannot be otherwise: a client that lies
 * says only "do not ask me", which it can already achieve by refusing. It is
 * deliberately not consulted where a session is *started* (see the
 * mmo.request handler) -- that gate stays on the hub's own view, so a stale
 * flag costs at most one honest refusal rather than a battle nobody could
 * arrange. Twin of src/Hub.lua's busyNow.
 *
 * Hub-owned occupancy is more than sessionId. A 1v1 battle takes a session
 * *and* a battleId (SESSION_LEAVE keeps battleId through reconnect grace);
 * a co-op mediated fight takes coopBattleId and may never have a sessionId.
 * Leaving those out published a fighter as free, and mmo.request delivered
 * a second ask a modified client could accept. Fight occupancy goes through
 * unsettledBattle so a stale pointer is healed the same way request /
 * startSession heal one. coopBattleId is occupancy on its own: the group
 * can outlive a cleared fight pointer. Callers without a relay (exported
 * presenceOf in tests) fall back to the raw battleId field.
 */
function hubBusy(client, relay) {
  const inFight = relay
    ? Boolean(relay.unsettledBattle(client))
    : Boolean(client.battleId);
  return Boolean(client.sessionId)
    || Boolean(client.coopBattleId)
    || inFight;
}

function busyNow(client, relay) {
  return hubBusy(client, relay) || client.busy === true;
}

// Same broadcast startSession uses when a pairing opens: other players'
// menus read the last mmo.move, not the hub's live table, so a co-op fight
// that never steps would otherwise stay listed as free until someone walked.
function publishOccupancy(relay, memberIds) {
  for (const memberId of memberIds || []) {
    const member = relay.clients.get(memberId);
    if (member && member.ready) {
      relay.broadcast('mmo.move', presenceOf(member, relay), member.id);
    }
  }
}

function presenceOf(client, relay) {
  return {
    id: client.id,
    name: client.name,
    sprite: client.sprite,
    map: client.map,
    x: client.x,
    y: client.y,
    facing: client.facing,
    busy: busyNow(client, relay),
    // Whether they are in *a* party, never which one. It is the only thing
    // anyone outside that party needs -- it decides whether their menus
    // offer to invite this player -- and a party id on every presence would
    // let any client in the game map out who is travelling with whom.
    party: Boolean(client.partyId),
    // One question only: was that step a fast one. Not "why" -- a sprint on
    // foot and a bike both cover a tile in 8 frames, so both set this and
    // neither is told apart, which is all a watcher can draw anyway. Like
    // the client's half of busy, this cannot be derived here: the hub never
    // sees the B button or the bike, so the client is the only authority on
    // it and this is the value it last reported.
    fast: Boolean(client.fast),
    // The cart they said hello from (PROTOCOL 30), fixed for the session.
    // With presence because it is how a viewer reads `sprite`: on a Gen 3 hub
    // a FireRed and an Emerald player draw from two graphics tables that
    // share no player name. Left off the object when the hello carried none,
    // the way src/Hub.lua's nil never reaches the wire.
    ...(client.version ? { version: client.version } : {}),
    // The trainer card the player shows others. Carried here because
    // src/Hub.lua does (Hub.lua:74): a player on a dedicated hub would
    // otherwise silently have no card, and the two hosting paths have to
    // stay interchangeable. Null is a peer on an older build with no card
    // to show, which the profile screen says plainly.
    profile: client.profile,
    // Ranked points ride with presence rather than with the trainer card,
    // because they are not a snapshot of who somebody was when they joined:
    // they move mid-session, and a card built from a stale hello would show
    // a rating the player has already changed.
    points: client.points || RANK_START,
    // No `admin` here, deliberately: presence is what every other player in
    // the game is told, and other players do not learn who holds power. The
    // flag goes to the operator's own client on welcome and to operator views
    // through roster(), and stops there.
  };
}

// ------------------------------------------------------------------ handlers
//
// Each takes (relay, client, msg). A handler that decides the message is
// not for it returns silently: an unknown or ill-formed message costs its
// sender nothing but the message, because the alternative is a hub that
// can be knocked over by anyone who mistypes.

const handlers = Object.create(null);

handlers['mmo.hello'] = (relay, client, msg) => {
  if (client.ready) return;
  if (cleanInt(msg.proto, 0, 9999) !== relay.protocol) {
    // Same sentence as src/Hub.lua: a client must not tell which hosting path
    // refused it. Twin-checked by tests/fixtures/hub_protocol_parity.json.
    return relay.refuse(client, `This game speaks protocol ${relay.protocol}; yours `
      + `speaks ${shortValue(msg.proto)}.`);
  }
  // PROTOCOL 20: missing generation defaults to 1 (cleanGeneration); 3 is a
  // generation from PROTOCOL 30, so a FireRed or Emerald client is refused by
  // a Gen 1 or Gen 2 hub here instead of being read as Gen 1. A generation
  // this hub has never heard of is refused too, never guessed. Same sentences
  // as src/Hub.lua so a client cannot tell which path refused it.
  const generation = cleanGeneration(msg.generation);
  if (generation === null) {
    return relay.refuse(client, `This hub is for generation ${relay.generation}; yours `
      + 'is not a generation it knows.');
  }
  if (generation !== relay.generation) {
    return relay.refuse(client, `This hub is for generation ${relay.generation}; yours `
      + `is generation ${generation}.`);
  }
  const name = cleanText(msg.name, NAME_MAX);
  if (!name) return relay.refuse(client, "That trainer name can't be used here.");
  const playerId = cleanPlayerId(msg.playerId);
  if (!playerId) {
    return relay.refuse(client, "That player id can't be used here.");
  }

  // ...and one name is spoken for. The hub's own lines carry no sender id, so
  // a player wearing this name could put words in the hub's mouth and nothing
  // on the receiving side could tell the two apart.
  if (name.toUpperCase() === HUB_NAME) {
    return relay.refuse(client, 'That name belongs to the hub itself; ' +
      'pick another trainer name and connect again.');
  }

  // The seat is claimed here, by someone who has identified themselves.
  // Charging it on connect meant a peer that connected and said nothing
  // held a seat until it timed out, so four silent sockets could lock
  // everyone out of a four-player hub.
  if (relay.isFull()) {
    return relay.refuse(client, `This hub is full (${relay.maxPlayers} players).`);
  }

  // Held rather than applied: an unauthenticated peer must not appear in
  // anyone's roster, and it is not admitted until the challenge is answered.
  client.hello = {
    name,
    playerId,
    generation,
    // Only a cart of the generation just admitted (cleanVersion): a viewer
    // maps this player's sprite through it, and a version that contradicts
    // the room would map it for a cart nobody here is playing.
    version: cleanVersion(msg.version, generation),
    sprite: cleanSpriteId(msg.sprite) || defaultSpriteFor(generation),
    profile: cleanProfile(msg.profile),
    map: cleanMapId(msg.map),
    x: cleanInt(msg.x, 0, 4096),
    y: cleanInt(msg.y, 0, 4096),
    facing: FACINGS.has(msg.facing) ? msg.facing : 'down',
  };

  if (!relay.auth) return relay.admit(client);

  // Challenging after hello rather than on connect keeps the client's
  // send-hello-immediately flow intact, and means no nonce is spent on a
  // peer whose protocol does not match anyway.
  let nonce;
  try {
    nonce = relay.auth.newNonce();
  } catch (err) {
    relay.log.error(`could not issue a nonce: ${safe(err.message)}`);
    return relay.refuse(client, 'This hub cannot accept players right now.');
  }
  client.nonce = nonce;
  relay.send(client, 'mmo.challenge', { nonce });
};

handlers['mmo.auth'] = (relay, client, msg) => {
  // Only valid while a challenge is outstanding, and the nonce is spent the
  // moment it is consumed -- pass or fail -- so a captured response cannot
  // be replayed against the connection that produced it.
  if (client.ready || !client.nonce) return;
  const nonce = client.nonce;
  client.nonce = null;

  const response = cleanHex(msg.response, RESPONSE_MAX);
  let verdict = null;
  if (response && relay.auth) {
    try {
      verdict = relay.auth.verify(nonce, response);
    } catch (err) {
      relay.log.error(`credential check failed: ${safe(err.message)}`);
    }
  }
  if (!verdict || !verdict.ok) {
    const reason = (verdict && verdict.reason) || 'no matching credential';
    relay.log.warn(`refused ${client.id} from ${safe(client.address)}: ` +
      `${safe(reason)}`);
    return relay.refuse(client, 'That join code was not accepted.');
  }
  client.credentialId = verdict.credentialId || null;
  // Set from the verdict and only from the verdict: the credential decides who
  // is an operator, so nothing in the message that got us here -- or in any
  // message this peer sends later -- can turn the flag on.
  client.admin = verdict.admin === true;
  relay.admit(client);
};

handlers['mmo.move'] = (relay, client, msg) => {
  if (!client.ready) return;
  // Where they were before this step, so the roster hook can be told about a
  // change of *place* and stay silent about a change of tile.
  const wasOn = client.map;
  const map = cleanMapId(msg.map);
  const x = cleanInt(msg.x, 0, 4096);
  const y = cleanInt(msg.y, 0, 4096);
  if (map !== null && x !== null && y !== null) {
    client.map = map;
    client.x = x;
    client.y = y;
  } else {
    // no cell means "not in the world right now" (a battle, a menu): the
    // player stays on the roster but stops being placeable
    client.map = null;
    client.x = null;
    client.y = null;
  }
  if (FACINGS.has(msg.facing)) client.facing = msg.facing;
  // Client-truth, and strict on purpose: only a literal boolean true counts
  // as a fast step -- a sprint or a bike, the sender's business which -- and
  // everything else -- absent, 0, "", "yes", null -- is walking pace. The
  // rule is strictness rather than coercion because this hub and the in-game
  // Lua hub (src/Hub.lua) have to broadcast the same thing for the same wire
  // bytes, and Lua and JS truthiness disagree on exactly the values a
  // malformed client sends: 0 and "" are false to Boolean() and true to
  // Lua's `and`. Comparing against true is the one test both languages
  // answer identically for every JSON value.
  client.fast = msg.fast === true;
  // Client-truth, and strict for exactly the reason `fast` is: the two hubs
  // have to publish the same roster for the same wire bytes, and comparing
  // against true is the one test Lua and JS answer identically for every
  // JSON value a malformed client can send.
  client.busy = msg.busy === true;
  relay.broadcast('mmo.move', presenceOf(client, relay), client.id);
  // Crossing into another map -- or out of the world entirely, into a battle
  // or a menu, which is what a null cell means -- is the only part of a step
  // an operator's list of places can see.
  if (client.map !== wasOn) relay.noteRosterChange();
};

/*
 * The character a player is wearing, changed mid-session.
 *
 * The one field of a presence that used to be settled at hello and never
 * again. It is stored here and said once; from then on presenceOf carries the
 * new value in every mmo.move, mmo.join and mmo.welcome by itself, so a
 * client that missed this message -- or joined after it -- is healed by the
 * player's next step rather than by anything extra sent from here.
 */
handlers['mmo.sprite'] = (relay, client, msg) => {
  if (!client.ready) return;
  // The identifier sanitiser, exactly as hello uses it (cleanSpriteId, never
  // cleanText -- prose rules eat the underscore). An id this hub cannot make
  // sense of costs its sender the message and nothing more.
  const sprite = cleanSpriteId(msg.sprite);
  if (!sprite || sprite === client.sprite) return;

  // Checked after the no-op above, so a client re-sending the character it is
  // already wearing does not arm the gate against the next real change.
  const now = relay.now();
  if (now - client.lastSprite < SPRITE_GATE_MS) return;
  client.lastSprite = now;

  client.sprite = sprite;
  // Broadcast with no exception, like publishPoints: the player it is about
  // hears it too. Their own presence is not in their own roster, so this is
  // the message that confirms the hub took the change.
  //
  // **Nothing fallible sits between the store above and this line, and the
  // announcement goes out before anything else that could throw.** The store
  // is what arms the no-op guard at the top of this handler, so a store that
  // was never announced is not a lost message -- it is a permanently lost
  // one: the client's reconcile loop (src/Client.lua's SPRITE_RETRY) re-sends
  // the same id for the rest of the session and every retry is eaten by
  // `sprite === client.sprite`, with nobody else ever told. Mirrored, line
  // for line, by src/Hub.lua's handler -- the two hosting paths must not
  // differ on which failures cost a player their announcement.
  relay.broadcast('mmo.sprite', { id: client.id, sprite });
  // The board learns the new face too, so an mmo.ranking answer given after
  // this draws the character the player is wearing now rather than the one
  // they greeted in. The same call admit() makes, under the same guard: a
  // player who does not own the name has no business writing to its row.
  // Last, because it is the one call here that reaches state this handler
  // does not own, and a leaderboard portrait is not worth anyone's
  // announcement.
  if (client.ranked) relay.board.seen(client.id, client.name, client.sprite);
};

handlers['mmo.chat'] = (relay, client, msg) => {
  if (!client.ready) return;
  const scope = SCOPES.has(msg.scope) ? msg.scope : null;
  const text = cleanText(msg.text, MESSAGE_MAX);
  if (!scope || !text) return;

  const now = relay.now();
  // A light flood gate. Not a moderation system -- just enough that one
  // client cannot fill every other client's scrollback faster than it can
  // be read.
  if (now - client.lastChat < relay.chatIntervalMs) return;
  client.lastChat = now;

  const payload = { from: client.id, name: client.name, scope, text };

  if (scope === 'private') {
    const target = relay.get(cleanId(msg.to));
    if (target && target.ready) relay.send(target, 'mmo.chat', payload);
    return;
  }

  // A party line reaches the party wherever they are: no radius, no map, no
  // target to type. A client that is not in one is dropped rather than
  // broadcast -- a scope that quietly widened to everybody would be the
  // worst possible failure for a message somebody meant privately.
  if (scope === 'party') {
    if (!client.partyId) return;
    for (const member of relay.partyMembers(client.partyId)) {
      if (member.id !== client.id) relay.send(member, 'mmo.chat', payload);
    }
    return;
  }

  if (scope === 'local') {
    if (!client.map) return;
    for (const other of relay.clients.values()) {
      if (other.id === client.id || !other.ready) continue;
      if (other.map !== client.map) continue;
      const distance = Math.max(
        Math.abs(other.x - client.x), Math.abs(other.y - client.y));
      if (distance <= LOCAL_RADIUS) relay.send(other, 'mmo.chat', payload);
    }
    return;
  }

  relay.broadcast('mmo.chat', payload, client.id);
};

handlers['mmo.request'] = (relay, client, msg) => {
  if (!client.ready || client.sessionId) return;
  const kind = KINDS.has(msg.kind) ? msg.kind : null;
  if (!kind) return;
  // Silence here strands the asker the same way a vanished target used to:
  // the client holds `outgoing` until a decline or session lands. Kind is
  // already known, so the reply can name the ask it is refusing. A live
  // fight or co-op group is occupancy without a trade session, so it must
  // decline rather than drop.
  if (relay.unsettledBattle(client) || client.coopBattleId) {
    return relay.send(client, 'mmo.decline',
      { name: client.name, kind, reason: 'busy' });
  }
  const target = relay.get(cleanId(msg.to));
  // Asking somebody who is not here any more is answered, not dropped.
  //
  // Silence was the old answer, and it is the worst one available: the asker
  // holds an `outgoing` that nothing will ever clear, which marks them busy
  // for the rest of the session -- refusing every invite they receive and
  // turning away every one they try to send. A roster row goes stale for the
  // length of one broadcast, so this is reachable by simply pressing BATTLE
  // at the wrong moment.
  //
  // No name on it: there is no client left to read one off, and the asker
  // falls back to the name it asked under (see Sessions:onDecline).
  if (!target || !target.ready) {
    return relay.send(client, 'mmo.decline', { kind, reason: 'gone' });
  }
  if (target.id === client.id) return;

  if (hubBusy(target, relay)) {
    return relay.send(client, 'mmo.decline',
      { name: target.name, kind, reason: 'busy' });
  }

  // Two invites that crossed are an agreement, not a collision.
  //
  // Both of them pressed BATTLE inside one round trip, which is exactly what
  // two friends who just agreed to fight do. Each client marks itself busy
  // the moment it asks, so each refused the other's invite as it landed and
  // both players read "they refused" about somebody who had in fact just
  // asked them. Nothing is missing here that a yes/no box would add: both
  // sides asked for this fight, unprompted.
  //
  // Resolved on the hub rather than by a rule on each client because only
  // the hub sees both asks, and a tie-break the two clients derive
  // separately is one that can disagree. The kind has to match -- a trade
  // crossing a battle is two different requests, not one agreement -- and
  // `target` hosts, having asked first, which is the ordinary path's rule.
  if (target.pendingTo === client.id && target.pendingKind === kind) {
    target.pendingTo = null;
    target.pendingKind = null;
    return relay.startSession(target, client, kind);
  }

  client.pendingTo = target.id;
  client.pendingKind = kind;
  relay.send(target, 'mmo.request', { from: client.id, name: client.name, kind });
};

handlers['mmo.respond'] = (relay, client, msg) => {
  if (!client.ready) return;
  const kind = KINDS.has(msg.kind) ? msg.kind : null;
  const asker = relay.get(cleanId(msg.to));
  if (!kind || !asker || !asker.ready) return;

  // only the player who was actually asked can answer, and only while the
  // ask is still outstanding
  if (asker.pendingTo !== client.id) return;
  asker.pendingTo = null;
  asker.pendingKind = null;

  if (!msg.accept) {
    // Carried through rather than read: the reason belongs to the client
    // that refused -- only it knows whether a person pressed NO or its own
    // guard answered for them -- and the closed set is what stops a forged
    // one putting an invented sentence on the asker's screen.
    //
    // **Absent stays absent, and the key is left off rather than sent as
    // null.** That is how a human no still reads as one -- and it is also
    // what src/Hub.lua puts on the wire for the same refusal, since a nil
    // field in Lua is simply a key that is not there. A `reason: null` here
    // would be the two hubs sending different bytes for one event.
    const reason = cleanDeclineReason(msg.reason);
    const out = { name: client.name, kind };
    if (reason) out.reason = reason;
    return relay.send(asker, 'mmo.decline', out);
  }
  if (hubBusy(client, relay) || hubBusy(asker, relay)) {
    return relay.send(asker, 'mmo.decline',
      { name: client.name, kind, reason: 'busy' });
  }
  relay.startSession(asker, client, kind);
};

// The asker takes the request back before it is answered. Only they can:
// pendingTo lives on their connection, and a forged cancel from somebody
// else has nothing to clear. The player holding the yes/no box is told, so
// they are not left answering an ask nobody is waiting on any more.
handlers['mmo.request_cancel'] = (relay, client) => {
  if (!client.ready) return;
  const targetId = client.pendingTo;
  if (!targetId) return;
  client.pendingTo = null;
  client.pendingKind = null;
  const target = relay.clients.get(targetId);
  if (target && target.ready) {
    relay.send(target, 'mmo.request_cancel',
      { from: client.id, name: client.name });
  }
};

// The invite, and the two answers to it.
//
// Deliberately the same shape as mmo.request above -- one outstanding ask per
// client, only the player who was asked may answer it, and the ask is spent
// on the first answer -- because it is the same problem, and a second subtly
// different handshake beside the first would be two things to keep right.
//
// What is *not* shared is the state it guards: a party is independent of a
// session, so two friends may team up while one of them is mid-trade. Being
// busy stops you battling, not travelling together.
handlers['mmo.party_invite'] = (relay, client, msg) => {
  if (!client.ready) return;
  // Asker may already have a partyId when that party still has room
  // (# < PARTY_MAX). Do not silent-drop an asker who is in a 2-person party.
  if (client.partyId) {
    if (relay.partyMembers(client.partyId).length >= PARTY_MAX) return;
  }
  const target = relay.get(cleanId(msg.to));
  if (!target || !target.ready || target.id === client.id) return;
  // Answered here rather than forwarded: the asker learns at once that this
  // player is taken, instead of waiting on a prompt nobody will ever see.
  // Target must be unattached.
  if (target.partyId) {
    return relay.send(client, 'mmo.party_decline',
      { name: target.name, reason: 'in_party' });
  }
  client.partyPendingTo = target.id;
  relay.send(target, 'mmo.party_invite',
    { from: client.id, name: client.name });
};

handlers['mmo.party_respond'] = (relay, client, msg) => {
  if (!client.ready) return;
  const asker = relay.get(cleanId(msg.to));
  if (!asker || !asker.ready) return;

  // only the player who was actually asked can answer, and only while the
  // ask is still outstanding
  if (asker.partyPendingTo !== client.id) return;
  asker.partyPendingTo = null;

  if (!msg.accept) {
    return relay.send(asker, 'mmo.party_decline',
      { name: client.name, reason: 'no' });
  }
  // Re-checked at the moment of forming, not only when the invite went out:
  // either of them could have joined somebody else's party while this one sat
  // on screen waiting for a human to read it.
  // Invitee must be unattached; asker's party must have room (or both free).
  if (client.partyId) {
    return relay.send(asker, 'mmo.party_decline',
      { name: client.name, reason: 'in_party' });
  }
  if (asker.partyId) {
    if (relay.partyMembers(asker.partyId).length >= PARTY_MAX) {
      return relay.send(asker, 'mmo.party_decline',
        { name: client.name, reason: 'in_party' });
    }
    return relay.joinParty(asker.partyId, client);
  }
  relay.startParty(asker, client);
};

handlers['mmo.party_leave'] = (relay, client) => {
  if (!client.ready) return;
  relay.leaveParty(client, 'peer_left');
};

/*
 * What just happened to somebody's travelling partner: they beat a wild
 * POKeMON or a trainer, were beaten by one, or caught something.
 *
 * Routed exactly the way the party chat scope is, and a player who is not in
 * a party is dropped rather than broadcast for the same reason: an audience
 * that quietly widened to the whole hub would turn a note meant for one
 * friend into everybody's business. The fighter is left out because they
 * watched the battle happen -- their own client narrates it without a round
 * trip, and a copy coming back off the wire would be a second, later line
 * about a fight they had already been shown.
 *
 * `name` is stamped from the connection and never read off the message. It is
 * the only identifying field in the event and the whole event is drawn as a
 * sentence about a named player, so a client that supplied its own would be
 * writing lines on its partner's screen under somebody else's nick.
 *
 * The hub reads `kind` -- unlike a relay payload -- because it is the thing
 * that decides which fields have to be there, and an event missing its
 * opponent is a sentence that stops mid-way on the receiving screen.
 */
handlers['mmo.party_event'] = (relay, client, msg) => {
  if (!client.ready || !client.partyId) return;
  const event = cleanPartyEvent(msg);
  if (!event) return;

  // The chat gate, on the chat interval, for the same reason chat has one:
  // this is prose appearing unasked-for in the corner of somebody else's
  // screen, and a modified client sending it in a loop is the whole attack.
  // The honest traffic is at most one per battle, so half a second costs a
  // legitimate partner nothing. src/Hub.lua gates it at the same moment.
  const now = relay.now();
  if (now - client.lastPartyEvent < relay.chatIntervalMs) return;
  client.lastPartyEvent = now;

  const payload = Object.assign({}, event,
    { from: client.id, name: client.name });
  for (const member of relay.partyMembers(client.partyId)) {
    if (member.id !== client.id) relay.send(member, 'mmo.party_event', payload);
  }
};

/*
 * ------- friends
 *
 * The hub owns exactly one part of this feature: carrying a friend ask to the
 * player it names, and *keeping* it when that player is not here. The lists
 * themselves live in the two clients (src/Friends.lua's header says why they
 * cannot live here), so nothing below records who is friends with whom -- it
 * records who still owes an answer to whom.
 *
 * Everything is keyed by trainer name rather than connection id, because a
 * friendship outlives the connection that made it and a held ask has, by
 * definition, no connection left to hang on. keyOf is the fold, the same one
 * the rank board uses, so "the same name" means one thing on this hub.
 *
 * Three handlers, and the asymmetry between them is the security model. The
 * ask is forwarded on the sender's say-so, because the worst it can do is put
 * a yes/no box in front of somebody who says no. The *answer* is not: a client
 * that could send one to anybody would be a client that adds itself to a
 * stranger's list without ever being agreed to, so it is only passed on when
 * this hub is holding the matching ask. The removal needs no check at all,
 * because the hub stamps the sender's own name on it -- the only thing a
 * forged one achieves is taking its sender off somebody's list, which is what
 * the message says it does.
 *
 * The Node half of src/Hub.lua's friend section, and it has to stay in step
 * with it for the reason the co-op section below gives.
 */

handlers['mmo.friend_ask'] = (relay, client, msg) => {
  if (!client.ready) return;
  const target = relay.clients.get(cleanId(msg.to));
  if (!target || !target.ready || target.id === client.id) return;

  const mine = nameKey(client.name);
  const theirs = nameKey(target.name);
  // Two connections wearing one name on a hub that never claimed it. There is
  // no friendship to form between a name and itself, and the hold table is
  // keyed by name -- so an ask filed here would be one this player could
  // answer on the asker's behalf.
  if (!mine || !theirs || mine === theirs) return;

  // Gated on the chat interval, for the reason mmo.party_event is: this puts
  // prose and a modal on somebody else's screen unasked, and a modified client
  // pressing it in a loop is the whole attack. Honest traffic is one ask per
  // friendship, so half a second costs nobody anything.
  const now = relay.now();
  if (now - client.lastFriendAsk < relay.chatIntervalMs) return;
  client.lastFriendAsk = now;

  relay.deliverFriend(theirs, 'ask', 'mmo.friend_ask',
    { from: client.id, name: client.name }, { kind: 'ask', name: client.name });
};

handlers['mmo.friend_answer'] = (relay, client, msg) => {
  if (!client.ready) return;
  const mine = nameKey(client.name);
  const asker = nameKey(msg.toName);
  if (!mine || !asker) return;

  // The gate: only somebody actually holding an ask from this name may answer
  // it, and the ask is spent on the first answer.
  if (!relay.takeFriendHold(mine, 'ask', asker)) return;

  const accept = msg.accept === true;
  relay.deliverFriend(asker, 'answer', 'mmo.friend_answer',
    { name: client.name, accept },
    { kind: 'answer', name: client.name, accept });
};

handlers['mmo.friend_remove'] = (relay, client, msg) => {
  if (!client.ready) return;
  const mine = nameKey(client.name);
  const theirs = nameKey(msg.toName);
  if (!mine || !theirs || mine === theirs) return;

  // Anything still outstanding between the two of them goes with it, in both
  // directions: an ask that outlived the friendship it was about is a box
  // somebody would be answering about a decision already made.
  relay.takeFriendHold(mine, 'ask', theirs);
  relay.takeFriendHold(theirs, 'ask', mine);

  relay.deliverFriend(theirs, 'remove', 'mmo.friend_remove',
    { name: client.name }, { kind: 'remove', name: client.name });
};

// ------- co-op battles
//
// The Node half of src/Hub.lua's co-op section, and it has to stay the Node
// half: the same client dials a dedicated hub and a game hosting from inside
// itself, so a rule only one of them enforces is a rule that holds on one of
// the two hosting paths and not the other.
//
// Two things live here and a third deliberately does not. The hub decides who
// may *hear* about an offer (every other member of its owner's party -- a
// client choosing its own audience would be a client inviting strangers into
// its partner's fight) and whether all four *agreed*. It does not run the
// battle; it says who consented and stops, exactly as it does for a 1v1.

handlers['mmo.coop_wait'] = (relay, client, msg) => {
  if (!client.ready || !client.partyId) return;
  const battle = cleanBattleKey(msg.battle);
  if (!battle) return;
  const partners = relay.partnersOf(client);
  if (!partners.length) return;

  const label = cleanLabel(msg.label);
  const map = cleanMapId(msg.map);
  // Optional mode: only coop_wild is stored (Party vs Wild auto-join). Absent
  // keeps the trainer WAIT/JOIN invite path.
  const mode = cleanCoopOfferMode(msg.mode);
  // Optional overworld npcId / event (PROTOCOL 20): invite joiners need the
  // waiter's concrete trainer to mark beaten. Dropped when absent or wild.
  const npcId = !mode ? cleanId(msg.npcId) : null;
  const event = !mode ? cleanId(msg.event) : null;
  // startedAt so the sweep can expire it on the same clock the partner's
  // client already uses. Mirrors src/Hub.lua.
  client.coopOffer = { battle, label, map, mode, npcId, event, startedAt: relay.now() };
  const offer = { from: client.id, name: client.name, battle, label, map };
  if (mode) offer.mode = mode;
  if (npcId) offer.npcId = npcId;
  if (event) offer.event = event;
  for (const partner of partners) {
    relay.send(partner, 'mmo.coop_offer', offer);
  }
};

handlers['mmo.coop_cancel'] = (relay, client, msg) => {
  if (!client.ready) return;
  const reason = cleanCoopReason(msg && msg.reason) || 'left';
  // Own standing offer withdrawn (STOP / ALONE / timeout).
  if (client.coopOffer) {
    relay.clearCoopOffer(client, reason);
    return;
  }
  // Partner opted out of this wait (PARTY WILD/NPC off). Record them on the
  // waiter's offer so coop_join does not seat them, but do not clear the
  // offer and do not tell the host -- another partner can still join.
  // Must not reuse `no`: that would force the host solo.
  if (reason === 'skip') {
    for (const partner of relay.partnersOf(client)) {
      if (partner.coopOffer) {
        partner.coopOffer.skip = partner.coopOffer.skip || {};
        partner.coopOffer.skip[client.id] = true;
        return;
      }
    }
    return;
  }
  // Partner declined our invite: clear the waiter's offer and tell them so
  // they can go in alone. Only `no` takes this path. Walk every other member:
  // partnerOf alone can miss the waiter in a 3-person party.
  if (reason === 'no') {
    for (const partner of relay.partnersOf(client)) {
      if (partner.coopOffer) {
        partner.coopOffer = null;
        relay.send(partner, 'mmo.coop_decline', {
          name: client.name, reason: 'no',
        });
        break;
      }
    }
  }
};

// "Yes, I'll join you." The one message that ends a wait.
//
// Every condition is re-derived here rather than taken on the client's word:
// that the two are in one party, that the offer still stands, and that it is
// the *same* fight. The last is what stops a modified client dragging its
// partner out of wherever they are into a battle they never walked up to.
handlers['mmo.coop_join'] = (relay, client, msg) => {
  if (!client.ready || !client.partyId) return;
  const host = relay.get(cleanId(msg.to));
  if (!host || !host.ready || host.id === client.id) return;
  if (host.partyId !== client.partyId) return;

  const battle = cleanBattleKey(msg.battle);
  const offer = host.coopOffer;
  if (!offer || !battle || offer.battle !== battle) {
    // Too late: the waiter already went in alone (or walked off). Tell the
    // joiner so a yes that raced a withdraw is not silence.
    relay.send(client, 'mmo.coop_offer_end', { reason: 'alone' });
    return;
  }

  // Taken off the table before either side is told, so a second join racing
  // this one finds nothing to accept rather than starting the fight twice.
  host.coopOffer = null;
  client.coopOffer = null;

  // Seat host + joiner + every other party member who has not opted out of
  // this wait (`offer.skip`). The joiner is always seated -- JOIN is the
  // override after a skip. All-ON 3-person parties still seat everyone:
  // nobody skipped. A silent 2vN for an all-ON trio is the bug this keeps.
  const skip = offer.skip || {};
  const members = [];
  const memberIds = [];
  const seated = new Set();
  const seat = (who) => {
    if (!who || seated.has(who.id)) return;
    seated.add(who.id);
    members.push({ id: who.id, name: who.name });
    memberIds.push(who.id);
  };
  seat(host);
  seat(client);
  for (const member of relay.partyMembers(client.partyId)) {
    if (!skip[member.id]) seat(member);
  }

  // Told differently on purpose: the player who was waiting learns *who*
  // joined -- it is the answer they have been standing there for -- and the
  // player who joined is handed the roster, because they never had one.
  // The mode is taken from the offer when the waiter named one: coop_wild for
  // Party vs Wild (auto-join grass), otherwise coop_npc for the trainer path.
  // The four-way path below is the only one that makes a coop_pvp, because it
  // is the only one where both sides are players.
  // "c", for startSession's reason: sessions and co-op battles share the
  // `battles` map and are numbered by two counters that know nothing of each
  // other.
  const battleId = `c${relay.nextCoopAsk++}`;
  const mode = offer.mode === 'coop_wild' ? 'coop_wild' : 'coop_npc';
  if (!relay.openCoopBattle(battleId, memberIds,
    { mode, hostId: host.id })) {
    host.coopOffer = offer;
    // `alone` is the closest closed coop_offer_end token; there is no `busy`.
    relay.send(client, 'mmo.coop_offer_end', { reason: 'alone' });
    return;
  }

  // `plan` is the hub's mediated battle id (`c*`). Without it the waiting
  // host's CoopBattle has no battleId, uploadMediated is a no-op, and the
  // fight silently stays on host CoopSim while the joiner alone holds `c*`.
  // `id` remains the joiner (who joined), matching what clients already read.
  relay.send(host, 'mmo.coop_joined',
    { id: client.id, name: client.name, plan: battleId, allies: members });
  // `host` names the client that simulates: the player who was already standing
  // at the fight, since they are the one guaranteed to have walked into the
  // encounter -- the joiner usually has too, but a join taken from the ACTIONS
  // menu never went near them. `mode` rides so the joiner's CoopBattle opens
  // as coop_wild without re-deriving from an offer that is already cleared.
  // `npcId` / `event` (PROTOCOL 20) ride so a menu joiner can finish the
  // trainer off without a local BattleState -- never fuzzy-matched by class.
  // Every seated non-host gets coop_battle so a third seat is not left
  // holding a mediated id with no screen -- and an opted-out member is
  // not handed one they turned off.
  const battleMsg = {
    id: battleId, side: 'a', allies: members, battle, host: host.id, mode,
  };
  if (offer.npcId) battleMsg.npcId = offer.npcId;
  if (offer.event) battleMsg.event = offer.event;
  for (const memberId of memberIds) {
    if (memberId === host.id) continue;
    const member = relay.clients.get(memberId);
    if (member && member.ready) relay.send(member, 'mmo.coop_battle', battleMsg);
  }
};

// Battle traffic, fanned out to everyone else in the same battle. The payload
// is forwarded unread exactly as mmo.relay's is -- the hub does not simulate a
// co-op battle any more than it does a 1v1 -- so its *shape* is the only thing
// that can be judged, and payloadOk is what judges it.
handlers['mmo.coop_relay'] = (relay, client, msg) => {
  if (!client.ready || !client.coopBattleId) return;

  /*
   * ...unless the hub is running this one, in which case the same cut
   * mmo.relay gets applies and for the same reason.
   *
   * **The cut engages when the sim does, not when the group opens**, and that
   * is the one place the co-op path deliberately differs from the 1v1. A group
   * exists from the moment two players agree; the fight only becomes mediated
   * when a ruleset and every party have arrived. Cutting at the group would
   * take the legacy CoopSim path away from a client that has not been rewritten
   * to upload one yet (that is Wave 3's I3c), and would take it away *silently*
   * -- a partner watching a battle screen that never advances. So the two paths
   * are allowed to coexist for exactly as long as it takes one fight to become
   * mediated, and no longer: the moment an intermediator owns the rolls, a
   * second set of them fanned out from a client is the desync it looks like.
   */
  const mediated = relay.battles.get(client.coopBattleId);
  if (mediated && mediated.sim) {
    return noteDrop(relay, client,
      'this co-op battle is mediated -- the battle_* types are the way in');
  }

  if (!payloadOk(msg.payload)) {
    return noteDrop(relay, client, 'the co-op payload is not a shape we forward');
  }
  const group = relay.coopBattles.get(client.coopBattleId);
  for (const memberId of (group && group.members) || []) {
    if (memberId === client.id) continue;
    const member = relay.clients.get(memberId);
    if (member && member.ready) {
      relay.send(member, 'mmo.coop_msg', { from: client.id, payload: msg.payload });
    }
  }
};

// A player says their co-op battle is finished. One goodbye closes the whole
// group rather than removing one member: a co-op battle ends for everybody at
// the same moment, so a group that outlived one of its players would be a
// group with nothing left to carry.
handlers['mmo.coop_leave'] = (relay, client) => {
  if (!client.ready || !client.coopBattleId) return;
  // ...except while the hub is refereeing it, where one player walking out is
  // a disconnection and not a verdict. The three left keep fighting, and the
  // leaver's grace decides whether they come back or forfeit -- ending the
  // whole thing on their say-so would hand any of the four a way to void a
  // battle they were losing.
  const record = relay.battles.get(client.coopBattleId);
  if (record && record.sim) {
    if (record.sim.disconnect(client.id)) relay.flushBattle(record);
    return;
  }
  relay.closeCoopBattle(client.coopBattleId);
};

handlers['mmo.coop_challenge'] = (relay, client, msg) => {
  if (!client.ready || !client.partyId || client.coopAskId) return;
  const target = relay.get(cleanId(msg.to));
  if (!target || !target.ready || target.id === client.id) return;
  // No party, or *our* party: a party cannot challenge itself. The client
  // refuses both with a sentence of its own; this is the hub declining to take
  // a modified one at its word.
  if (!target.partyId || target.partyId === client.partyId) return;
  if (target.coopAskId) return;

  const mine = relay.partyMembers(client.partyId);
  const theirs = relay.partyMembers(target.partyId);
  // Square-only PvP: equal sizes, and that size is 2 or 3 (not === PARTY_MAX).
  // On mismatch or a size-1 party, decline with reason mismatch -- NEVER a
  // silent return (that left the asker hanging on "Nobody answered in time").
  const n = mine.length;
  if (n !== theirs.length || (n !== 2 && n !== 3)) {
    return relay.send(client, 'mmo.coop_decline',
      { name: target.name, reason: 'mismatch' });
  }

  const id = `c${relay.nextCoopAsk++}`;
  const sideA = mine.map((m) => m.id);
  const sideB = theirs.map((m) => m.id);
  const everyone = sideA.concat(sideB);

  relay.coopAsks.set(id, {
    asker: client.id,
    sideA,
    sideB,
    everyone,
    // The asker's own yes is implied by asking; needed scales with size
    // (3 for 2v2, 5 for 3v3).
    answers: new Set([client.id]),
    needed: everyone.length - 1,
    // relay.now(), not Date.now(): the suites drive this hub off an injected
    // clock, and an ask stamped from the wall clock could never be aged out
    // in a test that never advances one.
    startedAt: relay.now(),
  });
  // Swept here rather than on a timer, for the reason sweepMatches gives:
  // creating an ask is the only moment the table can grow, and there is no
  // interval to unref in this process.
  relay.sweepCoopAsks();
  for (const memberId of everyone) {
    const member = relay.clients.get(memberId);
    if (member) member.coopAskId = id;
  }
  for (const memberId of everyone) {
    if (memberId === client.id) continue;
    const member = relay.clients.get(memberId);
    const side = member.partyId === client.partyId ? 'a' : 'b';
    relay.send(member, 'mmo.coop_ask',
      { id, from: client.id, name: client.name, side });
  }
};

handlers['mmo.coop_answer'] = (relay, client, msg) => {
  if (!client.ready) return;
  const id = cleanId(msg.id);
  const ask = id && relay.coopAsks.get(id);
  if (!ask) return;
  // Only somebody actually in this ask can answer it, and the asker cannot
  // answer their own -- their yes was spent on asking.
  if (client.coopAskId !== id || client.id === ask.asker) return;

  if (!msg.accept) {
    relay.endCoopAsk(id, client.name, 'no');
    return;
  }
  // A Set, not a counter: a client that sends yes twice must not be able to
  // talk the hub into starting a battle its fourth player never agreed to.
  ask.answers.add(client.id);
  if (ask.answers.size > ask.needed) relay.startCoopBattle(id);
};

// A refused relay payload used to be four bare `return`s. Trade and battle
// ride that path and nothing else does, so a silent refusal there is a trade
// that half-happened: one side applied it, the other never heard. Logged once
// per connection -- enough to name a real fault, too little for a peer sending
// nothing but junk to flood the host's terminal.
function noteDrop(relay, client, reason) {
  client.relayDrops = (client.relayDrops || 0) + 1;
  if (client.relayDrops === 1) {
    relay.log.warn(`refused a relayed message from ${client.id}: ${reason}`);
  }
}

// ------- mediated battles
//
// The four things a client says during a fight this hub is running. What comes
// back -- mmo.battle_ready, mmo.battle_event, mmo.battle_outcome -- is sent
// from the Relay methods further down, because it is the sim's word rather
// than an answer to any one message.
//
// Every one of them finds its battle through `client.battleId` rather than
// through the id on the message. The id is still checked where the sanitiser
// carries one, but it is checked *against* the connection's own fight: a
// client naming somebody else's battle is naming a fight it is not in, and the
// alternative -- trusting the field -- would let a spectator file choices into
// a match they were never at.

// The fight this connection is in, when the hub is the one running it. Null
// for a player who is not fighting, and for a co-op group that is still on the
// legacy client-simulated path.
function mediatedOf(relay, client) {
  if (!client.ready || !client.battleId) return null;
  return relay.battles.get(client.battleId) || null;
}

/*
 * The ephemeral ruleset: the type chart this one match runs under.
 *
 * A `seed` still parses, because the field has ridden this message since the
 * lockstep days, but tryStartSim does not read it -- see the note there for why
 * the RNG is the intermediator's alone.
 *
 * The host's to upload and nobody else's -- the asker in a 1v1, the player who
 * was already standing at the trainer in a co-op fight. Not because a guest's
 * chart would be worse, but because two charts is a fight with no answer to
 * "which", and picking the second to arrive would let either side re-roll the
 * matchups by sending one late.
 */
handlers['mmo.battle_ruleset'] = (relay, client, msg) => {
  const record = mediatedOf(relay, client);
  if (!record || record.sim) return;
  if (client.id !== record.hostId) return;

  const ruleset = cleanBattleRuleset(msg, relay.generation);
  if (!ruleset) {
    return noteDrop(relay, client, 'the ruleset is not a shape we can fight under');
  }
  record.ruleset = ruleset;
  relay.tryStartSim(record);
};

// One combatant's team. Stored under the seat it belongs to -- normally the
// sender's own -- and the fight opens on the message that completes the set.
handlers['mmo.battle_party'] = (relay, client, msg) => {
  const record = mediatedOf(relay, client);
  if (!record || record.sim) return;

  const party = cleanBattleParty(msg, relay.generation);
  if (!party) {
    return noteDrop(relay, client, 'the party is not a shape we can fight with');
  }
  // The battle it names has to be the one this connection is in. A party for
  // another fight is not a party that was mis-addressed, it is a sheet its
  // sender believes is being used somewhere else.
  if (party.battle !== record.id) return;

  if (!relay.fillBattleParty(record, client, party)) return;
  relay.tryStartSim(record);
};

// One turn's intent. Who it is from is the connection it arrived on and never
// a field, so there is nothing here for a modified client to spend somebody
// else's turn with.
handlers['mmo.battle_choice'] = (relay, client, msg) => {
  const record = mediatedOf(relay, client);
  if (!record || !record.sim) return;

  // The hub's generation, so each field is read where its cart has it: Gen
  // 3's `dexCaught` on a Gen 3 hub, BATON PASS's `pass` on a Gen 2 or Gen 3
  // hub (wave 5: Gold's too), Red's MIMIC pick `mimic` on a Gen 1 hub.
  const choice = cleanBattleChoice(msg, relay.generation);
  if (!choice || choice.battle !== record.id) return;
  // Item choices are proved against the bag uploaded with the party
  // (PROTOCOL 15). A missing stack costs the message and nothing else —
  // same silence as a refused choice — so the turn clock keeps running.
  // The stack is *held* until the turn resolves; cancel clears the hold.
  if (choice.action === 'item'
      && !relay.canSpendBag(record, client.id, choice.item)) {
    return;
  }
  if (!record.sim.submitChoice(client.id, choice)) return;
  if (choice.action === 'item') {
    relay.holdBag(record, client.id, choice.item);
  } else if (choice.action === 'cancel') {
    relay.clearBagHold(record, client.id);
  }
  relay.flushBattle(record);
};

/*
 * Back inside the grace.
 *
 * What this covers is a client that left the *field* -- backed out to the
 * overworld, dropped its session, lost the battle screen to a crash it
 * recovered from -- and still holds the connection it was fighting on. A peer
 * whose socket actually died cannot come back through here at all until they
 * greet again with the same playerId: identity on this hub is the persistent
 * id, so a returning process is rekeyed to it on admit and may reattach to a
 * fight still inside reconnect grace.
 */
handlers['mmo.battle_moveset'] = (relay, client, msg) => {
  const record = mediatedOf(relay, client);
  if (!record || !record.sim) return;
  const payload = cleanBattleMoveset(msg, relay.generation);
  if (!payload || payload.battle !== record.id) return;
  if (relay.applyBattleMoveset(record, client, payload)) relay.flushBattle(record);
};

handlers['mmo.battle_reconnect'] = (relay, client, msg) => {
  const record = mediatedOf(relay, client);
  if (!record || !record.sim) return;
  const rejoin = cleanBattleReconnect(msg);
  if (!rejoin || rejoin.battle !== record.id) return;
  record.sim.reconnect(client.id);
  relay.flushBattle(record);
};

handlers['mmo.relay'] = (relay, client, msg) => {
  if (!client.ready || !client.sessionId) {
    return noteDrop(relay, client, 'sender is not in a session');
  }
  /*
   * PROTOCOL 10's hard cut, and it is a cut rather than a preference.
   *
   * A mediated battle exists for every battle session this hub brokers, so
   * from here on the engine's lockstep vocabulary has nowhere to go: the two
   * clients would agree a seed between themselves and fight a second,
   * invisible battle beside the one the hub is resolving, and the first
   * disagreement would be a player watching their own screen contradict the
   * outcome they are about to be sent. Trade sessions are untouched -- there
   * is no trade sim here and there is not going to be one.
   */
  if (relay.battles.has(client.sessionId)) {
    return noteDrop(relay, client,
      'this battle is mediated -- the battle_* types are the way in');
  }
  const peer = relay.peerOf(client);
  if (!peer) return noteDrop(relay, client, 'the session has no other side');
  if (cleanId(msg.to) !== peer.id) {
    return noteDrop(relay, client, 'addressed to someone who is not the peer');
  }
  if (!payloadOk(msg.payload)) {
    return noteDrop(relay, client, 'payload is deeper or larger than the cap');
  }
  // The hub does not read the payload. It is the engine's own link
  // vocabulary, and interpreting it here would couple this process to a
  // protocol the game already owns.
  relay.send(peer, 'mmo.relay', { from: client.id, payload: msg.payload });
};

handlers['mmo.session_leave'] = (relay, client) => {
  relay.endSession(client, 'peer_left');
};

handlers['mmo.ping'] = (relay, client) => {
  relay.send(client, 'mmo.pong', {});
};

handlers['mmo.result'] = (relay, client, msg) => {
  if (!client.ready) return;
  const id = cleanId(msg.session);
  const outcome = cleanOutcome(msg.outcome);
  if (!id || !outcome) return;

  /*
   * A fight the hub itself resolved has no use for a vote.
   *
   * mmo.result exists because neither peer in a relayed battle could be
   * believed about its own win, so two agreeing claims stood in for a witness.
   * Here there *is* a witness -- it did every roll -- and settleMediated pays
   * out from its verdict alone. A client's report about a mediated fight is
   * ignored rather than weighed: honest ones are redundant and dishonest ones
   * are the whole thing this path removes.
   *
   * Gated on the sim rather than on the record, because a record exists for
   * every battle session from the moment it opens. Until a ruleset and both
   * parties arrive, the two clients are still on the legacy lockstep path and
   * their vote is still the only account of it there is.
   */
  const mediated = relay.battles.get(id);
  if (mediated && mediated.sim) return;

  // A co-op battle files under its own paperwork: four players report one
  // battle rather than two.
  if (relay.coopMatches.has(id)) {
    relay.reportCoop(id, client, outcome);
    return;
  }

  const match = relay.matches.get(id);
  // No paperwork means the battle was never here, was scored already, or
  // finished longer ago than the grace period. All three are the same
  // answer -- nothing happens -- and none of them is worth a log line, since
  // a late report is a normal thing for a slow connection to produce.
  if (!match) return;
  if (client.id !== match.a && client.id !== match.b) return;
  // First answer stands: a client that could revise its report could keep
  // trying until it matched whatever its opponent said.
  if (match.reports.has(client.id)) return;

  match.reports.set(client.id, outcome);
  relay.settleMatch(id);
};

handlers['mmo.ranks'] = (relay, client) => {
  if (!client.ready) return;
  // Gated like chat: answering means sorting every rating this hub holds,
  // and the screen that asks is one a player can sit on.
  const now = relay.now();
  if (now - client.lastRanks < RANK_QUERY_GATE_MS) return;
  client.lastRanks = now;
  relay.send(client, 'mmo.ranking', { entries: relay.leaderboard() });
};

// A mid-fight learn may append one slot or change exactly one id. Same length
// with zero id changes is an idempotent retry. Anything else (two swaps, a
// shrink, a full rewrite) is a moveset editor, not a level-up.
function movesetDeltaOk(old, incoming) {
  const prevLen = Array.isArray(old) ? old.length : 0;
  const nextLen = incoming.length;
  if (nextLen === prevLen) {
    let changed = 0;
    for (let i = 0; i < nextLen; i += 1) {
      const prev = old[i];
      if (!prev || prev.id !== incoming[i].id) changed += 1;
    }
    return changed <= 1;
  }
  if (nextLen === prevLen + 1) {
    for (let i = 0; i < prevLen; i += 1) {
      const prev = old[i];
      if (!prev || prev.id !== incoming[i].id) return false;
    }
    return true;
  }
  return false;
}

/*
 * Gen 3's moveset apply. lib/battle3 keeps the battler apart from the party mon
 * (`fighter.b`, whose `moves` is the mon's list until Transform / Mimic lays an
 * overlay copy over it), and its rows carry num / target / priority / flags. So
 * the party list is always rewritten, and the active battler takes the new list
 * only when it is not wearing an overlay -- a Transform is left alone, as the
 * older sims leave a transformed mon alone. Twin of Hub.lua's
 * applyBattleMoveset3.
 */
function moveRow3(prev, nm) {
  const pick = (a, b) => (a !== undefined && a !== null ? a : b);
  if (prev && prev.id === nm.id) {
    return {
      id: prev.id,
      name: pick(prev.name, nm.name),
      num: pick(prev.num, nm.num),
      pp: prev.pp,
      maxPp: pick(prev.maxPp, nm.maxPp),
      power: prev.power,
      accuracy: prev.accuracy,
      type: pick(prev.type, nm.type),
      effect: prev.effect,
      chance: prev.chance,
      target: pick(prev.target, nm.target),
      priority: pick(prev.priority, nm.priority),
      flags: pick(prev.flags, nm.flags),
      extra: prev.extra,
    };
  }
  return {
    id: nm.id,
    name: nm.name,
    num: nm.num,
    pp: nm.pp,
    maxPp: pick(nm.maxPp, nm.pp),
    power: nm.power,
    accuracy: nm.accuracy,
    type: nm.type,
    effect: nm.effect,
    chance: nm.chance,
    target: nm.target,
    priority: nm.priority,
    flags: nm.flags,
    extra: nm.extra,
  };
}

function applyBattleMoveset3(fighter, payload) {
  const mon = fighter.mons[payload.mon];
  if (!mon) return false;
  const incoming = payload.moves;
  if (!Array.isArray(incoming) || incoming.length === 0) return false;
  const old = Array.isArray(mon.moves) ? mon.moves : [];
  if (!movesetDeltaOk(old, incoming)) return false;
  const next = incoming.map((nm, i) => moveRow3(old[i], nm));
  const b = fighter.b;
  const active = !!b && b.mon === mon;
  mon.moves = next;
  if (active && !b.overlay) b.moves = next;
  return true;
}

/*
 * The Gen 1 / Gen 2 move list a learn leaves on a live battler. Unchanged ids
 * keep the hub's PP and combat fields -- highCrit among them -- with only what
 * the hub's row never stated (a name, a max PP, a type, the K8 PP Ups and Gold
 * priority) filled from the client's; a new id takes the client's row whole.
 * highCrit is carried as the sims' copyMove spells it (a boolean): before
 * contract K8 this rebuild named only the nine core fields, so a learn silently
 * cost every move on the mon its high-crit flag. Twin of Hub.lua's nextMoves12.
 */
function nextMoves12(old, incoming) {
  const next = [];
  for (let i = 0; i < incoming.length; i += 1) {
    const nm = incoming[i];
    const prev = old[i];
    if (prev && prev.id === nm.id) {
      next.push({
        id: prev.id,
        name: prev.name != null ? prev.name : nm.name,
        pp: prev.pp,
        maxPp: prev.maxPp != null ? prev.maxPp : nm.maxPp,
        power: prev.power,
        accuracy: prev.accuracy,
        type: prev.type != null ? prev.type : nm.type,
        effect: prev.effect,
        chance: prev.chance,
        highCrit: prev.highCrit,
        ppUps: prev.ppUps != null ? prev.ppUps : nm.ppUps,
        priority: prev.priority != null ? prev.priority : nm.priority,
        // The referee's own note, never the wire's: the base PP its maximum is
        // a GetMaxPP over (Red's copyMove, lib/battle Effects.basePpOf), or the
        // base a Gold MIMIC / TRANSFORM / SKETCH copy came from (lib/battle2
        // Effects.basePp). Dropped, a level-up's re-send left a Red row whose
        // next 63-PP wrap (stepPp's borrow) kept the old maximum instead of
        // re-reading GetMaxPP over the moved PP Up bits.
        basePp: prev.basePp,
        extra: prev.extra,
      });
    } else {
      next.push({
        id: nm.id,
        name: nm.name,
        pp: nm.pp,
        maxPp: nm.maxPp,
        power: nm.power,
        accuracy: nm.accuracy,
        type: nm.type,
        effect: nm.effect,
        chance: nm.chance,
        highCrit: nm.highCrit === true,
        ppUps: nm.ppUps,
        priority: nm.priority,
        extra: nm.extra,
      });
    }
  }
  return next;
}

/*
 * Every id the same, in the same slots: nothing for the carts' LearnMove to
 * do. A level-up with no new move at that level still re-sends the list the
 * client already had (K9), and LearnMove runs only for a new move (pokered
 * LearnMoveFromLevelUp, pokecrystal LearnLevelMoves). Twin of Hub.lua's
 * sameIds12.
 */
function sameIds12(old, incoming) {
  if (old.length !== incoming.length) return false;
  for (let i = 0; i < incoming.length; i += 1) {
    const prev = old[i];
    if (!prev || prev.id !== incoming[i].id) return false;
  }
  return true;
}

/*
 * The party's own move list beneath a live battler's MIMIC: `base` (the battle
 * list, or the one put aside at a Transform) with every slot a MIMIC wrote
 * while the monster was itself given back the row it held (`mon.preMimic`,
 * keyed by the 1-based slot -- lib/battle Effects' MIMIC_EFFECT keeps it and
 * `restoreMoves` gives it back). The party's MIMIC PP is the cart's: on Red
 * the slot's (DecrementPP writes both while not TRANSFORMed), on Gold the
 * saved row's (CheckMimicUsed stops the party spend). No saved rows: `base`
 * itself. Twin of Hub.lua's partyMoves12, which carries the carts' reasons.
 */
function partyMoves12(generation, base, mimic) {
  if (!mimic || typeof mimic !== 'object') return base;
  return base.map((row, i) => {
    const own = mimic[i + 1];
    if (!own || typeof own !== 'object') return row;
    const back = { ...own };
    if (generation === 1 && row.pp != null) back.pp = row.pp;
    return back;
  });
}

/*
 * Where a Gen 1 / Gen 2 learn lands on a live battler, and whether it did.
 * Twin of learnTo in src/Hub.lua, which carries the carts' reasons: the learn
 * is judged against the PARTY list -- the one put aside at Transform
 * (`mon.preTransform.moves`) when transformed, with a MIMIC's slots given back
 * their own rows (partyMoves12) -- never the battle list laid over it, and is
 * written there (a Mimic'd slot's saved row folded in). The battle struct is
 * the cart's LearnMove, which runs only for a new move (sameIds12): Red copies
 * the party list over it whatever the Transform (pokered LearnMove has no
 * TRANSFORMED check), Gold only when not transformed (pokecrystal's does) -- a
 * MIMIC's copy is gone either way. A transformed battler with no list put
 * aside is left alone, as before.
 */
function learnTo(generation, mon, incoming) {
  if (!Array.isArray(incoming) || incoming.length === 0) return false;
  let saved = null;
  if (mon.transformed) {
    saved = mon.preTransform;
    if (!saved || typeof saved !== 'object') return false;
  }
  const list = saved ? saved.moves : mon.moves;
  const base = Array.isArray(list) ? list : [];
  const mimic = mon.preMimic && typeof mon.preMimic === 'object' ? mon.preMimic : null;
  const party = partyMoves12(generation, base, mimic);
  if (!movesetDeltaOk(party, incoming)) return false;
  const learnt = !sameIds12(party, incoming);
  if (saved) {
    saved.moves = nextMoves12(party, incoming);
    if (mimic) mon.preMimic = null;
    if (generation === 1 && learnt) mon.moves = nextMoves12(party, incoming);
    return true;
  }
  // Itself, the battle list is the party list but for a MIMIC's slots: with
  // none, the re-send rewrites it as it always did; with one, only a learn
  // replaces it.
  if (learnt || !mimic) {
    mon.moves = nextMoves12(party, incoming);
    if (mimic) mon.preMimic = null;
  }
  return true;
}

// --------------------------------------------------------------------- relay

class Relay {
  constructor(options) {
    const opts = options || {};
    const cap = Math.floor(Number(opts.maxPlayers));
    // Clamping to the protocol's bounds is lib/config.js's job -- it is the
    // thing that reads a host's file. This only refuses to run on a value
    // that is not a number at all.
    this.maxPlayers = Number.isFinite(cap) ? cap : DEFAULT_PLAYERS;
    this.chatIntervalMs = Number.isFinite(Number(opts.chatIntervalMs))
      ? Number(opts.chatIntervalMs) : 500;
    this.protocol = Number.isFinite(Number(opts.protocol))
      ? Number(opts.protocol) : PROTOCOL;
    // PROTOCOL 20 generation lock, 1, 2 or 3 (3 from PROTOCOL 30: FireRed,
    // LeafGreen and Emerald share one Gen 3 hub). Default 1 when omitted so
    // existing Gen 1 deploys keep working; Gen 2 and Gen 3 hubs MUST set it
    // (CLI / config -- twin of src/Hub.lua opts.generation). cleanInt rather
    // than cleanGeneration: this is the operator's number, already checked
    // by lib/config.js, not a stranger's hello.
    {
      const gen = cleanInt(opts.generation, 1, GENERATION_MAX);
      this.generation = gen == null ? 1 : gen;
    }
    // Wave 2 T2d: mediated-battle twin at construction. Gen1 keeps lib/battle;
    // Gen2 never instantiates Gen1 Turn for refereeing. Gen 3 referees on
    // lib/battle3, whose bag catalog is Items.bagEffect keyed by numeric pret
    // item id -- lib/sanitize's effectsFor(3) puts it behind the one
    // `itemEffect` the bag paths below call, the same adapter an upload is
    // proved against, so the proof and the spend read one table (twin of
    // src/Hub.lua's battleSimFor).
    {
      let battle;
      if (this.generation === 3) battle = require('./battle3');
      else if (this.generation === 2) battle = require('./battle2');
      else battle = require('./battle');
      this.Turn = battle.Turn;
      this.Effects = this.generation === 3 ? effectsFor(3) : battle.Effects;
    }
    this.auth = opts.auth || null;
    /*
     * The hub's message of the day, as the operator typed it. Held raw and
     * cleaned at admit-time on purpose: lib/server.js reassigns this field
     * when the config is re-read on SIGHUP, and a value folded into a
     * pre-built welcome payload here would go on greeting players with the
     * message the hub started with until somebody restarted it. Empty means
     * there is nothing to say, and the welcome then carries no field at all.
     */
    this.motd = typeof opts.motd === 'string' ? opts.motd : '';
    this.log = opts.log || createLog();
    this.now = typeof opts.now === 'function' ? opts.now : Date.now;
    // LOVE e2e on a dedicated hub cannot peek fighter.bag. When set, the
    // referee writes NPC-bag *shape* here after shareNpcBags (shared / empty
    // / gym-seed / heal count) so the driver can assert one kit, not two gym
    // copies. Item ids stay off the disk: those stacks are a client claim
    // from the player's loaded game, held for this fight only. This hub
    // holds no ROM inventory table (legal floor). Absent in every normal
    // deploy.
    this.dumpNpcBagsPath = typeof opts.dumpNpcBags === 'string'
      && opts.dumpNpcBags !== '' ? opts.dumpNpcBags : null;

    /** id -> client */
    this.clients = new Map();
    /** sessionId -> { a, b, kind } */
    this.sessions = new Map();
    /** partyId -> [memberId, ...] */
    this.parties = new Map();
    /*
     * Ranked PVP. The board is what a rating *is* -- the hub owns it,
     * because a client that owned its own score would simply write itself a
     * better one -- and `matches` is the paperwork for one battle: who was
     * in it, and what each side has said about how it ended. A caller may
     * hand over a board it loaded from disk; lib/server.js does, and passes
     * onRankChange so the file follows the ratings.
     */
    this.board = opts.board || new Board();
    this.onRankChange = typeof opts.onRankChange === 'function'
      ? opts.onRankChange : null;
    /*
     * One settled battle, told once. Separate from onRankChange because it
     * answers a different question: onRankChange says "the board moved, write
     * it out" and fires for claims too, while this fires only for a battle
     * that actually scored and carries the whole result -- who fought, what
     * it cost, when it started. A hub that keeps no history simply passes
     * nothing and the record is never built.
     */
    this.onMatchSettled = typeof opts.onMatchSettled === 'function'
      ? opts.onMatchSettled : null;
    /*
     * The same arrangement one step out: whoever owns the files is told that
     * *who is here* changed, and decides for itself what that is worth.
     * lib/server.js passes this and writes the operator snapshot from
     * roster(); an embedded hub passes nothing and the roster stays in RAM.
     */
    this.onRosterChange = typeof opts.onRosterChange === 'function'
      ? opts.onRosterChange : null;
    /** sessionId -> { a, b, aName, bName, reports, endedAt } */
    this.matches = new Map();

    this.nextId = 1;
    this.nextSession = 1;
    this.nextParty = 1;
    // The four-way PARTY BATTLE asks in flight: id -> { asker, sideA, sideB,
    // everyone, answers, needed, startedAt }. Kept on the relay rather than on
    // the asker because three other clients are holding a box for each one,
    // and a state four connections can invalidate belongs to the thing that
    // outlives all four.
    this.coopAsks = new Map();
    // id -> [clientId]: who mmo.coop_relay fans out to. Separate from coopAsks
    // because it starts where an ask *ends*, and outlives it.
    this.coopBattles = new Map();
    // Paperwork for a party-vs-party co-op battle: four reports rather than
    // two, so it is kept apart from `matches` instead of folded in.
    this.coopMatches = new Map();
    /*
     * The fights this hub is *running*: id -> the record openMediatedBattle
     * builds. Keyed by the id the fight was already known under -- a session id
     * for a 1v1, a co-op group id for a 2v2 -- rather than by an id of its own,
     * because every message about a battle already carries one of those and a
     * second numbering would be a mapping to keep in step for no gain.
     *
     * A record exists from the moment the fight is agreed and holds nothing but
     * a roster until the ruleset and the parties arrive; `sim` is what says the
     * hub has taken it over, and it is the flag every hard cut in this file is
     * gated on.
     */
    this.battles = new Map();
    /*
     * Friend traffic this hub is holding for somebody who is not here:
     * nameKey -> [{ kind, name, accept, at }], oldest first.
     *
     * Keyed by *name* and not by connection, which is the whole reason it
     * exists: an ask whose target logs out before answering has to be asked
     * again when they come back, and there is no connection left to hang it
     * on. Mirrors src/Hub.lua's friendHolds.
     */
    this.friendHolds = new Map();
    this.friendHeld = 0;
    this.nextCoopAsk = 1;
    this.players = 0;
  }

  // ------- friends
  //
  // What the handlers above call. See their header for the security model and
  // for why the lists themselves are not here.

  /*
   * Whoever is connected under this name right now, or null.
   *
   * First match wins, and the client table's iteration order decides which --
   * which is fine, and is why nothing is *drawn* from it: two players wearing
   * one unclaimed name is a real state, and either is an equally correct
   * answer to "deliver this now rather than holding it". A wrong guess costs a
   * misdelivered box, never a friendship: the receiving client answers under
   * its own name, and the answer is matched back against the hold by name.
   */
  byName(key) {
    if (!key) return null;
    for (const client of this.clients.values()) {
      if (client.ready && nameKey(client.name) === key) return client;
    }
    return null;
  }

  /*
   * Drop everything held longer than FRIEND_HOLD_MS.
   *
   * Lazy, run when something is added rather than on a timer: the table is
   * empty on nearly every hub, and a sweep nobody needs is work done for an
   * answer that has not changed.
   */
  sweepFriendHolds() {
    const now = this.now();
    for (const [key, holds] of this.friendHolds) {
      const kept = holds.filter((hold) => now - hold.at <= FRIEND_HOLD_MS);
      this.friendHeld -= holds.length - kept.length;
      if (kept.length) this.friendHolds.set(key, kept);
      else this.friendHolds.delete(key);
    }
  }

  /*
   * Hold one notification for a name, replacing whatever it supersedes.
   *
   * One entry per (kind, sender), because all three kinds are idempotent:
   * asking twice is one ask, and a second answer to a question already
   * answered is not a thing that exists. Without that, one button held down
   * would stack a player's inbox with the same box -- the caps would bound it,
   * but they would still be answering one question eight times.
   *
   * Refused rather than trimmed at the global cap: dropping somebody else's
   * held ask to make room for this one would let a flood erase the one
   * notification that mattered. Per name it is the oldest that goes, which is
   * the other way round on purpose -- eight unanswered asks in one inbox is
   * one player ignoring eight people, and the newest is the one still worth
   * asking.
   */
  holdFriend(key, hold) {
    if (!key) return false;
    this.sweepFriendHolds();
    let holds = this.friendHolds.get(key);
    if (!holds) {
      if (this.friendHeld >= FRIEND_HOLD_MAX) return false;
      holds = [];
      this.friendHolds.set(key, holds);
    }

    const fromKey = nameKey(hold.name);
    const already = holds.findIndex(
      (held) => held.kind === hold.kind && nameKey(held.name) === fromKey);
    if (already >= 0) {
      holds.splice(already, 1);
      this.friendHeld -= 1;
    }
    if (holds.length >= FRIEND_HOLD_PER_NAME) {
      holds.shift();
      this.friendHeld -= 1;
    }
    if (this.friendHeld >= FRIEND_HOLD_MAX) {
      if (!holds.length) this.friendHolds.delete(key);
      return false;
    }

    holds.push(Object.assign({}, hold, { at: this.now() }));
    this.friendHeld += 1;
    return true;
  }

  /*
   * Take one held notification off a name's list, and say whether there was
   * one.
   *
   * This is the check that makes an answer safe to forward: only the player an
   * ask was actually addressed to is holding it, so a client answering a
   * question nobody asked it finds nothing here and is dropped.
   */
  takeFriendHold(key, kind, fromKey) {
    const holds = key ? this.friendHolds.get(key) : null;
    if (!holds) return null;
    const index = holds.findIndex(
      (held) => held.kind === kind && nameKey(held.name) === fromKey);
    if (index < 0) return null;
    const [held] = holds.splice(index, 1);
    this.friendHeld -= 1;
    if (!holds.length) this.friendHolds.delete(key);
    return held;
  }

  /** Send one notification now, or hold it until that name is next seen. */
  deliverFriend(key, kind, type, payload, hold) {
    const target = this.byName(key);
    if (target) {
      this.send(target, type, payload);
      // An ask stays held even when it was delivered: the player it reached
      // may close the game without answering, and "asked once, into a session
      // that ended" is exactly the case this table exists for. Everything else
      // is spent on delivery.
      if (kind !== 'ask') return true;
    }
    return this.holdFriend(key, hold);
  }

  /*
   * Everything this hub has been keeping for the player who just walked in.
   *
   * Called from admit(), after the welcome and the join broadcast: a box needs
   * a client that already knows who it is and which list it is answering from,
   * and an ask arriving ahead of the welcome would reach one with no friends
   * list open (src/Friends.lua's onAsk refuses it).
   *
   * Asks are re-delivered and *kept*; answers and removals are spent. That
   * asymmetry is the feature: an ask is outstanding until it is answered, so a
   * player who logs out mid-prompt is asked again next time, whereas an answer
   * is news that has now been delivered.
   */
  flushFriendHolds(client) {
    const key = nameKey(client.name);
    if (!key || !this.friendHolds.has(key)) return 0;
    this.sweepFriendHolds();
    const holds = this.friendHolds.get(key);
    if (!holds) return 0;

    const kept = [];
    for (const hold of holds) {
      if (hold.kind === 'ask') {
        // No `from` id: the asker may not be here, and inventing one would
        // give the receiving client an id to answer to that means somebody
        // else's connection. The name is what an answer travels by anyway.
        const asker = this.byName(nameKey(hold.name));
        this.send(client, 'mmo.friend_ask',
          { from: asker ? asker.id : undefined, name: hold.name });
        kept.push(hold);
      } else if (hold.kind === 'answer') {
        this.send(client, 'mmo.friend_answer',
          { name: hold.name, accept: hold.accept === true });
        this.friendHeld -= 1;
      } else {
        this.send(client, 'mmo.friend_remove', { name: hold.name });
        this.friendHeld -= 1;
      }
    }
    if (kept.length) this.friendHolds.set(key, kept);
    else this.friendHolds.delete(key);
    return holds.length;
  }

  // ------- roster

  // Full means no room for another *player*. A connection that has not said
  // hello is not a player and must not be able to hold a seat; how many of
  // those are tolerated at once is lib/limits.js's question, not this one.
  get playerCount() { return this.players; }

  get pendingCount() { return this.clients.size - this.players; }

  isFull() { return this.players >= this.maxPlayers; }

  has(id) { return this.get(id) != null; }

  get(id) {
    return this.clients.get(id)
      || (this.byEphemeral && this.byEphemeral.get(id))
      || null;
  }

  clientIds() { return Array.from(this.clients.keys()); }

  // Via get(), not clients.get(): after PROTOCOL 16 rekey the socket layer
  // still holds the ephemeral accept-id, and that id lives only in
  // byEphemeral. Looking in clients alone left every admitted player
  // looking ungreeted, so limits.sweep killed them with handshake_timeout
  // ten seconds later -- exactly the Node-hub LOVE mass-drop.
  greeted(id) {
    const client = this.get(id);
    return Boolean(client && client.ready);
  }

  /*
   * Who is on this hub, for somebody who is not in the game.
   *
   * The operator's view, not a player's: no client ids, no session or party
   * ids, no addresses, no token material. busy and party are the same
   * booleans presenceOf publishes and for the same reason -- the answer an
   * onlooker needs is "can this player be asked for a battle", never who
   * they are travelling with -- and a snapshot written to a file that
   * outlives the process is the last place an id worth guessing should
   * appear. Only ready clients: a socket that has not said hello is not a
   * player and is on nobody's roster, here least of all.
   */
  roster() {
    const out = [];
    for (const client of this.clients.values()) {
      if (!client.ready) continue;
      out.push({
        name: client.name,
        sprite: client.sprite,
        map: client.map,
        x: client.x,
        y: client.y,
        busy: busyNow(client, this),
        party: Boolean(client.partyId),
        points: client.points,
        ranked: Boolean(client.ranked),
        // Operator surfaces may carry this -- status.json, `who`, the
        // `players --json` projection -- because they are already the view
        // for somebody outside the game. Whether any of them draws it is
        // their question; carrying it here is enough. Always a boolean, so a
        // row never has to be read as "absent means no".
        admin: Boolean(client.admin),
      });
    }
    return out;
  }

  /*
   * Somebody joined, left, sat down to a battle, teamed up, or was scored --
   * anything roster() would answer differently now. Told the same way a rank
   * change is (see noteRankChange): the hub is already correct in memory, so
   * a listener that throws is a full disk and not a lost player.
   *
   * Deliberately *not* fired for every step. A snapshot of where everyone is
   * standing is a list of places, and the writer behind this hook debounces
   * anyway -- but marking it dirty eight times a second while four people
   * walk around would turn an idle hub into a file the disk never stops
   * being asked about, for a value that did not change.
   */
  noteRosterChange() {
    if (!this.onRosterChange) return;
    try {
      this.onRosterChange();
    } catch (err) {
      this.log.warn(`could not record a roster change: ${safe(err.message)}`);
    }
  }

  /*
   * Is somebody else on this hub connected under this playerId right now?
   * Duplicate live connections with the same id are refused at admit.
   */
  idInUse(client, playerId) {
    const key = keyOf(playerId);
    if (!key) return false;
    for (const other of this.clients.values()) {
      if (other.id === client.id || !other.ready) continue;
      if (keyOf(other.id) === key) return true;
    }
    return false;
  }

  /*
   * Replace the ephemeral connection id with the persistent playerId. Every
   * reference the hub may already hold is rewritten so sessions and fights
   * stay coherent after admit.
   */
  rekeyClient(client, playerId) {
    const oldId = client.id;
    if (oldId === playerId) return;
    this.clients.delete(oldId);
    client.ephemeralId = oldId;
    client.id = playerId;
    this.clients.set(playerId, client);
    if (!this.byEphemeral) this.byEphemeral = new Map();
    this.byEphemeral.set(oldId, client);

    for (const other of this.clients.values()) {
      if (other === client) continue;
      if (other.pendingTo === oldId) other.pendingTo = playerId;
      if (other.partyPendingTo === oldId) other.partyPendingTo = playerId;
    }
    for (const session of this.sessions.values()) {
      if (session.a === oldId) session.a = playerId;
      if (session.b === oldId) session.b = playerId;
    }
    for (const match of this.matches.values()) {
      if (match.a === oldId) match.a = playerId;
      if (match.b === oldId) match.b = playerId;
    }
    for (const record of this.battles.values()) {
      record.memberIds = record.memberIds.map((id) => (id === oldId ? playerId : id));
      record.sides.a = record.sides.a.map((id) => (id === oldId ? playerId : id));
      record.sides.b = record.sides.b.map((id) => (id === oldId ? playerId : id));
      if (record.hostId === oldId) record.hostId = playerId;
    }
    for (const coop of this.coopMatches.values()) {
      coop.everyone = coop.everyone.map((id) => (id === oldId ? playerId : id));
      if (coop.reports.has(oldId)) {
        coop.reports.set(playerId, coop.reports.get(oldId));
        coop.reports.delete(oldId);
      }
      for (const side of ['a', 'b']) {
        coop[side] = coop[side].map((member) => {
          if (member.id === oldId) return Object.assign({}, member, { id: playerId });
          return member;
        });
      }
    }
  }

  /*
   * A player reconnected with the same playerId while a mediated fight is
   * still inside reconnect grace. Reattach them so choices and events flow
   * again without opening a second record.
   */
  reattachBattle(client) {
    for (const record of this.battles.values()) {
      if (!record.sim || record.settled) continue;
      if (!record.memberIds.includes(client.id)) continue;
      if (record.sim.reconnect(client.id)) {
        client.battleId = record.id;
        this.flushBattle(record);
        return true;
      }
    }
    return false;
  }

  // ------- connection lifecycle

  // A peer that got this far has a socket (or a loopback) but has not said
  // hello, so it is not a player and appears on nobody's roster.
  accept(peer) {
    const client = {
      id: String(this.nextId++),
      peer,
      address: (peer && peer.remoteAddress) || 'unknown',
      ready: false,
      name: null,
      sprite: defaultSpriteFor(this.generation),
      profile: null,
      map: null, x: null, y: null, facing: 'down',
      // nobody arrives mid-stride: the first mmo.move says otherwise or it
      // stays false
      fast: false,
      // What the client last said about its own availability: a fight on its
      // screen, an invite it is already holding. Nobody arrives mid-battle
      // either, and a client that never reports it stays askable -- which is
      // exactly the behaviour every build before this one had.
      busy: false,
      sessionId: null,
      pendingTo: null,
      // ...and what it asked for, so two asks that crossed can be told from a
      // trade crossing a battle (see the mmo.request handler).
      pendingKind: null,
      partyId: null,
      partyPendingTo: null,
      // The mediated fight this connection is in, if any. Holds a session id
      // for a 1v1 and a co-op group id for a 2v2 -- see `battles`.
      battleId: null,
      // -Infinity, not 0: an injected clock that starts at zero would
      // otherwise gate the very first message a player ever sends.
      lastChat: -Infinity,
      // gated on the chat interval too: it is prose on a partner's screen
      lastPartyEvent: -Infinity,
      lastRanks: -Infinity,
      // last mid-session character change
      lastSprite: -Infinity,
      // gated on the chat interval too: a friend ask is a modal on somebody
      // else's screen, so it is rationed like the other things that are
      lastFriendAsk: -Infinity,
      points: RANK_START,
      // until hello says otherwise, nobody is scored: `ranked` is always true
      // once admitted under PROTOCOL 16
      ranked: false,
      hello: null,
      nonce: null,
      credentialId: null,
      // Nobody is an operator until a credential says so in mmo.auth. A hub
      // with auth off never sets this, which is the whole answer for an
      // unauthenticated hub: no credential, no admin.
      admin: false,
    };
    this.clients.set(client.id, client);
    this.log.debug(`accepted ${client.id} from ${safe(client.address)}`);
    return client.id;
  }

  // Mark ready, publish the presence captured at hello, and tell everyone.
  // Reached from hello directly when the hub is open, or from a passing
  // mmo.auth when it is not.
  //
  // **The seat is charged here, so the cap is checked here.** hello's own
  // isFull() check is a courtesy -- it turns someone away before a nonce is
  // spent on them -- but on a hub that challenges, an arbitrary number of
  // peers can pass that check while there is still room and only become
  // players later, when they answer. Every one of them arrives through this
  // method, so this is the one gate that cannot be walked around, and a
  // caller that has already checked simply never sees this branch.
  admit(client) {
    if (this.isFull()) {
      return this.refuse(client,
        `This hub is full (${this.maxPlayers} players).`);
    }

    const hello = client.hello || {};
    const playerId = hello.playerId;
    if (!playerId || !keyOf(playerId)) {
      return this.refuse(client, "That player id can't be used here.");
    }
    if (this.idInUse(client, playerId)) {
      return this.refuse(client, "You're already connected.");
    }

    client.name = hello.name;
    client.sprite = hello.sprite || defaultSpriteFor(this.generation);
    client.version = hello.version || null;
    client.profile = hello.profile || null;
    client.map = hello.map === undefined ? null : hello.map;
    client.x = hello.x === undefined ? null : hello.x;
    client.y = hello.y === undefined ? null : hello.y;
    client.facing = hello.facing || 'down';
    client.hello = null;
    client.nonce = null;

    this.rekeyClient(client, playerId);
    client.ready = true;
    client.ranked = true;

    this.board.seen(client.id, client.name, client.sprite);
    client.points = this.board.points(client.id);
    this.reattachBattle(client);
    this.players += 1;

    const players = [];
    for (const other of this.clients.values()) {
      if (other.ready && other.id !== client.id) players.push(presenceOf(other, this));
    }
    const motd = cleanText(this.motd, MOTD_MAX);

    this.send(client, 'mmo.welcome', {
      id: client.id,
      players,
      points: client.points,
      ranked: client.ranked,
      motd: motd || undefined,
      admin: client.admin || undefined,
    });
    this.broadcast('mmo.join', { player: presenceOf(client, this) }, client.id);
    this.log.info(`+ ${safe(client.name)} (${client.id}) -- ` +
      `${this.players} online`);
    // Anything this hub has been holding for the name they walked in under: a
    // friend ask nobody was here to answer, an answer to one of theirs, a
    // friendship somebody ended while they were away. After the welcome,
    // because a box needs a client that knows who it is; after the broadcast,
    // so nothing sits between the arrival and the rest of the game hearing it.
    this.flushFriendHolds(client);
    this.noteRosterChange();
  }

  drop(id) {
    const client = this.get(id);
    if (!client) return false;
    this.endSession(client, 'peer_left');
    // Before endParty, deliberately: clearCoopOffer finds the partner *through*
    // the party, so withdrawing afterwards would withdraw into nothing and
    // leave the partner holding an offer from somebody who has left the game.
    this.clearCoopOffer(client, 'gone');
    this.clearCoopAsks(client, 'gone');
    /*
     * A fight the hub is running does not end because one of its players
     * vanished: it pauses, on the reconnect grace, and forfeits when that runs
     * out. leaveBattle answers true only in that case, and only then is the
     * group left standing -- everything else (a fight still collecting parties,
     * a co-op group on the legacy path) closes exactly as it always did, so the
     * three players left are never relaying into an id that includes somebody
     * who is not there.
     */
    const fighting = this.leaveBattle(client);
    if (client.coopBattleId && !fighting) this.closeCoopBattle(client.coopBattleId);
    // A party outlives a trade but not a connection: leaveParty keeps a
    // remainder of 2+ and only dissolves when fewer than two would remain.
    // The leaver is still in the table so presence goes out without them.
    this.leaveParty(client, 'peer_left');
    const playerId = client.id;
    this.clients.delete(playerId);
    if (client.ephemeralId && this.byEphemeral) {
      this.byEphemeral.delete(client.ephemeralId);
    }
    if (client.ready) this.players -= 1;
    // an outstanding request pointed at a player who just left would leave
    // the asker waiting forever for an answer nobody can give
    for (const other of this.clients.values()) {
      if (other.pendingTo === playerId) {
        other.pendingTo = null;
        other.pendingKind = null;
      }
      if (other.partyPendingTo === playerId) other.partyPendingTo = null;
    }
    if (client.ready) {
      this.broadcast('mmo.part', { id: playerId }, playerId);
      this.log.info(`- ${safe(client.name)} (${playerId}) -- ${this.players} online`);
      this.noteRosterChange();
    }
    return true;
  }

  // Tell everyone it is over, then forget them. There is no host migration,
  // so the honest thing is to say so rather than leave clients talking to a
  // dead listener.
  shutdown(message) {
    const text = message || 'The hub is shutting down.';
    for (const client of this.clients.values()) {
      this.send(client, 'mmo.error', { message: text });
      this.close(client);
    }
    this.clients.clear();
    this.sessions.clear();
    this.parties.clear();
    // A fight in progress does not survive the process that was refereeing it.
    this.battles.clear();
    this.players = 0;
    // The board survives a shutdown -- it is the hub's record, not the
    // connection's, and it is what lib/server.js writes to disk. The
    // half-reported matches do not: their sessions are gone.
    this.matches.clear();
  }

  // ------- parties
  //
  // Membership lives here and only here. A client is told the whole list
  // whenever it changes, which is what stops a client and the hub disagreeing
  // about who is in a party -- there is no delta to miss. Mirrors
  // src/Hub.lua's own party section message for message.

  partyMembers(partyId) {
    const out = [];
    for (const id of this.parties.get(partyId) || []) {
      const member = this.clients.get(id);
      if (member && member.ready) out.push(member);
    }
    return out;
  }

  // Create a brand-new 2-person party. A third joins via joinParty, not here.
  startParty(a, b) {
    const id = String(this.nextParty++);
    this.parties.set(id, [a.id, b.id]);
    a.partyId = id;
    b.partyId = id;
    // Neither of them can be waiting on another answer now, and an invite
    // left armed would be answered by a player who is no longer free.
    a.partyPendingTo = null;
    b.partyPendingTo = null;

    const members = [
      { id: a.id, name: a.name },
      { id: b.id, name: b.name },
    ];
    this.send(a, 'mmo.party', { id, members });
    this.send(b, 'mmo.party', { id, members });

    // ...and everyone else learns these two are spoken for, so the INVITE row
    // stops being offered against them. Same shape as startSession: presence
    // changed, so presence goes out.
    this.broadcast('mmo.move', presenceOf(a, this), a.id);
    this.broadcast('mmo.move', presenceOf(b, this), b.id);
    this.noteRosterChange();
    this.log.info(`party ${id}: ${safe(a.name)} + ${safe(b.name)}`);
  }

  // Append an unattached player to an existing party that still has room.
  // Every member (including the newbie) is handed the FULL new list -- there
  // is no delta to miss -- and presence goes out so INVITE rows update.
  joinParty(partyId, newbie) {
    if (!partyId || !newbie || newbie.partyId) return false;
    const ids = this.parties.get(partyId);
    if (!ids) return false;
    if (ids.length >= PARTY_MAX) return false;
    if (this.partyMembers(partyId).length >= PARTY_MAX) return false;

    ids.push(newbie.id);
    newbie.partyId = partyId;
    newbie.partyPendingTo = null;

    const members = this.partyMembers(partyId)
      .map((m) => ({ id: m.id, name: m.name }));
    for (const member of this.partyMembers(partyId)) {
      this.send(member, 'mmo.party', { id: partyId, members });
    }
    this.broadcast('mmo.move', presenceOf(newbie, this), newbie.id);
    this.noteRosterChange();
    this.log.info(`party ${partyId}: + ${safe(newbie.name)}`);
    return true;
  }

  // One member leaves. When two or more ready members remain, the party id
  // stays and only the leaver is told party_end; when fewer than two would
  // remain, dissolve via endParty (a party of one is not a party).
  leaveParty(client, reason) {
    const id = client.partyId;
    if (!id) return;
    // Remainder leave is still a lost seat on any in-flight PARTY BATTLE ask.
    // (Harmless when drop already cleared asks before calling leaveParty.)
    this.clearCoopAsks(client, 'gone');
    const memberIds = this.parties.get(id) || [];
    let remaining = 0;
    for (const memberId of memberIds) {
      if (memberId === client.id) continue;
      const other = this.clients.get(memberId);
      if (other && other.ready && other.partyId === id) remaining += 1;
    }
    if (remaining < 2) {
      return this.endParty(client, reason);
    }

    // Remainder stays: clear this client's offer while the party still exists
    // so partnersOf can still find the others to tell.
    this.clearCoopOffer(client, 'gone');
    const kept = memberIds.filter((memberId) => memberId !== client.id);
    this.parties.set(id, kept);
    client.partyId = null;
    client.partyPendingTo = null;

    const members = this.partyMembers(id)
      .map((m) => ({ id: m.id, name: m.name }));
    for (const member of this.partyMembers(id)) {
      this.send(member, 'mmo.party', { id, members });
    }
    // Remaining members are NOT sent party_end -- only the updated roster.
    if (this.clients.has(client.id)) {
      this.send(client, 'mmo.party_end', { reason: 'left' });
      this.broadcast('mmo.move', presenceOf(client, this), client.id);
    }
    this.noteRosterChange();
  }

  // Dissolve the whole party. leaveParty calls this when fewer than two
  // ready members would remain; a "party" of one that still showed a members
  // list and a chat scope with nowhere to send would be worse than none.
  endParty(client, reason) {
    const id = client.partyId;
    if (!id) return;
    // All offers go with the party, and while it still exists: an offer is
    // only ever shown to a party member, so one that outlived its party would
    // be a box nothing left alive could take down.
    this.clearCoopOffer(client, 'gone');
    for (const member of this.partyMembers(id)) {
      if (member.id !== client.id) this.clearCoopOffer(member, 'gone');
    }
    const memberIds = this.parties.get(id) || [];
    this.parties.delete(id);
    client.partyId = null;

    for (const memberId of memberIds) {
      const other = this.clients.get(memberId);
      if (other && other.id !== client.id && other.partyId === id) {
        other.partyId = null;
        this.send(other, 'mmo.party_end', { reason });
        this.broadcast('mmo.move', presenceOf(other, this), other.id);
      }
    }
    // The leaver is told too, so a client whose party ended because the hub
    // said so still converges. Guarded the way endSession guards its own: on
    // a drop there is nothing left to tell.
    if (this.clients.has(client.id)) {
      this.send(client, 'mmo.party_end', { reason: 'left' });
      this.broadcast('mmo.move', presenceOf(client, this), client.id);
    }
    this.noteRosterChange();
  }

  // ------- co-op battles

  // The first other member of this client's party, or null. Kept for
  // 2-person offer paths that name a single partner; prefer partnersOf when
  // a 3-person party must hear about a wait or a withdrawn offer.
  partnerOf(client) {
    if (!client.partyId) return null;
    for (const member of this.partyMembers(client.partyId)) {
      if (member.id !== client.id) return member;
    }
    return null;
  }

  // Every other ready member of this client's party (0..PARTY_MAX-1).
  partnersOf(client) {
    const out = [];
    if (!client || !client.partyId) return out;
    for (const member of this.partyMembers(client.partyId)) {
      if (member.id !== client.id) out.push(member);
    }
    return out;
  }

  // Drop this client's standing offer and tell every other member who was
  // being shown it. A 3-person party waiting at a trainer has told both
  // partners, so both must hear the end -- partnerOf alone would leave one
  // holding a box for a fight that is no longer on offer.
  //
  // Four callers -- withdrawing, being taken up on, the party dissolving, the
  // connection dropping -- because all four otherwise leave the partners
  // holding a box for a fight that is no longer on offer, and a box that can
  // only be answered into nothing is what this message exists to prevent.
  clearCoopOffer(client, reason) {
    if (!client || !client.coopOffer) return false;
    client.coopOffer = null;
    for (const partner of this.partnersOf(client)) {
      this.send(partner, 'mmo.coop_offer_end', { reason: reason || 'left' });
    }
    return true;
  }

  // Every ask this client is part of is void. A four-way short a player cannot
  // complete and must not be left to time out: the other three are looking at
  // a box right now, and coopAskId is what stops them being asked anything
  // else in the meantime.
  clearCoopAsks(client, reason) {
    const doomed = [];
    for (const [id, ask] of this.coopAsks) {
      if (ask.everyone.includes(client.id)) doomed.push(id);
    }
    for (const id of doomed) {
      this.endCoopAsk(id, client.name, reason || 'gone');
    }
  }

  // Asks nobody finished answering. Every one of them is holding three
  // players' coopAskId, which is what stops them being asked anything else --
  // so an ask that never resolved would lock all four out of the feature for
  // as long as the hub ran.
  sweepCoopAsks() {
    const now = this.now();
    const cold = [];
    for (const [id, ask] of this.coopAsks) {
      if (now - (ask.startedAt || 0) > COOP_ASK_TIMEOUT_MS) cold.push(id);
    }
    for (const id of cold) this.endCoopAsk(id, null, 'timeout');

    // Offers nobody came to, on the clock the partner's client already uses.
    const lapsed = [];
    for (const client of this.clients.values()) {
      const offer = client.coopOffer;
      if (offer && now - (offer.startedAt || 0) > COOP_OFFER_TIMEOUT_MS) {
        lapsed.push(client);
      }
    }
    for (const client of lapsed) this.clearCoopOffer(client, 'timeout');

    // Co-op battles nobody finished reporting, on the same grace the 1v1
    // paperwork gets and for the same reason.
    for (const [id, match] of this.coopMatches) {
      if (now - (match.startedAt || 0) > RANK_REPORT_GRACE_MS) {
        this.coopMatches.delete(id);
      }
    }
  }

  /*
   * Open a co-op battle's fan-out group. One id however the battle was agreed,
   * so mmo.coop_relay has one routing rule rather than two to keep in step.
   *
   * `plan` is what the mediated record is built from -- the mode, who the
   * authority is, and which side each member is on. It is passed by the caller
   * rather than worked out here because only the caller knows: the four-way
   * knows its two parties from the ask it just settled, and the pair knows
   * which of them walked up to the trainer. When it is absent the shape is
   * inferred, and openMediatedBattle says how.
   */
  openCoopBattle(id, memberIds, plan) {
    const members = [];
    for (const memberId of memberIds || []) {
      const member = this.clients.get(memberId);
      if (!member) continue;
      if (this.unsettledBattle(member) && member.battleId !== id) return null;
      members.push(memberId);
    }
    // Reclaim any group whose battle never said goodbye -- a client that
    // crashed rather than disconnected. Swept here, where the table grows,
    // for the reason sweepMatches gives: there is no interval to unref.
    const now = this.now();
    for (const [old, group] of this.coopBattles) {
      if (now - (group.startedAt || 0) > COOP_BATTLE_MAX_MS) {
        this.closeCoopBattle(old);
      }
    }
    // The mediated record first: a refused open must not leave a group or
    // seat marks for a fight that does not exist.
    const record = this.openMediatedBattle(id,
      Object.assign({ memberIds: members }, plan || {}));
    if (!record) return null;
    for (const memberId of members) {
      const member = this.clients.get(memberId);
      if (member) member.coopBattleId = id;
    }
    this.coopBattles.set(id, { members, startedAt: now });
    publishOccupancy(this, members);
    this.noteRosterChange();
    return id;
  }

  // Forget it, and let the members out. A group that survived its players would
  // keep forwarding into ids that no longer connect.
  closeCoopBattle(id) {
    const group = this.coopBattles.get(id);
    if (!group) return false;
    this.coopBattles.delete(id);
    const members = group.members || [];
    for (const memberId of members) {
      const member = this.clients.get(memberId);
      if (member && member.coopBattleId === id) member.coopBattleId = null;
    }
    // The group and the fight are the same event seen from two sides, so they
    // end together. A sim still holding a field here is one whose players have
    // all gone (the max-age sweep, a member dropping mid-setup); the fight is
    // called off rather than left refereeing an empty room.
    const record = this.battles.get(id);
    if (record) this.abortMediatedBattle(record, 'gone');
    publishOccupancy(this, members);
    this.noteRosterChange();
    return true;
  }

  endCoopAsk(id, name, reason) {
    const ask = this.coopAsks.get(id);
    if (!ask) return false;
    this.coopAsks.delete(id);
    for (const memberId of ask.everyone) {
      const member = this.clients.get(memberId);
      if (!member) continue;
      member.coopAskId = null;
      this.send(member, 'mmo.coop_decline', { name, reason });
    }
    return true;
  }

  // All four said yes. Each is told its own side and both rosters, so no
  // client has to work out who its allies are from a list it was not given.
  startCoopBattle(id) {
    const ask = this.coopAsks.get(id);
    if (!ask) return false;
    this.coopAsks.delete(id);

    const roster = (ids) => {
      const out = [];
      for (const memberId of ids) {
        const member = this.clients.get(memberId);
        if (!member || !member.ready) return null;
        out.push({ id: member.id, name: member.name });
      }
      return out;
    };

    const sideA = roster(ask.sideA);
    const sideB = roster(ask.sideB);
    // Re-checked at the moment of starting, not only when the ask went out:
    // somebody may have dropped between the third yes and this line, and four
    // players agreeing is only worth something if all four are still here.
    if (!sideA || !sideB) {
      this.coopAsks.set(id, ask);
      return this.endCoopAsk(id, null, 'gone');
    }

    // The membership outlives the ask, because the battle traffic is about to
    // need it: mmo.coop_relay goes to exactly these four and nobody else, and
    // the hub is the only party that knows who they are. The two sides go with
    // it -- this is the moment they are known, and a mediated field cannot be
    // assembled from a flat list of four.
    const opened = this.openCoopBattle(id, ask.everyone, {
      mode: 'coop_pvp', hostId: ask.asker,
      sides: { a: ask.sideA.slice(), b: ask.sideB.slice() },
    });
    if (!opened) {
      this.coopAsks.set(id, ask);
      // `gone` is the closest closed coop_decline token; a seat is in another fight.
      return this.endCoopAsk(id, null, 'gone');
    }

    // **Two sides, not two pairs.** A four-way is scored as one team match --
    // each player against the other pair's combined strength -- because that
    // is the match they played. See rank.js's recordTeam for why pairing them
    // off by slot index was the wrong answer.
    const side = (ids) => {
      const out = [];
      for (const memberId of ids) {
        const member = this.clients.get(memberId);
        if (member) {
          out.push({ id: member.id, name: member.name,
                     ranked: member.ranked !== false });
        }
      }
      return out;
    };
    this.coopMatches.set(id, {
      a: side(ask.sideA), b: side(ask.sideB),
      reports: new Map(), everyone: ask.everyone, startedAt: this.now(),
    });

    for (const memberId of ask.sideA) {
      const member = this.clients.get(memberId);
      member.coopAskId = null;
      this.send(member, 'mmo.coop_battle',
        { id, side: 'a', allies: sideA, foes: sideB, host: ask.asker });
    }
    for (const memberId of ask.sideB) {
      const member = this.clients.get(memberId);
      member.coopAskId = null;
      this.send(member, 'mmo.coop_battle',
        { id, side: 'b', allies: sideB, foes: sideA, host: ask.asker });
    }
    return true;
  }

  /*
   * One player's report on a 2-on-2. Same rule as a 1v1, one player wider:
   * the first answer from each of the four stands, and nothing is scored
   * until all four have spoken and agree. A side whose own two members tell
   * different stories has not won anything.
   */
  reportCoop(id, client, outcome) {
    const match = this.coopMatches.get(id);
    if (!match) return null;
    if (!match.everyone.includes(client.id)) return null;
    if (match.reports.has(client.id)) return null;
    match.reports.set(client.id, outcome);
    for (const memberId of match.everyone) {
      if (!match.reports.has(memberId)) return null;
    }
    return this.settleCoopMatch(id);
  }

  settleCoopMatch(id) {
    const match = this.coopMatches.get(id);
    if (!match) return null;
    // One battle, one settlement, whatever the verdict.
    this.coopMatches.delete(id);

    // What each side says happened, and it has to be unanimous *within* a
    // side before it is worth reading across sides. Two team-mates who cannot
    // agree whether they won have not won anything -- and neither has anybody
    // else, because a four-way has one result and this is it.
    const verdict = (members) => {
      let said = null;
      for (const member of members) {
        const report = match.reports.get(member.id);
        if (!report) return null;
        if (said === null) said = report;
        else if (said !== report) return null;
      }
      return said;
    };

    const saidA = verdict(match.a);
    const saidB = verdict(match.b);
    let winners = null;
    let losers = null;
    if (saidA === 'win' && saidB === 'loss') {
      winners = match.a; losers = match.b;
    } else if (saidA === 'loss' && saidB === 'win') {
      winners = match.b; losers = match.a;
    } else {
      // An agreed draw, or four players telling two different stories.
      return null;
    }

    // One unclaimed name anywhere in the four and the whole battle scores
    // nothing: paying out the half that is claimed would rate a team against
    // opponents whose ratings are not moving.
    for (const member of [...match.a, ...match.b]) {
      if (!member.ranked) return null;
    }

    const names = (members) => members.map((member) => member.id);
    const settled = this.board.recordTeam(names(winners), names(losers),
                                          this.now());
    if (!settled) return null;

    const byKey = new Map();
    for (const row of settled.winners) byKey.set(row.key, row.points);
    for (const row of settled.losers) byKey.set(row.key, row.points);
    for (const member of [...winners, ...losers]) {
      if (byKey.has(member.id)) {
        this.publishPoints(member.id, byKey.get(member.id));
      }
    }
    return settled;
  }

  // ------- plumbing

  send(client, type, payload) {
    if (!client || !client.peer) return;
    const msg = Object.assign({}, payload, { type });
    try {
      client.peer.send(msg);
    } catch (err) {
      // A message that will not serialise, or a handle whose socket died
      // between the check and the write, costs that connection and nothing
      // else: one peer must never be able to take the hub down for everyone.
      this.log.warn(`dropping ${client.id}: ${safe(err.message)}`);
      this.close(client);
      this.drop(client.id);
    }
  }

  close(client) {
    if (!client || !client.peer) return;
    try {
      client.peer.close();
    } catch (err) {
      /* already gone; there is nothing left to close */
    }
  }

  // Refuse someone who has a client record, and forget them in the same
  // breath. A connection turned away at hello will never become a player,
  // so leaving it in the table would hold a pending slot until the socket
  // layer noticed the close.
  refuse(client, message) {
    this.send(client, 'mmo.error', { message });
    this.close(client);
    this.drop(client.id);
  }

  broadcast(type, payload, exceptId) {
    for (const client of this.clients.values()) {
      if (client.id !== exceptId && client.ready) this.send(client, type, payload);
    }
  }

  // ------- operator actions
  //
  // The two things somebody standing at the terminal can do to a running
  // hub. Both are plain methods rather than a channel of their own: whatever
  // carries the operator's request -- an admin socket today -- decides how it
  // is trusted, and the relay only decides what it means.

  /*
   * Remove everybody playing under a name.
   *
   * Everybody, not somebody: two copies with the same trainer name can both
   * be here as RED and an operator kicking RED means both. The count and
   * the names actually removed go back so the caller can say what happened
   * rather than assuming one.
   *
   * The targets are collected before any of them is touched, because refuse()
   * deletes clients from the very map being walked -- and the second match is
   * exactly the one that would quietly survive the kick.
   */
  kickByName(name, reason) {
    const target = cleanText(name, NAME_MAX);
    const out = { kicked: 0, names: [] };
    if (!target) return out;
    const targetKey = target.toUpperCase();
    // Capped like a chat line, and for the same reason: it is drawn in the
    // client's error box, which was never sized for an essay.
    const message = cleanText(reason, MESSAGE_MAX) || KICK_REASON;

    const targets = [];
    for (const client of this.clients.values()) {
      if (client.ready && client.name
          && client.name.toUpperCase() === targetKey) targets.push(client);
    }
    for (const client of targets) {
      // The same three steps a refused hello gets -- tell them why, close the
      // socket, forget them -- because a kick is the same event arriving
      // later: drop() alone would leave the peer holding an open connection
      // to a hub that no longer believes in it.
      out.names.push(client.name);
      out.kicked += 1;
      this.refuse(client, message);
    }
    if (out.kicked) {
      this.log.info(`kicked ${out.kicked} player(s) named ${safe(out.names[0])}`);
    }
    return out;
  }

  /*
   * Say something to everyone, as the hub.
   *
   * An ordinary mmo.chat line with the hub's name on it, deliberately with no
   * `from`: every client renders a chat line from name, text and scope, and
   * the only thing `from` feeds is the speech bubble over that player's head
   * -- which the hub does not have. An id here would either be a real
   * player's (words in their mouth) or a made-up one, and a made-up one is
   * stored against nobody and drawn nowhere. Leaving it out is the honest
   * spelling of "this did not come from a trainer", and it is what makes the
   * line safe on clients that predate this feature.
   */
  announce(text) {
    const clean = cleanText(text, MESSAGE_MAX);
    if (!clean) return { delivered: 0 };
    let delivered = 0;
    for (const client of this.clients.values()) {
      if (client.ready) delivered += 1;
    }
    // No exception: there is no player to leave out.
    this.broadcast('mmo.chat',
      { name: HUB_NAME, scope: 'global', text: clean });
    this.log.info(`announced to ${delivered} player(s): ${safe(clean)}`);
    return { delivered };
  }

  // ------- sessions

  peerOf(client) {
    if (!client.sessionId) return null;
    const session = this.sessions.get(client.sessionId);
    if (!session) return null;
    return this.clients.get(session.a === client.id ? session.b : session.a) || null;
  }

  endSession(client, reason) {
    const id = client.sessionId;
    if (!id) return;
    // Leaving the session is leaving the field. A mediated fight starts its
    // reconnect grace here rather than ending on the spot, so a player who
    // backed out by accident has the same window a dropped socket gets.
    // battleId stays until that fight settles: startSession / openMediatedBattle
    // refuse a second pairing while it does, so SESSION_LEAVE cannot mint a
    // new match beside the one still ticking toward forfeit.
    this.leaveBattle(client);
    const session = this.sessions.get(id);
    this.sessions.delete(id);
    client.sessionId = null;

    /*
     * A battle's paperwork outlives its session, briefly.
     *
     * The two players do not finish at the same instant -- each is reading
     * its own end-of-battle messages -- and whichever leaves first takes the
     * session down with it, so scoring only while the session was live would
     * score nothing at all. The match starts a clock here instead, and
     * sweepMatches() reaps it.
     */
    const match = this.matches.get(id);
    if (match && !match.endedAt) match.endedAt = this.now();

    if (session) {
      const otherId = session.a === client.id ? session.b : session.a;
      const other = this.clients.get(otherId);
      if (other && other.sessionId === id) {
        other.sessionId = null;
        this.send(other, 'mmo.session_end', { reason });
        this.broadcast('mmo.move', presenceOf(other, this), other.id);
      }
    }
    if (this.clients.has(client.id)) {
      this.broadcast('mmo.move', presenceOf(client, this), client.id);
    }
    this.noteRosterChange();
  }

  startSession(a, b, kind) {
    /*
     * Prefixed, because two counters mint into one `battles` map.
     *
     * A session and a co-op battle are numbered independently and both open a
     * mediated record under their own id, so the plain "1" the second of them
     * minted used to land on the first one's record -- a co-op fight inheriting
     * a 1v1's parties, or a battle_choice from one filed into the other. The
     * letter keeps the two id spaces apart, and it is a letter rather than a
     * colon because these ids cross the wire and cleanId refuses anything
     * outside [\w-].
     */
    if (this.unsettledBattle(a) || this.unsettledBattle(b)) return;
    const id = `s${this.nextSession++}`;
    this.sessions.set(id, { a: a.id, b: b.id, kind });
    a.sessionId = id;
    b.sessionId = id;

    // Only a battle can be scored, so only a battle gets paperwork. The
    // names are copied now, from what each player was admitted under, so the
    // rating lands on whoever actually fought even if one of them is gone by
    // the time the second report arrives.
    if (kind === 'battle') {
      this.matches.set(id, {
        a: a.id, b: b.id, aName: a.name, bName: b.name,
        aRanked: a.ranked !== false, bRanked: b.ranked !== false,
        reports: new Map(), startedAt: this.now(), endedAt: null,
      });
      this.sweepMatches();
    }

    // The requester hosts. Someone has to deal the battle's shared RNG seed,
    // and picking the side that asked keeps it deterministic rather than
    // racing on who answers first.
    this.send(a, 'mmo.session',
      { peer: b.id, peerName: b.name, kind, role: 'host', id });
    this.send(b, 'mmo.session',
      { peer: a.id, peerName: a.name, kind, role: 'guest', id });

    this.broadcast('mmo.move', presenceOf(a, this), a.id);
    this.broadcast('mmo.move', presenceOf(b, this), b.id);
    this.noteRosterChange();
    this.log.info(`session ${id}: ${safe(a.name)} <-> ${safe(b.name)} (${kind})`);

    // A battle session is also a mediated fight from the moment it opens.
    // Trade is untouched: there is no trade sim here.
    if (kind === 'battle') {
      this.openMediatedBattle(id, {
        mode: '1v1',
        hostId: a.id,
        memberIds: [a.id, b.id],
        sides: { a: [a.id], b: [b.id] },
      });
    }
  }

  // ------- mediated battles (Turn.js plumbing)

  /*
   * Open the hub's record of a fight. The sim is still null: a ruleset and
   * every required party have to arrive before tryStartSim takes it over.
   *
   * `npcIds` is set for coop_npc (one synthetic seat per human in this
   * fight — not always COOP_SIDE / two) and for wild / coop_wild (one seat).
   * Coop_npc: N players meet up to N monsters (empty trainer seats still
   * dropped later by fillBattleParty). Wild: one player meets one wild mon on
   * a hub NPC seat (protocol-only — no overworld divert). Coop_wild: N humans
   * (2 or 3) on side a, one wild seat on side b (overworld divert is
   * client-side). The host uploads the NPC / wild team as side "b".
   *
   * They are ids a client could in principle type, and that is safe rather than
   * sloppy: client ids are minted as decimal counters, these carry a letter and
   * the battle's own id, and nothing addresses a seat by name anyway -- a choice
   * is attributed to the connection it arrived on. It has to be spellable,
   * because tryStartSim advertises them and cleanId refuses a colon.
   */
  openMediatedBattle(id, plan) {
    const p = plan || {};
    const memberIds = [];
    for (const memberId of p.memberIds || []) {
      if (typeof memberId === 'string' && memberIds.indexOf(memberId) < 0) {
        memberIds.push(memberId);
      }
    }
    if (!memberIds.length) return null;

    for (const memberId of memberIds) {
      const member = this.clients.get(memberId);
      if (!member) continue;
      const bound = this.unsettledBattle(member);
      if (bound && bound.id !== id) return null;
    }

    let mode = p.mode;
    if (mode !== '1v1' && mode !== 'coop_npc' && mode !== 'coop_pvp'
        && mode !== 'wild' && mode !== 'coop_wild') {
      mode = memberIds.length <= 2 ? '1v1' : 'coop_pvp';
    }
    // coop_wild is N humans vs 1 wild (exactly 2 or 3 humans, one wild seat).
    if (mode === 'coop_wild' && memberIds.length !== 2 && memberIds.length !== 3) {
      return null;
    }

    const hostId = p.hostId || memberIds[0];
    let npcIds = null;
    if (mode === 'coop_npc') {
      // Foe seats = this fight's human count, not COOP_SIDE blindly (2v2 stays
      // 2-wide; a 3-person party is 3v3). Empty seats still dropped later.
      npcIds = [];
      for (let i = 0; i < memberIds.length; i += 1) {
        npcIds.push(`n${id}${String.fromCharCode(97 + i)}`);
      }
    } else if (mode === 'wild' || mode === 'coop_wild') {
      // One synthetic wild seat. Wild: one human. Coop_wild: 2 or 3 humans.
      // Protocol-only here — overworld divert for coop_wild is client-side.
      npcIds = [`n${id}a`];
    }

    let sides = p.sides;
    if (!sides || typeof sides !== 'object') {
      if (mode === '1v1') {
        sides = { a: [memberIds[0]], b: [memberIds[1] || memberIds[0]] };
      } else if (mode === 'coop_npc' || mode === 'wild' || mode === 'coop_wild') {
        sides = { a: memberIds.slice(), b: npcIds.slice() };
      } else {
        const mid = Math.ceil(memberIds.length / 2);
        sides = { a: memberIds.slice(0, mid), b: memberIds.slice(mid) };
      }
    }

    const record = {
      id,
      mode,
      hostId,
      memberIds,
      sides: {
        a: (sides.a || []).slice(),
        b: (sides.b || []).slice(),
      },
      npcIds,
      ruleset: null,
      parties: new Map(),
      bags: new Map(),
      // Gen 3: seat -> { [itemId]: display name } (see noteBagNames).
      bagNames: new Map(),
      bagHold: Object.create(null),
      sim: null,
      settled: false,
    };
    this.battles.set(id, record);
    for (const memberId of memberIds) {
      const member = this.clients.get(memberId);
      if (member) member.battleId = id;
    }
    return record;
  }

  // Is this seat one of the trainer's rather than a player's?
  isNpcSeat(record, seat) {
    return !!(record && record.npcIds && record.npcIds.includes(seat));
  }

  /*
   * Is this seat wildlife rather than a trainer? Wild / coop_wild seat their one
   * synthetic fighter with a wild monster, and a wild monster carries no bag --
   * so it is never handed a bag. Trainer seats carry the kit the host
   * uploaded with the side-"b" party (the trainer's own items), not the
   * generic gym kit DEFAULT_NPC_BAG used to seed.
   * The turn machine refuses an item from that seat as well (isWildSeat in
   * lib/battle/Turn.js): this only keeps the bag from existing in the first
   * place.
   */
  isWildSeat(record, seat) {
    if (!record) return false;
    if (record.mode !== 'wild' && record.mode !== 'coop_wild') return false;
    return this.isNpcSeat(record, seat);
  }

  /*
   * Which seat a party fills. Normally the sender's own id.
   *
   * NPC fights (wild / coop_wild / coop_npc): only the initiator (host)
   * may upload side "b" — that is the NPC team and, for a trainer, the
   * items from *their* game data. A guest side-"b" is refused rather than
   * applied to the guest's own seat.
   */
  battleSeat(record, client, party) {
    if (!record.memberIds.includes(client.id)) return null;
    const npcSide = record.mode === 'coop_npc'
      || record.mode === 'wild' || record.mode === 'coop_wild';
    if (npcSide && party.side === 'b') {
      if (client.id !== record.hostId || !record.npcIds) return null;
      return record.npcIds[0];
    }
    return client.id;
  }

  /*
   * Mid-fight learn / replace (PROTOCOL 28) and level-up (contract K9 of
   * docs/plans/gen12-referee-gaps-fix.md). Twin of Hub:applyBattleMoveset.
   *
   * The referee holds no learnset, so the client that owns the save copy is
   * the only party that can name the new sheet. Only an append of one slot
   * or a single-id replace is applied -- a full rewrite after seeing the
   * foe is not a learn. Unchanged ids keep the hub's PP *and* power /
   * accuracy / effect, so this is not a free Ether or a live stat editor
   * (nextMoves12). A learn is judged against, and lands in, the party list --
   * the one a Transform put aside (`preTransform.moves`), a MIMIC's slots
   * given back (`preMimic`) -- and reaches the battle list only as the cart's
   * LearnMove does: for a new move alone, on Red whatever the Transform, on
   * Gold only untransformed. learnTo has the rule and the carts' reasons.
   *
   * Level-up: when the payload states a `level`, `stats` or `maxHp`, the hub forwards
   * them to the referee's K9 API once the moves are settled:
   *
   *   record.sim.levelUp(playerId, monIndex, level, stats, maxHp)
   *
   *     playerId  the sender's seat (`client.id`, the sim's byId key)
   *     monIndex  1-BASED party index -- the sim's own convention on both
   *               twins (monAt(fighter, i) here, fighter.mons[i] in Lua) --
   *               so the wire's 0-based `mon` plus one
   *     level     1..LEVEL_MAX, or undefined when the payload stated none
   *     stats     the dialect's `stats` block (cleanBattleMoveset), or undefined
   *     maxHp     1..HP_MAX, or undefined
   *
   * always forwarded whatever became of the moves -- a transformed mon still
   * grew, and a learn refused as a rewrite does not undo the level it came
   * with. Guarded on the method existing: the Gen 1 / Gen 2 referees implement
   * it, Gen 3 does from protocol 31, and a hub whose sim predates it simply applies
   * the moves as before.
   *
   * Who judges what, layer by layer:
   *
   *   - cleanBattleMoveset (the sanitiser) checks shape and bounds alone: the
   *     dialect's move rows, a level within 1..LEVEL_MAX, a `stats` block of
   *     the dialect's keys within the sheet's stat bounds, a max HP within
   *     1..HP_MAX. It judges no claim;
   *   - this hub decides whether the message is heard at all -- only in the
   *     fights against the computer (LEARN_MODES: no cart levels or learns in
   *     a link battle, so in a 1v1 / coop_pvp fight it is dropped whole, on
   *     every generation) and only for the sender's own seat -- and what a
   *     move list may change (learnTo: one slot appended or replaced, every
   *     unchanged row keeping the hub's PP and combat fields);
   *   - the referee's levelUp decides what a level claim rebuilds (the cart's
   *     in-battle CalcStats, the stages, badge boosts, the HP step) and which
   *     claims it refuses -- lib/battle / lib/battle2 Turn `levelUp` say which.
   *
   * Returns whether anything reached the referee (a move list or a level-up).
   */
  applyBattleMoveset(record, client, payload) {
    if (!record || !record.sim || !payload) return false;
    if (!LEARN_MODES.has(record.mode)) return false;
    const byId = record.sim.byId;
    const fighter = byId && (typeof byId.get === 'function'
      ? byId.get(client.id) : byId[client.id]);
    if (!fighter || !Array.isArray(fighter.mons)) return false;
    const mon = fighter.mons[payload.mon];
    if (!mon) return false;
    let applied = this.generation === 3
      ? applyBattleMoveset3(fighter, payload)
      // The rows name types on the sender's own axis (tryStartSim's typeMaps).
      : learnTo(this.generation, mon, TypeShare.moves(payload.moves,
        record.typeMaps && record.typeMaps.get(client.id), BATTLE_TYPE_MAX));
    const evolved = this.generation === 3 && (
      payload.speciesNum != null || payload.species != null || payload.speciesId != null
      || payload.types != null || payload.ability != null || payload.abilityName != null
      || payload.weight != null || payload.beatUp != null);
    if (evolved && typeof record.sim.evolve === 'function') {
      const taken = record.sim.evolve(client.id, payload.mon + 1, payload);
      applied = taken === true || applied;
    }
    const grew = payload.level != null || payload.stats != null || payload.maxHp != null;
    if (grew && typeof record.sim.levelUp === 'function') {
      const taken = record.sim.levelUp(client.id, payload.mon + 1, payload.level, payload.stats, payload.maxHp);
      applied = this.generation !== 3 || taken === true || applied;
    }
    return applied;
  }

  /*
   * Store an uploaded party against the seat or seats it fills.
   *
   * The trainer's team arrives as one list, because that is what it is on the
   * host's screen -- CoopBattle's `npcMons` re-interleaves the two ownerless
   * slots back into the order the trainer would send them out. Two seats fight
   * it, so it is dealt back out here, alternately, which is the inverse of that
   * interleave: the deal Coop.lua made when it built the field is the deal the
   * field gets back.
   *
   * A trainer with fewer monsters than seats leaves one empty, and an empty seat
   * is a field Turn.attempt refuses -- so the spare seat is given up instead and
   * the fight opens as the 2-on-1 the trainer actually brought. Refusing would
   * mean a lone-monster trainer could not be fought at all.
   */
  fillBattleParty(record, client, party) {
    const seat = this.battleSeat(record, client, party);
    if (!seat) return false;
    if (!this.isNpcSeat(record, seat)) {
      record.parties.set(seat, party);
      // Bag always keys off the connection: a host uploading side b for an NPC
      // never reaches this branch, so their own bag is not wiped by that upload.
      if (!record.bags) record.bags = new Map();
      record.bags.set(client.id, this.bagMap(party.bag));
      this.noteBagNames(record, client.id, party.bag);
      return true;
    }

    const dealt = record.npcIds.map(() => []);
    party.mons.forEach((mon, index) => {
      dealt[index % record.npcIds.length].push(mon);
    });

    // One trainer, so every seat it is dealt across is that trainer: each
    // carries the party's display name and Red move-choice layers
    // (cleanBattleParty reads `name` on Red / Gold and `aiMods` on Red, wave
    // 6) -- tryStartSim names the seat and hands the layers on from here. K16
    // rides the same way: Red's `aiClass` and Gold's `trainerItems`,
    // `aiFlags`, `itemSwitch` and `baseReward`, the same objects on every seat
    // as aiMods (one trainer, one record; what a 2v2 shares is the referee's to
    // say). Left off when absent, as Hub.lua's nil is no key at all; a number
    // by `!== undefined`, as Lua's 0 is true.
    //
    // Gold's `countSpeciesTypes` (K23) describes the party, not the trainer:
    // the types of the species numbered the uploaded party's size, read as
    // BaseData[wOTPartyCount] for the seat it sits on -- so only a seat dealt
    // the whole party carries it (the count it was stated for). Twin of
    // Hub.lua's `whole`.
    const kept = [];
    const dropped = new Set();
    record.npcIds.forEach((npcId, at) => {
      if (dealt[at].length) {
        kept.push(npcId);
        const whole = dealt[at].length === party.mons.length;
        const seatParty = {
          battle: party.battle,
          side: party.side,
          badges: party.badges,
          mons: dealt[at],
        };
        if (party.name) seatParty.name = party.name;
        if (party.aiMods) seatParty.aiMods = party.aiMods;
        if (party.aiClass) seatParty.aiClass = party.aiClass;
        if (party.trainerItems) seatParty.trainerItems = party.trainerItems;
        if (party.aiFlags !== undefined) seatParty.aiFlags = party.aiFlags;
        if (party.itemSwitch !== undefined) seatParty.itemSwitch = party.itemSwitch;
        if (party.baseReward !== undefined) seatParty.baseReward = party.baseReward;
        if (whole && party.countSpeciesTypes) seatParty.countSpeciesTypes = party.countSpeciesTypes;
        record.parties.set(npcId, seatParty);
      } else {
        dropped.add(npcId);
        record.parties.delete(npcId);
      }
    });
    record.npcIds = kept;
    // Filtered rather than replaced: the side is the caller's description of the
    // field and may hold more than these seats one day, so only the seats
    // actually given up are taken out of it.
    record.sides.b = record.sides.b.filter((s) => !dropped.has(s));
    // One trainer, one bag. Applied to the first remaining seat; shareNpcBags
    // aliases the rest after the sim is built so a 2v2 does not duplicate the
    // kit (two DEFAULT_NPC_BAG copies was eight healing items).
    if (!record.bags) record.bags = new Map();
    if (kept[0] && !this.isWildSeat(record, kept[0])) {
      record.bags.set(kept[0], this.bagMap(party.bag));
      this.noteBagNames(record, kept[0], party.bag);
    }
    return true;
  }

  // List of `{id, count}` → lookup map. Empty / null → empty map (no items).
  // Keys are strings on every generation, because that is how a choice names
  // an item; a Gen 3 bag's numeric pret id is keyed by its String() spelling,
  // which is what its choice ("13") says. Twin of Hub:bagMap.
  bagMap(entries) {
    const map = Object.create(null);
    for (const entry of entries || []) {
      if (entry && typeof entry.count === 'number' && entry.count > 0) {
        if (typeof entry.id === 'string') map[entry.id] = entry.count;
        else if (typeof entry.id === 'number') map[String(entry.id)] = entry.count;
      }
    }
    return map;
  }

  // Gen 3's display names for one seat's bag, keyed like bagMap, so the
  // referee can say "Ann used POTION!" rather than "Ann used an item!"
  // (lib/battle3 Turn's fallback): a Gen 3 bag id is a pret number, which
  // names nothing. Nothing on the older generations: a Red / Gold bag id is
  // the item's own name in the cart's words, and their referees spell the line
  // from it themselves (lib/battle / lib/battle2 Turn `itemLabel` --
  // underscores as spaces, POKé, GUARD SPEC.'s stop), "TWINS AMY & MAY used
  // X ATTACK on FOE!" on Gold, so there is no name for a hub to keep.
  // Twin of Hub:noteBagNames.
  noteBagNames(record, seat, entries) {
    if (this.generation !== 3) return;
    const names = Object.create(null);
    for (const entry of entries || []) {
      if (entry && typeof entry.name === 'string'
          && entry.id !== undefined && entry.id !== null) {
        names[String(entry.id)] = entry.name;
      }
    }
    if (!record.bagNames) record.bagNames = new Map();
    record.bagNames.set(seat, names);
  }

  // The bag a Gen 3 fighter opens with: lib/battle3's list form, numeric ids
  // in id order, each with its uploaded display name; null for none. Twin of
  // Hub:simBag3.
  simBag3(record, seat, bag) {
    const names = (record.bagNames && record.bagNames.get(seat)) || Object.create(null);
    const list = [];
    for (const id of Object.keys(bag || {})) {
      const n = cleanItemId3(id);
      const count = bag[id];
      if (n !== null && typeof count === 'number' && count > 0) {
        const entry = { id: n, count };
        if (typeof names[id] === 'string') entry.name = names[id];
        list.push(entry);
      }
    }
    if (!list.length) return null;
    list.sort((a, b) => a.id - b.id);
    return list;
  }

  // Shallow copy of an id→count bag map (null when empty / absent). A Gen 3
  // fighter's bag is keyed by the numeric id inside lib/battle3; object keys
  // are strings here already, which is the hub's spelling.
  cloneBagMap(src) {
    if (!src || typeof src !== 'object') return null;
    const out = Object.create(null);
    let any = false;
    for (const id of Object.keys(src)) {
      const count = src[id];
      if (typeof id === 'string' && typeof count === 'number' && count > 0) {
        out[id] = count;
        any = true;
      }
    }
    return any ? out : null;
  }

  /*
   * One trainer, one bag. After Turn.create each NPC fighter holds a clone, so
   * a 2v2 would otherwise drink the kit twice. Alias the remaining seats onto
   * the first fighter's bag (and the hub sheet) so a potion spent on either
   * box is spent once. Wildlife is skipped: those seats carry no bag.
   *
   * The kit's names go with it (Gen 3): only the first seat was ever given the
   * bag, so only its fighter holds the display names noteBagNames kept, and a
   * second seat drinking the shared potion was narrated "TRAINER used an
   * item!" beside the first seat's "TRAINER used POTION!". The older sims keep
   * no names, and nothing is written for them. Twin of Hub:shareNpcBags.
   */
  shareNpcBags(record) {
    const seats = record && record.npcIds;
    if (!record || !record.sim || !Array.isArray(seats) || seats.length < 2) {
      return;
    }
    if (this.isWildSeat(record, seats[0])) return;
    const primary = record.sim.byId.get(seats[0]);
    if (!primary) return;
    if (!record.bags) record.bags = new Map();
    for (let i = 1; i < seats.length; i += 1) {
      const other = record.sim.byId.get(seats[i]);
      if (other) {
        other.bag = primary.bag;
        if (primary.bagNames !== undefined) other.bagNames = primary.bagNames;
      }
      record.bags.set(seats[i], record.bags.get(seats[0]));
    }
  }

  // Scratch dumps stay out of the working tree so a trainer kit decoded from
  // the player's ROM cannot land in git or a packed archive.
  dumpPathAllowed(dest) {
    if (typeof dest !== 'string' || dest === '') return false;
    const path = require('node:path');
    const resolved = path.resolve(dest);
    if (!path.isAbsolute(resolved)) return false;
    const cwd = path.resolve(process.cwd());
    const rel = path.relative(cwd, resolved);
    if (rel === '') return false;
    if (rel && !rel.startsWith('..') && !path.isAbsolute(rel)) return false;
    return true;
  }

  // Gym-seed stack whose BattleSim effect heals or cures. Not a ROM table
  // and not a substring match: HYPER_POTION heals but is not in the seed,
  // X_ATTACK is in the seed but does not heal.
  isDumpHeal(id, seed) {
    if (!seed || seed[id] == null) return false;
    const effect = this.Effects && this.Effects.itemEffect(id);
    if (!effect) return false;
    return (typeof effect.heal === 'number' && effect.heal > 0)
      || !!effect.healFull
      || !!effect.clearStatuses
      || !!effect.clearAllStatus;
  }

  // Shape of one NPC bag for the e2e dump. Counts and flags only -- never
  // item ids. Those stacks are a client sheet from the player's game, held
  // for this fight only. `gym` is this mod's former DEFAULT_NPC_BAG seed.
  npcBagFlags(bag) {
    const seed = (this.Turn && this.Turn.DEFAULT_NPC_BAG) || {};
    const counts = Object.create(null);
    let heal = 0;
    let any = false;
    if (bag && typeof bag === 'object') {
      const ids = Object.keys(bag);
      for (let i = 0; i < ids.length; i += 1) {
        const id = ids[i];
        const n = bag[id];
        if (typeof n !== 'number' || n <= 0) continue;
        any = true;
        counts[id] = n;
        if (this.isDumpHeal(id, seed)) heal += n;
      }
    }
    let gym = any;
    const seedIds = Object.keys(seed);
    if (!any || seedIds.length === 0) {
      gym = false;
    } else {
      for (let i = 0; i < seedIds.length; i += 1) {
        const id = seedIds[i];
        if ((counts[id] || 0) !== seed[id]) { gym = false; break; }
      }
      if (gym) {
        const have = Object.keys(counts);
        for (let i = 0; i < have.length; i += 1) {
          if (seed[have[i]] == null) { gym = false; break; }
        }
      }
    }
    return { empty: !any, gym, heal };
  }

  /*
   * Test-only: write NPC-bag shape after shareNpcBags so a LOVE driver on a
   * Node hub can see the referee kit without a client sheet leaving this
   * process. Line 1 is `mode shared n`; each later line is
   * `seat<TAB>empty=<0|1><TAB>gym=<0|1><TAB>heal=<n>`. `heal` is gym-seed
   * stacks whose BattleSim effect heals or cures. Item ids never appear:
   * those stacks came from the player's game and are not a hub inventory.
   */
  dumpNpcBags(record) {
    const dest = this.dumpNpcBagsPath;
    if (!dest || !record || !record.sim || record.mode !== 'coop_npc') return;
    if (!this.dumpPathAllowed(dest)) {
      this.log.warn('npc bag dump refused: path must be absolute and outside the working tree');
      return;
    }
    const seats = record.npcIds || [];
    if (!seats.length) return;
    const fighters = seats.map((seat) => record.sim.byId.get(seat));
    const shared = fighters.length >= 2
      && fighters[0] != null && fighters[1] != null
      && fighters[0].bag === fighters[1].bag;
    const lines = [`${record.mode}\t${shared ? 1 : 0}\t${seats.length}`];
    for (let i = 0; i < seats.length; i += 1) {
      const flags = this.npcBagFlags(fighters[i] && fighters[i].bag);
      lines.push(
        `${seats[i]}\tempty=${flags.empty ? 1 : 0}\tgym=${flags.gym ? 1 : 0}\theal=${flags.heal}`
      );
    }
    const body = `${lines.join('\n')}\n`;
    for (let i = 0; i < fighters.length; i += 1) {
      const bag = fighters[i] && fighters[i].bag;
      if (!bag || typeof bag !== 'object') continue;
      const ids = Object.keys(bag);
      for (let j = 0; j < ids.length; j += 1) {
        const id = ids[j];
        // A Gen 3 bag is keyed by the numeric pret item id -- an enum value,
        // not a name off the player's cart -- and its digits turn up in any
        // count column, so the leak guard is for the older generations' names.
        if (this.generation === 3 && /^\d+$/.test(id)) continue;
        if (typeof id === 'string' && id !== '' && body.indexOf(id) >= 0) {
          this.log.warn('npc bag dump refused: item ids must not leave the hub');
          return;
        }
      }
    }
    try {
      require('node:fs').writeFileSync(dest, body);
    } catch (err) {
      this.log.warn(`npc bag dump failed: ${err && err.message ? err.message : err}`);
    }
  }

  canSpendBag(record, clientId, itemId) {
    if (typeof itemId !== 'string') return false;
    const bag = record && record.bags && record.bags.get(clientId);
    if (!bag) return false;
    return (bag[itemId] || 0) >= 1;
  }

  spendBag(record, clientId, itemId) {
    if (!this.canSpendBag(record, clientId, itemId)) return false;
    const effect = this.Effects.itemEffect(itemId);
    if (effect && effect.noConsume) return true;
    const bag = record.bags.get(clientId);
    bag[itemId] -= 1;
    if (bag[itemId] <= 0) delete bag[itemId];
    return true;
  }

  // Item stacks are held on choice accept and spent only when the turn leaves
  // the choice phase — so cancel/unchose drops the hold and never refunds.
  commitBagHolds(record) {
    const holds = record.bagHold;
    if (!holds) return;
    record.bagHold = Object.create(null);
    for (const clientId of Object.keys(holds)) {
      this.spendBag(record, clientId, holds[clientId]);
    }
  }

  // After the sim leaves choice, fighter.bag is authoritative (auto-pick and
  // human items both spend there). Mirror it onto the hub sheet and drop holds
  // so we never double-spend with commitBagHolds.
  syncBagsFromSim(record) {
    record.bagHold = Object.create(null);
    if (!record || !record.sim || !record.bags) return;
    for (const fighter of record.sim.fighters || []) {
      record.bags.set(fighter.playerId, this.cloneBagMap(fighter.bag) || Object.create(null));
    }
  }

  clearBagHold(record, clientId) {
    if (record && record.bagHold) delete record.bagHold[clientId];
  }

  holdBag(record, clientId, itemId) {
    if (!record.bagHold) record.bagHold = Object.create(null);
    record.bagHold[clientId] = itemId;
  }

  seatsNeeded(record) {
    const seats = record.memberIds.slice();
    for (const npcId of record.npcIds || []) seats.push(npcId);
    return seats;
  }

  tryStartSim(record) {
    if (!record || record.sim || record.settled) return false;
    if (!record.ruleset) return false;
    for (const seat of this.seatsNeeded(record)) {
      if (!record.parties.has(seat)) return false;
    }

    const rules = record.ruleset;
    // PROTOCOL 37: on Red and Gold, one type axis for every player's copy, and
    // each player's own matchups for the types a mod added. An NPC seat's sheet
    // is the host's, on the host's axis, and states no chart of its own.
    let shared = null;
    if (this.generation !== 3) {
      const seats = [];
      for (const seat of [...(record.sides.a || []), ...(record.sides.b || [])]) {
        const party = record.parties.get(seat);
        if (party) {
          seats.push({ id: seat,
            typeChart: this.isNpcSeat(record, seat) ? undefined : party.typeChart });
        }
      }
      shared = TypeShare.merge(this.generation, rules, seats, BATTLE_TYPE_MAX,
        TypeShare.RANKED.has(record.mode));
      record.typeMaps = shared ? shared.maps : null;
    }

    const fighterOf = (seat) => {
      const party = record.parties.get(seat);
      if (!party) return null;
      const client = this.clients.get(seat);
      // Trainer bags come from the host's side-"b" upload (the trainer's own
      // kit). An unclaimed seat is empty -- not DEFAULT_NPC_BAG -- so a
      // Youngster does not spam potions they never carried.
      if (!record.bags) record.bags = new Map();
      const bag = record.bags.get(seat);
      const bagCopy = this.generation === 3
        ? this.simBag3(record, seat, bag)
        : this.cloneBagMap(bag);
      // A human seat is named by its connection, an NPC seat by the trainer's
      // display name its party brought (wave 6: cleanNpcName, Red / Gold), else
      // 'TRAINER' as before. Its Red move-choice layers ride on the NPC seat
      // alone (lib/battle Turn's copyAiMods reads a computer trainer seat's).
      // Left off the object rather than set undefined, as Hub.lua's nil is no
      // key at all.
      const npc = this.isNpcSeat(record, seat);
      const entry = {
        playerId: seat,
        name: (client && client.name)
          || (npc ? (party.name || 'TRAINER') : seat),
        mons: TypeShare.mons(party.mons, shared && shared.maps.get(seat), BATTLE_TYPE_MAX),
        badges: party.badges,
        bag: bagCopy || undefined,
      };
      if (npc && party.aiMods) entry.aiMods = party.aiMods;
      const typeRules = shared ? shared.own.get(seat) : null;
      if (typeRules) entry.typeRules = typeRules;
      // The computer's item / switch facts (K16): Red's TrainerAI record and
      // Gold's TrainerClassAttributes bytes, on the NPC seat alone, as
      // cleanBattleParty read them. A number by `!== undefined`, never by
      // truthiness: an aiFlags or a baseReward of 0 is a value (Lua's 0 is true).
      if (npc && party.aiClass) entry.aiClass = party.aiClass;
      if (npc && party.trainerItems) entry.trainerItems = party.trainerItems;
      if (npc && party.aiFlags !== undefined) entry.aiFlags = party.aiFlags;
      if (npc && party.itemSwitch !== undefined) entry.itemSwitch = party.itemSwitch;
      if (npc && party.baseReward !== undefined) entry.baseReward = party.baseReward;
      // Gold's count-as-species types (K23), as fillBattleParty left them on
      // this seat (a seat dealt the whole party alone).
      if (npc && party.countSpeciesTypes) entry.countSpeciesTypes = party.countSpeciesTypes;
      // PROTOCOL 35: a Gen 3 human seat's own type chart, as cleanBattleParty
      // read it; its moves fight on it (lib/battle3 Types.mergeCharts).
      // A ranked fight has one chart for everybody, the ruleset's (below).
      if (this.generation === 3 && !npc && party.typeTable && !TypeShare.RANKED.has(record.mode)) {
        entry.typeTable = party.typeTable;
      }
      // Gen 2 and Gen 3 only, and only a human seat's: an NPC seat has no
      // connection and so no cart, and the referees read side a's anyway.
      // Every human is still connected here -- a seat that drops while the
      // field is assembling calls the fight off (leaveBattle). Left off the
      // object rather than set undefined, as Hub.lua's nil is no key at all.
      const familyGen = this.generation === 2 || this.generation === 3;
      const family = familyGen && client ? CART_FAMILY.get(client.version) : undefined;
      if (family) entry.family = family;
      return entry;
    };

    const sideRoster = (keys) => {
      const out = [];
      for (const seat of keys || []) {
        const fighter = fighterOf(seat);
        if (fighter) out.push(fighter);
      }
      return out;
    };

    /*
     * The seed is the intermediator's and nobody else's.
     *
     * A client may still *send* one -- the message has carried the field since
     * the lockstep days and refusing it now would drop the whole ruleset over a
     * value nothing reads -- but a fight whose seed came off the wire is a fight
     * the authority can replay offline until it finds a run it likes, and then
     * ask for that run. Every roll in a mediated battle is drawn from this
     * stream, so choosing it is the whole of what the intermediator is for.
     *
     * `forceBattleSeed` is the one way in, and it is a *relay* field rather than
     * a message: a suite that needs a reproducible fight sets it on the relay it
     * constructed, which is not something a connection can reach.
     */
    const seed = typeof this.forceBattleSeed === 'number'
      ? this.forceBattleSeed
      : (1 + Math.floor(Math.random() * BATTLE_SEED_MAX));
    const typed = shared ? shared.rules : rules;
    const createOpts = {
      id: record.id,
      mode: record.mode,
      seed,
      chart: typed.chart,
      specialTypes: typed.specialTypes,
      // Gen 1 / Gen 2: the chart's axis by name, which the referee names a
      // move's type through -- Gold's badge type boost and side-effect type
      // checks (lib/battle2 `_typeIdOf`), Red's POISON immunity and FIRE thaw
      // (lib/battle `typeIndexOf`); never on Gen 3.
      typeIds: typed.typeIds,
      metronomePool: TypeShare.moves(rules.metronomePool, shared && shared.host, BATTLE_TYPE_MAX),
      choiceTimeout: BATTLE_CHOICE_TIMEOUT,
      reconnectGrace: BATTLE_RECONNECT_GRACE,
      resolveTimeout: BATTLE_RESOLVE_TIMEOUT,
      now: battleSeconds(this.now()),
      sides: {
        a: sideRoster(record.sides.a),
        b: sideRoster(record.sides.b),
      },
    };
    // Gen 3's ruleset is the ordered type table and the packed move pool, plus
    // the field a wild fight opens on (docs/plans/gen3-battle-sheet.md §3).
    if (this.generation === 3) {
      // Ranked, no mod's type has a matchup, and the cart's are the host's for
      // everybody, as TypeShare.merge has it on Red and Gold.
      createOpts.typeTable = TypeShare.RANKED.has(record.mode)
        ? cartChart(rules.typeTable) : rules.typeTable;
      createOpts.movePool = rules.movePool;
      createOpts.terrain = rules.terrain;
      createOpts.weather = rules.weather;
      createOpts.underwater = rules.underwater;
    }
    // Gold's wTimeOfDay, the host's cart clock (cleanBattleRuleset reads it on
    // a Gen 2 hub alone), for MORNING SUN / SYNTHESIS / MOONLIGHT (lib/battle2
    // Turn.create's `opts.timeOfDay`; absent is its link reading).
    if (this.generation === 2) {
      createOpts.timeOfDay = rules.timeOfDay;
    }
    // Gold's wBattleType (K21; cleanBattleRuleset reads it on a Gen 2 hub
    // alone), for the LURE BALL's BATTLETYPE_FISH (lib/battle2 Turn.create's
    // `opts.battleType`; absent reads as no fishing fight).
    if (this.generation === 2) {
      createOpts.battleType = rules.battleType;
    }
    // Red's TypeEffects order (cleanBattleRuleset reads `chartOrder` on a Gen 1
    // hub alone, wave 5), which decides a dual type's effectiveness line and
    // its "doesn't affect" / "missed" -- the last row AdjustDamageForMoveType
    // applied (lib/battle Turn.create's `opts.chartOrder`; absent is its
    // product reading).
    if (this.generation === 1) {
      createOpts.chartOrder = typed.chartOrder;
    }
    const created = this.Turn.attempt(createOpts);
    if (!created.battle) {
      this.log.warn(`mediated battle ${record.id} refused: ${safe(created.reason)}`);
      // Seats are filled and the turn machine still will not fight on this
      // field. Leaving the record in battles with sim = null kept every
      // player marked in a pairing that will never send battle_ready.
      this.failMediatedAssembly(record);
      return false;
    }
    record.sim = created.battle;
    this.shareNpcBags(record);
    this.dumpNpcBags(record);

    /*
     * The npc seats are advertised under their own ids, not hidden behind the
     * host's.
     *
     * They used to be filtered out and the emptied side announced as the host,
     * because the seat was not an id a client could address -- and CoopBattle's
     * `medMap` then had to guess that an advertised id owning no slot on that
     * side meant the ownerless ones. Two seats is one guess too many: with both
     * named, the map is a lookup again and the trainer's second box has a field
     * slot rather than being drawn and never spoken about. Nothing is opened up
     * by naming them, because a choice is attributed to the connection it
     * arrived on and no connection is either of these.
     */
    const ready = {
      battle: record.id,
      mode: record.mode,
      sides: { a: record.sides.a.slice(), b: record.sides.b.slice() },
    };
    // cleanBattleReady refuses an empty side, so a side that somehow lost every
    // seat is announced as the host rather than as a message no client reads.
    if (!ready.sides.b.length && record.hostId) {
      ready.sides.b = [record.hostId];
    }
    if (!ready.sides.a.length && record.hostId) {
      ready.sides.a = [record.hostId];
    }
    this.broadcastBattle(record, 'mmo.battle_ready', ready);
    this.flushBattle(record);
    this.log.info(`mediated battle ${record.id} started (${record.mode})`);
    return true;
  }

  broadcastBattle(record, type, payload) {
    for (const memberId of record.memberIds) {
      const member = this.clients.get(memberId);
      if (member && member.ready) this.send(member, type, payload);
    }
  }

  /*
   * Answer for the trainer, for as long as it owes an answer.
   *
   * The npc seats have no connection to send mmo.battle_choice, so without this
   * every turn of a coop_npc would sit out BATTLE_CHOICE_TIMEOUT and then be
   * auto-picked anyway -- a minute a turn, which is not a battle. The pick is the
   * turn machine's own (first move with PP, at the first living foe), so what
   * happens here is exactly what used to happen a minute later.
   *
   * The loop is what carries the fight forward rather than a retry: filing the
   * last outstanding choice resolves the turn and opens the next one, where the
   * trainer owes again. It is bounded because a machine that opened a turn it
   * cannot close is a hub that stops answering anything, and that is a worse
   * failure than a fight that pauses.
   */
  fillNpcChoices(record) {
    if (!record || !record.sim || record.settled) return false;
    const seats = record.npcIds;
    if (!seats || !seats.length) return false;

    let filed = false;
    const bound = this.Turn.MONS_PER_PARTY * COOP_SIDE * 2;
    for (let pass = 0; pass < bound; pass += 1) {
      let any = false;
      for (const seat of seats) {
        if (record.sim.autoPick(seat)) { any = true; filed = true; }
      }
      if (!any) break;
    }
    return filed;
  }

  flushBattle(record) {
    if (!record || !record.sim || record.settled) return;
    // Before the drain rather than after it: the trainer's answer can be the one
    // that closes the turn, and the events that turn produced have to go out in
    // this same pass or nothing else would send them until somebody else spoke.
    // Nothing here calls back into this function, so the two cannot chase each
    // other.
    this.fillNpcChoices(record);
    // Fighter bags are authoritative after resolve (Turn spends on item use,
    // including NPC auto-pick). Sync the hub sheet and drop holds so we never
    // double-spend with commitBagHolds.
    //
    // On Gen 3 the sheet also follows the sim after every turn that resolved:
    // a turn that resolves and opens the next one inside the same call is back
    // in choice by the time this runs. The older generations keep their
    // behaviour byte for byte. Twin of Hub:flushBattle.
    if (record.sim.phase !== 'choice'
        || (this.generation === 3 && record.bagTurn !== record.sim.turn)) {
      this.syncBagsFromSim(record);
      record.bagTurn = record.sim.turn;
    }
    const events = record.sim.drainEvents();
    for (const event of events) {
      this.broadcastBattle(record, 'mmo.battle_event', event);
    }
    const outcome = record.sim.outcome();
    if (outcome) this.settleMediated(record, outcome);
  }

  tickBattles(nowMs) {
    this.sweepOrphanBattles();
    const now = battleSeconds(
      typeof nowMs === 'number' ? nowMs : this.now());
    for (const record of this.battles.values()) {
      if (!record.sim || record.settled) continue;
      record.sim.tick(now);
      this.flushBattle(record);
    }
  }

  /*
   * The fight this connection is still bound to, or null.
   *
   * SESSION_LEAVE of a live sim keeps battleId through reconnect grace so
   * the player can resume -- and so startSession cannot mint a second match
   * beside the one still ticking. A stale pointer (record gone or already
   * settled) is forgotten here rather than blocking them forever.
   */
  unsettledBattle(client) {
    if (!client || !client.battleId) return null;
    const record = this.battles.get(client.battleId);
    if (!record || record.settled) {
      client.battleId = null;
      return null;
    }
    return record;
  }

  /*
   * Abort a fight whose live members no longer point at it.
   *
   * A stolen seat (connected, battleId elsewhere) is disconnected from this
   * sim so the partner still bound keeps the field -- a drop, not a wipe.
   * Abort only when no connected member still points here *and* at least one
   * connected member was stolen. Everyone dropped is not an orphan: grace
   * must still run toward forfeit. A coop group is the same event, so the
   * abort goes through closeCoopBattle.
   */
  sweepOrphanBattles() {
    const doomed = [];
    for (const record of Array.from(this.battles.values())) {
      if (record.settled) continue;
      let stillBound = false;
      const stolen = [];
      for (const memberId of record.memberIds) {
        const member = this.clients.get(memberId);
        if (!member) continue;
        if (member.battleId === record.id) stillBound = true;
        else if (member.battleId && member.battleId !== record.id) {
          stolen.push(memberId);
        }
      }
      for (const memberId of stolen) {
        if (record.sim && !record.settled) {
          if (record.sim.disconnect(memberId)) this.flushBattle(record);
        }
      }
      if (!record.settled && !stillBound && stolen.length) doomed.push(record);
    }
    for (const record of doomed) {
      if (this.coopBattles.has(record.id)) this.closeCoopBattle(record.id);
      else this.abortMediatedBattle(record, 'gone');
    }
    for (const client of this.clients.values()) {
      if (client.battleId && !this.battles.has(client.battleId)) {
        client.battleId = null;
      }
    }
  }

  /*
   * A connection left the field. Returns true when a live sim started its
   * reconnect grace (the fight continues); false when the record was aborted
   * or there was nothing to leave.
   */
  leaveBattle(client) {
    if (!client || !client.battleId) return false;
    const record = this.battles.get(client.battleId);
    if (!record) {
      client.battleId = null;
      return false;
    }
    if (record.sim && !record.settled) {
      if (record.sim.disconnect(client.id)) this.flushBattle(record);
      return true;
    }
    // Still collecting parties / ruleset: call the fight off.
    this.abortMediatedBattle(record, 'gone');
    return false;
  }

  /*
   * Parties and a ruleset arrived, the turn machine still refused the field.
   * abortMediatedBattle clears battleId; a 1v1 still holds sessionId (busyNow)
   * and a co-op still holds coopBattleId. Those go too, or the seats stay
   * hub-busy waiting for a battle_ready that will never come.
   *
   * `agree` is the phrasebook token the screens already have a sentence for
   * ("The battle was called off.") — `gone` prints as a silent draw.
   *
   * Drop matches/coopMatches before the abort broadcast: RESULT is gated on
   * mediated.sim, then leftover paperwork. A failed assembly never had a sim,
   * so a leftover record would still take a vote.
   */
  failMediatedAssembly(record) {
    if (!record) return;
    const id = record.id;
    const hostId = record.hostId;
    this.matches.delete(id);
    this.coopMatches.delete(id);
    this.abortMediatedBattle(record, 'agree');
    const host = hostId && this.clients.get(hostId);
    if (host && host.sessionId === id) this.endSession(host, 'gone');
    if (this.coopBattles.has(id)) this.closeCoopBattle(id);
  }

  abortMediatedBattle(record, reason) {
    if (!record || record.settled) return;
    if (record.sim) {
      // Force a draw-ish end by disconnecting everyone still owed a grace.
      for (const memberId of record.memberIds) {
        record.sim.disconnect(memberId);
      }
      // Expire grace immediately.
      record.sim.tick(battleSeconds(this.now()) + BATTLE_RECONNECT_GRACE + 1);
      this.flushBattle(record);
      if (record.settled) return;
    }
    record.settled = true;
    // Omit empty winners/losers: Wire.battleOutcome refuses an empty id list,
    // and a refused outcome would leave the client with no way out.
    const abortPayload = {
      battle: record.id,
      outcome: 'draw',
      reason: reason || 'gone',
    };
    this.broadcastBattle(record, 'mmo.battle_outcome', abortPayload);
    this.clearBattle(record);
  }

  settleMediated(record, outcome) {
    if (!record || record.settled) return null;
    record.settled = true;
    /*
     * Present only when there is somebody in them, which is the same rule
     * abortMediatedBattle follows and for the same reason: cleanBattleOutcome
     * refuses an empty id list, so a draw carrying two of them is a message no
     * client reads -- a battle screen with no way out. A null `reason` is
     * omitted on the same grounds.
     */
    const payload = { battle: record.id, outcome: outcome.outcome };
    if (outcome.winners && outcome.winners.length) {
      payload.winners = outcome.winners;
    }
    if (outcome.losers && outcome.losers.length) {
      payload.losers = outcome.losers;
    }
    if (outcome.reason) payload.reason = outcome.reason;
    if (outcome.how) payload.how = outcome.how;
    if (outcome.by) payload.by = outcome.by;
    if (outcome.caught) payload.caught = outcome.caught;
    if (outcome.catcher) payload.catcher = outcome.catcher;
    /*
     * Pay Day coins: side a's total on a knockout win (lib/battle3
     * `_checkOver`; the Gen 1 / Gen 2 referees' `outcome().payDay` from
     * contract K11 of docs/plans/gen12-referee-gaps-fix.md; none under link
     * rules), and on Red on an escape too -- paysDay has the rule. A broadcast
     * is already side a only here: in the three NPC modes every member is a
     * human seated on side a (openMediatedBattle puts the npc seats alone on
     * side b). On a run, side a may be the losers list (the referee calls the
     * side that fled the loser) and is still the side the coins are for.
     */
    if (paysDay(this.generation, record.mode, outcome)) payload.payDay = outcome.payDay;
    this.broadcastBattle(record, 'mmo.battle_outcome', payload);

    // Rank from the intermediator alone -- no dual mmo.result vote.
    const match = this.matches.get(record.id);
    if (match && record.mode === '1v1') {
      this.matches.delete(record.id);
      const winners = payload.winners || [];
      const losers = payload.losers || [];
      if (payload.outcome === 'win' || payload.outcome === 'loss'
          || payload.outcome === 'forfeit') {
        let winnerId = null;
        let loserId = null;
        if (winners[0] === match.a) {
          winnerId = match.a;
          loserId = match.b;
        } else if (winners[0] === match.b) {
          winnerId = match.b;
          loserId = match.a;
        } else if (losers[0] === match.a) {
          loserId = match.a;
          winnerId = match.b;
        } else if (losers[0] === match.b) {
          loserId = match.b;
          winnerId = match.a;
        }
        if (winnerId && loserId && match.aRanked && match.bRanked) {
          const settled = this.board.record(winnerId, loserId, this.now());
          if (settled) {
            this.publishPoints(winnerId, settled.winner.points);
            this.publishPoints(loserId, settled.loser.points);
            this.noteRankChange(settled);
            // The intermediator's settle. `at` is the settlement instant and
            // not `match.endedAt`: a refereed outcome routinely arrives while
            // both players are still in the session, so endedAt is usually
            // unset here -- and where it IS set, the referee's verdict is the
            // moment that matters, not whenever somebody's socket went.
            this.noteMatchSettled(match, settled, this.now());
          }
        }
      }
    } else if (this.coopMatches.has(record.id) && record.mode === 'coop_pvp') {
      // Trust intermediator for team settle: synthesise unanimous reports.
      const coop = this.coopMatches.get(record.id);
      if (coop) {
        const winSet = new Set(payload.winners || []);
        for (const memberId of coop.everyone) {
          coop.reports.set(memberId,
            winSet.has(memberId) ? 'win' : 'loss');
        }
        // If draw/forfeit unclear, leave reports alone and drop paperwork.
        if (payload.outcome === 'draw') {
          this.coopMatches.delete(record.id);
        } else {
          this.settleCoopMatch(record.id);
        }
      }
    }

    this.clearBattle(record);
    return payload;
  }

  clearBattle(record) {
    if (!record) return;
    for (const memberId of record.memberIds) {
      const member = this.clients.get(memberId);
      if (member && member.battleId === record.id) member.battleId = null;
    }
    // Dropping the record drops bags with it: a client sheet for this fight,
    // never a hub inventory.
    this.battles.delete(record.id);
  }

  // ------- ranked PVP

  /*
   * Finished battles nobody ever agreed on. Dropped rather than guessed at:
   * one report is not a result, and a hub that kept them would grow a table
   * of unfinished arguments for as long as it ran. Swept when a new battle
   * starts rather than on a timer, because that is the only moment the table
   * can grow and there is no interval to unref here.
   */
  sweepMatches() {
    const now = this.now();
    for (const [id, match] of this.matches) {
      if (match.endedAt && now - match.endedAt > RANK_REPORT_GRACE_MS) {
        this.matches.delete(id);
      }
    }
  }

  /*
   * Tell the whole hub what somebody is worth now. Broadcast with no
   * exception, so the player it is about hears it too: their own score is
   * not in their own roster, and a menu that only updated for other people
   * would be the one place the number was stale.
   */
  publishPoints(clientId, points) {
    const client = this.clients.get(clientId);
    if (!client) return;
    client.points = points;
    this.broadcast('mmo.rank', { id: clientId, points: cleanPoints(points) });
    this.noteRosterChange();
  }

  /*
   * Score a battle, but only once both sides have said the same thing about
   * it.
   *
   * **This is the whole anti-cheat story, and it is deliberately small.** A
   * result is a claim by a stranger's process; the only cheap thing that
   * makes it worth more is a second, independent claim that agrees. So a
   * lone report scores nothing and two reports that disagree score nothing.
   *
   * What that leaves open is stated rather than papered over: a ranked
   * mid-battle drop after reconnect grace is a forfeit loss scored via the
   * intermediator (settleMediated), not a dual-report draw. A link battle
   * still draws when the connection dies with no witness -- paying for one
   * would pay for pulling the cable out.
   */
  settleMatch(id) {
    const match = this.matches.get(id);
    if (!match) return null;
    const first = match.reports.get(match.a);
    const second = match.reports.get(match.b);
    if (!first || !second) return null;

    this.matches.delete(id);

    let winner = null;
    let loser = null;
    if (first === 'win' && second === 'loss') {
      winner = match.a;
      loser = match.b;
    } else if (first === 'loss' && second === 'win') {
      winner = match.b;
      loser = match.a;
    } else {
      return null;
    }

    if (!match.aRanked || !match.bRanked) return null;

    const settled = this.board.record(winner, loser, this.now());
    if (!settled) return null;

    this.publishPoints(winner, settled.winner.points);
    this.publishPoints(loser, settled.loser.points);
    this.log.info(`ranked: ${safe(settled.winner.name)} ` +
      `${settled.winner.points} (+${settled.winner.gained}) beat ` +
      `${safe(settled.loser.name)} ${settled.loser.points} ` +
      `(-${settled.loser.lost})`);
    this.noteRankChange(settled);
    // One of the two points a result is known to be real: both sides agreed
    // and both were ranked. `settleMediated` is the other -- the referee said
    // so -- and both hand the ledger its line through `noteMatchSettled`,
    // which owns the shape so the two can never write different records.
    // When it ended: the moment the session came down, or -- for a pair that
    // both reported before either left the session, which is a normal race and
    // not an error -- the moment it settled, which is now. Never null: a
    // history line whose timestamp is missing is a line no reader can sort or
    // print.
    this.noteMatchSettled(match, settled, match.endedAt || this.now());
    return settled;
  }

  /*
   * The board moved: a rating changed. Whoever owns the file is told, and
   * whatever they do about it is their business -- the board in memory is
   * already correct, so a hook that throws is a full disk and not a lost
   * result.
   *
   * `settled` is the match that moved the ratings, or null when only the
   * board was touched without a finished fight.
   */
  noteRankChange(settled) {
    if (!this.onRankChange) return;
    try {
      this.onRankChange(settled || null);
    } catch (err) {
      // Persistence is somebody else's problem and must not cost the
      // players their result: the ratings are already correct in memory.
      this.log.warn(`could not record a rank change: ${safe(err.message)}`);
    }
  }

  /*
   * A battle finished and was paid. Guarded exactly like noteRankChange, and
   * for exactly the same reason: the ratings are already correct in memory
   * and the players have already been told, so a listener that throws is a
   * line missing from a log file, never a lost result.
   */
  noteMatchSettled(match, settled, at) {
    if (!this.onMatchSettled) return;
    /*
     * **The one definition of a history line, and the reason this builds it
     * rather than taking one.**
     *
     * Two call sites reach the ledger -- `settleMediated` (the referee said
     * so) and `settleMatch` (both sides agreed) -- and each used to spell the
     * record out itself, byte-identical apart from the timestamp. Only one of
     * the two was ever under test, so a field added or dropped on that side
     * alone would have gone out silently and the ledger would have carried two
     * shapes.
     *
     * That is not a hypothetical about a private object: `history.jsonl` is
     * append-only, operator-facing, and read back by `lib/cli.js:historyRecord`
     * -- which renders `NAME #abcd` from `id` (PROTOCOL 16) so two players
     * called ASH are told apart. A path that stopped emitting `id` would not
     * write a tidier line, it would write an ambiguous one, and only for
     * battles settled that particular way.
     *
     * `at` stays a parameter because the two sites genuinely disagree about it
     * and both are right; everything else is fixed here. Nothing else is
     * added: this file is persisted, so `key`, internals and whole battler
     * sheets stay out of it. `rank.test.js` and `server.test.js` both pin the
     * exact key set.
     */
    const side = (entry, movedKey, moved) => ({
      id: entry.key,
      name: entry.name,
      points: entry.points,
      [movedKey]: moved,
    });
    const record = {
      at,
      startedAt: match.startedAt,
      repeats: settled.repeats,
      winner: side(settled.winner, 'gained', settled.winner.gained),
      loser: side(settled.loser, 'lost', settled.loser.lost),
    };
    try {
      this.onMatchSettled(record);
    } catch (err) {
      this.log.warn(`could not record a settled match: ${safe(err.message)}`);
    }
  }

  /*
   * The top ten, as the hub ranks them. Every row goes out through the same
   * sanitisers a client will read it with, so a name or a sprite that would
   * not survive the trip is fixed here rather than silently dropped there.
   */
  leaderboard() {
    return this.board.top(RANK_TOP).map((row) => {
      const out = {
        name: row.name,
        sprite: cleanSpriteId(row.sprite) || defaultSpriteFor(this.generation),
        points: cleanPoints(row.points),
      };
      const id = cleanPlayerId(row.id);
      if (id) out.id = id;
      return out;
    });
  }

  // ------- entry point

  handle(id, msg) {
    const client = this.get(id);
    if (!client) return;
    if (!msg || typeof msg !== 'object' || typeof msg.type !== 'string') return;
    const handler = handlers[msg.type];
    if (!handler) return;
    try {
      handler(this, client, msg);
    } catch (err) {
      this.log.warn(`handler ${safe(msg.type)} failed for ${id}: ` +
        `${safe(err.message)}`);
    }
  }
}

// PROTOCOL is exported so the suites speak the current dialect by naming it
// rather than by carrying a hardcoded number that has to be found and edited
// in six places every time it moves.
module.exports = {
  Relay, parseLine, presenceOf, PROTOCOL, SPRITE_GATE_MS, DEFAULT_SPRITE,
  DEFAULT_SPRITE_GEN2, DEFAULT_SPRITE_GEN3, defaultSpriteFor,
  FRIEND_HOLD_MS, FRIEND_HOLD_PER_NAME, FRIEND_HOLD_MAX,
  // The learn rules, twin of Hub.lua's M.movesetDeltaOk / M.nextMoves12 /
  // M.learnTo (exported there for the solo path's referee).
  movesetDeltaOk, nextMoves12, learnTo,
};
