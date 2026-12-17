import {table} from 'table';
import {Stats} from 'trakr';

export interface Summary {
  name: string;
  unit: string;
  value: number;
  range: string;
  extra: string;
}

export interface Interval {
  delta: number;
  lo: number;
  hi: number;
}

export interface TestResult {
  stat: number;
  z: number;
  p: number;
  significant: boolean;
  direction: -1 | 0 | 1;
}

export interface SampleMeta {
  turns?: number;
  seed?: string;
  textBytes?: number;
}

export interface ComparisonMeta {
  before?: SampleMeta;
  after?: SampleMeta;
  matched?: number;
  total?: number;
}

export interface ComparisonReport {
  name: string;
  paired: boolean;
  before: Summary & {nsPerBattle: number};
  after: Summary & {nsPerBattle: number};
  timeDelta: number;
  throughputDelta: number;
  pairedDelta?: Interval & {significant: boolean; direction: -1 | 0 | 1};
  percentiles: {d50: Interval; d90: Interval; d95: Interval; d99: Interval};
  mannWhitney: TestResult;
  wilcoxon?: TestResult;
  meta?: ComparisonMeta;
}

export interface RegressionOptions {
  paired?: boolean;
  meta?: {[name: string]: ComparisonMeta};
  json?: boolean;
  md?: boolean;
}

// Separate outliers from clean samples using MAD outlier detection with what is
// approximately a three-sigma cutoff (corresponding to roughly ~99.7% of values
// assuming the data is normally distributed), as set forth in "Detecting
// outliers: Do not use standard deviation around the mean, use absolute
// deviation around the median" - C. Leys et al
export const clean = (samples: number[], n = 3): [number[], number[]] => {
  const stats = Stats.compute(samples);
  const deviations = samples.map(s => Math.abs(s - stats.p50));
  const mad = Stats.median(deviations);
  if (mad === 0) return [samples.slice(), []];
  const b = n * 1.4826;
  const cleaned: number[] = [];
  const outliers: number[] = [];
  for (let i = 0; i < samples.length; i++) {
    (deviations[i] / mad > b ? outliers : cleaned).push(samples[i]);
  }
  return [cleaned, outliers];
};

export const summarize = (name: string, samples: number[], summary: 'text' | 'json'): Summary => {
  const [cleaned, outliers] = clean(samples);
  const stats = Stats.compute(cleaned);
  let extra = `[${stats.min} .. ${stats.max}]`;
  if (outliers.length) {
    extra += summary === 'text'
      ? ` (${outliers.length})`
      : ` (dropped: ${outliers.sort((a, b) => a - b).join(', ')})`;
  }

  return {
    name,
    unit: 'battles/sec',
    value: Math.round(stats.avg),
    range: isNaN(stats.rme) ? 'N/A' : `±${stats.rme.toFixed(2)}%`,
    extra,
  };
};

