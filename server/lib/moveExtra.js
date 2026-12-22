'use strict';

/*
 * A move row's `extra` (PROTOCOL 37): what a content mod's move does besides
 * its damage, as data. Twin of src/MoveExtra.lua, whose header is the field
 * list and the reasons; held to it by tests/fixtures/move_extra_vectors.json.
 */

const M = {};

// The order stages are applied and announced in.
M.STATS = ['atk', 'def', 'spa', 'spd', 'spc', 'spe', 'acc', 'eva'];
M.STATUSES = new Set(['SLP', 'PSN', 'TOX', 'BRN', 'FRZ', 'PAR', 'CNF']);
M.DOUBLES = new Set(['status', 'poison', 'sleep', 'half', 'noItem']);
M.NEEDS = new Set(['attack', 'first']);

// field -> [lowest, highest]; 0 is never a value (it says nothing).
M.NUMBERS = {
  chance: [1, 100],
  statusChance: [1, 100],
  flinch: [1, 100],
  drain: [-100, 75],
  heal: [1, 75],
  sandHeal: [1, 75],
  hits: [2, 10],
  cost: [1, 50],
};
M.FLAGS = ['healFoe', 'multi', 'crit', 'boosts'];
M.STAGE_LIMIT = 3;

const present = (value) => value !== undefined && value !== null;
const isTable = (value) => value !== null && typeof value === 'object';

function whole(value, lo, hi) {
  if (typeof value !== 'number' || !Number.isInteger(value)) return null;
  if (value < lo || value > hi || value === 0) return null;
  return value;
}

// [ok, stages | null]: null stages when the table names none.
function stages(raw) {
  if (!isTable(raw)) return [false, null];
  let out = null;
  for (const stat of M.STATS) {
    if (present(raw[stat])) {
      const n = whole(raw[stat], -M.STAGE_LIMIT, M.STAGE_LIMIT);
      if (n === null) return [false, null];
      out = out || {};
      out[stat] = n;
    }
  }
  return [true, out];
}

/*
 * Reads a row's `extra` into a fresh, bounded copy: [ok, extra]. ok is false
 * for anything present and unreadable (the sanitisers refuse the row over it),
 * and extra is null when it says nothing this build knows. An unknown key is
 * dropped.
 */
M.read = function read(raw) {
  if (!present(raw)) return [true, null];
  if (!isTable(raw)) return [false, null];
  const out = {};
  let any = false;
  for (const key of ['self', 'foe']) {
    if (present(raw[key])) {
      const [ok, set] = stages(raw[key]);
      if (!ok) return [false, null];
      if (set) {
        out[key] = set;
        any = true;
      }
    }
  }
  for (const [key, range] of Object.entries(M.NUMBERS)) {
    if (present(raw[key])) {
      const n = whole(raw[key], range[0], range[1]);
      if (n === null) return [false, null];
      out[key] = n;
      if (key !== 'chance' && key !== 'statusChance' && key !== 'sandHeal') any = true;
    }
  }
  for (const [key, set] of [['status', M.STATUSES], ['double', M.DOUBLES], ['needs', M.NEEDS]]) {
    if (present(raw[key])) {
      if (typeof raw[key] !== 'string' || !set.has(raw[key])) return [false, null];
      out[key] = raw[key];
      any = true;
    }
  }
  for (const key of M.FLAGS) {
    if (present(raw[key])) {
      if (typeof raw[key] !== 'boolean') return [false, null];
      if (raw[key]) {
        out[key] = true;
        if (key !== 'healFoe') any = true;
      }
    }
  }
  return any ? [true, out] : [true, null];
};

// Whether a set of stages lowers any (what Mist and the computer's extra miss
// answer on Gen 1 and 2).
M.lowers = (set) => Object.values(set).some((n) => n < 0);

// The copy a referee's own row copy makes: unreadable is absent.
M.copy = function copy(raw) {
  const [ok, extra] = M.read(raw);
  return ok ? extra : null;
};

module.exports = M;
