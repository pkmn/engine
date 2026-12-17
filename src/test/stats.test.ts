import {PRNG} from '@pkmn/sim';

import {
  analyze,
  bootstrap,
  clean,
  decimal,
  formatReport,
  mannWhitney,
  pairedBootstrap,
  prettyTime,
  summarize,
  wilcoxon,
} from './stats';

const seeded = (seed = '1,2,3,4') => {
  const prng = PRNG.get(seed as any);
  return (min: number, max: number) => prng.random(min, max);
};

describe('stats', () => {
  describe('clean', () => {
    test('separates extreme MAD outliers', () => {
      const [cleaned, outliers] = clean([100, 101, 99, 100, 102, 98, 100, 500]);
      expect(outliers).toEqual([500]);
      expect(cleaned).toHaveLength(7);
    });

    test('keeps all samples when MAD is zero', () => {
      const [cleaned, outliers] = clean([100, 100, 100, 100, 101]);
      expect(outliers).toEqual([]);
      expect(cleaned).toEqual([100, 100, 100, 100, 101]);
    });
  });

  describe('summarize', () => {
    test('sorts dropped outliers numerically in json mode', () => {
      const res = summarize('RBY', [100, 101, 99, 100, 102, 98, 100, 10000, 2000], 'json');
      expect(res.extra).toContain('(dropped: 2000, 10000)');
    });

    test('reports outlier count in text mode', () => {
      const res = summarize('RBY', [100, 101, 99, 100, 102, 98, 100, 500], 'text');
      expect(res.unit).toBe('battles/sec');
      expect(res.value).toBe(100);
      expect(res.extra).toContain('(1)');
    });
  });

  describe('mannWhitney', () => {
    test('detects faster candidate via negative Z', () => {
      const before = Array.from({length: 20}, (_, i) => 1000 + i);
      const after = Array.from({length: 20}, (_, i) => 900 + i);
      const res = mannWhitney(before, after);
      expect(res.significant).toBe(true);
      expect(res.direction).toBe(1);
      expect(res.z).toBeLessThan(-5);
      expect(res.p).toBeLessThan(0.0001);
    });

    test('detects slower candidate via positive Z', () => {
      const before = Array.from({length: 20}, (_, i) => 900 + i);
      const after = Array.from({length: 20}, (_, i) => 1000 + i);
      const res = mannWhitney(before, after);
      expect(res.significant).toBe(true);
      expect(res.direction).toBe(-1);
      expect(res.z).toBeGreaterThan(5);
    });

    test('reports neutral for identical distributions', () => {
      const samples = Array.from({length: 20}, (_, i) => 1000 + i);
      const res = mannWhitney(samples, samples.slice());
      expect(res.significant).toBe(false);
      expect(res.direction).toBe(0);
      expect(res.z).toBe(0);
      expect(res.p).toBeCloseTo(1, 5);
    });

    test('uses exact U table for small samples', () => {
      const before = [100, 101, 102, 103, 104];
      const after = [90, 91, 92, 93, 94];
      const res = mannWhitney(before, after);
      expect(res.stat).toBe(0);
      expect(res.significant).toBe(true);
      expect(res.direction).toBe(1);
    });
  });

  describe('wilcoxon', () => {
    test('computes exact small-sample p-value at n=6', () => {
      const before = [100, 100, 100, 100, 100, 100];
      const after = [99, 98, 97, 96, 95, 94];
      const res = wilcoxon(before, after);
      expect(res.stat).toBe(0);
      expect(res.p).toBeCloseTo(2 / 64, 10);
      expect(res.significant).toBe(true);
      expect(res.direction).toBe(1);
      expect(res.z).toBeLessThan(0);
    });

    test('returns non-significant at n=5 even with all differences negative', () => {
      const before = [100, 100, 100, 100, 100];
      const after = [99, 98, 97, 96, 95];
      const res = wilcoxon(before, after);
      expect(res.p).toBeCloseTo(2 / 32, 10);
      expect(res.significant).toBe(false);
      expect(res.direction).toBe(0);
    });

    test('detects consistent paired shift masked by large between-round drift', () => {
      const before = Array.from({length: 30}, (_, i) => 1000 + (i - 15) * 15);
      const after = before.map(b => b * 0.98);
      const mw = mannWhitney(before, after);
      const wx = wilcoxon(before, after);
      expect(mw.significant).toBe(false);
      expect(wx.significant).toBe(true);
      expect(wx.direction).toBe(1);
      expect(wx.z).toBeLessThan(-4);
    });

    test('rejects unequal paired lengths', () => {
      expect(() => wilcoxon([1, 2], [1])).toThrow(/equal length/);
    });
  });

  describe('bootstrap', () => {
    test('computes exact -50% time delta for 2x speedup', () => {
      const before = Array.from({length: 20}, () => 10_000);
      const after = Array.from({length: 20}, () => 5_000);
      const res = bootstrap(before, after, seeded());
      expect(res.d50.delta).toBeCloseTo(-0.5, 10);
      expect(res.d50.lo).toBeCloseTo(-0.5, 10);
      expect(res.d50.hi).toBeCloseTo(-0.5, 10);
      expect(res.d99.delta).toBeCloseTo(-0.5, 10);
    });

    test('computes tight full-n percentile CI on spread samples', () => {
      // With n=30 uniformly spaced in [985..1014], full-n median CI half-width is ~0.9%;
      // n/3 subsampling inflates it to ~1.6%.
      const before = Array.from({length: 30}, (_, i) => 985 + i);
      const after = before.map(v => v * 0.98);
      const res = bootstrap(before, after, seeded());
      expect(res.d50.delta).toBeCloseTo(-0.02, 5);
      expect(res.d50.hi).toBeLessThan(0);
      expect(res.d50.hi - res.d50.lo).toBeLessThan(0.02);
    });
  });

  describe('pairedBootstrap', () => {
    test('yields tight CI under large common-mode drift', () => {
      const before = Array.from({length: 30}, (_, i) => 1000 + i * 20);
      const after = before.map((b, i) => b * (0.97 + (i % 3 - 1) * 0.002));
      const res = pairedBootstrap(before, after, seeded());
      expect(res.significant).toBe(true);
      expect(res.direction).toBe(1);
      expect(res.delta).toBeCloseTo(-0.03, 3);
      expect(res.hi - res.lo).toBeLessThan(0.01);
    });
  });

  describe('analyze', () => {
    test('converts 2x throughput gain to -50% time delta', () => {
      const before = Array.from({length: 20}, () => 100_000);
      const after = Array.from({length: 20}, () => 200_000);
      const report = analyze('RBY', before, after, seeded(), true);
      expect(report.timeDelta).toBeCloseTo(-0.5, 10);
      expect(report.throughputDelta).toBeCloseTo(1.0, 10);
      expect(report.before.nsPerBattle).toBeCloseTo(10_000, 5);
      expect(report.after.nsPerBattle).toBeCloseTo(5_000, 5);
      expect(report.percentiles.d50.delta).toBeCloseTo(-0.5, 10);
      expect(report.pairedDelta?.delta).toBeCloseTo(-0.5, 10);
    });

    test('omits paired metrics when paired is false', () => {
      const before = Array.from({length: 10}, (_, i) => 100_000 + i * 100);
      const after = Array.from({length: 10}, (_, i) => 100_000 + i * 100);
      const report = analyze('RBY', before, after, seeded(), false);
      expect(report.pairedDelta).toBeUndefined();
      expect(report.wilcoxon).toBeUndefined();
    });
  });

  describe('formatting', () => {
    test('formats prettyTime across units', () => {
      expect(prettyTime(500)).toBe('500 ns');
      expect(prettyTime(7220)).toBe('7.22 μs');
      expect(prettyTime(12_500_000)).toBe('12.5 ms');
      expect(prettyTime(2_500_000_000)).toBe('2.50 s');
    });

    test('formats decimal precision tiers', () => {
      expect(decimal(0.1234)).toBe('0.123');
      expect(decimal(1.234)).toBe('1.23');
      expect(decimal(12.34)).toBe('12.3');
      expect(decimal(123.4)).toBe('123');
    });

    test('renders metadata lines in formatReport', () => {
      const before = Array.from({length: 20}, (_, i) => 100_000 + i * 10);
      const after = Array.from({length: 20}, (_, i) => 105_000 + i * 10);
      const report = analyze('RBY (cartridge)', before, after, seeded(), true, {
        before: {turns: 1638176, seed: '123', textBytes: 131383},
        after: {turns: 1638176, seed: '123', textBytes: 128639},
        matched: 20,
        total: 20,
      });
      const text = formatReport(report, true);
      expect(text).toContain('Wilcoxon Z =');
      expect(text).toContain('Mann-Whitney Z =');
      expect(text).toContain('20/20 matched');
      expect(text).toContain('131,383 → 128,639 B');
      expect(text).toContain('d50 (time)');
    });
  });
});
