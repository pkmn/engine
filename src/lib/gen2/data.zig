const DEBUG = @import("../common/debug.zig").print;

const builtin = @import("builtin");
const calc = @import("calc.zig");
const chance = @import("chance.zig");
const data = @import("../common/data.zig");
const gen1 = @import("../gen1/data.zig");
const items = @import("data/items.zig");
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

pub const MAX_CHOICES: usize = 9; // move 1..4, switch 2..6
pub const MAX_LOGS: usize = 180; // TODO

pub const CHOICES_SIZE = if (builtin.mode == .small)
    MAX_CHOICES
else
    std.math.ceilPowerOfTwo(usize, MAX_CHOICES) catch unreachable;
pub const LOGS_SIZE = if (builtin.mode == .small)
    MAX_LOGS
else
    std.math.ceilPowerOfTwo(usize, MAX_LOGS) catch unreachable;

///  Null object pattern implementation of pkmn.battle.Options for Generation II.
pub const NULL = pkmn.battle.options(protocol.NULL, chance.NULL, calc.NULL);

const Choice = data.Choice;
const ID = data.ID;
const Player = data.Player;
const Result = data.Result;

const PointerType = util.PointerType;
const isPointerTo = util.isPointerTo;

const showdown = pkmn.options.showdown;

pub const PRNG = rng.PRNG(2);

pub fn Battle(comptime RNG: anytype) type {
    return extern struct {
        const Self = @This();

        teams: Teams,
        state: State(RNG),

        pub fn side(self: anytype, player: Player) PointerType(@TypeOf(self), Side) {
            assert(isPointerTo(self, Self));
            return self.state.side(player);
        }

        pub fn foe(self: anytype, player: Player) PointerType(@TypeOf(self), Side) {
            assert(isPointerTo(self, Self));
            return self.state.foe(player);
        }

        pub fn active(self: *const Self, player: Player) ID {
            return self.state.active(player);
        }

        pub fn team(self: anytype, player: Player) PointerType(@TypeOf(self), Team) {
            assert(isPointerTo(self, Self));
            return self.teams.get(player);
        }

        pub fn update(self: *Self, c1: Choice, c2: Choice, options: anytype) !Result {
            return self.state.update(&self.teams, c1, c2, options);
        }

        pub fn choices(self: *const Self, player: Player, request: Choice.Type, out: []Choice) u8 {
            return self.state.choices(player, request, out);
        }
    };
}

pub fn State(comptime RNG: anytype) type {
    const padding = if (showdown) 5 else 3;
    return extern struct {
        const Self = @This();

        sides: [2]Side,
        turn: u16 = 0,
        field: Field = .{},
        _: [padding]u8 = @splat(0),
        rng: RNG,

        pub fn side(self: anytype, player: Player) PointerType(@TypeOf(self), Side) {
            assert(isPointerTo(self, Self));
            return &self.sides[@backingInt(player)];
        }

        pub fn foe(self: anytype, player: Player) PointerType(@TypeOf(self), Side) {
            assert(isPointerTo(self, Self));
            return &self.sides[@backingInt(player.foe())];
        }

        pub fn active(self: *const Self, player: Player) ID {
            return player.ident(@intCast(self.side(player).order[0]));
        }

        pub fn update(
            self: *Self,
            teams: *const Teams,
            c1: Choice,
            c2: Choice,
            options: anytype,
        ) !Result {
            return mechanics.update(self, teams, c1, c2, options);
        }

        pub fn choices(self: *const Self, player: Player, request: Choice.Type, out: []Choice) u8 {
            return mechanics.choices(self, player, request, out);
        }
    };
}

test State {
    try expectEqual(224, @sizeOf(State(PRNG)));
    try expectEqual(288, @sizeOf(Teams));
    try expectEqual(512, @sizeOf(Battle(PRNG)));
}

pub const Field = bitpack struct(u8) {
    weather: Weather = .None,
    weather_duration: u4 = 0,
};

pub const Weather = enum(u4) {
    None,
    Rain,
    Sun,
    Sandstorm,
};

