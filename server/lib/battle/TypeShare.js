'use strict';

/*
 * One fight, several type charts (Gen 1 / Gen 2, PROTOCOL 37).
 *
 * Node twin of src/BattleSim/TypeShare.lua, line for line; the reasoning is in
 * that header. In short: each human party states its own type axis by name and
 * the matchups of the types a mod added. merge() puts every seat on one axis,
 * gives the base chart the types the host lacks, and keeps a player's own
 * matchups for that player's moves. A matchup between two of the cart's own
 * types is always the host's. In a ranked fight (`neutral`) no matchup of a
 * mod's type counts, the host's included.
 *
 * Nothing here throws. The caller passes the width.
 */

const GEN1 = new Set(['NORMAL', 'FIGHTING', 'FLYING', 'POISON', 'GROUND', 'ROCK', 'BUG', 'GHOST',
  'FIRE', 'WATER', 'GRASS', 'ELECTRIC', 'PSYCHIC_TYPE', 'ICE', 'DRAGON', 'BIRD']);
const GEN2 = new Set([...GEN1, 'DARK', 'STEEL', 'CURSE_TYPE']);

// The modes that settle rating points: the ones with players on both sides.
const RANKED = new Set(['1v1', 'coop_pvp']);

function isCart(generation, id) {
  return (generation === 2 ? GEN2 : GEN1).has(id);
}

// `chart` as an n by n copy: a cell a narrow row left out is neutral.
const copyChart = (chart, n) => Array.from({ length: n }, (_, r) => (
  Array.from({ length: n }, (__, c) => (chart[r][c] === undefined ? 100 : chart[r][c]))));

