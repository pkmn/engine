const builtin = @import("builtin");
const calc = @import("calc.zig");
const chance = @import("chance.zig");
const data = @import("../common/data.zig");
const mechanics = @import("mechanics.zig");
const moves = @import("data/moves.zig");
const pkmn = @import("../pkmn.zig");
const protocol = @import("../common/protocol.zig");
const rng = @import("../common/rng.zig");
const species = @import("data/species.zig");
const std = @import("std");
const types = @import("data/types.zig");
const util = @import("../common/util.zig");

const assert = std.debug.assert;
const expectEqual = std.testing.expectEqual;
const expect = std.testing.expect;

/// The minimum size in bytes required to hold all Generation I choice options.
pub const MAX_CHOICES: usize = 9; // move 1..4, switch 2..6
/// The maximum number of bytes possibly logged by a single Generation I update.
///
/// Accounts for worst-case Metronome ↔ Mirror Move mutual recursion: 271 bytes on cartridge (under
/// unconstrained `[9]u8` seeds; hardware DIV-constrained link-battle seeds cap at 215 bytes) and
/// ~289 bytes in Pokémon Showdown compatibility mode (`-Dshowdown`, 64-bit `PSRNG`). Custom RNG
/// overrides (`FixedRNG`) are unbounded. See `docs/PROTOCOL.md#generation-i` for details.
pub const MAX_LOGS: usize = if (pkmn.options.showdown) 289 else 271;

/// The optimal size in bytes required to hold all Generation I choice options.
/// At least as large as MAX_CHOICES.
pub const CHOICES_SIZE = if (builtin.mode == .small)
    MAX_CHOICES
else
    std.math.ceilPowerOfTwo(usize, MAX_CHOICES) catch unreachable;
/// The optimal size in bytes required to hold the largest amount of log data possible from a
/// single Generation I update. At least as large as `MAX_LOGS` (512 bytes in non-small builds).
///
/// For most practical workloads, a 256-byte buffer is recommended: it covers 100% of hardware
/// DIV-constrained cartridge link battles (max 215 bytes) and >99.99999999999% of `-Dshowdown`
/// battles. See `docs/PROTOCOL.md#generation-i` for details.
pub const LOGS_SIZE = if (builtin.mode == .small)
    MAX_LOGS
else
    std.math.ceilPowerOfTwo(usize, MAX_LOGS) catch unreachable;

///  Null object pattern implementation of pkmn.battle.Options for Generation I.
pub const NULL = pkmn.battle.options(protocol.NULL, chance.NULL, calc.NULL);

const Choice = data.Choice;
const ID = data.ID;
const Player = data.Player;
const Result = data.Result;

const PointerType = util.PointerType;
const isPointerTo = util.isPointerTo;

const showdown = pkmn.options.showdown;

/// The pseudo random number generator used by Generation I.
pub const PRNG = rng.PRNG(1);

/// Representation of a Generation I battle.
pub fn Battle(comptime RNG: anytype) type {
    return extern struct {
        const Self = @This();

        /// The sides involved in the battle.
        sides: [2]Side,
        /// The battle's current turn number.
        turn: u16 = 0,
        /// The last damage dealt by either side.
        last_damage: u16 = 0,
        /// Details about the last move selected/used by each player required to detect desyncs.
        last_moves: [2]MoveDetails = @splat(.{}),
        /// The pseudo random number generator.
        rng: RNG,

        /// Returns the `Side` for the given `player`.
        pub fn side(self: anytype, player: Player) PointerType(@TypeOf(self), Side) {
            assert(isPointerTo(self, Self));
            return &self.sides[@backingInt(player)];
        }

        /// Returns the `Side` of the opponent for the given `player`
        pub fn foe(self: anytype, player: Player) PointerType(@TypeOf(self), Side) {
            assert(isPointerTo(self, Self));
            return &self.sides[@backingInt(player.foe())];
        }

        /// Returns an identifier for the active Pokémon of `player`.
        pub fn active(self: *const Self, player: Player) ID {
            return player.ident(@intCast(self.side(player).order[0]));
        }

        /// Returns the `MoveDetails` for the given `player`.
        pub fn lastMove(
            self: anytype,
            player: Player,
        ) PointerType(@TypeOf(self), MoveDetails) {
            assert(isPointerTo(self, Self));
            return &self.last_moves[@backingInt(player)];
        }

        /// Returns the result of applying Player 1's choice `c1` and Player 2's choice `c2` to the
        /// battle, optionally writing protocol message logs to `options.log` if `pkmn.options.log`
        /// is enabled.
        pub fn update(self: *Self, c1: Choice, c2: Choice, options: anytype) !Result {
            return mechanics.update(self, c1, c2, options);
        }

        /// Fills in `out` with the possible choices for the `player` given the `request` and
        /// Generation I battle state and returns the number of choices written. `out` must have
        /// length at least `MAX_CHOICES` (`CHOICES_SIZE` is recommended) as slots at indexes >= the
        /// return value may be written speculatively and contain garbage data.
        ///
        /// This function may return 0 due to how the Transform + Mirror Move/Metronome PP error
        /// interacts with Disable, in which case there are no possible choices for the player to
        /// make (i.e. on the cartridge a soft-lock occurs).
        ///
        /// This function will always return choices > 0 if `pkmn.options.showdown` is true.
        pub fn choices(self: *const Self, player: Player, request: Choice.Type, out: []Choice) u8 {
            return mechanics.choices(self, player, request, out);
        }
    };
}