// Critical Mann-Whitney U-values for 95% confidence.
// For more info see http://www.saburchill.com/IBbiology/stats/003.html.
/* eslint-disable */
const TABLE = [
  [0, 1, 2],
  [1, 2, 3, 5],
  [1, 3, 5, 6, 8],
  [2, 4, 6, 8, 10, 13],
  [2, 4, 7, 10, 12, 15, 17],
  [3, 5, 8, 11, 14, 17, 20, 23],
  [3, 6, 9, 13, 16, 19, 23, 26, 30],
  [4, 7, 11, 14, 18, 22, 26, 29, 33, 37],
  [4, 8, 12, 16, 20, 24, 28, 33, 37, 41, 45],
  [5, 9, 13, 17, 22, 26, 31, 36, 40, 45, 50, 55],
  [5, 10, 14, 19, 24, 29, 34, 39, 44, 49, 54, 59, 64],
  [6, 11, 15, 21, 26, 31, 37, 42, 47, 53, 59, 64, 70, 75],
  [6, 11, 17, 22, 28, 34, 39, 45, 51, 57, 63, 67, 75, 81, 87],
  [7, 12, 18, 24, 30, 36, 42, 48, 55, 61, 67, 74, 80, 86, 93, 99],
  [7, 13, 19, 25, 32, 38, 45, 52, 58, 65, 72, 78, 85, 92, 99, 106, 113],
  [8, 14, 20, 27, 34, 41, 48, 55, 62, 69, 76, 83, 90, 98, 105, 112, 119, 127],
  [8, 15, 22, 29, 36, 43, 50, 58, 65, 73, 80, 88, 96, 103, 111, 119, 126, 134, 142],
  [9, 16, 23, 30, 38, 45, 53, 61, 69, 77, 85, 93, 101, 109, 117, 125, 133, 141, 150, 158],
  [9, 17, 24, 32, 40, 48, 56, 64, 73, 81, 89, 98, 106, 115, 123, 132, 140, 149, 157, 166, 175],
  [10, 17, 25, 33, 42, 50, 59, 67, 76, 85, 94, 102, 111, 120, 129, 138, 147, 156, 165, 174, 183, 192],
  [10, 18, 27, 35, 44, 53, 62, 71, 80, 89, 98, 107, 117, 126, 135, 145, 154, 163, 173, 182, 192, 201, 211],
  [11, 19, 28, 37, 46, 55, 64, 74, 83, 93, 102, 112, 122, 132, 141, 151, 161, 171, 181, 191, 200, 210, 220, 230],
  [11, 20, 29, 38, 48, 57, 67, 77, 87, 97, 107, 118, 125, 138, 147, 158, 168, 178, 188, 199, 209, 219, 230, 240, 250],
  [12, 21, 30, 40, 50, 60, 70, 80, 90, 101, 111, 122, 132, 143, 154, 164, 175, 186, 196, 207, 218, 228, 239, 250, 261, 272],
  [13, 22, 32, 42, 52, 62, 73, 83, 94, 105, 116, 127, 138, 149, 160, 171, 182, 193, 204, 215, 226, 238, 249, 260, 271, 282, 294],
  [13, 23, 33, 43, 54, 65, 76, 87, 98, 109, 120, 131, 143, 154, 166, 177, 189, 200, 212, 223, 235, 247, 258, 270, 282, 293, 305, 317],
];
/* eslint-enable */

// Two-sided p-value for standard normal Z via Abramowitz & Stegun 7.1.26 erfc approximation
const erfc = (x: number) => {
  const t = 1 / (1 + 0.3275911 * x);
  const poly = t * (0.254829592 + t * (-0.284496736 + t * (
    1.421413741 + t * (-1.453152027 + t * 1.061405429)
  )));
  return poly * Math.exp(-x * x);
};

const normalP = (z: number) => erfc(Math.abs(z) / Math.SQRT2);

const tieCorrection = (values: number[]) => {
  const sorted = values.slice().sort((a, b) => a - b);
  let term = 0;
  let i = 0;
  while (i < sorted.length) {
    let j = i + 1;
    while (j < sorted.length && sorted[j] === sorted[i]) j++;
    const t = j - i;
    if (t > 1) term += t * t * t - t;
    i = j;
  }
  return term;
};

// Mann-Whitney U test on time-per-battle samples (lower is better).
// Negative Z indicates `after` takes less time (faster); direction=1 is faster, -1 is slower.
export const mannWhitney = (before: number[], after: number[]): TestResult => {
  const n1 = before.length;
  const n2 = after.length;
  if (!n1 || !n2 || before === after) {
    return {stat: 0, z: 0, p: 1, significant: false, direction: 0};
  }

  let uAfter = 0;
  for (const a of after) {
    for (const b of before) {
      if (a > b) uAfter += 1;
      else if (a === b) uAfter += 0.5;
    }
  }
  const uBefore = n1 * n2 - uAfter;
  const u = Math.min(uBefore, uAfter);

  const total = n1 + n2;
  const mean = (n1 * n2) / 2;
  const ties = tieCorrection([...before, ...after]);
  const variance = total > 1
    ? ((n1 * n2) / 12) * ((total + 1) - ties / (total * (total - 1)))
    : 0;
  const z = variance > 0 ? (uAfter - mean) / Math.sqrt(variance) : 0;
  const p = variance > 0 ? normalP(z) : 1;

  let significant = false;
  if (total > 30) {
    significant = Math.abs(z) > 1.96;
  } else {
    const max = Math.max(n1, n2);
    const min = Math.min(n1, n2);
    const critical = max < 5 || min < 3 ? -1 : TABLE[max - 5][min - 3];
    significant = u <= critical;
  }

  const direction: -1 | 0 | 1 = !significant || uAfter === uBefore
    ? 0
    : uAfter < uBefore ? 1 : -1;

  return {stat: u, z, p, significant, direction};
};

