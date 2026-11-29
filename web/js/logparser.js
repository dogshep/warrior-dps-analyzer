// Parses a WoW combat log (WoWCombatLog-*.txt) into per-player, per-fight data for warriors.
// Works in the browser (streaming a File) and in Node (from a string), and keeps only what the analyzer needs.

import { talentsFromWcl } from './talents.js';

const SPELL_PREFIX = ['SPELL_', 'RANGE_'];
const AURA_PREFIX = 'SPELL_AURA_';
// No damage from the warrior for this long ends a pull (dungeon runs are one long fight in the log).
export const PULL_GAP_MS = 15000;
const ADV_FIELDS = 17;
// Log version 22 (WoW Forever) puts two more fields between absorb and power type: 19 advanced fields, not 17.
const ADV_FIELDS_V22 = 19;
const ADV_EVENT = /_(DAMAGE|CAST_SUCCESS|HEAL|ENERGIZE|DRAIN|LEECH)$/;

// Splits one line's CSV payload into tokens, keeping quoted strings and (...)/[...] groups intact.
export function splitTop(s) {
  const out = [];
  let depth = 0, inQ = false, start = 0;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (inQ) { if (c === '"') inQ = false; continue; }
    if (c === '"') inQ = true;
    else if (c === '(' || c === '[') depth++;
    else if (c === ')' || c === ']') depth--;
    else if (c === ',' && depth === 0) { out.push(s.slice(start, i)); start = i + 1; }
  }
  out.push(s.slice(start));
  return out;
}

// Parses a (...) or [...] group into nested arrays of strings/numbers.
export function parseGroup(s) {
  s = s.trim();
  if ((s[0] === '(' && s.at(-1) === ')') || (s[0] === '[' && s.at(-1) === ']')) {
    const inner = s.slice(1, -1);
    if (!inner.trim()) return [];
    return splitTop(inner).map(parseGroup);
  }
  if (s[0] === '"') return s.slice(1, -1);
  const n = Number(s);
  return s !== '' && !Number.isNaN(n) ? n : s;
}

const unq = s => (s && s[0] === '"' ? s.slice(1, -1) : s);
const num = v => (Number.isFinite(Number(v)) ? Number(v) : 0);

// Payload field n (0 = event name) without splitting the whole line. Fields 1..6 hold no commas.
function field(payload, n) {
  let i = 0;
  for (let k = 0; k < n; k++) { i = payload.indexOf(',', i) + 1; if (!i) return ''; }
  const j = payload.indexOf(',', i);
  return j < 0 ? payload.slice(i) : payload.slice(i, j);
}

// "11/26 20:14:55.123" or "11/26/2026 20:14:55.1234-5" -> ms since an arbitrary epoch (same day math is all we need).
function parseTime(ts) {
  const m = /^(\d+)\/(\d+)(?:\/(\d+))?\s+(\d+):(\d+):(\d+)\.(\d+)/.exec(ts);
  if (!m) return NaN;
  const year = m[3] ? Number(m[3]) : 2000;
  const frac = Number(('0.' + m[7]));
  return Date.UTC(year, Number(m[1]) - 1, Number(m[2]), Number(m[4]), Number(m[5]), Number(m[6])) + frac * 1000;
}

// Where the flags sit in a damage suffix, counted from the amount: amount, base, overkill, school, resisted,
// blocked, absorbed, then critical, glancing, crushing and (on swings) isOffHand.
const CRIT_AT = 7, GLANCING_AT = 8, OFFHAND_AT = 10;

/**
 * What the analysis reads from a parsed log. LogParser builds it from a combat log and wcl.js builds it from a
 * Warcraft Logs report (which has only the one warrior, and no fights() method).
 * @typedef {object} Parsed
 * @property {Map<string, Player>} players      guid -> events of that player (see makePlayer)
 * @property {Map<string, string>} names        guid -> unit name
 * @property {Map<string, object>} combatants   guid -> {time, guid, faction, items, auras, ...} from COMBATANT_INFO
 * @property {Map<string, Array<[number, number]>>} targetHp  unit guid -> [time, health fraction] samples
 * @property {Array<object>} debuffs            {t, ev, spellId, name, src, dst} on non-player targets
 */

/** The per-player event store: every list is in time order. */
export const makePlayer = (guid, isWarrior = false) => ({ guid, casts: [], damage: [], misses: [], auras: [], rage: [], targets: new Map(), deaths: [], isWarrior });

