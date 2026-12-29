-- The turn machine (Gen 2 scaffold): choices in, events out, and one party deciding.
--
-- Light port of BattleSim/Turn.lua onto BattleSim2 formulas.  Public API matches
-- Gen1 Turn (`create`, `submitChoice`, `tick`, …).  Sheet stats are
-- atk/def/spe/spa/spd (Sp.Def); legacy spd+spc still accepted on ingest.
-- Damage/crit/accuracy/status draws use Gen2 rules.  Crystal EFFECT_* names
-- map onto the shared Gen1 effect-id handlers in Effects.idOf (so Leer /
-- Hypnosis / Screech actually resolve), and the Gold-native scripts -- the
-- SP. DEF / ACCURACY drop hits, the stat-raising hits, FLAME WHEEL, SACRED
-- FIRE, STOMP, TWISTER, SNORE's flinch, THUNDER, TRI ATTACK, GUST, EARTHQUAKE
-- and SKY ATTACK, then SLEEP TALK, LOCK-ON, SAFEGUARD and TOXIC -- have ids
-- of their own (Effects.lua 87..105); Thief is keyed
-- on its move id.  Traps, rampages, Pay Day, Mirror Move, Leech Seed and the
-- damage tail follow pokecrystal too (docs/plans/gen12-referee-gaps-fix.md).
--
-- Wave 4 (R2d) runs the status and field scripts (Effects.lua 133..157):
-- ATTRACT, BATON PASS, BELLY DRUM, CONVERSION2, CURSE, DESTINY BOND, ENCORE,
-- FORESIGHT, HEAL BELL, MEAN LOOK / SPIDER WEB, NIGHTMARE, PAIN SPLIT, PERISH
-- SONG, PSYCH UP, RAPID SPIN, SKETCH, SPIKES, SPITE, the SP. DEF rows
-- (AMNESIA), SWAGGER, TELEPORT and SKULL BASH's Defense raise; Gold's own
-- MIMIC, DISABLE, REST / the HP-full heal and the status commands' failure
-- lines; the computer's status cures' bug; Mysteryberry against a MIMIC'd
-- slot.
--
-- The referee-gaps run's wave 3 (R2c) gave the Gold-only scripts ids of their
-- own (Effects.lua 106..132) and runs their commands: RETURN / FRUSTRATION,
-- HIDDEN POWER, FLAIL / REVERSAL, MAGNITUDE, PRESENT, TRIPLE KICK, FURY
-- CUTTER, ROLLOUT and DEFENSE CURL, BEAT UP, PURSUIT, FALSE SWIPE, FUTURE
-- SIGHT, PROTECT / DETECT / ENDURE, COUNTER / MIRROR COAT, the weather (RAIN
-- DANCE, SUNNY DAY, SANDSTORM, the damage and THUNDER / SOLARBEAM / FreezeTarget
-- / the time-of-day heals reading it) and the fixed-damage rows Gold names
-- apart (LEVEL_DAMAGE, PSYWAVE).  Weather is field state (`self.weather`); it
-- speaks in the cart's `msg` lines and has no event kind.  Known gaps left for
-- follow-up: Wire spa/spd event fields (T2c).  Badge boosts are not a gap: Crystal's stat and type
-- rules apply to side a against the computer (BADGE_MODES,
-- Effects.badgeBoost / badgeTypeBoost).  Nor is the damage step: the battle
-- stats (stage, badge, burn / paralysis), the crit stage rule, TruncateHL_BC
-- by cart family (K6), per-side screens, the confusion self-hit, typeless
-- Struggle and move priority all follow pokecrystal (docs/plans/
-- gen12-referee-fidelity.md); where the Gold engine port reads otherwise, the
-- cart wins.  Nor are held items (Items.lua: the static rules, keyed on the
-- sheet's hold effect), obedience (`_obey`) or the flinch reset (`_openTurn`),
-- nor Rage: Gold's is a counter built by the foe's hits and multiplied into
-- Rage's own damage (`_buildRage`, `_resetRage`, Damage `rageCount`), with no
-- lock-in and no Attack stage -- Gen 1's rule is not the cart's here.
--
-- The formula modules beside this one each answer a single question with no
-- memory.  This is the thing that holds the fight: it owns the field, the
-- clock, the RNG stream and the order the questions get asked in, and it is
-- the only file in src/BattleSim2/ with state.
--
-- **The RNG order is the contract.**  The twin under server/lib/battle/ has to
-- consume draws at exactly the same points or the same seed produces a
-- different fight, so every draw site is spelled out here and every one of
-- them is conditional in a way both runtimes can reproduce:
--
--   1. Quick Claw bytes: in each priority bracket two or more fighters share,
--      one byte per Quick Claw holder (side b's first, then side a's, each in
--      field order) until one fires, then
--      a speed tie-break byte, one per group of actors in the same priority
--      bracket, Quick Claw standing and speed -- a recharging seat and a
--      storing Bide among the actors (R2b: DetermineMoveOrder compares their
--      wCurPlayerMove);
--   2. the gate bytes of each actor, in CheckTurn's order (`_runGates`): one
--      for a sleeping monster (a frozen one draws none and never thaws
--      there), then one for a confused one, then one for a paralysed one --
--      each only when the monster has that status and no earlier gate (a
--      flinch, a self-hit, the disabled move) stopped it; a storing Bide runs
--      them too;
--   3. the obedience bytes of a traded monster over its badge cap, on a
--      `badgeRules` seat (`_obey`, BattleCommand_CheckObedience's own draws,
--      each only when reached);
--   4. per move that is actually used: METRONOME's pick (redrawn on a move
--      the user knows) and SLEEP TALK's slot bytes (redrawn on an excluded
--      one) ahead of the called move's own; a rampage's confusion byte (the
--      last of its turns, BattleCommand_CheckRampage, none under its own
--      side's SAFEGUARD) or THRASH's turn-count byte (its first turn, ahead
--      of `checkhit`, so on a miss too); the crit byte and the damage roll
--      where the script puts them (before the accuracy byte for most -- see
--      the wave-3 paragraph below); the accuracy byte -- a BattleRandom
--      byte under the cart's accuracy byte, none at 255, none for a script
--      with no `checkhit`, and none when `.DreamEater` / `.Protect` /
--      `.DrainSub` / `.FlyDigMoves` or OHKO's level and matchup gates
--      stopped the move first; the `effectchance` byte, right after it and
--      hit or miss, for a script that runs one there and no substitute
--      standing (Effects.drawsEffectChance -- on a FLY / DIG miss too); then
--      per hit a Focus Band byte on a holder (none behind ENDURE), and the
--      looping scripts' next crit and roll,
--      MULTI_HIT's count byte (or two) or TRIPLE KICK's after the first hit
--      when the target still stands; then the move's tail -- DEFENSE_DOWN_HIT's second
--      `effectchance` byte, the computer's StatDown byte, TRI ATTACK's own
--      `effectchance` byte and its loop's bytes, the confusion side effect's
--      turn byte, TRAP_TARGET's count byte -- and the King's Rock byte, in
--      that order, none of them drawn when an earlier step ended the move (a
--      missed move draws no crit byte; a knocked-out target no tail).  The
--      StatDown byte (BattleCommand_StatDown's `.ComputerMiss`,
--      Effects.statDownGate) is a side b seat's in a fight against the
--      computer, for a stat-down move but MUD-SLAP / OCTAZOOKA -- a primary
--      one right after its accuracy byte, hit or missed (`_statDownAfterMiss`),
--      a *DownHit in its tail, through a substitute too -- and never into Mist
--      or at -6.
--
-- Between turns, HandleDefrost draws one byte per frozen monster the freeze
-- did not land on that turn (`_heldDefrost`), after Mysteryberry -- for a
-- successor too, at the replace phase's close (`_closeReplace`).
--
-- **The referee-gaps run's wave 3 (R2c) put every draw at the cart's point**,
-- which moved the order above for most moves:
--
--   * CheckHit is the cart's byte domain (Accuracy.lua): a byte of 255 after
--     the levels and Bright Powder draws nothing, every other check one
--     BattleRandom byte -- never a percent roll -- and a script with no
--     `checkhit` (Effects.NO_CHECKHIT) never reaches it at all;
--   * a damaging script's `critical` (a byte unless its power is 0) and
--     `damagevariation` (a byte unless the damage is under 2) are drawn where
--     the script puts them: BEFORE `checkhit` for NormalHit and every script
--     shaped like it (a miss still spends both); after it for RAGE, ROLLOUT,
--     FURY CUTTER and THUNDER (the crit before, the roll after); after it
--     for THRASH, the traps, PRESENT and the looping scripts (MULTI_HIT,
--     DOUBLE_HIT, TWINEEDLE, TRIPLE KICK, BEAT UP) -- whose first pass is
--     drawn on a miss too; never for the ConstantDamage scripts (SUPER FANG,
--     the static and level damage, PSYWAVE's own loop) or REVERSAL's roll;
--   * CheckTurn draws no byte for sleep, and full paralysis is a byte under
--     63; SleepTarget's count loops to 2..7; the Disable count ticks inside
--     CheckTurn;
--   * the new scripts' own draws: MAGNITUDE's and PRESENT's bytes after the
--     crit, TRIPLE KICK's count after its first kick, PROTECT / ENDURE's
--     ProtectChance byte(s), PSYWAVE's loop, FUTURE SIGHT's roll and accuracy
--     byte between turns, and BEAT UP's crit and roll per member.
--
-- **The referee-gaps run's wave 4 (R2d) moved more, each the cart's:**
--
--   * the crit is one byte against CriticalHitChances (17, 32, 64, 85, 128)
--     and the damage roll is DamageVariation's rejection loop (a rotated byte
--     redrawn under 217, x/255) -- as many bytes as the loop takes, where a
--     roll was one draw;
--   * METRONOME's `.GetMove` draws a byte that IS a move number, redrawn at 0,
--     past NUM_ATTACKS, on a number the pool does not hold and on a known one;
--   * the status commands draw where theirs do: the computer's
--     `.CheckAIRandomFail` byte in SleepTarget / Poison / Paralyze (not on a
--     player's seat, not while the target is still locked on), DISABLE's
--     2..8 loop, ENCORE's count, SPITE's 2..5, CONVERSION2's type loop,
--     TELEPORT's level loop, SWAGGER's confusion byte; CheckTurn's
--     infatuation byte after the confusion one;
--   * ResidualDamage (poison / burn, LEECH SEED, NIGHTMARE, CURSE) runs right
--     after each seat's own turn -- the seats not using a move first -- and,
--     in a fight of one seat a side, a faint ends the turn's moves and
--     residuals (`_sequenceOver`), as Battle_PlayerFirst / _EnemyFirst leave
--     for the faint's handler; HandlePerishSong and HandleEncore join the
--     between-turn block.
--
-- **The referee-gaps run's wave 5 (R2e) added, each the cart's:** CONVERSION's
-- `and 3` pick loop (`_conversion`); ROAR / WHIRLWIND's level loop in a wild
-- fight and its `and 7` party loop in any other (`_forceSwitch`, after the
-- accuracy byte); a coop_wild RUN's TryToRunAwayFromBattle byte (`_tryRun`);
-- and the computer's switch or item takes the place in the move order its
-- move gave it -- since the remaining-gaps run (K16) AI_SwitchOrTryItem's,
-- decided after DetermineMoveOrder's bytes for the move AIChooseMove chose
-- (`_aiSwitchesAndItems`).  One went away: a
-- confusion whose count runs out snaps out with no byte (CheckTurn's `dec /
-- jr nz, .confused`).
--
-- Nothing else rolls.  Residuals, switches, the bag, the between-turn held
-- items, rage and the clock are all deterministic, so a battle replays from its
-- seed plus the choice log -- and a fight with no held item, no traded monster
-- and no priority move draws what it drew before any of them existed, but for
-- three changes the cart's order made on purpose: a flinched sleeping or
-- frozen monster now draws its status gate first (sleep and freeze come
-- before the flinch in CheckTurn); a move Metronome or Mirror Move called no
-- longer runs the gates a second time; and the paralysis byte now follows the
-- confusion byte and the disabled-move check (CheckTurn's last gate), so a
-- paralysed, confused monster draws them in the other order and draws no
-- paralysis byte on a self-hit or on its disabled move.  A Thief sheet with
-- its real 100% chance draws the side-chance byte it always drew; Thief now
-- obeys it.  The computer's stat-down moves draw the StatDown byte (item 4)
-- on top: only a fight against the computer whose side b uses one moves.
-- The referee-gaps run (docs/plans/gen12-referee-gaps-fix.md) moved more, each
-- the cart's: below / nextInt read the RNG's high bits (K12), `effectchance`
-- moved up to right after the accuracy byte and is drawn on a miss and at
-- chance 0 (EARTHQUAKE, SKY ATTACK), multi-hit moves draw their crit and roll
-- per hit and MULTI_HIT's count after the first, THRASH draws its count before
-- `checkhit` and its confusion on its last turn, a trap's count is 3..6, and
-- TRI ATTACK / DEFENSE_DOWN_HIT draw their own bytes.
--
-- **Policies chosen where Gen 1 had no answer**, each one written down because
-- the two runtimes have to pick the same one:
--
--   * *Turn order* is pokecrystal's DetermineMoveOrder widened to a field:
--     the priority bracket first (Effects.movePriority, GetMovePriority's
--     table), then a Quick Claw that fired in it (`.equal_priority`; at most
--     one per bracket, `_quickClaws`), then Speed (the battle stat: stage,
--     badge, paralysis), then the tie-break below.  Switches and items are not
--     in it -- they resolve before any move, as the cart's `.use_move` puts a
--     player who is not fighting first.  A recharging seat and a storing
--     Bide are (R2b): the cart orders them by the move they keep in
--     wCurPlayerMove, so they roll their Quick Claw and their speed tie.
--   * *Speed ties* break on a single RNG byte per tied group: below 128 the
--     side-a member goes first, otherwise the group reverses.  One draw per
--     group rather than per pair, so a 2v2 with four equal speeds costs one
--     byte on both runtimes.  A group is one bracket at one Speed, so a fight
--     with no priority move groups -- and draws -- exactly as Speed alone.
--   * *Running* is mode-gated, the same way Teleport is.  wild / coop_wild
--     flee (the runner loses with reason `run`); 1v1 / coop_pvp is a
--     concession, same bookkeeping, and both sides running is a draw;
--     coop_npc -- and any other non-wild non-pvp mode -- emits the trainer
--     refusal and does not finish, so a gym cannot be forfeited by pressing
--     RUN.  Mirrored: the policy reads the same from either seat.  A
--     coop_wild runner rolls TryToRunAwayFromBattle's odds first (wave 5,
--     `_tryRun`, M.RUN_ROLL_MODES): a SMOKE BALL, its own try counter, one
--     byte, "Can't escape!" and the turn spent on a miss.  Solo's `wild` is
--     rolled by its client before the run is filed.
--   * *Items* apply a hand-authored Gen1 heal/status table by id (Potion,
--     Full Restore, Revive, Ether, …) — locked twin of public amounts, not a
--     port of engine ItemEffects. Unknown ids announce "But it failed!" and
--     still spend the turn. Bags are client claims (sheet trust locked; hub
--     has no ROM inventory truth); PROTOCOL 15 holds/spends mid-fight only.
--   * *Forced lock-in* (recharge, a charge's release, a rampage, Bide) fills
--     choices on `_openTurn` so the mediated path never opens a menu the
--     cartridge would withhold; a turn where *nobody* still owes waits for the
--     next `tick` before resolving so clients see a turn boundary for
--     wait-lines / anim pacing.  A trap is no lock-in on Gold: the wrapped seat
--     is asked (and refused a switch), the trapper is free, and HandleWrap's
--     sixteenth is the residual.
--   * *Status moves* run through Effects.lua. Metronome picks from host-uploaded
--     `metronomePool` on the ruleset (from MediatedBattle.snapshotRuleset);
--     without a pool it says "But nothing happened".
--   * *Physical / Special* follow Gen1 type categories via host-uploaded
--     `specialTypes` on the ruleset (indices into the uploaded chart). Absent
--     specialTypes keeps every damaging move on atk/def.
--   * *Type names* ride on the ruleset as `typeIds`, the chart's axis in
--     order (`typeIds[i + 1]` names type index i), because the badge type
--     boost is keyed by type and a move only carries an index; the side
--     effects read it too, for POISON (a Poison type is never poisoned by
--     one) and NORMAL (a Normal move's burn or freeze never meets the
--     same-type return).  Absent typeIds, no move's type can be named: no type
--     boost fires, a side effect poisons a Poison type, and burn and freeze
--     compare the move's type index with the target's alone.
--   * A *faint sends the next living monster in party order*, immediately and
--     without asking.  The original stops and asks; asking here would mean a
--     second kind of choice phase with its own deadline and its own forfeit
--     rule, and a fight that can hang between two turns is a worse v1 than one
--     that picks in party order.
--   * *Residuals* (ResidualDamage) come right after each seat's own turn, in
--     the turn's order (wave 4), which the cart does per monster
--     (Battle_PlayerFirst / _EnemyFirst).  A fight of one seat a side is the
--     cart's exactly; a 2v2 has no analog, and the rule widens per seat (wave
--     5): a player's switch, item or refused RUN is a turn taken first
--     (DetermineMoveOrder's `.player_first`, no draw) -- its residual comes
--     there, in field order, after every switch and item has landed; a seat
--     whose PURSUIT a switch spent, and the computer's switch or item, keep
--     the slot their move order gives them (`_resolveFights`' `spent` and
--     `idle` actors: the computer's ordered as a BASE_PRIORITY move at its
--     outgoing monster's Speed and Quick Claw, read before it acts, since
--     this referee's computer picks no move when it switches); and in a 2v2
--     every seat still acts and takes its residual after a faint (only a
--     fight of one seat a side ends the turn there, `_sequenceOver`).
--   * *Faint checks* (wave 5) are the cart's: a monster a seat's turn knocks
--     out -- its move's hit, recoil, crash or self-hit, EXPLOSION's user, a
--     DESTINY BOND -- stands at 0 HP through the rest of the turn routine
--     (K19 of docs/plans/gen12-referee-remaining-gaps.md: drain, PAY DAY,
--     THIEF, the bond's line all come first) and faints at the check after
--     it; a ResidualDamage step's knockout faints after that step's line; and
--     a monster SPIKES or PERISH SONG takes to 0 stands until the next check
--     (`_checkFaints`: after each seat's turn, at its own ResidualDamage, and
--     before and after each faint-checked routine of the between-turn block)
--     -- so PERISH SONG tells every count before anyone faints, and a
--     successor that came in at the turn's last check stands into the next
--     turn (`_closeReplace`): the cart's "0 HP and not fainted" bug,
--     LEFTOVERS lifting it and its own move first included.
--   * A *human seat's timeout* auto-picks with bag cures & heals (≤50% HP),
--     X-items, SE damage, status / setup reading, and SE bench switches
--     (`_autoChoice`: the mod's rule for a player who did not answer, not a
--     cart behaviour) -- and the fight continues.  It does not end the
--     battle -- the player who went to make a sandwich loses a turn, not the
--     match.
--   * *The computer's seats* choose as the cart does (contract K16 of
--     docs/plans/gen12-referee-remaining-gaps.md; `_computerChoice`), never
--     by that heuristic and never from a bag.  A trainer's (`isTrainerSeat`)
--     move is AIChooseMove's (AiMove.lua, the K16 `aiFlags` layers -- none
--     stated is flags 0), with ParseEnemyAction's overrides after it: an
--     ENCORE's move, Struggle when `.continue` finds no usable slot, and
--     otherwise the AI's slot as chosen -- a disabled or empty one included,
--     which CheckTurn / DoTurn's `.out_of_pp` then fail, as on the cart.  Its
--     switch or item is AI_SwitchOrTryItem's (AiSwitch.lua) at the head of
--     Battle_PlayerFirst / Battle_EnemyFirst (`_resolveFights`), and its
--     successor after a faint FindMonInOTPartyToSwitchIntoBattle's
--     (`_resolveSwitches`, once side a's successors are out).  A wild
--     monster's move is ParseEnemyAction's `.loop2` (`_wildPicks`).
--     AIChooseMove's draws are BattleTurn's, right after HandleBerserkGene's
--     (`_aiChooseMoves` in `_openTurn`), for every trainer seat -- one
--     answered through `submitChoice` (a script's move, a solo client's)
--     too: the filed move stands, the cart's draws are taken all the same.
--     The seat's answer is filed by `autoPick` (a hub's NPC seat, a solo
--     fight's) or the timeout sweep.  A link fight has no computer seat, so
--     no AI.  In a 2v2 each computer seat runs its own AI against "the
--     player" = the seat its move targets (`_autoTarget`, drawn first on the
--     aim stream), else the seat across from it (`_aiFoe`).
--   * *Struggle* when no move but a DISABLEd one has PP, decided as the FIGHT
--     is chosen (`noUsableMoves`, `choice.struggle`; a slot emptied after the
--     choice is `.out_of_pp`'s, FX-R2): synthetic STRUGGLE (power 50),
--     no PP spent, recoil floor(damage/4) minimum 1 after a hit
--     (BattleCommand_Recoil), and typeless: pokecrystal BattleCommand_Stab
--     opens with `cp STRUGGLE / ret z`, so the weather step, DoBadgeTypeBoosts,
--     STAB and the whole matchup loop are skipped -- it hits a Ghost, takes no
--     STAB and no badge type boost, and says nothing about effectiveness.
--     Its row in data/moves/moves.asm is still NORMAL, which is the type
--     DamageCalc's type-boost item scan reads (STRUGGLE.typeId).  Struggle is
--     the move a top-level `_useMove` resolves to for that choice; a
--     move Metronome or Mirror Move *calls* is never Struggle, so a call made
--     with the last PP takes no recoil.
--   * The choice clock is *suspended while anybody is disconnected*, because
--     the grace timer is already counting for that player and two deadlines
--     racing would decide the match on whichever fired first.  `submitChoice`
--     also refuses a seat whose `connected` is false until `reconnect()`, so a
--     socket that is still delivering (SESSION_LEAVE) cannot resolve turns
--     through the pause.  `_maybeResolve` waits on the same flag, so a leftover
--     or forced fill from before the drop cannot complete the turn while anyone
--     is away; `reconnect()` asks it again.
--
-- Nothing here raises.  Bad input is refused with a nil-plus-reason from
-- `create` or a plain `false` from `submitChoice`, because every caller is
-- downstream of a mod callback where a bare error() is a loader rule
-- violation -- and a fight that stops mid-turn is worse than one that declines
-- a malformed choice.
--
-- No love, no engine modules, no mod facade.

local need = ...

local Damage   = need("BattleSim2/Damage")
local Accuracy = need("BattleSim2/Accuracy")
local Crit     = need("BattleSim2/Crit")
local Status   = need("BattleSim2/Status")
local MoveExtra = need("MoveExtra")
local Effects  = need("BattleSim2/Effects")
local Rng      = need("BattleSim2/Rng")
local Events   = need("BattleSim2/events")
local Items    = need("BattleSim2/Items")
-- The computer's own choices (contract K16): AIChooseMove and ParseEnemyAction's
-- wild pick, AI_SwitchOrTryItem and FindMonInOTPartyToSwitchIntoBattle.
local AiMove   = need("BattleSim2/AiMove")
local AiSwitch = need("BattleSim2/AiSwitch")

local M = {}

-- A battler's name as the cart's `<USER>` / `<TARGET>` prints it: its side's
-- mark before it (contract K17, Effects.name).
local nameOf = Effects.name

local floor, max, min, abs = math.floor, math.max, math.min, math.abs

M.VERSION = 1

-- Mirrored from Config rather than required, for the reason in events.lua:
-- this directory runs where Config does not.
M.MONS_PER_PARTY      = 6     -- Config.BATTLE_MON_MAX
M.FIGHTERS_PER_SIDE   = 3     -- Config.COOP_SIDE
M.CHOICE_TIMEOUT      = 60    -- Config.BATTLE_CHOICE_TIMEOUT
M.RECONNECT_GRACE     = 60    -- Config.BATTLE_RECONNECT_GRACE
M.RESOLVE_TIMEOUT     = 30    -- Config.BATTLE_RESOLVE_TIMEOUT

-- Below this the side-a member of a tied group moves first.
M.TIE_BREAK_ROLL = 128

-- Where the aim stream starts, relative to the battle's own seed.  See
-- `_autoTarget`: the referee's choice of *whom* to swing at is drawn from a
-- second generator so that adding it moved no roll in the first one, and a
-- second generator started on the same number would be the same sequence
-- read twice -- every aim would echo a damage roll.  The offset is arbitrary
-- and load-bearing only in that both runtimes use it.
M.AIM_SEED_OFFSET = 1597334677

M.MODES = {
  ["1v1"] = true, coop_npc = true, coop_pvp = true, wild = true, coop_wild = true,
}
M.SIDES = { "a", "b" }

-- The modes an uploaded `badges` set counts in, and the one side it counts on.
--
-- The fights against the computer, on the player's seats, because that is the
-- only place the cart applies its badge boosts at all: pokecrystal's
-- BadgeStatBoosts (engine/battle/core.asm) opens with `ld a, [wLinkMode] /
-- and a / ret nz`, returning before it reads a badge in any link battle, and
-- raises wBattleMon -- the player's monster -- and nothing else; the engine's
-- port says the same (gen1recomp src/battle/gen2/Battle.lua:811-815, "never
-- the enemy and never in link"), and DoBadgeTypeBoosts (engine/battle/
-- misc.asm:146) boosts only the player's own move.  1v1 and coop_pvp are
-- link battles in everything but the cable, so both sides fight them
-- unboosted.  Side b of the other three is the synthetic wild / trainer seat
-- (see EXP_MODES on `_awardExp`), which no cart boosts, so a set uploaded
-- for it is a confused or a hostile client and is dropped the same way.
--
-- The referee is the gate rather than the client or the hub: a client can
-- forge an upload and a hub passes `badges` through untouched, and this is the
-- one place both hubs and solo share.  It is applied once, in `create`, where a
-- seat's set is copied -- every reader after that (`_speedOf`, both ends of the
-- damage step, the type boost, the confusion self-hit) sees nil and needs
-- no gate of its own.
M.BADGE_MODES = { wild = true, coop_wild = true, coop_npc = true }
M.BADGE_SIDE = "a"

-- The mod's link battles: the two modes where both seats are people, which
-- the cart would have fought over the cable.  Read where pokecrystal reads
-- `wLinkMode == LINK_COLOSSEUM` -- TruncateHL_BC's single pass
-- (Damage.truncateStats) -- and nowhere else yet.
M.LINK_MODES = { ["1v1"] = true, coop_pvp = true }

-- The cart lineages whose rules differ (contract K6): `family` on a side entry,
-- stamped by the hub from the hello `version` it admitted (gold / silver ->
-- "gs", crystal -> "crystal"; never read off the wire) and by solo from
-- Gen.family().  The fight reads it off side a's first fighter, and an absent
-- or unknown one is Gold / Silver's.  TruncateHL_BC is the rule that reads it
-- (`_onePassTruncate`): every held-item, obedience and flinch rule in this
-- file is the same routine on both carts (each one diffed against pokegold).
M.FAMILIES = { gs = true, crystal = true }
M.DEFAULT_FAMILY = "gs"

-- Berserk Gene's confusion when the seat's last confusion count ran out:
-- HandleBerserkGene sets SUBSTATUS_CONFUSED and never writes the count, and
-- CheckTurn's `dec [hl]` on a 0 count wraps to 255 -- 256 checks before it
-- snaps out (docs/bugs_and_glitches.md).
M.BERSERK_CONFUSION = 256

-- Guard on the cart's rejection-sampling loops (`.rand1`, `.rand2`,
-- `.RandomMove`, `.Nap`), which redraw until a byte lands in range.  Each is
-- won within a handful of draws; the guard only keeps a referee that must never
-- hang from trusting that, and both runtimes stop at the same count.
M.REDRAW_LIMIT = 1024

-- The highest level a K9 level-up may report (Wire.LEVEL_MAX, MAX_LEVEL).
M.LEVEL_MAX = 100

-- wTimeOfDay's three readings the time-of-day heals compare (MORN_F, DAY_F,
-- NITE_F; Effects.HEAL_TIME) -- a create option, which the Gen 2 ruleset's
-- `timeOfDay` carries (wave 4: Wire / sanitize keep it, both hubs pass it
-- to `create`, the client stamps it); nil reads as matching.
M.TIMES = { morn = true, day = true, nite = true }

-- The bag's status cures whose healing action is %11111111 (data/items/
-- heal_status.asm's HEAL_ALL rows; FULL RESTORE's own path clears it
-- already): HealStatus's `cp %11111111` clears the player's battle monster's
-- confusion with them (wave 4).
M.CURES_CONFUSION = { FULL_HEAL = true, HEAL_POWDER = true, MIRACLEBERRY = true }

-- NUM_ATTACKS (constants/move_constants.asm, Gold and Crystal): METRONOME's
-- `.GetMove` redraws a byte past it (`cp NUM_ATTACKS + 1 / jr nc`).
M.NUM_ATTACKS = 251

-- PERISH SONG's `ld a, 4` (BattleCommand_PerishSong): HandlePerishSong takes
-- one off at each turn's end and faints the monster at 0 -- "3", "2", "1",
-- then gone, the end of the third turn after the use.
M.PERISH_COUNT = 4

-- BattleCommand_Encore's `and $3 / inc a / inc a / inc a`: 3..6 turns,
-- HandleEncore's count.
M.ENCORE_MIN = 3

-- CheckTurn's infatuation byte: `cp 50 percent + 1` (128), under it the
-- monster moves.
M.LOVE_MOVES_BELOW = 128

-- The cart's type constants (constants/type_constants.asm) by number, for
-- CONVERSION2's byte loop, which draws a type NUMBER (`maskbits TYPES_END`,
-- then the UNUSED_TYPES gap -- CURSE_TYPE among it -- and TYPES_END redrawn)
-- and reads its matchup off the chart: the registry ids the ruleset's
-- `typeIds` names them by, and the names TransformedTypeText prints (data/
-- types/names.asm).  BIRD (6) is a type with no matchup row, so it never
-- resists anything and the loop never keeps it.
M.CART_TYPES = {
  [0] = "NORMAL", [1] = "FIGHTING", [2] = "FLYING", [3] = "POISON",
  [4] = "GROUND", [5] = "ROCK", [6] = "BIRD", [7] = "BUG", [8] = "GHOST",
  [9] = "STEEL", [19] = "CURSE_TYPE", [20] = "FIRE", [21] = "WATER",
  [22] = "GRASS", [23] = "ELECTRIC", [24] = "PSYCHIC_TYPE", [25] = "ICE",
  [26] = "DRAGON", [27] = "DARK",
}
-- A mod's type has only its registry id, as the wire spells it (MediatedBattle
-- `wireTypeId`: "-2E" is the dot of "mymod.FAIRY"), and is named by the part
-- after the last dot.
function M.typeNameOf(id)
  if M.CART_TYPE_NAMES[id] then return M.CART_TYPE_NAMES[id] end
  local name = id:gsub("%-([2-7]%x)", function(hex)
    return hex ~= "7F" and string.char(tonumber(hex, 16)) or nil
  end)
  return name:match("[^.]+$") or name
end
M.CART_TYPE_NAMES = {
  PSYCHIC_TYPE = "PSYCHIC", CURSE_TYPE = "???",
}
M.UNUSED_TYPES = 10
M.UNUSED_TYPES_END = 20
M.TYPES_END = 28

-- The modes whose RUN the referee rolls (`_tryRun`, TryToRunAwayFromBattle;
-- wave 5).  coop_wild only: a solo `wild` RUN is rolled by its client before
-- it is filed (src/SoloBattle.lua), and a second roll here would halve the
-- odds the cart gives -- Red's referee draws the same line.
M.RUN_ROLL_MODES = { coop_wild = true }

-- HandleBetweenTurnEffects' last CheckFaint, after HandlePerishSong
-- (`_resolveResiduals` numbers its checks 1..5; the turn's own are 0): a
-- successor that comes in at it is never checked again that turn (wave 5).
M.LAST_FAINT_CHECK = 5

-- BattleCommand_FutureSight's `ld a, 4`: HandleFutureSight counts it down at
-- each turn's end and hits when it reaches 1 -- two turns after the use.
M.FUTURE_SIGHT_COUNT = 4

-- Roster cap per side. coop_wild is humans vs one wild (up to FIGHTERS_PER_SIDE
-- humans on a, wild on b); other modes keep a single per-side ceiling
-- (1 for 1v1/wild, FIGHTERS_PER_SIDE otherwise).
local function maxFighters(mode, side)
  if mode == "coop_wild" then
    return (side == "a") and M.FIGHTERS_PER_SIDE or 1
  end
  if mode == "1v1" or mode == "wild" then return 1 end
  return M.FIGHTERS_PER_SIDE
end

-- The wild monster's seat.  Wildlife is always the synthetic side-b seat of a
-- mode whose name says "wild" (the seat `maxFighters` caps at one above and
-- `_awardExp` pays the other side for), and wildlife carries no bag: a wild
-- monster never uses an item, no matter who asks on its behalf.  Both askers
-- are gated -- `_normaliseChoice` refuses a submitted one, `_autoItemChoice`
-- never picks one -- because the seat can be driven from either end.
local WILD_SIDE = "b"

local function isWildSeat(mode, fighter)
  return fighter ~= nil and fighter.side == WILD_SIDE
    and Effects.isWildMode(mode)
end

-- The computer's own seat: side b of a fight against the computer, the one
-- side M.BADGE_MODES never boosts -- the cart's enemy, whose turn is
-- `hBattleTurn` 1 with wLinkMode 0.  Where the cart gives the enemy a rule of
-- its own outside a link battle -- BattleCommand_StatDown's `.ComputerMiss`
-- is the case -- this is the seat that takes it.  Every other seat (side a
-- there, both sides of a link fight) is a player on its own cartridge.  The
-- Gen 1 twin keeps the same test.
local function isComputerSeat(mode, fighter)
  return fighter ~= nil and M.BADGE_MODES[mode] == true
    and fighter.side ~= M.BADGE_SIDE
end

-- A seat a person plays on their own cartridge: every seat but the
-- computer's and the wild monster's -- side a against the computer, both sides
-- of a link fight (the owner's rule: a cart rule that touches only the
-- player's side applies to both there).  BIDE's menu (`_asksBide`) is the
-- player's own routine.
local function isPlayerSeat(mode, fighter)
  return fighter ~= nil and not isComputerSeat(mode, fighter)
    and not isWildSeat(mode, fighter)
end

-- The computer TRAINER's seat: the computer's side of a fight that is not a
-- wild one (coop_npc's side b) -- the seat AIChooseMove, AI_SwitchOrTryItem
-- and FindMonInOTPartyToSwitchIntoBattle play (AiMove / AiSwitch: `ld a,
-- [wBattleMode] / dec a / ret z` for a wild fight, `wLinkMode` for a link one).
local function isTrainerSeat(mode, fighter)
  return isComputerSeat(mode, fighter) and not Effects.isWildMode(mode)
end

-- Wire spells a condition as a three-letter token and Status.lua spells it as
-- a word.  Both are accepted on the way in and the token is what goes back out
-- on an event, so neither vocabulary leaks into the other's file.
M.STATUS_FROM_WIRE = {
  SLP = "sleep", PSN = "poison", BRN = "burn",
  FRZ = "freeze", PAR = "paralysis", TOX = "toxic",
}
M.STATUS_TO_WIRE = {
  sleep = "SLP", poison = "PSN", burn = "BRN",
  freeze = "FRZ", paralysis = "PAR", toxic = "TOX",
}

-- The conditions that can stop a move before it happens.  Confusion is not
-- here because in Gen 1 it is a volatile, not a status -- it rides on its own
-- counter and is gated separately, after this one.
local GATING = { sleep = true, freeze = true, paralysis = true }

local ACTIONS = {
  fight = true, item = true, switch = true, run = true, cancel = true,
}

-- Synthetic move used when every slot is out of PP.  Not in any move table.
-- `type = 0` is a placeholder index that nothing reads (Struggle is
-- typeless; see the policy note above); `typeId` is the cart row's NORMAL,
-- the registry id a held type-boost item is matched against in DamageCalc.
local STRUGGLE = {
  id = "STRUGGLE", power = 50, accuracy = 255,
  type = 0, effect = 0, chance = 0, typeId = "NORMAL",
}

-- ------------------------------------------------------------------
-- coercion
-- ------------------------------------------------------------------

local function int(value, fallback)
  local n = tonumber(value)
  if not n or n ~= n then return fallback end
  return floor(n)
end

local function str(value)
  if type(value) == "string" and value ~= "" then return value end
  return nil
end

-- An optional whole number in lo..hi, or nil -- a field the sheet may leave
-- out, whose absence is the answer (no clamp invents one).
local function optInt(value, lo, hi)
  local n = int(value, nil)
  if n == nil then return nil end
  return max(lo, min(hi, n))
end

local function copyMove(raw)
  if type(raw) ~= "table" then return nil end
  local pp = max(0, int(raw.pp, 0))
  local maxPp = max(pp, int(raw.maxPp, pp))
  return {
    id       = str(raw.id) or "move",
    -- Optional (PROTOCOL 26), and absence is a real answer rather than a gap
    -- to fill: a sheet from a protocol-25 client states no name, and the
    -- sentences below fall back to the id exactly as they always did.
    name     = str(raw.name),
    pp       = pp,
    maxPp    = maxPp,
    power    = max(0, int(raw.power, 0)),
    accuracy = max(0, int(raw.accuracy, 255)),
    type     = max(0, int(raw.type, 0)),
    effect   = max(0, int(raw.effect, 0)),
    chance   = max(0, int(raw.chance, 0)),
    highCrit = raw.highCrit == true, extra = MoveExtra.copy(raw.extra),
    -- Contract K8: the cart's raw GetMovePriority number (0..255) the client
    -- stamps from the move's effect, which Effects.movePriority reads before
    -- its move-id table, and the slot's PP Ups (0..3; the bits the cart keeps
    -- in the PP byte).  Absent stays absent.
    priority = optInt(raw.priority, 0, 255),
    ppUps    = optInt(raw.ppUps, 0, 3),
    -- The referee's own note on a MIMIC / TRANSFORM copy (Effects.basePp,
    -- wave 5), carried through the last-move records and MIRROR MOVE's copy
    -- so SKETCH reads the move's base PP; no sheet states it.
    basePp   = optInt(raw.basePp, 0, 255),
  }
end

-- Contract K7 / K14 on a Gold sheet: the species' base stats, the four DVs,
-- the five stat-exp words and the happiness byte, each kept only when the
-- sender stated it (Wire's Gen 2 dialect keys).  Nothing here computes from
-- them but `levelUp`'s fallback (CalcMonStats when a level-up states no
-- stats); Transform copies the DVs, and wave 3's HIDDEN POWER, RETURN and
-- FRUSTRATION read them.
local SHEET_BLOCKS = {
  -- `gender` is the species' BASE_GENDER byte (proposed contract K15:
  -- GetGender reads it with the Attack and Speed DVs, Effects.gender).
  base = { keys = { "hp", "atk", "def", "spe", "spa", "spd", "gender" }, max = 255 },
  dvs = { keys = { "atk", "def", "spe", "spc" }, max = 15 },
  statExp = { keys = { "hp", "atk", "def", "spe", "spc" }, max = 65535 },
}
M.SHEET_BLOCKS = SHEET_BLOCKS

local function copyBlock(raw, spec)
  if type(raw) ~= "table" then return nil end
  local out, any = {}, false
  for _, key in ipairs(spec.keys) do
    local n = optInt(raw[key], 0, spec.max)
    if n ~= nil then out[key] = n; any = true end
  end
  if not any then return nil end
  return out
end

-- What a move is *called* in a sentence: the display name its sheet carried
-- (PROTOCOL 26), or its registry id when it carried none.
--
-- Prose only.  An `anim` event carries the **id** and has to keep carrying it
-- -- that is what a client looks the move animation and the move-menu label up
-- by -- so the two spellings are never interchangeable, and every call here is
-- a line somebody reads rather than a key something indexes.
local function moveLabel(move, fallback)
  fallback = fallback or "move"
  if type(move) ~= "table" then return fallback end
  return str(move.name) or str(move.id) or fallback
end

-- What an item is called in a sentence.  A bag sheet states ids alone, and
-- every item a fight can use is named the way its id is spelled (pokegold
-- data/items/names.asm against constants/item_constants.asm): the underscores
-- as spaces, the cart's "POKé" for a POKE_ id (POKé BALL, POKé DOLL, POKé
-- FLUTE -- the `#` glyph pair), and GUARD SPEC.'s full stop -- which
-- ItemUsedText's own "." follows on the cart, "<PLAYER> used the GUARD
-- SPEC..", and so here.
local function itemLabel(id)
  local label = ((type(id) == "string" and id ~= "") and id or "ITEM"):gsub("_", " ")
  label = label:gsub("^POKE ", "POKé ")
  if label == "GUARD SPEC" then label = "GUARD SPEC." end
  return label
end

-- A ball that does not catch, by the wobbles it made (`shakes`, the SHAKE_ANIM
-- count): PokeBallEffect reads wThrownBallWobbleCount, the times
-- GetPokeBallWobble ran (engine/battle_anims/pokeball_wobble.asm) -- once
-- more than the wobbles -- and prints BallBrokeFreeText at 1,
-- BallAppearedCaughtText at 2, BallAlmostHadItText at 3 and BallSoCloseText
-- at 4 (pokegold engine/items/item_effects.asm :414-429, data/text/
-- common_3.asm).
local BALL_MISS_TEXT = {
  [0] = "Oh no! The POKéMON\nbroke free!",
  [1] = "Aww! It appeared\nto be caught!",
  [2] = "Aargh!\nAlmost had it!",
  [3] = "Shoot! It was so\nclose too!",
}

-- A defender with no stated types is type 0, which the chart lookup reads as
-- "whatever row 1 says" and, absent a chart, as neutral.  That is the right
-- default for a sim that must never refuse a party over a missing optional.
local function copyTypes(raw)
  if type(raw) ~= "table" then return { 0 } end
  local out = {}
  for i = 1, #raw do out[i] = max(0, int(raw[i], 0)) end
  if #out == 0 then return { 0 } end
  return out
end

-- Every monster is deep-copied on the way in, and that is load-bearing rather
-- than tidy: the caller's table is usually a party the client still owns and
-- redraws, and a sim that damaged it in place would make "run the same fixture
-- twice" produce two different fights -- which is exactly the property the
-- determinism suite is built to catch.
--
-- `slot` is the *sender's* party position for this monster, zero-based, the way
-- Wire.battleMon carries it -- and it is kept rather than dropped because a
-- switch names it.  The two numbers are the same only while every monster the
-- client uploaded survived the copy and landed in the same order, and neither is
-- guaranteed: a mon this file cannot describe is skipped, a party past
-- MONS_PER_PARTY is cut short, and a coop_npc trainer's team is dealt across two
-- seats before it ever gets here.  In all three the array index has moved and the
-- position on the player's own screen has not, so the position is what a choice
-- is matched against.  `fallback` is that index for a sender that stated none,
-- which keeps an ordinary party numbered exactly as it always was.
local function copyMon(raw, fallback)
  if type(raw) ~= "table" then return nil end

  local stats = type(raw.stats) == "table" and raw.stats or {}
  local maxHp = max(1, int(raw.maxHp, 1))
  local hp = (raw.hp == nil) and maxHp or max(0, int(raw.hp, 0))
  if hp > maxHp then hp = maxHp end

  local status = str(raw.status)
  if status then status = M.STATUS_FROM_WIRE[status] or status end
  if status and not (GATING[status] or status == "poison"
                     or status == "burn" or status == "toxic") then
    status = nil                        -- a token nothing branches on is noise
  end

  local moves = {}
  if type(raw.moves) == "table" then
    for i = 1, #raw.moves do
      local move = copyMove(raw.moves[i])
      if move then moves[#moves + 1] = move end
    end
  end

  -- Sleep with no counter is read as one turn left, so it still costs the turn
  -- it wakes on rather than passing the gate as if healthy.  Any other default
  -- would be inventing a length; one is the shortest honest answer.
  local turns = max(0, int(raw.statusTurns, 0))
  if status == "sleep" and turns == 0 then turns = 1 end

  local stagesRaw = type(raw.stages) == "table" and raw.stages or {}
  -- Gen2 stages: spe (Speed), spa, spd (Sp.Def). Legacy Gen1: spd=Speed, spc=Special.
  local gen2shaped = stagesRaw.spe ~= nil or stagesRaw.spa ~= nil
    or stagesRaw.speed ~= nil
  local speStage = stagesRaw.spe
  if speStage == nil then speStage = stagesRaw.speed end
  if speStage == nil and not gen2shaped then speStage = stagesRaw.spd end
  local spaStage = stagesRaw.spa
  if spaStage == nil then spaStage = stagesRaw.spc end
  local spdStage = nil
  if gen2shaped then
    spdStage = stagesRaw.spd
  else
    spdStage = stagesRaw.spc
  end
  local stages = {
    atk = Effects.clampStage(stagesRaw.atk),
    def = Effects.clampStage(stagesRaw.def),
    spe = Effects.clampStage(speStage),
    spa = Effects.clampStage(spaStage),
    spd = Effects.clampStage(spdStage),
    acc = Effects.clampStage(stagesRaw.acc),
    eva = Effects.clampStage(stagesRaw.eva),
  }

  local disable = nil
  if type(raw.disable) == "table" then
    disable = {
      moveIndex = max(0, int(raw.disable.moveIndex, 0)),
      turns = max(0, int(raw.disable.turns, 0)),
    }
  end

  local charging = nil
  if type(raw.charging) == "table" then
    charging = {
      moveIndex = max(1, int(raw.charging.moveIndex, 1)),
      effect = max(0, int(raw.charging.effect, 0)),
      targetSlot = int(raw.charging.targetSlot, nil),
      moveId = str(raw.charging.moveId),
    }
  end

  -- A wrap the sheet carries: its HandleWrap count and its trapper's seat.
  local trapped = nil
  if type(raw.trapped) == "table" then
    trapped = {
      turns = max(0, int(raw.trapped.turns, 0)),
      fromSlot = int(raw.trapped.fromSlot, nil),
    }
  end

  local thrashing = nil
  if type(raw.thrashing) == "table" then
    thrashing = {
      turns = max(0, int(raw.thrashing.turns, 0)),
      moveIndex = max(1, int(raw.thrashing.moveIndex, 1)),
    }
  end

  local bide = nil
  if type(raw.bide) == "table" then
    bide = {
      turns = max(0, int(raw.bide.turns, 0)),
      stored = max(0, int(raw.bide.stored, 0)),
      moveIndex = max(1, int(raw.bide.moveIndex, 1)),
      targetSlot = int(raw.bide.targetSlot, nil),
    }
  end

  local leechSeed = nil
  if raw.leechSeed == true then
    leechSeed = { fromSlot = nil }
  elseif type(raw.leechSeed) == "table" then
    leechSeed = { fromSlot = int(raw.leechSeed.fromSlot, nil) }
  end

  local out = {
    species     = str(raw.species) or "?",
    -- The pokedex id behind that prose name, when the sender stated one.  Kept
    -- rather than dropped for the same reason `slot` is: it is not the sim's to
    -- use -- no formula here reads it, and there is no species table to read it
    -- against -- but it is the only thing on the sheet that lets the client
    -- *opposite* draw this monster and price the exp it is worth, and the
    -- referee is the only party that can hand it over.  Absent stays absent.
    speciesId   = str(raw.speciesId),
    slot        = max(0, int(raw.slot, max(0, int(fallback, 0)))),
    level       = max(1, int(raw.level, 1)),
    hp          = hp,
    maxHp       = maxHp,
    status      = status,
    statusTurns = turns,
    toxicCounter = max(1, int(raw.toxicCounter, 1)),
    confusion   = max(0, int(raw.confusion, 0)),
    stats = (function()
      -- Gen2 sheet: spa/spd (Sp.Def) + spe (Speed). Legacy Gen1: spd=Speed, spc=both specials.
      local atk = max(1, int(stats.atk, 1))
      local def = max(1, int(stats.def, 1))
      local spe, spa, spDef
      if stats.spa ~= nil or stats.spe ~= nil or stats.speed ~= nil then
        spe = max(1, int(stats.spe or stats.speed or 1, 1))
        spa = max(1, int(stats.spa or stats.spc or 1, 1))
        spDef = max(1, int(stats.spd or stats.spc or spa, 1))
      else
        spe = max(1, int(stats.spd, 1))
        spa = max(1, int(stats.spc, 1))
        spDef = spa
      end
      return { atk = atk, def = def, spe = spe, spa = spa, spd = spDef }
    end)(),
    types = copyTypes(raw.types),
    -- The species' types as the sheet states them (wave 5): every send-out
    -- reloads wBattleMonType from the base data (InitBattleMon), so what
    -- CONVERSION / CONVERSION2 wrote is gone at a switch-out or a faint
    -- (`_clearSubstatus`).
    homeTypes = copyTypes(raw.types),
    moves = moves,
    stages = stages,
    leechSeed = leechSeed,
    disable = disable,
    flinch = raw.flinch == true,
    charging = charging,
    invulnerable = raw.invulnerable == true,
    mustRecharge = raw.mustRecharge == true,
    trapped = trapped,
    thrashing = thrashing,
    raging = raw.raging == true,
    rageCounter = max(0, min(255, int(raw.rageCounter, 0))),
    bide = bide,
    lastMoveIndex = max(0, int(raw.lastMoveIndex, 0)),
    substitute = max(0, int(raw.substitute, 0)),
    mist = raw.mist == true,
    focusEnergy = raw.focusEnergy == true,
    transformed = raw.transformed == true,
    xAccuracy = raw.xAccuracy == true,
    catchRate = max(0, min(255, int(raw.catchRate, 255))),
    -- The species' Pokedex weight word, which the HEAVY BALL reads
    -- (Effects.ballRate); absent, the ball leaves the rate.
    weight = optInt(raw.weight, 0, 65535),
  }

  -- The Gold held item and what the engine's item row says about it (contract
  -- K2): the id, its HELD_* effect and parameter, the name a sentence calls it
  -- and whether it is Mail.  Kept only alongside an item -- an effect with no
  -- item is nothing held -- and the referee's copy is the one that changes: a
  -- berry eaten or an item stolen is gone from it for the rest of the fight
  -- (Items.take / Items.give), and the `held` event tells the owner.
  local heldItem = str(raw.heldItem)
  if heldItem then
    out.heldItem = heldItem
    out.holdEffect = str(raw.holdEffect)
    out.holdParam = max(0, min(255, int(raw.holdParam, 0)))
    out.itemName = str(raw.itemName)
    if raw.mail == true then out.mail = true end
  end
  -- The obedience check's one fact about the monster (contract K1): its OT is
  -- not the player.  Only `true` counts; `_obey` asks it on `badgeRules` seats.
  if raw.traded == true then out.traded = true end
  for name, spec in pairs(SHEET_BLOCKS) do
    local block = copyBlock(raw[name], spec)
    if block then out[name] = block end
  end
  local happiness = optInt(raw.happiness, 0, 255)
  if happiness ~= nil then out.happiness = happiness end

  -- Optional Stat Exp sheet (atk/def/spe/spa/spd, optional hp). Absent keys stay 0
  -- at vitamin time; present values are what HP_UP / PROTEIN / … mutate.
  if type(raw.evs) == "table" then
    local evs = {}
    for _, key in ipairs({ "hp", "atk", "def", "spe", "spa", "spd" }) do
      if raw.evs[key] ~= nil then
        evs[key] = max(0, min(65535, int(raw.evs[key], 0)))
      end
    end
    out.evs = evs
  end
  return out
end

local function copyBadges(raw)
  if type(raw) ~= "table" then return nil end
  local out, any = {}, false
  for id, held in pairs(raw) do
    if held and type(id) == "string" then out[id] = true; any = true end
  end
  if not any then return nil end
  return out
end

-- The badges a seat fights with: its own upload where the cart would have
-- applied it (M.BADGE_MODES, M.BADGE_SIDE), and nil everywhere else.
local function seatBadges(mode, side, raw)
  if not M.BADGE_MODES[mode] or side ~= M.BADGE_SIDE then return nil end
  return copyBadges(raw)
end

-- The ruleset's Special type indices as a set, or nil.
local function specialSetOf(raw)
  if type(raw) ~= "table" then return nil end
  local set = {}
  for i = 1, #raw do set[max(0, int(raw[i], 0))] = true end
  return set
end

-- A seat's own chart and Special split (BattleSim/TypeShare), in the shape
-- `create` keeps the ruleset's, or nil.
local function typeRulesOf(raw)
  if type(raw) ~= "table" or type(raw.chart) ~= "table" then return nil end
  return { chart = raw.chart, specialTypes = specialSetOf(raw.specialTypes) }
end

-- The ruleset's type registry ids in chart-axis order, so `typeIds[i + 1]`
-- names the type a move or a monster calls `i` (MediatedBattle.typeOrder
-- builds that axis).  Kept dense: an entry that is not a string reads as
-- false, a type with no name, rather than shifting every index after it.
local function copyTypeIds(raw)
  if type(raw) ~= "table" then return nil end
  local out, any = {}, false
  for i = 1, #raw do
    local id = raw[i]
    if type(id) == "string" and id ~= "" then
      out[i] = id
      any = true
    else
      out[i] = false
    end
  end
  if not any then return nil end
  return out
end

-- The chart index `typeIds` (copied, above) gives the type registry id
-- `name`: zero-based, the axis every move and monster on the upload uses; nil
-- when it names no such type, or names none at all.  The side effects ask it
-- for POISON (CheckIfTargetIsPoisonType) and NORMAL (CheckMoveTypeMatchesTarget's
-- exemption), the way BattleSim's twin asks for POISON and FIRE.
local function typeIndexOf(typeIds, name)
  if type(typeIds) ~= "table" then return nil end
  for i = 1, #typeIds do
    if typeIds[i] == name then return i - 1 end
  end
  return nil
end

-- Bag sheet for auto-pick / timeout item use (id → count). Accepts the same
-- shapes Wire.bag does: a list of {id,count} or a map.
local function copyBag(raw)
  if type(raw) ~= "table" then return nil end
  local out, any = {}, false
  local function put(id, count)
    if type(id) ~= "string" or id == "" then return end
    local n = int(count, 0)
    if not n or n < 1 then return end
    out[id] = (out[id] or 0) + n
    any = true
  end
  if #raw > 0 or raw[1] ~= nil then
    for _, entry in ipairs(raw) do
      if type(entry) == "table" then put(entry.id, entry.count) end
    end
  else
    for id, count in pairs(raw) do put(id, count) end
  end
  if not any then return nil end
  return out
end

-- Contract K16's wEnemyTrainerItem1 / 2 (Wire.trainerItems: 0..2 ids in the
-- cart's slot order), COPIED: AiSwitch.useItem empties the slot it used
-- ("NO_ITEM") in the trainer's kit (`trainerKitOf`), never in the source the
-- hub handed over.
-- An id is kept as the string it is, a number as the byte it names (AiSwitch
-- .itemByte reads both); anything else is an empty slot.
local function copyTrainerItems(raw)
  if type(raw) ~= "table" then return nil end
  local out = {}
  for i = 1, min(2, #raw) do
    local value = raw[i]
    if type(value) == "string" and value ~= "" then
      out[i] = value
    elseif type(value) == "number" and value == value then
      out[i] = max(0, floor(value)) % 256
    else
      out[i] = "NO_ITEM"
    end
  end
  return out
end

-- The trainer's kit (contract K16): wEnemyTrainerItem1 / 2 and the base
-- reward AI_TryItem reads as a third (`AiSwitch.tryItem`) and clears as it
-- uses one (`AiSwitch.useItem`).  A trainer dealt across two co-op seats is
-- still one trainer with one kit, as the NPC bag was one bag: seats whose
-- entries carry the SAME `trainerItems` table -- the hubs hand every NPC seat
-- of one trainer the same object (Hub:fillBattleParty / relay twin) -- share
-- one kit, so an item either seat uses (or the base reward it zeroes) is gone
-- for both.  The kit is a copy (`copyTrainerItems`), so the source is never
-- written; it takes the base reward of the first seat that brought it.  Any
-- other entry -- a table of its own, or none -- gets a kit of its own.
-- `aiFlags` / `itemSwitch` stay per seat: they are read, never spent.
local function trainerKitOf(kits, entry)
  local source = entry.trainerItems
  if type(source) == "table" and kits[source] then return kits[source] end
  local kit = {
    trainerItems = copyTrainerItems(source),
    baseReward = optInt(entry.baseReward, 0, 255),
  }
  if type(source) == "table" then kits[source] = kit end
  return kit
end

-- Contract K23's `countSpeciesTypes` (1..2 chart indices), copied the same
-- way: Gold's FindEnemyMonsThatResistPlayer reads it for party slot 1.
local function copyCountTypes(raw)
  if type(raw) ~= "table" or #raw == 0 then return nil end
  local out = {}
  for i = 1, min(2, #raw) do out[i] = max(0, int(raw[i], 0)) end
  return out
end

-- Default kit kept as a named gym-style reference. Not auto-seeded onto
-- unclaimed coop_npc seats: hosts upload the trainer's own items, and a
-- Youngster with an empty kit must stay empty (seeding this made 2v2s look
-- like eight healing items).
M.DEFAULT_NPC_BAG = {
  POTION = 2, SUPER_POTION = 1, FULL_HEAL = 1, X_ATTACK = 1,
}

-- ------------------------------------------------------------------
-- the battle
-- ------------------------------------------------------------------

local Battle = {}
Battle.__index = Battle
M.Battle = Battle

local function firstLiving(mons, skip)
  for i = 1, #mons do
    if mons[i].hp > 0 and i ~= skip then return i end
  end
  return nil
end

-- Whether a FIGHT can only be Struggle: no slot holds PP but the DISABLEd
-- one (an empty sheet included).  The player's `.CheckPlayerHasUsableMoves`
-- (pokecrystal engine/battle/core.asm, MoveSelectionScreen; pokegold the
-- same) ORs the PP of every slot but wPlayerDisableCount's, and the
-- computer's ParseEnemyAction `.continue` loop skips wEnemyDisabledMove's slot
-- and every slot at 0 PP -- either way none left is Struggle, decided as the
-- action is chosen (`choice.struggle`), never at the move.  The player's
-- check reads the raw PP byte (`and a`, the cart's "should be and PP_MASK"),
-- so a 0-PP slot with PP Ups counts as usable there and the menu opens on a
-- move it then refuses -- a softlock, which the referee does not reproduce:
-- the PP alone counts.
local function noUsableMoves(mon)
  local disabled = mon.disable and mon.disable.turns > 0 and mon.disable.moveIndex or nil
  for i = 1, #mon.moves do
    if i ~= disabled and mon.moves[i].pp > 0 then return false end
  end
  return true
end

local function activeMon(fighter)
  if not fighter.active then return nil end
  local mon = fighter.mons[fighter.active]
  if mon and (mon.hp > 0 or mon.standing) then return mon end
  return nil
end

-- The monster standing in the seat whatever its HP (wave 5): one a knockout
-- left at 0 HP for `checkfaint` (`_settleBond`) is still the seat's until it
-- faints.  (A monster SPIKES or PERISH SONG left at 0 HP is `standing`, which
-- `activeMon` itself answers for -- see `_checkFaints`.)
local function fieldMon(fighter)
  if not fighter or not fighter.active then return nil end
  return fighter.mons[fighter.active]
end

-- Which of this party a zero-based wire slot means.
--
-- Matched against the position each monster claims rather than counted off the
-- array, for the reason copyMon gives -- and the array index is the fallback
-- rather than the rule, so a sender whose party arrived intact is unaffected and
-- one whose party was cut or dealt still switches to the monster it named.
local function partyIndexOf(fighter, wireSlot)
  for i = 1, #fighter.mons do
    if fighter.mons[i].slot == wireSlot then return i end
  end
  return wireSlot + 1
end

-- Medicine: what may be used on a teammate's monster (`_allyItem`).
local function isMedicine(effect)
  return type(effect) == "table" and effect.needsParty == true and not effect.vitamin
end

-- opts:
--   id, mode, seed, chart, specialTypes, typeIds, metronomePool,
--   choiceTimeout, reconnectGrace, resolveTimeout, now
--   sides = { a = { { playerId, name, mons, bag, badges, family } }, b = { ... } }
--     a computer seat (side b against the computer) may add contract K16's
--     aiFlags, itemSwitch, baseReward and trainerItems, and K23's
--     countSpeciesTypes -- each copied onto its own seat, but for the
--     trainer's kit (trainerItems, baseReward), shared by the seats whose
--     entries carry the same trainerItems table (`trainerKitOf`)
--
-- `badges` is kept only on side a of a BADGE_MODES fight and dropped
-- everywhere else, silently: a PvP upload that carries one is a well-formed
-- upload the cart would simply not have boosted.
--
-- Returns the battle, or nil plus a reason string.  A reason and not a raise:
-- the caller is a session handler that has a client waiting to be told why.
function M.create(opts)
  if type(opts) ~= "table" then return nil, "battle needs an options table" end

  local mode = M.MODES[opts.mode] and opts.mode or "1v1"

  local self = setmetatable({
    id             = str(opts.id) or "battle",
    mode           = mode,
    seed           = int(opts.seed, 0),
    rng            = Rng.new(int(opts.seed, 0)),
    aim            = Rng.new(int(opts.seed, 0) + M.AIM_SEED_OFFSET),
    chart          = type(opts.chart) == "table" and opts.chart or nil,
    specialTypes   = nil,
    typeIds        = copyTypeIds(opts.typeIds),
    poisonType     = typeIndexOf(opts.typeIds, "POISON"),
    normalType     = typeIndexOf(opts.typeIds, "NORMAL"),
    -- BattleCommand_LeechSeed's `cp GRASS` (a Grass type is never seeded).
    grassType      = typeIndexOf(opts.typeIds, "GRASS"),
    -- BattleCommand_Curse's `cp GHOST` and SpikesDamage's `cp FLYING` (wave 4).
    ghostType      = typeIndexOf(opts.typeIds, "GHOST"),
    flyingType     = typeIndexOf(opts.typeIds, "FLYING"),
    metronomePool  = nil,
    choiceTimeout  = max(0, int(opts.choiceTimeout, M.CHOICE_TIMEOUT)),
    reconnectGrace = max(0, int(opts.reconnectGrace, M.RECONNECT_GRACE)),
    resolveTimeout = max(0, int(opts.resolveTimeout, M.RESOLVE_TIMEOUT)),
    now            = max(0, int(opts.now, 0)),
    phase          = "choice",
    turn           = 1,
    seq            = 0,
    buffer         = {},
    -- What the current action has knocked down and not paid for yet; see
    -- `_drainExp`.  A list, so the order faints happened in is the order their
    -- spoils are announced in.
    pendingExp     = {},
    fighters       = {},
    byId           = {},
    bySide         = { a = {}, b = {} },
    -- Reflect / Light Screen and Safeguard, held per SIDE as pokecrystal
    -- holds them (wPlayerScreens / wEnemyScreens and their counts): turns
    -- left, 0 when down.  A side's seats share them, a switch or a faint
    -- leaves them up, Haze does not touch them, and only the between-turn
    -- ticks (`_tickSafeguard`, `_tickScreens`) take them down.
    -- SCREENS_SPIKES rides there too (wave 4): `spikes` true on the side
    -- the SPIKES were scattered around, until RAPID SPIN blows them away.
    screens        = { a = { lightScreen = 0, reflect = 0, safeguard = 0, spikes = false },
                       b = { lightScreen = 0, reflect = 0, safeguard = 0, spikes = false } },
    -- wPayDayMoney: the coins every PAY DAY that landed scattered, whoever
    -- used it (BattleCommand_PayDay); see `_payDayOutcome`.
    payDay         = 0,
    -- wBattleWeather / wWeatherCount: nil, or { kind = "rain" | "sun" |
    -- "sandstorm", turns } -- the field's one weather, set by RAIN DANCE /
    -- SUNNY DAY / SANDSTORM and run down between turns (`_weatherTick`).
    weather        = nil,
    -- wCurDamage, the one damage register every hit leaves its HP in and
    -- COUNTER / MIRROR COAT double: zeroed as each turn opens (BattleTurn's
    -- loop), by a miss (CheckHit's ResetDamage) and by a hit a substitute took.
    -- In a 2v2 it is the last hit of the turn, whoever dealt it -- the cart's
    -- register widened to the field.
    curDamage      = 0,
    -- wTimeOfDay for MORNING SUN / SYNTHESIS / MOONLIGHT outside a link fight
    -- ("morn", "day" or "nite"); nil when the caller states none, which reads
    -- as the move's own time (the link reading: half the max HP).
    timeOfDay      = M.TIMES[opts.timeOfDay] and opts.timeOfDay or nil,
    -- wBattleType (constants/battle_constants.asm) when the fight states one
    -- -- the LURE BALL's BATTLETYPE_FISH (Effects.ballRate) is what reads it.
    battleType     = optInt(opts.battleType, 0, 255),
    -- This turn's action order (wEnemyGoesFirst widened): each seat's
    -- position, 0 for a switch / item / run (resolved before any move, as
    -- the cart's `.use_move` puts a player who is not fighting first), then 1..
    -- in the move order `_orderActors` settled.  `_wentFirst` reads it.
    actionOrder    = {},
    -- Wave 4: the monsters fainted while this turn resolved (`_sequenceOver`)
    -- and a DESTINY BOND a hit left for its script's `checkfaint`
    -- (`_settleBond`).
    turnFaints     = 0,
    bondPending    = nil,
    -- Contract K19: up while a seat's turn routine runs (`_resolveFights`,
    -- `_pursue`) -- a knockout then stands at 0 HP until the check after it.
    holdFaints     = false,
    result         = nil,
    resolveDeadline = nil,
  }, Battle)

  self.specialTypes = specialSetOf(opts.specialTypes)
  self.fieldSpecial = self.specialTypes -- the ruleset's, whoever's move is out
  if type(opts.metronomePool) == "table" then
    local pool = {}
    for i = 1, #opts.metronomePool do
      local move = copyMove(opts.metronomePool[i])
      if move then
        -- The cart's move number, when the pool states one (wave 4; METRONOME's
        -- byte names a move by it -- `_useMove`); absent, the pool place.
        move.num = optInt(opts.metronomePool[i].num, 1, 255)
        pool[#pool + 1] = move
      end
    end
    if #pool > 0 then self.metronomePool = pool end
  end

  local sides = type(opts.sides) == "table" and opts.sides or {}
  -- One trainer, one kit (`trainerKitOf`): the kits built so far, by the
  -- `trainerItems` source table their seats' entries carried.
  local kits = {}
  for _, side in ipairs(M.SIDES) do
    local roster = type(sides[side]) == "table" and sides[side] or {}
    if #roster == 0 then return nil, "side " .. side .. " has nobody on it" end
    local sideMax = maxFighters(mode, side)
    if #roster > sideMax then
      return nil, "side " .. side .. " has more fighters than " .. mode .. " allows"
    end
    -- Hub opens coop_wild for 2 or 3 humans; a lone human is a solo wild.
    if mode == "coop_wild" and side == "a" and #roster < 2 then
      return nil, "side a has fewer fighters than coop_wild allows"
    end
    for index = 1, #roster do
      local entry = roster[index]
      if type(entry) ~= "table" then return nil, "side " .. side .. " has a malformed fighter" end

      local playerId = str(entry.playerId)
      if not playerId then return nil, "a fighter on side " .. side .. " has no playerId" end
      if self.byId[playerId] then return nil, "duplicate playerId " .. playerId end

      local mons = {}
      if type(entry.mons) == "table" then
        for i = 1, #entry.mons do
          if #mons >= M.MONS_PER_PARTY then break end
          local mon = copyMon(entry.mons[i], #mons)
          if mon then mons[#mons + 1] = mon end
        end
      end
      if #mons == 0 then return nil, playerId .. " brought no monsters" end
      -- K17: every monster carries its side's mark for the lines that name it
      -- through `<USER>` / `<TARGET>` (`nameOf`).
      for i = 1, #mons do mons[i].mark = "^" .. side end
      local computerSide = isComputerSeat(mode, { side = side })

      local fighter = {
        playerId  = playerId,
        typeRules = typeRulesOf(entry.typeRules),
        name      = str(entry.name) or playerId,
        side      = side,
        index     = index,
        slot      = Events.fieldSlot(side, index),
        mons      = mons,
        badges    = seatBadges(mode, side, entry.badges),
        -- The cart's player in a fight against the computer, as BattleSim3
        -- keeps it: side a of M.BADGE_MODES.  Obedience and the flinch-reset
        -- exception ask this, which `badges` cannot answer -- a player with no
        -- badge at all has the most to disobey.
        badgeRules = (side == M.BADGE_SIDE and M.BADGE_MODES[mode]) and true or nil,
        -- Contract K6, validated the way BattleSim3 keeps its own `family`;
        -- the fight reads side a's first seat's (`self.family` below).
        family    = M.FAMILIES[entry.family] and entry.family or M.DEFAULT_FAMILY,
        -- wPlayerConfuseCount for this field position: what the last confusion
        -- here left behind, which a switch-in does not reset and Berserk
        -- Gene's confusion inherits (`_berserkGene`).
        confuseCount = 0,
        -- A player's bag; the computer's seats keep none (K16: their items
        -- are AI_TryItem's, off the trainer's kit).
        bag       = (not computerSide) and copyBag(entry.bag) or nil,
        active    = firstLiving(mons),
        -- Contract K16: the trainer's TrainerClassAttributes bytes the
        -- computer's AI reads (AiMove / AiSwitch), on the computer's seats
        -- alone -- copied, the source never written.  Absent is AIChooseMove
        -- with no layers, no item and no switch.
        aiFlags    = computerSide and optInt(entry.aiFlags, 0, 65535) or nil,
        itemSwitch = computerSide and optInt(entry.itemSwitch, 0, 65535) or nil,
        -- wEnemyTrainerItem1 / 2 and wEnemyTrainerBaseReward: the trainer's
        -- kit, shared by every seat the trainer is dealt across
        -- (`trainerKitOf`).
        trainerKit = computerSide and trainerKitOf(kits, entry) or nil,
        -- Contract K23 (Gold / Silver's FindEnemyMonsThatResistPlayer).
        countSpeciesTypes = computerSide and copyCountTypes(entry.countSpeciesTypes) or nil,
        connected = true,
        graceEndsAt = nil,
        choice    = nil,
        -- The roster last published for this seat (`_syncTeams`).  nil rather
        -- than the opening string, so the first sync always publishes.
        team      = nil,
        -- Who has been in against THIS seat's current monster; see `_refield`.
        fought    = {},
      }
      self.fighters[#self.fighters + 1] = fighter
      self.byId[playerId] = fighter
      local bucket = self.bySide[side]
      bucket[#bucket + 1] = fighter
    end
  end

  -- The fight's cart (K6): side a's first seat speaks for it, as the hub's
  -- host seat does for the whole fight.
  self.family = self.bySide.a[1] and self.bySide.a[1].family or M.DEFAULT_FAMILY

  -- The opening field's battle stats, each lead loaded the way its seat's
  -- cart loads it (`_switchInStats`).
  for _, fighter in ipairs(self.fighters) do
    local mon = activeMon(fighter)
    if mon then self:_switchInStats(fighter, mon) end
  end

  -- Everybody is fielded at once, so the opening participation sets are the
  -- opening field.  `_refield` re-adds the standing opposition every time it
  -- runs, so walking the roster once is enough: a later seat's reset cannot
  -- lose an earlier seat's entry, it re-derives it.
  for _, fighter in ipairs(self.fighters) do self:_refield(fighter) end

  -- `mon` is the party index the referee itself fielded (here: `firstLiving`),
  -- zero-based like the `exp` event's.  A client cannot re-derive it from
  -- `text`: a party may hold the same species twice, and resolving the name
  -- against the party then picks whichever copy comes first -- which is how a
  -- fainted duplicate came back onto the field.  The index is unambiguous.
  for _, fighter in ipairs(self.fighters) do
    local mon = activeMon(fighter)
    if mon then
      self:_emit("send", { slot = fighter.slot, side = fighter.side,
                           hp = mon.hp, maxHp = mon.maxHp,
                           text = mon.species,
                           speciesId = mon.speciesId, level = mon.level,
                           mon = fighter.active - 1,
                           status = mon.status and M.STATUS_TO_WIRE[mon.status] or nil,
                           confused = (mon.confusion and mon.confusion > 0) and 1 or nil })
    end
  end

  self:_openTurn()
  return self
end

-- ------------------------------------------------------------------
-- events
-- ------------------------------------------------------------------

function Battle:_emit(kind, fields)
  local event = Events.build(kind, fields)
  if not event then return nil end
  self.seq = self.seq + 1
  event.battle = self.id
  event.seq = self.seq
  self.buffer[#self.buffer + 1] = event
  return event
end

-- `partyIndex` is 1-based into the fighter's party. Present on a PP
-- spend/restore so the client can write that sheet; absent on
-- Transform/Mimic so the overlay is not mistaken for the real set.
function Battle:_emitMoves(fighter, mon, partyIndex)
  return self:_emitMoveList(fighter, mon.moves, partyIndex)
end

-- The `moves` event for a list (the battle list, or -- `_emitPendingParty` --
-- the party's own).
function Battle:_emitMoveList(fighter, list, partyIndex)
  local moves = {}
  for i = 1, #list do
    local m = list[i]
    moves[#moves + 1] = {
      id = m.id or "move",
      pp = max(0, int(m.pp, 0)),
      maxPp = max(0, int(m.maxPp, m.pp)),
      power = max(0, int(m.power, 0)),
      accuracy = max(0, int(m.accuracy, 255)),
      type = max(0, int(m.type, 0)),
      effect = max(0, int(m.effect, 0)),
      chance = max(0, int(m.chance, 0)),
      -- K8's PP Ups, as the row holds them (absent stays absent; a MIMIC /
      -- TRANSFORM copy holds none): the bits a client writes back beside
      -- the PP, so the event never strips what the sheet said.
      ppUps = optInt(m.ppUps, 0, 3),
    }
  end
  local fields = { slot = fighter.slot, side = fighter.side, moves = moves }
  if partyIndex then fields.mon = partyIndex - 1 end
  return self:_emit("moves", fields)
end

-- One `msg`.  Every Gold line is the cart's own text (data/text/battle.asm,
-- common_2.asm): a battler's name the cart prints through `<USER>` /
-- `<TARGET>` carries its side's mark (`nameOf`, Effects.name -- contract
-- K17), the cart's `line` / `cont` is a `\n` and its `para` a second `msg`
-- (K18), and no line runs past BATTLE_LINE_MAX glyphs, marks and breaks
-- counted (the suite measures every line it sees).
function Battle:_say(text)
  return self:_emit("msg", { text = text })
end

-- An Effects result's lines in order, each of the cart's status clips it
-- queued (`out.anims`, Effects.statusAnim) emitted ahead of the line it
-- precedes -- PlayOpponentBattleAnim before WasPoisonedText and the rest.
function Battle:_sayLines(result, key)
  local lines = result[key or "messages"] or {}
  local anims = (key == nil or key == "messages") and result.anims or nil
  local k = 1
  for i, text in ipairs(lines) do
    while anims and anims[k] and anims[k].at <= i do
      self:_statusAnim(anims[k].fighter, anims[k].id)
      k = k + 1
    end
    self:_say(text)
  end
  while anims and anims[k] do
    self:_statusAnim(anims[k].fighter, anims[k].id)
    k = k + 1
  end
end

-- The ids whose clip the cart plays from the player's side differently
-- (contract K20).  SLP and CONF go by the Red referee's ids (BattleSim Turn
-- `_statusAnim`) -- SLP_PLAYER_ANIM / SLP_ANIM, CONF_PLAYER_ANIM / CONF_ANIM
-- -- because the two carts place them alike; BattleCommand_StatDownAnim's
-- after-animation is ANIM_ENEMY_STAT_DOWN on the player's turn (the enemy's
-- stat fell) and ANIM_WOBBLE on the enemy's (the player's did).
M.PLAYER_ANIMS = {
  SLP_ANIM = "SLP_PLAYER_ANIM",
  CONF_ANIM = "CONF_PLAYER_ANIM",
  ENEMY_STAT_DOWN_ANIM = "WOBBLE_ANIM",
}

-- A status animation the cart plays (contract K20: pokecrystal ANIM_<X> sent
-- as `<X>_ANIM`), as an `anim` event on the seat it plays over: CheckTurn's
-- ANIM_SLP / ANIM_CONFUSED / ANIM_IN_LOVE / ANIM_HIT_CONFUSION, the
-- secondary statuses' ANIM_PSN / BRN / FRZ / PAR (Effects.statusAnim),
-- ResidualDamage's ANIM_PSN / BRN / SAP / IN_NIGHTMARE, HandleWeather's
-- ANIM_IN_SANDSTORM and HandleBerserkGene's ANIM_CONFUSED.  An id with a
-- player variant (M.PLAYER_ANIMS) takes it on a player's seat: "the player"
-- is the owner's rule (`isPlayerSeat`), so in a link fight each seat carries
-- its own console's variant, and MediatedBattle.viewerAnim swaps it for a
-- viewer whose monster it is not (Vfx.forStatusAnim dresses it).
function Battle:_statusAnim(fighter, id)
  local variant = M.PLAYER_ANIMS[id]
  if variant and isPlayerSeat(self.mode, fighter) then id = variant end
  return self:_emit("anim", { slot = fighter.slot, side = fighter.side, text = id })
end

-- A move's own clip played for a beat that is not that move's use (K20): the
-- trap's per-turn hit (HandleWrap), ItemRecoveryAnim's RECOVER on a held
-- item's heal, DESTINY BOND's at `checkfaint`.  The id is the move's, as the
-- move's own `anim` is; the seat is the clip's user -- the side the cart's
-- hBattleTurn names while it plays.  Contract K22: none of these is the
-- monster using its move, so every one is `quiet` -- the look alone, no
-- trainer callout and no lunge.
function Battle:_moveAnim(fighter, id, amount)
  return self:_emit("anim", { slot = fighter.slot, side = fighter.side, text = id,
                              amount = amount, quiet = true })
end

-- BattleCommand_FailureText's `.fly_dig` (pokecrystal / pokegold
-- effect_commands.asm): a FLY or DIG (BATTLE_VARS_MOVE_ANIM, by id) whose
-- release missed -- its accuracy, a PROTECT, a matchup of 0 -- has the
-- failure line, then SUBSTATUS_FLYING / _UNDERGROUND off and
-- AppearUserRaiseSub: the user comes back into view.  The move's clip, `quiet`
-- and with no `amount` on the user's seat (K22), is how a client un-hides it.
function Battle:_flyDigAppears(fighter, move)
  local key = Effects.moveKey(move)
  if key == "FLY" or key == "DIG" then self:_moveAnim(fighter, move.id) end
end

-- Contract K22's other half: the cart plays a move's own clip only where its
-- script plays it -- BattleCommand_MoveAnim / MoveAnimNoSub (`ld a,
-- [wAttackMissed] / and a / jp nz, BattleCommand_MoveDelay`), StatUpAnim /
-- StatDownAnim (the same test), and the AnimateCurrentMove a status command
-- runs once it has succeeded (AnimateFailedMove, a MoveDelay, when it has
-- not).  The referee publishes the clip ahead of "<USER> used <MOVE>!" (the
-- client's callout beat) before the script has decided, so `_useMove` files
-- it as this use's (`self.useAnim`) and a path that ends where the cart plays
-- none takes it back here: the event leaves the buffer and the ones after it
-- close the gap in `seq`, so the stream reads as if it was never sent.  Safe
-- because one resolve runs synchronously -- nothing drains the buffer between
-- the clip and the verdict.
function Battle:_noAnim()
  local event = self.useAnim
  if not event then return end
  self.useAnim = nil
  for i = #self.buffer, 1, -1 do
    if self.buffer[i] == event then
      table.remove(self.buffer, i)
      for j = i, #self.buffer do self.buffer[j].seq = self.buffer[j].seq - 1 end
      self.seq = self.seq - 1
      return
    end
  end
end

-- Every seat's party roster, published when -- and only when -- it moved.
--
-- Gen 2's twin of `BattleSim/Turn.lua:_syncTeams`; read that one's header for
-- why the referee is the only party to a mediated fight that can say this, and
-- why it says a ball row and never a sheet.  Same three tokens, same diff, same
-- three call sites, in the same order -- the roster chip does not know which
-- generation drew it.
--
-- A seat whose monster still stands at 0 HP -- a knockout K19 holds until the
-- faint check after the turn routine, or SPIKES / PERISH SONG's -- is held
-- back until that monster's own `faint` (`fainting`, `_faint`'s seat): its
-- roster would show the ball dark before the faint that darkens it, and a
-- faint on ANOTHER seat must not publish it either -- Gen 1's
-- `_syncTeams(fainting)` (src/BattleSim/Turn.lua), the same rule.
function Battle:_syncTeams(fainting)
  for _, fighter in ipairs(self.fighters) do
    local standing = fighter.active and fighter.mons[fighter.active]
    local pending = fighter ~= fainting and standing ~= nil and standing.hp <= 0
    local roster = Events.teamString(fighter.mons)
    if not pending and roster ~= fighter.team then
      fighter.team = roster
      self:_emit("team", {
        slot = fighter.slot, side = fighter.side, team = roster,
      })
    end
  end
end

-- Everything since the last call, in order, and the buffer is emptied.  A
-- caller that drops the returned list drops those events for good, which is
-- deliberate: the alternative -- a buffer that grows until somebody reads it --
-- is a memory leak on a hub whose client has gone quiet.
function Battle:drainEvents()
  local out = self.buffer
  self.buffer = {}
  return out
end

-- ------------------------------------------------------------------
-- the field
-- ------------------------------------------------------------------

function Battle:_foes(fighter)
  local other = (fighter.side == "a") and "b" or "a"
  return self.bySide[other]
end

function Battle:_fighterAtSlot(slot)
  for _, fighter in ipairs(self.fighters) do
    if fighter.slot == slot then return fighter end
  end
  return nil
end

function Battle:_firstLivingFoe(fighter)
  for _, foe in ipairs(self:_foes(fighter)) do
    if activeMon(foe) then return foe end
  end
  return nil
end

-- Which opposing seat an action *nobody chose* swings at.
--
-- Every aim the referee files for itself comes through here: an NPC's pick,
-- the identical pick a human's timeout files, and the lock-in turns of
-- thrash / rage / bide, where nobody is asked for a target because the move
-- does not offer one.
--
-- It used to be `_firstLivingFoe`, which answers "the lowest-numbered living
-- foe" -- the right answer to a question with one possible answer, and the
-- wrong one the moment a side holds two players.  A coop_wild's wild monster
-- and *both* seats of a coop_npc trainer swung at seat 0 every turn of every
-- fight, so the second player on the side was never once attacked.  Reported
-- from a real two-player game, and reproducible in one sitting: 18 damage
-- events, 18 of them on slot 0.
--
-- So: uniform over the living opposing seats.  Three properties make that
-- safe to add to a sim two runtimes have to agree on byte for byte.
--
--   * The draw is on `self.aim`, not `self.rng`.  A draw on the battle's own
--     generator would shift every roll after it and silently rewrite every
--     recorded vector; this one cannot move a number that already exists.
--   * One living foe is answered without drawing at all.  A 1v1, and the lone
--     wild seat of a wild / coop_wild fight, therefore consume nothing and
--     replay exactly as they always did -- the aim stream in those fights is
--     never even touched.
--   * `byte()` is the draw, not `nextInt`.  `nextInt` takes the whole LCG
--     state modulo the span, and this generator's bit 0 alternates every
--     step, so a two-seat side would have got a perfect A-B-A-B rota rather
--     than a spread.  `byte()` reads bits 16..23, which is the reason
--     Rng.lua puts them there.
--
-- Draw order is the parity contract, exactly as it is for `self.rng`: both
-- runtimes call this at the same points, in the same seat order, or their
-- aim streams part company.  tests/fixtures/battle_sim_vectors.json's
-- sibling drivers are what hold that.
function Battle:_autoTarget(fighter)
  local living = {}
  for _, foe in ipairs(self:_foes(fighter)) do
    if activeMon(foe) then living[#living + 1] = foe end
  end
  if #living == 0 then return nil end
  if #living == 1 then return living[1] end
  return living[(self.aim:byte() % #living) + 1]
end

-- Which seat an action actually swings at, given the seat it was aimed at.
--
-- A fight choice always names a living opposing seat when it is made:
-- `_normaliseChoice` refuses an empty one, and the replace phase means the
-- field is whole again before the next choice window opens.  **A mid-turn
-- faint is therefore the only way an aim can go stale** -- in a 2v2 the faster
-- ally KOs the seat the slower ally picked, and without this the slower mon
-- fizzles ("has no target") instead of swinging.
--
-- Preference order:
--   (a) whatever is standing in the SAME field position.  A seat *is* a field
--       position here, so this also covers the case where the seat was emptied
--       and refilled between choice and execution -- the aim the player made
--       still points at a real monster and is honoured unchanged.
--   (b) otherwise the NEAREST living opposing seat: smallest
--       |seat.slot - aimedSlot| (both sit on the same side, so the side base
--       cancels and this is seat-index distance), ties broken toward the lower
--       seat index.  With two seats a side that is simply the adjacent seat;
--       the rule is spelled out so a wider field could not make it ambiguous.
--   (c) otherwise nil -- the opposing side has nothing standing, the battle is
--       ending, and the action is skipped.
--
-- Only the opposing side is ever searched, so nothing here can redirect a move
-- onto the user or its ally; self-targeting and side-wide effects ride the
-- same opposing-seat aim they always did and are untouched.  The answer is
-- bound once per action in `_useMove`, so a multi-hit strike puts every hit on
-- the retargeted seat -- an action retargets, not each of its strikes.
--
-- Byte-identical to the Gen 1 twin (src/BattleSim/Turn.lua): a stolen KO is a
-- field-geometry rule, and the field has the same shape in both games.
function Battle:_retarget(fighter, slot)
  local aimed = self:_fighterAtSlot(slot)
  if aimed and activeMon(aimed) then return aimed end

  local best, bestDistance
  for _, foe in ipairs(self:_foes(fighter)) do
    if activeMon(foe) then
      local distance = foe.slot - slot
      if distance < 0 then distance = -distance end
      if bestDistance == nil or distance < bestDistance
         or (distance == bestDistance and foe.slot < best.slot) then
        best, bestDistance = foe, distance
      end
    end
  end
  return best
end

function Battle:_sideAlive(side)
  for _, fighter in ipairs(self.bySide[side]) do
    -- A monster standing at 0 HP (`_checkFaints`) has not fainted yet: the
    -- cart's LostBattle waits for the check that faints it (wave 5).
    if firstLiving(fighter.mons) or activeMon(fighter) then return true end
  end
  return false
end

function Battle:_sidePlayers(side)
  local out = {}
  for _, fighter in ipairs(self.bySide[side]) do out[#out + 1] = fighter.playerId end
  return out
end

-- A fighter owes a choice when it has something standing, or when it must pick
-- a replacement after a faint.  A player whose last monster fainted in a 2v2 is
-- a spectator for the rest of the fight, and waiting on them would hang the
-- turn.  Multi-turn volatiles auto-fill before the player is asked.
--
-- In the `replace` phase the only thing anybody owes is a replacement: the
-- seats that are still standing answered last turn and are not being asked
-- again, so their standing monster must not hold the phase open.  Everything
-- that reads "who are we waiting on" -- `_anyoneOwes`, the timeout sweep in
-- `tick`, `snapshot().waiting` -- goes through here, which is why the phase
-- test lives in this one function rather than at each of those call sites.
function Battle:_owes(fighter)
  if fighter.choice ~= nil then return false end
  if fighter.mustReplace then
    return firstLiving(fighter.mons) ~= nil
  end
  if self.phase == "replace" then return false end
  if activeMon(fighter) == nil then return false end
  return true
end

-- The forced answer for a recharging or biding seat, or nil.  A recharge is
-- a turn with no move (`recharge`): its seat still takes its place in the
-- turn order -- DetermineMoveOrder compares wCurPlayerMove, the Hyper Beam it
-- used, so it rolls its Quick Claw and its speed tie -- and CheckTurn says
-- "must recharge" when its slot comes (`_rechargeTurn`).  A Bide is a move
-- that is used every turn (wCurPlayerMove stays BIDE): storing (`bideStore`)
-- until its count runs out, then released (`bideRelease`) -- each turn
-- through CheckTurn's gates, so a sleeping, frozen, flinched, confused or
-- paralysed biding monster's CantMove ends it.  A player's Bide is not a
-- lock-in on Gold (`_asksBide`): this is what its FIGHT resolves to.
function Battle:_lockedChoice(fighter, mon)
  if mon.mustRecharge then
    return { action = "skip", recharge = true }
  end
  if mon.bide then
    -- A storing turn reads no target (StoreEnergy ends the move before one
    -- is), so none is picked for it; the release swings at the seat the Bide
    -- began on, or the one the referee picks when that seat is empty.
    if mon.bide.turns > 0 then
      return { action = "fight", move = mon.bide.moveIndex,
               target = mon.bide.targetSlot, bideStore = true }
    end
    local foe = self:_autoTarget(fighter)
    if not foe then return nil end
    return {
      action = "fight",
      move = mon.bide.moveIndex,
      target = mon.bide.targetSlot or foe.slot,
      bideRelease = true,
    }
  end
  return nil
end

-- Whether a biding seat is asked rather than filled.  CheckPlayerLockedIn
-- (pokecrystal engine/battle/core.asm:806-835, pokegold the same) quits on a
-- recharge, a charge, a rampage and ROLLOUT -- not on SUBSTATUS_BIDE -- so the
-- player's battle menu opens during a Bide: FIGHT goes on with it
-- (ParsePlayerAction's `and 1 << SUBSTATUS_BIDE / jr nz, .locked_in`, no move
-- menu: `_normaliseChoice`), PKMN switches it away and PACK uses an item, which
-- ends it (`.reset_bide`, `_resetRage`) -- R2b's finding (h).  The computer's
-- Bide is locked (ParseEnemyAction's `.skip_load`), and so is the wild one's.
function Battle:_asksBide(fighter)
  return isPlayerSeat(self.mode, fighter)
end

-- Inject forced choices for charge release, recharge skip, the computer's
-- Bide, the rampage's next turns and ROLLOUT's (CheckPlayerLockedIn).  A trap
-- is not one on Gold: a wrapped monster picks its moves (wPlayerWrapCount only
-- closes switching and running, `_normaliseChoice`) and its trapper is free --
-- Red's lock-in on both seats is not the cart's here (`_wrapTick` holds
-- HandleWrap).
function Battle:_fillForcedChoices()
  for _, fighter in ipairs(self.fighters) do
    if fighter.choice ~= nil then goto continue end
    local mon = activeMon(fighter)
    if not mon then goto continue end

    if mon.mustRecharge or (mon.bide and not self:_asksBide(fighter)) then
      local locked = self:_lockedChoice(fighter, mon)
      if locked then
        fighter.forced = true
        fighter.choice = locked
        self:_emit("chose", {
          slot = fighter.slot, side = fighter.side, text = fighter.name,
        })
      end
      goto continue
    end

    if mon.charging then
      local c = mon.charging
      fighter.forced = true
      fighter.choice = {
        action = "fight",
        move = c.moveIndex,
        target = c.targetSlot,
      }
      self:_emit("chose", {
        slot = fighter.slot, side = fighter.side, text = fighter.name,
      })
      goto continue
    end

    if mon.thrashing and mon.thrashing.turns > 0 then
      local foe = self:_autoTarget(fighter)
      if foe then
        -- No line here: the rampage's turn says "<USER> used THRASH!" as it
        -- goes (`checkrampage` skips to `rampage`, then `usedmovetext`).
        fighter.forced = true
        fighter.choice = {
          action = "fight",
          move = mon.thrashing.moveIndex,
          target = foe.slot,
        }
        self:_emit("chose", {
          slot = fighter.slot, side = fighter.side, text = fighter.name,
        })
      end
      goto continue
    end

    -- SUBSTATUS_ROLLOUT (CheckPlayerLockedIn's `bit SUBSTATUS_ROLLOUT`): the
    -- next roll is the same move, aimed like a rampage's.
    if mon.rollout and mon.rollout.active then
      local foe = self:_autoTarget(fighter)
      if foe then
        fighter.forced = true
        fighter.choice = {
          action = "fight",
          move = mon.rollout.moveIndex,
          target = foe.slot,
        }
        self:_emit("chose", {
          slot = fighter.slot, side = fighter.side, text = fighter.name,
        })
      end
      goto continue
    end

    -- Rage is not a lock-in on Gold / Crystal: the seat is asked like any
    -- other, and `_resetRage` ends the rage when it picks anything else.

    ::continue::
  end
end

function Battle:_anyDisconnected()
  for _, fighter in ipairs(self.fighters) do
    if not fighter.connected then return true end
  end
  return false
end

-- ------------------------------------------------------------------
-- choices
-- ------------------------------------------------------------------
--
-- Indices arrive zero-based, because that is how they ride on the wire:
-- `move` is 0..3 into the monster's moves, `slot` is 0..5 into the party, and
-- `target` is a 0..3 *field* slot.  They are converted here, once, so nothing
-- downstream has to remember which of the three it is holding.

function Battle:_normaliseChoice(fighter, choice)
  local action = choice.action

  -- Forced replacement: only a living bench switch is accepted.  Fight / item /
  -- run would spend a turn the seat does not have a mon for.
  if fighter.mustReplace then
    if action ~= "switch" then return nil end
    local slot = int(choice.slot, nil)
    if slot == nil then return nil end
    local target = partyIndexOf(fighter, slot)
    local bench = fighter.mons[target]
    if not bench or bench.hp <= 0 then return nil end
    return { action = "switch", slot = target }
  end

  local mon = activeMon(fighter)
  if not mon then return nil end
  -- wPlayerWrapCount: a monster a trapping move holds can be neither recalled
  -- (BattleMenu_PKMN's `.check_trapped`, "can't be recalled") nor run from a
  -- wild fight (TryToRunAway's `.cant_escape`).  Refused rather than filed, as
  -- the menu refuses it; conceding a link fight is the mod's, not a run.
  local wrapped = mon.trapped ~= nil and mon.trapped.turns > 0
  -- A foe's MEAN LOOK closes the same two doors (wave 4): the menu reads the
  -- opponent's SUBSTATUS_CANT_RUN beside the wrap count (`_heldBy`).
  local held = self:_heldBy(fighter)

  if action == "run" then
    if (wrapped or held) and Effects.teleportRunAllowed(self.mode) then return nil end
    return { action = "run" }
  end

  -- FIGHT during a player's Bide (`_asksBide`): ParsePlayerAction goes to
  -- `.locked_in` before any move menu, so whatever slot the client named, the
  -- answer is the Bide going on -- storing, or its release.
  if action == "fight" and mon.bide then
    local locked = self:_lockedChoice(fighter, mon)
    if locked then return locked end
    return { action = "skip" }
  end

  if action == "item" then
    -- The computer never files an item (contract K16): a trainer's is
    -- AI_SwitchOrTryItem's, at the head of Battle_PlayerFirst /
    -- Battle_EnemyFirst (`_aiSwitchesAndItems`), and wildlife has no bag and
    -- no hands.  Refused rather than ignored, so a seat of the computer's that
    -- is somehow handed one never spends the turn on it.
    if isComputerSeat(self.mode, fighter) then return nil end
    local item = str(choice.item)
    if not item then return nil end
    -- A fighter with a bag sheet must actually hold the stack.
    -- Seats with no bag stay permissive so headless fixtures can still item.
    if fighter.bag and not self:_bagHas(fighter, item) then return nil end
    local effect = Effects.itemEffect(item)
    if choice.target ~= nil and choice.target ~= fighter.slot then
      return self:_allyItem(fighter, choice, item, effect)
    end
    local out = { action = "item", item = item }
    if choice.slot ~= nil then
      local slot = int(choice.slot, nil)
      if slot == nil then return nil end
      local target = partyIndexOf(fighter, slot)
      if not fighter.mons[target] then return nil end
      out.slot = target
    end
    if choice.move ~= nil then
      local move = int(choice.move, nil)
      if move == nil then return nil end
      out.move = move + 1
    elseif effect and effect.needsMove then
      return nil
    end
    -- Gen 1: Potion/Ether/status/vitamin on a KO, and Revive on a living
    -- mon, never leave the picker. Refuse here so a submitted choice cannot
    -- spend the bag or the turn.
    local targetMon = fighter.mons[out.slot or fighter.active]
    if targetMon then
      if effect and effect.faintedOnly and targetMon.hp > 0 then return nil end
      if targetMon.hp <= 0 and Effects.itemFailsOnFainted(effect) then return nil end
      -- "It won't have any effect." (FX-R2): the player's bag answers an item
      -- that would do nothing without using it, and the seat chooses again.
      if self:_itemWontHaveEffect(fighter, effect, item, out.slot or fighter.active, out.move) then
        return nil
      end
    end
    -- A POKé DOLL outside a wild fight is not used either: PokeDollEffect's
    -- `.not_wild` leaves wItemEffectSucceeded 0, and the pack's `.BattleOnly`
    -- answers with OAK's ItemOakWarningText and stays open -- no item spent,
    -- no turn (FX-R2; the client's own line).
    if effect and effect.pokeDoll and not Effects.isWildMode(self.mode) then
      return nil
    end
    return out
  end

  if action == "switch" then
    -- ...and never a voluntary switch: a trainer's is AI_Switch's
    -- (`_aiSwitch`), its successor after a faint the replace branch above,
    -- filed through `autoPick` (FindMonInOTPartyToSwitchIntoBattle).
    if isComputerSeat(self.mode, fighter) then return nil end
    if wrapped or held then return nil end
    local slot = int(choice.slot, nil)
    if slot == nil then return nil end
    local target = partyIndexOf(fighter, slot)
    local bench = fighter.mons[target]
    if not bench or bench.hp <= 0 or target == fighter.active then return nil end
    return { action = "switch", slot = target }
  end

  if action == "fight" then
    local index = int(choice.move, nil)
    if index == nil then return nil end
    -- ParsePlayerAction's `.encored` (wave 4): an ENCOREd monster's FIGHT is
    -- its LAST_MOVE with no move menu -- whatever slot the client named --
    -- and CheckTurn, not the menu, answers a Disable on it.
    local encored = mon.encore ~= nil and mon.moves[mon.encore.moveIndex] ~= nil
    if encored then index = mon.encore.moveIndex - 1 end
    -- `.CheckPlayerHasUsableMoves` (`noUsableMoves`): with no slot to pick
    -- the menu never opens and the move is Struggle, whatever index the
    -- client named ("<MON> has no moves left!" is the menu's own line, the
    -- client's).  An ENCOREd monster skips the menu (`.encored`) and with it
    -- the check: its move at 0 PP is BattleCommand_DoTurn's `.out_of_pp`.
    local struggle = not encored and noUsableMoves(mon)
    local move = mon.moves[index + 1]
    if not struggle then
      if not move then return nil end
      -- An empty slot or the DISABLEd one is refused, as the menu refuses it.
      if not encored and move.pp <= 0 then return nil end
      if not encored and mon.disable and mon.disable.turns > 0
         and mon.disable.moveIndex == index + 1 then
        return nil
      end
    end
    -- BATON PASS's successor (wave 4), asked up front as Gen 3's `pass` is: a
    -- zero-based party position, refused when it names nobody; whether it
    -- can still fight is `_batonPass`'s question when the move lands.
    local pass = nil
    if choice.pass ~= nil then
      local named = int(choice.pass, nil)
      if named == nil then return nil end
      pass = partyIndexOf(fighter, named)
      if not fighter.mons[pass] then return nil end
    end

    local targetFighter
    if choice.target ~= nil then
      targetFighter = self:_fighterAtSlot(int(choice.target, -1))
      -- A named target that is empty or on the chooser's own side is refused
      -- rather than redirected: redirecting would spend somebody's turn on a
      -- monster they did not pick, and the client can ask again.
      -- A seat mid-replace (mustReplace, no active yet) is still a legal aim:
      -- switches resolve before fights, so the mon will be out when the move
      -- lands.
      if not targetFighter or targetFighter.side == fighter.side then
        return nil
      end
      if not activeMon(targetFighter) and not targetFighter.mustReplace then
        return nil
      end
    else
      -- Deliberately `_firstLivingFoe` and not `_autoTarget`: this is a
      -- *player's* move with the aim left off, and the answer to that is a
      -- predictable default the client can show, not a die roll.  Only the
      -- aims nobody chose spread.
      targetFighter = self:_firstLivingFoe(fighter)
      if not targetFighter then
        for _, foe in ipairs(self:_foes(fighter)) do
          if foe.mustReplace then targetFighter = foe; break end
        end
      end
      if not targetFighter then
        -- Same leftover as `_autoChoiceOrSkip`: a living seat with nobody
        -- across the field to aim at spends the turn rather than hanging
        -- the window. Solo's choice clock is 0, so a refused FIGHT used
        -- to mark the band answered and wait for WILD forever.
        return { action = "skip" }
      end
    end
    -- A Struggle keeps a slot that names a move (or slot 1) for the code that
    -- reads `choice.move`; `struggle` is what every reader asks first.
    return { action = "fight", move = (struggle and not move) and 1 or index + 1,
             target = targetFighter.slot, pass = pass, struggle = struggle or nil }
  end

  return nil
end

-- The party rows a PP item restores (`_resolveOneItem`): RestorePP /
-- Elixer_RestorePPofAllMoves write the PARTY's PP -- Transform's put-aside
-- list (`preTransform.moves`) under a Transform, MIMIC's saved rows
-- (`preMimic`) over its slots -- for the monster on the field, its own list
-- otherwise.  Returns the saved Transform record (or nil), the MIMIC rows
-- (or an empty table) and the list.
local function ppRowsOf(fighter, mon, partyIdx)
  local onField = partyIdx == fighter.active
  local saved = onField and mon.transformed and mon.preTransform or nil
  local mimic = (onField and not saved and type(mon.preMimic) == "table") and mon.preMimic or {}
  local list = saved and saved.moves or (mon.moves or {})
  return saved, mimic, list
end

-- Whether a row's PP is already at its maximum (RestorePP's `.restore_some`
-- finding nothing to add).
local function ppFull(move)
  return move.pp >= max(int(move.maxPp, move.pp), move.pp, 1)
end

-- Whether the player's item would do nothing, which the cart's bag answers
-- with "It won't have any effect." and does NOT use -- no item spent, no turn
-- (FX-R2; pokegold engine/items/item_effects.asm, the pack's `.BattleOnly` /
-- `.BattleField` keep the menu open on wItemEffectSucceeded 2 / 0):
--
--   * X ACCURACY, GUARD SPEC., DIRE HIT on a monster whose bit is already set
--     (XAccuracyEffect / GuardSpecEffect / DireHitEffect, WontHaveAnyEffect_
--     NotUsedMessage);
--   * an HP item on a monster at full HP (ItemRestoreHP's IsMonAtFullHealth;
--     FULL RESTORE then tries FullyHealStatus, below);
--   * a status cure with no status of its kind to cure (UseStatusHealer) --
--     save a FULL HEAL / HEAL POWDER / MIRACLEBERRY (GetItemHealingAction's
--     %11111111) on the confused monster in battle (IsItemUsedOnConfusedMon);
--   * an ETHER on a move at full PP, an ELIXER on a monster whose every move
--     is (RestorePP, PPRestoreItem_NoEffect).
--
-- An X item at +6 or on a stat of 999 is NOT one: XItemEffect prints
-- UseItemText (spending it) before RaiseStat fails, and the turn goes.  The
-- fainted cases are refused beside this (`itemFailsOnFainted`, `faintedOnly`).
function Battle:_itemWontHaveEffect(fighter, effect, item, partyIdx, moveIdx)
  local mon = fighter.mons[partyIdx]
  if type(effect) ~= "table" or not mon then return false end
  local onField = partyIdx == fighter.active
  if effect.xAccuracy then return onField and mon.xAccuracy == true end
  if effect.focusEnergy then return onField and mon.focusEnergy == true end
  if effect.mist then return onField and mon.mist == true end
  if mon.hp <= 0 then return false end
  local confused = onField and int(mon.confusion, 0) > 0
  if effect.heal or effect.healFull then
    if mon.hp < mon.maxHp then return false end
    if effect.clearAllStatus then return mon.status == nil and not confused end
    return true
  end
  if effect.clearStatuses then
    if mon.status and effect.clearStatuses[mon.status] then return false end
    return not (M.CURES_CONFUSION[item] and confused)
  end
  if effect.ppRestore then
    local _, mimic, list = ppRowsOf(fighter, mon, partyIdx)
    local move = mimic[moveIdx] or list[moveIdx]
    return move ~= nil and ppFull(move)
  end
  if effect.ppRestoreAll then
    local _, mimic, list = ppRowsOf(fighter, mon, partyIdx)
    for i = 1, #list do
      local move = mimic[i] or list[i]
      if move and not ppFull(move) then return false end
    end
    return true
  end
  return false
end

-- Returns true when the choice is now held for this turn, false otherwise.
-- False is the whole of the error report on purpose: the reasons a choice is
-- refused (wrong phase, unknown player, disconnected, already answered, an
-- index that names nothing) are all things the client can see for itself, and a
-- string here would be a second vocabulary to keep in step across two runtimes.
function Battle:submitChoice(playerId, choice)
  if self.phase ~= "choice" and self.phase ~= "replace" then return false end
  if type(choice) ~= "table" then return false end

  local fighter = self.byId[str(playerId) or ""]
  if not fighter then return false end
  -- disconnect() pauses the clock but used to keep taking answers from the
  -- same socket (SESSION_LEAVE leaves TCP up). Refuse until reconnect().
  if not fighter.connected then return false end
  if not ACTIONS[choice.action] then return false end

  -- The replace phase belongs to the seats that owe a send-out and to nobody
  -- else: a standing seat's fight would be an answer to a turn that has not
  -- opened yet, and taking it here would spend it before the player saw the
  -- successor come out.  Refused rather than queued, so the client asks again
  -- on the `turn` that follows the send.
  if self.phase == "replace" and not self:_owes(fighter) then return false end

  if choice.action == "cancel" then
    -- A forced replacement is not a decision that can be taken back: the field
    -- is a monster short until it is answered, so `unchose` here would only
    -- hand the seat a second way to hold the fight open.
    if self.phase == "replace" then return false end
    if fighter.choice == nil then return false end
    -- A referee-filled answer is not the player's to take back.  Recharge,
    -- Bide, a rampage and a charge release all fill the seat at `_openTurn`;
    -- without this a client could cancel out of a lock-in, and on a turn
    -- where *every* seat is forced `_openTurn` left no deadline, so the
    -- cleared choice would hang the fight with nothing left to time it out.
    if fighter.forced then return false end
    self:_emit("unchose", {
      slot = fighter.slot, side = fighter.side, text = fighter.name,
    })
    fighter.choice = nil
    return true
  end

  if fighter.choice ~= nil then return false end   -- one answer per turn
  if fighter.mustReplace then
    if choice.action ~= "switch" then return false end
  elseif not activeMon(fighter) then
    return false
  end

  local normalised = self:_normaliseChoice(fighter, choice)
  if not normalised then return false end

  fighter.choice = normalised
  -- Peers need this for the wait line: without it, only the chooser's own
  -- client knows they answered (there is no `act` fan-out on the mediated path).
  self:_emit("chose", {
    slot = fighter.slot, side = fighter.side, text = fighter.name,
  })
  self:_maybeResolve()
  return true
end

function Battle:_anyoneOwes()
  for _, fighter in ipairs(self.fighters) do
    if self:_owes(fighter) then return true end
  end
  return false
end

function Battle:_maybeResolve()
  if self.phase ~= "choice" and self.phase ~= "replace" then return false end
  -- A leftover or forced fill must not complete the turn while a seat is
  -- away: the clock is paused for them, and resolving would spend it.
  -- reconnect() calls this once everyone is back.
  if self:_anyDisconnected() then return false end
  for _, fighter in ipairs(self.fighters) do
    if self:_owes(fighter) then return false end
  end
  if self.phase == "replace" then
    self:_closeReplace()
    return true
  end
  self:_resolveTurn()
  return true
end

-- A human seat's timeout pick: bag cures/heals/X-items when present, else SE /
-- status / setup / switch -- the referee's own policy, deterministic.  The
-- computer's seats never come here: theirs is the cart's AI (`_computerChoice`).
local AUTO_STATUS_PRI = {
  [32] = 4, -- SLEEP_EFFECT
  [67] = 3, -- PARALYZE_EFFECT
  [66] = 2, -- POISON_EFFECT
  [49] = 1, -- CONFUSION_EFFECT
  [84] = 1, -- LEECH_SEED_EFFECT
}
-- Self-boost / screen / substitute. Values are stage keys, or true for flags.
local AUTO_SETUP = {
  [10] = "atk", [11] = "def", [12] = "spe", [13] = "spa",
  [50] = "atk", [51] = "def", [52] = "spe", [53] = "spa",
  [47] = true, -- FOCUS_ENERGY
  [64] = true, -- LIGHT_SCREEN
  [65] = true, -- REFLECT
  [79] = true, -- SUBSTITUTE
}
-- Prefer stronger heals first (gym-AI style).
local AUTO_HEAL_PREF = {
  "FULL_RESTORE", "MAX_POTION", "HYPER_POTION", "SUPER_POTION",
  "LEMONADE", "SODA_POP", "FRESH_WATER", "POTION",
}
local AUTO_STATUS_CURE = {
  poison = { "FULL_RESTORE", "FULL_HEAL", "ANTIDOTE" },
  toxic = { "FULL_RESTORE", "FULL_HEAL", "ANTIDOTE" },
  burn = { "FULL_RESTORE", "FULL_HEAL", "BURN_HEAL" },
  freeze = { "FULL_RESTORE", "FULL_HEAL", "ICE_HEAL" },
  sleep = { "FULL_RESTORE", "FULL_HEAL", "AWAKENING" },
  paralysis = { "FULL_RESTORE", "FULL_HEAL", "PARLYZ_HEAL" },
}
local AUTO_X_ITEM = {
  { id = "X_ATTACK", stat = "atk" },
  { id = "X_DEFEND", stat = "def" },
  { id = "X_SPEED", stat = "spe" },
  { id = "X_SPECIAL", stat = "spa" },
  { id = "DIRE_HIT", flag = "focusEnergy" },
  { id = "GUARD_SPEC", flag = "mist" },
}

function Battle:_effectivenessProduct(moveType, defender)
  local percents = self:_typePercents(moveType, defender)
  local eff = 1
  for _, pct in ipairs(percents) do eff = eff * pct / 100 end
  return eff
end

function Battle:_bagHas(fighter, itemId)
  return fighter.bag and (fighter.bag[itemId] or 0) > 0
end

function Battle:_spendBag(fighter, itemId)
  if not fighter.bag then return end
  local n = fighter.bag[itemId]
  if not n then return end
  if n <= 1 then fighter.bag[itemId] = nil else fighter.bag[itemId] = n - 1 end
end

function Battle:_bestSeBench(fighter, defender)
  if not defender then return nil end
  local best, bestEff = nil, 1
  for i = 1, #fighter.mons do
    if i ~= fighter.active then
      local bench = fighter.mons[i]
      if bench and bench.hp > 0 then
        local maxEff = 1
        for j = 1, #bench.moves do
          local m = bench.moves[j]
          if m.pp > 0 and m.power > 0 then
            local eff = self:_effectivenessProduct(m.type, defender)
            if eff > maxEff then maxEff = eff end
          end
        end
        if maxEff > 1 then
          if not best or maxEff > bestEff or (maxEff == bestEff and i < best) then
            best, bestEff = i, maxEff
          end
        end
      end
    end
  end
  return best
end

-- Bag item for the active mon: cure → heal ≤50% → X-item while stages flat.
-- A human seat's own bag only: the computer's seats never come here (their
-- items are AI_TryItem's, `_computerChoice`), so no wild monster or trainer
-- reaches into a bag through it.
function Battle:_autoItemChoice(fighter, mon)
  if not fighter.bag then return nil end

  if mon.status then
    local list = AUTO_STATUS_CURE[mon.status]
    if list then
      for _, id in ipairs(list) do
        if self:_bagHas(fighter, id) then
          return { action = "item", item = id, slot = fighter.active }
        end
      end
    end
  end

  if mon.hp < mon.maxHp and mon.hp * 2 <= mon.maxHp then
    for _, id in ipairs(AUTO_HEAL_PREF) do
      if self:_bagHas(fighter, id) then
        local effect = Effects.itemEffect(id)
        if effect and (effect.heal or effect.healFull or effect.clearAllStatus) then
          return { action = "item", item = id, slot = fighter.active }
        end
      end
    end
  end

  local stagesFlat = mon.stages.atk <= 0 and mon.stages.def <= 0
    and mon.stages.spe <= 0 and mon.stages.spa <= 0
  if stagesFlat and not mon.focusEnergy and not mon.mist then
    for _, row in ipairs(AUTO_X_ITEM) do
      if self:_bagHas(fighter, row.id) then
        if row.flag == "focusEnergy" and not mon.focusEnergy then
          return { action = "item", item = row.id }
        elseif row.flag == "mist" and not mon.mist then
          return { action = "item", item = row.id }
        elseif row.stat and (mon.stages[row.stat] or 0) <= 0 then
          return { action = "item", item = row.id }
        end
      end
    end
  end

  return nil
end

function Battle:_autoChoice(fighter) return self:_onOwnTypes("_autoChoiceBody", fighter) end

function Battle:_autoChoiceBody(fighter)
  if fighter.mustReplace then
    local foe = self:_autoTarget(fighter)
    local defender = foe and activeMon(foe)
    local se = self:_bestSeBench(fighter, defender)
    if se then return { action = "switch", slot = se } end
    local next_ = firstLiving(fighter.mons)
    if next_ then return { action = "switch", slot = next_ } end
    return nil
  end

  local mon = activeMon(fighter)
  if not mon then return nil end

  if mon.charging then
    local c = mon.charging
    return { action = "fight", move = c.moveIndex, target = c.targetSlot }
  end
  if mon.mustRecharge or mon.bide then
    local locked = self:_lockedChoice(fighter, mon)
    if locked then return locked end
  end
  -- A wrapped monster fights on but cannot switch (`_normaliseChoice`), so
  -- none of the retreats below is open to it -- nor to one a foe's MEAN LOOK
  -- holds (wave 4).
  local canSwitch = not (mon.trapped and mon.trapped.turns > 0) and not self:_heldBy(fighter)
  if mon.thrashing and mon.thrashing.turns > 0 then
    local foe = self:_autoTarget(fighter)
    if foe then
      return {
        action = "fight",
        move = mon.thrashing.moveIndex,
        target = foe.slot,
      }
    end
  end
  local foe = self:_autoTarget(fighter)
  if not foe then
    for _, f in ipairs(self:_foes(fighter)) do
      if f.mustReplace then foe = f; break end
    end
  end
  if not foe then return nil end
  local defender = activeMon(foe)
  if not defender then
    local pick = 1
    for i = 1, #mon.moves do
      if mon.moves[i].pp > 0 then pick = i; break end
    end
    return { action = "fight", move = pick, target = foe.slot }
  end

  local itemPick = self:_autoItemChoice(fighter, mon)
  if itemPick then return itemPick end

  local foeBoosted = (defender.stages.atk or 0) >= 2
    or (defender.stages.def or 0) >= 2
    or (defender.stages.spe or 0) >= 2
    or (defender.stages.spa or 0) >= 2
    or defender.focusEnergy
  local foeSub = (defender.substitute or 0) > 0
  local weSlower = self:_speedOf(fighter, mon) < self:_speedOf(foe, defender)

  -- Critical HP: SE retreat (heal already tried via bag).
  if canSwitch and mon.hp * 4 <= mon.maxHp then
    local se = self:_bestSeBench(fighter, defender)
    if se then return { action = "switch", slot = se } end
  end

  -- Behind a boosted / subbed foe at mid-low HP: prefer an SE bench mon.
  if canSwitch and (foeBoosted or foeSub) and mon.hp * 2 <= mon.maxHp then
    local se = self:_bestSeBench(fighter, defender)
    if se then return { action = "switch", slot = se } end
  end

  local function disabled(i)
    return mon.disable and mon.disable.turns > 0 and mon.disable.moveIndex == i
  end

  local pick, pickEff, pickPow = nil, -1, -1
  for i = 1, #mon.moves do
    local m = mon.moves[i]
    if m.pp > 0 and m.power > 0 and not disabled(i) then
      local eff = self:_effectivenessProduct(m.type, defender)
      if not pick or eff > pickEff
         or (eff == pickEff and m.power > pickPow)
         or (eff == pickEff and m.power == pickPow and i < pick) then
        pick, pickEff, pickPow = i, eff, m.power
      end
    end
  end

  if canSwitch and ((not pick) or pickEff == 0) then
    local se = self:_bestSeBench(fighter, defender)
    if se then return { action = "switch", slot = se } end
  end

  if pick and pickEff > 1 then
    return { action = "fight", move = pick, target = foe.slot }
  end

  -- Status fails against a Substitute; skip it and trade damage instead.
  if not defender.status and not foeSub then
    local statusPick, statusPri = nil, -1
    for i = 1, #mon.moves do
      local m = mon.moves[i]
      if m.pp > 0 and not disabled(i) and m.power == 0 then
        local pri = AUTO_STATUS_PRI[m.effect]
        if pri and (pri > statusPri
                    or (pri == statusPri and (not statusPick or i < statusPick))) then
          statusPick, statusPri = i, pri
        end
      end
    end
    if statusPick and (weSlower or foeBoosted or not pick or pickEff <= 1) then
      return { action = "fight", move = statusPick, target = foe.slot }
    end
  end

  local stagesFlat = mon.stages.atk <= 0 and mon.stages.def <= 0
    and mon.stages.spe <= 0 and mon.stages.spa <= 0
  -- Do not set up into a boosted foe, behind a substitute, or while slower
  -- at mid-low HP — hit or switch instead.
  if stagesFlat and not mon.focusEnergy and not foeBoosted and not foeSub
     and not (weSlower and mon.hp * 2 <= mon.maxHp) then
    local setupPick = nil
    for i = 1, #mon.moves do
      local m = mon.moves[i]
      if m.pp > 0 and not disabled(i) and m.power == 0 then
        local kind = AUTO_SETUP[m.effect]
        -- A screen already up on this side would only fail (BattleCommand_
        -- Screen's second cast), so it is no setup at all.
        if (m.effect == 64 and self.screens[fighter.side].lightScreen > 0)
           or (m.effect == 65 and self.screens[fighter.side].reflect > 0) then
          kind = nil
        end
        if kind == true or (type(kind) == "string" and (mon.stages[kind] or 0) <= 0) then
          if not setupPick or i < setupPick then setupPick = i end
        end
      end
    end
    if setupPick then
      return { action = "fight", move = setupPick, target = foe.slot }
    end
  end

  if not (pick and pickEff > 0) then
    pick, pickPow = nil, -1
    for i = 1, #mon.moves do
      local m = mon.moves[i]
      if m.pp > 0 and not disabled(i) then
        if not pick or m.power > pickPow
           or (m.power == pickPow and i < pick) then
          pick, pickPow = i, m.power
        end
      end
    end
  end

  pick = pick or 1
  -- No slot with PP but a DISABLEd one (an empty sheet included) is
  -- Struggle, not a hang: `_autoChoiceOrSkip` flags it (`noUsableMoves`).
  return { action = "fight", move = pick, target = foe.slot }
end

-- What autoPick / the timeout sweep files when `_autoChoice` has no answer.
--
-- A living seat in the choice phase that `_autoChoice` cannot describe (empty
-- moves, nothing across the field to aim at) used to return nil, so nothing
-- was filed. The hub then waited out BATTLE_CHOICE_TIMEOUT and retried the
-- same nil (deadline pushed). Solo sets SOLO_CHOICE_TIMEOUT to 0, which this
-- file reads as "no deadline at all", so the NPC never files, the player has
-- already answered, and the band sits on "Waiting for X..." with RUN refused
-- in a trainer fight -- a battle with no way out.
--
-- An empty sheet with a living foe is now a fight (`_autoChoice` names slot 1;
-- `_useMove` turns that into Struggle). Skip remains for the leftover case:
-- a living seat with nobody across the field to aim at. A mustReplace seat
-- with no living bench stays nil: that seat cannot skip a send-out, and
-- `_checkOver` should have ended the fight.
function Battle:_autoChoiceOrSkip(fighter)
  local auto = self:_autoChoice(fighter)
  -- An ENCOREd monster (wave 4): ParsePlayerAction's `.encored` reads
  -- wLastPlayerMove with no move menu -- the timed-out player's FIGHT is the
  -- encored slot.
  local mon = activeMon(fighter)
  local locked = auto ~= nil and mon ~= nil and (auto.bideStore or auto.bideRelease
    or mon.charging or (mon.thrashing and mon.thrashing.turns > 0)) and true or false
  if auto and auto.action == "fight" and mon and mon.encore and not locked
     and mon.moves[mon.encore.moveIndex] then
    auto.move = mon.encore.moveIndex
  elseif auto and auto.action == "fight" and mon and not locked and noUsableMoves(mon) then
    -- A timed-out player's menu, which `.CheckPlayerHasUsableMoves` never
    -- opens: Struggle, decided here, as it is chosen.
    auto.struggle = true
  end
  if auto then return auto end
  if self.phase == "choice" and activeMon(fighter) then
    return { action = "skip" }
  end
  return nil
end

-- "The player" a computer seat's AI reads (wBattleMon): the seat its move is
-- aimed at when that one is standing, else the seat across from it (the same
-- index on the other side), else the first living foe -- the cart's 1v1
-- widened to a field (the header's policy).  nil with nobody standing.
function Battle:_aiFoe(fighter, targetSlot)
  local aimed = targetSlot and self:_fighterAtSlot(targetSlot) or nil
  if aimed and aimed.side ~= fighter.side and activeMon(aimed) then return aimed end
  local across = self:_foes(fighter)[fighter.index]
  if across and activeMon(across) then return across end
  return self:_firstLivingFoe(fighter)
end

-- AIChooseMove (AiMove.evaluate), run in BattleTurn right after
-- HandleBerserkGene -- the turn's first draws but Berserk Gene's, before the
-- player's menu -- for every computer trainer seat with a monster out, in
-- field order, whether its answer is then filed by `autoPick` (the cart's
-- move) or through `submitChoice` (a script's, which stands: the cart's draws
-- are taken all the same).  Each seat first draws its aim on the aim stream
-- (`_autoTarget`: "the player" its move targets, `_aiFoe`); a lock-in
-- (CheckEnemyLockedIn) draws nothing and is `_fillForcedChoices`'.
function Battle:_aiChooseMoves()
  for _, fighter in ipairs(self.fighters) do
    if isTrainerSeat(self.mode, fighter) and activeMon(fighter) then
      local foe = self:_autoTarget(fighter)
      if foe then
        local result = AiMove.evaluate(self, fighter, self:_aiFoe(fighter, foe.slot))
        fighter.aiPick = { slot = result.slot, target = foe.slot }
      end
    end
  end
end

-- The computer's answer for its seat (contract K16; the header's policy),
-- filed by `autoPick` and by the timeout sweep -- never `_autoChoice`.
--
--   * A replacement owed after a faint: `aiReplace`, its slot decided by
--     FindMonInOTPartyToSwitchIntoBattle at the send-out (`_resolveSwitches`),
--     after side a's successors are on the field -- DoubleSwitch's
--     PlayerPartyMonEntrance before EnemyPartyMonEntrance -- so that is the
--     monster it is scored against.  A wild seat has no bench.
--   * The move's target: `_autoTarget` (the aim stream), drawn first.
--   * A wild monster (ParseEnemyAction `.not_linked`): ENCORE's move with no
--     byte; otherwise `wildPick`, whose `.loop2` bytes `_wildPicks` draws at
--     ParseEnemyAction's place in the turn.  (Its lock-ins are
--     `_fillForcedChoices`'.)
--   * A trainer: AIChooseMove's slot (`_aiChooseMoves`, drawn as the turn
--     opened), then ParseEnemyAction: ENCORE's move, else
--     `.continue`'s Struggle when no slot is usable (AiMove.usableMove: the
--     first empty slot ends the walk), else the AI's slot as it chose it --
--     a disabled or an empty-PP one is never repaired: CheckTurn's
--     MoveDisabled / DoTurn's `.out_of_pp` fail it (`_runGates`, `_useMove`).
--
-- `fighter.aiMove` is the move ParseEnemyAction's UpdateMoveData loaded
-- (wEnemyMoveStruct), which AI_SwitchOrTryItem's type checks read.
function Battle:_computerChoice(fighter)
  if fighter.mustReplace then
    if not firstLiving(fighter.mons) then return nil end
    return { action = "switch", aiReplace = true }
  end
  local mon = activeMon(fighter)
  if not mon then return nil end
  -- A trainer's aim was drawn with its AIChooseMove at the turn's head.
  local aimed = fighter.aiPick and fighter.aiPick.target or nil
  local foe = aimed and self:_fighterAtSlot(aimed) or self:_autoTarget(fighter)
  if not foe then
    for _, f in ipairs(self:_foes(fighter)) do
      if f.mustReplace then foe = f; break end
    end
  end
  if not foe then
    if self.phase == "choice" then return { action = "skip" } end
    return nil
  end
  local encored = mon.encore ~= nil and mon.moves[mon.encore.moveIndex] ~= nil
  local choice = { action = "fight", target = foe.slot }
  if isWildSeat(self.mode, fighter) then
    if encored then
      choice.move = mon.encore.moveIndex
      fighter.aiMove = mon.moves[choice.move]
    else
      choice.move = 1
      choice.wildPick = true
    end
    return choice
  end
  local pick = fighter.aiPick and fighter.aiPick.slot or nil
  local usable = AiMove.usableMove(mon)
  if encored then
    choice.move = mon.encore.moveIndex
  elseif usable == nil then
    choice.move = 1
    choice.struggle = true
  else
    choice.move = pick or usable
  end
  fighter.aiMove = choice.struggle and STRUGGLE or mon.moves[choice.move]
  return choice
end

-- ParseEnemyAction's wild pick (`.loop2`, AiMove.wildPick) for every wild seat
-- whose answer is still pending (`wildPick`), at ParseEnemyAction's place in
-- the turn: after the player's ball (the item's bytes come first: BattleMenu
-- uses it, ParsePlayerAction's `.reset_bide` then parses) and a failed RUN's
-- byte, before PlayerSwitch's PursuitSwitch (`_resolveSwitches`) and
-- DetermineMoveOrder (`_resolveFights`) -- `_resolveTurn` calls it ahead of
-- the switches when a seat switches, after the items otherwise.  Nothing after
-- a RUN that got away or a capture (the fight is over).  No slot usable is
-- Struggle (`.struggle`), with no byte.  The counters ParseEnemyAction resets
-- by the move it loaded (`_resetRageFor`) are reset here, once it is loaded.
function Battle:_wildPicks()
  for _, fighter in ipairs(self.fighters) do
    if self.result then return end
    local choice = fighter.choice
    local mon = activeMon(fighter)
    if choice and choice.wildPick then
      choice.wildPick = nil
      if mon then
        local slot = AiMove.wildPick(self, fighter)
        if slot then
          choice.move = slot
        else
          choice.move = 1
          choice.struggle = true
        end
        fighter.aiMove = choice.struggle and STRUGGLE or mon.moves[choice.move]
        self:_resetRageFor(fighter)
      end
    end
  end
end

-- File that pick for a seat that has nobody to send one.
--
-- The npc side of a coop_npc is seated like any other fighter and has no
-- connection behind it, so without this the referee would wait out the whole
-- choice deadline every turn and then auto-pick anyway -- a minute a turn, for a
-- decision nothing was ever going to make.  A computer seat's answer is the
-- cart's own (`_computerChoice`: AIChooseMove, the wild pick, the AI's
-- replacement); any other seat filed here gets the timeout's pick
-- (`_autoChoiceOrSkip`).
--
-- Answers true when a choice was actually filed, so a caller can loop until the
-- machine stops owing.  Filing one may resolve the turn and open the next, which
-- is what makes that loop the thing that carries the fight forward.
function Battle:autoPick(playerId)
  if self.phase ~= "choice" and self.phase ~= "replace" then return false end
  local fighter = self.byId[str(playerId) or ""]
  if not fighter then return false end
  if fighter.choice ~= nil then return false end
  -- Same rule as a human's: in the replace phase only the seats that owe a
  -- send-out may file, so an NPC that is still standing does not answer a turn
  -- that has not opened.  `Hub:fillNpcChoices` calls this in a loop and stops
  -- when nothing files, so the false is how the loop learns to stop.
  if self.phase == "replace" and not self:_owes(fighter) then return false end
  if not fighter.mustReplace and not activeMon(fighter) then return false end

  local auto
  if isComputerSeat(self.mode, fighter) then
    auto = self:_computerChoice(fighter)
  else
    auto = self:_autoChoiceOrSkip(fighter)
  end
  if not auto then return false end
  fighter.choice = auto
  self:_emit("chose", {
    slot = fighter.slot, side = fighter.side, text = fighter.name,
  })
  self:_maybeResolve()
  return true
end

-- ------------------------------------------------------------------
-- resolution
-- ------------------------------------------------------------------

function Battle:_openTurn()
  -- A side that is already down must not be asked for a move. Without this,
  -- a faint that left the field in `choice` (or `_closeReplace` after an
  -- empty send-out) opened a window nobody across the field could answer,
  -- and Solo's zero timeout left the band on "Waiting for WILD...".
  if self:_checkOver() then return end
  self.phase = "choice"
  self.resolveDeadline = nil
  self.forcedPending = false
  for _, fighter in ipairs(self.fighters) do
    fighter.choice = nil
    fighter.forced = nil
    -- wEnemyMoveStruct as this turn's ParseEnemyAction will load it
    -- (`_computerChoice`, `_wildPicks`); a lock-in's is its choice's move.
    fighter.aiMove = nil
    -- This turn's AIChooseMove (`_aiChooseMoves`).
    fighter.aiPick = nil
    -- CheckPlayerLockedIn resets both SUBSTATUS_FLINCHED bits as the player
    -- is asked for a move (pokecrystal engine/battle/core.asm:581-604,
    -- pokegold the same), so a flinch landed on a monster that had already
    -- moved -- King's Rock asks nobody whether the target went first -- dies
    -- here instead of costing it the next turn.  The cart's one exception:
    -- the check returns before the reset while the player's monster must
    -- recharge.  "The player" is a `badgeRules` seat, and there the skip is
    -- kept per seat for its own fielded monster, as the Gen 1 twin keeps
    -- pokered's; the enemy's bit the skip would also spare is never set at
    -- that point (the move that left the player recharging was Hyper Beam,
    -- which runs no `kingsrock` and flinches nothing).  A link fight has no
    -- single player, so there the reset is unconditional.  The flag a skip
    -- keeps is never read: CheckTurn asks about recharging before flinching,
    -- and the next turn's reset takes it.
    local mon = activeMon(fighter)
    local kept = nil
    if fighter.badgeRules and mon and mon.mustRecharge then kept = mon end
    for i = 1, #fighter.mons do
      if fighter.mons[i] ~= kept then fighter.mons[i].flinch = false end
      -- BattleTurn's top clears wPlayerJustGotFrozen / wEnemyJustGotFrozen.
      fighter.mons[i].justFrozen = nil
    end
    -- ...and wPlayerIsSwitching / wEnemyIsSwitching (PURSUIT's doubling).
    fighter.switching = nil
  end
  -- ...and wCurDamage (COUNTER / MIRROR COAT's register), and this referee's
  -- record of who went first.
  self.curDamage = 0
  self.actionOrder = {}
  -- HandleBerserkGene, at the head of BattleTurn's loop -- before the menu,
  -- so its lines come before the `turn` that opens it.
  self:_berserkGene()
  -- ...then AIChooseMove, the turn's next draws (`_aiChooseMoves`).
  self:_aiChooseMoves()
  self.deadline = (self.choiceTimeout > 0) and (self.now + self.choiceTimeout) or nil
  -- Before the window opens: a player deciding this turn is looking at the
  -- rosters, and anything a status or a bench potion moved last turn has to be
  -- on them by the time the menu is up.
  self:_syncTeams()
  self:_emit("turn", { amount = self.turn })
  self:_fillForcedChoices()
  -- When every living seat is forced, do not resolve in this same call: the
  -- turn event has to reach clients before the next resolve dumps more events
  -- (wait lines and anim pacing). tick() advances the chain one step.
  if not self:_anyoneOwes() then
    self.forcedPending = true
    self.deadline = nil
  end
end

-- ------------------------------------------------------------------
-- the replace phase
-- ------------------------------------------------------------------
--
-- A faint with a living bench used to be folded into the *next* choice window:
-- the referee incremented the turn, opened it, and the seat's replacement rode
-- in alongside everybody else's fight.  That is one window with an empty box in
-- it -- the player picked a move at a foe that was not on the field yet, and
-- the successor only walked out when the turn after that resolved.  Vanilla
-- never does this, and neither does the host sim beside it: `CoopSim`'s
-- `announceFaint` sends an NPC's next monster out inside the faint batch and
-- asks a player's seat before the fight goes on.
--
-- So the referee holds a phase of its own between the two turns.  Nothing else
-- is asked for, nothing resolves, and the turn number does not move: the fight
-- is still on the turn whose faint opened this.  When the last owed replacement
-- is in, `_resolveSwitches` fields them all (`switch` + `send`) and only then
-- does the next turn open.  For a seat with no connection behind it that whole
-- phase closes inside one `Hub:flushBattle` -- `fillNpcChoices` runs before the
-- drain -- so the client reads one batch: faint ... switch ... send ... turn.
--
-- Ported from the Gen 1 twin unchanged: the pacing complaint it answers is
-- about the *referee's* turn structure, which both generations share.

function Battle:_anyMustReplace()
  for _, fighter in ipairs(self.fighters) do
    if fighter.mustReplace and firstLiving(fighter.mons) ~= nil then return true end
  end
  return false
end

-- Solicitation: one `turn` per owing seat, carrying the seat's **field slot**.
--
-- That slot is the whole of the wire change, and it is the client contract:
--   * `turn` WITH `slot` -- this seat is being asked for a replacement.  Its
--     own client opens the switch picker; everyone else holds on "X is
--     choosing who to send out...".
--   * `turn` WITHOUT `slot` -- the ordinary choice window is open (`_openTurn`).
-- No new kind, no new field: `slot` is already in `events.FIELDS` and already
-- rides `Wire.battleEvent` kind-agnostically, so a client built before this
-- ignores it and degrades to the old behaviour rather than breaking.
--
-- Seat order is `self.fighters`, which is side a then side b in seating order
-- -- ascending field slot, and the same order in both runtimes.
function Battle:_openReplace()
  self.phase = "replace"
  self.resolveDeadline = nil
  self.forcedPending = false
  for _, fighter in ipairs(self.fighters) do
    fighter.choice = nil
    fighter.forced = nil
  end
  self.deadline = (self.choiceTimeout > 0) and (self.now + self.choiceTimeout) or nil
  -- The other window a player answers from, and the same reason.
  self:_syncTeams()
  for _, fighter in ipairs(self.fighters) do
    if self:_owes(fighter) then
      self:_emit("turn", { amount = self.turn, slot = fighter.slot })
    end
  end
end

-- Every replacement is in: field them, give them this turn's between-turn
-- held items, then open the turn they were owed for.
--
-- On the cart a monster that faints mid-turn is replaced at once (HandleEnemy
-- MonFaint / HandlePlayerMonFaint, from the faint checks after each move and
-- in HandleBetweenTurnEffects' first block), so its successor is on the field
-- for `.NoMoreFaintingConditions`: Leftovers, Mysteryberry, Defrost, the
-- stat-boosting and the healing items (engine/battle/core.asm:276-286).  This
-- referee asks for the successor after the turn instead (the replace phase),
-- so those routines run here for the seats that were just filled -- and only
-- them, the rest of the field already had theirs.  Safeguard and the screens
-- are a side's and ticked already.
function Battle:_closeReplace()
  local filled = {}
  for _, fighter in ipairs(self.fighters) do
    local choice = fighter.choice
    if fighter.mustReplace and choice and choice.action == "switch" then
      filled[fighter] = true
    end
  end
  self:_resolveSwitches()
  -- A successor SPIKES left standing at 0 HP (wave 5): on the cart it came in
  -- at the faint check that felled the one before it, and the next check
  -- finds it -- before the held items -- unless that was the last check of
  -- the turn (after HandlePerishSong): then it stands into the next turn,
  -- through the held items (LEFTOVERS lifts it off 0) and, if it moves first,
  -- its own move -- docs/bugs_and_glitches.md, "Perish Song and Spikes can
  -- leave a Pokémon with 0 HP and not faint".
  for _, fighter in ipairs(self.fighters) do
    local mon = filled[fighter] and fieldMon(fighter)
    if mon and mon.hp <= 0 then
      local at = int(fighter.faintCheck, 0) + 1
      if at <= M.LAST_FAINT_CHECK then
        self:_faint(fighter, mon)
        fighter.faintCheck = at
      end
    end
  end
  if self.result then return end
  self:_heldLeftovers(filled)
  self:_heldMysteryberry(filled)
  self:_heldDefrost(filled)
  self:_heldStatBoosts(filled)
  self:_heldHealing(filled)
  -- A successor SPIKES knocked out (wave 4) owes a successor of its own
  -- before the turn opens; a fight that ended there has nothing to open.
  if self.result then return end
  if self:_anyMustReplace() then
    self:_openReplace()
    return
  end
  self.turn = self.turn + 1
  self:_openTurn()
end

-- The battle stat a hit or the turn order reads: wBattleMonStats as the cart
-- last left it (Effects.storedStat -- CalcPlayerStats's stage, badge, status
-- unless a switch-in, Transform or a level-up left another order standing),
-- with the seat's own badges -- nil wherever the cart would not have boosted
-- (BADGE_MODES).
function Battle:_battleStat(fighter, mon, key)
  return Effects.storedStat(mon, key, fighter.badges)
end

-- The battle stats a monster comes onto the field with, from its unmodified
-- stats and the levels it brings (none, at a send-out): InitBattleMon, the
-- player's -- the status penalty and THEN the badge boost (engine/battle/
-- core.asm:3904-3906), a link fight's foe the same with no badge
-- (InitEnemyMon) -- or, for the computer's seat outside a link fight,
-- LoadEnemyMon's: the party stats with no status penalty at all, until its
-- next rebuild (docs/bugs_and_glitches.md, "PRZ and BRN stat reductions don't
-- apply to switched Pokemon").
function Battle:_switchInStats(fighter, mon)
  local order = isComputerSeat(self.mode, fighter) and "load" or "init"
  Effects.snapStats(mon, fighter.badges, Effects.calcStats(mon, fighter.badges, order))
end

function Battle:_speedOf(fighter, mon)
  return self:_battleStat(fighter, mon, "spe")
end

-- The bracket an action moves in: the selected move's (Effects.movePriority),
-- the move `_useMove` will resolve to -- a lock-in's (`_lockedMove`, a called
-- charge's release included, as GetMovePriority reads wCurPlayerMove), then
-- Struggle's for a Struggle choice -- and the slot's own otherwise, so a
-- Metronome moves at Metronome's priority whatever it calls.  A recharging
-- seat's is the move that left it recharging (`rechargeMove`, its
-- wCurPlayerMove), and a Bide's BIDE's (`_lockedMove`).
function Battle:_priorityOf(fighter, mon)
  local choice = fighter.choice
  if choice and choice.recharge then
    return Effects.movePriority(mon.rechargeMove)
  end
  local locked = self:_lockedMove(fighter, mon)
  if locked then return Effects.movePriority(locked) end
  if choice and choice.struggle then return Effects.movePriority(STRUGGLE) end
  return Effects.movePriority(mon.moves[choice and choice.move or 0])
end

-- Whether the screen that guards against this kind of hit is up on `side`.
function Battle:_screenUp(side, isSpecial)
  local screens = self.screens[side]
  if not screens then return false end
  if isSpecial then return screens.lightScreen > 0 end
  return screens.reflect > 0
end

-- chart[atkType + 1][defType + 1], one percent per defender type, because
-- Damage.compute applies them as separate truncating steps the way the
-- original does.  A missing row, a missing cell or no chart at all reads as
-- neutral: a party naming a type this match's chart has no row for is a
-- well-formed party, and refusing it over a lookup would be worse than
-- fighting it straight.
function Battle:_typePercents(moveType, defender)
  local out = {}
  for i = 1, #defender.types do
    out[#out + 1] = self:_matchupCell(moveType, defender.types[i], defender)
  end
  if #out == 0 then out[1] = 100 end
  return out
end

-- One chart cell: the percent a `moveType` move deals a `defType` type, 100
-- with no chart, row or cell -- and (wave 4) CheckTypeMatchup's Foresight
-- rows skipped for an identified defender: data/types/type_matchups.asm puts
-- NORMAL and FIGHTING against GHOST after its `db -2`, where the loop stops
-- reading while the defender's SUBSTATUS_IDENTIFIED (FORESIGHT) is up, so
-- those two read neutral.
function Battle:_matchupCell(moveType, defType, defender)
  local row = self.chart and self.chart[moveType + 1] or nil
  local pct = 100
  if type(row) == "table" then
    local cell = tonumber(row[defType + 1])
    if cell then pct = floor(cell) end
  end
  if defender and defender.identified and self:_typeIdOf(defType) == "GHOST" then
    local attack = self:_typeIdOf(moveType)
    if attack == "NORMAL" or attack == "FIGHTING" then pct = 100 end
  end
  return pct
end

-- The registry id of chart index `typeIndex` (`typeIds`), or nil when the
-- ruleset named none or this index is past its end.
function Battle:_typeIdOf(typeIndex)
  local ids = self.typeIds
  if not ids then return nil end
  return ids[int(typeIndex, -1) + 1] or nil
end

local function hasType(mon, typeId)
  for i = 1, #mon.types do
    if mon.types[i] == typeId then return true end
  end
  return false
end

-- ------------------------------------------------------------------
-- held items (Items.lua holds the rules; these are the cart's call sites)
-- ------------------------------------------------------------------

-- K6: TruncateHL_BC folds once in a link battle on either cart, and once in
-- every battle on Gold / Silver, whose routine has no loop (pokegold
-- engine/battle/effect_commands.asm:2625); only Crystal outside a link battle
-- loops until both values fit.
function Battle:_onePassTruncate()
  return M.LINK_MODES[self.mode] == true or self.family ~= "crystal"
end

-- Which of this seat's party a monster is, 1-based -- by identity, because a
-- monster an action just felled has already left `fighter.active`.
function Battle:_partyIndex(fighter, mon)
  for i = 1, #fighter.mons do
    if fighter.mons[i] == mon then return i end
  end
  return nil
end

-- The `held` event (contract K3): whose item acted, which item, and whether
-- the monster still holds it (1) or holds nothing now (0).  The caller says
-- the cart's sentence right after it.
function Battle:_emitHeld(fighter, mon, itemId, amount)
  local index = self:_partyIndex(fighter, mon)
  self:_emit("held", {
    slot = fighter.slot, side = fighter.side,
    mon = index and (index - 1) or nil,
    text = itemId, amount = amount,
  })
end

-- The registry id of a move's type, as DamageCalc's type-boost scan reads
-- BATTLE_VARS_MOVE_TYPE: Struggle's row says NORMAL (`STRUGGLE.typeId`).
function Battle:_moveTypeId(move)
  if type(move) ~= "table" then return nil end
  return move.typeId or self:_typeIdOf(move.type)
end

-- The attacker's type-boost item for this move, as Damage.compute's
-- `itemBoostPercent` (nil when it holds none, or one for another type).
function Battle:_typeBoostOf(mon, move)
  return Items.typeBoostPercent(mon, self:_moveTypeId(move))
end

-- wBattleMonSpecies: what BattleCommand_Critical's Lucky Punch / Stick check
-- reads, which Transform rewrites (Effects' TRANSFORM_EFFECT records it).
function Battle:_battleSpecies(mon)
  if mon.transformed then return mon.transformSpecies end
  return mon.speciesId
end

-- HandleBerserkGene (pokecrystal engine/battle/core.asm:348-423, pokegold the
-- same), player then enemy -- every seat in field order.  Keyed on the item ID
-- (`sub BERSERK_GENE`).  The item is gone first, then the monster is confused
-- WITHOUT a count being written (the documented bug: it inherits whatever this
-- field position's last confusion left -- `fighter.confuseCount` -- or, from 0,
-- wraps to 256 checks), its Attack goes up two stages (AttackUp2, which says
-- nothing when Attack is already at +6), and only a monster that was not
-- confused already is told it became confused.
function Battle:_berserkGene()
  for _, fighter in ipairs(self.fighters) do
    local mon = activeMon(fighter)
    if mon and mon.heldItem == Items.BERSERK_GENE then
      local name = Items.label(mon)
      local item = Items.take(mon)
      local wasConfused = mon.confusion > 0
      if not wasConfused then
        local count = int(fighter.confuseCount, 0)
        mon.confusion = (count > 0) and count or M.BERSERK_CONFUSION
      end
      self:_emitHeld(fighter, mon, item.heldItem, 0)
      -- BattleText_UsersStringBuffer1Activated.
      self:_say(nameOf(mon) .. "'s\n" .. name .. "\nactivated!")
      local before = Effects.clampStage(mon.stages.atk)
      local after = Effects.clampStage(before + 2)
      if after ~= before then
        mon.stages.atk = after
        Effects.dropSnap(mon)
        local text = Effects.statUpLine(mon, "atk", 2)
        self:_say(text)
        self:_emit("stat", { slot = fighter.slot, side = fighter.side,
                             amount = after, stage = after, text = text })
      end
      if not wasConfused then
        -- ANIM_CONFUSED on the holder (Call_PlayBattleAnim_OnlyIfVisible,
        -- pokegold engine/battle/core.asm:371: not in the sky or underground;
        -- K20), then BecameConfusedText.
        if not mon.invulnerable then self:_statusAnim(fighter, "CONF_ANIM") end
        local text = nameOf(mon) .. "\nbecame confused!"
        self:_say(text)
        self:_emit("status", { slot = fighter.slot, side = fighter.side,
                               confused = 1, text = text })
      end
    end
  end
end

-- DetermineMoveOrder's `.equal_priority`, widened to a field.  The cart asks
-- only when two battlers share a bracket, and draws for a Quick Claw holder
-- whatever the Speeds say: one holder, one BattleRandom against its parameter;
-- both, the enemy's first (`.both_have_quick_claw`, non-link) and the player's
-- only if that one missed.  So here: in every bracket two or more actors share
-- -- brackets highest first -- the holders draw in that order, side b's seats
-- then side a's, each in field order, until one fires; the one that fired
-- moves first in its bracket and the rest keep their Speed order.  A bracket
-- with one actor, and an actor holding no claw, draws nothing.  `clawParam` is
-- set only by `_resolveFights`, so a ball throw never rolls.
function Battle:_quickClaws(actors)
  local counts, brackets = {}, {}
  for _, actor in ipairs(actors) do
    local p = actor.priority or 0
    if not counts[p] then counts[p] = 0; brackets[#brackets + 1] = p end
    counts[p] = counts[p] + 1
  end
  table.sort(brackets, function(x, y) return x > y end)
  for _, p in ipairs(brackets) do
    if counts[p] >= 2 then
      local holders = {}
      for _, actor in ipairs(actors) do
        if (actor.priority or 0) == p and actor.clawParam ~= nil then
          holders[#holders + 1] = actor
        end
      end
      table.sort(holders, function(x, y)
        local xs, ys = x.fighter.side == "b" and 0 or 1, y.fighter.side == "b" and 0 or 1
        if xs ~= ys then return xs < ys end
        return x.order < y.order
      end)
      for _, holder in ipairs(holders) do
        if Items.quickClawFires(holder.clawParam, self.rng:byte()) then
          holder.claw = true
          break
        end
      end
    end
  end
end

-- One hit's HP off the defender, through BattleCommand_ApplyDamage's Focus
-- Band arm (effect_commands.asm:2107-2195): a holder rolls BattleRandom
-- against the parameter on EVERY hit that reaches it -- lethal or not, through
-- a substitute or not -- and when the roll lands and the hit would take the
-- last of its HP, FalseSwipe leaves it one (the substitute quirk included: the
-- clamp reads the monster's HP, and the line is said either way).  Only a
-- clamp says anything; the band is never used up.
--
-- ApplyDamage's `.update_damage_taken` sits between the band and the HP: a
-- biding monster with no substitute of its own adds the hit's whole wCurDamage
-- -- the band's clamp applied, its HP not yet -- to the damage BIDE releases,
-- a 16-bit sum whose carry pins $ffff.  Only a move's hit gets here: a
-- residual, a recoil or a confusion self-hit is no ApplyDamage.
--
-- ApplyDamage asks ENDURE first (wave 3): a target that braced itself gets
-- BattleCommand_FalseSwipe's clamp -- the hit cut to its HP less one when it
-- would take the last of it, a substitute standing or not (the clamp reads the
-- monster's HP) -- "<TARGET> ENDURED the hit!" when it cut, and no Focus Band
-- byte at all.  A hit of 0 (RETURN at the bottom of its range) takes nothing
-- and shows nothing (DoEnemyDamage's `.did_no_damage`), its band byte still
-- drawn.  What is left in wCurDamage (`curDamage`, COUNTER's register) is the
-- HP the hit took: 0 when a substitute took it (DoSubstituteDamage ends in
-- ResetDamage), the HP left when it was lethal.
--
-- `by` is the seat whose move struck (wave 4): a hit that knocks out a
-- target with SUBSTATUS_DESTINY_BOND up -- read before the faint clears it --
-- leaves the bond for the script's `checkfaint` (`_settleBond`), which every
-- damaging script runs after its drain / recoil / PAY DAY / THIEF commands.
function Battle:_strike(fighter, mon, amount, by)
  local bonded = mon.destinyBond == true
  local banded, endured = false, false
  if mon.endure then
    amount, endured = Items.focusBand(amount, mon.hp)
  else
    local effect, param = Items.effect(mon)
    if effect == Items.FOCUS_BAND and mon.hp > 0 then
      if self.rng:byte() < param then
        amount, banded = Items.focusBand(amount, mon.hp)
      end
    end
  end
  if mon.bide and int(mon.substitute, 0) <= 0 then
    mon.bide.stored = min(Damage.WORD_MAX, mon.bide.stored + max(0, int(amount, 0)))
  end
  amount = max(0, int(amount, 0))
  local behindSub = int(mon.substitute, 0) > 0
  local before = mon.hp
  -- A bonded target's knockout waits for `checkfaint` (wave 5): its faint
  -- comes after "took down with it" (`_settleBond`).
  local holdFaint = bonded and by ~= nil
  if amount > 0 then self:_damage(fighter, mon, amount, nil, false, holdFaint) end
  self.curDamage = (behindSub or amount <= 0) and 0 or (before - mon.hp)
  if endured then
    self:_say(nameOf(mon) .. "\nENDURED the hit!")
  elseif banded then
    self:_emitHeld(fighter, mon, mon.heldItem, 1)
    self:_say(nameOf(mon) .. "\nhung on with\n" .. Items.label(mon) .. "!")
  end
  if holdFaint and mon.hp <= 0 then
    self.bondPending = { by = by, fallen = mon, fallenSeat = fighter }
  end
end

-- BattleCommand_CheckFaint's DESTINY BOND arm (effect_commands.asm:2335-
-- 2400): the target the move's hit knocked out had SUBSTATUS_DESTINY_BOND up
-- (`_strike` left it pending) -- "<TARGET> took down with it, <USER>!" and
-- the user's HP to 0 (its bar emptied straight, no substitute asked).  Only a
-- move's `checkfaint` reads it: no residual, recoil or confusion self-hit
-- does.  Called where each script has its `checkfaint`.
--
-- Nothing has fainted yet on the cart: the move ends there, and
-- Battle_PlayerFirst / _EnemyFirst's check finds the target -- HandleEnemyMonFaint
-- / HandlePlayerMonFaint faint the side that was hit, then the other
-- (`call z, FaintYourPokemon` / `FaintEnemyPokemon`) -- so the line comes
-- before both `faint` events, the target's first.  Since K19 every knockout
-- a move lands waits for that check (`_damage`'s hold, `_checkFaints`), so
-- this says the line, empties the user's bar (TookDownWithItText names the
-- fallen monster as <TARGET> and the user as <USER>: both marked) and plays
-- DESTINY_BOND's clip with the turn switched -- the bonded monster's
-- (`BattleCommand_SwitchTurn / LoadAnim`, K20) -- and leaves both standing at
-- 0 HP; a recoil that took the user down meanwhile was held the same way.
-- The line prints whatever HP the user had left.
function Battle:_settleBond()
  local pending = self.bondPending
  self.bondPending = nil
  if not pending then return end
  local user = fieldMon(pending.by)
  if user then
    self:_say(nameOf(pending.fallen) .. "\ntook down with it,\n" .. nameOf(user) .. "!")
    if user.hp > 0 then self:_damage(pending.by, user, user.hp, nil, true, true) end
    self:_moveAnim(pending.fallenSeat, "DESTINY_BOND")
  end
end

-- BattleCommand_Thief (engine/battle/move_effects/thief.asm, identical in
-- pokegold), both ways and in every mode: the cart's player branch steals from
-- a wild monster too (its link check only bars a wild fight over a cable), and
-- the enemy branch has no gate at all -- an item the computer takes is gone.
-- The user must hold nothing, the target must hold something, and Mail is
-- never taken (ItemIsMail).  Both branches then return on wEffectFailed, which
-- the script's `effectchance` (ahead of applydamage) sets when the target has
-- a substitute up (CheckSubstituteOpp, before any byte is drawn) or when
-- BattleRandom is not under the chance byte -- the 1/256 miss of a 100% move,
-- docs/bugs_and_glitches.md.  That byte is the side-chance byte `_useMove`
-- already draws for the hit, so the caller asks this only when it landed with
-- no substitute standing; nothing is drawn here.  The command sits after
-- applydamage and before checkfaint, so a foe the hit knocked out is still
-- robbed.
function Battle:_thief(fighter, mon, target, defender)
  if mon.heldItem or not defender.heldItem then return end
  if Items.isMail(defender) then return end
  local item = Items.take(defender)
  Items.give(mon, item)
  self:_emitHeld(target, defender, item.heldItem, 0)
  self:_emitHeld(fighter, mon, item.heldItem, 1)
  self:_say(nameOf(mon) .. "\nstole " .. Items.label(mon) .. "\nfrom its foe!")
end

-- BattleCommand_BuildOpponentRage (effect_commands.asm:2422-2449, pokegold
-- the same), in every damaging move script right after `checkfaint`: a target
-- still standing that is raging gains a step of rage -- the counter
-- BattleCommand_RageDamage multiplies its own Rage by -- and the cart says so.
-- A hit into its substitute counts (it did not miss); a missed or immune move
-- never gets here, and nothing else builds rage: no residual, no confusion
-- self-hit, no recoil.  At 255 the `inc a / ret z` leaves the counter where it
-- is and says nothing.
function Battle:_buildRage(defender)
  if defender.hp <= 0 or not defender.raging then return end
  if defender.rageCounter >= 255 then return end
  defender.rageCounter = defender.rageCounter + 1
  self:_say(nameOf(defender) .. "'s\nRAGE is building!")
end

-- BattleCommand_HeldFlinch, the `kingsrock` command at the end of the move
-- scripts Items.kingsRockMove lists: the attacker's HELD_FLINCH, a hit that
-- did not miss (every early return above is one), a target with no substitute
-- standing, and BattleRandom under the parameter -- then the target's
-- recharge is cancelled (EndRechargeOpp) and it flinches.  Nobody asks whether
-- the target already moved; the flag that lands on one that did is what the
-- next turn's reset clears (`_openTurn`).  A target the hit knocked out is out
-- of reach: checkfaint ends the script before `kingsrock` runs.  The cart
-- prints nothing.
function Battle:_kingsRock(mon, move, effectId, defender)
  local effect, param = Items.effect(mon)
  if effect ~= Items.FLINCH then return end
  if not Items.kingsRockMove(effectId, Effects.moveKey(move)) then return end
  if defender.hp <= 0 or (defender.substitute or 0) > 0 then return end
  if self.rng:byte() < param then
    defender.flinch = true
    defender.mustRecharge = false
  end
end

-- UseHeldStatusHealingItem (core.asm:4383-4437): a status berry whose cure
-- covers the status the monster has takes it off -- MiracleBerry (ALL_STATUS)
-- confusion too -- and is eaten.  Asked right after a status lands (the
-- `farcall` at the end of every status-inflicting command) and again between
-- turns (HandleHealingItems).  Returns true when it acted.
function Battle:_statusBerry(fighter, mon)
  local effect = Items.effect(mon)
  local cures = effect and Items.STATUS_CURE[effect]
  if not cures or not mon.status or not cures[mon.status] then return false end
  local name = Items.label(mon)
  -- RecoveredUsingText (UseOpponentItem): "<TARGET>\nrecovered using a\n
  -- <ITEM>!", the holder.
  local text = nameOf(mon) .. "\nrecovered using a\n" .. name .. "!"
  mon.status, mon.statusTurns = nil, 0
  -- `res SUBSTATUS_NIGHTMARE` with the cure (wave 4), and `res
  -- SUBSTATUS_TOXIC` (core.asm:4407; wave 5: the bit HEAL BELL left too).
  mon.nightmare = nil
  mon.toxicLatent = nil
  -- ItemRecoveryAnim: RECOVER's clip with the holder as its user, before the
  -- HUD shows the cure (K20).
  self:_moveAnim(fighter, "RECOVER")
  self:_emit("status", { slot = fighter.slot, side = fighter.side, text = text })
  if effect == Items.HEAL_STATUS and mon.confusion > 0 then
    mon.confusion = 0
    self:_emit("status", { slot = fighter.slot, side = fighter.side,
                           confused = 0, text = text })
  end
  local item = Items.take(mon)
  self:_emitHeld(fighter, mon, item.heldItem, 0)
  self:_say(text)
  return true
end

-- UseConfusionHealingItem (core.asm:4439-4478): Bitter Berry, or MiracleBerry,
-- on a confused monster.  Asked right after confusion lands (BattleCommand_
-- FinishConfusingTarget) and between turns.
function Battle:_confusionBerry(fighter, mon)
  if not (mon.confusion > 0) then return false end
  local effect = Items.effect(mon)
  if effect ~= Items.HEAL_CONFUSION and effect ~= Items.HEAL_STATUS then return false end
  -- BattleText_ItemHealedConfusion, after ItemRecoveryAnim (K20).
  local text = "A " .. Items.label(mon) .. " rid\n" .. nameOf(mon) .. "\nof its confusion."
  mon.confusion = 0
  self:_moveAnim(fighter, "RECOVER")
  self:_emit("status", { slot = fighter.slot, side = fighter.side,
                         confused = 0, text = text })
  local item = Items.take(mon)
  self:_emitHeld(fighter, mon, item.heldItem, 0)
  self:_say(text)
  return true
end

-- HandleHPHealingItem (core.asm:4272-4353): Berry, Gold Berry, Berry Juice
-- (HELD_BERRY) restore their parameter once the holder is under half its
-- maximum -- strictly: at exactly half the cart keeps the berry -- and are
-- eaten (ConsumeHeldItem).
function Battle:_hpBerry(fighter, mon)
  local effect, param = Items.effect(mon)
  if effect ~= Items.BERRY or not Items.berryWants(mon.hp, mon.maxHp) then return false end
  local name = Items.label(mon)
  -- `.less`: ItemRecoveryAnim before the HP bar moves (K20).
  self:_moveAnim(fighter, "RECOVER")
  self:_heal(fighter, mon, param)
  local item = Items.take(mon)
  self:_emitHeld(fighter, mon, item.heldItem, 0)
  self:_say(nameOf(mon) .. "\nrecovered using a\n" .. name .. "!")
  return true
end

-- The between-turn held-item routines below take `only`, a set of seats:
-- nil is the whole field, a set is the successors `_closeReplace` fielded.
local function inSet(only, fighter)
  return only == nil or only[fighter] == true
end

-- HandleLeftovers (core.asm:1279-1326): player then enemy, a sixteenth of the
-- maximum to a holder that is not already full.  Kept.
function Battle:_heldLeftovers(only)
  for _, fighter in ipairs(self.fighters) do
    local mon = inSet(only, fighter) and activeMon(fighter)
    if mon and Items.holds(mon, Items.LEFTOVERS) and mon.hp < mon.maxHp then
      self:_heal(fighter, mon, Items.sixteenth(mon.maxHp))
      self:_emitHeld(fighter, mon, mon.heldItem, 1)
      -- BattleText_TargetRecoveredWithItem; HandleLeftovers plays no clip.
      self:_say(nameOf(mon) .. "\nrecovered with\n" .. Items.label(mon) .. ".")
    end
  end
end

-- HandleMysteryberry (core.asm:1328-1464): player then enemy.  The first move
-- slot with no PP gets 5 back (1 for Sketch, the cart's "lousy hack") and the
-- berry is eaten; a holder with PP in every slot keeps it.  The cart scans the
-- PARTY moves and PP (wPartyMon1PP / wOTPartyMon1PP / wWildMonPP), and only
-- tops up the battle copy when the monster is not transformed.  A transformed
-- monster's moves are the battle struct's copies -- the PP it spends comes off
-- them, never off the party (BattleCommand_DoTurn's SUBSTATUS_TRANSFORMED
-- check) -- so for one the scan is of the party list Transform put aside
-- (`preTransform.moves`), the restore lands there, and the copies are not
-- touched; its owner is told once Transform is undone (`_resolveSwitches`).
-- A sheet that arrived transformed carries no party list: there the routine
-- is skipped and the berry kept.
function Battle:_heldMysteryberry(only)
  for _, fighter in ipairs(self.fighters) do
    local mon = inSet(only, fighter) and activeMon(fighter)
    local saved = mon and mon.transformed and mon.preTransform or nil
    if mon and (saved or not mon.transformed) and Items.holds(mon, Items.RESTORE_PP) then
      -- The party's list: Transform's put-aside one, and MIMIC's slot as the
      -- party keeps it (`preMimic`, wave 4) -- `.restore` compares the party's
      -- move id with the battle copy's (`cp [hl]`), so a MIMIC'd slot's PP
      -- lands on the party row alone, told when the copy is undone.
      local base = saved and saved.moves or mon.moves
      local mimic = type(mon.preMimic) == "table" and mon.preMimic or {}
      local slot, move = nil, nil
      for i = 1, #base do
        local row = mimic[i] or base[i]
        if row.pp <= 0 then slot, move = i, row; break end
      end
      if slot then
        move.pp = move.pp + ((Effects.moveKey(move) == "SKETCH") and 1 or 5)
        if int(move.maxPp, 0) < move.pp then move.maxPp = move.pp end
        if saved then
          saved.ppTouched = true
        elseif mimic[slot] then
          move.ppTouched = true
        else
          self:_emitMoves(fighter, mon, fighter.active)
        end
        local name = Items.label(mon)
        local item = Items.take(mon)
        self:_emitHeld(fighter, mon, item.heldItem, 0)
        -- ItemRecoveryAnim, then BattleText_UserRecoveredPPUsing (K20).
        self:_moveAnim(fighter, "RECOVER")
        self:_say(nameOf(mon) .. "\nrecovered PP using\n" .. name .. ".")
      end
    end
  end
end

-- HandleStatBoostingHeldItems (core.asm:4480-4548): player then enemy, a
-- HELD_<STAT>_UP item raises its stat one stage and is used up -- unless the
-- stat is already as high as it goes, when nothing happens and the item stays.
function Battle:_heldStatBoosts(only)
  for _, fighter in ipairs(self.fighters) do
    local mon = inSet(only, fighter) and activeMon(fighter)
    local effect = mon and Items.effect(mon)
    local stat = effect and Items.STAT_UP[effect]
    if stat then
      local before = Effects.clampStage(mon.stages[stat])
      local after = Effects.clampStage(before + 1)
      if after ~= before then
        local name = Items.label(mon)
        local item = Items.take(mon)
        mon.stages[stat] = after
        Effects.dropSnap(mon)
        self:_emitHeld(fighter, mon, item.heldItem, 0)
        self:_say(nameOf(mon) .. "'s\n" .. name .. "\nactivated!")
        local text = Effects.statUpLine(mon, stat, 1)
        self:_say(text)
        self:_emit("stat", { slot = fighter.slot, side = fighter.side,
                             amount = after, stage = after, text = text })
      end
    end
  end
end

-- HandleHealingItems (core.asm:4249-4270).  Each of its three routines works on
-- the battler OPPOSITE hBattleTurn, and the non-link order sets the player's
-- turn first -- so the enemy's items go first here: side b's seats, then side
-- a's, each asked HP berry, then status berry, then confusion berry.
function Battle:_heldHealing(only)
  for _, side in ipairs({ "b", "a" }) do
    for _, fighter in ipairs(self.bySide[side]) do
      local mon = inSet(only, fighter) and activeMon(fighter)
      if mon then
        self:_hpBerry(fighter, mon)
        self:_statusBerry(fighter, mon)
        self:_confusionBerry(fighter, mon)
      end
    end
  end
end

-- ------------------------------------------------------------------
-- obedience (pokecrystal BattleCommand_CheckObedience, effect_commands.asm:
-- 631-938; pokegold's is the same routine without the Battle Tower exit)
-- ------------------------------------------------------------------
--
-- Asked by `_useMove` after the gates, for the move the monster chose.  Only
-- on a `badgeRules` seat (the cart returns for the enemy's turn and in a link
-- battle), only for a `traded` monster (its OT id is not the player's), and
-- never for a charged move's release (CheckUserIsCharging), a rampage's
-- continuation (CheckRampage skips past the command) or a Bide's release
-- (BattleCommand_StoreEnergy, the command ahead of it in Bide's script, ends
-- with `ld b, unleashenergy_command / jp SkipToBattleCommand`; a storing turn
-- ends in EndMoveEffect before it -- the referee's forced skip -- so only
-- Bide's first use is ever checked).  Returns nil when the
-- monster obeys, "stop" when the action is spent, or the 1-based slot of the
-- move it uses instead.  Every draw is the cart's, in its order, and each is
-- drawn only when reached: a monster at or under its cap draws nothing.

-- `.rand1` / `.rand2`: BattleRandom (nibble-swapped for `.rand1`) until it is
-- under the cap plus the level.
function Battle:_obeyDraw(span, swapped)
  local r = 0
  for _ = 1, M.REDRAW_LIMIT do
    r = self.rng:byte()
    if swapped then r = Items.swap(r) end
    if r < span then return r end
  end
  return r % span
end

-- `.UseInstead`: no other move when the monster knows one, when any move is
-- disabled, or when the chosen move holds every PP the monster has left;
-- otherwise BattleRandom & 3 until it names another known move with PP.
function Battle:_obeyInstead(mon, selected)
  if #mon.moves <= 1 then return nil end
  if mon.disable and mon.disable.turns > 0 then return nil end
  local total = 0
  for i = 1, #mon.moves do total = total + max(0, int(mon.moves[i].pp, 0)) end
  local chosen = mon.moves[selected or 0]
  if (chosen and chosen.pp or 0) == total then return nil end
  local rows = min(4, #mon.moves)
  for _ = 1, M.REDRAW_LIMIT do
    local r = self.rng:byte() % 4
    if r < rows and (r + 1) ~= selected and mon.moves[r + 1].pp > 0 then return r + 1 end
  end
  return nil
end

-- `.EndDisobedience`: wLastPlayerMove and wLastPlayerCounterMove -- the move
-- a foe's Mirror Move would copy -- are forgotten.
function Battle:_disobeyed(fighter, mon)
  mon.lastMoveIndex = 0
  mon.lastCounterMove = nil
  return "stop"
end

-- `.DoNothing`: BattleRandom & 3 picks the line.  Every obedience line
-- prints wBattleMonNickname through `text_ram` -- the player's own monster,
-- bare: no prefixing macro, so no mark (K17) -- with its `line` break (K18):
-- LoafingAroundText, WontObeyText, TurnedAwayText, IgnoredOrdersText.
local LOAF_LINES = { " is\nloafing around.", " won't\nobey!", " turned\naway!", " ignored\norders!" }
M.LOAF_LINES = LOAF_LINES

-- BATTLE_VARS_SUBSTATUS3_OPP's FLY / DIG bits as HitConfusion reads them:
-- the seat's foe -- its aim (`_retarget`, no draw), or the first living one
-- -- out of sight in the sky or underground.
function Battle:_foeVanished(fighter)
  local choice = fighter.choice
  local foe = (choice and choice.target ~= nil) and self:_retarget(fighter, choice.target)
    or self:_firstLivingFoe(fighter)
  local mon = foe and activeMon(foe)
  return mon ~= nil and mon.invulnerable == true
end

-- HitConfusion (effect_commands.asm, pokegold :613-640): HurtItselfText, then
-- ANIM_HIT_CONFUSION on the monster's own seat -- skipped when the OPPONENT
-- is in the sky or underground (`BATTLE_VARS_SUBSTATUS3_OPP`, the cart's
-- quirk; "flicker the monster pic unless flying or underground" reads the
-- wrong side) -- then the damage, `ld c, TRUE / DoPlayerDamage`: past the
-- monster's own substitute, off its HP.  CheckTurn's confusion and
-- CheckObedience's "won't obey!" both call it (K20).
function Battle:_hitConfusion(fighter, mon, damage)
  self:_say("It hurt itself in\nits confusion!")
  if not self:_foeVanished(fighter) then self:_statusAnim(fighter, "HIT_CONFUSION_ANIM") end
  self:_damage(fighter, mon, damage or 0, nil, true)
end

function Battle:_loaf(fighter, mon)
  self:_say(mon.species .. LOAF_LINES[(self.rng:byte() % 4) + 1])
  return self:_disobeyed(fighter, mon)
end

function Battle:_obey(fighter, mon, move)
  if not fighter.badgeRules or mon.traded ~= true then return nil end
  if fighter.choice and fighter.choice.bideRelease then return nil end
  if mon.charging and Effects.isCharge(mon.charging.effect) then return nil end
  if mon.thrashing then return nil end
  -- BattleCommand_CheckRollout, ahead of `checkobedience` in ROLLOUT's script,
  -- skips to `doturn`'s successor on a roll in progress.
  if mon.rollout and mon.rollout.active then return nil end
  local cap = Items.obedienceCap(fighter.badges)
  local level = mon.level
  if cap >= level then return nil end
  local span = min(255, cap + level)
  if self:_obeyDraw(span, true) < cap then return nil end

  -- IgnoreSleepOnly: Snore or Sleep Talk, chosen while asleep --
  -- IgnoredSleepingText, "<MON> ignored orders…sleeping!" (pokegold
  -- data/text/battle.asm), with the cart's one-glyph ellipsis: a battle line
  -- carries it (Wire.battleText's glyphs).
  if mon.status == "sleep" and Items.SLEEP_BYPASS[Effects.moveKey(move)] then
    self:_say(mon.species .. " ignored\norders…sleeping!")
    return "stop"
  end

  if self:_obeyDraw(span, false) < cap then
    local slot = self:_obeyInstead(mon, fighter.choice and fighter.choice.move)
    if slot then return slot end
    return self:_loaf(fighter, mon)
  end

  local over = level - cap
  local r = Items.swap(self.rng:byte())
  if r < over then
    -- `.Nap`: the status byte is overwritten, whatever it held.
    local turns = 0
    for _ = 1, M.REDRAW_LIMIT do
      turns = Items.napTurns(self.rng:byte())
      if turns ~= 0 then break end
    end
    if turns == 0 then turns = 1 end
    Effects.setStatusOn(mon, fighter, "sleep")
    mon.statusTurns = turns
    -- BeganToNapText, `text_ram wBattleMonNickname`: bare (K17).
    local text = mon.species .. " began\nto nap!"
    self:_say(text)
    self:_emit("status", { slot = fighter.slot, side = fighter.side,
                           status = M.STATUS_TO_WIRE.sleep, text = text })
    return self:_disobeyed(fighter, mon)
  end
  if r - over >= over then return self:_loaf(fighter, mon) end

  -- "won't obey!" and HitConfusion: the same self-hit the confusion gate
  -- deals (`_selfHitStats`, the selected move's Explosion halving and
  -- type-boost item included), past the monster's own substitute.
  self:_say(mon.species .. " won't\nobey!")
  local attack, defense = self:_selfHitStats(fighter, mon, move)
  local damage = Status.selfHitDamage({
    level = mon.level, attack = attack, defense = defense,
    itemBoostPercent = self:_typeBoostOf(mon, move),
  })
  self:_hitConfusion(fighter, mon, damage)
  return self:_disobeyed(fighter, mon)
end

-- ParsePlayerAction / ParseEnemyAction (pokecrystal engine/battle/core.asm:
-- 606-700 and the enemy's `.raging` / ResetVarsForSubstatusRage, :5795-5934;
-- pokegold the same), as the turn's actions are read and before any of them
-- runs: SUBSTATUS_RAGE and the rage counter survive only on a seat whose
-- chosen move is Rage again.  Switching, an item, running, a lock-in
-- (CheckPlayerLockedIn's recharge / charge / rampage / ROLLOUT, a Bide, the
-- referee's other forced fills) and any other move -- Struggle, Metronome,
-- Mirror Move included, since UpdateMoveData reads the selected move -- end
-- both.  The same parse keeps wPlayerFuryCutterCount only for a FURY CUTTER
-- chosen again and wPlayerProtectCount only for PROTECT / DETECT / ENDURE
-- (`.continue_fury_cutter`, `.continue_protect`; `.locked_in` and
-- `.reset_rage` zero both), and a player's Bide ends on anything but its
-- FIGHT (`.reset_bide`: an item; a switch ends it at the send-out).  A wild
-- seat whose move is not drawn yet (`wildPick`) waits for `_wildPicks`, where
-- ParseEnemyAction loads it.
function Battle:_resetRage()
  for _, fighter in ipairs(self.fighters) do
    local choice = fighter.choice
    if not (choice and choice.wildPick) then self:_resetRageFor(fighter) end
  end
end

function Battle:_resetRageFor(fighter)
  local mon = activeMon(fighter)
  if not mon then return end
  local choice = fighter.choice
  -- wPlayerCharging / wEnemyCharging (CheckUserIsCharging): ParsePlayerAction's
  -- `.encored` (pokecrystal engine/battle/core.asm) and ParseEnemyAction --
  -- past CheckEnemyLockedIn -- zero it for a move chosen outside a lock-in;
  -- `.locked_in` (a charge's release, a rampage, ROLLOUT, a Bide, a recharge)
  -- keeps the 1 ResetTurn left (`_callMove`), so the lock-in a called move
  -- began goes on "charging" to its end.  A switch or an item parses no move
  -- (`.reset_rage`, `.reset_bide`) and leaves it; no move reads it before the
  -- next parse.
  if choice and choice.action == "fight" and not fighter.forced
     and not choice.bideStore and not choice.bideRelease then
    fighter.userCharging = nil
  end
  local chosen = nil
  if choice and choice.action == "fight" and not fighter.forced
     and not choice.bideStore and not choice.bideRelease
     and not choice.struggle then
    chosen = mon.moves[choice.move]
  end
  local effect = chosen and int(chosen.effect, 0) or nil
  if (mon.raging or mon.rageCounter > 0) and not (effect and Effects.isRage(effect)) then
    mon.raging = false
    mon.rageCounter = 0
  end
  if effect ~= Effects.FURY_CUTTER then mon.furyCutter = 0 end
  if effect ~= Effects.PROTECT and effect ~= Effects.ENDURE then mon.protectCount = 0 end
  if mon.bide and self:_asksBide(fighter) and choice
     and not choice.bideStore and not choice.bideRelease then
    mon.bide = nil
  end
  -- The move struct FindMonInOTPartyToSwitchIntoBattle wrote the player's
  -- type into (`structType`, `_resolveSwitches`) stays loaded only through a
  -- lock-in -- ParsePlayerAction's `.locked_in` (a charge's release, a
  -- rampage, ROLLOUT, a Bide's FIGHT) runs no UpdateMoveData -- and every
  -- other parse reloads it from the move chosen.
  if mon.structType ~= nil then
    local locked = choice ~= nil and ((fighter.forced and choice.action == "fight")
      or choice.bideStore or choice.bideRelease)
    if not locked then mon.structType = nil end
  end
end

function Battle:_resolveTurn()
  self.phase = "resolving"
  -- Armed for the rare case resolution does not leave this phase in the same
  -- call -- a throw mid-resolve used to leave the field wedged forever, and
  -- Hub.receive now contains those throws so the clock has to finish the job.
  self.resolveDeadline = (self.resolveTimeout > 0)
    and (self.now + self.resolveTimeout) or nil

  self:_resetRage()
  -- How many monsters fainted while this turn resolved (`_faint`): in a fight
  -- of one seat a side the cart's turn ends at the first (`_sequenceOver`).
  self.turnFaints = 0
  -- The faint checks of Battle_PlayerFirst / _EnemyFirst are check 0; the
  -- between-turn block's are 1..5 (`_resolveResiduals`, `_checkFaints`).
  self.checkPoint = 0
  -- The actions that are not a move go before every move (`_orderActors`'
  -- policy), so for CheckOpponentWentFirst they went first (`_wentFirst`).
  for _, fighter in ipairs(self.fighters) do
    local choice = fighter.choice
    if choice and choice.action ~= "fight" and not choice.recharge then
      self.actionOrder[fighter] = 0
    end
  end
  if self:_resolveRuns() then return end
  -- ParseEnemyAction's wild pick (`_wildPicks`): PlayerSwitch parses ahead of
  -- the PursuitSwitch a switch runs, ParsePlayerAction after the bag's item.
  if self:_anySwitches() then self:_wildPicks() end
  self:_resolveSwitches()
  self:_resolveItems()
  self:_wildPicks()
  self:_idleResiduals()
  self:_resolveFights()
  if not self.result then self:_resolveResiduals() end
  -- The residual batch settles the same way an action's does: every flag is off
  -- before the first share is counted.  Unconditional, because a queue nobody
  -- drains is exp that silently never happened.
  self:_drainExp()
  if not self.result then self:_checkOver() end

  -- A seat that fell with a bench left is asked before anything else happens;
  -- see the replace-phase note above.  The turn does not advance here: it
  -- advances in `_closeReplace`, once the successor is actually on the field.
  if not self.result and self:_anyMustReplace() then
    self:_openReplace()
    return
  end

  if not self.result then
    self.turn = self.turn + 1
    self:_openTurn()
  end
end

-- Whether any seat switches by choice this turn (a replacement is the
-- replace phase's): the turn whose wild pick comes ahead of the switches.
function Battle:_anySwitches()
  for _, fighter in ipairs(self.fighters) do
    local choice = fighter.choice
    if choice and choice.action == "switch" and not fighter.mustReplace then return true end
  end
  return false
end

-- TryToRunAwayFromBattle (pokecrystal engine/battle/core.asm, pokegold the
-- same), the wild arm, for a coop_wild runner (M.RUN_ROLL_MODES; wave 5, the
-- shape of Red's `_tryRun`): a wrap or a MEAN LOOK holding it never gets here
-- (`_normaliseChoice` refuses the RUN, as `.cant_escape` sends the cart back
-- to its menu).  A SMOKE BALL (HELD_ESCAPE) gets away with no try counted --
-- "<USER> fled using a SMOKE BALL!" -- else wNumFleeAttempts counts this try
-- (each player's own, as each console keeps its own) and the odds decide
-- (Effects.runOdds): no byte at all, or one BattleRandom byte at or under
-- them.  "Got away safely!", or "Can't escape!" and the turn spent
-- (BATTLEPLAYERACTION_USEITEM): the seat is not fighting, so its turn's end
-- comes first (`_idleResiduals`).
function Battle:_tryRun(fighter)
  local mon = activeMon(fighter)
  local foe = self:_firstLivingFoe(fighter)
  local wild = foe and activeMon(foe)
  local escaped = true
  if mon and Items.effect(mon) == Items.ESCAPE then
    self:_say(nameOf(mon) .. "\nfled using a\n" .. Items.label(mon) .. "!")
  elseif mon and wild then
    fighter.runAttempts = int(fighter.runAttempts, 0) + 1
    local odds = Effects.runOdds(self:_speedOf(fighter, mon), self:_speedOf(foe, wild),
      fighter.runAttempts)
    if odds ~= nil then escaped = self.rng:byte() <= odds end
  end
  if escaped then
    self:_say("Got away safely!")
  else
    self:_say("Can't escape!")
  end
  return escaped
end

-- Fleeing is a concession in 1v1/coop_pvp, a wild escape in *wild modes,
-- and a trainer refusal (no finish) everywhere else; see Effects.runEndsBattle.
-- A coop_wild runner rolls first (`_tryRun`), in field order, and the first
-- one to get away ends the fight (wave 5).
function Battle:_resolveRuns()
  local running = {}
  for _, fighter in ipairs(self.fighters) do
    if fighter.choice and fighter.choice.action == "run" then
      running[#running + 1] = fighter
    end
  end
  if #running == 0 then return false end

  if not Effects.runEndsBattle(self.mode) then
    self:_say("No! There's no\nrunning from a\ntrainer battle!")
    return false
  end

  if M.RUN_ROLL_MODES[self.mode] then
    local away = nil
    for _, fighter in ipairs(running) do
      if self:_tryRun(fighter) then away = fighter; break end
    end
    if not away then return false end
    running = { away }
  end

  local sides = {}
  for _, fighter in ipairs(running) do
    sides[fighter.side] = true
    self:_emit("run", { slot = fighter.slot, side = fighter.side, text = fighter.name })
  end

  if sides.a and sides.b then
    self:_finish("draw", nil, nil, "run")
  elseif sides.a then
    self:_finish("win", self:_sidePlayers("b"), self:_sidePlayers("a"), "run")
  else
    self:_finish("win", self:_sidePlayers("a"), self:_sidePlayers("b"), "run")
  end
  return true
end

-- Transform undone (BattleCommand_Transform never wrote the party, and a
-- send-out reloads the battle struct from there -- InitBattleMon): what the
-- monster was (`preTransform`, Effects.applyPrimary) comes back -- its
-- unmodified stats, types, moves with the PP the party kept (which
-- HandleMysteryberry may have raised meanwhile) and DVs -- and its battle
-- species.  Returns whether a berry restored party PP while it was
-- transformed, which its owner is told once the overlay is gone.
function Battle:_undoTransform(mon)
  local saved = mon.preTransform
  mon.transformed = false
  mon.transformSpecies = nil
  mon.transformBase = nil
  mon.transformWeight = nil
  if not saved then return false end
  mon.preTransform = nil
  mon.stats = saved.stats
  mon.types = saved.types
  mon.moves = saved.moves
  mon.dvs = saved.dvs
  Effects.dropSnap(mon)
  return saved.ppTouched == true
end

-- MIMIC undone (wave 4): the party struct kept MIMIC in the slot the battle
-- copy took (BattleCommand_Mimic writes wBattleMonMoves alone), so a send-out
-- reloads it -- `preMimic`'s rows (Effects.lua), each with its own PP: the
-- party's MIMIC PP stood still while the copy was used (DoTurn's
-- CheckMimicUsed), and only HandleMysteryberry moves it (`_heldMysteryberry`,
-- `ppTouched`).  After the Transform undo, whose list may hold the copy.
-- Returns whether a berry restored that PP, which the owner is told.
function Battle:_undoMimic(mon)
  local saved = mon.preMimic
  mon.preMimic = nil
  if type(saved) ~= "table" then return false end
  local touched = false
  for i = 1, #mon.moves do
    local row = saved[i]
    if row then
      mon.moves[i] = row
      if row.ppTouched then touched = true; row.ppTouched = nil end
    end
  end
  return touched
end

-- What NewBattleMonStatus / NewEnemyMonStatus clear (engine/battle/
-- core.asm:4082-4108, 3600-3621) that this referee keeps on the monster
-- rather than on the field position, done to the one leaving as well as to
-- the one arriving: the whole substatus -- Transform (`_undoTransform`),
-- SUBSTATUS_CONFUSED (the switch ends a confusion; the position's
-- wPlayerConfuseCount stays for Berserk Gene), SUBSTATUS_TOXIC (badly
-- poisoned is plain poison again: the status byte keeps PSN), and the
-- lock-on a foe put on it.  Returns `_undoTransform`'s answer.
-- From wave 3 (R2c) the same send-out clears what the Gold-only scripts keep
-- there: SUBSTATUS_PROTECT / _ENDURE, SUBSTATUS_ROLLOUT and SUBSTATUS_CURLED, wPlayerFuryCutterCount and
-- wPlayerProtectCount; and from wave 4 the status scripts' bits (below) and
-- MIMIC's slot (`_undoMimic`).  Returns whether a berry touched party PP the
-- overlay hid (Transform's or MIMIC's).
function Battle:_clearSubstatus(mon)
  mon.confusion = 0
  if mon.status == "toxic" then mon.status = "poison" end
  mon.toxicLatent = nil
  mon.standing = nil
  mon.lockOn = nil
  mon.justFrozen = nil
  mon.protect = nil
  mon.endure = nil
  mon.protectCount = 0
  mon.furyCutter = 0
  mon.rollout = nil
  mon.curled = nil
  -- Wave 4's: SUBSTATUS_NIGHTMARE, _CURSE, _IDENTIFIED, _PERISH, _IN_LOVE
  -- (SubStatus1), _ENCORED, _DESTINY_BOND, _CANT_RUN (SubStatus5 -- the hold
  -- this monster had on a foe), and wLastPlayerMove (LAST_MOVE, ENCORE's).
  mon.nightmare = nil
  mon.cursed = nil
  mon.identified = nil
  mon.perish = nil
  mon.inLove = nil
  mon.encore = nil
  mon.destinyBond = nil
  mon.meanLook = nil
  mon.lastMove = nil
  local touched = self:_undoTransform(mon)
  if self:_undoMimic(mon) then touched = true end
  -- InitBattleMon's types (wave 5): CONVERSION's and CONVERSION2's are the
  -- battle struct's alone; Transform's copy is undone above.
  if mon.homeTypes then mon.types = copyTypes(mon.homeTypes) end
  return touched
end

-- PursuitSwitch (pokecrystal engine/battle/core.asm:3918-3988, pokegold the
-- same), which runs as a monster is withdrawn -- the player's
-- (BattleMonEntrance, after PlayerSwitch) and, from the review fixes (FX-R2),
-- the computer's too: AI_Switch (engine/battle/ai/items.asm:663-703) calls it
-- with hBattleTurn on the player before EnemyWithdrewText, so a player's
-- PURSUIT chases the computer's withdrawal as the computer's chases the
-- player's.  When the foe chose PURSUIT its whole turn is taken now --
-- CheckTurn, the move, its doubling (BattleCommand_Pursuit reads wPlayerIs-
-- / wEnemyIsSwitching, set just before) -- against the monster on its way
-- out, and its later turn is CANNOT_MOVE.  A monster it knocks out still
-- makes way for the one being sent in.  A computer's monster it knocks out
-- earns nothing: PursuitSwitch prints BattleText_EnemyMonFainted and returns
-- carry, and AI_Switch goes on to its send-out without
-- UpdateBattleStateAndExperienceAfterEnemyFaint -- so that faint's pending
-- `exp` is dropped (`_dropExpFor`).  In a 2v2 every foe whose PURSUIT is
-- aimed at the withdrawing seat goes, in field order.
function Battle:_pursue(fighter)
  local computer = isComputerSeat(self.mode, fighter)
  for _, foe in ipairs(self:_foes(fighter)) do
    if self.result or not activeMon(fighter) then return end
    local choice = foe.choice
    local foeMon = activeMon(foe)
    if foeMon and choice and choice.action == "fight" and not choice.pursued
       and not foe.forced and choice.target == fighter.slot and not choice.struggle then
      local move = foeMon.moves[choice.move]
      if move and int(move.effect, 0) == Effects.PURSUIT then
        choice.pursued = true
        self.actionOrder[foe] = 0
        foeMon.destinyBond = nil
        -- The pursuer's whole DoPlayerTurn / DoEnemyTurn holds its knockouts
        -- (K19); PursuitSwitch's own check then faints the withdrawing
        -- monster -- after the move's tail -- and only it: `.check_enemy_
        -- fainted` / the player's arm read the withdrawing monster's HP
        -- alone.  A pursuer the withdrawing monster's DESTINY BOND or its own
        -- confusion took to 0 stands there (`standing`) until the faint check
        -- after the next turn routine finds it (`_idleResiduals`' /
        -- `_resolveFights`' `_checkFaints`, HasEnemyFainted / HasPlayerFainted).
        self.holdFaints = true
        self:_useMove(foe, foeMon)
        self.holdFaints = false
        self:_endFoesBonds(foe)
        local down = fieldMon(fighter)
        if down and down.hp <= 0 then self:_faint(fighter, down) end
        if computer then self:_dropExpFor(fighter) end
        self:_drainExp()
      end
    end
  end
end

-- The payouts a faint on `fighter`'s seat queued, dropped unpaid (a
-- PursuitSwitch knockout of the computer's withdrawing monster).
function Battle:_dropExpFor(fighter)
  local kept = {}
  for _, entry in ipairs(self.pendingExp) do
    if entry.fallen ~= fighter then kept[#kept + 1] = entry end
  end
  self.pendingExp = kept
end

-- One send-out onto `fighter`'s seat of party member `index` (1-based): the
-- outgoing monster's substatus goes (`_clearSubstatus`), the incoming one
-- arrives with nothing of the field on it, and the `switch` / `send` pair is
-- published -- PlayerSwitch / AI_Switch / a faint's replacement, and from wave
-- 5 BattleCommand_ForceSwitch's ForceEnemySwitch / SwitchPlayerMon
-- (`_forceSwitch`).  SpikesDamage is the caller's: a forced switch prints
-- DraggedOutText first.  Returns the incoming monster.
function Battle:_sendOut(fighter, index)
  local mon = fighter.mons[index]
  local outIndex = fighter.active
  local outgoing = outIndex and fighter.mons[outIndex] or nil
  local touched = false
  if outgoing and outgoing ~= mon then touched = self:_clearSubstatus(outgoing) end
  fighter.active = index
  fighter.mustReplace = nil
  -- The seat's monster changed: its own participation set resets and the
  -- standing opposition re-marks into it, while the incoming monster
  -- joins the sets of the foes it is now in against.
  self:_refield(fighter)
  -- A send-out brings no stage with it (ResetPlayerStatLevels): the
  -- levels belong to the side's field position on the cart, and a
  -- monster coming back in must not find the ones it left with.
  Effects.resetStages(mon)
  mon.charging = nil
  mon.invulnerable = false
  mon.thrashing = nil
  mon.raging = false
  mon.rageCounter = 0
  mon.trapped = nil
  mon.bide = nil
  mon.substitute = 0
  mon.mist = false
  mon.focusEnergy = false
  mon.xAccuracy = false
  mon.leechSeed = nil
  mon.disable = nil
  mon.minimized = false
  self:_clearSubstatus(mon)
  -- NewBattleMonStatus / NewEnemyMonStatus zero wPlayerTurnsTaken /
  -- wEnemyTurnsTaken, and NewBattleMonStatus wPlayerUsedMoves -- the counts
  -- the computer's AI reads (AiMove, AiSwitch) -- at every send-out but BATON
  -- PASS's (`_batonPass` hands both on).  The newcomer's move struct is
  -- loaded fresh when it is parsed (`structType`).
  mon.turnsTaken = 0
  mon.usedMoves = nil
  mon.structType = nil
  -- NewBattleMonStatus / NewEnemyMonStatus: a send-out clears BOTH
  -- sides' last counter moves, so neither seat's MIRROR MOVE copies a
  -- move from before it.
  mon.lastCounterMove = nil
  self:_forgetFoesLastMoves(fighter)
  self:_clearTrapsFrom(fighter.slot)
  self:_switchInStats(fighter, mon)
  -- `mon` is the index the referee just fielded -- a switch's `choice.slot`,
  -- already normalised to a party position by `_normaliseChoice`.  This is
  -- the one that matters most: a forced post-faint replacement lands here
  -- too, so without it a seat holding two of a species re-fields the
  -- fallen copy on the client while the referee holds the living one.
  self:_emit("switch", { slot = fighter.slot, side = fighter.side,
                         text = mon.species, speciesId = mon.speciesId,
                         level = mon.level, mon = index - 1 })
  self:_emit("send", { slot = fighter.slot, side = fighter.side,
                       hp = mon.hp, maxHp = mon.maxHp,
                       text = mon.species,
                       speciesId = mon.speciesId, level = mon.level,
                       mon = index - 1,
                       status = mon.status and M.STATUS_TO_WIRE[mon.status] or nil,
                       confused = (mon.confusion and mon.confusion > 0) and 1 or nil })
  -- The party PP a Mysteryberry restored under Transform, now that the
  -- overlay it could not be written through is gone (`_heldMysteryberry`).
  if touched then self:_emitMoves(fighter, outgoing, outIndex) end
  -- NewBattleMonStatus's `res SUBSTATUS_CANT_RUN` on the opponent and
  -- BreakAttraction (wave 4); SpikesDamage on the one sent out is next.
  self:_releaseHolds(fighter.slot)
  self:_breakAttraction(fighter.slot)
  return mon
end

-- FindMonInOTPartyToSwitchIntoBattle for a computer trainer's seat (AiSwitch
-- .replacement) against "the player" (`_aiFoe`: the seat across, whose own
-- successor is already out), at its send-out.  The type the scoring left in
-- wPlayerMoveStruct (IsThePlayerMonTypesEffectiveAgainstOTMon's `playerMoveType`)
-- is that player monster's `structType`: a lock-in it carries into the next
-- turn runs on it (`_resetRageFor`, `_useMove`).  With no slot scored, the
-- party's next living monster (`.loop5` always finds one; its guard's
-- fallback).
function Battle:_aiReplacement(fighter)
  local foe = self:_aiFoe(fighter, nil)
  local pick = AiSwitch.replacement(self, fighter, foe)
  if pick and pick.playerMoveType ~= nil and foe then
    local foeMon = activeMon(foe)
    if foeMon then foeMon.structType = pick.playerMoveType end
  end
  return pick and pick.slot or firstLiving(fighter.mons, fighter.active)
end

function Battle:_resolveSwitches()
  for _, fighter in ipairs(self.fighters) do
    local choice = fighter.choice
    if choice and choice.aiReplace then
      choice.slot = self:_aiReplacement(fighter)
      choice.aiReplace = nil
    end
    if choice and choice.action == "switch" and choice.slot then
      -- wPlayerIsSwitching / wEnemyIsSwitching (PlayerSwitch, AI_Switch, a
      -- faint's replacement alike), then the PURSUIT that chases it.
      fighter.switching = true
      -- SpikesDamage follows every send-out filed here: a player's switch
      -- (BattleMonEntrance), a link foe's (DetermineMoveOrder's `.switch`,
      -- EnemyMonEntrance) and a faint's successor (EnemyPartyMonEntrance /
      -- the player's).  The one send-out that takes none -- the computer's
      -- own AI_Switch -- is `_aiSwitch`'s, never a choice.
      if not fighter.mustReplace then self:_pursue(fighter) end
      local mon = fighter.mons[choice.slot]
      if mon and mon.hp > 0 then
        self:_sendOut(fighter, choice.slot)
        self:_spikesDamage(fighter, mon)
      end
    end
  end
end

-- A send-out or a faint at `slot` ends the wraps its monster held: the cart
-- clears both wrap counts at every send-out (NewBattleMonStatus /
-- NewEnemyMonStatus, SendOutPlayerMon), so a monster whose trapper left the
-- field is free.  A monster at `slot` that was itself wrapped is gone, and its
-- own record went with it.
function Battle:_clearTrapsFrom(slot)
  for _, fighter in ipairs(self.fighters) do
    local mon = activeMon(fighter)
    if mon and mon.trapped and mon.trapped.fromSlot == slot then
      mon.trapped = nil
    end
  end
end

-- The other half of that send-out: the seats across the field forget what
-- they last used (wLastEnemyCounterMove / wLastPlayerCounterMove).
function Battle:_forgetFoesLastMoves(fighter)
  for _, foe in ipairs(self:_foes(fighter)) do
    local mon = activeMon(foe)
    if mon then mon.lastCounterMove = nil end
  end
end

function Battle:_resolveItems()
  -- Non-ball items keep Gen1 array order (heals, dolls, vitamins, …). Balls
  -- resolve in a second pass ordered by active-mon speed (fight tie policy),
  -- so the faster thrower spends first and a successful catch aborts the rest.
  for _, fighter in ipairs(self.fighters) do
    if self.result then return end
    local choice = fighter.choice
    if choice and choice.action == "item" then
      local effect = Effects.itemEffect(choice.item)
      if not (effect and effect.ball) then
        self:_resolveOneItem(fighter)
      end
    end
  end

  local balls = {}
  for _, fighter in ipairs(self.fighters) do
    local choice = fighter.choice
    if choice and choice.action == "item" then
      local effect = Effects.itemEffect(choice.item)
      if effect and effect.ball then
        local mon = activeMon(fighter)
        balls[#balls + 1] = {
          fighter = fighter,
          speed = mon and self:_speedOf(fighter, mon) or 0,
          order = #balls + 1,
        }
      end
    end
  end
  self:_orderActors(balls)
  for _, actor in ipairs(balls) do
    if self.result then return end
    self:_resolveOneItem(actor.fighter)
  end
end

-- Sort actors by priority bracket (desc), then a Quick Claw that fired, then
-- active-mon speed (desc), then field order; tied groups flip on one RNG byte
-- >= TIE_BREAK_ROLL.  Shared by fights and ball throws -- a ball carries no
-- `priority` and no `clawParam`, so every thrower sits in one bracket, rolls
-- no claw, and the order is Speed's, as it always was.
--
-- pokecrystal's DetermineMoveOrder for two battlers: CompareMovePriority,
-- then (`.equal_priority`) each side's Quick Claw roll, then the Speed
-- compare, then the coin flip.  A Quick Claw is a roll *inside* a bracket, so
-- it sits between the bracket key and the Speed key here, drawn before the
-- tie-break bytes (`_quickClaws`).
function Battle:_orderActors(actors)
  if #actors <= 1 then return end

  self:_quickClaws(actors)

  table.sort(actors, function(x, y)
    local xp, yp = x.priority or 0, y.priority or 0
    if xp ~= yp then return xp > yp end
    local xc, yc = x.claw and 1 or 0, y.claw and 1 or 0
    if xc ~= yc then return xc > yc end
    if x.speed ~= y.speed then return x.speed > y.speed end
    return x.order < y.order          -- field order: side a, then side b
  end)

  -- One byte per group of actors in one bracket, of one Quick Claw standing,
  -- at one Speed, spent only when the group is actually tied, so an ordinary
  -- turn between two different speeds costs no draw at all on either runtime.
  local i = 1
  while i <= #actors do
    local j = i
    while j < #actors and actors[j + 1].speed == actors[i].speed
          and (actors[j + 1].priority or 0) == (actors[i].priority or 0)
          and (actors[j + 1].claw and true or false) == (actors[i].claw and true or false) do
      j = j + 1
    end
    if j > i and self.rng:byte() >= M.TIE_BREAK_ROLL then
      for lo = i, i + floor((j - i) / 2) do
        local hi = j - (lo - i)
        actors[lo], actors[hi] = actors[hi], actors[lo]
      end
    end
    i = j + 1
  end
end

-- An item a player uses on a teammate's monster (PROTOCOL 38).  The cart has
-- one trainer a side and so no such use: the choice names the teammate's field
-- slot in `target`, and `slot` is then the position in the party that
-- teammate uploaded, the numbering an event's `mon` stamps.  Medicine only: a
-- battle item (X ATTACK) is the chooser's own monster's, a vitamin would change
-- somebody else's save for good, and a ball, a doll and a flute name nobody.
--
-- Whether it would do anything is NOT asked here, as it is of a player's own
-- monster: the chooser sees a teammate's party second hand, and a refusal is
-- silent, so a stale reading would leave the seat waiting out the clock.  Such
-- a use fizzles when its turn comes instead, item kept (`_itemFizzles`).
function Battle:_allyItem(fighter, choice, item, effect)
  local ally = self:_fighterAtSlot(int(choice.target, nil))
  if not ally or ally == fighter or ally.side ~= fighter.side then return nil end
  if isComputerSeat(self.mode, ally) or not isMedicine(effect) then return nil end
  local index, move = int(choice.slot, nil), int(choice.move, nil)
  if index == nil or not ally.mons[index + 1] then return nil end
  local out = { action = "item", item = item, slot = index + 1, target = ally.slot }
  if effect.needsMove then
    local _, _, list = ppRowsOf(ally, ally.mons[index + 1], index + 1)
    if move == nil or not list[move + 1] then return nil end
    out.move = move + 1
  end
  return out
end

-- The seat whose party a filed item is used on: a teammate's, or the user's.
function Battle:_itemHolder(user, choice)
  return choice.target ~= nil and self:_fighterAtSlot(choice.target) or user
end

-- Whether a filed medicine has nothing left to do by the time it is used -- a
-- teammate got there first, or the chooser's reading of a teammate's party was
-- behind.  Nothing is used then: no `item` event, so the bag keeps it.
function Battle:_itemFizzles(holder, effect, choice)
  if not isMedicine(effect) then return false end
  local index = choice.slot or holder.active
  local mon = holder.mons[index]
  if not mon then return true end
  if effect.faintedOnly then return mon.hp > 0 end
  if mon.hp <= 0 then return true end
  return self:_itemWontHaveEffect(holder, effect, choice.item, index, choice.move)
end

-- A REVIVE on a teammate with nobody left standing: that seat was out of the
-- fight and owes a send-out again, which the replace phase asks for exactly as
-- it does after a faint.  Its own player can never do this -- a seat with
-- nobody out is asked for nothing.
function Battle:_readmit(fighter)
  if fighter.active ~= nil or fighter.mustReplace then return end
  fighter.mustReplace = true
  fighter.pendingFought = self:_standingOpposition(fighter)
end

function Battle:_resolveOneItem(fighter)
  local choice = fighter.choice
  if not (choice and choice.action == "item") then return end

  local effect = Effects.itemEffect(choice.item)
  if self:_itemFizzles(self:_itemHolder(fighter, choice), effect, choice) then
    self:_say("It won't have any\neffect.")
    return
  end
  -- Vitamins apply before the `item` event so `amount=1` can mean "Stat Exp
  -- writeback is owed"; a failed vitamin still spends the bag stack (Gen1)
  -- but must not bump save.statExp on the client.
  local vitaminApplied, vitaminMon, vitaminResult = false, nil, nil
  if effect and effect.vitamin then
    local partyIdx = choice.slot or fighter.active
    local mon = fighter.mons[partyIdx]
    if mon and mon.hp > 0 then
      local result = Effects.applyVitamin(mon, choice.item)
      if result then
        vitaminApplied, vitaminMon, vitaminResult = true, mon, result
      end
    end
  end
  local itemEv = { slot = fighter.slot, side = fighter.side, text = choice.item }
  if vitaminApplied then itemEv.amount = 1 end
  self:_emit("item", itemEv)
  -- The line the use opens with: the player's ItemUsedText, "<PLAYER> used
  -- the <ITEM>." (data/text/common_3.asm), which
  -- PokeBallEffect prints ahead of its throw and UseItemText behind X
  -- ACCURACY, GUARD SPEC., DIRE HIT, the X items and a wild fight's POKé DOLL
  -- (engine/items/item_effects.asm).  A medicine's own line on the cart is
  -- the party menu's (RecoveredSomeHPText, CuredOfPoisonText, ...), which this
  -- referee does not phrase (docs/plans/gen12-referee-known-gaps.md, "Bag
  -- text"): the use line names the item in its place.  Three uses open on a
  -- line of their own instead: the POKé FLUTE (PokeFluteEffect), a ball in a
  -- trainer fight (UseBallInTrainerBattle) and a POKé DOLL outside a wild
  -- fight (PokeDollEffect `.not_wild`, the pack's `.Oak`).
  -- Only a player files an item (`_normaliseChoice`): the computer's are
  -- AI_TryItem's (AiSwitch.useItem, `_aiSwitchesAndItems`).
  local label = itemLabel(choice.item)
  local wild = Effects.isWildMode(self.mode)
  -- K17 / K18: no battler is named; the break is the text's own
  -- ("<PLAYER> used the\n<ITEM>.").
  if not (effect and (effect.pokeFlute or ((effect.ball or effect.pokeDoll) and not wild))) then
    self:_say(fighter.name .. " used the\n" .. label .. ".")
  end
  -- Spend after the announce, win or fail (Gen1 bag stack). noConsume
  -- (Poké Flute) and seats with no bag sheet are left alone.
  if not (effect and effect.noConsume) then
    self:_spendBag(fighter, choice.item)
  end
  if not effect then
    self:_say("But it failed!")
  elseif effect.ball then
    if not wild then
      -- UseBallInTrainerBattle: the trainer knocks the ball away, and it is
      -- gone (UseDisposableItem) -- BallBlockedText, BallDontBeAThiefText.
      -- First ANIM_THROW_POKE_BALL with wBattleAnimParam 0, the throw the
      -- trainer blocks (BattleAnim_ThrowPokeBall's `.TheTrainerBlockedTheBall`):
      -- the ball's toss, then BLOCKBALL_ANIM -- the clip ids Red's referee
      -- sends for the same beat (K20 / K22).
      local toss = choice.item == "POKE_BALL" and "TOSS_ANIM"
        or choice.item == "GREAT_BALL" and "GREATTOSS_ANIM" or "ULTRATOSS_ANIM"
      self:_emit("anim", { slot = fighter.slot, side = fighter.side, text = toss })
      self:_emit("anim", { slot = fighter.slot, side = fighter.side, text = "BLOCKBALL_ANIM" })
      self:_say("The trainer\nblocked the BALL!")
      self:_say("Don't be a thief!")
    else
      -- Wild modes seat exactly one monster on side b, so "the first living
      -- foe" and "the only foe" are the same seat -- no aim to spread.
      local foe = self:_firstLivingFoe(fighter)
      local target = foe and activeMon(foe)
      if not target then
        self:_say("But it failed!")
      else
        -- PokeBallEffect (FX-R2, Effects.catchAttempt): the thrower's monster
        -- for the LEVEL / LOVE BALL, wBattleType for the LURE BALL.
        local caught, shakes = Effects.catchAttempt(choice.item, target, self.rng,
          { thrower = activeMon(fighter), battleType = self.battleType })
        -- Gen1 TossBallAnimation chain before the catch text (engine ballChain).
        self:_emitBallChain(fighter, choice.item, caught, shakes)
        if caught then
          -- Text_BallCaught, "Gotcha! <MON>\nwas caught!" -- the only catch
          -- line a screen prints (MediatedBattle REASONS has none); the name
          -- is `text_ram wEnemyMonNickname`, bare (K17).
          self:_say("Gotcha! " .. target.species .. "\nwas caught!")
          local finish = self:_finish("win", self:_sidePlayers(fighter.side),
            self:_sidePlayers(fighter.side == "a" and "b" or "a"), "catch")
          local sheet = Effects.caughtSheet(target)
          if finish and sheet then finish.caught = sheet end
          if finish then finish.catcher = fighter.playerId end
          if fighter.side == M.BADGE_SIDE then self:_payDayOutcome(finish) end
        else
          -- One line by the wobbles (BALL_MISS_TEXT), and no other.
          self:_say(BALL_MISS_TEXT[min(3, max(0, int(shakes, 0)))])
        end
      end
    end
  elseif effect.pokeDoll then
    if wild then
      -- PokeDollEffect: wForcedSwitch, wBattleResult DRAW, and UseItemText
      -- -- the use line above is all it says.  A DRAW is no win: no fanfare,
      -- and CheckPayDay (ExitBattle, WIN only) pays no PAY DAY coins.
      self:_finish("draw", nil, nil, "run")
    else
      -- `.not_wild` leaves wItemEffectSucceeded 0, and the pack answers with
      -- ItemOakWarningText (pack.asm `.BattleOnly` -> `.Oak`).  A player's
      -- is refused as it is chosen (`_normaliseChoice`, FX-R2); this line is
      -- the cart's for one that reaches here all the same.
      self:_say("OAK: " .. fighter.name .. "!\nThis isn't the\ntime to use that!")
    end
  elseif effect.vitamin then
    if not vitaminApplied then
      self:_say("But it failed!")
    else
      local mon, result = vitaminMon, vitaminResult
      -- VitaminEffect's StatStrings (engine/items/item_effects.asm, pokegold
      -- the same): HEALTH, ATTACK, DEFENSE, SPEED, SPECIAL -- CALCIUM's one
      -- Special stat exp feeds both Special stats.
      local label = ({
        hp = "HEALTH", atk = "ATTACK", def = "DEFENSE",
        spe = "SPEED", spa = "SPECIAL", spd = "SPECIAL",
      })[result.stat] or "STAT"
      -- _ItemStatRoseText: `text_ram wStringBuffer1` (the nickname, bare --
      -- no K17 mark) "'s", `line` the stat, " rose." -- its full stop too.
      local line = mon.species .. "'s\n" .. label .. " rose."
      if result.stat == "hp" and result.delta > 0 then
        self:_emit("drain", {
          slot = fighter.slot, side = fighter.side,
          mon = (choice.slot or fighter.active) ~= fighter.active and choice.slot - 1 or nil,
          -- ...and what the bar is now out of: an HP UP moves the maximum
          -- itself, so a client told only the new HP would draw the rise
          -- against the old ceiling.
          amount = result.delta, hp = mon.hp, maxHp = mon.maxHp,
        })
      elseif result.delta > 0 then
        self:_emit("stat", {
          slot = fighter.slot, side = fighter.side,
          amount = mon.stats[result.stat],
          text = line,
        })
      end
      -- The carts refuse a vitamin in battle; the mod's use speaks the bag's
      -- own line for it.
      self:_say(line)
    end
  elseif effect.pokeFlute then
    local woke = false
    for _, seat in ipairs(self.fighters) do
      for i = 1, #(seat.mons or {}) do
        local mon = seat.mons[i]
        if mon and mon.status == "sleep" then
          mon.status, mon.statusTurns = nil, 0
          woke = true
          self:_emit("status", {
            slot = seat.slot, side = seat.side,
            text = mon.species .. " woke up",
          })
        end
      end
    end
    -- PokeFluteEffect's battle half: Text_PlayedPokeFlute, "<PLAYER> played
    -- the POKé FLUTE.", then _FluteWakeUpText when it cured anyone, else
    -- _PlayedFluteText alone (pokegold engine/items/item_effects.asm,
    -- data/text/common_3.asm) -- the `#` glyph pair is "POKé".
    -- K18: _PlayedFluteText's `para` is two lines.
    if woke then
      self:_say(fighter.name .. " played the\nPOKé FLUTE.")
      self:_say("All sleeping\nPOKéMON woke up.")
    else
      self:_say("Played the POKé\nFLUTE.")
      self:_say("Now, that's a\ncatchy tune!")
    end
  else
    -- From here `fighter` is the seat the medicine is used on, a teammate's
    -- perhaps.  `bench` is the party position
    -- an event stamps (`mon`) when that monster is not the one standing: an
    -- unstamped event is about the monster on the seat.
    local fighter = self:_itemHolder(fighter, choice)
    local partyIdx = choice.slot or fighter.active
    local bench = partyIdx ~= fighter.active and partyIdx - 1 or nil
    local mon = fighter.mons[partyIdx]
    if not mon then
      self:_say("But it failed!")
    elseif effect.activeOnly and partyIdx ~= fighter.active then
      self:_say("But it failed!")
    elseif effect.faintedOnly and mon.hp > 0 then
      self:_say("But it failed!")
    elseif mon.hp <= 0 and Effects.itemFailsOnFainted(effect) then
      self:_say("But it failed!")
    else
      local applied = false
      -- X ACCURACY, DIRE HIT and GUARD SPEC. set their bit and say nothing
      -- past the use's line: XAccuracyEffect / DireHitEffect /
      -- GuardSpecEffect end on UseItemText.
      if effect.xAccuracy then
        mon.xAccuracy = true
        applied = true
      end
      if effect.focusEnergy then
        mon.focusEnergy = true
        applied = true
      end
      if effect.mist then
        mon.mist = true
        applied = true
      end
      if effect.stage then
        local stat = effect.stage.stat
        local delta = int(effect.stage.delta, 1)
        -- The player's XItemEffect follows RaiseStat with StatUpMessage /
        -- StatUpFailText.
        -- RaiseStat (`Effects.raiseStat`) fails at +6 (`.cant_raise_stat`)
        -- and -- FX-R2 -- on a battle stat already at 999
        -- (`.stats_already_max`: the level put back, no rebuild), each
        -- "won't rise anymore!"; the item was used all the same.  The
        -- player's XItemEffect zeroes wAttackMissed and wEffectFailed first,
        -- and RaiseStat's failure sets wAttackMissed: what the computer's own
        -- X item reads at AI_SwitchOrTryItem after it (`lastAttackMissed`).
        self.lastAttackMissed = false
        self.lastEffectFailed = false
        local raised, after = Effects.raiseStat(mon, fighter.badges, stat, delta)
        if not raised then self.lastAttackMissed = true end
        if raised then
          -- XItemEffect's StatUpMessage (wave 5): "went up!".
          local text = Effects.statUpLine(mon, stat, delta)
          self:_say(text)
          self:_emit("stat", {
            slot = fighter.slot, side = fighter.side,
            amount = after, stage = after, text = text,
          })
        else
          self:_say(Effects.wontRiseLine(mon, stat))
        end
        applied = true
      end
      if effect.revive then
        local amount = effect.revive
        local hp = amount == 1 and mon.maxHp or max(1, floor(mon.maxHp * amount))
        mon.hp = hp
        mon.status, mon.statusTurns = nil, 0
        self:_emit("drain", {
          slot = fighter.slot, side = fighter.side,
          amount = hp, hp = mon.hp, mon = bench,
        })
        self:_readmit(fighter)
        self:_say(mon.species .. " was revived")
        applied = true
      end
      -- RestorePP / Elixer_RestorePPofAllMoves (engine/items/item_effects.asm)
      -- restore the PARTY's PP, and BattleRestorePP copies it into the battle
      -- struct of the monster on the field -- unless it is TRANSFORMED, and
      -- only into a battle move whose id is the party's (a MIMIC copy keeps
      -- its own PP) -- wave 5.  The party's list is Transform's put-aside one
      -- and MIMIC's saved rows (`preTransform`, `preMimic`); what changed there
      -- is told when the overlay goes (`ppTouched`), as a MYSTERYBERRY's is.
      local ppSaved, ppMimic, ppList = ppRowsOf(fighter, mon, partyIdx)
      local function restoreRow(move, amount)
        local maxPp = max(int(move.maxPp, move.pp), move.pp, 1)
        local before = move.pp
        if amount == true then
          move.pp = maxPp
        else
          move.pp = min(maxPp, move.pp + int(amount, 0))
        end
        return move.pp > before
      end
      if effect.ppRestore then
        local move = ppMimic[choice.move] or ppList[choice.move]
        if not move then
          self:_say("But it failed!")
        elseif restoreRow(move, effect.ppRestore) then
          self:_say(mon.species .. "'s PP was restored")
          applied = true
          if ppSaved then
            ppSaved.ppTouched = true
          elseif ppMimic[choice.move] then
            move.ppTouched = true
          else
            -- A bench Ether too: the event names its monster (`mon`), and the
            -- owner's copy is the save's.
            self:_emitMoves(fighter, mon, partyIdx)
          end
        else
          self:_say("But it failed!")
        end
      end
      if effect.ppRestoreAll then
        local any, shared = false, false
        for i = 1, #ppList do
          local move = ppMimic[i] or ppList[i]
          if move and restoreRow(move, effect.ppRestoreAll) then
            any = true
            if ppSaved then
              ppSaved.ppTouched = true
            elseif ppMimic[i] then
              move.ppTouched = true
            else
              shared = true
            end
          end
        end
        if any then
          self:_say(mon.species .. "'s PP was restored")
          applied = true
          if shared then
            self:_emitMoves(fighter, mon, partyIdx)
          end
        else
          self:_say("But it failed!")
        end
      end
      local healed = false
      if effect.healFull then
        local before = mon.hp
        mon.hp = mon.maxHp
        if mon.hp > before then
          self:_emit("drain", {
            slot = fighter.slot, side = fighter.side,
            amount = mon.hp - before, hp = mon.hp, mon = bench,
          })
          healed = true
        end
      elseif effect.heal and effect.heal > 0 and mon.hp < mon.maxHp then
        self:_heal(fighter, mon, effect.heal, bench)
        healed = true
      end
      local cleared = false
      local clearedConfusion = false
      -- The player's status cure (HealStatus, engine/items/item_effects.asm;
      -- wave 4) on the battle monster clears SUBSTATUS_TOXIC and _NIGHTMARE,
      -- a FULL HEAL / MIRACLEBERRY (`cp %11111111`) its confusion too, and
      -- rebuilds the battle stats (CalcPlayerStats).  The computer's is
      -- AI_HealStatus (AiSwitch.useItem).
      local onField = partyIdx == fighter.active
      local function cure()
        mon.status = nil
        if onField then mon.nightmare = nil end
        -- Both cures `res SUBSTATUS_TOXIC` (wave 5: the bit with no PSN).
        if onField then mon.toxicLatent = nil end
        mon.statusTurns = 0
        cleared = true
      end
      if effect.clearAllStatus then
        if mon.status then cure() end
        if mon.confusion and mon.confusion > 0 then
          mon.confusion = 0
          clearedConfusion = true
        end
      elseif effect.clearStatuses and mon.status
         and effect.clearStatuses[mon.status] then
        cure()
      end
      if M.CURES_CONFUSION[choice.item] and onField
         and mon.confusion and mon.confusion > 0 then
        mon.confusion = 0
        -- HealStatus ran for the confusion alone: its `res SUBSTATUS_TOXIC`.
        mon.toxicLatent = nil
        clearedConfusion = true
      end
      if cleared then
        self:_emit("status", {
          slot = fighter.slot, side = fighter.side, mon = bench,
          text = mon.species .. " recovered",
        })
      end
      if clearedConfusion then
        self:_emit("status", {
          slot = fighter.slot, side = fighter.side, confused = 0,
          text = mon.species .. " recovered",
        })
      end
      if not applied and not healed and not cleared and not clearedConfusion then
        self:_say("But it failed!")
      end
    end
  end
end

-- Gen1 TossBallAnimation event stream (mirror BattleState:ballChain / tossAnimFor).
-- Clients pair AnimPlayer opts.ball from the preceding `item` event's text.
function Battle:_emitBallChain(fighter, ballId, caught, shakes)
  local slot, side = fighter.slot, fighter.side
  local toss = ballId == "POKE_BALL" and "TOSS_ANIM"
    or ballId == "GREAT_BALL" and "GREATTOSS_ANIM"
    or "ULTRATOSS_ANIM"
  local function anim(text, amount)
    local fields = { slot = slot, side = side, text = text }
    if amount ~= nil then fields.amount = amount end
    self:_emit("anim", fields)
  end
  anim(toss)
  anim("POOF_ANIM")
  if not caught and (not shakes or shakes == 0) then return end
  anim("HIDEPIC_ANIM")
  anim("SHAKE_ANIM", shakes or 0)
  if not caught then
    anim("POOF_ANIM")
    anim("SHOWPIC_ANIM")
  end
end

-- A recharging seat's turn (CheckTurn's first test, effect_commands.asm:
-- 136-146): "must recharge", the bit cleared, CantMove.  When a flinch or a
-- freeze cancelled the recharge before this slot came (EndRechargeOpp), the
-- gates run instead, and the flinch or the freeze that cancelled it is what
-- stops the move.
function Battle:_rechargeTurn(fighter, mon)
  if mon.mustRecharge then
    mon.mustRecharge = false
    self:_say(nameOf(mon) .. "\nmust recharge!")
    self:_cantMove(mon)
    return
  end
  if not self:_runGates(fighter, mon, mon.rechargeMove) then self:_cantMove(mon) end
end

function Battle:_resolveFights()
  local actors = {}
  for _, fighter in ipairs(self.fighters) do
    local choice = fighter.choice
    local mon = activeMon(fighter)
    -- A recharge is an actor too (`_lockedChoice`): it takes a place in the
    -- order and rolls its Quick Claw, and its turn is `_rechargeTurn`.  From
    -- wave 5 so is a PURSUIT spent chasing a switch (`spent`: its turn is the
    -- CANNOT_MOVE PursuitSwitch left, at the slot its move gave it).  The
    -- computer's switch or item is AI_SwitchOrTryItem's, taken in the slot
    -- its move gave it (`idle`, `_aiSwitchesAndItems`).
    local kind = nil
    if choice and mon and (choice.action == "fight" or choice.recharge) then
      kind = choice.pursued and "spent" or "move"
    end
    if kind then
      local effect, param = Items.effect(mon)
      actors[#actors + 1] = {
        fighter = fighter,
        mon = mon,                      -- pinned: see the skip in the loop
        kind = kind,
        priority = self:_priorityOf(fighter, mon),
        speed = self:_speedOf(fighter, mon),
        order = #actors + 1,
        -- A Quick Claw holder's parameter, for `_quickClaws`; nil otherwise.
        clawParam = (effect == Items.QUICK_CLAW) and param or nil,
      }
    end
  end
  if #actors == 0 then return end

  self:_orderActors(actors)
  -- A spent PURSUIT keeps the 0 `_pursue` gave it: it did move first.  So
  -- does the computer's switch or item (`idle`, FX-R2): AI_SwitchOrTryItem
  -- runs ahead of the player's move in Battle_PlayerFirst too, and AI_TryItem
  -- / AI_Switch set wEnemyGoesFirst -- so CheckOpponentWentFirst says the
  -- computer went first (the player's PROTECT / DETECT / ENDURE fail), while
  -- the slot its key gave it orders only its ResidualDamage.
  for position, actor in ipairs(actors) do
    if actor.kind == "move" then self.actionOrder[actor.fighter] = position end
  end

  -- AI_SwitchOrTryItem, the first thing Battle_PlayerFirst and
  -- Battle_EnemyFirst do -- after DetermineMoveOrder's bytes above, which
  -- ordered the computer by the move AIChooseMove gave it -- for each computer
  -- trainer seat in field order (`_aiSwitchesAndItems`).
  self:_aiSwitchesAndItems(actors)

  for _, actor in ipairs(actors) do
    if self:_sequenceOver() then break end
    local fighter = actor.fighter
    -- The monster that chose is the only one allowed to act: if it fainted to
    -- a faster attacker, the replacement that came in behind it does not
    -- inherit the turn.
    local acts = activeMon(fighter) == actor.mon
    -- CheckTurn's head (BattleCommand_CheckTurn: `xor a / ld [wAttackMissed],
    -- a / ld [wEffectFailed], a`) for a seat whose turn runs a move or a
    -- recharge -- not a PURSUIT PursuitSwitch spent (CANNOT_MOVE, `jp z,
    -- EndTurn` first): what AI_SwitchOrTryItem's X items read next turn.
    if acts and actor.kind == "move" then
      self.lastAttackMissed = false
      self.lastEffectFailed = false
    end
    if acts and actor.kind ~= "idle" then
      -- PlayerTurn_ / EnemyTurn_EndOpponentProtectEndureDestinyBond
      -- (engine/battle/core.asm:942-972), wave 4: EndUserDestinyBond as the
      -- seat's turn starts, the opponent's SUBSTATUS_DESTINY_BOND (every
      -- foe's, on a field) once it is done -- so a bond made last in a turn
      -- holds through the foe's next move.  (PROTECT / ENDURE's half stays
      -- `_endProtection`'s.)  The computer's switch or item runs neither
      -- (AI_SwitchOrTryItem's `.switch_item` skips them).
      actor.mon.destinyBond = nil
      -- Contract K19: a knockout anywhere in the seat's turn routine (DoPlayerTurn
      -- / DoEnemyTurn) -- the move's hit, its recoil, a crash, a confusion
      -- self-hit, CURSE's cost, EXPLOSION's user -- leaves its monster at 0 HP
      -- through the rest of the script (drain, PAY DAY, THIEF, the hit count,
      -- DESTINY BOND's line), and the check below faints it.
      self.holdFaints = true
      if actor.kind == "spent" then
        -- DoEnemyTurn on the CANNOT_MOVE PursuitSwitch left: nothing.
      elseif fighter.choice.recharge then
        self:_rechargeTurn(fighter, actor.mon)
      else
        self:_useMove(fighter, actor.mon)
      end
      self.holdFaints = false
      self:_endFoesBonds(fighter)
    end
    -- Finalize after each action (not inside `_faint`) so KO + recoil / explode
    -- on the same move can still mutual-faint into a draw, while an empty-bench
    -- KO still stops the slower seat from acting.  The faint check after a
    -- turn -- HasEnemyFainted / HasPlayerFainted, the foe's side first (wave 5)
    -- -- is where every knockout of the turn faints (K19), a monster SPIKES or
    -- the like left standing at 0 HP with them; the computer's `.switch_item`
    -- has none.  Its spoils are counted there (`_drainExp`), once the whole
    -- batch is out of the participation sets.
    self:_drainExp()
    if not self.result then self:_checkOver() end
    if actor.kind ~= "idle" and not self.result then
      self:_checkFaints(fighter.side == "a" and "b" or "a")
    end
    -- ResidualDamage, right after the seat's own turn (wave 4), unless the
    -- turn ended on a faint (`_sequenceOver`: the cart's `jp z,
    -- HandleEnemyMonFaint` skips it).
    if not self:_sequenceOver() then
      self:_residualFor(fighter)
      self:_drainExp()
      if not self.result then self:_checkOver() end
    end
  end
  self:_endProtection()
end

-- AI_SwitchOrTryItem (pokecrystal / pokegold engine/battle/ai/items.asm) for
-- every computer trainer seat whose turn is its AI's move (a lock-in answers
-- nil there: CheckEnemyLockedIn), against "the player" its move aims at
-- (`_aiFoe`).  A switch is AI_Switch (`_aiSwitch`), an item AiSwitch.useItem;
-- either sets wEnemyGoesFirst (actionOrder 0: the player's PROTECT / ENDURE
-- and COUNTER read the computer as having gone first) and takes the seat's
-- move away -- its actor turns `idle`, keeping the slot DetermineMoveOrder gave
-- it for its ResidualDamage (Battle_EnemyFirst's `.switch_item`,
-- Battle_PlayerFirst's `.switched_or_used_item`).  A PURSUIT that chased the
-- switch is spent (`_pursue`).
function Battle:_aiSwitchesAndItems(actors)
  local byFighter = {}
  for _, actor in ipairs(actors) do byFighter[actor.fighter] = actor end
  for _, fighter in ipairs(self.fighters) do
    if self.result then return end
    local actor = byFighter[fighter]
    local choice = fighter.choice
    -- A PURSUIT PursuitSwitch already spent is asked too: AI_SwitchOrTryItem
    -- reads no CANNOT_MOVE, and the move struct still holds PURSUIT.
    if actor and (actor.kind == "move" or actor.kind == "spent") and isTrainerSeat(self.mode, fighter)
       and choice and choice.action == "fight" and activeMon(fighter) == actor.mon then
      local decision = AiSwitch.switchOrTryItem(self, fighter, self:_aiFoe(fighter, choice.target))
      if decision then
        actor.kind = "idle"
        self.actionOrder[fighter] = 0
        if decision.action == "switch" then
          self:_aiSwitch(fighter, decision.slot)
        else
          AiSwitch.useItem(self, fighter, decision)
        end
        self:_drainExp()
        if not self.result then self:_checkOver() end
      end
    end
  end
  for _, actor in ipairs(actors) do
    local choice = actor.fighter.choice
    if actor.kind == "move" and choice and choice.pursued then actor.kind = "spent" end
  end
end

-- AI_Switch (engine/battle/ai/items.asm): wEnemyIsSwitching and
-- wEnemyGoesFirst set, SUBSTATUS_RAGE off, then PursuitSwitch with the turn
-- on the player (`_pursue`: its PURSUIT chases the withdrawal, and a monster it
-- fells earns nothing), then -- unless PursuitSwitch felled it (`jr c,
-- .skiptext`) -- _EnemyWithdrewText (AiSwitch.withdrewLine), NewEnemyMonStatus,
-- ResetEnemyStatLevels, the player's SUBSTATUS_IN_LOVE off and EnemySwitch's
-- send-out of the slot AI_SwitchOrTryItem named (wEnemySwitchMonIndex) --
-- `_sendOut`.  No SpikesDamage: AI_Switch never calls it.
function Battle:_aiSwitch(fighter, slot)
  local outgoing = activeMon(fighter)
  fighter.switching = true
  if outgoing then outgoing.raging = false end
  self:_pursue(fighter)
  if self.result then return end
  if outgoing and activeMon(fighter) == outgoing then
    self:_say(AiSwitch.withdrewLine(fighter, outgoing))
  end
  local mon = fighter.mons[slot]
  if mon and mon.hp > 0 then self:_sendOut(fighter, slot) end
end

-- Whether this turn's moves and residuals are over: the fight is decided, or
-- -- in a fight of one seat a side, the cart's own shape -- a monster fainted
-- while the turn resolved.  Battle_PlayerFirst / Battle_EnemyFirst (engine/
-- battle/core.asm:869-939) check both monsters after every turn and every
-- ResidualDamage and leave for the faint's handler at the first that fainted
-- (`jp z, HandlePlayerMonFaint`), so neither the rest of the moves nor the
-- residuals after it happen: a KO'd foe's attacker takes no poison that turn,
-- and a monster that fell to its own recoil or poison costs its foe the move.
-- A 2v2 has no single opponent whose faint ends the turn, so there every
-- seat still acts and takes its residual (the field policy).
function Battle:_sequenceOver()
  if self.result then return true end
  return #self.bySide.a == 1 and #self.bySide.b == 1 and int(self.turnFaints, 0) > 0
end

-- EndOpponentProtectEndureDestinyBond's DESTINY BOND half for the seat whose
-- turn just ended: every foe's bond is over.
function Battle:_endFoesBonds(fighter)
  for _, foe in ipairs(self:_foes(fighter)) do
    local mon = activeMon(foe)
    if mon then mon.destinyBond = nil end
  end
end

-- The seats whose action was not a move and that took their turn first
-- (actionOrder 0) -- a player's switch, item, refused RUN or skip: DetermineMoveOrder
-- puts a player who is not fighting first, with no draw (`.use_move`'s
-- `jp nz, .player_first`), and in a link fight both seats are players -- take
-- their turn's end there, in field order, before any move (wave 4): the
-- player's (empty) turn ends its foes' DESTINY BOND (PlayerTurn_EndOpponent
-- ProtectEndureDestinyBond runs for a switch or an item too), the faint check
-- after it (`_checkFaints`, the foe's side first: a monster SPIKES left at 0
-- HP is found here), then its ResidualDamage.  A PURSUIT spent chasing a
-- switch, and the computer's AI switch or item (its choice is the AI's move),
-- keep their slot in the move order instead (`_resolveFights`).
function Battle:_idleResiduals()
  for _, fighter in ipairs(self.fighters) do
    if self:_sequenceOver() then return end
    local choice = fighter.choice
    local mon = activeMon(fighter)
    if choice and mon and not choice.pursued
       and choice.action ~= "fight" and not choice.recharge then
      if isPlayerSeat(self.mode, fighter) then
        mon.destinyBond = nil
        self:_endFoesBonds(fighter)
      end
      self:_checkFaints(fighter.side == "a" and "b" or "a")
      if not self:_sequenceOver() then
        self:_residualFor(fighter)
        self:_drainExp()
        if not self.result then self:_checkOver() end
      end
    end
  end
end

-- The cart's faint checks (wave 5): HasPlayerFainted / HasEnemyFainted after
-- each turn in Battle_PlayerFirst / _EnemyFirst -- after a seat's turn its
-- foes' side first, then its own (HandleEnemyMonFaint, HandlePlayerMonFaint)
-- -- and CheckFaint_PlayerThenEnemy before and after each routine of
-- HandleBetweenTurnEffects (side a first).  A monster found at 0 HP faints:
-- one a seat's turn left `standing` (K19, `_damage`'s hold), or SPIKES,
-- PERISH SONG, a SANDSTORM, a wrap (FX-R2) or a DESTINY BOND a FUTURE SIGHT
-- settled; a ResidualDamage step faints its own (`_residualFaint`).
-- Each check looks once (the cart's bug: a successor SPIKES takes to 0 waits
-- for the next one, `_closeReplace`), and a fight a check decides ends there
-- (`ret c`).
function Battle:_checkFaints(firstSide)
  local second = (firstSide == "a") and "b" or "a"
  for _, side in ipairs({ firstSide, second }) do
    for _, fighter in ipairs(self.bySide[side]) do
      local mon = fieldMon(fighter)
      if mon and mon.hp <= 0 then self:_faint(fighter, mon) end
    end
  end
  self:_drainExp()
  if not self.result then self:_checkOver() end
end

-- CheckOpponentWentFirst (effect_commands.asm:5338-5347), widened to a field:
-- whether seat `a` took its action before seat `b` this turn -- a switch, an
-- item and a run before every move (position 0), the moves in the order
-- `_orderActors` settled.  A seat with no recorded action reads as 0.
function Battle:_wentFirst(a, b)
  local pa = a and self.actionOrder[a] or 0
  local pb = b and self.actionOrder[b] or 0
  return pa < pb
end

-- EndOpponentProtectEndureDestinyBond (core.asm:905-923) ends the
-- opponent's SUBSTATUS_PROTECT and SUBSTATUS_ENDURE after every turn a seat
-- takes with a move.  A PROTECT only goes up ahead of its foe's move
-- (ProtectChance's CheckOpponentWentFirst, `_protect`), so on the cart it
-- guards the rest of the turn and is gone by its end; widened to a field it
-- guards against every foe still to move this turn, and every one is cleared
-- once the moves are done (`_resolveFights`) -- before FUTURE SIGHT's hit
-- between turns, which the cart's has also outlived.  (SUBSTATUS_DESTINY_BOND,
-- which the same routines clear, is wave 4's.)
function Battle:_endProtection()
  for _, fighter in ipairs(self.fighters) do
    for i = 1, #fighter.mons do
      fighter.mons[i].protect = nil
      fighter.mons[i].endure = nil
    end
  end
end

-- HitSelfInConfusion (pokecrystal engine/battle/effect_commands.asm:
-- 2864-2898) and the head of the BattleCommand_DamageCalc it falls into
-- (:2900-2915): the confused monster's own battle Attack against its own
-- battle Defense -- stage, badge and burn, as any hit reads them -- that
-- Defense doubled by its OWN side's Reflect, both folded by TruncateHL_BC,
-- and the Defense halved again when the move it SELECTED is Explosion /
-- Self-Destruct, because DamageCalc's EFFECT_SELFDESTRUCT check reads
-- BATTLE_VARS_MOVE_EFFECT and that is still the selected move (a cart bug,
-- docs/bugs_and_glitches.md, kept).  No crit: HitConfusion clears
-- wCriticalHit before it calls in.  Returns attack, defense.
function Battle:_selfHitStats(fighter, mon, selected)
  local attack = self:_battleStat(fighter, mon, "atk")
  local defense = self:_battleStat(fighter, mon, "def")
  if self:_screenUp(fighter.side, false) then defense = defense * 2 end
  attack, defense = Damage.truncateStats(attack, defense, self:_onePassTruncate())
  if selected and Effects.isExplode(selected.effect) then
    defense = max(1, floor(defense / 2))
  end
  return attack, defense
end

-- One status gate (Status.beforeMove: its byte, its line, the counter it
-- ticks).  Returns whether the monster may move past it.  A freeze is no
-- gate with a byte: CheckTurn's `.not_asleep` (effect_commands.asm:186-202)
-- says "frozen solid" and stops the move, drawing nothing and thawing
-- nothing -- HandleDefrost thaws between turns (`_heldDefrost`).  A wake-up
-- writes the status byte with no rebuild (Effects.setStatusOn).
function Battle:_statusGate(fighter, mon)
  if mon.status == "freeze" then
    self:_say(nameOf(mon) .. "\nis frozen solid!")
    return false
  end
  -- Sleep's gate is the counter alone (`dec a / ld [wBattleMonStatus], a`):
  -- only paralysis draws (`BattleRandom / cp 25 percent`).
  local roll = nil
  if mon.status == "paralysis" then roll = self.rng:byte() end
  local gate = Status.beforeMove(
    { status = mon.status, turnsRemaining = mon.statusTurns }, roll)
  if not gate then return true end
  mon.statusTurns = int(gate.turnsRemaining, mon.statusTurns)
  if gate.wokeUp then
    Effects.setStatusOn(mon, fighter, nil)
    mon.statusTurns = 0
    -- `.woke_up`'s `res SUBSTATUS_NIGHTMARE` (wave 4), and WokeUpText as
    -- the line it is (wave 5).
    mon.nightmare = nil
    local text = nameOf(mon) .. "\nwoke up!"
    self:_say(text)
    self:_emit("status", { slot = fighter.slot, side = fighter.side, text = text })
  elseif gate.fullyParalyzed then
    self:_say(nameOf(mon) .. "'s\nfully paralyzed!")
  elseif mon.status == "sleep" then
    -- ANIM_SLP (`_statusAnim`): CheckPlayerTurn plays it ahead of
    -- FastAsleepText (pokegold effect_commands.asm :171, :189),
    -- CheckEnemyTurn behind it (:398, :402) -- FarPlayBattleAnimation, so
    -- not while the monster is in the sky or underground (K20).
    local player = isPlayerSeat(self.mode, fighter)
    local seen = not mon.invulnerable
    if player and seen then self:_statusAnim(fighter, "SLP_ANIM") end
    self:_say(nameOf(mon) .. "\nis fast asleep!")
    if not player and seen then self:_statusAnim(fighter, "SLP_ANIM") end
  end
  return gate.canMove
end

-- Returns false when a gate stopped the move (the caller runs CantMove,
-- `_cantMove`).  `selected` is the move the monster is about to use (Struggle
-- for a Struggle choice, a lock-in's move when it is locked in): the sleep
-- gate's Snore / Sleep Talk exception, the freeze gate's Flame Wheel / Sacred
-- Fire one, the confusion self-hit and the disabled-move check read it the way
-- the cart's CheckTurn and DamageCalc do.
--
-- CheckTurn's order (pokecrystal engine/battle/effect_commands.asm:110-331,
-- pokegold the same): recharge (the referee's forced skip), sleep, freeze,
-- then SUBSTATUS_FLINCHED -- read and cleared at `.not_frozen` -- so a sleeping
-- or frozen monster spends its turn on its status, ticking its counter,
-- whatever flinched it; then confusion, then the disabled move (`.not_
-- infatuated`: the selected move is wDisabledMove), and paralysis LAST
-- (`.no_disabled_move`), so a confused paralysed monster rolls its confusion
-- first and draws no paralysis byte on a self-hit, and one that chose its
-- disabled move is stopped before any paralysis byte.  ATTRACT's gate
-- (`.not_confused`, wave 4) sits between the confusion and the disabled move.
-- The Disable count ticks here, after the flinch (`.not_flinched`:
-- `dec a / and $f`), and a count run out says "disabled no more!" before the
-- disabled-move check reads it -- R2b's finding (f); a monster stopped by
-- its sleep, its freeze or a flinch keeps its count.
function Battle:_runGates(fighter, mon, selected)
  -- CheckTurn's `.not_asleep`: "Flame Wheel and Sacred Fire thaw the user"
  -- -- a frozen monster that selected either (`cp FLAME_WHEEL / cp
  -- SACRED_FIRE`, by move id) skips the freeze check, no byte and no line,
  -- and the move's own `defrost` thaws it after its hit (`_useMove`).
  local thawing = mon.status == "freeze" and selected ~= nil
    and Effects.FREEZE_BYPASS[Effects.moveKey(selected)] == true
  if (mon.status == "sleep" or mon.status == "freeze") and not thawing then
    local asleep = mon.status == "sleep"
    if not self:_statusGate(fighter, mon) then
      -- "Snore and Sleep Talk bypass sleep": the monster is still told it is
      -- fast asleep, and the move goes on (to obedience, and then itself).
      if not (asleep and mon.status == "sleep" and selected
              and Items.SLEEP_BYPASS[Effects.moveKey(selected)]) then
        return false
      end
    end
  end

  if mon.flinch then
    mon.flinch = false
    self:_say(nameOf(mon) .. "\nflinched!")
    return false
  end

  if mon.disable and mon.disable.turns > 0 then
    mon.disable.turns = mon.disable.turns - 1
    if mon.disable.turns <= 0 then
      mon.disable = nil
      self:_say(nameOf(mon) .. "'s\ndisabled no more!")
    end
  end

  if mon.confusion > 0 then
    -- The self-hit's stats (`_selfHitStats`), built whether or not this
    -- turn's byte lands on a self-hit: they draw nothing.  Status.confusionTick
    -- also takes `itemBoostPercent` -- DamageCalc's type-boost item scan, run
    -- for the SELECTED move's type (STRUGGLE.typeId for Struggle), the other
    -- cart bug.
    local attack, defense = self:_selfHitStats(fighter, mon, selected)
    -- CheckTurn (wave 5): `dec [hl] / jr nz, .confused` -- a count run out
    -- snaps out with no byte; a confusion that goes on says "<USER> is
    -- confused!" (IsConfusedText) and then draws the self-hit byte.
    local roll = nil
    if mon.confusion > 1 then
      self:_say(nameOf(mon) .. "\nis confused!")
      -- ANIM_CONFUSED behind IsConfusedText, ahead of the byte, on either
      -- side's turn (`.confused`, pokegold effect_commands.asm :267-275,
      -- :495-504) -- FarPlayBattleAnimation's, skipped in the sky or
      -- underground (K20).
      if not mon.invulnerable then self:_statusAnim(fighter, "CONF_ANIM") end
      roll = self.rng:byte()
    end
    local gate = Status.beforeMove({
      status = "confusion",
      turnsRemaining = mon.confusion,
      level = mon.level,
      attack = attack,
      defense = defense,
      itemBoostPercent = self:_typeBoostOf(mon, selected),
    }, roll)
    if gate then
      mon.confusion = int(gate.turnsRemaining, 0)
      -- CheckTurn's `dec [hl]` on wPlayerConfuseCount: what this field
      -- position's count now holds (`_berserkGene` inherits it).
      fighter.confuseCount = mon.confusion
      if gate.snappedOut then
        local text = nameOf(mon) .. "'s\nconfused no more!"
        self:_say(text)
        self:_emit("status", {
          slot = fighter.slot, side = fighter.side, confused = 0, text = text,
        })
      elseif gate.selfHit then
        -- HitConfusion (`_hitConfusion`): the line, the clip, the damage.
        self:_hitConfusion(fighter, mon, gate.selfDamage)
        return false
      end
      if not gate.canMove then return false end
    end
  end

  -- CheckTurn's `.not_confused` (effect_commands.asm:280-300): a monster in
  -- love (ATTRACT, Effects.lua) -- "<USER> is in love with <TARGET>!", the
  -- monster it fell for, both names marked (K17) -- plays ANIM_IN_LOVE on its
  -- own seat (K20), draws a byte, and from `50 percent + 1` up "<USER>'s
  -- infatuation kept it from attacking!" and CantMove.
  if mon.inLove then
    local from = mon.inLove.fromSlot and self:_fighterAtSlot(mon.inLove.fromSlot)
    local beloved = from and activeMon(from)
    self:_say(nameOf(mon) .. "\nis in love with\n"
      .. (beloved and nameOf(beloved) or "its foe") .. "!")
    if not mon.invulnerable then self:_statusAnim(fighter, "IN_LOVE_ANIM") end
    if self.rng:byte() >= M.LOVE_MOVES_BELOW then
      self:_say(nameOf(mon) .. "'s\ninfatuation kept\nit from attacking!")
      return false
    end
  end

  -- MoveDisabled: Struggle is no slot, so it is never the disabled move.
  local choice = fighter.choice
  if selected ~= STRUGGLE and choice and mon.disable and mon.disable.turns > 0
     and mon.disable.moveIndex == choice.move then
    self:_say(nameOf(mon) .. "'s\n" .. moveLabel(mon.moves[choice.move]) .. " is\nDISABLED!")
    return false
  end

  if mon.status == "paralysis" then
    if not self:_statusGate(fighter, mon) then return false end
  end

  return true
end

-- A status or a confusion this move's effect just put on `targetMon`, and
-- the held item the cart asks about it straight away: UseHeldStatusHealingItem
-- at the end of every status-inflicting command (SleepTarget, PoisonTarget,
-- Poison, BurnTarget, FreezeTarget, ParalyzeTarget, Paralyze) and
-- UseConfusionHealingItem at the end of FinishConfusingTarget.  `before` is
-- what the target carried going in.  A confusion that lands also becomes this
-- field position's confuse count (BattleCommand_Confuse writes
-- wEnemyConfuseCount / wPlayerConfuseCount).
function Battle:_afterInfliction(targetFighter, targetMon, before)
  if not (targetFighter and targetMon) or targetMon.hp <= 0 then return end
  if targetMon.status and not before.status then
    self:_statusBerry(targetFighter, targetMon)
  end
  if targetMon.confusion > 0 and before.confusion == 0 then
    targetFighter.confuseCount = targetMon.confusion
    self:_confusionBerry(targetFighter, targetMon)
  end
end

-- Every monster on the field, in field order (Haze's reach).
function Battle:_fieldMons()
  local out = {}
  for _, fighter in ipairs(self.fighters) do
    local mon = activeMon(fighter)
    if mon then out[#out + 1] = mon end
  end
  return out
end

-- Whether a move's matchup against `defender` is 0 -- `stab`'s wTypeModifier,
-- which BattleCommand_Poison and _Paralyze read.  Struggle is typeless.
function Battle:_immuneTo(move, defender)
  if move == STRUGGLE then return false end
  for _, pct in ipairs(self:_typePercents(move.type, defender)) do
    if pct <= 0 then return true end
  end
  return false
end

-- `move` is the sheet move in use: its id is MinimizeDropSub's `cp MINIMIZE`
-- (and REST's `cp REST`).  `missed` is the script's wAttackMissed, for the
-- commands that read it (Effects.READS_MISS).  Returns Effects.applyPrimary's
-- result.
function Battle:_applyPrimary(fighter, mon, targetFighter, targetMon, moveIndex, effectId,
                              move, missed)
  local before = { status = targetMon.status, confusion = targetMon.confusion }
  local result = Effects.applyPrimary({
    effectId = effectId,
    rng = self.rng,
    userMon = mon,
    targetMon = targetMon,
    userFighter = fighter,
    targetFighter = targetFighter,
    moveIndex = moveIndex,
    statusToWire = M.STATUS_TO_WIRE,
    userScreens = self.screens[fighter.side],
    computerMover = isComputerSeat(self.mode, fighter),
    moveKey = Effects.moveKey(move),
    moveImmune = self:_immuneTo(move, targetMon),
    poisonType = self.poisonType,
    grassType = self.grassType,
    fieldMons = self:_fieldMons(),
    missed = missed == true,
    ghostType = self.ghostType,
    targetSafeguard = self:_safeguarded(targetFighter),
  })
  if result.nothing then self:_say("But nothing\nhappened.") end
  -- RaiseStat / StatDown's failures set wAttackMissed (`lastAttackMissed`).
  if result.missed then self.lastAttackMissed = true end
  self:_sayLines(result)
  for _, entry in ipairs(result.events or {}) do
    self:_emit(entry.kind, entry.fields)
  end
  for _, heal in ipairs(result.heals or {}) do
    self:_heal(fighter, mon, heal.amount)
  end
  for _, cost in ipairs(result.costs or {}) do
    self:_damage(fighter, mon, cost.amount, nil)
  end
  for _, hit in ipairs(result.directDamage or {}) do
    self:_emit("damage", {
      slot = fighter.slot, side = fighter.side,
      amount = hit.amount, hp = mon.hp,
    })
  end
  -- SubtractHPFromUser (BELLY DRUM, CURSE's GHOST arm): straight off the HP,
  -- past the user's own substitute -- a CURSE can faint its user.
  if result.selfDamage then self:_damage(fighter, mon, result.selfDamage, nil, true) end
  self:_sayLines(result, "trailing")
  if result.movesChanged then self:_emitMoves(fighter, mon) end
  -- SPITE's PP off the target's slot: its party list (`mon` for a client to
  -- write home) unless it is transformed, whose copies are the overlay.
  if result.targetMovesChanged then
    local index = not targetMon.transformed and self:_partyIndex(targetFighter, targetMon) or nil
    self:_emitMoves(targetFighter, targetMon, index)
  end
  self:_afterInfliction(targetFighter, targetMon, before)
  return result
end

-- A primary stat-down move whose `checkhit` missed -- its accuracy byte, or a
-- target out of reach in the sky or underground (`.FlyDigMoves`) -- still
-- runs its `attackdown`: the status scripts (AttackDown and the rest, data/
-- moves/effects.asm) have no `failuretext` between the two, and checkhit only
-- sets wAttackMissed, which BattleCommand_StatDown reads at `.DidntMiss`,
-- after its `.ComputerMiss` byte.  So the computer draws that byte for a
-- missed stat-down move too, unless Mist or a stage at -6 stopped the routine
-- first (Effects.statDownGate).  Its verdict changes nothing -- the move has
-- failed either way -- and the line stays the one the caller said.  A *DownHit
-- that misses never gets here: its `failuretext` ends the script first.
--
-- Returns the line StatDownFailText ends the move on (Effects.statDownMissLine:
-- Mist's, the -6 floor's, or "But it failed!") for a primary stat-down move,
-- nil for any other.  The target's lock-on is read as `.ComputerMiss` reads
-- the player's SUBSTATUS_LOCK_ON: still set only when the check stopped
-- before `.LockOn`.
function Battle:_statDownAfterMiss(fighter, defender, effectId)
  local stat = Effects.primaryStatDown(effectId)
  if not stat then return nil end
  local line = Effects.statDownMissLine(defender, stat)
  if isComputerSeat(self.mode, fighter) then
    Effects.statDownGate(self.rng, defender, stat, true, effectId, defender.lockOn == true)
  end
  return line
end

-- The secondary effect of a damaging move whose `effectchance` byte has
-- already been drawn (`hit`, see `_useMove`).  `move` is the sheet move that
-- landed: its type goes to Effects.applySide with the two named types
-- (CheckIfTargetIsPoisonType's POISON, CheckMoveTypeMatchesTarget's NORMAL
-- exemption) and whether the move is the computer's -- BattleCommand_StatDown
-- draws its extra miss on the enemy's turn outside a link battle, the seat
-- isComputerSeat names -- and its chance, for the bytes the effect draws
-- itself (TRI ATTACK's `tristatuschance`, DEFENSE_DOWN_HIT's second
-- `effectchance`).  The user's seat badges go too: RaiseStat's 999 test reads
-- the battle stat they boost.
function Battle:_applySide(fighter, mon, targetFighter, targetMon, effectId, hit, move, toxic)
  local before = { status = targetMon.status, confusion = targetMon.confusion }
  local result = Effects.applySide({
    effectId = effectId,
    hit = hit == true,
    rng = self.rng,
    userMon = mon,
    targetMon = targetMon,
    userFighter = fighter,
    targetFighter = targetFighter,
    statusToWire = M.STATUS_TO_WIRE,
    moveType = move and move.type,
    poisonType = self.poisonType,
    toxic = toxic == true,
    normalType = self.normalType,
    computerMover = isComputerSeat(self.mode, fighter),
    chance = move and move.chance,
    userBadges = fighter.badges,
    targetSafeguard = self:_safeguarded(targetFighter),
    sunny = self:_weatherKind() == "sun",
    targetWentFirst = self:_wentFirst(targetFighter, fighter),
  })
  -- A secondary StatDown / RaiseStat that failed sets wAttackMissed.
  if result.missed then self.lastAttackMissed = true end
  self:_sayLines(result)
  for _, entry in ipairs(result.events or {}) do
    self:_emit(entry.kind, entry.fields)
  end
  self:_afterInfliction(targetFighter, targetMon, before)
  -- BattleCommand_FreezeTarget's tail, once UseHeldStatusHealingItem left the
  -- freeze standing (`ret nz` on a cure): OpponentCantMove -- the frozen
  -- monster's own gate does the same when its slot comes -- EndRechargeOpp,
  -- and wEnemyJustGotFrozen, which keeps this turn's HandleDefrost off it.
  if targetMon.hp > 0 and targetMon.status == "freeze" and before.status ~= "freeze" then
    targetMon.mustRecharge = false
    targetMon.justFrozen = true
  end
  return result.proc == true
end

-- SafeCheckSafeguard / BattleCommand_CheckSafeguard: whether the side a seat
-- sits on has SAFEGUARD up.
function Battle:_safeguarded(fighter)
  local screens = fighter and self.screens[fighter.side]
  return screens ~= nil and int(screens.safeguard, 0) > 0
end

function Battle:_markLastMove(mon, moveIndex)
  if moveIndex and moveIndex >= 1 then mon.lastMoveIndex = moveIndex end
end

-- BattleCommand_Selfdestruct (move_effects/selfdestruct.asm, pokegold the
-- same), EXPLOSION's and SELFDESTRUCT's `selfdestruct` right after `checkhit`
-- -- so on a miss, a matchup of 0 and a hit alike, before `failuretext` and
-- `applydamage`: the user's HP word is written 0 straight (no substitute is
-- asked: the doll is only lowered for the clip) and the HUDs redrawn, and the
-- OPPONENT's SUBSTATUS_DESTINY_BOND is reset -- the hit that follows never
-- settles a bond.  The user stands at 0 HP through the rest of the script
-- (K19) and faints at the check after the turn, its target first when the
-- hit took that one down too (HandleEnemyMonFaint's `call z,
-- FaintYourPokemon`).  The same write zeroes the status byte ahead of the HP
-- word (`ld a, BATTLE_VARS_STATUS / call GetBattleVarAddr / xor a / ld [hli],
-- a / inc hl / ld [hli], a / ld [hl], a`) -- no stat rebuild -- and the
-- user's SUBSTATUS_LEECH_SEED goes (`res SUBSTATUS_LEECH_SEED`).  The HUD
-- redraw that follows shows the status gone: a `status` event with no token
-- (a cure), no line.
function Battle:_selfdestruct(fighter, mon, defender)
  if defender then defender.destinyBond = nil end
  local had = mon.status ~= nil
  -- SUBSTATUS_TOXIC is not the status byte: a badly poisoned user keeps the
  -- bit with no status (`toxicLatent`).
  if mon.status == "toxic" then mon.toxicLatent = true end
  mon.status = nil
  mon.statusTurns = 0
  mon.leechSeed = nil
  if had then
    self:_emit("status", { slot = fighter.slot, side = fighter.side, text = mon.species })
  end
  if mon.hp > 0 then self:_damage(fighter, mon, mon.hp, nil, true) end
end

function Battle:_concedeRun(fighter)
  self:_emit("run", { slot = fighter.slot, side = fighter.side, text = fighter.name })
  if fighter.side == "a" then
    self:_finish("win", self:_sidePlayers("b"), self:_sidePlayers("a"), "run")
  else
    self:_finish("win", self:_sidePlayers("a"), self:_sidePlayers("b"), "run")
  end
end

-- usedmovetext (engine/battle/used_move_text.asm, UsedMoveText): the move an
-- action is now using becomes its user's BATTLE_VARS_LAST_MOVE and
-- LAST_COUNTER_MOVE -- what a foe's MIRROR MOVE copies -- unless
-- CheckUserIsCharging: a move METRONOME, MIRROR MOVE or SLEEP TALK called runs
-- its own script's `usedmovetext` with ResetTurn's wPlayerCharging /
-- wEnemyCharging at 1 (`userCharging`, `_callMove`), which writes nothing --
-- so after the call both stay the 0 the caller's ClearLastMove left, and a
-- foe's MIRROR MOVE, DISABLE, ENCORE, MIMIC, SKETCH, SPITE, COUNTER, MIRROR
-- COAT or CONVERSION2 finds no move.  The flag outlives the turn through a
-- lock-in the call began (`_resetRageFor`).  BattleCommand_Charge writes the
-- pair behind the same check.  Struggle is kept as the STRUGGLE sentinel
-- itself, so a copy of it is still typeless and still recoils.  Cleared by
-- ClearLastMove (MIRROR MOVE, METRONOME, SLEEP TALK, SKETCH, TRANSFORM, MIMIC),
-- `.EndDisobedience` (`_disobeyed`), and every send-out (NewBattleMonStatus /
-- NewEnemyMonStatus clear both sides': `_resolveSwitches`, `_faint`).
-- `lastMoveIndex` stays the slot DISABLE and MIMIC read.
function Battle:_recordLastMove(mon, move)
  if type(move) == "table" and move.unclobbered then move = move.unclobbered end
  if move == STRUGGLE then
    mon.lastCounterMove = STRUGGLE
  else
    mon.lastCounterMove = copyMove(move)
  end
  -- BATTLE_VARS_LAST_MOVE, written beside it (wave 4): ENCORE's, which a
  -- foe's send-out leaves alone (NewBattleMonStatus clears both sides'
  -- counter moves but only its own side's LAST_MOVE).
  mon.lastMove = mon.lastCounterMove
end

-- UsedMoveText (engine/battle/used_move_text.asm): _ActorNameText's
-- "<USER>", _UsedMove1Text's `line` "used ", then -- after a disobeyed choice
-- -- _UsedInsteadText's "instead," and its `cont`, and the move.  On the
-- player's turn it first runs UpdateUsedMoves with wPlayerMoveStruct +
-- MOVE_ANIM -- wPlayerUsedMoves, the moves AIChooseMove and
-- AI_SwitchOrTryItem read off the player's monster (AiSwitch.recordUsedMove:
-- appended unless there, the oldest dropped when four are; a METRONOME and the
-- move it calls each print one, Struggle too).  "The player" is a person's
-- seat (`isPlayerSeat`); the computer's turn records nothing.
function Battle:_usedLine(fighter, mon, move, disobeyed)
  if isPlayerSeat(self.mode, fighter) then
    AiSwitch.recordUsedMove(mon, (type(move) == "table" and move.unclobbered) or move)
  end
  self:_say(nameOf(mon) .. (disobeyed and "\nused instead,\n" or "\nused ") .. moveLabel(move) .. "!")
end

-- CheckUserMove: whether the user already knows a move, by id.
local function knowsMove(mon, move)
  local key = Effects.moveKey(move)
  for i = 1, #mon.moves do
    if Effects.moveKey(mon.moves[i]) == key then return true end
  end
  return false
end

-- The move a lock-in resolves to (CheckPlayerLockedIn's `.quit`): a charge
-- being released (SUBSTATUS_CHARGED) and a rampage going on
-- (SUBSTATUS_RAMPAGE) re-use the move that started them -- wCurPlayerMove never
-- left it, and when METRONOME or MIRROR MOVE called that move it is the
-- called one (BattleCommand_Metronome / MirrorMove write it into
-- BATTLE_VARS_MOVE), which the record keeps as `move` -- and never Struggle,
-- whatever PP is left: the menu that would offer Struggle is never opened.
-- nil when the seat is not locked in.
function Battle:_lockedMove(fighter, mon)
  -- A Bide's storing and release turns use BIDE (wCurPlayerMove never left
  -- it): the record a METRONOME / MIRROR MOVE called keeps it as `move`, and
  -- the slot's own Bide is that slot -- never Struggle, whatever PP is left.
  local choice = fighter.choice
  if mon.bide and choice and (choice.bideRelease or choice.bideStore) then
    return mon.bide.move or mon.moves[mon.bide.moveIndex]
  end
  local charge = mon.charging
  if charge and Effects.isCharge(charge.effect) then
    return charge.move or mon.moves[charge.moveIndex]
  end
  local rampage = mon.thrashing
  if rampage and rampage.turns > 0 then
    return rampage.move or mon.moves[rampage.moveIndex]
  end
  -- ROLLOUT's next roll (SUBSTATUS_ROLLOUT), the move that started it.
  local roll = mon.rollout
  if roll and roll.active then
    return roll.move or mon.moves[roll.moveIndex]
  end
  return nil
end

-- CantMove (pokecrystal engine/battle/effect_commands.asm:333-357), run by
-- every CheckTurn stop -- asleep, frozen, flinched, a confusion self-hit, the
-- disabled move, full paralysis: SUBSTATUS_BIDE, _RAMPAGE and _CHARGED are
-- cleared, and a FLY / DIG user comes back down.  The Bide, the rampage and
-- the charge are over, and the next turn asks for a move.
--
-- Gold's CantMove also clears SUBSTATUS_ROLLOUT and the FURY CUTTER count
-- (`res SUBSTATUS_ROLLOUT`, ResetFuryCutterCount), and the EndTurn that
-- follows every stop is ResetDamage (wCurDamage, `curDamage`).
function Battle:_cantMove(mon)
  mon.bide = nil
  mon.thrashing = nil
  if mon.charging and Effects.isCharge(mon.charging.effect) then
    mon.charging = nil
    mon.invulnerable = false
  end
  if mon.rollout then mon.rollout.active = false end
  mon.furyCutter = 0
  self.curDamage = 0
end

-- The move a vanished monster is charging, upper-cased: "FLY" or "DIG" is
-- SUBSTATUS_FLYING / _UNDERGROUND (BattleCommand_Charge sets them by move id),
-- and the key CheckHit's `.FlyDigMoves` exceptions are listed under.  nil
-- when it is on the field.
function Battle:_vanishedInto(mon)
  if not mon.invulnerable or not mon.charging then return nil end
  local charge = mon.charging
  local id = charge.moveId
  if not id and charge.move then id = charge.move.id end
  if not id then
    local slot = mon.moves and mon.moves[charge.moveIndex]
    id = slot and slot.id or nil
  end
  return Effects.moveKey(id)
end

-- Whether this hit's doubling command fires (Effects.DOUBLE_VS_*): TWISTER /
-- GUST on a target in the sky, EARTHQUAKE on one underground, STOMP on one
-- whose MINIMIZE went up (wEnemyMinimized, Effects.applyPrimary).
function Battle:_doublesDamage(effectId, defender)
  if Effects.DOUBLE_VS_MINIMIZED[effectId] then return defender.minimized == true end
  if Effects.DOUBLE_VS_FLYING[effectId] then return self:_vanishedInto(defender) == "FLY" end
  if Effects.DOUBLE_VS_UNDERGROUND[effectId] then
    return self:_vanishedInto(defender) == "DIG"
  end
  return false
end

-- BattleCommand_EffectChance where the script has one right after `checkhit`
-- (Effects.drawsEffectChance): drawn hit or miss -- failuretext ends a missed
-- move only after it -- and skipped, with no byte, by a substitute standing
-- before the hit (CheckSubstituteOpp).  Returns whether wEffectFailed stayed
-- clear; a script without the command answers false and draws nothing.
function Battle:_effectChance(move, effectId, behindSub)
  if not Effects.drawsEffectChance(effectId, move) then return false end
  local landed = Effects.effectChance(self.rng, move.chance, behindSub) == true
  -- wEffectFailed (BattleCommand_EffectChance's `.failed`), which CheckTurn
  -- clears and AI_SwitchOrTryItem's X items read next turn.
  if not landed then self.lastEffectFailed = true end
  return landed
end

-- TrapTarget's line, by the trapping move's id (`.Traps`); a move the table
-- does not name gets FIRE SPIN's.
local function trapLine(move, user, target)
  local key = Effects.moveKey(move)
  if key == "BIND" then return nameOf(user) .. "\nused BIND on\n" .. nameOf(target) .. "!" end
  if key == "WRAP" then return nameOf(target) .. "\nwas WRAPPED by\n" .. nameOf(user) .. "!" end
  if key == "CLAMP" then return nameOf(target) .. "\nwas CLAMPED by\n" .. nameOf(user) .. "!" end
  return nameOf(target) .. "\nwas trapped!"
end

-- One pass of the damage commands up to `damagevariation`, in the scripts'
-- order -- the pass MultiHit, DoubleHit, PoisonMultiHit and TripleKick run
-- again for every hit (BattleCommand_EndLoop loops back to `critical`):
--
--   * `critical`: one byte -- none for a move of power 0 (Critical's `ret z`)
--     or a script with no `critical` (`opts.noCrit`: REVERSAL, FUTURE SIGHT's
--     use);
--   * the power commands: HiddenPowerDamage (the power and type the K7 DVs
--     give -- a sheet with no DVs keeps the move's own power and type, and a
--     ruleset that cannot name the type keeps the move's type),
--     BattleCommand_HappinessPower / FrustrationPower
--     (K14, BASE_HAPPINESS without one), BattleCommand_GetMagnitude (its byte
--     and "Magnitude N!"), ConstantDamage's REVERSAL row; `opts.power` wins;
--   * `damagestats` (the battle stats, the screen, CheckDamageStatsCritical,
--     the species items, TruncateHL_BC, Metal Powder) and `damagecalc`
--     (Damage.calc: Explosion's halved defense, the type-boost item, the
--     crit's x2, the 997 + 2); a power of 0 computes nothing and leaves 0;
--   * TRIPLE KICK's kick multiplier (`opts.kicks`, before `stab`);
--   * `stab` (Damage.stab: the weather -- Effects.weatherTenths -- the badge
--     type boost, STAB and the matchup), none for Struggle and none for the
--     scripts without it (`opts.noStab`: FUTURE SIGHT, BEAT UP);
--   * RAGE's multiplier.
--
-- The roll is the caller's (`_vary`), where the script puts
-- `damagevariation`.  Returns { damage, crit, percents, immune, moveType }.
function Battle:_hitDamage(fighter, mon, target, defender, move, effectId, struggling, opts)
  opts = opts or {}
  local power = max(0, int(move.power, 0))
  local isCrit = false
  if not opts.noCrit then isCrit = self:_critical(mon, move) end

  local moveType = move.type
  local typeName = self:_typeIdOf(move.type)
  if effectId == Effects.HIDDEN_POWER then
    local hpPower, hpType = Effects.hiddenPower(mon.dvs)
    if hpPower then power = hpPower end
    local index = hpType and typeIndexOf(self.typeIds, hpType) or nil
    if index ~= nil then moveType, typeName = index, hpType end
  elseif effectId == Effects.RETURN then
    power = Effects.happinessPower(mon.happiness)
  elseif effectId == Effects.FRUSTRATION then
    power = Effects.frustrationPower(mon.happiness)
  elseif effectId == Effects.MAGNITUDE then
    local magnitude
    power, magnitude = Effects.magnitude(self.rng:byte())
    self:_say("Magnitude " .. magnitude .. "!")
  elseif effectId == Effects.REVERSAL then
    power = Effects.reversalPower(mon.hp, mon.maxHp)
  end
  if opts.power ~= nil then power = opts.power end

  -- Struggle skips BattleCommand_Stab's matchup loop with the rest of it, so
  -- it is neutral against everything, a Ghost included; so are the scripts
  -- with no `stab`.
  local noStab = struggling or opts.noStab
  local percents = noStab and { 100 } or self:_typePercents(moveType, defender)
  local out = { damage = 0, crit = isCrit, percents = percents, moveType = moveType }
  local attack, defense = self:_damageStats(fighter, mon, target, defender, moveType, effectId, isCrit)

  -- DamageCalc's type-boost item scan, ahead of the crit x2: the attacker's
  -- HELD_<TYPE>_BOOST against the move's type -- NORMAL for Struggle, whose
  -- row still says so, so a Pink / Polkadot Bow counts; HIDDEN POWER's own.
  local boostType = struggling and STRUGGLE.typeId or typeName
  local d = Damage.calc(mon.level, power, attack, defense, {
    crit = isCrit, itemBoostPercent = Items.typeBoostPercent(mon, boostType),
  }) or 0
  if opts.kicks then d = Damage.multiply(d, opts.kicks) end

  if not noStab then
    local immune
    d, immune = Damage.stab(d, {
      weatherTenths = Effects.weatherTenths(self:_weatherKind(), typeName, effectId),
      -- The attacker's own badges: a foe seat holds none (BADGE_SIDE), so
      -- this is the cart's "player's turn only" without asking whose turn.
      badgeTypeBoost = Effects.badgeTypeBoost(typeName, fighter.badges),
      stab = hasType(mon, moveType),
      typeEffect = percents,
    })
    if immune then out.immune = true; return out end
  end
  -- BattleCommand_RageDamage, Rage's own `ragedamage`: the user's rage
  -- counter (`_buildRage`) multiplies the damage, after STAB and before the
  -- variation.
  if Effects.isRage(effectId) and mon.rageCounter > 0 then
    d = min(Damage.WORD_MAX, d * (mon.rageCounter + 1))
  end
  out.damage = d
  return out
end

-- BattleCommand_Critical (effect_commands.asm:1120-1212): nothing for a move
-- of power 0 (`and a / ret z`), otherwise one byte against the ladder -- Gen
-- 2's (not Gen 1's base-Speed threshold), with the attacker's item: Scope Lens
-- (HELD_CRITICAL_UP) adds a level, and Chansey's Lucky Punch / Farfetch'd's
-- Stick -- by item ID, on the battle species -- set it to 2 outright
-- (Crit.level).
function Battle:_critical(mon, move)
  if max(0, int(move.power, 0)) <= 0 then return false end
  local critLevel = Crit.level({
    focusEnergy = mon.focusEnergy,
    highCritMove = move.highCrit == true,
    scopeLens = Items.holds(mon, Items.CRITICAL_UP),
    speciesItemBonus = Items.critSpeciesItem(self:_battleSpecies(mon), mon.heldItem),
  })
  -- `.Tally`: one BattleRandom byte against the level's CriticalHitChances
  -- row (`cp [hl] / ret nc`) -- the byte domain since wave 4 (Crit.lua).
  return (select(1, Crit.check(critLevel, self.rng:byte())))
end

-- BattleCommand_DamageStats for a move of chart type `moveType`: the attack
-- and defense registers DamageCalc multiplies (b and c).
function Battle:_damageStats(fighter, mon, target, defender, moveType, effectId, isCrit)
  local isSpecial = Effects.isSpecialType(moveType, self.specialTypes)
  local atkKey = isSpecial and "spa" or "atk"
  local defKey = isSpecial and "spd" or "def"

  -- PlayerAttackDamage / EnemyAttackDamage (pokecrystal engine/battle/
  -- effect_commands.asm:2532-2612, 2777-2855), in the cart's order.
  --
  -- 1. The defender's battle stat (stage, its seat's badge), doubled when
  --    its SIDE has the screen up -- Reflect for a physical hit, Light
  --    Screen for a special one -- as a 16-bit value, before any fold.
  local defense = self:_battleStat(target, defender, defKey)
  if self:_screenUp(target.side, isSpecial) then defense = defense * 2 end
  -- 2. The attacker's battle stat: stage, its seat's badge, burn.
  local attack = self:_battleStat(fighter, mon, atkKey)
  -- 3. CheckDamageStatsCritical (:2660-2700): a crit keeps the pair above
  --    only when the defender's stage is strictly LOWER than the
  --    attacker's; otherwise it reads the unmodified stats -- no stage, no
  --    badge, no burn and no screen.
  if isCrit and not (Effects.clampStage(defender.stages[defKey])
                     < Effects.clampStage(mon.stages[atkKey])) then
    attack = max(1, int(mon.stats[atkKey], 1))
    defense = max(1, int(defender.stats[defKey], 1))
  end
  -- 4. ThickClubBoost (physical) / LightBallBoost (special) double the
  --    attack here, still 16-bit, which is why they can wrap past 1024 when
  --    the fold below makes one pass (Items.speciesAttack).
  attack = Items.speciesAttack(mon, isSpecial, attack)
  -- 5. TruncateHL_BC: both folded into a byte -- one pass in a link battle
  --    and on Gold / Silver, a loop on Crystal otherwise (K6).
  attack, defense = Damage.truncateStats(attack, defense, self:_onePassTruncate())
  -- 6. DittoMetalPowder on the folded pair (Items.metalPowder), and then
  --    BattleCommand_DamageCalc halves the defense for Explosion /
  --    Self-Destruct, at least 1 (:2904-2913).
  attack, defense = Items.metalPowder(defender, attack, defense)
  if Effects.isExplode(effectId) then
    defense = max(1, floor(defense / 2))
  end
  return attack, defense
end

-- BattleCommand_DamageVariation where the script puts it: one roll, drawn
-- only when the damage is 2 or more (`cp 2 / ret c`).
function Battle:_vary(damage)
  if not Damage.varies(damage) then return max(0, int(damage, 0)) end
  return Damage.applyRoll(damage, self.rng:damageRoll())
end

-- BattleCommand_CheckHit (pokecrystal engine/battle/effect_commands.asm:
-- 1553-1850, pokegold the same), in the cart's order:
--
--   1. `.DreamEater`: DREAM EATER against a target that is not asleep misses.
--   2. `.Protect`: a target under PROTECT / DETECT -- "<TARGET>'s PROTECTING
--      itself!" -- misses (`protected`).
--   3. `.DrainSub`: a draining move (LEECH LIFE's LEECH_HIT, DREAM EATER)
--      against a substitute misses.
--   4. `.LockOn`: the target's SUBSTATUS_LOCK_ON (LOCK-ON / MIND READER) is
--      read and cleared; while it held, the move hits -- unless the target is
--      in the sky and the move is EARTHQUAKE, FISSURE or MAGNITUDE, which go
--      on to `.FlyDigMoves` and miss (docs/bugs_and_glitches.md, "Lock-On and
--      Mind Reader don't always bypass Fly and Dig").  Only a script that
--      runs `checkhit` gets here (Effects.NO_CHECKHIT never calls it).
--   5. `.FlyDigMoves`: a target in the sky or underground that the move
--      cannot reach -- "vanished", no accuracy draw.
--   6. `.ThunderRain`: THUNDER in the rain hits.
--   7. `.XAccuracy` and EFFECT_ALWAYS_HIT (SWIFT) hit.
--   8. Accuracy.lua's byte domain: the move's accuracy byte -- or the one
--      BattleCommand_OHKO raised (`ohkoByte`), or THUNDER's `50 percent + 1`
--      under the sun (BattleCommand_ThunderAccuracy, ahead of `checkhit`) --
--      through `.StatModifiers` (FORESIGHT's `identified` target included)
--      and `.BrightPowder`; a byte of 255 hits with nothing drawn, any other
--      draws one BattleRandom byte (R2b's finding (a): no percent roll).
--
-- Returns "hit", "miss", "vanished" or "protected".
-- CheckHit's verdict, and its `.Miss`'s wAttackMissed (`lastAttackMissed`,
-- which CheckTurn clears and AI_SwitchOrTryItem's X items read next turn).
function Battle:_checkHit(mon, defender, move, effectId, ohkoByte)
  local verdict = self:_hitVerdict(mon, defender, move, effectId, ohkoByte)
  if verdict ~= "hit" then self.lastAttackMissed = true end
  return verdict
end

function Battle:_hitVerdict(mon, defender, move, effectId, ohkoByte)
  if effectId == Effects.idOf("DREAM_EATER_EFFECT") and defender.status ~= "sleep" then
    return "miss"
  end
  if defender.protect then
    self:_say(nameOf(defender) .. "'s\nPROTECTING itself!")
    return "protected"
  end
  if Effects.isDrain(effectId) and int(defender.substitute, 0) > 0 then return "miss" end

  if defender.lockOn then
    defender.lockOn = nil
    if not (self:_vanishedInto(defender) == "FLY"
            and Effects.LOCK_ON_SKY_MISS[Effects.moveKey(move)] == true) then
      return "hit"
    end
  end

  if defender.invulnerable
     and not Effects.hitsInvulnerable(self:_vanishedInto(defender), move) then
    return "vanished"
  end

  local weather = self:_weatherKind()
  if effectId == Effects.THUNDER and weather == "rain" then return "hit" end
  if mon.xAccuracy == true or effectId == Effects.idOf("SWIFT_EFFECT") then return "hit" end

  local base = ohkoByte
  if base == nil then
    if effectId == Effects.THUNDER and weather == "sun" then
      base = Accuracy.THUNDER_SUN_BYTE
    else
      base = Accuracy.moveByte(move.accuracy)
    end
  end
  local powderEffect, powderParam = Items.effect(defender)
  local stages = type(mon.stages) == "table" and mon.stages or {}
  local byte = Accuracy.finalByte(base, {
    accuracyStage = stages.acc,
    evasionStage = defender.stages.eva,
    brightPowder = (powderEffect == Items.BRIGHTPOWDER) and powderParam or nil,
    identified = defender.identified == true,
  })
  if not Accuracy.draws(byte) then return "hit" end
  return Accuracy.hitByte(byte, self.rng:byte()) and "hit" or "miss"
end

-- BattleCommand_SleepTalk (move_effects/sleep_talk.asm, pokegold the same)
-- after its ClearLastMove: it fails on a user that is not asleep, on one whose
-- second move slot is empty, and on one with no move it may call
-- (`.check_has_usable_move`, the slots in order to the first empty one);
-- otherwise BattleRandom & 3 picks a slot, drawn again while it is empty,
-- SLEEP TALK itself (BATTLE_VARS_MOVE_ANIM, by id), the disabled move
-- (wDisabledMove, by id) or a two-turn move (`.check_two_turn_move`:
-- SKULL BASH, RAZOR WIND, SKY ATTACK, SOLARBEAM, FLY / DIG, BIDE --
-- Effects.SLEEP_TALK_EXCLUDED).  PP is never asked: a slot with none is
-- called all the same.  The battle moves are read -- a transformed user's
-- copies.  Returns the move, or nil when it fails.
function Battle:_sleepTalkPick(mon, using)
  if mon.status ~= "sleep" then return nil end
  local moves = mon.moves
  if not moves[2] then return nil end
  local disabledKey = nil
  if mon.disable and mon.disable.turns > 0 and moves[mon.disable.moveIndex] then
    disabledKey = Effects.moveKey(moves[mon.disable.moveIndex])
  end
  local usingKey = Effects.moveKey(using)
  local function callable(m)
    local key = Effects.moveKey(m)
    if key == usingKey or key == disabledKey then return false end
    return not Effects.SLEEP_TALK_EXCLUDED[int(m.effect, 0)]
  end
  local usable = false
  for i = 1, min(4, #moves) do
    if callable(moves[i]) then usable = true; break end
  end
  if not usable then return nil end
  for _ = 1, M.REDRAW_LIMIT do
    local m = moves[(self.rng:byte() % 4) + 1]
    if m and callable(m) then return m end
  end
  return nil
end

-- A move a type in the player's move struct was written over (`structType`,
-- FindMonInOTPartyToSwitchIntoBattle's IsThePlayerMonTypesEffectiveAgainst-
-- OTMon): the row with that type, used for the damage and matchup steps; the
-- row itself (`unclobbered`) is what LAST_MOVE / LAST_COUNTER_MOVE and
-- wPlayerUsedMoves keep -- they hold a move id, whose row a reader reloads.
local function withType(move, structType)
  local copy = {}
  for key, value in pairs(move) do copy[key] = value end
  copy.type = structType
  copy.typeId = nil
  copy.unclobbered = move
  return copy
end

-- `method` run for a seat on its own type rules when it has some (`typeRules`:
-- a mod's type fights as its owner's copy says).
function Battle:_onOwnTypes(method, fighter, ...)
  local own = fighter.typeRules
  if not own then return self[method](self, fighter, ...) end
  local chart, special = self.chart, self.specialTypes
  self.chart, self.specialTypes = own.chart, own.specialTypes
  local result = self[method](self, fighter, ...)
  self.chart, self.specialTypes = chart, special
  return result
end

-- One use of a move, its clip filed as the use's own (`useAnim`, K22: see
-- `_noAnim`): a move it calls (METRONOME, MIRROR MOVE, SLEEP TALK, a
-- disobedience's "used instead") is a use of its own, with its own clip,
-- and the caller's comes back when it returns.
function Battle:_useMove(fighter, mon, opts)
  local outer = self.useAnim
  self.useAnim = nil
  self:_onOwnTypes("_useMoveBody", fighter, mon, opts)
  self.useAnim = outer
end

-- wBattleAnimParam as BattleCommand_MoveAnimNoSub plays hit `hit` (1, 2, ...)
-- of a looping move's clip -- contract K22's `amount`, the variant the clip
-- draws (BattleAnim_DoubleSlap / CometPunch / DoubleKick / FurySwipes:
-- `anim_if_param_equal $1, .alternate`; BattleAnim_TripleKick: $1 and $2).
-- BattleCommand_CheckTurn zeroes it; `lowersub` sets 1 when it lowers the
-- user's SUBSTITUTE (`.charge_turn`'s `inc a / ld [wBattleAnimParam], a`, the
-- battle scene on) -- but not for a called move (`CheckUserIsCharging / ret
-- nz`; METRONOME / MIRROR MOVE / SLEEP TALK put the 0 back around their own
-- LowerSub, and ResetTurn's DoMove runs no CheckTurn); then `.alternate_anim`
-- flips its low bit (`and 1 / xor 1`) before every MULTI_HIT, DOUBLE_HIT and
-- POISON_MULTI_HIT clip, and TRIPLE KICK's `kickcounter` adds one after every
-- kick (`.triplekick` leaves it).  Every other move's MoveAnimNoSub zeroes it
-- (`xor a`).  nil for 0.  (CONVERSION flips it too; BattleAnim_Conversion
-- never reads it.)
function Battle:_hitAnimParam(fighter, mon, effectId, hit)
  local param = (mon.substitute and mon.substitute > 0 and not fighter.userCharging) and 1 or 0
  if effectId == Effects.TRIPLE_KICK then
    param = param + hit - 1
  elseif Effects.isMultihit(effectId) then
    for _ = 1, hit do param = (param % 2 == 1) and 0 or 1 end
  else
    param = 0
  end
  if param == 0 then return nil end
  return param
end

-- BattleCommand_TripleKick (move_effects/triple_kick.asm, pokegold the same):
-- wCurDamage added to itself wBattleAnimParam times (`ld b, a / inc b`, the
-- word pinned at $ffff on a carry: Damage.multiply) -- the parameter
-- `kickcounter` raises after every kick, which `lowersub` started at 1 when
-- it lowered the user's own SUBSTITUTE (`_hitAnimParam`, the battle scene
-- on).  So kick `kick` deals x kick normally and x kick + 1 from behind the
-- user's substitute (x2 / x3 / x4) -- not for a called TRIPLE KICK, whose
-- `lowersub` returns at CheckUserIsCharging.
function Battle:_kickTimes(fighter, mon, kick)
  return (self:_hitAnimParam(fighter, mon, Effects.TRIPLE_KICK, kick) or 0) + 1
end

-- ResetTurn (engine/battle/effect_commands.asm): wPlayerCharging /
-- wEnemyCharging set to 1, wAlreadyDisobeyed 0, then DoMove for the move
-- METRONOME, MIRROR MOVE or SLEEP TALK loaded -- whose UsedMoveText, DoTurn,
-- CheckObedience and Charge read the flag (`userCharging`).
function Battle:_callMove(fighter, mon, opts)
  fighter.userCharging = true
  return self:_useMove(fighter, mon, opts)
end

function Battle:_useMoveBody(fighter, mon, opts)
  opts = opts or {}
  local choice = fighter.choice
  -- A move Metronome or Mirror Move called is not the turn's own move.  The
  -- gates already ran for the move that called it -- BattleCommand_Metronome
  -- ends in ResetTurn, which re-enters DoMove past CheckTurn -- and it is
  -- never Struggle, whatever PP the calling slot has left: Struggle is a
  -- move, not a state of the user's PP, so the call that spent the last PP
  -- takes no recoil.
  local called = opts.moveOverride ~= nil
  -- The move this action resolves to: a lock-in's (`_lockedMove`: a charge's
  -- release, a rampage's next turn, a Bide), else the synthetic STRUGGLE when
  -- the choice was Struggle (`choice.struggle`, decided as it was chosen:
  -- `noUsableMoves`) -- an empty sheet included -- else the chosen slot,
  -- whatever PP it has left by now (`.out_of_pp` below).
  local move = opts.moveOverride
  local locked = nil
  if not called then
    locked = self:_lockedMove(fighter, mon)
    if locked then
      move = locked
      -- ParsePlayerAction's `.locked_in` loads no move data: a type
      -- FindMonInOTPartyToSwitchIntoBattle left in the struct is this
      -- lock-in's (`_resetRageFor` kept it only for one).
      if mon.structType ~= nil then move = withType(locked, mon.structType) end
    elseif choice.struggle then
      move = STRUGGLE
    else
      move = mon.moves[choice.move]
    end
  end
  if not move then return end
  local struggling = move == STRUGGLE

  -- A move used in place of a disobeyed one runs no CheckTurn of its own: the
  -- cart calls DoMove for it from inside the check (`.UseInstead`).  A stop
  -- is CantMove's (`_cantMove`).  A Bide's storing turn runs CheckTurn too:
  -- DoTurn calls it for every move, BIDE included, so a storing Bide that a
  -- gate stops is over.
  local disobeyed = opts.disobeyed == true
  if not called and not disobeyed and not self:_runGates(fighter, mon, move) then
    self:_cantMove(mon)
    return
  end

  -- BattleCommand_StoreEnergy (move_effects/bide.asm), the first command of
  -- BIDE's script, ahead of `checkobedience` and `usedmovetext`: on a storing
  -- turn the line, and EndMoveEffect -- no obedience, no PP, no target.
  if choice.bideStore then
    self:_say(nameOf(mon) .. "\nis storing energy!")
    return
  end

  -- `checkobedience`, the first command of every move script, for the move
  -- the monster chose (`_obey`).  A move it uses instead is that move used
  -- in full -- its own PP, its own effect -- under "used instead,", and then
  -- the cart's `.EndDisobedience` forgets it as the last move.
  if not called and not disobeyed then
    local verdict = self:_obey(fighter, mon, move)
    if verdict == "stop" then return end
    if type(verdict) == "number" then
      local saved = fighter.choice
      fighter.choice = { action = "fight", move = verdict, target = saved.target }
      self:_useMove(fighter, mon, { disobeyed = true })
      fighter.choice = saved
      mon.lastMoveIndex = 0
      mon.lastCounterMove = nil
      -- `.EndDisobedience` clears LAST_MOVE too, and breaks an ENCORE (wave 4).
      mon.lastMove = nil
      mon.encore = nil
      return
    end
  end

  -- Resolved once, here, and used for the whole action: see `_retarget`.
  local target = self:_retarget(fighter, choice.target)
  local defender = target and activeMon(target)
  if not defender then
    self:_say(mon.species .. " has no target")
    return
  end
  -- The seat actually swung at.  Anything this action *records* for a later
  -- turn (a charge's aim, a Bide's aim) records this and not `choice.target`,
  -- so the release lands where the action went rather than on the seat that
  -- was already empty when it started.
  local targetSlot = target.slot

  local effectId = int(move.effect, 0)
  local releasing = mon.charging ~= nil and Effects.isCharge(mon.charging.effect)
  -- A rampage's next turn (SUBSTATUS_RAMPAGE): the locked move again, no PP
  -- (BattleCommand_DoTurn returns before .consume_pp under the rampage bit).
  local rampaging = locked ~= nil and not releasing and mon.thrashing ~= nil
  -- ROLLOUT's next roll: BattleCommand_CheckRollout skips past `doturn`, so
  -- no PP either.
  local rolling = locked ~= nil and not releasing and not rampaging
    and mon.rollout ~= nil and mon.rollout.active == true
  local mirrorCopy = opts.mirrorCopy == true

  -- BattleCommand_DoTurn's `.out_of_pp` (pokecrystal engine/battle/
  -- effect_commands.asm, `doturn`; pokegold the same): a slot chosen with PP
  -- that has none left when it is used -- a foe's SPITE took the last of it,
  -- or an ENCOREd move ran dry -- is not Struggle (that is the choice's,
  -- `choice.struggle`).  The move ends there (EndMoveEffect), no PP spent:
  -- after `usedmovetext` for most scripts, "But no PP is left for the move!"
  -- (NoPPLeftText); for the ones whose `doturn` comes before it -- the charge
  -- moves (RAZOR WIND, SKY ATTACK, SKULL BASH, SOLARBEAM, FLY / DIG), ROLLOUT,
  -- BIDE and the rampages -- "<USER> has no PP left for <MOVE>!"
  -- (HasNoPPLeftText) alone, and no LAST_MOVE written.  A called move (a
  -- METRONOME's, a MIRROR MOVE's, a SLEEP TALK's: ResetTurn's wPlayerCharging)
  -- and a lock-in's turn spend no PP and never get here.
  --
  -- BattleCommand_DoTurn's `.proceed` comes first: "If we've gotten this far,
  -- this counts as a turn" -- wPlayerTurnsTaken / wEnemyTurnsTaken + 1 (the
  -- AI's reading, AiMove / AiSwitch `turnsTaken`) for every move that reaches
  -- `doturn`: a charge's first turn, a rampage's first, the first ROLLOUT, a
  -- Bide's start, Struggle, an `.out_of_pp`.  Not a lock-in's later turns
  -- (CheckCharge / CheckRampage / CheckRollout / StoreEnergy skip past
  -- `doturn`) and not a called move (ResetTurn's wPlayerCharging: DoTurn's
  -- `CheckUserIsCharging / ret nz`); a disobedience's own move never reached
  -- it, the move used instead does.
  if not called and not releasing and not rampaging and not rolling
     and not choice.bideRelease then
    mon.turnsTaken = (int(mon.turnsTaken, 0) + 1) % 256
  end
  if not called and not struggling and move.pp <= 0 and not releasing and not rampaging
     and not rolling and not choice.bideRelease then
    if Effects.isCharge(effectId) or effectId == Effects.ROLLOUT
       or Effects.isBide(effectId) or Effects.isThrash(effectId) then
      self:_say(nameOf(mon) .. "\nhas no PP left for\n" .. moveLabel(move) .. "!")
    else
      -- No clip (K22): the script ends at `doturn`, before its `moveanim`.
      self:_usedLine(fighter, mon, move, false)
      self:_recordLastMove(mon, move)
      self:_say("But no PP is left\nfor the move!")
      self:_markLastMove(mon, choice.move)
    end
    return
  end

  -- BattleCommand_CheckRollout on a fresh ROLLOUT: wPlayerRolloutCount back
  -- to 0 (RolloutPower counts the rolls from there; a METRONOME- or MIRROR
  -- MOVE-called one keeps the called move for its next rolls).
  if effectId == Effects.ROLLOUT and not rolling then
    mon.rollout = {
      count = 0, active = false, moveIndex = choice.move,
      move = called and copyMove(move) or nil,
    }
  end

  if not struggling and move.pp > 0 and not releasing and not rampaging
     and not rolling and not choice.bideRelease then
    move.pp = move.pp - 1
    -- FIGHT reads the uploaded sheet. Publish whenever PP actually moved
    -- (Transform/Mimic already emit via movesChanged). Skip an override
    -- copy -- Metronome/Mirror already spent the real slot on the first call.
    -- A transformed monster's spend is the overlay's alone (DoTurn's
    -- `bit SUBSTATUS_TRANSFORMED / ret nz` leaves the party PP): no `mon`, as
    -- Transform's own list went (wave 5) -- the party's comes at the undo.
    if not opts.moveOverride then
      self:_emitMoves(fighter, mon, (not mon.transformed) and fighter.active or nil)
    end
  end

  -- BattleCommand_CheckRampage (effect_commands.asm:4888-4921), the first
  -- command of THRASH's script on a rampage's next turn: the count goes down,
  -- and when it runs out the rampage ends and the user is confused for 2-3
  -- turns (Effects.rampageConfusion; the cart says nothing, the status event
  -- carries the chip) -- before the move it still makes this turn -- unless
  -- its own side's SAFEGUARD is up (SafeCheckSafeguard, after a SwitchTurn:
  -- the user's side), which spares it the confusion and its byte.
  if rampaging then
    local rampage = mon.thrashing
    rampage.turns = rampage.turns - 1
    if rampage.turns <= 0 then
      mon.thrashing = nil
      if not self:_safeguarded(fighter) then
        local turns = Effects.rampageConfusion(self.rng)
        mon.confusion = turns
        fighter.confuseCount = turns
        self:_emit("status", {
          slot = fighter.slot, side = fighter.side, confused = 1,
          text = mon.species .. " became confused!",
        })
      end
    end
  end

  -- BattleCommand_SkipSunCharge: SOLARBEAM under the sun skips its `charge`
  -- and fires on the turn it is used.
  local chargingUp = Effects.isCharge(effectId) and not mon.charging
    and not (effectId == Effects.SOLARBEAM and self:_weatherKind() == "sun")
  -- The move's clip, this use's own (`useAnim`): a path that ends where the
  -- cart plays none takes it back (`_noAnim`, K22).  A charge's first turn is
  -- BattleCommand_Charge's LoadMoveAnim with wBattleAnimParam 1 (`amount`) --
  -- a charge-turn beat, `quiet` (K22): the script ends in the charge, before
  -- `usedmovetext`.
  -- A looping move's first clip carries its wBattleAnimParam (`_hitAnimParam`).
  self.useAnim = self:_emit("anim", {
    slot = fighter.slot, side = fighter.side, text = move.id,
    amount = chargingUp and 1 or self:_hitAnimParam(fighter, mon, effectId, 1),
    quiet = chargingUp or nil,
  })
  if choice.bideRelease and mon.bide then
    -- StoreEnergy's release: "unleashed energy!", then SkipToBattleCommand
    -- past `unleashenergy` -- no `usedmovetext`, so the last move stays what
    -- it was.
    self:_say(nameOf(mon) .. "\nunleashed energy!")
  elseif chargingUp then
    -- The charge scripts put `charge` ahead of `usedmovetext` (SOLARBEAM,
    -- RAZOR WIND, SKY ATTACK, SKULL BASH, FLY / DIG: `checkcharge ... doturn
    -- charge usedmovetext`), and BattleCommand_Charge ends the move: its
    -- "<USER> took in sunlight!" (below) is the turn's only line -- no "used"
    -- one, no UpdateUsedMoves.  It writes LAST_MOVE / LAST_COUNTER_MOVE itself
    -- -- behind the same `CheckUserIsCharging / jr nz` UsedMoveText has
    -- (`.dont_set_digging` -> `.mimic`).
    if not fighter.userCharging then self:_recordLastMove(mon, move) end
  else
    -- UsedMoveText (`_usedLine`): LAST_MOVE and LAST_COUNTER_MOVE written
    -- unless CheckUserIsCharging -- a move METRONOME, MIRROR MOVE or SLEEP
    -- TALK called (ResetTurn), and every later turn of a lock-in one began --
    -- leaves both as the caller's ClearLastMove left them: 0.
    self:_usedLine(fighter, mon, move, disobeyed)
    if not fighter.userCharging then self:_recordLastMove(mon, move) end
  end

  if choice.bideRelease and mon.bide then
    local stored = mon.bide.stored
    mon.bide = nil
    -- BattleCommand_StoreEnergy's release: the damage taken doubled as a
    -- 16-bit pair, a carry pinning $ffff (none stored is wAttackMissed), then
    -- the script past `unleashenergy`: `resettypematchup` (BIDE's own type
    -- against the target -- a Ghost misses), `checkhit` (its accuracy byte,
    -- `.Protect`, a target in the sky ...) and `bidefailtext`: "It doesn't
    -- affect" for the matchup of 0, "But it failed!" for every other miss --
    -- R2b's finding (h).  It goes through applydamage, so a Focus Band answers
    -- it, then `checkfaint`, `buildopponentrage` and `kingsrock`.
    local immune = self:_immuneTo(move, defender)
    local verdict = self:_checkHit(mon, defender, move, effectId)
    if stored <= 0 or immune or verdict ~= "hit" then
      self.curDamage = 0
      -- wAttackMissed (nothing stored, the matchup, the accuracy): BIDE's
      -- `moveanim` plays nothing.
      self.lastAttackMissed = true
      self:_noAnim()
      self:_say(immune and Effects.doesntAffectLine(defender) or "But it failed!")
      self:_markLastMove(mon, choice.move)
      return
    end
    self:_strike(target, defender, min(Damage.WORD_MAX, 2 * stored), fighter)
    self:_settleBond()
    self:_buildRage(defender)
    self:_kingsRock(mon, move, effectId, defender)
    self:_markLastMove(mon, choice.move)
    return
  end

  -- BattleCommand_MirrorMove (move_effects/mirror_move.asm): ClearLastMove
  -- first, then the opponent's LAST_COUNTER_MOVE -- the move it last used
  -- (`_recordLastMove`; never one its METRONOME called, which leaves the 0
  -- METRONOME's ClearLastMove wrote: CheckUserIsCharging) -- which
  -- fails when there is none or when the user already knows it
  -- (CheckUserMove), with the cart's own MirrorMoveFailedText, and otherwise
  -- is used in full through ResetTurn: its own script, its own `checkhit`
  -- against a target in the sky.
  if Effects.isMirrorMove(effectId) and not mirrorCopy then
    mon.lastCounterMove = nil
    mon.lastMove = nil
    -- No clip of its own either way (K22): AnimateFailedMove on a failure, a
    -- MoveDelay before ResetTurn on a success -- the copy plays its own.
    self:_noAnim()
    local copied = defender.lastCounterMove
    if not copied or knowsMove(mon, copied) then
      self:_say("The MIRROR MOVE\nfailed!")
      self:_markLastMove(mon, choice.move)
      return
    end
    self:_markLastMove(mon, choice.move)
    self:_callMove(fighter, mon, {
      moveOverride = (copied == STRUGGLE) and STRUGGLE or copyMove(copied),
      mirrorCopy = true,
    })
    return
  end

  -- BattleCommand_Metronome: ClearLastMove, then the pick (the client's
  -- pool; see the policy note above), used through ResetTurn.  `.GetMove`
  -- draws again for a move the user already knows (CheckUserMove), so a pick
  -- it knows is redrawn here too; a pool the user knows whole -- where the
  -- cart's loop would never end -- is "But nothing happened", as no pool is.
  local metronomeCall = opts.metronomeCall == true
  if Effects.isMetronome(effectId) and not metronomeCall then
    mon.lastCounterMove = nil
    mon.lastMove = nil
    local pool = self.metronomePool
    -- `.GetMove` (move_effects/metronome.asm), wave 4: a BattleRandom byte IS
    -- a move number -- redrawn at 0 (NO_MOVE) and past NUM_ATTACKS, on a
    -- number in MetronomeExcepts (which the client never uploads: a number
    -- naming no pool entry) and on a move the user knows (CheckUserMove).  An
    -- entry's number is its `num` (the cart's move constant, when the pool
    -- states one), else its place in the pool.
    -- Wave 5: when any row states its `num` the pool is indexed by `num`
    -- alone -- a row without one (a modded move) is unreachable rather than
    -- squatting on its pool place, which a vanilla number (POUND = 1) owns;
    -- only a pool that states none falls back to its places.  `open` reads
    -- the numbers a byte can reach.
    local numbered = false
    for _, entry in ipairs(pool or {}) do
      if entry.num then numbered = true; break end
    end
    local byNumber, open = {}, false
    for i, entry in ipairs(pool or {}) do
      local number = nil
      if numbered then number = entry.num else number = i end
      if number then byNumber[number] = entry end
    end
    for number = 1, M.NUM_ATTACKS do
      local entry = byNumber[number]
      if entry and not knowsMove(mon, entry) then open = true; break end
    end
    local pick = nil
    if open then
      for _ = 1, M.REDRAW_LIMIT do
        local number = self.rng:byte()
        local entry = number >= 1 and number <= M.NUM_ATTACKS and byNumber[number] or nil
        if entry and not knowsMove(mon, entry) then pick = entry; break end
      end
    end
    self:_markLastMove(mon, choice.move)
    if not pick then
      self:_say("But nothing\nhappened.")
      return
    end
    self:_callMove(fighter, mon, {
      moveOverride = copyMove(pick),
      metronomeCall = true,
    })
    return
  end

  -- BattleCommand_SleepTalk: ClearLastMove, the pick (`_sleepTalkPick`, "But
  -- it failed" when there is none), and the picked move used through
  -- ResetTurn like a METRONOME call -- no PP of its own, no second CheckTurn.
  -- Its script has no `checkhit`.
  if effectId == Effects.SLEEP_TALK and not opts.sleepTalkCall then
    mon.lastCounterMove = nil
    mon.lastMove = nil
    local pick = self:_sleepTalkPick(mon, move)
    self:_markLastMove(mon, choice.move)
    if not pick then
      -- AnimateFailedMove (K22); a pick is LoadMoveAnim's SLEEP TALK clip.
      self:_noAnim()
      self:_say("But it failed!")
      return
    end
    self:_callMove(fighter, mon, {
      moveOverride = copyMove(pick),
      sleepTalkCall = true,
    })
    return
  end

  if chargingUp then
    mon.charging = {
      moveIndex = choice.move,
      effect = effectId,
      targetSlot = targetSlot,
      moveId = move.id,
      -- The move a METRONOME or MIRROR MOVE called: the release next turn
      -- is that move (`_lockedMove`), not a second call.
      move = called and copyMove(move) or nil,
    }
    if Effects.vanishes(effectId, move) then mon.invulnerable = true end
    self:_say(Effects.chargeMessage(mon, effectId, move.id))
    -- SKULL BASH (wave 4): BattleCommand_Charge's `cp EFFECT_SKULL_BASH`
    -- skips to past `endturn` -- `defenseup` and `statupmessage` on the
    -- charge turn (silent when it fails: no statupfailtext); the release
    -- turn's `endturn` ends the script before them.
    if effectId == Effects.SKULL_BASH then
      local raised, stage = Effects.raiseStat(mon, fighter.badges, "def", 1)
      if raised then
        local text = Effects.statUpLine(mon, "def", 1)
        self:_say(text)
        self:_emit("stat", { slot = fighter.slot, side = fighter.side,
                             amount = stage, stage = stage, text = text })
      end
    end
    self:_markLastMove(mon, choice.move)
    return
  end

  if mon.charging and Effects.isCharge(mon.charging.effect) then
    mon.charging = nil
    mon.invulnerable = false
  end

  -- BattleCommand_Rampage (effect_commands.asm:4923-4945), THRASH's
  -- `rampage` on its first turn, ahead of `checkhit` -- so a rampage starts
  -- on a miss too: 1-2 more turns (Effects.rampageTurns), the called move
  -- kept when METRONOME or MIRROR MOVE called it.  "No rampage during Sleep
  -- Talk": a sleeping user starts none.
  if Effects.isThrash(effectId) and not mon.thrashing and not rampaging
     and mon.status ~= "sleep" then
    mon.thrashing = {
      turns = Effects.rampageTurns(self.rng),
      moveIndex = choice.move,
      move = called and copyMove(move) or nil,
    }
  end

  -- `effectchance` reads the target's substitute before the hit can break it
  -- (CheckSubstituteOpp).
  local subAtChance = (defender.substitute or 0) > 0

  -- BattleCommand_OHKO (effect_commands.asm:5420-5462), the OHKO script's
  -- only accuracy check -- it has no `checkhit` of its own, and no
  -- `critical` or `damagevariation`: a matchup of 0 ("doesn't affect") and a
  -- user below the target's level ("<TARGET>'s unaffected!", wCriticalHit
  -- $ff) miss with nothing drawn; otherwise the move's accuracy byte gains
  -- twice the level gap, held at $ff, and CheckHit rolls against that byte.
  -- A hit is $ffff damage (`_strike` stops it at the HP, or the doll's).
  local isOhko = Effects.isOhko(effectId)
  local ohkoByte = nil
  if isOhko then
    -- BattleCommand_OHKO's two failures set wAttackMissed: `moveanim` plays
    -- nothing (K22).
    if self:_immuneTo(move, defender) then
      self.lastAttackMissed = true
      self:_noAnim()
      self:_say(Effects.doesntAffectLine(defender))
      self:_markLastMove(mon, choice.move)
      return
    end
    if mon.level < defender.level then
      self.lastAttackMissed = true
      self:_noAnim()
      self:_say(nameOf(defender) .. "'s\nunaffected!")
      self:_markLastMove(mon, choice.move)
      return
    end
    ohkoByte = min(255, Accuracy.moveByte(move.accuracy) + 2 * (mon.level - defender.level))
  end

  -- A 0-power script runs its own command after `checkhit` (`_statusMove`);
  -- every damaging one -- a fixed-damage row and a one-hit KO included --
  -- runs the damage commands in its script's order (`_damagingMove`).
  if move.power <= 0 and not Effects.isFixedDamage(effectId) then
    self:_statusMove(fighter, mon, target, defender, move, effectId, targetSlot, called)
    return
  end
  self:_damagingMove(fighter, mon, target, defender, move, effectId, {
    struggling = struggling, ohkoByte = ohkoByte, subAtChance = subAtChance,
  })
end

-- ------------------------------------------------------------------
-- a content mod's own effect (the row's `extra`, src/MoveExtra.lua)
-- ------------------------------------------------------------------
--
-- Played with the cart's own routines, so a Substitute, Mist, Safeguard, a type and the
-- cart's odds (its 1/256 miss included) answer it as they answer any effect:
-- the ids below are the side effects and primaries that carry each status.
-- Only a row with no cart effect of its own (effect 0) reads it.
local EXTRA_SIDE = { PSN = 2, TOX = 2, BRN = 4, FRZ = 5, PAR = 6, CNF = 76 }
local EXTRA_PRIMARY = { SLP = 32, PSN = 66, TOX = 105, PAR = 67, CNF = 49 }
local EXTRA_FLINCH = 31

local function extraOf(move, effectId)
  return effectId == 0 and move.extra or nil
end

-- An added effect's chance on one BattleRandom; none is drawn for a sure one.
function Battle:_extraLands(chance)
  chance = int(chance, 100)
  return chance >= 100 or self.rng:byte() < floor(chance * 255 / 100)
end

function Battle:_extraStages(fighter, mon, set)
  local result = Effects.extraStages({ set = set, fighter = fighter, mon = mon })
  self:_sayLines(result)
  for _, entry in ipairs(result.events) do self:_emit(entry.kind, entry.fields) end
  return result.any
end

local function extraSub(mon) return int(mon.substitute, 0) > 0 end

-- What stops a drop on the target: "mist", or "missed" for BattleCommand_
-- StatDown's `.ComputerMiss` byte (none against a locked-on target).
function Battle:_extraDropStop(fighter, defender, set)
  if not MoveExtra.lowers(set) then return nil end
  if defender.mist then return "mist" end
  if isComputerSeat(self.mode, fighter) and defender.lockOn ~= true
     and self.rng:byte() < Effects.COMPUTER_DROP_MISS then
    return "missed"
  end
  return nil
end

-- Whether it landed: a held berry may have cured it again by the return.
function Battle:_extraAilment(fighter, mon, target, defender, status, chance, move)
  if status == "SLP" then
    if extraSub(defender) or Effects.hasMajorStatus(defender) or self:_safeguarded(target)
       or not self:_extraLands(chance) then
      return false
    end
    local result = self:_applyPrimary(fighter, mon, target, defender, 0, EXTRA_PRIMARY.SLP, move)
    return result.failed ~= true
  end
  return self:_applySide(fighter, mon, target, defender, EXTRA_SIDE[status],
    self:_extraLands(chance), move, status == "TOX")
end

-- The drain or recoil, after the damage and before `checkfaint` as SapHealth
-- and BattleCommand_Recoil are, on the HP the hits took; a recoil is at least
-- 1, so 1 when a substitute took them.
function Battle:_extraDrain(fighter, mon, defender, x, dealt)
  if not x.drain or (x.drain > 0 and dealt <= 0) or mon.hp <= 0 then return end
  local amount = max(1, floor(dealt * abs(x.drain) / 100))
  if x.drain > 0 then
    self:_heal(fighter, mon, amount)
    self:_say("Sucked health from\n" .. nameOf(defender) .. "!")
  else
    self:_say(nameOf(mon) .. "'s\nhit with recoil!")
    self:_damage(fighter, mon, amount, nil, true, self.bondPending ~= nil)
  end
end

-- After `checkfaint`: the user's own stages, then the target's stages, status
-- and flinch.
function Battle:_extraHit(fighter, mon, target, defender, move, x)
  if x.self and mon.hp > 0 and self:_extraLands(x.chance) then
    self:_extraStages(fighter, mon, x.self)
  end
  if defender.hp <= 0 or mon.hp <= 0 then return end
  if x.foe and not self:_extraDropStop(fighter, defender, x.foe) and not extraSub(defender)
     and self:_extraLands(x.chance) then
    self:_extraStages(target, defender, x.foe)
  end
  if x.status then
    self:_extraAilment(fighter, mon, target, defender, x.status, x.statusChance, move)
  end
  if x.flinch then
    self:_applySide(fighter, mon, target, defender, EXTRA_FLINCH, self:_extraLands(x.flinch), move)
  end
end

-- A power-0 move.  One that only inflicts a status the cart has a routine for,
-- and always does, is that routine, whole.  Anything else aimed at the target takes one
-- `checkhit` (PROTECT and a vanished target included), then Safeguard, Mist
-- and a substitute, then stages, status and healing.
function Battle:_extraStatus(fighter, mon, target, defender, move, x, targetSlot, called)
  if x.status and EXTRA_PRIMARY[x.status] and int(x.statusChance, 100) >= 100
     and not (x.self or x.foe or x.heal) then
    return self:_statusMove(fighter, mon, target, defender, move, EXTRA_PRIMARY[x.status],
      targetSlot, called)
  end
  local choice = fighter.choice
  local function failed(line)
    self.lastAttackMissed = true
    self:_noAnim()
    self:_say(line)
    self:_markLastMove(mon, choice.move)
  end
  if x.foe or x.status or (x.heal and x.healFoe) then
    if self:_checkHit(mon, defender, move, 0) ~= "hit" then
      self.curDamage = 0
      return failed(Effects.missLine(mon))
    end
    if x.status and not x.foe and self:_safeguarded(target) then
      return failed(nameOf(defender) .. "\nis protected by\nSAFEGUARD!")
    end
    local stop = x.foe and self:_extraDropStop(fighter, defender, x.foe) or nil
    if stop == "mist" then return failed(Effects.mistLine(defender)) end
    if stop or extraSub(defender) then return failed("But it failed!") end
  end
  local worked = false
  if x.self and self:_extraStages(fighter, mon, x.self) then worked = true end
  if x.foe and self:_extraStages(target, defender, x.foe) then worked = true end
  if x.status and self:_extraAilment(fighter, mon, target, defender, x.status, x.statusChance, move) then
    worked = true
  end
  if x.heal then
    local seat, who = fighter, mon
    if x.healFoe then seat, who = target, defender end
    if who.hp < who.maxHp then
      local sand = x.sandHeal and self:_weatherKind() == "sandstorm"
      self:_heal(seat, who, max(1, floor(who.maxHp * (sand and x.sandHeal or x.heal) / 100)))
      self:_say(nameOf(who) .. "\nregained health!")
      worked = true
    end
  end
  if not worked then return failed("But it failed!") end
  self:_markLastMove(mon, choice.move)
end

-- A 0-power move after `usedmovetext`: the field moves Turn runs itself
-- (Effects.FIELD_MOVES), or `checkhit` -- none for a script that has no
-- `checkhit` (Effects.NO_CHECKHIT: no byte, no `.Protect`, the target's
-- LOCK-ON left alone) -- then the script's own command.
--
-- Wave 4 (R2d): a command that reads wAttackMissed itself (Effects.
-- READS_MISS -- the status commands, Mimic, LeechSeed, Disable, LockOn and
-- the Gold scripts with a `checkhit`) runs on a miss too and says its own
-- line ("It didn't affect", "evaded the attack!", "But it failed!" ...),
-- as the cart's scripts have no `failuretext` between the two; and the
-- `checkhit` scripts whose command Turn runs (Effects.TURN_COMMANDS:
-- CONVERSION2, ENCORE, PAIN SPLIT) get the miss the same way.
function Battle:_statusMove(fighter, mon, target, defender, move, effectId, targetSlot, called)
  local x = extraOf(move, effectId)
  if x then
    return self:_extraStatus(fighter, mon, target, defender, move, x, targetSlot, called)
  end
  local choice = fighter.choice
  if Effects.FIELD_MOVES[effectId] then
    if effectId == Effects.PROTECT or effectId == Effects.ENDURE then
      self:_protect(fighter, mon, effectId)
    elseif Effects.WEATHER_OF[effectId] then
      self:_startWeather(effectId)
    elseif effectId == Effects.BATON_PASS then
      self:_batonPass(fighter, mon)
      return
    elseif effectId == Effects.HEAL_BELL then
      self:_healBell(fighter, mon)
    elseif effectId == Effects.PERISH_SONG then
      self:_perishSong()
    elseif effectId == Effects.SKETCH then
      self:_sketch(fighter, mon, target, defender)
      return
    elseif effectId == Effects.SPIKES then
      self:_spikes(fighter, defender)
    elseif effectId == Effects.TELEPORT then
      self:_teleport(fighter, mon, defender)
      if self.result then return end
    elseif effectId == Effects.CONVERSION then
      self:_conversion(mon)
    else
      self:_timeHeal(fighter, mon, effectId)
    end
    self:_markLastMove(mon, choice.move)
    return
  end

  local verdict = "hit"
  if not Effects.NO_CHECKHIT[effectId] then
    verdict = self:_checkHit(mon, defender, move, effectId)
  end

  -- BattleCommand_CheckSafeguard, the `checksafeguard` after `checkhit` in
  -- the sleep, poison, TOXIC, paralysis and confusion scripts: the target's
  -- side has SAFEGUARD up -- "<TARGET> is protected by SAFEGUARD!" and
  -- EndMoveEffect, a miss or not.
  if Effects.CHECKS_SAFEGUARD[effectId] and self:_safeguarded(target) then
    -- wAttackMissed and a MoveDelay: no clip (K22).
    self.lastAttackMissed = true
    self:_noAnim()
    self:_say(nameOf(defender) .. "\nis protected by\nSAFEGUARD!")
    self:_markLastMove(mon, choice.move)
    return
  end

  local missed = verdict ~= "hit"
  if missed then
    self.curDamage = 0
    -- A miss plays no clip: each command after `checkhit` fails on
    -- wAttackMissed through AnimateFailedMove or PrintDidntAffect2 (K22).
    self:_noAnim()
  end
  if missed and not Effects.READS_MISS[effectId] then
    -- The line a miss ends on: a primary stat-down's StatDownFailText after
    -- the computer's `.ComputerMiss` byte (`_statDownAfterMiss`), and
    -- otherwise FailureText's AttackMissedText -- a vanished target's
    -- `.FlyDigMoves` miss and a PROTECT's included (Effects.missLine, wave 5).
    local line = self:_statDownAfterMiss(fighter, defender, effectId)
    if not line then
      line = Effects.missLine(mon)
    end
    self:_say(line)
    self:_markLastMove(mon, choice.move)
    return
  end

  if Effects.TURN_COMMANDS[effectId] then
    if effectId == Effects.FORCE_SWITCH then
      self:_forceSwitch(fighter, mon, target, defender, move, missed)
      self:_markLastMove(mon, choice.move)
      return
    elseif effectId == Effects.CONVERSION2 then
      self:_conversion2(fighter, mon, defender, missed)
    elseif effectId == Effects.ENCORE then
      self:_encore(fighter, target, defender, missed)
    else
      self:_painSplit(fighter, mon, target, defender, missed)
    end
    self:_markLastMove(mon, choice.move)
    return
  end

  if Effects.isBide(effectId) and not mon.bide then
    mon.bide = {
      turns = Effects.bideTurns(self.rng),
      stored = 0,
      moveIndex = choice.move,
      targetSlot = targetSlot,
      -- A called BIDE releases as BIDE, not as a second call (`_lockedMove`).
      move = called and copyMove(move) or nil,
    }
    -- BattleCommand_UnleashEnergy starts it with no line of its own: the
    -- turn said "<USER> used BIDE!" (wave 5).
    self:_markLastMove(mon, choice.move)
    return
  end
  if Effects.isNoOp(effectId) then
    self:_say("But nothing\nhappened.")
    self:_markLastMove(mon, choice.move)
    return
  end
  local cleared = false
  if Effects.handlesPrimary(effectId) then
    local result = self:_applyPrimary(fighter, mon, target, defender, choice.move, effectId,
      move, missed)
    -- The command failed: AnimateFailedMove, or a `statupanim` /
    -- `statdownanim` wAttackMissed skipped -- no clip (K22).
    if result.failed then self:_noAnim() end
    cleared = result.clearLastMove == true
    -- SWAGGER's `failuretext` after a RaiseStat that failed (Effects.lua):
    -- the move's miss line, and the script ends there.
    if result.failureText then
      self:_say(Effects.missLine(mon))
    end
  else
    self:_say("But nothing\nhappened.")
  end
  -- Transform's / Mimic's ClearLastMove forgets the slot as well.
  if cleared then mon.lastMoveIndex = 0 else self:_markLastMove(mon, choice.move) end
end

-- The roll and the commands its script puts between `damagevariation` and
-- `checkhit`: the doublings (TWISTER / GUST in the sky, EARTHQUAKE / MAGNITUDE
-- underground, STOMP on a MINIMIZE), BattleCommand_Pursuit's x2 on a target
-- whose seat is switching this turn (wEnemyIsSwitching / wPlayerIsSwitching:
-- the withdrawing monster PursuitSwitch chases, or the computer's incoming
-- one), and BattleCommand_FalseSwipe's cut to the target's HP less one.
function Battle:_finishDamage(effectId, damage, target, defender)
  local d = self:_vary(damage)
  if self:_doublesDamage(effectId, defender) then d = Damage.double(d) end
  if effectId == Effects.PURSUIT and target.switching then d = Damage.double(d) end
  if effectId == Effects.FALSE_SWIPE then d = (Items.focusBand(d, defender.hp)) end
  return d
end

-- A damaging move after `usedmovetext`, in its script's order (data/moves/
-- effects.asm):
--
--   * COUNTER / MIRROR COAT (`_counter`), FUTURE SIGHT's use (`_foresee`)
--     and BEAT UP (`_beatUp`) are their own;
--   * a one-hit KO: CheckHit on BattleCommand_OHKO's byte, $ffff;
--   * the ConstantDamage rows: `constantdamage` (PSYWAVE's loop), `checkhit`,
--     `resettypematchup` -- no crit, no roll (R2b's finding (g));
--   * REVERSAL: `constantdamage` into DamageCalc and `stab`, then `checkhit`
--     -- no `critical`, no `damagevariation`;
--   * THRASH, the traps, PRESENT and the looping scripts: `checkhit` (and
--     TWINEEDLE's `effectchance`) first, then the first pass's crit, damage
--     and roll -- drawn on a miss too;
--   * RAGE, ROLLOUT, FURY CUTTER and THUNDER: the crit and damage, then
--     `checkhit` (`effectchance` for THUNDER), then RolloutPower /
--     FuryCutter on wAttackMissed, then the roll;
--   * every other: the crit, the damage and the roll (`_finishDamage`)
--     BEFORE `checkhit` and `effectchance` -- R2b's finding (b): a miss still
--     spends both.
--
-- Then `failuretext`: a matchup of 0 says "It doesn't affect" whatever the
-- accuracy did (GetFailureResultText reads wTypeModifier first), a miss the
-- miss line -- JUMP KICK crashing for an eighth of the damage it rolled, at
-- least 1, straight off its HP (wCurDamage kept through CheckHit's `.Miss`;
-- none against a matchup of 0) -- and the hits, and what the script puts
-- after them.
function Battle:_damagingMove(fighter, mon, target, defender, move, effectId, ctx)
  local choice = fighter.choice
  local struggling = ctx.struggling
  local subAtChance = ctx.subAtChance
  if effectId == Effects.COUNTER or effectId == Effects.MIRROR_COAT then
    self:_counter(fighter, mon, target, defender, move, effectId)
    return
  end
  if effectId == Effects.FUTURE_SIGHT then
    self:_foresee(fighter, mon, target, defender, move, effectId)
    return
  end

  local isFixed = Effects.isFixedDamage(effectId)
  local isOhko = Effects.isOhko(effectId)
  local loops = Effects.isMultihit(effectId) or effectId == Effects.BEAT_UP
  local hitFirst = loops or Effects.HIT_FIRST[effectId] == true
  local rollLate = Effects.ROLL_AFTER_CHECKHIT[effectId] == true
  local struck, verdict

  if isOhko then
    verdict = self:_checkHit(mon, defender, move, effectId, ctx.ohkoByte)
    struck = { damage = Damage.WORD_MAX, crit = false,
               percents = self:_typePercents(move.type, defender) }
  elseif isFixed then
    local fixed = Effects.fixedDamage({
      effectId = effectId, userMon = mon, targetMon = defender,
      power = move.power, rng = self.rng,
    })
    verdict = self:_checkHit(mon, defender, move, effectId)
    struck = { damage = fixed or 0, crit = false, percents = { 100 },
               immune = self:_immuneTo(move, defender), failed = fixed == nil }
  elseif effectId == Effects.REVERSAL then
    struck = self:_hitDamage(fighter, mon, target, defender, move, effectId, struggling,
      { noCrit = true })
    verdict = self:_checkHit(mon, defender, move, effectId)
  elseif hitFirst then
    verdict = self:_checkHit(mon, defender, move, effectId)
  else
    struck = self:_hitDamage(fighter, mon, target, defender, move, effectId, struggling)
    if not rollLate and not struck.immune then
      struck.damage = self:_finishDamage(effectId, struck.damage, target, defender)
    end
    verdict = self:_checkHit(mon, defender, move, effectId)
  end
  -- The script's `effectchance`, right after `checkhit` and drawn hit or miss
  -- (`_effectChance`) -- on a `.FlyDigMoves` miss too.  What it decides is
  -- read further down, where the scripts put the secondary effect.
  local effectHit = self:_effectChance(move, effectId, subAtChance)

  if Effects.isExplode(effectId) then self:_selfdestruct(fighter, mon, defender) end

  if effectId == Effects.BEAT_UP then
    self:_beatUp(fighter, mon, target, defender, move, effectId, verdict)
    return
  end
  if hitFirst then
    if effectId == Effects.PRESENT then
      struck = self:_present(fighter, mon, target, defender, move, effectId, verdict)
      if struck.healed then
        self:_markLastMove(mon, choice.move)
        return
      end
    else
      struck = self:_hitDamage(fighter, mon, target, defender, move, effectId, struggling,
        { kicks = (effectId == Effects.TRIPLE_KICK) and self:_kickTimes(fighter, mon, 1) or nil })
    end
    struck.damage = self:_vary(struck.damage)
  elseif rollLate then
    -- RolloutPower / FuryCutter read wAttackMissed: a miss or a matchup of 0.
    local missed = verdict ~= "hit" or struck.immune == true
    if effectId == Effects.ROLLOUT then
      struck.damage = self:_rolloutPower(mon, struck.damage, missed)
    elseif effectId == Effects.FURY_CUTTER then
      struck.damage = self:_furyCutter(mon, struck.damage, missed)
    end
    struck.damage = self:_vary(struck.damage)
  end

  -- BattleCommand_Snore (move_effects/snore.asm), after `checkhit` and
  -- `effectchance` and before `failuretext`: a user that is not asleep fails
  -- the move ("But it failed!", FailMove) whether or not it would have hit.
  if effectId == Effects.SNORE and mon.status ~= "sleep" then
    -- BattleCommand_Snore's wAttackMissed: `moveanim` plays nothing (K22).
    self.lastAttackMissed = true
    self:_noAnim()
    self:_say("But it failed!")
    self:_markLastMove(mon, choice.move)
    return
  end

  -- A matchup of 0 (`stab` / `resettypematchup`'s wAttackMissed), a miss and
  -- a failed constant damage end the script at `failuretext`, after a
  -- `moveanim` that played nothing (K22).  EXPLOSION's clip is
  -- BattleCommand_Selfdestruct's own LoadMoveAnim, played hit or miss.
  local exploding = Effects.isExplode(effectId)
  if struck.immune then
    self.curDamage = 0
    self.lastAttackMissed = true
    if not exploding then self:_noAnim() end
    self:_say(Effects.doesntAffectLine(defender))
    self:_flyDigAppears(fighter, move)
    self:_markLastMove(mon, choice.move)
    return
  end
  if verdict ~= "hit" then
    if not exploding then self:_noAnim() end
    self:_say(Effects.missLine(mon))
    self.curDamage = 0
    if Effects.isJumpKick(effectId) then
      local crash = max(1, floor(max(0, int(struck.damage, 0)) / 8))
      self:_say(nameOf(mon) .. "\nkept going and\ncrashed!")
      -- GetFailureResultText's crash: CrashedText, then LoadMoveAnim with
      -- wBattleAnimParam 1 -- the move's clip as its crash beat (`quiet`,
      -- K22) -- then the HP.
      self:_moveAnim(fighter, move.id, 1)
      self:_damage(fighter, mon, crash, nil, true)
      self.curDamage = crash
    end
    self:_flyDigAppears(fighter, move)
    self:_markLastMove(mon, choice.move)
    return
  end
  if struck.failed then
    self:_noAnim()
    self:_say("But it failed!")
    self:_markLastMove(mon, choice.move)
    return
  end

  local effectiveness = 1
  for _, pct in ipairs(struck.percents) do effectiveness = effectiveness * pct / 100 end

  -- The hits.  Every one is its own `critical` / `damagevariation`
  -- (`_hitDamage` and `_vary` again from the second on; TRIPLE KICK's kick
  -- multiplier one higher each time), its own Focus Band roll (`_strike`),
  -- `checkfaint` -- a target that went down ends the move -- and
  -- `buildopponentrage`; MULTI_HIT's and TRIPLE KICK's counts are drawn at
  -- the first EndLoop, after the first hit, and only when the target is still
  -- standing (Effects.multiHitCount / tripleKickCount).  `curDamage` is
  -- wCurDamage after the hit's `applydamage`: the HP it took -- 0 when a
  -- substitute took it (DoSubstituteDamage's ResetDamage) -- which RECOIL reads.
  local x = extraOf(move, effectId) or {}
  local multihit = Effects.isMultihit(effectId) or x.multi == true or x.hits ~= nil
  local hits = x.hits or Effects.fixedHits(effectId)
  local totalDealt, curDamage = 0, 0
  local index = 1
  while index <= hits do
    if index > 1 then
      if defender.hp <= 0 then break end
      struck = self:_hitDamage(fighter, mon, target, defender, move, effectId, struggling,
        { kicks = (effectId == Effects.TRIPLE_KICK) and self:_kickTimes(fighter, mon, index) or nil })
      struck.damage = self:_vary(struck.damage)
      -- BattleCommand_EndLoop's `.loop_back_to_critical` (pokecrystal
      -- engine/battle/effect_commands.asm :5320, pokegold :5277) re-enters
      -- the script at `critical`, so every hit after the first runs its own
      -- `moveanimnosub` (data/moves/effects.asm: MultiHit, PoisonMultiHit,
      -- TripleKick) -- after the hit's draws, ahead of its HP and its
      -- "A critical hit!".  One clip a hit, as the first's (`useAnim`);
      -- `amount` is the hit's wBattleAnimParam.  The hit reached here, so
      -- wAttackMissed is clear (`checkhit` ran once, before the loop).
      self:_emit("anim", {
        slot = fighter.slot, side = fighter.side, text = move.id,
        amount = self:_hitAnimParam(fighter, mon, effectId, index),
      })
    end
    if struck.crit then self:_say("A critical hit!") end
    if index == 1 then
      -- OneHitKOText: criticaltext with wCriticalHit 2.
      if isOhko then self:_say("It's a one-hit KO!") end
      if effectiveness > 1 then
        self:_say("It's super-\neffective!")
      elseif effectiveness < 1 then
        -- NotVeryEffectiveText, "It's not very effective…" -- the cart's
        -- ellipsis glyph (Wire.battleText carries it).
        self:_say("It's not very\neffective…")
      end
    end
    local hpBefore = defender.hp
    self:_strike(target, defender, struck.damage, fighter)
    curDamage = hpBefore - defender.hp
    totalDealt = totalDealt + curDamage
    if multihit then self:_buildRage(defender) end
    if index == 1 and defender.hp > 0 then
      if effectId == 29 or x.multi then
        hits = Effects.multiHitCount(self.rng)
      elseif effectId == Effects.TRIPLE_KICK then
        hits = Effects.tripleKickCount(self.rng)
      end
    end
    index = index + 1
  end

  -- BattleCommand_EndLoop's `.done_loop` (effect_commands.asm:5296-5320):
  -- when the loop runs out with the target standing, "Hit N times!"
  -- (PlayerHitTimesText, wPlayerDamageTaken the hits made).  A hit that
  -- knocked the target out ended the move at `checkfaint`, before it.
  if multihit and defender.hp > 0 then
    self:_say("Hit " .. (index - 1) .. " times!")
  end

  -- RAPID SPIN's `clearhazards` (BattleCommand_ClearHazards, move_effects/
  -- rapid_spin.asm), after `supereffectivetext` and BEFORE `checkfaint`: a
  -- hit that landed -- into a substitute, or knocking the target out -- frees
  -- the user (`_clearHazards`).
  if effectId == Effects.RAPID_SPIN then self:_clearHazards(fighter, mon, defender) end

  -- FLAME WHEEL's and SACRED FIRE's `defrost`, after the damage and before
  -- `checkfaint` (BattleCommand_Defrost): a frozen user thaws -- CheckTurn
  -- let it through the freeze for these two (`_runGates`).  The status byte
  -- goes with no rebuild.
  if Effects.DEFROSTS_USER[effectId] and mon.status == "freeze" then
    Effects.setStatusOn(mon, fighter, nil)
    mon.statusTurns = 0
    -- WasDefrostedText, "<USER>\nwas defrosted!".
    local text = nameOf(mon) .. "\nwas defrosted!"
    self:_say(text)
    -- No token: a `status` event without one is a cure (events.lua).
    self:_emit("status", { slot = fighter.slot, side = fighter.side, text = text })
  end

  -- SapHealth (effect_commands.asm:3837-3928), DrainTarget's and EatDream's:
  -- half of wCurDamage, at least 1 -- a hit that reached this far took HP
  -- (`.DrainSub` missed a substitute before it).
  if Effects.isDrain(effectId) then
    self:_heal(fighter, mon, max(1, Effects.drainAmount(totalDealt)))
    -- DrainTarget's SuckedHealthText / EatDream's DreamEatenText (wave 5).
    if effectId == Effects.idOf("DREAM_EATER_EFFECT") then
      self:_say(nameOf(defender) .. "'s\ndream was eaten!")
    else
      self:_say("Sucked health from\n" .. nameOf(defender) .. "!")
    end
  end

  -- BattleCommand_PayDay, after the damage on every hit that did not miss --
  -- a substitute's included -- for whoever used it (Effects.payDayCoins): the
  -- fight's one pot, which `_payDayOutcome` reports.
  if Effects.isPayDay(effectId) then
    self.payDay = self.payDay + Effects.payDayCoins(mon.level)
    self:_say("Coins scattered\neverywhere!")
  end

  -- The Thief script's `thief`, right after the damage (a Gold sheet names
  -- the move, not EFFECT_THIEF; Items.THIEF), when its `effectchance` left
  -- wEffectFailed clear: the chance byte landed and no substitute stood.
  if Effects.moveKey(move) == Items.THIEF and effectHit and not subAtChance then
    self:_thief(fighter, mon, target, defender)
  end

  -- BattleCommand_Recoil, on every hit that did not miss: a quarter of
  -- wCurDamage, at least 1 (Effects.recoilAmount) -- so 1 when a substitute
  -- took the hit -- straight off the user's HP, past its own substitute.
  if struggling or Effects.isRecoil(effectId) then
    local recoil = Effects.recoilAmount(curDamage)
    self:_say(nameOf(mon) .. "'s\nhit with recoil!")
    -- Behind a DESTINY BOND that is settling, the user's knockout waits for
    -- `checkfaint` too (`_settleBond`).
    self:_damage(fighter, mon, recoil, nil, true, self.bondPending ~= nil)
  end

  -- `checkfaint`: a target that went down with DESTINY BOND up takes its
  -- knocker down with it (`_settleBond`) -- after the drain, PAY DAY, THIEF
  -- and recoil above, as the scripts order them.
  self:_extraDrain(fighter, mon, defender, x, totalDealt)
  self:_settleBond()

  if not multihit then self:_buildRage(defender) end

  -- The secondary effect, which every *Hit script puts after `checkfaint`:
  -- a target the hit knocked out has ended the script there, so it is never
  -- burned, poisoned or confused (nor its confusion's turns drawn).
  -- `checkfaint` reads the monster's HP and not its substitute's, so a hit the
  -- substitute took goes on to the effect command, which asks about the
  -- substitute itself (Effects.applySide) -- after BattleCommand_StatDown's
  -- `.ComputerMiss` byte, and after BattleCommand_BurnTarget's Defrost of a
  -- target whose substitute this hit broke.
  if defender.hp > 0 then
    self:_applySide(fighter, mon, target, defender, effectId, effectHit, move)
  end
  self:_extraHit(fighter, mon, target, defender, move, x)

  -- A substitute absorbs HP (including the breaking hit), so totalDealt stays
  -- 0. Do not then apply a foe primary onto the mon behind it.
  if Effects.handlesPrimary(effectId) and totalDealt > 0 then
    self:_applyPrimary(fighter, mon, target, defender, choice.move, effectId, move)
  end

  -- BattleCommand_Rage (move_effects/rage.asm): SUBSTATUS_RAGE on the user of
  -- a Rage that connected (`rage` sits after `failuretext`).  No lock-in: it
  -- lasts while the seat keeps choosing Rage (`_resetRage`).
  if Effects.isRage(effectId) and mon.hp > 0 then
    mon.raging = true
  end

  -- BattleCommand_TrapTarget (effect_commands.asm:5612-5650), after
  -- `checkfaint`: a target that already has a wrap count, or a substitute
  -- standing now, is not trapped; otherwise the count (Effects.wrapCount)
  -- and the move's name, for HandleWrap (`_wrapTick`), and the cart's
  -- line.  Gold traps nothing else: the target picks its moves as before --
  -- only switching and running are closed to it (`_normaliseChoice`) -- and
  -- the user is free.
  if Effects.isTrapping(effectId) and defender.hp > 0 and not defender.trapped
     and int(defender.substitute, 0) <= 0 then
    defender.trapped = {
      turns = Effects.wrapCount(self.rng),
      fromSlot = fighter.slot,
      label = moveLabel(move, "the trap"),
      -- wPlayerTrappingMove: the move whose clip HandleWrap plays (K20).
      moveId = move.id,
    }
    self:_say(trapLine(move, mon, defender))
  end

  -- BattleCommand_RechargeNextTurn, before `checkfaint` in HYPER BEAM's
  -- script: every hit that did not miss -- a knockout and a substitute's
  -- included -- costs the user its next turn on Gold.  The move stays its
  -- wCurPlayerMove, the priority that next turn's slot is ordered by
  -- (`_priorityOf`).
  -- (A user DESTINY BOND took down is past it: `_faint` cleared it.)
  if Effects.isHyperBeam(effectId) and mon.hp > 0 then
    mon.mustRecharge = true
    mon.rechargeMove = move
  end

  -- `kingsrock`, the last command of the scripts that hold one.
  self:_kingsRock(mon, move, effectId, defender)

  self:_markLastMove(mon, choice.move)
end

-- BattleCommand_Counter / BattleCommand_MirrorCoat (move_effects/counter.asm,
-- mirror_coat.asm, pokegold the same): wAttackMissed until every check
-- passes, in order --
--
--   1. the target's LAST_COUNTER_MOVE (the move it last used, `_recordLastMove`)
--      exists and is not the same command's own (COUNTER against a COUNTER);
--   2. BattleCommand_ResetTypeMatchup: COUNTER's / MIRROR COAT's own type
--      against the target -- a matchup of 0 is "It doesn't affect";
--   3. CheckOpponentWentFirst: the target moved before the user this turn
--      (`_wentFirst`);
--   4. that move had power, and was physical for COUNTER (`cp SPECIAL / ret
--      nc`) or special for MIRROR COAT (`ret c`) -- the ruleset's
--      `specialTypes` (or its own user's, `typeRules`), Struggle physical;
--   5. wCurDamage (`curDamage`) is not 0 -- what the last hit took (the cart's
--      one register; 0 at the turn's open, after a miss and after a hit a
--      substitute took);
--
-- then wCurDamage doubled, a carry pinning $ffff, through applydamage (its
-- Endure / Focus Band), `checkfaint`, `buildopponentrage` and `kingsrock`.
-- No `checkhit`: no accuracy byte, no `.Protect`.
function Battle:_counter(fighter, mon, target, defender, move, effectId)
  local choice = fighter.choice
  local last = defender.lastCounterMove
  local immune = false
  local ok = last ~= nil and int(last.effect, 0) ~= effectId
  if ok and self:_immuneTo(move, defender) then ok, immune = false, true end
  if ok and not self:_wentFirst(target, fighter) then ok = false end
  if ok and int(last.power, 0) <= 0 then ok = false end
  if ok then
    local split = self.fieldSpecial
    if target.typeRules then split = target.typeRules.specialTypes end
    local special = last ~= STRUGGLE and Effects.isSpecialType(last.type, split)
    if special ~= (effectId == Effects.MIRROR_COAT) then ok = false end
  end
  if ok and self.curDamage <= 0 then ok = false end
  if not ok then
    if immune then self.curDamage = 0 end
    -- wAttackMissed stays 1: `moveanim` plays nothing (K22).
    self.lastAttackMissed = true
    self:_noAnim()
    self:_say(immune and Effects.doesntAffectLine(defender) or Effects.missLine(mon))
    self:_markLastMove(mon, choice.move)
    return
  end
  self:_strike(target, defender, min(Damage.WORD_MAX, self.curDamage * 2), fighter)
  self:_settleBond()
  self:_buildRage(defender)
  self:_kingsRock(mon, move, effectId, defender)
  self:_markLastMove(mon, choice.move)
end

-- FUTURE SIGHT's use (move_effects/future_sight.asm): `damagestats` and
-- `damagecalc` -- no `critical`, no `stab`: the stored hit is typeless and
-- sees no weather, badge, STAB or matchup -- then BattleCommand_FutureSight:
-- a count still running on this seat is "But it failed!", otherwise the
-- count (M.FUTURE_SIGHT_COUNT), "<USER> foresaw an attack!", and the damage
-- stored for `_futureSightTick` with the seat aimed at; wCurDamage is zeroed.
-- Nothing is drawn.  No clip either way (K22): the use is a MoveDelay, a
-- failure AnimateFailedMove -- FUTURE SIGHT plays when it lands.
function Battle:_foresee(fighter, mon, target, defender, move, effectId)
  local choice = fighter.choice
  self:_noAnim()
  local struck = self:_hitDamage(fighter, mon, target, defender, move, effectId, false,
    { noCrit = true, noStab = true })
  self.curDamage = 0
  local fs = fighter.futureSight
  if fs and fs.turns > 0 then
    self:_say("But it failed!")
    self:_markLastMove(mon, choice.move)
    return
  end
  fighter.futureSight = {
    turns = M.FUTURE_SIGHT_COUNT, damage = struck.damage,
    targetSlot = target.slot, move = copyMove(move),
  }
  self:_say(nameOf(mon) .. "\nforesaw an attack!")
  self:_markLastMove(mon, choice.move)
end

-- BEAT UP (move_effects/beat_up.asm and EndLoop's `.beat_up`, pokegold the
-- same; `checkhit` already ran, once):
--
--   * the wild monster's (`.wild`, and EndLoop's `.only_one_beatup` for a
--     wild battle): one ordinary hit at BEAT UP's power -- "<MON>'s attack!",
--     its own stats (EnemyAttackDamage), no `stab` -- and then BeatUpFailText
--     says "But it failed!" anyway, wBeatUpHitAtLeastOnce never set on that
--     path; no `kingsrock`;
--   * everyone else's, one pass per member of the seat's party in order, each
--     `critical` (a byte) then BattleCommand_BeatUp: a fainted member, or one
--     with a status, skips to after `buildopponentrage`; the player's
--     status check has the cart's bug -- wCurBattleMon compared with the
--     member's HP low byte, the active monster's status read when they match
--     (docs/bugs_and_glitches.md, "Beat Up can desynchronize link battles");
--     a member that swings says "<MEMBER>'s attack!" and DamageCalc runs on
--     ITS level, its species' base Attack and the target's battle species'
--     base Defense (K7 `base`; a sheet without one reads the unmodified
--     stat), BEAT UP's power and the user's type-boost item -- no screen, no
--     `stab`, so no matchup either -- then the roll, `failuretext` (a miss ends
--     the move here), applydamage, `checkfaint` (a knockout ends it) and
--     `buildopponentrage`;
--   * each member that swings plays BEAT UP's clip: the script runs
--     `moveanimnosub` after `damagevariation` on every pass EndLoop's
--     `.loop_back_to_critical` (effect_commands.asm :5320, pokegold :5277)
--     brings it back to (data/moves/effects.asm :2041-2062), and a skipped
--     member's SkipToBattleCommand passes it -- so one `anim` a swing, after
--     "<MEMBER>'s attack!" and ahead of its HP; the first swing's is the use's
--     own (`useAnim`).  MoveAnimNoSub's `xor a` zeroes wBattleAnimParam for
--     BEAT_UP (no `.alternate_anim` row), so no `amount`: BattleAnim_BeatUp's
--     `anim_if_param_equal $0, .current_mon` is taken every pass;
--   * a party of one is EndLoop's `.only_one_beatup` after the first pass:
--     BeatUpFailText ("But it failed!" when nobody swung) and no `kingsrock`;
--     otherwise, after the last pass -- no "Hit N times!" -- BeatUpFailText
--     and `kingsrock`, which rolls even when nobody swung (wAttackMissed was
--     never set: "Beat Up may trigger King's Rock even if it failed").
function Battle:_beatUp(fighter, mon, target, defender, move, effectId, verdict)
  local choice = fighter.choice
  if isWildSeat(self.mode, fighter) then
    local struck = self:_hitDamage(fighter, mon, target, defender, move, effectId, false,
      { noStab = true })
    -- BeatUpAttackText, "<MON>'s\nattack!": wStringBuffer1, the party
    -- member's nickname -- `text_ram`, bare (K17).
    self:_say(mon.species .. "'s\nattack!")
    local damage = self:_vary(struck.damage)
    if verdict ~= "hit" then
      self.curDamage = 0
      self:_noAnim()
      self:_say(Effects.missLine(mon))
      self:_markLastMove(mon, choice.move)
      return
    end
    if struck.crit then self:_say("A critical hit!") end
    self:_strike(target, defender, damage, fighter)
    self:_settleBond()
    if defender.hp > 0 then
      self:_buildRage(defender)
      self:_say("But it failed!")
    end
    self:_markLastMove(mon, choice.move)
    return
  end

  local playerBranch = isPlayerSeat(self.mode, fighter)
  local party = fighter.mons
  local active = (fighter.active or 1) - 1
  local targetBase = defender.transformBase or defender.base
  local defense = (type(targetBase) == "table" and targetBase.def)
    or max(1, int(defender.stats.def, 1))
  local boost = Items.typeBoostPercent(mon, self:_typeIdOf(move.type))
  local hitOnce = false
  local swings = 0
  for i = 1, #party do
    local member = party[i]
    local isCrit = self:_critical(mon, move)
    local status = member.status
    if playerBranch and active == member.hp % 256 then status = mon.status end
    if member.hp > 0 and status == nil then
      hitOnce = true
      self:_say(member.species .. "'s\nattack!")
      local base = type(member.base) == "table" and member.base or nil
      local attack = (base and base.atk) or max(1, int(member.stats.atk, 1))
      local d = Damage.calc(member.level, move.power, attack, defense, {
        crit = isCrit, itemBoostPercent = boost,
      }) or 0
      d = self:_vary(d)
      if verdict ~= "hit" then
        self.curDamage = 0
        self:_noAnim()
        self:_say(Effects.missLine(mon))
        self:_markLastMove(mon, choice.move)
        return
      end
      -- This swing's `moveanimnosub` (the first's is `useAnim`).
      swings = swings + 1
      if swings > 1 then
        self:_emit("anim", { slot = fighter.slot, side = fighter.side, text = move.id })
      end
      if isCrit then self:_say("A critical hit!") end
      self:_strike(target, defender, d, fighter)
      self:_settleBond()
      if defender.hp <= 0 then
        self:_markLastMove(mon, choice.move)
        return
      end
      self:_buildRage(defender)
    end
    if #party == 1 then
      if not hitOnce then
        -- No member swung: every pass skipped its `moveanimnosub` (K22).
        self:_noAnim()
        self:_say("But it failed!")
      end
      self:_markLastMove(mon, choice.move)
      return
    end
  end
  if not hitOnce then
    self:_noAnim()
    self:_say("But it failed!")
  end
  self:_kingsRock(mon, move, effectId, defender)
  self:_markLastMove(mon, choice.move)
end

-- PRESENT (move_effects/present.asm; `checkhit` already ran): `critical`,
-- then BattleCommand_Present -- which calls BattleCommand_Stab itself on the
-- wCurDamage `damagestats` zeroed, for wTypeMatchup -- then, unless that
-- matchup is 0 or the move missed (AnimateFailedMove, no byte), one
-- BattleRandom over PresentPower: 40 / 80 / 120 power, or the heal (a quarter
-- of the TARGET's max HP, "<TARGET> regained health!"; at full HP nothing --
-- both carts print their PresentFailedText only with the battle scene OFF
-- (`_CheckBattleScene` / wOptions), and the referee plays the default, ON:
-- wave 5) that ends the move.  Then `damagecalc`, `stab` and the roll.
--
-- Its own Stab call clobbers the registers DamageCalc reads.  Crystal
-- pushes and pops them around it outside a link battle; Gold and Silver never
-- do, nor Crystal in a link battle (docs/bugs_and_glitches.md, "Present damage
-- is incorrect in link battles") -- so there DamageCalc reads what Stab left:
-- the level is the target's second type constant, the attack wTypeMatchup
-- (x10), the defense the user's second type constant (or, with STAB, the low
-- byte of half the wCurDamage it saw), and on the failed path the power is
-- the target's first type constant (Effects.typeConstant).  Both carts keep
-- the wCurDamage that internal Stab left -- 1 when a weather row or the
-- badge boost lifted the 0 -- and DamageCalc adds to it (Damage.calc's
-- `carry`).
function Battle:_present(fighter, mon, target, defender, move, effectId, verdict)
  local isCrit = self:_critical(mon, move)
  local percents = self:_typePercents(move.type, defender)
  local matchup = 10
  for _, pct in ipairs(percents) do matchup = floor(matchup * max(0, pct) / 100) end
  local typeName = self:_typeIdOf(move.type)
  local stabOpts = {
    weatherTenths = Effects.weatherTenths(self:_weatherKind(), typeName, effectId),
    badgeTypeBoost = Effects.badgeTypeBoost(typeName, fighter.badges),
    stab = hasType(mon, move.type),
    typeEffect = percents,
  }
  local carry, _, cReg = Damage.stab(0, stabOpts)
  local failed = matchup == 0 or verdict ~= "hit"
  local power = nil
  if not failed then
    power = Effects.presentPower(self.rng:byte())
    if power == nil then
      if defender.hp < defender.maxHp then
        self:_heal(target, defender, Items.quarter(defender.maxHp))
        -- RegainedHealthText with the turn switched: <USER> is the target.
        self:_say(nameOf(defender) .. "\nregained health!")
      end
      return { healed = true }
    end
  end
  local level, attack, defense
  local boost = Items.typeBoostPercent(mon, typeName)
  if self.family ~= "crystal" or M.LINK_MODES[self.mode] == true then
    local function constant(types, i)
      local t = types[i]
      if t == nil then t = types[1] end
      return Effects.typeConstant(self:_typeIdOf(t))
    end
    level = constant(defender.types, 2)
    attack = matchup
    defense = cReg or constant(mon.types, 2)
    if failed then power = constant(defender.types, 1) end
  else
    level = mon.level
    attack, defense = self:_damageStats(fighter, mon, target, defender, move.type, effectId, isCrit)
    if failed then power = max(0, int(move.power, 0)) end
  end
  local d = Damage.calc(level, power, attack, defense, {
    crit = isCrit, itemBoostPercent = boost, carry = carry,
  }) or carry
  local immune
  d, immune = Damage.stab(d, stabOpts)
  return { damage = d, crit = isCrit, percents = percents, immune = immune }
end

-- ProtectChance (move_effects/protect.asm), PROTECT's / DETECT's and
-- ENDURE's one routine: it fails -- the count back to 0, "But it failed!" --
-- when the opponent already moved this turn (CheckOpponentWentFirst; on a
-- field, every foe standing has), when the user has a substitute up, or on
-- the consecutive-use odds (Effects.protectChance: $ff halved per use in a
-- row, BattleRandom drawn again on 0); otherwise the count goes up and
-- SUBSTATUS_PROTECT ("<USER> PROTECTED itself!") or SUBSTATUS_ENDURE ("<USER>
-- braced itself!") stands for the rest of the turn (`_checkHit`'s `.Protect`,
-- `_strike`'s ENDURE; `_endProtection`).  The count is dropped by any other
-- move chosen (`_resetRage`) and by a send-out.
function Battle:_protect(fighter, mon, effectId)
  local later = false
  for _, foe in ipairs(self:_foes(fighter)) do
    if activeMon(foe) and not self:_wentFirst(foe, fighter) then later = true end
  end
  if not later or int(mon.substitute, 0) > 0
     or not Effects.protectChance(self.rng, mon.protectCount) then
    mon.protectCount = 0
    -- ProtectChance's AnimateFailedMove: no clip (K22).
    self:_noAnim()
    self:_say("But it failed!")
    return
  end
  mon.protectCount = min(255, int(mon.protectCount, 0) + 1)
  if effectId == Effects.ENDURE then
    mon.endure = true
    self:_say(nameOf(mon) .. "\nbraced itself!")
  else
    mon.protect = true
    self:_say(nameOf(mon) .. "\nPROTECTED itself!")
  end
end

-- BattleCommand_StartRain / StartSun / StartSandstorm: the weather and its
-- five turns, whatever stood before -- but a SANDSTORM into a sandstorm
-- fails ("But it failed!").
function Battle:_startWeather(effectId)
  local kind = Effects.WEATHER_OF[effectId]
  if kind == "sandstorm" and self:_weatherKind() == "sandstorm" then
    self:_noAnim()
    self:_say("But it failed!")
    return
  end
  self.weather = { kind = kind, turns = Effects.WEATHER_TURNS }
  self:_say(Effects.WEATHER_LINES[kind].start)
end

-- BattleCommand_TimeBasedHealContinue (MORNING SUN / SYNTHESIS / MOONLIGHT):
-- "<USER>'s HP is full!" at full HP; otherwise Effects.timeHealAmount -- the
-- time of day never asked in a link fight, and read as the move's own when
-- the fight was given none (`timeOfDay`) -- and "<USER> regained health!".
function Battle:_timeHeal(fighter, mon, effectId)
  if mon.hp >= mon.maxHp then
    -- AnimateFailedMove (K22).
    self:_noAnim()
    self:_say(nameOf(mon) .. "'s\nHP is full!")
    return
  end
  local timeMatches = M.LINK_MODES[self.mode] == true or self.timeOfDay == nil
    or self.timeOfDay == Effects.HEAL_TIME[effectId]
  self:_heal(fighter, mon, Effects.timeHealAmount(mon.maxHp, timeMatches, self:_weatherKind()))
  self:_say(nameOf(mon) .. "\nregained health!")
end

-- ------------------------------------------------------------------
-- the status and field scripts Turn runs itself (wave 4, R2d)
-- ------------------------------------------------------------------

-- Whether a foe's MEAN LOOK / SPIDER WEB holds this seat: the foe's own
-- SUBSTATUS_CANT_RUN ("the opponent can't run", BattleCommand_ArenaTrap),
-- widened to a field by the seat it aimed at (`meanLook.slot`).  Read where
-- the cart reads the opponent's bit: BattleMenu_PKMN's `.check_trapped` (no
-- switch), TryRunningFromBattle (no run), BattleCommand_Teleport.  BATON PASS
-- ignores it.
function Battle:_heldBy(fighter)
  for _, foe in ipairs(self:_foes(fighter)) do
    local mon = activeMon(foe)
    if mon and mon.meanLook and mon.meanLook.slot == fighter.slot then return true end
  end
  return false
end

-- NewBattleMonStatus's / NewEnemyMonStatus's `res SUBSTATUS_CANT_RUN` on the
-- opponent: a send-out at `slot` (a switch, a faint's successor -- never
-- BATON PASS, which calls neither) ends every hold aimed at that seat.
function Battle:_releaseHolds(slot)
  for _, fighter in ipairs(self.fighters) do
    local mon = activeMon(fighter)
    if mon and mon.meanLook and mon.meanLook.slot == slot then mon.meanLook = nil end
  end
end

-- BreakAttraction (engine/battle/core.asm), at every send-out and in
-- ResetBatonPassStatus: both battlers' SUBSTATUS_IN_LOVE off -- widened to a
-- field, every monster in love with the seat at `slot` (whose own love left
-- with it, `_clearSubstatus`).
function Battle:_breakAttraction(slot)
  for _, fighter in ipairs(self.fighters) do
    for _, mon in ipairs(fighter.mons) do
      if mon.inLove and mon.inLove.fromSlot == slot then mon.inLove = nil end
    end
  end
end

-- SpikesDamage (engine/battle/core.asm), after every send-out -- a switch, a
-- faint's successor (`_resolveSwitches`), BATON PASS's (`_batonPass`): the
-- side's SCREENS_SPIKES, a monster with neither battle type FLYING (`cp
-- FLYING` on both type bytes), "<USER>'s hurt by SPIKES!" and GetEighthMaxHP
-- (Items.eighth) straight off the HP.  SpikesDamage checks nothing after
-- (wave 5): a monster it takes to 0 HP stands there (`standing`) until the
-- cart's next faint check finds it (`_checkFaints`) -- docs/
-- bugs_and_glitches.md, "Perish Song and Spikes can leave a Pokémon with 0 HP
-- and not faint".
function Battle:_spikesDamage(fighter, mon)
  if not self.screens[fighter.side].spikes or not mon or mon.hp <= 0 then return end
  if self.flyingType ~= nil and hasType(mon, self.flyingType) then return end
  self:_say(nameOf(mon) .. "'s\nhurt by SPIKES!")
  self:_damage(fighter, mon, Items.eighth(mon.maxHp), nil, true, true)
  if mon.hp <= 0 then mon.standing = true end
end

-- BattleCommand_Spikes (move_effects/spikes.asm): no `checkhit`; SPIKES
-- already down on the foe's side fail (FailMove: "But it failed!"), else
-- SCREENS_SPIKES there -- "SPIKES scattered all around <TARGET>!".
function Battle:_spikes(fighter, defender)
  local screens = self.screens[fighter.side == "a" and "b" or "a"]
  if screens.spikes then
    self:_noAnim()
    self:_say(Effects.failMoveLine(defender))
    return
  end
  screens.spikes = true
  self:_say("SPIKES scattered\nall around\n" .. nameOf(defender) .. "!")
end

-- BattleCommand_ClearHazards (move_effects/rapid_spin.asm), RAPID SPIN's
-- command after its hit: the user's SUBSTATUS_LEECH_SEED ("<USER> shed LEECH
-- SEED!"), its side's SCREENS_SPIKES ("<USER> blew away SPIKES!") and the
-- wrap count holding it (wPlayerWrapCount -- "<USER> was released by
-- <TARGET>!", the trapper when it is on the field).
function Battle:_clearHazards(fighter, mon, defender)
  if mon.hp <= 0 then return end
  if mon.leechSeed then
    mon.leechSeed = nil
    self:_say(nameOf(mon) .. "\nshed LEECH SEED!")
  end
  local screens = self.screens[fighter.side]
  if screens.spikes then
    screens.spikes = false
    self:_say(nameOf(mon) .. "\nblew away SPIKES!")
  end
  if mon.trapped and int(mon.trapped.turns, 0) > 0 then
    local from = mon.trapped.fromSlot and self:_fighterAtSlot(mon.trapped.fromSlot)
    local by = from and activeMon(from) or defender
    mon.trapped = nil
    self:_say(nameOf(mon) .. "\nwas released by\n" .. nameOf(by) .. "!")
  end
end

-- BattleCommand_HealBell (move_effects/heal_bell.asm): no `checkhit`, no
-- check at all -- the user's SUBSTATUS_NIGHTMARE off, its battle status and
-- every party status on its side (all PARTY_LENGTH structs, the fainted ones
-- too) cleared, "A bell chimed!", and CalcPlayerStats's rebuild.  Each cured
-- member is a `status` event with no token -- a cure -- naming its party
-- index (`mon`), so the client can write the bench's home too.  The cart
-- leaves SUBSTATUS_TOXIC set (wave 5): a badly poisoned user keeps the bit
-- and its count with no status (`toxicLatent`), so a later PSN or BRN ticks
-- on that count (`_residualFor`) until a send-out, REST or a cure item
-- clears it.
function Battle:_healBell(fighter, mon)
  mon.nightmare = nil
  if mon.status == "toxic" then mon.toxicLatent = true end
  for i, member in ipairs(fighter.mons) do
    if member.status then
      member.status, member.statusTurns = nil, 0
      self:_emit("status", { slot = fighter.slot, side = fighter.side, mon = i - 1,
                             text = member.species .. "'s status was healed" })
    end
  end
  Effects.dropSnap(mon)
  self:_say("A bell chimed!")
end

-- BattleCommand_PerishSong (move_effects/perish_song.asm): no `checkhit`;
-- every monster on the field (the user and its foe -- all four in a 2v2,
-- Haze's reach) with no count yet gets PERISH_COUNT; when every one already
-- has one, "But it failed!".  "Both POKéMON will faint in 3 turns!"
-- (StartPerishText) whatever the field.  The count is the monster's: BATON
-- PASS hands it on, a switch-out ends it (`_clearSubstatus`).
function Battle:_perishSong()
  local field = self:_fieldMons()
  local fresh = false
  for _, member in ipairs(field) do
    if not member.perish then fresh = true end
  end
  if not fresh then
    self:_noAnim()
    self:_say("But it failed!")
    return
  end
  for _, member in ipairs(field) do
    if not member.perish then member.perish = M.PERISH_COUNT end
  end
  self:_say("Both POKéMON will\nfaint in 3 turns!")
end

-- HandlePerishSong (engine/battle/core.asm:1156-1206), after HandleWrap in
-- the faint-checked block: player then enemy -- every seat in field order --
-- a monster with a count loses one, "<USER>'s PERISH count is <n>!", and at
-- 0 its HP is set to 0 (no substitute asked).  Nothing faints in it (wave
-- 5): every count is told first, and the CheckFaint after it faints the ones
-- at 0 (`_resolveResiduals`' `_checkFaints`).
function Battle:_perishTick()
  for _, fighter in ipairs(self.fighters) do
    if self.result then return end
    local mon = activeMon(fighter)
    if mon and mon.perish then
      mon.perish = mon.perish - 1
      self:_say(nameOf(mon) .. "'s\nPERISH count is " .. mon.perish .. "!")
      if mon.perish <= 0 then
        mon.perish = nil
        if mon.hp > 0 then self:_damage(fighter, mon, mon.hp, nil, true, true) end
        mon.standing = true
      end
    end
  end
end

-- HandleEncore (engine/battle/core.asm:702-757), the last of the between-turn
-- routines: player then enemy -- every seat in field order -- an encored
-- monster's count loses one, and the ENCORE ends ("<TARGET>'s ENCORE ended!",
-- the encored monster's name) at 0 or when the encored move has no PP left.
function Battle:_encoreTick()
  for _, fighter in ipairs(self.fighters) do
    local mon = activeMon(fighter)
    local encore = mon and mon.encore
    if encore then
      encore.turns = encore.turns - 1
      local slot = mon.moves[encore.moveIndex]
      if encore.turns <= 0 or not slot or int(slot.pp, 0) <= 0 then
        mon.encore = nil
        self:_say(nameOf(mon) .. "'s\nENCORE ended!")
      end
    end
  end
end

-- BattleCommand_Encore (move_effects/encore.asm), after `checkhit`: the
-- target's LAST_MOVE (`lastMove`, what it last used -- not the counter move a
-- send-out clears) missing, STRUGGLE, ENCORE or MIRROR MOVE, no slot holding
-- it, that slot with no PP, wAttackMissed, and an ENCORE already running --
-- each PrintDidntAffect2.  Otherwise SUBSTATUS_ENCORED and BattleRandom & 3,
-- plus 3 (3..6 turns, `_encoreTick`); a target that has not moved yet this
-- turn (CheckOpponentWentFirst) uses that move now -- its FIGHT is rewritten
-- to the slot, the turn order standing -- and every later FIGHT it chooses is
-- that move (`_normaliseChoice`, `_autoChoice`).  "<TARGET> got an ENCORE!".
function Battle:_encore(fighter, target, defender, missed)
  local last = defender.lastMove
  local key = last and Effects.moveKey(last) or nil
  local index = nil
  if key then
    for i = 1, #defender.moves do
      if Effects.moveKey(defender.moves[i]) == key then index = i; break end
    end
  end
  if missed or not key or key == "STRUGGLE" or key == "ENCORE" or key == "MIRROR_MOVE"
     or not index or int(defender.moves[index].pp, 0) <= 0 or defender.encore then
    self:_noAnim()
    self:_say(Effects.didntAffectLine(defender))
    return
  end
  defender.encore = { moveIndex = index, turns = M.ENCORE_MIN + self.rng:byte() % 4 }
  local choice = target.choice
  if not self:_wentFirst(target, fighter) and choice and choice.action == "fight"
     and not target.forced and not choice.bideStore and not choice.bideRelease then
    choice.move = index
  end
  self:_say(nameOf(defender) .. "\ngot an ENCORE!")
end

-- BattleCommand_PainSplit (move_effects/pain_split.asm), after `checkhit`:
-- wAttackMissed or a substitute fails it (PrintDidntAffect2); otherwise the
-- two HPs summed and halved, and each bar set to that or its own max HP if
-- lower -- the player's first, then the enemy's (field order here) --
-- wCurDamage zeroed (ResetDamage), "The battlers shared pain!".  No
-- substitute of the user's and no Focus Band is asked; nobody faints.
function Battle:_painSplit(fighter, mon, target, defender, missed)
  if missed or int(defender.substitute, 0) > 0 then
    self:_noAnim()
    self:_say(Effects.didntAffectLine(defender))
    return
  end
  local share = floor((mon.hp + defender.hp) / 2)
  local order = { { fighter, mon }, { target, defender } }
  if fighter.side ~= "a" then order = { { target, defender }, { fighter, mon } } end
  for _, pair in ipairs(order) do
    local seat, member = pair[1], pair[2]
    local want = min(share, member.maxHp)
    if want < member.hp then
      self:_damage(seat, member, member.hp - want, nil, true)
    elseif want > member.hp then
      self:_heal(seat, member, want - member.hp)
    end
  end
  self.curDamage = 0
  self:_say("The battlers\nshared pain!")
end

-- BattleCommand_Conversion2 (move_effects/conversion2.asm), after
-- `checkhit`: wAttackMissed, no LAST_COUNTER_MOVE of the target's, or a move
-- of CURSE_TYPE, fail (FailMove: "But it failed!").  Otherwise
-- BattleRandom & 31 (`maskbits TYPES_END`) is a type NUMBER, redrawn in the
-- UNUSED_TYPES gap (10..19, CURSE_TYPE among it) and past TYPES_END, and
-- again until that type resists the move's type -- the chart cell under 100
-- (`cp EFFECTIVE / jr nc, .loop`), read through `_matchupCell` (the user
-- identified skips the Foresight rows) -- and both the user's types become
-- it: "<USER> transformed into the <TYPE>-type!".  A type the ruleset's
-- `typeIds` does not name has no cell and is redrawn; a ruleset where none
-- can resist (the cart would loop forever) fails without drawing.
function Battle:_conversion2(fighter, mon, defender, missed)
  local last = defender.lastCounterMove
  local moveType = nil
  if last == STRUGGLE then
    moveType = self.normalType
  elseif last then
    moveType = max(0, int(last.type, 0))
  end
  local function resisting(number)
    if number >= M.UNUSED_TYPES and number < M.UNUSED_TYPES_END then return nil end
    local name = M.CART_TYPES[number]
    local index = name and typeIndexOf(self.typeIds, name)
    if index == nil then return nil end
    if self:_matchupCell(moveType, index, mon) < 100 then return index end
    return nil
  end
  local possible = false
  if not missed and moveType ~= nil and self:_typeIdOf(moveType) ~= "CURSE_TYPE" then
    for number = 0, M.TYPES_END - 1 do
      if resisting(number) ~= nil then possible = true; break end
    end
  end
  if not possible then
    self:_noAnim()
    self:_say(Effects.failMoveLine(defender))
    return
  end
  local pick, picked = nil, nil
  for _ = 1, M.REDRAW_LIMIT do
    local number = self.rng:byte() % 32
    if number < M.TYPES_END then
      local index = resisting(number)
      if index ~= nil then pick, picked = index, M.CART_TYPES[number]; break end
    end
  end
  if pick == nil then
    self:_noAnim()
    self:_say(Effects.failMoveLine(defender))
    return
  end
  mon.types = { pick }
  self:_say(nameOf(mon) .. "\ntransformed into\nthe "
    .. (M.CART_TYPE_NAMES[picked] or picked) .. "-type!")
end

-- BattleCommand_ForceSwitch (pokecrystal engine/battle/effect_commands.asm,
-- pokegold the same; wave 5), ROAR's and WHIRLWIND's command after `checkhit`.
-- (The battle types it also fails in -- the shiny GYARADOS, the trap, CELEBI,
-- SUICUNE -- are no mode here.)  wAttackMissed fails it: "But it failed!".
--
--   * A wild fight (wBattleMode WILDMON, either way round): a user whose
--     level is not below its target's sends the target off; one below draws
--     BattleRandom until a byte under the two levels' sum plus 1, and the
--     target goes when that byte is not below its level / 4, else "But it
--     failed!".  wForcedSwitch and SetBattleDraw end the fight: "<TARGET>
--     fled in fear!" for ROAR (the move struct's animation, by id), "<TARGET>
--     was blown away!" for the rest -- the target's seat leaves, as a run
--     (`_concedeRun`; Gold's escape is a draw, which pays no PAY DAY).
--   * Any other fight (a trainer's, a link battle): no other living monster
--     on the target's side (FindAliveEnemyMons / CheckPlayerHasMonToSwitchTo),
--     or a target that did not move before the user (wEnemyGoesFirst: ROAR's
--     priority puts it last, and used first it fails) -- "But it failed!".
--     Otherwise BattleRandom & 7 is a party index, redrawn past the party's
--     count, on the monster out and on a fainted one, and that one is sent
--     out (ForceEnemySwitch / SwitchPlayerMon: `_sendOut`'s NewBattleMonStatus,
--     stat levels, BreakAttraction, the participants), "<NEW> was dragged
--     out!" (DraggedOutText, the turn set to the target's side), then
--     SpikesDamage.  The monster dragged out does not act this turn.
function Battle:_forceSwitch(fighter, mon, target, defender, move, missed)
  if missed then
    self:_noAnim()
    self:_say("But it failed!")
    return
  end
  if Effects.isWildMode(self.mode) then
    local escapes = true
    if mon.level < defender.level then
      local cap = mon.level + defender.level + 1
      local byte = 0
      for _ = 1, M.REDRAW_LIMIT do
        byte = self.rng:byte()
        if byte < cap then break end
      end
      escapes = byte >= floor(defender.level / 4)
    end
    if not escapes then
      self:_noAnim()
      self:_say("But it failed!")
      return
    end
    local roar = Effects.moveKey(move) == "ROAR"
    self:_say(nameOf(defender) .. (roar and "\nfled in fear!" or "\nwas blown away!"))
    self:_concedeRun(target)
    return
  end
  local count = #target.mons
  local other = false
  for i = 1, count do
    if i ~= target.active and target.mons[i].hp > 0 then other = true; break end
  end
  if not other or not self:_wentFirst(target, fighter) then
    self:_noAnim()
    self:_say("But it failed!")
    return
  end
  local pick = nil
  for _ = 1, M.REDRAW_LIMIT do
    local index = (self.rng:byte() % 8) + 1
    if index <= count and index ~= target.active and target.mons[index].hp > 0 then
      pick = index
      break
    end
  end
  if not pick then
    self:_noAnim()
    self:_say("But it failed!")
    return
  end
  local incoming = self:_sendOut(target, pick)
  -- DraggedOutText, "<USER>\nwas dragged out!" -- the turn switched to the
  -- side that took the newcomer in: its mark.
  self:_say(nameOf(incoming) .. "\nwas dragged out!")
  self:_spikesDamage(target, incoming)
end

-- BattleCommand_Conversion (move_effects/conversion.asm, pokegold the same;
-- wave 5): no `checkhit`.  The types of the user's battle moves (the copies
-- under TRANSFORM), up to the first empty slot, go into a buffer that three
-- $ff bytes close; a move of CURSE_TYPE, and one of either of the user's
-- types (a single-typed monster's two type bytes are the same one), is never
-- a pick.  None left -- "But it failed!" (PrintButItFailed, drawing nothing).
-- Otherwise BattleRandom & 3 (`maskbits NUM_MOVES`) is a buffer index,
-- redrawn on a $ff (past the last move), a CURSE_TYPE or one of the user's
-- types, and both type bytes become the move's type: "<USER> transformed
-- into the <TYPE>-type!" (TransformedTypeText, GetTypeName).  Red's rule --
-- the foe's first type -- was the referee's until now.  A type the ruleset's
-- `typeIds` does not name prints its chart index.
function Battle:_conversion(mon)
  local userTypes = { mon.types[1], mon.types[2] or mon.types[1] }
  local function eligible(move)
    if not move then return false end
    local t = max(0, int(move.type, 0))
    if self:_typeIdOf(t) == "CURSE_TYPE" then return false end
    return t ~= userTypes[1] and t ~= userTypes[2]
  end
  local count = min(4, #mon.moves)
  local possible = false
  for i = 1, count do
    if eligible(mon.moves[i]) then possible = true; break end
  end
  if not possible then
    self:_noAnim()
    self:_say("But it failed!")
    return
  end
  local pick = nil
  for _ = 1, M.REDRAW_LIMIT do
    local index = (self.rng:byte() % 4) + 1
    if index <= count and eligible(mon.moves[index]) then
      pick = max(0, int(mon.moves[index].type, 0))
      break
    end
  end
  if pick == nil then
    self:_noAnim()
    self:_say("But it failed!")
    return
  end
  mon.types = { pick }
  local id = self:_typeIdOf(pick)
  local name = id and M.typeNameOf(id) or tostring(pick)
  self:_say(nameOf(mon) .. "\ntransformed into\nthe " .. name .. "-type!")
end

-- BattleCommand_Teleport (move_effects/teleport.asm): no `checkhit`.  The
-- user held by a foe's MEAN LOOK (the opponent's SUBSTATUS_CANT_RUN) and any
-- fight but a wild one (a trainer's or a link battle: wBattleMode) fail ("But
-- it failed!").  Otherwise a user whose level is not below its foe's flees;
-- one below draws BattleRandom until a byte under the two levels' sum plus 1,
-- and the player's monster flees when it is not below its foe's level / 4 --
-- the wild monster always flees, having drawn it (docs/bugs_and_glitches.md,
-- "Wild Pokémon can always Teleport regardless of level difference") --
-- "<USER> fled from battle!", and the fight ends as a run (`_concedeRun`).
function Battle:_teleport(fighter, mon, defender)
  if self:_heldBy(fighter) or not Effects.isWildMode(self.mode) then
    self:_noAnim()
    self:_say("But it failed!")
    return
  end
  local escapes = true
  if mon.level < defender.level then
    local cap = mon.level + defender.level + 1
    local byte = 0
    for _ = 1, M.REDRAW_LIMIT do
      byte = self.rng:byte()
      if byte < cap then break end
    end
    if not isWildSeat(self.mode, fighter) then
      escapes = byte >= floor(defender.level / 4)
    end
  end
  if not escapes then
    self:_noAnim()
    self:_say("But it failed!")
    return
  end
  self:_say(nameOf(mon) .. "\nfled from battle!")
  self:_concedeRun(fighter)
end

-- BattleCommand_Sketch (move_effects/sketch.asm): ClearLastMove first; a
-- link battle (LINK_MODES) is "But nothing happened"; then a substitute, a
-- TRANSFORMED target (the cart's bug: it asks the opponent, not the user --
-- docs/bugs_and_glitches.md, "A Transformed Pokémon can use Sketch"), no
-- LAST_COUNTER_MOVE of the target's or STRUGGLE, and a move the user already
-- knows fail (PrintDidntAffect).  The move takes the user's SKETCH slot
-- (`.find_sketch`, from the last slot back) with its base PP (the move's row,
-- read off the copy's own max PP less its PP Ups: Effects.basePp) -- in the
-- battle struct and, permanently, in the party struct at that same index
-- (wWildMonMoves for a wild one): a `moves` event with the party index, which
-- the client writes home.  A transformed user's battle list is the copies, so
-- the party write lands in the list Transform put aside (the bug's reach) and
-- is told when Transform is undone (`ppTouched`); the overlay is published
-- now.  "<USER> SKETCHED <MOVE>!".
function Battle:_sketch(fighter, mon, target, defender)
  mon.lastCounterMove = nil
  mon.lastMove = nil
  mon.lastMoveIndex = 0
  if M.LINK_MODES[self.mode] then
    self:_noAnim()
    self:_say("But nothing\nhappened.")
    return
  end
  local last = defender.lastCounterMove
  local key = last and Effects.moveKey(last) or nil
  local slot = nil
  local ok = int(defender.substitute, 0) <= 0 and not defender.transformed
    and key ~= nil and key ~= "STRUGGLE"
  if ok then
    for i = 1, #mon.moves do
      if Effects.moveKey(mon.moves[i]) == key then ok = false end
    end
  end
  if ok then
    -- `cp SKETCH` by id, or a modded move with Sketch's own command.
    for i = #mon.moves, 1, -1 do
      local m = mon.moves[i]
      if Effects.moveKey(m) == "SKETCH" or int(m.effect, 0) == Effects.SKETCH then
        slot = i
        break
      end
    end
  end
  if not slot then
    self:_noAnim()
    self:_say(Effects.didntAffectLine(defender))
    return
  end
  local row = Effects.copyMoveRow(last)
  local pp = Effects.basePp(last)
  row.pp, row.maxPp, row.ppUps = pp, pp, nil
  mon.moves[slot] = row
  local saved = mon.transformed and mon.preTransform or nil
  if saved then
    -- The party struct's slot at that index -- an empty one past its last
    -- move is the next one (a list here has no holes).
    saved.moves[min(slot, #saved.moves + 1)] = Effects.copyMoveRow(row)
    saved.ppTouched = true
    self:_emitMoves(fighter, mon)
  else
    self:_emitMoves(fighter, mon, self:_partyIndex(fighter, mon))
  end
  self:_say(nameOf(mon) .. "\nSKETCHED\n" .. moveLabel(row) .. "!")
end

-- BattleCommand_BatonPass (move_effects/baton_pass.asm): no `checkhit`.  A
-- wild monster (wBattleMode WILDMON) and a seat with no other monster able to
-- fight (CheckAnyOtherAlive*Mons) fail ("But it failed!").  The player picks
-- the successor in the party menu (ForcePickSwitchMonInBattle), which a
-- mediated fight asks up front -- the FIGHT choice's `pass`, a party index,
-- Gen 3's contract -- and a computer trainer's is its AI's: `.Enemy` clears
-- wEnemySwitchMonIndex and runs EnemySwitch_SetMode, whose
-- CheckWhetherSwitchmonIsPredetermined finds none, so
-- FindMonInOTPartyToSwitchIntoBattle picks (`_aiReplacement`, contract K16 --
-- its `.loop5` bytes and the player's move-struct type included).  For a
-- player's seat where none was named, or the one named cannot fight, the
-- referee picks as a timed-out player's faint successor (the best
-- super-effective bench, else the first living).  The side's
-- wPlayerTurnsTaken / wPlayerUsedMoves are not NewBattleMonStatus's to clear
-- here: the successor takes them over.  Then PassedBattleMonEntrance (no NewBattleMonStatus, no
-- PURSUIT): the stat levels, the substitute and its HP, and SubStatus1-5
-- stay with the side -- confusion, FOCUS ENERGY, MIST, X ACCURACY, LEECH SEED,
-- CURSE, MEAN LOOK (the user's hold, and every hold on this seat),
-- PERISH SONG's count, LOCK-ON, FORESIGHT, DEFENSE CURL, MINIMIZE, Rage,
-- SUBSTATUS_TOXIC with wPlayerToxicCount (a poisoned successor is badly
-- poisoned on the passed count; any other carries the bit with its own
-- status -- `toxicLatent`, wave 5 -- so a burn, or a PSN it catches later,
-- ticks on that count) and NIGHTMARE (kept only if the successor sleeps) -- and
-- ResetBatonPassStatus takes Disable, both sides' love, TRANSFORMED, ENCORED,
-- the user's LAST_MOVE and both sides' wrap counts; SendOutPlayerMon / the
-- computer's ResetEnemyBattleVars take both sides' counter moves (FX-R2: a
-- foe's MIRROR MOVE copies nothing after a pass).  The successor's battle
-- stats are InitBattleMon's status and badge then the passed levels ("pass";
-- the computer's LoadEnemyMon, "load"), and SpikesDamage follows.
function Battle:_batonPass(fighter, mon)
  local choice = fighter.choice
  local outIndex = fighter.active
  local dest = nil
  if isTrainerSeat(self.mode, fighter) then
    if firstLiving(fighter.mons, outIndex) then dest = self:_aiReplacement(fighter) end
  elseif not isWildSeat(self.mode, fighter) then
    local named = choice and choice.pass
    local pick = named and fighter.mons[named]
    if pick and pick.hp > 0 and named ~= outIndex then dest = named end
    if not dest then
      local foe = self:_firstLivingFoe(fighter)
      dest = self:_onOwnTypes("_bestSeBench", fighter, foe and activeMon(foe))
        or firstLiving(fighter.mons, outIndex)
    end
  end
  self:_markLastMove(mon, choice and choice.move)
  if not dest then
    -- FailedBatonPass: AnimateFailedMove (K22).
    self:_noAnim()
    self:_say("But it failed!")
    return
  end
  local incoming = fighter.mons[dest]
  local passed = {
    stages = {}, substitute = mon.substitute, confusion = mon.confusion,
    focusEnergy = mon.focusEnergy, mist = mon.mist, xAccuracy = mon.xAccuracy,
    leechSeed = mon.leechSeed, cursed = mon.cursed, meanLook = mon.meanLook,
    perish = mon.perish, lockOn = mon.lockOn, identified = mon.identified,
    curled = mon.curled, minimized = mon.minimized, raging = mon.raging,
    rageCounter = mon.rageCounter, nightmare = mon.nightmare,
    toxic = (mon.status == "toxic" or mon.toxicLatent == true) and mon.toxicCounter or nil,
  }
  for key, value in pairs(mon.stages) do passed.stages[key] = value end
  -- The one leaving goes back to the party with nothing of the field on it.
  local touched = self:_clearSubstatus(mon)
  Effects.resetStages(mon)
  mon.substitute = 0
  mon.mist, mon.focusEnergy, mon.xAccuracy = false, false, false
  mon.leechSeed, mon.disable, mon.trapped = nil, nil, nil
  mon.minimized, mon.raging, mon.rageCounter = false, false, 0
  mon.charging, mon.invulnerable, mon.thrashing, mon.bide = nil, false, nil, nil
  fighter.active = dest
  self:_refield(fighter)
  -- The one arriving starts clean, then takes what the side passed.
  incoming.charging, incoming.invulnerable, incoming.thrashing = nil, false, nil
  incoming.bide, incoming.trapped, incoming.disable = nil, nil, nil
  self:_clearSubstatus(incoming)
  -- The pass's send-out is a send-out: the player's PassedBattleMonEntrance
  -- runs SendOutPlayerMon and the computer's EnemySwitch_SetMode runs
  -- ResetEnemyBattleVars, each zeroing BOTH wLastPlayerCounterMove and
  -- wLastEnemyCounterMove -- so a foe's MIRROR MOVE after the pass finds
  -- nothing (not BATON PASS), and neither do DISABLE, SKETCH, CONVERSION2 or
  -- COUNTER (FX-R2).
  incoming.lastCounterMove = nil
  self:_forgetFoesLastMoves(fighter)
  incoming.stages = passed.stages
  incoming.substitute = passed.substitute
  incoming.confusion = passed.confusion
  incoming.focusEnergy, incoming.mist = passed.focusEnergy, passed.mist
  incoming.xAccuracy, incoming.leechSeed = passed.xAccuracy, passed.leechSeed
  incoming.cursed, incoming.meanLook = passed.cursed, passed.meanLook
  incoming.perish, incoming.lockOn = passed.perish, passed.lockOn
  incoming.identified, incoming.curled = passed.identified, passed.curled
  incoming.minimized, incoming.raging = passed.minimized, passed.raging
  incoming.rageCounter = passed.rageCounter
  incoming.turnsTaken, incoming.usedMoves = mon.turnsTaken, mon.usedMoves
  incoming.structType = mon.structType
  mon.usedMoves, mon.structType = nil, nil
  if passed.toxic and incoming.status == "poison" then
    incoming.status = "toxic"
    incoming.toxicCounter = passed.toxic
  elseif passed.toxic then
    incoming.toxicLatent = true
    incoming.toxicCounter = passed.toxic
  end
  if incoming.status == "sleep" then incoming.nightmare = passed.nightmare end
  self:_breakAttraction(fighter.slot)
  self:_clearTrapsFrom(fighter.slot)
  local order = isComputerSeat(self.mode, fighter) and "load" or "pass"
  Effects.snapStats(incoming, fighter.badges, Effects.calcStats(incoming, fighter.badges, order))
  self:_emit("switch", { slot = fighter.slot, side = fighter.side,
                         text = incoming.species, speciesId = incoming.speciesId,
                         level = incoming.level, mon = dest - 1 })
  self:_emit("send", { slot = fighter.slot, side = fighter.side,
                       hp = incoming.hp, maxHp = incoming.maxHp,
                       text = incoming.species,
                       speciesId = incoming.speciesId, level = incoming.level,
                       mon = dest - 1,
                       status = incoming.status and M.STATUS_TO_WIRE[incoming.status] or nil,
                       confused = (incoming.confusion and incoming.confusion > 0) and 1 or nil })
  if touched then self:_emitMoves(fighter, mon, outIndex) end
  self:_spikesDamage(fighter, incoming)
end

-- BattleCommand_RolloutPower (move_effects/rollout.asm): nothing for a
-- sleeping user (SLEEP TALK's call); a miss ends the roll (SUBSTATUS_ROLLOUT
-- off -- the next use starts at 0 again); a hit counts a roll, keeps rolling
-- below MAX_ROLLOUT_COUNT (5), and doubles the damage once per roll after the
-- first, once more for a DEFENSE CURL (SUBSTATUS_CURLED).
function Battle:_rolloutPower(mon, damage, missed)
  local roll = mon.rollout
  if mon.status == "sleep" or not roll then return damage end
  if missed then
    roll.active = false
    return damage
  end
  roll.count = roll.count + 1
  roll.active = roll.count < Effects.ROLLOUT_MAX
  return Damage.doubleTimes(damage, roll.count - 1 + (mon.curled and 1 or 0))
end

-- BattleCommand_FuryCutter (move_effects/fury_cutter.asm): a miss resets the
-- count; a hit counts one more (a byte) and doubles the damage once per use
-- in a row after the first, five uses' worth at most (16x) -- a count wrapped
-- to 0 doubles 255 times, which pins $ffff.
function Battle:_furyCutter(mon, damage, missed)
  if missed then
    mon.furyCutter = 0
    return damage
  end
  mon.furyCutter = (int(mon.furyCutter, 0) + 1) % 256
  local b = mon.furyCutter
  if b >= 6 then b = 5 end
  return Damage.doubleTimes(damage, (b == 0) and 255 or (b - 1))
end

-- One place where HP comes off, so the faint that follows can never be
-- forgotten at one of the call sites.  `ignoreSubstitute` is the cart's
-- DoPlayerDamage / DoEnemyDamage `c` flag: the confusion self-hit sets it, so
-- the damage reaches the HP behind the user's own substitute -- and so does
-- every SubtractHPFromUser (recoil, poison, burn, LEECH SEED, a wrap), which
-- never looks at one.  Bide's store is `_strike`'s: only a move's hit feeds it.
-- `holdFaint` (wave 5): a knockout leaves the monster standing at 0 HP for a
-- later check to faint, as the cart's checkfaint does -- and so does every
-- knockout while `self.holdFaints` is up (contract K19: a seat's whole turn,
-- `_resolveFights` / `_pursue`), where HasEnemyFainted / HasPlayerFainted
-- after the turn routine (`_checkFaints`) faint it, past the move's tail.
function Battle:_damage(fighter, mon, amount, status, ignoreSubstitute, holdFaint)
  amount = max(0, int(amount, 0))

  if amount > 0 and not ignoreSubstitute and mon.substitute and mon.substitute > 0 then
    -- DoSubstituteDamage (effect_commands.asm): SubTookDamageText on every
    -- hit the doll takes, SubFadedText when it breaks (wave 5's lines).
    self:_say("The SUBSTITUTE\ntook damage for\n" .. nameOf(mon) .. "!")
    if amount >= mon.substitute then
      mon.substitute = 0
      self:_say(nameOf(mon) .. "'s\nSUBSTITUTE faded!")
    else
      mon.substitute = mon.substitute - amount
    end
    self:_emit("damage", {
      slot = fighter.slot, side = fighter.side,
      amount = amount, hp = mon.hp,
      status = status and M.STATUS_TO_WIRE[status] or nil,
    })
    return
  end

  if amount > mon.hp then amount = mon.hp end

  mon.hp = mon.hp - amount

  self:_emit("damage", {
    slot = fighter.slot, side = fighter.side,
    amount = amount, hp = mon.hp,
    status = status and M.STATUS_TO_WIRE[status] or nil,
  })

  if mon.hp <= 0 then
    if holdFaint or self.holdFaints then
      mon.standing = true
    else
      self:_faint(fighter, mon)
    end
  end
end

function Battle:_heal(fighter, mon, amount, bench)
  amount = max(0, int(amount, 0))
  if amount <= 0 then return end
  local before = mon.hp
  mon.hp = min(mon.maxHp, mon.hp + amount)
  local gained = mon.hp - before
  if gained <= 0 then return end
  self:_emit("drain", {
    slot = fighter.slot, side = fighter.side,
    amount = gained, hp = mon.hp, mon = bench,
  })
end

-- ------------------------------------------------------------------
-- participation (who fought the monster that fell)
-- ------------------------------------------------------------------
--
-- Ported from the Gen 1 twin (src/BattleSim/Turn.lua), which mirrors
-- gen1recomp's own `BattleState:markParticipant` / `awardExp`.  Gen 2 keeps the
-- same bookkeeping -- `wPartyGainExpFlags` survives into Gold unchanged and
-- `src/battle/gen2/Battle.lua:awardExperience` walks the same set -- so this is
-- the Gen 1 machinery verbatim rather than a second derivation.  Where Gen 2
-- genuinely differs is in what a *share is worth* (its own stat exp, the Exp
-- Share halved pass, the traded and Lucky Egg boosts), and none of that is here:
-- the referee announces facts, the client prices them.
--
--   * set on send-out -- battle start, a voluntary switch, a post-faint
--     replacement, and again when the seat opposite sends its next one out.
--   * cleared when the foe changes: the set is per enemy MONSTER, not per
--     battle.
--   * dropped on its own faint (`_unfield`), so a participant that died before
--     the KO is neither paid NOR counted in the divisor.
--   * ...and the send-out's own mark lands a turn late here, because a seat is
--     *asked* for its replacement rather than just sending one.  It is taken at
--     the faint, against the field the faint happened on, and held in
--     `fighter.pendingFought` until `_refield` fields the successor.
--
-- Keys are strings so the two runtimes agree on membership without agreeing on
-- table iteration order -- nothing ever walks this table, it is only ever asked.
local function foughtKey(slot, index)
  return slot .. ":" .. index
end

-- This seat's monster just changed (battle start, switch, replacement).
--
-- Its own set resets, then the currently standing opposition marks into it --
-- and the incoming monster marks into each of THEIR sets: a switch-in joins the
-- standing foe's participants.  A foe of ours that is mid-replacement (nothing
-- out) is neither read nor written, the same way the engine has no enemy to
-- mark against.
function Battle:_refield(fighter)
  fighter.fought = {}
  local mine = activeMon(fighter) and fighter.active or nil
  local foes = self.bySide[fighter.side == "a" and "b" or "a"]
  for _, foe in ipairs(foes) do
    if activeMon(foe) then
      fighter.fought[foughtKey(foe.slot, foe.active)] = true
      if mine then
        foe.fought = foe.fought or {}
        foe.fought[foughtKey(fighter.slot, mine)] = true
      end
    end
  end

  -- ...and the mark the deferred send-out still owes (`_faint` explains why it
  -- is held rather than taken here): whoever was standing when the monster this
  -- one replaces went down was in against this one too.  Only this direction is
  -- owed -- the seat opposite re-derives its own set the next time it refields,
  -- exactly as the engine keeps flags on one side only.  Consumed once: a seat
  -- that refields again later starts clean.
  local pending = fighter.pendingFought
  fighter.pendingFought = nil
  if pending then
    for i = 1, #pending do fighter.fought[pending[i]] = true end
  end
end

-- Who is standing opposite this seat right now, as participation keys, in field
-- order.  A list rather than a set because it is walked: two runtimes agreeing
-- about a set they only ever ask is cheap, agreeing about one they iterate is
-- not.
function Battle:_standingOpposition(fighter)
  local keys = {}
  local foes = self.bySide[fighter.side == "a" and "b" or "a"]
  for _, foe in ipairs(foes) do
    if activeMon(foe) then keys[#keys + 1] = foughtKey(foe.slot, foe.active) end
  end
  return keys
end

-- RemoveFaintedPlayerMon: a monster that faints stops being a participant
-- anywhere, so it neither collects nor counts.
function Battle:_unfield(fighter, index)
  local key = foughtKey(fighter.slot, index)
  for _, other in ipairs(self.fighters) do
    if other.fought then other.fought[key] = nil end
    -- The held mark is reached too.  A monster that fell while the seat
    -- opposite was still choosing its replacement was never in against that
    -- replacement, so it must not be sitting in the set the successor inherits
    -- -- the same rule, one send-out earlier.
    local pending = other.pendingFought
    if pending then
      for i = #pending, 1, -1 do
        if pending[i] == key then table.remove(pending, i) end
      end
    end
  end
end

-- What a faint pays, and to whom.
--
-- **Facts, never an amount.**  This referee holds no species table -- it never
-- has and, by the legal floor this whole server is built under, never will --
-- so it cannot compute a single point of experience.  What it *can* do is state
-- the three things the formula needs and nothing else knows: which monster
-- fell, what level it was, and how many shares split it.  Each client then runs
-- its own generation's Experience over its own party, which is also the only
-- place the result can persist.  This is the same shape as the vitamin
-- writeback and the catch grant: the authority announces, the owner applies.
--
-- The mode gate is not a shortcut for the owner check, it is the rule.  A
-- seated fighter here carries a playerId whether a connection is behind it or a
-- synthetic wild / trainer seat is, so "does this seat have an owner" is not a
-- question the turn machine can ask -- but the *mode* answers it, because the
-- hub only ever seats a synthetic opponent in these three, and always on side
-- b.  1v1 and coop_pvp are left out deliberately rather than incidentally:
-- paying a player for beating another player is a farming loop, and it is not
-- what vanilla does with a link battle either.
local EXP_MODES = { wild = true, coop_wild = true, coop_npc = true }
-- The side the owners sit on in those modes; side b is the synthetic seat.
local EXP_OWNER_SIDE = "a"

-- One event per PAID monster, in seat order and then party order.
--
-- Order is load-bearing twice over: the JS twin emits the same list in the same
-- order, and a stream that differs by a permutation is a parity failure with no
-- symptom anyone could read.  `bySide` is built in roster index order and
-- `fieldSlot` is monotonic in that index, so the outer walk is a walk of slots;
-- the inner one is the party array.
--
-- `slot` stays the owning FIGHTER's field slot -- that is the ownership gate,
-- and it is what a client checks before writing to its own save.  `mon` says
-- which of that party banks the share, 0-based, because a benched participant
-- has no field slot to be named by.
--
-- The divisor is the engine's: `participants` counts every member of the set,
-- `alive` is the subset still above zero HP, and only `alive` is paid.  The two
-- numbers agree in practice because a faint already left the set (`_unfield`)
-- -- mirrored rather than collapsed so the shape stays comparable.
--
-- The empty-set fallback: with nothing flagged, the monster that is out gets
-- the whole thing.  Two seats can be out here where the engine has one, so all
-- of the standing ones share it.
--
-- No roll is drawn anywhere in here: the parity digest's rngState must not move
-- because a faint paid out.
function Battle:_awardExp(fallen, mon)
  if not EXP_MODES[self.mode] then return end
  if fallen.side == EXP_OWNER_SIDE then return end

  local fought = fallen.fought or {}
  local participants, alive = 0, {}
  for _, fighter in ipairs(self.bySide[EXP_OWNER_SIDE]) do
    for index = 1, #fighter.mons do
      if fought[foughtKey(fighter.slot, index)] then
        participants = participants + 1
        if fighter.mons[index].hp > 0 then
          alive[#alive + 1] = { fighter = fighter, index = index }
        end
      end
    end
  end

  if participants == 0 then
    for _, fighter in ipairs(self.bySide[EXP_OWNER_SIDE]) do
      if activeMon(fighter) then
        participants = participants + 1
        alive[#alive + 1] = { fighter = fighter, index = fighter.active }
      end
    end
  end
  if #alive == 0 then return end

  for _, winner in ipairs(alive) do
    self:_emit("exp", {
      slot = winner.fighter.slot,
      species = mon.species,
      speciesId = mon.speciesId,
      level = mon.level,
      participants = participants,
      mon = winner.index - 1,
    })
  end
end

-- Pay for everything the action just felled, in the order it fell.
--
-- Split from `_faint` because the engine splits it: knocking a monster *down*
-- clears its flag, and the payout is queued behind that -- so by the time
-- anybody is counted, every monster the action killed has already left the set.
-- Paying inside `_faint` instead put a self-KO'er in its own victim's payout: an
-- Explosion or a recoil that kills its user faints it *after* the target's
-- faint (`_checkFaints`, the foe's side first), so the user was still
-- standing, still flagged, and still in the divisor.
--
-- Draws nothing: the parity digest's rngState must not move because a faint
-- paid out, whenever it pays.
function Battle:_drainExp()
  local queue = self.pendingExp
  if #queue == 0 then return end
  self.pendingExp = {}
  for i = 1, #queue do self:_awardExp(queue[i].fallen, queue[i].mon) end
end

function Battle:_faint(fighter, mon)
  -- RemoveFaintedPlayerMon first: this one is out of every participation set
  -- before anything below can pay anybody, so a mon that died on the way to the
  -- KO is not in the divisor.  Keyed off the seat's own party position rather
  -- than `active`, which the recoil path has not cleared yet.
  local partyIndex = nil
  for index = 1, #fighter.mons do
    if fighter.mons[index] == mon then
      self:_unfield(fighter, index)
      partyIndex = index
      break
    end
  end
  mon.standing = nil
  -- Which of the cart's faint checks this is (`_checkFaints`, wave 5): a
  -- successor SPIKES leaves at 0 HP is caught by the next one, if any.
  if self.phase == "resolving" then fighter.faintCheck = int(self.checkPoint, 0) end
  mon.charging = nil
  mon.invulnerable = false
  mon.mustRecharge = false
  mon.thrashing = nil
  mon.raging = false
  mon.rageCounter = 0
  mon.trapped = nil
  mon.bide = nil
  mon.substitute = 0
  mon.minimized = false
  mon.lastCounterMove = nil
  mon.mist = false
  mon.focusEnergy = false
  mon.xAccuracy = false
  mon.leechSeed = nil
  mon.disable = nil
  -- The fallen monster's substatus and Transform go with it -- the party
  -- copy it is again (`_clearSubstatus`) -- and, from wave 4, every love it
  -- held a foe in (BreakAttraction at its successor's send-out; no turn of
  -- its seat comes between).
  local touched = self:_clearSubstatus(mon)
  self:_breakAttraction(fighter.slot)
  -- The fallen monster's stages go with it; the side's screens stay up.
  Effects.resetStages(mon)
  self:_clearTrapsFrom(fighter.slot)

  -- Living bench? Computed before clearing active; fainted mon already has hp 0.
  local next_ = firstLiving(fighter.mons)
  self:_emit("faint", {
    slot = fighter.slot, side = fighter.side, text = mon.species,
    -- amount=1 is the authoritative mustReplace signal (living bench). Clients
    -- open the replace picker from this rather than guessing from local HP.
    -- Omitted when the seat is out of mons so empty-bench never arms a picker.
    amount = next_ and 1 or nil,
  })
  -- Inside the faint batch, so the ball goes dark in the same beat the monster
  -- goes down -- and so a fight that ends here still said it.  Another seat
  -- still standing at 0 HP waits for its own faint (`_syncTeams`).
  self:_syncTeams(fighter)
  -- The party PP a Mysteryberry restored under Transform or MIMIC, which the
  -- overlay hid (`_heldMysteryberry`), told now the overlay is gone -- after
  -- the `faint`, where the client drops it (C2a's contract: a party-list
  -- `moves` comes after a switch-out's `send` and after a `faint`).
  if touched and partyIndex then self:_emitMoves(fighter, mon, partyIndex) end

  -- Owed here, paid at the end of the action (`_drainExp`), with the fallen
  -- sheet held in the queue so the payout still names the monster that fell and
  -- the level it was.  For an ordinary KO nothing moves: the faint, then its
  -- spoils, and only then anything about what comes next.  What changes is the
  -- action that fells two: every one of them is out of the sets before the
  -- first share is counted.
  self.pendingExp[#self.pendingExp + 1] = { fallen = fighter, mon = mon }
  -- `_sequenceOver`'s count (wave 4).
  if self.phase == "resolving" then self.turnFaints = int(self.turnFaints, 0) + 1 end

  fighter.active = nil
  if next_ then
    -- Ask the seat for a switch on the next choice window; timeout / autoPick
    -- still lands firstLiving (preferring an SE bench). No PROTOCOL bump —
    -- same `switch` + `turn`/`chose` vocabulary; amount rides an existing field.
    fighter.mustReplace = true
    -- The successor's mark, taken now because the send-out is not now.
    --
    -- Vanilla marks whoever is standing at the enemy's send-out, and the engine
    -- sends out inside the faint itself, while the monster that landed the KO is
    -- still on the field.  This referee cannot: it asks the seat, and the answer
    -- arrives on the next choice window, by which time side a's own switches
    -- have already resolved (`_resolveSwitches` walks side a first).  A player
    -- who swaps on that turn would hand the incoming foe a set that never heard
    -- of the monster that beat the last one.  So the send-out's mark is taken
    -- here, against the field the faint actually happened on, and held until
    -- `_refield` puts the successor out.
    fighter.pendingFought = self:_standingOpposition(fighter)
  else
    fighter.mustReplace = nil
    fighter.pendingFought = nil
  end

  -- While resolving, defer `_checkOver` to the caller (after the current move /
  -- residual batch) so the same action can still faint the user (recoil,
  -- explode) and land a draw. Outside resolve, end immediately -- and pay
  -- first, because there is no action boundary out here to pay at.
  if self.phase ~= "resolving" then
    self:_drainExp()
    self:_checkOver()
  end
end

-- The end of the turn.  pokecrystal's HandleBetweenTurnEffects (engine/
-- battle/core.asm:250-296, pokegold the same) runs, after its faint-checked
-- block (Future Sight, weather, Wrap, Perish Song): Leftovers, Mysteryberry,
-- Defrost, Safeguard, HandleScreens, the stat-boosting held items, the healing
-- held items, then Encore.  ResidualDamage is not here: since wave 4 each
-- seat takes it right after its own action, as the cart runs it
-- (`_residualFor`).  The faint-checked block in the cart's order -- FUTURE
-- SIGHT (`_futureSightTick`), the weather (`_weatherTick`), HandleWrap
-- (`_wrapTick`), HandlePerishSong (`_perishTick`) -- and the rest in the
-- cart's order, HandleEncore (`_encoreTick`) last.
-- A seat that fainted this turn is replaced after all of it (the replace
-- phase), where the cart sends its successor out first, so the successor's
-- share of the block -- its held items and its defrost -- runs when the
-- replace phase closes (`_closeReplace`).
function Battle:_resolveResiduals()
  -- HandleBetweenTurnEffects' CheckFaint_PlayerThenEnemy before the block and
  -- after each of its four routines (wave 5): side a's seats, then side b's.
  -- `checkPoint` numbers them (1..LAST_FAINT_CHECK) for `_faint`'s record.
  self.checkPoint = 1
  self:_checkFaints("a")
  if self.result then return end
  self.checkPoint = 2
  self:_futureSightTick()
  self:_checkFaints("a")
  if self.result then return end
  self.checkPoint = 3
  self:_weatherTick()
  self:_checkFaints("a")
  if self.result then return end
  self.checkPoint = 4
  self:_wrapTick()
  self:_checkFaints("a")
  if self.result then return end
  self.checkPoint = M.LAST_FAINT_CHECK
  self:_perishTick()
  self:_checkFaints("a")
  if self.result then return end
  self:_heldLeftovers()
  self:_heldMysteryberry()
  self:_heldDefrost()
  self:_tickSafeguard()
  self:_tickScreens()
  self:_heldStatBoosts()
  self:_heldHealing()
  self:_encoreTick()
end

-- HandleDefrost (engine/battle/core.asm:1524-1581): player then enemy --
-- every seat in field order -- a frozen monster the freeze did not land on
-- this turn (wPlayerJustGotFrozen, `justFrozen`) draws one BattleRandom and
-- thaws under 10 percent (Status.defrosts): "<MON> was defrosted!"
-- (DefrostedOpponentText).  The status byte goes with no rebuild.  CheckTurn
-- never thaws (`_statusGate`): this is the only thaw but a fire move's.
function Battle:_heldDefrost(only)
  for _, fighter in ipairs(self.fighters) do
    local mon = inSet(only, fighter) and activeMon(fighter)
    if mon and mon.status == "freeze" and not mon.justFrozen
       and Status.defrosts(self.rng:byte()) then
      Effects.setStatusOn(mon, fighter, nil)
      mon.statusTurns = 0
      local text = nameOf(mon) .. "\nwas defrosted!"
      self:_say(text)
      -- No token: a `status` event without one is a cure (events.lua).
      self:_emit("status", { slot = fighter.slot, side = fighter.side, text = text })
    end
  end
end

-- HandleSafeguard (core.asm:1583-1618): side a then side b (the non-link
-- `.CheckPlayer` first), a turn off each SAFEGUARD that is up, and the cart's
-- line when one runs out: "<USER>'s SAFEGUARD faded!", the side's battle
-- monster (wave 5) -- its first seat's, with the trainer's name standing in
-- when none is out.
function Battle:_tickSafeguard()
  for _, side in ipairs(M.SIDES) do
    local screens = self.screens[side]
    if screens.safeguard > 0 then
      screens.safeguard = screens.safeguard - 1
      if screens.safeguard == 0 then
        local first = self.bySide[side][1]
        local mon = first and activeMon(first)
        -- BattleText_SafeguardFaded: the monster's name marked (K17); the
        -- trainer's, standing in for an empty seat, bare.
        local name = mon and nameOf(mon) or (first and first.name) or ("side " .. side)
        self:_say(name .. "'s\nSAFEGUARD faded!")
      end
    end
  end
end

-- Whose POKéMON a screen line names (BattleText_MonsLightScreenFell /
-- _MonsReflectFaded: `text_ram wStringBuffer1` -- HandleScreens' `.Your` or
-- `.Enemy` string, "Your@" / "Enemy@" -- then " #MON's").  Contract K17's
-- side-word mark: `^A` / `^B`, the screen owner's side, where the cart
-- copies the word, so each viewer's client prints its own cart's -- "Your "
-- for its own side (a co-op partner's included), "Enemy " for the other --
-- in a link fight too, where the two carts each say "Your" of their own
-- side.  It is the only Your@ / Enemy@ pair in pokecrystal's and pokegold's
-- battle engine (HandleSafeguard names the monster: <USER>, `nameOf`).
function Battle:_screenOwner(side)
  return "^" .. string.upper(side) .. "POKéMON's"
end

-- HandleScreens (core.asm:1620-1680): side a then side b (the non-link
-- order: `.CheckPlayer`, then `.CheckEnemy`), Light Screen before Reflect
-- within a side, one turn off each screen that is up, and the cart's line when
-- one runs out -- "<^A|^B>POKéMON's LIGHT SCREEN fell!" / "...'s REFLECT
-- faded!" (`_screenOwner`).
function Battle:_tickScreens()
  for _, side in ipairs(M.SIDES) do
    local screens = self.screens[side]
    local owner = self:_screenOwner(side)
    if screens.lightScreen > 0 then
      screens.lightScreen = screens.lightScreen - 1
      if screens.lightScreen == 0 then self:_say(owner .. "\nLIGHT SCREEN fell!") end
    end
    if screens.reflect > 0 then
      screens.reflect = screens.reflect - 1
      if screens.reflect == 0 then self:_say(owner .. "\nREFLECT faded!") end
    end
  end
end

-- ResidualDamage (engine/battle/core.asm:1005-1135) for one seat, which
-- Battle_PlayerFirst / Battle_EnemyFirst run right after that battler's own
-- turn (wave 4: R2c's referee ran every seat's at the turn's end; `_resolve
-- Fights` and `_idleResiduals` call this at the cart's point).  Nothing for a
-- monster that has fainted (`HasUserFainted / ret z`), then, each a
-- SubtractHPFromUser straight off the HP -- a substitute never asked -- and
-- each behind HasUserFainted: poison / burn (and TOXIC's count); LEECH SEED;
-- NIGHTMARE (GetQuarterMaxHP, "<USER> has a NIGHTMARE!"); CURSE
-- (GetQuarterMaxHP, "<USER>'s hurt by the CURSE!").  (HandleWrap and the Bide
-- counter are `_wrapTick`'s, after the weather; the Disable count is
-- CheckTurn's, `_runGates`.)
function Battle:_residualFor(fighter)
  if self.result then return end
  local mon = activeMon(fighter)
  -- ResidualDamage's own `call HasUserFainted / ret z` (wave 5): a monster
  -- standing at 0 HP faints here instead (`jp z, HandleEnemyMonFaint`).
  if mon and mon.hp <= 0 then
    self:_faint(fighter, mon)
    return
  end
  if mon and mon.status then
    -- `.check_toxic` reads SUBSTATUS_TOXIC for a PSN and a BRN alike (wave
    -- 5): badly poisoned, and the bit HEAL BELL leaves and BATON PASS hands
    -- on (`toxicLatent`) under a later PSN or BRN, scale by the count.
    local toxicBit = mon.status == "toxic"
      or (mon.toxicLatent == true and (mon.status == "poison" or mon.status == "burn"))
    local amount = Status.residual({
      status = toxicBit and "toxic" or mon.status, maxHp = mon.maxHp,
      toxicCounter = mon.toxicCounter,
    })
    if amount then
      -- HurtByPoisonText for PSN and badly poisoned alike, then ANIM_PSN /
      -- ANIM_BRN on the monster (Call_PlayBattleAnim_OnlyIfVisible: not in
      -- the sky or underground; K20), then the HP.
      local label = mon.status == "toxic" and "poison" or mon.status
      if toxicBit then mon.toxicCounter = mon.toxicCounter + 1 end
      self:_say((label == "burn") and (nameOf(mon) .. "'s\nhurt by its burn!")
        or (nameOf(mon) .. "\nis hurt by poison!"))
      if not mon.invulnerable then
        self:_statusAnim(fighter, (label == "burn") and "BRN_ANIM" or "PSN_ANIM")
      end
      self:_damage(fighter, mon, amount, mon.status, true, true)
      if self:_residualFaint(fighter, mon) then return end
    end
  end
  if self.result then return end
  mon = activeMon(fighter)
  if mon and mon.leechSeed then
    -- GetEighthMaxHP (Items.eighth) through SubtractHPFromUser, then
    -- RestoreHP on the seat opposite with the bc SubtractHP hands back: the
    -- whole eighth, or -- when it outran the HP left -- just that HP
    -- (SubtractHP's underflow reloads bc with what the HP held).  The
    -- seeder's seat is read before the sap: a sap that knocks the seeded
    -- monster out faints it, and `_faint` clears its leechSeed.  The seeder
    -- is still healed (ResidualDamage's RestoreHP comes before its
    -- HasUserFainted check).
    --
    -- The cart's order (K20): ANIM_SAP with the turn switched -- the
    -- seeder's clip, on the seeder's seat, skipped while the seeded monster
    -- is in the sky or underground -- then the HP off, the HP on, and only
    -- then LeechSeedSapsText ("LEECH SEED saps\n<USER>!").
    local amount = Items.eighth(mon.maxHp)
    local taken = min(amount, mon.hp)
    local from = mon.leechSeed.fromSlot
    local seeder = from and self:_fighterAtSlot(from)
    local seen = not mon.invulnerable
    if seeder and seen then self:_statusAnim(seeder, "SAP_ANIM") end
    local text = "LEECH SEED saps\n" .. nameOf(mon) .. "!"
    self:_damage(fighter, mon, amount, nil, true, true)
    local sMon = seeder and activeMon(seeder)
    if sMon and sMon.hp > 0 then self:_heal(seeder, sMon, taken) end
    self:_say(text)
    if self:_residualFaint(fighter, mon) then return end
  end
  if self.result then return end
  mon = activeMon(fighter)
  if mon and mon.nightmare then
    -- ANIM_IN_NIGHTMARE (OnlyIfVisible; K20), the HP, HasANightmareText.
    if not mon.invulnerable then self:_statusAnim(fighter, "IN_NIGHTMARE_ANIM") end
    self:_damage(fighter, mon, Items.quarter(mon.maxHp), nil, true, true)
    self:_say(nameOf(mon) .. "\nhas a NIGHTMARE!")
    if self:_residualFaint(fighter, mon) then return end
  end
  if self.result then return end
  mon = activeMon(fighter)
  if mon and mon.cursed then
    -- The CURSE plays ANIM_IN_NIGHTMARE too (`.not_cursed`'s own `ld de,
    -- ANIM_IN_NIGHTMARE`, both carts -- no curse clip is ever played; K20),
    -- then the HP and HurtByCurseText.
    if not mon.invulnerable then self:_statusAnim(fighter, "IN_NIGHTMARE_ANIM") end
    self:_damage(fighter, mon, Items.quarter(mon.maxHp), nil, true, true)
    self:_say(nameOf(mon) .. "'s\nhurt by the CURSE!")
    self:_residualFaint(fighter, mon)
  end
end

-- ResidualDamage's `call HasUserFainted / jp z, .fainted` after each of its
-- steps (K19): the step's knockout faints once the step is done -- after its
-- line, which the cart prints first (LeechSeedSapsText, HasANightmareText,
-- HurtByCurseText come after the HP) -- and the routine ends there, as
-- Battle_PlayerFirst's `jp z, HandleEnemyMonFaint` follows it.  Returns
-- whether it fainted the monster.
function Battle:_residualFaint(fighter, mon)
  if mon.hp > 0 then return false end
  self:_faint(fighter, mon)
  return true
end

-- HandleWrap (core.asm:1210-1270), per seat in field order: a wrapped monster
-- with no substitute of its own (`ret nz` before the count moves) loses a turn
-- off the count; at 0 it is released, otherwise it takes a sixteenth of its
-- max HP (GetSixteenthMaxHP, Items.sixteenth) straight off the HP, under the
-- trapping move's name.  The count began at 3..6 (Effects.wrapCount) and its
-- first tick is the end of the turn the trap landed on.  The Bide counter
-- ticks here too (StoreEnergy's `dec [hl]`, the referee's between-turn
-- stand-in for it).
function Battle:_wrapTick()
  for _, fighter in ipairs(self.fighters) do
    if self.result then return end
    local mon = activeMon(fighter)
    if mon and mon.trapped and mon.trapped.turns > 0 and int(mon.substitute, 0) <= 0 then
      local trap = mon.trapped
      local label = trap.label or "the trap"
      trap.turns = trap.turns - 1
      if trap.turns <= 0 then
        mon.trapped = nil
        self:_say(nameOf(mon) .. "\nwas released from\n" .. label .. "!")
      else
        -- The trapping move's own clip with the turn switched -- the
        -- trapper's seat its user -- unless the wrapped monster is in the sky
        -- or underground (`.skip_anim`; K20), then SubtractHPFromUser, then
        -- BattleText_UsersHurtByStringBuffer1: the HP bar moves before the
        -- line (FX-R2), and a monster it empties stands until
        -- CheckFaint_PlayerThenEnemy after the routine (`_resolveResiduals`'
        -- `_checkFaints`).  A wrap a sheet carried names no move: no clip.
        local trapper = trap.fromSlot and self:_fighterAtSlot(trap.fromSlot)
        if trapper and trap.moveId and not mon.invulnerable then
          self:_moveAnim(trapper, trap.moveId)
        end
        self:_damage(fighter, mon, Items.sixteenth(mon.maxHp), nil, true, true)
        if mon.hp <= 0 then mon.standing = true end
        self:_say(nameOf(mon) .. "'s\nhurt by\n" .. label .. "!")
      end
    end
    mon = activeMon(fighter)
    if mon and mon.bide and mon.bide.turns > 0 then
      mon.bide.turns = mon.bide.turns - 1
    end
  end
end

-- HandleFutureSight (core.asm:1410-1462), player then enemy -- every seat in
-- field order: a count that is not 0 goes down, and at 1 the attack lands
-- ("<TARGET> was hit by FUTURE SIGHT!") through DoMove of FUTURE SIGHT's own
-- script from its `checkfuturesight` -- the count back to 0, the damage the
-- use stored, then `damagevariation` (its roll), `checkhit` (the seat's
-- monster now standing reads its accuracy level and X Accuracy -- a neutral
-- one when the seat stands empty -- against the target's evasion, its
-- PROTECT, its LOCK-ON and a target in the sky; FUTURE SIGHT's miss line is
-- "But it failed!"), `applydamage`, `checkfaint` and `buildopponentrage`.  The
-- target is the seat the use was aimed at, or the one `_retarget` finds.
-- wCurDamage is zeroed after.  The count belongs to the seat
-- (wPlayerFutureSightCount): a switch or a faint does not stop it.
function Battle:_futureSightTick()
  for _, fighter in ipairs(self.fighters) do
    if self.result then return end
    local fs = fighter.futureSight
    if fs and fs.turns > 0 then
      fs.turns = fs.turns - 1
      if fs.turns == 1 then
        fighter.futureSight = nil
        local target = self:_retarget(fighter, fs.targetSlot)
        local defender = target and activeMon(target)
        if defender then
          self:_say(nameOf(defender) .. "\nwas hit by FUTURE\nSIGHT!")
          local damage = self:_vary(fs.damage)
          local user = activeMon(fighter) or { stages = {}, xAccuracy = false }
          if self:_checkHit(user, defender, fs.move, Effects.FUTURE_SIGHT) ~= "hit" then
            self:_say("But it failed!")
          else
            -- The script's `moveanim` on a hit (K20): FUTURE SIGHT's own clip,
            -- the seat that foresaw it its user.
            self:_moveAnim(fighter, fs.move.id)
            self:_strike(target, defender, damage, fighter)
            self:_settleBond()
            self:_buildRage(defender)
          end
        end
        self.curDamage = 0
      end
    end
  end
end

-- The weather standing on the field, or nil.
function Battle:_weatherKind()
  return self.weather and self.weather.kind or nil
end

-- Whether one of a monster's battle types is named in `set` (registry ids
-- through the ruleset's `typeIds`; with none, no type can be named).
function Battle:_hasNamedType(mon, set)
  for i = 1, #mon.types do
    local name = self:_typeIdOf(mon.types[i])
    if name and set[name] then return true end
  end
  return false
end

-- HandleWeather (core.asm:1629-1737): the count goes down; at 0 the weather
-- ends with its line, otherwise its line ("Rain continues to fall." ...) and,
-- for a SANDSTORM, player then enemy -- every seat in field order -- an eighth
-- of the max HP (GetEighthMaxHP) straight off the HP (SubtractHPFromUser) of
-- each monster that is not underground (`bit SUBSTATUS_UNDERGROUND`: a DIG in
-- progress; a FLY is hit) and has neither battle type ROCK, GROUND nor STEEL:
-- "The SANDSTORM hits <MON>!".  Five turns from the move (`M.WEATHER_TURNS`):
-- four continuation lines, the fifth turn's end the last.
function Battle:_weatherTick()
  local weather = self.weather
  if not weather then return end
  local lines = Effects.WEATHER_LINES[weather.kind]
  weather.turns = weather.turns - 1
  if weather.turns <= 0 then
    self.weather = nil
    self:_say(lines.ended)
    return
  end
  self:_say(lines.continues)
  if weather.kind ~= "sandstorm" then return end
  for _, fighter in ipairs(self.fighters) do
    if self.result then return end
    local mon = activeMon(fighter)
    if mon and self:_vanishedInto(mon) ~= "DIG"
       and not self:_hasNamedType(mon, Effects.SANDSTORM_IMMUNE) then
      -- `.SandstormDamage`: ANIM_IN_SANDSTORM (Call_PlayBattleAnim with the
      -- turn switched -- no visibility test -- K20, on the seat it hits),
      -- SubtractHPFromUser, then SandstormHitsText -- the HP bar moves before
      -- the line (FX-R2) -- and a monster it empties stands until the
      -- CheckFaint_PlayerThenEnemy after HandleWeather.
      self:_statusAnim(fighter, "IN_SANDSTORM_ANIM")
      self:_damage(fighter, mon, Items.eighth(mon.maxHp), nil, true, true)
      if mon.hp <= 0 then mon.standing = true end
      self:_say("The SANDSTORM hits\n" .. nameOf(mon) .. "!")
    end
  end
end

-- ------------------------------------------------------------------
-- endings
-- ------------------------------------------------------------------

function Battle:_checkOver()
  if self.result then return true end
  local aliveA, aliveB = self:_sideAlive("a"), self:_sideAlive("b")
  if aliveA and aliveB then return false end

  -- Both sides out at once (an EXPLOSION, a DESTINY BOND, a PERISH SONG):
  -- against the computer the cart's faint handlers each ask
  -- CheckPlayerPartyForFitMon first (HandleEnemyMonFaint after
  -- FaintYourPokemon, HandlePlayerMonFaint) and go to LostBattle -- the
  -- player lost, and no EXP is paid (UpdateBattleStateAndExperienceAfterEnemy
  -- Faint returns on the same check).  In a link fight LostBattle's
  -- `.LostLinkBattle` finds the foe's party gone too (CheckEnemyTrainer
  -- Defeated) and both carts print TiedAgainstText: a draw.
  if not aliveA and not aliveB and M.LINK_MODES[self.mode] then
    self:_finish("draw", nil, nil, "ko")
  elseif not aliveA and not aliveB then
    self:_finish("win", self:_sidePlayers("b"), self:_sidePlayers("a"), "ko")
  elseif aliveA then
    self:_payDayOutcome(self:_finish("win", self:_sidePlayers("a"), self:_sidePlayers("b"), "ko"))
  else
    self:_finish("win", self:_sidePlayers("b"), self:_sidePlayers("a"), "ko")
  end
  return true
end

-- CheckPayDay (pokecrystal engine/battle/core.asm:8326-8360, pokegold the
-- same), which `.HandleEndOfBattle` runs only outside a link battle and only
-- on a WIN -- a knockout, or a catch, which leaves wBattleResult there (a flee
-- and a Poke Doll are a DRAW): the fight's one wPayDayMoney is the player's,
-- the coins the computer's own PAY DAY scattered included.  Contract K11: it
-- rides the outcome as `payDay` on side a's win against the computer
-- (BADGE_MODES), never in a link fight; the Amulet Coin doubling and the
-- wallet are the client's.
function Battle:_payDayOutcome(result)
  if type(result) ~= "table" or not M.BADGE_MODES[self.mode] then return end
  if self.payDay > 0 then result.payDay = self.payDay end
end

-- `outcome` is stated from the *field's* point of view, not a recipient's:
-- "win" means the winners list won.  The per-client rendering -- the "loss"
-- the loser's screen shows -- belongs to the session layer that addresses the
-- message, because it is the only party that knows who it is talking to.
--
-- A draw carries no lists at all rather than two empty ones, because
-- Wire.battleOutcome refuses an empty id list: the absence is the statement.
function Battle:_finish(outcome, winners, losers, reason)
  if self.result then return self.result end

  self.result = {
    battle = self.id,
    outcome = outcome,
    winners = winners,
    losers = losers,
    reason = reason,
  }
  self.phase = "over"
  self.deadline = nil
  self.resolveDeadline = nil
  self:_emitPendingParty()
  self:_emit("over", { text = reason })
  return self.result
end

-- The party lists an overlay still hides when the fight ends (wave 4): the
-- PP a Mysteryberry restored or the move a SKETCH wrote under TRANSFORM
-- (`preTransform.ppTouched`) or into a MIMIC'd slot's party row (`preMimic`
-- rows' `ppTouched`), whose switch-out or faint -- where the owner is told
-- (`_resolveSwitches`, `_faint`) -- never came.  The party's own list with
-- its index, before `over`, so the client can write it home.
function Battle:_emitPendingParty()
  for _, fighter in ipairs(self.fighters) do
    for index, mon in ipairs(fighter.mons) do
      local saved = mon.preTransform
      local base = saved and saved.moves or mon.moves
      local mimic = type(mon.preMimic) == "table" and mon.preMimic or {}
      local touched = saved ~= nil and saved.ppTouched == true
      local view = {}
      for i = 1, #base do
        local row = mimic[i]
        if row and row.ppTouched then touched = true; row.ppTouched = nil end
        view[i] = row or base[i]
      end
      if saved then saved.ppTouched = nil end
      if touched then self:_emitMoveList(fighter, view, index) end
    end
  end
end

-- nil until the fight is done, so `if battle:outcome() then` is the whole test.
function Battle:outcome()
  return self.result
end

-- ------------------------------------------------------------------
-- a level gained mid-fight (contract K9)
-- ------------------------------------------------------------------
--
-- `levelUp(playerId, monIndex, level, stats, maxHp)`: a monster of the seat's
-- party (1-based `monIndex`, the hubs' `payload.mon + 1`) grew, as the client
-- that owns it reports with `mmo.battle_moveset` -- `stats` the engine's
-- unboosted party stats in the Gold dialect (atk def spe spa spd), `maxHp` the
-- new maximum, `level` the new level (stats and max HP optional).  Rebuilt
-- as GiveExperiencePoints does it in battle (pokecrystal engine/battle/
-- core.asm:7186-7300):
--
--   * the party's stats become the new ones -- CalcMonStats (Effects.
--     calcMonStats over the sheet's K7 blocks) when the report states none
--     -- and the party HP rises by the max-HP step;
--   * the fielded monster's battle HP and max HP are the party's (the
--     referee holds one), its level the new one, and its battle stats are
--     rebuilt in the routine's order: ApplyStatLevelMultiplierOnAllStats over
--     wPlayerStats, then ApplyStatusEffectOnPlayerStats, then BadgeStatBoosts
--     (Effects.calcStats "init").  A transformed monster keeps the copied
--     wPlayerStats -- the routine skips that copy under SUBSTATUS_TRANSFORMED
--     -- so its party stats change behind the Transform (`preTransform`) and
--     its battle stats are rebuilt from the copied ones;
--   * a benched monster changes in its party stats alone, which its next
--     send-out loads.
--
-- The claim is the client's, so the referee judges it here -- the hubs pass
-- it through (Hub:applyBattleMoveset, Relay.applyBattleMoveset), and from the
-- review fixes (FX-R2) with Red's guards (BattleSim Turn `_levelUp`):
--
--   * only side a of a fight against the computer earns experience
--     (EXP_MODES, the `exp` events; GiveExperiencePoints returns on
--     wLinkMode), and a fainted monster earns none;
--   * the level must go up, to at most LEVEL_MAX;
--   * no party stat and no max HP may go down -- CalcMonStats is monotonic in
--     the level, and stat exp only grows -- nor past MAX_STAT_VALUE;
--   * with complete K7 blocks on the sheet (`base`, `dvs` -- the monster's
--     own, `preTransform.dvs` under a Transform -- and `statExp`), each stat
--     and the max HP must be at most what CalcMonStats gives at the new level
--     with full stat exp (65535 in every slot, GetSquareRoot's 255), and a
--     claim that states no stats is computed from them with the sheet's stat
--     exp; without K7 and without stats only the level (and a stated max HP)
--     moves.
--
-- A malformed stat block, an unknown seat or monster or a finished fight is
-- refused too.  Never raises (the hub calls it from a message handler);
-- returns whether the referee took the claim.
function Battle:levelUp(playerId, monIndex, level, stats, maxHp)
  local ok, applied = pcall(self._levelUp, self, playerId, monIndex, level, stats, maxHp)
  return ok and applied == true
end

-- GetSquareRoot's ceiling: a stat exp of 65535 in every slot.
local LEVEL_UP_STAT_EXP_MAX = { hp = 65535, atk = 65535, def = 65535, spe = 65535, spc = 65535 }

-- Whether the K7 blocks can place every stat: all six base stats and all
-- four DVs.  A partial block is no K7 -- a ceiling read off a missing base
-- stat would refuse an honest claim.
local function k7Complete(base, dvs)
  if type(base) ~= "table" or type(dvs) ~= "table" then return false end
  for _, key in ipairs({ "hp", "atk", "def", "spe", "spa", "spd" }) do
    if int(base[key], nil) == nil then return false end
  end
  for _, key in ipairs({ "atk", "def", "spe", "spc" }) do
    if int(dvs[key], nil) == nil then return false end
  end
  return true
end

function Battle:_levelUp(playerId, monIndex, level, stats, maxHp)
  if self.result or not EXP_MODES[self.mode] then return false end
  local fighter = self.byId[str(playerId) or ""]
  if not fighter or fighter.side ~= EXP_OWNER_SIDE then return false end
  local index = int(monIndex, nil)
  local mon = index and fighter.mons[index] or nil
  if not mon or mon.hp <= 0 then return false end
  local newLevel = int(level, nil)
  if newLevel == nil or newLevel <= mon.level or newLevel > M.LEVEL_MAX then return false end

  -- The monster's own party stats and DVs, not a Transform's copies.
  local saved = mon.transformed and mon.preTransform or nil
  local ownStats = saved and saved.stats or mon.stats
  local dvs = mon.preTransform and mon.preTransform.dvs or mon.dvs
  local k7 = k7Complete(mon.base, dvs)

  local partyStats = nil
  if type(stats) == "table" then
    partyStats = {}
    for _, key in ipairs(Effects.STAT_KEYS) do
      local value = int(stats[key], nil)
      if value == nil then return false end
      partyStats[key] = value
    end
  elseif stats ~= nil then
    return false
  end
  local newMax = nil
  if maxHp ~= nil then
    newMax = int(maxHp, nil)
    if newMax == nil then return false end
  end
  if k7 and (not partyStats or newMax == nil) then
    local computed = Effects.calcMonStats(mon.base, dvs, mon.statExp, newLevel)
    partyStats = partyStats or computed.stats
    if newMax == nil then newMax = computed.maxHp end
  end

  local ceiling = k7 and Effects.calcMonStats(mon.base, dvs, LEVEL_UP_STAT_EXP_MAX, newLevel) or nil
  if partyStats then
    for _, key in ipairs(Effects.STAT_KEYS) do
      local value = partyStats[key]
      if value < int(type(ownStats) == "table" and ownStats[key], 1)
         or value > Effects.MAX_STAT_VALUE then
        return false
      end
      if ceiling and value > ceiling.stats[key] then return false end
    end
  end
  if newMax ~= nil then
    if newMax < mon.maxHp or newMax > Effects.MAX_STAT_VALUE then return false end
    if ceiling and newMax > ceiling.maxHp then return false end
  end

  mon.level = newLevel
  if partyStats then
    if saved then
      saved.stats = partyStats
    elseif not mon.transformed then
      mon.stats = partyStats
    end
  end
  if newMax ~= nil then
    local step = newMax - mon.maxHp
    mon.maxHp = newMax
    mon.hp = max(1, min(newMax, mon.hp + step))
  end
  if activeMon(fighter) == mon then
    Effects.snapStats(mon, fighter.badges, Effects.calcStats(mon, fighter.badges, "init"))
  end
  return true
end

-- ------------------------------------------------------------------
-- the clock
-- ------------------------------------------------------------------

function Battle:disconnect(playerId)
  local fighter = self.byId[str(playerId) or ""]
  if not fighter or not fighter.connected then return false end
  if self.result then return false end

  fighter.connected = false
  fighter.graceEndsAt = self.now + self.reconnectGrace
  self:_emit("wait", { side = fighter.side, text = fighter.name })
  return true
end

-- Back inside the window continues the fight from where it paused, and the
-- choice deadline restarts rather than resuming: the player who reconnects
-- with two seconds left on a clock they could not see would be choosing under
-- a timer the drop created.
function Battle:reconnect(playerId)
  local fighter = self.byId[str(playerId) or ""]
  if not fighter or fighter.connected then return false end
  if self.result then return false end
  if fighter.graceEndsAt and self.now >= fighter.graceEndsAt then return false end

  fighter.connected = true
  fighter.graceEndsAt = nil
  self:_emit("reconnect", { side = fighter.side, text = fighter.name })

  if (self.phase == "choice" or self.phase == "replace")
     and not self:_anyDisconnected() and self.choiceTimeout > 0 then
    self.deadline = self.now + self.choiceTimeout
  end
  -- A leftover or forced fill was held open by `_maybeResolve`'s disconnect
  -- gate; close it now that everyone is back.
  self:_maybeResolve()
  return true
end

-- Advances the wall clock and fires whatever it has passed.  Returns true when
-- something actually happened, so a hub can skip a drain on a quiet tick.
--
-- Time only moves forward: a caller handing back an earlier `now` -- two
-- sources of time on a hub, a clock that stepped -- must not un-expire a grace
-- period that already ran.
function Battle:tick(nowSeconds)
  local now = int(nowSeconds, self.now)
  if now > self.now then self.now = now end
  if self.result then return false end

  -- A side that is already down must not sit out a choice window. Solo's
  -- clock is 0, so a faint that left the field in `choice` used to wait
  -- forever for an answer nobody can file -- the band on "Waiting for WILD...".
  if (self.phase == "choice" or self.phase == "replace") and self:_checkOver() then
    return true
  end

  -- Forced-only turns opened by the previous resolve wait here so one drain
  -- does not swallow a whole recharge / rampage / charge chain. Keep the flag
  -- while a seat is away; reconnect()'s `_maybeResolve` closes the turn.
  if self.forcedPending and self.phase == "choice" and not self:_anyDisconnected() then
    self.forcedPending = false
    if not self:_anyoneOwes() then
      self:_maybeResolve()
      return true
    end
  end

  local expiredA, expiredB = false, false
  for _, fighter in ipairs(self.fighters) do
    if not fighter.connected and fighter.graceEndsAt and self.now >= fighter.graceEndsAt then
      if fighter.side == "a" then expiredA = true else expiredB = true end
    end
  end

  if expiredA or expiredB then
    if expiredA and expiredB then
      self:_finish("draw", nil, nil, "disconnect")
    elseif expiredA then
      self:_finish("forfeit", self:_sidePlayers("b"), self:_sidePlayers("a"), "disconnect")
    else
      self:_finish("forfeit", self:_sidePlayers("a"), self:_sidePlayers("b"), "disconnect")
    end
    return true
  end

  -- A turn left in `resolving` -- typically after a throw the hub contained --
  -- has no player to wait on, so the ceiling is the only way out. `timeout` is
  -- the existing reason: Wire already phrases it, and a stuck resolve is not
  -- something a screen can usefully distinguish from an unanswered turn.
  if self.phase == "resolving" and self.resolveDeadline
     and self.now >= self.resolveDeadline then
    self:_finish("draw", nil, nil, "timeout")
    return true
  end

  -- The choice clock is suspended while anybody is away; the grace above is
  -- the only deadline running for them.
  -- The same sweep covers the replace phase: `_autoChoice` answers a
  -- `mustReplace` seat with a bench switch (it is the branch the NPC side
  -- takes), so an unanswered replacement fills like an unanswered move,
  -- `_maybeResolve` closes the phase, and the fight carries on one monster down
  -- rather than wedging.
  if (self.phase == "choice" or self.phase == "replace")
     and self.deadline and self.now >= self.deadline
     and not self:_anyDisconnected() then
    for _, fighter in ipairs(self.fighters) do
      if self:_owes(fighter) then
        -- The computer's seats answer as the cart does (`_computerChoice`:
        -- the AIChooseMove `_openTurn` drew, the wild pick, the AI's
        -- replacement).
        local auto
        if isComputerSeat(self.mode, fighter) then
          auto = self:_computerChoice(fighter)
        else
          auto = self:_autoChoiceOrSkip(fighter)
        end
        if auto then
          fighter.choice = auto
          self:_emit("chose", {
            slot = fighter.slot, side = fighter.side, text = fighter.name,
          })
          self:_say(fighter.name .. " ran out of time")
        end
      end
    end
    self:_maybeResolve()
    -- A fighter with nothing left to auto-pick would leave the turn open on a
    -- deadline already in the past, and every later tick would announce the
    -- timeout again.  Push the clock instead: the fight waits one more window
    -- rather than filling the log.
    if (self.phase == "choice" or self.phase == "replace")
       and self.deadline and self.now >= self.deadline then
      self.deadline = self.now + self.choiceTimeout
    end
    return true
  end

  return false
end

-- ------------------------------------------------------------------
-- snapshot
-- ------------------------------------------------------------------
--
-- For tests and for a log line, not for a client: a client is sent events.
-- Everything here is a copy, so a caller poking at it cannot reach into the
-- field.
function Battle:snapshot()
  local field, waiting = {}, {}

  for _, fighter in ipairs(self.fighters) do
    local mon = activeMon(fighter)
    local party = {}
    for i = 1, #fighter.mons do party[i] = fighter.mons[i].hp end

    field[#field + 1] = {
      slot = fighter.slot,
      side = fighter.side,
      playerId = fighter.playerId,
      name = fighter.name,
      connected = fighter.connected,
      graceEndsAt = fighter.graceEndsAt,
      chose = fighter.choice ~= nil and fighter.choice.action or nil,
      mustReplace = fighter.mustReplace == true,
      species = mon and mon.species or nil,
      hp = mon and mon.hp or 0,
      maxHp = mon and mon.maxHp or 0,
      status = mon and mon.status and M.STATUS_TO_WIRE[mon.status] or nil,
      party = party,
    }
    if self:_owes(fighter) then waiting[#waiting + 1] = fighter.playerId end
  end

  return {
    battle = self.id,
    mode = self.mode,
    phase = self.phase,
    turn = self.turn,
    seq = self.seq,
    now = self.now,
    deadline = self.deadline,
    resolveDeadline = self.resolveDeadline,
    over = self.result ~= nil,
    reason = self.result and self.result.reason or nil,
    rngState = self.rng:state(),
    -- The field's weather (wave 3), for a test or a log line.
    weather = self.weather and { kind = self.weather.kind, turns = self.weather.turns } or nil,
    field = field,
    waiting = waiting,
  }
end

return M
