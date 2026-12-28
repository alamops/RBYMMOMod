-- The 2-on-2 battle screen: four monsters on one field.
--
-- `CoopSim` is the rules; this is the screen. It is a plain state object of the
-- shape `src/core/StateStack.lua` expects -- enter, exit, update, draw,
-- isOpaque -- pushed through the mod's own `screens` registry, which is why
-- the mod can own a whole battle without touching `game.stack` directly.
--
-- ------- why host-authoritative, and not four-way lockstep
--
-- The engine's `LinkBattle` is lockstep: two peers run the same simulation off
-- one shared seed and exchange only choices. That works at two because both
-- ends draw from the same RNG stream in the same order, and the tie-break is
-- inverted on one side so the two agree.
--
-- At four it stops being cheap. Every client would have to consume the same
-- draws in the same order across four action resolutions, four faints and four
-- send-outs, and any one of them lagging a message would desync the field
-- rather than one battler. So one client simulates and the other three replay
-- the **events** it produces. The cost is honest -- the host decides, and a
-- modified host could decide wrongly -- and it is the same trust the engine's
-- own host-authoritative branch already takes for `action`/`event` in a link
-- battle, one player wider.
--
-- The upshot for this file: for **hub-refereed** coop modes (always the three
-- in Config.MEDIATED_COOP — `coop_pvp` / `coop_npc` / `coop_wild`), the
-- intermediator decides and this screen draws an ordered `mmo.battle_event`
-- stream — same as MediatedBattle. `CoopSim` is still constructed to hold the
-- field the screen is drawn from, and is not asked to *decide* anything. See
-- "the intermediator, when there is one" near the bottom.
--
-- ------- what this covers
--
-- All four battle commands, and the whole move-effect surface.
--
-- FIGHT resolves through `src/CoopField.lua`, which is a BattleState-shaped
-- object over the four slots -- so the move that runs is the engine's own
-- `performMove` and every `move_effects` record behind it. Charge moves charge,
-- Substitute absorbs, Hyper Beam recharges, Metronome calls, multi-hit hits,
-- recoil recoils, stat stages move. None of that is reimplemented here; see
-- CoopField's header for why it did not have to be.
--
-- ITEM goes through the engine's own `ItemEffects.use`, so a potion heals what
-- a potion heals and an item that refuses mid-battle refuses in the engine's
-- words. SWITCH costs the turn, as it does in the original.
--
-- A thrown ball is **refused** against a trainer (`coop_npc` / host-sim), and
-- that is the complete behaviour rather than a missing one: every monster on
-- the far side belongs to somebody, and Gen 1 does not let you catch somebody
-- else's. It is refused in the original's own words, taken from the game's
-- text table. Against **`coop_wild`** the far side is wildlife, so balls are
-- legal — the referee resolves them (speed-ordered among ball choices).
--
-- RUN is three questions wearing one label, and they are answered separately.
-- Against an **NPC trainer** it is the original's question and keeps the
-- original's refusal, word for word. Against **two other players** it is a
-- question Gen 1 never had to ask -- and the answer is yes, with the consent of
-- the partner who shares the loss. Against a **partied wild** (`coop_wild`) it
-- is solo-wild semantics: either player flees unilaterally, no consent ask.
-- See "RUN, in a battle where the other side is people" below for the PvP half.

local need, mod = ...
local Config = need("Config")
local Wire = need("Wire")
local Gen = need("Gen")
local CoopSim = need("CoopSim")
local CoopField = need("CoopField")
local Battlefield = need("Battlefield")
local MonArt = need("MonArt")

-- A sprite mod's art for the classic stage, fitted to the cart's box
-- (MonArt.stagePic, issue #115), or nil to keep the engine's pic. Gen 1 / 2.
local function modStagePic(game, mon, facePlayer)
  if type(mon) ~= "table" then return nil end
  return MonArt.stagePic(mon.species, Gen.generation(game), {
    side = facePlayer and "back" or "front",
    mon = mon,
    data = game and game.data,
    shiny = mon.shiny ~= nil and (mon.shiny and true or false) or nil,
  })
end
-- Which particle effect a move / item / condition / stat stage wears. A
-- catalogue, not a renderer: Battlefield draws what this resolves. Shared with
-- MediatedBattle's twin so the two screens never disagree about what a move
-- looks like -- a player in a co-op fight and the same player in a 1v1 are
-- watching the same Flamethrower.
local Vfx = need("Vfx")
-- The Gen 2 half of the award. See `src/Exp2.lua`'s header: Gold has no
-- `src/battle/Experience.lua` twin, so a mediated Gen 2 faint is priced through
-- the engine's own `src/battle/gen2/Mon` primitives instead.
local Exp2 = need("Exp2")
-- Mid-battle evolution movie: timing + apply. Drawing stays on this screen
-- and on Battlefield -- EvolutionState is a 160x144 page and must not be
-- pushed onto the arena.
local EvolveFx = need("EvolveFx")
-- The 1v1 mediated client, for its snapshots and its senders rather than for
-- its screen: what a party looks like on the wire must not depend on how many
-- monsters are on the field.
local Mediated = need("MediatedBattle")
-- Free-slot apply + the generation's own forget prompt. Shared with
-- MediatedBattle so a 1v1 and a 2-on-2 cannot disagree about "already knows".
local LearnMove = need("LearnMove")
-- Classic 160×144 chrome option. Owns the key the manager row uses; this
-- screen latches it at construct so a mid-fight flip cannot swap skins.
local ClassicBattle = need("ClassicBattle")
-- Gen 3 (FireRed / LeafGreen / Emerald): the engine adapter, the game3 stack,
-- the C4 sheet and the Gen 3 award. Co-op there is refereed by BattleSim3 on a
-- Gen 3 hub and this screen is its replay shell, exactly as on Gold; every
-- Gen 3 arm below is a thin dispatch into the section at the bottom of this
-- file ("Gen 3"), which carries the notes.
local Gen3 = need("Gen3")
local Gen3Ui = need("Gen3Ui")
local Sheet3 = need("Sheet3")
local PeerMon = need("PeerMon")
local Exp3 = need("Exp3")

local M = {}
M.__index = M

-- The item-effect catalogue of the referee this boot's hub runs.  Gen 1
-- names its items with BattleSim's table, Gold with BattleSim2's (berries,
-- Kurt's balls), Gen 3 with BattleSim3's bag catalog through Sheet3 -- and
-- asking the wrong one is how a Gold POTION or BERRY read as "no such item"
-- and a ball as not a ball (the menu gates and the throw chain below used to
-- load BattleSim/Effects on every generation).
local Effects2
local function effectsFor(game)
  local generation = Gen.generation(game)
  if generation == 3 then return Mediated.Effects3 end
  if generation == 2 then
    if not Effects2 then Effects2 = need("BattleSim2/Effects") end
    return Effects2
  end
  return need("BattleSim/Effects")
end
M.effectsFor = effectsFor

-- ------- the engine, loaded once and never at file scope
--
-- Lazily, and behind pcall, for the reason src/Sessions.lua loads the link
-- stack lazily: a player who never fights a co-op battle should not drag the
-- battle renderer in, and `modkit validate` -- which loads this file headlessly
-- with no love and no data -- must not meet a require that throws.
--
-- **Gen 2:** Gen1 `BattleState` / `Damage` are not required. Hub-mediated co-op
-- (Config.MEDIATED_COOP) is refereed by BattleSim2 on a Gen 2 hub; this screen
-- only holds slots and replays `mmo.battle_event`. The Gen1 host-sim CoopField
-- path is refused on Gen 2 rather than hard-failing the whole load (MK403).
local engine, engineTried, gen2HostSimWarned

local function loadEngine(game)
  if engineTried then return engine end
  engineTried = true
  -- Gen 3 has none of the modules below: src.battle.BattleState and
  -- src.ui.PartyMenu are a boot error on Emerald, and the rest describe a Game
  -- Boy screen. The link codec (packMon3 / unpackMon3) is the only engine
  -- module a Gen 3 co-op fight needs; everything else is reached through
  -- Gen3 / Gen3Ui / Battlefield's Gen 3 section (MediatedBattle's loadEngine
  -- makes the same cut).
  if Gen3.active() then
    local okP, Protocol = pcall(require, "src.link.Protocol")
    if not (okP and type(Protocol) == "table") then
      mod.log:error("the engine's link modules are unavailable, so 2-on-2 "
        .. "battles cannot open; everything else about co-op still works -- "
        .. "report this with the game version")
      engine = false
      return engine
    end
    engine = { gen3 = true, Protocol = Protocol }
    return engine
  end
  local parts = {}
  local function grab(key, path)
    local good, value = pcall(require, path)
    if good then
      parts[key] = value
      return true
    end
    return false
  end
  -- Soft-grab everything. Gen 1 `M.new` still requires the host-sim set;
  -- Gen 2 only needs Protocol (+ Font for drawing) for mediated replay.
  grab("BattleState", "src.battle.BattleState")
  grab("Damage", "src.battle.Damage")
  grab("TurnOrder", "src.battle.TurnOrder")
  grab("Status", "src.battle.Status")
  grab("TypeChart", "src.battle.TypeChart")
  grab("Font", "src.render.Font")
  grab("HudTiles", "src.render.HudTiles")
  grab("Protocol", "src.link.Protocol")
  -- The real trainer AI: the Gen 1 move layers, and the per-class item and
  -- switch behaviour a strongest-move heuristic has no idea about.
  grab("TrainerAI", "src.battle.TrainerAI")
  -- The theatre: the battle theme, the victory theme, and the map music to go
  -- back to afterwards.
  grab("Music", "src.core.Music")
  -- The move-effect pipeline and the item table. These are what turn a co-op
  -- battle from a damage calculator into a battle on the Gen1 host-sim path.
  grab("EffectRegistry", "src.battle.EffectRegistry")
  grab("ItemEffects", "src.inventory.ItemEffects")
  grab("Experience", "src.battle.Experience")
  -- The curves behind the exp strip on the ally plates. Soft-grabbed beside
  -- Experience because it is a *display* dependency: a build without it still
  -- awards exp and still levels, the plate simply draws no strip (see
  -- `expFraction`).
  grab("Growth", "src.pokemon.Growth")
  grab("Pokemon", "src.pokemon.Pokemon")
  grab("Stats", "src.pokemon.Stats")
  -- Optional: a build with no battle_anims still fights, it just does not
  -- flash. Grabbed like the rest so a missing one is one warning, not a crash
  -- in the middle of somebody's turn.
  grab("AnimPlayer", "src.battle.AnimPlayer")
  -- Soft: party icons + OW walk sheets for the Gen1 Battlefield theatre.
  grab("Sprites", "src.pokemon.Sprites")
  grab("SpriteRenderer", "src.render.SpriteRenderer")
  -- Same 16×N bag icons the 6-member party list draws (PokemonIcon wraps
  -- PartyMenu.drawIcon). Classic side strips use these, not stage pics.
  grab("PokemonIcon", "src.ui.PokemonIcon")
  grab("PartyMenu", "src.ui.PartyMenu")

  local generation = Gen.generation(game)
  if not parts.Protocol then
    mod.log:error("the engine's link modules are unavailable, so 2-on-2 "
      .. "battles cannot open; everything else about co-op still works -- "
      .. "report this with the game version")
    engine = false
    return engine
  end
  -- Completeness for Gen1 host-sim is enforced in M.new, not here: the first
  -- loadEngine call may happen without a game (generation defaults to 1) on a
  -- Gen 2 boot, and must not cache a hard failure over missing BattleState.
  if generation == 2 and not (parts.BattleState and parts.Damage)
      and not gen2HostSimWarned then
    gen2HostSimWarned = true
    mod.log:warn("Gen 2 co-op uses hub-mediated BattleSim2 (no Gen1 "
      .. "BattleState/Damage host-sim); connect to a Gen 2 hub so mediated "
      .. "coop_pvp / coop_npc / coop_wild can be refereed -- local CoopField "
      .. "resolve is disabled on this boot")
  end
  -- Optional SFX (Ball_Poof, entrance cries). Missing Sound must not fail the
  -- whole load — headless / no-audio builds still fight without it.
  do
    local good, value = pcall(require, "src.core.Sound")
    if good then parts.Sound = value end
  end
  engine = parts
  return engine
end

M.loadEngine = loadEngine


-- ------- how far along its level a monster is
--
-- The Gen 2 HUD's own `HpBar.expFraction` (engine src/battle/gen2/HpBar.lua),
-- ported over Gen 1's spellings: the exp a mon carries is `mon.exp` here
-- (Gen 2 calls it `experience`), and the curve comes off the species def's
-- `growthRate` through `Growth.expForLevel` -- the same call
-- `Experience.apply` levels by, so the strip and the level can never disagree
-- about where a level ends.
--
-- **nil is a real answer and means "draw no strip".** No species def, no
-- Growth module, no `mon.exp`: three states where any number this could return
-- would be invented, and an invented exp bar on somebody's plate is worse than
-- no bar at all. Battlefield's `plateModel` treats a nil `expFrac` as the
-- no-data state for exactly this. Everything is pcall-guarded because it runs
-- inside the draw path.
-- `game` rather than `data`, since round 7, for the reason MediatedBattle's
-- twin gives: a Gen 2 monster's progress is `mon.experience` against Gold's own
-- curve, and reading Gen 1's `Growth.expForLevel` off `mon.exp` answers nil on
-- every Gold boot -- a plate that silently never drew its strip. Callers with
-- only a dataset pass `{ data = data }`.
local function expFraction(game, mon)
  -- Gen 3: the cart's own curve on `mon.exp` (Exp3.fraction); the dataset's
  -- `data.pokemon` has no rows for a numeric species.
  if type(mon) == "table" and Gen3.active() then return Exp3.fraction(mon) end
  local data = game and game.data
  if type(data) ~= "table" or type(mon) ~= "table" then return nil end
  if Gen.generation(game) == 2 then
    local okFrac, frac2 = pcall(Exp2.fraction, game, mon)
    if okFrac then return frac2 end
    return nil
  end
  if mon.exp == nil then return nil end
  local eng = engine
  local Growth = eng and eng.Growth
  if not (Growth and Growth.expForLevel) then return nil end
  local def = mon.species and (data.pokemon or {})[mon.species]
  if not def then return nil end
  local level = tonumber(mon.level) or 1
  local ok, base = pcall(Growth.expForLevel, def.growthRate, level,
    data.growth_rates)
  if not ok then return nil end
  local okNext, after = pcall(Growth.expForLevel, def.growthRate, level + 1,
    data.growth_rates)
  if not okNext then return nil end
  base, after = tonumber(base), tonumber(after)
  if not (base and after) or after <= base then return nil end
  local into = (tonumber(mon.exp) or base) - base
  local frac = into / (after - base)
  -- NaN compares false against every bound there is, so it is refused rather
  -- than clamped -- the same rule `startDrain` applies to a wire `to`.
  if frac ~= frac then return nil end
  return math.max(0, math.min(1, frac))
end


-- ------- packing a party for the wire
--
-- A monster a mod added carries one extra key, and one this copy has no
-- record of is read as well as it can be rather than refused: src/PeerMon.lua.
local function withExtras(game, party, packed)
  for index, entry in ipairs(packed) do
    if type(entry) == "table" then entry.mmo = PeerMon.describe(game, party[index]) end
  end
  return packed
end

-- Through the engine's own pack/unpack, and -- this is the part that matters --
-- **both** sides go through it, exactly as LinkBattle does. A mon that has been
-- packed and rebuilt has had its stats recomputed from real species data, so
-- every client is looking at the same numbers; using the live save on the local
-- side and a rebuilt copy on the remote one would give the host slightly
-- different stats from everyone else's replay.
--
-- Gen 2 uses packMon2 / unpackMon2 (held item, SpA/SpD shape); Gen 1 keeps
-- Protocol.packParty / unpackMon.
function M.packParty(party, game)
  local eng = loadEngine(game)
  if not (eng and eng.Protocol) then return nil end
  -- Gen 3: the cart's own link codec (packMon3: species, personality, IVs,
  -- EVs, ability, held item, moves with PP Ups -- everything a C4 sheet is
  -- rebuilt from), one mon at a time so an egg or a bad slot drops alone.
  if Gen.generation(game) == 3 then return M.packParty3(eng.Protocol, party) end
  if Gen.generation(game) == 2 and type(eng.Protocol.packMon2) == "function" then
    local out = {}
    for _, mon in ipairs(party or {}) do
      local ok, packed = pcall(eng.Protocol.packMon2, mon)
      if not (ok and packed) then return nil end
      out[#out + 1] = packed
    end
    if #out == 0 then return nil end
    return withExtras(game, party, out)
  end
  local ok, packed = pcall(eng.Protocol.packParty, party)
  if not (ok and packed) then return nil end
  return type(packed) == "table" and withExtras(game, party, packed) or packed
end

function M.unpackParty(game, packed)
  local eng = loadEngine(game)
  if not (eng and eng.Protocol) then return nil end
  if Gen.generation(game) == 3 then return M.unpackParty3(eng.Protocol, game, packed) end
  local out = {}
  local unpack = eng.Protocol.unpackMon
  if Gen.generation(game) == 2 and type(eng.Protocol.unpackMon2) == "function" then
    unpack = eng.Protocol.unpackMon2
  end
  for _, entry in ipairs(packed or {}) do
    local mon = PeerMon.unpack12(unpack, game, entry)
    if not mon then return nil end
    out[#out + 1] = mon
  end
  if #out == 0 then return nil end
  return out
end

-- An NPC trainer's party, built the way the engine builds one.
--
-- `data.trainers[class].parties[index]` is a list of *specs* -- species and
-- level, sometimes moves -- not monsters. BattleState.newTrainer turns them
-- into real mons with the fixed trainer DVs and recomputed stats, and this
-- does the same thing for the same reason: a spec handed to the field would
-- have no stats to fight with.
--
-- Fixed DVs and the same stat recompute, so a co-op battle against a trainer
-- meets exactly the monsters a solo battle against them would.
function M.trainerParty(game, oppClass, partyIndex)
  local eng = loadEngine(game)
  if not (eng and eng.Pokemon and eng.Stats) then return nil end
  local record = (game.data.trainers or {})[oppClass]
  local specs = record and record.parties and record.parties[partyIndex or 1]
  if not (specs and #specs > 0) then return nil end

  local dvs = (game.data.constants and game.data.constants.trainerDvs)
    or { attack = 9, defense = 8, speed = 8, special = 8 }

  local out = {}
  for _, spec in ipairs(specs) do
    local ok, mon = pcall(eng.Pokemon.new, game.data, spec.species, spec.level)
    if not (ok and mon) then return nil end
    mon.dvs = dvs
    local statsOk, stats = pcall(eng.Stats.calc,
      game.data.pokemon[spec.species], spec.level, dvs)
    if statsOk and stats then
      mon.stats = stats
      mon.hp = stats.hp
    end
    if spec.moves then
      mon.moves = {}
      for _, moveId in ipairs(spec.moves) do
        local def = game.data.moves[moveId]
        mon.moves[#mon.moves + 1] = { id = moveId, pp = def and def.pp or 0 }
      end
    end
    out[#out + 1] = mon
  end
  return out
end

-- Map a battleMon / caught-sheet species token to a pokedex registry id.
-- Sheets narrate under Wire.name(display); Pokemon.new needs the registry key.
-- Prefer speciesId when present (upload-time snapshots); else the species
-- field as an id; else a display-name scan — same idea as MediatedBattle's
-- speciesKeyFor, without needing a live party.
local function speciesKeyFromSheet(game, sheet)
  if type(sheet) ~= "table" then return nil end
  local data = game and game.data
  local pokedex = data and data.pokemon
  if type(pokedex) ~= "table" then return nil end
  local id = sheet.speciesId
  if type(id) == "string" and id ~= "" and pokedex[id] then return id end
  local label = sheet.species
  if type(label) ~= "string" or label == "" then return nil end
  if pokedex[label] then return label end
  for key, def in pairs(pokedex) do
    if type(def) == "table" then
      local name = Wire.name(def.name or key)
      if name == label then return key end
    end
  end
  return nil
end

-- Rebuild a depositable engine mon from a catch-outcome battleMon sheet.
-- Used when this client never held the encounter (joiner / partner catcher):
-- wildCatchMon is nil, but the outcome still carries Effects.caughtSheet.
-- Best-effort: DVs/EVs from ivs/evs when present, else combat stats from the
-- sheet; moves and current HP always prefer the sheet. Returns nil when the
-- species cannot be resolved or Pokemon.new fails.
function M.monFromCaughtSheet(game, sheet)
  if type(sheet) ~= "table" then return nil end
  -- Gen 3: the referee's copy of the wild mon, rebuilt by the cart's own
  -- stat and exp tables (Sheet3.monFromSheet keeps its IVs / EVs /
  -- personality passthrough).
  if Gen.generation(game) == 3 then return Sheet3.monFromSheet(sheet) end
  local eng = loadEngine(game)
  if not (eng and eng.Pokemon and eng.Stats) then return nil end
  local species = speciesKeyFromSheet(game, sheet)
  if not species then return nil end
  local level = tonumber(sheet.level) or 1
  if level < 1 then level = 1 end
  local ok, mon = pcall(eng.Pokemon.new, game.data, species, level)
  if not (ok and mon) then return nil end

  local wireToEngine = { atk = "attack", def = "defense", spd = "speed", spc = "special" }

  if type(sheet.ivs) == "table" then
    local dvs = {}
    for wireKey, engineKey in pairs(wireToEngine) do
      local n = tonumber(sheet.ivs[wireKey])
      if not n then dvs = nil break end
      dvs[engineKey] = math.max(0, math.min(15, math.floor(n)))
    end
    if dvs then
      dvs.hp = (dvs.attack % 2) * 8 + (dvs.defense % 2) * 4
        + (dvs.speed % 2) * 2 + (dvs.special % 2)
      mon.dvs = dvs
    end
  end

  if type(sheet.evs) == "table" then
    local statExp = mon.statExp or {
      hp = 0, attack = 0, defense = 0, speed = 0, special = 0,
    }
    for wireKey, engineKey in pairs(wireToEngine) do
      local n = tonumber(sheet.evs[wireKey])
      if n then
        statExp[engineKey] = math.max(0, math.min(65535, math.floor(n)))
      end
    end
    if sheet.evs.hp ~= nil then
      local n = tonumber(sheet.evs.hp)
      if n then statExp.hp = math.max(0, math.min(65535, math.floor(n))) end
    end
    mon.statExp = statExp
  end

  if mon.dvs then
    local def = game.data.pokemon[species]
    local statsOk, stats = pcall(eng.Stats.calc, def, level, mon.dvs, mon.statExp)
    if statsOk and stats then mon.stats = stats end
  elseif type(sheet.stats) == "table" then
    mon.stats = mon.stats or {}
    for wireKey, engineKey in pairs(wireToEngine) do
      local n = tonumber(sheet.stats[wireKey])
      if n then mon.stats[engineKey] = math.max(1, math.floor(n)) end
    end
    local maxHp = tonumber(sheet.maxHp)
    if maxHp then mon.stats.hp = math.max(1, math.floor(maxHp)) end
  elseif sheet.maxHp ~= nil then
    mon.stats = mon.stats or {}
    local maxHp = tonumber(sheet.maxHp)
    if maxHp then mon.stats.hp = math.max(1, math.floor(maxHp)) end
  end

  if type(sheet.moves) == "table" and #sheet.moves > 0 then
    local moves = {}
    for _, slot in ipairs(sheet.moves) do
      if type(slot) == "table" and type(slot.id) == "string" and slot.id ~= "" then
        local mdef = game.data.moves and game.data.moves[slot.id]
        local pp = tonumber(slot.pp)
        if not pp then pp = mdef and mdef.pp or 0 end
        moves[#moves + 1] = { id = slot.id, pp = math.max(0, math.floor(pp)) }
      end
    end
    if #moves > 0 then mon.moves = moves end
  end

  local hp = tonumber(sheet.hp)
  if hp then
    local maxHp = (mon.stats and mon.stats.hp) or tonumber(sheet.maxHp) or 1
    mon.hp = math.max(0, math.min(math.floor(hp), maxHp))
  end

  if sheet.catchRate ~= nil then
    local rate = tonumber(sheet.catchRate)
    if rate then mon.catchRate = math.max(0, math.min(255, math.floor(rate))) end
  end
  if sheet.status ~= nil then mon.status = sheet.status end

  return mon
end

-- ------- the way in
--
-- **The entry veil: this screen fades up out of black, and that is a
-- transition the mod draws itself rather than one it borrows.**
--
-- A vanilla encounter never cuts to the battle screen. `OverworldState:
-- pushBattle` (Gen 1) and `World:startBattle` (Gen 2) both push a
-- BattleTransition *first*, and only when the wipe has finished blacking the
-- overworld out does the battle come up on top of the black it left behind. So
-- a fight arriving without one reads as a dropped frame.
--
-- One of the two clients in a co-op battle gets that for free and one does not.
-- The **waiter** walked into the encounter, so the engine already ran its wipe
-- for them and their engine battle is on screen (that is what the wait now
-- stands behind -- src/Coop.lua's beginWait). The **joiner** is pulled in from
-- the overworld by a message: nothing on their machine ever pushed a
-- transition, and the arena used to land on their overworld as a hard cut.
--
-- **Why the engine's own wipe is not what plays here.** Both wipe classes are
-- engine internals -- `src.render.BattleTransition` and `src.ui.gen2.
-- BattleTransition` -- and a mod may only require `src.link.*` under the
-- `network` permission; requiring either would trip the loader's permissions
-- tripwire and land as a private-require finding in `modkit pack`. The two
-- public-ish ways to reach one are worse than the problem: the `transitions`
-- registry only *registers styles* and cannot play one, and the overworld
-- object handed out by `mod.world` plays one only as a side effect of starting
-- a whole engine battle (`pushBattle` / `startBattle`), which would push the
-- battle theme a second time, wants a Gen-1-shaped battle object, has a
-- different name and signature on Gen 2, and would hold the co-op screen off
-- the stack for the two-plus seconds of wipe + `BLACK_HOLD` -- two seconds
-- during which a refereed turn is already open and this client is not
-- answering it.
--
-- So it is drawn here, in this screen's own draw, over the arena it is
-- revealing: a short hold on black and a fade off it. That is the *tail* of
-- the engine's transition -- the part that reads as "the battle is arriving"
-- -- and it costs nothing, because the screen underneath is live and updating
-- from the first frame.
--
-- Armed for **both** clients, not just the joiner. The waiter's engine wipe
-- ended several seconds and one whole trainer entrance ago, and the swap from
-- their engine battle to the co-op arena is its own hard cut; the same fade
-- covers it, and the two players see the fight begin the same way.
--
-- Frames, not seconds, because everything else on this screen that moves is
-- counted in fixed steps (`growIn`, FAINT_FRAMES, EXP_FILL_FRAMES).
local ENTRY_HOLD = 6    -- full black, while the arena builds its first frame
local ENTRY_FADE = 18   -- ...and off it
M.ENTRY_FRAMES = ENTRY_HOLD + ENTRY_FADE

-- How black the veil is on a given frame of the entry, 0 once it is over.
--
-- Pure and exported for the reason M.hpBarWidth and Ui.cancelRow are: the
-- curve is the whole of the effect, and a headless suite can assert it without
-- a renderer, a window, or a frame ever being drawn.
function M.entryAlpha(frame)
  frame = tonumber(frame) or 0
  if frame < 0 then return 1 end
  if frame < ENTRY_HOLD then return 1 end
  local into = frame - ENTRY_HOLD
  if into >= ENTRY_FADE then return 0 end
  return (ENTRY_FADE - into) / ENTRY_FADE
end

-- ------- construction
--
-- opts:
--   slots   four { side, owner, name, party } in a1,a2,b1,b2 order
--   mine    the slot index this player controls
--   host    true if this client runs the simulation
--   net     { send = fn(payload), poll = fn() -> { payload } } or nil
--   onDone  called with "win"|"loss"|"draw" once the battle ends
--
-- ...and four more for a fight the intermediator may referee. All optional: a
-- screen built without them is the client-simulated battle this file always was.
--   transport the mod's hub connection, for the mmo.battle_* types. Not `net`:
--             those are addressed to the hub itself rather than relayed to the
--             other three, which is the whole difference between the two paths
--   battleId  the hub's id for this fight, which every mediated message names
--   selfId    this client's own hub id, which is how an outcome naming four
--             players is read as a result for one
--   mode      "coop_npc" | "coop_pvp" | "coop_wild", the hub's word for which
--             shape this is (Config.MEDIATED_COOP)
--   wildCatchMon  engine mon kept for Party.add / Boxes.deposit on a catch
--                 (coop_wild; host and preferably partner both stash one)
--   wildParty     optional prebuilt battleMon sheets for the host's side-"b"
--                 upload; else snapshotMons of wildCatchMon
function M.new(game, opts)
  local eng = loadEngine(game)
  if not eng then return nil, "2-on-2 battles need the engine's battle modules." end

  local generation = Gen.generation(game)
  -- Gen 2: never attach Gen1 CoopField / Damage host-sim. Hub-mediated modes
  -- replay BattleSim2 events; CoopSim holds slots with fallback battlers.
  local gen2Mediated = generation == 2
  -- Gen 3: the same replay shell, over BattleSim3 on a Gen 3 hub. Nothing of
  -- Gen 1's is asked for (on Emerald it would be a dead module), and the
  -- battlers are built by the Gen 3 builder at the bottom of this file.
  local gen3 = generation == 3
  local replayOnly = gen2Mediated or gen3
  if gen3 then
    if not eng.Protocol then
      return nil, "2-on-2 battles need the engine's link modules."
    end
  elseif not gen2Mediated then
    local need = {
      "BattleState", "Damage", "TurnOrder", "Status", "TypeChart",
      "Font", "HudTiles", "TrainerAI", "Music", "EffectRegistry",
      "ItemEffects", "Experience", "Pokemon", "Stats",
    }
    for _, key in ipairs(need) do
      if not eng[key] then
        return nil, "2-on-2 battles need the engine's battle modules."
      end
    end
  elseif not eng.Protocol then
    return nil, "2-on-2 battles need the engine's link modules."
  elseif not (eng.BattleState and eng.Damage) and not gen2HostSimWarned then
    gen2HostSimWarned = true
    mod.log:warn("Gen 2 co-op uses hub-mediated BattleSim2 (no Gen1 "
      .. "BattleState/Damage host-sim); connect to a Gen 2 hub so mediated "
      .. "coop_pvp / coop_npc / coop_wild can be refereed -- local CoopField "
      .. "resolve is disabled on this boot")
  end

  -- Link rules: a fight between players is a link battle, and no cart lets
  -- one change the party -- Gen 3 reloads it (pokefirered cable_club.c
  -- CB2_ReturnFromCableClubBattle -> LoadPlayerParty), Gold reloads the party
  -- it saved before the Colosseum (pokecrystal engine/link/link.asm `farcall
  -- LoadPokemonData` after StartBattle), and Red heals it (pokered
  -- engine/link/cable_club.asm CableClub_DoBattleOrTradeAgain `predef
  -- HealParty`) -- so this player's own seat fights with copies of its
  -- monsters and nothing the fight does to them (HP, status, a faint, PP, a
  -- held item) reaches the save.  Every generation since wave 5 of
  -- docs/plans/gen12-referee-gaps-fix.md (Red and Gold used to fight the live
  -- party, so a spar left its HP, status and PP in the save and a lost one
  -- whited out).
  if Mediated.LINK_MODES[opts.mode] then opts = M.sparOpts(opts) end

  local ruleset
  if gen3 then
    -- No Gen 1 / Gen 2 ruleset applies on Gen 3, and none is read: the field
    -- this screen holds resolves nothing. The rules the referee plays by are
    -- the cart's own chart and move pool, uploaded by the host
    -- (Mediated.sendRuleset -> Sheet3.ruleset) -- see uploadMediated.
    ruleset = {}
  else
    local rulesets = game.data.rulesets
    local selected = game.save and game.save.options and game.save.options.ruleset
    ruleset = (rulesets and selected and rulesets[selected])
      or (rulesets and rulesets.gen1_faithful)
      or (rulesets and rulesets.gen2_faithful)
      or {}
  end

  local self = setmetatable({
    game = game,
    isOpaque = true,
    mine = opts.mine or 1,
    host = opts.host and true or false,
    -- Which player is simulating. Held so a disconnect can tell "the host
    -- left" (nobody can resolve another turn) from "a player left" (the fight
    -- continues three ways).
    hostId = opts.hostId,
    -- The trainer this battle stood in for: their picture, their music, and
    -- the line they say when they lose. oppClass + partyIndex travel with the
    -- id so computeMusicKind can tell a badge gym fight from the same class's
    -- non-badge parties (Giovanni #3 vs #2).
    trainer = opts.trainer,
    oppClass = opts.oppClass,
    partyIndex = opts.partyIndex,
    trainerPic = opts.trainerPic,
    endBattleText = opts.endBattleText,
    -- Whether winning this one moves anybody's rating. Handed in rather than
    -- worked out here: Coop owns that rule (see its `ranksPoints`), and a
    -- second copy of it living in the battle screen is a second copy to get
    -- out of step.
    ranksPoints = opts.ranksPoints and true or false,
    net = opts.net,
    onDone = opts.onDone,
    -- The mod's screen pusher, for the prompts this fight earns. Only the
    -- catcher's naming grid uses it today, and a screen built without one
    -- (the headless suite) simply never asks -- the catch is still granted.
    ui = opts.ui,
    -- ------- the intermediator's half, all of it inert until it answers
    --
    -- `mediated` is the flag every cut below is gated on, and it is set by
    -- mmo.battle_ready and by nothing else -- not by the mode, not by having a
    -- transport. Modes in Config.MEDIATED_COOP never host-sim while waiting
    -- (tryResolve/openTurn/autoPickLate no-op); upload failure sets medFailed
    -- and ends the fight rather than falling through to engine ItemEffects.
    transport = opts.transport,
    battleId = opts.battleId,
    selfId = opts.selfId,
    mode = opts.mode,
    -- coop_wild grant material: engine mon for Party.add, optional sheets for
    -- the host's side-b upload (else snapshot of wildCatchMon at upload time).
    wildCatchMon = opts.wildCatchMon,
    wildParty = opts.wildParty,
    -- Gold: the encounter's battle type, for the wild item roll (`wildMons`).
    wildBattleType = opts.wildBattleType,
    mediated = false,
    medUploaded = false,
    medFailed = false, -- upload refused; do not fall back to host-sim
    bagSheet = nil,    -- uploaded PROTOCOL 15 bag counts when mediated
    pendingItem = nil, -- item choice awaiting hub `item` event
    pendingItemSlot = nil, -- 1-based seat.party index for vitamin writeback
    itemPick = nil,    -- mediated ITEM menu selection awaiting party/move
    itemPartyIndex = nil,
    itemPartySeat = nil, -- the teammate's seat that index counts in; nil is ours
    medPending = {},   -- rows built from events, played when the turn closes
    medSeq = 0,        -- the highest event sequence applied
    medGaps = 0,       -- events that arrived out of order
    awaitingReconnect = false,
    reconnectSent = false,
    pendingEvolve3 = nil, -- failed evolution publications retried on reconnect
    pendingMoveset3 = nil, -- failed moveset / growth publications retried on reconnect
    -- Gen 2: shell is replay-only; host-sim resolve must not run.
    gen2Mediated = gen2Mediated or nil,
    -- Gen 3: the same, plus every Gen 3 arm below keys off this.
    gen3 = gen3 or nil,
    phase = "intro",
    moveIndex = 1,
    -- The move each of our party was last sent into a turn with, keyed by its
    -- party index. Where the move list *opens* and nothing else (see
    -- `rememberedMove`): a Gen 1 fight is mostly one attack repeated, and
    -- re-walking the list to it every turn is the tax this removes. Per
    -- monster, because the fourth row of the mon you switched to is a
    -- different move.  Red and Gold only: Gen 3 keeps the cart's per-seat
    -- cursors instead (`cursors3`).
    moveMemory = {},
    -- Gen 3: the action menu's and the move list's cursor per own seat, kept
    -- between turns the way the carts keep them (see `restoreCursors3`): seat
    -- index -> { action = row, move = row }.  Written as the menus are walked,
    -- dropped on that seat's own switch-in, faint or TRANSFORM.  `cursorSeat3`
    -- is the seat whose cursor `commandIndex` holds right now.
    cursors3 = nil,
    cursorSeat3 = nil,
    targetIndex = 1,
    frame = 0,
    messages = {},
    shown = nil,
    events = {},
    pending = {},      -- actions collected this turn, keyed by slot
    -- Two silences, measured separately. `waitClock` is the host waiting on a
    -- player's choice; `hostClock` is everybody else waiting on the host.
    waitClock = 0,
    hostClock = 0,
    sent = false,
    result = nil,
    hitSlot = nil,
    stageAlly = nil,
    stageFoe = nil,
    slideAlly = nil,
    slideFoe = nil,
    lastFoeFocus = nil,
    -- Gen1 top-down theatre: speech bubbles over human trainers when their
    -- mon acts. Nil until the first human-owned move text / anim lands.
    battlefieldBubbles = nil,
    battlefieldLoaded = nil,
    -- The per-attack chronology's two deliberate gaps (`BEAT_SPAN`): how long
    -- the queue is held for, how much of that has been spent, and which
    -- attacker + move already had its shout so a multi-hit move does not get
    -- one per strike. All nil outside a beat.
    beatHold = nil,
    beatDwell = nil,
    calloutSpent = nil,
    -- ...and which attack has already been *shouted*, which is a different
    -- question from which one spent a beat: one attack reaches the bubble from
    -- two directions (the anim row and the "X used MOVE" line beside it), and
    -- only the first of them may raise a shout. See `noteBattlefieldBubble`.
    calloutShout = nil,
    -- Latched at construct: the manager row is live, but swapping chrome
    -- mid-fight would tear the 640×360 arena down under a queued drain.
    -- `opts.classicUi` is the suite hook; nil reads the live row.
    classicUi = ClassicBattle.latched(opts.classicUi),
  }, M)

  local rng = function(a, b)
    if love and love.math then return love.math.random(a, b) end
    return a
  end

  -- Back sprites for the local seat's side (bottom after viewPos), front for
  -- the far side. Must be known before CoopSim.new runs sendOut, or the first
  -- field would face the wrong way until a switch rebuilt it.
  local facingSide = "a"
  do
    local mineSpec = (opts.slots or {})[self.mine]
    if mineSpec and mineSpec.side == "b" then facingSide = "b" end
  end

  local field
  if not replayOnly then
    -- The adapter first, because the sim resolves moves through it. It reads the
    -- sim's slot list live rather than a copy, so a send-out the sim does is
    -- visible to the next move the engine resolves.
    local slots = {}
    field = CoopField.new(
      { BattleState = eng.BattleState, rng = rng, game = game },
      game, slots, ruleset)
    if not field then
      return nil, "2-on-2 battles need Gen1 BattleState for host-sim."
    end
  end

  self.sim = CoopSim.new({
    data = game.data,
    ruleset = ruleset,
    game = game,
    damage = (not replayOnly) and eng.Damage or nil,
    status = eng.Status,
    turnOrder = eng.TurnOrder,
    -- The engine's builder, with a sprite mod's art put on the battler it
    -- hands back: a mod that draws by wrapping the engine's own battle
    -- screen never reaches this stage (issue #115).
    makeBattler = (not replayOnly) and eng.BattleState
      and eng.BattleState.makeBattler and function(data, mon, facePlayer, save)
        local battler = eng.BattleState.makeBattler(data, mon, facePlayer, save)
        if type(battler) == "table" then
          local pic = modStagePic(game, mon, facePlayer)
          if pic then battler.sprite = pic end
        end
        return battler
      end or nil,
    field = field,
    drain = field and CoopField.drain or nil,
    itemUse = (not replayOnly) and eng.ItemEffects and eng.ItemEffects.use or nil,
    experience = eng.Experience,
    movesAt = eng.Experience and eng.Experience.movesLearnedAt,
    trainerAI = (not replayOnly) and eng.TrainerAI or nil,
    -- The trainer the NPC side came from, and how many class actions it may
    -- spend. wAICount in the original; without it every gym leader would
    -- potion on every turn it was allowed to.
    trainer = opts.trainer,
    aiUses = opts.aiUses,
    save = game.save,
    facingSide = facingSide,
    onError = function(err)
      mod.log:warn("a move failed to resolve in a co-op battle (%s); the "
        .. "battle continues -- report the move it happened on", tostring(err))
    end,
    rng = rng,
    -- Gold has no makeBattler to attach one, and the classic stage draws
    -- `battler.sprite`: backs for our own side, fronts for the far one.
    picFor = gen2Mediated and function(mon, facePlayer)
      if type(mon) ~= "table" then return nil end
      local modPic = modStagePic(game, mon, facePlayer)
      if modPic then return modPic end
      return Battlefield.gen2MonPic(game, mon.species,
        facePlayer and "back" or "front", mon.shiny and true or false, mon)
    end or nil,
    -- Gen 3: the whole battler (C4 move rows for FIGHT, the cart's 64x64
    -- pics, the display name the referee narrates under).
    battlerFor = gen3 and function(mon, facePlayer)
      return M.gen3Battler(mon, facePlayer)
    end or nil,
  }, opts.slots)

  if not self.sim then
    return nil, "2-on-2 battles could not build the field."
  end

  -- The field was built before the sim had slots; point it at the real list
  -- now that there is one.
  if field then field.slots = self.sim.slots end

  if eng.TypeChart and eng.TypeChart.load then
    pcall(eng.TypeChart.load, game.data)
  end

  -- The engine's own subanimation player, driving the engine's own animation
  -- data. It draws in the classic 160x144 coordinate space with one player pic
  -- and one enemy pic, so drawAnim below translates each frame onto the slot
  -- that actually acted -- the same trick WideBattle uses to move an animation
  -- between two anchors it was not authored for.
  if eng.AnimPlayer and game.data.battle_anims then
    local ok, player = pcall(eng.AnimPlayer.new, game.data.battle_anims)
    if ok then self.animPlayer = player end
  end
  -- Which surround the presenter paints, decided before the first frame rather
  -- than on the first update (see `refreshLetterbox`).
  self:refreshLetterbox()
  -- Armed at construction rather than in `enter()`, so it is already true of
  -- the object src/Coop.lua's startBattle is about to push -- a screen that
  -- drew one frame before entering would otherwise show the arena first and
  -- then fade *in* from it. See "the way in" above.
  self.entryFrame = 0
  return self
end

-- ------- lifecycle

-- Announced to any mod that cares, on this mod's own event names.
--
-- **Not `battle.started` / `battle.ended`.** `mod.events:emit` is namespaced by
-- the loader -- a mod may only emit `mod.<id>.*` -- and that rule is a good
-- one: it is what stops any installed mod forging an engine event and having
-- every listener believe the engine said it. So a co-op battle says so under
-- its own name, and a mod that wants to hear about one listens for that.
--
-- The payload carries the same three things the engine's own battle events
-- carry, plus the slot roster, because "who is in it" is the question a
-- four-way battle raises that a 1v1 does not.
-- Tell the rest of the game a co-op battle happened.
--
-- **The engine's own `battle.started` and `battle.ended` never fire for one**,
-- and cannot be made to. `battle.started` is emitted from `BattleState:enter`,
-- and the trainer battle this displaced is taken off the stack before it ever
-- enters; `battle.ended` is emitted from `BattleState:finish`, and the co-op
-- flow calls that battle's `onFinish` directly rather than finishing it. So a
-- mod watching the engine's events sees nothing at all -- not a co-op battle
-- starting, and not a trainer being beaten by two people.
--
-- A mod cannot emit an engine event: `mod.events:emit` is namespaced to
-- `mod.<id>.*` precisely so that no mod can forge one. So these are the mod's
-- own, under `mod.rby_mmo.`, and the payload is shaped to be worth listening
-- to rather than to be a notification -- a listener that has to reach into
-- `battle` for everything might as well not have been told.
function M:announce(name, extra)
  -- A solo double is SOLO BATTLES' fight, not a co-op one: nobody else is in
  -- it, and a listener told "coop_battle_started" would count a lone trainer
  -- battle as a party battle.  The 1v1 solo screen announces nothing either.
  if self.soloDouble then return end
  local slots = (self.sim and self.sim.slots) or {}
  local human = 0
  for _, slot in ipairs(slots) do
    if slot.owner then human = human + 1 end
  end
  local payload = {
    -- The running battle, handed over as the engine's own `battle.started`
    -- hands over its BattleState. **Read only**: it is not a copy, so a
    -- listener that writes to it desyncs all four clients. Said in the README
    -- beside the snippet, which is where somebody writing a listener looks.
    battle = self,
    -- What *kind* of battle, as a word. This used to be the slot count -- a
    -- number, under a name that reads like a category -- so a listener asking
    -- "is this a party battle?" got `4` and could only be wrong.
    --
    -- Asked through `M:partyBattle`, which is the same question the RUN rule
    -- turns on -- one definition, so a listener and the rules can never
    -- disagree about which sort of battle this is.
    kind = self:partyBattle() and "party" or "npc",
    fighters = #slots,
    humans = human,
    -- Who this client is in it, so a listener does not have to work out which
    -- of the four is the player it is running inside.
    mine = self.mine,
    side = slots[self.mine] and slots[self.mine].side,
    host = self.host,
    trainerId = self.trainer and self.trainer.id,
    -- Whether it moves anybody's rating -- see Coop.ranksPoints.
    ranked = self.ranksPoints and true or false,
    slots = {},
  }
  for i, slot in ipairs(slots) do
    payload.slots[i] = {
      side = slot.side, owner = slot.owner, name = slot.name,
      species = slot.battler and slot.battler.mon and slot.battler.mon.species,
    }
  end
  for k, v in pairs(extra or {}) do payload[k] = v end
  local ok, err = pcall(function()
    mod.events:emit("mod.rby_mmo." .. name, payload)
  end)
  if not ok then
    mod.log:warn("could not announce %s (%s); the battle is unaffected",
      name, tostring(err))
  end
end

-- Which battle theme this is, decided by the engine's own rule rather than by
-- a guess here.
--
-- "trainer" is not good enough: a gym leader has their own theme, the rival's
-- last fight has another, and the rule that separates them reads a badge table
-- this mod has no business duplicating. So the engine's `computeMusicKind` is
-- run against a stand-in carrying the fields it reads -- trainer id (Lance /
-- Rival3), plus `oppClass` + `partyIndex` (badge gym leaders; Giovanni's gym
-- is #3, not #1). A client that joined by invitation and never met this
-- trainer would otherwise hear the ordinary trainer theme while the host
-- heard the gym leader's.
--
-- Answered once. The victory theme is `kind .. "Win"`, so a kind that moved
-- between the start of the battle and the end of it would answer the gym
-- leader's theme with the wrong jingle.
function M.musicKind(self)
  if self.cachedMusicKind then return self.cachedMusicKind end
  -- Party vs Wild is wildlife, not a trainer fight or a PvP link cue.
  if self.mode == "coop_wild" then
    self.cachedMusicKind = "wild"
    return "wild"
  end
  local kind = self.trainer and "trainer" or "link"
  -- Gen 3 has no Gen 1 music ladder to probe: the trainer's own theme is
  -- chosen by class inside Gen.playBattleMusic's Gen 3 arm (the song
  -- battle_bridge.lua would pick), so the kind is only the wild / trainer /
  -- link reading.
  if self.trainer and not self.gen3 then
    -- Badge gym leaders key victories as oppClass#partyIndex. Prefer
    -- self.oppClass / self.partyIndex (PROTOCOL 20 invite path) so Brock is
    -- not stuck on "trainer". Trainer.id alone still covers Lance / Rival3.
    -- After a generation=2 headless load, Gen2Compat may have shimmed
    -- BattleState without a working computeMusicKind — fall back to the same
    -- victories / rival / Lance rules (audio/play_battle_music.asm).
    local trainer = self.trainer
    local oppClass = self.oppClass
      or trainer.oppClass
      or trainer.id
      or trainer.class
    local partyIndex = tonumber(self.partyIndex)
      or tonumber(trainer.partyIndex)
      or 1
    local eng = engine
    local decided
    if eng and eng.BattleState and type(eng.BattleState.computeMusicKind) == "function" then
      local probe = setmetatable({
        kind = "trainer",
        trainer = trainer,
        oppClass = oppClass,
        partyIndex = partyIndex,
      }, { __index = eng.BattleState })
      local ok, result = pcall(eng.BattleState.computeMusicKind, probe)
      if ok and type(result) == "string" then decided = result end
    end
    if not decided then
      if trainer.id == "OPP_RIVAL3" then
        decided = "final"
      else
        local okV, victories = pcall(require, "data.scripts.victories")
        local reward = okV and victories
          and oppClass
          and victories[oppClass .. "#" .. tostring(partyIndex)]
        if (reward and reward.badge) or trainer.id == "OPP_LANCE" then
          decided = "gym"
        end
      end
    end
    if decided then kind = decided end
  end
  self.cachedMusicKind = kind
  return kind
end

-- Display name for the opening "Wild X appeared!" line (Gen 1 BattleState).
-- Prefer the stashed encounter mon; else the first ownerless field party lead.
function M:wildIntroName()
  -- Gen 3: a wild mon's nickname is "" (the cart's own), so the species name
  -- the cart would print is asked for by number.
  if self.gen3 then
    local mon = self.wildCatchMon
    if type(mon) ~= "table" and self.sim then
      for _, slot in ipairs(self.sim.slots or {}) do
        if slot.owner == nil then mon = slot.party and slot.party[1] break end
      end
    end
    if type(mon) == "table" then
      return Sheet3.displayName(mon, tonumber(mon.species or mon.speciesId))
    end
    return "POKéMON"
  end
  local mon = self.wildCatchMon
  if mon then
    local name = mon.nickname or mon.species
    if type(name) == "string" and name ~= "" then
      return Wire.name(name) or name
    end
  end
  if self.wildParty and self.wildParty[1] then
    local sheet = self.wildParty[1]
    local name = sheet.species or sheet.speciesId
    if type(name) == "string" and name ~= "" then
      return Wire.name(name) or name
    end
  end
  if self.sim then
    for _, slot in ipairs(self.sim.slots or {}) do
      if slot.owner == nil then
        local lead = slot.party and slot.party[1]
        if lead then
          local name = lead.nickname or lead.species
          if type(name) == "string" and name ~= "" then
            return Wire.name(name) or name
          end
        end
      end
    end
  end
  return "POKeMON"
end

-- Display name for an on-field battler (Go! / sent out lines).
local function seatMonName(slot)
  local battler = slot and slot.battler
  if not battler then return "?" end
  return battler.name
    or (battler.mon and (battler.mon.nickname or battler.mon.species))
    or "?"
end

-- Wire-safe trainer/player label for "Name sent out Y!".
local function seatOwnerName(slot)
  if not slot then return "Someone" end
  local raw = slot.name
  if type(raw) == "string" and raw ~= "" then
    return Wire.name(raw) or raw
  end
  return "Someone"
end

-- Clear intro presentation flags (exit, forfeit, or battle over).
function M:clearIntroFlags()
  self.introBalls = nil
  self.introHide = nil
  self.growIn = nil
  self.showEnemyTrainer = nil
end

-- Display name for trainer appear / "sent out" lines (BattleState introText).
function M:trainerIntroName()
  -- A solo double is handed the label the 1v1 solo screen opens with
  -- (SoloBattle.gen3FoeLabel, as `peerName`), so both say the same name.
  if self.trainerLabel3 then return self.trainerLabel3 end
  local t = self.trainer
  -- Gen 3 names a trainer by class and name, as the cart's "X would like to
  -- battle!" / "X sent out Y!" do.
  if self.gen3 and type(t) == "table" then
    local parts = {}
    if type(t.className) == "string" and t.className ~= "" then parts[#parts + 1] = t.className end
    if type(t.name) == "string" and t.name ~= "" then parts[#parts + 1] = t.name end
    if #parts > 0 then return table.concat(parts, " ") end
  end
  -- The record's own `name`, whole: the text the engine's battle prints for
  -- this trainer (src/battle/BattleState.lua `self.trainer.name`,
  -- src/ui/gen2/BattleState.lua `battle.trainer.name`) -- Gold's "YOUNGSTER
  -- JOEY", Red's class names past ten letters.  Both clients hold one: the
  -- walk-in the engine's, an invite joiner its own data's (Coop.trainerFor,
  -- Gold's `trainerRecord2`), so the name never has to cross the wire.  It
  -- used to go through Wire.name -- the player-name sanitiser, cut at
  -- Config.NAME_MAX (10) -- which printed "YOUNGSTER  wants to battle!".
  if type(t) == "table" and type(t.name) == "string" and t.name ~= "" then
    return t.name
  end
  -- No record: the field's label for the NPC seat (Coop:npcSide), which did
  -- cross the wire and is Wire.label's, the class it was built from.
  if self.sim then
    for _, slot in ipairs(self.sim.slots or {}) do
      if slot.owner == nil and self:foeSide(slot.index) then
        local raw = slot.name
        if type(raw) == "string" and raw ~= "" then
          return Wire.label(raw) or raw
        end
      end
    end
  end
  return "Trainer"
end

-- Live foe party list for intro ball chrome (one row; shared tables once).
function M:foeIntroParty()
  if not self.sim then return nil end
  local seen, flat = {}, {}
  for _, slot in ipairs(self.sim.slots or {}) do
    if slot.owner == nil and self:foeSide(slot.index) and slot.party then
      if not seen[slot.party] then
        seen[slot.party] = true
        for _, mon in ipairs(slot.party) do
          flat[#flat + 1] = mon
        end
      end
    end
  end
  if #flat == 0 then return nil end
  return flat
end

-- Trainer theatrical intro: appear uses trainer face + foe ball row; foes are
-- hidden until their send-out (mirrors BattleState EnemySendOutFirstMon without
-- introSlide / trainer-back walk-off). Wild and party-vs-party never arm this.
-- Invite joiners often have a trainer record but nil trainerPic -- do not hide
-- foes behind an empty face; keep the old visible-foes / "2 on 2" open.
function M:usesTrainerIntro()
  if not self.trainer or not self.trainerPic then return false end
  if self.mode == "coop_wild" or self.mode == "coop_pvp" then return false end
  return true
end

-- Entrance cry via optional Sound (same clips BattleState:playEntranceCry).
function M:playEntranceCry(battler)
  local mon = battler and battler.mon
  if not mon then return end
  -- Gen 3: the cart's own cry for the species (the game3 m4a player).
  if self.gen3 then
    local sp = tonumber(mon.species or mon.speciesId)
    if sp then Gen3.audio.playCry(sp) end
    return
  end
  local Sound = engine and engine.Sound
  if not (Sound and Sound.playCry) then return end
  pcall(Sound.playCry, self.game.data, mon.species,
    mon.status == "SLP" and 37 or 11)
end

-- Grow-in scale for a slot this frame (nil when not growing). Stages match
-- BattleState:growInScale: 0 / 3/7 / 5/7 over ~12 frames, then full.
function M:growInScale(index)
  local grow = self.growIn
  if not grow or grow.slot ~= index then return nil end
  local f = grow.frame or 0
  return f < 3 and 0 or f < 7 and 3 / 7 or 5 / 7
end

-- After the trainer appear line: drop chrome / face, then sequential foe
-- send-outs (POOF + grow + cry) before the ally Go! gap.
function M:queueFoeIntroSendOut()
  self.messages[#self.messages + 1] = {
    act = function(battle)
      battle.introBalls = nil
      battle.showEnemyTrainer = nil
    end,
  }
  local name = self:trainerIntroName()
  local foes = {}
  for _, slot in ipairs((self.sim and self.sim.slots) or {}) do
    if self:foeSide(slot.index) then
      foes[#foes + 1] = slot
    end
  end
  if #foes == 0 then
    if self.introHide then
      for idx, _ in pairs(self.introHide) do
        local slot = self.sim and self.sim:slot(idx)
        if slot and slot.owner == nil then self.introHide[idx] = nil end
      end
    end
    return
  end
  for _, slot in ipairs(foes) do
    local idx = slot.index
    self:say(("%s sent\nout %s!"):format(name, seatMonName(slot)))
    -- Line, then the arc, then the burst -- the same three beats a refereed
    -- arrival gets (see `queueSendBall`), and the seat is already held under
    -- `introHide` for the whole of it.
    self:queueSendBall(idx)
    self.messages[#self.messages + 1] = {
      anim = "POOF_ANIM", from = idx, attackerIsPlayer = false,
    }
    self.messages[#self.messages + 1] = {
      act = function(battle)
        if battle.introHide then battle.introHide[idx] = nil end
        local s = battle.sim and battle.sim:slot(idx)
        local battler = s and s.battler
        if battler then
          battle.growIn = { slot = idx, frame = 0 }
          -- The arena's own send-out beat, at the same moment (see
          -- noteBattlefieldSpawn); growIn is the classic stage's.
          battle:noteBattlefieldSpawn(idx)
          battle:playEntranceCry(battler)
        end
      end,
    }
    self.messages[#self.messages + 1] = { wait = 12 }
  end
end

-- After the opening appear line: wait, then sequential viewer-centric
-- send-outs (my Go! → POOF/grow/cry, then partner sent out). Ball chrome is
-- cleared when the appear page advances (see messages dismiss / foe intro
-- clear act), not here.
-- The gap the engine leaves between the opening line and the first monster
-- coming out (BattleState's own constant, with the engine's default under a
-- build that does not export it).
local function sendOutWait()
  local ok, Timing = pcall(require, "src.core.Timing")
  if ok and Timing and Timing.BATTLE_START_SENDOUT then
    return Timing.BATTLE_START_SENDOUT
  end
  return 40
end

-- A refereed fight's intro is the **referee's** send-outs, so all this client
-- queues is the gap in front of them.
--
-- Both halves of the client-side intro are skipped in that case
-- (`queueFoeIntroSendOut` / `queueIntroSendOut`), and the reason is that they
-- were being played twice. The hub's `_start` emits one `send` per seat the
-- moment every party is uploaded, `medRows` narrates each one and `playEvents`
-- queues the swap that reveals it -- so a co-op player watched their monster
-- come out under "Go! X!", and then watched the same monster come out again a
-- second later under "ANN sent out X!", with `sim:sendOut` rebuilding every
-- battler underneath. Two sentences, two bursts, one arrival. The referee's
-- copy is the one that is kept: it is the one that is authoritative about
-- *which* monster (`mon` stamp), and it is the only one the other three
-- clients can be sure they are seeing the same version of.
--
-- The chrome still has to come down, and here that is this act's whole job:
-- the ball row and the trainer's face are dropped by the intro rows on the
-- client path, and with those gone nothing else would ever clear them.
function M:queueMediatedIntro()
  self.messages[#self.messages + 1] = {
    act = function(battle)
      battle.introBalls = nil
      -- The GBA double page's trainer stands until its send-out slide takes
      -- it off (`queueSlideOut3`).
      if not battle:slidesOnPage3() then battle.showEnemyTrainer = nil end
    end,
  }
  self.messages[#self.messages + 1] = { wait = sendOutWait() }
end

function M:queueIntroSendOut()
  local sendWait = sendOutWait()
  self.messages[#self.messages + 1] = { wait = sendWait }

  local mine = self.mine
  local mySlot = self:mySlot()
  self:say(("Go! %s!"):format(seatMonName(mySlot)))
  self:queueSendBall(mine)
  self.messages[#self.messages + 1] = {
    anim = "POOF_ANIM", from = mine, attackerIsPlayer = true,
  }
  self.messages[#self.messages + 1] = {
    act = function(battle)
      if battle.introHide then battle.introHide[mine] = nil end
      local slot = battle.sim and battle.sim:slot(mine)
      local battler = slot and slot.battler
      if battler then
        battle.growIn = { slot = mine, frame = 0 }
        -- The arena's own send-out beat, at the same moment (see
        -- noteBattlefieldSpawn); growIn is the classic stage's.
        battle:noteBattlefieldSpawn(mine)
        battle:playEntranceCry(battler)
      end
    end,
  }
  self.messages[#self.messages + 1] = { wait = 12 }

  local partner = self:partnerOf(mySlot)
  if not partner then
    -- Seats we hid in enter() but will not animate must not stay blank.
    if self.introHide then
      for idx, _ in pairs(self.introHide) do
        if idx ~= mine then self.introHide[idx] = nil end
      end
    end
    return
  end
  local pIndex = partner.index
  self:say(("%s sent out\n%s!"):format(
    seatOwnerName(partner), seatMonName(partner)))
  self:queueSendBall(pIndex)
  self.messages[#self.messages + 1] = {
    anim = "POOF_ANIM", from = pIndex, attackerIsPlayer = true,
  }
  self.messages[#self.messages + 1] = {
    act = function(battle)
      if battle.introHide then battle.introHide[pIndex] = nil end
      local slot = battle.sim and battle.sim:slot(pIndex)
      local battler = slot and slot.battler
      if battler then
        battle.growIn = { slot = pIndex, frame = 0 }
        -- The arena's own send-out beat, at the same moment (see
        -- noteBattlefieldSpawn); growIn is the classic stage's.
        battle:noteBattlefieldSpawn(pIndex)
        battle:playEntranceCry(battler)
      end
    end,
  }
  self.messages[#self.messages + 1] = { wait = 12 }
end

function M:enter()
  -- Gen 1: Music.playBattle(kind) via computeMusicKind. Gen 2: BattleMusic
  -- song labels (Gold has no data.audio.battle[kind] ladder). See Gen.
  -- Gen 3: the song battle_bridge.lua would pick (the trainer's own theme by
  -- class, the wild theme, or the link one for two parties), through
  -- Gen.playBattleMusic's Gen 3 arm -- or the fight's own theme a solo
  -- double was handed (`playBattleTheme3`).
  local eng = engine
  if self.gen3 then
    self:playBattleTheme3()
  elseif eng and eng.Music then
    Gen.playBattleMusic(self.game, {
      Music = eng.Music,
      kind = self:musicKind(),
      mode = self.mode,
      trainer = self.trainer,
      oppClass = self.oppClass,
      partyIndex = self.partyIndex,
    })
  end
  -- Arena load once per fight (Gen1 theatre), letting go of the last fight's:
  -- this one may be somewhere else. Soft-fail if the asset is missing --
  -- Battlefield.draw still paints a flat stand-in.
  if self:usesBattlefield() then self:ensureBattlefieldLoaded() end
  -- Intro ball chrome + hide ally humans until their Go!/sent-out step.
  -- Trainer theatrical: also hide foes and hold the trainer face through the
  -- appear line (no introSlide / trainer-back). Wild / party-vs-party leave
  -- foes visible and never arm a trainer face.
  self.introBalls = true
  self.introHide = {}
  local theatrical = self:usesTrainerIntro()
  -- A refereed fight hides **every** seat, both sides, whatever the mode: the
  -- referee sends one `send` per seat out of `_start` before the first turn
  -- opens (src/BattleSim/Turn.lua), and each of those is what reveals its own
  -- seat (`applySwap`). A seat left visible would be a monster standing on the
  -- arena before the sentence that puts it there -- the very complaint the
  -- doubled intro produced. Nothing is left hidden by a referee that never
  -- speaks: `failMediation` ends the battle, and `snapDisplay` reveals
  -- anything still held once the opening sends have played.
  local refereed = M.mediates(self.mode)
  for _, slot in ipairs((self.sim and self.sim.slots) or {}) do
    if refereed then
      self.introHide[slot.index] = true
    elseif slot.owner ~= nil and not self:foeSide(slot.index) then
      self.introHide[slot.index] = true
    elseif theatrical and self:foeSide(slot.index) then
      self.introHide[slot.index] = true
    end
  end
  if theatrical then
    self.showEnemyTrainer = self.trainerPic ~= nil
    local Sound = eng and eng.Sound
    if Sound and Sound.play then
      -- Gen 2 has no Trainer_Appeared clip; sfx() leaves the Gen 1 name and
      -- Sound.play soft-no-ops when the build lacks it. (Gen 3 has no Sound
      -- in the bag: the cart's trainer is announced by its encounter theme,
      -- already playing since the trainer spotted the player.)
      pcall(Sound.play, self.game.data, Gen.sfx(self.game, "Trainer_Appeared"))
    end
    if self.gen3 then
      -- The cart's own opening: "BUG CATCHER RICK would like to battle!" --
      -- or, for a solo double's two trainers, both of them at once
      -- (`openingLine3`).
      self:say(self:openingLine3())
    elseif Gen.generation(self.game) == 2 then
      -- pokecrystal WantsToBattleText: "<ENEMY>\nwants to battle!".
      self:say(("%s\nwants to battle!"):format(self:trainerIntroName()))
    else
      self:say(("%s wants\nto fight!"):format(self:trainerIntroName()))
    end
    if not refereed then self:queueFoeIntroSendOut() end
  elseif self.mode == "coop_wild" then
    -- Party vs Wild: same sentence solo wild uses (BattleState introText).
    self:say(("Wild %s\nappeared!"):format(self:wildIntroName()))
  else
    self:say("2 on 2 battle!")
  end
  -- The opening line is this client's either way -- it is the frame round the
  -- fight, not a send-out. What follows it is the referee's send-outs on a
  -- refereed fight and this client's own on any other. See `queueMediatedIntro`.
  if refereed then
    self:queueMediatedIntro()
  else
    self:queueIntroSendOut()
  end
  -- The cart's opening slide on the GBA double page, ahead of every line
  -- (`queueIntroSlide3`).
  self:queueIntroSlide3()
  self.phase = "messages"
  self.after = "choose"
  self:announce("coop_battle_started")
  -- ...and this is where a refereed fight is offered its field. Last, because
  -- everything above is what the player sees either way: an upload that goes
  -- nowhere leaves a client-simulated battle rather than a screen that never
  -- opened.
  self:uploadMediated()
end

-- The fanfare, once, when the result is known.
--
-- Gen 1 looks up `kind .. "Win"` (rival-final folds to gym). Gen 2 plays a
-- BattleMusic victory label. Guarded against a second call because a result
-- can be reached twice -- a forfeit racing the last knockout.
function M:playVictoryMusic()
  if self.result ~= "win" or self.victoryMusicPlayed then return end
  self.victoryMusicPlayed = true
  if self.gen3 then
    -- A fight whose kind named its jingle (newSoloDouble's `victorySong`: a
    -- Frontier trainer's MUS_VICTORY_TRAINER -- pret pokeemerald
    -- battle_main.c:4978 HandleEndTurn_BattleWon picks by the battle type,
    -- never the trainer class the resolver below reads) plays that one; one
    -- the cart cannot play is said once and the ordinary jingle plays.
    -- MediatedBattle:playVictoryMusic's twin.
    if self.victorySong3 ~= nil then
      if Gen3.audio.playSong(self.victorySong3) then return end
      if not self.victorySongWarned3 then
        self.victorySongWarned3 = true
        mod.log:warn("this fight's own victory jingle (%s) could not be played, so it takes "
          .. "the ordinary one; re-import the ROM from the title screen if the music is "
          .. "missing everywhere", tostring(self.victorySong3))
      end
    end
    Gen.playVictoryMusic(self.game, self:gen3MusicOpts())
    return
  end
  local eng = engine
  if not (eng and eng.Music) then return end
  Gen.playVictoryMusic(self.game, {
    Music = eng.Music,
    kind = self:musicKind(),
    mode = self.mode,
    trainer = self.trainer,
    oppClass = self.oppClass,
    partyIndex = self.partyIndex,
  })
end

-- Give back an item paid for on a turn that never happened.
--
-- Host-sim only: the bag is debited when the action is committed. Mediated
-- fights debit only after the hub `item` event, so there is nothing to refund
-- for a refused choice (never spent) or an accepted one (hub already spent).
function M:refundUnspent()
  if self.mediated then
    self.pendingItem = nil
    self.pendingItemSlot = nil
    self.owed = nil
    return
  end
  local id = self.owed
  self.owed = nil
  if not id then return end
  local inventory = self.game.save and self.game.save.inventory
  if not inventory then return end
  inventory[id] = (inventory[id] or 0) + 1
  self.itemList = nil
end

function M:exit()
  self:refundUnspent()
  self:clearIntroFlags()

  -- The world gets its music back on the way out, win or lose. The victory
  -- theme loops until something stops it -- each Defeated* song ends in a
  -- `sound_loop 0` -- so a win that did not restore here would follow the
  -- players back into the overworld and play there forever. The engine's own
  -- finish() restores unconditionally for the same reason.
  local eng = engine
  if self.gen3 then
    Gen.restoreMapMusic(self.game)
  elseif eng and eng.Music then
    Gen.restoreMapMusic(self.game, { Music = eng.Music })
  end
  if self.onDone and not self.reported then
    self.reported = true
    self:announce("coop_battle_ended", { result = self.result or "draw" })
    self.onDone(self.result or "draw", self.toLearn)
  end
end

-- Inner columns of the bottom box (20-tile box, one tile of border each side).
-- Every battle line and every list label is cut to this so nothing paints past
-- the right edge -- Gen 1's own fight box is the same budget.
local BOX_COLS = 18
local BOX_ROWS = 2

-- Soft-wrap / page the bottom box. ClassicBattle owns the algorithm so
-- 1v1 and co-op cannot drift (whitespace collapse, 18×2 pages).
local function wrapBoxLines(text, width)
  return ClassicBattle.wrapBoxLines(text, width or BOX_COLS)
end

-- Gen 3 pages at the GBA box's width -- MediatedBattle's GEN3_BOX_COLS, so a
-- line pages the same on both screens -- and cutting a referee sentence at the
-- GB box's 18 would page nearly every one of them.
local GEN3_BOX_COLS = 30
local function pageBoxText(text)
  if Gen3.active() then return ClassicBattle.pageBoxText(text, GEN3_BOX_COLS) end
  -- Red / Gold: an explicit `\n` is the cart's row break, scrolled the way
  -- the cart's `cont` scrolls it (K18; ClassicBattle.pageBoxText).
  return ClassicBattle.pageBoxText(text, BOX_COLS, true)
end

-- One step on a vertical list. UP/DOWN move; LEFT/RIGHT are aliases (same habit
-- as the target column and the move list). Clamped at both ends unless `wrap`
-- is true -- then it rings like Gen 1 FIGHT / ITEM (and 1v1
-- MediatedBattle:updateMoveMenu). SWITCH / replace / RUN stay clamped.
local function listPress(index, count, input, wrap)
  if count < 1 then return nil end
  local step = 0
  if input:wasPressed("up") or input:wasPressed("left") then step = -1
  elseif input:wasPressed("down") or input:wasPressed("right") then step = 1 end
  if step == 0 then return nil end
  local want = (index or 1) + step
  if wrap then
    return ((want - 1) % count) + 1
  end
  return math.max(1, math.min(count, want))
end

-- The battle-command grid. Each arrow moves on its own axis and clamps at the
-- edge (BattleState / WideBattle).
--
-- `cols` is how many columns the menu is *actually drawn in*, and it has to be
-- passed rather than assumed: the classic 160×144 chrome and Gen 2 draw the
-- four commands 2×2, but the modern band lays them out four across whenever it
-- has the width for it (`Battlefield.bandGridCols`). Stepping a 2×2 grid under
-- a 1×4 paint sent LEFT/RIGHT nowhere from FIGHT and made UP/DOWN jump two
-- slabs -- the highlight landed on a button that is not next to the one it
-- left. Defaults to 2, which is byte-identical to what this did before: for
-- cols == 2 and count == 4 the row clamp below is the same 1 it was hard-coded
-- to, and for any smaller count the out-of-range guard already refused the
-- move.
local function gridStep(index, count, direction, cols)
  cols = math.floor(tonumber(cols) or 2)
  if cols < 1 then cols = 2 end
  local lastCol = cols - 1
  local lastRow = math.max(0, math.ceil(count / cols) - 1)
  local row = math.floor((index - 1) / cols)
  local col = (index - 1) % cols
  if direction == "left" then col = math.max(0, col - 1)
  elseif direction == "right" then col = math.min(lastCol, col + 1)
  elseif direction == "up" then row = math.max(0, row - 1)
  elseif direction == "down" then row = math.min(lastRow, row + 1)
  else return index end
  local moved = row * cols + col + 1
  if moved > count then return index end
  return moved
end

local GRID_KEYS = { "left", "right", "up", "down" }

local function gridPress(index, count, input, cols)
  for _, key in ipairs(GRID_KEYS) do
    if input:wasPressed(key) then return gridStep(index, count, key, cols) end
  end
  return nil
end

function M:say(text)
  -- A solo double is also handed the cart's own after-words by
  -- src/SoloBattle.lua (the defeated line, the defeat speech, the prize, the
  -- whiteout), straight out of the text pack: a blank line there is the
  -- printer's `\p` (Gen3.battleText), a page of its own on the cart, and a
  -- line may still carry the printer's raw codes -- MediatedBattle:say's two
  -- rules, which its 1v1 twin of this fight has always applied.
  if self.soloDouble and type(text) == "string" then
    local before, said = #self.messages, text
    if text:find("\\", 1, true) then text = Exp3.cleanText(text) end
    if text:find("\n%s*\n") then
      for part in (text .. "\n\n"):gmatch("(.-)\n%s*\n%s*") do
        if part ~= "" then self:say(part) end
      end
    else
      for _, page in ipairs(pageBoxText(text)) do
        self.messages[#self.messages + 1] = page
      end
    end
    self:slideInForSpeech3(said, before)
    return
  end
  for _, page in ipairs(pageBoxText(text)) do
    self.messages[#self.messages + 1] = page
  end
end

-- A lone trainer's own speech at the end of a solo double -- its lose text
-- after "<PLAYER> defeated <TRAINER>!" (pret BattleScript_LocalTrainerBattleWon:
-- `trainerslidein BS_ATTACKER`, then STRINGID_TRAINER1LOSETEXT), or its win
-- text over a loss (BattleScript_RivalBattleLost, Emerald's
-- LocalBattleLostPrintTrainersWinText: `trainerslidein`, then
-- STRINGID_TRAINER1WINTEXT) -- is said by src/SoloBattle.lua as the trainer
-- record's own `defeatText` / `victoryText` (M:_trainerWon3, M:_settle3), the
-- table this screen holds as `trainer`.  The trainer slides back in with the
-- speech's first page, onto the classic page where the cart's
-- OpponentHandleTrainerSlide stops it (`gen3Figures3`, M.END_PIC_X3), and
-- stays for the rest of the ending -- a pair's ending's rule (`sayTrainer3`),
-- which `sayPairDefeated3` and the kinds drive themselves.  `before` is where
-- the speech's pages begin in the queue.  True when it tagged one.
function M:slideInForSpeech3(text, before)
  if not self.soloDouble or self.pair3 then return false end
  local t = type(self.trainer) == "table" and self.trainer or nil
  if not t or type(text) ~= "string" or text == "" then return false end
  if text ~= t.defeatText and text ~= t.victoryText then return false end
  local first = self.messages[(tonumber(before) or 0) + 1]
  if first == nil then return false end
  if type(first) ~= "table" then
    first = { text = first }
    self.messages[before + 1] = first
  end
  if first.trainer3 == nil then first.trainer3 = "a" end
  return true
end

function M:mySlot() return self.sim:slot(self.mine) end

-- ------- input
--
-- The same four commands the original offers, as a 2x2 grid
-- (FIGHT/SWITCH over ITEM/RUN), navigated with every d-pad direction.

-- How long a freshly shown line is safe from the button that dismisses it.
--
-- A line used to offer its dismiss window on the very tick it was created:
-- `shown` is set and the A/B check below runs in the same call, before one
-- frame has painted it. So a player holding A through a battle -- which is
-- every player -- swallowed lines they never saw, and the ones printed by a
-- menu that answers itself were invisible: press A on ITEM with an empty bag
-- and "You have nothing to use!" was queued, shown and eaten inside a single
-- frame, leaving a flicker and a menu that appeared to do nothing at all.
--
-- A quarter of a second is longer than any button edge and shorter than any
-- deliberate press, and it is a floor rather than a delay: the auto-advance
-- below is untouched, so nothing waits longer than it did.
local MSG_MIN_DWELL = 0.25

-- ...and how long a line stays up when nobody presses anything. Named rather
-- than written twice: the run-consent states read it too (M:updateRunAsk), and
-- two copies of a timing constant are two things to move separately.
local MSG_AUTO_ADVANCE = 1.6

-- Real seconds for stall / wait clocks.
--
-- `update` is handed FixedStep's logic dt (always 1/60 per step). GameSpeed
-- multiplies how *many* steps run per real second, not the dt value -- so at
-- 10X the countdown used to burn ten display-seconds per real second while a
-- Node hub (Date.now) still had a wall minute left. Prefer love.timer wall
-- time for ordinary steps. Multi-second `dt` arguments (the suite's scripted
-- jumps) stay authoritative so headless tests can advance a clock without a
-- timer.
--
-- `key` names the clock's own mark, for a caller with more than one a frame.
local STEP = 1 / 60
local function stallDelta(self, dt, key)
  key = key or "_stallWall"
  dt = dt or 0
  if dt > STEP * 2 then return dt end
  local timer = rawget(_G, "love")
  timer = timer and timer.timer
  local getTime = timer and timer.getTime
  if type(getTime) ~= "function" then
    return dt
  end
  local ok, now = pcall(getTime)
  if not ok or type(now) ~= "number" then
    return dt
  end
  local prev = self[key]
  self[key] = now
  if prev == nil then return 0 end
  local elapsed = now - prev
  if elapsed < 0 then return 0 end
  -- Same anti-spiral ceiling FixedStep uses after a hitch / alt-tab.
  if elapsed > 0.25 then elapsed = 0.25 end
  return elapsed
end
M.wallDelta = stallDelta

function M:update(dt)
  self.frame = self.frame + 1
  -- The surround the presenter paints round this screen depends on which stage
  -- is up, and it reads the answer off this object every frame (see
  -- `refreshLetterbox`).
  self:refreshLetterbox()
  -- Arena effects advance on wall time whatever the phase: a lunge or a sink
  -- started under one phase must not freeze because a menu opened over it.
  self:stepFx(dt)
  -- ...and the GBA page's general-clip beats (`classicBeat3`), on the same clock.
  self:stepClassicFx3(dt)
  -- Gen 2 charge can set vanished/chargeMove with no anim row. Start the
  -- hide from that state so Dig/Fly still leave the seat.
  self:syncVanishHolds()
  -- Grow-in advances on the same fixed step as the engine's AnimateSendingOutMon.
  if self.growIn then
    self.growIn.frame = (self.growIn.frame or 0) + 1
    if self.growIn.frame >= 12 then self.growIn = nil end
  end
  -- The way in, counted on the same fixed step and dropped the instant it is
  -- spent so the ordinary case is one nil test a frame. Nothing waits on it:
  -- the battle underneath is running from frame one, and the veil is only what
  -- the player can see of it. See "the way in".
  if self.entryFrame then
    self.entryFrame = self.entryFrame + 1
    if self.entryFrame >= M.ENTRY_FRAMES then self.entryFrame = nil end
  end
  if self.sim and not self.result then
    self:stepFocusSlides()
  end
  local input = self.game.input

  -- The hub opens the fight once every seat has uploaded. Until then the field
  -- is empty (`introHide`) and no button does anything, so a seat that never
  -- uploads must not hold the others here.
  if self.medUploaded and not (self.mediated or self.soloDouble or self.result) then
    self.readyClock = (self.readyClock or 0) + stallDelta(self, dt, "_readyWall")
    if self.readyClock >= Config.COOP_READY_TIMEOUT then self.medFailed = true end
  end
  if self.medFailed and not self.result then
    self:failMediation()
  end

  if self.net then
    self:drainNet()
    self:tickStalls(dt or 0)
  end

  if self.phase == "messages" then
    -- An animation holds the queue while it runs, so a move's flash lands
    -- before the line that says what it did -- the engine's own ordering.
    if self.anim then
      if self.animPlayer and self.animPlayer.update then
        pcall(self.animPlayer.update, self.animPlayer)
      end
      -- Same contract as BattleState: poll SE_* / sound rows after each tick.
      self:pollAnimEffects()
      local done = true
      if self.animPlayer and self.animPlayer.isDone then
        local ok, finished = pcall(self.animPlayer.isDone, self.animPlayer)
        done = (not ok) or finished
      end
      -- ...and a row that started an arena effect is held for as long as that
      -- effect plays, on top of whatever the engine's player wanted. The row
      -- *is* the throw: one that ended first would cut the arc off mid-air and
      -- let the next line print over a ball still in flight. Only ever set on
      -- the battlefield path (`startBallFx`), so classic and Gen 2 keep the
      -- player's own timing exactly.
      if self.animHold then
        self.animDwell = (self.animDwell or 0) + (dt or 0)
        if self.animDwell < self.animHold then done = false end
      end
      if done or (input and input:wasPressed("b")) then
        -- Hit thud after the flash (PlayApplyingAttackSound timing).
        self:applyPendingHitFx()
        self.anim = nil
        self.animHold = nil
        self.animDwell = nil
      end
      return
    end
    -- ------- a display beat: the gap that makes two things two things
    --
    -- Some of the chronology is a *pause* rather than a thing being drawn. The
    -- trainer's shout has to be on screen before the monster leans in, and the
    -- defender has to flash before its bar starts falling -- otherwise the two
    -- halves land in the same tick and read as one event with decoration on it.
    --
    -- Held here, and queue-pure: the row that was about to start goes back at
    -- the head of the queue (`splitCalloutBeat`, `splitHitBeat`) and this is
    -- the gap in front of it. Exactly what `startBallFx` does to give a SHAKE
    -- row's extra wobbles a row each -- still one thing at a time, and the
    -- queue is still the only sequencer.
    --
    -- Held like an animation is, and for the same reasons: the line already on
    -- screen stays up (nothing here touches `shown`), the dwell clock below is
    -- not ticked while it runs, and B skips it. The tick the beat *ends* on
    -- falls straight through to the row waiting behind it rather than spending
    -- a frame doing nothing.
    if self.beatHold then
      self.beatDwell = (self.beatDwell or 0) + (dt or 0)
      if self.beatDwell < self.beatHold
         and not (input and input:wasPressed("b")) then
        return
      end
      self.beatHold = nil
      self.beatDwell = nil
    end
    -- A falling bar holds the queue exactly as an animation does, and -- like
    -- the engine's -- it cannot be hurried. `UpdateHPBar` is not a text page:
    -- the engine reads the button only for a page that has finished printing,
    -- so A and B do nothing here. Stepped once per call rather than by `dt`,
    -- because this screen's update runs on the same fixed 60Hz step the engine
    -- counts its frames in.
    if self.draining then
      self:stepDrain()
      return
    end
    -- ...and a filling exp strip holds it the same way, for the same reason:
    -- it is a bar crawling on the cart's own unskippable loop, not a text page
    -- with a button to answer it.
    if self.expFilling then
      self:stepExpFill()
      return
    end
    -- The evolution movie holds the queue the same way a filling strip does:
    -- it is not a text page, A does not skip it, and MSG_AUTO_ADVANCE must
    -- not dismiss "is evolving!" while the flash is still running.
    if self.evolving then
      self:stepEvolve()
      return
    end
    if self.faintFx then
      self:stepFaint()
      return
    end
    -- A swap costs no time at all: it is the moment the screen catches up with
    -- a send-out the field applied a while ago, and everything the departed
    -- monster was owed has just finished playing. Taken here rather than in
    -- the effect branch below because it neither blocks nor clears the line on
    -- screen -- "CAL sent out X!" is printed over a field that already has X
    -- standing on it, which is the order the original prints it in. Drained in
    -- a loop so a slot swapped twice in one turn does not cost a frame each.
    while true do
      local head = self.messages[1]
      if type(head) == "table" and head.swap then
        table.remove(self.messages, 1)
        self:applySwap(head)
      else
        break
      end
    end
    if #self.messages > 0 then
      -- An effect runs *under* the line already on screen.
      --
      -- These used to wait for `self.shown` to clear, which meant the box went
      -- blank for the whole of every flash and every drain: the monster was
      -- hit by a move nothing on screen still named. The engine keeps the last
      -- page up while its effects play, so the head of the queue is taken as
      -- soon as it is an effect, `shown` is left where it is, and the dwell
      -- clock below is not ticked while one runs -- a line must not time out
      -- in the middle of the thing it is describing.
      local head = self.messages[1]
      if type(head) == "table"
         and (head.anim or head.drain or head.faintfx or head.expfill
              or head.evolve or head.wait or head.act or head.ballsend
              or head.vfxrow or head.shakefx or head.slide3) then
        -- Hold wait/act/anim behind opening appear line(s). Drop ball chrome
        -- when the post-appear wait starts (not on every page advance), so a
        -- multi-page appear does not begin the gap early.
        if (head.wait or head.act or head.anim)
           and self.shown ~= nil and self.introBalls then
          -- fall through to dwell
        elseif head.wait then
          if self.introBalls then self.introBalls = nil end
          -- ...and takes the trainer's face down -- except where the cart's
          -- send-out slide does (`queueSlideOut3`): there it stands until
          -- its monsters come out.
          if self.showEnemyTrainer and not self:slidesOnPage3() then
            self.showEnemyTrainer = nil
          end
          head._t = (head._t or 0) + 1
          if head._t >= (tonumber(head.wait) or 0) then
            table.remove(self.messages, 1)
          end
          return
        else
          table.remove(self.messages, 1)
          if head.act then
            if type(head.act) == "function" then pcall(head.act, self) end
          elseif head.ballsend then
            self:startSendBall(head)
          elseif head.slide3 then
            -- A trainer slide on the GBA double page (`startSlide3`).
            self:startSlide3(head)
          elseif head.anim then
            self.acting = head.from or self.acting
            self:startAnim(head)
          elseif head.drain then
            self:startDrain(head)
          elseif head.expfill then
            self:startExpFill(head)
          elseif head.evolve then
            self:startEvolve(head)
          elseif head.vfxrow then
            -- **Takes no hold.** The sentence this belongs to is the very next
            -- row and the effect is meant to run under it; holding here would
            -- put half a second of empty arena between the item being used and
            -- the box saying so.
            self:emitVfx(head.vfxrow, head.slot, head.from)
          elseif head.shakefx then
            -- Red's follow-on shake (Mediated.followShake): its hold, or
            -- nothing on the classic page.
            self:startShakeRow(head)
          else
            self:startFaint(head)
          end
          return
        end
      end
      if self.shown == nil then
        local next = table.remove(self.messages, 1)
        local fromSlot = nil
        if type(next) == "table" then
          self.acting = next.from or self.acting
          fromSlot = next.from
          -- A solo double's ending line said with a trainer on the field
          -- (`sayTrainer3`): that trainer comes in as its line does.
          if next.trainer3 ~= nil then self.endTrainer3 = next.trainer3 or nil end
          next = next.text
        end
        -- Hub / playEvents lines skip M:say, so wrap here too: a single long
        -- referee sentence must not paint past the box edge.
        if type(next) == "string" then
          local pages = pageBoxText(next)
          next = pages[1]
          for i = #pages, 2, -1 do
            table.insert(self.messages, 1, pages[i])
          end
          -- Bubble when a human-owned mon's "used MOVE" line lands (Gen1
          -- theatre). fromSlot is preferred; mediated msg rows often omit it
          -- and leave the actor on self.acting from the prior row.
          --
          -- ...and only when the anim row beside it has not shouted already.
          -- One attack reaches the bubble from both rows, and the referee does
          -- not agree with itself about their order (the Node half emits the
          -- anim first, CoopSim the sentence), so `noteBattlefieldBubble` owns
          -- the "once per attack" rule and answers whether this call is the
          -- one that raised it.
          local _, raised = self:noteBattlefieldBubble(fromSlot or self.acting,
            next)
          -- ...and a shout *raised* by an announcement line is a **new attack**,
          -- so the callout beat is owed again. This is what keeps a multi-hit
          -- move to one shout: the coop queue announces once and then puts an
          -- anim row in front of every strike, all of them stamped with the
          -- same actor, so `splitCalloutBeat` needs something other than the
          -- row itself to tell "the move started" from "it landed again". A
          -- line that merely refreshed the shout the anim row already made is
          -- the same attack and re-arms nothing.
          if raised then self.calloutSpent = nil end
        end
        self.shown = next
        self.msgClock = 0
      end
    end
    -- ------- the dwell, which the **last** line of a queue is owed too
    --
    -- This used to live inside the queue check above, and that is the whole of
    -- the reported flicker. A line is *removed* from the queue at the moment
    -- it is shown, so the last one leaves the queue empty -- and on the very
    -- next tick the handover below cleared it and opened a menu over the top,
    -- whatever the player did. Every batch's final line therefore got exactly
    -- one frame, and a batch of exactly one line -- "You have nothing to
    -- use!", "There's no one else to send out!" -- was never readable at all:
    -- press A on an empty bag and the menu blinked and did nothing.
    --
    -- So the queue and the line on screen are two separate questions now. A
    -- line is up until it is dismissed, and only then is the box handed back.
    if self.shown ~= nil then
      self.msgClock = (self.msgClock or 0) + (dt or 0)
      -- advanced by A, or by a short dwell, so a long exchange does not need
      -- four buttons pressed for every hit -- but not before the line has been
      -- on screen long enough to be read (see MSG_MIN_DWELL). The clock is not
      -- ticked while an effect runs, so the floor is a quarter of a second of
      -- the line actually being *up*, not of wall time under a flash.
      local advance = false
      if self.msgClock >= MSG_MIN_DWELL
         and input
         and (input:wasPressed("a") or input:wasPressed("b")) then
        advance = true
      elseif self.msgClock > MSG_AUTO_ADVANCE then
        advance = true
      end
      if advance then
        self.shown = nil
      end
      return
    end
    -- A row that carried no text at all (an empty `msg` event) leaves nothing
    -- on screen and nothing to wait for -- the next tick takes the row behind
    -- it rather than treating the queue as spent.
    if #self.messages > 0 then return end
    -- A solo double's PAY DAY line, held back by `payDay3` until the rest of
    -- the ending has been read: the cart says it after the prize
    -- (BattleScript_LocalTrainerBattleWon, then PayDayMoneyAndPickUpItems),
    -- and the prize is src/SoloBattle.lua's, said behind `onOutcome`.
    if self.result and self:sayPayDay3() then return end
    -- The catch's naming prompt, owed since `grantCatch` and asked here:
    -- everything the ending had to say has been read, and the screen is about
    -- to pop. It takes this tick (the push makes it no longer the top of the
    -- stack), and `finish` runs on the tick after the player answers.
    if self.result and self:askOwedNickname() then return end
    if self.result then return self:finish() end
    -- The queue is empty and nobody is mid-effect, so whatever the bars were
    -- animating towards is simply where they are. Snapped rather than left to
    -- arrive on its own: the next thing to happen is a menu, and a bar still
    -- creeping under one is a bar that will still be creeping when the answer
    -- to that menu resolves.
    self:snapDisplay()
    -- ...and the box is handed back empty. The line that was on it has already
    -- been dismissed by the dwell above -- including the case this clear was
    -- written for, a queue that *ends* on an effect row and pops it while
    -- `shown` is still set. That line now keeps the box until it is dismissed
    -- like any other, rather than either vanishing on the next tick or sitting
    -- there through the whole of the next wait, on top of the wait and
    -- spectating lines that exist to say the battle has not hung. Cleared here
    -- anyway, because the clock has to be put away and a `shown` that somehow
    -- survived would outlive the phase that owns it.
    self.shown = nil
    self.msgClock = nil
    -- ------- and `acted` is deliberately NOT cleared here
    --
    -- This used to reset it, on the reading that a menu about to open is a
    -- turn nobody has answered yet. It is not: the four clients leave the
    -- messages phase at their own pace -- each line is held until *that*
    -- player dismisses it -- so somebody who reads quickly commits while
    -- somebody else is still two lines behind, and the `act` that arrives
    -- meanwhile was thrown away by this clear the moment the slow reader
    -- finally reached their menu. The wait line then named a player who had
    -- already answered, for the rest of the turn.
    --
    -- The turn boundary is covered where the turn actually turns: `tryResolve`
    -- clears it on the host beside `pending`, and `applyTurn` clears it on
    -- every replayer -- above its seq-gap early return, so a turn that arrives
    -- out of order still resets the answers. Both of those happen once per
    -- turn, which is the thing being counted; this handover happens whenever a
    -- batch of messages runs out, which is not.
    -- ...on to whatever this batch was leading to -- **unless somebody still
    -- owes a send-out**, in which case the field is a monster short and there
    -- is no turn behind these messages to answer yet. The box is handed back to
    -- the wait line naming them (`waitLine` reads the same `awaiting` flag) and
    -- the grid stays shut until the send lands and the referee opens the turn
    -- for real. See `M:replaceHold`.
    if self:replaceHold() then
      self.phase = "wait"
    else
      self.phase = self.after or "choose"
    end
    -- ...and this is where the turn deadline starts, on the host. See
    -- `M:openTurn` for why it is stamped here and nowhere else.
    self:openTurn()
    -- ...and the countdown the *other three* read starts from the same event.
    -- It is a display of the host's budget, so it has to be measured from the
    -- moment the turn became answerable and not from the moment this particular
    -- client got round to answering -- see the tick in `tickStalls`. Reset on
    -- every client, host included, because the host is showing the same line.
    self.waitShown = 0
    -- ...and so are both halves of the "this wait has gone wrong" state, for
    -- the same reason: a new turn is a new wait, owed its own question if it
    -- too runs past the number it is showing (see `tickStalls`).
    --
    -- `wedged` is cleared here and not only inside `unwedge`, and that matters
    -- more than it looks: a client that flagged a wait and then recovered the
    -- ordinary way -- the host's `res` finally arriving -- would otherwise hold
    -- the flag for the rest of the battle, and the *next* snapshot it ever
    -- received, for any reason, would reopen a menu behind a playing batch.
    -- That is precisely the case `unwedge` promises cannot happen.
    self.wedgeAsked = nil
    self.wedged = nil
    -- ...and this is where the host-silence clock starts, too.
    --
    -- It measures a host that has stopped answering, so it has to be measured
    -- from the moment the host owes an answer -- the handover -- rather than
    -- from its last message. Ticked from the last `res` instead, it was
    -- counting the *narration* that message produced (a dozen lines at
    -- MSG_AUTO_ADVANCE apiece is twenty seconds) plus the deliberation after
    -- it, which together routinely exceed COOP_STALL_TIMEOUT on a perfectly
    -- healthy battle: the 75-versus-60 headroom the timeout is documented to
    -- have only exists if the 60 and the 75 start at the same event.
    self.hostClock = 0
    return
  end

  -- Your own monster comes back to the front the moment the turn is yours to
  -- decide, which is when you need to see it.
  if self.phase == "choose" or self.phase == "move"
     or self.phase == "target" or self.phase == "mimic" then
    self.acting = nil
    self.hitSlot = nil
  end
  -- A replacement outranks the turn: this slot has nothing on the field, so
  -- there is no move for it to make until one is chosen.
  if self.replacing then return self:updateReplace(input) end
  -- ...and a run consent outranks whatever was underneath it, the same way and
  -- for the same reason: it is a question this player has to answer before the
  -- menu behind it means anything.
  --
  -- Placed **after** the messages branch above, which returns while a batch is
  -- still being read -- so an ask that arrives mid-narration is deferred to the
  -- handover rather than opening a picker over the top of a turn nobody has
  -- finished watching. (And if that turn's own `res` gets there first, it takes
  -- the ask down with it: see `playEvents`.)
  if self.runAsk then return self:updateRunAsk(input, dt) end

  -- Out of the fight, and so out of the decisions.
  --
  -- A player whose last monster fell has nothing to send out and nothing to
  -- act with -- the host already stops waiting on their slot, and files
  -- nothing for it. Without this they were still shown the command menu,
  -- picked a move, and were dropped into "wait" while the turn resolved
  -- around them: a menu that answers nothing, offered over and over, for the
  -- rest of a battle they are no longer in. Their side is still alive while
  -- their partner stands, so the right state is watching, not leaving.
  if self:spectating() then
    self.phase = "wait"
    return
  end

  -- A solo double asks its seats in order, and the one whose menu opens is
  -- settled here, at the moment it opens: a seat the referee has already
  -- answered for (a recharge, a rampage -- its `chose` lands after the
  -- `turn`), that this screen has already filed for, or that has nobody
  -- standing in it is passed over, and a turn with no seat left to ask waits
  -- on the referee. See `syncChooser`.
  if self.ownSlots and self.mediated and self.phase == "choose"
     and not self:syncChooser() then
    return
  end

  if self.phase == "choose" then return self:updateCommand(input) end
  if self.phase == "move" then return self:updateMove(input) end
  if self.phase == "target" then return self:updateTarget(input) end
  if self.phase == "mimic" then return self:updateMimic(input) end
  if self.phase == "switch" then return self:updateSwitch(input) end
  if self.phase == "item" then return self:updateItem(input) end
  if self.phase == "item_party" then return self:updateItemParty(input) end
  if self.phase == "item_move" then return self:updateItemMove(input) end
  -- "wait" does nothing but let drainNet do its work
end

-- Who this client is waiting for, and how long it has been waiting.
--
-- Returns a name and the seconds left on that wait, or nil when nothing is
-- being waited on. Answered on every client from the field itself rather than
-- from the host's bookkeeping: the slot that owes an answer is marked on all
-- four copies, so all four can name the same person.
--
-- The clock each client shows is its own -- a replayer cannot read the host's
-- -- and all four start theirs on the **handover**, the moment the last of a
-- turn's messages is dismissed and the box is handed back. That is an event
-- every client reaches from its own copy of the same batch, which is why the
-- four numbers say the same thing rather than merely something similar.
-- Returns the **budget first** and the name second, and that order is load
-- bearing: callers ask `if self:waitingOn() then`, and a general wait has no
-- name to give -- so a signature that led with the name answered "no, nothing
-- is being waited for" in exactly the case where something was, and the clock
-- never started.
--
-- The general wait answers COOP_TURN_TIMEOUT on **every** client, and that is
-- honest again now that the host really enforces it (see `tickStalls`). It was
-- not, for one release: the only clock at that budget forfeited the host to
-- itself and never touched an idle player, so three of the four clients
-- counted down a number nothing would act on. What each client counts is still
-- its own -- a replayer cannot read the host's -- and all four start it at the
-- handover, which is the same event the host's own deadline is stamped at.
-- ------- is the field paused on somebody else's replacement?
--
-- True while a *refereed* fight is inside the replace phase and the seat being
-- asked is not ours. That is the one state where a batch of messages runs out
-- and there is still nothing to answer: the referee has not opened a turn, it
-- has asked one seat for a send-out, and it will not resolve anything until
-- that seat answers. Handing the command grid back here is the bug this exists
-- to close -- a player picking a move at a foe seat that is empty, whose choice
-- the referee refuses (`Battle:submitChoice` rejects a standing seat's answer
-- in the replace phase) and who is then left in a menu nothing will take.
--
-- Read off `sim:awaiting` rather than off `medReplaceWait` on purpose: the flag
-- is set by the `choose` row and cleared by `CoopSim:sendOut`
-- (src/CoopSim.lua:214) the moment the referee's `send` for that seat is
-- applied in `playEvents`, so the hold ends on the event that answers it and
-- needs no clearing of its own. `medReplaceWait` is the phase gate -- it keeps
-- this off the host-simulated path, where the identical `choose` row means
-- something the local host is already clocking (`tickStalls`) and where the
-- grid's behaviour is not this round's to change.
--
-- Never against our own seat: that one has `replacing`, which outranks the
-- phase entirely (see `update`).
function M:replaceHold()
  if not self.mediated then return false end
  if self.result or self.replacing then return false end
  if not self.medReplaceWait then return false end
  local pending = self.sim and self.sim:awaitingChoice()
  return (pending ~= nil and not self:isMine(pending.index))
end

function M:waitingOn()
  if self.result or self.replacing then return nil end
  local pending = self.sim and self.sim:awaitingChoice()
  if pending and not self:isMine(pending.index) then
    return Config.COOP_CHOICE_TIMEOUT, (pending.name or "Someone")
  end
  if self.phase == "wait" then
    if self.mediated then
      return Config.BATTLE_CHOICE_TIMEOUT, nil
    end
    return Config.COOP_TURN_TIMEOUT, nil
  end
  return nil
end

-- ------- who has not answered yet
--
-- Which slots owe this turn an action, by name. Every client can answer it,
-- because every client hears every `act` -- the relay fans them out to all
-- four and only the host used to read them (see `drainNet`).
--
-- Never this client's own slot. You are not waiting for yourself: your own
-- action is filed the moment you commit, and a wait line that named the
-- person reading it would be a bug report rather than reassurance. (The host's
-- auto-pick makes no such exclusion, and must not: a host that has not
-- answered is exactly what the deadline is for. This is a *display* rule.)
--
-- NPCs are skipped (`slot.owner ~= nil`): their move is chosen inside
-- `tryResolve` and there is nobody to wait for. So are slots that are down --
-- the host stops waiting on those too.
function M:missingActors()
  local out = {}
  if not self.sim then return out end
  local acted = self.acted or {}
  for _, slot in ipairs(self.sim.slots or {}) do
    if slot.owner ~= nil and not self:isMine(slot.index)
       and not self:seatDown(slot) and not acted[slot.index] then
      out[#out + 1] = tostring(slot.name or "Someone")
    end
  end
  return out
end

-- This slot has answered for this turn, on whichever client noticed.
--
-- Lazily built, because every reader tolerates its absence and the suite
-- builds clients straight out of `setmetatable` without one.
function M:markActed(index)
  if not index then return end
  self.acted = self.acted or {}
  self.acted[index] = true
end

function M:unmarkActed(index)
  if not index then return end
  self.acted = self.acted or {}
  self.acted[index] = false
end

-- The line a wait puts in the message box once it has gone on long enough to
-- need explaining. Nil until then, because a clock that flashed up on every
-- ordinary turn would be noise rather than reassurance.
--
-- ------- the name **and** the number
--
-- The general wait spent one release saying only who, and the reason was
-- sound at the time: `tickStalls` acted on that budget on the host alone, so a
-- replayer counted 60 down to 0 and then sat on "(0)" for as long as the wait
-- lasted, saying the battle had hung when it had not.
--
-- The deadline is real on every slot now -- the host auto-picks for anybody
-- still deciding at COOP_TURN_TIMEOUT, itself included -- so the number is
-- honest again and comes back beside the name. Each of the four ticks its own
-- `waitShown`, and all four reset it at the **handover**: the moment the turn's
-- last message is dismissed and the menu opens. That is the same event
-- `openTurn` stamps the host's deadline at, so the number a player reads is a
-- promise that something happens around then, and that promise is now kept.
function M:waitLine()
  local budget, who = self:waitingOn()
  if not budget then return nil end
  local spent = self.waitShown or 0
  if spent < Config.COOP_WAIT_HINT then return nil end
  local left = math.max(0, math.ceil((budget or 0) - spent))
  -- Split so a full-length name still fits. The box is eighteen characters
  -- wide, a trainer name is up to ten, and "<NAME> is choosing... (30)" on one
  -- line ran off the right edge -- which is how a clipped line gets shipped:
  -- it looks fine for every short name anybody tests with.
  if who then return ("%s is\nchoosing... (%d)"):format(who, left) end
  local missing = self:missingActors()
  if #missing > 0 then
    local name = ClassicBattle.glyphPrefix(missing[1], Config.NAME_MAX)
    local nameCols = ClassicBattle.glyphCount(name)
    -- Gen1 font has no '+'; use " &N" so the wait line stays drawable.
    local tail = (#missing > 1) and (" &" .. (#missing - 1)) or ""
    local clock = (" (%d)"):format(left)
    if nameCols + 3 + #tail + #clock > 18 then tail = "" end
    if nameCols + 3 + #clock > 18 then clock = "" end
    return ("Waiting for\n%s...%s%s"):format(name, tail, clock)
  end
  -- Nobody nameable -- an older host that sends no `act` this client can read,
  -- or a turn whose last answer is already in flight. The number still stands
  -- on its own: the deadline is what makes the box worth reading, and a client
  -- that cannot name anybody is exactly the one that most needs telling the
  -- wait is bounded. No host special case any more -- there is one budget and
  -- one mechanism behind it now, so there is one line.
  return ("Waiting for the\nothers... (%d)"):format(left)
end

-- Has this player anything left to do?
--
-- Down *and* not being asked for a replacement means down for good: a slot
-- with a reserve is `replacing` instead, and one that is merely waiting on
-- somebody else is not down at all. `gone` counts too -- a forfeited slot is
-- as out as an empty one.
-- Is the seat out of the fight?  CoopSim's `isDown` (no monster, or one at
-- 0 HP), except for a Gold monster the referee still has `standing` there at
-- 0 HP (`medStanding`, read in `onBattleEvent`): it chooses, acts and is
-- aimed at until its faint comes.
function M:seatDown(slot)
  if not (self.sim and slot) then return true end
  if self.medStanding and slot.index ~= nil and self.medStanding[slot.index]
     and not slot.gone and slot.battler ~= nil then
    return false
  end
  return self.sim:isDown(slot)
end

function M:spectating()
  if self.result then return false end
  if self.replacing then return false end
  -- Guarded on the field, not only on the slot: this is read from `draw`,
  -- which runs every frame including the ones where the battle is being torn
  -- down, and a nil field there would take the screen out through the pcall
  -- that guards drawing rather than through anything that could report it.
  if not self.sim then return false end
  -- A solo double is out of the decisions only once neither of its seats has
  -- anybody standing: one emptied seat (pret's absent battler) leaves the
  -- other choosing as before.
  if self.ownSlots then
    for _, at in ipairs(self.ownSlots) do
      local own = self.sim:slot(at)
      if own and not self:seatDown(own) then return false end
    end
    return true
  end
  local slot = self:mySlot()
  return slot ~= nil and self:seatDown(slot)
end

function M:liveMoves()
  -- A solo double's FIGHT list is the choosing seat's, overlay and all.
  if self.ownSlots then return self:liveMovesAt(self.mine) end
  if self.medMoveList then return self.medMoveList end
  local slot = self:mySlot()
  local battler = slot and slot.battler
  return (battler and battler.curMoves) or {}
end

-- ------- Gen 3: two cursors per seat, kept between turns
--
-- The carts keep the action menu's cursor and the move list's per battler
-- (gActionSelectionCursor / gMoveSelectionCursor, pokeemerald battle_main.c:225,
-- pokefirered :211), and nothing a turn does touches them: each menu is drawn
-- where its cursor was left (PlayerHandleChooseAction,
-- InitMoveSelectionsVarsAndStrings -- pokeemerald battle_controller_player.c
-- :2575 / :2643, pokefirered :2412 / :2446), and only that battler's own d-pad
-- moves them, as it walks and before any A (HandleInputChooseAction :233 /
-- :219, HandleInputChooseMove :471 / :437).  Three things put a battler's back
-- on the first row, and only that battler's:
--
--   * its switch-in -- SwitchInClearSetData (pokeemerald battle_main.c:3152,
--     pokefirered :2329), HandleAction_Switch (pokeemerald battle_util.c:294,
--     pokefirered battle_main.c:4135), PlayerHandleSwitchInAnim
--     (battle_controller_player.c:2185 / :2094): both cursors -- a BATON PASS
--     and a replacement after a faint included;
--   * its faint -- FaintClearSetData (pokeemerald battle_main.c:3264,
--     pokefirered :2433): both;
--   * a TRANSFORM it lands -- Cmd_transformdataexecution's
--     RESET_MOVE_SELECTION (pokeemerald battle_script_commands.c:7764,
--     pokefirered :7398): the move cursor alone.  MIMIC writes the copy into
--     the slot it sat in and resets nothing (Cmd_mimicattackcopy :7844 / :7478).
--
-- The aim is not one of them: HandleInputChooseMove sets gMultiUsePlayerCursor
-- afresh from the move each time it opens the aim, so `targetIndex` still goes
-- back to the first row every turn (`freshTurnCursors`).
--
-- This screen keeps the same pair per own seat in `cursors3` (the seat's sim
-- slot -> { action, move }): written through as the menus are walked
-- (`keepActionCursor3`, `keepMoveCursor3`), read back as a seat's menu opens
-- (`restoreCursors3`) and as FIGHT opens its list (`rememberedMove`), dropped
-- on that seat's own `send` / `switch` / `faint` / TRANSFORM `form`
-- (`noteCursorEvent3`).  A solo double's two seats keep two pairs; a co-op
-- player keeps the one for the seat they fight from.  Red and Gold never come
-- here: every turn of theirs opens on FIGHT (see `playEvents`).

-- A remembered row, clamped onto a list of `count` rows: a cursor past the
-- end takes the last row, a missing or nonsensical one the first, and an empty
-- list row 1 -- never an index the list has nothing at.
local function clampRow3(want, count)
  local n = tonumber(want)
  count = math.floor(tonumber(count) or 0)
  if n == nil or n ~= n or count < 1 then return 1 end
  n = math.floor(n)
  if n < 1 then return 1 end
  if n > count then return count end
  return n
end

-- Own seat `index`'s pair, made on first use.
function M:seatCursors3(index)
  if index == nil then return nil end
  self.cursors3 = self.cursors3 or {}
  local kept = self.cursors3[index]
  if not kept then
    kept = {}
    self.cursors3[index] = kept
  end
  return kept
end

-- The choosing seat's action cursor, put back into `commandIndex` (clamped
-- onto the command list it has now), and that seat named as the one the live
-- cursor belongs to.  A seat that never walked its menu -- or whose cursors
-- its own switch-in or faint just dropped -- opens on FIGHT.
function M:restoreCursors3()
  local at = self.mine
  local kept = at ~= nil and self.cursors3 and self.cursors3[at] or nil
  self.commandIndex = clampRow3(kept and kept.action, #self:commandList())
  self.cursorSeat3 = at
  return self.commandIndex
end

-- Written through from the action menu, every frame it is driven: where the
-- cursor sits is the seat's cursor, whichever way it got there.  A live
-- cursor that belongs to another seat -- `self.mine` moved without a menu
-- being opened for it -- is that seat's, already kept: this seat's own is put
-- back instead of being overwritten with it.
function M:keepActionCursor3()
  if not self.gen3 or self.mine == nil then return end
  local owner = self.cursorSeat3
  if owner ~= nil and owner ~= self.mine then
    self:restoreCursors3()
  else
    self.commandIndex = clampRow3(self.commandIndex, #self:commandList())
    self.cursorSeat3 = self.mine
  end
  self:seatCursors3(self.mine).action = self.commandIndex
end

-- ...and from the move list, the same way (the Ether / Elixir move pick reuses
-- `moveIndex` and is the party menu's cursor on the cart, never this one).
function M:keepMoveCursor3()
  if not self.gen3 or self.mine == nil then return end
  self:seatCursors3(self.mine).move = self.moveIndex
end

-- Own seat `index`'s cursors back on the first row: both, or (`moveOnly`) the
-- move list's alone.  A live action cursor that was this seat's is let go
-- too (`cursorSeat3` 0, which no seat is), so the next menu re-reads the
-- dropped pair rather than writing the stale row back over it.
function M:dropCursors3(index, moveOnly)
  if index == nil then return false end
  local kept = self.cursors3 and self.cursors3[index]
  if moveOnly then
    if kept then kept.move = nil end
    return true
  end
  if self.cursors3 then self.cursors3[index] = nil end
  if self.cursorSeat3 == index then self.cursorSeat3 = 0 end
  return true
end

-- A referee event that resets one of our seats' cursors, read as it arrives
-- (ahead of the batch's own turn reset, which then opens the menus on what is
-- left): our seat's `send` or `switch` (SwitchInClearSetData) and `faint`
-- (FaintClearSetData), both cursors; a TRANSFORM's `form` -- the one that
-- names a species, which a Castform's weather form never does -- the move
-- cursor alone (Cmd_transformdataexecution).  A foe's, a partner's, anybody
-- else's moves nothing of ours.
function M:noteCursorEvent3(msg)
  if not self.gen3 or type(msg) ~= "table" then return false end
  local kind = msg.t
  if kind ~= "send" and kind ~= "switch" and kind ~= "faint" and kind ~= "form" then
    return false
  end
  local index = self:medSlotOf(msg)
  if not self:isMine(index) then return false end
  if kind == "form" then
    if msg.speciesId == nil then return false end
    return self:dropCursors3(index, true)
  end
  return self:dropCursors3(index)
end

-- Where a fresh turn -- or a seat's freshly opened menu -- puts the cursors:
-- the move list's and the aim's on their first row (FIGHT re-reads the move
-- cursor through `rememberedMove`; the aim is asked afresh every time), and
-- the action menu on FIGHT, or on Gen 3 where this seat left it.
function M:freshTurnCursors()
  self.moveIndex = 1
  self.targetIndex = 1
  if self.gen3 then return self:restoreCursors3() end
  self.commandIndex = 1
  return 1
end

-- Where the move list opens: the move this monster last actually used, or its
-- first move if it has not attacked yet.  On Gen 3, the seat's own move
-- cursor, where it was last left (`cursors3`; the cart's gMoveSelectionCursor
-- -- see `restoreCursors3`).
--
-- Clamped against the list it has *now* rather than the one it had then --
-- Transform and Mimic rewrite a sheet mid-fight, and a cursor left past the
-- end would open on a row that is not drawn.
function M:rememberedMove()
  if self.gen3 then
    local kept = self.mine ~= nil and self.cursors3 and self.cursors3[self.mine] or nil
    return clampRow3(kept and kept.move, #self:liveMoves())
  end
  local slot = self:mySlot()
  local moves = self:liveMoves()
  local key = (slot and slot.active) or 1
  local want = math.floor(tonumber((self.moveMemory or {})[key]) or 1)
  if want < 1 or want > #moves then return 1 end
  return want
end

function M:hasLivePP()
  if self.ownSlots then return self:hasLivePPAt(self.mine) end
  if self.medMoveList then
    for _, move in ipairs(self.medMoveList) do
      if (move.pp or 0) > 0 then return true end
    end
    return false
  end
  local slot = self:mySlot()
  return self.sim:hasPP(slot and slot.battler)
end

-- Write referee PP onto the list FIGHT already shows. Same-length, same-ids
-- only -- a Transform/Mimic list still replaces via medMoveList.
--
-- `index` is the seat the `moves` event named: a solo double has two lists,
-- and the one being spent is not always the one whose menu is up. Co-op has
-- one seat and reads the list it always read.
function M:syncLivePp(moves, index)
  local current
  if self.ownSlots and index then
    current = self:liveMovesAt(index)
  else
    current = self:liveMoves()
  end
  if type(current) ~= "table" or type(moves) ~= "table" then return false end
  if #moves ~= #current or #current == 0 then return false end
  for i, slot in ipairs(current) do
    local incoming = moves[i]
    if not (type(incoming) == "table" and incoming.id == slot.id) then
      return false
    end
  end
  -- Red's PP Ups follow the PP byte past a wrap (Mediated.ppByteStep1): the
  -- list is the party's own, so the save holds the byte pokered's does.
  local red = not self.gen3 and Gen.generation(self.game) == 1
  for i, slot in ipairs(current) do
    if red then Mediated.ppByteStep1(slot, moves[i]) end
    local pp = tonumber(moves[i].pp)
    if pp then slot.pp = pp end
  end
  return true
end

-- Classic Gen 1 order (row-major): FIGHT SWITCH / ITEM RUN.
M.COMMANDS = { "FIGHT", "SWITCH", "ITEM", "RUN" }
-- The cart's own on Gen 3 (row-major): FIGHT BAG / POKéMON RUN.
M.COMMANDS3 = { "FIGHT", "ITEM", "SWITCH", "RUN" }

function M:commandList()
  if self.gen3 then return M.COMMANDS3 end
  return M.COMMANDS
end

-- How many columns the command menu the player is looking at is laid out in.
--
-- Asked of the renderer rather than restated here, so the cursor and the paint
-- cannot drift: `Battlefield.bandGridCols` is the same rule `drawCommandGrid`
-- itself uses to place the slabs. Only the battlefield path asks -- the classic
-- 160×144 chrome and Gen 2 draw `drawCommand`'s own 2×2 and always get 2.
--
-- pcall-guarded with the classic answer as the fallback: an older Battlefield
-- beside this screen has no such export, and a band that has to guess is better
-- off guessing the layout the GB fallback would draw. Nothing to remediate --
-- `drawModernBand` already declines the widgets in that build.
function M:commandCols()
  if not self:usesBattlefield() then return 2 end
  local cols = Battlefield and Battlefield.bandGridCols
  if type(cols) ~= "function" then return 2 end
  local ok, got = pcall(cols, #M.COMMANDS, self:commandGridOpts())
  got = ok and math.floor(tonumber(got) or 0) or 0
  if got < 1 then return 2 end
  return got
end

-- Where the arena's command grid goes: the whole band (nil) everywhere but a
-- solo double, whose band is the cart's own action box -- "What will X do?"
-- on the left, the four commands 2×2 on the right (pret
-- battle_controller_player.c HandleInputChooseAction over the action prompt).
-- The double asks for two commands a turn, and four identical buttons for
-- both left nothing on screen saying whose turn it was. One rect, read by the
-- painter and by `commandCols`, so the cursor walks the grid that is drawn.
M.SOLO_PROMPT_SHARE = 0.48
M.SOLO_PROMPT_GAP = 6
function M:commandGridOpts()
  if not self.soloDouble then return nil end
  local rect = Battlefield and Battlefield.bandRect
  if type(rect) ~= "function" then return nil end
  local ok, x, y, w, h = pcall(rect)
  if not (ok and x and w) then return nil end
  local split = math.floor(w * M.SOLO_PROMPT_SHARE)
  return {
    prompt = { x = x, y = y, w = split, h = h, hint = false },
    x = x + split + M.SOLO_PROMPT_GAP, y = y,
    w = w - split - M.SOLO_PROMPT_GAP, h = h,
  }
end

-- "What will X do?" for whichever of this player's monsters is choosing --
-- the classic page's prompt and the arena band's, one sentence.
function M:choosePrompt()
  local mine = self:mySlot()
  local active = mine and mine.battler
  return ("What will\n%s do?"):format(tostring(active and active.name or "?"))
end

function M:updateCommand(input)
  self.commandIndex = self.commandIndex or 1
  -- Gen 3: this is the choosing seat's own cursor, kept as it stands and as
  -- it walks (`keepActionCursor3`), before the A below can hand the menu to
  -- the next seat.
  self:keepActionCursor3()
  local commands = self:commandList()
  local moved = gridPress(self.commandIndex, #commands, input, self:commandCols())
  if moved then
    self.commandIndex = moved
    self:keepActionCursor3()
  elseif input:wasPressed("a") then
    local command = commands[self.commandIndex]
    local locked = command == "FIGHT" and self:lockedFightSlot() or nil
    if command == "FIGHT" and self.palace3 then
      -- The Battle Palace: FIGHT is the nature's pick, never the move list
      -- or a target (`palacePick3`; pret battle_controller_player.c:2631
      -- PlayerHandleChooseMove -> PlayerChooseMoveInBattlePalace).
      self:palacePick3()
    elseif locked then
      -- A Bide going on (Gold's `.locked_in`), or Red's monster asleep or
      -- frozen (MediatedBattle `lockedFightSlot` has both carts' rule): no
      -- move list -- the slot, past its PP, at the first foe, which the
      -- referee's lock-in does not read (a Bide keeps its own targetSlot).
      local targets = self:targetChoices()
      self:commit({ slot = self.mine, move = locked,
                    target = targets[1] and targets[1].index or nil, locked = true })
    elseif command == "FIGHT" and self:medStruggles() then
      -- Nothing to pick (MediatedBattle `mustStruggle`: pokered
      -- AnyMoveToSelect, pokecrystal CheckPlayerHasUsableMoves): no move list
      -- -- the cart's line, then STRUGGLE, aimed the way an all-empty list
      -- always aimed it here, since Struggle reads its target.
      self:beginStruggle()
    elseif command == "FIGHT" then
      self.medStruggle = nil
      self.moveIndex = self:rememberedMove()
      self.phase = "move"
    elseif command == "SWITCH" then
      self.switchIndex = 1
      self.passAction = nil
      self.phase = "switch"
    elseif command == "ITEM" and self:bagRefused3() then
      -- A facility with no bag (contract C3 `rules.bag == false`): the cart
      -- says so and the action menu stays (pret battle_main.c:4221 -- the
      -- Frontier but the Pyramid, the e-Reader trainer --
      -- BattleScript_ActionSelectionItemsCantBeUsed).
      self.phase = "messages"
      self.after = "choose"
      self:say(self:itemsRefusedLine3())
    elseif command == "ITEM" then
      self.itemIndex = 1
      self.phase = "item"
    elseif command == "RUN" and self:forfeits3() then
      -- A facility's RUN is a forfeit, asked first (contract C3
      -- `rules.forfeit`; pret battle_main.c:4321 -- the Frontier and the
      -- Trainer Hill -- BattleScript_AskIfWantsToForfeitMatch).
      self:askForfeit3()
    elseif command == "RUN" then
      -- Three different questions behind one command.
      --
      -- Against a **partied wild** (`coop_wild`) it is solo-wild semantics:
      -- either player flees unilaterally. No COOP_RUN_ASK / partner consent —
      -- the choice goes straight to the referee (or host-sim commit).
      --
      -- Against a **trainer** it is the original's question, and the original's
      -- answer: you cannot run from a trainer battle. Said here and never
      -- filed -- forwarding RUN used to forfeit the gym because the referee
      -- treated every run as a concession. The sim still no-ops a filed run
      -- (so a modified client cannot forfeit), but honest menus never send one,
      -- and the turn is not spent (`afterQueue = "menu"`).
      --
      -- Against **two other players** it is a question Gen 1 never had to ask,
      -- and the answer is neither the refusal nor a unilateral escape: leaving
      -- ends the battle for four people and books the pair who left a ranked
      -- loss, so the other half of that pair is asked first (M:askToRun).
      -- Nothing is committed until they answer -- see the state machine there.
      if self.mode == "coop_wild" then
        self:commit({ slot = self.mine, kind = "run" })
      elseif self:partyBattle() then
        self:askToRun()
      else
        self.phase = "messages"
        self.after = "choose"
        self:say("No! There's no\nrunning from a\ntrainer battle!")
      end
    end
  elseif self.ownSlots and input:wasPressed("b") then
    -- A solo double's partner cancel: B on mon 2's command menu takes mon 1's
    -- filed command back from the referee and reopens mon 1's (pret
    -- battle_controller_player.c:286; the engine's ui.lua / D.cancelPartner).
    self:cancelPartner()
  elseif self.ownSlots and input:wasPressed("start") then
    -- ...and START there flips the doubles boxes between bars and HP numbers
    -- (pret battle_controller_player.c:306 SwapHpBarsWithHpText; the engine's
    -- healthbox.lua swapHpBarsWithHpText): a toggle that stays until START is
    -- pressed again, never reset by the engine.  Drawn by the GBA page.
    self.hpText3 = not self.hpText3
  end
end

-- ------- moves that are aimed at nobody
--
-- Three effects that a zero-power primary record does not tell apart from a
-- Swords Dance, because each of them reads the monster the player picked:
--
--   * HAZE_EFFECT (MoveEffects.lua:234) walks `{ user, target }` and resets
--     both sides' stages, screens and counters;
--   * CONVERSION_EFFECT (MoveEffects.lua:277) copies the *target's* types
--     onto the user, and fails outright against a mid-Fly target;
--   * TRANSFORM_EFFECT (MoveEffects.lua:292) becomes the target -- its
--     species, its sprite, its stats and its moves.
--
-- So they keep the picker even though the predicate below would clear them.
local READS_ITS_TARGET = {
  HAZE_EFFECT = true, CONVERSION_EFFECT = true, TRANSFORM_EFFECT = true,
}

-- Gold's 0-power effects that are aimed at nobody, by the cart's own move
-- scripts (pokecrystal data/moves/effects.asm, the same in pokegold): none of
-- them runs `checkhit` and none reads the foe it was "used on" -- they act on
-- the user, the user's side, the foe's side as a whole, or every battler.
-- Gen 2 has no per-move target byte to read, so this is the list, kept
-- explicit and conservative: an effect missing from it keeps the picker,
-- which costs a button press where a wrong skip costs a turn.
--
--   the user          the stat raises (+1 and +2), HEAL (Recover, Rest,
--                     Softboiled, Milk Drink), FOCUS_ENERGY, SUBSTITUTE,
--                     SPLASH, PROTECT (Protect, Detect), ENDURE,
--                     BELLY_DRUM, MORNING_SUN / SYNTHESIS / MOONLIGHT,
--                     DEFENSE_CURL, DESTINY_BOND, CONVERSION (Gold's picks a
--                     type off the user's own moves -- BattleCommand_
--                     Conversion -- unlike Red's, which copies the target's),
--                     BATON_PASS, TELEPORT
--   the user's side   LIGHT_SCREEN, REFLECT, MIST, SAFEGUARD, HEAL_BELL
--   the foe's side    SPIKES
--   everybody         RESET_STATS (Haze: every battler's stat levels),
--                     PERISH_SONG, RAIN_DANCE / SUNNY_DAY / SANDSTORM
--
-- Kept off it on purpose: TRANSFORM, MIMIC, SKETCH, PSYCH_UP, CONVERSION2,
-- MIRROR_MOVE and PAIN_SPLIT read the target; CURSE does when its user is a
-- Ghost; METRONOME and SLEEP_TALK call a move that may need one -- the Gold
-- referee uses the called move through the caller's own choice, target and
-- all (src/BattleSim2/Turn.lua `_useMove`'s `moveOverride`, which resolves
-- `choice.target` once for the whole action), so skipping the picker would
-- aim a called TACKLE at the first living foe without asking; BIDE unleashes
-- on a foe.
--
-- One table, keyed by the cart's EFFECT_* constant -- the name a Gold move
-- record's `effect` carries and the name the referee numbers it under
-- (src/BattleSim2/Effects.lua NAMES / `idOf`) -- so a self or field effect the
-- referee grows is one entry here, and a targeted one is none.  The referee's
-- own Gold-native ids so far: 87-101 all have power (the picker by the rule
-- below); 102 EFFECT_SLEEP_TALK (off the list, above); 103 EFFECT_LOCK_ON
-- (LOCK-ON / MIND READER: `checkhit` on a foe, off); 104 EFFECT_SAFEGUARD
-- (the user's side, on); 105 EFFECT_TOXIC (`checkhit` on a foe, off).  Wave 3
-- (R2c, 106-132): the damaging ones (RETURN ... TRIPLE KICK, FURY CUTTER,
-- ROLLOUT, BEAT UP, PURSUIT, FALSE SWIPE, FUTURE SIGHT -- whose hit lands on
-- the foe it was aimed at two turns on -- COUNTER, MIRROR COAT, SOLARBEAM,
-- the fixed-damage three) keep the picker by power; DEFENSE_CURL, PROTECT /
-- ENDURE, the three weathers and MORNING_SUN / SYNTHESIS / MOONLIGHT are on.
-- Wave 4 (R2d): BATON_PASS, BELLY_DRUM, DESTINY_BOND, HEAL_BELL, PERISH_SONG,
-- SPIKES, TELEPORT and AMNESIA (EFFECT_SP_DEF_UP_2) on; CONVERSION2, PSYCH_UP,
-- SKETCH, SPITE, ENCORE, ATTRACT, MEAN_LOOK, NIGHTMARE, FORESIGHT, PAIN_SPLIT
-- and SWAGGER aim at a foe and stay off; RAPID_SPIN has power.  CURSE is the
-- one the user's type decides (`needsTarget`).
local SELF_EFFECTS2 = {
  EFFECT_ATTACK_UP = true, EFFECT_DEFENSE_UP = true, EFFECT_SPEED_UP = true,
  EFFECT_SP_ATK_UP = true, EFFECT_SP_DEF_UP = true, EFFECT_ACCURACY_UP = true,
  EFFECT_EVASION_UP = true,
  EFFECT_ATTACK_UP_2 = true, EFFECT_DEFENSE_UP_2 = true, EFFECT_SPEED_UP_2 = true,
  EFFECT_SP_ATK_UP_2 = true, EFFECT_SP_DEF_UP_2 = true,
  EFFECT_ACCURACY_UP_2 = true, EFFECT_EVASION_UP_2 = true,
  EFFECT_HEAL = true, EFFECT_FOCUS_ENERGY = true, EFFECT_SUBSTITUTE = true,
  EFFECT_SPLASH = true, EFFECT_PROTECT = true, EFFECT_ENDURE = true,
  EFFECT_BELLY_DRUM = true, EFFECT_MORNING_SUN = true, EFFECT_SYNTHESIS = true,
  EFFECT_MOONLIGHT = true, EFFECT_DEFENSE_CURL = true, EFFECT_DESTINY_BOND = true,
  EFFECT_CONVERSION = true, EFFECT_BATON_PASS = true, EFFECT_TELEPORT = true,
  EFFECT_LIGHT_SCREEN = true, EFFECT_REFLECT = true, EFFECT_MIST = true,
  EFFECT_SAFEGUARD = true, EFFECT_HEAL_BELL = true,
  EFFECT_SPIKES = true,
  EFFECT_RESET_STATS = true, EFFECT_PERISH_SONG = true,
  EFFECT_RAIN_DANCE = true, EFFECT_SUNNY_DAY = true, EFFECT_SANDSTORM = true,
}
M.SELF_EFFECTS2 = SELF_EFFECTS2

-- Is the monster on this seat a Ghost, by the types this screen knows for it
-- -- its battler's (the species' own; Gold's CONVERSION / CONVERSION2 and a
-- TRANSFORM move the cart's battle types and are not on the wire), else its
-- species record's.  CURSE's target rule (`needsTarget`); a seat this screen
-- cannot read answers true, which keeps the picker -- the side a wrong guess
-- costs least on.
function M:seatIsGhost2(slot)
  local battler = type(slot) == "table" and slot.battler or nil
  local types = battler and battler.curTypes
  if type(types) ~= "table" then
    local mon = battler and battler.mon
    local data = self.game and self.game.data
    local def = type(mon) == "table" and type(data) == "table"
      and type(data.pokemon) == "table" and data.pokemon[mon.species] or nil
    types = type(def) == "table" and def.types or nil
  end
  if type(types) ~= "table" then return true end
  for _, t in ipairs(types) do
    if type(t) == "string" and t:upper() == "GHOST" then return true end
  end
  return false
end

-- Does this move have to be aimed at somebody?
--
-- The question the move menu is really asking, and the reason "Attack who?"
-- used to open on a Swords Dance: a self-only move was made to pick one of two
-- foes for no reason, and whichever the player chose changed nothing.
--
-- Answered from the engine's own bookkeeping rather than from a list of move
-- names. A zero-power move whose merged `move_effects` record is `primary` and
-- is **not** `accuracyChecked` is self-targeting by construction: pokered's
-- ACC_CHECKED set (MoveEffects.lua:377-388) is exactly the status handlers
-- that call MoveHitTest against the other side -- Growl, Thunder Wave, Toxic,
-- Sleep Powder, Leech Seed, Disable, Confuse Ray -- and the comment beside it
-- says the rest of `MoveEffects.primary` "is self-targeting and never rolls
-- accuracy". That leaves Swords Dance, Rest, Recover, Light Screen, Reflect,
-- Mist, Substitute, Focus Energy and the rest of their family.
--
-- Conservative in every other direction, because a picker offered needlessly
-- costs a button press and one skipped wrongly costs a turn: anything with
-- power, anything whose record is missing, and every `kind == "full"` record
-- (Roar and Whirlwind, Mimic, Metronome -- effects that run their own flow and
-- cannot be classified this way) keeps the picker.
--
-- `data` is reached through a guard rather than off `self.game` directly: every
-- other nil path in here lands on `true` -- no move, no record, no effect all
-- keep the picker -- and this was the one that threw instead, on a screen built
-- without a game (which is how the suite builds one) or during a teardown that
-- has already let go of it.
function M:needsTarget(moveInst)
  -- Gen 3 reads the move row's own MOVE_TARGET_* bits, the cart's rule.
  if self.gen3 then return self:needsTarget3(moveInst) end
  local data = self.game and self.game.data or {}
  local def = moveInst and (data.moves or {})[moveInst.id]
  if not def then return true end
  if (def.power or 0) > 0 then return true end
  -- Gold: the reading below does not hold there.  A Gold `move_effects`
  -- record carries no `accuracyChecked` (that set is pokered's), and
  -- READS_ITS_TARGET is spelled in Red's effect names, so every 0-power
  -- status move whose Gold record is "primary" -- HYPNOSIS, THUNDER WAVE,
  -- TOXIC, CONFUSE RAY, LEECH SEED, ENCORE, MEAN LOOK, ATTRACT, ROAR... --
  -- skipped the picker and went to the first living foe.  So Gold turns the
  -- question round: every move keeps the picker unless its effect is on the
  -- explicit list of the ones aimed at nobody (SELF_EFFECTS2).
  if Gen.generation(self.game) == 2 then
    -- CURSE reads its target only for a Ghost: BattleCommand_Curse (pokecrystal
    -- engine/battle/move_effects/curse.asm) tests the user's wBattleMonType1 /
    -- Type2 for GHOST -- `.ghost` halves the user's HP and curses the
    -- opponent; anything else raises its own Attack and Defense and lowers its
    -- Speed, aimed at nobody.
    if def.effect == "EFFECT_CURSE" then
      return self:seatIsGhost2(self.sim and self:mySlot() or nil)
    end
    return not SELF_EFFECTS2[def.effect]
  end
  local record = (data.move_effects or {})[def.effect]
  if not record then return true end
  if record.kind ~= "primary" then return true end
  if record.accuracyChecked then return true end
  if READS_ITS_TARGET[def.effect] then return true end
  return false
end

function M:updateMove(input)
  local moves = self:liveMoves()
  if #moves == 0 then return end
  -- One name per row (drawMoves), so UP/DOWN step the list. LEFT/RIGHT stay
  -- aliases -- same habit as the target column -- and both ends wrap, matching
  -- Gen 1 FIGHT and MediatedBattle:updateMoveMenu.
  --
  -- Gen 3 keeps the row under the cursor as the seat's move cursor
  -- (`keepMoveCursor3`), walked or confirmed or backed out of -- the cart's
  -- gMoveSelectionCursor moves with the d-pad, not with the A.
  self:keepMoveCursor3()
  local moved = listPress(self.moveIndex or 1, #moves, input, true)
  if moved then
    self.moveIndex = moved
    self:keepMoveCursor3()
  elseif input:wasPressed("b") then
    self.phase = "choose"
  elseif input:wasPressed("a") then
    -- Nothing to aim at yet.
    --
    -- A slot whose monster has fainted is *down* until its trainer sends the
    -- next one out. On the host-sim path that pauses the field; on the
    -- mediated path their replace and your fight share one choice window, so
    -- `targetsFor` still names those seats when the side has party left.
    -- Only a wiped side returns nothing here -- refused with a sentence rather
    -- than an empty picker that no key gets out of.
    --
    -- Checked ahead of the self-move shortcut below, and for both of them: a
    -- Swords Dance committed during that window would still carry a target
    -- slot, and there is none to name.
    local targets = self:targetChoices()
    if #targets == 0 then
      self.phase = "messages"
      self.after = "choose"
      self:say("Wait for the other\ntrainer!")
      return
    end
    -- Every aimable seat is mid-replace (empty on the field, party still
    -- alive): skip "Attack who?" -- the player cannot see a mon to pick, and
    -- the hub retargets onto whoever they send out. Committing is what breaks
    -- the old deadlock of looping the wait line while the referee waited on us.
    local anyUp = false
    for _, entry in ipairs(targets) do
      if not self:seatDown(entry) then anyUp = true; break end
    end
    if not anyUp then
      return self:commit({ slot = self.mine, move = self.moveIndex,
                           target = targets[1].index })
    end
    -- A move that is aimed at nobody is committed on the spot.
    --
    -- The target that travels with it is the first living opponent, and it is
    -- **semantically inert**: `CoopSim.runAction` passes the chosen slot
    -- through to `performMove`, and a self-targeting effect record never reads
    -- it. So the wire shape is the one it always was, the sim resolves the
    -- same turn it would have, and the player is spared a question whose
    -- answer could not matter.
    --
    -- Gated on the battler having PP left, and that is not belt and braces:
    -- Gen 1's rule is all-or-nothing, so a monster with every move empty has
    -- Struggle substituted for whatever it picked (`CoopSim.runAction`), and
    -- Struggle *does* read its target -- it is an ordinary attack with recoil.
    -- Shortcutting on the chosen move's own record would therefore aim a real
    -- attack at the first living opponent without asking, on the one turn a
    -- player most wants to choose.
    local pick = moves[self.moveIndex]
    local mine = self:mySlot()
    local hasPP = self:hasLivePP()
    -- A Red / Gold mediated seat with nothing to pick never opened this list
    -- on the cart (`beginStruggle`); a list left up across the event that
    -- made it so answers the same way.
    if self:medStruggles() then return self:beginStruggle() end
    -- One empty slot is not Struggle: the hub refuses that choice with
    -- silence, the client has already left the menu, and both players wait
    -- out BATTLE_CHOICE_TIMEOUT. Say so and stay on the list, the way Gen 1
    -- does. Every slot empty is Struggle and still commits.
    if pick and hasPP and (tonumber(pick.pp) or 0) <= 0 then
      self:say(self:noPpLine())
      self.phase = "messages"
      self.after = "move"
      return
    end
    -- ...and the disabled slot, after the PP (the carts' order: pokered
    -- `.moveselected`, pokecrystal MoveSelectionScreen), in the cart's words
    -- (MediatedBattle `moveDisabledLine`).
    if pick and self:medDisabledAt(self.moveIndex) then
      self:say(Mediated.moveDisabledLine(Gen.generation(self.game)))
      self.phase = "messages"
      self.after = "move"
      return
    end
    if pick and hasPP and not self:needsTarget(pick) then
      local first = targets[1]
      -- Gold's BATON PASS asks its successor first (`asksPass`): the party
      -- picker, then the move goes naming the pick (`updateSwitch`).
      if self:asksPass(pick) then
        self.passAction = { slot = self.mine, move = self.moveIndex, target = first.index }
        self.switchIndex = 1
        self.phase = "switch"
        return
      end
      return self:commit({ slot = self.mine, move = self.moveIndex,
                           target = first.index })
    end
    self.targetIndex = 1
    -- The cursor's first frame: the GBA page's target blink starts lit here
    -- (pret battle_main.c:2019 blink start), and again on every move of it.
    self.targetSince3 = self.frame
    self.phase = "target"
  end
end

-- The mons this trainer could send out instead: alive, and not the one
-- already standing there.
--
-- Gen 3 also leaves out an egg. Our own seat is the live session party, eggs
-- and all, while the referee fights only the sheets Sheet3 cut from it (an
-- egg has none): the SWITCH row an egg offered went out as a party index no
-- sheet carries, and the referee's `partyIndexOf` fell back to counting --
-- sending out whichever monster happened to sit at that sheet position.
--
-- A solo double's two seats share one party, so a seat's bench also leaves
-- out what the other seat holds: the monster standing there and the one it
-- has already picked this turn (`siblingTaken`; pret party_menu.c:5934, the
-- cart's "already in battle" / "already selected").  A seat of its with
-- nobody standing in it -- emptied, its last monster revived since -- keeps
-- no party member back for itself (the cart skips an absent battler's party
-- index).  A co-op seat has a party of its own, so only the last half is ever
-- its: a teammate's REVIVE on the monster it fell with.
function M:benchOf(slot)
  local out = {}
  local gen3 = self.gen3
  local taken = self.ownSlots and self:siblingTaken(slot) or nil
  local own = slot.active
  if self.sim and self.sim:isDown(slot) then own = nil end
  for i, mon in ipairs(slot.party or {}) do
    if i ~= own and (mon.hp or 0) > 0
       and not (gen3 and CoopField.isEgg3(mon))
       and not (taken and taken[i]) then
      out[#out + 1] = { index = i, mon = mon }
    end
  end
  return out
end

-- Choosing who comes out after a faint.
--
-- The same bench the SWITCH command shows, with one difference that matters:
-- it cannot be cancelled. A monster has fainted and its slot is empty -- there
-- is no "never mind" available, so B does nothing here rather than dropping
-- the player back into a turn they cannot take.
function M:updateReplace(input)
  -- A solo double asks each emptied seat in turn (see `updateReplaceOwn`).
  if self.ownSlots then return self:updateReplaceOwn(input) end
  local slot = self.sim:slot(self.mine)
  local bench = self:benchOf(slot)
  if #bench == 0 then
    self.replacing = nil
    return
  end
  self.switchIndex = math.min(self.switchIndex or 1, #bench)
  local moved = listPress(self.switchIndex, #bench, input)
  if moved then
    self.switchIndex = moved
  elseif input:wasPressed("a") then
    self.replacing = nil
    self:sendAction({ slot = self.mine, kind = CoopSim.REPLACE,
                      index = bench[self.switchIndex].index })
  end
end

function M:updateSwitch(input)
  local bench = self:benchOf(self:mySlot())
  if #bench == 0 then
    -- Said out loud and routed back through the message flow rather than
    -- bounced silently: a menu that opens and closes on the same button looks
    -- like a broken screen, and gives a player mashing A no way out.
    self:say("There's no one\nelse to send out!")
    self.phase = "messages"
    self.after = self.passAction and "move" or "choose"
    self.passAction = nil
    return
  end
  local moved = listPress(self.switchIndex or 1, #bench, input)
  if moved then
    self.switchIndex = moved
  elseif input:wasPressed("b") then
    -- Out of BATON PASS's picker is back to the move list it came from.
    self.phase = self.passAction and "move" or "choose"
    self.passAction = nil
  elseif input:wasPressed("a") then
    local pass = self.passAction
    self.passAction = nil
    if pass then
      -- BATON PASS, naming its successor (`asksPass`): the seat's party
      -- position, the switch's own reading of a bench row.
      pass.pass = bench[self.switchIndex].index
      self:commit(pass)
    else
      self:commit({ slot = self.mine, kind = "switch",
                    index = bench[self.switchIndex].index })
    end
  end
end

-- Gold's BATON PASS successor (MediatedBattle `asksPass` has the cart's
-- rule: pokecrystal BattleCommand_BatonPass opens the party menu for the
-- player's side once CheckAnyOtherAlivePartyMons finds somebody, in every
-- kind of battle).  Asked up front, as the move is chosen, and carried on
-- the choice as `pass` -- the party position the referee's `partyIndexOf`
-- matches, as a switch's `slot`.  Co-op's one mediated seat, Gold only; with
-- nobody on the bench nothing is asked (the referee's "But it failed!").
function M:asksPass(move)
  if self.gen3 or self.ownSlots or not self.mediated then return false end
  if Gen.generation(self.game) ~= 2 then return false end
  if not Mediated.isBatonPass2(move, self.game) then return false end
  local seat = self.sim and self:mySlot()
  return seat ~= nil and #self:benchOf(seat) > 0
end

-- What is in the bag that can be used in a battle at all.
--
-- Mediated fights follow the uploaded bag sheet (same set the hub proves).
-- Host-sim fights still read the live save, but only ids BattleSim knows.
function M:usableItems()
  if self.itemList then return self.itemList end
  -- Gen 3: numeric ids in the session's pockets, named by the cart.
  if self.gen3 then
    self.itemList = self:usableItems3()
    return self.itemList
  end
  local out = {}
  local inventory = (self.game.save and self.game.save.inventory) or {}
  local items = self.game.data.items or {}
  if self.mediated and type(self.bagSheet) == "table" then
    for id, bagCount in pairs(self.bagSheet) do
      local effect = Mediated.itemIsBattleUsable(id, self.game)
      if effect and (bagCount or 0) > 0 then
        local inv = inventory[id] or 0
        local count = effect.noConsume
          and ((inv >= 1 or bagCount >= 1) and 1 or 0)
          or math.min(bagCount, inv)
        if count > 0 then
          local def = items[id]
          out[#out + 1] = {
            id = id, name = (def and def.name) or id, count = count, effect = effect,
          }
        end
      end
    end
  else
    for id, count in pairs(inventory) do
      if type(id) == "string" and (count or 0) > 0 then
        local effect = Mediated.itemIsBattleUsable(id, self.game)
        if effect then
          local def = items[id]
          out[#out + 1] = {
            id = id, name = (def and def.name) or id, count = count, effect = effect,
          }
        end
      end
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  self.itemList = out
  return out
end

function M:updateItem(input)
  local items = self:usableItems()
  if #items == 0 then
    self:say("You have nothing\nto use!")
    self.phase = "messages"
    self.after = "choose"
    return
  end
  local moved = listPress(self.itemIndex or 1, #items, input, true)
  if moved then
    self.itemIndex = moved
  elseif input:wasPressed("b") then
    self.phase = "choose"
  elseif input:wasPressed("a") then
    local pick = items[self.itemIndex]
    local Effects = effectsFor(self.game)
    local effect = pick.effect or Effects.itemEffect(pick.id)
    if self.mediated then
      -- Parity with MediatedBattle: party / move pickers for heals, Revive,
      -- Ether, vitamins; balls/doll/flute/X-items commit without a bench pick.
      self.itemPick = pick
      local seat = self:mySlot()
      local active = (seat and seat.active) or 1
      -- A POKé DOLL outside coop_wild: the cart's "This isn't the time" and
      -- the bag back up, nothing filed (Mediated.dollRefusal).
      local notTime = effect and effect.pokeDoll and Mediated.dollRefusal(self.game, self.mode)
      -- A Gen 3 ball at a wild monster this copy could not keep (a partner's
      -- species-mod slot it has no row for): refused before the referee
      -- spends the ball, not after a catch that has nowhere to go.
      -- (Red and Gold: a species this copy has no record of at all.)
      local cantKeep = effect and effect.ball and not self:canKeepWild()
      if not effect then
        self:commitMediatedItem(active, nil)
      elseif notTime then
        self.itemPick = nil
        self.phase = "messages"
        self.after = "item"
        self:say(notTime)
      elseif cantKeep then
        self.itemPick = nil
        self.phase = "messages"
        self.after = "item"
        self:say(M.CANT_KEEP_WILD3)
      elseif effect.ball or effect.pokeDoll or effect.pokeFlute then
        self:commitMediatedItem(nil, nil)
      elseif effect.activeOnly then
        self:commitMediatedItem(active, nil)
      elseif effect.needsMove or effect.needsParty or effect.faintedOnly then
        self.switchIndex = 1
        self.phase = "item_party"
      else
        self:commitMediatedItem(active, nil)
      end
    else
      -- Host-sim: debit on commit; owed refunds if the turn never resolves.
      local inventory = self.game.save and self.game.save.inventory
      if inventory and (inventory[pick.id] or 0) > 0
         and not (effect and effect.noConsume) then
        inventory[pick.id] = inventory[pick.id] - 1
        if inventory[pick.id] <= 0 then inventory[pick.id] = nil end
        self.owed = pick.id
      end
      self.itemList = nil
      self:commit({ slot = self.mine, kind = "item", item = pick.id })
    end
  end
end

-- The teammates' seats the picked item may be used on: everybody else still
-- here on our side, for a medicine.  A co-op rule, not a cart's -- a cart has
-- one trainer a side -- and the referee's own list (`_allyItem`): an X item is
-- for the monster out in front of the player, and a vitamin would change
-- somebody else's save for good.  A solo double's two seats share one party,
-- and a host-simulated fight resolves no item but its own.
function M:itemAllies()
  local effect = self.itemPick and self.itemPick.effect
  if not self.mediated or self.ownSlots or type(effect) ~= "table" then return {} end
  if effect.vitamin or effect.activeOnly or not (effect.needsParty or effect.needsMove) then
    return {}
  end
  local mine, out = self:mySlot(), {}
  for _, slot in ipairs((mine and self.sim.slots) or {}) do
    if slot.index ~= mine.index and slot.side == mine.side and slot.owner ~= nil
       and not slot.gone and self:medFieldOf(slot.index) ~= nil then
      out[#out + 1] = slot
    end
  end
  return out
end

-- Party rows for mediated item targeting: our own, then each teammate's
-- (`itemAllies`), theirs carrying whose they are (`who`).  `index` is 1-based
-- in the party of the seat the row names.
function M:itemPartyRows()
  local out = {}
  local function add(seat, who)
    local active = (seat and seat.active) or 1
    for i, mon in ipairs((seat and seat.party) or {}) do
      -- An egg is no target for a battle item (it has no sheet in the fight).
      if not (self.gen3 and CoopField.isEgg3(mon)) then
        local label = mon.nickname or mon.species or ("#" .. i)
        if self.gen3 then
          label = Sheet3.displayName(mon, tonumber(mon.species or mon.speciesId))
        end
        out[#out + 1] = {
          index = i,
          slot = seat,
          who = who,
          mon = mon,
          label = tostring(label),
          fainted = (mon.hp or 0) <= 0,
          active = i == active,
        }
      end
    end
  end
  add(self:mySlot())
  for _, slot in ipairs(self:itemAllies()) do
    add(slot, tostring(slot.name or "PARTNER"))
  end
  return out
end

-- The picker's heading: whose party the cursor is in.
function M:itemPartyTitle(own, rows)
  local row = (rows or self:itemPartyRows())[self.switchIndex or 1]
  if row and row.who then return row.who .. "'s " .. own end
  return own
end

-- The monster the item_move list is about: ours, or the teammate's picked.
function M:itemMoveMon()
  local mine = self:mySlot()
  local seat = self.itemPartySeat and self.sim and self.sim:slot(self.itemPartySeat) or mine
  local party = (seat and seat.party) or {}
  return party[self.itemPartyIndex or (seat and seat.active) or 1]
end

function M:updateItemParty(input)
  local rows = self:itemPartyRows()
  if #rows == 0 then
    self.phase = "item"
    return
  end
  -- A teammate who left took their rows with them.
  self.switchIndex = math.min(self.switchIndex or 1, #rows)
  local moved = listPress(self.switchIndex, #rows, input, true)
  if moved then
    self.switchIndex = moved
  elseif input:wasPressed("b") then
    self.itemPick = nil
    self.phase = "item"
  elseif input:wasPressed("a") then
    local row = rows[self.switchIndex]
    local effect = self.itemPick and self.itemPick.effect
    -- Same Gen 1 picker gate as MediatedBattle:updateItemParty. Co-op only
    -- drains `messages` while phase is "messages"; stay on the picker after.
    -- The generation's own table: Gold's revives and berries are not in Gen
    -- 1's, and asking it answered "fails on a fainted mon" for nothing.
    local Effects = effectsFor(self.game)
    if effect and (
         (effect.faintedOnly and not row.fainted)
         or (row.fainted and Effects.itemFailsOnFainted(effect))
       ) then
      self:say(Mediated.NO_EFFECT_LINE)
      self.phase = "messages"
      self.after = "item_party"
      return
    end
    local ally = row.who and row.slot.index or nil
    if effect and effect.needsMove then
      self.moveIndex = 1
      self.itemPartyIndex, self.itemPartySeat = row.index, ally
      self.phase = "item_move"
      return
    end
    self:commitMediatedItem(row.index, nil, ally)
  end
end

function M:updateItemMove(input)
  local seat = self:mySlot()
  local mon = self:itemMoveMon()
  local moves = (mon and mon.moves) or {}
  if #moves == 0 then
    self.phase = "item_party"
    return
  end
  local moved = listPress(self.moveIndex or 1, #moves, input, true)
  if moved then
    self.moveIndex = moved
  elseif input:wasPressed("b") then
    self.phase = "item_party"
  elseif input:wasPressed("a") then
    self:commitMediatedItem(self.itemPartyIndex or (seat and seat.active) or 1,
                            self.moveIndex, self.itemPartySeat)
  end
end

-- Mediated item commit: debit after hub `item` event; partySlot is 1-based.
-- `ally` is the teammate's seat the medicine is for, `partyIndex` then counting
-- in that seat's party.
function M:commitMediatedItem(partyIndex, moveIndex, ally)
  local pick = self.itemPick
  if not pick then return false end
  local effect = pick.effect
  -- An item the cart would not use (`medItemNoEffect`): its line, the bag
  -- back up, nothing filed and nothing spent.  A teammate's monster is not
  -- judged here: this copy's reading of it may be behind, and the referee
  -- keeps the item of a use that does nothing (`_itemFizzles`).
  if not ally and self:medItemNoEffect(pick, effect, partyIndex, moveIndex) then
    self.itemPick = nil
    self:say(Mediated.NO_EFFECT_LINE)
    self.phase = "messages"
    self.after = "item"
    return false
  end
  local bagCount = self.bagSheet and self.bagSheet[pick.id] or 0
  if bagCount < 1 and not (effect and effect.noConsume) then
    self:say("You have nothing\nto use!")
    self.phase = "choose"
    self.itemPick = nil
    return false
  end
  if not (effect and effect.noConsume) then
    local have
    if self.gen3 then
      have = Gen3.bag.count(tonumber(pick.id))
    else
      local inventory = self.game.save and self.game.save.inventory
      have = inventory and inventory[pick.id] or 0
    end
    if not ((tonumber(have) or 0) > 0) then
      self:say("You have nothing\nto use!")
      self.phase = "choose"
      self.itemPick = nil
      return false
    end
  end
  self.pendingItem = pick.id
  self.pendingItemSlot = not ally and partyIndex or nil
  self.itemList = nil
  self.itemPick = nil
  local fields = {
    slot = self.mine, kind = "item",
    -- Gen 3 names the item by its number as a string (C4 §4), the way
    -- MediatedBattle's choice does.
    item = self.gen3 and tostring(pick.id) or pick.id,
  }
  -- Gen 3 Repeat Ball: whether this player's dex already has the wild
  -- species caught rides on the throw (docs/plans/gen3-battle-sheet.md §1.2).
  if self.gen3 and effect and effect.ball then fields.dexCaught = self:wildDexCaught3() end
  if partyIndex then fields.partySlot = partyIndex - 1 end
  fields.ally = ally
  if moveIndex then fields.move = moveIndex - 1 end
  if not self:commit(fields) then
    self.pendingItem = nil
    self.pendingItemSlot = nil
    -- A solo double's refused medicine goes back to the party list it was
    -- aimed from (`refuseOwn`), which reads the pick it is aiming.
    if self.ownSlots then self.itemPick = pick end
    return false
  end
  return true
end

-- The seats the "Attack who?" picker walks: both living foes -- and, on Gen 3,
-- the partner as well (CoopSim.targetsFor's `ally`: the cart's doubles cursor
-- walks every other battler for a SELECTED move). One list for the picker, the
-- arena's arrow and the band's rows, so the three can never disagree.
function M:targetChoices()
  local mine = self:mySlot()
  if not (mine and self.sim) then return {} end
  if self.gen3 then return self.sim:targetsFor(mine, { ally = true }) end
  local out = self.sim:targetsFor(mine)
  -- ...and a Gold foe `standing` at 0 HP (`seatDown`): still the monster in
  -- that seat, and the cart aims at it.
  if self.medStanding then
    local listed = {}
    for _, entry in ipairs(out) do listed[entry] = true end
    for _, slot in ipairs(self.sim.slots or {}) do
      if slot.side ~= mine.side and not listed[slot] and not self:seatDown(slot)
         and self.sim:isDown(slot) then
        out[#out + 1] = slot
      end
    end
  end
  return out
end

function M:updateTarget(input)
  local targets = self:targetChoices()
  -- The picker was opened on a target that has since fainted or left. The
  -- early return this used to be swallowed B as well as everything else, so
  -- the player sat on a blank "Attack who?" with no key that did anything --
  -- a wedged battle for all four, from one monster fainting at the wrong
  -- moment. Back out instead; the command menu is still answerable.
  if #targets == 0 then
    self.phase = "choose"
    return
  end
  if self.targetIndex > #targets then self.targetIndex = #targets end
  -- Gen1 battlefield: d-pad walks a field cursor (wraps). Classic / Gen2
  -- keeps the clamped list picker (LEFT/RIGHT stay aliases for UP/DOWN).
  local step = 0
  if input:wasPressed("up") or input:wasPressed("left") then step = -1
  elseif input:wasPressed("down") or input:wasPressed("right") then step = 1 end
  if step ~= 0 then
    if self:usesBattlefield() then
      local nextIdx = Battlefield.nextTarget(targets, self.targetIndex or 1, step)
      if nextIdx then self.targetIndex = nextIdx end
      self.targetSince3 = self.frame
    elseif self.ownSlots then
      -- A solo double on the GBA page walks the cart's own ring (no list;
      -- the aimed-at battler blinks). See `stepTarget3`.
      self:stepTarget3(targets, step)
    else
      self.targetIndex =
        math.max(1, math.min(#targets, self.targetIndex + step))
      -- Same frame as the cursor: otherwise the slide waited for the next
      -- update tick and the center pair lagged the "Attack who?" list.
      self:beginFocusSlides()
    end
  elseif input:wasPressed("b") then
    -- The cart backs out of aiming into the move menu, the move still under
    -- the cursor (pret battle_controller_player.c:346; the engine's ui.lua
    -- handle_target_input). Co-op has always gone back to the commands.
    self.phase = self.ownSlots and "move" or "choose"
  elseif input:wasPressed("a") then
    local target = targets[self.targetIndex]
    local action = { slot = self.mine, move = self.moveIndex, target = target.index }
    -- A STRUGGLE (`beginStruggle`) is no MIMIC and no Bide, whatever slot
    -- it names.
    if self.medStruggle then
      action.struggle = true
      return self:commit(action)
    end
    -- Red's MIMIC against the computer: that target's moves first.
    if self:asksMimic(self:liveMoves()[self.moveIndex], target.index) then
      self.mimicAction = action
      self.mimicIndex = 1
      self.phase = "mimic"
      return
    end
    self:commit(action)
  end
end

-- ------- STRUGGLE at the menu, and the DISABLE it reads (co-op)
--
-- MediatedBattle has the rule (`mustStruggle`: pokered AnyMoveToSelect,
-- pokecrystal CheckPlayerHasUsableMoves -- every slot at 0 PP, or every slot
-- but the disabled one at a raw 0 byte, hands the player STRUGGLE with no
-- move list) and the reading of the referee's DISABLE lines (`disableLine`).
-- Co-op's one Red / Gold mediated seat only: the host-sim and Gen 3 keep
-- their own menus, and a solo double is Gen 3's.

-- Is this the seat FIGHT's rules here are about?
function M:medMenuSeat()
  return self.mediated and not self.ownSlots and not self.gen3
end

-- Our seat's disabled slot is `index` (`medDisabled`).
function M:medDisabledAt(index)
  return self:medMenuSeat() and self.medDisabled ~= nil
    and tonumber(self.medDisabled) == tonumber(index)
end

-- The cart's line for a pick at 0 PP (MediatedBattle `noPpLine`).
function M:noPpLine()
  return Mediated.noPpLine(Gen.generation(self.game))
end

-- Does FIGHT hand our monster STRUGGLE?
function M:medStruggles()
  if not self:medMenuSeat() then return false end
  return Mediated.mustStruggle(self:liveMoves(), self.medDisabled, Gen.generation(self.game))
end

-- FIGHT with nothing to pick: the cart's line (NoMovesLeftText /
-- BattleText_MonHasNoMovesLeft), then "Attack who?" -- the cart has one foe
-- and no question, but a co-op field has two, and an all-empty list has
-- always been aimed here (STRUGGLE is an ordinary attack, recoil and all).
-- The slot named is the disabled one when a Disable is why (MediatedBattle
-- `sendStruggle` has why), else the first; the choice says it is a Struggle
-- so neither a MIMIC pick nor a Bide is read off that slot.
function M:beginStruggle()
  local moves = self:liveMoves()
  local slot = tonumber(self.medDisabled)
  if not (slot and moves[slot]) then slot = 1 end
  self.medStruggle = true
  self.moveIndex = slot
  self.targetIndex = 1
  self.targetSince3 = self.frame
  local seat = self:mySlot()
  local name = self.medMineName or (seat and seat.battler and seat.battler.name)
  self:say(Mediated.noMovesLeftLine(name, Gen.generation(self.game)))
  self.phase = "messages"
  self.after = "target"
end

-- One referee line, for our seat's Disable (MediatedBattle `noteDisableLine`
-- has the rule).  A line disabling a move of ours is taken only when the
-- DISABLE's user -- the seat of the move animation just ahead of its used
-- line (`noteBideAnim`) -- is on the other side: our own monster's or our
-- partner's DISABLE is aimed at a foe, whatever species that foe is.
function M:noteDisableLine(text)
  if not self:medMenuSeat() then return end
  local generation = Gen.generation(self.game)
  -- Read with the marks out and the breaks as spaces (Mediated.plainLine).
  text = Mediated.plainLine(text)
  if generation == 1 and text == "All STATUS changes are eliminated!" then
    self.medDisabled = nil
    return
  end
  local said, slot = Mediated.disableLine(text, self.medMineName, self:liveMoves(), self.game)
  if said == "off" then
    self.medDisabled = nil
  elseif said == "on" then
    local at = self.medAnimAt
    local user = at ~= nil and self.sim and self.sim:slot(at) or nil
    local own = self:mySlot()
    if user == nil or own == nil or user.side ~= own.side then
      self.medDisabled = slot
    end
  end
end

-- ------- an item the cart does not use (co-op)
--
-- MediatedBattle has the rule (`itemWontHaveEffect`: pokered ItemUseNoEffect /
-- pokecrystal WontHaveAnyEffectMessage keep the item and the turn, and both
-- referees refuse such a choice at the door -- silence, from a hub), asked
-- here of this seat's own party monster before anything is filed.

function M:medItemNoEffect(pick, effect, partyIndex, moveIndex)
  if not self:medMenuSeat() then return false end
  local seat = self:mySlot()
  if not seat then return false end
  local index = partyIndex or seat.active or 1
  local mon = (seat.party or {})[index]
  local onField = index == (seat.active or 1)
  local flags = self.medItemFlags2 or {}
  return Mediated.itemWontHaveEffect(Gen.generation(self.game), self.game,
    pick and pick.id, effect, mon, {
      onField = onField, move = moveIndex,
      confused = onField and seat.battler ~= nil and seat.battler.confusedTurns ~= nil,
      xAccuracy = flags.xAccuracy, focusEnergy = flags.focusEnergy, mist = flags.mist,
    })
end

-- Gold's wPlayerSubStatus4 bits on our monster out (MediatedBattle
-- `noteItemFlags2` has the rule): our FOCUS ENERGY / MIST lines, and a
-- BATON PASS of ours, which carries them to the one it sends out.
local ITEM_FLAGS2 = { "xAccuracy", "focusEnergy", "mist" }
function M:noteItemFlags2(text)
  if not self:medMenuSeat() or Gen.generation(self.game) ~= 2 then return end
  local species = self.medMineName
  if type(text) ~= "string" or type(species) ~= "string" or species == "" then return end
  if self.medAnimAt ~= nil and self.medAnimAt ~= self.mine then return end
  text = Mediated.plainLine(text)
  self.medItemFlags2 = self.medItemFlags2 or {}
  if text == species .. "'s getting pumped!" then
    self.medItemFlags2.focusEnergy = true
  elseif text == species .. "'s shrouded in MIST!" then
    self.medItemFlags2.mist = true
  else
    local label = text:match("^" .. species:gsub("%W", "%%%0") .. " used (.-)!$")
    if not label then return end
    label = label:upper()
    for _, move in ipairs(self:liveMoves()) do
      if Mediated.isBatonPass2(move, self.game)
         and (label == tostring(self:moveLabel(move.id)):upper()
              or label == tostring(move.id):upper()) then
        local carried = {}
        for _, key in ipairs(ITEM_FLAGS2) do carried[key] = self.medItemFlags2[key] end
        self.medItemFlags2Passed = carried
        return
      end
    end
  end
end

-- The move slot a FIGHT sends with no move list, or nil for the list
-- (MediatedBattle `lockedFightSlot`): a Bide going on (Gold's storing line,
-- Red's used-line-to-release reading), or -- Red -- our monster asleep or
-- frozen.  A Red trapper or held monster keeps the list (MediatedBattle has
-- why).  Co-op's one mediated seat only.
function M:lockedFightSlot()
  if not self.mediated or self.ownSlots or self.gen3 then return nil end
  if self.bideLocked then return self.bideSlot or 1 end
  if Gen.generation(self.game) == 1 then
    local seat = self:mySlot()
    local mon = seat and seat.battler and seat.battler.mon
    local status = type(mon) == "table" and mon.status or nil
    if status == "SLP" or status == "FRZ" then return self:rememberedMove() end
  end
  return nil
end

-- What a filed choice says about a Bide (MediatedBattle's `bideFiled`): a
-- BIDE chosen, or a locked-in FIGHT, may be one going on; anything else is
-- not -- PACK and PKMN end one (pokecrystal `.reset_bide`).  A METRONOME or
-- a MIRROR MOVE is filed as a call (`callFiled`), a Bide only once the
-- referee reports BIDE on our seat (`noteBideAnim`).  Red's reading takes
-- its start through the same gate (`onBattleEvent`).
function M:noteBideChoice(action)
  if self.ownSlots then return end
  local kind = action and action.kind
  if action and action.struggle then
    self.bideFiled, self.callFiled, self.bideLocked = nil, nil, nil
    return
  end
  local move = kind == nil and self:liveMoves()[tonumber(action.move) or 0] or nil
  self.callFiled = nil
  if kind == nil and action.locked and self.bideLocked then
    self.bideFiled = true
  elseif kind == nil and Mediated.isBideMove(move, self.game) then
    self.bideFiled, self.bideSlot = true, math.floor(tonumber(action.move))
  else
    self.bideFiled = nil
    if kind == nil and not self.gen3 and Mediated.isCallMove(move, self.game) then
      self.callFiled = math.floor(tonumber(action.move))
    end
  end
  self.bideLocked = nil
end

-- An `anim` on the mediated stream, for the Bide reading (MediatedBattle
-- `noteBideAnim` has the rule): the seat the next used line is about, and a
-- call this seat filed that the referee reports as BIDE on it.
--
-- A `quiet` animation (K22) names nobody's next line and is passed over
-- (MediatedBattle's twin note has why a cart `_ANIM` still counts).
function M:noteBideAnim(msg)
  if msg.quiet == true then return end
  local at = self:medSlotOf(msg)
  self.medAnimSeq, self.medAnimAt = tonumber(msg.seq), at
  if self.callFiled and at ~= nil and at == self.mine
     and Mediated.isBideId(msg.text, self:liveMoves(), self.game) then
    self.bideFiled, self.bideSlot = true, self.callFiled
    self.callFiled = nil
  end
end

-- False when the used line is another seat's -- a co-op partner's or a
-- foe's, whatever species it names (MediatedBattle `usedLineOurs`).  A Red /
-- Gold line says whose it is (K17): a mark on the other side is never ours,
-- and on ours the seat whose monster it names (`medUsedFrom`).  Otherwise --
-- an unmarked line, or two namesakes on our side -- the move animation it
-- follows straight on says, and no animation ahead of it reads as before.
function M:usedLineOurs(seq, text)
  local side = type(text) == "string" and text:match("^%^([ab])") or nil
  if side then
    if side ~= self:viewerSide() then return false end
    local from = self:medUsedFrom(text)
    if from ~= nil then return from == self.mine end
  end
  seq = tonumber(seq)
  if not (seq and self.medAnimSeq and self.medAnimSeq == seq - 1) then return true end
  return self.medAnimAt == nil or self.medAnimAt == self.mine
end

-- A METRONOME / MIRROR MOVE this seat filed that called BIDE, read off the
-- called move's own used line (MediatedBattle `noteCalledBide`): pokered
-- BideEffect plays XSTATITEM_ANIM on its first turn (K22), so no BIDE
-- animation names it any more.
function M:noteCalledBide(text, seq)
  if not self.callFiled then return end
  if not self:usedLineOurs(seq, text) then return end
  self.bideFiled, self.bideSlot = true, self.callFiled
  self.callFiled = nil
end

-- ------- Red's MIMIC pick (co-op)
--
-- MediatedBattle's `asksMimic` has the rule (pokered MimicEffect
-- `.letPlayerChooseMove`: outside a link battle the player picks off the
-- enemy's move list), asked here once the target is chosen -- the monster
-- whose list the cart would open -- and carried on the choice as `mimic`
-- (0-based).  coop_wild and coop_npc only: a fight between players is a link
-- battle, which takes `.getRandomMove` on both sides.  B goes back to the
-- target.

function M:asksMimic(move, targetIndex)
  if self.gen3 or self.ownSlots or not self.mediated then return false end
  if Gen.generation(self.game) ~= 1 then return false end
  if not Mediated.KEEPS_HELD_MODES[self.mode] then return false end
  if type(move) ~= "table" then return false end
  local data = self.game and self.game.data
  local def = type(data) == "table" and type(data.moves) == "table"
    and data.moves[move.id] or nil
  local mimic = move.id == "MIMIC" or (type(def) == "table" and def.effect == "MIMIC_EFFECT")
  if not mimic then return false end
  return #self:seatMoveList(targetIndex) > 0
end

-- The battle list of the monster on a seat, as this screen knows it: the
-- referee's TRANSFORM / MIMIC list for it (`medSeatMoves`), else its
-- battler's own rows.
function M:seatMoveList(index)
  local shown = self.medSeatMoves and self.medSeatMoves[index]
  if type(shown) == "table" and #shown > 0 then return shown end
  local slot = index and self.sim and self.sim:slot(index)
  local battler = slot and slot.battler
  local moves = battler and (battler.curMoves or (battler.mon and battler.mon.moves))
  return type(moves) == "table" and moves or {}
end

function M:mimicRows()
  local rows = {}
  local target = self.mimicAction and self.mimicAction.target
  for _, move in ipairs(self:seatMoveList(target)) do
    if #rows >= Config.BATTLE_MOVE_MAX then break end
    rows[#rows + 1] = { label = self:moveLabel(move.id) or tostring(move.id or "-") }
  end
  return rows
end

function M:updateMimic(input)
  local rows = self:mimicRows()
  if #rows == 0 or not self.mimicAction then
    self.phase = "target"
    return
  end
  local at = self.mimicIndex or 1
  if at < 1 or at > #rows then at = 1 end
  local moved = listPress(at, #rows, input, true)
  if moved then
    self.mimicIndex = moved
  elseif input:wasPressed("b") then
    self.phase = "target"
  elseif input:wasPressed("a") then
    local action = {}
    for k, v in pairs(self.mimicAction) do action[k] = v end
    action.mimic = at
    self.mimicAction = nil
    self:commit(action)
  end
end

-- ------- RUN, in a battle where the other side is people
--
-- **A party cannot leave one of these on one person's say-so.** Two players
-- share a side, share the loss, and share the ranked points that go with it --
-- so one of them pressing RUN is a proposal, not a decision, and the whole of
-- this section is the shape of that proposal.
--
-- Four states, and every one of them is torn down by something that cannot be
-- forgotten:
--
--   asking    -- the asker, waiting. Nothing has been committed: their slot
--                still owes the turn an action, so the deadline treats them
--                exactly as it treats anybody who has not answered.
--   deciding  -- the partner, holding a two-answer picker over whatever they
--                were doing. Offered to a partner who is *spectating* too:
--                their monsters are gone, their half of the decision is not.
--   fleeing   -- the answer was yes; the host's closing events are on their way.
--   refused   -- the answer was no; a line to read, and then the command menu
--                back exactly as it was left, with the turn's own clock still
--                running.
--
-- ------- what rides on the wire, and why the hub never had to learn it
--
-- Two payload kinds inside the battle's existing relay envelope
-- (Wire.COOP_RUN_ASK / Wire.COOP_RUN_ANSWER). Both hubs forward a co-op payload
-- unread -- shape is the only thing they judge -- so this needed no hub change
-- on either side, and a client built before it drops both through its inbound
-- dispatch without a branch. A mixed-version battle therefore degrades to
-- today's behaviour rather than to a hang: the ask is never answered, and the
-- turn deadline files it as a refusal like any other.
--
-- Neither message names a slot. Who asked is the `from` the hub stamps, and
-- which slot that is, is a fact the receiving client reads off its own copy of
-- the field -- the same rule the `act` handler follows, and for the same
-- reason: a slot named in a payload is a slot a modified client could claim.
--
-- ------- and the host is still the only one that may end a battle
--
-- A yes does not end anything by itself. It is *reported*, and the host
-- resolves the flee -- and only after checking it saw the ask that a yes is an
-- answer to, so a modified client cannot forfeit its partner's battle by
-- posting consent nobody asked for.

-- Is this a battle between four players, or two players and a trainer?
--
-- Answered off the field rather than off the trainer record, because that is
-- the description all four clients were built from: a co-op battle against an
-- NPC carries ownerless slots and a party battle carries none.
-- `self.trainer` would be a weaker test -- a script-driven battle need not name
-- a trainer at all -- and this is the question the run rule turns on.
function M:partyBattle()
  local slots = (self.sim and self.sim.slots) or {}
  if #slots == 0 then return false end
  for _, slot in ipairs(slots) do
    if slot.owner == nil then return false end
  end
  return true
end

-- The other player on this slot's side, if there is still somebody there.
--
-- "Still there" means **present**, not standing. A partner whose last monster
-- fell is spectating -- they have a screen, they are watching this battle, and
-- half of the decision to leave it is theirs exactly as it was before. A
-- partner whose client has gone is the other thing entirely: there is nobody to
-- ask, so this answers nil and the ask is skipped rather than waited on.
function M:partnerOf(slot)
  if not (slot and self.sim) then return nil end
  for _, other in ipairs(self.sim.slots or {}) do
    if other.index ~= slot.index and other.side == slot.side
       and other.owner ~= nil and not other.gone then
      return other
    end
  end
  return nil
end

-- Which slot a player id is sitting in, on this client's copy of the field.
function M:slotOwnedBy(id)
  if id == nil or not self.sim then return nil end
  for _, slot in ipairs(self.sim.slots or {}) do
    if slot.owner ~= nil and slot.owner == id then return slot end
  end
  return nil
end

-- Two answers, laid out in the box four commands normally sit in. Published so
-- the suite can assert the picker without a graphics device.
local RUN_ANSWERS = { "YES", "NO" }
M.RUN_ANSWERS = RUN_ANSWERS

-- ------- and the cursor starts on **NO**, which is the whole safety of it
--
-- Every other picker on this screen opens on the answer a player most often
-- wants. This one opens on the answer that costs nothing, because of *when* it
-- appears: a consent prompt lands at the messages->choose handover, which is
-- the exact moment all four players are holding A to get through the last
-- turn's narration. Opening on YES would mean one already-travelling press
-- forfeits the battle for four people and books two ranked losses -- a decision
-- nobody consciously made, and one that cannot be taken back.
--
-- So the button that is already down answers "no", which is the answer that
-- leaves everything exactly as it was. Saying yes takes a direction and then a
-- press, which is what a deliberate decision looks like.
local RUN_DEFAULT = 2   -- "NO"
M.RUN_DEFAULT = RUN_DEFAULT

-- ------- and on a refereed fight the partner cannot be asked at all
--
-- **This is a real loss, so it is written down rather than worked around.** The
-- ask and the answer ride `mmo.coop_relay`, and both hubs stop forwarding a
-- co-op payload the moment they start refereeing the fight (src/Hub.lua's
-- COOP_RELAY handler) -- so on the mediated path there is no channel left to put
-- a question on. There is no room in the mmo.battle_* vocabulary for one either:
-- a choice says what was pressed, and "may I?" is not a choice.
--
-- What is kept is the half of the consent flow that was protecting against an
-- accident rather than against a partner: the picker, and its cursor starting on
-- NO. See RUN_DEFAULT -- the prompt lands at the exact moment all four players
-- are holding A through the last turn's narration, and one already-travelling
-- press must not forfeit a ranked battle. So the player is asked to confirm,
-- with the safe answer under the cursor, and their partner is not consulted.
--
-- Restoring the veto is an additive wire change (a run-consent pair inside the
-- battle vocabulary, refereed like everything else) and belongs with whoever
-- teaches the intermediator about it.
function M:mediatedRunAsk()
  local partner = self:partnerOf(self:mySlot())
  self.runAsk = { role = "confirming", name = partner and partner.name,
                  index = RUN_DEFAULT, clock = 0 }
  return true
end

-- Ask the partner. Commits nothing — except `coop_wild`, which never asks:
-- flee is unilateral (solo-wild), so this routes to a run choice instead.
function M:askToRun()
  if self.mode == "coop_wild" then
    return self:commit({ slot = self.mine, kind = "run" })
  end
  if not self:partyBattle() then return false end
  if self.mediated then return self:mediatedRunAsk() end
  local partner = self:partnerOf(self:mySlot())
  self.runAsk = { role = "asking", slot = partner and partner.index,
                  name = partner and partner.name }
  if self.net then self.net.send({ t = Wire.COOP_RUN_ASK }) end
  -- The host hears its own ask directly rather than off the wire: the relay
  -- fans a message out to everyone *except* its sender, so a host that waited
  -- to receive its own ask would wait forever.
  if self.host then self:hostRunAsk(self.mine) end
  return true
end

-- The partner's answer, sent and -- when this client is also the host --
-- acted on in the same breath, for the reason above.
function M:answerRun(ok)
  if not self.runAsk then return false end
  ok = ok and true or false
  -- A refereed fight has one answer to give and one place to give it: the run is
  -- a choice like any other, and what it costs -- one side leaving loses the
  -- battle with reason `run` -- is the intermediator's policy rather than this
  -- screen's. A no is simply the prompt coming down.
  if self.mediated then
    self.runAsk = nil
    if not ok then return true end
    self.runAsk = { role = "fleeing" }
    self:markActed(self.mine)
    self.phase = "wait"
    return self:sendMediatedChoice({ kind = "run" })
  end
  -- A yes leaves this player watching for the host's closing events; a no puts
  -- them straight back where they were, because nothing about their own turn
  -- was ever touched.
  self.runAsk = ok and { role = "fleeing" } or nil
  if self.net then
    self.net.send({ t = Wire.COOP_RUN_ANSWER, ok = ok })
  end
  if self.host then self:hostRunAnswer(self.mine, ok) end
  return true
end

-- The host, noting an ask.
--
-- Recorded rather than acted on, because the thing that acts on it is the
-- answer -- with one exception, which is the whole reason this returns
-- something: a player whose partner is **gone** has nobody to get permission
-- from, and holding them in a battle until a disconnected client answers would
-- be the deadlock this consent flow exists to avoid. They leave immediately.
function M:hostRunAsk(index)
  if not (self.host and self.sim) or self.result then return false end
  if not self:partyBattle() then return false end
  local slot = self.sim:slot(index)
  if not (slot and slot.owner ~= nil and not slot.gone) then return false end
  self.runAsks = self.runAsks or {}
  self.runAsks[index] = true
  if not self:partnerOf(slot) then return self:resolveFlee(index) end
  return true
end

-- The host, hearing an answer.
--
-- A no is nothing to the host: the asker closes their own wait on the same
-- message, and no turn state was ever written. A yes is checked against the ask
-- it claims to answer -- the answerer's partner must be a slot this host
-- actually saw ask, on this turn -- and only then does the party leave.
function M:hostRunAnswer(index, ok)
  if not (self.host and self.sim) or self.result then return false end
  if not ok then return false end
  local slot = self.sim:slot(index)
  local partner = slot and self:partnerOf(slot)
  if not (partner and (self.runAsks or {})[partner.index]) then
    mod.log:warn("a co-op run answer arrived with no ask behind it, so it is "
      .. "ignored; the battle carries on and whoever wanted to leave can pick "
      .. "RUN again")
    return false
  end
  return self:resolveFlee(partner.index)
end

-- The party leaves, and the battle ends for all four.
--
-- Broadcast as an ordinary resolved batch -- a numbered `res` with the field's
-- signature on it -- so the three replayers apply it through exactly the path
-- every turn takes. The `over` event inside it is the *same* event a knockout
-- produces, which is what makes `resultFor` answer "loss" on both clients that
-- left and "win" on both they left, and the ranked report that follows is the
-- one that was already there. Nothing new reaches the outcome vocabulary.
--
-- No action is resolved, so nothing is spent: an item paid for on the turn that
-- was being decided is still owed, and `refundUnspent` gives it back on the way
-- out.
function M:resolveFlee(index)
  if not (self.host and self.sim) or self.result then return false end
  -- Not on a refereed fight: this broadcasts a resolved batch, which is the one
  -- thing a mediated host may not do. Unreachable today -- `askToRun` never
  -- reaches here and the relay carries no consent -- and guarded anyway, because
  -- what it would produce is four clients ending a battle the referee is still
  -- running.
  if self.mediated then return false end
  local slot = self.sim:slot(index)
  if not (slot and slot.side) then return false end

  local events = {}
  events[#events + 1] = { kind = "msg",
    text = (slot.name or "Someone") .. "'s party\nfled the battle!" }
  if not self.sim:fled(slot.side, function(e) events[#events + 1] = e end) then
    return false
  end

  -- The turn that was being decided is void, and everything that belonged to it
  -- goes with it -- including the deadline, which has nothing left to enforce.
  self.pending = {}
  self.acted = nil
  self.runAsks = nil
  self.turnOpened = nil

  self.seq = (self.seq or 0) + 1
  if self.net then
    self.net.send({ t = "res", seq = self.seq, sig = self.sim:signature(),
                    events = events })
  end
  self:playEvents(events)
  return true
end

-- The prompt and the wait, driven as a vertical YES/NO list -- same box as
-- every other picker on this screen.
function M:updateRunAsk(input, dt)
  local ask = self.runAsk
  if not ask then return end
  -- Ticked for every state, and counted from the first frame this prompt is
  -- actually being *driven* -- which is not the frame it arrived, if it arrived
  -- behind a batch of messages (see the branch order in `update`).
  ask.clock = (ask.clock or 0) + (dt or 0)

  -- A solo double's facility forfeit (`askForfeit3`): the cart's own YES /
  -- NO -- the cursor on NO, UP / DOWN between them, A answers, B is NO
  -- (pret battle_controller_player.c:2591 PlayerHandleYesNoBox, :1420
  -- PlayerHandleYesNoInput) -- under the same settle floor as every prompt
  -- here.  YES files this seat's RUN, which the referee plays as the forfeit
  -- (pret STATE_SELECTION_SCRIPT_MAY_RUN: B_ACTION_RUN for this battler, the
  -- next one still asked); NO goes back to the action menu, nothing filed.
  if ask.role == "forfeit" then
    ask.index = ask.index or RUN_DEFAULT
    local moved = listPress(ask.index, #RUN_ANSWERS, input)
    if moved then
      ask.index = moved
      return
    end
    if ask.clock < MSG_MIN_DWELL then return end
    if input:wasPressed("a") then
      self.runAsk = nil
      if ask.index == 1 then self:commit({ slot = ask.slot or self.mine, kind = "run" }) end
    elseif input:wasPressed("b") then
      self.runAsk = nil
    end
    return
  end

  -- "confirming" is the mediated path's own question (see `mediatedRunAsk`) and
  -- is driven by exactly the same two answers, the same safe default and the
  -- same settle floor -- only who is being asked differs, and that is a fact
  -- about the words on the box rather than about the picker.
  if ask.role == "deciding" or ask.role == "confirming" then
    ask.index = ask.index or RUN_DEFAULT
    local moved = listPress(ask.index, #RUN_ANSWERS, input)
    if moved then
      ask.index = moved
      return
    end
    -- ------- and no button counts until the box has been on screen
    --
    -- The same floor a freshly printed line gets (MSG_MIN_DWELL), for the same
    -- reason and against a worse consequence. This prompt opens at the handover
    -- with A held down; without a floor the press that dismissed the last line
    -- of narration would also answer a question the player has not seen yet.
    -- A quarter of a second is longer than any button edge and shorter than any
    -- deliberate press, so it costs a deciding player nothing.
    --
    -- The cursor is exempt: moving it is not an answer, and a player who
    -- pre-positions on YES during the floor and then presses A has made exactly
    -- the two-step decision this is asking for.
    if ask.clock < MSG_MIN_DWELL then return end
    if input:wasPressed("a") then
      self:answerRun(ask.index == 1)
    elseif input:wasPressed("b") then
      -- B backs out of every other picker on this screen, and backing out of
      -- "shall we leave?" is saying no.
      self:answerRun(false)
    end
    return
  end

  -- "asking" and "fleeing" are ended by the message that answers them, never
  -- by a button: there is nothing here for a press to mean. "refused" is a line
  -- to read, and it is read the way every other line on this screen is -- a
  -- floor before a press counts, and an auto-advance behind it (MSG_MIN_DWELL).
  --
  -- Deliberately **not** routed through the message queue, which is what would
  -- otherwise have said this: reaching the messages phase would hand the box
  -- back through `openTurn` on the way out, and re-arm the very turn deadline
  -- this refusal must leave running.
  if ask.role ~= "refused" then return end
  if ask.clock >= MSG_MIN_DWELL
     and (input:wasPressed("a") or input:wasPressed("b")) then
    self.runAsk = nil
  elseif ask.clock > MSG_AUTO_ADVANCE then
    self.runAsk = nil
  end
end

function M:drawRunAsk()
  local ask = self.runAsk
  if not ask then return end
  local name = ask.name
  if ask.role == "forfeit" then
    return self:drawList(RUN_ANSWERS, ask.index or RUN_DEFAULT, "FORFEIT?")
  end
  if ask.role == "confirming" then
    -- Its own words, because the honest sentence is different: nobody is being
    -- asked for permission, and a title that named the partner would be
    -- promising a veto they are not being given.
    return self:drawList(RUN_ANSWERS, ask.index or RUN_DEFAULT, "RUN AWAY?")
  end
  if ask.role == "deciding" then
    -- Short on purpose: the title row is one line of the box, and at NAME_MAX
    -- "%s: RUN?" is eighteen columns exactly.
    return self:drawList(RUN_ANSWERS, ask.index or RUN_DEFAULT,
      ((name or "They") .. ": RUN?"))
  end
  if ask.role == "refused" then
    return self:drawText((name or "They") .. " says\nNO!")
  end
  if ask.role == "fleeing" or not name then
    return self:drawText("Getting away...")
  end
  return self:drawText("Asking " .. name .. "\nto RUN...")
end

-- ------- one turn, across four clients

-- This client has chosen. The host files it; everybody else posts it and waits.
-- Send an action that is not part of a turn.
--
-- A replacement is answered immediately rather than collected with everybody
-- else's choices: the turn is already paused waiting for it, and holding it
-- back would deadlock the pause against itself.
function M:sendAction(action)
  -- A refereed fight asks for a switch after a faint with bench left (same
-- `switch` choice as voluntary SWITCH). Timeout / autoPick still lands
-- firstLiving. Answered as a switch on the wire.
  if self.mediated then
    return self:sendMediatedChoice({ kind = "switch", index = action.index })
  end
  if self.host then return self:applyReplace(action) end
  if self.net then self.net.send({ t = "act", action = action }) end
end

function M:applyReplace(action)
  local events = {}
  -- Said before the monster is sent out, and said to everybody: a choice that
  -- was made *for* somebody by a clock looks exactly like a choice they made,
  -- and the player who ran out of time is owed the difference.
  if action.forced then
    local slot = self.sim:slot(action.slot)
    events[#events + 1] = { kind = "msg",
      text = ((slot and slot.name) or "Someone") .. "\ntook too long!" }
  end
  -- Who is on screen, taken before the field moves. See M:holdDisplay: this is
  -- the one client that simulates first and shows afterwards, so a battler it
  -- does not hold on to here is one it can no longer draw.
  self:holdDisplay()
  local ok = self.sim:replace(action.slot, action.index,
    function(event) events[#events + 1] = event end)
  if not ok then return false end
  self.seq = (self.seq or 0) + 1
  if self.net then
    self.net.send({ t = "res", seq = self.seq,
                    sig = self.sim:signature(), events = events })
  end
  self:playEvents(events)
  self:tryResolve()
  return true
end

function M:commit(action)
  -- A solo double files each seat's command as it is confirmed, and asks the
  -- next seat only once the referee has taken it (`commitOwn`).
  if self.ownSlots and self.mediated then return self:commitOwn(action) end
  self.phase = "wait"
  -- A fight, and only a fight: `kind` is set on run / switch / item, and an
  -- item's `move` names the move being restored rather than one being used.
  -- Written only once the choice actually goes (mediated send, or host-sim
  -- below): a refused 0-PP send must not open next turn on a row nobody took.
  -- Red and Gold only: Gen 3's move list keeps the seat's own cursor
  -- (`keepMoveCursor3`), which a refused row stays under, as the cart's does.
  local memKey, memMove
  if action and action.kind == nil and tonumber(action.move) and not self.gen3 then
    local slot = self:mySlot()
    memKey = (slot and slot.active) or 1
    memMove = math.floor(action.move)
  end
  local function remember()
    if not memKey then return end
    self.moveMemory = self.moveMemory or {}
    self.moveMemory[memKey] = memMove
  end
  -- Your own answer is in, whoever else's is not -- which is what keeps the
  -- wait line from naming the person reading it.
  local answered = self.acted and self.acted[action.slot] == true
  self:markActed(action.slot)
  -- ------- and on the mediated path that is the whole of it
  --
  -- One choice, addressed to the referee, and nothing fanned out to the other
  -- three: they will see what this turn did when the intermediator tells them,
  -- which is the only account any of the four gets. Taken before the `act`
  -- below rather than beside it -- sending both would put a second, unrefereed
  -- opinion about this turn on a wire that has already cut it.
  if self.mediated then
    local ok = self:sendMediatedChoice(action)
    if ok then self:noteBideChoice(action) end
    if not ok then
      if action.kind == "item" then
        self.pendingItem = nil
        self.pendingItemSlot = nil
      end
      self:unmarkActed(action.slot)
      -- A choice the hub never took must not leave this seat in wait: that
      -- is the stall where both players watch the clock because a 0-PP move
      -- (or any other refused send) was treated as answered.
      if self.phase == "wait" then self.phase = "choose" end
      return ok
    end
    remember()
    -- A seat the referee had already answered for itself (a recharge turn) gets
    -- no second `chose`, so there is nothing to listen for.
    if not answered then self:awaitChoiceAck(action) end
    return ok
  end
  remember()
  -- ...and everybody else is told, **including when this client is the host**.
  --
  -- The host used to file straight into `pending` and return, so its own
  -- choice never went on the wire at all. The other three learn who has
  -- answered by watching `act` go past (see the observe-only branch in
  -- `drainNet`), so they could never learn the host had chosen: their wait
  -- line named the host for the whole of every turn, while the host sat in
  -- `tryResolve` waiting on *them*. The one player who is never late was the
  -- one everybody was told to wait for.
  --
  -- Sent unconditionally, and it cannot come back: the relay fans a message
  -- out to every member of the group **except its sender** (server/lib/relay.js
  -- and src/Hub.lua both skip `client.id`), so the host never receives its own
  -- `act` and the branch that files somebody else's action can never re-file
  -- this one on top of the copy going into `pending` below.
  if self.net then self.net.send({ t = "act", action = action }) end
  if self.host then
    self.pending[action.slot] = action
    return self:tryResolve()
  end
end

-- ------- a choice the referee turned down
--
-- The referee answers every choice it takes with a `chose` for that seat, and
-- says nothing at all about one it refuses: a switch while the monster is
-- wrapped, a disabled move, a medicine with nothing to cure. This screen has
-- closed its menu by then, so a refusal used to leave the player on "waiting
-- for others" until the turn's own clock ran out (issue #133).
--
-- So a ping goes out right behind the choice. The hub answers in order: a pong
-- with no `chose` ahead of it means the choice was refused, however slow the
-- connection is, and only then does the menu open again. Reopening it on a
-- guess could file the retry into the next turn.
--
-- Solo doubles hear their referee's refusal directly (`refuseOwn`).
function M:awaitChoiceAck(action)
  self.choiceAck = nil
  if self.ownSlots or self.phase ~= "wait" then return end
  local transport = self.transport
  local number = transport and type(transport.ping) == "function" and transport:ping()
  if number then self.choiceAck = { action = action, ping = number } end
end

function M:tickChoiceAck()
  local ack = self.choiceAck
  if not ack or not self.transport:heard(ack.ping) then return end
  self.choiceAck = nil
  if self.phase ~= "wait" then return end
  self.pendingItem, self.pendingItemSlot = nil, nil
  self:unmarkActed(ack.action.slot)
  self:say(self:choiceRefusedLine(ack.action))
  self.phase = "messages"
  self.after = "choose"
end

-- What to tell a player whose choice was refused. The referee gives no reason,
-- so only the two that have one likely cause name it; on Gen 3 those are the
-- cart's own lines, read from the player's text.
function M:choiceRefusedLine(action)
  if action.kind == "switch" then
    local slot = self:mySlot()
    local mon = slot and (slot.battler and slot.battler.mon
      or slot.party and slot.party[slot.active])
    local name = tostring((self.gen3 and mon
      and Sheet3.displayName(mon, tonumber(mon.species or mon.speciesId)))
      or (slot and slot.battler and slot.battler.name) or "It")
    return (self.gen3 and Gen3.battleText("gText_PkmnCantSwitchOut",
        { stringVars = { name } }))
      or ("%s can't be\nswitched out!"):format(name)
  end
  if action.kind == "run" then return "Can't escape!" end
  if action.kind == "item" then return Mediated.NO_EFFECT_LINE end
  return "That can't be\nchosen right now!"
end

-- Everything the host is still waiting on, filled in for the slots nobody is
-- sitting at. An NPC's move is chosen here rather than on its "own" client
-- because there is no such client -- and choosing it anywhere but the host
-- would be a second opinion about what the same NPC did.
function M:tryResolve()
  if not self.host then return end
  -- ------- and the host stops deciding the moment somebody else is
  --
  -- The single cut that makes a co-op battle mediated. Everything below rolls
  -- dice: `npcAction`, `resolveTurn`, and the `res` broadcast that three other
  -- clients apply as truth. A second set of those beside the intermediator's is
  -- not a fallback, it is the desync it looks like -- two fields diverging from
  -- the same turn, and both hubs would refuse the broadcast anyway.
  --
  -- Guarded here rather than at every caller because there are five of them
  -- (`commit`, `applyReplace`, `drainNet`'s `act`, `autoPickLate`, and its own
  -- recursion) and one of them missed is a host quietly refereeing beside the
  -- referee.
  if self.mediated then return end
  -- Shipped MEDIATED_COOP modes must not fall through to host-sim (BattleSim
  -- vs engine ItemEffects diverge on items/effects). Wait for battle_ready, or
  -- abort if mediation was refused at upload.
  if M.mediates(self.mode) then
    if self.medFailed then
      self:failMediation()
    end
    return
  end
  -- Nobody takes a turn while a slot is still empty. The player choosing has
  -- nothing on the field to act with, and resolving around them would spend
  -- the other three's moves on a field that is about to change.
  if self.sim:awaitingChoice() then return end
  local actions = {}
  for _, slot in ipairs(self.sim.slots) do
    if not self.sim:isDown(slot) then
      if slot.owner == nil then
        local npc = self.sim:npcAction(slot)
        if npc then actions[#actions + 1] = npc end
      elseif self.pending[slot.index] then
        actions[#actions + 1] = self.pending[slot.index]
      else
        return -- still waiting on a human
      end
    end
  end

  self.pending = {}
  -- Any consent ask the host was holding belongs to the turn that is now over,
  -- and goes with it: an answer that arrives after this finds no ask behind it
  -- and is refused (see `hostRunAnswer`), which is precisely what "unanswered
  -- at the deadline counts as no" means on the authoritative side.
  self.runAsks = nil
  -- ------- and the deadline stops here, because the turn has been taken
  --
  -- `turnOpened` used to be disarmed only by *firing*, so it ran straight on
  -- through the messages phase -- and a batch of narration is not free: every
  -- line holds the box for at least 1.6 seconds, and a four-slot turn produces
  -- a dozen of them. Deliberation plus narration crossed 60 seconds routinely,
  -- and `autoPickLate` then filed a turn for players who had not been offered
  -- one, with "took too long!" against their names.
  --
  -- An idle host made it near-certain rather than merely likely: it never
  -- leaves the messages phase on its own, so the clock it holds was the one
  -- clock nothing was going to stop.
  --
  -- Cleared at the moment this commits to resolving, beside `pending` and for
  -- the same reason -- both belong to the turn that is now over. `openTurn`
  -- re-arms it at the handover, which is where a turn becomes decidable *to a
  -- player* rather than merely computable. (`autoPickLate` guards the phase
  -- itself as well; the two halves close the window from both ends.)
  self.turnOpened = nil
  self.owed = nil
  self.turnCount = (self.turnCount or 0) + 1
  -- The four monsters as the screen currently has them, held before the turn
  -- resolves. A monster that faints and is replaced inside `resolveTurn` --
  -- which is every NPC replacement, since there is nobody to pause for -- is
  -- gone from its slot by the time any of this is drawn, and this is the only
  -- moment it can still be caught. See M:holdDisplay.
  self:holdDisplay()
  local events = self.sim:resolveTurn(actions) or {}
  -- Whoever the clock picked for is named first, ahead of the turn their
  -- absence produced -- so the reason arrives before the consequence, and it
  -- arrives on all four clients rather than only on the one holding the clock.
  -- Cleared here whether or not there were any: a note that outlived its turn
  -- would blame somebody on the *next* one.
  if self.lateNotes then
    for i = #self.lateNotes, 1, -1 do
      table.insert(events, 1, self.lateNotes[i])
    end
    self.lateNotes = nil
  end
  -- A new turn is owed a new set of answers, so the old ones go with the
  -- turn they belonged to -- the same moment `pending` was emptied above.
  self.acted = nil
  -- Numbered, and stamped with what the field looks like afterwards.
  --
  -- A replayer applies HP straight out of these events, so a single lost
  -- message used to leave it showing numbers that were never true, forever,
  -- with nothing to notice it by. The sequence catches a message that never
  -- arrived; the signature catches the subtler case where they all arrived and
  -- the two copies still disagree.
  self.seq = (self.seq or 0) + 1
  if self.net then
    self.net.send({ t = "res", seq = self.seq,
                    sig = self.sim:signature(), events = events })
  end
  self:playEvents(events)
end

-- Is this client applying somebody else's arithmetic rather than its own?
--
-- True for the three clients that are not the host, and true for **all four** on
-- the mediated path -- the host included, because a refereed turn was resolved
-- somewhere else and its `sim` never touched the numbers the events carry. The
-- branches in `playEvents` that ask are the ones that write sim truth
-- (`damage` applies HP, `status` writes or clears a condition, `send` swaps
-- a battler), and a host that skipped them because it "already did it" would
-- draw a field nobody ever changed: bars that never move, a chip that never
-- lifts, and a monster that faints on three screens out of four.
function M:replaying()
  return (not self.host) or self.mediated
end

-- Apply a turn's events -- the host to its own screen, everybody else to
-- theirs. One function for both, which is what makes a replay and a simulation
-- land on the same screen rather than merely a similar one.
function M:playEvents(events)
  -- The first resolved turn is what takes the trainer's picture off the field,
  -- on every client rather than only the one that resolved it.
  self.turnCount = self.turnCount or 0

  -- ------- which monster a queued row belongs to
  --
  -- Every display row is queued against the battler *object* it is about, not
  -- against the slot it stands in. A slot's battler is replaced outright on a
  -- send-out (see `M:shownBattlerAt` for the whole story), so a row that named
  -- only the slot would be spent on whoever walked on next -- which is exactly
  -- what a same-turn NPC replacement produces.
  --
  -- `showing` answers "who is on screen in this slot at this point in the
  -- batch": the display shadow to begin with, and then whatever each `send`
  -- swaps in as the walk passes it. Rows queued before that `send` therefore
  -- hold the outgoing monster and rows queued after it hold the new one.
  -- `queuing` is per call, and the shadow it falls back to only advances when
  -- a queued `swap` row is finally consumed -- so between the two there is a
  -- window where neither has caught up: two batches played before the queue
  -- drained. The host reaches it on every forced replacement (`applyReplace`
  -- plays a batch and `tryResolve` can resolve the next turn in the same
  -- frame), and a replayer reaches it whenever two `res` arrive in one poll.
  -- Falling back to the shadow there answered with the *departed* monster, so
  -- the new turn's drain and faint rows were spent on a monster that is no
  -- longer on the field: a bar that never moves, and the wrong sprite sunk.
  --
  -- So the queue is asked first. The newest `swap` still waiting for this slot
  -- is what the screen will be showing by the time these rows come up, which
  -- is the question every caller is really asking.
  local queuing = {}
  local function showing(index)
    local held = queuing[index]
    if held ~= nil then return held end
    for i = #self.messages, 1, -1 do
      local row = self.messages[i]
      if type(row) == "table" and row.swap == index then return row.battler end
    end
    return self:shownBattlerAt(index)
  end

  for _, event in ipairs(events or {}) do
    if event.kind == "msg" then
      -- Carried with the line rather than applied now: the spotlight has to
      -- move when the message is *shown*, not when the turn is received, or
      -- all four moves would light up the last actor at once.
      self.messages[#self.messages + 1] =
        { text = event.text, from = event.from }
    elseif event.kind == "anim" then
      -- Queued alongside the messages rather than played now, so it arrives in
      -- the order the turn produced it rather than all at once at the end.
      self.messages[#self.messages + 1] =
        { anim = event.anim, from = event.from, to = event.to,
          attackerIsPlayer = event.attackerIsPlayer, amount = event.amount,
          quiet = event.quiet }
    elseif event.kind == "vfx" then
      -- Queued rather than emitted here, so the effect keeps its place in the
      -- stream relative to the lines around it -- a batch arrives all at once,
      -- and an effect played at parse would be on screen several sentences
      -- before the one it belongs to.
      self.messages[#self.messages + 1] =
        { vfxrow = event.spec, slot = event.slot, from = event.from }
    elseif event.kind == "shakefx" then
      -- Red's follow-on shake behind a clip (Mediated.followShake), in its
      -- place in the stream: it plays, and holds, after the clip it follows.
      self.messages[#self.messages + 1] =
        { shakefx = event.fx, shakeWait = event.shakeWait }

    elseif event.kind == "status" then
      -- The referee's reading of a condition, applied the same way HP is:
      -- only when this copy is replaying somebody else's arithmetic. A
      -- `status` field inflicted it; none cleared it (wake, thaw, item).
      -- Confusion is a volatile on the battler (`confusedTurns`), never a
      -- standing token on `mon.status` -- a confused-only event must not
      -- wipe PSN, and CNF must not land on the save sheet.
      local slot = self.sim:slot(event.slot)
      -- A party member the referee named (`partyAt`, `medRows`): its own
      -- status byte, the battler's only through it -- the seat's battler
      -- holds its monster by reference, so the one standing follows.  Our
      -- seat writes the save that way in KEEPS_HELD_MODES; a fight between
      -- players fights copies (`sparOpts`) and writes nothing home.
      local member = event.partyAt and slot and slot.party and slot.party[event.partyAt] or nil
      if member and self:replaying() then
        local status = event.status
        if type(status) ~= "string" or status == "" then
          member.status = nil
          if self.gen3 then member.sleep = nil end
        else
          if self.mediated and event.slot == self.mine and not self.gen3 then
            status = Mediated.partyStatus12(status, Gen.generation(self.game))
          end
          member.status = status
        end
        -- ...and the standing one's battler, should it hold a copy.
        local standing = slot.battler and slot.battler.mon
        if type(standing) == "table" and standing ~= member and slot.active == event.partyAt then
          standing.status = member.status
        end
      elseif slot and slot.battler and self:replaying() then
        if event.confused ~= nil then
          if event.confused == 1 then
            slot.battler.confusedTurns = slot.battler.confusedTurns or 2
          else
            slot.battler.confusedTurns = nil
          end
        end
        if slot.battler.mon then
          local status = event.status
          if type(status) ~= "string" or status == "" then
            if event.confused == nil then
              slot.battler.mon.status = nil
            end
          else
            -- Our own seat's monster is the save's (co-op fights the live
            -- party): on Red / Gold its status byte can only hold PSN for a
            -- TOXIC (Mediated.partyStatus12) -- the cart's own HUD reads the
            -- same PSN bit.  Every other seat keeps the referee's token.
            if self.mediated and event.slot == self.mine and not self.gen3 then
              status = Mediated.partyStatus12(status, Gen.generation(self.game))
            end
            slot.battler.mon.status = status
          end
        end
      end

    elseif event.kind == "damage" and event.partyAt then
      if self:replaying() then self:healBenched(event.slot, event.partyAt, event.hp) end
    elseif event.kind == "damage" then
      -- The replayers are told the resulting HP rather than the amount, so a
      -- dropped or reordered event cannot leave a bar drifting away from the
      -- host's.
      local slot = self.sim:slot(event.slot)
      if slot and slot.battler and self:replaying() then
        slot.battler.mon.hp = event.hp
      end
      -- The number above is the truth and it lands now. The *bar* is a queued
      -- row like any other, so it falls when its turn in the queue comes round
      -- rather than the moment the turn was received -- otherwise all four
      -- bars drop at once while the lines that explain them are still being
      -- read, which is the one thing the engine's 1v1 never does.
      --
      -- Queued on the host too. Its sim applied the HP during `resolveTurn`,
      -- long before any of this is shown, so the host needs the wait more than
      -- the replayers do, not less.
      --
      -- Queued for *every* damage event rather than only the ones with no
      -- drain row beside them: residual damage and a used item produce no
      -- drain row at all, and a row that asks a bar for where it already is
      -- costs a frame and does nothing.
      local shownAt = showing(event.slot)
      if shownAt and not self:skipHealShapedDrain(shownAt, event.hp) then
        self.messages[#self.messages + 1] =
          -- `status` on a damage event means a residual dealt it -- a burn, a
          -- poison tick. Carried through because beat 3's impact burst borrows
          -- the attacking move's palette and a residual has no attacking move.
          -- The `drain` branch below never sets it: those rows are strikes.
          { drain = shownAt, slot = event.slot, to = event.hp,
            residual = (event.status ~= nil) or nil }
      end
    elseif event.kind == "drain" then
      -- One per strike, placed by the field in the engine's own queue order --
      -- after the hit animation, before the effectiveness line. It carries how
      -- far the bar may fall on *this* strike, which is what stops a multi-hit
      -- move draining straight to the post-last-hit HP and leaving the later
      -- strikes with nothing to animate.
      --
      -- No HP is applied here. Sim truth arrives only on `damage`, so a drain
      -- row that went missing costs an animation and never a number.
      local shownAt = showing(event.slot)
      if shownAt and not self:skipHealShapedDrain(shownAt, event.to) then
        self.messages[#self.messages + 1] =
          { drain = shownAt, slot = event.slot, to = event.to }
      end
    elseif event.kind == "faint" then
      -- ------- "this one is down", as a *drawing* fact, handed to the queue
      --
      -- `CoopField.onFaint` marks the battler the instant the move lands, and
      -- on the host that is inside `resolveTurn` -- before one frame of the
      -- turn has been shown. Drawing straight off that flag made the beaten
      -- monster vanish a second before the sink that exists to show it
      -- falling, and only on the host, so the four clients disagreed about
      -- what they had just watched.
      --
      -- Display hide uses `displayFainted` (set only when the faint row runs),
      -- not CoopField's early `fainted` -- that adapter flag stays for the
      -- effect registry's "do not faint twice" guard. Cleared here so a stale
      -- display flag cannot survive a re-queue. Nothing about the *rules*
      -- changes: `sim:isDown` is still what every rule reads.
      --
      -- The sink is queued rather than played: the monster stands on the field
      -- until the row that fells it comes up, and the "fainted!" line is
      -- printed over the top of it -- the engine's own order, which emits the
      -- slide and the cry before the text (BattleState:enemyMonFainted).
      --
      -- A knockout is also what an EXP.ALL's *second* pass belongs to, rather
      -- than the awards that follow it: the referee sends one `exp` per paid
      -- participant now, and the engine spreads the other half once per faint
      -- (BattleState:3877-3890, outside its participant loop). Armed here and
      -- spent by the first award that follows -- see `gainExp`.
      --
      -- **A knockout on the other side only.** Nothing owes this client exp
      -- for its own monster going down, and arming on one would let the next
      -- award -- a partner's foe knockout two turns later, or the same turn's
      -- trade -- spend a credit no foe faint created, banking the EXP.ALL half
      -- a second time for a single knockout. src/MediatedBattle.lua gates its
      -- twin of this flag the same way (`sideOfSlot(msg.slot) ~= mySide`);
      -- `foeSide` is this screen's spelling of that test, and it answers false
      -- when the sides cannot be read, which leaves the flag at whatever it
      -- was -- `nil` (unmetered) for a harness that narrates no faint at all.
      if self:foeSide(event.slot) then self.expAllCredit = true end
      -- **And the number, not only the picture.** A faint used to be handled
      -- here as a drawing fact alone -- the sink was queued and no HP was
      -- written -- on the reasoning that `damage` is the only event that
      -- carries truth. That holds right up until the hp=0 `damage` is the
      -- event that goes missing, which is precisely the lossy case `medGaps`
      -- exists to count: the monster then sinks off the field with its local
      -- copy still holding pre-KO HP, and every rule that reads HP -- and
      -- `snapDisplay`, which re-derives the display flag from `sim:isDown` --
      -- goes on believing it is alive. The reported symptom was a knocked-out
      -- POKeMON standing back up on the next turn boundary with the bar it had
      -- before the killing blow.
      --
      -- So the referee's faint is authoritative about HP as well: nothing can
      -- be down and above zero. Written onto the battler's `mon`, which is the
      -- party entry itself -- `BattleState.makeBattler` keeps the monster by
      -- reference (src/battle/BattleState.lua:483) -- so `hasReserve`,
      -- `isDown` and both of round 7's `hp <= 0` send-out refusals all read the
      -- corrected number afterwards. `src/MediatedBattle.lua:1899-1900` is the
      -- same line on the sibling screen.
      --
      -- Guarded by `replaying()` for the reason every other truth-writing
      -- branch here is: a host that simulated this turn itself already applied
      -- the knockout, and its own `sim` is where the event came from.
      local fell = self.sim:slot(event.slot)
      local down = fell and fell.battler
      if down and down.mon and self:replaying() then down.mon.hp = 0 end
      local shownAt = showing(event.slot)
      if shownAt then
        shownAt.displayFainted = nil
        self.messages[#self.messages + 1] =
          { faintfx = shownAt, slot = event.slot }
      end
    elseif event.kind == "choose" then
      -- Only its owner is asked; the other three watch an empty slot until it
      -- is filled.
      -- Marked on every client, not only the one being asked: a paused field
      -- is a fact about the battle, and the other three have to know it to say
      -- who they are waiting for rather than showing an empty box.
      local waiting = self.sim:slot(event.slot)
      if waiting then waiting.awaiting = true end
      if self.ownSlots and self:isMine(event.slot) then
        -- A solo double may owe two: each is queued, and asked in battler
        -- order (pret HandleFaintedMonActions).
        self:queueReplace(event.slot)
      elseif event.slot == self.mine then
        self.replacing = true
        self.switchIndex = 1
      elseif self.soloDouble and waiting and waiting.owner == nil then
        -- A solo double's computer seat -- a trainer's, the partner's -- picks
        -- in silence: the cart's controller chooses and the send-out line is
        -- the first word of it (pret OpponentHandleChoosePokemon,
        -- PlayerPartnerHandleChoosePokemon print nothing).  The wait line is
        -- co-op's, for a person on the other end.
      else
        self:say((event.trainer or "They") .. " is choosing\nwho to send out...")
      end
    elseif event.kind == "exp" then
      self:gainExp(event)
    elseif event.kind == "held2" then
      -- Gold's `held`, where the stream put it (medRows).
      self:applyHeld2(event.msg, event.slot)
    elseif event.kind == "amulet2" then
      -- ...and its AMULET COIN check at our own send-out (medRows).
      self:noteAmulet2(event.msg, event.slot)
    elseif event.kind == "exp3" then
      self:gainExp3(event)
    elseif event.kind == "state3" then
      -- Gen 3 field state (weather, a Substitute doll, a Castform form), in
      -- the stream's order: applied when its row plays, so the sky changes
      -- under the line that says so rather than at parse.
      self.messages[#self.messages + 1] = {
        act = function(battle) battle:applyState3(event) end,
      }
    elseif event.kind == "obey3" then
      -- A mon that would not obey (medRows3): the cart's line for the outcome,
      -- naming the battler on that seat at this point in the batch, in the
      -- player's own text pack -- and only for our side, which is the only
      -- side the cart ever asks (pret IsMonDisobedient).  Anything else, or a
      -- build with no text pack, says the referee's own sentence instead, so
      -- the outcome is read exactly once either way.
      local who = showing(event.slot)
      local line = nil
      if not self:foeSide(event.slot) then
        line = Mediated.obeyText3(event.token, who and who.name)
      end
      line = line or event.fallback
      if type(line) == "string" and line ~= "" then
        self.messages[#self.messages + 1] = { text = line }
      end
    elseif event.kind == "palace3" then
      -- A Battle Palace line (medRows3): the cart's, naming the battler on
      -- that seat at this point in the batch -- either side's, the cart says
      -- both -- else the referee's own sentence, so it is read exactly once.
      local who = showing(event.slot)
      local line = nil
      if type(Mediated.palaceText3) == "function" then
        line = Mediated.palaceText3(event.token, event.amount, who and who.name,
          not self:foeSide(event.slot))
      end
      line = line or event.fallback
      if type(line) == "string" and line ~= "" then
        self.messages[#self.messages + 1] = { text = line }
      end
    elseif event.kind == "learn" then
      self:learnMove(event)
    elseif event.kind == "send" then
      local slot = self.sim:slot(event.slot)
      -- Gen 3: which of our monsters took the field, for the AMULET COIN's
      -- doubled prize (the cart doubles it when a holder switches in).
      if self.gen3 and self:isMine(event.slot) and event.index then
        self.fielded3 = self.fielded3 or {}
        self.fielded3[event.index] = true
      elseif self.gen3 and event.index and self:foeSide(event.slot) then
        -- ...and on the foe's side, which FireRed / LeafGreen count too
        -- (M:amuletCoin3).
        self:noteFoeAmulet3(slot, event.index)
      end
      -- Who was standing there, taken before the swap lands: the rows already
      -- queued for this slot are about that monster and nothing else.
      local leaving = showing(event.slot)
      -- Sim truth, applied *now* rather than in the queue: a replayer's
      -- signature has to match the host's the moment the event is applied.
      --
      -- ...unless the row names a monster this screen has at 0 HP. No referee
      -- fields a fainted monster, so such a row is a resolution that went wrong
      -- upstream (a name that matched two of one species, a `mon` stamp counted
      -- in a shifted party) -- and fielding it anyway is what put a knocked-out
      -- POKeMON back on the field standing. The seat is left empty instead: one
      -- monster missing until the next send is a smaller lie than a dead one
      -- fighting, and the signature it protects is already broken by the time
      -- this can fire. CoopSim.sendOut refuses the same thing from the inside;
      -- this is the outer layer, and it is the one that can still name the row.
      local coming = slot and event.index and (slot.party or {})[event.index]
      if slot and self:replaying() then
        if coming and (coming.hp or 0) <= 0 then
          mod.log:warn("a refereed send-out named a fainted POKeMON (seat %s, "
            .. "party slot %s), so the seat was left empty rather than putting "
            .. "it back on the field; report this with the trainer fought if "
            .. "the field stays a POKeMON short",
            tostring(event.slot), tostring(event.index))
        else
          self.sim:sendOut(slot, event.index)
        end
        -- Walk-in confusion is a fact about the occupant, like send.status.
        -- Host-sim already has confusedTurns on the battler it built.
        if slot.battler then
          if event.confused == 1 then
            slot.battler.confusedTurns = slot.battler.confusedTurns or 2
          else
            slot.battler.confusedTurns = nil
          end
        end
      end
      -- ...and the *display* follows at its own pace. The outgoing monster is
      -- held in the shadow so it keeps being drawn -- and keeps draining and
      -- sinking -- while its rows play, and the new one is queued behind them
      -- as a swap row. Without this an NPC's monster that fell and was
      -- replaced inside the same resolved turn simply blinked out of
      -- existence: the replacement was on the field before the bar it emptied
      -- had moved a pixel.
      if slot then
        local shadow = self:displayShadow()
        shadow[event.slot] = leaving
        queuing[event.slot] = slot.battler
        -- ...with the throw that puts it there in front of it, so the arrival
        -- reads as somebody sending a monster out rather than one appearing.
        -- Queued between the departing monster's rows and the swap: everything
        -- owed to the one that left has played by the time the ball leaves the
        -- trainer's hand. See `queueSendBall` for the seats that get one.
        self:queueSendBall(event.slot)
        -- ...and on the GBA double page, the trainer standing there leaving
        -- as its first monsters come (`queueSlideOut3`).
        self:queueSlideOut3(event.slot)
        self.messages[#self.messages + 1] =
          { swap = event.slot, battler = slot.battler }
      end
      -- The question has been answered -- and it may not have been answered by
      -- the player who was asked. When the clock runs out the host picks the
      -- next living reserve and sends this event like any other, so the picker
      -- has to close on the *event* rather than only on the button that
      -- normally causes it. Without this the slow player was left sitting in a
      -- bench list for a slot that was already filled, unable to take their
      -- next turn, and their eventual pick was dropped as a stale duplicate.
      if self.ownSlots then
        if self:isMine(event.slot) then self:dropReplace(event.slot) end
      elseif event.slot == self.mine and self.replacing then
        self.replacing = nil
        self.switchIndex = 1
      end
    elseif event.kind == "over" then
      self.result = self:resultFor(event.winner)
      -- Fanfare rides the message queue as an `act`, the way BattleState
      -- actNext(playVictoryMusic) does -- after this batch's drains and faint
      -- sinks already appended above, and ahead of the parting text below.
      -- Inline play here started the jingle under Gust's still-living bar.
      -- None for a refereed escape (`escaped`, onBattleOutcome): the carts
      -- play it from the knockout alone (MediatedBattle `finish`), except a
      -- Gen 3 link/PvP concession, whose winner still gets the fanfare there.
      if not event.escaped then
        self.messages[#self.messages + 1] = {
          act = function(battle) battle:playVictoryMusic() end,
        }
      end
      -- Why the rating did not move, said once.
      --
      -- Winning a 2-on-2 against a trainer pays everything a trainer battle
      -- pays -- exp, badges, prize money -- and no ranked points, because
      -- there is no opponent rating to be measured against. A player who is
      -- never told simply sees a number that did not change and concludes the
      -- ranking is broken. Said on a win only, because that is the moment they
      -- would look, and only once per session: a rule explained is a courtesy
      -- and a rule repeated after every fight is a nag.
      -- Once per save rather than once per process: `saidUnranked` is reset
      -- when a save is loaded (see Client), because a player who loads a
      -- different game is exactly the one who has not been told yet.
      -- Never in a solo double: nobody was ranked against anybody, and the
      -- cart's own after-words follow (src/SoloBattle.lua).
      if self.result == "win" and not self.ranksPoints and not M.saidUnranked
         and not self.soloDouble then
        M.saidUnranked = true
        self:say("No points for a\n2-on-2 vs an NPC.")
        self:say("Battle players to\nclimb the ranks!")
      end
      -- What the trainer says on the way down. Printed here rather than left
      -- to the battle we displaced: that battle never runs its own end, so its
      -- text would never be said at all.
      if self.result == "win" and self.endBattleText then
        for page in (tostring(self.endBattleText) .. "\f"):gmatch("(.-)\f") do
          if page ~= "" then self:say(page) end
        end
      end
    end
  end
  -- ------- and every open menu closes here, on the events rather than a button
  --
  -- This is the replayer's half of the auto-pick. When the host's deadline
  -- fires it files an action for whoever was still deciding, and the turn comes
  -- back as an ordinary `res` -- so the client that was idle is sitting in a
  -- move list, or a target picker, for a turn that has already been taken.
  -- Setting the phase is what closes it (every picker is drawn and driven off
  -- `self.phase`), and it is set here for *every* batch, which is the same
  -- discipline the `send` branch above closes the bench picker with.
  --
  -- `replacing` is deliberately not touched: it outranks the phase, and the
  -- `send` branch is what clears it, on the event that answers it.
  self.phase = "messages"
  self.after = self.result and "over" or "choose"
  -- A BATON PASS successor being picked belongs to the turn this batch closed.
  self.passAction = nil
  -- ...and any run consent still standing comes down with the same batch, on
  -- both ends of it. A turn that has been decided is a turn whose ask can no
  -- longer be answered: the asker's wait and the partner's prompt both belong
  -- to it, and this is the one event every client reaches. It is also what
  -- makes the deadline's answer to an unanswered ask "no" without a rule of its
  -- own -- the auto-picked turn arrives here like any other.
  self.runAsk = nil
  -- ...and the host's *record* of the asks dies in the same breath as the
  -- prompts they put on screen. Clearing it in `tryResolve` alone was not
  -- enough: a batch that plays without resolving a turn -- `applyReplace`'s
  -- forced send-out is one -- took every prompt down and left the record
  -- standing, which is exactly the state `hostRunAnswer`'s check exists to make
  -- unreachable: an ask no client is displaying, that a forged yes could still
  -- be accepted against.
  if self.host then self.runAsks = nil end
  -- A solo double's next turn starts at mon 1 again, nothing filed -- unless
  -- this batch is a replacement still being answered, whose picker owns
  -- `mine` until the last owing seat has picked.  Ahead of the cursors below,
  -- which are the seat's that `mine` names.
  if self.ownSlots and not self.replacing then self:resetChooser() end
  -- Red and Gold: every turn starts on FIGHT.
  --
  -- The cursor used to keep whatever row was picked last, and that is a trap:
  -- land it on ITEM, empty the bag, and the menu opens an empty list, bounces
  -- straight back and opens it again -- a visible flicker and a turn that
  -- never resolves, because nothing was ever committed. Starting on the one
  -- command that can always be actioned makes that unreachable.
  --
  -- The move and target cursors go back with it, for the same reason and for
  -- one more: a client whose picker was closed by an auto-picked turn would
  -- otherwise re-open next turn still pointing at half of a decision that was
  -- taken out of its hands.
  --
  -- Gen 3 opens where the seat left it instead -- the carts keep the action
  -- and move cursors per battler between turns (`restoreCursors3` has the
  -- rule) -- and neither trap comes back with it:
  --
  --   * the empty bag no longer bounces.  The flicker was the one-frame line
  --     (MSG_MIN_DWELL and the dwell in `update` have why); BAG with nothing
  --     usable now says so, is read, and hands the action menu back on BAG,
  --     where the cart leaves it too (pret opens the bag regardless and comes
  --     back with no item to STATE_BEFORE_ACTION_CHOSEN, pokeemerald
  --     battle_main.c:4407, under the same gActionSelectionCursor).  Input is
  --     edge-triggered and the handover takes a frame of its own, so nothing
  --     presses A on it again: the menu sits on BAG until the player moves,
  --     and every other command still answers the turn.
  --   * no half decision survives.  What is kept is two rows -- where the
  --     action menu and the move list open -- never a phase: this batch has
  --     closed every picker above, the aim goes back to its first row here,
  --     and a seat's menu opens clean (`openSeatMenu`).  A seat the referee
  --     or a clock answered keeps its rows, as the cart's do: pret never asks
  --     a battler whose action is forced (a recharge, a rampage), so nothing
  --     writes its cursors that turn.
  self:freshTurnCursors()
end

function M:resultFor(winner)
  if winner == "draw" then return "draw" end
  local slot = self:mySlot()
  if slot and slot.side == winner then return "win" end
  return "loss"
end

-- ------- the bar falling, and the monster after it
--
-- Two blocking states, both of them the engine's own, both of them living
-- entirely on the display side: `mon.hp` is the sim's and is applied where it
-- always was, and `battler.shownHP` is the number the bar is drawn from. The
-- gap between the two *is* the animation.
--
-- Neither is skippable. The engine reads a button only for a text page that
-- has finished printing -- a draining bar and a sinking monster are held by
-- the queue itself -- so there is deliberately no input here to find.

-- The fall, in frames and pixels per frame: pokered's AnimationSlideMonDown,
-- which the engine's own battle screen counts down the same way.
local FAINT_FRAMES = 30
local FAINT_STEP = 2

-- A queued drain row comes up: start it, or answer it on the spot.
--
-- `makeBattler` seeds `shownHP` from the mon's HP, so it is there for every
-- battler this screen ever draws. A missing one is a battler built by
-- something that did not, and the safe answer is the true number rather than
-- an invented descent from one -- `mon.hp` has already moved by the time this
-- runs, so there is nothing left to work the starting point back out of.
--
-- The row carries the battler itself rather than a slot to look one up in, so
-- a bar that was queued for the monster that has since left still falls on
-- that monster -- see `M:shownBattlerAt`.
-- `to` is clamped, and that is a wire rule rather than a tidiness one. It
-- arrives inside a `res` from the host, `stepDrain` stops on exact equality,
-- and a drain is deliberately unskippable -- so a NaN, an infinity or a plain
-- 1e9 is a stop condition that never comes true and a message queue that never
-- moves again, for one client, from one corrupt or forged number. Held to what
-- a bar can actually show: nothing below empty, nothing above this monster's
-- maximum. NaN is refused outright, because it compares false against every
-- bound there is.
function M:startDrain(row)
  local battler = row.drain
  local to = tonumber(row.to)
  if not (type(battler) == "table" and battler.mon and to) then return false end
  if to ~= to then return false end
  local max = tonumber(battler.mon.maxHp)
    or tonumber(battler.mon.stats and battler.mon.stats.hp) or 0
  to = math.max(0, math.min(max, to))
  if battler.shownHP == nil then
    battler.shownHP = to
    return false
  end
  if battler.shownHP == to then return false end
  -- Faint already queued / display-fainted: never animate a heal-shaped climb
  -- (multi-attacker KO race left a drain with to > shownHP).
  if self:skipHealShapedDrain(battler, to) then return false end
  -- The budget is the second half of the same guard, and it covers what a
  -- clamp cannot: the bar moves by a *rate*, so a step small enough to lose
  -- its last fraction to floating point would never reach `to` exactly. 96
  -- frames is the whole descent (see the rate below); the slack is there so an
  -- ordinary drain never meets this at all, and one that does is snapped to
  -- where it was going rather than left holding the queue.
  --
  -- The hit reads on the arena before the bar answers it: the defender flashes
  -- white, the field takes a nudge, and the drain starts a beat later with
  -- this same row (`splitHitBeat` puts it back at the head of the queue).
  -- Emitted from the row rather than when the `damage` event arrived because a
  -- resolved turn arrives as one batch -- all four seats would jolt in the
  -- same frame, ahead of any text. A climb (a heal, a drain move's restore)
  -- gets neither the fx nor the beat: nothing was struck.
  if battler.shownHP > to and self:splitHitBeat(row) then return false end
  self.hitSlot = row.slot
  self.draining = { battler = battler, slot = row.slot, to = to, frames = 120 }
  return true
end

-- A drain that would climb the bar after this mon is already owed a faint.
-- Truth HP stays instant; only the display climb is refused.
function M:skipHealShapedDrain(battler, to)
  if type(battler) ~= "table" then return true end
  local shown = battler.shownHP
  to = tonumber(to)
  if shown == nil or to == nil or to ~= to then return false end
  if to <= shown then return false end
  if battler.displayFainted then return true end
  if self.faintFx and self.faintFx.battler == battler then return true end
  for _, row in ipairs(self.messages or {}) do
    if type(row) == "table" and row.faintfx == battler then return true end
  end
  return false
end

-- One frame of it. `maxHP / 96` per frame is the engine's rate, and it is a
-- rate rather than a duration for a reason: the bar is 48 pixels and moves one
-- pixel every two frames whatever the monster's HP, so a 20 HP magikarp and a
-- 300 HP snorlax take the same second and a half to empty.
function M:stepDrain()
  local at = self.draining
  local battler = at.battler
  if not (battler and battler.mon) then
    self.draining = nil
    return
  end
  -- Out of frames: the bar has had longer than a full descent and still has
  -- not landed on `to`, so it is put there. A drain has no button to escape it
  -- by, so the only other end to this is a queue that never moves again.
  at.frames = (at.frames or 120) - 1
  if at.frames <= 0 then
    battler.shownHP = at.to
    self.draining = nil
    return
  end
  local shown = battler.shownHP or at.to
  local max = tonumber(battler.mon.maxHp)
    or (battler.mon.stats and battler.mon.stats.hp) or 1
  local step = math.max(1, max) / 96
  if shown > at.to then
    shown = math.max(at.to, shown - step)
  else
    shown = math.min(at.to, shown + step)
  end
  battler.shownHP = shown
  if shown == at.to then self.draining = nil end
end

-- ------- the exp strip filling, which is the third display clock
--
-- Same shape as the drain above and for the same reason: `Experience.apply`
-- runs the instant the `exp` event is received and moves `mon.exp` and
-- `mon.level` in one step, so the number the plate is drawn from has to be a
-- separate clock that trails it. `battler.shownExpFrac` is the strip's fill
-- (0..1, or nil for "no strip") and `battler.shownLevel` is the number the
-- level pill prints; the gap between those two and the mon's own truth *is*
-- the animation, exactly as `shownHP` is for the bar.
--
-- Classic 160×144 now draws the same clocks on the focused-ally HUD (a 1px
-- bar). A benched award still has nowhere to crawl. The text flow is
-- unchanged -- the strip answers the "gained N EXP" line, it does not
-- replace it.

-- A whole bar in about 1.2 seconds, counted in frames because this screen's
-- update runs on the engine's fixed 60Hz step (the drain counts the same way).
-- Linear rather than the cart's accelerating three-frames-a-pixel crawl
-- (AnimateExpBar): the strip here is a fraction rather than 64 discrete
-- pixels, so there are no pixel steps to lengthen, and a constant rate reads
-- as the same deliberate crawl.
local EXP_FILL_FRAMES = 72
local EXP_FILL_STEP = 1 / EXP_FILL_FRAMES

-- Seed the two display clocks off the monster's own truth.
--
-- Lazy rather than at build time, because the battlers are built in CoopSim
-- (and, on a real boot, by the engine's `BattleState.makeBattler`) and neither
-- knows this screen has plates. Idempotent: it only ever fills a nil, so a
-- clock mid-fill is never yanked back to truth by a draw.
--
-- A seeded-nil `shownExpFrac` is not a failure to seed -- it is the honest
-- "this monster has no fraction to show" (a partner's packed mon carries no
-- exp), and it is re-asked every call precisely so a monster that gains one
-- later picks it up.
function M:seedExpClock(battler)
  if type(battler) ~= "table" or type(battler.mon) ~= "table" then return end
  if battler.shownLevel == nil then
    battler.shownLevel = tonumber(battler.mon.level) or 1
  end
  if battler.shownExpFrac == nil then
    battler.shownExpFrac = expFraction(self.game, battler.mon)
  end
end

-- A queued exp-fill row comes up. Answered on the spot (returning false) when
-- there is nothing to crawl, so the queue never stalls on one.
--
-- The row carries the battler rather than a slot, like the drain row does, so
-- a fill still lands on the monster it was queued for even if the field has
-- moved on.
--
-- **Both ends are read here, not at queue time, and each for its own reason.**
--
-- The *target* comes off `battler.mon` now because the mon is still being
-- written to after the row is queued: with an EXP.ALL held, `gainExp` runs a
-- second `Experience.apply` pass over the whole party -- and the fighter is in
-- that party, so a target frozen before that pass is short by whatever the
-- second half added (two levels' worth, in the case that found this). Reading
-- it at row-start means every apply pass has already landed, so the strip and
-- the pill agree with the "grew to level N!" lines printed beside them.
--
-- The *start* is the live display clock (`shownExpFrac`/`shownLevel`), because
-- that is where the strip visibly is. Two awards in one batch both capture
-- their `from*` before either has played, so honouring the second row's
-- capture would drag the strip back down to where the first one started.
-- `row.from*` remains as the fallback for a clock that is still nil -- the
-- capture `gainExp` takes before `Experience.apply` mutates the mon, which is
-- the one thing that genuinely cannot be worked back out later.
function M:startExpFill(row)
  local battler = row.expfill
  if type(battler) ~= "table" or type(battler.mon) ~= "table" then
    return false
  end
  local function level(value, fallback)
    local got = tonumber(value)
    if not got or got ~= got then return fallback end
    return math.max(1, math.floor(got))
  end
  local function frac(value)
    local got = tonumber(value)
    -- NaN refused rather than clamped: `stepExpFill` stops on `>=` against a
    -- target, and a NaN target is a stop condition that never comes true.
    if not got or got ~= got then return nil end
    return math.max(0, math.min(1, got))
  end
  local toLevel = level(battler.mon.level, 1)
  local toFrac = frac(expFraction(self.game, battler.mon)) or 0
  local from = frac(battler.shownExpFrac)
  if from == nil then from = frac(row.fromFrac) end
  -- No fraction to start from means this monster draws no strip at all, so
  -- there is nothing to fill. The pill is still put where the level is: it is
  -- printed from `shownLevel` and would otherwise sit a level behind forever.
  if from == nil then
    battler.shownLevel = toLevel
    return false
  end
  local fromLevel = math.min(
    level(battler.shownLevel, level(row.fromLevel, toLevel)), toLevel)
  battler.shownExpFrac = from
  battler.shownLevel = fromLevel
  -- Nothing crossed and nothing added (a rounding-sized gain, or an award
  -- that priced to zero): put the strip where it belongs and let the queue
  -- move on rather than holding it for a crawl nobody can see.
  if fromLevel == toLevel and toFrac <= from then
    battler.shownExpFrac = toFrac
    return false
  end
  -- The budget, and it is the same guarantee the drain's is: a fill is
  -- deliberately unskippable, so the only other end to a target it somehow
  -- cannot reach is a message queue that never moves again. One whole bar per
  -- level to cross plus two bars of slack, after which it is snapped to where
  -- it was going.
  self.expFilling = {
    battler = battler,
    slot = row.slot,
    toLevel = toLevel,
    toFrac = toFrac,
    frames = EXP_FILL_FRAMES * (2 + (toLevel - fromLevel)),
  }
  return true
end

-- One frame of it.
--
-- A level crossing is the cart's own (AnimateExpBar, engine/battle/core.asm):
-- the segment fills to full, the level the HUD prints ticks up, and the strip
-- restarts at empty -- which is why the pill changes as the bar tops out and
-- not a message later. Two levels in one award is that twice.
function M:stepExpFill()
  local at = self.expFilling
  local battler = at.battler
  if not (battler and battler.mon) then
    self.expFilling = nil
    return
  end
  at.frames = (at.frames or 0) - 1
  if at.frames <= 0 then
    battler.shownExpFrac = at.toFrac
    battler.shownLevel = at.toLevel
    self.expFilling = nil
    return
  end
  local shownLevel = tonumber(battler.shownLevel) or at.toLevel
  -- Every level still to cross fills the whole strip; the last one stops
  -- wherever the award actually left the monster.
  local target = (shownLevel < at.toLevel) and 1 or at.toFrac
  local shown = math.min(target, (tonumber(battler.shownExpFrac) or 0)
    + EXP_FILL_STEP)
  battler.shownExpFrac = shown
  if shown < target then return end
  if shownLevel < at.toLevel then
    battler.shownLevel = shownLevel + 1
    battler.shownExpFrac = 0
    return
  end
  self.expFilling = nil
end

-- Mid-battle evolution movie. Timing and apply live in EvolveFx; this is the
-- queue hold, the seat FX, and the line the box keeps up while they run.
-- Gen 1 / Gen 2 local only: the save and this client's pic update; the hub
-- keeps the uploaded pre-evo sheet. Gen 3 publishes the evolved sheet to the
-- referee (PROTOCOL 32) and its `evolve` event updates every client's copy.
function M:evolveSlot(mon)
  if not (self.sim and mon) then return nil end
  for _, slot in ipairs(self.sim.slots or {}) do
    local battler = slot.battler
    if battler and battler.mon == mon then return slot.index end
  end
  return nil
end

function M:startEvolve(row)
  local movie = EvolveFx.begin(row)
  if not movie then return false end
  self.evolving = movie
  self.shown = EvolveFx.evolvingLine(movie)
  self.msgClock = 0
  local eng = engine
  EvolveFx.playMusic(self.game, eng and eng.Music)
  movie.oldSprite = nil
  movie.newSprite = nil
  local index = self:evolveSlot(movie.mon)
  movie.slot = index
  movie.center = index == nil
  if index then
    local slot = self.sim and self.sim:slot(index)
    local battler = slot and slot.battler
    movie.oldSprite = battler and battler.sprite
    self:emitFx("evolve", index, nil, { duration = EvolveFx.MOVIE_SECONDS })
    self:emitVfx({ style = "sparkle", palette = "FAIRY", delivery = "burst" },
      index)
    self:emitVfx({ style = "shine", palette = "NORMAL", delivery = "burst" },
      index)
  end
  return true
end

function M:stepEvolve()
  local movie = self.evolving
  if type(movie) ~= "table" then
    self.evolving = nil
    return
  end
  local input = self.game and self.game.input
  local pressedB = input and input:wasPressed("b")
  EvolveFx.advance(movie, nil, pressedB)
  if not movie.done then return end
  self.evolving = nil
  local line
  if movie.canceled then
    EvolveFx.markResolved(self, movie.mon)
    line = EvolveFx.stoppedLine(movie)
  else
    local applied = EvolveFx.applyTo(self.game, movie, self)
    if applied then
      EvolveFx.markResolved(self, applied)
      self:refreshAfterEvolve(applied)
      EvolveFx.playCry(self.game, engine and engine.Sound, movie.into)
      for _, moveId in ipairs(EvolveFx.learnMoveIds(self.game, applied)) do
        self:teach(applied, movie.name, moveId)
      end
      line = EvolveFx.evolvedLine(movie, self.game)
    else
      -- Apply failed: leave leveledUp so the after-battle fallback still owes
      -- this mon. The stopped line is honest -- the species did not change.
      line = EvolveFx.stoppedLine(movie)
    end
  end
  if self.song3 then
    -- A solo double's own theme comes back, not the mode's (`playBattleTheme3`).
    self:playBattleTheme3()
  else
    EvolveFx.restoreBattleMusic(self.game, {
      Music = engine and engine.Music,
      kind = self:musicKind(),
      mode = self.mode,
      trainer = self.trainer,
      oppClass = self.oppClass,
      partyIndex = self.partyIndex,
    })
  end
  self.shown = line
  self.msgClock = 0
end

function M:refreshAfterEvolve(mon)
  if not mon then return end
  self.list3Memo = nil
  local gen3 = self.gen3 or Gen.generation(self.game) == 3
  local fields = nil
  if gen3 then
    local ok, got = pcall(Sheet3.evolveFields, mon)
    if ok then fields = got end
  end
  if self.sim then
    for _, slot in ipairs(self.sim.slots or {}) do
      local battler = slot.battler
      if battler and battler.mon == mon then
        slot._bfFront = nil
        slot._bfFrontSpecies = nil
        -- Gen 3: the plate's name follows a nickname-less species, the pic
        -- (back for our side, front for a partner or foe) and the FIGHT rows
        -- follow the evolved mon.
        if gen3 then
          self:updateEvolvedBattler3(slot, mon)
        end
        local newMax = tonumber(mon.stats and mon.stats.hp) or tonumber(mon.maxHp)
        if newMax and newMax == newMax and newMax > 0 then
          newMax = math.floor(newMax)
          mon.maxHp = newMax
          battler.mon.maxHp = newMax
          local hp = tonumber(mon.hp)
          if hp then
            hp = math.max(1, math.min(newMax, math.floor(hp)))
            mon.hp = hp
          end
        end
      end
    end
  end
  if gen3 and fields then
    local index = nil
    if self.sim and type(self.sim.slot) == "function" then
      local okIndex, found = pcall(self.sheetIndexFor, self, mon)
      if okIndex then index = found end
    end
    if index and self.medMine and self.medMine[index] then
      fields.maxHp = tonumber(mon.maxHp) or fields.maxHp
      if mon.level ~= nil then fields.level = mon.level end
      Mediated.applyEvolveFields3(self.medMine[index], fields)
      if fields.maxHp then self.medMine[index].maxHp = fields.maxHp end
      if tonumber(mon.hp) then self.medMine[index].hp = tonumber(mon.hp) end
    end
    if index and self.mediated and self.transport and self.battleId
        and not Mediated.LINK_MODES[self.mode] then
      fields.maxHp = tonumber(mon.maxHp) or fields.maxHp
      if mon.level ~= nil then fields.level = mon.level end
      local okSend, why = Mediated.sendEvolve(self.transport, self.battleId, index - 1, fields)
      if okSend then
        Mediated.clearEvolve3(self, index - 1)
        Mediated.clearMoveset3(self, index - 1)
      elseif why == "send-failed" then
        Mediated.queueEvolve3(self, index - 1, fields)
      elseif why == "invalid" then
        Mediated.warnDrop3("evolution", index - 1, why)
      end
    end
  end
end

-- Re-derive a Gen 3 battler's display from the (possibly evolved) mon it
-- holds.  Shared by the evolving client's own refresh and the referee's
-- `evolve` event on every other client, so the name, types and pic never
-- disagree about the form standing on that seat.  `facePlayer` is the seat's
-- existing viewer-relative facing: allies (including a co-op partner) show
-- backs from our side, foes fronts.
function M:updateEvolvedBattler3(slot, mon, nameOverride, spOverride)
  local battler = slot and slot.battler
  if not (battler and battler.mon == mon) then return false end
  local sp = tonumber(spOverride) or tonumber(mon.species or mon.speciesId)
  local info = sp and Gen3.speciesInfo(sp) or nil
  battler.name = nameOverride or Sheet3.displayName(mon, sp)
  battler.def = battler.def or {}
  battler.def.name = (sp and Gen3.speciesName(sp)) or battler.name
  local transformed = battler.transformed == true or slot.transformId ~= nil
  if not transformed then
    if info then
      battler.def.types = info.types
      battler.curTypes = info.types
    end
    if type(mon.moves) == "table" then battler.curMoves = Sheet3.moves(mon) end
  end
  local maxHp = tonumber(mon.maxHp)
  if maxHp and type(battler.curStats) == "table" then battler.curStats.hp = maxHp end
  slot._bfFront, slot._bfFrontSpecies = nil, nil
  slot._bfIcon, slot._bfIconSpecies = nil, nil
  local picMon = mon
  if sp and sp ~= tonumber(mon.species or mon.speciesId) then
    picMon = {}
    for key, value in pairs(mon) do picMon[key] = value end
    picMon.species, picMon.speciesId, picMon.speciesNum = sp, tostring(sp), sp
  end
  local ok, pic = pcall(battler.isPlayer and Battlefield.gen3Back or Battlefield.gen3Front, picMon)
  if ok and pic then battler.sprite = pic end
  -- Rebuild an open CLASSIC BATTLE target picker's names (and any other
  -- cached list row) from the evolved battler without waiting for a cursor
  -- move or phase change.
  self.list3Memo = nil
  return true
end

-- The fall. The flag goes up *before* the text, which is the engine's order
-- (BattleState:enemyMonFainted queues the slide and the cry, then says the
-- line): the sprite is sliding out of its box while the box says why.
function M:startFaint(row)
  local battler = row.faintfx
  if type(battler) ~= "table" then return false end
  -- Display-only: CoopField may already have set adapter `fainted` during
  -- resolveTurn. Hiding the pic waits for this row so the sink still plays.
  battler.displayFainted = true
  self.hitSlot = row.slot
  self.faintFx = { battler = battler, slot = row.slot, frames = FAINT_FRAMES }
  -- Drop a Dig/Fly hold first: `fxSeat.hidden` would skip the sink (and a
  -- later send-out on this slot would stay invisible). Same reason ballFlow
  -- is dropped when a pic is released.
  self:clearVanishAt(row.slot)
  -- The arena's half of the same fall. `faintFx` above stays the sequencer --
  -- it is what holds the message queue for its thirty frames -- and this is
  -- what the seat is actually drawn through while it does (`Battlefield.fxSeat`
  -- sinks and fades it). Held past its own clock by `stepFx` for as long as the
  -- sequencer runs, so the two cannot end at different times.
  self:emitFx("faint", row.slot)
  return true
end

function M:stepFaint()
  local fx = self.faintFx
  fx.frames = (fx.frames or 0) - 1
  if fx.frames > 0 then return end
  local idx = fx.slot
  self.faintFx = nil
  -- Seat wiped with no reserve: release focus so the strip/stage cannot keep
  -- pointing at an icon that stripShows is about to drop.
  local slot = self.sim and self.sim:slot(idx)
  if slot and self.sim:isDown(slot) and not self.sim:hasReserve(slot) then
    if self.lastFoeFocus == idx then self.lastFoeFocus = nil end
    if self.stageAlly == idx then self.stageAlly = nil end
    if self.stageFoe == idx then self.stageFoe = nil end
    if self.hitSlot == idx then self.hitSlot = nil end
  end
end

-- Is this slot the one currently sinking?
function M:sinkingAt(index)
  local fx = self.faintFx
  if fx and fx.slot == index and (fx.frames or 0) > 0 then return fx end
  return nil
end

-- ------- the monster on screen, which is not always the monster in the slot
--
-- A send-out **replaces** `slot.battler` with a different object rather than
-- editing the one that was there, and it lands as sim truth the instant the
-- `send` event is applied -- it has to, because a replayer's signature must
-- match the host's from that moment. The display cannot move that fast: the
-- monster that just left is still owed its exit, the bar draining to zero and
-- the thirty-frame sink.
--
-- The two are told apart by a shadow. `shownBattler[i]` is the battler the
-- screen is still drawing for slot `i`; the slot's own battler is what the
-- rules are being applied to. They differ for exactly as long as the queued
-- rows for the departed monster take to play, and a `swap` row -- queued
-- behind those rows by the `send` branch -- is what finally puts them back in
-- step.
--
-- This is what the earlier `dropDisplayFor` got wrong, and it is the bug this
-- whole screen's exit sequencing exists for: it *purged* the dying monster's
-- rows instead of playing them, so an NPC's monster -- whose replacement is
-- sent out inside the same resolved turn, with no player to pause for --
-- vanished mid-drain and the next one appeared in its place with no fall in
-- between. A human's replacement never showed the bug, because the `choose`
-- pause holds the turn open until the player answers and the rows have long
-- since played by then.
--
-- Lazily built, and every reader tolerates its absence: the suite builds
-- clients straight out of `setmetatable` without one.
function M:displayShadow()
  self.shownBattler = self.shownBattler or {}
  return self.shownBattler
end

-- The battler slot `index` is *drawn* from: the shadow if one is being held,
-- and otherwise the slot's own, which is the answer whenever the display and
-- the field agree -- which is nearly always.
function M:shownBattlerAt(index)
  local shadow = self.shownBattler
  local held = shadow and shadow[index]
  if held then return held end
  local slot = self.sim and self.sim:slot(index)
  return slot and slot.battler or nil
end

-- A queued swap coming up: the departed monster's rows have all played, so the
-- screen may finally show what the field has shown since the `send` landed.
function M:applySwap(row)
  self:displayShadow()[row.swap] = row.battler
  -- A replacement must not inherit the predecessor's Dig/Fly hide.
  self:clearVanishAt(row.swap)
  if row.battler == nil then return end
  -- The seat is let go of here and nowhere else. Whatever put the hold up --
  -- the opening hide (`enter`), or the ball row in front of this one -- this
  -- is the row that says the monster has arrived, so this is where it becomes
  -- drawable. On a refereed fight it is also the proof that the referee's
  -- opening send-outs are being played, which is what lets `snapDisplay` tell
  -- "still waiting for the batch" from "a seat nobody is coming to".
  if self.introHide then self.introHide[row.swap] = nil end
  -- A foe out with its trainer's face still up: the face goes (the GBA double
  -- page's send-out slide has normally taken it already, `startSlide3`).
  if self.showEnemyTrainer and self.soloDouble and self:foeSide(row.swap) then
    self.showEnemyTrainer = nil
  end
  if M.mediates(self.mode) then self.medOpened = true end
  -- The screen has just caught up with a send-out, so this is the frame the new
  -- monster appears on the arena. Same beat the intro gets (and the same beat
  -- the classic stage spends on `growIn`); a monster that blinked into
  -- existence at full size was the one arrival with no animation at all.
  self:noteBattlefieldSpawn(row.swap)
  -- ...and the classic stage's half of the same beat, with the entrance cry
  -- that goes with it. Both used to be queued by the client-side intro alone,
  -- so a refereed arrival -- which is now every arrival, the opening pair
  -- included -- had neither: the monster appeared at full size in silence. Set
  -- here rather than in the intro because this is the one row every send-out
  -- on either path passes through.
  self.growIn = { slot = row.swap, frame = 0 }
  self:playBallPoof()
  self:playEntranceCry(row.battler)
end

-- The ball bursting open, as a sound. The intro's `POOF_ANIM` row plays this
-- through `startAnim`; a refereed arrival has no such row -- it is a `swap`
-- with a burst on it -- so it says the same thing here rather than arriving in
-- silence. Same clip, same soft-fail as everywhere else this screen reaches
-- for audio (a build with no Sound simply has none).
function M:playBallPoof()
  if self.gen3 then
    Gen3.audio.playSe(Gen.sfx(self.game, "Ball_Poof"))
    return
  end
  local Sound = engine and engine.Sound
  if not (Sound and Sound.play) then return end
  pcall(Sound.play, self.game.data, Gen.sfx(self.game, "Ball_Poof"))
end

-- Hold what is on screen now, before the sim is asked to move.
--
-- Only the host needs this, and it needs it because it is the one client whose
-- `slot.battler` has already moved on by the time `playEvents` runs: it
-- simulates the turn first and shows it afterwards, so a monster that fainted
-- and was replaced inside `resolveTurn` is unreachable from the slot by then.
-- Taken before the turn resolves, the shadow still points at it -- which is
-- what lets the host queue that monster's drain and sink against the right
-- object and watch the same exit everybody else watches.
function M:holdDisplay()
  if not self.sim then return end
  local shadow = self:displayShadow()
  for _, slot in ipairs(self.sim.slots or {}) do
    if shadow[slot.index] == nil then shadow[slot.index] = slot.battler end
  end
end

-- Put every bar where its monster actually is, and stop animating.
--
-- The snap points are the three moments where an animation half-played would
-- be a lie rather than a lag: handing the turn back to a menu, being re-synced
-- by the host (the numbers just changed underneath the display), and leaving
-- the screen. Everywhere else the gap between `shownHP` and `mon.hp` is the
-- whole point.
function M:snapDisplay()
  self.draining = nil
  self.expFilling = nil
  self.faintFx = nil
  -- The arena's effects go with them, and a throw's hold goes first: an entry
  -- retained at t == 1 outlives its own clock on purpose (a held sink, a
  -- monster inside a ball), so dropping the list without ending the flow that
  -- justifies the hold would leave a seat hidden for the rest of the fight.
  self.ballFlow = nil
  self.fx = nil
  -- The last move's palette goes with the effects it coloured: after a snap
  -- there is no attack playing, and beat 3 would otherwise open the next blow
  -- in the colours of one from before the gap.
  self.moveVfx = nil
  self.animHold = nil
  self.animDwell = nil
  -- ...and so does a display beat, for the sharper version of the same reason:
  -- a beat is a deliberate gap held in front of a row that the purge below may
  -- be about to delete, so leaving it standing would be the queue waiting on
  -- something that is no longer in it. `calloutSpent` goes with it -- the next
  -- attack after a snap has said nothing yet, and this is also the reset that
  -- covers the ordinary end of a queue (`update` snaps on the way back to the
  -- menu), so no attack ever inherits the previous turn's shout.
  self.beatHold = nil
  self.beatDwell = nil
  self.calloutSpent = nil
  -- ...and the shout key beside it, for exactly the same reason: it is "what
  -- the attack now playing has already had", and after a snap there is no
  -- attack playing. Reset together so a seat that opens the next turn with the
  -- same move it closed this one still gets its callout.
  self.calloutShout = nil
  -- The shadow goes with them. Nothing is owed an exit any more, so every slot
  -- draws the monster the field says is standing in it -- which is the safety
  -- net for a swap row that never arrived, and the reason a resync puts the
  -- screen right in one step.
  --
  -- Any queued *display* row goes with them -- swap, drain and sink alike --
  -- and it has to: a resync rebuilds every battler, so a swap row left in the
  -- queue would put a monster the field no longer holds back on screen some
  -- seconds after the display was told the truth, and a drain or a faint row
  -- left beside it would fire against the *new* field -- a bar walked back
  -- down to a number nobody holds any more, or a healthy monster sinking off
  -- its square. Nothing is lost by dropping them: the snap has already shown
  -- everything they were going to show.
  --
  -- Text and animation rows stay. They are bounded, they say what happened
  -- rather than change what is drawn, and cutting a player's last few lines
  -- off mid-sentence is a worse lie than reading them a moment late.
  self.shownBattler = {}
  -- A movie in flight is abandoned without applying: the screen is being
  -- told the field has moved on, and a species change mid-snap would be a
  -- form the player never saw finish. leveledUp stays so the after-battle
  -- fallback still offers. Queued (unplayed) evolve rows are kept -- they
  -- are the fallback's other half, and dropping them here would skip a
  -- prompt the player never answered.
  if self.evolving then
    if self.song3 then
      self:playBattleTheme3()
    else
      EvolveFx.restoreBattleMusic(self.game, {
        Music = engine and engine.Music,
        kind = self:musicKind(),
        mode = self.mode,
        trainer = self.trainer,
        oppClass = self.oppClass,
        partyIndex = self.partyIndex,
      })
    end
    self.evolving = nil
  end
  local kept = {}
  for _, row in ipairs(self.messages or {}) do
    -- `ballsend` goes with the swap it belongs to, and it has to: the arc row
    -- *hides* its seat and the swap behind it is what shows it again, so a
    -- throw left in a queue whose arrival has just been dropped would blank a
    -- seat with nothing left to fill it.
    if not (type(row) == "table"
            and (row.swap or row.drain or row.faintfx or row.expfill
                 or row.ballsend)) then
      kept[#kept + 1] = row
    end
  end
  self.messages = kept
  if not self.sim then return end
  local data = self.game and self.game.data
  -- Only the seat that owns a strip owns clocks to weld: this screen's own
  -- slot. Classic 160×144 reads the same clock on the focused-ally HUD, so
  -- the weld is not theatre-gated. Welding wider would invent clocks on
  -- battlers no plate reads them off -- foes, the partner. (A solo double owns
  -- both of its seats' strips: `isMine`.)
  for _, slot in ipairs(self.sim.slots or {}) do
    local battler = slot.battler
    if battler and battler.mon then
      battler.shownHP = battler.mon.hp
      -- The exp clocks are welded the same way the bar is, and they have to
      -- be: a battle that ends mid-fill (or a resync that rebuilt the party
      -- underneath one) would otherwise leave a strip frozen part-way and a
      -- pill a level behind the monster it names. nil stays nil -- a monster
      -- with no fraction to show still shows none.
      if self:isMine(slot.index) then
        battler.shownExpFrac = expFraction(self.game, battler.mon)
        battler.shownLevel = tonumber(battler.mon.level) or battler.shownLevel
      end
      -- A **one-way latch**, and the direction is the whole of it. Raising the
      -- flag for a monster the field says is down is a snap catching the
      -- display up. *Clearing* one that a played faint row put up is the
      -- display being told a monster that has already sunk off the arena is
      -- back on its feet -- and since the weld two lines up has just pulled
      -- `shownHP` to `mon.hp`, it would stand up with a full-looking bar. The
      -- only way the two can disagree in that direction is an HP number this
      -- client never received (the faint branch of `playEvents` now closes
      -- that gap at the source; this is the second lock on the same door).
      --
      -- Nothing legitimate needs the clear: a send-out replaces `slot.battler`
      -- with a different object, and a resync rebuilds every battler, so a
      -- flag never outlives the monster it was raised for.
      battler.displayFainted = self:seatDown(slot) or battler.displayFainted
        or nil
    end
  end
  -- ...and a seat still waiting for an arrival that is no longer coming is
  -- shown. The rows purged above are the only thing that would ever have
  -- revealed it (`applySwap`), so a hold left standing here is a seat that
  -- would stay blank for the rest of the fight. Only once the referee's
  -- opening send-outs have actually played: before that the queue is empty
  -- because the batch has not arrived yet, and revealing then would put all
  -- four monsters on the field ahead of the sentences that send them out.
  if self.introHide and self.medOpened then self.introHide = nil end
end

function M:finish()
  if self.finished then return end
  self.finished = true
  self:clearIntroFlags()
  self:snapDisplay()
  -- Gen 3 has no game.stack: the screen is a game3 layer (Ui:pushState ->
  -- Gen3Ui.pushState), and Gen3Ui.pop is what takes it down and runs `exit`.
  if self.gen3 then
    pcall(Gen3Ui.pop, self.game, self)
    return
  end
  self.game.stack:pop()
end

-- The field, laid out the way the modern games lay a double battle out --
-- inside a screen a third of their width.
--
-- **The constraint first, because it decides everything else.** A Gen 1 battle
-- pic is 56x56. Four of them plus four status readouts plus a six-row message
-- box do not fit in 160x144 -- not staggered, not overlapped, not anywhere.
-- The first version of this screen pretended otherwise and the result was the
-- ally half of the field drawn underneath the command box: two garbled strips
-- where CHARIZARD and PIKACHU should have been, and their pictures invisible
-- behind it.
--
-- So the pics are drawn at half scale. That is the one lever that makes the
-- whole thing fit, and it is spent deliberately: **half is an integer scale**,
-- so a 56x56 pic lands on 28x28 with every pixel doubled down cleanly rather
-- than resampled into mush -- which is what any of 0.6, 0.75 or "fit to box"
-- would have done to art drawn for one exact size.
--
-- What that buys is the modern arrangement:
--
--   * four monsters visible at once, staggered diagonally so the pair on each
--     side reads as two things at different depths rather than one wide smear;
--   * the foes' two status readouts stacked in the top-left, away from their
--     pictures, and the allies' two stacked in the bottom-right, away from
--     theirs -- which is where Gen 3 puts them;
--   * a full-width message and command box in its usual place.
--
-- Every glyph, box and HP bar is still the engine's own (Font, HudTiles), so a
-- palette or asset mod owns the look of this exactly as it owns a wild battle.

-- Real size on the field. Integer scales only: fractional nearest-neighbor
-- (the old 1.5× lane clamp) is what made pixels look muddy. Foes stay 1×
-- in the top-right quarter. Ally backs match vanilla / MediatedBattle:
-- Gen 1 32×32 sheets at 2×, already-slot-sized sheets (≥48) at 1×.
local PIC_SCALE = 1
local FOE_SCALE = 1
local ALLY_SCALE = 2
-- A sheet this wide is already the 7×7 slot (or a Gen 2 back). Doubling
-- it would be 96–112px on a 160 canvas; leave those at 1×.
local SLOT_SIZED_PX = 48
-- Top of the bottom text/command box. Ally feet flush here (same rule as
-- BattleState.backPlacement), so the pair reads against the box instead of
-- floating mid-field.
local FIELD_FLOOR = 96
-- Gen 1 back sheets bake a few transparent rows under the opaque feet
-- (BattleState imagePadBottom is typically ~4). Without this inset the pic
-- sits a scaled pad above the lip and reads as mid-field.
local ALLY_FOOT_INSET = 4

-- Columns reserved on the level row for Lxx (left of the HP numbers).
-- "L100" at the ROM 8px face; the 4px meta sheet fits in less. Status no
-- longer shares this row -- it sits on the right of the HP bar (see
-- hpBarWidth) so Lxx and PSN/SLP/… can both be on screen.
local LEVEL_COLS = 3
-- Pixel gap between a shortened HP bar and a status tag on its right.
local STATUS_BAR_GAP = 2

-- Published for the suite, which cannot reach a file-local and has no graphics
-- device to measure a drawn pixel with.
M.FOE_SCALE = FOE_SCALE
M.ALLY_SCALE = ALLY_SCALE
M.FIELD_FLOOR = FIELD_FLOOR
M.ALLY_FOOT_INSET = ALLY_FOOT_INSET
M.LEVEL_COLS = LEVEL_COLS
M.STATUS_BAR_GAP = STATUS_BAR_GAP
M.BOX_COLS = BOX_COLS
M.wrapBoxLines = wrapBoxLines
M.pageBoxText = pageBoxText
-- List / move layout (pixels). Published so the suite can pin "fits the box"
-- without a graphics device: fourth row ends at LIST_TOP + 3*LIST_LINE + 8
-- = 136, which is the bottom border, not past it.
M.LIST_LINE = 8
M.LIST_TOP = 104
M.LIST_TOP_TITLED = 112
M.MOVE_NAME_Y = function(i) return 96 + i * 8 end
-- Left move pane: cursor at x=8, names at x=16, shared border with TYPE at
-- x=96. That is ten tiles -- an eleventh glyph (and any 12-char name like
-- QUICK ATTACK) painted through TYPE/. Long names scale horizontally to fit.
M.MOVE_NAME_X = 16
M.MOVE_NAME_MAX_W = 80
-- Right-pane TYPE/PP strip (same 6-tile bottom box). Last inner row is 128;
-- 136 is the bottom border -- PP used to paint through it.
M.MOVE_TYPE_LABEL_Y = 112
M.MOVE_TYPE_NAME_Y = 120
M.MOVE_PP_Y = 128
-- Left command prompt pane (tiles 1..7 inside the 9-tile box).
-- Full-width command box (tiles 0..19). Classic Gen 1 parked it at tile 8
-- beside "What will X do?"; co-op has no left prompt, so the box spans the
-- bottom strip and the 2x2 sits in two clear columns.
M.CMD_BOX_TX = 0
M.CMD_BOX_TW = 20
M.CMD_COL0_X = 24
M.CMD_COL1_X = 112
M.CMD_CUR0_X = 16
M.CMD_CUR1_X = 104
-- Name columns inside a status panel (ROM-font fallback). Borders eat 2;
-- the name keeps the full inner width (level + HP share the meta row).
M.nameBudget = function(tw, mine, status)
  return (tw or 0) - 2
end

-- HP bar width inside an `innerW`-wide content lane when a status tag of
-- `statusW` pixels sits on its right. Floor at 8 so a long tag cannot erase
-- the bar entirely; no status → full width.
function M.hpBarWidth(innerW, statusW)
  innerW = math.max(0, math.floor(tonumber(innerW) or 0))
  statusW = math.max(0, math.floor(tonumber(statusW) or 0))
  if statusW <= 0 then return innerW end
  return math.max(8, innerW - statusW - STATUS_BAR_GAP)
end

-- Truncate a label to a pixel budget via `widthOf`, or to `maxCols` glyphs
-- when no measurer is given. Pure for the suite.
function M.fitHudName(text, maxCols, widthOf)
  text = tostring(text or "")
  if type(widthOf) == "function" then
    local maxW = tonumber(maxCols) or 0
    if maxW <= 0 then return "" end
    if widthOf(text) <= maxW then return text end
    local ell = "..."
    if widthOf(ell) > maxW then
      ell = "."
      if widthOf(ell) > maxW then return "" end
    end
    -- Searched over glyphs (ClassicBattle.glyphPrefix), never splitting one,
    -- and cut in place: the HUD draws this name every frame.
    local prefix = ClassicBattle.glyphPrefix
    local lo, hi = 0, ClassicBattle.glyphCount(text)
    while lo < hi do
      local mid = math.floor((lo + hi + 1) / 2)
      if widthOf(prefix(text, mid) .. ell) <= maxW then
        lo = mid
      else
        hi = mid - 1
      end
    end
    if lo <= 0 then return ell end
    return prefix(text, lo) .. ell
  end
  maxCols = math.floor(tonumber(maxCols) or 0)
  if maxCols <= 0 then return "" end
  if ClassicBattle.glyphCount(text) <= maxCols then return text end
  if maxCols == 1 then return ClassicBattle.glyphPrefix(text, 1) end
  return ClassicBattle.glyphPrefix(text, maxCols - 1) .. "."
end

-- ImageFonts for status names (5×7) and level/HP nums (4×5). Cached;
-- `false` means load failed once. Meta is its own sheet: scaling the name
-- face by 0.75 mushing pixels on the GB canvas.
local battleHudFont
local battleHudMetaFont

local function loadHudImageFont(rel)
  if not (love and love.graphics and love.graphics.newImageFont) then
    return nil
  end
  local path
  local assets = mod and mod.assets
  if assets and assets.path then
    local ok, resolved = pcall(function() return assets:path(rel) end)
    if ok and type(resolved) == "string" and resolved ~= "" then path = resolved end
  end
  if not path then return nil end
  local glyphs = Config.BATTLE_HUD_GLYPHS
    or " ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789./-'?!"
  local ok, font = pcall(love.graphics.newImageFont, path, glyphs)
  if not (ok and font) then
    if mod and mod.log then
      mod.log:warn("could not load %s; co-op status readout falls back to the "
        .. "ROM font -- reinstall the mod so assets/fonts is present",
        tostring(rel))
    end
    return nil
  end
  pcall(font.setFilter, font, "nearest", "nearest")
  return font
end

local function loadBattleHudFont()
  if battleHudFont ~= nil then return battleHudFont or nil end
  battleHudFont = loadHudImageFont(
    Config.BATTLE_HUD_FONT or "assets/fonts/battle_hud.png") or false
  return battleHudFont or nil
end

local function loadBattleHudMetaFont()
  if battleHudMetaFont ~= nil then return battleHudMetaFont or nil end
  battleHudMetaFont = loadHudImageFont(
    Config.BATTLE_HUD_META_FONT or "assets/fonts/battle_hud_meta.png") or false
  return battleHudMetaFont or nil
end

-- Map a label onto the HUD sheet (uppercase; unknown → '.').
--
-- Drawn every frame, so a label with no byte past 0x7F -- nearly every one --
-- is mapped by one `gsub` over the class of everything the sheet lacks
-- (built once per glyph set), not through ClassicBattle.glyphs' table of
-- one-byte strings.  A byte is a glyph there, so the two readings agree.
local hudMissClass = {}
local function hudMissPattern(glyphs)
  local pattern = hudMissClass[glyphs]
  if pattern == nil then
    -- Every byte of the set taken literally inside the class (`%` before each
    -- non-alphanumeric); a set with a NUL or a high byte is left to the walk.
    if glyphs == "" or glyphs:find("[%z\128-\255]") then
      pattern = false
    else
      pattern = "[^" .. glyphs:gsub("%W", "%%%0") .. "]"
    end
    hudMissClass[glyphs] = pattern
  end
  return pattern or nil
end
function M.hudSanitize(text)
  text = tostring(text or ""):upper()
  local glyphs = Config.BATTLE_HUD_GLYPHS
    or " ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789./-'?!"
  if not text:find("[\128-\255]") then
    local pattern = hudMissPattern(glyphs)
    if pattern then return (text:gsub(pattern, ".")) end
  end
  local out = {}
  -- One "." per glyph the sheet lacks (ClassicBattle.glyphs), not per byte:
  -- an é is one character on the HUD as everywhere else.
  for _, c in ipairs(ClassicBattle.glyphs(text)) do
    if #c == 1 and glyphs:find(c, 1, true) then
      out[#out + 1] = c
    else
      out[#out + 1] = "."
    end
  end
  return table.concat(out)
end

-- Classic 1v1 center stage: one ally back and one foe front, with side strips
-- for the other living field seats. `y` on STAGE_ALLY is informational; ally
-- feet still anchor on FIELD_FLOOR. Foe pic sits just past FOE_HUD's right
-- edge (not under it). Ally x is BattleState.backPlacement (8): a 32×32
-- back at 2× ends at the HUD (72). Never shrink to clear the left strip.
local STAGE_ALLY = { x = 8, y = 40 }
local STAGE_FOE = { x = 88, y = 0 }
local SLIDE_FRAMES = 10
-- How far a focus change travels (screen px). Must clear a ~56px pic so the
-- swap reads as a slide rather than a twitch.
local SLIDE_PX = 48
local STRIP_W = 16
local STRIP_ICON = 16
-- Bag-icon resolver (seatIconFor) is defined with the battlefield helpers;
-- drawStripIcon / stripIconImage call it at paint time.
local seatIconFor
-- Single-mon HUDs: name; level + HP nums; slim bar. th=5 = border + 3
-- content + border so ~2px can sit between the three lines. The bar stays
-- flush to the bottom content edge (no empty band under it).
-- Ally HUD starts at tile 9 (x=72) so its right edge is at x=136: that leaves
-- the right strip column (144..160) and its focus arrow (136..144) clear when
-- the foe strip grows downward. A vanilla 2× back (64px from x=8) meets this
-- box; we do not downscale the pic to stay out of the left strip. ty=7 keeps
-- ty+th == 12.
local FOE_HUD = { tx = 3, ty = 0, tw = 8, th = 5 }
local ALLY_HUD = { tx = 9, ty = 7, tw = 8, th = 5 }

M.STAGE_ALLY = STAGE_ALLY
M.STAGE_FOE = STAGE_FOE
M.SLIDE_FRAMES = SLIDE_FRAMES
M.SLIDE_PX = SLIDE_PX
M.STRIP_W = STRIP_W
M.STRIP_ICON = STRIP_ICON
M.FOE_HUD_TW = FOE_HUD.tw
M.ALLY_HUD_TW = ALLY_HUD.tw
M.FOE_HUD_TH = FOE_HUD.th
M.ALLY_HUD_TH = ALLY_HUD.th
M.FOE_HUD_TX = FOE_HUD.tx
M.FOE_HUD_TY = FOE_HUD.ty
M.ALLY_HUD_TX = ALLY_HUD.tx
M.ALLY_HUD_TY = ALLY_HUD.ty
M.FOE_PANEL_TW = FOE_HUD.tw
M.ALLY_PANEL_TW = ALLY_HUD.tw
M.FOE_PANEL_TH = FOE_HUD.th
M.ALLY_PANEL_TH = ALLY_HUD.th

-- The HP the *readout* shows, which trails `mon.hp` while a drain plays.
--
-- Rounded the engine's way (BattleState's own `shownHP` helper): a bar on its
-- way down rounds up and one on its way up rounds down, so the number always
-- lags the animation by less than a point rather than reaching the
-- destination before the bar does. The HUD ticks in whole HP either way.
local function displayHP(battler)
  local shown = battler.shownHP
  local truth = battler.mon.hp or 0
  if shown == nil then return truth end
  if shown > truth then return math.ceil(shown) end
  return math.floor(shown)
end

-- Whether a slot has anything to draw, which is not the same question as
-- whether it is still in the fight.
--
-- `sim:isDown` answers the rules' question and answers it the instant the HP
-- reaches zero -- which on the host is inside `resolveTurn`, before any of the
-- turn has been shown. The display's answer is the flag the faint row sets, so
-- a monster stays on the field until the queue gets round to felling it.
--
-- Asked about a battler rather than about a slot, because the two part company
-- while a departed monster is still being shown out (M:shownBattlerAt).
local function hidden(slot, battler)
  if not slot or slot.gone then return true end
  -- Display faint only -- CoopField's early `fainted` must not hide the pic
  -- before the queued sink runs.
  return battler == nil or battler.displayFainted == true
end

-- Living field seats on one side, in sim slot order (for the side strips).
--
-- A seat that has fainted with **no reserve** drops off the strip once its
-- fall finishes -- there is nobody left to put there. During the sink the
-- icon stays so the strip does not blink empty a frame early. Seats that
-- still have a bench keep their strip slot (the send-out fills it again).
function M:stripShows(slot)
  if not slot or slot.gone then return false end
  if self:sinkingAt(slot.index) then return true end
  local battler = self:shownBattlerAt(slot.index)
  if hidden(slot, battler) then return false end
  -- Truth may already be down from resolveTurn while the center pic still
  -- shows this mon: keep the strip icon until display faint / sink done.
  if battler and not battler.displayFainted then return true end
  if self.sim and self.sim:isDown(slot) and not self.sim:hasReserve(slot) then
    return false
  end
  return true
end

function M:stripSeats(theirs)
  local seats = {}
  for _, slot in ipairs((self.sim and self.sim.slots) or {}) do
    if self:foeSide(slot.index) == (theirs and true or false)
       and self:stripShows(slot) then
      seats[#seats + 1] = slot.index
    end
  end
  return seats
end

function M:desiredAllyFocus()
  local phase = self.phase
  if phase == "choose" or phase == "move" or phase == "switch"
     or phase == "target" or phase == "mimic" or phase == "item" or phase == "item_party"
     or phase == "item_move" then
    return self.mine
  end
  if phase == "messages" or self.anim or self.draining or self.faintFx then
    local acting = self.acting
    if acting and not self:foeSide(acting) then return acting end
    local hit = self.hitSlot
    if hit and not self:foeSide(hit) then return hit end
    return self.mine
  end
  return self.mine
end

function M:desiredFoeFocus()
  local focus
  if self.phase == "target" then
    local targets = self:targetChoices()
    local pick = targets[self.targetIndex or 1]
    -- A Gen 3 pick can be the partner; the foe pair stays where it was then.
    focus = pick and self:foeSide(pick.index) and pick.index or nil
  elseif self.phase == "mimic" then
    -- ...and Red's MIMIC pick reads the monster it was aimed at.
    local at = self.mimicAction and self.mimicAction.target
    focus = at and self:foeSide(at) and at or nil
  elseif self.phase == "messages" or self.anim or self.draining or self.faintFx then
    local acting = self.acting
    if acting and self:foeSide(acting) then
      focus = acting
    elseif self.hitSlot and self:foeSide(self.hitSlot) then
      focus = self.hitSlot
    else
      focus = self.lastFoeFocus
    end
  else
    focus = self.lastFoeFocus
  end
  if not focus then
    local strip = self:stripSeats(true)
    focus = strip[1]
  end
  if focus then self.lastFoeFocus = focus end
  return focus
end

function M:allyFocus()
  return self.stageAlly or self:desiredAllyFocus()
end

function M:foeFocus()
  return self.stageFoe or self:desiredFoeFocus()
end

local function slideDx(slide, index, ally)
  if not slide then return 0 end
  local dur = slide.dur or SLIDE_FRAMES
  if dur <= 0 then return 0 end
  local t = (slide.t or 0) / dur
  local span = SLIDE_PX
  if index == slide.out then
    return ally and (-t * span) or (t * span)
  end
  if index == slide.into then
    return ally and ((1 - t) * span) or (-(1 - t) * span)
  end
  return 0
end

function M:onStage(index)
  if self:foeSide(index) then
    local focus = self:foeFocus()
    local slide = self.slideFoe
    return index == focus
      or (slide and (index == slide.out or index == slide.into))
  end
  local focus = self:allyFocus()
  local slide = self.slideAlly
  return index == focus
    or (slide and (index == slide.out or index == slide.into))
end

-- Start (or retarget) a side's slide so the center pair is the desired
-- focus. A cursor that moves again mid-slide jumps to whoever is more on
-- screen and slides from there — otherwise the second pick waited out
-- the first animation and the visible mon was not the current target.
local function kickSlide(self, stageKey, slideKey, desired)
  if not desired then return end
  local stage = self[stageKey]
  local slide = self[slideKey]
  if not stage then
    self[stageKey] = desired
    return
  end
  if slide then
    if slide.into == desired then return end
    local mid = (slide.dur or SLIDE_FRAMES) / 2
    stage = ((slide.t or 0) < mid) and slide.out or slide.into
    self[stageKey] = stage
    self[slideKey] = nil
    if stage == desired then return end
  elseif stage == desired then
    return
  end
  self[slideKey] = { out = self[stageKey], into = desired, t = 0, dur = SLIDE_FRAMES }
end

function M:beginFocusSlides()
  if not self.sim then return end
  kickSlide(self, "stageAlly", "slideAlly", self:desiredAllyFocus())
  kickSlide(self, "stageFoe", "slideFoe", self:desiredFoeFocus())
end

function M:stepFocusSlides()
  if not self.sim then return end
  self:beginFocusSlides()
  local slide = self.slideAlly
  if slide then
    slide.t = (slide.t or 0) + 1
    if slide.t >= slide.dur then
      self.stageAlly = slide.into
      self.slideAlly = nil
    end
  end
  slide = self.slideFoe
  if slide then
    slide.t = (slide.t or 0) + 1
    if slide.t >= slide.dur then
      self.stageFoe = slide.into
      self.slideFoe = nil
    end
  end
end

-- A monster on its way off the field.
--
-- pokered's AnimationSlideMonDown, and it is a *clip* rather than a slide: the
-- pic sinks two pixels a frame and the rows that pass the baseline are cut
-- off, so it disappears behind its own square instead of walking down the
-- screen over whatever is drawn below it -- which at four slots is another
-- player's monster.
local function drawSinking(sprite, x, y, framesLeft, scale)
  scale = scale or PIC_SCALE
  local sw, sh = sprite:getDimensions()
  local offset = (FAINT_FRAMES - framesLeft) * FAINT_STEP
  -- The offset is in *screen* pixels and the quad is cut in *sprite* pixels,
  -- so the clip has to be divided back through the draw scale or the pic would
  -- be cut faster than it sinks and vanish early. The divisor is the scale this
  -- sprite is actually drawn at rather than PIC_SCALE: a foe draws at
  -- FOE_SCALE, and dividing its clip by 1 sank it through its own feet a
  -- sixth too fast -- the pic vanishing before the thirty frames were up.
  local visible = sh - math.floor(offset / scale)
  if visible <= 0 then return end
  local quad = love.graphics.newQuad(0, 0, sw, visible, sw, sh)
  love.graphics.draw(sprite, quad, x, y + offset, 0, scale, scale)
end

-- ------- the status abbreviation (group / co-op HUD only)
--
-- SLP, PAR, BRN, PSN, FRZ -- the three-letter forms the engine's own HUD prints.
-- On a 1v1 mediated screen those still replace Lxx (engine BattleState /
-- MediatedBattle). Here the panel is tight and four monsters make a lost
-- status line easy to miss, so the tag parks on the bar's right and shortens
-- the fill (hpBarWidth) — Lxx stays on the meta row.
--
-- **This is the original bug report.** A monster put to sleep loses its turn in
-- silence between two batches of messages: the line that said so scrolled past
-- some seconds ago, nothing on screen carries it, and a player watching their
-- monster do nothing for three turns running has no way to tell an enforced
-- sleep from a battle that has broken. Four monsters make it worse, not better
-- -- there is four times as much narration for the one line that mattered to
-- get lost in.
--
-- Read straight off `mon.status`, which is the id: a build that adds a status
-- gets its own id shown rather than a blank, cut to three so a long one cannot
-- erase the bar.
local function statusTag(battler)
  local mon = battler and battler.mon
  local status = mon and mon.status
  if type(status) == "string" and status ~= "" then
    -- A Red / Gold TOX reads PSN, as both carts' HUDs print it
    -- (ClassicBattle.statusLabel); Gen 3 keeps its own.
    return ClassicBattle.statusLabel(status)
  end
  -- Confusion is a volatile on the battler, not on the save sheet.
  if battler and (battler.confusedTurns or 0) > 0 then
    return "CNF"
  end
  return nil
end

-- Draw `text` at (x, y), scaling on X only when it would run past `maxW`.
-- Shared by move names (TYPE pane) and status readouts (level on the right).
-- ClassicBattle's, which measures and cuts in glyphs (an item or trainer name
-- with é / ♂ / ♀ in it is one tile per character, never a split byte).
local function drawFittedText(Font, text, x, y, maxW)
  return ClassicBattle.drawFittedText(Font, text, x, y, maxW)
end

local function drawReadout(self, battler, panel, row, mine, showExp)
  local Font, HudTiles = engine.Font, engine.HudTiles
  if not battler or not battler.mon then return end
  local tx = panel.tx + 1
  local ty = panel.ty + row
  local ox, oy = tx * 8, ty * 8
  love.graphics.setColor(0, 0, 0, 1)
  -- Name, level + cur/max, then slim HP bar. Status (when any) sits on the
  -- bar's right and shortens the fill so Lxx stays on the meta row. Bar is
  -- flush to the bottom content edge; pads open air between the lines.
  -- displayHP tracks shownHP through drains/heals the way classic BattleState does.
  local status = statusTag(battler)
  local lv = battler.shownLevel or battler.mon.level
  local level = M.hudSanitize("L" .. tostring(lv ~= nil and lv or "?"))
  if status then status = M.hudSanitize(status) end
  local nameRaw = M.hudSanitize(battler.name or "?")
  local hp = displayHP(battler)
  local maxHp = tonumber(battler.mon.maxHp)
    or (battler.mon.stats and battler.mon.stats.hp) or 0
  local hpNums = M.hudSanitize(("%d/%d"):format(hp, maxHp))
  local borderR = (panel.tx + panel.tw - 1) * 8
  local nameLeft = ox
  local g = love and love.graphics
  local hud = loadBattleHudFont()
  local meta = loadBattleHudMetaFont()
  local metaH = Config.BATTLE_HUD_META_HEIGHT or 5
  -- th=5 → 24px content. ~2px name→meta and meta→bar; bar on the bottom lip.
  local META_PAD = 2
  local BAR_GAP = 2
  local BAR_H = 3
  local CONTENT_H = 24
  if hud and g and g.print and g.setFont then
    local prev = g.getFont and g.getFont()
    local ok, err = pcall(function()
      g.setFont(hud)
      local nameMax = math.max(1, borderR - nameLeft - 2)
      local name = M.fitHudName(nameRaw, nameMax, function(s)
        return hud:getWidth(s)
      end)
      g.setColor(0, 0, 0, 1)
      g.print(name, nameLeft, oy)

      local face = meta or hud
      local faceH = meta and metaH or 7
      g.setFont(face)
      local levelW = face:getWidth(level)
      local hpW = face:getWidth(hpNums)
      local inner = math.max(0, borderR - ox)
      -- Name at top, bar flush at bottom; park meta in the middle so the
      -- two gaps stay even (not a tight name/meta pair over a tall empty).
      local nameH = 7
      -- drawExpBar's outline is 3px (py-1 .. py+1). Reserve that under the
      -- HP bar so the track sits in the content, not on the box border.
      local expBand = showExp and 4 or 0
      local barY = oy + CONTENT_H - BAR_H - expBand
      local metaY = oy + nameH + META_PAD
      local maxMetaY = barY - BAR_GAP - faceH
      if maxMetaY > metaY then
        metaY = math.floor((metaY + maxMetaY) / 2)
      elseif maxMetaY >= oy + nameH + 1 then
        metaY = maxMetaY
      end
      g.print(level, ox, metaY)
      local numsX = math.max(ox + levelW + 2, borderR - hpW)
      g.print(hpNums, numsX, metaY)

      local statusW = 0
      if status then statusW = face:getWidth(status) end
      local barX = ox
      local barW = M.hpBarWidth(inner, statusW)
      local barH = BAR_H
      local minBarY = metaY + faceH + BAR_GAP
      if barY < minBarY then barY = minBarY end
      if barY + barH > oy + CONTENT_H then
        barY = oy + CONTENT_H - barH
      end
      if barW >= 8 then
        local fillInner = barW - 2
        local fill = 0
        if maxHp > 0 and hp > 0 then
          fill = math.max(1, math.floor(hp * fillInner / maxHp))
        end
        local fr, fg, fb = 0, 189 / 255, 0
        if fill < math.ceil(10 * fillInner / 48) then
          fr, fg, fb = 230 / 255, 0, 0
        elseif fill < math.ceil(27 * fillInner / 48) then
          fr, fg, fb = 230 / 255, 198 / 255, 0
        end
        g.setColor(0, 0, 0, 1)
        g.rectangle("fill", barX, barY, barW, 1)
        g.rectangle("fill", barX, barY + barH - 1, barW, 1)
        g.rectangle("fill", barX, barY, 1, barH)
        g.rectangle("fill", barX + barW - 1, barY, 1, barH)
        if fill > 0 then
          g.setColor(fr, fg, fb, 1)
          g.rectangle("fill", barX + 1, barY + 1, fill, math.max(1, barH - 2))
        end
        g.setColor(0, 0, 0, 1)
      end
      if status and statusW > 0 then
        -- Sit on the bar row, right of the shortened fill. Vertically nudge
        -- so a 5px meta face shares the 3px bar's vertical centre.
        local statusY = barY + math.floor((barH - faceH) / 2)
        g.print(status, barX + barW + STATUS_BAR_GAP, statusY)
      end
      if showExp then
        if battler.shownExpFrac == nil then self:seedExpClock(battler) end
        if battler.shownExpFrac ~= nil then
          ClassicBattle.drawExpBar(battler.shownExpFrac, barX, barY + barH + 2,
            math.max(8, barW))
        end
      end
    end)
    if prev then pcall(g.setFont, g, prev) end
    if not ok then
      mod.log:warn("status readout failed (%s); the battle continues",
        tostring(err))
    end
  else
    -- Headless / missing sheet: ROM font, truncate by column budget.
    local budget = math.max(1, panel.tw - 2)
    Font.draw(M.fitHudName(nameRaw, budget), nameLeft, oy)
    Font.draw(level, ox, oy + 8)
    local nums = ("%d/%d"):format(hp, maxHp)
    local rightW = 0
    if Font.width then
      local measuredOk, measured = pcall(Font.width, nums)
      if measuredOk and type(measured) == "number" then rightW = measured end
    end
    if rightW <= 0 then rightW = #nums * 8 end
    Font.draw(nums, math.max(ox + LEVEL_COLS * 8, borderR - rightW), oy + 8)
    local statusCols = status and 3 or 0
    local segments = math.max(1, panel.tw - 2 - 3 - statusCols)
    local barOk = pcall(HudTiles.drawHPBar, self.game.data, tx, ty + 2,
      { hp = hp, stats = battler.mon.stats },
      nil, false, segments)
    if not barOk then
      Font.draw(("%d/%d"):format(hp, maxHp), ox, oy + 16)
    end
    if status then
      -- Cap sits at tx+2+segments; status starts one tile past that.
      Font.draw(status, (tx + 2 + segments + 1) * 8, (ty + 2) * 8)
    end
    if showExp then
      if battler.shownExpFrac == nil then self:seedExpClock(battler) end
      if battler.shownExpFrac ~= nil then
        ClassicBattle.drawExpBar(battler.shownExpFrac,
          ClassicBattle.hpBarFillX(tx), oy + 25, segments * 8)
      end
    end
  end
end

function M:drawPanel(panel, which)
  local Font = engine.Font
  local rows = self:panelSlots(which)
  local any = false
  for _, index in ipairs(rows) do
    if not hidden(self.sim:slot(index), self:shownBattlerAt(index)) then
      any = true
    end
  end
  if not any then return end
  Font.drawBox(panel.tx, panel.ty, panel.tw, panel.th)
  for i, index in ipairs(rows) do
    local battler = self:shownBattlerAt(index)
    if not hidden(self.sim:slot(index), battler) then
      drawReadout(self, battler, panel, (i - 1) * 2 + 1, index == self.mine)
    end
  end
end

-- Whose turn it is, as a drawing question.
--
-- The two monsters in a pair overlap, so "which one is in front" is a free
-- channel, and the useful thing to spend it on is who is acting: the slot
-- being narrated is lifted to the top and everything else keeps its depth.
-- Falls back to your own monster, which is right while you are the one being
-- asked to choose.
function M:spotlight()
  return self.acting or self.mine
end

-- Whether the trainer is still standing where their monsters will be.
--
-- Theatrical intro arms `showEnemyTrainer` while the appear line is up (foes
-- stay in introHide). Outside that window, only an empty foe quarter keeps the
-- pic — co-op seats both foe mons before open, so a bare turnCount/messages
-- rule used to leave the Bug Catcher stuck over WEEDLE/CATERPIE.
function M:showingTrainer()
  if not self.trainerPic then return false end
  if (self.turnCount or 0) ~= 0 then return false end
  if self.phase ~= "messages" then return false end
  if self.showEnemyTrainer then return true end
  if self.sim then
    for _, slot in ipairs(self.sim.slots or {}) do
      if self:foeSide(slot.index) then
        local battler = self:shownBattlerAt(slot.index)
        if battler and not hidden(slot, battler) then
          return false
        end
      end
    end
  end
  return true
end

-- Is this slot on the other side of the field from mine?
--
-- Viewer-relative: the side that is not the side my own slot stands on. Labels,
-- hide-foes-during-trainer-pic, and (with `viewPos`) the whole screen layout
-- answer to this -- Gen 1 players read "bottom = me", so a seat on field slots
-- 3/4 must still see its own pair low-left or it looks like they are driving
-- the wrong team's moves.
function M:foeSide(index)
  local ours = self.sim and self.sim:slot(self.mine)
  ours = ours and ours.side
  local slot = self.sim and self.sim:slot(index)
  return (slot ~= nil and ours ~= nil and slot.side ~= ours) and true or false
end

-- ------- a referee line, as this viewer's cart says it (contract K17)
--
-- The Red / Gold referee marks a battler's name with its side (`^a` / `^b`,
-- ClassicBattle's K17 notes); this viewer's side is said bare and the other
-- side behind the cart's "Enemy " (`ClassicBattle.foeMarkWord`).  "Own side"
-- is the side of this client's seat -- so a co-op partner's monster, which
-- stands on the same side, is said bare like our own: the cart has one
-- player's side, and the partner fights on it.  The referee's sides are the
-- sim's (`medMap` seats side a's ids on the sim's side "a" slots).  Gen 3's
-- referee writes no marks; a stray one is still never drawn.
function M:viewerSide()
  local own = self.sim and self.mine and self.sim:slot(self.mine)
  if own and (own.side == "a" or own.side == "b") then return own.side end
  return "a"
end

function M:medViewLine(text)
  if type(text) ~= "string" then return text end
  if self.gen3 then return ClassicBattle.stripMarks(text) end
  return ClassicBattle.renderMarks(text, self:viewerSide(),
    ClassicBattle.foeMarkWord(Gen.generation(self.game), self.mode))
end

-- The seat a Red / Gold used line is about (contract K22), or nil.  The line
-- names its user behind a side mark (K17, Mediated.usedMoveOf): of that side's
-- refereed seats, the one whose standing monster bears the name -- or the
-- side's only seat.  Two namesakes on one side (a trainer's two of a species)
-- are no reading, and nil leaves the shout where it always went (`acting`).
-- The anchor the shout needs now that a move that missed brings no animation
-- row to name its user (pokered handleIfPlayerMoveMissed, pokecrystal
-- BattleCommand_MoveAnim).
function M:medUsedFrom(text)
  if self.gen3 or not self.sim then return nil end
  local side, _, actor = Mediated.usedMoveOf(text)
  if not side then return nil end
  local want = Wire.name(actor)
  local only, seats, named = nil, 0, nil
  for index in pairs(self.medFields or {}) do
    local slot = self.sim:slot(index)
    if slot and slot.side == side then
      seats = seats + 1
      only = index
      -- The name the plate and the bubble print (`actingMonName`'s reading),
      -- of the monster shown there or the one the field already holds (a
      -- send-out earlier in the same batch may not be on screen yet).
      -- The referee names a monster as its sheet did (`snapshotMons`: the
      -- nickname, else the species record's display name), so each of those
      -- is a match.
      local ok, shown = pcall(self.shownBattlerAt, self, index)
      local pokemon = self.game and type(self.game.data) == "table" and self.game.data.pokemon or nil
      local hit = false
      for _, battler in ipairs({ ok and shown or false, slot.battler or false }) do
        if type(battler) == "table" then
          local mon = type(battler.mon) == "table" and battler.mon or {}
          local def = type(pokemon) == "table" and mon.species ~= nil and pokemon[mon.species] or nil
          for _, name in ipairs({ battler.name or false, mon.nickname or false, mon.species or false,
                                  type(def) == "table" and def.name or false }) do
            if want and type(name) == "string" and Wire.name(name) == want then hit = true end
          end
        end
      end
      if hit then
        if named ~= nil and named ~= index then return nil end
        named = index
      end
    end
  end
  if named then return named end
  if seats == 1 then return only end
  return nil
end

-- Visual lane for a field slot: allies first (bottom-left), then foes
-- (top-right) offset by #ally. Field indices stay on the wire; only drawing
-- keys off this remapping so every client still sees itself on the Gen 1
-- "player" half of the screen.
function M:viewPos(index)
  if type(index) ~= "number" or not self.sim then return index end
  local mine = self:mySlot()
  local mySide = mine and mine.side
  if not mySide then return index end
  local ally, foe = {}, {}
  for _, slot in ipairs(self.sim.slots or {}) do
    if slot.side == mySide then
      ally[#ally + 1] = slot.index
    else
      foe[#foe + 1] = slot.index
    end
  end
  for i, id in ipairs(ally) do
    if id == index then return i end
  end
  for i, id in ipairs(foe) do
    if id == index then return i + #ally end
  end
  return index
end

-- Logical field indices that belong in a status panel, in readout order.
-- which 1 = foes (top-left panel), 2 = allies (bottom-right panel).
function M:panelSlots(which)
  local mine = self:mySlot()
  local mySide = mine and mine.side
  if not mySide then return {} end
  local rows = {}
  for _, slot in ipairs(self.sim.slots or {}) do
    local theirs = slot.side ~= mySide
    if (which == 1 and theirs) or (which == 2 and not theirs) then
      rows[#rows + 1] = slot.index
    end
  end
  return rows
end

-- How big slot `index` draws. Own side uses the Gen 1 vanilla back (2×)
-- unless the sheet is already slot-sized; the far side stays FOE_SCALE.
-- `width` is optional; without it this is the Gen default (2 on Gen 1).
function M.allyPicScale(game, width)
  -- Gold's backs and Gen 3's 64x64 ones are already slot-sized.
  local generation = Gen.generation(game)
  if generation == 2 or generation == 3 then return 1 end
  local w = tonumber(width)
  if w and w >= SLOT_SIZED_PX then return 1 end
  return ALLY_SCALE
end

function M:scaleFor(index)
  if index == nil then return PIC_SCALE end
  if not self:foeSide(index) then return M.allyPicScale(self.game) end
  return FOE_SCALE
end

-- ------- where slot `index` actually lands, in screen pixels
--
-- **One anchor, three callers.** The pic itself, the target picker's cursor and
-- the animation translation are all in the same space. Position comes from
-- `viewPos` → `SLOT_POS`, so a side-b seat draws its own monsters on the
-- classic player half of the screen.
--
-- Ally rows carry `feet = true`: SLOT_POS.y is the ground line (FIELD_FLOOR),
-- and the top-left is `y - height * scale` so scaling up grows toward the
-- sky instead of through the command box. Foe rows keep the old top-left
-- anchor; if they ever scale away from 1x, feet and centre are preserved the
-- FOE_SCALE way.
--
-- Returns `x, y, scale`, or nil for a slot that is not on the center stage.
function M:picOriginFor(index, sprite)
  if not self:onStage(index) then return nil end
  local ally = not self:foeSide(index)
  local anchor = ally and STAGE_ALLY or STAGE_FOE
  local slide = ally and self.slideAlly or self.slideFoe
  local dx = slideDx(slide, index, ally)
  local x = anchor.x + dx
  local y = ally and FIELD_FLOOR or anchor.y
  local sw, sh
  if sprite then
    local ok, w, h = pcall(sprite.getDimensions, sprite)
    if ok then sw, sh = w, h end
  end
  local scale = ally and M.allyPicScale(self.game, sw) or FOE_SCALE
  if ally then
    -- Same left edge as BattleState.backPlacement / MediatedBattle. A
    -- 32×32 back at 2× is 64px and meets the HUD at 72. Do not clamp
    -- scale to the strip–HUD lane — that was the 1.5× / sub-1× shrink.
    local h = sh or 32
    x = STAGE_ALLY.x + dx
    local inset = ALLY_FOOT_INSET
    if inset > h - 8 then inset = 0 end
    y = FIELD_FLOOR - (h - inset) * scale
  elseif scale ~= PIC_SCALE then
    if sw and sh then
      x = x + (1 - scale) * sw / 2
      y = y + (1 - scale) * sh
    else
      scale = PIC_SCALE
    end
  end
  return x, y, scale
end

-- Back to front among on-stage slots only. Whoever should read as "in front"
-- paints last: hovered foe while targeting, otherwise the spotlight slot.
function M:paintOrder()
  local top = self:spotlight()
  if (self.phase == "target" or self.phase == "mimic") and self.sim then
    local targets = self:targetChoices()
    local hovered = targets[self.targetIndex or 1]
    if hovered then top = hovered.index end
  end
  local seen, order = {}, {}
  local function add(index)
    if not index or seen[index] then return end
    seen[index] = true
    order[#order + 1] = index
  end
  local function addSlide(slide)
    if not slide then return end
    add(slide.out)
    add(slide.into)
  end
  addSlide(self.slideAlly)
  addSlide(self.slideFoe)
  if not self.slideAlly then add(self:allyFocus()) end
  if not self.slideFoe then add(self:foeFocus()) end
  if top and seen[top] then
    for i, index in ipairs(order) do
      if index == top then
        table.remove(order, i)
        break
      end
    end
    order[#order + 1] = top
  end
  return order
end

-- The 6-member party list's icon registry is present. Without it,
-- PartyMenu.drawIcon / PokemonIcon.draw no-op and we use the cached sheet.
local function partyMenuIconsReady(game)
  local icons = game and game.data and game.data.icons
  if type(icons) ~= "table" then return false end
  return icons.icons ~= nil or icons.bySpecies ~= nil
      or icons.byDex ~= nil or icons.species ~= nil
end

-- Engine party-menu painter (OBP bake + frame/mirror). Gen 2's drawIcon is
-- a method on a menu instance, so Gold falls through to the bag sheet.
local function drawPartyMenuIcon(self, battler, x, y)
  if not (engine and love and love.graphics) then return false end
  -- Gold's drawIcon is a menu method, and Gen 3 has no Game Boy party menu
  -- at all (its icons are Battlefield.gen3Icon's, drawn by drawGen3).
  local generation = Gen.generation(self.game)
  if generation == 2 or generation == 3 then return false end
  if not partyMenuIconsReady(self.game) then return false end
  local mon = battler and battler.mon
  if type(mon) ~= "table" or type(mon.species) ~= "string"
      or mon.species == "" then
    return false
  end
  local species = mon.species
  local movie = self.evolving
  if movie and movie.mon == mon then
    species = EvolveFx.picSpecies(movie) or species
  end
  local hp = math.floor(tonumber(mon.hp) or 0)
  local maxHp = math.floor(tonumber(mon.maxHp or (mon.stats and mon.stats.hp)) or 0)
  if hp < 0 then hp = 0 end
  if maxHp < 1 then maxHp = 1 end
  if hp > maxHp then hp = maxHp end
  love.graphics.setColor(1, 1, 1, 1)
  local PokemonIcon = engine.PokemonIcon
  if PokemonIcon and PokemonIcon.draw then
    local ok, drawn = pcall(PokemonIcon.draw, self.game, {
      species = species,
      hp = hp,
      maxHp = maxHp,
    }, x, y, { selected = false, counter = 0 })
    if ok and drawn == true then return true end
  end
  local PartyMenu = engine.PartyMenu
  if PartyMenu and type(PartyMenu.drawIcon) == "function" then
    local ok = pcall(PartyMenu.drawIcon, self.game, {
      species = species,
      hp = hp,
      stats = { hp = maxHp },
    }, x, y, false, 0)
    if ok then return true end
  end
  return false
end

-- 16×N bag-icon sheet: paint frame 0 at native size. Do not squash the
-- stack into a square (Battlefield's iconFrameQuad rule).
local function drawBagIcon(img, x, y)
  if not img then return false end
  local g = love and love.graphics
  if not (g and g.draw) then return false end
  love.graphics.setColor(1, 1, 1, 1)
  if img.setFilter then pcall(function() img:setFilter("nearest", "nearest") end) end
  local sw, sh = STRIP_ICON, STRIP_ICON
  local ok, w, h = pcall(img.getDimensions, img)
  if ok and type(w) == "number" and w > 0 then sw, sh = w, h end
  if sh > STRIP_ICON and sw >= STRIP_ICON and g.newQuad then
    local qok, quad = pcall(g.newQuad, 0, 0, STRIP_ICON, STRIP_ICON, sw, sh)
    if qok and quad then
      pcall(g.draw, img, quad, x, y)
      return true
    end
  end
  if g.setScissor and (sw > STRIP_ICON or sh > STRIP_ICON) then
    ClassicBattle.setPageScissor(x, y, STRIP_ICON, STRIP_ICON)
    pcall(g.draw, img, x, y)
    g.setScissor()
    return true
  end
  pcall(g.draw, img, x, y)
  return true
end

-- Side-rail portrait: party-menu bag icon, never battler.sprite (56×56
-- stage art). Letter is only for a missing ROM cache.
local function drawStripIcon(self, index, x, y)
  local battler = self:shownBattlerAt(index)
  if drawPartyMenuIcon(self, battler, x, y) then return end
  local icon = self:stripIconImage(index)
  if drawBagIcon(icon, x, y) then return end
  local Font = engine.Font
  local letter = "?"
  if battler and battler.name and battler.name ~= "" then
    letter = battler.name:sub(1, 1):upper()
  end
  love.graphics.setColor(0, 0, 0, 1)
  Font.draw(letter, x + 4, y + 4)
end

local function drawSideStrip(self, seats, left, focused)
  if not seats or #seats == 0 then return end
  local Font = engine.Font
  local g = love and love.graphics
  -- Start below the foe HUD row so strip icons do not sit under the name box.
  local top = left and 48 or 8
  local x = left and 0 or (160 - STRIP_ICON)
  -- Solid white rail behind the icons so a wide stage pic cannot show
  -- through (strips draw after pics, but translucent / sparse sprites still
  -- read as muddy without a paper backing).
  local h = #seats * STRIP_ICON + math.max(0, #seats - 1) * 2
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.rectangle("fill", x, top, STRIP_ICON, h)
  local focusY = nil
  for i, index in ipairs(seats) do
    local y = top + (i - 1) * (STRIP_ICON + 2)
    drawStripIcon(self, index, x, y)
    if index == focused then focusY = y end
  end
  -- Arrow on the seat that is (or is sliding to be) the center pair —
  -- the current target while "Attack who?" is up.
  if focusY == nil then return end
  love.graphics.setColor(0, 0, 0, 1)
  local ay = focusY + math.floor((STRIP_ICON - 8) / 2)
  if left then
    local ax = x + STRIP_ICON
    if g and g.push and g.scale then
      g.push()
      g.translate(ax + 8, ay)
      g.scale(-1, 1)
      Font.drawCode(0xED, 0, 0)
      g.pop()
    else
      Font.drawCode(0xED, ax, ay)
    end
  else
    Font.drawCode(0xED, x - 8, ay)
  end
end

function M:drawField()
  local hideFoes = self:showingTrainer()
  local introHide = self.introHide

  for _, index in ipairs(self:paintOrder()) do
    local slot = self.sim:slot(index)
    local battler = self:shownBattlerAt(index)
    local theirs = self:foeSide(index)
    local sinking = self:sinkingAt(index)
    local sprite = (sinking and sinking.battler and sinking.battler.sprite)
      or (battler and battler.sprite)
    sprite = self:evolveDrawSprite(battler, sprite)
    local x, y, scale = self:picOriginFor(index, sprite)
    local hideIntro = introHide and introHide[index]
    if sprite and x and not (hideFoes and theirs)
       and not (theirs and self.foePicHidden)
       and not (self.vanishFlow and self.vanishFlow[index])
       and not hideIntro then
      if sinking then
        love.graphics.setColor(1, 1, 1, 1)
        pcall(drawSinking, sprite, x, y, sinking.frames, scale)
      elseif not hidden(slot, battler) then
        local gs = self:growInScale(index)
        if gs == 0 then
          -- Ball beat: blank until the first grow stage.
        else
          local drawScale = scale
          local dx, dy = x, y
          if gs then
            drawScale = scale * gs
            local sw, sh = 56, 56
            local ok, w, h = pcall(sprite.getDimensions, sprite)
            if ok and type(w) == "number" then sw, sh = w, h end
            -- Feet + horizontal centre pinned (BattleState AnimateSendingOutMon).
            dx = x + sw * scale * (1 - gs) / 2
            if not theirs then
              local inset = ALLY_FOOT_INSET
              if inset > sh - 8 then inset = 0 end
              dy = FIELD_FLOOR - (sh - inset) * drawScale
            else
              dy = y + sh * scale * (1 - gs)
            end
          end
          love.graphics.setColor(1, 1, 1, 1)
          love.graphics.draw(sprite, dx, dy, 0, drawScale, drawScale)
        end
      end
    end
  end
  if self:showingTrainer() and self.trainerPic then
    love.graphics.setColor(1, 1, 1, 1)
    local ok = pcall(love.graphics.draw, self.trainerPic, 100, 0)
    if not ok then self.trainerPic = nil end
  end
  -- Gold's sky (MediatedBattle.weatherOfLine2) over the stage and under the
  -- strips and readouts, by the arena's painter at the page's scale -- the
  -- 1v1 classic page's reading.  The arena paints its own (Battlefield.draw).
  if self.weatherShown and not self.gen3 and Gen.generation(self.game) == 2 then
    pcall(Battlefield.drawWeather, self.weatherShown, 0, 0, 160, 96,
      self.frame or 0, 0.4)
  end
  -- Strips after stage pics so a wide foe/ally sprite cannot cover an icon
  -- or its focus arrow when they share the edge. Every living seat, with
  -- the arrow on the one that is (or is becoming) the center pair.
  local allyFocus = self:desiredAllyFocus()
  local foeFocus = self:desiredFoeFocus()
  drawSideStrip(self, self:stripSeats(false), true, allyFocus)
  drawSideStrip(self, self:stripSeats(true), false, foeFocus)
  self:drawEvolveCenterClassic()
  local Font = engine.Font
  if foeFocus then
    local battler = self:shownBattlerAt(foeFocus)
    local slot = self.sim:slot(foeFocus)
    if battler and not hidden(slot, battler)
       and not (introHide and introHide[foeFocus]) then
      Font.drawBox(FOE_HUD.tx, FOE_HUD.ty, FOE_HUD.tw, FOE_HUD.th)
      drawReadout(self, battler, FOE_HUD, 1, foeFocus == self.mine)
    end
  end
  if allyFocus then
    local battler = self:shownBattlerAt(allyFocus)
    local slot = self.sim:slot(allyFocus)
    if battler and not hidden(slot, battler)
       and not (introHide and introHide[allyFocus]) then
      Font.drawBox(ALLY_HUD.tx, ALLY_HUD.ty, ALLY_HUD.tw, ALLY_HUD.th)
      drawReadout(self, battler, ALLY_HUD, 1, allyFocus == self.mine, true)
    end
  end
  -- After the HUD boxes so a plate cannot cover the remaining-party row.
  self:drawRemainingBalls()
  self:drawIntroBalls()
end

-- Live remaining-party chrome for classic fights (not the two-second intro
-- row). Every opposing party flattens onto one row under the foe plate
-- (max 6, identity-deduped). Theatre already draws roster chips; wild
-- has none.
function M:drawRemainingBalls()
  if self.introBalls then return end
  if self:usesBattlefield() then return end
  if not ClassicBattle.wantsFoeBalls(self.mode) then return end
  local BS = engine and engine.BattleState
  -- Every opposing party on one row under the foe plate (see
  -- ClassicBattle.FOE_BALL_*). Stacking a row per trainer walked the
  -- balls into the foe pic and the ally HUD.
  local combined
  local seen = {}
  for _, slot in ipairs((self.sim and self.sim.slots) or {}) do
    if self:foeSide(slot.index) and slot.party and not seen[slot.party] then
      seen[slot.party] = true
      combined = ClassicBattle.appendRoster(combined, slot.party)
    end
  end
  if not combined then return end
  if love and love.graphics then love.graphics.setColor(1, 1, 1, 1) end
  ClassicBattle.drawBallRow(BS, combined,
    ClassicBattle.FOE_BALL_X, ClassicBattle.FOE_BALL_Y, ClassicBattle.FOE_BALL_DX)
end

-- Party ball chrome under the opening appear line (both humans' parties).
-- Trainer theatrical also draws the foe party row (classic top-left).
-- Positions approximate classic player row + a second row for the partner.
function M:drawIntroBalls()
  if not self.introBalls then return end
  local BS = engine and engine.BattleState
  if not (BS and BS.drawBallRow and love and love.graphics) then return end
  local mySlot = self:mySlot()
  local partner = self:partnerOf(mySlot)
  love.graphics.setColor(1, 1, 1, 1)
  if self:usesTrainerIntro() then
    local foeParty = self:foeIntroParty()
    if foeParty then
      pcall(BS.drawBallRow, BS, foeParty, 64, 16, -8)
    end
  end
  if mySlot and mySlot.party then
    pcall(BS.drawBallRow, BS, mySlot.party, 88, 80, 8)
  end
  if partner and partner.party then
    pcall(BS.drawBallRow, BS, partner.party, 88, 64, 8)
  end
end

-- This screen resolves its own colours.
--
-- Every pixel on it is already palette-correct: the pictures come out of the
-- engine's cache with their species palette applied, and the boxes and glyphs
-- are the engine's own. So the colourising display modes are told to leave the
-- surface alone rather than remap what is already right -- the same opt-out
-- WideBattle takes. Without it the same battle renders differently from one
-- instance to the next depending on which display mode each player picked,
-- which is exactly what two side-by-side clients showed.
-- **The rect is in the RECEIVING generation's space, which is not the space
-- this screen draws in.** MediatedBattle's twin of this function carries the
-- full note: Gen 1 zone rects are the widened UI canvas' own coordinates, and
-- Gold's are always 160x144 screen space whatever the state drew
-- (`Game2:blitZones` scales by `w/160, h/144` before it scissors). A 640-wide
-- rect on Gold means 4x the window, and only rendered correctly because that
-- clamps back to the window -- while still forcing every frame onto the
-- present-canvas path.
function M:zones()
  local w, h = 160, 144
  if self.uiSize and self:generation() ~= 2 then
    local ok, aw, ah = pcall(self.uiSize, self)
    if ok and type(aw) == "number" and type(ah) == "number" then
      w, h = aw, ah
    end
  end
  return { { colors = false, x = 0, y = 0, w = w, h = h } }
end

-- Gen1 hard-cut onto the top-down Battlefield theatre. Gen2 keeps the
-- guild-focus classic stage (STAGE_*/strips) entirely.
function M:usesBattlefield()
  if self.classicUi then return false end
  return Battlefield.enabled(self.game) and true or false
end

function M:isWideBattleLayout()
  return self:usesBattlefield()
end

function M:uiSize()
  if self:usesBattlefield() then
    return Battlefield.WIDTH, Battlefield.HEIGHT
  end
  -- Gen 3's classic page is the GBA canvas.
  if self.gen3 then return Config.GEN3_SCREEN_W or 240, Config.GEN3_SCREEN_H or 160 end
  return 160, 144
end

function M:wantsFillScale()
  -- Gen 3 has no widened render surface to ask for: the arena is painted in
  -- window space from drawWidescreen instead (Gold's delivery).
  if self.gen3 then return false end
  return self:usesBattlefield()
end

-- White letterbox voids so arena edges match the surround (same habit as
-- engine BattleState) -- on the **classic** stage, which is a white 160×144
-- canvas the paper shade matches exactly. Harmless on the classic Gen2 path.
--
-- How the flag is read, because it decides how it can be answered: the
-- presenter walks the whole state stack top-down once a frame looking for any
-- state whose `letterboxWhite` is truthy, and fills the voids with
-- `PaletteFX.paperShade` when it finds one (engine
-- src/render/Renderer.lua:809-830). It is a plain field read and never a
-- call -- so a screen that wants a different answer per display mode has to
-- shadow the class default on the instance, which is what `refreshLetterbox`
-- below does.
--
-- The arena is not a white canvas. It is edge-to-edge art with its own dark
-- chrome, and in SGB mode the paper shade is an off-white pink -- so the
-- surround read as the overworld's paper bleeding into the theatre, which is
-- the leak this fixes. MediatedBattle simply never sets the flag (see the
-- `isOpaque` comment in its state table) and gets the engine default, black;
-- this screen cannot, because Gen 2 still runs the classic stage through the
-- same object.
M.letterboxWhite = true

-- Put the flag where the display mode says it belongs. One generation lookup,
-- idempotent, so it can run on the way in and on every update -- the mode can
-- move under a hot reload, and the presenter would keep reading a stale answer
-- off the instance forever otherwise.
function M:refreshLetterbox()
  local ok, wide = pcall(self.usesBattlefield, self)
  if not ok then return end
  -- `false` rather than nil: nil falls back through `__index` to the class
  -- default above and paints paper round the arena again.
  self.letterboxWhite = not wide
end

-- ------- Battlefield theatre helpers (Gen1 only)

local BATTLEFIELD_BUBBLE_LIFE = 90
-- Classic message/command chrome lives in the bottom ~48px of 160×144
-- (Font.drawBox tile row 12 → y=96). Mapped into MENU_BAND on the wide canvas.
local CLASSIC_MENU_TOP = 96
local CLASSIC_MENU_H = 48

local function battlefieldFrame(self)
  if type(self.frame) == "number" then return self.frame end
  if love and love.timer and love.timer.getTime then
    return love.timer.getTime() * 60
  end
  return 0
end

local function moveNameFromBattleText(text)
  if type(text) ~= "string" then return nil end
  -- Read with the referee's name marks out and its row breaks as spaces
  -- (Mediated.plainLine, K17 / K18): every pattern below spans a space.
  text = Mediated.plainLine(text)
  -- A disobedient monster's own pick (docs/plans/gen12-referee-fidelity.md):
  -- both Gen 1 / Gen 2 referees say the cart's "<MON> used instead, <MOVE>"
  -- (pokered _UsedInsteadText, pokecrystal UsedInsteadText).  "instead," is
  -- part of the sentence, not of the move -- read past it first, wherever the
  -- page broke the line (`%s` spans the newline), so the shout is the move and
  -- keys the same as the anim row's.
  text = text:gsub("([Uu]sed)%s+[Ii]nstead,%s*", "%1\n")
  -- Gold's player item line is ItemUsedText, "<PLAYER> used the <ITEM>."
  -- (pokegold data/text/common_3.asm _ItemUsedText; BattleSim2 Turn's item
  -- branch): "the" and the closing "." are the sentence's, not the item's --
  -- read past the one wherever the page broke the line, as "instead," is,
  -- and drop the other below.  Lower-case "the" is the line's own word; no
  -- move or item name starts with one.
  local itemUsed = false
  text = text:gsub("([Uu]sed)%s+the%s+", function(used)
    itemUsed = true
    return used .. "\n"
  end)
  local move = text:match("[Uu]sed\n([^\n!]+)")
    or text:match("[Uu]sed%s+([^\n!]+)")
  if not move then return nil end
  -- The computer's item line names the monster it was used on (pokered
  -- AIBattleUseItemText, the Red referee's "<TRAINER> used <ITEM> on
  -- <MON>!", wave 5; pokegold _EnemyUsedOnText, the Gold referee's the
  -- same): the shout is the item.  Lower-case "on" is the line's own word --
  -- no move or item name spells one.
  move = move:gsub("%s+on%s+.*$", "")
  move = move:gsub("^%s+", ""):gsub("%s+$", "")
  -- ItemUsedText's own full stop: one, so GUARD SPEC.'s ("used the GUARD
  -- SPEC..") keeps the item's.
  if itemUsed then move = move:gsub("%.$", "") end
  if move == "" then return nil end
  return move
end
-- For the suites: the move a battle line names, or nil.
M.moveNameFromBattleText = moveNameFromBattleText

-- Soft roster / self look lookup. Never throws; missing exports just omit
-- the walk sheet (Battlefield draws a silhouette).
local function exportPlayers()
  local ok, list = pcall(function()
    if mod.exports and type(mod.exports.players) == "function" then
      return mod.exports.players()
    end
  end)
  if ok and type(list) == "table" then return list end
  return nil
end

local function selfLookId()
  local ok, id = pcall(function()
    if mod.exports and type(mod.exports.myLook) == "function" then
      return mod.exports.myLook()
    end
  end)
  if ok and type(id) == "string" and id ~= "" then return id end
  ok, id = pcall(function()
    local chosen = mod.save and mod.save.get and mod.save:get("sprite")
    if type(chosen) ~= "string" or chosen == "" then
      chosen = mod.options and mod.options.get and mod.options:get("sprite")
    end
    return chosen
  end)
  if ok and type(id) == "string" and id ~= "" then return id end
  return nil
end

local function ownerLookId(ownerId, selfId)
  if ownerId == nil then return nil end
  if selfId ~= nil and ownerId == selfId then return selfLookId() end
  local players = exportPlayers()
  if not players then return nil end
  for _, p in ipairs(players) do
    if p and p.id == ownerId and type(p.sprite) == "string" and p.sprite ~= "" then
      return p.sprite
    end
  end
  -- Roster may be a map keyed by id.
  local row = players[ownerId]
  if row and type(row.sprite) == "string" and row.sprite ~= "" then
    return row.sprite
  end
  return nil
end

-- ------- trainer class → overworld walk sheet
--
-- Moved to `Gen.trainerWalkSpriteId` (src/Gen.lua), because the solo screen
-- asks the same question: `MediatedBattle:battlefieldCtx` needs the NPC
-- trainer's walk sheet for a `coop_npc` fight, and it cannot require this
-- module without closing a cycle. The vote-over-map-objects walk and the
-- generic fallbacks live there unchanged; see that header for why the mapping
-- has to be read out of `data.maps` rather than written down.
local function trainerWalkSpriteId(trainer, game)
  return Gen.trainerWalkSpriteId(trainer, game)
end

-- Resolve a battle FRONT pic for the field (not the bag-icon sheet — those
-- are 16×N and smash when stretched). Ally battlers hold backs in classic
-- co-op; the arena wants the front for both sides. Cached on the sim slot.
local function seatFrontFor(self, slot, battler)
  if not battler then return nil end
  local mon = battler.mon
  local species = mon and mon.species
  local movie = self.evolving
  if movie and movie.mon == mon then
    species = EvolveFx.picSpecies(movie) or species
    local hit = EvolveFx.formCacheGet(movie, "front", species)
    if hit ~= nil then return hit or nil end
  end
  if slot and slot._bfFront ~= nil and slot._bfFrontSpecies == species then
    local cached = slot._bfFront
    return (cached ~= false) and cached or nil
  end
  local resolved = nil
  local eng = engine
  local data = self.game and self.game.data
  local save = self.game and self.game.save
  -- Gen 3: the cart's own 64x64 front, through Battlefield's Gen 3 section
  -- (a species number for a Transform / an evolution movie's frame, else the
  -- mon itself -- Spinda's spots and a shiny read the personality).
  if self.gen3 then
    local sp = (slot and slot.transformId) or species
    resolved = self:gen3Front(battler, sp)
    if not resolved then resolved = battler.sprite end
    if movie and movie.mon == mon then
      EvolveFx.formCachePut(movie, "front", species, resolved)
    end
    if slot then
      slot._bfFront = resolved or false
      slot._bfFrontSpecies = species
    end
    return resolved
  end
  -- The one genuinely generation-shaped source the theatre needs. On Gen 1,
  -- makeBattler(..., isPlayer=false) loads the species front with palette; that
  -- module does not exist on Gold, which keeps the front path on the species
  -- record itself (`def.spriteFront`, what `src/ui/gen2/BattleState.lua:pic`
  -- reads). MediatedBattle's `seatFront` is the twin of this branch and carries
  -- the fuller note on what the Gold arm deliberately does not reproduce.
  -- A sprite mod's own art first (issue #115), at its own size; nil with no
  -- such mod, and the vanilla ladder below runs as before.
  resolved = MonArt.arenaPic(species, {
    side = "front", mon = (mon and mon.species == species) and mon or nil,
    data = data,
    shiny = (mon and mon.species == species and mon.shiny ~= nil)
      and (mon.shiny and true or false) or nil,
  })
  if resolved then
    -- the sprite mod drew it
  elseif Gen.generation(self.game) == 2 then
    local def = data and type(data.pokemon) == "table" and species
      and data.pokemon[species] or nil
    local path = type(def) == "table" and def.spriteFront or nil
    if type(path) == "string" and path ~= "" then
      -- Baked, not loaded raw -- see `Battlefield.gen2FrontImage`, which also
      -- raises `pokemon.sprite` so a battle-sprite mod reaches this seat.
      local shiny = (mon and mon.shiny) and true or false
      resolved = Battlefield.gen2FrontImage(self.game, species, path, shiny, mon)
      if not resolved then
        local ok, img = pcall(function()
          local Assets = require("src.render.Assets")
          if Assets and Assets.image then return Assets.image(path) end
          return love.graphics.newImage(path)
        end)
        if ok and img then resolved = img end
      end
    end
  elseif eng and eng.BattleState and eng.BattleState.makeBattler and mon and data then
    local probeMon = mon
    if species and species ~= mon.species then
      probeMon = {
        species = species,
        nickname = mon.nickname,
        level = mon.level or 1,
        hp = mon.hp or 1,
        stats = mon.stats or { hp = 1 },
        moves = mon.moves or { { id = "TACKLE", pp = 1 } },
        dvs = mon.dvs,
        shiny = mon.shiny,
      }
    end
    local ok, probe = pcall(eng.BattleState.makeBattler, data, probeMon, false, save)
    if ok and probe and probe.sprite then resolved = probe.sprite end
  end
  -- Fall back to whatever the live battler already holds (may be a back).
  if not resolved then resolved = battler.sprite end
  if movie and movie.mon == mon then
    EvolveFx.formCachePut(movie, "front", species, resolved)
  end
  if slot then
    slot._bfFront = resolved or false
    slot._bfFrontSpecies = species
  end
  return resolved
end

-- Classic 160x144 pic swap during the movie. Battlefield goes through
-- seatFrontFor (species key already follows picSpecies); this is the back/front
-- the GB stage draws from battler.sprite. Lazy: the into pic is probed the
-- first time the flash wants it, so a missing ROM still plays the text movie.
function M:evolveDrawSprite(battler, fallback)
  local movie = self.evolving
  if not (movie and battler and battler.mon == movie.mon) then
    return fallback
  end
  local species = EvolveFx.picSpecies(movie)
  local hit = EvolveFx.formCacheGet(movie, "front", species)
  if hit ~= nil then return hit or fallback end
  if species == movie.into then
    if movie.newSprite == nil then
      local fake = {
        mon = {
          species = movie.into,
          shiny = movie.mon and movie.mon.shiny,
          level = movie.mon and movie.mon.level,
        },
      }
      movie.newSprite = seatFrontFor(self, nil, fake) or false
      EvolveFx.formCachePut(movie, "front", movie.into, movie.newSprite)
    end
    if movie.newSprite then return movie.newSprite end
  end
  return movie.oldSprite or fallback
end

-- Resolve a party bag icon to a cached Image on the sim slot (once per
-- species). Classic side strips prefer this (or PartyMenu.drawIcon) over
-- the 56×56 stage pic; Battlefield still uses it as a last-resort fallback.
function seatIconFor(self, slot, battler)
  if not battler then return nil end
  local mon = battler.mon
  local species = mon and mon.species
  local movie = self.evolving
  if movie and movie.mon == mon then
    species = EvolveFx.picSpecies(movie) or species
    local hit = EvolveFx.formCacheGet(movie, "icon", species)
    if hit ~= nil then return hit or nil end
  end
  if slot and slot._bfIcon ~= nil and slot._bfIconSpecies == species then
    local cached = slot._bfIcon
    return (cached ~= false) and cached or nil
  end
  local resolved = nil
  local eng = engine
  local Sprites = eng and eng.Sprites
  local data = self.game and self.game.data
  -- Gen 3: the engine's party-icon record itself (Battlefield animates it).
  if self.gen3 then
    resolved = self:gen3Icon(battler, species)
  elseif Sprites and Sprites.iconPath and mon and data then
    local path = nil
    local iconSpecies = species or mon.species
    pcall(function()
      local icons = data.icons
      local def = data.pokemon and data.pokemon[iconSpecies]
      local entry = (icons and icons.bySpecies and icons.bySpecies[iconSpecies])
        or (def and def.icon)
      local name
      if type(entry) == "string" then
        name = entry
        path = icons and icons.icons and icons.icons[entry]
      elseif type(entry) == "table" then
        path = entry.image
      end
      if not path and def and def.dex and icons and icons.byDex then
        name = icons.byDex[def.dex]
        path = name and icons.icons and icons.icons[name]
      end
      path = Sprites.iconPath(data, mon, path, { name = name })
    end)
    if type(path) == "string" and path ~= "" then
      local ok, img = pcall(function()
        if love and love.graphics and love.graphics.newImage then
          return love.graphics.newImage(path)
        end
        return nil
      end)
      if ok and img then resolved = img end
    end
  end
  if movie and movie.mon == mon then
    EvolveFx.formCachePut(movie, "icon", species, resolved)
  end
  if slot then
    slot._bfIcon = resolved or false
    slot._bfIconSpecies = species
  end
  return resolved
end

-- Party-menu bag icon for a side-strip seat. Never the 56×56 stage pic
-- on `battler.sprite` — that is what the center pair draws.
function M:stripIconImage(index)
  local battler = self:shownBattlerAt(index)
  local slot = self.sim and self.sim.slot and self.sim:slot(index)
  return seatIconFor(self, slot, battler)
end

-- The same battle FRONT pic the arena draws, for a monster that is NOT on the
-- field: the party rows the POKeMON panel previews beside its list.
--
-- Its own cache, on the screen rather than on a sim slot. `seatFrontFor` keys
-- its cache by the species standing in that slot, which is right for a seat
-- and wrong for a bench walk -- six monsters through one slot would evict on
-- every row and reload the art every frame. Species plus shiny is what changes
-- the pic, so that is the key.
local function partyFrontFor(self, mon)
  if type(mon) ~= "table" then return nil end
  local species = mon.species
  if species == nil then return nil end
  if self.gen3 then
    local ok, pic = pcall(Battlefield.gen3Front, mon)
    return ok and pic or nil
  end
  local key = tostring(species) .. (mon.shiny and "*" or "")
  local cache = self._bfPartyFronts
  if not cache then
    cache = {}
    self._bfPartyFronts = cache
  end
  local hit = cache[key]
  if hit == nil then
    -- No slot: nothing here belongs to a field seat, so nothing may write
    -- into a seat's cache either.
    hit = seatFrontFor(self, nil, { mon = mon }) or false
    cache[key] = hit
  end
  return hit or nil
end

-- One classic full-page picker row from a party / bench mon. Front pic is
-- the battle FRONT (foe-stage art); the list icon is the start-menu bag
-- sprite. Types and exp come off the species def / save mon, never invented.
--
-- `shownHp` is the plate's display clock when this mon is the one draining
-- on the field. Faint stays on truth hp so a bar still crawling to 0 is
-- not already FNT in the list.
local function classicPickerRow(self, mon, label, shownHp)
  if type(mon) ~= "table" then return nil end
  local data = self.game and self.game.data
  local pokemon = (data and data.pokemon) or {}
  local def = pokemon[mon.species]
  local truth = tonumber(mon.hp)
  local hp = tonumber(shownHp)
  if hp == nil then hp = tonumber(mon.shownHp) end
  if hp == nil then hp = tonumber(mon.shownHP) end
  if hp == nil then hp = truth end
  local maxHp = tonumber(mon.maxHp)
    or (type(mon.stats) == "table" and tonumber(mon.stats.hp))
  return {
    label = tostring(label or mon.nickname or (def and def.name)
      or mon.species or "?"),
    level = mon.level,
    status = mon.status,
    hp = hp,
    maxHp = maxHp,
    types = ClassicBattle.typeNames(def, engine and engine.TypeChart),
    expFrac = expFraction(self.game, mon),
    fainted = (truth or 0) <= 0,
    front = partyFrontFor(self, mon),
    icon = seatIconFor(self, nil, { mon = mon }),
    species = mon.species,
    hpForIcon = hp,
    maxHpForIcon = maxHp,
  }
end


function M:evolveCenterFront()
  local movie = self.evolving
  if not (movie and movie.center) then return nil end
  local species = EvolveFx.picSpecies(movie)
  if species == nil then return nil end
  local hit = EvolveFx.formCacheGet(movie, "front", species)
  if hit ~= nil then return hit or nil end
  local stub = {
    species = species,
    shiny = movie.mon and movie.mon.shiny,
    level = movie.mon and movie.mon.level,
  }
  local resolved = partyFrontFor(self, stub)
  EvolveFx.formCachePut(movie, "front", species, resolved)
  return resolved
end

function M:evolveCenterCtx()
  local movie = self.evolving
  if not (movie and movie.center) then return nil end
  local front = self:evolveCenterFront()
  if not front then return nil end
  return { front = front, flash = EvolveFx.flashPulse(movie) }
end

function M:drawEvolveCenterClassic()
  local movie = self.evolving
  if not (movie and movie.center) or not love then return end
  local sprite = self:evolveCenterFront()
  if not sprite then return end
  local ok, iw, ih = pcall(sprite.getDimensions, sprite)
  iw = (ok and type(iw) == "number" and iw) or 56
  ih = (ok and type(ih) == "number" and ih) or 56
  local x = math.floor((160 - iw) / 2)
  local y = math.floor((96 - ih) / 2)
  love.graphics.setColor(1, 1, 1, 1)
  pcall(love.graphics.draw, sprite, x, y)
end

function M:ensureBattlefieldLoaded()
  if self.battlefieldLoaded then return end
  self.battlefieldLoaded = true
  pcall(Battlefield.reloadArena)
  pcall(Battlefield.load, mod)
end

-- Living active field seats for one side (viewer-relative), for Battlefield.
--
-- A seat that is *sinking* is still a seat. `startFaint` raises
-- `displayFainted` before the fall so the classic stage can hand the pic to
-- `drawSinking`, which means `hidden` answers yes for the whole of a sink --
-- and on the arena, where the fall is an fx entry against the seat rather than
-- a separate draw call, that took the monster off the field a beat before it
-- fell. The two paths never both draw it: `drawField` is the classic stage and
-- `Battlefield.draw` is this one, so there is no sink offset applied twice.
function M:battlefieldSeats(theirs)
  local out = {}
  if not self.sim then return out end
  local introHide = self.introHide
  for _, slot in ipairs(self.sim.slots or {}) do
    if self:foeSide(slot.index) == (theirs and true or false) then
      local battler = self:shownBattlerAt(slot.index)
      local sinking = self:sinkingAt(slot.index)
      local falling = sinking ~= nil and battler ~= nil and not slot.gone
        and sinking.battler == battler
      if (falling or not hidden(slot, battler))
         and not (introHide and introHide[slot.index]) then
        local mon = battler.mon or {}
        -- The exp strip belongs to *this client's own seat* and no other, for
        -- the plainest reason: `gainExp` returns early on any slot but
        -- `self.mine`, so it is the only seat whose clocks are ever moved. A
        -- foe never earns exp at all; a partner earns it on their own client,
        -- where it is their own seat. Seeding the partner's plate here bought
        -- a strip that then sat frozen for the whole battle -- an empty trough
        -- over a monster that had just levelled, which reads as a bug rather
        -- than as the absence of information it actually is.
        --
        -- Both other seats pass neither field, which is `plateModel`'s
        -- documented no-data state: no strip, and a level pill printed from
        -- the real level -- which for a partner is the *live* level, so their
        -- pill is right the moment their mon levels instead of trailing a
        -- clock nothing on this client advances.
        --
        -- Seeded here, on first sight, because this is where a battler is
        -- first *noted* by the display: `seedExpClock` only ever fills a nil,
        -- so a strip mid-fill is never disturbed by a draw.
        local expFrac, shownLevel
        if not theirs and self:isMine(slot.index) then
          self:seedExpClock(battler)
          expFrac = battler.shownExpFrac
          shownLevel = battler.shownLevel
        end
        out[#out + 1] = {
          index = slot.index,
          name = battler.name or mon.nickname or mon.species or "?",
          level = mon.level or 1,
          -- The seat HP contract (see Battlefield.cardModel): `hp` is the sim's
          -- truth and `shownHp` is the display clock the bar is drawn from. The
          -- gap between them *is* the drain, and passing the clock as both left
          -- the arena unable to tell a bar mid-fall from a monster that really
          -- had that much left.
          hp = mon.hp or 0,
          shownHp = displayHP(battler),
          -- `stats.hp` is where a co-op mon keeps its maximum (`startDrain`
          -- reads the same field); `maxHp` is the mediated sheet's spelling and
          -- is honoured first for a battler built from one. Falling through to
          -- `mon.hp` last -- the current number -- is a full bar whatever has
          -- happened, which is why the plates never moved before the display
          -- clock was split out.
          maxHp = mon.maxHp or (mon.stats and mon.stats.hp) or mon.hp or 1,
          status = mon.status,
          confused = (battler.confusedTurns or 0) > 0,
          species = mon.species,
          -- Display clocks, not truth: the strip trails `mon.exp` and the
          -- pill trails `mon.level` for exactly as long as a queued fill
          -- takes to play (see `startExpFill`).
          expFrac = expFrac,
          shownLevel = shownLevel,
          icon = seatIconFor(self, slot, battler),
          front = seatFrontFor(self, slot, battler),
          acting = (self.acting == slot.index)
            or (self.anim and self.anim.from == slot.index) or false,
        }
        -- Gen 3's field state on the seat: the substitute doll, Castform's
        -- form, a floater's lift (nil off Gen 3).
        if self.gen3 then self:gen3Seat(out[#out], slot, battler) end
        -- Whose monster it is, where one side has two trainers on it: a solo
        -- double's pair, and the partner beside us (Battlefield.plateModel's
        -- `owner`; nil everywhere else, which draws the plate as it was).
        out[#out].owner = self:seatOwnerLabel3(slot.index)
      end
    end
  end
  return out
end

function M:battlefieldAllyHumans()
  local humans = {}
  local mine = self:mySlot()
  if not mine then return humans end
  local mySide = mine.side
  -- One figure per player, not per seat: a solo double's two seats are one
  -- trainer behind two monsters, the ally-side mirror of the NPC shape below
  -- (Battlefield's count-driven layout stacks the figure apart from the
  -- pair when the counts differ). Co-op owners are all distinct, so this
  -- never folds two of theirs together.
  local seen = {}
  for _, slot in ipairs((self.sim and self.sim.slots) or {}) do
    if slot.side == mySide and slot.owner ~= nil and not slot.gone
       and not seen[slot.owner] then
      seen[slot.owner] = true
      -- Prefer self first, then partner, in seat order otherwise.
      humans[#humans + 1] = {
        id = slot.owner,
        name = slot.name,
        spriteId = ownerLookId(slot.owner, self.selfId),
        -- The roster chip's party. **No wire needed on this screen**: a co-op
        -- fight hands every client every seat's party at construction
        -- (`Coop.lua` unpacks each `slot.party` before `CoopBattle.new`),
        -- because all four of them are replaying one host's events and a
        -- replay needs the sheets. So the chip reads the live table the sim is
        -- fighting with -- which is also why it never lags: a faint writes hp
        -- on that table, and the next frame draws it.
        party = slot.party,
        _mine = self:isMine(slot.index),
      }
      -- Gen 3 maps a player's OW graphic through their version and gender
      -- (contract C3).
      if self.gen3 then self:gen3HumanLook(humans[#humans]) end
    end
  end
  table.sort(humans, function(a, b)
    if a._mine ~= b._mine then return a._mine end
    return tostring(a.id) < tostring(b.id)
  end)
  for _, h in ipairs(humans) do h._mine = nil end
  -- A solo double's partner stands beside the player, second -- the seat
  -- order of side a (pret battler 0 the player's, battler 2 his) -- with his
  -- own party on his chip (`npcHuman3`).
  local partner = self.partner3
  if partner and self.soloDouble then
    local slot = self.sim and self.sim:slot(partner.slot)
    if slot and slot.side == mySide and not slot.gone then
      humans[#humans + 1] = self:npcHuman3("partner", partner.trainer, partner.label,
        slot.party)
    end
  end
  return humans
end

-- One computer trainer on a Gen 3 solo double's field, the shape the arena
-- places (`battlefieldFoeHumans`' NPC entry): its own party for the chip,
-- `trainerKey3` -- "a" / "b" / "partner", which seats it stands behind
-- (`seatTrainer3`, `battlefieldHumanIndex`) -- and its figure: a foe as the
-- cart's front pic when the record names one (the arena's NPC rule), the
-- partner as his walker (the record's `gfxName` / `graphicsId`, Emerald's
-- OBJ_EVENT_GFX_STEVEN), facing the field beside the player's own, which is
-- the figure our side's layout reserves room for.
function M:npcHuman3(key, trainer, label, party)
  trainer = type(trainer) == "table" and trainer or {}
  local name = trainer.name or trainer.trainerName
  if type(name) ~= "string" or name == "" then name = label end
  return {
    id = trainer.id or trainer.trainerId or key,
    name = name,
    trainerPic = (key ~= "partner") and tonumber(trainer.trainerPic or trainer.pic) or nil,
    spriteId = trainerWalkSpriteId(trainer, self.game),
    party = party,
    trainerKey3 = key,
  }
end

function M:battlefieldFoeHumans()
  local mode = self.mode
  if mode == "coop_wild" then return {} end
  -- Host-sim NPC fights may omit mode; treat trainer + ownerless foes as npc.
  local npcShape = mode == "coop_npc"
    or (mode == nil and self.trainer and not self:partyBattle())
  if npcShape then
    -- The trainer is on the field whether or not we can name their walk sheet,
    -- so the entry is unconditional now: this used to bail on a nil spriteId,
    -- which is exactly what emptied the foe edge of every BUG CATCHER / LASS
    -- fight. `trainerWalkSpriteId` almost always answers (name transform →
    -- overworld vote → generic); on the rare nil, Battlefield draws the
    -- silhouette, which is still a trainer standing there.
    --
    -- A solo double's two trainers stand side by side on the foe edge, each
    -- with its own party on its chip (pret battle_main.c:1977 -- each fields
    -- its own three), first the one behind slot 3, then slot 4's: the order
    -- the plates stack in, so trainer i stands beside its own seat.
    local pair = self.pair3
    if pair and self.soloDouble then
      local slotA = self.sim and self.sim:slot(pair.slotA)
      local slotB = self.sim and self.sim:slot(pair.slotB)
      return {
        self:npcHuman3("a", pair.a, pair.labelA, slotA and slotA.party),
        self:npcHuman3("b", pair.b, pair.labelB, slotB and slotB.party),
      }
    end
    -- One entry, and never a player's: this branch is the NPC shape, so the
    -- foe seats are ownerless by construction and no seat walk runs here.
    return {
      {
        id = self.trainer and self.trainer.id,
        name = (self.trainer and self.trainer.name) or self:trainerIntroName(),
        -- A Gen 3 NPC stands on the field as the cart shows one: its own
        -- TRAINER_PIC_* front pic, which Battlefield draws instead of a walker.
        trainerPic = self.gen3 and type(self.trainer) == "table"
          and tonumber(self.trainer.trainerPic or self.trainer.pic) or nil,
        spriteId = trainerWalkSpriteId(self.trainer, self.game),
        -- The same flattened list the trainer's intro ball row draws
        -- (`drawIntroBalls`), so the row that appears for two seconds at the
        -- open and the chip that stands for the whole fight can never disagree
        -- about how many the trainer brought. Both foe seats in a 2-on-2 come
        -- out of one party, and `foeIntroParty` dedupes on table identity, so
        -- this is one roster for one trainer rather than the same six twice.
        party = self:foeIntroParty(),
      },
    }
  end
  -- coop_pvp (and any other human-foe shape): opposing player seats.
  local humans = {}
  local mine = self:mySlot()
  local mySide = mine and mine.side
  for _, slot in ipairs((self.sim and self.sim.slots) or {}) do
    if slot.side ~= mySide and slot.owner ~= nil and not slot.gone then
      humans[#humans + 1] = {
        id = slot.owner,
        name = slot.name,
        spriteId = ownerLookId(slot.owner, self.selfId),
        -- Held locally for the same reason the ally side's is: everybody in a
        -- co-op fight replays one host's events off everybody's sheets.
        party = slot.party,
      }
      if self.gen3 then self:gen3HumanLook(humans[#humans]) end
    end
  end
  return humans
end

-- 1-based index into allyHumans / foeHumans for a field seat's bubble host.
-- Human-owned seats match by owner id. coop_npc foe seats (owner nil) map to
-- foe human 1 when a trainer human is shown. coop_wild has no foe humans, so
-- ownerless foes stay unmapped.
function M:battlefieldHumanIndex(slotIndex)
  local slot = self.sim and self.sim:slot(slotIndex)
  if not slot then return nil, nil end
  local theirs = self:foeSide(slotIndex)
  local humans = theirs and self:battlefieldFoeHumans()
    or self:battlefieldAllyHumans()
  if slot.owner then
    for i, h in ipairs(humans) do
      if h.id == slot.owner then
        return theirs and "foe" or "ally", i
      end
    end
  end
  -- A solo double's computer seats each stand in front of their own trainer:
  -- a pair's two, the partner beside us (`npcHuman3`'s `trainerKey3`).
  if slot.owner == nil and (self.pair3 or self.partner3) then
    local who = self:seatTrainer3(slotIndex)
    for i, h in ipairs(who and humans or {}) do
      if h.trainerKey3 == who.key then return theirs and "foe" or "ally", i end
    end
  end
  -- NPC trainer bubble host: any foe seat without a matching owner maps to
  -- human 1 when we drew a trainer on the right.
  if theirs and #humans == 1 and slot.owner == nil then
    return "foe", 1
  end
  return nil, nil
end

-- The acting monster's display name, spelled exactly as the plates spell it
-- (`battlefieldSeats` uses the same fallback chain) so the callout and the seat
-- under it never disagree. Soft: a stale slot index is a bubble without a name
-- line, never a throw out of a message pump.
local function actingMonName(self, slotIndex)
  if type(slotIndex) ~= "number" then return nil end
  local ok, battler = pcall(self.shownBattlerAt, self, slotIndex)
  if not ok or not battler then return nil end
  local mon = battler.mon or {}
  local name = battler.name or mon.nickname or mon.species
  if type(name) == "string" and name ~= "" then return name end
  return nil
end

-- One attack, spelled two ways.
--
-- The sentence and the anim row beside it do not have to agree on how a move is
-- spelled, and often do not. From PROTOCOL 26 the referee narrates a move under
-- the display **name** its sheet carried (`_say(species .. " used " ..
-- moveLabel(move))` in BattleSim/Turn.lua and its three twins) and falls back to
-- the **id** for a sheet that carried none -- an older client's, or a move this
-- build has no record of -- while the anim row always carries the id and the
-- registry name is what this side looks up from it. So "DOUBLE_KICK" and
-- "DOUBLE KICK" still reach this function one after the other for a single
-- attack. Folded to one key so the shout cannot be raised twice under two
-- spellings of the same move.
local function calloutKey(move)
  local key = tostring(move):upper():gsub("[%s_]+", " ")
  return key
end

-- Raise the trainer's shout for an attack -- **once**.
--
-- Returns `spoke, raised`:
--
--   * `spoke` -- there is a shout up for this seat now. `splitCalloutBeat`
--     reads it: a seat with nobody to shout for it (a coop_wild foe, the
--     classic stage, a ball marker) must not stall the arena on a bubble that
--     was never drawn.
--   * `raised` -- ...and it is a *new* one. Only a new shout means a new
--     attack, which is what re-arms the callout beat (see `update`'s text
--     branch).
--
-- **The two directions one attack arrives from.** A move reaches here from the
-- anim row (`splitCalloutBeat`) *and* from the "X used MOVE" line beside it
-- (`update`'s text branch), and the referee does not even agree with itself
-- about which comes first: the Node half emits `anim` before it says the
-- sentence, CoopSim says the sentence first. Whichever arrives first shouts;
-- the other refreshes it. Without that, one attack raised the bubble two and
-- three times -- and because the move animation runs between them, the second
-- raise landed after the first had begun shrinking (or expired outright on a
-- long animation), which is a trainer who shouts the same order twice.
--
-- A refresh is deliberately *not* a raise: it extends the life of the shout it
-- is part of -- which is what a multi-hit move wants, one announcement whose
-- bubble lasts the flurry -- without restarting the scale-in the renderer
-- drives off `t`.
--
-- The key is cleared with `calloutSpent`, in `snapDisplay`: both are "what the
-- attack now playing has already had", and both are reset when the queue hands
-- back to a menu.
function M:noteBattlefieldBubble(slotIndex, text, moveName)
  if not self:usesBattlefield() then return false end
  local move = moveNameFromBattleText(text)
  if type(moveName) == "string" and moveName ~= "" then move = moveName end
  if not move then return false end
  -- The engine's ball / hide / shake markers are not move callouts, and one of
  -- them reaching here is a bubble that says "used TOSS_ANIM!" over the
  -- trainer's head. The call sites filter them, and so does this: the message
  -- path below parses the name out of arbitrary battle text, so a referee
  -- sentence carrying a marker would otherwise arrive by the back door.
  if move:find("_ANIM", 1, true) then return false end
  -- Humans + coop_npc foe seats (owner nil → foe human 1). coop_wild foes
  -- have no foeHumans, so battlefieldHumanIndex returns nil.
  local side, humanIndex = self:battlefieldHumanIndex(slotIndex)
  if not side then return false end
  local key = calloutKey(move)
  local shout = self.calloutShout
  if shout and shout.slot == slotIndex and shout.key == key then
    -- Already shouted. Refresh the bubble that is up so the announcement lasts
    -- the attack it belongs to, and raise nothing.
    local live = self.battlefieldBubbles and self.battlefieldBubbles[1]
    if live then live.born = battlefieldFrame(self) end
    return true, false
  end
  self.calloutShout = { slot = slotIndex, key = key }
  self.battlefieldBubbles = {
    {
      side = side,
      humanIndex = humanIndex,
      -- R3 item 5: line one is the monster, line two the move -- "PIKACHU!"
      -- over "THUNDERBOLT!". The emitter supplies the two words and the
      -- renderer owns the shouting; `text` stays as the lead-in it always was
      -- for the case where the actor cannot be named, which is the only way
      -- the old sentence still prints.
      name = actingMonName(self, slotIndex),
      text = "used",
      moveName = move,
      born = battlefieldFrame(self),
    },
  }
  return true, true
end

function M:battlefieldBubbleCtx()
  local bubbles = self.battlefieldBubbles
  if type(bubbles) ~= "table" or #bubbles == 0 then return nil end
  local frame = battlefieldFrame(self)
  local out = {}
  local keep = {}
  for _, b in ipairs(bubbles) do
    local age = frame - (tonumber(b.born) or frame)
    if age < BATTLEFIELD_BUBBLE_LIFE then
      keep[#keep + 1] = b
      out[#out + 1] = {
        side = b.side,
        humanIndex = b.humanIndex,
        text = b.text,
        -- Optional acting-mon name: when present it takes the top line and the
        -- lead-in text is not printed at all (Battlefield.bubbleLines).
        name = b.name,
        -- Optional, and only on a move callout: the renderer gives it its own
        -- larger line under the lead-in.
        moveName = b.moveName,
        t = 1 - (age / BATTLEFIELD_BUBBLE_LIFE),
      }
    end
  end
  self.battlefieldBubbles = (#keep > 0) and keep or nil
  return out
end

-- ------- arena effects (Gen1 battlefield only)
--
-- The screen owns the clock; Battlefield owns the shape. Every entry is
-- `{ kind, side, seatIndex, t }` by the time it reaches the renderer, and each
-- shape there is a pure function of `t` -- so a frame is reproducible and the
-- suite can assert one without a graphics context.
--
-- None of this exists on the classic 160×144 stage or on Gen 2: those draw
-- through `drawField`, which has its own sink (`drawSinking`) and no renderer
-- for anything else, so every emitter below is gated on `usesBattlefield()`.
--
-- Entries are held internally against the **sim slot** rather than against a
-- seat position: the arena seat index is the slot's place in the *drawn* list,
-- which is filtered (a fainted seat leaves it), so it can only honestly be
-- decided at ctx time. `battlefieldFxCtx` does that projection.

-- Effect lifetimes in seconds. Shared with MediatedBattle's twin table --
-- these two screens draw the same arena, and a throw that took longer on one
-- of them would be the same animation at two speeds.
local FX_SPAN = {
  lunge = 0.35,
  flash = 0.30,
  shake = 0.25,
  -- Red's ENEMY_HUD_SHAKE_ANIM (SE_SHAKE_ENEMY_HUD): one seat's plate shakes
  -- side to side, the field holds still (Battlefield.fxPlateShake).
  hudshake = 0.40,
  -- Red's follow-on screen shakes (MediatedBattle.followShake): the field
  -- slides sideways for the cart routine's own frame count, and the row that
  -- emits one holds the queue as long (Battlefield.FX_FOLLOW_SPAN).
  slowshake = Battlefield.FX_FOLLOW_SPAN.slowshake,
  slowshake2 = Battlefield.FX_FOLLOW_SPAN.slowshake2,
  lightshake = Battlefield.FX_FOLLOW_SPAN.lightshake,
  faint = 0.60,
  spawn = 0.40,
  -- The ball flow. One constant per kind, and each one is also the dwell the
  -- queued row that emits it is held for -- the row *is* the effect, so a
  -- throw that outlives its row would be cut off by the next line and a row
  -- that outlives its throw would stall the fight on a finished animation.
  recall = 0.35, -- HIDEPIC: the monster shrinks into the ball
  ball   = 0.60, -- TOSS / GREATTOSS / ULTRATOSS: the arc
  wobble = 0.70, -- SHAKE: one rock, one per shake the referee counted
  poof   = 0.45, -- POOF / SHOWPIC: the burst, and what comes out of it
  -- Particles (src/Vfx.lua), and MediatedBattle's twin verbatim -- the two
  -- screens must not drift on a rhythm the player reads as the game's. One
  -- span for every look, because a span is a pacing decision and the catalogue
  -- is a visual one; a spec that genuinely needs longer carries its own
  -- `duration` (Explosion, a Poke Flute).
  vfx    = 0.50,
  dig    = 0.45,
  fly    = 0.45,
  emerge = 0.35,
  -- Gen 3's general clips move the monster itself (Vfx.GENERAL_LOOK3's motion
  -- beats; Battlefield.FX_MOTION_SPAN is the one clock both screens read).
  sway    = Battlefield.FX_MOTION_SPAN.sway,
  nod     = Battlefield.FX_MOTION_SPAN.nod,
  tremble = Battlefield.FX_MOTION_SPAN.tremble,
  -- Mid-battle evolution movie. The real lifetime is EvolveFx.MOVIE_SECONDS
  -- (the cart's 368-frame flash); this default is only what emitFx needs to
  -- accept the kind, and startEvolve overwrites duration.
  evolve = 6.14,
}

-- The beats between the effects, in seconds. Not effects themselves -- nothing
-- is drawn for one, and `emitFx` must never be able to take a key from here --
-- so they are their own table rather than more `FX_SPAN` entries. Shared with
-- MediatedBattle's twin for the same reason `FX_SPAN` is: the two screens play
-- the same per-attack chronology and one of them running it at a different
-- tempo would be the same fight at two speeds.
--
-- The chronology these two split apart, in order: the trainer's callout, the
-- attacker's lunge, the defender's flash + the field's nudge, the HP bar, the
-- faint sink, the "fainted!" line, the switch choice, and the replacement
-- arriving on the field. The last four were already strictly ordered -- each
-- one holds the message queue by itself. The first four were two pairs, each
-- landing in a single tick, which is what these spans undo.
local BEAT_SPAN = {
  -- 1 -> 2. The shout is a moment of its own: the bubble goes up over the
  -- trainer, and only then does the monster lean in. Comfortably inside the
  -- bubble's own life (BATTLEFIELD_BUBBLE_LIFE, 90 frames) with the lunge's
  -- 0.35s on top -- 33 + 21 of 90 -- so the shout is still on screen for the
  -- whole of the lunge it introduces, which is the point of saying it first.
  callout = 0.55,
  -- 3 -> 4. The strike reads before the bar answers it: the defender flashes
  -- and the field takes its nudge with the bar held exactly where it was, and
  -- only once that has been seen does the drain start. Deliberately shorter
  -- than the flash it opens (FX_SPAN.flash is 0.30 too, and `stepFx` keeps
  -- running through the hold) so the white is still fading off the defender as
  -- the bar begins to move -- the two are one hit, not two.
  hit = 0.30,
}

-- Put `row` back at the head of the queue and hold everything for `span`.
--
-- The one primitive both splits below are made of, and the same one
-- `startBallFx` re-queues a SHAKE row with: the row is not consumed, it is
-- *deferred*, so the sequencer stays the message queue and nothing anywhere
-- has to keep a second clock. `update`'s beat branch is the other half.
--
-- Answers false when there is no queue to put the row back into, which is the
-- only way this can fail -- and the caller then does the unsplit thing rather
-- than dropping the row on the floor.
function M:holdBeat(row, span)
  if type(self.messages) ~= "table" then return false end
  span = tonumber(span)
  if not span or span <= 0 then return false end
  table.insert(self.messages, 1, row)
  self.beatHold = span
  self.beatDwell = nil
  return true
end

-- Beats 1 -> 2: the trainer shouts, and *then* the monster leans in.
--
-- These used to land in the same tick -- `startAnim` noted the bubble and
-- emitted the lunge one line apart -- so the callout was never a beat, only
-- decoration on the lunge. Now the bubble goes up alone, the anim row goes
-- back at the head of the queue, and the lunge plays `BEAT_SPAN.callout`
-- later with its own hold untouched.
--
-- **Once per attack, not once per strike.** A multi-hit move on the coop queue
-- is one announcement and one "used X!" line followed by an anim row per
-- strike: the engine reuses the announcement's row for hit 1 and inserts a
-- fresh `{ anim = move.id }` for every hit after it, each with that strike's
-- own drain row behind it (src/battle/EffectRegistry.lua, the `for h = 1, hits`
-- loop). Every one of those rows carries the same `from`, because CoopSim's
-- `drainInto` stamps the actor onto every event an action produced -- so the
-- row alone cannot tell "the move started" from "it landed again", and a
-- naive split shouted five times through one Fury Attack. The announcement
-- line is what owes the beat (`update`'s text branch clears `calloutSpent`
-- when it raises a shout) and the first anim row behind it spends it.
--
-- Returns true when it took the row: the caller must start nothing else this
-- tick. Returning false still means a shout is up for that seat -- a repeat
-- strike refreshes the one it is part of, exactly as it did before.
function M:splitCalloutBeat(row)
  if not self:usesBattlefield() then return false end
  if type(row) ~= "table" or row.from == nil then return false end
  -- **Only on the first pass.** The beat below puts this very row back at the
  -- head of the queue, so it arrives here twice for one strike; the second
  -- arrival is the lunge, and re-noting the bubble for it restarted a scale-in
  -- the lunge is meant to be read *under*. MediatedBattle's `startAnim` has
  -- guarded its own note this way since the split was written -- this is the
  -- half of that fix the co-op twin never got.
  if row.calledOut then return false end
  -- A quiet animation (K22) is a look, not an order anybody gave: no shout,
  -- and no beat held for one.
  if row.quiet then return false end

  local moveName = row.anim
  if Gen3.active() then
    -- Gen 3's anim token is the sheet's move id (TAIL_WHIP), not a
    -- data.moves key: the name comes from the move row, as MediatedBattle's
    -- moveLabel reads it, else the token spelled out -- never the raw id.
    local mrow = type(row.anim) == "string" and Sheet3.rowByToken(row.anim) or nil
    if mrow and type(mrow.name) == "string" and mrow.name ~= "" then
      moveName = mrow.name
    elseif type(row.anim) == "string" then
      moveName = (row.anim:gsub("_", " "))
    end
  else
    local def = self.game and self.game.data and self.game.data.moves
      and self.game.data.moves[row.anim]
    if def and type(def.name) == "string" and def.name ~= "" then
      moveName = def.name
    end
  end
  -- Raised first, and whether anything was shouted at all is the gate: a seat
  -- with no human to hang a bubble on (a coop_wild foe) gets no shout, and a
  -- beat spent waiting for one nobody can see is a fight that pauses for
  -- nothing. The answer comes back from `noteBattlefieldBubble` rather than
  -- from the identity of the bubble table: a re-note for an attack already
  -- shouted refreshes that bubble in place now, so identity would read a
  -- perfectly good shout as "nobody heard it".
  local spoke = self:noteBattlefieldBubble(row.from,
    "used\n" .. tostring(moveName) .. "!", tostring(moveName))
  if not spoke then return false end

  local spent = self.calloutSpent
  if spent and spent.from == row.from and spent.anim == row.anim then
    return false
  end
  if not self:holdBeat(row, BEAT_SPAN.callout) then return false end
  -- Marked with the beat, so the pass that comes back for the lunge is the one
  -- the guard at the top turns away.
  row.calledOut = true
  self.calloutSpent = { from = row.from, anim = row.anim }
  return true
end

-- Beats 3 -> 4: the defender takes the hit, and *then* the bar answers it.
--
-- `startDrain` used to flash the defender, nudge the field and start the bar
-- falling in one call, so the strike and its consequence were a single frame
-- and the flash simply happened to be visible over a moving bar. Now the hit
-- reads on its own with the bar frozen exactly where it was, and the drain
-- starts `BEAT_SPAN.hit` later.
--
-- Once per drain row rather than once per attack -- the opposite of the
-- callout, and deliberately: each strike of a multi-hit move gets its own
-- drain row with its own stop (`drainNext(target, stopAt)`), and each of those
-- is a separate blow that has to read as one.
--
-- Only a *fall*. The caller has already decided this row moves the bar
-- downwards; a heal, a drain move's restore, a Recover keeps no fx and so
-- needs no beat in front of one.
function M:splitHitBeat(row)
  if not self:usesBattlefield() then return false end
  if type(row) ~= "table" or row.beat then return false end
  -- Marked before the hold rather than after, so a row that somehow came back
  -- round a second time cannot flash twice for one blow.
  row.beat = true
  self:emitFx("flash", row.slot)
  self:emitFx("shake", row.slot, nil,
    Vfx.shakeFor(not row.residual and self.moveVfx or nil))
  -- The punctuation on the blow, in the attacking move's colours, on the seat
  -- whose bar is about to fall -- which is the one seat in a 2-on-2 that is
  -- known exactly. `row.residual` marks a burn or a poison ticking: there is no
  -- attacking move behind those, and borrowing the last one's palette would
  -- paint a poison tick in the last Fire attack's orange.
  self:emitVfx(Vfx.forImpact(not row.residual and self.moveVfx or nil), row.slot)
  return self:holdBeat(row, BEAT_SPAN.hit)
end

-- The engine's ball markers, and what each one is on the arena. Ball ids vary
-- with the ball (`_emitBallChain` in BattleSim/Turn.lua picks the toss by
-- item), so the toss is listed three times rather than pattern-matched.
local BALL_FX = {
  TOSS_ANIM      = "ball",
  GREATTOSS_ANIM = "ball",
  ULTRATOSS_ANIM = "ball",
  HIDEPIC_ANIM   = "recall",
  SHAKE_ANIM     = "wobble",
  POOF_ANIM      = "poof",
  SHOWPIC_ANIM   = "poof",
}

-- The kinds that mean "this seat is inside the ball". Held at t == 1 the way a
-- faint sink is (see `stepFx`): the queue leaves a frame or two between one row
-- ending and the next starting, and a monster that flickered back into view in
-- that gap would be out of the ball and in it again twice a throw.
--
-- **`ball` is not one of them**, and that is chronology rather than an
-- oversight. The arc is a ball travelling towards a monster that is still
-- standing there -- the occupant only goes in when HIDEPIC (`recall`) plays,
-- which is the row after. Listing the arc here did two wrong things at once:
-- it claimed the seat was occupied before the ball had arrived, and -- because
-- a held kind is never retired while the flow is open -- it parked a finished
-- pokeball on top of the seat (`drawFieldFx` draws `ball` at `fxBallPoint`,
-- which at t == 1 is the seat itself) for the gap between the arc and whatever
-- came next. `Battlefield.fxSeat` makes the same call on its side of the wire.
local BALL_HIDE_FX = { recall = true, wobble = true }

local VANISH_MOVES = { DIG = true, FLY = true }
local CHARGE_SETUP_MOVES = {
  DIG = true, FLY = true,
  SOLARBEAM = true, SKULL_BASH = true, RAZOR_WIND = true, SKY_ATTACK = true,
}
local VANISH_HIDE_FX = { dig = true, fly = true }

-- FLY's charge turn played as TELEPORT's animation (pokered ChargeEffect's
-- `ld b, TELEPORT`): the Red referee's `quiet` TELEPORT (contract K22), or the
-- Gen 2 host-sim alias's `amount` 1.  A TELEPORT that is the move itself
-- carries neither.  MediatedBattle's twin.
local function flyChargeTeleport(row)
  return type(row) == "table" and row.anim == "TELEPORT"
    and (row.quiet == true or tonumber(row.amount) == 1)
end

-- The fields a `vfx` record carries beyond the shared kind / slot / side / t.
-- `fromSlot` is a *field slot*; `battlefieldFxCtx` turns it into the seat index
-- Battlefield matches on, the same projection every other field here gets.
-- `fromTrainer` ("ally" | "foe") is a throw from that side's trainer figure
-- rather than from a seat, and `wait` a motion beat's rest before it moves
-- (Gen 3's general clips, `startGeneralLook3`).
local VFX_KEYS = {
  "style", "palette", "delivery", "scale", "intensity", "seed", "fromSlot",
  "fromTrainer", "wait",
  "motif", "variant", "weight", "strikes", "hit", "amp",
}

-- Most wobbles one SHAKE row is allowed to spend. Gen 1 counts three; the
-- number came off the wire, and a hub claiming a thousand would otherwise
-- queue a thousand rows the player cannot skip past.
local BALL_SHAKE_MAX = 8

-- Which arena side a field slot sits on, viewer-relative.
function M:fxSideFor(index)
  if index ~= nil and self:foeSide(index) then return "foe" end
  return "ally"
end

-- Start one effect. Returns the record so a caller that needs to wait on it can
-- hold the reference rather than search the list.
--
-- `own` is read by the `ball` kind alone and marks a **send**: the seat's own
-- trainer throwing their own monster out, which leaves that side's trainer
-- column instead of the one opposite (`Battlefield.ballOrigin`). Absent is a
-- catch throw, which is what every ball on this screen was before send-outs
-- grew one. Carried as nil rather than false so the published entry keeps the
-- shape the renderer's twin publishes.
function M:emitFx(kind, index, own, extra)
  if not self:usesBattlefield() then return nil end
  local span = FX_SPAN[kind]
  if not span then return nil end
  local fx = {
    kind = kind,
    slot = index,
    side = self:fxSideFor(index),
    own = (own == true) or nil,
    t = 0,
    elapsed = 0,
    duration = span,
  }
  -- `extra` is a particle record's own payload -- style, palette, delivery,
  -- scale, intensity, seed, and the slot a travelling effect launches from.
  -- Copied key by key rather than merged so a caller cannot overwrite `kind`,
  -- `t` or `elapsed`, the three fields `stepFx` owns. MediatedBattle's twin
  -- does the same with the same key list.
  if type(extra) == "table" then
    for _, key in ipairs(VFX_KEYS) do
      if extra[key] ~= nil then fx[key] = extra[key] end
    end
    local given = tonumber(extra.duration)
    if given and given > 0 then fx.duration = given end
  end
  local list = self.fx
  if type(list) ~= "table" then
    list = {}
    self.fx = list
  end
  list[#list + 1] = fx
  return fx
end

-- ------- particles
--
-- One emission, from a spec src/Vfx.lua resolved. Everything with a look goes
-- through here, so there is one place that decides what a seed is and which
-- slots an effect is anchored to and travels from.
--
-- `fromSlot` rides on the record as a **field slot** and is projected to a
-- seat index by `battlefieldFxCtx` alongside the target's, because a seat
-- index is only meaningful against the list of monsters actually drawn -- and
-- in a 2-on-2 that list changes as monsters leave.
--
-- A nil spec draws nothing: the catalogue answers nil for a thrown ball (which
-- already has a whole flow of its own) and for an item with no effect.
--
-- `fromTrainer` ("ally" | "foe"), when given, launches a travelling look from
-- that side's trainer figure instead of a seat (Battlefield `vfxOrigin`).
function M:emitVfx(spec, targetSlot, fromSlot, fromTrainer)
  if type(spec) ~= "table" then return nil end
  if not self:usesBattlefield() then return nil end
  if targetSlot == nil then return nil end
  -- Counted, not rolled: every client watching this fight steps the same
  -- counter over the same event stream, so the four players see one sight.
  self.vfxSeed = ((tonumber(self.vfxSeed) or 0) + 1) % 512
  return self:emitFx("vfx", targetSlot, nil, {
    style = spec.style,
    palette = spec.palette,
    delivery = spec.delivery,
    scale = spec.scale,
    intensity = spec.intensity,
    -- A signature effect (Vfx `sign`) keeps its own clock.
    duration = spec.motif and spec.span or spec.duration,
    motif = spec.motif,
    variant = spec.variant,
    weight = spec.weight,
    strikes = spec.strikes,
    hit = spec.hit,
    seed = self.vfxSeed,
    fromSlot = fromSlot,
    fromTrainer = (fromTrainer == "ally" or fromTrainer == "foe") and fromTrainer or nil,
  })
end

-- ------- Gen 3's general clips (Vfx.GENERAL_LOOK3)
--
-- An `anim` row the Gen 3 referee sent for something that is not a move -- a
-- monster too scared to move, the GHOST's "Get out...", the SILPH SCOPE, the
-- Safari's throws, a trap's per-turn squeeze, a FOCUS PUNCH user tightening
-- its focus, a FUTURE SIGHT / DOOM DESIRE landing (pret gBattleAnims_General;
-- `medRows` marks them `general3` and quiet, so nobody shouts, nobody lunges
-- and nothing flies from a move's user).  Each beat of the look goes where
-- the cart plays it (Vfx `on`): the battler the event names, our first seat
-- (pret PLAYER_LEFT) or theirs (OPPONENT_LEFT); a thrown beat leaves our
-- trainer's figure (`from = "trainer"`); a motion beat moves the monster
-- itself.  Answers how long the longest beat lasts -- the cart's battle
-- script waits for a `playanimation` to finish, so the queue is held as long
-- (`startAnim`) -- or nil when nothing was drawn: a clip the cart skips for a
-- SUBSTITUTE standing on its battler's seat (Vfx.subSilences3, pret
-- TryHandleLaunchBattleTableAnimation), which then holds nothing either.
--
-- On the arena the beats are `fx` like any other effect (sway / nod / tremble
-- seat motions, `vfx` particles).  On the GBA page (CLASSIC BATTLE UI) they
-- are this screen's own short records (`classicBeat3`) -- a motion moves the
-- seat's pic, a thrown beat arcs from our trainer, anything else flashes the
-- battler -- which `gen3ClassicModel` hands ClassicBattle per seat
-- (`gen3LookSeat`'s dx / dy / flash) and as `throws3`.  MediatedBattle's
-- startGeneralLook3 is the single screen's twin.
function M:startGeneralLook3(row)
  self.moveVfx = nil
  if type(row) ~= "table" then return nil end
  local arena = self:usesBattlefield()
  -- Off the arena only a Gen 3 page has a way to show one.
  if not arena and not self.gen3 then return nil end
  local beats = Vfx.forGeneral3(row.anim, row.amount)
  if not beats then return nil end
  local event = row.from
  if event == nil then
    local isFoe = self:actorIsFoe(row)
    if isFoe ~= nil then event = self:seatOnSide(isFoe) end
  end
  if event ~= nil and Vfx.subSilences3(row.anim) then
    -- The doll as the stream has it at this row (`applyState3` sets it in
    -- queue order, so a SUBSTITUTE made this turn is already up).
    local slot = self.sim and self.sim.slot and self.sim:slot(event)
    if type(slot) == "table" and slot.substitute then return nil end
  end
  local own, foe = self:seatOnSide(false), self:seatOnSide(true)
  local span = 0
  for _, beat in ipairs(beats) do
    local at = event
    if beat.on == "own" then at = own elseif beat.on == "foe" then at = foe end
    if at ~= nil then
      local life
      if arena then
        local fx
        if beat.motion then
          fx = self:emitFx(beat.motion, at, nil, { duration = beat.duration, wait = beat.wait })
        else
          fx = self:emitVfx(beat, at, nil, beat.from == "trainer" and "ally" or nil)
        end
        life = fx and tonumber(fx.duration) or 0
      else
        life = self:classicBeat3(beat, at)
      end
      if life > span then span = life end
    end
  end
  if span <= 0 then return nil end
  return span
end

-- One beat of a general clip on the GBA page (`startGeneralLook3`): a record
-- on `classicFx3` -- the seat it plays on (`slot`, the screen's seat index) and
-- that seat's side -- stepped by `stepClassicFx3` on the arena's own clock and
-- read by `gen3ClassicModel`.  `kind` is the motion ("sway" / "nod" /
-- "tremble"), "throw" for a beat thrown from the trainer (the Safari's bait,
-- rock and POKeBLOCK -- never sent in a double today, kept for the twin's
-- sake), or "flash" for every other particle beat: the page has no particle
-- painter, so the battler lights up under it instead.  Answers the beat's
-- life in seconds.  MediatedBattle:classicBeat3's twin, per seat.
function M:classicBeat3(beat, at)
  if type(beat) ~= "table" or at == nil then return 0 end
  local life
  local rec = { side = self:fxSideFor(at), slot = at, elapsed = 0, t = 0 }
  if beat.motion then
    rec.kind, rec.wait = beat.motion, beat.wait
    life = tonumber(beat.duration) or FX_SPAN[beat.motion]
  else
    local travels = beat.delivery == "projectile" or beat.delivery == "beam"
    rec.kind = (beat.from == "trainer" and travels) and "throw" or "flash"
    rec.palette = beat.palette
    life = tonumber(beat.duration) or FX_SPAN.vfx
  end
  life = tonumber(life) or 0
  if life <= 0 then return 0 end
  rec.duration = life
  local list = self.classicFx3
  if type(list) ~= "table" then
    list = {}
    self.classicFx3 = list
  end
  list[#list + 1] = rec
  return life
end

-- The GBA page's general-clip beats, advanced one update and retired at the
-- end of their life (`stepFx`'s rule for the arena's own).
function M:stepClassicFx3(dt)
  local list = self.classicFx3
  if type(list) ~= "table" or #list == 0 then return end
  local step = tonumber(dt) or 0
  if step <= 0 then step = 1 / 60 end
  local kept = {}
  for _, rec in ipairs(list) do
    rec.elapsed = (tonumber(rec.elapsed) or 0) + step
    local t = rec.elapsed / math.max(1e-3, tonumber(rec.duration) or 0.5)
    if t < 1 then
      rec.t = t
      kept[#kept + 1] = rec
    end
  end
  self.classicFx3 = (#kept > 0) and kept or nil
end

-- One seat's pic under every live beat on it (ClassicBattle.gen3LookSeat over
-- that seat's records): dx, dy, flash -- all nil when nothing plays there.
function M:classicLookAt3(index, isPlayer)
  local list = self.classicFx3
  if type(list) ~= "table" or index == nil then return nil end
  if type(ClassicBattle.gen3LookSeat) ~= "function" then return nil end
  local mine = nil
  for _, rec in ipairs(list) do
    if rec.slot == index then
      mine = mine or {}
      mine[#mine + 1] = rec
    end
  end
  if not mine then return nil end
  local dx, dy, flash = ClassicBattle.gen3LookSeat(mine, isPlayer and "ally" or "foe")
  return dx, dy, flash
end

-- The GBA page's throws in flight, as ClassicBattle draws them (`throws3`):
-- { t, from = "ally", to = "foe" | "ally", color, edge } -- the beat's palette
-- off the catalogue (Vfx.PALETTES: its mid and edge tones).  nil when none.
function M:classicThrows3()
  local list = self.classicFx3
  if type(list) ~= "table" then return nil end
  local out = nil
  for _, rec in ipairs(list) do
    if rec.kind == "throw" then
      local pal = Vfx.PALETTES and Vfx.PALETTES[rec.palette] or nil
      out = out or {}
      out[#out + 1] = {
        t = rec.t, from = "ally", to = rec.side,
        color = type(pal) == "table" and pal[2] or nil,
        edge = type(pal) == "table" and pal[3] or nil,
      }
    end
  end
  return out
end

function M:battlerAt(slotIndex)
  if slotIndex == nil or not self.sim then return nil end
  local slot = self.sim.slot and self.sim:slot(slotIndex)
  if slot and slot.battler then return slot.battler end
  local field = self.sim.fieldObj or self.sim.field
  local fslot = field and field.slots and field.slots[slotIndex]
  return fslot and fslot.battler or nil
end

-- Dig vs Fly, and only those. Charging SolarBeam is not a vanish.
function M:slotVanishKind(slotIndex)
  local battler = self:battlerAt(slotIndex)
  if not battler then return nil end
  local id = nil
  local charging = battler.charging
  if type(charging) == "table" then
    id = charging.id or charging.moveId
  elseif type(charging) == "string" then
    id = charging
  end
  if id == nil then id = battler.chargeMove end
  if type(id) == "string" then id = string.upper(id) end
  if id == "DIG" then return "dig" end
  if id == "FLY" then return "fly" end
  if battler.vanished == true then return "fly" end
  if battler.invulnerable == true then return "fly" end
  return nil
end

function M:slotIsVanishing(slotIndex)
  return self:slotVanishKind(slotIndex) ~= nil
end

-- Engine Gen 2 charge prints a line and returns with no anim. Pick up the
-- hide from battler.vanished / chargeMove so the seat still empties.
function M:syncVanishHolds()
  if not self:usesBattlefield() or not self.sim then return end
  local count = (self.sim.slots and #self.sim.slots) or 0
  if count < 1 then count = 4 end
  for i = 1, count do
    if self:sinkingAt(i) then
      -- Don't re-hide a KO; startFaint already dropped the hold so the sink
      -- can play.
    else
      local battler = self:battlerAt(i)
      local kind = (battler and not battler.displayFainted)
        and self:slotVanishKind(i) or nil
      if kind and not (self.vanishFlow and self.vanishFlow[i]) then
        self:startVanish(kind, i)
        self:startChargeVfx({ anim = kind == "dig" and "DIG" or "FLY" }, i)
      end
    end
  end
end

function M:dropVanishFx(slotIndex)
  local list = self.fx
  if type(list) ~= "table" then return end
  local kept = {}
  for _, fx in ipairs(list) do
    local hiding = type(fx) == "table" and VANISH_HIDE_FX[fx.kind]
      and fx.slot == slotIndex
    if not hiding then kept[#kept + 1] = fx end
  end
  self.fx = (#kept > 0) and kept or nil
end

function M:clearVanishAt(slotIndex)
  if self.vanishFlow then self.vanishFlow[slotIndex] = nil end
  self:dropVanishFx(slotIndex)
end

function M:startVanish(kind, slotIndex)
  if not VANISH_HIDE_FX[kind] or slotIndex == nil then return nil end
  self.vanishFlow = self.vanishFlow or {}
  self.vanishFlow[slotIndex] = kind
  -- Theatre particles only: classic hides the pic via vanishFlow in drawField.
  if self:usesBattlefield() then
    self:dropVanishFx(slotIndex)
    self:emitFx(kind, slotIndex)
  end
  return kind
end

function M:startChargeVfx(row, slotIndex)
  if type(row) ~= "table" then return nil end
  if self.gen3 and type(Vfx.chargeStyle3) == "function" then
    local spec3 = Vfx.chargeStyle3(row.anim)
    if spec3 then return self:emitVfx(spec3, slotIndex, slotIndex) end
  end
  local spec = Vfx.CHARGE_STYLE and (Vfx.CHARGE_STYLE[row.anim]
    or (row.anim == "SLIDE_DOWN_ANIM" and Vfx.CHARGE_STYLE.DIG)
    or (row.anim == "TELEPORT" and Vfx.CHARGE_STYLE.FLY))
  if not spec then return nil end
  return self:emitVfx(spec, slotIndex, slotIndex)
end

-- The move a queued `anim` row names, as the engine's own record. nil for a
-- ball marker, for a move this build does not carry, and headless.
function M:moveDefFor(animId)
  if type(animId) ~= "string" or animId == "" then return nil end
  local data = self.game and self.game.data
  local moves = data and data.moves
  if type(moves) ~= "table" then return nil end
  local def = moves[animId]
  return (type(def) == "table") and def or nil
end

-- A move's particles, on the lunge beat, and the spec kept so the impact burst
-- on the beat behind it can borrow this move's colours.
--
-- **The target is the first live seat opposite, not a named one.** A coop anim
-- row carries the actor (`from`, or `attackerIsPlayer` on the host-sim modes)
-- and nothing else -- neither producer stamps a victim on it -- so in a 2-on-2
-- an aimed move plays at the opposing partner that is still standing rather
-- than at the one it actually chose. `seatOnSide` is the same resolution the
-- lunge already uses, and the blow itself is exact: `splitHitBeat` bursts on
-- the slot whose bar is about to fall, which is the seat that was really hit.
-- A quiet animation on the arena (contract K22; MediatedBattle's
-- `startQuietAnim` is the twin): a move id the referee plays for a beat that
-- is not its user's own use of the move -- Leech Seed's ABSORB on the seeder,
-- a trap's per-turn hit, a weather turn, a charge turn (FLY's as TELEPORT,
-- Gold's as the move's own clip with `amount` 1).  The look alone, on the
-- seat the row names (`seat`), and no lunge.  FLY's TELEPORT and a charge-turn
-- FLY / DIG hide the seat, a charge-turn SOLARBEAM-class glows in place, and a
-- FLY / DIG naming a hidden seat brings it back with no strike (pokecrystal
-- AppearUserRaiseSub after a miss).  Any other id -- an unknown one included --
-- wears that move's own look, kept as the beat's palette (`moveVfx`).
function M:startQuietAnim(row, seat)
  if type(row) ~= "table" or seat == nil then return nil end
  local setup = CHARGE_SETUP_MOVES[row.anim] and tonumber(row.amount) == 1
  local vanished = self.vanishFlow and self.vanishFlow[seat]
  if flyChargeTeleport(row) then
    if not vanished then
      self:startVanish("fly", seat)
    end
  elseif VANISH_MOVES[row.anim] and setup then
    if not vanished then self:startVanish(row.anim == "DIG" and "dig" or "fly", seat) end
    return self:startChargeVfx(row, seat)
  elseif VANISH_MOVES[row.anim] and vanished then
    self:clearVanishAt(seat)
    self:emitFx("emerge", seat)
    return nil
  elseif setup then
    return self:startChargeVfx(row, seat)
  end
  return self:startLookVfx(row, seat)
end

-- A move's look worn in place on `seat` -- the `self` delivery whatever the
-- move's own is, since a quiet beat aims at nobody.
function M:startLookVfx(row, seat)
  self.moveVfx = nil
  if not self:usesBattlefield() then return nil end
  if type(row) ~= "table" or seat == nil then return nil end
  local animId = row.anim
  if type(animId) ~= "string" or animId == "" then return nil end
  local spec = Vfx.forMove(animId, self:moveDefFor(animId))
  if type(spec) ~= "table" then return nil end
  self.moveVfx = spec
  local look = {}
  for key, value in pairs(spec) do look[key] = value end
  look.delivery = "self"
  -- The plain look: a tick is a footnote, not the move again.
  look.motif = nil
  return self:emitVfx(look, seat, seat)
end

function M:startMoveVfx(row, lunger)
  self.moveVfx = nil
  if not self:usesBattlefield() then return nil end
  if type(row) ~= "table" then return nil end
  local animId = row.anim
  if type(animId) ~= "string" or animId == "" then return nil end

  local spec
  if self.gen3 and type(Vfx.forMove3) == "function" then
    -- Gen 3's catalogue reads the C4 move row (type, power, effect) -- a
    -- `data.moves` lookup is not a Gen 3 record, and on Emerald there is none.
    local row3 = Sheet3.rowByToken(animId)
    spec = Vfx.forMove3(animId, row3, row3 and Gen3.typeName(row3.type) or nil)
  else
    spec = Vfx.forMove(animId, self:moveDefFor(animId), nil,
      (need("ModMoves").forId(animId, Gen.generation(self.game))))
  end
  self.moveVfx = spec

  local from = lunger
  if from == nil then from = row.from end
  if from == nil then return nil end
  local target = from
  if spec.delivery ~= "self" then
    -- Gen 3 names where the move went (`anim.target`, which may be the
    -- partner); the first standing seat opposite is the older reading.
    target = (row.to ~= nil and row.to) or self:seatOnSide(not self:foeSide(from))
  end
  if target == nil then return nil end
  local fx = self:emitVfx(spec, target, from)
  -- The queue waits for the blow to land: the defender's flash is the next beat.
  if fx then self.animHold = spec.hold end
  return fx
end

-- ------- the ball flow
--
-- Up to six queued rows describe one throw -- toss, burst, recall, the shakes,
-- and the pair that ends a failure -- and each one is played here as it reaches
-- the head of the message queue, never when the packet carrying it arrived.
-- `_emitBallChain` (src/BattleSim/Turn.lua:1737, mirrored in
-- server/lib/battle) is the order they come in.

-- The seat a ball row is really about.
--
-- Every row in the chain is stamped with the *thrower's* slot, and the engine's
-- own chain hides the enemy pic whoever threw -- so the arc, the recall and the
-- wobbles all belong to a seat on the side opposite the thrower. A host-sim row
-- carries no slot at all (CoopField queues `attackerIsPlayer` and nothing
-- else), so that is the fallback, and viewer-relative either way.
-- The first seat on one side of the arena worth pointing an effect at.
--
-- "Worth" is doing work: `gone` is the seat having left the field entirely, but
-- a seat can also still be there with a monster that is down and waiting to be
-- replaced -- and a ball arcing at a corpse (or a lunge from one) is the wrong
-- seat when the side has another that is standing. So a live seat wins, and
-- the first non-`gone` one is the fallback when the whole side is down: an
-- effect on the wrong seat still beats an effect on nobody, which is what the
-- caller gets for a nil (`battlefieldFxCtx` drops a slotless entry).
function M:seatOnSide(wantFoe)
  local down = nil
  for _, slot in ipairs((self.sim and self.sim.slots) or {}) do
    if not slot.gone and self:foeSide(slot.index) == wantFoe then
      local isDown = false
      if self.sim and self.sim.isDown then
        local ok, res = pcall(self.sim.isDown, self.sim, slot)
        isDown = (ok and res) and true or false
      end
      if not isDown then return slot.index end
      if down == nil then down = slot.index end
    end
  end
  return down
end

-- Which arena side a row's actor is on, viewer-relative, as a `wantFoe` flag
-- for `seatOnSide`.
--
-- `from` is the honest answer and is always viewer-true. A host-sim row has
-- none -- `CoopField` queues `attackerIsPlayer` and nothing else -- so that is
-- the fallback, and it is why this exists as its own function: every consumer
-- of an anim row's actor has to fall back the same way or it silently does
-- nothing on the host-sim modes.
function M:actorIsFoe(row)
  if type(row) ~= "table" then return nil end
  if row.from ~= nil then return self:foeSide(row.from) and true or false end
  if row.attackerIsPlayer ~= nil then return not row.attackerIsPlayer end
  return nil
end

function M:ballTargetSlot(row)
  local threwFoe = self:actorIsFoe(row)
  if threwFoe == nil then threwFoe = false end
  -- The far side from the thrower. A catch is a wild fight, where there is
  -- exactly one seat over there; a 2-on-2 that somehow produced a throw still
  -- lands it on somebody rather than nobody.
  return self:seatOnSide(not threwFoe)
end

-- Retire the hiding effects on one side. Paired with the emit that replaces
-- them, so the seat is never uncovered between two rows of the same throw.
function M:dropBallFx(side)
  local list = self.fx
  if type(list) ~= "table" then return end
  local kept = {}
  for _, fx in ipairs(list) do
    local hiding = type(fx) == "table" and BALL_HIDE_FX[fx.kind] and fx.side == side
    if not hiding then kept[#kept + 1] = fx end
  end
  self.fx = (#kept > 0) and kept or nil
end

-- The monster is out of the ball (or the seat it was on is gone): drop the hold
-- that kept it hidden.
function M:clearBallFlow()
  local flow = self.ballFlow
  if not flow then return end
  self.ballFlow = nil
  self:dropBallFx(flow.side)
end

-- A ball marker reaches the head of the queue. Returns the effect kind it
-- played, or nil for a row with nothing left to show.
--
-- Only ever called from the battlefield branch of `startAnim`: the classic
-- 160×144 path and Gen 2 run the engine's AnimPlayer over these same rows and
-- have no arena for any of this.
function M:startBallFx(row)
  if not self:usesBattlefield() then return nil end
  if type(row) ~= "table" then return nil end
  local kind = BALL_FX[row.anim]
  if not kind then return nil end

  local index = self:ballTargetSlot(row)
  if index == nil then return nil end
  local side = self:fxSideFor(index)
  local flow = self.ballFlow
  if flow and flow.side ~= side then
    -- A throw at the other seat: the old one is over whatever it was waiting
    -- for, and leaving it held would keep a monster in a ball nobody threw.
    self:clearBallFlow()
    flow = nil
  end
  local hiddenNow = (flow ~= nil) and flow.hidden == true

  if kind == "poof" then
    -- A POOF outside a throw is the intro's own send-out marker: `queueIntroSendOut`
    -- stamps it with the seat **coming out** rather than with a thrower, and
    -- that seat is still under `introHide` while this row plays. Its burst is
    -- emitted at the reveal instead (`noteBattlefieldSpawn`), where there is a
    -- monster on the arena for it to happen over.
    if flow == nil then return nil end
    -- POOF is both halves of a throw: the ball bursting open on the way in, and
    -- the monster coming back out of it when it breaks free. Which one it is is
    -- which side of HIDEPIC the row landed on. A failure ends POOF + SHOWPIC
    -- and only the first of those is the reappearance -- the second would be a
    -- burst over a monster already standing there.
    if row.anim == "SHOWPIC_ANIM" and not hiddenNow then return nil end
    self:emitFx("poof", index)
    -- Either way the ball is open, so the hold that hid the seat for the arc
    -- ends here: a throw the referee gave no shakes at all ends on this row,
    -- and leaving the flow standing would keep the monster inside a ball that
    -- had already burst. The recall behind a real catch attempt opens a fresh
    -- flow of its own (HIDEPIC is the next row).
    self:clearBallFlow()
    -- ...and if it *was* hidden, this POOF is the monster coming back out.
    if hiddenNow then self:emitFx("spawn", index) end
    self.animHold = FX_SPAN.poof
    return kind
  end

  -- SHAKE carries the whole count on a single row (`anim("SHAKE_ANIM", shakes)`
  -- in both twins -- src/BattleSim/Turn.lua:1752), and the contract is one
  -- wobble per effect, so the row plays the first rock and puts the remainder
  -- back at the head of the queue. Still queue-ordered, and still one thing at
  -- a time: nothing behind it can start until the last wobble has been here.
  if kind == "wobble" then
    local left = math.floor(tonumber(row.amount) or 1)
    if left > BALL_SHAKE_MAX then left = BALL_SHAKE_MAX end
    if left > 1 and type(self.messages) == "table" then
      table.insert(self.messages, 1, {
        anim = row.anim, from = row.from, to = row.to,
        attackerIsPlayer = row.attackerIsPlayer, amount = left - 1,
      })
      -- ...and this row is now worth exactly one wobble, so say so.
      --
      -- `startAnim` hands `row.amount` straight to the engine AnimPlayer as
      -- `opts.shakes`, and the player draws that many passes of SHAKE_ANIM by
      -- itself. Splitting the row for the arena while leaving the count alone
      -- ran both fan-outs at once: a three-shake catch played 3 + 2 + 1 = six
      -- AnimPlayer passes across the three rows -- six tinks and roughly twice
      -- the dead time -- under three arena wobbles. One pass per row is the
      -- contract the split was made for.
      row.amount = 1
    end
  end

  -- The hiding kinds. The previous one is dropped in the same call the next is
  -- emitted in, and `stepFx` holds a finished one at its last frame, so the
  -- seat stays covered from the recall to the burst that undoes it.
  self:dropBallFx(side)
  self.ballFlow = { side = side, slot = index, hidden = hiddenNow or kind == "recall" }
  self:emitFx(kind, index)
  self.animHold = FX_SPAN[kind]
  return kind
end

-- A monster is revealed on its seat: burst, then scale in.
--
-- Called at the moment the pic actually becomes drawable rather than when the
-- POOF row played -- the intro holds the seat under `introHide` until the `act`
-- row behind the marker clears it, so a burst emitted with the marker would
-- have finished before there was anything on the arena to burst over. Paired
-- with the classic stage's `growIn`, which is the same beat on the other path.
function M:noteBattlefieldSpawn(index)
  if index == nil then return end
  if not self:usesBattlefield() then return end
  self:emitFx("poof", index)
  self:emitFx("spawn", index)
end

-- ------- the throw in front of an arrival
--
-- A monster does not simply materialise on its square: somebody throws it
-- there. The chronology the owner asked for is the original's -- the sentence
-- that says who is sending what, then the ball leaving that trainer's hand,
-- and only when it lands the burst and the monster scaling out of it. Three
-- beats, in three rows: the line is queued by whoever produced the send
-- (`medRows`, the intro), this is the arc, and the `swap` row behind it is the
-- reveal (`applySwap` -> `noteBattlefieldSpawn`).
--
-- **Nobody throws a wild POKeMON.** A wild side has no trainer standing on it
-- (`battlefieldFoeHumans` is empty for `coop_wild`), so a seat with no thrower
-- to hang the arc on keeps the plain burst-and-grow it has always had --
-- `battlefieldHumanIndex` is the same question the callout bubbles ask, and
-- answering it here rather than by mode keeps the two agreeing about who is on
-- the field.
--
-- Arena only. The classic 160x144 stage has no field to throw a ball across --
-- its send-out beat is `growIn`, which `applySwap` runs on both paths.
function M:queueSendBall(index)
  if index == nil then return false end
  if not self:usesBattlefield() then return false end
  if type(self.messages) ~= "table" then return false end
  if not self:sentByTrainer(index) then return false end
  self.messages[#self.messages + 1] = { ballsend = index }
  return true
end

-- Is there somebody to have sent this seat's monster out?
--
-- One question, two answers on it: whether an arrival is thrown or simply
-- appears, and whether it is narrated as somebody's send-out at all. A wild
-- POKeMON is neither -- it walks into the fight on its own -- and it is the
-- only seat that answers false, because every other shape of this screen
-- fields either a player or an NPC trainer. `battlefieldHumanIndex` is the
-- existing spelling of "who on the field owns this seat" (the callout bubbles
-- hang off the same answer), so the two cannot drift apart.
function M:sentByTrainer(index)
  if index == nil then return false end
  local ok, side = pcall(self.battlefieldHumanIndex, self, index)
  return (ok and side ~= nil) and true or false
end

-- The arc row reaching the head of the queue.
--
-- The seat is emptied for the flight and stays empty until the reveal drops
-- the hold -- the ball is *carrying* the monster, so anything standing on the
-- square while it flies is the arrival happening twice. `introHide` is that
-- hold: it already means "this seat has nobody on it yet" on both stages, and
-- an arrival is the same fact as an intro.
--
-- Held for the arc's own span, the way every ball row on this screen is held
-- (`startBallFx` sets `animHold` from the same table). A beat rather than an
-- `animHold` because there is no engine animation under it to hold *against*:
-- `holdBeat`'s clock is the one the queue already stops for when a row is a
-- gap rather than a picture, and B skips it exactly as it skips a throw.
function M:startSendBall(row)
  local index = type(row) == "table" and row.ballsend or nil
  if index == nil then return false end
  self:clearVanishAt(index)
  self.introHide = self.introHide or {}
  self.introHide[index] = true
  self:emitFx("ball", index, true)
  self.beatHold = FX_SPAN.ball
  self.beatDwell = nil
  return true
end

-- Advance every live effect and retire the finished ones. Scaled by dt so the
-- fixed 60Hz step reads as one frame and a headless second still completes.
function M:stepFx(dt)
  local list = self.fx
  if type(list) ~= "table" or #list == 0 then return end
  local step = tonumber(dt) or 0
  if step <= 0 then step = 1 / 60 end
  local kept = {}
  for _, fx in ipairs(list) do
    if type(fx) == "table" then
      local span = tonumber(fx.duration) or FX_SPAN[fx.kind] or 0.3
      if span <= 0 then span = 0.3 end
      fx.elapsed = (tonumber(fx.elapsed) or 0) + step
      local t = fx.elapsed / span
      if t >= 1 then
        fx.t = 1
        -- A finished sink is *held* rather than retired, and the sequencer says
        -- for how long: `faintFx` / `sinkingAt` is what the message queue is
        -- actually blocked on (thirty frames of `stepFaint`), and the end state
        -- of the effect is a monster face down and invisible. Retiring it the
        -- moment its own clock ran out popped the KO back to full opacity for
        -- the rest of the fall.
        if fx.kind == "faint" and self:sinkingAt(fx.slot) then
          kept[#kept + 1] = fx
        elseif BALL_HIDE_FX[fx.kind] and self.ballFlow
            and self.ballFlow.side == fx.side then
          -- Same hold, same reason, for a monster inside a ball: its end state
          -- is a seat with nothing standing on it, and the row that undoes that
          -- is still to come. `startBallFx` replaces it as each row plays and
          -- `clearBallFlow` drops it when the monster comes back out.
          kept[#kept + 1] = fx
        elseif VANISH_HIDE_FX[fx.kind] and self.vanishFlow
            and fx.slot and self.vanishFlow[fx.slot] then
          kept[#kept + 1] = fx
        end
      else
        fx.t = t
        kept[#kept + 1] = fx
      end
    end
  end
  self.fx = (#kept > 0) and kept or nil
end

-- The seats that are about to exist, and where they will sit.
--
-- A seat is PENDING when it is not on the arena **and** a send arc is already
-- in the air at it. `startSendBall` is where both halves are set at once: it
-- holds the seat under `introHide` (so `battlefieldSeats` stops drawing it --
-- the ball is carrying that monster) and emits the `ball` effect in the same
-- call, and the hold lasts until the `swap` row behind the arc reveals it. So
-- "held and thrown at" is exactly "arriving now".
--
-- Both halves of that "and" matter. A held seat with no arc is NOT pending: an
-- intro holds every seat from the first frame and then reveals them one at a
-- time, so counting all of them would size the first ball's stack for monsters
-- that do not arrive until several rows later, and drop that ball a row above
-- the square its own monster actually pops on. Pending is the arc's own span,
-- one arrival at a time -- which is how the message queue plays them anyway.
--
-- Returns three things, from one walk, so they can never disagree:
--   drawn    slot -> its position in the side's drawn seat list (what
--            `Battlefield.seatOf` matches on)
--   pending  slot -> the position it will hold in the list it is *about* to
--            belong to: its place in slot order among the seats drawn now plus
--            the ones arriving with it. `battlefieldSeats` walks `sim.slots` in
--            this same order, so this is the row the newcomer really takes.
--   counts   { ally = n, foe = m } -- how many seats each side is about to
--            gain, which is what `ctx.pendingSeats` publishes.
--
-- The index and the count are one contract, not two: `Battlefield.seatAnchor`
-- reads that index into a stack the count sizes, and a stack sized from a
-- different set than the index was taken from names the wrong row. That is why
-- they are produced together here rather than each at its own call site.
function M:battlefieldPending(allySeats, foeSeats)
  local drawn = {}
  for i, seat in ipairs(allySeats or {}) do
    if seat.index ~= nil then drawn[seat.index] = i end
  end
  for i, seat in ipairs(foeSeats or {}) do
    if seat.index ~= nil then drawn[seat.index] = i end
  end
  local pending, counts = {}, { ally = 0, foe = 0 }
  local held, order = nil, {}
  for _, fx in ipairs(type(self.fx) == "table" and self.fx or {}) do
    if type(fx) == "table" and fx.kind == "ball" and fx.slot ~= nil
        and drawn[fx.slot] == nil and (held == nil or not held[fx.slot]) then
      held = held or {}
      held[fx.slot] = true
      order[#order + 1] = fx.slot
    end
  end
  if held == nil then return drawn, pending, counts end

  local seen = { ally = 0, foe = 0 }
  for _, slot in ipairs((self.sim and self.sim.slots) or {}) do
    local side = self:fxSideFor(slot.index)
    if drawn[slot.index] ~= nil or held[slot.index] then
      seen[side] = seen[side] + 1
      if held[slot.index] then
        pending[slot.index] = seen[side]
        counts[side] = counts[side] + 1
      end
    end
  end
  -- A throw at a seat the sim never listed has no place in slot order to take,
  -- and the arc is still the only picture of an arrival this screen has -- so
  -- it goes past the end of the side rather than being dropped, in fx order so
  -- two of them stay put. This is the old behaviour for every pending seat,
  -- kept here for the one case that cannot do better.
  local sideDrawn = { ally = #(allySeats or {}), foe = #(foeSeats or {}) }
  for _, slot in ipairs(order) do
    if pending[slot] == nil then
      local side = self:fxSideFor(slot)
      counts[side] = counts[side] + 1
      pending[slot] = sideDrawn[side] + counts[side]
    end
  end
  return drawn, pending, counts
end

-- Every effect, projected onto the seats actually being drawn.
--
-- `seatIndex` is the 1-based position within the side's seat list, which is the
-- only thing `Battlefield.fxSeat` / `seatOf` can match on -- and that list is
-- filtered, so the answer moves as monsters leave the field. An effect whose
-- seat is not on the arena is dropped rather than published with no seat index:
-- an entry carrying none applies to *every* seat on its side, which in a
-- 2-on-2 would flash the partner too. The field-wide jolt is the exception --
-- `fxFieldShake` ignores side and seat by design -- and so are Red's follow-on
-- slides (Battlefield.isFieldShake), which name no seat at all.
function M:battlefieldFxCtx(allySeats, foeSeats)
  local list = self.fx
  if type(list) ~= "table" or #list == 0 then return nil end
  local seatIndexOf, pendingIndexOf = self:battlefieldPending(allySeats, foeSeats)
  -- ...with one exception, and it is the whole of the send-out throw: a ball
  -- is aimed at a seat that is **deliberately empty** -- there is no monster on
  -- it until the burst puts one there -- so dropping it for want of a drawn
  -- seat would be dropping every arc this screen ever throws at an arrival.
  -- `Battlefield.seatAnchor` places an entry whose seat index names no drawn
  -- monster, so the arc lands where the monster is about to stand.
  --
  -- Such a seat is handed its REAL index -- its place in the list it is about
  -- to belong to (`pendingSeatIndex`) -- and `battlefieldCtx` publishes the
  -- matching `pendingSeats` count, which is the half of the contract that
  -- tells the arena the side is one row taller than it currently draws. The
  -- two travel together: an index into a two-row stack with the stack still
  -- sized at one row would name the wrong row. This replaces pushing the index
  -- past the end of the drawn list, which sized the side correctly but always
  -- landed the ball on the bottom row -- right when the arrival really was last
  -- in slot order, one row low in a 2-on-2 whose surviving partner sits behind
  -- it. See `Battlefield.seatAnchor`'s `pending` contract.
  local out = {}
  for _, fx in ipairs(list) do
    if type(fx) == "table" then
      if Battlefield.isFieldShake(fx.kind) then
        -- The jolt and Red's follow-on slides: field-wide, no seat to match.
        out[#out + 1] = { kind = fx.kind, side = fx.side, t = fx.t, amp = fx.amp }
      else
        local seatIndex = fx.slot ~= nil and seatIndexOf[fx.slot] or nil
        -- Same exception, and for the same reason: a `vfx` can be aimed at a
        -- seat that is deliberately empty -- the burst an arrival comes out of,
        -- an item used on a monster still walking on -- so it is anchored on
        -- the row the seat is about to occupy rather than dropped.
        if not seatIndex and fx.slot ~= nil
            and (fx.kind == "ball" or fx.kind == "vfx") then
          seatIndex = pendingIndexOf[fx.slot]
        end
        if seatIndex then
          local row = {
            kind = fx.kind, side = fx.side, seatIndex = seatIndex, t = fx.t,
            own = fx.own,
            -- A general clip's motion beat resting before it moves (nil on
            -- everything else).
            wait = fx.wait,
          }
          if fx.kind == "vfx" then
            row.style = fx.style
            row.palette = fx.palette
            row.delivery = fx.delivery
            row.scale = fx.scale
            row.intensity = fx.intensity
            row.seed = fx.seed
            row.motif, row.variant, row.weight = fx.motif, fx.variant, fx.weight
            row.strikes, row.hit = fx.strikes, fx.hit
            -- A throw from a trainer's figure, not a seat (Battlefield
            -- `vfxOrigin`): the Safari's, launched from our edge.
            row.fromTrainer = fx.fromTrainer
            -- The launching seat, projected the same way the target was. A
            -- thrower whose own seat has left the field publishes none, and
            -- `Battlefield.drawVfx` degrades a travelling delivery to a burst
            -- at the target rather than firing it from the canvas corner.
            local from = fx.fromSlot
            if from ~= nil then
              local fromIndex = seatIndexOf[from] or pendingIndexOf[from]
              if fromIndex then
                row.fromSide = self:fxSideFor(from)
                row.fromSeat = fromIndex
              end
            end
          end
          out[#out + 1] = row
        end
      end
    end
  end
  if #out == 0 then return nil end
  return out
end

function M:battlefieldCtx()
  local frame = battlefieldFrame(self)
  local allySeats = self:battlefieldSeats(false)
  local foeSeats = self:battlefieldSeats(true)
  local _, _, pendingSeats = self:battlefieldPending(allySeats, foeSeats)
  local ctx = {
    mode = self.mode,
    frame = frame,
    allyHumans = self:battlefieldAllyHumans(),
    foeHumans = self:battlefieldFoeHumans(),
    allySeats = allySeats,
    foeSeats = foeSeats,
    bubbles = self:battlefieldBubbleCtx(),
    -- The seats that are one arc away from being drawn (`battlefieldPending`).
    -- Nothing on the arena moves for this -- the placed monsters are placed --
    -- but it is what lets `Battlefield.seatAnchor` size an arriving seat's
    -- stack as the side will be once the ball lands, so the arc, the burst and
    -- the monster that scales out of it all happen on one square instead of
    -- the ball landing a row off in a 2-on-2 replacement.
    pendingSeats = pendingSeats,
    -- One direction only: this screen advances `t`, Battlefield draws whatever
    -- `t` says. Absent when nothing is playing -- the renderer tolerates that.
    fx = self:battlefieldFxCtx(allySeats, foeSeats),
    -- Bench / EXP.ALL movie: no plate to flash, so a front pic in the middle.
    evolveCenter = self:evolveCenterCtx(),
    -- Arrow/card only during target pick; Battlefield honors this flag.
    -- ...and through Red's MIMIC pick, which reads the monster it was aimed at.
    showTarget = (self.phase == "target" or self.phase == "mimic"),
    -- The weather over the field ("RAIN" | "SUN" | "SAND" | "HAIL"), as of
    -- the queue's own position: Gen 3's `weather` events, Gold's weather lines
    -- (`medRows`); nil when the sky is clear, and always on Red.
    weather = self.weatherShown,
  }
  if (self.phase == "target" or self.phase == "mimic") and self.sim then
    local targets = self:targetChoices()
    ctx.targets = targets
    ctx.targetIndex = self.targetIndex or 1
  end
  return ctx
end

-- ------- the modern band (battlefield path only)
--
-- The same phases the GB chrome below draws, drawn instead as Battlefield's
-- panel widgets. **Draw-only**: every row source and every cursor is the one
-- the input handlers already read, so what a press does is untouched -- a list
-- drawn from a different set than `updateSwitch` filters would put the cursor
-- on the monster above the one the player is looking at.
--
-- Classic 160×144 and Gen 2 never reach here: `drawSafe` sends them straight to
-- `drawMenusClassic`, which is byte-identical to what it always was.

-- Right-hand column for a party row: the numbers the plates publish anyway.
-- Prefer the display clock so a list drawn while a bar crawls matches the
-- plate instead of jumping to sim truth. A battler (`shownHP` + nested
-- `.mon`) is accepted the same way a party mon or a seat is.
local function hpRight(src)
  if type(src) ~= "table" then return nil end
  local battler = type(src.mon) == "table" and src or nil
  local mon = battler and src.mon or src
  local hp
  if battler then
    hp = displayHP(battler)
  else
    hp = tonumber(mon.shownHp)
    if hp == nil then hp = tonumber(mon.shownHP) end
    if hp == nil then hp = tonumber(mon.hp) end
  end
  local max = tonumber(mon.maxHp)
    or (type(mon.stats) == "table" and tonumber(mon.stats.hp))
  if hp == nil or not max then return nil end
  return ("%d/%d"):format(hp, max)
end

-- Fielded battler for a party index, when that index is the one on the plate.
local function fieldBattler(self, seat, partyIndex)
  if not (seat and partyIndex and seat.active == partyIndex) then return nil end
  return self:shownBattlerAt(seat.index) or seat.battler
end

-- The commands, with SWITCH under the name the player knows it by -- which is
-- the two-tile PKMN mark on the classic path and cannot be one here. The order
-- and the index are `M.COMMANDS`' own: `updateCommand` steps that grid.
-- Gen 3 prints the cart's words (FIGHT BAG / POKéMON RUN), in its order.
local COMMAND_LABELS3 = { FIGHT = "FIGHT", ITEM = "BAG", SWITCH = "POKéMON", RUN = "RUN" }

function M:bandCommandItems()
  local items = {}
  if self.gen3 then
    for i, command in ipairs(M.COMMANDS3) do
      items[i] = { label = COMMAND_LABELS3[command] or command }
    end
    return items
  end
  for i, command in ipairs(M.COMMANDS) do
    items[i] = { label = (command == "SWITCH") and "PKMN" or command }
  end
  return items
end

-- A move's type under the name the classic TYPE/ strip prints.
--
-- `displayName` is what turns PSYCHIC_TYPE into PSYCHIC and a modded type into
-- its registered name; it answers from the module's own vanilla records when
-- nothing called `load`, so this is safe wherever it is asked. Without the
-- module at all the raw type id is still true, just less pretty.
-- Gen 3's move row for a token FIGHT lists (our own rows first, then the
-- cart's pool: a foe's move never reached this client as a row).
function M:gen3MoveRow(id)
  for _, row in ipairs(self:liveMoves() or {}) do
    if row.id == id then return row end
  end
  return Sheet3.rowByToken(id)
end

function M:moveTypeName(id)
  if self.gen3 then
    local row = self:gen3MoveRow(id)
    return row and Gen3.typeName(row.type) or nil
  end
  local moves = self.game and self.game.data and self.game.data.moves
  local def = type(moves) == "table" and moves[id] or nil
  local typeId = def and def.type
  if type(typeId) ~= "string" or typeId == "" then return nil end
  local TypeChart = engine and engine.TypeChart
  if TypeChart and type(TypeChart.displayName) == "function" then
    local ok, name = pcall(TypeChart.displayName, typeId)
    if ok and type(name) == "string" and name ~= "" then return name end
  end
  return typeId
end

-- A move's name as FIGHT prints it -- the dataset's display name, or the
-- id when this copy has no record. Every list that names a move uses this,
-- including the Ether picker, so a player never has to read QUICK_ATTACK.
function M:moveLabel(id)
  if type(id) ~= "string" or id == "" then return nil end
  if self.gen3 then
    local row = self:gen3MoveRow(id)
    return (row and row.name) or id
  end
  local moves = self.game and self.game.data and self.game.data.moves
  local def = type(moves) == "table" and moves[id] or nil
  local name = def and def.name
  if type(name) == "string" and name ~= "" then return name end
  return id
end

-- The move list, and the strip that used to sit beside it. PP is the row's own
-- right column and TYPE the column left of it -- on every row, because what
-- the player is comparing four ways is on the four rows, not on a strip that
-- can only ever describe the highlighted one.
function M:bandMoveRows()
  local moves = self:liveMoves()
  local data = self.game and self.game.data
  local rows = {}
  for _, moveInst in ipairs(moves) do
    local def = (not self.gen3) and (data and data.moves or {})[moveInst.id] or nil
    local row = { label = self:moveLabel(moveInst.id) or "-" }
    row.tag = self:moveTypeName(moveInst.id)
    local pp = tonumber(moveInst.pp)
    if self.gen3 and tonumber(moveInst.maxPp) then
      -- A C4 row carries its own ceiling (PP Ups already in it).
      row.right = ("%d/%d"):format(pp or 0, tonumber(moveInst.maxPp))
    elseif def and tonumber(def.pp) then
      -- The classic strip's own arithmetic, the cart's GetMaxPP: PP Ups add
      -- a fifth of the base each, rounded down and capped at 7 (pokered
      -- AddBonusPP, pokecrystal ComputeMaxPP; Mediated.maxPpOf), exactly as
      -- `drawMoves` computes it.
      local base = tonumber(def.pp) or 0
      local maxPP = Mediated.maxPpOf(base, moveInst.ppUps) or base
      row.right = ("%d/%d"):format(pp or 0, maxPP)
    elseif pp then
      row.right = tostring(math.floor(pp))
    end
    if pp and pp <= 0 then row.dim = true end
    rows[#rows + 1] = row
  end
  return rows
end

-- Fielded targets, with HP from the same clock the plates drain.
function M:bandTargetRows()
  local rows = {}
  local mine = self:mySlot()
  local sim = self.sim
  for _, entry in ipairs((mine and sim and sim.targetsFor and self:targetChoices()) or {}) do
    local battler = entry.battler
    local mon = battler and battler.mon
    rows[#rows + 1] = {
      label = (battler and battler.name) or "?",
      right = hpRight(battler or mon),
      dim = (mon and (mon.hp or 0) <= 0) or nil,
    }
  end
  return rows
end

-- Just "MOVES" since the type moved onto the rows: the title used to carry
-- `TYPE/x` for the highlighted move, and repeating on the header what every
-- row already says is a header that only ever restates the cursor.
function M:bandMoveTitle()
  return "MOVES"
end

-- The bench, as `benchOf` filters it -- alive, and not the one already out.
-- Same list `updateSwitch` / `updateReplace` index into.
function M:bandBenchRows(bench)
  local pokemon = (self.game and self.game.data and self.game.data.pokemon) or {}
  local rows = {}
  for _, entry in ipairs(bench or {}) do
    local mon = entry.mon or {}
    local def = pokemon[mon.species]
    local label = mon.nickname or (def and def.name) or mon.species or "?"
    if self.gen3 then label = Sheet3.displayName(mon, tonumber(mon.species)) end
    rows[#rows + 1] = {
      label = tostring(label),
      right = hpRight(entry.battler or mon),
      front = partyFrontFor(self, mon),
    }
  end
  return rows
end

-- Whole party for an item target, with the fielded mon's HP from the plate
-- clock. Shown, not filtered: a Revive wants the fainted one, and
-- `updateItemParty` indexes the whole party.
function M:bandItemPartyRows()
  local rows = {}
  for _, row in ipairs(self:itemPartyRows()) do
    local mon = row.mon
    rows[#rows + 1] = {
      label = row.label,
      tag = row.who,
      right = hpRight(fieldBattler(self, row.slot, row.index) or mon),
      front = partyFrontFor(self, mon),
      dim = row.fainted or nil,
    }
  end
  return rows
end

-- True while the bottom box still owns the screen: a line is up, an effect is
-- playing, or the queue has not been handed back. `update` returns in that
-- window before it opens the replace picker (faint line → picker → send);
-- draw must match, or WHO'S NEXT paints over the faint.
function M:boxLive()
  if self.shown then return true end
  if self.anim or self.draining or self.faintFx
     or self.expFilling or self.evolving then
    return true
  end
  if self.phase == "messages" then return true end
  local q = self.messages
  return type(q) == "table" and #q > 0
end

-- Draw the band, and answer whether the band is now on the screen.
--
-- Wrapped by `M:drawModernBand` below, which is what callers use: the wrappers
-- here turn each widget's own verdict into one flag, and the caller reads that
-- flag alongside this function's return. A widget answers `false` when it
-- painted nothing -- no love.graphics, a box too small to label, or its own
-- internal pcall caught a throw -- and a `false` anywhere means part of the
-- band is missing, which is the case the GB chrome exists for. `nil` is not a
-- failure: an older Battlefield beside this screen returns nothing at all, and
-- those builds are the ones the type checks below already vet.
function M:drawBandWidgets()
  local drawMessage = Battlefield.drawMessagePanel
  local drawGrid = Battlefield.drawCommandGrid
  local drawList = Battlefield.drawListPanel
  -- An arena without the band widgets (an older Battlefield beside a newer
  -- screen) still gets the GB chrome rather than an empty band. Nothing to
  -- remediate: the caller falls back on a false return.
  if type(drawMessage) ~= "function" or type(drawGrid) ~= "function"
     or type(drawList) ~= "function" then
    return false
  end
  local function message(text, opts)
    if drawMessage(text, opts) == false then self.bandFailed = true end
  end
  local function grid(items, cursor, opts)
    if drawGrid(items, cursor, opts) == false then self.bandFailed = true end
  end
  local function list(rows, cursor, opts)
    if drawList(rows, cursor, opts) == false then self.bandFailed = true end
  end
  if type(Battlefield.drawBandBackdrop) == "function" then
    -- Once, here, and never inside a widget: two scrims would double-darken
    -- the band.
    Battlefield.drawBandBackdrop()
  end

  -- Same order as update(): the box stays up while a line or queue is live.
  -- Replacing is armed behind that queue, so painting the bench first hid
  -- the faint line. MediatedBattle:drawModernBand checks `shown` first.
  if self:boxLive() then
    message(self:boxText())
    return true
  end
  if self.replacing then
    local seat = self.sim and self.sim:slot(self.mine)
    local bench = seat and self:benchOf(seat) or {}
    if #bench == 0 then
      message("No one left!")
    else
      list(self:bandBenchRows(bench), self.switchIndex or 1,
        { title = "WHO'S NEXT?" })
    end
    return true
  end
  if self.runAsk and self.phase ~= "messages" then
    local ask = self.runAsk
    local name = ask.name
    if ask.role == "forfeit" then
      -- The cart's question beside its YES / NO, on the action box's split
      -- (`commandGridOpts`).
      local opts = self:commandGridOpts()
      if opts then
        message(self:forfeitQuestion3(), opts.prompt)
        list(RUN_ANSWERS, ask.index or RUN_DEFAULT,
          { x = opts.x, y = opts.y, w = opts.w, h = opts.h })
      else
        list(RUN_ANSWERS, ask.index or RUN_DEFAULT, { title = "FORFEIT?" })
      end
    elseif ask.role == "confirming" then
      list(RUN_ANSWERS, ask.index or RUN_DEFAULT, { title = "RUN AWAY?" })
    elseif ask.role == "deciding" then
      list(RUN_ANSWERS, ask.index or RUN_DEFAULT,
        { title = ((name or "They") .. ": RUN?") })
    elseif ask.role == "refused" then
      message((name or "They") .. " says NO!")
    elseif ask.role == "fleeing" or not name then
      message("Getting away...")
    else
      message("Asking " .. name .. " to RUN...")
    end
    return true
  end
  if self.phase == "choose" then
    local opts = self:commandGridOpts()
    if opts then message(self:choosePrompt(), opts.prompt) end
    grid(self:bandCommandItems(), self.commandIndex or 1, opts)
    return true
  end
  if self.phase == "move" then
    -- Every move empty: Gen 1 substitutes Struggle whatever was picked, so the
    -- band says so rather than listing four moves that cannot be used.
    if not self:hasLivePP() then
      list({ { label = "STRUGGLE" } }, 1, { title = "NO MOVES LEFT!" })
    else
      list(self:bandMoveRows(), self.moveIndex or 1,
        { title = self:bandMoveTitle() })
    end
    return true
  end
  if self.phase == "target" then
    list(self:bandTargetRows(), self.targetIndex or 1, { title = "ATTACK WHO?" })
    return true
  end
  if self.phase == "mimic" then
    list(self:mimicRows(), self.mimicIndex or 1, { title = "MIMIC" })
    return true
  end
  if self.phase == "switch" then
    local mine = self:mySlot()
    local bench = mine and self:benchOf(mine) or {}
    if #bench == 0 then
      message("There's no one else to send out!")
    else
      list(self:bandBenchRows(bench), self.switchIndex or 1, { title = "POKeMON" })
    end
    return true
  end
  if self.phase == "item" then
    local items = self:usableItems()
    if #items == 0 then
      message("You have nothing to use.")
      return true
    end
    local rows = {}
    for _, entry in ipairs(items) do
      rows[#rows + 1] = {
        label = tostring(entry.name or entry.id),
        right = entry.count and ("x%d"):format(entry.count) or nil,
      }
    end
    list(rows, self.itemIndex or 1, { title = "ITEMS" })
    return true
  end
  if self.phase == "item_party" then
    local rows = self:bandItemPartyRows()
    list(rows, self.switchIndex or 1, { title = self:itemPartyTitle("POKeMON") })
    return true
  end
  if self.phase == "item_move" then
    local mon = self:itemMoveMon()
    local rows = {}
    for _, move in ipairs((mon and mon.moves) or {}) do
      rows[#rows + 1] = {
        label = self:moveLabel(move.id) or "-",
        right = tonumber(move.pp) and tostring(math.floor(move.pp)) or nil,
      }
    end
    list(rows, self.moveIndex or 1, { title = "MOVES" })
    return true
  end
  message(self:boxText())
  return true
end

function M:drawModernBand()
  self.bandFailed = nil
  local drew = self:drawBandWidgets()
  if not drew then return false end
  if self.bandFailed then
    -- Warned once per battle, then quietly: this runs every frame, and a band
    -- that cannot paint cannot paint sixty times a second into the log either.
    -- The battle is not interrupted -- the caller redraws the GB chrome over
    -- the same band on this very frame.
    if not self.bandFallbackWarned then
      self.bandFallbackWarned = true
      if mod and mod.log then
        mod.log:warn("the 2-on-2 battle band could not be drawn, so the menus "
          .. "fall back to the Game Boy chrome; the fight is unaffected, but "
          .. "report this with your window size and whether it repeats")
      end
    end
    return false
  end
  return true
end

function M:drawMenuBand()
  -- The modern band first; the GB re-projection below is the fallback for a
  -- build whose Battlefield has no widgets, and for anything that throws on the
  -- way through them -- a battle must never lose its menu to a panel.
  local ok, drew = pcall(self.drawModernBand, self)
  if ok and drew then return end
  local g = love and love.graphics
  if not (g and g.push) then
    self:drawMenusClassic()
    return
  end
  local bandY = Battlefield.FIELD_BOTTOM
  local sx = Battlefield.WIDTH / 160
  local sy = Battlefield.MENU_BAND / CLASSIC_MENU_H
  g.push()
  g.translate(0, bandY)
  g.scale(sx, sy)
  g.translate(0, -CLASSIC_MENU_TOP)
  if g.setScissor then
    -- Clip to the classic menu band in pre-transform space... actually
    -- scissor is in screen/canvas pixels. Clip the menu band on the canvas.
    local prev = { g.getScissor() }
    g.setScissor(0, bandY, Battlefield.WIDTH, Battlefield.MENU_BAND)
    self:drawMenusClassic()
    if prev[1] then
      g.setScissor(prev[1], prev[2], prev[3], prev[4])
    else
      g.setScissor()
    end
  else
    self:drawMenusClassic()
  end
  g.pop()
end

function M:drawMenusClassic()
  if self:boxLive() then
    self:drawMessage()
  elseif self.replacing then
    self:drawReplace()
  elseif self.runAsk and self.phase ~= "messages" then
    self:drawRunAsk()
  elseif self.phase == "choose" then
    self:drawCommand()
  elseif self.phase == "move" then
    self:drawMoves()
  elseif self.phase == "target" then
    -- Slim hint in the menu band; field cursor + card live on the arena.
    self:drawTarget()
  elseif self.phase == "mimic" then
    local rows = {}
    for i, row in ipairs(self:mimicRows()) do rows[i] = row.label end
    self:drawColumn(rows, self.mimicIndex or 1, "MIMIC")
  elseif self.phase == "switch" then
    self:drawSwitch()
  elseif self.phase == "item" then
    self:drawItem()
  elseif self.phase == "item_party" then
    self:drawItemParty()
  elseif self.phase == "item_move" then
    self:drawItemMove()
  else
    self:drawMessage()
  end
end

function M:drawBattlefieldSafe()
  self:ensureBattlefieldLoaded()
  -- Fill first, exactly as the classic path does before `drawField`: this
  -- screen declares itself opaque, so the stack stops drawing the overworld
  -- and clears the UI canvas transparent -- and every pixel the arena does not
  -- cover (a frame where the arena image failed to load, the seams a shake
  -- translate opens) would otherwise show whatever was in the canvas last.
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.rectangle("fill", 0, 0, Battlefield.WIDTH, Battlefield.HEIGHT)
  local eng = {
    Font = engine and engine.Font,
    Sprites = engine and engine.Sprites,
    SpriteRenderer = engine and engine.SpriteRenderer,
    sprites = Gen.spriteCatalog(self.game),
    game = self.game,
  }
  local ctx = self:battlefieldCtx()
  pcall(Battlefield.draw, self, ctx, eng)
  self:drawMenuBand()
  love.graphics.setColor(1, 1, 1, 1)
end

-- ------- animations
--
-- The engine authors every battle animation against the classic layout: one
-- player pic low-left, one enemy pic high-right. Four monsters means four
-- anchors, so each frame is translated by the distance between the anchor it
-- was drawn for and the slot that actually acted.
--
-- Rigid, whole-frame translation and never a scale, for the reason WideBattle
-- gives when it does the same thing: an animation is a set of OAM sprites laid
-- out relative to each other, and moving them apart individually pulls it to
-- pieces.

-- Where the classic layout puts the two pics an animation was authored around.
local CLASSIC_PLAYER = { x = STAGE_ALLY.x, y = 40 }
local CLASSIC_ENEMY = { x = STAGE_FOE.x, y = STAGE_FOE.y }

-- ------- move / catch SFX (AnimPlayer pollEffects + hit thuds)
--
-- Mirrors BattleState's anim hold: update → pollEffects → playAnimSound /
-- SFX_TINK; on completion, PlayApplyingAttackSound-style effectiveness thud.
-- Derived client-side from the following effectiveness line (no PROTOCOL).

-- MediatedBattle's reading, shared: both carts' spellings of the line
-- (pokecrystal's "It's super-effective!" carries a hyphen).
local function hitSfxFromText(text)
  return Mediated.hitSfxFromText(text)
end

-- Peek the message queue for the effectiveness line (or a following drain,
-- which means a damaging hit with neutral matchup → Damage thud).
function M:peekHitSfx()
  local sawDrain = false
  local function remap(sfx)
    if not sfx then return nil end
    return {
      sound = Gen.sfx(self.game, sfx.sound),
      pitch = sfx.pitch,
    }
  end
  for _, row in ipairs(self.messages or {}) do
    if type(row) == "table" then
      if row.anim then break end
      if row.text then
        local sfx = remap(hitSfxFromText(row.text))
        if sfx then return sfx end
      end
      if row.drain then sawDrain = true end
      if row.faintfx then sawDrain = true end
    elseif type(row) == "string" then
      local sfx = remap(hitSfxFromText(row))
      if sfx then return sfx end
    end
  end
  if sawDrain then
    return { sound = Gen.sfx(self.game, "Damage"), pitch = 0x20 }
  end
  return nil
end

function M:playAnimSound(soundMove)
  if self.gen3 then return end
  local Sound = engine and engine.Sound
  if not Sound then return end
  local data = self.game and self.game.data
  if not data then return end
  local animName = self.anim and self.anim.anim
  local mdef = data.moves and data.moves[soundMove]
  if animName == "GROWL" or animName == "ROAR" then
    local from = self.anim and self.anim.from
    local battler = from and self:shownBattlerAt(from)
    local species = battler and battler.mon and battler.mon.species
    if species and Sound.playMoveCry then
      pcall(Sound.playMoveCry, data, species,
        mdef and mdef.anim and mdef.anim.tempo)
    end
    return
  end
  if mdef and mdef.anim then
    if Sound.playMove then
      pcall(Sound.playMove, data, mdef.anim)
    elseif mdef.anim.sound and Sound.play then
      pcall(Sound.play, data, mdef.anim.sound)
    end
  end
end

-- Soft-fail Sound for one AnimPlayer event (move sound or catch SFX_TINK).
function M:applyAnimEffect(ev)
  if type(ev) ~= "table" then return end
  if ev.sound then self:playAnimSound(ev.sound) end
  if ev.effect == "SFX_TINK" then
    local Sound = engine and engine.Sound
    local data = self.game and self.game.data
    if Sound and Sound.play and data then
      pcall(Sound.play, data, Gen.sfx(self.game, "Tink"))
    end
  end
end

function M:pollAnimEffects()
  local player = self.animPlayer
  if not (player and player.pollEffects) then return end
  local ok, events = pcall(player.pollEffects, player)
  if not ok or type(events) ~= "table" then return end
  for _, ev in ipairs(events) do
    self:applyAnimEffect(ev)
  end
end

-- Effectiveness thud after the flash (BattleState:applyHitFx sfx half).
function M:applyPendingHitFx()
  local hit = self.pendingHit
  self.pendingHit = nil
  if not hit or not hit.sfx then return end
  -- Gen 3: the SE_* name Gen.sfx mapped (peekHitSfx), through the cart's own
  -- sound-effect table.
  if self.gen3 then
    local name = type(hit.sfx) == "table" and hit.sfx.sound or hit.sfx
    if type(name) == "string" then Gen3.audio.playSe(name) end
    return
  end
  local Sound = engine and engine.Sound
  local data = self.game and self.game.data
  if not (Sound and data) then return end
  if type(hit.sfx) == "table" then
    if Sound.playMove then
      pcall(Sound.playMove, data, hit.sfx)
    elseif hit.sfx.sound and Sound.play then
      pcall(Sound.play, data, hit.sfx.sound)
    end
  elseif Sound.play then
    pcall(Sound.play, data, hit.sfx)
  end
end

-- Solo's no-AnimPlayer branch: play the move's sound table entry once.
function M:playMoveAnimFallback(row)
  if self.gen3 then return self:playGen3RowSound(row) end
  local data = self.game and self.game.data
  local Sound = engine and engine.Sound
  if not (data and Sound and row and row.anim) then return end
  local mdef = data.moves and data.moves[row.anim]
  local anim = mdef and mdef.anim
  if row.anim == "GROWL" or row.anim == "ROAR" then
    local from = row.from
    local battler = from and self:shownBattlerAt(from)
    local species = battler and battler.mon and battler.mon.species
    if species and Sound.playMoveCry then
      pcall(Sound.playMoveCry, data, species, anim and anim.tempo)
    end
  elseif anim and anim.sound then
    if Sound.playMove then
      pcall(Sound.playMove, data, anim)
    elseif Sound.play then
      pcall(Sound.play, data, anim.sound)
    end
  end
end

function M:startAnim(row)
  -- Is this a real move, or one of the engine's ball markers? Every marker ends
  -- in `_ANIM` (`TOSS_ANIM`, `SHAKE_ANIM`, `HIDEPIC_ANIM`, …), and the old
  -- filter named three of the seven by hand -- so a ball throw printed "used
  -- TOSS_ANIM!" over the thrower's head and made the thrower lurch at it.
  local moveAnim = type(row.anim) == "string" and row.anim ~= ""
    and not row.anim:find("_ANIM", 1, true)
  -- Trainer callout over the human who ordered this attack (Gen1 battlefield),
  -- and the beat behind it. `splitCalloutBeat` raises the bubble either way;
  -- when it answers true it has also put this row back at the head of the
  -- queue, so the shout gets the next half-second to itself and everything
  -- below -- the lunge, the AnimPlayer, the hit sfx -- runs when the row comes
  -- round again. Nothing here is started in the meantime: an animation held
  -- open across a beat would be drawn over a field the beat exists to leave
  -- still.
  if moveAnim and self:splitCalloutBeat(row) then return true end
  self.anim = row
  self.animHold = nil
  self.animDwell = nil
  self.pendingHit = nil
  -- One of Gen 3's general clips (`medRows`' `general3`): its own look on the
  -- arena, held while it plays -- the cart's `playanimation` is waited on
  -- before the script goes on -- and nothing for a move's lunge, hit or the
  -- engine's AnimPlayer, which knows no such id.  Off the arena it is a beat
  -- with nothing to draw.
  if row.general3 then
    local span = self:startGeneralLook3(row)
    if span then
      self.animHold = span
      return true
    end
    self.anim = nil
    return false
  end
  -- The arena's half of the same row. The attacker leans in for a real move;
  -- the markers are the throw itself -- the arc, the recall, each wobble and
  -- the burst -- one per queued row, each held for as long as it plays.
  --
  -- Draw-only and battlefield-only: the classic 160×144 stage and Gen 2 run the
  -- engine's AnimPlayer over these same rows below, unchanged.
  if self:usesBattlefield() then
    if moveAnim then
      -- The defender's flash and the field's nudge ride the drain row behind
      -- this one, so a move that misses only lunges.
      --
      -- Resolved rather than read straight off `row.from`, for the same reason
      -- `ballTargetSlot` resolves: a host-sim row (`coop_wild` / `coop_npc`,
      -- queued by CoopField) carries `attackerIsPlayer` and no `from` at all.
      -- `emitFx("lunge", nil)` produced a slotless record that
      -- `battlefieldFxCtx` then dropped -- so those two modes never lunged
      -- once, and paid for a dead fx record on every move to not do it.
      local lunger = row.from
      if lunger == nil then
        local isFoe = self:actorIsFoe(row)
        if isFoe ~= nil then lunger = self:seatOnSide(isFoe) end
      end
      -- Still nobody: emit nothing. A lunge that cannot name a seat is a
      -- record the ctx projection throws away one frame later.
      if lunger ~= nil and row.quiet then
        -- K22: a beat that is not the monster's own use of the move -- the
        -- look alone on the seat the row names, no lunge (`startQuietAnim`).
        -- Quiet alone: a host-sim TELEPORT alias keeps the path below.
        self:startQuietAnim(row, lunger)
      elseif lunger ~= nil then
        local setup = CHARGE_SETUP_MOVES[row.anim] and tonumber(row.amount) == 1
        local slideDown = row.anim == "SLIDE_DOWN_ANIM"
        local flyCharge = row.anim == "TELEPORT" and self:slotVanishKind(lunger) == "fly"
        local already = self.vanishFlow and self.vanishFlow[lunger]
        -- First DIG/FLY on a seat is the charge even without amount=1 (Gen 2
        -- host-sim charge may omit the anim, and a mediated row may drop
        -- amount). A second DIG/FLY with the hold open is the release.
        local firstVanish = VANISH_MOVES[row.anim] and not already
        if firstVanish or slideDown or flyCharge or (VANISH_MOVES[row.anim] and setup and not already) then
          self:startVanish((row.anim == "DIG" or slideDown) and "dig" or "fly", lunger)
          self:startChargeVfx(row, lunger)
        elseif VANISH_MOVES[row.anim] and already then
          self:clearVanishAt(lunger)
          self:emitFx("emerge", lunger)
          self:emitFx("lunge", lunger)
          self:startMoveVfx(row, lunger)
        elseif setup then
          self:startChargeVfx(row, lunger)
        else
          self:emitFx("lunge", lunger)
          self:startMoveVfx(row, lunger)
        end
      end
    elseif row.anim == "STATUS_AFFECTED_ANIM" then
      -- Red's FLY / charge cut short, or released (pokered
      -- `.FlyOrChargeEffect`): EnemyFlashAnim's SE_SHOW_MON_PIC puts the
      -- hidden monster back -- the arena's emerge, under the shimmer its
      -- `vfx` row carries (Vfx.CART_ANIM_LOOK).
      local seat = row.from
      if seat ~= nil and self.vanishFlow and self.vanishFlow[seat] then
        self:clearVanishAt(seat)
        self:emitFx("emerge", seat)
      end
    elseif row.anim == "SLIDE_DOWN_ANIM" then
      -- Red's DIG turn 1 (pokered ChargeEffect's SLIDE_DOWN_ANIM, K22): the
      -- monster sinks and stays out of sight, FLY's vanish in the ground's
      -- version; DIG's release or STATUS_AFFECTED_ANIM brings it back.  The
      -- rumble is the row's `vfx` (Vfx.CART_ANIM_LOOK).
      local seat = row.from
      if seat ~= nil and not (self.vanishFlow and self.vanishFlow[seat]) then
        self:startVanish("dig", seat)
      end
    elseif row.anim == "BLOCKBALL_ANIM" then
      -- TossBallAnimation's `.BlockBall` (K22): the trainer knocks the ball
      -- away, so the throw TOSS_ANIM opened is over.
      self:clearBallFlow()
    elseif row.anim == "ENEMY_HUD_SHAKE_ANIM" then
      -- pokered EnemyHUDShakeAnim (SE_SHAKE_ENEMY_HUD), PoisonEffect's and
      -- FreezeBurnParalyzeEffect's on a side-effect status the player's move
      -- landed: the plate of the seat the row names shakes, nothing else does.
      if row.from ~= nil then self:emitFx("hudshake", row.from) end
    elseif row.anim == "SHAKE_SCREEN_ANIM" then
      -- ShakeScreenAnim (SE_SHAKE_SCREEN), PoisonEffect's on the enemy's
      -- side-effect poison: the whole field jolts, the cart's screen shake.
      self:emitFx("shake", row.from)
    else
      self:startBallFx(row)
    end
  elseif row.anim == "STATUS_AFFECTED_ANIM" then
    -- Classic: the pic a cut-short FLY hid is shown again (SE_SHOW_MON_PIC);
    -- the engine's own clip plays below.
    if row.from ~= nil and self.vanishFlow and self.vanishFlow[row.from] then
      self:clearVanishAt(row.from)
    end
  elseif moveAnim then
    -- Classic 160×144: same charge/release hold, no theatre particles.
    local lunger = row.from
    if lunger == nil then
      local isFoe = self:actorIsFoe(row)
      if isFoe ~= nil then lunger = self:seatOnSide(isFoe) end
    end
    if lunger ~= nil then
      local setup = CHARGE_SETUP_MOVES[row.anim] and tonumber(row.amount) == 1
      local slideDown = row.anim == "SLIDE_DOWN_ANIM"
      local already = self.vanishFlow and self.vanishFlow[lunger]
      -- ...and FLY's TELEPORT charge as the Red referee sends it (K22's
      -- quiet one) hides a seat not hidden yet.
      local flyCharge = (row.anim == "TELEPORT" and self:slotVanishKind(lunger) == "fly")
        or (row.quiet and flyChargeTeleport(row) and not already)
      local firstVanish = VANISH_MOVES[row.anim] and not already
      if row.quiet and VANISH_MOVES[row.anim] and already and not setup then
        -- A quiet FLY / DIG on a hidden seat (K22) is the monster coming back
        -- with no strike (pokecrystal AppearUserRaiseSub after a miss): the
        -- pic shows again and the strike's clip is not played.
        self:clearVanishAt(lunger)
        self.pendingHit = nil
        self.animHold = FX_SPAN.fly
        return true
      elseif firstVanish or slideDown or flyCharge
          or (VANISH_MOVES[row.anim] and setup and not already) then
        self:startVanish((row.anim == "DIG" or slideDown) and "dig" or "fly", lunger)
        self.pendingHit = nil
        -- Skip the landing AnimPlayer: that clip is the strike.
        self:playMoveAnimFallback(row)
        self.animHold = (row.anim == "FLY" or flyCharge) and FX_SPAN.fly or FX_SPAN.dig
        return true
      elseif VANISH_MOVES[row.anim] and already then
        self:clearVanishAt(lunger)
      end
    end
  end
  -- Ball chain: HIDEPIC / SHOWPIC gate foe stage pics (engine enemyHidden).
  if row.anim == "HIDEPIC_ANIM" then
    self.foePicHidden = true
  elseif row.anim == "SHOWPIC_ANIM" then
    self.foePicHidden = nil
  elseif row.anim == "POOF_ANIM" and not self.gen3 then
    -- Intro send-out and catch ball chain both play SFX_BALL_POOF. (Gen 3's
    -- is the SE_BALL_OPEN playGen3RowSound plays for the same row.)
    local Sound = engine and engine.Sound
    if Sound and Sound.play then
      pcall(Sound.play, self.game.data, Gen.sfx(self.game, "Ball_Poof"))
    end
  end
  local hitSfx = self:peekHitSfx()
  if hitSfx then self.pendingHit = { sfx = hitSfx } end
  if not (self.animPlayer and self.animPlayer.start) then
    -- No animation data in this build: play the move SFX once (solo's
    -- no-player branch) and the hit thud, then let the messages carry on.
    self:playMoveAnimFallback(row)
    self:applyPendingHitFx()
    -- ...unless the arena took the row over. There is no engine animation to
    -- wait on, but there is a throw in the air, and the dwell in `update` is
    -- what holds the queue for it.
    if self.animHold then return true end
    self.anim = nil
    return false
  end
  -- Face the flash the way *this* screen lays out the field. Host-sim rows
  -- carry the engine's absolute `attackerIsPlayer`, which is wrong for a
  -- side-b guest whose own pair sits on the player half; `from` + foeSide is
  -- always viewer-true when present.
  local isPlayer
  if row.from ~= nil then
    isPlayer = not self:foeSide(row.from)
  elseif row.attackerIsPlayer ~= nil then
    isPlayer = row.attackerIsPlayer
  else
    isPlayer = true
  end
  local ball = self.medBall
  local opts = {
    shakes = row.amount,
    ball = ball,
    ballFlicker = ball == "MASTER_BALL" or ball == "ULTRA_BALL" or nil,
  }
  local ok = pcall(self.animPlayer.start, self.animPlayer, row.anim, isPlayer, opts)
  if not ok then
    self:playMoveAnimFallback(row)
    self:applyPendingHitFx()
    -- Same as above: the arena's effect outlives the player that refused to
    -- start, and the dwell holds the row for it.
    if self.animHold then return true end
    self.anim = nil
    return false
  end
  -- Frame-0 sound/effect rows fire immediately (BattleState after start).
  self:pollAnimEffects()
  return true
end

-- How far to shift this animation so it lands on the slot that acted.
--
-- Measured to the pic's *drawn* origin rather than to its raw `SLOT_POS`, so a
-- slot that draws at FOE_SCALE has its flash land on the monster rather than
-- four to eight pixels above and left of it (M:picOriginFor). The sprite is
-- looked up for the same reason the pic does: the offsets depend on how big it
-- is, and only it can say. Classic player vs enemy anchors follow the viewer
-- (foeSide), matching `viewPos`, not raw side "a".
--
-- **Ally Y is not shifted.** Coop parks back pics near y=50 (clear of the foe
-- panel); AnimPlayer authors every player-side effect against the classic
-- back-pic anchor at y=40. Adding that delta to the flash buried it under the
-- message box -- foe attacks (anchored near y=0) kept working, player attacks
-- looked like they never played. X still tracks the 2-on-2 slot so a partner
-- at x=34 does not flash over the lead at x=2.
function M:animOffset(row)
  local index = row and row.from
  if not index then return 0, 0 end
  local battler = self:shownBattlerAt(index)
  local x, y = self:picOriginFor(index, battler and battler.sprite)
  if not x then return 0, 0 end
  local foe = self:foeSide(index)
  local from = foe and CLASSIC_ENEMY or CLASSIC_PLAYER
  if foe then
    return x - from.x, y - from.y
  end
  return x - from.x, 0
end

function M:drawAnim()
  local row = self.anim
  if not (row and self.animPlayer and self.animPlayer.draw) then return end
  local dx, dy = self:animOffset(row)
  love.graphics.push()
  love.graphics.translate(dx, dy)
  pcall(self.animPlayer.draw, self.animPlayer)
  love.graphics.pop()
end

-- ------- exp
--
-- Applied only to *your* monster, on your own client, for the reason the whole
-- co-op design keeps running into: the host resolves every slot but holds the
-- real party for only one of them. Every client sees every exp event; three of
-- them ignore each one.
--
-- The host does not send a number to add. It sends what was beaten and how
-- many shared in beating it, and each client prices that for itself through
-- the engine's own Experience.apply -- which is also what divides the stat
-- exp, raises the stats and decides whether a level was crossed. Applying a
-- host-computed number instead would skip all three.

-- The refereed modes whose losing side is a *trainer's*, and so the only ones
-- that pay the x1.5. A positive list rather than a "not wild" test, so a mode
-- added later pays the wild rate until somebody decides otherwise: paying too
-- little is a number a player never notices, paying too much is inflation that
-- cannot be taken back. Mirrors src/MediatedBattle.lua's reading of the same
-- rule from the other side of the same event.
local EXP_TRAINER_MODES = { coop_npc = true }

-- Warn once per screen rather than once per award, on the same reasoning
-- src/MediatedBattle.lua's `warnNoExp` gives: a fight that cannot resolve one
-- award usually cannot resolve the next either, and forty identical lines in
-- the log describe one fact.
function M:warnNoExp(why)
  if self.expWarned then return false end
  self.expWarned = true
  mod.log:warn("no EXP could be awarded for a knockout in this battle (%s), so "
    .. "the fight still plays out but nothing levels up -- report this with "
    .. "the game version; levelling still works in ordinary battles",
    tostring(why))
  return true
end

-- Where the monster behind an *uploaded fight sheet* sits in the party.
--
-- **The two referees count in different spaces, and this is the translation.**
-- The intermediator only ever saw `Mediated.snapshotMons(game, mine.party)`, so
-- its `mon` is an index into that -- and `snapshotMons` skips any monster it
-- cannot describe (no stats, no species, no moves), which shifts every index
-- after the skip. The sheets stamp the party position they were cut from
-- (`slot`, 0-based), so the position is read back off the sheet rather than
-- assumed to be the array index.
--
-- **The discriminator is the row, not the screen**: `medRows` stamps `med` on
-- every `exp` row it builds and CoopSim's own events carry none, so a queued
-- batch stays readable however it was assembled -- rather than depending on
-- `self.mediated`/`self.medMine` still holding whatever they held when the
-- event arrived, several seconds of message queue earlier.
--
-- No uploaded party (a harness driving the screen directly, or an event that
-- somehow arrives before the upload) leaves the index alone: that is exactly
-- the behaviour this replaces. A sheet index the upload has nothing at is a
-- referee talking about a monster this client never sent it -- `nil`, refused
-- by the caller, rather than resolved through a fallback that would quietly
-- pay whoever happened to sit at that number.
function M:medPartySlot(sheetIndex)
  local mine = self.medMine
  if type(mine) ~= "table" or #mine == 0 then return sheetIndex end
  local sheet = mine[sheetIndex]
  if type(sheet) ~= "table" then return nil end
  local slot = tonumber(sheet.slot)
  if not slot then return sheetIndex end
  slot = math.floor(slot) + 1
  if slot < 1 then return sheetIndex end
  return slot
end

function M:gainExp(event)
  if event.slot ~= self.mine then return end
  -- No EXP in a fight between players (Mediated.LINK_MODES): pokered
  -- GainExperience returns in a link battle and Gold reloads the party after
  -- one; neither referee pays any there, and a hub that did is refused.
  if Mediated.LINK_MODES[self.mode] then return end
  local slot = self.sim:slot(self.mine)
  local battler = slot and slot.battler

  -- EXP.ALL, the way the original splits it: the monster that fought takes
  -- half, and the other half is divided again across the whole living party.
  -- The engine expresses that as a *divisor* rather than a fraction, so
  -- holding one doubles the divisor on the first pass and the second pass
  -- divides by the party size on top.
  local save = self.game.save
  local generation = Gen.generation(self.game)
  local party = (save and save.party) or {}
  local expAll = generation ~= 2
    and save and save.inventory and (save.inventory.EXP_ALL or 0) > 0
  -- Gen 2's EXP.SHARE, which is not EXP.ALL: a HELD item found on the party by
  -- id, halving the pool once for both passes, with the second pass paying the
  -- holders only. See `src/Exp2.lua` and MediatedBattle's twin of this block.
  -- Taken before the first pass, since that pass can level a holder.
  local shareHolders = (generation == 2) and Exp2.holders(party) or nil
  local halved = shareHolders ~= nil and #shareHolders > 0

  -- **Which monster is being paid**, and it is no longer "the one standing
  -- there".
  --
  -- Vanilla pays every party member that was ever in against the fallen foe
  -- and is still alive (BattleState:3795-3801 walks `save.party` for its
  -- participant flags, not the field), so a knockout can owe a monster that
  -- has been sitting in its ball since the second turn. The referee names it:
  -- `slot` is still the seat, and gates the award to its owner; `mon` is a
  -- 0-based index into that seat's party. One event per paid participant --
  -- so this runs once per owed monster, and nothing here collapses two of
  -- them into one line.
  --
  -- The seat's party is the same table `save.party` is for our own seat
  -- (src/Coop.lua hands the live party in), and it is the one read here
  -- because the seat is what the index counts. Falling back to `save.party`
  -- costs nothing and lets a screen assembled without a sim slot still pay.
  --
  -- No `mon` at all falls back to the active monster: a PROTOCOL 21 referee
  -- that predates the field pays whoever was standing, and so does CoopSim's
  -- own divisor-0 fallback (src/CoopSim.lua:1310-1324, mirroring
  -- BattleState:3802-3804). An index that names nothing pays nobody rather
  -- than paying the active by accident -- the guard below returns.
  --
  -- **And the two referees do not count in the same space.** CoopSim emits
  -- `mon` as a position in the *seat's* party (src/CoopSim.lua:1351,
  -- `row.index - 1`), which is the roster read below. The intermediator counts
  -- in the party this client *uploaded* -- `Mediated.snapshotMons` skips a
  -- monster it cannot describe, so one skip shifts every index after it, and
  -- reading a hub index straight off the roster pays the wrong party member
  -- (and writes its Stat Exp, its level and its new moves onto them too). The
  -- mediated rows are translated sheet -> `sheet.slot` -> party position by
  -- `medPartySlot`, the same two-step src/MediatedBattle.lua's
  -- `paidSheetIndex` + `savePartyIndex` take. See `medPartySlot` for the
  -- discriminator.
  local index = tonumber(event.mon)
  local mon
  local paidAt
  if index then
    local roster = (slot and slot.party) or party
    local at = math.floor(index) + 1
    if event.med then at = self:medPartySlot(at) end
    paidAt = at
    mon = at and roster[at]
    -- An index that resolves to nobody pays nobody -- but it says so. Silence
    -- here read in play as "this knockout was worth nothing", which is the one
    -- reading it is never allowed to have: it is a referee naming a monster
    -- this client does not hold, and the player is owed exp nobody paid.
    if not mon then
      self:warnNoExp(event.med
        and "the referee paid a party member this client never uploaded"
        or "the referee named a party member this screen does not hold")
      return
    end
  else
    mon = battler and battler.mon
    paidAt = slot and slot.active
  end

  local eng = engine
  local def = mon and event.species and (event.foreign
    or (self.game.data.pokemon or {})[event.species])
  -- Which generation's formula prices this faint. The referee's facts are
  -- generation-free; everything downstream of them is not. See MediatedBattle's
  -- twin of this branch and `src/Exp2.lua`.
  if not (mon and def) then return end
  if generation == 2 then
    if not Exp2.available() then return end
  elseif not (eng and eng.Experience) then
    return
  end

  -- Is the paid monster the one on the plate? Everything the *display* does
  -- below hangs on this and nothing else does: a benched award is text only.
  local active = (battler ~= nil) and (battler.mon == mon)

  -- Everyone still standing on the winning side shares it, exactly as the
  -- engine divides a solo battle between its own participants -- so a co-op
  -- knockout is worth half each, not full each. Holding an EXP.ALL doubles
  -- the divisor: that is how the original expresses "half now, half spread".
  --
  -- Two spellings for one number, because two referees send it. CoopSim (the
  -- host-simulated path) has always called it `winners`; the intermediator
  -- calls it `participants` (src/BattleSim/events.lua, and the JS twin beside
  -- it). `participants` is preferred where both are present, and the fallback
  -- is *not* a default of 1: a share count that arrived under the newer name
  -- and was read under the older one would divide by one and pay every winner
  -- the whole knockout -- double exp for a 2-on-2, silently.
  local winners = math.max(1,
    tonumber(event.participants) or tonumber(event.winners) or 1)

  -- Wild or trainer, decided from the mode the screen already knows.
  --
  -- The trainer x1.5 is a real rule of the formula (experience.asm), so it is
  -- paid on a positive list rather than unconditionally: `coop_wild` is the
  -- party encounter, and paying it 1.5x would make the same monster worth more
  -- beaten in the MMO than beaten alone. The host-simulated path carries no
  -- mode at all (an invite-driven 2-on-2), and there the trainer record is the
  -- fact that decides it -- the same test `battlefieldFoeHumans` uses to tell
  -- an NPC fight from a player one. `coop_pvp` pays nothing either way: the
  -- intermediator awards no exp in it (BattleSim's EXP_MODES).
  local isTrainer = EXP_TRAINER_MODES[self.mode]
    or (self.mode == nil and self.trainer ~= nil)
    or false

  -- Gen 2 banks its exp on `mon.experience`; `mon.exp` is Gen 1's field and
  -- seeding it on a Gold save would leave a number nothing ever reads.
  mon.statExp = mon.statExp or {}
  if generation == 2 then
    mon.experience = mon.experience or 0
  else
    mon.exp = mon.exp or 0
  end

  -- Where the strip is *now*, read before the award lands.
  --
  -- `Experience.apply` mutates `mon.exp` and `mon.level` in place, so once it
  -- has run there is nothing left to work the starting fraction back out of --
  -- the same hazard the HP climb below documents, one field over. That is the
  -- whole job of this capture, and its only one: `startExpFill` starts from
  -- the *live* display clock and reaches for `from*` only when that clock is
  -- still nil, precisely so a second award in the same batch begins where the
  -- first fill stopped rather than rewinding to a fraction captured before it.
  --
  -- **Active only**: the strip on screen belongs to the monster standing
  -- there, and a benched award has no bar of its own to crawl. Seeding or
  -- capturing off the active battler for somebody else's award would move a
  -- clock that nothing is about to fill -- and a queued fill row would drag
  -- the active's strip to the *bench's* fraction. Classic 160×144 reads the
  -- same clock on the focused-ally HUD, so this is no longer theatre-gated.
  local wide = active
  local fromFrac, fromLevel
  if wide and active then
    self:seedExpClock(battler)
    fromFrac = battler.shownExpFrac
    fromLevel = battler.shownLevel or mon.level or 1
  end

  -- Max HP before any apply pass. A level raises both numbers on the save
  -- mon; the plate is a different table on the mediated path, so the climb
  -- is the *delta*, never a copy of save HP (the save is not taking the
  -- fight's damage).
  local oldMax = tonumber(mon.stats and mon.stats.hp)

  -- The first pass. Both arms hand back the same two values -- the list of
  -- levels reached and the raw amount the "gained N EXP" line says -- so
  -- everything below this point is generation-free again.
  local ok, levels, gained
  -- Whether the award took the traded x1.5, for the line's "a boosted": Gold's
  -- off Exp2's own OT check, Red's off GainExperience's (Mediated.expTraded1,
  -- the one reading solo and 1v1 price theirs with).
  local boosted
  if generation == 2 then
    -- `winners` is the referee's divisor unmodified: Gen 2's Share tax is the
    -- `halved` flag on the pool, not a doubling of the divisor.
    local _
    levels, gained, _, boosted = Exp2.apply(self.game, mon, def, {
      level = event.level or 1, participants = winners, isTrainer = isTrainer,
      halved = halved, save = save,
    })
    if levels == nil then return end
  else
    -- pokered GainExperience pays a monster from another OT id x1.5 -- read
    -- against this player's own save, whose party the award is paid into.
    -- Handing the formula `false` here paid a traded monster as home-grown
    -- in co-op alone, with no "a boosted" row.
    local traded = Mediated.expTraded1(self.game, mon)
    ok, levels, gained = pcall(eng.Experience.apply, self.game.data, mon,
      def, event.level or 1, isTrainer, winners * (expAll and 2 or 1), traded)
    if not ok then return end
    boosted = traded
  end

  -- The plate's name is the *active's* name, so it is only a fallback for the
  -- active: a nickname-less benched monster is named by its own species, the
  -- way `levelled` names one -- and by ITS species, not `def`, which is the
  -- monster that was beaten. Reading `def.name` here printed "FOE gained 342
  -- EXP. Points!" for every benched award.
  local ownDef = (self.game.data.pokemon or {})[mon.species]
  local name = mon.nickname or (active and battler.name)
    or (ownDef and ownDef.name) or "?"
  -- One tally per award actually applied, for the e2e to assert on.
  --
  -- Exp is the one part of a refereed fight with no visible artefact a driver
  -- can wait for: the referee emits facts, the client prices them, and the
  -- result lands in a save field. A leg that only watched the party's
  -- `experience` climb would pass just as happily if the referee never emitted
  -- anything and the number moved for some other reason -- and would fail on a
  -- fight that ended by catch, where paying nothing is correct. This counts the
  -- awards this screen actually applied, which is the fact worth asserting.
  self.expPaid = (self.expPaid or 0) + 1
  -- The cart's rows, "a boosted" and all (Mediated.gainedLine).
  self:say(Mediated.gainedLine(name, gained, boosted))

  -- ...and *then* the strip crawls, which is the cart's chronology: the line
  -- is read, and the bar answers it. Queued ahead of `levelled` deliberately
  -- -- the pill ticks over as the strip tops out (`stepExpFill`), so "grew to
  -- level N!" is printed after the plate already says N rather than a beat
  -- before it. Guarded on the queue because every other line here goes out
  -- through `say`, and a caller that stubs `say` has neither a queue nor a
  -- battler.
  --
  -- No target rides on the row. It is read off the mon when the row comes up,
  -- because the mon is *still being written to* after this point: the EXP.ALL
  -- pass below walks `save.party`, which is the same table this fighter lives
  -- in, so a target captured here would be the first half of the award rather
  -- than the whole of it -- a pill two levels short of the "grew to level N!"
  -- lines printed right beside it.
  --
  -- Queued for the active monster and no other: `active` is the same test the
  -- capture above made, so a benched award queues no fill row at all and the
  -- strip on screen is not perturbed by one landing mid-queue.
  if wide and active and self.messages then
    self.messages[#self.messages + 1] = {
      expfill = battler,
      slot = event.slot,
      name = name,
      fromFrac = fromFrac,
      fromLevel = fromLevel,
    }
  end

  self:levelled(mon, active and battler.name or nil, levels)

  -- HP climb is queued after every apply pass (EXP.ALL included), not here:
  -- a frozen `to` captured before the second pass undershoots the bar.

  -- ...and the other half, spread over everyone still standing -- including
  -- the monster that fought, exactly as the original's second pass does.
  -- Fainted party members are skipped, and no "gained EXP" line is printed for
  -- any of them: the original prints only what a level-up produces.
  --
  -- **Once per knockout, not once per award.** The engine's second pass sits
  -- outside its participant loop -- `vanillaExpAward` pays every alive
  -- participant and *then* walks the party once (BattleState:3873-3890) -- so
  -- one faint spreads one half however many monsters fought it. Here the
  -- participant loop lives on the referee and arrives as one event each, so
  -- without this a party that beat a foe with three of its own would bank the
  -- EXP.ALL half three times over.
  --
  -- The credit is armed by the faint itself in `playEvents` and spent by the
  -- first award that follows it, which is the same shape (and the same
  -- three-valued flag) src/MediatedBattle.lua uses. `nil` -- no knockout ever
  -- narrated on this screen -- runs the pass the way it always did: that is
  -- the direct-call path a harness drives, and metering an award nothing
  -- announced would silently stop paying it.
  if expAll and self.expAllCredit ~= false then
    if self.expAllCredit then self.expAllCredit = false end
    for _, member in ipairs(party) do
      if (member.hp or 0) > 0 then
        member.statExp = member.statExp or {}
        member.exp = member.exp or 0
        local gotOk, gotLevels = pcall(eng.Experience.apply, self.game.data,
          member, def, event.level or 1, isTrainer,
          winners * 2 * math.max(1, #party), Mediated.expTraded1(self.game, member))
        if gotOk then self:levelled(member, nil, gotLevels) end
      end
    end
  end

  -- ...and Gen 2's own second pass: the EXP.SHARE holders, divided by how many
  -- of them there are rather than by the party size, and taxed by the same
  -- `halved` the first pass paid. A holder that fought is in both passes on
  -- purpose -- that is the item. Metered by the same one-knockout credit, and
  -- for the identical reason; only one of the two arms is ever live on a boot.
  if halved and self.expAllCredit ~= false then
    if self.expAllCredit then self.expAllCredit = false end
    local shares = math.max(1, #shareHolders)
    for _, holderIndex in ipairs(shareHolders) do
      local member = party[holderIndex]
      if type(member) == "table" and (member.hp or 0) > 0 then
        member.statExp = member.statExp or {}
        member.experience = member.experience or 0
        local gotLevels = Exp2.apply(self.game, member, def, {
          level = event.level or 1, participants = shares,
          isTrainer = isTrainer, halved = true, save = save,
        })
        if gotLevels then self:levelled(member, nil, gotLevels) end
      end
    end
  end

  -- Stamp `maxHp` from the engine stat block: the plate prefers `mon.maxHp`
  -- (the mediated sheet spelling) over `stats.hp`, and Experience.apply only
  -- writes the latter. Without this a level-up moves the save numbers and
  -- leaves the bar out of the old maximum.
  --
  -- Current HP on a *different* display table rises by the same delta --
  -- copying save HP would heal to full, because the save is not the copy
  -- taking mid-fight damage. Same-table (host-sim) already received the
  -- gain inside Experience.apply, so it is left alone.
  local newMax = tonumber(mon.stats and mon.stats.hp)
  local grown = 0
  if newMax and newMax == newMax then
    newMax = math.floor(newMax)
    grown = newMax - math.floor(tonumber(oldMax) or newMax)
    if newMax > 0 then mon.maxHp = newMax end
  end
  local display = battler and battler.mon
  local fieldedAt = slot and tonumber(slot.active)
  local onPlate = display ~= nil and (display == mon
    or (paidAt ~= nil and fieldedAt ~= nil and paidAt == fieldedAt))
  if onPlate and display ~= mon then
    display.stats = display.stats or {}
    if newMax and newMax > 0 then display.stats.hp = newMax end
    display.maxHp = display.stats.hp or mon.maxHp
    if grown > 0 then
      local ceiling = tonumber(display.maxHp) or newMax or 0
      display.hp = math.min(ceiling, (tonumber(display.hp) or 0) + grown)
    end
    if mon.level then display.level = mon.level end
  end
  -- Climb after every apply pass so `to` is the HP the monster actually has.
  -- Active / on-plate only: a benched award has no bar (BattleState:3855).
  if onPlate and grown > 0 and self.messages then
    self.messages[#self.messages + 1] = {
      drain = battler, slot = event.slot, to = (display or mon).hp,
    }
  end
end

-- What a level-up costs, wherever it happened: a line, whatever moves come
-- with the level, and a note for the evolution check the displaced battle
-- runs on the way out. A party member that levelled on EXP.ALL still evolves
-- and still learns, though it never left its ball.
function M:levelled(mon, fallbackName, levels)
  if not (levels and #levels > 0) then return end
  local eng = engine
  local def = (self.game.data.pokemon or {})[mon.species]
  local name = mon.nickname or fallbackName or (def and def.name) or "?"
  -- Guarded on `def` as well as on the module: `movesLearnedAt` is asked what a
  -- *species* learns, and a mon whose species this build cannot name has no
  -- answer to give. Called with nil it threw into the pcall below, which was
  -- survivable but bought nothing.
  -- Gen 2 keeps its level-up table on `def.levelMoves` where Gen 1 uses
  -- `def.learnset`, and has no `Experience` module to ask -- so the lookup goes
  -- through `Exp2.movesLearnedAt`, which answers the same list shape off the
  -- Gold record. Everything after this line is generation-free.
  local learnedAt = def and (
    (Gen.generation(self.game) == 2) and Exp2.movesLearnedAt
    or (eng and eng.Experience and eng.Experience.movesLearnedAt))
  -- A move learned into a free slot below reaches the referee once, with the
  -- level-up, after the loop (contract K9) -- not once per move and then again
  -- for the level.
  local deferred, deferredLearned = self.deferMoveset, self.deferredLearned
  self.deferMoveset, self.deferredLearned = true, false
  for _, newLevel in ipairs(levels) do
    self:say(name .. " grew to\nlevel " .. tostring(newLevel) .. "!")
    -- Levelled here, so the moves it learns are decided here too -- the host
    -- cannot know, because it is not the copy that gained the level.
    --
    -- `pcall`'s two returns are read as a pair rather than through
    -- `select(2, ...)`: on failure the second return is the *error string*, and
    -- walking a string with `ipairs` throws for real -- out of the level loop,
    -- out of the award, and out of the event that carried it. So the level-up
    -- line that had already printed would have been followed by nothing at all.
    local moves
    if learnedAt then
      local okMoves, got = pcall(learnedAt, def, newLevel)
      if okMoves and type(got) == "table" then moves = got end
    end
    for _, moveId in ipairs(moves or {}) do
      self:teach(mon, name, moveId)
    end
  end
  local learned = self.deferredLearned
  self.deferMoveset, self.deferredLearned = deferred, deferredLearned
  -- Contract K9 (docs/plans/gen12-referee-gaps-fix.md): every level-up of a
  -- monster this client uploaded -- this player's own seat, fielded or
  -- benched, with or without a new move -- tells the referee its new level,
  -- stats and max HP beside the current move list, so the referee rebuilds
  -- the battle stats as the cart does after a level-up in battle (pokered /
  -- pokecrystal GainExperience).  Mediated fights only (`syncFightMoves`);
  -- the host-sim path levels its own copy, and Gen 3 never reaches here.
  -- A partner's monsters are the partner's to report: `sheetIndexFor` only
  -- finds this player's own.  Also where a free-slot learn deferred above
  -- refreshes the host-sim FIGHT overlay -- the one other reason to call it,
  -- exactly as `teach` used to.
  if self.mediated or learned then self:syncFightMoves(mon, true) end
  self.leveledUp = self.leveledUp or {}
  self.leveledUp[mon] = true
  -- After the grew-to / teach lines for this award: queue the movie if this
  -- mon now qualifies. Bench EXP.ALL still qualifies; the movie has no seat
  -- FX off the plate, but the text, B-cancel and apply still run.
  self.messages = self.messages or {}
  EvolveFx.enqueue(self.messages, self.game, mon, self)
end

-- ------- learning a move
--
-- Applied only to *your* monster, on your own client, because only there is it
-- the live party entry that the save keeps. Every client sees the event; three
-- of them ignore it.
--
-- A free slot is learned this fight (save mon, FIGHT overlay, PROTOCOL 28).
-- A full set is still a choice only this owner can make -- and opening the
-- forget menu here would stall the other humans through the hub's choice
-- timeout -- so it is announced and banked for `offerForgets` after the
-- screen pops. 1v1 / wild opens the prompt mid-award; see MediatedBattle.
function M:learnMove(event)
  if event.slot ~= self.mine then return end
  local slot = self.sim:slot(self.mine)
  local mon = slot and slot.battler and slot.battler.mon
  if not mon then return end
  self:teach(mon, mon.nickname or slot.battler.name, event.move)
end

function M:teach(mon, name, moveId)
  if self.gen3 then return self:teach3(mon, name, moveId) end
  local data = self.game and self.game.data
  local status = LearnMove.apply(mon, moveId, data)
  if status == "missing" or status == "known" then return end
  local def = type(data) == "table" and (data.moves or {})[moveId] or nil
  name = name or "?"

  if status == "learned" then
    self:say(name .. " learned\n" .. ((def and def.name) or moveId) .. "!")
    -- Inside a level-up `levelled` sends the list once, with the level (K9).
    if self.deferMoveset then
      self.deferredLearned = true
    else
      self:syncFightMoves(mon)
    end
    return
  end

  self.toLearn = self.toLearn or {}
  self.toLearn[#self.toLearn + 1] = { mon = mon, move = moveId }
  self:say(name .. " is trying to\nlearn "
    .. ((def and def.name) or moveId) .. "!")
end

-- Which uploaded sheet a save-party mon sits behind. Inverse of
-- `medPartySlot`: identity on the live party table, then the sheet whose
-- stamped `slot` names that position.
function M:sheetIndexFor(mon)
  if type(mon) ~= "table" then return nil end
  local slot = self:mySlot()
  local roster = (slot and slot.party)
    or (self.game and self.game.save and self.game.save.party)
  if type(roster) ~= "table" then return nil end
  local partyIndex
  for i, entry in ipairs(roster) do
    if entry == mon then partyIndex = i; break end
  end
  if not partyIndex then return nil end
  local mine = self.medMine
  if type(mine) ~= "table" or #mine == 0 then return partyIndex end
  for i = 1, #mine do
    if self:medPartySlot(i) == partyIndex then return i end
  end
  return nil
end

-- Host-sim: `curMoves` is the same table as `mon.moves`, so the free-slot
-- write is already live. Mediated: rebuild the sheet and publish PROTOCOL 28
-- so the referee executes the new move.
--
-- The referee's Transform / Mimic overlay (`medMoveList`) follows the cart's
-- LearnMove, as the referee's learn does (src/Hub.lua `learnTo`;
-- MediatedBattle:syncFightMoves states both carts): on Red a learn copies the
-- party's moves over the battle monster's whatever it wears, so the overlay
-- goes and FIGHT reads the monster's own list; on Gold a transformed monster
-- keeps fighting with its copies, so the overlay stays.  Only on a learn -- a
-- level-up that taught nothing resends the list unchanged and never reached
-- LearnMove.  Before wave 3 every call dropped it, so a Gold monster that
-- levelled under Transform showed its own moves while the referee fought on
-- with the copies (and read the chosen slot off those).
--
-- `grew`: the monster just levelled, so the same message carries its new
-- level, stats and max HP (contract K9; Mediated.growthOf) and the uploaded
-- sheet takes the stats.
function M:syncFightMoves(mon, grew)
  if self.gen3 then return self:syncFightMoves3(mon, grew) end
  local slot = self:mySlot()
  local battler = slot and slot.battler
  if battler and battler.mon == mon and type(battler.curMoves) == "table"
     and battler.curMoves ~= mon.moves then
    battler.curMoves = mon.moves
  end
  if not (self.mediated and self.transport and self.battleId) then return false end
  -- Never in a fight between players (MediatedBattle `syncFightMoves` has
  -- the carts' reason: no link battle learns or levels).
  if Mediated.LINK_MODES[self.mode] then return false end
  local index = self:sheetIndexFor(mon)
  if not index then return false end
  local moves = Mediated.sheetMoves(self.game, mon)
  if #moves == 0 then return false end
  local before = self.medMine and self.medMine[index] and self.medMine[index].moves
  local learned = not Mediated.sameMoveIds(before, moves)
  local growth = grew and Mediated.growthOf(self.game, mon) or nil
  if self.medMine and self.medMine[index] then
    self.medMine[index].moves = moves
    if growth then
      local sheet = self.medMine[index]
      sheet.stats, sheet.level, sheet.maxHp = growth.stats, growth.level, growth.maxHp
    end
  end
  local generation = Gen.generation(self.game)
  local sent, why = Mediated.sendMoveset(self.transport, self.battleId, index - 1, moves,
    generation, growth)
  if sent then
    Mediated.clearMoveset3(self, index - 1)
    Mediated.rememberEvolveMoves3(self, index - 1, moves, growth)
  elseif why == "send-failed" then
    Mediated.queueMoveset3(self, index - 1, moves, generation, growth)
  elseif why == "invalid" then
    Mediated.warnDrop3("moveset", index - 1, why)
  end
  if sent and learned and generation == 1 and self.medMoveList
     and battler and battler.mon == mon then
    self.medMoveList = nil
  end
  return sent
end

-- ------- nobody is saying anything
--
-- A disconnect is handled elsewhere (peerGone). This is the other shape of the
-- same problem and the one that used to hang forever: a client that is still
-- connected and has simply stopped answering. A wedged game, a closed laptop, a
-- network that drops packets without dropping the socket -- from the outside
-- all three look exactly like somebody taking their time.
--
-- **Three clocks live here, and they are three different questions.** Named,
-- because a clock nobody can name is a clock somebody re-uses for the wrong
-- silence -- which is exactly how the old self-forfeit came about.
--
--   * the **turn deadline** (`turnOpened`, COOP_TURN_TIMEOUT): host-only. One
--     per turn, over every player slot including the host's own. On expiry the
--     late slots are auto-picked (see `autoPickLate`) and the turn resolves.
--   * the **replacement-choice clock** (`waitClock`, COOP_CHOICE_TIMEOUT):
--     host-only, and untouched by any of this. A slot awaiting a send-out
--     freezes the whole field rather than one turn, so it gets the shorter
--     rope and a different mechanism -- a forced send-out, not an auto-pick.
--   * the **host-silence clock** (`hostClock`, COOP_STALL_TIMEOUT): on the
--     three replayers, who cannot resolve anything and can only ask. Two things
--     about what it measures, and both were wrong in their own direction: it
--     counts silence *from the host* rather than silence on the wire (see the
--     reset in `drainNet`), and it counts from the **handover** -- the moment
--     the host owes an answer -- rather than from the host's last message,
--     which would fold the whole of that message's narration into the silence
--     it is meant to be measuring.
--
-- One more thing lives here that is not a clock in that sense either: the
-- bottomed-out wait below (`wedgeAsked`). It is the promise `waitLine` printed
-- being kept -- when the number on screen runs out with nothing to show for
-- it, this asks the host for the field rather than sitting on "(0)".
--
-- `waitShown` is not a clock in that sense: it is how long the turn has been
-- open, ticked on all four purely so the line can appear and count down against
-- the deadline above. It enforces nothing.

-- ------- how much longer than the host's own deadline a wait is given
--
-- The wait below is bounded by the host's deadline, not by this client's copy
-- of the number -- and the two do not start together. Every client stamps its
-- countdown at *its own* handover, and a client that read the last batch faster
-- than the host reaches that moment first; on top of that the host's answer has
-- to travel. So asking at exactly COOP_TURN_TIMEOUT would fire on every turn
-- the host lets run to its deadline, on all three replayers at once, for a
-- battle with nothing wrong with it -- and each pointless snapshot would clear
-- `acted` (the wait line then misnaming who is late) and reset `waitShown` (the
-- countdown jumping back to 60), which is the same number lying again in a new
-- way.
--
-- Borrowed rather than invented, and from the closest analogue there is:
-- Config pairs COOP_ASK_TIMEOUT with COOP_ASK_GRACE for exactly this shape of
-- question -- "how much slack on top of a sixty-second budget before the side
-- that is waiting concludes the answer is never coming". This is that question
-- asked about a different sixty. (A constant of this mod's own would have to
-- live in Config.lua, which this change does not own.)
local WEDGE_GRACE = Config.COOP_ASK_GRACE

function M:tickStalls(dt)
  if self.result or self.phase == "over" then return end
  dt = stallDelta(self, dt)
  -- ------- and none of these clocks belong to a refereed fight
  --
  -- All three of them are about a *client* that has stopped answering, and all
  -- three act over mmo.coop_relay -- the forced send-out, the resync request,
  -- the "cut short" draw. On the mediated path the relay is cut at the hub, the
  -- client that used to decide decides nothing, and the two clocks that matter
  -- (BATTLE_CHOICE_TIMEOUT and BATTLE_RECONNECT_GRACE) are the
  -- intermediator's -- which is also the only party that can see whether
  -- somebody has really gone. What is left here would be a screen declaring a
  -- battle over that the referee is still running, and then hearing the outcome.
  --
  -- The one thing kept is the number on screen: `waitShown` is what the wait
  -- line counts, and a player waiting on a refereed turn is owed it just as
  -- much.
  if self.mediated then
    self.waitShown = (self.waitShown or 0) + (dt or 0)
    self:tickChoiceAck()
    return
  end

  -- ------- the clock the *screen* reads, and it starts at the handover
  --
  -- Ticked on every client rather than only the one that can act on it: the
  -- host's `waitClock` decides when to step in and a replayer has no
  -- equivalent, so without this the three people who are merely waiting are the
  -- three with nothing to look at.
  --
  -- **Ticked unconditionally, not only while `waitingOn()` answers.** It used
  -- to start when *this* client committed -- `waitingOn` is falsy for the whole
  -- of your own deliberation, and the else branch above reset it every frame of
  -- it. So a player who spent twenty seconds choosing started counting twenty
  -- seconds late and was reading "(20)" at the moment the host's deadline fired
  -- and picked for everybody. The number promised something that had already
  -- happened.
  --
  -- What it counts now is time since the turn opened, because that is what the
  -- deadline it is counting against measures. The reset lives at the
  -- messages->choose handover in `update`, beside `openTurn` -- one event, and
  -- every client reaches it from its own copy of the same batch of messages.
  -- `COOP_WAIT_HINT` still decides when any of it is *shown* (see `waitLine`),
  -- so an ordinary turn still says nothing.
  self.waitShown = (self.waitShown or 0) + (dt or 0)

  if self.host then
    if self.sim:awaitingChoice() then
      -- ------- clock two: the replacement choice, exactly as it was
      --
      -- A choice nobody answers stops the battle dead -- the field refuses to
      -- resolve while any slot is awaiting -- so it gets the *shorter* clock:
      -- a player still picking a move holds up one turn, a player who has not
      -- answered a faint holds up everything, and theirs is the easier
      -- decision of the two. Resolved by sending out whatever was next rather
      -- than waiting forever.
      self.waitClock = (self.waitClock or 0) + dt
      if self.waitClock >= Config.COOP_CHOICE_TIMEOUT then
        self.waitClock = 0
        local slot = self.sim:awaitingChoice()
        if slot then
          self:applyReplace({ slot = slot.index,
                              index = self.sim:hasReserve(slot),
                              forced = true })
        end
      end
      return
    end
    self.waitClock = 0

    -- ------- clock one: the turn deadline
    --
    -- **The old clock here ran backwards.** It only ticked while the host's own
    -- phase was "wait" -- that is, only once the host had *already committed*
    -- -- and it ended in `forfeitSilent`, which excludes the host's own slot.
    -- So the one player who had answered was the one being clocked, and the
    -- one who had not was bounded by nothing at all: an idle host held the
    -- other three forever, and a committed host wrote off whoever it was
    -- waiting for. Both halves are gone.
    --
    -- What replaces it does not care whose phase is what. The deadline belongs
    -- to the *turn*, it is stamped when the turn becomes decidable (see
    -- `openTurn`), and on expiry every slot that still owes an action is
    -- picked for -- the host's own included. Nobody is ever written off for
    -- being slow; the battle simply moves.
    --
    -- Frozen while a replacement pause is live (the early return above): that
    -- silence belongs to the other clock, and letting this one run through a
    -- 30-second pause would fire it the instant the pause cleared, on players
    -- who had not been asked anything yet.
    if self.turnOpened then
      self.turnOpened = self.turnOpened + dt
      if self.turnOpened >= Config.COOP_TURN_TIMEOUT then
        -- Disarmed before the pick, not after: `autoPickLate` resolves the
        -- turn, and the batch of messages that produces keeps `tickStalls`
        -- running -- an armed clock still past its deadline would fire again
        -- on the very next frame, and every frame after it. The turn that
        -- resolves re-arms it at the handover (see `openTurn`).
        --
        -- ...unless nothing was filed, which is now three cases rather than
        -- one: a sim with no `defaultAction` to ask, the messages phase (the
        -- previous turn is still being read -- nobody is late for a menu they
        -- have not been offered), and a slot `defaultAction` cannot answer for,
        -- which abandons the whole attempt rather than filing half a turn. All
        -- three re-arm rather than leaving the clock dead, so the wait stays
        -- bounded and the next expiry tries again on a field that has moved.
        self.turnOpened = nil
        if not self:autoPickLate() then self.turnOpened = 0 end
      end
    end
    return
  end

  -- ------- the wait that outlived the number printed on it
  --
  -- **This is the reported "(0)" freeze, and it is a lost message rather than
  -- a broken clock.** A replayer commits, goes to `wait`, and from then on the
  -- only thing that can move it is the host's next `res` -- so a message
  -- dropped in either direction wedges it: an `act` that never arrived leaves
  -- the host waiting for an answer this client believes it gave, and a `res`
  -- that never arrived leaves this client waiting for a turn the host believes
  -- it sent. Either way the countdown on screen runs to zero and sits there.
  --
  -- Neither clock below covered it. `hostClock` is reset by *any* traffic --
  -- another player's `act`, the host's answer to somebody else's resync -- so
  -- in a chatty group it never reaches COOP_STALL_TIMEOUT at all; and even at
  -- 75 seconds it is longer than the 60 this client is counting down. The only
  -- thing that unwedged the battle was the host's own turn deadline, a full
  -- minute later, which then auto-picked away the turn this player had already
  -- taken.
  --
  -- So the promise the number makes is kept by the client that made it: when
  -- the budget on screen runs out with nothing to show for it, ask the host for
  -- the field. One request per wait -- `wedgeAsked` is cleared at the handover
  -- beside `waitShown` -- so a slow turn costs one message and not a storm, and
  -- the host's answer is addressed to the asker alone (see the `resync`
  -- handler). What comes back puts this client right: see `M:unwedge`.
  --
  -- Never while spectating (that wait is permanent by design and has nothing to
  -- ask about), never mid-replacement, and never on the host -- the host is the
  -- thing being waited *for*, and its own deadline is what bounds it.
  if self.phase == "wait" and not self.replacing and not self.wedgeAsked
     and not self:spectating()
     and (self.waitShown or 0) >= Config.COOP_TURN_TIMEOUT + WEDGE_GRACE then
    self.wedgeAsked = true
    self.wedged = true
    mod.log:warn("a co-op turn has taken longer than its own deadline; asking "
      .. "the host for the field in case a message was lost")
    self:requestResync()
  end

  -- A replayer, waiting on the host.
  self.hostClock = (self.hostClock or 0) + dt
  if self.hostClock < Config.COOP_STALL_TIMEOUT then return end
  self.hostClock = 0
  if not self.stalled then
    -- First silence: assume a lost message and ask for the field. Cheap, and
    -- it repairs the ordinary case without anybody noticing.
    self.stalled = true
    mod.log:warn("the co-op battle has gone quiet; asking the host for the "
      .. "field again")
    return self:requestResync()
  end
  -- Second silence: the host is not answering at all, and nobody else can
  -- resolve a turn. Ended as a draw and said out loud, because four people
  -- sitting on a battle that will never continue is the worst outcome
  -- available.
  self.result = "draw"
  self:say("The battle was\ncut short.")
  self.phase = "messages"
  self.after = "over"
end

-- ------- the turn is now decidable: start the deadline
--
-- Stamped at **one** point, and this is it: the moment `update` hands the box
-- back from the messages phase to whatever comes next. That one point covers
-- both cases the deadline has to cover -- the first `choose` (the opening
-- "2 on 2 battle!" line drains and the first menu opens) and every later one
-- (a resolved turn's events finish applying and the next menu opens) -- and it
-- has the property `tryResolve` does not: it fires when the turn is decidable
-- *to a player*, rather than when the sim finished computing the last one and
-- everybody still had twenty seconds of messages to read.
--
-- Held as seconds elapsed rather than as a timestamp, because that is what
-- every other clock on this screen is: `tickStalls` is handed `dt` and there is
-- no wall clock in here to read. Nil means "no turn is open", which is the
-- state during a replacement pause and after the deadline has fired.
--
-- Host-only. It is the host that enforces it; the number the other three see
-- is a display of the same budget (see `waitLine`), started from their own
-- side of the same event.
--
-- Never on the mediated path: the deadline it arms is enforced by
-- `autoPickLate`, which resolves a turn, and the intermediator is already
-- holding its own BATTLE_CHOICE_TIMEOUT over the same turn. Two deadlines
-- racing decide the turn on whichever fires first.
function M:openTurn()
  if not self.host or self.result or self.mediated then return end
  -- Refereed modes wait for the hub; do not arm a host-sim choice clock.
  if M.mediates(self.mode) then return end
  self.turnOpened = 0
end

-- ------- the deadline fires: pick for whoever is late
--
-- The owner's policy, and it is deliberately not the old one: **nobody
-- forfeits for being slow.** A player who has wandered off costs the table one
-- turn's worth of their monster doing something sensible, not their place in
-- the battle -- and a battle that ends because somebody answered the door is a
-- worse outcome than one that plays itself for a turn.
--
-- Every living player slot that has not filed an action gets
-- `CoopSim:defaultAction`, **the host's own slot included** -- which is the
-- half the old clock could not do and the half the reported hang needed.
--
-- `defaultAction` is asked for through a guard rather than called outright: the
-- suite builds clients over minimal sims, and a sim without one leaves the slot
-- unfiled (the turn then simply waits, exactly as it did before) rather than
-- taking the battle down inside a clock.
function M:autoPickLate()
  if not (self.host and self.sim) then return false end
  if self.result then return false end
  -- The intermediator's clock, not ours -- see `openTurn`. Belt to that brace:
  -- `tickStalls` is the only caller and it returns before reaching here, so this
  -- is for the day something else fires the deadline.
  if self.mediated then return false end
  if M.mediates(self.mode) then return false end
  -- ------- nobody is late during the narration
  --
  -- The messages phase is not a wait for an answer: it is the turn *before*
  -- this one still being read, on a box that holds every line for at least
  -- 1.6 seconds. Nobody has been offered the menu yet, so nobody can be late
  -- for it, and firing here files a turn against players who were never asked.
  --
  -- The clock's other end is closed in `tryResolve`, which disarms it the
  -- moment it commits to resolving. This is the belt to that pair of braces:
  -- the host reaches the messages phase by paths that never touch `tryResolve`
  -- at all -- the opening "2 on 2 battle!" line, and `applyReplace` playing a
  -- forced send-out's batch.
  if self.phase == "messages" then return false end
  -- Never while a slot is still owed a send-out: that pause is the other
  -- clock's, and a turn cannot resolve through it anyway.
  if self.sim:awaitingChoice() then return false end
  self.pending = self.pending or {}

  -- ------- collected for everybody first, filed for nobody until it is
  --
  -- **A partial auto-pick is an unrecoverable hang, and it used to be one file
  -- away.** `defaultAction` returns nil for a live slot with no living target,
  -- and the old loop filed whatever it did get: `tryResolve` then found a slot
  -- still owing an action and returned, leaving `pending` half full, `acted`
  -- half set, `lateNotes` sitting there ready to blame those players on some
  -- *later* turn, the deadline disarmed by the caller, and -- for the host's
  -- own slot -- `closePickers` having parked it in "wait" with no menu to
  -- answer from. Nothing left could resolve or re-arm anything.
  --
  -- So the picks are gathered before a single one is filed, and one nil is
  -- enough to abandon the whole attempt. Returning false re-arms the clock in
  -- `tickStalls`, so the next expiry tries again -- by which time the field has
  -- almost certainly moved (the slot with no target means the other side is
  -- mid-faint) and every slot can be answered for.
  local picks = {}
  for _, slot in ipairs(self.sim.slots or {}) do
    if slot.owner ~= nil and not self.sim:isDown(slot)
       and not self.pending[slot.index] then
      local action = self.sim.defaultAction
        and self.sim:defaultAction(slot.index)
      if not action then return false end
      picks[#picks + 1] = { slot = slot, action = action }
    end
  end
  if #picks == 0 then return false end

  local notes = {}
  for _, pick in ipairs(picks) do
    local slot = pick.slot
    self.pending[slot.index] = pick.action
    self:markActed(slot.index)
    -- Said out loud, per slot, in the words the forced replacement already
    -- uses (see `applyReplace`): a choice a clock made looks exactly like a
    -- choice the player made, and the four people watching are owed the
    -- difference. One line, and it fits the eighteen-column box at the
    -- longest name the wire can carry (NAME_MAX 10 + "took too long!").
    notes[#notes + 1] = { kind = "msg",
      text = (slot.name or "Someone") .. "\ntook too long!" }
    -- ...and if it was *this* client that was idle, its menus close on the
    -- state change rather than on a button it is not going to press --
    -- the same discipline the forced send-out closes the bench picker with.
    if slot.index == self.mine then self:closePickers() end
  end

  -- Carried into the turn rather than said here, so all four clients hear it:
  -- `tryResolve` puts them at the head of the events it broadcasts. Ordinary
  -- `msg` rows -- nothing new on the wire, and an older client plays them like
  -- any other line.
  self.lateNotes = notes
  self:tryResolve()
  return true
end

-- Shut whatever menu this client is sitting in, because its answer has just
-- been filed for it. Only the phases that are a *question*: `replacing` is
-- untouched, since a slot awaiting a send-out is never auto-picked.
function M:closePickers()
  local open = self.runAsk ~= nil
    or self.phase == "choose" or self.phase == "move"
    or self.phase == "target" or self.phase == "mimic" or self.phase == "switch"
    or self.phase == "item" or self.phase == "item_party"
    or self.phase == "item_move"
  if not open then return false end
  self.itemPick = nil
  self.itemPartyIndex, self.itemPartySeat = nil, nil
  -- A consent ask is a question too, and the clock has just answered it: the
  -- turn this client was going to spend on running has been spent on a move
  -- instead, so neither the wait nor the prompt has anything left to resolve.
  self.runAsk = nil
  self.phase = "wait"
  -- The cursors go back where a fresh turn would put them, so the menu that
  -- opens next turn is not still pointing at half a decision from this one
  -- (`freshTurnCursors`: FIGHT on Red / Gold, the seat's own row on Gen 3).
  self:freshTurnCursors()
  return true
end

-- ------- one turn, as a replayer sees it
--
-- Two things can be wrong with an arriving turn, and they need telling apart.
--
--   * **A gap.** Its number is not the one after the last, so a message was
--     lost. Nothing about the events in hand can repair that -- the missing
--     turn's damage is simply unknown -- so the field is asked for instead.
--   * **A mismatch.** Every turn arrived and the two copies still disagree,
--     which means a replay diverged rather than a message vanished. Same
--     remedy, different cause, and worth logging as its own thing because it
--     points at a bug in the mod rather than at the network.
--
-- Both recover the same way and neither ends the battle: the host is the
-- authority, so being put back in step with it is always available.
function M:applyTurn(msg)
  local seq = Wire.int(msg.seq, 1, 100000)
  local expected = (self.seq or 0) + 1
  -- The turn has come back, so every answer this client was watching for was
  -- given -- the replayer's half of the reset `tryResolve` does on the host.
  self.acted = nil

  if seq and seq ~= expected then
    self.gaps = (self.gaps or 0) + 1
    mod.log:warn("a co-op battle missed turn %d (saw %d); asking the host to "
      .. "re-send the field", expected, seq)
    self.seq = seq
    self:playEvents(msg.events)
    return self:requestResync()
  end

  self.seq = seq or expected
  -- The turn this client was waiting on has come back, so whatever it spent
  -- on that turn was really spent.
  self.owed = nil
  self:playEvents(msg.events)

  if type(msg.sig) == "string" then
    local mine = self.sim:signature()
    if mine ~= msg.sig then
      self.desyncs = (self.desyncs or 0) + 1
      mod.log:warn("a co-op battle drifted from the host after turn %d "
        .. "(host %s, here %s); re-syncing", self.seq, msg.sig, mine)
      return self:requestResync()
    end
  end
end

-- Whether a message the relay fanned out to all four was meant for this one.
--
-- An older host sends no `to` at all, and a snapshot is always safe to apply
-- -- it is the host's own field -- so an unaddressed one is still taken. What
-- it must not do is silently reset the sequence of a client that was never
-- behind, which is what `to` prevents.
function M:addressedToMe(msg)
  local to = Wire.id(msg.to)
  if not to then return true end
  local slot = self.sim:slot(self.mine)
  return slot ~= nil and slot.owner == to
end

-- Did the host say this?
--
-- `res`, `state` and `gone` are the three things only the host is ever
-- entitled to send: a resolved turn, a snapshot of the field, and a player
-- written off. The relay fans every message out to all four, so without this
-- any client could post one -- rewriting everybody's HP, replacing the whole
-- field, or forfeiting a player who is still sitting there. `act` has been
-- checked against its sender all along (see `drainNet`); this is the same rule
-- pointed the other way.
--
-- It is a slightly wider fix than the display sequencing it arrived with:
-- `state` and `gone` predate all of it. The rule is the same for all three and
-- the surface was flagged as one, so it is closed as one.
--
-- Answered permissively when either side of the comparison is unknown -- an
-- older host sends no `from`, and a client that never learned who the host is
-- has nothing to compare against. Refusing there would break a battle that is
-- merely old rather than forged.
function M:fromHost(msg)
  if self.hostId == nil or msg.from == nil then return true end
  return msg.from == self.hostId
end

function M:requestResync()
  if not self.net then return false end
  self.net.send({ t = "resync" })
  return true
end

-- ------- and what the answer does to a client that was stuck
--
-- A snapshot has always put the *field* right. It never put the **screen**
-- right, and that is the other half of the "(0)" freeze: a client wedged in
-- `wait` -- because the turn it answered never came back -- had its HP numbers
-- corrected and was left sitting in the same answered-and-waiting state, with
-- no menu, for as long as the battle lasted.
--
-- So a snapshot that answers a wedged wait hands the box back. Whatever this
-- client committed to is now either resolved (the field it has just been given
-- is the proof) or was never received; both readings end the same way, with the
-- player owed a menu. Committing again costs nothing on the wire -- the host
-- keys `pending` by slot, so a second answer replaces the first rather than
-- adding to it, and nothing about the sim moves either way.
--
-- It is not free in the **bag**, though, and that is why the refund happens
-- first. `updateItem` debits the item at the moment of committing, because only
-- this client owns its inventory, and `owed` holds exactly one id -- so a
-- player who picked a POTION, was unwedged, and picked one again would be
-- debited twice and refunded once. The turn being reopened here is by
-- definition unresolved, which is precisely the condition `refundUnspent` was
-- written for.
--
-- `acted` goes with it, because it is a claim about a turn this client has just
-- been told it is not in step with: keeping it would leave the wait line naming
-- people who have answered and omitting people who have not.
--
-- Only for a wait this client actually flagged (see `tickStalls`). An ordinary
-- resync -- one asked for because a turn number had a gap in it -- must not
-- reopen a menu behind the batch of messages it is already playing.
function M:unwedge()
  if not self.wedged then return false end
  self.wedged, self.wedgeAsked = nil, nil
  self.waitShown = 0
  self.acted = nil
  if self.result or self.replacing or self:spectating() then return true end
  if self.phase == "wait" then
    -- The item paid for on the turn that is being reopened comes back before
    -- the menu that can spend another one does (see the header).
    self:refundUnspent()
    self.phase = "choose"
    self:freshTurnCursors()
    -- A consent ask belongs to the turn that went missing with it.
    self.runAsk = nil
  end
  return true
end

-- ------- somebody left
--
-- Two very different cases behind one message.
--
-- If it was the **host**, there is nobody left to resolve a turn: the other
-- three are replaying events from a client that has gone. The battle ends,
-- called a draw, because nobody won it and inventing a winner from whoever
-- happened to still be connected would be worse than saying so.
--
-- If it was anybody else, their slot forfeits and the fight carries on three
-- ways. That is the case the host must handle promptly -- it stops waiting for
-- an action that will never arrive, which is the deadlock this exists for.
function M:peerGone(id)
  if not id or self.result then return false end

  local hostGone = self.hostId ~= nil and self.hostId == id
  if hostGone and not self.host then
    self.result = "draw"
    self:say("The battle was\ncut short.")
    self.phase = "messages"
    self.after = "over"
    return true
  end

  local slot = self.sim:forfeit(id)
  if not slot then return false end
  -- A consent ask whose other end has just walked out cannot be answered by
  -- anybody, so it comes down rather than sitting there waiting on a client
  -- that is gone.
  if self.runAsk and self.runAsk.slot == slot.index then self.runAsk = nil end
  self:say((slot.name or "Someone") .. "\nleft the battle!")
  self.phase = "messages"
  -- Whatever they had filed is void, and the turn may now be resolvable
  -- without them.
  self.pending[slot.index] = nil
  if self.host then
    if self.sim:checkOver({}) then
      self.result = self:resultFor(self.sim.over)
      self.after = "over"
    else
      self:tryResolve()
    end
  end
  return true
end

-- ------- the wire

function M:drainNet()
  for _, msg in ipairs(self.net.poll() or {}) do
    if type(msg) == "table" then
      -- ------- the host-silence clock hears the **host**, not the wire
      --
      -- This used to be reset by any message at all, on the reading that
      -- traffic means the battle is alive. It does not: only the host can
      -- resolve a turn, so a battle whose host has stopped answering is a
      -- battle that has stopped, however busy the other three are -- and they
      -- *are* busy, because a player who has not heard back keeps pressing
      -- buttons and every one of those `act` messages reset this clock on the
      -- other two. Three replayers therefore held each other's stall detection
      -- at zero forever, and the one recovery that exists for a departed host
      -- -- ask for the field, then call it cut short -- could never fire.
      --
      -- The three types the host alone may send are exactly the three that
      -- count as the host answering, and each is checked against `fromHost`
      -- like the handlers below, so a client cannot keep somebody else's
      -- clock alive by posting one.
      --
      -- Resetting it here is the *ceiling* on the wait, not where the wait
      -- starts: the handover restarts it too (see `update`), because the
      -- narration a `res` produces is time the host is entitled to and not
      -- silence to be counted against it.
      if (msg.t == "res" or msg.t == "state" or msg.t == "gone")
         and self:fromHost(msg) then
        self.hostClock = 0
        self.stalled = nil
      end
      if msg.t == "act" and self.host and type(msg.action) == "table" then
        local action = msg.action
        -- Only the slot that sent it may act for it. Without this a modified
        -- client could file its partner's move, or the NPC's.
        local slot = self.sim:slot(action.slot)
        if slot and slot.owner and slot.owner == msg.from then
          -- A replacement, not a turn.
          --
          -- The field is paused waiting for exactly this slot to send its next
          -- monster out, and `tryResolve` refuses to resolve anything while it
          -- is -- so filing a replacement as an ordinary action put it in a
          -- queue that could never be drained, and the pause waited on itself.
          -- Every non-host player whose monster fainted deadlocked the battle
          -- for all four until the stall timeout force-picked for them a
          -- minute later. Told apart by the field's own `awaiting`, which is
          -- the host's state and cannot be claimed by a message.
          if slot.awaiting then
            self:applyReplace({ slot = action.slot,
                                index = Wire.int(action.index, 1, 6) })
          elseif action.kind == CoopSim.REPLACE then
            -- An answer to a question that is no longer being asked: the
            -- replacement already landed and this is a duplicate, or a stale
            -- retry. Dropped rather than fed to the line below, which would
            -- not recognise the kind, fall back to "move", and file a move
            -- this player never chose -- overwriting the one they did.
            mod.log:warn("a co-op replacement arrived for a slot that is not "
              .. "waiting; ignoring it (the battle is unaffected)")
          else
            -- Re-derived rather than trusted, like anything else off the wire:
            -- this decides what somebody else's monster does.
            local kind = CoopSim.KINDS[action.kind] and action.kind or "move"
            self.pending[action.slot] = {
              slot = action.slot,
              kind = kind,
              move = Wire.int(action.move, 1, 8) or 1,
              target = Wire.int(action.target, 1, Config.COOP_FIGHTERS) or 1,
              index = Wire.int(action.index, 1, 6),
              item = kind == "item" and Wire.spriteId(action.item) or nil,
            }
            self:markActed(action.slot)
            self:tryResolve()
          end
        end
      elseif msg.t == "act" and not self.host and type(msg.action) == "table" then
        -- Watched, never acted on.
        --
        -- The relay fans every `act` out to all four, and until now the three
        -- clients that cannot resolve a turn simply dropped them -- which is
        -- why their wait line had nothing to say and fell back to a countdown
        -- nothing on this client enforces. Reading them costs nothing and
        -- answers the only question a waiting player has: who are we waiting
        -- for. Nothing is filed and nothing is simulated from it -- the host
        -- is still the only client that acts on an action, and it still checks
        -- the sender owns the slot (above) before it does.
        --
        -- Two conditions on the marking, both of them about not lying to the
        -- player reading the wait line:
        --
        --   * a **replacement is not a turn action**. The slot that sends one
        --     still owes this turn a move, so marking it acted takes it off
        --     the missing list for good -- and the case that makes that
        --     visible is a lost `res` recovered by snapshot, where the turn
        --     never resets `acted` and the slot stays silently omitted for the
        --     rest of it. The host tells the two apart by `slot.awaiting`,
        --     which is its own state; here the kind on the message is all
        --     there is, and it is enough because nothing is simulated from it.
        --
        --   * the **sender must own the slot it names**. The host has checked
        --     that all along, and the comment above claims the rule for this
        --     branch too -- so the code has to make it true rather than take
        --     any client's word for which slot has answered.
        local seen = Wire.int(msg.action.slot, 1, Config.COOP_FIGHTERS)
        local slot = seen and self.sim:slot(seen)
        if slot and slot.owner and slot.owner == msg.from
           and msg.action.kind ~= CoopSim.REPLACE then
          self:markActed(seen)
        end
      elseif msg.t == Wire.COOP_RUN_ASK then
        -- Who asked is the sender the hub stamped, resolved against this
        -- client's own copy of the field -- never a slot named in the payload,
        -- which is a slot a modified client could claim.
        local from = self:slotOwnedBy(msg.from)
        local mine = self:mySlot()
        if from and not self.result then
          -- Recorded by the host whichever side it came from: the host is what
          -- resolves a flee, and it will not resolve one it never saw asked
          -- for -- including when the host is one of the two being asked
          -- *about*, sitting on the other side of the field.
          if self.host then self:hostRunAsk(from.index) end
          -- ...and only the asker's own partner is being asked. The other two
          -- see the message and ignore it, exactly as they ignore an `act`
          -- filed for a slot they do not own.
          if mine and from.index ~= self.mine and from.side == mine.side
             and self:partyBattle() then
            local up = self.runAsk
            -- ------- the same question, asked again
            --
            -- A prompt already up for this slot is left exactly as it is, and
            -- that is a guard against the settle floor being defeated by
            -- repetition: a client that sent an ask every frame would otherwise
            -- put the cursor back on the safe answer and restart the clock
            -- every frame, leaving a prompt that can never be answered -- and,
            -- worse, one whose floor is forever about to expire under a player
            -- who is holding A. The prompt on screen *is* the ask; a second
            -- copy of it says nothing new.
            local already = up ~= nil and up.role == "deciding"
              and up.slot == from.index
            if up and up.role == "asking" then
              -- ------- both of them pressed RUN
              --
              -- Two asks crossing on the wire, and the wrong answer here is a
              -- wedge: two clients each waiting for the other to answer a
              -- question neither is being shown. The right one needs no
              -- tie-break at all, because the state itself is the answer --
              -- **a player who has just asked to leave has already consented
              -- to leaving.** So the second ask is taken as the reply to the
              -- first, from both ends; the host sees two yeses and resolves the
              -- first one it can, and the second finds the battle already
              -- decided and does nothing (see `resolveFlee`).
              self:answerRun(true)
            elseif not already then
              self.runAsk = { role = "deciding", slot = from.index,
                              name = from.name, index = RUN_DEFAULT,
                              clock = 0 }
            end
          end
        end
      elseif msg.t == Wire.COOP_RUN_ANSWER then
        local from = self:slotOwnedBy(msg.from)
        local ok = Wire.flag(msg.ok)
        if from and not self.result then
          if self.host then self:hostRunAnswer(from.index, ok) end
          -- The asker's own end of it. Everyone else has nothing to close.
          if self.runAsk and self.runAsk.role == "asking"
             and self.runAsk.slot == from.index then
            self.runAsk = ok and { role = "fleeing" }
              or { role = "refused", name = from.name, clock = 0 }
          end
        end
      elseif msg.t == "res" and not self.host and self:fromHost(msg) then
        self:applyTurn(msg)
      elseif msg.t == "resync" and self.host then
        -- Somebody fell behind. Answer with the field itself rather than with
        -- the turns they missed: a snapshot puts them right in one message
        -- whatever they lost, and cannot itself arrive out of order.
        --
        -- Addressed to whoever asked, because the relay fans every message out
        -- to all four. An unaddressed answer was applied by all three
        -- replayers, and the two who were perfectly in step had their `seq`
        -- set back to the host's -- which the next turn then read as a gap, so
        -- they asked too, which rewound everybody again. One client falling
        -- behind by a single message turned into a resync storm that never
        -- converged and a battle that never ended.
        if self.net then
          self.net.send({ t = "state", to = msg.from, seq = self.seq or 0,
                          slots = self.sim:snapshot() })
        end
      elseif msg.t == "gone" and not self.host and self:fromHost(msg) then
        -- The host has written somebody off. Applied rather than re-derived,
        -- so all four agree on who is still in the fight.
        local owner = Wire.id(msg.owner)
        if owner then
          local slot = self.sim:forfeit(owner)
          if slot then self:say((slot.name or "Someone") .. "\nstopped answering!") end
        end
      elseif msg.t == "state" and not self.host and self:fromHost(msg)
             and self:addressedToMe(msg) then
        self.sim:restore(msg.slots)
        -- The numbers have just changed underneath the screen, so whatever the
        -- bars were animating towards is no longer where they are going. The
        -- display is put where the host says the field is, in one step: an
        -- animation left running across a resync is a bar sliding towards a
        -- number nobody holds any more.
        self:snapDisplay()
        self.seq = Wire.int(msg.seq, 0, 100000) or self.seq
        self.resyncs = (self.resyncs or 0) + 1
        mod.log:warn("a co-op battle re-synchronised with the host after a "
          .. "lost message; the field on screen is correct again")
        -- ...and a client that was stuck answering a turn nobody sent back
        -- gets its menu returned with it (M:unwedge).
        self:unwedge()
      end
    end
  end
end

-- ------- the intermediator, when there is one
--
-- The third path promised in the header, and the shape of it is deliberately the
-- same three jobs src/MediatedBattle.lua does for a 1v1:
--
--   1. upload what we are bringing -- `mmo.battle_party` per seat, and on the
--      host `mmo.battle_ruleset` -- before the fight opens;
--   2. put a choice on the wire when a turn opens;
--   3. apply the ordered `mmo.battle_event` stream to a screen.
--
-- What is *not* here is a second renderer. Every event is translated into the
-- co-op event vocabulary `playEvents` already speaks and handed to it, so a
-- refereed turn drains through the same queue, the same bar animations, the same
-- faint slides and the same message dwell as a host-simulated one. That is the
-- point: a player must not be able to tell which of the two ran their battle,
-- and the way to guarantee that is for there to be one screen rather than two
-- that look alike.
--
-- The translation is the whole of the risk, so the two readings that are easy to
-- get backwards are named:
--
--   * a **field slot** on the wire is 0..(COOP_SIDE*2-1) (side a takes
--     0..COOP_SIDE-1, side b takes COOP_SIDE upward, per
--     src/BattleSim/events.lua's SIDE_SLOTS) while this screen numbers its
--     slots 1..N in a1,a2,[a3,]b1,b2,[b3] order. They are not the same number
--     and the map between them is built from the hub's own roster, not from
--     the arithmetic that happens to line up today -- see `medMap`.
--   * a `switch` **choice** names a party index; a `send` **event** names a field
--     slot. Same word, two numbers.
--
-- Batching matters as much as translation. Events arrive one per message, and
-- `playEvents` closes every open menu -- so applying them one at a time would
-- take the move list away from a player mid-decision every time the referee said
-- anything. They are collected instead and played when the referee closes the
-- batch (`turn`, or `over`), which makes an arriving turn look exactly like the
-- single `res` the client-simulated path sends.

-- Is this mode hub-refereed? Always for Config.MEDIATED_COOP
-- (`coop_pvp` / `coop_npc` / `coop_wild`) — not a Config toggle beyond that
-- table. Host-sim for those modes was removed (BattleSim vs engine
-- ItemEffects must not diverge). CoopSim remains for field layout / tests.
function M.mediates(mode)
  return mode == "coop_pvp" or mode == "coop_npc" or mode == "coop_wild"
end

-- ------- 1. what we are bringing

-- The NPC side's team, as one party in the order the trainer would send it out.
--
-- Re-interleaved, because that is how it was split: src/Coop.lua's `npcSide`
-- deals the trainer's party alternately into the ownerless slots so that
-- players meet as many monsters as the field seats. Taking one from each
-- slot in turn gives back the original order -- and order is the whole of
-- what is at stake here, because the referee sends the next living monster
-- out in party order and never asks. Concatenating instead would have a gym
-- leader lead with the monster it meant to finish on.
--
-- One party and not two, because the intermediator seats one npc: see
-- Config.MEDIATED_COOP's first reason.
--
-- **Not used for `coop_wild`.** Wild is one mon on side b; interleave would
-- invent a second trainer slot. See `uploadMediated`'s coop_wild branch.
function M:npcMons()
  if not self.sim then return nil end
  local parties = {}
  for _, slot in ipairs(self.sim.slots or {}) do
    if slot.owner == nil then parties[#parties + 1] = slot.party or {} end
  end
  if #parties == 0 then return nil end

  local flat, index = {}, 1
  while true do
    local took = false
    for _, party in ipairs(parties) do
      local mon = party[index]
      if mon then
        flat[#flat + 1] = mon
        took = true
      end
    end
    if not took then break end
    index = index + 1
  end
  -- Gen 3: a trainer's sheets carry no catch rate (only a wild seat's does).
  if self.gen3 then return Sheet3.mons(self.game, flat, {}) end
  return Mediated.snapshotMons(self.game, flat)
end

-- Sheets for the wild seat (coop_wild side b): prebuilt `wildParty`, else a
-- snapshot of the stashed `wildCatchMon`. Never npcMons interleave — that
-- walks every ownerless trainer slot.
--
-- Gold's wild monster is given the held item the cart would have rolled for it
-- first (Mediated.rollWildItem2, pokecrystal LoadEnemyMon `.WildItem`), onto
-- the engine monster itself -- the one a catch keeps -- because the engine
-- builds every wild monster holding nothing.  Rolled here, at the host's
-- upload, and once: the encounter is the host's alone (a joiner never holds
-- `wildCatchMon` to roll for), and an encounter co-op never fought -- a wait
-- that timed out and handed the engine's own battle back -- is left exactly as
-- the engine built it.
function M:wildMons()
  if type(self.wildParty) == "table" and #self.wildParty > 0 then
    return self.wildParty
  end
  if self.wildCatchMon then
    if self.gen2Mediated and not self.wildItemRolled2 then
      self.wildItemRolled2 = true
      Mediated.rollWildItem2(self.game, self.wildCatchMon, {
        battleType = self.wildBattleType,
        random = function() return M.randomByte() end,
      })
    end
    -- With Gold's dex weight on it (contract K21, HEAVY BALL).
    return Mediated.snapshotWild(self.game, self.wildCatchMon)
  end
  return nil
end

-- One byte (0..255) for the rolls the cart makes outside the referee (the wild
-- item above): the love-then-math roll this mod uses wherever the engine's own
-- battle would have drawn, never the referee's stream.  A field a suite can
-- replace.
function M.randomByte()
  local love_ = rawget(_G, "love")
  local roll = love_ and love_.math and love_.math.random or math.random
  local ok, value = pcall(roll, 0, 255)
  if ok and tonumber(value) then return math.floor(value) % 256 end
  return 0
end

-- Offer this fight to the intermediator.
--
-- Idempotent, and silent about every reason it might decline: a mode that is not
-- refereed, a screen with no hub connection, a battle the hub never named. Those
-- leave `mediated` false. When the mode *is* refereed (Config.MEDIATED_COOP) but
-- the party cannot be described, `medFailed` is set so the host-sim path is not
-- used as a silent fidelity fork (BattleSim vs engine ItemEffects).
--
-- The party uploaded is the slot's, not `game.save.party`. They are the same
-- table for our own slot (src/Coop.lua hands the live party in, so a co-op
-- battle marks the save the way any trainer battle does) -- but the slot is what
-- is actually on the field, and reading it is what lets a screen built with no
-- save upload at all.
function M:uploadMediated()
  if self.medUploaded then return false end
  -- A solo double uploads what a solo trainer fight does (`start`): no side
  -- on its own party, and the trainer's sheets as handed over -- never the
  -- interleave below, which would deal one shared party out twice.
  if self.soloDouble then return self:start(self.game) end
  if not (self.transport and self.battleId and self.sim) then return false end
  if not M.mediates(self.mode) then return false end

  local mine = self:mySlot()
  if not (mine and mine.side) then return false end

  -- Gen 3: this player's own sheets, without the catch rate a wild seat's
  -- carry (MediatedBattle's snapshotParty makes the same cut). Player against
  -- player is a link battle, so Deoxys fights on its link stats there
  -- (Sheet3's `link`); a trainer or a wild fight is the cart's own and does not,
  -- and there the sheets are `own`, so each carries the obedience check's
  -- `traded` / `unfateful` (contract K2 of docs/plans/gen3-badge-rules.md).
  -- Gen 1 / Gen 2 sheets are `own` the same way, for contract K1 of
  -- docs/plans/gen12-referee-fidelity.md (`traded`, outside a link battle).
  -- A coop_wild fight's Gold sheets weigh what their species do (K21,
  -- Mediated.WEIGHT_MODES): the wild monster may TRANSFORM into either
  -- player's monster and then take a HEAVY BALL, which weighs the copy.
  local mons = self.gen3
      and Sheet3.mons(self.game, mine.party,
        { link = Mediated.LINK_MODES[self.mode] == true, own = true })
    or Mediated.snapshotMons(self.game, mine.party,
        { link = Mediated.LINK_MODES[self.mode] == true, own = true,
          weight = Mediated.WEIGHT_MODES[self.mode] == true })
  if #mons == 0 then
    -- Uploading nothing would leave the hub holding a seat open. Ending the
    -- fight is better than host-sim with a different item/effect surface.
    mod.log:warn("no POKeMON could be described for a refereed 2-on-2, so this "
      .. "battle cannot be refereed; check the party from START > POKeMON and "
      .. "report this if it is not empty")
    self.medFailed = true
    return false
  end

  self.medUploaded = true
  -- Kept, because the referee will count in *this* list and not in the party
  -- it was cut from. `snapshotMons` skips what it cannot describe, so the two
  -- are the same array only until the first skip -- and every party-addressed
  -- field the hub sends back (`exp`'s `mon`, today) has to come back through
  -- these sheets to find the save monster it means. See `medPartySlot`.
  self.medMine = mons
  local bag = Mediated.snapshotBag(self.game)
  self.bagSheet = Mediated.bagCounts(bag)
  if self.host then
    -- A Gen 3 wild fight opens under the overworld's weather (Sheet3.ruleset
    -- reads the field's own); a fight against people or a trainer does not.
    -- Gold states the wild fight's wBattleType, the engine battle's own
    -- number at the divert (contract K21: LURE BALL reads it).
    local rules = nil
    if self.gen3 and self.mode == "coop_wild" then
      rules = { wild = true }
    elseif self.gen2Mediated and self.mode == "coop_wild" then
      rules = { battleType = self.wildBattleType }
    end
    Mediated.sendRuleset(self.transport, self.game, rules)
  end
  -- This player's own badges, for the referee's badge boosts and (Gen 3)
  -- obedience caps against a trainer or a wild mon; coop_pvp is a link battle
  -- and sends none (Mediated.badgesOf).
  Mediated.sendParty(self.transport, self.battleId, mons, mine.side, bag,
    Mediated.badgesOf(self.game, self.mode), nil, self.game)

  -- ...and the trainer's team, from the initiator alone. `Hub:battleSeat`
  -- maps a side-"b" party from the host of a coop_npc onto the synthetic npc
  -- seat rather than displacing their own, which is why this can be a second
  -- mmo.battle_party on the same connection. Kit is this game's trainer
  -- data, held on the hub for this fight only.
  if self.host and self.mode == "coop_npc" then
    local npc = self:npcMons()
    if npc and #npc > 0 then
      self.medNpcSheets = npc
      -- ...with the trainer's name and Red move-choice layers, which the hub
      -- hands the computer seats (Mediated.npcSeat): the Red referee picks a
      -- coop_npc trainer's moves through pokered's layers 1-3, as the
      -- engine's own trainer battle does.
      Mediated.sendParty(self.transport, self.battleId, npc, "b",
        Mediated.trainerBagEntries(self.trainer, self.game), nil,
        Mediated.npcSeat(self.game, self.trainer, self:trainerIntroName(), npc))
    else
      mod.log:warn("the trainer's party could not be described for a refereed "
        .. "2-on-2 -- report which trainer it was")
      self.medFailed = true
    end
  elseif self.host and self.mode == "coop_wild" then
    -- One wild mon on side b (not npcMons — that re-interleaves two trainer
    -- slots). Sheets from wildParty or a snapshot of wildCatchMon.
    local wild = self:wildMons()
    if wild and #wild > 0 then
      self.medWildSheets = wild
      Mediated.sendParty(self.transport, self.battleId, wild, "b")
    else
      mod.log:warn("the wild POKeMON could not be described for a refereed "
        .. "party encounter -- report this with the map and the encounter")
      self.medFailed = true
    end
  end
  -- Gen 3: which held items this client's own uploads brought, taken before
  -- any `held` event can move one (see `ownItem3`).  Gold's the same, by id
  -- (`ownItem2`).
  if self.gen3 then
    self.ownItems3 = nil
    self:ownItemSet3()
  elseif self.gen2Mediated then
    self.ownItems2 = nil
    self:ownItemSet2()
  end
  return not self.medFailed
end

-- Mediation was required but could not start: end as a draw rather than
-- falling through to host-sim (different item/effect fidelity).
function M:failMediation()
  if self.result or self.mediationFailedSaid then return end
  self.mediationFailedSaid = true
  self.result = "draw"
  self:say("The battle could not\nbe refereed.")
  self.phase = "messages"
  self.after = "over"
end

-- ------- 2. the field is assembled

-- Which co-op slot each field slot is, and the reverse.
--
-- Built from the roster the hub broadcast rather than from `field + 1`, even
-- though that is what it comes to for a four-player fight: the arithmetic is only
-- right while both sides list their members in the order this screen's slots were
-- built in, and neither the hub nor this file promises that -- the ids come from
-- a party roster on one side and a co-op ask on the other.
--
-- **Side b of a coop_npc is deliberately not read off the roster.** The npc seat
-- is not an id a client may address, so `tryStartSim` filters it out and
-- advertises the host instead (a side emptied by the filter is announced as the
-- connection any choice for it would arrive from). Taken literally that would
-- map the trainer's field slot onto the host's own box. So an advertised id that
-- does not own a slot *on that side* falls through to the ownerless slots on it,
-- in field order, which is exactly what the npc seat is.
function M:medMap(sides)
  local byField, byIndex = {}, {}
  if not self.sim then return byField, byIndex end
  for _, side in ipairs({ "a", "b" }) do
    local ids = (type(sides) == "table" and sides[side]) or {}
    -- Config.COOP_SIDE is the same SIDE_SLOTS src/BattleSim/events.lua
    -- mirrors; one side's worth of field slots is what separates the bases.
    local base = (side == "b") and Config.COOP_SIDE or 0
    local spare = {}
    for _, slot in ipairs(self.sim.slots or {}) do
      if slot.side == side and slot.owner == nil then spare[#spare + 1] = slot.index end
    end
    -- A solo double's shared team is two seat ids for one owner ("solo_player",
    -- "solo_player#2", docs/plans/gen3-battle-sheet.md §1.3): each takes the
    -- owner's next seat on that side, in order, rather than both landing on
    -- the first (`seatSlotFor`).
    local used = self.ownSlots and {} or nil
    for i = 1, #ids do
      local field = base + i - 1
      local owned
      if used then
        owned = self:seatSlotFor(ids[i], side, used)
      else
        owned = self:slotOwnedBy(ids[i])
      end
      local index = (owned and owned.side == side) and owned.index
        or table.remove(spare, 1)
      if index then
        byField[field] = index
        byIndex[index] = field
        if used then used[index] = true end
      end
    end
  end
  return byField, byIndex
end

-- The hub has the parties and the chart; from here it decides everything.
--
-- `mySide` is **not** re-derived from the roster, unlike src/MediatedBattle.lua's
-- `onReady` -- for the coop_npc reason `medMap` gives, and because it does not
-- have to be: this screen was built from a field description that already states
-- which side every slot is on, agreed by all four clients before anybody
-- uploaded anything.
function M:onBattleReady(msg)
  if self.mediated or self.result then return false end
  if not (self.battleId and msg.battle == self.battleId) then return false end
  if not (self.sim and M.mediates(self.mode)) then return false end

  self.mediated = true
  self.medSlots, self.medFields = self:medMap(msg.sides)

  -- Everything the client-simulated path had in flight belongs to a turn that is
  -- now never going to be resolved here. Dropped rather than left: `pending`
  -- would be filed into a `resolveTurn` that no longer runs, `turnOpened` arms a
  -- deadline the referee is already holding, and a consent ask has lost the relay
  -- it was going to be answered over.
  self.pending = {}
  self.acted = nil
  self.runAsks = nil
  self.turnOpened = nil
  self.runAsk = nil
  return true
end

-- ------- 3. the event stream

-- The reasons a refereed fight ends that this screen has a sentence for. An
-- unknown token -- a newer intermediator naming something this build cannot
-- phrase -- is silent rather than printed raw: the result is the part that
-- matters and it has already landed.
--
-- No `catch` (MediatedBattle's REASONS has why): the referee's own catch line
-- -- Red's "All right! <MON> was caught!", Gold's and Gen 3's "Gotcha!" -- is
-- in the stream every seat reads, and a second one here was its echo.
local MED_REASONS = {
  timeout    = "Nobody answered\nin time.",
  disconnect = "The link was lost.",
  run        = "Someone ran away!",
  forfeit    = "Someone gave up.",
  agree      = "The battle was\ncalled off.",
}

-- ------- Gold's drag-out (MediatedBattle.draggedOutLine has the cart's rule)
--
-- pokecrystal BattleCommand_ForceSwitch fields the monster it drew with the
-- send-out animation alone and says DraggedOutText, "<MON> was dragged out!",
-- and nothing else -- no trainer's send-out pages, no "Go! <MON>!", no
-- partner's line.  The Gold referee states the arrival as any send-out and
-- that line straight behind it, so a send-out's line rows (`rows[from..]`,
-- the `say` rows of that send) are remembered, and taken back out of the
-- batch (`dropSendRows`) when the next event that reaches the rows is that
-- line about the same monster.  The `send` row -- the arrival -- stays.
function M:noteSendRows(msg, rows, from)
  self.medSendHeld = nil
  if self.gen3 or Gen.generation(self.game) ~= 2 then return end
  local held = {}
  for i = from or (#rows + 1), #rows do
    if type(rows[i]) == "table" and rows[i].kind == "msg" then held[#held + 1] = rows[i] end
  end
  if #held == 0 then return end
  self.medSendHeld = { species = tostring(msg.text), rows = held }
end

-- The ENEMY_HUD_SHAKE_ANIM `medRows` held (`medHudShake`), settled by `text`
-- -- the line of the event behind it, or nil when that event was no line:
-- its rows join the batch as this viewer's cart plays them (a held clip
-- renamed, or dropped), then the follow-on (Mediated.hudShakeFor /
-- followRow), all ahead of that line.
function M:medResolveHudShake(text)
  local held = self.medHudShake
  self.medHudShake = nil
  if type(held) ~= "table" then return end
  local anim, follow = Mediated.hudShakeFor(held.own, held.link, text)
  self.medPending = self.medPending or {}
  if not held.queued then
    if anim == nil then return end
    for _, row in ipairs(held.rows or {}) do
      if row.kind == "anim" then row.anim = anim end
      self.medPending[#self.medPending + 1] = row
    end
  end
  local row = (follow and self:usesBattlefield()) and Mediated.followRow(follow, held.rows) or nil
  if row then
    self.medPending[#self.medPending + 1] =
      { kind = "shakefx", fx = row.shakefx, shakeWait = row.shakeWait }
  end
end

-- Red's follow-on shake reaching the head of the queue (Mediated.followRow):
-- it first waits out the look queued with its clip (`shakeWait`, the row put
-- back at the head once), then shakes the field and holds the queue while it
-- does -- the cart's PlayApplyingAttackAnimation blocks.  Arena only.
function M:startShakeRow(row)
  if type(row) ~= "table" or not self:usesBattlefield() then return false end
  local wait = tonumber(row.shakeWait)
  if wait and wait > 0 and not row.shakeWaited then
    row.shakeWaited = true
    table.insert(self.messages, 1, row)
    self.anim = row
    self.animHold = wait
    self.animDwell = nil
    return true
  end
  local fx = self:emitFx(row.shakefx)
  if not fx then return false end
  self.anim = row
  self.animHold = fx.duration
  self.animDwell = nil
  return true
end

-- The bag's own look for an item on seat `index` (`itemLook`, the `item`
-- branch of `medRows`), taken back out of the batch still waiting for its
-- `turn` -- the newest, and only past rows that are not another animation.
function M:dropItemLook(index)
  local pending = self.medPending
  if type(pending) ~= "table" then return false end
  for i = #pending, 1, -1 do
    local row = pending[i]
    if type(row) == "table" then
      if row.itemLook and row.slot == index then
        table.remove(pending, i)
        return true
      end
      if row.kind == "anim" then return false end
    end
  end
  return false
end

-- The held rows out of the batch still waiting for its `turn` (`medPending`),
-- by identity.
function M:dropSendRows(held)
  local pending = self.medPending
  if type(held) ~= "table" or type(pending) ~= "table" then return false end
  local drop = {}
  for _, row in ipairs(held.rows or {}) do drop[row] = true end
  local kept, dropped = {}, false
  for _, row in ipairs(pending) do
    if drop[row] then dropped = true else kept[#kept + 1] = row end
  end
  if dropped then self.medPending = kept end
  return dropped
end

-- One wire event, as rows `playEvents` understands.
function M:medRows(msg)
  local rows = {}
  local function say(text)
    if type(text) == "string" and text ~= "" then
      rows[#rows + 1] = { kind = "msg", text = text }
    end
  end

  local index = self:medSlotOf(msg)
  local slot = index and self.sim:slot(index)
  local kind = msg.t

  -- Gen 3 prices a knockout whole (Exp3, like MediatedBattle): the `exp`
  -- events of one faint are banked as they arrive and handed to the queue as
  -- one row the moment anything else follows them.
  if self.gen3 then
    if kind ~= "exp" then self:flushExp3Batch(rows) end
    if self:medRows3(msg, rows, index, slot, say) then return rows end
  end

  if kind == "msg" then
    -- Gold's weather rides its lines (MediatedBattle.weatherOfLine2): the sky
    -- is a state row ahead of the line, applied when the line plays -- the
    -- row Gen 3's `weather` event files (`applyState3`).
    if Gen.generation(self.game) == 2 then
      local sky = Mediated.weatherOfLine2(msg.text)
      if sky ~= nil then
        rows[#rows + 1] = { kind = "state3", what = "weather", value = sky }
      end
    end
    -- As this viewer's cart says it (`medViewLine`, K17); the matchers read
    -- the referee's own text with the marks out (Mediated.plainLine).
    say(self:medViewLine(msg.text))
    -- A used line names its user (`medUsedFrom`, K22): the shout the line
    -- raises in `update` goes over that seat, not over whoever acted last --
    -- a move that missed brings no animation row to say who that was.
    local usedFrom = self:medUsedFrom(msg.text)
    local said = rows[#rows]
    if usedFrom and type(said) == "table" and said.kind == "msg" then said.from = usedFrom end
    -- An escape the referee narrated itself (Mediated.escapeLine): the
    -- outcome adds no second one (`onBattleOutcome`).
    if Mediated.escapeLine(msg.text) then self.escapeSaid = true end
    -- ...and a facility forfeit the referee narrated ("<PLAYER> forfeited
    -- the match!"): a solo double's outcome says it only when nobody did.
    if self.soloDouble and type(msg.text) == "string"
       and msg.text:lower():find("forfeit", 1, true) then
      self.forfeitSaid3 = true
    end

  elseif kind == "send" then
    -- Which of that seat's party is coming out, because the row `playEvents`
    -- wants is what tells `sim:sendOut` which battler to build.
    --
    -- The referee stamps the position on the event (`mon`) and also narrates the
    -- monster by name, and `medSendIndex` reads them in that order: the stamp is
    -- the referee's own answer, the name is this screen's reconstruction of it,
    -- and a stamp that does not fit this party falls back to the name rather than
    -- fielding a number. An older referee sends no stamp at all and the name is
    -- the whole of it, which is what this did before.
    --
    -- Neither matching is a send-out this screen cannot draw; the line is still
    -- printed, so the field being one monster behind at least has an explanation
    -- on it.
    if self.soloDouble and slot then self:reviveSent3(index, slot, msg) end
    -- Gold: an AMULET COIN coming out on our seat (`noteAmulet2`), read where
    -- the stream puts the send-out -- the cart's CheckAmuletCoin runs in the
    -- send-out itself -- so a `held` earlier in the same batch (a THIEF that
    -- took the coin) is already applied when it is asked (`playEvents`).
    if self.gen2Mediated and index then
      rows[#rows + 1] = { kind = "amulet2", msg = msg, slot = index }
    end
    local at = slot and self:medSendIndex(index, slot, msg)
    -- A solo double's opening pair is said the cart's way -- the trainer's two,
    -- then ours, one sentence a side (`composeIntro3`) -- so the referee's four
    -- opening sends are held as they come and laid out at the first `turn`.
    if self.soloIntro3 and index then
      rows[#rows + 1] = {
        kind = "introsend", slot = index, index = at, confused = msg.confused,
        name = tostring(msg.text),
      }
      return rows
    end
    -- Whose send-out it is decides the sentence, now that the referee's sends
    -- are the *only* ones a player sees (the client-side intro that used to
    -- narrate the opening pair is gone -- see `queueMediatedIntro`). Our own
    -- monster keeps the wording the original gives it and the intro used to;
    -- a wild POKeMON is nobody's send-out at all and keeps the "Wild X
    -- appeared!" it was introduced with, because "TRAINER sent out X!" over a
    -- monster no trainer owns is simply untrue.
    local lineFrom = #rows + 1
    if self:isMine(index) then
      say(("Go! %s!"):format(tostring(msg.text)))
    elseif self:isPartnerSeat3(index) then
      -- A solo double's partner's replacement is the cart's player-side line,
      -- whoever's monster it is (pret battle_message.c:2107 STRINGID_SWITCHINMON:
      -- GetBattlerSide == B_SIDE_PLAYER and a double -> sText_GoPkmn2, "Go!
      -- <MON>!" -- the partner's battler 2 included, a quirk kept).
      say(("Go! %s!"):format(tostring(msg.text)))
    elseif self:sentByTrainer(index) then
      -- A foe's send-out -- the trainer's, or another player's in a party
      -- fight -- is the cart's own line on Red and Gold
      -- (Mediated.sentOutPages: pokered "X sent\nout Y!", pokecrystal's two
      -- screens); a partner's has no cart line and keeps this screen's.
      local own = self:mySlot()
      local foe = slot and own and slot.side ~= nil and slot.side ~= own.side
      if foe and not self.gen3 then
        for _, page in ipairs(Mediated.sentOutPages(slot and slot.name or "Someone",
            tostring(msg.text), Gen.generation(self.game))) do
          say(page)
        end
      else
        -- A solo double's two trainers each say their own (`foeSendLine3`).
        say(self:foeSendLine3(index, tostring(msg.text))
          or ("%s sent out\n%s!"):format(slot and slot.name or "Someone", tostring(msg.text)))
      end
    end
    -- Gold: the send-out's line is held for the event behind it, and taken
    -- back if that is a drag-out's "<MON> was dragged out!"
    -- (MediatedBattle.draggedOutLine has the cart's rule; `noteSendRows`).
    self:noteSendRows(msg, rows, lineFrom)
    if at then
      rows[#rows + 1] = {
        kind = "send", slot = index, index = at, confused = msg.confused,
      }
    end

  elseif kind == "damage" or kind == "drain" then
    -- The resulting HP and never the amount, which is the rule the co-op
    -- `damage` row already follows and for the same reason: a dropped or
    -- reordered event cannot leave a bar drifting away from the referee's. A
    -- `drain` is HP that moved *onto* a slot, so it is the same row -- the
    -- number is where that slot now stands either way.
    --
    -- One naming a party member (`mon`) is a medicine used on a monster that
    -- is not standing: that member's HP (`partyAt`), and no bar on the field.
    local partyAt = msg.mon ~= nil and self:medStatusAt(index, slot, msg.mon) or nil
    if index and msg.hp and (msg.mon == nil or partyAt ~= nil) then
      rows[#rows + 1] = { kind = "damage", slot = index, hp = msg.hp, partyAt = partyAt }
    end

  elseif kind == "faint" then
    if index then
      -- Nothing faints above zero, so the row that says it fell says the
      -- number too -- for **every** seat, which is what this used to get
      -- wrong. The hp-zeroing fallback below has always existed for our own
      -- seat (it is what arms the replace picker), and the other three had
      -- nothing: a referee `damage` that went missing left a partner's or a
      -- foe's bar stopped part-way down under a monster that then sank, and
      -- its local copy alive. Emitted ahead of the faint rather than folded
      -- into it because `damage` is the one row that both writes HP and
      -- queues the bar, so the empty bar is *animated* into place in front of
      -- the sink exactly as an ordinary killing blow's is.
      --
      -- Costs nothing on the ordinary path: the killing blow's own `damage`
      -- has already brought the bar to zero, and a drain row asked for the
      -- number it is already showing retires immediately (`startDrain`).
      rows[#rows + 1] = { kind = "damage", slot = index, hp = 0 }
      rows[#rows + 1] = { kind = "faint", slot = index }
    end
    -- The referee's `faint` carries the species and no sentence of its own, so
    -- the sentence is made here -- in the original's order, which prints the
    -- line over the top of the monster already sliding down.
    --
    -- Red / Gold: the cart's line for whose monster it was
    -- (Mediated.faintLine): "Enemy <MON>\nfainted!" across from this viewer,
    -- "<MON>\nfainted!" on its own side -- a partner's monster included.
    if msg.text then
      say(Mediated.faintLine(msg.text, index ~= nil and self:foeSide(index),
        self.gen3 and 3 or Gen.generation(self.game)))
    end
    -- Authoritative mustReplace: amount=1 means a living bench remains.
    -- Empty bench omits amount so we never arm the replace picker. Absent
    -- amount (older stream) falls back to a local bench check.
    --
    -- Not for a solo double: its referee (BattleSim3) always solicits each
    -- owing seat by name (`turn` with a slot), and a shared team's `amount`
    -- speaks for the party, not the seat -- both seats down with one bench
    -- monster is two faints with `amount` 1 and one seat asked.
    if index == self.mine and not self.ownSlots then
      if msg.amount == 1 then
        self.medMustReplace = true
      elseif msg.amount ~= nil then
        self.medMustReplace = nil
      else
        local seat = self.sim and self.sim:slot(self.mine)
        if seat and seat.active and seat.party and seat.party[seat.active] then
          seat.party[seat.active].hp = 0
        end
        local hasBench = false
        if seat then
          for _, mon in ipairs(seat.party or {}) do
            -- A Gen 3 egg is carried, not benched (see benchOf).
            if (mon.hp or 0) > 0 and not (self.gen3 and CoopField.isEgg3(mon)) then
              hasBench = true; break
            end
          end
        end
        self.medMustReplace = hasBench or nil
      end
    end

  elseif kind == "exp" then
    -- The spoils of the faint above, as a *row* rather than an award made
    -- here.
    --
    -- Queued instead of applied for the reason every other display-mutating
    -- kind in this function is queued (`faint`, `damage`, `drain`): `medRows`
    -- runs when the event *arrives* and `playEvents` runs when the batch
    -- *closes*, and `gainExp` writes into `self.messages` -- the queue
    -- `playEvents` is filling. Paying at parse time would have put "gained N
    -- EXP. Points!" ahead of the bar that emptied and the monster that sank,
    -- on a screen whose whole chronology is that they come first. Routed
    -- through the ordinary `exp` row, the mediated award lands in
    -- `playEvents`' walk at exactly the point the host-simulated one does, and
    -- there is one exp implementation rather than two.
    --
    -- `slot` is translated the way every other row's is (`medSlotOf`): the
    -- referee counts field slots 0..(COOP_SIDE*2-1) and this screen counts
    -- CoopSim indices,
    -- and `gainExp`'s own-slot gate compares against `self.mine`, which is an
    -- index. The referee sends one of these per *paid participant* -- every
    -- monster that was in against the fallen foe and lived, benched included
    -- -- so all four clients see every share of a knockout and each pays only
    -- the ones on its own seat.
    --
    -- `species` is translated too, and it has to be: the referee narrates
    -- under the *uploaded* token (`Wire.name` of a display name), while
    -- `gainExp` -- written for CoopSim, which emits registry keys -- looks the
    -- species straight up in `data.pokemon`. Handing the label through
    -- unchanged would miss every time and pay nothing, silently.
    if index then
      -- `speciesId` first when the referee stated one (PROTOCOL 22): the
      -- narration token is the *nickname* where the fallen monster had one,
      -- and a nickname matches no pokedex row -- so a nicknamed foe fell for
      -- nothing at all. `speciesKeyFromSheet` already prefers the id and falls
      -- back to the name, which is what a pre-22 referee still gets.
      -- A species only its owner's mod has is priced off what the owner said
      -- of it, and asked first: the name alone could match a local one.
      local pokedex = self.game and self.game.data and self.game.data.pokemon
      local foreign = not (type(pokedex) == "table" and pokedex[msg.speciesId or 0])
        and PeerMon.foreignDef(self.sim and self.sim.slots, msg.speciesId) or nil
      local key = foreign and msg.speciesId or speciesKeyFromSheet(self.game,
        { species = msg.species, speciesId = msg.speciesId })
      if key then
        rows[#rows + 1] = {
          kind = "exp", slot = index, species = key, foreign = foreign,
          level = msg.level, participants = msg.participants,
          -- Which of that seat's six banks it. Carried through untouched --
          -- it is a party index and needs none of the field-slot translation
          -- `slot` gets above -- but it is *not* in the same space CoopSim's
          -- is, so the row is stamped as the referee's below and `gainExp`
          -- resolves it through the uploaded sheets. Absent from an older
          -- referee's event, and absent is meaningful -- `gainExp` pays the
          -- active on a nil.
          mon = msg.mon,
          -- The referee wrote this row, so `mon` counts in the party this
          -- client uploaded rather than in the seat's. See `medPartySlot`.
          med = true,
        }
      elseif index == self.mine and not self.medExpSpeciesWarned then
        -- Only our own share is ours to pay, so only our own miss is worth a
        -- line -- and only the first, because a battle that cannot name one
        -- species usually cannot name the next either.
        self.medExpSpeciesWarned = true
        mod.log:warn("the referee named a defeated POKeMON (%s) this build "
          .. "could not match, so no EXP was awarded for it; report this with "
          .. "the species if it is a standard one",
          tostring(msg.species))
      end
    end

  elseif kind == "anim" then
    -- Play via the existing AnimPlayer path; if mapping fails `startAnim`
    -- no-ops safely. The "X used MOVE" line rides in the `msg` beside this.
    -- `amount` is shake count on SHAKE_ANIM; ball id is stashed from `item`.
    -- A Red / Gold status animation is this viewer's variant (Mediated.viewerAnim:
    -- a coop_pvp foe's sleep / confusion clip is the enemy's on this cart),
    -- worn on the arena in the condition's colours (Vfx.forStatusAnim); a
    -- foe's sleep clip is held behind the line it follows (`medAnimBehind`,
    -- flushed by `onBattleEvent`).
    -- The seat whose `item` this animation may be the look of (K20's X
    -- item), spent by the first animation behind it, whatever it is.
    local itemSeat = self.medItemSeat
    self.medItemSeat = nil
    if index then
      local own = not self:foeSide(index)
      local anim, behind = Mediated.viewerAnim(msg.text, own)
      -- Red's ENEMY_HUD_SHAKE_ANIM is read against the status line behind it
      -- (Mediated.hudShakeFor, settled by `onBattleEvent` on the next event):
      -- on our side -- a partner's monster included -- in a link fight the
      -- clip itself waits for that line; anywhere else only its follow-on.
      local link = Mediated.LINK_MODES[self.mode] == true
      local hudHeld = anim == "ENEMY_HUD_SHAKE_ANIM" and own and link
      local list = (behind or hudHeld) and {} or rows
      local mon = slot and slot.battler and slot.battler.mon
      local look = Vfx.forStatusAnim(anim, mon and mon.status)
      -- One of Gen 3's general clips (Vfx.isGeneral3: a scared monster, the
      -- GHOST, the SILPH SCOPE, the Safari's throws, a trap's turn, FOCUS
      -- PUNCH's focus, a FUTURE SIGHT / DOOM DESIRE landing): nobody's order,
      -- so quiet -- no "used TURN TRAP!", no lunge, no move look thrown from
      -- the seat -- and its own look (`startGeneralLook3`).  Co-op's too: a
      -- Gen 3 co-op fight sends the last four like any other (the GHOST and
      -- the Safari it refuses, contract C1).  Never a Safari's here, so
      -- ROCK_THROW stays the move.
      local general = (self.gen3 and Vfx.isGeneral3(anim, false)) or nil
      list[#list + 1] = {
        kind = "anim", anim = anim, from = index,
        amount = msg.amount,
        -- K22: a beat that is not its user's own use of the move -- the look
        -- alone, no callout (`splitCalloutBeat`), no lunge (`startAnim`).
        quiet = (msg.quiet == true or general) or nil,
        general3 = general,
        -- Viewer-relative: this client's ally side faces as the player.
        attackerIsPlayer = not self:foeSide(index),
        -- Gen 3 names the move's first target (C5 §7.1 `target`, a field
        -- slot) and marks a spread; the particles go where the move went
        -- rather than onto the first standing foe.
        to = msg.target ~= nil and self:medSlotOf({ slot = msg.target }) or nil,
        spread = msg.spread == 1 or nil,
      }
      -- A blocked ball (BLOCKBALL_ANIM, K22) is knocked away where it was
      -- going: the seat the thrower aimed at (`ballTargetSlot`).
      local lookAt = index
      if anim == "BLOCKBALL_ANIM" then
        lookAt = self:ballTargetSlot({ from = index, attackerIsPlayer = not self:foeSide(index) })
          or index
      end
      if look then list[#list + 1] = { kind = "vfx", spec = look, slot = lookAt } end
      -- Red's X item is one look, the cart's (K20): XSTATITEM_ANIM plays it,
      -- so the bag's look for the same item on the same seat is taken back --
      -- straight behind that seat's `item` only.  ChargeEffect's and
      -- BideEffect's turn-1 XSTATITEM_ANIM (K22) has no item behind it and
      -- plays its plain look.
      if look and anim == "XSTATITEM_ANIM" and itemSeat ~= nil and itemSeat == index then
        self:dropItemLook(index)
      end
      if anim == "ENEMY_HUD_SHAKE_ANIM" then
        self.medHudShake = { rows = list, own = own, link = link, queued = not hudHeld }
      elseif behind then
        self.medAnimBehind = list
      else
        -- PlayBattleAnimation2's slow shake behind THRASH's square or
        -- PoisonEffect's SHAKE_SCREEN_ANIM (Mediated.followShake).
        local follow = self:usesBattlefield() and Mediated.followShake(anim, own) or nil
        local row = follow and Mediated.followRow(follow, list) or nil
        if row then rows[#rows + 1] = { kind = "shakefx", fx = row.shakefx, shakeWait = row.shakeWait } end
      end
    end

  elseif kind == "item" then
    -- Ball id for AnimPlayer opts on the following toss/shake chain.
    local Effects = effectsFor(self.game)
    local effect = msg.text and Effects.itemEffect(msg.text)
    if effect and effect.ball then
      self.medBall = msg.text
      -- ...and the same id kept past the `over` that clears medBall, for the
      -- `ball` field of the caught announcement. Our own throws only: three
      -- other people may be throwing balls at the same wild, and the catcher
      -- is the one whose ball worked.
      if self:medSlotOf(msg) == self.mine then self.caughtBall = msg.text end
    end
    -- ...and what the bag looks like opening, on the seat of whoever opened
    -- it. Balls answer nil (`Vfx.forItem`) and are left to the throw chain,
    -- which already draws the arc, the rocking and the burst.
    local look = self:itemVfx(msg.text)
    if look and index then
      -- Marked as the bag's look: Red's XSTATITEM_ANIM behind an X item
      -- takes its place (`anim`, `dropItemLook`).
      rows[#rows + 1] = { kind = "vfx", spec = look, slot = index, from = index, itemLook = true }
    end
    -- ...and the seat an X item's XSTATITEM_ANIM behind it may take that look
    -- over for (the `anim` branch).
    self.medItemSeat = index
    -- The `item` text is the item's id (Gen 3's, its number), never a line:
    -- the referee's own `msg` beside it is the sentence, on every generation
    -- since wave 5 -- Red's in pokered's words ("ANN used POKe BALL!", a
    -- medicine's own line), Gold's and Gen 3's likewise -- so printing the id
    -- here put a line no cart prints ("POTION") ahead of the cart's.

  elseif kind == "status" then
    -- Truth first: the plate reads `mon.status`, and a condition the referee
    -- lifted (wake, thaw, Awakening, Full Heal) arrives with no token. The
    -- VFX row still only draws -- a lift is a sentence rather than a sight.
    -- `confused` rides beside it: 1 inflicted, 0 snapped out, never a
    -- standing token.
    --
    -- A `status` naming a party member (`mon`: Gold's HEAL BELL, one per
    -- cured monster -- pokecrystal BattleCommand_HealBell zeroes every
    -- wPartyMon status byte of the user's side, benched ones too) lands on
    -- that member (`partyAt`, `medStatusAt`), and only on the seat's battler
    -- when it is the one standing.
    local partyAt = (msg.mon ~= nil and index) and self:medStatusAt(index, slot, msg.mon) or nil
    if index and not (msg.mon ~= nil and partyAt == nil) then
      rows[#rows + 1] = {
        kind = "status", slot = index, status = msg.status,
        confused = msg.confused, partyAt = partyAt,
      }
    end
    local look = Vfx.forStatus(msg.status)
    if not look and msg.confused == 1 then
      look = Vfx.forStatus("confusion")
    end
    if look and index and partyAt == nil then
      rows[#rows + 1] = { kind = "vfx", spec = look, slot = index }
    end

  elseif kind == "stat" then
    -- Arrows on the seat, and the direction comes off the sentence rather than
    -- off `amount`: the referee sends the resulting *stage*, not the change,
    -- so the number alone cannot say which way it went. Same reading as
    -- MediatedBattle's twin, and the same function: Gen 3's `delta` first,
    -- then the sentence, then the signed `stage` (contract K10) as the
    -- tie-break a sentence naming no direction leaves.
    local down = Mediated.statFell(msg)
    local look = Vfx.forStat(down and -1 or 1)
    if look and index then
      rows[#rows + 1] = { kind = "vfx", spec = look, slot = index }
    end

  elseif kind == "switch" then
    -- Already said in the `msg` beside it, and the `send` that follows every
    -- switch -- printing `text` (a species) would say the same thing twice in
    -- worse words. Its `mon` stamp is not read here either: the referee emits
    -- the pair together and carries the same stamp on both, so the `send` above
    -- is the one place a seat's occupant changes.

  elseif kind == "turn" or kind == "over" then
    -- Neither draws anything. `turn` is the signal that the batch collected so
    -- far is complete, and `over` says the field is done -- the outcome is a
    -- separate message and is what this screen actually ends on.
    --
    -- ...except a `turn` that names a **slot**, which is not the next turn at
    -- all. It is the referee's replacement solicitation (`Battle:_openReplace`
    -- in src/BattleSim/Turn.lua): that seat fainted with a bench left and is
    -- being asked for a send-out, one event per owing seat, and nothing else
    -- resolves until every one of them has answered. So it is narrated with the
    -- **same row a host-simulated faint produces** -- `CoopSim.announceFaint`
    -- emits `choose` and this screen has always known how to draw it (see the
    -- `choose` branch in `playEvents`: the seat is marked `awaiting`, its owner
    -- gets the bench picker, and the other three get the line naming them).
    -- One replacement pause on this screen rather than two, and the wait line,
    -- the menu hold and the clear-on-send all come for free because they are
    -- the ones the co-op path already uses.
    --
    -- An older referee sends no `slot` and lands in the comment above: every
    -- `turn` is a turn, exactly as it was.
    --
    -- The trainer is read from the sim rather than the event -- the referee's
    -- solicitation carries `amount` and `slot` and no name (there is nothing on
    -- the wire for it), and the seat this screen holds is the same seat the
    -- referee is asking.
    if kind == "turn" and index then
      rows[#rows + 1] = {
        kind = "choose", slot = index, trainer = slot and slot.name,
      }
    end

  elseif kind == "chose" or kind == "unchose" or kind == "moves" then
    -- Applied in onBattleEvent (markActed / unmarkActed / medMoveList), never
    -- narrated. Reaching here is a no-op so a queued copy cannot print the
    -- trainer's name as a battle line.

  elseif kind == "held" and self.gen2Mediated then
    -- Gold's own `held` (contract K3), never said -- its `text` is the item's
    -- *id*, and the referee's own sentence about it is the `msg` right behind;
    -- falling through to the branch below would print "LEFTOVERS" as a battle
    -- line.  Applied (`applyHeld2`) as a row, in the stream's order, rather
    -- than at parse: an `exp` row is paid when the batch is played, and the
    -- cart pays a knockout at the faint -- so a THIEF later in the same turn
    -- that takes an EXP.SHARE must not have taken it before the award reads
    -- it (Exp2 counts holders by item at award time, the cart's
    -- IsAnyMonHoldingExpShare).
    rows[#rows + 1] = { kind = "held2", msg = msg, slot = index }
    local look = self:itemVfx(msg.text)
    if look and index then
      rows[#rows + 1] = { kind = "vfx", spec = look, slot = index, from = index }
    end

  elseif kind == "run" then
    -- A `run` names the runner's seat and its trainer, never a line (the
    -- `text` is the player's name).  Who ran -- and whether it was this
    -- client's own seat -- is kept for the ending (`onBattleOutcome`): a
    -- coop_wild escape is the referee's own "Got away safely!", a coop_pvp
    -- run is the cart's link-run line for this viewer
    -- (Mediated.linkRunLine).  Printing the name here put a line no cart
    -- prints (the runner's trainer's name) ahead of it.  Gen 3's referee
    -- follows the event with its own line ("Got away safely!", "Wild X
    -- fled!", a move's escape sentence).
    local side = slot and slot.side or msg.side
    if side == "a" or side == "b" then
      self.medRan = self.medRan or {}
      local ran = self.medRan[side] or {}
      ran.name = ran.name or seatMonName(slot)
      if index ~= nil and index == self.mine then ran.me = true end
      self.medRan[side] = ran
    end

  else
    -- status, stat, run, wait, reconnect: the referee's own sentence is
    -- the whole of what they contribute to a screen today. The state they
    -- describe rides on the events beside them -- a status that gated a move is
    -- followed by the `damage` that did or did not happen.  No mark of a
    -- Red / Gold line reaches the box (`medViewLine`).
    say(self:medViewLine(msg.text))
  end
  return rows
end

function M:medSlotOf(msg)
  if msg.slot == nil then return nil end
  return (self.medSlots or {})[msg.slot]
end

function M:medFieldOf(index)
  if index == nil then return nil end
  return (self.medFields or {})[index]
end

-- Which of this slot's party the referee means by that name.
--
-- Matched through `Wire.name`, because that is what the *uploaded* species went
-- through: comparing a raw nickname against a sanitised one would miss every
-- monster whose name carries punctuation the sanitiser drops.
--
-- **A name can name two monsters, and in a coop_npc it usually does.** The
-- earlier reading of this -- "wrong only for a player who nicknamed two of their
-- team identically" -- was wrong about who hits it: an NPC trainer carrying two
-- of the same species is ordinary, and src/Coop.lua:1938 deals a trainer's team
-- alternately into the two ownerless seats, so both copies land in *one* seat and
-- every replacement send for it collides. Matching the first entry then fielded
-- the corpse the referee had just knocked down -- a monster standing up again one
-- KO later, with `slot.active` left disagreeing with the referee for the rest of
-- the fight.
--
-- So a living match wins and a fainted one is only the fallback. That is the
-- client-side mirror of the rule the referee picks by (`firstLiving`,
-- src/BattleSim/Turn.lua:405-411, and the bench search `_bestSeBench` builds on
-- it): the referee never fields a monster at 0 HP, so a living namesake is always
-- the better reading of the same word. The fallback is kept rather than returning
-- nil so a client whose HP has drifted from the referee's still draws *something*
-- for the send -- and `playEvents` refuses to field it, see the guard there.
--
-- Counting faints to track send-outs is still wrong more often and more quietly;
-- the actual cure for the residual (two *living* namesakes in one seat) is the
-- referee's own `mon` stamp, resolved ahead of this by `medSendIndex`.
function M:medPartyIndex(slot, species)
  if not (slot and type(species) == "string") then return nil end
  local data = self.game and self.game.data
  local fallback = nil
  for i, mon in ipairs(slot.party or {}) do
    local def = data and (data.pokemon or {})[mon.species]
    local name = mon.nickname
    if self.gen3 then
      -- The name the sheet was uploaded under (Sheet3.displayName), which is
      -- what the referee narrates a Gen 3 mon by.
      name = Sheet3.displayName(mon, tonumber(mon.species or mon.speciesId))
    end
    if type(name) ~= "string" or name == "" then name = def and def.name end
    if type(name) ~= "string" or name == "" then name = mon.species end
    if Wire.name(name) == species then
      if (mon.hp or 0) > 0 then return i end
      if fallback == nil then fallback = i end
    end
  end
  return fallback
end

-- Which party position the referee *said* it fielded, when it said one.
--
-- `send` / `switch` carry `mon`: the 0-based position of the monster the referee
-- put on the field. It is the same field a mediated `exp` row already carries
-- (src/BattleSim/Turn.lua:2538, `winner.index - 1`) and it rides the wire on the
-- same sanitiser -- `Wire.battleEvent` bounds `mon` for every kind, not for `exp`
-- alone (src/Wire.lua:1706) -- so nothing on the transport had to change for it.
--
-- It is preferred over the name because it is the referee's own answer rather
-- than this screen's reconstruction of it, which closes the one case
-- `medPartyIndex` cannot read at all: two *living* monsters with the same name in
-- one seat, where the referee picked the second. A referee that predates the
-- stamp sends none, and the name is then the whole of the answer -- which is what
-- this screen did before, unchanged.
--
-- Two things it is not:
--
--   * **Not the same counting space for our own seat.** The referee counts in the
--     sheets this client uploaded, and `Mediated.snapshotMons` skips a monster it
--     cannot describe, so one skip shifts every index after it. Our own seat is
--     therefore translated sheet -> `sheet.slot` -> party position by
--     `medPartySlot`, exactly as `gainExp` translates the `mon` on a mediated
--     `exp` row. An NPC seat has no sheets on this client to translate through
--     (`npcMons` interleaves both ownerless seats into one list and the hub deals
--     it back out, src/Hub.lua:1384-1392), so its index is read straight -- and
--     the checks below are what stands in for the translation.
--   * **Not trusted blind.** Out of range, or naming a monster this screen has at
--     0 HP, means the two sides are counting differently -- an older referee, a
--     skipped sheet, a lossy stream. Either way the name is the better reading,
--     so `nil` here falls back to it rather than fielding whatever the number
--     happened to land on.
function M:medStampIndex(index, slot, mon)
  local at = tonumber(mon)
  if not (slot and at) then return nil end
  at = math.floor(at) + 1
  if at < 1 then return nil end
  if self:isMine(index) then at = self:medPartySlot(at) end
  local pick = at and (slot.party or {})[at]
  if not pick then return nil end
  if (pick.hp or 0) <= 0 then return nil end
  return at
end

-- The party position a `status` event's `mon` names on seat `index` (the
-- 0-based uploaded index; ours through `medPartySlot`, anybody else's as the
-- party they described), fainted or not -- a cure reaches the whole party.
-- nil for a member the seat does not hold.
function M:medStatusAt(index, slot, mon)
  local at = tonumber(mon)
  if not (slot and at) then return nil end
  at = math.floor(at) + 1
  if at < 1 then return nil end
  if self:isMine(index) then at = self:medPartySlot(at) end
  if not (at and (slot.party or {})[at]) then return nil end
  return at
end

-- The referee's stamp first, its word second.
function M:medSendIndex(index, slot, msg)
  return self:medStampIndex(index, slot, msg and msg.mon)
      or self:medPartyIndex(slot, msg and msg.text)
end

-- One thing that happened, in order.
--
-- `seq` is what makes the stream a stream, and it is read exactly as
-- src/MediatedBattle.lua reads it: a sequence already passed is a duplicate and
-- is dropped, and a jump forward is counted rather than refused. Refusing the
-- jump would leave the screen waiting on a message that is not coming; counting
-- it makes a lossy hub visible in a log while the fight -- whose state lives on
-- the referee -- carries on from what did arrive.
function M:onBattleEvent(msg)
  if not self.mediated then return false end
  if msg.battle ~= self.battleId then return false end
  if msg.seq <= self.medSeq then return false end
  if msg.seq > self.medSeq + 1 and self.medSeq > 0 then
    self.medGaps = self.medGaps + 1
  end
  self.medSeq = msg.seq

  -- A peer answered this turn. Applied now, not batched with narration: the
  -- wait line has to drop their name the moment the hub accepts the choice,
  -- and a `chose` queued until `turn` would land after the menu reopened.
  if msg.t == "chose" then
    local index = self:medSlotOf(msg)
    if index then self:markActed(index) end
    if index ~= nil and index == self.mine then self.choiceAck = nil end
    return true
  end
  if msg.t == "unchose" then
    local index = self:medSlotOf(msg)
    if self.ownSlots then
      -- Our own partner cancel, already applied when it was filed
      -- (`cancelPartner`): a seat that has filed again since is not undone by
      -- the late word of the first.
      if index and not (self.filed and self.filed[index]) then
        self:unmarkActed(index)
        if self.pendingItems then self.pendingItems[index] = nil end
      end
      return true
    end
    if index then self:unmarkActed(index) end
    if index == self.mine then
      self.pendingItem = nil
      self.pendingItemSlot = nil
    end
    return true
  end
  -- Gen 3: our seat's own switch-in, faint or TRANSFORM puts that seat's
  -- cursors back on the first row (`noteCursorEvent3`), read as it arrives so
  -- the batch's turn reset already opens the menu on what is left.
  if self.gen3 then self:noteCursorEvent3(msg) end
  -- Gold's 0-HP `standing` state (BattleSim2 Turn, wave 5), read off the
  -- stream: a seat a hit left at 0 HP with no `faint` behind it -- SPIKES on
  -- a successor, PERISH SONG's count -- is still the monster in that seat
  -- until the cart's next faint check knocks it out (docs/bugs_and_glitches
  -- .md, "Perish Song and Spikes can leave a Pokémon with 0 HP and not
  -- faint"), and the referee asks it for a choice and lets it act.  Noted at
  -- intake, so a `faint` later in the same batch is already read by the time
  -- the batch plays; `seatDown` is where the rules read it.
  if Gen.generation(self.game) == 2 and not self.gen3 then
    local at = self:medSlotOf(msg)
    if at and (msg.t == "damage" or msg.t == "drain") and tonumber(msg.hp) == 0 then
      self.medStanding = self.medStanding or {}
      self.medStanding[at] = true
    elseif at and (msg.t == "faint" or msg.t == "send"
        or ((msg.t == "damage" or msg.t == "drain") and (tonumber(msg.hp) or 0) > 0)) then
      if self.medStanding then self.medStanding[at] = nil end
    end
  end
  -- Timeout / took-too-long lines: show immediately. Batched behind `turn`, a
  -- client that left the choose menu the moment auto-pick landed (the player
  -- who stalled) never saw the explanation before the next A-mash cleared the
  -- queue -- which is exactly who the line is for.
  if msg.t == "msg" and type(msg.text) == "string"
     and (Mediated.plainLine(msg.text):find("ran out of time", 1, true)
          or Mediated.plainLine(msg.text):find("took too long", 1, true)) then
    self:say(self:medViewLine(msg.text))
    return true
  end
  if msg.t == "item" then
    -- A solo double holds one pending item per seat (`noteFiled`); the event
    -- names the seat whose bag use it was.
    local at = self:medSlotOf(msg)
    if self.ownSlots then
      if self:isMine(at) then self:confirmOwnItem(at, msg.text, msg.amount) end
    elseif at == self.mine then
      self:confirmMediatedItem(msg.text, msg.amount)
    end
    -- Still narrate via medRows below.
  end
  if msg.t == "moves" then
    local index = self:medSlotOf(msg)
    -- One of our seats: co-op's one, either of a solo double's two (each
    -- with its own Transform / Mimic overlay, `overlayAt`).
    local ours
    if self.ownSlots then ours = self:isMine(index) else ours = index == self.mine end
    if ours and type(msg.moves) == "table" then
      if self.gen3 and msg.mon ~= nil then
        self:sketchMine3(index, msg.mon, msg.moves)
      end
      -- `mon` marks a PP spend/restore. Absent is Transform/Mimic -- replace
      -- the overlay even when the copied ids match the current list.
      --
      -- On Red / Gold a co-op seat's `mon` is read for whose list it is
      -- (`medMovesMon`): the overlay is the monster on the seat's, so a list
      -- for a benched monster -- or for the one that just left, which the
      -- referee states behind the send-out (Gold's party PP a MYSTERYBERRY
      -- restored under Transform) -- is written onto that party monster, never
      -- onto the overlay nor onto whoever stands here now.  Gen 3 and a solo
      -- double keep their own reading below.
      local named, onSeat = self:medMovesMon(index, msg.mon)
      -- Gold's SKETCH, written home first (Mediated.sketchHome): onto the
      -- party monster on our seat -- the live save monster, whose list is the
      -- FIGHT list when no overlay is up -- so the spend below matches it.
      if msg.mon ~= nil and named then
        local prior = (onSeat and self:overlayAt(index)) or named.moves
        if Mediated.sketchHome(self.game, self.mode, prior, msg.moves, named) then
          self:resheetMine(msg.mon, named)
        end
      end
      if msg.mon ~= nil and named and not onSeat then
        self:syncPartyPp(named, msg.moves)
      elseif msg.mon ~= nil and self:benched3(index, msg.mon) then
        -- An ETHER on a monster of ours that is not out: the save's PP alone,
        -- never the FIGHT list of the one standing.
        self:savePp3(msg)
      elseif msg.mon ~= nil then
        if self:overlayAt(index) then
          self:setOverlayAt(index, msg.moves)
          -- A MIMIC's spends, onto the party's list by slot
          -- (Mediated.mimicOverlay / slotPp): Red's mimicked slot pays MIMIC's
          -- PP; Gold's never does, though its other slots still pay theirs.
          if named and onSeat and self.medOverlayMimic then
            Mediated.slotPp(named.moves, msg.moves, Gen.generation(self.game))
          end
        else
          self:syncLivePp(msg.moves, index)
        end
        -- Gen 3's FIGHT rows are copies (Sheet3.moves), so the spend has to
        -- be written onto the session mon itself to reach the save.
        if self.gen3 then self:savePp3(msg) end
      else
        -- A TRANSFORM or a MIMIC overlay; which one decides whether the
        -- referee's later PP for it is also the party's (Mediated.mimicOverlay).
        -- Co-op's one Red / Gold seat: a solo double is Gen 3's alone.
        if not self.ownSlots and not self.gen3 then
          local seat = self:mySlot()
          local own = seat and seat.battler and seat.battler.curMoves
          self.medOverlayMimic = Mediated.mimicOverlay(self.game, own, msg.moves,
            Gen.generation(self.game))
          -- Gold's TRANSFORM lifts the user's own Disable (ResetActorDisable,
          -- MediatedBattle `noteDisableLine`); Red's keeps it.
          if Gen.generation(self.game) == 2 and not self.medOverlayMimic then
            self.medDisabled = nil
          end
        end
        self:setOverlayAt(index, msg.moves)
      end
    elseif index and type(msg.moves) == "table" and msg.mon == nil then
      -- Another seat's TRANSFORM / MIMIC list: its battle list now, which a
      -- Red MIMIC aimed at it lists (`seatMoveList`).
      self.medSeatMoves = self.medSeatMoves or {}
      self.medSeatMoves[index] = msg.moves
    elseif index and type(msg.moves) == "table" and not self:foeSide(index) then
      -- A teammate's PP, spent or restored: this copy of their party is what
      -- an ETHER for them lists.
      local seat = self.sim and self.sim:slot(index)
      local at = self:medStatusAt(index, seat, msg.mon)
      local mon = at and seat.party[at] or nil
      if mon and self.gen3 then
        Sheet3.applyToMon(mon, { moves = msg.moves })
      elseif mon then
        self:syncPartyPp(mon, msg.moves)
      end
    end
    return true
  end
  -- Whoever comes out on a seat brings no list the last one wore.
  local outAt = (msg.t == "send" or msg.t == "switch") and self:medSlotOf(msg) or nil
  if outAt and self.medSeatMoves then self.medSeatMoves[outAt] = nil end
  -- A send-out on one of a solo double's seats: that seat's overlay goes, its
  -- replacement claim is spent, and its picker (if the referee answered for
  -- it) comes down. The co-op arm below is the one-seat original.
  local sentAt = (msg.t == "send" or msg.t == "switch") and self:medSlotOf(msg) or nil
  if self.ownSlots then
    if sentAt and self:isMine(sentAt) then
      self:setOverlayAt(sentAt, nil)
      if self.claims then self.claims[sentAt] = nil end
      self:dropReplace(sentAt)
    end
  -- A send-out on our seat replaces the Transform/Mimic list: the new mon
  -- fights with its uploaded moves until another `moves` event lands.
  elseif (msg.t == "send" or msg.t == "switch") and self:medSlotOf(msg) == self.mine then
    self.medMoveList = nil
    self.medMustReplace = nil
    if self.replacing then self.replacing = nil end
    -- ...and any Bide of the one that left; the name the referee narrates
    -- the newcomer under is the one its Bide lines will carry.
    self.bideFiled, self.bideStoring, self.bideLocked = nil, nil, nil
    self.bideOn1 = nil
    -- ...and its Disable (`noteDisableLine`): a newcomer has none -- nor
    -- Gold's item bits, unless a BATON PASS carried them (`noteItemFlags2`).
    self.medDisabled = nil
    self.medItemFlags2 = self.medItemFlags2Passed
    self.medItemFlags2Passed = nil
    if msg.t == "send" and type(msg.text) == "string" then self.medMineName = msg.text end
  -- ...and so does a faint on it (Red / Gold): both referees hand a fallen
  -- monster its own list back there (BattleSim Effects.untransform, BattleSim2
  -- `_clearSubstatus`), so a list the referee states for it behind the faint
  -- is its party list, not a new overlay for a monster that is down.  Gen 3
  -- keeps its overlay to the send-out, as before.
  elseif msg.t == "faint" and not self.gen3 and self:medSlotOf(msg) == self.mine then
    self.medMoveList = nil
    self.bideFiled, self.bideStoring, self.bideLocked = nil, nil, nil
    self.bideOn1 = nil
  end
  -- Whose move the next used line is, and a call of ours that was a BIDE
  -- (`noteBideAnim`).
  if msg.t == "anim" and not self.ownSlots and not self.gen3 then
    self:noteBideAnim(msg)
  end
  -- Our monster's Disable, as the referee says it (`noteDisableLine`), and
  -- Gold's item bits (`noteItemFlags2`).
  if msg.t == "msg" then
    self:noteDisableLine(msg.text)
    self:noteItemFlags2(msg.text)
  end
  -- Red's Bide (wave 5; MediatedBattle `bideLine1` has the rule): bounded by
  -- our monster's "used BIDE" line and its release -- or the confusion
  -- self-hit / full paralysis that clear STORING_ENERGY -- since a Red store
  -- turn says nothing at all.  The start is ours only when this seat filed
  -- the BIDE and the line is not another seat's (`usedLineOurs`): a partner
  -- or a foe of our species says the same words (MediatedBattle's "Bide that
  -- asks" note has why that gate, and not the others).
  if msg.t == "msg" and not self.ownSlots and not self.gen3
     and Gen.generation(self.game) == 1 then
    local who = type(msg.text) == "string"
      and Mediated.plainLine(msg.text):match("^(.-) is confused!?$") or nil
    if who then self.confusedNow = who end
    local said = Mediated.bideLine1(msg.text, self.medMineName,
      Mediated.bideLabels(self:liveMoves(), self.game), self.confusedNow)
    if said == "start" then
      self:noteCalledBide(msg.text, msg.seq)
      if self.bideFiled and self:usedLineOurs(msg.seq, msg.text) then self.bideOn1 = true end
    elseif said == "release" or said == "end" then
      self.bideOn1, self.bideFiled = nil, nil
    end
  end
  -- A Bide going on (Gold; MediatedBattle's `noteBideLine` has the rule):
  -- our monster's "used BIDE!" (the first turn's only line) or storing line,
  -- and the release that ends it...
  if msg.t == "msg" and self.callFiled and not self.bideFiled and not self.ownSlots
     and Gen.generation(self.game) == 2 and not self.gen3
     and Mediated.bideLine(msg.text, self.medMineName,
       Mediated.bideLabels(self:liveMoves(), self.game)) == "start" then
    self:noteCalledBide(msg.text, msg.seq)
  end
  if msg.t == "msg" and self.bideFiled and not self.ownSlots
     and Gen.generation(self.game) == 2 and not self.gen3 then
    local said = Mediated.bideLine(msg.text, self.medMineName,
      Mediated.bideLabels(self:liveMoves(), self.game))
    if said == "store" or (said == "start" and self:usedLineOurs(msg.seq, msg.text)) then
      self.bideStoring = true
    elseif said == "release" then
      self.bideFiled, self.bideStoring = nil, nil
    end
  end
  -- ...read as the next turn opens: its FIGHT is `.locked_in` only when the
  -- turn just closed said our monster started or is storing energy.  A call
  -- filed for that turn has said what it called by now.
  if msg.t == "turn" and msg.slot == nil and not self.ownSlots then
    self.bideLocked = (Gen.generation(self.game) == 2 and self.bideFiled == true
      and self.bideStoring == true)
      or (Gen.generation(self.game) == 1 and self.bideOn1 == true)
    self.bideStoring = nil
    self.confusedNow = nil
    self.callFiled = nil
    -- A BATON PASS that sent nobody out carries nothing over.
    self.medItemFlags2Passed = nil
  end

  -- A foe's sleep clip held behind its line (`medRows`, Mediated.viewerAnim)
  -- is queued after that line, or ahead of anything else that comes first.
  local function flushBehind()
    local held = self.medAnimBehind
    self.medAnimBehind = nil
    for _, row in ipairs(held or {}) do self.medPending[#self.medPending + 1] = row end
  end
  if msg.t ~= "msg" then flushBehind() end
  -- A Red HUD shake held for the status line behind it (`medRows`,
  -- Mediated.hudShakeFor) is settled by this event, ahead of what it queues:
  -- that line, or -- anything else coming first -- no line at all.
  if self.medHudShake then self:medResolveHudShake(msg.t == "msg" and msg.text or nil) end
  -- A Gold send-out's line, held for this event (`noteSendRows`): a
  -- drag-out's own line takes its place.  `moves` -- which a send-out may
  -- state for the monster that left -- returned above, and is no answer.
  local heldSend = self.medSendHeld
  self.medSendHeld = nil
  if heldSend and msg.t == "msg" and Mediated.draggedOutLine(msg.text, heldSend.species) then
    self:dropSendRows(heldSend)
  end
  for _, row in ipairs(self:medRows(msg)) do
    self.medPending[#self.medPending + 1] = row
  end
  if msg.t == "msg" then flushBehind() end
  if msg.t == "reconnect" then self.awaitingReconnect = false end
  -- The two that close a batch. Everything between them is collected, for the
  -- reason in this section's header: a menu taken away mid-decision is a turn
  -- the player cannot answer.
  if msg.t == "turn" then
    -- ------- two readings of one event, told apart by `slot`
    --
    -- WITHOUT a slot this is the ordinary choice window opening, and everything
    -- below it is what it always was. WITH one it is the referee soliciting the
    -- replacement that seat owes -- the choice window is *not* opening, and the
    -- row `medRows` just queued (`kind = "choose"`) is what asks for it.
    --
    -- `medReplaceWait` is the screen's copy of that phase, and it is set before
    -- the flush because the flush is what plays the rows: `after`, the phase the
    -- handover lands on when they run out, is decided from it (see
    -- `M:replaceHold`).
    local owed = self:medSlotOf(msg)
    self.medReplaceWait = owed
    -- A solo double's opening pair, laid out the cart's way before the batch
    -- that carries it is played.
    if self.soloIntro3 then self:composeIntro3() end
    -- A solo double's choice window, numbered: a slot-less `turn` naming the
    -- turn already open is that window handed back (see below), and what was
    -- filed in it is still filed at the referee -- the flush that follows
    -- forgets the pending spends, so they are kept aside for it.
    local reopened = nil
    if self.ownSlots and owed == nil then
      local n = tonumber(msg.amount)
      if n ~= nil and n == self.medTurn3 then reopened = { items = self.pendingItems } end
      self.medTurn3 = n
    end
    local played = self:medFlush()
    if owed == nil then
      -- Arm replace only after the faint/msg batch is queued: update() drains
      -- `messages` before `replacing`, so pacing is faint line → picker → send.
      if self.medMustReplace then
        local seat = self.sim and self.sim:slot(self.mine)
        local bench = seat and self:benchOf(seat) or {}
        if #bench > 0 then
          self.replacing = true
          self.switchIndex = 1
        else
          -- Empty bench: do not open a dead picker; spectating / over owns this.
          self.medMustReplace = nil
          self.replacing = nil
        end
      end
      -- ------- a solo double's `turn` with nothing in front of it
      --
      -- src/SoloBattle.lua feeds a bare `turn` to hand the window back unspent
      -- (a trainer RUN that reached it, M:_pump), and no batch played means no
      -- `playEvents` to put the menu back. So it is put back here, from mon 1.
      -- The window is the one still open -- the same turn number -- so a seat
      -- this screen filed in it stays filed (the referee holds that command;
      -- the flush only forgot that it had answered), and is passed over at the
      -- handover (`syncChooser`) like a seat the referee answered for. A new
      -- turn that happened to play nothing starts from nothing.
      if self.ownSlots and not played and not self.result and not self.replacing then
        if reopened then
          self.pendingItems = reopened.items
          for index in pairs(self.filed or {}) do self:markActed(index) end
          self.chooser, self.mine = 1, self.ownSlots[1]
          self.itemList = nil
        else
          self:resetChooser()
        end
        -- ...on the seat's own cursor (`restoreCursors3`): a trainer's RUN
        -- handed back reopens on RUN, as the cart's refusal does.
        if self.gen3 then self:restoreCursors3() end
        self.phase = "messages"
        self.after = "choose"
      end
    elseif self.ownSlots and self:isMine(owed) then
      -- One of a solo double's seats is asked: the `choose` row above queued
      -- its picker (`queueReplace`). The older stream's `medMustReplace` is
      -- never armed for a shared team, and a seat this screen has nothing to
      -- offer -- a party it disagrees with the referee about -- is let go
      -- rather than opened onto an empty list.
      self.medMustReplace = nil
      local seat = self.sim and self.sim:slot(owed)
      local bench = seat and self:benchOf(seat) or {}
      if #bench == 0 then
        if seat then seat.awaiting = nil end
        self:dropReplace(owed)
      end
    elseif owed == self.mine then
      -- ------- and this is the arming, **once**
      --
      -- The picker is already open: the `choose` row above ran through
      -- `playEvents` inside `medFlush` and set `replacing` there, at the same
      -- point in the batch the old `medMustReplace` block armed it -- after the
      -- faint rows were queued, before `update` drains them. Re-arming here
      -- would be a second arming of the same picker off the same event, and it
      -- would reset `switchIndex` under a player who had already moved the
      -- cursor with a queued row still playing.
      --
      -- So `medMustReplace` is *retired* instead. It was the older stream's way
      -- of remembering a faint until the next turn opened, and a referee that
      -- solicits has said the same thing out loud and more precisely -- keeping
      -- both would arm the picker again on the slot-less turn that follows the
      -- send, over a seat that is no longer empty. (The `send`/`switch` clear
      -- above retires it on the ordinary path for the same reason.)
      --
      -- What is *not* delegated is the empty-bench refusal: `playEvents` arms
      -- the picker for our seat unconditionally, and a solicitation this screen
      -- cannot answer -- a party it disagrees with the referee about -- would
      -- otherwise open a picker with nothing in it and no way out.
      self.medMustReplace = nil
      local seat = self.sim and self.sim:slot(self.mine)
      local bench = seat and self:benchOf(seat) or {}
      if #bench == 0 then
        self.replacing = nil
        if seat then seat.awaiting = nil end
        self.medReplaceWait = nil
      end
    end
  elseif msg.t == "over" then
    self.medMustReplace = nil
    self.medReplaceWait = nil
    self.replacing = nil
    self.replaceQueue = nil
    -- Ball opts / foe hide outlive the turn event: anims still drain from the
    -- message queue after medFlush. Cleared when the fight ends.
    self.medBall = nil
    self.foePicHidden = nil
    self:medFlush()
  end
  return true
end

-- Debit inventory + bagSheet after the hub resolved our item choice.
-- Vitamin save writeback only when amount==1 (hub applied Stat Exp).
function M:confirmMediatedItem(itemId, amount)
  local id = self.pendingItem
  if not id then return false end
  -- Gen 3's `item` event names the id as a string (C5 §7.1); the pick holds
  -- the number.
  if self.gen3 then
    if itemId and tonumber(itemId) ~= tonumber(id) then return false end
    return self:confirmItem3(id)
  end
  if itemId and itemId ~= id then return false end
  local seatSlot = self.pendingItemSlot
  self.pendingItem = nil
  self.pendingItemSlot = nil
  -- The generation's own catalogue: Gold's vitamins resolve through
  -- BattleSim2's, and Gen 1's table has no berry or Kurt ball at all.
  local Effects = effectsFor(self.game)
  local effect = Effects.itemEffect(id)
  -- Gold's X ACCURACY / GUARD SPEC. / DIRE HIT, taken on our monster out:
  -- its bit is set now (`noteItemFlags2`).
  local seat = self:mySlot()
  if Gen.generation(self.game) == 2 and type(effect) == "table" and seat
     and (seatSlot == nil or seatSlot == seat.active) then
    self.medItemFlags2 = self.medItemFlags2 or {}
    for _, key in ipairs(ITEM_FLAGS2) do
      if effect[key] then self.medItemFlags2[key] = true end
    end
  end
  -- Not in a fight between players (Mediated.LINK_MODES, wave 5): a spar
  -- writes nothing home (MediatedBattle `syncMineStatus` has the carts'
  -- reasons); the bag is still spent, the bag being this mod's rule.
  if effect and effect.vitamin and amount == 1 and not Mediated.LINK_MODES[self.mode] then
    local partyIndex = Mediated.vitaminPartyIndex(self.game, self:mySlot(), seatSlot)
    Mediated.writebackVitamin(self.game, partyIndex, id)
  end
  if effect and effect.noConsume then
    self.itemList = nil
    return true
  end
  local inventory = self.game.save and self.game.save.inventory
  if not (inventory and (inventory[id] or 0) > 0) then return false end
  inventory[id] = inventory[id] - 1
  if inventory[id] <= 0 then inventory[id] = nil end
  if self.bagSheet and self.bagSheet[id] then
    self.bagSheet[id] = self.bagSheet[id] - 1
    if self.bagSheet[id] <= 0 then self.bagSheet[id] = nil end
  end
  -- No `owed`: hub already decremented; abandon must not refund.
  self.itemList = nil
  return true
end

function M:medFlush()
  -- A Gen 3 knockout's banked awards are the last thing the batch owes.
  if self.gen3 then self:flushExp3Batch(self.medPending) end
  local rows = self.medPending
  self.medPending = {}
  -- Same boundary `applyTurn` draws for a host-sim `res`: the answers that
  -- filled this batch belong to the turn that just closed. Left in place they
  -- would keep the wait line naming people who already answered, for every
  -- later turn of a refereed fight -- there is no `act` fan-out here to rewrite
  -- `acted` the way the relayed path does. Cleared even when the batch is empty
  -- so `acted` and the wait countdown do not stick across turn boundaries that
  -- carried no narration rows (damage-only turns, reconnect waits, etc.).
  self.acted = nil
  self.choiceAck = nil
  self.waitShown = 0
  -- Hub refused the pending item (never debited) or spend already landed.
  self.pendingItem = nil
  self.pendingItemSlot = nil
  self.pendingItems = nil
  if #rows == 0 then return false end
  self:playEvents(rows)
  return true
end

-- How it ended, from the only party that knows.
--
-- **No mmo.result goes out for this fight** -- see the suppression in
-- src/Coop.lua's `onBattleOver`. The four-client vote existed because no client
-- in a host-simulated battle could be believed about its own win; the referee did
-- every roll, and both hubs ignore a client's report about a battle they ran.
--
-- Read from this client's own id, because a 2-on-2 outcome names four players and
-- two of them are allies -- there is no "the other side" to reason from. Turned
-- back into a *side* so the ordinary `over` row does the rest: the victory
-- theme, the unranked note, and the trainer's parting line all hang off it, and
-- none of them should have a second implementation for a refereed fight.
function M:onBattleOutcome(msg)
  if not self.mediated then return false end
  if msg.battle ~= self.battleId then return false end
  if self.result then return false end

  local mine = self:mySlot()
  local mySide = mine and mine.side
  local result = Mediated.resultForSelf(msg, self.selfId)
  local winner = "draw"
  if result == "win" then
    winner = mySide or "draw"
  elseif result == "loss" then
    winner = (mySide == "a") and "b" or "a"
  end

  -- Why it ended, for the ending past this screen: an escape is no defeat
  -- (Coop `onBattleOver` reads it before deciding a blackout). `reason` is
  -- the same on every client, and is what tells a knockout draw ("ko") from a
  -- timeout. Losing a knockout draw to a timeout needs `how` when the hub
  -- sends it (Gen 3); an older hub omits `how` and CoopField.knockoutHow3
  -- falls back to `reason`. `by` is the side whose action ended a Gen 3 fight,
  -- for the Emerald Teleport/Roar word.
  self.medEndReason = msg.reason
  self.medEndHow = msg.how
  self.medEndBy = msg.by
  -- A solo double's facility forfeit (contract C3: `how = "forfeit"`, or a
  -- `run` under `rules.forfeit`) is the cart's own line, once -- the
  -- referee's when it said one (`forfeitSaid3`), else this screen's (pret
  -- BattleScript_PrintPlayerForfeited, STRINGID_FORFEITEDMATCH) -- never
  -- co-op's "Someone gave up." / "Someone ran away!".
  local forfeitRun = self.soloDouble and (msg.reason == "forfeit"
    or msg.how == "forfeit" or (msg.reason == "run" and self:forfeits3()))
  local linkMode = Mediated.LINK_MODES[self.mode] == true
  -- A wild fight's escape -- the party's RUN, a ROAR / WHIRLWIND sending the
  -- wild monster off, its own flight -- ends on its line with no fanfare
  -- (MediatedBattle `finish` has the carts' reason). Gen 3 link/PvP
  -- concessions keep theirs, as MediatedBattle:finish does.
  self.medPending[#self.medPending + 1] = { kind = "over", winner = winner,
    escaped = (msg.reason == "run" and not forfeitRun
      and not (self.gen3 and linkMode)) or nil }
  local why = MED_REASONS[msg.reason]
  if forfeitRun then
    why = (not self.forfeitSaid3) and self:forfeitedLine3() or nil
  elseif msg.reason == "run" then
    if linkMode then
      -- A fight between players somebody ran from: the cart's link-run line
      -- for this viewer in place of "Someone ran away!" -- "Got away safely!"
      -- for the runner, "Enemy <MON>\nran!" (Red) / "fled!" (Gold) / "ran!"
      -- (Gen 3) across from it, and the same line without the prefix for the
      -- runner's partner, whose side it is (Mediated.linkRunLine; `medRan`,
      -- from the `run` events).  A move's own escape line already said it.
      local ran = self.medRan or {}
      local own = mySide and ran[mySide]
      -- A run nobody's `run` event named (an older stream) keeps the old line.
      why = nil
      if not self.escapeSaid then
        why = Mediated.linkRunLine(ran, mySide or "a", own ~= nil and not own.me,
          Gen.generation(self.game)) or MED_REASONS.run
      end
    elseif self.gen3 then
      -- Gen 3's wild referee narrates every escape itself ("Got away safely!",
      -- "Wild X fled!", a move's line); the cart adds no generic
      -- "Someone ran away!" behind it (MediatedBattle `sayEnding3`).
      why = nil
    elseif self.mode == "coop_wild" then
      -- A party's escape from a wild fight is the cart's "Got away safely!"
      -- and nothing more (Mediated.GOT_AWAY): said here only when the stream
      -- did not narrate the escape itself -- the Red referee's coop_wild roll
      -- says it, a TELEPORT / ROAR / WHIRLWIND says its own line -- so
      -- "Someone ran away!" no longer follows the line it repeated.
      why = (not self.escapeSaid) and Mediated.GOT_AWAY or nil
    end
  end
  if why then
    self.medPending[#self.medPending + 1] = { kind = "msg", text = why }
  end
  -- The coins PAY DAY scattered, picked up by the winners (Gen 3) or by
  -- every human on side a (Red / Gold, contract K11).
  if self.gen3 then
    self:payDay3(msg, result)
  else
    self:payDay12(msg, result, mySide)
  end
  self:medFlush()
  -- Catcher-only grant: everyone read the referee's catch line; only
  -- msg.catcher adds the mon.
  if msg.reason == "catch" then
    local catcher = msg.catcher
    if catcher ~= nil and (catcher == self.selfId
        or tostring(catcher) == tostring(self.selfId)) then
      self:grantCatch(msg)
    end
  end
  return true
end

-- Put the caught wild into this client's party (or PC). Mirrors
-- MediatedBattle:grantCatch — duplicated so CoopBattle owns the coop_wild
-- path without sharing a module with the 1v1 screen.
--
-- Host usually has wildCatchMon from the engine encounter. Partner / joiner
-- often does not; rebuild from msg.caught (Effects.caughtSheet) so a catcher
-- who never held the wild can still Party.add / Boxes.deposit.
function M:grantCatch(msg)
  if self.gen3 then return self:grantCatch3(msg) end
  local mon = self.wildCatchMon
  -- Gold: the item the wild monster still holds at the throw -- the one the
  -- host rolled for it (`wildMons`), unless a `held` event said it was eaten or
  -- taken (`applyHeld2` keeps the foe's in `foeHeld2`; the lone wild sheet is
  -- party index 0).  pokecrystal PokeBallEffect keeps wEnemyMonItem as the
  -- battle left it.  Only an item this client described (`ownItem2`); a `held`
  -- naming any other leaves the monster holding nothing, not the item it was
  -- rolled -- the wild monster only took a foreign item with a THIEF of its
  -- own, which takes only when its user holds nothing (pokecrystal
  -- BattleCommand_Thief `.enemy`), so that roll was already eaten or taken
  -- (MediatedBattle:caughtHolding2, the 1v1 screen's twin of this).
  if self.gen2Mediated and mon and type(self.foeHeld2) == "table" then
    local held = self.foeHeld2[0]
    if held == false then
      mon.item = nil
    elseif held ~= nil then
      mon.item = (self:ownItem2(held) or self:foeCanHold2(held, mon.species))
        and held or nil
    end
  end
  if not mon and msg and msg.caught then
    mon = M.monFromCaughtSheet(self.game, msg.caught)
    if not mon then
      self:say("Caught, but could not\nadd to the party.")
      return
    end
    -- A catcher who never held the encounter (the joiner) rebuilt it off the
    -- referee's sheet, which carries the item the monster held at the throw
    -- (or, after a `held` event, what `foeHeld2` says it holds now).  The
    -- sheet is the host's claim, so it is kept on this client's own data's
    -- word only (`foeCanHold2`: the caught species' own item slots), or as an
    -- item this client itself brought (`ownItem2` -- a THIEF of its own the
    -- wild monster answered).  Otherwise the monster arrives holding nothing,
    -- as every joiner's catch did before.
    if self.gen2Mediated then
      local held = type(self.foeHeld2) == "table" and self.foeHeld2[0] or nil
      if held == nil then held = Wire.id(msg.caught.heldItem) end
      if held and (self:ownItem2(held) or self:foeCanHold2(held, mon.species)) then
        mon.item = held
      end
    end
  end
  if not mon then return end
  local game = self.game
  local save = game and game.save
  if not save then return end
  -- What the naming prompt will ask about: the species record's display name,
  -- because a wild that has just been caught has no nickname yet. Same choice
  -- MediatedBattle:grantCatch makes, and the same one the engine's own catch
  -- makes (it asks about `self.enemy.name`).
  local label = M.caughtLabel(game, mon)
  -- The #DEX, the OT stamp and (on Gold) the UNOWN form, before the monster is
  -- put anywhere -- the order the engine's own capture writes them in.
  local isNew = Gen.recordCatch(game, mon)
  local okParty, Party = pcall(require, "src.pokemon.Party")
  local okBoxes, Boxes = pcall(require, "src.pokemon.Boxes")
  local destination
  if okParty and Party.add(save.party, mon) then
    destination = "party"
  elseif okBoxes and Boxes.deposit(save, mon) then
    destination = "box"
  else
    self:say("But every BOX\nis full!")
    return
  end
  -- In front of the line saying where it went, which is where the engine
  -- prints it. The #DEX page that follows it there is deliberately not
  -- opened -- see MediatedBattle:grantCatch for why.
  if isNew then self:say(Gen.dexAddedText(game, label)) end
  if destination == "party" then
    self:say((mon.nickname or mon.species or "It") .. " was\nadded to the party!")
  else
    self:say((mon.nickname or mon.species or "It") .. " was\nsent to the PC!")
  end
  -- Boxed catches are named too: AddPartyMon and SendNewMonToBox both call
  -- AskName on the cart, so a full party costs the slot and not the naming.
  self:oweNickname(mon, label)
  -- The engine's own `pokemon.caught`, through MediatedBattle's announcer --
  -- shared rather than twinned, because unlike the grant itself there is
  -- nothing co-op-shaped about it, and two copies of a *published event's*
  -- payload is two ways for one contract to drift. Its header carries the
  -- reasoning for emitting an engine name at all.
  Mediated.announceCaught(self, game, mon, destination, isNew, self.caughtBall)
end

-- The species record's display name, falling back to the id.
function M.caughtLabel(game, mon)
  if Gen.generation(game) == 3 and type(mon) == "table" then
    return Gen3.speciesName(tonumber(mon.species or mon.speciesId)) or "POKeMON"
  end
  local data = game and game.data
  local def = type(data) == "table" and type(data.pokemon) == "table"
    and data.pokemon[mon.species] or nil
  local name = def and def.name
  if type(name) ~= "string" or name == "" then name = mon.species end
  if type(name) ~= "string" or name == "" then return "POKeMON" end
  return name
end

-- ------- the nickname the catcher is owed
--
-- MediatedBattle:oweNickname / askOwedNickname's twin, for the same reason
-- grantCatch is one: this file owns the coop_wild path outright.
--
-- Recorded on the grant and asked once the message queue has run dry, which
-- on this screen is the tick that would otherwise call `finish` and pop the
-- battle (see `update`'s "messages" branch). That gap is deliberate: the
-- grant happens while the catch line and the line saying where the monster went
-- are still queued, and a grid pushed then would have the player naming a
-- catch nobody had told them about.
function M:oweNickname(mon, label)
  if type(mon) ~= "table" then return false end
  self.owedNickname = { mon = mon, label = label }
  return true
end

-- Returns true when it took the frame, which is what holds `finish` off for
-- as long as the prompt is up. Cleared before the push, not after the answer:
-- a prompt that could not open is not owed a second try, and the fight has to
-- end either way.
function M:askOwedNickname()
  local owed = self.owedNickname
  if not owed then return false end
  self.owedNickname = nil
  local ui = self.ui
  if not (ui and type(ui.askNickname) == "function" and self.game) then
    return false
  end
  local ok = pcall(function()
    ui:askNickname(self.game, owed.mon, owed.label)
  end)
  return ok
end

-- ------- one turn's intent

-- A co-op action, as a mediated choice.
--
-- The three indices go from this screen's 1-based numbering to the wire's
-- zero-based one, and `target` changes meaning as well as base: a co-op action
-- names a slot 1..4 on this screen and a choice names a *field* slot. An
-- unmapped target is sent as no target at all rather than as a guess -- the
-- referee then aims at the first living foe, which is what a 1v1 does and is the
-- only honest answer for a slot the roster never described.
--
-- `move` is an index into the live move list for this seat. The referee emits
-- a `moves` event after Transform or Mimic; until then the uploaded party
-- list is the one that counts.
function M:sendMediatedChoice(action)
  if not (self.mediated and self.battleId) then return false end
  if self.awaitingReconnect then return false end
  action = action or {}
  local kind = action.kind or "move"
  -- A solo double says which of its seats a choice is for: `seat`, the field
  -- slot, which src/SoloBattle.lua's transport turns into the seat's referee
  -- id (contract C3). Read off the action rather than off `mine`: a partner
  -- cancel names the seat behind the cursor, and a replacement the seat at
  -- the head of its queue. Co-op has one seat and sends no such field.
  local seatAt = self.ownSlots and (action.slot or self.mine) or nil
  local fields
  if kind == "switch" or kind == CoopSim.REPLACE then
    fields = { action = "switch", slot = (action.index or 1) - 1 }
  elseif kind == "item" then
    -- `action.slot` is the co-op *field* seat (who is choosing). Party target
    -- for heals/vitamins is optional `partySlot` (0-based wire) or omitted so
    -- the referee applies to the active mon.
    fields = { action = "item", item = action.item, move = action.move }
    if action.partySlot ~= nil then fields.slot = action.partySlot end
    -- A medicine for a teammate (PROTOCOL 38): `target` is their field slot,
    -- and `slot` then counts in the party they uploaded.
    if action.ally ~= nil then fields.target = self:medFieldOf(action.ally) end
    -- Gen 3's Repeat Ball reads the thrower's dex (commitMediatedItem).
    if action.dexCaught ~= nil then fields.dexCaught = action.dexCaught end
  elseif kind == "run" then
    fields = { action = "run" }
  elseif kind == "cancel" then
    -- A solo double's partner cancel (`cancelPartner`): the referee's own,
    -- which unfiles the seat's choice and frees whatever it had claimed.
    fields = { action = "cancel" }
  else
    local moveIndex = math.floor(tonumber(action.move) or 1)
    -- Same gate as the move menu: a 0-PP index is refused here so a call
    -- site that skipped the menu cannot put a choice on the wire the hub
    -- will silently drop. (A solo double's held command is checked against
    -- the list of the seat it is for.)
    local pick, hasPP
    if seatAt then
      pick, hasPP = self:liveMovesAt(seatAt)[moveIndex], self:hasLivePPAt(seatAt)
    else
      pick, hasPP = self:liveMoves()[moveIndex], self:hasLivePP()
    end
    if pick and hasPP and (tonumber(pick.pp) or 0) <= 0 and not action.locked
       and not action.struggle then
      -- Same sentence and phase as updateMove. A call site that skipped the
      -- menu (target-picker commit) must still show why the choice did not
      -- go -- otherwise commit returns the seat to choose with a blank box.
      self:say(self:noPpLine())
      self.phase = "messages"
      self.after = "move"
      return false
    end
    fields = { action = "fight", move = (action.move or 1) - 1,
               target = self:medFieldOf(action.target) }
    -- Red's MIMIC pick (`updateMimic`), 0-based into the target's moves.
    if tonumber(action.mimic) then fields.mimic = math.floor(action.mimic) - 1 end
    -- Gold's BATON PASS successor (`asksPass`), the seat's 1-based party
    -- position on the wire 0-based -- the save position its sheet's `slot`
    -- stamps, which the referee matches (as a switch's `slot` is sent).
    if tonumber(action.pass) then fields.pass = math.floor(action.pass) - 1 end
  end
  if seatAt then
    fields.seat = self:medFieldOf(seatAt)
    -- What src/SoloBattle.lua's transport names when the referee turns this
    -- choice down (the cart's line, read by `refuseOwn`); cleared first, so a
    -- choice that never reached it (one Wire would not send) reads no stale one.
    if type(self.transport) == "table" then self.transport.refusal = nil end
  end
  -- Checked in this boot's generation, which is the hub's (the hello refuses
  -- a mismatch): only Gen 3 reads `pass` / `dexCaught`.
  return Mediated.submitChoice(self.transport, self.battleId, fields,
    Gen.generation(self.game))
end

-- The hub link came back under a mediated co-op fight that is still open.
-- Same message MediatedBattle sends for 1v1: both hubs already honour it.
function M:onTransportReady()
  if self.result or not self.mediated then return false end
  if not (self.transport and self.battleId) then return false end
  -- Pending evolutions and movesets go before BATTLE_RECONNECT so the
  -- referee's reconnect() cannot resolve a pending turn on the old sheet.
  local function pendingLeft()
    return (type(self.pendingEvolve3) == "table" and next(self.pendingEvolve3) ~= nil)
      or (type(self.pendingMoveset3) == "table" and next(self.pendingMoveset3) ~= nil)
  end
  local flushed = false
  if pendingLeft() then
    local a = Mediated.flushEvolves3(self, self.transport, self.battleId)
    local b = Mediated.flushMovesets3(self, self.transport, self.battleId)
    flushed = a or b
    if pendingLeft() then return false end
  end
  local resumed = false
  if not self.reconnectSent then
    self.reconnectSent = true
    self.awaitingReconnect = false
    self.transport:send(Wire.BATTLE_RECONNECT, { battle = self.battleId })
    resumed = true
  end
  return resumed or flushed
end

function M:notifyReconnect()
  return self:onTransportReady()
end

function M:onTransportLost()
  if self.result or not self.mediated then return end
  if self.awaitingReconnect then return end
  self.awaitingReconnect = true
  self.reconnectSent = false
  -- The `chose` or the pong may be lost with the link, so neither is waited for.
  self.choiceAck = nil
  self:say("Connection lost.\nWaiting to reconnect...")
end

-- ------- drawing
--
-- Four monsters in 160x144, which the classic layout was never asked to hold.
-- Foes across the top, allies across the middle, and the message box in its
-- usual place at the bottom -- the two rows overlap by a few pixels, which the
-- transparent margins on a Gen 1 pic absorb.
--
-- Every glyph, box and HP bar is the engine's own (Font, HudTiles), so a
-- palette mod or an asset mod still owns the look of a co-op battle exactly as
-- it owns a wild one.

-- The field, in the 160x144 the classic layout was never asked to hold four
-- monsters in.
--
-- Foes across the top, allies across the middle, message box in its usual
-- place at the bottom. The two rows overlap by a few pixels, which the
-- transparent margins on a Gen 1 pic absorb -- and each pair is pushed to the
-- outside edges so the two monsters on a side read as two rather than as one
-- wide smear.
--
-- What the message box says right now -- one decision, drawn by drawMessage
-- and testable without a graphics device (which is why it is its own method:
-- the first version of its regression test mirrored this logic inside the
-- test and proved nothing).
--
-- An empty box is what a player stares at while three other people take their
-- turns, and it is indistinguishable from a battle that has hung -- so the box
-- says which of the two it is whenever there is no line to show. But the
-- fallback lines belong to a *finished* queue, never to the gap between two
-- lines of one that is still playing: dismissing a line leaves `shown` empty
-- for one tick before the next is popped, and a fallback drawn into that gap
-- flashed for a single frame between every pair of battle lines -- most
-- visibly the "X is choosing... (n)" countdown while a replacement pause
-- overlapped a batch, reported as "the battle kinda flickers during a moment
-- of waiting". Mid-batch, an empty frame is the original's own page gap.
function M:boxText()
  local text = self.shown
  if self.phase == "messages" then
    return text or ""
  end
  if text ~= nil and text ~= "" then return text end
  -- A solo double waits on nobody but its own referee, which answers on the
  -- next frame: a "waiting for the others" line would be a flash of a wait
  -- that does not exist (the 1v1 solo screen shows none either).
  if self.soloDouble and self.phase == "wait" then return "" end
  if self:spectating() then
    return "No POKeMON left!\nWatching..."
  end
  local waiting = self:waitLine()
  if waiting then return waiting end
  if self:waitingOn() then
    return "Waiting for the\nothers..."
  end
  return ""
end

function M:drawMessage()
  local Font = engine.Font
  Font.drawBox(0, 12, 20, 6)
  love.graphics.setColor(0, 0, 0, 1)
  local text = self:boxText()
  local y = 112
  -- Cap at BOX_ROWS: say() pages longer copy, and a wait line is authored to
  -- two rows. Drawing more would paint into the border. Wrap (don't just
  -- clip) so "It's not very effective" does not run through the edge.
  local row = 0
  for _, line in ipairs(wrapBoxLines(text, BOX_COLS)) do
    Font.draw(line, 8, y)
    y = y + 16
    row = row + 1
    if row >= BOX_ROWS then break end
  end
end

-- A vertical list in the message box, cursor on `index`.
--
-- One name per row at full box width -- the old 2x2 clipped at nine glyphs and
-- put SWITCH / ITEM party picks side by side (PIKACHU | PIDGEY), which both
-- overflowed and read as a wrong choice set. Scrolls when the list is longer
-- than the visible rows.
--
-- Rows are Gen 1's own 8px tile grid (104/112/120/128). The 10px spacing that
-- shipped with the vertical rewrite put a fourth line at y=138, past the
-- bottom border at 136 -- tops of glyphs bleeding through the box edge.
function M:drawList(rows, index, title)
  local Font = engine.Font
  Font.drawBox(0, 12, 20, 6)
  love.graphics.setColor(0, 0, 0, 1)
  index = index or 1
  local line = 8
  local top = title and 112 or 104
  local visible = title and 3 or 4
  if title then Font.draw(ClassicBattle.glyphPrefix(tostring(title), BOX_COLS), 8, 104) end
  local first = 1
  if index > visible then first = index - visible + 1 end
  local shown = math.min(#rows, visible)
  for i = 0, shown - 1 do
    local row = rows[first + i]
    if row then
      Font.draw(ClassicBattle.glyphPrefix(tostring(row), BOX_COLS - 2), 16, top + i * line)
    end
  end
  if #rows > 0 then
    local cursor = index - first
    if cursor < 0 then cursor = 0 end
    if cursor >= visible then cursor = visible - 1 end
    Font.drawCode(0xED, 8, top + cursor * line)
  end
end

-- Target picker: same vertical list, titled. Kept as its own call so "Attack
-- who?" stays a distinct question from SWITCH / ITEM.
function M:drawColumn(rows, index, title)
  return self:drawList(rows, index, title)
end

-- Classic battle menu: full-width FIGHT / PKMN / ITEM / RUN. SWITCH shows
-- as the engine's two-tile PKMN mark so it does not overlap FIGHT.
function M:drawCommand()
  local Font = engine.Font
  Font.drawBox(M.CMD_BOX_TX, 12, M.CMD_BOX_TW, 6)
  love.graphics.setColor(0, 0, 0, 1)
  for i, command in ipairs(M.COMMANDS) do
    local row = math.floor((i - 1) / 2)
    local col = (i - 1) % 2
    local x = col == 0 and M.CMD_COL0_X or M.CMD_COL1_X
    local y = 112 + row * 16
    if command == "SWITCH" then
      Font.drawCode(0xE1, x, y)
      Font.drawCode(0xE2, x + 8, y)
    else
      Font.draw(command, x, y)
    end
  end
  local i = self.commandIndex or 1
  local row = math.floor((i - 1) / 2)
  local col = (i - 1) % 2
  Font.drawCode(0xED, col == 0 and M.CMD_CUR0_X or M.CMD_CUR1_X, 112 + row * 16)
end

-- The post-faint picker. Titled, because it is not the same question as the
-- SWITCH command even though it shows the same list: this one has to be
-- answered.
function M:drawReplace()
  local bench = self:benchOf(self.sim:slot(self.mine))
  if #bench == 0 then return self:drawText("No one left!") end
  local rows = {}
  for _, entry in ipairs(bench) do
    local def = (self.game.data.pokemon or {})[entry.mon.species]
    rows[#rows + 1] = (entry.mon.nickname or (def and def.name) or entry.mon.species)
  end
  self:drawList(rows, self.switchIndex or 1, "Who's next?")
end

-- Opaque 160×144 party screen for SWITCH / send-out / item target.
-- Same row order as the input handlers. Returns false so an empty bench
-- still uses the "no one else" box over the field.
function M:drawClassicPartyPicker()
  local Font = engine and engine.Font
  local HudTiles = engine and engine.HudTiles
  if not Font then return false end
  local source
  if self.replacing then
    local seat = self.sim and self.sim:slot(self.mine)
    source = seat and self:benchOf(seat) or {}
  elseif self.phase == "switch" then
    local mine = self:mySlot()
    source = mine and self:benchOf(mine) or {}
  elseif self.phase == "item_party" then
    source = {}
    for _, row in ipairs(self:itemPartyRows()) do
      local battler = fieldBattler(self, row.slot, row.index)
      source[#source + 1] = {
        mon = row.mon,
        label = row.who and (row.who .. ": " .. row.label) or row.label,
        shownHp = battler and displayHP(battler) or nil,
      }
    end
  else
    return false
  end
  local rows = {}
  for _, entry in ipairs(source) do
    local row = classicPickerRow(self, entry.mon, entry.label, entry.shownHp)
    if row then rows[#rows + 1] = row end
  end
  if #rows == 0 then return false end
  local counter = 0
  if love and love.timer and love.timer.getTime then
    local ok, t = pcall(love.timer.getTime)
    if ok and type(t) == "number" then counter = math.floor(t * 60) end
  end
  return ClassicBattle.drawPartyPicker(Font, HudTiles, {
    rows = rows,
    cursor = self.switchIndex or 1,
    game = self.game,
    modules = engine and {
      PokemonIcon = engine.PokemonIcon,
      PartyMenu = engine.PartyMenu,
    } or {},
    counter = counter,
  })
end

function M:drawSwitch()
  local bench = self:benchOf(self:mySlot())
  if #bench == 0 then
    return self:drawText("There's no one\nelse to send out!")
  end
  local rows = {}
  for _, entry in ipairs(bench) do
    local def = (self.game.data.pokemon or {})[entry.mon.species]
    rows[#rows + 1] = (entry.mon.nickname or (def and def.name) or entry.mon.species)
  end
  self:drawList(rows, self.switchIndex or 1)
end

function M:drawItem()
  local items = self:usableItems()
  if #items == 0 then
    return self:drawText("You have nothing\nto use.")
  end
  local rows = {}
  for _, entry in ipairs(items) do rows[#rows + 1] = entry.name end
  self:drawList(rows, self.itemIndex or 1)
end

function M:drawItemParty()
  local rows = {}
  for _, row in ipairs(self:itemPartyRows()) do
    rows[#rows + 1] = (row.who and (row.who .. ": ") or "") .. row.label
      .. (row.fainted and " *" or "")
  end
  self:drawList(rows, self.switchIndex or 1)
end

function M:drawItemMove()
  local mon = self:itemMoveMon()
  local moves = (mon and mon.moves) or {}
  local rows = {}
  for _, move in ipairs(moves) do
    rows[#rows + 1] = self:moveLabel(move.id) or "-"
  end
  self:drawList(rows, self.moveIndex or 1)
end

function M:drawText(text)
  local Font = engine.Font
  Font.drawBox(0, 12, 20, 6)
  love.graphics.setColor(0, 0, 0, 1)
  local y = 112
  local row = 0
  for _, line in ipairs(wrapBoxLines(text, BOX_COLS)) do
    Font.draw(line, 8, y)
    y = y + 16
    row = row + 1
    if row >= BOX_ROWS then break end
  end
end

-- A move name that must share the bottom strip with TYPE/PP.
--
-- Fits at native size when it can; otherwise scales on X only so a twelve-
-- glyph classic name (QUICK ATTACK) still reads inside the ten-tile pane
-- instead of painting through the TYPE column. Y stays 1:1 so row spacing
-- matches the cursor.
local function drawMoveName(Font, text, x, y, maxW)
  drawFittedText(Font, text, x, y, maxW)
end

function M:drawMoves()
  local Font = engine.Font
  local TypeChart = engine.TypeChart
  -- One bottom strip: moves on the left, TYPE/PP on the right. The classic
  -- MoveSelectionMenu's TYPE box at tile row 8 sits on top of the ally pair
  -- (y≈58) in a 2-on-2 layout and painted TYPE/NORMAL through the sprites.
  Font.drawBox(0, 12, 13, 6)
  Font.drawBox(12, 12, 8, 6)
  if Font.BORDER then
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.rectangle("fill", 96, 96, 8, 8)
    Font.drawCode(Font.BORDER.h, 96, 96)
  end
  love.graphics.setColor(0, 0, 0, 1)
  local moves = self:liveMoves()
  -- Nothing left anywhere: say what is actually going to happen rather than
  -- listing four moves that cannot be used. The turn still resolves -- the sim
  -- substitutes STRUGGLE whatever was chosen -- so this is the menu telling
  -- the truth about it.
  if not self:hasLivePP() then
    Font.draw("No moves left!", 16, 112)
    Font.draw("STRUGGLE", 16, 128)
    Font.drawCode(0xED, 8, 128)
    return
  end
  local index = self.moveIndex or 1
  local nameX, nameW = M.MOVE_NAME_X, M.MOVE_NAME_MAX_W
  -- Clip to the move pane so a scale quirk cannot still ink the TYPE column.
  local scx, scy, scw, sch
  local clipped = love.graphics.getScissor ~= nil
  if clipped then
    scx, scy, scw, sch = love.graphics.getScissor()
    love.graphics.setScissor(8, 104, 88, 32)
  end
  for i, moveInst in ipairs(moves) do
    local label = self:moveLabel(moveInst.id) or "-"
    drawMoveName(Font, label, nameX, M.MOVE_NAME_Y(i), nameW)
  end
  if clipped then
    if scx then love.graphics.setScissor(scx, scy, scw, sch)
    else love.graphics.setScissor() end
  end
  if #moves > 0 then
    Font.drawCode(0xED, 8, M.MOVE_NAME_Y(index))
  end
  local pick = moves[index]
  if pick then
    local def = (self.game.data.moves or {})[pick.id]
    if def then
      Font.draw("TYPE/", 104, M.MOVE_TYPE_LABEL_Y)
      local typeName = ""
      if def.type then
        if TypeChart and TypeChart.displayName then
          typeName = TypeChart.displayName(def.type) or tostring(def.type)
        else
          typeName = tostring(def.type)
        end
      end
      Font.draw(tostring(typeName):sub(1, 6), 104, M.MOVE_TYPE_NAME_Y)
      -- GetMaxPP: a fifth of the base per PP Up, capped at 7 (Mediated.maxPpOf).
      local maxPP = Mediated.maxPpOf(def.pp or 0, pick.ppUps) or (def.pp or 0)
      Font.draw(("%2d/%2d"):format(pick.pp or 0, maxPP), 104, M.MOVE_PP_Y)
    else
      Font.draw(("PP %2d"):format(pick.pp or 0), 104, M.MOVE_PP_Y)
    end
  end
end

-- "Attack who?", as a list of who.
--
-- It used to show one name at a time, under the question, with the cursor
-- nailed to it -- so the choice was invisible: nothing on screen said there was
-- a second foe. Then both, side by side through `drawList`, which showed the
-- choice but at nine glyphs a column: two foes of the same species read as one
-- truncated name printed twice.
--
-- So it is a column now (`drawColumn`), one name per row, at the full width the
-- box has. The two things being told apart are the names, and this is the
-- layout that lets them be.
function M:drawTarget()
  local targets = self:targetChoices()
  local rows = {}
  for _, entry in ipairs(targets) do
    rows[#rows + 1] = (entry.battler and entry.battler.name) or "?"
  end
  self:drawColumn(rows, self.targetIndex or 1, "Attack who?")
  -- Focus arrow lives on the side strip only; a second cursor on the stage
  -- pic duplicated it once the strip shipped.
end

-- Drawn behind a guard, and this is not belt-and-braces.
--
-- StateStack calls draw() directly, so an error here is not a missing frame --
-- it is the game stopping, for four people, mid-battle. The mod's own rule is
-- that a broken renderer costs a display and never the game, and a co-op
-- battle is the one screen in this mod that draws enough moving parts to earn
-- the guard. Warned once, then quietly, so a failure that repeats every frame
-- does not become the log.
function M:draw()
  local ok, err = pcall(self.drawSafe, self)
  if not ok and not self.drawFailed then
    self.drawFailed = true
    mod.log:error("the 2-on-2 screen failed to draw (%s); the battle is still "
      .. "running and can be finished blind, but report this", tostring(err))
  end
  -- Last, and outside the arena's own failure: the veil is the thing that says
  -- the battle is arriving, and a screen that could not paint its field is
  -- exactly the one that should not be revealed by a hard cut either.
  if self.entryFrame then pcall(self.drawEntry, self) end
end

-- The entry veil, painted over the finished frame.
--
-- Handed to the renderer as a whole-surface veil rather than filled into the
-- 160x144 UI canvas, which is how the engine's own palette-register effects
-- reach the screen (`Renderer.screenVeil`, set by the battle transition's
-- flash and by the fade in from white after a battle). Two reasons it has to
-- be that one: the arena is a widescreen canvas whose size is not 160x144
-- (`uiSize`), and at any zoom above 1x a veil painted into the letterbox
-- leaves the surrounding window untouched -- which reads as the fade happening
-- inside a window rather than to the screen.
--
-- The field is re-declared by its drawer every frame (the renderer clears it
-- at the top of each one), so a popped screen can never leave a sticky veil
-- behind -- which is also why this is a per-frame write and not a flag.
--
-- No renderer -- a headless run, a build drawing straight to the display --
-- falls back to a rectangle over this screen's own canvas, exactly as the
-- engine's transitions do.
function M:drawEntry()
  local a = M.entryAlpha(self.entryFrame or 0)
  if a <= 0 then return end
  local renderer = self.game and self.game.renderer
  if renderer then
    renderer.screenVeil = { 0, a }
    return
  end
  if not love then return end
  local w, h = 160, 144
  local okSize, uw, uh = pcall(self.uiSize, self)
  if okSize and type(uw) == "number" and type(uh) == "number" then
    w, h = uw, uh
  end
  love.graphics.setColor(0, 0, 0, a)
  love.graphics.rectangle("fill", 0, 0, w, h)
  love.graphics.setColor(1, 1, 1, 1)
end

-- ------- how the arena reaches the screen, per generation
--
-- Twin of `MediatedBattle:drawWidescreen`, and that function's header carries
-- the full note. In one line: Gen 1 widens the render surface for a state that
-- asks (`uiSize` / `wantsFillScale`), Gold has no such seam and instead lets a
-- state paint the whole window in window units via `drawsWidescreen()` /
-- `drawWidescreen(w, h)` -- the same pair Gold's own battle screen uses. Same
-- theatre, one different delivery function.
-- The boot's generation, resolved once per screen.
--
-- `Gen.generation` allocates a closure for each of the two `pcall`s it makes,
-- and `drawsWidescreen` is asked every frame by `Game2:drawScene` (and again
-- by `drawSafe`). A fight cannot change cart mid-battle, so the answer is
-- memoised on the instance -- `false` is never a valid answer, so a plain
-- `if not` re-resolve is safe and there is no separate "asked yet" flag.
function M:generation()
  local cached = self._generation
  if cached then return cached end
  local ok, gen = pcall(Gen.generation, self.game)
  gen = (ok and tonumber(gen)) or 1
  self._generation = gen
  return gen
end

function M:drawsWidescreen()
  -- Gold and Gen 3 both deliver the arena in window units (Game2:drawScene;
  -- Gen3Ui's render.hud pass); Gen 1 widens the surface instead.
  local generation = self:generation()
  if generation ~= 2 and generation ~= 3 then return false end
  return self:usesBattlefield()
end

function M:drawWidescreen(winW, winH)
  local G = love.graphics
  winW = tonumber(winW) or 0
  winH = tonumber(winH) or 0
  if winW <= 0 or winH <= 0 then return end

  -- **Also called with the arena OFF.** Gold asks an `isOpaque` screen whose
  -- `drawsWidescreen()` said no for its SURROUND (`Game2:drawScene`'s
  -- cleartilemap safety net), then blits the 160x144 page over it. Painting
  -- the arena here put the whole theatre -- mons, plates, band -- around and
  -- under the classic stage. The paper white is what Gold paints for a page
  -- with no surround of its own.
  if not self:usesBattlefield() then
    G.setColor(1, 1, 1, 1)
    G.rectangle("fill", 0, 0, winW, winH)
    return
  end

  G.setColor(0, 0, 0, 1)
  G.rectangle("fill", 0, 0, winW, winH)

  local up = math.min(winH / Battlefield.HEIGHT, winW / Battlefield.WIDTH)
  if not (up > 0) then return end
  local ox = math.floor((winW - Battlefield.WIDTH * up) / 2)
  local oy = math.floor((winH - Battlefield.HEIGHT * up) / 2)

  G.push()
  G.translate(ox, oy)
  G.scale(up, up)
  -- Guarded so the pop always runs: a leaked transform would drag whatever
  -- Game2 blits next off its own grid.
  local ok, err = pcall(self.drawBattlefieldSafe, self)
  G.pop()
  G.setColor(1, 1, 1, 1)
  -- Gen 3: the entry veil over the whole window. `draw` (which paints it on
  -- the other paths) is not called for a state Gen3Ui paints in window space.
  if self.gen3 and self.entryFrame then
    local a = M.entryAlpha(self.entryFrame)
    if a > 0 then
      G.setColor(0, 0, 0, a)
      G.rectangle("fill", 0, 0, winW, winH)
      G.setColor(1, 1, 1, 1)
    end
  end

  if not ok and not self.drawFailed then
    self.drawFailed = true
    mod.log:error("the co-op battle arena failed to draw on this generation "
      .. "(%s); the fight is still running and can be finished blind, but "
      .. "report this", tostring(err))
  end
end

function M:drawSafe()
  local eng = engine
  if not eng then return end
  -- Already painted edge to edge by `drawWidescreen`; see its header.
  if self:drawsWidescreen() then return end
  -- Gen 3 CLASSIC BATTLE UI: the GBA page into the 240x160 canvas.
  if self.gen3 then return self:drawGen3Classic() end
  if self:usesBattlefield() then
    return self:drawBattlefieldSafe()
  end
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.rectangle("fill", 0, 0, 160, 144)
  -- Full-page picker covers the stage; faint/anim lines still use the
  -- field + bottom box so a send-out is not painted over a KO. Same
  -- `boxLive` gate as the band: a queued faint with no page up yet still
  -- owns the screen (`update` has not popped `shown`).
  if not self:boxLive() then
    if self:drawClassicPartyPicker() then
      love.graphics.setColor(1, 1, 1, 1)
      return
    end
  end
  self:drawField()
  -- Trainer is painted inside drawField (under the panels) while the opening
  -- lines run; drawing it here again put the sprite over ally readouts.
  self:drawAnim()
  self:drawMenusClassic()
  love.graphics.setColor(1, 1, 1, 1)
end

-- =====================================================================
-- Gen 3 (FireRed / LeafGreen / Emerald)
-- =====================================================================
--
-- Co-op on a Gen 3 boot is Gold's shape with BattleSim3 as the referee: the
-- hub rolls everything, this screen holds the four seats and replays the
-- event stream (C5), and the Gen 3 arms above dispatch here for what the cart
-- does differently from a Game Boy.  src/MediatedBattle.lua's Gen 3 arm is the
-- 1v1 twin of all of it, and where the two screens have the same question the
-- answer below is that one's, restated for four seats rather than two:
--
--   * the party on the wire is the cart's link codec (packMon3 / unpackMon3,
--     strict), and a seat's battler is built from a C4 sheet's pieces --
--     Sheet3's move rows (id token, name, number, PP, type, MOVE_TARGET_*
--     bits) for FIGHT, the 64x64 pics through Battlefield's Gen 3 section;
--   * doubles targeting is the cart's: a SELECTED move aims at either foe or
--     the partner, a spread / self / field move is never asked about
--     (`needsTarget3`);
--   * the seven new kinds (ability, weather, held, form, sub, ball, obey) and
--     `stat`'s `delta` are read here (`medRows3`), the `anim` target decides
--     where the particles land;
--   * a knockout is priced whole on this client's session party by Exp3
--     (Cmd_getexp: the living participants' split, the Exp. Share holders'
--     half, Lucky Egg / trainer / traded), a level's moves come off the cart's
--     learnset, a fifth move waits for the after-battle prompt
--     (Coop:offerForgets -> LearnMove.open), an evolution plays mid-fight
--     through EvolveFx's Gen 3 arm;
--   * a catch lands in the session party or the PC the cart's way;
--   * sound is the cart's (Gen3.audio: SE_*, cries, the battle / victory
--     themes battle_bridge.lua would pick);
--   * the arena paints in window space from `drawWidescreen` (Gen3Ui's
--     render.hud pass), and CLASSIC BATTLE UI is ClassicBattle.drawGen3's
--     240x160 page with the side rails for the other seats.

local floor = math.floor

-- pret include/constants/battle.h MOVE_TARGET_*: the bits that mean "this
-- move is never aimed" -- DEPENDS (Counter), RANDOM (Thrash), BOTH (Surf's
-- foes), USER (Swords Dance), FOES_AND_ALLY (Earthquake), OPPONENTS_FIELD
-- (Spikes).  SELECTED (0) and USER_OR_SELECTED (2) are the aimed ones.
local UNAIMED_TARGET_BITS = { 1, 4, 8, 16, 32, 64 }

local function hasBit(value, bit)
  return floor((tonumber(value) or 0) / bit) % 2 == 1
end

-- ------- the wire

function M.packParty3(Protocol, party)
  if type(Protocol.packMon3) ~= "function" then return nil end
  local out = {}
  for _, mon in ipairs(party or {}) do
    local okEgg = type(mon) == "table" and not mon.isEgg
    if okEgg then
      local ok, packed = pcall(Protocol.packMon3, mon)
      if ok and type(packed) == "table" and not packed.isEgg then
        packed.mmo = PeerMon.describe(nil, mon)
        out[#out + 1] = packed
      end
    end
    if #out >= Config.COOP_TEAM_MAX then break end
  end
  if #out == 0 then return nil end
  return out
end

function M.unpackParty3(Protocol, game, packed)
  if type(Protocol.unpackMon3) ~= "function" then return nil end
  local out = {}
  for _, entry in ipairs(packed or {}) do
    local mon = PeerMon.unpack3(Protocol, game, entry)
    if not mon then return nil end
    out[#out + 1] = mon
  end
  if #out == 0 then return nil end
  return out
end

-- ------- a spar is a link battle

-- One party monster, copied: plain data all the way down (a session mon is
-- what the save serialises), bounded against anything that is not.
local function copyData3(value, depth)
  if type(value) ~= "table" or depth > 8 then return value end
  local out = {}
  for k, v in pairs(value) do out[k] = copyData3(v, depth + 1) end
  return out
end

-- CoopBattle.new's opts for a fight between players, with this player's own
-- seat fighting copies of its party (see the note in M.new) -- the session's
-- monsters on Gen 3, the save's on Red and Gold, both plain data.
-- Everything else in the opts -- the other seats, which are already copies
-- unpacked off the wire -- is handed on as it was.  The copies keep the
-- party's order, so every party-addressed field on the wire (`mon`, a sheet's
-- `slot`) still names the same position.
function M.sparOpts(opts)
  local slots = type(opts) == "table" and opts.slots or nil
  local mine = type(opts) == "table" and (opts.mine or 1) or nil
  local own = type(slots) == "table" and slots[mine] or nil
  if type(own) ~= "table" or type(own.party) ~= "table" then return opts end
  local out = {}
  for k, v in pairs(opts) do out[k] = v end
  local seats = {}
  for i, slot in ipairs(slots) do seats[i] = slot end
  local seat = {}
  for k, v in pairs(own) do seat[k] = v end
  local party = {}
  for i, mon in ipairs(own.party) do party[i] = copyData3(mon, 0) end
  seat.party = party
  seats[mine] = seat
  out.slots = seats
  return out
end
-- The Gen 3 name it was born under (tests/gen3_coop.lua).
M.sparOpts3 = M.sparOpts

-- ------- a seat

-- A Gen 3 battler, in the fields every draw / menu path above reads.  `mon` is
-- the party mon itself (the live session mon for this player's own seat), so
-- the referee's HP and status land on the save exactly as a Gen 1 battler's
-- do; `curMoves` are the rows FIGHT lists (and the PP the `moves` events keep
-- current).
function M.gen3Battler(mon, facePlayer)
  if type(mon) ~= "table" then return nil end
  local species = tonumber(mon.species or mon.speciesId)
  local info = species and Gen3.speciesInfo(species) or nil
  local maxHp = tonumber(mon.maxHp) or tonumber(type(mon.stats) == "table" and mon.stats.hp)
    or tonumber(mon.hp) or 1
  if mon.maxHp == nil then mon.maxHp = maxHp end
  local name = Sheet3.displayName(mon, species)
  local sprite
  local ok, pic = pcall(facePlayer and Battlefield.gen3Back or Battlefield.gen3Front, mon)
  if ok then sprite = pic end
  return {
    mon = mon,
    def = { name = species and Gen3.speciesName(species) or name,
            types = type(info) == "table" and info.types or {} },
    name = name,
    isPlayer = facePlayer,
    stages = {},
    shownHP = mon.hp,
    curStats = {
      hp = maxHp, attack = mon.attack, defense = mon.defense, speed = mon.speed,
      spAtk = mon.spAtk, spDef = mon.spDef,
    },
    curTypes = type(info) == "table" and info.types or {},
    curMoves = Sheet3.moves(mon),
    sprite = sprite,
    gen3 = true,
  }
end

-- The opts Gen.playBattleMusic / playVictoryMusic read on Gen 3: the mode,
-- and the trainer as the cart's numbered row.
function M:gen3MusicOpts()
  return { kind = self:musicKind(), mode = self.mode, trainer = self.trainer }
end

-- The battle theme on Gen 3: the song a solo double was handed (`song3`,
-- newSoloDouble's `song` -- the engine's own `opts.song`, a Frontier hall's
-- or the Space Center's, the way battle_bridge.lua resolve_battle_song takes
-- an explicit song first), else the one Gen.playBattleMusic resolves from the
-- mode and the trainer.  A song the cart cannot play is said once and the
-- ordinary theme plays instead.  MediatedBattle:playBattleTheme3's twin.
function M:playBattleTheme3()
  if not self.game then return false end
  if self.song3 ~= nil then
    if Gen3.audio.playSong(self.song3) then return true end
    if not self.songWarned3 then
      self.songWarned3 = true
      mod.log:warn("this fight's own theme (%s) could not be played, so it takes the "
        .. "ordinary battle music; re-import the ROM from the title screen if the "
        .. "music is missing everywhere", tostring(self.song3))
    end
  end
  return Gen.playBattleMusic(self.game, self:gen3MusicOpts()) ~= nil
end

-- ------- the bag

function M:usableItems3()
  local out = {}
  local sheet = self.mediated and type(self.bagSheet) == "table" and self.bagSheet or nil
  local function add(num, count)
    local effect = num and Sheet3.itemEffect(num)
    if not effect or (count or 0) <= 0 then return end
    local have = Gen3.bag.count(num)
    local n = effect.noConsume and ((have >= 1 or count >= 1) and 1 or 0)
      or math.min(count, have)
    if n > 0 then
      out[#out + 1] = {
        id = num, name = Gen3.itemName(num) or ("ITEM " .. num), count = n,
        effect = effect,
      }
    end
  end
  if sheet then
    for id, count in pairs(sheet) do add(tonumber(id), count) end
  else
    for _, entry in ipairs(Sheet3.bag(self.game)) do add(tonumber(entry.id), entry.count) end
  end
  table.sort(out, function(a, b) return a.id < b.id end)
  -- A solo double's one bag: what the other seat's held command is using is
  -- already out of it (`holdBackItems3`).
  if self.ownSlots then self:holdBackItems3(out) end
  return out
end

-- The referee took our item choice: spend one from the session's pocket and
-- the uploaded sheet (a POKe FLUTE is never spent).
function M:confirmItem3(id)
  self.pendingItem = nil
  self.pendingItemSlot = nil
  local num = tonumber(id)
  local effect = num and Sheet3.itemEffect(num)
  self.itemList = nil
  if effect and effect.noConsume then return true end
  if not (num and Gen3.bag.remove(num, 1)) then return false end
  if self.bagSheet then
    local key = self.bagSheet[num] ~= nil and num or tostring(num)
    if self.bagSheet[key] then
      self.bagSheet[key] = self.bagSheet[key] - 1
      if self.bagSheet[key] <= 0 then self.bagSheet[key] = nil end
    end
  end
  return true
end

-- Whether this copy could keep the wild seat's monster if a ball caught it.
-- The client that walked into the encounter holds it (`wildCatchMon`); a
-- partner keeps what Sheet3.monFromSheet can rebuild -- a species this copy
-- has a row for, matched by National Dex number when two species mods number
-- it differently (Sheet3.localSpecies).  Unknown is not a refusal: with
-- nothing to read, the throw goes ahead as it always has.
M.CANT_KEEP_WILD3 = "Your game doesn't\nknow this POKéMON."

-- The same question on Red and Gold, where the partner's seat is a stand-in
-- (PeerMon) exactly when this copy has no record to rebuild a catch from.
function M:canKeepWild()
  if self.gen3 then return self:canKeepWild3() end
  if type(self.wildCatchMon) == "table" then return true end
  for _, slot in ipairs(self.sim and self.sim.slots or {}) do
    if slot.owner == nil then
      local mon = slot.party and slot.party[1]
      return not (type(mon) == "table" and mon.foreign ~= nil)
    end
  end
  return true
end

function M:canKeepWild3()
  if type(self.wildCatchMon) == "table" then return true end
  local sheet = type(self.wildParty) == "table" and self.wildParty[1] or nil
  if type(sheet) == "table" then return Sheet3.localSpecies(sheet) ~= nil end
  for _, slot in ipairs(self.sim and self.sim.slots or {}) do
    if slot.owner == nil then
      local mon = slot.party and slot.party[1]
      local sp = type(mon) == "table" and tonumber(mon.speciesNum or mon.species or mon.speciesId)
      if sp then
        if mon.speciesNum ~= nil then return Sheet3.localSpecies(mon) ~= nil end
        return Gen3.speciesInfo(sp) ~= nil
      end
      return true
    end
  end
  return true
end

-- The Repeat Ball's question: does this player's dex have the wild seat's
-- species caught already.
function M:wildDexCaught3()
  local mon = self.wildCatchMon
  local sp = type(mon) == "table" and tonumber(mon.species or mon.speciesId) or nil
  if not sp and self.sim then
    for _, slot in ipairs(self.sim.slots or {}) do
      if slot.owner == nil and slot.battler and slot.battler.mon then
        -- A stand-in's species is not the wild one's.
        if slot.battler.mon.foreign then return false end
        sp = tonumber(slot.battler.mon.species)
        break
      end
    end
  end
  local session = Gen3.session()
  local Dex = Gen3.engine("src.core.game3.dex")
  if not (sp and session and type(session.dex) == "table" and Dex
      and type(Dex.isCaught) == "function") then
    return false
  end
  local ok, caught = pcall(Dex.isCaught, session.dex, sp)
  return ok and caught == true
end

-- What an item event looks like.  Gen 1 / Gen 2 name the item on the wire;
-- Gen 3 sends its number, which the Gen 3 catalogue reads by the name the
-- cart prints (balls answer nil, left to the throw chain).
function M:itemVfx(text)
  if self.gen3 then
    local n = tonumber(text)
    local name = n and Gen3.itemName(n) or text
    if type(Vfx.forItem3) == "function" then return Vfx.forItem3(name) end
    return nil
  end
  return Vfx.forItem(text)
end

-- ------- aiming

function M:needsTarget3(moveInst)
  if type(moveInst) ~= "table" then return true end
  -- Aimed by the byte the cart's move menu reads, co-op and solo double alike:
  -- a Ghost's CURSE is aimed at a battler, anyone else's is the user's own
  -- (`moveTargetType3`). The referee lands an aimed Ghost CURSE where it was
  -- aimed and an unaimed one on the battler opposite (gen3-battle-sheet §6).
  local target = self:moveTargetType3(self:mySlot(), moveInst)
  for _, bit in ipairs(UNAIMED_TARGET_BITS) do
    if hasBit(target, bit) then return false end
  end
  -- pret HandleInputChooseMove: the cursor opens only when there is more
  -- than one other battler standing to point it at.
  return #self:targetChoices() > 1
end

-- ------- the event stream's Gen 3 half

local ABILITY_VFX3 = { style = "shine", palette = "NORMAL", delivery = "burst" }
-- How many `exp` shares one foe knockout may carry (six party members).
local EXP_PER_FAINT3 = 6

-- True when `msg` was a Gen 3 kind this took entirely; false leaves it to the
-- shared branches of medRows.
function M:medRows3(msg, rows, index, slot, say)
  local kind = msg.t
  -- An `obey` row -- and a `palace` row, the same way -- owns exactly the next
  -- event: the referee's own sentence for the same outcome, which it always
  -- emits straight behind (Move.lua Bm:_obeyLine; Palace.lua's flavor and
  -- "incapable" lines) -- and nothing after.  Matched on `seq` so a lossy
  -- stream that dropped that sentence cannot swallow the line after it.  Kept
  -- on the row rather than said: it is what the row prints when the player's
  -- text pack has no line for the outcome (`playEvents`, obey3 / palace3).
  local echo = self.echoRow3
  self.echoRow3 = nil
  if kind == "msg" and echo and tonumber(msg.seq) == echo.seq + 1 then
    -- No mark ever reaches the box (`medViewLine`; Gen 3 writes none).
    echo.fallback = self:medViewLine(msg.text)
    return true
  end
  if kind == "palace" then
    -- The Battle Palace's two lines of its own (contract C6, wave 3 R3):
    -- "<MON> appears incapable of using its power!" (pret battle_scripts_1.s
    -- BattleScript_MoveUsedLoafingAround, STRINGID_PKMNINCAPABLEOFPOWER) and
    -- the half-HP flavor line (BattleScript_PalacePrintFlavorText,
    -- gBattlePalaceFlavorTextTable[amount]), in the cart's words when the row
    -- plays (MediatedBattle.palaceText3; `sayPalace3`'s twin).  Neither has a
    -- look on the cart.
    if index then
      local row = { kind = "palace3", slot = index, token = msg.text, amount = msg.amount }
      rows[#rows + 1] = row
      local seq = tonumber(msg.seq)
      if seq then
        row.seq = seq
        self.echoRow3 = row
      end
    end
    return true
  end
  if kind == "obey" then
    -- A player's mon disobeyed -- traded and over its badge cap, or a Mew /
    -- Deoxys whose sheet says `unfateful` (contract K3): one line, the
    -- cart's (MediatedBattle.obeyText3), phrased when its row plays so it
    -- names whoever the screen is showing on that seat by then.  The engine
    -- draws nothing for it; whatever the outcome does next -- the called
    -- move's stream, the nap's `status`, the self-hit's line and `damage` --
    -- arrives as its own events and plays as any other does.
    if index then
      local row = { kind = "obey3", slot = index, token = msg.text }
      rows[#rows + 1] = row
      local seq = tonumber(msg.seq)
      if seq then
        row.seq = seq
        self.echoRow3 = row
      end
    end
    return true
  end
  if kind == "faint" then
    -- A knockout on the other side is the only thing that can owe this client
    -- experience: banked here, spent by the `exp` shares that follow it.
    if index and self:foeSide(index) then
      self.expCredit3 = (self.expCredit3 or 0) + EXP_PER_FAINT3
    end
    return false
  end
  if kind == "exp" then
    -- A link battle pays no experience (the sheet's link rules; the referee
    -- sends none there) -- and one that arrived anyway is not banked.
    -- Either seat of a solo double: a shared team's share names the seat its
    -- monster is out on, or the first seat when it is benched.
    if self:isMine(index) and not Mediated.LINK_MODES[self.mode] then self:bankExp3(msg, index) end
    return true
  end
  if kind == "team" then
    -- Our seat's roster, one token per uploaded sheet (`x` = down): what
    -- `standingInFight3` answers Exp3's `alive` from.  Not consumed -- the
    -- rest of the screen reads the event as it always did.  (A shared team's
    -- roster comes once, on its first seat.)
    if self:isMine(index) and type(msg.team) == "string" then self.myTeam3 = msg.team end
    return false
  end
  if kind == "ability" then
    -- An ability visibly acted (Intimidate, Drizzle, Levitate...): a shine on
    -- the seat, in the stream's order. The referee's `msg` narrates it.
    if index then
      local held = slot and slot.battler
      if held then held.ability = { id = msg.amount, name = msg.text } end
      rows[#rows + 1] = { kind = "vfx", spec = ABILITY_VFX3, slot = index }
    end
    return true
  end
  if kind == "weather" then
    rows[#rows + 1] = { kind = "state3", what = "weather",
                        value = (msg.amount ~= 0) and msg.text or false }
    return true
  end
  if kind == "sub" then
    if index then
      rows[#rows + 1] = { kind = "state3", what = "sub", slot = index, value = msg.amount == 1 }
    end
    return true
  end
  if kind == "form" then
    if index then
      rows[#rows + 1] = { kind = "state3", what = "form", slot = index,
                          form = msg.amount, speciesId = msg.speciesId }
    end
    return true
  end
  if kind == "evolve" then
    -- A party member evolved mid-fight (PROTOCOL 32): applied at receipt like
    -- `held` -- it arrives outside the turn batch (the OT sends it when its
    -- own movie finishes), so queueing it behind the next `turn` would leave
    -- the partner on the old form until then.  Every client updates the
    -- party copy and, if it is standing, the name and pic; no movie on a
    -- viewer who is not its OT.
    if index then
      self:applyEvolveEvent3({ slot = index, mon = msg.mon,
        speciesId = msg.speciesId, speciesNum = msg.speciesNum,
        name = msg.text, level = msg.level, hp = msg.hp, maxHp = msg.maxHp }, slot)
    end
    return true
  end
  if kind == "held" then
    self:applyHeld3(msg, index)
    local look = self:itemVfx(msg.amount and tostring(msg.amount) or nil)
    if look and index then
      rows[#rows + 1] = { kind = "vfx", spec = look, slot = index, from = index }
    end
    return true
  end
  if kind == "ball" then
    -- One throw, as the ball-flow rows the arena and the classic page already
    -- play (TOSS, POOF, HIDEPIC, SHAKE, and POOF + SHOWPIC on a break-out) --
    -- stated by Gen 3's referee in one event.
    if index then
      local ballId = tonumber(msg.text)
      local toss = (ballId == 4 and "TOSS_ANIM") or (ballId == 3 and "GREATTOSS_ANIM")
        or "ULTRATOSS_ANIM"
      local caught = tonumber(msg.amount) == 4
      local shakes = caught and 3 or math.max(0, floor(tonumber(msg.amount) or 0))
      local isPlayer = not self:foeSide(index)
      local function anim(text, amount)
        rows[#rows + 1] = { kind = "anim", anim = text, from = index,
                            amount = amount, attackerIsPlayer = isPlayer }
      end
      anim(toss)
      anim("POOF_ANIM")
      if caught or shakes > 0 then
        anim("HIDEPIC_ANIM")
        anim("SHAKE_ANIM", shakes)
        if not caught then
          anim("POOF_ANIM")
          anim("SHOWPIC_ANIM")
        end
      end
    end
    return true
  end
  return false
end

-- Every held item this client itself put into the fight: its own sheets as
-- uploaded, and the trainer's or the wild POKeMON's when this client is the
-- host that described them from its own cart.  Taken once, at the upload,
-- before any `held` event has moved an item; a screen that never uploaded (a
-- harness) takes it at first use.  MediatedBattle:ownItemSet's twin.
function M:ownItemSet3()
  local set = self.ownItems3
  if set then return set end
  set = {}
  local function add(list)
    if type(list) ~= "table" then return end
    for _, sheet in ipairs(list) do
      local id = type(sheet) == "table" and tonumber(sheet.heldItem) or nil
      if id and id > 0 then set[floor(id)] = true end
    end
  end
  add(self.medMine)
  add(self.medNpcSheets)
  add(self.medWildSheets)
  -- A solo double's second trainer and partner, described by this client.
  add(self.medNpcSheetsB)
  add(self.medPartnerSheets)
  self.ownItems3 = set
  return set
end

-- May this item id enter this player's save?  Nothing, always; otherwise only
-- an item one of this client's own uploads held.  THIEF / COVET / TRICK hand a
-- mon whatever another seat's sheet claimed, and a sheet is a claim -- so an
-- id this client never uploaded is never written home, whoever the referee
-- says it came from.
function M:ownItem3(id)
  id = tonumber(id)
  if not id then return false end
  if id == 0 then return true end
  return self:ownItemSet3()[floor(id)] == true
end

-- A `held` event: what the mon holds now.  Our own seat only (`mon` is the
-- index into the party this client uploaded).
--
-- The fight sheet always follows it.  The save mon follows it only where the
-- cart keeps a battle's item changes -- a trainer or a wild fight, where a
-- berry eaten stays eaten -- and never in a fight between players: the cart
-- reloads both parties after a link battle (pokefirered cable_club.c
-- CB2_ReturnFromCableClubBattle -> LoadPlayerParty; the engine's link/battle.lua
-- does the same), so a spar moves nothing in either save
-- (MediatedBattle.LINK_MODES).  And only as an item this client uploaded
-- itself (`ownItem3`).
function M:applyHeld3(msg, index)
  if not self:isMine(index) then return false end
  local holding = tonumber(msg and msg.holding)
  if not holding or holding < 0 then return false end
  holding = floor(holding)
  -- The seat the event names (co-op's own; either of a solo double's).
  local seat = self.sim and self.sim:slot(index)
  local at = tonumber(msg.mon) and self:medPartySlot(floor(tonumber(msg.mon)) + 1)
    or (seat and seat.active)
  if not at then return false end
  -- Before the sheet below moves: what this client brought is what it
  -- uploaded, not what the referee has since said.
  self:ownItemSet3()
  if self.medMine then
    for _, sheet in ipairs(self.medMine) do
      if tonumber(sheet.slot) == at - 1 then sheet.heldItem = holding end
    end
  end
  if Mediated.LINK_MODES[self.mode] then return false end
  local mon = seat and seat.party and seat.party[at]
  if type(mon) ~= "table" then return false end
  local had = tonumber(mon.heldItem) or tonumber(mon.item) or 0
  if holding ~= had and not self:ownItem3(holding) then
    if not self.heldWarned3 then
      self.heldWarned3 = true
      mod.log:warn("the battle referee handed one of your POKeMON item %d, which "
        .. "nothing you brought to this fight was holding, so it was not added "
        .. "to your save -- report this with the server you were playing on",
        holding)
    end
    return false
  end
  mon.heldItem = holding
  mon.item = holding
  return true
end

-- ------- Gold's held items (docs/plans/gen12-referee-fidelity.md, K2 / K3)
--
-- MediatedBattle's Gen 2 four (ownItemSet2 / ownItem2 / applyHeld2 /
-- noteAmulet2), for the 2-on-2: the same rules, read through this screen's own
-- seats -- `isMine` for whose, `medPartySlot` for which monster.

-- Every held item this client itself put into the fight, by id: its own sheets
-- as uploaded, and the trainer's or the wild POKeMON's when this client is the
-- host that described them.  Taken once, at the upload; a screen that never
-- uploaded (a harness) takes it at first use.  `ownItemSet3`'s Gold twin.
function M:ownItemSet2()
  local set = self.ownItems2
  if set then return set end
  set = {}
  local function add(list)
    if type(list) ~= "table" then return end
    for _, sheet in ipairs(list) do
      local id = type(sheet) == "table" and Wire.id(sheet.heldItem) or nil
      if id then set[id] = true end
    end
  end
  add(self.medMine)
  add(self.medNpcSheets)
  add(self.medWildSheets)
  self.ownItems2 = set
  return set
end

-- May this item enter this player's save on its own say-so?  Only one this
-- client's own uploads held -- the anti-forgery rule `ownItem3` keeps.  An item
-- from a foe the host described is a claim another client wrote; a joiner
-- keeps one only when its own data vouches for that foe holding it
-- (`foeCanHold2` below -- docs/plans/gen12-referee-gaps-fix.md closes the
-- "smaller client notes" gap docs/plans/gen12-referee-fidelity.md §9 left).
function M:ownItem2(id)
  id = Wire.id(id)
  if not id then return false end
  return self:ownItemSet2()[id] == true
end

-- ------- an item from a foe this client did not describe (the joiner's)
--
-- `ownItem2` alone left a joiner with nothing whenever the foe was the
-- host's to describe: a wild POKeMON caught still holding its item, or an
-- item THIEF took off a trainer's monster, was a claim another client wrote,
-- and this client could not tell it from a forgery.  It still cannot tell
-- the *claim* apart -- the anti-forgery rule stands -- but it can check it
-- against its OWN data, which is what this does: a foe-sourced item is kept
-- only when this client's own copy of the game says that foe could be holding
-- it.  A hostile host can then hand a joiner only an item the joiner's own
-- cart would have let that very foe carry -- never an arbitrary one.
--
--   coop_wild  the species' two wild item slots (BaseData item1 / item2, the
--              engine's `data.pokemon[id].items`) -- what pokecrystal
--              LoadEnemyMon `.WildItem` can roll for it.  The species is the
--              foe's as this client knows it (the robbed seat's monster, or
--              the caught monster rebuilt off the outcome's sheet); with none
--              named, any foe on the field.
--   coop_npc   the named trainer's own party rows (src/world/gen2/
--              Trainers.lua, the engine's read of data/trainers/parties.asm's
--              TRAINERTYPE_ITEM column -- MakeTrainerPartyMon's wOTPartyMon
--              items): the party the engine built for the trainer this client
--              resolved itself (`self.trainer`), or its rows looked up by the
--              class and member the record names -- an invite joiner's record
--              is its own data's, looked up by the class and member the
--              field names (src/Coop.lua `trainerRecord2`, its `roster`).  A
--              trainer this client never resolved (a field that names none,
--              a member its data lacks) vouches for nothing, and the item is
--              not kept -- as before.
--
-- Every other mode answers false: a fight between players keeps no item at
-- all (KEEPS_HELD_MODES), and a partner's item is the partner's.

-- The registry ids this client's own trainer record says the trainer's party
-- holds.  Gold only (the require is the Gold engine's, and the loader refuses
-- one across generations).
function M:trainerItems2()
  local trainer = self.trainer
  if type(trainer) ~= "table" or Gen.generation(self.game) ~= 2 then return {} end
  local out = {}
  local function add(id)
    id = Wire.id(id)
    if id and id ~= "NO_ITEM" then out[#out + 1] = id end
  end
  local rows = type(trainer.party) == "table" and trainer.party
    or type(trainer.roster) == "table" and trainer.roster or nil
  if not rows then
    local data = self.game and self.game.data
    local ok, Trainers = pcall(require, "src.world.gen2.Trainers")
    if ok and type(Trainers) == "table" and type(Trainers.classIndex) == "function"
       and type(data) == "table" and type(data.trainers) == "table" then
      local okIndex, byClass = pcall(Trainers.classIndex, data.trainers)
      local entry = okIndex and type(byClass) == "table" and byClass[trainer.class] or nil
      for _, row in ipairs(type(entry) == "table" and entry.trainers or {}) do
        if type(row) == "table" and row.id ~= nil and row.id == trainer.memberId then
          rows = row.party
          break
        end
      end
    end
  end
  for _, row in ipairs(rows or {}) do
    if type(row) == "table" then add(row.item) end
  end
  return out
end

-- The species registry id of the monster standing on one field seat, or nil.
function M:seatSpecies2(index)
  local seat = index ~= nil and self.sim and self.sim:slot(index) or nil
  local mon = seat and seat.battler and seat.battler.mon
  local species = type(mon) == "table" and mon.species or nil
  if type(species) == "string" and species ~= "" then return species end
  return nil
end

-- Every foe species this client knows of on the field: the ownerless seats'
-- standing monsters and parties.
function M:foeSpecies2()
  local out, seen = {}, {}
  local function add(mon)
    local species = type(mon) == "table" and mon.species or nil
    if type(species) == "string" and species ~= "" and not seen[species] then
      seen[species] = true
      out[#out + 1] = species
    end
  end
  for _, seat in ipairs(self.sim and self.sim.slots or {}) do
    if type(seat) == "table" and seat.owner == nil then
      add(seat.battler and seat.battler.mon)
      for _, mon in ipairs(type(seat.party) == "table" and seat.party or {}) do add(mon) end
    end
  end
  return out
end

-- May this item, taken from (or caught on) a foe, enter this player's save on
-- this client's own data's say-so?  `species` names the foe when known.
function M:foeCanHold2(id, species)
  id = Wire.id(id)
  if not id then return false end
  if self.mode == "coop_wild" then
    local data = self.game and self.game.data
    local dex = type(data) == "table" and type(data.pokemon) == "table" and data.pokemon or {}
    local list = species and { species } or self:foeSpecies2()
    for _, key in ipairs(list) do
      local def = dex[key]
      local slots = type(def) == "table" and type(def.items) == "table" and def.items or {}
      if slots[1] == id or slots[2] == id then return true end
    end
    return false
  end
  if self.mode == "coop_npc" then
    for _, item in ipairs(self:trainerItems2()) do
      if item == id then return true end
    end
  end
  return false
end

-- The medMine sheet for one of our party positions (1-based), or nil.
function M:medSheetAt(at)
  if not (at and self.medMine) then return nil end
  for _, sheet in ipairs(self.medMine) do
    if type(sheet) == "table" and tonumber(sheet.slot) == at - 1 then return sheet end
  end
  return nil
end

-- A Gold `held` event (contract K3): `text` the item, `amount` 1 it is still
-- held / 0 it is gone.
--
-- A foe seat's is remembered by its party index, for a catch (`grantCatch`):
-- the wild monster keeps what it still holds at the throw.
--
-- Our own seat's moves the fight sheet always (every K2 field re-read for the
-- item now held -- `noteAmulet2` reads it at the next send-out) and the save
-- mon only where the cart keeps a fight's item changes: KEEPS_HELD_MODES,
-- never coop_pvp (owner decision; the cart reloads a link battle's party).  A
-- partner's seat is the partner's to write, on their own save.  A gained item
-- must be one this client uploaded (`ownItem2`); a lost one needs no proof --
-- except a letter, which neither THIEF nor any item effect can take on the
-- cart, so a referee saying one is gone does not orphan the save's mail.
function M:applyHeld2(msg, index)
  local holding = Mediated.heldAfter2(msg)
  if holding == false then return false end
  local mon = tonumber(msg.mon)
  mon = mon and mon >= 0 and floor(mon) or nil
  -- What a foe seat just lost, for the gain that may follow it: the referee
  -- emits a THIEF as the foe's loss and then the thief's gain, back to back
  -- (BattleSim2 `_thief`).  Consumed by the very next `held` event, whoever
  -- it is for, so a loss can vouch only for the gain it was paired with.
  local lost = self.foeLost2
  self.foeLost2 = nil
  if not self:isMine(index) then
    if index and self:foeSide(index) and mon then
      self.foeHeld2 = self.foeHeld2 or {}
      self.foeHeld2[mon] = holding or false
      if holding == nil then
        self.foeLost2 = { item = Wire.id(msg.text), seat = index }
      end
    end
    return false
  end
  local seat = self.sim and self.sim:slot(index)
  -- The sheet the referee names, or -- only when it names none -- whoever is
  -- out: a `mon` this client never uploaded is a monster it cannot write.
  local at
  if mon then at = self:medPartySlot(mon + 1) else at = seat and seat.active end
  if not at then return false end
  -- Before the sheet below moves: what this client brought is what it
  -- uploaded, not what the referee has since said.
  self:ownItemSet2()
  local sheet = self:medSheetAt(at)
  if sheet then Mediated.setSheetItem2(self.game, sheet, holding) end
  if not Mediated.KEEPS_HELD_MODES[self.mode] then return false end
  local party = seat and seat.party and seat.party[at]
  if type(party) ~= "table" then return false end
  local had = (type(party.item) == "string" and party.item ~= "") and party.item or nil
  if holding == had then return true end
  -- A gained item this client never uploaded is kept only when it is the one
  -- the foe just lost and this client's own data says that foe could hold it
  -- (`foeCanHold2`: a wild species' item slots, the named trainer's rows).
  local fromFoe = holding ~= nil and lost ~= nil and lost.item == holding
    and self:foeCanHold2(holding, self.mode == "coop_wild"
      and self:seatSpecies2(lost.seat) or nil)
  if holding ~= nil and not self:ownItem2(holding) and not fromFoe then
    if not self.heldWarned2 then
      self.heldWarned2 = true
      mod.log:warn("the battle referee handed one of your POKeMON a %s, which "
        .. "nothing you brought to this fight was holding, so it was not added "
        .. "to your save -- report this with the server you were playing on",
        holding)
    end
    return false
  end
  if had and Mediated.isMail2(had) then
    if not self.mailWarned2 then
      self.mailWarned2 = true
      mod.log:warn("the battle referee took a letter (%s) off one of your POKeMON, "
        .. "which no move or item can do, so your save keeps it -- report this "
        .. "with the server you were playing on", had)
    end
    return false
  end
  party.item = holding
  return true
end

-- pokecrystal CheckAmuletCoin, at each of our own send-outs: the monster
-- coming out holding a HELD_AMULET_COIN item doubles a won trainer's prize for
-- the rest of the fight (MediatedBattle:noteAmulet2 states the cart's side).
-- Read off our uploaded sheet as `applyHeld2` keeps it.
function M:noteAmulet2(msg, index)
  if not self:isMine(index) then return false end
  local mon = tonumber(msg and msg.mon)
  local at
  if mon and mon >= 0 then
    at = self:medPartySlot(floor(mon) + 1)
  else
    local seat = self.sim and self.sim:slot(index)
    at = seat and seat.active
  end
  local sheet = self:medSheetAt(at)
  if not (sheet and sheet.heldItem ~= nil) then return false end
  if sheet.holdEffect ~= Mediated.HELD_AMULET_COIN2 then return false end
  self.amuletOut2 = true
  return true
end

-- Whether this player's prize is doubled (Coop.payTrainerPrize / the invite
-- joiner's synthetic finish read it).
function M:amuletCoin2()
  return self.amuletOut2 == true
end

-- A queued Gen 3 state change reaching the head of the queue.
function M:applyState3(row)
  if type(row) ~= "table" then return false end
  if row.what == "weather" then
    self.weatherShown = row.value or nil
    return true
  end
  local slot = row.slot and self.sim and self.sim:slot(row.slot)
  if not slot then return false end
  if row.what == "sub" then
    slot.substitute = row.value == true or nil
  elseif row.what == "form" then
    if row.speciesId ~= nil then
      slot.transformId = self:localSpecies3(row.speciesId, slot.side)
      slot.transformRaw = tonumber(row.speciesId)
    else
      slot.form = tonumber(row.form)
    end
    slot._bfFront, slot._bfFrontSpecies = nil, nil
  elseif row.what == "evolve" then
    return self:applyEvolveEvent3(row, slot)
  end
  return true
end

-- The species this copy draws for a number the referee names.  Species mods
-- number their own slots, so a number past the carts' is its owner's word:
-- the seat it was uploaded for says which local species that is (PeerMon),
-- else this copy's own row, else the stand-in.  `side`: whose seat asks -- a
-- TRANSFORM copies the other side, so when two mods share a number its seats
-- answer first.
function M:localSpecies3(num, side)
  num = tonumber(num)
  if not num then return nil end
  if num <= Config.GEN3_SPECIES_LAST then return num end
  local slots = self.sim and self.sim.slots or {}
  local across = {}
  for _, slot in ipairs(slots) do
    if side and slot.side ~= side then across[#across + 1] = slot end
  end
  local mon = PeerMon.bySpeciesNum(across, num) or PeerMon.bySpeciesNum(slots, num)
  if mon then return tonumber(mon.species) end
  if Gen3.speciesInfo(num) then return num end
  return PeerMon.standIn3() or num
end

-- The referee's `evolve` event on a co-op screen: update the seat's local
-- party copy (the live save mon on our own seat, an unpacked copy on the
-- partner's / foe's) and the battler if that copy is standing.  Idempotent on
-- the OT's own screen, where the local movie already applied the change.
function M:applyEvolveEvent3(row, slot)
  if not (slot and type(slot.party) == "table") then return false end
  local sp = tonumber(row.speciesId) or tonumber(row.speciesNum)
  if not sp then return false end
  self.list3Memo = nil
  local at
  local raw = tonumber(row.mon)
  if raw and raw == raw then
    at = math.floor(raw) + 1
    if self:isMine(row.slot) then at = self:medPartySlot(at) end
  else
    at = slot.active
  end
  local mon = at and slot.party[at]
  if type(mon) ~= "table" then
    at = slot.active
    mon = at and slot.party[at]
  end
  if type(mon) ~= "table" then return false end
  local own = self:isMine(row.slot)
  local pendingPub = raw and raw == raw and type(self.pendingEvolve3) == "table"
    and self.pendingEvolve3[math.floor(raw)] ~= nil
  local localPending = own and (Mediated.localEvolutionPending3(self, mon)
    or pendingPub == true)
  if (not own) or localPending then
    local old = tonumber(mon.species or mon.speciesId)
    if not own then
      -- Another seat's: drawn as this copy can, known by its owner's number.
      local here = self:localSpecies3(sp)
      mon.speciesNum, mon.speciesNational, mon.speciesName = sp, nil, nil
      sp = here
    end
    if old and old ~= sp and type(mon.nickname) == "string" and mon.nickname ~= "" then
      local oldName = Gen3.speciesName(old)
      if oldName and mon.nickname == oldName then
        mon.nickname = Gen3.speciesName(sp) or mon.nickname
      end
    end
    mon.species, mon.speciesId = sp, sp
  end
  if row.level then mon.level = row.level end
  if row.maxHp then
    mon.maxHp = row.maxHp
    if type(mon.stats) == "table" then mon.stats.hp = row.maxHp end
  end
  if row.hp ~= nil then mon.hp = row.hp end
  if slot.battler and slot.battler.mon == mon then
    self:updateEvolvedBattler3(slot, mon, row.name, sp)
    if row.hp ~= nil then
      local pendingNarration = self.shown ~= nil or self.anim ~= nil
        or self.draining ~= nil or self.faintFx ~= nil
        or self.expFilling ~= nil or self.evolving ~= nil
        or self.phase == "messages"
        or (type(self.messages) == "table" and #self.messages > 0)
        or (type(self.medPending) == "table" and #self.medPending > 0)
      if not pendingNarration then slot.battler.shownHP = mon.hp end
    end
  end
  return true
end

-- ------- the award

-- One `exp` share, banked into the knockout it belongs to.
--
-- The referee sends one share per paid participant of a knockout, and a
-- batch here is one knockout: its foe (species and level) and the set of our
-- monsters sent in against it (`sentIn`), which is what Exp3.award divides
-- by.  Consecutive shares for the same foe are the same knockout -- until a
-- party member repeats: one monster is never paid twice for one knockout, so
-- a repeat is the next one.  Two identical foes felled by one Surf used to
-- fold into a single batch here and pay as one knockout.
--
-- The holders-only share (`participants` 0 and no `mon`, docs/plans/
-- gen3-battle-sheet.md §7) is its own knockout with nobody sent in: every
-- monster that fought the foe has fainted, and pret Cmd_getexp still pays the
-- living EXP. SHARE holders -- Exp3.award prices an empty `sentIn` as exactly
-- that.  Read as an ordinary share, it counted the fainted active monster as
-- sent in and paid it.
function M:bankExp3(msg, index)
  if (self.expCredit3 or 0) <= 0 then
    self:warnNoExp("the referee paid experience with no knockout ahead of it, "
      .. "which is not a payout this client can account for")
    return false
  end
  local species = tonumber(msg and msg.speciesId)
  local level = tonumber(msg and msg.level)
  if not (species and level) then
    self:warnNoExp("the referee's exp event named no species or level this "
      .. "build could read")
    return false
  end
  local at = tonumber(msg.mon)
  local holdersOnly = at == nil and tonumber(msg.participants) == 0
  local partyIndex
  if at then
    partyIndex = self:medPartySlot(floor(at) + 1)
    if not partyIndex then
      self:warnNoExp("the referee paid a party member this client never uploaded")
      return false
    end
  elseif not holdersOnly then
    -- No party index: the active of the seat the share was paid on.
    local seat = (index and self.sim and self.sim:slot(index)) or self:mySlot()
    partyIndex = seat and seat.active
  end
  if not (partyIndex or holdersOnly) then return false end
  self.expCredit3 = self.expCredit3 - 1
  species, level = floor(species), math.max(1, floor(level))
  local key = species .. ":" .. level
  local batch = self.expBatch3
  if batch and (holdersOnly or batch.holdersOnly or batch.key ~= key
                or batch.sentIn[partyIndex]) then
    self.expBatches3 = self.expBatches3 or {}
    self.expBatches3[#self.expBatches3 + 1] = batch
    batch = nil
  end
  if not batch then
    batch = { key = key, species = species, level = level, sentIn = {},
              holdersOnly = holdersOnly or nil }
    self.expBatch3 = batch
  end
  if partyIndex then batch.sentIn[partyIndex] = true end
  return true
end

-- Hand every banked knockout to the queue as one `exp3` row each.
function M:flushExp3Batch(rows)
  local list = self.expBatches3 or {}
  if self.expBatch3 then list[#list + 1] = self.expBatch3 end
  self.expBatch3, self.expBatches3 = nil, nil
  for _, batch in ipairs(list) do
    rows[#rows + 1] = { kind = "exp3", slot = self.mine, batch = batch }
  end
  return #list > 0
end

-- The seats across the field from ours.
function M:foeSlots3()
  local mine = self.sim and self.sim:slot(self.mine)
  local out = {}
  for _, slot in ipairs(self.sim and self.sim.slots or {}) do
    if not mine or slot.side ~= mine.side then out[#out + 1] = slot end
  end
  return out
end

function M:gainExp3(row)
  local batch = row and row.batch
  if not batch then return false end
  if not Exp3.available() then
    self:warnNoExp("the engine's Gen 3 experience modules are unavailable")
    return false
  end
  local seat = self.sim and self.sim:slot(self.mine)
  local party = seat and seat.party or Gen3.party()
  if type(party) ~= "table" then
    self:warnNoExp("this client holds no party to pay")
    return false
  end
  -- The monsters standing on our seats, each with the strip it starts from:
  -- the one paid that is out fills its own plate. Co-op has the one seat; a
  -- solo double has two out of the one party, and either may be paid.
  local fielded = {}
  for _, at in ipairs(self.ownSlots or { self.mine }) do
    local own = self.sim and self.sim:slot(at)
    local battler = own and own.battler
    if battler and type(battler.mon) == "table" then
      self:seedExpClock(battler)
      fielded[battler.mon] = {
        battler = battler, slot = at, fromFrac = battler.shownExpFrac,
        fromLevel = battler.shownLevel or battler.mon.level or 1,
      }
    end
  end
  -- The referee names the fallen species by its owner's number; the seat it
  -- was uploaded for says what that is here, or what it is worth when this
  -- copy has no such species (PeerMon).
  local species, foreign = batch.species, nil
  local fallen = PeerMon.bySpeciesNum(self:foeSlots3(), species)
  if fallen then
    foreign = fallen.foreign
    if not foreign then species = tonumber(fallen.species) or species end
  end
  local results, why = Exp3.award({
    species = species, level = batch.level, foreign = foreign,
    isTrainer = EXP_TRAINER_MODES[self.mode] or false,
    sentIn = batch.sentIn, party = party, session = Gen3.session(),
    battle = self,
  }, { alive = self:standingInFight3() })
  if not results then
    self:warnNoExp(why or "the engine refused the award")
    return false
  end
  for _, r in ipairs(results) do
    local mon = r.mon
    local name = Sheet3.displayName(mon, tonumber(mon.species or mon.speciesId))
    self.expPaid = (self.expPaid or 0) + 1
    self:say(Exp3.gainedText(name, r.gained or r.amount, r.boosted))
    local out = fielded[mon]
    local battler = out and out.battler
    if out and self.messages then
      self.messages[#self.messages + 1] = {
        expfill = battler, slot = out.slot, name = name,
        fromFrac = out.fromFrac, fromLevel = out.fromLevel,
      }
    end
    self:levelled3(mon, name, r.levels)
    -- A level raised the maximum (Pokemon.applyStats, inside the engine's
    -- apply) and the current HP by the same step: the plate climbs to it.
    if out and #(r.levels or {}) > 0 then
      local newMax = tonumber(mon.maxHp)
      if newMax then
        battler.curStats = battler.curStats or {}
        battler.curStats.hp = newMax
      end
      local grown = (tonumber(mon.maxHp) or 0) - (tonumber(r.fromMaxHp) or tonumber(mon.maxHp) or 0)
      if grown > 0 and self.messages then
        self.messages[#self.messages + 1] = { drain = battler, slot = out.slot, to = mon.hp }
      end
    end
  end
  return true
end

-- Who is standing in *this* fight, by party index, for Exp3.award's `alive`
-- question (MediatedBattle:standingInFight's twin).  The referee's roster for
-- our seat (`team`, one token per uploaded sheet, `x` = fainted) is the
-- fight's own truth -- restated after every faint and every revive, ahead of
-- the `exp` shares that follow -- where the party's HP is only as current as
-- the last monster this screen watched go down; a sheet the roster does not
-- reach reads that HP.  nil (no sheets at all) leaves Exp3 on the party's HP.
function M:standingInFight3()
  local mine = self.medMine
  if type(mine) ~= "table" or #mine == 0 then return nil end
  local seat = self.sim and self.sim:slot(self.mine)
  local party = seat and seat.party
  local roster = type(self.myTeam3) == "string" and self.myTeam3 or nil
  local byParty = {}
  for i = 1, #mine do
    local at = self:medPartySlot(i)
    if at then
      local up
      if roster and #roster >= i then
        up = roster:sub(i, i) ~= "x"
      else
        local mon = type(party) == "table" and party[at] or nil
        local hp = type(mon) == "table" and tonumber(mon.hp)
          or (type(mine[i]) == "table" and tonumber(mine[i].hp)) or nil
        if hp ~= nil then up = hp > 0 end
      end
      if up ~= nil then byParty[at] = up end
    end
  end
  return function(partyIndex) return byParty[partyIndex] end
end

-- `levelled`, the Gen 3 way: each level's line in the cart's words, the moves
-- the cart's learnset gives at that level, then the evolution check.
function M:levelled3(mon, name, levels)
  if not (type(levels) == "table" and #levels > 0) then return false end
  name = name or Sheet3.displayName(mon, tonumber(mon.species or mon.speciesId))
  for _, newLevel in ipairs(levels) do
    self:say(Exp3.grewText(name, newLevel))
    for _, moveId in ipairs(Exp3.movesLearnedAt(mon, newLevel)) do
      self:teach3(mon, name, moveId)
    end
  end
  self:syncFightMoves3(mon, true)
  self.leveledUp = self.leveledUp or {}
  self.leveledUp[mon] = true
  self.messages = self.messages or {}
  EvolveFx.enqueue(self.messages, self.game, mon, self)
  return true
end

-- `teach`, with Gen 3's numeric move ids and the cart's sentence.  A fifth
-- move is announced and banked for after the battle (Coop:offerForgets opens
-- the cart's own prompt through LearnMove.open), exactly as Gen 1 / Gen 2
-- co-op does: a forget menu mid-fight would stall the other humans.
function M:teach3(mon, name, moveId)
  local id = tonumber(moveId)
  local status = LearnMove.apply(mon, id, nil)
  if status == "missing" or status == "known" then return false end
  name = name or "?"
  local moveName = Gen3.moveName(id) or tostring(id)
  if status == "learned" then
    self:say(Exp3.learnedText(name, moveName))
    self:syncFightMoves3(mon)
    return true
  end
  self.toLearn = self.toLearn or {}
  self.toLearn[#self.toLearn + 1] = { mon = mon, move = id }
  self:say(name .. " is trying to\nlearn " .. moveName .. "!")
  return true
end

-- The fights whose PP the cart keeps: a trainer or a wild battle writes the
-- battle party's PP home (battle_bridge.lua writeback, Downgrade.
-- writebackPlayerPp).  A fight between players is a link battle, and the cart
-- reloads both parties after one (pokefirered cable_club.c LoadPlayerParty),
-- so a spar spends nothing (MediatedBattle.LINK_MODES).
local KEEPS_PP3 = { coop_npc = true, coop_wild = true }

-- A `moves` event on our seat that names a party member (`mon`, the 0-based
-- sheet index -- a PP spend or restore): the referee's PP onto the session
-- mon behind that sheet.  Gen 3's FIGHT rows are copies (Sheet3.moves), so
-- without this every point of PP spent in a co-op fight was spent in the
-- fight alone and back in the save afterwards.  Sheet3.applyToMon writes a
-- slot only when its move is still the move the row names -- a list the
-- referee rewrote (Transform, Mimic) never reaches the save.
function M:savePp3(msg)
  if not KEEPS_PP3[self.mode] then return false end
  local at = tonumber(msg and msg.mon)
  if not (at and type(msg.moves) == "table") then return false end
  local partyIndex = self:medPartySlot(floor(at) + 1)
  local seat = self:mySlot()
  local mon = partyIndex and seat and seat.party and seat.party[partyIndex]
  if type(mon) ~= "table" then return false end
  return Sheet3.applyToMon(mon, { moves = msg.moves })
end

-- Does a Gen 3 `moves` event's `mon` name a monster of ours that stands on
-- none of our seats?
function M:benched3(index, mon0)
  if not self.gen3 then return false end
  local seat = self.sim and self.sim:slot(index)
  local at = self:medStatusAt(index, seat, mon0)
  if not at then return false end
  for _, own in ipairs(self.ownSlots or { index }) do
    local out = self.sim:slot(own)
    if out and out.battler and out.battler.mon == seat.party[at] then return false end
  end
  return true
end

-- The FIGHT list and the referee's copy of a mon that just learned a move.
function M:syncFightMoves3(mon, grew)
  -- Whichever of our seats the monster is out on (co-op's one, either of a
  -- solo double's two): its party FIGHT rows. Transform/Mimic overlays stay
  -- until the referee clears them, matching the single screen and both hubs.
  for _, at in ipairs(self.ownSlots or { self.mine }) do
    local seat = self.sim and self.sim:slot(at)
    local battler = seat and seat.battler
    if battler and battler.mon == mon then
      battler.curMoves = Sheet3.moves(mon)
    end
  end
  if not (self.mediated and self.transport and self.battleId) then return false end
  if Mediated.LINK_MODES[self.mode] then return false end
  local index = self:sheetIndexFor(mon)
  if not index then return false end
  local moves = Sheet3.moves(mon)
  if #moves == 0 then return false end
  if self.medMine and self.medMine[index] then self.medMine[index].moves = moves end
  local growth = grew and Mediated.growthOf(self.game, mon) or nil
  if growth and self.medMine and self.medMine[index] then
    local sheet = self.medMine[index]
    sheet.level, sheet.stats, sheet.maxHp = growth.level, growth.stats, growth.maxHp
  end
  local generation = Gen.generation(self.game)
  local sent, why = Mediated.sendMoveset(self.transport, self.battleId, index - 1, moves,
    generation, growth)
  if sent then
    Mediated.clearMoveset3(self, index - 1)
    Mediated.rememberEvolveMoves3(self, index - 1, moves, growth)
  elseif why == "send-failed" then
    Mediated.queueMoveset3(self, index - 1, moves, generation, growth)
  elseif why == "invalid" then
    Mediated.warnDrop3("moveset", index - 1, why)
  end
  return sent
end

-- The party index belongs to the uploaded sheets, not the currently selected
-- double seat. Write Sketch home and refresh whichever seat has that mon out.
function M:sketchMine3(index, mon0, moves)
  local at = tonumber(mon0)
  local sheet = at and self.medMine and self.medMine[floor(at) + 1]
  local partyIndex = at and self:medPartySlot(floor(at) + 1)
  local seat = self.sim and self.sim:slot(index)
  local mon = partyIndex and seat and seat.party and seat.party[partyIndex]
  if not (sheet and mon) then return false end
  if not Sheet3.sketchSlots(sheet.moves, moves) then return false end
  if KEEPS_PP3[self.mode] and not Sheet3.sketchHome(mon, sheet.moves, moves) then return false end
  sheet.moves = {}
  for i, row in ipairs(moves) do
    local copy = {}; for key, value in pairs(row) do copy[key] = value end
    sheet.moves[i] = copy
  end
  for _, own in ipairs(self.ownSlots or { self.mine }) do
    local live = self.sim and self.sim:slot(own)
    if live and live.battler and live.battler.mon == mon then
      live.battler.curMoves = sheet.moves
    end
  end
  return true
end

-- ------- the catch

-- The caught sheet, under the species this copy resolved that seat to when
-- the fight was built (PeerMon) -- the answer `canKeepWild3` let the ball go
-- on, which read the species' own name; the referee's sheet carries none.
function M:localCaught3(caught)
  local num = tonumber(caught.speciesNum)
  if not (num and num > Config.GEN3_SPECIES_LAST) then return caught end
  local seat = PeerMon.bySpeciesNum(self:foeSlots3(), num)
  if not seat or seat.foreign then return caught end
  local species = tonumber(seat.species)
  local copy = {}
  for key, value in pairs(caught) do copy[key] = value end
  copy.speciesNum, copy.speciesId = species, tostring(species)
  copy.speciesNational, copy.speciesName = Gen3.national(species), Gen3.speciesName(species)
  return copy
end

-- The catch, the way Catching.storeCaught writes it (MediatedBattle's
-- grantCatch3, for the co-op catcher): the fight's own ending HP / status /
-- held item on the mon, the ball, the dex and OT (Gen.recordCatch), and a
-- home -- the session party, else the PC by the cart's own box rule.
function M:grantCatch3(msg)
  local game = self.game
  local caught = type(msg) == "table" and type(msg.caught) == "table" and msg.caught or nil
  local mon = self.wildCatchMon
  if type(mon) == "table" and caught then
    Sheet3.applyToMon(mon, { hp = caught.hp, status = caught.status })
    if tonumber(caught.heldItem) then
      -- A partner's TRICK may have handed it their mod's item: kept only when
      -- this copy has that very item (Sheet3.rebuiltItem).
      mon.heldItem = Sheet3.rebuiltItem(caught)
      mon.item = mon.heldItem
    end
  end
  if type(mon) ~= "table" and caught then
    mon = Sheet3.monFromSheet(self:localCaught3(caught))
  end
  if type(mon) ~= "table" then
    self:say("Caught, but could not\nadd to the party.")
    return false
  end
  local session = Gen3.session() or (type(game) == "table" and game.session) or nil
  if type(session) ~= "table" then return false end
  local ball = tonumber(self.caughtBall) or tonumber(caught and caught.ball)
  mon.pokeball = ball or tonumber(mon.pokeball) or 4
  local species = tonumber(mon.species or mon.speciesId)
  local label = Sheet3.displayName({ nickname = "" }, species)
  local isNew = Gen.recordCatch(game, mon)
  session.party = type(session.party) == "table" and session.party or {}
  local destination, placed
  if #session.party < 6 then
    session.party[#session.party + 1] = mon
    destination = "party"
  else
    local Storage = Gen3.engine("src.core.game3.storage")
    local ok, sent = false, false
    if Storage and type(Storage.sendMonToPC) == "function" then
      ok, sent = pcall(Storage.sendMonToPC, session, mon)
    end
    if not (ok and sent) then
      self:say("But every BOX\nis full!")
      return false
    end
    destination = "box"
    if type(Storage.pcTransferMessage) == "function" then
      local okMsg, text = pcall(Storage.pcTransferMessage, session, label)
      if okMsg and type(text) == "string" and text ~= "" then placed = text end
    end
  end
  if isNew then self:say(Gen.dexAddedText(game, label)) end
  if destination == "party" then
    self:say(label .. " was\nadded to the party!")
  else
    self:say(placed or (label .. " was\nsent to the PC!"))
  end
  self:oweNickname(mon, label)
  Mediated.announceCaught(self, game, mon, destination, isNew, self.caughtBall)
  return true
end

-- ------- sound

-- The cart's sounds for a queued row: a GROWL / ROAR is the user's cry, and
-- the ball flow has the cart's own throw / wobble / break-out effects.
local BALL_SE3 = {
  TOSS_ANIM = "SE_BALL_THROW", GREATTOSS_ANIM = "SE_BALL_THROW",
  ULTRATOSS_ANIM = "SE_BALL_THROW", SHAKE_ANIM = "SE_BALL",
  POOF_ANIM = "SE_BALL_OPEN",
}

function M:playGen3RowSound(row)
  if type(row) ~= "table" or type(row.anim) ~= "string" then return end
  if row.anim == "GROWL" or row.anim == "ROAR" then
    local battler = row.from and self:shownBattlerAt(row.from)
    local sp = battler and battler.mon and tonumber(battler.mon.species)
    if sp then Gen3.audio.playCry(sp) end
    return
  end
  local se = BALL_SE3[row.anim]
  if se then Gen3.audio.playSe(se) end
end

-- ------- the arena and the page

-- ------- per-fight memos for the draw paths
--
-- The arena and the GBA page are drawn every frame, and what they ask of the
-- cart for a monster -- its front pic, its icon -- does not change while that
-- monster (and the species it is showing) stays the same. Each answer is kept
-- per monster table, weakly, for the life of this screen: a pcall and an opts
-- table per seat per frame were the cost before.
local function memo3(self, field, mon, sp)
  local byMon = self[field]
  if not byMon then
    byMon = setmetatable({}, { __mode = "k" })
    self[field] = byMon
  end
  local row = byMon[mon]
  if not row then
    row = {}
    byMon[mon] = row
  end
  return row, sp or 0
end

-- The cart's arena art for a seat.
function M:gen3Front(battler, species)
  local mon = battler and battler.mon
  if type(mon) ~= "table" then return nil end
  local sp = tonumber(species) or tonumber(mon.species or mon.speciesId)
  local row, key = memo3(self, "front3Memo", mon, sp)
  local hit = row[key]
  if hit ~= nil then return hit or nil end
  local subject = mon
  if sp and sp ~= tonumber(mon.species or mon.speciesId) then subject = sp end
  local ok, pic = pcall(Battlefield.gen3Front, subject, {
    personality = mon.personality, shiny = mon.shiny,
  })
  pic = ok and pic or nil
  row[key] = pic or false
  return pic
end

function M:gen3Icon(battler, species)
  local mon = battler and battler.mon
  if type(mon) ~= "table" then return nil end
  local sp = tonumber(species) or tonumber(mon.species or mon.speciesId)
  local row, key = memo3(self, "icon3Memo", mon, sp)
  local hit = row[key]
  if hit ~= nil then return hit or nil end
  local subject = (sp and sp ~= tonumber(mon.species or mon.speciesId)) and sp or mon
  local ok, icon = pcall(Battlefield.gen3Icon, subject)
  icon = ok and icon or nil
  row[key] = icon or false
  return icon
end

-- The roster row the arena reads a player's OW graphic's version / gender
-- from (contract C3); this player's own from this boot.
--
-- Asked for every human seat on every frame the arena draws, so the answer is
-- kept per player for the fight (a version and a gender do not change inside
-- one): the roster export it reads builds and sorts the whole player list.
-- A player the roster does not know yet is asked again next frame, not
-- remembered as unknown.
function M:gen3HumanLook(human)
  if type(human) ~= "table" then return human end
  local looks = self.look3Memo
  if not looks then
    looks = {}
    self.look3Memo = looks
  end
  local key = human.id ~= nil and tostring(human.id) or nil
  local known = key and looks[key]
  if known then
    human.version, human.gender = known.version, known.gender
    return human
  end
  if human.id ~= nil and human.id == self.selfId then
    local player = Gen3.player()
    human.version = Gen3.version()
    human.gender = player and player.gender or nil
    looks[key] = { version = human.version, gender = human.gender }
    return human
  end
  local players = exportPlayers()
  if not players then return human end
  local row
  for _, p in ipairs(players) do
    if p and p.id == human.id then row = p break end
  end
  row = row or players[human.id]
  if type(row) == "table" then
    human.version = row.version
    human.gender = row.gender
    if key then looks[key] = { version = row.version, gender = row.gender } end
  end
  return human
end

-- The seat fields Battlefield's Gen 3 section reads (substitute doll, form,
-- elevation); stamped onto a seat battlefieldSeats already built.
function M:gen3Seat(seat, slot, battler)
  if type(seat) ~= "table" then return seat end
  local mon = battler and battler.mon
  local sp = slot and slot.transformId or (mon and tonumber(mon.species))
  seat.species = sp or seat.species
  seat.substitute = slot and slot.substitute or nil
  seat.form = slot and slot.form or nil
  if type(Battlefield.gen3Elevation) == "function" and sp then
    local ok, elev = pcall(Battlefield.gen3Elevation, sp)
    if ok then seat.elevation = elev end
  end
  return seat
end

-- ------- CLASSIC BATTLE UI: the GBA page
--
-- ClassicBattle.drawGen3(view, state) is the cart-chrome 240x160 layout; the
-- view is built here from the same clocks and rows the arena reads.  The
-- centre pair is the focused foe and ally (the side-strip focus rule the Gen
-- 1 classic stage uses), and every other living seat of a side is a party
-- icon on its rail.

function M:gen3SeatModel(index, isPlayer)
  if not index then return nil end
  local slot = self.sim and self.sim:slot(index)
  local battler = self:shownBattlerAt(index)
  if not (slot and battler and battler.mon) then return nil end
  if hidden(slot, battler) and not self:sinkingAt(index) then return nil end
  local mon = battler.mon
  local sp = slot.transformId or tonumber(mon.species)
  local seat = {
    name = battler.name,
    level = (isPlayer and self:isMine(index) and battler.shownLevel) or mon.level or 1,
    hp = displayHP(battler),
    maxHp = tonumber(mon.maxHp) or (battler.curStats and battler.curStats.hp) or 1,
    status = mon.status,
    confused = (battler.confusedTurns or 0) > 0 or nil,
    sprite = isPlayer and battler.sprite or self:gen3Front(battler, sp),
    hidden = (self.introHide and self.introHide[index]) or (not isPlayer and self.foePicHidden)
      or nil,
    substitute = slot.substitute or nil,
    speciesId = sp,
    form = slot.form,
    gender = (mon.gender == "M" or mon.gender == "F") and mon.gender or nil,
  }
  if isPlayer and self:isMine(index) then
    if battler.shownExpFrac == nil then self:seedExpClock(battler) end
    seat.expFrac = battler.shownExpFrac
  end
  -- A general clip's beats on this seat's pic (`classicBeat3`): the pic sways,
  -- nods or trembles, or lights up under a beat the page has no particles for
  -- (ClassicBattle.gen3LookSeat; the double's drawStandingPic reads the three).
  local dx, dy, flash = self:classicLookAt3(index, isPlayer)
  if dx and dx ~= 0 then seat.dx = dx end
  if dy and dy ~= 0 then seat.dy = dy end
  if flash and flash > 0 then seat.flash = flash end
  if not isPlayer and self.mode == "coop_wild" then
    -- The dex's answer is read once per fight for the page (a catch ends the
    -- fight); the throw itself still asks afresh (commitMediatedItem).
    if self.dexCaught3 == nil then self.dexCaught3 = self:wildDexCaught3() end
    seat.caught = self.dexCaught3
  end
  return seat
end

local function stripOf(self, theirs, focus)
  local seats, at = {}, nil
  for _, index in ipairs(self:stripSeats(theirs)) do
    local battler = self:shownBattlerAt(index)
    if battler and battler.mon then
      seats[#seats + 1] = { icon = self:gen3Icon(battler), mon = battler.mon, name = battler.name }
      if index == focus then at = #seats end
    end
  end
  if #seats < 2 then return nil end
  return { seats = seats, focus = at }
end

function M:gen3ClassicModel()
  local phase = self.phase
  -- A solo double is the cart's own double screen (contract C4): all four
  -- seats at their doubles positions in place of the centre pair and the
  -- strips co-op's focus view draws (`gen3DoubleView`).
  local double = self.ownSlots and self:gen3DoubleView(phase) or nil
  local model
  if double then
    model = {
      double = double,
      phase = phase,
      mode = self.mode,
      frame = self.frame,
      weather = self.weatherShown,
      message = self.shown,
      hint = self.shown ~= nil,
    }
  else
    local allyAt = self:allyFocus()
    local foeAt = self:foeFocus()
    if foeAt == nil or not self:foeSide(foeAt) then
      local foes = self:stripSeats(true)
      foeAt = foes[1]
    end
    model = {
      foe = self:gen3SeatModel(foeAt, false),
      ally = self:gen3SeatModel(allyAt, true),
      foeStrip = stripOf(self, true, foeAt),
      allyStrip = stripOf(self, false, allyAt),
      phase = phase,
      mode = (self.mode == "coop_wild") and "coop_wild" or self.mode,
      frame = self.frame,
      weather = self.weatherShown,
      message = self.shown,
      hint = self.shown ~= nil,
    }
  end
  local player = Gen3.player()
  model.playerBack = { gender = player and player.gender or 0 }
  if self.showEnemyTrainer and type(self.trainer) == "table" then
    local pic = tonumber(self.trainer.trainerPic or self.trainer.pic)
    if pic then model.trainer = { pic = pic } end
    model.showTrainer = true
  end
  -- A solo double's two trainers and its partner stand where the cart puts
  -- them (`gen3Figures3`) -- the page's one centred trainer and one back pic
  -- are not theirs -- and on the GBA page every trainer leaving at the
  -- send-out is a figure too, drawn over the monsters coming out.
  local slides = double ~= nil and self:slidesOnPage3()
  if double and (self.pair3 or self.partner3 or self.endTrainer3
                 or (slides and (self.foeSlide3 or self.allySlide3))) then
    if self.pair3 or self.endTrainer3 then model.trainer = nil end
    if self.partner3 then model.playerBack = nil end
    model.figures3 = self:gen3Figures3(double)
  end
  if slides then
    -- The opening slide (`introSlideDx3`): the lone trainer in from the
    -- left, our back in from the right, no healthbox yet (the seats are not
    -- on the page until they come out, `gen3DoubleView`).
    local intro = self:introSlideDx3()
    if intro > 0 then
      if model.trainer then model.trainer.dx = -intro end
      if model.playerBack then model.playerBack.dx = intro end
      model.hideBoxes = true
    end
    -- Ours leaving, then gone for good: the back is a figure while it goes
    -- (`gen3Figures3`) and nobody's afterwards.
    if self.allySlide3 or self.allyGone3 then model.playerBack = nil end
  end
  -- A general clip's throws in flight on this page (`classicBeat3`).
  model.throws3 = self:classicThrows3()
  local mine = self:mySlot()
  model.prompt = self:choosePrompt()
  -- The POKéMON / BAG / TARGET lists are the page's expensive half (a front
  -- pic and an icon per party row), and nothing on them moves while the
  -- player is choosing: they are rebuilt when the phase or the cursor does,
  -- not on every frame (M:classicList3).
  --
  -- A double's aim has no TARGET window on the cart: the move menu stays up,
  -- the cursor on the move, and the battler aimed at blinks (the engine's
  -- ui.lua: "target" draws the move menu) -- so no list then, and the moves.
  local aiming = double ~= nil and phase == "target" and not self.replacing
  -- The forfeit question: the cart's YES / NO window with the question in
  -- the box under it (`forfeitList3`).
  local list = self:forfeitList3()
  if not list then list = (not aiming) and self:classicList3(phase, mine) or nil end
  if list then
    model.list = list
  elseif phase == "choose" then
    local items = {}
    for i, entry in ipairs(self:bandCommandItems()) do items[i] = entry.label end
    model.commands, model.commandIndex = items, self.commandIndex or 1
  elseif phase == "move" or phase == "item_move" or aiming then
    local moves
    if phase == "item_move" then
      moves = Sheet3.moves(self:itemMoveMon())
    else
      moves = self:liveMoves()
    end
    local rows = {}
    for _, move in ipairs(moves or {}) do
      local row = {
        label = move.name or self:moveLabel(move.id) or tostring(move.id),
        type = tonumber(move.type), pp = tonumber(move.pp), maxPp = tonumber(move.maxPp),
      }
      -- A double's move menu previews who a move will hit (the engine's
      -- ui.lua preview_targets): the move's number, and its target byte as
      -- the menu reads it for the monster choosing (`moveTargetType3`).
      if double and phase ~= "item_move" then
        row.num = tonumber(move.num) or tonumber(move.id)
        row.target = self:moveTargetType3(mine, move)
      end
      rows[#rows + 1] = row
    end
    model.moves = rows
    model.cursor = (phase == "item_move") and (self.moveIndex or 1) or (self.moveIndex or 1)
  end
  if model.message == nil and not (model.commands or model.moves or model.list) then
    if phase == "over" then
      model.message = ""
    else
      local line = self:boxText()
      model.message, model.hold = line, true
    end
  end
  local movie = self.evolving
  if movie and movie.center then
    model.evolveFront = self:evolveCenterFront()
    model.evolveFlash = EvolveFx.flashPulse(movie)
  end
  return model
end

-- The page's list for this phase (the bench after a faint, the BAG, the
-- item's POKéMON picker, SWITCH, the TARGET picker), or nil when the phase has
-- none.  Kept until the phase, the cursor, the replacement state or the bag
-- list changes: nothing on these rows moves while the player is choosing, and
-- a party row asks the cart for a front pic and an icon.
function M:classicList3(phase, mine)
  local cursor
  if self.replacing or phase == "item_party" or phase == "switch" then
    cursor = self.switchIndex or 1
  elseif phase == "item" then
    cursor = self.itemIndex or 1
  elseif phase == "target" then
    cursor = self.targetIndex or 1
  else
    self.list3Memo = nil
    return nil
  end
  local replacing = self.replacing and true or false
  local memo = self.list3Memo
  if memo and memo.phase == phase and memo.replacing == replacing
     and memo.cursor == cursor and memo.items == self.itemList and memo.seat == mine then
    return memo.list
  end
  local list
  if replacing then
    local rows = {}
    for _, entry in ipairs(self:benchOf(mine or {})) do
      rows[#rows + 1] = self:gen3PartyRow(entry.mon, entry.index)
    end
    list = { title = "POKéMON", rows = rows, cursor = cursor }
  elseif phase == "item" then
    local rows = {}
    for _, item in ipairs(self:usableItems()) do
      rows[#rows + 1] = { label = tostring(item.name or item.id), right = "x" .. tostring(item.count or 0) }
    end
    list = { title = "BAG", rows = rows, cursor = cursor }
  elseif phase == "item_party" then
    local rows = {}
    local members = self:itemPartyRows()
    for _, row in ipairs(members) do
      local entry = self:gen3PartyRow(row.mon, row.index, row.who and row.slot.index or nil)
      entry.dim = row.fainted or nil
      rows[#rows + 1] = entry
    end
    list = { title = self:itemPartyTitle("POKéMON", members), rows = rows, cursor = cursor }
  elseif phase == "switch" then
    local rows = {}
    for _, entry in ipairs(self:benchOf(mine or {})) do
      rows[#rows + 1] = self:gen3PartyRow(entry.mon, entry.index)
    end
    list = { title = "POKéMON", rows = rows, cursor = cursor }
  else
    local rows = {}
    for _, seat in ipairs(self:targetChoices()) do
      local b = seat.battler
      rows[#rows + 1] = { label = tostring(b and b.name or "?") }
    end
    list = { title = "TARGET", rows = rows, cursor = cursor }
  end
  self.list3Memo = { phase = phase, replacing = replacing, cursor = cursor,
                     items = self.itemList, seat = mine, list = list }
  return list
end

-- One POKéMON page row for a party mon (front pic, icon, level, HP) of ours,
-- or of the teammate sitting at `ally`.
function M:gen3PartyRow(mon, index, ally)
  if type(mon) ~= "table" then return { label = "?" } end
  local sp = tonumber(mon.species or mon.speciesId)
  local hp, maxHp = tonumber(mon.hp) or 0, tonumber(mon.maxHp) or 1
  -- A fielded monster reads its plate's clock -- on whichever of our seats it
  -- stands (a solo double fields two out of this one party).
  for _, at in ipairs(ally and { ally } or self.ownSlots or { self.mine }) do
    local seat = self.sim and self.sim:slot(at)
    if seat and seat.active == index and seat.battler and seat.battler.mon == mon then
      hp = displayHP(seat.battler)
      break
    end
  end
  -- The same per-monster memo the seats use (memo3), under its own key: the
  -- page's front pic here is the plain one (no personality opts).
  local art, key = memo3(self, "row3Memo", mon, sp)
  local front, icon = art.front, art.icon
  if art.key ~= key then
    local frontOk, f = pcall(Battlefield.gen3Front, mon)
    local iconOk, i = pcall(Battlefield.gen3Icon, mon)
    front, icon = frontOk and f or nil, iconOk and i or nil
    art.front, art.icon, art.key = front, icon, key
  end
  return {
    label = Sheet3.displayName(mon, sp),
    front = front,
    icon = icon,
    level = mon.level, hp = hp, maxHp = maxHp, status = mon.status,
    right = ("%d/%d"):format(hp, maxHp),
    dim = hp <= 0 or nil,
  }
end

-- Is this fight's money doubled (gBattleStruct->moneyMultiplier)?  The cart
-- sets it when an AMULET COIN (HOLD_EFFECT_DOUBLE_PRIZE) switches in
-- (ItemBattleEffects ITEMEFFECT_ON_SWITCH_IN, the engine's held_items.lua
-- onSwitchIn): a holder of this player's on FireRed, LeafGreen and Emerald,
-- and -- FireRed / LeafGreen only -- one on the foe's side too (Emerald's
-- `amuletCoinPlayerOnly`, MediatedBattle:moneyMultiplier3's rule).  Both the
-- trainer's prize (Coop.prize3) and PAY DAY's coins are doubled by it.  A
-- partner's holder is theirs: their own client doubles their own purse.
local HOLD_EFFECT_DOUBLE_PRIZE = 32

local function doublesPrize3(mon)
  local held = type(mon) == "table" and tonumber(mon.heldItem or mon.item) or nil
  if not (held and held > 0) then return false end
  local info = Gen3.itemInfo(held)
  return info ~= nil and tonumber(info.holdEffect) == HOLD_EFFECT_DOUBLE_PRIZE
end

-- The running cart's battle profile says whether a foe's coin counts; a
-- build without the profile falls back to the family, the same answer.
local function amuletCoinPlayerOnly3()
  local BP = Gen3.engine("src.core.game3.battle.profile")
  if BP and type(BP.get) == "function" then
    local ok, bp = pcall(BP.get, Gen3.session())
    if ok and type(bp) == "table" and type(bp.rules) == "table" then
      return bp.rules.amuletCoinPlayerOnly == true
    end
  end
  return Gen3.family() == "rse"
end

-- A foe's send-out: does an AMULET COIN come out with it?  Read at the
-- switch-in, as the cart reads it, off the monster that seat holds.
function M:noteFoeAmulet3(slot, index)
  local mon = type(slot) == "table" and type(slot.party) == "table" and slot.party[index] or nil
  if doublesPrize3(mon) then self.amuletFoe3 = true end
  return self.amuletFoe3 == true
end

function M:amuletCoin3()
  local seat = self.sim and self.sim:slot(self.mine)
  local party = seat and seat.party
  if type(party) == "table" then
    for index in pairs(self.fielded3 or {}) do
      if doublesPrize3(party[index]) then return true end
    end
  end
  if self.amuletFoe3 and not amuletCoinPlayerOnly3() then return true end
  return false
end

-- PAY DAY's coins, for a player the outcome makes a winner.
--
-- The referee tallies them the cart's way (level x 5 per use, pret
-- gPaydayMoney) and reports side a's total on a knockout win in a wild /
-- coop_wild / coop_npc fight only (`payDay`; never between players -- link
-- rules, and this checks the mode again as the belt).  The wallet and the
-- multiplier are the client's, as they are the cart's (Cmd_givepaydaymoney:
-- `gPaydayMoney * gBattleStruct->moneyMultiplier`): doubled by an AMULET COIN
-- the cart counts (M:amuletCoin3 -- this player's own holder, or on FireRed /
-- LeafGreen a foe's), paid into the live session through the engine's own
-- Prize.payDay, and said in the cart's words (STRINGID_PLAYERPICKEDUPMONEY,
-- Prize.payDayMessage's string) after the ending, where the cart says it.
-- Every winner picks the coins up: each fought the fight they were scattered
-- in (MediatedBattle:payDay3 is the 1v1's twin).  Once per fight.
local PAYDAY3_MAX = 65535
function M:payDay3(msg, result)
  if self.payDayPaid ~= nil then return 0 end
  if Mediated.LINK_MODES[self.mode] or result ~= "win" then return 0 end
  local coins = tonumber(msg and msg.payDay)
  if not coins then return 0 end
  coins = math.min(PAYDAY3_MAX, floor(coins))
  if coins <= 0 then return 0 end
  self.payDayPaid = 0
  local session = Gen3.session()
  if type(session) ~= "table" then
    mod.log:warn("this fight's Pay Day coins could not be paid because no save "
      .. "is loaded -- start or continue a game before battling; the fight's "
      .. "result still counts")
    return 0
  end
  local mult = self:amuletCoin3() and 2 or 1
  local Prize = Gen3.engine("src.core.game3.battle.prize")
  local paid
  if Prize and type(Prize.payDay) == "function" then
    local ok, got = pcall(Prize.payDay, session, coins, { moneyMultiplier = mult })
    paid = ok and tonumber(got) or nil
  end
  if not paid then
    -- The engine's arithmetic without the engine: coins x multiplier into the
    -- wallet, capped where the cart caps money.
    local before = Gen.money.get(session)
    Gen.money.set(session, before + coins * mult)
    paid = coins * mult
  end
  paid = floor(paid)
  if paid <= 0 then return 0 end
  self.payDayPaid = paid
  local name = session.name or "You"
  -- pret's buffer is a halfword (PREPARE_HWORD_NUMBER_BUFFER): a doubled
  -- 65535 prints as what fits, as Prize.payDayMessage prints it.  Through
  -- Gen3.battleText so the cart's printer codes are cleaned for this screen.
  local line = Gen3.battleText("STRINGID_PLAYERPICKEDUPMONEY",
    { playerName = name, buff1 = tostring(paid % 65536) })
    or ("%s picked up\n¥%d!"):format(tostring(name), paid % 65536)
  -- A solo double says it last, after src/SoloBattle.lua's defeated line and
  -- prize (the cart's BattleScript_LocalTrainerBattleWon order, which
  -- MediatedBattle:payDay3 keeps for the 1v1): held for `sayPayDay3`.
  if self.soloDouble then
    self.payDayLine3 = line
    return paid
  end
  self.medPending[#self.medPending + 1] = { kind = "msg", text = line }
  return paid
end

-- Red and Gold's PAY DAY (contract K11 of docs/plans/gen12-referee-gaps-fix.md;
-- MediatedBattle:payDay12 is the 1v1's twin and states the carts' rules).
--
-- The referee reports one pot -- side a's whole pile, the computer's own PAY
-- DAY coins included on Red -- on a fight against the computer only.  In a
-- 2-on-2 **every human seat on side a is paid that pot** (plan §9, the owner's
-- link-quirk rule applied): each partner's own cart would have scattered and
-- picked up its coins for its own player, so each client pays its own save
-- the whole of it rather than a share nobody's cart ever computes.  Paid only
-- where the cart keeps a fight's spoils (Mediated.KEEPS_HELD_MODES -- never
-- coop_pvp), to a seat on side a, on a win -- and on Red on the escapes that
-- pay too (pokered EndOfBattle pays while wBattleResult is 0, which a
-- TELEPORT / ROAR / WHIRLWIND by either side, a wild monster's flight and a
-- POKé DOLL never write, while the player's own RUN writes 2 and pays
-- nothing; the referee states the pot on a `run` outcome only for the former,
-- and a TELEPORT of ours leaves side a in `losers`, still the payee).  Gold's
-- flee is a DRAW and pays nothing (CheckPayDay), and its referee states no pot
-- on one.  Gold doubles it
-- under an AMULET COIN this player fielded (`amuletCoin2`, pokecrystal
-- CheckPayDay's wAmuletCoin).  The money lands now, through the shared wallet
-- (Mediated.addMoney, capped at 999999), and the cart's line is queued behind
-- the ending's rows.  Once per fight.
function M:payDay12(msg, result, mySide)
  if self.payDayPaid ~= nil then return 0 end
  local coins = tonumber(type(msg) == "table" and msg.payDay or nil)
  if not coins or coins ~= coins or coins < 1 then return 0 end
  coins = math.min(floor(coins), Wire.PAYDAY12_MAX)
  if not Mediated.KEEPS_HELD_MODES[self.mode] or mySide ~= "a" then return 0 end
  local generation = Gen.generation(self.game)
  -- Gold's every escape is a DRAW, whoever is left the winner (MediatedBattle
  -- :payDay12 has the carts' reasons): a Gold `run` pays nothing.
  local ran = msg.reason == "run"
  if ran and generation ~= 1 then return 0 end
  if not (result == "win" or ran) then return 0 end
  self.payDayPaid = 0
  local save = self.game and self.game.save
  if type(save) ~= "table" then
    mod.log:warn("this fight's Pay Day coins could not be paid because no save "
      .. "is loaded -- start or continue a game before battling; the fight's "
      .. "result still counts")
    return 0
  end
  local pot = coins
  if generation == 2 and self:amuletCoin2() then pot = coins * 2 end
  Mediated.addMoney(save, pot)
  self.payDayPaid = pot
  local player = save.player
  local name = type(player) == "table" and type(player.name) == "string"
    and player.name ~= "" and player.name or "YOU"
  self.medPending[#self.medPending + 1] = {
    kind = "msg", text = Mediated.payDayText(name, pot),
  }
  return pot
end

-- The plain 240x160 page when the cart's chrome is not reachable (a headless
-- load, a cache without it): MediatedBattle's, which draws the same model.
function M:drawGen3Classic()
  local model = self:gen3ClassicModel()
  if type(ClassicBattle.drawGen3) == "function" then
    local ok, drew = pcall(ClassicBattle.drawGen3, model, self)
    if ok and drew ~= false then
      -- A solo double's trainers and partner, over the field the page drew
      -- (`gen3Figures3`): they stand clear of every healthbox and of the box.
      if model.figures3 then pcall(self.drawFigures3, self, model) end
      return true
    end
  end
  if type(Mediated.drawGen3Plain) == "function" then
    pcall(Mediated.drawGen3Plain, self, model)
  end
  return true
end

-- =====================================================================
-- the solo double (contract C3 of docs/plans/gen3-solo-doubles.md)
-- =====================================================================
--
-- A lone trainer's double battle on FireRed / LeafGreen / Emerald, fought on
-- SOLO BATTLES' own referee (src/SoloBattle.lua drives BattleSim3 locally,
-- with `seats = 2` sides: docs/plans/gen3-battle-sheet.md §1.3).  This player
-- fields two monsters out of one party -- the cart's gPlayerParty behind
-- battlers 0 and 2 -- against one trainer behind one or two.  Everything this
-- screen already is draws it: the replay shell, the Gen 3 arms, the arena
-- (one trainer behind each pair), the GBA page, the target pickers, the
-- per-seat replacement.  What is new is that **both** of side a's seats are
-- this client's (`ownSlots`):
--
--   * `mine` is the seat whose menu is up -- the chooser -- and walks
--     `ownSlots` in battler order, mon 1 then mon 2 (pret battle_main.c
--     HandleTurnActionSelectionState; the engine's D.advanceSelection);
--   * each command goes to the referee the moment it is confirmed, naming its
--     seat by field slot (`seat`, which SoloBattle's transport maps onto the
--     seat's referee id), and a refusal keeps that seat's menu up with the
--     cart's line -- the cart checks each battler's action as it is chosen;
--     B on mon 2's command menu takes mon 1's back through the referee's own
--     `cancel` (pret battle_controller_player.c:286, the engine's
--     D.cancelPartner);
--   * either seat's bench leaves out both monsters standing and the one the
--     other seat has picked (`siblingTaken`; pret party_menu.c:5916), and a
--     pick naming one of those is refused in the cart's own words;
--   * a replacement is asked per owing seat, in battler order (`queueReplace`);
--   * the award, the PP, the held items, the plates and the bag read "one of
--     my seats" (`isMine`) wherever co-op read "my seat".
--
-- `ownSlots == nil` is every co-op fight, and every arm that reads it leaves
-- that path as it was: there `isMine(i)` is exactly `i == self.mine`.

-- pret include/constants/moves.h MOVE_CURSE, include/constants/pokemon.h
-- TYPE_GHOST, include/constants/battle.h MOVE_TARGET_SELECTED / _USER.
local MOVE_CURSE3, TYPE_GHOST3 = 174, 7
local TARGET_SELECTED3, TARGET_USER3 = 0, 16

-- ------- whose seat

-- Is this seat one of this client's own?  Co-op has one (`mine`); a solo
-- double has both of side a's (`ownSlots`).
function M:isMine(index)
  if index == nil then return false end
  local own = self.ownSlots
  if not own then return index == self.mine end
  for _, at in ipairs(own) do
    if at == index then return true end
  end
  return false
end

-- The referee's seat id onto this screen's seat: the slot that id owns on
-- that side, else -- a shared team's second seat, `<owner>#2` -- the owner's
-- next seat on it that `used` has not handed out yet (Turn.create names a
-- shared team's seats `playerId`, `playerId .. "#2"`).
function M:seatSlotFor(id, side, used)
  if id == nil or not self.sim then return nil end
  local owner = tostring(id):match("^(.-)#%d+$") or id
  for _, slot in ipairs(self.sim.slots or {}) do
    if slot.side == side and slot.owner ~= nil and not used[slot.index]
       and (slot.owner == id or slot.owner == owner) then
      return slot
    end
  end
  return nil
end

-- ------- each seat's own FIGHT list

-- The Transform / Mimic list the referee sent for one of our seats, if any.
-- A solo double keeps one per seat; co-op's one seat keeps `medMoveList`.
function M:overlayAt(index)
  if self.ownSlots then return self.medMoveLists and self.medMoveLists[index] or nil end
  return self.medMoveList
end

function M:setOverlayAt(index, list)
  if self.ownSlots then
    if index == nil then return end
    self.medMoveLists = self.medMoveLists or {}
    self.medMoveLists[index] = list
    return
  end
  self.medMoveList = list
end

-- Whose move list a Red / Gold `moves` event with a `mon` names on our co-op
-- seat: the party monster behind that uploaded sheet (`medPartySlot`, the
-- translation every party-addressed field takes), and whether it is the one
-- standing on the seat (`battler.mon`).  nil for anything this screen does
-- not translate -- Gen 3, a solo double's seats, an event with no `mon`, a
-- seat that is not ours, an index the upload has nothing at -- which keeps
-- the caller on the reading it always had.
function M:medMovesMon(index, mon0)
  if self.gen3 or self.ownSlots then return nil end
  if index == nil or index ~= self.mine then return nil end
  local at = tonumber(mon0)
  if not at or at ~= at then return nil end
  at = math.floor(at) + 1
  if at < 1 then return nil end
  local partyIndex = self:medPartySlot(at)
  local slot = self:mySlot()
  local named = partyIndex and slot and type(slot.party) == "table" and slot.party[partyIndex] or nil
  if type(named) ~= "table" then return nil end
  local battler = slot.battler
  return named, battler ~= nil and battler.mon == named
end

-- The referee's PP for one party monster that is not the one standing on the
-- seat, written onto its own moves -- the save monster on our seat (co-op
-- hands the live party in), which is what the FIGHT list reads once it is
-- back out.  `syncLivePp`'s rule: same length, same ids, or nothing.
function M:syncPartyPp(mon, moves)
  local current = type(mon) == "table" and mon.moves or nil
  if type(current) ~= "table" or type(moves) ~= "table" then return false end
  if #moves ~= #current or #current == 0 then return false end
  for i, row in ipairs(current) do
    local incoming = moves[i]
    if not (type(incoming) == "table" and incoming.id == row.id) then return false end
  end
  local red = not self.gen3 and Gen.generation(self.game) == 1
  for i, row in ipairs(current) do
    if red then Mediated.ppByteStep1(row, moves[i]) end
    local pp = tonumber(moves[i].pp)
    if pp then row.pp = pp end
  end
  return true
end

-- The uploaded sheet behind party monster `mon0` (0-based, the referee's
-- `mon`), rebuilt off that monster's moves after a SKETCH rewrote them -- the
-- list `syncFightMoves` compares a later level-up's against, so the sketched
-- move is not taken for a learn.
function M:resheetMine(mon0, mon)
  local at = tonumber(mon0)
  local sheet = at and self.medMine and self.medMine[math.floor(at) + 1]
  if type(sheet) ~= "table" then return false end
  local moves = Mediated.sheetMoves(self.game, mon)
  if #moves == 0 then return false end
  sheet.moves = moves
  return true
end

-- `liveMoves` for a named seat: its overlay, else its battler's own rows.
function M:liveMovesAt(index)
  local list = self:overlayAt(index)
  if list then return list end
  local slot = self.sim and self.sim:slot(index)
  local battler = slot and slot.battler
  return (battler and battler.curMoves) or {}
end

function M:hasLivePPAt(index)
  local list = self:overlayAt(index)
  if list then
    for _, move in ipairs(list) do
      if (move.pp or 0) > 0 then return true end
    end
    return false
  end
  local slot = self.sim and self.sim:slot(index)
  return self.sim ~= nil and self.sim:hasPP(slot and slot.battler)
end

-- ------- two commands a turn

-- Does this own seat owe the referee a command now?  Somebody standing in it,
-- no answer the referee already holds (a recharge or a rampage is filed for
-- it at the turn's open, and says so with a `chose`), nothing filed for it.
function M:ownSeatOwes(index)
  local slot = self.sim and self.sim:slot(index)
  if not slot or self.sim:isDown(slot) then return false end
  if self.acted and self.acted[index] then return false end
  if self.filed and self.filed[index] then return false end
  return true
end

-- A seat's command menu, opened fresh: every cursor where a new turn puts it
-- -- the action menu on this seat's own row, which is FIGHT until the seat
-- walks it (`freshTurnCursors`, `restoreCursors3`: pret draws each battler's
-- menu at its own gActionSelectionCursor) -- and the bag list rebuilt (what
-- the other seat has filed is out of it).
function M:openSeatMenu()
  self.phase = "choose"
  self:freshTurnCursors()
  self.switchIndex = 1
  self.itemIndex = 1
  self.itemPick, self.itemPartyIndex = nil, nil
  self.itemList = nil
end

-- A new turn: mon 1 first, nothing filed, nothing claimed. `mine` goes to the
-- first seat with a monster standing (a seat emptied for good -- pret's
-- absent battler -- is never asked); a seat the referee answered for is
-- passed over at the handover, once its `chose` has landed (`syncChooser`).
function M:resetChooser()
  local own = self.ownSlots
  if not own then return end
  self.filed = nil
  self.claims = nil
  self.chooser, self.mine = 1, own[1]
  for pos, index in ipairs(own) do
    local slot = self.sim and self.sim:slot(index)
    if slot and not self.sim:isDown(slot) then
      self.chooser, self.mine = pos, index
      break
    end
  end
  self.itemList = nil
end

-- The handover's check, made as the command menu opens (see `update`): the
-- seat it opens for is the first, from the chooser on, that still owes a
-- command. False when none does -- every command is filed and the screen waits.
function M:syncChooser()
  local own = self.ownSlots
  for pos = self.chooser or 1, #own do
    local index = own[pos]
    if self:ownSeatOwes(index) then
      if self.mine ~= index then
        self.mine, self.chooser = index, pos
        self:openSeatMenu()
      end
      return true
    end
  end
  self.phase = "wait"
  return false
end

-- The next seat that owes a command, after the chooser; its menu opens.
function M:advanceChooser()
  local own = self.ownSlots
  for pos = (self.chooser or 1) + 1, #own do
    local index = own[pos]
    if self:ownSeatOwes(index) then
      self.mine, self.chooser = index, pos
      self:openSeatMenu()
      return true
    end
  end
  return false
end

-- `commit`, for a solo double: the command goes to the referee the moment it
-- is confirmed, naming its seat, and only a command the referee took moves
-- the chooser on.  The cart's own order (pret battle_main.c
-- HandleTurnActionSelectionState): each battler's action is checked as it is
-- chosen -- a Disabled, Taunted, Tormented, sealed or Choice-locked move
-- (battle_util.c:302 TrySetCantSelectMoveBattleScript), a medicine that would
-- do nothing (party_menu.c, gText_WontHaveEffect), a trapped switch
-- (party_menu.c:5964) is refused there, with its line, and that battler's
-- menu stays up; the next battler is asked only once it has an action.  The
-- referee is the one that knows a Disable or a trap, so its verdict is the
-- check: src/SoloBattle.lua's table transport answers synchronously and names
-- the cart's line for what it refused (`transport.refusal`, `refuseOwn`).
--
-- Two refusals happen here, before the referee is asked: a switch naming a
-- monster this party has on the field or the other seat has filed (the
-- cart's party-menu line, `switchRefusal`), and a move with no PP left (the
-- move menu's own line, `sendMediatedChoice`'s gate).
function M:commitOwn(action)
  action = action or {}
  local index = action.slot or self.mine
  if action.kind == "switch" then
    local line = self:switchRefusal(index, action.index)
    if line then
      self:say(line)
      self.phase = "messages"
      self.after = "switch"
      return false
    end
  end
  if not self:sendMediatedChoice(action) then return self:refuseOwn(index, action) end
  self:noteFiled(index, action)
  if self:advanceChooser() then return true end
  self.phase = "wait"
  return true
end

-- ------- the Battle Palace (newSoloDouble's `palace`)
--
-- A Battle Palace double (pret FRONTIER_MODE_DOUBLES under BATTLE_TYPE_PALACE)
-- on this screen: FIGHT opens no move list and asks for no target -- the
-- monster's nature picks both (pret battle_controller_player.c:2631
-- PlayerHandleChooseMove -> PlayerChooseMoveInBattlePalace,
-- ChooseMoveAndTargetInBattlePalace) -- so the kind's `pick(screen, field)`
-- files that choice for the seat choosing (its field slot, as every choice
-- of this screen names it) and says whether it went.  A pick that went is
-- this seat's command, kept as any other (`noteFiled`: B on the next seat's
-- menu takes it back through the referee's `cancel`, as pret's
-- B_ACTION_CANCEL_PARTNER does in the Palace too) and the chooser moves on;
-- one that did not leaves the menu up; one that throws is said once.
-- MediatedBattle:palacePick3 is the single screen's twin.  BAG and RUN are
-- the facility's as ever (`bagRefused3`, `forfeits3`).
--
-- src/Solo3/Facility.lua seats a Palace double on this screen only while
-- this says the screen can file the pick.
M.SOLO_DOUBLE_PALACE3 = true

function M:palacePick3()
  local palace = self.palace3
  if not (palace and type(palace.pick) == "function") then return false end
  local index = self.mine
  local ok, took = pcall(palace.pick, self, self:medFieldOf(index))
  if not ok then
    if not self.palaceWarned3 then
      self.palaceWarned3 = true
      mod.log:warn("the Battle Palace pick failed (%s); the menu stays open -- choose FIGHT "
        .. "again, and report this with the Palace battle you were in", tostring(took))
    end
    return false
  end
  if took ~= true then return false end
  self:noteFiled(index, { kind = "palace", slot = index })
  if self:advanceChooser() then return true end
  self.phase = "wait"
  return true
end

-- A command the referee took for own seat `index`: what this screen keeps of
-- it until the turn turns -- the command (for `siblingTaken`, and for B to
-- take back), the seat answered (`acted`), and an item's pending spend, made
-- when the referee's `item` names this seat (`confirmOwnItem`), as co-op's one
-- pending item is.  The seat's cursors for next turn are not filed here: the
-- menus kept them as they were walked (`keepActionCursor3`,
-- `keepMoveCursor3`), the cart's way.
function M:noteFiled(index, action)
  self.filed = self.filed or {}
  self.filed[index] = { action = action, command = self.commandIndex }
  self:markActed(index)
  if self.pendingItem then
    self.pendingItems = self.pendingItems or {}
    self.pendingItems[index] = { id = self.pendingItem, slot = self.pendingItemSlot }
    self.pendingItem, self.pendingItemSlot = nil, nil
  end
end

-- A command the referee turned down: the seat keeps its menu, opened where the
-- cart leaves it -- the move list behind a refused move (its selection script
-- returns to HandleInputChooseMove), the party list behind a refused switch
-- or a refused medicine (the party menu's message, then the menu again), the
-- bag behind an item it never asked a monster for -- with the transport's
-- line in front of it.  A gate on the way (the PP line) has already said why
-- and where it goes back to.  Nothing was filed, so the other seat is never
-- asked.
function M:refuseOwn(index, action)
  self.mine = index
  if self.phase == "messages" then return false end
  local back = "move"
  if action.kind == "switch" then
    back = "switch"
  elseif action.kind == "run" then
    -- A facility forfeit the referee would not take: the action menu again.
    back = "choose"
  elseif action.kind == "item" then
    local effect = Sheet3.itemEffect(tonumber(action.item))
    back = (effect and (effect.needsMove or effect.needsParty or effect.faintedOnly))
      and "item_party" or "item"
  end
  local line = type(self.transport) == "table" and self.transport.refusal or nil
  if type(line) == "string" and line ~= "" then
    self:say(line)
    self.phase = "messages"
    self.after = back
  else
    self.phase = back
  end
  return false
end

-- B on mon 2's command menu: mon 1's command is taken back from the referee
-- (its `cancel`, which unfiles the seat's choice and frees the monster or the
-- item it had claimed) and mon 1's menu reopens where it was left (pret
-- battle_controller_player.c:286; the engine's ui.lua handle_double_input /
-- D.cancelPartner).  Two things keep it shut, both the cart's: no command of
-- ours ahead (mon 1 was answered for, or has nobody standing -- `absent[0]`),
-- and a bag item that is not a ball -- a medicine already taken out of the
-- bag, which the cart cannot put back (it refunds balls only,
-- ITEM_PREMIER_BALL and below).
function M:cancelPartner()
  local own = self.ownSlots
  for back = (self.chooser or 1) - 1, 1, -1 do
    local index = own[back]
    local filed = self.filed and self.filed[index]
    if filed then
      local action = filed.action or {}
      if action.kind == "item" then
        local effect = Sheet3.itemEffect(tonumber(action.item))
        if not (effect and effect.ball) then return false end
      end
      if not self:sendMediatedChoice({ kind = "cancel", slot = index }) then return false end
      -- Applied now rather than on the referee's `unchose`, which lands on the
      -- next pump: the menu reopening this frame reads both (`ownSeatOwes`).
      self.filed[index] = nil
      self:unmarkActed(index)
      if self.pendingItems then self.pendingItems[index] = nil end
      self.mine, self.chooser = index, back
      self:openSeatMenu()
      self.commandIndex = filed.command or 1
      return true
    end
  end
  return false
end

-- ------- when the screen and the referee disagree

-- Has this screen nothing to show and nothing to ask -- every answer it owed
-- is in, and it is waiting on the referee?  src/SoloBattle.lua's backstop
-- reads it (M:_backstop3): true for seconds on end while the referee waits on
-- one of our seats is the two disagreeing about who owes, which no deadline
-- would ever end (a solo fight has no choice clock, and a trainer's RUN is
-- refused).
function M:waitingOnReferee()
  if not self.soloDouble or self.result or self.finished then return false end
  if self.phase ~= "wait" or self.replacing or self.runAsk then return false end
  if self.shown ~= nil or #(self.messages or {}) > 0 then return false end
  return true
end

-- ...and the backstop's first answer: own seat `field` (the referee's field
-- slot, as a choice names it) is asked again -- its replacement picker when
-- the referee wants a monster for it (`replace`), else its command menu, with
-- anything this screen still believes it filed for it forgotten.  False when
-- there is nothing to ask with (an empty bench, nobody standing), and the
-- caller has the referee pick instead.
function M:reopenOwed(field, replace)
  if not self.ownSlots or self.result then return false end
  local index = (self.medSlots or {})[tonumber(field)]
  if not self:isMine(index) then return false end
  local slot = self.sim and self.sim:slot(index)
  if not slot then return false end
  if self.filed then self.filed[index] = nil end
  if self.pendingItems then self.pendingItems[index] = nil end
  self:unmarkActed(index)
  if replace then
    if #self:benchOf(slot) == 0 then return false end
    slot.awaiting = true
    self:queueReplace(index)
    return true
  end
  if self.sim:isDown(slot) then return false end
  for pos, at in ipairs(self.ownSlots) do
    if at == index then self.chooser = pos end
  end
  self.mine = index
  self:openSeatMenu()
  return true
end

-- ------- one party, two seats

-- What the other seat of a shared party holds: the monster standing there
-- ("battle") and the one it has picked this turn -- a filed switch, or a
-- replacement already sent ("selected").  pret party_menu.c:5934 (the
-- engine's commands.lua switchError): the partner battler's party index
-- unless it is absent, then gBattleStruct->monToSwitchIntoId of the partner.
function M:siblingTaken(slot)
  local own = self.ownSlots
  if not (own and type(slot) == "table") then return nil end
  local taken
  for _, index in ipairs(own) do
    if index ~= slot.index then
      local other = self.sim and self.sim:slot(index)
      if other and other.party == slot.party then
        taken = taken or {}
        if other.battler and other.active and not self.sim:isDown(other) then
          taken[other.active] = "battle"
        end
        local filed = self.filed and self.filed[index]
        local action = filed and filed.action
        if action and action.kind == "switch" and action.index then
          taken[action.index] = taken[action.index] or "selected"
        end
        local claim = self.claims and self.claims[index]
        if claim then taken[claim] = taken[claim] or "selected" end
      end
    end
  end
  return taken
end

-- One of the cart's party-menu lines, out of the player's own text pack
-- (EvolveFx's gen3Text pattern), or nil without it.
local function partyMenuText3(key, name)
  local RomText = Gen3.engine("src.core.game3.rom_text")
  if not (RomText and type(RomText.ascii) == "function") then return nil end
  local ok, text = pcall(RomText.ascii, key, { stringVars = { name } })
  if not ok or type(text) ~= "string" then return nil end
  text = Gen3.cleanText(text)
  if text == "" then return nil end
  return text
end

-- Why seat `index` may not send out party member `partyIndex`, in the cart's
-- words, or nil when it may: a monster already on the field -- its own, or
-- the other seat's -- is gText_PkmnAlreadyInBattle, the other seat's pick
-- gText_PkmnAlreadySelected (pret party_menu.c:5916, the engine's
-- commands.lua switchError).  A fainted pick or an egg is not this screen's
-- to word: the bench never lists one, and the referee refuses it.  A seat
-- with nobody standing in it holds nobody "in battle" (the cart skips an
-- absent battler's party index).
function M:switchRefusal(index, partyIndex)
  if not self.ownSlots then return nil end
  local slot = self.sim and self.sim:slot(index)
  local mon = slot and slot.party and slot.party[partyIndex]
  if type(mon) ~= "table" or (mon.hp or 0) <= 0 then return nil end
  local why
  if partyIndex == slot.active and not self.sim:isDown(slot) then
    why = "battle"
  else
    why = (self:siblingTaken(slot) or {})[partyIndex]
  end
  if not why then return nil end
  local name = Sheet3.displayName(mon, tonumber(mon.species or mon.speciesId))
  if why == "battle" then
    return partyMenuText3("gText_PkmnAlreadyInBattle", name)
      or (tostring(name) .. " is already\nin battle!")
  end
  return partyMenuText3("gText_PkmnAlreadySelected", name)
    or (tostring(name) .. " has already\nbeen selected.")
end

-- ------- a replacement per seat

-- A seat of ours the referee has asked for a monster (a `choose` row): queued
-- in the order asked -- battler order, pret HandleFaintedMonActions -- and the
-- picker opened on the first.
function M:queueReplace(index)
  local queue = self.replaceQueue or {}
  self.replaceQueue = queue
  for _, at in ipairs(queue) do
    if at == index then return end
  end
  queue[#queue + 1] = index
  if not self.replacing or self.mine ~= queue[1] then self.switchIndex = 1 end
  self.mine = queue[1]
  self.replacing = true
end

-- That seat is answered (or its send-out has landed): off the queue, and the
-- picker moves on to the next seat asked, or comes down.
function M:dropReplace(index)
  local queue = self.replaceQueue
  if not queue then return end
  for i = #queue, 1, -1 do
    if queue[i] == index then table.remove(queue, i) end
  end
  if #queue == 0 then
    self.replaceQueue = nil
    self.replacing = nil
    return
  end
  if self.mine ~= queue[1] then
    self.mine = queue[1]
    self.switchIndex = 1
  end
  self.replacing = true
end

-- `updateReplace` for a solo double: the seat at the head of the queue picks,
-- from a bench that leaves out the other seat's monster and its pick; the
-- pick goes out at once, naming the seat, and is held as that seat's claim so
-- the next seat asked cannot take it too.  Cannot be cancelled, as ever.
function M:updateReplaceOwn(input)
  local index = self.mine
  local slot = self.sim and self.sim:slot(index)
  local bench = slot and self:benchOf(slot) or {}
  if #bench == 0 then
    self:dropReplace(index)
    return
  end
  self.switchIndex = math.min(self.switchIndex or 1, #bench)
  local moved = listPress(self.switchIndex, #bench, input)
  if moved then
    self.switchIndex = moved
  elseif input:wasPressed("a") then
    local pick = bench[self.switchIndex].index
    if not self:sendMediatedChoice({ kind = "switch", index = pick, slot = index }) then
      return
    end
    self.claims = self.claims or {}
    self.claims[index] = pick
    self:dropReplace(index)
    -- Every owing seat has answered: the referee sends them out behind its
    -- next `turn`, and nothing is asked until that batch has played.
    if not self.replacing then self.phase = "wait" end
  end
end

-- ------- one bag, two seats

-- The referee took one of our seats' bag uses: that seat's pending item is the
-- one to spend (`confirmMediatedItem`, through co-op's one-item fields) -- and
-- a REVIVE's monster is back on its feet (`reviveOwn3`).
function M:confirmOwnItem(index, itemId, amount)
  local held = self.pendingItems and self.pendingItems[index]
  if not held then return false end
  self.pendingItems[index] = nil
  self.pendingItem, self.pendingItemSlot = held.id, held.slot
  local same = itemId == nil or tonumber(itemId) == tonumber(held.id)
  local ok = self:confirmMediatedItem(itemId, amount)
  if same then self:reviveOwn3(held.id, held.slot) end
  return ok
end

-- A REVIVE of ours the referee has just used (its `item` event names our seat):
-- the monster it was used on stands again at the referee's own numbers
-- (Battle:_useItem: half its HP, at least 1, or all of it, and no status),
-- written onto the live party mon -- the referee says nothing else about a
-- monster on the bench, and the bench, the replacement picker and the
-- send-out all read that HP.  It is no longer standing where it fell: a seat
-- it fainted on keeps it as its battler, and that seat stays empty until the
-- referee sends somebody into it (pret's absent battler, which the engine's
-- refreshAbsent fills at the turn's end), so the battler goes.  Anything that
-- is not a revive, or a monster that is up already, is left alone.
function M:reviveOwn3(itemId, partyIndex)
  local effect = Sheet3.itemEffect(tonumber(itemId))
  local revive = effect and type(effect.sim) == "table" and effect.sim.revive or nil
  if not revive then return false end
  local first = self.sim and self.sim:slot(self.ownSlots[1])
  local mon = first and first.party and first.party[tonumber(partyIndex) or 0]
  if type(mon) ~= "table" or (tonumber(mon.hp) or 0) > 0 then return false end
  local maxHp = math.max(1, math.floor(tonumber(mon.maxHp) or 1))
  local hp = (revive == "full") and maxHp or math.max(1, math.floor(maxHp / 2))
  Sheet3.applyToMon(mon, { hp = hp })
  self:benchFallen3(mon)
  return true
end

-- A monster back on its feet is benched, not standing where it fell: off any
-- seat of its side that still holds it as its fainted battler.
function M:benchFallen3(mon)
  for _, seat in ipairs((self.sim and self.sim.slots) or {}) do
    if seat.battler and seat.battler.mon == mon then seat.battler = nil end
  end
end

-- The referee's HP for a party member that is not standing: a medicine used on
-- the bench, ours or a teammate's.  One that was down is a REVIVE's: its
-- status went with the faint, and the seat it fell on stops holding it as its
-- fainted battler -- a teammate's last monster, whose player is asked to send
-- it out next.
function M:healBenched(index, partyAt, hp)
  local slot = self.sim and self.sim:slot(index)
  local mon = slot and slot.party and slot.party[partyAt]
  if type(mon) ~= "table" then return false end
  local revived = (tonumber(mon.hp) or 0) <= 0 and hp > 0
  if revived then
    mon.status = nil
    self:benchFallen3(mon)
  end
  if self.gen3 then
    -- applyToMon reads a sheet with no status as a cure, so it is said again.
    Sheet3.applyToMon(mon, { hp = hp, status = mon.status })
  else
    mon.hp = hp
  end
  return true
end

-- A referee `send` naming a monster this screen has at 0 HP while the event
-- says it stands (`hp`): the referee never fields a fainted monster, so it is
-- one revived since -- a REVIVE this screen did not see the end of, or the
-- trainer's -- and the send's own HP and status are the truth, written before
-- the stamp is read (`medStampIndex` refuses a fainted pick, and the field
-- would leave the seat empty rather than put it out).  A solo double only.
function M:reviveSent3(index, slot, msg)
  local hp = tonumber(msg.hp)
  local at = tonumber(msg.mon)
  if not (hp and hp > 0 and at) then return false end
  at = math.floor(at) + 1
  if self:isMine(index) then at = self:medPartySlot(at) end
  local mon = at and (slot.party or {})[at]
  if type(mon) ~= "table" or (tonumber(mon.hp) or 0) > 0 then return false end
  Sheet3.applyToMon(mon, { hp = hp, status = msg.status })
  self:benchFallen3(mon)
  return true
end

-- The bag as the seat choosing now sees it: an item the other seat has filed
-- (`pendingItems`, until the referee's `item` spends it or a `cancel` gives it
-- back) is already out of it -- the cart takes a medicine out when it is
-- chosen, and the referee's Battle:_bagHas holds it back from the sibling
-- likewise -- so two seats and one POTION is one POTION.  A flute is never
-- spent and never held back.
function M:holdBackItems3(list)
  local held = {}
  for index, entry in pairs(self.pendingItems or {}) do
    local id = index ~= self.mine and tonumber(entry.id) or nil
    if id then held[id] = (held[id] or 0) + 1 end
  end
  for i = #list, 1, -1 do
    local item = list[i]
    local n = held[tonumber(item.id)]
    if n and not (item.effect and item.effect.noConsume) then
      item.count = (item.count or 0) - n
      if item.count <= 0 then table.remove(list, i) end
    end
  end
  return list
end

-- ------- the opening

-- A send-out line in the cart's words (STRINGID_INTROSENDOUT; the engine's
-- battle_text.lua special(1) and intro_seq.lua sendOutText): the trainer's
-- "<TRAINER> sent out X and Y!" and our "Go! X and Y!" when two came out, the
-- one-monster lines when one did.  The sentence of the player's own text
-- pack; this screen's spelling of it only without one.
function M:sendOutLine3(side, names)
  local two = #names >= 2
  local t = type(self.trainer) == "table" and self.trainer or {}
  local player = Gen3.player()
  local fill = {
    side = (side == "a") and 0 or 1,
    double = two or nil,
    trainer = true,
    playerName = player and player.name or nil,
    trainer1Class = t.className or t.trainerClassName or t.trainerClass,
    trainer1Name = t.trainerName or t.name,
  }
  if side == "a" then
    fill.playerMon1, fill.playerMon2 = names[1], names[2]
  else
    fill.opponentMon1, fill.opponentMon2 = names[1], names[2]
  end
  -- Two trainers, or a partner beside us: the cart's own two-trainer lines
  -- (pret battle_message.c:2040 sText_InGamePartnerSentOutZGoN -- "STEVEN
  -- sent out METANG! Go, X!", the partner's battler 2 named first -- and
  -- :2058 sText_TwoTrainersSentPkmn, one page per trainer).  `names` is in
  -- slot order: ours first, the partner's second; the first trainer's
  -- battler 1, the second's battler 3.
  local pair, partner = self.pair3, self.partner3
  if two and ((side == "a" and partner) or (side == "b" and pair)) then
    local both = self:trainerFill3()
    for k, v in pairs(both) do if fill[k] == nil then fill[k] = v end end
    if side == "a" then fill.twoOpponents = nil end
  end
  local text = Gen3.battleText("STRINGID_INTROSENDOUT", fill)
  if text then return text end
  if side == "a" then
    if two and partner then
      return ("%s sent\nout %s!\nGo, %s!"):format(partner.label, names[2], names[1])
    end
    if two then return ("Go! %s and\n%s!"):format(names[1], names[2]) end
    return ("Go! %s!"):format(names[1])
  end
  if two and pair then
    return ("%s sent\nout %s!\n\n%s sent\nout %s!"):format(pair.labelA, names[1],
      pair.labelB, names[2])
  end
  local who = self:trainerIntroName()
  if two then return ("%s sent\nout %s and %s!"):format(who, names[1], names[2]) end
  return ("%s sent out\n%s!"):format(who, names[1])
end

-- The referee's four opening sends, laid out the cart's way (pret
-- battle_controllers / the engine's intro_seq.lua build_trainer for a
-- double): the trainer's line and its monsters, then ours and our monsters --
-- where the referee sends side a first.  Placed where the first of them stood
-- in the batch, so a switch-in ability (Intimidate, Drizzle) still follows
-- the arrivals that cause it.
function M:composeIntro3()
  self.soloIntro3 = nil
  local pending = self.medPending or {}
  local at, foes, allies, kept = nil, {}, {}, {}
  for _, row in ipairs(pending) do
    if type(row) == "table" and row.kind == "introsend" then
      at = at or (#kept + 1)
      if self:foeSide(row.slot) then foes[#foes + 1] = row else allies[#allies + 1] = row end
    else
      kept[#kept + 1] = row
    end
  end
  if not at then return false end
  local function bySlot(a, b) return a.slot < b.slot end
  table.sort(foes, bySlot)
  table.sort(allies, bySlot)
  local rows = {}
  local function side(list, which)
    if #list == 0 then return end
    local names = {}
    for i, row in ipairs(list) do names[i] = row.name end
    -- A page of its own per paragraph: the two trainers' line is two (the
    -- printer's `\p`, a blank line once Gen3.battleText has cleaned it), and
    -- an event's line is paged by width alone, blank row and all.
    local line = self:sendOutLine3(which, names)
    for part in (tostring(line) .. "\n\n"):gmatch("(.-)\n%s*\n%s*") do
      if part ~= "" then rows[#rows + 1] = { kind = "msg", text = part } end
    end
    -- The arrivals in the order they come out: on the GBA page a partner's
    -- before ours -- his controller sends after 24 frames, ours after 31
    -- (`revealAt3`) -- the line still naming them in slot order.
    if which == "a" and self.partner3 and self:slidesOnPage3() then
      local partnerFirst = {}
      for _, row in ipairs(list) do
        if self:isPartnerSeat3(row.slot) then partnerFirst[#partnerFirst + 1] = row end
      end
      for _, row in ipairs(list) do
        if not self:isPartnerSeat3(row.slot) then partnerFirst[#partnerFirst + 1] = row end
      end
      list = partnerFirst
    end
    for _, row in ipairs(list) do
      if row.index then
        rows[#rows + 1] = { kind = "send", slot = row.slot, index = row.index,
                            confused = row.confused }
      end
    end
  end
  side(foes, "b")
  side(allies, "a")
  for i = #rows, 1, -1 do table.insert(kept, at, rows[i]) end
  self.medPending = kept
  return true
end

-- ------- two trainers, and a partner
--
-- Emerald's other doubles, on the same screen (newSoloDouble's `trainerB` /
-- `partner` options): two trainers who spotted the player together (pret
-- BATTLE_TYPE_TWO_OPPONENTS, battle_setup.c:1273), and Steven's multi in the
-- Space Center, where a partner the player does not command fights beside
-- them against MAXIE and TABITHA (BATTLE_TYPE_INGAME_PARTNER,
-- battle_tower.c:2122).  What changes is who is named and who is drawn:
-- every line, figure, pic and plate is the cart's for the trainer behind
-- that seat.  The referee, the brains and the ending's money are the
-- caller's (src/SoloBattle.lua and its kinds).

-- Is this seat a solo double's partner's (the NPC on our side)?
function M:isPartnerSeat3(index)
  local partner = self.partner3
  return partner ~= nil and index ~= nil and index == partner.slot
end

-- The computer trainer behind a solo double's seat, { key, trainer, label }:
-- "partner" for the partner's seat, "b" for a pair's second trainer (slot
-- 4), "a" for every other trainer seat (the first trainer, a lone trainer's
-- two); nil for the player's own seats and off a solo double.
function M:seatTrainer3(index)
  if not self.soloDouble or index == nil then return nil end
  if self:isPartnerSeat3(index) then
    local partner = self.partner3
    return { key = "partner", trainer = partner.trainer, label = partner.label }
  end
  if not self:foeSide(index) then return nil end
  local pair = self.pair3
  if pair and index == pair.slotB then
    return { key = "b", trainer = pair.b, label = pair.labelB }
  end
  return { key = "a", trainer = type(self.trainer) == "table" and self.trainer or {},
           label = self:trainerIntroName() }
end

-- The owner tag a seat's plate carries (Battlefield.plateModel `owner`):
-- each of a pair's seats its own trainer, the partner's seat the partner --
-- by name, the word the trainer's roster chip shows ("MIA"), else its label.
-- nil wherever one trainer stands behind a whole side.
function M:seatOwnerLabel3(index)
  if not (self.pair3 or self.partner3) then return nil end
  local who = self:seatTrainer3(index)
  if not who then return nil end
  if not (who.key == "partner" or self.pair3) then return nil end
  local name = type(who.trainer) == "table" and (who.trainer.name or who.trainer.trainerName) or nil
  if type(name) == "string" and name ~= "" then return name end
  return who.label
end

local function trainerClass3(t)
  return t.className or t.trainerClassName or t.trainerClass
end

local function trainerName3(t)
  return t.trainerName or t.name
end

-- The battle-text fill for this fight's trainers, the engine's own spelling
-- of it (battle/adapter.lua Adapter.fill): the first trainer's class and
-- name; for a pair, `twoOpponents` and the second's (pret
-- battle_message.c:2673 B_TXT_TRAINER2_CLASS / _NAME / _LOSE_TEXT); beside a
-- partner, `inGamePartner` and his (:2725 B_TXT_PARTNER_CLASS / _NAME).
function M:trainerFill3()
  local t = type(self.trainer) == "table" and self.trainer or {}
  local player = Gen3.player()
  local fill = {
    trainer = true,
    playerName = player and player.name or nil,
    trainer1Class = trainerClass3(t),
    trainer1Name = trainerName3(t),
    trainer1LoseText = t.defeatText,
  }
  local pair = self.pair3
  if pair then
    fill.twoOpponents = true
    fill.trainer2Class = trainerClass3(pair.b)
    fill.trainer2Name = trainerName3(pair.b)
    fill.trainer2LoseText = pair.b.defeatText
  end
  local partner = self.partner3
  if partner then
    fill.inGamePartner = true
    fill.partnerClass = trainerClass3(partner.trainer)
    fill.partnerName = trainerName3(partner.trainer) or partner.label
  end
  return fill
end

-- The opening line (`enter`), in the cart's words out of the player's own
-- text pack (STRINGID_INTROMSG with the trainer fill; pret
-- battle_message.c:2015): a lone trainer's sText_Trainer1WantsToBattle,
-- "<CLASS> <NAME>\nwould like to battle!", and a pair's two at once
-- (sText_TwoTrainersWantToBattle -- the two trainers, and Steven's two,
-- INGAME_PARTNER), each with the cart's own line breaks and its `\p` a page
-- of its own (`say`).  This screen's sentence without the text pack.  Off a
-- solo double -- a co-op trainer fight on Gen 3 -- the screen's sentence, as
-- it always was.
function M:openingLine3()
  local pair = self.soloDouble and self.pair3 or nil
  if pair then
    return Gen3.battleText("STRINGID_INTROMSG", self:trainerFill3())
      or ("%s and\n%s\nwant to battle!"):format(pair.labelA, pair.labelB)
  end
  local text = self.soloDouble and Gen3.battleText("STRINGID_INTROMSG", self:trainerFill3()) or nil
  return text or ("%s\nwould like to battle!"):format(self:trainerIntroName())
end

-- A solo double's trainer replacement send-out, in the cart's words
-- (STRINGID_SWITCHINMON, pret battle_message.c:2141, the battler that is
-- coming out -- slot 3 battler 1, slot 4 battler 3): a pair's in its own
-- trainer's name (TWO_OPPONENTS -- battler 1 sText_Trainer1SentOutPkmn2,
-- battler 3 sText_Trainer2SentOutPkmn), a lone trainer's in its own whichever
-- seat it fills (sText_Trainer1SentOutPkmn2, "<CLASS> <NAME> sent\nout X!").
-- Without the text pack, the screen's spelling of it; nil for every other seat
-- and fight (the caller's line).
function M:foeSendLine3(index, name)
  if not (self.soloDouble and self:foeSide(index)) then return nil end
  local pair = self.pair3
  local fill = self:trainerFill3()
  fill.side, fill.double = 1, true
  fill.switchBattler = (index == (pair and pair.slotB or 4)) and 3 or 1
  fill.buff1 = name
  local text = Gen3.battleText("STRINGID_SWITCHINMON", fill)
  if text then return text end
  local label = self:trainerIntroName()
  if pair then label = (index == pair.slotB) and pair.labelB or pair.labelA end
  return ("%s sent out\n%s!"):format(label, tostring(name))
end

-- A line said with one of the trainers on the field (the classic page draws
-- it where the cart slides a trainer back in, `gen3Figures3`): "a" / "b" for
-- a pair's two, the first trainer for a lone one; nil takes it off.  The
-- trainer comes in with the line's first page (pret trainerslidein then
-- printstring) and stays for the rest of the ending unless another call
-- moves it; with no line it comes in as the queue reaches it.  For the
-- ending's after-words src/SoloBattle.lua and its kinds say
-- (`sayPairDefeated3`).
function M:sayTrainer3(which, text)
  if not self.soloDouble then return false end
  if which ~= nil and which ~= "a" and which ~= "b" then which = "a" end
  local before = #self.messages
  if type(text) == "string" and text ~= "" then self:say(text) end
  local first = self.messages[before + 1]
  if first == nil then
    self.messages[#self.messages + 1] = {
      act = function(battle) battle.endTrainer3 = which end,
    }
    return true
  end
  if type(first) ~= "table" then
    first = { text = first }
    self.messages[before + 1] = first
  end
  first.trainer3 = which or false
  return true
end

-- A pair's defeat, in the cart's order (pret data/battle_scripts_1.s:2920
-- BattleScript_LocalTrainerBattleWon, TWO_OPPONENTS): "<A> and <B> were
-- defeated!" (STRINGID_TWOENEMIESDEFEATED), the first trainer slides in and
-- says its lose text, slides out, the second slides in and says its own
-- (trainerslidein BS_ATTACKER / trainerslideout B_POSITION_OPPONENT_LEFT /
-- trainerslidein BS_FAINTED).  The prize line that follows is the caller's
-- (the two trainers' money summed, battle_script_commands.c:5624).  False
-- off a pair: a lone trainer's ending is src/SoloBattle.lua's own lines, its
-- trainer sliding in for its speech by itself (`slideInForSpeech3`).
function M:sayPairDefeated3()
  local pair = self.soloDouble and self.pair3 or nil
  if not pair then return false end
  self:say(Gen3.battleText("STRINGID_TWOENEMIESDEFEATED", self:trainerFill3())
    or ("%s and\n%s\nwere defeated!"):format(pair.labelA, pair.labelB))
  local loseA = pair.a.defeatText
  local loseB = pair.b.defeatText
  self:sayTrainer3("a", type(loseA) == "string" and loseA or nil)
  self:sayTrainer3("b", type(loseB) == "string" and loseB or nil)
  return true
end

-- Where the cart stands this fight's trainers on the GBA page, in page
-- pixels (centres): a pair's two at the intro -- the first trainer's battler
-- 1 at x 200, the second's battler 3 at x 152 (pret
-- battle_controller_opponent.c:1296 OpponentHandleDrawTrainerPic, MULTI |
-- TWO_OPPONENTS by flank), the y the page's lone trainer uses -- and the one
-- sliding back in for its lose text at x 208 (:1382 OpponentHandleTrainerSlide,
-- 176 + 32); the player's and the partner's backs before anybody of ours is
-- out -- the player's battler 0 at x 32 (battle_controller_player.c:2297, a
-- multi's left flank), the partner's battler 2 at x 90
-- (battle_controller_player_partner.c:1301, Steven's back pic), on the
-- page's back-pic row.
M.PAIR_PIC_X3 = { a = 200, b = 152 }
M.END_PIC_X3 = 208
M.MULTI_BACK_X3 = { player = 32, partner = 90 }

-- A partner who is not Steven has no back pic, and the cart draws both of our
-- trainers by their FRONT pics instead (pret battle_controller_player.c:2304
-- PlayerHandleDrawTrainerPic's INGAME_PARTNER arm and
-- battle_controller_player_partner.c:1309): the partner's at x 32, the
-- player's own (PlayerGenderToFrontTrainerPicId) at x 90, both hFlip'd, at
-- y (8 - size) * 4 + 80 moved down by y2 = 48.  That is low: the message box
-- (BG0, priority 0) covers the battle sprites (OAM priority 2,
-- gOamData_BattleSpritePlayerSide), so only what stands above the box's top
-- shows -- the page crops them there (`clipY`).  The page centres every front
-- pic on its spot (ui.lua draw_enemy_trainer), so the size term is 8's.
M.MULTI_FRONT_X3 = { partner = 32, player = 90 }
M.MULTI_FRONT_Y3 = 80 + 48

-- ------- the trainers' two slides on the GBA double page
--
-- The single screen's GBA page has both of the cart's trainer slides
-- (MediatedBattle `queueIntroSlide3` / `queueSlideOut3`); this is the double
-- page's, on the same numbers (Mediated.INTRO_UNLOCK3 / INTRO_SLIDE_PX3 /
-- INTRO_SLIDE_STEP3, Mediated.SLIDE_OUT3, Mediated.THROW_POSE3 /
-- THROW_NUDGE3) and the doubles' own differences, all pret's:
--
--   * the opening slide.  BattleIntroDrawTrainersOrMonsSprites (pokeemerald
--     battle_main.c:3393, pokefirered :2555) draws the player-left battler's
--     trainer, the opponent-left's, and in a MULTI the right flanks' too, in
--     TWO_OPPONENTS the second foe trainer: every trainer of ours in from the
--     right (PlayerHandleDrawTrainerPic / PlayerPartnerHandleDrawTrainerPic,
--     x2 = DISPLAY_WIDTH, -2 a frame), every foe trainer in from the left
--     (OpponentHandleDrawTrainerPic, x2 = -DISPLAY_WIDTH, +2), each at its own
--     place -- the lone trainer at 176, a pair at 200 / 152, our back at 80, a
--     multi's at 32 / 90 (`gen3Figures3`) -- all held until the background's
--     unlock (SpriteCB_TrainerSlideIn reads gIntroSlideFlags).  No healthbox
--     until a monster is out (Intro_TryShinyAnimShowHealthbox), and the
--     opening line waits for the sprites.
--   * the send-out slide.  "<TRAINER> sent out X and Y!" prints, then
--     BattleIntroOpponent1SendsOutMonAnimation sends the foe-left trainer off
--     to x 280 over 35 frames (OpponentHandleIntroTrainerBallThrow) with its
--     monsters out at once (Task_StartSendOutAnim: a lone trainer's double
--     sends BOTH, pokeemerald battle_controller_opponent.c:1897; in a MULTI or
--     TWO_OPPONENTS each trainer its own) -- and, in those, the second trainer
--     one main-loop frame later (BattleIntroOpponent2SendsOutMonAnimation
--     waits for nothing, battle_main.c:3610).  Then "Go! X and Y!" and ours:
--     the player off to x -40 over 50 frames playing its throw
--     (PlayerHandleIntroTrainerBallThrow :2931), both of ours out 31 frames in
--     (Task_StartSendOutAnim :2978, BIT_FLANK) -- in a MULTI only the player's,
--     the partner leaving a frame later (BattleIntroPlayer2SendsOut
--     MonAnimation :3740) on the same 50 frames to -40 and sending its own
--     after 24 (battle_controller_player_partner.c:1777 / :1818) -- so the
--     partner's monster is out before ours.  FireRed's player steps through
--     its throw's offsets as it goes (MediatedBattle's slideOut3 row has why);
--     every Emerald back pic -- BRENDAN, MAY, STEVEN (back_pic_anims.h
--     sAnimCmd_May_Steven_1) -- plays its throw where it stands.
--   * a wild double is not this page's: pret slides both wild monsters in
--     with the opening (OpponentHandleLoadMonSprite, x2 = -DISPLAY_WIDTH),
--     but no FireRed / LeafGreen / Emerald map starts a wild double, and
--     src/SoloBattle.lua opens this screen for trainers and facility kinds
--     alone (`_doubleScreen3`).
--
-- The arena stands its figures on their edges from the start and has none of
-- this; Red and Gold have no GBA page.
M.PARTNER_SEND_AT3 = 24
M.SECOND_THROW_LAG3 = 1

-- Does this screen play the cart's trainer slides?  The solo double's GBA page.
function M:slidesOnPage3()
  return self.gen3 == true and self.soloDouble == true and not self:usesBattlefield()
end

-- The opening slide, ahead of the opening line (the cart's line waits for the
-- sprites, CompleteOnBattlerSpriteCallbackDummy).  Every figure stands a full
-- screen off its place until the row plays (`introPending3`).
function M:queueIntroSlide3()
  if not self:slidesOnPage3() then return false end
  self.messages = self.messages or {}
  table.insert(self.messages, 1, { slide3 = "in" })
  self.introPending3 = true
  return true
end

-- The send-out slide in front of an opening arrival (`playEvents`' send arm,
-- ahead of the arrival's `swap`): the side's trainer leaving, once, and -- on
-- our side -- the hold until this arrival's own frame (`revealAt3`).  Only
-- an opening arrival: one still under the opening's `introHide`.
function M:queueSlideOut3(index)
  if not self:slidesOnPage3() or index == nil then return false end
  if not (self.introHide and self.introHide[index]) then return false end
  self.messages = self.messages or {}
  if self:foeSide(index) then
    if self.foeSlideQueued3 then
      -- A pair's second trainer leaves a frame behind the first and sends
      -- its own monster as it goes (BattleIntroOpponent2SendsOutMon
      -- Animation): that arrival a frame later.  A lone trainer's second
      -- monster comes out with its first.
      local pair = self.pair3
      if not (pair and index == pair.slotB) then return false end
      self.messages[#self.messages + 1] = { slide3 = "until", side = "foe", at = M.SECOND_THROW_LAG3 }
      return true
    end
    if not self.showEnemyTrainer then return false end
    self.foeSlideQueued3 = true
    self.messages[#self.messages + 1] = { slide3 = "out", side = "foe" }
    return true
  end
  local at = self:revealAt3(index)
  if not self.allySlideQueued3 then
    self.allySlideQueued3 = true
    self.messages[#self.messages + 1] = { slide3 = "out", side = "ally", at = at }
  elseif at > (self.allySlideAt3 or 0) then
    -- A later arrival of ours (a multi's player after the partner's) holds
    -- until its own frame; one due with the last (a lone double's second,
    -- BIT_FLANK) comes out with it, in the same frame.
    self.messages[#self.messages + 1] = { slide3 = "until", side = "ally", at = at }
  else
    return false
  end
  self.allySlideAt3 = at
  return true
end

-- The frame of our slide an arrival of ours comes out on: the partner's
-- after its 24 (a frame behind ours), ours -- either of a lone double's, both
-- sent together -- after 31.
function M:revealAt3(index)
  if self:isPartnerSeat3(index) then return M.PARTNER_SEND_AT3 + M.SECOND_THROW_LAG3 end
  return Mediated.SLIDE_OUT3.ally.sendAt
end

-- A slide row reaching the head of the queue: its clock starts, and the
-- queue holds for what the cart holds -- the whole opening slide; our side
-- until its first arrival's frame, then until each later one's ("until").
-- The foe's holds nothing: its monsters come out with it (a pair's second a
-- frame behind, its own "until").
function M:startSlide3(row)
  local kind, frame = row.slide3, self.frame or 0
  if kind == "in" then
    self.introPending3 = nil
    self.introSlide3 = { frame = frame, row = row }
    return self:holdSlide3(row, Mediated.INTRO_UNLOCK3
      + Mediated.INTRO_SLIDE_PX3 / Mediated.INTRO_SLIDE_STEP3)
  end
  if kind == "out" and row.side == "foe" then
    self.showEnemyTrainer = nil
    self.foeSlide3 = frame
    return true
  end
  if kind == "out" then
    self.allySlide3 = frame
    return self:holdSlide3(row, row.at)
  end
  if kind == "until" then
    local start
    if row.side == "foe" then start = self.foeSlide3 else start = self.allySlide3 end
    if not start then return false end
    return self:holdSlide3(row, (tonumber(row.at) or 0) - (frame - start))
  end
  return false
end

-- Hold the queue `frames` frames on this row (an animation's hold: the line on
-- screen stays, B skips it).
function M:holdSlide3(row, frames)
  frames = tonumber(frames) or 0
  if frames <= 0 then return false end
  self.anim = row
  self.animPlayer = nil
  self.animHold = frames / 60
  self.animDwell = nil
  return true
end

-- How far off its place every sliding figure still is (px, 0 once there): a
-- full screen until the slide's row plays, then on the frame clock while that
-- row holds the queue, nothing once it has let go (MediatedBattle
-- `introSlideDx3`).
function M:introSlideDx3()
  if self.introPending3 then return Mediated.INTRO_SLIDE_PX3 end
  local slide = self.introSlide3
  if not slide then return 0 end
  if self.anim ~= slide.row then
    self.introSlide3 = nil
    return 0
  end
  local f = (self.frame or 0) - slide.frame
  if f < Mediated.INTRO_UNLOCK3 then return Mediated.INTRO_SLIDE_PX3 end
  local dx = Mediated.INTRO_SLIDE_PX3 - Mediated.INTRO_SLIDE_STEP3 * (f - Mediated.INTRO_UNLOCK3)
  if dx <= 0 then
    self.introSlide3 = nil
    return 0
  end
  return dx
end

-- Frames since `side`'s send-out slide began, or nil: never begun, or over --
-- the trainers gone for good (`foeGone3` / `allyGone3`), a frame after the
-- second thrower's own end.
function M:slideOutFrame3(side)
  local start
  if side == "foe" then start = self.foeSlide3 else start = self.allySlide3 end
  if not start then return nil end
  local f = (self.frame or 0) - start
  if f >= Mediated.SLIDE_OUT3[side].frames + M.SECOND_THROW_LAG3 then
    if side == "foe" then
      self.foeSlide3, self.foeGone3 = nil, true
    else
      self.allySlide3, self.allyGone3 = nil, true
    end
    return nil
  end
  return f
end

-- One leaving figure's offset from `from` toward `to` at frame `f` of its own
-- `frames` (StartAnimLinearTranslation: straight, even), 0 before it starts,
-- nil once it is off.  Pure.
function M.slideOutDx3(from, to, frames, f)
  f = tonumber(f) or 0
  frames = math.max(1, tonumber(frames) or 1)
  if f >= frames then return nil end
  return floor((to - from) * math.max(0, f) / frames + 0.5)
end

-- A back pic's throw at frame `f` of its slide (back_pic_anims.h anim 1,
-- Mediated.THROW_POSE3): its strip frame and -- FireRed's player alone, on
-- PlayerThrowBall_StartAnimLinearTranslation -- the nudge right of its place
-- (Mediated.THROW_NUDGE3).  Pure.
function M.throwPose3(pose, f, still)
  local steps = Mediated.THROW_POSE3[pose] or Mediated.THROW_POSE3.red
  f = math.max(0, tonumber(f) or 0)
  for i, step in ipairs(steps) do
    if f < step[2] then
      return step[1], (not still and Mediated.THROW_NUDGE3[i - 1]) or 0
    end
    f = f - step[2]
  end
  return 0, 0
end

-- This cart's back-pic throw: FireRed / LeafGreen's RED / LEAF ("red", walked
-- through its offsets), Emerald's ("rse", played in place).
local function throwPoseOf3()
  local family = Gen3.family and Gen3.family() or "frlg"
  if family == "rse" then return "rse", true end
  return "red", false
end

-- The figures the page draws over its field (`drawFigures3`): { kind =
-- "front", pic = TRAINER_PIC_*, x, y, who, flip?, clipY?, leaving? } and {
-- kind = "back", back = TRAINER_BACK_PIC_* index (a number, or the battle
-- profile's backPics key), x, y, who, frame?, leaving? }; nil when this fight
-- has none.  `flip` mirrors a front pic (the sprite's hFlip); `clipY` is the
-- page row nothing of it is drawn at or below (the message box over it);
-- `frame` is a back pic's strip frame (its throw); `leaving` marks a trainer
-- on its way off at the send-out, drawn over the monsters coming out.  `x`
-- is where it is drawn now, the slides' offsets included.  `double` is
-- gen3DoubleView's.
function M:gen3Figures3(double)
  if not self.soloDouble then return nil end
  local G = ClassicBattle.G3 or {}
  local out = {}
  local pair = self.pair3
  -- The GBA page's slides (`slidesOnPage3`): the opening's offset, foes in
  -- from the left and ours from the right, and each side's send-out slide.
  local slides = self:slidesOnPage3()
  local intro = slides and self:introSlideDx3() or 0
  local function front(t, x, who, leaving)
    local pic = type(t) == "table" and tonumber(t.trainerPic or t.pic) or nil
    if pic then
      out[#out + 1] = { kind = "front", pic = pic, x = x, y = G.TRAINER_Y or 40, who = who,
                        leaving = leaving }
    end
  end
  -- A foe trainer on its way off to x 280 at frame `f` of its own slide.
  local function leavingFoe(t, x, who, f)
    local spec = Mediated.SLIDE_OUT3.foe
    local dx = M.slideOutDx3(x, spec.to, spec.frames, f)
    if dx then front(t, x + dx, who, true) end
  end
  local foeOut = (slides and not self.endTrainer3) and self:slideOutFrame3("foe") or nil
  if foeOut then
    if pair then
      leavingFoe(pair.a, M.PAIR_PIC_X3.a, "a", foeOut)
      leavingFoe(pair.b, M.PAIR_PIC_X3.b, "b", foeOut - M.SECOND_THROW_LAG3)
    else
      leavingFoe(self.trainer, G.TRAINER_X or 176, "a", foeOut)
    end
  elseif pair and self.showEnemyTrainer then
    front(pair.a, M.PAIR_PIC_X3.a - intro, "a")
    front(pair.b, M.PAIR_PIC_X3.b - intro, "b")
  elseif self.endTrainer3 then
    local t = (self.endTrainer3 == "b" and pair) and pair.b or self.trainer
    front(t, M.END_PIC_X3, self.endTrainer3)
  end
  local partner = self.partner3
  local allyOut = slides and self:slideOutFrame3("ally") or nil
  if allyOut then
    -- Ours on the way off to x -40 (`slideOutFrame3`): the player's from the
    -- slide's first frame, the partner's a frame behind, each back pic in its
    -- throw (`throwPose3`; STEVEN's is Emerald's, played in place).
    local spec = Mediated.SLIDE_OUT3.ally
    local standing = partner and self:allyFigures3(G)
      or { { kind = "back", back = self:playerGender3(), x = G.PLAYER_BACK_X or 80,
             y = G.PLAYER_BACK_Y or 80, who = "player" } }
    for _, fig in ipairs(standing) do
      local f = (fig.who == "player") and allyOut or (allyOut - M.SECOND_THROW_LAG3)
      local dx = M.slideOutDx3(fig.x, spec.to, spec.frames, f)
      if dx then
        fig.x, fig.leaving = fig.x + dx, true
        if fig.kind == "back" then
          local pose, still = throwPoseOf3()
          if fig.who ~= "player" then pose, still = "rse", true end
          local frame, nudge = M.throwPose3(pose, f, still)
          fig.frame, fig.x = frame, fig.x + nudge
        end
        out[#out + 1] = fig
      end
    end
  elseif partner and not self.allyGone3 and self:alliesUnseen3(double) then
    for _, fig in ipairs(self:allyFigures3(G)) do
      fig.x = fig.x + intro
      out[#out + 1] = fig
    end
  end
  if #out == 0 then return nil end
  return out
end

-- The player's gender, the index of the player's back pic (TRAINER_BACK_PIC_*
-- 0 / 1 on either cart).
function M:playerGender3()
  local player = Gen3.player()
  return player and player.gender or 0
end

-- Our side's trainers where a multi stands them before anybody of ours is out:
-- Steven's and the player's backs, or a frontier partner's front pic and the
-- player's own (M.MULTI_BACK_X3 / M.MULTI_FRONT_X3 above).
function M:allyFigures3(G)
  local out = {}
  local partner = self.partner3
  if not partner then return out end
  local gender = self:playerGender3()
  local trainer = type(partner.trainer) == "table" and partner.trainer or {}
  local back = trainer.backPic or trainer.partnerBackPic
  if back ~= nil then
    -- Steven: both backs (the player's battler 0 on the left flank).
    local y = G.PLAYER_BACK_Y or 80
    out[#out + 1] = { kind = "back", back = gender, x = M.MULTI_BACK_X3.player, y = y,
                      who = "player" }
    out[#out + 1] = { kind = "back", back = back, x = M.MULTI_BACK_X3.partner, y = y,
                      who = "partner" }
  else
    -- A frontier partner: both front pics, flipped, under the box's edge
    -- (M.MULTI_FRONT_X3 above).  A pic the cart cannot name is left out.
    local y, clip = M.MULTI_FRONT_Y3, G.PANEL_Y or 112
    local his = tonumber(trainer.trainerPic or trainer.pic)
    if his then
      out[#out + 1] = { kind = "front", pic = his, x = M.MULTI_FRONT_X3.partner, y = y,
                        who = "partner", flip = true, clipY = clip }
    end
    local mine = Battlefield.gen3PlayerFrontPicId(gender)
    if mine then
      out[#out + 1] = { kind = "front", pic = mine, x = M.MULTI_FRONT_X3.player, y = y,
                        who = "player", flip = true, clipY = clip }
    end
  end
  return out
end

-- Has nobody of ours come out yet?  The backs stand until the first of our
-- monsters is on the field, and are not drawn again (a side emptied by
-- faints is not the intro).
function M:alliesUnseen3(double)
  if self.alliesSeen3 then return false end
  local allies = type(double) == "table" and double.allies or nil
  for i = 1, 2 do
    local seat = allies and allies[i]
    if type(seat) == "table" and not seat.hidden then
      self.alliesSeen3 = true
      return false
    end
  end
  return true
end

-- The figures, drawn into the 240x160 page over the field ClassicBattle
-- painted (never over a POKéMON page, which is the whole page): a front pic
-- centred on its spot -- mirrored when `flip`, cut off at `clipY` -- a back
-- pic's first 64x64 frame (the page's own drawPlayerBack rule).  The pics are
-- the player's cart's (Battlefield's Gen 3 art doors).
local backQuads3 = setmetatable({}, { __mode = "k" })
local frontQuads3 = setmetatable({}, { __mode = "k" })

-- Where one front figure lands on the page: its left and top, the rows of it
-- drawn (all of them, or those above `clipY`) and whether it is mirrored.
-- Pure.
function M.figureRect3(f, iw, ih)
  iw, ih = tonumber(iw) or 64, tonumber(ih) or 64
  local x0 = floor((tonumber(f.x) or 0) - floor(iw / 2))
  local y0 = floor((tonumber(f.y) or 0) - floor(ih / 2))
  local rows = ih
  local clip = tonumber(f.clipY)
  if clip then rows = math.max(0, math.min(ih, clip - y0)) end
  return x0, y0, rows, f.flip == true
end

local function drawFront3(gfx, img, f)
  local iw, ih = img:getDimensions()
  local x0, y0, rows, flip = M.figureRect3(f, iw, ih)
  if rows <= 0 then return end
  gfx.setColor(1, 1, 1, 1)
  if rows >= ih and not flip then
    gfx.draw(img, x0, y0)
    return
  end
  local byRows = frontQuads3[img]
  if not byRows then
    byRows = {}
    frontQuads3[img] = byRows
  end
  local quad = byRows[rows]
  if not quad then
    quad = gfx.newQuad(0, 0, iw, rows, iw, ih)
    byRows[rows] = quad
  end
  if flip then
    -- the sprite's hFlip: mirrored about its own centre
    gfx.draw(img, quad, x0 + iw, y0, 0, -1, 1)
  else
    gfx.draw(img, quad, x0, y0)
  end
end
function M:drawFigures3(model)
  local figures = type(model) == "table" and model.figures3 or nil
  if type(figures) ~= "table" or #figures == 0 then return false end
  if type(model.list) == "table" and ClassicBattle.gen3IsPartyList(model.list) then
    return false
  end
  local gfx = love and love.graphics
  if not gfx then return false end
  for _, f in ipairs(figures) do
    if f.kind == "back" then
      local entry = Battlefield.gen3TrainerBackPic(f.back)
      local img = type(entry) == "table" and entry.image or nil
      if img then
        -- One 64x64 frame of the strip: `frame` (a throw's pose) when the
        -- strip has it, else its first.
        local byFrame = backQuads3[img]
        if not byFrame then
          byFrame = {}
          backQuads3[img] = byFrame
        end
        local iw, ih = img:getDimensions()
        local frame = math.max(0, math.floor(tonumber(f.frame) or 0))
        if (frame + 1) * 64 > ih then frame = 0 end
        local quad = byFrame[frame]
        if not quad then
          quad = gfx.newQuad(0, frame * 64, 64, 64, iw, ih)
          byFrame[frame] = quad
        end
        gfx.setColor(1, 1, 1, 1)
        gfx.draw(img, quad, f.x - 32, f.y - 32)
      end
    else
      local img = Battlefield.gen3TrainerPic(f.pic)
      if img then drawFront3(gfx, img, f) end
    end
  end
  return true
end

-- ------- facility prompts (contract C3 `rules`)
--
-- The two things a facility's rules change on the action menu, the same on
-- this screen as on the single's: BAG refused in the cart's words, RUN a
-- forfeit asked first.  Only a solo double reads `rules3` (co-op never takes
-- a facility fight, contract C1).

function M:bagRefused3()
  local rules = self.soloDouble and self.rules3 or nil
  return type(rules) == "table" and rules.bag == false
end

function M:forfeits3()
  local rules = self.soloDouble and self.rules3 or nil
  return type(rules) == "table" and rules.forfeit == true
end

-- "Items can't be used now." (STRINGID_ITEMSCANTBEUSEDNOW, pret
-- battle_message.c:251).
function M:itemsRefusedLine3()
  return Gen3.battleText("STRINGID_ITEMSCANTBEUSEDNOW", self:trainerFill3())
    or "Items can't be used now."
end

-- "Would you like to forfeit the match\nand quit now?"
-- (STRINGID_QUESTIONFORFEITMATCH, pret battle_message.c:1422).
function M:forfeitQuestion3()
  return Gen3.battleText("STRINGID_QUESTIONFORFEITMATCH", self:trainerFill3())
    or "Would you like to forfeit the match\nand quit now?"
end

-- "<PLAYER> forfeited the match!" (STRINGID_FORFEITEDMATCH, pret
-- battle_message.c:1423).
function M:forfeitedLine3()
  local fill = self:trainerFill3()
  return Gen3.battleText("STRINGID_FORFEITEDMATCH", fill)
    or ("%s forfeited the match!"):format(tostring(fill.playerName or "PLAYER"))
end

-- The question, for the seat choosing now: the YES / NO opens on NO
-- (`updateRunAsk`'s forfeit arm).
function M:askForfeit3()
  self.runAsk = { role = "forfeit", index = RUN_DEFAULT, clock = 0, slot = self.mine }
  return true
end

-- The GBA page's YES / NO window for the forfeit question (the question in
-- the box under it, ClassicBattle's list title), or nil.
function M:forfeitList3()
  local ask = self.runAsk
  if not (ask and ask.role == "forfeit" and self.phase ~= "messages") then return nil end
  return {
    title = self:forfeitQuestion3(),
    rows = { { label = RUN_ANSWERS[1] }, { label = RUN_ANSWERS[2] } },
    cursor = ask.index or RUN_DEFAULT,
  }
end

-- ------- aiming

-- The target byte the cart's move menu aims by (pret
-- battle_controller_player.c:444 HandleInputChooseMove; the engine's ui.lua
-- move_target_type): the row's own, except CURSE, which reads the monster
-- choosing -- a Ghost aims it at a battler, anyone else curses itself.
function M:moveTargetType3(slot, row)
  if type(row) ~= "table" then return 0 end
  if tonumber(row.num) == MOVE_CURSE3 then
    return self:seatIsGhost3(slot) and TARGET_SELECTED3 or TARGET_USER3
  end
  return tonumber(row.target) or 0
end

-- Is the monster on this seat a Ghost?  Its species' types (a Transform's
-- species' when it wears one) -- the screen's reading of gBattleMons' types,
-- which only Color Change and Conversion move.
function M:seatIsGhost3(slot)
  if type(slot) ~= "table" then return false end
  local battler = slot.battler
  local types = battler and battler.curTypes
  if slot.transformId then
    -- A mod's species may be drawn here as another one (localSpecies3), whose
    -- types are not its own: ask for CURSE's target rather than guess it away.
    if (slot.transformRaw or 0) > Config.GEN3_SPECIES_LAST then return true end
    local info = Gen3.speciesInfo(slot.transformId)
    if type(info) == "table" and type(info.types) == "table" then types = info.types end
  end
  for _, t in ipairs(types or {}) do
    if tonumber(t) == TYPE_GHOST3 then return true end
  end
  return false
end

-- The GBA page's target cursor: the cart's ring of battlers (pret
-- battle_controller_player.c:171 sTargetIdentities -- player left, player
-- right, opponent right, opponent left), LEFT / UP one way and RIGHT / DOWN
-- the other, skipping whoever this move may not be aimed at (`targets`, the
-- picker's own list: the chooser is never on it).  Each move restarts the
-- blink lit (pret battle_main.c:2019).
function M:stepTarget3(targets, step)
  local allies, foes = {}, {}
  for _, slot in ipairs((self.sim and self.sim.slots) or {}) do
    if self:foeSide(slot.index) then foes[#foes + 1] = slot.index
    else allies[#allies + 1] = slot.index end
  end
  local ring = { allies[1], allies[2], foes[2], foes[1] }
  local where = {}
  for i, entry in ipairs(targets) do where[entry.index] = i end
  local current = targets[self.targetIndex or 1]
  local pos = 4
  for i = 1, 4 do
    if current and ring[i] == current.index then pos = i end
  end
  for _ = 1, 4 do
    pos = pos + step
    if pos < 1 then pos = 4 elseif pos > 4 then pos = 1 end
    local index = ring[pos]
    if index and where[index] then
      self.targetIndex = where[index]
      break
    end
  end
  self.targetSince3 = self.frame
end

-- ------- the GBA double screen's model (contract C4)

-- All four seats at the cart's doubles positions: `foes[1]` / `allies[1]`
-- the first seat of each side (field slots 3 and 0), `[2]` the second; the
-- ally whose menu is up (`choosing`, through the command, move and target
-- phases -- the cart bobs it in the action and move menus); the battler
-- aimed at (`blink`, with the frame the cursor landed on); and the START
-- toggle's HP numbers (`hpText`).
function M:gen3DoubleView(phase)
  local double = { foes = {}, allies = {} }
  local nFoe, nAlly = 0, 0
  -- A seat still held for the opening is not on the page at all where the
  -- cart's slides play (`slidesOnPage3`): no pic and no healthbox until its
  -- monster comes out (pret Intro_TryShinyAnimShowHealthbox), and the trainer
  -- and our back stand on an empty field meanwhile.
  local held = self:slidesOnPage3() and self.introHide or nil
  local function seatAt(index, isPlayer)
    if held and held[index] then return nil end
    return self:gen3SeatModel(index, isPlayer)
  end
  for _, slot in ipairs((self.sim and self.sim.slots) or {}) do
    if self:foeSide(slot.index) then
      nFoe = nFoe + 1
      double.foes[nFoe] = seatAt(slot.index, false)
    else
      nAlly = nAlly + 1
      double.allies[nAlly] = seatAt(slot.index, true)
    end
  end
  local choosing = (phase == "choose" or phase == "move" or phase == "target")
    and not self.replacing
  if choosing then
    for pos, at in ipairs(self.ownSlots or {}) do
      if at == self.mine then double.choosing = pos end
    end
  end
  if phase == "target" and not self.replacing then
    local pick = self:targetChoices()[self.targetIndex or 1]
    if pick then
      local n = 0
      for _, slot in ipairs(self.sim.slots or {}) do
        if slot.side == pick.side then
          n = n + 1
          if slot.index == pick.index then
            double.blink = {
              side = self:foeSide(slot.index) and "b" or "a", index = n,
              since = self.targetSince3 or self.frame,
            }
          end
        end
      end
    end
  end
  double.hpText = self.hpText3 and true or nil
  return double
end

-- The PAY DAY line `payDay3` held back, said once the ending has been read.
function M:sayPayDay3()
  local line = self.payDayLine3
  if not line then return false end
  self.payDayLine3 = nil
  self:say(line)
  return true
end

-- ------- the screen's half of contract C3

-- What a solo double uploads, exactly as MediatedBattle:start does for a solo
-- trainer fight: the ruleset, this player's party and bag (no side -- the
-- caller's table transport reads side nil as the player's), and the trainer's
-- team with its kit as side "b".  The sheets are the live session party's
-- (Mediated.snapshotParty, Sheet3.party), kept as `medMine` for every
-- party-addressed field the referee sends back.  True when it went; nothing
-- is said otherwise -- the caller hands the fight back to the cart.
function M:start(game)
  if game then self.game = game end
  if not self.soloDouble then return false end
  if self.medUploaded then return true end
  if not (self.transport and self.battleId and self.sim) then return false end
  local mons = Mediated.snapshotParty(self.game, { link = false })
  -- Beside a partner, only the player's own half is the player's: the engine
  -- appended the partner's monsters to the live party for the cart's
  -- gPlayerParty[3..5] (pret battle_tower.c:2124 FillPartnerParty; the
  -- engine's doStevenBattle), and the referee fields those on the partner's
  -- own entry, which src/SoloBattle.lua seats from its own sheets.
  if self.partner3 and type(mons) == "table" then mons = M.playerHalfSheets3(mons, self.partner3.half) end
  if type(mons) ~= "table" or #mons == 0 then
    mod.log:warn("no POKéMON could be described for a double battle, so it is "
      .. "fought the ordinary way -- check the party from START > POKéMON, and "
      .. "report this if it is not empty")
    return false
  end
  self.medUploaded = true
  self.medMine = mons
  Mediated.sendRuleset(self.transport, self.game, { wild = false })
  local bag = Mediated.snapshotBag(self.game)
  self.bagSheet = Mediated.bagCounts(bag)
  -- The badges as a solo trainer fight sends them (coop_npc: the save's
  -- badge numbers); the referee hands the one entry's set to both seats.
  Mediated.sendParty(self.transport, self.battleId, mons, nil, bag,
    Mediated.badgesOf(self.game, self.mode), nil, self.game)
  if type(self.npcParty) == "table" and #self.npcParty > 0 then
    self.medNpcSheets = self.npcParty
    Mediated.sendParty(self.transport, self.battleId, self.npcParty, "b",
      Mediated.trainerBagEntries(self.trainer, self.game), nil,
      Mediated.npcSeat(self.game, self.trainer, self:trainerIntroName(), self.npcParty))
  end
  -- The second trainer's team and the partner's are this client's own
  -- descriptions too (their held items count as brought, `ownItem3`), but
  -- they are not uploaded: the table transport keeps one side-b claim (the
  -- first trainer's, with its kit -- the cart's one item pool, A's four,
  -- pret battle_ai_script_commands.c:292), and src/SoloBattle.lua seats the
  -- second trainer's and the partner's entries from its own sheets.
  if self.pair3 then self.medNpcSheetsB = self.pair3.sheetsB end
  if self.partner3 then self.medPartnerSheets = self.partner3.sheets end
  -- Which held items this fight's uploads brought (`ownItem3`).
  self.ownItems3 = nil
  self:ownItemSet3()
  return true
end

-- MediatedBattle's inbound names, onto this screen's mediated machinery; the
-- events are the referee's own (src/SoloBattle.lua renumbers and stamps
-- them), read exactly as a hub's sanitised ones are.
function M:onReady(msg)
  if type(msg) ~= "table" then return false end
  return self:onBattleReady(msg)
end

function M:onEvent(msg)
  if type(msg) ~= "table" then return false end
  return self:onBattleEvent(msg)
end

function M:onOutcome(msg)
  if type(msg) ~= "table" then return false end
  return self:onBattleOutcome(msg)
end

-- The leads the referee fields (pret SetBattlePartyIds; Turn.create): the
-- first monster that can fight, then the next one after it.
local function soloLeads3(party)
  local first, second
  for i, mon in ipairs(party or {}) do
    if type(mon) == "table" and (tonumber(mon.hp) or 0) > 0 and not CoopField.isEgg3(mon) then
      if not first then
        first = i
      else
        second = i
        break
      end
    end
  end
  return first, second
end

-- A trainer's monster for the field, rebuilt from the sheet the referee
-- fights (Sheet3.monFromSheet), one per sheet and in the sheets' order -- the
-- referee's `mon` stamps on that side count in them -- with the sheet's own
-- HP ceiling, so a bar reads the referee's numbers. A sheet the rebuild
-- cannot take still holds its place.
local function foeMon3(sheet)
  local mon = Sheet3.monFromSheet(sheet)
  local species = tonumber(sheet.speciesNum) or tonumber(sheet.speciesId)
  if type(mon) ~= "table" then
    mon = {
      species = species, speciesId = species, nickname = "",
      level = tonumber(sheet.level) or 1, personality = tonumber(sheet.personality),
      moves = {}, pp = {}, maxPp = {}, heldItem = tonumber(sheet.heldItem) or 0,
    }
  end
  mon.maxHp = tonumber(sheet.maxHp) or tonumber(mon.maxHp) or 1
  Sheet3.applyToMon(mon, { hp = sheet.hp, status = sheet.status })
  return mon
end

-- The solo double's screen (contract C3).
--
-- opts: transport (the caller's table transport), ui, battle (the battle id),
-- trainer (src/SoloBattle.lua's gen3TrainerRecord), peerName (the label the
-- 1v1 opens with), npcParty (the trainer's sheets, uploaded as side "b"),
-- mode ("coop_npc"), selfId (the player's referee owner), foeSeats (1 | 2),
-- onDone(result, toLearn); classicUi is the suite's hook, as for `M.new`.
-- `foeId` (the trainer's owner) is accepted and not kept: nothing on this
-- screen addresses the trainer's seats by id (`onReady`'s sides map them).
--
-- Side a is two seats over the live session party -- the same table, so the
-- referee's HP, a level, a learned move land on the save monster exactly as a
-- co-op seat's do -- led by the first two monsters that can fight; side b is
-- the trainer behind one seat or two over one rebuilt party.  Answers the
-- screen, or nil and why.
--
-- ------- the shapes the wave-2 kinds hand in (all optional; absent is the
-- lone double above, unchanged)
--
--   trainerB, npcPartyB, peerNameB   a second foe trainer (Emerald's two
--       trainers who spot the player at once, pret battle_setup.c:1273
--       BATTLE_TYPE_TWO_OPPONENTS; Steven's MAXIE and TABITHA): its record
--       (gen3TrainerRecord's shape -- className / trainerName / trainerPic /
--       defeatText), its sheets in the order its referee entry holds them
--       (the second side-b entry's `mons`; its `send` stamps index them), its
--       label.  Each trainer then stands behind one seat of its own -- slot 3
--       the first (pret battler 1, gEnemyParty[0..2]), slot 4 the second
--       (battler 3, gEnemyParty[3..5], battle_main.c:1977) -- and `foeSeats`
--       is not read.  Not uploaded here: src/SoloBattle.lua seats the second
--       entry itself (`start`).
--   partner, partnerParty, partnerName, playerHalf   an NPC partner on side a
--       (pret BATTLE_TYPE_INGAME_PARTNER, Steven in the Space Center): his
--       record (the engine's battle/init.lua st.partner shape: name /
--       className / class / trainerPic, plus `backPic` -- the cart's
--       TRAINER_BACK_PIC_* index, or `partnerBackPic` = "steven", the engine
--       battle profile's backPics key -- and `gfxName` / `graphicsId` for his
--       walker), his sheets (the ally entry's `mons`, in its order), his
--       label, and how many of the live party are the player's (the engine
--       appends the partner's three behind them, doStevenBattle's
--       `playerHalf`; absent = the whole party).  The player's own seat is
--       slot 1 (pret battler 0) and the only one this screen commands
--       (`ownSlots = { 1 }`); his is slot 2 (battler 2), answered by the
--       caller's brain and fed by the referee's events as a co-op partner's
--       is.
--   rules   the facility rules the referee plays by (contract C3's `rules`
--       table, the same one): `bag == false` refuses BAG with the cart's line,
--       `forfeit` turns RUN into the cart's forfeit question (`updateCommand`).
--   song    the fight's own battle theme (a MUS_* name or a song number: the
--       engine's `opts.song`), in place of the trainer's (`playBattleTheme3`).
--   victorySong   the fight's own win jingle (a MUS_* name or a song number:
--       a Frontier trainer's MUS_VICTORY_TRAINER), in place of the one
--       resolved from the trainer (`playVictoryMusic`) -- the single screen's
--       option of the same name.
--   palace  { pick = function(screen, fieldSlot) -> true }   the Battle
--       Palace: FIGHT calls it for the seat choosing (its field slot, 0 or 1)
--       instead of opening the move list, and a pick that went is that
--       seat's command (`palacePick3`); the referee's `palace` events are
--       said in the cart's words (medRows3's `palace3` row).
--   A partner with no back pic (`backPic` / `partnerBackPic` absent: a Battle
--       Tower partner, never Steven) is drawn on the GBA page the cart's way
--       for a frontier partner -- his front pic and the player's own, both
--       flipped (`gen3Figures3`).
--
-- The referee's seat ids `onReady` maps: side a is { the player, the
-- partner's id } beside a partner, else the shared team's two; side b is {
-- the first trainer's id, the second's } for a pair (each NPC seat takes the
-- next ownerless slot of its side, `medMap`).
function M.newSoloDouble(game, opts)
  opts = type(opts) == "table" and opts or {}
  if Gen.generation(game) ~= 3 then
    return nil, "a solo double battle is a Gen 3 fight"
  end
  local selfId = opts.selfId or "solo_player"
  local trainer = type(opts.trainer) == "table" and opts.trainer or nil
  local party = Gen3.party()
  if type(party) ~= "table" and type(game) == "table" and type(game.session) == "table" then
    party = game.session.party
  end
  if type(party) ~= "table" then return nil, "no party to fight with" end
  local sheets = type(opts.npcParty) == "table" and opts.npcParty or {}
  if #sheets == 0 then return nil, "the trainer has no monsters to field" end
  local foeParty = {}
  for i, sheet in ipairs(sheets) do foeParty[i] = foeMon3(sheet) end
  local foe1, foe2 = soloLeads3(foeParty)
  local label = opts.peerName or Mediated.trainerLabel3(trainer) or "TRAINER"
  local player = Gen3.player()
  local myName = (player and type(player.name) == "string" and player.name ~= "")
    and player.name or "PLAYER"

  -- The second trainer, behind a seat of its own.
  local trainerB = type(opts.trainerB) == "table" and opts.trainerB or nil
  local sheetsB = type(opts.npcPartyB) == "table" and opts.npcPartyB or nil
  local pair = nil
  if trainerB or sheetsB then
    if not (sheetsB and #sheetsB > 0) then
      return nil, "the second trainer has no monsters to field"
    end
    local partyB = {}
    for i, sheet in ipairs(sheetsB) do partyB[i] = foeMon3(sheet) end
    pair = {
      a = trainer or {}, b = trainerB or {},
      labelA = label,
      labelB = opts.peerNameB or Mediated.trainerLabel3(trainerB) or "TRAINER",
      partyB = partyB, sheetsB = sheetsB,
    }
  end

  -- The partner on our side, and the player's own half of the live party.
  local partnerRec = type(opts.partner) == "table" and opts.partner or nil
  local partnerSheets = type(opts.partnerParty) == "table" and opts.partnerParty or nil
  local partner, mine = nil, party
  if partnerRec or partnerSheets then
    if not (partnerSheets and #partnerSheets > 0) then
      return nil, "the partner has no monsters to field"
    end
    local half = math.floor(tonumber(opts.playerHalf) or #party)
    half = math.max(0, math.min(#party, half))
    -- The same monster tables, so the referee's numbers land on the save
    -- monsters as before; only the partner's are left out of this seat's
    -- bench (pret battle_util.c:2274 -- each side of a multi switches within
    -- its own half).
    mine = {}
    for i = 1, half do mine[i] = party[i] end
    local partnerMons = {}
    for i, sheet in ipairs(partnerSheets) do partnerMons[i] = foeMon3(sheet) end
    partner = {
      trainer = partnerRec or {},
      label = opts.partnerName or Mediated.trainerLabel3(partnerRec)
        or (partnerRec and (partnerRec.name or partnerRec.trainerName)) or "PARTNER",
      party = partnerMons, sheets = partnerSheets, half = half,
    }
  end

  local lead1, lead2 = soloLeads3(mine)
  -- An empty seat is active 0: CoopSim fields nothing there (`sendOut` of a
  -- party index nobody holds), the referee's absent battler.
  local slots = {
    { side = "a", owner = selfId, name = myName, party = mine, active = lead1 },
  }
  if partner then
    local p1 = soloLeads3(partner.party)
    slots[2] = { side = "a", name = partner.label, party = partner.party, active = p1 or 0 }
  else
    slots[2] = { side = "a", owner = selfId, name = myName, party = party, active = lead2 or 0 }
  end
  slots[3] = { side = "b", name = label, party = foeParty, active = foe1 }
  if pair then
    local b1 = soloLeads3(pair.partyB)
    slots[4] = { side = "b", name = pair.labelB, party = pair.partyB, active = b1 or 0 }
  elseif tonumber(opts.foeSeats) ~= 1 then
    slots[4] = { side = "b", name = label, party = foeParty, active = foe2 or 0 }
  end
  local screen, why = M.new(game, {
    slots = slots, mine = 1, host = true,
    mode = opts.mode or Config.SOLO_TRAINER_MODE,
    trainer = trainer,
    trainerPic = trainer and tonumber(trainer.trainerPic or trainer.pic) or nil,
    transport = opts.transport, battleId = opts.battle, selfId = selfId,
    ui = opts.ui, onDone = opts.onDone, classicUi = opts.classicUi,
  })
  if not screen then return nil, why end
  screen.soloDouble = true
  screen.ownSlots = partner and { 1 } or { 1, 2 }
  screen.chooser = 1
  screen.battle = opts.battle
  screen.npcParty = sheets
  screen.trainerLabel3 = label
  screen.soloIntro3 = true
  if pair then
    pair.slotA, pair.slotB = 3, 4
    screen.pair3 = pair
  end
  if partner then
    partner.slot = 2
    screen.partner3 = partner
  end
  if type(opts.rules) == "table" then screen.rules3 = opts.rules end
  local song = opts.song
  if (type(song) == "string" and song ~= "") or tonumber(song) then screen.song3 = song end
  local victory = opts.victorySong
  if (type(victory) == "string" and victory ~= "") or tonumber(victory) then
    screen.victorySong3 = victory
  end
  local palace = opts.palace
  if type(palace) == "table" and type(palace.pick) == "function" then
    screen.palace3 = { pick = palace.pick }
  end
  return screen
end

-- The player's own half of an uploaded party (`start`, beside a partner): the
-- sheets of the first `half` party members, by the save position each sheet
-- stamps (`slot`, 0-based), else by place.
function M.playerHalfSheets3(mons, half)
  half = math.floor(tonumber(half) or #mons)
  local out = {}
  for i, sheet in ipairs(mons) do
    local at = type(sheet) == "table" and tonumber(sheet.slot) or nil
    if (at and at < half) or (not at and i <= half) then out[#out + 1] = sheet end
  end
  return out
end

return M