export class LogParser {
  constructor() {
    this.header = {};
    this.advanced = null; // unknown until the header or a line tells us
    this.names = new Map(); // guid -> name
    this.combatants = new Map(); // guid -> COMBATANT_INFO (latest)
    this.encounters = []; // {name, id, start, end, success}
    this.openEncounter = null;
    this.players = new Map(); // guid -> per-player event store
    this.targetHp = new Map(); // unit guid -> [time, health fraction]
    this.debuffs = []; // auras on non-player targets
    this.fightCache = new Map(); // player guid -> fights()
    this.firstTime = NaN;
    this.lastTime = NaN;
    this.lines = 0;
  }

  player(guid) {
    let p = this.players.get(guid);
    if (!p) {
      p = makePlayer(guid);
      this.players.set(guid, p);
    }
    return p;
  }

  feedLine(line) {
    if (!line) return;
    this.lines++;
    const sp = line.indexOf('  ');
    if (sp < 0) return;
    const t = parseTime(line.slice(0, sp));
    if (Number.isNaN(t)) return;
    if (Number.isNaN(this.firstTime)) this.firstTime = t;
    this.lastTime = t;
    const payload = line.slice(sp + 2);
    const comma = payload.indexOf(',');
    const ev = comma < 0 ? payload : payload.slice(0, comma);

    if (ev === 'COMBAT_LOG_VERSION') {
      const tok = splitTop(payload);
      for (let i = 0; i + 1 < tok.length; i += 2) this.header[tok[i]] = tok[i + 1];
      if ('ADVANCED_LOG_ENABLED' in this.header) this.advanced = this.header.ADVANCED_LOG_ENABLED === '1';
      return;
    }
    if (ev === 'COMBATANT_INFO') { this.onCombatant(t, payload); return; }
    if (ev === 'ENCOUNTER_START') {
      const tok = splitTop(payload);
      this.openEncounter = { id: Number(tok[1]), name: unq(tok[2]), difficulty: Number(tok[3]), size: Number(tok[4]), start: t, end: NaN, success: false };
      this.encounters.push(this.openEncounter);
      return;
    }
    if (ev === 'ENCOUNTER_END') {
      const tok = splitTop(payload);
      const enc = this.openEncounter && this.openEncounter.id === Number(tok[1]) ? this.openEncounter : this.encounters.findLast(e => e.id === Number(tok[1]) && Number.isNaN(e.end));
      if (enc) { enc.end = t; enc.success = tok[5] === '1'; }
      this.openEncounter = null;
      return;
    }
    if (!/^(SWING_|SPELL_|RANGE_|UNIT_DIED)/.test(ev)) return;
    // Skip lines that can't matter before the full split: nothing here uses an event between two non-players
    // unless it carries unit health (damage and the like, for execute timing) or is a death.
    if (ev !== 'UNIT_DIED' && !ADV_EVENT.test(ev) && !field(payload, 1).startsWith('Player-') && !field(payload, 5).startsWith('Player-')) return;
    this.onCombatEvent(t, ev, splitTop(payload));
  }

  onCombatant(t, payload) {
    const tok = splitTop(payload);
    const guid = tok[1];
    const groups = tok.filter(x => x[0] === '[' || x[0] === '(');
    let items = null, auras = [], talents = null;
    for (const g of groups) {
      const v = parseGroup(g);
      if (!Array.isArray(v)) continue;
      // The equipment list: tuples of item id, item level and an enchant group. (v22 talents are number triples too.)
      if (!items && v.length >= 15 && v.every(e => Array.isArray(e) && typeof e[0] === 'number' && Array.isArray(e[2]))) { items = v; continue; }
      // Auras: alternating caster guid and spell id (optionally a stack count).
      if (items && v.some(e => typeof e === 'string' && /^(Player|Creature|Pet|0000)/.test(e))) {
        for (let i = 0; i < v.length; i++) if (typeof v[i] === 'string' && typeof v[i + 1] === 'number') auras.push(v[i + 1]);
        continue;
      }
      if (!items && !talents) talents = v;
    }
    const stats = tok.slice(2, 27).map(Number);
    this.combatants.set(guid, {
      time: t, guid, faction: Number(tok[2]),
      stats: { str: stats[1], agi: stats[2], sta: stats[3], int: stats[4], spi: stats[5] },
      // Ids are forced to numbers: a crafted log can put any text in these fields.
      items: (items || []).map(e => ({ id: num(e[0]), ilvl: num(e[1]), enchant: Array.isArray(e[2]) ? num(e[2][0]) : 0, tempEnchant: Array.isArray(e[2]) ? num(e[2][1]) : 0 })),
      auras: auras.map(num), talentsRaw: talents,
      // v22 lists talents as (node id, talent id, rank); the talent id is the one Warcraft Logs uses too.
      talents: Array.isArray(talents) && talents.every(e => Array.isArray(e) && e.length >= 3) ? talentsFromWcl(talents.map(e => ({ id: e[1], rank: e[2] }))) : null,
    });
    this.player(guid);
  }

