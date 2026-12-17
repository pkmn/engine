import {Generations} from '@pkmn/data';
import {Dex} from '@pkmn/sim';

import * as addon from './addon';
import {Data, LAYOUT, Lookup} from './data';
import {Battle, Pokemon} from './gen1';

const BUFFER = Buffer.from([
  0xe9, 0x00, 0x62, 0x00, 0x6c, 0x00, 0x80, 0x00, 0x4c, 0x00, 0x31, 0x84, 0x80, 0x20, 0x0a, 0x66,
  0x64, 0x00, 0xd9, 0x00, 0xfc, 0x00, 0x76, 0x00, 0xba, 0x00, 0x52, 0x00, 0x17, 0x28, 0x2c, 0x14,
  0x6a, 0x11, 0x64, 0x00, 0xe7, 0x00, 0x86, 0x00, 0xa8, 0x00, 0x7c, 0x00, 0x8a, 0x00, 0x35, 0x32,
  0x83, 0xa2, 0x07, 0x99, 0x64, 0x00, 0x11, 0x01, 0x9e, 0x00, 0xb2, 0x00, 0x76, 0x00, 0xbc, 0x00,
  0x2a, 0x2d, 0x77, 0x7d, 0x89, 0x00, 0x64, 0x00, 0x4f, 0x01, 0xe6, 0x00, 0xe6, 0x00, 0xe6, 0x00,
  0xe6, 0x00, 0xa1, 0x86, 0x1a, 0x28, 0x97, 0xcc, 0x64, 0x00, 0xce, 0x01, 0x02, 0x01, 0xa8, 0x00,
  0x62, 0x00, 0xa8, 0x00, 0x31, 0x4d, 0x75, 0x1d, 0x8f, 0x00, 0x64, 0x00, 0x19, 0x01, 0x00, 0x01,
  0xc4, 0x00, 0xf6, 0x00, 0x92, 0x00, 0x3b, 0x14, 0x26, 0x46, 0x7b, 0x26, 0x64, 0x00, 0x21, 0x01,
  0xbe, 0x00, 0xbc, 0x00, 0xee, 0x00, 0xee, 0x00, 0x88, 0x65, 0x9e, 0x24, 0x26, 0x88, 0x64, 0x00,
  0x15, 0x01, 0xde, 0x00, 0xf2, 0x00, 0x98, 0x00, 0x84, 0x00, 0x56, 0x1f, 0x51, 0x11, 0x1c, 0x44,
  0x64, 0x00, 0x05, 0x01, 0x92, 0x00, 0x88, 0x00, 0x7e, 0x00, 0x74, 0x00, 0x6f, 0x8b, 0x41, 0x55,
  0x30, 0x36, 0x64, 0x00, 0xe9, 0x00, 0x8a, 0x00, 0x94, 0x00, 0x62, 0x00, 0xbc, 0x00, 0x45, 0x52,
  0x1e, 0x07, 0x2b, 0x3a, 0x64, 0x00, 0xdf, 0x00, 0x8c, 0x00, 0x6a, 0x00, 0x7e, 0x00, 0x6a, 0x00,
  0x79, 0x16, 0xa5, 0x08, 0x20, 0x33, 0x64, 0x00, 0xe9, 0x00, 0x62, 0x00, 0x6c, 0x00, 0x80, 0x00,
  0x4c, 0x00, 0x0a, 0x66, 0x00, 0xe0, 0x00, 0x84, 0x82, 0xc4, 0x68, 0xeb, 0x00, 0x2a, 0x40, 0x22,
  0x31, 0x0a, 0x84, 0x18, 0x80, 0x0a, 0x20, 0x07, 0xd0, 0x00, 0x0a, 0x18, 0x0a, 0x07, 0x08, 0x00,
  0x44, 0x00, 0x09, 0x37, 0x16, 0x0a, 0x00, 0x00, 0x15, 0x00, 0x00, 0x02, 0x04, 0x00, 0x85, 0x00,
  0x51, 0x00, 0x10, 0x28, 0x16, 0x04, 0x00, 0x00, 0x72, 0x00, 0x09, 0x00, 0x0f, 0x0d, 0x00, 0x00,
  0x87, 0x00, 0x05, 0x03, 0x02, 0x08, 0x02, 0x00, 0x01, 0x03, 0x04, 0x02, 0x05, 0x06, 0x1a, 0x83,
  0x19, 0x01, 0x86, 0x00, 0xa8, 0x00, 0x7c, 0x00, 0x8a, 0x00, 0x07, 0x99, 0x00, 0x00, 0x00, 0x00,
  0x01, 0x40, 0x42, 0x64, 0x00, 0x00, 0x03, 0x00, 0x35, 0x05, 0x32, 0x05, 0x83, 0x05, 0xa2, 0x05,
  0xe6, 0x00, 0x01, 0x1a, 0x05, 0x09, 0x08, 0x00, 0x7d, 0x00, 0x09, 0x05, 0x04, 0x1a, 0x00, 0x00,
  0x17, 0x00, 0x01, 0x11, 0x34, 0x1e, 0x00, 0x00, 0x85, 0x00, 0x2d, 0x27, 0x1a, 0x16, 0x00, 0x00,
  0xc1, 0x00, 0x0b, 0x01, 0x06, 0x0b, 0x02, 0x00, 0x82, 0x00, 0x06, 0x00, 0x05, 0x0a, 0x00, 0x00,
  0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x41, 0x79, 0x61, 0x02, 0x54, 0x00, 0x92, 0x61, 0x72, 0x9b,
  0x2a, 0x4e, 0xfd, 0x13, 0x75, 0x25, 0xfd, 0x07, 0x0a, 0x18, 0x0a, 0x07, 0x0a, 0x18, 0x0a, 0x07,
  0x09, 0x37, 0x16, 0x0a, 0x00, 0x02, 0x04, 0x00, 0x10, 0x28, 0x16, 0x04, 0x09, 0x00, 0x0f, 0x0d,
  0x05, 0x03, 0x02, 0x08, 0x00, 0x00, 0x00, 0x00, 0x05, 0x05, 0x05, 0x05, 0x01, 0x1a, 0x05, 0x09,
  0x09, 0x05, 0x04, 0x1a, 0x01, 0x11, 0x34, 0x1e, 0x2d, 0x27, 0x1a, 0x16, 0x0b, 0x01, 0x06, 0x0b,
  0x06, 0x00, 0x05, 0x0a, 0x00, 0x00, 0x00, 0x00,
]);

