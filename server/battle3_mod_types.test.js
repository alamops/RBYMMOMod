'use strict';
// A move mod's types in Gen 3 MMO battles (PROTOCOL 35): each seat's moves
// fight on its owner's type chart, and a type only one copy knows borrows that
// copy's rows (lib/battle3 Types.mergeCharts). Twin of tests/gen3_mod_types.lua.
// Every chart here is invented (16 stands for a cart type, 18 for a mod's).
const test = require('node:test');
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const path = require('node:path');
const { Turn } = require('./lib/battle3');
const Types = require('./lib/battle3/Types.js');
const sanitize = require('./lib/sanitize');

const V = [11, 10, 20, -1, -1, 0, 0, 7, 0];
const M = [11, 10, 20, 18, 16, 20, 16, 18, 0, 7, 0, 0, -1, -1, 0];

const row = (num, type) => ({ id: `MOVE_${num}`, num, effect: 0, power: 60, accuracy: 100,
  pp: 15, maxPp: 15, type, chance: 0, target: 0, priority: 0, flags: 0 });
const mon = (t, moveType = t) => ({ species: 'MON', speciesId: '1', speciesNum: 1,
  level: 50, hp: 300, maxHp: 300, stats: { atk: 100, def: 100, spe: 100, spa: 100, spd: 100 },
  types: [t], ability: 0, abilityName: 'BLAZE', weight: 100, beatUp: { atk: 20, def: 20 },
  heldItem: 0, holdEffect: 0, holdEffectParam: 0, gender: 'M', friendship: 70, nature: 0,
  hiddenPower: { type: 1, power: 50 }, moves: [row(t + 100, moveType)] });

function fight(ruleset, chartA, chartB, monA, monB) {
  const seat = (playerId, chart, m) => (chart ? { playerId, typeTable: chart, mons: [m] }
    : { playerId, mons: [m] });
  const b = Turn.create({ id: 'x', mode: 'pvp', seed: 7, typeTable: ruleset,
    sides: { a: [seat('a', chartA, monA)], b: [seat('b', chartB, monB)] } });
  b.drainEvents();
  b.submitChoice('a', { action: 'fight', move: 0 });
  b.submitChoice('b', { action: 'fight', move: 0 });
  return b.drainEvents().filter((e) => e.t === 'msg' || e.t === 'damage')
    .map((e) => `${e.t}:${e.text !== undefined ? e.text : e.amount}`).join('|');
}

test('mergeCharts borrows only the rows of a type its own chart never names', () => {
  assert.equal(Types.mergeCharts(V, V), V, 'same chart: own, untouched');
  assert.equal(Types.mergeCharts(V, null), V);
  assert.equal(Types.mergeCharts(null, V), null);
  assert.deepEqual(Types.mergeCharts(V, M), [11, 10, 20, 18, 16, 20, 16, 18, 0, -1, -1, 0, 0, 7, 0]);
  assert.deepEqual(Types.mergeCharts(M, V), M);
});

