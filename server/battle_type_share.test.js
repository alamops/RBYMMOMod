'use strict';
// Red / Gold fights where the players' copies know different types (PROTOCOL
// 37): lib/battle/TypeShare and the relay refereeing with it. tests/type_share.lua
// holds the checks; this file replays its digest -- the same fights and the same
// 200 merges -- on the Node twin. Every type and matchup is invented.
const test = require('node:test');
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');
const TypeShare = require('./lib/battle/TypeShare');
const sanitize = require('./lib/sanitize');
const { Relay, PROTOCOL } = require('./lib/relay');
const { createLog } = require('./lib/log');

const CART = { ids: ['NORMAL', 'ROCK', 'FIRE'] };
const GLOW = { ids: ['NORMAL', 'ROCK', 'FIRE', 'GLOW'], rows: [3, 1, 200, 2, 3, 0, 0, 1, 400] };
const GLOW_SPECIAL = { ...GLOW, special: [3] };
const MIST = { ids: ['NORMAL', 'ROCK', 'FIRE', 'MIST', 'GLOW'], rows: [3, 1, 50, 4, 1, 50, 1, 4, 200] };

function sheet(generation, seat) {
  const stats = generation === 2 ? { atk: 100, def: 100, spe: 50, spa: 60, spd: 140 }
    : { atk: 100, def: 100, spd: 50, spc: seat.spc || 60 };
  const moves = [{ id: 'thump', pp: 20, power: seat.counter ? 1 : 60, accuracy: 255,
    type: seat.move, effect: seat.counter ? 122 : 0, chance: 0, extra: seat.extra }];
  if (seat.second) moves.push({ id: 'bump', pp: 20, power: 70, accuracy: 255, type: 0, effect: 0, chance: 0 });
  return { species: 'ALPHA', level: 50, hp: 900, maxHp: 900, stats, types: [seat.mon], moves };
}

function rules(generation, ids = CART.ids, rows = [[1, 2, 200]]) {
  const out = { type: 'mmo.battle_ruleset', typeIds: ids, specialTypes: [2],
    chart: ids.map(() => ids.map(() => 100)) };
  for (const [a, d, pct] of rows) out.chart[a][d] = pct;
  if (generation === 1) out.chartOrder = rows.flatMap(([a, d]) => [a, d]);
  return out;
}
const mistRules = (g) => rules(g, MIST.ids, [[1, 2, 200], [3, 1, 50], [4, 1, 50], [1, 4, 200]]);

function duel(generation, ruleset, ann, bob) {
  const relay = new Relay({ maxPlayers: 4, generation, log: createLog({ level: 'error' }) });
  relay.forceBattleSeed = 11;
  const join = (name, fill) => {
    const peer = { outbox: [], remoteAddress: '127.0.0.1', close() {} };
    peer.send = (msg) => peer.outbox.push(msg);
    const id = relay.accept(peer);
    relay.handle(id, { type: 'mmo.hello', proto: PROTOCOL, name, map: 'TOWN', x: 5, y: 5,
      facing: 'down', generation, version: generation === 2 ? 'gold' : 'red', playerId: fill.repeat(32) });
    return { id: fill.repeat(32), peer };
  };
  const a = join('ANN', 'a');
  const b = join('BOB', 'b');
  relay.handle(a.id, { type: 'mmo.request', to: b.id, kind: 'battle' });
  relay.handle(b.id, { type: 'mmo.respond', to: a.id, kind: 'battle', accept: true });
  const battle = a.peer.outbox.find((m) => m.type === 'mmo.session').id;
  relay.handle(a.id, { ...ruleset, battle });
  for (const [who, seat] of [[a, ann], [b, bob]]) {
    relay.handle(who.id, { type: 'mmo.battle_party', battle, typeChart: seat.chart,
      mons: [sheet(generation, seat)] });
  }
  const { sim } = relay.battles.get(battle);
  const auto = sim._autoChoice(sim.byId.get ? sim.byId.get(b.id) : sim.byId[b.id]);
  a.peer.outbox = [];
  for (const who of [a, b]) {
    relay.handle(who.id, { type: 'mmo.battle_choice', battle, action: 'fight', move: 0 });
  }
  const dealt = { a: 0, b: 0 };
  let drain = 0;
  for (const m of a.peer.outbox) {
    if (m.type === 'mmo.battle_event' && m.t === 'damage') dealt[m.side] = m.amount;
    if (m.type === 'mmo.battle_event' && m.t === 'msg' && /Sucked health/.test(m.text)) drain = 1;
  }
  return `${dealt.a}/${dealt.b}/${auto && auto.move}/${drain}`;
}

