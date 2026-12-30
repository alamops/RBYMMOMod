# Changelog

All notable changes to this mod are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the version
here must match `manifest.version`.

## [1.5.21] - 2026-12-30

### Fixed

- **Pokémon no longer float down off their spot in battle with an HD sprite mod.**
  On FireRed, LeafGreen and Emerald with WoobleSpritePack, a Pokémon could be
  drawn well below its shadow and the target arrow. How far depended on the
  species and on the moment its picture was taken, so it looked random. The same
  could happen to the game's own pictures on a Windows desktop with display
  scaling on. Every Pokémon now stands on its shadow, and is centred properly in
  the party list and on the classic battle page too.

## [1.5.20] - 2026-12-28

### Added

- **Use your items on your partner's team in co-op battles.** Pick a potion, a
  status cure, an ETHER or a REVIVE and your partner's POKéMON are listed under
  your own, with their name beside them. It works on the one that is out and on
  the benched ones, on Red, Blue, Yellow, Gold, Silver, Crystal, FireRed,
  LeafGreen and Emerald. The item comes out of your own bag.
- **A REVIVE can bring a partner back into the fight.** If all of your partner's
  POKéMON have fainted, reviving one asks them to send it out again.
- X items, vitamins and balls are not for a partner's POKéMON: vitamins would
  change somebody else's save for good.
- **Moves change the ground they land on.** Fire sets grass alight and leaves it
  charred, and melts snow down to the earth. Ice freezes the ground, and water
  too, and stands up in spikes. Water leaves puddles that slowly dry. Heavy blows
  and quakes crack the ground open and throw out stones, claws leave furrows, wind
  strips the grass back, lightning scorches, poison stains and bubbles, and grass
  and fairy moves make shoots and flowers grow. A blow also sends a wave through
  the grass and the water around it.
- **The marks stay for the whole fight, and work on each other.** Water puts out a
  fire, fire melts ice, and by the end the field shows what happened on it. Fire
  dies down, ice thaws and puddles dry with time, and in a very long fight the
  oldest marks make way for new ones. Every fight starts on clean ground.
- **The place matters.** The same quake opens black cracks in a meadow and glowing
  ones by lava, a gym floor dents less than earth does, and nothing burns under
  water. What a move does is worked out from its kind, type and strength, so moves
  added by mods mark the ground too. It is all for show: no battle rule changes.
- **A one-time tip about `SOLO BATTLES`.** The 3D battle places and move effects
  are drawn on this mod's own battle screen. Wild and trainer fights you have on
  your own only use it with `SOLO BATTLES` on, and that option is off by default.
  The first time such a fight ends with it off, the game now says where to turn it
  on. It shows once per playthrough, and the default has not changed. The README
  says the same.

### Changed

- **Protocol 38.** Players and the hub must all be on 1.5.20 or newer to meet.
- **Medicine that has nothing left to do is kept.** If somebody healed the same
  POKéMON first, you read "It won't have any effect" and the item stays in your
  bag. The turn is still used.

### Fixed

- **Healing a benched POKéMON no longer moves the wrong HP bar.** On Red and Gold,
  a potion used on the bench set the HP shown for the POKéMON on the field. On
  FireRed, LeafGreen and Emerald the heal was not shown until it came out.
- An ETHER used on a benched POKéMON now shows its new PP right away.
- **Vivid Worlds: a wild Pokémon you beat no longer stays on the map** (FireRed,
  LeafGreen and Emerald). After a win in a `SOLO BATTLES` or co-op fight, Vivid
  Worlds thought the battle had never opened and put the Pokémon back. This mod's
  fights now raise the engine's `battle.started` event, and co-op ones
  `battle.ended` too, so other mods can tell that a battle took place.