test Battle {
    try expectEqual(384, @sizeOf(Battle(PRNG)));
}

/// Representation of one side of a Generation I Pokémon battle.
pub const Side = extern struct {
    /// The player's party in its original order
    pokemon: [6]Pokemon = @splat(.{}),
    /// The active Pokémon for the side, zero initialized if the battle has yet to start.
    /// Note that fainted Pokémon are still consider "active" until their replacement switches in.
    active: ActivePokemon = .{},
    /// One-based slot indexes reflecting the current order of the player's party.
    order: [6]u8 = @splat(0),
    /// The last move the player selected.
    last_selected_move: Move = .None,
    /// The last move the player used.
    last_used_move: Move = .None,

    comptime {
        assert(@sizeOf(Side) == 184);
    }

    /// Returns the stored `Pokemon` corresponding to the one-indexed party `slot`.
    pub fn get(self: anytype, slot: u8) PointerType(@TypeOf(self), Pokemon) {
        assert(isPointerTo(self, Side));
        assert(slot > 0 and slot <= 6);
        const id = self.order[slot - 1];
        assert(id > 0 and id <= 6);
        return &self.pokemon[id - 1];
    }

    /// Returns the stored `Pokemon` corresponding to the `active` Pokémon (slot 1).
    pub fn stored(self: anytype) PointerType(@TypeOf(self), Pokemon) {
        assert(isPointerTo(self, Side));
        return self.get(1);
    }
};

/// Representation of the state for single Generation I Pokémon while active in battle.
pub const ActivePokemon = extern struct {
    /// The active Pokémon's modified stats.
    stats: Stats(u16) = .{},
    /// The active Pokémon's current species.
    species: Species = .None,
    /// The active Pokémon's current types.
    types: Types = .{},
    /// The active Pokémon's boosts.
    boosts: Boosts = .{},
    /// The active Pokémon's currently disabled move.
    disabled: Move = .None,
    /// The active Pokémon's volatile statuses and associated data.
    volatiles: Volatiles = .{},
    /// The active Pokémon's current move slots.
    moves: [4]MoveSlot = @splat(.{}),

    comptime {
        assert(@sizeOf(ActivePokemon) == 32);
    }

    /// Returns the active Pokémon's current move slot located at the one-indexed `mslot`.
    pub fn move(self: anytype, mslot: u8) PointerType(@TypeOf(self), MoveSlot) {
        assert(isPointerTo(self, ActivePokemon));
        assert(mslot > 0 and mslot <= 4);
        assert(self.moves[mslot - 1].id != .None);
        return &self.moves[mslot - 1];
    }
};

/// Representation of the state for single Generation I Pokémon while inactive in the party.
pub const Pokemon = extern struct {
    /// The Pokémon's unmodified stats.
    stats: Stats(u16) = .{},
    /// The Pokémon's original stored move slots.
    moves: [4]MoveSlot = @splat(.{}),
    /// The Pokémon's current HP.
    hp: u16 = 0,
    /// The Pokémon's current status.
    status: u8 = 0,
    /// The Pokémon's original species.
    species: Species = .None,
    /// The Pokémon's original types.
    types: Types = .{},
    /// The Pokémon's level.
    level: u8 = 100,

    comptime {
        assert(@sizeOf(Pokemon) == 24);
    }

    /// Returns the Pokémon's original move slot located at the one-indexed `mslot`.
    pub fn move(self: anytype, mslot: u8) PointerType(@TypeOf(self), MoveSlot) {
        assert(isPointerTo(self, Pokemon));
        assert(mslot > 0 and mslot <= 4);
        assert(self.moves[mslot - 1].id != .None);
        return &self.moves[mslot - 1];
    }
};