// Exact two-sided p-value for Wilcoxon signed-rank W with no ties (valid up to n <= 25)
const wilcoxonExactP = (n: number, w: number) => {
  const maxSum = Math.floor(w);
  const dp = new Float64Array(maxSum + 1);
  dp[0] = 1;
  for (let k = 1; k <= n; k++) {
    for (let s = maxSum; s >= k; s--) {
      dp[s] += dp[s - k];
    }
  }
  let count = 0;
  for (let s = 0; s <= maxSum; s++) count += dp[s];
  return Math.min(1, (2 * count) / Math.pow(2, n));
};

// Wilcoxon signed-rank test on paired time-per-battle samples (lower is better).
// Negative Z indicates `after` takes less time (faster); direction=1 is faster, -1 is slower.
export const wilcoxon = (before: number[], after: number[]): TestResult => {
  if (before.length !== after.length) {
    throw new Error(`Paired samples must have equal length (${before.length} vs ${after.length})`);
  }

  const diffs: {abs: number; sign: number}[] = [];
  for (let i = 0; i < before.length; i++) {
    const d = after[i] - before[i];
    if (d !== 0) diffs.push({abs: Math.abs(d), sign: d > 0 ? 1 : -1});
  }

  const n = diffs.length;
  if (n === 0) return {stat: 0, z: 0, p: 1, significant: false, direction: 0};

  diffs.sort((a, b) => a.abs - b.abs);
  let wPlus = 0;
  let wMinus = 0;
  let ties = 0;
  let i = 0;
  while (i < n) {
    let j = i + 1;
    while (j < n && diffs[j].abs === diffs[i].abs) j++;
    const rank = (i + 1 + j) / 2;
    const t = j - i;
    if (t > 1) ties += t * t * t - t;
    for (let k = i; k < j; k++) {
      if (diffs[k].sign > 0) wPlus += rank;
      else wMinus += rank;
    }
    i = j;
  }

  const mean = (n * (n + 1)) / 4;
  const variance = (n * (n + 1) * (2 * n + 1) - ties / 2) / 24;
  const z = variance > 0 ? (wPlus - mean) / Math.sqrt(variance) : 0;
  const w = Math.min(wPlus, wMinus);
  const p = n <= 25 && ties === 0
    ? wilcoxonExactP(n, w)
    : (variance > 0 ? normalP(z) : 1);
  const significant = p < 0.05;
  const direction: -1 | 0 | 1 = !significant || wPlus === wMinus
    ? 0
    : wPlus < wMinus ? 1 : -1;

  return {stat: w, z, p, significant, direction};
};

const defaultRandom = (min: number, max: number) => {
  min = Math.ceil(min);
  max = Math.floor(max);
  return Math.floor(Math.random() * (max - min)) + min;
};

const resample = (arr: number[], rand: (min: number, max: number) => number) => {
  const n = arr.length;
  const out = new Array<number>(n);
  for (let i = 0; i < n; i++) out[i] = arr[rand(0, n)];
  return out;
};

const ciInterval = (delta: number, samples: number[]): Interval => {
  samples.sort((a, b) => a - b);
  return {
    delta,
    lo: Stats.ptile(samples, 0.025),
    hi: Stats.ptile(samples, 0.975),
  };
};

