'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { Turn } = require('./lib/battle3');
const { Relay } = require('./lib/relay');
const { cleanBattleMoveset, cleanBattleEvent } = require('./lib/sanitize');
const Events = require('./lib/battle3/events');

const move = { id: 'TACKLE', num: 33, effect: 0, power: 1, accuracy: 100,
  pp: 20, maxPp: 20, type: 0, chance: 0, target: 0, priority: 0, flags: 0 };
const stats = { atk: 20, def: 110, spe: 20, spa: 20, spd: 110 };
const mon = () => ({ species: 'MON', speciesId: '1', speciesNum: 1, level: 10, hp: 30,
  maxHp: 30, stats: { atk: 10, def: 100, spe: 10, spa: 10, spd: 100 }, types: [0],
  ability: 0, abilityName: 'BLAZE', weight: 100, beatUp: { atk: 20, def: 20 }, moves: [move] });
const battle = (mode = 'coop_npc') => Turn.create({ id: 'evolve', mode, seed: 1,
  sides: { a: [{ playerId: 'a', mons: [mon()] }], b: [{ playerId: 'b', mons: [mon()] }] } });
const payload = () => ({ battle: 'evolve', mon: 0, moves: [move], level: 11, maxHp: 45,
  stats, species: 'EVO', speciesId: '2', speciesNum: 2, types: [4, 2],
  ability: 5, abilityName: 'OVERGROW', weight: 500, beatUp: { atk: 50, def: 60 } });

test('Gen 3 evolution rides battle_moveset and the hub referee', () => {
  const relay = new Relay({ generation: 3 });
  const sim = battle();
  const f = sim.byId.get('a');
  f.mons[0].hp = 7;
  const clean = cleanBattleMoveset(payload(), 3);
  assert.ok(clean, 'the sanitiser reads the evolution fields');
  assert.deepEqual(clean.types, [4, 2]);
  assert.equal(clean.speciesNum, 2);
  assert.equal(relay.applyBattleMoveset({ sim, mode: 'coop_npc' }, { id: 'a' }, clean), true);
  assert.equal(f.mons[0].species, 'EVO');
  assert.equal(f.mons[0].speciesId, '2');
  assert.equal(f.mons[0].speciesNum, 2);
  assert.deepEqual(f.mons[0].types, [4, 2]);
  assert.equal(f.mons[0].ability, 5);
  assert.equal(f.mons[0].weight, 500);
  assert.deepEqual(f.mons[0].beatUp, { atk: 50, def: 60 });
  assert.equal(f.mons[0].level, 11);
  assert.equal(f.mons[0].maxHp, 45);
  assert.equal(f.mons[0].hp, 22, 'current HP grows by the maximum step');
  assert.equal(f.b.speciesNum, 2);
  assert.equal(f.b.type1, 4);
  assert.equal(f.b.type2, 2);
  assert.equal(f.b.ability, 'STURDY');
  assert.equal(f.b.stats.atk, 20);
  const events = sim.drainEvents();
  const ev = events.find((e) => e.t === 'evolve');
  assert.ok(ev, 'the referee emits evolve');
  assert.deepEqual(cleanBattleEvent(ev, 3), ev, 'the event survives the wire');
  assert.ok(Events.check(ev)[0], 'the event is in the Gen 3 vocabulary');
  assert.equal(ev.slot, 0);
  assert.equal(ev.text, 'EVO');
  assert.equal(ev.speciesId, '2');
  assert.equal(ev.mon, 0);
  assert.equal(ev.hp, 22);
  assert.equal(ev.maxHp, 45);
});

test('evolution preserves Transform copies, refuses PvP, and validates the sheet', () => {
  const sim = battle();
  const f = sim.byId.get('a');
  f.b.transformed = true;
  f.b.speciesNum = 151;
  f.b.stats = { atk: 120, def: 120, spe: 120, spa: 120, spd: 120 };
  assert.equal(sim.evolve('a', 1, cleanBattleMoveset(payload(), 3)), true);
  assert.equal(f.mons[0].speciesNum, 2);
  assert.equal(f.b.speciesNum, 151, 'the copied species stays under Transform');
  assert.equal(f.b.stats.atk, 120, 'and its copied stats');
  f.b.transformed = false;

  const pvp = battle('coop_pvp');
  assert.equal(pvp.evolve('a', 1, cleanBattleMoveset(payload(), 3)), false);
  assert.equal(pvp.byId.get('a').mons[0].speciesNum, 1);

  for (const raw of [{ ...payload(), speciesNum: 0 }, { ...payload(), speciesNum: 65536 },
    { ...payload(), types: [] }, { ...payload(), types: 'fire' }, { ...payload(), types: [0, 99] },
    { ...payload(), ability: 65536 }, { ...payload(), weight: -1 },
    { ...payload(), beatUp: { atk: 0, def: 5 } }, { ...payload(), stats: { atk: 10 } }]) {
    assert.equal(cleanBattleMoveset(raw, 3), null, `refuses ${JSON.stringify(raw)}`);
  }
});

test('evolution into a species-mod slot past 411 reaches the referee (protocol 33)', () => {
  const sim = battle();
  const f = sim.byId.get('a');
  for (const n of [452, 1089, 1200]) {
    const clean = cleanBattleMoveset({ ...payload(), speciesId: String(n), speciesNum: n }, 3);
    assert.ok(clean, `the sanitiser reads slot ${n}`);
    assert.equal(clean.speciesNum, n);
    assert.equal(sim.evolve('a', 1, clean), true, `the referee takes slot ${n}`);
    assert.equal(f.mons[0].speciesNum, n);
    assert.equal(f.b.speciesNum, n);
  }
  assert.equal(sim.evolve('a', 1, { ...payload(), speciesNum: Turn.SPECIES_MAX + 1 }), false,
    'past the u16 species word the referee refuses');
});

test('a caught sheet carries the National Dex number both twins read off the upload', () => {
  const withNational = Turn.create({ id: 'nat', mode: 'coop_npc', seed: 1,
    sides: { a: [{ playerId: 'a', mons: [mon()] }],
      b: [{ playerId: 'b', mons: [{ ...mon(), speciesNum: 1090, speciesNational: 1000 }] }] } });
  const b = withNational.byId.get('b').b;
  assert.equal(withNational._caughtSheet(b, 4).speciesNational, 1000);
  const without = battle().byId.get('b').b;
  assert.ok(!('speciesNational' in battle()._caughtSheet(without, 4)),
    'an upload without one leaves it out, as the Lua twin does');
});
