import 'source-map-support/register';

import {spawnSync} from 'child_process';
import * as fs from 'fs';
import * as path from 'path';

import {Generations} from '@pkmn/data';
import {Dex} from '@pkmn/sim';
import minimist from 'minimist';

import {render} from '../tools/debug';

const ROOT = path.resolve(__dirname, '..', '..');
const LOGS = path.join(ROOT, 'logs');

const OPTIMIZE = ['Debug', 'ReleaseSafe', 'ReleaseFast', 'ReleaseSmall'] as const;
export type Optimize = typeof OPTIMIZE[number];

const usage = (msg?: string): never => {
  if (msg) console.error(msg);
  console.error(
    'Usage: cartridge [file] [--gen=<N>] [--cycles=<N>] [--duration=<T>] ' +
      '[--seed=<u64>] [--threads=<N>] [--skip-gfx] [--optimize=<mode>]',
  );
  process.exit(1);
};

export interface Options {
  gen?: number;
  cycles?: number;
  duration?: string;
  seed?: bigint | string;
  threads?: number;
  skipGfx?: boolean;
  optimize?: Optimize;
  file?: string;
  silent?: boolean;
}

function renderDebugDumps() {
  if (!fs.existsSync(LOGS)) return;
  const gens = new Generations(Dex as any);
  for (const name of fs.readdirSync(LOGS)) {
    if (!name.endsWith('.pkmn.bin')) continue;
    const binPath = path.join(LOGS, name);
    const htmlPath = binPath.replace(/\.pkmn\.bin$/, '.pkmn.html');
    if (fs.existsSync(htmlPath)) continue;
    const seedMatch = /^0x([0-9A-Fa-f]+)\.pkmn\.bin$/.exec(name);
    const seed = seedMatch ? BigInt(`0x${seedMatch[1]}`) : undefined;
    try {
      const buf = fs.readFileSync(binPath);
      fs.writeFileSync(htmlPath, render(gens, buf, undefined, seed));
    } catch {
      // Best-effort debug HTML rendering; raw .cart.bin and .pkmn.bin remain intact.
    }
  }
}

export function run(options: Options = {}): number {
  const optimize = options.optimize ?? 'ReleaseFast';
  const args = ['build'];
  if (optimize !== 'Debug') args.push(`-Doptimize=${optimize}`);
  args.push('-Dlog', 'cartridge', '--');
  if (options.file !== undefined) {
    args.push(options.file);
  } else {
    if (options.gen !== undefined) args.push(`--gen=${options.gen}`);
    if (options.cycles !== undefined) args.push(`--cycles=${options.cycles}`);
    if (options.duration !== undefined) args.push(`--duration=${options.duration}`);
    if (options.seed !== undefined) args.push(`--seed=${options.seed}`);
    if (options.threads !== undefined) args.push(`--threads=${options.threads}`);
    if (options.skipGfx) args.push('--skip-gfx');
  }

  const res = spawnSync('zig', args, {
    cwd: ROOT,
    stdio: options.silent ? 'pipe' : 'inherit',
  });
  if (res.error) throw res.error;
  const code = res.status ?? 1;
  if (code !== 0) {
    if (options.silent && res.stderr) process.stderr.write(res.stderr);
    renderDebugDumps();
  }
  return code;
}

if (require.main === module) {
  const argv = minimist(process.argv.slice(2), {
    boolean: ['skip-gfx', 'help'],
    string: ['duration', 'seed', 'optimize'],
    alias: {h: 'help'},
  });
  if (argv.help) usage();

  const optimize = argv.optimize as Optimize | undefined;
  if (optimize !== undefined && !OPTIMIZE.includes(optimize)) {
    usage(`Invalid --optimize mode: ${optimize} (expected ${OPTIMIZE.join(' | ')})`);
  }

  if (argv._.length > 1) usage(`Unexpected arguments: ${argv._.join(' ')}`);
  if (argv._.length === 1) {
    process.exit(run({file: argv._[0], optimize}));
  }

  if (argv.cycles === undefined && argv.duration === undefined && argv.seed === undefined) {
    usage('Must provide a replay file or one of --cycles, --duration, or --seed');
  }

  const code = run({
    gen: argv.gen !== undefined ? Number(argv.gen) : 1,
    cycles: argv.cycles !== undefined ? Number(argv.cycles) : undefined,
    duration: argv.duration,
    seed: argv.seed,
    threads: argv.threads !== undefined ? Number(argv.threads) : undefined,
    skipGfx: !!argv['skip-gfx'],
    optimize,
  });
  process.exit(code);
}
