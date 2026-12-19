import 'source-map-support/register';

import {execFile} from 'child_process';
import * as fs from 'fs';
import * as path from 'path';

import {Generations} from '@pkmn/data';
import {Dex} from '@pkmn/sim';
import minimist from 'minimist';

import {LE} from '../pkg/data';
import * as debug from '../tools/debug';

const ROOT = path.resolve(__dirname, '..', '..');

const usage = (msg?: string): never => {
  if (msg) console.error(msg);
  console.error(
    'Usage: fuzz [file] [--gen=<N>] [--duration=<T>] [--cycles=<N>] ' +
      '[--seed=<u64>] [--threads=<N>] [--showdown] [--options=<flags>]',
  );
  process.exit(1);
};

export interface Options {
  gen?: number;
  showdown?: boolean;
  options?: string | string[];
  duration?: string;
  cycles?: number;
  seed?: bigint | string;
  threads?: number;
  file?: string;
  testing?: boolean;
}

export async function run(gens: Generations, options: Options) {
  let input = undefined;
  let showdown = !!options.showdown;
  if (options.file) {
    input = fs.readFileSync(options.file);
    if (options.showdown === undefined && input.length > 0) {
      showdown = !!(input[0] & 1);
    }
  }

  const args = ['build', '--summary', 'failures', 'fuzz'];
  const opts = options.options !== undefined
    ? (Array.isArray(options.options) ? options.options : [options.options])
      .flatMap(o => o.trim().split(/\s+/))
      .filter(Boolean)
    : ['-Dlog', '-Dchance', '-Dcalc'];
  args.push(...opts);
  if (showdown && !opts.includes('-Dshowdown') && !opts.includes('-Dshowdown=true')) {
    args.push('-Dshowdown');
  }

  if (!input) {
    args.push('--');
    if (options.gen !== undefined) args.push(`--gen=${options.gen}`);
    if (options.duration !== undefined) args.push(`--duration=${options.duration}`);
    if (options.cycles !== undefined) args.push(`--cycles=${options.cycles}`);
    if (options.seed !== undefined) args.push(`--seed=${options.seed}`);
    if (options.threads !== undefined) args.push(`--threads=${options.threads}`);
  }

  try {
    await new Promise<void>((resolve, reject) => {
      const child = execFile('zig', args, {encoding: 'buffer'}, (error, stdout, stderr) => {
        if (error) return reject({error, stdout, stderr});
        resolve();
      });
      if (child.stdin && input) {
        child.stdin.write(input);
        child.stdin.end();
      }
    });
    return true;
  } catch (err: any) {
    const {stdout, stderr} = err as {stdout: Buffer; stderr: Buffer};
    const raw = stderr.toString('utf8');
    const panic = raw.indexOf('panic: ');
    if (options.testing || !stdout.length) throw new Error(raw, {cause: err});

    console.error(raw);

    // Without -Dlog (or on early crashes), fuzz.zig writes only the 8-byte seed + 8-byte header
    if (stdout.length <= 16) return false;

    const dir = path.join(ROOT, 'logs');
    try {
      fs.mkdirSync(dir, {recursive: true});
    } catch (e: any) {
      if (e.code !== 'EEXIST') throw e;
    }

    const seed = LE ? stdout.readBigUInt64LE(0) : stdout.readBigUInt64BE(0);
    const hex = `0x${seed.toString(16).toUpperCase()}`;
    let file = path.join(dir, `${hex}.fuzz.html`);
    let link = path.join(dir, 'fuzz.html');

    fs.writeFileSync(file, debug.render(gens, stdout.subarray(8), raw.slice(panic), seed));
    fs.rmSync(link, {force: true});
    fs.symlinkSync(file, link);

    file = path.join(dir, `${hex}.fuzz.json`);
    link = path.join(dir, 'fuzz.json');

    fs.writeFileSync(file, debug.render(gens, stdout.subarray(8), raw.slice(panic), seed, true));
    fs.rmSync(link, {force: true});
    fs.symlinkSync(file, link);

    return false;
  }
}

if (require.main === module) {
  (async () => {
    const argv = minimist(process.argv.slice(2), {
      boolean: ['showdown', 'help'],
      string: ['duration', 'seed', 'options'],
      alias: {h: 'help'},
    });
    if (argv.help) usage();

    const gens = new Generations(Dex as any);
    if (argv._.length > 1) usage(`Unexpected arguments: ${argv._.join(' ')}`);
    if (argv._.length === 1) {
      const ok = await run(gens, {
        file: argv._[0],
        showdown: argv.showdown ? true : undefined,
        options: argv.options,
      });
      process.exit(ok ? 0 : 1);
    }

    if (argv.duration === undefined && argv.cycles === undefined && argv.seed === undefined) {
      usage('Must provide a replay file or one of --duration, --cycles, or --seed');
    }

    const ok = await run(gens, {
      gen: argv.gen !== undefined ? Number(argv.gen) : 1,
      showdown: !!argv.showdown,
      options: argv.options,
      duration: argv.duration,
      cycles: argv.cycles !== undefined ? Number(argv.cycles) : undefined,
      seed: argv.seed,
      threads: argv.threads !== undefined ? Number(argv.threads) : undefined,
    });
    process.exit(ok ? 0 : 1);
  })().catch(err => {
    console.error(err);
    process.exit(1);
  });
}
