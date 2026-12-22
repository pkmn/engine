import 'source-map-support/register';

import {execFileSync} from 'child_process';
import * as fs from 'fs';
import * as os from 'os';
import * as path from 'path';

import {Generation, Generations, ID, PokemonSet, StatsTable} from '@pkmn/data';
import {Battle, Dex, PRNG, Pokemon, Side, SideID, Teams} from '@pkmn/sim';
import minimist from 'minimist';

import * as engine from '../pkg';

import {newSeed, toBigInt} from './integration';
import {Choices, PRNGSeed, formatFor, patch} from './showdown';
import {ComparisonMeta, decimal, prettyTime, regression, summarize} from './stats';

const ROOT = path.resolve(__dirname, '..', '..');

const serialize = (seed: [number, number, number, number]) => toBigInt(seed).toString();
const sh = (cmd: string, args: string[]) => execFileSync(cmd, args, {encoding: 'utf8'});

export const loadTeams = (genNum: number): PokemonSet[][] => {
  const file = path.resolve(ROOT, 'src', 'test', 'fixtures', 'teams', `gen${genNum}ou.txt`);
  const lines = fs.readFileSync(file, 'utf8').split('\n');
  const teams: PokemonSet[][] = [];
  for (const raw of lines) {
    const line = raw.trim();
    if (!line) continue;
    const team = Teams.unpack(line);
    if (!team?.length) throw new Error(`Invalid packed team in ${file}`);
    teams.push(team);
  }
  if (!teams.length) throw new Error(`No teams found in ${file}`);
  return teams;
};

export const Options = new class {
  get(this: void, gen: Generation, prng: PRNG, teams?: PokemonSet[][]): engine.CreateOptions {
    return {
      seed: newSeed(prng),
      p1: teams ? {team: teams[prng.random(teams.length)]} : Options.player(gen, prng),
      p2: teams ? {team: teams[prng.random(teams.length)]} : Options.player(gen, prng),
      showdown: true,
      log: false,
    };
  }

  player(gen: Generation, prng: PRNG): Omit<engine.PlayerOptions, 'name'> {
    switch (gen.num) {
      case 1: return Options.gen1(gen, prng);
      case 2: return Options.gen2(gen, prng);
      default: throw new Error(`Unsupported gen ${gen.num}`);
    }
  }

  gen1(this: void, gen: Generation, prng: PRNG): Omit<engine.PlayerOptions, 'name'> {
    const lookup = engine.Lookup.get(gen);

    const team: Partial<PokemonSet>[] = [];
    const n = prng.randomChance(1, 100) ? prng.random(1, 5 + 1) : 6;
    for (let i = 0; i < n; i++) {
      const species = lookup.speciesByNum(prng.random(1, 151 + 1));
      const level = prng.randomChance(1, 20) ? prng.random(1, 99 + 1) : 100;

      const ivs = {} as StatsTable;
      for (const stat of gen.stats) {
        if (stat === 'hp' || stat === 'spd') continue;
        ivs[stat] = gen.stats.toIV(prng.randomChance(1, 5) ? prng.random(1, 15 + 1) : 15);
      }
      ivs.hp = gen.stats.toIV(gen.stats.getHPDV(ivs));
      ivs.spd = ivs.spa;

      const evs = {} as StatsTable;
      for (const stat of gen.stats) {
        if (stat === 'spd') break;
        const exp = prng.randomChance(1, 20) ? prng.random(0, 0xFFFF + 1) : 0xFFFF;
        evs[stat] = Math.min(255, Math.trunc(Math.ceil(Math.sqrt(exp))));
      }
      evs.spd = evs.spa;

      const moves: ID[] = [];
      const m = prng.randomChance(1, 100) ? prng.random(1, 3 + 1) : 4;
      for (let j = 0; j < m; j++) {
        let move: ID;
        while (moves.includes((move = lookup.moveByNum(prng.random(1, 164 + 1)))));
        moves.push(move);
      }

      team.push({species, level, ivs, evs, moves});
    }

    return {team};
  }

  gen2(gen: Generation, prng: PRNG): Omit<engine.PlayerOptions, 'name'> {
    const lookup = engine.Lookup.get(gen);

    const team: Partial<PokemonSet>[] = [];
    const n = prng.randomChance(1, 100) ? prng.random(1, 5 + 1) : 6;
    for (let i = 0; i < n; i++) {
      const species = lookup.speciesByNum(prng.random(1, 251 + 1));
      const level = prng.randomChance(1, 20) ? prng.random(1, 99 + 1) : 100;
      const item = prng.randomChance(1, 10) ? undefined
        : lookup.itemByNum(prng.random(1, 62 + 1));

      const ivs = {} as StatsTable;
      for (const stat of gen.stats) {
        if (stat === 'hp' || stat === 'spd') continue;
        ivs[stat] = gen.stats.toIV(prng.randomChance(1, 5) ? prng.random(1, 15 + 1) : 15);
      }
      ivs.hp = gen.stats.toIV(gen.stats.getHPDV(ivs));
      ivs.spd = ivs.spa;

      const evs = {} as StatsTable;
      for (const stat of gen.stats) {
        const exp = prng.randomChance(1, 20) ? prng.random(0, 0xFFFF + 1) : 0xFFFF;
        evs[stat] = Math.min(255, Math.trunc(Math.ceil(Math.sqrt(exp))));
      }

      const moves: ID[] = [];
      const m = prng.randomChance(1, 100) ? prng.random(1, 3 + 1) : 4;
      for (let j = 0; j < m; j++) {
        let move: ID;
        while (moves.includes((move = lookup.moveByNum(prng.random(1, 250 + 1)))));
        moves.push(move);
      }

      const happiness = prng.randomChance(1, 10 + 1) ? prng.random(0, 255) : 255;
      team.push({species, level, item, ivs, evs, moves, happiness});
    }

    return {team};
  }
};

