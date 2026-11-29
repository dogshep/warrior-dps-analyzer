import assert from 'node:assert/strict';
import { talentsFromWcl } from '../web/js/talents.js';

// A real Fury warrior from Warcraft Logs (report 83cYV91DARnwWNaj, fight 1): the talent page showed 17/34/0 points,
// Cruelty, Unbridled Wrath, Enrage and Dual Wield Specialization at 5, Lingering Rage and Reckless Swings at 1.
const tree = [[130660, 1], [130661, 5], [130662, 2], [130663, 5], [130667, 5], [130669, 5], [130677, 2], [130680, 3], [130681, 1], [130682, 2],
  [130683, 3], [130684, 3], [130686, 3], [130688, 3], [130707, 2], [137849, 1], [141298, 1], [130657, 1], [130658, 3]].map(([id, rank]) => ({ id, rank }));
const t = talentsFromWcl(tree);
assert.deepEqual(t.points, [17, 34, 0]);
// The Arms part is the same 17-point spread the sim's own Fury preset uses; Fury has Cruelty 5, Unbridled Wrath 5, Enrage 5,
// Dual Wield Specialization 5 and Reckless Swings 1, and trailing zeros are trimmed.
assert.equal(t.string, '30303213002-051530055120100231');

// A talent this table doesn't know, or no list at all, means "enter it by hand".
assert.equal(talentsFromWcl([{ id: 999999, rank: 1 }]), null);
assert.equal(talentsFromWcl([]), null);
assert.equal(talentsFromWcl(undefined), null);
console.log('talents ok');
