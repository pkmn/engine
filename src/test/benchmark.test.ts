import {execFileSync} from 'child_process';
import * as path from 'path';

import {Generations, ID} from '@pkmn/data';
import {Dex} from '@pkmn/sim';

import * as addon from '../pkg/addon';

import {
  buildBenchmark,
  compareRefs,
  comparison,
  configName,
  interleave,
  iterations,
  parseCompare,
  parseSeed,
  resolveConfigs,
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
  });

  test('iterations', () => {
    expect(() => iterations(gens, 10, 10, [1, 2, 3, 4])).not.toThrow();
  });

  (addon.supports(true) ? test : test.skip)('comparison', () =>
    expect(comparison(gens, 10, [1, 2, 3, 4])).resolves.toBeDefined());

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