test('a ranked fight\'s charts lose every row naming a mod type', () => {
  assert.equal(Types.cartChart(V), V);
  assert.equal(Types.cartChart(undefined), undefined);
  assert.deepEqual(Types.cartChart(M), [11, 10, 20, 7, 0, 0, -1, -1, 0]);
  assert.deepEqual(Types.cartChart([0, 9, 0, 9, 9, 0, 11, 10, 20]), [11, 10, 20]);
  assert.deepEqual([Types.unknownTo(V, 18, 18), Types.unknownTo(M, 18, 18), Types.unknownTo(V, 18, 8),
    Types.unknownTo(null, 18)], [true, false, false, true]);

  const { Relay, PROTOCOL } = require('./lib/relay');
  const { createLog } = require('./lib/log');
  const duel = (chartA, chartB, a, b, bobs = {}) => {
    const relay = new Relay({ maxPlayers: 4, generation: 3, log: createLog({ level: 'error' }) });
    relay.forceBattleSeed = 11;
    const join = (name, fill) => {
      const peer = { outbox: [], remoteAddress: '127.0.0.1', close() {} };
      peer.send = (msg) => peer.outbox.push(msg);
      relay.handle(relay.accept(peer), { type: 'mmo.hello', proto: PROTOCOL, name, map: 'FR_TOWN',
        x: 5, y: 5, facing: 'down', generation: 3, version: 'firered', playerId: fill.repeat(32) });
      return { id: fill.repeat(32), peer };
    };
    const ann = join('ANN', 'a');
    const bob = join('BOB', 'b');
    relay.handle(ann.id, { type: 'mmo.request', to: bob.id, kind: 'battle' });
    relay.handle(bob.id, { type: 'mmo.respond', to: ann.id, kind: 'battle', accept: true });
    const battle = ann.peer.outbox.find((m) => m.type === 'mmo.session').id;
    relay.handle(ann.id, { type: 'mmo.battle_ruleset', battle, generation: 3, typeTable: chartA });
    for (const [who, typeTable, t] of [[ann, chartA, a], [bob, chartB, b]]) {
      const mine = { ...mon(t), ...(who === bob ? bobs : {}) };
      relay.handle(who.id, { type: 'mmo.battle_party', battle, generation: 3, typeTable, mons: [mine] });
    }
    ann.peer.outbox = [];
    for (const who of [ann, bob]) {
      relay.handle(who.id, { type: 'mmo.battle_choice', battle, action: 'fight', move: 0 });
    }
    const events = ann.peer.outbox.filter((m) => m.type === 'mmo.battle_event');
    return { said: events.map((e) => e.text).join('|'), hits: events.filter((e) => e.t === 'damage').length };
  };
  for (const [host, guest] of [[V, M], [M, V], [M, M]]) {
    const { said, hits } = duel(host, guest, 16, 18);
    assert.ok(!/effective|doesn't affect/.test(said), said);
    assert.equal(hits, 2, 'both hit');
  }
  assert.ok(duel(V, M, 11, 10).said.includes('super effective'), 'the cart\'s own matchups stand');
  const cheat = [11, 10, 20, 10, 11, 20, -1, -1, 0, 0, 7, 0];
  assert.equal(duel(V, cheat, 11, 10).said.split('super effective').length, 2,
    'a player\'s own copy cannot rewrite the cart\'s matchups');
  const guard = { ability: 25, abilityName: 'WONDER_GUARD' };
  assert.equal(duel(V, M, 16, 18, guard).hits, 2, 'WONDER GUARD on a mod type does not stop everything');
  const held = duel(V, M, 16, 16, guard);
  assert.ok(held.said.includes('WONDER GUARD') && held.hits === 1, 'on a cart type it is what it was');
  const { RANKED } = require('./lib/battle/TypeShare');
  const sip = { moves: [{ ...row(118, 18), extra: { drain: 50 } }] };
  const ranked = duel(V, M, 16, 18, sip);
  assert.ok(ranked.said.includes('energy drained') && !ranked.said.includes('effective'), ranked.said);
  RANKED.delete('1v1');
  const open = duel(V, M, 16, 18, sip).said;
  assert.ok(open.includes('energy drained') && open.includes('super effective'), open);
  assert.ok(duel(V, M, 16, 18).said.includes('super effective'), 'not ranked: the matchups count');
  RANKED.add('1v1');
});

test('each seat fights on its owner\'s chart', () => {
  const mixed = fight(V, V, M, mon(16), mon(18));
  assert.ok(mixed.includes("It's super effective!"), 'the mod\'s type-18 move is super effective');
  assert.ok(mixed.includes("It doesn't affect"), 'the vanilla move borrows the 16 > 18 immunity');
  const hostModded = fight(M, V, M, mon(0), mon(7, 11));
  assert.ok(hostModded.includes("It doesn't affect"), 'a vanilla seat keeps its own 0 > 7 row');
  assert.equal(fight(V, V, V, mon(11), mon(10)), fight(V, null, null, mon(11), mon(10)),
    'same charts fight exactly as before');
  assert.equal(fight(null, M, M, mon(18), mon(16)), fight(null, null, null, mon(18), mon(16)),
    'no ruleset chart stays neutral');
});

test('a Gen 3 party keeps its own chart; a bad one is dropped, not refused', () => {
  const party = (typeTable) => ({ battle: 'b1', generation: 3, typeTable, mons: [mon(18)] });
  assert.deepEqual(sanitize.cleanBattleParty(party(M), 3).typeTable, M);
  const bad = sanitize.cleanBattleParty(party([1, 2]), 3);
  assert.ok(bad && bad.typeTable === undefined);
  assert.equal(sanitize.BATTLE_TYPE_TABLE3_MAX, 200);
  const past19 = sanitize.cleanBattleParty({ battle: 'b1', generation: 3, mons: [mon(25)] }, 3);
  assert.ok(past19, 'a Gen 3 sheet with a mod type past 19 reads');
});

test('mergeCharts reads the same on both twins', (t) => {
  const root = path.join(__dirname, '..');
  const cases = [[V, M], [M, V], [V, V], [M, [18, 18, 5, 19, 0, 20, -1, -1, 0]]];
  const lua = `
    local Types = assert(loadfile("${root}/src/BattleSim3/Types.lua"))(function() end)
    local cases = { ${cases.map(([a, b]) => `{ {${a.join(',')}}, {${b.join(',')}} }`).join(',')} }
    for _, c in ipairs(cases) do print(table.concat(Types.mergeCharts(c[1], c[2]), ",")) end`;
  const run = spawnSync('luajit', ['-e', lua], { encoding: 'utf8' });
  if (run.error && run.error.code === 'ENOENT') {
    t.skip('luajit not on PATH');
    return;
  }
  assert.ok(!run.error && run.status === 0, `luajit failed: ${run.error || run.stderr}`);
  const want = cases.map(([a, b]) => Types.mergeCharts(a, b).join(','));
  assert.deepEqual(run.stdout.trim().split('\n'), want);
});
