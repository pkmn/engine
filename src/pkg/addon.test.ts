import * as addon from './addon';

describe('AddOn', () => {
  test('check', () => {
    expect(() => addon.check(false))
      .toThrow('@pkmn/engine has only been configured to support Pokémon Showdown.');
    expect(() => addon.check(true)).not.toThrow();

    const bindings = <T extends boolean>(showdown: T, log: boolean): addon.Bindings<T> => ({
      options: {showdown, log, chance: false, calc: false, desyncs: !showdown},
      bindings: [],
    });
    const only = (a: [addon.Bindings<false>?, addon.Bindings<true>?]) => () => a;

    expect(() => addon.check(true, only([]))).toThrow(
      '@pkmn/engine has not been configured.' +
      "\n(running `npx install-pkmn-engine --options='-Dshowdown'` can fix this issue)."
    );
    expect(() => addon.check(false, only([]))).toThrow(
      '@pkmn/engine has not been configured.' +
      "\n(running `npx install-pkmn-engine --options=''` can fix this issue)."
    );
    expect(() => addon.check(false, only([undefined, bindings(true, true)]))).toThrow(
      '@pkmn/engine has only been configured to support Pokémon Showdown.' +
      "\n(running `npx install-pkmn-engine --options='-Dlog'` can fix this issue)."
    );
    expect(() => addon.check(true, only([bindings(false, true)]))).toThrow(
      '@pkmn/engine has not been configured to support Pokémon Showdown.' +
      "\n(running `npx install-pkmn-engine --options='-Dlog -Dshowdown'` can fix this issue)."
    );
  });

  test('supports', () => {
    const showdown = true;
    const log = true;

    expect(addon.supports(!showdown)).toBe(false);
    expect(addon.supports(!showdown, log)).toBe(false);
    expect(addon.supports(!showdown, !log)).toBe(false);

    expect(addon.supports(showdown)).toBe(true);
    expect(addon.supports(showdown, log)).toBe(false);
    expect(addon.supports(showdown, !log)).toBe(true);
  });
});
