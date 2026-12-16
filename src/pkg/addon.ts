import {load, loadSync} from './addon/node';
import {Choice, Player, Result} from './common';

export type Argument = string | URL | WebAssembly.Module | WebAssembly.Instance | Promise<Response>;

export interface Bindings<T extends boolean> {
  /**
   * The compile-time options the bindings were built with. showdown is special
   * cased because it changes the name of addon.
   */
  options: {showdown: T; log: boolean; chance: boolean; calc: boolean; desyncs: boolean};
  /** Bindings are per-generation, Generation I is index 0. */
  bindings: Binding[];
}

export interface Binding {
  CHOICES_SIZE: number;
  LOGS_SIZE: number;
  update(
    state: Uint8Array,
    teams: Uint8Array,
    encoded: number,
    log: Uint8Array | undefined,
  ): number;
  choices(state: Uint8Array, encoded: number, out: Uint8Array): number;
}

const ADDONS: [Bindings<false>?, Bindings<true>?] = [];
const loading: [Promise<Bindings<false>>?, Promise<Bindings<true>>?] = [];

/** TODO */
export async function initialize(showdown: boolean, addon?: Argument) {
  if (loading[+showdown]) {
    throw new Error(`Cannot call initialize more than once with showdown=${showdown}`);
  }
  loading[+showdown] = load(showdown, addon);
  loading[+showdown]!.then(a => {
    ADDONS[+showdown] = a;
  }).catch(() => {
    loading[+showdown] = undefined;
  });
  return loading[+showdown]?.then(() => {});
}

export function check(showdown: boolean, get = addons) {
  if (!get(showdown)[+showdown]) {
    const other = get(!showdown)[+!showdown];
    const opts = other?.options.log ? ['-Dlog'] : [];
    if (showdown) opts.push('-Dshowdown');
    const reason = other
      ? `${showdown ? 'not' : 'only'} been configured to support Pokémon Showdown`
      : 'not been configured';
    throw new Error(
      `@pkmn/engine has ${reason}.` +
      `\n(running \`npx install-pkmn-engine --options='${opts.join(' ')}'\` can fix this issue).`
    );
  }
}

export function supports(showdown: boolean, log?: boolean) {
  if (!addons(showdown)[+showdown]) return false;
  if (log === undefined) return true;
  return ADDONS[+showdown]!.options.log === log;
}

function addons(showdown: boolean) {
  if (ADDONS[+showdown]) return ADDONS;
  // If we havem't been initialized attempt to autoload if we're on Node
  ADDONS[+showdown] = loadSync(showdown);
  return ADDONS;
}

export function options(showdown: boolean) {
  return ADDONS[+showdown]?.options;
}

export function resolve(index: number, showdown: boolean): Binding | undefined {
  return ADDONS[+showdown]?.bindings[index];
}

export function update(
  binding: Binding,
  state: Uint8Array,
  teams: Uint8Array,
  c1?: Choice,
  c2?: Choice,
  log?: Uint8Array,
) {
  return Result.decode(
    binding.update(state, teams, Choice.encode(c1) | (Choice.encode(c2) << 8), log)
  );
}

export function choices(
  binding: Binding,
  state: Uint8Array,
  player: Player,
  choice: Choice['type'],
  out: Uint8Array,
) {
  const request = choice[0] === 'p' ? 0 : choice[0] === 'm' ? 1 : 2;
  const n = binding.choices(state, +(player !== 'p1') | (request << 1), out);
  // The top-level API signature means our hands our tied with respect to
  // writing really fast bindings here. The simplest approach would be to return
  // the ArrayBuffer the bindings populate as well as its size and only decode a
  // Choice after the selection. However, given that we need to return
  // `Choices[]` we need to decode all of them even if they're not all being
  // used which is wasteful. This shouldn't be *that* bad as its a very small
  // list, but its still wasted work. Switching the top-level API to return an
  // Iterable<Choice> doesn't help as we need both the length and the ability to
  // randomly access it, so the best way to make the current API fast would be
  // to have the Zig bindings create Choice objects directly, only that won't
  // scale well as it would require us to basically rewrite the low-level
  // choices function for each generation within node.zig. We could do something
  // really galaxy-brained and return some sort of frankenstein subclass of
  // Array backed by ArrayBuffer which would lazily decode the Choice on access,
  // but thats ultimately not worth the effort.
  const opts = new Array<Choice>(n);
  for (let i = 0; i < n; i++) opts[i] = Choice.decode(out[i]);
  return opts;
}

export function size(index: number, showdown: boolean, type: 'choices' | 'log') {
  const bindings = (ADDONS[+showdown] ?? ADDONS[+!showdown])!.bindings[index];
  return type[0] === 'c' ? bindings.CHOICES_SIZE : bindings.LOGS_SIZE;
}