function fights() {
  const out = [];
  for (const g of [1, 2]) {
    TypeShare.RANKED.delete('1v1');
    const run = (name, ruleset, ann, bob) => out.push(`${g} ${name} ${duel(g, ruleset, ann, bob)}`);
    run('plain', rules(g), { chart: CART, mon: 1, move: 0 }, { chart: CART, mon: 1, move: 0 });
    run('absent', rules(g), { mon: 1, move: 0 }, { mon: 1, move: 0 });
    run('glow', rules(g), { chart: CART, mon: 1, move: 2 }, { chart: GLOW, mon: 3, move: 3 });
    run('forged', rules(g), { chart: CART, mon: 1, move: 0 }, { chart: GLOW, mon: 3, move: 0 });
    run('special', rules(g), { chart: CART, mon: 1, move: 0, spc: 140 }, { chart: GLOW_SPECIAL, mon: 3, move: 3 });
    run('ownA', mistRules(g), { chart: MIST, mon: 1, move: 4 }, { chart: GLOW, mon: 1, move: 3 });
    run('axis', mistRules(g), { chart: MIST, mon: 4, move: 0 }, { chart: GLOW, mon: 3, move: 1 });
    run('axis1', mistRules(g), { chart: MIST, mon: 0, move: 0 }, { chart: GLOW, mon: 3, move: 1 });
    run('late', mistRules(g), { chart: MIST, mon: 1, move: 4 }, { chart: GLOW, mon: 1, move: 3, second: true });
    run('stray', rules(g), { chart: CART, mon: 3, move: 0 }, { chart: GLOW, mon: 3, move: 2 });
    run('unnamed', mistRules(g), { chart: MIST, mon: 1, move: 0 }, { mon: 3, move: 4 });
    run('sip', rules(g), { chart: CART, mon: 1, move: 2 }, { chart: GLOW, mon: 3, move: 3, extra: { drain: 50 } });
    if (g === 2) {
      run('counter', mistRules(2), { chart: MIST, mon: 1, move: 4 },
        { chart: GLOW_SPECIAL, mon: 1, move: 0, counter: true });
    }
    TypeShare.RANKED.add('1v1');
    run('rankedGuest', rules(g), { chart: CART, mon: 1, move: 2 }, { chart: GLOW, mon: 3, move: 3 });
    run('rankedSip', rules(g), { chart: CART, mon: 1, move: 0 }, { chart: GLOW, mon: 3, move: 3, extra: { drain: 50 } });
    run('rankedHost', mistRules(g), { chart: MIST, mon: 1, move: 3 }, { chart: CART, mon: 1, move: 0 });
    run('rankedCart', rules(g), { chart: CART, mon: 2, move: 0 }, { chart: GLOW, mon: 3, move: 1 });
  }
  return out;
}

// The Lua suite's seeded cases, drawn the same way.
function merges() {
  let seed = 7;
  const roll = (n) => {
    seed = (seed * 16807) % 2147483647;
    return seed % n;
  };
  const POOL = ['NORMAL', 'FIRE', 'WATER', 'DARK', 'GLOW', 'MIST', 'SOUND', 'VOID'];
  const PCT = [0, 50, 100, 200];
  const chartLine = (c) => c.map((row) => row.join(',')).join(';');
  const axisOf = () => {
    const ids = POOL.filter(() => roll(3) > 0);
    if (!ids.length) ids.push('NORMAL');
    if (roll(2) === 0) [ids[0], ids[ids.length - 1]] = [ids[ids.length - 1], ids[0]];
    return ids;
  };
  const rowsOf = (ids) => {
    const rows = [];
    for (let n = roll(7); n > 0; n -= 1) rows.push(roll(ids.length), roll(ids.length), PCT[roll(4)]);
    return rows;
  };
  const out = [];
  for (let c = 1; c <= 200; c += 1) {
    const generation = 1 + (c % 2);
    const width = 5 + (c % 4);
    const ids = axisOf().slice(0, width);
    const rows = rowsOf(ids);
    const ruleset = { typeIds: ids, chart: ids.map(() => ids.map(() => 100)), specialTypes: [roll(ids.length)] };
    const order = [];
    for (let i = 0; i < rows.length; i += 3) {
      ruleset.chart[rows[i]][rows[i + 1]] = rows[i + 2];
      order.push(rows[i], rows[i + 1]);
    }
    if (generation === 1 && order.length) ruleset.chartOrder = order;
    if (c % 5 === 0 && ids.length > 1) for (const row of ruleset.chart) row.pop();
    const seats = [1, 2, 3].map((s) => {
      const axis = axisOf().slice(0, width);
      const typeChart = { ids: axis, rows: rowsOf(axis) };
      typeChart.special = [roll(axis.length)];
      return roll(6) === 0 ? { id: `p${s}` } : { id: `p${s}`, typeChart };
    });
    const got = TypeShare.merge(generation, ruleset, seats, width, c % 4 === 0);
    const line = ['merge', c, got.rules.typeIds.join(','), chartLine(got.rules.chart),
      (got.rules.chartOrder || []).join(','), (got.rules.specialTypes || []).join(',')];
    for (const seat of seats) {
      const own = got.own.get(seat.id);
      line.push((got.maps.get(seat.id) || []).join(','), own ? [chartLine(own.chart),
        (own.chartOrder || []).join(','), (own.specialTypes || []).join(',')].join('!') : '-');
    }
    out.push(line.join('|'));
  }
  return out;
}