/// Representation of a Generation I Pokémon's move slot in a battle.
pub const MoveSlot = bitpack struct(u16) {
    /// The identifier for the move.
    id: Move = .None,
    /// The remaining PP of the move.
    pp: u6 = 0,
    /// Whether the opponent's view of this slot's PP (`wEnemyMonPP`) disagrees on zero vs.
    /// non-zero (used to detect the cartridge Disable PP desync).
    desync: bool = false,

    _: u1 = 0,

    comptime {
        assert(@sizeOf(MoveSlot) == 2);
    }
};

test MoveSlot {
    var ms: MoveSlot = .{ .id = .Wrap, .pp = 1 };
    ms.pp -%= 1;
    ms.desync = true;
    try expectEqual(Move.Wrap, ms.id);
    try expectEqual(0, ms.pp);
    try expect(ms.desync);
    ms.pp -%= 1;
    try expectEqual(63, ms.pp);
    try expect(ms.desync);
}

/// Details required to detect desyncs based on the move last selected/executed by players.
pub const MoveDetails = bitpack struct(if (showdown) u16 else u8) {
    /// The move slot index of the last move selected in the battle menu.
    index: if (showdown) u8 else u4 = 0,
    /// Whether the last move executed was counterable.
    counterable: bool = false,
    /// Whether the opponent perceives the last selected move (`wEnemySelectedMove`) as Counter.
    counter: bool = false,
    /// Whether the opponent perceives the last selected move (`wEnemySelectedMove`) as Quick
    /// Attack. Mirrors `counter` for detecting turn-order priority and speed-tie RNG desyncs when
    /// skipped move selection causes `wPlayerSelectedMove` and `wEnemySelectedMove` to diverge.
    quick_attack: bool = false,
    /// Whether the player's own move data (`wPlayerMovePower`/`wPlayerMoveType`) was overwritten
    /// without being reloaded by `GetCurrentMove` (cleared on move selection in `saveMove` and
    /// move execution in `setCounterable`). Used for two cartridge behaviors:
    ///   - Rage 40 BP (`!showdown`): `HandleSelfConfusionDamage` overwrites `MovePower=40` and
    ///     subsequent Rage turns skip `GetCurrentMove`, so `volatiles.Rage` + `overwritten`
    ///     identifies doubled-BP Rage (neither Bide nor `SKIP_TURN` can run during Rage).
    ///   - Counter desync (`!pkmn.options.mod`): tracks when `wPlayerMove*` is counterable even
    ///     though `last_selected_move` isn't (confusion self-hit, Bide unleash, or a previously
    ///     counterable move preserved across `SKIP_TURN`).
    overwritten: bool = false,

    _: if (showdown) u4 else u0 = 0,
};