// Percentile bootstrap 95% confidence intervals for relative time change (after - before) / before
export const bootstrap = (
  before: number[],
  after: number[],
  random: (min: number, max: number) => number = defaultRandom,
  iterations = 2000,
): {d50: Interval; d90: Interval; d95: Interval; d99: Interval} => {
  const d50 = new Array<number>(iterations);
  const d90 = new Array<number>(iterations);
  const d95 = new Array<number>(iterations);
  const d99 = new Array<number>(iterations);

  const percentiles = (arr: number[]) => {
    arr.sort((a, b) => a - b);
    return {
      p50: Stats.ptile(arr, 0.50),
      p90: Stats.ptile(arr, 0.90),
      p95: Stats.ptile(arr, 0.95),
      p99: Stats.ptile(arr, 0.99),
    };
  };

  const qb = percentiles(before.slice());
  const qa = percentiles(after.slice());

  for (let i = 0; i < iterations; i++) {
    const sb = percentiles(resample(before, random));
    const sa = percentiles(resample(after, random));

    d50[i] = (sa.p50 - sb.p50) / sb.p50;
    d90[i] = (sa.p90 - sb.p90) / sb.p90;
    d95[i] = (sa.p95 - sb.p95) / sb.p95;
    d99[i] = (sa.p99 - sb.p99) / sb.p99;
  }

  return {
    d50: ciInterval((qa.p50 - qb.p50) / qb.p50, d50),
    d90: ciInterval((qa.p90 - qb.p90) / qb.p90, d90),
    d95: ciInterval((qa.p95 - qb.p95) / qb.p95, d95),
    d99: ciInterval((qa.p99 - qb.p99) / qb.p99, d99),
  };
};

// Paired percentile bootstrap 95% CI on median per-round relative time change:
// (after_i - before_i) / before_i
export const pairedBootstrap = (
  before: number[],
  after: number[],
  random: (min: number, max: number) => number = defaultRandom,
  iterations = 2000,
): Interval & {significant: boolean; direction: -1 | 0 | 1} => {
  if (before.length !== after.length) {
    throw new Error(`Paired samples must have equal length (${before.length} vs ${after.length})`);
  }
  const ratios = before.map((b, i) => (after[i] - b) / b);
  const delta = Stats.median(ratios);
  const dist = new Array<number>(iterations);
  for (let i = 0; i < iterations; i++) {
    const s = resample(ratios, random);
    s.sort((a, b) => a - b);
    dist[i] = Stats.ptile(s, 0.50);
  }
  const ci = ciInterval(delta, dist);
  const direction: -1 | 0 | 1 = ci.hi < 0 ? 1 : ci.lo > 0 ? -1 : 0;
  return {...ci, significant: direction !== 0, direction};
};

export const analyze = (
  name: string,
  beforeBps: number[],
  afterBps: number[],
  random: (min: number, max: number) => number = defaultRandom,
  paired = false,
  meta?: ComparisonMeta,
): ComparisonReport => {
  if (!beforeBps.length || !afterBps.length) {
    throw new Error(`Can't compare empty samples for '${name}'`);
  }
  if (paired && beforeBps.length !== afterBps.length) {
    throw new Error(`Can't run paired comparison with mismatched sample counts for '${name}'`);
  }

  const beforeSummary = summarize(name, beforeBps, 'text');
  const afterSummary = summarize(name, afterBps, 'text');
  const beforeClean = Stats.compute(clean(beforeBps)[0]);
  const afterClean = Stats.compute(clean(afterBps)[0]);

  const beforeTime = beforeBps.map(s => 1e9 / s);
  const afterTime = afterBps.map(s => 1e9 / s);

  const beforeMedBps = Stats.median(beforeBps);
  const afterMedBps = Stats.median(afterBps);
  const beforeMedTime = Stats.median(beforeTime);
  const afterMedTime = Stats.median(afterTime);

  const report: ComparisonReport = {
    name,
    paired,
    before: {...beforeSummary, nsPerBattle: 1e9 / beforeClean.avg},
    after: {...afterSummary, nsPerBattle: 1e9 / afterClean.avg},
    timeDelta: (afterMedTime - beforeMedTime) / beforeMedTime,
    throughputDelta: (afterMedBps - beforeMedBps) / beforeMedBps,
    percentiles: bootstrap(beforeTime, afterTime, random),
    mannWhitney: mannWhitney(beforeTime, afterTime),
    ...(paired ? {
      pairedDelta: pairedBootstrap(beforeTime, afterTime, random),
      wilcoxon: wilcoxon(beforeTime, afterTime),
    } : {}),
    ...(meta ? {meta} : {}),
  };

  return report;
};

