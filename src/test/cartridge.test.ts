import * as addon from '../pkg/addon';

import {run} from './cartridge';

describe('cartridge', () => {
  (addon.supports(false, true) ? test : test.skip)('run', () => {
    expect(run({
      gen: 1,
      cycles: 10,
      seed: 123456789n,
      threads: 1,
      skipGfx: true,
      optimize: 'Debug',
      silent: true,
    })).toBe(0);
  }, 60 * 1000);
});