/// Bitfield representation of a Generation I & II Pokémon's major status condition.
pub const Status = enum(u8) {
    // 0 and 1 bits are also used for SLP
    SLP = 2,
    PSN = 3,
    BRN = 4,
    FRZ = 5,
    PAR = 6,
    // In Generation I & II, the "badly poisoned" status is marked with Volatiles.Toxic instead of
    // being via a TOX status, however we need to use this top bit for Pokémon Showdown quirks:
    //
    //   - when combined with a valid sleep duration (or 0), it indicates that the `SLP` status was
    //     self-inflicted (required in order to implement Pokémon Showdown's "Sleep Clause Mod")
    //   - when combined with `PSN` it indicates that the Pokémon is actually badly poisoned
    //     (required in order to send the same incorrect protocol messages as Pokémon Showdown - the
    //     Toxic volatile alone is not sufficient in compatibility mode because it gets lost on
    //     switch)
    EXT = 7,

    pub const TOX = 0b10001000;

    const SLEEP = 0b111;

    /// Whether or not the status `num` is the same as `status`.
    pub fn is(num: u8, status: Status) bool {
        if (status == .SLP) return Status.duration(num) > 0;
        return ((num >> @intCast(@backingInt(status))) & 1) != 0;
    }

    /// Initializes a non-sleep `status`. Use `slp` or `slf` to initialize a sleep status.
    pub fn init(status: Status) u8 {
        assert(status != .SLP and status != .EXT);
        return @as(u8, 1) << @intCast(@backingInt(status));
    }

    /// Initializes a non self-inflicted sleep status with duration `dur`.
    pub fn slp(dur: u3) u8 {
        assert(dur > 0);
        return @as(u8, dur);
    }

    /// Initializes a self-inflicted sleep status with duration `dur`.
    pub fn slf(dur: u3) u8 {
        assert(dur > 0);
        return 0x80 | slp(dur);
    }

    /// Returns the duration of a sleep status.
    pub fn duration(num: u8) u3 {
        return @intCast(num & SLEEP);
    }

    /// Returns whether `num` reflects any status.
    pub fn any(num: u8) bool {
        return num > 0;
    }

    /// Returns a human-readable representation of the status `num`.
    pub fn name(num: u8) []const u8 {
        if (Status.is(num, .EXT)) return if (num == Status.TOX) "TOX" else "SLF";
        if (Status.is(num, .SLP)) return "SLP";
        if (Status.is(num, .PSN)) return "PSN";
        if (Status.is(num, .BRN)) return "BRN";
        if (Status.is(num, .FRZ)) return "FRZ";
        if (Status.is(num, .PAR)) return "PAR";
        return "OK";
    }
};

test Status {
    try expect(!Status.any(0));

    try expect(Status.is(Status.init(.PSN), .PSN));
    try expect(!Status.is(Status.init(.PSN), .PAR));
    try expect(Status.is(Status.init(.BRN), .BRN));
    try expect(!Status.is(Status.init(.FRZ), .SLP));
    try expect(Status.is(Status.init(.FRZ), .FRZ));

    try expect(!Status.is(0, .SLP));
    try expect(Status.is(Status.slp(5), .SLP));
    try expect(!Status.is(Status.slp(5), .EXT));
    try expect(!Status.is(Status.slp(7), .PSN));
    try expectEqual(5, Status.duration(Status.slp(5)));
    try expect(Status.is(Status.slf(2), .SLP));
    try expect(Status.is(Status.slf(2), .EXT));
    try expect(Status.is(Status.TOX, .PSN));
    try expect(Status.is(Status.TOX, .EXT));
    try expectEqual(1, Status.duration(Status.slp(1)));
}

/// Bitfield representation of volatile statuses and associated data in Generation I.
pub const Volatiles = bitpack struct(u64) {
    /// Whether the "Bide" volatile status is present.
    Bide: bool = false,
    /// Whether the "Thrashing" volatile status is present.
    Thrashing: bool = false,
    /// Whether the "MultiHit" volatile status is present.
    MultiHit: bool = false,
    /// Whether the "Flinch" volatile status is present.
    Flinch: bool = false,
    /// Whether the "Charging" volatile status is present.
    Charging: bool = false,
    /// Whether the "Binding" volatile status is present.
    Binding: bool = false,
    /// Whether the "Invulnerable" volatile status is present.
    Invulnerable: bool = false,
    /// Whether the "Confusion" volatile status is present.
    Confusion: bool = false,

    /// Whether the "Mist" volatile status is present.
    Mist: bool = false,
    /// Whether the "FocusEnergy" volatile status is present.
    FocusEnergy: bool = false,
    /// Whether the "Substitute" volatile status is present.
    Substitute: bool = false,
    /// Whether the "Recharging" volatile status is present.
    Recharging: bool = false,
    /// Whether the "Rage" volatile status is present.
    Rage: bool = false,
    /// Whether the "LeechSeed" volatile status is present.
    LeechSeed: bool = false,
    /// Whether the "Toxic" volatile status is present.
    Toxic: bool = false,
    /// Whether the "LightScreen" volatile status is present.
    LightScreen: bool = false,

    /// Whether the "Reflect" volatile status is present.
    Reflect: bool = false,
    /// Whether the "Transform" volatile status is present.
    Transform: bool = false,
    /// The remaining turns of confusion
    confusion: u3 = 0,
    /// The number of attacks remaining
    attacks: u3 = 0,

    /// A union of either:
    ///   - the total accumulated damage from Bide
    ///   - the overwritten accuracy of certain moves
    state: u16 = 0,
    /// The remaining HP of the Substitute.
    substitute: u8 = 0,
    /// The identity of whom the active Pokémon is transformed into.
    transform: u4 = 0,
    /// The remaining turns the move is disabled.
    disable_duration: u4 = 0,
    /// The move slot (1-4) that is disabled.
    disable_move: u3 = 0,
    /// The number of turns toxic damage has been accumulating.
    toxic: u5 = 0,
};

