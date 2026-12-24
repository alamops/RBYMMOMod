-- Which signature effect a move wears, and how long it takes.
--
-- src/Vfx.lua answers what a move is made of (its style, its colours, where it
-- lands).  This answers what *happens*: a punch is a fist, a claw is three
-- gashes, a beam charges before it fires.  src/MoveArt.lua draws the answer.
--
-- **Read off the move, never listed.**  There is no table of moves here, and
-- there must not be one: a move mod's moves are not ours to ship a list of, and
-- a list would miss the next mod's.  A motif comes from the ordinary English
-- words in the move's own id at runtime (…_PUNCH, …BEAM, …_STORM), then from
-- what the move does (`extra`, src/MoveExtra.lua), then from its type and
-- power.  So every move resolves, one nobody has seen included.
--
-- Pure: no love, no engine, no clock.

local need = ...

local M = {}

local floor = math.floor

-- ------- the vocabulary
--
-- `hit`     something lands on the target       (needs power)
-- `gesture` aimed at the target, no damage      (power 0)
-- `own`     on the user itself                  (delivery `self`)
-- `field`   the whole arena, no damage
M.KINDS = {
  punch = "hit", kick = "hit", claw = "hit", slash = "hit", bite = "hit",
  drill = "hit", whip = "hit", wing = "hit", slam = "hit", rush = "hit",
  beam = "hit", orb = "hit", pulse = "hit", stream = "hit", bolt = "hit",
  storm = "hit", fall = "hit", pillar = "hit", darts = "hit", quake = "hit",
  tide = "hit", bloom = "hit", nova = "hit", drain = "hit", hex = "hit",
  mind = "hit", light = "hit",
  weaken = "gesture", sound = "gesture", gaze = "gesture", powder = "gesture",
  charm = "gesture", snare = "gesture",
  shield = "own", aura = "own", heal = "own",
  terrain = "field",
}

local function words(motif, list, into)
  for word in list:gmatch("%S+") do into[word] = motif end
end