  onCombatEvent(t, ev, tok) {
    const src = tok[1], srcName = unq(tok[2]), dst = tok[5], dstName = unq(tok[6]);
    if (src && src !== '0000000000000000' && srcName !== 'nil') this.names.set(src, srcName);
    if (dst && dst !== '0000000000000000' && dstName !== 'nil') this.names.set(dst, dstName);

    if (ev === 'UNIT_DIED') {
      if (this.players.has(dst)) this.players.get(dst).deaths.push(t);
      return;
    }

    const isSwing = ev.startsWith('SWING_');
    const isSpell = SPELL_PREFIX.some(p => ev.startsWith(p));
    const prefixEnd = isSpell ? 12 : 9;
    const spellId = isSpell ? Number(tok[9]) : 0;
    const spellName = isSpell ? unq(tok[10]) : 'Melee';

    // Advanced params follow the prefix for cast success and damage events.
    // The header flag can't be trusted (Forever writes 0 and still logs them), so look for the info guid instead.
    const advN = Number(this.header.COMBAT_LOG_VERSION) >= 22 ? ADV_FIELDS_V22 : ADV_FIELDS;
    const hasAdv = ADV_EVENT.test(ev) && tok.length >= prefixEnd + advN && /^[A-Za-z]+-/.test(tok[prefixEnd]);
    if (hasAdv) {
      const a = tok.slice(prefixEnd, prefixEnd + advN);
      const x = advN - 17; // v22 extras sit before powerType
      // a: infoGUID, ownerGUID, curHP, maxHP, AP, SP, armor, absorb, (v22: 2 more), powerType, curPower, maxPower, powerCost, x, y, mapID, facing, level
      if (a[0] && a[0].startsWith('Player-') && this.players.has(a[0])) {
        const pt = String(a[8 + x]).split('|');
        const cp = String(a[9 + x]).split('|');
        const mp = String(a[10 + x]).split('|');
        const ri = pt.indexOf('1');
        if (ri >= 0) {
          let cur = Number(cp[ri]), max = Number(mp[ri]);
          if (max >= 1000) { cur /= 10; max /= 10; }
          this.players.get(a[0]).rage.push([t, cur]);
          this.players.get(a[0]).isWarrior = true;
        }
      } else if (a[0] && a[0] === dst && Number(a[3]) > 0) {
        // Target health, for execute phase detection.
        let arr = this.targetHp.get(dst);
        if (!arr) this.targetHp.set(dst, (arr = []));
        arr.push([t, Number(a[2]) / Number(a[3])]);
      }
    }

    const srcIsPlayer = src && src.startsWith('Player-');
    if (!srcIsPlayer) {
      // Auras applied to players by others still matter (buffs).
      if (dst && dst.startsWith('Player-') && /^SPELL_AURA_(APPLIED|REMOVED|REFRESH)/.test(ev)) {
        this.player(dst).auras.push({ t, ev: ev.slice(AURA_PREFIX.length), spellId, name: spellName, src });
      }
      return;
    }
    const p = this.player(src);

    if (ev === 'SPELL_CAST_SUCCESS') {
      p.casts.push({ t, spellId, name: spellName, dst });
    } else if (ev.endsWith('_DAMAGE') && !ev.endsWith('_DAMAGE_LANDED') && ev !== 'SPELL_PERIODIC_DAMAGE_SUPPORT') {
      const sufStart = prefixEnd + (hasAdv ? advN : 0);
      const amount = Number(tok[sufStart]);
      const crit = tok[sufStart + CRIT_AT] === '1';
      const glancing = tok[sufStart + GLANCING_AT] === '1';
      const offhand = isSwing && tok[sufStart + OFFHAND_AT] === '1';
      if (!Number.isNaN(amount)) {
        p.damage.push({ t, spellId, name: spellName, amount, crit, glancing, offhand, dst, periodic: ev.includes('PERIODIC') });
        p.targets.set(dst, (p.targets.get(dst) || 0) + amount);
      }
    } else if (ev.endsWith('_MISSED')) {
      // _MISSED events carry no advanced params: the miss type follows the prefix directly.
      const missType = tok[prefixEnd];
      p.misses.push({ t, spellId, name: spellName, type: unq(missType), dst });
    } else if (/^SPELL_AURA_(APPLIED|REMOVED|REFRESH|APPLIED_DOSE)/.test(ev)) {
      if (dst === src) p.auras.push({ t, ev: ev.slice(AURA_PREFIX.length), spellId, name: spellName, src });
      else if (dst && dst.startsWith('Player-')) this.player(dst).auras.push({ t, ev: ev.slice(AURA_PREFIX.length), spellId, name: spellName, src });
      else this.debuffs.push({ t, ev: ev.slice(AURA_PREFIX.length), spellId, name: spellName, src, dst });
    }
  }

