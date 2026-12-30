-- Top-down battlefield theatre for co-op / mediated fights, on every
-- generation the mod runs on (Red, Gold, FireRed / LeafGreen / Emerald).
--
-- Owns arena load, seat layout, and draw helpers. CoopBattle and
-- MediatedBattle keep turn logic; they call into this for uiSize-shaped
-- presentation (640×360 fill-scale canvas on Gen 1, the window-space
-- `drawWidescreen` pass on Gold and Gen 3). CLASSIC BATTLE UI is the other
-- skin (src/ClassicBattle.lua); M.enabled is the theatre gate.
--
-- Soft-fail everywhere: a missing arena, SpriteRenderer, or icon costs
-- that layer only — never the battle screen.
--
-- ------- Gen 3 (see "the Gen 3 arm" further down for the whole of it)
--
-- The same field, seats and HUD, with Gen 3 art in every source slot: 64x64
-- battle pics drawn at whole-pixel scale and bottom-aligned on their own art,
-- the cart's party icons (32x32, two frames), OW walkers (16x32 frames) for
-- the humans on the field and the NPC trainer's own front pic, and an arena
-- built at runtime from the cart's battle background for the current map --
-- the player's cache, never a committed pixel. Everything is reached through
-- src/Gen3.lua, which answers nil off a Gen 3 boot, so no line of it runs on
-- Red or Gold and no src.*.game3.* module is ever required there.

