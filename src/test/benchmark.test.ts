import {execFileSync} from 'child_process';
import * as fs from 'fs';
import * as os from 'os';
import * as path from 'path';

import {Generations, ID} from '@pkmn/data';
import {Dex} from '@pkmn/sim';

import * as addon from '../pkg/addon';
import {LAYOUT} from '../pkg/data';

import {
  benchmarkExe,
  buildBenchmark,
  compareRefs,
  comparison,
  configName,
  interleave,
  iterations,
  loadTeams,
  parseCompare,
  parseSeed,
  resolveConfigs,
  resolveTeamModes,
  zigBuildArgs,
} from './benchmark';

const ROOT = path.resolve(__dirname, '..', '..');

describe('benchmark', () => {
  const gens = new Generations(Dex as any);

  describe('parseSeed', () => {
    test('defaults to [1, 2, 3, 4]', () => {
      expect(parseSeed()).toEqual([1, 2, 3, 4]);
    });

    test('parses comma-separated 16-bit tuples', () => {
      expect(parseSeed('10,20,30,40')).toEqual([10, 20, 30, 40]);
    });

    test('parses hex u64 strings', () => {
      expect(parseSeed('0x0001000200030004')).toEqual([1, 2, 3, 4]);
    });

    test('rejects out-of-range seeds', () => {
      expect(() => parseSeed('1,2,3,70000')).toThrow(/Invalid seed/);
      expect(() => parseSeed('-1')).toThrow(/Invalid seed/);
    });
  });

  describe('parseCompare', () => {
    test('parses single baseline ref', () => {
      expect(parseCompare('HEAD')).toEqual({baselineRef: 'HEAD'});
    });

    test('parses refA..refB range', () => {
      expect(parseCompare('main..feature')).toEqual({
        baselineRef: 'main',
        candidateRef: 'feature',
      });
    });

    test('treats trailing dots as comparing against working tree', () => {
      expect(parseCompare('HEAD~1..')).toEqual({baselineRef: 'HEAD~1', candidateRef: undefined});
    });

    test('rejects invalid compare ranges', () => {
      expect(() => parseCompare('')).toThrow(/Expected non-empty/);
      expect(() => parseCompare('..HEAD')).toThrow(/Invalid --compare/);
      expect(() => parseCompare('a..b..c')).toThrow(/Invalid --compare/);
    });
  });

  describe('resolveConfigs', () => {
    test('defaults to showdown plus cartridge', () => {
      expect(resolveConfigs({}).map(zigBuildArgs)).toEqual([
        ['-Dshowdown=true'],
        ['-Dshowdown=false'],
      ]);
    });

    test('filters to cartridge only', () => {
      expect(resolveConfigs({cartridge: true, log: true}).map(zigBuildArgs)).toEqual([
        ['-Dshowdown=false', '-Dlog'],
      ]);
    });

    test('expands matrix into bare plus instrumented configs', () => {
      expect(resolveConfigs({matrix: true}).map(zigBuildArgs)).toEqual([
        ['-Dshowdown=true'],
        ['-Dshowdown=false'],
        ['-Dshowdown=true', '-Dlog', '-Dchance', '-Dcalc'],
        ['-Dshowdown=false', '-Dlog', '-Dchance', '-Dcalc'],
      ]);
    });

    test('rejects combining matrix with explicit feature flags', () => {
      expect(() => resolveConfigs({matrix: true, log: true})).toThrow(/Cannot combine --matrix/);
    });

    test('formats base names without extra tags', () => {
      const format = 'gen1ou' as ID;
      expect(configName(format, {showdown: false})).toBe('RBY');
      expect(configName(format, {showdown: true})).toBe('RBY (showdown)');
      expect(configName(format, {showdown: false, log: true, chance: true})).toBe(
        'RBY (log, chance)',
      );
    });

    test('includes random tag when random mode is enabled', () => {
      const format = 'gen1ou' as ID;
      expect(configName(format, {showdown: false}, true)).toBe('RBY (random)');
      expect(configName(format, {showdown: true}, true)).toBe('RBY (showdown, random)');
      expect(configName(format, {showdown: false, log: true}, true)).toBe('RBY (random, log)');
    });
  });

  describe('resolveTeamModes', () => {
    test('defaults to competitive teams', () => {
      expect(resolveTeamModes({})).toEqual([false]);
    });

    test('selects random teams when random is set', () => {
      expect(resolveTeamModes({random: true})).toEqual([true]);
    });

    test('expands all into competitive plus random', () => {
      expect(resolveTeamModes({all: true})).toEqual([false, true]);
    });

    test('rejects combining random with all', () => {
      expect(() => resolveTeamModes({random: true, all: true})).toThrow(/Cannot combine --random/);
    });
  });

  describe('loadTeams', () => {
    test('loads all canonicalized gen1ou teams', () => {
      const teams = loadTeams(1);
      expect(teams).toHaveLength(102);
      for (const team of teams) {
        expect(team).toHaveLength(6);
        for (const set of team) {
          expect(set.species).toBeTruthy();
          expect(set.moves).toHaveLength(4);
          expect(set.evs).toEqual({hp: 252, atk: 252, def: 252, spa: 252, spd: 252, spe: 252});
        }
      }
    });

    test('matches precomputed gen1ou binary fixture size', () => {
      const teams = loadTeams(1);
      const bin = path.resolve(ROOT, 'src', 'test', 'fixtures', 'teams', 'gen1ou.bin');
      expect(fs.statSync(bin).size).toBe(teams.length * LAYOUT[0].sizes.Team);
    });
  });

  describe('benchmarkExe', () => {
    test('omits executable extension on POSIX platforms', () => {
      expect(benchmarkExe('/tmp/out', false, 'linux')).toBe(
        path.resolve('/tmp/out', 'bin', 'benchmark'),
      );
      expect(benchmarkExe('/tmp/out', true, 'darwin')).toBe(
        path.resolve('/tmp/out', 'bin', 'benchmark-showdown'),
      );
    });

    test('appends .exe extension on Windows', () => {
      expect(benchmarkExe('/tmp/out', false, 'win32')).toBe(
        path.resolve('/tmp/out', 'bin', 'benchmark.exe'),
      );
      expect(benchmarkExe('/tmp/out', true, 'win32')).toBe(
        path.resolve('/tmp/out', 'bin', 'benchmark-showdown.exe'),
      );
    });
  });

  test('buildBenchmark installs only the benchmark binary', () => {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'pkmn-bench-test-'));
    try {
      const exe = buildBenchmark(ROOT, tmp, {showdown: false});
      expect(fs.existsSync(exe)).toBe(true);
      const bins = fs.readdirSync(path.join(tmp, 'bin')).filter(f => !f.endsWith('.pdb'));
      expect(bins).toEqual([path.basename(exe)]);
    } finally {
      fs.rmSync(tmp, {recursive: true, force: true});
    }
  });

  test('iterations', () => {
    const data = iterations(gens, 10, 10, [1, 2, 3, 4]);
    expect(Object.keys(data)).toEqual(['RBY (showdown)', 'RBY']);
  });

  test('iterations reports both modes with all', () => {
    const data = iterations(gens, 2, 10, [1, 2, 3, 4], {all: true});
    expect(Object.keys(data)).toEqual([
      'RBY (showdown)',
      'RBY (showdown, random)',
      'RBY',
      'RBY (random)',
    ]);
  });

  (addon.supports(true) ? test : test.skip)('comparison', async () => {
    const results = await comparison(gens, 10, [1, 2, 3, 4]);
    expect(Object.keys(results)).toEqual(['RBY']);
  });

  (addon.supports(true) ? test : test.skip)('comparison reports both modes with all', async () => {
    const results = await comparison(gens, 10, [1, 2, 3, 4], {all: true});
    expect(Object.keys(results)).toEqual(['RBY', 'RBY (random)']);
  });

  test('interleave verifies matching checksums', () => {
    const prefix = path.resolve(ROOT, 'build');
    const exe = buildBenchmark(ROOT, prefix, {showdown: false});
    const res = interleave({
      name: 'RBY',
      baseline: exe,
      candidate: exe,
      gen: 1,
      iterations: 2,
      battles: 10,
      seed: [1, 2, 3, 4],
    });
    expect(res.before).toHaveLength(2);
    expect(res.after).toHaveLength(2);
    expect(res.meta.matched).toBe(2);
    expect(res.meta.total).toBe(2);
    expect(res.meta.before?.turns).toBe(res.meta.after?.turns);
  });

  test('interleave supports random mode with distinct checksums from competitive mode', () => {
    const prefix = path.resolve(ROOT, 'build');
    const exe = buildBenchmark(ROOT, prefix, {showdown: false});
    const competitive = interleave({
      name: 'RBY',
      baseline: exe,
      candidate: exe,
      gen: 1,
      iterations: 2,
      battles: 10,
      seed: [1, 2, 3, 4],
    });
    const random = interleave({
      name: 'RBY (random)',
      baseline: exe,
      candidate: exe,
      gen: 1,
      iterations: 2,
      battles: 10,
      seed: [1, 2, 3, 4],
      random: true,
    });
    expect(random.meta.matched).toBe(2);
    expect(random.meta.before?.seed).not.toBe(competitive.meta.before?.seed);
  });

  test('interleave rejects checksum mismatch unless allowDiff is set', () => {
    const prefix = path.resolve(ROOT, 'build');
    const cartridge = buildBenchmark(ROOT, prefix, {showdown: false});
    const showdown = buildBenchmark(ROOT, prefix, {showdown: true});
    const opts = {
      name: 'RBY',
      baseline: cartridge,
      candidate: showdown,
      gen: 1,
      iterations: 1,
      battles: 10,
      seed: [1, 2, 3, 4],
    };
    expect(() => interleave(opts)).toThrow(/Checksum mismatch/);
    const res = interleave({...opts, allowDiff: true});
    expect(res.meta.matched).toBe(0);
  });

  test('compareRefs runs worktree comparison cleanly', () => {
    const beforeWorktrees = execFileSync('git', ['worktree', 'list'], {
      cwd: ROOT,
      encoding: 'utf8',
    });
    const res = compareRefs(gens, {
      baselineRef: 'HEAD',
      candidateRef: 'HEAD',
      configs: [{showdown: false}],
      gen: 1,
      iterations: 2,
      battles: 10,
      seed: [1, 2, 3, 4],
    });
    expect(res.before['RBY']).toHaveLength(2);
    expect(res.after['RBY']).toHaveLength(2);
    expect(res.meta['RBY'].matched).toBe(2);
    const afterWorktrees = execFileSync('git', ['worktree', 'list'], {
      cwd: ROOT,
      encoding: 'utf8',
    });
    expect(afterWorktrees).toBe(beforeWorktrees);
  });
});
