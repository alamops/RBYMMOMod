#!/usr/bin/env node
'use strict';
// A move mod's own effects (PROTOCOL 37, lib/moveExtra.js) on the Node half.
//
// tests/fixtures/move_extra_vectors.json is written by tests/move_extra.lua
// (`luajit tests/move_extra.lua --update`), which also says what each case is
// for and asserts its effect.  This file holds the Node reader, sanitiser and
// three referees to the same answers: every reading, every event of every
// fight, the HP left and the count of RNG draws.

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const MoveExtra = require('./lib/moveExtra');
const { cleanBattleMon } = require('./lib/sanitize');

const TURNS = [null, require('./lib/battle').Turn, require('./lib/battle2').Turn, require('./lib/battle3').Turn];
// A release archive ships server/ without tests/ (server/battle_parity.test.js).
const FIXTURE = path.join(__dirname, '..', 'tests', 'fixtures', 'move_extra_vectors.json');
const present = fs.existsSync(FIXTURE);
const skip = present ? false : 'the source checkout ships the fixture';
const fixture = present ? JSON.parse(fs.readFileSync(FIXTURE, 'utf8')) : null;

// The Lua writer's canonical form: sorted keys, and one empty table.
function encode(value) {
  if (value === undefined || value === null) return 'null';
  if (typeof value !== 'object') return JSON.stringify(value);
  if (Array.isArray(value)) return `[${value.map(encode).join(',')}]`;
  const keys = Object.keys(value).filter((k) => value[k] !== undefined && value[k] !== null).sort();
  if (keys.length === 0) return '[]';
  return `{${keys.map((k) => `${JSON.stringify(k)}:${encode(value[k])}`).join(',')}}`;
}

test('the reader gives the same answers', { skip }, () => {
  assert.ok(fixture.reads.length > 10);
  for (const row of fixture.reads) {
    const [ok, extra] = MoveExtra.read(row.raw);
    assert.equal(ok, row.ok, row.name);
    assert.equal(encode(extra), encode(row.extra), row.name);
  }
});

test('the sanitiser keeps and refuses the same rows', { skip }, () => {
  for (const row of fixture.wire) {
    const out = cleanBattleMon(row.mon, row.gen);
    assert.equal(out != null, row.ok, `gen ${row.gen}`);
    assert.equal(encode(out ? out.moves[0].extra : null), encode(row.extra), `gen ${row.gen}`);
  }
});

for (const gen of [1, 2, 3]) {
  test(`Gen ${gen} fights come out the same`, { skip }, () => {
    const fights = fixture.fights.filter((f) => f.gen === gen);
    assert.ok(fights.length > 50);
    for (const f of fights) {
      const sim = TURNS[gen].create(f.create);
      assert.ok(sim, f.name);
      const events = [...sim.drainEvents()];
      const coop = f.create.mode !== '1v1';
      for (let turn = 0; turn < f.turns; turn += 1) {
        for (const id of coop ? ['a', 'a2', 'b', 'b2'] : ['a', 'b']) {
          const choice = { action: 'fight', move: 0 };
          if (coop && id[0] === 'a') choice.target = 3;
          sim.submitChoice(id, choice);
        }
        events.push(...sim.drainEvents());
      }
      for (let i = 0; i < Math.max(events.length, f.events.length); i += 1) {
        assert.equal(encode(events[i]), encode(f.events[i]), `${f.name}: event ${i + 1}`);
      }
      assert.deepEqual(['a', 'b'].map((id) => sim.byId.get(id).mons[0].hp), f.hp, `${f.name}: HP`);
      assert.equal(sim.snapshot().rngState, f.rng, `${f.name}: RNG draws`);
    }
  });
}