test Volatiles {
    var volatiles: Volatiles = .{};
    volatiles.Confusion = true;
    volatiles.confusion = 2;
    volatiles.Thrashing = true;
    volatiles.state = 235;
    volatiles.attacks = 3;
    volatiles.Substitute = true;
    volatiles.substitute = 42;
    volatiles.toxic = 4;
    volatiles.disable_move = 2;
    volatiles.disable_duration = 4;

    try expect(volatiles.Confusion);
    try expect(volatiles.Thrashing);
    try expect(volatiles.Substitute);
    try expect(!volatiles.Recharging);
    try expect(!volatiles.Transform);
    try expect(!volatiles.MultiHit);

    try expectEqual(235, volatiles.state);
    try expectEqual(42, volatiles.substitute);
    try expectEqual(2, volatiles.disable_move);
    try expectEqual(4, volatiles.disable_duration);
    try expectEqual(2, volatiles.confusion);
    try expectEqual(4, volatiles.toxic);
    try expectEqual(3, volatiles.attacks);
}

/// Representation of a Pokémon's stats in Generation I.
pub fn Stats(comptime T: type) type {
    return extern struct {
        hp: T = 0,
        atk: T = 0,
        def: T = 0,
        spe: T = 0,
        spc: T = 0,

        /// Computes the value of `stat` given a `base`, `dv`, stat `exp` and `level`.
        pub fn calc(comptime stat: []const u8, base: T, dv: u4, exp: u16, level: u8) T {
            assert(level > 0 and level <= 100);
            const float: f32 = @floatFromInt(exp);
            const evs: u16 = @min(255, @as(u16, @intFromFloat(@ceil(@sqrt(float)))));
            const core: u32 = (2 *% (@as(u32, base) +% dv)) +% (evs / 4);
            const factor: u32 = if (std.mem.eql(u8, stat, "hp")) level + 10 else 5;
            return @intCast(core *% @as(u32, level) / 100 +% factor);
        }
    };
}

test Stats {
    try expectEqual(5, @sizeOf(Stats(u8)));
    const stats = Stats(u16){ .atk = 2, .spe = 3 };
    try expectEqual(2, stats.atk);
    try expectEqual(0, stats.def);

    var base = Species.get(.Gyarados).stats;
    try expectEqual(127, Stats(u16).calc("hp", base.hp, 0, 5120, 38));
    base = Species.get(.Pidgeot).stats;
    try expectEqual(279, Stats(u16).calc("spe", base.spe, 15, 63001, 100));
}

/// Representation of a Pokémon's boosts in Generation I.
pub const Boosts = extern struct {
    data: [3]u8 = @splat(0),

    comptime {
        assert(@sizeOf(Boosts) == 3);
    }

    pub const Boost = enum(u3) {
        atk = 0,
        def = 1,
        spe = 2,
        spc = 3,
        accuracy = 4,
        evasion = 5,
    };

    pub fn init(b: struct {
        atk: i4 = 0,
        def: i4 = 0,
        spe: i4 = 0,
        spc: i4 = 0,
        accuracy: i4 = 0,
        evasion: i4 = 0,
    }) Boosts {
        return .{ .data = .{
            pack(b.atk, b.def),
            pack(b.spe, b.spc),
            pack(b.accuracy, b.evasion),
        } };
    }

    pub fn get(self: Boosts, boost: Boost) i4 {
        const i = @backingInt(boost);
        const shift: u3 = @as(u3, i & 1) * 4;
        return @bitCast(@as(u4, @truncate(self.data[i >> 1] >> shift)));
    }

    pub fn set(self: *Boosts, boost: Boost, val: i4) void {
        assert(val >= -6 and val <= 6);
        const i = @backingInt(boost);
        const shift: u3 = @as(u3, i & 1) * 4;
        const mask = @as(u8, 0x0F) << shift;
        const raw: u8 = @as(u4, @bitCast(val));
        self.data[i >> 1] = (self.data[i >> 1] & ~mask) | (raw << shift);
    }

    pub fn atk(self: Boosts) i4 {
        return self.get(.atk);
    }

    pub fn def(self: Boosts) i4 {
        return self.get(.def);
    }

    pub fn spe(self: Boosts) i4 {
        return self.get(.spe);
    }

    pub fn spc(self: Boosts) i4 {
        return self.get(.spc);
    }

    pub fn accuracy(self: Boosts) i4 {
        return self.get(.accuracy);
    }

    pub fn evasion(self: Boosts) i4 {
        return self.get(.evasion);
    }

    fn pack(lo: i4, hi: i4) u8 {
        assert(lo >= -6 and lo <= 6 and hi >= -6 and hi <= 6);
        return @as(u8, @as(u4, @bitCast(lo))) | (@as(u8, @as(u4, @bitCast(hi))) << 4);
    }
};

