'use strict';

/*
 * Gen 3 types: the pret TYPE_* ids, the physical/special split, and the
 * ORDERED type chart walk.
 *
 * Node twin of src/BattleSim3/Types.lua (pokefirered/src/battle_script_commands.c
 * :1274 Cmd_typecalc). The ids are pret enum values and are code, not data. The
 * chart itself IS data, so it is never written here: it arrives per battle as
 * the ruleset's `typeTable`, a flat list of `atk, def, mult` triples in cart
 * order, with the multiplier in tenths and the Foresight sentinel `-1, -1, 0` in
 * place (docs/plans/gen3-battle-sheet.md §3.1).
 *
 * Order is the whole point: the cart applies one row at a time and floors after
 * each, in TABLE order, so a percent matrix applied in defender order drifts by
 * one HP on some matchups. The sentinel ends the walk for a Foresighted
 * defender, which is how Foresight removes the ghost immunities.
 *
 * Multi-value returns come back as arrays: typeCalc -> [dmg, flags, product],
 * effectivenessOf -> [product, flags].
 *
 * Nothing here throws.
 */

const { int, isTable, truthy } = require('./lua.js');

const ID = {
  NORMAL: 0,
  FIGHTING: 1,
  FLYING: 2,
  POISON: 3,
  GROUND: 4,
  ROCK: 5,
  BUG: 6,
  GHOST: 7,
  STEEL: 8,
  MYSTERY: 9,
  FIRE: 10,
  WATER: 11,
  GRASS: 12,
  ELECTRIC: 13,
  PSYCHIC: 14,
  ICE: 15,
  DRAGON: 16,
  DARK: 17,
};
const MAX = 17;

// The sentinel row that separates the Foresight-skippable tail.
const FORESIGHT_SENTINEL = -1;

// pret IS_TYPE_PHYSICAL(type) ((type) < TYPE_MYSTERY). `specialTypes`, when a
// ruleset carries one, is a set { [typeId]: true } of the special types and
// every other type except MYSTERY is physical.
function isPhysical(typeId, specialTypes) {
  const t = int(typeId, 0);
  if (t === ID.MYSTERY) return false;
  if (isTable(specialTypes)) return specialTypes[t] !== true;
  return t < ID.MYSTERY;
}

function isSpecial(typeId, specialTypes) {
  const t = int(typeId, 0);
  if (t === ID.MYSTERY) return false;
  return !isPhysical(t, specialTypes);
}

// Copy a flat triple list into a clean integer array, dropping a trailing
// partial triple. A cell that is not an integer makes its row neutral (atk -2
// never matches a real type), so one bad cell cannot shift every later triple.
function copyTable(raw) {
  if (!Array.isArray(raw)) return null;
  const out = [];
  const n = raw.length - (raw.length % 3);
  for (let i = 1; i <= n; i += 3) {
    let a = int(raw[i - 1], null);
    let d = int(raw[i], null);
    let m = int(raw[i + 1], null);
    if (a === null || d === null || m === null || m < 0) {
      a = -2;
      d = -2;
      m = 10;
    }
    out.push(a, d, m);
  }
  if (out.length === 0) return null;
  return out;
}

// A seat's own chart with the rows only another chart knows: every row of
// `other` whose attacking or defending type `own` never names, in `other`'s
// order, ahead of `own`'s Foresight sentinel (a mod's type is never a
// Foresight immunity). `own` is never edited, so two copies that know the
// same types merge to `own` exactly -- a fight with no new types is the
// fight it always was. This is how a move mod's type (a Fairy at 18) fights
// a player whose copy has no rows for it: each seat's moves use its owner's
// chart, and a type that owner does not know borrows the rows of whoever does.
// Returns `own` itself when nothing is added; null when `own` is null.
function mergeCharts(own, other) {
  if (!Array.isArray(own)) return null;
  if (!Array.isArray(other)) return own;
  const known = new Set();
  const have = new Set();
  for (let i = 1; i <= own.length - 2; i += 3) {
    const a = own[i - 1];
    const d = own[i];
    if (a >= 0) known.add(a);
    if (d >= 0) known.add(d);
    have.add(`${a}:${d}`);
  }
  const extra = [];
  for (let i = 1; i <= other.length - 2; i += 3) {
    const a = other[i - 1];
    const d = other[i];
    const m = other[i + 1];
    const key = `${a}:${d}`;
    if (a >= 0 && d >= 0 && !(known.has(a) && known.has(d)) && !have.has(key)) {
      have.add(key);
      extra.push(a, d, m);
    }
  }
  if (extra.length === 0) return own;
  let cut = own.length + 1;
  for (let i = 1; i <= own.length - 2; i += 3) {
    if (own[i - 1] === FORESIGHT_SENTINEL) { cut = i; break; }
  }
  return own.slice(0, cut - 1).concat(extra, own.slice(cut - 1));
}

