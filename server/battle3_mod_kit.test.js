'use strict';
// A species / ability / item mod's numbers on a Gen 3 sheet (PROTOCOL 36):
// they reach the referee as themselves, and an ability it does not know does
// nothing rather than turn into the carts' last one.
const test = require('node:test');
const assert = require('node:assert/strict');
const { Turn } = require('./lib/battle3');
const { cleanBattleMon } = require('./lib/sanitize');

const move = { id: 'TACKLE', num: 33, effect: 0, power: 40, accuracy: 100,
  pp: 20, maxPp: 20, type: 0, chance: 0, target: 0, priority: 0, flags: 0 };
const mon = (over) => ({ species: 'NEWMON', speciesId: '950', speciesNum: 950, level: 30, generation: 3,
  hp: 90, maxHp: 90, stats: { atk: 50, def: 50, spe: 50, spa: 50, spd: 50 }, types: [0],
  ability: 0, heldItem: 0, holdEffect: 0, holdEffectParam: 0, moves: [move],
  abilityName: 'NEW KNACK', weight: 100, beatUp: { atk: 20, def: 20 }, gender: 'M',
  friendship: 70, nature: 0, hiddenPower: { type: 1, power: 50 }, ...over });

test('a mod ability and item number cross the wire whole', () => {
  const clean = cleanBattleMon(mon({ ability: 120, heldItem: 900 }));
  assert.ok(clean);
  assert.equal(clean.ability, 120);
  assert.equal(clean.heldItem, 900);
  assert.ok(cleanBattleMon(mon({ ability: 65535, heldItem: 65535 })));
  assert.equal(cleanBattleMon(mon({ ability: 65536 })), null);
  assert.equal(cleanBattleMon(mon({ heldItem: 65536 })), null);
});

test('an ability the referee does not know fights as none', () => {
  const run = (ability) => {
    const sim = Turn.create({ id: 'kit', mode: 'pvp', seed: 7, sides: {
      a: [{ playerId: 'a', mons: [mon({ ability })] }],
      b: [{ playerId: 'b', mons: [mon({ ability })] }] } });
    assert.equal(sim.byId.get('a').mons[0].ability, ability);
    sim.drainEvents();
    assert.equal(sim.submitChoice('a', { action: 'fight', move: 0 }), true);
    assert.equal(sim.submitChoice('b', { action: 'fight', move: 0 }), true);
    return ['a', 'b'].map((id) => sim.byId.get(id).mons[0].hp);
  };
  const none = run(0);
  assert.ok(none[1] < 90, 'the turn was fought');
  assert.deepEqual(run(120), none);
});
