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
console.log('forever_log_test ok');