interface Configuration {
  warmup?: boolean;
  run(
    gen: Generation, format: ID, prng: PRNG, battles: number, teams?: PokemonSet[][],
  ): Promise<readonly [bigint, number, string]>;
}

class DirectBattle extends Battle {
  // Drop logs to minimize overhead
  override hint(hint: string, once?: boolean, side?: Side) { }
  override addSplit(side: SideID, secret: any[], shared?: any[]) { }
  override add(...parts: (any | (() => {side: SideID; secret: string; shared: string}))[]) { }
  override addMove(...args: any[]) { }
  override retargetLastMove(newTarget: Pokemon) { }

  // Override to avoid wasted |update| and |end| work
  override sendUpdates() {
    this.sentLogPos = this.log.length;
    if (!this.sentEnd && this.ended) {
      this.sentEnd = true;
    }
  }

  // Override to not call Side#emitRequest to avoid wasted |sideupdate| work
  override makeRequest(type?: 'teampreview' | 'move' | 'switch' | '') {
    if (type) {
      this.requestState = type;
      for (const side of this.sides) {
        side.clearChoice();
      }
    } else {
      type = this.requestState;
    }

    for (const side of this.sides) {
      side.activeRequest = null;
    }

    if (type === 'teampreview') {
      const pickedTeamSize = this.ruleTable.pickedTeamSize;
      this.add('teampreview' + (pickedTeamSize ? '|' + pickedTeamSize : ''));
    }

    const requests = this.getRequests(type);
    for (let i = 0; i < this.sides.length; i++) {
      // NOTE: avoiding needlessly stringify-ing the |sideupdate|
      this.sides[i].activeRequest = requests[i];
    }

    if (this.sides.every(side => side.isChoiceDone())) {
      throw new Error('Choices are done immediately after a request');
    }
  }
}

