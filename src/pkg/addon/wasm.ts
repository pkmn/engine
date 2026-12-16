import type {Binding, Bindings} from '../addon';
import {LAYOUT} from '../data';

export function toBindings<T extends boolean>(w: WebAssembly.Exports): Bindings<T> {
  const memory = new Uint8Array((w.memory as WebAssembly.Memory).buffer);
  const desyncs = !!memory[w.DESYNCS.valueOf()];
  return {
    options: {
      showdown: !!memory[w.SHOWDOWN.valueOf()] as T,
      log: !!memory[w.LOG.valueOf()],
      chance: !!memory[w.CHANCE.valueOf()],
      calc: !!memory[w.CALC.valueOf()],
      desyncs,
    },
    bindings: [toBinding(1, w, desyncs)],
  };
}

function toBinding(gen: number, w: WebAssembly.Exports, desyncs: boolean): Binding {
  const prefix = `GEN${gen}`;
  const buf = (w.memory as WebAssembly.Memory).buffer;

  const constants = new Uint32Array(buf);
  const CHOICES_SIZE = constants[w[`${prefix}_CHOICES_SIZE`].valueOf() / 4];
  const LOGS_SIZE = constants[w[`${prefix}_LOGS_SIZE`].valueOf() / 4];

  const sizes = LAYOUT[gen - 1].sizes;
  const teamsSize = sizes.Teams;
  const stateSize = sizes.State - (desyncs ? 0 : 2 * sizes.Desync);
  const size = teamsSize + stateSize;

  const update = w[`${prefix}_update`] as CallableFunction;
  const choices = w[`${prefix}_choices`] as CallableFunction;

  const memory = new Uint8Array(buf);
  const stateView = memory.subarray(teamsSize, size);
  const logView = memory.subarray(size, size + LOGS_SIZE);

  return {
    CHOICES_SIZE,
    LOGS_SIZE,
    update(
      state: Uint8Array,
      teams: Uint8Array,
      encoded: number,
      log: Uint8Array | undefined
    ): number {
      memory.set(teams, 0);
      memory.set(state, teamsSize);

      let result: number;
      if (log) {
        result = update(teamsSize, 0, encoded & 0xff, encoded >> 8, size);
        log.set(logView);
      } else {
        result = update(teamsSize, 0, encoded & 0xff, encoded >> 8, 0);
      }

      state.set(stateView);
      return result;
    },
    choices(
      state: Uint8Array,
      encoded: number,
      options: Uint8Array
    ): number {
      memory.set(state, 0);
      const n = choices(0, encoded & 1, encoded >> 1, stateSize);
      for (let i = 0; i < n; i++) options[i] = memory[stateSize + i];
      return n;
    },
  };
}