- **A co-op join that goes wrong no longer leaves you stuck on an empty
  screen.** On FireRed, LeafGreen and Emerald, a second wild encounter that came
  up while you were joining your friend's fight left its screen behind when the
  co-op battle was over, with no Pokémon on it and no button that worked. It is
  now put aside and fought afterwards. (#131)
- If your join arrives just after your friend gave up waiting, or a co-op battle
  can't start because a player or the server went quiet, you get your game back
  after a few seconds with a message. Before, you had to restart. (#131)
- **Two wild battles no longer start on top of each other.** On FireRed,
  LeafGreen and Emerald, an encounter that came up while you were joining your
  friend's battle opened its own battle under the co-op one, and the buttons
  went to both. Now it waits its turn: the co-op battle is fought first, then the
  second one comes up and your friend is asked in again. If they can't come
  within a few seconds, you fight it alone. (#132)
- When you and your friend each walk into a wild Pokémon at the same moment,
  the second one is kept for afterwards. Before, it was lost. (#132)
- **A refused choice no longer stalls a co-op battle.** Trying to swap out a
  wrapped Pokémon left you on "waiting for others" until the turn timer ran out,
  because the battle turned the swap down without telling your screen. Now you
  are told the Pokémon can't be swapped and your menu opens again. The same goes
  for any other choice the battle won't take, such as a disabled move. (#133)

## [1.5.14] - 2026-12-25

### Added

- **Battles stand in 3D places.** The arena used to be two flat platforms. Now a
  fight takes place in a meadow, tall grass, a forest, a cave, an ice cave, a
  beach, the open sea, a pond, under water, on a mountain, in a desert, in snow,
  by lava, in a town, a graveyard, a house, a gym, a champion's hall or a machine
  room. Trees, rocks and buildings are lit and cast shadows, grass moves in the
  wind, water ripples and shines, clouds drift and lava glows. On Gold the time of
  day sets the light: dusk is warm, and at night there are stars and lamps.
- **The place fits the map.** The game works it out from the map you are on, on
  all three generations, so maps added by mods get one too. Gyms and halls wear a
  color taken from the game's own picture of the room. Nothing here is copied from
  the games: every shape is original.
- **A `3D TERRAIN` option**, on by default. Off brings back the arena made from the
  game's own tiles or battle background. Your own pictures in
  `assets/battle/custom/` still win. If a device runs slowly the place stops moving
  by itself, and one that can't draw it keeps the older arena.

## [1.5.13] - 2026-12-24

### Added

- **Every move has a real battle effect.** In the arena, moves used to share a
  handful of particle bursts. Now fists fly, claws rake, jaws snap shut, beams
  charge and fire, storms spin, waves roll in, meteors fall and the ground splits
  open. There are 33 kinds of effect, in 18 types' colors and materials. Stronger
  moves are bigger, last longer and shake the field harder, moves that strike
  several times show several blows, and two moves of the same kind differ in
  color, angle and spin. This works one-on-one, in co-op and in wild and trainer
  battles in the arena, on all three generations.
- **The effects are 3D.** They have real depth, so a rock or a beam passes behind
  one monster and in front of the other. Fire, smoke, spray and sparks are made of
  hundreds of particles, solid things are lit and shaded, and every effect throws
  its light and shadows across the ground and the monsters. Strong hits bend the
  air and glow. If a device runs slowly the effects get lighter by themselves, and
  one that can't draw them shows simpler flat ones.
- **Modded moves get them too.** The game works out a move's effect as it is used,
  from its name, type, power and what it does. A move only your partner's mod adds
  still gets an effect that fits its name. Nothing here is copied from the games:
  the effects are original shapes, picked from ordinary words such as "punch" or
  "wave" and from the move's own type, power and effect.

### Changed

- **A move's hit lands with its effect.** The HP bar waits for the blow, so a
  turn takes a little longer, up to about 0.8 seconds for the strongest moves.

### Fixed

- **Modded moves on FireRed, LeafGreen and Emerald** no longer all play as a
  plain white hit.
- **Fighting, Electric and Psychic moves on those games** play in their own
  colors.

## [1.5.12] - 2026-12-22

### Fixed

- **Modded moves do what they do.** In MMO battles a move from WoobleDex or a
  similar mod only ever dealt plain damage, and one with no power did nothing.
  The battle referee now plays its effect: raising and lowering stats, burns,
  poison, sleep, paralysis, freezing and confusion, flinching, draining HP and
  recoil, healing, and moves that strike several times. This works one-on-one
  and in co-op, on all three generations.
- **FireRed, LeafGreen and Emerald also play some moves' special rules:** always
  a critical hit, double power under a condition, power that grows with stat
  boosts, moves that only work on the first turn or against an attacker, and
  moves that cost their user HP.
- **Mod types on Red, Blue, Yellow, Gold, Silver and Crystal keep their real
  matchups in wild, trainer and co-op battles, whoever starts the fight.** A
  type only your partner's mod adds fought as neutral. Each player's game now
  sends the matchups of the types its own mods add when the battle starts, and
  everybody fights on them. If two players' mods disagree about a type, the
  attacker's version decides.
- **Two mods that add different types no longer share a slot** on those games.
  Types are matched by name, not by their place in the list.
- **A mod type with a dot in its id** ("mymod.FAIRY") no longer switches off
  Gold's badge type boosts and Red's Poison and Fire side-effect checks.
  CONVERSION names such a type by the part after the dot.
- **Event-only monsters are recognised again on current Gen1Recomp releases**
  (FireRed, LeafGreen and Emerald). The game renamed the mark that says a MEW or
  DEOXYS came from its event, and the mod still read the old name. One caught in
  an MMO battle lost its mark, so it could be refused in a trade, and one without
  the mark was offered in trades and obeyed in MMO battles.

### Changed

- **Protocol 37.** Players and the hub must all be on 1.5.12 or newer to meet.
- **Mod types are neutral in battles against other players**, on every game and
  whoever has the mod. Those battles are ranked, and a mod could add a type that
  nothing damages. This includes WoobleDex's Fairy. Co-op, trainer and wild
  battles keep the real matchups.
- **On FireRed, LeafGreen and Emerald, both players in those battles fight on
  one type chart, the host's**, as on the older games. Until now each player's
  moves used their own game's chart, so a mod could make its owner's moves super
  effective against everything.
- Wonder Guard does not protect a Pokemon that has only mod types in those
  battles, since nothing could be super effective against it.
- **A modded move plays by the cart's rules.** Substitute, Mist, Safeguard,
  type immunities and abilities stop its effect as they stop any other. The
  referee refuses an effect larger than the official games ever gave one move,
  and a move's drawbacks travel with its benefits.
- Nothing is bundled: every move effect, type and matchup is read from the
  player's own game and mods.

### Known limits

- Still a plain hit, or nothing for a move without power: moves that switch a
  Pokemon out, entry hazards, terrain, rooms and other field effects, trapping
  moves, moves that damage with an unusual stat, and Z-Moves.
- A mod has to describe its moves to other mods for this to work. WoobleDex
  does; a mod that does not still fights with plain hits.
- With a very large move mod on Red or Gold, some moves METRONOME calls are plain
  hits, because the list the host sends has a size limit.
- A mod ability still does nothing in an MMO battle.
- A Red or Gold battle holds 20 types in all. A mod type past that is neutral.

## [1.5.11] - 2026-12-22

### Fixed

- **Co-op battles work with WoobleDex and other species, move, item and ability
  mods.** One modded Pokemon on any seat - yours, your partner's, the wild
  one, a trainer's or another party's - ended the fight before it began with
  "Someone's team couldn't be read", on FireRed, LeafGreen and Emerald even
  when everybody had the mod. Party vs Wild, 2-on-2 trainer fights and party
  battles now start and play through, on Red, Blue, Yellow, Gold, Silver and
  Crystal too.
- **Your partner does not need the mod.** A Pokemon their game does not have is
  drawn as a stand-in under its real name and HP and fights as itself, and
  they are paid experience for beating it. A ball is refused at a wild Pokemon
  their game could not keep. Two species mods that number the same Pokemon
  differently are matched by National Dex number.
- **Mod abilities and items keep their own identity on Gen 3.** A mod ability
  fought as Air Lock and a mod held item was reported as the carts' last item.
  An ability the referee does not know now does nothing, and an item reaches
  a save only if that game has it.
- **Red and Gold matchups when only one player's mod adds types.** The added
  types shifted every other type's place in the list, so the other player's
  moves were read as the wrong type.

### Changed

- **Protocol 36.** Players and the hub must all be on 1.5.11 or newer to meet.
  Fights between players who use no mods are unchanged. Nothing is bundled:
  every name, number and stat is read from the player's own game and mods.

### Known limits

- The referee plays a mod move as a plain hit, and a mod ability not at all.
- On Red and Gold the host's type chart decides, so a type only the partner's
  mod adds fights as neutral.
- When two players run different species mods, a partner's Pokemon that evolves
  mid-fight can be drawn as the stand-in until the fight ends.

## [1.5.10] - 2026-12-21

### Fixed

- **Move-mod types fight with their real matchups on FireRed, LeafGreen and
  Emerald.** A move or Pokemon of a type a mod adds (WoobleDex's Fairy) was
  squeezed into the carts' 18 types and fought as Dark in MMO battles. Types
  now travel as the game defines them, and each player's moves use their own
  game's type chart. A type only one player's game knows lends its matchups
  to the fight, so a Dragon move from a player without the mod still cannot
  touch a Fairy Pokemon, and a player without the mod keeps every matchup of
  their own moves exactly as before.
- **Mod moves with an effect the battle referee does not know no longer run
  some other move's effect.** WoobleDex's new status moves (Nasty Plot, Shore
  Up and the like) ran Camouflage. A mod effect now plays as a plain hit when
  the move has power and as "But nothing happened!" when it has none. Mod
  attacks keep fighting as plain hits; their extra effects (recoil, stat
  changes) are not played in MMO battles yet.

### Changed

- **Protocol 35.** A Gen 3 player's battle upload now carries their own type
  chart, and the chart may hold 200 rows instead of 150. Players and the hub
  must all be on 1.5.10 or newer to meet. Fights between players who use no
  mods are unchanged. Nothing is bundled: every type, matchup and move is read
  from the player's own game and installed mods.

## [1.5.9] - 2026-12-21

### Fixed

- **Move-mod moves past #354 can now be used on FireRed, LeafGreen and
  Emerald.** The hub and every client refused a Gen 3 battle sheet holding a
  move numbered past the carts' own last move (354), so a Pokemon that knew one
  of WoobleDex's new moves could not start an MMO battle. The bound is now the
  cart's 16-bit move word (65535). The referee already plays every move from
  the row the sheet carries (effect, power, type, accuracy), so a new move
  fights by its effect; nothing is bundled and nothing is read but the
  player's own game.
- **Mixed parties stay safe.** When only one player runs the move mod, the
  other client never writes a move it has no data for into its save: a
  Sketch of such a move stays in the fight, and a Pokemon taken home from a
  fight keeps only the moves this copy knows.

### Changed

- **Protocol 34.** Players and the hub must all be on 1.5.9 or newer to meet;
  an older hub or client is refused with a message naming both versions.

## [1.5.8] - 2026-12-21

### Fixed

- **The Deploy hubs workflow no longer fails before deploying.** Reading
  PROTOCOL from a release stopped reading after the first match, which on
  GitHub's runners could kill `git show` with a broken pipe (exit 141) and
  fail the plan step, so the 1.5.7 PROTOCOL change never reached the hubs.
- **The deploy jobs pass their options to the droplet intact.** `ssh` joins
  its arguments into one line, so `--version v1.5.7 --generation 1` arrived
  as separate words and `upgrade-server.sh` stopped with "--version needs a
  value" on every hub. Each argument is now quoted for the remote shell.

## [1.5.7] - 2026-12-21

### Fixed

- **Species-mod Pokemon past #411 can now fight on FireRed, LeafGreen and
  Emerald.** The hub and every client refused a Gen 3 battle sheet whose
  species number went past the carts' own last species (411), so a party
  holding one of WoobleDex's new Pokemon (internal slots 451-1089, forms from
  1090) could not start an MMO battle, and a mid-battle evolution into one was
  dropped. The bound is now the cart's 16-bit species word (65535); whether a
  species can be drawn and described is still each client's own check.
- **A partner's catch is kept as the right Pokemon when two players run
  different species mods.** Gen 3 battle sheets now carry the National Dex
  number, so a catch whose slot number means another Pokemon (or none) in the
  catcher's game is stored as the same Pokemon under the catcher's own slot.
  A Pokemon the catcher's game doesn't have at all is no longer stored, and a
  ball thrown at one in Party vs Wild is refused before it is spent.

### Changed

- **Protocol 33.** Players and the hub must all be on 1.5.7 or newer to meet;
  an older hub or client is refused with a message naming both versions,
  rather than silently refusing the fight.

## [1.5.6] - 2026-12-21

### Added

- **The public hubs now upgrade themselves when a release changes
  PROTOCOL.** A new Deploy hubs workflow runs after each release, compares
  PROTOCOL with the release before it, and, if it moved, upgrades the Gen 1,
  Gen 2 and Gen 3 droplets over SSH with `scripts/upgrade-server.sh`, which
  keeps every join code. It can also be started by hand, with a dry run.
  Setup: `docs/deploy-hubs.md`.
- **`scripts/adopt-legacy-hub.sh`** moves a hub that was started by hand
  (release zip plus `docker run`) onto the managed setup, keeping its join
  code and data, so `upgrade-server.sh` and the workflow can upgrade it.

## [1.5.5] - 2026-12-21

### Fixed

- **Sprite mods now show up in MMO battles on Red, Blue, Yellow, Gold,
  Silver and Crystal** ([#115](https://github.com/alamops/RBYMMOMod/issues/115)).
  With WoobleDex and WoobleSpritePack installed, every Pokemon past #151 was a
  floating "?" sphere in party battles, because the sprite pack draws on the
  game's own battle screen and the MMO arena and classic stage are not that
  screen. Both now ask installed sprite mods for their art directly (the
  `battle.mon_pic` hook, then a sprite pack's `frontArt` export), fitted to the
  cart's pic box on the classic stage. With no sprite mod installed nothing
  changes.
- **A Pokemon your game doesn't have no longer leaves an empty seat.** When
  the other player runs a species mod and you don't, their new species is
  drawn as DITTO (with its real name on the nameplate) instead of a blank box.

## [1.5.4] - 2026-12-17

### Fixed

- **Gym leader and Elite Four looks now step when they walk on Gen 3.** Their
  cart sheets have no walking poses (the walking frames repeat the standing
  ones), so a player wearing Brock, Misty, Lt. Surge, Erika, Koga, Sabrina,
  Blaine, Bruno, Agatha, Lance, Roxanne, Brawly, Wattson, Flannery, Winona,
  Tate, Liza, Sidney, Phoebe, Glacia or Drake glided from tile to tile, both
  on their own screen and on everybody else's. Those looks now lift one pixel
  on each stride, timed to the engine's own step cycle, for your own character
  and for other players. Looks with real walking frames (including Lorelei,
  Norman, Juan and Wallace) are unchanged.

## [1.5.3] - 2026-12-16

### Fixed

- **The Gen 3 gym repair no longer hands out a gym's TM twice.** Replaying a
  leader's victory for a save from the 1.5.0 bug skipped the TM only at
  Pewter; every other gym's defeat label jumps into its TM grant the same way,
  so a partner who had already been given the TM by talking to the leader got
  it again. The replay now skips any item grant whose receipt flag is already
  set, on every gym and every cart.
- **A waiting Gen 3 post-battle step no longer holds the queue forever.** A
  whiteout warp or victory script that waits for the field to be free now lets
  the steps behind it run instead of blocking them; it still never runs over a
  script or prompt that is in progress.

## [1.5.2] - 2026-12-16

### Fixed

- **Gen 3 co-op gym badges go to both players.** A partner who joined a gym
  leader battle without walking into the leader received only the trainer flag
  and prize money; talking to the leader afterward gave the TM without the
  badge or story flags, which could block progression. The partner's cart now
  runs the leader's victory continuation -- badge, story flags, NPC visibility
  and TM -- once the fight's prompts are clear, whether the fight script is a
  separate defeat label or inline after a no-intro battle (Emerald's Norman).
  The continuation survives a reload until it starts, rolls the trainer flag
  back with a warning if it cannot run, skips a trainer already beaten, and
  repairs earlier saves whose gym badge is missing when that map is entered.
- **Running from a co-op wild battle no longer counts as a faint.** Co-op wild
  escapes end as runs, not losses: both players stay where they fought and keep
  their money instead of half of it being taken and a warp to the last Pokémon
  Center. On Gen 3 the outcome carries the cart's exact escape word and code —
  `B_OUTCOME_RAN` for the player's RUN, `B_OUTCOME_MON_FLED` for a wild
  monster's flight, and the cart's Teleport/Roar variant — and an escaped
  trainer is halted rather than handed a win-like continuation. Gen 3 also
  stops printing the runner's trainer name or a duplicate "Someone ran away!"
  line behind its own escape narration; a party-versus-party run keeps its
  link-run lines and the winner's fanfare.

## [1.5.1] - 2026-12-15

### Fixed

- **Gen 3 evolutions during a battle show for every player.** A mid-fight
  evolution now rides the referee's `battle_moveset` (Protocol **32**) and
  emits `evolve`, updating the referee's monster and every partner's party
  copy, name and sprite for the rest of the fight instead of only on the
  original trainer's screen.

## [1.5.0] - 2026-09-30

### Added

- **FireRed, LeafGreen and Emerald.** `manifest.games` now claims `gen3`, and
  every surface the mod has on Red and Gold works on the three Game Boy
  Advance carts. `START` gets an `MMO` row above `SAVE`, and every screen
  behind it — the MMO menu, `PLAYERS`, `FRIENDS`, chat and its log, the
  trainer cards, `RANK`, `SERVERS`, host / join / code entry, `CHARACTER`,
  the walk-up menu, the trade picker and every request prompt — is drawn
  natively on the 240×160 screen in the cart's own font and window frames
  (`src/Gen3Ui.lua`, on the game3 modal stack). A trade ask, a party invite
  or a friend ask that arrives while the cart's own menu, text or script owns
  the screen waits for it to close. Plan:
  `docs/plans/gen3-firered-emerald-support.md`.
- **Presence on Gen 3.** Other players are real game3 overworld objects,
  walking on the cart's own sheets with its step animation and depth sorting,
  with nameplates that follow the game3 camera and the same corner toasts as
  the other carts. The pace you walk, run (the carts' own Running Shoes) or
  ride at reaches everyone. `CHARACTER` offers a Gen 3 wardrobe — the heroes
  of all three carts, rivals, professors, trainer classes, gym leaders and
  the Elite Four, every one a walking figure — and a look the viewer's cart
  lacks is drawn the way that cart's Cable Club draws a partner. `PLAYERS`
  names places from the cart's own map sections. Your partners' characters
  stand on FireRed's TOWN MAP and Emerald's PokéNav HOENN MAP, each on the
  section they are in (`src/RegionMap3.lua`), and a player on a neighbouring
  map is drawn across a seamless map edge, walking in that map's own pool
  as its NPCs do.
- **One hub for all three carts, region-scoped.** A Gen 3 hub seats
  FireRed, LeafGreen and Emerald together: chat, friends, parties, rank,
  trades and battles cross carts, while the overworld stays per region
  (Kanto and the Sevii Islands for FireRed / LeafGreen, Hoenn for Emerald) —
  a player in the other region is on the roster and never on the map.
- **RSE Official Server, Gen 3 only.** FireRed / LeafGreen / Emerald boots see
  `RSE MMO OFFICIAL` (`play3.rbymmo.com:7788`, code `FAVX43`) at the top of
  `SERVERS`. Gen 1 and Gen 2 boots do not see it and refuse a typed join to it.
- **Trade on Gen 3** (`src/Trade3.lua`). The engine's own
  `packMon3` / `unpackMon3`, strict; held items and mail travel; the dex is
  marked seen and caught; the carts' own trade rules (last healthy mon, the
  National Dex, eggs, event-only MEW / DEOXYS) and their cross-region
  progress gate apply; a trade evolution plays the cart's EvolutionScene
  (an Everstone refuses, a trade item is used up). DEOXYS changes forme with
  the cart it lands in. The swap is shown in text boxes, not the cart's trade
  animation.
- **A full Gen 3 battle referee.** `src/BattleSim3/` and its Node twin
  `server/lib/battle3/` port the carts' battle code: Gen 3 damage, crits,
  accuracy and the ordered type chart, all 214 `EFFECT_*` move effects, 77
  abilities, 66 hold effects, weather, end-of-turn residuals, double-battle
  targeting and spread damage, catching and running. The two are held
  together by shared vector and turn-parity fixtures; the sheet, the event
  vocabulary and the RNG order are specified in
  `docs/plans/gen3-battle-sheet.md`. The hub holds no ROM tables — every
  number a formula needs arrives on the client's sheet.
- **Every battle on Gen 3.** Mediated 1-on-1, co-op 2-on-2 against a wild
  POKéMON or a trainer, and party against party are refereed by the hub on
  BattleSim3 (`src/Sheet3.lua` builds the sheet, ruleset and bag from the
  save). Afterwards EXP and EVs are priced by the cart's own formula
  (`src/Exp3.lua`, which pays from the referee's roster, Exp. Share
  included), moves are learned through the cart's LearnMove and evolutions
  play its EvolutionScene; a catch lands in the party or the PC with the dex
  marked and a nickname prompt; a won trainer fight pays the cart's prize
  (class × level, Amulet Coin) and a lost one whites out. A fight between
  players — 1-on-1 or party against party — is a Cable Club battle: both
  saves come out of it exactly as they went in (the cart reloads the party
  after a link battle, `cable_club.c` `LoadPlayerParty`), so no held-item,
  status, HP or PP change is written home, no EXP or Pay Day is paid and
  nobody whites out.
- **Pay Day and Exp. Share holders, the cart's way.** A Gen 3 outcome now
  carries `payDay` — the coins Pay Day scattered (level × 5 per use, saturating
  at 65535), reported for a won `wild`, `coop_wild` or `coop_npc` fight only
  and read identically by both hubs. The 1-on-1 client, co-op and
  `SOLO BATTLES` pay it into the save through the engine's own
  `Prize.payDay`, doubled by an Amulet Coin the way the cart counts one (your
  own holder sent out; on FireRed / LeafGreen a foe's too), and say it in the
  cart's words after its ending lines. An `exp` event may now say
  `participants = 0`: a knockout that left none of the fighters standing (an
  EXPLOSION) still pays the living Exp. Share holders, priced on their own.
  Gen 1 and Gen 2 outcomes and `exp` readings are unchanged.
- **SOLO BATTLES on Gen 3.** Wild and trainer fights run on a local
  BattleSim3 with foes built the way the engine builds them (wild IV and
  held-item rolls, trainer rows' IVs, moves and items), the cart's prize and
  defeat lines, and its after-battle order. Trainers play with a Gen 3 brain
  ported from the carts' trainer AI scripts, enabled per trainer by its AI
  flags.
- **Badges count on Gen 3 against the computer, as on the cart.** In solo
  fights and in co-op against a trainer or a wild POKéMON, your badges boost
  your POKéMON's stats the cart's way, and a traded POKéMON can disobey.
  - **Stat boosts.** Badge 1 boosts Attack, badge 3 Speed, badge 5 Defense,
    and badge 7 Sp. Atk and Sp. Def. Each is x1.1, applied at the cart's
    point in damage and turn order. They count only for your side, and each
    player brings their own badges.
  - **Obedience.** A traded POKéMON above your badges' level cap may loaf
    around, ignore orders, use a different move, nap or hurt itself, in the
    cart's own sequence and words. The caps are 10 with no badges, 30, 50 and
    70 with badges 2, 4 and 6, and none with badge 8. FireRed / LeafGreen
    keep their Focus Punch exemption, and Emerald doesn't. A MEW or DEOXYS
    that didn't come from an event never obeys; an event one follows the
    usual rules.
  - **Fights between players stay link battles.** In 1-on-1 and party
    against party there are no boosts and no disobedience. The referee
    enforces this itself, so a modified client can't change it.
  - **How it works.** Badges travel in the existing `badges` field as
    `"1".."8"`, and the Gen 3 sheet gains `traded` / `unfateful` plus an
    `obey` event (`docs/plans/gen3-battle-sheet.md` §6, §7.2.1). The plan is
    `docs/plans/gen3-badge-rules.md`.
- **Red and Gold fights play by more of the carts' rules.** Every fight the
  mod referees on Red or Gold (solo, co-op, 1-on-1, party against party) gains
  three of the carts' rules, read from the pret disassemblies.
  - **Move priority, in every fight.**
    - **Red:** QUICK ATTACK goes first and COUNTER last.
    - **Gold:** follows the cart's table. PROTECT, DETECT and ENDURE go
      first, then QUICK ATTACK, MACH PUNCH and EXTREMESPEED. ROAR, WHIRLWIND,
      COUNTER, MIRROR COAT and VITAL THROW go last.
    - **Ties:** within a bracket, the faster POKéMON goes first.
  - **Obedience against the computer.** A traded POKéMON (its OT ID isn't
    yours) above your badges' level cap may loaf around, ignore orders, use
    another move, take a nap or hurt itself. It does so in the cart's own
    sequence and words.
    - **Red caps:** 10 with no badges; 30 with CASCADEBADGE, 50 with
      RAINBOWBADGE, 70 with MARSHBADGE; none with EARTHBADGE.
    - **Gold caps:** 10 with no badges; 30 with HIVEBADGE, 50 with FOGBADGE,
      70 with STORMBADGE; none with RISINGBADGE.
    - **Gold only:** a sleeping traded POKéMON told to SNORE or SLEEP TALK
      can ignore orders too.
    - **Between players:** everyone obeys, as in a link battle.
  - **Held items on Gold.** Items held in a fight now do what they do on the
    cart:
    - QUICK CLAW, BRIGHTPOWDER and SCOPE LENS;
    - the type-boosting items and the PINK and POLKADOT BOWs;
    - LUCKY PUNCH, STICK, LIGHT BALL, THICK CLUB and METAL POWDER, each for
      its own POKéMON;
    - FOCUS BAND and KING'S ROCK;
    - LEFTOVERS and the healing, status and confusion berries;
    - MYSTERYBERRY, the stat-up items and BERSERK GENE.
  - **More items on Gold:**
    - **THIEF** steals both ways (MAIL can't be stolen), but not through a
      SUBSTITUTE.
    - **Wild POKéMON** hold items at the cart's odds, and a catch keeps the
      item.
    - **SMOKE BALL** always gets you out of a wild fight.
    - **AMULET COIN** doubles a trainer's prize.
  - **What reaches your save.** In fights against the computer, an eaten
    berry or a stolen item is gone afterwards, and an item you steal is
    yours. A fight between players leaves every item where it was; the cart
    reloads the party after a link battle.
  - **How it works:**
    - Red and Gold battle sheets carry `traded`, and Gold sheets carry the
      held item's effect, parameter, name and a MAIL flag.
    - Gold's referee gains a `held` event.
    - The hubs tell the referee whether a Gold-family player is on Gold/Silver
      or Crystal, because the two carts scale large stats differently.
    - Red now uploads its four obedience badges.
    - `run-solo-battle-e2e.sh` drives each rule live:
      - on Red and Gold: `obey-traded`, `obey-capless`, `obey-asleep`
        and `priority-quick`;
      - on Gold only: the `held-*` legs (LEFTOVERS, a BERRY, QUICK CLAW,
        a wild THIEF, SMOKE BALL);
      - on FireRed and Emerald: `obey-asleep` and `theft-wild`.
    - `SOLO_LEGS` now picks legs on every cart.
    - The plan is `docs/plans/gen12-referee-fidelity.md`.
- **Every Red and Gold move now works the cart's way.** The Red and Gold
  referees were hand-written approximations; every difference from pokered
  and pokecrystal found along the way is now closed, in the hub's copy and
  the LAN host's alike. The Lua and Node copies were fuzzed against each
  other over tens of thousands of fights with no mismatch.
  - **Gold's own moves.** About sixty Gold moves now do what they do on the
    cart, where they used to be a plain hit or nothing at all:
    - RETURN, FRUSTRATION, HIDDEN POWER, FLAIL, REVERSAL, MAGNITUDE,
      PRESENT, TRIPLE KICK, FURY CUTTER, ROLLOUT, BEAT UP, PURSUIT, FALSE
      SWIPE and FUTURE SIGHT;
    - PROTECT, DETECT, ENDURE, COUNTER and MIRROR COAT;
    - BATON PASS (you pick who comes in), SPIKES, CURSE, BELLY DRUM, PERISH
      SONG, DESTINY BOND, ENCORE, ATTRACT, MEAN LOOK, NIGHTMARE, PAIN SPLIT,
      PSYCH UP, RAPID SPIN, SPITE, SWAGGER, CONVERSION and CONVERSION2,
      FORESIGHT, HEAL BELL, AMNESIA, TELEPORT, ROAR and WHIRLWIND;
    - SKETCH, which is written to your save after a fight against the
      computer;
    - SLEEP TALK, SNORE, TOXIC, SAFEGUARD, LOCK-ON, MIMIC, TRANSFORM, REST
      and the time- and weather-based heals.
  - **Weather on Gold.** RAIN DANCE, SUNNY DAY and SANDSTORM, with their
    damage changes, THUNDER and SOLARBEAM's rules and sandstorm damage. The
    battle screens show it.
  - **The secondary effects of Gold-only moves:** CRUNCH, MUD-SLAP, METAL
    CLAW, ANCIENTPOWER, FLAME WHEEL, STOMP, TWISTER, THUNDER, TRI ATTACK and
    the rest.
  - **Red's remaining rules.** TRANSFORM undone on switch-out, the whole of
    HAZE, MIMIC (you pick the move to copy), DISABLE, COUNTER's damage,
    TELEPORT and ROAR's level roll, JUMP KICK's crash, the fixed-damage
    moves past immunities, OHKO on a Speed tie, multi-hit odds, the trapping
    moves as the cart runs them, and the cart's quirks (the 0-PP wrap,
    MIRROR MOVE after a called move, and the Hyper Beam recharge a flinch or
    freeze clears).
  - **Turn order and draws.** Both referees draw their random numbers at the
    carts' points: crit, then the damage roll, then accuracy, with the
    carts' byte arithmetic for accuracy, crits, full paralysis, sleep length
    and damage variation. The computer's own items and switches resolve in
    its turn slot.
  - **The computer's choices.** A wild POKéMON picks its move as the cart
    does, and on Gold the computer's status moves miss 25% of the time. The
    trainer AI is in the next entry.
  - **The carts' own words.** Every line the Red and Gold referees print is
    now pokered's or pokecrystal's text, from "It's super effective!" to
    "The SUBSTITUTE took damage for …!", along with the cart's sleep and
    confusion animations.
  - **Outside the fight:**
    - PAY DAY pays out on Red and Gold (doubled under AMULET COIN on Gold),
      including Red's escapes that pay on the cart.
    - A level-up in the middle of a fight reaches the referee's stats.
    - HEAL BELL's cures are written to your save.
    - Gold time-of-day evolutions after a refereed fight see the clock
      again.
    - A co-op joiner keeps an item it steals or catches when its own game
      data says that foe can hold it.
    - The move list shows each cart's PP Up cap.
  - **Running in co-op.** A wild fight in co-op now rolls the cart's escape
    odds, so "Can't escape!" can happen.
  - **Catching.**
    - Gold uses its own catch formula (pokegold's): the ball table includes
      Kurt's balls, with the cart's own bugs in them, plus Gold's HP
      arithmetic and wobble checks.
    - Red's GREAT BALL and ULTRA BALL no longer catch far more often than
      they should.
  - **Items that won't do anything** (a POTION at full HP, a cure with no
    matching status, an X ACCURACY already in effect) are refused as on
    the cart: the bag and the turn are kept.
  - **STRUGGLE** comes up when the only move with PP left is the disabled
    one.
  - **Knockouts:** a fight against the computer that ends with both last
    POKéMON fainting is a loss, as on the cart.
  - **How it works.**
    - The referees' random numbers take the generator's high bits.
    - Sheets carry each mon's base stats, DVs, stat exp, PP Ups and (on Gold)
      happiness and gender.
    - Move rows carry Gold's priority; Red rulesets carry the type chart's
      row order.
    - A mid-fight level-up rides the existing moveset message; outcomes
      carry Pay Day coins.
    - The plan is `docs/plans/gen12-referee-gaps-fix.md`.
- **The computer plays as the cart, and the battle screens say what the cart
  says.** The last differences listed for the Red and Gold referees are
  closed, in the hub's copy and the LAN host's alike, and the Lua and Node
  copies were fuzzed against each other with no mismatch.
  - **The trainer AI is the cart's.** On Red, pokered's `TrainerAI` runs in
    the computer's slot of the turn: each class's item and switch routine,
    its use budget, and the random byte it draws every turn while uses
    remain (generic trainers included), with EnemySendOut's party order for
    a replacement. On Gold, pokecrystal's `AIChooseMove` picks the move with
    every scoring layer the class has (and the carts' scoring bugs), a wild
    monster's move is the cart's random pick, `AI_SwitchOrTryItem` uses the
    trainer's two item slots or switches out (PURSUIT catches it), and the
    replacement is the cart's matchup pick. The computer carries no bag on
    either cart; its class data rides the NPC upload.
  - **Solo fights too.** A Red or Gold opponent in `SOLO BATTLES` is now the
    referee's cart AI rather than the engine's port, so it plays and draws
    exactly as in a co-op fight. A mod that registers its own `brain` for a
    Red trainer still picks that trainer's moves; extra scoring layers a mod
    registers are no longer run on Red or Gold.
  - **"Enemy" and "Your", per player.** Each line names the other side's
    POKéMON as "Enemy X" and your own (or your partner's) as plain "X", as
    each cart prints for its own player — on Gold in wild fights too, as
    pokecrystal does. Gold's screen-fade lines say "Your" or "Enemy" per
    player. "X fainted!" follows the same rule.
  - **The cart's line breaks.** Battle text breaks where the cart's does, and
    a three-row line scrolls its third row in as the cart's text box does.
    A battle line may be up to 80 characters on the wire; chat stays at 60.
  - **Knockouts after the move.** A POKéMON a move knocks out stays at 0 HP
    until the move is over: drain, recoil, PAY DAY, THIEF, RAGE and DESTINY
    BOND come first, then the faint, as on the carts.
  - **Running from a fight between players** prints the carts' lines: "Got
    away safely!" for the runner, "Enemy X ran!" (Red) or "Enemy X fled!"
    (Gold) for the other side.
  - **Animations.** Red: the cancelled FLY or charge, X items (yours and the
    computer's), LEECH SEED's drain from the seeder, the trainer's
    blocked ball, the charge and BIDE turns, THRASH's first turn, the
    status-effect shakes, and every hit of a multi-hit move. Gold: the
    cart's status, love, sandstorm, nightmare, curse, confusion-hit and
    stat-down clips, wrap and berry beats, the blocked ball, and every hit
    of a multi-hit move or BEAT UP. A move that
    misses plays no animation, as on the carts, and a residual or charge
    beat no longer pops a trainer callout. Red's arena adds the slow and
    light screen shakes that follow THRASH's first turn and the status
    shakes, and in a fight between players each side sees its own cart's
    beat when it is the one poisoned, burned, frozen or paralyzed.
  - **Traded EXP on Red** is decided by the POKéMON's original trainer, as
    the cart does it, and co-op fights now pay it too: ×1.5 and "a boosted".
  - **Smaller cart rules found on the way (Gold):** MIRROR MOVE, ENCORE,
    DISABLE and the rest see no "last move" after a move METRONOME, MIRROR
    MOVE or SLEEP TALK called; a charge turn prints no "used" line;
    SELFDESTRUCT clears the user's status and LEECH SEED; PURSUIT on a
    switching monster faints only that monster; TRIPLE KICK from behind the
    user's own SUBSTITUTE kicks ×2 / ×3 / ×4, the cart's quirk; a trainer
    split across two co-op seats has one kit between them.
  - **LURE BALL and HEAVY BALL** work on Gold: the fight's battle type and
    the species' weight now reach the referee. LOVE BALL and HEAVY BALL read
    a transformed wild monster the way the cart does.
  - The plan is `docs/plans/gen12-referee-remaining-gaps.md`.
- **SOLO BATTLES fights lone double battles on Gen 3.** A trainer who sends
  out two at once, on FireRed, LeafGreen or Emerald, is fought on the mod's
  referee instead of the cart's. That covers the Twins and couples on the
  routes, and gym doubles like Tate & Liza with their badge.
  - **Two from one team, as on the cart.** Either slot switches in any bench
    monster, a fainted slot refills from the whole team, and with one left
    only one comes out. A REVIVE used while a slot stands empty sends the
    revived monster into it at the end of the turn. The trainer's side works
    the same way.
  - **Two commands a turn.** Each is checked as you make it, so a disabled
    move, an item that would do nothing or a trapped switch is refused then,
    in the cart's words. B on the second monster's menu goes back to the
    first's.
  - **Aiming.** Single-target moves aim at either foe or your partner. You
    are asked only when more than one other battler stands, and a Ghost's
    CURSE is aimed as the cart aims it.
  - **The trainer AI.** FireRed / LeafGreen aim at a random foe and Emerald
    scores every target. Emerald runs its double-battle AI script, so it
    keeps an EARTHQUAKE off its own partner and fires a Fire move into a
    Flash Fire partner.
  - **Rewards.** The prize is doubled, EXP is split per participant, and Pay
    Day, the Amulet Coin, learn-move and evolution all work. Emerald's TV
    records both monsters.
  - **Both battle screens.** The arena seats the trainer behind both foes.
    `CLASSIC BATTLE UI` draws the cart's own double screen: two healthboxes
    a side, the target blinking while you aim, the move preview, and START
    for HP figures.
  - **When it is handed back.** With fewer than two usable POKéMON the fight
    goes back to the cart, which refuses it in its own words. Two trainers at
    once and Steven as a partner are the next entry's.
  - **How it works.** The referee's twins share one team across two seats
    (`seats = 2`; `docs/plans/gen3-battle-sheet.md` §1.3). One-seat fights
    replay byte for byte, held by the turn-parity fixture. The plan is in
    `docs/plans/gen3-solo-doubles.md`.
- **SOLO BATTLES takes every other Gen 3 fight a player can walk into.**
  Each family is its own module behind one kind registry
  (`SoloBattle.registerKind3`, `src/Solo3/`):
  - two trainers at once, and Steven beside you (Emerald, `Doubles.lua`);
  - the Safari Zone, on its own screen (`Safari.lua`);
  - roamers, scripted wilds and legendaries, and the POKéMON TOWER ghosts,
    veiled and unveiled (`Legend.lua`);
  - the Battle Frontier's seven halls and three Battle Tents, Trainer Hill
    and Secret Bases on Emerald, and the Trainer Tower on FireRed /
    LeafGreen (`Facility.lua`); the Battle Tower multis with a partner and
    the Battle Pike's two-trainer room (`FacilityMulti.lua`);
  - the first battles, in Oak's lab and with Birch's ZIGZAGOON
    (`First.lua`);
  - the tutorials: the old man, WALLY, and the POKé DUDE through the
    TEACHY TV (`Tutorial.lua`). What a demonstration lends you, a party or
    a bag, is given back when it ends. A save while it still holds them is
    refused, and one left behind by a crash or a hot reload is given back
    before the next save (`src/Borrow3.lua`).

  Link battles and the e-Reader trainer stay the cart's (see Known). The
  plan is `docs/plans/gen3-solo-remaining-fights.md`.
- **The encounter divert on Gen 3.** Step encounters are taken through the
  public `encounter.roll` hook. Trainers, and the wild fights that never pass
  that hook (fishing, Rock Smash, Sweet Scent), are taken at one contained
  wrap of the engine's `BattleBridge.start`, which runs the cart's own
  post-battle steps and the trainer opcode's own continuation when the mod's
  fight ends. The proposed upstream seam that would replace it is in
  `docs/upstream/gen3-spawn-npc.md`.
- **The arena and a GBA CLASSIC BATTLE UI on Gen 3.** The arena draws the
  carts' own 64×64 pics seated at their cart elevation, animated 32×32 icons,
  overworld walkers and trainer pics, a backdrop built at runtime from the
  cart's own battle background, weather overlays and the Substitute doll.
  `CLASSIC BATTLE UI` draws a FireRed / Emerald-style battle screen from the
  cart's own chrome (HP boxes, EXP bar, party balls, action and move menus
  with PP and TYPE, party / bag / target pickers, 2-on-2 and 3-on-3 focus).
  Every Gen 3 move and item resolves a particle look.
- **Gen 3 test runs.** `tests/drivers/run-mmo-e2e-gen3.sh`
  (`GEN3_GAME=firered|leafgreen|emerald`) — presence, chat, social, trade,
  then a mediated 1-on-1 on the arena and one under `CLASSIC BATTLE UI`, and
  inside a party a co-op wild fight (EXP, a level-up), a co-op catch with the
  nickname grid and a co-op trainer walked into (the divert, a POTION, the
  flag on both carts); `run-trip-e2e-gen3.sh` (a Node hub on
  `--generation 3` with FireRed, FireRed and Emerald, including a
  FireRed-vs-Emerald 1-on-1); `run-mismatch-e2e-gen3.sh`,
  `run-battlefield-e2e-gen3.sh` and `run-solo-battle-e2e.sh --gen3` (Pay Day,
  both kinds of draw, overworld weather, and every fight family SOLO
  BATTLES takes: the field, the Frontier, the Trainer Tower and Hill;
  `SOLO_LEGS` narrows it). `GEN3_LEGS` narrows a run to some
  legs. Each leg has a screenshot and an `index.html` contact sheet
  (`tests/drivers/shots_index.py`); the README's Gen 3 gallery is cropped
  from them (`docs/screenshots/gen3/`). `.env` takes
  `FIRE_RED_ROM_PATH`, `LEAF_GREEN_ROM_PATH` and `EMERALD_ROM_PATH`. Headless:
  `tests/gen3_*.lua`, `tests/trade3.lua`, `tests/battle_sim3_*.lua`,
  `server/gen3.test.js`, `server/battle3_*.test.js`, and a tri-generation
  load block in the main suite.

### Changed

- **PROTOCOL is now 30.** `generation` on `mmo.hello` reads 1, 2 or 3, and a
  generation a hub does not know is **refused** instead of clamped to 1 — a
  protocol-29 hub admitted a FireRed client into a Red room. A hello with no
  generation is still read as Gen 1. The hello also carries the cart
  (`version`: `firered`, `emerald`, `red`, `gold`, …), kept only when it
  belongs to the admitted generation and carried on every presence, so a
  viewer maps another cart's sprite through the cart it came from. The Gen 3
  battle-sheet dialect (abilities, held items, natures, IVs to 31, EVs to
  255) is part of the same number. An older mod or hub is refused at the door
  with a sentence naming both versions: **update the hub and the mod
  together.**
- **Hubs lock to generation 3.** `--generation 3` on the CLI, `hub.js` and
  both deploy scripts, `"generation": 3` in `config.json`, or
  `RBY_MMO_GENERATION=3`; `HOST GAME` on a Gen 3 boot locks the room to 3 by
  itself. `status.json` and `rby-mmo-hub stats` now report the generation
  beside the protocol (`3 (Gen 3 / FRLG + Emerald)`). `run-server.sh` and
  `upgrade-server.sh` refuse — not warn — a Gen 3 lock on a release older
  than protocol 30, before anything is written or built, since that hub would
  read 3 as 1 and turn every Gen 3 player away.
- **No `B TO RUN` row on a Gen 3 boot.** The carts have Running Shoes of their
  own and never call the hook that row switches. A stored value is kept for
  a Gen 1 boot of the same copy.
- The manifest description now names all three generations.

### Fixed

- **Classic party-ball rendering** uses the engine-owned sheet and palette,
  clips empty slots to the actual party size, and passes the ROM-cache path
  lint gate. Under a GBC colour palette the engine's own redraw of the row no
  longer brings the empty slots back over the foe's picture.

- **Gen 3 mid-battle growth reaches the referee.** Single and double battles
  now send the new level, combat stats and HP maximum, including levels that
  teach no move. The Lua and Node referees keep existing damage, stages and
  Transform copies. Protocol **31** refuses older hubs that would drop this
  growth.
- **Gen 3 SKETCH updates the move menu and the party.** The copied move and
  PP persist after NPC battles; link battles update the menu while preserving
  the saved party. A save that keeps empty move slots (a Smeargle knowing
  SKETCH alone) takes the copied move too.
- **Neighbouring maps keep their people.** A player standing on a connected
  map the engine had not finished preparing left that map without its
  trainers and townsfolk — not drawn, not blocking — until you changed maps.
  The mod now waits for the engine's own preparation and drops a holder it
  made once nobody is standing there.
- **Gen 3 fights that lose their screen give back what they borrowed at
  once.** A POKé DUDE quit whose screen stayed up now ends as a draw instead
  of a black, input-less screen; a fight screen that leaves the stack hands
  the battle back to the game and returns any borrowed party or bag on the
  next frame rather than at the next save; and the game's own TEACHY TV
  (SOLO BATTLES off) settles a leftover borrow before it backs up your bag.
  The bag and START menus are closed again behind a demonstration.
- **A knockout draw is only promoted to a win on the save it started on**,
  so loading another save mid-fight cannot pay a prize into it.
- **Battle Palace and POKé DUDE turns.** A turn the referee answered during
  the Palace's short wait no longer files a second pick, and a refused
  POKé DUDE replacement keeps the replacement picker open.
- **Steven's multi battle** checks your own half of the party for a monster
  that can fight, not his.
- **Cross-region trades on builds without the engine's link check.** A
  FireRed / LeafGreen save without the National Dex is refused before any
  pick, as the carts refuse it, and a Ruby / Sapphire partner the engine
  clears is no longer turned away by the fallback.
- **Ruby and Sapphire can trade with FireRed / LeafGreen.** A Ruby or
  Sapphire save refused every FireRed partner for a cross-region unlock those
  carts never set; it now trades as the carts do, and what it receives is
  still checked against FireRed's own rule.
- **The "not saving" line reads as a sentence.** A tutorial and a POKé DUDE
  demonstration holding your bag at once read "your bag pockets and bag and
  party"; it now says "your bag and party".
- **Crystal names its cart to the hub.** Gen 2 hellos now carry the version,
  so fights against the computer use Crystal's damage rules when appropriate.
- **Badges no longer boost fights between players on Red or Gold.** A
  hub-refereed 1-on-1 or party-against-party fight applied each player's
  badge boosts, so a player with more badges hit harder in ranked play. The
  carts never do that in a link battle: Gen 1's ApplyBadgeStatBoosts and
  Gen 2's BadgeStatBoosts return early. The Gen 1 / Gen 2 referees now ignore
  badges in those modes and on the opponent's side. Fights against the
  computer keep them.
- **Gold's badges never counted against the computer.** The Gen 2 referee
  looked up Red's badge names (BOULDERBADGE …), so a Gold player's badges
  never matched. Gold clients also never sent their Kanto badges. Now:
  - **Stat boosts follow Gold's rules:** Zephyr Attack, Mineral Defense,
    Plain Speed, and Glacier Sp. Atk with the cart's quirky Sp. Def check,
    capped at 999.
  - **Type badges are new:** owning a type's badge (Zephyr Flying, Hive Bug,
    … all sixteen) adds 1/8 to that type's damage, as Gold does.
  - **Red's boost gets its 999 cap.** It is now capped like pokered's.
- **Red and Gold damage now follows the carts.** The referees had their own
  order for several steps; each now follows pokered or pokecrystal,
  including the carts' known quirks:
  - **Badges and stat stages.**
    - **Red** keeps its battle stats the way the cart does, including two
      glitches. Every stat move re-applies every badge to your stats (the
      badge-stacking glitch), and a burn or paralysis penalty lands again
      on the other side.
    - **Gold** applies stages, then badges, then burn or paralysis.
    - **Both:** stat stages now reset when a POKéMON switches in or faints.
  - **Critical hits.**
    - **Red:** a crit ignores stages, badges, burn and screens. FOCUS ENERGY
      with a high-crit move follows the cart's arithmetic.
    - **Gold:** a crit ignores them unless the defender's stage is lower
      than the attacker's.
  - **REFLECT and LIGHT SCREEN** double the defending stat instead of halving
    the damage afterwards. Casting one that is already up fails, and they
    don't count on a crit.
    - **Red:** a screen belongs to the POKéMON and leaves with it.
    - **Gold:** a screen covers the side for five turns.
  - **Big numbers:**
    - **Red:** wraps large stats the way the cart does.
    - **Gold:** halves them as Gold/Silver or Crystal does.
    - **Both:** the base damage is capped at 997 + 2 before the type and
      same-type multipliers, as on the cart. Explosion halves the defense at
      the cart's step.
  - **Confusion self-hits** use stages, badges and burn.
    - **Red:** the self-hit uses the opponent's REFLECT.
    - **Gold:** the self-hit uses your own side's REFLECT. It halves your
      defense when the chosen move was EXPLOSION or SELFDESTRUCT. Both are
      cart quirks.
  - **Gold's STRUGGLE** has no type: no same-type bonus, and it hits GHOSTs.
  - **METRONOME and MIRROR MOVE on the last PP:** the move they call no
    longer takes STRUGGLE's recoil.
  - **Gold flinches:** a flinch no longer carries over to a POKéMON that had
    already moved. A sleeping or frozen POKéMON checks that first.
  - **RAGE builds only where the cart builds it:** after an opponent's move
    hits, including a hit a SUBSTITUTE takes. It no longer builds from
    poison, burn, LEECH SEED, recoil, a confusion self-hit, or the hit that
    knocks it out.
    - **Red:** each build raises Attack.
    - **Gold:** each build adds to RAGE's own damage, as the cart's counter
      does, instead of raising Attack. A raging POKéMON is no longer locked
      into RAGE.
  - **Gold's turn checks run in the cart's order.** Full paralysis is rolled
    last, after confusion and a disabled move. A move's secondary effect no
    longer lands on a POKéMON the hit knocked out.
  - **Red's multi-hit moves and SUBSTITUTE:** DOUBLE KICK, TWINEEDLE, FURY
    ATTACK and the rest stop when their first hit breaks a SUBSTITUTE, as on
    the cart. A break on a later hit still lets the remaining hits land.
- **Secondary effects never happened in Red and Gold fights the mod
  referees.** No EMBER ever burned, no BITE flinched, no BODY SLAM
  paralysed, and no AURORA BEAM lowered Attack, in solo, co-op and PvP
  alike. The client sent each move's effect chance from a field neither
  cart's data has:
  - **Red** keeps the odds per effect, not per move. The referee now uses
    pokered's own: 26 or 77 in 256 for burn, freeze, paralysis and flinch,
    52 or 103 for poison, 85 for a stat drop, and 25 for confusion. Each
    effect also checks what the cart checks first: a SUBSTITUTE, a target
    that already has a status, and a target of the move's own type.
    - A FIRE move thaws a frozen target.
    - MIST doesn't stop a side-effect stat drop.
    - The computer's side-effect drops miss a further 25% of the time, as
      on the cart.
    - Nothing lands on a POKéMON the hit knocked out, or through a
      SUBSTITUTE the hit broke.
  - **Gold** keeps them per move as `effectChance`, which the client now
    reads. THIEF steals live again because of it. Gold's own conditions
    apply too:
    - no poisoning a POISON type;
    - no burning or freezing a POKéMON of the move's own type;
    - a burn-family hit thaws a frozen target;
    - no flinch on a sleeping or frozen target;
    - the computer's stat drops, its GROWL and its AURORA BEAM alike, miss
      a further 25% of the time.
- **Gold's high-crit moves were never high-crit in a refereed fight.**
  Gold's high-crit list is now the cart's: KARATE CHOP, RAZOR WIND, RAZOR
  LEAF, CRABHAMMER, SLASH, AEROBLAST and CROSS CHOP.
- **Red's evasion was inverted.** DOUBLE TEAM and MINIMIZE made the user
  easier to hit. Raised evasion now lowers the hit chance, as on the cart.
- **Red: confusion survived a switch-out.** Switching now clears it (and a
  pending recharge), as the cart's send-out does.
- **Red: poison, burn and LEECH SEED ticked at the end of the turn.** They
  now hurt right after each POKéMON's own move. A knockout ends the turn
  before the slower one moves.
- **Gold: a forged level-up could raise a POKéMON's stats mid-fight in a
  fight between players.** No cart levels a POKéMON in a link battle; the
  hubs now ignore those messages in PvP, and the referee checks every
  level-up it receives.
- **A LEECH SEED knockout froze Red and Gold fights.** When the drain fainted
  the seeded POKéMON, the referee read the seed it had just cleared and
  stopped mid-turn. The fight now goes on.
- **The Node hub aimed a released BIDE at the wrong POKéMON in co-op.** A
  BIDE stored against the first seat on the other side was released at the
  second one, because the hub's copy of the referee read seat 0 as "no
  target". The hub and the LAN host now agree.
- **On Gen 3, a wild POKéMON or a trainer could steal your item.** THIEF and
  COVET used by the computer now steal nothing, and its TRICK fails, as on
  FireRed and Emerald outside link battles. THIEF used by you still keeps
  what it takes, and fights between players are unchanged.
- **Gold: a mediated fight re-sent learned moves with the Gen 1 effect
  table.** `sheetMoves` dropped the generation, so a move learned mid-fight
  on Gold went to the referee with Red's effect id. It keeps the generation
  now (regression test in `tests/mediated_battle_client.lua`).
- **Gold: co-op item effects came from the Gen 1 table.** Berries and Kurt's
  balls were looked up among Red's items. Co-op now reads each generation's
  own item effects.
- **Gold: the co-op prize went to the wrong wallet.** The synthetic trainer
  prize was written to `save.money`, which Gold does not read (it keeps
  `save.player.money`). It goes through `Gen.money` now.
- **A trade whose apply returned nothing was reported as a success.** A
  `Trade2` (and now `Trade3`) apply that answers nil is a failed trade: the
  player is told, and nothing is saved (pinned in `tests/trade2.lua`).
- **The main suite is green again.** The co-op party block and the NPC RUN
  block were stale after #87 and #86, and the victories-table scan could
  reach a helper function first and crash intermittently at the gym-music
  block; it now skips non-table entries.
- **A co-op fight given up during setup kept everyone busy for an hour.**
  When one client could not set a co-op fight up (a team that would not
  pack, a field it could not read, a trainer that cannot fight two), it gave
  up without telling the hub. Since #87 that left every player in the fight
  refused any trade, 1-on-1 or co-op until the hub's hour-long sweep, and a
  partner still setting up waited for good, their trainer held. Giving up
  now sends the goodbye a finished fight sends: the hub frees every seat and
  calls the fight off, and a partner still setting up is told "The battle
  was called off." and fights their trainer alone. The hubs are unchanged
  (regression tests in `tests/rby_mmo_test.lua` and `tests/gen3_coop.lua`).
- **The release archive carried test code.** Thirty-four Gen 1 and Gen 2
  drivers, suites and parity fixtures, a config backup and a scratch log had
  no `.modkitignore` line, so the release zip shipped them (the workflow drops
  only listed paths and `docs/`). Every file under `tests/` is now listed,
  the new Gen 3 ones included, and so are the unlisted plans and screenshots
  for a locally built `modkit pack` — among them the review captures under
  `docs/screenshots/nicknames/`, which were named by a directory line
  `modkit pack` never matches.

The Gen 3 review round, before release — none of these reached a published
version, but each was a real failure on a live boot or on the wire:

- **A Gen 3 trade could duplicate a POKéMON.** The peer was shown a snapshot
  of the party while the pick and the apply went by slot, so reordering the
  party while the picker waited duplicated a mon. Picks map to the
  snapshot, the confirm re-checks identity (species, personality, OT, egg,
  item), the apply swaps by identity, and the field and `START` are held from
  the pick until the save.
- **Frozen, doubled avatars across seamless map edges.** The engine's ghost
  capture copied remote players into the neighbouring map's draw pool; they
  are now retired and purged from every pool on each map change.
- **A peer's sprite could be any cart graphic** — a Cut tree or a boulder —
  and hijack the viewer's A press. A viewer draws only the curated looks and
  player-trainer graphics; NPC walkers on the arena draw as themselves.
- **A fight between players changed the saves.** A PvP spar moved held items
  between saves, left a THUNDER WAVE's paralysis in the save, and a party
  against party banked EXP and could white out the loser. Every PvP mode,
  on Red and Gold as well as Gen 3, now leaves both saves as the carts'
  Cable Club does: no status, HP, PP, EXP or vitamin is written home, and
  nobody whites out after a spar.
- **The co-op divert could freeze or loop.** A trainer wait that ended with
  no partner froze the field (the cart's own fight now starts at once); a
  wild fight handed back to be fought alone was re-diverted forever; a stand-in
  from before a soft reset or `CONTINUE` could start a stale fight.
- **Co-op and solo endings.** A won co-op fight could still white out a
  partner whose own team had fallen, halting the leader's beaten-trainer
  script with it; a trainer draw was answered to the script as a win (flag set,
  beaten script run, a badge possible), and a draw with the team standing let
  the post-battle bytes run (a gym leader's TM with no badge). A won fight
  never whites out now, and a standing draw halts the trainer's script with
  the trainer unbeaten.
- **A Ghost's CURSE in a double cursed the first foe, whoever was aimed
  at.** It is now aimed like any single-target move, in solo doubles and in
  co-op alike: the move menu asks a Ghost where to lay it, as the cart's
  does. When nobody aims it (a co-op computer seat, a timed-out seat,
  Encore, Sleep Talk), it curses the battler opposite the user, as the
  cart's AI and `foeOf` do.
- **The referee could stall on crafted rows.** Nature Power / Sleep Talk /
  Assist / Mirror Move rows that called each other recursed until a stack
  overflow and a timeout draw; calls are capped at depth 3. The same pass
  brought BattleSim3 and `server/lib/battle3` closer to the carts (end-of-turn
  berries, Clear Body / Mist, Substitute, multi-hit move ends, Baton Pass,
  Pursuit, Future Sight, 3-on-3 Intimidate and more, all in both twins; the
  three cart quirks kept on purpose are in `docs/plans/gen3-battle-sheet.md`
  §9.1). Solo trainers follow the carts' AI scripts more closely, FireRed's
  rival and Champion keep their names, and the engine's end-of-battle
  effects (Emerald's Pokérus and TV, FireRed's quest log, `battle.ended`) run
  after a `SOLO BATTLES` fight.
- **Overworld weather and TILT were never seen on Gen 3.** Two reads went
  through `package.loaded`, which the mod sandbox leaves empty: no wild,
  co-op or solo fight opened under the overworld's weather, and nameplates
  never gave way to the corner roster under the TILT pipeline. Both read
  through the engine adapter now.
- **Gen 1 / Gen 2 wire reads match 1.4.19 again.** A stray Gen 3 field could
  change how a Gen 1 or Gen 2 sheet, choice or event was read. Both hubs now
  read with the generation again: a 39,000-case differential against 1.4.19
  found 0 mismatches. The two hubs agree on every crafted edge case. This
  release's own additions are the only Gen 1 / Gen 2 differences: `traded` on
  Red and Gold sheets, Gold's held-item fields and Gold's `held` event (see
  Added).

### Known

- **FireRed / LeafGreen ↔ Emerald trades follow the carts' post-game rule.**
  Both saves must be far enough in: FireRed and LeafGreen once the cart can
  link with Ruby and Sapphire (the Sevii Islands post-game), Emerald once
  the player is Champion; a POKéMON from outside a cart's regional dex, or
  an egg, also needs that cart's National Dex. Same-region trades are free.
- **SOLO BATTLES leaves two kinds of Gen 3 fight to the cart.** Link
  battles (the Cable Club, the Union Room, the link multis, a recorded
  battle's replay), where another cart fights this one in lockstep: taking
  them would make the mod a party to the link. And the e-Reader trainer,
  which the engine does not implement on Emerald and which needs a scanned
  e-Card on FireRed / LeafGreen (`Config.SOLO_REFUSED_GEN3`).
- **LeafGreen has not been run live.** It shares FireRed's engine path and is
  covered by the headless suites.
- **Gen 3 reaches into engine internals** (`engine_internals`, declared since
  before this release) where the game3 mod API has no seam yet: avatars are
  injected into the engine's object list, and a player on a neighbouring
  map into that map's ghost pool (`Ghosts._pools`); the worn look wraps
  `OwSprites.playerGraphicsId`, trainer diversion wraps
  `BattleBridge.start`, and avatars are shielded from the FireRed quest-log
  recorder and Emerald's rotating-tile puzzle. Each wrap keeps the engine's
  original and is re-applied, never stacked, across a hot reload; all of it
  is written up as one upstream proposal in
  `docs/upstream/gen3-spawn-npc.md`, together with the seams for a player
  across a map edge (addendum B), a trainer draw (addendum C) and the
  TEACHY TV's demonstrations (addendum D). An engine update that renames
  one of those internals can break that feature on Gen 3 until the mod
  follows.
- **A remote player walking nearby can hold the VS Seeker's charge a
  moment**: the cart waits for every object to stop moving, avatars
  included.
- **A trainer drawn with your team still standing stays unbeaten.** The
  trainerbattle opcode has no answer for that ending, so its script is halted
  where it waited: no prize, no flag, no TM or badge. An unbeaten trainer who
  still sees you challenges you again — the cart's own sight check. A draw
  that leaves your team on nothing is a whiteout, as on the cart. A draw
  answer for the opcode, so the engine rather than the mod ends the script,
  is asked for in `docs/upstream/gen3-spawn-npc.md` (addendum C).
- **The bag works in a fight between players**, as it does on Red and Gold —
  this mod's rule for every generation; the carts lock the bag in a link
  battle.
- **A fight taken over from the cart never raises `battle.started`** (the
  engine's battle never starts); a `SOLO BATTLES` fight raises `battle.ended`
  when it is over, as the engine's own does.
- **What the Red and Gold referees still do differently from the carts** is
  listed, with where it lives in the code, in
  `docs/plans/gen12-referee-known-gaps.md`. The main items:
  - a move's animation plays before its "used" line, where the carts print
    the line first;
  - a few screens the client still words its own way (the send-out line by
    the foe's HP, EXP.ALL's lines, the catch follow-ups, the link result
    screen);
  - the referee's random-number generator is its own, though it draws at
    the carts' points.
- **Engine, not mod:** on a fresh Emerald save the heal point is still the
  moving truck, so a whiteout before the first POKéMON CENTER — the cart's
  or a mod-run fight's — respawns there.
- **Engine, not mod:** a FireRed / LeafGreen Trainer Tower trainer's line
  before the fight reads "(missing text)". The cart prints it with `msgbox
  gStringVar4`, and the engine's script VM reads that buffer only on Ruby
  and Sapphire.

## [1.4.20] - 2026-10-21

### Fixed

- **A full moveset can learn a move after a Gold or Crystal co-op fight.**
  Levelling a Pokémon that already knew four moves showed the announcement
  and then a dialog with no YES/NO. Answering was impossible, and when the
  battle ended the screen stayed white. The replace-or-skip prompt now opens
  after the fight, on the white return fade, and the map fades in after the
  answer. A Pokémon that also evolves is asked on the evolved form.

## [1.4.19] - 2026-09-29

### Fixed

- **Gen 2 battle sprites no longer have see-through whites.** On the arena,
  every white pixel inside a monster (eyes, teeth, PIDGEY's breast) showed the
  field through it. The importer already cuts out only the backdrop; the mod
  then keyed *all* white on top of that. Interior white is now the palette's
  white, as the cart draws it.
- **Battle-sprite mods reach party fights on Gen 2.** The arena and the
  classic stage read the species sheet raw, so a mod on `pokemon.sprite`
  reskinned solo fights only. Both now resolve the pic through that hook, and a
  `trueColor` answer is drawn as-is instead of being re-shaded.
- **CLASSIC BATTLE UI on Gen 2 is one stage again.** Gold asks an opaque
  screen for its surround even when it opts out of widescreen, and the mod
  painted the whole arena there, so the classic page sat on top of the arena
  and its mons. It now paints a plain surround. Co-op battlers on Gen 2 also
  carry their own classic pics (back for your side, front for the foes) in the
  species palette. Before, the only monsters on screen were the arena's. The
  classic stage's clips (your back pic above the menus, the PKMN picker) were
  set in window pixels, which on Gold is not the page's space. They now map
  through the page transform, so your own monster is no longer clipped out of
  sight.

## [1.4.18] - 2026-09-28

### Fixed

- **"Message too long." on ordinary traffic.** The dedicated hub checked its
  64 KiB line ceiling against everything received in one read rather than
  against one line, so a burst of normal-sized messages arriving together
  got the player refused with "Message too long." and disconnected — the
  message a player reported getting when starting a trade. The ceiling now
  applies to each line and to the
  unfinished one only. A game hosted from START > MMO had the same check and
  dropped the guest without saying anything; it now reads a bounded amount per
  tick, leaves the rest for the next one, and refuses only a genuinely
  over-long line, in the same words as the hub.

## [1.4.17] - 2026-09-20

### Fixed

- **Gen 2 effect aliases.** Crystal sheets name effects `EFFECT_SLEEP` /
  `EFFECT_DEFENSE_DOWN` / …, and BattleSim2 only mapped the charge/fly
  aliases. Every other status move packed as effect 0 and announced "But
  nothing happened" — Leer, Screech, Hypnosis, Lick's paralysis, Metronome,
  from players and NPCs. Engine 1v1 bypasses that table and was unaffected;
  Gen 2 solo-on fights use BattleSim2 and were hit by the unmapped aliases.
  The rest of the Gen 1-equivalent `EFFECT_*` names now map onto the
  existing handlers.

## [1.4.16] - 2026-09-20

### Fixed

- **Band and picker HP follow the display clock.** Arena plates drain
  `shownHp` while the list used to print truth `hp`, so SWITCH / item /
  target rows jumped to the new number while the plate was still crawling.
  Party and target HP text now prefer `shownHp` the way the target list
  already did.

## [1.4.15] - 2026-09-20

### Fixed

- **Classic Ether picker lists move names.** The 160×144 ITEM move list
  printed raw ids (`QUICK_ATTACK`). It now uses the same display names
  as FIGHT.

## [1.4.14] - 2026-09-20

### Fixed

- **Co-op faint line is not covered by WHO'S NEXT.** After a KO the
  replace picker already waited for the message box in input, but draw
  painted the bench list first, so the faint never appeared in the band.
  Battlefield and classic menus now keep the line up until the box is idle.

## [1.4.13] - 2026-09-19

### Fixed

- **Hub treats a mediated fight as busy.** Co-op fights set `battleId` /
  `coopBattleId` and never a `sessionId`, so the roster still showed those
  players as free and `mmo.request` delivered a second trade or battle ask.
  Occupancy now includes an unsettled fight and `coopBattleId` (a stale
  `battleId` pointer is healed, not treated as busy). The hub publishes
  them busy when the fight opens, and refuses those asks (and a late
  accept) as busy.

## [1.4.12] - 2026-09-19

### Fixed

- **Substitute blocks status and other foe-targeting primaries.** Sleep Powder,
  Growl, Disable, Transform, and Mimic failed through a sub (auto-AI already
  skipped those; humans and the hub did not). Recover, Swords Dance, Substitute,
  and Haze still run. Lua and JS twins.

## [1.4.11] - 2026-09-19

### Fixed

- **DIG turn-two test checks the foe's field slot.** 1v1 side-b is slot 3
  (`Events.fieldSlot`); the SolarBeam case already used 3. DIG still
  asserted slot 2, so "DIG turn two deals damage" was a false failure.

## [1.4.10] - 2026-09-19

### Fixed

- **Potion on a fainted mon no longer spends the turn.** The item-target
  picker already refused Revive on a living Pokémon. A Potion, Ether,
  status cure, or vitamin on a KO still committed, so the referee announced
  the use, spent the bag, then failed. Gen 1 prints "It won't have any
  effect" and stays on the picker. Co-op shows that line (then returns to
  the picker). The referee also refuses the same cases, so a submitted
  choice cannot spend the stack.

## [1.4.9] - 2026-09-19

### Fixed

- **1v1 RUN no longer pretends it's a trainer battle.** Picking RUN in a
  player-vs-player fight is a concession and ends the match. The menu used
  to print "No! There's no running from a trainer battle!" and then send
  the run anyway, so it looked like a wasted turn. 1v1 now says you
  forfeited, and only if the choice actually went. Wild still flees. NPC
  trainers print the vanilla refuse line and do not file run, so an
  honest menu cannot forfeit a gym.

## [1.4.8] - 2026-09-19

### Fixed

- **Gen 1 crit uses species base Speed; high-crit moves are wired.** Mediated
  Slash / Karate Chop / Razor Leaf / Crabhammer used ordinary odds because
  `_useMove` passed battle Speed (plus the Speed badge) into `Crit.check` and
  never set `highCritMove`. The upload now carries `baseSpd` and `highCrit` on
  the existing client sheet — the hub still has no ROM table.

## [1.4.7] - 2026-09-19

### Fixed

- **Co-op FIGHT and ITEM lists wrap.** Co-op UP/DOWN used to clamp at both
  ends while 1v1 FIGHT wraps like Gen 1. Move, bag, item-target, and
  Ether-style item-move lists now ring the same way. SWITCH / send-out
  still clamp.

## [1.4.6] - 2026-09-19

### Fixed

- **A fight the turn machine refuses no longer leaves the pairing stuck.**
  If parties and a ruleset had arrived but `Turn.attempt` / `Turn.create`
  still would not open the field, the hub logged and returned. The record
  stayed in `battles` with `sim = nil`, players kept `battleId` / `sessionId`,
  and nobody ever heard `battle_ready`. Assembly failure now aborts the
  mediated battle (`agree` — "The battle was called off."), drops the 1v1
  session and any co-op group, clears leftover `matches` / `coopMatches`
  so a later `mmo.result` cannot settle a fight that never opened, and
  both sides get an outcome. A refused co-op open no longer files
  settlement paperwork.

## [1.4.5] - 2026-09-19

### Fixed

- **A second mediated fight can no longer stack on a live one.** Duplicate
  `onSession` for a new named pairing drops the local screen (without
  `SESSION_LEAVE`, which would abandon the fight the hub already moved
  `battleId` to) and starts the new one. The same pairing is a no-op.
  `beginWildMediated` refuses a second fight without leaving.

## [1.4.4] - 2026-09-17

### Fixed

- **Disconnected seats cannot spend a turn.** After `disconnect()` (socket
  drop or SESSION_LEAVE) the choice clock already paused, but `submitChoice`
  still accepted answers from the same socket. The referee now refuses until
  `reconnect()`, and `_maybeResolve` waits on the same flag so a leftover or
  forced fill cannot complete the turn while anyone is away. The client
  `sendChoice` / `sendMediatedChoice` paths also refuse while awaiting
  reconnect or the transport is not ready, and do not mark the turn
  answered.

## [1.4.2] - 2026-09-16

### Changed

- **Classic mid-battle PKMN is a full-page picker.** SWITCH, item-target,
  and send-out stay on the fight screen (`Font.drawBox` / HudTiles, not the
  engine PartyMenu). A 5-tile preview of the highlighted mon sits above a
  6-row bag-icon list so a full party fits. HP:/XP: are 5px labels; the XP
  pill uses the poke-card EXP blue inside the 2px HP trough. Healthy mons
  leave the status slot blank.

## [1.4.1] - 2026-09-09

### Added

- **GSC Official Server, Gen 2 only.** Gold / Silver / Crystal boots see
  `GSC MMO OFFICIAL` (`play2.rbymmo.com:25565`, code `NWH9PT`) at the top
  of SERVERS. Red / Blue / Yellow still see only `RBY MMO OFFICIAL`. Each
  official refuses a typed join from the other generation.

## [1.4.0] - 2026-09-09

### Added

- **Party menu WILD / NPC coop toggles, on by default.** While partied,
  PARTY offers separate `WILD: ON`/`OFF` and `NPC: ON`/`OFF` rows so you
  can walk together and still fight grass or trainers alone. Off skips
  divert and auto-join of that kind (Gen 1 and Gen 2); JOIN on the
  partner still takes a standing offer. An opted-out member of a
  3-person party is not pulled in when someone else joins (`skip` on
  the wait, not a decline). Toggles re-read from the save on a
  playthrough swap.

## [1.3.1] - 2026-09-06

### Fixed

- **Classic FIGHT shows TYPE and PP.** The 160×144 move list was names only
  (and scrolled three at a time). It now lists all four known attacks and
  the selected move's TYPE/ + current PP, same pane as co-op.
- **Classic battle text stays inside the box.** Long lines such as "It's
  not very effective" wrap to the 18-column grid instead of clipping the
  right border; extra spaces collapse first.
- **Classic HP bar crawls after the move.** Damage no longer snaps the
  plate the instant the event arrives. The bar waits for the anim, then
  drains to the new HP.
- **Opponent remaining party on classic.** Trainer / PvP / 2×2 / 3×3 /
  NPC fights draw one pokéball row on the foe HUD's bottom tile (filled
  = living, hollow = fainted). Wild stays empty, like vanilla.
- **Classic Dig and Fly wait a turn.** Charge hides the user; the landing
  anim and HP drain wait for the release turn.

## [1.3.0] - 2026-09-04

### Added

- **CLASSIC BATTLE UI, off by default.** A mod-manager toggle that swaps
  MMO fights onto the existing 160×144 Gen 1 chrome (engine `Font` /
  `HudTiles` from the player's ROM — those pixels never ship). 2×2 and
  3×3 keep one center pair and put every living field seat on side
  thumbnails, including the one in the middle (the same 16×N party-menu
  bag icons as the 6-member list, not scaled battle pics). Moving
  "Attack who?" slides the center foe to the current target. On-field pics use integer 1×/2× like vanilla
  (Gen 1 backs at 2×) — no 1.5× lane-clamp shrink. Turns, items, status,
  PP, and an EXP bar on the focused ally all stay. The flip latches at
  the next battle so a live fight cannot change skins mid-turn.

- **One-shot Docker install, and a matching upgrade, for a dedicated hub.**
  `scripts/run-server.sh` is the VPS walkthrough as a script: Docker if the
  box has none, a clone of the newest GitHub *release* (not `main`, and not
  a version stamped into the file), `compose up`, wait until healthy, then
  print the join code on that terminal. `scripts/upgrade-server.sh` moves
  an existing clone onto that same latest release, or `--version vX.Y.Z`,
  rebuilds, and leaves the named volume — so the passcode friends already
  have stays. PROTOCOL is named when it changes, because a hub that has
  moved and a zip that has not refuse each other. `--generation 1|2`
  (default 1, RBY) locks the hub to a cart generation and writes
  `RBY_MMO_GENERATION` into `server/.env`; upgrade keeps that lock so a
  Gold hub is not reset to 1. The VPS section of `server/README.md` now
  points at the pair instead of five commands to copy.

### Fixed

- **JOIN CODE "B ERASES" sat on the box border.** The hint used
  `32 + (rows+1)*16`, which for the four-row digits page is y=112 —
  the bottom border tile. It now uses the same origin as the grid
  (`24 + (rows+1)*16` = 104) and stays off the five-row letters page,
  which already fills the box.

## [1.2.2] - 2026-09-02

### Fixed

- **FIGHT now shows live PP during a mediated battle.** The referee already
  spent PP (a 0-PP move was locked), but the menu still printed the count
  from the upload at `start()`. A `moves` event now follows a spend or an
  Ether on the fielded mon, stamped with `mon` (the party index) so the
  client writes that sheet. Transform and Mimic still omit `mon` and only
  overlay the copied list — including a mirror match, where the ids are
  the same. A bench Ether still restores PP and does not redraw FIGHT.
  Both gens. No PROTOCOL bump: `mon` was already a legal battle-event
  field.

## [1.2.1] - 2026-09-02

### Added

- **Custom battle backgrounds.** Drop 640×360 PNGs into
  `assets/battle/custom/` as `wild.png`, `indoor.png`, and `gym.png` to
  replace the ROM-stamped arena for that kind of fight. Optional
  `wild_field.png` / `indoor_field.png` / `gym_field.png` draw on top of
  the background (or on the ROM / authored fallback when only the field
  file is present). A missing file keeps today's look. Next fight picks
  the files up; no extra permission, no bytes shipped.

## [1.2.0] - 2026-09-01

### Changed

- **A release is the version in `manifest.json`, or it does not ship.**
  Pushing to `main` no longer auto-bumps the last tag, and it no longer
  takes a number from a `workflow_dispatch` input or a `[release X.Y.Z]`
  line in the commit message. Those paths could publish a version the
  tree never declared. If the manifest is the same as, or lower than,
  the latest `vX.Y.Z` tag, the job fails. The workflow runs only after
  a merge to `main`, not on pull requests.

- **Parties hold three, and a 3-wide fight is legal.** `PARTY_MAX` is 3.
  A pair can invite a third; one of three leaving leaves the other two.
  Party PvP is 2-on-2 or 3-on-3 only (mismatch is refused). A 3-player
  party vs a trainer seats up to 3 foe mons; vs wild still one wild.
  **PROTOCOL is now 27.** Older hubs still pair-only / 4-slot field.

## [1.1.11] - 2026-09-01

### Fixed

- **Dig, Fly, and the other two-turn charge moves now play as two turns.**
  Dig slides under the field and stays gone; Fly lifts off and stays gone;
  both come back on the hitting turn. SolarBeam, Skull Bash, Razor Wind and
  Sky Attack stay visible and only glow on the setup beat. Hits-while-hidden
  follow the cartridge per generation (Gen 1 Swift / Thunder; Gen 2
  Gust / Twister / Earthquake and the rest of the engine table). A faint or
  send-out drops the hide so the sink and the replacement stay visible. Gold
  uploads `EFFECT_FLY` / `EFFECT_SOLARBEAM` as charge moves instead of
  resolving them as a one-turn hit.

## [1.1.10] - 2026-09-01

### Fixed

- **Mons can learn or replace a move during a mediated battle.** A
  level-up (or the evolution that follows) used to write the new move
  onto the save copy only — or bank a full moveset until after the
  fight — so the FIGHT menu still showed the uploaded sheet and the
  referee still executed the old move at that index. A free slot now
  lands on the save mon *and* the fight sheet, then goes out as
  `mmo.battle_moveset` (PROTOCOL 28) so the new move is usable this
  fight. A full set on 1v1 / wild opens the generation's own forget
  prompt mid-award (Gen 1 `MoveLearnMenu`, Gen 2 `Game2:learnMoveOn`)
  and holds that client's queue until they answer. Co-op still banks
  the fifth move for after the fight — a forget menu would stall the
  other humans through the hub's choice timeout. Leftovers still ride
  out with `toLearn` if they leave before answering. Both gens.

## [1.1.9] - 2026-08-31

### Changed

- **The battlefield is a Pokémon-like outdoor field, not a sports pitch.**
  A live fight stamps the player's own tileset into the two-platform
  layout — ROM pixels at runtime, never committed. A route or cave
  uses OVERWORLD / forest / cavern blocks (grass + tree-wall `$0F` on
  the overworld sheet). A house, mart, or bedroom uses that indoor
  sheet's plain floor and wall, not Pallet roofs. Gyms keep their own
  sheet. `assets/battle/outdoor_grass_arena.png` and
  `assets/battle/indoor_house_arena.png` are original pixel art (the
  outdoor and indoor generators) and are only the no-ROM fallbacks.
  Seat layout is unchanged. README **BATTLE — ANYWHERE** now shows the
  three looks: route grass + tree wall, indoor house floor, Pewter Gym's
  own sheet. A gym or cave with no grass tile uses that sheet's plain
  floor, not the first striped hybrid (which stamped as scanlines). A
  gym rim is the sheet's Rhydon statues, and the fight wears that
  town's palette (`PEWTER_GYM` → PEWTER) rather than inheriting ROUTE.
  Gold gyms keep `TILESET_GYM` even though every Johto gym is
  `environment = INDOOR`; walkability comes from `COLL_*` quads when
  the sheet has no Gen 1 `walkable` list; multi-floor ids like
  `BLACKTHORN_GYM_2F` still name the town; and the bake uses the GBC
  environment set, not an SGB name (`AZALEA` is not in Red's pack).

### Fixed

- **Levels gained in a co-op battle now offer evolutions.** The engine
  moved that check onto `BattleState:finish` (on the battle screen, before
  the white-out). A 2-on-2 never runs that finish — it pops the buried
  battle up front and only called `afterBattle`, which does not walk
  `leveledUp` — so a Caterpie that hit 7 in co-op stayed a Caterpie until
  the next wild level-up or a Rare Candy. The co-op screen already recorded
  who levelled; both the walk-in and invite-joiner exits now run the
  engine's own `Evolution.checkParty` (and Gold's `Evolution.plan`) off
  that set.

- **After a catch, the name and status screens fill the window.** On the
  Gen 1 battlefield those pages are still 160×144, and the engine keeps the
  640×360 arena underneath them, so the letter grid and the STATUS /
  Attack / Defense / Speed / Special page sat as a postage stamp in the
  middle of the fight. They now take the window (fill-scale at Game Boy
  size) for the catch, and the status page is shown before the nickname
  question so the numbers are readable.

### Added

- **Mid-battle evolutions on co-op / MMO / solo custom fights.** A level-up
  that qualifies now plays the evolution movie on the arena after that
  mon's "grew to level N!" lines — flash, sparkle, B-cancel after the
  80-frame grace, same clock as the engine's EvolutionState — instead of
  waiting until the fight ends. Accept and cancel both stick: the
  after-battle check will not re-offer a prompt the player already
  answered. Local only, same contract as exp and levels: the save and
  this client's sprite update; the hub and everyone else keep the
  uploaded pre-evo sheet for the rest of this fight.

- **The POKéMON menu shows the POKéMON.** Picking who to send out — the
  `PKMN` command mid-fight, the forced pick after a faint, and the party
  an item is aimed at — used to be a list of names and HP over an
  otherwise empty band. The panel now keeps a gutter on its left and
  draws the highlighted monster in it, minimized from the *same* battle
  front pic the arena is standing on: same art, same palette, same
  mirror, so what the menu shows and what is on the field are one
  picture rather than two. Every screen the arena serves gets it —
  co-op, MMO and solo fights alike.
  - **The arena's art, borrowed rather than re-derived.**
    `Battlefield.drawListPanel` grew a `front` field per row and
    `Battlefield.listPreviewRect`, the pure geometry the gutter is cut
    with; the two battle screens resolve a party monster's pic through
    the same resolver their field seats use. It is the SAVE monster that
    is asked for it in an MMO fight, not the uploaded sheet — a wire
    sheet carries no shiny flag, so asking it would have painted a shiny
    bench monster in the ordinary palette.
  - **The gutter is reserved by the list, not by the row.** A monster
    whose pic will not resolve leaves the gutter empty instead of
    collapsing it, so no label slides sideways as the cursor moves past
    it; a caller that boxes the list into part of the band drops the
    gutter whole rather than squeezing the rows. Nothing else changes:
    a MOVES or ITEMS list carries no front pic and is drawn exactly as
    it was.
- **Particles and effects for every move, every attack and every item a bag
  can open in a fight.** A new `src/Vfx.lua` is the catalogue — which look a
  move, an item, a condition or a stat stage wears — and `src/Battlefield.lua`
  grew the renderer for it: twenty-five particle styles (embers, splash,
  leaves, bolts, ice shards, psychic rings, rock, dirt, gusts, bubbles,
  swarms, wisps, gleams, spirals, shadow, sparkles, healing motes, stat
  arrows, blasts, notes, smoke) over eighteen type palettes, drawn as
  vectors — no particle texture, so nothing here is a ROM-derived byte.

  **Every move resolves.** A move's look comes from its type, its delivery
  from its category and its *weight from its power*, so a move this mod has
  never seen — a Gen 2 id, a move another mod added — still gets a defensible
  effect rather than a blank field.

  **Power is read in five bands**, not scaled continuously: particle counts
  round to whole particles, so a smooth curve would give nearly every move its
  own number and nearly none of them a difference anybody could see. Each band
  is two or three particles and three or four pixels of radius apart — Tackle
  (35) throws 9 sparks across 29px where Mega Kick (120) throws 17 across 41px,
  and Ember → Fire Punch → Flamethrower → Fire Blast step 14 → 16 → 19 → 22.
  Power 1 is exempt: Gen 1 uses it to mark fixed-damage and one-hit-KO moves,
  so Guillotine and Seismic Toss take the middle band rather than being drawn
  as the weakest attacks in the game. On top of that a catalogue of 137 signature moves says where
  the type is a poor description of what the player sees: Flamethrower is a
  fire stream (not a laser), Thunderbolt is jagged lightning, Ice Beam is a
  crystal stream, Hydro Pump is a water jet, Psybeam is a helix of motes,
  Explosion is a field-wide blast, Swords Dance plays on the user, Growl is
  notes thrown at the target. Travelling ember / spark / leaf / shard /
  splash / rock / psi wear those looks in the air -- a generic projectile
  core is a ball, which is why Ember, Thunder Shock, Razor Leaf, Ice Punch,
  Water Gun, Rock Throw and Confusion used to read as coloured orbs. Thunder
  is a strike at the target rather than a thrown object.

  **Five deliveries**, so an effect happens where the move does: `burst` at
  the target, `projectile` (ember, spark, leaf, shard, splash, rock and psi
  travel as fire / lightning / foliage / crystals / water / chunks / motes;
  everything else is a bright core on an arc, bursting on arrival), `beam`
  (fire stream, jagged bolt, crystal stream, water jet or psychic helix for
  those styles, otherwise an energy quad from attacker to target), `self`,
  and `field`. A travelling effect whose thrower has left the field degrades
  to a burst on the target rather than firing from the corner of the canvas.

  **On the beats that were already there.** The move's particles ride the
  attacker's lunge (beat 2) — so a status move and a miss both draw, which an
  effect gated on damage would never have done — and the blow landing adds a
  compact impact burst in that move's colours on beat 3, on the seat whose bar
  is about to fall. Nothing about the fight's pacing moved: no new hold, no new
  dwell. Items, conditions landing and stat stages are filed as queue rows in
  referee order and take no hold at all, so the effect runs *under* the
  sentence that explains it.

  **In every fight this mod runs**: mediated 1v1, co-op 2-on-2, and the solo
  wild/trainer battles that use the same screen. Thrown balls are deliberately
  untouched — the throw chain already draws the arc, the rocking and the burst.

  Particles are pure functions of `(which particle, how far through, which
  emission)` with a hashed seed rather than `math.random`, so two players
  watching one fight see the same sparks and the suite can assert a frame
  headlessly.

### Fixed

- **A status chip stayed on the mon card after the condition lifted.** Sleep
  that wore off, a thaw, and every status-heal item (Awakening, Antidote,
  Burn Heal, Ice Heal, Parlyz Heal, Full Heal, Full Restore, Poké Flute)
  left the SLEEP / PSN / BRN / FRZ / PAR / TOX badge on the plate. The
  referee already said the condition was gone — a `status` event with no
  token, the contract `BattleSim/Events.lua` writes down — but both
  screens only *wrote* a chip when the field was present, so a clear was
  a no-op. MMO 1v1 now clears the seat (and the save mon behind it) on
  that event; a refereed co-op fight applies the same reading to
  `mon.status`, which is what the arena plate draws. A residual `damage`
  or a `send` that never mentioned a condition still leaves the chip
  alone.

- **An attack on a POKéMON that had just switched in did nothing at all.**
  Switch a monster out and the attack that answers it landed on nothing you
  could see: no white flash, no nudge of the field, no impact burst, and a HP
  bar that never moved. The newcomer simply walked onto the arena with a bar
  already short, and the sentence naming the move that shortened it printed
  over a still screen. It happened on every turn somebody switched into a
  move — in MMO 1v1 and in the solo fights the same screen serves.

  The two events are one batch. The referee fields every switch before it runs
  a single fight (`_resolveTurn`), so the `send` and the `damage` that answers
  it are parsed in the same breath — and on the arena a send into an occupied
  seat is *parked* rather than applied, so the departing monster can finish
  draining and sinking on numbers that are still its own. The referee's damage
  was routed to that parked record correctly. The **display row** was not:
  `queueDrain` measured the fall against the seat, found the departing
  monster's bar already where its HP said it was, and queued nothing. The
  arrival was then installed at its post-hit number with nothing left to
  animate.

  Display rows are now filed against whoever the seat will be showing when
  they come up — the parked arrival when one is waiting — and the arrival
  carries the HP it walked out with for its bar to start from. So the monster
  arrives whole, the hit reads on it, and the bar falls. The same routing
  fixes the knockout inside that window: a monster switched in and KO'd on the
  same turn now drains, sinks and releases its pic as itself, instead of
  spending the departing monster's sink on the wrong sprite.

  Client-side only — no wire field moves, `PROTOCOL` is unchanged, and both
  twin-parity suites are untouched. Co-op battles never had it: `CoopBattle`
  already asks its queue who a row belongs to (`showing`), which is the
  precedent this follows.

  The end-to-end run now presses SWITCH on a **mediated** screen and watches
  the blow answer it — the co-op leg beside it drives `CoopBattle`, a
  different screen with a different display model, so this path had no live
  cover at all. The new leg asserts the newcomer is parked behind the monster
  walking off, that the fall is queued against the *newcomer*, that its bar
  starts where it walked out, and that it is then seen to move; on the
  unfixed code all of them fail. `host-battle-switch.png` is the mediated
  bench list, which nothing had photographed before.

- **Psychic moves were being fought as Physical in every refereed battle.**
  MMO 1v1, co-op 2-on-2 and the solo battles that run on this mod's referee
  all resolved Psychic damage on Attack/Defense instead of Special/Special,
  and Light Screen did not halve it. In Gen 1 that is Alakazam, Mewtwo and
  Exeggutor fighting with the wrong stat.

  The cause is one letter of a registry id. A type's id is `PSYCHIC_TYPE`,
  because `PSYCHIC` is already a *move*; the client's list of Special types
  keyed on the display name, so Psychic silently dropped out of the
  `specialTypes` the ruleset uploads. Six of the seven types matched, and the
  guard only spoke when *none* did, so nothing ever looked wrong.

  The client no longer matches type names at all: the physical/special split
  now comes off the chart's own type records (`category`, which every type the
  `type_chart` registry serves already carries). That is the engine's own
  answer, so it is right for both generations without a second list — Gen 2's
  Dark arrives on its own — and a mod that registers a nineteenth type is
  honoured rather than guessed at. The name list survives only as a fallback
  for a data pack whose types carry no category, and it now knows both
  spellings of Psychic.

  The guard was the other half of the bug and is fixed too: a type whose
  category cannot be determined is **named** in the warning instead of being
  quietly fought as Physical.

  Nothing else on the wire moves — `specialTypes` is a list of chart indices
  and no recorded fixture carries one, so both twin-parity suites are
  unchanged.

## [1.0.22] - 2026-08-20

### Fixed

- **The battle text box named every move by its slug.** "NIRE used
  DOUBLE_KICK", "MIRROR_MOVE is disabled", "NIRE learned THUNDER_SHOCK" — the
  registry key, underscores and all, in the one place a player actually reads
  the fight. It affected every fight this mod referees: MMO, co-op and the
  solo battles behind `SOLO BATTLES`. The move *menu* and the trainer's shout
  bubble were always right, which is what made it look cosmetic and local
  rather than what it was.

  The cause is the referee, not the screen. There is no move table on either
  intermediator and there never will be (the legal floor: no ROM bytes), so a
  move arrives carrying everything needed to resolve it — power, accuracy,
  type, effect — and `id` was the only spelling of it on the wire. Every
  sentence the referee wrote therefore printed the id, because it had nothing
  else to print.

  **PROTOCOL is now 26.** Each move on an `mmo.battle_party` battler sheet
  carries an optional `name`, the display name from the uploading player's own
  decoded copy, and the referee narrates under it. This is the same split
  `species` / `speciesId` already carries (PROTOCOL 22), in the other
  direction: there the wire had the display token and needed the id; here it
  had the id and needed the display token. `id` keeps riding beside it
  unchanged — it is what a client looks the move animation and the move-menu
  label up by, and `anim` events still carry it and only it.

  Five call sites were saying a move's name and all five now say the same one:
  the attack line, both halves of Disable, Disable wearing off, and Mimic's
  "learned" — and Mimic's copy carries the name across with it, so a mimicked
  move does not revert to its slug on every turn afterwards. A move this build
  has no record of states no name and is narrated under its id, which is also
  what a protocol-25 client's whole sheet looks like, so the fallback is the
  ordinary path rather than a defensive branch. All four halves of the
  intermediator learned it in the same version — `src/BattleSim`,
  `src/BattleSim2`, `server/lib/battle`, `server/lib/battle2` — with the
  narration pinned on both runtimes by a new `move_names` scenario in each
  turn-parity pair.

- **The VPS install command stood up a hub that refused every client.**
  `server/README.md`'s five-command walkthrough cloned `--branch v0.8.0` —
  twenty-nine tagged releases back, speaking `PROTOCOL` 7 against a mod that
  now speaks 26. Anyone who followed it got a hub whose every join was refused
  for a protocol mismatch, which is exactly the failure the number exists to
  make legible and exactly the one nobody can diagnose from inside the game.
  The clone no longer names a version at all: a hand-copied one drifts, and a
  hub that has drifted is not an old hub, it is a hub nobody can join. Pinning
  a release is still documented, beside the check that makes it safe.

## [1.0.21] - 2026-08-20

### Added

- **How many they have left, for every trainer on the field.** Each player
  in a battle now carries a named roster chip on the arena — their name and
  a ball for each of their six party slots, live: a full ball for a
  monster that is standing, an amber one for a monster carrying a status,
  a spent grey one for a monster that is down, and an empty ring for a
  slot they never filled. Six slots always, however many the trainer
  brought, so every chip on screen is read against the same ruler and
  "they have four left" is a glance rather than a count. Drawn for every
  shape of trainer fight this mod referees — solo trainer, MMO 1v1, co-op
  2-on-2, 2-on-NPC, party-vs-party — and never for a wild monster, which
  has no trainer to have a party.
  - **Chips take the two corners the HUD plates do not.** Allies stack
    down from the top-left and foes up from the bottom-right, mirroring
    the diagonal the plates already establish (allies climbing from the
    floor at the left, foes descending from the top at the right). The
    suite asserts directly that no chip lands on a plate in a full
    2-on-2, so moving either stack without the other fails a test rather
    than shipping an overlap.
  - **The ball is original vector art**, as the throw ball already was:
    two hemispheres, a band and a button, built from primitives. No ROM
    pixels, here or anywhere.
  - Nothing is drawn where nothing is known: a trainer whose party this
    client was never told about stands on the field with no chip rather
    than with six blank rings, because an empty row is the claim "they
    have nothing left" and that is a much worse thing to say wrongly.

### Changed

- **Every battle screenshot in the README recaptured.** `link-battle`,
  `coop-battle`, `coop-item`, `coop-switch`, `party-battle`,
  `party-spectating` and `nire-battle` were all still pictures of the
  classic 160×144 chrome — stale since the widescreen arena landed, long
  before this branch — so a reader met a battle screen the build has not
  drawn in months. Retaken from real e2e runs (the dedicated-hub, quad and
  battlefield drivers) and cropped to the arena's own 1024×576, which is the
  widescreen twin of the existing 800×720 rule: the frame is 1024×768 with
  the 640×360 canvas fill-scaled 1.6×, so the letterbox is exactly 96px top
  and bottom and `sips -c 576 1024` removes it. Displayed at 760px rather
  than 300 because a 16:9 shot at 300 is 169 tall and nothing on it is
  legible.
  - The prose under **BATTLE — ANYWHERE** went with them. It still described
    MMO fights as "the real lockstep simulation a link cable runs" — which
    stopped being true at `PROTOCOL` 10, when the hub took over the rolls and
    the engine's lockstep path was hard-cut.
  - So did one clause in the character section: on this mod's own arena a
    worn character is the *figure standing on the edge*, and the back pic
    over your shoulder is the game's own battles.

- **`PROTOCOL` 24 → 25: the referee publishes each seat's party roster.**
  A new `team` battle event carries a seat's ball states — how many
  monsters it brought and which are healthy, statused or down — and
  nothing else: no species, no level, no moves, which is exactly what the
  classic ball row reveals and no more. It exists because an MMO fight has
  no other honest source for it. Both clients upload a party to the
  referee and neither uploads one to the other, and `mmo.relay` is
  hard-cut for the length of a mediated battle, so the intermediator is
  the only party to the exchange that can say how much the other player
  has left. Emitted on a diff, so a fight that changes no ball state
  publishes nothing; emitted inside the faint batch, so the ball darkens
  in the same beat the monster goes down.
  - Co-op battles need none of it — every client already holds every
    seat's party, because all four of them replay one host's events — and
    a co-op chip reads the live sheets the sim is fighting with.
  - A protocol-24 intermediator emits no such kind and a client drops an
    unknown one whole, so a mixed pairing would leave the chip beside a
    peer's name empty for the whole fight while the player's own filled in
    normally: a half-drawn screen that reads as "they brought nothing"
    rather than as a hub that cannot do this. Refusal naming both versions
    is the only sentence either player can act on — update the hub and the
    clients together.
  - This work was bumped out of a number twice while it was open — off 23 by
    the PVP-invite fix, then off 24 by `maxHp` — so it lands on 25, which
    means all three vocabularies. That is the rule the `PROTOCOL` block in
    `src/Config.lua` has followed since 5 and 6 were each claimed twice: a
    shared number is the one failure it exists to prevent, and moving is
    cheap. Read it as a fact about a project with several branches open
    against one wire, not as bad luck.

## [1.0.20] - 2026-08-20

### Fixed

- **A hurt POKéMON's HP bar filled all the way up in the next fight.** Take
  damage, win, walk into the next encounter, and this mod's battle screen drew
  a **full** bar over the HP you actually had — both plates and both classic
  HUDs printed `42/42` for a monster carrying 42 of its 200. It stayed wrong
  for the rest of that fight, and the number under the bar was the one a player
  decides whether to reach for a POTION on.

  The referee always knew better; the wire had no way to say so. Every reading
  of HP on this protocol is a *current* number, so a client had no handle on a
  seat's maximum at all and stood in the largest HP it had ever seen there —
  which is exactly right for a monster sent out whole, and wrong for every one
  that is not. Nothing later ever raises that guess, so the first send decided
  the bar for the whole fight.

  **PROTOCOL 24** adds `maxHp` to the event vocabulary: the referee states what
  a bar is out of on the `send` a monster walks out on, and on the `drain` an
  HP UP produces — the one thing mid-fight that moves the ceiling itself. Both
  turn machines and both of their JavaScript twins emit it, both sanitisers
  pass it, and `MediatedBattle` takes a stated maximum as truth (keeping the
  old guess only as the fallback for a stream that carries none, and lifting it
  to the HP that arrives with it if the two ever disagree). The plate then
  prints `<current>/<total>` over a bar filled to that fraction, which is what
  it always meant to.

  Visible in a solo fight because that is the one that writes HP back to your
  save, but the fix is on the wire: an MMO or LAN fight where a peer sends out
  a hurt monster drew the same full bar.

## [1.0.19] - 2026-08-20

### Fixed

- **A battle invite refused itself, and neither player could see why.** The
  roster row an asker reads said "busy" only when the *hub* had that player
  in a trade or a 1v1 — while the asked client refused invites for a wild
  encounter, a trainer, a co-op handoff, an invite already on its screen, or
  an ask of its own. So a player fighting a PIDGEY was published to everyone
  as free, asked, and refused in the same second, with nothing on either
  screen to explain it: the asked player saw no box at all, and the asker
  read "X refused to battle.", the same sentence a person pressing NO earns.
  Presence now carries everything that would bounce an invite (both hubs read
  it, having discarded the field until now), the refusal carries *why* —
  "BOB is in a battle." — and the refusing side gets a line in the corner
  saying somebody asked.

- **Two invites that crossed cancelled each other out.** Both players
  pressing BATTLE inside one round trip — what two friends who have just
  agreed to fight do — left each one busy with its own ask and refusing the
  other's, so both read "they refused" about somebody who had in fact just
  asked them. The hub, the only party that sees both asks, now starts the
  battle they both asked for.

- **Asking somebody who had just left locked you out of PVP for the rest of
  the session.** The hub dropped an undeliverable request in silence, and
  nothing on the client cleared the ask it was still holding — which marks it
  busy, so from then on every invite received was auto-refused and every one
  sent was turned away with "You're already busy with someone." The hub now
  answers with a refusal naming the reason, and an ask nobody ever answers is
  taken back after two minutes rather than held forever. The same silent lock
  was reachable through an invite box that left the screen without being
  answered (a blackout, a save load); that is now answered as the no it is.
## [1.0.18] - 2026-08-20

### Fixed

- **`WRAP` and friends hit one time too many.** `WRAP`, `BIND`, `CLAMP` and
  `FIRE_SPIN` roll a 2–5 counter, and in Gen 1 that number is the *total* count
  of attacks the move gets — the one that lands it included. The referee was
  applying the move's damage and then ticking a residual for the full counter at
  the end of that same turn, so a 2-turn `WRAP` struck three times and a 5-turn
  one struck six. The trap is now marked on the turn it lands and spends that
  attack off the counter without paying damage twice, which puts a chain back at
  2–5 hits costing the victim 1–4 turns. Fixed in all four sim twins
  (`src/BattleSim`, `src/BattleSim2`, `server/lib/battle`, `server/lib/battle2`)
  and pinned by a new `trap_chain` scenario in both cross-runtime turn-parity
  pairs, so a runtime that ever counts it the other way fails rather than drifts.

- **A `cancel` could unlock a trapped monster — and hang the fight.** The
  referee fills the answer for a seat that has no choice to make (trap lock-in,
  `HYPER_BEAM` recharge, `BIDE`, a thrash, a charge release), and
  `submitChoice`'s `cancel` branch cleared *any* filed answer, forced ones
  included. A client could cancel out of a `WRAP` and switch away. Worse, a trap
  forces **both** seats, and a turn where every seat is forced deliberately opens
  with no deadline — so clearing one of those answers left the battle waiting on
  a choice with nothing left to time it out, permanently. Forced answers are now
  marked and refuse `cancel`; an ordinary answer is still cancellable as before.
  The stock client never sent one, so this was only reachable from a modified
  peer, but the hub forwards `cancel` from anybody.

## [1.0.17] - 2026-08-19

### Added

- **This mod's battle system, with nobody else in the room.** A new
  `SOLO BATTLES` row in the mod manager (`F10` → `MMO`), **default OFF**,
  routes ordinary wild encounters and *every* trainer — walked into,
  talked to, scripted, rival, gym leader — through this mod's own
  `BattleSim` referee and its battle screen, in a copy with no hub, no
  partner and no network at all. Off by default because it substitutes a
  hand-written twin for the engine's own battle: somebody who installed
  this mod for the overworld should keep the vanilla fight until they ask
  for something else. The row is read at the decision point rather than
  at load, so flipping it takes effect on the very next encounter — no
  relaunch, no reload.
  - **Solo never touches the wire.** No `Hub`, no `Transport`, no `Wire`
    message, no `Config.PROTOCOL` bump and nothing under `server/`: a
    `BattleSim` `Turn` is constructed and pumped in-process, and the
    events it drains feed the same `MediatedBattle` screen an online
    fight uses. That is the whole reason this arrives without a protocol
    event — hub/twin parity, `affects_link` and the link fingerprint are
    untouched by construction. The hub's dealer was measured and
    deliberately skipped: it deals an NPC party round-robin across every
    co-op seat before it reads the narrowed sides, so a one-seat fight
    silently orphans mons a three-mon trainer should be fielding.
  - **The opponent is the engine's own `TrainerAI`.** Because no choice
    crosses the wire, the NPC's move can be computed locally against the
    real per-trainer brain — the scoring layers off `trainer.aiMods`, the
    item and switch budgets off `ai_classes` — and then submitted as an
    ordinary `submitChoice`. A gym leader therefore plays like *that* gym
    leader rather than like a generic auto-picker, and
    `src/BattleSim/Turn.lua` is left untouched, so the Lua and Node twins
    cannot drift apart over a feature Node never sees. `autoPick` stays
    as the fallback for anything the bridge cannot answer.
  - **One fighter per side, and the mode name matters.** A wild fight
    keeps `mode = "wild"`, where catching and fleeing are exactly what is
    wanted; a trainer fight runs as `coop_npc`, carrying the trainer's
    whole party on the single opposing fighter. That is deliberate rather
    than incidental: `Effects.isWildMode` and `teleportRunAllowed` gate
    catching and running on `mode:find("wild")`, so seating a trainer as
    a wild fight would let a player throw a ball at Brock's ONIX. Under
    `coop_npc` the throw is refused, the item is spent and the turn is
    consumed — which is what vanilla charges for the same mistake, since
    `BagMenu` debits the ball before `BattleState:throwBall` and the
    non-wild arm still runs the turn out. The mechanics match for free;
    the *script* does not — the referee prints its own generic `used an
    item` / `But it failed` rather than the cartridge's `The TRAINER
    blocked the BALL!` and `Don't be a thief!`.
  - **Three battles are left on the vanilla engine, silently:** the
    Safari Zone, the Marowak ghost, and the old man's catching demo in
    Viridian. Each has mechanics `BattleSim` does not model — Safari
    balls and bait, a ghost that cannot be caught or identified, a
    scripted demo that plays itself — and a half-modelled version of any
    of them is worse than no version. The divert simply declines and the
    engine's battle runs; any error on that path logs a warning and
    steps aside the same way, so a failure costs a fancier battle screen
    and never the encounter.
  - Gen 1 (Red/Blue/Yellow) and Gen 2 (Gold), and co-op keeps priority
    wherever it already applies — solo only takes an encounter the co-op
    path declined. Design notes and the measured evidence behind the
    decisions above: `docs/plans/offline-solo-battles.md`.

- **NIRE and NIRE HOOD have bicycles.** Both characters ship a bike sheet of
  their own (`assets/chars/<char>/bike.png`, 16×96, the same six frames in
  the same order as their walking sheet), and the character you chose is who
  rides it.

  This was the one pose a worn character could still lose. The engine reads
  exactly one bike sheet — `field.playerSprites.bike`, resolved once in
  `Player.new` into `player.bikeSprite`, which `Player:pose` prefers while
  `onBike` — so everything the mod already did was right and you still turned
  back into RED the moment you mounted.

  It is not a catalog entry and deliberately never will be: a registered
  `SPRITE_NIRE_BIKE` would be a row in the CHARACTER picker that still put
  RED on the bicycle underneath whoever picked it. `Cast.bikeDef` hands out
  the record instead and `Client.applyLook` builds a second renderer onto the
  live player beside the walking one — both swapped together when you wear a
  character, both put back together when you stop. A character with no bike
  art of its own (every vanilla one) leaves the game's bicycle exactly where
  it was, including on the path from one character straight to another.

  Covered where it draws rather than only where it is installed: the
  end-to-end host driver now mounts through `save.onBike` — what the bag's
  BICYCLE row writes — and asserts on the sheet the frame actually posed
  from (`tests/drivers/mmo_util.lua`, `M.shotBike`).

### Changed

- **The MOVES list opens on the move you last used, and every row states its
  own type.** Two things the battle menu was making the player pay for.

  The list used to open on row one every single turn, so a Gen 1 fight — which
  is mostly one attack repeated — charged a walk back down the list for a
  decision already made. It now opens on the move this monster was last sent
  into a turn with (`rememberedMove`, on both the mediated screen and the
  co-op one). Nothing is pre-committed: it is only where the cursor starts, B
  still backs out to the command grid, and the choice on the wire is byte-for
  -byte the one it always was. The memory is per monster rather than per
  battle — row 2 of the mon you switched to is a different move — and it is
  clamped against the sheet that monster has *now*, so a Transform or a Mimic
  cannot leave the cursor on a row nothing draws.

  Type used to ride the panel title (`MOVES   TYPE/ELECTRIC`), which meant it
  only ever described whichever row the cursor was on: comparing four moves
  took four presses. It is now a column on each row, just left of PP, so the
  whole sheet reads at once — and the title is back to plain `MOVES` rather
  than restating the cursor. `Battlefield.drawListPanel` grew an optional
  per-row `tag` for it, measured as a column across the visible rows so both
  it and PP line up down the panel; a list with no tag on any row is laid out
  exactly where it always was.

### Fixed

- **A solo fight drew the player's POKéMON from behind, and its trainer not
  at all.** With `SOLO BATTLES` on, the arena stood a dark placeholder
  rectangle where the opposing trainer should be, and drew this client's own
  monster as its *back* pic, mirrored — the view the classic 160×144 stage
  wants — where a co-op fight of the same shape draws the front pic. Two
  separate causes under one screen.

  **The trainer.** `MediatedBattle:battlefieldCtx` folds every non-wild shape
  into `"1v1"` for the arena's geometry, and the foe-figure arm was reading
  that folded value — so a `coop_npc` fight was described as a *peer* battle
  and asked the roster for the sprite of a player a solo fight does not have.
  `Battlefield.drawHuman` falls back to a silhouette for a figure that names
  no walk sheet, and that silhouette was the whole trainer. The arm now tests
  the fight's real mode first and resolves the NPC's overworld sheet the way
  co-op always has; `src/SoloBattle.lua` hands the screen the engine's own
  `data.trainers` record for it to read.

  **The monster.** `MediatedBattle:seatFront` hands the arena a front pic for
  *both* sides, and on Gen 1 it gets one by building a throwaway battler. It
  was passing the wire sheet straight to `BattleState.makeBattler`, which is
  written against the engine's own mon: it measures the HP bar with
  `mon.stats.hp`, and a `Wire.battleMon` sheet keeps its maximum beside the
  stats as `maxHp` and has no `stats.hp` at all. So the call threw, the pcall
  swallowed it, and this returned nil for **every** seat — which looked like
  it worked, because the caller falls back to the pic the slot already holds
  and a foe's slot pic is already a front. Only this client's own seat, whose
  slot pic is the back, showed it. It builds a save-mon-shaped stub now, the
  same one `refreshSlotSprite` has always built.

  `Gen.trainerWalkSpriteId` is the co-op resolver moved to `src/Gen.lua` so
  both screens share one copy (`MediatedBattle` cannot require `CoopBattle`
  without closing a cycle). Moving it fixed a second bug it had been hiding:
  the class→walk-sheet vote over `data.maps` read a bare `data`, a name no
  scope there binds, so the lookup found the global nil and every class the
  name transform could not resolve fell straight past the overworld's own
  answer into the generic list — a LASS fought as `SPRITE_COOLTRAINER_M`
  rather than as the `SPRITE_COOLTRAINER_F` she walks around as.

  Covered where it draws: the solo end-to-end driver now probes the live arena
  in both the wild and the trainer leg, asserting that our own seat's pic is
  not the back pic the slot holds and that the trainer on the foe edge names a
  real walk sheet.

- **A nicknamed POKéMON was a blank box at Lv 1 on the other player's
  screen.** In an MMO battle the opponent's monster drew as the arena's
  placeholder square with `Lv 1` under it, and knocking it out paid no
  experience at all. Every one of the three had one cause: the only name that
  crossed the wire was the token the fight is *narrated* under, and that token
  is the **nickname** wherever a player set one. A nickname is in no pokedex,
  so the client opposite had nothing to look a front pic, a level or an
  experience base rate up by — and a monster with no nickname worked fine,
  which is why this looked like a sprite bug rather than a wire one.

  **PROTOCOL is now 22.** Battler sheets on `mmo.battle_party` carry an
  optional `speciesId` — the registry id, id-shaped and sanitised as one — and
  the referee states it back on `send`, `switch` and `exp`, alongside the
  monster's `level`, which nothing on the wire had ever said about a seat that
  was not your own. Both intermediators learned it in the same version
  (`server/lib/battle`, `server/lib/battle2` and their two Lua twins), and both
  are pass-through: no formula reads either field, and neither hub holds a
  species table to read them against. The client prefers the id and falls back
  to the display-name scan it has always used, so a fight refereed by an older
  intermediator behaves exactly as it did before.

  The same id fixes the co-op path's exp award, which resolved a fallen foe by
  the same unresolvable nickname (`CoopBattle`), and the two cry lookups that
  played the wrong monster's GROWL/ROAR.

- **Every LOVE end-to-end driver was dead, and said the wrong thing about
  why.** `run-mmo-e2e.sh` and its four siblings failed at
  `TIMEOUT waiting for menu row MMO`, which reads exactly like a broken
  `ui.start_menu.items` hook. The start menu was fine; the game was still in
  Oak's speech. `tests/drivers/util.lua`'s `U.newGame` (the engine's helper)
  mashes A up to **400** times to walk the intro — measured against engine
  `dev` on 2026-08-18, that intro now needs **441**. It outgrew the budget by
  about a tenth.

  The budget alone would have been a five-minute fix. What cost the day is
  that `U.newGame` returns nothing when it runs out: the driver walked on,
  read `game.save` (which the driver seeds itself, so it is populated the
  whole time) and logged "in the overworld as HOSTY with CHARIZARD" while
  OakSpeech was on screen. The first visible symptom arrived three steps
  later, in a different subsystem.

  So the mod's drivers no longer call it. `mmo_util.lua` grows its own
  `H.newGame(game, tag)` with a budget ~3x the measured cost — deliberately
  not 1.1x, since that is how the last one was set — that stops the frame the
  overworld is on top, and that **fails loudly** with the state stack it is
  stuck on. Every driver that booted a new game now bails on a false return
  instead of testing a game that never started. `H.selectLabel` also names the
  rows the menu did offer when a lookup times out, and `H.stackNames` prints
  the whole stack, so "the row is missing" and "you are not on that menu" stop
  reading the same in a log.

  All five drivers pass again: `run-mmo-e2e.sh` (0 failures both sides),
  `run-party-wild-e2e.sh` (hub-refereed `coop_wild`, 0 gaps / 0 desyncs),
  `run-mmo-e2e-gen2.sh` (Gold 2-on-2 over the in-game hub), and
  `run-hub-e2e.sh` (a `coop_npc` brokered by the Node hub).

- **In a two-player fight, the enemy attacked one player and only ever that
  player.** Reported from a real game: "the enemy only attacks my friend and
  never me, no matter who hosts." It was neither a networking fault nor a
  seating fault. Every aim the referee files *for itself* — an NPC's pick, the
  identical pick a human's timeout files, and the lock-in turns of thrash,
  rage and bide, where nobody is offered a target — resolved through
  `_firstLivingFoe`, which answers "the lowest-numbered living foe". With one
  foe that is the only possible answer; with two players on a side it meant a
  `coop_wild` wild monster, and *both* seats of a `coop_npc` trainer, swung at
  seat 0 on every turn of every fight. The player in seat 1 was never attacked
  once. ("No matter who hosts" is what hid it: seat order is the co-op party's
  member order, and member 1 is whoever *sent the invite* — nothing to do with
  who hosts.)

  Those aims now spread uniformly over the living opposing seats, in all four
  runtimes (`src/BattleSim`, `src/BattleSim2`, `server/lib/battle`,
  `server/lib/battle2`). Three properties keep that safe to add to a sim two
  processes must agree on byte for byte:
  - The draw is on a **second generator** (`aim`, seeded from the battle seed
    plus a fixed offset), never on the battle's own. No roll that already
    existed moved, and no recorded vector changed — the Gen 1 parity fixture
    regenerated with **every pre-existing scenario byte-identical**.
  - **One living foe is answered without drawing at all**, so a 1v1, and the
    lone wild seat of a `wild` / `coop_wild` fight, never touch the aim stream
    and replay exactly as before.
  - The draw is `byte()` and not `nextInt`, whose span modulo reaches an LCG's
    bit 0 — a two-seat side would have got a perfect A-B-A-B rota instead of a
    spread.

  A player's own move with the aim left off still defaults to the first living
  foe: that wants to be a predictable default the client can show, not a die
  roll. Pinned by a new `coop_npc_aim` scenario in both halves of the Gen 1
  turn-parity pair, by the Gen 2 fixture's `exp_coop` / `replace` scenarios
  (whose NPC hits moved off seat 0 while `rngState` held still), and by
  co-op targeting tests in `tests/battle_sim_turn.lua` and
  `tests/battle_sim2_turn.lua`.

## [1.0.10] - 2026-08-18

### Fixed

- **The catcher can name what they caught.** A wild caught in an MMO fight —
  the co-op `coop_wild` divert, or a mediated 1v1 wild — was granted straight
  into the party or the PC, and that was the end of it: the catcher was the
  one player in the game who never saw "Do you want to give a nickname to
  X?". The engine asks it on its own catch path
  (`BattleState:storeCaughtMon` → `askNicknameUI`); this mod grants MMO
  catches itself (`grantCatch` on both battle screens) and had no equivalent.
  - Both screens now record the prompt as *owed* on the grant and ask it when
    the message queue runs dry — after "Gotcha!" and the line saying where the
    monster went, and before the player is allowed off the battle, which is
    the engine's own ordering. Asking at grant time would have put a letter
    grid over a catch the player had not been told about yet.
  - Boxed catches are asked too: `AddPartyMon` and `SendNewMonToBox` both call
    `AskName` on the cart, so a full party costs the slot and not the naming.
  - `src/Gen.lua` owns the generation split (`nicknameScreenId`,
    `nicknamePromptText`, `askNickname`): Red opens `NamingScreen` with the
    ROM's own `_DoYouWantToNicknameText`, Gold opens `Gen2NamingScreen` with
    its species icon — and, the part that actually bites, Gen 1's grid pops
    itself before calling back while Gold's does not, so this pops for Gold
    and leaves Gen 1 alone.
  - A build that cannot open either screen says so and lets the fight end
    rather than holding the player on a finished battle.

- **...and the rest of what a catch does.** Adding the monster was the only
  thing an MMO grant did, so a caught POKéMON was owned by nobody, the
  #DEX never moved, an UNOWN caught on Gold never unlocked its letter, and no
  mod listening for a catch heard one. `Gen.recordCatch` now does what the
  engine's own capture does to the save, before the monster is given a home
  (which is the order `BattleState:storeCaughtMon` writes them in, and why a
  catch with nowhere to go still counts as seen):
  - **The #DEX** — seen plus owned, under `caught` on a Gold save and `owned`
    on a Red one, the same pair `Gen.dexCounts` and `src/Trade2.lua` already
    agree on. A species that was new says so on screen, in each game's own
    words. The #DEX *entry page* the engine opens next is deliberately not
    pushed: a battle screen with one queue and three other players still
    leaving it is the wrong place for it.
  - **The OT stamp** — through the engine's own `BattleState.stampOT` /
    `Mon.stampOT`, so the fields (and the rule that a traded monster keeps the
    id it arrived with) stay the engine's.
  - **UNOWN** — `Unown.registerCatch` on Gold, which is what UNOWN MODE and
    `VAR_UNOWNCOUNT` read.
  - **`pokemon.caught`** — emitted under the engine's own name, with the same
    payload keys both engine sites use (`mon`, `species`, `isNew`, `ball`,
    `destination`, `game`), so a dex tracker or a shiny logger hears an MMO
    catch exactly as it hears a solo one. This is the one place the mod
    reaches past `mod.events:emit` (which namespaces a mod's events to
    `mod.<id>.*`), and it is the same line `src/Trade2.lua` already draws for
    `pokemon.received` / `trade.completed`: where this mod *stands in for* an
    engine path, it says what that path says. Announcing under a private name
    instead would make every catch-listening mod need an rby_mmo special case.
    Only the catcher's client records or announces anything.

- **A wild POKéMON cannot use items any more.** Wild fights were drinking
  POTIONs, curing their own status and reading X ATTACK mid-battle, which is
  something no wild encounter has ever done in any of these games. The bag was
  not the wild monster's: `wild` and `coop_wild` seat their wildlife on the
  *same synthetic NPC seat machinery* a `coop_npc` trainer sits on, and
  `Hub:tryStartSim` seeded every one of those seats with `DEFAULT_NPC_BAG` --
  the gym-style kit that exists so a trainer can potion. The auto-pick then
  found a bag and used it. Fixed at both ends rather than one: the hub
  (`src/Hub.lua`, `server/lib/relay.js`) now asks `isWildSeat` and seeds only
  the trainer seats, and all four turn-machine twins (`src/BattleSim/Turn.lua`,
  `src/BattleSim2/Turn.lua`, `server/lib/battle/Turn.js`,
  `server/lib/battle2/Turn.js`) refuse an item choice from the wild seat
  outright -- both the one they pick for it and one submitted on its behalf --
  so a bag that arrives from anywhere else is still never spent. A trainer
  battle is untouched: a gym leader still potions.

## [1.0.8] - 2026-08-17

### Added

- **The battle theatre is not a Gen 1 feature any more.** Gold gets the
  top-down arena, the plates, the modern band, the fx and the throws — the
  same picture Red has, on the same 640×360 field.
  `docs/plans/gen2-compatibility.md` deferred this in as many words ("Gen2
  keeps the classic guild-focus / 160×144 path until a later pass"); this is
  that pass. Four things had to be true and each failed on its own first:
  - **The gate.** `Battlefield.enabled` answered `gen == 1`; it is now a
    capability question, and it is still a gate rather than `true` (a
    generation the engine grows later has no front pics this file knows how
    to ask for, and the GB fallback beats an arena full of blanks).
  - **The surface, which is where the two games genuinely differ.**
    `src/core/Game.lua` widens the render surface for a screen that asks
    (`uiSize` / `wantsFillScale`); **`src/core/Game2.lua` has no such seam
    at all**, and `Chrome.fitScale` hardcodes the 160×144 panel grid — so
    the arena rendered into a 160-wide surface and the window showed its
    top-left corner at 6×. What Gold has instead is
    `drawsWidescreen()` / `drawWidescreen(w, h)`, the same pair its own
    battle screen uses, so both mediated screens now paint the window
    through it with Renderer's fill-scale arithmetic reproduced in window
    space. Same theatre, one different delivery function — no engine change,
    no `engine_internals` reach. The screens' `render.zones` opt-out follows
    the same rule: a zone rect is in the *receiving* generation's space, so
    Gold gets 160×144 (its `blitZones` scales every rect by `w/160`) while
    Gen 1 keeps stating the arena canvas.
  - **Front pics.** Gen 1 gets a keyed, coloured pic as a side effect of
    `BattleState.makeBattler`, which Gold does not have. Gold's
    `def.spriteFront` is a raw four-shade sheet whose colour 0 is WHITE, so
    loaded straight it is a grey monster in an opaque white box. The mod now
    does what the hardware does: key colour 0, then map the other three onto
    the species' own palette (`gen2/Palettes.monColors`).
  - **Trainers.** They were invisible on Gold, because three sites read
    `data.sprites` — Gen 1's table. Gold keeps its walk sheets on
    `data.gen2Sprites`; `Gen.spriteCatalog` is that resolution in one place.
    Their colour comes from the per-sprite Gold OBJ palette, keyed by
    daytime so a night battle is not wearing its morning trainer.
- **Experience in Gen 2 mediated battles.** PROTOCOL 21 shipped exp for the
  Gen 1 twins only; the participation set, `_unfield`, `_awardExp` and the
  facts-only `exp` event now exist in `src/BattleSim2` and
  `server/lib/battle2` as well, under the same mode gate (`wild`,
  `coop_wild`, `coop_npc` — never 1v1 or `coop_pvp`, which would be a
  farming loop). **No PROTOCOL bump:** `exp` already rides Wire's whitelist
  and carries no generation tag, because "Beta fell at level 20, split two
  ways" is the same sentence in both games. What differs is downstream, and
  new `src/Exp2.lua` owns it: Gold banks on `mon.experience`, has its own
  five-key stat-exp block, and replaces EXP.ALL with **EXP.SHARE** — a held
  item that halves the pool once for both passes and pays a second pass to
  the **holders only**, plus the traded and Lucky Egg ×1.5 multipliers. Every
  number comes from the engine's own `battle/gen2/Mon`, so an MMO fight on
  Gold pays exactly what the same fight pays offline.
- **Stolen-KO retargeting and the replace phase on Gen 2.** Both were Gen 1
  twins only. A faster ally's KO no longer leaves the slower ally fizzling
  with "has no target" on Gold, and a faint with a living bench opens the
  referee's replace phase there too — one `turn` per owing seat carrying its
  field slot, the turn number holding still until the successor is out.
  `send` / `switch` now carry the fielded party index on Gen 2 as well, so a
  seat holding two of a species can no longer re-field the fallen copy.
- **Gen 2 arena e2e.** `tests/drivers/run-battlefield-e2e-gen2.sh` runs the
  *same* screenshot driver as its Gen 1 sibling against a live Gold boot —
  `battlefield_shot.lua` now resolves its looks through `Gen.defaultSprite`,
  its species through the live dex, and boots through `mmo_util.bootToPlay`.
  Both carts pass its 34 pixel assertions. `run-mmo-e2e-gen2.sh` gained arena
  checks on **both** clients (the two build their seats from different ends
  of the same wire) and an end-to-end exp check on the `coop_npc` leg —
  asserted on awards actually applied rather than on a number that moved,
  and deliberately not on `coop_wild`, which ends by MASTER_BALL and has no
  faint to pay for. Both drivers still exit 0 with no Gold cache.
- **Auto-join one server.** `START > MMO > SERVERS`, pick a row, `AUTOJOIN`:
  from then on this copy dials that hub by itself the next time you enter a
  game — CONTINUE or NEW GAME, once the world is actually up, never at the
  title screen and never on a relaunch that stops there. The list marks it
  with `▼` (and still `▶` for a favourite, so a row can carry both), and the
  row reads `NO AUTOJOIN` while it is armed. **Only one server can auto-join**
  — the store keeps a single key, so arming a second is what disarms the
  first, and the screen asks `Stop auto-joining <NAME>?` before it moves.
  The official row can hold it too, which is the one thing on that row that
  is a player setting rather than product configuration. The setting rides in
  the same two mirrors the server list does (so it outlives a save reload),
  travels with a row through `EDIT HOST`, and goes with it on `DELETE`.
  Anything the hub refuses the dial with — unreachable, full, a join code it
  wants and this copy does not have, a hang-up mid-handshake — comes back as
  one dismissible box that names the server and keeps the hub's own words,
  because nobody pressed anything and an unattributed error reads as the game
  breaking. Auto-join dials its row **without adopting it** — unlike `CONNECT`,
  which is you choosing where you join from now on, so it still writes the row
  through as the standing `JOIN GAME` address. New export:
  `mod.exports.autoJoinServer()`.

- **Modern battle band.** The stretched GB message box and menus at the bottom
  of the arena are replaced by native widescreen panels (message, command
  grid, scrolling lists with PP/HP columns) in the plate visual language,
  shared by CoopBattle and MediatedBattle; the classic 160×144 screen keeps
  its GB chrome (Gen 2 joined the band in the entry at the top of this
  release). The command grid lays out 4-across and the cursor walks it that
  way.
- **Pokéball throws animate on the arena.** An original vector pokéball arcs
  to the target, the mon recalls into it at the engine's HIDEPIC beat, each
  referee shake reads as one wobble, and the break-free or catch resolves in
  wire order — the fanfare waits for the last wobble. A caught mon stays in
  its ball; an interrupted chain cleans up instead of hiding the seat.
- **EXP bar on your own battle plate (co-op).** A thin blue strip under the
  HP bar shows progress to the next level, driven by a display clock like
  the HP bar. After a foe faints and the "gained N EXP" line shows, the
  strip crawls; on a level-up it fills, resets, and the level pill ticks —
  then the "grew to level" text follows, then the HP climb (which also
  fixes the bar's value-vs-denominator desync on multi-award turns and
  under EXP.ALL). Partner and foe plates carry no strip; mediated wild,
  co-op wild and co-op NPC fights now award exp too (see PROTOCOL 21
  below) — PvP (1v1 and coop_pvp) still awards none.
- **PROTOCOL 21 — exp in mediated battles.** `Config.PROTOCOL` / `relay.js`
  bump **20 → 21**. The hub holds no ROM species table (locked legal
  floor), so the referee can never compute an exp amount — after a faint
  it emits a facts-only `exp` event per **participant** (`slot`, `mon` —
  the party index of the paid monster — `species`, `level`,
  `participants`; not an amount, not `winners`), and each client runs
  its own `Experience` formula over its own `save.party` mon and applies
  the result locally. Sharing is vanilla: every mon that was fielded
  against the fallen foe and still stands splits the award, benched
  included; fainted participants neither pay out nor dilute; the
  participation set resets when the foe's monster changes — mirrored
  from the engine's own solo award logic and pinned byte-identical
  across the Lua and Node referees. The on-field EXP bar animates only
  for the active mon; a benched share arrives as text (level-ups and
  move learning included). Paying modes are
  `wild`, `coop_wild` and `coop_npc` — the modes vanilla itself awards
  exp for; 1v1 and `coop_pvp` never emit, so there is no PvP farming
  loop. Landed on the Gen1 twins first (`src/BattleSim/Turn.lua` +
  `server/lib/battle/Turn.js`); `BattleSim2` / `lib/battle2` follow in
  the Gen 2 battle-system entry at the top of this release, with the
  Gold-side formula in `src/Exp2.lua`. `exp` joins `Wire.BATTLE_EVENTS` and
  `server/lib/sanitize.js`'s event whitelist in lockstep.
- **Your partner sees the `!` too.** When one party member gets pulled
  into a fight, the other's screen now shows the classic `!` bubble
  bobbing over that player's avatar — drawn by the mod (original vector
  art) and anchored to the avatar rather than any NPC, so it works even
  when the two players run different ROMs. It stands from the moment the
  offer lands until the join completes.
- **Co-op prompts render over classic battles.** A day-one bug in the
  UI paper machinery flattened the whole frame whenever a mod prompt
  opened over a classic engine battle (which publishes no color zones by
  design) — the WAIT/ALONE choice showed as a cut-off empty box. Mod
  screens now decline to claim zones when the state beneath authored
  none, matching the engine's own rule.
- **The waiting screen is gone.** Triggering a co-op fight leaves the
  engine's own encounter on screen while the partner is pulled in
  (sub-second) — no cover, no flash. If the join hasn't landed in six
  seconds, the fight proceeds solo with one line: "X couldn't join!" —
  same message at a trainer or in the grass. A partner on a different
  map doesn't wait at all: "X was too far to join!" and the solo fight
  starts immediately (no offer even posted). And the joiner now gets a
  proper battle-entry fade instead of a cold cut to the arena — drawn
  through the engine's own screen-veil channel, both sides consistent.
- **A stolen KO redirects your partner's attack.** When a faster ally
  knocks out the mon a slower attack was aimed at, the attack no longer
  fizzles ("has no target") — it retargets whoever now stands in that
  field position, else the nearest living opponent, and only skips when
  the whole side is down. Applied once per action (multi-hit included);
  charging moves and Bide track the seat they actually swung at. Both
  the hub referee and the LAN host-sim pay the same rule (the host-sim
  already retargeted but attacked corpses when every foe seat was
  empty — also fixed).
- **The attack callout shouts once.** A co-op attack raised its
  "PIKACHU! / THUNDERBOLT!" bubble up to three times (the beat's
  re-queued row lacked the guard its 1v1 twin had, and the original
  text-line raise sat a whole move animation later) — one shout per
  attack now, with multi-hit moves refreshing the same bubble.
- **The party IS the consent — no more WAIT/ALONE.** A partied player who
  triggers a trainer fight goes straight into the co-op flow; the waiting
  cover keeps a single ALONE row as the escape, and cancelling the party
  remains the opt-out for co-op battles entirely.
- **Replacements resolve before the next turn.** The referee gains a
  replace phase: after a KO nobody picks a move until every seat owing a
  replacement has fielded one — NPC replacements land in the same batch
  (faint, switch, send, turn), and a human's partner sees "X is choosing
  who to send out..." instead of an empty field behind an open menu.
- **You can actually see your partner enter a fight.** The `!` bubble is
  raised the moment the offer arrives (it previously never was — the
  offer was consumed in the same call that set it), lives for the whole
  pre-battle window with a 2.5s floor, and the "Joining X's battle!"
  line is now a toast that survives the battle covering the screen.
- **Your partner joins co-op fights automatically.** Choosing WAIT at a
  trainer or wild encounter now pulls your partied partner straight into
  the 2v2 — no walking to the NPC, no confirm box (the party itself is
  the consent; a "Joining X's battle!" line lands in their chat). A busy
  partner (mid-battle, mid-trade) is retried every half-second and joins
  the moment they're free; if they never free up, the waiter is released
  to fight alone after the standard ask timeout, and a partner whose
  offer expires now tells the waiter instead of leaving a stale box.
  Mutual waits resolve deterministically. The four-way PARTY BATTLE
  challenge keeps its explicit yes/no — a different consent surface.
- **Send-outs are thrown.** The owner-designed sequence: the "sent out"
  line prints, the trainer's pokeball arcs from their field position to
  the empty seat, and the mon materializes out of the burst — for every
  send: battle intros (staggered per seat), switches, and post-faint
  replacements. Wild appearances keep a plain materialize (nobody throws
  a wild mon). Along the way: the referee's switch+send pair no longer
  plays twice on the 1v1 screen, and mediated co-op intros play once
  (the referee's own send-outs are the intro) instead of twice with
  different wording. Same-side mons also gained real vertical air (the
  pair rows moved from touching to a 24px gap; under plate pressure the
  trainers drift instead of the mons compressing).
- **A fainted mon stays fainted, even through packet loss.** The co-op
  screen's faint rows are now HP-authoritative (a lost lethal-damage
  packet can no longer leave a locally "living" corpse), the fainted
  display flag is a one-way latch, and every seat's bar drains to zero
  ahead of the sink — closing the last way a KO'd monster could stand
  back up with its pre-KO HP.
- **Send-outs materialize during their spawn beat.** A sent-out mon no
  longer stands on the field before its animation: the arrival is parked
  until its queued spawn row plays (empty seats stay hidden until the
  pop), which also restores the departing mon's drain, sink and release
  in refereed replacements — the parse-time relabel had been silently
  cancelling all three. Referee send/switch events now carry the party
  index of the fielded mon, so duplicate-species NPC teams can no longer
  resurrect a fainted mon on the arena (the client also prefers living
  namesakes, and both sims refuse to field a monster at 0 HP). The
  vector pokeball got volume shading, a fixed specular over the spinning
  shell, and a crisper band and button — still 100% programmatic art.
- **Canonical attack chronology.** Every attack now plays its beats in
  strict order on the arena: the trainer's callout stands alone, then the
  attacker lunges, then the hit flashes with the bar frozen, then the HP
  drains — followed by the already-ordered sink, fainted line, switch
  choice and send-out. Multi-hit moves call out once and land one hit beat
  per strike; heals skip both beats; the classic screen is untouched (Gen 2
  joined the arena in the entry at the top of this release). The order is
  pinned by per-twin regression tests.
- **Trainer speech bubbles v2.** Rounded callouts with the move name
  emphasized on its own line, sized from real font metrics.
- **Battlefield HUD plates.** The Gen1 arena now shows a persistent plate per
  fielded mon — name, level, thresholded HP bar, status; exact `hp/maxHp`
  numbers on your own side — stacked per side (co-op 2v2 gets all four), fed
  by the display clock so bars drain instead of snapping. The floating target
  card only appears when a pick is between multiple targets.
- **Battle fx on the arena.** Attackers lunge, defenders flash, damaging
  hits nudge the field (clamped), fainting mons sink and fade before their
  line prints, and sent-out mons pop in — all queue-sequenced so nothing on
  screen jumps ahead of the text that explains it. MediatedBattle gains the
  engine-rate two-clock HP drain (`max(1, maxHp/96)` per frame); victory
  music keeps waiting for drains and faints to finish.

### Changed

- **The mod runs under the engine's new mod sandbox.** Mod code no longer has
  `io`, the environment, or love's filesystem module, and `_G` is private per
  mod. Three stores that kept a JSON file beside the save — the recent-hubs
  list, the friends lists and the persistent player id — now go through
  `mod.storage` via one shared `src/Store.lua`; `"filesystem"` is gone from
  `manifest.permissions` (there is no such permission any more, and under
  `api: 2` an unknown one is a hard load error, so this line alone would have
  stopped the mod loading). The two-mirror design is unchanged: `mod.save`
  still takes every write and is still read first, which is also what carries
  an existing list or player id forward — **nobody loses a friends list or a
  rank identity by updating.**
- **`RBY_MMO_PORT` is now a `HOST PORT` option row.** A sandboxed mod cannot
  read the environment, and this one read it while `Config` was still loading,
  which would have taken the whole mod down rather than merely losing a
  setting. The port an in-game host binds is set in the mod manager instead —
  visible to the player who actually needs it, which an env var never was.
  Takes effect on the next launch. The end-to-end drivers pass it through
  `options.lua`, the same bucket the manager writes.
- **`game_version` floors at the current engine, `>=0.1.86 <2.0.0`.** It was
  `>=0.0.0-0`, which claimed this mod runs on every engine ever released --
  true when it kept its own files, false now that the three stores need
  `mod.storage`. On an older engine the mod would load and then quietly forget
  the server list, the friends lists and the player id between launches; a
  loader that refuses with a version it can name is the better failure. Dev
  checkouts are unaffected — the loader skips this gate on a `0.0.0-dev`
  engine. `mod.card`'s `compat.engine` moved with it.

### Removed

- **A recents list, friends list or player id is no longer shared between save
  files on one copy.** `mod.storage` is scoped per playthrough, and a file was
  not. Starting a second game gives it its own hub list, its own friends and
  **its own player id** — so a hub, and the rank board, see two players where
  there was one. This is a real loss and it is not one this mod can fix from
  its side; the case is written up for upstream in
  `docs/upstream/machine-level-storage.md`.

### Fixed

- **A POKéMON traded over the MMO now evolves.** KADABRA stayed KADABRA,
  MACHOKE stayed MACHOKE, and Gold's held-item trades stayed put — on both
  transports and in both games. Neither TradeSession was at fault: both
  answer *whether* the received mon evolves and hand it back as a second
  return, and turning that answer into a screen has always been the caller's
  job. On the cable club the caller is the engine's `LinkState`; nothing in
  this mod was its opposite number, so the answer was dropped on the floor
  with nothing logged on either side. `src/Sessions.lua` is now that caller:
  the movie follows the "was traded over!" line rather than opening under it,
  Gen 1 goes through `Evolution.evolve` with `via="TRADE"` so B cannot cancel
  it, and Gold pushes the engine's own `Gen2EvolutionAnim` (row, party slot
  and pop included) the way `Game2:afterRareCandy` does. `src/Trade2.lua`
  stopped scanning for a TRADE row by hand and asks the engine's Gen 2
  evolution module instead, so an Everstone refuses and a KING'S ROCK row
  demands — and gets eaten by — its held item. A screen that cannot open
  degrades to applying the evolution outright with a line saying so: the
  trade is committed on both sides by then, and there is no second chance
  at a trade evolution.
- **A finished trade is now written to disk, twice, the way the cable club
  writes it.** pokered's `cable_club.asm` calls `SaveSAVtoSRAM` straight
  after every trade so the swap is on the cartridge before the animation
  runs, and the engine's `LinkState` does the same and then writes again
  once the evolution movie ends (gen1recomp #222). A hub trade did neither:
  the received POKéMON lived only in memory until the player happened to
  open START > SAVE, so a force-quit lost it *and* handed back the one that
  was traded away — two of the same POKéMON in the world, which is exactly
  the duplication this session's teardown exists to prevent, arriving by the
  back door. Worse here than on a cable, because finishing locally
  deliberately does not end the session: this side sits in `settling` while
  the peer acknowledges. Both writes are guarded and never raise — a build
  with no `writeSave` is not a failure, and a refused or throwing write
  leaves the swap in memory and names START > SAVE as the way out.
- **A hub that accepts and never answers is given up on.** The transport's
  idle timeout measures silence *since the last message*, so it never covered
  a connection that had never had one: a listener that took the socket and
  never welcomed us — a stale port forward, an unrelated service on the port,
  a wedged third-party build — left the client in `connecting` forever, with
  no connection, no error and nothing to put on screen. The handshake now
  carries its own deadline client-side (`Config.HANDSHAKE_TIMEOUT`, the same
  budget `src/Hub.lua` and `server/lib/limits.js` already hold clients to from
  their side). Affects every dial, not just auto-join — but auto-join is where
  it mattered most, being the one nobody presses.
- **NIRE faced the wrong way everywhere.** The custom walk sheets were
  authored mirrored against the engine convention (the stand-left frame held
  a right-facing pose); the left-facing frames are flipped, fixing the arena
  and the overworld in one stroke.
- **Trainer placement.** Humans now stand at the vertical center of the
  field and stack inside it — a two-player side used to render its second
  trainer above the arena into the letterbox. Two-mon sides pull in off the
  arena edges (no more half-clipped seat 1), with everything clamped inside
  the field.
- **NPC co-op fights show their trainer.** Classes without a literal walk
  sprite (BUG CATCHER, LASS, …) resolve through the class→sprite pairing the
  engine's own map objects establish, with a generic fallback — the foe edge
  is never empty. Battle callouts now shout "PIKACHU!" / "THUNDERBOLT!"
  instead of a flat "used" line.
- **Custom characters render legibly on the arena.** The mod's own walk
  sheets carried export residue outside the 4 DMG shades, collapsing most
  pixels into the darkest palette bin — NIRE read as a black blob. Sheets are
  requantized to the canonical shades; battle-canvas trainer color also keys
  its bake cache by color mode.
- **Co-op arena polish.** Letterbox no longer leaks the overworld around the
  arena (the white-paper vote is withdrawn on the battlefield path and the
  canvas is filled); plates read real max HP instead of always drawing full;
  host-sim fights lunge their attacker; multi-shake throws no longer double-
  drive the engine's shake audio.
- **Ally mons on the arena face their opponent.** Left-seat battle fronts
  are mirrored (right-edge-anchored flip) instead of staring at the camera;
  foe seats keep the vanilla front pose.
- **Trainer figures on the arena render in color.** Walk sheets are baked
  through the engine's per-sprite OBJ palettes (`PaletteFX.spriteObp`) at
  resolve time — the battle canvas opts out of the zone shader that would
  otherwise colorize them, which left both trainers DMG-gray. Bake cache is
  keyed by color mode and cleared on fight entry.
- **A replacement batched behind a KO no longer inherits the faint.** Drain,
  sink and pic-release rows are stamped with the mon they were filed for and
  refused when the seat changes hands mid-queue.

- **Gen 2 co-op / mediated battle theatre.** Quarkst battle music, victory
  jingles, map restore, and hit/catch SFX now resolve through Gen 2
  `BattleMusic` song labels and Gold SFX names (`Sfx_SuperEffective`,
  `Sfx_BallWobble`, …) instead of Gen 1 `Music.playBattle(kind)` /
  `data.audio.battle[kind]` (absent on Gold). Gen 2 trainer faces use
  `enemyTrainerImage` as `trainerPic` for the theatrical intro. Gen 1 path
  unchanged.
- **Code-review must-fixes (gen2-compatibility).** Trade2 keeps `theirMail`
  aligned with `theirParty` when a non-strict unpack skips a mon; Hub↔relay
  `battleParty`/`cleanBattleParty` take hub generation (Effects twin, refuse
  explicit generation mismatch, stamp party.generation); `Gen.freeRoam`
  empty-stack only on Gen 2; `money.get` no longer creates `save.player`;
  Gen2 vitamin writeback uses BattleSim2/Effects only.

### Added

- **Gen1 top-down battlefield theatre (CoopBattle + MediatedBattle 1v1).**
  Hard-cut Gen1 presentation onto a 640×360 fill-scale arena
  (`assets/battle/outdoor_grass_arena.png` — original authored field art,
  not ROM-derived) via `src/Battlefield.lua`: humans on the sides (OW walk
  sheets, facing inward), active mons as **battle front sprites** (aspect-
  preserved; bag-icon sheets were stretching/smashing), field-cursor
  targeting with arrow + floating status card (name / Lxx / HP / status /
  front sprite), Pokémon bob + ground shadow, and trainer-head callout
  bubbles when a human’s mon acts (not wild). Gen2 kept the classic
  guild-focus / 160×144 path until a later pass — which is the entry at the
  top of this release.
- **PROTOCOL 20 — gen lock + co-op invite joiner finish.** `Config.PROTOCOL` /
  `relay.js` bump **18 → 20** (both parallel branches had claimed 19). Client
  `mmo.hello` carries `generation` (1|2); Hub.lua and the Node relay refuse a
  mismatch after the protocol check (`This hub is for generation N; yours is
  generation M.`). Optional `npcId` / `event` on `mmo.coop_wait` → offer →
  battle carry the waiter's overworld trainer so a menu/invite joiner (no
  buried `BattleState`) can mark that NPC beaten, take prize money, and run
  `afterBattle` after a co-op win — without a solo rematch. Missing
  `generation` defaults to 1; hub `opts.generation` defaults to 1 (Gen2 hubs
  must set `generation: 2`). Gen1 behaviour unchanged when the hub stays on
  generation 1.
- **Co-op gym battle music via oppClass#partyIndex.** `CoopBattle.musicKind`
  probes `computeMusicKind` with `oppClass` + `partyIndex` (from the buried
  engine or PROTOCOL 20 npcId), so badge gym leaders (Brock, Misty, Giovanni
  #3, …) get gym music — not only Lance / Rival3 via `trainer.id`.
- **MediatedBattle battle / victory / map music.** 1v1 link fights and
  protocol-only wild now call `Music.playBattle` on enter, `playVictory` once
  on a win (including catch), and `restoreMap` on exit — same theatre
  contract as CoopBattle (was silent on overworld music for the whole fight).
- **Co-op / mediated attack SFX.** CoopBattle and MediatedBattle poll
  `AnimPlayer` effects like solo `BattleState` (move whoosh / cry /
  `SFX_TINK`) and play effectiveness hit thuds after the flash.
- **Trainer foe theatrical intro on co-op NPC battles.** Appear line,
  trainer face, foe ball row, and sequential foe send-outs before ally
  `Go!` (wild / PvP unchanged).

- **Wave 4 polish + dual-gen headless load.** `Places.name` resolves Gen 2
  landmarks via `data.gen2Landmarks` (no `data.field` crash); Overlay soft-
  skips Gen 2 POKeGEAR MAP (`pokegear-skip`) instead of treating it as TownMap;
  `Chars.list` / `resolve` fall back through `Gen.defaultSprite`. Suite loads
  with `{ generation = 1 }` and `{ generation = 2 }` (both `loaded`, no
  errors); `tests/drivers/run-mmo-e2e-gen2.sh` documents Gen 2 hub
  (`--generation 2`) + Gold boot and exits 0 when the Gold cache is absent.

- **Gen2 co-op strategy split (Wave 3 T3a).** Hub-mediated co-op
  (`coop_pvp` / `coop_npc` / `coop_wild`) opens on Gen 2 without hard-failing
  on missing Gen1 `BattleState`/`Damage`: `CoopBattle.loadEngine` soft-loads,
  `CoopField` / Gen1 host-sim `CoopSim` resolve are refused with a remediation
  pointing at a Gen 2 hub (BattleSim2), and the screen replays mediated events
  with slot fallback battlers. Party pack/unpack uses `packMon2`/`unpackMon2`.
  `Coop.badgesOf` delegates to the MK403-safe MediatedBattle path; MoveLearnMenu
  is capability-tested / skipped on Gen 2 (no Gen2MoveLearnMenu). Gen1 host-sim
  CoopField path unchanged. Deferred: full Gen2 CoopField rewrite, Gen2
  MoveLearnMenu, host-sim Damage on Gold.

- **Gen2 trade over SessionNet (Wave 3 T3b).** When `Gen.generation(game)==2`,
  `Sessions` opens `Trade2.TradeSession` (packMon2/unpackMon2, parallel party
  `mail` array, apply into party + `pokedex.caught` + held item). Gen1 still
  uses engine `Protocol.TradeSession`. Soft-fails with remediation if the
  engine lacks packMon2 or Mail.

- **Gen2 battle sheets on the wire + MediatedBattle upload (Wave 2 T2c).**
  `Wire.battleMon` / `server/lib/sanitize.js` accept Gen 1 `atk/def/spd/spc`
  and Gen 2 `atk/def/spe/spa/spd` (+ optional `heldItem`), preferring an
  explicit `generation` then shape-sniff. MediatedBattle uploads the Gen 2
  dialect when `Gen.generation(game)==2`, fixes MK403 `badgesOf` (no Gen 1
  `src.battle.Damage` on Gold), and writes Gen 2 vitamin Stat Exp via the
  engine's `special` word + `specialAttack`/`specialDefense` live stats.

- **Hub/LAN host selects Gen1 vs Gen2 battle sim by generation (Wave 2 T2d).**
  `Hub.new` / `Relay` constructor load `BattleSim`+`Effects` when
  `generation` is 1 (default) and `BattleSim2` / `lib/battle2` when it is 2;
  every mediated open/turn path uses the instance twin. Node bag sanitise
  picks Effects by the same generation. Gen1 hubs behave as before; Gen2
  hubs never instantiate Gen1 Turn.

- **Gen2 BattleSim2 formulas + Turn scaffold (Wave 2 T2a).** New pure
  `src/BattleSim2/` sibling (SpA/SpD damage, crit ladder, 85–100% variance,
  damage cap 999, freeze 1/5 thaw, burn/poison /8) with
  `tests/fixtures/battle_sim2_vectors.json` and
  `tests/battle_sim2_vectors.lua`. Gen1 `src/BattleSim/` untouched.

- **Node Gen2 battle twin (Wave 2 T2b).** `server/lib/battle2/` mirrors
  `src/BattleSim2/` (Damage / Crit / Accuracy / Status / Rng / Effects / Turn /
  events). `server/battle2_vectors.test.js` pins
  `tests/fixtures/battle_sim2_vectors.json` integer-identical to Lua. Hub
  generation selection is T2d.

- **Hub `--generation` / config `generation` (Wave 1 T1b).** CLI and config
  lock a hub to Gen 1 or Gen 2 (`--generation 1|2`, `generation:` in
  `config.json`, `RBY_MMO_GENERATION`). Compat default is 1 when omitted, with
  a startup warning that Gen 2 hubs must pass `--generation 2`. In-game HOST
  binds the boot's generation via `Gen.generation()`. Equal-peer Gen 1 / Gen 2
  run recipes are in `server/README.md`. (Server-list gen chip deferred —
  no row field carries generation yet.)

- **Gen 1 + Gen 2 dual claim (Wave 0).** `manifest.games` is
  `["gen1","gen2"]`. New `src/Gen.lua` helpers cover money (`save.money` vs
  `save.player.money`), dex (`owned` vs `caught`), badges, free-roam
  (overworld-on-top vs empty Gen 2 stack), StartMenu / Gen2StartMenu cancel,
  and avatar spawn (STAY+range vs numeric STANDING_* + name lookup). Presence,
  chat, party UI, and save-side money/heal paths are generation-aware.
  Hub-locked Gen 2 BattleSim / trade / co-op land in later waves — see
  `docs/plans/gen2-compatibility.md`.

- **PROTOCOL 18 — Party vs Wild (`coop_wild`).** `Config.PROTOCOL` / `relay.js`
  bump **17 → 18**. New mediated mode: two partied humans vs one wild NPC
  seat. When partners share a map, a grass encounter auto-opens the fight
  with no invite UI (partner auto-joins); otherwise solo wild stays on the
  local engine. Balls are legal; throws resolve in active-mon speed order
  before moves; first success ends the fight and `catcher` on
  `mmo.battle_outcome` names who keeps the mon. Either player may RUN
  without partner consent. Hubs refuse opens that are not exactly two
  humans; settle fans out `catcher` with `caught`.
- **Friends hold keys use `Wire.nameKey` / relay `nameKey`, not `Rank.keyOf`.** PROTOCOL 16 made `Rank.keyOf` playerId-only; friendships stay trainer-name pairs, so the merge wires friend routing through the name fold.
- **Friends (from main) under PROTOCOL 17.** Parallel main shipped friends as PROTOCOL 10 while this line claimed 10–16 for mediated battles + playerId; the merge keeps both feature sets and bumps `Config.PROTOCOL` / `relay.js` to **17** so a protocol-16 hub cannot silently ignore `mmo.friend_*`. Lists stay client-side (`src/Friends.lua`); the hub only holds offline asks.

- **Hub twin-parity harness.** `tests/drivers/hub_protocol_parity.lua` +
  `tests/fixtures/hub_protocol_parity.json` ↔ `server/hub_protocol_parity.test.js`
  pin admit / duplicate playerId / protocol refuse / mediated KO + disconnect
  forfeit / relay hard-cut / ranking ids / bag proofs / sprite+chat gates /
  coop 2v2 settle / coop_npc settle across Hub.lua and relay.js.
  `server/twin_parity.test.js` gates PROTOCOL, PLAYER_ID_HEX, battle clocks,
  default sprite, shared hello refuse wording, and the inbound client→hub
  type list. Process notes in `docs/plans/hub-twin-parity.md` (Node-only
  live-ops carved out on purpose).

### Changed

- **RANK / CLI / history name collisions.** Leaderboard rows carry `id`
  (playerId). In-game RANK and `rby-mmo-hub ranking` append `#aaaa` when two
  display names collide; history always tags when an id is present.
  `server/README.md` ranking docs updated for PROTOCOL 16 (no claim tickets).
  `mod.card` protocol note names PROTOCOL 16 instead of the 6→8 fossil.
- **Claim-ticket board APIs removed.** `Board:claim` / `claimed`, `mintToken`,
  Hub `claimHash` / `newToken` / match `aHash`/`bHash`, and HostServer `onClaim`
  are gone — PROTOCOL 16 identity is playerId only.
- **Client no longer speaks claim tickets.** `rankToken` is off hello/welcome;
  `Client.rankToken` / `RANK_TOKEN_FILE` / `Wire.token` / `cleanToken` are gone.
  RANK empty copy drops the claim-era “name taken” branch; `mod.card` and the
  hub wire table match playerId identity.
- **Coop always mediated.** `CoopBattle.mediates` hard-codes `coop_pvp` /
  `coop_npc`; `Config.MEDIATED_COOP` is documentation, not a host-sim toggle.
- **Plan docs indexed.** `docs/plans/README.md` marks living vs historical;
  stale plans carry a historical banner (old PROTOCOL citations are archive).

### Fixed

- **Co-op win music before HP drains.** Victory fanfare is queued as a message
  `act` after that batch's drains and faint sinks, so a multi-attacker final
  KO no longer plays the jingle while Gust still animates a living bar.
- **Heal-shaped HP revive illusion.** Drains that would climb `shownHP` after
  a faint is queued / display-fainted are skipped; strip icons follow display
  faint rather than premature sim `isDown`.
- **Joiner immediate rematch after co-op NPC win.** Walk-in harden via
  `claimBuriedEngine`; invite joiners finish via PROTOCOL 20 synthetic
  defeat (see Added).

First stable release line. Hub-mediated battles (0.11.x) are the supported
path for MMO 1v1 / co-op; BattleSim locked decisions and the UX/fidelity
fixes below ship as the 1.0 floor. **`experimental: false`** — the mod is
enabled by default when installed (F10 still disables it). Hosting or joining
is what opens a socket, not merely having the mod loaded.

### Changed

- **`experimental: false`.** Ordinary loader default: present in `mods/` means
  on unless the player disables it.
- **Mediated BattleSim residuals locked as standing decisions** (docs only):
  sheet trust (party/bag uploads are claims; bag proofs stop mid-fight free
  heals only), forced multi-turn `skip` injection (not full engine UI), and
  hand-authored BattleSim vs engine `move_effects` / `ItemEffects` (not
  byte-identical; hub never ships ROM tables). See Locked decisions in
  `docs/plans/battle-sim-move-effects.md`.

### Fixed

- **Persistent player UUID (PROTOCOL 16).** The mod mints a 32-hex player id
  once (`rby_mmo_player_id.json` + `mod.save`), sends it on every hello, and
  the hub seats you under that id (rank board key + wire presence id). Duplicate
  live connections with the same id are refused. Claim tickets no longer gate
  scoring — display names are cosmetic. Mid-ranked-battle drop after reconnect
  grace remains a forfeit loss scored by the intermediator (not a dual-report
  draw). Legacy name-keyed `ranking.json` rows without `id` are skipped (season
  reset).
- **Faint replacement asks the player.** BattleSim no longer auto-sends the
  next living mon; the seat owes a `switch`. `faint` carries `amount=1` when a
  bench remains (authoritative for MediatedBattle + mediated CoopBattle —
  no local `medMustReplace` guess). Pacing is faint msg → uncancellable picker
  → send. Empty-bench omits `amount`; both-faint on the same action (KO +
  recoil / explode) or residual batch is a draw; empty-bench KO still ends
  before the foe moves. No
  PROTOCOL bump (`amount` already on the event whitelist).
- **Forced multi-turn narration.** Trap victim / bide / thrash / rage inject-skips
  emit `msg` lines (recharge already did); trapper emits continue `msg` + `anim`
  without re-rolling damage (Gen1 residual store). Clients keep the menu closed
  via own-seat `chose`.
- **Ruleset Special + Metronome guarantees.** `snapshotRuleset` asserts/warns when
  a live type chart has no Gen1 Special name matches or the Metronome pool is
  empty despite a non-empty move table — so Light Screen / Spc and Metronome
  cannot silently degrade in real play.
- **Richer timeout / NPC auto-pick.** Bag cures / heals (≤50% HP) / X-items
  when a sheet is present (NPC seats get a default gym kit); SE damage;
  status / setup reading that skips Substitute and boosted foes; low-HP and
  mid-HP SE bench switches. Shared Lua/JS twin — not a full TrainerAI port.
  Fighter bags spend on resolve; hub sheets sync from the sim (no double-spend
  with holds).
- **Mediated 1v1 presentation.** Classic Gen1 field: foe front pic + top-left
  HUD (name / LV|status / HP bar), ally back pic + bottom HUD with HP
  numbers, split "What will X do?" command box; optional AnimPlayer for
  `anim` events. Sprites via `BattleState.makeBattler` when engine art is
  reachable; HUD chrome alone when it is not.
- **Mediated 1v1 forced-turn menu flash.** Own-seat `chose` (recharge / trap
  skip) clears `pendingTurn` so the command box never opens for a turn the hub
  already spent.
- **Vitamin writeback without `Stats`.** If engine `Stats.calc` is unreachable,
  writeback still applies the Gen1 √EV contribution delta to live `stats` / HP.
- **`mod.card` co-op doctrine.** Known jank / feature blurb now describe
  hub-refereed BattleSim instead of host-sim replay.
- **Mediated co-op ITEM targeting.** Potion / Revive / Ether / vitamins open the
  same party (and Ether move) pickers as MediatedBattle instead of always
  committing on A to the active mon; `partySlot` / `move` ride the wire.
- **Vitamin writeback recalcs live party stats.** After a successful vitamin
  `item` event, clients bump `save.statExp` and run `Stats.calc` so max HP /
  battle stats update immediately (not only on the next local fight rebuild).
- **Timeout / NPC auto-pick** now prefers status / setup / an SE bench switch
  when there is no super-effective damaging option (still deterministic; twin
  Lua/JS heuristics, not full TrainerAI).
- **Battle item catalog docs.** PP Up, stones, Rare Candy, Repels, Escape Rope,
  HM/TM stay non-battle (omitted from bag upload; unknown ids fail in-fight).
- **Gen1 badge boosts in BattleSim** from uploaded `party.badges` (parity with
  host-sim CoopSim).
- **A JOIN address with no port on it lands on 7788, however it was left
  off.** A bare `MYBOX.LAN` was already completed, but the check was "does
  this end in `:<digits>`" — so `MYBOX.LAN:`, typed by anyone who reached for
  the colon and then remembered they were never told a port, became
  `MYBOX.LAN::7788` and was dialled at host `MYBOX.LAN:`. That resolves to
  nothing, and it fails the way a hub that is switched off fails, so the
  player goes and asks the host to check their end. The port slot after the
  last colon is now read rather than merely spotted: empty, not a number, or
  a number no socket can bind, and `Config.DEFAULT_PORT` fills it in. A port
  that was actually typed is still dialled exactly as typed.
- **Spaces in a JOIN address are removed, wherever they are.** The naming
  grid carries a space glyph and no address has any use for one — neither a
  hostname nor an IP may contain a space — so `MYBOX.LAN ` and `MYBOX . LAN`
  are both just what the grid made easy to type, and both used to be dialled
  with the spaces still in the hostname. They also disagreed with the
  passcode key, which strips whitespace: the code was filed under one string
  and the connection made to another, so a saved passcode stopped being
  found. Both now see the same string. It also means a port held off its
  colon — `MYBOX.LAN: 7788` — keeps the value it plainly means instead of
  reading as a port that was never given. An address that is only a port
  (`:7788`) is refused rather than dialled at an empty host, which is the
  answer an empty address already got.

## [0.11.0] - 2026-08-08

### Added

- **Server-authoritative (mediated) battles.** MMO 1v1 and party-vs-party fights
  are resolved by the hub — Node dedicated or in-game LAN Host — not by either
  client's local rolls. Clients upload battler sheets and (from the host) an
  ephemeral type chart; the intermediator owns hit/crit/damage/status and emits
  `mmo.battle_event` / a sole `mmo.battle_outcome`. **`PROTOCOL` 9 → 10.**
  Formula + turn twins live in `src/BattleSim/` and `server/lib/battle/` with
  shared synthetic fixtures (no ROM tables shipped). Solo wild/trainer battles
  stay on the local engine.
- **Party-vs-NPC mediated battles**, on by default
  (`Config.MEDIATED_COOP.coop_npc`). Both intermediators seat the trainer twice
  (`n<battle>a` / `n<battle>b`) rather than once, so a pair of players meets the
  pair of monsters the co-op screen draws; the host uploads the trainer's team as
  one list in send-out order and the hub deals it back across the two seats. Both
  answer for those seats the moment a turn opens, using the turn machine's own
  auto-pick — the previous seat took a full `BATTLE_CHOICE_TIMEOUT` per turn.
- **BattleSim move-effect layer.** Clients upload each move's `effect` and
  `chance`; the intermediator runs all **68** Gen1 effect ids in mirrored
  `src/BattleSim/Effects.lua` and `server/lib/battle/Effects.js`. Metronome
  picks from an optional host-uploaded `metronomePool` (PROTOCOL 13).
- **Struggle when every move is out of PP.** An empty movepool substitutes a
  synthetic STRUGGLE (power 50, typeless) with self-recoil on both
  intermediators.
- **Chart-aware timeout and NPC auto-pick.** Choice deadlines and NPC seats
  prefer a super-effective damaging move against the uploaded type chart over
  raw power.
- **Mediated co-op move animations.** `CoopBattle` plays intermediator `anim`
  events through the engine's `AnimPlayer` so mediated fight screens show real
  battle anims, not text-only.
- **`PROTOCOL` 11** on the wire (`10 → 11` wait-line `chose`/`unchose`; see
  Fixed). Mediated battle resolution itself shipped at **`PROTOCOL` 9 → 10**
  (first bullet).

### Changed

- Session ids and co-op battle ids are namespaced (`s1`, `c1`). They index one
  `battles` table from two independent counters, so plain integers let a co-op
  fight land on a 1v1's record.
- A mediated battle's RNG seed is always the intermediator's. A `seed` in
  `mmo.battle_ruleset` still parses but is no longer used — an authority that
  chose it could replay a fight offline until it liked the run.
- `mmo.battle_ready` advertises the npc seats under their own ids instead of
  hiding them behind the host's, so `CoopBattle:medMap` maps each trainer box to
  a field slot by lookup rather than by falling through.

### Fixed

- **`PROTOCOL` 14 → 15** (`src/Config.lua`, `server/lib/relay.js`). Optional
  `bag` on `mmo.battle_party` — BattleSim-known `{id, count}` stacks (vitamins
  included). Hub *holds* on `item` accept and spends on turn resolve (cancel
  drops the hold). Clients upload a battle-usable snapshot; ITEM menus follow
  that sheet; inventory debits after the hub `item` event. Vitamins mutate
  fight-local sheet Stat Exp; clients writeback `save.statExp` on confirm
  only when the `item` event carries `amount=1` (applied). Failed vitamins
  still spend the bag. Co-op modes in `MEDIATED_COOP` no longer fall back to
  host-sim on upload failure (draw instead). Battler sheets and bag *counts*
  remain upload claims (residual surface).
- **`PROTOCOL` 13 → 14** (`src/Config.lua`, `server/lib/relay.js`). Mediated
  `1v1` screens gain FIGHT/ITEM/SWITCH/RUN; item choices may name a party
  `slot` and Ether `move`; Revive/Ether/Elixer apply in BattleSim; wire mode
  `wild` seats one hub NPC (protocol-only — no overworld divert); catch outcomes
  may carry a `caught` sheet and MediatedBattle grants via kept engine mon.
  Parity driver covers wild catch + vitamin use (`battle_turn_parity.json`
  regenerated). Metronome plan bullet no longer claims a v1 gap. Unknown item
  ids say "But it failed"; Poké Flute wakes sleep; forced-only turns pace on
  `tick`.
- **`PROTOCOL` 12 → 13** (`src/Config.lua`, `server/lib/relay.js`). Ruleset may
  carry `specialTypes` (Gen1 Special type indices) and `metronomePool` (ephemeral
  move sheets). Damage uses spc/spc for Special types; Reflect/Light Screen split
  physically vs specially; Metronome picks from the pool; trapping locks the
  attacker as well as the victim; mediated items apply a hand-authored Gen1
  heal/status table. X-items / Dire Hit / Guard Spec raise stages or set
  volatiles; vitamins apply fight-local Stat Exp; balls catch in `wild` mode and
  fail in trainer/PvP; optional `catchRate` on battler sheets; outcome reason
  `catch`.
- **`PROTOCOL` 11 → 12** (`src/Config.lua`, `server/lib/relay.js`). Mid-fight
  move-list sync via battle event `moves` after Transform or Mimic.
- **Disable** targets the foe's last-used move (not the attacker's slot);
  disabled moves are refused at choice time, skipped by auto-pick, and tick down
  at turn end. Cleared on switch/faint.
- **Leech Seed** residual drains the seeded mon and heals the seeder (tracked
  by `fromSlot`); cleared on switch/faint.
- **Transform/Mimic** emit `moves` so mediated clients (`MediatedBattle`,
  `CoopBattle`) draw and submit choices against the live move list.

- **`PROTOCOL` 10 → 11** (`src/Config.lua`, `server/lib/relay.js`). Mediated
  battle events `chose` (wait-line peer accuracy) and `unchose` (cancel clears
  a filed answer on peers).
- Mediated co-op wait lines name who still owes a choice. The referee emits a
  sequenced `chose` event when a seat answers; clients apply it immediately via
  `markActed` instead of waiting for the next `turn` (mediated fights have no
  `act` fan-out). `unchose` clears the mark when a player backs out of a filed
  choice.
- The mediated/host-sim wait line rotates which outstanding name it shows every
  `COOP_WAIT_ROTATE` seconds (3) when several players are still choosing.
- Mediated choice countdowns use `BATTLE_CHOICE_TIMEOUT`, not the co-op turn
  clock.
- `medFlush` always clears `acted`, so a turn boundary cannot leave stale
  wait-line marks from the previous round.
- Mediated battle clients now send `mmo.battle_reconnect` when the hub link
  returns under a live 1v1 or mediated co-op screen, so a drop inside the grace
  can resume instead of riding every disconnect to forfeit.
- The Lua LAN Hub `receive` path pcall-wraps handlers (matching Node), so a
  Turn/Damage throw logs and continues rather than killing the host.
- A turn left in `resolving` aborts on `BATTLE_RESOLVE_TIMEOUT` (30s) as a draw
  with reason `timeout`, on both Turn twins.
- JS Damage/Accuracy/Crit/Status coerce edge inputs the way the Lua twins do
  (bare `typeEffect`, `atk`/`def`/`typeEff` aliases, missing level/accuracy/roll,
  `paralysisStop(undefined)`).

- The Node hub no longer sends empty `winners` / `losers` lists (or a null
  `reason`) on a draw. `cleanBattleOutcome` refuses an empty id list, so the
  message was one no client could read — a battle screen with no way out.
- A `switch` choice is matched against the party position its monster claims
  rather than counted off the sim's array, so a party that lost a monster to the
  sanitiser still switches to the one the player picked.

- MMO 1v1 no longer hands off to engine `LinkBattle` / fingerprint `canBattle`
  refuse for mediated fights (Red vs Yellow and honest mod mismatches can fight
  under the host's ruleset). Trade is unchanged (still `SessionNet` + engine
  trade session).
- Ranked payout for mediated fights trusts the intermediator outcome; dual
  `mmo.result` votes are ignored once a sim is live.
- **Friends: the people you keep, per hub, between sessions.** A party is who
  you are travelling with *right now* and ends with the connection. This is the
  opposite kind of thing — a standing list that is still there tomorrow, that
  carries people who are not online, and that both sides had to agree to.
  - **ADD FRIEND** sits second on the menu you get by walking up to somebody
    and pressing **A** (or by picking them out of PLAYERS), directly under
    PROFILE: that row says who this trainer is, this one says who they are to
    you, and everything below is an activity. It becomes **UNFRIEND** once
    they are on the list, the way END GAME / LEAVE and FAVORITE / UNFAVORITE
    already read.
  - **They have to say yes.** The ask arrives as a yes/no box on their screen
    — and *never* over a live battle, trade or another prompt: it waits in
    their client until they are out of it, because the hub is holding the ask
    and nothing is lost by asking a minute later.
  - **And it is not lost if they log off first.** The hub keeps an unanswered
    ask (for a week) and puts it again on their next welcome, however many
    sessions later that is. The answer waits the same way for an asker who
    has since gone offline. That is the whole of the new hub state: it never
    learns who is friends with whom, only who still owes an answer to whom.
  - **A FRIENDS row on the MMO menu, directly under PLAYERS** — the same
    question with the half of the answer a roster structurally cannot give.
    Online friends first (the only rows that lead anywhere), newest friend
    first inside each group, each saying where they are, or PARTY / BUSY /
    ONLINE, or **OFFLINE**. Pressing **A** opens the same menu the overworld
    does; an absent friend still gets UNFRIEND.
  - **Blue, in the two places it helps.** A friend's nameplate in the world,
    and the corner line announcing them arriving — the same sentence everyone
    else's arrival gets, in a colour, because "was that anybody I know" is the
    one question a stream of names should answer without being read. A party
    member stays green: the marker you need to pick them out of a crowd is not
    the one to give up.
  - **A mark on the PLAYERS list** — a hollow arrow in front of the nickname,
    because the right-hand column is already spoken for and being somebody's
    friend is true at the same time as PARTY, BUSY and where they are standing.
  - **Where it lives.** A friendship is a pair of trainer names on one hub —
    the same identity the ranking claims — kept in this copy's own
    `rby_mmo_friends.json` (mirrored into the save), filed under the hub *and*
    the trainer name you play it as, so two people sharing a machine keep two
    lists. Client-side and not hub-side on purpose: a hub-side table would work
    on a dedicated server and lose every friendship on a game hosted from
    inside somebody's copy, which has no disk to keep one on. Removing a friend
    takes them off both sides, so the two lists cannot drift apart.
  - New wire types `mmo.friend_ask`, `mmo.friend_answer` and
    `mmo.friend_remove`; **`PROTOCOL` 9 → 10** in `src/Config.lua` and
    `server/lib/relay.js` together. A protocol-9 hub answers all three with
    silence, and this is the one feature whose answer may legitimately arrive
    *later*, so "nothing has happened yet" is an ordinary state and a player
    would have no way at all to tell it from a hub that cannot do this.
  - The hub only forwards an answer it is holding the matching ask for — a
    client that could send one to anybody would be a client that adds itself
    to a stranger's friends list without ever being agreed to.

## [0.10.0] - 2026-08-07

### Added

- **Waiting / cancel on a PVP battle request.** Asking somebody to battle
  holds `Waiting for <name>...` until they answer. **B** (or CANCEL) opens a
  yes/no confirm; No drops back onto the wait, Yes withdraws the ask and
  tells them `<name> cancelled the invite.` A refuse comes back as
  `<name> refused to battle.` rather than leaving the asker busy with
  nothing on screen. New wire type `mmo.request_cancel`; **`PROTOCOL` 8 → 9**
  in `src/Config.lua` and `server/lib/relay.js` together — a protocol-8 hub
  would clear the local wait while still holding `pendingTo`, so a late
  accept could pull the asker into a session they thought they had left.
- **Notifications in the corner, for the things that happen while you are
  doing something else.** Somebody says something, somebody arrives, your
  party member wins a fight — none of it is worth taking the screen for, and
  all of it used to be findable only by opening a menu and going to look. A
  toast is the whole answer: a low-opacity black plate in the **top-left**,
  white text, stacked downward, gone on its own after **five seconds** and
  **five lines at most** with the oldest dropped first — the newest line is
  the one nobody has read yet, so it is never the one evicted. Drawn from
  `render.hud` over the finished frame, menus and text boxes included, so a
  line arriving while you are three levels into the START menu is still read
  where you already are.
- **Drawn in window space, in a small smooth face that has the letters chat
  needs.** The plates are laid out against the letterbox rather than the
  game's 160x144 — a nameplate belongs to a character on a tile; a toast
  belongs to nobody on the map. Window space is also what lets **Rajdhani**
  (bundled, SIL OFL 1.1, original — no ROM bytes) stay antialiased at ~12px
  instead of scaling with the letterbox the way a pixel face had to. It
  carries the lowercase and punctuation the ROM font does not. A font that
  fails to load costs the toasts their look and never the message — LÖVE's
  own face is used, and the warning names the folder to reinstall. **A line
  too long for one row is wrapped between words onto the next**, up to three
  rows for one notification; the plate is budgeted against the window to the
  right of it rather than against the letterbox, capped at half again the
  playfield so nothing runs across a maximised desktop.
- **Chat toasts, every scope, your own lines included.** `EVERYONE`,
  `NEARBY`, `PARTY` and — the one a bubble could never carry — `WHISPER`,
  because a toast is drawn in the receiving player's own corner rather than
  over the sender's head in a world other people are standing in. No scope tag
  on it, unlike the scrollback's own line: a log is read deliberately and a
  toast is read in passing, where the only two questions it has room for are
  who spoke and what they said. Your own outbound line toasts too, under your
  own name, because the scrollback is behind a menu and a message that appears
  nowhere until somebody answers reads as one that was never sent.
- **Arrivals and departures, to everybody on the hub.** `<name> joined the
  server` and `<name> left the server`, off the roster updates that already
  crossed the wire — no new message for it. The whole population is told
  rather than the map, which is what makes *server* the right word in the
  sentence.
- **What the person you are travelling with just did — `mmo.party_event`.**
  A solo wild or trainer fight produced no peer traffic at all, so a party was
  two people who could see where each other were standing and nothing about
  what either was doing. Five kinds now cross: `defeat_wild`,
  `defeated_by_wild`, `capture`, `defeat_trainer` and `defeated_by_trainer`,
  fanned out by the hub to the party and to nobody else. **The wire carries
  what happened — a kind, a species, a level, a trainer — and never the prose
  for it**, which is what keeps the sentence out of two hubs that would drift
  apart writing it twice, and keeps a stranger's process from choosing the
  words on this player's screen. The required fields are part of the kind
  rather than a check beside it, so a half-filled event draws nothing instead
  of stopping a sentence mid-way. **The fighter is not told what they just
  watched** — both hubs leave the sender out of the fan-out — and a link,
  ranked or co-op battle sends nothing, since both sides were already there.
  Gated on the same half-second window chat is, in both hubs: honest traffic
  is at most one per battle, and this is prose appearing unasked-for in the
  corner of somebody else's screen.
- **`mod.exports.toasts()`** hands a driver the queue as a copy, plus what the
  last draw decided. A toast is not a screen anything can be pushed onto and
  it is gone five seconds later, so without this the only way to assert one
  ever appeared was OCR on a screenshot.

### Changed

- **`PROTOCOL` 7 → 8**, in `src/Config.lua` and `server/lib/relay.js`
  together, for `mmo.party_event`. The rule that moved every number before it
  moves this one: a protocol-7 hub has never heard the type and its handler
  table answers an unknown one with silence, so a player would watch their
  partner fight all evening and never be told a thing — and neither end could
  tell that from an ordinary quiet route. A refusal naming both versions is
  the better sentence. **The mod and its hub have to be updated together.**
- **Speech bubbles over heads are gone, and the `BUBBLES` option with them.**
  The toasts replace them and do it better in the two places a bubble was
  weakest: a whisper could never float over a head without being readable by
  whoever was standing there, and a bubble drawn in the world is behind
  whatever menu the player has open at the time. Nameplates stay and are no
  longer behind an option either — a plate only appears when another player is
  in front of you and a toast only when something happened, so the switch that
  used to gate them was a switch for turning off the only evidence that anyone
  else is in the game.

### Fixed

- **Battle handshake refusal names the mods that differ**, via the engine's
  `Handshake.describe` report (and a clear line when the lists match but one
  side still claims a modified link surface).
- **MMO battles are only blocked when a side has touched lockstep rules.**
  A fingerprint mismatch with `linkModified` false on both hellos — Red vs
  Blue, two ROM dumps, this mod alone — is allowed, the way cable club was.
  An `affects_link` mod (or a link-registry write) on either side still
  refuses, and the refusal names the mods. Covered by synthetic hellos in
  `tests/rby_mmo_test.lua`, and by a real Red/Yellow extract when
  `SECONDARY_ROM_PATH` is set (`tests/drivers/run-red-yellow-battle-compat.sh`).
- **Battle invites no longer open over a live fight.** A 1v1 request or a
  PARTY BATTLE ask that arrives during a wild, trainer, link, or co-op
  battle is auto-refused instead of putting a yes/no on top of the fight
  (including when a menu sits above the battle screen).

## [0.9.0] - 2026-08-07

### Added

- **Dedicated-hub operator tools.** `rby-mmo-hub players`, `ranking`,
  `watch`, `history`, `stats`, `kick` and `broadcast` expose live roster,
  ranking, history and operator actions without a game client. The hub writes
  an atomic `status.json`, keeps a bounded battle ledger, and exposes live
  in-memory counters over `admin.sock`.
- **Admin join codes.** `rby-mmo-hub invite --admin` marks the connection
  opened by that code as an operator connection. The flag is derived
  server-side from the credential, shown only to operator surfaces, and kept
  out of ordinary presence broadcasts.
- **Hub message of the day.** A dedicated hub can greet joining players with a
  `HUB` chat-log line, and the `HUB` name is reserved so players cannot
  impersonate hub-originated messages.
- **Server-side location/ranking views.** The in-game `PLAYERS` list and CLI
  player views show where each trainer is when the hub has a current cell, and
  ranking views include the persisted season state.

### Changed

- **The web dashboard is removed.** The operator surface is the CLI/admin
  socket, so tests and docs now exercise that path directly.

## [0.8.0] - 2026-08-06

### Added

- **`SERVERS` remembers where you've been.** The disconnected MMO menu grows
  a `SERVERS` row the first time you've connected anywhere, at the top, above
  `HOST GAME` — the next hub you visit can be a menu, not a retyped address
  and passcode. It stays off the menu until there is a first entry to show
  it, and it disappears again the moment you're hosting or connected, the
  same rule `ADDRESS` and `PLAYERS` already follow.
- **Favorites pinned on top, marked `▶`; everyone else by address,
  descending.** A favorited entry carries a `▶` in the row's right-hand
  column — the game's own cursor glyph, the same mark the `PLAYERS` and
  `CHAT` rows already use — and sorts above every plain one no matter when it
  was last used; within each group, entries sort by their normalised
  `host:port` string, Z before A. Recency decides nothing about where an
  entry sits on the list — only whether a non-favorite survives the next
  eviction.
- **Picking an entry opens a submenu of its own.** `CONNECT` dials it the
  same way `JOIN GAME` does — the same CHARSET naming step first, then the
  same challenge if the stored passcode turns out to be wrong.
  `FAVORITE` / `UNFAVORITE` flips the pin, the label swapping with the state
  the way `END GAME` and `LEAVE` already do elsewhere on this menu.
  `EDIT HOST` and `EDIT CODE` reopen the address and the passcode on the
  naming grid without touching the entry's name. `RENAME` is the only row
  that does. `DELETE` is last on purpose — the one row here that can't be
  undone by pressing it again — and asks first: a yes/no confirm names the
  entry before anything happens, defaults to "no", and a "yes" drops the
  row for good and returns you to the list.
- **A new connection writes its own entry, and only once it's real.** The
  recording happens at `WELCOME` — not on every dial — so a wrong passcode or
  a refused connection never litters the list with a hub you never actually
  reached. The entry is named after the address you dialled, with the
  standard port left off — `192.168.1.20:7788` lists as `192.168.1.20`, since
  that port is the one every hub here uses and sixteen characters is all a
  row has. A hub on any other port keeps it in the name, because there it is
  the difference between an address that dials and one that doesn't. Either
  way the entry still holds the whole address, which is what `CONNECT` dials.
  Hosting your own game records nothing, because there's no address you
  dialled to remember.
- **Renamed like anything else typed on this mod's grids: sixteen
  characters, same sanitiser.** A rename that would leave the name empty is
  refused rather than accepted blank — the same rule `Wire.text` already
  enforces everywhere else a name crosses the save or the wire.
- **The list outlives the save.** Entries are dual-written to
  `rby_mmo_servers.json`, beside the claim-ticket file, and mirrored into
  `mod.save` for whichever copy only ever needs to read them back — the file
  wins on a mismatch, so quitting to the title, pressing `CONTINUE` without
  having saved, or switching save slots entirely still finds the same list
  of hubs. The same shape the rank-token file already proved.
- **Capacity sixteen, oldest non-favorite first.** Past sixteen entries, the
  one that's gone longest without being reconnected to is the one evicted to
  make room — favorites don't count against the cap and are never the one
  removed.
- **`CHARACTER` on the MMO menu — before a game, and in one.** Until now the
  character list was a step on the way into a game and nowhere else: the only
  door to it was hosting or joining, so a player who simply wanted to look
  like somebody else had to open a connection to do it, and there was no way
  at all to change your mind between sessions without starting one. There are
  two doors to it now and they open the same list, the one the character
  creator opens: under `HOST GAME` and `JOIN GAME` while you are on your own,
  and under `RANK` — above `LEAVE` and `END GAME` — while you are in a game.
  Either way the choice applies the moment you make it and hands you back to
  the menu you came from, and it writes the same save field the creator always
  wrote, so the character you are wearing is part of the game you save and
  comes back with it.
- **Changing character mid-game changes you for everybody, immediately.** The
  in-game row would have been a lie without this: the hub used to learn which
  character you were wearing when you said hello and there was no message that
  changed it afterwards, so swapping mid-session would have re-dressed you on
  your own screen and nobody else's. Your copy now tells the hub, the hub
  relearns your face and passes it on to everyone in the game — including you,
  so there is one path rather than two that have to agree — and each of their
  copies rebuilds its walking view of you on the spot rather than waiting for
  you to leave the map and come back. A trainer card of yours that somebody
  has open at that moment turns over with it, because the change is written
  into the roster entry the card is holding rather than into a replacement for
  it. From then on every ordinary movement update carries the new character
  too, so a player who joined a second later, or missed the message, is
  corrected without anybody doing anything. The one screen that does not
  follow live is a leaderboard already open on somebody's screen: it keeps the
  portrait it was drawn with until it is next asked to refresh — exactly the
  staleness the points on it already have.
- **The character list shows you what you are picking.** Every row now
  carries that character's 16x16 front-facing frame to the left of its name —
  the same picture the trainer card and the leaderboard already draw, read
  out of the same walking sheet, so nothing new is decoded and nothing new
  ships. Thirty-eight names is a lot of names, and `MIDDLE AGED WOMAN` tells
  you nothing about who that is; scrolling a list of labels to find the one
  you meant was guesswork against a cast most players have only ever seen in
  passing. The labels move right by one tile to open the gutter the pictures
  sit in, and the `▷` that marks the two characters this mod ships is
  untouched in the cursor's own column, so the row still says which is which.
  A character with no art to show — nothing has been decoded yet — leaves its
  gutter empty and lists as before, rather than being an error on a screen
  whose whole job is to be looked at.

### Changed

- **`PROTOCOL` 6 → 7**, in `src/Config.lua` and `server/lib/relay.js`
  together, for the one new message a character change sends. Nothing already
  on the wire changed shape, so an old client still parses everything a new
  hub sends — the breaking direction is the other one, as it has been every
  time: a protocol-6 hub has never heard of that message and answers an
  unknown type with silence, so a player would pick a character on the
  connected menu, watch themselves change, and be the only person in the game
  who could see it, forever, with nothing on screen saying why. A refusal
  naming both versions beats that quietly. So a 0.7.x hub and a 0.8.0 client
  turn each other away at the door, as do a 0.8.0 hub and a 0.7.x client:
  **the mod and its hub have to be updated together.** The same call parties,
  ranked PVP and the running pace each made, one version apart.
- **Leaving a game no longer takes your character off.** The chosen look was
  worn between connecting and disconnecting and at no other time, so quitting
  a game — deliberately, or because the hub hung up, or because you loaded a
  different save — put the vanilla trainer straight back on, in the overworld,
  in your battle pics and on your own trainer card. That made sense while
  choosing a character was something you did *to* join a game. Now that it is
  a thing you can do on your own, it reads as the game undressing you, so it
  stopped: once you have picked a character you keep wearing it, offline and
  online, until you pick a different one. What has not changed is the save
  that never chose: a player who has never touched the character list, and
  never moved the `MY SPRITE` option off its default, is rendered by exactly
  the same code as before and sees exactly what vanilla draws. Wearing a
  character is now something you opt into and can undo — picking `RED` puts
  you back — rather than something the end of a session does for you.

## [0.7.4] - 2026-08-06

### Fixed

- **The player who *joined* a co-op trainer battle no longer has to fight that
  trainer a second time, alone.** Both players walk into the trainer, so the
  engine builds a real battle on both machines; the co-op battle stands in for
  it and hands it the result afterwards. That handoff only ever worked for the
  player who pressed WAIT. Their battle rides across as `waiting.engine` and
  `startBattle` takes it off the stack before the 2-on-2 goes on — the comment
  there says why in one line: *"Left there it would resume the moment the co-op
  battle popped, and the player would fight the same trainer twice."* The
  player who pressed yes arrives through a different door (`onBattle`, the
  message the hub sends the joiner) and that door built its plan with no engine
  battle in it at all, so the unwind was skipped and their own battle spent the
  whole fight buried under the co-op screen. It came back the instant that
  screen popped: the trainer they had just beaten alongside a friend, standing
  in front of them again, with the friend gone. The reference is client-local
  and could never have crossed the wire — it was sitting in `self.encounter`
  the entire time, unread. It is picked up now, keyed on the battle the hub
  named so that the two ways into a co-op battle that never walked into
  anything — a party-versus-party fight, and a join from the ACTIONS menu —
  keep answering nil, which for them is correct.
- **A joined trainer now shows the joiner their entrance and their parting
  line.** Three things hang off that same reference: the trainer's picture, the
  text they say on the way down, and the AI allowance the engine had already
  computed. The joining player got none of them, which read as a small
  graphical inconsistency and was really the same missing reference. Both
  players walked into this trainer; both see them.
- **A trainer somebody was standing in front of is no longer marked beaten by a
  battle they were not in.** A player can be at a trainer, prompt up, when a
  party-versus-party ask arrives and is answered. A party battle displaces
  nothing, so nothing cleared the encounter that trainer was held in — and when
  the 2-on-2 ended, the trainer was handed the *party* battle's result: marked
  beaten by a fight they never took part in, with their prize money paid out
  for it. Their own battle was still on the stack underneath, so it came back
  anyway. The encounter slot is emptied when a co-op battle starts whatever is
  in it now; a trainer this battle did not fight is simply left to be fought.
- **Unwinding the screen stack no longer goes looking for something that is not
  there.** `unwindTo` pops by identity, and its only other stopping condition
  is a guard of sixteen — so a target that had already left the stack did not
  fail to find it, it took sixteen screens down hunting for it, which mid-battle
  is the battle and the world underneath. A held reference outliving its state
  is ordinary (a battle that finishes itself pops itself), so it is checked now
  rather than assumed, and a stale target does nothing at all. The same check
  is what stops a co-op battle adopting an encounter whose battle has already
  ended — reachable when a join is dropped by the hub, the player fights that
  trainer alone, and a later fight against the same class on the same map with
  the same lead produces the same key.

## [0.7.3] - 2026-08-06

### Fixed

- **The `CHAT` row no longer looks like it has the cursor on it.** The unread
  marker on that row has had two lives and neither worked: as a trailing `*`
  it drew nothing at all (the extracted font has no glyph for it, and
  `Font.width` advanced 8px anyway, so the row read as `CHAT` plus a blank
  column), and as a leading `▶` it drew the menu's own cursor glyph — so a
  row with unread messages looked like a second selection sitting on a row
  the cursor was not on. The label is plain `CHAT` now. Unread lines are
  still counted on the chat model; the count simply no longer decorates the
  menu.

## [0.7.2] - 2026-08-06

### Fixed

- **The distributed archive no longer carries the co-op end-to-end drivers.**
  `tests/drivers/mmo_quad.lua` and `tests/drivers/run-quad-e2e.sh` arrived with
  co-op battles and never reached `.modkitignore`, so `pack` duly put both in
  the v0.7.1 zip — two files that reach engine test infrastructure and mean
  nothing to somebody who has just unpacked a mod. Nothing mechanical was going
  to catch it: `lint` has no opinion about a driver script, and the file count
  only looks wrong to a reader who already knows what it should be. That is the
  trap `my-profile.png` and `rank.png` each fell into one release apart, and the
  fix is the same one — name the files. Both drivers are listed now, along with
  the seven screenshots taken since the block was last touched
  (`coop-battle.png`, `coop-item.png`, `coop-switch.png`, `party-ask.png`,
  `party-battle.png`, `party-spectating.png`, `two-parties.png`), so
  `modkit pack` leaves all nine behind — the release workflow already dropped
  `docs/` wholesale, so only the two drivers ever reached a published zip.
  Seven plan files join them on the same footing as every other plan entry —
  `submit-to-mod-index.md` plus the six that had accumulated without a line
  (`coop-battle-hp-sequencing.md`, `coop-battle-status-and-timeout.md`,
  `coop-battle-ux-findings.md`, `coop-run-consent-and-blackout.md`,
  `nire-back-sprite-pixel-ratio.md`, `non-blocking-avatars.md`): working notes
  for whoever picks this up next, not mod content.

### Changed

- **Two version numbers in the docs caught up with the mod.** `README.md`'s
  known-jank section still opened by calling this `0.5.0`, and
  `server/README.md`'s VPS walkthrough still cloned `--branch v0.2.2` — a tag
  from before the hub that walkthrough then tells you to build existed at all.
  Both now name the current release.

## [0.7.1] - 2026-08-05

### Fixed

- **NIRE and NIRE HOOD's back pic draws with square pixels again.** The back
  pics are 48x48, and they were registered at 64/48 so they would take up the
  same 64 screen pixels vanilla's 32x32 back pics get from their default 2x —
  which is the right footprint drawn the wrong way. The plain battle view
  hands that number to the draw call as it stands, onto a nearest-neighbour
  canvas, so two source pixels out of every three came out one pixel wide and
  the third came out two: the sprite read as subtly smeared rather than
  crisply pixelated. The back pic now draws at 1x — 48 pixels, which is
  exactly what the alternate 3D view has been showing all along, since it
  rounds every battle scale to a whole number before drawing. The two views
  finally agree. And a future character that asks for a fractional scale is
  snapped to the nearest whole number with a warning naming it, so the
  artifact cannot come back in through a new character sheet.

## [0.7.0] - 2026-08-05

### Added

- **Co-op battles: two of you against one trainer, and two parties against
  each other.** Walk into a trainer while you are in a party and you are asked
  first: wait for your friend, or go in alone. Waiting tells them where you
  are standing; reaching the same fight, or walking up to the person standing
  at it, offers to join. When both agree, four monsters go on the field.
- **A no that costs nothing.** Declining to join writes no flag, sends no
  message and clears no offer. The friend who is waiting goes on waiting and
  is not even told, and walking back into that same fight asks again — because
  there is no record of the refusal for anything to consult. A refusal that
  persisted would need something to expire it, and that something is what
  would eventually be wrong.
- **A fight you cannot dodge.** Every exit from every prompt ends in a battle.
  B on the wait/alone choice is BATTLE ALONE rather than "never mind", and B
  while waiting reopens that same choice rather than releasing you. The engine
  has committed to the encounter by the time the mod is asked, so a prompt with
  a working cancel would be a prompt that skipped a trainer.
- **A door that shuts.** Nobody joins a battle that has already started, and an
  offer is taken exactly once — a second join, or one racing the first, finds
  nothing left to accept.
- **PARTY BATTLE**, directly under BATTLE on the menu you get by walking up to
  someone. Two parties, four trainers, and all four have to say yes; one no
  ends it for everyone. It refuses, by name and before anything reaches the
  wire, an opponent who is not in a party and a partner of yours who is not on
  this map — then the hub refuses the same things again, because a client's
  word is not a rule.
- **`PROTOCOL` 5 → 6**, in `src/Config.lua` and `server/lib/relay.js`
  together (and `server/package.json`'s version with them). Two branches
  that had never met each claimed 5 — one for the `fast` pace flag, one for
  the co-op vocabulary — so a client and hub could both say "5" and still
  be talking past each other. 6 is the first number that means both.

### Added — the battle itself

- **A real four-monster field.** `src/CoopSim.lua` is the 2-on-2 the engine
  does not have: four battlers out at once, an ordering over all four (not two
  independent pairs), a target chosen per action, and a side that loses only
  when **both** its trainers are out of mons. A speed tie breaks stably on slot
  index rather than a coin flip, because four clients have to agree and a
  per-pair roll gives four answers.
- **A target that falls mid-turn redirects.** Ordinary in a four-way field and
  near-impossible in a 1v1: if your partner knocks your target over before you
  swing, your move goes to whoever is still standing instead of fizzling.
- **The damage is the engine's, not a second copy.** Type effectiveness, STAB,
  the critical-hit shift chain, badge boosts, burn's attack cut, screens and
  the 217..255 random factor all come from `src/battle/Damage.lua`, so a mon
  hits for the same number in a co-op battle as in a wild one. Status,
  accuracy and turn speed likewise come from the engine's own modules.
- **Host-authoritative sync.** One client simulates and the other three replay
  the events it produces, fanned out by a new `mmo.coop_relay`. Four-way
  lockstep would need all four to consume the same RNG draws in the same order
  across four resolutions; the trade is stated plainly rather than hidden.
- **An NPC pair that plays.** A trainer's party is split across two slots, and
  each picks its strongest available move against whichever opponent is
  closest to falling.
- **Every move effect the game has, because none of them are reimplemented.**
  `src/CoopField.lua` is a `BattleState`-shaped object over the four slots
  whose `__index` chain ends at the engine's own `BattleState` — so the move
  that runs *is* `BattleState.performMove`, driving the real `move_effects`
  registry. Charge moves charge, Substitute absorbs, Hyper Beam recharges,
  Metronome calls, multi-hit hits, recoil recoils, Bide stores, stat stages
  move. The discovery that made it possible: `EffectRegistry`, `MoveEffects`
  and `StatusRegistry` never read `battle.player` or `battle.enemy` — they
  take `user` and `target` as arguments and ask the battle for the rest
  through about fourteen methods. Only the bookkeeping is pair-shaped, and
  only the bookkeeping is replaced.
- **All four battle commands.** FIGHT, ITEM, SWITCH and RUN, in the original's
  2×2 box. ITEM goes through the engine's own `ItemEffects.use`, so a potion
  heals what a potion heals and an item that refuses mid-battle refuses in the
  engine's words. SWITCH costs the turn, as it does in the original.
- **Exp, split between both winners, and priced on each player's own machine.**
  The host resolves the knockout but holds nobody's party except its own, so
  what crosses the wire is a *description* of the kill — what fell, at what
  level, and how many shared it — and every client runs the engine's own
  `Experience.apply` over its own live monster. That is what makes a shared
  knockout genuinely worth half each rather than full each, and it divides the
  stat exp the same way. Sending a finished number instead would have skipped
  all of it. Level-ups are announced like any other.
- **EXP.ALL works.** Holding one halves what the monster that fought takes and
  spreads the other half across everyone still standing, exactly as the
  original's second pass does — including the level-ups, the moves that come
  with them, and the evolutions they trigger for a party member that never left
  its ball. A fainted one shares nothing.
- **The trainer's picture, their music and their parting line.** The picture
  holds the field through the opening lines and steps aside before the first
  menu, rather than lingering over the monsters. Their battle theme plays
  through the engine's own picker, so a gym leader still gets a gym leader's
  music, and the victory theme answers it. What they say on the way down is
  said here, because the battle it was written for is the one this displaced
  and it would otherwise never be heard. Which theme it is comes from the
  engine's own `computeMusicKind`, not from a guess — so a gym leader keeps the
  gym leader's music and the rival's last fight keeps its own, off a badge
  table this mod has no business duplicating. The fanfare starts when the win
  is *decided*, so the defeat line and the parting line are read over it rather
  than after it, and it starts once however often the result is reached. The
  map theme is restored on the way out **win or lose** — a victory theme ends
  in a `sound_loop 0` and would otherwise follow the players into the overworld
  and play there forever. The rival's last fight is folded to the gym leader's
  jingle, because no build ships a `finalWin` song.

  *Unverified by ear:* this checkout ships no `data/generated/audio.lua`, so
  nothing plays here and the engine's own battles are silent too. What is
  asserted is the boundary — which song is asked for, and when.
- **`CoopSim.REPLACE` names the one action that is not a turn action.** A
  replacement travels down the same wire as a move, with `kind = "replace"`,
  and nothing in the vocabulary said so -- a bare string in one caller and an
  implicit default in another, next to a `KINDS` table that read as though it
  were exhaustive.

  It is named separately rather than added to `KINDS`, and that is the whole
  of the care needed: `KINDS` is what `resolveTurn` dispatches, so a "replace"
  reaching it would be handed to `runOther`, which has no branch for it -- the
  slot would silently do nothing for a turn instead of falling back to a move.
  Adding it would have been the regression, not the fix. A test pins that, and
  another pins that everything `KINDS` *does* claim is really dispatched: a
  kind in the allow-list with nowhere to go is the same bug from the other
  side.

  Naming it turned up a real one it had been hiding. A **duplicate**
  replacement -- a retry, or one that raced the first -- arrives for a slot
  that has already answered. Its kind was not in `KINDS`, so the fallback
  turned it into a *move* and filed it for that slot, overwriting whatever the
  player had actually chosen for the turn. It is now recognised and dropped.
- **Statuses are enforced, not just inflicted.** SING put a monster to sleep
  with full ceremony -- and it attacked straight through it, because the co-op
  sim called the engine's `performMove` without the per-turn gauntlet the 1v1
  wraps around it. The sim now runs the engine's own `statusInterrupt` through
  the field adapter before every move, and the whole original ritual falls out
  for free: "is fast asleep!" with the sleep counter ticking to "woke up!",
  the 63/256 "fully paralyzed!" roll, freeze that holds until a Fire-type hit,
  confusion's 50% "It hurt itself in its confusion!" with the authentic
  opponent's-screens glitch, flinch eating a second mover's turn (and
  surviving the turn-top clear for a recharging battler -- the Hyper Beam
  glitch), Disable's tick, and full paralysis preserving Fly/Dig
  invulnerability. Exact wording, Enemy-prefixes and onomatopoeia animations
  on all four clients, with no new string tables.
- **Three more real bugs fell out of that work.** Hyper Beam had been firing
  **every turn, free** -- the engine set `mustRecharge` and nothing read it; a
  recharge turn now recharges, keeps the flag on sleep/freeze/flinch per the
  original's asm, and spends no PP. Wrap/Bind/Fire Spin never held their
  victim -- the gate reads a mirror field the engine refreshes from the
  trapper just before checking, and the sim never refreshed it. And a
  Leech-Seeded battler's whole residual tick was being swallowed by a pcall
  (the seed heal indexed a nil opponent), silently dropping poison/burn
  damage that had already landed -- a desync vector; seed now drains to a
  recorded seeder, and the residual is structured so the throw is impossible.
- **A turn has a deadline, and it is the same honest number on every screen.**
  One idle player could lock the battle forever ("Waiting for ALPHA..." with
  nothing enforcing anything) -- and the only clock that existed made the
  *host* forfeit itself after waiting on somebody else. Now the host enforces
  one 60-second deadline per turn for every player slot including its own:
  at expiry every late slot has its first usable move auto-filed at the first
  living target (the owner's chosen policy -- the battle flows on, nobody is
  forfeited), everyone is told who "took too long!", and the wait line shows
  the missing player's name AND a countdown that all four clients start from
  the same event. The auto-pick is all-or-nothing so a slot with no legal
  action can never strand a half-filed turn, the clock stops while a turn is
  narrated or a replacement is being chosen, and the replayers' silence clock
  was raised above the deadline so a legitimately quiet minute no longer
  triggers resync noise.
- **The target picker is a vertical list** -- one opponent per row under
  "Attack who?", no more names clipped at the box edge -- and the field
  answers it: the hovered opponent draws on top of its partner, foe sprites
  draw at 0.85 (keyed to the layout's fixed foe slots, so a party-battle
  client never sees its own pair shrunk), and the hover cursor and animations
  share one anchor with the shrink so they still point at the monster.
- **The readout shows the status.** An enforced sleep used to be invisible
  between messages -- three lost turns with the only evidence long scrolled
  away, indistinguishable from a broken battle. The panel now carries the
  original's three-letter badge (SLP/PAR/BRN/PSN/FRZ) beside the name.
- **Five paper cuts from the first hands-on session, fixed together.**
  - **The "You have nothing to use!" flicker was worse than a flicker.** The
    last line of *every* message batch was wiped by the queue-empty
    fall-through after exactly one frame, input or none -- a one-line batch
    was never readable at all. The shown line now outlives the queue, a
    quarter-second dwell floor stops the same press that opened a menu from
    eating the message it produced, and the 1.6 s auto-advance is unchanged.
  - **Self-only moves skip "Attack who?".** The engine's own marker decides:
    a zero-power primary effect that never rolls accuracy against an enemy is
    self-targeting by construction, so Swords Dance, Rest, Recover, Light
    Screen, Reflect, Mist, Substitute and Focus Energy commit straight from
    the move menu. Growl-class status moves keep the picker (they aim at an
    enemy), and so do Haze, Conversion and Transform -- proven to read the
    chosen target even though the simple rule calls them self-only. Out of
    PP, the picker always opens: the sim substitutes Struggle, which hits.
  - **"Attack who?" lists both opponents** side by side with a cursor, like
    every other picker, instead of one name at a time.
  - **Every battle picker navigates as the grid it is drawn as**, with the
    engine's own semantics: UP/DOWN move vertically, LEFT/RIGHT horizontally,
    clamped at the edges, and the move grid holds position when an arrow
    points past the last move. Down from FIGHT now lands on SWITCH, right on
    ITEM -- the drivers were updated with it.
  - **The wait line never freezes at "(0)".** The countdown was the host's
    forfeit clock displayed on windows where nothing enforces it; when the
    missing player was the host itself -- deliberately unclocked at its own
    menu -- the counter died at zero and read as a hang. A countdown now
    appears only where a clock really enforces one; everywhere else the line
    names who has not acted yet ("Waiting for ALPHA..."), which was always on
    the wire -- every client hears every act, only the host used to listen.
    The host now broadcasts its own choice too, so the other three know it
    acted; a replacement answer is not counted as a turn action; and an act
    claimed for a slot its sender does not own marks nothing.
  - **The wait line no longer flashes between battle lines.** Dismissing a
    line leaves the box empty for one tick before the next is popped, and the
    reassurance fallback used to run in that gap -- so with a replacement
    pause overlapping a playing batch, "X is choosing... (n)" flashed for a
    single frame between every pair of lines. The box's text is now one
    testable decision (`boxText`): mid-batch, the gap draws the original's own
    empty page gap; the wait and spectator lines belong to a finished queue.
- **The battle now waits for its own effects.** The HP bar used to empty and
  the beaten monster used to vanish the moment a resolved turn arrived, with
  the attack animation and its text replaying over an already-dead field. The
  battle keeps two clocks and only one of them was ever allowed to exist on
  screen: sim truth (`mon.hp`, `sendOut`) still applies the instant a turn
  lands — signatures, the desync check and the host's resolution depend on it
  — but the *display* now advances only through the message queue, the way the
  engine's own battle does. Concretely:
  - the engine's HP-drain rows are no longer discarded by the adapter but
    emitted as `drain` events, in the engine's own order (after the hit's
    animation, before "It's not very effective...") and one per strike of a
    multi-hit move with the engine's own pinned stops;
  - the bar drains at the original's exact rate — `maxHP/96` per frame, one
    bar pixel every two frames — blocking the queue while it moves, floor/ceil
    rounding per the engine's own display helper, and deliberately **not**
    skippable, because the original's isn't;
  - a beaten monster stays on the field until its faint row plays, then sinks
    over 30 frames exactly like the original's slide-down, and only then does
    "X fainted!" print;
  - a monster replaced *in the same resolved turn* (an NPC KO — the sim sends
    the replacement out inside `resolveTurn`) still gets its full exit: display
    rows bind to the battler *object* rather than the slot, and a display
    shadow shows the outgoing monster until its `swap` row plays;
  - the last text line stays on screen while effects run, instead of the box
    going blank mid-exchange;
  - display and truth are re-aligned at every safe point (entering the command
    menu, after a resync, at the end), so a lost message can never wedge the
    screen — and a drain carries a frame budget and clamps its wire-sourced
    target into `[0, maxHP]`, so a malformed or hostile value cannot freeze
    the one animation that has no input escape. While closing that, the
    host-authoritative message kinds (`res`, `state`, `gone`) were gated on
    actually coming from the host.
  Old and new clients interoperate: unknown event kinds are ignored, so an
  unmodified client simply keeps today's instant display.
- **The assembled field is sanitised like everything else on the wire.** It
  was the one inbound payload that skipped `Wire`, and the least defensible one
  to skip it: the sender is another player's client, and that table decides how
  many monsters are on the field, whose they are, and what is drawn over them.
  `Wire.coopField` now checks the slot **count** (`buildField` only ever
  checked it on the sending side, so a modified host could send fifty), the
  **side** (an arbitrary third value makes "who may I attack" incoherent), the
  **name** (drawn on screen and put into the events other mods read), and the
  **party length** (unbounded, every faint is answered by another monster and
  the battle never ends). The host reads its own field back through the same
  door, so the shape it plays is provably the shape it sent.
- **The client no longer gives up on a four-way ask before the hub does.** Both
  used `COOP_ASK_TIMEOUT` with no margin, and the asker's clock starts when it
  sends while the hub's starts a round trip later -- so the client expired
  first, cleared its own ask and said "nobody answered", while the hub still
  held one. The player could then pick PARTY BATTLE again, have it dropped as a
  duplicate, and be left pressing a button that did nothing. The client now
  waits `COOP_ASK_GRACE` longer *and* tells the hub when it does give up.
- **A stale offer expires on the hub, not only on the client.** The partner's
  client forgot a received offer after `COOP_OFFER_TIMEOUT`; the hub held the
  waiting player's until they disconnected, so the two ends disagreed about
  whether the fight was still joinable and the player who was waiting waited
  on, told nothing. Both hubs now sweep it.
- **`CoopField.build` keys its cache on the engine it was built against.** It
  only asked whether a metatable had been built, so `F5` in dev mode -- which
  re-requires the engine's modules -- kept handing back one whose `__index`
  pointed at the previous `BattleState`. A hot reload was silently ignored
  inside co-op battles while every other path picked it up.
- **An item paid for on a turn that never resolved is given back.** The bag is
  debited at commit because only that client owns it, but a battle that ends
  before the turn resolves -- the host drops, the stall clock fires -- used to
  take the potion with it, having healed nobody.
- **"Once per session" for the unranked explanation now means once per save**,
  reset on `save.loaded`. It was process-scoped, so a player who loaded a
  different game was never told why a co-op trainer win paid nothing -- which
  is exactly the player who has not heard it.
- **The `battle` field in the co-op events is documented read-only**, in the
  README beside the snippet. It is the running battle rather than a copy, and a
  listener that writes to it desyncs all four clients.
- **Five message lines were running off the right edge of the box**, two of
  them added this release. The box is eighteen characters wide; a trainer name
  is up to ten, and `"<NAME> is choosing... (30)"` on one line was thirty. That
  is how a clipped line ships -- it looks fine for every short name anybody
  tests with. Found by looking at a screenshot from the run above, which caught
  *"trainer to send on"* with the last letter cut off. All five now fit, the
  wait line is split across two rows so a full-length name still does, and the
  suite measures them against the longest name the wire will carry rather than
  a convenient one.
- **A wait now says what it is waiting for, and the pause that blocks
  everything is on a shorter clock.** A player who has not answered a faint
  stops the whole field -- nothing resolves while any slot is awaiting -- so
  the other three sat in front of an empty message box for a full minute, which
  is indistinguishable from a battle that has hung. That ambiguity is exactly
  how the first wedged co-op battle got reported.

  Two changes. The replacement pause gets `COOP_CHOICE_TIMEOUT`, half the turn
  clock: a player still picking a move holds up one turn, a player who has not
  answered a faint holds up everything, and theirs is the easier decision of
  the two -- a short list and one button. And every client now names the person
  it is waiting for and counts down: *"CAL is choosing... (12)"*. Nothing is
  drawn for the first few seconds, because an ordinary turn has all four
  deciding at once and a clock flashing up every turn would be noise.

  When the clock does run out, the host sends out the next living reserve and
  the battle moves again -- and now the picker closes and everybody is told it
  was the clock: *"CAL took too long!"*. Closing it was previously left to the
  button the player never pressed, so the one who ran out of time was parked in
  a bench list for a slot that had already been filled, could not take their
  next turn, and had their eventual pick dropped as a stale duplicate. It
  closes on the *event* now, which is also what a client watching somebody
  else's timeout needs.

  **The four-client run now lets the clock actually expire.** DELTA is asked
  to send one out and simply does not answer; the run then asserts that the
  other three see the countdown naming DELTA, that DELTA's picker closes on its
  own, and that DELTA is told it was the clock. It waits for the *event* rather
  than sleeping a fixed number of seconds, so there is no copy of
  COOP_CHOICE_TIMEOUT out in the driver to drift. Writing it needed one
  correction worth recording: driving the stall from inside `drivePrompts`'
  `onStep` did nothing at all -- the loop answers the prompt regardless of what
  onStep returns -- so the picker was closed by the driver's own keypress a
  second later and the clock never ran. The run now asserts the close took at
  least ten seconds, which is what catches that.

  Making that possible needed the pause to be a fact the *whole table* knows:
  the `choose` event now marks the awaiting slot on every client rather than
  only on the host that set it, and sending a monster out clears it everywhere.
  Before, the three clients who did not resolve the turn had no way to tell a
  paused field from a running one, and so nothing to put on screen.
- **The LAN scenario now fights a co-op battle too** (`run-mmo-e2e.sh`). Every
  2-on-2 ever fought had been relayed by `server/lib/relay.js`; `src/Hub.lua` --
  the hub that runs *inside* the game when a player hosts -- has co-op handlers
  with unit tests and had never carried one turn of a real battle between two
  real clients. The two hubs are written to mirror each other, which is exactly
  the reason to run both: a mirror is a claim. The leg forms a party (the LAN
  scenario had never formed one at all), stages the same trainer on both sides,
  waits, joins, fights to a decision and asserts the field never drifted --
  `gaps=0 desyncs=0 resyncs=0` over the Lua hub, same as over the Node one.

  Writing it turned up that **the LAN run had been broken for a while**: it was
  changed to pick the host's port per run so two runs on one machine stop
  joining each other, and the guest was left dialling the old fixed
  `127.0.0.1:7788`. Every run failed three assertions that all read like a bad
  join code and none of which mention an address. The dial address is now
  derived from the port the host binds, and a pinned `MMO_JOIN_ADDRESS` naming
  a different port is corrected with a note rather than obeyed -- `.env.example`
  says so too, since the stale line came from there.

  One race also had to go: the guest comes off the RANK screen, and
  `closeToOverworld` gets out of a screen by pressing B -- so an invite landing
  mid-close was answered "no" by the button that was closing something else,
  and the party never formed with nothing on screen to say why. The host now
  waits for the guest to say it is standing still.
- **A co-op battle announces itself, and the announcement is worth hearing.**
  The engine's own `battle.started` / `battle.ended` never fire for one and
  cannot be made to: `battle.started` is emitted from `BattleState:enter`, and
  the trainer battle a co-op one displaces is taken off the stack before it
  ever enters; `battle.ended` is emitted from that battle's `finish`, which the
  co-op flow never calls. A mod may only emit `mod.<id>.*` -- that is what
  stops any mod forging an engine event -- so the pair is the mod's own,
  `mod.rby_mmo.coop_battle_started` and `…_ended`, and both are now documented
  in the README.

  The payload was the part that needed fixing. `kind` held the *slot count* --
  a number, under a name that reads like a category -- so a listener asking
  "is this a party battle?" got `4` and could only be wrong. It now says
  `"npc"` or `"party"`, alongside how many of the four are people, which slot
  this client is sitting in and which side that puts them on, whether this
  client is the host, the trainer being fought, and whether a win is worth
  points. Both fire on every client, each with its own seat.

  The four-client run now asserts it by *subscribing*, the way another mod
  would -- which turned up a second thing: the run had been watching
  `Runtime.emit` and reporting `started=0 ended=0`, because a mod's own events
  travel on the loader's bus and not the engine's. The events were firing all
  along; the test was deaf. The suite had the same hole from the other end --
  its mod stub had no `events` at all, so every announcement the mod has ever
  made was thrown inside the pcall that guards it and swallowed in silence.
- **A 2-on-2 against a trainer pays no ranked points, and now says so.** It
  never did -- `coopMatches` is only created on the four-human path -- but that
  was a decision nobody made: it fell out of the code shape, lived as an inline
  condition in two places, was asserted nowhere, and, worst, was never told to
  the player. Winning a battle and watching your rating not move reads as a
  broken leaderboard.

  It stays unranked, deliberately. Elo rates you against an opponent's rating
  and a trainer has none, so there is nothing for the curve to say. Inventing
  one from the trainer's party would be worse than silence: NPCs are an
  infinite, respawning supply, and the rematch discount -- the one thing that
  stops a rating being farmed -- is keyed on pairs of *players* and would never
  fire against a trainer. Two friends could grind gym leaders to the top of the
  board without ever meeting anybody.

  So the rule now lives in one place (`Coop.ranksPoints`), is read by both the
  code that files a result and the code that decides whether badges count --
  the same question, asked once -- and the battle **says why** on a win: *"No
  points for a 2-on-2 vs a trainer. Battle other people to climb the ranks!"*
  Once per session, because a rule explained is a courtesy and a rule repeated
  after every fight is a nag. The battle is still worth everything a trainer
  battle is worth: exp, badges, prize money, the defeated flag.
- **Badges reach the co-op battle they were earned for.** Gen 1 gives the
  player x9/8 on a stat per badge, and the engine fills a battler's badge set
  only when `makeBattler` is handed a save. A co-op battle is built by the
  host, and the host holds one save out of four -- so every battler was built
  with `nil` and **nobody's badges counted**: two players beating a trainer
  together hit weaker than either of them would have done alone, and nothing
  said so. The same shape as the item, move-learning and exp bugs before it.

  The badge set now travels with the party it belongs to -- read off the badge
  *rows* rather than a list written down here, so a mod that adds a badge is
  covered -- is sanitised on the way in like anything else off the wire, and is
  attached to the slot it came from. Every copy of the field is built from the
  same description, so all four clients still agree about how hard all four
  monsters hit.

  **Against another party, nobody gets them, and that is deliberate.**
  `BattleState.makeBattler` says so in its own comment -- "LinkBattle builds
  clamped copies with save=nil (no badge boosts)" -- so the engine's own
  human-versus-human battle gives neither side theirs. Handing them out would
  make a party battle a different game from a link battle, and would do it
  *asymmetrically*: the engine gates badges on `isPlayer`, which on a shared
  four-slot field is a fact about which side you stand on, so side A would get
  boosts and side B could not. Two parties meet on even terms, as two players
  already do.

  A critical hit still ignores badge boosts, exactly as it ignores stat stages
  -- `critIgnoresStages` is the faithful rule and a crit recomputes from
  unmodified stats. That is asserted too, so the next person to measure a badge
  through a forced crit and find it worth nothing has something to read.
- **A ranked 2-on-2 is rated as a team battle, not as two 1v1s paired by slot.**
  The old scheme matched first against first and second against second. It
  reused the whole rating machinery unchanged, which is why it was written that
  way, and it was arbitrary in the way that matters: nothing about a four-way
  says who fought whom. Both players attack both opponents, a move redirects
  across the pair when its target falls, and the side loses together. Slot one
  beating slot one was a fact about the order the hub happened to list them in
  -- and it produced answers nobody could defend. Listing the same two
  opponents the other way round, with the same four people, the same battle and
  the same result, moved three of the four ratings: 43/16/10 became 42/17/11.

  Each player is now rated against the **opposing pair's combined strength**
  -- the mean, which is what "the strength of the pair you beat" means and the
  standard answer wherever team ratings are kept. A strong player carrying a
  weak one is worth about the average of the two, and beating them pays
  accordingly, because that is who was on the field. One rated result each, the
  same Elo curve and the same K as a 1v1, so a co-op win is worth about what a
  win is worth.

  The rematch discount is per player and takes the **fewest** meetings they
  have had with anyone they just beat, noted on every cross pair. Four people
  running the same 2-on-2 all afternoon meet on all four pairs, so it bites
  exactly as it does in a 1v1 -- and two parties taking turns to win is the
  same meeting, discounted the same way. Bringing in somebody genuinely new
  means at least one opponent with no history, and that fight is worth its full
  value to everyone in it.

  Settlement is now unanimous **within** a side before it is read across
  sides -- two team-mates who cannot agree whether they won have not won
  anything -- and one unclaimed name anywhere in the four scores the whole
  battle nothing, because paying out the half that is claimed would rate a team
  against opponents whose ratings are not moving. All four new numbers are
  published, not just the winners'.
- **A player whose last POKeMON falls is a spectator, and the screen says so.**
  The field already knew: the host stops waiting on a slot that is down and
  files nothing for it. The *client* did not -- it kept offering the command
  menu, so that player picked a move, was dropped into a wait, and was asked
  again next turn, for the rest of a battle they were no longer in. A menu that
  answers nothing, offered over and over, reads exactly like a battle that has
  hung, which is how it was reported. Their side is still alive while their
  partner stands, so the right state is watching, not leaving.
- **The message box no longer sits blank.** With nothing to show it now says
  which of the two silences it is -- "waiting for the other trainers" or "you
  have no POKeMON left". An empty box is indistinguishable from a wedged
  battle, and that ambiguity cost a real investigation.
- **The pause after a faint is enforced by the field, not only by its caller.**
  A slot whose monster fell is empty until its owner says what follows, and
  `resolveTurn` now refuses to resolve while any slot is awaiting -- so a
  second caller cannot spend three people's moves on a field that is about to
  change, or hand the side that is one monster down a free turn.
- **The whole faint lifecycle is now covered, headless and with four real
  clients**: a monster that falls with team-mates left stops the battle and its
  owner is asked at once; nothing else resolves while that question is open;
  answering it releases the field; a monster that falls with nothing left stops
  nothing and its trainer simply watches; a side is beaten only when **both**
  its trainers are; and a fainted POKeMON is never put back on the field --
  including when the index naming it arrives off the wire, where `replace`
  substitutes a living one rather than reviving the dead one.
- **The four-client run gives every slot and every bench a different species.**
  Each player's second POKeMON used to be their partner's first, so a bench
  monster coming out after a faint looked exactly like the monster that had
  just died coming back. That cost an investigation and was never a fault. With
  eight distinct species the run now watches every slot and fails if a species
  ever stands again after being seen at zero health.
- **`mmo.coop_relay` fan-out is tested on the node side** (`server/hub.test.js`,
  now 98 checks). The whole of a 2-on-2 rides this one message, and the hub
  never reads a byte of it -- so routing is the entire contract, and every way
  of getting it wrong is quiet. Forward to too few and one player's screen
  silently stops matching the battle; to too many and somebody outside the
  fight is fed turns for a battle they are not in; echo it back to the sender
  and every client applies its own turn twice. None of those close a socket or
  log an error. Driven the long way round over real TCP -- two real parties, a
  real four-way ask, real agreement -- because the group being fanned out to is
  built by that flow. It asserts that a turn reaches all three others and
  nobody else, that the payload is forwarded byte for byte, that the fan-out is
  symmetric in both directions across the party line, that a player in no
  battle cannot inject a turn into one, that an over-deep payload is dropped
  without dropping the player, that one goodbye closes the group for all four,
  and that a two-player NPC pairing routes through the same rule. Verified by
  sabotage: echoing to the sender, fanning out to the whole hub, skipping the
  shape check, and never closing the group each fail it.
- **The replay contract is now asserted, turn by turn.** The most important
  invariant in a host-authoritative design -- one client resolves, the other
  three apply what it says happened -- had nothing checking it, which is why
  every protocol-level fault this feature has had survived so long. The suite
  now runs a second field beside the host's and puts the host's own events
  through **`CoopBattle.playEvents` itself**, comparing `signature()` after
  every single turn. Driving the real replay path matters: a hand-written copy
  of "what a replayer does" would agree with itself forever while the shipped
  code drifted out from under it. Covered: four humans trading blows, the same
  battle seen from a seat on the other side, a switch, a status move that moves
  no HP at all, a two-turn charge move, Struggle's recoil landing on the
  attacker, an NPC pair whose moves only the host ever chooses, a faint and the
  replacement that ends the pause, a forfeit mid-battle, and a battle run all
  the way to its verdict. The wire either side of it is checked too -- that the
  host applies a non-host's replacement instead of queueing it, that it refuses
  one sent for somebody else's slot, and that a re-sent field is addressed to
  whoever asked. And the harness is checked for teeth: one damage event dropped
  on the floor must be caught, or every green run above means nothing.
- **Four real clients now play a party-versus-party battle end to end**
  (`tests/drivers/run-quad-e2e.sh` + `mmo_quad.lua`): a real Node hub and four
  real LOVE instances form two parties, refuse a 2-on-2 once, agree to one, and
  fight it to a scored decision. Everything four-handed had lived only in
  headless tests, where the four "clients" are four tables in one process. It
  found three real faults on its first three runs, none of which two clients
  could reach:
  - **Replayers never saw damage.** The engine's move pipeline, reached
    through `CoopField`, writes HP straight onto the monster and drains only
    text and animations, so a turn announced nothing about what it had done.
    The other three clients' HP bars only moved when the desync check hauled
    them into line once a turn -- a repair mechanism doing the protocol's job,
    which looked right from two clients while every replayer sat a whole turn
    behind. A turn now announces the HP of every slot it changed, whatever
    changed it.
  - **A non-host's replacement deadlocked the battle.** When a monster faints
    its slot is *awaiting*, and nothing resolves until it has sent the next one
    out. The choice arrived down the ordinary action wire, so the host queued
    it as a turn action and asked itself to resolve -- which it refuses to do
    while anything is awaiting. The pause waited on itself, and every non-host
    player whose monster fainted froze the battle for all four until a stall
    timeout picked for them a minute later.
  - **An empty target picker had no way out.** While a slot is awaiting a
    replacement it counts as down, so when both opponents faint in the same
    turn there is a real window with no legal target. FIGHT opened the picker
    on an empty list, and the early return that guarded it swallowed B as well
    -- a cursor pointing at nothing that no key escaped. The picker is now
    refused with a sentence, and backs out on its own if the list empties while
    it is open.
  - Plus a **resync storm**: the host's snapshot was fanned out to all four, so
    one client falling a message behind rewound everybody's sequence, which
    read as a gap, which made them ask too. The answer is now addressed to
    whoever asked.
- **The trainer's id travels with the assembled field.** Only the player who
  walked into them holds the record; anyone who joined by answering an
  invitation has never seen it, and was fighting a nameless trainer — the plain
  trainer theme where the host heard the gym leader's, and an AI with no class
  to reason from. The field now names the trainer and every client resolves the
  record against its own data, through the same sanitiser a player id passes:
  an id that is not id-shaped is refused rather than used as a key, and one
  this build has no record for leaves the battle faceless rather than guessing.
- **RUN and a thrown ball are refused — which is the complete behaviour, not a
  missing one.** A co-op battle is always a trainer battle, and Gen 1 lets you
  do neither in one. Both are refused in the game's own words, read from its
  text table. A ball is recognised from the item record's own `ball` field and
  the `balls` registry rather than a hardcoded list of the five vanilla ones,
  so a modded ball is blocked too.

### Added — the whole battle, and the whole encounter

- **The prompt now appears in front of *every* trainer.** The mod stopped
  trying to intercept the battle and started watching for it: both ways a
  trainer battle begins end in `game.stack:push(battle)`, so the prompt goes
  **on top of** the battle that just arrived. A `StateStack` only updates its
  top, so the engine's battle sits underneath completely untouched — which is
  why BATTLE ALONE costs nothing but closing a menu.
- **The full post-battle flow, because the engine's own battle runs it.** The
  co-op path holds the battle object it displaced and hands it the result, so
  `onFinish` does everything it always did: the defeated-trainer flag, the
  victory rewards and badges, **the whiteout when your party is wiped**, and
  the script that has been waiting in front of the trainer. None of it is
  reimplemented.
- **Battle animations**, through the engine's own `AnimPlayer`, translated
  onto the slot that actually acted — the trick `WideBattle` uses to move an
  animation between anchors it was not authored for.
- **A readable four-monster field**: pairs pushed to the outside edges, a
  status strip per battler, a cursor on your own monster, and the target
  cursor landing on the monster it means rather than only on a name.
- **`mod.rby_mmo.coop_battle_started` / `coop_battle_ended`**, so other mods
  can see a co-op battle. Deliberately *not* `battle.started`/`battle.ended`:
  the loader namespaces `mod.events:emit` to `mod.<id>.*`, and that rule is
  what stops any installed mod forging an engine event.
- **Ranked co-op.** A party battle is reported by all four players and scored
  only when all four agree, as two ordinary matches paired by slot — so the
  Elo curve, the rematch discount and the claimed-name check all apply
  unchanged, and every player gets exactly one rated result.

### Added — running away, and coming back from a loss

- **RUN asks your partner first.** In a party-vs-party battle, picking RUN
  commits nothing: your partner gets a yes/no box in the battle itself. Yes,
  and the whole party flees — the battle ends for all four, the runners take
  the loss and the opponents the win, scored like any other result so running
  at match point buys nothing. No, and you are back at the command menu with
  the turn still yours. Against an NPC trainer the answer is still Gen 1's:
  *"No! There's no running from a trainer battle!"*
- **The box opens on NO, behind a settle floor.** It appears at the exact
  moment everyone is holding A through the turn's messages, so the first
  press cannot confirm it and the cursor starts on the harmless row. The one
  irreversible confirmation in the battle is the one you have to aim at.
- **An unanswered partner never hangs the battle.** The prompt lives under
  the same 60-second turn deadline as everything else; when the clock fires,
  silence counts as a no on every screen at once. A partner who has left the
  battle is not asked at all — a party of one flees on its own say-so.
- **Losing blacks you out, the way the game always did.** Every player whose
  party lost — or who walked out of any co-op battle with nothing left able
  to fight — gets the whole vanilla ritual: party healed, money halved, and
  the warp to *their own* last POKéMON CENTER. Against an NPC the engine's
  own `afterBattle` runs it (the co-op result said `"loss"` where the engine
  listens for `"lose"`, so the ritual had never once fired — found because a
  freshly beaten party was still walking around at 0 HP). A party-vs-party
  battle has no engine battle to hand the result to, so the mod performs the
  same ritual itself — and holds the warp until the last menu (a move to
  forget, an evolution) is off the screen, because a POKéMON CENTER arriving
  under an open question would take the question with it.
- **A win is still a win, even carried out.** A player whose side won while
  their own two monsters fell gets the heal and the trip to the CENTER, but
  the trainer is still marked beaten and the victory script still runs — one
  player's world was quietly diverging from their partner's otherwise.
- **A party with nothing able to fight cannot be battled.** The host checks
  the four parties at the moment it builds the field — the first moment the
  truth exists on any machine — and calls the battle off for everyone
  instead of starting it. Only the host's word can do that: an abort (or a
  field) claimed by anybody else is dropped, because a battle-wide
  declaration from a peer is a forgery by definition.
- **You cannot challenge your own partner.** The PARTY BATTLE row is simply
  not offered on your own teammate — there is nothing to fix, so there is no
  sentence to read — and the client refuses it besides. Asking used to
  soft-lock the asker for seventy silent seconds, because the hub dropped
  the request without answering.
- **The "Asked … for a 2-on-2 battle." box dies with the ask.** It used to
  get buried under the battle screen and resurface when the battle ended,
  announcing an invitation everyone had already answered. It is now taken
  down the moment the ask resolves — and only ever itself, never a prompt
  that arrived on top of it.
- **A lost message no longer freezes a battle at "(0)".** The freeze the
  countdown work left behind: a client that missed one packet — in either
  direction — sat in "waiting" forever, its own recovery clock reset by
  every keypress anyone else made. A stuck client now asks the host for the
  field once, past a grace the host's own deadline gets first; the answer
  hands back the menu, returns any ITEM already paid for, and the silence
  clock listens only to the host it is supposed to be timing.

### Known

- **Prize money and evolution, both of which needed carrying across.** The
  engine pays a trainer's prize from inside its own battle screen, so a battle
  it did not run pays nothing — the co-op path pays it on the way out, at the
  engine's own rate (`baseMoney` × level), for the strongest monster the
  trainer had. And `afterBattle` offers evolutions to whichever mons *the
  battle* recorded as having levelled, so the co-op battle's list is handed to
  the displaced one before its result is.
- **No move learning on a co-op level-up.** A mon that levels gains the level,
  the stats and its evolution check, but the "wants to learn" prompt lives
  inside the engine's own battle screen and a mod-owned battle does not run it.
  The move is not lost — it can still be learned from an item or by levelling
  again in an ordinary battle.
- **No prize text, trainer pic, intro or battle music in a co-op battle.**
  The screen is the mod's, and it draws the field, the menus and the messages
  rather than the whole theatrical frame the engine puts around a 1v1.
- **The host decides.** A modified host could resolve a turn wrongly. That is
  the same trust the engine's own host-authoritative link branch already
  takes, one player wider.
- **Ranked co-op scores a party battle as two matches paired by slot.** Every
  player gets exactly one rated result, but which opponent you are paired
  against is decided by slot order — nothing about a four-way says who fought
  whom. A 2-on-2 against an NPC scores nothing, since there is nobody to rate.

## [0.6.3] - 2026-08-05

### Fixed

- **Your name is no longer "taken" by a ticket you never got to keep.** The
  claim ticket lived only inside the game save, and the save is written when
  the player saves — so quitting to the title and pressing CONTINUE without
  having saved threw the ticket away, and the next connection was told its own
  name was taken, permanently. Two repairs, one per side of the wire. The
  client now banks tickets in a small file of its own
  (`rby_mmo_rank_tokens.json`, one entry per hub and name), written the moment
  a ticket is granted, so it survives CONTINUE, a relaunch, and a save that
  never happened; the copy in the save file is still honoured. And the hub now
  treats a claim as *provisional until proven*: a name whose ticket has never
  been shown back and has never scored a battle is re-issued to whoever is
  actually connecting under it, instead of locking out its own owner after a
  lost welcome or a hub restart. A name that has scored — or whose owner has
  returned even once — is protected exactly as before; the anti-theft rule
  gives nothing away, because an unproven, unscored claim protects nothing
  worth stealing. A claim is also written into `ranking.json` the first time
  it is *proven*, not only when a battle settles, so a restart no longer
  silently reopens a name whose owner has been back since the last scored
  match. (An unproven one is deliberately not written: it is a claim the hub
  hands to whoever connects next by design, so a row for it would be a file
  rewritten once per hello and worth nothing on the way back in.)
- **…and a name somebody is standing in cannot be taken.** The rule above
  reads board state, which cannot see that the holder is *connected right
  now* — so a second player typing a name already in ranked use (two copies
  that never changed the default trainer name is enough) would have taken the
  claim, and the first player's next win would have landed on it. A live,
  ranked holder now refuses the transfer exactly as a proven or scored claim
  does. A battle is likewise scored into the claims it started against or not
  at all: a claim that changed hands between the first turn and the last
  report drops the settlement rather than paying somebody else's name.
- **The two claim implementations agree on what a ticket hash is.** The
  Lua-hosted hub accepted a stored hash of any length where the dedicated hub
  required exactly 64 hex characters; both now require 64.

### Changed

- **`filesystem` joined the declared permissions**, for the ticket file above.
## [0.6.2] - 2026-08-04

### Fixed

- **Other players cannot stand in your way any more.** An avatar was an
  ordinary runtime NPC, and the engine counts every one of those as solid, so
  a friend idling on a doorway, a staircase or a cave mouth sealed it — you
  pressed into them and the step was simply refused, which also meant the
  warp on that tile never fired. The same refusal was quietly costing ledge
  hops and boulder pushes their landing tile. Avatars are now marked
  `passable`, the flag the engine already uses to keep the Pikachu follower
  out of the player's path, so every occupancy check skips them and you walk
  straight through whoever is standing there. Genuine NPCs still block you as
  they always did, and the crowd cuts both ways: the town's own wanderers now
  walk through remote players rather than being penned in by them.
- **You are always the one in front.** When two characters share a tile the
  overworld had no answer for which draws on top — it sorts by pixel depth,
  the two are equal, and the winner changed from frame to frame, so your own
  trainer flickered in and out from behind someone else's. Avatars now sort a
  hundredth of a pixel further back, which decides the tie every time: your
  character draws over theirs, deterministically. That hundredth is invisible
  because it never leaves the sort — the renderer and the nameplates are
  handed the true pixel back, so nobody moves so much as a pixel for it. The
  offset is applied only on whole-pixel frames, so a player standing still
  does not creep up the screen, and everything it wrote is taken off the NPC
  when the avatar despawns, from the table this mod kept rather than one the
  engine will not hand back once you have left the map — the engine reuses
  those tables, and residue would come back as a vanilla character you could
  walk through.

## [0.6.0] - 2026-08-04

### Added

- **Two characters of the mod's own: `NIRE` and `NIRE HOOD`**, drawn by
  [Mirasein](https://www.mirasein.me). Until now
  every character this mod offered was one the ROM already carried — it read
  the sprite catalog and never wrote to it. These are the first entries it
  puts there itself, as original art shipped with the mod, and they are
  registered in the engine's own record shape (`image`, `frames`, `walker`)
  so nothing downstream had to be taught about them: the CHARACTER screen
  lists them because it walks the catalog, a peer wearing one draws because
  the avatar layer looks the id up in the catalog, and the trainer card
  portrait falls out of the same walking sheet as everyone else's.
- **They go further than a borrowed character can.** A ROM character is a
  16x96 walking sheet and nothing else, which is why wearing `COOLTRAINER`
  has never changed what you look like in a battle. These ship the other two
  pics as well, so while you are wearing one the game draws *you* as them:
  the battle back pic, the trainer card, Oak's intro and the Hall of Fame.
  That rides on the engine's `player.sprite` hook — the one seam over
  `field.playerPics` — rather than on anything reaching past the mod API.
- **A mark on the two rows that are the mod's own.** The CHARACTER list is
  36 names the ROM carries and two it does not, and nothing on the row said
  which was which. They now carry `▷` in the cursor's own column — the
  engine's own hollow arrow, one glyph, nothing shifted, so
  `MIDDLE AGED WOMAN` still starts where every other label starts. The mark
  yields on the row the cursor is actually on, because they share that cell
  and two triangles stacked in it would read worse than one.
- **Worn, not merely chosen.** The pics follow the same rule the walking
  sprite already followed: they apply between joining a game and leaving it,
  and a single-player game you never connected in draws exactly what vanilla
  draws. `mod.exports.wornLook()` is the new answer to "what is actually
  being worn right now", next to the existing `myLook()` for "what was
  picked".

### Notes

- `affects_link` stays `false`. `sprites` and `battle_sprite_scales` are not
  link registries, and the suite still asserts the link surface is
  byte-identical with the mod installed — two players, one with these
  characters and one without, still link.
- The back pic is 48x48 against the 32x32 the engine sizes a trainer back
  for, so it ships a `battle_sprite_scales` entry of 64/48. Without it the
  pic would draw half again too tall and stand in the text box.
- Shade 0 of an overworld sheet is transparent on real hardware and in this
  engine, so the handful of white pixels inside these walking frames read as
  transparent rather than white — the same rule every ROM sprite is drawn
  under.

## [0.5.0] - 2026-08-04

### Added

- **Hold B to run.** Hold the B button on foot and you move at bike speed —
  half the frames per tile, the same 2× the Running Shoes gave Gen 3 — with
  no bike and no menu. It hooks `movement.speed` and halves whatever `frames`
  the engine hands it rather than hardcoding a number, so a data pack that
  changes walk or bike speed keeps its own numbers, just halved. It turns
  itself off the instant you're on the bike or surfing — Cycling Road's own
  held-B brake already means something there, and running only ever checks
  "not those two" before it does anything at all.
- **Remote players run too.** A running player's avatar steps at the same
  8-frames-a-tile the bike already gives NPCs on everyone else's screen —
  one more field on the per-step write that already moves `x`, `y` and
  `facing`, set the same way the Pikachu follower speeds itself up. `fast`
  rides `mmo.move` and every presence snapshot, taken strictly (only a
  literal `true` counts, so both hubs read the same bytes the same way) and
  threaded straight through `Roster:move` itself rather than living beside
  it — the exact shape of bug parties shipped with, not repeated here.
- **And bikes finally ride like bikes on other people's screens.** The flag
  says *fast*, not *running*, so a step earns it by being sprinted **or** by
  being taken on the bike — both cost 8 frames a tile, so one boolean carries
  both. Cycling has been on the wire as walking since the first version of
  this mod: a remote cyclist's avatar plodded at 16 while their real player
  covered tiles at 8, shed roughly four tiles a second, and got yanked
  forward by the resync teleport every couple of seconds for the whole ride.
  Cycling Road is watchable now.
- **`B TO RUN`, on by default**, next to `BUBBLES` in the options list. Cheap
  and reversible: turn it off and B goes back to meaning nothing everywhere
  running would apply, since the one place held B already meant something —
  the bike's own brake — is precisely where running has no effect anyway.

### Changed

- **`PROTOCOL` 4 → 5**, in `src/Config.lua` and `server/lib/relay.js`
  together. Nothing already on the wire changed shape, so an old client still
  parses everything a new hub sends — but both hubs rebuild their broadcast
  from a fixed field list, and a protocol-4 hub has never heard of `fast` on
  `mmo.move`: it would drop the flag silently rather than error on it, and
  every remote sprinter and cyclist would look like they were walking,
  forever, with nothing on screen saying why. A refusal naming both versions
  beats that quietly — the same call ranked PVP made one version ago.

## [0.4.0] - 2026-08-04

### Added

- **Ranked PVP.** Every link battle is scored, on the hub, for both players.
  A win adds points and a loss takes them away, never below `0` — and how
  many depends on who you beat: Elo's own curve, so turning over somebody 300
  points above you is worth 27 and beating somebody 300 below is worth 5.
  Hunting the weakest player in the room pays almost nothing, which is the
  anti-farm rule stated the way Elo already states it.
- **A rematch discount, because Elo alone does not close the loop.** Two
  friends can trade wins forever and each collect the fair price of an even
  match, so a pairing already played inside the hour is worth half, then a
  quarter, then nothing — counted in *both* directions, so alternating wins
  does not reset it. Nobody is stopped from playing their friend; the sixth
  rematch of the hour simply is not worth points.
- **A result needs two voices.** Both games report how the battle ended and
  the hub scores it only when the two reports agree. One side claiming a win
  is worth exactly nothing, a retraction cannot manufacture agreement (the
  first answer from each player stands), and a bystander cannot vote on
  somebody else's battle. What that leaves open is written down rather than
  papered over: a dropped link is a draw for the side still standing — the
  engine's own `LinkBattle` ends one that way — and a draw scores nothing, so
  quitting mid-battle avoids the loss. Believing one side alone would be the
  larger hole, since anyone could then mint wins against a player who never
  connected.
- **`RANK` on the MMO menu**, under `MY PROFILE`: the top ten, best first, as
  `[place] [character] [name] [points]`. The character is the player's
  portrait rather than their character *label*, because a label runs to
  seventeen glyphs (`MIDDLE AGED WOMAN`) — the whole row on its own — so the
  row shows the art the trainer card already draws. That costs the row its
  height, so six rows are on screen at once and the list scrolls with up and
  down, with a `1-6 OF 10` footer saying which part of it you are looking at.
  Players on `0` are not listed: everybody starts unranked, and the board is
  something you get onto by winning.
- **A `RANK` row on the trainer card**, on both cards at the same height, so
  what you check before showing yourself off is what everybody else is
  reading. It shares the badge row, right-aligned against the border: the
  card holds seven rows at this spacing and all seven were spoken for, and
  `BADGES/8` is the one that leaves most of its row empty. Points ride with
  presence rather than with the card, so the number is live rather than a
  snapshot of whoever joined an hour ago.
- **`ranking.json`, beside the dedicated hub's `config.json`.** A hub that
  forgot every rating when it restarted would not be a ranking. A file of its
  own and not a section of the config: that file is the host's to edit and
  the CLI rewrites it whole, so a hub writing scores into it would race their
  edits — and a season is state, not configuration. Written whole and renamed
  over, debounced the way credential counts already are, so a player is never
  waiting on a filesystem. A corrupt file is named and then treated as a
  fresh season; a leaderboard is not a reason to take a hub off the air.
- **A claim ticket, so a rating belongs to a player and not to a nickname.**
  Ratings have to be keyed by trainer name — keying on the connection id
  would reset everybody's on every reconnect — and a name is typed, not
  proved, so on its own it meant anyone who knew yours could put your rating
  on and spend it. The first time a hub sees a name it now mints a 16-byte
  token, sends it once in the welcome, and keeps only its SHA-256; the client
  stores it per-hub in `mod.save` and presents it on every later hello.
  Somebody typing a claimed name without the ticket is admitted and plays
  normally, scores nothing, and cannot move the holder's rating — the `RANK`
  screen says so outright rather than leaving them to infer it from a zero.
  Not thrown out, deliberately: a friend who lost their save should not lose
  the hub. It is a claim ticket and not an account — it lives in a save file
  and crosses the same unencrypted link the join code does — and the README
  says exactly that.
- **`mod.exports.points`, `.ranking`, `.requestRanking` and `.isRanked`**, so
  a mod that wants a leaderboard of its own reads this one instead of
  inventing a second scoring system.

### Fixed

- **The character on a trainer card no longer stands on the row beneath it.**
  The portrait is 16px drawn at 2x from y=56, so its last row was y=87 and
  the badge row began at y=88: no overlap, and no gap either, which read as a
  rendering fault once that row grew a `RANK` value on the right. It moved up
  four pixels, which also centres it better against the two rows it belongs
  to. The leaderboard rows had the same crowding — four columns wanting
  exactly the eighteen glyphs a row has — so they now spend the slack on
  gaps and trim a name only when a four-figure rating leaves no room, which
  `Ui.nameRoom` decides and the suite pins.

### Changed

- **`PROTOCOL` 3 → 4**, in `src/Config.lua` and `server/lib/relay.js`
  together. Nothing was removed and an old client still parses everything a
  new hub sends, so the breaking direction is the other one: a protocol-3 hub
  has never heard of a battle result or a leaderboard request, so a newer
  client would report every match into silence and open a `RANK` screen that
  never fills, forever, with nothing on screen to act on. A refusal naming
  both versions is the better failure — the same reasoning parties moved the
  number for one version earlier.
- **`server/package.json` is 0.4.0**, which is also the version
  `manifest.json` carries — `server/config.test.js` asserts they match.
- **The end-to-end run now leaves and comes back.** The claim ticket is four
  files deep — the client stores it under the address it dialled, reads it
  back for that same address, puts it on the next hello, and the hub matches
  it against a digest it loaded rather than the token it minted — and none of
  those links fails loudly: the player is simply not scored any more, quietly,
  under their own name. So the guest now LEAVEs, rejoins through the real
  menus, and asserts it is recognised on that *second* connection, where the
  name is already claimed and only a ticket that survived the whole round trip
  can produce a yes. `guest_left_game`'s patience grew to match the extra leg.
- **Screenshots recaptured out of the end-to-end runs**, the way the rest of
  them are: `mmo-menu.png` (there is a `RANK` row now), `trainer-card.png`
  and `my-profile.png` (both carry the score), plus `rank.png`, which is new.

## [0.3.0] - 2026-08-03

#### Added
- **Parties.** You and one friend, agreed to explicitly and visible from
  everywhere: on the **TOWN MAP** their character stands at the city they are
  actually in with their nickname over it, in the world their nameplate
  carries a leading `▶` so you can pick them out of a crowd, the `PLAYERS`
  list marks them `PARTY`, and a new `PARTY` row on the MMO menu
  holds the members list, a chat scope that reaches them wherever they are,
  and the way out. Two members is the whole design rather than a first step
  towards six — the rules that make it feel solid all follow from the pair,
  and `Config.PARTY_MAX` argues that out where the number is.
- **`INVITE`, on the menu you already get by walking up to somebody and
  pressing A** (and from `PLAYERS`, which opens the same menu). The row is
  present only when a party could actually be formed — neither of you
  already in one — because the hub would refuse it otherwise, and a button
  whose usual answer is "no" is worse than no button.
- **Your party member on the TOWN MAP.** Open the full Kanto map and their
  character is standing at the city they are in, nickname above it, moving as
  they travel. The overworld can only ever show the room you are in; this is
  the screen that answers *where are they*, and it already existed — the mod
  reads the screen's own `mapId → cell` index, so a member indoors shows at
  the town the building is in and a map with no square on the map places
  nobody rather than guessing. Party members only: every player on a busy hub
  drawn at once would bury Kanto under characters. The Pokédex `AREA` view is
  the same screen class and is deliberately left alone — it is asking a
  different question — while the `FLY` picker is not, because knowing where
  your friend is while choosing where to go is the point.
- **A `party` chat scope.** No radius and no name to type: it reaches the
  other member wherever they are in the world, is tagged `[P]` in the log,
  and bubbles over their head the way `NEARBY` does. That is the same rule
  and not an exception to it — a bubble is only drawn in the game of
  somebody who received the line, and a party line goes to the party alone.
- **The members list opens a trainer card, including your own.** The roster
  is deliberately every player *but* you, so `Client.ownCard` builds yours
  from the save rather than looking it up.
- **`Overlay:state()` now reports the nameplate text each frame committed**,
  not just which drawing path it took, so the two-instance driver can assert
  what a plate actually says instead of inferring it from a screenshot — and
  can check every glyph of it against the real extracted charmap.
  That check earned itself immediately. The party marker started life as a
  `*`, and **the font has no asterisk**: `Font.draw` draws nothing for an
  unmapped character while `Font.width` still advances eight pixels for it,
  so it rendered as a plate one glyph too wide with a blank hole at the
  front, and passed a full end-to-end run before anyone looked at the
  pixels. It is `▶` now — the game's own cursor glyph, which the extracted
  font genuinely carries, and which costs one glyph of plate where brackets
  cost two. The guard stays: the trap belongs to anything that ever reaches
  a plate. It is also three bytes of UTF-8, which turned up a byte-counting
  width cap in the corner-list fallback that had been quietly wrong for as
  long as every name was ASCII; it cuts on glyph boundaries now.

### Changed

- **`PROTOCOL` is 3.** Nothing was removed, so an older client's messages
  would all still parse — but the failure that mattered runs the other way:
  against a protocol-2 hub an invite and a party chat line are a type and a
  scope that hub has never heard of, and its handler table answers an unknown
  type with silence. A player pressing `INVITE` and watching nothing happen,
  forever, is a worse sentence than a refusal that names both versions. Hub
  and mod must be updated together.
- **Presence carries whether a player is in a party**, never which one. It is
  the only part anyone outside that party needs — it is what gates their
  `INVITE` row — and a party id on every presence would let any client in the
  game map out who is travelling with whom.
- **Either member leaving ends the party for both.** At two people there is
  no party left to continue, and a party of one that still offered a members
  list and a chat scope with nowhere to send would be worse than none. The
  same is true of a member who disconnects.

## [0.2.5] - 2026-08-03

Not 0.2.3, which this branch originally claimed: `v0.2.3` and `v0.2.4` were
already tagged on `main` for the two fixes at the end of `Fixed` below, and
neither bumped `manifest.version` — which stood at 0.2.2 while two releases
went out on top of it. The first of them left no entry here at all and the
second left its notes under `Unreleased`. Both are written up below, under
the first version number nobody has used, which is what makes the heading
and the manifest agree again. Same slip as 0.2.1, recorded the same way.

### Added

- **`MY PROFILE` on the MMO menu.** Every other trainer's card was one A
  press away and your own was nowhere, so the one card you could not check
  was the one being read about you. It opens the same screen the `PROFILE`
  row opens for a peer, with the same rows at the same heights — what you
  look at here is literally what they see. It sits under `SAY`, so the rows
  people already reach for by muscle memory have not moved.
- **A `MONEY` row, on your own card only.** It is on the vanilla trainer
  card, and the reason it is absent from a peer's — somebody else's wallet
  is not this card's business — does not apply to your own. `Wire.profile`
  still refuses to carry money, so it cannot arrive from the network: a card
  holding a money value is necessarily the local one, which is what the
  screen keys off.

### Changed

- **`docs/screenshots/mmo-menu.png` recaptured, and `my-profile.png` added.**
  Both out of the end-to-end run, the way the rest of them are, so they are
  the build rather than a drawing of it. The menu shot had gone stale the
  moment the row landed — and it shows the box growing to fit `MY PROFILE`
  and nudging itself back on-screen, which is `Menu` sizing itself, not a
  layout that was hand-placed.

### Fixed

- **The trainer card drew names straight through the portrait.** `LOOK/` plus
  a character name was rendered at the same height as the art, where only 12
  characters fit, so anyone wearing one of the six longer characters was
  shown as `LOOK/COOLTRAI` with the rest under their own picture. `NAME/`
  had the same fault and needed a 9-character name to show it. Both rows are
  ones the *player* fills in, so neither can sit beside the art: the portrait
  now sits beside `IDNo` and `TIME`, the only two rows whose width their
  format strings bound. The character moved to a full-width row of its own
  and lost the `LOOK/` prefix — at 17 characters the longest name in the
  catalog *is* the whole row, so no prefix fits every case, and one that
  appeared only on short names would change the card's shape per character.
  Under the trainer's own name it reads the way the original prints a class
  before one. Both cards change together, so they still match row for row.
- **`TIME` on a trainer card always read `0:00`.** The card was built from
  `save.playtime`, and the engine's field is `save.playTime` — so the value
  was never there to send, and every peer's card claimed a brand-new file no
  matter how long they had played. The camelCase key is now read, with the
  old spelling still consulted so nothing that wrote it is discarded.
- **`client:playerName(game)` and `client:profile(game)` lost their
  argument.** Both were declared to take `game` directly while the menus call
  them with a colon, which puts the module table in that slot. `playerName`
  degraded to `PLAYER` for anyone who never opened the character creator,
  instead of falling back to the save's trainer name. Both now use the same
  `arg1` shim the rest of the module's entry points do.
- **The unread-chat marker drew nothing at all.** The row read `CHAT*`, and
  the font extracted from the ROM has no glyph for `*` — `Font.draw` draws
  nothing for a character it cannot map while `Font.width` still advances
  8px for it, so the row rendered as `CHAT` followed by a blank column that
  looked like a layout bug rather than a marker. It is now a leading `▶`,
  the same glyph the menu cursor is drawn with and one that is certainly on
  the sheet. The driver's label matcher accepts a marker on either side of
  a row name, since `▶` is three UTF-8 bytes and a leading one made every
  `selectLabel("CHAT")` compare against the marker's own bytes; the old
  trailing form still matches, so the util keeps working on older builds.
  The menu rows are now checked glyph by glyph against the live font in the
  end-to-end run — the one bug class an assertion on the label string is
  structurally blind to, and only answerable on a real dataset.
- **The typed line ran off the right of the screen.** `NamingScreen` lays its
  line out as `maxLen` slots of 8px from a fixed x=56, a layout sized for the
  vanilla seven-character name; every grid this mod opens is longer, so an
  address ran out to 312 and the port — the half most worth checking —
  disappeared off the edge. `Ui.fieldLayout` is a pure centred-and-windowed
  layout the mod repaints that one row with, on its own screens only. Shipped
  as tag `v0.2.3` with no entry here; written up now.
- **Leaving a game left you wearing the character you picked for it.** The
  chosen look is re-worn whenever the world may have rebuilt the player, and
  that path used to throw away the stashed trainer sheet first — but the
  overworld hands back the *same* player object across an ordinary map
  change, so what got stashed the second time was this mod's own renderer.
  One doorway was enough: leaving then "restored" you to the hub character,
  in your own single-player game, permanently. The original is now pinned to
  the entity it was taken from, so re-wearing cannot overwrite it and a
  player the engine genuinely rebuilt is left with its own sheet.
- **A dropped connection never gave the trainer back at all.** A timeout, a
  socket error or a hub hanging up tore down the roster and the avatars but
  nothing else, so a player who was disconnected rather than leaving stayed
  dressed as their hub character — and any trade session stayed open on a
  socket that was gone. An unasked-for leave now runs the same teardown a
  deliberate one does. Shipped as tag `v0.2.4`, under `Unreleased` until now.

## [0.2.2] - 2026-08-03

### Removed

- **The `JOIN CODE` row on the MMO menu.** It sat directly under `JOIN GAME`,
  which asks for the address and then the passcode on the way in, so two rows
  read as two halves of joining when only one of them joins anything — and
  the screen behind both is the same grid with the same title. Every road to
  a passcode that a player actually walks is unchanged: `JOIN GAME` asks for
  one before dialling and typing a different one there is how a saved
  passcode is changed, a hub that refuses one puts the player straight back
  on the grid, and `HOST GAME > JOIN CODE` still chooses the passcode this
  copy asks *for*. The `JOIN CODE` option row remains the standing fallback
  for a player who only ever plays on one hub.

## [0.2.1] - 2026-08-03

Hub-side only — nothing in the mod itself changed, and 0.2.0 and 0.2.1 speak
the same protocol. Written down after the fact: this shipped as tag `v0.2.1`
without a version bump or an entry here, so a copy of the mod reporting
`0.2.0` may be running either.

### Fixed

- **`/data/join-code.txt` no longer goes stale.** It held the whole of
  `init`'s first-boot output — the settings summary included — and nothing
  ever rewrote it, so a host who changed `maxPlayers` and read that file back
  saw the old number and a healthy hub looked broken. It now holds the
  passcode and nothing else, under comment lines naming the one thing that
  can still date it (a rotation) and what is authoritative when it does. The
  full `init` transcript survives for the failure path in `/tmp`, where it
  cannot outlive the boot that produced it.
- **The CLI stopped opening with "run `init` first".** Running a verb against
  a config it cannot see almost never means there is no hub — it means the
  wrong directory, or the host rather than the container. Taking the old
  advice minted a second config with a new passcode while the real hub
  carried on unchanged. It now says where it looked, names any config it can
  actually see, raises the container case first, and mentions `init` last,
  with what that costs.

### Added

- **A VPS deployment guide in `server/README.md`** — five commands on a fresh
  Ubuntu box, plus the four things that go wrong. Builds the image *on* the
  box, because a laptop is arm64 and a VPS is x86_64 and there is nothing to
  compile either way. Documents where the passcode actually lives and why it
  is deliberately kept out of `docker compose logs`, and the failure everyone
  hits once: two firewalls, `ufw` and the provider's own, both of which have
  to allow the port before a perfectly healthy hub stops looking broken.

## [0.2.0] - 2026-08-03

Hosting software for the standalone hub, and a **six-character passcode**,
required on both hosting paths, that keeps strangers out of either.
**The protocol moved from 1 to 2, so this mod and its hub have to ship
together** — an older copy of the mod cannot join a 0.2.0 hub, and is told so
in a sentence the game already renders rather than failing silently.

### Added

- **`--code CODE` on `init` and `invite`**, so a host can supply a passcode
  instead of taking a generated one — the way to make the hub answer to the
  same passcode as an in-game LAN game, or to pick something friends can
  remember. Normalised on the way in (`a7k3-p9` is `A7K3P9`), refused without
  echoing what was typed when it is not six usable characters, and refused
  outright when another credential already holds it.
- **A hosting CLI, `server/bin/rby-mmo-hub.js`** — the one place a host
  configures anything. `init` is a four-question wizard that writes
  `config.json` at mode 0600 and prints a passcode once; `start`, `status`,
  `config list|get|set`, `invite`, `invite list`, `revoke`, `ban`, `unban`,
  `allow`, `doctor` and `upnp enable|disable|status` cover the rest. Every
  setting is reachable from a verb — nothing requires hand-editing JSON —
  and the two that are not (`auth.credentials`, `version`) have verbs of
  their own for a reason. Exit codes: 0 success, 1 error, 2 usage.
- **A passcode, and the handshake that proves one.** The hub sends a
  per-connection nonce; the client answers `HMAC-SHA256(passcode, nonce)`, so
  the passcode never crosses the wire and a captured answer cannot be
  replayed. A passcode is **6 characters of a 32-symbol alphabet — 32⁶ = 2³⁰,
  exactly 30 bits** — with `I L O U` dropped so nothing is misread off a
  screenshot or misheard over voice, and every character on the mod's own
  naming grid. No grouping and no dashes: `A7K3P9` is the whole of it.
  Passcodes are a list, not a single secret: invites carry an optional
  expiry, a use budget and a revocation, so withdrawing one does not rotate
  everybody's.
- **A wrong-passcode throttle**, without which 30 bits would not be
  defensible online at all. Seven new settings
  (`limits.authFailureGrace` 3, `authFailureWindowMs` 10m,
  `authBackoffBaseMs` 2s, `authBackoffMaxMs` 5m, `authGlobalFailures` 100,
  `authGlobalWindowMs` 60s, `authLockoutMs` 60s) limit failures **per address
  and hub-wide**. The per-address half is an escalating backoff past a small
  grace, shaped so a friend who fat-fingers the code never notices it; the
  hub-wide ceiling is the half that does not improve when an attacker rents
  more addresses. A tripped ceiling stops the hub issuing challenges and
  nothing else — **players already in the world keep playing, undisturbed and
  unthrottled**, for the whole cooling period. `status`, `start` and `doctor`
  print the configured throttle in words.
- **Passcode entry in game, asked before anything is dialled.** `JOIN GAME`
  now asks for the address and then the passcode, in one straight line,
  rather than dialling and letting the hub's challenge interrupt a handshake
  that is already spending its ten-second budget. The address field takes 32
  characters and accepts an IP or a hostname, filling in port 7788 when none
  is given. `START > MMO > JOIN CODE` remains for changing a saved passcode,
  and is where a refused one lands. Stored per hub address, with a `JOIN
  CODE` option row as the fallback for a player who only plays on one hub.
- **`src/Sha256.lua`**, a pure-Lua SHA-256 / HMAC-SHA256 with a constant-time
  compare, written because `love.data.hash` is not available to the headless
  suite — so the game and the suite run byte-identical code. It uses LuaJIT's
  `bit` library when present and arithmetic peeling when it is not.
- **The in-game host requires a passcode too.** `src/Hub.lua` issues the same
  challenge, byte-compatible with the standalone hub, and `HostServer:start`
  refuses to open the port without a passcode. The `HOST GAME` screen mints
  one on arrival and shows it in the `JOIN CODE` row, so the common path is
  zero typing; the screen behind that row is for choosing your own. **There
  is no way to host an open game.** Those bytes come from a session entropy
  pool — frame timings, clock deltas, heap size, the player's own button
  presses, ratcheted through SHA-256 — which is **not a CSPRNG** and does not
  claim to be: ~35–45 bits drawn cold, 64 bits claimed from a game that has
  been running more than a moment. A hub facing the open internet should be
  the dedicated one, whose codes come from `crypto.randomBytes`.
- **Docker as a first-class path.** `docker compose up` in `server/` builds a
  `node:24-alpine` image running as UID 10001 on a read-only rootfs with all
  capabilities dropped, persists `config.json` on a named volume at `/data`,
  and mints a join code on the first run so an open world cannot be published
  by forgetting a step. TCP healthcheck written against Node's own `net`; no
  `curl` or `nc` added to the image.
- **Configuration with one precedence order**, honoured everywhere: CLI flag >
  `RBY_MMO_*` env var > config file > built-in default. `status` prints which
  of the four each setting came from.
- **Reachability reporting** in `start` and `doctor`: every interface
  classified (loopback, private, CGNAT/overlay, public), the address to hand
  out, or a flat statement that friends outside the network will not reach the
  port and the three ways to fix it. No third-party network calls, ever — no
  STUN, no "what is my IP", no port-check service.
- **Opt-in UPnP** (`upnp enable`), off by default, leased, removed on clean
  shutdown, and printing its full warning before a single packet: most home
  routers accept these requests with no authentication at all.

### Changed

- **Protocol 1 → 2** (`server/lib/relay.js`, `src/Config.lua`), for the two
  new message types `mmo.challenge` and `mmo.auth`. The hub's existing
  exact-match refusal is unchanged, so a mismatched client is told which
  version each side speaks.
- **`PROTOCOL` moved out of `server/hub.js` into `server/lib/relay.js`**,
  along with the whole protocol core — `hub.js` is now a thin shim over
  `lib/server.js`. `node hub.js`, `node hub.js 9000` and
  `RBY_MMO_MAX=8 node hub.js` behave exactly as before.
- **`node hub.js` warns at startup** that it is unauthenticated and has no
  per-address or connection-rate limits, and names the CLI that has both. It
  is still the right thing for a LAN game or a quick test.
- **A hub that would admit anybody does not start.** `auth.required: false`
  now means *the hub refuses to run*, not "anyone who reaches the port can
  join": `start` exits `1` naming the command that fixes it, `doctor` marks
  it `[fail]`, and `config set auth.required false` warns as it writes. Same
  refusal for `auth.required` on with every credential revoked, expired or
  used up — the configuration that *looks* configured and admits nobody. The
  one deliberate exception is the legacy `node hub.js` shim, which has no
  config file to keep a passcode in and asks for the exemption by name.
- **`--no-auth` is gone**, along with the wizard question that could decline
  a passcode. The flag is still recognised — as are `--auth false` and
  `--auth=off` — only so it can be answered with a sentence pointing at
  `--code` instead of falling through to "unknown option" and quietly writing
  an open hub. `init` overrules a passcode-less configuration from any
  source, including `RBY_MMO_AUTH_REQUIRED=false`, and says that it did.
- **Connection hardening, on by default under the CLI**: per-address
  connection caps, a token-bucket connect-rate limit, a handshake timeout
  separate from the idle timeout, a slowloris sweep for a peer that never
  finishes a line, a write-backpressure ceiling, bans and an exclusive
  allowlist. Every one of them is tunable, and the defaults are deliberately
  generous because the client has no auto-reconnect.
- **Log lines cannot be forged by a peer.** Every untrusted value is escaped,
  bounded and quoted, so a trainer name carrying a newline or an ANSI escape
  can no longer write into the host's terminal.
- `server/README.md` rewritten around the host who is not a developer: quick
  start, CLI reference, the full configuration table, the security posture
  including what the passcode does *not* protect, connectivity, and Docker.
  The security section states the 30-bit arithmetic outright rather than
  implying a number the format does not carry.

### Fixed

- **The address you type ran off the right of the screen.** `NamingScreen`
  lays its typed line out as `maxLen` slots of 8px from a fixed x=56, which
  fits the vanilla seven-character name and nothing longer. Every grid this
  mod opens is longer: at 32 the line ran to 312 on a 160-wide screen, so
  `192.168.1.20:7788` lost its port off the edge — the half a player most
  needs to check — and what was left sat hard against the right side instead
  of centred. Chat (16) overflowed too and a join code (12) stopped exactly on
  the edge. The mod now repaints that one row on its own grids: as many slots
  as fit between the margins, centred, showing the end of the line once it is
  longer than the window. No other screen is touched.
- **Silent sockets could lock everyone out of the hub.** `hub.js` registered a
  connection in its client table on accept, so the player cap counted peers
  that had never said `hello` — four of them held a four-player hub shut for
  45 seconds at a time. Seats are charged at `hello` now; ungreeted sockets are
  bounded separately by `limits.maxPending` and reaped by
  `limits.handshakeTimeoutMs`. `server/README.md` had claimed this was already
  true; it is true now.
- **A peer that never read grew the hub's memory without bound.** `send()`
  discarded `socket.write()`'s backpressure signal; the queue is now judged
  against `limits.maxWriteBufferBytes` and a peer past it is dropped.
- **One address could take every seat.** The player cap was the only limit
  there was.

### Notes

- **What 30 bits buys, stated plainly.** Online it is not the weak link: at
  the default `connectPerMinute` of 60, exhausting 2³⁰ from one address takes
  about 34 years — even odds around 17 — and that bucket is per address, so a
  distributed attacker divides it; a thousand addresses brings even odds
  inside a fortnight. The hub-wide failure ceiling is what answers that, and
  it does not improve when the attacker rents more hosts. **Offline it is the
  weak link.** There is no TLS on the game port, so anyone who can capture one
  challenge/response pair grinds it locally where no limit applies at all, and
  2³⁰ HMAC-SHA256 evaluations is seconds on commodity hardware. A captured
  pair should be assumed to yield the passcode. A six-character passcode keeps
  *strangers* out, not *eavesdroppers* — a deliberate trade for a code a
  person can read aloud once.
- Gameplay traffic is readable on the path and an active man-in-the-middle can
  proxy a whole session. There is no TLS because the client cannot speak it —
  LÖVE ships luasocket, not luasec. An encrypted overlay network is the only
  thing that closes that gap, and `server/README.md` says so in those words.
- `affects_link` stays `false`; no link registry is touched, so two players
  running this mod still fingerprint as vanilla.

## [0.1.0] - 2026-07-31

First working version. Ships disabled (`experimental: true`) — installing it
must not be what starts a network connection.

### Added

- **Shared overworld presence.** Other players on your map appear as real
  overworld NPCs, spawned through `mod.world`, walking tile to tile with the
  engine's own scripted-step timing.
- **Nicknames and speech bubbles** drawn over remote players from the
  `render.hud` hook.
- **Chat** in three scopes — global, nearby (same map, within 12 tiles) and
  private — composed on the engine's naming grid, with a scrollback screen.
- **Trade and battle requests** from anywhere in the world, reachable from
  the START > MMO menu or by facing another player and pressing A. Both run
  on the engine's own `Protocol.TradeSession` and `LinkBattle` over a
  `SessionNet` shim, so trade evolutions, OT bookkeeping and lockstep battle
  behave exactly as they do over a direct link.
- **Hosting from inside the game.** `START > MMO > HOST GAME` picks a player
  limit (2–64, host included) and starts a listener; `JOIN GAME` connects to
  someone else's. No separate process to install. The host's own client
  attaches over loopback, so from the client's perspective hosting and
  joining are the same thing.
  - `src/Hub.lua` is the relay as pure logic — no sockets — so the cap,
    chat scope routing and session pairing are testable headlessly.
  - `src/HostServer.lua` is the luasocket binding: non-blocking accept,
    newline-JSON framing, pumped from `input.step`.
- **A number page on this mod's naming screens.** The vanilla Game Boy grid
  carries no digits, so an address was literally untypeable. SELECT flips
  `ABC`/`123`; scoped by title, so every other naming screen is untouched.
- **A hub server** (`server/hub.js`) for a dedicated always-on relay: Node,
  no dependencies, same protocol and same 2–64 bounds. It relays; it never
  simulates.
- Mod options for the hub address, your avatar sprite, and whether bubbles
  draw.
- Inter-mod exports: `isConnected()`, `players()`, `say(scope, text, to)`.

### Fixed during end-to-end bring-up

Found by running two real LÖVE instances against each other; none of these
were visible to the headless suites.

- **Remote avatars never moved.** They were driven with `scriptMove`, the
  engine's cutscene primitive — which also gates the *local* player's input
  on the queue being empty, so it would have frozen your controls every time
  anyone else took a step. Avatars now start a step directly on the NPC
  (facing, target, moving, progress), which `NPC:update` animates over its
  own 16 frames: the full walk cycle, none of the input lock.
- **`SPRITE_RED` arrived as `SPRITERED`**: sprite ids were sanitised with the
  chat-text sanitiser, which strips underscores, so every remote player
  silently fell back to the default sprite.
- **A modal "Connected." box** sat over the world for the whole session. Routine
  status is a log line now; only things worth interrupting for get a box.
- **Wrapped chat lines had a ragged left edge.** The wrapper took its indent
  as the seed for the first line, so the opening row joined indent and first
  word with a space and sat one column right of every row beneath it. Only
  messages long enough to wrap showed it, which is why it took rendering the
  screen at size to notice.

### Distribution

- **Releases are built by CI, not by hand.** A push to `main` resolves the
  version, packs `rby_mmo-<version>.zip` with `manifest.json` at the archive
  root, and publishes it with `sha256sums.txt`. The version that wins is
  written into the packed manifest, so an installed copy cannot report a
  version its release does not have; an existing tag is refused rather than
  overwritten.
- **`manifest.github` points at this repo**, which is what turns on the
  launcher's update check — absent, it never looks. The archive is named
  `<id>-<version>.zip` because that is the name the check prefers.
- **The archive's contents come from `.modkitignore`**, read by the release
  job rather than duplicated in it, so a published release and `modkit pack`
  hand over the same files. Tests, drivers, dev tooling and `docs/` are
  excluded — `docs/` holds screenshots composited from ROM-decoded tiles,
  sprites and glyphs, which this project does not put in an archive it
  distributes.

### Proven end to end

Two real LÖVE instances, a real socket, driven through the game's own menus
(`tests/drivers/run-mmo-e2e.sh`):

- **A trade completes.** Host `CHARIZARD` → `PIKACHU`, guest `PIKACHU` →
  `CHARIZARD`. That is the engine's own `Protocol.TradeSession` running over
  this mod's hub, including `apply()` filing the received mon.
- **A link battle runs to a decision** with `battle.started`,
  `battle.ended` and **zero `link.desync`** on both sides — the lockstep
  simulation stayed in agreement across two processes.
- Map transitions, host↔guest movement, chat both ways, and the interact
  menu offering TRADE and BATTLE.

### Notes

- `affects_link` is `false` and the suite asserts the link surface is
  byte-identical with the mod installed, so two players running this mod
  still fingerprint the same as vanilla and can link normally.