  // Splits the log into fights: encounters first, then trash pulls (player damage with gaps over 15s).
  // One pass over the player's damage (it is in time order); the result is kept per player.
  fights(guid) {
    const p = this.players.get(guid);
    if (!p) return [];
    if (this.fightCache.has(guid)) return this.fightCache.get(guid).map(f => ({ ...f }));
    const out = this.encounters.filter(e => !Number.isNaN(e.end)).map(e => ({ kind: 'boss', name: e.name, start: e.start, end: e.end, success: e.success }));
    const encs = [...out].sort((a, b) => a.start - b.start);
    let ei = 0, cur = null;
    const trash = [];
    for (const d of p.damage) {
      // Encounters that ended before this hit can't contain later hits either.
      while (ei < encs.length && encs[ei].end < d.t) ei++;
      let inEnc = false;
      for (let k = ei; k < encs.length && encs[k].start <= d.t; k++) if (d.t <= encs[k].end) { inEnc = true; break; }
      if (inEnc) continue;
      if (!cur || d.t - cur.end > PULL_GAP_MS) { cur = { kind: 'trash', start: d.t, end: d.t, dmg: 0, names: new Set() }; trash.push(cur); }
      cur.end = d.t; cur.dmg += d.amount;
      cur.names.add(this.names.get(d.dst) || '?');
    }
    for (const f of trash) {
      if (f.end - f.start < 10000) continue;
      const names = [...f.names];
      delete f.names;
      f.name = names.slice(0, 3).join(', ') + (names.length > 3 ? ` +${names.length - 3}` : '');
      out.push(f);
    }
    out.sort((a, b) => a.start - b.start);
    this.fightCache.set(guid, out);
    return out.map(f => ({ ...f }));
  }

  warriors() {
    // Warriors: players with rage in advanced data, or who cast warrior-only abilities.
    const warriorSpells = /^(Bloodthirst|Mortal Strike|Heroic Strike|Whirlwind|Execute|Battle Shout|Bloodrage|Sunder Armor|Overpower|Cleave|Slam|Berserker Rage|Death Wish|Recklessness|Shield Slam|Revenge)$/;
    const res = [];
    for (const p of this.players.values()) {
      if (!p.isWarrior) p.isWarrior = p.casts.some(c => warriorSpells.test(c.name));
      if (p.isWarrior && (p.damage.length || this.combatants.has(p.guid))) {
        res.push({ guid: p.guid, name: this.names.get(p.guid) || p.guid, damage: p.damage.reduce((s, d) => s + d.amount, 0), hasGear: this.combatants.has(p.guid) });
      }
    }
    return res.sort((a, b) => b.damage - a.damage);
  }
}

export function parseText(text) {
  const p = new LogParser();
  let start = 0;
  while (start < text.length) {
    let nl = text.indexOf('\n', start);
    if (nl < 0) nl = text.length;
    let line = text.slice(start, nl);
    if (line.endsWith('\r')) line = line.slice(0, -1);
    p.feedLine(line);
    start = nl + 1;
  }
  return p;
}

// Lines longer than this are not combat log lines (the longest real ones, COMBATANT_INFO, are a few KB).
const MAX_LINE = 64 * 1024;

// Streams a browser File line by line so a large log never sits in memory as one string.
export async function parseFile(file, onProgress) {
  const p = new LogParser();
  const reader = file.stream().pipeThrough(new TextDecoderStream()).getReader();
  let rest = '', read = 0, skipping = false;
  const feed = l => p.feedLine(l.endsWith('\r') ? l.slice(0, -1) : l);
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    read += value.length;
    // Only the new text is searched for line breaks, so a file with no line breaks stays linear.
    let start = 0, nl;
    while ((nl = value.indexOf('\n', start)) >= 0) {
      if (!skipping) feed(rest + value.slice(start, nl));
      rest = ''; skipping = false; start = nl + 1;
    }
    if (!skipping) {
      rest += value.slice(start);
      if (rest.length > MAX_LINE) { rest = ''; skipping = true; }
    }
    onProgress && onProgress(Math.min(1, read / file.size));
  }
  if (rest && !skipping) feed(rest);
  return p;
}