const STATE = LAYOUT[0].offsets.Battle.state;
const P1_ORDER = STATE + LAYOUT[0].offsets.State.p1 + LAYOUT[0].offsets.Side.order;

describe('Gen 1', () => {
  const gens = new Generations(Dex as any);
  const gen = gens.get(1);
  const lookup = Lookup.get(gen);
  addon.check(true);

  test('serialize/deserialize', () => {
    expect(addon.supports(true)).toBe(true);

    const battle = new Battle(lookup, Data.view(BUFFER), {});
    const restored = Battle.restore(gen, lookup, battle, {});
    expect(restored.toJSON()).toEqual(battle.toJSON());
    // All non-PRNG bytes must round-trip identically (PRNG bytes are rotated on read)
    const prng = STATE + LAYOUT[0].offsets.State.last_moves + 2;
    const desyncs = STATE + LAYOUT[0].offsets.State.desyncs;
    expect(Buffer.from(restored.bytes().buffer, 0, prng)).toEqual(BUFFER.subarray(0, prng));
    expect(Buffer.from(restored.bytes().buffer, desyncs)).toEqual(BUFFER.subarray(desyncs));

    expect(battle.turn).toBe(609);
    expect(battle.lastDamage).toBe(84);
    expect(battle.prng).toEqual([37, 253, 114, 155, 42, 78, 253, 19, 117]);

    const p1 = battle.side('p1');
    expect(p1.lastUsedMove).toBe('spikecannon');
    expect(p1.lastMoveIndex).toBe(2);
    expect(p1.lastMoveCounterable).toBe(true);
    expect(p1.lastMoveCounter).toBe(false);
    expect(p1.lastMoveQuickAttack).toBe(false);
    expect(p1.lastMoveOverwritten).toBe(true);
    expect(p1.slot(7)).toBeUndefined();

    const slot1 = p1.active!;
    const slot2 = p1.get(2)!;

    expect(slot1.species).toBe('caterpie');
    expect(slot1.stored.species).toBe('caterpie');
    expect(slot1.hp).toBe(208);
    expect(slot1.status).toBe('tox');
    expect(slot1.statusData.toxic).toBe(4);
    expect(slot1.volatiles).toEqual({
      confusion: {duration: 2},
      lightscreen: {},
      thrashing: {duration: 3, accuracy: 235},
      substitute: {hp: 42},
    });
    expect(slot1.stats.atk).toBe(98);
    expect(slot1.stored.stats.atk).toBe(98);
    expect(slot1.boost('spa')).toBe(-2);
    expect(slot1.disabled).toBe('constrict');
    expect(slot1.move(1)).toEqual({id: 'sonicboom', pp: 10});
    expect(slot1.move(2)).toEqual({id: 'constrict', pp: 24, disabled: 4});
    expect(slot1.active).toBe(true);

    expect(slot2.species).toBe('squirtle');
    expect(slot2.stored.species).toBe('squirtle');
    expect(slot2.types).toEqual(['Water', 'Water']);
    expect(slot2.stat('def')).toBe(168);
    expect(slot2.volatile(1)).toBe(false);
    expect(slot2.hp).toBe(21);
    expect(slot2.status).toBe('slp');
    expect(slot2.statusData.self).toBe(true);
    expect(slot2.statusData.sleep).toBe(5);
    expect(slot2.disabled).toBeUndefined();
    expect(slot2.active).toBe(false);
    expect(p1.get(3)!.species).toBe('porygon');
    expect(p1.get(4)!.species).toBe('hitmonlee');

    const p2 = battle.foe('p1');
    expect(battle.foe('p2')).toBe(p1);
    expect(p2.lastMoveIndex).toBe(1);
    expect(p2.lastMoveCounterable).toBe(false);
    expect(p2.lastMoveCounter).toBe(true);
    expect(p2.lastMoveQuickAttack).toBe(true);
    expect(p2.lastMoveOverwritten).toBe(false);
    expect(p2.lastSelectedMove).toBe('drillpeck');
    expect(p2.active!.species).toBe('squirtle');
    expect(p2.active!.stored.species).toBe('scyther');
    expect(p2.active!.types).toEqual(['Water', 'Water']);
    expect(p2.active!.stored.types).toEqual(['Bug', 'Flying']);
    expect(p2.active!.hp).toBe(230);
    expect(p2.active!.status).toBe('tox');
    expect(p2.active!.statusData.toxic).toBe(0);
    expect(p2.active!.stats.spa).toBe(138);
    expect(p2.active!.stored.stats.spa).toBe(146);
    expect(p2.active!.move(2)).toEqual({id: 'disable', pp: 5});
    expect(p2.active!.stored.move(2)).toEqual({id: 'bind', pp: 26});
    expect(p2.active!.boosts.evasion).toBe(0);
    expect(p2.active!.disabled).toBeUndefined();
    expect(p2.active!.volatiles).toEqual({
      bide: {duration: 2, damage: 100},
      transform: {player: 'p1', slot: 2},
    });

    const boosts = Array.from(Object.values(p2.active!.boosts));
    expect(boosts.every(b => b === 0)).toBe(true);

    // Stale post-Haze toxic counter (Volatiles.Toxic = false, toxic = 4) with regular PSN
    const haze = Buffer.from(BUFFER);
    haze[STATE + LAYOUT[0].offsets.State.p1 + LAYOUT[0].offsets.Side.active +
      LAYOUT[0].offsets.ActivePokemon.volatiles + (Pokemon.Volatiles.Toxic >> 3)] &=
      ~(1 << (Pokemon.Volatiles.Toxic & 7));
    const hazed = new Battle(lookup, Data.view(haze), {});
    expect(hazed.side('p1').active!.status).toBe('psn');
    expect(hazed.side('p1').active!.statusData.toxic).toBe(0);
    expect(Battle.restore(gen, lookup, hazed, {})
      .side('p1').active!.volatile(Pokemon.Volatiles.Toxic)).toBe(false);

    // Retained Toxic volatile after Rest (status = 'slp', toxic = 4)
    const data = battle.toJSON();
    const [s1, s2] = data.sides;
    const resting = {
      ...s1.active!,
      status: 'slp' as const,
      statusData: {sleep: 2, self: true, toxic: 4},
    };
    const rested = Battle.restore(gen, lookup, {
      ...data,
      sides: [{...s1, active: resting, pokemon: [resting, ...Array.from(s1.pokemon).slice(1)]}, s2],
    }, {});
    expect(rested.side('p1').active!.status).toBe('slp');
    expect(rested.side('p1').active!.statusData).toEqual({sleep: 2, self: true, toxic: 4});
    expect(rested.side('p1').active!.volatile(Pokemon.Volatiles.Toxic)).toBe(true);

    // Cartridge PP Ups (bits 6..7) and Desync state round-trip cleanly without polluting PP
    const desynced = Buffer.from(BUFFER);
    const activeMove1PP = STATE + LAYOUT[0].offsets.State.p1 + LAYOUT[0].offsets.Side.active +
      LAYOUT[0].offsets.ActivePokemon.moves + 1;
    const storedMove1PP = STATE + LAYOUT[0].offsets.State.p1 + LAYOUT[0].offsets.Side.pokemon +
      LAYOUT[0].offsets.Pokemon.pp;
    desynced[activeMove1PP] = (3 << 6) | 10;
    desynced[storedMove1PP] = (2 << 6) | 5;
    desynced[desyncs + LAYOUT[0].offsets.Desync.active_pp] = 0xc0;
    desynced[desyncs + LAYOUT[0].offsets.Desync.party_pp] = 0x41;
    desynced[desyncs + LAYOUT[0].offsets.Desync.charge] = 1;
    const desyncBattle = new Battle(lookup, Data.view(desynced), {});
    expect(desyncBattle.side('p1').active!.move(1))
      .toEqual({id: 'sonicboom', pp: 10, ppUps: 3});
    expect(desyncBattle.side('p1').active!.stored.move(1))
      .toEqual({id: 'sonicboom', pp: 5, ppUps: 2});
    expect(desyncBattle.side('p1').desync!.activePP[0]).toBe(0xc0);
    expect(desyncBattle.side('p1').desync!.partyPP[0][0]).toBe(0x41);
    expect(desyncBattle.side('p1').desync!.charge).toBe(true);
    const restoredDesync = Battle.restore(gen, lookup, desyncBattle, {});
    expect(Buffer.from(restoredDesync.bytes().buffer, 0, prng))
      .toEqual(desynced.subarray(0, prng));
    expect(Buffer.from(restoredDesync.bytes().buffer, desyncs))
      .toEqual(desynced.subarray(desyncs));

    // Restoring with desyncs=false produces a compact 408-byte Battle without Desync state
    const compact = Battle.restore(gen, lookup, desyncBattle, {desyncs: false});
    expect(compact.bytes().byteLength).toBe(desyncs);
    expect(compact.side('p1').desync).toBeUndefined();
    expect(compact.side('p2').desync).toBeUndefined();

    const pos = BUFFER[P1_ORDER];
    BUFFER[P1_ORDER] = BUFFER[P1_ORDER + 1];
    BUFFER[P1_ORDER + 1] = pos;

    expect(slot1.active).toBe(false);
    expect(slot1.boosts.spd).toBe(0);
    expect(slot1.disabled).toBeUndefined();
    expect(slot2.active).toBe(true);
    expect(slot2.boosts.spd).toBe(-2);
    expect(slot2.disabled).toBe('constrict');
    expect(slot2.species).toBe('caterpie');
    expect(slot2.stored.species).toBe('squirtle');
  });

  test('choices/update', () => {
    const battle = Battle.create(gen, lookup, {
      p1: {team: [{species: 'Gengar', moves: ['Night Shade', 'Psychic']}]},
      p2: {team: [
        {species: 'Clefable', moves: ['Seismic Toss']},
        {species: 'Snorlax', moves: ['Rest']},
      ]},
      seed: [1, 2, 3, 4],
      showdown: true,
    });
    const result = {type: undefined, p1: 'move', p2: 'move'} as const;
    expect(battle.update(undefined, undefined)).toEqual(result);

    expect(battle.choices('p1', result))
      .toEqual([{type: 'move', data: 1}, {type: 'move', data: 2}]);
    expect(battle.choices('p2', result))
      .toEqual([{type: 'switch', data: 2}, {type: 'move', data: 1}]);
    expect(battle.update({type: 'move', data: 1}, {type: 'switch', data: 2}))
      .toEqual(result);

    const data = battle.toJSON();
    const [s1, s2] = data.sides;
    const restored = Battle.restore(gen, lookup, {
      ...data,
      sides: [
        {
          ...s1,
          active: {...s1.active!, subFainted: true},
          pokemon: [{...s1.active!, subFainted: true}, ...Array.from(s1.pokemon).slice(1)],
          lastMoveIndex: 2,
          lastMoveCounterable: true,
          lastMoveCounter: false,
          lastMoveQuickAttack: false,
          lastMoveOverwritten: true,
        },
        {
          ...s2,
          lastMoveIndex: 1,
          lastMoveCounterable: false,
          lastMoveCounter: true,
          lastMoveQuickAttack: true,
          lastMoveOverwritten: false,
        },
      ],
    }, {showdown: true});
    expect(restored.side('p1').active!.subFainted).toBe(true);
    expect(restored.side('p2').active!.subFainted).toBe(false);
    const [r1, r2] = restored.toJSON().sides;
    expect(r1.active!.subFainted).toBe(true);
    expect(r2.active!.subFainted).toBeUndefined();
    expect(restored.side('p1').lastMoveIndex).toBe(2);
    expect(restored.side('p1').lastMoveCounterable).toBe(true);
    expect(restored.side('p1').lastMoveCounter).toBe(false);
    expect(restored.side('p1').lastMoveQuickAttack).toBe(false);
    expect(restored.side('p1').lastMoveOverwritten).toBe(true);
    expect(restored.side('p2').lastMoveIndex).toBe(1);
    expect(restored.side('p2').lastMoveCounterable).toBe(false);
    expect(restored.side('p2').lastMoveCounter).toBe(true);
    expect(restored.side('p2').lastMoveQuickAttack).toBe(true);
    expect(restored.side('p2').lastMoveOverwritten).toBe(false);
  });
});
