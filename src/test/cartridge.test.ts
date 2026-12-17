import * as addon from '../pkg/addon';

import {run} from './cartridge';

describe('cartridge', () => {
  (addon.supports(false, true) ? test : test.skip)('run', () => {
    expect(run({gen: 1, cycles: 1, threads: 4, skipGfx: true, silent: true})).toBe(0);
  }, 120 * 1000);
});