pub const Side = extern struct {
    active: ActivePokemon align(8) = .{},
    conditions: Conditions = .{},
    pokemon: [6]Pokemon = @splat(.{}),
    order: [6]u8 = @splat(0),
    last_selected_move: Move = .None,
    // NB: wLastPlayerCounterMove / wLastEnemyCounterMove (wLastPlayerMove / wLastEnemyMove)
    last_used_move: Move = .None,

    const Conditions = bitpack struct(u32) {
        Spikes: bool = false,
        Safeguard: bool = false,
        LightScreen: bool = false,
        Reflect: bool = false,

        safeguard: u4 = 0,
        light_screen: u4 = 0,
        reflect: u4 = 0,

        future_sight: FutureSight = .{},

        const FutureSight = bitpack struct(u16) {
            damage: u12 = 0,
            count: u4 = 0,
        };
    };

    comptime {
        assert(@sizeOf(Side) == 104);
    }

    pub fn get(self: anytype, slot: u8) PointerType(@TypeOf(self), Pokemon) {
        assert(isPointerTo(self, Side));
        assert(slot > 0 and slot <= 6);
        const id = self.order[slot - 1];
        assert(id > 0 and id <= 6);
        return &self.pokemon[id - 1];
    }

    pub fn stored(self: anytype) PointerType(@TypeOf(self), Pokemon) {
        assert(isPointerTo(self, Side));
        return self.get(1);
    }

    pub fn lastMove(self: anytype, encore: bool) Move {
        assert(self.last_used_move != .None or !self.active.volatiles.dirty);
        if (encore) return self.last_used_move;
        return if (self.active.volatiles.dirty) .None else self.last_used_move;
    }

    // TODO
    // pub fn useMove(self: anytype) void {
    //     assert(side.last_selected_move != .None);
    //     self.last_used_move = side.last_selected_move;
    //     self.active.volatiles.dirty = false;
    // }
};

pub const Pokemon = extern struct {
    hp: u16 = 0,
    pp: [4]u8 = @splat(0),
    status: u8 = 0,
    item: Item = .None,

    comptime {
        assert(@sizeOf(Pokemon) == 8);
    }
};

pub const Teams = extern struct {
    p1: Team = .{},
    p2: Team = .{},

    comptime {
        assert(@sizeOf(Teams) == 288);
    }

    pub fn get(self: anytype, player: Player) PointerType(@TypeOf(self), Team) {
        assert(isPointerTo(self, Teams));
        return if (player == .P1) &self.p1 else &self.p2;
    }
};

pub const Team = extern struct {
    sets: [6]Set = @splat(.{}),

    comptime {
        assert(@sizeOf(Team) == 144);
    }

    pub fn get(self: anytype, side: *const Side, slot: u8) PointerType(@TypeOf(self), Set) {
        assert(isPointerTo(self, Team));
        assert(slot > 0 and slot <= 6);
        const id = side.order[slot - 1];
        assert(id > 0 and id <= 6);
        return &self.sets[id - 1];
    }

    pub fn stored(self: anytype, side: *const Side) PointerType(@TypeOf(self), Set) {
        assert(isPointerTo(self, Team));
        return self.get(side, 1);
    }
};

// NOTE: DVs (Gender & Hidden Power) and Happiness are stored only in Set
pub const ActivePokemon = extern struct {
    volatiles: Volatiles align(4) = .{},
    stats: Stats(u16) = .{},
    moves: [4]MoveSlot = @splat(.{}),
    boosts: Boosts = .{},
    types: Types = .{},
    species: Species = .None,

    _: u8 = 0,

    comptime {
        assert(@sizeOf(ActivePokemon) == 44);
    }

    pub fn move(self: anytype, mslot: u8) PointerType(@TypeOf(self), MoveSlot) {
        assert(isPointerTo(self, ActivePokemon));
        assert(mslot > 0 and mslot <= 4);
        assert(self.moves[mslot - 1].id != .None);
        return &self.moves[mslot - 1];
    }
};

pub const Set = extern struct {
    stats: Stats(u16) = .{},
    dvs: DVs = .{},
    moves: [4]Move = @splat(.None),
    types: Types = .{},
    species: Species = .None,
    level: u8 = 100,
    happiness: u8 = 255,

    _: u8 = 0,

    comptime {
        assert(@sizeOf(Set) == 24);
    }
};

pub const Gender = enum(u2) {
    Male,
    Female,
    Unknown,
};

pub const DVs = bitpack struct(u16) {
    gender: Gender = .Male,
    pow: u6 = 40,
    type: Type = .Dark,

    pub fn init(g: Gender, p: u6, t: Type) DVs {
        assert(p >= 1 and p <= 40);
        assert(t != .Normal and t != .@"???");
        return .{ .gender = g, .pow = p, .type = t };
    }

    pub fn power(dvs: DVs) u8 {
        return @as(u8, dvs.pow) + 30;
    }

    pub fn from(specie: Species, dvs: gen1.DVs) DVs {
        const ratio = Species.get(specie).ratio;
        const g: Gender = switch (ratio) {
            0x00 => .Male,
            0xFE => .Female,
            0xFF => .Unknown,
            else => if (((@as(u8, dvs.atk) << 4) | dvs.spe) < ratio) Gender.Female else Gender.Male,
        };
        const p: u6 = @intCast(1 + ((5 * @as(u8, (dvs.atk & 0b1000) | ((dvs.def & 0b1000) >> 1) |
            ((dvs.spe & 0b1000) >> 2) | ((dvs.spc & 0b1000) >> 3)) + (dvs.spc & 0b0011)) >> 1));
        const t = @as(u8, dvs.def & 0b0011) + (@as(u8, dvs.atk & 0b0011) << 2);
        return .{ .gender = g, .pow = p, .type = Type.hiddenPower(t) };
    }
};