test('a mod type fights on its owner\'s matchups', () => {
  const by = Object.fromEntries(fights().map((l) => {
    const [g, name, dealt] = l.split(' ');
    return [g + name, dealt.split('/').map(Number)];
  }));
  for (const g of [1, 2]) {
    assert.deepEqual(by[`${g}plain`], by[`${g}absent`], 'same types: the fight it always was');
    assert.ok(by[`${g}glow`][0] > by[`${g}plain`][0] * 1.8, 'super effective from the guest\'s chart');
    assert.equal(by[`${g}glow`][1], 0, 'and the host\'s move reads the guest\'s immunity');
    assert.equal(by[`${g}forged`][0], by[`${g}plain`][0], 'the cart\'s own matchups are the host\'s');
  }
});

test('PvP is ranked, and nothing else is', () => {
  assert.deepEqual([...TypeShare.RANKED].sort(), ['1v1', 'coop_pvp']);
});

test('both twins referee and merge alike', (t) => {
  const driver = path.join(__dirname, '../tests/type_share.lua');
  if (!fs.existsSync(driver)) {
    t.skip('the release archive leaves tests/ out');
    return;
  }
  const run = spawnSync('luajit', [driver, 'digest'], { encoding: 'utf8' });
  if (run.error && run.error.code === 'ENOENT') {
    t.skip('luajit not on PATH');
    return;
  }
  assert.ok(!run.error && run.status === 0, `luajit failed: ${run.error || run.stderr}`);
  assert.deepEqual(run.stdout.trim().split('\n'), [...fights(), ...merges()]);
});

test('an index past a list names no type', () => {
  const ruleset = { typeIds: MIST.ids, chart: MIST.ids.map(() => MIST.ids.map(() => 100)) };
  const read = (rules0, ids) => TypeShare.merge(1, rules0, [{ id: 'b', typeChart: { ids, rows: [], special: [] } }], 20);
  const short = read(ruleset, CART.ids);
  assert.equal(TypeShare.moves([{ type: 3 }], short.maps.get('b'), 20)[0].type, 20);
  assert.equal(short.host, null, 'nothing added: the host\'s pool is as it was');
  const grown = read({ typeIds: CART.ids, chart: CART.ids.map(() => [100, 100, 100]) }, GLOW.ids);
  assert.equal(TypeShare.moves([{ type: 3 }], grown.host, 20)[0].type, 20);
});

test('two types that did not fit are not one type', () => {
  const [mon] = TypeShare.mons([{ types: [1, 0], moves: [{ type: 2 }, { type: 0 }] }], [0, 5, 5], 5);
  assert.deepEqual([mon.types, mon.moves.map((m) => m.type)], [[6, 0], [5, 0]]);
});

test('an unreadable type chart is dropped, never the party', () => {
  const read = (typeChart) => {
    const party = sanitize.cleanBattleParty({ battle: 's1', typeChart, mons: [sheet(1, { mon: 0, move: 0 })] }, 1);
    assert.ok(party, 'the party survives');
    return party.typeChart;
  };
  assert.deepEqual(read(GLOW).rows, GLOW.rows);
  for (const bad of [{ ids: ['NORMAL', 'NORMAL'] }, { ids: ['NORMAL'], rows: [0, 1, 200] },
    { ids: ['NORMAL'], rows: [0, 0] }, { ids: ['NORMAL'], rows: [0, 0, 401] }, { ids: 'NORMAL' }, 7]) {
    assert.equal(read(bad), undefined);
  }
});
