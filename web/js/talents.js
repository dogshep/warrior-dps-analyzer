// Turns the talents Warcraft Logs records for a warrior (the `talentTree` list of a combatantinfo event) into the
// string the sim reads, e.g. "30303213002-050530045122100231".
//
// Warcraft Logs numbers each talent by a TraitNodeEntry id; the sim lists them by position. The link is Wowhead's
// "definition id", which the sim's talent tree file (ui/sim/talents/trees/warrior.json) carries for every talent.
// Checked against two real reports: the original 51 talents are numbered in definition-id order, so
// definition id = Warcraft Logs id + 4801 (ids 130657-130707). The talents Forever added have ids of their own,
// listed in CUSTOM; only the ones seen in a real report are listed. Any other id leaves the result null, so the
// page asks for a manual entry instead of simming a wrong build.

// Definition ids in the sim's order: Arms (17), Fury (18), Protection (18), as in the talents string.
const TREES = [
  [135489, 135488, 135487, 135486, 135485, 135483, 135482, 135481, 135480, 135479, 135478, 141974, 135476, 135475, 142604, 135473, 135472],
  [135469, 135470, 142603, 135468, 135484, 135466, 135465, 135462, 135464, 145966, 135463, 135509, 135458, 145863, 135457, 135508, 135459, 135461],
  [135505, 135507, 145864, 135506, 135500, 135503, 135501, 135502, 135498, 142602, 135499, 135497, 135494, 135495, 135496, 135492, 135493, 135490],
];
const CUSTOM = { 137848: 142602, 137849: 142603, 141298: 145966 }; // Defiance, Lingering Rage, Reckless Swings
const CLASSIC_FIRST = 130656, CLASSIC_LAST = 130708, CLASSIC_OFFSET = 4801;

const POSITION = new Map();
TREES.forEach((defs, tree) => defs.forEach((def, i) => POSITION.set(def, [tree, i])));

const definitionOf = id => CUSTOM[id] ?? (id >= CLASSIC_FIRST && id <= CLASSIC_LAST ? id + CLASSIC_OFFSET : null);

// `tree` is the combatantinfo `talentTree` list ([{id, rank}]). Returns {string, points: [arms, fury, prot]},
// or null when the list is missing or holds a talent this table doesn't know.
export function talentsFromWcl(tree) {
  if (!Array.isArray(tree) || !tree.length) return null;
  const ranks = TREES.map(defs => defs.map(() => 0));
  for (const t of tree) {
    const pos = POSITION.get(definitionOf(Number(t.id)));
    if (!pos) return null;
    ranks[pos[0]][pos[1]] = Math.min(9, Math.max(0, Number(t.rank) || 0));
  }
  const parts = ranks.map(r => r.join('').replace(/0+$/, ''));
  while (parts.length > 1 && parts[parts.length - 1] === '') parts.pop();
  return { string: parts.join('-'), points: ranks.map(r => r.reduce((s, n) => s + n, 0)) };
}