test DVs {
    var dvs = DVs.from(.Mewtwo, .{ .def = 13 });
    try expectEqual(Gender.Unknown, dvs.gender);
    try expectEqual(Type.Ice, dvs.type);
    try expectEqual(70, dvs.power());

    dvs = DVs.from(.Pikachu, .{ .spc = 14 });
    try expectEqual(Gender.Male, dvs.gender);
    try expectEqual(Type.Dark, dvs.type);
    try expectEqual(69, dvs.power());

    dvs = DVs.from(.Cyndaquil, .{ .atk = 1, .def = 3, .spe = 10, .spc = 9 });
    try expectEqual(Gender.Female, dvs.gender);
    dvs = DVs.from(.Cyndaquil, .{ .atk = 14, .def = 7, .spe = 11, .spc = 2 });
    try expectEqual(Gender.Male, dvs.gender);
    dvs = DVs.from(.Sandshrew, .{ .atk = 7, .def = 10, .spe = 10, .spc = 10 });
    try expectEqual(Gender.Female, dvs.gender);
    dvs = DVs.from(.Sandshrew, .{ .atk = 6, .def = 15, .spe = 7, .spc = 5 });
    try expectEqual(Gender.Female, dvs.gender);
}

/// Representation of a Generation II Pokémon's move slot in a battle.
pub const MoveSlot = extern struct {
    /// The identifier for the move.
    id: Move = .None,
    /// The remaining PP of the move.
    pp: u8 = 0,

    comptime {
        assert(@sizeOf(MoveSlot) == 2);
    }
};

pub const PP = gen1.PP;
pub const q16 = gen1.q16;
pub const Status = gen1.Status;

/// TODO
pub const TriAttack = enum(u2) { PAR, FRZ, BRN };

pub const Volatiles = bitpack struct(u128) {
    Bide: bool = false,
    Thrashing: bool = false,
    BeatUp: bool = false,
    Flinch: bool = false,
    Charging: bool = false,
    Underground: bool = false,
    Flying: bool = false,
    Confusion: bool = false,

    Mist: bool = false,
    FocusEnergy: bool = false,
    Substitute: bool = false,
    Recharging: bool = false,
    Rage: bool = false,
    LeechSeed: bool = false,
    Toxic: bool = false,
    Transform: bool = false,

    Nightmare: bool = false,
    Curse: bool = false,
    Protect: bool = false,
    Foresight: bool = false,
    PerishSong: bool = false,
    Endure: bool = false,
    Rollout: bool = false,
    Attract: bool = false,

    DefenseCurl: bool = false,
    Encore: bool = false,
    LockOn: bool = false,
    DestinyBond: bool = false,
    Trapped: bool = false,

    switched: bool = false,
    // TODO: replace with simply looking at Choice on Battle
    switching: bool = false,
    // TODO: simply store both last moves on side
    dirty: bool = false,

    frozen: bool = false,
    minimized: bool = false,
    _: u10 = 0,
    // TODO: is this needed for unmodified stats?
    transform: u4 = 0,

    bide: u16 = 0,
    bind: Bind = .{},
    disable: Disable = .{},
    rage: u8 = 0,
    substitute: u8 = 0,
    toxic: u8 = 0,
    confusion: u4 = 0,
    encore: u4 = 0,
    // TODO merge with attacks (ie rollout/thrashing)? need to be zeroed at same time
    fury_cutter: u4 = 0,
    perish_song: u4 = 0,
    protect: u4 = 0,
    attacks: u4 = 0, // bide/thrashing/rollout turns

    const Bind = bitpack struct(u8) {
        duration: u4 = 0,
        reason: u4 = 0,
    };

    const Disable = bitpack struct(u8) {
        move: u4 = 0,
        duration: u4 = 0,
    };
};

