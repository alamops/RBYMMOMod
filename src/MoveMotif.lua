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

-- **Descriptive English only.**  A word is here because it says what is seen
-- (a punch, a beam, a wave), never because a game has a move by that name: a
-- move whose whole name is its own is read from its effect, type and power
-- below.  Keep it that way -- no names table, here or in the tests.
--
-- Words of a damaging move's id.
local HIT = {}
words("punch", "PUNCH FIST ARM HAND SLAP CHOP SMACK", HIT)
words("kick", "KICK HEEL LEG FOOT", HIT)
words("claw", "CLAW TALON", HIT)
words("slash", "SLASH CUT CUTTER BLADE SWORD EDGE AXE RAZOR CROSS", HIT)
words("bite", "BITE FANG JAW TOOTH", HIT)
words("drill", "DRILL HORN BEAK SPEAR SPIN", HIT)
words("whip", "WHIP LASH TAIL TONGUE ROPE", HIT)
words("wing", "WING FEATHER", HIT)
words("slam", "SLAM PRESS HAMMER SMASH CRUSH IMPACT BODY BASH THROW", HIT)
words("rush", "RUSH DASH CHARGE CRASH SPEED WHEEL JET DIVE", HIT)
words("beam", "BEAM LASER CANNON RAY", HIT)
words("orb", "BALL SPHERE ORB BOMB SHOT ENERGY", HIT)
words("pulse", "PULSE VOICE SOUND BOOM SONG NOISE BUZZ SONIC SHOCK DRUM", HIT)
words("stream", "BREATH GUN PUMP SPRAY STEAM BUBBLE SPIT SLUDGE ACID GAS FLAME WIND", HIT)
words("bolt", "THUNDER BOLT LIGHTNING VOLT", HIT)
words("storm", "STORM TORNADO CYCLONE VORTEX TEMPEST", HIT)
words("fall", "METEOR COMET STAR STONE ROCK RAIN SLIDE", HIT)
words("pillar", "PILLAR GEYSER TORCH FIRE", HIT)
words("darts", "NEEDLE SPIKE MISSILE SHARD ARROW DART SEED ICICLE BULLET", HIT)
words("quake", "QUAKE EARTH GROUND LAND TREMOR", HIT)
words("tide", "WAVE TIDE WATER FLOOD", HIT)
words("bloom", "PETAL FLOWER BLOSSOM BLOOM LEAF PLANT", HIT)
words("nova", "BLAST BURST BURN FLARE", HIT)
words("drain", "DRAIN LEECH LIFE", HIT)
words("hex", "SHADOW NIGHT SPIRIT PHANTOM GHOST DARK", HIT)
words("mind", "PSYCHIC MIND DREAM FORCE", HIT)
words("light", "MOON LIGHT FLASH GLOW SUN GLEAM GEM", HIT)

-- Says only that something lands: used when no other word says how.
local WEAK = {}
words("rush", "ATTACK STRIKE", WEAK)