test Boosts {
    var boosts = Boosts.init(.{ .spc = -6 });
    try expectEqual(0, boosts.atk());
    try expectEqual(-6, boosts.spc());
    boosts.set(.spe, 5);
    try expectEqual(5, boosts.spe());
    try expectEqual(-6, boosts.spc());
    boosts.set(.accuracy, -3);
    boosts.set(.evasion, 4);
    try expectEqual(-3, boosts.accuracy());
    try expectEqual(4, boosts.evasion());
    boosts.set(.def, -1);
    try expectEqual(0, boosts.atk());
    try expectEqual(-1, boosts.def());
}

/// Representation of a Generation I Pokémon move.
pub const Move = moves.Move;

test Move {
    try expectEqual(2, @backingInt(Move.KarateChop));
    const move = Move.get(.Fissure);
    try expectEqual(Move.Effect.OHKO, move.effect);
    try expectEqual(rng.Gen12.percent(30), move.accuracy);
    try expectEqual(Type.Ground, move.type);

    try expect(!Move.Effect.onBegin(.None));
    try expect(Move.Effect.onBegin(.Confusion));
    try expect(Move.Effect.onBegin(.Transform));
    try expect(!Move.Effect.onBegin(.AccuracyDown1));

    try expect(!Move.Effect.isStatDown(.Transform));
    try expect(Move.Effect.isStatDown(.AccuracyDown1));
    try expect(Move.Effect.isStatDown(.SpeedDown1));
    try expect(!Move.Effect.isStatDown(.AttackUp1));

    try expect(!Move.Effect.onEnd(.Transform));
    try expect(Move.Effect.onEnd(.AccuracyDown1));
    try expect(Move.Effect.onEnd(.SpeedUp2));
    try expect(!Move.Effect.onEnd(.Charge));

    try expect(!Move.Effect.alwaysHappens(.SpeedUp2));
    try expect(Move.Effect.alwaysHappens(.DrainHP));
    try expect(Move.Effect.alwaysHappens(.Recoil));
    try expect(!Move.Effect.alwaysHappens(.Charge));
    try expect(!Move.Effect.alwaysHappens(.SpeedDownChance));
    try expect(Move.Effect.alwaysHappens(.Rage));

    // all considered "always happens" on cartridge
    try expect(!Move.Effect.alwaysHappens(.DoubleHit));
    try expect(!Move.Effect.alwaysHappens(.MultiHit));
    try expect(!Move.Effect.alwaysHappens(.Twineedle));

    try expect(!Move.Effect.isSpecial(.SpeedUp2));
    try expect(Move.Effect.isSpecial(.DrainHP));
    try expect(Move.Effect.isSpecial(.Rage)); // other on cartridge
    try expect(Move.Effect.isSpecial(.DoubleHit));
    try expect(Move.Effect.isSpecial(.MultiHit));
    try expect(!Move.Effect.isSpecial(.Twineedle));

    try expect(!Move.Effect.isMulti(.Thrashing));
    try expect(Move.Effect.isMulti(.DoubleHit));
    try expect(Move.Effect.isMulti(.MultiHit));
    try expect(Move.Effect.isMulti(.Twineedle));
    try expect(!Move.Effect.isMulti(.AttackDownChance));

    try expect(!Move.Effect.isStatDownChance(.Thrashing));
    try expect(Move.Effect.isStatDownChance(.AttackDownChance));
    try expect(Move.Effect.isStatDownChance(.SpecialDownChance));
    try expect(!Move.Effect.isStatDownChance(.BurnChance1));

    try expect(!Move.Effect.isSecondaryChance(.MultiHit));
    try expect(Move.Effect.isSecondaryChance(.Twineedle));
    try expect(Move.Effect.isSecondaryChance(.PoisonChance2));
    try expect(!Move.Effect.isSecondaryChance(.Disable));
}

