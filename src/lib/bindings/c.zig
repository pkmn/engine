const pkmn = @import("../pkmn.zig");
const std = @import("std");

const assert = std.debug.assert;

const ERROR: u8 = 0b1100;

pub const OPTIONS: extern struct {
    showdown: bool,
    log: bool,
    chance: bool,
    calc: bool,
    desyncs: bool,
} = .{
    .showdown = pkmn.options.showdown,
    .log = pkmn.options.log,
    .chance = pkmn.options.chance,
    .calc = pkmn.options.calc,
    .desyncs = pkmn.options.desyncs,
};

pub const MAX_CHOICES = pkmn.MAX_CHOICES;
pub const CHOICES_SIZE = pkmn.CHOICES_SIZE;
pub const MAX_LOGS = pkmn.MAX_LOGS;
pub const LOGS_SIZE = pkmn.LOGS_SIZE;

pub fn choice_init(choice: u8, data: u8) callconv(.c) u8 {
    assert(choice < @typeInfo(pkmn.Choice.Type).@"enum".field_names.len);
    assert(data <= 6);
    return @backingInt(pkmn.Choice{
        .type = @fromBackingInt(@intCast(choice)),
        .data = @intCast(data),
    });
}

pub fn choice_type(choice: u8) callconv(.c) u8 {
    return @backingInt(@as(pkmn.Choice, @fromBackingInt(choice)).type);
}

pub fn choice_data(choice: u8) callconv(.c) u8 {
    return @as(u8, @as(pkmn.Choice, @fromBackingInt(choice)).data);
}

pub fn result_type(result: u8) callconv(.c) u8 {
    return @backingInt(@as(pkmn.Result, @fromBackingInt(result)).type);
}

pub fn result_p1(result: u8) callconv(.c) u8 {
    assert(!err(result));
    return @backingInt(@as(pkmn.Result, @fromBackingInt(result)).p1);
}

pub fn result_p2(result: u8) callconv(.c) u8 {
    assert(!err(result));
    return @backingInt(@as(pkmn.Result, @fromBackingInt(result)).p2);
}

pub fn err(result: u8) callconv(.c) bool {
    return result == ERROR;
}

pub fn psrng_init(prng: *pkmn.PSRNG, seed: u64) callconv(.c) void {
    prng.src = .{ .seed = seed };
}

pub fn psrng_next(prng: *pkmn.PSRNG) callconv(.c) u32 {
    return prng.next();
}

pub fn rational_init(rational: *pkmn.Rational(f64)) callconv(.c) void {
    rational.reset();
}

pub fn rational_reduce(rational: *pkmn.Rational(f64)) callconv(.c) void {
    rational.reduce();
}

pub fn rational_numerator(rational: *const pkmn.Rational(f64)) callconv(.c) f64 {
    return rational.p;
}

pub fn rational_denominator(rational: *const pkmn.Rational(f64)) callconv(.c) f64 {
    return rational.q;
}

const log_options = extern struct {
    buf: [*]u8,
    len: usize,
};

pub fn gen(comptime num: comptime_int) type {
    const g = @field(pkmn, "gen" ++ std.fmt.comptimePrint("{d}", .{num}));

    return struct {
        pub const MAX_CHOICES = g.MAX_CHOICES;
        pub const CHOICES_SIZE = g.CHOICES_SIZE;
        pub const MAX_LOGS = g.MAX_LOGS;
        pub const LOGS_SIZE = g.LOGS_SIZE;

        const chance_options = extern struct {
            probability: pkmn.Rational(f64),
            actions: g.chance.Actions,
            durations: g.chance.Durations,
        };

        const calc_options = extern struct {
            overrides: g.chance.Actions,
        };

        const battle_options = struct {
            writer: pkmn.protocol.Writer,
            log: pkmn.protocol.FixedLog,
            chance: g.Chance(pkmn.Rational(f64)),
            calc: g.Calc,

            comptime {
                assert(@sizeOf(battle_options) <= 128);
                assert(@alignOf(battle_options) <= 8);
            }
        };

        pub fn battle_options_set(
            options: *battle_options,
            log: ?*const log_options,
            chance: ?*const chance_options,
            calc: ?*const calc_options,
        ) callconv(.c) void {
            if (pkmn.options.log) {
                if (log) |l| {
                    options.writer = .{ .buffer = l.buf[0..l.len] };
                    options.log = .{ .writer = &options.writer };
                } else {
                    options.writer.reset();
                }
            }
            if (pkmn.options.chance) {
                if (chance) |c| {
                    options.chance = .{
                        .probability = c.probability,
                        .actions = c.actions,
                        .durations = c.durations,
                    };
                } else {
                    options.chance.reset();
                }
            }
            if (pkmn.options.calc) {
                if (calc) |c| {
                    options.calc = .{ .overrides = c.overrides };
                } else {
                    options.calc = .{};
                }
            }
        }

        pub fn battle_options_chance_probability(
            options: *battle_options,
        ) callconv(.c) *pkmn.Rational(f64) {
            return &options.chance.probability;
        }

        pub fn battle_options_chance_actions(
            options: *battle_options,
        ) callconv(.c) *g.chance.Actions {
            return &options.chance.actions;
        }

        pub fn battle_options_chance_durations(
            options: *battle_options,
        ) callconv(.c) *g.chance.Durations {
            return &options.chance.durations;
        }

        pub fn battle_options_calc_summaries(
            options: *battle_options,
        ) callconv(.c) *g.calc.Summaries {
            return &options.calc.summaries;
        }

        comptime {
            if (num == 1) {
                assert(@sizeOf(g.Teams) == 216);
                assert(@alignOf(g.Teams) <= 2);
                assert(@sizeOf(g.Desync) == 32);
                assert(@sizeOf(g.State(g.PRNG)) == if (pkmn.options.desyncs) 256 else 192);
                assert(@alignOf(g.State(g.PRNG)) <= 8);
                assert(@sizeOf(g.Battle(g.PRNG)) == if (pkmn.options.desyncs) 472 else 408);
                assert(@alignOf(g.Battle(g.PRNG)) <= 8);
            }
        }

        pub fn update(
            state: *g.State(g.PRNG),
            teams: *const g.Teams,
            c1: pkmn.Choice,
            c2: pkmn.Choice,
            opts: ?*battle_options,
        ) callconv(.c) pkmn.Result {
            if ((pkmn.options.log or pkmn.options.chance or pkmn.options.calc) and opts != null) {
                return state.update(teams, c1, c2, opts.?) catch return @fromBackingInt(ERROR);
            }
            return state.update(teams, c1, c2, &g.NULL) catch unreachable;
        }

        pub fn choices(
            state: *const g.State(g.PRNG),
            player: u8,
            request: u8,
            out: [*]u8,
            n: usize,
        ) callconv(.c) u8 {
            assert(player < @typeInfo(pkmn.Player).@"enum".field_names.len);
            assert(request < @typeInfo(pkmn.Choice.Type).@"enum".field_names.len);

            assert(!pkmn.options.showdown or n > 0);
            return state.choices(
                @fromBackingInt(@intCast(player)),
                @fromBackingInt(@intCast(request)),
                @ptrCast(out[0..n]),
            );
        }
    };
}