const CONFIGURATIONS: {[name: string]: Configuration} = {
  'DirectBattle': {
    warmup: true,
    run(gen, format, prng, battles, teams) {
      const choices = Choices.get(gen);

      let duration = 0n;
      let turns = 0;

      for (let i = 0; i < battles; i++) {
        const options = Options.get(gen, prng, teams);
        const config = {formatid: format as any, seed: options.seed.join(',') as PRNGSeed};
        const battle = new DirectBattle(config);
        patch.battle(battle);

        const p1 = PRNG.get(newSeed(prng).join(',') as PRNGSeed);
        const p2 = PRNG.get(newSeed(prng).join(',') as PRNGSeed);

        // NOTE: We must clone the team as PS mutates it which will cause drift
        const team1 = Teams.unpack(Teams.pack(options.p1.team as PokemonSet[]));
        const team2 = Teams.unpack(Teams.pack(options.p2.team as PokemonSet[]));

        battle.setPlayer('p1', {name: 'Player A', team: team1});
        const begin = process.hrtime.bigint();
        try {
          battle.setPlayer('p2', {name: 'Player B', team: team2});
          while (!battle.ended) {
            let possible = choices(battle, 'p1');
            const c1 = possible[p1.random(possible.length)];
            possible = choices(battle, 'p2');
            const c2 = possible[p2.random(possible.length)];
            battle.makeChoices(c1, c2);
          }
          turns += battle.turn;
        } finally {
          duration += process.hrtime.bigint() - begin;
        }
      }

      const seed = prng.getSeed().split(',').map(n => +n) as [number, number, number, number];
      return Promise.resolve([duration, turns, serialize(seed)] as const);
    },
  },
  '@pkmn/engine': {
    warmup: true,
    run(gen, _, prng, battles, teams) {
      let duration = 0n;
      let turns = 0;

      for (let i = 0; i < battles; i++) {
        const options = Options.get(gen, prng, teams);
        const battle = engine.Battle.create(gen, options);

        // The function passed to choose should usually account for the
        // possibility of zero options being returned in Generation I (otherwise
        // it will try to 'pass' when it can't pass which will crash), however,
        // since this code only runs in Pokémon Showdown compatibility mode we
        // can avoid handling that (and save a branch) as it doesn't implement
        // the softlock
        const choose = (p: PRNG, choices: engine.Choice[]) => choices[p.random(choices.length)];
        const p1 = PRNG.get(newSeed(prng).join(',') as PRNGSeed);
        const p2 = PRNG.get(newSeed(prng).join(',') as PRNGSeed);

        let c1 = engine.Choice.pass;
        let c2 = engine.Choice.pass;

        let result: engine.Result;
        const begin = process.hrtime.bigint();
        try {
          while (!(result = battle.update(c1, c2)).type) {
            c1 = choose(p1, battle.choices('p1', result));
            c2 = choose(p2, battle.choices('p2', result));
          }
          turns += battle.turn;
        } finally {
          duration += process.hrtime.bigint() - begin;
        }
      }

      const seed = prng.getSeed().split(',').map(n => +n) as [number, number, number, number];
      return Promise.resolve([duration, turns, serialize(seed)] as const);
    },
  },
  'libpkmn': {
    run(_, format, prng, battles, teams) {
      const [duration, turn, seed] = libpkmn(format, prng, battles, true, !teams);
      return Promise.resolve([duration, turn, seed]);
    },
  },
};

export interface BuildConfig {
  showdown: boolean;
  log?: boolean;
  chance?: boolean;
  calc?: boolean;
  desyncs?: boolean;
  zigOpts?: string[];
}

export interface RunResult {
  duration: bigint;
  bps: number;
  turns: number;
  seed: string;
}

export interface TeamFlags {
  random?: boolean;
  all?: boolean;
}

export const resolveTeamModes = (flags: TeamFlags): boolean[] => {
  if (flags.random && flags.all) {
    throw new Error('Cannot combine --random with --all');
  }
  return flags.all ? [false, true] : [!!flags.random];
};

export interface IterationsOptions extends TeamFlags {
  configs?: BuildConfig[];
  gen?: number;
  warmup?: number;
}

export interface InterleaveOptions {
  name: string;
  baseline: string;
  candidate: string;
  gen: number;
  iterations: number;
  battles: number;
  seed: number[];
  warmup?: number;
  random?: boolean;
  allowDiff?: boolean;
}

export interface InterleaveResult {
  before: number[];
  after: number[];
  meta: ComparisonMeta;
}

const defaultWarmup = (battles: number) => Math.min(1000, Math.max(Math.floor(battles / 10), 1));

export const parseSeed = (raw?: string): [number, number, number, number] => {
  if (!raw) return [1, 2, 3, 4];
  if (raw.includes(',')) {
    const parts = raw.split(',').map(s => Number(s.trim()));
    if (parts.length !== 4 || parts.some(n => !Number.isInteger(n) || n < 0 || n > 0xFFFF)) {
      throw new Error(`Invalid seed: '${raw}'`);
    }
    return parts as [number, number, number, number];
  }
  const value = BigInt(raw);
  if (value < 0n || value > 0xFFFF_FFFF_FFFF_FFFFn) {
    throw new Error(`Invalid seed: '${raw}'`);
  }
  return [
    Number((value >> 48n) & 0xFFFFn),
    Number((value >> 32n) & 0xFFFFn),
    Number((value >> 16n) & 0xFFFFn),
    Number(value & 0xFFFFn),
  ];
};

export const zigBuildArgs = (config: BuildConfig): string[] => {
  const args = [`-Dshowdown=${config.showdown.toString()}`];
  if (config.log) args.push('-Dlog');
  if (config.chance) args.push('-Dchance');
  if (config.calc) args.push('-Dcalc');
  if (!config.showdown && config.desyncs === false) args.push('-Ddesyncs=false');
  if (config.zigOpts?.length) args.push(...config.zigOpts);
  return args;
};

