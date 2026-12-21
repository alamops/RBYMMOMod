'use strict';
// A move mod's moves past the carts' MOVE_LAST (354) on a Gen 3 sheet
// (PROTOCOL 34). WoobleDex numbers its new moves
// after 354; the move row carries everything the referee plays the move by,
// so the hub bounds `num` by the cart's u16 move word, as it does species.
const test = require('node:test');
const assert = require('node:assert/strict');
const { Turn } = require('./lib/battle3');
const sanitize = require('./lib/sanitize');

const row = (num, extra = {}) => ({ id: `MOVE_${num}`, num, effect: 0, power: 95,
  accuracy: 100, pp: 15, maxPp: 15, type: 0, chance: 0, target: 0, priority: 0,
  flags: 0, ...extra });
const mon = (moves, hp = 200) => ({ species: 'MON', speciesId: '1', speciesNum: 1,
  level: 50, hp, maxHp: hp, stats: { atk: 100, def: 100, spe: 100, spa: 100, spd: 100 },
  types: [0], ability: 0, abilityName: 'BLAZE', weight: 100,
  beatUp: { atk: 20, def: 20 }, heldItem: 0, holdEffect: 0, holdEffectParam: 0,
  gender: 'M', friendship: 70, nature: 0, hiddenPower: { type: 1, power: 50 }, moves });

test('a Gen 3 move row past MOVE_LAST reads on the hub (protocol 34)', () => {
  assert.equal(sanitize.GEN3_MOVE_MAX, 65535, 'the cart\'s u16 move word');
  for (const n of [355, 585, 1000, 65535]) {
    const clean = sanitize.cleanBattleMon({ ...mon([row(n)]), generation: 3 });
    assert.ok(clean, `a sheet knowing move ${n} reads`);
    assert.equal(clean.moves[0].num, n);
    assert.ok(sanitize.cleanBattleParty({ battle: 'b1', mons: [mon([row(n)])] }, 3),
      `and uploads as a party (move ${n})`);
  }
  for (const n of [0, -1, 65536, 'MODMOVE']) {
    assert.equal(sanitize.cleanBattleMon({ ...mon([row(n)]), generation: 3 }), null,
      `move num ${JSON.stringify(n)} is refused`);
  }
});

test('the referee plays a mod move by its row', () => {
  const battle = Turn.create({ id: 'modmove', mode: 'pvp', seed: 7,
    sides: { a: [{ playerId: 'a', mons: [mon([row(585, { name: 'MODMOVE' })])] }],
      b: [{ playerId: 'b', mons: [mon([row(33, { power: 1 })], 400)] }] } });
  battle.drainEvents();
  assert.equal(battle.submitChoice('a', { action: 'fight', move: 0 }), true);
  assert.equal(battle.submitChoice('b', { action: 'fight', move: 0 }), true);
  const events = battle.drainEvents();
  const anim = events.find((e) => e.t === 'anim' && e.side === 'a');
  assert.ok(anim, 'the mod move is used');
  assert.equal(anim.text, 'MOVE_585');
  const hit = events.find((e) => e.t === 'damage' && e.side === 'b');
  assert.ok(hit && hit.amount > 0, 'and deals damage from its row');
  const moves = events.find((e) => e.t === 'moves' && e.side === 'a');
  if (moves) {
    assert.equal(moves.moves[0].num, 585, 'the moves event keeps the number');
    assert.deepEqual(sanitize.cleanBattleEvent(moves, 3), moves, 'and survives the wire');
  }
});
