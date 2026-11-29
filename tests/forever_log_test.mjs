// A trimmed, anonymised WoW Forever log (COMBAT_LOG_VERSION 22): 19 advanced fields, and a header that says
// ADVANCED_LOG_ENABLED,0 even though the lines carry them. Damage used to be read from the wrong columns (DPS ~3).
// Usage: node tests/forever_log_test.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parseText } from '../web/js/logparser.js';

const p = parseText(readFileSync(new URL('./fixture-forever-v22.txt', import.meta.url), 'utf8'));
const pl = p.players.get('Player-0000-0000AAAA');
assert.deepEqual(pl.damage.map(d => d.amount).slice(0, 3), [81, 196, 623]);
assert.equal(pl.damage[0].amount, 81);
assert.equal(pl.damage[1].amount, 196);
assert.ok(pl.damage.every(d => Number.isInteger(d.amount)));
assert.ok(pl.rage.length > 0 && pl.rage.every(([, r]) => r >= 0 && r <= 100), 'rage read from the right column');

// COMBATANT_INFO in v22 lists talents as (node, talent, rank) triples before the gear; gear used to be read from them.
const c = p.combatants.get('Player-0000-0000AAAA');
assert.equal(c.items.length, 19);
assert.deepEqual([c.items[0].id, c.items[0].ilvl], [20521, 52]);
assert.deepEqual([c.items[1].enchant, c.items[15].enchant, c.items[15].tempEnchant], [843, 851, 2624]);
assert.deepEqual(c.auras, [2457, 16609]);
assert.deepEqual(c.talents, { string: '30303213002-050530045122100231', points: [17, 34, 0] });
console.log('forever_log_test ok');