// A type the cart's chart has no row for: a mod's, or MYSTERY.
const offCart = (t) => t > MAX || t === ID.MYSTERY;

// A chart without its mod types: every row naming a type the cart's has none for
// is dropped, so those types are neutral. The hubs cut a ranked fight's chart
// with it (lib/battle/TypeShare RANKED), or a mod could add a type nothing
// damages. Returns `chart` itself when there is nothing to cut.
function cartChart(chart) {
  if (!Array.isArray(chart)) return chart;
  const out = [];
  for (let i = 0; i + 2 < chart.length; i += 3) {
    if (!offCart(chart[i]) && !offCart(chart[i + 1])) out.push(chart[i], chart[i + 1], chart[i + 2]);
  }
  return out.length === chart.length ? chart : out;
}

// Whether a defender's types are all a mod's and `chart` says nothing of any: no
// move can be super effective, so WONDER GUARD would stop them all.
function unknownTo(chart, rawType1, rawType2) {
  const type1 = int(rawType1, 0);
  const type2 = int(rawType2, type1);
  if (!offCart(type1) || !offCart(type2)) return false;
  for (let i = 1; Array.isArray(chart) && i < chart.length; i += 3) {
    if (chart[i] === type1 || chart[i] === type2) return false;
  }
  return true;
}

// pokefirered/src/battle_script_commands.c:1274
//
// Returns [dmg (null in, null out), flags { super, notVery, immune }, product]
// where product is every multiplier applied, in tenths-of-tenths (100 neutral,
// 0 immune, 400 = 4x) -- an integer, so no runtime ever compares floats.
function typeCalc(table, atkType, def1In, def2In, dmgIn, foresight) {
  const atk = int(atkType, 0);
  const def1 = int(def1In, 0);
  let def2 = int(def2In, null);
  if (def2 === null) def2 = def1;
  let dmg = (dmgIn === undefined) ? null : dmgIn;
  const flags = { super: false, notVery: false, immune: false };
  let product = 100;
  const t = Array.isArray(table) ? table : null;
  if (!t) return [dmg, flags, product];

  const modulate = (mult) => {
    product = Math.floor(product * mult / 10);
    if (dmg !== null) {
      dmg = Math.floor(dmg * mult / 10);
      if (dmg === 0 && mult !== 0) dmg = 1;
    }
    if (mult === 0) {
      flags.immune = true;
      flags.super = false;
      flags.notVery = false;
    } else if (mult === 5 && !flags.immune) {
      if (flags.super) flags.super = false; else flags.notVery = true;
    } else if (mult === 20 && !flags.immune) {
      if (flags.notVery) flags.notVery = false; else flags.super = true;
    }
  };

  let i = 1;
  while (i + 2 <= t.length) {
    const a = t[i - 1];
    const d = t[i];
    const m = t[i + 1];
    if (a === FORESIGHT_SENTINEL) {
      if (truthy(foresight)) break;
    } else if (a === atk) {
      if (d === def1) modulate(m);
      if (d === def2 && def1 !== def2) modulate(m);
    }
    i += 3;
  }
  return [dmg, flags, product];
}

// The engine's convenience reading: is this move immune / super / not very.
function effectivenessOf(table, atkType, def1, def2, foresight) {
  const [, flags, product] = typeCalc(table, atkType, def1, def2, null, foresight);
  return [product, flags];
}

module.exports = {
  ID, MAX, FORESIGHT_SENTINEL, isPhysical, isSpecial, copyTable, mergeCharts, cartChart, unknownTo, typeCalc, effectivenessOf,
};