const GFM = {
  border: {
    bodyLeft: '|', bodyRight: '|', bodyJoin: '|',
    joinBody: '-', joinLeft: '|', joinRight: '|', joinJoin: '|',
  },
  drawHorizontalLine: (index: number) => index === 1,
};

const THIN = {
  border: {
    topBody: '─', topJoin: '┬', topLeft: '╭', topRight: '╮',
    bottomBody: '─', bottomJoin: '┴', bottomLeft: '╰', bottomRight: '╯',
    bodyLeft: '│', bodyRight: '│', bodyJoin: '│',
    joinBody: '─', joinLeft: '├', joinRight: '┤', joinJoin: '┼',
  },
};

const toTable = (header: string[], data: string[][], md?: boolean, maxWidth = 28) => {
  if (md) return table([header.map(s => `${BOLD}${s}${RESET}`), ...data], GFM);

  const maxes = (new Array(header.length)).fill(-Infinity);
  const combined: string[][] = [header, ...data];
  for (const row of combined) {
    for (let i = 0; i < row.length; i++) {
      const s = unescape(row[i]);
      const len = s.length > maxWidth ? Stats.max(s.split(' ').map(c => c.length)) : s.length;
      if (len > maxes[i]) maxes[i] = len;
    }
  }

  return table([header.map(s => `${BOLD}${s}${RESET}`), ...data], {
    ...THIN,
    columns: maxes.map(max => ({
      wrapWord: true,
      width: Math.min(max, maxWidth),
    })),
  });
};

export const decimal = (n: number, c = 100) => {
  if (n < 1) return n.toFixed(3);
  if (n < 10) return n.toFixed(2);
  if (n < c) return n.toFixed(1);
  return n.toFixed();
};

export const prettyTime = (ns: number) => {
  if (ns < 1000) return `${decimal(ns)} ns`;
  if (ns < 1_000_000) return `${decimal(ns / 1e3)} μs`;
  if (ns < 1_000_000_000) return `${decimal(ns / 1e6)} ms`;
  return `${decimal(ns / 1e9, 60)} s`;
};

const signedPercent = (ratio: number) => {
  const pct = ratio * 100;
  const clamped = Math.abs(pct) < 0.005 ? 0 : pct;
  return `${clamped > 0 ? '+' : ''}${clamped.toFixed(2)}%`;
};

const signedZ = (z: number) => {
  const clamped = Math.abs(z) < 0.005 ? 0 : z;
  return `${clamped > 0 ? '+' : ''}${clamped.toFixed(2)}`;
};

const formatP = (p: number) => p < 0.0001 ? 'p < 0.0001' : `p = ${p.toFixed(4)}`;