local need, mod = ...
local Config = need("Config")
local Gen = need("Gen")
-- Gen 3 art and engine modules, all lazy and generation-guarded (Gen3.engine).
local Gen3 = need("Gen3")
-- Type only: Toast owns the mod's one per-size font cache (Rajdhani, linear
-- filter, engine-default fallback). Nothing else is borrowed from it.
local Toast = need("Toast")
-- The particle catalogue: which look a move / item / condition wears, and the
-- pure math one particle of it follows. It draws nothing -- this file is the
-- only thing in the mod that touches a canvas -- and it requires nothing, so
-- the suite can assert a frame's worth of particles with no LOVE in process.
local Vfx = need("Vfx")
-- Sprite-mod art caches (issue #115), dropped with the arena's own.
local MonArt = need("MonArt")
-- The status token's three letters, the carts' way (ClassicBattle.statusLabel:
-- a Red / Gold TOX shows PSN).  ClassicBattle requires nothing of this file.
local ClassicBattle = need("ClassicBattle")

local M = {}
-- The signature effects.  A field and not a local: this chunk is close to
-- Lua's 200-local ceiling.
M.MoveArt = need("MoveArt")
M.MoveMotif = need("MoveMotif")
M.Stage = need("MoveStage")
M.MoveScene = need("MoveScene")
M.Terrain = need("Terrain")

M.WIDTH = tonumber(Config.BATTLEFIELD_WIDTH) or 640
M.HEIGHT = tonumber(Config.BATTLEFIELD_HEIGHT) or 360
-- Bottom band reserved for message / command / move menus.
M.MENU_BAND = 80
M.FIELD_TOP = 0
M.FIELD_BOTTOM = M.HEIGHT - M.MENU_BAND
M.FIELD_HEIGHT = M.FIELD_BOTTOM - M.FIELD_TOP
M.MIDLINE = math.floor(M.WIDTH / 2)

-- Field mons use battle FRONT pics (aspect-preserved inside this box).
-- Bag-icon sheets are 16×N and look smashed if forced into a square — do not
-- use them as the primary field art.
-- 60, not 72: at 72 the four seats of a 2v2 crowd the plates and the arena
-- reads as a close-up rather than a field (R2 owner review).
M.MON_DRAW = 60
-- The PITCH: the playing rectangle the two grass platforms are authored
-- against. Mons stand on those mounds; trainers stay out in the dirt
-- margins beside them. The numbers are a layout contract, not a scan of
-- painted sidelines -- the arena is original pixel art (see
-- tools/gen_outdoor_grass_arena.py), the same no-ROM rule as Vfx and
-- drawPokeball, and drawArena stretches the 640x360 PNG over the whole
-- canvas (with a K = FX_SHAKE + 2 px overscan on every edge).
M.PITCH_LEFT = 121
M.PITCH_RIGHT = 517
M.PITCH_TOP = 90
M.PITCH_BOTTOM = 273
-- Breathing room between a mon's 60px box and the pitch's side line. The two
-- mon columns are PITCH_LEFT/RIGHT +- (half a box + this), so the whole box --
-- feet, shadow and all -- sits on the marked grass rather than astride the
-- line, which is what the 0.14-of-WIDTH seats used to do (box 59..119 against
-- a left line at 121: entirely OUTSIDE the pitch).
-- 69 puts the mon columns at x 220/418: past the plate stacks' x-ranges
-- (ally plates end at 188, foe start at 452), so the MON column contributes
-- nothing to the plate dodge and the mon rows get the whole field band to
-- spread over -- which is what lets MON_ROW_GAP be a box plus real air rather
-- than a box exactly. (The TRAINER column still overlaps the plates -- it
-- lives in the outer margin, right on top of them -- so a paired side is still
-- dodged; see dodgePlates.) At 14 the columns hugged the side lines, the dodge
-- compressed the rows to 44px and 60px mons overlapped inside their column
-- (owner-rejected).
M.MON_PITCH_INSET = 69
-- Breathing room the mon columns keep off the midline. Named for the
-- centre circle the old sports-field PNG painted; the platforms no
-- longer draw one, but the clearance is still the rule the columns use.
M.CENTER_CIRCLE_R = 46
-- Row pitch for a MON stack, centre to centre. Must be at least MON_DRAW or
-- two mons in one column interpenetrate; at exactly MON_DRAW the two 60px
-- boxes touch and no more, which is what the owner saw and rejected in R4
-- ("the same field side mons are too close to each other vertically").
--
-- 84 = one 60px box plus 24px of air. It is the MON column's own band that
-- has to hold it, and at the shipped MON_PITCH_INSET that band is the whole
-- field band -- 87 (the pitch-top feet rule) to 241 (the shadow against
-- PITCH_BOTTOM), 154px, room for two rows at 84 with 70 to spare.
--
-- The shared "T P ... P T" row list is what used to cap this at 60: the ally
-- band a TRAINER may stand in pinches to 87..148 (ally plate top 166, minus
-- half a trainer sprite, minus MON_PLATE_CLEAR), 61px, and a shared stack can
-- never be wider than that. The stacks are decoupled instead (see sideRows):
-- where the joint band holds the full pitch the trainers still ride the mon
-- rows exactly, and where it does not the pairing is by INDEX only -- trainer
-- i beside mon i, with vertical drift -- rather than the mons compressing back
-- onto each other. Three rows a side exceed the field band at this pitch
-- (two gaps of 84 is 168 over a 154px band); rowStack tightens the gap for
-- those, with MON_DRAW as the floor nothing may cross. 3-wide is a shipped
-- mode (3×3 / 3×NPC); the plate stack switches to PLATE_H_3 / PLATE_GAP_3
-- so the HUD still leaves a trainer dodge band rather than dropping it.
M.MON_ROW_GAP = 84
-- Extra px a mon keeps between its drawn extent and its own side's plate
-- stack. The stack is nudged off the field's centre line by exactly as much as
-- the plates demand and no more -- ally rows up (its plates climb from the
-- field floor), foe rows down (its plates descend from the top edge) -- and
-- the trainers ride the same nudge, so T and P never come apart.
M.MON_PLATE_CLEAR = 2
-- How far a drawn mon reaches past its seat centre, as fractions of the box:
-- up, because front pics are feet-anchored (monDrawParams uses 0.85); down,
-- because the contact shadow sits at 0.28 with a 0.14 radius (drawMonShadow).
-- Placement clamps against these so no box or shadow leaves the field.
M.MON_TOP_REACH = 0.85
M.MON_BOTTOM_REACH = 0.42
-- Peak amplitude of iconBob (2 idle + 4 acting), added to both reaches.
M.MON_BOB_MARGIN = 6
-- Horizontal breathing room between a mon box and the canvas edge.
local MON_EDGE_PAD = 6
-- Legacy alias kept for older layout asserts / callers.
M.ICON_SRC = 16
M.ICON_SCALE = 2
M.ICON_DRAW = M.MON_DRAW

-- Derived once, exported so nothing re-derives them by hand.
-- ART_RISE / FEET_DROP split the drawn front pic around the seat centre
-- (monDrawParams anchors the pic at cy - h * MON_TOP_REACH), SHADOW_DROP is how
-- far the contact ellipse reaches below it.
M.MON_ART_RISE = math.ceil(M.MON_DRAW * M.MON_TOP_REACH)
M.MON_FEET_DROP = M.MON_DRAW - M.MON_ART_RISE
M.MON_SHADOW_DROP = math.ceil(M.MON_DRAW * M.MON_BOTTOM_REACH)
-- The two mon columns: every seat of a side shares one x, just inside the
-- pitch's own side line and mirrored across the midline.
M.MON_COLUMN_ALLY = M.PITCH_LEFT + math.floor(M.MON_DRAW / 2) + M.MON_PITCH_INSET
M.MON_COLUMN_FOE = M.PITCH_RIGHT - math.floor(M.MON_DRAW / 2) - M.MON_PITCH_INSET

-- Floating target card: name + Lv pill row, centred front pic, status chip,
-- HP bar. The pic is 48 rather than 56 so the 120px card keeps real padding
-- around a proportional face at the new type sizes.
M.CARD_W = 120
M.CARD_H = 100
M.CARD_SPRITE = 48
-- Gen 3: the pic at its own 64px, and the card grown by the difference.
M.CARD_H3 = 116
M.CARD_SPRITE3 = 64

-- Persistent seat plates (the arena HUD): one per placed seat, always up.
-- Ally plates stack upward from the field floor so they clear MENU_BAND; foe
-- plates stack downward from the top edge. A 2v2 shows four; a 3v3 shows six.
M.PLATE_W = 176
M.PLATE_H = 48
M.PLATE_PAD = 12
-- Gap between two stacked plates on the same side (1- and 2-wide).
M.PLATE_GAP = 6
-- 3-wide stack metrics. Three full-height plates (3×48 + 2×6 = 156) push
-- allyPlateTop to 112 and foePlateBottom to 168 -- deep into the mon band --
-- and the bandHolds floor used to drop the trainer dodge as the only way out.
-- Prefer a slightly shorter plate (still fits name + Lv + status + HP + EXP
-- inset) and a tighter gap so the 3-stack stays at 140px (allyTop = foeBot =
-- 140) and dodge still runs. 1-/2-wide keep PLATE_H / PLATE_GAP untouched.
M.PLATE_H_3 = 44
M.PLATE_GAP_3 = 4
-- Inner plate metrics. The EXP strip lives INSIDE the bottom inset rather
-- than on 6px of new plate: plateStackMetrics(n) is what every placement
-- reads (allyPlateTop / foePlateBottom, the stack step in M.layout,
-- dodgePlates), and every pixel a plate grows is a pixel off the band a
-- TRAINER may stand in -- which is what decides whether a side's trainers
-- ride their mons' rows exactly or only pair by index (sideRows). The mon
-- rows themselves no longer depend on it (they are dodged per column, and
-- the mon column clears the HUD in x), but a taller plate would push the
-- ally trainers further off their mons and eventually cost the foe side its
-- exact pairing too, so the 2-wide plate does not grow. The inset absorbs
-- the strip instead: HP bar at INSET+HP_H off the floor, then EXP_GAP, the
-- strip, and the 2px that remain to the plate edge.
M.PLATE_INSET = 7 -- panel edge to the HP bar, left / right / bottom
M.PLATE_HP_H = 7
M.PLATE_EXP_H = 3
M.PLATE_EXP_GAP = 2 -- HP bar bottom to EXP strip top
-- The strip is narrower than the HP bar at both ends, and this is a reading
-- rule rather than a clearance one: the corner arc intrudes well under a pixel
-- at that row, and the HP bar has sat closer to it for longer. Two bars of the
-- same width read as a pair of equals; pulling the secondary one in at both
-- ends makes it read as subordinate to the HP bar it hangs under.
M.PLATE_EXP_XINSET = 2
-- The owner tag a plate carries where one side has two trainers (a Gen 3
-- solo double's pair, its partner): the trainer's label, cut to this many
-- glyphs, in the status row's free end -- right-aligned on a foe plate (no
-- figures there), after the status chips on our side, never over the HP
-- figures (`drawPlate`).
M.PLATE_OWNER_CHARS = 12
-- ...and the least room it is drawn in at all: an ellipsis alone says nothing.
M.PLATE_OWNER_MIN_W = 24

-- ------- the roster chip
--
-- One small named panel per TRAINER on the field: their name, and a ball for
-- each of the six party slots. It answers the one question the plates cannot --
-- how much has this player got left -- and it answers it per *player*, which is
-- why it carries a name and why there is exactly one of them per human rather
-- than one per seat. In a 2-on-2 that difference is the whole point: two plates
-- on a side describe two monsters, and two chips describe two opponents.
--
-- **Six slots always, however many the party holds.** A player with three
-- monsters shows three balls and three empty rings, not a three-wide chip:
-- every chip on screen is then the same width and read against the same ruler,
-- and "they have four left" is a glance rather than a count. The empty ring is
-- the fourth state the classic row draws, and it means the same thing here.
--
-- Placed in the corner its own side's HUD stack does not use -- allies down
-- from the top-left, foes up from the bottom-right -- so a chip can never land
-- on a plate however many seats a side fields. That is the diagonal the plates
-- already establish (allies climb from the floor at the left, foes descend from
-- the top at the right); the chips take the other two corners rather than
-- inventing a third arrangement.
M.ROSTER_SLOTS = 6
M.ROSTER_BALL_R = 4
M.ROSTER_BALL_PITCH = 11
M.ROSTER_PAD = 6            -- panel edge to its contents
M.ROSTER_GAP = 6            -- name column to the first ball
M.ROSTER_NAME_W = 62        -- fixed, so every chip's balls start at one x
M.ROSTER_H = 22
M.ROSTER_W = M.ROSTER_PAD * 2 + M.ROSTER_NAME_W + M.ROSTER_GAP
  + M.ROSTER_SLOTS * M.ROSTER_BALL_PITCH
-- Between two chips on the same side. Smaller than PLATE_GAP because the chips
-- are a quarter the height and a wide gutter would read as two unrelated
-- widgets rather than one side's roster.
M.ROSTER_STACK_GAP = 4
-- Shared with the plates on purpose: the four corner widgets sit on one margin,
-- so the arena has a single inset rather than two that drift.
M.ROSTER_MARGIN = M.PLATE_PAD

M.HUMAN_SCALE = 2
M.HUMAN_SRC = 16
M.HUMAN_DRAW = M.HUMAN_SRC * M.HUMAN_SCALE
-- Gen 3 walkers are 16x32 overworld frames (src/core/game3/ow_sprites.lua),
-- twice the height of Gen 1 / Gen 2's 16x16: at the same HUMAN_SCALE a figure
-- stands 32x64, and the layout reserves exactly that rather than letting a
-- 64px figure overlap the one stacked under it (a 32px reservation did).
M.HUMAN_DRAW_W3 = 32
M.HUMAN_DRAW_H3 = 64
-- How far a Gen 3 walker's visible figure reaches above its feet: the frame's
-- top 8 source rows are headroom (16px at 2x).
M.HUMAN_REACH3 = M.HUMAN_DRAW_H3 - 16
-- Two NPC trainers side by side on one Gen 3 edge (placeHumans: a solo
-- double's pair, where the trainer column cannot stack two 64px pics): the
-- step between their columns -- a figure's width and a gutter.
M.HUMAN_ROW_PITCH3 = M.HUMAN_DRAW_W3 + 8
-- Distance from the canvas edge to a trainer's column. Shared with the ball
-- arc, which starts at the thrower's column.
local HUMAN_PAD = 20
-- Vertical spacing between two stacked trainers on the same side (centre to
-- centre). One draw height plus a gutter, so two sprites never touch.
local HUMAN_STACK_GAP = M.HUMAN_DRAW + 12

-- Is this a Gen 3 boot. The loader's generation is fixed for the whole
-- session, so the pure layout helpers below may ask it too: every seat and
-- human on a FireRed field is a Gen 3 one. rawget-cheap (Gen3.active), so a
-- per-frame caller pays nothing for asking.
local function onGen3()
  return type(Gen3) == "table" and type(Gen3.active) == "function"
    and Gen3.active() == true
end
M.onGen3 = onGen3

-- The Gen 3 arm's own state and helpers, in one table: this file's main chunk
-- sits at Lua's 200-local ceiling, so the arm adds a single local rather than
-- one per helper. The draw-side half lives in "the Gen 3 arm" section below.
local G3 = {
  -- the platform oval cut out of the cart's battle background when the arena
  -- was composed (nil on a custom drop-in, which paints its own ground)
  platform = nil,
  -- each drawn picture's opaque bounds, and each bare icon sheet's frame
  -- quads (weak: an image the engine drops takes its entry with it)
  bounds = setmetatable({}, { __mode = "k" }),
  iconQuads = setmetatable({}, { __mode = "k" }),
}

-- The box a trainer on the field occupies, and the pitch between two of them.
-- Gen 1 / Gen 2 answer exactly the constants above.
function G3.humanBox()
  if onGen3() then return M.HUMAN_DRAW_W3, M.HUMAN_DRAW_H3 end
  return M.HUMAN_DRAW, M.HUMAN_DRAW
end

function G3.humanStackGap()
  if onGen3() then return M.HUMAN_DRAW_H3 + 12 end
  return HUMAN_STACK_GAP
end
-- Keeps a trainer sprite off the field's own top / bottom edge. The stack is
-- clamped into FIELD_TOP..FIELD_BOTTOM minus this: R3 item 2 was seat 2 of a
-- coop side rendering *above* the arena, in the letterbox.
local HUMAN_EDGE_PAD = 6

-- Type sizes, in canvas pixels (the canvas is 640×360 and fill-scaled, so a
-- size here is a size on screen at 1×). Named so they stay tunable in one
-- place: primary = names / buttons / the move callout, message = the band
-- line, secondary = HP numbers and list rows, micro = pills, chips, titles.
M.FONT_MESSAGE = 14
M.FONT_PRIMARY = 13
M.FONT_SECONDARY = 11
M.FONT_MICRO = 10

-- ------- visual language (shared by plates, card, bubbles, band widgets)
--
-- Dark translucent slate over the arena: the field art is bright and busy, and
-- a white panel on it flattened both. One palette, one radius, one shadow --
-- every panel in this file goes through the helpers below rather than picking
-- its own colours.
local PANEL_BG = { 0.078, 0.094, 0.125, 0.85 }
local PANEL_BG_HOT = { 0.16, 0.19, 0.25, 0.92 }
local PANEL_LINE = { 1, 1, 1, 0.18 }
local PANEL_LINE_HOT = { 1, 0.85, 0.42, 0.9 }
local PANEL_SHADOW = { 0, 0, 0, 0.35 }
local PANEL_R = 4
local TEXT_ON = { 1, 1, 1, 1 }
local TEXT_MUTED = { 1, 1, 1, 0.7 }
local TEXT_DIM = { 1, 1, 1, 0.35 }
local PILL_BG = { 1, 1, 1, 0.12 }
local BAR_TROUGH = { 0, 0, 0, 0.55 }
local HP_GREEN = { 0.36, 0.83, 0.42 }
local HP_YELLOW = { 0.95, 0.78, 0.25 }
local HP_RED = { 0.93, 0.32, 0.28 }
-- EXP is one flat blue at every fraction (the series never thresholds it), and
-- blue is the one hue the HP ramp never lands on, so the two strips can never
-- be misread for one another.
local EXP_BLUE = { 0.35, 0.55, 0.95 }
-- Muted enough to sit under white text on a dark plate, saturated enough to
-- be told apart at 10px. Keyed by cardModel's 3-letter status, lowercased.
M.STATUS_COLORS = {
  psn = { 0.60, 0.36, 0.85 },
  brn = { 0.92, 0.38, 0.22 },
  slp = { 0.48, 0.53, 0.61 },
  par = { 0.93, 0.75, 0.22 },
  frz = { 0.40, 0.78, 0.94 },
  -- Psychic pink, distinct from SLP gray: confusion is a volatile, not sleep.
  cnf = { 0.90, 0.42, 0.72 },
}
local STATUS_FALLBACK = { 0.55, 0.58, 0.65 }
-- Gen 3's set: the same five plus TOX, which Gen 3 sheets carry as its own
-- token (docs/plans/gen3-battle-sheet.md) and which reads as the poison it
-- is -- a deeper violet, so bad poison is told apart from plain at a glance.
-- A separate table so the Gen 1 / Gen 2 chips keep exactly their colours.
M.STATUS_COLORS3 = {
  psn = M.STATUS_COLORS.psn,
  tox = { 0.48, 0.22, 0.70 },
  brn = M.STATUS_COLORS.brn,
  slp = M.STATUS_COLORS.slp,
  par = M.STATUS_COLORS.par,
  frz = M.STATUS_COLORS.frz,
  cnf = M.STATUS_COLORS.cnf,
}

local arenaImage = nil
local arenaTried = false
local humanCache = {} -- spriteId -> { image, quads } | false
local iconCache = {} -- path string -> Image | false
local quadCache = {} -- image -> 16x16 frame-0 quad
-- Baked Gen 2 mon pics; see `M.gen2PicImage` far below. Declared up here
-- with its siblings so `reloadArena` can drop it -- it holds baked images with
-- exactly the property that function exists for (only valid for the colour
-- mode they were baked in), and being declared at its point of use meant it
-- was the one cache that survived a reload.
local monFrontCache = {} -- "species|side|shiny|mode|tc|path" -> Image | false

-- Force a fresh arena load (e.g. after replacing outdoor_grass_arena.png).
-- Also drops the derived sprite caches: fight entry is the one moment both the
-- arena art and the colour mode may have moved under them, and a baked trainer
-- sheet or icon image is only valid for the mode it was baked in.
function M.reloadArena()
  arenaImage = nil
  arenaTried = false
  humanCache = {}
  iconCache = {}
  monFrontCache = {}
  -- Keyed by image, so it would otherwise pin the images just dropped above.
  quadCache = {}
  G3.platform = nil
  M.arenaDropIn, M.arenaField = false, nil
  M.Terrain.reset()
  MonArt.reset()
end

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function num(v, fallback)
  local n = tonumber(v)
  if n == nil then return fallback end
  return n
end

local function listOf(t)
  if type(t) ~= "table" then return {} end
  return t
end

-- Shared by the card, the plates and the bubbles — declared here so the pure
-- model helpers below can reach it too.
-- Counted and cut in glyphs (ClassicBattle.glyphs): a trainer's name and a
-- referee line carry é / … / ♂ / ♀ since wave 6, one character each, and a
-- byte cut through one is text the font cannot draw.
local function truncate(text, maxChars)
  if type(text) ~= "string" then return "" end
  maxChars = maxChars or 12
  if ClassicBattle.glyphCount(text) <= maxChars then return text end
  return ClassicBattle.glyphPrefix(text, math.max(1, maxChars - 1)) .. "."
end
-- For the suites.
M.truncateText = truncate

-- Callout voice: "pikachu" -> "PIKACHU!". Collapses whitespace, upper-cases,
-- and appends exactly one exclamation mark — an author's own terminal ! or ?
-- is left alone, so "WHAT?" never becomes "WHAT?!". The renderer owns this
-- punctuation; emitters pass plain names and move names (R3 item 5).
local function shout(text)
  if type(text) ~= "string" then return "" end
  text = text:gsub("%s+", " "):gsub("^ +", ""):gsub(" +$", "")
  if text == "" then return "" end
  text = text:upper()
  local last = text:sub(-1)
  if last ~= "!" and last ~= "?" then text = text .. "!" end
  return text
end

-- ------- the theatre gate
--
-- One function, and it is the *only* switch: `MediatedBattle:usesBattlefield`
-- and `CoopBattle:usesBattlefield` are both one-liners over it, and `uiSize` /
-- `wantsFillScale` / `isWideBattleLayout` hang off those -- so arena, plates,
-- band, fx and throws all turn on together or not at all.
--
-- It used to read `gen == 1`, and the Gen 1 line kept growing under it: the
-- modern band, the ball throws, the send-out choreography and the exp strip all
-- landed on the Gen 1 side of that test while Gold stayed on the 160x144 GB
-- chrome (`docs/plans/gen2-compatibility.md` deferred it in as many words:
-- "Gen2 keeps the classic guild-focus / 160x144 path until a later pass").
-- `docs/plans/gen2-new-battle-system.md` is that pass.
--
-- **Nothing in this file was ever Gen 1-shaped**, which is what made the flip
-- cheap: seats arrive carrying their own `front` image and their own numbers,
-- and the only engine modules reached from here (`PaletteFX`, `Assets`,
-- `SpriteRenderer`) are dual-gen already. The generation-specific *sources* --
-- a front pic, a walk sheet, a trainer face -- resolve in the two screens that
-- build the seats, behind `Gen` helpers.
--
-- Kept as a function rather than becoming `return true` for two reasons: the
-- pcall still has to swallow a `Gen.generation` that throws on a half-built
-- game (the draw path calls this), and a generation the engine grows later is
-- refused rather than assumed -- a boot with no front pics would draw an
-- arena full of blanks, and the classic chrome is a better answer than that.
--
-- Gen 3 is in because every source slot now has a Gen 3 arm (the "Gen 3
-- arm" section below): 64x64 pics, the cart's icons, OW walkers, trainer
-- pics and a backdrop built from the cart's own battle background.
local THEATRE_GENERATIONS = { [1] = true, [2] = true, [3] = true }

function M.enabled(game)
  local ok, gen = pcall(Gen.generation, game)
  if not ok then return false end
  gen = tonumber(gen) or 1
  -- Gen 3's art is reached through the running engine (src/Gen3.lua), so a
  -- table that merely *says* generation 3 on a Red or Gold boot -- a stub, a
  -- dataset read out of context -- has none of it to draw with and keeps the
  -- refusal above. A real FireRed / Emerald boot answers Gen3.active().
  if gen == 3 and not onGen3() then return false end
  return THEATRE_GENERATIONS[gen] == true
end

-- ------- asset load
--
-- Prefer a player drop-in at assets/battle/custom/{wild,indoor,gym}.png
-- (optional {kind}_field.png overlay) when that file loads. Otherwise stamp
-- the player's own ROM tiles (the overworld tileset the fight is standing
-- on). Those pixels never ship in this repo -- they live in the player’s import
-- cache, the same cache the sprites already read. The authored
-- PNG and the two-platform stand-in are only what a headless boot or a
-- missing cache falls back to.

local function peekGame()
  local game = nil
  pcall(function()
    game = mod and mod.world and mod.world.game
  end)
  if type(game) == "table" then return game end
  return nil
end

local function resolveArenaPath(modFacade, path)
  if type(path) ~= "string" or path == "" then return nil end
  local resolved = path
  local assets = modFacade and modFacade.assets
  if assets and assets.path then
    local ok, got = pcall(function() return assets:path(path) end)
    if ok and type(got) == "string" and got ~= "" then
      resolved = got
    end
  end
  return resolved
end

local function loadArenaImage(modFacade, path)
  local resolved = resolveArenaPath(modFacade, path)
  if not resolved then return nil end
  if not (love and love.graphics and love.graphics.newImage) then
    return nil
  end
  local ok, img = pcall(love.graphics.newImage, resolved)
  if not (ok and img) then return nil end
  pcall(function()
    if img.setFilter then img:setFilter("nearest", "nearest") end
  end)
  return img
end

-- kind is wild | indoor | gym. layer is "bg" (the full arena) or "field"
-- (optional overlay). Unknown kind is no path. Any layer other than
-- "field" is the full-arena bg.
function M.customArenaPath(kind, layer)
  if kind ~= "wild" and kind ~= "indoor" and kind ~= "gym" then
    return nil
  end
  local pack = (layer == "field")
    and Config.BATTLEFIELD_ARENA_CUSTOM_FIELD
    or Config.BATTLEFIELD_ARENA_CUSTOM
  if type(pack) ~= "table" then return nil end
  local path = pack[kind]
  if type(path) ~= "string" or path == "" then return nil end
  return path
end

function M.customArenaLayers(modFacade, kind)
  return {
    bg = loadArenaImage(modFacade, M.customArenaPath(kind, "bg")),
    field = loadArenaImage(modFacade, M.customArenaPath(kind, "field")),
  }
end

-- Stretch both images onto the theatre canvas so a 640×360 drop-in and a
-- differently sized overlay still line up with the seats.
function M.compositeArena(under, over)
  if over == nil then return under end
  if under == nil then return over end
  if not (love and love.graphics and love.graphics.newCanvas) then
    return under
  end
  local okC, canvas = pcall(love.graphics.newCanvas, M.WIDTH, M.HEIGHT)
  if not (okC and canvas) then return under end
  local prev = nil
  local painted = false
  pcall(function()
    prev = love.graphics.getCanvas()
    love.graphics.setCanvas(canvas)
    love.graphics.clear(0, 0, 0, 1)
    love.graphics.setColor(1, 1, 1, 1)
    local function blit(img)
      if img == nil then return end
      local iw, ih = M.WIDTH, M.HEIGHT
      pcall(function() iw, ih = img:getDimensions() end)
      love.graphics.draw(img, 0, 0, 0,
        M.WIDTH / math.max(iw, 1), M.HEIGHT / math.max(ih, 1))
    end
    blit(under)
    blit(over)
    painted = true
  end)
  pcall(function() love.graphics.setCanvas(prev) end)
  if not painted then return under end
  pcall(function()
    if canvas.setFilter then canvas:setFilter("nearest", "nearest") end
  end)
  return canvas
end

local function lockArena(img)
  if img == nil then return nil end
  arenaImage = img
  arenaTried = true
  return arenaImage
end

function M.load(modFacade, game)
  modFacade = modFacade or mod
  if arenaTried then return arenaImage end

  -- Gen 3 has no overworld state or tileset table to read: the map, and the
  -- cart's battle background for it, come from the engine (M.loadGen3).
  if onGen3() and type(M.loadGen3) == "function" then
    return M.loadGen3(modFacade)
  end

  game = game or peekGame()
  -- Do not guess "wild" before the map is known: a gym fight's first
  -- draw would otherwise lock wild.png and never upgrade. A game table
  -- without an overworld map is not a classification -- only a live map is.
  -- M.overworldFrom, not the local: this function is declared above that
  -- helper, and a bare name here would be a global nil.
  local kind = nil
  local ow = nil
  if type(M.overworldFrom) == "function" then
    ow = M.overworldFrom(game)
  end
  if type(ow) == "table" and type(ow.map) == "table" then
    kind = M.arenaKindFromWorld(game)
  end

  local layers = { bg = nil, field = nil }
  if kind and type(M.customArenaLayers) == "function" then
    local ok, got = pcall(M.customArenaLayers, modFacade, kind)
    if ok and type(got) == "table" then
      layers.bg = got.bg
      layers.field = got.field
    end
  end

  M.arenaDropIn, M.arenaField = layers.bg ~= nil, layers.field
  local function withField(base)
    if base == nil then return nil end
    if layers.field == nil then return base end
    if type(M.compositeArena) ~= "function" then return base end
    local ok, mixed = pcall(M.compositeArena, base, layers.field)
    if ok and mixed ~= nil then return mixed end
    return base
  end

  -- Custom bg wins over ROM, but only once the kind is known.
  if layers.bg ~= nil then
    return lockArena(withField(layers.bg))
  end

  if type(M.composeRomArena) == "function" then
    local rom = M.composeRomArena(game)
    if rom then
      return lockArena(withField(rom))
    end
  end
  -- No game yet (fight entry before the world facade is live): do not lock
  -- the PNG in, or the first draw could never upgrade to the ROM tiles.
  -- Field-only custom waits here too, so it can sit on the ROM stamp.
  if not game then return nil end

  local indoor = (kind == "indoor")
  if not indoor then
    pcall(function()
      local ow = M.overworldFrom(game)
      local map = ow and ow.map
      local id = (map and map.tileset and map.tileset.id)
        or (map and map.def and map.def.tileset)
      indoor = M.arenaIndoor(id, map and map.def)
    end)
  end
  local path = indoor and Config.BATTLEFIELD_ARENA_INDOOR or Config.BATTLEFIELD_ARENA
  if type(path) ~= "string" or path == "" then
    path = Config.BATTLEFIELD_ARENA
  end
  local img = loadArenaImage(modFacade, path)
  if img then
    return lockArena(withField(img))
  end
  if layers.field ~= nil then
    return lockArena(layers.field)
  end

  if type(path) == "string" and path ~= ""
      and modFacade and modFacade.log and modFacade.log.warn then
    modFacade.log:warn("could not load battlefield arena %s; top-down "
      .. "theatre paints the two-platform stand-in -- reinstall the mod so "
      .. "%s is present", tostring(path), tostring(path))
  end
  return nil
end

function M.arena()
  return arenaImage
end

-- ------- pure helpers

-- Seat HP contract, shared by M.cardModel and M.plateModel:
--   `hp` MAY already be a display clock. MediatedBattle puts sim truth in `hp`
--   and the display clock in `shownHp`; CoopBattle drains in place and passes
--   only `hp`. So `shownHp`, when present, is authoritative for anything drawn
--   and every renderer must compare / draw via (shownHp or hp) -- never `hp`
--   alone, or the card and the plate disagree mid-drain.
--
-- Two further display clocks are OPTIONAL and plate-only (M.plateModel reads
-- them; M.cardModel does not):
--   `expFrac`    0..1 progress toward the next level. nil means "this caller
--                has no exp data" -- the deliberate no-data state, and the
--                plate then draws no strip at all (peer and foe seats: their
--                own client drives their bar; a plate with no clock stays
--                pixel-for-pixel as it was -- the strip is fitted into the
--                plate's bottom inset, so it costs the rest of the plate
--                nothing). A number is clamped into 0..1.
--   `shownLevel` the level the pill displays. The engine's exp award mutates
--                mon.level instantly, so a filling bar would otherwise sit
--                under a level that already ticked; the caller bumps this at
--                the moment the fill wraps, leaving `level` as truth. nil
--                means "no separate clock" and the pill shows `level`.
-- Both are display-only: nothing in this file decides gameplay from them.
function M.cardModel(seat)
  seat = type(seat) == "table" and seat or {}
  local name = seat.name
  if type(name) ~= "string" or name == "" then
    name = type(seat.species) == "string" and seat.species or "?"
  end
  local level = math.max(1, math.floor(num(seat.level, 1)))
  local hp = math.max(0, math.floor(num(seat.hp, 0)))
  local maxHp = math.max(1, math.floor(num(seat.maxHp, hp > 0 and hp or 1)))
  if hp > maxHp then hp = maxHp end
  -- A Red / Gold seat's TOX is the PSN both carts' HUDs print (the badly
  -- poisoned flag sits beside the status byte); Gen 3 keeps its own TOX chip.
  local status = ClassicBattle.statusLabel(seat.status, onGen3())
  local confused = seat.confused == true
      or (type(seat.confused) == "number" and seat.confused > 0)
  local species = seat.species
  if type(species) ~= "string" then species = nil end
  local shown = clamp(math.floor(num(seat.shownHp, hp) + 0.5), 0, maxHp)
  return {
    name = name,
    level = level,
    hp = hp,
    shownHp = shown,
    maxHp = maxHp,
    status = status,
    confused = confused or nil,
    species = species,
    index = seat.index,
    icon = seat.icon,
    front = seat.front or seat.frontImage or seat.sprite,
  }
end

-- Draw geometry for one field mon. Pure (no love), so the headless suite can
-- assert the flip decision and the placement without a graphics context.
--   iw/ih  source image dimensions.
--   opts   x/y override the seat centre (bob + fx offsets); iconFrame selects
--          the 16×16 bag-icon fallback path; scale is an fx multiplier.
-- Ally seats carry facing == "right" and are mirrored so the two sides face
-- each other. Mirroring is a negative x-scale anchored at the sprite's right
-- edge — the engine's own idiom (SpriteRenderer.blitFrame, SummaryMenu).
function M.monDrawParams(mon, iw, ih, opts)
  mon = type(mon) == "table" and mon or {}
  opts = type(opts) == "table" and opts or {}
  local box = num(mon.drawW, M.MON_DRAW)
  iw = math.max(1, num(iw, M.ICON_SRC))
  ih = math.max(1, num(ih, M.ICON_SRC))
  local cx = num(opts.x, num(mon.x, 0))
  local cy = num(opts.y, num(mon.y, 0))
  local mul = num(opts.scale, 1)
  if mul < 0 then mul = 0 end

  local sc
  if opts.iconFrame and num(opts.iconSize, 16) > 16 then
    -- Gen 3's 32x32 party icon: whole pixels, about a box tall.
    local size = num(opts.iconSize, 32)
    iw, ih = size, size
    sc = math.max(1, math.floor(box / size + 0.5))
  elseif opts.iconFrame then
    -- 16×16 menu frame, integer scale for crisp pixels.
    iw, ih = 16, 16
    sc = math.max(2, math.floor(box / 16))
  elseif opts.integer then
    -- Gen 3: whole pixels only. A 64px battle pic in the 60px box is 0.94 of
    -- a pixel per pixel as a fit -- every sixteenth row and column dropped by
    -- the nearest filter, which reads as a smeared face. At 1x the art's own
    -- transparent margin absorbs the 4px, and a pic is never *shrunk* below
    -- its own size.
    sc = math.max(1, math.floor(math.min(box / iw, box / ih) + 0.5))
  else
    -- Aspect-correct fit inside the mon box (no smash / stretch).
    sc = math.min(box / iw, box / ih)
    -- Prefer integer-ish scale when close, for GB sprite crispness.
    if sc >= 1 then
      local rounded = math.floor(sc + 0.15)
      if rounded >= 1 and math.abs(sc - rounded) < 0.2 then sc = rounded end
    end
  end
  sc = sc * mul

  local dw, dh = iw * sc, ih * sc
  -- Front pics anchor near the feet so the bob reads as a hop on the grass;
  -- the square icon frame stays centred.
  local top = opts.iconFrame and (cy - dh / 2) or (cy - dh * 0.85)
  local flip = mon.facing == "right"
  return {
    scale = sc,
    flip = flip,
    sx = flip and -sc or sc,
    sy = sc,
    w = dw,
    h = dh,
    x = flip and (cx + dw / 2) or (cx - dw / 2),
    y = top,
  }
end

-- Persistent seat-plate model. Pure. Reads the same display clock the card
-- does (see the seat HP contract above M.cardModel), so the two can never
-- disagree; a caller that never animates (CoopBattle) reads `hp` as before.
function M.plateModel(seat)
  seat = type(seat) == "table" and seat or {}
  local base = M.cardModel(seat)
  local shown = base.shownHp
  local frac = 0
  if base.maxHp > 0 then frac = clamp(shown / base.maxHp, 0, 1) end
  local side = seat.side == "foe" and "foe" or "ally"
  -- Optional display clocks (see the seat HP contract above M.cardModel).
  -- Absent stays absent: nil expFrac is the no-data state the plate renders as
  -- "no strip", so a non-number must not become 0 here or a mediated plate
  -- would grow an empty bar it can never fill.
  -- NaN is refused, not clamped: it compares false against every bound, so
  -- `clamp` returns it unchanged and `math.floor` propagates it -- a plate
  -- that would draw a NaN-wide bar or print "Lv nan", and under drawPlate's
  -- pcall a throw there blanks the whole plate. Same self-comparison rule the
  -- CoopBattle producers apply before they ever put a number on these fields.
  local expFrac = tonumber(seat.expFrac)
  if expFrac ~= expFrac then expFrac = nil end
  if expFrac then expFrac = clamp(expFrac, 0, 1) end
  local shownLevel = tonumber(seat.shownLevel)
  if shownLevel ~= shownLevel then shownLevel = nil end
  if shownLevel then shownLevel = math.max(1, math.floor(shownLevel)) end
  -- The trainer the monster fights for, on a side with two (a Gen 3 solo
  -- double's pair, its partner); absent is a side with one, and nothing is
  -- drawn for it.
  local owner = seat.owner
  if type(owner) ~= "string" or owner == "" then owner = nil end
  return {
    name = truncate(base.name, 10),
    level = base.level,
    hp = base.hp,
    shownHp = shown,
    maxHp = base.maxHp,
    frac = frac,
    status = base.status,
    confused = base.confused,
    side = side,
    expFrac = expFrac,
    shownLevel = shownLevel,
    owner = owner and truncate(owner, M.PLATE_OWNER_CHARS) or nil,
  }
end

-- ------- the roster chip's contents
--
-- Four ball states, and they are the classic row's four:
--
--   ok      standing, nothing wrong with it
--   status  standing, carrying a condition
--   ko      down
--   none    this party slot was never filled
--
-- `ko` before `status` when both could apply: a fainted monster's status field
-- is still whatever put it there, and asking about the status first would draw
-- a spent ball as merely poisoned.
M.ROSTER_OK = "ok"
M.ROSTER_STATUS = "status"
M.ROSTER_KO = "ko"
M.ROSTER_NONE = "none"

-- Two dialects of "a party" reach this, and both are ordinary:
--
--   * a list of monsters -- anything with `hp` and `status`, which is what a
--     locally-held party is: CoopBattle's `slot.party`, MediatedBattle's
--     `mine`, an engine `save.party`.
--   * a roster STRING -- "oosx" -- which is what a referee publishes about a
--     seat this client never uploaded and can therefore never hold sheets for
--     (`Wire.battleTeam`, one character per member).
--
-- Both are accepted here rather than normalised at each of the four call sites,
-- because the difference between them is not a difference about the chip: it is
-- a difference about whether this client happens to own the party, and the chip
-- draws the same thing either way.
local ROSTER_TOKENS = {
  o = M.ROSTER_OK, s = M.ROSTER_STATUS, x = M.ROSTER_KO,
}

local function rosterBall(entry)
  if type(entry) == "string" then
    return ROSTER_TOKENS[entry] or M.ROSTER_NONE
  end
  if type(entry) ~= "table" then return M.ROSTER_NONE end
  -- A monster with no HP figures at all is a sheet this build cannot read, not
  -- an empty slot: it is still a monster the trainer brought, and `ko` is the
  -- reading that never tells a player their opponent has less than they do.
  local hp = tonumber(entry.hp)
  if hp == nil or hp ~= hp or hp <= 0 then return M.ROSTER_KO end
  local status = entry.status
  if type(status) == "string" and status ~= "" then return M.ROSTER_STATUS end
  return M.ROSTER_OK
end

-- nil when this human has no roster to publish -- an NPC nobody described, or
-- the empty side of a wild fight. A chip is never drawn empty: six blank rings
-- under a name says "this trainer has nothing", which is a different and much
-- worse claim than saying nothing at all.
function M.rosterModel(human)
  human = type(human) == "table" and human or {}
  local party = human.party
  local balls, held = {}, 0
  if type(party) == "string" then
    for i = 1, math.min(#party, M.ROSTER_SLOTS) do
      balls[i] = rosterBall(party:sub(i, i))
      held = held + 1
    end
  elseif type(party) == "table" then
    for i = 1, math.min(#party, M.ROSTER_SLOTS) do
      balls[i] = rosterBall(party[i])
      held = held + 1
    end
  end
  if held == 0 then return nil end
  for i = held + 1, M.ROSTER_SLOTS do balls[i] = M.ROSTER_NONE end
  -- Truncated to the name column rather than fitted at draw time, so the model
  -- is assertable headless and two chips never disagree about how long a name
  -- may be.
  local name = human.name
  if type(name) ~= "string" or name == "" then name = "TRAINER" end
  return {
    name = truncate(name, 8),
    balls = balls,
    -- What the row adds up to, kept because a caller (and the suite) should not
    -- have to re-walk the list to ask the question the chip exists to answer.
    held = held,
    standing = (function()
      local n = 0
      for i = 1, held do
        if balls[i] ~= M.ROSTER_KO then n = n + 1 end
      end
      return n
    end)(),
  }
end

-- ------- fx math
--
-- The battle owns the clock and hands each effect a progress t in 0..1; every
-- shape below is a pure function of t, so a frame is reproducible and the
-- suite can assert it headlessly.

M.FX_LUNGE = 14 -- peak px toward the midline, reached at t == 0.5
M.FX_SHAKE = 3 -- peak whole-field jolt, px
M.FX_HUD_SHAKE = 4 -- peak plate jolt, px (Red's ENEMY_HUD_SHAKE_ANIM)
-- Red's follow-on shakes (pokered PlayApplyingAttackAnimation's
-- AnimationTypePointerTable, run behind a clip that left one -- see
-- MediatedBattle.followShake): the field slides right and back, horizontally
-- only, as rWX does.  Peaks keep the cart's proportions under FX_SHAKE (the
-- overscan drawArena reserves): ShakeScreenHorizontallySlow's 6 px is the
-- full FX_SHAKE, Slow2's 3 px half of it, Light's 2 px a third.  Spans are the
-- routines' own frame counts at 60 fps -- Slow `lb bc, 6, 2`: 6 steps out and
-- 6 back at 2 frames each, twice (48 frames); Slow2 `lb bc, 3, 2` (24);
-- PredefShakeScreenHorizontally `ld b, 2`: 2 px then 1, 5 frames out and 4
-- back each (18).  The screens hold their queue for the span.
M.FX_FOLLOW_SHAKE = { slowshake = 3, slowshake2 = 1.5, lightshake = 1 }
M.FX_FOLLOW_SPAN = { slowshake = 0.8, slowshake2 = 0.4, lightshake = 0.3 }
M.FX_FAINT_DROP = 0.5 -- fraction of the mon box a fainting seat sinks
M.FX_BALL_R = 5 -- pokéball radius (a ~10px ball on a 60px mon)
M.FX_BALL_LIFT = 46 -- peak px the arc rises above the straight line
M.FX_BALL_SPIN = math.pi * 2.5 -- radians of spin across the whole throw
M.FX_WOBBLE_ANGLE = 0.35 -- ≈20° peak rock, three rocks per SHAKE row
M.FX_POOF_R = 30 -- outer ring radius at the end of a poof
-- Dig / Fly vanish: slide a whole icon-height so the sprite leaves the seat
-- before `hidden` sticks. Original geometry — no ROM battle_anims.
M.FX_DIG_DROP = 0.90
M.FX_FLY_LIFT = 0.95
-- Gen 3's general clips move the monster itself (Vfx.GENERAL_LOOK3's motion
-- beats; pret data/battle_anim_scripts.s): `sway` -- side to side, toward the
-- midline first (AnimTask_SwayMon after the bait lands, the Safari monster
-- turning to watch, AnimTask_RotateMonToSideAndRestore 16, +-96); `nod` -- a
-- dip and back, twice (the eating monster's RotateMonToSideAndRestore 8, 136
-- run twice); `tremble` -- a quick shiver (AnimTask_ShakeMon2's 2 px then 4,
-- a frame each, the scared monster; AnimTask_ShakeMon / ShakeMonInPlace
-- under a trap's squeeze, FOCUS PUNCH's focus and a FUTURE SIGHT / DOOM
-- DESIRE landing, each at this one peak -- a beat's span says how long).
-- Peaks in arena px, sized for the 60px monster against the 64px GBA pic the
-- cart moves; original curves, no ROM tables.  Spans are the screens' default
-- life for each (a beat may carry its own, and a `wait` -- a fraction of that
-- life at rest before it moves).
M.FX_SWAY = 6
M.FX_NOD = 5
M.FX_TREMBLE = 3
M.FX_MOTION_SPAN = { sway = 0.60, nod = 0.60, tremble = 0.45 }

-- ------- particle fx
--
-- A `vfx` entry is one emission from src/Vfx.lua's catalogue -- a move, a bag
-- item, a condition landing, a stat stage moving -- and it is the one fx kind
-- that carries its own look on the record rather than being named by `kind`:
-- `style`, `palette`, `delivery`, `scale`, `intensity` and `seed`, plus the
-- seat it lands on (`side` / `seatIndex`) and, for the deliveries that travel,
-- the seat it came from (`fromSide` / `fromSeat`) or the side whose trainer
-- threw it (`fromTrainer`, "ally" | "foe": the Safari's throws -- `vfxOrigin`).
--
-- It is field-level, not a seat modifier: nothing about it moves, tints or
-- hides the monster it plays over (`M.fxSeat` skips it by construction), so an
-- effect can never be the reason a sprite goes missing.
M.FX_VFX_R = 34        -- a burst's radius on a 60px monster, at scale 1
M.FX_VFX_FIELD = 2.4   -- ...times this for a `field` delivery (Earthquake)
M.FX_VFX_TRAVEL = 0.5  -- fraction of a projectile's life spent in the air
M.FX_VFX_TRAIL = 5     -- motes behind a projectile's core
M.FX_BEAM_W = 11       -- a beam's half-width at its widest, px

local NO_FX = {
  dx = 0, dy = 0, alpha = 1, scale = 1, flash = 0,
  -- The seat's mon is inside a ball (ball / wobble): draw nothing for it.
  hidden = false,
}

-- The kinds that are *seat modifiers* -- they move, tint, shrink or hide the
-- monster standing on a seat -- as against the field-level kinds (`shake`,
-- `ball`, `poof`, `vfx`) which draw something of their own and leave the
-- occupant alone.
--
-- Tested before anything else in `M.fxSeat` and not merely absent from its
-- if-chain, because the chain allocates its accumulator the moment a side
-- matches: a particle effect on the ally side would have handed every ally
-- seat a fresh table holding exactly the neutral values, which is a per-frame
-- allocation for nothing and -- since callers compare against the shared
-- NO_FX -- a record that is equal in value but not identical.
local SEAT_FX = {
  lunge = true, flash = true, faint = true, spawn = true,
  recall = true, wobble = true, evolve = true,
  dig = true, fly = true, emerge = true,
  sway = true, nod = true, tremble = true,
}

local function fxT(v)
  return clamp(num(v, 0), 0, 1)
end

-- Out and back, peaking mid-effect.
function M.fxLunge(t)
  return math.sin(math.pi * fxT(t))
end

-- Two white pulses across the effect, the second weaker.
function M.fxFlash(t)
  t = fxT(t)
  return math.abs(math.sin(t * math.pi * 2)) * (1 - t * 0.4)
end

-- Decaying wobble; the sign alternates so it reads as a jolt, not a slide.
function M.fxShake(t)
  t = fxT(t)
  return math.sin(t * math.pi * 6) * (1 - t)
end

-- Sink fraction (0..1 of FX_FAINT_DROP) and remaining alpha.
function M.fxFaint(t)
  t = fxT(t)
  return t * t, 1 - t
end

-- A motion's own progress once its rest (`wait`, 0..1 of the life) is over:
-- 0 throughout the rest, then 0..1 over what is left.  No wait is no rest.
function M.fxWaited(t, wait)
  t = fxT(t)
  local w = clamp(num(wait, 0), 0, 0.95)
  if w <= 0 then return t end
  if t <= w then return 0 end
  return (t - w) / (1 - w)
end

-- Side to side, twice, at rest at both ends (the sign is the first lean).
function M.fxSway(t)
  return math.sin(fxT(t) * math.pi * 4)
end

-- Down and back, twice: 0..1 of the dip, at rest at both ends.
function M.fxNod(t)
  return math.abs(math.sin(fxT(t) * math.pi * 2))
end

-- A fast shiver that eases off, at rest at both ends.
function M.fxTremble(t)
  t = fxT(t)
  return math.sin(t * math.pi * 16) * (1 - t * 0.5)
end

-- Scale-up with a slight overshoot (back-out): 0 at t == 0, 1 at t == 1.
function M.fxSpawn(t)
  local u = fxT(t) - 1
  local c1 = 1.70158
  return 1 + (c1 + 1) * u * u * u + c1 * u * u
end

-- ------- ball-flow fx (throw → wobble → poof / recall)
--
-- Same rule as everything above: pure functions of t, so the arc, the rock and
-- the burst are reproducible frame by frame and assertable headlessly. The
-- ball itself is original vector art (see drawPokeball) -- no ROM pixels.
--
-- A `ball` entry carries one optional field beyond the shared kind / side /
-- seatIndex / t: `own = true` marks a SEND -- the seat's own trainer throwing
-- their own monster out -- and flips which side the arc launches from (see
-- ballOrigin). Absent means a catch throw, which is what every ball was before
-- send-outs grew one. Nothing else reads it: the flight, the rock and the
-- burst are the same shapes either way.

-- Travel fraction, arc lift (0..1, peaking at t == 0.5) and spin angle.
function M.fxBall(t)
  t = fxT(t)
  return t, 4 * t * (1 - t), t * M.FX_BALL_SPIN
end

-- The ball's position on a parabolic arc from (x0,y0) to (x1,y1), plus its
-- spin. Straight-line interpolation with the lift subtracted, so the landing
-- point is exact at t == 1 whatever the lift.
function M.fxBallPoint(x0, y0, x1, y1, t)
  x0, y0 = num(x0, 0), num(y0, 0)
  x1, y1 = num(x1, 0), num(y1, 0)
  local u, lift, spin = M.fxBall(t)
  return x0 + (x1 - x0) * u,
    y0 + (y1 - y0) * u - M.FX_BALL_LIFT * lift,
    spin
end

-- Rock angle, radians. Three half-swings with alternating sign, at rest at
-- both ends so consecutive SHAKE rows join without a snap.
function M.fxWobble(t)
  return math.sin(fxT(t) * math.pi * 3) * M.FX_WOBBLE_ANGLE
end

-- Expansion fraction (ease-out) and remaining alpha.
function M.fxPoof(t)
  t = fxT(t)
  local u = 1 - t
  return 1 - u * u, u
end

-- Shrink factor and remaining alpha for a mon being pulled into its ball.
-- No offset is needed: field pics are feet-anchored (monDrawParams), so a
-- shrinking sprite already collapses onto the spot the ball sits on.
function M.fxRecall(t)
  t = fxT(t)
  return 1 - t, 1 - t
end

-- Fold the ctx fx list into one seat's draw modifiers. An absent or empty list
-- yields the shared neutral record NO_FX, so a caller that passes no fx draws
-- unchanged; what fxSeat returns is read-only to callers, never mutated.
-- An entry with no seatIndex applies to every seat on its side.
function M.fxSeat(fx, side, seatIndex)
  local out = nil
  for _, e in ipairs(listOf(fx)) do
    if type(e) == "table" and SEAT_FX[e.kind] and e.side == side
       and (e.seatIndex == nil or e.seatIndex == seatIndex) then
      out = out or {
        dx = 0, dy = 0, alpha = 1, scale = 1, flash = 0, hidden = false,
      }
      if e.kind == "lunge" then
        -- Toward the midline: allies charge right, foes left.
        local dir = side == "foe" and -1 or 1
        out.dx = out.dx + dir * M.FX_LUNGE * M.fxLunge(e.t)
      elseif e.kind == "flash" then
        local f = M.fxFlash(e.t)
        if f > out.flash then out.flash = f end
      elseif e.kind == "evolve" then
        -- Faster than a hit flash: fxFlash is two pulses over the whole
        -- duration, and this movie lasts ~6s, so that envelope would sit
        -- dim for most of the swap. The pic is already trading places on
        -- the cart's accelerating loop; this is the silhouette on top.
        local t = fxT(e.t)
        local f = math.abs(math.sin(t * math.pi * 16)) * (0.4 + 0.6 * t)
        if f > out.flash then out.flash = f end
      elseif e.kind == "faint" then
        local drop, alpha = M.fxFaint(e.t)
        out.dy = out.dy + drop * M.MON_DRAW * M.FX_FAINT_DROP
        if alpha < out.alpha then out.alpha = alpha end
      elseif e.kind == "spawn" then
        out.scale = out.scale * M.fxSpawn(e.t)
      elseif e.kind == "recall" then
        local s, alpha = M.fxRecall(e.t)
        out.scale = out.scale * s
        if alpha < out.alpha then out.alpha = alpha end
      elseif e.kind == "wobble" then
        -- The mon is inside the ball while it rocks on the ground: the seat
        -- draws nothing (not even its shadow) until a poof breaks it out.
        -- `ball` deliberately does NOT hide: the arc is still in the air, and
        -- the occupant only goes in when the recall (HIDEPIC) plays. Hiding on
        -- the throw put the mon inside the ball before the ball arrived, which
        -- is the chronology the flows in MediatedBattle / CoopBattle fixed. A
        -- ball aimed at an empty seat has nothing to hide either way, and a
        -- `recall` held at t == 1 still reads invisible through scale/alpha 0.
        out.hidden = true
      elseif e.kind == "dig" then
        -- Slide down into the field, then stay gone (held at t == 1).
        local t = fxT(e.t)
        out.dy = out.dy + M.MON_DRAW * M.FX_DIG_DROP * t
        if 1 - t < out.alpha then out.alpha = 1 - t end
        if t >= 1 then out.hidden = true end
      elseif e.kind == "fly" then
        -- Lift off the field, then stay gone (held at t == 1).
        local t = fxT(e.t)
        out.dy = out.dy - M.MON_DRAW * M.FX_FLY_LIFT * t
        if 1 - t < out.alpha then out.alpha = 1 - t end
        if t >= 1 then out.hidden = true end
      elseif e.kind == "emerge" then
        -- Come back for the hitting turn. Same back-out as a send-out spawn.
        out.scale = out.scale * M.fxSpawn(e.t)
      elseif e.kind == "sway" then
        -- Gen 3's general clips (M.FX_SWAY): toward the midline first.
        local dir = side == "foe" and -1 or 1
        out.dx = out.dx + dir * M.FX_SWAY * M.fxSway(M.fxWaited(e.t, e.wait))
      elseif e.kind == "nod" then
        out.dy = out.dy + M.FX_NOD * M.fxNod(M.fxWaited(e.t, e.wait))
      elseif e.kind == "tremble" then
        out.dx = out.dx + M.FX_TREMBLE * M.fxTremble(M.fxWaited(e.t, e.wait))
      end
    end
  end
  if not out then return NO_FX end
  if out.scale < 0 then out.scale = 0 end
  return out
end

-- AnimationShakeScreenHorizontallySlow's travel, 0..1 of the peak: out one
-- step at a time and back to rest, twice (`c` = 2) -- a triangle, never left
-- of rest (rWX only grows from 7).
function M.fxSlowShake(t)
  t = fxT(t)
  local phase = (t * 2) % 1
  if t >= 1 then phase = 0 end
  return 1 - math.abs(2 * phase - 1)
end

-- PredefShakeScreenHorizontally's travel with `b` = 2, 0..1 of the peak: the
-- full step out and home, then half of it out and home (each 5 frames out,
-- 4 back).
function M.fxLightShake(t)
  t = fxT(t)
  if t >= 1 then return 0 end
  local half = (t < 0.5) and 1 or 0.5
  local phase = (t * 2) % 1
  return (phase < 5 / 9) and half or 0
end

-- Is `kind` a field-wide shake (`fxFieldShake` reads it, side and seat
-- ignored)?  The co-op screen asks before it projects an effect onto seats.
function M.isFieldShake(kind)
  return kind == "shake" or M.FX_FOLLOW_SHAKE[kind] ~= nil
end

-- Whole-field jolt. `shake` is field-wide, so side / seatIndex are ignored;
-- so are Red's follow-on shakes (`FX_FOLLOW_SHAKE`), which slide it
-- horizontally alone.  The fold is clamped: a multi-hit move stacks three to
-- five live shakes, and their unclamped sum would walk the field past the
-- outset drawArena reserves and uncover the canvas edge.
function M.fxFieldShake(fx)
  local dx, dy = 0, 0
  for _, e in ipairs(listOf(fx)) do
    if type(e) == "table" and e.kind == "shake" then
      local t = fxT(e.t)
      -- `amp`: a share of the full jolt, by the weight of the move behind it.
      local amp = M.FX_SHAKE * clamp(num(e.amp, 1), 0, 1)
      dx = dx + amp * M.fxShake(t)
      dy = dy + amp * 0.6 * math.cos(t * math.pi * 5) * (1 - t)
    elseif type(e) == "table" and (e.kind == "slowshake" or e.kind == "slowshake2") then
      dx = dx + M.FX_FOLLOW_SHAKE[e.kind] * M.fxSlowShake(e.t)
    elseif type(e) == "table" and e.kind == "lightshake" then
      dx = dx + M.FX_FOLLOW_SHAKE.lightshake * M.fxLightShake(e.t)
    end
  end
  return clamp(dx, -M.FX_SHAKE, M.FX_SHAKE), clamp(dy, -M.FX_SHAKE, M.FX_SHAKE)
end

-- One seat's plate jolting side to side: pokered EnemyHUDShakeAnim
-- (SE_SHAKE_ENEMY_HUD), which PoisonEffect and FreezeBurnParalyzeEffect play
-- on a side-effect status the player's move landed -- the HUD of the monster
-- it landed on shakes and the field holds still.  `hudshake` FX on that seat
-- (side and seatIndex as `fxSeat` reads them); clamped like the field's.
function M.fxPlateShake(fx, side, seatIndex)
  local dx = 0
  for _, e in ipairs(listOf(fx)) do
    if type(e) == "table" and e.kind == "hudshake" and e.side == side
       and (e.seatIndex == nil or e.seatIndex == seatIndex) then
      dx = dx + M.FX_HUD_SHAKE * M.fxShake(e.t)
    end
  end
  return clamp(dx, -M.FX_HUD_SHAKE, M.FX_HUD_SHAKE)
end

-- dir -1 / +1; wraps. `current` is 1-based index into `targets`, or a seat
-- table matched by identity / index. Returns the new 1-based index (or nil).
function M.nextTarget(targets, current, dir)
  targets = listOf(targets)
  local n = #targets
  if n == 0 then return nil end
  dir = (tonumber(dir) or 1) >= 0 and 1 or -1

  local idx = nil
  if type(current) == "number" then
    idx = math.floor(current)
  elseif type(current) == "table" then
    for i, seat in ipairs(targets) do
      if seat == current then
        idx = i
        break
      end
      if seat and current.index ~= nil and seat.index == current.index then
        idx = i
        break
      end
    end
  end
  if not idx or idx < 1 or idx > n then idx = 1 end
  local nextIdx = ((idx - 1 + dir) % n) + 1
  return nextIdx
end

local function humanFacing(side)
  if side == "foe" then return "left" end
  return "right"
end

-- ------- the one row stack
--
-- Every vertical stack on this field -- a side's trainers, a side's mons --
-- comes out of this. Count evenly spaced rows, centred on `centerY`, kept
-- inside minY..maxY: the whole stack slides to fit before any single row is
-- clamped, so the spacing stays even and the order never collapses. If even
-- the tightest slide will not fit, the gap tightens instead. `minGap` (default
-- 1) is the floor nothing may cross -- mons pass MON_DRAW so two boxes in one
-- column never interpenetrate; trainers leave the default. Two calls with the
-- same count / gap / centre / bounds / floor return the same ys, which is what
-- makes a trainer and the mon it sent out share a row.
local function rowStack(count, gap, centerY, minY, maxY, minGap)
  local ys = {}
  count = math.floor(num(count, 0))
  if count < 1 then return ys end
  if maxY < minY then maxY = minY end
  local floor = math.max(1, math.floor(num(minGap, 1)))
  if count > 1 then
    gap = math.max(floor, math.min(gap, math.floor((maxY - minY) / (count - 1))))
  end
  local span = (count - 1) * gap
  local top = centerY - span / 2
  if top + span > maxY then top = maxY - span end
  if top < minY then top = minY end
  for i = 1, count do
    ys[i] = clamp(math.floor(top + (i - 1) * gap + 0.5), minY, maxY)
  end
  return ys
end

-- Plate height + inter-plate gap for a side showing `n` plates. 1- and 2-wide
-- keep the full PLATE_H / PLATE_GAP; 3-wide switches to the compact pair so the
-- stack still clears the mon columns and leaves a trainer dodge band.
local function plateStackMetrics(n)
  n = math.floor(num(n, 0))
  if n >= 3 then return M.PLATE_H_3, M.PLATE_GAP_3 end
  return M.PLATE_H, M.PLATE_GAP
end

-- The plate stacks, as pure functions of how many plates a side shows. These
-- mirror the stacking M.layout does below; placement has to know where the HUD
-- will land before the HUD is built.
local function allyPlateTop(n)
  n = math.floor(num(n, 0))
  if n < 1 then return M.FIELD_BOTTOM end
  local h, g = plateStackMetrics(n)
  return M.FIELD_BOTTOM - M.PLATE_PAD - n * h - (n - 1) * g
end

local function foePlateBottom(n)
  n = math.floor(num(n, 0))
  if n < 1 then return M.FIELD_TOP end
  local h, g = plateStackMetrics(n)
  return M.PLATE_PAD + n * h + (n - 1) * g
end

-- Exported for shot drivers / suite layout asserts (same arithmetic layout uses).
M.plateStackMetrics = plateStackMetrics
M.allyPlateTop = allyPlateTop
M.foePlateBottom = foePlateBottom

-- A seat only earns a plate if it carries HP figures (M.layout skips the rest
-- rather than publish a 0/1 bar), so that -- not the seat count -- is what the
-- rows have to dodge.
local function platedCount(seats)
  local n = 0
  for _, seat in ipairs(seats) do
    if type(seat) == "table" and (tonumber(seat.maxHp) or tonumber(seat.hp)) then
      n = n + 1
    end
  end
  return n
end

-- ------- the plate dodge, per occupant column
--
-- A row is not a point: it is one or two OCCUPANTS, each a column of its own
-- width standing at its own x with its own vertical reach around the row's y.
-- A column only has a plate stack to dodge if it overlaps that stack in x, and
-- how far it must be pushed depends on how far IT reaches, not on how far some
-- other occupant of the same row reaches. Both facts matter here, because the
-- two columns differ on both counts: the mon column sits inboard (at the
-- shipped MON_PITCH_INSET it clears the HUD entirely) and reaches a whole
-- feet-anchored pic upward, while the trainer column sits in the outer margin
-- directly over the plates and reaches half a sprite each way.
--
-- Keying the dodge on the mon column alone -- what the first row-paired build
-- did -- silently regressed the bug it was written to fix: with the mons
-- inboard nothing dodged, and the paired trainer riding the mon's row walked
-- straight back into the plates.
local function occupantMon(side)
  local bob = M.MON_BOB_MARGIN
  return {
    x = (side == "foe") and M.MON_COLUMN_FOE or M.MON_COLUMN_ALLY,
    half = math.floor(M.MON_DRAW / 2),
    -- Feet-anchored art plus the contact shadow, both widened by the bob.
    up = M.MON_ART_RISE + bob,
    down = M.MON_SHADOW_DROP + bob,
  }
end

local function occupantHuman(side)
  local w, h = G3.humanBox()
  local half = math.floor(w / 2)
  -- Gen 1 / Gen 2 reserve half a (square) figure each way, as they always
  -- have. Gen 3's figure stands on its row: G3.drawHuman puts the feet on the
  -- row y, so its whole reach is above it and none below. A walker's 16x32
  -- frame is headroom for its top 8 rows, so an ally (always a walker) reaches
  -- M.HUMAN_REACH3; the foe edge may carry an NPC's 64px trainer pic, so it
  -- reserves the whole frame.
  local up, down = half, half
  if onGen3() then up, down = (side == "foe") and h or M.HUMAN_REACH3, 0 end
  return {
    x = (side == "ally") and (HUMAN_PAD + half)
      or (M.WIDTH - HUMAN_PAD - half),
    half = half,
    up = up,
    down = down,
  }
end

-- Narrow minY..maxY so that no occupant standing over `side`'s own plate stack
-- overlaps it. Ally plates climb from the field floor, so an ally band loses
-- its bottom; foe plates descend from the top edge, so a foe band loses its
-- top. That asymmetry is the whole reason the two sides sit at different
-- heights in a plated 2v2 -- the diagrams pair a trainer with THEIR mon, they
-- never ask the two sides to share rows.
local function dodgePlates(side, plates, minY, maxY, occupants)
  if plates < 1 then return minY, maxY end
  local left = (side == "foe")
    and (M.WIDTH - M.PLATE_W - M.PLATE_PAD) or M.PLATE_PAD
  for _, occ in ipairs(occupants) do
    local overPlates = (occ.x + occ.half) > left
      and (occ.x - occ.half) < (left + M.PLATE_W)
    if overPlates then
      if side == "foe" then
        minY = math.max(minY,
          foePlateBottom(plates) + occ.up + M.MON_PLATE_CLEAR)
      else
        maxY = math.min(maxY,
          allyPlateTop(plates) - occ.down - M.MON_PLATE_CLEAR)
      end
    end
  end
  return minY, maxY
end

-- Dodging the HUD is worth it only while the rows can still be told apart.
-- A tall enough plate stack can eat the band outright; putting every seat on
-- one pixel is a worse picture than a sprite behind a translucent panel -- so
-- past this floor the caller drops the narrowing, or (better, when it has the
-- option) drops the T-P pairing and lets each stack dodge on its own terms.
-- 3-wide plates use PLATE_H_3 / PLATE_GAP_3 so the trainer dodge still holds
-- at n=3 rather than relying on this drop as the only path.
local function bandHolds(count, gap, minY, maxY)
  return (maxY - minY) >= (count - 1) * math.ceil(gap / 2)
end

-- The strict form: does this band hold the stack at its FULL pitch, with no
-- tightening at all? bandHolds asks whether the dodge leaves a picture worth
-- having; this asks whether it leaves the picture we asked for. The pairing
-- decision needs the strict one -- a shared row list is only worth taking if
-- the mons keep their whole gap on it, and the plated ally band (61px against
-- a 84px pitch) is exactly the case where accepting a "holds" verdict would
-- push the two mon boxes back on top of each other.
local function bandFits(count, gap, minY, maxY)
  return (maxY - minY) >= (count - 1) * gap
end

-- The row ys for one side's mons -- and, when that side fields as many
-- trainers as mons AND the joint band holds the full row pitch, for its
-- trainers too. Returns the rows and whether the trainers may share them.
--
-- The two stacks are DECOUPLED by design: the mons' band is the mons' own
-- (pitch feet rule, plus the plate dodge for the mon column, which at the
-- shipped inset does not overlap the HUD at all), so the mon rows keep
-- MON_ROW_GAP wherever the field can hold it. A trainer's band is much
-- tighter on a plated side -- the trainer column stands directly over its own
-- plate stack -- and where the two cannot be reconciled it is the SHARED ROW
-- that gives, never the mon pitch.
--
-- Vertical band, in order of who wins:
--   * the drawn pic may not leave the field at the top (it rises ART_RISE
--     above the seat centre, plus the bob);
--   * feet and contact shadow must stay ON the painted pitch -- the head is
--     allowed to rise past the top line, exactly as a standing figure does in
--     the art's perspective, but the ground contact is not;
--   * nothing sharing these rows may end up under the side's OWN plate stack.
-- The stack is then centred on the field's own centre line and slid only as far
-- as the band forces, so a 1v1 keeps the y=140 the owner already likes.
--
-- Counts, not seat lists: the rows depend on nothing else about a seat than
-- how many there are and how many of them are plated, and M.seatAnchor has to
-- reproduce them for a seat that has no entry in any list yet (see there).
local function sideRows(side, count, plates, humanCount)
  count = math.max(0, math.floor(num(count, 0)))
  plates = math.max(0, math.floor(num(plates, 0)))
  if count == 0 then return {}, false end
  local bob = M.MON_BOB_MARGIN
  local baseMin = math.max(
    M.FIELD_TOP + M.MON_ART_RISE + bob,
    M.PITCH_TOP - M.MON_FEET_DROP + bob)
  local baseMax = M.PITCH_BOTTOM - M.MON_SHADOW_DROP - bob
  local mon = occupantMon(side)

  -- What the mons alone need. At the shipped inset this is the base band --
  -- the mon column clears the HUD horizontally -- but the arithmetic stays
  -- honest if the inset is retuned outboard again. Drop the dodge only when
  -- the narrowed band cannot keep seats MON_DRAW apart; with PLATE_H_3 the
  -- 3-wide trainer path still holds, so this drop is no longer the n=3 path.
  local monMin, monMax = dodgePlates(side, plates, baseMin, baseMax, { mon })
  if not bandFits(count, M.MON_DRAW, monMin, monMax) then
    monMin, monMax = baseMin, baseMax
  end

  -- Shared rows: the trainers take these very rows, so the trainer column's
  -- clearance constrains them too -- and only at the FULL pitch (bandFits, not
  -- bandHolds). Where the joint band has the room, nothing changes and T and P
  -- sit on one y exactly: every unplated side, and the plated FOE side, whose
  -- plates descend from the top edge and leave 132..241 behind. Where it does
  -- not -- the plated ALLY side, pinched to 87..148 by its own bottom-left
  -- stack -- the SHARED ROW is what gives: the mons keep their pitch on their
  -- own band and the trainers get their own dodged stack in placeHumans,
  -- centred on the same field centre line, so trainer i still stands beside
  -- mon i by index with some vertical drift between them. Compressing the rows
  -- instead would put the two mon boxes back on top of each other (the R4
  -- complaint), and abandoning the dodge instead would put the trainers back
  -- in the HUD; the drift costs the least of the three.
  local paired = count > 0 and humanCount == count
  local minY, maxY = monMin, monMax
  if paired then
    local pairMin, pairMax = dodgePlates(side, plates, baseMin, baseMax,
      { mon, occupantHuman(side) })
    if bandFits(count, M.MON_ROW_GAP, pairMin, pairMax) then
      minY, maxY = pairMin, pairMax
    else
      paired = false
    end
  end

  local centerY = M.FIELD_TOP + math.floor(M.FIELD_HEIGHT / 2)
  return rowStack(count, M.MON_ROW_GAP, centerY, minY, maxY, M.MON_DRAW), paired
end

-- `rows` is that side's mon row list, and `paired` is sideRows' verdict on
-- whether the trainers may stand on it. A trainer stands BESIDE their own mon
-- -- same row, same y -- whenever the side fields one trainer per mon and the
-- joint band had room for the stack at its full pitch. When the counts
-- disagree (a wild side has no trainers at all; an NPC fields one trainer
-- behind two mons; a spectator adds a trainer with no mon of their own), or
-- the shared row had to be given up under plate pressure, the trainers fall
-- back to their own stack. That stack is built from the SAME field centre line
-- the mon stack is, so the pairing survives as an index one -- trainer i is
-- still the i-th from the top, still beside mon i, just not on its exact y --
-- and where there is no pairing to keep at all the two stacks simply
-- interleave, which is the owner's second diagram: a lone mon sitting between
-- the other side's two rows.
local function placeHumans(humans, side, rows, paired, plates, out)
  humans = listOf(humans)
  rows = type(rows) == "table" and rows or {}
  local count = #humans
  if count == 0 then return end

  local facing = humanFacing(side)
  local occ = occupantHuman(side)
  local x = occ.x

  -- Trainers sit on the FIELD's vertical centre, not the canvas': the bottom
  -- MENU_BAND belongs to the message / command menus, so a canvas-centred
  -- sprite would stand under them. A side's trainers stack symmetrically about
  -- that centre, and the whole stack is clamped so every sprite stays fully
  -- inside FIELD_TOP..FIELD_BOTTOM (never in the letterbox above the arena).
  local centerY = M.FIELD_TOP + math.floor(M.FIELD_HEIGHT / 2)
  -- occ.up / occ.down are both half a figure on Gen 1 / Gen 2 (the bounds
  -- they always had); Gen 3's figure stands on its row and reaches only up
  -- (see occupantHuman).
  local minY = M.FIELD_TOP + occ.up + HUMAN_EDGE_PAD
  local maxY = M.FIELD_BOTTOM - occ.down - HUMAN_EDGE_PAD
  local stackGap = G3.humanStackGap()
  local drawW, drawH = G3.humanBox()
  if onGen3() then
    -- The roster chips own this side's free corner (allies down from the
    -- top-left, foes up from the bottom-right -- M.layout) and the trainer
    -- column runs straight through it. A 32px Gen 1 figure never reached that
    -- far from the field centre; a 64px Gen 3 one does, so its band stops at
    -- the chips' edge.
    local chips = 0
    for _, human in ipairs(humans) do
      if M.rosterModel(human) then chips = chips + 1 end
    end
    if chips > 0 then
      local stackH = chips * M.ROSTER_H + (chips - 1) * M.ROSTER_STACK_GAP
      if side == "foe" then
        maxY = math.min(maxY, M.FIELD_BOTTOM - M.ROSTER_MARGIN - stackH - occ.down - 2)
      else
        minY = math.max(minY, M.FIELD_TOP + M.ROSTER_MARGIN + stackH + occ.up + 2)
      end
      if maxY < minY then maxY = minY end
    end
  end
  local ys
  -- Side by side rather than stacked (Gen 3, M.HUMAN_ROW_PITCH3): a column
  -- step per figure, inboard from the trainer column.
  local rowStep = nil
  if paired and #rows == count then
    -- Paired: take the mons' own rows verbatim. sideRows already folded this
    -- column's plate clearance into the band they came out of, so re-clamping
    -- here could only break an alignment it can never be needed to fix.
    ys = rows
  else
    -- Unpaired, but not unconstrained: an own stack dodges the plates on
    -- exactly the terms the paired band would have. A trainer with no mon of
    -- their own has no more business standing inside the HUD than one with.
    local dodgeMin, dodgeMax =
      dodgePlates(side, num(plates, 0), minY, maxY, { occ })
    if bandHolds(count, stackGap, dodgeMin, dodgeMax) then
      minY, maxY = dodgeMin, dodgeMax
    end
    ys = rowStack(count, stackGap, centerY, minY, maxY)
    -- Two NPC trainers on one Gen 3 edge (a solo double's pair: each a 64px
    -- front pic) where the column between the plates and the chips cannot
    -- stack them a whole figure apart: they stand side by side on the one
    -- row, the first on the trainer column and each next one inboard -- the
    -- cart's own arrangement of a pair (pret OpponentHandleDrawTrainerPic:
    -- the first trainer outer, the second nearer the middle).  A squeezed
    -- stack would put one pic over the other.  Players' walkers (co-op) keep
    -- their stack.
    if onGen3() and count >= 2 and (maxY - minY) < (count - 1) * occ.up then
      local pics = true
      for _, human in ipairs(humans) do
        if not (human and (human.trainerPic or human.picId or human.pic)) then pics = false end
      end
      local inboard = (side == "foe") and -1 or 1
      local lastX = x + inboard * (count - 1) * M.HUMAN_ROW_PITCH3
      local monEdge = (side == "foe") and (M.MON_COLUMN_FOE + math.floor(M.MON_DRAW / 2))
        or (M.MON_COLUMN_ALLY - math.floor(M.MON_DRAW / 2))
      local clear = (side == "foe") and (lastX - occ.half > monEdge)
        or (lastX + occ.half < monEdge)
      if pics and clear then
        rowStep = inboard * M.HUMAN_ROW_PITCH3
        local rowY = clamp(centerY, minY, maxY)
        ys = {}
        for i = 1, count do ys[i] = rowY end
      end
    end
  end
  for i, human in ipairs(humans) do
    local y = clamp(math.floor(num(ys[i], centerY)), minY, maxY)
    out[#out + 1] = {
      side = side,
      index = i,
      id = human and human.id,
      name = human and human.name,
      spriteId = human and human.spriteId,
      -- Gen 3 only (nil everywhere else): the NPC trainer's TRAINER_PIC_* id,
      -- drawn instead of a walker, and the version / gender a peer's presence
      -- carried, which is what maps their OW graphic onto this cart (C3).
      trainerPic = human and (human.trainerPic or human.picId or human.pic),
      version = human and human.version,
      gender = human and human.gender,
      -- This trainer's party, for the roster chip. Carried verbatim -- list of
      -- sheets or referee roster string, see `M.rosterModel` -- because the
      -- placer's job is where a figure stands and the chip's shape is not its
      -- business. Absent for a side nobody described, which is what leaves a
      -- wild fight's foe edge without one.
      party = human and human.party,
      x = rowStep and (x + (i - 1) * rowStep) or x,
      y = y,
      facing = facing,
      drawW = drawW,
      drawH = drawH,
    }
  end
end

-- Containment for a placed mon's CENTRE. Horizontally the whole 60px box stays
-- on the pitch and on its own half of the field; vertically sideRows already
-- sized the band, and the y clamp is only a floor under a hand-built `rows`.
-- Pulled out of placeMons because M.seatAnchor has to apply the identical
-- clamps -- the two may never drift, or a ball would land beside the monster
-- that comes out of it.
local function monBounds(side)
  local halfBox = math.floor(M.MON_DRAW / 2)
  local xMin = math.max(halfBox + MON_EDGE_PAD, M.PITCH_LEFT + halfBox)
  local xMax = math.min(M.WIDTH - halfBox - MON_EDGE_PAD, M.PITCH_RIGHT - halfBox)
  if side == "ally" then
    xMax = math.min(xMax, M.MIDLINE - halfBox)
  else
    xMin = math.max(xMin, M.MIDLINE + halfBox)
  end
  return xMin, xMax,
    M.FIELD_TOP + M.MON_ART_RISE + M.MON_BOB_MARGIN,
    M.FIELD_BOTTOM - M.MON_SHADOW_DROP - M.MON_BOB_MARGIN
end

-- Mons form a COLUMN on their side of the pitch: one shared x just inside the
-- painted side line, one row per seat out of `rows` -- so seat i stands beside
-- trainer i when the side fields a trainer per mon.
local function placeMons(seats, side, rows, out)
  seats = listOf(seats)
  rows = type(rows) == "table" and rows or {}
  local count = #seats
  if count == 0 then return end

  local column = (side == "foe") and M.MON_COLUMN_FOE or M.MON_COLUMN_ALLY
  local xMin, xMax, yMin, yMax = monBounds(side)
  local centerY = M.FIELD_TOP + math.floor(M.FIELD_HEIGHT / 2)

  for i, seat in ipairs(seats) do
    local x = clamp(column, xMin, xMax)
    local y = clamp(math.floor(num(rows[i], centerY)), yMin, yMax)
    local facing = seat and seat.facing
    if type(facing) ~= "string" then
      facing = side == "ally" and "right" or "left"
    end
    out[#out + 1] = {
      side = side,
      seatIndex = i,
      index = seat and seat.index,
      name = seat and seat.name,
      level = seat and seat.level,
      hp = seat and seat.hp,
      -- Display clock; nil until a caller animates drains (see plateModel).
      shownHp = seat and seat.shownHp,
      -- The plate's other two clocks, carried verbatim so nil keeps meaning
      -- "no exp data" all the way to drawPlate.
      expFrac = seat and seat.expFrac,
      shownLevel = seat and seat.shownLevel,
      maxHp = seat and seat.maxHp,
      status = seat and seat.status,
      confused = seat and seat.confused,
      species = seat and seat.species,
      icon = seat and seat.icon,
      front = seat and (seat.front or seat.frontImage or seat.sprite),
      acting = seat and seat.acting and true or false,
      -- Gen 3 only: how far the cart floats this species above its platform
      -- (M.gen3Elevation; pret gEnemyMonElevation), and whether a Substitute
      -- doll stands in for it. nil everywhere else.
      elevation = seat and seat.elevation,
      substitute = seat and seat.substitute and true or nil,
      -- Whose monster, where a side has two trainers on it (a Gen 3 solo
      -- double's pair, its partner): the plate's owner tag. nil elsewhere.
      owner = seat and seat.owner,
      x = x,
      y = y,
      facing = facing,
      drawW = M.MON_DRAW,
      drawH = M.MON_DRAW,
    }
  end
end

-- One count out of `counts`: the side-neutral key if the caller gave one,
-- else the ally / foe pair. Absent is 0, never nil -- an anchor is asked for
-- exactly when some list is missing an entry.
local function anchorCount(own, allyValue, foeValue, side)
  local v = own
  if v == nil then v = (side == "foe") and foeValue or allyValue end
  v = math.floor(num(v, 0))
  if v < 0 then v = 0 end
  return v
end

-- Where a seat SITS -- occupied or not.
--
-- `layout.mons` lists only seats with a monster on them, so nothing resolved
-- off that list can find a seat that is deliberately empty. The whole ball
-- flow plays over exactly such a seat: the arc, the rock on the ground and the
-- burst all happen in the window between the trainer's throw and the monster
-- being installed. This is the same column / rowStack math placeMons runs,
-- driven by counts instead of a seat list, so an OCCUPIED seat resolves to the
-- identical point -- the ball has to land where the monster then stands, to
-- the pixel, or the burst and the scale-in tear apart.
--
-- `counts` describes the side; every field optional, absent means 0:
--   mons / humans / plates       -- this side's counts (`plated` aliases plates)
--   pending                      -- seats about to be filled but not yet drawn
--   allyMons / foeMons, allyHumans / foeHumans, allyPlates / foePlates,
--   allyPending / foePending
--     -- the whole-field form, for a caller holding one table for both sides.
--
-- **`pending` is what sizes the stack for an arrival.** `mons` is what is on
-- the arena *now*, and an arrival's whole point is that its seat is not: the
-- row a newcomer will stand in is decided by how many monsters the side has
-- once it lands, so a side with one partner standing and one seat in flight is
-- a two-row side and the ball must be thrown at a two-row layout. Without it
-- the only way to widen the stack was to push `seatIndex` past `mons`, which
-- sizes the side right but forces the arrival to the BOTTOM row -- exact when
-- the incoming seat really is last in slot order, one row off when it is not.
-- With `pending` given, `seatIndex` is the seat's real position in the list it
-- will belong to, and `mons + pending` is that list's length.
--
-- A `seatIndex` past `mons + pending` still sizes the stack to include it (the
-- old caller contract, kept working), and every seat beyond `mons` is counted
-- as plated, because every real arrival carries HP figures.
function M.seatAnchor(side, seatIndex, counts)
  side = (side == "foe") and "foe" or "ally"
  counts = type(counts) == "table" and counts or {}
  seatIndex = math.max(1, math.floor(num(seatIndex, 1)))
  local mons = anchorCount(counts.mons, counts.allyMons, counts.foeMons, side)
  local humans =
    anchorCount(counts.humans, counts.allyHumans, counts.foeHumans, side)
  local plates = anchorCount(counts.plates or counts.plated,
    counts.allyPlates, counts.foePlates, side)
  local pending =
    anchorCount(counts.pending, counts.allyPending, counts.foePending, side)
  local rowCount = math.max(mons + pending, seatIndex)
  plates = math.min(rowCount, plates + (rowCount - mons))

  local rows = sideRows(side, rowCount, plates, humans)
  local xMin, xMax, yMin, yMax = monBounds(side)
  local column = (side == "foe") and M.MON_COLUMN_FOE or M.MON_COLUMN_ALLY
  local centerY = M.FIELD_TOP + math.floor(M.FIELD_HEIGHT / 2)
  return clamp(column, xMin, xMax),
    clamp(math.floor(num(rows[seatIndex], centerY)), yMin, yMax)
end

local function findTargetMon(mons, ctx)
  local targets = listOf(ctx.targets)
  local tip = nil
  if ctx.targetIndex ~= nil and targets[ctx.targetIndex] then
    tip = targets[ctx.targetIndex]
  elseif type(ctx.targetIndex) == "number" then
    for _, mon in ipairs(mons) do
      if mon.index == ctx.targetIndex or mon.seatIndex == ctx.targetIndex then
        tip = mon
        break
      end
    end
  end
  if tip and tip.x == nil then
    -- Target list entry may be a raw seat; match placed mon by index.
    for _, mon in ipairs(mons) do
      if tip == mon then return mon end
      if tip.index ~= nil and mon.index == tip.index then return mon end
      if tip.side and tip.seatIndex and mon.side == tip.side
          and mon.seatIndex == tip.seatIndex then
        return mon
      end
    end
    return nil
  end
  if tip then return tip end
  -- Fallback: first foe mon, else first targetable.
  for _, mon in ipairs(mons) do
    if mon.side == "foe" then return mon end
  end
  return mons[1]
end

-- One side's `pendingSeats` entry, sanitised: a whole count, never negative,
-- and 0 for anything that is not a number at all (including no table).
local function pendingCount(pendingSeats, side)
  if type(pendingSeats) ~= "table" then return 0 end
  local v = math.floor(num(pendingSeats[side], 0))
  if v < 0 then v = 0 end
  return v
end

function M.layout(ctx)
  ctx = type(ctx) == "table" and ctx or {}
  local mode = ctx.mode
  local allyHumans = listOf(ctx.allyHumans)
  local foeHumans = listOf(ctx.foeHumans)
  -- Wild / no right-side trainers: omit foe humans even if a stale list sneaks in.
  if mode == "coop_wild" or mode == "wild" or #foeHumans == 0 then
    foeHumans = {}
  end

  -- One row list per side, built from the mons and then handed to BOTH
  -- placers: that shared list is the T-P pairing.
  local allySeats = listOf(ctx.allySeats)
  local foeSeats = listOf(ctx.foeSeats)
  local allyPlates = platedCount(allySeats)
  local foePlates = platedCount(foeSeats)
  local allyRows, allyPaired =
    sideRows("ally", #allySeats, allyPlates, #allyHumans)
  local foeRows, foePaired = sideRows("foe", #foeSeats, foePlates, #foeHumans)

  local humans, mons = {}, {}
  placeHumans(allyHumans, "ally", allyRows, allyPaired, allyPlates, humans)
  placeHumans(foeHumans, "foe", foeRows, foePaired, foePlates, humans)
  placeMons(allySeats, "ally", allyRows, mons)
  placeMons(foeSeats, "foe", foeRows, mons)

  local showTarget = ctx.showTarget == true
  if not showTarget then
    local targets = ctx.targets
    if type(targets) == "table" and #targets > 0 and ctx.targetIndex then
      showTarget = true
    end
  end

  local targetMon = nil
  local arrow = nil
  local card = nil
  if showTarget then
    targetMon = findTargetMon(mons, ctx)
    if targetMon then
      local bob = math.sin(num(ctx.frame, 0) * 0.2) * 3
      arrow = {
        x = targetMon.x,
        y = targetMon.y - math.floor(targetMon.drawH / 2) - 10 + bob,
        tipY = targetMon.y - math.floor(targetMon.drawH / 2) - 4 + bob,
      }
      -- The card only earns its space when the pick is genuinely ambiguous
      -- (CoopBattle's multi-target selection). With a single candidate the
      -- plates already publish that seat's name / level / HP, so the card
      -- would only duplicate a plate and cover the sprite it points at.
      if #listOf(ctx.targets) > 1 then
        local model = M.cardModel(targetMon)
        -- Gen 3's card is taller: its 64px pic is drawn at 1x (a 48px fit
        -- would be 0.75 of a pixel per pixel) and needs the room above the
        -- chips.
        local cardH = onGen3() and M.CARD_H3 or M.CARD_H
        local cx = targetMon.x + 28
        local cy = targetMon.y - cardH - 8
        cx = clamp(cx, 4, M.WIDTH - M.CARD_W - 4)
        cy = clamp(cy, 4, M.FIELD_BOTTOM - cardH - 4)
        -- Prefer parking the card toward canvas center if near an edge.
        if targetMon.x > M.MIDLINE then
          cx = clamp(targetMon.x - M.CARD_W - 20, 4, M.WIDTH - M.CARD_W - 4)
        end
        card = {
          x = cx,
          y = cy,
          w = M.CARD_W,
          h = cardH,
          sprite = onGen3() and M.CARD_SPRITE3 or nil,
          model = model,
          mon = targetMon,
        }
      end
    end
  end

  -- One persistent plate per placed seat, stacked away from its own edge so a
  -- 2v2 (CoopBattle) keeps a HUD for every seat rather than only the primary
  -- one -- and a 3v3 uses the compact PLATE_H_3 stack so six plates still clear
  -- the mon columns. A seat carrying no HP figures at all has nothing to
  -- plate — skip it rather than publish a 0/1 bar.
  local plates = {}
  local stackedAlly, stackedFoe = 0, 0
  local allyPlateH, allyPlateGap = plateStackMetrics(allyPlates)
  local foePlateH, foePlateGap = plateStackMetrics(foePlates)
  for _, mon in ipairs(mons) do
    if tonumber(mon.maxHp) or tonumber(mon.hp) then
      local ally = mon.side ~= "foe"
      local ph = ally and allyPlateH or foePlateH
      local pg = ally and allyPlateGap or foePlateGap
      local step
      if ally then
        step = stackedAlly * (ph + pg)
        stackedAlly = stackedAlly + 1
      else
        step = stackedFoe * (ph + pg)
        stackedFoe = stackedFoe + 1
      end
      plates[#plates + 1] = {
        side = mon.side,
        x = ally and M.PLATE_PAD or (M.WIDTH - M.PLATE_W - M.PLATE_PAD),
        -- Allies climb from the field floor, foes descend from the top.
        y = ally and (M.FIELD_BOTTOM - ph - M.PLATE_PAD - step)
          or (M.PLATE_PAD + step),
        w = M.PLATE_W,
        h = ph,
        -- Exact hp/maxHp on your own side only, per series convention.
        numbers = ally,
        model = M.plateModel(mon),
        mon = mon,
      }
    end
  end

  -- One chip per trainer who published a party, stacked into the corner that
  -- side's plates do not use: allies down from the top-left, foes up from the
  -- bottom-right. The stack order is `humans`, which `placeHumans` built from
  -- the caller's list -- so in co-op the local player is chip 1 on their side,
  -- exactly as they are figure 1.
  local rosters = {}
  local chippedAlly, chippedFoe = 0, 0
  for _, human in ipairs(humans) do
    local model = M.rosterModel(human)
    if model then
      local ally = human.side ~= "foe"
      local step
      if ally then
        step = chippedAlly * (M.ROSTER_H + M.ROSTER_STACK_GAP)
        chippedAlly = chippedAlly + 1
      else
        step = chippedFoe * (M.ROSTER_H + M.ROSTER_STACK_GAP)
        chippedFoe = chippedFoe + 1
      end
      rosters[#rosters + 1] = {
        side = human.side,
        humanIndex = human.index,
        x = ally and M.ROSTER_MARGIN or (M.WIDTH - M.ROSTER_W - M.ROSTER_MARGIN),
        y = ally and (M.FIELD_TOP + M.ROSTER_MARGIN + step)
          or (M.FIELD_BOTTOM - M.ROSTER_H - M.ROSTER_MARGIN - step),
        w = M.ROSTER_W,
        h = M.ROSTER_H,
        model = model,
        human = human,
      }
    end
  end

  local bubbles = {}
  for _, b in ipairs(listOf(ctx.bubbles)) do
    if type(b) == "table" and (b.side == "ally" or b.side == "foe") then
      local hi = math.floor(num(b.humanIndex, 1))
      local host = nil
      for _, h in ipairs(humans) do
        if h.side == b.side and h.index == hi then
          host = h
          break
        end
      end
      if host then
        bubbles[#bubbles + 1] = {
          side = b.side,
          humanIndex = hi,
          text = type(b.text) == "string" and b.text or "",
          -- Optional acting-mon display name. When present it REPLACES the
          -- plain text line ("PIKACHU!" over "THUNDERBOLT!"); when absent the
          -- text line prints as-is, so legacy / third-party callers keep the
          -- old two-part sentence.
          name = (type(b.name) == "string" and b.name ~= "") and b.name or nil,
          -- Optional emphasis line (the move that was used); the renderer
          -- gives it its own, larger line under the plain text.
          moveName = (type(b.moveName) == "string" and b.moveName ~= "")
            and b.moveName or nil,
          t = clamp(num(b.t, 1), 0, 1),
          x = host.x,
          -- Gen 3's figure stands on its row and its 16x32 frame is headroom
          -- first: the tail goes just over the head (~14px below the frame
          -- top at 2x) rather than half-way down a 64px figure's face.
          y = onGen3() and (host.y - host.drawH + 8)
            or (host.y - math.floor(host.drawH / 2) - 6),
          human = host,
        }
      end
    end
  end

  return {
    width = M.WIDTH,
    height = M.HEIGHT,
    field = {
      x = 0,
      y = M.FIELD_TOP,
      w = M.WIDTH,
      h = M.FIELD_HEIGHT,
    },
    menuBand = {
      x = 0,
      y = M.FIELD_BOTTOM,
      w = M.WIDTH,
      h = M.MENU_BAND,
    },
    midline = M.MIDLINE,
    mode = mode,
    humans = humans,
    mons = mons,
    target = targetMon,
    arrow = arrow,
    card = card,
    plates = plates,
    rosters = rosters,
    bubbles = bubbles,
    -- Empty unless the caller drives effects; renderers stay neutral then.
    fx = listOf(ctx.fx),
    -- How many seats a side is about to gain, per `ctx.pendingSeats`. Nothing
    -- drawn moves for it -- a monster is placed when it is placed, and the
    -- reflow happens the frame it lands. It exists for the seats that are NOT
    -- drawn: `M.seatAnchor` needs the stack the arrival will belong to, not
    -- the shorter one the side has while the ball is still in the air. Both
    -- sides always present so a reader never has to nil-check a side.
    pendingSeats = {
      ally = pendingCount(ctx.pendingSeats, "ally"),
      foe = pendingCount(ctx.pendingSeats, "foe"),
    },
    frame = num(ctx.frame, 0),
    -- The weather over the field ("RAIN" | "SUN" | "SAND" | "HAIL"), nil
    -- when the sky is clear. A Gen 3 or a Gold draw paints it (M.draw).
    weather = M.weatherKey(ctx.weather),
    -- Bench evolution movie: a front pic in the middle of the field, with
    -- the same white pulse the on-plate `evolve` fx uses.
    evolveCenter = (function()
      local evo = ctx.evolveCenter
      if type(evo) ~= "table" or evo.front == nil then return nil end
      return {
        front = evo.front,
        flash = clamp(num(evo.flash, 0), 0, 1),
        x = M.MIDLINE,
        y = math.floor(M.FIELD_TOP + M.FIELD_HEIGHT * 0.42),
        drawW = M.MON_DRAW * 1.35,
        drawH = M.MON_DRAW * 1.35,
      }
    end)(),
  }
end

-- Aliases the plan / future callers may use.
M.seatRect = function(layoutOrMon, maybeMon)
  local mon = maybeMon or layoutOrMon
  if type(mon) ~= "table" or mon.x == nil then return nil end
  local w = mon.drawW or M.ICON_DRAW
  local h = mon.drawH or M.ICON_DRAW
  return {
    x = mon.x - math.floor(w / 2),
    y = mon.y - math.floor(h / 2),
    w = w,
    h = h,
  }
end

M.humanFacing = humanFacing

function M.targetOrder(ctx)
  ctx = type(ctx) == "table" and ctx or {}
  local targets = listOf(ctx.targets)
  if #targets > 0 then return targets end
  local out = {}
  for _, seat in ipairs(listOf(ctx.foeSeats)) do out[#out + 1] = seat end
  for _, seat in ipairs(listOf(ctx.allySeats)) do out[#out + 1] = seat end
  return out
end

-- ------- draw helpers (all soft-fail)

local function g()
  return love and love.graphics
end

-- ------- type
--
-- Toast owns the mod's font cache (one face per size, linear filter, engine
-- default when the bundled TTF is missing). Borrowing it keeps a single cache
-- and gives this file the same look as the rest of the mod's chrome. Headless
-- -- no love, or a Toast that could not build a font -- returns nil and every
-- caller below falls back to whatever font is already set.
local function uiFont(size)
  if not (Toast and Toast.font) then return nil end
  local ok, font = pcall(Toast.font, size)
  if ok and font then return font end
  return nil
end

local function widthWith(font, text)
  text = tostring(text or "")
  if font and font.getWidth then
    local ok, w = pcall(font.getWidth, font, text)
    if ok and type(w) == "number" then return w end
  end
  return ClassicBattle.glyphCount(text) * 6
end

local function heightWith(font)
  if font and font.getHeight then
    local ok, h = pcall(font.getHeight, font)
    if ok and type(h) == "number" then return h end
  end
  return 12
end

-- Every text block runs inside this: the face is set, the block draws, and the
-- caller's face goes back — always. The battle screen paints its own chrome
-- right after Battlefield.draw returns and must not inherit ours.
-- `fn` receives the font actually in effect, for measuring.
local function withFont(gfx, size, fn)
  local font = uiFont(size)
  local prev = nil
  if gfx.getFont then
    local ok, got = pcall(gfx.getFont)
    if ok then prev = got end
  end
  -- "We set a face" is tracked apart from "we read the old one": gating the
  -- restore on `prev` alone leaked our face into the caller's chrome whenever
  -- getFont was missing (or returned nothing) but setFont worked.
  local didSet = false
  if font and gfx.setFont then didSet = pcall(gfx.setFont, font) and true or false end
  local ok = pcall(fn, font or prev)
  if gfx.setFont and (prev or didSet) then
    if prev then
      pcall(gfx.setFont, prev)
    else
      -- Residual limit: with no readable previous face there is nothing exact
      -- to put back, so the best available reset is the argument-less setFont
      -- (LOVE's default face). If even that is refused the face stays ours —
      -- unavoidable on a context that can set a font but not report one.
      pcall(gfx.setFont)
    end
  end
  return ok
end

-- ------- panel primitives

local function setColor(gfx, c, alpha)
  local a = (c[4] or 1) * (alpha == nil and 1 or alpha)
  gfx.setColor(c[1], c[2], c[3], a)
end

-- The one panel shape: soft drop shadow, dark translucent slate, 1px light
-- border. `hot` lifts the fill and warms the border (a cursor); `alpha` scales
-- the whole thing (bubbles fade).
local function panel(gfx, x, y, w, h, hot, alpha)
  setColor(gfx, PANEL_SHADOW, alpha)
  gfx.rectangle("fill", x + 1, y + 2, w, h, PANEL_R, PANEL_R)
  setColor(gfx, hot and PANEL_BG_HOT or PANEL_BG, alpha)
  gfx.rectangle("fill", x, y, w, h, PANEL_R, PANEL_R)
  setColor(gfx, hot and PANEL_LINE_HOT or PANEL_LINE, alpha)
  gfx.rectangle("line", x + 0.5, y + 0.5, w - 1, h - 1, PANEL_R, PANEL_R)
end

local function hpColor(frac)
  if frac > 0.5 then return HP_GREEN end
  if frac > 0.2 then return HP_YELLOW end
  return HP_RED
end

-- Rounded-cap bar over a darker trough. HP thresholds unchanged from v1;
-- passing `color` opts out of them for a bar that is not HP -- the EXP strip
-- is one flat blue at every fraction, so a threshold ramp there would read as
-- danger where the series reads progress.
--
-- Trim (sheen + outline) is dropped below BAR_TRIM_MIN: on the 3px strip a
-- 1px highlight and a 1px border would leave a single row of actual fill, so
-- the framing would swallow the thing it frames.
local BAR_TRIM_MIN = 5
local function drawBar(gfx, x, y, w, h, frac, color)
  frac = clamp(num(frac, 0), 0, 1)
  local r = h / 2
  local trim = h >= BAR_TRIM_MIN
  setColor(gfx, BAR_TROUGH)
  gfx.rectangle("fill", x, y, w, h, r, r)
  if frac > 0 then
    local fw = math.max(h, w * frac)
    setColor(gfx, color or hpColor(frac))
    gfx.rectangle("fill", x, y, fw, h, r, r)
    if trim then
      -- Top-edge sheen: one flat highlight, no gradient (no mesh on this path).
      gfx.setColor(1, 1, 1, 0.18)
      gfx.rectangle("fill", x + r * 0.6, y + 1, math.max(1, fw - r * 1.2), 1)
    end
  end
  if trim then
    setColor(gfx, PANEL_LINE)
    gfx.rectangle("line", x + 0.5, y + 0.5, w - 1, h - 1, r, r)
  end
end

-- "Lv 25" in a faint capsule. Returns its width so a caller can reserve it.
local function pillWidth(font, level)
  return widthWith(font, "Lv " .. tostring(level)) + 10
end

local function drawLevelPill(gfx, font, level, x, y, h)
  local text = "Lv " .. tostring(level)
  local w = widthWith(font, text) + 10
  setColor(gfx, PILL_BG)
  gfx.rectangle("fill", x, y, w, h, h / 2, h / 2)
  setColor(gfx, TEXT_MUTED)
  gfx.print(text, x + 5, y + math.floor((h - heightWith(font)) / 2))
  return w
end

-- Status chip: filled in the status colour with near-black text, which is the
-- only pairing that stays readable across violet and amber alike.
local function drawStatusChip(gfx, font, status, x, y, h)
  local text = tostring(status):upper()
  local colors = onGen3() and M.STATUS_COLORS3 or M.STATUS_COLORS
  local color = colors[tostring(status):lower()] or STATUS_FALLBACK
  local w = widthWith(font, text) + 8
  gfx.setColor(color[1], color[2], color[3], 0.9)
  gfx.rectangle("fill", x, y, w, h, 2, 2)
  gfx.setColor(0.06, 0.07, 0.10, 1)
  gfx.print(text, x + 4, y + math.floor((h - heightWith(font)) / 2))
  return w
end

-- A small filled triangle, in place of a glyph: the bundled face has no
-- geometric arrows and the engine default cannot be relied on for them.
local function drawTriangle(gfx, x, y, size, dir, color, alpha)
  setColor(gfx, color or TEXT_MUTED, alpha)
  if dir == "up" then
    gfx.polygon("fill", x, y, x + size * 2, y, x + size, y - size)
  else
    gfx.polygon("fill", x, y, x + size * 2, y, x + size, y + size)
  end
end

-- Longest prefix of `text` that fits maxW, ellipsised when it had to cut.
-- The cut is binary-searched, not walked down one character at a time: a
-- 40-char label used to cost up to 40 measurements per frame per row, and a
-- list panel draws five of them. The candidate measured is still the whole
-- `prefix .. "..."` rather than a prefix against a pre-subtracted budget,
-- because Font:getWidth kerns — prefix width plus ellipsis width is not the
-- same number, and the output here has to be byte-identical to the walk.
-- Width is non-decreasing in the cut, which is what makes the search legal.
--
-- The cut is searched over glyphs (ClassicBattle.glyphCount / glyphPrefix),
-- not bytes: a referee line carries é / … / ♂ / ♀ since wave 6, and a prefix
-- ending inside one is invalid UTF-8 -- which a LÖVE font will not measure or
-- print.  Cut in place rather than off a table of glyphs: a line that does
-- not fit is cut again every frame it is drawn.
local function fitLine(font, text, maxW)
  text = tostring(text or "")
  if widthWith(font, text) <= maxW then return text, false end
  local prefix = ClassicBattle.glyphPrefix
  -- Floor of 1, as the walk had: something ellipsised beats an empty row.
  local lo, hi, cut = 1, ClassicBattle.glyphCount(text), 1
  while lo <= hi do
    local mid = math.floor((lo + hi) / 2)
    if widthWith(font, prefix(text, mid) .. "...") <= maxW then
      cut = mid
      lo = mid + 1
    else
      hi = mid - 1
    end
  end
  return prefix(text, cut) .. "...", true
end
-- For the suites.
M.fitLine = fitLine

-- Word wrap by measured width, honouring embedded newlines (battle text is
-- written with them). Returns at most `maxLines` lines plus whether anything
-- had to be dropped; the last kept line is ellipsised when so.
local function wrapLines(font, text, maxW, maxLines)
  local out = {}
  local overflow = false
  for chunk in (tostring(text or "") .. "\n"):gmatch("([^\n]*)\n") do
    local line = nil
    for word in chunk:gmatch("%S+") do
      local candidate = line and (line .. " " .. word) or word
      if line and widthWith(font, candidate) > maxW then
        out[#out + 1] = line
        line = word
      else
        line = candidate
      end
    end
    if line then out[#out + 1] = line end
  end
  while #out > maxLines do
    table.remove(out)
    overflow = true
  end
  if #out > 0 then
    local last, cut = fitLine(font, out[#out], maxW)
    out[#out] = last
    overflow = overflow or cut
  end
  return out, overflow
end

local function iconBob(frame, acting)
  local base = math.sin(frame * 0.15) * 2
  if acting then
    return base + math.abs(math.sin(frame * 0.35)) * 4
  end
  return base
end

-- ------- trainer sheet colour
--
-- SpriteRenderer:resolveImage hands back DMG shades in every colour mode but
-- ADVANCED / OG RED: the engine expects the whole-canvas zone shader to colour
-- the sheet, and this canvas opts out of that shader (MediatedBattle:zones) so
-- the pre-baked mon pics survive. Left alone the trainers are grey. So bake the
-- OBJ palette here instead, ranked by fidelity, each rung falling through:
--   1. the engine already returned colour (trueColor record, or a mode that
--      bakes an OBJ palette itself) — keep that image;
--   2. the per-sprite OBJ palette the GBC port assigns this character
--      (PaletteFX.spriteObp), baked with SpriteRenderer.getObpImage's own
--      shade thresholds and its OBJ-colour-0 alpha key;
--   3. whatever the engine returned — today's DMG look, never a hard failure.
-- Requiring engine render modules through pcall is the pattern this file
-- already uses; a drift upstream costs colour, never the screen.
local function paletteFX()
  local ok, loaded = pcall(require, "src.render.PaletteFX")
  if ok and type(loaded) == "table" then return loaded end
  return nil
end

-- The Gen 2 rung of the same ladder, and it sits ABOVE `spriteObp` because
-- `spriteObp` cannot answer on Gold at all: it resolves through
-- `PaletteFX.gbcPack()`, which is Red's GBC pack and has no Gold rows, so it
-- returns nil and the trainer falls through to rung 3 -- a DMG-grey figure
-- standing on a colour arena.
--
-- Gold assigns an OBJ palette per sprite record instead (`paletteId` into
-- `data.gen2Palettes`, resolved by `src/world/gen2/Palettes.spritePalette`),
-- which is the same pair `src/Client.lua` wears on the overworld player and
-- `src/Chars.lua` bakes into the portrait. Reached the same way both of those
-- do, so a Gold trainer on the arena is the colour the overworld just showed.
--
-- Daytime matters and is deliberately taken from the live overworld rather
-- than defaulted: Gold repalettes its sprites at dusk, and a battle entered at
-- night with a DAY-baked trainer would be visibly the wrong figure.
-- Split from `gen2SheetColors` deliberately: the daytime is the only thing the
-- CACHE KEY needs, and it is cheap. Resolving the whole palette to build a key
-- meant every frame paid a `require`, a `mod.world:overworld()` and a fresh
-- four-colour table allocation per human -- in the draw path -- before finding
-- out the sheet was already baked. `resolveHumanSheet` calls this one before
-- the cache check and the colours one only on a miss.
local function gen2Daytime()
  local daytime = "DAY"
  pcall(function()
    local ow = mod.world and type(mod.world.overworld) == "function"
      and mod.world:overworld() or nil
    if ow and type(ow.daytime) == "string" then daytime = ow.daytime end
  end)
  return daytime
end

local function gen2SheetColors(record, game, daytime)
  local pals = game and game.data and game.data.gen2Palettes
  if type(pals) ~= "table" or type(record) ~= "table" then return nil end
  local ok, Palettes = pcall(require, "src.world.gen2.Palettes")
  if not (ok and Palettes and type(Palettes.spritePalette) == "function") then
    return nil
  end
  local colors = nil
  pcall(function()
    colors = Palettes.spritePalette(pals, daytime or gen2Daytime(), record)
  end)
  if type(colors) ~= "table" then return nil end
  return colors
end

-- ------- Gen 2 front pics
--
-- Gold's `def.spriteFront` is a four-shade DMG sheet, and on the cart it is
-- BG tiles, not OBJ: colour 0 is drawn, as the palette's WHITE, over a white
-- battle backdrop. Gold has no `makeBattler` to hand back a finished image the
-- way Gen 1 does, so the mod finishes the sheet itself:
--
--   * **Transparency is the sheet's own.** The importer already mattes the
--     backdrop -- `ImageWriter.matteColor0` flood-fills the white that touches
--     the border to alpha 0 -- and leaves every white pixel INSIDE the outline
--     opaque: eyes, teeth, PIDGEY's breast. This bake used to key every
--     white pixel instead (OBJ rules, the wrong layer), which punched those
--     through to the arena behind the monster. Only a sheet that arrives with
--     no alpha at all (a cache from before the matte, or a mod's opaque PNG)
--     is matted here, by the same border flood the importer runs, so it is
--     never a white box either.
--   * Shades map onto the species' own palette (`Palettes.monColors`, which
--     `src/ui/gen2/BattleState.lua:drawPic` colours through), WHITE included,
--     so PIKACHU is the yellow the cart draws and its eyes are still white.
--   * **The art is the one the engine would draw.** The path goes through
--     `pokemon.sprite` first (`M.gen2PicPath`), and a `trueColor` answer
--     skips the recolour -- the Gen 2 seam contract ("every Gen 2 screen that
--     draws a mon pic calls it"). Reading `def.spriteFront` raw meant a
--     battle-sprite mod reskinned the player's solo fights and never the
--     party ones.
--
-- Shade cutoffs are the engine's own (`getImage` in src/battle/BattleState.lua
-- and `bakeSheetColor` below): the same kind of extracted sheet, so one set.
-- A species with no palette row keeps its grey shades.
--
-- The cache this fills (`monFrontCache`) is declared at the top of the file
-- with `humanCache` and friends, not here, so `reloadArena` can drop it.

local function gen2MonColors(game, speciesKey, shiny)
  local pals = game and game.data and game.data.gen2Palettes
  if type(pals) ~= "table" then return nil end
  local ok, Palettes = pcall(require, "src.world.gen2.Palettes")
  if not (ok and Palettes and type(Palettes.monColors) == "function") then
    return nil
  end
  local colors = nil
  pcall(function() colors = Palettes.monColors(pals, speciesKey, shiny) end)
  if type(colors) ~= "table" or type(colors[4]) ~= "table" then return nil end
  return colors
end

-- The pic path the engine's own battle screen would draw, and whether that art
-- is already coloured: `pokemon.sprite` raised with the ctx
-- `src/ui/gen2/BattleState.lua:pic` builds, so one subscription reskins the
-- solo fight, the arena and the classic stage alike. `side` is "front" (the
-- default) or "back". `mon` is the caller's best copy of the monster and may
-- be nil -- a hook that keys on species needs nothing else. What this does not
-- pick is Unown's form row; see `MediatedBattle:seatFront`.
-- Returns path, trueColor.
function M.gen2PicPath(game, speciesKey, path, shiny, mon, side)
  local data = game and game.data
  local def = data and type(data.pokemon) == "table"
    and data.pokemon[speciesKey] or nil
  local trueColor = (type(def) == "table" and def.trueColor) and true or false
  local ok, Sprites = pcall(require, "src.pokemon.Sprites")
  if not (ok and type(Sprites) == "table" and type(Sprites.pic) == "function") then
    return path, trueColor
  end
  local okPic, hooked, hookedTrueColor = pcall(Sprites.pic, path, {
    species = speciesKey,
    side = side == "back" and "back" or "front",
    kind = "battle",
    mon = mon,
    trueColor = trueColor,
    data = data,
    shiny = shiny and true or false,
  })
  if okPic and type(hooked) == "string" and hooked ~= "" then
    return hooked, hookedTrueColor and true or false
  end
  return path, trueColor
end

local function paperShade(r, g, b)
  return r > 0.83 and g > 0.83 and b > 0.83
end

-- The pixel half of the bake, on anything shaped like an ImageData
-- (`getDimensions` / `getPixel` / `setPixel` / `mapPixel`), in place. Pure so
-- the suite can hold a sheet to it without LOVE. `colors` nil (true-colour art,
-- or a species with no palette row) leaves the shades as they are.
function M.gen2BakePic(data, colors)
  local w, h = data:getDimensions()
  local matted = false
  for y = 0, h - 1 do
    for x = 0, w - 1 do
      local _, _, _, a = data:getPixel(x, y)
      if a < 1 then
        matted = true
        break
      end
    end
    if matted then break end
  end
  if not matted then
    -- `ImageWriter.matteColor0`'s flood: 4-connected, from every border pixel.
    local seen, qx, qy, head = {}, {}, {}, 1
    local function add(x, y)
      local k = y * w + x
      if seen[k] then return end
      seen[k] = true
      local r, g, b = data:getPixel(x, y)
      if paperShade(r, g, b) then
        qx[#qx + 1], qy[#qy + 1] = x, y
      end
    end
    for x = 0, w - 1 do add(x, 0); add(x, h - 1) end
    for y = 0, h - 1 do add(0, y); add(w - 1, y) end
    while head <= #qx do
      local x, y = qx[head], qy[head]
      head = head + 1
      local r, g, b = data:getPixel(x, y)
      data:setPixel(x, y, r, g, b, 0)
      if x > 0 then add(x - 1, y) end
      if x + 1 < w then add(x + 1, y) end
      if y > 0 then add(x, y - 1) end
      if y + 1 < h then add(x, y + 1) end
    end
  end
  if not colors then return data end
  data:mapPixel(function(_, _, r, gr, b, a)
    if a == 0 then return r, gr, b, a end
    local col = r > 0.83 and colors[1] or r > 0.5 and colors[2]
      or r > 0.17 and colors[3] or colors[4]
    return col[1] / 255, col[2] / 255, col[3] / 255, a
  end)
  return data
end

-- `path` is the species record's own `spriteFront` (or `spriteBack`, with
-- `side` "back"); `mon` is optional, for `pokemon.sprite`. Returns an Image, or
-- nil when there is nothing to bake -- callers fall back to the raw load, which
-- is still a picture.
function M.gen2PicImage(game, speciesKey, path, shiny, mon, side)
  if type(path) ~= "string" or path == "" then return nil end
  if not (love and love.image and love.image.newImageData
          and love.graphics and love.graphics.newImage) then
    return nil
  end
  side = side == "back" and "back" or "front"
  local vanilla = path
  local trueColor
  path, trueColor = M.gen2PicPath(game, speciesKey, path, shiny, mon, side)
  -- The colour mode is in the key for the same reason `humanCacheKey` puts it
  -- in its own: the options screen writes `PaletteFX.mode` live, and a bake is
  -- only valid for the mode it was made under. The path is the HOOKED one, so a
  -- skin picked mid-session is a new bake rather than the old one handed back.
  local PF = paletteFX()
  local key = tostring(speciesKey) .. "|" .. side .. "|" .. (shiny and "s" or "n")
    .. "|" .. tostring((PF and PF.mode) or "?")
    .. "|" .. (trueColor and "t" or "p") .. "|" .. path
  local hit = monFrontCache[key]
  if hit ~= nil then return hit or nil end

  local colors = (not trueColor) and gen2MonColors(game, speciesKey, shiny) or nil
  local function bake(from, palette)
    local baked = nil
    pcall(function()
      local data = nil
      local okA, Assets = pcall(require, "src.render.Assets")
      if okA and type(Assets) == "table" and Assets.imageData then
        data = Assets.imageData(from)
      else
        data = love.image.newImageData(from)
      end
      if not (data and data.mapPixel) then return end
      -- `Assets.imageData` builds a fresh ImageData per call today
      -- (`love.image.newImageData(Assets.resolve(path))` -- no cache), so this
      -- is safe to map in place. Kept as a note rather than a defensive clone
      -- because a clone would be a second full-size allocation per bake for a
      -- hazard that does not exist; if that function ever starts caching, THIS
      -- is the site that has to clone first.
      M.gen2BakePic(data, palette)
      baked = love.graphics.newImage(data)
      if baked.setFilter then
        pcall(function() baked:setFilter("nearest", "nearest") end)
      end
    end)
    return baked
  end
  local baked = bake(path, colors)
  -- A skin whose file will not load costs the skin, not the monster.
  if not baked and path ~= vanilla then
    local def = game and game.data and type(game.data.pokemon) == "table"
      and game.data.pokemon[speciesKey] or nil
    local vanillaTrue = type(def) == "table" and def.trueColor
    baked = bake(vanilla,
      (not vanillaTrue) and gen2MonColors(game, speciesKey, shiny) or nil)
  end

  monFrontCache[key] = baked or false
  return baked
end

function M.gen2FrontImage(game, speciesKey, path, shiny, mon)
  return M.gen2PicImage(game, speciesKey, path, shiny, mon, "front")
end

-- The whole lookup for a pic the classic stage draws: the species row's own
-- sheet for `side`, baked, else loaded raw. Nil when the row has no such pic.
function M.gen2MonPic(game, speciesKey, side, shiny, mon)
  local data = game and game.data
  local def = data and type(data.pokemon) == "table"
    and data.pokemon[speciesKey] or nil
  if type(def) ~= "table" then return nil end
  local path = side == "back" and def.spriteBack or def.spriteFront
  if type(path) ~= "string" or path == "" then return nil end
  local img = M.gen2PicImage(game, speciesKey, path, shiny, mon, side)
  if img then return img end
  local ok, raw = pcall(function()
    local Assets = require("src.render.Assets")
    if Assets and Assets.image then return Assets.image(path) end
    return love.graphics.newImage(path)
  end)
  return ok and raw or nil
end

-- The bake is colour-mode dependent and the mode can change between battles
-- (the options screen writes PaletteFX.mode live), so the mode is part of the
-- cache key — a sheet baked under the previous mode must not be handed back.
--
-- On Gold the daytime is part of it too, for the reason `gen2SheetColors`
-- gives: the same sheet is a different set of pixels at dusk, and a cache that
-- could not tell them apart would hand a night battle its morning trainer.
local function humanCacheKey(spriteId, daytime)
  local PF = paletteFX()
  local key = spriteId .. "|" .. tostring((PF and PF.mode) or "?")
  if daytime then key = key .. "|" .. tostring(daytime) end
  return key
end

local function bakeSheetColor(record, spriteId, gen2Colors)
  if type(record) ~= "table" or record.trueColor then return nil end
  if type(record.image) ~= "string" or record.image == "" then return nil end
  if not (love and love.image and love.image.newImageData
          and love.graphics and love.graphics.newImage) then
    return nil
  end

  local colors = gen2Colors
  if type(colors) ~= "table" then
    local PF = paletteFX()
    if type(PF) ~= "table" or not PF.spriteObp then return nil end

    local engineColored = false
    pcall(function()
      engineColored = (PF.usesGbcPack and PF.usesGbcPack() and true or false)
        or (PF.usesSpriteObp and PF.usesSpriteObp() and true or false)
    end)
    if engineColored then return nil end

    pcall(function() colors = PF.spriteObp(record, spriteId) end)
  end
  if type(colors) ~= "table" or type(colors[4]) ~= "table" then return nil end

  local baked = nil
  pcall(function()
    local data = nil
    local okA, Assets = pcall(require, "src.render.Assets")
    if okA and type(Assets) == "table" and Assets.imageData then
      data = Assets.imageData(record.image)
    else
      data = love.image.newImageData(record.image)
    end
    if not (data and data.mapPixel) then return end
    data:mapPixel(function(_, _, r, gr, b, a)
      if a == 0 then return r, gr, b, a end
      -- OBJ colour 0 is unconditionally transparent on hardware, and the
      -- extracted sheets carry no alpha of their own.
      if r > 0.83 then return r, gr, b, 0 end
      local col = r > 0.5 and colors[2] or r > 0.17 and colors[3] or colors[4]
      return col[1] / 255, col[2] / 255, col[3] / 255, a
    end)
    baked = love.graphics.newImage(data)
    if baked.setFilter then
      pcall(function() baked:setFilter("nearest", "nearest") end)
    end
  end)
  return baked
end

-- ------- ROM arena (player cache only)
--
-- Gen 1/2 carts have no painted battle backdrop. What they do have is the
-- overworld tileset the player is standing on. We stamp those blocks into
-- the two-platform layout: the fight looks like the route it started on,
-- and not a pixel of that sheet is committed here.

local function peekOverworld()
  local ow = nil
  pcall(function()
    if mod and mod.world and mod.world.overworld then
      ow = mod.world:overworld()
    end
  end)
  return type(ow) == "table" and ow or nil
end

-- The shot driver (and any stub facade) loads this file with a mod that
-- has no world. The live Game still has the overworld on the stack --
-- read it from there so a house fight is not composed as OVERWORLD.
local function overworldFrom(game)
  -- Gen 3 has neither an overworld state nor a `game.stack` to find one on
  -- (Game3 carries no stack; its modal layers are the game3 Stack, reached
  -- through Gen3Ui), and its arena never asks: M.loadGen3 reads the map from
  -- the engine (M.gen3MapContext). So nothing below -- the stack walk
  -- included -- is reached on a FireRed / Emerald boot.
  if onGen3() then return nil end
  local ow = peekOverworld()
  if ow then return ow end
  if type(game) ~= "table" then return nil end
  local found = nil
  pcall(function()
    local states = game.stack and game.stack.states
    if type(states) == "table" then
      for i = #states, 1, -1 do
        local st = states[i]
        if type(st) == "table" and st.isOverworld then
          found = st
          return
        end
      end
    end
    local gow = game.overworld
    if type(gow) == "table" and gow.map then
      found = gow
    end
    -- Gold hangs the live map on game.world, not game.overworld
    -- and not an isOverworld stack state.
    local gw = game.world
    if type(gw) == "table" and gw.map then
      found = gw
    end
  end)
  return found
end

-- Tilesets that already look like a place you would fight. Houses, marts,
-- bedrooms and labs do not -- a boot on REDS_HOUSE_2F stamped green roofs
-- across the mounds. Indoor maps fall back to OVERWORLD grass instead.
-- Gyms and caves stay on their own sheet: those fights are supposed to
-- look like the room they started in.
local ARENA_FIELD_TILESETS = {
  OVERWORLD = true, FOREST = true, PLATEAU = true,
  CAVERN = true, CEMETERY = true, UNDERGROUND = true,
  GYM = true, DOJO = true, TILESET_GYM = true,
  TILESET_JOHTO = true, TILESET_KANTO = true,
  TILESET_PARK = true, TILESET_FOREST = true,
  TILESET_CAVE = true, TILESET_ICE_PATH = true,
  JOHTO_OVERWORLD = true,
}

local ARENA_INDOOR_HINT = {
  HOUSE = true, MART = true, POKECENTER = true, INTERIOR = true,
  LAB = true, LOBBY = true, CLUB = true, MUSEUM = true,
  FACILITY = true, MANSION = true, SHIP = true, SHIP_PORT = true,
}

-- GYM / DOJO / TILESET_GYM: keep the gym sheet even when the map says
-- INDOOR (every Johto gym does). A house environment must not win.
local function gymSheet(id)
  if type(id) ~= "string" or id == "" then return false end
  local u = id:upper()
  return u == "GYM" or u == "DOJO" or u == "TILESET_GYM"
    or u:find("GYM", 1, true) ~= nil
end

-- Pure: can the suite assert a house map falls back without LOVE.
function M.arenaFieldTileset(tilesetId, mapDef)
  local id = tilesetId
  if (type(id) ~= "string" or id == "") and type(mapDef) == "table" then
    id = mapDef.tileset
  end
  if gymSheet(id) then return true end
  if type(mapDef) == "table" then
    if mapDef.outdoor == true then return true end
    if mapDef.outdoor == false then return false end
    local env = mapDef.environment
    if env == "INDOOR" then return false end
    if env == "TOWN" or env == "ROUTE" or env == "CAVE" then return true end
    if type(id) ~= "string" or id == "" then
      id = mapDef.tileset
    end
  end
  if type(id) ~= "string" or id == "" then return false end
  local uid = id:upper()
  if ARENA_FIELD_TILESETS[id] or ARENA_FIELD_TILESETS[uid] then
    return true
  end
  if ARENA_INDOOR_HINT[id] or ARENA_INDOOR_HINT[uid] then
    return false
  end
  if uid:find("HOUSE", 1, true) or uid:find("CENTER", 1, true)
      or uid:find("MART", 1, true) or uid:find("INTERIOR", 1, true)
      or uid:find("LAB", 1, true) or uid:find("GATE", 1, true) then
    return false
  end
  if uid:find("OVERWORLD", 1, true) or uid:find("FOREST", 1, true)
      or uid:find("CAVE", 1, true) or uid:find("CAVERN", 1, true)
      or uid:find("PARK", 1, true) then
    return true
  end
  return false
end

-- Inverse of the field check: a named indoor tileset (or a map that
-- says it is indoor). Empty input is neither -- a headless boot with
-- no map still takes the outdoor PNG, not a bedroom.
function M.arenaIndoor(tilesetId, mapDef)
  if M.arenaFieldTileset(tilesetId, mapDef) then return false end
  if type(mapDef) == "table" then
    if mapDef.outdoor == false then return true end
    if mapDef.environment == "INDOOR" then return true end
    if type(tilesetId) ~= "string" or tilesetId == "" then
      tilesetId = mapDef.tileset
    end
  end
  if type(tilesetId) ~= "string" or tilesetId == "" then return false end
  return true
end

-- The three drop-in buckets. Gym wins over a house environment (Johto).
-- Empty input is wild -- same default as the outdoor authored PNG.
function M.arenaKind(tilesetId, mapDef)
  local id = tilesetId
  if (type(id) ~= "string" or id == "") and type(mapDef) == "table" then
    id = mapDef.tileset
  end
  if gymSheet(id) then return "gym" end
  if M.arenaIndoor(tilesetId, mapDef) then return "indoor" end
  return "wild"
end

function M.arenaKindFromWorld(game)
  local ow = overworldFrom(game)
  local map = ow and ow.map
  local id = nil
  if type(map) == "table" then
    if type(map.tileset) == "table" then
      id = map.tileset.id
    end
    if (type(id) ~= "string" or id == "") and type(map.def) == "table" then
      id = map.def.tileset
    end
  end
  return M.arenaKind(id, map and map.def)
end

local function lookupTileset(sets, id)
  if type(sets) ~= "table" or type(id) ~= "string" then return nil end
  local ts = sets[id]
  if type(ts) == "table" and type(ts.image) == "string" then return ts end
  for _, row in pairs(sets) do
    if type(row) == "table" and row.id == id and type(row.image) == "string" then
      return row
    end
  end
  return nil
end

local function nonemptyTilesets(t)
  if type(t) ~= "table" then return nil end
  for _, row in pairs(t) do
    if type(row) == "table" and type(row.image) == "string" then
      return t
    end
  end
  return nil
end

local function gameTilesets(game)
  local data = game and game.data
  if type(data) ~= "table" then return nil end
  local gen2 = nonemptyTilesets(data.gen2Tilesets)
  local gen1 = nonemptyTilesets(data.tilesets)
  local gen = nil
  pcall(function() gen = Gen.generation(game) end)
  if gen == 2 then return gen2 or gen1 end
  return gen1 or gen2
end

function M.arenaTilesets(game)
  return gameTilesets(game)
end

function M.overworldFrom(game)
  return overworldFrom(game)
end

local function fallbackFieldTileset(game)
  local sets = gameTilesets(game)
  if not sets then return nil end
  local prefer = { "OVERWORLD", "TILESET_JOHTO", "JOHTO_OVERWORLD", "FOREST" }
  for i = 1, #prefer do
    local ts = lookupTileset(sets, prefer[i])
    if ts then return ts end
  end
  return nil
end

local function fallbackIndoorTileset(game, id)
  local sets = gameTilesets(game)
  if not sets then return nil end
  local ts = lookupTileset(sets, id)
  if ts then return ts end
  local prefer = {
    "REDS_HOUSE_2", "REDS_HOUSE_1", "HOUSE",
    "TILESET_PLAYERS_HOUSE", "TILESET_PLAYERS_ROOM", "TILESET_HOUSE",
  }
  for i = 1, #prefer do
    ts = lookupTileset(sets, prefer[i])
    if ts then return ts end
  end
  return nil
end

local function romTileset(game)
  local ow = overworldFrom(game)
  local map = ow and ow.map
  local live = map and map.tileset
  local liveId = (type(live) == "table" and live.id)
    or (map and map.def and map.def.tileset)
  local def = map and map.def
  local field = M.arenaFieldTileset(liveId, def)
  local indoor = M.arenaIndoor(liveId, def)
  if type(live) == "table" and type(live.image) == "string" then
    if field or indoor then
      return live, map, ow
    end
  end
  if indoor then
    local ts = fallbackIndoorTileset(game, liveId)
    if ts then return ts, map, ow end
  end
  -- Unknown / no live map: OVERWORLD grass, and drop the map so we do
  -- not feed a bedroom block id into the overworld sheet.
  return fallbackFieldTileset(game), nil, ow
end

-- Interiors inherit the last outdoor map. A teleport into PEWTER_GYM
-- from a route therefore paints gym tiles with ROUTE (grass-green +
-- ice-blue). Name the town from the map id so a gym fight wears that
-- town's palette even when lastOutdoor is wrong.
-- BLACKTHORN_GYM_2F and the other multi-floor gyms need `_GYM` not `_GYM$`.
function M.gymTownPalette(map)
  local id = nil
  pcall(function()
    id = (map and map.id) or (map and map.def and map.def.id)
  end)
  if type(id) ~= "string" then return nil end
  return id:match("^([A-Z]+)_GYM")
end

local function gen2Context(game, map)
  local ts = map and map.tileset
  if type(ts) == "table" and ts.generation == 2 then return true end
  local pals = game and game.data and game.data.gen2Palettes
  if type(pals) == "table" and type(pals.bg) == "table" then return true end
  local gen = nil
  pcall(function() gen = Gen.generation(game) end)
  return gen == 2
end

-- Gold: environment / special-tileset BG set, not an SGB town name.
-- AZALEA is not in the Red SGB pack; forcing it painted Johto gyms ROUTE.
local function gen2BgColors(game, ow, map)
  local pals = game and game.data and game.data.gen2Palettes
  if type(pals) ~= "table" then return nil end
  local ok, Palettes = pcall(require, "src.world.gen2.Palettes")
  if not (ok and Palettes and type(Palettes.bgSet) == "function") then
    return nil
  end
  local daytime = (ow and type(ow.daytime) == "string" and ow.daytime)
    or gen2Daytime()
  local set = nil
  pcall(function()
    set = Palettes.bgSet(pals, map and map.def, daytime)
  end)
  if type(set) ~= "table" then return nil end
  local colors = set[1] or set[2]
  if type(colors) == "table" and type(colors[4]) == "table" then
    return colors
  end
  return nil
end

-- SGB town name for a Gen 1 gym, or nil on Gold (use GBC pals instead).
function M.arenaSgbPaletteName(game, map)
  if gen2Context(game, map) then return nil end
  return M.gymTownPalette(map)
end

local function romBgColors(game, ow, map)
  if gen2Context(game, map) then
    return gen2BgColors(game, ow, map)
  end
  local PF = paletteFX()
  if type(PF) ~= "table" or type(PF.pal) ~= "function" then return nil end
  local name = "ROUTE"
  pcall(function()
    if ow and type(ow.paletteNameFor) == "function" and map then
      name = ow:paletteNameFor(map) or name
    elseif type(map) == "table" and type(map.palette) == "string" then
      name = map.palette
    end
  end)
  local town = M.arenaSgbPaletteName(game, map)
  if type(town) == "string" and town ~= "" then
    local named = nil
    pcall(function() named = PF.pal(game and game.data, town) end)
    if type(named) == "table" and type(named[4]) == "table" then
      name = town
    end
  end
  local colors = nil
  pcall(function() colors = PF.pal(game and game.data, name) end)
  if type(colors) ~= "table" or type(colors[4]) ~= "table" then
    pcall(function() colors = PF.pal(game and game.data, "ROUTE") end)
  end
  if type(colors) ~= "table" or type(colors[4]) ~= "table" then return nil end
  return colors
end

-- BG tiles: colour 0 is paper, not a key. Same 4-shade cutoffs as
-- bakeSheetColor so a tile and a trainer sheet agree on what "light" is.
local function bakeTilesetBg(path, colors)
  if type(path) ~= "string" or path == "" then return nil end
  if type(colors) ~= "table" or type(colors[4]) ~= "table" then return nil end
  if not (love and love.image and love.image.newImageData
      and love.graphics and love.graphics.newImage) then
    return nil
  end
  local baked = nil
  pcall(function()
    local data = nil
    local okA, Assets = pcall(require, "src.render.Assets")
    if okA and type(Assets) == "table" and Assets.imageData then
      data = Assets.imageData(path)
    else
      data = love.image.newImageData(path)
    end
    if not (data and data.mapPixel) then return end
    data:mapPixel(function(_, _, r, gr, b, a)
      if a == 0 then return r, gr, b, a end
      local col = r > 0.83 and colors[1]
        or r > 0.5 and colors[2]
        or r > 0.17 and colors[3]
        or colors[4]
      return col[1] / 255, col[2] / 255, col[3] / 255, a
    end)
    baked = love.graphics.newImage(data)
    if baked.setFilter then
      pcall(function() baked:setFilter("nearest", "nearest") end)
    end
  end)
  return baked
end

local function countTile(block, tile)
  if type(block) ~= "table" or tile == nil then return 0 end
  local n = 0
  for i = 1, 16 do
    if block[i] == tile then n = n + 1 end
  end
  return n
end

-- Engine TREE_WALL_BLOCK ($0F). Named here so the mod never requires
-- src.render.TileRenderer -- the loader tripwire would swallow that
-- require, and the first non-walkable OVERWORLD block is a Pallet roof.
local OVERWORLD_TREE_WALL = 0x0F

local function pickRomBlocks(tileset, map, ow)
  local blocks = tileset and tileset.blocks
  if type(blocks) ~= "table" or #blocks < 1 then return nil end
  local ground = 1
  local grass = tileset.grassTile
  if type(grass) == "number" then
    local best, score = 1, -1
    for i = 1, #blocks do
      local n = countTile(blocks[i], grass)
      if n > score then best, score = i, n end
    end
    if score > 0 then ground = best end
  elseif map and type(map.blockAt) == "function" then
    local p = (ow and ow.player) or (map and map.player)
    local cx = p and (p.cellX or p.x)
    local cy = p and (p.cellY or p.y)
    if type(cx) == "number" and type(cy) == "number" then
      local ok, id = pcall(map.blockAt, map, math.floor(cx / 2), math.floor(cy / 2))
      if ok and type(id) == "number" and blocks[id + 1] then
        ground = id + 1
      end
    end
  end
  local walk = {}
  for _, t in ipairs(listOf(tileset.walkable)) do
    walk[t] = true
  end
  local function collisionWalkable(quad)
    if type(quad) ~= "table" then return false end
    local n = 0
    for i = 1, 4 do
      local c = quad[i]
      -- LAND: CollisionPermissionTable lo-nybble 0. Floor $00 is the
      -- gym/cave ground; grass $14/$18 is a field. Do not require
      -- src.world.gen2.Permissions (loader tripwire).
      if c == 0 or c == 0x10 or c == 0x14 or c == 0x18 or c == 0x1c then
        n = n + 1
      end
    end
    -- 3 of 4: a statue on a floor plinth is 2/4 and must stay decor.
    return n >= 3
  end
  local function walkableBlock(block, index)
    if type(tileset.collision) == "table" and type(index) == "number" then
      local quad = tileset.collision[index]
      if type(quad) == "table" then
        return collisionWalkable(quad)
      end
    end
    if type(block) ~= "table" then return false end
    local n = 0
    for i = 1, 16 do
      if walk[block[i]] then n = n + 1 end
    end
    return n >= 8
  end
  -- Grass fights stay on grass: the first other walkable on OVERWORLD is
  -- a flower/path scrap, and the first solid is a house roof. A gym or
  -- cave has no grassTile -- the first other walkable there is a striped
  -- wall/floor hybrid, which stamps as scanlines with white rectangles.
  local surround, decor = ground, ground
  local id = tileset.id or (map and map.def and map.def.tileset)
  local indoor = M.arenaIndoor(id, map and map.def)
  local roomSheet = indoor or type(grass) ~= "number"
  if roomSheet then
    -- Plain floor + plain wall. Skip the $AA filler REDS_HOUSE puts at
    -- index 1, the all-zero GYM filler, and mixed furniture / statue
    -- scraps (many unique tiles). Gen 2 sheets can have tile ids >= 128
    -- (Crystal two-bank); that is not filler there.
    local gen2sheet = tileset.generation == 2
      or type(tileset.collision) == "table"
    local function junk(block)
      if type(block) ~= "table" then return true end
      local n, zeros = 0, 0
      for i = 1, 16 do
        local t = block[i]
        if type(t) ~= "number" then
          n = n + 1
        elseif (not gen2sheet) and t >= 128 then
          n = n + 1
        end
        if t == 0 then zeros = zeros + 1 end
      end
      return n >= 8 or zeros >= 8
    end
    local function score(block)
      local counts, modeN, uniq = {}, 0, 0
      for i = 1, 16 do
        local t = block[i]
        if t ~= nil then
          counts[t] = (counts[t] or 0) + 1
          if counts[t] == 1 then uniq = uniq + 1 end
          if counts[t] > modeN then modeN = counts[t] end
        end
      end
      return modeN * 4 - uniq
    end
    local bestG, bestGS = ground, -1
    local bestD, bestDS = decor, -1
    for i = 1, #blocks do
      if not junk(blocks[i]) then
        local s = score(blocks[i])
        if walkableBlock(blocks[i], i) then
          if s > bestGS then bestG, bestGS = i, s end
        elseif s > bestDS then
          bestD, bestDS = i, s
        end
      end
    end
    if bestGS > 0 then ground, surround = bestG, bestG end
    if bestDS > 0 then decor = bestD end
    -- GYM / DOJO / TILESET_GYM: the plain wall is a pale slab. Gen 1
    -- Rhydon statues (tiles 7/8/23/24) mark the rim when present;
    -- otherwise the most pictorial non-walkable block (Johto gyms).
    if gymSheet(id) then
      local statue = { [7] = true, [8] = true, [23] = true, [24] = true }
      local bestSt, bestStN = nil, 0
      for i = 1, #blocks do
        if not junk(blocks[i]) then
          local n = 0
          for k = 1, 16 do
            if statue[blocks[i][k]] then n = n + 1 end
          end
          if n > bestStN then bestSt, bestStN = i, n end
        end
      end
      if bestStN >= 8 then
        decor = bestSt
      else
        local bestMix, bestMixU = nil, 3
        for i = 1, #blocks do
          if not junk(blocks[i]) and not walkableBlock(blocks[i], i)
              and i ~= ground then
            local uniq = 0
            local seen = {}
            for k = 1, 16 do
              local t = blocks[i][k]
              if t ~= nil and not seen[t] then
                seen[t] = true
                uniq = uniq + 1
              end
            end
            if uniq > bestMixU then bestMix, bestMixU = i, uniq end
          end
        end
        if bestMix then decor = bestMix end
      end
    end
  end
  if not roomSheet then
    if (id == "OVERWORLD" or id == nil) and blocks[OVERWORLD_TREE_WALL + 1] then
      decor = OVERWORLD_TREE_WALL + 1
    elseif map and map.def and type(map.def.borderBlock) == "number"
        and blocks[map.def.borderBlock + 1] then
      decor = map.def.borderBlock + 1
    end
  end
  return ground, surround, decor
end

-- Pure: the suite can pin grass + tree-wall without LOVE.
function M.pickArenaBlocks(tileset, map, ow)
  return pickRomBlocks(tileset, map, ow)
end

local function stampBlock(gfx, img, quads, block, x, y)
  if type(block) ~= "table" then return end
  for i = 1, 16 do
    local tile = block[i]
    local q = quads[tile]
    if q then
      gfx.draw(img, q, x + ((i - 1) % 4) * 8, y + math.floor((i - 1) / 4) * 8)
    end
  end
end

function M.composeRomArena(game)
  if type(game) ~= "table" then return nil end
  if not (love and love.graphics and love.graphics.newCanvas) then return nil end
  local tileset, map, ow = romTileset(game)
  if not tileset then return nil end
  local colors = romBgColors(game, ow, map)
  local img = bakeTilesetBg(tileset.image, colors)
  if not img then
    local ok, raw = pcall(love.graphics.newImage, tileset.image)
    if ok then img = raw end
  end
  if not img then return nil end
  local ground, surround, decor = pickRomBlocks(tileset, map, ow)
  if not ground then return nil end
  local blocks = tileset.blocks
  local iw, ih = 8, 8
  pcall(function()
    iw, ih = img:getDimensions()
  end)
  local perRow = tonumber(tileset.tilesPerRow) or math.max(1, math.floor(iw / 8))
  local quads = {}
  local tileCount = math.floor(iw / 8) * math.floor(ih / 8)
  for t = 0, tileCount - 1 do
    local ok, q = pcall(love.graphics.newQuad,
      (t % perRow) * 8, math.floor(t / perRow) * 8, 8, 8, iw, ih)
    if ok then quads[t] = q end
  end
  local okC, canvas = pcall(love.graphics.newCanvas, M.WIDTH, M.HEIGHT)
  if not (okC and canvas) then return nil end
  local prev = nil
  pcall(function() prev = love.graphics.getCanvas() end)
  local painted = false
  pcall(function()
    love.graphics.setCanvas(canvas)
    local indoor = M.arenaIndoor(
      tileset.id or (map and map.def and map.def.tileset),
      map and map.def)
    if indoor then
      love.graphics.clear(0.55, 0.38, 0.22, 1)
    else
      love.graphics.clear(0.69, 0.52, 0.31, 1)
    end
    love.graphics.setColor(1, 1, 1, 1)
    local function inEllipse(x, y, cx, cy, rx, ry)
      local dx, dy = (x - cx) / rx, (y - cy) / ry
      return dx * dx + dy * dy <= 1
    end
    for by = 0, math.ceil(M.HEIGHT / 32) do
      for bx = 0, math.ceil(M.WIDTH / 32) do
        local px, py = bx * 32 + 16, by * 32 + 16
        local which = surround
        if inEllipse(px, py, M.MON_COLUMN_ALLY, 188, 102, 82)
            or inEllipse(px, py, M.MON_COLUMN_FOE, 162, 90, 72) then
          which = ground
        elseif bx <= 1 or bx >= 18 or by == 0 then
          which = decor
        end
        stampBlock(love.graphics, img, quads, blocks[which], bx * 32, by * 32)
      end
    end
    painted = true
  end)
  pcall(function() love.graphics.setCanvas(prev) end)
  if not painted then return nil end
  pcall(function()
    if canvas.setFilter then canvas:setFilter("nearest", "nearest") end
  end)
  return canvas, map ~= nil
end

-- ======================================================================
-- the Gen 3 arm
-- ======================================================================
--
-- FireRed, LeafGreen and Emerald keep their art pre-decoded in the player's
-- import cache (RGBA, no palettes to apply), and the engine hands it out as
-- LOVE images: `Pokemon.frontPic/backPic/icon`, `TrainerPic.front`,
-- `OwSprites.getDraw`, `BattleChrome.terrain`. Every one of those is reached
-- through src/Gen3.lua, so nothing here runs -- or requires anything -- off a
-- Gen 3 boot. What this section adds on top is only arithmetic:
--
--   * **Pics stand on their own feet.** A GB pic is bottom-aligned in its
--     56x56 box, which is what monDrawParams' 0.85 anchor assumes. A GBA pic
--     is not: the art sits anywhere in its 64x64 cell and the cart moves it
--     down by the species' pic y-offset (pret gMonFrontPicCoords), which works
--     out to "the lowest opaque row lands on the cell's floor". M.picBounds
--     measures that row once per image, so the arena, the list preview and the
--     classic stage all put the feet where the cart does -- for a sprite mod's
--     replacement art too, which no offset table knows about.
--   * **Whole pixels.** 64px art in a 60px box is drawn at 1x, not at 0.94
--     (monDrawParams' `integer`); icons are 32x32 at 2x; trainers 16x32 at 2x.
--   * **The ground is the cart's.** The arena backdrop is the battle
--     background the cart would pick for this map (the same terrain rules
--     battle_bridge.lua applies at a battle start), widened at 2x; and every
--     monster stands on the cart's own platform oval, cut out of that
--     background, rather than on a painted mound.
--
-- ------- what a battle screen hands the arena on Gen 3
--
-- M.draw(battle, ctx, eng) is the Gen 1 / Gen 2 call, unchanged; on Gen 3 the
-- ctx carries (MediatedBattle, CoopBattle):
--
--   seat.front       M.gen3Front(monOrSpecies, { form, shiny, personality })
--   seat.icon        M.gen3Icon(monOrSpecies) -- the engine's icon record;
--                    animated here (M.gen3IconFrame / gen3IconBob)
--   seat.elevation   M.gen3Elevation(species) -- a floater's lift
--   seat.substitute  true while a Substitute is up: the cart's doll stands in
--   human.spriteId   an OBJ_EVENT_GFX_* name (the player's look, a peer's --
--                    with human.version / human.gender, contract C3 -- or
--                    Gen.trainerWalkSpriteId's walker for an NPC)
--   human.trainerPic an NPC's TRAINER_PIC_* id (picId / pic accepted), or the
--                    pic image itself: drawn instead of the walker
--   ctx.weather      "RAIN" | "SUN" | "SAND" | "HAIL" (any case) -- painted
--                    over the field (M.drawWeather)
--
-- The screen is a Gen3Ui.pushState state: drawsWidescreen() true means this
-- arena, painted in window space from drawWidescreen(w, h) (Gen3Ui's
-- render.hud pass), exactly as Gold's; false means CLASSIC BATTLE UI, drawn
-- into the 240x160 canvas from draw() by ClassicBattle.drawGen3.

G3.FIELD_ROWS = 112   -- battle background rows above the textbox chrome
G3.FOE_FEET_Y = 71    -- where the cart stands a foe's feet (base 40 + 31)
G3.ARENA_SCALE = 2    -- the wallpaper's scale on the 640x360 arena
M.GBA_FOE_FEET_Y = G3.FOE_FEET_Y

-- A drawable's pixels, read back through a scratch canvas (LOVE 11 has no
-- Image:newImageData). nil without LOVE or on any failure. The caller's canvas,
-- transform, scissor, shader, blend mode and colour all survive (push "all").
--
-- **Always one pixel per unit of the drawable's own getDimensions()**, because
-- every caller does its arithmetic in those units. A canvas can hold more: a
-- sprite mod's HD pic reports 64x64 over 256x256 pixels (`dpiscale` 4), and
-- newCanvas takes the display's own scale by default on a scaled Windows
-- desktop. Read raw, the empty rows under such a pic counted several times
-- over, and the monster was drawn that far below its shadow.
function G3.readback(img)
  local gfx = love and love.graphics
  if not (gfx and gfx.newCanvas and img and img.getDimensions) then return nil end
  local data = nil
  pcall(function()
    local iw, ih = img:getDimensions()
    if iw < 1 or ih < 1 or iw > 1024 or ih > 1024 then return end
    if img.typeOf and img:typeOf("Canvas") and img.newImageData
        and (not img.getDPIScale or img:getDPIScale() == 1) then
      data = img:newImageData()
      return
    end
    local canvas = gfx.newCanvas(iw, ih, { dpiscale = 1 })
    gfx.push("all")
    local drew = pcall(function()
      gfx.setCanvas(canvas)
      gfx.origin()
      gfx.setScissor()
      if gfx.setShader then gfx.setShader() end
      gfx.setBlendMode("alpha")
      gfx.clear(0, 0, 0, 0)
      gfx.setColor(1, 1, 1, 1)
      gfx.draw(img, 0, 0)
    end)
    gfx.pop()
    if drew then data = canvas:newImageData() end
  end)
  return data
end
M.readback = G3.readback

-- A picture's opaque bounds, { top, bottom, left, right, w, h } in its own
-- pixels, or nil (no LOVE, fully transparent, unreadable). Measured once per
-- image and remembered weakly.
function M.picBounds(img)
  if img == nil then return nil end
  local hit = G3.bounds[img]
  if hit ~= nil then return hit or nil end
  local out = false
  local data = G3.readback(img)
  if data then
    pcall(function()
      local iw, ih = data:getDimensions()
      local top, bottom, left, right
      for y = 0, ih - 1 do
        for x = 0, iw - 1 do
          local _, _, _, a = data:getPixel(x, y)
          if a > 0 then
            if not top then top = y end
            bottom = y
            if not left or x < left then left = x end
            if not right or x > right then right = x end
          end
        end
      end
      if top then
        out = { top = top, bottom = bottom, left = left, right = right, w = iw, h = ih }
      end
    end)
  end
  G3.bounds[img] = out
  return out or nil
end

-- How many transparent rows sit under the art: the distance the cart's pic
-- offset moves it down. 0 when the bounds are unknown (the pic is then drawn
-- as a bottom-aligned GB pic would be, which is a sane fallback).
function M.picFloorPad(img)
  local b = M.picBounds(img)
  if not b then return 0 end
  return math.max(0, b.h - 1 - b.bottom)
end

-- ------- the art a seat carries (what MediatedBattle / CoopBattle put on it)

-- A seat's `front`: the 64x64 battle front pic as a LOVE image, for a mon
-- table (egg, Unown letter, Spinda spots, shiny from OT + PID -- the engine's
-- own mon-aware pick) or a species number (`opts.form/shiny/personality`).
function M.gen3Front(subject, opts)
  local entry = Gen3.frontPic(subject, opts)
  if type(entry) == "table" then return entry.image end
  return nil
end

-- The back pic (the classic stage's own-side battler).
function M.gen3Back(subject, opts)
  local entry = Gen3.backPic(subject, opts)
  if type(entry) == "table" then return entry.image end
  return nil
end

-- A seat's `icon`: the engine's party-icon record itself ({ image, w = 32,
-- h = 32, frames, quads }), which the draw code animates.
function M.gen3Icon(subject)
  local icon = Gen3.icon(subject)
  if type(icon) == "table" and icon.image then return icon end
  return nil
end

-- An NPC trainer's front pic (TRAINER_PIC_* id), as an image.
function M.gen3TrainerPic(picId)
  local entry = Gen3.trainerPic(picId)
  if type(entry) == "table" then return entry.image end
  return nil
end

-- A trainer's back pic strip (the engine's trainer_pic.lua TrainerPic.back
-- entry: { image, w, h, frames }, frames of 64x64 stacked), by the cart's
-- TRAINER_BACK_PIC_* index -- the player's is their gender, a partner's his
-- own (pret battle_controller_player_partner.c:1303 TRAINER_BACK_PIC_STEVEN)
-- -- or by the engine battle profile's `backPics` key ("steven", "wally";
-- profiles/emerald/battle.lua), which is how the engine's own battle names
-- it (battle/init.lua st.partner.backPic).  Gen3.trainerBackPic takes a
-- gender alone, so the index is asked of the engine here.  nil off Gen 3, or
-- with no such pic in the player's cache.
function M.gen3TrainerBackPic(which)
  local index = tonumber(which)
  if index == nil and type(which) == "string" and which ~= "" then
    local Profile = Gen3.engine("src.core.game3.battle.profile")
    local ok, bp = false, nil
    if Profile and type(Profile.get) == "function" then
      ok, bp = pcall(Profile.get, Gen3.session and Gen3.session() or nil)
    end
    local pics = ok and type(bp) == "table" and bp.backPics or nil
    index = type(pics) == "table" and tonumber(pics[which]) or nil
  end
  if index == nil or index < 0 then return nil end
  local TrainerPic = Gen3.engine("src.core.game3.trainer_pic")
  if not (TrainerPic and type(TrainerPic.back) == "function") then return nil end
  local ok, entry = pcall(TrainerPic.back, math.floor(index))
  if ok and type(entry) == "table" and entry.image then return entry end
  return nil
end

-- The player's own FRONT pic id (pret pokemon.c PlayerGenderToFrontTrainerPicId:
-- TRAINER_PIC_BRENDAN / TRAINER_PIC_MAY on Emerald, by the save's gender --
-- what the cart draws for the player beside a frontier partner,
-- battle_controller_player.c:2304), read through the engine's constants for
-- the running cart (the engine's own hall_of_fame.lua / dome_tourney.lua
-- spelling).  FireRed / LeafGreen name RED / LEAF.  nil off Gen 3, or when
-- the cart names no such pic; draw it with M.gen3TrainerPic.
M.PLAYER_FRONT_PICS3 = {
  rse = { [0] = "TRAINER_PIC_BRENDAN", [1] = "TRAINER_PIC_MAY" },
  frlg = { [0] = "TRAINER_PIC_RED", [1] = "TRAINER_PIC_LEAF" },
}
function M.gen3PlayerFrontPicId(gender)
  local C = Gen3.engine("src.core.game3.constants")
  if not (type(C) == "table" and type(C.of) == "function") then return nil end
  local okSet, set = pcall(C.of, Gen3.version and Gen3.version() or nil)
  if not (okSet and type(set) == "table" and type(set.id) == "function") then return nil end
  local family = (Gen3.family and Gen3.family()) == "frlg" and "frlg" or "rse"
  local g = (Gen3.genderOf and Gen3.genderOf(gender)) or ((gender == 1) and 1 or 0)
  local name = M.PLAYER_FRONT_PICS3[family][g == 1 and 1 or 0]
  local okId, id = pcall(set.id, set, "trainer_classes", name)
  id = okId and tonumber(id) or nil
  if id == nil or id < 0 then return nil end
  return math.floor(id)
end

-- A seat's `elevation`: how far the cart floats this species over its
-- platform (pret gEnemyMonElevation -- Gastly, the Magnemite line...), or nil.
-- Read from the engine's PicCoords, which is per version (Emerald's comes out
-- of the player's cache).
function M.gen3Elevation(species)
  local sp = tonumber(species)
  if not sp then return nil end
  local PicCoords = Gen3.engine("src.core.game3.battle.pic_coords")
  if not PicCoords then return nil end
  local ok, elev = pcall(function() return PicCoords.elev[sp] end)
  elev = ok and tonumber(elev) or nil
  if elev and elev > 0 then return elev end
  return nil
end

-- One frame of a Gen 3 party icon: (image, quad, size). `icon` is the engine
-- record (M.gen3Icon) or a bare 32xN sheet of stacked frames; `frame` picks
-- the bob frame. nil when there is nothing drawable.
function M.gen3IconFrame(icon, frame)
  if icon == nil then return nil end
  frame = math.floor(num(frame, 0))
  if type(icon) == "table" and icon.image ~= nil then
    local img = icon.image
    if img == nil then return nil end
    local frames = math.max(1, math.floor(num(icon.frames, 1)))
    local q = type(icon.quads) == "table" and icon.quads[frame % frames] or nil
    return img, q, math.floor(num(icon.w, 32))
  end
  if not icon.getDimensions then return nil end
  local okD, iw, ih = pcall(icon.getDimensions, icon)
  if not okD then return nil end
  local size = math.min(iw, ih)
  local frames = math.max(1, math.floor(ih / math.max(size, 1)))
  local quads = G3.iconQuads[icon]
  if quads == nil and love and love.graphics and love.graphics.newQuad then
    quads = {}
    for f = 0, frames - 1 do
      local okQ, q = pcall(love.graphics.newQuad, 0, f * size, size, size, iw, ih)
      if okQ then quads[f] = q end
    end
    G3.iconQuads[icon] = quads
  end
  return icon, quads and quads[frame % frames] or nil, size
end

-- The party-icon bob: the cart flips the two frames about six times a second.
function M.gen3IconBob(frame)
  return math.floor(num(frame, 0) / 10) % 2
end

-- ------- the Substitute doll

-- The cart's own doll (pret SUBSTITUTE_DOLL_FRONT / _BACK, out of the
-- player's battle-animation cache): the front one for a foe -- and for every
-- seat on the side-on arena, which draws front pics both ways -- the back one
-- for the classic page's own seat. nil when the cache has none.
function M.gen3SubstituteDoll(back)
  local Anim = Gen3.engine("src.core.game3.battle.anim")
  if not (Anim and type(Anim.substituteImage) == "function") then return nil end
  -- battler 0 is the player's side, 1 the foe's (AnimCoords.sideOf)
  local ok, img = pcall(Anim.substituteImage, back and 0 or 1)
  if ok and img then return img end
  return nil
end

-- An original stand-in for that doll, for a cache without the animation
-- pack: a plush silhouette in primitives, feet on (cx, feetY), `size` tall.
-- Vector art made here; no pixel of it comes from a ROM.
function M.drawDollStandIn(gfx, cx, feetY, size, alpha, flip)
  size = num(size, 40)
  alpha = clamp(num(alpha, 1), 0, 1)
  local u = size / 40
  local dir = flip and -1 or 1
  pcall(function()
    local body = { 0.95, 0.90, 0.74 }
    local line = { 0.36, 0.30, 0.22 }
    gfx.setColor(line[1], line[2], line[3], alpha)
    gfx.ellipse("fill", cx, feetY - 12 * u, 13 * u, 12 * u)
    gfx.circle("fill", cx, feetY - 29 * u, 10 * u)
    gfx.polygon("fill", cx - 9 * u, feetY - 33 * u, cx - 5 * u, feetY - 44 * u,
      cx - 1 * u, feetY - 36 * u)
    gfx.polygon("fill", cx + 9 * u, feetY - 33 * u, cx + 5 * u, feetY - 44 * u,
      cx + 1 * u, feetY - 36 * u)
    gfx.setColor(body[1], body[2], body[3], alpha)
    gfx.ellipse("fill", cx, feetY - 12 * u, 12 * u, 11 * u)
    gfx.circle("fill", cx, feetY - 29 * u, 9 * u)
    gfx.polygon("fill", cx - 8 * u, feetY - 33 * u, cx - 5 * u, feetY - 42 * u,
      cx - 2 * u, feetY - 35 * u)
    gfx.polygon("fill", cx + 8 * u, feetY - 33 * u, cx + 5 * u, feetY - 42 * u,
      cx + 2 * u, feetY - 35 * u)
    gfx.setColor(line[1], line[2], line[3], alpha)
    gfx.circle("fill", cx + dir * 4 * u, feetY - 30 * u, 1.5 * u)
    gfx.circle("fill", cx - dir * 2 * u, feetY - 30 * u, 1.5 * u)
    gfx.rectangle("fill", cx - 5 * u, feetY - 18 * u, 10 * u, math.max(1, u))
    gfx.setColor(1, 1, 1, 1)
  end)
end

-- ------- weather

-- A weather value as any caller spells it (the referee's RAIN / SUN / SAND /
-- HAIL, or rain / sunny / sandstorm / hail) -> one of those four, or nil.
function M.weatherKey(value)
  if value == nil or value == false then return nil end
  local s = tostring(value):upper()
  if s:find("RAIN", 1, true) then return "RAIN" end
  if s:find("SUN", 1, true) then return "SUN" end
  if s:find("SAND", 1, true) then return "SAND" end
  if s:find("HAIL", 1, true) or s:find("SNOW", 1, true) then return "HAIL" end
  return nil
end

-- The four skies: a wash over the field, and what falls or drifts through
-- it. Original colours, like the particle palettes (src/Vfx.lua).
M.WEATHER_LOOK = {
  RAIN = { tint = { 0.20, 0.30, 0.66, 0.22 }, dot = { 0.86, 0.92, 1.00, 0.85 } },
  SUN  = { tint = { 1.00, 0.84, 0.40, 0.16 }, dot = { 1.00, 0.96, 0.72, 0.18 } },
  SAND = { tint = { 0.78, 0.60, 0.32, 0.24 }, dot = { 0.88, 0.72, 0.46, 0.90 } },
  HAIL = { tint = { 0.80, 0.90, 1.00, 0.18 }, dot = { 0.96, 0.99, 1.00, 0.95 } },
}

-- Paint `key`'s weather into the rect (x, y, w, h) at animation tick `frame`.
-- `unit` scales every particle (1 on the 640x360 arena, ~0.5 on the 240x160
-- classic page). Deterministic -- a particle is a pure function of its index
-- and the tick, with Vfx.rand01 for the scatter -- so two players watching one
-- fight see the same rain. Draws nothing outside the rect, with no scissor
-- (the arena is drawn under a scale transform that a window-space scissor
-- would not follow). Returns true when it painted.
function M.drawWeather(key, x, y, w, h, frame, unit)
  local gfx = g()
  local look = M.WEATHER_LOOK[M.weatherKey(key) or ""]
  if not (gfx and look) then return false end
  x, y, w, h = num(x, 0), num(y, 0), num(w, M.WIDTH), num(h, M.FIELD_HEIGHT)
  frame = num(frame, 0)
  unit = math.max(0.25, num(unit, 1))
  local rand = Vfx.rand01
  local area = (w * h) / (M.WIDTH * M.FIELD_HEIGHT)
  local function wrap(v, lo, span) return lo + (v % span) end
  -- Where particle i starts, as fractions of the rect: the R2 low-discrepancy
  -- sequence (the plastic number's reciprocals), so a sky is evenly scattered
  -- rather than bunched into the lines a hash lattice draws.
  local function spot(i)
    return (0.5 + i * 0.7548776662466927) % 1, (0.5 + i * 0.5698402909980532) % 1
  end
  return pcall(function()
    local t = look.tint
    gfx.setColor(t[1], t[2], t[3], t[4])
    gfx.rectangle("fill", x, y, w, h)
    local c = look.dot
    local mode = M.weatherKey(key)
    if mode == "RAIN" then
      local n = math.max(12, math.floor(70 * area / unit + 0.5))
      local len, lean = 14 * unit, 4 * unit
      local thick = math.max(1, math.floor(2 * unit + 0.5))
      gfx.setColor(c[1], c[2], c[3], c[4])
      for i = 1, n do
        local fx, fy = spot(i)
        local speed = 0.8 + 0.4 * rand(i, 2, 11)
        local px = wrap(fx * w - frame * 3 * unit * speed, x + lean, w - lean - thick)
        local py = wrap(fy * h + frame * 12 * unit * speed, y, h - len)
        gfx.polygon("fill", px, py, px + thick, py,
          px - lean + thick, py + len, px - lean, py + len)
      end
    elseif mode == "SUN" then
      local pulse = 0.5 + 0.5 * math.sin(frame * 0.05)
      local cx, cy = x + w * 0.10, y + h * 0.08
      for k = 3, 1, -1 do
        gfx.setColor(c[1], c[2], c[3], c[4] * (0.7 + 0.3 * pulse) * (4 - k) / 2)
        gfx.circle("fill", cx, cy, (26 + 22 * k) * unit)
      end
      gfx.setColor(c[1], c[2], c[3], c[4] * 0.8)
      for r = 0, 5 do
        local a = r * math.pi / 10 + 0.15 + frame * 0.002
        local l = (w + h) * (0.35 + 0.1 * rand(r, 3, 17))
        gfx.polygon("fill", cx, cy, cx + math.cos(a - 0.03) * l, cy + math.sin(a - 0.03) * l,
          cx + math.cos(a + 0.03) * l, cy + math.sin(a + 0.03) * l)
      end
    elseif mode == "SAND" then
      local n = math.max(16, math.floor(110 * area / unit + 0.5))
      local s = math.max(2, math.floor(2 * unit + 0.5))
      gfx.setColor(c[1], c[2], c[3], c[4])
      for i = 1, n do
        local fx, fy = spot(i)
        local speed = 0.7 + 0.6 * rand(i, 1, 13)
        local px = wrap(fx * w + frame * 7 * unit * speed, x, w - s * 2)
        local py = wrap(fy * h + math.sin(frame * 0.08 + i) * 3 * unit
          + frame * 0.6 * unit, y, h - s)
        gfx.rectangle("fill", math.floor(px), math.floor(py), s * 2, s)
      end
    elseif mode == "HAIL" then
      local n = math.max(10, math.floor(45 * area / unit + 0.5))
      local s = math.max(2, math.floor(3 * unit + 0.5))
      for i = 1, n do
        local fx, fy = spot(i)
        local speed = 0.8 + 0.4 * rand(i, 1, 19)
        local px = wrap(fx * w - frame * 2 * unit * speed, x, w - s)
        local py = wrap(fy * h + frame * 7 * unit * speed, y, h - s)
        gfx.setColor(0.55, 0.78, 0.95, c[4])
        gfx.rectangle("fill", math.floor(px) + 1, math.floor(py) + 1, s, s)
        gfx.setColor(c[1], c[2], c[3], c[4])
        gfx.rectangle("fill", math.floor(px), math.floor(py), s, s)
      end
    end
    gfx.setColor(1, 1, 1, 1)
  end) == true
end

-- ------- the backdrop

-- Where the player stands, the way battle_bridge.lua reads it at a battle
-- start: the current map's def (kind / mapType / battleType) and the metatile
-- behaviour under the player (tall grass, sand, water...).
function M.gen3MapContext()
  local ctx = {}
  local Map = Gen3.engine("src.core.game3.map")
  if Map then
    ctx.mapId = rawget(Map, "current")
    if type(Map.currentDef) == "function" then
      local ok, def = pcall(Map.currentDef)
      if ok and type(def) == "table" then ctx.def = def end
    end
  end
  local Collision = Gen3.engine("src.core.game3.collision")
  local Player = Gen3.engine("src.core.game3.player")
  if Collision and Player and type(Collision.behavior) == "function" then
    local bx, by = Player.cellX, Player.cellY
    if Player.moving then bx, by = Player.targetX, Player.targetY end
    local ok, b = pcall(Collision.behavior, bx, by)
    if ok then ctx.behavior = b end
  end
  return ctx
end

-- The cart's battle-background sheet for that spot ("grass", "cave",
-- "building", "gym", "indoor_1"...): terrain from the behaviour and map type,
-- the map's battle scene on top (gyms, the League), then the sheet the cache
-- actually holds for it. nil when the engine cannot say.
function M.gen3TerrainKey(ctx)
  ctx = ctx or M.gen3MapContext()
  local BattleBg = Gen3.engine("src.core.game3.battle.bg")
  if not BattleBg then return nil end
  local def = type(ctx.def) == "table" and ctx.def or {}
  local key = nil
  pcall(function()
    local terrain = BattleBg.resolveFromBehavior(ctx.behavior, def.kind, def.mapType)
    terrain = BattleBg.resolveOverride(terrain, { mapBattleScene = def.battleType })
    key = BattleBg.sheetKey(terrain)
  end)
  if type(key) == "string" and key ~= "" then return key end
  return nil
end

-- The three drop-in buckets (assets/battle/custom/{wild,indoor,gym}.png) for a
-- Gen 3 sheet: gyms and the League rooms are "gym", buildings / interiors /
-- the link room / team bases are "indoor", every outdoor sheet (grass, sand,
-- water, cave, mountain, plain) is "wild" -- the same split Gen 1 draws.
G3.GYM_SHEETS = {
  gym = true, leader = true, champion = true,
  lorelei = true, bruno = true, agatha = true, lance = true,
  sidney = true, phoebe = true, glacia = true, drake = true,
}
G3.INDOOR_SHEETS = {
  building = true, indoor_1 = true, indoor_2 = true, link = true,
  frontier = true, magma = true, aqua = true,
}

function M.arenaKindGen3(key, ctx)
  if G3.GYM_SHEETS[key] then return "gym" end
  if G3.INDOOR_SHEETS[key] then return "indoor" end
  local def = type(ctx) == "table" and ctx.def or nil
  if key == nil and type(def) == "table" then
    -- pret MAP_TYPE_INDOOR (8) / SECRET_BASE (9) with no sheet to go on
    local mt = tonumber(def.mapType)
    if mt == 8 or mt == 9 then return "indoor" end
  end
  return "wild"
end

-- The smallest vertical period of the wallpaper's bottom stripes, so the
-- ground can be continued below the cart's 112 rows without a seam. 0 when
-- the rows do not repeat (a gradient): the last row is then stretched.
function G3.wallPeriod(data)
  local okD, w = pcall(data.getDimensions, data)
  if not okD then return 0 end
  local function same(y1, y2)
    for _, x in ipairs({ 0, math.floor(w / 2), w - 1 }) do
      local r1, g1, b1, a1 = data:getPixel(x, y1)
      local r2, g2, b2, a2 = data:getPixel(x, y2)
      if r1 ~= r2 or g1 ~= g2 or b1 ~= b2 or a1 ~= a2 then return false end
    end
    return true
  end
  local last = G3.FIELD_ROWS - 1
  for p = 1, 16 do
    local ok = true
    for k = 0, 31 do
      local y = last - k
      if y - p < 0 then break end
      if not same(y, y - p) then ok = false; break end
    end
    if ok then return p end
  end
  return 0
end

-- The platform oval out of the cart's enemy-platform layer: every pixel of
-- that layer that is not simply the wallpaper showing through, cropped to its
-- bounds. The layer carries a tile-aligned rectangle of wallpaper around the
-- oval; those pixels are dropped by a flood from the rectangle's edge (not by
-- a colour test alone, which would also punch holes wherever the oval's own
-- paint matches a stripe).
function G3.cutPlatform(plat, wall)
  local pd, wd = G3.readback(plat), G3.readback(wall)
  if not (pd and wd) then return nil end
  local out = nil
  pcall(function()
    local w, h = pd:getDimensions()
    local ww, wh = wd:getDimensions()
    local function opaque(x, y)
      local _, _, _, a = pd:getPixel(x, y)
      return a > 0
    end
    local function wallpaper(x, y)
      if x >= ww or y >= wh then return false end
      local r1, g1, b1 = pd:getPixel(x, y)
      local r2, g2, b2 = wd:getPixel(x, y)
      return math.abs(r1 - r2) < 0.004 and math.abs(g1 - g2) < 0.004
        and math.abs(b1 - b2) < 0.004
    end
    -- flood the see-through wallpaper in from every opaque edge pixel
    local drop, qx, qy, head = {}, {}, {}, 1
    local function push(x, y)
      if x < 0 or y < 0 or x >= w or y >= h then return end
      local k = y * w + x
      if drop[k] ~= nil then return end
      if opaque(x, y) and wallpaper(x, y) then
        drop[k] = true
        qx[#qx + 1], qy[#qy + 1] = x, y
      else
        drop[k] = false
      end
    end
    for y = 0, h - 1 do
      for x = 0, w - 1 do
        if opaque(x, y) then
          local edge = x == 0 or y == 0 or x == w - 1 or y == h - 1
            or not opaque(x - 1, y) or not opaque(x + 1, y)
            or not opaque(x, y - 1) or not opaque(x, y + 1)
          if edge then push(x, y) end
        end
      end
    end
    while head <= #qx do
      local x, y = qx[head], qy[head]
      head = head + 1
      push(x - 1, y); push(x + 1, y); push(x, y - 1); push(x, y + 1)
    end
    local top, bottom, left, right
    for y = 0, h - 1 do
      for x = 0, w - 1 do
        if opaque(x, y) and drop[y * w + x] ~= true then
          if not top then top = y end
          bottom = y
          if not left or x < left then left = x end
          if not right or x > right then right = x end
        end
      end
    end
    if not top then return end
    local cw, ch = right - left + 1, bottom - top + 1
    local cut = love.image.newImageData(cw, ch)
    for y = 0, ch - 1 do
      for x = 0, cw - 1 do
        local sx, sy = left + x, top + y
        if opaque(sx, sy) and drop[sy * w + sx] ~= true then
          cut:setPixel(x, y, pd:getPixel(sx, sy))
        end
      end
    end
    local img = love.graphics.newImage(cut)
    if img.setFilter then img:setFilter("nearest", "nearest") end
    out = { image = img, w = cw, h = ch, feetDy = G3.FOE_FEET_Y - top }
  end)
  return out
end

-- The 640x360 arena for a Gen 3 map: the cart's battle wallpaper at 2x (it is
-- horizontal stripes, so it tiles across without a seam), its ground stripes
-- continued down to the menu band, and the platform oval kept aside for
-- G3.drawPlatform to stand under every monster. Built in the player's own
-- session from the player's own cache; nothing of it is ever saved.
function M.composeGen3Arena(key)
  local gfx = love and love.graphics
  if not (gfx and gfx.newCanvas and gfx.newQuad) then return nil end
  local BattleChrome = Gen3.engine("src.ui.game3.battle_chrome")
  if not BattleChrome then return nil end
  local entry = nil
  pcall(function()
    -- Installs the chrome once when no battle has run yet this session.
    if type(BattleChrome.manifest) == "function" then BattleChrome.manifest() end
    entry = (key and BattleChrome.terrain(key)) or BattleChrome.terrain("grass")
      or BattleChrome.terrain("building")
  end)
  local wall = type(entry) == "table" and (entry.bgImage or entry.image) or nil
  if not wall then return nil end
  local wallData = G3.readback(wall)
  local period = wallData and G3.wallPeriod(wallData) or 0
  local okC, canvas = pcall(gfx.newCanvas, M.WIDTH, M.HEIGHT)
  if not (okC and canvas) then return nil end
  local painted = false
  local ww = 256
  pcall(function() ww = (wall:getDimensions()) end)
  local wh = select(2, wall:getDimensions())
  local rows = math.min(G3.FIELD_ROWS, wh)
  local S = G3.ARENA_SCALE
  gfx.push("all")
  pcall(function()
    gfx.setCanvas(canvas)
    gfx.origin()
    gfx.setScissor()
    gfx.clear(0, 0, 0, 1)
    gfx.setColor(1, 1, 1, 1)
    local span = ww * S
    local x0 = math.floor((M.WIDTH - span) / 2)
    while x0 > 0 do x0 = x0 - span end
    local field = gfx.newQuad(0, 0, ww, rows, ww, wh)
    local strip
    if period > 0 then
      strip = gfx.newQuad(0, rows - period, ww, period, ww, wh)
    else
      strip = gfx.newQuad(0, rows - 1, ww, 1, ww, wh)
    end
    local x = x0
    while x < M.WIDTH do
      gfx.draw(wall, field, x, 0, 0, S, S)
      local y = rows * S
      if period > 0 then
        while y < M.HEIGHT do
          gfx.draw(wall, strip, x, y, 0, S, S)
          y = y + period * S
        end
      else
        gfx.draw(wall, strip, x, y, 0, S, M.HEIGHT - y)
      end
      x = x + span
    end
    painted = true
  end)
  gfx.pop()
  if not painted then return nil end
  pcall(function() canvas:setFilter("nearest", "nearest") end)
  if entry.enemyPlat then
    G3.platform = G3.cutPlatform(entry.enemyPlat, entry.bgImage or wall)
  end
  return canvas
end

-- M.load's Gen 3 arm. The same ladder as Gen 1: a player's drop-in for this
-- kind of place, else the cart's own background, else the authored PNG --
-- and nothing is locked in before the map is known, so a fight entered in the
-- instant before the field loads still upgrades on a later frame.
function M.loadGen3(modFacade)
  modFacade = modFacade or mod
  local ctx = M.gen3MapContext()
  if ctx.mapId == nil and ctx.def == nil then return nil end
  local key = M.gen3TerrainKey(ctx)
  local kind = M.arenaKindGen3(key, ctx)
  local layers = { bg = nil, field = nil }
  local okL, got = pcall(M.customArenaLayers, modFacade, kind)
  if okL and type(got) == "table" then layers = got end
  M.arenaDropIn, M.arenaField = layers.bg ~= nil, layers.field
  local function withField(base)
    if base == nil or layers.field == nil then return base end
    local ok, mixed = pcall(M.compositeArena, base, layers.field)
    if ok and mixed ~= nil then return mixed end
    return base
  end
  if layers.bg ~= nil then
    -- a drop-in paints its own ground; no cart platform under the seats
    G3.platform = nil
    return lockArena(withField(layers.bg))
  end
  local rom = M.composeGen3Arena(key)
  if rom then return lockArena(withField(rom)) end
  G3.platform = nil
  local path = (kind == "indoor") and Config.BATTLEFIELD_ARENA_INDOOR
    or Config.BATTLEFIELD_ARENA
  local img = loadArenaImage(modFacade, path)
  if img then return lockArena(withField(img)) end
  if layers.field ~= nil then return lockArena(layers.field) end
  if type(path) == "string" and path ~= ""
      and modFacade and modFacade.log and modFacade.log.warn then
    modFacade.log:warn("could not build the Gen 3 battlefield arena for %s; "
      .. "the theatre paints the two-platform stand-in -- re-import the ROM "
      .. "cache (battle backgrounds) or reinstall the mod so %s is present",
      tostring(key or "this map"), tostring(path))
  end
  return nil
end

-- The platform the composed arena cut out, { image, w, h, feetDy }, or nil
-- (no Gen 3 arena yet, or a drop-in that paints its own ground). Read-only;
-- the shot drivers and the suite assert on it.
function M.gen3Platform()
  return G3.platform
end

-- The cart's platform under one seated monster, at the seat (a lunge or a
-- faint moves the monster, not the ground). False when this arena has none.
function G3.drawPlatform(gfx, mon)
  local plat = not M.terrainUp and G3.platform
  if not (plat and plat.image and mon and mon.side) then return false end
  local feet = math.floor(num(mon.y, 0) + M.MON_DRAW3_FEET)
  return pcall(function()
    gfx.setColor(1, 1, 1, 1)
    gfx.draw(plat.image, math.floor(num(mon.x, 0) - plat.w / 2),
      feet - plat.feetDy)
  end) == true
end
M.MON_DRAW3_FEET = 64 - math.ceil(64 * M.MON_TOP_REACH)

-- ------- the humans

-- A walker's sheet on this cart and the frame it faces the field with:
-- (sprite record, frame index, flip). `h.spriteId` is an OBJ_EVENT_GFX_* name
-- (a player's presence look or Gen.trainerWalkSpriteId's pick for an NPC), a
-- number, or nil; a peer's version / gender map it through the cart's own link
-- rule (Gen3.viewerGfxFor, contract C3).
--
-- Only a peer's look is fenced.  A human described by a peer (it carries the
-- peer's `version` / `gender`) goes through Gen3.viewerGfxFor alone, which
-- draws curated looks and maps anything else to the link rule -- a wire name
-- never picks a raw cart graphic.  A local human (an NPC trainer's walker, our
-- own look) is this cart's own data, so its name is drawn as itself first;
-- viewerGfxFor would otherwise turn every NPC class outside the look table
-- into the player's figure.
function G3.walker(h)
  local Ow = Gen3.engine("src.core.game3.ow_sprites")
  if not Ow then return nil end
  local sprite = h.spriteId
  local gid = tonumber(sprite)
  local peer = h.version ~= nil or h.gender ~= nil
  if not gid and not peer and type(sprite) == "string" then
    gid = Gen3.gfxId(sprite)
  end
  if not gid then
    local ok, id = pcall(Gen3.viewerGfxFor, sprite, h.version, h.gender)
    gid = ok and tonumber(id) or nil
  end
  if not gid then return nil end
  local okS, spr = pcall(Ow.getDraw or Ow.get, gid)
  if not (okS and type(spr) == "table" and spr.image and spr.quads) then return nil end
  local frame, flip = 0, false
  if type(Ow.pose) == "function" then
    local okP, f, fl = pcall(Ow.pose, spr, h.facing or "right", 0, false)
    if okP then frame, flip = f or 0, fl and true or false end
  end
  return spr, frame, flip
end
M.walker3 = G3.walker

-- One human on a Gen 3 field, feet on the row y: an NPC trainer as the cart's
-- own front pic (facing the camera, the way every Gen 3 battle shows one), a
-- player as their overworld walker at 2x, turned to face the field.
function G3.drawHuman(h)
  local gfx = g()
  if not (gfx and h) then return end
  local x, y = num(h.x, 0), num(h.y, 0)
  if h.trainerPic ~= nil then
    -- a TRAINER_PIC_* id, or the pic itself when the screen already has it
    local img = h.trainerPic
    if type(img) == "number" or type(img) == "string" then
      img = M.gen3TrainerPic(img)
    elseif not (type(img) == "userdata" or (type(img) == "table" and img.getDimensions)) then
      img = nil
    end
    if img then
      local ok = pcall(function()
        local iw, ih = img:getDimensions()
        gfx.setColor(1, 1, 1, 1)
        gfx.draw(img, math.floor(x - iw / 2),
          math.floor(y - ih + M.picFloorPad(img)))
      end)
      if ok then return end
    end
  end
  local spr, frame, flip = G3.walker(h)
  local quad = spr and spr.quads[frame]
  if spr and quad then
    local s = M.HUMAN_SCALE
    local w = num(spr.width, 16) * s
    local hh = num(spr.height, 32) * s
    local dx = math.floor(x - w / 2)
    local dy = math.floor(y - hh)
    local ok = pcall(function()
      gfx.setColor(1, 1, 1, 1)
      if flip then
        gfx.draw(spr.image, quad, dx + w, dy, 0, -s, s)
      else
        gfx.draw(spr.image, quad, dx, dy, 0, s, s)
      end
    end)
    if ok then return end
  end
  -- Placeholder silhouette when neither a pic nor a walker resolves.
  pcall(function()
    local w, hh = G3.humanBox()
    gfx.setColor(0.15, 0.15, 0.2, 0.85)
    gfx.rectangle("fill", x - w / 2, y - hh, w, hh, 2, 2)
    gfx.setColor(1, 1, 1, 1)
  end)
end

-- `game` is threaded in from `M.draw` for the Gen 2 rung alone: everything
-- else here is generation-free, and a caller with no game simply gets the
-- Gen 1 ladder (which is also what a headless test that hands over neither
-- love nor a dataset gets).
local function resolveHumanSheet(spriteId, eng, game, isGen2)
  if type(spriteId) ~= "string" or spriteId == "" then return nil end

  -- **Cache first.** Only the daytime is needed for the key, and on Gold it is
  -- part of it because the same trainer is a different set of pixels at dusk.
  -- Everything else -- the sprite record, the palette table -- is resolved on a
  -- MISS only: this runs per human per frame from `drawHuman`, and doing the
  -- palette work up front allocated a colour table per human per frame purely
  -- to compute a key.
  local daytime = isGen2 and gen2Daytime() or nil
  local key = humanCacheKey(spriteId, daytime)
  local hit = humanCache[key]
  if hit ~= nil then return hit or nil end

  local record = nil
  pcall(function()
    if eng and eng.sprites and type(eng.sprites[spriteId]) == "table" then
      record = eng.sprites[spriteId]
    elseif mod and mod.content and mod.content.sprites and mod.content.sprites.get then
      record = mod.content.sprites:get(spriteId)
    end
  end)
  local gen2Colors = nil
  if isGen2 and type(record) == "table" then
    gen2Colors = gen2SheetColors(record, game, daytime)
  end

  local entry = false
  pcall(function()
    if type(record) ~= "table" then return end

    local img = nil
    local SpriteRenderer = eng and eng.SpriteRenderer
    if not SpriteRenderer then
      local ok, SR = pcall(require, "src.render.SpriteRenderer")
      if ok then SpriteRenderer = SR end
    end
    if SpriteRenderer and SpriteRenderer.new then
      local renderer = SpriteRenderer.new(record, spriteId)
      if renderer.resolveImage then
        img = renderer:resolveImage()
      else
        img = renderer.image
      end
    end
    if not img and type(record.image) == "string" and love and love.graphics then
      local ok, loaded = pcall(love.graphics.newImage, record.image)
      if ok then img = loaded end
    end
    if not img then return end
    local colored = bakeSheetColor(record, spriteId, gen2Colors)
    if colored then img = colored end

    local fw = tonumber(record.frameWidth) or M.HUMAN_SRC
    local fh = tonumber(record.frameHeight) or M.HUMAN_SRC
    local frames = tonumber(record.frames) or 6
    local quads = {}
    if love and love.graphics and love.graphics.newQuad then
      local iw, ih = img:getDimensions()
      for f = 0, frames - 1 do
        quads[f] = love.graphics.newQuad(0, f * fh, fw, fh, iw, ih)
      end
    end
    entry = { image = img, quads = quads, fw = fw, fh = fh }
  end)

  humanCache[key] = entry
  return entry or nil
end

local function drawHuman(h, frame, eng, game, isGen2)
  local gfx = g()
  if not gfx then return end
  local sheet = resolveHumanSheet(h.spriteId, eng, game, isGen2)
  local scale = M.HUMAN_SCALE
  local ox = math.floor(M.HUMAN_DRAW / 2)
  local oy = M.HUMAN_DRAW
  local x, y = h.x, h.y

  if sheet and sheet.image then
    local facing = h.facing or "right"
    -- Stand-left is frame 2; right is the same frame flipped.
    local frameIdx = 2
    local flip = (facing == "right")
    local quad = sheet.quads and sheet.quads[frameIdx]
    local ok = pcall(function()
      gfx.setColor(1, 1, 1, 1)
      if quad then
        local sx = flip and -scale or scale
        local dx = flip and x + ox or x - ox
        gfx.draw(sheet.image, quad, dx, y - oy, 0, sx, scale)
      else
        gfx.draw(sheet.image, x - ox, y - oy, 0, scale, scale)
      end
    end)
    if ok then return end
  end

  -- Placeholder silhouette when the walk sheet is missing.
  pcall(function()
    gfx.setColor(0.15, 0.15, 0.2, 0.85)
    gfx.rectangle("fill", x - ox, y - oy, M.HUMAN_DRAW, M.HUMAN_DRAW, 2, 2)
    gfx.setColor(1, 1, 1, 1)
  end)
end

local function drawDrawableIcon(gfx, icon, x, y, dest)
  local iw, ih = M.ICON_SRC, M.ICON_SRC
  if icon.getDimensions then
    iw, ih = icon:getDimensions()
  end
  -- Uniform scale — never stretch non-square sheets into a square.
  local sc = math.min(dest / math.max(iw, 1), dest / math.max(ih, 1))
  local dw, dh = iw * sc, ih * sc
  gfx.draw(icon, x - dw / 2, y - dh / 2, 0, sc, sc)
end

-- Party-menu icon sheets are often 16×32 (two frames). Crop frame 0.
local function iconFrameQuad(img)
  if not (img and img.getDimensions and love and love.graphics and love.graphics.newQuad) then
    return nil
  end
  local hit = quadCache[img]
  if hit ~= nil then return hit or nil end
  local iw, ih = img:getDimensions()
  local quad = nil
  if ih > 16 and iw >= 16 then
    local ok, q = pcall(love.graphics.newQuad, 0, 0, 16, 16, iw, ih)
    if ok then quad = q end
  end
  quadCache[img] = quad or false
  return quad
end

local function resolveDrawable(sprite)
  if sprite == nil then return nil, nil end
  if type(sprite) == "userdata" or (type(sprite) == "table" and sprite.typeOf) then
    return sprite, nil
  end
  if type(sprite) == "string" and love and love.graphics and love.graphics.newImage then
    local hit = iconCache[sprite]
    if hit == nil then
      local ok, img = pcall(love.graphics.newImage, sprite)
      hit = (ok and img) and img or false
      if hit and hit.setFilter then
        pcall(function() hit:setFilter("nearest", "nearest") end)
      end
      iconCache[sprite] = hit
    end
    return hit or nil, nil
  end
  return nil, nil
end

local function drawMonShadow(gfx, x, y, w, alpha)
  alpha = alpha == nil and 1 or clamp(num(alpha, 1), 0, 1)
  pcall(function()
    local rw = math.max(14, w * 0.42)
    local rh = math.max(5, w * 0.14)
    if M.terrainUp then
      -- Soft at the edge, as every other shadow on that ground is.
      for i = 0, 5 do
        gfx.setColor(0.02, 0.03, 0.08, 0.10 * alpha)
        gfx.ellipse("fill", x, y + 2, rw * (1.22 - i * 0.12), rh * (1.35 - i * 0.14))
      end
      gfx.setColor(1, 1, 1, 1)
      return
    end
    gfx.setColor(0, 0, 0, 0.35 * alpha)
    gfx.ellipse("fill", x, y + 2, rw, rh)
    gfx.setColor(1, 1, 1, 1)
  end)
end

-- fx: an M.fxSeat record, or nil for the neutral draw. g3: this is a Gen 3
-- field (whole-pixel pics stood on their own feet, the cart's platform under
-- the seat, 32x32 animated icons) -- false / nil is the Gen 1 / Gen 2 draw,
-- untouched.
local function drawMonIcon(mon, frame, fx, g3)
  local gfx = g()
  if not gfx then return end
  -- The cart's platform belongs to the seat, so it is there whether or not
  -- the monster is: under a ball rocking on it, under a faint's fade.
  -- (`M.outlining`: drawn again for its outline alone, so neither that nor a
  -- shadow.)
  local platformed = M.outlining or (g3 and G3.drawPlatform(gfx, mon)) or false
  fx = type(fx) == "table" and fx or NO_FX
  -- Inside a ball: not even the shadow, or the seat reads as still occupied.
  if fx.hidden then return end
  local alpha = clamp(num(fx.alpha, 1), 0, 1)
  if alpha <= 0 then return end
  local bob = iconBob(frame, mon.acting)
  local x = mon.x + num(fx.dx, 0)
  local y = mon.y + bob + num(fx.dy, 0)
  local box = mon.drawW or M.MON_DRAW
  -- Where the shadow lies: a little under the feet, and on the 3D ground (which
  -- the feet are seen to touch) right at them.
  local under = M.terrainUp and 0.17 or 0.28

  -- Prefer battle FRONT art; bag icons are a last resort (and must be cropped).
  local img = resolveDrawable(mon.front)
  local fromIcon = false
  local icon3Quad = nil
  -- Gen 3: a Substitute is up, so the cart's doll stands in the seat (the
  -- monster is behind it and not drawn), or the plush stand-in when this
  -- cache has no doll.
  local doll = g3 and mon.substitute and true or false
  if doll then
    img = M.gen3SubstituteDoll(false)
    if not img then
      if not platformed then drawMonShadow(gfx, x, y + box * under, box, alpha) end
      M.drawDollStandIn(gfx, x, mon.y + M.MON_DRAW3_FEET, 40, alpha, mon.facing == "right")
      return
    end
  end
  if not img then
    if g3 then
      img, icon3Quad = M.gen3IconFrame(mon.icon, M.gen3IconBob(frame))
    else
      img = resolveDrawable(mon.icon)
    end
    fromIcon = img ~= nil
  end

  -- The platform is the ground contact on a cart arena; a shadow on top of it
  -- would be a second one.
  if not platformed then
    drawMonShadow(gfx, x, y + box * under, box, alpha)
  end

  local drawn = false
  if img then
    pcall(function()
      if img.setFilter then pcall(function() img:setFilter("nearest", "nearest") end) end
      local iw, ih = img:getDimensions()
      local quad = nil
      if fromIcon then
        if g3 then quad = icon3Quad else quad = iconFrameQuad(img) end
      end
      local p = M.monDrawParams(mon, iw, ih, {
        x = x, y = y, iconFrame = quad ~= nil, scale = fx.scale,
        integer = g3 or nil, iconSize = (g3 and quad ~= nil) and 32 or nil,
      })
      if g3 and not fromIcon then
        -- Stand the art on the box floor, as the cart's pic offset does, then
        -- lift a floater by the cart's own elevation for it (a doll sits on
        -- the ground whatever it stands in for).
        p.y = p.y + M.picFloorPad(img) * p.sy
        local elev = doll and 0 or num(mon.elevation, 0)
        if elev > 0 then p.y = p.y - elev * p.sy end
      end
      -- A spawn at t == 0 has nothing to draw yet; the shadow already marks
      -- the seat, so do not fall through to the placeholder box.
      if p.scale <= 0 then drawn = true; return end
      local function blit()
        if quad then
          gfx.draw(img, quad, p.x, p.y, 0, p.sx, p.sy)
        else
          gfx.draw(img, p.x, p.y, 0, p.sx, p.sy)
        end
      end
      gfx.setColor(1, 1, 1, alpha)
      blit()
      -- White pulse on a defender: one additive re-blit of the same geometry
      -- (no shader — this canvas has none of its own). The re-blit gets its
      -- own pcall so the restore below always runs: a throw here unwinds past
      -- the enclosing pcall and would leave the whole screen in "add".
      local flash = clamp(num(fx.flash, 0), 0, 1)
      if flash > 0 and gfx.setBlendMode then
        local mode, alphaMode
        if gfx.getBlendMode then mode, alphaMode = gfx.getBlendMode() end
        gfx.setBlendMode("add")
        local f = flash * alpha
        gfx.setColor(f, f, f, 1)
        pcall(blit)
        pcall(gfx.setBlendMode, mode or "alpha", alphaMode)
        pcall(gfx.setColor, 1, 1, 1, alpha)
      end
      gfx.setColor(1, 1, 1, 1)
      drawn = true
    end)
  end
  if drawn then return end

  pcall(function()
    gfx.setColor(0.95, 0.85, 0.2, 0.9 * alpha)
    gfx.rectangle("fill", x - box / 2, y - box / 2, box, box, 2, 2)
    gfx.setColor(0.2, 0.15, 0.05, alpha)
    gfx.rectangle("line", x - box / 2, y - box / 2, box, box, 2, 2)
    gfx.setColor(1, 1, 1, 1)
  end)
end

local function drawArrow(arrow)
  local gfx = g()
  if not (gfx and arrow) then return end
  pcall(function()
    local x, y = arrow.x, arrow.tipY or arrow.y
    gfx.setColor(1, 0.2, 0.15, 1)
    gfx.polygon("fill",
      x, y + 10,
      x - 6, y,
      x + 6, y)
    gfx.setColor(1, 1, 1, 1)
  end)
end

-- Target card: the plate language in a portrait box — name + Lv pill, the
-- front pic centred under them, status chip and HP bar on the floor.
local function drawCard(card, eng)
  local gfx = g()
  if not (gfx and card) then return end
  local model = card.model or M.cardModel(card.mon)
  pcall(function()
    local x, y, w, h = card.x, card.y, card.w, card.h
    panel(gfx, x, y, w, h)

    local pad = 7
    -- card.sprite is Gen 3's 64 (layout sets it); nil is Gen 1 / Gen 2's 48.
    local g3card = card.sprite ~= nil
    local sp = card.sprite or M.CARD_SPRITE
    local spriteY = y + 20
    local sprite = model.front
    if sprite then
      pcall(function()
        gfx.setColor(1, 1, 1, 1)
        local iw, ih = sp, sp
        if sprite.getDimensions then iw, ih = sprite:getDimensions() end
        local sc = math.min(sp / math.max(iw, 1), sp / math.max(ih, 1))
        if g3card then
          -- Whole pixels, standing on the box floor like the field pic.
          sc = math.max(1, math.floor(sc + 0.5))
          gfx.draw(sprite, math.floor(x + (w - iw * sc) / 2),
            math.floor(spriteY + sp - ih * sc + M.picFloorPad(sprite) * sc), 0, sc, sc)
          return
        end
        gfx.draw(sprite, x + (w - iw * sc) / 2, spriteY + (sp - ih * sc) / 2,
          0, sc, sc)
      end)
    else
      gfx.setColor(1, 1, 1, 0.08)
      gfx.rectangle("fill", x + (w - sp) / 2, spriteY, sp, sp, 3, 3)
    end

    -- Display clock, not truth hp (see the seat HP contract on M.cardModel):
    -- the card and the plates must show the same bar mid-drain.
    local shown = num(model.shownHp, model.hp)
    local frac = 0
    if model.maxHp > 0 then frac = clamp(shown / model.maxHp, 0, 1) end
    local barY = y + h - pad - 7
    drawBar(gfx, x + pad, barY, w - pad * 2, 7, frac)

    withFont(gfx, M.FONT_MICRO, function(micro)
      local pillW = pillWidth(micro, model.level)
      drawLevelPill(gfx, micro, model.level, x + w - pad - pillW, y + 5, 13)
      local chipX = x + pad
      if model.status then
        chipX = chipX + drawStatusChip(gfx, micro, model.status, chipX, barY - 15, 12) + 2
      end
      if model.confused then
        drawStatusChip(gfx, micro, "CNF", chipX, barY - 15, 12)
      end
      withFont(gfx, M.FONT_PRIMARY, function(primary)
        setColor(gfx, TEXT_ON)
        local name = fitLine(primary, model.name, w - pad * 2 - pillW - 4)
        gfx.print(name, x + pad, y + 4)
      end)
    end)
    gfx.setColor(1, 1, 1, 1)
  end)
end

-- Persistent seat plate: name + Lv pill, status chip and (ally only) exact
-- hp/maxHp, over a thresholded bar, with the EXP strip flush beneath it. Both
-- bars read display clocks, so a caller that drains `shownHp` or fills
-- `expFrac` animates here for free.
--
-- The strip is drawn only when the model carries a numeric expFrac. That is
-- not a fallback, it is the contract: exp is a coop-only concept, and a
-- mediated plate showing an empty blue trough would promise a bar that never
-- moves. Nothing else on the plate moves for it -- the HP bar keeps the y it
-- has always had, and the strip is fitted into the inset below it -- so a
-- plate with exp and a plate without are the same picture plus a strip.
local function drawPlate(plate)
  local gfx = g()
  if not (gfx and plate) then return end
  local model = plate.model or M.plateModel(plate.mon)
  pcall(function()
    local x, y, w, h = plate.x, plate.y, plate.w, plate.h
    panel(gfx, x, y, w, h)

    local pad = M.PLATE_INSET
    local innerW = w - pad * 2
    local barY = y + h - pad - M.PLATE_HP_H
    drawBar(gfx, x + pad, barY, innerW, M.PLATE_HP_H, num(model.frac, 0))
    if model.expFrac ~= nil then
      -- Into the bottom inset, pulled in at both ends so the strip reads as
      -- subordinate to the HP bar rather than as its equal (PLATE_EXP_XINSET).
      local ex = M.PLATE_EXP_XINSET
      drawBar(gfx, x + pad + ex, barY + M.PLATE_HP_H + M.PLATE_EXP_GAP,
        innerW - ex * 2, M.PLATE_EXP_H, num(model.expFrac, 0), EXP_BLUE)
    end

    withFont(gfx, M.FONT_MICRO, function(micro)
      -- The pill follows the display clock, so a mid-fill bump shows before
      -- the "grew to level N!" page (see the seat HP contract).
      local level = model.shownLevel or model.level
      local pillW = pillWidth(micro, level)
      drawLevelPill(gfx, micro, level, x + w - pad - pillW, y + 4, 13)
      -- Status / exact-HP sit just above the HP bar (barY - 14). At PLATE_H=48
      -- that is y+20, the old fixed offset; at PLATE_H_3=44 it tracks the bar
      -- so a shorter plate does not drop the chip onto the trough.
      local statusY = barY - 14
      local chipRight = x + w - pad
      local chipX = x + pad
      if model.status then
        chipX = chipX + drawStatusChip(gfx, micro, model.status, chipX, statusY, 12) + 2
      end
      if model.confused then
        chipX = chipX + drawStatusChip(gfx, micro, "CNF", chipX, statusY, 12) + 2
      end
      local figuresW = 0
      if plate.numbers then
        -- Exact figures on your own side only, per series convention.
        withFont(gfx, M.FONT_SECONDARY, function(secondary)
          local hpText = ("%d/%d"):format(model.shownHp, model.maxHp)
          figuresW = widthWith(secondary, hpText)
          setColor(gfx, TEXT_MUTED)
          gfx.print(hpText, chipRight - figuresW, statusY - 1)
        end)
      end
      if model.owner then
        -- Whose monster (M.PLATE_OWNER_CHARS): in whatever the chips and the
        -- figures leave of the status row, or not at all.
        local room = chipRight - chipX - (figuresW > 0 and figuresW + 4 or 0)
        if room >= M.PLATE_OWNER_MIN_W then
          local tag = fitLine(micro, model.owner, room)
          setColor(gfx, TEXT_MUTED)
          local tagX = plate.numbers and chipX or (chipRight - widthWith(micro, tag))
          gfx.print(tag, tagX, statusY)
        end
      end
      withFont(gfx, M.FONT_PRIMARY, function(primary)
        setColor(gfx, TEXT_ON)
        local name = fitLine(primary, model.name, w - pad * 2 - pillW - 4)
        gfx.print(name, x + pad, y + 3)
      end)
    end)
    gfx.setColor(1, 1, 1, 1)
  end)
end

-- ------- the roster chip
--
-- ORIGINAL vector art, the same rule the throw ball follows: two hemispheres, a
-- band and a button, built from primitives. Nothing here is derived from ROM
-- pixels and nothing may ever be. This is a second, much smaller ball rather
-- than a call into `drawPokeball` because at r=4 that one's shade crescent,
-- specular highlight and seam line are all sub-pixel -- they cost six draws a
-- ball, six balls a chip, four chips a frame, and land as noise. What survives
-- at this size is the silhouette and the cap colour, so that is what is drawn.
--
-- The cap is what carries the state; the shell never changes shape. A player
-- reads the row by colour, and a shape that also changed would make an empty
-- slot and a fainted one look like different *kinds* of thing rather than
-- different amounts of the same one.
local ROSTER_CAP_OK = { 0.86, 0.22, 0.20 }
local ROSTER_CAP_STATUS = { 0.93, 0.75, 0.22 }
-- Spent: the colour is gone out of it, and it sits at reduced alpha so a beaten
-- row reads as emptier at a glance than a healthy one, before any single ball
-- is looked at.
local ROSTER_CAP_KO = { 0.34, 0.35, 0.40 }
local ROSTER_KO_ALPHA = 0.55
local ROSTER_SHELL = { 0.95, 0.95, 0.96 }
local ROSTER_BAND = { 0.10, 0.10, 0.13 }
-- An unfilled slot is a ring and nothing else. Not a grey ball: a grey ball is
-- a monster that is down, and those two must never be confusable -- one is a
-- player who has been beaten five times and one is a player who brought one.
local ROSTER_EMPTY = { 1, 1, 1, 0.20 }

local function drawRosterBall(gfx, x, y, r, state)
  if state == M.ROSTER_NONE or state == nil then
    local lw = gfx.getLineWidth and gfx.getLineWidth() or 1
    if gfx.setLineWidth then pcall(gfx.setLineWidth, 1) end
    gfx.setColor(ROSTER_EMPTY[1], ROSTER_EMPTY[2], ROSTER_EMPTY[3], ROSTER_EMPTY[4])
    gfx.circle("line", x, y, r)
    if gfx.setLineWidth then pcall(gfx.setLineWidth, lw) end
    return
  end
  local ko = state == M.ROSTER_KO
  local alpha = ko and ROSTER_KO_ALPHA or 1
  local cap = ROSTER_CAP_OK
  if state == M.ROSTER_STATUS then cap = ROSTER_CAP_STATUS
  elseif ko then cap = ROSTER_CAP_KO end
  -- Lower hemisphere is the whole disc; the cap covers the top half.
  gfx.setColor(ROSTER_SHELL[1], ROSTER_SHELL[2], ROSTER_SHELL[3], alpha)
  gfx.circle("fill", x, y, r)
  gfx.setColor(cap[1], cap[2], cap[3], alpha)
  gfx.arc("fill", "pie", x, y, r, math.pi, math.pi * 2)
  -- Band and button in one dark tone: at r=4 a bordered button is a smudge, so
  -- the button is the band's own colour with a white face and no ring.
  gfx.setColor(ROSTER_BAND[1], ROSTER_BAND[2], ROSTER_BAND[3], alpha)
  gfx.rectangle("fill", x - r, y - 1, r * 2, 2)
  gfx.circle("fill", x, y, r * 0.40)
  gfx.setColor(ROSTER_SHELL[1], ROSTER_SHELL[2], ROSTER_SHELL[3], alpha)
  gfx.circle("fill", x, y, r * 0.20)
  gfx.setColor(1, 1, 1, 1)
end

local function drawRoster(chip)
  local gfx = g()
  if not (gfx and chip) then return end
  local model = chip.model or M.rosterModel(chip.human)
  if not model then return end
  pcall(function()
    local x, y, w, h = chip.x, chip.y, chip.w, chip.h
    panel(gfx, x, y, w, h)
    withFont(gfx, M.FONT_MICRO, function(micro)
      setColor(gfx, TEXT_MUTED)
      local name = fitLine(micro, model.name, M.ROSTER_NAME_W)
      gfx.print(name, x + M.ROSTER_PAD,
        y + math.floor((h - heightWith(micro)) / 2))
    end)
    local bx = x + M.ROSTER_PAD + M.ROSTER_NAME_W + M.ROSTER_GAP
      + math.floor(M.ROSTER_BALL_PITCH / 2)
    local by = y + math.floor(h / 2)
    for i = 1, M.ROSTER_SLOTS do
      drawRosterBall(gfx, bx + (i - 1) * M.ROSTER_BALL_PITCH, by,
        M.ROSTER_BALL_R, model.balls[i])
    end
    gfx.setColor(1, 1, 1, 1)
  end)
end

-- Trainer callout: a rounded near-white card with a tail toward the speaker.
-- Two lines at most — the acting mon, then the move emphasised under it.
-- Pure in t: scale-in, float and fade all read from the caller's clock (t
-- counts down from 1, so the callout settles in and drifts up as it expires).
local BUBBLE_MAX_W = 180
local BUBBLE_MAX_CHARS = 24
local BUBBLE_TAIL = 7

-- The two strings a callout prints, already truncated to the box: the small
-- top line and the emphasised line under it (nil when there is no move).
-- Pure and love-free, so the format is assertable headless.
--
--   { name = "Pikachu", moveName = "Thunderbolt" } -> "PIKACHU!", "THUNDERBOLT!"
--   { text = "ANN used", moveName = "TACKLE" }     -> "ANN used", "TACKLE!"
--
-- `name` is the R3 format and replaces the text line; without it the caller's
-- own text line prints as-is, which is what keeps legacy emitters working.
-- Shouting is applied before truncation so a clipped line does not end up with
-- its "!" chopped off — the truncated form keeps the "." marker instead.
function M.bubbleLines(b)
  b = type(b) == "table" and b or {}
  local line
  if type(b.name) == "string" and b.name ~= "" then
    line = truncate(shout(b.name), BUBBLE_MAX_CHARS)
  else
    -- One line only: callers write battle text with newlines in it, and a
    -- second line inside the plain text would print straight through the box.
    line = truncate((tostring(b.text or ""):gsub("%s+", " ")), BUBBLE_MAX_CHARS)
  end
  local move = nil
  if type(b.moveName) == "string" and b.moveName ~= "" then
    move = truncate(shout(b.moveName), BUBBLE_MAX_CHARS)
    if move == "" then move = nil end
  end
  return line, move
end

local function drawBubble(b)
  local gfx = g()
  if not gfx then return end
  local t = clamp(num(b.t, 1), 0, 1)
  if t <= 0 then return end
  local line, move = M.bubbleLines(b)
  if line == "" and not move then return end

  local scale = 0.55 + 0.45 * math.min(1, t * 1.6)
  local alpha = math.min(1, t * 3)
  local ax, ay = b.x, b.y + (1 - t) * -6

  -- The scale-in is a transform around the tail tip, so the callout grows out
  -- of the speaker's head. Pushed outside the body's pcall: a throw inside
  -- must never leave the transform on the stack for the next layer.
  local pushed = false
  if scale < 0.999 and gfx.push and gfx.translate and gfx.scale then
    pushed = pcall(gfx.push)
    if pushed then
      pcall(gfx.translate, ax, ay)
      pcall(gfx.scale, scale, scale)
      pcall(gfx.translate, -ax, -ay)
    end
  end

  pcall(function()
    withFont(gfx, M.FONT_SECONDARY, function(small)
      local moveFont = uiFont(M.FONT_PRIMARY)
      local w1 = line ~= "" and widthWith(small, line) or 0
      local w2 = move and widthWith(moveFont or small, move) or 0
      local h1 = line ~= "" and heightWith(small) or 0
      local h2 = move and heightWith(moveFont or small) or 0
      local bw = clamp(math.max(w1, w2) + 16, 34, BUBBLE_MAX_W)
      local bh = h1 + h2 + 10
      -- The body is clamped to the canvas while the tail stays on the
      -- speaker: edge seats (the humans sit ~36px from the border) would
      -- otherwise hang half the callout off-screen.
      local x = clamp(ax - bw / 2, 4, M.WIDTH - bw - 4)
      local y = math.max(4, ay - BUBBLE_TAIL - bh)

      gfx.setColor(0, 0, 0, 0.3 * alpha)
      gfx.rectangle("fill", x + 1, y + 2, bw, bh, PANEL_R, PANEL_R)
      gfx.setColor(0.97, 0.97, 0.98, 0.96 * alpha)
      gfx.rectangle("fill", x, y, bw, bh, PANEL_R, PANEL_R)
      gfx.polygon("fill",
        ax - 5, y + bh - 1,
        ax + 5, y + bh - 1,
        ax, y + bh + BUBBLE_TAIL)
      gfx.setColor(0.09, 0.10, 0.14, 0.85 * alpha)
      gfx.rectangle("line", x + 0.5, y + 0.5, bw - 1, bh - 1, PANEL_R, PANEL_R)

      local ty = y + 5
      if line ~= "" then
        gfx.setColor(0.20, 0.22, 0.28, alpha)
        gfx.print(fitLine(small, line, bw - 12), x + 6, ty)
        ty = ty + h1
      end
      if move then
        if moveFont and gfx.setFont then pcall(gfx.setFont, moveFont) end
        gfx.setColor(0.06, 0.07, 0.11, alpha)
        gfx.print(fitLine(moveFont or small, move, bw - 12), x + 6, ty)
      end
    end)
    gfx.setColor(1, 1, 1, 1)
  end)
  if pushed and gfx.pop then pcall(gfx.pop) end
end

-- ------- ball flow
--
-- ORIGINAL vector art: two hemispheres, an equator band and a button, built
-- from primitives. Nothing here is derived from ROM pixels, and nothing may
-- ever be. `angle` spins / rocks the ball; the band and button are painted on
-- the shell, so they ride it. The rim shade and the specular highlight are
-- light falling on the ball, not paint -- they stay put in world space while
-- the shell spins underneath. Every knob below is a named local so a frame
-- pulled from a live run can be tuned without hunting through the body.
local BALL_SHADE_DY = 0.12    -- lower-rim shade offset, fraction of r (down)
local BALL_SHADE_COLOR = { 0.62, 0.63, 0.67 } -- shade tone (cool grey, not black)
local BALL_HL_DX = -0.32      -- highlight offset, fraction of r (world-left)
local BALL_HL_DY = -0.32      -- highlight offset, fraction of r (world-up)
local BALL_HL_R = 0.30        -- highlight radius, fraction of r
local BALL_HL_ALPHA = 0.5     -- highlight opacity multiplier
local BALL_BAND_HALF = 0.22   -- equator band half-height, fraction of r
local BALL_BAND_LINE_ALPHA = 0.35 -- lighter seam line on the band, opacity mult
local BALL_BUTTON_R = 0.34       -- button outer (dark border) radius, fraction of r
local BALL_BUTTON_INNER_R = 0.20 -- button white face radius, fraction of r
local BALL_BUTTON_DOT_R = 0.09   -- tiny center dot radius, fraction of r
local BALL_OUTLINE_COLOR = { 0.06, 0.06, 0.08 } -- outline, a touch darker than before
local function drawPokeball(gfx, x, y, r, angle, alpha)
  alpha = clamp(num(alpha, 1), 0, 1)
  angle = num(angle, 0)
  local ca, sa = math.cos(angle), math.sin(angle)
  local function point(lx, ly)
    return x + lx * ca - ly * sa, y + lx * sa + ly * ca
  end
  -- Saved/restored around the seam line below, same idiom as drawPoof: a
  -- throw mid-body must never leave line width at 1 for whatever draws next.
  local lw = gfx.getLineWidth and gfx.getLineWidth() or 1

  -- No contact shadow here: the ball spends most of a throw in the air, and a
  -- shadow riding along under it kills the height the arc is drawing.
  -- Lower-rim shade first, offset down and covered by the white disc except
  -- for a thin crescent at the bottom -- cheap volume cue via two circles,
  -- no clipping required. World-space: it does not take `angle`.
  gfx.setColor(BALL_SHADE_COLOR[1], BALL_SHADE_COLOR[2], BALL_SHADE_COLOR[3], alpha)
  gfx.circle("fill", x, y + r * BALL_SHADE_DY, r)
  -- Lower (white) hemisphere is the whole disc; the red cap covers the top.
  gfx.setColor(0.95, 0.95, 0.96, alpha)
  gfx.circle("fill", x, y, r)
  gfx.setColor(0.86, 0.22, 0.20, alpha)
  gfx.arc("fill", "pie", x, y, r, math.pi + angle, math.pi * 2 + angle)
  -- Equator band: a rotated strip, not a line, so it keeps its width spinning.
  local bx1, by1 = point(-r, -r * BALL_BAND_HALF)
  local bx2, by2 = point(r, -r * BALL_BAND_HALF)
  local bx3, by3 = point(r, r * BALL_BAND_HALF)
  local bx4, by4 = point(-r, r * BALL_BAND_HALF)
  gfx.setColor(0.10, 0.10, 0.13, alpha)
  gfx.polygon("fill", bx1, by1, bx2, by2, bx3, by3, bx4, by4)
  -- A 1px lighter seam down the middle of the band, riding the same spin, so
  -- the band reads as a raised part catching light rather than a flat block.
  if gfx.setLineWidth then pcall(gfx.setLineWidth, 1) end
  gfx.setColor(0.45, 0.45, 0.50, alpha * BALL_BAND_LINE_ALPHA)
  local lx1, ly1 = point(-r, 0)
  local lx2, ly2 = point(r, 0)
  gfx.line(lx1, ly1, lx2, ly2)
  if gfx.setLineWidth then pcall(gfx.setLineWidth, lw) end
  -- Button: dark border ring, white face, tiny dark center dot. Painted on
  -- the shell, so it rides the spin like the band.
  gfx.setColor(0.10, 0.10, 0.13, alpha)
  gfx.circle("fill", x, y, r * BALL_BUTTON_R)
  gfx.setColor(0.97, 0.97, 0.98, alpha)
  gfx.circle("fill", x, y, r * BALL_BUTTON_INNER_R)
  gfx.setColor(0.10, 0.10, 0.13, alpha)
  gfx.circle("fill", x, y, r * BALL_BUTTON_DOT_R)
  -- Specular highlight: fixed world-up-left, never takes `angle` -- it is the
  -- light source's reflection, not part of the shell's rotating pattern.
  gfx.setColor(1, 1, 1, alpha * BALL_HL_ALPHA)
  gfx.circle("fill", x + r * BALL_HL_DX, y + r * BALL_HL_DY, r * BALL_HL_R)
  gfx.setColor(BALL_OUTLINE_COLOR[1], BALL_OUTLINE_COLOR[2], BALL_OUTLINE_COLOR[3], alpha)
  gfx.circle("line", x, y, r)
  gfx.setColor(1, 1, 1, 1)
end

-- Expanding ring plus a few motes: a materialise, never a burst of debris.
local function drawPoof(gfx, x, y, t)
  local e, alpha = M.fxPoof(t)
  if alpha <= 0 then return end
  local lw = gfx.getLineWidth and gfx.getLineWidth() or 1
  if gfx.setLineWidth then pcall(gfx.setLineWidth, 2) end
  -- The body gets its own pcall so the restore below always runs: a throw
  -- mid-body would unwind past drawFieldFx's pcall and leave every later
  -- outline on the frame at width 2 (same guard shape as drawMonIcon's
  -- blend-mode re-blit).
  pcall(function()
    gfx.setColor(1, 1, 1, 0.5 * alpha)
    gfx.circle("line", x, y, math.max(1, M.FX_POOF_R * e))
    for i = 1, 4 do
      local ang = (i / 4) * math.pi * 2 + e * 1.2
      local d = M.FX_POOF_R * e * 0.75
      gfx.setColor(1, 0.97, 0.86, 0.7 * alpha)
      gfx.circle("fill", x + math.cos(ang) * d, y + math.sin(ang) * d,
        math.max(1, 4 * (1 - e) + 1))
    end
  end)
  if gfx.setLineWidth then pcall(gfx.setLineWidth, lw) end
  pcall(gfx.setColor, 1, 1, 1, 1)
end

local function seatOf(layout, side, seatIndex)
  for _, mon in ipairs(layout.mons) do
    if mon.side == side and (seatIndex == nil or mon.seatIndex == seatIndex) then
      return mon
    end
  end
  return nil
end

-- The hand of the trainer standing on `side`: the figure paired with seat
-- `seatIndex` when one is asked for and stands there, else the side's first
-- figure.  nil when nobody stands on that side.
local function throwerHand(layout, side, seatIndex)
  local first, match = nil, nil
  for _, h in ipairs(listOf(layout.humans)) do
    if h.side == side then
      if first == nil then first = h end
      if seatIndex ~= nil and h.index == seatIndex then
        match = h
        break
      end
    end
  end
  local thrower = match or first
  if not thrower then return nil end
  return thrower.x,
    thrower.y - math.floor(num(thrower.drawH, M.HUMAN_DRAW) / 2)
end

-- A side's edge column at mid-field height: where a throw starts with no
-- trainer to start it.
local function edgeHand(side)
  local edge = HUMAN_PAD + math.floor(M.HUMAN_DRAW / 2)
  return side == "ally" and edge or (M.WIDTH - edge),
    M.FIELD_TOP + math.floor(M.FIELD_HEIGHT * 0.5)
end

-- Where a thrown ball starts, as the thrower's shoulder (the top of the
-- sprite) rather than its centre.
--
-- Two throws, one arc. A CATCH ball is aimed at the OTHER side, so it leaves
-- the column opposite the target seat -- that is the only throw this used to
-- know about. A SEND ball (`own`) is the seat's own trainer putting their own
-- monster out, so it leaves the TARGET's own side instead; nothing else about
-- the flight changes. Getting this backwards is a trainer lobbing a ball at
-- the opponent's feet to field their own team.
--
-- Multi-trainer sides pair trainer i with seat i, the same index pairing
-- placeHumans keeps when the rows cannot be shared -- but only for an own
-- throw, where the pairing is what says WHO is throwing. A catch ball keeps
-- the side's first trainer, which is who threw it before this field existed.
-- No trainer on that side at all (a wild side, a headless layout) still falls
-- back to the side's edge column at mid-field height.
--
-- **The figure, never a seat.** A catch ball leaves the trainer whether or not
-- that trainer has a monster out: in the Safari Zone and the old man's
-- tutorial side a fields nothing for the whole fight, and the cart's throw
-- there (B_ANIM_BALL_THROW_WITH_TRAINER) is the trainer's own -- the arc
-- starts at the figure on our edge, not at the empty square a monster of ours
-- would stand on (`throwerHand`; tests/gen3_battlefield.lua pins it).
local function ballOrigin(layout, targetSide, own, seatIndex)
  local side = targetSide
  if not own then side = (targetSide == "foe") and "ally" or "foe" end
  local x, y = throwerHand(layout, side, own and seatIndex or nil)
  if x then return x, y end
  return edgeHand(side)
end
M.ballOrigin = ballOrigin

-- The counts M.seatAnchor wants, read off the layout the renderer already
-- holds: a caller passes nothing new to get an effect drawn at an empty seat.
--
-- `pending` is the one number that cannot be read off the drawn lists -- a seat
-- about to be filled is by definition on none of them -- so it rides in on
-- `ctx.pendingSeats` and `M.layout` publishes it. Folded in here rather than at
-- the call site so every anchored effect on this side sizes its stack the same
-- way: the side as it will be once the arrival lands.
local function anchorCounts(layout, side)
  local mons, humans, plates = 0, 0, 0
  for _, m in ipairs(listOf(layout.mons)) do
    if m.side == side then mons = mons + 1 end
  end
  for _, h in ipairs(listOf(layout.humans)) do
    if h.side == side then humans = humans + 1 end
  end
  for _, p in ipairs(listOf(layout.plates)) do
    if p.side == side then plates = plates + 1 end
  end
  local pending = type(layout.pendingSeats) == "table"
    and math.max(0, math.floor(num(layout.pendingSeats[side], 0))) or 0
  return { mons = mons, humans = humans, plates = plates, pending = pending }
end

-- ------- particle fx: math locals
--
-- The one place in this file that pulls math functions into locals. Every
-- other draw helper here runs once per frame per widget; a particle emission
-- runs `Vfx.count` times per effect per frame -- twenty-odd calls each doing a
-- sin, a cos and two comparisons -- and several effects can be live at once.

local cos, sin, pi = math.cos, math.sin, math.pi
local max, min = math.max, math.min

-- ------- particle shapes
--
-- One primitive per `shape` in src/Vfx.lua's style table, each drawn from the
-- particle's own position and angle. Every one of them is a handful of vector
-- ops -- there is no particle texture and there never will be one, because a
-- bitmap here would be an asset this repo cannot ship (see the legal posture in
-- CLAUDE.md) and because vectors scale with the arena's fill-scale canvas for
-- free.
--
-- The polygon scratch tables are module-level and re-filled in place. A frame
-- can carry a couple of hundred particles across several live effects, and a
-- fresh vertex table per particle per frame is the one allocation in this file
-- that would actually show up in a 60Hz budget. Each table is always written
-- in full, so `#` never sees a stale vertex from a larger shape.
local POLY3 = { 0, 0, 0, 0, 0, 0 }
local POLY4 = { 0, 0, 0, 0, 0, 0, 0, 0 }
local POLY5 = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }
local POLY8 = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }
-- A jagged bolt's vertices, refilled in place. 7 points = 14 numbers; extras
-- are niled so `gfx.line` never traces a stale kink from a longer bolt.
local LIGHTN = {}
local unpack = unpack or table.unpack

-- Write vertex `n` of `poly` as the local offset (lx, ly) rotated by `ang` and
-- placed at (x, y).
local function put(poly, n, x, y, lx, ly, c, s)
  poly[n * 2 - 1] = x + lx * c - ly * s
  poly[n * 2] = y + lx * s + ly * c
end

-- The pentagon a rock / dirt chunk is, deliberately irregular so a tumbling
-- one never reads as a spinning circle.
local CHUNK_X = { 1.0, 0.35, -0.85, -0.75, 0.30 }
local CHUNK_Y = { 0.15, 1.0, 0.60, -0.60, -1.0 }

-- Draw one particle. `ax, ay` is the effect's anchor (a bolt is drawn *from*
-- it), `x, y` the particle, `r` its radius in px, `ang` its rotation.
local function drawParticleShape(gfx, shape, ax, ay, x, y, r, ang)
  if r <= 0.2 then return end
  local c, s = cos(ang), sin(ang)

  if shape == "dot" then
    gfx.circle("fill", x, y, r)

  elseif shape == "puff" then
    -- The soft body only. Its brighter core is a second circle the caller
    -- draws (`drawVfxBurst`), because the core wants the palette's *first*
    -- colour rather than the tint this particle was given -- which is what
    -- makes smoke read as lit from the inside.
    gfx.circle("fill", x, y, r)

  elseif shape == "flame" then
    -- A teardrop: round base, pointed crown. ang == 0 is up (negative y), so
    -- a rising ember stands as fire and a lean from the emitter reads as a
    -- flicker rather than a spin. A circle here is a ball; this is the shape
    -- that stops Flamethrower looking like a beam of dots.
    put(POLY5, 1, x, y, 0, -r * 1.75, c, s)
    put(POLY5, 2, x, y, r * 0.58, -r * 0.15, c, s)
    put(POLY5, 3, x, y, r * 0.46, r * 0.90, c, s)
    put(POLY5, 4, x, y, -r * 0.46, r * 0.90, c, s)
    put(POLY5, 5, x, y, -r * 0.58, -r * 0.15, c, s)
    gfx.polygon("fill", POLY5)

  elseif shape == "streak" then
    -- A taper pointing back at the anchor: wide where the particle is, closed
    -- where it came from. Three vertices, so it stays a spray and never a
    -- lozenge.
    local len = r * 2.6
    put(POLY3, 1, x, y, 0, -r * 0.55, c, s)
    put(POLY3, 2, x, y, 0, r * 0.55, c, s)
    put(POLY3, 3, x, y, -len, 0, c, s)
    gfx.polygon("fill", POLY3)

  elseif shape == "bolt" then
    -- Five segments from the anchor to the particle, each kicked sideways --
    -- electricity that travels in a straight line is a laser, not a spark,
    -- and three kinks at this scale still read as a short stick.
    local dx, dy = x - ax, y - ay
    local nx, ny = -dy, dx
    local len = (nx * nx + ny * ny) ^ 0.5
    if len > 0.001 then nx, ny = nx / len, ny / len end
    local k = r * 1.15
    gfx.line(ax, ay,
      ax + dx * 0.20 + nx * k, ay + dy * 0.20 + ny * k,
      ax + dx * 0.40 - nx * k * 0.9, ay + dy * 0.40 - ny * k * 0.9,
      ax + dx * 0.62 + nx * k * 0.75, ay + dy * 0.62 + ny * k * 0.75,
      ax + dx * 0.82 - nx * k * 0.45, ay + dy * 0.82 - ny * k * 0.45,
      x, y)

  elseif shape == "shard" then
    local w = r * 0.42
    put(POLY4, 1, x, y, r * 1.5, 0, c, s)
    put(POLY4, 2, x, y, 0, w, c, s)
    put(POLY4, 3, x, y, -r * 1.5, 0, c, s)
    put(POLY4, 4, x, y, 0, -w, c, s)
    gfx.polygon("fill", POLY4)

  elseif shape == "leaf" then
    -- An ovate leaf, not a diamond: sharp tip, full belly, a pinched stem.
    -- A four-point lens at this size is a green ball; five points with a
    -- stem is the smallest shape that still reads as foliage in flight.
    put(POLY5, 1, x, y, r * 1.75, 0, c, s)
    put(POLY5, 2, x, y, r * 0.20, r * 0.78, c, s)
    put(POLY5, 3, x, y, -r * 1.20, r * 0.22, c, s)
    put(POLY5, 4, x, y, -r * 1.55, 0, c, s)
    put(POLY5, 5, x, y, r * 0.20, -r * 0.78, c, s)
    gfx.polygon("fill", POLY5)

  elseif shape == "chunk" then
    for i = 1, 5 do
      put(POLY5, i, x, y, CHUNK_X[i] * r, CHUNK_Y[i] * r, c, s)
    end
    gfx.polygon("fill", POLY5)

  elseif shape == "arc" then
    -- A crescent sweep. Drawn as a stroked arc so wind reads as motion rather
    -- than as a row of dots.
    gfx.arc("line", "open", x, y, r * 1.8, ang - 0.9, ang + 0.9)

  elseif shape == "ring" then
    gfx.circle("line", x, y, r)

  elseif shape == "star" then
    -- Four points and four deep valleys: a twinkle, not an octagon.
    for i = 1, 8 do
      local a = ang + (i - 1) * (pi / 4)
      local rad = ((i % 2) == 1) and r * 1.5 or r * 0.34
      POLY8[i * 2 - 1] = x + cos(a) * rad
      POLY8[i * 2] = y + sin(a) * rad
    end
    gfx.polygon("fill", POLY8)

  elseif shape == "arrow" then
    -- Head plus stem, pointing along `ang` (0 is up, pi is down), because a
    -- stat stage is the one effect a player is meant to *count*.
    put(POLY3, 1, x, y, 0, -r * 1.25, c, s)
    put(POLY3, 2, x, y, -r * 0.85, -r * 0.1, c, s)
    put(POLY3, 3, x, y, r * 0.85, -r * 0.1, c, s)
    gfx.polygon("fill", POLY3)
    put(POLY4, 1, x, y, -r * 0.34, -r * 0.1, c, s)
    put(POLY4, 2, x, y, r * 0.34, -r * 0.1, c, s)
    put(POLY4, 3, x, y, r * 0.34, r * 1.15, c, s)
    put(POLY4, 4, x, y, -r * 0.34, r * 1.15, c, s)
    gfx.polygon("fill", POLY4)

  elseif shape == "note" then
    -- A head and a flag. `ang` is a bob rather than a spin, so the note stays
    -- upright while it drifts.
    put(POLY4, 1, x, y, -r * 0.62, r * 0.62, c, s)
    put(POLY4, 2, x, y, r * 0.10, r * 0.62, c, s)
    put(POLY4, 3, x, y, r * 0.10, -r * 1.05, c, s)
    put(POLY4, 4, x, y, -r * 0.30, -r * 1.05, c, s)
    gfx.polygon("fill", POLY4)
    gfx.circle("fill", x + (-r * 0.26) * c - (r * 0.62) * s,
      y + (-r * 0.26) * s + (r * 0.62) * c, r * 0.52)

  else
    gfx.circle("fill", x, y, r)
  end
end

-- The style-level flourish: one expanding outline at the anchor, drawn once
-- rather than per particle. Three shapes, and each says something different --
-- a shock is the concussion of a blow, a wave is the ripple a heavy landing
-- puts through the ground (so it is flattened), a pulse is two soft rings
-- breathing out of a heal or a psychic pull.
local function drawVfxRing(gfx, kind, x, y, R, t, color)
  local lw = gfx.getLineWidth and gfx.getLineWidth() or 1
  if kind == "shock" then
    local e = 1 - (1 - t) * (1 - t)
    local a = (1 - t) * 0.8
    if a > 0.01 then
      if gfx.setLineWidth then pcall(gfx.setLineWidth, 2 + 2 * (1 - t)) end
      gfx.setColor(color[1], color[2], color[3], a)
      gfx.circle("line", x, y, max(1, R * (0.25 + e * 1.05)))
    end
  elseif kind == "wave" then
    local e = 1 - (1 - t) * (1 - t) * (1 - t)
    local a = (1 - t) * 0.55
    if a > 0.01 then
      if gfx.setLineWidth then pcall(gfx.setLineWidth, 2) end
      gfx.setColor(color[1], color[2], color[3], a)
      gfx.ellipse("line", x, y + R * 0.42,
        max(1, R * (0.3 + e * 1.25)), max(1, R * (0.3 + e * 1.25) * 0.34))
    end
  elseif kind == "pulse" then
    if gfx.setLineWidth then pcall(gfx.setLineWidth, 2) end
    for i = 1, 2 do
      local u = t * 1.35 - (i - 1) * 0.3
      if u > 0 and u < 1 then
        gfx.setColor(color[1], color[2], color[3], (1 - u) * 0.5)
        gfx.circle("line", x, y, max(1, R * (0.2 + u * 0.9)))
      end
    end
  end
  if gfx.setLineWidth then pcall(gfx.setLineWidth, lw) end
end

-- One emission's particles, at (x, y) with radius R and progress t.
local function drawVfxBurst(gfx, styleName, pal, x, y, R, t, seed, intensity)
  local def = Vfx.style(styleName)
  local n = Vfx.count(styleName, intensity)
  local line = def.shape == "bolt" or def.shape == "ring" or def.shape == "arc"
  local lw = gfx.getLineWidth and gfx.getLineWidth() or 1
  if line and gfx.setLineWidth then pcall(gfx.setLineWidth, 2) end
  for i = 1, n do
    local px, py, pr, pa, tint, ang = Vfx.particle(styleName, i, n, t, seed)
    if pa > 0.01 then
      local c = pal[tint] or pal[2]
      local sx, sy = x + px * R, y + py * R
      local rad = pr * def.size
      gfx.setColor(c[1], c[2], c[3], pa)
      drawParticleShape(gfx, def.shape, x, y, sx, sy, rad, ang)
      -- A puff's / flame's core: the same mote again at half the radius in
      -- the palette's brightest colour, which is what makes smoke and fire
      -- read as lit from inside.
      if (def.shape == "puff" or def.shape == "flame") and rad > 2 then
        local core = pal[1]
        gfx.setColor(core[1], core[2], core[3], pa * 0.55)
        if def.shape == "flame" then
          drawParticleShape(gfx, "flame", x, y, sx, sy, rad * 0.45, ang)
        else
          gfx.circle("fill", sx, sy, rad * 0.45)
        end
      end
    end
  end
  if line and gfx.setLineWidth then pcall(gfx.setLineWidth, lw) end
  if def.ring then
    drawVfxRing(gfx, def.ring, x, y, R, t, pal[1])
  end
end

-- The flash at the anchor as an effect opens: brief, and gone by a third of
-- the way through. It is what stops a burst from looking like it faded in.
local function drawVfxGlow(gfx, def, pal, x, y, R, t)
  local glow = num(def.glow, 0)
  if glow <= 0 or t >= 0.34 then return end
  local u = 1 - t / 0.34
  local c = pal[1]
  gfx.setColor(c[1], c[2], c[3], glow * u * u)
  gfx.circle("fill", x, y, max(1, R * (0.28 + 0.32 * u)))
end

-- A long jagged bolt from (x0,y0) to (x1,y1). `amp` is the sideways kick in
-- px; `salt` picks a distinct fork from the same seed. Drawn twice -- a thick
-- mid-colour body and a thin hot core -- so it reads as lightning and not as
-- a single-pixel scribble.
local function drawLightning(gfx, x0, y0, x1, y1, pal, amp, seed, salt, alpha)
  local dx, dy = x1 - x0, y1 - y0
  local len = (dx * dx + dy * dy) ^ 0.5
  if len < 0.5 then return end
  local nx, ny = -dy / len, dx / len
  local segs = 6
  LIGHTN[1], LIGHTN[2] = x0, y0
  for i = 1, segs - 1 do
    local p = i / segs
    local taper = min(p, 1 - p) * 2
    local kick = (Vfx.rand01(seed, salt, i) - 0.5) * 2 * amp * taper
    LIGHTN[i * 2 + 1] = x0 + dx * p + nx * kick
    LIGHTN[i * 2 + 2] = y0 + dy * p + ny * kick
  end
  LIGHTN[segs * 2 + 1] = x1
  LIGHTN[segs * 2 + 2] = y1
  for i = segs * 2 + 3, #LIGHTN do LIGHTN[i] = nil end
  local mid, core = pal[2] or pal[1], pal[1]
  local lw = gfx.getLineWidth and gfx.getLineWidth() or 1
  if gfx.setLineWidth then pcall(gfx.setLineWidth, 4.2) end
  gfx.setColor(mid[1], mid[2], mid[3], alpha * 0.6)
  gfx.line(unpack(LIGHTN))
  if gfx.setLineWidth then pcall(gfx.setLineWidth, 1.7) end
  gfx.setColor(core[1], core[2], core[3], alpha)
  gfx.line(unpack(LIGHTN))
  if gfx.setLineWidth then pcall(gfx.setLineWidth, lw) end
end

-- Flames along a line (or the flown part of one). Not a quad: a geometric
-- beam in fire colours is what made Flamethrower look like a laser. Each
-- mote is the same teardrop the ember burst uses, so a stream and an impact
-- are one vocabulary.
local function drawFireStream(gfx, x0, y0, x1, y1, pal, R, seed, salt, alpha, n)
  local dx, dy = x1 - x0, y1 - y0
  local len = (dx * dx + dy * dy) ^ 0.5
  if len < 0.5 then return end
  local nx, ny = -dy / len, dx / len
  n = n or 14
  for i = 1, n do
    local p = (i - 0.5) / n
    local r1 = Vfx.rand01(seed, salt, i)
    local r2 = Vfx.rand01(seed, salt + 1, i)
    local r3 = Vfx.rand01(seed, salt + 2, i)
    local wobble = (r1 - 0.5) * R * 0.42
    local rise = -r2 * R * 0.28
    local x = x0 + dx * p + nx * wobble
    local y = y0 + dy * p + ny * wobble + rise
    local rad = (0.16 + r3 * 0.22) * R
    local tint = (p < 0.3) and 1 or ((p < 0.7) and 2 or 3)
    local c = pal[tint] or pal[2]
    local ang = (r1 - 0.5) * 0.7
    gfx.setColor(c[1], c[2], c[3], alpha * (0.65 + r2 * 0.35))
    drawParticleShape(gfx, "flame", x0, y0, x, y, rad, ang)
    local core = pal[1]
    gfx.setColor(core[1], core[2], core[3], alpha * 0.5)
    drawParticleShape(gfx, "flame", x0, y0, x, y, rad * 0.45, ang)
  end
end

-- Thrown matter along an arc: leaves, ice crystals, rocks. The generic
-- projectile core is a circle, which is why Razor Leaf was a green ball,
-- Ice Punch a white one and Rock Throw a grey one. Same primitive the
-- burst already draws, strung along the path instead.
local function drawTumbleFlight(gfx, shape, at, u, pal, R, seed)
  local n = (shape == "chunk") and 7 or 8
  local spinRate = (shape == "chunk") and 2.4 or ((shape == "shard") and 4.2 or 5.0)
  local sizeMul = (shape == "chunk") and 0.30 or 0.24
  for i = n, 1, -1 do
    local p = u - (i - 1) * 0.075
    if p > 0.02 then
      local r1 = Vfx.rand01(seed, i, 4)
      local r2 = Vfx.rand01(seed, i, 5)
      local cx, cy = at(p)
      local sway = (r2 - 0.5) * R * 0.28
      local ang = r1 * 6.283 + p * pi * spinRate
      local c = pal[(r1 < 0.45) and 1 or 2] or pal[2]
      local rad = R * (sizeMul + r2 * 0.14) * (1 - (i - 1) * 0.07)
      gfx.setColor(c[1], c[2], c[3], 0.9 * (1 - (i - 1) / (n + 1)))
      drawParticleShape(gfx, shape, cx, cy, cx + sway, cy, max(1.5, rad), ang)
    end
  end
end

-- Droplets along a line (Hydro Pump) or the flown part of one (Water Gun).
-- A single circle here is a blue ball; many, slightly sagging, is water.
local function drawWaterStream(gfx, x0, y0, x1, y1, pal, R, seed, salt, alpha, n)
  local dx, dy = x1 - x0, y1 - y0
  local len = (dx * dx + dy * dy) ^ 0.5
  if len < 0.5 then return end
  local nx, ny = -dy / len, dx / len
  n = n or 16
  for i = 1, n do
    local p = (i - 0.5) / n
    local r1 = Vfx.rand01(seed, salt, i)
    local r2 = Vfx.rand01(seed, salt + 1, i)
    local r3 = Vfx.rand01(seed, salt + 2, i)
    local wobble = (r1 - 0.5) * R * 0.28
    local sag = p * p * R * 0.18
    local x = x0 + dx * p + nx * wobble
    local y = y0 + dy * p + ny * wobble + sag
    local rad = (0.10 + r3 * 0.16) * R
    local c = pal[(r2 < 0.4) and 1 or 2] or pal[2]
    gfx.setColor(c[1], c[2], c[3], alpha * (0.55 + r2 * 0.4))
    gfx.circle("fill", x, y, max(1.1, rad))
  end
end

-- Ice crystals along a line. Ice Beam wearing a laser is the same bug as
-- Flamethrower: the delivery was "beam" so the renderer drew a quad.
local function drawShardStream(gfx, x0, y0, x1, y1, pal, R, seed, salt, alpha, n)
  local dx, dy = x1 - x0, y1 - y0
  local len = (dx * dx + dy * dy) ^ 0.5
  if len < 0.5 then return end
  local nx, ny = -dy / len, dx / len
  n = n or 12
  for i = 1, n do
    local p = (i - 0.5) / n
    local r1 = Vfx.rand01(seed, salt, i)
    local r2 = Vfx.rand01(seed, salt + 1, i)
    local r3 = Vfx.rand01(seed, salt + 2, i)
    local wobble = (r1 - 0.5) * R * 0.32
    local x = x0 + dx * p + nx * wobble
    local y = y0 + dy * p + ny * wobble
    local rad = (0.16 + r3 * 0.18) * R
    local c = pal[(r2 < 0.5) and 1 or 2] or pal[2]
    local ang = r1 * 6.283 + p * pi * 3
    gfx.setColor(c[1], c[2], c[3], alpha * (0.7 + r2 * 0.3))
    drawParticleShape(gfx, "shard", x0, y0, x, y, rad, ang)
  end
end

-- Psychic motes along a line, helixed so the column reads as a beam of
-- thought rather than a pink stick. Psybeam keeps a thin core underneath
-- so the name still holds.
local function drawPsiStream(gfx, x0, y0, x1, y1, pal, R, seed, t, alpha)
  local dx, dy = x1 - x0, y1 - y0
  local len = (dx * dx + dy * dy) ^ 0.5
  if len < 0.5 then return end
  local nx, ny = -dy / len, dx / len
  local n = 16
  for i = 1, n do
    local p = (i - 0.5) / n
    local r1 = Vfx.rand01(seed, 7, i)
    local ang = p * pi * 6 + t * pi * 4 + r1
    local rad = R * (0.14 + r1 * 0.12)
    local x = x0 + dx * p + nx * cos(ang) * rad
    local y = y0 + dy * p + ny * sin(ang) * rad * 0.75
    local c = pal[(r1 < 0.4) and 1 or 2] or pal[2]
    gfx.setColor(c[1], c[2], c[3], alpha * (0.55 + r1 * 0.4))
    gfx.circle("fill", x, y, max(1.1, R * 0.09))
  end
end

-- Psychic projectile: motes orbit the path, pulled slightly inward as they
-- go. A single core here is a pink ball; the burst is already a spiral.
local function drawPsiFlight(gfx, at, u, pal, R, seed)
  local n = 14
  for i = 1, n do
    local p = u * ((i - 0.5) / n)
    if p > 0.02 then
      local r1 = Vfx.rand01(seed, i, 6)
      local r2 = Vfx.rand01(seed, i, 7)
      local cx, cy = at(p)
      local ang = r1 * 6.283 + u * pi * 4
      local rad = R * (0.16 + r2 * 0.22) * (1 - p * 0.45)
      local c = pal[(r1 < 0.4) and 1 or 2] or pal[2]
      gfx.setColor(c[1], c[2], c[3], 0.8 * (0.4 + p * 0.6))
      gfx.circle("fill", cx + cos(ang) * rad, cy + sin(ang) * rad * 0.7,
        max(1.1, R * 0.09))
    end
  end
end

-- A beam: attacker to defender. Hyper Beam stays a widening energy quad.
-- Ember, spark, shard, splash and psi do not -- those styles wearing a laser
-- is what made fire look like a beam, Thunderbolt a yellow stick, Ice Beam
-- a cyan laser and Hydro Pump a blue one.
local function drawVfxBeam(gfx, styleName, x0, y0, x1, y1, t, pal, R, seed)
  local dx, dy = x1 - x0, y1 - y0
  local len = (dx * dx + dy * dy) ^ 0.5
  if len < 0.001 then return end
  local nx, ny = -dy / len, dx / len
  local open = min(1, t / 0.2)
  local fade = (t > 0.55) and (1 - (t - 0.55) / 0.45) or 1
  fade = max(0, fade)
  if fade <= 0.01 then return end
  seed = seed or 0

  if styleName == "ember" then
    local xHead = x0 + dx * open
    local yHead = y0 + dy * open
    drawFireStream(gfx, x0, y0, xHead, yHead, pal, R, seed, 1, 0.85 * fade, 14)
    return
  end
  if styleName == "spark" then
    local xHead = x0 + dx * open
    local yHead = y0 + dy * open
    local flick = 0.45 + 0.55 * Vfx.rand01(seed, math.floor(t * 22), 9)
    drawLightning(gfx, x0, y0, xHead, yHead, pal, R * 0.32, seed, 1, fade * flick)
    if flick > 0.55 then
      local mid = 0.45 + Vfx.rand01(seed, 3, 8) * 0.2
      local mx = x0 + dx * mid * open
      local my = y0 + dy * mid * open
      local fork = 0.35
      drawLightning(gfx, mx, my,
        mx + dx * fork * open + nx * R * 0.45,
        my + dy * fork * open + ny * R * 0.45,
        pal, R * 0.22, seed, 2, fade * flick * 0.7)
    end
    return
  end
  if styleName == "shard" then
    local xHead = x0 + dx * open
    local yHead = y0 + dy * open
    drawShardStream(gfx, x0, y0, xHead, yHead, pal, R, seed, 1, 0.85 * fade, 12)
    return
  end
  if styleName == "splash" then
    local xHead = x0 + dx * open
    local yHead = y0 + dy * open
    drawWaterStream(gfx, x0, y0, xHead, yHead, pal, R, seed, 1, 0.85 * fade, 18)
    return
  end
  if styleName == "psi" then
    local xHead = x0 + dx * open
    local yHead = y0 + dy * open
    -- A thin core so Psybeam still reads as a beam, then the helix on top
    -- so it is thought rather than a coloured stick.
    local w = M.FX_BEAM_W * (R / M.FX_VFX_R) * open * fade * 0.28
    if w > 0.2 then
      local c = pal[2]
      POLY4[1] = x0 + nx * w; POLY4[2] = y0 + ny * w
      POLY4[3] = xHead + nx * w; POLY4[4] = yHead + ny * w
      POLY4[5] = xHead - nx * w; POLY4[6] = yHead - ny * w
      POLY4[7] = x0 - nx * w; POLY4[8] = y0 - ny * w
      gfx.setColor(c[1], c[2], c[3], 0.28 * fade)
      gfx.polygon("fill", POLY4)
    end
    drawPsiStream(gfx, x0, y0, xHead, yHead, pal, R, seed, t, 0.9 * fade)
    return
  end

  -- Opens in the first fifth, holds, and is gone by the end.
  local w = M.FX_BEAM_W * (R / M.FX_VFX_R) * open * fade
  if w <= 0.2 then return end
  for pass = 1, 2 do
    local half = (pass == 1) and w or w * 0.34
    local c = (pass == 1) and pal[2] or pal[1]
    local a = ((pass == 1) and 0.55 or 0.9) * fade
    POLY4[1] = x0 + nx * half; POLY4[2] = y0 + ny * half
    POLY4[3] = x1 + nx * half; POLY4[4] = y1 + ny * half
    POLY4[5] = x1 - nx * half; POLY4[6] = y1 - ny * half
    POLY4[7] = x0 - nx * half; POLY4[8] = y0 - ny * half
    gfx.setColor(c[1], c[2], c[3], a)
    gfx.polygon("fill", POLY4)
  end
end

-- A projectile in flight. The default is still a bright core on a shallow
-- arc (Shadow Ball, Egg Bomb). Named styles wear their own look while they
-- travel -- a generic circle here is why Ember was a fireball, Thunder Shock
-- a yellow ball, Razor Leaf a green one, Ice Punch a white one, Water Gun
-- a blue one, Rock Throw a grey one and Confusion a pink one.
local function drawVfxFlight(gfx, styleName, x0, y0, x1, y1, u, pal, R, seed)
  local function at(p)
    return x0 + (x1 - x0) * p, y0 + (y1 - y0) * p - 4 * p * (1 - p) * R * 0.55
  end
  seed = seed or 0
  local cx, cy = at(u)

  if styleName == "ember" then
    drawFireStream(gfx, x0, y0, cx, cy, pal, R * 0.85, seed, 3, 0.9, 10)
    return
  end
  if styleName == "spark" then
    local flick = 0.5 + 0.5 * Vfx.rand01(seed, math.floor(u * 20), 9)
    drawLightning(gfx, x0, y0, cx, cy, pal, R * 0.28, seed, 1, flick)
    if flick > 0.5 then
      drawLightning(gfx, x0, y0,
        cx + (cy - y0) * 0.12, cy - (cx - x0) * 0.12,
        pal, R * 0.18, seed, 2, flick * 0.65)
    end
    return
  end
  if styleName == "leaf" then
    drawTumbleFlight(gfx, "leaf", at, u, pal, R, seed)
    return
  end
  if styleName == "shard" then
    drawTumbleFlight(gfx, "shard", at, u, pal, R, seed)
    return
  end
  if styleName == "rock" or styleName == "quake" then
    drawTumbleFlight(gfx, "chunk", at, u, pal, R, seed)
    return
  end
  if styleName == "splash" then
    drawWaterStream(gfx, x0, y0, cx, cy, pal, R * 0.9, seed, 3, 0.9, 14)
    return
  end
  if styleName == "psi" then
    drawPsiFlight(gfx, at, u, pal, R, seed)
    return
  end

  -- One arc, evaluated at several points: the core is at `u` and each trail
  -- mote at a fraction of the flight behind it, so the tail lies *on* the path
  -- the core actually took rather than on a straight line under it.
  for i = M.FX_VFX_TRAIL, 1, -1 do
    local p = u - i * 0.055
    if p > 0 then
      local tx, ty = at(p)
      local c = pal[2]
      gfx.setColor(c[1], c[2], c[3], 0.5 * (1 - i / (M.FX_VFX_TRAIL + 1)))
      gfx.circle("fill", tx, ty, max(1, R * 0.20 * (1 - i * 0.13)))
    end
  end
  local mid, core = pal[2], pal[1]
  gfx.setColor(mid[1], mid[2], mid[3], 0.75)
  gfx.circle("fill", cx, cy, max(1, R * 0.38))
  gfx.setColor(core[1], core[2], core[3], 1)
  gfx.circle("fill", cx, cy, max(1, R * 0.20))
end

-- Where an anchored effect actually lands: the seat if it is on the arena,
-- otherwise the spot that seat is about to occupy. Same fallback the ball flow
-- uses, and for the same reason -- an effect aimed at an empty seat (a send-out
-- burst, an item used on a monster still coming in) must land where the
-- monster will be, not be dropped.
local function vfxAnchor(layout, side, seatIndex)
  local seat = seatOf(layout, side, seatIndex)
  if seat then return seat.x, seat.y end
  return M.seatAnchor(side, seatIndex, anchorCounts(layout, side))
end

-- Does `side` have any monster on the arena at all?
local function sideFielded(layout, side)
  for _, m in ipairs(listOf(layout.mons)) do
    if m.side == side then return true end
  end
  return false
end

-- Where a travelling effect (projectile / beam) leaves from, or nil when it
-- names no origin (it degrades to a burst at the target, as ever):
--
--   * `fromTrainer` ("ally" | "foe"): thrown by that side's trainer -- the
--     Safari's bait, rock and POKeBLOCK (Vfx.GENERAL_LOOK3 `from =
--     "trainer"`): the figure's hand, else the side's edge column, a catch
--     ball's own rule (`ballOrigin`);
--   * `fromSide` / `fromSeat`: that seat, or the square it is about to
--     occupy -- except, on Gen 3, a side with no monster on the arena at all
--     and a trainer standing on it (a fight where side a fields nothing, pret
--     battle_controller_safari.c: the sprite there is the trainer's), whose
--     throw leaves the trainer rather than an empty square.
local function vfxOrigin(layout, e)
  local thrower = (e.fromTrainer == "ally" or e.fromTrainer == "foe") and e.fromTrainer or nil
  if thrower then
    local x, y = throwerHand(layout, thrower)
    if x then return x, y end
    return edgeHand(thrower)
  end
  local fromSide = (e.fromSide == "foe" or e.fromSide == "ally") and e.fromSide or nil
  if not fromSide then return nil end
  if onGen3() and not seatOf(layout, fromSide, e.fromSeat) and not sideFielded(layout, fromSide) then
    local x, y = throwerHand(layout, fromSide)
    if x then return x, y end
  end
  return vfxAnchor(layout, fromSide, e.fromSeat)
end
M.vfxOrigin = vfxOrigin

-- One `vfx` entry, end to end: resolve its look, work out where it plays, and
-- hand the particles to the burst above.
--
-- The five deliveries and what each one does with the clock:
--
--   burst       the whole life is the burst, at the target seat.
--   self        the same, at the seat it came from.
--   field       the same, at mid-field and much wider -- Earthquake, Explosion,
--               a Poke Flute, weather.
--   projectile  the first M.FX_VFX_TRAVEL of the life is the flight; ember,
--               spark, leaf, shard, splash, rock, quake and psi wear their
--               own look in the air, everything else is a core and a tail,
--               then the remainder is the burst on arrival, replayed from
--               t == 0 so the impact is a whole effect rather than the tail
--               end of one.
--   beam        ember / spark / shard / splash / psi wear their own look
--               (fire, lightning, crystals, water, a helix of motes); other
--               styles keep the energy quad. The burst rides under the far
--               end, opening a beat late so the stream is seen to arrive
--               before anything answers it.
--
-- A travelling delivery whose origin is missing (an effect published with no
-- `fromSide`, or a thrower whose seat has left the field) degrades to a burst
-- at the target rather than firing from the canvas corner: half an effect in
-- the right place beats a whole one in the wrong one.
--
-- An entry that names a `motif` is a move's signature effect.  src/MoveScene.lua
-- plays it in 3D on src/MoveStage.lua's stage, and where the machine has no such
-- stage src/MoveArt.lua draws it flat; everything below is the plain look -- a
-- condition, an item, a quiet beat, and any motif this build does not have.

-- A signature effect's seats, resolved.  A thrower whose seat has left the
-- field is stood in for by the side opposite the target.
function M.motifSpec(layout, e)
  local x, y = vfxAnchor(layout, e.side, e.seatIndex)
  local ox, oy = vfxOrigin(layout, e)
  if not ox then ox, oy = vfxAnchor(layout, e.side == "foe" and "ally" or "foe", 1) end
  if e.delivery == "self" then x, y = ox, oy end
  return {
    motif = e.motif, t = fxT(e.t), hit = e.hit, x = x, y = y, ox = ox, oy = oy,
    palette = e.palette, scale = e.scale, weight = e.weight, strikes = e.strikes,
    variant = e.variant, seed = e.seed, delivery = e.delivery,
    span = M.MoveMotif.spanOf(e.weight), facing = ox < M.MIDLINE and 1 or -1,
    left = 0, top = M.FIELD_TOP, width = M.WIDTH, bottom = M.FIELD_BOTTOM,
  }
end

-- ...and what each puts under the monsters.
function M.drawMoveBackdrops(layout)
  local gfx = g()
  if not gfx then return end
  for _, e in ipairs(listOf(layout.fx)) do
    if type(e) == "table" and e.kind == "vfx" and (e.side == "foe" or e.side == "ally")
        and M.MoveArt.has(e.motif) then
      pcall(function() M.MoveArt.backdrop(gfx, M.motifSpec(layout, e)) end)
    end
  end
end

-- A move's effect the 3D stage can play.
function M.staged(e)
  return type(e) == "table" and e.kind == "vfx" and (e.side == "foe" or e.side == "ally")
    and M.MoveScene.has(e.motif)
end

-- Open the stage for this frame when a move is playing and the machine has one.
-- `ready` is asked on every battle frame, so that building it (once) is not a
-- hitch in the first move.
function M.openStage(gfx, layout, shakeX, shakeY)
  if not (gfx and M.Stage.ready(gfx)) then return false end
  for _, e in ipairs(layout.fx) do
    if M.staged(e) then
      pcall(function() M.Stage.feel(love.timer.getDelta()) end)
      return M.Stage.open(gfx, shakeX, shakeY)
    end
  end
  return false
end

-- ...and play the frame's moves on it, over the field just drawn.  Answers the
-- effects it could not show, for the flat drawings.
function M.playStage(layout, drawMons)
  local seats = {}
  for _, mon in ipairs(layout.mons) do seats[#seats + 1] = { mon.x, mon.y + 28 } end
  M.outlining = true
  pcall(M.Stage.mons, seats, drawMons)
  M.outlining = false
  local all, missed = {}, {}
  for _, e in ipairs(layout.fx) do
    if M.staged(e) then
      all[#all + 1] = e
      local items, warps = M.Stage.mark()
      local ok, why = pcall(function() M.MoveScene.play(M.motifSpec(layout, e)) end)
      if not ok then
        M.Stage.fault = tostring(why)
        M.Stage.rewind(items, warps)
        missed[#missed + 1] = e
      end
    end
  end
  return M.Stage.close() and missed or all
end

local function drawVfx(layout, e)
  local gfx = g()
  if not gfx then return end
  if layout.staged and M.staged(e) then return end
  if M.MoveArt.has(e.motif) then
    local ok, drawn = pcall(function() return M.MoveArt.draw(gfx, M.motifSpec(layout, e)) end)
    if ok and drawn then return end
  end
  local def, styleName = Vfx.style(e.style)
  local pal = Vfx.palette(e.palette)
  local t = fxT(e.t)
  local scale = clamp(num(e.scale, 1), 0.2, 3)
  local intensity = clamp(num(e.intensity, 1), 0.15, 2.5)
  local seed = math.floor(num(e.seed, 0))
  local R = M.FX_VFX_R * scale

  local side = e.side
  local fromSide = (e.fromSide == "foe" or e.fromSide == "ally") and e.fromSide or nil
  local delivery = e.delivery
  if not Vfx.DELIVERIES[delivery] then delivery = "burst" end

  local x, y = vfxAnchor(layout, side, e.seatIndex)
  local burstT = t
  -- A travelling delivery's launch point (`vfxOrigin`): the seat it came
  -- from, or the trainer who threw it.
  local ox, oy = nil, nil
  if delivery == "projectile" or delivery == "beam" then ox, oy = vfxOrigin(layout, e) end

  if delivery == "self" then
    if fromSide then x, y = vfxAnchor(layout, fromSide, e.fromSeat) end
  elseif delivery == "field" then
    x = M.MIDLINE
    y = M.FIELD_TOP + math.floor(M.FIELD_HEIGHT * 0.5)
    R = R * M.FX_VFX_FIELD
  elseif delivery == "projectile" and ox then
    local travel = M.FX_VFX_TRAVEL
    if t < travel then
      -- Additive for the styles that are light: a spark in flight is
      -- lightning, an ember in flight is fire, and both want overlapping
      -- strokes to brighten rather than to stack opaque. Restored before
      -- return so a throw cannot leak "add" onto the rest of the frame.
      local add = Vfx.additive(styleName) and gfx.setBlendMode ~= nil
      local restoredFlight = false
      if add then restoredFlight = pcall(gfx.setBlendMode, "add", "alphamultiply") end
      pcall(drawVfxFlight, gfx, styleName, ox, oy, x, y, t / travel, pal, R, seed)
      if restoredFlight then pcall(gfx.setBlendMode, "alpha", "alphamultiply") end
      pcall(gfx.setColor, 1, 1, 1, 1)
      return
    end
    burstT = (t - travel) / (1 - travel)
  elseif delivery == "beam" and ox then
    -- Ember / spark / psi beams are light; they want additive the same way
    -- the burst does. Ice and water streams are matter and do not.
    local stream = (styleName == "ember" or styleName == "spark"
      or styleName == "psi") and gfx.setBlendMode ~= nil
    local restoredBeam = false
    if stream then restoredBeam = pcall(gfx.setBlendMode, "add", "alphamultiply") end
    pcall(drawVfxBeam, gfx, styleName, ox, oy, x, y, t, pal, R, seed)
    if restoredBeam then pcall(gfx.setBlendMode, "alpha", "alphamultiply") end
    burstT = clamp((t - 0.15) / 0.85, 0, 1)
  end

  -- Additive for the styles that are light rather than matter: overlapping
  -- embers brighten into a hot core instead of stacking into an opaque blob.
  -- The mode is restored in the same call it is set in, inside its own pcall,
  -- so a throw mid-emission cannot leave the rest of the frame in "add" (same
  -- guard shape as drawMonIcon's blend-mode re-blit and drawPoof's line width).
  local additive = Vfx.additive(styleName) and gfx.setBlendMode ~= nil
  local restored = false
  if additive then restored = pcall(gfx.setBlendMode, "add", "alphamultiply") end
  pcall(function()
    drawVfxGlow(gfx, def, pal, x, y, R, burstT)
    drawVfxBurst(gfx, styleName, pal, x, y, R, burstT, seed, intensity)
  end)
  if restored then pcall(gfx.setBlendMode, "alpha", "alphamultiply") end
  pcall(gfx.setColor, 1, 1, 1, 1)
end

-- Field-level fx that are not seat modifiers: a move's (or an item's, or a
-- condition's) particles, the ball in flight, the ball rocking on the ground,
-- and the poof a mon materialises out of.
--
-- None of these needs an occupant, and a send-out has none by construction:
-- the seat is empty from the throw until the burst installs the monster. So an
-- entry whose seat is not on the arena is anchored (M.seatAnchor) rather than
-- dropped -- same point placeMons would give that seat, so the arc, the burst
-- and the scale-in that follows all land on one spot. An entry with no usable
-- side is still skipped: a side is what says which half of the field an
-- unoccupied seat is on, and there is no defensible guess.
local function drawFieldFx(layout)
  local gfx = g()
  if not gfx then return end
  for _, e in ipairs(listOf(layout.fx)) do
    local side = type(e) == "table"
      and (e.side == "foe" or e.side == "ally") and e.side or nil
    if side and e.kind == "vfx" then
      pcall(drawVfx, layout, e)
    elseif side and (e.kind == "ball" or e.kind == "wobble" or e.kind == "poof") then
      local seat = seatOf(layout, side, e.seatIndex)
      local x, y = nil, nil
      if seat then
        x, y = seat.x, seat.y
      else
        x, y = M.seatAnchor(side, e.seatIndex, anchorCounts(layout, side))
      end
      if e.kind == "ball" then
        local x0, y0 = ballOrigin(layout, side, e.own == true, e.seatIndex)
        local bx, by, spin = M.fxBallPoint(x0, y0, x, y, e.t)
        pcall(drawPokeball, gfx, bx, by, M.FX_BALL_R, spin, 1)
      elseif e.kind == "wobble" then
        -- On the ground now, so it gets the contact shadow the arc refuses.
        pcall(function()
          gfx.setColor(0, 0, 0, 0.3)
          gfx.ellipse("fill", x, y + M.FX_BALL_R * 1.3,
            M.FX_BALL_R * 1.1, M.FX_BALL_R * 0.4)
          gfx.setColor(1, 1, 1, 1)
        end)
        pcall(drawPokeball, gfx, x, y, M.FX_BALL_R, M.fxWobble(e.t), 1)
      else
        pcall(drawPoof, gfx, x, y, e.t)
      end
    end
  end
end

-- ------- the 3D place under it all (src/Terrain.lua)

-- Where the fight stands, for Terrain.place.  nil until the map is known, so a
-- fight entered a moment before its field loads is not put in a meadow.
function M.terrainContext(game)
  if onGen3() then
    local ctx = M.gen3MapContext()
    if ctx.mapId == nil and ctx.def == nil then return nil end
    local sheet, def = M.gen3TerrainKey(ctx), type(ctx.def) == "table" and ctx.def or {}
    local mt = tonumber(def.mapType)     -- pret MAP_TYPE_*: 1 town, 2 city, 4 underground
    return {
      map = type(ctx.mapId) == "string" and ctx.mapId or def.id, sheet = sheet, kind = M.arenaKindGen3(sheet, ctx),
      town = mt == 1 or mt == 2 or def.kind == "town" or def.kind == "city", cave = mt == 4 or def.kind == "cave",
    }
  end
  local ow = overworldFrom(game or peekGame())
  local map = ow and ow.map
  if type(map) ~= "table" then return nil end
  local def = type(map.def) == "table" and map.def or {}
  local id = type(map.tileset) == "table" and map.tileset.id or def.tileset
  local player = ow.player or map.player
  return {
    map = map.id or def.id, tileset = id, kind = M.arenaKind(id, def),
    town = def.environment == "TOWN", cave = def.environment == "CAVE",
    surfing = type(player) == "table" and player.surfing and true or false,
    hour = type(ow.daytime) == "string" and ow.daytime or ow.tod,
  }
end

-- Make the place ready before the frame's first drawing (building it uses
-- canvases of its own).  A player's own picture for this kind of place, or the
-- option turned off, leaves the arena as `M.load` makes it.
function M.raiseTerrain(gfx, game)
  M.terrainUp = false
  if not (gfx and gfx.newShader and gfx.transformPoint) then return end
  local picture = M.load(mod, game)
  if M.arenaDropIn then return end
  local x0 = gfx.transformPoint(0, 0)
  local x1 = gfx.transformPoint(1, 0)
  local d = gfx.getCanvas() == nil and gfx.getDPIScale and gfx.getDPIScale() or 1
  M.terrainUp = M.Terrain.prepare(gfx, math.abs(x1 - x0) * d, function() return M.terrainContext(game) end,
    function() return picture end)
end

-- The moves now landing, told to the ground.  Every copy of an effect carries
-- the seed it was counted out with, which tells one playing from the next.
function M.markTerrain(layout, now)
  for _, e in ipairs(listOf(layout and layout.fx)) do
    if M.staged(e) and fxT(e.t) >= num(e.hit, 0.42) then
      M.Terrain.land(table.concat({ tostring(e.seed), tostring(e.motif), tostring(e.variant), tostring(e.side), tostring(e.seatIndex), tostring(e.fromSide), tostring(e.fromSeat) }, "|"),
        M.motifSpec(layout, e), now)
    end
  end
end

function M.drawTerrain(gfx, x, y, w, h, layout)
  M.Terrain.Stage.feel(love.timer.getDelta())
  pcall(M.markTerrain, layout, love.timer.getTime())
  if not M.Terrain.draw(love.timer.getTime()) then M.terrainUp = false; return false end
  local over = M.arenaField
  if over then
    pcall(function()
      gfx.setColor(1, 1, 1, 1)
      gfx.draw(over, x, y, 0, w / math.max(1, over:getWidth()), h / math.max(1, over:getHeight()))
    end)
  end
  return true
end

-- The ground is drawn K px beyond every canvas edge so a shake translate never
-- uncovers it. Unconditional, every frame: outsetting only while shaking would
-- rescale the arena image at the first and last frame of every jolt, which
-- reads as a zoom-pop. Seats and fx ride the same transform, or they slide
-- against the dirt.
local function drawArena(game, layout)
  local gfx = g()
  if not gfx then return end
  local K = M.FX_SHAKE + 2
  local ox, oy = -K, -K
  local ow, oh = M.WIDTH + K * 2, M.HEIGHT + K * 2
  local zx, zy = ow / M.WIDTH, oh / M.HEIGHT
  if M.terrainUp and M.drawTerrain(gfx, ox, oy, ow, oh, layout) then return end
  local img = M.load(mod, game) or arenaImage
  if img then
    pcall(function()
      gfx.setColor(1, 1, 1, 1)
      local iw, ih = img:getDimensions()
      local sx = ow / math.max(iw, 1)
      local sy = oh / math.max(ih, 1)
      gfx.draw(img, ox, oy, 0, sx, sy)
    end)
    return
  end
  -- Original two-platform stand-in (same idea as drawPokeball). Used only
  -- when the PNG is missing -- never a ROM plate, never the old sports pitch.
  pcall(function()
    local indoor = false
    pcall(function()
      local ow = peekOverworld()
      local map = ow and ow.map
      local id = (map and map.tileset and map.tileset.id)
        or (map and map.def and map.def.tileset)
      indoor = M.arenaIndoor(id, map and map.def)
    end)
    if indoor then
      gfx.setColor(0.82, 0.70, 0.52, 1)
      gfx.rectangle("fill", ox, oy, ow, 92 * zy)
      gfx.setColor(0.62, 0.28, 0.24, 1)
      gfx.rectangle("fill", ox, oy + 86 * zy, ow, 12 * zy)
      gfx.setColor(0.55, 0.38, 0.22, 1)
      gfx.rectangle("fill", ox, oy + 98 * zy, ow, oh - 98 * zy)
      gfx.setColor(0.40, 0.26, 0.14, 1)
      gfx.rectangle("fill", ox, oy + M.FIELD_BOTTOM * zy, ow, M.MENU_BAND * zy + K)
      gfx.setColor(0.28, 0.16, 0.10, 1)
      gfx.ellipse("fill", ox + (M.MON_COLUMN_FOE + 4) * zx,
        oy + 174 * zy, 90 * zx, 62 * zy)
      gfx.ellipse("fill", ox + (M.MON_COLUMN_ALLY + 4) * zx,
        oy + 196 * zy, 102 * zx, 70 * zy)
      gfx.setColor(0.70, 0.50, 0.30, 1)
      gfx.ellipse("fill", ox + M.MON_COLUMN_FOE * zx,
        oy + 162 * zy, 90 * zx, 72 * zy)
      gfx.ellipse("fill", ox + M.MON_COLUMN_ALLY * zx,
        oy + 188 * zy, 102 * zx, 82 * zy)
    else
      gfx.setColor(0.52, 0.78, 0.90, 1)
      gfx.rectangle("fill", ox, oy, ow, 92 * zy)
      gfx.setColor(0.29, 0.53, 0.34, 1)
      gfx.ellipse("fill", ox + 160 * zx, oy + 86 * zy, 140 * zx, 28 * zy)
      gfx.ellipse("fill", ox + 480 * zx, oy + 88 * zy, 150 * zx, 26 * zy)
      gfx.setColor(0.69, 0.52, 0.31, 1)
      gfx.rectangle("fill", ox, oy + 98 * zy, ow, oh - 98 * zy)
      gfx.setColor(0.46, 0.32, 0.19, 1)
      gfx.rectangle("fill", ox, oy + M.FIELD_BOTTOM * zy, ow, M.MENU_BAND * zy + K)
      gfx.setColor(0.14, 0.32, 0.16, 1)
      gfx.ellipse("fill", ox + (M.MON_COLUMN_FOE + 4) * zx,
        oy + 174 * zy, 90 * zx, 62 * zy)
      gfx.ellipse("fill", ox + (M.MON_COLUMN_ALLY + 4) * zx,
        oy + 196 * zy, 102 * zx, 70 * zy)
      gfx.setColor(0.36, 0.69, 0.32, 1)
      gfx.ellipse("fill", ox + M.MON_COLUMN_FOE * zx,
        oy + 162 * zy, 90 * zx, 72 * zy)
      gfx.ellipse("fill", ox + M.MON_COLUMN_ALLY * zx,
        oy + 188 * zy, 102 * zx, 82 * zy)
    end
    gfx.setColor(1, 1, 1, 1)
  end)
end

-- ------- menu band widgets
--
-- The battlefield's bottom band. These replace the classic 20×6 GB box, which
-- both battles used to re-project into 640×80 (4× horizontally against 1.67×
-- vertically — the stretch the owner review called out). The classic 160×144
-- and Gen2 paths keep their GB chrome; only the battlefield path calls these.
--
-- Every widget draws inside MENU_BAND and nowhere else, is pcall-safe, and
-- no-ops without love.graphics. `opts.x/y/w/h` box a widget into part of the
-- band (a caller showing a message and a command grid at once), and default
-- to the whole band inset by the margins below.
--
-- Each widget returns true only when it actually painted, and false when it
-- bailed (no love.graphics, nothing to draw, a box too small) or when its
-- internal pcall caught a throw. Callers gate their GB-chrome fallback on
-- that: without a signal a widget that failed mid-body left an empty band
-- with the fallback never firing, which reads as the battle having frozen.

M.BAND_MARGIN_X = 10
M.BAND_MARGIN_Y = 4
-- Row height is derived, not fixed: the band is 80px and a title eats 12 of
-- them, so pinning a height would cost the fifth row on a bare list or the
-- fourth on a titled one. Floor 12 / ceiling 15 around FONT_SECONDARY.
local LIST_ROW_MIN = 12
local LIST_ROW_MAX = 15
local LIST_TITLE_H = 12
local LIST_PAD_X = 8
local LIST_PAD_Y = 4
-- The gutter between a row's `tag` column and its `right` column. Wide enough
-- that ELECTRIC and 25/25 read as two figures rather than one run-on string.
local LIST_TAG_GAP = 10

-- The rect a band widget draws into, clamped to MENU_BAND so an opts override
-- can never paint over the field.
function M.bandRect(opts)
  opts = type(opts) == "table" and opts or {}
  local x = num(opts.x, M.BAND_MARGIN_X)
  local y = num(opts.y, M.FIELD_BOTTOM + M.BAND_MARGIN_Y)
  local w = num(opts.w, M.WIDTH - M.BAND_MARGIN_X * 2)
  local h = num(opts.h, M.MENU_BAND - M.BAND_MARGIN_Y * 2)
  y = clamp(y, M.FIELD_BOTTOM, M.HEIGHT)
  h = clamp(h, 1, M.HEIGHT - y)
  x = clamp(x, 0, M.WIDTH)
  w = clamp(w, 1, M.WIDTH - x)
  return x, y, w, h
end

-- Optional: one scrim over the whole band before the widgets go down. The
-- arena art runs edge to edge, so a caller that wants the band to read as
-- chrome rather than as panels floating on grass calls this once — once,
-- because two widgets each painting their own scrim would double-darken it.
function M.drawBandBackdrop()
  local gfx = g()
  if not gfx then return end
  pcall(function()
    gfx.setColor(0.03, 0.04, 0.06, 0.55)
    gfx.rectangle("fill", 0, M.FIELD_BOTTOM, M.WIDTH, M.MENU_BAND)
    setColor(gfx, PANEL_LINE)
    gfx.rectangle("fill", 0, M.FIELD_BOTTOM, M.WIDTH, 1)
    gfx.setColor(1, 1, 1, 1)
  end)
end

-- The battle line. Two lines at most; a third would not fit the band, and the
-- caller's message queue is what splits long text anyway.
-- opts.hint == false drops the continue triangle (a line nothing waits on).
function M.drawMessagePanel(text, opts)
  local gfx = g()
  if not gfx then return false end
  local x, y, w, h = M.bandRect(opts)
  opts = type(opts) == "table" and opts or {}
  -- `ok` only, never pcall's error string as a second return: a caller
  -- forwarding this into another call must not get a stray extra argument.
  local ok = pcall(function()
    panel(gfx, x, y, w, h)
    withFont(gfx, M.FONT_MESSAGE, function(font)
      local pad = 12
      local lines = wrapLines(font, text, w - pad * 2, 2)
      local lh = heightWith(font)
      local total = math.max(1, #lines) * lh + (#lines > 1 and 2 or 0)
      local ty = y + math.floor((h - total) / 2)
      setColor(gfx, TEXT_ON)
      for i, line in ipairs(lines) do
        gfx.print(line, x + pad, ty + (i - 1) * (lh + 2))
      end
      if opts.hint ~= false and #lines > 0 then
        drawTriangle(gfx, x + w - 16, y + h - 12, 4, "down", TEXT_MUTED)
      end
    end)
    gfx.setColor(1, 1, 1, 1)
  end)
  return ok
end

-- How many columns drawCommandGrid lays `n` items out in, for the same rect
-- `opts` describes. Exported because the cursor has to agree with the paint:
-- a left/right press that assumes four across while the band actually drew
-- 2×2 walks the highlight onto a slab that is not next to the one it left.
-- drawCommandGrid calls this too, so the two can never drift apart — one
-- definition, and every caller reads it rather than restating the rule.
-- Zero items means zero columns (nothing is laid out); the widget bails there.
function M.bandGridCols(n, opts)
  n = math.floor(num(n, 0))
  if n <= 0 then return 0 end
  local _, _, w = M.bandRect(opts)
  return (w >= 420 and n <= 4) and n or 2
end

-- FIGHT / PKMN / ITEM / RUN. Four across while the band is full width: 2×2
-- over the 620×72 band makes 307×33 slabs that read as list rows, not buttons,
-- where 150×72 is a button shape. A caller that boxes the grid into a narrower
-- slot falls back to two columns, where 4-across would be too tight to label.
-- `cursor` is the 1-based highlighted item; items are { label, disabled? }.
function M.drawCommandGrid(items, cursor, opts)
  local gfx = g()
  if not gfx then return false end
  items = listOf(items)
  local n = #items
  if n == 0 then return false end
  local x, y, w, h = M.bandRect(opts)
  cursor = math.floor(num(cursor, 0))
  -- Same opts, same rect, same rule as any caller's navigation asks for.
  local cols = M.bandGridCols(n, opts)
  if cols < 1 then return false end
  local rows = math.ceil(n / cols)
  local gap = 6
  local bw = math.floor((w - gap * (cols - 1)) / cols)
  local bh = math.floor((h - gap * (rows - 1)) / rows)
  if bw < 8 or bh < 8 then return false end
  local ok = pcall(function()
    withFont(gfx, M.FONT_PRIMARY, function(font)
      for i, item in ipairs(items) do
        local col = (i - 1) % cols
        local row = math.floor((i - 1) / cols)
        local bx = x + col * (bw + gap)
        local by = y + row * (bh + gap)
        local label = item
        local dim = false
        if type(item) == "table" then
          label = item.label
          dim = item.disabled and true or false
        end
        label = fitLine(font, tostring(label or ""), bw - 10)
        -- A disabled item still shows the cursor when it is on it: the caller
        -- decides what a press does, and a vanished cursor reads as a freeze.
        local hot = (i == cursor)
        panel(gfx, bx, by, bw, bh, hot)
        setColor(gfx, dim and TEXT_DIM or TEXT_ON)
        gfx.print(label,
          bx + math.floor((bw - widthWith(font, label)) / 2),
          by + math.floor((bh - heightWith(font)) / 2))
      end
    end)
    gfx.setColor(1, 1, 1, 1)
  end)
  return ok
end

-- ------- the POKeMON panel's front-pic gutter

-- The same battle FRONT pic the arena draws for a monster, minimized into the
-- left of a list panel. A party list is a list of monsters and nothing on it
-- said which one; the arena already has the art, so the panel borrows it
-- rather than inventing a second, differently-posed portrait.
--
-- LIST_PREVIEW is MON_DRAW -- the field's own box -- so "minimized" is a
-- scale-down of the field sprite and nothing else. LIST_PREVIEW_FOOT is the
-- room the contact shadow needs under it, and LIST_PREVIEW_MIN_W is the row
-- width below which the gutter is dropped whole: a caller that boxes the list
-- into part of the band gets its rows back rather than a portrait with no
-- room left to name it.
M.LIST_PREVIEW = M.MON_DRAW
local LIST_PREVIEW_FOOT = 6
local LIST_PREVIEW_GAP = 8
local LIST_PREVIEW_MIN_W = 220

-- Where that gutter sits, and what the rows get once it is taken out, for the
-- same rect `opts` describes. Pure and exported: the mod suite runs headless
-- (no love.graphics, so nothing below can be asserted by drawing), and this is
-- the half of the widget that can be. `nil` means "no gutter" -- the caller
-- then draws the list full width, exactly as it did before.
function M.listPreviewRect(opts)
  local x, y, w, h = M.bandRect(opts)
  local size = math.min(M.LIST_PREVIEW, h - LIST_PAD_Y * 2 - LIST_PREVIEW_FOOT)
  if size < 24 then return nil end
  local contentX = x + LIST_PAD_X + size + LIST_PREVIEW_GAP
  local contentW = w - (contentX - x)
  if contentW < LIST_PREVIEW_MIN_W then return nil end
  return {
    x = x + LIST_PAD_X,
    y = y + LIST_PAD_Y,
    size = size,
    contentX = contentX,
    contentW = contentW,
  }
end

-- Does this row list want the gutter at all? Asked of the whole list, never of
-- the highlighted row alone: reserving it per row would slide every label
-- sideways the moment the cursor passed a monster whose front pic did not
-- resolve, which reads as the panel twitching rather than as missing art.
local function rowsWantPreview(rows)
  for _, row in ipairs(rows) do
    if type(row) == "table" and (row.front ~= nil or row.icon ~= nil) then
      return true
    end
  end
  return false
end

-- The minimized pic itself. Same sources and same order as a field seat --
-- `front` first, the 16xN bag sheet cropped as the last resort -- and the same
-- scale and mirror rules, because monDrawParams owns both. It faces right, the
-- way the ally side of the arena does, so it looks into the rows beside it.
--
-- Its own pcall: a sprite that throws mid-blit costs the portrait, never the
-- menu around it. The caller's pcall would have failed the whole widget and
-- sent a live fight to the GB chrome over a decoration.
local function drawListPreview(gfx, row, rect, facing)
  local g3 = onGen3()
  local img = resolveDrawable(row.front)
  local fromIcon = false
  local icon3Quad = nil
  if not img then
    if g3 then
      -- The cart's two-frame bob, on the wall clock: the band has no frame
      -- counter of its own.
      local t = 0
      pcall(function() t = love.timer.getTime() * 60 end)
      img, icon3Quad = M.gen3IconFrame(row.icon, M.gen3IconBob(t))
    else
      img = resolveDrawable(row.icon)
    end
    fromIcon = img ~= nil
  end
  if not img then return end
  if facing ~= "left" then facing = "right" end
  local alpha = row.dim and 0.4 or 1
  pcall(function()
    if img.setFilter then
      pcall(function() img:setFilter("nearest", "nearest") end)
    end
    local iw, ih = img:getDimensions()
    local quad = nil
    if fromIcon then
      if g3 then quad = icon3Quad else quad = iconFrameQuad(img) end
    end
    local cx = rect.x + rect.size / 2
    local p = M.monDrawParams({ drawW = rect.size, facing = facing }, iw, ih,
      { x = cx, y = rect.y, iconFrame = quad ~= nil,
        integer = g3 or nil, iconSize = (g3 and quad ~= nil) and 32 or nil })
    if p.scale <= 0 or p.h <= 0 then return end
    -- Centred in the box, not feet-anchored to a seat centre: the band has no
    -- ground line for the pic to stand on. Only the y monDrawParams computed
    -- is replaced -- its scale, its flip and its horizontal anchor are the
    -- parts that make this the same sprite the field draws.
    local ty = rect.y + math.floor((rect.size - p.h) / 2)
    local feet = ty + p.h
    if g3 and not fromIcon then
      -- A GBA pic's art is not centred in its cell: centre the art itself, and
      -- put the contact shadow under its feet rather than under the cell.
      local b = M.picBounds(img)
      if b then
        local artMid = (b.top + b.bottom + 1) / 2 * p.sy
        ty = math.floor(rect.y + rect.size / 2 - artMid)
        feet = ty + (b.bottom + 1) * p.sy
      end
    end
    drawMonShadow(gfx, cx, feet - 2, p.w, alpha)
    gfx.setColor(1, 1, 1, alpha)
    if quad then
      gfx.draw(img, quad, p.x, ty, 0, p.sx, p.sy)
    else
      gfx.draw(img, p.x, ty, 0, p.sx, p.sy)
    end
    gfx.setColor(1, 1, 1, 1)
  end)
end

-- Moves / items / party: a scrolling list of
-- { label, tag?, right?, dim?, front? }.
--
-- `right` is right-aligned against the row's right edge in the secondary
-- colour (PP "12/15", HP, a count); `tag` is a second right-aligned column
-- just left of it, drawn a size smaller (a move's type). Both are laid out as
-- columns across the visible rows, so they line up down the list. opts.title
-- prints a small header, opts.visible overrides the row count.
--
-- A row that carries `front` (or `icon`) makes this a POKeMON panel: the list
-- indents past a left gutter and the highlighted row's monster is drawn in it,
-- minimized, from the same art the arena uses. opts.preview == false declines
-- the gutter; opts.previewFacing overrides which way the pic looks.
--
-- The row rect is what everything inside a row measures against, gutter or no
-- gutter -- so "the row's right edge" is the panel's own edge on every list
-- that reserves no portrait, which is every list that is not a party.
function M.drawListPanel(rows, cursor, opts)
  local gfx = g()
  if not gfx then return false end
  rows = listOf(rows)
  opts = type(opts) == "table" and opts or {}
  local x, y, w, h = M.bandRect(opts)
  local pad = LIST_PAD_X
  -- The panel keeps x/w; the ROWS get lx/lw, which is the whole indent. The
  -- gutter is inside the panel, so its backdrop must still span the full rect.
  local preview = nil
  if opts.preview ~= false and rowsWantPreview(rows) then
    preview = M.listPreviewRect(opts)
  end
  local lx = preview and preview.contentX or x
  local lw = preview and preview.contentW or w
  local title = nil
  if type(opts.title) == "string" and opts.title ~= "" then title = opts.title end
  local top = y + LIST_PAD_Y + (title and LIST_TITLE_H or 0)
  local avail = h - LIST_PAD_Y * 2 - (title and LIST_TITLE_H or 0)
  local visible = clamp(math.floor(avail / LIST_ROW_MIN), 1, 5)
  if opts.visible then
    visible = clamp(math.floor(num(opts.visible, visible)), 1, visible)
  end
  local rowH = clamp(math.floor(avail / visible), LIST_ROW_MIN, LIST_ROW_MAX)
  local count = #rows
  cursor = clamp(math.floor(num(cursor, 1)), 1, math.max(1, count))
  local first = 1
  if cursor > visible then first = cursor - visible + 1 end
  first = math.min(first, math.max(1, count - visible + 1))

  -- An empty row list is still a success: the panel and its title are what a
  -- "no moves left" list is supposed to show, so it must not trip a fallback.
  local ok = pcall(function()
    panel(gfx, x, y, w, h)
    if preview then
      -- A hairline between the portrait and the rows, so the indent reads as
      -- a gutter rather than as a list that lost its left margin.
      setColor(gfx, PANEL_LINE)
      gfx.rectangle("fill", preview.contentX - math.floor(LIST_PREVIEW_GAP / 2),
        y + LIST_PAD_Y, 1, h - LIST_PAD_Y * 2)
      local shown = rows[cursor]
      if type(shown) == "table" then
        drawListPreview(gfx, shown, preview, opts.previewFacing)
      end
    end
    if title then
      withFont(gfx, M.FONT_MICRO, function(micro)
        setColor(gfx, TEXT_MUTED)
        gfx.print(tostring(title):upper(), lx + pad + 2, y + LIST_PAD_Y - 1)
      end)
    end
    withFont(gfx, M.FONT_SECONDARY, function(font)
      local th = heightWith(font)
      -- Two right-hand columns, both measured before anything paints.
      -- `right` (PP, HP, a count) keeps the panel edge it always had; `tag` --
      -- a move's type -- takes a column of its own to the left of it. Measured
      -- once across the visible rows rather than per row, so each reads as a
      -- column down the panel instead of stepping in and out with whatever
      -- that row's own text happens to measure.
      local micro = uiFont(M.FONT_MICRO)
      local rightCol, tagCol = 0, 0
      for slot = 0, visible - 1 do
        local row = rows[first + slot]
        if type(row) == "table" then
          if row.right ~= nil and tostring(row.right) ~= "" then
            rightCol = math.max(rightCol, widthWith(font, tostring(row.right)))
          end
          if row.tag ~= nil and tostring(row.tag) ~= "" then
            tagCol = math.max(tagCol, widthWith(micro, tostring(row.tag)))
          end
        end
      end
      local rightEdge = lx + lw - pad
      local tagRight = rightEdge - rightCol - (rightCol > 0 and LIST_TAG_GAP or 0)
      -- What a label may not paint into. A list with no tag on any row
      -- reserves exactly what the right column always reserved, so every
      -- untagged panel is laid out where it always was.
      local reserve = (rightCol > 0) and (rightCol + 8) or 0
      if tagCol > 0 then reserve = reserve + tagCol + LIST_TAG_GAP end
      for slot = 0, visible - 1 do
        local row = rows[first + slot]
        if row then
          local ry = top + slot * rowH
          local label = row
          local right, dim = nil, false
          if type(row) == "table" then
            label = row.label
            right = row.right
            dim = row.dim and true or false
          end
          local hot = (first + slot) == cursor
          if hot then
            gfx.setColor(1, 1, 1, 0.10)
            gfx.rectangle("fill", lx + pad - 2, ry - 1, lw - pad * 2 + 4,
              rowH, 2, 2)
            setColor(gfx, PANEL_LINE_HOT)
            gfx.rectangle("fill", lx + pad - 2, ry, 2, rowH - 2)
          end
          local ty = ry + math.floor((rowH - th) / 2)
          if right ~= nil and tostring(right) ~= "" then
            right = tostring(right)
            setColor(gfx, dim and TEXT_DIM or TEXT_MUTED)
            gfx.print(right, rightEdge - widthWith(font, right), ty)
          end
          setColor(gfx, dim and TEXT_DIM or (hot and TEXT_ON or TEXT_MUTED))
          gfx.print(fitLine(font, tostring(label or ""),
            lw - pad * 2 - reserve - 6), lx + pad + 4, ty)
        end
      end
      -- The tag column, in the micro face the title already uses: smaller than
      -- the row so a move's type reads as a note about the row rather than a
      -- second name for it. One pass, so the face changes once per panel.
      if tagCol > 0 then
        withFont(gfx, M.FONT_MICRO, function(mfont)
          local mh = heightWith(mfont)
          for slot = 0, visible - 1 do
            local row = rows[first + slot]
            local tag = (type(row) == "table") and row.tag or nil
            if tag ~= nil and tostring(tag) ~= "" then
              tag = tostring(tag)
              setColor(gfx, row.dim and TEXT_DIM or TEXT_MUTED)
              gfx.print(tag, tagRight - widthWith(mfont, tag),
                top + slot * rowH + math.floor((rowH - mh) / 2))
            end
          end
        end)
      end
      -- Scroll thumb, only when there is something off-panel.
      if count > visible then
        local trackH = visible * rowH
        local thumbH = math.max(6, trackH * visible / count)
        local span = trackH - thumbH
        local at = (count > visible) and ((first - 1) / (count - visible)) or 0
        gfx.setColor(1, 1, 1, 0.10)
        gfx.rectangle("fill", lx + lw - pad + 1, top, 2, trackH, 1, 1)
        gfx.setColor(1, 1, 1, 0.45)
        gfx.rectangle("fill", lx + lw - pad + 1, top + span * at, 2, thumbH, 1, 1)
      end
    end)
    gfx.setColor(1, 1, 1, 1)
  end)
  return ok
end

-- battle: screen state (unused for pure layout; reserved for callers).
-- ctx: layout context (see plan).
-- eng: optional engine bag (Font, Sprites, SpriteRenderer, …).
function M.draw(battle, ctx, eng)
  pcall(function()
    local drawGame = (battle and battle.game) or (eng and eng.game)
    if not M.enabled(drawGame) then
      return
    end
    -- Once per frame, not once per human: `Gen.generation` allocates a closure
    -- per `pcall` it makes, and the answer cannot change inside a frame.
    local okGen, drawGen = pcall(Gen.generation, drawGame)
    local drawGen2 = okGen and drawGen == 2
    local drawGen3 = okGen and drawGen == 3
    local layout = M.layout(ctx)
    local hasFx = #layout.fx > 0
    local gfx = g()

    -- Shake offsets the whole field layer (ground, humans, mons, plates) but
    -- never the menu band, which the battle screen draws after this returns.
    local shakeX, shakeY = 0, 0
    if hasFx then shakeX, shakeY = M.fxFieldShake(layout.fx) end
    local shaking = shakeX ~= 0 or shakeY ~= 0
    local pushed = false
    if shaking and gfx and gfx.push and gfx.translate then
      pushed = pcall(gfx.push)
      if pushed then pcall(gfx.translate, shakeX, shakeY) end
    end

    pcall(M.raiseTerrain, gfx, drawGame)

    -- One pcall around the field layer so the pop below always runs: a leaked
    -- translate would drag the menu band the battle screen draws next.
    pcall(function()
      -- With a move playing, everything down to the next `playStage` lands in
      -- the 3D stage's picture of the field instead of on the screen.
      layout.staged = M.openStage(gfx, layout, shakeX, shakeY)
      drawArena(drawGame, layout)
      if hasFx and not layout.staged then pcall(M.drawMoveBackdrops, layout) end

      for _, h in ipairs(layout.humans) do
        if drawGen3 then
          pcall(G3.drawHuman, h)
        else
          pcall(drawHuman, h, layout.frame, eng, drawGame, drawGen2)
        end
      end
      local function drawMons()
        for _, mon in ipairs(layout.mons) do
          pcall(drawMonIcon, mon, layout.frame,
            hasFx and M.fxSeat(layout.fx, mon.side, mon.seatIndex) or nil,
            drawGen3)
        end
      end
      drawMons()
      if layout.evolveCenter then
        local evo = layout.evolveCenter
        pcall(drawMonIcon, {
          x = evo.x,
          y = evo.y,
          front = evo.front,
          drawW = evo.drawW,
          drawH = evo.drawH,
        }, layout.frame, {
          dx = 0, dy = 0, alpha = 1, scale = 1,
          flash = evo.flash, hidden = false,
        }, drawGen3)
      end
      -- Balls / poofs sit above the mons (a ball occludes the seat it lands
      -- on) but under the HUD, which never yields the field.
      if hasFx then pcall(drawFieldFx, layout) end
      if layout.staged then
        local missed = M.playStage(layout, drawMons)
        layout.staged = false
        for _, e in ipairs(missed) do pcall(drawVfx, layout, e) end
      end
      -- The weather, over the field and under the HUD, the order the cart
      -- layers its own rain and sandstorm in: Gen 3's `weather` events, and
      -- Gold's RAIN DANCE / SUNNY DAY / SANDSTORM, read off the referee's
      -- lines (MediatedBattle.weatherOfLine2).  Red has none to state.
      if (drawGen3 or drawGen2) and layout.weather then
        pcall(M.drawWeather, layout.weather, 0, M.FIELD_TOP, M.WIDTH,
          M.FIELD_HEIGHT, layout.frame, 1)
      end
      for _, plate in ipairs(layout.plates) do
        -- A seat's own HUD shake (ENEMY_HUD_SHAKE_ANIM) moves its plate alone.
        local hud = hasFx and plate.mon
          and M.fxPlateShake(layout.fx, plate.side, plate.mon.seatIndex) or 0
        if hud ~= 0 then
          local moved = {}
          for k, v in pairs(plate) do moved[k] = v end
          moved.x = plate.x + hud
          pcall(drawPlate, moved)
        else
          pcall(drawPlate, plate)
        end
      end
      -- After the plates and before the pointer: the chips sit in the two
      -- corners the plates never reach, so the order between those two is free
      -- -- but the target card is clamped toward canvas centre and CAN land on
      -- a chip, and while somebody is choosing a target the card is the thing
      -- they are reading.
      for _, chip in ipairs(layout.rosters) do
        pcall(drawRoster, chip)
      end
      if layout.arrow then
        pcall(drawArrow, layout.arrow)
      end
      if layout.card then
        pcall(drawCard, layout.card, eng)
      end
      for _, b in ipairs(layout.bubbles) do
        pcall(drawBubble, b)
      end
    end)
    if pushed and gfx and gfx.pop then pcall(gfx.pop) end
  end)
end

return M