export const benchmarkExe = (
  prefix: string,
  showdown: boolean,
  platform: NodeJS.Platform = process.platform,
) => path.resolve(
  prefix,
  'bin',
  `benchmark${showdown ? '-showdown' : ''}${platform === 'win32' ? '.exe' : ''}`,
);

export const buildBenchmark = (cwd: string, prefix: string, config: BuildConfig): string => {
  const exe = benchmarkExe(prefix, config.showdown);
  // Zig's compilation cache is keyed on content rather than path, so sharing the main checkout's
  // cache lets temporary `--compare` worktrees reuse prior builds instead of starting cold.
  const opts = [...zigBuildArgs(config), '--cache-dir', path.join(ROOT, '.zig-cache')];
  try {
    execFileSync('zig', ['build', ...opts, 'benchmark', '-p', prefix], {
      cwd,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    if (fs.existsSync(exe)) return exe;
  } catch (err: any) {
    // Older commits define `benchmark` as a Run step (exiting with Usage: when given no args);
    // fall back to `tools` only for that case so real compile errors still surface immediately.
    const stderr = String(err?.stderr ?? '');
    if (!stderr.includes('Usage:')) throw err;
  }
  execFileSync('zig', ['build', ...opts, 'tools', '-p', prefix], {
    cwd,
    encoding: 'utf8',
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  return exe;
};

const textSize = (exe: string): number | undefined => {
  try {
    const out = execFileSync('size', [exe], {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore'],
    });
    const lines = out.trim().split('\n');
    if (lines.length < 2) return undefined;
    const val = Number(lines[1].trim().split(/\s+/)[0]);
    return Number.isFinite(val) && val > 0 ? val : undefined;
  } catch {
    return undefined;
  }
};

const runExe = (
  exe: string,
  genNum: number,
  battles: number,
  seed: number[],
  warmup = defaultWarmup(battles),
  random = false,
): RunResult => {
  const count = warmup > 0 ? `${warmup}/${battles}` : `${battles}`;
  const tuple = seed as [number, number, number, number];
  const args = [genNum.toString(), count, serialize(tuple)];
  if (random) args.push('--random');
  const stdout = sh(exe, args);
  const [durationStr, turnsStr, finalSeed] = stdout.split(',');
  const duration = BigInt(durationStr);
  const bps = Math.round(1e9 / (Number(duration) / battles));
  return {duration, bps, turns: Number(turnsStr), seed: finalSeed.trim()};
};

const libpkmn = (format: ID, prng: PRNG, battles: number, showdown = true, random = false) => {
  const exe = benchmarkExe(path.resolve(ROOT, 'build'), showdown);
  const orig = prng.getSeed().split(',').map(n => +n) as [number, number, number, number];
  const res = runExe(exe, +format[3], battles, orig, undefined, random);
  return [res.duration, res.turns, res.seed] as const;
};

const NAMES = ['RBY', 'GSC', 'ADV', 'DPP', 'BW', 'XY', 'SM', 'SS', 'SV'];
const generationName = (format: ID, showdown?: boolean, random?: boolean) => {
  const tags = showdown ? ['showdown'] : [];
  if (format.includes('doubles')) tags.push('doubles');
  if (random) tags.push('random');
  return `${NAMES[+format[3] - 1]}${tags.length ? ` (${tags.join(', ')})` : ''}`;
};

export const configName = (format: ID, config: BuildConfig, random = false) => {
  const tags: string[] = [];
  if (config.showdown) tags.push('showdown');
  if (format.includes('doubles')) tags.push('doubles');
  if (random) tags.push('random');
  if (config.log) tags.push('log');
  if (config.chance) tags.push('chance');
  if (config.calc) tags.push('calc');
  if (!config.showdown && config.desyncs === false) tags.push('no-desyncs');
  if (config.zigOpts?.length) tags.push(...config.zigOpts);
  return `${NAMES[+format[3] - 1]}${tags.length ? ` (${tags.join(', ')})` : ''}`;
};

const compare = (
  name: string, control: {turns: number; seed: string}, turns: number, seed: string
) => {
  if (!control.seed) {
    control.turns = turns;
    control.seed = seed;
  } else if (turns !== control.turns) {
    throw new Error(`Expected ${control.turns} turns and received ${turns} (${name})`);
  } else if (seed !== control.seed) {
    throw new Error(`Expected a final seed of ${control.seed} but received ${seed} (${name})`);
  }
};

export const interleave = (opts: InterleaveOptions): InterleaveResult => {
  const before = new Array<number>(opts.iterations);
  const after = new Array<number>(opts.iterations);
  const baseControl = {turns: 0, seed: ''};
  const candControl = {turns: 0, seed: ''};
  let matched = 0;

  const random = !!opts.random;

  for (let i = 0; i < opts.iterations; i++) {
    let base: RunResult;
    let cand: RunResult;
    if (i % 2 === 0) {
      base = runExe(opts.baseline, opts.gen, opts.battles, opts.seed, opts.warmup, random);
      cand = runExe(opts.candidate, opts.gen, opts.battles, opts.seed, opts.warmup, random);
    } else {
      cand = runExe(opts.candidate, opts.gen, opts.battles, opts.seed, opts.warmup, random);
      base = runExe(opts.baseline, opts.gen, opts.battles, opts.seed, opts.warmup, random);
    }
    compare(`${opts.name} (baseline)`, baseControl, base.turns, base.seed);
    compare(`${opts.name} (candidate)`, candControl, cand.turns, cand.seed);
    if (base.turns === cand.turns && base.seed === cand.seed) {
      matched++;
    } else if (!opts.allowDiff) {
      throw new Error(
        `Checksum mismatch for '${opts.name}': ` +
          `baseline (${base.turns} turns, seed ${base.seed}) !== ` +
          `candidate (${cand.turns} turns, seed ${cand.seed}) ` +
          '(pass --allow-diff to ignore intentional behavior changes)',
      );
    }
    before[i] = base.bps;
    after[i] = cand.bps;
  }

  return {
    before,
    after,
    meta: {
      before: {
        turns: baseControl.turns,
        seed: baseControl.seed,
        textBytes: textSize(opts.baseline),
      },
      after: {
        turns: candControl.turns,
        seed: candControl.seed,
        textBytes: textSize(opts.candidate),
      },
      matched,
      total: opts.iterations,
    },
  };
};

export const iterations = (
  gens: Generations,
  num: number,
  battles: number,
  seed: number[],
  options: IterationsOptions = {},
) => {
  const data: {[name: string]: number[]} = {};
  const configs = options.configs ?? [{showdown: true}, {showdown: false}];
  const teamModes = resolveTeamModes(options);
  const targetGen = options.gen ?? 1;
  const prefix = path.resolve(ROOT, 'build');

  for (const config of configs) {
    const exe = buildBenchmark(ROOT, prefix, config);
    for (const gen of gens) {
      if (gen.num !== targetGen) continue;
      patch.generation(gen);
      const format = formatFor(gen);

      for (const random of teamModes) {
        const name = configName(format, config, random);
        const control = {turns: 0, seed: ''};
        const samples = new Array<number>(num);
        for (let i = 0; i < num; i++) {
          const res = runExe(exe, gen.num, battles, seed, options.warmup, random);
          samples[i] = res.bps;
          compare(name, control, res.turns, res.seed);
        }

        data[name] = samples;
      }
    }
  }

  return data;
};

const parse = (file: string) => {
  const data: {[name: string]: number[]} = {};
  const lines = fs.readFileSync(file, 'utf8').trim().split('\n');
  for (const line of lines) {
    const [name, s] = line.split('\t');
    data[name] = s.split(',').map(Number);
  }
  return data;
};

export const comparison = async (
  gens: Generations,
  battles: number,
  seed: number[],
  options: TeamFlags = {},
) => {
  const results: {[format: string]: {[config: string]: bigint}} = {};
  const teamModes = resolveTeamModes(options);
  buildBenchmark(ROOT, path.resolve(ROOT, 'build'), {showdown: true});

  for (const gen of gens) {
    if (gen.num > 1) break;
    patch.generation(gen);
    const format = formatFor(gen);
    const competitiveTeams = teamModes.includes(false) ? loadTeams(gen.num) : undefined;

    const warmup = defaultWarmup(battles);
    for (const random of teamModes) {
      const teams = random ? undefined : competitiveTeams;
      const name = generationName(format, false, random);
      results[name] = {};
      const control = {turns: 0, seed: ''};

      for (const config in CONFIGURATIONS) {
        const code = CONFIGURATIONS[config];

        if (code.warmup) {
          // Must use a different PRNG than the one used for the actual test
          const prng = PRNG.get(seed.join(',') as PRNGSeed);
          // We ignore the result - only the data from the actual test matters
          await code.run(gen, format, prng, warmup, teams);
          // @ts-ignore
          if (global.gc) global.gc();
        }

        const prng = PRNG.get(seed.join(',') as PRNGSeed);
        const [duration, turns, final] = await code.run(gen, format, prng, battles, teams);
        compare(config, control, turns, final);
        results[name][config] = duration;
      }
    }
  }

  return results;
};

export interface ConfigFlags {
  cartridge?: boolean;
  showdown?: boolean;
  log?: boolean;
  chance?: boolean;
  calc?: boolean;
  desyncs?: boolean;
  matrix?: boolean;
  zigOpts?: string[];
}

export const resolveConfigs = (flags: ConfigFlags): BuildConfig[] => {
  if (flags.matrix && (flags.log || flags.chance || flags.calc)) {
    throw new Error('Cannot combine --matrix with --log, --chance, or --calc');
  }
  const modes = flags.cartridge && !flags.showdown
    ? [false]
    : flags.showdown && !flags.cartridge
      ? [true]
      : [true, false];
  const featureSets = flags.matrix
    ? [{log: false, chance: false, calc: false}, {log: true, chance: true, calc: true}]
    : [{log: !!flags.log, chance: !!flags.chance, calc: !!flags.calc}];

  const configs: BuildConfig[] = [];
  for (const features of featureSets) {
    for (const showdown of modes) {
      configs.push({
        showdown,
        ...features,
        ...(flags.desyncs === false && !showdown ? {desyncs: false} : {}),
        ...(flags.zigOpts?.length ? {zigOpts: flags.zigOpts} : {}),
      });
    }
  }
  return configs;
};

export interface CompareOptions extends TeamFlags {
  baselineRef: string;
  candidateRef?: string;
  configs: BuildConfig[];
  gen: number;
  iterations: number;
  battles: number;
  seed: number[];
  warmup?: number;
  allowDiff?: boolean;
}

export const parseCompare = (spec: string): {baselineRef: string; candidateRef?: string} => {
  const idx = spec.indexOf('..');
  if (idx === -1) {
    if (!spec) throw new Error('Expected non-empty git ref for --compare');
    return {baselineRef: spec};
  }
  const baselineRef = spec.slice(0, idx);
  const candidateRef = spec.slice(idx + 2) || undefined;
  if (!baselineRef || candidateRef?.includes('..')) {
    throw new Error(`Invalid --compare range: '${spec}'`);
  }
  return {baselineRef, candidateRef};
};

export const compareRefs = (
  gens: Generations,
  opts: CompareOptions,
): {
  before: {[name: string]: number[]};
  after: {[name: string]: number[]};
  meta: {[name: string]: ComparisonMeta};
} => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'pkmn-bench-'));
  const worktrees: string[] = [];
  let cleaned = false;

  const cleanup = () => {
    if (cleaned) return;
    cleaned = true;
    for (const wt of worktrees) {
      try {
        execFileSync('git', ['worktree', 'remove', '--force', wt], {
          cwd: ROOT,
          stdio: 'ignore',
        });
      } catch {
        // Best-effort worktree teardown; rmSync below removes any leftover directory.
      }
    }
    fs.rmSync(tmp, {recursive: true, force: true});
  };

  const onSignal = (signal: NodeJS.Signals) => {
    cleanup();
    process.exit(signal === 'SIGINT' ? 130 : 143);
  };
  process.once('SIGINT', onSignal);
  process.once('SIGTERM', onSignal);

  const addWorktree = (label: string, ref: string) => {
    const dir = path.join(tmp, `wt-${label}`);
    execFileSync('git', ['worktree', 'add', '--detach', dir, ref], {
      cwd: ROOT,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    worktrees.push(dir);
    return dir;
  };

  try {
    const baseDir = addWorktree('base', opts.baselineRef);
    const candDir = opts.candidateRef ? addWorktree('cand', opts.candidateRef) : ROOT;

    const before: {[name: string]: number[]} = {};
    const after: {[name: string]: number[]} = {};
    const meta: {[name: string]: ComparisonMeta} = {};

    const gen = gens.get(opts.gen);
    patch.generation(gen);
    const format = formatFor(gen);
    const teamModes = resolveTeamModes(opts);

    for (let i = 0; i < opts.configs.length; i++) {
      const config = opts.configs[i];
      const baseExe = buildBenchmark(baseDir, path.join(tmp, `base-${i}`), config);
      const candExe = buildBenchmark(candDir, path.join(tmp, `cand-${i}`), config);
      for (const random of teamModes) {
        const name = configName(format, config, random);
        const res = interleave({
          name,
          baseline: baseExe,
          candidate: candExe,
          gen: opts.gen,
          iterations: opts.iterations,
          battles: opts.battles,
          seed: opts.seed,
          warmup: opts.warmup,
          random,
          allowDiff: opts.allowDiff,
        });
        before[name] = res.before;
        after[name] = res.after;
        meta[name] = res.meta;
      }
    }

    return {before, after, meta};
  } finally {
    process.removeListener('SIGINT', onSignal);
    process.removeListener('SIGTERM', onSignal);
    cleanup();
  }
};

const toStringArray = (val?: string | string[]): string[] =>
  val === undefined ? [] : Array.isArray(val) ? val : [val];

const usage = (msg?: string): never => {
  if (msg) console.error(msg);
  console.error(
    'Usage: benchmark [before.tsv] [options]\n\n' +
    'Modes:\n' +
    '  (default)                           Compare libpkmn, @pkmn/engine, and DirectBattle\n' +
    '  --iterations=<N>                    Collect N libpkmn samples (TSV, --summary, or diff)\n' +
    '  --compare=<ref>[..<ref>]            Interleaved A/B vs git ref (or between two refs)\n' +
    '  --baseline=<bin> --candidate=<bin>  Interleaved A/B comparison of two binaries\n\n' +
    'Options:\n' +
    '  --battles=<N>                       Battles per run (default: 10000; 100000 for A/B)\n' +
    '  --iterations=<N>                    Samples / interleaved pairs (default: 30 for A/B)\n' +
    '  --warmup=<N>                        Warmup battles per run\n' +
    '  --gen=<N>                           Generation number (default: 1)\n' +
    '  --seed=<seed>                       PRNG seed as a,b,c,d or u64/0x... (default: 1,2,3,4)\n' +
    '  --random                            Use random Challenge Cup teams\n' +
    '  --all                               Run both competitive and random team benchmarks\n' +
    '  --cartridge                         Run cartridge mode (-Dshowdown=false)\n' +
    '  --showdown                          Run Pokémon Showdown mode (-Dshowdown=true)\n' +
    '  --log, --chance, --calc             Enable Zig build feature flags\n' +
    '  --no-desyncs                        Disable cartridge desyncs (-Ddesyncs=false)\n' +
    '  --matrix                            Run bare and -Dlog -Dchance -Dcalc configs\n' +
    '  --zig-opt=<flag>                    Extra zig build flag (repeatable)\n' +
    '  --summary=<text|json>               Summarize samples instead of printing TSV\n' +
    '  --json                              Emit structured JSON for regression/A/B comparison\n' +
    '  --allow-diff                        Allow baseline/candidate checksum mismatch\n' +
    '  --name=<label>                      Label for --baseline/--candidate output\n' +
    '  -h, --help                          Show this help message',
  );
  process.exit(msg ? 1 : 0);
};

if (require.main === module) {
  (async () => {
    const argv = minimist(process.argv.slice(2), {
      boolean: [
        'help', 'cartridge', 'showdown', 'log', 'chance', 'calc',
        'desyncs', 'matrix', 'json', 'allow-diff', 'random', 'all',
      ],
      string: ['seed', 'summary', 'baseline', 'candidate', 'compare', 'zig-opt', 'name'],
      default: {desyncs: true},
      alias: {h: 'help'},
    });
    if (argv.help) usage();

    const gens = new Generations(Dex as any);
    const seed = parseSeed(argv.seed);
    const genNum = argv.gen !== undefined ? Number(argv.gen) : 1;
    const warmup = argv.warmup !== undefined ? Number(argv.warmup) : undefined;
    const previous = argv._.length ? parse(argv._[0]) : undefined;
    const isBinaryCompare = Boolean(argv.baseline || argv.candidate);
    const isRefCompare = argv.compare !== undefined;
    const isAB = isBinaryCompare || isRefCompare;

    if (argv._.length > 1) {
      usage(`Expected at most one file argument, got: ${argv._.join(' ')}`);
    } else if (argv.summary && !['text', 'json'].includes(argv.summary)) {
      usage(`Expected 'text' or 'json' summary format, not '${argv.summary}'`);
    } else if (argv.iterations && argv.summary && previous) {
      usage('Combination of --iterations, --summary, and a file is illegal');
    } else if (previous && !(argv.iterations || argv.summary)) {
      usage('Expected either --iterations or --summary with a file');
    } else if (isBinaryCompare && isRefCompare) {
      usage('Cannot combine --compare with --baseline/--candidate');
    } else if (isBinaryCompare && !(argv.baseline && argv.candidate)) {
      usage('Must provide both --baseline and --candidate');
    } else if (isAB && (previous || argv.summary)) {
      usage('Cannot combine --compare or --baseline/--candidate with a file or --summary');
    } else if (argv.random && argv.all) {
      usage('Cannot combine --random with --all');
    }

    const battles = argv.battles !== undefined
      ? Number(argv.battles)
      : (isAB ? 100_000 : 10_000);

    const summary = (data: {[name: string]: number[]}) => {
      const summaries = Object.entries(data).map(([k, v]) => summarize(k, v, argv.summary));
      if (argv.summary === 'json') {
        console.log(JSON.stringify(summaries, null, 2));
      } else {
        for (const {name, unit, value, range, extra} of summaries) {
          const r = range.startsWith('±') ? ` ± ${range.slice(1)}` : '';
          console.log(`${name}: ${value}${r} ${unit} ${extra}`);
        }
      }
    };

    const resolveSelectedConfigs = () => resolveConfigs({
      cartridge: !!argv.cartridge,
      showdown: !!argv.showdown,
      log: !!argv.log,
      chance: !!argv.chance,
      calc: !!argv.calc,
      desyncs: argv.desyncs,
      matrix: !!argv.matrix,
      zigOpts: toStringArray(argv['zig-opt']),
    });

    const teamFlags: TeamFlags = {random: !!argv.random, all: !!argv.all};

    if (isRefCompare) {
      const {baselineRef, candidateRef} = parseCompare(argv.compare);
      const num = argv.iterations !== undefined ? Number(argv.iterations) : 30;
      const {before, after, meta} = compareRefs(gens, {
        baselineRef,
        candidateRef,
        configs: resolveSelectedConfigs(),
        gen: genNum,
        iterations: num,
        battles,
        seed,
        warmup,
        ...teamFlags,
        allowDiff: !!argv['allow-diff'],
      });
      const prng = PRNG.get(seed.join(',') as PRNGSeed);
      regression(
        before,
        after,
        (min, max) => prng.random(min, max),
        {paired: true, meta, json: !!argv.json},
      );
    } else if (isBinaryCompare) {
      const num = argv.iterations !== undefined ? Number(argv.iterations) : 30;
      const baseName = argv.name || NAMES[genNum - 1] || `Gen ${genNum}`;
      const teamModes = resolveTeamModes(teamFlags);
      const before: {[name: string]: number[]} = {};
      const after: {[name: string]: number[]} = {};
      const meta: {[name: string]: ComparisonMeta} = {};
      for (const random of teamModes) {
        const name = random ? `${baseName} (random)` : baseName;
        const res = interleave({
          name,
          baseline: path.resolve(argv.baseline),
          candidate: path.resolve(argv.candidate),
          gen: genNum,
          iterations: num,
          battles,
          seed,
          warmup,
          random,
          allowDiff: !!argv['allow-diff'],
        });
        before[name] = res.before;
        after[name] = res.after;
        meta[name] = res.meta;
      }
      const prng = PRNG.get(seed.join(',') as PRNGSeed);
      regression(
        before,
        after,
        (min, max) => prng.random(min, max),
        {paired: true, meta, json: !!argv.json},
      );
    } else if (argv.iterations) {
      const data = iterations(gens, Number(argv.iterations), battles, seed, {
        configs: resolveSelectedConfigs(),
        gen: genNum,
        warmup,
        ...teamFlags,
      });
      if (argv.summary) {
        summary(data);
      } else if (previous) {
        const prng = PRNG.get(seed.join(',') as PRNGSeed);
        regression(previous, data, (min, max) => prng.random(min, max), {json: !!argv.json});
      } else {
        for (const [name, samples] of Object.entries(data)) {
          console.log(`${name}\t${samples.join(',')}`);
        }
      }
    } else if (previous) {
      summary(previous);
    } else {
      const results = await comparison(gens, battles, seed, teamFlags);

      const display = (durations: {[config: string]: bigint}) => {
        const out = {} as {[config: string]: string};
        const min = Object.values(durations).reduce((m, e) => e < m ? e : m);
        for (const config in durations) {
          out[config] = prettyTime(Number(durations[config]));
          if (durations[config] !== min) {
            out[config] += ` (${decimal(Number(durations[config] * 1000n / min) / 1000)}×)`;
          }
        }
        return out;
      };

      let configs: string[] | undefined = undefined;
      for (const name in results) {
        if (!configs) {
          // TODO: use table from stats.ts
          configs = Object.keys(results[name]).reverse();
          console.log(`|Generation|\`${configs.join('`|`')}\`|`);
          console.log(`|-|${'-|'.repeat(configs.length)}`);
        }
        const processed = display(results[name]);
        console.log(`|**${name}**|${configs.map(c => processed[c]).join('|')}|`);
      }
    }
  })().catch(err => {
    console.error(err);
    process.exit(1);
  });
}