// rules: { chart, typeIds, specialTypes?, chartOrder? }; seats: every seat's
// { id, typeChart }, one without a typeChart being read on the host's axis.
// Returns null when there is nothing to share, else { rules, maps, own, host } with
// maps: Map(seat id -> [merged index by seat index]) and own: Map(seat id ->
// { chart, chartOrder, specialTypes }) only where that seat differs. Once a type
// was added every seat has a map, and `host` is the one for the host's own indices
// (its Metronome pool): an index past its own axis is nobody's type.
function merge(generation, rules, seats, width, neutral = false) {
  if (!rules || !Array.isArray(rules.typeIds) || !Array.isArray(rules.chart)
      || rules.typeIds.length !== rules.chart.length) {
    return null;
  }
  const ids = rules.typeIds.slice();
  const base = ids.length;
  const index = new Map();
  ids.forEach((id, i) => { if (!index.has(id)) index.set(id, i); });
  let chart = copyChart(rules.chart, base);
  // An index past the host's own axis named no type, and must not come to name
  // one a guest adds.
  let order = rules.chartOrder ? [] : null;
  for (let i = 0; order && i + 1 < rules.chartOrder.length; i += 2) {
    const a = rules.chartOrder[i];
    const d = rules.chartOrder[i + 1];
    if (a < base && d < base) order.push(a, d);
  }
  const special = (rules.specialTypes || []).filter((t) => t < base);
  const maps = new Map();
  const own = new Map();
  const mapOf = new Map();
  let added = false;
  if (neutral) {
    const cart = (t) => isCart(generation, ids[t]);
    chart = chart.map((row, a) => row.map((cell, d) => (cart(a) && cart(d) ? cell : 100)));
    if (order) {
      const kept = [];
      for (let i = 0; i + 1 < order.length; i += 2) {
        if (cart(order[i]) && cart(order[i + 1])) kept.push(order[i], order[i + 1]);
      }
      order = kept;
    }
  }

  // The axis and the base chart.
  for (const seat of seats) {
    const tc = seat.typeChart;
    if (!tc) continue;
    const map = [];
    const fresh = new Set();
    let moved = false;
    tc.ids.forEach((id, i) => {
      if (!index.has(id) && ids.length < width) {
        ids.push(id);
        index.set(id, ids.length - 1);
        fresh.add(ids.length - 1);
        added = true;
        chart.push([]);
        chart = copyChart(chart, ids.length);
      }
      map[i] = index.has(id) ? index.get(id) : width;
      if (map[i] !== i) moved = true;
    });
    if (moved || map.length < ids.length) maps.set(seat.id, map);
    mapOf.set(seat, map);
    const stated = new Set();
    for (let i = 0; !neutral && i + 2 < tc.rows.length; i += 3) {
      const a = map[tc.rows[i]];
      const d = map[tc.rows[i + 1]];
      // A cart type the host's axis lacks is still the cart's.
      if (a < width && d < width && (fresh.has(a) || fresh.has(d))
          && !(isCart(generation, ids[a]) && isCart(generation, ids[d]))) {
        chart[a][d] = tc.rows[i + 2];
        if (order && !stated.has(a * 256 + d)) {
          stated.add(a * 256 + d);
          order.push(a, d);
        }
      }
    }
    for (const entry of tc.special) {
      const t = map[entry];
      if (fresh.has(t) && !isCart(generation, ids[t])) special.push(t);
    }
  }
  let host = null;
  if (added) {
    host = Array.from({ length: base }, (_, i) => i);
    for (const seat of seats) {
      if (!maps.has(seat.id)) maps.set(seat.id, mapOf.get(seat) || host);
    }
  }

  // What each seat's own copy says about the types a mod added.
  const baseSpecial = new Set(special);
  for (const seat of seats) {
    const tc = seat.typeChart;
    if (!tc) continue;
    const map = mapOf.get(seat);
    const mine = new Map();
    for (let i = 0; !neutral && i + 2 < tc.rows.length; i += 3) {
      mine.set(tc.rows[i] * 256 + tc.rows[i + 1], tc.rows[i + 2]);
    }
    const says = new Set(tc.special);
    let rows = null;
    const owned = new Map(); // merged pair -> its percent, or false when unstated
    const sort = new Map();
    let sortDiffers = false;
    for (let a = 0; a < tc.ids.length; a += 1) {
      const modA = !isCart(generation, tc.ids[a]);
      if (modA && map[a] < width) {
        sort.set(map[a], says.has(a));
        if (says.has(a) !== baseSpecial.has(map[a])) sortDiffers = true;
      }
      for (let d = 0; d < tc.ids.length; d += 1) {
        if ((!modA && isCart(generation, tc.ids[d])) || map[a] >= width || map[d] >= width) continue;
        const pct = mine.get(a * 256 + d);
        owned.set(map[a] * 256 + map[d], pct === undefined ? false : pct);
        const cell = pct === undefined ? 100 : pct;
        if (chart[map[a]][map[d]] !== cell) {
          if (!rows) rows = copyChart(chart, ids.length);
          rows[map[a]][map[d]] = cell;
        }
      }
    }
    // In a ranked fight everybody shares one split: the host's, or the first
    // player's who brings a type the host does not know.
    if (!rows && (!sortDiffers || neutral)) continue;
    const out = { chart: rows || chart, chartOrder: order, specialTypes: special };
    // Red's walk: the rows this copy does not state drop out, the ones it adds
    // go last, and everything else keeps its place.
    if (rows && order) {
      const walk = [];
      const seen = new Set();
      for (let i = 0; i + 1 < order.length; i += 2) {
        const key = order[i] * 256 + order[i + 1];
        if (owned.get(key) !== false) {
          walk.push(order[i], order[i + 1]);
          seen.add(key);
        }
      }
      for (let i = 0; i + 2 < tc.rows.length; i += 3) {
        const ma = map[tc.rows[i]];
        const md = map[tc.rows[i + 1]];
        const key = ma * 256 + md;
        // A percent of 0 is a stated row (Lua's 0 is true).
        if (owned.has(key) && owned.get(key) !== false && !seen.has(key)) {
          seen.add(key);
          walk.push(ma, md);
        }
      }
      out.chartOrder = walk;
    }
    if (sortDiffers) {
      const list = special.filter((t) => !sort.has(t));
      for (let a = 0; a < tc.ids.length; a += 1) {
        if (sort.get(map[a])) list.push(map[a]);
      }
      out.specialTypes = list;
    }
    own.set(seat.id, out);
  }

  let merged = rules;
  if (added || neutral) {
    merged = { chart, typeIds: ids };
    if (order) merged.chartOrder = order;
    if (rules.specialTypes || special.length) merged.specialTypes = special;
  }
  return { rules: merged, maps, own, host };
}

const place = (map, t, width) => (map[t] === undefined ? width : map[t]);

// Move rows with their types on the merged axis: copies, never the input. A
// type off the seat's own axis is `width`, which is past every chart.
function moves(list, map, width) {
  if (!map || !Array.isArray(list)) return list;
  return list.map((move) => ({ ...move, type: place(map, move.type, width) }));
}

// ...and a whole party. A monster's type off the axis is one further out than a
// move's, so two types that did not fit never read as the same one (STAB).
function mons(list, map, width) {
  if (!map || !Array.isArray(list)) return list;
  return list.map((mon) => {
    const out = { ...mon, moves: moves(mon.moves, map, width) };
    if (Array.isArray(mon.types)) {
      out.types = mon.types.map((t) => {
        const type = place(map, t, width);
        return type < width ? type : width + 1;
      });
    }
    return out;
  });
}

module.exports = { RANKED, isCart, merge, moves, mons };