// eslint-disable-next-line
const ESCAPE = /[\u001b\u009b][[()#;?]*(?:[0-9]{1,4}(?:;[0-9]{0,4})*)?[0-9A-ORZcf-nqry=><]/g;
const unescape = (s: string) => s.replaceAll(ESCAPE, '');

const RED = '\x1b[31m';
const GREEN = '\x1b[32m';
const BOLD = '\x1b[1m';
const RESET = '\x1b[0m';

const paint = (direction: -1 | 0 | 1, md?: boolean) => (s: string) =>
  (md || direction === 0) ? s : `${direction > 0 ? GREEN : RED}${s}${RESET}`;

const formatInterval = (iv: Interval, md?: boolean) => {
  const direction: -1 | 0 | 1 = iv.hi < 0 ? 1 : iv.lo > 0 ? -1 : 0;
  return paint(direction, md)(
    `${signedPercent(iv.delta)} [${signedPercent(iv.lo)}, ${signedPercent(iv.hi)}]`,
  );
};

const formatSize = (before: number, after: number) => {
  const delta = after - before;
  const sign = delta > 0 ? '+' : '';
  const pct = before > 0 ? `, ${signedPercent(delta / before)}` : '';
  return (
    `text ${before.toLocaleString()} → ${after.toLocaleString()} B ` +
    `(${sign}${delta.toLocaleString()} B${pct})`
  );
};

export const formatReport = (report: ComparisonReport, md = false): string => {
  const lines: string[] = [];
  const headlineDir = report.wilcoxon ? report.wilcoxon.direction : report.mannWhitney.direction;

  const summaryLine = (when: string, s: Summary & {nsPerBattle: number}, dir: -1 | 0 | 1) => {
    const r = s.range.startsWith('±') ? ` ± ${s.range.slice(1)}` : '';
    const body = `${s.value.toLocaleString()}${r} ${s.unit} (${prettyTime(s.nsPerBattle)}/battle)`;
    return `${BOLD}${when}${RESET} ${paint(dir, md)(body)} ${s.extra}`;
  };

  lines.push(` ${BOLD}${report.name}\n ${'─'.repeat(report.name.length)}${RESET}\n`);
  lines.push(summaryLine(' Before:', report.before, 0));
  lines.push(summaryLine(' After: ', report.after, headlineDir));

  const deltaParts = [
    `${paint(headlineDir, md)(`${signedPercent(report.timeDelta)} time`)} ` +
      `(${signedPercent(report.throughputDelta)} throughput)`,
  ];
  if (report.pairedDelta) {
    deltaParts.push(`paired median ${formatInterval(report.pairedDelta, md)}`);
  }
  lines.push(`${BOLD} Delta: ${RESET} ${deltaParts.join(' | ')}`);

  const testParts: string[] = [];
  if (report.wilcoxon) {
    testParts.push(
      `Wilcoxon Z = ${signedZ(report.wilcoxon.z)} (${formatP(report.wilcoxon.p)})`,
    );
  }
  testParts.push(
    `Mann-Whitney Z = ${signedZ(report.mannWhitney.z)} (${formatP(report.mannWhitney.p)})`,
  );
  lines.push(`${BOLD} Tests: ${RESET} ${testParts.join(' | ')}`);

  if (report.meta) {
    const checkParts: string[] = [];
    const {before, after, matched, total} = report.meta;
    if (matched !== undefined && total !== undefined) {
      if (before?.turns !== undefined && after?.turns !== undefined &&
          before.turns === after.turns && before.seed === after.seed) {
        checkParts.push(
          `${matched}/${total} matched ` +
            `(${before.turns.toLocaleString()} turns, seed ${before.seed})`,
        );
      } else {
        checkParts.push(
          `${matched}/${total} matched (before: ${before?.turns} turns / ${before?.seed}, ` +
            `after: ${after?.turns} turns / ${after?.seed})`,
        );
      }
    }
    if (before?.textBytes !== undefined && after?.textBytes !== undefined) {
      checkParts.push(formatSize(before.textBytes, after.textBytes));
    }
    if (checkParts.length) {
      lines.push(`${BOLD} Check: ${RESET} ${checkParts.join(' | ')}`);
    }
  }

  lines.push('');
  const {d50, d90, d95, d99} = report.percentiles;
  lines.push(toTable(
    ['d50 (time)', 'd90 (time)', 'd95 (time)', 'd99 (time)'],
    [[
      formatInterval(d50, md),
      formatInterval(d90, md),
      formatInterval(d95, md),
      formatInterval(d99, md),
    ]],
    md,
  ));

  return lines.join('\n');
};

export const regression = (
  before: {[name: string]: number[]},
  after: {[name: string]: number[]},
  random: (min: number, max: number) => number,
  options: RegressionOptions = {},
): ComparisonReport[] => {
  if (Object.keys(before).length !== Object.keys(after).length) {
    throw new Error('Can\'t compare two incompatible samples');
  }

  const reports: ComparisonReport[] = [];
  for (const name in before) {
    if (!after[name]) {
      throw new Error(`Can't compare two incompatible samples for '${name}'`);
    }
    if (options.paired && before[name].length !== after[name].length) {
      throw new Error(`Can't compare two incompatible samples for '${name}'`);
    }
    reports.push(analyze(
      name,
      before[name],
      after[name],
      random,
      !!options.paired,
      options.meta?.[name],
    ));
  }

  if (options.json) {
    console.log(JSON.stringify(reports, null, 2));
  } else {
    console.log();
    for (const report of reports) {
      console.log(formatReport(report, options.md));
    }
  }

  return reports;
};