/// Representation of a Generation I Pokémon species.
pub const Species = species.Species;

test Species {
    try expectEqual(2, @backingInt(Species.Ivysaur));
    try expectEqual(100, Species.get(.Mew).stats.def);
}

/// Representation of a Generation I type in Pokémon.
pub const Type = types.Type;
/// Representation of a Generation I Pokémon's typing.
pub const Types = types.Types;

/// Modifiers for the effectiveness of a type vs. another type in Pokémon.
pub const Effectiveness = enum(u8) {
    Immune = 0,
    Resisted = 5,
    Neutral = 10,
    Super = 20,

    /// Used to determine the effectiness of a neutral damage hit.
    pub const neutral: u16 =
        @backingInt(Effectiveness.Neutral) * @backingInt(Effectiveness.Neutral);
    /// Used to detect whether there is a mismatch in type effectivness (relevant for precedence).
    pub const mismatch: u16 =
        @backingInt(Effectiveness.Resisted) + @backingInt(Effectiveness.Super);

    comptime {
        assert(@sizeOf(Effectiveness) == 1);
    }
};

test Types {
    try expectEqual(14, @backingInt(Type.Dragon));
    try expectEqual(20, @backingInt(Effectiveness.Super));

    try expect(!Type.Ghost.special());
    try expect(Type.Dragon.special());

    try expectEqual(Effectiveness.Immune, Type.effectiveness(.Ghost, .Psychic));
    try expectEqual(Effectiveness.Super, Type.Water.effectiveness(.Fire));
    try expectEqual(Effectiveness.Resisted, Type.effectiveness(.Fire, .Water));
    try expectEqual(Effectiveness.Neutral, Type.effectiveness(.Normal, .Grass));

    try expectEqual(3, Type.precedence(.Water, .Water));
    try expectEqual(26, Type.precedence(.Bug, .Ghost));
    try expect(Type.precedence(.Poison, .Bug) > Type.precedence(.Poison, .Poison));

    const t: Types = .{ .type1 = .Rock, .type2 = .Ground };
    try expect(!t.immune(.Grass));
    try expect(t.immune(.Electric));

    try expect(!t.includes(.Fire));
    try expect(t.includes(.Rock));
}

/// Representation of a Generation I Pokémon's determinant values.
pub const DVs = struct {
    /// The Attack DV.
    atk: u4 = 15,
    /// The Defense DV.
    def: u4 = 15,
    /// The Speed DV.
    spe: u4 = 15,
    /// The Special DV.
    spc: u4 = 15,

    /// The computed HP DV.
    pub fn hp(self: DVs) u4 {
        return ((self.atk & 1) << 3) | ((self.def & 1) << 2) |
            ((self.spe & 1) << 1) | (self.spc & 1);
    }

    /// Produces a random set of DVs given `rand`.
    pub fn random(rand: *rng.PSRNG) DVs {
        return .{
            .atk = if (rand.chance(u8, 1, 5)) rand.range(u4, 1, 15 + 1) else 15,
            .def = if (rand.chance(u8, 1, 5)) rand.range(u4, 1, 15 + 1) else 15,
            .spe = if (rand.chance(u8, 1, 5)) rand.range(u4, 1, 15 + 1) else 15,
            .spc = if (rand.chance(u8, 1, 5)) rand.range(u4, 1, 15 + 1) else 15,
        };
    }
};

test DVs {
    var dvs: DVs = .{ .spc = 15, .spe = 15 };
    try expectEqual(15, dvs.hp());
    dvs = .{
        .atk = 5,
        .def = 15,
        .spe = 13,
        .spc = 13,
    };
    try expectEqual(15, dvs.hp());
    dvs = .{
        .def = 3,
        .spe = 10,
        .spc = 11,
    };
    try expectEqual(13, dvs.hp());
}
