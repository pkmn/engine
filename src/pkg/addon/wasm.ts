import type {Binding, Bindings} from '../addon';
import {LAYOUT} from '../data';

export function toBindings<T extends boolean>(w: WebAssembly.Exports): Bindings<T> {
  const memory = new Uint8Array((w.memory as WebAssembly.Memory).buffer);
  return {
    options: {
      showdown: !!memory[w.SHOWDOWN.valueOf()] as T,
      log: !!memory[w.LOG.valueOf()],
      chance: !!memory[w.CHANCE.valueOf()],
      calc: !!memory[w.CALC.valueOf()],
    },
    bindings: [toBinding(1, w)],
  };
}

function toBinding(gen: number, w: WebAssembly.Exports): Binding {
  const prefix = `GEN${gen}`;
  const buf = (w.memory as WebAssembly.Memory).buffer;

  const constants = new Uint32Array(buf);
  const CHOICES_SIZE = constants[w[`${prefix}_CHOICES_SIZE`].valueOf() / 4];
  const LOGS_SIZE = constants[w[`${prefix}_LOGS_SIZE`].valueOf() / 4];

  const size = LAYOUT[gen - 1].sizes.Battle;
  const update = w[`${prefix}_update`] as CallableFunction;
  const choices = w[`${prefix}_choices`] as CallableFunction;
  const memory = new Uint8Array(buf);
  const battleView = memory.subarray(0, size);
  const logView = memory.subarray(size, size + LOGS_SIZE);

  return {
    CHOICES_SIZE,
    LOGS_SIZE,
    update(
      battle: Uint8Array,
      encoded: number,
      log: Uint8Array | undefined
    ): number {
      memory.set(battle, 0);

      let result: number;
      if (log) {
        result = update(0, encoded & 0xff, encoded >> 8, size);
        log.set(logView);
      } else {
        result = update(0, encoded & 0xff, encoded >> 8, 0);
      }

      battle.set(battleView);
      return result;
    },
    choices(
      battle: Uint8Array,
      encoded: number,
      options: Uint8Array
    ): number {
      memory.set(battle);
      const n = choices(0, encoded & 1, encoded >> 1, size);
      for (let i = 0; i < n; i++) options[i] = memory[size + i];
      return n;
    },
  };
}