-- The same nouns when an id runs two words together: the end of a compound is what the thing is.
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
  { "OHKO", "ohko" }, { "EXPLODE", "nova" }, { "DESTRUCT", "nova" },
  { "DRAIN", "drain" }, { "LEECH_HIT", "drain" }, { "EATER", "drain" },
  { "TWO_TO_FIVE", "multi" }, { "MULTI_HIT", "multi" }, { "TRIPLE", "triple" },
  { "TRAP", "trap" }, { "TWICE", "twice" }, { "DOUBLE_HIT", "twice" }, { "TWIN", "twice" },
}
local EFFECT_NUMBERS = {
  [38] = "ohko", [7] = "nova", [3] = "drain", [8] = "drain",
  [42] = "trap", [29] = "multi", [104] = "triple", [44] = "twice", [77] = "twice",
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
words("sound", "SONG SOUND VOICE NOISE WHISTLE", GESTURE)
words("gaze", "EYE EYES LOOK FACE STARE SIGHT", GESTURE)
words("powder", "POWDER SPORE SMOKE GAS SAND DUST COTTON", GESTURE)
words("charm", "KISS SWEET DANCE HEART", GESTURE)
words("snare", "WEB STRING THREAD TRAP LOCK SEED ROCK", GESTURE)

-- ...or, for a name that says nothing, the condition it leaves
-- (Vfx.STATUS_STYLE, from the move's effect).
local GESTURE_STYLE = { note = "sound", bubble = "powder", leaf = "powder" }

-- ...and when it is the user's own.
local OWN = {}
words("shield", "SHIELD GUARD WALL SCREEN ARMOR DEFENSE COAT SHELL", OWN)
words("heal", "HEAL HEALING LIFE SUN", OWN)

local FIELD = {}
words("terrain", "TERRAIN ROOM FIELD DAY RAIN SNOW", FIELD)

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
-- ...and a strong one that is fired, or that strikes everybody, takes the whole
-- field the way its type would: a wall of water, a storm, the ground opening.
M.BIG_POWER = 90
local TYPE_BIG = {
  WATER = "tide", FLYING = "storm", ICE = "storm", ELECTRIC = "bolt",
  GROUND = "quake", FIRE = "nova", ROCK = "fall", DRAGON = "fall",
  GRASS = "bloom", PSYCHIC = "mind", FAIRY = "light",
}
-- Struck rather than fired, when the caller knows the move is physical.
local PHYSICAL = { "rush", "slam", "slash" }

-- An element named in the id, for a move whose type nobody here can read: a
-- partner's mod move reaches a copy without the mod as its id alone.
local ELEMENT = {}
words("FIRE", "FIRE FLAME FLARE BURN BURNING BLAZE LAVA HEAT", ELEMENT)
words("WATER", "WATER AQUA HYDRO RAIN TIDE WAVE BUBBLE", ELEMENT)
words("GRASS", "GRASS LEAF PETAL VINE SEED FLOWER WOOD", ELEMENT)
words("ELECTRIC", "THUNDER VOLT ELECTRO ELECTRIC BOLT LIGHTNING", ELEMENT)
words("ICE", "ICE ICY FROST ICICLE FREEZE SNOW", ELEMENT)
words("ROCK", "ROCK STONE METEOR", ELEMENT)
words("GROUND", "MUD EARTH SAND GROUND", ELEMENT)
words("GHOST", "SHADOW GHOST PHANTOM SPIRIT", ELEMENT)
words("DARK", "DARK NIGHT", ELEMENT)
words("PSYCHIC", "PSYCHIC MIND DREAM", ELEMENT)
words("DRAGON", "DRAGON DRAKE", ELEMENT)
words("STEEL", "IRON STEEL METAL GEAR", ELEMENT)
words("FAIRY", "FAIRY MOON GLEAM", ELEMENT)
words("POISON", "POISON VENOM SLUDGE ACID", ELEMENT)
words("BUG", "BUG SILK WEB", ELEMENT)
words("FLYING", "WING AIR SKY WIND FEATHER", ELEMENT)
words("FIGHTING", "PUNCH KICK FIST", ELEMENT)

local function split(id)
  local out = {}
  if type(id) == "string" then
    for word in id:upper():gmatch("%w+") do out[#out + 1] = word end
  end
  return out
end

-- The last word is the noun (a "something wave" is a wave), so read backwards.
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
  { max = 39,  span = 1.10, hold = 0.38 },
  { max = 64,  span = 1.25, hold = 0.42 },
  { max = 89,  span = 1.45, hold = 0.50 },
  { max = 119, span = 1.75, hold = 0.62 },
  { max = nil, span = 2.10, hold = 0.78 },
}
M.CLOCK_STATUS = { span = 1.40, hold = 0.45 }

-- How long an effect of this weight plays, in seconds.
function M.spanOf(weight) return (M.CLOCK[tonumber(weight) or 0] or M.CLOCK_STATUS).span end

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
    motif = (extra.heal and "heal") or lookup(list, FIELD)
      or (facts.delivery == "field" and "terrain")
      or lookup(list, GESTURE, GESTURE_TAIL)
      or (facts.style == "debuff" and "weaken")
      or GESTURE_STYLE[facts.style]
      or ((extra.foe or facts.style == "impact") and "weaken") or "charm"
  else
    if hint == "drain" or hint == "nova" then motif = hint end
    motif = motif or lookup(list, HIT, HIT_TAIL, HIT_HEAD) or lookup(list, WEAK)
    -- Held for some turns: by a spinning element, or by something wrapped round.
    if motif == nil and hint == "trap" then
      motif = (facts.type == "WATER" or facts.type == "FIRE" or facts.type == "GROUND") and "storm" or "whip"
    end
    if motif == nil and (tonumber(extra.drain) or 0) > 0 then motif = "drain" end
    if motif == nil and power >= M.BIG_POWER
        and (not facts.physical or facts.type == "GROUND" or facts.type == "ROCK") then
      motif = TYPE_BIG[facts.type]
    end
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