pub fn Stats(comptime T: type) type {
    return extern struct {
        hp: T = 0,
        atk: T = 0,
        def: T = 0,
        spe: T = 0,
        spa: T = 0,
        spd: T = 0,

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
    try expectEqual(12, @sizeOf(Stats(u16)));
    const stats = Stats(u8){ .spd = 2, .spe = 3 };
    try expectEqual(2, stats.spd);
    try expectEqual(0, stats.def);

    var base = Species.get(.Gyarados).stats;
    try expectEqual(127, Stats(u16).calc("hp", base.hp, 0, 5120, 38));
    base = Species.get(.Pidgeot).stats;
    try expectEqual(279, Stats(u16).calc("spe", base.spe, 15, 63001, 100));
}

pub const Boosts = bitpack struct(u32) {
    atk: i4 = 0,
    def: i4 = 0,
    spe: i4 = 0,
    spa: i4 = 0,
    spd: i4 = 0,
    accuracy: i4 = 0,
    evasion: i4 = 0,
    _: i4 = 0,

    comptime {
        assert(@sizeOf(Boosts) == 4);
    }

    pub const Boost = enum(u3) {
        atk = 0,
        def = 1,
        spe = 2,
        spa = 3,
        spd = 4,
        accuracy = 5,
        evasion = 6,
    };

    pub fn get(self: Boosts, boost: Boost) i4 {
        const shift: u5 = @as(u5, @backingInt(boost)) * 4;
        return @bitCast(@as(u4, @truncate(@as(u32, @bitCast(self)) >> shift)));
    }

    pub fn set(self: *Boosts, boost: Boost, val: i4) void {
        assert(val >= -6 and val <= 6);
        const shift: u5 = @as(u5, @backingInt(boost)) * 4;
        const mask = @as(u32, 0xF) << shift;
        const raw: u32 = @as(u4, @bitCast(val));
        self.* = @bitCast((@as(u32, @bitCast(self.*)) & ~mask) | (raw << shift));
    }
};

test Boosts {
    var boosts: Boosts = .{ .spd = -6 };
    try expectEqual(0, boosts.atk);
    try expectEqual(-6, boosts.spd);
    var stat: Boosts.Boost = .spd;
    try expectEqual(-6, boosts.get(stat));
    stat = .spe;
    boosts.set(stat, 5);
    try expectEqual(5, boosts.spe);
    try expectEqual(-6, boosts.spd);
    try expectEqual(0, boosts.spa);
}

pub const Item = items.Item;

test Item {
    try expect(Item.boost(.MasterBall) == null);
    try expectEqual(Type.Normal, Item.boost(.PinkBow).?);
    try expectEqual(Type.Normal, Item.boost(.PolkadotBow).?);
    try expectEqual(Type.Dark, Item.boost(.BlackGlasses).?);

    try expect(!Item.isMail(.UpGrade));
    try expect(Item.isMail(.FlowerMail));
    try expect(Item.isMail(.MirageMail));
    try expect(!Item.isMail(.TownMap));
}

pub const Move = moves.Move;

test Move {
    try expectEqual(251, @backingInt(Move.BeatUp));
    const move = Move.get(.DynamicPunch);
    try expectEqual(Move.Effect.ConfusionChance, move.effect);
    try expectEqual(rng.Gen12.percent(50), move.accuracy);
    try expectEqual(rng.Gen12.percent(100), move.chance);
    try expectEqual(5, Move.pp(.DynamicPunch));
    try expectEqual(-1, Move.get(.Counter).priority);
    try expect(!move.effect.isHighCritical());
    try expect(Move.get(.KarateChop).effect.isHighCritical());
    try expect(Move.get(.RazorWind).effect.isHighCritical());
}

pub const Species = species.Species;

test Species {
    try expectEqual(152, @backingInt(Species.Chikorita));
    try expectEqual(100, Species.get(.Celebi).stats.spd);
}

pub const Type = types.Type;
pub const Types = types.Types;
pub const Effectiveness = gen1.Effectiveness;

test Types {
    try expectEqual(13, @backingInt(Type.Electric));

    try expect(!Type.Steel.special());
    try expect(Type.Dark.special());

    try expectEqual(3, Type.precedence(.Water, .Water));
    try expect(Type.precedence(.Poison, .Bug) > Type.precedence(.Poison, .Poison));
    try expect(Type.precedence(.Ice, .Fire) > Type.precedence(.Ice, .Water));

    try expectEqual(Effectiveness.Super, Type.effectiveness(.Ghost, .Psychic));
    try expectEqual(Effectiveness.Super, Type.effectiveness(.Water, .Fire));
    try expectEqual(Effectiveness.Resisted, Type.effectiveness(.Fire, .Water));
    try expectEqual(Effectiveness.Neutral, Type.effectiveness(.Normal, .Grass));
    try expectEqual(Effectiveness.Immune, Type.effectiveness(.Poison, .Steel));
}