-- Whole words of a damaging move's id.
local HIT = {}
words("punch", "PUNCH FIST FISTS UPPERCUT JAB PALM KNUCKLE COMBAT ARM POUND SLAP CHOP SMACK HAND HANDS", HIT)
words("kick", "KICK KICKS STOMP AXEL HEEL LEG FOOT", HIT)
words("claw", "CLAW CLAWS SCRATCH SWIPE SWIPES REND TALON", HIT)
words("slash", "SLASH CUT CUTTER BLADE BLADES SWORD SWORDS SCISSOR EDGE AXE CLEAVE RAZOR CROSS", HIT)
words("bite", "BITE FANG FANGS CRUNCH JAW JAWS CLAMP CHOMP", HIT)
words("drill", "DRILL HORN PECK LANCE SPEAR STING STINGER LUNGE BEAK HORNS CORKSCREW SPIN THRUST", HIT)
words("whip", "WHIP LASH TAIL VINE LARIAT TONGUE LICK WRAP BIND CONSTRICT SHACKLE KNOT", HIT)
words("wing", "WING WINGS BIRD ACROBATICS PLUCK AERIAL GLIDE AIRSTREAM FEATHER", HIT)
words("slam", "SLAM STAMP PRESS HAMMER SMASH CRUSH IMPACT BODY BASH HEADBUTT CLUB TOSS THROW ROLLER ANCHOR TANTRUM", HIT)
words("rush", "TACKLE RUSH CHARGE DASH SPEED DOWN CRASH BLITZ TURN WHEEL JET ASSAULT STRUGGLE PURSUIT FEINT TORQUE DIVE STEP SNEAK", HIT)
words("beam", "BEAM LASER CANNON RAY OVERDRIVE", HIT)
words("orb", "BALL SPHERE ORB BOMB ZAP SHOT EGG ENERGY", HIT)
words("pulse", "PULSE VOICE SOUND BOOM ROAR SONG NOISE BUZZ SONIC SNARL SHOCK ARIA CHATTER UPROAR SCALES DRUM ROUND", HIT)
words("stream", "BREATH GUN PUMP SPRAY FLAMETHROWER SCALD EMBER STEAM BUBBLE SPIT SLUDGE ACID SMOG GAS FLAME INCINERATE WIND", HIT)
words("bolt", "THUNDER BOLT LIGHTNING THUNDERBOLT JUDGMENT VOLT VOLTAGE THUNDEROUS", HIT)
words("storm", "STORM HURRICANE TORNADO TWISTER BLIZZARD WHIRLPOOL CYCLONE VORTEX GUST GALE MAELSTROM SWIRL TEMPEST WHIRLWIND", HIT)
words("fall", "METEOR COMET SLIDE AVALANCHE TOMB STAR STARS ROCKFALL WRECKER DOWNPOUR HAIL STONES ROCK SWIFT RAIN HAILSTORM", HIT)
words("pillar", "ERUPTION SPOUT GEYSER PLEDGE PILLAR INFERNO PLUME WRATH ASCENT TORCH RISE FIRE", HIT)
words("darts", "NEEDLE SPIKE SPIKES CANNONADE MISSILE BARRAGE SHARD ARROW ARROWS DART DARTS SHURIKEN SEED ICICLE BULLET BARB VOLLEY", HIT)
words("quake", "QUAKE EARTHQUAKE MAGNITUDE FISSURE EARTH TREMOR BULLDOZE LAND LANDS TECTONIC PRECIPICE", HIT)
words("tide", "SURF WAVE WAVES TIDE TSUNAMI DELUGE WATERFALL WATER", HIT)
words("bloom", "PETAL FLOWER BLOSSOM BLOOM LEAF OVERGROWTH PLANT FLEUR SPORE HONEY", HIT)
words("nova", "EXPLOSION BLAST BURST DESTRUCT SUPERNOVA BURN BURNS OVERHEAT FLARE DETONATE BLOWN FLAMES", HIT)
words("drain", "DRAIN ABSORB LEECH DRAINING LIFE KISS EATER", HIT)
words("hex", "HEX CURSE SHADOW NIGHT NIGHTMARE SPIRIT PHANTOM SHADE GRUDGE WICKED RUIN MALICE DARKNESS HOLE", HIT)
words("mind", "PSYCHIC CONFUSION MIND PSYCH DREAM EXTRASENSORY SIGHT MIRACLE PSYCHO MADNESS FORCE", HIT)
words("light", "MOON GLEAM LIGHT FLASH LUSTER SPARKLE TWINKLE LUNAR AURORA GEM GLOW SUN PRISMATIC PHOTON", HIT)

-- Says only that something lands: used when no other word says how.
local WEAK = {}
words("rush", "ATTACK STRIKE", WEAK)

-- The same nouns when an id runs two words together (FLAMETHROWER,
-- DOUBLESLAP, PINMISSILE): the end of a compound is what the thing is.
-- Tried in this order.
local HIT_TAIL = {
  { "HAMMER", "slam" }, { "THROWER", "stream" }, { "BREATH", "stream" },
  { "MISSILE", "darts" }, { "NEEDLE", "darts" }, { "CANNON", "beam" },
  { "STORM", "storm" }, { "QUAKE", "quake" }, { "PUNCH", "punch" },
  { "SLASH", "slash" }, { "BLADE", "slash" }, { "BLAST", "nova" },
  { "BURST", "nova" }, { "PULSE", "pulse" }, { "SHOCK", "pulse" },
  { "SPIKE", "darts" }, { "CLAW", "claw" }, { "FANG", "bite" },
  { "KICK", "kick" }, { "SLAP", "punch" }, { "CHOP", "punch" },
  { "BEAM", "beam" }, { "BALL", "orb" }, { "BOMB", "orb" },
  { "BOLT", "bolt" }, { "WAVE", "tide" }, { "FALL", "fall" },
  { "HORN", "drill" }, { "TAIL", "whip" }, { "WHIP", "whip" },
  { "WING", "wing" }, { "BOOM", "pulse" }, { "FIRE", "pillar" },
  { "BITE", "bite" }, { "SLAM", "slam" }, { "RUSH", "rush" },
}

local GESTURE_TAIL = { { "POWDER", "powder" } }

-- ...unless it starts with something in the sky, which says more.
local HIT_HEAD = { { "MOON", "light" }, { "STAR", "fall" } }

-- What the cart's own effect says, for a name that says nothing: Red's and
-- Gold's effect names by the words in them, Gen 3's by pret's EFFECT_* number
-- (public constants, as src/Vfx.lua's shape tables are).
local EFFECT_WORDS = {
  { "OHKO", "ohko" }, { "EXPLODE", "nova" }, { "SELFDESTRUCT", "nova" },
  { "DRAIN", "drain" }, { "LEECH_HIT", "drain" }, { "DREAM_EATER", "drain" },
  { "TWO_TO_FIVE", "multi" }, { "MULTI_HIT", "multi" }, { "TRIPLE_KICK", "triple" },
  { "TWICE", "twice" }, { "DOUBLE_HIT", "twice" }, { "TWINEEDLE", "twice" },
}
local EFFECT_NUMBERS = {
  [38] = "ohko", [7] = "nova", [3] = "drain", [8] = "drain",
  [29] = "multi", [104] = "triple", [44] = "twice", [77] = "twice",
}
local STRIKES = { multi = 3, triple = 3, twice = 2 }

local function effectHint(effect)
  if type(effect) == "number" then return EFFECT_NUMBERS[effect] end
  if type(effect) ~= "string" then return nil end
  for _, row in ipairs(EFFECT_WORDS) do
    if effect:find(row[1], 1, true) then return row[2] end
  end
  return nil
end

-- What a move that deals no damage does, when it is aimed at somebody.
local GESTURE = {}
words("sound", "SING SONG GROWL ROAR SCREECH SOUND WHISTLE VOICE NOBLE SUPERSONIC CHANT YAWN HOWL LULLABY WAIL CONFIDE", GESTURE)
words("gaze", "GLARE LEER LOOK EYE EYES FACE HYPNOSIS READER SIGHT FORESIGHT KINESIS STARE FLASH RAY", GESTURE)
words("powder", "POWDER SPORE SMOKESCREEN GAS SAND SMOG COTTON SCENT DUST SMOKE", GESTURE)
words("charm", "KISS CHARM ATTRACT CAPTIVATE TEARS TICKLE FLATTER DANCE SWEET", GESTURE)
words("snare", "WEB STRING THREAD BLOCK SPIKES SEED TRAP LOCK TORMENT TAUNT DISABLE ENCORE EMBARGO WHIRLWIND ROCK", GESTURE)

-- ...and when it is the user's own.
local OWN = {}
words("shield", "SHIELD GUARD PROTECT WALL SCREEN BARRIER DEFENSE REFLECT ARMOR DETECT ENDURE SAFEGUARD COAT HARDEN WITHDRAW BUNKER SHELTER CURL VEIL SUBSTITUTE OBSTRUCT DEFEND", OWN)
words("heal", "HEAL RECOVER REST ROOST WISH MOONLIGHT SYNTHESIS DRINK HEALING AROMATHERAPY REFRESH BLESSING SUN SWALLOW", OWN)

local FIELD = {}
words("terrain", "TERRAIN ROOM GRAVITY SPORT DAY RAIN HAIL SANDSTORM TAILWIND HAZE MIST", FIELD)

-- A damaging move whose name says nothing: its type and whether that type is
-- fired or swung.  Several each, so two of a type need not match; the move's
-- own number picks.
local TYPE_HIT = {
  NORMAL   = { "rush", "slam", "pulse" }, FIGHTING = { "punch", "kick", "slam" },
  FLYING   = { "wing", "storm" },         POISON   = { "stream", "orb" },
  GROUND   = { "quake", "pillar" },       ROCK     = { "fall", "slam" },
  BUG      = { "darts", "slash" },        GHOST    = { "hex", "orb" },
  STEEL    = { "slash", "slam" },         FIRE     = { "pillar", "stream", "nova" },
  WATER    = { "tide", "stream" },        GRASS    = { "bloom", "darts" },
  ELECTRIC = { "bolt", "orb" },           PSYCHIC  = { "mind", "pulse" },
  ICE      = { "darts", "storm" },        DRAGON   = { "pulse", "stream", "nova" },
  DARK     = { "hex", "slash" },          FAIRY    = { "light", "bloom" },
}
-- Struck rather than fired, when the caller knows the move is physical.
local PHYSICAL = { "rush", "slam", "slash" }

-- An element named in the id, for a move whose type nobody here can read: a
-- partner's mod move reaches a copy without the mod as its id alone.
local ELEMENT = {}
words("FIRE", "FIRE FLAME FLARE BURN BURNING BLAZE INFERNO MAGMA LAVA HEAT PYRO EMBER SCORCHING", ELEMENT)
words("WATER", "WATER AQUA HYDRO SURF BUBBLE BRINE RAIN TIDE WAVE", ELEMENT)
words("GRASS", "GRASS LEAF PETAL VINE SEED FLOWER WOOD BLOOM BRANCH", ELEMENT)
words("ELECTRIC", "THUNDER VOLT ELECTRO ELECTRIC BOLT ZAP LIGHTNING PLASMA", ELEMENT)
words("ICE", "ICE ICY FROST ICICLE FREEZE FREEZING SNOW GLACIAL BLIZZARD", ELEMENT)
words("ROCK", "ROCK STONE METEOR", ELEMENT)
words("GROUND", "MUD EARTH SAND SANDS GROUND", ELEMENT)
words("GHOST", "SHADOW GHOST PHANTOM SPIRIT HEX SPECTRAL ASTRAL", ELEMENT)
words("DARK", "DARK NIGHT WICKED FOUL SINISTER", ELEMENT)
words("PSYCHIC", "PSYCHIC PSYCHO MIND ZEN PSYCHE ESPER", ELEMENT)
words("DRAGON", "DRAGON DRAKE WYRM", ELEMENT)
words("STEEL", "IRON STEEL METAL GEAR", ELEMENT)
words("FAIRY", "FAIRY MOON GLEAM MISTY SPARKLY", ELEMENT)
words("POISON", "POISON TOXIC SLUDGE VENOM ACID GUNK", ELEMENT)
words("BUG", "BUG SILK POLLEN", ELEMENT)
words("FLYING", "WING AIR SKY WIND HURRICANE", ELEMENT)
words("FIGHTING", "PUNCH KICK FIST", ELEMENT)

local function split(id)
  local out = {}
  if type(id) == "string" then
    for word in id:upper():gmatch("%w+") do out[#out + 1] = word end
  end
  return out
end

-- The last word is the noun ("WATER_PULSE" is a pulse), so read backwards.
local function lookup(list, map, tails, heads)
  for i = #list, 1, -1 do
    local word = list[i]
    if map[word] then return map[word] end
    for _, head in ipairs(heads or {}) do
      if #word > #head[1] and word:sub(1, #head[1]) == head[1] then return head[2] end
    end
    for _, tail in ipairs(tails or {}) do
      if #word > #tail[1] and word:sub(-#tail[1]) == tail[1] then return tail[2] end
    end
  end
  return nil
end

-- 0..255, fixed for a move id: what makes two moves of one motif and one type
-- come out differently (angles, counts, spin, a small turn of the hue), the
-- same on every player's screen.
function M.variant(id)
  local h = 7
  if type(id) == "string" then
    id = id:upper()
    for i = 1, #id do h = (h * 31 + id:byte(i)) % 65521 end
  end
  return floor(h / 3) % 256
end

-- The type key an id's own words suggest, or nil.
function M.elementOf(id)
  return lookup(split(id), ELEMENT)
end

-- ------- the clock
--
-- `hold` is how long the queue waits before the defender flashes, and the blow
-- lands exactly there; `span` is the whole effect, which finishes under the hit
-- and the falling bar.  Seconds.  A finisher is allowed to take its time; chip
-- damage is not.
M.CLOCK = {
  { max = 39,  span = 0.90, hold = 0.38 },
  { max = 64,  span = 1.00, hold = 0.42 },
  { max = 89,  span = 1.15, hold = 0.50 },
  { max = 119, span = 1.35, hold = 0.62 },
  { max = nil, span = 1.60, hold = 0.78 },
}
M.CLOCK_STATUS = { span = 1.10, hold = 0.45 }

local function clockFor(power)
  if power <= 0 then return M.CLOCK_STATUS, 0 end
  -- 1 is the carts' marker for damage that is not a number.
  if power == 1 then return M.CLOCK[3], 3 end
  for i, row in ipairs(M.CLOCK) do
    if row.max == nil or power <= row.max then return row, i end
  end
  return M.CLOCK[#M.CLOCK], #M.CLOCK
end

-- facts: { type, power, effect, delivery, style, physical, extra }.  Always answers:
--   motif    a key of M.KINDS
--   variant  0..255
--   weight   0 status, 1 chip .. 5 finisher
--   strikes  how many blows a multi-hit move shows
--   span, hold
function M.resolve(id, facts)
  facts = type(facts) == "table" and facts or {}
  local list = split(id)
  local variant = M.variant(id)
  local power = tonumber(facts.power) or 0
  local extra = type(facts.extra) == "table" and facts.extra or {}
  local hint = effectHint(facts.effect)
  local motif
  -- (A damaging move that plays on its own user is a promise, not a blow --
  -- the strike comes turns later -- unless it is the user going off.)
  if facts.delivery == "self" and facts.style ~= "blast" then
    motif = lookup(list, OWN)
      or ((facts.style == "heal" or facts.style == "cure") and "heal")
      or (facts.style == "shine" and "shield") or "aura"
  elseif power <= 0 then
    motif = lookup(list, FIELD)
      or (facts.delivery == "field" and "terrain")
      or lookup(list, GESTURE, GESTURE_TAIL)
      or (facts.style == "debuff" and "weaken")
      or (facts.style == "note" and "sound")
      or ((extra.foe or facts.style == "impact") and "weaken") or "charm"
  else
    motif = lookup(list, HIT, HIT_TAIL, HIT_HEAD) or lookup(list, WEAK)
    if motif == nil and (hint == "drain" or hint == "nova") then motif = hint end
    if motif == nil and (tonumber(extra.drain) or 0) > 0 then motif = "drain" end
    if motif == nil and facts.delivery == "field" then
      motif = facts.type == "GROUND" and "quake" or "nova"
    end
    if motif == nil then
      local pool = (facts.physical and not (facts.type == "FIGHTING" or facts.type == "FLYING"))
        and PHYSICAL or TYPE_HIT[facts.type] or TYPE_HIT.NORMAL
      motif = pool[variant % #pool + 1]
    end
  end
  local clock, weight = clockFor(power)
  -- A one-hit KO's power is a marker; what it does is the biggest blow there is.
  if hint == "ohko" then clock, weight = M.CLOCK[#M.CLOCK], #M.CLOCK end
  local strikes = 1
  if power > 0 then
    strikes = STRIKES[hint] or (extra.multi and 3) or math.min(4, tonumber(extra.hits) or 1)
  end
  return { motif = motif, variant = variant, weight = weight, strikes = strikes,
           span = clock.span, hold = clock.hold }
end

return M
