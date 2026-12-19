const DEBUG = @import("../common/debug.zig").print;

const calc = @import("calc.zig");
const chance = @import("chance.zig");
const common = @import("../common/data.zig");
const data = @import("data.zig");
const helpers = @import("helpers.zig");
const pkmn = @import("../pkmn.zig");
const protocol = @import("../common/protocol.zig");
const rational = @import("../common/rational.zig");
const rng = @import("../common/rng.zig");
const std = @import("std");
const util = @import("../common/util.zig");

const assert = std.debug.assert;
const Battle = helpers.Battle;
const Calc = calc.Calc;
const Chance = chance.Chance;
const Choice = common.Choice;
const desyncs = pkmn.options.desyncs;
const Durations = chance.Durations;
const EXP = helpers.EXP;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualSlices = std.testing.expectEqualSlices;
const FixedLog = protocol.FixedLog;
const ID = common.ID;
const log = pkmn.options.log;
const Log = protocol.Log;
const mod = pkmn.options.mod;
const Move = data.Move;
const move = helpers.move;
const NULL = data.NULL;
const Player = common.Player;
const Pokemon = helpers.Pokemon;
const PP = data.PP;
const print = std.debug.print;
const Rational = rational.Rational;
const Result = common.Result;
const showdown = pkmn.options.showdown;
const Species = data.Species;
const Status = data.Status;
const swtch = helpers.swtch;
const Types = data.Types;
const Writer = protocol.Writer;

const CHOICES_SIZE = data.CHOICES_SIZE;

const U = if (showdown) u32 else u8;
const MIN: U = 0;
const MAX: U = std.math.maxInt(U);

const NOP = MIN;
const HIT = MIN;
const CRIT = MIN;
const MIN_DMG = if (showdown) MIN else 179;
const MAX_DMG = MAX;
const TIE_1 = if (showdown) MIN else 128;
const TIE_2 = if (showdown) MAX else 127;

comptime {
    assert(showdown or std.math.rotr(u8, MIN_DMG, 1) == 217);
    assert(showdown or std.math.rotr(u8, MAX_DMG, 1) == 255);
}

fn ranged(comptime n: u8, comptime d: u9) U {
    return if (showdown) @as(U, n) * (@as(u64, 0x100000000) / @as(U, d)) else n;
}

const P1 = Player.P1;
const P2 = Player.P2;

var choices: [CHOICES_SIZE]Choice = undefined;
const forced = move(@intFromBool(showdown));

// General

test "start (first fainted)" {
    if (showdown) return error.SkipZigTest;

    var t = Test(.{}).init(
        &.{
            .{ .species = .Pikachu, .hp = 0, .moves = &.{.ThunderShock} },
            .{ .species = .Bulbasaur, .moves = &.{.Tackle} },
        },
        &.{
            .{ .species = .Charmander, .hp = 0, .moves = &.{.Scratch} },
            .{ .species = .Squirtle, .moves = &.{.Tackle} },
        },
    );
    defer t.deinit();

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    try t.log.expected.turn(.{1});

    try expectEqual(Result.Default, try t.battle.actual.update(.{}, .{}, &t.options));
    try t.verify();
}

test "start (all fainted)" {
    if (showdown) return error.SkipZigTest;
    // Win
    {
        var t = Test(.{}).init(
            &.{.{ .species = .Bulbasaur, .moves = &.{.Tackle} }},
            &.{.{ .species = .Charmander, .hp = 0, .moves = &.{.Scratch} }},
        );
        defer t.deinit();

        try expectEqual(Result.Win, try t.battle.actual.update(.{}, .{}, &t.options));
        try t.verify();
    }
    // Lose
    {
        var t = Test(.{}).init(
            &.{.{ .species = .Bulbasaur, .hp = 0, .moves = &.{.Tackle} }},
            &.{.{ .species = .Charmander, .moves = &.{.Scratch} }},
        );
        defer t.deinit();

        try expectEqual(Result.Lose, try t.battle.actual.update(.{}, .{}, &t.options));
        try t.verify();
    }
    // Tie
    {
        var t = Test(.{}).init(
            &.{.{ .species = .Bulbasaur, .hp = 0, .moves = &.{.Tackle} }},
            &.{.{ .species = .Charmander, .hp = 0, .moves = &.{.Scratch} }},
        );
        defer t.deinit();

        try expectEqual(Result.Tie, try t.battle.actual.update(.{}, .{}, &t.options));
        try t.verify();
    }
}

test "switching (order)" {
    var battle = Battle.init(
        0x12345678,
        &@as([6]Pokemon, @splat(.{ .species = .Abra, .moves = &.{.Teleport} })),
        &@as([6]Pokemon, @splat(.{ .species = .Gastly, .moves = &.{.Lick} })),
    );
    battle.state.turn = 1;
    const p1 = battle.side(.P1);
    const p2 = battle.side(.P2);

    try expectEqual(Result.Default, try battle.update(swtch(3), swtch(2), &NULL));
    try expectOrder(p1, &.{ 3, 2, 1, 4, 5, 6 }, p2, &.{ 2, 1, 3, 4, 5, 6 });
    try expectEqual(Result.Default, try battle.update(swtch(5), swtch(5), &NULL));
    try expectOrder(p1, &.{ 5, 2, 1, 4, 3, 6 }, p2, &.{ 5, 1, 3, 4, 2, 6 });
    try expectEqual(Result.Default, try battle.update(swtch(6), swtch(3), &NULL));
    try expectOrder(p1, &.{ 6, 2, 1, 4, 3, 5 }, p2, &.{ 3, 1, 5, 4, 2, 6 });
    try expectEqual(Result.Default, try battle.update(swtch(3), swtch(3), &NULL));
    try expectOrder(p1, &.{ 1, 2, 6, 4, 3, 5 }, p2, &.{ 5, 1, 3, 4, 2, 6 });
    try expectEqual(Result.Default, try battle.update(swtch(2), swtch(4), &NULL));
    try expectOrder(p1, &.{ 2, 1, 6, 4, 3, 5 }, p2, &.{ 4, 1, 3, 5, 2, 6 });

    var expected_buf: [22]u8 = undefined;
    var actual_buf: [22]u8 = undefined;

    var expected_writer: Writer = .{ .buffer = &expected_buf };
    var actual_writer: Writer = .{ .buffer = &actual_buf };

    const expected: FixedLog = .{ .writer = &expected_writer };
    const actual: FixedLog = .{ .writer = &actual_writer };

    try expected.switched(.{ P1.ident(3), &p1.pokemon[2], &battle.team(.P1).sets[2] });
    try expected.switched(.{ P2.ident(2), &p2.pokemon[1], &battle.team(.P2).sets[1] });
    try expected.turn(.{7});

    var options = pkmn.battle.options(actual, chance.NULL, calc.NULL);
    try expectEqual(Result.Default, try battle.update(swtch(5), swtch(5), &options));
    try expectOrder(p1, &.{ 3, 1, 6, 4, 2, 5 }, p2, &.{ 2, 1, 3, 5, 4, 6 });
    try expectLog(&expected_buf, &actual_buf);
}

fn expectOrder(p1: anytype, o1: []const u8, p2: anytype, o2: []const u8) !void {
    try expectEqualSlices(u8, o1, &p1.order);
    try expectEqualSlices(u8, o2, &p2.order);
}

test "switching (reset)" {
    var t = Test(.{}).init(
        &.{.{ .species = .Abra, .moves = &.{.Splash} }},
        &.{
            .{ .species = .Charmander, .moves = &.{.Scratch} },
            .{ .species = .Squirtle, .moves = &.{.Tackle} },
        },
    );
    defer t.deinit();
    try t.start();

    var p1 = &t.actual.p1.active;
    p1.volatiles.Reflect = true;

    t.actual.p2.last_used_move = .Scratch;
    var p2 = &t.actual.p2.active;
    p2.boosts.set(.atk, 1);
    p2.volatiles.LightScreen = true;
    t.actual.p2.get(1).status = Status.init(.PAR);

    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), swtch(2)));
    try expect(p1.volatiles.Reflect);

    try expectEqual(data.Volatiles{}, p2.volatiles);
    try expectEqual(data.Boosts{}, p2.boosts);
    try expectEqual(0, t.actual.p2.get(1).status);
    try expectEqual(Status.init(.PAR), t.actual.p2.get(2).status);

    try expectEqual(Move.Splash, t.actual.p1.last_used_move);
    try expectEqual(Move.None, t.actual.p2.last_used_move);

    try t.verify();
}

test "switching (brn/par)" {
    var t = Test(.{}).init(
        &.{
            .{ .species = .Pikachu, .moves = &.{.ThunderShock} },
            .{ .species = .Bulbasaur, .status = Status.init(.BRN), .moves = &.{.Tackle} },
        },
        &.{
            .{ .species = .Charmander, .moves = &.{.Scratch} },
            .{ .species = .Squirtle, .status = Status.init(.PAR), .moves = &.{.Tackle} },
        },
    );
    defer t.deinit();

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    if (showdown) {
        t.expected.p1.get(2).hp -= 18;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .Burn });
    }
    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    if (!showdown) {
        t.expected.p1.get(2).hp -= 18;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .Burn });
    }
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(swtch(2), swtch(2)));

    try expectEqual(98, t.actual.p1.active.stats.atk);
    try expectEqual(196, t.battle.actual.team(.P1).stored(t.actual.p1).stats.atk);
    try expectEqual(46, t.actual.p2.active.stats.spe);
    try expectEqual(184, t.battle.actual.team(.P2).stored(t.actual.p2).stats.spe);

    try t.verify();
}

test "turn order (priority)" {
    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG,
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG,
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG,
            HIT, ~CRIT, MIN_DMG, HIT,
        } else .{
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
            ~CRIT, MIN_DMG, HIT, ~CRIT, HIT,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Raticate, .moves = &.{ .Tackle, .QuickAttack, .Counter } }},
        &.{.{ .species = .Chansey, .moves = &.{ .Tackle, .QuickAttack, .Counter } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Tackle, P2.ident(1) });
    t.expected.p2.get(1).hp -= 91;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Tackle, P1.ident(1) });
    t.expected.p1.get(1).hp -= 20;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{2});

    // Raticate > Chansey
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    // (242/256) ** 2 * (208/256) * (231/256) * (1/39) ** 2
    try t.expectProbability(1127357, 2617245696);

    try t.log.expected.move(.{ P2.ident(1), Move.QuickAttack, P1.ident(1) });
    t.expected.p1.get(1).hp -= 22;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Tackle, P2.ident(1) });
    t.expected.p2.get(1).hp -= 91;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{3});

    // Chansey > Raticate
    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    // (255/256) * (242/256) * (208/256) * (231/256) * (1/39) ** 2
    try t.expectProbability(791945, 1744830464);

    try t.log.expected.move(.{ P1.ident(1), Move.QuickAttack, P2.ident(1) });
    t.expected.p2.get(1).hp -= 104;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.QuickAttack, P1.ident(1) });
    t.expected.p1.get(1).hp -= 22;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{4});

    // Raticate > Chansey
    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    // (255/256) ** 2 * (208/256) * (231/256) * (1/39) ** 2
    try t.expectProbability(1668975, 3489660928);

    try t.log.expected.move(.{ P2.ident(1), Move.Tackle, P1.ident(1) });
    t.expected.p1.get(1).hp -= 20;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Counter, P2.ident(1) });
    t.expected.p2.get(1).hp -= 40;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{5});

    // Chansey > Raticate
    try expectEqual(Result.Default, try t.update(move(3), move(1)));
    // (242/256) * (255/256) * (231/256) * (1/39)
    try t.expectProbability(2375835, 109051904);
    try t.verify();
}

test "turn order (basic speed tie)" {
    // Start
    {
        var t = Test(.{}).init(
            &.{.{ .species = .Tauros, .moves = &.{.HyperBeam} }},
            &.{.{ .species = .Tauros, .moves = &.{.HyperBeam} }},
        );
        defer t.deinit();

        try t.log.expected.switched(.{ P1.ident(1), t.actual.p1.get(1), t.set(.P1, 1) });
        try t.log.expected.switched(.{ P2.ident(1), t.actual.p2.get(1), t.set(.P2, 1) });
        try t.log.expected.turn(.{1});

        try expectEqual(Result.Default, try t.battle.actual.update(.{}, .{}, &t.options));
        try t.expectProbability(1, 1);

        try t.verify();
    }
    // Move vs. Move
    {
        var t = Test(if (showdown)
            .{ TIE_1, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MAX_DMG }
        else
            .{ TIE_1, ~CRIT, MIN_DMG, HIT, ~CRIT, MAX_DMG, HIT }).init(
            &.{.{ .species = .Tauros, .moves = &.{.HyperBeam} }},
            &.{.{ .species = .Tauros, .moves = &.{.HyperBeam} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.HyperBeam, P2.ident(1) });
        t.expected.p2.get(1).hp -= 166;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.mustrecharge(.{P1.ident(1)});
        try t.log.expected.move(.{ P2.ident(1), Move.HyperBeam, P1.ident(1) });
        t.expected.p1.get(1).hp -= 196;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.mustrecharge(.{P2.ident(1)});
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        // 1/2 * (229/256) ** 2 * (201/256) ** 2 * (1/39) ** 2
        try t.expectProbability(235407649, 1451698946048);

        try t.verify();
    }
    // Faint vs. Pass
    {
        var t = Test(if (showdown)
            .{ TIE_1, HIT, ~CRIT, MIN_DMG, HIT, CRIT, MAX_DMG }
        else
            .{ TIE_1, ~CRIT, MIN_DMG, HIT, CRIT, MAX_DMG, HIT }).init(
            &.{
                .{ .species = .Tauros, .moves = &.{.HyperBeam} },
                .{ .species = .Tauros, .moves = &.{.HyperBeam} },
            },
            &.{.{ .species = .Tauros, .moves = &.{.HyperBeam} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.HyperBeam, P2.ident(1) });
        t.expected.p2.get(1).hp -= 166;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.mustrecharge(.{P1.ident(1)});
        try t.log.expected.move(.{ P2.ident(1), Move.HyperBeam, P1.ident(1) });
        try t.log.expected.crit(.{P1.ident(1)});
        t.expected.p1.get(1).hp = 0;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.faint(.{ P1.ident(1), true });

        try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try t.update(move(1), move(1)));
        // 1/2 * (229/256) ** 2 * (201/256) * (55/256) * (1/39) ** 2
        try t.expectProbability(193245085, 4355096838144);

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(swtch(2), .{}));
        try t.expectProbability(1, 1);

        try t.verify();
    }
    // Switch vs. Switch
    {
        var t = Test(.{TIE_2}).init(
            &.{
                .{ .species = .Zapdos, .moves = &.{.DrillPeck} },
                .{ .species = .Dodrio, .moves = &.{.FuryAttack} },
            },
            &.{
                .{ .species = .Raichu, .moves = &.{.Thunderbolt} },
                .{ .species = .Mew, .moves = &.{.Psychic} },
            },
        );
        defer t.deinit();

        if (showdown) {
            try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
            try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        } else {
            try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
            try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        }
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(swtch(2), swtch(2)));
        try t.expectProbability(1, 2);

        try t.verify();
    }
    // Move vs. Switch
    {
        var t = Test(if (showdown) .{ HIT, ~CRIT, MIN_DMG } else .{ ~CRIT, MIN_DMG, HIT }).init(
            &.{
                .{ .species = .Tauros, .moves = &.{.HyperBeam} },
                .{ .species = .Starmie, .moves = &.{.Surf} },
            },
            &.{
                .{ .species = .Tauros, .moves = &.{.HyperBeam} },
                .{ .species = .Alakazam, .moves = &.{.Psychic} },
            },
        );
        defer t.deinit();

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.move(.{ P1.ident(1), Move.HyperBeam, P2.ident(2) });
        t.expected.p2.get(2).hp -= 255;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
        try t.log.expected.mustrecharge(.{P1.ident(1)});
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), swtch(2)));
        try t.expectProbability(15343, 851968); // (229/256) * (201/256) * (1/39)

        try t.verify();
    }
}

test "turn order (switch residual)" {
    // Slower burned switch-in vs faster sleeping foe waking up
    {
        var t = Test(.{}).init(
            &.{
                .{ .species = .Pikachu, .moves = &.{.Splash} },
                .{
                    .species = .Snorlax,
                    .hp = 1,
                    .status = Status.init(.BRN),
                    .moves = &.{.Splash},
                },
            },
            &.{.{ .species = .Jolteon, .status = Status.slp(1), .moves = &.{.Splash} }},
        );
        defer t.deinit();

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        if (!showdown) {
            try t.log.expected.curestatus(.{ P2.ident(1), t.expected.p2.get(1).status, .Message });
            t.expected.p2.get(1).status = 0;
        }
        t.expected.p1.get(2).hp = 0;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .Burn });
        try t.log.expected.faint(.{ P1.ident(2), true });

        try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try t.update(swtch(2), forced));
        try expectEqual(if (showdown) Status.slp(1) else 0, t.actual.p2.get(1).status);
        try t.expectProbability(1, if (showdown) 1 else 7);

        try t.verify();
    }
    // Faster Haze cures slower poisoned switch-in before residual damage on cartridge
    {
        var t = Test(.{}).init(
            &.{
                .{ .species = .Pikachu, .moves = &.{.Splash} },
                .{ .species = .Snorlax, .status = Status.init(.PSN), .moves = &.{.Splash} },
            },
            &.{.{ .species = .Zubat, .moves = &.{.Haze} }},
        );
        defer t.deinit();

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        if (showdown) {
            t.expected.p1.get(2).hp -= 32;
            try t.log.expected.damage(.{
                P1.ident(2),
                t.expected.p1.get(2),
                t.set(.P1, 2),
                .Poison,
            });
        }
        try t.log.expected.move(.{ P2.ident(1), Move.Haze, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Haze });
        try t.log.expected.clearallboost(.{});
        try t.log.expected.curestatus(.{ P1.ident(2), t.expected.p1.get(2).status, .Silent });
        t.expected.p1.get(2).status = 0;
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(swtch(2), move(1)));
        try t.verify();
    }
    // Stale Quick Attack priority orders slower switch-in residual before faster foe on cartridge;
    // Pokémon Showdown always applies switch-in residual immediately on switch-in
    {
        var t = Test(if (showdown) .{ HIT, ~CRIT, MIN_DMG } else .{ ~CRIT, MIN_DMG, HIT }).init(
            &.{
                .{ .species = .Pikachu, .moves = &.{.QuickAttack} },
                .{
                    .species = .Snorlax,
                    .hp = 1,
                    .status = Status.init(.BRN),
                    .moves = &.{.Splash},
                },
            },
            &.{.{ .species = .Electrode, .moves = &.{.Splash} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.QuickAttack, P2.ident(1) });
        t.expected.p2.get(1).hp -= 26;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));

        // P1's stale last_selected_move is Quick Attack, so Snorlax takes burn before Electrode
        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        t.expected.p1.get(2).hp = 0;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .Burn });
        try t.log.expected.faint(.{ P1.ident(2), true });

        try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try t.update(swtch(2), move(1)));
        try t.expectProbability(1, 1);
        try t.verify();
    }
    // Double switch into equal-speed 1-HP burned mons breaks tie for residual faint order on
    // cartridge; Pokémon Showdown orders switches by outgoing speed and applies burn immediately
    {
        var t = Test(if (showdown) .{} else .{TIE_2}).init(
            &.{
                .{ .species = .Pikachu, .moves = &.{.Splash} },
                .{
                    .species = .Snorlax,
                    .hp = 1,
                    .status = Status.init(.BRN),
                    .moves = &.{.Splash},
                },
            },
            &.{
                .{ .species = .Charmander, .moves = &.{.Splash} },
                .{
                    .species = .Snorlax,
                    .hp = 1,
                    .status = Status.init(.BRN),
                    .moves = &.{.Splash},
                },
            },
        );
        defer t.deinit();

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        if (showdown) {
            t.expected.p1.get(2).hp = 0;
            try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .Burn });
            try t.log.expected.faint(.{ P1.ident(2), true });
        } else {
            try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
            t.expected.p2.get(2).hp = 0;
            try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .Burn });
            try t.log.expected.faint(.{ P2.ident(2), true });
        }

        const expected: Result = if (showdown)
            .{ .p1 = .Switch, .p2 = .Pass }
        else
            .{ .p1 = .Pass, .p2 = .Switch };
        try expectEqual(expected, try t.update(swtch(2), swtch(2)));
        try expectEqual(if (showdown) 0 else 1, t.actual.p1.get(1).hp);
        try t.expectProbability(1, if (showdown) 1 else 2);
        try t.verify();
    }
}

test "turn order (priority desync)" {
    // Slower sleeping switch-in with Quick Attack in slot 1 reverses turn order between GBs
    {
        var t = Test(.{}).init(
            &.{
                .{ .species = .Snorlax, .moves = &.{.Splash} },
                .{
                    .species = .Rhyhorn,
                    .status = Status.slp(2),
                    .moves = &.{ .QuickAttack, .Splash },
                },
            },
            &.{.{ .species = .Electrode, .moves = &.{.Splash} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
        try t.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t.update(move(1), move(1)));

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{3});
        try expectEqual(Result.Default, try t.update(swtch(2), move(1)));

        // GB1 has Splash vs Splash (Electrode faster); GB2 loads slot 1 Quick Attack (P1 first)
        if (!desyncs) {
            try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
            try t.log.expected.activate(.{ P2.ident(1), .Splash });
            try t.log.expected.cant(.{ P1.ident(2), .Sleep });
            t.expected.p1.get(2).status -= 1;
            try t.log.expected.turn(.{4});
        }
        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(forced, move(1)));
        try t.verify();
    }
    // Faster sleeping mon agrees on turn order, then switching into a speed tie desyncs on RNG
    {
        var t = Test(if (!showdown and !desyncs) .{TIE_1} else .{}).init(
            &.{
                .{ .species = .Snorlax, .moves = &.{.Splash} },
                .{
                    .species = .Electrode,
                    .status = Status.slp(3),
                    .moves = &.{ .QuickAttack, .Splash },
                },
                .{ .species = .Starmie, .moves = &.{.Splash} },
            },
            &.{.{ .species = .Starmie, .moves = &.{.Splash} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
        try t.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t.update(move(1), move(1)));

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{3});
        try expectEqual(Result.Default, try t.update(swtch(2), move(1)));

        // Electrode outspeeds Starmie, so both GBs order P1 first without rolling BattleRandom
        try t.log.expected.cant(.{ P1.ident(2), .Sleep });
        t.expected.p1.get(2).status -= 1;
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{4});
        try expectEqual(Result.Default, try t.update(forced, move(1)));
        if (desyncs) try expect(t.battle.actual.lastMove(.P1).quick_attack);

        // Switching to equal-speed Starmie keeps GB1=Splash (rolls speed tie) vs GB2=QuickAttack
        try t.log.expected.switched(.{ P1.ident(3), t.expected.p1.get(3), t.set(.P1, 3) });
        if (!desyncs) {
            try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
            try t.log.expected.activate(.{ P2.ident(1), .Splash });
            try t.log.expected.turn(.{5});
        }
        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(swtch(3), move(1)));
        try t.verify();
    }
}

test "turn order (complex speed tie)" {
    {
        const fly = comptime metronome(.Fly);
        const dig = comptime metronome(.Dig);
        const swift = comptime metronome(.Swift);
        const petal_dance = comptime metronome(.PetalDance);
        const THRASH_3 = if (showdown) comptime ranged(1, 4 - 2) - 1 else MIN;

        // zig fmt: off
        var t = Test(
            if (showdown) .{
                TIE_2, fly, dig, TIE_1, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG,
                swift, ~CRIT, MIN_DMG, petal_dance, THRASH_3, HIT, ~CRIT, MIN_DMG,
            } else .{
                TIE_2, ~CRIT, fly, ~CRIT, dig,
                TIE_1, ~CRIT, MIN_DMG, ~CRIT, MIN_DMG, HIT,
                ~CRIT, MIN_DMG, HIT, ~CRIT, swift, ~CRIT, MIN_DMG,
                TIE_1, petal_dance, THRASH_3, ~CRIT, MIN_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Clefable, .moves = &.{ .Metronome, .QuickAttack } }},
            &.{
                .{ .species = .Clefable, .moves = &.{.Metronome} },
                .{ .species = .Farfetchd, .moves = &.{.Metronome} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Metronome, P2.ident(1) });
        try t.log.expected.move(.{ P2.ident(1), Move.Fly, ID{}, Move.Metronome });
        try t.log.expected.laststill(.{});
        try t.log.expected.prepare(.{ P2.ident(1), Move.Fly });
        try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.Dig, ID{}, Move.Metronome });
        try t.log.expected.laststill(.{});
        try t.log.expected.prepare(.{ P1.ident(1), Move.Dig });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 53138); // (1/2) * (1/163) * (1/163)

        try t.log.expected.move(.{ P1.ident(1), Move.Dig, P2.ident(1), Move.Dig });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P1.ident(1)});
        try t.log.expected.move(.{ P2.ident(1), Move.Fly, P1.ident(1), Move.Fly });
        t.expected.p1.get(1).hp -= 50;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(forced, forced));
        try t.expectProbability(13673, 1277952); // (1/2) * (226/256) * (242/256) * (1/39)

        try t.log.expected.move(.{ P1.ident(1), Move.QuickAttack, P2.ident(1) });
        t.expected.p2.get(1).hp -= 43;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Metronome, P2.ident(1) });
        try t.log.expected.move(.{ P2.ident(1), Move.Swift, P1.ident(1), Move.Metronome });
        t.expected.p1.get(1).hp -= 64;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(move(2), move(1)));
        // (1/163) * (255/256) * (226/256) ** 2 * (1/39) ** 2
        try t.expectProbability(1085365, 346621476864);

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.PetalDance, P2.ident(2), Move.Metronome });
        try t.log.expected.resisted(.{P2.ident(2)});
        t.expected.p2.get(2).hp -= 32;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
        try t.log.expected.turn(.{5});

        try expectEqual(Result.Default, try t.update(move(1), swtch(2)));
        // (1/2 on cartridge) * (1/163) * (255/256) * (226/256) * (1/39)
        try t.expectProbability(9605, if (showdown) 69435392 else 138870784);

        try t.verify();
    }
    // beforeTurnMove
    {
        var t = Test(if (showdown) .{ TIE_1, HIT, HIT } else .{ TIE_1, ~CRIT, ~CRIT }).init(
            &.{.{ .species = .Chansey, .moves = &.{.Counter} }},
            &.{.{ .species = .Chansey, .moves = &.{.Counter} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Counter, P2.ident(1) });
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
        try t.log.expected.fail(.{ P2.ident(1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        // (1/2) * (255/256) * (255/256)
        try if (showdown) t.expectProbability(65025, 131072) else t.expectProbability(1, 2);

        try t.verify();
    }
}

test "turn order (switch vs. move)" {
    var t = Test(if (showdown)
        .{ HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG }
    else
        .{ ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT }).init(
        &.{
            .{ .species = .Raticate, .moves = &.{.QuickAttack} },
            .{ .species = .Rattata, .moves = &.{.QuickAttack} },
        },
        &.{
            .{ .species = .Ninetales, .moves = &.{.QuickAttack} },
            .{ .species = .Vulpix, .moves = &.{.QuickAttack} },
        },
    );
    defer t.deinit();

    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    try t.log.expected.move(.{ P1.ident(1), Move.QuickAttack, P2.ident(2) });
    t.expected.p2.get(2).hp -= 64;
    try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
    try t.log.expected.turn(.{2});

    // Switch > Quick Attack
    try expectEqual(Result.Default, try t.update(move(1), swtch(2)));
    try t.expectProbability(85, 4096); // (255/256) * (208/256) * (1/39)

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.move(.{ P2.ident(2), Move.QuickAttack, P1.ident(2) });
    t.expected.p1.get(2).hp -= 32;
    try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
    try t.log.expected.turn(.{3});

    // Switch > Quick Attack
    try expectEqual(Result.Default, try t.update(swtch(2), move(1)));
    try t.expectProbability(595, 26624); // (255/256) * (224/256) * (1/39)
    try t.verify();
}

test "PP deduction" {
    var t = Test(.{}).init(
        &.{.{ .species = .Alakazam, .moves = &.{.Teleport} }},
        &.{.{ .species = .Abra, .moves = &.{.Teleport} }},
    );
    defer t.deinit();
    try t.start();

    try expectEqual(PP.init(32, 3), t.actual.p1.active.move(1).pp);
    try expectEqual(PP.init(32, 3), t.actual.p1.stored().pp[0]);
    try expectEqual(PP.init(32, 3), t.actual.p2.active.move(1).pp);
    try expectEqual(PP.init(32, 3), t.actual.p2.stored().pp[0]);

    try expectEqual(Result.Default, try t.battle.actual.update(move(1), move(1), &NULL));

    try expectEqual(PP.init(31, 3), t.actual.p1.active.move(1).pp);
    try expectEqual(PP.init(31, 3), t.actual.p1.stored().pp[0]);
    try expectEqual(PP.init(31, 3), t.actual.p2.active.move(1).pp);
    try expectEqual(PP.init(31, 3), t.actual.p2.stored().pp[0]);

    try expectEqual(Result.Default, try t.battle.actual.update(move(1), move(1), &NULL));

    try expectEqual(PP.init(30, 3), t.actual.p1.active.move(1).pp);
    try expectEqual(PP.init(30, 3), t.actual.p1.stored().pp[0]);
    try expectEqual(PP.init(30, 3), t.actual.p2.active.move(1).pp);
    try expectEqual(PP.init(30, 3), t.actual.p2.stored().pp[0]);
}

test "accuracy (normal)" {
    const hit =
        comptime ranged(85 * 255 / 100 + @as(u8, @intFromBool(!pkmn.options.miss)), 256) - 1;
    const miss = hit + 1;

    var t = Test(if (showdown)
        .{ hit, CRIT, MAX_DMG, miss }
    else
        .{ CRIT, MAX_DMG, hit, ~CRIT, MIN_DMG, miss }).init(
        &.{.{ .species = .Hitmonchan, .moves = &.{.MegaPunch} }},
        &.{.{ .species = .Machamp, .moves = &.{.MegaPunch} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.MegaPunch, P2.ident(1) });
    try t.log.expected.crit(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 159;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.MegaPunch, P1.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P2.ident(1)});
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(855, 1703936); // (216/256) * (40/256) * (38/256) * (1/39)
    try t.verify();
}

test "damage calc" {
    const NO_BRN = MAX;

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, HIT, CRIT, MAX_DMG, NO_BRN, HIT, ~CRIT, MIN_DMG
        } else .{
            ~CRIT, MIN_DMG, HIT, CRIT, MAX_DMG, HIT, NO_BRN, ~CRIT, HIT, ~CRIT, MIN_DMG, HIT
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Starmie, .moves = &.{ .WaterGun, .Thunderbolt } }},
        &.{.{ .species = .Golem, .moves = &.{ .FireBlast, .Strength } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.WaterGun, P2.ident(1) });
    try t.log.expected.supereffective(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 248;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.FireBlast, P1.ident(1) });
    try t.log.expected.crit(.{P1.ident(1)});
    try t.log.expected.resisted(.{P1.ident(1)});
    t.expected.p1.get(1).hp -= 70;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{2});

    // STAB super effective non-critical min damage vs. non-STAB resisted critical max damage
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    // (255/256) * (216/256) * (199/256) * (22/256) * (1/39) ** 2 * (179/256)
    try t.expectProbability(299750715, 11613591568384);

    try t.log.expected.move(.{ P1.ident(1), Move.Thunderbolt, P2.ident(1) });
    try t.log.expected.immune(.{ P2.ident(1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Strength, P1.ident(1) });
    t.expected.p1.get(1).hp -= 68;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{3});

    // immune vs. normal
    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    try t.expectProbability(765, 32768); // (255/256) * (234/256) * (1/39)
    try t.verify();
}

test "type precedence" {
    const NO_PROC = MAX;
    var t = Test((if (showdown)
        .{ HIT, HIT, ~CRIT, MAX_DMG, NO_PROC }
    else
        .{ HIT, ~CRIT, MAX_DMG, HIT })).init(
        &.{.{ .species = .Sandshrew, .moves = &.{.PoisonSting} }},
        &.{.{ .species = .Weedle, .moves = &.{.StringShot} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.StringShot, P1.ident(1) });
    try t.log.expected.boost(.{ P1.ident(1), .Speed, -1 });
    try t.log.expected.move(.{ P1.ident(1), Move.PoisonSting, P2.ident(1) });
    t.expected.p2.get(1).hp -= if (showdown) 21 else 20;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(606815, 27262976); // (242/256) * (255/256) * (236/256) * (1/39)
    try t.verify();
}

test "fainting (single)" {
    const BRN = Status.init(.BRN);
    // Switch
    {
        var t = Test(if (showdown)
            .{ HIT, HIT, ~CRIT, MAX_DMG }
        else
            .{ HIT, ~CRIT, MAX_DMG, HIT }).init(
            &.{.{ .species = .Venusaur, .moves = &.{.LeechSeed} }},
            &.{
                .{ .species = .Slowpoke, .hp = 1, .moves = &.{.WaterGun} },
                .{ .species = .Dratini, .moves = &.{.DragonRage} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.LeechSeed, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .LeechSeed });
        try t.log.expected.move(.{ P2.ident(1), Move.WaterGun, P1.ident(1) });
        try t.log.expected.resisted(.{P1.ident(1)});
        t.expected.p1.get(1).hp -= 15;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        t.expected.p2.get(1).hp = 0;
        try t.log.expected.damage(.{
            P2.ident(1),
            t.expected.p2.get(1),
            t.set(.P2, 1),
            .LeechSeed,
        });
        t.expected.p1.get(1).hp += 15;
        try t.log.expected.heal(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Silent });
        try t.log.expected.faint(.{ P2.ident(1), true });

        try expectEqual(Result{ .p1 = .Pass, .p2 = .Switch }, try t.update(move(1), move(1)));
        try t.expectProbability(4846785, 218103808); // (229/256) * (255/256) * (249/256) * (1/39)

        var n = t.battle.actual.choices(.P1, .Pass, &choices);
        try expectEqualSlices(Choice, &[_]Choice{.{}}, choices[0..n]);
        n = t.battle.actual.choices(.P2, .Switch, &choices);
        try expectEqualSlices(Choice, &[_]Choice{swtch(2)}, choices[0..n]);

        try t.verify();
    }
    // Win
    {
        var t = Test(.{HIT}).init(
            &.{.{ .species = .Dratini, .hp = 1, .status = BRN, .moves = &.{.DragonRage} }},
            &.{.{ .species = .Slowpoke, .hp = 1, .moves = &.{.WaterGun} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.DragonRage, P2.ident(1) });
        t.expected.p2.get(1).hp = 0;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.faint(.{ P2.ident(1), false });
        try t.log.expected.win(.{.P1});

        try expectEqual(Result.Win, try t.update(move(1), move(1)));
        try t.expectProbability(255, 256);
        try t.verify();
    }
    // Lose
    {
        var t = Test(.{ ~CRIT, MIN_DMG, HIT }).init(
            &.{.{ .species = .Jolteon, .hp = 1, .moves = &.{.Swift} }},
            &.{.{ .species = .Dratini, .status = BRN, .moves = &.{.DragonRage} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Swift, P2.ident(1) });
        t.expected.p2.get(1).hp -= 53;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.DragonRage, P1.ident(1) });
        t.expected.p1.get(1).hp = 0;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.faint(.{ P1.ident(1), false });
        try t.log.expected.win(.{.P2});

        try expectEqual(Result.Lose, try t.update(move(1), move(1)));
        try t.expectProbability(16235, 851968); // (255/256) * (191/256) * (1/39)
        try t.verify();
    }
}

test "fainting (double)" {
    // Switch
    {
        var t = Test(if (showdown) .{ HIT, CRIT, MAX_DMG } else .{ CRIT, MAX_DMG, HIT }).init(
            &.{
                .{ .species = .Weezing, .hp = 1, .moves = &.{.Explosion} },
                .{ .species = .Koffing, .moves = &.{.SelfDestruct} },
            },
            &.{
                .{ .species = .Weedle, .hp = 1, .moves = &.{.PoisonSting} },
                .{ .species = .Caterpie, .moves = &.{.StringShot} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Explosion, P2.ident(1) });
        t.expected.p1.get(1).hp = 0;
        try t.log.expected.crit(.{P2.ident(1)});
        t.expected.p2.get(1).hp = 0;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.faint(.{ P2.ident(1), false });
        try t.log.expected.faint(.{ P1.ident(1), true });

        try expectEqual(Result{ .p1 = .Switch, .p2 = .Switch }, try t.update(move(1), move(1)));
        try t.expectProbability(1275, 425984); // (255/256) * (30/256) * (1/39)

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(swtch(2), swtch(2)));
        try t.expectProbability(1, 1);
        try t.verify();
    }
    // Switch (boosted)
    {
        var t = Test(if (showdown)
            .{ HIT, ~CRIT, MAX_DMG }
        else
            .{ ~CRIT, MAX_DMG, HIT }).init(
            &.{
                .{ .species = .Farfetchd, .moves = &.{ .Agility, .Splash } },
                .{ .species = .Cubone, .moves = &.{.BoneClub} },
            },
            &.{
                .{ .species = .Charmeleon, .moves = &.{ .Splash, .Explosion } },
                .{ .species = .Pikachu, .moves = &.{.Surf} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.Agility, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Speed, 2 });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 1);
        try expectEqual(2, t.actual.p1.active.boosts.spe());

        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
        try t.log.expected.move(.{ P2.ident(1), Move.Explosion, P1.ident(1) });
        t.expected.p2.get(1).hp = 0;
        t.expected.p1.get(1).hp = 0;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.faint(.{ P1.ident(1), false });
        try t.log.expected.faint(.{ P2.ident(1), true });

        try expectEqual(Result{ .p1 = .Switch, .p2 = .Switch }, try t.update(move(2), move(2)));
        try t.expectProbability(2295, 106496); // (255/256) * (216/256) * (1/39)

        if (showdown) {
            try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
            try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        } else {
            try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
            try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        }
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(swtch(2), swtch(2)));
        try t.expectProbability(1, 1);
        try t.verify();
    }
    // Switch (paralyzed)
    {
        const PAR_CAN = MAX;
        var t = Test(if (showdown)
            .{ HIT, PAR_CAN, HIT, ~CRIT, MAX_DMG }
        else
            .{ HIT, PAR_CAN, ~CRIT, MAX_DMG, HIT }).init(
            &.{
                .{ .species = .Farfetchd, .moves = &.{ .ThunderWave, .Splash } },
                .{ .species = .Cubone, .moves = &.{.BoneClub} },
            },
            &.{
                .{ .species = .Charmeleon, .moves = &.{ .Splash, .Explosion } },
                .{ .species = .Pikachu, .moves = &.{.Surf} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.ThunderWave, P2.ident(1) });
        t.expected.p2.get(1).status = Status.init(.PAR);
        try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(255, 256);
        try expectEqual(t.expected.p2.get(1).status, t.actual.p2.get(1).status);

        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
        try t.log.expected.move(.{ P2.ident(1), Move.Explosion, P1.ident(1) });
        t.expected.p2.get(1).status = 0;
        t.expected.p2.get(1).hp = 0;
        t.expected.p1.get(1).hp = 0;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.faint(.{ P1.ident(1), false });
        try t.log.expected.faint(.{ P2.ident(1), true });

        try expectEqual(Result{ .p1 = .Switch, .p2 = .Switch }, try t.update(move(2), move(2)));
        try t.expectProbability(442935, 27262976); // (193/256) * (255/256) * (216/256) * (1/39)

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(swtch(2), swtch(2)));
        try t.expectProbability(1, 1);
        try t.verify();
    }
    // Tie
    {
        var t = Test(if (showdown) .{ HIT, CRIT, MAX_DMG } else .{ CRIT, MAX_DMG, HIT }).init(
            &.{.{ .species = .Weezing, .hp = 1, .moves = &.{.Explosion} }},
            &.{.{ .species = .Weedle, .hp = 1, .moves = &.{.PoisonSting} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Explosion, P2.ident(1) });
        t.expected.p1.get(1).hp = 0;
        try t.log.expected.crit(.{P2.ident(1)});
        t.expected.p2.get(1).hp = 0;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.faint(.{ P2.ident(1), false });
        try t.log.expected.faint(.{ P1.ident(1), false });
        try t.log.expected.tie(.{});

        try expectEqual(Result.Tie, try t.update(move(1), move(1)));
        try t.expectProbability(1275, 425984); // (255/256) * (30/256) * (1/39)
        try t.verify();
    }
}

test "end turn (turn limit)" {
    var t = Test(.{}).init(
        &.{
            .{ .species = .Bulbasaur, .hp = 1, .moves = &.{.Tackle} },
            .{ .species = .Charmander, .moves = &.{.Scratch} },
        },
        &.{
            .{ .species = .Squirtle, .hp = 1, .moves = &.{.Tackle} },
            .{ .species = .Pikachu, .moves = &.{.ThunderShock} },
        },
    );
    defer t.deinit();

    const max: u16 = if (mod) 1001 else 65535;
    for (0..(max - 1)) |_| {
        try expectEqual(Result.Default, try t.battle.actual.update(swtch(2), swtch(2), &NULL));
    }
    try expectEqual(max - 1, t.battle.actual.state.turn);

    const size = if (mod) 20 else 18;
    var expected_buf: [size]u8 = undefined;
    var actual_buf: [size]u8 = undefined;

    var expected_writer: Writer = .{ .buffer = &expected_buf };
    var actual_writer: Writer = .{ .buffer = &actual_buf };

    const expected: FixedLog = .{ .writer = &expected_writer };
    const actual: FixedLog = .{ .writer = &actual_writer };

    if (showdown) {
        try expected.switched(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1) });
        try expected.switched(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1) });
    } else {
        try expected.switched(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1) });
        try expected.switched(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1) });
    }
    if (mod) try expected.tie(.{});

    const result = if (mod) Result.Tie else Result.Error;
    var options = pkmn.battle.options(actual, chance.NULL, calc.NULL);
    try expectEqual(result, try t.battle.actual.update(swtch(2), swtch(2), &options));
    try expectEqual(max, t.battle.actual.state.turn);
    try expectLog(&expected_buf, &actual_buf);
}

test "Endless Battle Clause (initial)" {
    if (!mod or !pkmn.options.ebc) return error.SkipZigTest;

    var t = Test(.{}).init(
        &.{.{ .species = .Gengar, .moves = &.{.Tackle} }},
        &.{.{ .species = .Gengar, .moves = &.{.Tackle} }},
    );
    defer t.deinit();

    t.actual.p1.get(1).pp[0] = PP.init(0, 3);
    t.actual.p2.get(1).pp[0] = PP.init(0, 3);

    try t.log.expected.switched(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1) });
    try t.log.expected.switched(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1) });
    try t.log.expected.tie(.{});

    try expectEqual(Result.Tie, try t.battle.actual.update(.{}, .{}, &t.options));
    try t.verify();
}

test "Endless Battle Clause (basic)" {
    if (!mod or !pkmn.options.ebc) return error.SkipZigTest;
    {
        var t = Test(.{}).init(
            &.{.{ .species = .Mew, .moves = &.{.Transform} }},
            &.{.{ .species = .Ditto, .moves = &.{.Transform} }},
        );
        defer t.deinit();

        t.expected.p1.get(1).pp[0] = 0;
        t.expected.p2.get(1).pp[0] = 0;

        t.actual.p1.get(1).pp[0] = 0;
        t.actual.p2.get(1).pp[0] = 0;

        try t.log.expected.switched(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1) });
        try t.log.expected.switched(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1) });
        try t.log.expected.tie(.{});

        try expectEqual(Result.Tie, try t.battle.actual.update(.{}, .{}, &t.options));
        try t.verify();
    }
    {
        var t = Test(.{}).init(
            &.{
                .{ .species = .Mew, .moves = &.{.Transform} },
                .{ .species = .Muk, .moves = &.{.Pound} },
            },
            &.{.{ .species = .Ditto, .moves = &.{.Transform} }},
        );
        defer t.deinit();

        try t.log.expected.switched(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1) });
        try t.log.expected.switched(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1) });
        try t.log.expected.turn(.{1});

        try expectEqual(Result.Default, try t.battle.actual.update(.{}, .{}, &t.options));

        t.expected.p1.get(2).hp = 0;
        t.actual.p1.get(2).hp = 0;

        try t.log.expected.move(.{ P1.ident(1), Move.Transform, P2.ident(1) });
        try t.log.expected.transform(.{ P1.ident(1), P2.ident(1) });
        try t.log.expected.move(.{ P2.ident(1), Move.Transform, P1.ident(1) });
        try t.log.expected.transform(.{ P2.ident(1), P1.ident(1) });
        try t.log.expected.tie(.{});

        try expectEqual(Result.Tie, try t.update(move(1), move(1)));
        try t.verify();
    }
}

test "choices" {
    var random = rng.PSRNG.init(0x2718281);
    var battle = Battle.random(&random, .{});
    try expectEqual(Result.Default, try battle.update(.{}, .{}, &NULL));

    var n = battle.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{
        swtch(2), swtch(3), swtch(4), swtch(5), swtch(6),
        move(1),  move(2),  move(3),  move(4),
    }, choices[0..n]);

    n = battle.choices(.P1, .Switch, &choices);
    try expectEqualSlices(Choice, &[_]Choice{
        swtch(2), swtch(3), swtch(4), swtch(5), swtch(6),
    }, choices[0..n]);

    n = battle.choices(.P1, .Pass, &choices);
    try expectEqualSlices(Choice, &[_]Choice{.{}}, choices[0..n]);
}

// Moves

// Move.{KarateChop,RazorLeaf,Crabhammer,Slash}
test "HighCritical effect" {
    // Has a higher chance for a critical hit.
    const no_crit = if (showdown) comptime ranged(Species.chance(.Machop), 256) else 3;

    var t = Test(if (showdown)
        .{ HIT, no_crit, MIN_DMG, HIT, no_crit, MIN_DMG }
    else
        .{ no_crit, MIN_DMG, HIT, no_crit, MIN_DMG, HIT }).init(
        &.{.{ .species = .Machop, .moves = &.{.KarateChop} }},
        &.{.{ .species = .Machop, .level = 99, .moves = &.{.Strength} }},
    );
    defer t.deinit();

    t.expected.p1.get(1).hp -= 73;
    t.expected.p2.get(1).hp -= 92;

    try t.log.expected.move(.{ P1.ident(1), Move.KarateChop, P2.ident(1) });
    try t.log.expected.crit(.{P2.ident(1)});
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Strength, P1.ident(1) });
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    // (255/256) ** 2 * (136/256) * (239/256) * (1/39) ** 2
    try t.expectProbability(29355175, 90731184128);
    try t.verify();
}

// Move.FocusEnergy
test "FocusEnergy effect" {
    // While the user remains active, its chance for a critical hit is quartered. Fails if the user
    // already has the effect. If any Pokemon uses Haze, this effect ends.
    const crit = if (showdown) comptime ranged(Species.chance(.Machoke), 256) - 1 else 2;

    var t = Test(if (showdown)
        .{ HIT, crit, MIN_DMG, HIT, crit, MIN_DMG }
    else
        .{ crit, MIN_DMG, HIT, crit, MIN_DMG, HIT }).init(
        &.{.{ .species = .Machoke, .moves = &.{ .FocusEnergy, .Strength } }},
        &.{.{ .species = .Koffing, .moves = &.{ .DoubleTeam, .Haze } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.FocusEnergy, P1.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .FocusEnergy });
    try t.log.expected.move(.{ P2.ident(1), Move.DoubleTeam, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Evasion, 1 });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);

    try t.log.expected.move(.{ P1.ident(1), Move.Strength, P2.ident(1) });
    t.expected.p2.get(1).hp -= 60;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Haze, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Haze });
    try t.log.expected.clearallboost(.{});
    try t.log.expected.end(.{ P1.ident(1), .FocusEnergySilent });
    try t.log.expected.turn(.{3});

    // No crit after Focus Energy (https://pkmn.cc/bulba-glitch-1#Critical_hit_ratio_error)
    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    try t.expectProbability(1757, 106496); // (168/256) * (251/256) * (1/39)

    try t.log.expected.move(.{ P1.ident(1), Move.Strength, P2.ident(1) });
    try t.log.expected.crit(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 115;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.DoubleTeam, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Evasion, 1 });
    try t.log.expected.turn(.{4});

    // Crit once Haze removes Focus Energy
    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    try t.expectProbability(935, 425984); // (255/256) * (22/256) * (1/39)

    try t.log.expected.move(.{ P1.ident(1), Move.FocusEnergy, P1.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .FocusEnergy });
    try t.log.expected.move(.{ P2.ident(1), Move.DoubleTeam, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Evasion, 1 });
    try t.log.expected.turn(.{5});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);

    try t.log.expected.move(.{ P1.ident(1), Move.FocusEnergy, P1.ident(1) });
    if (!showdown) try t.log.expected.fail(.{ P1.ident(1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.DoubleTeam, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Evasion, 1 });
    try t.log.expected.turn(.{6});

    // Using Focus Energy again fails on cartridge (silently does nothing on Showdown)
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);
    try t.verify();
}

// Move.{DoubleSlap,CometPunch,FuryAttack,PinMissile,SpikeCannon,Barrage,FurySwipes}
test "MultiHit effect" {
    // Hits two to five times. Has a 3/8 chance to hit two or three times, and a 1/8 chance to hit
    // four or five times. Damage is calculated once for the first hit and used for every hit. On
    // cartridge, breaking Substitute on hit 1 skips TwoToFiveAttacksEffect (ending after 1 hit
    // without rolling hit count), while breaking it on hit 2+ finishes the remaining hits directly
    // against the target (Pokémon Showdown stops the move on any Substitute break).
    {
        const hit3 = if (showdown) 0x60000000 else 1;
        const hit5 = MAX;

        var t = Test(if (showdown)
            .{ HIT, hit3, ~CRIT, MAX_DMG, HIT, hit5, ~CRIT, MAX_DMG }
        else
            .{ ~CRIT, MAX_DMG, HIT, hit3, ~CRIT, MAX_DMG, HIT, hit5, hit5 }).init(
            &.{.{ .species = .Kangaskhan, .moves = &.{.CometPunch} }},
            &.{.{ .species = .Slowpoke, .moves = &.{ .Substitute, .Splash } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.CometPunch, P2.ident(1) });
        t.expected.p2.get(1).hp -= 31;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        t.expected.p2.get(1).hp -= 31;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        t.expected.p2.get(1).hp -= 31;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.hitcount(.{ P2.ident(1), 3 });
        try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Substitute });
        t.expected.p2.get(1).hp -= 95;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(5697, 851968); // (216/256) * (211/256) * (1/39) * (3/8)

        try t.log.expected.move(.{ P1.ident(1), Move.CometPunch, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Substitute });
        try t.log.expected.activate(.{ P2.ident(1), .Substitute });
        try t.log.expected.activate(.{ P2.ident(1), .Substitute });
        try t.log.expected.end(.{ P2.ident(1), .Substitute });
        if (showdown) {
            try t.log.expected.hitcount(.{ P2.ident(1), 4 });
        } else {
            t.expected.p2.get(1).hp -= 31;
            try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
            try t.log.expected.hitcount(.{ P2.ident(1), 5 });
        }
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{3});

        // Breaking Substitute on hit 4 ends the move on Showdown, but hit 5 lands on cart
        try expectEqual(Result.Default, try t.update(move(1), move(2)));
        try t.expectProbability(1899, 851968); // (216/256) * (211/256) * (1/39) * (1/8)
        try t.verify();
    }
    // Breaking Substitute on hit 1 skips TwoToFiveAttacksEffect on cartridge (no hit-count RNG
    // roll or hitcount); Pokémon Showdown rolls hit count before hit 1 and logs |-hitcount|...|1
    {
        const hit3 = 0x60000000;
        var t = Test(if (showdown)
            .{ HIT, hit3, CRIT, MAX_DMG }
        else
            .{ CRIT, MAX_DMG, HIT }).init(
            &.{.{ .species = .Kangaskhan, .moves = &.{.CometPunch} }},
            &.{.{ .species = .Diglett, .moves = &.{ .Substitute, .Splash } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Substitute });
        t.expected.p2.get(1).hp -= 55;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.CometPunch, P2.ident(1) });
        try t.log.expected.crit(.{P2.ident(1)});
        try t.log.expected.end(.{ P2.ident(1), .Substitute });
        if (showdown) try t.log.expected.hitcount(.{ P2.ident(1), 1 });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        // Cartridge has no 3/8 factor: (45/256) * (1/39) * (216/256)
        try if (showdown)
            t.expectProbability(1215, 851968)
        else
            t.expectProbability(405, 106496);
        try t.verify();
    }
}

// Move.{DoubleKick,Bonemerang}
test "DoubleHit effect" {
    // Hits twice. Damage is calculated once for the first hit and used for both hits. If the first
    // hit breaks the target's substitute, the move ends.
    var t = Test(if (showdown)
        .{ HIT, ~CRIT, MAX_DMG, HIT, ~CRIT, MAX_DMG }
    else
        .{ ~CRIT, MAX_DMG, HIT, ~CRIT, MAX_DMG, HIT }).init(
        &.{.{ .species = .Marowak, .moves = &.{.Bonemerang} }},
        &.{.{ .species = .Slowpoke, .level = 80, .moves = &.{ .Substitute, .Splash } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Bonemerang, P2.ident(1) });
    t.expected.p2.get(1).hp -= 91;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    t.expected.p2.get(1).hp -= 91;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.hitcount(.{ P2.ident(1), 2 });
    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Substitute });
    t.expected.p2.get(1).hp -= 77;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(687, 32768); // (229/256) * (234/256) * (1/39)

    try t.log.expected.move(.{ P1.ident(1), Move.Bonemerang, P2.ident(1) });
    try t.log.expected.end(.{ P2.ident(1), .Substitute });
    if (showdown) try t.log.expected.hitcount(.{ P2.ident(1), 1 });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{3});

    // Breaking a target's Substitute ends the move
    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    try t.expectProbability(687, 32768); // (229/256) * (234/256) * (1/39)
    try t.verify();
}

// Move.Twineedle
test "Twineedle effect" {
    // Hits twice, with the second hit having a 20% chance to poison the target. If the first hit
    // breaks the target's substitute, the move ends.
    {
        const PROC = comptime ranged(52, 256) - 1;
        const NO_PROC = PROC + 1;
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, CRIT, MAX_DMG,
                HIT, ~CRIT, MIN_DMG, NO_PROC,
                HIT, ~CRIT, MIN_DMG, PROC,
                HIT, ~CRIT, MIN_DMG, PROC,
            } else .{
                CRIT, MAX_DMG, HIT,
                ~CRIT, MIN_DMG, HIT, NO_PROC,
                ~CRIT, MIN_DMG, HIT, PROC,
                ~CRIT, MIN_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Beedrill, .moves = &.{.Twineedle} }},
            &.{
                .{ .species = .Voltorb, .moves = &.{ .Substitute, .Splash } },
                .{ .species = .Weezing, .moves = &.{.Explosion} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Substitute });
        t.expected.p2.get(1).hp -= 70;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Twineedle, P2.ident(1) });
        try t.log.expected.crit(.{P2.ident(1)});
        try t.log.expected.end(.{ P2.ident(1), .Substitute });
        if (showdown) try t.log.expected.hitcount(.{ P2.ident(1), 1 });
        try t.log.expected.turn(.{2});

        // Breaking a target's Substitute ends the move
        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(3145, 851968); // (255/256) * (37/256) * (1/39)

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.Twineedle, P2.ident(1) });
        t.expected.p2.get(1).hp -= 36;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        t.expected.p2.get(1).hp -= 36;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.hitcount(.{ P2.ident(1), 2 });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(1), move(2)));
        // (255/256) * (219/256) * (1/39) * (204/256)
        try t.expectProbability(949365, 54525952);
        try expectEqual(t.expected.p2.get(1).status, t.actual.p2.get(1).status);

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.Twineedle, P2.ident(1) });
        t.expected.p2.get(1).hp -= 36;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        t.expected.p2.get(1).hp -= 36;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        t.expected.p2.get(1).status = Status.init(.PSN);
        if (showdown) {
            try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
            try t.log.expected.hitcount(.{ P2.ident(1), 2 });
        } else {
            try t.log.expected.hitcount(.{ P2.ident(1), 2 });
            try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
        }
        try t.log.expected.turn(.{4});

        // The second hit can always poison the target
        try expectEqual(Result.Default, try t.update(move(1), move(2)));
        // (255/256) * (219/256) * (1/39) * (52/256)
        try t.expectProbability(18615, 4194304);
        try expectEqual(t.expected.p2.get(1).status, t.actual.p2.get(1).status);

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.move(.{ P1.ident(1), Move.Twineedle, P2.ident(2) });
        try t.log.expected.supereffective(.{P2.ident(2)});
        t.expected.p2.get(2).hp -= 45;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
        t.expected.p2.get(2).hp -= 45;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
        try t.log.expected.hitcount(.{ P2.ident(2), 2 });
        try t.log.expected.turn(.{5});

        // Poison types cannot be poisoned
        try expectEqual(Result.Default, try t.update(move(1), swtch(2)));
        try t.expectProbability(18615, 851968); // (255/256) * (219/256) * (1/39)
        try t.verify();
    }
    // Breaking Substitute on hit 2 still zeroes MoveEffect, skipping the poison roll
    {
        var t = Test(if (showdown) .{ HIT, ~CRIT, MIN_DMG } else .{ ~CRIT, MIN_DMG, HIT }).init(
            &.{.{ .species = .Beedrill, .moves = &.{.Twineedle} }},
            &.{.{ .species = .Voltorb, .moves = &.{.Substitute} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Substitute });
        t.expected.p2.get(1).hp -= 70;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Twineedle, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Substitute });
        try t.log.expected.end(.{ P2.ident(1), .Substitute });
        try t.log.expected.hitcount(.{ P2.ident(1), 2 });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(18615, 851968); // (255/256) * (219/256) * (1/39)
        try t.verify();
    }
}

// Move.Toxic
// Move.{PoisonPowder,PoisonGas}
test "Poison effect" {
    // (Badly) Poisons the target.
    {
        var t = Test((if (showdown) .{ HIT, HIT, HIT, HIT } else .{ HIT, HIT })).init(
            &.{
                .{ .species = .Jolteon, .moves = &.{ .Toxic, .Substitute } },
                .{ .species = .Abra, .moves = &.{.Splash} },
            },
            &.{
                .{ .species = .Venomoth, .moves = &.{ .Splash, .Toxic } },
                .{ .species = .Drowzee, .moves = &.{ .PoisonGas, .Splash } },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Toxic, P2.ident(1) });
        try t.log.expected.immune(.{ P2.ident(1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{2});

        // Poison-type Pokémon cannot be poisoned
        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try if (showdown) t.expectProbability(27, 32) else t.expectProbability(1, 1);

        try t.log.expected.move(.{ P1.ident(1), Move.Substitute, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Substitute });
        t.expected.p1.get(1).hp -= 83;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Toxic, P1.ident(1) });
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.turn(.{3});

        // Substitute blocks poison
        try expectEqual(Result.Default, try t.update(move(2), move(2)));
        try expectEqual(0, t.actual.p1.get(1).status);
        try if (showdown) t.expectProbability(27, 32) else t.expectProbability(1, 1);

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.move(.{ P1.ident(1), Move.Toxic, P2.ident(2) });
        t.expected.p2.get(2).status = if (showdown) Status.TOX else Status.init(.PSN);
        try t.log.expected.status(.{ P2.ident(2), t.expected.p2.get(2).status, .None });
        if (!showdown) {
            t.expected.p2.get(2).hp -= 20;
            try t.log.expected.damage(.{
                P2.ident(2),
                t.expected.p2.get(2),
                t.set(.P2, 2),
                .Poison,
            });
        }
        try t.log.expected.turn(.{4});

        // Toxic damage increases each turn
        try expectEqual(Result.Default, try t.update(move(1), swtch(2)));
        try expectEqual(t.expected.p2.get(2).status, t.actual.p2.get(1).status);
        try t.expectProbability(27, 32); // (216/256)
        try expect(t.actual.p2.active.volatiles.Toxic);

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.move(.{ P2.ident(2), Move.PoisonGas, P1.ident(2) });
        t.expected.p1.get(2).status = Status.init(.PSN);
        try t.log.expected.status(.{ P1.ident(2), t.expected.p1.get(2).status, .None });
        t.expected.p2.get(2).hp -= if (showdown) 20 else 40;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .Poison });
        try t.log.expected.turn(.{5});

        try expectEqual(Result.Default, try t.update(swtch(2), move(1)));
        try t.expectProbability(35, 64);
        try expectEqual(t.expected.p1.get(2).status, t.actual.p1.get(1).status);

        try t.log.expected.move(.{ P1.ident(2), Move.Splash, P1.ident(2) });
        try t.log.expected.activate(.{ P1.ident(2), .Splash });
        t.expected.p1.get(2).hp -= 15;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .Poison });
        try t.log.expected.move(.{ P2.ident(2), Move.Splash, P2.ident(2) });
        try t.log.expected.activate(.{ P2.ident(2), .Splash });
        t.expected.p2.get(2).hp -= if (showdown) 40 else 60;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .Poison });
        try t.log.expected.turn(.{6});

        try expectEqual(Result.Default, try t.update(move(1), move(2)));
        try t.expectProbability(1, 1);

        try t.log.expected.move(.{ P1.ident(2), Move.Splash, P1.ident(2) });
        try t.log.expected.activate(.{ P1.ident(2), .Splash });
        t.expected.p1.get(2).hp -= 15;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .Poison });
        try t.log.expected.move(.{ P2.ident(2), Move.Splash, P2.ident(2) });
        try t.log.expected.activate(.{ P2.ident(2), .Splash });
        t.expected.p2.get(2).hp -= if (showdown) 60 else 80;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .Poison });
        try t.log.expected.turn(.{7});

        try expectEqual(Result.Default, try t.update(move(1), move(2)));
        try t.expectProbability(1, 1);
        try t.verify();
    }
    {
        var battle = Battle.fixed(
            .{ HIT, HIT },
            &.{.{ .species = .Clefable, .moves = &.{ .Toxic, .Recover } }},
            &.{.{
                .species = .Diglett,
                .level = 14,
                .stats = .{},
                .moves = &.{ .LeechSeed, .Recover },
            }},
        );
        try expectEqual(Result.Default, try battle.update(.{}, .{}, &NULL));
        try expectEqual(31, battle.side(.P2).active.stats.hp);

        try expectEqual(Result.Default, try battle.update(move(1), move(1), &NULL));
        for (0..29) |_| try expectEqual(Result.Default, try battle.update(move(2), move(2), &NULL));
        try expectEqual(30, battle.side(.P2).active.volatiles.toxic);

        try expectEqual(Result.Win, try battle.update(move(2), move(2), &NULL));
        try expect(battle.state.rng.exhausted());
    }
    // Toxic counter reaches 32 on lethal PSN + Leech Seed turn without overflowing u5
    {
        var battle = Battle.fixed(
            .{ HIT, HIT, HIT },
            &.{.{ .species = .Chansey, .moves = &.{ .Toxic, .Recover, .LeechSeed } }},
            &.{.{
                .species = .Diglett,
                .level = 14,
                .stats = .{},
                .moves = &.{ .LeechSeed, .Recover },
            }},
        );
        try expectEqual(Result.Default, try battle.update(.{}, .{}, &NULL));
        try expectEqual(703, battle.side(.P1).active.stats.hp);
        try expectEqual(31, battle.side(.P2).active.stats.hp);

        try expectEqual(Result.Default, try battle.update(move(1), move(1), &NULL));
        for (0..29) |_| try expectEqual(Result.Default, try battle.update(move(2), move(2), &NULL));
        try expectEqual(30, battle.side(.P2).active.volatiles.toxic);
        try expectEqual(660, battle.side(.P1).stored().hp);

        // Chansey seeds Diglett (drops 660 -> 617 from Diglett's Leech Seed, healing Diglett to
        // 31/31); Diglett takes 31 from Toxic (31 -> 0) and 32 from Leech Seed (617 + 32 = 649)
        try expectEqual(Result.Win, try battle.update(move(3), move(2), &NULL));
        try expectEqual(649, battle.side(.P1).stored().hp);
        try expectEqual(0, battle.side(.P2).stored().hp);
        try expect(battle.state.rng.exhausted());
    }
}

// Move.PoisonSting
// Move.{Smog,Sludge}
test "PoisonChance effect" {
    // Has a X% chance to poison the target.
    const LO_PROC = comptime ranged(52, 256) - 1;
    const HI_PROC = comptime ranged(103, 256) - 1;

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, LO_PROC, HIT, ~CRIT, MIN_DMG, HI_PROC,
            HIT, ~CRIT, MAX_DMG,
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, LO_PROC,
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, LO_PROC,
        } else .{
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, HI_PROC,
            ~CRIT, MAX_DMG, HIT,
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, LO_PROC,
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Tentacruel, .moves = &.{ .PoisonSting, .Sludge } }},
        &.{.{ .species = .Persian, .moves = &.{ .Substitute, .PoisonSting, .Scratch } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.PoisonSting, P1.ident(1) });
    try t.log.expected.resisted(.{P1.ident(1)});
    t.expected.p1.get(1).hp -= 5;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.PoisonSting, P2.ident(1) });
    t.expected.p2.get(1).hp -= 18;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{2});

    // Can't poison Poison-types / moves have different poison chances
    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    // (255/256) ** 2 * (199/256) * (206/256) * (1/39) ** 2 * (204/256)
    try t.expectProbability(7552632075, 23227183136768);
    try expectEqual(0, t.actual.p1.get(1).status);
    try expectEqual(0, t.actual.p2.get(1).status);

    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Substitute });
    t.expected.p2.get(1).hp -= 83;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Sludge, P2.ident(1) });
    try t.log.expected.end(.{ P2.ident(1), .Substitute });
    try t.log.expected.turn(.{3});

    // Substitute prevents poison chance
    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    // (255/256) * (206/256) * (1/39)
    try t.expectProbability(8755, 425984);
    try expectEqual(0, t.actual.p2.get(1).status);

    try t.log.expected.move(.{ P2.ident(1), Move.Scratch, P1.ident(1) });
    t.expected.p1.get(1).hp -= 46;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.PoisonSting, P2.ident(1) });
    t.expected.p2.get(1).hp -= 18;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    t.expected.p2.get(1).status = Status.init(.PSN);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(1), move(3)));
    // (255/256) ** 2 * (199/256) * (206/256) * (1/39) ** 2 * (52/256)
    try t.expectProbability(148090825, 1786706395136);
    try expectEqual(t.expected.p2.get(1).status, t.actual.p2.get(1).status);

    try t.log.expected.move(.{ P2.ident(1), Move.Scratch, P1.ident(1) });
    t.expected.p1.get(1).hp -= 46;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    t.expected.p2.get(1).hp -= 20;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Poison });
    try t.log.expected.move(.{ P1.ident(1), Move.PoisonSting, P2.ident(1) });
    t.expected.p2.get(1).hp -= 18;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{5});

    // Can't poison already poisoned Pokémon / poison causes residual damage
    try expectEqual(Result.Default, try t.update(move(1), move(3)));
    // (255/256) ** 2 * (199/256) * (206/256) * (1/39) ** 2
    try t.expectProbability(148090825, 362924736512);
    try t.verify();
}

// Move.{FirePunch,Ember,Flamethrower}: BurnChance1
// Move.FireBlast: BurnChance2
test "BurnChance effect" {
    // Has a X% chance to burn the target.
    const LO_PROC = comptime ranged(26, 256) - 1;
    const HI_PROC = comptime ranged(77, 256) - 1;

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HI_PROC,
            HIT, ~CRIT, MIN_DMG,
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, LO_PROC,
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, LO_PROC,
        } else .{
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, HI_PROC,
            ~CRIT, MIN_DMG, HIT,
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, LO_PROC,
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Charizard, .moves = &.{ .Ember, .FireBlast } }},
        &.{.{ .species = .Tauros, .moves = &.{ .Substitute, .FireBlast, .Tackle } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.FireBlast, P1.ident(1) });
    try t.log.expected.resisted(.{P1.ident(1)});
    t.expected.p1.get(1).hp -= 38;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Ember, P2.ident(1) });
    t.expected.p2.get(1).hp -= 51;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{2});

    // Can't burn Fire-types / moves have different burn chances
    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    // (216/256) * (255/256) * (201/256) * (206/256) * (1/39) ** 2 * (230/256)
    try t.expectProbability(1821346425, 5806795784192);
    try expectEqual(0, t.actual.p1.get(1).status);
    try expectEqual(0, t.actual.p2.get(1).status);

    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Substitute });
    t.expected.p2.get(1).hp -= 88;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.FireBlast, P2.ident(1) });
    try t.log.expected.end(.{ P2.ident(1), .Substitute });
    try t.log.expected.turn(.{3});

    // Substitute prevents burn chance
    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    // (216/256) * (206/256) * (1/39)
    try t.expectProbability(927, 53248);
    try expectEqual(0, t.actual.p2.get(1).status);

    try t.log.expected.move(.{ P2.ident(1), Move.Tackle, P1.ident(1) });
    t.expected.p1.get(1).hp -= 45;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Ember, P2.ident(1) });
    t.expected.p2.get(1).hp -= 51;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    t.expected.p2.get(1).status = Status.init(.BRN);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(1), move(3)));
    // (242/256) * (255/256) * (201/256) * (206/256) * (1/39) ** 2 * (26/256)
    try t.expectProbability(70976785, 1786706395136);
    try expectEqual(t.expected.p2.get(1).status, t.actual.p2.get(1).status);

    try t.log.expected.move(.{ P2.ident(1), Move.Tackle, P1.ident(1) });
    t.expected.p1.get(1).hp -= 23;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    t.expected.p2.get(1).hp -= 22;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Burn });
    try t.log.expected.move(.{ P1.ident(1), Move.Ember, P2.ident(1) });
    t.expected.p2.get(1).hp -= 51;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{5});

    // Can't burn already burnt Pokémon / Burn lowers attack and causes residual damage
    try expectEqual(Result.Default, try t.update(move(1), move(3)));
    // (242/256) * (255/256) * (201/256) * (206/256) * (1/39) ** 2
    try t.expectProbability(70976785, 181462368256);
    try t.verify();
}

// Move.{IcePunch,IceBeam,Blizzard}: FreezeChance
test "FreezeChance effect" {
    if (!pkmn.options.miss) return error.SkipZigTest;
    // Has a 10% chance to freeze the target.
    const FRZ = comptime ranged(26, 256) - 1;
    const PAR_CANT = MIN;
    const MIN_WRAP = MIN;

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, HIT,
            HIT, ~CRIT, MIN_DMG, FRZ, PAR_CANT,
            HIT, ~CRIT, MIN_DMG, FRZ,
            HIT,
            HIT, ~CRIT, MIN_DMG, FRZ,
            HIT, ~CRIT, MIN_DMG, MIN_WRAP,
            HIT, ~CRIT, MIN_DMG, ~HIT,
            ~HIT,
            HIT, ~CRIT, MIN_DMG,
        } else .{
            ~CRIT, MIN_DMG, HIT, HIT,
            ~CRIT, MIN_DMG, HIT, PAR_CANT,
            ~CRIT, MIN_DMG, HIT, FRZ,
            ~CRIT, MIN_DMG, HIT, FRZ,
            MIN_WRAP, ~CRIT, MIN_DMG, HIT,
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, ~HIT,
            ~CRIT, MIN_DMG, ~HIT,
            ~CRIT, MIN_DMG, HIT,
        }
    // zig fmt: on
    ).init(
        &.{
            .{ .species = .Starmie, .moves = &.{.IceBeam} },
            .{ .species = .Magmar, .moves = &.{ .IceBeam, .Flamethrower, .Substitute } },
            .{ .species = .Lickitung, .moves = &.{.Slam} },
        },
        &.{.{
            .species = .Jynx,
            .moves = &.{ .ThunderWave, .Blizzard, .FireSpin, .Flamethrower },
        }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.IceBeam, P2.ident(1) });
    try t.log.expected.resisted(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 35;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.ThunderWave, P1.ident(1) });
    t.expected.p1.get(1).status = Status.init(.PAR);
    try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
    try t.log.expected.turn(.{2});

    // Can't freeze Ice-types
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(4313325, 218103808); // (255/256) ** 2 * (199/256) * (1/39)
    try expectEqual(t.expected.p1.get(1).status, t.actual.p1.get(1).status);

    try t.log.expected.move(.{ P2.ident(1), Move.Blizzard, P1.ident(1) });
    try t.log.expected.resisted(.{P1.ident(1)});
    t.expected.p1.get(1).hp -= 63;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.cant(.{ P1.ident(1), .Paralysis });
    try t.log.expected.turn(.{3});

    // Can't freeze a Pokémon which is already statused
    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    try t.expectProbability(1005081, 218103808); // (229/256) * (209/256) * (1/39) * (63/256)

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.move(.{ P2.ident(1), Move.Blizzard, P1.ident(2) });
    t.expected.p1.get(2).hp -= 140;
    try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
    t.expected.p1.get(2).status = Status.init(.FRZ);
    try t.log.expected.status(.{ P1.ident(2), t.expected.p1.get(2).status, .None });
    try t.log.expected.turn(.{4});

    // Can freeze Fire types
    try expectEqual(Result.Default, try t.update(swtch(2), move(2)));
    try t.expectProbability(47861, 25165824); // (229/256) * (209/256) * (1/39) * (26/256)
    try expectEqual(t.expected.p1.get(2).status, t.actual.p1.get(1).status);

    try t.log.expected.move(.{ P2.ident(1), Move.ThunderWave, P1.ident(2) });
    try t.log.expected.fail(.{ P1.ident(2), .None });
    try t.log.expected.cant(.{ P1.ident(2), .Freeze });
    try t.log.expected.turn(.{5});

    // Freezing prevents action
    try expectEqual(Result.Default, try t.update(forced, move(1)));
    try if (showdown) t.expectProbability(255, 256) else t.expectProbability(1, 1);

    const n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ swtch(2), swtch(3), forced }, choices[0..n]);

    try t.log.expected.switched(.{ P1.ident(3), t.expected.p1.get(3), t.set(.P1, 3) });
    try t.log.expected.move(.{ P2.ident(1), Move.Blizzard, P1.ident(3) });
    t.expected.p1.get(3).hp -= 173;
    try t.log.expected.damage(.{ P1.ident(3), t.expected.p1.get(3), t.set(.P1, 3), .None });
    if (mod) {
        t.expected.p1.get(3).status = 0;
    } else {
        t.expected.p1.get(3).status = Status.init(.FRZ);
        try t.log.expected.status(.{ P1.ident(3), t.expected.p1.get(3).status, .None });
    }
    try t.log.expected.turn(.{6});

    // Freeze Clause Mod prevents multiple Pokémon from being frozen
    try expectEqual(Result.Default, try t.update(swtch(3), move(2)));
    try t.expectProbability(47861, 25165824); // (229/256) * (209/256) * (1/39) * (26/256)
    try expectEqual(t.expected.p1.get(3).status, t.actual.p1.get(1).status);

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.move(.{ P2.ident(1), Move.FireSpin, P1.ident(2) });
    try t.log.expected.resisted(.{P1.ident(2)});
    t.expected.p1.get(2).hp -= 5;
    try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
    try t.log.expected.turn(.{7});

    // Fire Spin does not thaw frozen Pokémon
    try expectEqual(Result.Default, try t.update(swtch(3), move(3)));
    try t.expectProbability(18601, 1277952); // (178/256) * (209/256) * (1/39)x
    try expectEqual(t.expected.p1.get(2).status, t.actual.p1.get(1).status);

    try t.log.expected.move(.{ P2.ident(1), Move.FireSpin, P1.ident(2), Move.FireSpin });
    t.expected.p1.get(2).hp -= 5;
    try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
    try t.log.expected.cant(.{ P1.ident(2), .Freeze });
    try t.log.expected.turn(.{8});

    try expectEqual(Result.Default, try t.update(forced, forced));
    try t.expectProbability(3, 8);

    try t.log.expected.move(.{ P2.ident(1), Move.Flamethrower, P1.ident(2) });
    try t.log.expected.resisted(.{P1.ident(2)});
    t.expected.p1.get(2).hp -= 36;
    try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
    try t.log.expected.curestatus(.{ P1.ident(2), t.expected.p1.get(2).status, .Message });
    t.expected.p1.get(2).status = 0;
    try t.log.expected.move(.{ P1.ident(2), Move.IceBeam, P2.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P1.ident(2)});
    try t.log.expected.turn(.{9});

    // Other Fire moves thaw frozen Pokémon
    try expectEqual(Result.Default, try t.update(forced, move(4)));
    try t.expectProbability(17765, 218103808); // (255/256) * (209/256) * (1/39) * (1/256)
    try expectEqual(t.expected.p1.get(2).status, t.actual.p1.get(1).status);

    try t.log.expected.move(.{ P2.ident(1), Move.Blizzard, P1.ident(2) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P2.ident(1)});
    try t.log.expected.move(.{ P1.ident(2), Move.Substitute, P1.ident(2) });
    try t.log.expected.start(.{ P1.ident(2), .Substitute });
    t.expected.p1.get(2).hp -= 83;
    try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
    try t.log.expected.turn(.{10});

    try expectEqual(Result.Default, try t.update(move(3), move(2)));
    try t.expectProbability(27, 256);
    try expectEqual(t.expected.p1.get(2).status, t.actual.p1.get(1).status);

    try t.log.expected.move(.{ P2.ident(1), Move.Blizzard, P1.ident(2) });
    try t.log.expected.end(.{ P1.ident(2), .Substitute });
    try t.log.expected.move(.{ P1.ident(2), Move.Substitute, P1.ident(2) });
    try t.log.expected.fail(.{ P1.ident(2), .Weak });
    try t.log.expected.turn(.{11});

    // Substitute blocks Freeze
    try expectEqual(Result.Default, try t.update(move(3), move(2)));
    try t.expectProbability(47861, 2555904); // (229/256) * (209/256) * (1/39)
    try expectEqual(t.expected.p1.get(2).status, t.actual.p1.get(1).status);

    try t.verify();
}

// Move.{ThunderWave,StunSpore,Glare}
test "Paralyze effect" {
    // Paralyzes the target.
    const PROC = comptime ranged(63, 256) - 1;
    const NO_PROC = PROC + 1;
    // zig fmt: off
    var t = Test(
        if (showdown) .{
            ~HIT, HIT,
            HIT, NO_PROC, HIT,
            PROC,
            HIT, NO_PROC, HIT,
            NO_PROC,
            NO_PROC, HIT,
        } else .{
            ~HIT, HIT,
            NO_PROC, HIT,
            PROC,
            NO_PROC, HIT,
            NO_PROC,
            NO_PROC, HIT,
        }
    // zig fmt: on
    ).init(
        &.{
            .{ .species = .Arbok, .moves = &.{.Glare} },
            .{ .species = .Dugtrio, .moves = &.{ .Earthquake, .Substitute } },
        },
        &.{
            .{ .species = .Magneton, .moves = &.{.ThunderWave} },
            .{ .species = .Gengar, .moves = &.{ .Toxic, .ThunderWave, .Glare } },
        },
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Glare, P2.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P1.ident(1)});
    try t.log.expected.move(.{ P2.ident(1), Move.ThunderWave, P1.ident(1) });
    try t.log.expected.status(.{ P1.ident(1), Status.init(.PAR), .None });
    try t.log.expected.turn(.{2});

    // Glare can miss
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(16575, 65536); // (65/256) * (255/256)

    try t.log.expected.move(.{ P2.ident(1), Move.ThunderWave, P1.ident(1) });
    try t.log.expected.fail(.{ P1.ident(1), .Paralysis });
    try t.log.expected.move(.{ P1.ident(1), Move.Glare, P2.ident(1) });
    try t.log.expected.status(.{ P2.ident(1), Status.init(.PAR), .None });
    try t.log.expected.turn(.{3});

    // Electric-type Pokémon can be paralyzed
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    // (255/256) * (193/256) * (191/256) vs. (193/256) * (191/256)
    try if (showdown)
        t.expectProbability(9400065, 16777216)
    else
        t.expectProbability(36863, 65536);

    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    try t.log.expected.cant(.{ P1.ident(1), .Paralysis });
    try t.log.expected.turn(.{4});

    // Can be fully paralyzed
    try expectEqual(Result.Default, try t.update(move(1), swtch(2)));
    try t.expectProbability(63, 256);

    try t.log.expected.move(.{ P2.ident(2), Move.Toxic, P1.ident(1) });
    try t.log.expected.fail(.{ P1.ident(1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Glare, P2.ident(2) });
    try t.log.expected.status(.{ P2.ident(2), Status.init(.PAR), .None });
    try t.log.expected.turn(.{5});

    // Glare ignores type immunity
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    // (216/256) * (193/256) * (191/256) vs. (193/256) * (191/256)
    try if (showdown) t.expectProbability(995301, 2097152) else t.expectProbability(36863, 65536);

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.move(.{ P2.ident(2), Move.ThunderWave, P1.ident(2) });
    try t.log.expected.immune(.{ P1.ident(2), .None });
    try t.log.expected.turn(.{6});

    // Thunder Wave does not ignore type immunity
    try expectEqual(Result.Default, try t.update(swtch(2), move(2)));
    try t.expectProbability(193, 256);

    try t.log.expected.move(.{ P1.ident(2), Move.Substitute, P1.ident(2) });
    try t.log.expected.start(.{ P1.ident(2), .Substitute });
    t.expected.p1.get(2).hp -= 68;
    try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
    try t.log.expected.move(.{ P2.ident(2), Move.Glare, P1.ident(2) });
    try t.log.expected.status(.{ P1.ident(2), Status.init(.PAR), .None });
    try t.log.expected.turn(.{7});

    // Primary paralysis ignores Substitute
    try expectEqual(Result.Default, try t.update(move(2), move(3)));
    try t.expectProbability(36863, 65536); // (193/256) * (191/256)

    // Paralysis lowers speed
    try expectEqual(Status.init(.PAR), t.actual.p2.stored().status);
    try expectEqual(79, t.actual.p2.active.stats.spe);
    try expectEqual(318, t.battle.actual.team(.P2).stored(t.actual.p2).stats.spe);

    try t.verify();
}

// Move.{ThunderPunch,ThunderShock,Thunderbolt,Thunder}: ParalyzeChance1
// Move.{BodySlam,Lick}: ParalyzeChance2
test "ParalyzeChance effect" {
    // Has a X% chance to paralyze the target.
    const HI_PROC = comptime ranged(77, 256) - 1;
    const PAR_CAN = MAX;
    const PAR_CANT = MIN;

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG,
            HIT, ~CRIT, MIN_DMG, HI_PROC, HIT, ~CRIT, MIN_DMG, HI_PROC,
            PAR_CAN, HIT, ~CRIT, MIN_DMG,
            HIT, ~CRIT, MIN_DMG, HI_PROC, PAR_CANT,
        } else .{
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
            ~CRIT, MIN_DMG, HIT, HI_PROC, ~CRIT, MIN_DMG, HIT, HI_PROC,
            PAR_CAN, ~CRIT, MIN_DMG, HIT,
            ~CRIT, MIN_DMG, HIT, PAR_CANT, ~CRIT, HIT,
        }
    // zig fmt: on
    ).init(
        &.{
            .{ .species = .Jolteon, .moves = &.{ .BodySlam, .ThunderShock } },
            .{ .species = .Dugtrio, .moves = &.{.Earthquake} },
        },
        &.{.{ .species = .Raticate, .moves = &.{ .BodySlam, .Thunderbolt, .Substitute } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.BodySlam, P2.ident(1) });
    t.expected.p2.get(1).hp -= 64;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Thunderbolt, P1.ident(1) });
    try t.log.expected.resisted(.{P1.ident(1)});
    t.expected.p1.get(1).hp -= 21;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{2});

    // Cannot paralyze a Pokémon of the same type as the move
    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    // (255/256) ** 2 * (191/256) * (208/256) * (1/39) ** 2
    try t.expectProbability(1379975, 3489660928);
    try expectEqual(0, t.actual.p1.get(1).status);
    try expectEqual(0, t.actual.p2.get(1).status);

    try t.log.expected.move(.{ P1.ident(1), Move.ThunderShock, P2.ident(1) });
    t.expected.p2.get(1).hp -= 71;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.BodySlam, P1.ident(1) });
    t.expected.p1.get(1).hp -= 110;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    t.expected.p1.get(1).status = Status.init(.PAR);
    try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
    try t.log.expected.turn(.{3});

    //  Moves have different paralysis rates / Electric-type Pokémon can be paralyzed
    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    // (255/256) ** 2 * (191/256) * (208/256) * (1/39) ** 2 * (230/256) * (77/256)
    try t.expectProbability(12219678625, 114349209288704);

    try expectEqual(t.expected.p1.get(1).status, t.actual.p1.get(1).status);
    try expectEqual(0, t.actual.p2.get(1).status);

    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Substitute });
    t.expected.p2.get(1).hp -= 78;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.ThunderShock, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Substitute });
    try t.log.expected.turn(.{4});

    // Paralysis lowers speed / Substitute block paralysis chance
    try expectEqual(Result.Default, try t.update(move(2), move(3)));
    // (193/256) * (255/256) * (191/256) * (1/39)
    try t.expectProbability(3133355, 218103808);
    try expectEqual(0, t.actual.p2.get(1).status);

    try t.log.expected.move(.{ P2.ident(1), Move.BodySlam, P1.ident(1) });
    t.expected.p1.get(1).hp -= 110;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.cant(.{ P1.ident(1), .Paralysis });
    try t.log.expected.turn(.{5});

    // Doesn't work if already statused / paralysis can prevent action
    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    // (255/256) * (208/256) * (1/39) * (63/256)
    try t.expectProbability(5355, 1048576);

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.move(.{ P2.ident(1), Move.Thunderbolt, P1.ident(2) });
    try t.log.expected.immune(.{ P1.ident(2), .None });
    try t.log.expected.turn(.{6});

    // Doesn't trigger if the opponent is immune to the move
    try expectEqual(Result.Default, try t.update(swtch(2), move(2)));
    try t.expectProbability(1, 1);
    try t.verify();
}

// Move.{Sing,SleepPowder,Hypnosis,LovelyKiss,Spore}
test "Sleep effect" {
    // Causes the target to fall asleep.
    const SLP_1 = if (showdown) comptime ranged(1, 8 - 1) else 1;
    const SLP_2 = if (showdown) comptime ranged(2, 8 - 1) else 2;

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, SLP_1, HIT, SLP_2, HIT, HIT, HIT, ~CRIT, MIN_DMG,
        } else if (mod) .{
            HIT, SLP_1, HIT, SLP_2, HIT, ~CRIT, MIN_DMG, HIT,
        } else .{
            HIT, SLP_1, HIT, SLP_2, HIT, SLP_2, ~CRIT, MIN_DMG, HIT,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Parasect, .moves = &.{ .Spore, .Cut } }},
        &.{
            .{ .species = .Geodude, .moves = &.{.Tackle} },
            .{ .species = .Slowpoke, .moves = &.{.WaterGun} },
        },
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Spore, P2.ident(1) });
    t.expected.p2.get(1).status = Status.slp(1);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .From, Move.Spore });
    try t.log.expected.curestatus(.{ P2.ident(1), t.expected.p2.get(1).status, .Message });
    try t.log.expected.turn(.{2});

    // Can wake up immediately but still lose their turn
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(255, 1792); // (255/256) * (1/7)
    try expectEqual(0, t.actual.p2.get(1).status);

    try t.log.expected.move(.{ P1.ident(1), Move.Spore, P2.ident(1) });
    t.expected.p2.get(1).status = Status.slp(2);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .From, Move.Spore });
    t.expected.p2.get(1).status -= 1;
    try t.log.expected.cant(.{ P2.ident(1), .Sleep });
    try t.log.expected.turn(.{3});

    // Can be put to sleep for multiple turns
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(765, 896); // (255/256) * (6/7)
    try expectEqual(t.expected.p2.get(1).status, t.actual.p2.get(1).status);

    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    try t.log.expected.move(.{ P1.ident(1), Move.Spore, P2.ident(2) });
    if (mod) {
        t.expected.p2.get(2).status = 0;
    } else {
        t.expected.p2.get(2).status = Status.slp(2);
        try t.log.expected.status(.{ P2.ident(2), t.expected.p2.get(2).status, .From, Move.Spore });
    }
    try t.log.expected.turn(.{4});

    // Sleep Clause Mod prevents multiple Pokémon from being put to sleep
    try expectEqual(Result.Default, try t.update(move(1), swtch(2)));
    try t.expectProbability(255, 256);
    try expectEqual(t.expected.p2.get(2).status, t.actual.p2.get(1).status);

    try t.log.expected.switched(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1) });
    try t.log.expected.move(.{ P1.ident(1), Move.Spore, P2.ident(1) });
    try t.log.expected.fail(.{ P2.ident(1), .Sleep });
    try t.log.expected.turn(.{5});

    // Can't sleep someone already sleeping, turns only decrement while in battle
    try expectEqual(Result.Default, try t.update(move(1), swtch(2)));
    try if (showdown) t.expectProbability(255, 256) else t.expectProbability(1, 1);
    try expectEqual(t.expected.p2.get(1).status, t.actual.p2.get(1).status);

    try t.log.expected.move(.{ P1.ident(1), Move.Cut, P2.ident(1) });
    try t.log.expected.resisted(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 17;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.curestatus(.{ P2.ident(1), t.expected.p2.get(1).status, .Message });
    try t.log.expected.turn(.{6});

    // Eventually wakes up
    try expectEqual(Result.Default, try t.update(move(2), forced));
    try t.expectProbability(29161, 7667712); // (241/256) * (1/39) * (242/256) * (1/6)
    try expectEqual(0, t.actual.p2.get(1).status);

    try t.verify();
}

// Move.{Supersonic,ConfuseRay}
test "Confusion effect" {
    // Causes the target to become confused.
    const CFZ_3 = if (showdown) comptime ranged(2, 6 - 2) - 1 else 1;
    const CFZ_CAN = if (showdown) comptime ranged(128, 256) - 1 else MIN;
    const CFZ_CANT = if (showdown) CFZ_CAN + 1 else MAX;

    var t = Test((if (showdown)
        .{ HIT, HIT, HIT, CFZ_3, CFZ_CANT, HIT, CFZ_CAN, HIT, HIT }
    else
        .{ HIT, HIT, CFZ_3, CFZ_CANT, HIT, CFZ_CAN, HIT, HIT })).init(
        &.{.{ .species = .Haunter, .moves = &.{ .ConfuseRay, .NightShade } }},
        &.{.{ .species = .Gengar, .moves = &.{ .Substitute, .Agility } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Substitute });
    t.expected.p2.get(1).hp -= 80;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.ConfuseRay, P2.ident(1) });
    try t.log.expected.fail(.{ P2.ident(1), .None });
    try t.log.expected.turn(.{2});

    // Confusion is blocked by Substitute
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try if (showdown) t.expectProbability(255, 256) else t.expectProbability(1, 1);
    try expect(!t.actual.p2.active.volatiles.Confusion);

    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.fail(.{ P2.ident(1), .Substitute });
    try t.log.expected.move(.{ P1.ident(1), Move.NightShade, P2.ident(1) });
    try t.log.expected.end(.{ P2.ident(1), .Substitute });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    try t.expectProbability(255, 256);

    try t.log.expected.move(.{ P2.ident(1), Move.Agility, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Speed, 2 });
    try t.log.expected.move(.{ P1.ident(1), Move.ConfuseRay, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Confusion });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    try t.expectProbability(255, 256);
    try expect(t.actual.p2.active.volatiles.Confusion);

    try t.log.expected.activate(.{ P2.ident(1), .Confusion });
    // Confused Pokémon can hurt themselves in confusion (typeless damage)
    t.expected.p2.get(1).hp -= 37;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Confusion });
    try t.log.expected.move(.{ P1.ident(1), Move.ConfuseRay, P2.ident(1) });
    if (!showdown) try t.log.expected.fail(.{ P2.ident(1), .None });
    try t.log.expected.turn(.{5});

    // Can't confuse a Pokémon that already has a confusion
    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    try t.expectProbability(255, 512); // (1/2)

    try t.log.expected.activate(.{ P2.ident(1), .Confusion });
    try t.log.expected.move(.{ P2.ident(1), Move.Agility, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Speed, 2 });
    try t.log.expected.move(.{ P1.ident(1), Move.NightShade, P2.ident(1) });
    t.expected.p2.get(1).hp -= 100;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{6});

    // Pokémon can still successfully move despite being confused
    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    try t.expectProbability(765, 2048); // (3/4) * (1/2) * (255/256)

    try t.log.expected.end(.{ P2.ident(1), .Confusion });
    try t.log.expected.move(.{ P2.ident(1), Move.Agility, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Speed, 2 });
    try t.log.expected.move(.{ P1.ident(1), Move.NightShade, P2.ident(1) });
    t.expected.p2.get(1).hp -= 100;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{7});

    // Pokémon snap out of confusion
    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    try t.expectProbability(85, 256); // (1/3) * (255/256)
    try expect(!t.actual.p2.active.volatiles.Confusion);

    try t.verify();
}

// Move.{Psybeam,Confusion}: ConfusionChance
test "ConfusionChance effect" {
    // Has a 10% chance to confuse the target.
    const PROC = comptime ranged(25, 256) - 1;
    const NO_PROC = PROC + 1;
    const CFZ_2 = MIN;
    const CFZ_CAN = if (showdown) comptime ranged(128, 256) - 1 else MIN;

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MAX_DMG, PROC, CFZ_2, CFZ_CAN,
            HIT, ~CRIT, MAX_DMG,
            HIT, ~CRIT, MAX_DMG, NO_PROC,
        } else .{
            ~CRIT, MAX_DMG, HIT, PROC, CFZ_2, CFZ_CAN,
            ~CRIT, MAX_DMG, HIT,
            ~CRIT, MAX_DMG, HIT, NO_PROC,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Venomoth, .moves = &.{ .Psybeam, .Splash } }},
        &.{.{ .species = .Jolteon, .moves = &.{ .Substitute, .Agility } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Substitute });
    t.expected.p2.get(1).hp -= 83;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Psybeam, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Substitute });
    try t.log.expected.start(.{ P2.ident(1), .Confusion });
    try t.log.expected.turn(.{2});

    // ConfusionChance works through substitute if it doesn't break
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(448375, 218103808); // (255/256) * (211/256) * (1/39) * (25/256)
    try expect(t.actual.p2.active.volatiles.Confusion);

    try t.log.expected.activate(.{ P2.ident(1), .Confusion });
    try t.log.expected.move(.{ P2.ident(1), Move.Agility, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Speed, 2 });
    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    try t.expectProbability(1, 2);

    try t.log.expected.end(.{ P2.ident(1), .Confusion });
    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.fail(.{ P2.ident(1), .Substitute });
    try t.log.expected.move(.{ P1.ident(1), Move.Psybeam, P2.ident(1) });
    try t.log.expected.end(.{ P2.ident(1), .Substitute });
    try t.log.expected.turn(.{4});

    // Can't confuse after breaking the substitute
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(17935, 3407872); // (1/4) * (255/256) * (211/256) * (1/39)
    try expect(!t.actual.p2.active.volatiles.Confusion);

    try t.log.expected.move(.{ P2.ident(1), Move.Agility, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Speed, 2 });
    try t.log.expected.move(.{ P1.ident(1), Move.Psybeam, P2.ident(1) });
    t.expected.p2.get(1).hp -= 49;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{5});

    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    try t.expectProbability(4142985, 218103808); // (255/256) * (211/256) * (1/39) * (231/256)
    try expect(!t.actual.p2.active.volatiles.Confusion);

    try t.verify();

    // ConfusionChance does not emit |-fail| when target is already confused
    {
        // zig fmt: off
        var s = Test(
            if (showdown) .{
                HIT, ~CRIT, MIN_DMG, PROC, CFZ_2, CFZ_CAN,
                HIT, ~CRIT, MIN_DMG, PROC,
            } else .{
                ~CRIT, MIN_DMG, HIT, PROC, CFZ_2, CFZ_CAN,
                ~CRIT, MIN_DMG, HIT, PROC,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Venomoth, .moves = &.{.Psybeam} }},
            &.{.{ .species = .Jolteon, .moves = &.{.Agility} }},
        );
        defer s.deinit();

        try s.log.expected.move(.{ P2.ident(1), Move.Agility, P2.ident(1) });
        try s.log.expected.boost(.{ P2.ident(1), .Speed, 2 });
        try s.log.expected.move(.{ P1.ident(1), Move.Psybeam, P2.ident(1) });
        s.expected.p2.get(1).hp -= 41;
        try s.log.expected.damage(.{ P2.ident(1), s.expected.p2.get(1), s.set(.P2, 1), .None });
        try s.log.expected.start(.{ P2.ident(1), .Confusion });
        try s.log.expected.turn(.{2});

        try expectEqual(Result.Default, try s.update(move(1), move(1)));
        try s.expectProbability(448375, 218103808); // (255/256) * (211/256) * (1/39) * (25/256)

        try s.log.expected.activate(.{ P2.ident(1), .Confusion });
        try s.log.expected.move(.{ P2.ident(1), Move.Agility, P2.ident(1) });
        try s.log.expected.boost(.{ P2.ident(1), .Speed, 2 });
        try s.log.expected.move(.{ P1.ident(1), Move.Psybeam, P2.ident(1) });
        s.expected.p2.get(1).hp -= 41;
        try s.log.expected.damage(.{ P2.ident(1), s.expected.p2.get(1), s.set(.P2, 1), .None });
        try s.log.expected.turn(.{3});

        try expectEqual(Result.Default, try s.update(move(1), move(1)));
        // (1/2) * (255/256) * (211/256) * (1/39) * (25/256)
        try s.expectProbability(448375, 436207616);
        try s.verify();
    }
}

// Move.{Bite,BoneClub,HyperFang}: FlinchChance1
// Move.{Stomp,RollingKick,Headbutt,LowKick}: FlinchChance2
test "FlinchChance effect" {
    if (!pkmn.options.miss) return error.SkipZigTest;
    // Has a X% chance to flinch the target.
    const LO_PROC = comptime ranged(26, 256) - 1;
    const HI_PROC = comptime ranged(77, 256) - 1;

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, HI_PROC,
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HI_PROC,
            HIT, ~CRIT, MAX_DMG, HIT, ~CRIT, MIN_DMG,
            HIT, ~CRIT, MIN_DMG, LO_PROC,
            HIT, ~CRIT, MIN_DMG, LO_PROC,
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HI_PROC,
            ~HIT, ~HIT,
        } else .{
            ~CRIT, MIN_DMG, HIT, HI_PROC,
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, HI_PROC,
            ~CRIT, MAX_DMG, HIT, ~CRIT, MIN_DMG, HIT,
            ~CRIT, MIN_DMG, HIT, LO_PROC,
            ~CRIT, MIN_DMG, HIT, LO_PROC,
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, HI_PROC,
            ~CRIT, MIN_DMG, ~HIT, ~CRIT, MIN_DMG, ~HIT,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Raticate, .moves = &.{ .HyperFang, .Headbutt, .HyperBeam } }},
        &.{.{ .species = .Marowak, .moves = &.{ .Headbutt, .HyperBeam, .Substitute } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.HyperFang, P2.ident(1) });
    t.expected.p2.get(1).hp -= 72;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Substitute });
    t.expected.p2.get(1).hp -= 80;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{2});

    // Moves have different flinch rates
    try expectEqual(Result.Default, try t.update(move(1), move(3)));
    try t.expectProbability(26335, 1572864); // (229/256) * (208/256) * (1/39) * (230/256)

    try t.log.expected.move(.{ P1.ident(1), Move.Headbutt, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Substitute });
    try t.log.expected.move(.{ P2.ident(1), Move.Headbutt, P1.ident(1) });
    t.expected.p1.get(1).hp -= 60;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{3});

    // Substitute blocks flinch, flinch doesn't prevent movement when slower
    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    // (255/256) ** 2 * (208/256) * (234/256) * (1/39) ** 2 * (77/256)
    try t.expectProbability(5006925, 34359738368);

    try t.log.expected.move(.{ P1.ident(1), Move.Headbutt, P2.ident(1) });
    try t.log.expected.end(.{ P2.ident(1), .Substitute });
    try t.log.expected.move(.{ P2.ident(1), Move.HyperBeam, P1.ident(1) });
    t.expected.p1.get(1).hp -= 128;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.mustrecharge(.{P2.ident(1)});
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    // (255/256) * (229/256) * (208/256) * (234/256) * (1/39) ** 2
    try t.expectProbability(58395, 134217728);

    try t.log.expected.move(.{ P1.ident(1), Move.HyperFang, P2.ident(1) });
    t.expected.p2.get(1).hp -= 72;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.cant(.{ P2.ident(1), .Flinch });
    try t.log.expected.turn(.{5});

    // Flinch prevents movement but counts as recharge turn
    try expectEqual(Result.Default, try t.update(move(1), forced));
    try t.expectProbability(2977, 1572864); // (229/256) * (208/256) * (1/39) * (26/256)

    try t.log.expected.move(.{ P1.ident(1), Move.HyperFang, P2.ident(1) });
    t.expected.p2.get(1).hp -= 72;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.cant(.{ P2.ident(1), .Flinch });
    try t.log.expected.turn(.{6});

    // Can prevent movement even without recharge
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(2977, 1572864); // (229/256) * (208/256) * (1/39) * (26/256)

    // (need to artificially recover HP to survive Raticate's Hyper Beam)
    t.actual.p2.get(1).hp = 323;
    t.expected.p2.get(1).hp = 323;

    try t.log.expected.move(.{ P1.ident(1), Move.HyperBeam, P2.ident(1) });
    t.expected.p2.get(1).hp -= 133;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.mustrecharge(.{P1.ident(1)});
    try t.log.expected.move(.{ P2.ident(1), Move.Headbutt, P1.ident(1) });
    t.expected.p1.get(1).hp -= 60;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{7});

    try expectEqual(Result.Default, try t.update(move(3), move(1)));
    // (229/256) * (255/256) * (208/256) * (234/256) * (1/39) ** 2 (77/256)
    try t.expectProbability(4496415, 34359738368);

    const n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ move(1), move(2), move(3) }, choices[0..n]);

    try t.log.expected.move(.{ P1.ident(1), Move.HyperFang, P2.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P1.ident(1)});
    try t.log.expected.move(.{ P2.ident(1), Move.Headbutt, P1.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P2.ident(1)});
    try t.log.expected.turn(.{8});

    // Flinch should clear recharge
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(27, 65536); // (27/256) * (1/256)
    try t.verify();
}

// Move.Growl: AttackDown1
// Move.{TailWhip,Leer}: DefenseDown1
// Move.StringShot: SpeedDown1
// Move.{SandAttack,Smokescreen,Kinesis,Flash}: AccuracyDown1
// Move.Screech: DefenseDown2
test "StatDown effect" {
    // Lowers the target's X stat by Y stage(s).
    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG,
            HIT, HIT,
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG,
            HIT,
        } else .{
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
            HIT, HIT,
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
            HIT,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Ekans, .moves = &.{ .Screech, .Strength } }},
        &.{
            .{ .species = .Caterpie, .moves = &.{ .StringShot, .Tackle } },
            .{ .species = .Gastly, .moves = &.{.NightShade} },
        },
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Strength, P2.ident(1) });
    t.expected.p2.get(1).hp -= 75;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Tackle, P1.ident(1) });
    t.expected.p1.get(1).hp -= 22;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    // (255/256) * (242/256) * (229/256) * (234/256) * (1/39) ** 2
    try t.expectProbability(7065795, 13958643712);

    try t.log.expected.move(.{ P1.ident(1), Move.Screech, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Defense, -2 });
    try t.log.expected.move(.{ P2.ident(1), Move.StringShot, P1.ident(1) });
    try t.log.expected.boost(.{ P1.ident(1), .Speed, -1 });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(3267, 4096); // (216/256) * (242/256)
    try expectEqual(-1, t.actual.p1.active.boosts.spe());
    try expectEqual(-2, t.actual.p2.active.boosts.def());

    try t.log.expected.move(.{ P2.ident(1), Move.Tackle, P1.ident(1) });
    t.expected.p1.get(1).hp -= 22;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Strength, P2.ident(1) });
    t.expected.p2.get(1).hp -= 149;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    // (255/256) * (242/256) * (229/256) * (234/256) * (1/39) ** 2
    try t.expectProbability(7065795, 13958643712);

    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    try t.log.expected.move(.{ P1.ident(1), Move.Screech, P2.ident(2) });
    try t.log.expected.boost(.{ P2.ident(2), .Defense, -2 });
    try t.log.expected.turn(.{5});

    // Type immunity shouldn't matter
    try expectEqual(Result.Default, try t.update(move(1), swtch(2)));
    try t.expectProbability(27, 32); // (216/256)
    try expectEqual(-2, t.actual.p2.active.boosts.def());

    try t.verify();
}

// Move.AuroraBeam: AttackDownChance
// Move.Acid: DefenseDownChance
// Move.{BubbleBeam,Constrict,Bubble}: SpeedDownChance
// Move.Psychic: SpecialDownChance
test "StatDownChance effect" {
    // Has a 33% chance to lower the target's X stat by 1 stage.
    const PROC = comptime ranged(85, 256) - 1;
    const NO_PROC = PROC + 1;

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, NO_PROC, HIT, ~CRIT, MIN_DMG, PROC,
            HIT, ~CRIT, MIN_DMG, NO_PROC, HIT, ~CRIT, MIN_DMG, PROC,
            HIT, ~CRIT, MIN_DMG, NO_PROC, HIT, ~CRIT, MIN_DMG, NO_PROC,
        } else .{
            ~CRIT, MIN_DMG, HIT, NO_PROC, ~CRIT, MIN_DMG, HIT, PROC,
            ~CRIT, MIN_DMG, HIT, NO_PROC, ~CRIT, MIN_DMG, HIT, PROC,
            ~CRIT, MIN_DMG, HIT, NO_PROC, ~CRIT, MIN_DMG, HIT, NO_PROC,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Alakazam, .moves = &.{.Psychic} }},
        &.{.{ .species = .Starmie, .moves = &.{.BubbleBeam} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Psychic, P2.ident(1) });
    try t.log.expected.resisted(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 60;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.BubbleBeam, P1.ident(1) });
    t.expected.p1.get(1).hp -= 57;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.boost(.{ P1.ident(1), .Speed, -1 });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    // (255/256) ** 2 * (196/256) * (199/256) * (1/39) ** 2 * (85/256) * (171/256)
    try t.expectProbability(1024004921625, 11892317766025216);
    try expectEqual(-1, t.actual.p1.active.boosts.spe());

    try t.log.expected.move(.{ P2.ident(1), Move.BubbleBeam, P1.ident(1) });
    t.expected.p1.get(1).hp -= 57;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Psychic, P2.ident(1) });
    try t.log.expected.resisted(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 60;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.boost(.{ P2.ident(1), .SpecialAttack, -1 });
    try t.log.expected.boost(.{ P2.ident(1), .SpecialDefense, -1 });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    // (255/256) ** 2 * (196/256) * (199/256) * (1/39) ** 2 * (85/256) * (171/256)
    try t.expectProbability(1024004921625, 11892317766025216);
    try expectEqual(-1, t.actual.p2.active.boosts.spc());

    try t.log.expected.move(.{ P2.ident(1), Move.BubbleBeam, P1.ident(1) });
    t.expected.p1.get(1).hp -= 39;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Psychic, P2.ident(1) });
    try t.log.expected.resisted(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 91;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    // (255/256) ** 2 * (196/256) * (199/256) * (1/39) ** 2 * (171/256) ** 2
    try t.expectProbability(2060056959975, 11892317766025216);
    try t.verify();
}

// Move.{Meditate,Sharpen}: AttackUp1
// Move.{Harden,Withdraw,DefenseCurl}: DefenseUp1
// Move.Growth: SpecialUp1
// Move.{DoubleTeam,Minimize}: EvasionUp1
// Move.SwordsDance: AttackUp2
// Move.{Barrier,AcidArmor}: DefenseUp2
// Move.Agility: SpeedUp2
// Move.Amnesia: SpecialUp2
test "StatUp effect" {
    // Raises the target's X stat by Y stage(s).
    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG,
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG,
        } else .{
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Scyther, .moves = &.{ .SwordsDance, .Cut } }},
        &.{.{ .species = .Slowbro, .moves = &.{ .Withdraw, .WaterGun } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Cut, P2.ident(1) });
    t.expected.p2.get(1).hp -= 37;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.WaterGun, P1.ident(1) });
    t.expected.p1.get(1).hp -= 54;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    // (242/256) * (255/256) * (204/256) * (241/256) * (1/39) ** 2
    try t.expectProbability(42137645, 90731184128);

    try t.log.expected.move(.{ P1.ident(1), Move.SwordsDance, P1.ident(1) });
    try t.log.expected.boost(.{ P1.ident(1), .Attack, 2 });
    try t.log.expected.move(.{ P2.ident(1), Move.Withdraw, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Defense, 1 });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);
    try expectEqual(2, t.actual.p1.active.boosts.atk());
    try expectEqual(1, t.actual.p2.active.boosts.def());

    try t.log.expected.move(.{ P1.ident(1), Move.Cut, P2.ident(1) });
    t.expected.p2.get(1).hp -= 49;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.WaterGun, P1.ident(1) });
    t.expected.p1.get(1).hp -= 54;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    // (242/256) * (255/256) * (204/256) * (241/256) * (1/39) ** 2
    try t.expectProbability(42137645, 90731184128);
    try t.verify();
}

// Move.{Guillotine,HornDrill,Fissure}
test "OHKO effect" {
    // Deals 65535 damage to the target. Fails if the target's Speed is greater than the user's.
    {
        var t = Test(if (showdown)
            .{ ~HIT, HIT }
        else
            .{ ~CRIT, MIN_DMG, ~HIT, ~CRIT, CRIT, MIN_DMG, HIT, ~CRIT, ~CRIT }).init(
            &.{
                .{ .species = .Kingler, .moves = &.{.Guillotine} },
                .{ .species = .Tauros, .stats = .{}, .moves = &.{.HornDrill} },
            },
            &.{
                .{ .species = .Dugtrio, .moves = &.{.Fissure} },
                .{ .species = .Gengar, .moves = &.{.Dig} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Fissure, P1.ident(1) });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
        try t.log.expected.move(.{ P1.ident(1), Move.Guillotine, P2.ident(1) });
        try t.log.expected.immune(.{ P2.ident(1), .OHKO });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(45, 64);

        try t.log.expected.move(.{ P2.ident(1), Move.Fissure, P1.ident(1) });
        t.expected.p1.get(1).hp = 0;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.ohko(.{});
        try t.log.expected.faint(.{ P1.ident(1), true });

        try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try t.update(move(1), move(1)));
        // Cartridge still randomizes damage for OHKO moves (crit roll is overwritten and spurious)
        // (76/256) * (1/39)
        try if (showdown) t.expectProbability(19, 64) else t.expectProbability(19, 2496);

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(swtch(2), .{}));
        try t.expectProbability(1, 1);

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.move(.{ P1.ident(2), Move.HornDrill, P2.ident(2) });
        try t.log.expected.immune(.{ P2.ident(2), if (showdown) .None else .OHKO });
        try t.log.expected.turn(.{4});

        // Type-immunity trumps OHKO-immunity on Pokémon Showdown
        try expectEqual(Result.Default, try t.update(move(1), swtch(2)));
        try t.expectProbability(1, 1);

        try t.log.expected.move(.{ P2.ident(2), Move.Dig, ID{} });
        try t.log.expected.laststill(.{});
        try t.log.expected.prepare(.{ P2.ident(2), Move.Dig });
        try t.log.expected.move(.{ P1.ident(2), Move.HornDrill, P2.ident(2) });
        if (showdown) {
            try t.log.expected.lastmiss(.{});
            try t.log.expected.miss(.{P1.ident(2)});
        } else {
            try t.log.expected.immune(.{ P2.ident(2), .OHKO });
        }
        try t.log.expected.turn(.{5});

        // Invulnerability trumps immunity on Pokémon Showdown
        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 1);

        try t.verify();
    }

    // Cartridge AdjustDamageForMoveType uses 32-bit multiply/divide before truncating to 16 bits,
    // observable when an OHKO breaks a Substitute, and still rolls accuracy on type-immune foes
    // when the user is faster.
    {
        var t = Test(if (showdown)
            .{ HIT, HIT, HIT }
        else
            .{
                CRIT,  MAX_DMG, HIT,
                CRIT,  MAX_DMG, HIT,
                CRIT,  MAX_DMG, HIT,
                ~CRIT, HIT,
            }).init(
            &.{
                .{ .species = .Tauros, .moves = &.{ .Splash, .Fissure, .HornDrill } },
                .{ .species = .Dugtrio, .moves = &.{.Fissure} },
                .{ .species = .Kingler, .moves = &.{ .Splash, .Guillotine } },
            },
            &.{
                .{ .species = .Pikachu, .moves = &.{ .Substitute, .Splash } },
                .{ .species = .Onix, .moves = &.{ .Substitute, .Splash } },
                .{ .species = .Gengar, .stats = .{}, .moves = &.{.Splash} },
            },
        );
        defer t.deinit();

        // Pikachu sets up Substitute
        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
        try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Substitute });
        t.expected.p2.get(1).hp -= 68;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 1);

        // Non-STAB 2x SE Fissure: (65535 * 20 / 10) & 0xFFFF = 65534
        try t.log.expected.move(.{ P1.ident(1), Move.Fissure, P2.ident(1) });
        if (!showdown) try t.log.expected.supereffective(.{P2.ident(1)});
        try t.log.expected.end(.{ P2.ident(1), .Substitute });
        try t.log.expected.ohko(.{});
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(2), move(2)));
        try if (showdown) t.expectProbability(19, 64) else t.expectProbability(19, 2496);
        try expectEqual(if (showdown) 65535 else 65534, t.battle.actual.state.last_damage);

        // Switch to Dugtrio, Pikachu sets up Substitute again
        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Substitute });
        t.expected.p2.get(1).hp -= 68;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(swtch(2), move(1)));
        try t.expectProbability(1, 1);

        // STAB 2x SE Fissure: ((65535 +% 32767) * 20 / 10) & 0xFFFF = 65532
        try t.log.expected.move(.{ P1.ident(2), Move.Fissure, P2.ident(1) });
        if (!showdown) try t.log.expected.supereffective(.{P2.ident(1)});
        try t.log.expected.end(.{ P2.ident(1), .Substitute });
        try t.log.expected.ohko(.{});
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{5});

        try expectEqual(Result.Default, try t.update(move(1), move(2)));
        try if (showdown) t.expectProbability(19, 64) else t.expectProbability(19, 2496);
        try expectEqual(if (showdown) 65535 else 65532, t.battle.actual.state.last_damage);

        // Switch to Kingler vs Onix
        try t.log.expected.switched(.{ P1.ident(3), t.expected.p1.get(3), t.set(.P1, 3) });
        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.turn(.{6});

        try expectEqual(Result.Default, try t.update(swtch(3), swtch(2)));
        try t.expectProbability(1, 1);

        // Onix sets up Substitute
        try t.log.expected.move(.{ P1.ident(3), Move.Splash, P1.ident(3) });
        try t.log.expected.activate(.{ P1.ident(3), .Splash });
        try t.log.expected.move(.{ P2.ident(2), Move.Substitute, P2.ident(2) });
        try t.log.expected.start(.{ P2.ident(2), .Substitute });
        t.expected.p2.get(2).hp -= 68;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
        try t.log.expected.turn(.{7});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 1);

        // Non-STAB 0.5x NVE Guillotine: (65535 * 5 / 10) = 32767
        try t.log.expected.move(.{ P1.ident(3), Move.Guillotine, P2.ident(2) });
        if (!showdown) try t.log.expected.resisted(.{P2.ident(2)});
        try t.log.expected.end(.{ P2.ident(2), .Substitute });
        try t.log.expected.ohko(.{});
        try t.log.expected.move(.{ P2.ident(2), Move.Splash, P2.ident(2) });
        try t.log.expected.activate(.{ P2.ident(2), .Splash });
        try t.log.expected.turn(.{8});

        try expectEqual(Result.Default, try t.update(move(2), move(2)));
        try if (showdown) t.expectProbability(19, 64) else t.expectProbability(19, 2496);
        try expectEqual(if (showdown) 65535 else 32767, t.battle.actual.state.last_damage);

        // Switch to Tauros vs slower Ghost-type Gengar
        try t.log.expected.switched(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1) });
        try t.log.expected.switched(.{ P2.ident(3), t.expected.p2.get(3), t.set(.P2, 3) });
        try t.log.expected.turn(.{9});

        try expectEqual(Result.Default, try t.update(swtch(2), swtch(3)));
        try t.expectProbability(1, 1);

        // Faster user against type-immune foe still rolls accuracy on cartridge
        try t.log.expected.move(.{ P1.ident(1), Move.HornDrill, P2.ident(3) });
        try t.log.expected.immune(.{ P2.ident(3), .None });
        try t.log.expected.move(.{ P2.ident(3), Move.Splash, P2.ident(3) });
        try t.log.expected.activate(.{ P2.ident(3), .Splash });
        try t.log.expected.turn(.{10});

        try expectEqual(Result.Default, try t.update(move(3), move(1)));
        try t.expectProbability(1, 1);

        try t.verify();
    }
}

// Move.{RazorWind,SolarBeam,SkullBash,SkyAttack}
test "Charge effect" {
    // This attack charges on the first turn and executes on the second.
    const DISABLE_DURATION_2 = comptime ranged(2, 9 - 1) - 1;
    const DISABLE_MOVE_2 = if (showdown) MAX else 1;

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG,
            HIT, DISABLE_MOVE_2, DISABLE_DURATION_2, HIT,
        } else .{
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
            HIT, DISABLE_MOVE_2, DISABLE_DURATION_2, HIT,
        }
    // zig fmt: on
    ).init(
        &.{
            .{ .species = .Wartortle, .moves = &.{ .WaterGun, .SkullBash } },
            .{ .species = .Ivysaur, .moves = &.{.VineWhip} },
        },
        &.{
            .{ .species = .Psyduck, .moves = &.{ .Scratch, .WaterGun, .Disable } },
            .{ .species = .Horsea, .moves = &.{.Bubble} },
        },
    );

    defer t.deinit();

    const pp = t.expected.p1.get(1).pp[1];

    try t.log.expected.move(.{ P1.ident(1), Move.SkullBash, ID{} });
    try t.log.expected.laststill(.{});
    try t.log.expected.prepare(.{ P1.ident(1), Move.SkullBash });
    try t.log.expected.move(.{ P2.ident(1), Move.Scratch, P1.ident(1) });
    t.expected.p1.get(1).hp -= 23;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    try t.expectProbability(19465, 851968); // (255/256) * (229/256) * (1/39)
    try expectEqual(pp, t.actual.p1.active.move(2).pp);

    var n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2), move(3) }, choices[0..n]);

    try t.log.expected.move(.{ P1.ident(1), Move.SkullBash, P2.ident(1), Move.SkullBash });
    t.expected.p2.get(1).hp -= 83;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Scratch, P1.ident(1) });
    t.expected.p1.get(1).hp -= 23;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(forced, move(1)));
    // (255/256) ** 2 * (227/256) * (229/256) * (1/39) ** 2
    try t.expectProbability(375577175, 725849473024);
    try expectEqual(pp - 1, t.actual.p1.active.move(2).pp);

    n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2) }, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2), move(3) }, choices[0..n]);

    try t.log.expected.move(.{ P1.ident(1), Move.SkullBash, ID{} });
    try t.log.expected.laststill(.{});
    try t.log.expected.prepare(.{ P1.ident(1), Move.SkullBash });
    try t.log.expected.move(.{ P2.ident(1), Move.Disable, P1.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .Disable, Move.SkullBash });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(2), move(3)));
    try t.expectProbability(35, 128); // (140/256) * (1/2)
    try expectEqual(pp - 1, t.actual.p1.active.move(2).pp);
    try expectEqual(2, t.actual.p1.active.volatiles.disable_move);

    n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2), move(3) }, choices[0..n]);

    try t.log.expected.cant(.{ P1.ident(1), .Disable, Move.SkullBash });
    try t.log.expected.move(.{ P2.ident(1), Move.Disable, P1.ident(1) });
    if (!showdown) try t.log.expected.fail(.{ P1.ident(1), .None });
    try t.log.expected.turn(.{5});

    try expectEqual(Result.Default, try t.update(forced, move(3)));
    try t.expectProbability(245, 512); // (7/8) * (140/256)
    try expectEqual(pp - 1, t.actual.p1.active.move(2).pp);

    try t.verify();
}

// Move.{Fly,Dig}
test "Fly/Dig effect" {
    // This attack charges on the first turn and executes on the second. On the first turn, the user
    // avoids all attacks other than Bide, Swift, and Transform. If the user is fully paralyzed on
    // the second turn, it continues avoiding attacks until it switches out or successfully executes
    // the second turn of this move or {Fly,Dig}.

    // normal
    {
        var t = Test((if (showdown)
            .{ HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG }
        else
            .{ ~CRIT, MIN_DMG, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT })).init(
            &.{
                .{ .species = .Pidgeot, .moves = &.{ .Fly, .SandAttack } },
                .{ .species = .Metapod, .moves = &.{.Harden} },
            },
            &.{
                .{ .species = .Lickitung, .moves = &.{ .Strength, .Lick } },
                .{ .species = .Bellsprout, .moves = &.{.VineWhip} },
            },
        );
        defer t.deinit();

        const pp = t.expected.p1.get(1).pp[0];

        try t.log.expected.move(.{ P1.ident(1), Move.Fly, ID{} });
        try t.log.expected.laststill(.{});
        try t.log.expected.prepare(.{ P1.ident(1), Move.Fly });
        try t.log.expected.move(.{ P2.ident(1), Move.Strength, P1.ident(1) });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 1);
        try expectEqual(pp, t.actual.p1.active.move(1).pp);

        var n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);
        n = t.battle.actual.choices(.P2, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2) }, choices[0..n]);

        try t.log.expected.move(.{ P1.ident(1), Move.Fly, P2.ident(1), Move.Fly });
        t.expected.p2.get(1).hp -= 79;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Strength, P1.ident(1) });
        t.expected.p1.get(1).hp -= 74;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(forced, move(1)));
        // (242/256) * (255/256) * (211/256) * (241/256) * (1/39) ** 2
        try t.expectProbability(523002535, 1088774209536);
        try expectEqual(pp - 1, t.actual.p1.active.move(1).pp);

        try t.verify();
    }
    // fainting
    {
        var t = Test((if (showdown)
            .{ HIT, HIT, ~CRIT, MIN_DMG }
        else
            .{ HIT, ~CRIT, MIN_DMG, HIT })).init(
            &.{
                .{ .species = .Electrode, .hp = 31, .moves = &.{.Toxic} },
                .{ .species = .Ninetales, .moves = &.{.Dig} },
            },
            &.{
                .{ .species = .Dugtrio, .hp = 31, .moves = &.{.Splash} },
                .{ .species = .Arcanine, .moves = &.{.Splash} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Toxic, P2.ident(1) });
        t.expected.p2.get(1).status = if (showdown) Status.TOX else Status.init(.PSN);
        try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        t.expected.p2.get(1).hp -= 17;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Poison });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(27, 32); // (216/256)

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        if (showdown) t.expected.p2.get(1).status = Status.init(.PSN);
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(swtch(2), swtch(2)));
        try t.expectProbability(1, 1);

        try t.log.expected.move(.{ P1.ident(2), Move.Dig, ID{} });
        try t.log.expected.laststill(.{});
        try t.log.expected.prepare(.{ P1.ident(2), Move.Dig });
        try t.log.expected.move(.{ P2.ident(2), Move.Splash, P2.ident(2) });
        try t.log.expected.activate(.{ P2.ident(2), .Splash });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 1);

        try t.log.expected.switched(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1) });
        t.expected.p2.get(1).hp = 0;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Poison });
        try t.log.expected.faint(.{ P2.ident(1), true });

        try expectEqual(Result{ .p1 = .Pass, .p2 = .Switch }, try t.update(forced, swtch(2)));
        try t.expectProbability(1, 1);

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.turn(.{5});

        try expectEqual(Result.Default, try t.update(.{}, swtch(2)));
        try t.expectProbability(1, 1);

        try t.log.expected.move(.{ P1.ident(2), Move.Dig, P2.ident(2), Move.Dig });
        try t.log.expected.supereffective(.{P2.ident(2)});
        t.expected.p2.get(2).hp -= 141;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
        try t.log.expected.move(.{ P2.ident(2), Move.Splash, P2.ident(2) });
        try t.log.expected.activate(.{ P2.ident(2), .Splash });
        try t.log.expected.turn(.{6});

        try expectEqual(Result.Default, try t.update(forced, move(1)));
        try t.expectProbability(8755, 425984); // (255/256) * (206/256) * (1/39)
        try t.verify();
    }
}

// Move.{Whirlwind,Roar,Teleport}
test "SwitchAndTeleport effect" {
    // No competitive use.
    var t = Test(if (showdown) .{ HIT, ~HIT } else .{}).init(
        &.{.{ .species = .Abra, .moves = &.{.Teleport} }},
        &.{.{ .species = .Pidgey, .moves = &.{.Whirlwind} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Teleport, P1.ident(1) });
    if (!showdown) {
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.laststill(.{});
    }
    try t.log.expected.move(.{ P2.ident(1), Move.Whirlwind, P1.ident(1) });
    if (!showdown) {
        try t.log.expected.fail(.{ P2.ident(1), .None });
        try t.log.expected.laststill(.{});
    }
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try if (showdown) t.expectProbability(27, 32) else t.expectProbability(1, 1);

    try t.log.expected.move(.{ P1.ident(1), Move.Teleport, P1.ident(1) });
    if (!showdown) {
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.laststill(.{});
    }
    try t.log.expected.move(.{ P2.ident(1), Move.Whirlwind, P1.ident(1) });
    if (showdown) {
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
    } else {
        try t.log.expected.fail(.{ P2.ident(1), .None });
        try t.log.expected.laststill(.{});
    }
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try if (showdown) t.expectProbability(5, 32) else t.expectProbability(1, 1);

    try t.verify();
}

// Move.Splash
test "Splash effect" {
    // No competitive use.
    var t = Test(.{}).init(
        &.{.{ .species = .Gyarados, .moves = &.{.Splash} }},
        &.{.{ .species = .Magikarp, .moves = &.{.Splash} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);
    try t.verify();
}

// Move.{Bind,Wrap,FireSpin,Clamp}
test "Binding effect" {
    // The user spends two to five turns using this move. Has a 3/8 chance to last two or three
    // turns, and a 1/8 chance to last four or five turns. The damage calculated for the first turn
    // is used for every other turn. The user cannot select a move and the target cannot execute a
    // move during the effect, but both may switch out. If the user switches out, the target remains
    // unable to execute a move during that turn. If the target switches out, the user uses this
    // move again automatically, and if it had 0 PP at the time, it becomes 63. If the user or the
    // target switch out, or the user is prevented from moving, the effect ends. This move can
    // prevent the target from moving even if it has type immunity, but will not deal damage.
    const MIN_WRAP = MIN;
    const MAX_WRAP = MAX;
    const PAR_CAN = MAX;
    const PAR_CANT = MIN;

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, MIN_WRAP,
            HIT, ~CRIT, MAX_DMG, MIN_WRAP,
            HIT,
            PAR_CAN, HIT, MAX_WRAP, PAR_CAN,
            PAR_CANT, PAR_CAN,
            HIT, MIN_WRAP,
        } else .{
            MIN_WRAP, ~CRIT, MIN_DMG, HIT,
            MIN_WRAP, ~CRIT, MAX_DMG, HIT,
            HIT,
            PAR_CAN, MAX_WRAP, MAX_WRAP, ~CRIT, HIT, PAR_CAN,
            PAR_CANT, PAR_CAN, ~CRIT,
            MIN_WRAP, ~CRIT, HIT,
        }
    // zig fmt: on
    ).init(
        &.{
            .{ .species = .Dragonite, .moves = &.{ .Wrap, .Agility } },
            .{ .species = .Moltres, .moves = &.{ .FireSpin, .FireBlast } },
        },
        &.{
            .{ .species = .Cloyster, .moves = &.{ .Clamp, .Surf } },
            .{ .species = .Tangela, .moves = &.{ .Bind, .StunSpore } },
            .{ .species = .Gengar, .moves = &.{ .Splash, .NightShade } },
        },
    );
    defer t.deinit();

    const pp = t.expected.p1.get(1).pp[0];

    try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(1) });
    t.expected.p2.get(1).hp -= 10;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.cant(.{ P2.ident(1), .Bound });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(243, 13312); // (216/256) * (216/256) * (1/39)
    try expectEqual(pp - 1, t.actual.p1.active.move(1).pp);

    const p1_choices = &[_]Choice{ swtch(2), forced };
    const all_choices = &[_]Choice{ swtch(2), swtch(3), move(1), move(2) };
    const p2_choices = &[_]Choice{ swtch(2), swtch(3), forced };

    var n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, p1_choices, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, p2_choices, choices[0..n]);

    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(2) });
    t.expected.p2.get(2).hp -= 15;
    try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(forced, swtch(2)));
    try t.expectProbability(243, 13312); // (216/256) * (216/256) * (1/39)
    try expectEqual(pp - 2, t.actual.p1.active.move(1).pp);

    n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, p1_choices, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, p2_choices, choices[0..n]);

    try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(2), Move.Wrap });
    t.expected.p2.get(2).hp -= 15;
    try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
    if (!showdown) try t.log.expected.cant(.{ P2.ident(2), .Bound });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(forced, forced));
    try t.expectProbability(3, 8);

    n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2) }, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, all_choices, choices[0..n]);

    try t.log.expected.move(.{ P1.ident(1), Move.Agility, P1.ident(1) });
    try t.log.expected.boost(.{ P1.ident(1), .Speed, 2 });
    try t.log.expected.move(.{ P2.ident(2), Move.StunSpore, P1.ident(1) });
    t.expected.p1.get(1).status = Status.init(.PAR);
    try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
    try t.log.expected.turn(.{5});

    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    try t.expectProbability(191, 256);
    try expectEqual(t.expected.p1.get(1).status, t.actual.p1.get(1).status);

    n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2) }, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, all_choices, choices[0..n]);

    try t.log.expected.switched(.{ P2.ident(3), t.expected.p2.get(3), t.set(.P2, 3) });
    try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(3) });
    if (showdown) {
        try t.log.expected.damage(.{ P2.ident(3), t.expected.p2.get(3), t.set(.P2, 3), .None });
    } else {
        try t.log.expected.immune(.{ P2.ident(3), .None });
    }
    try t.log.expected.turn(.{6});

    try expectEqual(Result.Default, try t.update(move(1), swtch(3)));
    try t.expectProbability(5211, 8192); // (193/256) * (216/256)

    n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, p1_choices, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, p2_choices, choices[0..n]);

    if (!showdown) try t.log.expected.cant(.{ P2.ident(3), .Bound });
    try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(3), Move.Wrap });
    if (showdown) try t.log.expected.damage(.{
        P2.ident(3),
        t.expected.p2.get(3),
        t.set(.P2, 3),
        .None,
    });
    try t.log.expected.turn(.{7});

    try expectEqual(Result.Default, try t.update(forced, forced));
    try t.expectProbability(965, 2048); // (193/256) * (5/8)

    n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, p1_choices, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, p2_choices, choices[0..n]);

    if (!showdown) try t.log.expected.cant(.{ P2.ident(3), .Bound });
    try t.log.expected.cant(.{ P1.ident(1), .Paralysis });
    try t.log.expected.turn(.{8});

    try expectEqual(Result.Default, try t.update(forced, forced));
    try t.expectProbability(63, 256);

    n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2) }, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, all_choices, choices[0..n]);

    try t.log.expected.move(.{ P2.ident(3), Move.Splash, P2.ident(3) });
    try t.log.expected.activate(.{ P2.ident(3), .Splash });
    try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(3) });
    if (showdown) {
        try t.log.expected.damage(.{ P2.ident(3), t.expected.p2.get(3), t.set(.P2, 3), .None });
    } else {
        try t.log.expected.immune(.{ P2.ident(3), .None });
    }
    try t.log.expected.turn(.{9});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(5211, 8192); // (193/256) * (216/256)

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.turn(.{10});

    try expectEqual(Result.Default, try t.update(swtch(2), forced));
    try t.expectProbability(1, 1);
    try t.verify();
}

// Move.{JumpKick,HighJumpKick}
test "JumpKick effect" {
    // If this attack misses the target, the user takes 1 HP of crash damage. If the user has a
    // substitute, the crash damage is dealt to the target's substitute if it has one, otherwise no
    // crash damage is dealt.
    // zig fmt: off
    var t = Test(
        if (showdown) .{
            ~HIT, HIT, CRIT, MAX_DMG, ~HIT, ~HIT,
        } else .{
            ~CRIT, MIN_DMG, ~HIT, CRIT, MAX_DMG, HIT, ~CRIT, MIN_DMG, ~HIT, ~CRIT, MIN_DMG, ~HIT,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Hitmonlee, .moves = &.{ .JumpKick, .Substitute } }},
        &.{.{ .species = .Hitmonlee, .level = 99, .moves = &.{ .HighJumpKick, .Substitute } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Substitute, P1.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .Substitute });
    t.expected.p1.get(1).hp -= 75;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Substitute });
    t.expected.p2.get(1).hp -= 75;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    try t.expectProbability(1, 1);

    try t.log.expected.move(.{ P1.ident(1), Move.JumpKick, P2.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P1.ident(1)});
    try t.log.expected.activate(.{ P2.ident(1), .Substitute });
    try t.log.expected.move(.{ P2.ident(1), Move.HighJumpKick, P1.ident(1) });
    try t.log.expected.crit(.{P1.ident(1)});
    try t.log.expected.end(.{ P1.ident(1), .Substitute });
    try t.log.expected.turn(.{3});

    // Jump Kick causes crash damage to the opponent's sub if both Pokémon have one
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(68929, 327155712); // (14/256) * (229/256) * (43/256) * (1/39)

    try t.log.expected.move(.{ P1.ident(1), Move.JumpKick, P2.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P1.ident(1)});
    t.expected.p1.get(1).hp -= 1;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.HighJumpKick, P1.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P2.ident(1)});
    try t.log.expected.turn(.{4});

    // Jump Kick causes 1 HP crash damage unless only the user who crashed has a Substitute
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(189, 32768); // (14/256) * (27/256)
    try t.verify();
}

// Move.{TakeDown,DoubleEdge,Submission}
test "Recoil effect" {
    // If the target lost HP, the user takes recoil damage equal to 1/4 the HP lost by the target,
    // rounded down, but not less than 1 HP. If this move breaks the target's substitute, the user
    // does not take any recoil damage.
    var t = Test(if (showdown)
        .{ HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MAX_DMG, HIT, ~CRIT, MIN_DMG }
    else
        .{ ~CRIT, MIN_DMG, HIT, ~CRIT, MAX_DMG, HIT, ~CRIT, MIN_DMG, HIT }).init(
        &.{
            .{ .species = .Slowpoke, .hp = 1, .moves = &.{.Splash} },
            .{ .species = .Rhydon, .moves = &.{ .TakeDown, .Splash } },
        },
        &.{.{ .species = .Tauros, .moves = &.{ .DoubleEdge, .Substitute } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.DoubleEdge, P1.ident(1) });
    t.expected.p1.get(1).hp -= 1;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    t.expected.p2.get(1).hp -= 1;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Recoil });
    try t.log.expected.faint(.{ P1.ident(1), true });

    // Recoil inflicts at least 1 HP
    try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try t.update(move(1), move(1)));
    try t.expectProbability(17085, 851968); // (255/256) * (201/256) * (1/39)

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(swtch(2), .{}));
    try t.expectProbability(1, 1);

    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Substitute });
    t.expected.p2.get(1).hp -= 88;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P1.ident(2), Move.TakeDown, P2.ident(1) });
    try t.log.expected.end(.{ P2.ident(1), .Substitute });
    try t.log.expected.turn(.{3});

    // Deals no damage if the move breaks the target's Substitute
    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    try t.expectProbability(531, 26624); // (216/256) * (236/256) * (1/39)

    try t.log.expected.move(.{ P2.ident(1), Move.DoubleEdge, P1.ident(2) });
    try t.log.expected.resisted(.{P1.ident(2)});
    t.expected.p1.get(2).hp -= 48;
    try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
    t.expected.p2.get(1).hp -= 12;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Recoil });
    try t.log.expected.move(.{ P1.ident(2), Move.Splash, P1.ident(2) });
    try t.log.expected.activate(.{ P1.ident(2), .Splash });
    try t.log.expected.turn(.{4});

    // Inflicts 1/4 of damage dealt to user as recoil
    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    try t.expectProbability(17085, 851968); // (255/256) * (201/256) * (1/39)
    try t.verify();
}

// Move.Struggle
test "Struggle effect" {
    // Deals Normal-type damage. If this move was successful, the user takes damage equal to 1/2 the
    // HP lost by the target, rounded down, but not less than 1 HP. This move is automatically used
    // if none of the user's known moves can be selected.
    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG,
        } else .{
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
        }
    // zig fmt: on
    ).init(
        &.{
            .{ .species = .Abra, .hp = 64, .moves = &.{ .Substitute, .Splash } },
            .{ .species = .Golem, .moves = &.{.Harden} },
        },
        &.{.{ .species = .Arcanine, .moves = &.{.Splash} }},
    );
    defer t.deinit();

    t.actual.p2.get(1).pp[0] = 1;

    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.move(.{ P1.ident(1), Move.Substitute, P1.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .Substitute });
    t.expected.p1.get(1).hp -= 63;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{2});

    // Struggle only becomes an option if the user has no PP left
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);
    try expectEqual(0, t.actual.p2.get(1).pp[0]);
    const n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{move(0)}, choices[0..n]);

    try t.log.expected.move(.{ P2.ident(1), Move.Struggle, P1.ident(1) });
    try t.log.expected.end(.{ P1.ident(1), .Substitute });
    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.turn(.{3});

    // Deals no recoil damage if the move breaks the target's Substitute
    try expectEqual(Result.Default, try t.update(move(2), move(0)));
    try t.expectProbability(17765, 851968); // (255/256) * (209/256) * (1/39)

    try t.log.expected.move(.{ P2.ident(1), Move.Struggle, P1.ident(1) });
    t.expected.p1.get(1).hp -= 1;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    t.expected.p2.get(1).hp -= 1;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Recoil });
    try t.log.expected.faint(.{ P1.ident(1), true });

    // Struggle recoil inflicts at least 1 HP
    try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try t.update(move(2), move(0)));
    try t.expectProbability(17765, 851968); // (255/256) * (209/256) * (1/39)

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(swtch(2), .{}));
    try t.expectProbability(1, 1);

    try t.log.expected.move(.{ P2.ident(1), Move.Struggle, P1.ident(2) });
    try t.log.expected.resisted(.{P1.ident(2)});
    t.expected.p1.get(2).hp -= 16;
    try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
    t.expected.p2.get(1).hp -= 8;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Recoil });
    try t.log.expected.move(.{ P1.ident(2), Move.Harden, P1.ident(2) });
    try t.log.expected.boost(.{ P1.ident(2), .Defense, 1 });
    try t.log.expected.turn(.{5});

    // Respects type effectiveness and inflicts 1/2 of damage dealt to user as recoil
    try expectEqual(Result.Default, try t.update(move(1), move(0)));
    try t.expectProbability(17765, 851968); // (255/256) * (209/256) * (1/39)
    try t.verify();
}

// Move.{Thrash,PetalDance}
test "Thrashing effect" {
    // Whether or not this move is successful, the user spends three or four turns locked into this
    // move and becomes confused immediately after its move on the last turn of the effect, even if
    // it is already confused. If the user is prevented from moving, the effect ends without causing
    // confusion. During the effect, this move's accuracy is overwritten every turn with the current
    // calculated accuracy including stat stage changes, but not to less than 1/256 or more than
    // 255/256.
    const THRASH_3 = if (showdown) comptime ranged(1, 4 - 2) - 1 else MIN;
    const CFZ_5 = if (showdown) MAX else 3;

    // normal
    if (pkmn.options.miss) {
        const CFZ_CAN = if (showdown) comptime ranged(128, 256) - 1 else MIN;
        const PAR_CAN = MAX;
        const PAR_CANT = MIN;
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                THRASH_3, HIT, ~CRIT, MIN_DMG, HIT, CFZ_5,
                CFZ_CAN, ~HIT, THRASH_3, ~HIT,
                CFZ_CAN, CFZ_5, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG,
                CFZ_CAN, HIT, PAR_CANT,
                CFZ_CAN, HIT, PAR_CAN, THRASH_3, HIT, ~CRIT, MAX_DMG,
            } else .{
                THRASH_3, ~CRIT, MIN_DMG, HIT, HIT, CFZ_5,
                CFZ_CAN, ~CRIT, MIN_DMG, ~HIT, THRASH_3, ~CRIT, MIN_DMG, ~HIT,
                CFZ_CAN, CFZ_5, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
                CFZ_CAN, HIT, PAR_CANT,
                CFZ_CAN, PAR_CAN, THRASH_3, ~CRIT, MAX_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{
                .{ .species = .Nidoking, .moves = &.{ .Thrash, .ThunderWave } },
                .{ .species = .Nidoqueen, .moves = &.{.PoisonSting} },
            },
            &.{
                .{ .species = .Vileplume, .moves = &.{ .PetalDance, .ConfuseRay } },
                .{ .species = .Victreebel, .moves = &.{.RazorLeaf} },
            },
        );
        defer t.deinit();

        const pp = t.expected.p1.get(1).pp[0];

        try t.log.expected.move(.{ P1.ident(1), Move.Thrash, P2.ident(1) });
        t.expected.p2.get(1).hp -= 68;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.ConfuseRay, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Confusion });
        try t.log.expected.turn(.{2});

        // Thrashing locks user in for 3-4 turns
        try expectEqual(Result.Default, try t.update(move(1), move(2)));
        try t.expectProbability(2319225, 109051904); // (255/256) ** 2 * (214/256) * (1/39)
        try expectEqual(pp - 1, t.actual.p1.active.move(1).pp);
        try expect(t.actual.p1.active.volatiles.Confusion);
        try expectEqual(5, t.actual.p1.active.volatiles.confusion);

        var n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);
        n = t.battle.actual.choices(.P2, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2) }, choices[0..n]);

        try t.log.expected.activate(.{ P1.ident(1), .Confusion });
        try t.log.expected.move(.{ P1.ident(1), Move.Thrash, P2.ident(1), Move.Thrash });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P1.ident(1)});
        try t.log.expected.move(.{ P2.ident(1), Move.PetalDance, P1.ident(1) });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
        try t.log.expected.turn(.{3});

        // Thrashing locks you in whether you hit or not
        try expectEqual(Result.Default, try t.update(forced, move(1)));
        try t.expectProbability(1, 131072); // (1/256) * (1/256)
        try expectEqual(pp - 1, t.actual.p1.active.move(1).pp);
        try expect(t.actual.p1.active.volatiles.Confusion);
        try expectEqual(4, t.actual.p1.active.volatiles.confusion);

        n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);
        n = t.battle.actual.choices(.P2, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);

        try t.log.expected.activate(.{ P1.ident(1), .Confusion });
        try t.log.expected.move(.{ P1.ident(1), Move.Thrash, P2.ident(1), Move.Thrash });
        try t.log.expected.start(.{ P1.ident(1), .ConfusionSilent });
        t.expected.p2.get(1).hp -= 68;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.PetalDance, P1.ident(1), Move.PetalDance });
        t.expected.p1.get(1).hp -= 91;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{4});

        // Thrashing confuses you even if already confused
        try expectEqual(Result.Default, try t.update(forced, forced));
        // (3/4) * (1/2) ** 2 * (255/256) ** 2 * (214/256) * (231/256) * (1/39) ** 2
        try t.expectProbability(535740975, 5806795784192);
        try expectEqual(pp - 1, t.actual.p1.active.move(1).pp);
        try expect(t.actual.p1.active.volatiles.Confusion);
        try expectEqual(5, t.actual.p1.active.volatiles.confusion);

        n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2) }, choices[0..n]);
        n = t.battle.actual.choices(.P2, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);

        try t.log.expected.activate(.{ P1.ident(1), .Confusion });
        try t.log.expected.move(.{ P1.ident(1), Move.ThunderWave, P2.ident(1) });
        t.expected.p2.get(1).status = Status.init(.PAR);
        try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
        try t.log.expected.cant(.{ P2.ident(1), .Paralysis });
        try t.log.expected.turn(.{5});

        // Thrashing doesn't confuse you if the user is prevented from moving
        try expectEqual(Result.Default, try t.update(move(2), forced));
        try t.expectProbability(16065, 131072); // (1/2) * (255/256) * (63/256)
        try expect(!t.actual.p2.active.volatiles.Confusion);

        n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2) }, choices[0..n]);
        n = t.battle.actual.choices(.P2, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2) }, choices[0..n]);

        try t.log.expected.activate(.{ P1.ident(1), .Confusion });
        try t.log.expected.move(.{ P1.ident(1), Move.ThunderWave, P2.ident(1) });
        try t.log.expected.fail(.{ P2.ident(1), .Paralysis });
        try t.log.expected.move(.{ P2.ident(1), Move.PetalDance, P1.ident(1) });
        t.expected.p1.get(1).hp -= 108;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{6});

        try expectEqual(Result.Default, try t.update(move(2), move(1)));

        if (showdown) {
            // (3/4) * (193/256) * (1/2) * (255/256) ** 2 * (231/256) * (1/39)
            try t.expectProbability(2899009575, 446676598784);
        } else {
            // (3/4) * (193/256) * (1/2) * (255/256) * (231/256) * (1/39)
            try t.expectProbability(11368665, 1744830464);
        }

        try t.verify();
    }
    // immune
    {
        var t = Test((if (showdown)
            .{ THRASH_3, HIT, ~CRIT, MIN_DMG, CFZ_5 }
        else
            .{ THRASH_3, ~CRIT, MIN_DMG, HIT, ~CRIT, HIT, CFZ_5, ~CRIT, HIT })).init(
            &.{.{ .species = .Mankey, .moves = &.{ .Thrash, .Scratch } }},
            &.{
                .{ .species = .Scyther, .moves = &.{.Cut} },
                .{ .species = .Goldeen, .moves = &.{.WaterGun} },
                .{ .species = .Gastly, .moves = &.{.Splash} },
            },
        );
        defer t.deinit();

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.move(.{ P1.ident(1), Move.Thrash, P2.ident(2) });
        t.expected.p2.get(2).hp -= 77;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), swtch(2)));
        try t.expectProbability(1445, 65536); // (255/256) * (221/256) * (1/39)

        try t.log.expected.switched(.{ P2.ident(3), t.expected.p2.get(3), t.set(.P2, 3) });
        try t.log.expected.move(.{ P1.ident(1), Move.Thrash, P2.ident(3), Move.Thrash });
        try t.log.expected.immune(.{ P2.ident(3), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(forced, swtch(3)));
        try t.expectProbability(1, 1);

        try t.log.expected.move(.{ P2.ident(3), Move.Splash, P2.ident(3) });
        try t.log.expected.activate(.{ P2.ident(3), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.Thrash, P2.ident(3), Move.Thrash });
        try t.log.expected.start(.{ P1.ident(1), .ConfusionSilent });
        try t.log.expected.immune(.{ P2.ident(3), .None });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(forced, move(1)));
        try t.expectProbability(1, 2);
        try expect(t.actual.p1.active.volatiles.Confusion);
        try expectEqual(5, t.actual.p1.active.volatiles.confusion);

        try t.verify();
    }
}

// Move.{SonicBoom,DragonRage}
test "FixedDamage effect" {
    // Deals X HP of damage to the target. This move ignores type immunity.
    var t = Test(.{ HIT, HIT, HIT }).init(
        &.{.{ .species = .Voltorb, .moves = &.{.SonicBoom} }},
        &.{
            .{ .species = .Dratini, .moves = &.{.DragonRage} },
            .{ .species = .Gastly, .moves = &.{.NightShade} },
        },
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.SonicBoom, P2.ident(1) });
    t.expected.p2.get(1).hp -= 20;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.DragonRage, P1.ident(1) });
    t.expected.p1.get(1).hp -= 40;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(58395, 65536); // (255/256) * (229/256)

    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    try t.log.expected.move(.{ P1.ident(1), Move.SonicBoom, P2.ident(2) });
    t.expected.p2.get(2).hp -= 20;
    try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(1), swtch(2)));
    try t.expectProbability(229, 256);
    try t.verify();
}

// Move.{SeismicToss,NightShade}
test "LevelDamage effect" {
    // Deals damage to the target equal to the user's level. This move ignores type immunity.
    var t = Test(.{ HIT, HIT }).init(
        &.{.{ .species = .Gastly, .level = 22, .moves = &.{.NightShade} }},
        &.{.{ .species = .Clefairy, .level = 16, .moves = &.{.SeismicToss} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.NightShade, P2.ident(1) });
    t.expected.p2.get(1).hp -= 22;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.SeismicToss, P1.ident(1) });
    t.expected.p1.get(1).hp -= 16;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(65025, 65536); // (255/256) ** 2
    try t.verify();
}

// Move.Psywave
test "Psywave effect" {
    // Deals damage to the target equal to a random number from 1 to (user's level * 1.5 - 1),
    // rounded down, but not less than 1 HP.
    var t = Test((if (showdown)
        .{ HIT, MAX_DMG, HIT, MIN_DMG }
    else if (!desyncs)
        .{ HIT, 88, 87, HIT, 255, 0, 1 }
    else
        .{ HIT, 88, 87, HIT, 255, 0 })).init(
        &.{.{ .species = .Gengar, .level = 59, .moves = &.{.Psywave} }},
        &.{.{ .species = .Clefable, .level = 42, .moves = &.{.Psywave} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Psywave, P2.ident(1) });
    t.expected.p2.get(1).hp -= 87;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Psywave, P1.ident(1) });

    // https://pkmn.cc/bulba-glitch-1#Psywave_desynchronization
    // https://glitchcity.wiki/Psywave_desync_glitch
    const result = if (!desyncs) Result.Default else Result.Error;
    if (!desyncs) {
        t.expected.p1.get(1).hp -= 1;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{2});
    }

    try expectEqual(result, try t.update(move(1), move(1)));
    // (204/256) ** 2 * (1/87) * (1/62) vs. (204/256) ** 2 * (1/88) * (1/63)
    try if (!desyncs)
        t.expectProbability(867, 7364608)
    else
        t.expectProbability(289, 2523136);
    try t.verify();
}

// Move.SuperFang
test "SuperFang effect" {
    // Deals damage to the target equal to half of its current HP, rounded down, but not less than 1
    // HP. This move ignores type immunity.
    var t = Test((if (showdown)
        .{ HIT, HIT, HIT }
    else
        .{ HIT, HIT, ~CRIT, MIN_DMG, HIT })).init(
        &.{
            .{ .species = .Raticate, .hp = 1, .moves = &.{.SuperFang} },
            .{ .species = .Haunter, .moves = &.{.DreamEater} },
        },
        &.{.{ .species = .Rattata, .moves = &.{.SuperFang} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.SuperFang, P2.ident(1) });
    t.expected.p2.get(1).hp -= 131;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.SuperFang, P1.ident(1) });
    t.expected.p1.get(1).hp -= 1;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.faint(.{ P1.ident(1), true });

    try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try t.update(move(1), move(1)));
    try t.expectProbability(52441, 65536); // (229/256) ** 2

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(swtch(2), .{}));
    try t.expectProbability(1, 1);

    try t.log.expected.move(.{ P1.ident(2), Move.DreamEater, P2.ident(1) });
    try t.log.expected.immune(.{ P2.ident(1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.SuperFang, P1.ident(2) });
    t.expected.p1.get(2).hp -= 146;
    try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(229, 256);
    try t.verify();
}

// Move.Disable
test "Disable effect" {
    // For 0 to 7 turns, one of the target's known moves that has at least 1 PP remaining becomes
    // disabled, at random. Fails if one of the target's moves is already disabled, or if none of
    // the target's moves have PP remaining. If any Pokemon uses Haze, this effect ends. Whether or
    // not this move was successful, it counts as a hit for the purposes of the opponent's use of
    // Rage.
    {
        const NO_FRZ = comptime ranged(26, 256);
        const DISABLE_DURATION_1 = MIN;
        const DISABLE_DURATION_5 = comptime ranged(5, 9 - 1) - 1;
        const DISABLE_MOVE_1 = if (showdown) comptime ranged(1, 4) - 1 else 0;
        // Note move "2: here is actually the 3rd slot (Rest) because slot 2 gets set to 0 PP
        const DISABLE_MOVE_2 = if (showdown) comptime ranged(2, 4) - 1 else 2;
        const DISABLE_MOVE_4 = if (showdown) MAX else 3;

        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, DISABLE_MOVE_1, DISABLE_DURATION_1, HIT, ~CRIT, MIN_DMG,
                HIT, DISABLE_MOVE_2, DISABLE_DURATION_5, HIT, ~CRIT, MIN_DMG,
                HIT, DISABLE_MOVE_4, DISABLE_DURATION_5,
                HIT, HIT, ~CRIT, MIN_DMG,
                HIT, ~CRIT, MIN_DMG,
                HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, NO_FRZ,
            } else .{
                HIT, DISABLE_MOVE_1, DISABLE_DURATION_1, ~CRIT, MIN_DMG, HIT,
                HIT, DISABLE_MOVE_2, DISABLE_DURATION_5, ~CRIT, MIN_DMG, HIT,
                HIT, DISABLE_MOVE_4, DISABLE_DURATION_5,
                HIT, ~CRIT, MIN_DMG, HIT,
                ~CRIT, MIN_DMG, HIT,
                ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, NO_FRZ,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Golduck, .moves = &.{ .Disable, .WaterGun } }},
            &.{
                .{ .species = .Vaporeon, .moves = &.{ .WaterGun, .Haze, .Rest, .Blizzard } },
                .{ .species = .Flareon, .moves = &.{.Flamethrower} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Disable, Move.WaterGun });
        try t.log.expected.end(.{ P2.ident(1), .Disable });
        try t.log.expected.move(.{ P2.ident(1), Move.WaterGun, P1.ident(1) });
        try t.log.expected.resisted(.{P1.ident(1)});
        t.expected.p1.get(1).hp -= 27;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{2});

        // Disable can end immediately
        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        // (140/256) * (255/256) * (1/4) * (1/8) * (224/256) * (1/39)
        try t.expectProbability(20825, 54525952);
        try expectEqual(0, t.actual.p2.active.volatiles.disable_move);
        try expectEqual(Move.None, t.actual.p2.active.disabled);

        var n = t.battle.actual.choices(.P2, .Move, &choices);
        try expectEqualSlices(
            Choice,
            &[_]Choice{ swtch(2), move(1), move(2), move(3), move(4) },
            choices[0..n],
        );

        try t.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Disable, Move.Rest });
        try t.log.expected.move(.{ P2.ident(1), Move.WaterGun, P1.ident(1) });
        try t.log.expected.resisted(.{P1.ident(1)});
        t.expected.p1.get(1).hp -= 27;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{3});

        // Should skip over moves which are already out of PP
        t.actual.p2.active.move(2).pp = 0;
        t.actual.p2.get(1).pp[1] = 0;
        if (desyncs) t.battle.actual.desync(.P2).active_pp[1] = 0;

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        //  (140/256) * (255/256) * (1/3) * (7/8) * (224/256) * (1/39)
        try t.expectProbability(145775, 40894464);

        n = t.battle.actual.choices(.P2, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(4) }, choices[0..n]);

        t.actual.p2.active.volatiles.disable_duration = 0;
        t.actual.p2.active.volatiles.disable_move = 0;
        t.actual.p2.active.disabled = .None;
        t.actual.p2.active.move(2).pp = 1;
        t.actual.p2.get(1).pp[1] = 1;
        if (desyncs) t.battle.actual.desync(.P2).active_pp[1] = 1;

        try t.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Disable, Move.Blizzard });
        try t.log.expected.cant(.{ P2.ident(1), .Disable, Move.Blizzard });
        try t.log.expected.turn(.{4});

        // Can be disabled for many turns
        try expectEqual(Result.Default, try t.update(move(1), move(4)));
        try t.expectProbability(245, 2048); // (140/256) * (1/4) * (7/8)
        try expectEqual(4, t.actual.p2.active.volatiles.disable_duration);

        n = t.battle.actual.choices(.P2, .Move, &choices);
        try expectEqualSlices(
            Choice,
            &[_]Choice{ swtch(2), move(1), move(2), move(3) },
            choices[0..n],
        );

        try t.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
        if (!showdown) try t.log.expected.fail(.{ P2.ident(1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.WaterGun, P1.ident(1) });
        try t.log.expected.resisted(.{P1.ident(1)});
        t.expected.p1.get(1).hp -= 27;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{5});

        // Disable fails if a move is already disabled
        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        // (140/256) * (255/256) * (6/7) * (224/256) * (1/39)
        try t.expectProbability(8925, 851968);
        try expectEqual(3, t.actual.p2.active.volatiles.disable_duration);

        n = t.battle.actual.choices(.P2, .Move, &choices);
        try expectEqualSlices(
            Choice,
            &[_]Choice{ swtch(2), move(1), move(2), move(3) },
            choices[0..n],
        );

        try t.log.expected.move(.{ P1.ident(1), Move.WaterGun, P2.ident(1) });
        try t.log.expected.resisted(.{P2.ident(1)});
        t.expected.p2.get(1).hp -= 17;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Haze, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Haze });
        try t.log.expected.clearallboost(.{});
        try t.log.expected.end(.{ P2.ident(1), .DisableSilent });
        try t.log.expected.turn(.{6});

        // Haze clears disable
        try expectEqual(Result.Default, try t.update(move(2), move(2)));
        try t.expectProbability(45475, 2555904); //  (255/256) * (214/256) * (1/39) * (5/6)
        try expectEqual(0, t.actual.p2.active.volatiles.disable_move);
        try expectEqual(Move.None, t.actual.p2.active.disabled);

        n = t.battle.actual.choices(.P2, .Move, &choices);
        try expectEqualSlices(
            Choice,
            &[_]Choice{ swtch(2), move(1), move(3), move(4) },
            choices[0..n],
        );

        try t.log.expected.move(.{ P1.ident(1), Move.WaterGun, P2.ident(1) });
        try t.log.expected.resisted(.{P2.ident(1)});
        t.expected.p2.get(1).hp -= 17;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Blizzard, P1.ident(1) });
        try t.log.expected.resisted(.{P1.ident(1)});
        t.expected.p1.get(1).hp -= 53;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{7});

        try expectEqual(Result.Default, try t.update(move(2), move(4)));
        // (255/256) *(229/256) * (214/256) * (224/256) * (1/39) ** 2 * (230/256)
        try t.expectProbability(1676617775, 4355096838144);

        try t.verify();
    }
    // Disable fails when all target moves have 0 PP, but cartridge still rolls until a
    // non-empty move slot is found before checking total PP
    {
        var t2 = Test(if (showdown)
            .{ HIT, HIT, ~CRIT, MIN_DMG }
        else
            .{ HIT, 1, 2, 3, 0, ~CRIT, MIN_DMG, HIT }).init(
            &.{.{ .species = .Golduck, .moves = &.{.Disable} }},
            &.{.{ .species = .Vaporeon, .moves = &.{.Splash} }},
        );
        defer t2.deinit();

        t2.actual.p2.get(1).pp[0] = 0;
        try t2.start();

        try t2.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
        try t2.log.expected.fail(.{ P2.ident(1), .None });
        try t2.log.expected.move(.{ P2.ident(1), Move.Struggle, P1.ident(1) });
        t2.expected.p1.get(1).hp -= 33;
        try t2.log.expected.damage(.{ P1.ident(1), t2.expected.p1.get(1), t2.set(.P1, 1), .None });
        t2.expected.p2.get(1).hp -= 16;
        try t2.log.expected.damage(.{
            P2.ident(1),
            t2.expected.p2.get(1),
            t2.set(.P2, 1),
            .Recoil,
        });
        try t2.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t2.update(move(1), move(0)));
        // (140/256) * (255/256) * (224/256) * (1/39)
        try t2.expectProbability(20825, 1703936);

        try t2.verify();
    }
    // Disable against drained 0-PP enemy move desyncs on cartridge (ExecuteEnemyMove never
    // decrements wEnemyMonPP), both on rolling the drained slot and when all moves are drained
    {
        const DISABLE_1 = MIN;
        // Rolling the drained slot (slot 1) desyncs; rolling the live slot (slot 2) succeeds
        var t2 = Test(if (showdown)
            .{ HIT, 0, DISABLE_1, HIT, 0, DISABLE_1 }
        else if (!desyncs)
            .{ HIT, 1, DISABLE_1, HIT, 0, 1, DISABLE_1 }
        else
            .{ HIT, 1, DISABLE_1, HIT, 0 }).init(
            &.{.{ .species = .Golduck, .moves = &.{ .Splash, .Disable } }},
            &.{
                .{ .species = .Vaporeon, .moves = &.{ .Splash, .Haze } },
                .{ .species = .Flareon, .moves = &.{.Splash} },
            },
        );
        defer t2.deinit();

        t2.actual.p2.get(1).pp[0] = 1;
        try t2.start();

        // Vaporeon drains Splash (1 -> 0 PP, desync = true on cartridge)
        try t2.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t2.log.expected.activate(.{ P1.ident(1), .Splash });
        try t2.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t2.log.expected.activate(.{ P2.ident(1), .Splash });
        try t2.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t2.update(move(1), move(1)));
        try expectEqual(0, t2.actual.p2.active.move(1).pp);
        if (desyncs) {
            try expectEqual(1, t2.battle.actual.desync(.P2).active_pp[0]);
            try expectEqual(1, t2.battle.actual.desync(.P2).party_pp[0][0]);
        }

        // Switch Vaporeon out and back in; opponent's stored PP must persist
        try t2.log.expected.switched(.{ P2.ident(2), t2.expected.p2.get(2), t2.set(.P2, 2) });
        try t2.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t2.log.expected.activate(.{ P1.ident(1), .Splash });
        try t2.log.expected.turn(.{3});
        try expectEqual(Result.Default, try t2.update(move(1), swtch(2)));

        try t2.log.expected.switched(.{ P2.ident(1), t2.expected.p2.get(1), t2.set(.P2, 1) });
        try t2.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t2.log.expected.activate(.{ P1.ident(1), .Splash });
        try t2.log.expected.turn(.{4});
        try expectEqual(Result.Default, try t2.update(move(1), swtch(2)));
        if (desyncs) try expectEqual(1, t2.battle.actual.desync(.P2).active_pp[0]);

        // Disable rolls slot 2 (Haze, >0 PP) -> no desync, Haze disabled (prob 1/2 on cart)
        try t2.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
        try t2.log.expected.start(.{ P2.ident(1), .Disable, Move.Haze });
        try t2.log.expected.end(.{ P2.ident(1), .Disable });
        try t2.log.expected.move(.{ P2.ident(1), Move.Haze, P2.ident(1) });
        try t2.log.expected.activate(.{ P2.ident(1), .Haze });
        try t2.log.expected.clearallboost(.{});
        try t2.log.expected.turn(.{5});
        try expectEqual(Result.Default, try t2.update(move(2), move(2)));
        // (140/256) * (1/2 on cartridge) * (1/8)
        try t2.expectProbability(35, if (!desyncs) 512 else 1024);

        // Disable rolls slot 1 (drained Splash) -> desync (.Error) on cartridge
        try t2.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
        if (!desyncs) {
            try t2.log.expected.start(.{ P2.ident(1), .Disable, Move.Haze });
            try t2.log.expected.end(.{ P2.ident(1), .Disable });
            try t2.log.expected.move(.{ P2.ident(1), Move.Haze, P2.ident(1) });
            try t2.log.expected.activate(.{ P2.ident(1), .Haze });
            try t2.log.expected.clearallboost(.{});
            try t2.log.expected.turn(.{6});
        }
        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t2.update(move(2), move(2)));
        // (140/256) * (1/8) without desyncs vs (140/256) * (1/2) with desyncs
        try t2.expectProbability(35, if (!desyncs) 512 else 128);

        try t2.verify();
    }
    // All moves drained to 0 PP during battle -> Disable always desyncs on hit on cartridge
    {
        var t2 = Test(if (showdown)
            .{ HIT, HIT, ~CRIT, MIN_DMG }
        else if (!desyncs)
            .{ HIT, 0, ~CRIT, MIN_DMG, HIT }
        else
            .{HIT}).init(
            &.{.{ .species = .Golduck, .moves = &.{ .Splash, .Disable } }},
            &.{.{ .species = .Vaporeon, .moves = &.{.Splash} }},
        );
        defer t2.deinit();

        t2.actual.p2.get(1).pp[0] = 1;
        try t2.start();

        try t2.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t2.log.expected.activate(.{ P1.ident(1), .Splash });
        try t2.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t2.log.expected.activate(.{ P2.ident(1), .Splash });
        try t2.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t2.update(move(1), move(1)));

        try t2.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
        if (!desyncs) {
            try t2.log.expected.fail(.{ P2.ident(1), .None });
            try t2.log.expected.move(.{ P2.ident(1), Move.Struggle, P1.ident(1) });
            t2.expected.p1.get(1).hp -= 33;
            try t2.log.expected.damage(.{
                P1.ident(1),
                t2.expected.p1.get(1),
                t2.set(.P1, 1),
                .None,
            });
            t2.expected.p2.get(1).hp -= 16;
            try t2.log.expected.damage(.{
                P2.ident(1),
                t2.expected.p2.get(1),
                t2.set(.P2, 1),
                .Recoil,
            });
            try t2.log.expected.turn(.{3});
        }
        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t2.update(move(2), move(0)));
        try if (!desyncs)
            t2.expectProbability(20825, 1703936)
        else
            t2.expectProbability(35, 64);

        try t2.verify();
    }
    // Disabling Metronome while locked into Rage desyncs on cartridge (local SelectedMove is Rage
    // while opponent's wEnemySelectedMove is Metronome)
    {
        const rage = comptime metronome(.Rage);
        const DISABLE_MOVE_2 = if (showdown) MAX else 1;
        const DISABLE_DURATION_5 = comptime ranged(5, 9 - 1) - 1;
        // zig fmt: off
        var t2 = Test(
            if (showdown) .{
                rage, HIT, ~CRIT, MIN_DMG,
                HIT, DISABLE_MOVE_2, DISABLE_DURATION_5, HIT, ~CRIT, MIN_DMG,
            } else if (!desyncs) .{
                rage, ~CRIT, MIN_DMG, HIT,
                HIT, DISABLE_MOVE_2, DISABLE_DURATION_5, ~CRIT, MIN_DMG, HIT,
            } else .{
                rage, ~CRIT, MIN_DMG, HIT, HIT, DISABLE_MOVE_2, DISABLE_DURATION_5,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Caterpie, .moves = &.{ .Splash, .Metronome } }},
            &.{.{ .species = .Golduck, .moves = &.{ .Splash, .Disable } }},
        );
        defer t2.deinit();

        try t2.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t2.log.expected.activate(.{ P2.ident(1), .Splash });
        try t2.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
        try t2.log.expected.move(.{ P1.ident(1), Move.Rage, P2.ident(1), Move.Metronome });
        t2.expected.p2.get(1).hp -= 10;
        try t2.log.expected.damage(.{ P2.ident(1), t2.expected.p2.get(1), t2.set(.P2, 1), .None });
        try t2.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t2.update(move(2), move(1)));

        try t2.log.expected.move(.{ P2.ident(1), Move.Disable, P1.ident(1) });
        if (!showdown) try t2.log.expected.boost(.{ P1.ident(1), .Rage, 1 });
        try t2.log.expected.start(.{ P1.ident(1), .Disable, Move.Metronome });
        if (showdown) try t2.log.expected.boost(.{ P1.ident(1), .Rage, 1 });
        if (!desyncs) {
            try t2.log.expected.move(.{ P1.ident(1), Move.Rage, P2.ident(1), Move.Rage });
            t2.expected.p2.get(1).hp -= 14;
            try t2.log.expected.damage(.{
                P2.ident(1),
                t2.expected.p2.get(1),
                t2.set(.P2, 1),
                .None,
            });
            try t2.log.expected.turn(.{3});
        }
        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t2.update(forced, move(2)));
        try t2.verify();
    }
    // DisableEffect checks total PP with PP.MASK, then tests each rolled slot's raw PP byte
    // without PP.MASK; AnyMoveToSelect also omits PP.MASK when a move is disabled (softlocking
    // instead of offering Struggle when another 0-PP move has PP Up bits). Pokémon Showdown does
    // not pack PP Up bits, skipping 0-PP Splash and offering Struggle after Haze is disabled.
    {
        const DISABLE_DURATION_1 = MIN;
        const DISABLE_DURATION_5 = if (showdown) comptime ranged(5, 9 - 1) - 1 else 4;
        var t2 = Test(if (showdown)
            .{ HIT, 0, DISABLE_DURATION_1, HIT, 0, DISABLE_DURATION_5 }
        else
            .{ HIT, 0, DISABLE_DURATION_1, HIT, 1, DISABLE_DURATION_5 }).init(
            &.{.{ .species = .Golduck, .moves = &.{.Disable} }},
            &.{.{ .species = .Vaporeon, .moves = &.{ .Splash, .Haze } }},
        );
        defer t2.deinit();

        t2.actual.p2.get(1).pp[0] = PP.init(0, 3);
        t2.actual.p2.get(1).pp[1] = PP.init(2, 3);
        try t2.start();

        // Slot 1 has 0 masked PP (0xC0) but non-zero raw PP on cartridge; Showdown skips it
        try t2.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
        try t2.log.expected.start(.{
            P2.ident(1), .Disable, if (showdown) Move.Haze else Move.Splash,
        });
        try t2.log.expected.end(.{ P2.ident(1), .Disable });
        try t2.log.expected.move(.{ P2.ident(1), Move.Haze, P2.ident(1) });
        try t2.log.expected.activate(.{ P2.ident(1), .Haze });
        try t2.log.expected.clearallboost(.{});
        try t2.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t2.update(move(1), move(2)));
        // (140/256) * (1/2 on cartridge) * (1/8)
        try t2.expectProbability(35, if (showdown) 512 else 1024);

        // Disabling slot 2 leaves only 0-PP slot 1 with PP Up bits (0xC0) -> softlock with desyncs
        try t2.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
        try t2.log.expected.start(.{ P2.ident(1), .Disable, Move.Haze });
        try t2.log.expected.cant(.{ P2.ident(1), .Disable, Move.Haze });
        try t2.log.expected.turn(.{3});
        try expectEqual(Result.Default, try t2.update(move(1), move(2)));
        // (140/256) * (1/2 on cartridge) * (7/8)
        try t2.expectProbability(245, if (showdown) 512 else 1024);

        const n = t2.battle.actual.choices(.P2, .Move, &choices);
        try expectEqual(@intFromBool(!desyncs), n);
        if (!desyncs) try expectEqualSlices(Choice, &[_]Choice{move(0)}, choices[0..n]);

        try t2.verify();
    }
    // DisableEffect fails when all moves have 0 masked PP even with PP Up bits (0xC0), and
    // AnyMoveToSelect masks with PP.MASK when no move is disabled (offering Struggle)
    {
        var t2 = Test(if (showdown)
            .{ HIT, HIT, ~CRIT, MIN_DMG }
        else
            .{ HIT, 1, 2, 3, 0, ~CRIT, MIN_DMG, HIT }).init(
            &.{.{ .species = .Golduck, .moves = &.{.Disable} }},
            &.{.{ .species = .Vaporeon, .moves = &.{.Splash} }},
        );
        defer t2.deinit();

        t2.actual.p2.get(1).pp[0] = PP.init(0, 3);
        try t2.start();

        const n = t2.battle.actual.choices(.P2, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{move(0)}, choices[0..n]);

        try t2.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
        try t2.log.expected.fail(.{ P2.ident(1), .None });
        try t2.log.expected.move(.{ P2.ident(1), Move.Struggle, P1.ident(1) });
        t2.expected.p1.get(1).hp -= 33;
        try t2.log.expected.damage(.{ P1.ident(1), t2.expected.p1.get(1), t2.set(.P1, 1), .None });
        t2.expected.p2.get(1).hp -= 16;
        try t2.log.expected.damage(.{
            P2.ident(1),
            t2.expected.p2.get(1),
            t2.set(.P2, 1),
            .Recoil,
        });
        try t2.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t2.update(move(1), move(0)));
        // (140/256) * (255/256) * (224/256) * (1/39)
        try t2.expectProbability(20825, 1703936);

        try t2.verify();
    }
    // Transform resets wEnemyMonPP to 5/0 (clearing prior active PP divergence) while keeping
    // wEnemyMon1..6PP intact
    {
        const DISABLE_DURATION_1 = MIN;
        var t2 = Test(.{ TIE_1, HIT, 0, DISABLE_DURATION_1 }).init(
            &.{.{ .species = .Golduck, .moves = &.{ .Splash, .Disable } }},
            &.{.{ .species = .Vaporeon, .moves = &.{ .Splash, .Transform } }},
        );
        defer t2.deinit();

        t2.actual.p2.get(1).pp[0] = 1;
        try t2.start();

        // Drain Splash (1 -> 0) so active_pp[0] == 1 diverges from active.moves[0].pp == 0
        try t2.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t2.log.expected.activate(.{ P1.ident(1), .Splash });
        try t2.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t2.log.expected.activate(.{ P2.ident(1), .Splash });
        try t2.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t2.update(move(1), move(1)));
        try expectEqual(0, t2.actual.p2.active.move(1).pp);
        if (desyncs) try expectEqual(1, t2.battle.actual.desync(.P2).active_pp[0]);

        // Transform synchronizes wEnemyMonPP to {5, 5, 0, 0} while party_pp[0][0] stays 1
        try t2.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t2.log.expected.activate(.{ P1.ident(1), .Splash });
        try t2.log.expected.move(.{ P2.ident(1), Move.Transform, P1.ident(1) });
        try t2.log.expected.transform(.{ P2.ident(1), P1.ident(1) });
        try t2.log.expected.turn(.{3});
        try expectEqual(Result.Default, try t2.update(move(1), move(2)));
        if (desyncs) {
            try expectEqual([4]u8{ 5, 5, 0, 0 }, t2.battle.actual.desync(.P2).active_pp);
            try expectEqual(1, t2.battle.actual.desync(.P2).party_pp[0][0]);
        }

        // Disable rolling slot 1 succeeds without desync
        try t2.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
        try t2.log.expected.start(.{ P2.ident(1), .Disable, Move.Splash });
        try t2.log.expected.end(.{ P2.ident(1), .Disable });
        try t2.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t2.log.expected.activate(.{ P2.ident(1), .Splash });
        try t2.log.expected.turn(.{4});
        try expectEqual(Result.Default, try t2.update(move(2), move(1)));
        try t2.expectProbability(35, 2048); // (1/2) * (140/256) * (1/2) * (1/8)

        try t2.verify();
    }
    // IncrementMovePP wraps wEnemyMonPP from 0xFF -> 0x00 while owner PP stays 0xFE, causing
    // Disable rolling that slot to desync in the opposite direction (owner != 0, enemy == 0)
    {
        const DISABLE_DURATION_1 = MIN;
        var t2 = Test(if (desyncs) .{ HIT, 0 } else .{ HIT, 0, DISABLE_DURATION_1 }).init(
            &.{.{ .species = .Golduck, .moves = &.{ .Splash, .Disable } }},
            &.{.{ .species = .Pidgeot, .moves = &.{ .MirrorMove, .Splash } }},
        );
        defer t2.deinit();

        t2.actual.p2.get(1).pp[0] = PP.init(63, 3);
        try t2.start();

        // Golduck uses Splash; Pidgeot Mirror Moves Splash -> owner 0xFF->0xFE, enemy 0xFF->0x00
        try t2.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t2.log.expected.activate(.{ P2.ident(1), .Splash });
        try t2.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t2.log.expected.activate(.{ P1.ident(1), .Splash });
        try t2.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t2.update(move(1), move(2)));

        try t2.log.expected.move(.{ P2.ident(1), Move.MirrorMove, P2.ident(1) });
        try t2.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1), Move.MirrorMove });
        try t2.log.expected.activate(.{ P2.ident(1), .Splash });
        try t2.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t2.log.expected.activate(.{ P1.ident(1), .Splash });
        try t2.log.expected.turn(.{3});
        try expectEqual(Result.Default, try t2.update(move(1), move(1)));
        try expectEqual(PP.init(62, 3), t2.actual.p2.active.move(1).pp);
        if (desyncs) {
            try expectEqual(0, t2.battle.actual.desync(.P2).active_pp[0]);
            try expectEqual(0, t2.battle.actual.desync(.P2).party_pp[0][0]);
        }

        // Disable rolls slot 1 -> owner sees 0xFE != 0 while enemy sees 0x00 -> desync
        try t2.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t2.log.expected.activate(.{ P2.ident(1), .Splash });
        try t2.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
        if (!desyncs) {
            try t2.log.expected.start(.{ P2.ident(1), .Disable, Move.MirrorMove });
            try t2.log.expected.turn(.{4});
        }
        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t2.update(move(2), move(2)));
        try t2.expectProbability(35, 128); // (140/256) * (1/2)

        try t2.verify();
    }
}

// Move.Mist
test "Mist effect" {
    // While the user remains active, it is protected from having its stat stages lowered by other
    // Pokemon, unless caused by the secondary effect of a move. Fails if the user already has the
    // effect. If any Pokemon uses Haze, this effect ends.
    const PROC = comptime ranged(85, 256) - 1;

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, PROC,
            HIT, ~CRIT, MIN_DMG, HIT,
            HIT, ~CRIT, MIN_DMG,
            HIT, ~CRIT, MIN_DMG, HIT,
        } else .{
            ~CRIT, MIN_DMG, HIT, PROC,
            ~CRIT, MIN_DMG, HIT,
            ~CRIT, MIN_DMG, HIT,
            ~CRIT, MIN_DMG, HIT, HIT,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Articuno, .moves = &.{ .Mist, .Peck } }},
        &.{.{ .species = .Vaporeon, .moves = &.{ .AuroraBeam, .Growl, .Haze } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Mist, P1.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .Mist });
    try t.log.expected.move(.{ P2.ident(1), Move.AuroraBeam, P1.ident(1) });
    t.expected.p1.get(1).hp -= 42;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.boost(.{ P1.ident(1), .Attack, -1 });
    try t.log.expected.turn(.{2});

    // Mist doesn't protect against secondary effects
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(50575, 6815744); // (255/256) * (224/256) * (1/39) * (85/256)
    try expect(t.actual.p1.active.volatiles.Mist);
    try expectEqual(-1, t.actual.p1.active.boosts.atk());

    try t.log.expected.move(.{ P1.ident(1), Move.Peck, P2.ident(1) });
    t.expected.p2.get(1).hp -= 31;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Growl, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Mist });
    try t.log.expected.fail(.{ P1.ident(1), .None });
    try t.log.expected.turn(.{3});

    // Mist does protect against primary stat lowering effects
    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    if (showdown) {
        try t.expectProbability(2319225, 109051904); // (255/256) ** 2 * (214/256) * (1/39)
    } else {
        try t.expectProbability(9095, 425984); // (255/256) * (214/256) * (1/39)
    }
    try expectEqual(-1, t.actual.p1.active.boosts.atk());

    try t.log.expected.move(.{ P1.ident(1), Move.Peck, P2.ident(1) });
    t.expected.p2.get(1).hp -= 31;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Haze, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Haze });
    try t.log.expected.clearallboost(.{});
    try t.log.expected.end(.{ P1.ident(1), .MistSilent });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(2), move(3)));
    try t.expectProbability(9095, 425984); // (255/256) * (214/256) * (1/39)

    try t.log.expected.move(.{ P1.ident(1), Move.Peck, P2.ident(1) });
    t.expected.p2.get(1).hp -= 48;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Growl, P1.ident(1) });
    try t.log.expected.boost(.{ P1.ident(1), .Attack, -1 });
    try t.log.expected.turn(.{5});

    // Haze ends Mist's effect
    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    try t.expectProbability(2319225, 109051904); // (255/256) ** 2 * (214/256) * (1/39)
    try expect(!t.actual.p1.active.volatiles.Mist);
    try expectEqual(-1, t.actual.p1.active.boosts.atk());

    try t.verify();

    // Using Mist again fails on cartridge (silently does nothing on Showdown)
    {
        var s = Test(.{}).init(
            &.{.{ .species = .Articuno, .moves = &.{.Mist} }},
            &.{.{ .species = .Vaporeon, .moves = &.{.Splash} }},
        );
        defer s.deinit();

        try s.log.expected.move(.{ P1.ident(1), Move.Mist, P1.ident(1) });
        try s.log.expected.start(.{ P1.ident(1), .Mist });
        try s.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try s.log.expected.activate(.{ P2.ident(1), .Splash });
        try s.log.expected.turn(.{2});

        try expectEqual(Result.Default, try s.update(move(1), move(1)));
        try s.expectProbability(1, 1);

        try s.log.expected.move(.{ P1.ident(1), Move.Mist, P1.ident(1) });
        if (!showdown) try s.log.expected.fail(.{ P1.ident(1), .None });
        try s.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try s.log.expected.activate(.{ P2.ident(1), .Splash });
        try s.log.expected.turn(.{3});

        try expectEqual(Result.Default, try s.update(move(1), move(1)));
        try s.expectProbability(1, 1);
        try s.verify();
    }
}

// Move.HyperBeam
test "HyperBeam effect" {
    // If this move is successful, the user must recharge on the following turn and cannot select a
    // move, unless the target or its substitute was knocked out by this move.
    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MAX_DMG, HIT, ~CRIT, MAX_DMG, HIT, ~CRIT, MIN_DMG,
        } else .{
            ~CRIT, MAX_DMG, HIT, ~CRIT,MAX_DMG, HIT, ~CRIT, MIN_DMG, HIT,
        }
    // zig fmt: on
    ).init(
        &.{
            .{ .species = .Tauros, .moves = &.{ .HyperBeam, .BodySlam } },
            .{ .species = .Exeggutor, .moves = &.{.SleepPowder} },
        },
        &.{
            .{ .species = .Jolteon, .moves = &.{ .Substitute, .Splash } },
            .{ .species = .Chansey, .moves = &.{ .Splash, .SoftBoiled } },
        },
    );
    defer t.deinit();

    const pp = t.expected.p1.get(1).pp[0];

    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Substitute });
    t.expected.p2.get(1).hp -= 83;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.HyperBeam, P2.ident(1) });
    try t.log.expected.end(.{ P2.ident(1), .Substitute });
    try t.log.expected.turn(.{2});

    // Doesn't require a recharge if it knocks out a Substitute
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(15343, 851968); // (229/256) * (201/256) * (1/39)
    try expectEqual(pp - 1, t.actual.p1.active.move(1).pp);

    var n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2) }, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2) }, choices[0..n]);

    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.move(.{ P1.ident(1), Move.HyperBeam, P2.ident(1) });
    t.expected.p2.get(1).hp = 0;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.faint(.{ P2.ident(1), true });

    // Doesn't require a recharge if it knocks out opponent
    try expectEqual(Result{ .p1 = .Pass, .p2 = .Switch }, try t.update(move(1), move(2)));
    try t.expectProbability(15343, 851968); // (229/256) * (201/256) * (1/39)
    try expectEqual(pp - 2, t.actual.p1.active.move(1).pp);

    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(.{}, swtch(2)));
    try t.expectProbability(1, 1);

    n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2) }, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ move(1), move(2) }, choices[0..n]);

    try t.log.expected.move(.{ P1.ident(1), Move.HyperBeam, P2.ident(2) });
    t.expected.p2.get(2).hp -= 442;
    try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
    try t.log.expected.mustrecharge(.{P1.ident(1)});
    try t.log.expected.move(.{ P2.ident(2), Move.Splash, P2.ident(2) });
    try t.log.expected.activate(.{ P2.ident(2), .Splash });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(15343, 851968); // (229/256) * (201/256) * (1/39)

    n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ move(1), move(2) }, choices[0..n]);

    try t.log.expected.cant(.{ P1.ident(1), .Recharge });
    try t.log.expected.move(.{ P2.ident(2), Move.Splash, P2.ident(2) });
    try t.log.expected.activate(.{ P2.ident(2), .Splash });
    try t.log.expected.turn(.{5});

    try expectEqual(Result.Default, try t.update(forced, move(1)));
    try t.expectProbability(1, 1);

    n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2) }, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ move(1), move(2) }, choices[0..n]);

    try t.verify();
}

// Move.Counter
test "Counter effect" {
    // Deals damage to the opposing Pokemon equal to twice the damage dealt by the last move used in
    // the battle. This move ignores type immunity. Fails if the user moves first, or if the
    // opposing side's last move was Counter, had 0 power, or was not Normal or Fighting type. Fails
    // if the last move used by either side did 0 damage and was not Confuse Ray, Conversion, Focus
    // Energy, Glare, Haze, Leech Seed, Light Screen, Mimic, Mist, Poison Gas, Poison Powder,
    // Recover, Reflect, Rest, Soft-Boiled, Splash, Stun Spore, Substitute, Supersonic, Teleport,
    // Thunder Wave, Toxic, or Transform.
    const NO_PROC = MAX;
    const MIN_HITS = MIN;
    const SLP_3 = if (showdown) comptime ranged(3, 8 - 1) else 3;
    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, NO_PROC, HIT,
            HIT, MIN_HITS, ~CRIT, MIN_DMG, HIT,
            HIT, HIT,
            HIT, HIT,
            HIT, MIN_HITS, ~CRIT, MIN_DMG, HIT,
            HIT,
            HIT,
            HIT, HIT,
            HIT,
            HIT, SLP_3,
        } else .{
            ~CRIT, MIN_DMG, HIT, NO_PROC, ~CRIT,
            ~CRIT, MIN_DMG, HIT, MIN_HITS, ~CRIT, HIT,
            ~CRIT, ~CRIT,
            HIT, ~CRIT, HIT,
            ~CRIT, MIN_DMG, HIT, MIN_HITS, ~CRIT, HIT,
            ~CRIT, HIT,
            ~CRIT, HIT,
            ~CRIT, HIT,
            ~CRIT, HIT,
            HIT, SLP_3,
        }
    // zig fmt: on
    ).init(
        &.{
            .{
                .species = .Voltorb,
                .moves = &.{ .Thunderbolt, .DoubleSlap, .Counter, .SonicBoom },
            },
            .{ .species = .Gengar, .moves = &.{ .Teleport, .SeismicToss } },
            .{ .species = .Snorlax, .moves = &.{ .LovelyKiss, .Reflect } },
        },
        &.{.{ .species = .Chansey, .moves = &.{.Counter} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Thunderbolt, P2.ident(1) });
    t.expected.p2.get(1).hp -= 69;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
    try t.log.expected.fail(.{ P2.ident(1), .None });
    try t.log.expected.turn(.{2});

    // Fails for moves which are not Normal / Fighting
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    if (showdown) {
        // (255/256) ** 2 * (206/256) * (1/39) * (230/256)
        try t.expectProbability(256740375, 13958643712);
    } else {
        // (255/256) * (206/256) * (1/39) * (230/256)
        try t.expectProbability(1006825, 54525952);
    }

    try t.log.expected.move(.{ P1.ident(1), Move.DoubleSlap, P2.ident(1) });
    t.expected.p2.get(1).hp -= 17;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    t.expected.p2.get(1).hp -= 17;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.hitcount(.{ P2.ident(1), 2 });
    try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
    t.expected.p1.get(1).hp -= 34;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{3});

    // Deals back double damage to target, though only of the last hit of a multi-hit move
    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    // (216/256) * (255/256) * (206/256) * (1/39) * (3/8)
    try t.expectProbability(709155, 109051904);

    try t.log.expected.move(.{ P1.ident(1), Move.Counter, P2.ident(1) });
    try t.log.expected.fail(.{ P1.ident(1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
    try t.log.expected.fail(.{ P2.ident(1), .None });
    try t.log.expected.turn(.{4});

    // Cannot Counter an opponent's Counter
    try expectEqual(Result.Default, try t.update(move(3), move(1)));
    // (255/256) ** 2
    try if (showdown) t.expectProbability(65025, 65536) else t.expectProbability(1, 1);

    try t.log.expected.move(.{ P1.ident(1), Move.SonicBoom, P2.ident(1) });
    t.expected.p2.get(1).hp -= 20;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
    t.expected.p1.get(1).hp -= 40;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{5});

    // Works on fixed damage moves including Sonic Boom
    try expectEqual(Result.Default, try t.update(move(4), move(1)));
    try t.expectProbability(58395, 65536); // (229/256) * (255/256)

    try t.log.expected.move(.{ P1.ident(1), Move.DoubleSlap, P2.ident(1) });
    t.expected.p2.get(1).hp -= 17;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    t.expected.p2.get(1).hp -= 17;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.hitcount(.{ P2.ident(1), 2 });
    try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
    t.expected.p1.get(1).hp -= 34;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{6});

    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    // (216/256) * (255/256) * (206/256) * (1/39) * (3/8)
    try t.expectProbability(709155, 109051904);

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(2) });
    t.expected.p1.get(2).hp -= 68;
    try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
    try t.log.expected.turn(.{7});

    // Ignores type immunity and works across switches
    try expectEqual(Result.Default, try t.update(swtch(2), move(1)));
    try t.expectProbability(255, 256);

    try t.log.expected.move(.{ P1.ident(2), Move.Teleport, P1.ident(2) });
    if (!showdown) {
        try t.log.expected.fail(.{ P1.ident(2), .None });
        try t.log.expected.laststill(.{});
    }
    try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(2) });
    try t.log.expected.fail(.{ P2.ident(1), .None });
    try t.log.expected.turn(.{8});

    // Certain zero damage moves like Teleport should not reset it
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try if (showdown) t.expectProbability(255, 256) else t.expectProbability(1, 1);

    try t.log.expected.move(.{ P1.ident(2), Move.SeismicToss, P2.ident(1) });
    t.expected.p2.get(1).hp -= 100;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(2) });
    t.expected.p1.get(2).hp -= 200;
    try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
    try t.log.expected.turn(.{9});

    // Fixed damage works with Seismic Toss
    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    try t.expectProbability(65025, 65536); //  (255/256) * (255/256

    try t.log.expected.switched(.{ P1.ident(3), t.expected.p1.get(3), t.set(.P1, 3) });
    try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(3) });
    t.expected.p1.get(3).hp -= 400;
    try t.log.expected.damage(.{ P1.ident(3), t.expected.p1.get(3), t.set(.P1, 3), .None });
    try t.log.expected.turn(.{10});

    // Last damage gets updated to the damage Counter inflicted and doubles again
    try expectEqual(Result.Default, try t.update(swtch(3), move(1)));
    try t.expectProbability(255, 256);

    try t.log.expected.move(.{ P1.ident(3), Move.LovelyKiss, P2.ident(1) });
    t.expected.p2.get(1).status = Status.slp(3);
    const from: protocol.Status = .From;
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, from, Move.LovelyKiss });
    try t.log.expected.cant(.{ P2.ident(1), .Sleep });
    try t.log.expected.turn(.{11});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(573, 896); // (191/256) * (6/7)

    try t.log.expected.move(.{ P1.ident(3), Move.Reflect, P1.ident(3) });
    t.expected.p2.get(1).status -= 1;
    try t.log.expected.start(.{ P1.ident(3), .Reflect });
    try t.log.expected.cant(.{ P2.ident(1), .Sleep });
    try t.log.expected.turn(.{12});

    // When slept, Counter's negative priority gets preserved
    try expectEqual(Result.Default, try t.update(move(2), forced));
    try t.expectProbability(5, 6);

    try t.verify();
}

// Move.{Recover,SoftBoiled}
test "Heal effect" {
    // The user restores 1/2 of its maximum HP, rounded down. Fails if (user's maximum HP - user's
    // current HP + 1) is divisible by 256.
    // https://pkmn.cc/bulba-glitch-1#HP_re covery_move_failure
    var t = Test((if (showdown)
        .{ HIT, CRIT, MAX_DMG, HIT, ~CRIT, MIN_DMG }
    else
        .{ CRIT, MAX_DMG, HIT, ~CRIT, MIN_DMG, HIT })).init(
        &.{.{ .species = .Alakazam, .moves = &.{ .Recover, .MegaKick } }},
        &.{.{ .species = .Chansey, .hp = 448, .moves = &.{ .SoftBoiled, .MegaPunch } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Recover, P1.ident(1) });
    try t.log.expected.fail(.{ P1.ident(1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.SoftBoiled, P2.ident(1) });
    try t.log.expected.fail(.{ P2.ident(1), .None });
    try t.log.expected.turn(.{2});

    // Fails at full health or at specific fractions
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);

    try t.log.expected.move(.{ P1.ident(1), Move.MegaKick, P2.ident(1) });
    try t.log.expected.crit(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 362;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.MegaPunch, P1.ident(1) });
    t.expected.p1.get(1).hp -= 51;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    // (191/256) * (216/256) * (60/256) * (231/256) * (1/39) ** 2
    try t.expectProbability(1985445, 22682796032);

    try t.log.expected.move(.{ P1.ident(1), Move.Recover, P1.ident(1) });
    t.expected.p1.get(1).hp += 51;
    try t.log.expected.heal(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.SoftBoiled, P2.ident(1) });
    t.expected.p2.get(1).hp += 351;
    try t.log.expected.heal(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{4});

    // Heals 1/2 of maximum HP
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);
    try t.verify();
}

// Move.Rest
test "Rest effect" {
    // The user falls asleep for the next two turns and restores all of its HP, curing itself of any
    // non-volatile status condition in the process. This does not remove the user's stat penalty
    // for burn or paralysis. Fails if the user has full HP.
    // https://pkmn.cc/bulba-glitch-1#HP_recovery_move_failure
    const PROC = comptime ranged(63, 256) - 1;
    const NO_PROC = PROC + 1;

    var t = Test((if (showdown)
        .{ HIT, HIT, ~CRIT, MIN_DMG, NO_PROC, NOP, HIT, ~CRIT, MIN_DMG }
    else
        .{ HIT, ~CRIT, MIN_DMG, HIT, NO_PROC, ~CRIT, MIN_DMG, HIT })).init(
        &.{
            .{ .species = .Porygon, .moves = &.{ .ThunderWave, .Tackle, .Rest } },
            .{ .species = .Dragonair, .moves = &.{.Slam} },
        },
        &.{
            .{ .species = .Chansey, .hp = 192, .moves = &.{ .Rest, .Splash } },
            .{ .species = .Jynx, .moves = &.{.Hypnosis} },
        },
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.Rest, P2.ident(1) });
    try t.log.expected.fail(.{ P2.ident(1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.ThunderWave, P2.ident(1) });
    t.expected.p2.get(1).status = Status.init(.PAR);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
    try t.log.expected.turn(.{2});

    // Fails at specific fractions
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(255, 256);
    try expectEqual(t.expected.p2.get(1).status, t.actual.p2.get(1).status);
    try expectEqual(49, t.actual.p2.active.stats.spe);
    try expectEqual(198, t.battle.actual.team(.P2).get(t.actual.p2, 1).stats.spe);

    try t.log.expected.move(.{ P1.ident(1), Move.Tackle, P2.ident(1) });
    t.expected.p2.get(1).hp -= 77;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Rest, P2.ident(1) });
    t.expected.p2.get(1).hp += 588;
    t.expected.p2.get(1).status = Status.slf(2);
    try t.log.expected.status(.{ P2.ident(1), Status.slf(2), .From, Move.Rest });
    try t.log.expected.heal(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Silent });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    try t.expectProbability(1377827, 81788928); // (242/256) * (236/256) * (1/39) * (193/256)
    try expectEqual(Status.slf(2), t.actual.p2.get(1).status);

    var n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2), move(3) }, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ swtch(2), forced }, choices[0..n]);

    try t.log.expected.move(.{ P1.ident(1), Move.Tackle, P2.ident(1) });
    t.expected.p2.get(1).hp -= 77;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    t.expected.p2.get(1).status -= 1;
    try t.log.expected.cant(.{ P2.ident(1), .Sleep });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(2), forced));
    try t.expectProbability(7139, 319488); // (242/256) * (236/256) * (1/39)

    try t.log.expected.move(.{ P1.ident(1), Move.Rest, P1.ident(1) });
    try t.log.expected.fail(.{ P1.ident(1), .None });
    try t.log.expected.curestatus(.{ P2.ident(1), t.expected.p2.get(1).status, .Message });
    t.expected.p2.get(1).status = 0;
    try t.log.expected.turn(.{5});

    // Fails at full HP / Last two turns but stat penalty still remains after waking
    try expectEqual(Result.Default, try t.update(move(3), forced));
    try t.expectProbability(1, 1);
    try expectEqual(0, t.actual.p2.get(1).status);
    try expectEqual(49, t.actual.p2.active.stats.spe);
    try expectEqual(198, t.battle.actual.team(.P2).get(t.actual.p2, 1).stats.spe);

    try t.verify();
}

// Move.{Absorb,MegaDrain,LeechLife}
test "DrainHP effect" {
    // The user recovers 1/2 the HP lost by the target, rounded down.
    var t = Test((if (showdown)
        .{ HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG }
    else
        .{ ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT })).init(
        &.{
            .{ .species = .Slowpoke, .hp = 1, .moves = &.{.Splash} },
            .{ .species = .Butterfree, .moves = &.{.MegaDrain} },
        },
        &.{.{ .species = .Parasect, .hp = 300, .moves = &.{.LeechLife} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.LeechLife, P1.ident(1) });
    try t.log.expected.supereffective(.{P1.ident(1)});
    t.expected.p1.get(1).hp -= 1;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    t.expected.p2.get(1).hp += 1;
    try t.log.expected.heal(.{
        P2.ident(1),
        t.expected.p2.get(1),
        t.set(.P2, 1),
        .Drain,
        P1.ident(1),
    });
    try t.log.expected.faint(.{ P1.ident(1), true });

    // Heals at least 1 HP
    try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try t.update(move(1), move(1)));
    try t.expectProbability(20485, 851968); // (255/256) * (241/256) * (1/39)

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(swtch(2), .{}));
    try t.expectProbability(1, 1);

    try t.log.expected.move(.{ P1.ident(2), Move.MegaDrain, P2.ident(1) });
    try t.log.expected.resisted(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 6;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.LeechLife, P1.ident(2) });
    try t.log.expected.resisted(.{P1.ident(2)});
    t.expected.p1.get(2).hp -= 16;
    try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
    t.expected.p2.get(1).hp += 8;
    try t.log.expected.heal(.{
        P2.ident(1),
        t.expected.p2.get(1),
        t.set(.P2, 1),
        .Drain,
        P1.ident(2),
    });
    try t.log.expected.turn(.{3});

    // Heals 1/2 of the damage dealt unless the user is at full health
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    // (255/256) ** 2 * (241/256 * (221/256)) * (1/39) ** 2
    try t.expectProbability(29600825, 55834574848);
    try t.verify();
}

// Move.DreamEater
test "DreamEater effect" {
    // The target is unaffected by this move unless it is asleep. The user recovers 1/2 the HP lost
    // by the target, rounded down, but not less than 1 HP. If this move breaks the target's
    // substitute, the user does not recover any HP.
    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, MAX, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, NOP,
            } else .{
                ~CRIT, MIN_DMG, HIT, MAX, ~CRIT, MIN_DMG, HIT,
                ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Hypno, .hp = 100, .moves = &.{ .DreamEater, .Hypnosis, .Splash } }},
            &.{
                .{ .species = .Wigglytuff, .hp = 182, .moves = &.{.Splash} },
                .{ .species = .Gengar, .moves = &.{ .Substitute, .Rest } },
            },
        );

        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.DreamEater, P2.ident(1) });
        try t.log.expected.immune(.{ P2.ident(1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{2});

        // Fails unless the target is sleeping
        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 1);

        try t.log.expected.move(.{ P1.ident(1), Move.Hypnosis, P2.ident(1) });
        t.expected.p2.get(1).status = Status.slp(7);
        try t.log.expected.status(.{
            P2.ident(1),
            t.expected.p2.get(1).status,
            .From,
            Move.Hypnosis,
        });
        try t.log.expected.cant(.{ P2.ident(1), .Sleep });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(2), move(1)));
        try t.expectProbability(459, 896); // (153/256) * (6/7)

        try t.log.expected.move(.{ P1.ident(1), Move.DreamEater, P2.ident(1) });
        t.expected.p2.get(1).hp -= 181;
        t.expected.p2.get(1).status -= 1;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        t.expected.p1.get(1).hp += 90;
        try t.log.expected.heal(.{
            P1.ident(1),
            t.expected.p1.get(1),
            t.set(.P1, 1),
            .Drain,
            P2.ident(1),
        });
        try t.log.expected.cant(.{ P2.ident(1), .Sleep });
        try t.log.expected.turn(.{4});

        // Heals 1/2 of the damage dealt
        try expectEqual(Result.Default, try t.update(move(1), forced));
        try t.expectProbability(94775, 5111808); // (255/256) * (223/256) * (1/39) * (5/6)

        try t.log.expected.move(.{ P1.ident(1), Move.DreamEater, P2.ident(1) });
        t.expected.p2.get(1).hp -= 1;
        t.expected.p2.get(1).status -= 1;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        t.expected.p1.get(1).hp += 1;
        try t.log.expected.heal(.{
            P1.ident(1),
            t.expected.p1.get(1),
            t.set(.P1, 1),
            .Drain,
            P2.ident(1),
        });
        try t.log.expected.faint(.{ P2.ident(1), true });

        // Heals at least 1 HP
        try expectEqual(Result{ .p1 = .Pass, .p2 = .Switch }, try t.update(move(1), forced));
        try t.expectProbability(18955, 851968); // (255/256) * (223/256) * (1/39)

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.turn(.{5});

        try expectEqual(Result.Default, try t.update(.{}, swtch(2)));
        try t.expectProbability(1, 1);

        try t.log.expected.move(.{ P2.ident(2), Move.Substitute, P2.ident(2) });
        try t.log.expected.start(.{ P2.ident(2), .Substitute });
        t.expected.p2.get(2).hp -= 80;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
        try t.log.expected.turn(.{6});

        try expectEqual(Result.Default, try t.update(move(3), move(1)));
        try t.expectProbability(1, 1);
        try expectEqual(81, t.actual.p2.active.volatiles.substitute);

        try t.log.expected.move(.{ P2.ident(2), Move.Rest, P2.ident(2) });
        t.expected.p2.get(2).hp += 80;
        t.expected.p2.get(2).status = Status.slf(2);
        try t.log.expected.status(.{ P2.ident(2), t.expected.p2.get(2).status, .From, Move.Rest });
        try t.log.expected.heal(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .Silent });
        try t.log.expected.move(.{ P1.ident(1), Move.DreamEater, P2.ident(2) });
        if (showdown) {
            try t.log.expected.immune(.{ P2.ident(2), .None });
        } else {
            try t.log.expected.supereffective(.{P2.ident(2)});
            try t.log.expected.end(.{ P2.ident(2), .Substitute });
        }
        try t.log.expected.turn(.{7});

        // Substitute blocks Dream Eater on Pokémon Showdown
        try expectEqual(Result.Default, try t.update(move(1), move(2)));
        // (255/256) * (223/256) * (1/39)
        try if (showdown) t.expectProbability(1, 1) else t.expectProbability(18955, 851968);
        try expectEqual(if (showdown) 81 else 0, t.actual.p2.active.volatiles.substitute);

        try t.verify();
    }
    // Invulnerable
    {
        var t = Test(if (showdown) .{} else .{ ~CRIT, MIN_DMG }).init(
            &.{.{ .species = .Drowzee, .moves = &.{
                .DreamEater,
            } }},
            &.{.{ .species = .Dugtrio, .moves = &.{.Dig} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Dig, ID{} });
        try t.log.expected.laststill(.{});
        try t.log.expected.prepare(.{ P2.ident(1), Move.Dig });
        try t.log.expected.move(.{ P1.ident(1), Move.DreamEater, P2.ident(1) });
        if (showdown) {
            try t.log.expected.lastmiss(.{});
            try t.log.expected.miss(.{P1.ident(1)});
        } else {
            try t.log.expected.immune(.{ P2.ident(1), .None });
        }
        try t.log.expected.turn(.{2});

        // Missing due to Invulnerability takes precedence on Pokémon Showdown
        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 1);
        try t.verify();
    }
}

// Move.LeechSeed
test "LeechSeed effect" {
    // At the end of each of the target's turns, The Pokemon at the user's position steals 1/16 of
    // the target's maximum HP, rounded down and multiplied by the target's current Toxic counter if
    // it has one, even if the target currently has less than that amount of HP remaining. If the
    // target switches out or any Pokemon uses Haze, this effect ends. Grass-type Pokemon are immune
    // to this move.
    var t = Test((if (showdown)
        .{ ~HIT, HIT, HIT, HIT, HIT }
    else
        .{ HIT, ~HIT, HIT, HIT, HIT, HIT })).init(
        &.{
            .{ .species = .Venusaur, .moves = &.{.LeechSeed} },
            .{ .species = .Exeggutor, .moves = &.{ .LeechSeed, .Splash } },
        },
        &.{
            .{ .species = .Gengar, .moves = &.{ .LeechSeed, .Substitute, .NightShade } },
            .{ .species = .Slowbro, .hp = 1, .moves = &.{.Splash} },
        },
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.LeechSeed, P1.ident(1) });
    if (showdown) {
        try t.log.expected.immune(.{ P1.ident(1), .None });
    } else {
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
    }
    try t.log.expected.move(.{ P1.ident(1), Move.LeechSeed, P2.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P1.ident(1)});
    try t.log.expected.turn(.{2});

    // Leed Seed can miss / Grass-type Pokémon are immune
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    // (229/256) * (27/256)
    try if (showdown) t.expectProbability(27, 256) else t.expectProbability(6183, 65536);

    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Substitute });
    t.expected.p2.get(1).hp -= 80;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.LeechSeed, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .LeechSeed });
    try t.log.expected.turn(.{3});

    // Leech Seed ignores Substitute
    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    try t.expectProbability(229, 256);

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.fail(.{ P2.ident(1), .Substitute });
    t.expected.p2.get(1).hp -= 20;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .LeechSeed });
    try t.log.expected.turn(.{4});

    // Leech Seed does not |-heal| when at full health
    try expectEqual(Result.Default, try t.update(swtch(2), move(2)));

    try t.log.expected.move(.{ P2.ident(1), Move.NightShade, P1.ident(2) });
    t.expected.p1.get(2).hp -= 100;
    try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
    t.expected.p2.get(1).hp -= 20;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .LeechSeed });
    t.expected.p1.get(2).hp += 20;
    try t.log.expected.heal(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .Silent });
    try t.log.expected.move(.{ P1.ident(2), Move.LeechSeed, P2.ident(1) });
    if (!showdown) {
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P1.ident(2)});
    }
    try t.log.expected.turn(.{5});

    // Leech Seed fails if already seeded / heals back damage
    try expectEqual(Result.Default, try t.update(move(1), move(3)));

    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    try t.log.expected.move(.{ P1.ident(2), Move.LeechSeed, P2.ident(2) });
    try t.log.expected.start(.{ P2.ident(2), .LeechSeed });
    if (showdown) {
        try t.log.expected.turn(.{6});

        // Switching breaks Leech Seed
        try expectEqual(Result.Default, try t.update(move(1), swtch(2)));

        try t.log.expected.move(.{ P1.ident(2), Move.Splash, P1.ident(2) });
        try t.log.expected.activate(.{ P1.ident(2), .Splash });
        try t.log.expected.move(.{ P2.ident(2), Move.Splash, P2.ident(2) });
        try t.log.expected.activate(.{ P2.ident(2), .Splash });
        t.expected.p2.get(2).hp = 0;
        try t.log.expected.damage(.{
            P2.ident(2),
            t.expected.p2.get(2),
            t.set(.P2, 2),
            .LeechSeed,
        });
        t.expected.p1.get(2).hp += 24;
        try t.log.expected.heal(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .Silent });
        try t.log.expected.faint(.{ P2.ident(2), true });

        // Leech Seed's uncapped damage is added back
        try expectEqual(Result{ .p1 = .Pass, .p2 = .Switch }, try t.update(move(2), move(1)));
    } else {
        t.expected.p2.get(2).hp = 0;
        try t.log.expected.damage(.{
            P2.ident(2),
            t.expected.p2.get(2),
            t.set(.P2, 2),
            .LeechSeed,
        });
        t.expected.p1.get(2).hp += 24;
        try t.log.expected.heal(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .Silent });
        try t.log.expected.faint(.{ P2.ident(2), true });

        // Switching breaks Leech Seed; slower switch-in takes uncapped Leech Seed residual
        try expectEqual(Result{ .p1 = .Pass, .p2 = .Switch }, try t.update(move(1), swtch(2)));
    }
    try t.verify();
}

// Move.PayDay
test "PayDay effect" {
    // "Scatters coins"
    var t = Test((if (showdown)
        .{ HIT, ~CRIT, MAX_DMG, HIT, ~CRIT, MAX_DMG, HIT, CRIT, MAX_DMG }
    else
        .{ ~CRIT, MAX_DMG, HIT, ~CRIT, MAX_DMG, HIT, CRIT, MAX_DMG, HIT })).init(
        &.{.{ .species = .Meowth, .moves = &.{.PayDay} }},
        &.{.{ .species = .Slowpoke, .moves = &.{ .Substitute, .Splash } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.PayDay, P2.ident(1) });
    t.expected.p2.get(1).hp -= 43;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.fieldactivate(.{});
    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Substitute });
    t.expected.p2.get(1).hp -= 95;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(17935, 851968); // (255/256) * (211/256) * (1/39)

    try t.log.expected.move(.{ P1.ident(1), Move.PayDay, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Substitute });
    if (!showdown) try t.log.expected.fieldactivate(.{});
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    try t.expectProbability(17935, 851968); // (255/256) * (211/256) * (1/39)

    try t.log.expected.move(.{ P1.ident(1), Move.PayDay, P2.ident(1) });
    try t.log.expected.crit(.{P2.ident(1)});
    try t.log.expected.end(.{ P2.ident(1), .Substitute });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    try t.expectProbability(3825, 851968); // (255/256) * (45/256) * (1/39)
    try t.verify();
}

// Move.Rage
test "Rage effect" {
    // Once this move is successfully used, the user automatically uses this move every turn and can
    // no longer switch out. During the effect, the user's Attack is raised by 1 stage every time it
    // is hit by the opposing Pokemon, and this move's accuracy is overwritten every turn with the
    // current calculated accuracy including stat stage changes, but not to less than 1/256 or more
    // than 255/256.
    if (pkmn.options.miss) {
        const DISABLE_MOVE_1 = if (showdown) comptime ranged(1, 2) - 1 else 0;
        const DISABLE_DURATION_5 = comptime ranged(5, 9 - 1) - 1;

        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG,
                HIT, ~CRIT, MIN_DMG, ~HIT,
                HIT, ~CRIT, MIN_DMG, HIT, DISABLE_MOVE_1, DISABLE_DURATION_5,
                ~HIT, HIT, ~CRIT, MAX_DMG,
            } else .{
                ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
                ~CRIT, MIN_DMG, HIT, ~HIT,
                ~CRIT, MIN_DMG, HIT, HIT, DISABLE_MOVE_1, DISABLE_DURATION_5,
                ~CRIT, MIN_DMG, ~HIT, ~CRIT, MAX_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{
                .{ .species = .Charmeleon, .moves = &.{ .Rage, .Flamethrower } },
                .{ .species = .Doduo, .moves = &.{.DrillPeck} },
            },
            &.{
                .{ .species = .Grimer, .moves = &.{ .Pound, .Disable, .SelfDestruct } },
                .{ .species = .Tentacruel, .moves = &.{.Surf} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Rage, P2.ident(1) });
        t.expected.p2.get(1).hp -= 17;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Pound, P1.ident(1) });
        t.expected.p1.get(1).hp -= 35;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.boost(.{ P1.ident(1), .Rage, 1 });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        // (255/256) ** 2 * (216/256) * (244/256) * (1/39) ** 2
        try t.expectProbability(11899575, 22682796032);
        try expectEqual(1, t.actual.p1.active.boosts.atk());

        var n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);

        try t.log.expected.move(.{ P1.ident(1), Move.Rage, P2.ident(1), Move.Rage });
        t.expected.p2.get(1).hp -= 25;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Disable, P1.ident(1) });
        if (!showdown) try t.log.expected.boost(.{ P1.ident(1), .Rage, 1 });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
        if (showdown) try t.log.expected.boost(.{ P1.ident(1), .Rage, 1 });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(forced, move(2)));
        try t.expectProbability(66555, 6815744); // (255/256) * (116/256) * (216/256) * (1/39)
        try expectEqual(2, t.actual.p1.active.boosts.atk());

        n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);

        try t.log.expected.move(.{ P1.ident(1), Move.Rage, P2.ident(1), Move.Rage });
        t.expected.p2.get(1).hp -= 34;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Disable, P1.ident(1) });
        if (!showdown) try t.log.expected.boost(.{ P1.ident(1), .Rage, 1 });
        try t.log.expected.start(.{ P1.ident(1), .Disable, Move.Rage });
        if (showdown) try t.log.expected.boost(.{ P1.ident(1), .Rage, 1 });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(forced, move(2)));
        // (255/256) * (140/256) * (216/256) * (1/39) * (1/2)
        try t.expectProbability(80325, 13631488);
        try expectEqual(3, t.actual.p1.active.boosts.atk());

        n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);

        try t.log.expected.cant(.{ P1.ident(1), .Disable, Move.Rage });
        try t.log.expected.move(.{ P2.ident(1), Move.SelfDestruct, P1.ident(1) });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
        try t.log.expected.boost(.{ P1.ident(1), .Rage, 1 });
        t.expected.p2.get(1).hp = 0;
        try t.log.expected.faint(.{ P2.ident(1), true });

        try expectEqual(Result{ .p1 = .Pass, .p2 = .Switch }, try t.update(forced, move(3)));
        try t.expectProbability(7, 2048); // (7/8) * (1/256)
        try expectEqual(4, t.actual.p1.active.boosts.atk());

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.turn(.{5});

        try expectEqual(Result.Default, try t.update(.{}, swtch(2)));
        try t.expectProbability(1, 1);

        try t.log.expected.move(.{ P2.ident(2), Move.Surf, P1.ident(1) });
        try t.log.expected.supereffective(.{P1.ident(1)});
        t.expected.p1.get(1).hp = 0;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.faint(.{ P1.ident(1), true });

        try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try t.update(forced, move(1)));
        try t.expectProbability(8755, 425984); // (255/256) * (206/256) * (1/39)
        try expectEqual(PP.init(31, 3), t.actual.p1.active.move(1).pp);

        try t.verify();
    }
    // Slower flinch on a Rage user desyncs on cartridge (Raging device skips clearing Flinch)
    {
        const PROC = comptime ranged(77, 256) - 1;

        // zig fmt: off
        var s = Test(
            if (showdown) .{
                HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, PROC,
                HIT, ~CRIT, MIN_DMG,
            } else .{
                ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, PROC,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Charmeleon, .moves = &.{.Rage} }},
            &.{.{ .species = .Marowak, .moves = &.{ .Headbutt, .Splash } }},
        );
        defer s.deinit();

        try s.log.expected.move(.{ P1.ident(1), Move.Rage, P2.ident(1) });
        s.expected.p2.get(1).hp -= 11;
        try s.log.expected.damage(.{ P2.ident(1), s.expected.p2.get(1), s.set(.P2, 1), .None });
        try s.log.expected.move(.{ P2.ident(1), Move.Headbutt, P1.ident(1) });
        s.expected.p1.get(1).hp -= 62;
        try s.log.expected.damage(.{ P1.ident(1), s.expected.p1.get(1), s.set(.P1, 1), .None });
        try s.log.expected.boost(.{ P1.ident(1), .Rage, 1 });
        try s.log.expected.turn(.{2});

        try expectEqual(Result.Default, try s.update(move(1), move(1)));
        // (255/256) ** 2 * (216/256) * (234/256) * (1/39) ** 2 * (77/256)
        try s.expectProbability(135186975, 893353197568);
        try expectEqual(!showdown, s.actual.p1.active.volatiles.Flinch);

        if (showdown) {
            try s.log.expected.move(.{ P1.ident(1), Move.Rage, P2.ident(1), Move.Rage });
            s.expected.p2.get(1).hp -= 16;
            try s.log.expected.damage(.{ P2.ident(1), s.expected.p2.get(1), s.set(.P2, 1), .None });
            try s.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
            try s.log.expected.activate(.{ P2.ident(1), .Splash });
            try s.log.expected.turn(.{3});
        } else if (!desyncs) {
            try s.log.expected.cant(.{ P1.ident(1), .Flinch });
            try s.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
            try s.log.expected.activate(.{ P2.ident(1), .Splash });
            try s.log.expected.turn(.{3});
        }

        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try s.update(forced, move(2)));
        try if (showdown)
            s.expectProbability(2295, 106496) // (255/256) * (216/256) * (1/39)
        else
            s.expectProbability(1, 1);
        try s.verify();
    }

    // Flinching a Raging foe and fainting from residual desyncs at the next turn's move selection
    {
        const PROC = comptime ranged(77, 256) - 1;
        const PSN = Status.init(.PSN);

        // zig fmt: off
        var s = Test(
            if (showdown) .{
                HIT, ~CRIT, MIN_DMG,
                HIT, ~CRIT, MIN_DMG, PROC,
            } else .{
                ~CRIT, MIN_DMG, HIT,
                ~CRIT, MIN_DMG, HIT, PROC,
            }
        // zig fmt: on
        ).init(
            &.{
                .{
                    .species = .Persian,
                    .hp = 40,
                    .status = PSN,
                    .moves = &.{ .Splash, .Headbutt },
                },
                .{ .species = .Squirtle, .moves = &.{.Splash} },
            },
            &.{.{ .species = .Marowak, .level = 50, .moves = &.{.Rage} }},
        );
        defer s.deinit();

        try s.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try s.log.expected.activate(.{ P1.ident(1), .Splash });
        s.expected.p1.get(1).hp -= 20;
        try s.log.expected.damage(.{ P1.ident(1), s.expected.p1.get(1), s.set(.P1, 1), .Poison });
        try s.log.expected.move(.{ P2.ident(1), Move.Rage, P1.ident(1) });
        s.expected.p1.get(1).hp -= 5;
        try s.log.expected.damage(.{ P1.ident(1), s.expected.p1.get(1), s.set(.P1, 1), .None });
        try s.log.expected.turn(.{2});

        try expectEqual(Result.Default, try s.update(move(1), move(1)));
        try s.expectProbability(765, 32768); // (255/256) * (234/256) * (1/39)

        try s.log.expected.move(.{ P1.ident(1), Move.Headbutt, P2.ident(1) });
        s.expected.p2.get(1).hp -= 112;
        try s.log.expected.damage(.{ P2.ident(1), s.expected.p2.get(1), s.set(.P2, 1), .None });
        try s.log.expected.boost(.{ P2.ident(1), .Rage, 1 });
        s.expected.p1.get(1).hp = 0;
        try s.log.expected.damage(.{ P1.ident(1), s.expected.p1.get(1), s.set(.P1, 1), .Poison });
        try s.log.expected.faint(.{ P1.ident(1), true });

        try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try s.update(move(2), forced));
        // (255/256) * (199/256) * (1/39) * (77/256)
        try s.expectProbability(1302455, 218103808);

        try s.log.expected.switched(.{ P1.ident(2), s.expected.p1.get(2), s.set(.P1, 2) });
        try s.log.expected.turn(.{3});

        try expectEqual(Result.Default, try s.update(swtch(2), .{}));
        try s.expectProbability(1, 1);

        try s.log.expected.move(.{ P1.ident(2), Move.Splash, P1.ident(2) });
        try s.log.expected.activate(.{ P1.ident(2), .Splash });
        if (!desyncs) {
            try s.log.expected.cant(.{ P2.ident(1), .Flinch });
            try s.log.expected.turn(.{4});
        }

        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try s.update(move(1), forced));
        try s.expectProbability(1, 1);
        try s.verify();
    }

    // Confusion self-hit during Rage overwrites MovePower=40 without restoring it on cartridge,
    // and subsequent Rage turns skip GetCurrentMove, permanently doubling Rage from 20 to 40 BP
    {
        const CFZ_5 = if (showdown) MAX else 3;
        const CFZ_CAN = if (showdown) comptime ranged(128, 256) - 1 else MIN;
        const CFZ_CANT = MAX;

        // zig fmt: off
        var s = Test(
            if (showdown) .{
                HIT, ~CRIT, MIN_DMG, HIT, CFZ_5,
                CFZ_CANT,
                CFZ_CAN, HIT, ~CRIT, MIN_DMG,
                CFZ_CAN, HIT, ~CRIT, MIN_DMG,
            } else .{
                ~CRIT, MIN_DMG, HIT, HIT, CFZ_5,
                CFZ_CANT,
                CFZ_CAN, ~CRIT, MIN_DMG, HIT,
                CFZ_CAN, ~CRIT, MIN_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Caterpie, .moves = &.{.Rage} }},
            &.{.{ .species = .Snorlax, .moves = &.{ .ConfuseRay, .Splash } }},
        );
        defer s.deinit();

        // Caterpie uses Rage (20 BP), Snorlax confuses Caterpie
        try s.log.expected.move(.{ P1.ident(1), Move.Rage, P2.ident(1) });
        s.expected.p2.get(1).hp -= 11;
        try s.log.expected.damage(.{ P2.ident(1), s.expected.p2.get(1), s.set(.P2, 1), .None });
        try s.log.expected.move(.{ P2.ident(1), Move.ConfuseRay, P1.ident(1) });
        try s.log.expected.start(.{ P1.ident(1), .Confusion });
        try s.log.expected.turn(.{2});
        try expectEqual(Result.Default, try s.update(move(1), move(1)));

        // Caterpie hurts itself in confusion (overwriting MovePower to 40)
        try s.log.expected.activate(.{ P1.ident(1), .Confusion });
        s.expected.p1.get(1).hp -= 33;
        try s.log.expected.damage(.{
            P1.ident(1),
            s.expected.p1.get(1),
            s.set(.P1, 1),
            .Confusion,
        });
        try s.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try s.log.expected.activate(.{ P2.ident(1), .Splash });
        try s.log.expected.turn(.{3});
        try expectEqual(Result.Default, try s.update(forced, move(2)));

        // Subsequent Rage hits at 40 BP on cartridge (21 dmg) vs 20 BP on Showdown (11 dmg)
        try s.log.expected.activate(.{ P1.ident(1), .Confusion });
        try s.log.expected.move(.{ P1.ident(1), Move.Rage, P2.ident(1), Move.Rage });
        s.expected.p2.get(1).hp -= if (showdown) 11 else 21;
        try s.log.expected.damage(.{ P2.ident(1), s.expected.p2.get(1), s.set(.P2, 1), .None });
        try s.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try s.log.expected.activate(.{ P2.ident(1), .Splash });
        try s.log.expected.turn(.{4});
        try expectEqual(Result.Default, try s.update(forced, move(2)));

        // Still 40 BP on the turn after that (GetCurrentMove is never called again)
        try s.log.expected.activate(.{ P1.ident(1), .Confusion });
        try s.log.expected.move(.{ P1.ident(1), Move.Rage, P2.ident(1), Move.Rage });
        s.expected.p2.get(1).hp -= if (showdown) 11 else 21;
        try s.log.expected.damage(.{ P2.ident(1), s.expected.p2.get(1), s.set(.P2, 1), .None });
        try s.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try s.log.expected.activate(.{ P2.ident(1), .Splash });
        try s.log.expected.turn(.{5});
        try expectEqual(Result.Default, try s.update(forced, move(2)));
        try s.verify();
    }
    // 0-damage Binding continuation (e.g. Wrap vs. Ghost) still calls HandleBuildingRage on cart
    {
        const MIN_WRAP = MIN;
        var s = Test(if (showdown)
            .{ HIT, ~CRIT, MIN_DMG, HIT, MIN_WRAP }
        else
            .{ ~CRIT, MIN_DMG, HIT, MIN_WRAP, ~CRIT, HIT }).init(
            &.{.{ .species = .Weezing, .moves = &.{.Wrap} }},
            &.{.{ .species = .Haunter, .moves = &.{.Rage} }},
        );
        defer s.deinit();

        // Haunter starts Rage; Weezing's Wrap is immune (0 damage) yet sets Binding
        try s.log.expected.move(.{ P2.ident(1), Move.Rage, P1.ident(1) });
        s.expected.p1.get(1).hp -= 9;
        try s.log.expected.damage(.{ P1.ident(1), s.expected.p1.get(1), s.set(.P1, 1), .None });
        try s.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(1) });
        if (showdown) {
            try s.log.expected.damage(.{ P2.ident(1), s.expected.p2.get(1), s.set(.P2, 1), .None });
            try s.log.expected.boost(.{ P2.ident(1), .Rage, 1 });
        } else {
            try s.log.expected.immune(.{ P2.ident(1), .None });
        }
        try s.log.expected.turn(.{2});
        try expectEqual(Result.Default, try s.update(move(1), move(1)));
        try expectEqual(if (showdown) 1 else 0, s.actual.p2.active.boosts.atk());

        // 0-damage Wrap continuation still builds Haunter's Rage
        try s.log.expected.cant(.{ P2.ident(1), .Bound });
        try s.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(1), Move.Wrap });
        if (showdown) try s.log.expected.damage(.{
            P2.ident(1),
            s.expected.p2.get(1),
            s.set(.P2, 1),
            .None,
        });
        try s.log.expected.boost(.{ P2.ident(1), .Rage, 1 });
        try s.log.expected.turn(.{3});
        try expectEqual(Result.Default, try s.update(forced, forced));
        try expectEqual(if (showdown) 2 else 1, s.actual.p2.active.boosts.atk());
        try s.verify();
    }
    // KOing a Raging + Flinched foe before .FlinchedCheck erases FLINCHED asymmetry (no desync)
    {
        const PROC = comptime ranged(77, 256) - 1;
        // zig fmt: off
        var s = Test(
            if (showdown) .{
                HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, PROC,
                HIT, ~CRIT, MIN_DMG,
            } else .{
                ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, PROC,
                ~CRIT, MIN_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Snorlax, .moves = &.{ .Headbutt, .QuickAttack } }},
            &.{
                .{ .species = .Caterpie, .hp = 200, .moves = &.{.Rage} },
                .{ .species = .Chansey, .moves = &.{.Splash} },
            },
        );
        defer s.deinit();

        try s.log.expected.move(.{ P2.ident(1), Move.Rage, P1.ident(1) });
        s.expected.p1.get(1).hp -= 11;
        try s.log.expected.damage(.{ P1.ident(1), s.expected.p1.get(1), s.set(.P1, 1), .None });
        try s.log.expected.move(.{ P1.ident(1), Move.Headbutt, P2.ident(1) });
        s.expected.p2.get(1).hp -= 142;
        try s.log.expected.damage(.{ P2.ident(1), s.expected.p2.get(1), s.set(.P2, 1), .None });
        try s.log.expected.boost(.{ P2.ident(1), .Rage, 1 });
        try s.log.expected.turn(.{2});
        try expectEqual(Result.Default, try s.update(move(1), move(1)));

        try s.log.expected.move(.{ P1.ident(1), Move.QuickAttack, P2.ident(1) });
        s.expected.p2.get(1).hp = 0;
        try s.log.expected.damage(.{ P2.ident(1), s.expected.p2.get(1), s.set(.P2, 1), .None });
        try s.log.expected.faint(.{ P2.ident(1), true });
        try expectEqual(Result{ .p1 = .Pass, .p2 = .Switch }, try s.update(move(2), forced));
        try s.verify();
    }
    // Re-flinching a Raging + Flinched foe sets FLINCHED on both devices (no desync)
    {
        const PROC = comptime ranged(77, 256) - 1;
        // zig fmt: off
        var s = Test(
            if (showdown) .{
                TIE_2, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, PROC,
                TIE_1, HIT, ~CRIT, MIN_DMG, PROC,
            } else .{
                TIE_2, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, PROC,
                TIE_1, ~CRIT, MIN_DMG, HIT, PROC,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Chansey, .moves = &.{.Headbutt} }},
            &.{.{ .species = .Chansey, .moves = &.{.Rage} }},
        );
        defer s.deinit();

        try s.log.expected.move(.{ P2.ident(1), Move.Rage, P1.ident(1) });
        s.expected.p1.get(1).hp -= 22;
        try s.log.expected.damage(.{ P1.ident(1), s.expected.p1.get(1), s.set(.P1, 1), .None });
        try s.log.expected.move(.{ P1.ident(1), Move.Headbutt, P2.ident(1) });
        s.expected.p2.get(1).hp -= 76;
        try s.log.expected.damage(.{ P2.ident(1), s.expected.p2.get(1), s.set(.P2, 1), .None });
        try s.log.expected.boost(.{ P2.ident(1), .Rage, 1 });
        try s.log.expected.turn(.{2});
        try expectEqual(Result.Default, try s.update(move(1), move(1)));

        try s.log.expected.move(.{ P1.ident(1), Move.Headbutt, P2.ident(1) });
        s.expected.p2.get(1).hp -= 76;
        try s.log.expected.damage(.{ P2.ident(1), s.expected.p2.get(1), s.set(.P2, 1), .None });
        try s.log.expected.boost(.{ P2.ident(1), .Rage, 1 });
        try s.log.expected.cant(.{ P2.ident(1), .Flinch });
        try s.log.expected.turn(.{3});
        try expectEqual(Result.Default, try s.update(move(1), forced));
        try s.verify();
    }
    // Putting a Raging + Flinched foe to Sleep leaves FLINCHED asymmetric in WRAM (desyncs on cart)
    {
        const PROC = comptime ranged(77, 256) - 1;
        const SLP_2 = if (showdown) comptime ranged(2, 8) - 1 else 2;
        // zig fmt: off
        var s = Test(
            if (showdown) .{
                TIE_2, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, PROC,
                TIE_1, HIT, SLP_2,
            } else .{
                TIE_2, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, PROC,
                TIE_1, HIT, SLP_2,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Chansey, .moves = &.{ .Headbutt, .Spore } }},
            &.{.{ .species = .Chansey, .moves = &.{.Rage} }},
        );
        defer s.deinit();

        try s.log.expected.move(.{ P2.ident(1), Move.Rage, P1.ident(1) });
        s.expected.p1.get(1).hp -= 22;
        try s.log.expected.damage(.{ P1.ident(1), s.expected.p1.get(1), s.set(.P1, 1), .None });
        try s.log.expected.move(.{ P1.ident(1), Move.Headbutt, P2.ident(1) });
        s.expected.p2.get(1).hp -= 76;
        try s.log.expected.damage(.{ P2.ident(1), s.expected.p2.get(1), s.set(.P2, 1), .None });
        try s.log.expected.boost(.{ P2.ident(1), .Rage, 1 });
        try s.log.expected.turn(.{2});
        try expectEqual(Result.Default, try s.update(move(1), move(1)));

        try s.log.expected.move(.{ P1.ident(1), Move.Spore, P2.ident(1) });
        s.expected.p2.get(1).status = Status.slp(2);
        try s.log.expected.status(.{ P2.ident(1), s.expected.p2.get(1).status, .From, Move.Spore });
        try s.log.expected.cant(.{ P2.ident(1), .Sleep });
        if (!desyncs) try s.log.expected.turn(.{3});
        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try s.update(move(2), forced));
        try s.verify();
    }
}

// Move.Mimic
test "Mimic effect" {
    // While the user remains active, this move is replaced by a random move known by the target,
    // even if the user already knows that move. The copied move keeps the remaining PP for this
    // move, regardless of the copied move's maximum PP. Whenever one PP is used for a copied move,
    // one PP is used for this move.
    var t = Test((if (showdown) .{ HIT, MAX } else .{ HIT, 2 })).init(
        &.{
            .{ .species = .MrMime, .moves = &.{.Mimic} },
            .{ .species = .Abra, .moves = &.{.Splash} },
        },
        &.{.{ .species = .Jigglypuff, .moves = &.{ .Blizzard, .Thunderbolt, .Splash } }},
    );
    defer t.deinit();

    const pp = t.expected.p1.get(1).pp[0];

    try expectEqual(Move.Mimic, t.battle.actual.team(.P1).get(t.actual.p1, 1).moves[0]);
    try expectEqual(pp, t.actual.p1.get(1).pp[0]);

    try t.log.expected.move(.{ P1.ident(1), Move.Mimic, P2.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .Mimic, Move.Splash });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(3)));
    try t.expectProbability(85, 256); // (255/256) * (1/3)
    try expectEqual(Move.Splash, t.actual.p1.active.move(1).id);
    try expectEqual(pp - 1, t.actual.p1.active.move(1).pp);

    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(1), move(3)));
    try t.expectProbability(1, 1);
    try expectEqual(Move.Splash, t.actual.p1.active.move(1).id);
    try expectEqual(pp - 2, t.actual.p1.active.move(1).pp);

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(swtch(2), move(3)));
    try t.expectProbability(1, 1);

    try t.log.expected.switched(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1) });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{5});

    try expectEqual(Result.Default, try t.update(swtch(2), move(3)));
    try t.expectProbability(1, 1);
    try expectEqual(Move.Mimic, t.actual.p1.active.move(1).id);
    try expectEqual(pp - 2, t.actual.p1.active.move(1).pp);

    try t.verify();
}

// Move.LightScreen
test "LightScreen effect" {
    // While the user remains active, its Special is doubled when taking damage. Critical hits
    // ignore this effect. If any Pokemon uses Haze, this effect ends.
    var t = Test((if (showdown)
        .{ HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, CRIT, MIN_DMG }
    else
        .{ ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, CRIT, MIN_DMG, HIT })).init(
        &.{.{ .species = .Chansey, .moves = &.{ .LightScreen, .Splash } }},
        &.{.{ .species = .Vaporeon, .moves = &.{ .WaterGun, .Haze } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.WaterGun, P1.ident(1) });
    t.expected.p1.get(1).hp -= 45;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.LightScreen, P1.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .LightScreen });
    try t.log.expected.turn(.{2});

    // Water Gun does normal damage before Light Screen
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(595, 26624); // (255/256) * (224/256) * (1/39)
    try expect(t.actual.p1.active.volatiles.LightScreen);

    try t.log.expected.move(.{ P2.ident(1), Move.WaterGun, P1.ident(1) });
    t.expected.p1.get(1).hp -= 23;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.turn(.{3});

    // Water Gun's damage is reduced after Light Screen
    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    try t.expectProbability(595, 26624); // (255/256) * (224/256) * (1/39)

    try t.log.expected.move(.{ P2.ident(1), Move.WaterGun, P1.ident(1) });
    try t.log.expected.crit(.{P1.ident(1)});
    t.expected.p1.get(1).hp -= 87;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.turn(.{4});

    // Critical hits ignore Light Screen
    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    try t.expectProbability(85, 26624); // (255/256) * (32/256) * (1/39)

    try t.log.expected.move(.{ P2.ident(1), Move.Haze, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Haze });
    try t.log.expected.clearallboost(.{});
    try t.log.expected.end(.{ P1.ident(1), .LightScreenSilent });
    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.turn(.{5});

    // Haze removes Light Screen
    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    try t.expectProbability(1, 1);
    try expect(!t.actual.p1.active.volatiles.LightScreen);

    try t.verify();
}

// Move.Reflect
test "Reflect effect" {
    // While the user remains active, its Defense is doubled when taking damage. Critical hits
    // ignore this protection. This effect can be removed by Haze.
    var t = Test((if (showdown)
        .{ HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, CRIT, MIN_DMG }
    else
        .{ ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, CRIT, MIN_DMG, HIT })).init(
        &.{.{ .species = .Chansey, .moves = &.{ .Reflect, .Splash } }},
        &.{.{ .species = .Vaporeon, .moves = &.{ .Tackle, .Haze } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.Tackle, P1.ident(1) });
    t.expected.p1.get(1).hp -= 54;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Reflect, P1.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .Reflect });
    try t.log.expected.turn(.{2});

    // Tackle does normal damage before Reflect
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(847, 39936); // (242/256) * (224/256) * (1/39)
    try expect(t.actual.p1.active.volatiles.Reflect);

    try t.log.expected.move(.{ P2.ident(1), Move.Tackle, P1.ident(1) });
    t.expected.p1.get(1).hp -= 28;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.turn(.{3});

    // Tackle's damage is reduced after Reflect
    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    try t.expectProbability(847, 39936); // (242/256) * (224/256) * (1/39)

    try t.log.expected.move(.{ P2.ident(1), Move.Tackle, P1.ident(1) });
    try t.log.expected.crit(.{P1.ident(1)});
    t.expected.p1.get(1).hp -= 104;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.turn(.{4});

    // Critical hits ignore Reflect
    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    try t.expectProbability(121, 39936); // (242/256) * (32/256) * (1/39)

    try t.log.expected.move(.{ P2.ident(1), Move.Haze, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Haze });
    try t.log.expected.clearallboost(.{});
    try t.log.expected.end(.{ P1.ident(1), .ReflectSilent });
    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.turn(.{5});

    // Haze removes Reflect
    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    try t.expectProbability(1, 1);
    try expect(!t.actual.p1.active.volatiles.Reflect);

    try t.verify();
}

// Move.Haze
test "Haze effect" {
    // Resets the stat stages of both Pokemon to 0 and removes stat reductions due to burn and
    // paralysis. Resets Toxic counters to 0 and removes the effect of confusion, Disable, Focus
    // Energy, Leech Seed, Light Screen, Mist, and Reflect from both Pokemon. Removes the opponent's
    // non-volatile status condition.
    const PAR_CAN = MAX;
    const PROC = MIN;
    const CFZ_5 = if (showdown) MAX else 3;
    const CFZ_CAN = if (showdown) comptime ranged(128, 256) - 1 else MIN;

    const haze = comptime metronome(.Haze);
    const ember = comptime metronome(.Ember);

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, HIT,
            HIT, PAR_CAN, HIT, CFZ_5,
            CFZ_CAN, PAR_CAN, haze,
            PAR_CAN, ember, HIT, ~CRIT, MIN_DMG, PROC, PAR_CAN,
        } else .{
            HIT, HIT, HIT, PAR_CAN, HIT, CFZ_5,
            CFZ_CAN, PAR_CAN, haze,
            PAR_CAN, ember, ~CRIT, MIN_DMG, HIT, PROC, PAR_CAN,
        }
    // zig fmt: on
    ).init(
        &.{.{
            .species = .Golbat,
            .moves = &.{ .Toxic, .Agility, .ConfuseRay, .Metronome },
        }},
        &.{.{
            .species = .Exeggutor,
            .moves = &.{ .LeechSeed, .StunSpore, .DoubleTeam, .Splash },
        }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Toxic, P2.ident(1) });
    t.expected.p2.get(1).status = if (showdown) Status.TOX else Status.init(.PSN);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
    try t.log.expected.move(.{ P2.ident(1), Move.LeechSeed, P1.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .LeechSeed });
    t.expected.p2.get(1).hp -= 24;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Poison });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(6183, 8192); // (216/256) * (229/256)
    try expectEqual(278, t.actual.p1.active.stats.spe);
    try expectEqual(1, t.actual.p2.active.volatiles.toxic);

    try t.log.expected.move(.{ P1.ident(1), Move.Agility, P1.ident(1) });
    try t.log.expected.boost(.{ P1.ident(1), .Speed, 2 });
    t.expected.p1.get(1).hp -= 22;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .LeechSeed });
    t.expected.p2.get(1).hp += 22;
    try t.log.expected.heal(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Silent });
    try t.log.expected.move(.{ P2.ident(1), Move.StunSpore, P1.ident(1) });
    t.expected.p1.get(1).status = Status.init(.PAR);
    try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
    t.expected.p2.get(1).hp -= 48;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Poison });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    try t.expectProbability(191, 256);
    try expectEqual(2, t.actual.p1.active.boosts.spe());
    try expectEqual(139, t.actual.p1.active.stats.spe);
    try expectEqual(2, t.actual.p2.active.volatiles.toxic);

    try t.log.expected.move(.{ P2.ident(1), Move.DoubleTeam, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Evasion, 1 });
    t.expected.p2.get(1).hp -= 72;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Poison });
    try t.log.expected.move(.{ P1.ident(1), Move.ConfuseRay, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Confusion });
    t.expected.p1.get(1).hp -= 22;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .LeechSeed });
    t.expected.p2.get(1).hp += 22;
    try t.log.expected.heal(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Silent });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(3), move(3)));
    try t.expectProbability(4053, 8192); // (193/256) * (168/256)
    try expectEqual(1, t.actual.p2.active.boosts.evasion());
    try expect(t.actual.p2.active.volatiles.Confusion);
    try expectEqual(3, t.actual.p2.active.volatiles.toxic);

    try t.log.expected.activate(.{ P2.ident(1), .Confusion });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    t.expected.p2.get(1).hp -= 96;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Poison });
    try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
    try t.log.expected.move(.{ P1.ident(1), Move.Haze, P1.ident(1), Move.Metronome });
    try t.log.expected.activate(.{ P1.ident(1), .Haze });
    try t.log.expected.clearallboost(.{});
    if (showdown) {
        try t.log.expected.end(.{ P1.ident(1), .LeechSeedSilent });
        try t.log.expected.curestatus(.{ P2.ident(1), t.expected.p2.get(1).status, .Silent });
    } else {
        try t.log.expected.curestatus(.{ P2.ident(1), t.expected.p2.get(1).status, .Silent });
        try t.log.expected.end(.{ P1.ident(1), .LeechSeedSilent });
    }
    t.expected.p2.get(1).status = 0;
    try t.log.expected.end(.{ P2.ident(1), .ConfusionSilent });
    if (showdown) try t.log.expected.end(.{ P2.ident(1), .ToxicSilent });
    try t.log.expected.turn(.{5});

    try expectEqual(Result.Default, try t.update(move(4), move(4)));
    try t.expectProbability(193, 83456); // (1/2) * (193/256) * (1/163)
    try expect(!t.actual.p1.active.volatiles.LeechSeed);
    try expectEqual(0, t.actual.p1.active.boosts.spe());
    try expectEqual(278, t.actual.p1.active.stats.spe);
    try expectEqual(if (showdown) 0 else 4, t.actual.p2.active.volatiles.toxic);
    try expect(!t.actual.p2.active.volatiles.Confusion);
    try expectEqual(0, t.actual.p2.active.boosts.evasion());

    try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
    try t.log.expected.move(.{ P1.ident(1), Move.Ember, P2.ident(1), Move.Metronome });
    try t.log.expected.supereffective(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 42;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    t.expected.p2.get(1).status = Status.init(.BRN);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    t.expected.p2.get(1).hp -= 24;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Burn });
    try t.log.expected.turn(.{6});

    try expectEqual(Result.Default, try t.update(move(4), move(4)));
    // (193/256) * (1/163) * (255/256) * (211/256) * (1/39) * (26/256)
    try t.expectProbability(3461455, 350039834624);
    try expectEqual(if (showdown) 0 else 4, t.actual.p2.active.volatiles.toxic);

    try t.log.expected.move(.{ P1.ident(1), Move.Agility, P1.ident(1) });
    try t.log.expected.boost(.{ P1.ident(1), .Speed, 2 });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    t.expected.p2.get(1).hp -= 24;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Burn });
    try t.log.expected.turn(.{7});

    const result = Result.Default;
    try expectEqual(result, try t.update(move(2), move(4)));
    try t.expectProbability(193, 256);
    try expectEqual(2, t.actual.p1.active.boosts.spe());
    try expectEqual(556, t.actual.p1.active.stats.spe);

    try t.verify();

    // Haze restores a Transformed Pokémon's atk/def/spe/spc to the transformed target's
    // unmodified stats (even if the target switched out), while preserving its own max HP.
    {
        var s = Test(.{ TIE_2, TIE_1 }).init(
            &.{.{ .species = .Ditto, .moves = &.{.Transform} }},
            &.{
                .{ .species = .Articuno, .moves = &.{ .Agility, .Haze, .Splash } },
                .{ .species = .Mew, .moves = &.{.Haze} },
            },
        );
        defer s.deinit();

        const hp = s.set(.P1, 1).stats.hp;
        const expected = s.set(.P2, 1).stats;

        // Articuno boosts Speed and Ditto transforms into it
        try s.log.expected.move(.{ P2.ident(1), Move.Agility, P2.ident(1) });
        try s.log.expected.boost(.{ P2.ident(1), .Speed, 2 });
        try s.log.expected.move(.{ P1.ident(1), Move.Transform, P2.ident(1) });
        try s.log.expected.transform(.{ P1.ident(1), P2.ident(1) });
        try s.log.expected.turn(.{2});

        try expectEqual(Result.Default, try s.update(move(1), move(1)));
        try s.expectProbability(1, 1);

        // Target uses Haze on Transformed Ditto
        try s.log.expected.move(.{ P2.ident(1), Move.Haze, P2.ident(1) });
        try s.log.expected.activate(.{ P2.ident(1), .Haze });
        try s.log.expected.clearallboost(.{});
        try s.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try s.log.expected.activate(.{ P1.ident(1), .Splash });
        try s.log.expected.turn(.{3});

        try expectEqual(Result.Default, try s.update(move(3), move(2)));
        try s.expectProbability(1, 2);
        try expectEqual(data.Stats(u16){
            .hp = hp,
            .atk = expected.atk,
            .def = expected.def,
            .spe = expected.spe,
            .spc = expected.spc,
        }, s.actual.p1.active.stats);

        // Transformed Ditto boosts Speed
        try s.log.expected.move(.{ P1.ident(1), Move.Agility, P1.ident(1) });
        try s.log.expected.boost(.{ P1.ident(1), .Speed, 2 });
        try s.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try s.log.expected.activate(.{ P2.ident(1), .Splash });
        try s.log.expected.turn(.{4});

        try expectEqual(Result.Default, try s.update(move(1), move(3)));
        try s.expectProbability(1, 2);

        // Transformed Ditto uses Haze itself
        try s.log.expected.move(.{ P1.ident(1), Move.Haze, P1.ident(1) });
        try s.log.expected.activate(.{ P1.ident(1), .Haze });
        try s.log.expected.clearallboost(.{});
        try s.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try s.log.expected.activate(.{ P2.ident(1), .Splash });
        try s.log.expected.turn(.{5});

        try expectEqual(Result.Default, try s.update(move(2), move(3)));
        try s.expectProbability(1, 1);
        try expectEqual(data.Stats(u16){
            .hp = hp,
            .atk = expected.atk,
            .def = expected.def,
            .spe = expected.spe,
            .spc = expected.spc,
        }, s.actual.p1.active.stats);

        // Articuno switches to Mew while Ditto boosts Speed
        try s.log.expected.switched(.{ P2.ident(2), s.expected.p2.get(2), s.set(.P2, 2) });
        try s.log.expected.move(.{ P1.ident(1), Move.Agility, P1.ident(1) });
        try s.log.expected.boost(.{ P1.ident(1), .Speed, 2 });
        try s.log.expected.turn(.{6});

        try expectEqual(Result.Default, try s.update(move(1), swtch(2)));
        try s.expectProbability(1, 1);

        // Mew uses Haze after Articuno switched out; Ditto restores Articuno's unmodified stats
        try s.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try s.log.expected.activate(.{ P1.ident(1), .Splash });
        try s.log.expected.move(.{ P2.ident(2), Move.Haze, P2.ident(2) });
        try s.log.expected.activate(.{ P2.ident(2), .Haze });
        try s.log.expected.clearallboost(.{});
        try s.log.expected.turn(.{7});

        try expectEqual(Result.Default, try s.update(move(3), move(1)));
        try s.expectProbability(1, 1);
        try expectEqual(data.Stats(u16){
            .hp = hp,
            .atk = expected.atk,
            .def = expected.def,
            .spe = expected.spe,
            .spc = expected.spc,
        }, s.actual.p1.active.stats);

        try s.verify();
    }
}

// Move.Bide
test "Bide effect" {
    // The user spends two or three turns locked into this move and then, on the second or third
    // turn after using this move, the user attacks the opponent, inflicting double the damage in HP
    // it lost during those turns. This move ignores type immunity and cannot be avoided even if the
    // target is using Dig or Fly. The user can choose to switch out during the effect. If the user
    // switches out or is prevented from moving during this move's use, the effect ends. During the
    // effect, if the opposing Pokemon switches out or uses Confuse Ray, Conversion, Focus Energy,
    // Glare, Haze, Leech Seed, Light Screen, Mimic, Mist, Poison Gas, Poison Powder, Recover,
    // Reflect, Rest, Soft-Boiled, Splash, Stun Spore, Substitute, Supersonic, Splash, Thunder
    // Wave, Toxic, or Transform, the previous damage dealt to the user will be added to the total.
    {
        const BIDE_3 = MAX;
        const CFZ_3 = if (showdown) comptime ranged(2, 6 - 2) - 1 else 1;
        const CFZ_CAN = if (showdown) comptime ranged(128, 256) - 1 else MIN;

        // zig fmt: off
        var t = Test(
        if (showdown) .{
            BIDE_3, HIT, HIT, HIT, ~CRIT, MIN_DMG, BIDE_3, HIT, HIT, CFZ_3, CFZ_CAN,
        } else .{
            BIDE_3, HIT, HIT, ~CRIT, MIN_DMG, HIT, BIDE_3, HIT, HIT, CFZ_3, CFZ_CAN,
        }
        // zig fmt: on
        ).init(
            &.{
                .{ .species = .Chansey, .moves = &.{ .Bide, .Splash } },
                .{ .species = .Onix, .moves = &.{.Bide} },
            },
            &.{
                .{ .species = .Magnemite, .moves = &.{.SonicBoom} },
                .{ .species = .Dugtrio, .moves = &.{.Dig} },
                .{ .species = .Haunter, .moves = &.{ .NightShade, .ConfuseRay } },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Bide, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Bide });
        try t.log.expected.move(.{ P2.ident(1), Move.SonicBoom, P1.ident(1) });
        t.expected.p1.get(1).hp -= 20;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(229, 256);

        var n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{ swtch(2), forced }, choices[0..n]);

        try t.log.expected.activate(.{ P1.ident(1), .Bide });
        try t.log.expected.move(.{ P2.ident(1), Move.SonicBoom, P1.ident(1) });
        t.expected.p1.get(1).hp -= 20;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(forced, move(1)));
        try t.expectProbability(229, 256);

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.activate(.{ P1.ident(1), .Bide });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(forced, swtch(2)));
        try t.expectProbability(1, 2);

        try t.log.expected.move(.{ P2.ident(2), Move.Dig, ID{} });
        try t.log.expected.laststill(.{});
        try t.log.expected.prepare(.{ P2.ident(2), Move.Dig });
        try t.log.expected.end(.{ P1.ident(1), .Bide });
        t.expected.p2.get(2).hp -= 120;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
        try t.log.expected.turn(.{5});

        try expectEqual(Result.Default, try t.update(forced, move(1)));
        try t.expectProbability(1, 1);

        n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2) }, choices[0..n]);

        try t.log.expected.move(.{ P2.ident(2), Move.Dig, P1.ident(1), Move.Dig });
        t.expected.p1.get(1).hp -= 256;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Bide, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Bide });
        try t.log.expected.turn(.{6});

        try expectEqual(Result.Default, try t.update(move(1), forced));
        try t.expectProbability(4165, 212992); // (255/256) * (196/256) * (1/39)

        try t.log.expected.switched(.{ P2.ident(3), t.expected.p2.get(3), t.set(.P2, 3) });
        try t.log.expected.activate(.{ P1.ident(1), .Bide });
        try t.log.expected.turn(.{7});

        try expectEqual(Result.Default, try t.update(forced, swtch(3)));
        try t.expectProbability(1, 1);

        try t.log.expected.move(.{ P2.ident(3), Move.NightShade, P1.ident(1) });
        t.expected.p1.get(1).hp -= 100;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.activate(.{ P1.ident(1), .Bide });
        try t.log.expected.turn(.{8});

        try expectEqual(Result.Default, try t.update(forced, move(1)));
        try t.expectProbability(255, 512); // (255/256) * (1/2)

        try t.log.expected.move(.{ P2.ident(3), Move.ConfuseRay, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Confusion });
        try t.log.expected.activate(.{ P1.ident(1), .Confusion });
        try t.log.expected.end(.{ P1.ident(1), .Bide });
        t.expected.p2.get(3).hp = 0;
        try t.log.expected.damage(.{ P2.ident(3), t.expected.p2.get(3), t.set(.P2, 3), .None });
        try t.log.expected.faint(.{ P2.ident(3), true });

        try expectEqual(Result{ .p1 = .Pass, .p2 = .Switch }, try t.update(forced, move(2)));
        try t.expectProbability(255, 512); // (255/256) * (1/2)
        try expectEqual(PP.init(14, 3), t.actual.p1.get(1).pp[0]);

        try t.verify();
    }
    // failure
    {
        const BIDE_2 = MIN;
        var t = Test(.{ HIT, BIDE_2 }).init(
            &.{.{ .species = .Wartortle, .moves = &.{ .SeismicToss, .Splash } }},
            &.{.{ .species = .Pinsir, .level = 50, .moves = &.{.Bide} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.SeismicToss, P2.ident(1) });
        t.expected.p2.get(1).hp -= 100;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Bide, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Bide });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(255, 256);

        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
        try t.log.expected.activate(.{ P2.ident(1), .Bide });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(2), forced));
        try t.expectProbability(1, 1);

        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
        try t.log.expected.end(.{ P2.ident(1), .Bide });
        try t.log.expected.fail(.{ P2.ident(1), .None });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(move(2), forced));
        try t.expectProbability(1, 2);
        try t.verify();
    }
    // 16-bit unleash overflow (32768 * 2 wraps to 0 on cartridge, saturates on Pokémon Showdown)
    {
        const BIDE_2 = MIN;
        const BIDE_3 = MAX;
        // zig fmt: off
        var t = Test(if (showdown) .{
            BIDE_3, HIT, CRIT, MAX_DMG, BIDE_2,
        } else .{
            BIDE_3, CRIT, MAX_DMG, HIT, BIDE_2,
        // zig fmt: on
        }).init(
            &.{.{ .species = .Shellder, .moves = &.{ .Substitute, .Surf, .Bide, .Splash } }},
            &.{.{ .species = .Onix, .level = 25, .moves = &.{ .Substitute, .Bide, .Splash } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Substitute, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Substitute });
        t.expected.p1.get(1).hp -= 65;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Substitute });
        t.expected.p2.get(1).hp -= 18;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 1);

        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
        try t.log.expected.move(.{ P2.ident(1), Move.Bide, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Bide });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(4), move(2)));
        try t.expectProbability(1, 1);

        // Max-roll critical Surf breaks Onix's Substitute for exactly 4096 damage
        try t.log.expected.move(.{ P1.ident(1), Move.Surf, P2.ident(1) });
        try t.log.expected.crit(.{P2.ident(1)});
        try t.log.expected.supereffective(.{P2.ident(1)});
        try t.log.expected.end(.{ P2.ident(1), .Substitute });
        try t.log.expected.activate(.{ P2.ident(1), .Bide });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(move(2), forced));
        try t.expectProbability(425, 212992); // (255/256) * (20/256) * (1/39)
        try expectEqual(4096, t.battle.actual.state.last_damage);

        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
        try t.log.expected.activate(.{ P2.ident(1), .Bide });
        try t.log.expected.turn(.{5});

        try expectEqual(Result.Default, try t.update(move(4), forced));
        try t.expectProbability(1, 2);
        try expectEqual(8192, t.actual.p2.active.volatiles.state);

        try t.log.expected.move(.{ P1.ident(1), Move.Bide, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Bide });
        try t.log.expected.end(.{ P2.ident(1), .Bide });
        try t.log.expected.end(.{ P1.ident(1), .Substitute });
        try t.log.expected.turn(.{6});

        try expectEqual(Result.Default, try t.update(move(3), forced));
        try t.expectProbability(1, 1);
        try expectEqual(16384, t.battle.actual.state.last_damage);

        try t.log.expected.activate(.{ P1.ident(1), .Bide });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{7});

        try expectEqual(Result.Default, try t.update(forced, move(3)));
        try t.expectProbability(1, 1);
        try expectEqual(16384, t.actual.p1.active.volatiles.state);

        // Shellder accumulates 16384 + 16384 = 32768 (0x8000) before doubling on unleash
        try t.log.expected.end(.{ P1.ident(1), .Bide });
        if (showdown) {
            t.expected.p2.get(1).hp = 0;
            try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
            try t.log.expected.faint(.{ P2.ident(1), false });
            try t.log.expected.win(.{.P1});
            try expectEqual(Result.Win, try t.update(forced, move(3)));
            try expectEqual(0, t.actual.p2.get(1).hp);
        } else {
            try t.log.expected.fail(.{ P1.ident(1), .None });
            try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
            try t.log.expected.activate(.{ P2.ident(1), .Splash });
            try t.log.expected.turn(.{8});
            try expectEqual(Result.Default, try t.update(forced, move(3)));
            try expectEqual(57, t.actual.p2.get(1).hp);
        }
        try t.expectProbability(1, 2);
        try t.verify();
    }
}

// Move.Metronome
test "Metronome effect" {
    if (!pkmn.options.miss) return error.SkipZigTest;
    // A random move is selected for use, other than Metronome or Struggle.
    const MIN_WRAP = MIN;
    const THRASH_3 = if (showdown) comptime ranged(1, 4 - 2) - 1 else MIN;
    const CFZ_2 = MIN;
    const CFZ_CAN = if (showdown) comptime ranged(128, 256) - 1 else MIN;
    const MIMIC_2 = if (showdown) MAX else 1;
    const DISABLE_MOVE_2 = if (showdown) comptime ranged(2, 3) - 1 else 1;
    const DISABLE_DURATION_3 = comptime ranged(3, 9 - 1) - 1;

    const wrap = comptime metronome(.Wrap);
    const petal_dance = comptime metronome(.PetalDance);
    const mimic = comptime metronome(.Mimic);
    const disable = comptime metronome(.Disable);
    const rage = comptime metronome(.Rage);

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            wrap, HIT, ~CRIT, MIN_DMG, MIN_WRAP,
            petal_dance, THRASH_3, HIT, ~CRIT, MIN_DMG,
            ~HIT, CFZ_2, ~HIT,
            CFZ_CAN, mimic, HIT, MIMIC_2, disable, HIT,
            DISABLE_MOVE_2, DISABLE_DURATION_3,
            rage, HIT, ~CRIT, MIN_DMG,
        } else .{
            wrap, MIN_WRAP, ~CRIT, MIN_DMG, HIT,
            petal_dance, THRASH_3, ~CRIT, MIN_DMG, HIT,
            ~CRIT, MIN_DMG, ~HIT, CFZ_2, ~CRIT, MIN_DMG, ~HIT,
            CFZ_CAN, mimic, HIT, MIMIC_2, disable,
            HIT, DISABLE_MOVE_2, DISABLE_DURATION_3,
            rage, ~CRIT, MIN_DMG, HIT,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Clefable, .moves = &.{ .Metronome, .Splash } }},
        &.{.{ .species = .Primeape, .moves = &.{ .Metronome, .Mimic, .FurySwipes } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.Metronome, P2.ident(1) });
    try t.log.expected.move(.{ P2.ident(1), Move.Wrap, P1.ident(1), Move.Metronome });
    t.expected.p1.get(1).hp -= 14;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.cant(.{ P1.ident(1), .Bound });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1881, 17358848); // (1/163) * (216/256) * (209/256) * (1/39)

    var n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);

    try t.log.expected.move(.{ P2.ident(1), Move.Wrap, P1.ident(1), Move.Wrap });
    t.expected.p1.get(1).hp -= 14;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    if (!showdown) try t.log.expected.cant(.{ P1.ident(1), .Bound });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(forced, forced));
    try t.expectProbability(3, 8);

    try t.log.expected.move(.{ P2.ident(1), Move.Metronome, P2.ident(1) });
    try t.log.expected.move(.{ P2.ident(1), Move.PetalDance, P1.ident(1), Move.Metronome });
    t.expected.p1.get(1).hp -= 41;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    try t.expectProbability(17765, 138870784); // (1/163) * (255/256) * (209/256) * (1/39)

    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);

    try t.log.expected.move(.{ P2.ident(1), Move.PetalDance, P1.ident(1), Move.PetalDance });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P2.ident(1)});
    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.turn(.{5});

    try expectEqual(Result.Default, try t.update(move(2), forced));
    try t.expectProbability(1, 256);

    try t.log.expected.move(.{ P2.ident(1), Move.PetalDance, P1.ident(1), Move.PetalDance });
    try t.log.expected.start(.{ P2.ident(1), .ConfusionSilent });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P2.ident(1)});
    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.turn(.{6});

    try expectEqual(Result.Default, try t.update(move(2), forced));
    try t.expectProbability(1, 512); // (1/2) * (1/256)

    try t.log.expected.activate(.{ P2.ident(1), .Confusion });
    try t.log.expected.move(.{ P2.ident(1), Move.Metronome, P2.ident(1) });
    try t.log.expected.move(.{ P2.ident(1), Move.Mimic, P1.ident(1), Move.Metronome });
    try t.log.expected.start(.{ P2.ident(1), .Mimic, Move.Splash });
    try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
    try t.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1), Move.Metronome });
    try t.log.expected.start(.{ P2.ident(1), .Disable, Move.Mimic });
    try t.log.expected.turn(.{7});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    // (1/2) ** 2 * (1/163) ** 2 * (255/256) * (140/256) * (1/3)
    try t.expectProbability(2975, 1741225984);

    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ move(1), move(3) }, choices[0..n]);

    try t.log.expected.end(.{ P2.ident(1), .Confusion });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
    try t.log.expected.move(.{ P1.ident(1), Move.Rage, P2.ident(1), Move.Metronome });
    t.expected.p2.get(1).hp -= 25;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{8});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    // (7/8) * (1/4) * (1/163) * (255/256) * (226/256) * (1/39)
    try t.expectProbability(67235, 2221932544);

    n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ move(1), move(3) }, choices[0..n]);

    try t.verify();
}

// Move.MirrorMove
test "MirrorMove effect" {
    // The user uses the last move used by the target. Fails if the target has not made a move, or
    // if the last move used was Mirror Move.
    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG,
            HIT, ~CRIT, MIN_DMG, ~CRIT, MIN_DMG,
            ~CRIT, MIN_DMG, ~CRIT, MIN_DMG,
            ~CRIT, MIN_DMG, ~HIT, ~HIT,
        } else .{
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG,
            ~CRIT, MIN_DMG, ~CRIT, MIN_DMG,
            ~CRIT, MIN_DMG, ~CRIT, MIN_DMG, ~HIT,
            ~CRIT, MIN_DMG, ~CRIT, MIN_DMG, ~HIT,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Fearow, .moves = &.{ .MirrorMove, .Peck, .Fly } }},
        &.{
            .{ .species = .Pidgeot, .moves = &.{ .MirrorMove, .Swift } },
            .{ .species = .Pidgeotto, .moves = &.{.Gust} },
        },
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1) });
    try t.log.expected.fail(.{ P1.ident(1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.MirrorMove, P2.ident(1) });
    try t.log.expected.fail(.{ P2.ident(1), .None });
    try t.log.expected.turn(.{2});

    // Can't Mirror Move if no move has been used or if Mirror Move is last used
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);
    try expectEqual(if (showdown) Move.MirrorMove else Move.None, t.actual.p1.last_selected_move);
    try expectEqual(Move.MirrorMove, t.actual.p2.last_selected_move);
    try expectEqual(Move.MirrorMove, t.actual.p1.last_used_move);
    try expectEqual(Move.MirrorMove, t.actual.p2.last_used_move);
    try expectEqual(PP.init(31, 3), t.actual.p1.get(1).pp[0]);
    try expectEqual(PP.init(31, 3), t.actual.p2.get(1).pp[0]);

    try t.log.expected.move(.{ P1.ident(1), Move.Peck, P2.ident(1) });
    t.expected.p2.get(1).hp -= 43;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.MirrorMove, P2.ident(1) });
    try t.log.expected.move(.{ P2.ident(1), Move.Peck, P1.ident(1), Move.MirrorMove });
    t.expected.p1.get(1).hp -= 44;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{3});

    // Can Mirror Move regular attacks
    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    // (255/256) ** 2 * (206/256) * (211/256) * (1/39) ** 2
    try t.expectProbability(157020925, 362924736512);
    try expectEqual(Move.Peck, t.actual.p1.last_used_move);
    try expectEqual(Move.Peck, t.actual.p2.last_used_move);
    try expectEqual(PP.init(31, 3), t.actual.p1.get(1).pp[0]);
    try expectEqual(PP.init(30, 3), t.actual.p2.get(1).pp[0]);

    try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1) });
    try t.log.expected.move(.{ P1.ident(1), Move.Peck, P2.ident(1), Move.MirrorMove });
    t.expected.p2.get(1).hp -= 43;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Swift, P1.ident(1) });
    t.expected.p1.get(1).hp -= 74;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    // (255/256) * (206/256) * (211/256) * (1/39) ** 2
    try t.expectProbability(1847305, 4253024256);
    try expectEqual(Move.Peck, t.actual.p1.last_used_move);
    try expectEqual(Move.Swift, t.actual.p2.last_used_move);
    try expectEqual(PP.init(30, 3), t.actual.p1.get(1).pp[0]);
    try expectEqual(PP.init(30, 3), t.actual.p2.get(1).pp[0]);

    try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1) });
    try t.log.expected.move(.{ P1.ident(1), Move.Swift, P2.ident(1), Move.MirrorMove });
    t.expected.p2.get(1).hp -= 74;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.MirrorMove, P2.ident(1) });
    try t.log.expected.move(.{ P2.ident(1), Move.Swift, P1.ident(1), Move.MirrorMove });
    t.expected.p1.get(1).hp -= 74;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{5});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(21733, 49840128); // (206/256) * (211/256) * (1/39) ** 2

    try expectEqual(Move.Swift, t.actual.p1.last_used_move);
    try expectEqual(Move.Swift, t.actual.p2.last_used_move);
    try expectEqual(PP.init(29, 3), t.actual.p1.get(1).pp[0]);
    try expectEqual(PP.init(29, 3), t.actual.p2.get(1).pp[0]);

    try t.log.expected.move(.{ P1.ident(1), Move.Fly, ID{} });
    try t.log.expected.laststill(.{});
    try t.log.expected.prepare(.{ P1.ident(1), Move.Fly });
    try t.log.expected.move(.{ P2.ident(1), Move.MirrorMove, P2.ident(1) });
    try t.log.expected.move(.{ P2.ident(1), Move.Swift, P1.ident(1), Move.MirrorMove });
    t.expected.p1.get(1).hp -= 74;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{6});

    // Should actually copy Swift and not Fly
    try expectEqual(Result.Default, try t.update(move(3), move(1)));
    try t.expectProbability(211, 9984); // (211/256) * (1/39)
    try expectEqual(Move.Swift, t.actual.p1.last_used_move);
    try expectEqual(Move.Swift, t.actual.p2.last_used_move);
    try expectEqual(PP.init(29, 3), t.actual.p1.get(1).pp[0]);
    try expectEqual(PP.init(28, 3), t.actual.p2.get(1).pp[0]);

    try t.log.expected.move(.{ P1.ident(1), Move.Fly, P2.ident(1), Move.Fly });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P1.ident(1)});
    try t.log.expected.move(.{ P2.ident(1), Move.MirrorMove, P2.ident(1) });
    try t.log.expected.move(.{ P2.ident(1), Move.Fly, ID{}, Move.MirrorMove });
    try t.log.expected.laststill(.{});
    try t.log.expected.prepare(.{ P2.ident(1), Move.Fly });
    try t.log.expected.turn(.{7});

    try expectEqual(Result.Default, try t.update(forced, move(1)));
    try t.expectProbability(7, 128); // (14/256)
    try expectEqual(Move.Fly, t.actual.p1.last_used_move);
    try expectEqual(Move.MirrorMove, t.actual.p2.last_used_move);
    try expectEqual(PP.init(29, 3), t.actual.p1.get(1).pp[0]);
    try expectEqual(PP.init(28, 3), t.actual.p2.get(1).pp[0]);

    try t.log.expected.move(.{ P1.ident(1), Move.Peck, P2.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P1.ident(1)});
    try t.log.expected.move(.{ P2.ident(1), Move.Fly, P1.ident(1), Move.Fly });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P2.ident(1)});
    try t.log.expected.turn(.{8});

    try expectEqual(Result.Default, try t.update(move(2), forced));
    try t.expectProbability(7, 128); // (14/256)
    try expectEqual(PP.init(29, 3), t.actual.p1.get(1).pp[0]);
    try expectEqual(PP.init(27, 3), t.actual.p2.get(1).pp[0]);

    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1) });
    try t.log.expected.fail(.{ P1.ident(1), .None });
    try t.log.expected.turn(.{9});

    // Switching resets last used moves
    try expectEqual(Result.Default, try t.update(move(1), swtch(2)));
    try t.expectProbability(1, 1);
    try expectEqual(Move.MirrorMove, t.actual.p1.last_used_move);
    try expectEqual(Move.None, t.actual.p2.last_used_move);
    try expectEqual(PP.init(28, 3), t.actual.p1.get(1).pp[0]);

    try t.verify();

    // Copying Struggle does not refund Mirror Move PP on Pokémon Showdown
    {
        var u = Test(if (showdown)
            .{ HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG }
        else
            .{ ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT }).init(
            &.{.{ .species = .Pidgeot, .moves = &.{.MirrorMove} }},
            &.{.{ .species = .Fearow, .moves = &.{.Gust} }},
        );
        defer u.deinit();

        u.actual.p2.get(1).pp[0] = 0;
        try u.start();

        try u.log.expected.move(.{ P2.ident(1), Move.Struggle, P1.ident(1) });
        u.expected.p1.get(1).hp -= 61;
        try u.log.expected.damage(.{ P1.ident(1), u.expected.p1.get(1), u.set(.P1, 1), .None });
        u.expected.p2.get(1).hp -= 30;
        try u.log.expected.damage(.{ P2.ident(1), u.expected.p2.get(1), u.set(.P2, 1), .Recoil });
        try u.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1) });
        try u.log.expected.move(.{ P1.ident(1), Move.Struggle, P2.ident(1), Move.MirrorMove });
        u.expected.p2.get(1).hp -= 62;
        try u.log.expected.damage(.{ P2.ident(1), u.expected.p2.get(1), u.set(.P2, 1), .None });
        u.expected.p1.get(1).hp -= 31;
        try u.log.expected.damage(.{ P1.ident(1), u.expected.p1.get(1), u.set(.P1, 1), .Recoil });
        try u.log.expected.turn(.{2});

        try expectEqual(Result.Default, try u.update(move(1), move(0)));
        // (255/256) ** 2 * (206/256) * (211/256) * (1/39) ** 2
        try u.expectProbability(157020925, 362924736512);
        try expectEqual(PP.init(if (showdown) 31 else 32, 3), u.actual.p1.active.move(1).pp);
        try expectEqual(PP.init(if (showdown) 31 else 32, 3), u.actual.p1.get(1).pp[0]);
        try u.verify();
    }
}

// Move.{SelfDestruct,Explosion}
test "Explode effect" {
    // The user faints after using this move, unless the target's substitute was broken by the
    // damage. The target's Defense is halved during damage calculation.
    var t = Test((if (showdown)
        .{ HIT, HIT, ~CRIT, MAX_DMG, HIT, ~CRIT, MAX_DMG }
    else
        .{ HIT, ~CRIT, MAX_DMG, HIT, ~CRIT, MAX_DMG, HIT, ~CRIT, HIT })).init(
        &.{
            .{ .species = .Electrode, .level = 80, .moves = &.{ .Explosion, .Toxic } },
            .{ .species = .Onix, .moves = &.{.SelfDestruct} },
        },
        &.{
            .{ .species = .Chansey, .moves = &.{ .Substitute, .Splash } },
            .{ .species = .Gengar, .moves = &.{.NightShade} },
        },
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Toxic, P2.ident(1) });
    t.expected.p2.get(1).status = if (showdown) Status.TOX else Status.init(.PSN);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Substitute });
    t.expected.p2.get(1).hp -= 175;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    t.expected.p2.get(1).hp -= 43;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Poison });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    try t.expectProbability(27, 32); // (216/256)

    try t.log.expected.move(.{ P1.ident(1), Move.Explosion, P2.ident(1) });
    try t.log.expected.end(.{ P2.ident(1), .Substitute });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    t.expected.p2.get(1).hp -= 86;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Poison });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    try t.expectProbability(7905, 425984); // (255/256) * (186/256) * (1/39)

    try t.log.expected.move(.{ P1.ident(1), Move.Explosion, P2.ident(1) });
    t.expected.p2.get(1).hp -= 342;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    t.expected.p1.get(1).hp = 0;
    try t.log.expected.faint(.{ P1.ident(1), true });

    try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try t.update(move(1), move(2)));
    try t.expectProbability(7905, 425984); // (255/256) * (186/256) * (1/39)

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(swtch(2), .{}));
    try t.expectProbability(1, 1);

    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    try t.log.expected.move(.{ P1.ident(2), Move.SelfDestruct, P2.ident(2) });
    try t.log.expected.immune(.{ P2.ident(2), .None });
    t.expected.p1.get(2).hp = 0;
    try t.log.expected.faint(.{ P1.ident(2), false });
    try t.log.expected.win(.{.P2});

    try expectEqual(Result.Lose, try t.update(move(1), swtch(2)));
    try t.expectProbability(1, 1);
    try t.verify();
}

// Move.Swift
test "Swift effect" {
    // This move does not check accuracy and hits even if the target is using Dig or Fly.
    var t = Test(.{ ~CRIT, MIN_DMG }).init(
        &.{.{ .species = .Eevee, .moves = &.{.Swift} }},
        &.{.{ .species = .Diglett, .moves = &.{.Dig} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.Dig, ID{} });
    try t.log.expected.laststill(.{});
    try t.log.expected.prepare(.{ P2.ident(1), Move.Dig });
    try t.log.expected.move(.{ P1.ident(1), Move.Swift, P2.ident(1) });
    t.expected.p2.get(1).hp -= 91;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(229, 9984); // (229/256) * (1/39)

    try t.verify();
}

// Move.Transform
test "Transform effect" {
    // The user transforms into the target. The target's current stats, stat stages, types, moves,
    // DVs, species, and sprite are copied. The user's level and HP remain the same and each copied
    // move receives only 5 PP. This move can hit a target using Dig or Fly.
    const no_crit = if (showdown) comptime ranged(Species.chance(.Articuno), 256) else 6;
    const no_crit_ditto = if (showdown) comptime ranged(Species.chance(.Ditto), 256) else 4;
    const DVS: data.DVs = .{ .atk = 0, .def = 0, .spe = 0, .spc = 0 };

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            TIE_1, ~HIT, TIE_2, HIT, no_crit, MIN_DMG, HIT, no_crit, MIN_DMG, TIE_2,
            TIE_2, HIT, no_crit_ditto, MIN_DMG,
        } else .{
            TIE_1, ~CRIT, MIN_DMG, ~CRIT, MIN_DMG, ~HIT,
            TIE_2, no_crit, MIN_DMG, HIT, no_crit, MIN_DMG, HIT,
            TIE_2,
            TIE_2, no_crit_ditto, MIN_DMG, HIT,
        }
    // zig fmt: on
    ).init(
        &.{
            .{ .species = .Mew, .level = 50, .moves = &.{ .SwordsDance, .Transform } },
            .{ .species = .Ditto, .dvs = DVS, .moves = &.{.Transform} },
        },
        &.{.{ .species = .Articuno, .moves = &.{ .Agility, .Fly, .Peck } }},
    );
    defer t.deinit();

    const pp = t.expected.p1.get(1).pp[1];

    try t.log.expected.move(.{ P2.ident(1), Move.Agility, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Speed, 2 });
    try t.log.expected.move(.{ P1.ident(1), Move.SwordsDance, P1.ident(1) });
    try t.log.expected.boost(.{ P1.ident(1), .Attack, 2 });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);
    try expectEqual(2, t.actual.p1.active.boosts.atk());
    try expectEqual(2, t.actual.p2.active.boosts.spe());

    try t.log.expected.move(.{ P2.ident(1), Move.Fly, ID{} });
    try t.log.expected.laststill(.{});
    try t.log.expected.prepare(.{ P2.ident(1), Move.Fly });
    try t.log.expected.move(.{ P1.ident(1), Move.Transform, P2.ident(1) });
    try t.log.expected.transform(.{ P1.ident(1), P2.ident(1) });
    try t.log.expected.turn(.{3});

    // Transform can hit an invulnerable target
    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    try t.expectProbability(1, 1);

    // Transform should copy species, types, stats, and boosts but not level or HP
    try expectEqual(pp - 1, t.actual.p1.get(1).pp[1]);
    try expectEqual(1, t.battle.actual.lastMove(.P1).index);

    try expectEqual(Species.Articuno, t.actual.p1.active.species);
    try expectEqual(t.actual.p2.active.types, t.actual.p1.active.types);
    try expectEqual(50, t.battle.actual.team(.P1).get(t.actual.p1, 1).level);

    inline for (@typeInfo(data.Stats(u16)).@"struct".field_names) |field_name| {
        if (!std.mem.eql(u8, field_name, "hp")) {
            try expectEqual(
                @field(t.actual.p2.active.stats, field_name),
                @field(t.actual.p1.active.stats, field_name),
            );
        }
    }
    try expectEqual(t.actual.p2.active.boosts, t.actual.p1.active.boosts);

    const moves = [_]Move{ .Agility, .Fly, .Peck, .None };
    const pps = [_]u8{ 5, 5, 5, 0 };
    for (t.actual.p1.active.moves, 0..) |m, i| {
        try expectEqual(moves[i], m.id);
        try expectEqual(pps[i], m.pp);
    }

    try t.log.expected.move(.{ P1.ident(1), Move.Peck, P2.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P1.ident(1)});
    try t.log.expected.move(.{ P2.ident(1), Move.Fly, P1.ident(1), Move.Fly });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P2.ident(1)});
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(3), forced));
    try t.expectProbability(7, 256); // (1/2) * (14/256)

    try t.log.expected.move(.{ P2.ident(1), Move.Peck, P1.ident(1) });
    t.expected.p1.get(1).hp -= 35;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Peck, P2.ident(1) });
    if (showdown) {
        try t.log.expected.crit(.{P2.ident(1)});
        t.expected.p2.get(1).hp -= 20; // crit = uses untransformed stats
    } else {
        t.expected.p2.get(1).hp -= 18;
    }
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{5});

    // Cartridge uses the transformed species' crit rate; Showdown retains the original crit rate
    try expectEqual(Result.Default, try t.update(move(3), move(3)));
    // (1/2) * (255/256) ** 2 * (214/256) * ((50/256) or (214/256)) * (1/39) ** 2
    try if (showdown)
        t.expectProbability(19326875, 362924736512)
    else
        t.expectProbability(82719025, 362924736512);

    try t.log.expected.move(.{ P2.ident(1), Move.Agility, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Speed, 2 });
    try t.log.expected.move(.{ P1.ident(1), Move.Agility, P1.ident(1) });
    try t.log.expected.boost(.{ P1.ident(1), .Speed, 2 });
    try t.log.expected.turn(.{6});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1, 2);

    inline for (@typeInfo(data.Stats(u16)).@"struct".field_names) |field_name| {
        if (!std.mem.eql(u8, field_name, "hp")) {
            try expectEqual(
                @field(t.actual.p2.active.stats, field_name),
                @field(t.actual.p1.active.stats, field_name),
            );
        }
    }
    try expectEqual(t.actual.p2.active.boosts, t.actual.p1.active.boosts);

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.move(.{ P2.ident(1), Move.Agility, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Speed, 2 });
    try t.log.expected.turn(.{7});

    try expectEqual(Result.Default, try t.update(swtch(2), move(1)));
    try t.expectProbability(1, 1);
    try expectEqual(Species.Mew, t.battle.actual.team(.P1).get(t.actual.p1, 2).species);
    try expectEqual(pp - 1, t.actual.p1.get(2).pp[1]);

    const stats = t.battle.actual.team(.P1).get(t.actual.p1, 1).stats;
    try expectEqual(stats, t.actual.p1.active.stats);

    try t.log.expected.move(.{ P2.ident(1), Move.Agility, P2.ident(1) });
    try t.log.expected.fail(.{ P2.ident(1), .None });
    try t.log.expected.move(.{ P1.ident(2), Move.Transform, P2.ident(1) });
    try t.log.expected.transform(.{ P1.ident(2), P2.ident(1) });
    try t.log.expected.turn(.{8});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);
    inline for (@typeInfo(data.Stats(u16)).@"struct".field_names) |field_name| {
        if (!std.mem.eql(u8, field_name, "hp")) {
            try expectEqual(
                @field(t.actual.p2.active.stats, field_name),
                @field(t.actual.p1.active.stats, field_name),
            );
        }
    }

    try t.log.expected.move(.{ P2.ident(1), Move.Agility, P2.ident(1) });
    try t.log.expected.fail(.{ P2.ident(1), .None });
    try t.log.expected.move(.{ P1.ident(2), Move.Peck, P2.ident(1) });
    if (showdown) {
        t.expected.p2.get(1).hp -= 35;
    } else {
        try t.log.expected.crit(.{P2.ident(1)});
        t.expected.p2.get(1).hp -= 41; // crit = uses Ditto's untransformed stats
    }
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{9});

    // Ditto transformed into Articuno: cartridge crits (42/256), Showdown does not (24/256)
    try expectEqual(Result.Default, try t.update(move(3), move(1)));
    // (1/2) * (255/256) * ((232/256) or (42/256)) * (1/39)
    try if (showdown)
        t.expectProbability(2465, 212992)
    else
        t.expectProbability(1785, 851968);

    try t.log.expected.switched(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1) });
    try t.log.expected.move(.{ P2.ident(1), Move.Agility, P2.ident(1) });
    try t.log.expected.fail(.{ P2.ident(1), .None });
    try t.log.expected.turn(.{10});

    try expectEqual(Result.Default, try t.update(swtch(2), move(1)));
    try t.expectProbability(1, 1);
    try expectEqual(stats, t.battle.actual.team(.P1).get(t.actual.p1, 2).stats);
    try t.verify();

    // Transform resets last selected move slot (smogon/pokemon-showdown#12447)
    {
        const FRZ = comptime ranged(26, 256) - 1;
        const NO_BRN = FRZ + 1;

        // zig fmt: off
        var s = Test(
            if (showdown) .{
                HIT, ~CRIT, MIN_DMG, FRZ,
                TIE_2, HIT, ~CRIT, MIN_DMG, NO_BRN,
            } else .{
                ~CRIT, MIN_DMG, HIT, FRZ,
                TIE_2, ~CRIT, MIN_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Mew, .moves = &.{ .Splash, .Rest, .Tackle, .Transform } }},
            &.{.{ .species = .Poliwag, .moves = &.{ .IceBeam, .FireBlast } }},
        );
        defer s.deinit();

        try s.log.expected.move(.{ P1.ident(1), Move.Transform, P2.ident(1) });
        try s.log.expected.transform(.{ P1.ident(1), P2.ident(1) });
        try s.log.expected.move(.{ P2.ident(1), Move.IceBeam, P1.ident(1) });
        try s.log.expected.resisted(.{P1.ident(1)});
        s.expected.p1.get(1).hp -= 34;
        try s.log.expected.damage(.{ P1.ident(1), s.expected.p1.get(1), s.set(.P1, 1), .None });
        s.expected.p1.get(1).status = Status.init(.FRZ);
        try s.log.expected.status(.{ P1.ident(1), s.expected.p1.get(1).status, .None });
        try s.log.expected.turn(.{2});

        try expectEqual(Result.Default, try s.update(move(4), move(1)));
        try s.expectProbability(17935, 8388608); // (255/256) * (211/256) * (1/39) * (26/256)
        try expectEqual(1, s.battle.actual.lastMove(.P1).index);

        try s.log.expected.move(.{ P2.ident(1), Move.FireBlast, P1.ident(1) });
        try s.log.expected.resisted(.{P1.ident(1)});
        s.expected.p1.get(1).hp -= 43;
        try s.log.expected.damage(.{ P1.ident(1), s.expected.p1.get(1), s.set(.P1, 1), .None });
        try s.log.expected.curestatus(.{ P1.ident(1), s.expected.p1.get(1).status, .Message });
        s.expected.p1.get(1).status = 0;
        if (!desyncs) {
            try s.log.expected.move(.{ P1.ident(1), Move.Transform, P2.ident(1) });
            try s.log.expected.transform(.{ P1.ident(1), P2.ident(1) });
            try s.log.expected.turn(.{3});
        }

        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try s.update(forced, move(2)));
        try s.expectProbability(1899, 212992); // (1/2) * (216/256) * (211/256) * (1/39)
        try expectEqual(0, s.actual.p1.active.moves[3].pp);
        try s.verify();
    }

    // Invulnerable user using Transform desyncs on cartridge (user's device fails, foe's succeeds)
    {
        const PAR_CAN = MAX;
        const PAR_CANT = MIN;

        var s = Test(.{ HIT, PAR_CAN, PAR_CANT, PAR_CAN }).init(
            &.{.{ .species = .Mew, .moves = &.{ .Splash, .Fly, .Transform } }},
            &.{.{ .species = .Chansey, .moves = &.{ .ThunderWave, .Splash } }},
        );
        defer s.deinit();

        try s.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try s.log.expected.activate(.{ P1.ident(1), .Splash });
        try s.log.expected.move(.{ P2.ident(1), Move.ThunderWave, P1.ident(1) });
        s.expected.p1.get(1).status = Status.init(.PAR);
        try s.log.expected.status(.{ P1.ident(1), s.expected.p1.get(1).status, .None });
        try s.log.expected.turn(.{2});

        try expectEqual(Result.Default, try s.update(move(1), move(1)));
        try s.expectProbability(255, 256);

        try s.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try s.log.expected.activate(.{ P2.ident(1), .Splash });
        try s.log.expected.move(.{ P1.ident(1), Move.Fly, ID{} });
        try s.log.expected.laststill(.{});
        try s.log.expected.prepare(.{ P1.ident(1), Move.Fly });
        try s.log.expected.turn(.{3});

        try expectEqual(Result.Default, try s.update(move(2), move(2)));
        try s.expectProbability(193, 256);

        try s.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try s.log.expected.activate(.{ P2.ident(1), .Splash });
        try s.log.expected.cant(.{ P1.ident(1), .Paralysis });
        try s.log.expected.turn(.{4});

        try expectEqual(Result.Default, try s.update(forced, move(2)));
        try s.expectProbability(63, 256);
        try expect(s.actual.p1.active.volatiles.Invulnerable);

        try s.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try s.log.expected.activate(.{ P2.ident(1), .Splash });
        try s.log.expected.move(.{ P1.ident(1), Move.Transform, P2.ident(1) });
        if (showdown) {
            try s.log.expected.transform(.{ P1.ident(1), P2.ident(1) });
            try s.log.expected.turn(.{5});
        } else if (!desyncs) {
            try s.log.expected.fail(.{ P1.ident(1), .None });
            try s.log.expected.turn(.{5});
        }

        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try s.update(move(3), move(2)));
        try s.expectProbability(193, 256);
        try expect(s.actual.p1.active.volatiles.Invulnerable);
        try expectEqual(showdown, s.actual.p1.active.volatiles.Transform);
        try expectEqual(if (showdown) Species.Chansey else Species.Mew, s.actual.p1.active.species);
        try s.verify();
    }
}

// Move.Conversion
test "Conversion effect" {
    // Causes the user's types to become the same as the current types of the target.
    var t = Test(.{}).init(
        &.{.{ .species = .Porygon, .moves = &.{.Conversion} }},
        &.{.{ .species = .Slowbro, .moves = &.{.Splash} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Conversion, P2.ident(1) });
    try t.log.expected.start(.{
        P1.ident(1),
        .TypeChange,
        Types{ .type1 = .Water, .type2 = .Psychic },
        P2.ident(1),
    });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);
    try t.verify();
}

// Move.Substitute
test "Substitute effect" {
    // The user takes 1/4 of its maximum HP, rounded down, and puts it into a substitute to take its
    // place in battle. The substitute has 1 HP plus the HP used to create it, and is removed once
    // enough damage is inflicted on it or 255 damage is inflicted at once, or if the user switches
    // out or faints. Until the substitute is broken, it receives damage from all attacks made by
    // the opposing Pokemon and shields the user from status effects and stat stage changes caused
    // by the opponent, unless the effect is Disable, Leech Seed, sleep, primary paralysis, or
    // secondary confusion and the user's substitute did not break. The user still takes normal
    // damage from status effects while behind its substitute, unless the effect is confusion
    // damage, which is applied to the opposing Pokemon's substitute instead. If the substitute
    // breaks during a multi-hit attack, the attack ends. Fails if the user does not have enough HP
    // remaining to create a substitute, or if it already has a substitute. The user will create a
    // substitute and then faint if its current HP is exactly 1/4 of its maximum HP.
    var t = Test((if (showdown)
        .{ HIT, HIT, ~CRIT, MIN_DMG, HIT, HIT }
    else
        .{ ~CRIT, MIN_DMG, HIT, HIT, HIT })).init(
        &.{
            .{ .species = .Mewtwo, .moves = &.{ .Substitute, .Splash } },
            .{ .species = .Abra, .hp = 3, .level = 2, .stats = .{}, .moves = &.{.Substitute} },
        },
        &.{.{ .species = .Electabuzz, .stats = .{}, .moves = &.{ .Flash, .Strength } }},
    );
    defer t.deinit();

    t.battle.actual.team(.P1).get(t.actual.p1, 2).stats.hp = 3;

    try t.log.expected.move(.{ P1.ident(1), Move.Substitute, P1.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .Substitute });
    t.expected.p1.get(1).hp -= 103;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Flash, P1.ident(1) });
    try t.log.expected.fail(.{ P1.ident(1), .None });
    try t.log.expected.turn(.{2});

    // Takes 1/4 of maximum HP to make a Substitute with that HP + 1, protects against stat down
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try if (showdown) t.expectProbability(89, 128) else t.expectProbability(1, 1); // (178/256)
    try expectEqual(104, t.actual.p1.active.volatiles.substitute);

    try t.log.expected.move(.{ P1.ident(1), Move.Substitute, P1.ident(1) });
    try t.log.expected.fail(.{ P1.ident(1), .Substitute });
    try t.log.expected.move(.{ P2.ident(1), Move.Strength, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Substitute });
    try t.log.expected.turn(.{3});

    // Can't make a Substitute if you already have one, absorbs damage
    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    try t.expectProbability(4335, 212992); // (255/256) * (204/256) * (1/39)
    try expectEqual(62, t.actual.p1.active.volatiles.substitute);

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.move(.{ P2.ident(1), Move.Flash, P1.ident(2) });
    try t.log.expected.boost(.{ P1.ident(2), .Accuracy, -1 });
    try t.log.expected.turn(.{4});

    // Disappears when switching out
    try expectEqual(Result.Default, try t.update(swtch(2), move(1)));
    try t.expectProbability(89, 128); // (178/256)
    try expect(!t.actual.p1.active.volatiles.Substitute);

    try t.log.expected.move(.{ P2.ident(1), Move.Flash, P1.ident(2) });
    try t.log.expected.boost(.{ P1.ident(2), .Accuracy, -1 });
    try t.log.expected.move(.{ P1.ident(2), Move.Substitute, P1.ident(2) });
    try t.log.expected.start(.{ P1.ident(2), .Substitute });
    try t.log.expected.turn(.{5});

    // Can get "free" Substitutes if 3 or less max HP
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(89, 128); // (178/256)
    try expectEqual(1, t.actual.p1.active.volatiles.substitute);

    try t.verify();
}

// Pokémon Showdown Bugs

test "Bide residual bug" {
    const BIDE_2 = MIN;

    var t = Test(.{ HIT, HIT, BIDE_2, HIT, HIT }).init(
        &.{.{ .species = .Jolteon, .moves = &.{ .LeechSeed, .Bide } }},
        &.{
            .{ .species = .Sandslash, .hp = 100, .moves = &.{ .Toxic, .SeismicToss } },
            .{ .species = .Victreebel, .moves = &.{.SolarBeam} },
        },
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.LeechSeed, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .LeechSeed });
    try t.log.expected.move(.{ P2.ident(1), Move.Toxic, P1.ident(1) });
    t.expected.p1.get(1).status = if (showdown) Status.TOX else Status.init(.PSN);
    try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
    t.expected.p2.get(1).hp -= 22;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .LeechSeed });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(6183, 8192); // (229/256) * (216/256)

    try t.log.expected.move(.{ P1.ident(1), Move.Bide, P1.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .Bide });
    t.expected.p1.get(1).hp -= 20;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Poison });
    try t.log.expected.move(.{ P2.ident(1), Move.SeismicToss, P1.ident(1) });
    t.expected.p1.get(1).hp -= 100;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    t.expected.p2.get(1).hp -= 22;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .LeechSeed });
    t.expected.p1.get(1).hp += 22;
    try t.log.expected.heal(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Silent });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    try t.expectProbability(255, 256);

    try t.log.expected.activate(.{ P1.ident(1), .Bide });
    t.expected.p1.get(1).hp -= 40;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Poison });
    try t.log.expected.move(.{ P2.ident(1), Move.SeismicToss, P1.ident(1) });
    t.expected.p1.get(1).hp -= 100;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    t.expected.p2.get(1).hp -= 22;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .LeechSeed });
    t.expected.p1.get(1).hp += 22;
    try t.log.expected.heal(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Silent });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(forced, move(2)));
    try t.expectProbability(255, 256);

    try t.log.expected.end(.{ P1.ident(1), .Bide });
    t.expected.p2.get(1).hp = 0;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    if (showdown) {
        t.expected.p1.get(1).hp -= 60;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Poison });
    }
    try t.log.expected.faint(.{ P2.ident(1), true });

    try expectEqual(Result{ .p1 = .Pass, .p2 = .Switch }, try t.update(forced, move(2)));
    try t.expectProbability(1, 2);
    try t.verify();
}

test "Confusion self-hit bug" {
    const CFZ_5 = MAX;
    const CFZ_CAN = if (showdown) comptime ranged(128, 256) - 1 else MIN;
    const CFZ_CANT = if (showdown) CFZ_CAN + 1 else MAX;

    var t = Test(.{ HIT, CFZ_5, CFZ_CANT, CFZ_CANT }).init(
        &.{.{ .species = .Jolteon, .moves = &.{ .ConfuseRay, .Reflect } }},
        &.{.{
            .species = .Arcanine,
            .level = 97,
            .dvs = .{ .atk = 1, .def = 3 },
            .stats = .{ .hp = 18 * 18, .atk = 159 * 159, .def = 30 * 30, .spe = EXP, .spc = EXP },
            .moves = &.{.Flamethrower},
        }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.ConfuseRay, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Confusion });
    try t.log.expected.activate(.{ P2.ident(1), .Confusion });
    t.expected.p2.get(1).hp -= if (showdown) 50 else 49;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Confusion });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(255, 512); // (255/256) * (1/2)

    try t.log.expected.move(.{ P1.ident(1), Move.Reflect, P1.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .Reflect });
    try t.log.expected.activate(.{ P2.ident(1), .Confusion });
    t.expected.p2.get(1).hp -= if (showdown) 50 else 25;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Confusion });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    try t.expectProbability(3, 8); // (3/4) * (1/2)

    try t.verify();
}

test "Flinch persistence bug" {
    const PROC = comptime ranged(77, 256) - 1;

    var t = Test(if (showdown)
        .{ HIT, HIT, ~CRIT, MIN_DMG, PROC }
    else
        .{ HIT, ~CRIT, MIN_DMG, HIT, PROC }).init(
        &.{.{ .species = .Persian, .moves = &.{ .PoisonPowder, .Splash } }},
        &.{
            .{ .species = .Arcanine, .hp = 1, .moves = &.{.RollingKick} },
            .{ .species = .Squirtle, .moves = &.{.WaterGun} },
            .{ .species = .Rhydon, .moves = &.{.Earthquake} },
        },
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.PoisonPowder, P2.ident(1) });
    t.expected.p2.get(1).status = Status.init(.PSN);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
    try t.log.expected.move(.{ P2.ident(1), Move.RollingKick, P1.ident(1) });
    try t.log.expected.supereffective(.{P1.ident(1)});
    t.expected.p1.get(1).hp -= 127;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    t.expected.p2.get(1).hp = 0;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Poison });
    try t.log.expected.faint(.{ P2.ident(1), true });

    try expectEqual(Result{ .p1 = .Pass, .p2 = .Switch }, try t.update(move(1), move(1)));
    // (191/256) * (216/256) * (209/256) * (1/39) * (77/256)
    try t.expectProbability(27663867, 6979321856);

    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(.{}, swtch(2)));
    try t.expectProbability(1, 1);

    try t.log.expected.switched(.{ P2.ident(3), t.expected.p2.get(3), t.set(.P2, 3) });
    if (showdown) {
        try t.log.expected.cant(.{ P1.ident(1), .Flinch });
    } else {
        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
    }
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(2), swtch(3)));
    try t.expectProbability(1, 1);
    try t.verify();
}

test "Disable + Transform bug" {
    const DISABLE_MOVE_2 = if (showdown) comptime ranged(2, 4) - 1 else 1;
    const DISABLE_DURATION_5 = comptime ranged(5, 9 - 1) - 1;
    {
        var t = Test(.{ HIT, DISABLE_MOVE_2, DISABLE_DURATION_5 }).init(
            &.{.{ .species = .Voltorb, .moves = &.{ .Disable, .Splash } }},
            &.{.{ .species = .Goldeen, .moves = &.{ .Transform, .WaterGun, .Splash, .Haze } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Disable, Move.WaterGun });
        try t.log.expected.move(.{ P2.ident(1), Move.Transform, P1.ident(1) });
        try t.log.expected.transform(.{ P2.ident(1), P1.ident(1) });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(245, 2048); // (140/256) * (1/4) * (7/8)

        const n = t.battle.actual.choices(.P2, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{move(1)}, choices[0..n]);

        try t.verify();
    }
    {
        var t = Test(.{ HIT, DISABLE_MOVE_2, DISABLE_DURATION_5, TIE_1 }).init(
            &.{.{ .species = .Voltorb, .moves = &.{ .Disable, .WaterGun, .Splash } }},
            &.{.{ .species = .Goldeen, .moves = &.{ .Transform, .Splash, .WaterGun, .Haze } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Disable, Move.Splash });
        try t.log.expected.move(.{ P2.ident(1), Move.Transform, P1.ident(1) });
        try t.log.expected.transform(.{ P2.ident(1), P1.ident(1) });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(245, 2048); // (140/256) * (1/4) * (7/8)

        // Slot 2 (Water Gun) is blocked in move selection, while Splash (now in slot 3) can be
        // selected but fails on execution because Disable tracks both slot and move ID
        // (pkmn/engine#13)
        const n = t.battle.actual.choices(.P2, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{ move(1), move(3) }, choices[0..n]);

        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
        try t.log.expected.cant(.{ P2.ident(1), .Disable, Move.Splash });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(3), move(3)));
        try t.expectProbability(3, 7); // (1/2) * (6/7)

        try t.verify();
    }
    // Mimic -> Disable -> Transform (pkmn/engine#13)
    {
        const MIMIC_3 = if (showdown) comptime ranged(3, 3) - 1 else 2;
        var t = Test(.{ HIT, MIMIC_3, HIT, DISABLE_MOVE_2, DISABLE_DURATION_5, TIE_1 }).init(
            &.{.{ .species = .Voltorb, .moves = &.{ .Disable, .WaterGun, .Splash } }},
            &.{.{ .species = .Goldeen, .moves = &.{ .Transform, .Mimic, .WaterGun, .Haze } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
        try t.log.expected.move(.{ P2.ident(1), Move.Mimic, P1.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Mimic, Move.Splash });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(3), move(2)));
        try t.expectProbability(85, 256); // (255/256) * (1/3)

        try t.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Disable, Move.Splash });
        try t.log.expected.move(.{ P2.ident(1), Move.Transform, P1.ident(1) });
        try t.log.expected.transform(.{ P2.ident(1), P1.ident(1) });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(245, 2048); // (140/256) * (1/4) * (7/8)

        const n = t.battle.actual.choices(.P2, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{ move(1), move(3) }, choices[0..n]);

        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
        try t.log.expected.cant(.{ P2.ident(1), .Disable, Move.Splash });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(move(3), move(3)));
        try t.expectProbability(3, 7); // (1/2) * (6/7)

        try t.verify();
    }
}

// Fixed by smogon/pokemon-showdown#{9201,9301} & smogon/pokemon-showdown@203fda57
test "Disable + Bide bug" {
    const PAR_CAN = MAX;
    const BIDE_3 = MAX;
    const DISABLE_MOVE_1 = if (showdown) comptime ranged(1, 2) - 1 else 0;
    const DISABLE_DURATION_5 = comptime ranged(5, 9 - 1) - 1;

    var t = Test(.{ HIT, PAR_CAN, BIDE_3, HIT, DISABLE_MOVE_1, DISABLE_DURATION_5 }).init(
        &.{.{ .species = .Voltorb, .moves = &.{ .Glare, .Disable, .Splash } }},
        &.{.{ .species = .Golem, .moves = &.{ .Bide, .RockThrow } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Glare, P2.ident(1) });
    t.expected.p2.get(1).status = Status.init(.PAR);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Bide, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Bide });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(36863, 65536); // (191/256) * (193/256)
    try expect(t.actual.p2.active.volatiles.Bide);
    try expectEqual(3, t.actual.p2.active.volatiles.attacks);

    try t.log.expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Disable, Move.Bide });
    try t.log.expected.cant(.{ P2.ident(1), .Disable, Move.Bide });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(2), forced));
    try t.expectProbability(245, 1024); // (140/256) * (1/2) * (7/8)
    try expectEqual(4, t.actual.p2.active.volatiles.disable_duration);
    try expect(t.actual.p2.active.volatiles.Bide);
    try expectEqual(3, t.actual.p2.active.volatiles.attacks);

    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.cant(.{ P2.ident(1), .Disable, Move.Bide });
    try t.log.expected.turn(.{4});

    // Bide should not execute when Disabled
    try expectEqual(Result.Default, try t.update(move(3), forced));
    try t.expectProbability(6, 7);
    try expectEqual(3, t.actual.p2.active.volatiles.disable_duration);
    try expect(t.actual.p2.active.volatiles.Bide);
    try expectEqual(3, t.actual.p2.active.volatiles.attacks);

    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.cant(.{ P2.ident(1), .Disable, Move.Bide });
    try t.log.expected.turn(.{5});

    // Disabled should trump paralysis
    try expectEqual(Result.Default, try t.update(move(3), forced));
    try t.expectProbability(5, 6);
    try expectEqual(2, t.actual.p2.active.volatiles.disable_duration);
    try expect(t.actual.p2.active.volatiles.Bide);
    try expectEqual(3, t.actual.p2.active.volatiles.attacks);

    try t.verify();
}

test "Disable + Binding bug" {
    const DISABLE_MOVE_2 = if (showdown) comptime ranged(2, 3) - 1 else 1;
    const DISABLE_DURATION_6 = comptime ranged(6, 9 - 1) - 1;
    const MIN_WRAP = MIN;
    const MAX_WRAP = MAX;

    var t = Test((if (showdown)
        .{ HIT, DISABLE_MOVE_2, DISABLE_DURATION_6, ~HIT, HIT, ~CRIT, MIN_DMG, MAX_WRAP }
    else
        .{
            HIT,      DISABLE_MOVE_2, DISABLE_DURATION_6,
            MIN_WRAP, ~CRIT,          MIN_DMG,
            ~HIT,     MAX_WRAP,       MAX_WRAP,
            ~CRIT,    MIN_DMG,        HIT,
        })).init(
        &.{.{ .species = .Jolteon, .moves = &.{ .MirrorMove, .Wrap, .Splash } }},
        &.{.{ .species = .Tentacruel, .moves = &.{ .Disable, .Wrap, .Splash } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.move(.{ P2.ident(1), Move.Disable, P1.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .Disable, Move.Wrap });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(3), move(1)));
    try t.expectProbability(35, 192); // (140/256) * (1/3)

    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.move(.{ P2.ident(1), Move.Wrap, P1.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P2.ident(1)});
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(3), move(2)));
    try t.expectProbability(35, 256); // (7/8) * (40/256)

    try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1) });
    try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(1), Move.MirrorMove });
    t.expected.p2.get(1).hp -= 11;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.cant(.{ P2.ident(1), .Bound });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(1), move(3)));
    // (6/7) * (216/256) * (191/256) * (1/39)
    try t.expectProbability(5157, 372736);
    try expect(t.actual.p1.active.volatiles.Binding);
    try expectEqual(4, t.actual.p1.active.volatiles.attacks);

    var n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);

    if (desyncs) {
        try expectEqual(Result.Error, try t.update(forced, forced));
        try t.expectProbability(5, 6);
        try t.verify();
        return;
    }

    try t.log.expected.cant(.{ P1.ident(1), .Disable, Move.Wrap });
    if (!showdown) try t.log.expected.cant(.{ P2.ident(1), .Bound });
    try t.log.expected.turn(.{5});

    // Pokémon Showdown ends partial trapping when Disable prevents the binding continuation
    try expectEqual(Result.Default, try t.update(forced, forced));
    try t.expectProbability(5, 6);
    try expectEqual(!showdown, t.actual.p1.active.volatiles.Binding);
    try expectEqual(if (showdown) 0 else 4, t.actual.p1.active.volatiles.attacks);

    if (showdown) {
        n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{ move(1), move(3) }, choices[0..n]);
        n = t.battle.actual.choices(.P2, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{ move(1), move(2), move(3) }, choices[0..n]);

        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{6});

        try expectEqual(Result.Default, try t.update(move(3), move(3)));
        try t.expectProbability(4, 5);
    }

    try t.verify();
}

// Fixed by smogon/pokemon-showdown#9243
test "Charge + Sleep bug" {
    const SLP_1 = if (showdown) comptime ranged(1, 8 - 1) else 1;

    var t = Test((if (showdown)
        .{ HIT, SLP_1, HIT, ~CRIT, MIN_DMG }
    else
        .{ HIT, SLP_1, ~CRIT, MIN_DMG, HIT })).init(
        &.{.{ .species = .Venusaur, .moves = &.{ .SolarBeam, .Tackle } }},
        &.{.{ .species = .Snorlax, .moves = &.{ .LovelyKiss, .Splash } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.SolarBeam, ID{} });
    try t.log.expected.laststill(.{});
    try t.log.expected.prepare(.{ P1.ident(1), Move.SolarBeam });
    try t.log.expected.move(.{ P2.ident(1), Move.LovelyKiss, P1.ident(1) });
    t.expected.p1.get(1).status = Status.slp(1);
    const from: protocol.Status = .From;
    try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, from, Move.LovelyKiss });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(191, 256);

    var n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);

    try t.log.expected.curestatus(.{ P1.ident(1), t.expected.p1.get(1).status, .Message });
    t.expected.p1.get(1).status = 0;
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(forced, move(2)));
    try t.expectProbability(1, 7);

    // The charging move should be forced and should execute instead of preparing again
    n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);

    try t.log.expected.move(.{ P1.ident(1), Move.SolarBeam, P2.ident(1), Move.SolarBeam });
    t.expected.p2.get(1).hp -= 168;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(forced, move(2)));
    try t.expectProbability(2295, 106496); // (255/256) * (216/256) * (1/39)

    try t.verify();
}

// Fixed by smogon/pokemon-showdown#9034
test "Explosion invulnerability bug" {
    var t = Test((if (showdown) .{} else .{ ~CRIT, MIN_DMG })).init(
        &.{.{ .species = .Dugtrio, .moves = &.{.Dig} }},
        &.{.{ .species = .Golem, .moves = &.{.Explosion} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Dig, ID{} });
    try t.log.expected.laststill(.{});
    try t.log.expected.prepare(.{ P1.ident(1), Move.Dig });
    try t.log.expected.move(.{ P2.ident(1), Move.Explosion, P1.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P2.ident(1)});
    t.expected.p2.get(1).hp = 0;
    try t.log.expected.faint(.{ P2.ident(1), false });
    try t.log.expected.win(.{.P1});

    try expectEqual(Result.Win, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);
    try t.verify();
}

// Fixed by smogon/pokemon-showdown#9201
test "Bide + Substitute bug" {
    const BIDE_2 = MIN;

    var t = Test(.{ BIDE_2, HIT, HIT }).init(
        &.{.{ .species = .Voltorb, .moves = &.{ .SonicBoom, .Substitute } }},
        &.{.{ .species = .Chansey, .moves = &.{ .Bide, .Splash } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Substitute, P1.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .Substitute });
    t.expected.p1.get(1).hp -= 70;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Bide, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Bide });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    try t.expectProbability(1, 1);
    try expectEqual(71, t.actual.p1.active.volatiles.substitute);

    try t.log.expected.move(.{ P1.ident(1), Move.SonicBoom, P2.ident(1) });
    t.expected.p2.get(1).hp -= 20;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.activate(.{ P2.ident(1), .Bide });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(1), forced));

    try t.expectProbability(229, 256);
    try expectEqual(71, t.actual.p1.active.volatiles.substitute);

    try t.log.expected.move(.{ P1.ident(1), Move.SonicBoom, P2.ident(1) });
    t.expected.p2.get(1).hp -= 20;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.end(.{ P2.ident(1), .Bide });
    try t.log.expected.end(.{ P1.ident(1), .Substitute });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(1), forced));
    try t.expectProbability(229, 512); // (229/256) * (1/2)

    try t.verify();
}

// Fixed by smogon/pokemon-showdown#8969
test "Counter + Substitute bug" {
    // https://www.youtube.com/watch?v=_cEVqYFoBhE
    var t = Test((if (showdown)
        .{ HIT, ~CRIT, MIN_DMG, HIT }
    else
        .{ ~CRIT, MIN_DMG, HIT, ~CRIT, HIT })).init(
        &.{.{ .species = .Snorlax, .moves = &.{ .Reflect, .BodySlam } }},
        &.{.{ .species = .Chansey, .moves = &.{ .Substitute, .Counter } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Substitute });
    t.expected.p2.get(1).hp -= 175;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Reflect, P1.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .Reflect });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);

    try t.log.expected.move(.{ P1.ident(1), Move.BodySlam, P2.ident(1) });
    try t.log.expected.end(.{ P2.ident(1), .Substitute });
    try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
    t.expected.p1.get(1).hp = 0;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.faint(.{ P1.ident(1), false });
    try t.log.expected.win(.{.P2});

    try expectEqual(Result.Lose, try t.update(move(2), move(2)));
    try t.expectProbability(5223675, 218103808); // (255/256) ** 2 * (241/256) * (1/39)
    try t.verify();
}

// Fixed by smogon/pokemon-showdown#8974
test "Simultaneous Counter bug" {
    var t = Test((if (showdown)
        .{ HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, HIT }
    else
        .{ ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, ~CRIT })).init(
        &.{
            .{ .species = .Golem, .moves = &.{.Strength} },
            .{ .species = .Chansey, .moves = &.{.Counter} },
        },
        &.{
            .{ .species = .Tauros, .moves = &.{.Strength} },
            .{ .species = .Snorlax, .moves = &.{.Counter} },
        },
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.Strength, P1.ident(1) });
    try t.log.expected.resisted(.{P1.ident(1)});
    t.expected.p1.get(1).hp -= 35;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Strength, P2.ident(1) });
    t.expected.p2.get(1).hp -= 63;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    // (255/256) ** 2 * (201/256) * (234/256) * (1/39) ** 2
    try t.expectProbability(13070025, 27917287424);

    if (showdown) {
        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    } else {
        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    }
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(swtch(2), swtch(2)));
    try t.expectProbability(1, 1);

    try t.log.expected.move(.{ P1.ident(2), Move.Counter, P2.ident(2) });
    try t.log.expected.fail(.{ P1.ident(2), .None });
    try t.log.expected.move(.{ P2.ident(2), Move.Counter, P1.ident(2) });
    try t.log.expected.fail(.{ P2.ident(2), .None });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    // (255/256) * (255/256)
    try if (showdown) t.expectProbability(65025, 65536) else t.expectProbability(1, 1);
    try t.verify();
}

test "Counter + sleep = Desync Clause Mod bug" {
    const SLP_8 = MAX;
    var t = Test(if (showdown)
        .{ HIT, HIT, SLP_8, HIT, HIT, ~CRIT, MIN_DMG, HIT }
    else
        .{ HIT, HIT, SLP_8, ~CRIT, ~CRIT, MIN_DMG, HIT, ~CRIT, HIT }).init(
        &.{
            .{ .species = .Alakazam, .moves = &.{ .SeismicToss, .Psychic } },
            .{ .species = .Snorlax, .moves = &.{.BodySlam} },
        },
        &.{.{ .species = .Chansey, .moves = &.{ .Sing, .SoftBoiled, .Counter } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.SeismicToss, P2.ident(1) });
    t.expected.p2.get(1).hp -= 100;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Sing, P1.ident(1) });
    t.expected.p1.get(1).status = Status.slp(7);
    try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .From, Move.Sing });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(8925, 16384); // (255/256) * (140/256)

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(2) });
    try t.log.expected.fail(.{ P2.ident(1), .None });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(swtch(2), move(3)));
    try if (showdown) t.expectProbability(255, 256) else t.expectProbability(1, 1);

    try t.log.expected.move(.{ P2.ident(1), Move.SoftBoiled, P2.ident(1) });
    t.expected.p2.get(1).hp += 100;
    try t.log.expected.heal(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P1.ident(2), Move.BodySlam, P2.ident(1) });
    t.expected.p2.get(1).hp -= 268;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    try t.expectProbability(20485, 851968); // (255/256) * (241/256) * (1/39)

    try t.log.expected.switched(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1) });
    try t.log.expected.move(.{ P2.ident(1), Move.SoftBoiled, P2.ident(1) });
    t.expected.p2.get(1).hp += 268;
    try t.log.expected.heal(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.turn(.{5});

    try expectEqual(Result.Default, try t.update(swtch(2), move(2)));
    try t.expectProbability(1, 1);

    try t.log.expected.cant(.{ P1.ident(1), .Sleep });
    t.expected.p1.get(1).status -= 1;
    try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
    t.expected.p1.get(1).hp = 0;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.faint(.{ P1.ident(1), true });

    // Choice made while sleeping should not have been saved (and lead to a desync) as
    // on the cartridge no opportunity is given for choosing a move while sleeping
    try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try t.update(forced, move(3)));
    try t.expectProbability(765, 896); // (6/7) * (255/256)

    try t.verify();
}

test "Counter perceived move bug" {
    // Pokémon Showdown's Side#commitChoices loads slot 1 as lastEnemySelectedMove while asleep
    // even when lastSelectedMove is SKIP_TURN (Trapping sleep glitch) or Struggle

    // Trapping sleep glitch (SKIP_TURN)
    {
        const MIN_WRAP = MIN;
        const SLP_5 = if (showdown) comptime ranged(5, 8 - 1) else 5;

        var t = Test((if (showdown)
            .{
                HIT, ~CRIT, MIN_DMG, HIT,   ~CRIT,   MIN_DMG, MIN_WRAP,
                HIT, SLP_5, HIT,     ~CRIT, MIN_DMG, HIT,
            }
        else
            .{
                ~CRIT, MIN_DMG, HIT,   MIN_WRAP, ~CRIT, MIN_DMG, HIT,
                HIT,   SLP_5,   ~CRIT, MIN_DMG,  HIT,   ~CRIT,   HIT,
            })).init(
            &.{.{ .species = .Weepinbell, .moves = &.{ .Wrap, .SleepPowder, .Pound, .Counter } }},
            &.{
                .{ .species = .Raticate, .moves = &.{.Pound} },
                .{ .species = .Magnemite, .moves = &.{.Counter} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Pound, P1.ident(1) });
        t.expected.p1.get(1).hp -= 58;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(1) });
        t.expected.p2.get(1).hp -= 15;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(175185, 436207616);

        if (!showdown) try t.log.expected.cant(.{ P2.ident(1), .Bound });
        try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(1), Move.Wrap });
        t.expected.p2.get(1).hp -= 15;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(forced, forced));
        try t.expectProbability(3, 8);

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.move(.{ P1.ident(1), Move.SleepPowder, P2.ident(2) });
        t.expected.p2.get(2).status = Status.slp(5);
        try t.log.expected.status(.{
            P2.ident(2),
            t.expected.p2.get(2).status,
            .From,
            Move.SleepPowder,
        });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(move(2), swtch(2)));
        try t.expectProbability(191, 256);

        try t.log.expected.move(.{ P1.ident(1), Move.Pound, P2.ident(2) });
        t.expected.p2.get(2).hp -= 34;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
        try t.log.expected.turn(.{5});

        try expectEqual(Result.Default, try t.update(move(3), forced));
        try t.expectProbability(19465, 851968);

        try t.log.expected.move(.{ P1.ident(1), Move.Counter, P2.ident(2) });
        if (showdown) {
            try t.log.expected.fail(.{ P1.ident(1), .None });
        } else {
            t.expected.p2.get(2).hp -= 68;
            try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
        }
        try t.log.expected.turn(.{6});

        try expectEqual(Result.Default, try t.update(move(4), forced));
        try t.expectProbability(255, 256);
        try t.verify();
    }

    // Struggle + sleep
    {
        const SLP_4 = if (showdown) comptime ranged(4, 8 - 1) else 4;

        var t = Test((if (showdown)
            .{ HIT, ~CRIT, MIN_DMG, HIT, SLP_4, HIT, ~CRIT, MIN_DMG, HIT }
        else
            .{ ~CRIT, MIN_DMG, HIT, HIT, SLP_4, ~CRIT, MIN_DMG, HIT, ~CRIT, HIT })).init(
            &.{.{ .species = .Jolteon, .moves = &.{.Counter} }},
            &.{.{ .species = .Snorlax, .moves = &.{ .SleepPowder, .Pound, .Counter } }},
        );
        defer t.deinit();

        t.actual.p1.get(1).pp[0] = 0;

        try t.log.expected.move(.{ P1.ident(1), Move.Struggle, P2.ident(1) });
        t.expected.p2.get(1).hp -= 37;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        t.expected.p1.get(1).hp -= 18;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Recoil });
        try t.log.expected.move(.{ P2.ident(1), Move.SleepPowder, P1.ident(1) });
        t.expected.p1.get(1).status = Status.slp(4);
        try t.log.expected.status(.{
            P1.ident(1),
            t.expected.p1.get(1).status,
            .From,
            Move.SleepPowder,
        });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(0), move(1)));
        try t.expectProbability(3100885, 218103808);

        try t.log.expected.cant(.{ P1.ident(1), .Sleep });
        t.expected.p1.get(1).status -= 1;
        try t.log.expected.move(.{ P2.ident(1), Move.Pound, P1.ident(1) });
        t.expected.p1.get(1).hp -= 64;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(forced, move(2)));
        try t.expectProbability(61455, 2981888);

        try t.log.expected.cant(.{ P1.ident(1), .Sleep });
        t.expected.p1.get(1).status -= 1;
        try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
        if (showdown) {
            try t.log.expected.fail(.{ P2.ident(1), .None });
        } else {
            t.expected.p1.get(1).hp -= 128;
            try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        }
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(forced, move(3)));
        try t.expectProbability(425, 512);
        try t.verify();
    }
}

// Fixed by smogon/pokemon-showdown#9156
test "Counter via Metronome bug" {
    const counter = comptime metronome(.Counter);

    // Counter first
    {
        var t = Test((if (showdown)
            .{ HIT, counter, HIT, HIT }
        else
            .{ HIT, counter, ~CRIT, HIT })).init(
            &.{.{ .species = .Snorlax, .moves = &.{.SeismicToss} }},
            &.{.{ .species = .Chansey, .moves = &.{ .Splash, .Metronome } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.SeismicToss, P2.ident(1) });
        t.expected.p2.get(1).hp -= 100;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(255, 256);

        try t.log.expected.move(.{ P2.ident(1), Move.Metronome, P2.ident(1) });
        try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1), Move.Metronome });
        try t.log.expected.fail(.{ P2.ident(1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.SeismicToss, P2.ident(1) });
        t.expected.p2.get(1).hp -= 100;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(1), move(2)));
        if (showdown) {
            try t.expectProbability(65025, 10682368); // (1/163) * (255/256) ** 2
        } else {
            try t.expectProbability(255, 41728); // (1/163) * (255/256)
        }
        try t.verify();
    }
    // Counter second
    {
        var t = Test((if (showdown)
            .{ HIT, counter, HIT }
        else
            .{ HIT, counter, ~CRIT })).init(
            &.{.{ .species = .Alakazam, .moves = &.{.SeismicToss} }},
            &.{.{ .species = .Chansey, .moves = &.{.Metronome} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.SeismicToss, P2.ident(1) });
        t.expected.p2.get(1).hp -= 100;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Metronome, P2.ident(1) });
        try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1), Move.Metronome });
        try t.log.expected.fail(.{ P2.ident(1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        if (showdown) {
            try t.expectProbability(65025, 10682368); // (255/256) ** 2 * (1/163)
        } else {
            try t.expectProbability(255, 41728); // (255/256) * (1/163)
        }
        try t.verify();
    }
}

// Fixed by smogon/pokemon-showdown#9243
test "Infinite Metronome" {
    const skull_bash = comptime metronome(.SkullBash);
    const mirror_move = comptime metronome(.MirrorMove);
    const fly = comptime metronome(.Fly);
    const pound = comptime metronome(.Pound);

    // Charge
    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                skull_bash, mirror_move, mirror_move, fly, ~HIT,
            } else .{
                skull_bash, mirror_move, mirror_move, fly,
                ~CRIT, MIN_DMG, ~CRIT, MIN_DMG, ~HIT,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Clefairy, .moves = &.{.Metronome} }},
            &.{.{ .species = .Clefable, .moves = &.{.Metronome} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Metronome, P2.ident(1) });
        try t.log.expected.move(.{ P2.ident(1), Move.SkullBash, ID{}, Move.Metronome });
        try t.log.expected.laststill(.{});
        try t.log.expected.prepare(.{ P2.ident(1), Move.SkullBash });
        try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1), Move.Metronome });
        try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1), Move.MirrorMove });
        try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1), Move.Metronome });
        try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1), Move.MirrorMove });
        try t.log.expected.move(.{ P1.ident(1), Move.Fly, ID{}, Move.Metronome });
        try t.log.expected.laststill(.{});
        try t.log.expected.prepare(.{ P1.ident(1), Move.Fly });

        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 705911761); // (1/163) ** 4

        try expectEqual(PP.init(16, 3), t.actual.p1.active.move(1).pp);
        try expectEqual(PP.init(16, 3), t.actual.p1.active.move(1).pp);

        try t.log.expected.move(.{ P2.ident(1), Move.SkullBash, P1.ident(1), Move.SkullBash });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
        try t.log.expected.move(.{ P1.ident(1), Move.Fly, P2.ident(1), Move.Fly });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P1.ident(1)});
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(forced, forced));
        try t.expectProbability(7, 128);

        try expectEqual(PP.init(15, 3), t.actual.p1.active.move(1).pp);
        try expectEqual(PP.init(15, 3), t.actual.p1.active.move(1).pp);

        try t.verify();
    }
    // non-Charge
    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                pound, HIT, ~CRIT, MIN_DMG, mirror_move, HIT, ~CRIT, MIN_DMG,
            } else .{
                pound, ~CRIT, MIN_DMG, HIT, mirror_move, ~CRIT, MIN_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Clefairy, .moves = &.{.Metronome} }},
            &.{.{ .species = .Clefable, .moves = &.{.Metronome} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Metronome, P2.ident(1) });
        try t.log.expected.move(.{ P2.ident(1), Move.Pound, P1.ident(1), Move.Metronome });
        t.expected.p1.get(1).hp -= 54;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1), Move.Metronome });
        try t.log.expected.move(.{ P1.ident(1), Move.Pound, P2.ident(1), Move.MirrorMove });
        t.expected.p2.get(1).hp -= 34;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        // (1/163) ** 2 * (255/256) ** 2 * (226/256) * (239/256) * (1/39) ** 2
        try t.expectProbability(195125575, 9642547324387328);
        try t.verify();
    }
}

test "Mirror Move/Metronome + Substitute bug" {
    if (!pkmn.options.miss) return error.SkipZigTest;
    // Multi-hit stops at 1 hit due to stale target.subFainted
    {
        const seismic_toss = comptime metronome(.SeismicToss);
        const bonemerang = comptime metronome(.Bonemerang);
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                seismic_toss, HIT, ~HIT, bonemerang, HIT, ~CRIT, MIN_DMG,
            } else .{
                seismic_toss, HIT,
                ~CRIT, MIN_DMG, ~HIT, bonemerang, ~CRIT, MIN_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Hitmonchan, .moves = &.{.Metronome} }},
            &.{.{ .species = .Kadabra, .moves = &.{ .Substitute, .Sludge } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Substitute });
        t.expected.p2.get(1).hp -= 70;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.SeismicToss, P2.ident(1), Move.Metronome });
        try t.log.expected.end(.{ P2.ident(1), .Substitute });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(255, 41728); // (1/163) * (255/256)

        try t.log.expected.move(.{ P2.ident(1), Move.Sludge, P1.ident(1) });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
        try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.Bonemerang, P2.ident(1), Move.Metronome });
        t.expected.p2.get(1).hp -= 71;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        // BUG: Pokémon Showdown's broken useMove mechanics mean subFainted never gets cleared
        if (showdown) {
            try t.log.expected.hitcount(.{ P2.ident(1), 1 });
        } else {
            t.expected.p2.get(1).hp -= 71;
            try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
            try t.log.expected.hitcount(.{ P2.ident(1), 2 });
        }
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(1), move(2)));
        // (1/163) * (1/256) * (229/256) * (218/256) * (1/39)
        try t.expectProbability(24961, 53326381056);
        try t.verify();
    }
    // Stale target.subFainted persists across switches and skips Explosion faint on 1/256 miss/hit
    {
        const explosion = comptime metronome(.Explosion);
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, HIT, explosion, ~HIT, HIT, explosion, HIT, ~CRIT, MIN_DMG,
            } else .{
                HIT, HIT, explosion, ~CRIT, MIN_DMG, ~HIT,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Snorlax, .moves = &.{ .SeismicToss, .Metronome } }},
            &.{
                .{ .species = .Kadabra, .moves = &.{ .Substitute, .Growl } },
                .{ .species = .Chansey, .moves = &.{.Splash} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Substitute });
        t.expected.p2.get(1).hp -= 70;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.SeismicToss, P2.ident(1) });
        try t.log.expected.end(.{ P2.ident(1), .Substitute });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(255, 256);
        try expectEqual(showdown, t.actual.p2.get(1).sub_fainted);

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.move(.{ P1.ident(1), Move.SeismicToss, P2.ident(2) });
        t.expected.p2.get(2).hp -= 100;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(1), swtch(2)));
        try t.expectProbability(255, 256);

        try t.log.expected.switched(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1) });
        try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.Explosion, P2.ident(1), Move.Metronome });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P1.ident(1)});
        if (showdown) {
            try t.log.expected.turn(.{4});
            try expectEqual(Result.Default, try t.update(move(2), swtch(2)));
            try t.expectProbability(1, 41728); // (1/163) * (1/256)
            try expect(t.actual.p2.get(1).sub_fainted);

            try t.log.expected.move(.{ P2.ident(1), Move.Growl, P1.ident(1) });
            try t.log.expected.boost(.{ P1.ident(1), .Attack, -1 });
            try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
            try t.log.expected.move(.{ P1.ident(1), Move.Explosion, P2.ident(1), Move.Metronome });
            t.expected.p2.get(1).hp = 0;
            try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
            try t.log.expected.faint(.{ P2.ident(1), true });

            try expectEqual(
                Result{ .p1 = .Pass, .p2 = .Switch },
                try t.update(move(2), move(2)),
            );
            // (255/256) * (1/163) * (255/256) * (241/256) * (1/39)
            try t.expectProbability(5223675, 35550920704);
            try expectEqual(523, t.actual.p1.get(1).hp);
        } else {
            t.expected.p1.get(1).hp = 0;
            try t.log.expected.faint(.{ P1.ident(1), false });
            try t.log.expected.win(.{.P2});
            try expectEqual(Result.Lose, try t.update(move(2), swtch(2)));
            try t.expectProbability(1, 41728); // (1/163) * (1/256)
        }

        try t.verify();
    }
}

// Fixed by smogon/pokemon-showdown#8963
test "Hyper Beam + Substitute bug" {
    var t = Test(if (showdown) .{ HIT, ~CRIT, MAX_DMG } else .{ ~CRIT, MAX_DMG, HIT }).init(
        &.{.{ .species = .Abra, .moves = &.{.HyperBeam} }},
        &.{.{ .species = .Jolteon, .moves = &.{ .Substitute, .Splash } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Substitute });
    t.expected.p2.get(1).hp -= 83;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.HyperBeam, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Substitute });
    try t.log.expected.mustrecharge(.{P1.ident(1)});
    try t.log.expected.turn(.{2});

    // Should require recharge if it doesn't knock out the Substitute
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(48319, 2555904); // (229/256) * (211/256) * (1/39)

    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.cant(.{ P1.ident(1), .Recharge });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(forced, move(2)));
    try t.expectProbability(1, 1);
    try t.verify();
}

test "Mimic infinite PP bug" {
    // Mimic first
    {
        var battle = Battle.fixed(
            if (showdown)
                .{ HIT, MAX }
            else
                .{ HIT, 1 } ++ util.repeat(.{ ~CRIT, HIT }, 15),
            &.{.{ .species = .Gengar, .moves = &.{ .Splash, .MegaKick } }},
            &.{
                .{ .species = .Gengar, .level = 99, .moves = &.{ .Mimic, .MegaKick, .Splash } },
                .{ .species = .Clefable, .moves = &.{.Splash} },
            },
        );
        try expectEqual(Result.Default, try battle.update(.{}, .{}, &NULL));

        try expectEqual(Result.Default, try battle.update(move(1), move(1), &NULL));
        try expectEqual(PP.init(15, 3), battle.side(.P2).active.move(1).pp);
        try expectEqual(PP.init(15, 3), battle.side(.P2).get(1).pp[0]);
        try expectEqual(PP.init(8, 3), battle.side(.P2).active.move(2).pp);
        try expectEqual(PP.init(8, 3), battle.side(.P2).get(1).pp[1]);

        for (0..15) |_| {
            try expectEqual(Result.Default, try battle.update(move(1), move(1), &NULL));
        }
        try expectEqual(PP.init(0, 3), battle.side(.P2).active.move(1).pp);
        try expectEqual(PP.init(0, 3), battle.side(.P2).get(1).pp[0]);
        try expectEqual(PP.init(8, 3), battle.side(.P2).active.move(2).pp);
        try expectEqual(PP.init(8, 3), battle.side(.P2).get(1).pp[1]);

        try expectEqual(Result.Default, try battle.update(move(1), swtch(2), &NULL));

        try expectEqual(PP.init(0, 3), battle.side(.P2).get(2).pp[0]);
        try expectEqual(PP.init(8, 3), battle.side(.P2).get(2).pp[1]);

        try expect(battle.state.rng.exhausted());
    }
    // Mimicked move first
    {
        var battle = Battle.fixed(
            if (showdown)
                .{ HIT, MAX }
            else
                .{ HIT, 1 } ++ util.repeat(.{ ~CRIT, HIT }, 15),
            &.{.{ .species = .Gengar, .moves = &.{ .Splash, .MegaKick } }},
            &.{
                .{ .species = .Gengar, .level = 99, .moves = &.{ .MegaKick, .Mimic, .Splash } },
                .{ .species = .Clefable, .moves = &.{.Splash} },
            },
        );
        try expectEqual(Result.Default, try battle.update(.{}, .{}, &NULL));

        try expectEqual(Result.Default, try battle.update(move(1), move(2), &NULL));
        try expectEqual(PP.init(8, 3), battle.side(.P2).active.move(1).pp);
        try expectEqual(PP.init(8, 3), battle.side(.P2).get(1).pp[0]);
        try expectEqual(PP.init(15, 3), battle.side(.P2).active.move(2).pp);
        try expectEqual(PP.init(15, 3), battle.side(.P2).get(1).pp[1]);

        for (0..15) |_| {
            try expectEqual(Result.Default, try battle.update(move(1), move(2), &NULL));
        }
        try expectEqual(PP.init(8, 3), battle.side(.P2).active.move(1).pp);
        try expectEqual(PP.init(8, 3), battle.side(.P2).get(1).pp[0]);
        try expectEqual(PP.init(0, 3), battle.side(.P2).active.move(2).pp);
        try expectEqual(PP.init(0, 3), battle.side(.P2).get(1).pp[1]);

        try expectEqual(Result.Default, try battle.update(move(1), swtch(2), &NULL));

        try expectEqual(PP.init(8, 3), battle.side(.P2).get(2).pp[0]);
        try expectEqual(PP.init(0, 3), battle.side(.P2).get(2).pp[1]);

        try expect(battle.state.rng.exhausted());
    }
}

// Fixed by smogon/pokemon-showdown#11859
test "Mirror Move + Wrap bug" {
    const MIN_WRAP = MIN;

    var t = Test((if (showdown)
        .{ ~HIT, HIT, ~CRIT, MIN_DMG, MIN_WRAP }
    else
        .{ MIN_WRAP, ~CRIT, MIN_DMG, ~HIT, ~CRIT, MIN_WRAP, ~CRIT, MIN_DMG, HIT })).init(
        &.{.{ .species = .Tentacruel, .moves = &.{ .Wrap, .Surf } }},
        &.{.{ .species = .Pidgeot, .moves = &.{ .MirrorMove, .Gust } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P1.ident(1)});
    try t.log.expected.move(.{ P2.ident(1), Move.MirrorMove, P2.ident(1) });
    try t.log.expected.move(.{ P2.ident(1), Move.Wrap, P1.ident(1), Move.MirrorMove });
    t.expected.p1.get(1).hp -= 20;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(9495, 3407872); // (40/256) * (216/256) * (211/256) * (1/39)

    var n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);

    if (!showdown) try t.log.expected.cant(.{ P1.ident(1), .Bound });
    try t.log.expected.move(.{ P2.ident(1), Move.Wrap, P1.ident(1), Move.Wrap });
    t.expected.p1.get(1).hp -= 20;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(forced, forced));
    try t.expectProbability(3, 8);

    try t.verify();
}

// Fixed by smogon/pokemon-showdown#8966
test "Mirror Move recharge bug" {
    var t = Test((if (showdown)
        .{ HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MAX_DMG }
    else
        .{ ~CRIT, MIN_DMG, HIT, ~CRIT, MAX_DMG, HIT })).init(
        &.{
            .{ .species = .Kadabra, .moves = &.{.HyperBeam} },
            .{ .species = .Haunter, .moves = &.{.Splash} },
        },
        &.{.{ .species = .Pidgeot, .moves = &.{ .MirrorMove, .Gust } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.HyperBeam, P2.ident(1) });
    t.expected.p2.get(1).hp -= 74;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.mustrecharge(.{P1.ident(1)});
    try t.log.expected.move(.{ P2.ident(1), Move.MirrorMove, P2.ident(1) });
    try t.log.expected.move(.{ P2.ident(1), Move.HyperBeam, P1.ident(1), Move.MirrorMove });
    t.expected.p1.get(1).hp = 0;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.faint(.{ P1.ident(1), true });

    try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try t.update(move(1), move(1)));
    // (229/256) ** 2 * (204/256) * (211/256) * (1/39) ** 2
    try t.expectProbability(188105867, 544387104768);

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(swtch(2), .{}));
    try t.expectProbability(1, 1);

    var n = t.battle.actual.choices(.P2, .Move, &choices);
    // Mirror Move should not apply Hyper Beam recharge upon KOing a Pokemon
    try expectEqualSlices(Choice, &[_]Choice{ move(1), move(2) }, choices[0..n]);

    try t.log.expected.move(.{ P1.ident(2), Move.Splash, P1.ident(2) });
    try t.log.expected.activate(.{ P1.ident(2), .Splash });
    try t.log.expected.move(.{ P2.ident(1), Move.MirrorMove, P2.ident(1) });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1), Move.MirrorMove });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);

    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ move(1), move(2) }, choices[0..n]);

    try t.verify();
}

test "Wrap locking + KOs bug" {
    if (!pkmn.options.miss) return error.SkipZigTest;
    const PROC = MIN;
    const MIN_WRAP = MIN;

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, PROC, HIT, ~CRIT, MIN_DMG, MIN_WRAP,
            HIT, ~HIT, HIT, ~CRIT, MIN_DMG, PROC, ~HIT,
            HIT, ~CRIT, MIN_DMG, MIN_WRAP,
            HIT, ~CRIT, MIN_DMG, MIN_WRAP,
        } else .{
            ~CRIT, MIN_DMG, HIT, PROC, MIN_WRAP, ~CRIT, MIN_DMG, HIT,
            HIT, ~CRIT, MIN_DMG, ~HIT, ~CRIT, MIN_DMG, HIT, PROC, ~CRIT, MIN_DMG, ~HIT,
            MIN_WRAP, ~CRIT, MIN_DMG, HIT,
            MIN_WRAP, ~CRIT, MIN_DMG, HIT,
        }
    // zig fmt: on
    ).init(
        &.{
            .{ .species = .Dragonair, .hp = 21, .moves = &.{.Wrap} },
            .{ .species = .Dragonite, .moves = &.{ .DragonRage, .Ember, .Wrap } },
        },
        &.{
            .{ .species = .Beedrill, .hp = 210, .moves = &.{.PoisonSting} },
            .{ .species = .Kakuna, .moves = &.{.Harden} },
        },
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.PoisonSting, P1.ident(1) });
    t.expected.p1.get(1).hp -= 20;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    t.expected.p1.get(1).status = Status.init(.PSN);
    try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(1) });
    t.expected.p2.get(1).hp -= 17;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    t.expected.p1.get(1).hp = 0;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Poison });
    try t.log.expected.faint(.{ P1.ident(1), true });

    // Target should not still be bound after the user faints from residual damage
    try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try t.update(move(1), move(1)));
    // (255/256) * (216/256) * (219/256) *  (221/256) * (1/39) ** 2 * (52/256)
    try t.expectProbability(2848095, 34359738368);

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(swtch(2), .{}));
    try t.expectProbability(1, 1);

    try t.log.expected.move(.{ P1.ident(2), Move.DragonRage, P2.ident(1) });
    t.expected.p2.get(1).hp -= 40;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.PoisonSting, P1.ident(2) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P2.ident(1)});
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(255, 65536); // (255/256) * (1/256)

    try t.log.expected.move(.{ P1.ident(2), Move.Ember, P2.ident(1) });
    try t.log.expected.supereffective(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 91;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    t.expected.p2.get(1).status = Status.init(.BRN);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
    try t.log.expected.move(.{ P2.ident(1), Move.PoisonSting, P1.ident(2) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 20;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Burn });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    try t.expectProbability(2295, 268435456); // (255/256) * (1/256) * (216/256) * (1/39) * (26/256)

    try t.log.expected.move(.{ P1.ident(2), Move.Wrap, P2.ident(1) });
    t.expected.p2.get(1).hp -= 23;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.cant(.{ P2.ident(1), .Bound });
    t.expected.p2.get(1).hp = 0;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Burn });
    try t.log.expected.faint(.{ P2.ident(1), true });

    try expectEqual(Result{ .p1 = .Pass, .p2 = .Switch }, try t.update(move(3), move(1)));
    try t.expectProbability(243, 13312); // (216/256) * (216/256) * (1/39)

    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    try t.log.expected.turn(.{5});

    try expectEqual(Result.Default, try t.update(.{}, swtch(2)));
    try t.expectProbability(1, 1);

    // User should not still be locked into Wrap after residual KO
    const n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ move(1), move(2), move(3) }, choices[0..n]);

    try t.log.expected.move(.{ P1.ident(2), Move.Wrap, P2.ident(2) });
    t.expected.p2.get(2).hp -= 21;
    try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
    try t.log.expected.cant(.{ P2.ident(2), .Bound });
    try t.log.expected.turn(.{6});

    try expectEqual(Result.Default, try t.update(move(3), move(1)));
    try t.expectProbability(243, 13312); // (216/256) * (216/256) * (1/39)
    try t.verify();
}

test "Thrashing + Substitute bugs" {
    const THRASH_3 = if (showdown) comptime ranged(1, 4 - 2) - 1 else MIN;

    // Thrash should lock the user into the move even if it hits a Substitute
    // Fixed by smogon/pokemon-showdown#8963
    {
        var t = Test((if (showdown)
            .{ THRASH_3, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG }
        else
            .{ THRASH_3, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT })).init(
            &.{.{ .species = .Nidoking, .level = 50, .moves = &.{ .Thrash, .ThunderWave } }},
            &.{.{ .species = .Vileplume, .moves = &.{ .Substitute, .Splash } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Substitute });
        t.expected.p2.get(1).hp -= 88;
        var subhp: u8 = 89;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Thrash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Substitute });
        subhp -= 18;
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(9095, 425984); // (255/256) * (214/256) * (1/39)
        try expectEqual(subhp, t.actual.p2.active.volatiles.substitute);

        const n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.Thrash, P2.ident(1), Move.Thrash });
        try t.log.expected.activate(.{ P2.ident(1), .Substitute });
        subhp -= 18;
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(forced, move(2)));
        try t.expectProbability(9095, 425984); // (255/256) * (214/256) * (1/39)
        try expectEqual(subhp, t.actual.p2.active.volatiles.substitute);

        try t.verify();
    }
    // Thrash should lock the user into the move even if it breaks a Substitute
    // Fixed by smogon/pokemon-showdown#9315
    {
        var t = Test((if (showdown)
            .{ THRASH_3, HIT, ~CRIT, MAX_DMG, HIT, ~CRIT, MIN_DMG }
        else
            .{ THRASH_3, ~CRIT, MAX_DMG, HIT, ~CRIT, MIN_DMG, HIT })).init(
            &.{.{ .species = .Nidoking, .moves = &.{ .Thrash, .ThunderWave } }},
            &.{.{ .species = .Abra, .moves = &.{ .Substitute, .Splash } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Substitute });
        t.expected.p2.get(1).hp -= 63;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Thrash, P2.ident(1) });
        try t.log.expected.end(.{ P2.ident(1), .Substitute });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(9095, 425984); // (255/256) * (214/256) * (1/39)

        const n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.Thrash, P2.ident(1), Move.Thrash });
        t.expected.p2.get(1).hp -= 142;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(forced, move(2)));
        try t.expectProbability(9095, 425984); // (255/256) * (214/256) * (1/39)

        try t.verify();
    }
}

// Fixed by smogon/pokemon-showdown#11803
test "Thrashing speed tie bug" {
    const THRASH_4 = MAX;

    var t = Test((if (showdown)
        .{ TIE_1, THRASH_4, HIT, ~CRIT, MIN_DMG, TIE_1, HIT, ~CRIT, MIN_DMG }
    else
        .{ TIE_1, THRASH_4, ~CRIT, MIN_DMG, HIT, TIE_1, ~CRIT, MIN_DMG, HIT })).init(
        &.{.{ .species = .Dratini, .moves = &.{.Thrash} }},
        &.{.{ .species = .Vileplume, .moves = &.{.Splash} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Thrash, P2.ident(1) });
    t.expected.p2.get(1).hp -= 55;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(19635, 1703936); // (1/2) * (255/256) * (231/256) * (1/39)

    try t.log.expected.move(.{ P1.ident(1), Move.Thrash, P2.ident(1), Move.Thrash });
    t.expected.p2.get(1).hp -= 55;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(forced, move(1)));
    try t.expectProbability(19635, 1703936); // (1/2) * (255/256) * (231/256) * (1/39)
    try t.verify();
}

// Fixed by smogon/pokemon-showdown#9475
test "Min/max stat recalculation bug" {
    const PAR_CAN = MAX;
    const HI_PROC = comptime ranged(77, 256) - 1;

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, HIT, PAR_CAN, NOP, HIT, HIT, HIT, HIT, ~CRIT,
            MIN_DMG, HI_PROC, PAR_CAN, NOP, HIT, PAR_CAN, HIT, PAR_CAN,
        } else .{
            HIT, HIT, PAR_CAN, HIT, HIT, HIT, ~CRIT,
            MIN_DMG, HIT, HI_PROC, PAR_CAN, HIT, PAR_CAN, HIT, PAR_CAN,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Jolteon, .moves = &.{ .StringShot, .ThunderWave, .Lick, .Splash } }},
        &.{.{ .species = .Omanyte, .hp = 1, .level = 51, .moves = &.{ .Splash, .Rest } }},
    );
    defer t.deinit();
    try t.start();

    try expectEqual(88, t.actual.p2.active.stats.spe);

    try t.log.expected.move(.{ P1.ident(1), Move.StringShot, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Speed, -1 });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(121, 128); // (242/256)
    try expectEqual(-1, t.actual.p2.active.boosts.spe());
    try expectEqual(58, t.actual.p2.active.stats.spe);

    try t.log.expected.move(.{ P1.ident(1), Move.ThunderWave, P2.ident(1) });
    t.expected.p2.get(1).status = Status.init(.PAR);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Rest, P2.ident(1) });
    t.expected.p2.get(1).hp += 143;
    t.expected.p2.get(1).status = Status.slf(2);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .From, Move.Rest });
    try t.log.expected.heal(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Silent });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    try t.expectProbability(49215, 65536); // (255/256) * (193/256)
    try expectEqual(-1, t.actual.p2.active.boosts.spe());
    try expectEqual(14, t.actual.p2.active.stats.spe);

    try t.log.expected.move(.{ P1.ident(1), Move.StringShot, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Speed, -1 });
    try t.log.expected.cant(.{ P2.ident(1), .Sleep });
    t.expected.p2.get(1).status -= 1;
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(1), forced));
    try t.expectProbability(121, 128); // (242/256)
    try expectEqual(-2, t.actual.p2.active.boosts.spe());
    try expectEqual(44, t.actual.p2.active.stats.spe);

    try t.log.expected.move(.{ P1.ident(1), Move.StringShot, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Speed, -1 });
    try t.log.expected.curestatus(.{ P2.ident(1), t.expected.p2.get(1).status, .Message });
    t.expected.p2.get(1).status = 0;
    try t.log.expected.turn(.{5});

    try expectEqual(Result.Default, try t.update(move(1), forced));
    try t.expectProbability(121, 128); // (242/256)
    try expectEqual(-3, t.actual.p2.active.boosts.spe());
    try expectEqual(35, t.actual.p2.active.stats.spe);

    try t.log.expected.move(.{ P1.ident(1), Move.StringShot, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Speed, -1 });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{6});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(121, 128); // (242/256)
    try expectEqual(-4, t.actual.p2.active.boosts.spe());
    try expectEqual(29, t.actual.p2.active.stats.spe);

    try t.log.expected.move(.{ P1.ident(1), Move.Lick, P2.ident(1) });
    t.expected.p2.get(1).hp -= 22;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    t.expected.p2.get(1).status = Status.init(.PAR);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Rest, P2.ident(1) });
    t.expected.p2.get(1).hp += 22;
    t.expected.p2.get(1).status = Status.slf(2);
    try t.log.expected.status(.{ P2.ident(1), Status.slf(2), .From, Move.Rest });
    try t.log.expected.heal(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Silent });
    try t.log.expected.turn(.{7});

    try expectEqual(Result.Default, try t.update(move(3), move(2)));
    // (255/256) * (191/256) * (1/39) * (77/256) * (193/256)
    try t.expectProbability(241268335, 55834574848);
    try expectEqual(-4, t.actual.p2.active.boosts.spe());
    try expectEqual(7, t.actual.p2.active.stats.spe);

    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.cant(.{ P2.ident(1), .Sleep });
    t.expected.p2.get(1).status -= 1;
    try t.log.expected.turn(.{8});

    try expectEqual(Result.Default, try t.update(move(4), forced));
    try t.expectProbability(1, 1);

    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.curestatus(.{ P2.ident(1), t.expected.p2.get(1).status, .Message });
    t.expected.p2.get(1).status = 0;
    try t.log.expected.turn(.{9});

    try expectEqual(Result.Default, try t.update(move(4), forced));
    try t.expectProbability(1, 1);

    try t.log.expected.move(.{ P1.ident(1), Move.ThunderWave, P2.ident(1) });
    t.expected.p2.get(1).status = Status.init(.PAR);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{10});

    try expectEqual(Result.Default, try t.update(move(2), move(1)));
    try t.expectProbability(49215, 65536); // (255/256) * (193/256)
    try expectEqual(-4, t.actual.p2.active.boosts.spe());
    try expectEqual(1, t.actual.p2.active.stats.spe);

    try t.log.expected.move(.{ P1.ident(1), Move.StringShot, P2.ident(1) });
    if (showdown) {
        try t.log.expected.boost(.{ P2.ident(1), .Speed, -1 });
        try t.log.expected.boost(.{ P2.ident(1), .Speed, 1 });
    }
    try t.log.expected.fail(.{ P2.ident(1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    try t.log.expected.turn(.{11});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(23353, 32768); // (242/256) * (193/256)
    try expectEqual(-4, t.actual.p2.active.boosts.spe());
    try expectEqual(1, t.actual.p2.active.stats.spe);

    try t.verify();
}

// Glitches

test "0 damage glitch" {
    // https://pkmn.cc/bulba-glitch-1#0_damage_glitch
    // https://www.youtube.com/watch?v=fxNzPeLlPTU
    var t = Test(if (showdown)
        .{ HIT, HIT, ~CRIT, HIT, HIT, HIT, ~CRIT }
    else
        .{ HIT, ~CRIT, HIT, HIT, HIT, ~CRIT, HIT }).init(
        &.{.{ .species = .Bulbasaur, .moves = &.{.Growl} }},
        &.{
            .{ .species = .Bellsprout, .level = 2, .stats = .{}, .moves = &.{.VineWhip} },
            .{ .species = .Chansey, .level = 2, .stats = .{}, .moves = &.{.VineWhip} },
        },
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Growl, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Attack, -1 });
    try t.log.expected.move(.{ P2.ident(1), Move.VineWhip, P1.ident(1) });
    if (showdown) {
        try t.log.expected.resisted(.{P1.ident(1)});
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    } else {
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
    }
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(3836475, 4194304); // (255/256) ** 2 * (236/256)

    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    try t.log.expected.move(.{ P1.ident(1), Move.Growl, P2.ident(2) });
    try t.log.expected.boost(.{ P2.ident(2), .Attack, -1 });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(1), swtch(2)));
    try t.expectProbability(255, 256);

    try t.log.expected.move(.{ P1.ident(1), Move.Growl, P2.ident(2) });
    try t.log.expected.boost(.{ P2.ident(2), .Attack, -1 });
    try t.log.expected.move(.{ P2.ident(2), Move.VineWhip, P1.ident(1) });
    if (showdown) {
        try t.log.expected.resisted(.{P1.ident(1)});
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    } else {
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(2)});
    }
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(15020775, 16777216); // (255/256) ** 2 * (231/256)

    try t.verify();
}

test "1/256 miss glitch" {
    if (!pkmn.options.miss) return error.SkipZigTest;
    // https://pkmn.cc/bulba-glitch-1#1.2F256_miss_glitch
    var t = Test(if (showdown)
        .{ ~HIT, ~HIT }
    else
        .{ CRIT, MAX_DMG, ~HIT, CRIT, MAX_DMG, ~HIT }).init(
        &.{.{ .species = .Jigglypuff, .moves = &.{.Pound} }},
        &.{.{ .species = .NidoranF, .moves = &.{.Scratch} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.Scratch, P1.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P2.ident(1)});
    try t.log.expected.move(.{ P1.ident(1), Move.Pound, P2.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P1.ident(1)});
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1, 65536); // (255/256) ** 2
    try t.verify();
}

// Fixed by smogon/pokemon-showdown#9201
test "Bide damage accumulation glitches" {
    // https://glitchcity.wiki/Bide_fainted_Pokémon_damage_accumulation_glitch
    // https://glitchcity.wiki/Bide_non-damaging_move/action_damage_accumulation_glitch
    // https://www.youtube.com/watch?v=IVxHGyNDW4g
    const BIDE_2 = MIN;

    // Non-damaging move/action damage accumulation
    {
        var t = Test((if (showdown)
            .{ BIDE_2, HIT, ~CRIT, MIN_DMG }
        else
            .{ BIDE_2, ~CRIT, MIN_DMG, HIT })).init(
            &.{
                .{ .species = .Poliwrath, .level = 40, .moves = &.{ .Surf, .Splash } },
                .{ .species = .Snorlax, .level = 80, .moves = &.{.Rest} },
            },
            &.{.{ .species = .Chansey, .level = 80, .moves = &.{.Bide} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Bide, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Bide });
        try t.log.expected.move(.{ P1.ident(1), Move.Surf, P2.ident(1) });
        t.expected.p2.get(1).hp -= 18;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1445, 65536); // (255/256) * (221/256) * (1/39)

        try t.log.expected.activate(.{ P2.ident(1), .Bide });
        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(2), forced));
        try t.expectProbability(1, 1);

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.end(.{ P2.ident(1), .Bide });
        t.expected.p1.get(2).hp -= 72;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(swtch(2), forced));
        try t.expectProbability(1, 2);

        try t.verify();
    }
    // Fainted Pokémon damage accumulation desync
    {
        var t = Test((if (showdown)
            .{ HIT, BIDE_2, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG }
        else
            .{ HIT, BIDE_2, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT })).init(
            &.{
                .{ .species = .Wigglytuff, .hp = 179, .moves = &.{ .Splash, .TriAttack } },
                .{ .species = .Snorlax, .moves = &.{.DefenseCurl} },
            },
            &.{.{ .species = .Chansey, .moves = &.{ .Toxic, .Bide } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Toxic, P1.ident(1) });
        t.expected.p1.get(1).status = if (showdown) Status.TOX else Status.init(.PSN);
        try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
        t.expected.p1.get(1).hp -= 30;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Poison });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(27, 32); // (216/256)

        try t.log.expected.move(.{ P2.ident(1), Move.Bide, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Bide });
        try t.log.expected.move(.{ P1.ident(1), Move.TriAttack, P2.ident(1) });
        t.expected.p2.get(1).hp -= 191;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        t.expected.p1.get(1).hp -= 60;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Poison });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(2), move(2)));
        try t.expectProbability(765, 32768); // (255/256) * (234/256) * (1/39)

        try t.log.expected.activate(.{ P2.ident(1), .Bide });
        try t.log.expected.move(.{ P1.ident(1), Move.TriAttack, P2.ident(1) });
        t.expected.p2.get(1).hp -= 191;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        t.expected.p1.get(1).hp = 0;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Poison });
        if (!desyncs) try t.log.expected.faint(.{ P1.ident(1), true });

        _ = t.battle.actual.choices(.P2, .Move, &choices);

        const result = if (!desyncs) Result{ .p1 = .Switch, .p2 = .Pass } else Result.Error;
        try expectEqual(result, try t.update(move(2), forced));
        try t.expectProbability(765, 32768); // (255/256) * (234/256) * (1/39)

        if (!desyncs) {
            try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
            try t.log.expected.turn(.{4});

            try expectEqual(Result.Default, try t.update(swtch(2), .{}));
            try t.expectProbability(1, 1);

            // Under Desync Clause Mod (smogon/pokemon-showdown#12159), Bide's accumulated damage
            // is preserved when the opponent faints (acting player's POV; here 191 < 256 so the
            // cartridge's high-byte clear leaves 191 intact before turn 3's 191 is added -> 382)
            try t.log.expected.end(.{ P2.ident(1), .Bide });
            t.expected.p1.get(2).hp = 0;
            try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
            try t.log.expected.faint(.{ P1.ident(2), false });
            try t.log.expected.win(.{.P2});

            try expectEqual(Result.Lose, try t.update(move(1), forced));
            try t.expectProbability(1, 2);
        }

        try t.verify();
    }
}

test "Counter glitches" {
    // https://pkmn.cc/bulba-glitch-1#Counter_glitches
    // https://glitchcity.wiki/Counter_glitches_(Generation_I)
    // https://www.youtube.com/watch?v=ftTalHMjPRY
    const PAR_CAN = MAX;
    const PAR_CANT = MIN;

    // self-Counter
    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, PAR_CAN, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, PAR_CANT, HIT,
            } else .{
                HIT,
                PAR_CAN, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
                PAR_CANT, ~CRIT, HIT,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Jolteon, .moves = &.{ .Agility, .Tackle } }},
            &.{.{
                .species = .Chansey,
                .level = 80,
                .moves = &.{ .ThunderWave, .MegaDrain, .Counter },
            }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Agility, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Speed, 2 });
        try t.log.expected.move(.{ P2.ident(1), Move.ThunderWave, P1.ident(1) });
        t.expected.p1.get(1).status = Status.init(.PAR);
        try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(255, 256);

        try t.log.expected.move(.{ P1.ident(1), Move.Tackle, P2.ident(1) });
        t.expected.p2.get(1).hp -= 67;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.MegaDrain, P1.ident(1) });
        t.expected.p1.get(1).hp -= 19;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        t.expected.p2.get(1).hp += 9;
        try t.log.expected.heal(.{
            P2.ident(1),
            t.expected.p2.get(1),
            t.set(.P2, 1),
            .Drain,
            P1.ident(1),
        });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(2), move(2)));
        // (193/256) * (242/256) * (255/256) * (191/256) * (231/256) * (1/39) ** 2
        try t.expectProbability(29193468535, 92908732547072);

        try t.log.expected.cant(.{ P1.ident(1), .Paralysis });
        try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
        t.expected.p1.get(1).hp -= 2 * 9;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(move(2), move(3)));
        try t.expectProbability(16065, 65536); // (63/256) * (255/256)
        try t.verify();
    }
    // Desync
    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, PAR_CAN, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, PAR_CANT, HIT,
            } else if (!desyncs) .{
                HIT,
                PAR_CAN, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
                PAR_CANT, ~CRIT, HIT,
            } else .{
                HIT,
                PAR_CAN, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
                PAR_CANT, ~CRIT,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Jolteon, .moves = &.{ .Agility, .Tackle } }},
            &.{.{
                .species = .Chansey,
                .level = 80,
                .moves = &.{ .ThunderWave, .MegaDrain, .Counter },
            }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Agility, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Speed, 2 });
        try t.log.expected.move(.{ P2.ident(1), Move.ThunderWave, P1.ident(1) });
        t.expected.p1.get(1).status = Status.init(.PAR);
        try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(255, 256);

        try t.log.expected.move(.{ P1.ident(1), Move.Tackle, P2.ident(1) });
        t.expected.p2.get(1).hp -= 67;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.MegaDrain, P1.ident(1) });
        t.expected.p1.get(1).hp -= 19;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        t.expected.p2.get(1).hp += 9;
        try t.log.expected.heal(.{
            P2.ident(1),
            t.expected.p2.get(1),
            t.set(.P2, 1),
            .Drain,
            P1.ident(1),
        });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(2), move(2)));
        // (193/256) * (242/256) * (255/256) * (191/256) * (231/256) * (1/39) ** 2
        try t.expectProbability(29193468535, 92908732547072);

        try t.log.expected.cant(.{ P1.ident(1), .Paralysis });
        try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
        if (!desyncs) {
            t.expected.p1.get(1).hp -= 18;
            try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
            try t.log.expected.turn(.{4});
        }

        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(move(1), move(3)));
        // (63/256) * (255/256) vs. (63/256)
        try if (!desyncs) t.expectProbability(16065, 65536) else t.expectProbability(63, 256);
        try t.verify();
    }
    // Sleeping switch-in with Counter in slot 1 (smogon/pokemon-showdown#12159)
    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
            } else if (!desyncs) .{
                ~CRIT, MIN_DMG, HIT, TIE_1, ~CRIT, MIN_DMG, HIT, ~CRIT,
            } else .{
                ~CRIT, MIN_DMG, HIT, TIE_1, ~CRIT, MIN_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{
                .{ .species = .Snorlax, .moves = &.{.Tackle} },
                .{
                    .species = .Chansey,
                    .status = Status.slp(2),
                    .moves = &.{ .Counter, .Splash },
                },
            },
            &.{.{ .species = .Chansey, .moves = &.{ .Splash, .Tackle, .Counter } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.Tackle, P2.ident(1) });
        t.expected.p2.get(1).hp -= 112;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(29161, 1277952); // (242/256) * (241/256) * (1/39)

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.move(.{ P2.ident(1), Move.Tackle, P1.ident(2) });
        t.expected.p1.get(2).hp -= 39;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(swtch(2), move(2)));
        // (1/2 on cartridge) * (242/256) * (231/256) * (1/39)
        try t.expectProbability(9317, if (showdown) 425984 else 851968);

        // P1 chooses Fight while asleep -> opponent sees slot 1 (Counter) as wEnemySelectedMove.
        // On cartridge, equal-speed Chanseys already desync in turnOrder (GB2 rolls speed tie).
        if (!desyncs) {
            try t.log.expected.cant(.{ P1.ident(2), .Sleep });
            try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(2) });
            try t.log.expected.fail(.{ P2.ident(1), .None });
            try t.log.expected.turn(.{4});
        }

        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(forced, move(3)));
        try if (showdown)
            t.expectProbability(765, 896) // (6/7) * (255/256)
        else if (!desyncs)
            t.expectProbability(6, 7)
        else
            t.expectProbability(1, 1);
        try t.verify();
    }
    // Faster sleeping switch-in with Counter in slot 1 agrees on turnOrder, desyncs in Counter
    // on cartridge; Pokémon Showdown activates Desync Clause Mod and fails Counter
    {
        var t = Test(if (showdown)
            .{ HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT }
        else
            .{ ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT }).init(
            &.{
                .{ .species = .Snorlax, .moves = &.{.Tackle} },
                .{
                    .species = .Electrode,
                    .status = Status.slp(2),
                    .moves = &.{ .Counter, .Splash },
                },
            },
            &.{.{ .species = .Chansey, .moves = &.{ .Splash, .Tackle, .Counter } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.Tackle, P2.ident(1) });
        t.expected.p2.get(1).hp -= 112;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t.update(move(1), move(1)));

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.move(.{ P2.ident(1), Move.Tackle, P1.ident(2) });
        t.expected.p1.get(2).hp -= 18;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
        try t.log.expected.turn(.{3});
        try expectEqual(Result.Default, try t.update(swtch(2), move(2)));

        try t.log.expected.cant(.{ P1.ident(2), .Sleep });
        t.expected.p1.get(2).status -= 1;
        try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(2) });
        if (!desyncs) {
            try t.log.expected.fail(.{ P2.ident(1), .None });
            try t.log.expected.turn(.{4});
        }
        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(forced, move(3)));
        try t.verify();
    }
    // Horn Drill / Guillotine breaking Substitute can be Countered on cartridge (1 BP, Normal)
    {
        var t = Test(if (showdown)
            .{ HIT, HIT }
        else
            .{ CRIT, MAX_DMG, HIT, ~CRIT, HIT }).init(
            &.{.{ .species = .Tauros, .moves = &.{ .Splash, .HornDrill } }},
            &.{.{ .species = .Chansey, .moves = &.{ .Substitute, .Counter } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
        try t.log.expected.activate(.{ P1.ident(1), .Splash });
        try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Substitute });
        t.expected.p2.get(1).hp -= 175;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 1);

        try t.log.expected.move(.{ P1.ident(1), Move.HornDrill, P2.ident(1) });
        try t.log.expected.end(.{ P2.ident(1), .Substitute });
        try t.log.expected.ohko(.{});
        try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
        if (showdown) {
            try t.log.expected.fail(.{ P2.ident(1), .None });
            try t.log.expected.turn(.{3});
        } else {
            t.expected.p1.get(1).hp = 0;
            try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
            try t.log.expected.faint(.{ P1.ident(1), false });
            try t.log.expected.win(.{.P2});
        }

        const result = if (showdown) Result.Default else Result.Lose;
        try expectEqual(result, try t.update(move(2), move(2)));
        // (76/256) * (255/256) vs. (76/256) * (1/39) * (255/256)
        try if (showdown) t.expectProbability(4845, 16384) else t.expectProbability(1615, 212992);
        try t.verify();
    }
    // Bide unleash sets MovePower = 1 (Normal), making it Counterable on cartridge without desync
    {
        const BIDE_2 = MIN;
        var t = Test(if (showdown)
            .{ BIDE_2, HIT, ~CRIT, MIN_DMG, HIT, HIT }
        else
            .{ BIDE_2, ~CRIT, MIN_DMG, HIT, ~CRIT, ~CRIT, HIT }).init(
            &.{.{ .species = .Tauros, .moves = &.{.Bide} }},
            &.{.{ .species = .Chansey, .moves = &.{ .Tackle, .Counter } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Bide, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Bide });
        try t.log.expected.move(.{ P2.ident(1), Move.Tackle, P1.ident(1) });
        t.expected.p1.get(1).hp -= 16;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(9317, 425984); // (242/256) * (231/256) * (1/39)

        // While storing Bide (0 BP), Counter fails without desync
        try t.log.expected.activate(.{ P1.ident(1), .Bide });
        try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
        try t.log.expected.fail(.{ P2.ident(1), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(forced, move(2)));
        try if (showdown) t.expectProbability(255, 256) else t.expectProbability(1, 1);

        // On Bide unleash, cartridge allows Counter (no desync); Showdown fails
        try t.log.expected.end(.{ P1.ident(1), .Bide });
        t.expected.p2.get(1).hp -= 64;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
        if (showdown) {
            try t.log.expected.fail(.{ P2.ident(1), .None });
        } else {
            t.expected.p1.get(1).hp -= 128;
            try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        }
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(forced, move(2)));
        try t.expectProbability(255, 512); // (1/2) * (255/256)
        try t.verify();
    }
    // Confusion self-hit overwrites MovePower = 40, MoveType = NORMAL on cartridge
    {
        const NO_PROC = MAX;
        const CFZ_5 = MAX;
        const CFZ_CAN = if (showdown) comptime ranged(128, 256) - 1 else MIN;
        const CFZ_CANT = if (showdown) CFZ_CAN + 1 else MAX;
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, ~CRIT, MIN_DMG, NO_PROC, HIT, CFZ_5,
                CFZ_CANT, HIT,
                CFZ_CANT, HIT,
                CFZ_CANT, HIT,
                CFZ_CAN, PAR_CANT, HIT,
            } else if (!desyncs) .{
                ~CRIT, MIN_DMG, HIT, NO_PROC, HIT, CFZ_5,
                CFZ_CANT, ~CRIT, HIT,
                CFZ_CANT, ~CRIT,
                CFZ_CANT, HIT,
                CFZ_CAN, PAR_CANT, ~CRIT, HIT,
            } else .{
                ~CRIT, MIN_DMG, HIT, NO_PROC, HIT, CFZ_5,
                CFZ_CANT, ~CRIT, HIT,
                CFZ_CANT, ~CRIT,
                CFZ_CANT, HIT,
                CFZ_CAN, PAR_CANT, ~CRIT,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Jolteon, .moves = &.{ .Thunderbolt, .Counter } }},
            &.{.{ .species = .Chansey, .moves = &.{ .ConfuseRay, .ThunderWave, .Counter } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Thunderbolt, P2.ident(1) });
        t.expected.p2.get(1).hp -= 105;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.ConfuseRay, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Confusion });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        // (255/256) ** 2 * (191/256) * (1/39) * (230/256)
        try t.expectProbability(476091375, 27917287424);

        // Selecting Electric move and hitting self in confusion: Counter succeeds on cartridge
        try t.log.expected.activate(.{ P1.ident(1), .Confusion });
        t.expected.p1.get(1).hp -= 37;
        try t.log.expected.damage(.{
            P1.ident(1),
            t.expected.p1.get(1),
            t.set(.P1, 1),
            .Confusion,
        });
        try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
        if (showdown) {
            try t.log.expected.fail(.{ P2.ident(1), .None });
        } else {
            t.expected.p1.get(1).hp -= 74;
            try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        }
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(1), move(3)));
        try t.expectProbability(255, 512); // (1/2) * (255/256)

        // Selecting Counter and hitting self in confusion: still fails because SelectedMove=Counter
        try t.log.expected.activate(.{ P1.ident(1), .Confusion });
        t.expected.p1.get(1).hp -= 37;
        try t.log.expected.damage(.{
            P1.ident(1),
            t.expected.p1.get(1),
            t.set(.P1, 1),
            .Confusion,
        });
        try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
        try t.log.expected.fail(.{ P2.ident(1), .None });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(move(2), move(3)));
        // (3/4) * (1/2) * (255/256) vs. (3/4) * (1/2)
        try if (showdown) t.expectProbability(765, 2048) else t.expectProbability(3, 8);

        // Self-hit sets counterable + overwritten; Thunder Wave preserves last_damage
        try t.log.expected.activate(.{ P1.ident(1), .Confusion });
        t.expected.p1.get(1).hp -= 37;
        try t.log.expected.damage(.{
            P1.ident(1),
            t.expected.p1.get(1),
            t.set(.P1, 1),
            .Confusion,
        });
        try t.log.expected.move(.{ P2.ident(1), Move.ThunderWave, P1.ident(1) });
        t.expected.p1.get(1).status = Status.init(.PAR);
        try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
        try t.log.expected.turn(.{5});

        try expectEqual(Result.Default, try t.update(move(1), move(2)));
        try t.expectProbability(85, 256); // (2/3) * (1/2) * (255/256)

        // Selecting Thunderbolt reloads MovePower/MoveType (clearing overwritten); full para leaves
        // opponent with stale confusion self-hit data -> real Counter desync on cartridge
        try t.log.expected.activate(.{ P1.ident(1), .Confusion });
        try t.log.expected.cant(.{ P1.ident(1), .Paralysis });
        try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
        if (showdown) {
            try t.log.expected.fail(.{ P2.ident(1), .None });
            try t.log.expected.turn(.{6});
        } else if (!desyncs) {
            t.expected.p1.get(1).hp -= 74;
            try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
            try t.log.expected.turn(.{6});
        }

        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(move(1), move(3)));
        // (1/2) * (1/2) * (63/256) * (255/256) vs. (1/2) * (1/2) * (63/256)
        try if (!desyncs) t.expectProbability(16065, 262144) else t.expectProbability(63, 1024);
        try t.verify();
    }
    // AnyMoveToSelect returns early on Struggle without calling GetCurrentMove: after a
    // non-counterable move, unexecuted Struggle keeps stale non-counterable wPlayerMove* (Counter
    // fails cleanly), while executing Struggle loads counterable 50 BP Normal (Counter succeeds)
    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, ~CRIT, MIN_DMG, HIT,
                PAR_CANT, HIT,
                PAR_CAN, HIT, ~CRIT, MIN_DMG, HIT,
            } else .{
                ~CRIT, MIN_DMG, HIT, HIT,
                PAR_CANT, ~CRIT,
                PAR_CAN, ~CRIT, MIN_DMG, HIT, ~CRIT, HIT,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Jolteon, .moves = &.{.WaterGun} }},
            &.{.{ .species = .Chansey, .moves = &.{ .ThunderWave, .Counter } }},
        );
        defer t.deinit();

        t.actual.p1.get(1).pp[0] = 1;
        try t.start();

        try t.log.expected.move(.{ P1.ident(1), Move.WaterGun, P2.ident(1) });
        t.expected.p2.get(1).hp -= 30;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.ThunderWave, P1.ident(1) });
        t.expected.p1.get(1).status = Status.init(.PAR);
        try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
        try t.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(4139925, 218103808); // (191/256) * (1/39) * (255/256) ** 2

        // Unexecuted Struggle preserves stale Water Gun in wPlayerMove* -> Counter fails cleanly
        try t.log.expected.cant(.{ P1.ident(1), .Paralysis });
        try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
        try t.log.expected.fail(.{ P2.ident(1), .None });
        try t.log.expected.turn(.{3});
        try expectEqual(Result.Default, try t.update(move(0), move(2)));
        try if (showdown)
            t.expectProbability(16065, 65536) // (63/256) * (255/256)
        else
            t.expectProbability(63, 256);

        // Executed Struggle reloads wPlayerMove* (50 BP Normal) -> Counter succeeds cleanly
        try t.log.expected.move(.{ P1.ident(1), Move.Struggle, P2.ident(1) });
        t.expected.p2.get(1).hp -= 76;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        t.expected.p1.get(1).hp -= 38;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Recoil });
        try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
        t.expected.p1.get(1).hp -= 152;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{4});
        try expectEqual(Result.Default, try t.update(move(0), move(2)));
        // (193/256) * (191/256) * (1/39) * (255/256) ** 2
        try t.expectProbability(799005525, 55834574848);

        try t.verify();
    }
    // Selecting Struggle after a counterable move preserves stale counterable wPlayerMove* when
    // Struggle does not execute, so Counter succeeds without desync
    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, ~CRIT, MIN_DMG, HIT,
                PAR_CANT, HIT,
            } else .{
                ~CRIT, MIN_DMG, HIT, HIT,
                PAR_CANT, ~CRIT, HIT,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Jolteon, .moves = &.{.Strength} }},
            &.{.{ .species = .Chansey, .moves = &.{ .ThunderWave, .Counter } }},
        );
        defer t.deinit();

        t.actual.p1.get(1).pp[0] = 1;
        try t.start();

        try t.log.expected.move(.{ P1.ident(1), Move.Strength, P2.ident(1) });
        t.expected.p2.get(1).hp -= 121;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.ThunderWave, P1.ident(1) });
        t.expected.p1.get(1).status = Status.init(.PAR);
        try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
        try t.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(4139925, 218103808); // (191/256) * (1/39) * (255/256) ** 2

        try t.log.expected.cant(.{ P1.ident(1), .Paralysis });
        try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(1) });
        t.expected.p1.get(1).hp -= 242;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{3});
        try expectEqual(Result.Default, try t.update(move(0), move(2)));
        try t.expectProbability(16065, 65536); // (63/256) * (255/256)

        try t.verify();
    }
    // Metronome -> Wrap + foe switch resets wPlayerSelectedMove to METRONOME without calling
    // GetCurrentMove, preserving Wrap's counterable wPlayerMovePower/Type across full paralysis
    {
        const wrap = comptime metronome(.Wrap);
        const MIN_WRAP = MIN;
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                PAR_CAN, wrap, HIT, ~CRIT, MIN_DMG, MIN_WRAP,
                PAR_CANT,
                HIT,
                HIT,
            } else .{
                PAR_CAN, wrap, 1, ~CRIT, MIN_DMG, HIT,
                PAR_CANT,
                HIT,
                ~CRIT, HIT,
            }
        // zig fmt: on
        ).init(
            &.{
                .{
                    .species = .Haunter,
                    .status = Status.init(.PAR),
                    .moves = &.{.Metronome},
                },
                .{ .species = .Wartortle, .moves = &.{.Splash} },
            },
            &.{
                .{ .species = .Alakazam, .moves = &.{.Splash} },
                .{ .species = .Dragonair, .moves = &.{ .DragonRage, .Counter } },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(1), Move.Metronome });
        t.expected.p2.get(1).hp -= 12;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t.update(move(1), move(1)));

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.cant(.{ P1.ident(1), .Paralysis });
        try t.log.expected.turn(.{3});
        try expectEqual(Result.Default, try t.update(forced, swtch(2)));

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.move(.{ P2.ident(2), Move.DragonRage, P1.ident(2) });
        t.expected.p1.get(2).hp -= 40;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
        try t.log.expected.turn(.{4});
        try expectEqual(Result.Default, try t.update(swtch(2), move(1)));

        try t.log.expected.switched(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1) });
        try t.log.expected.move(.{ P2.ident(2), Move.Counter, P1.ident(1) });
        t.expected.p1.get(1).hp -= 80;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{5});
        try expectEqual(Result.Default, try t.update(swtch(2), move(2)));
        try t.verify();
    }
}

test "Freeze top move selection glitch" {
    // https://glitchcity.wiki/Freeze_top_move_selection_glitch
    const FRZ = comptime ranged(26, 256) - 1;
    const NO_BRN = FRZ + 1;

    // PP underflow
    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, ~CRIT, MIN_DMG, FRZ, HIT, ~CRIT, MIN_DMG,
                HIT, ~CRIT, MIN_DMG, NO_BRN,
            } else .{
                ~CRIT, MIN_DMG, HIT, FRZ, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{
                .{ .species = .Slowbro, .moves = &.{ .Psychic, .Amnesia, .Splash } },
                .{ .species = .Spearow, .level = 8, .moves = &.{.Peck} },
            },
            &.{.{ .species = .Mew, .moves = &.{ .Blizzard, .FireBlast } }},
        );
        defer t.deinit();

        t.actual.p1.get(1).pp[0] = 0;

        try t.log.expected.move(.{ P2.ident(1), Move.Blizzard, P1.ident(1) });
        try t.log.expected.resisted(.{P1.ident(1)});
        t.expected.p1.get(1).hp -= 50;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        t.expected.p1.get(1).status = Status.init(.FRZ);
        try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
        try t.log.expected.cant(.{ P1.ident(1), .Freeze });
        try t.log.expected.turn(.{2});

        // last_selected_move is Amnesia before getting Frozen
        try expectEqual(Result.Default, try t.update(move(2), move(1)));
        try t.expectProbability(23587, 12582912); // (229/256) * (206/256) * (1/39) * (26/256)
        try expectEqual(t.expected.p1.get(1).status, t.actual.p1.get(1).status);

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.move(.{ P2.ident(1), Move.FireBlast, P1.ident(2) });
        t.expected.p1.get(2).hp = 0;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
        try t.log.expected.faint(.{ P1.ident(2), true });

        try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try t.update(swtch(2), move(2)));
        try t.expectProbability(927, 53248); // (216/256) * (206/256) * (1/39)

        try t.log.expected.switched(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1) });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(swtch(2), .{}));
        try t.expectProbability(1, 1);

        const n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);
        try t.log.expected.move(.{ P2.ident(1), Move.FireBlast, P1.ident(1) });
        try t.log.expected.resisted(.{P1.ident(1)});
        t.expected.p1.get(1).hp -= 50;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.curestatus(.{ P1.ident(1), t.expected.p1.get(1).status, .Message });
        t.expected.p1.get(1).status = 0;
        if (!desyncs) {
            try t.log.expected.move(.{ P1.ident(1), Move.Amnesia, P1.ident(1) });
            try t.log.expected.boost(.{ P1.ident(1), .SpecialAttack, 2 });
            try t.log.expected.boost(.{ P1.ident(1), .SpecialDefense, 2 });
            try t.log.expected.turn(.{4});
        }

        // last_selected_move is still Amnesia but desync occurs as Psychic gets chosen
        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(forced, move(2)));
        if (!desyncs) try expectEqual(PP.init(63, 3), t.actual.p1.get(1).pp[0]);
        try t.expectProbability(927, 53248); // (216/256) * (206/256) * (1/39)
        try t.verify();
    }
    // Non-first move slot thawed without switching (no desync)
    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, ~CRIT, MIN_DMG, FRZ,
                HIT, ~CRIT, MIN_DMG, NO_BRN,
            } else .{
                ~CRIT, MIN_DMG, HIT, FRZ,
                ~CRIT, MIN_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Slowbro, .moves = &.{ .Psychic, .Amnesia } }},
            &.{.{ .species = .Mew, .moves = &.{ .Blizzard, .FireBlast } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Blizzard, P1.ident(1) });
        try t.log.expected.resisted(.{P1.ident(1)});
        t.expected.p1.get(1).hp -= 50;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        t.expected.p1.get(1).status = Status.init(.FRZ);
        try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
        try t.log.expected.cant(.{ P1.ident(1), .Freeze });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(2), move(1)));
        try t.expectProbability(23587, 12582912); // (229/256) * (206/256) * (1/39) * (26/256)

        try t.log.expected.move(.{ P2.ident(1), Move.FireBlast, P1.ident(1) });
        try t.log.expected.resisted(.{P1.ident(1)});
        t.expected.p1.get(1).hp -= 50;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.curestatus(.{ P1.ident(1), t.expected.p1.get(1).status, .Message });
        t.expected.p1.get(1).status = 0;
        try t.log.expected.move(.{ P1.ident(1), Move.Amnesia, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .SpecialAttack, 2 });
        try t.log.expected.boost(.{ P1.ident(1), .SpecialDefense, 2 });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(forced, move(2)));
        try expectEqual(PP.init(31, 3), t.actual.p1.get(1).pp[1]);
        try t.expectProbability(927, 53248); // (216/256) * (206/256) * (1/39)
        try t.verify();
    }
    // Glitch Move 0x00 (thaw before ever selecting a move, smogon/pokemon-showdown#12159)
    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, ~CRIT, MIN_DMG, FRZ,
                HIT, ~CRIT, MIN_DMG, NO_BRN, HIT, ~CRIT, MIN_DMG,
                ~HIT,
            } else if (!desyncs) .{
                ~CRIT, MIN_DMG, HIT, FRZ,
                ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
                ~CRIT, MIN_DMG, ~HIT,
            } else .{
                ~CRIT, MIN_DMG, HIT, FRZ,
                ~CRIT, MIN_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{
                .{ .species = .Snorlax, .moves = &.{.Splash} },
                .{ .species = .Slowbro, .moves = &.{ .Psychic, .Splash } },
            },
            &.{.{ .species = .Mew, .moves = &.{ .IceBeam, .Flamethrower, .MirrorMove } }},
        );
        defer t.deinit();

        // P1 switches into Freeze without ever selecting a move
        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.move(.{ P2.ident(1), Move.IceBeam, P1.ident(2) });
        try t.log.expected.resisted(.{P1.ident(2)});
        t.expected.p1.get(2).hp -= 39;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
        t.expected.p1.get(2).status = Status.init(.FRZ);
        try t.log.expected.status(.{ P1.ident(2), t.expected.p1.get(2).status, .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(swtch(2), move(1)));
        try t.expectProbability(8755, 4194304); // (255/256) * (206/256) * (1/39) * (26/256)

        // Mew thaws Slowbro before Slowbro acts -> Glitch Move 0x00 under -Dshowdown
        try t.log.expected.move(.{ P2.ident(1), Move.Flamethrower, P1.ident(2) });
        try t.log.expected.resisted(.{P1.ident(2)});
        t.expected.p1.get(2).hp -= 39;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
        try t.log.expected.curestatus(.{ P1.ident(2), t.expected.p1.get(2).status, .Message });
        t.expected.p1.get(2).status = 0;
        if (!desyncs) {
            try t.log.expected.move(.{ P1.ident(2), Move.Fissure, P2.ident(1) });
            t.expected.p2.get(1).hp -= 64;
            try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
            try t.log.expected.turn(.{3});
        }

        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(forced, move(2)));
        if (!desyncs) {
            // (255/256) * (206/256) * (1/39) * (80/256) * (241/256) * (1/39)
            try t.expectProbability(10549775, 68048388096);
        } else {
            try t.expectProbability(8755, 425984); // (255/256) * (206/256) * (1/39)
        }

        if (!desyncs) {
            // Slot 1 PP deducted (16 -> 15); DisplayUsedMoveText writes wPlayerMoveNum (Fissure)
            try expectEqual(PP.init(15, 3), t.actual.p1.get(1).pp[0]);
            try expectEqual(Move.Fissure, t.actual.p1.last_used_move);

            // Mirror Move copies Fissure (wPlayerUsedMove = Fissure)
            try t.log.expected.move(.{ P2.ident(1), Move.MirrorMove, P2.ident(1) });
            try t.log.expected.move(.{
                P2.ident(1), Move.Fissure, P1.ident(2), Move.MirrorMove,
            });
            try t.log.expected.lastmiss(.{});
            try t.log.expected.miss(.{P2.ident(1)});
            try t.log.expected.move(.{ P1.ident(2), Move.Splash, P1.ident(2) });
            try t.log.expected.activate(.{ P1.ident(2), .Splash });
            try t.log.expected.turn(.{4});

            try expectEqual(Result.Default, try t.update(move(2), move(3)));
            try t.expectProbability(45, 64);
        }

        try t.verify();
    }
    // Failed Mirror Move (pkmn/engine#15)
    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                TIE_1, HIT, ~CRIT, MIN_DMG, FRZ,
                TIE_2, HIT, ~CRIT, MIN_DMG, NO_BRN, HIT, ~CRIT, MIN_DMG, NO_BRN,
            } else if (!desyncs) .{
                TIE_1, ~CRIT, MIN_DMG, HIT, FRZ,
                TIE_2, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
            } else .{
                TIE_1, ~CRIT, MIN_DMG, HIT, FRZ,
                TIE_2, ~CRIT, MIN_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{.{ .species = .Fearow, .moves = &.{.MirrorMove} }},
            &.{.{ .species = .Mew, .moves = &.{ .IceBeam, .Flamethrower } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1) });
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.IceBeam, P1.ident(1) });
        try t.log.expected.supereffective(.{P1.ident(1)});
        t.expected.p1.get(1).hp -= 185;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        t.expected.p1.get(1).status = Status.init(.FRZ);
        try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        // (1/2) * (255/256) * (206/256) * (1/39) * (26/256)
        try t.expectProbability(8755, 8388608);
        try expectEqual(
            if (showdown) Move.MirrorMove else Move.None,
            t.actual.p1.last_selected_move,
        );

        try t.log.expected.move(.{ P2.ident(1), Move.Flamethrower, P1.ident(1) });
        t.expected.p1.get(1).hp -= 92;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.curestatus(.{ P1.ident(1), t.expected.p1.get(1).status, .Message });
        t.expected.p1.get(1).status = 0;
        if (showdown) {
            try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1) });
            try t.log.expected.move(.{
                P1.ident(1), Move.Flamethrower, P2.ident(1), Move.MirrorMove,
            });
            t.expected.p2.get(1).hp -= 51;
            try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
            try t.log.expected.turn(.{3});
        } else if (!desyncs) {
            try t.log.expected.move(.{ P1.ident(1), Move.Fissure, P2.ident(1) });
            t.expected.p2.get(1).hp -= 55;
            try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
            try t.log.expected.turn(.{3});
        }

        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(forced, move(2)));
        if (showdown) {
            // (1/2) * (255/256) ** 2 * (206/256) ** 2 * (1/39) ** 2 * (230/256)
            try t.expectProbability(8814752875, 46454366273536);
            try expectEqual(30, t.actual.p1.get(1).pp[0]);
        } else if (!desyncs) {
            // (1/2) * (255/256) * (206/256) * (1/39) * (80/256) * (206/256) * (1/39)
            try t.expectProbability(4508825, 68048388096);
            try expectEqual(PP.init(30, 3), t.actual.p1.get(1).pp[0]);
        } else {
            try t.expectProbability(8755, 851968); // (1/2) * (255/256) * (206/256) * (1/39)
        }
        try t.verify();
    }
    // Stale Hyper Beam from a previous teammate desyncs when a frozen mon thaws on cartridge;
    // Pokémon Showdown activates Desync Clause Mod and executes the stale Hyper Beam
    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, NO_BRN, HIT, ~CRIT, MIN_DMG,
            } else if (!desyncs) .{
                ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
            } else .{
                ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{
                .{ .species = .Primeape, .moves = &.{.HyperBeam} },
                .{
                    .species = .Sandshrew,
                    .status = Status.init(.FRZ),
                    .moves = &.{ .SleepPowder, .Splash },
                },
            },
            &.{.{ .species = .Seel, .moves = &.{ .Splash, .Flamethrower } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.HyperBeam, P2.ident(1) });
        t.expected.p2.get(1).hp -= 159;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.mustrecharge(.{P1.ident(1)});
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t.update(move(1), move(1)));

        try t.log.expected.cant(.{ P1.ident(1), .Recharge });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{3});
        try expectEqual(Result.Default, try t.update(forced, move(1)));

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{4});
        try expectEqual(Result.Default, try t.update(swtch(2), move(1)));

        // Seel thaws Sandshrew -> GB1 executes Hyper Beam while GB2 executes Sleep Powder
        try t.log.expected.move(.{ P2.ident(1), Move.Flamethrower, P1.ident(2) });
        t.expected.p1.get(2).hp -= 103;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
        try t.log.expected.curestatus(.{ P1.ident(2), t.expected.p1.get(2).status, .Message });
        t.expected.p1.get(2).status = 0;
        if (!desyncs) {
            try t.log.expected.move(.{ P1.ident(2), Move.HyperBeam, P2.ident(1) });
            t.expected.p2.get(1).hp -= 129;
            try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
            try t.log.expected.mustrecharge(.{P1.ident(2)});
            try t.log.expected.turn(.{5});
        }
        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(forced, move(2)));
        try t.verify();
    }
    // Thawed mon hurting itself in Confusion stops before GetCurrentMove (no Glitch Move / desync)
    {
        const CFZ_5 = if (showdown) MAX else 3;
        const CFZ_CANT = MAX;
        var t = Test(if (showdown)
            .{ HIT, CFZ_5, HIT, ~CRIT, MIN_DMG, NO_BRN, CFZ_CANT }
        else
            .{ HIT, CFZ_5, ~CRIT, MIN_DMG, HIT, CFZ_CANT }).init(
            &.{.{ .species = .Slowbro, .status = Status.init(.FRZ), .moves = &.{.Psychic} }},
            &.{.{ .species = .Mew, .moves = &.{ .ConfuseRay, .Ember } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.ConfuseRay, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Confusion });
        try t.log.expected.cant(.{ P1.ident(1), .Freeze });
        try t.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t.update(forced, move(1)));

        try t.log.expected.move(.{ P2.ident(1), Move.Ember, P1.ident(1) });
        try t.log.expected.resisted(.{P1.ident(1)});
        t.expected.p1.get(1).hp -= 17;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.curestatus(.{ P1.ident(1), t.expected.p1.get(1).status, .Message });
        t.expected.p1.get(1).status = 0;
        try t.log.expected.activate(.{ P1.ident(1), .Confusion });
        t.expected.p1.get(1).hp -= 28;
        try t.log.expected.damage(.{
            P1.ident(1),
            t.expected.p1.get(1),
            t.set(.P1, 1),
            .Confusion,
        });
        try t.log.expected.turn(.{3});
        try expectEqual(Result.Default, try t.update(forced, move(2)));
        try t.verify();
    }
    // Mismatched ChargeEffect moves in the same invulnerability group (Razor Wind vs Solar Beam)
    // stay in sync through the charge turn and desync on release on cartridge; Pokémon Showdown
    // executes stale Razor Wind via Desync Clause
    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                ~HIT, HIT, ~CRIT, MIN_DMG, NO_BRN, ~HIT,
            } else if (!desyncs) .{
                ~CRIT, MIN_DMG, ~HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, ~HIT,
            } else .{
                ~CRIT, MIN_DMG, ~HIT, ~CRIT, MIN_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{
                .{ .species = .Snorlax, .moves = &.{.RazorWind} },
                .{
                    .species = .Slowbro,
                    .status = Status.init(.FRZ),
                    .moves = &.{.SolarBeam},
                },
            },
            &.{.{ .species = .Mew, .moves = &.{ .Splash, .Ember } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.RazorWind, ID{} });
        try t.log.expected.laststill(.{});
        try t.log.expected.prepare(.{ P1.ident(1), Move.RazorWind });
        try t.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t.update(move(1), move(1)));

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.RazorWind, P2.ident(1), Move.RazorWind });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P1.ident(1)});
        try t.log.expected.turn(.{3});
        try expectEqual(Result.Default, try t.update(forced, move(1)));

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{4});
        try expectEqual(Result.Default, try t.update(swtch(2), move(1)));

        // Thawing enters ChargeEffect on both devices with matching CHARGING_UP/INVULNERABLE bits
        try t.log.expected.move(.{ P2.ident(1), Move.Ember, P1.ident(2) });
        try t.log.expected.resisted(.{P1.ident(2)});
        t.expected.p1.get(2).hp -= 17;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
        try t.log.expected.curestatus(.{ P1.ident(2), t.expected.p1.get(2).status, .Message });
        t.expected.p1.get(2).status = 0;
        try t.log.expected.move(.{ P1.ident(2), Move.RazorWind, ID{} });
        try t.log.expected.laststill(.{});
        try t.log.expected.prepare(.{ P1.ident(2), Move.RazorWind });
        try t.log.expected.turn(.{5});
        try expectEqual(Result.Default, try t.update(forced, move(2)));
        try expect(t.actual.p1.active.volatiles.Charging);
        if (desyncs) try expect(t.battle.actual.desync(.P1).charge);

        // Releasing the mismatched charge move desyncs on cartridge; misses cleanly on Showdown
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        if (!desyncs) {
            try t.log.expected.move(.{ P1.ident(2), Move.RazorWind, P2.ident(1), Move.RazorWind });
            try t.log.expected.lastmiss(.{});
            try t.log.expected.miss(.{P1.ident(2)});
            try t.log.expected.turn(.{6});
        }
        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(forced, move(1)));
        try t.verify();
    }
    // Deferred ChargeEffect sets counterable from perceived move (Solar Beam = false while
    // Razor Wind = true): full paralysis clears desync.charge, then Counter still desyncs on
    // cartridge; Pokémon Showdown uses stale Razor Wind so Counter succeeds
    {
        const PAR_CANT = MIN;
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                ~HIT, HIT, ~CRIT, MIN_DMG, NO_BRN, HIT, PAR_CANT, PAR_CANT, HIT,
            } else if (!desyncs) .{
                ~CRIT, MIN_DMG, ~HIT, ~CRIT, MIN_DMG, HIT, HIT, PAR_CANT, PAR_CANT, ~CRIT, HIT,
            } else .{
                ~CRIT, MIN_DMG, ~HIT, ~CRIT, MIN_DMG, HIT, HIT, PAR_CANT, PAR_CANT, ~CRIT,
            }
        // zig fmt: on
        ).init(
            &.{
                .{ .species = .Snorlax, .moves = &.{.RazorWind} },
                .{
                    .species = .Slowbro,
                    .status = Status.init(.FRZ),
                    .moves = &.{.SolarBeam},
                },
            },
            &.{.{ .species = .Mew, .moves = &.{ .Splash, .Ember, .ThunderWave, .Counter } }},
        );
        defer t.deinit();

        t.actual.p1.get(2).pp[0] = 0;
        try t.start();

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.RazorWind, ID{} });
        try t.log.expected.laststill(.{});
        try t.log.expected.prepare(.{ P1.ident(1), Move.RazorWind });
        try t.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t.update(move(1), move(1)));

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.RazorWind, P2.ident(1), Move.RazorWind });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P1.ident(1)});
        try t.log.expected.turn(.{3});
        try expectEqual(Result.Default, try t.update(forced, move(1)));

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{4});
        try expectEqual(Result.Default, try t.update(swtch(2), move(1)));

        try t.log.expected.move(.{ P2.ident(1), Move.Ember, P1.ident(2) });
        try t.log.expected.resisted(.{P1.ident(2)});
        t.expected.p1.get(2).hp -= 17;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
        try t.log.expected.curestatus(.{ P1.ident(2), t.expected.p1.get(2).status, .Message });
        t.expected.p1.get(2).status = 0;
        try t.log.expected.move(.{ P1.ident(2), Move.RazorWind, ID{} });
        try t.log.expected.laststill(.{});
        try t.log.expected.prepare(.{ P1.ident(2), Move.RazorWind });
        try t.log.expected.turn(.{5});
        try expectEqual(Result.Default, try t.update(forced, move(2)));
        if (desyncs) try expect(!t.battle.actual.lastMove(.P1).counterable);

        // Full paralysis clears Charging and desync.charge while preserving last_damage = 17
        try t.log.expected.move(.{ P2.ident(1), Move.ThunderWave, P1.ident(2) });
        t.expected.p1.get(2).status = Status.init(.PAR);
        try t.log.expected.status(.{ P1.ident(2), t.expected.p1.get(2).status, .None });
        try t.log.expected.cant(.{ P1.ident(2), .Paralysis });
        try t.log.expected.turn(.{6});
        try expectEqual(Result.Default, try t.update(forced, move(3)));
        if (desyncs) try expect(!t.battle.actual.desync(.P1).charge);

        // Struggle preserves Razor Wind's counterable wPlayerMove* while enemy holds Solar Beam
        try t.log.expected.cant(.{ P1.ident(2), .Paralysis });
        try t.log.expected.move(.{ P2.ident(1), Move.Counter, P1.ident(2) });
        if (!desyncs) {
            t.expected.p1.get(2).hp -= 34;
            try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
            try t.log.expected.turn(.{7});
        }
        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(move(0), move(4)));
        try t.verify();
    }
    // Knocking out a deferred-Charge mon before release avoids the desync and switchIn clears it
    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                ~HIT, HIT, ~CRIT, MIN_DMG, NO_BRN, HIT, ~CRIT, MIN_DMG,
            } else .{
                ~CRIT, MIN_DMG, ~HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{
                .{ .species = .Snorlax, .moves = &.{ .RazorWind, .Splash } },
                .{
                    .species = .Slowbro,
                    .hp = 20,
                    .status = Status.init(.FRZ),
                    .moves = &.{.SolarBeam},
                },
            },
            &.{.{ .species = .Mew, .moves = &.{ .Splash, .Ember } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.RazorWind, ID{} });
        try t.log.expected.laststill(.{});
        try t.log.expected.prepare(.{ P1.ident(1), Move.RazorWind });
        try t.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t.update(move(1), move(1)));

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.RazorWind, P2.ident(1), Move.RazorWind });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P1.ident(1)});
        try t.log.expected.turn(.{3});
        try expectEqual(Result.Default, try t.update(forced, move(1)));

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{4});
        try expectEqual(Result.Default, try t.update(swtch(2), move(1)));

        try t.log.expected.move(.{ P2.ident(1), Move.Ember, P1.ident(2) });
        try t.log.expected.resisted(.{P1.ident(2)});
        t.expected.p1.get(2).hp -= 17;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
        try t.log.expected.curestatus(.{ P1.ident(2), t.expected.p1.get(2).status, .Message });
        t.expected.p1.get(2).status = 0;
        try t.log.expected.move(.{ P1.ident(2), Move.RazorWind, ID{} });
        try t.log.expected.laststill(.{});
        try t.log.expected.prepare(.{ P1.ident(2), Move.RazorWind });
        try t.log.expected.turn(.{5});
        try expectEqual(Result.Default, try t.update(forced, move(2)));
        if (desyncs) try expect(t.battle.actual.desync(.P1).charge);

        // Mew KOs Slowbro before release -> no desync; replacing clears desync.charge
        try t.log.expected.move(.{ P2.ident(1), Move.Ember, P1.ident(2) });
        try t.log.expected.resisted(.{P1.ident(2)});
        t.expected.p1.get(2).hp = 0;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
        try t.log.expected.faint(.{ P1.ident(2), true });
        try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try t.update(forced, move(2)));

        try t.log.expected.switched(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1) });
        try t.log.expected.turn(.{6});
        try expectEqual(Result.Default, try t.update(swtch(2), .{}));
        if (desyncs) try expect(!t.battle.actual.desync(.P1).charge);
        try t.verify();
    }
    // Mismatched ChargeEffect moves in different invulnerability groups (Fly vs Razor Wind)
    // desync immediately on the charge turn on cartridge; Pokémon Showdown executes stale Fly
    {
        var t = Test(if (showdown)
            .{ ~HIT, HIT, ~CRIT, MIN_DMG, NO_BRN }
        else
            .{ ~CRIT, MIN_DMG, ~HIT, ~CRIT, MIN_DMG, HIT }).init(
            &.{
                .{ .species = .Pidgeot, .moves = &.{.Fly} },
                .{
                    .species = .Slowbro,
                    .status = Status.init(.FRZ),
                    .moves = &.{.RazorWind},
                },
            },
            &.{.{ .species = .Mew, .moves = &.{ .Splash, .Ember } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.Fly, ID{} });
        try t.log.expected.laststill(.{});
        try t.log.expected.prepare(.{ P1.ident(1), Move.Fly });
        try t.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t.update(move(1), move(1)));

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.Fly, P2.ident(1), Move.Fly });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P1.ident(1)});
        try t.log.expected.turn(.{3});
        try expectEqual(Result.Default, try t.update(forced, move(1)));

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{4});
        try expectEqual(Result.Default, try t.update(swtch(2), move(1)));

        try t.log.expected.move(.{ P2.ident(1), Move.Ember, P1.ident(2) });
        try t.log.expected.resisted(.{P1.ident(2)});
        t.expected.p1.get(2).hp -= 17;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
        try t.log.expected.curestatus(.{ P1.ident(2), t.expected.p1.get(2).status, .Message });
        t.expected.p1.get(2).status = 0;
        if (!desyncs) {
            try t.log.expected.move(.{ P1.ident(2), Move.Fly, ID{} });
            try t.log.expected.laststill(.{});
            try t.log.expected.prepare(.{ P1.ident(2), Move.Fly });
            try t.log.expected.turn(.{5});
        }
        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(forced, move(2)));
        try t.verify();
    }
    // Glitch Move 0x00 vs Fissure: equal/faster speed vs non-Flying target stays in sync on miss,
    // desyncs on hit, and desyncs immediately if slower or target is Flying-type on cartridge;
    // Pokémon Showdown executes Glitch Move 0x00 in all cases via Desync Clause
    {
        // Equal speed, non-Flying target, miss -> stays in sync (wPlayerUsedMove = Fissure)
        var t = Test(if (showdown)
            .{ TIE_2, HIT, ~CRIT, MIN_DMG, NO_BRN, ~HIT }
        else
            .{ TIE_2, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, ~HIT }).init(
            &.{.{
                .species = .Mew,
                .status = Status.init(.FRZ),
                .moves = &.{ .Fissure, .Splash },
            }},
            &.{.{ .species = .Mew, .moves = &.{.Ember} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Ember, P1.ident(1) });
        t.expected.p1.get(1).hp -= 29;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.curestatus(.{ P1.ident(1), t.expected.p1.get(1).status, .Message });
        t.expected.p1.get(1).status = 0;
        try t.log.expected.move(.{ P1.ident(1), Move.Fissure, P2.ident(1) });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P1.ident(1)});
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(forced, move(1)));
        // (1/2) * (255/256) * (206/256) * (1/39) * (176/256)
        try t.expectProbability(96305, 13631488);
        try expectEqual(PP.init(7, 3), t.actual.p1.get(1).pp[0]);
        try expectEqual(Move.Fissure, t.actual.p1.last_used_move);
        try t.verify();
    }
    {
        // Equal speed, non-Flying target, hit -> desyncs on cartridge (102 BP vs OHKO)
        var t = Test(if (showdown)
            .{ TIE_2, HIT, ~CRIT, MIN_DMG, NO_BRN, HIT, ~CRIT, MIN_DMG }
        else
            .{ TIE_2, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT }).init(
            &.{.{
                .species = .Mew,
                .status = Status.init(.FRZ),
                .moves = &.{ .Fissure, .Splash },
            }},
            &.{.{ .species = .Mew, .moves = &.{.Ember} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Ember, P1.ident(1) });
        t.expected.p1.get(1).hp -= 29;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.curestatus(.{ P1.ident(1), t.expected.p1.get(1).status, .Message });
        t.expected.p1.get(1).status = 0;
        try t.log.expected.move(.{ P1.ident(1), Move.Fissure, P2.ident(1) });
        if (!desyncs) {
            t.expected.p2.get(1).hp -= 74;
            try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
            try t.log.expected.turn(.{2});
        }

        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(forced, move(1)));
        if (!desyncs) {
            // (1/2) * (255/256) * (206/256) * (1/39) * (80/256) * (206/256) * (1/39)
            try t.expectProbability(4508825, 68048388096);
        } else {
            // (1/2) * (255/256) * (206/256) * (1/39) * (80/256)
            try t.expectProbability(43775, 13631488);
        }
        try t.verify();
    }
    {
        // Slower user -> Fissure skips RandomizeDamage/MoveHitTest -> desyncs on cartridge
        var t = Test(if (showdown)
            .{ HIT, ~CRIT, MIN_DMG, NO_BRN, HIT, ~CRIT, MIN_DMG }
        else if (!desyncs)
            .{ ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT }
        else
            .{ ~CRIT, MIN_DMG, HIT }).init(
            &.{.{
                .species = .Snorlax,
                .status = Status.init(.FRZ),
                .moves = &.{ .Fissure, .Splash },
            }},
            &.{.{ .species = .Mew, .moves = &.{.Ember} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Ember, P1.ident(1) });
        t.expected.p1.get(1).hp -= 38;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.curestatus(.{ P1.ident(1), t.expected.p1.get(1).status, .Message });
        t.expected.p1.get(1).status = 0;
        if (!desyncs) {
            try t.log.expected.move(.{ P1.ident(1), Move.Fissure, P2.ident(1) });
            t.expected.p2.get(1).hp -= 57;
            try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
            try t.log.expected.turn(.{2});
        }
        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(forced, move(1)));
        try t.verify();
    }
    {
        // Flying target (equal speed) -> Ground immunity skips RandomizeDamage -> desyncs on cart
        var t = Test(if (showdown)
            .{ TIE_2, HIT, ~CRIT, MIN_DMG, NO_BRN, HIT, ~CRIT, MIN_DMG }
        else if (!desyncs)
            .{ TIE_2, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT }
        else
            .{ TIE_2, ~CRIT, MIN_DMG, HIT }).init(
            &.{.{
                .species = .Mew,
                .status = Status.init(.FRZ),
                .moves = &.{ .Fissure, .Splash },
            }},
            &.{.{ .species = .Charizard, .moves = &.{.Ember} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Ember, P1.ident(1) });
        t.expected.p1.get(1).hp -= 40;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.curestatus(.{ P1.ident(1), t.expected.p1.get(1).status, .Message });
        t.expected.p1.get(1).status = 0;
        if (!desyncs) {
            try t.log.expected.move(.{ P1.ident(1), Move.Fissure, P2.ident(1) });
            t.expected.p2.get(1).hp -= 81;
            try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
            try t.log.expected.turn(.{2});
        }
        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(forced, move(1)));
        try t.verify();
    }
}

test "Toxic counter glitches" {
    // https://pkmn.cc/bulba-glitch-1#Toxic_counter_glitches
    // https://glitchcity.wiki/Leech_Seed_and_Toxic_stacking
    const BRN = comptime ranged(77, 256) - 1;
    var t = Test(if (showdown)
        .{ HIT, NOP, HIT, HIT, ~CRIT, MIN_DMG, BRN }
    else
        .{ HIT, HIT, ~CRIT, MIN_DMG, HIT, BRN }).init(
        &.{.{ .species = .Venusaur, .moves = &.{ .Toxic, .LeechSeed, .Splash, .FireBlast } }},
        &.{.{ .species = .Clefable, .hp = 392, .moves = &.{ .Splash, .Rest } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Toxic, P2.ident(1) });
    try t.log.expected.status(.{
        P2.ident(1),
        if (showdown) Status.TOX else Status.init(.PSN),
        .None,
    });
    try t.log.expected.move(.{ P2.ident(1), Move.Rest, P2.ident(1) });
    try t.log.expected.status(.{ P2.ident(1), Status.slf(2), .From, Move.Rest });
    t.expected.p2.get(1).hp += 1;
    t.expected.p2.get(1).status = Status.slf(2);
    try t.log.expected.heal(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Silent });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(2)));
    try t.expectProbability(27, 32); // (216/256)
    try expectEqual(0, t.actual.p2.active.volatiles.toxic);

    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.cant(.{ P2.ident(1), .Sleep });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(3), forced));
    try t.expectProbability(1, 1);
    try expectEqual(0, t.actual.p2.active.volatiles.toxic);

    try t.log.expected.move(.{ P1.ident(1), Move.LeechSeed, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .LeechSeed });
    t.expected.p2.get(1).status = 0;
    try t.log.expected.curestatus(.{ P2.ident(1), Status.slf(1), .Message });
    t.expected.p2.get(1).hp -= 24;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .LeechSeed });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(2), forced));
    try t.expectProbability(229, 256);
    try expectEqual(1, t.actual.p2.active.volatiles.toxic);

    try t.log.expected.move(.{ P1.ident(1), Move.FireBlast, P2.ident(1) });
    t.expected.p2.get(1).hp -= 96;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    t.expected.p2.get(1).status = Status.init(.BRN);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
    try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Splash });
    t.expected.p2.get(1).hp -= 48;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Burn });
    t.expected.p2.get(1).hp -= 72;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .LeechSeed });
    try t.log.expected.turn(.{5});

    try expectEqual(Result.Default, try t.update(move(4), move(1)));
    try t.expectProbability(18711, 3407872); // (216/256) * (216/256) * (1/39) * (77/256)
    try expectEqual(3, t.actual.p2.active.volatiles.toxic);

    try t.verify();
}

test "Poison/Burn animation with 0 HP" {
    // https://pkmn.cc/bulba/List_of_graphical_quirks_(Generation_I)
    // https://glitchcity.wiki/wiki/Poison/Burn_animation_with_0_HP_glitch

    // Faint from Recoil
    {
        var t = Test(if (showdown)
            .{ HIT, HIT, HIT, ~CRIT, MAX_DMG }
        else
            .{ HIT, HIT, ~CRIT, MAX_DMG, HIT }).init(
            &.{
                .{ .species = .Ivysaur, .hp = 137, .moves = &.{ .Toxic, .LeechSeed } },
                .{ .species = .NidoranM, .moves = &.{.HornAttack} },
            },
            &.{
                .{ .species = .Wigglytuff, .hp = 60, .moves = &.{ .Splash, .DoubleEdge } },
                .{ .species = .NidoranM, .moves = &.{.DoubleKick} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Toxic, P2.ident(1) });
        t.expected.p2.get(1).status = if (showdown) Status.TOX else Status.init(.PSN);
        try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        t.expected.p2.get(1).hp -= 30;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Poison });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(27, 32); // (216/256)
        try expectEqual(1, t.actual.p2.active.volatiles.toxic);

        try t.log.expected.move(.{ P1.ident(1), Move.LeechSeed, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .LeechSeed });
        try t.log.expected.move(.{ P2.ident(1), Move.DoubleEdge, P1.ident(1) });
        t.expected.p1.get(1).hp -= 136;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        t.expected.p2.get(1).hp -= 30;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Recoil });
        if (!showdown) {
            try t.log.expected.damage(.{
                P2.ident(1),
                t.expected.p2.get(1),
                t.set(.P2, 1),
                .Poison,
            });
            try t.log.expected.damage(.{
                P2.ident(1),
                t.expected.p2.get(1),
                t.set(.P2, 1),
                .LeechSeed,
            });
        }
        t.expected.p1.get(1).hp += 90;
        try t.log.expected.heal(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Silent });
        try t.log.expected.faint(.{ P2.ident(1), true });

        try expectEqual(Result{ .p1 = .Pass, .p2 = .Switch }, try t.update(move(2), move(2)));
        try t.expectProbability(175185, 8388608); // (229/256) * (255/256) * (234/256) * (1/39)
        try t.verify();
    }
    // Faint from Crash
    {
        var t = Test(if (showdown)
            .{ HIT, HIT, ~HIT }
        else
            .{ HIT, HIT, ~CRIT, MAX_DMG, ~HIT }).init(
            &.{
                .{ .species = .Ivysaur, .hp = 1, .moves = &.{ .Toxic, .LeechSeed } },
                .{ .species = .NidoranM, .moves = &.{.HornAttack} },
            },
            &.{
                .{ .species = .Wigglytuff, .hp = 31, .moves = &.{ .Splash, .JumpKick } },
                .{ .species = .NidoranM, .moves = &.{.DoubleKick} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Toxic, P2.ident(1) });
        t.expected.p2.get(1).status = if (showdown) Status.TOX else Status.init(.PSN);
        try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        t.expected.p2.get(1).hp -= 30;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Poison });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(27, 32); // (216/256)
        try expectEqual(1, t.actual.p2.active.volatiles.toxic);

        try t.log.expected.move(.{ P1.ident(1), Move.LeechSeed, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .LeechSeed });
        try t.log.expected.move(.{ P2.ident(1), Move.JumpKick, P1.ident(1) });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
        t.expected.p2.get(1).hp -= 1;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        if (!showdown) {
            try t.log.expected.damage(.{
                P2.ident(1),
                t.expected.p2.get(1),
                t.set(.P2, 1),
                .Poison,
            });
            try t.log.expected.damage(.{
                P2.ident(1),
                t.expected.p2.get(1),
                t.set(.P2, 1),
                .LeechSeed,
            });
        }
        t.expected.p1.get(1).hp += 90;
        try t.log.expected.heal(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Silent });
        try t.log.expected.faint(.{ P2.ident(1), true });

        try expectEqual(Result{ .p1 = .Pass, .p2 = .Switch }, try t.update(move(2), move(2)));
        try t.expectProbability(1603, 32768); // (229/256) * (14/256)
        try t.verify();
    }
    // Faint from Toxic (heals on Pokémon Showdown)
    {
        var t = Test(if (showdown) .{ HIT, HIT } else .{ HIT, HIT }).init(
            &.{
                .{ .species = .Ivysaur, .hp = 1, .moves = &.{ .Toxic, .LeechSeed } },
                .{ .species = .NidoranM, .moves = &.{.HornAttack} },
            },
            &.{
                .{ .species = .Wigglytuff, .hp = 60, .moves = &.{ .Splash, .DoubleEdge } },
                .{ .species = .NidoranM, .moves = &.{.DoubleKick} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Toxic, P2.ident(1) });
        t.expected.p2.get(1).status = if (showdown) Status.TOX else Status.init(.PSN);
        try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        t.expected.p2.get(1).hp -= 30;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Poison });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(27, 32); // (216/256)
        try expectEqual(1, t.actual.p2.active.volatiles.toxic);

        try t.log.expected.move(.{ P1.ident(1), Move.LeechSeed, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .LeechSeed });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        t.expected.p2.get(1).hp -= 30;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Poison });
        if (!showdown) {
            try t.log.expected.damage(.{
                P2.ident(1),
                t.expected.p2.get(1),
                t.set(.P2, 1),
                .LeechSeed,
            });
        }
        t.expected.p1.get(1).hp += 90;
        try t.log.expected.heal(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Silent });
        try t.log.expected.faint(.{ P2.ident(1), true });

        try expectEqual(Result{ .p1 = .Pass, .p2 = .Switch }, try t.update(move(2), move(1)));
        try t.expectProbability(229, 256);
        try t.verify();
    }
    // Faint from confusion self-hit (heals on Pokémon Showdown)
    {
        const CFZ_5 = MAX;
        const CFZ_CANT = if (showdown) comptime ranged(128, 256) else MAX;
        var t = Test(.{ HIT, CFZ_5, CFZ_CANT, HIT, CFZ_CANT }).init(
            &.{
                .{ .species = .Ivysaur, .hp = 1, .moves = &.{ .ConfuseRay, .LeechSeed } },
                .{ .species = .NidoranM, .moves = &.{.HornAttack} },
            },
            &.{
                .{ .species = .Wigglytuff, .hp = 50, .moves = &.{ .Splash, .DoubleEdge } },
                .{ .species = .NidoranM, .moves = &.{.DoubleKick} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.ConfuseRay, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Confusion });
        try t.log.expected.activate(.{ P2.ident(1), .Confusion });
        t.expected.p2.get(1).hp -= 44;
        try t.log.expected.damage(.{
            P2.ident(1),
            t.expected.p2.get(1),
            t.set(.P2, 1),
            .Confusion,
        });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(255, 512); // (255/256) * (1/2)

        try t.log.expected.move(.{ P1.ident(1), Move.LeechSeed, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .LeechSeed });
        try t.log.expected.activate(.{ P2.ident(1), .Confusion });
        t.expected.p2.get(1).hp -= 6;
        try t.log.expected.damage(.{
            P2.ident(1),
            t.expected.p2.get(1),
            t.set(.P2, 1),
            .Confusion,
        });
        if (!showdown) {
            try t.log.expected.damage(.{
                P2.ident(1),
                t.expected.p2.get(1),
                t.set(.P2, 1),
                .LeechSeed,
            });
        }
        t.expected.p1.get(1).hp += 30;
        try t.log.expected.heal(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Silent });
        try t.log.expected.faint(.{ P2.ident(1), true });

        try expectEqual(Result{ .p1 = .Pass, .p2 = .Switch }, try t.update(move(2), move(1)));
        try t.expectProbability(687, 2048); // (229/256) * (3/4) * (1/2)
        try t.verify();
    }
}

test "Defrost move forcing" {
    // https://pkmn.cc/bulba-glitch-1#Defrost_move_forcing
    const FRZ = comptime ranged(26, 256) - 1;
    const NO_BRN = FRZ + 1;

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, FRZ,
            HIT, ~CRIT, MIN_DMG, NO_BRN, HIT, ~CRIT, MIN_DMG,
        } else if (!desyncs) .{
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, FRZ,
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
        } else .{
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, FRZ, ~CRIT, MIN_DMG, HIT,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Hypno, .level = 50, .moves = &.{ .Splash, .IcePunch, .FirePunch } }},
        &.{
            .{ .species = .Bulbasaur, .level = 6, .moves = &.{.VineWhip} },
            .{ .species = .Poliwrath, .level = 40, .moves = &.{ .Surf, .WaterGun } },
        },
    );
    defer t.deinit();

    // Set up P2's last_selected_move to be Vine Whip
    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.move(.{ P2.ident(1), Move.VineWhip, P1.ident(1) });
    t.expected.p1.get(1).hp -= 2;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(765, 32768); // (255/256) * (234/256) * (1/39)

    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    try t.log.expected.move(.{ P1.ident(1), Move.IcePunch, P2.ident(2) });
    try t.log.expected.resisted(.{P2.ident(2)});
    t.expected.p2.get(2).hp -= 23;
    try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
    t.expected.p2.get(2).status = Status.init(.FRZ);
    try t.log.expected.status(.{ P2.ident(2), t.expected.p2.get(2).status, .None });
    try t.log.expected.turn(.{3});

    // Switching clears last_used_move but not last_selected_move
    try expectEqual(Result.Default, try t.update(move(2), swtch(2)));
    try t.expectProbability(18955, 8388608); // (255/256) * (223/256) * (1/39) * (26/256)
    try expectEqual(t.expected.p2.get(2).status, t.actual.p2.get(1).status);

    var n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, &[_]Choice{ swtch(2), forced }, choices[0..n]);
    try t.log.expected.move(.{ P1.ident(1), Move.FirePunch, P2.ident(2) });
    try t.log.expected.resisted(.{P2.ident(2)});
    t.expected.p2.get(2).hp -= 23;
    try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
    try t.log.expected.curestatus(.{ P2.ident(2), t.expected.p2.get(2).status, .Message });
    t.expected.p2.get(2).status = 0;
    if (!desyncs) {
        try t.log.expected.move(.{ P2.ident(2), Move.VineWhip, P1.ident(1) });
        t.expected.p1.get(1).hp -= 7;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{4});
    }

    // After defrosting, Poliwrath will appear to use Surf to P1 and Vine Whip to P2
    const result = if (!desyncs) Result.Default else Result.Error;
    try expectEqual(result, try t.update(move(3), forced));
    // (255/256) * (223/256) * (1/39) * (255/256) * (221/256) * (1/39) vs.
    // (255/256) * (223/256) * (1/39)
    try if (!desyncs)
        t.expectProbability(27389975, 55834574848)
    else
        t.expectProbability(18955, 851968);
    if (!desyncs) {
        try expectEqual(PP.init(23, 3), t.actual.p2.get(1).pp[0]);
        n = t.battle.actual.choices(.P2, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1), move(2) }, choices[0..n]);
    }

    try t.verify();
}

test "Division by 0" {
    // https://pkmn.cc/bulba-glitch-1#Division_by_0
    // https://www.youtube.com/watch?v=V6iUlyS8GMU
    // https://www.youtube.com/watch?v=fVtO_DKxIsI

    // Attack/Special > 255 vs. Defense/Special stat < 4.
    if (pkmn.options.miss) {
        var t = Test(if (showdown)
            .{ HIT, HIT, ~HIT, ~HIT, HIT, ~CRIT, MIN_DMG }
        else if (!desyncs)
            .{ HIT, HIT, ~HIT, ~HIT, ~CRIT, MIN_DMG, HIT }
        else
            .{ HIT, HIT, ~HIT, ~HIT, ~CRIT }).init(
            &.{
                .{ .species = .Cloyster, .level = 65, .moves = &.{.Screech} },
                .{ .species = .Parasect, .moves = &.{ .SwordsDance, .LeechLife } },
            },
            &.{.{ .species = .Rattata, .level = 2, .stats = .{}, .moves = &.{.TailWhip} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Screech, P2.ident(1) });
        try t.log.expected.boost(.{ P2.ident(1), .Defense, -2 });
        try t.log.expected.move(.{ P2.ident(1), Move.TailWhip, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Defense, -1 });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(6885, 8192); // (216/256) * (255/256)

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.move(.{ P2.ident(1), Move.TailWhip, P1.ident(2) });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(swtch(2), move(1)));
        try t.expectProbability(1, 256);

        try t.log.expected.move(.{ P1.ident(2), Move.SwordsDance, P1.ident(2) });
        try t.log.expected.boost(.{ P1.ident(2), .Attack, 2 });
        try t.log.expected.move(.{ P2.ident(1), Move.TailWhip, P1.ident(2) });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 256);

        try expectEqual(576, t.actual.p1.active.stats.atk);
        try expectEqual(3, t.actual.p2.active.stats.def);

        try t.log.expected.move(.{ P1.ident(2), Move.LeechLife, P2.ident(1) });
        if (!desyncs) {
            t.expected.p2.get(1).hp = 0;
            try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
            try t.log.expected.faint(.{ P2.ident(1), false });
            try t.log.expected.win(.{.P1});
        }

        const result = if (!desyncs) Result.Win else Result.Error;
        try expectEqual(result, try t.update(move(2), move(1)));
        // (255/256) * (241/256) * (1/39)
        try if (!desyncs) t.expectProbability(20485, 851968) else t.expectProbability(241, 256);
        try t.verify();
    }
    // Defense/Special stat is 512 or 513 + Reflect/Light Screen.
    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, ~CRIT, MAX_DMG, HIT, ~CRIT, MAX_DMG, HIT, HIT, ~CRIT, MAX_DMG,
            } else if (!desyncs) .{
                ~CRIT, MAX_DMG, HIT, ~CRIT, MAX_DMG, HIT,
                HIT, ~CRIT, MAX_DMG, HIT,
            } else .{
                ~CRIT, MAX_DMG, HIT, ~CRIT, MAX_DMG, HIT,
                HIT, ~CRIT,
            }
        // zig fmt: on
        ).init(
            &.{.{
                .species = .Cloyster,
                .level = 64,
                .stats = .{ .def = 12 * 12 },
                .moves = &.{ .Withdraw, .Reflect },
            }},
            &.{.{
                .species = .Pidgey,
                .level = 5,
                .stats = .{},
                .moves = &.{ .Gust, .SandAttack },
            }},
        );
        defer t.deinit();

        try expectEqual(256, t.battle.actual.team(.P1).get(t.actual.p1, 1).stats.def);

        try t.log.expected.move(.{ P1.ident(1), Move.Withdraw, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Defense, 1 });
        try t.log.expected.move(.{ P2.ident(1), Move.Gust, P1.ident(1) });
        t.expected.p1.get(1).hp -= 3;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(4845, 212992); // (255/256) * (228/256) * (1/39)

        try t.log.expected.move(.{ P1.ident(1), Move.Withdraw, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Defense, 1 });
        try t.log.expected.move(.{ P2.ident(1), Move.Gust, P1.ident(1) });
        t.expected.p1.get(1).hp -= 3;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(4845, 212992); // (255/256) * (228/256) * (1/39)
        try expectEqual(512, t.actual.p1.active.stats.def);

        try t.log.expected.move(.{ P1.ident(1), Move.Reflect, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Reflect });
        try t.log.expected.move(.{ P2.ident(1), Move.SandAttack, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Accuracy, -1 });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(move(2), move(2)));
        try t.expectProbability(255, 256);

        try t.log.expected.move(.{ P1.ident(1), Move.Reflect, P1.ident(1) });
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Gust, P1.ident(1) });
        if (!desyncs) {
            t.expected.p1.get(1).hp -= 12;
            try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
            try t.log.expected.turn(.{5});
        }

        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(move(2), move(1)));
        //  (255/256) * (228/256) * (1/39)
        try if (!desyncs) t.expectProbability(4845, 212992) else t.expectProbability(57, 64);
        try t.verify();
    }
    // Defense/Special stat >= 514 + Reflect/Light Screen.
    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, ~CRIT, MAX_DMG, HIT, ~CRIT, MAX_DMG, HIT,  HIT, ~CRIT, MAX_DMG,
            } else .{
                ~CRIT, MAX_DMG, HIT, ~CRIT, MAX_DMG, HIT,
                HIT, ~CRIT, MAX_DMG, HIT,
            }
        // zig fmt: on
        ).init(
            &.{.{
                .species = .Cloyster,
                .level = 64,
                .stats = .{ .def = 20 * 20 },
                .moves = &.{ .Withdraw, .Reflect },
            }},
            &.{.{
                .species = .Pidgey,
                .level = 5,
                .stats = .{},
                .moves = &.{ .Gust, .SandAttack },
            }},
        );
        defer t.deinit();

        try expectEqual(257, t.battle.actual.team(.P1).get(t.actual.p1, 1).stats.def);

        try t.log.expected.move(.{ P1.ident(1), Move.Withdraw, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Defense, 1 });
        try t.log.expected.move(.{ P2.ident(1), Move.Gust, P1.ident(1) });
        t.expected.p1.get(1).hp -= 3;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(4845, 212992); // (255/256) * (228/256) * (1/39)

        try t.log.expected.move(.{ P1.ident(1), Move.Withdraw, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Defense, 1 });
        try t.log.expected.move(.{ P2.ident(1), Move.Gust, P1.ident(1) });
        t.expected.p1.get(1).hp -= 3;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(4845, 212992); // (255/256) * (228/256) * (1/39)
        try expectEqual(514, t.actual.p1.active.stats.def);

        try t.log.expected.move(.{ P1.ident(1), Move.Reflect, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Reflect });
        try t.log.expected.move(.{ P2.ident(1), Move.SandAttack, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Accuracy, -1 });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(move(2), move(2)));
        try t.expectProbability(255, 256);

        try t.log.expected.move(.{ P1.ident(1), Move.Reflect, P1.ident(1) });
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.move(.{ P2.ident(1), Move.Gust, P1.ident(1) });
        t.expected.p1.get(1).hp -= 12;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{5});

        try expectEqual(Result.Default, try t.update(move(2), move(1)));
        try t.expectProbability(4845, 212992); // (255/256) * (228/256) * (1/39)
        try t.verify();
    }
    // Swift crit when non-crit would divide by zero must still commit damage roll
    {
        var t = Test(.{ CRIT, MAX_DMG }).init(
            &.{.{
                .species = .Cloyster,
                .level = 64,
                .stats = .{ .def = 12 * 12 },
                .moves = &.{ .Barrier, .Reflect },
            }},
            &.{.{
                .species = .Pidgey,
                .level = 5,
                .stats = .{},
                .moves = &.{ .Swift, .Splash },
            }},
        );
        defer t.deinit();

        try expectEqual(256, t.battle.actual.team(.P1).get(t.actual.p1, 1).stats.def);

        try t.log.expected.move(.{ P1.ident(1), Move.Barrier, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Defense, 2 });
        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(2)));
        try t.expectProbability(1, 1);
        try expectEqual(512, t.actual.p1.active.stats.def);

        try t.log.expected.move(.{ P1.ident(1), Move.Reflect, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Reflect });
        try t.log.expected.move(.{ P2.ident(1), Move.Swift, P1.ident(1) });
        try t.log.expected.crit(.{P1.ident(1)});
        t.expected.p1.get(1).hp -= 3;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(2), move(1)));
        try t.expectProbability(7, 2496); // (28/256) * (1/39)
        try t.verify();
    }
}

test "Hyper Beam + Freeze permanent helplessness" {
    // https://pkmn.cc/bulba-glitch-1#Hyper_Beam_.2B_Freeze_permanent_helplessness
    // https://glitchcity.wiki/Haze_glitch
    // https://www.youtube.com/watch?v=gXQlct-DvVg
    const FRZ = comptime ranged(26, 256) - 1;
    const NO_BRN = FRZ + 1;

    {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, FRZ,
                HIT, ~CRIT, MIN_DMG, NO_BRN,
                HIT, ~CRIT, MIN_DMG, NO_BRN,
            } else .{
                ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, FRZ,
            }
        // zig fmt: on
        ).init(
            &.{
                .{ .species = .Chansey, .moves = &.{ .HyperBeam, .SoftBoiled } },
                .{ .species = .Blastoise, .moves = &.{.HydroPump} },
            },
            &.{
                .{ .species = .Lapras, .level = 56, .moves = &.{ .Blizzard, .Haze } },
                .{ .species = .Charizard, .moves = &.{.Flamethrower} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.HyperBeam, P2.ident(1) });
        t.expected.p2.get(1).hp -= 120;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.mustrecharge(.{P1.ident(1)});
        try t.log.expected.move(.{ P2.ident(1), Move.Blizzard, P1.ident(1) });
        t.expected.p1.get(1).hp -= 39;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        t.expected.p1.get(1).status = Status.init(.FRZ);
        try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
        if (!desyncs) try t.log.expected.turn(.{2});

        // Freezing a recharging target desyncs on cartridge (.freeze1 clears Recharging, .freeze2
        // does not); Pokémon Showdown leaves Recharging set
        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(move(1), move(1)));
        // (229/256) ** 2 (231/256) * (226/256) * (1/39) ** 2 * (26/256)
        try t.expectProbability(456289141, 10720238370816);
        try expectEqual(t.expected.p1.get(1).status, t.actual.p1.get(1).status);

        if (showdown) {
            var n = t.battle.actual.choices(.P1, .Move, &choices);
            try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);

            try t.log.expected.cant(.{ P1.ident(1), .Freeze });
            try t.log.expected.move(.{ P2.ident(1), Move.Haze, P2.ident(1) });
            try t.log.expected.activate(.{ P2.ident(1), .Haze });
            try t.log.expected.clearallboost(.{});
            try t.log.expected.curestatus(.{
                P1.ident(1), t.expected.p1.get(1).status, .Silent,
            });
            t.expected.p1.get(1).status = 0;
            try t.log.expected.turn(.{3});

            // After thawing Chansey should still be stuck recharging
            try expectEqual(Result.Default, try t.update(forced, move(2)));
            try t.expectProbability(1, 1);
            try expectEqual(t.expected.p1.get(1).status, t.actual.p1.get(1).status);

            n = t.battle.actual.choices(.P1, .Move, &choices);
            try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);

            try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
            try t.log.expected.turn(.{4});

            try expectEqual(Result.Default, try t.update(forced, swtch(2)));
            try t.expectProbability(1, 1);

            n = t.battle.actual.choices(.P1, .Move, &choices);
            try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);

            try t.log.expected.move(.{ P2.ident(2), Move.Flamethrower, P1.ident(1) });
            t.expected.p1.get(1).hp -= 90;
            try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
            try t.log.expected.turn(.{5});

            // Using a Fire-type move after should do nothing to fix the problem
            try expectEqual(Result.Default, try t.update(forced, move(1)));
            // (255/256) * (206/256) * (230/256) * (1/39)
            try t.expectProbability(1006825, 54525952);

            n = t.battle.actual.choices(.P1, .Move, &choices);
            try expectEqualSlices(Choice, &[_]Choice{forced}, choices[0..n]);

            try t.log.expected.move(.{ P2.ident(2), Move.Flamethrower, P1.ident(1) });
            t.expected.p1.get(1).hp -= 90;
            try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
            try t.log.expected.turn(.{6});

            try expectEqual(Result.Default, try t.update(forced, move(1)));
            // (255/256) * (206/256) * (230/256) * (1/39)
            try t.expectProbability(1006825, 54525952);
        } else if (!desyncs) {
            try expect(!t.actual.p1.active.volatiles.Recharging);
            const n = t.battle.actual.choices(.P1, .Move, &choices);
            try expectEqualSlices(Choice, &[_]Choice{ swtch(2), forced }, choices[0..n]);
        }

        try t.verify();
    }
    // Freezing a recharging target that then faints to Leech Seed later on the same turn clears
    // BattleStatus2 on both devices before the asymmetric NEEDS_TO_RECHARGE bit can desync
    {
        var t = Test(if (showdown)
            .{ HIT, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, FRZ }
        else
            .{ HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, FRZ }).init(
            &.{.{ .species = .Exeggutor, .moves = &.{ .LeechSeed, .IceBeam } }},
            &.{
                .{ .species = .Krabby, .hp = 109, .moves = &.{.HyperBeam} },
                .{ .species = .Chansey, .moves = &.{.Splash} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.LeechSeed, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .LeechSeed });
        try t.log.expected.move(.{ P2.ident(1), Move.HyperBeam, P1.ident(1) });
        t.expected.p1.get(1).hp -= 124;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.mustrecharge(.{P2.ident(1)});
        t.expected.p2.get(1).hp -= 16;
        try t.log.expected.damage(.{
            P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .LeechSeed,
        });
        t.expected.p1.get(1).hp += 16;
        try t.log.expected.heal(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Silent });
        try t.log.expected.turn(.{2});
        try expectEqual(Result.Default, try t.update(move(1), move(1)));

        try t.log.expected.move(.{ P1.ident(1), Move.IceBeam, P2.ident(1) });
        try t.log.expected.resisted(.{P2.ident(1)});
        t.expected.p2.get(1).hp -= 79;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        t.expected.p2.get(1).status = Status.init(.FRZ);
        try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
        try t.log.expected.cant(.{ P2.ident(1), .Freeze });
        t.expected.p2.get(1).hp = 0;
        try t.log.expected.damage(.{
            P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .LeechSeed,
        });
        t.expected.p1.get(1).hp += 16;
        try t.log.expected.heal(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Silent });
        try t.log.expected.faint(.{ P2.ident(1), true });
        try expectEqual(Result{ .p1 = .Pass, .p2 = .Switch }, try t.update(move(2), forced));
        try t.verify();
    }
    // Freezing a recharging target then fainting the attacker's last Pokémon to residual damage
    // ends the battle cleanly before the asymmetric NEEDS_TO_RECHARGE bit can be observed
    {
        var t = Test(if (showdown)
            .{ HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, FRZ }
        else
            .{ ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, FRZ }).init(
            &.{.{
                .species = .Lapras,
                .hp = 200,
                .status = Status.init(.PSN),
                .moves = &.{.Blizzard},
            }},
            &.{.{ .species = .Tauros, .moves = &.{.HyperBeam} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.HyperBeam, P1.ident(1) });
        t.expected.p1.get(1).hp -= 187;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.mustrecharge(.{P2.ident(1)});
        try t.log.expected.move(.{ P1.ident(1), Move.Blizzard, P2.ident(1) });
        t.expected.p2.get(1).hp -= 159;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        t.expected.p2.get(1).status = Status.init(.FRZ);
        try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
        t.expected.p1.get(1).hp = 0;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Poison });
        try t.log.expected.faint(.{ P1.ident(1), false });
        try t.log.expected.win(.{.P2});

        try expectEqual(Result.Lose, try t.update(move(1), move(1)));
        try t.verify();
    }
}

test "Hyper Beam + Sleep move glitch" {
    // https://pkmn.cc/bulba-glitch-1#Hyper_Beam_.2B_Sleep_move_glitch
    // https://glitchcity.wiki/Hyper_Beam_sleep_move_glitch
    const SLP_2 = if (showdown) comptime ranged(2, 8 - 1) else 2;
    const PROC = MIN;

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, HIT, ~CRIT, MIN_DMG, SLP_2, HIT, ~CRIT, MIN_DMG, PROC, ~HIT,
        } else .{
            HIT, ~CRIT, MIN_DMG, HIT,
            SLP_2,
            ~CRIT, MIN_DMG, HIT, PROC, ~CRIT, MIN_DMG, ~HIT,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Hypno, .moves = &.{ .Toxic, .Hypnosis, .Splash, .FirePunch } }},
        &.{.{ .species = .Snorlax, .moves = &.{.HyperBeam} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Toxic, P2.ident(1) });
    t.expected.p2.get(1).status = if (showdown) Status.TOX else Status.init(.PSN);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
    try t.log.expected.move(.{ P2.ident(1), Move.HyperBeam, P1.ident(1) });
    t.expected.p1.get(1).hp -= 217;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.mustrecharge(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 32;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Poison });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(496701, 27262976); // (216/256) * (229/256) * (241/256) * (1/39)
    try expectEqual(t.expected.p2.get(1).status, t.actual.p2.get(1).status);
    try expect(t.actual.p2.active.volatiles.Toxic);
    try expectEqual(1, t.actual.p2.active.volatiles.toxic);

    try t.log.expected.move(.{ P1.ident(1), Move.Hypnosis, P2.ident(1) });
    t.expected.p2.get(1).status = Status.slp(2);
    const from: protocol.Status = .From;
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, from, Move.Hypnosis });
    t.expected.p2.get(1).status -= 1;
    try t.log.expected.cant(.{ P2.ident(1), .Sleep });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(2), forced));
    try t.expectProbability(6, 7);
    try expectEqual(t.expected.p2.get(1).status, t.actual.p2.get(1).status);
    try expectEqual(1, t.actual.p2.active.volatiles.toxic);

    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.curestatus(.{ P2.ident(1), t.expected.p2.get(1).status, .Message });
    t.expected.p2.get(1).status = 0;
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(3), forced));
    try t.expectProbability(1, 6);
    try expectEqual(t.expected.p2.get(1).status, t.actual.p2.get(1).status);

    try t.log.expected.move(.{ P1.ident(1), Move.FirePunch, P2.ident(1) });
    t.expected.p2.get(1).hp -= 78;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    t.expected.p2.get(1).status = Status.init(.BRN);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
    try t.log.expected.move(.{ P2.ident(1), Move.HyperBeam, P1.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 64;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Burn });
    try t.log.expected.turn(.{5});

    // The Toxic counter should be preserved
    try expectEqual(Result.Default, try t.update(move(4), move(1)));
    // (255/256) * (26/256) * (223/256) * (1/39) * (27/256)
    try t.expectProbability(511785, 2147483648);
    try expectEqual(t.expected.p2.get(1).status, t.actual.p2.get(1).status);
    try expect(t.actual.p2.active.volatiles.Toxic);
    try expectEqual(2, t.actual.p2.active.volatiles.toxic);

    try t.verify();
}

test "Hyper Beam automatic selection glitch" {
    // https://glitchcity.wiki/Hyper_Beam_automatic_selection_glitch
    const MIN_WRAP = MIN;

    // Regular
    {
        // zig fmt: off
        var t = Test((if (showdown)
            .{ ~HIT, HIT, ~CRIT, MIN_DMG, ~HIT, HIT, ~CRIT, MIN_DMG }
        else
            .{ MIN_WRAP, ~CRIT, MIN_DMG, ~HIT, ~CRIT, MIN_DMG, HIT,
                MIN_WRAP, ~CRIT, MIN_DMG, ~HIT, ~CRIT, MIN_DMG, HIT })).init(
        // zig fmt: on
            &.{.{ .species = .Chansey, .moves = &.{ .SoftBoiled, .HyperBeam } }},
            &.{.{ .species = .Tentacool, .moves = &.{.Wrap} }},
        );
        defer t.deinit();

        t.actual.p1.get(1).pp[1] = 1;

        try t.log.expected.move(.{ P2.ident(1), Move.Wrap, P1.ident(1) });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
        try t.log.expected.move(.{ P1.ident(1), Move.HyperBeam, P2.ident(1) });
        t.expected.p2.get(1).hp -= 105;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.mustrecharge(.{P1.ident(1)});
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(2), move(1)));
        try t.expectProbability(88165, 27262976); // (40/256) * (229/256) * (231/256) * (1/39)
        try expectEqual(0, t.actual.p1.get(1).pp[1]);

        try t.log.expected.move(.{ P2.ident(1), Move.Wrap, P1.ident(1) });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
        try t.log.expected.move(.{ P1.ident(1), Move.HyperBeam, P2.ident(1) });
        t.expected.p2.get(1).hp -= 105;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.mustrecharge(.{P1.ident(1)});
        try t.log.expected.turn(.{3});

        // Missing should cause Hyper Beam to be automatically selected and underflow
        try expectEqual(Result.Default, try t.update(forced, move(1)));
        try t.expectProbability(88165, 27262976); // (40/256) * (229/256) * (231/256) * (1/39)
        try expectEqual(PP.init(63, 3), t.actual.p1.get(1).pp[1]);

        try t.verify();
    }
    // via Metronome (desyncs in cartridge link battles because LinkBattleExchangeData sends
    // wPlayerMoveListIndex pointing to Metronome while wPlayerSelectedMove is Hyper Beam)
    {
        const hyper_beam = comptime metronome(.HyperBeam);
        // zig fmt: off
        var t = Test((if (showdown)
            .{ ~HIT, hyper_beam, HIT, ~CRIT, MIN_DMG, ~HIT, HIT, ~CRIT, MIN_DMG }
        else if (!desyncs)
            .{ MIN_WRAP, ~CRIT, MIN_DMG, ~HIT, hyper_beam, ~CRIT, MIN_DMG, HIT,
                MIN_WRAP, ~CRIT, MIN_DMG, ~HIT, ~CRIT, MIN_DMG, HIT }
        else
            .{ MIN_WRAP, ~CRIT, MIN_DMG, ~HIT, hyper_beam, ~CRIT, MIN_DMG, HIT,
                MIN_WRAP, ~CRIT, MIN_DMG, ~HIT })).init(
        // zig fmt: on
            &.{.{ .species = .Chansey, .moves = &.{ .SoftBoiled, .Metronome } }},
            &.{.{ .species = .Tentacool, .moves = &.{.Wrap} }},
        );
        defer t.deinit();

        t.actual.p1.get(1).pp[1] = 1;

        try t.log.expected.move(.{ P2.ident(1), Move.Wrap, P1.ident(1) });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
        try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.HyperBeam, P2.ident(1), Move.Metronome });
        t.expected.p2.get(1).hp -= 105;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.mustrecharge(.{P1.ident(1)});
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(2), move(1)));
        // (1/163) * (40/256) * (231/256) * (229/256) * (1/39)
        try t.expectProbability(88165, 4443865088);
        try expectEqual(0, t.actual.p1.get(1).pp[1]);

        try t.log.expected.move(.{ P2.ident(1), Move.Wrap, P1.ident(1) });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
        if (!desyncs) {
            try t.log.expected.move(.{ P1.ident(1), Move.HyperBeam, P2.ident(1) });
            t.expected.p2.get(1).hp -= 105;
            try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
            try t.log.expected.mustrecharge(.{P1.ident(1)});
            try t.log.expected.turn(.{3});
        }

        // Missing clears Recharging: Showdown auto-selects Hyper Beam; cartridge desyncs
        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(forced, move(1)));
        if (!desyncs) {
            try t.expectProbability(88165, 27262976); // (40/256) * (229/256) * (231/256) * (1/39)
            try expectEqual(PP.init(63, 3), t.actual.p1.get(1).pp[1]);
        } else {
            try t.expectProbability(5, 32); // (40/256)
        }

        try t.verify();
    }
}

test "Invulnerability glitch" {
    // https://pkmn.cc/bulba-glitch-1#Invulnerability_glitch
    // https://glitchcity.wiki/Invulnerability_glitch
    const PAR_CAN = MAX;
    const PAR_CANT = MIN;

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT,
            PAR_CAN,
            PAR_CANT,
            PAR_CAN, ~CRIT, MIN_DMG,
            PAR_CAN,
            PAR_CAN, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, NOP,
        } else .{
            HIT,
            PAR_CAN, ~CRIT, MIN_DMG,
            PAR_CANT, ~CRIT, MIN_DMG,
            PAR_CAN, ~CRIT, MIN_DMG,
            PAR_CAN, ~CRIT, MIN_DMG,
            PAR_CAN, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Fearow, .moves = &.{ .Agility, .Fly } }},
        &.{.{
            .species = .Pikachu,
            .level = 50,
            .moves = &.{ .ThunderWave, .ThunderShock, .Swift },
        }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Agility, P1.ident(1) });
    try t.log.expected.boost(.{ P1.ident(1), .Speed, 2 });
    try t.log.expected.move(.{ P2.ident(1), Move.ThunderWave, P1.ident(1) });
    t.expected.p1.get(1).status = Status.init(.PAR);
    try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(255, 256);
    try expectEqual(t.expected.p1.get(1).status, t.actual.p1.get(1).status);

    try t.log.expected.move(.{ P1.ident(1), Move.Fly, ID{} });
    try t.log.expected.laststill(.{});
    try t.log.expected.prepare(.{ P1.ident(1), Move.Fly });
    try t.log.expected.move(.{ P2.ident(1), Move.ThunderShock, P1.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P2.ident(1)});
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    try t.expectProbability(193, 256);

    try t.log.expected.cant(.{ P1.ident(1), .Paralysis });
    try t.log.expected.move(.{ P2.ident(1), Move.ThunderShock, P1.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P2.ident(1)});
    try t.log.expected.turn(.{4});

    // After Fly is interrupted by Paralysis, Invulnerability should be preserved
    try expectEqual(Result.Default, try t.update(forced, move(2)));
    try t.expectProbability(63, 256);

    try t.log.expected.move(.{ P1.ident(1), Move.Agility, P1.ident(1) });
    try t.log.expected.boost(.{ P1.ident(1), .Speed, 2 });
    try t.log.expected.move(.{ P2.ident(1), Move.Swift, P1.ident(1) });
    t.expected.p1.get(1).hp -= 11;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{5});

    // Swift should still be able to hit
    try expectEqual(Result.Default, try t.update(move(1), move(3)));
    try t.expectProbability(40723, 2555904); // (193/256) * (211/256) * (1/39)

    try t.log.expected.move(.{ P1.ident(1), Move.Fly, ID{} });
    try t.log.expected.laststill(.{});
    try t.log.expected.prepare(.{ P1.ident(1), Move.Fly });
    try t.log.expected.move(.{ P2.ident(1), Move.ThunderShock, P1.ident(1) });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P2.ident(1)});
    try t.log.expected.turn(.{6});

    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    try t.expectProbability(193, 256);

    try t.log.expected.move(.{ P1.ident(1), Move.Fly, P2.ident(1), Move.Fly });
    try t.log.expected.resisted(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 130;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.ThunderShock, P1.ident(1) });
    try t.log.expected.supereffective(.{P1.ident(1)});
    t.expected.p1.get(1).hp -= 25;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{7});

    // Successfully completing Fly removes Invulnerability
    try expectEqual(Result.Default, try t.update(forced, move(2)));
    // (193/256) * (242/256) * (255/256) * (206/256) * (211/256) * (1/39) ** 2
    try t.expectProbability(43140113665, 139363098820608);
    try t.verify();
}

test "Stat modification errors" {
    // https://pkmn.cc/bulba-glitch-1#Stat_modification_errors
    // https://glitchcity.wiki/Stat_modification_glitches
    const PROC = comptime ranged(63, 256) - 1;
    const NO_PROC = PROC + 1;
    {
        var t = Test(.{ HIT, HIT, NO_PROC, HIT, NO_PROC, HIT }).init(
            &.{.{
                .species = .Bulbasaur,
                .level = 6,
                .stats = .{},
                .moves = &.{ .StunSpore, .Growth },
            }},
            &.{.{ .species = .Pidgey, .level = 56, .stats = .{}, .moves = &.{.SandAttack} }},
        );
        defer t.deinit();
        try t.start();

        try expectEqual(12, t.actual.p1.active.stats.spe);
        try expectEqual(84, t.actual.p2.active.stats.spe);

        try t.log.expected.move(.{ P2.ident(1), Move.SandAttack, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Accuracy, -1 });
        try t.log.expected.move(.{ P1.ident(1), Move.StunSpore, P2.ident(1) });
        try t.log.expected.status(.{ P2.ident(1), Status.init(.PAR), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(16065, 32768); // (255/256) * (126/256)
        try expectEqual(12, t.actual.p1.active.stats.spe);
        try expectEqual(21, t.actual.p2.active.stats.spe);

        try t.log.expected.move(.{ P2.ident(1), Move.SandAttack, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Accuracy, -1 });
        try t.log.expected.move(.{ P1.ident(1), Move.Growth, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .SpecialAttack, 1 });
        try t.log.expected.boost(.{ P1.ident(1), .SpecialDefense, 1 });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(2), move(1)));
        try t.expectProbability(49215, 65536); // (193/256) * (255/256)
        try expectEqual(12, t.actual.p1.active.stats.spe);
        try expectEqual(5, t.actual.p2.active.stats.spe);

        try t.log.expected.move(.{ P1.ident(1), Move.Growth, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .SpecialAttack, 1 });
        try t.log.expected.boost(.{ P1.ident(1), .SpecialDefense, 1 });
        try t.log.expected.move(.{ P2.ident(1), Move.SandAttack, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Accuracy, -1 });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(move(2), move(1)));
        try t.expectProbability(49215, 65536); // (193/256) * (255/256)
        try expectEqual(12, t.actual.p1.active.stats.spe);
        try expectEqual(1, t.actual.p2.active.stats.spe);

        try t.verify();
    }
    {
        var t = Test(.{ HIT, NO_PROC, HIT, PROC, HIT, HIT, PROC }).init(
            &.{
                .{
                    .species = .Bulbasaur,
                    .level = 6,
                    .stats = .{},
                    .moves = &.{ .StunSpore, .Growth },
                },
                .{ .species = .Cloyster, .level = 82, .stats = .{}, .moves = &.{.Withdraw} },
            },
            &.{.{
                .species = .Rattata,
                .level = 2,
                .stats = .{},
                .moves = &.{ .ThunderWave, .TailWhip, .StringShot },
            }},
        );
        defer t.deinit();
        try t.start();

        try expectEqual(144, t.battle.actual.team(.P1).sets[1].stats.spe);
        try expectEqual(8, t.actual.p2.active.stats.spe);

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.move(.{ P2.ident(1), Move.ThunderWave, P1.ident(2) });
        try t.log.expected.status(.{ P1.ident(2), Status.init(.PAR), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(swtch(2), move(1)));
        try t.expectProbability(255, 256);
        try expectEqual(36, t.actual.p1.active.stats.spe);
        try expectEqual(8, t.actual.p2.active.stats.spe);

        try t.log.expected.move(.{ P1.ident(2), Move.Withdraw, P1.ident(2) });
        try t.log.expected.boost(.{ P1.ident(2), .Defense, 1 });
        try t.log.expected.move(.{ P2.ident(1), Move.TailWhip, P1.ident(2) });
        try t.log.expected.boost(.{ P1.ident(2), .Defense, -1 });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(1), move(2)));
        try t.expectProbability(49215, 65536); // (193/256) * (255/256)
        try expectEqual(9, t.actual.p1.active.stats.spe);
        try expectEqual(8, t.actual.p2.active.stats.spe);

        try t.log.expected.cant(.{ P1.ident(2), .Paralysis });
        try t.log.expected.move(.{ P2.ident(1), Move.TailWhip, P1.ident(2) });
        try t.log.expected.boost(.{ P1.ident(2), .Defense, -1 });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(move(1), move(2)));
        try t.expectProbability(16065, 65536); // (63/256) * (255/256)
        try expectEqual(2, t.actual.p1.active.stats.spe);
        try expectEqual(8, t.actual.p2.active.stats.spe);

        try t.log.expected.move(.{ P2.ident(1), Move.StringShot, P1.ident(2) });
        try t.log.expected.boost(.{ P1.ident(2), .Speed, -1 });
        try t.log.expected.cant(.{ P1.ident(2), .Paralysis });
        try t.log.expected.turn(.{5});

        try expectEqual(Result.Default, try t.update(move(1), move(3)));
        try t.expectProbability(7623, 32768); // (242/256) * (63/256)
        try expectEqual(23, t.actual.p1.active.stats.spe);
        try expectEqual(8, t.actual.p2.active.stats.spe);

        try t.verify();
    }
}

test "Stat down modifier overflow glitch" {
    // https://www.youtube.com/watch?v=y2AOm7r39Jg
    const PROC = comptime ranged(85, 256) - 1;
    const NO_PROC = PROC + 1;
    // 342 -> 1026 (defensive)
    {
        var t = Test((if (showdown)
            .{ HIT, ~CRIT, MIN_DMG, PROC, HIT, ~CRIT, MIN_DMG }
        else if (!desyncs)
            .{ ~CRIT, MIN_DMG, HIT, PROC, ~CRIT, MIN_DMG, HIT }
        else
            .{ ~CRIT, MIN_DMG, HIT, PROC, ~CRIT })).init(
            &.{.{
                .species = .Porygon,
                .level = 58,
                .stats = .{},
                .moves = &.{ .Recover, .Psychic },
            }},
            &.{.{
                .species = .Mewtwo,
                .level = 99,
                .stats = .{ .hp = EXP, .atk = EXP, .def = EXP, .spe = EXP, .spc = 12 * 12 },
                .moves = &.{ .Amnesia, .Recover },
            }},
        );
        defer t.deinit();
        try t.start();

        try expectEqual(342, t.actual.p2.active.stats.spc);

        try t.log.expected.move(.{ P2.ident(1), Move.Amnesia, P2.ident(1) });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialAttack, 2 });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialDefense, 2 });
        try t.log.expected.move(.{ P1.ident(1), Move.Recover, P1.ident(1) });
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 1);
        try expectEqual(684, t.actual.p2.active.stats.spc);
        try expectEqual(2, t.actual.p2.active.boosts.spc());

        try t.log.expected.move(.{ P2.ident(1), Move.Amnesia, P2.ident(1) });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialAttack, 2 });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialDefense, 2 });
        try t.log.expected.move(.{ P1.ident(1), Move.Recover, P1.ident(1) });
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));

        try expectEqual(999, t.actual.p2.active.stats.spc);
        try expectEqual(4, t.actual.p2.active.boosts.spc());

        try t.log.expected.move(.{ P2.ident(1), Move.Amnesia, P2.ident(1) });
        if (showdown) {
            try t.log.expected.boost(.{ P2.ident(1), .SpecialAttack, 2 });
            try t.log.expected.boost(.{ P2.ident(1), .SpecialAttack, -1 });
            try t.log.expected.boost(.{ P2.ident(1), .SpecialDefense, 2 });
            try t.log.expected.boost(.{ P2.ident(1), .SpecialDefense, -1 });
        }
        try t.log.expected.fail(.{ P2.ident(1), .None });

        try t.log.expected.move(.{ P1.ident(1), Move.Recover, P1.ident(1) });
        try t.expectProbability(1, 1);
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 1);
        try expectEqual(999, t.actual.p2.active.stats.spc);
        try expectEqual(5, t.actual.p2.active.boosts.spc());

        try t.log.expected.move(.{ P2.ident(1), Move.Recover, P2.ident(1) });
        try t.log.expected.fail(.{ P2.ident(1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Psychic, P2.ident(1) });
        try t.log.expected.resisted(.{P2.ident(1)});
        t.expected.p2.get(1).hp -= 2;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialAttack, -1 });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialDefense, -1 });
        try t.log.expected.turn(.{5});

        try expectEqual(Result.Default, try t.update(move(2), move(2)));
        try t.expectProbability(426275, 54525952); // (255/256) * (85/256) * (236/256) * (1/39)
        try expectEqual(1026, t.actual.p2.active.stats.spc);
        try expectEqual(4, t.actual.p2.active.boosts.spc());

        try t.log.expected.move(.{ P2.ident(1), Move.Recover, P2.ident(1) });
        t.expected.p2.get(1).hp += 2;
        try t.log.expected.heal(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Psychic, P2.ident(1) });
        if (!desyncs) {
            try t.log.expected.resisted(.{P2.ident(1)});
            t.expected.p2.get(1).hp = 0;
            try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
            try t.log.expected.faint(.{ P2.ident(1), false });
            try t.log.expected.win(.{.P1});
        }

        // Division by 0
        const result = if (!desyncs) Result.Win else Result.Error;
        try expectEqual(result, try t.update(move(2), move(2)));
        // (255/256) * (236/256) * (1/39)
        try if (!desyncs) t.expectProbability(5015, 212992) else t.expectProbability(59, 64);
        try t.verify();
    }
    // 342 -> 1026 (offensive)
    {
        var t = Test((if (showdown)
            .{ HIT, ~CRIT, MIN_DMG, PROC, HIT, ~CRIT, MIN_DMG, NO_PROC }
        else
            .{ ~CRIT, MIN_DMG, HIT, PROC, ~CRIT, MIN_DMG, HIT, NO_PROC })).init(
            &.{.{
                .species = .Porygon,
                .level = 58,
                .stats = .{},
                .moves = &.{ .Recover, .Psychic, .Sharpen },
            }},
            &.{.{
                .species = .Mewtwo,
                .level = 99,
                .stats = .{ .hp = EXP, .atk = EXP, .def = EXP, .spe = EXP, .spc = 12 * 12 },
                .moves = &.{ .Amnesia, .Recover, .Psychic },
            }},
        );
        defer t.deinit();
        try t.start();

        try expectEqual(342, t.actual.p2.active.stats.spc);

        try t.log.expected.move(.{ P2.ident(1), Move.Amnesia, P2.ident(1) });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialAttack, 2 });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialDefense, 2 });
        try t.log.expected.move(.{ P1.ident(1), Move.Recover, P1.ident(1) });
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 1);

        try t.log.expected.move(.{ P2.ident(1), Move.Amnesia, P2.ident(1) });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialAttack, 2 });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialDefense, 2 });
        try t.log.expected.move(.{ P1.ident(1), Move.Recover, P1.ident(1) });
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));

        try t.log.expected.move(.{ P2.ident(1), Move.Amnesia, P2.ident(1) });
        if (showdown) {
            try t.log.expected.boost(.{ P2.ident(1), .SpecialAttack, 2 });
            try t.log.expected.boost(.{ P2.ident(1), .SpecialAttack, -1 });
            try t.log.expected.boost(.{ P2.ident(1), .SpecialDefense, 2 });
            try t.log.expected.boost(.{ P2.ident(1), .SpecialDefense, -1 });
        }
        try t.log.expected.fail(.{ P2.ident(1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Recover, P1.ident(1) });
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 1);

        try t.log.expected.move(.{ P2.ident(1), Move.Recover, P2.ident(1) });
        try t.log.expected.fail(.{ P2.ident(1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Psychic, P2.ident(1) });
        try t.log.expected.resisted(.{P2.ident(1)});
        t.expected.p2.get(1).hp -= 2;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialAttack, -1 });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialDefense, -1 });
        try t.log.expected.turn(.{5});

        try expectEqual(Result.Default, try t.update(move(2), move(2)));
        try t.expectProbability(426275, 54525952); // (255/256) * (85/256) * (236/256) * (1/39)
        try expectEqual(1026, t.actual.p2.active.stats.spc);
        try expectEqual(4, t.actual.p2.active.boosts.spc());

        // On cartridge (1026 / 4) = 0x0100 passes `hl != 0` then truncates `l` to 0 (2 dmg);
        // Pokémon Showdown clamps after truncating to 1 (5 dmg)
        try t.log.expected.move(.{ P2.ident(1), Move.Psychic, P1.ident(1) });
        t.expected.p1.get(1).hp -= if (showdown) 5 else 2;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Sharpen, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Attack, 1 });
        try t.log.expected.turn(.{6});

        try expectEqual(Result.Default, try t.update(move(3), move(3)));
        try expectEqual(t.expected.p1.get(1).hp, t.actual.p1.get(1).hp);
        try t.expectProbability(2776185, 218103808); // (255/256) * (191/256) * (171/256) * (1/39)
        try t.verify();
    }
    // 343 -> 1029
    {
        var t = Test((if (showdown)
            .{ HIT, ~CRIT, MIN_DMG, PROC, HIT, ~CRIT, MIN_DMG }
        else
            .{ ~CRIT, MIN_DMG, HIT, PROC, ~CRIT, MIN_DMG, HIT })).init(
            &.{.{
                .species = .Porygon,
                .stats = .{},
                .level = 58,
                .moves = &.{ .Recover, .Psychic },
            }},
            &.{.{ .species = .Mewtwo, .stats = .{}, .moves = &.{ .Amnesia, .Recover } }},
        );
        defer t.deinit();
        try t.start();

        try expectEqual(343, t.actual.p2.active.stats.spc);

        try t.log.expected.move(.{ P2.ident(1), Move.Amnesia, P2.ident(1) });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialAttack, 2 });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialDefense, 2 });
        try t.log.expected.move(.{ P1.ident(1), Move.Recover, P1.ident(1) });
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 1);
        try expectEqual(686, t.actual.p2.active.stats.spc);
        try expectEqual(2, t.actual.p2.active.boosts.spc());

        try t.log.expected.move(.{ P2.ident(1), Move.Amnesia, P2.ident(1) });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialAttack, 2 });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialDefense, 2 });
        try t.log.expected.move(.{ P1.ident(1), Move.Recover, P1.ident(1) });
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1, 1);
        try expectEqual(999, t.actual.p2.active.stats.spc);
        try expectEqual(4, t.actual.p2.active.boosts.spc());

        try t.log.expected.move(.{ P2.ident(1), Move.Amnesia, P2.ident(1) });
        if (showdown) {
            try t.log.expected.boost(.{ P2.ident(1), .SpecialAttack, 2 });
            try t.log.expected.boost(.{ P2.ident(1), .SpecialAttack, -1 });
            try t.log.expected.boost(.{ P2.ident(1), .SpecialDefense, 2 });
            try t.log.expected.boost(.{ P2.ident(1), .SpecialDefense, -1 });
        }
        try t.log.expected.fail(.{ P2.ident(1), .None });

        try t.log.expected.move(.{ P1.ident(1), Move.Recover, P1.ident(1) });
        try t.expectProbability(1, 1);
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try expectEqual(999, t.actual.p2.active.stats.spc);
        try expectEqual(5, t.actual.p2.active.boosts.spc());

        try t.log.expected.move(.{ P2.ident(1), Move.Recover, P2.ident(1) });
        try t.log.expected.fail(.{ P2.ident(1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Psychic, P2.ident(1) });
        try t.log.expected.resisted(.{P2.ident(1)});
        t.expected.p2.get(1).hp -= 2;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialAttack, -1 });
        try t.log.expected.boost(.{ P2.ident(1), .SpecialDefense, -1 });
        try t.log.expected.turn(.{5});

        try expectEqual(Result.Default, try t.update(move(2), move(2)));
        try t.expectProbability(426275, 54525952); // (255/256) *  (85/256) * (236/256) * (1/39)
        try expectEqual(1029, t.actual.p2.active.stats.spc);
        try expectEqual(4, t.actual.p2.active.boosts.spc());

        try t.log.expected.move(.{ P2.ident(1), Move.Recover, P2.ident(1) });
        t.expected.p2.get(1).hp += 2;
        try t.log.expected.heal(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Psychic, P2.ident(1) });
        try t.log.expected.resisted(.{P2.ident(1)});
        t.expected.p2.get(1).hp = 0;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.faint(.{ P2.ident(1), false });
        try t.log.expected.win(.{.P1});

        // Overflow means Mewtwo gets KOed
        try expectEqual(Result.Win, try t.update(move(2), move(2)));
        try t.expectProbability(5015, 212992); // (255/256) * (236/256) * (1/39)
        try t.verify();
    }
}

test "Struggle bypassing / Switch PP underflow" {
    // https://pkmn.cc/bulba-glitch-1#Struggle_bypassing
    // https://glitchcity.wiki/Switch_PP_underflow_glitch
    const MIN_WRAP = MIN;

    // Regular
    {
        var t = Test((if (showdown)
            .{ HIT, ~CRIT, MIN_DMG, MIN_WRAP, HIT, ~CRIT, MIN_DMG, MIN_WRAP }
        else
            .{ MIN_WRAP, ~CRIT, MIN_DMG, HIT, MIN_WRAP, ~CRIT, MIN_DMG, HIT })).init(
            &.{
                .{ .species = .Victreebel, .moves = &.{ .Wrap, .VineWhip } },
                .{ .species = .Seel, .moves = &.{.Bubble} },
            },
            &.{
                .{ .species = .Kadabra, .moves = &.{.Splash} },
                .{ .species = .MrMime, .moves = &.{.Splash} },
            },
        );
        defer t.deinit();

        t.actual.p1.get(1).pp[0] = 1;

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(1) });
        t.expected.p2.get(1).hp -= 22;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(153, 8192); // (216/256) * (221/256) * (1/39)
        try expectEqual(0, t.actual.p1.get(1).pp[0]);

        const n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{ swtch(2), forced }, choices[0..n]);

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(2) });
        t.expected.p2.get(2).hp -= 16;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(forced, swtch(2)));
        try t.expectProbability(153, 8192); // (216/256) * (221/256) * (1/39)
        try expectEqual(PP.init(63, 3), t.actual.p1.get(1).pp[0]);

        try t.verify();
    }
    // Non-first move slot (target switches out of Binding)
    {
        var t = Test((if (showdown)
            .{ HIT, ~CRIT, MIN_DMG, MIN_WRAP, HIT, ~CRIT, MIN_DMG, MIN_WRAP }
        else
            .{ MIN_WRAP, ~CRIT, MIN_DMG, HIT, MIN_WRAP, ~CRIT, MIN_DMG, HIT })).init(
            &.{
                .{ .species = .Victreebel, .moves = &.{ .VineWhip, .Wrap } },
                .{ .species = .Seel, .moves = &.{.Bubble} },
            },
            &.{
                .{ .species = .Kadabra, .moves = &.{.Splash} },
                .{ .species = .MrMime, .moves = &.{.Splash} },
            },
        );
        defer t.deinit();

        t.actual.p1.get(1).pp[1] = 1;

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(1) });
        t.expected.p2.get(1).hp -= 22;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(2), move(1)));
        try t.expectProbability(153, 8192); // (216/256) * (221/256) * (1/39)
        try expectEqual(0, t.actual.p1.get(1).pp[1]);

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(2) });
        t.expected.p2.get(2).hp -= 16;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(forced, swtch(2)));
        try t.expectProbability(153, 8192); // (216/256) * (221/256) * (1/39)
        try expectEqual(PP.init(63, 3), t.actual.p1.get(1).pp[1]);

        try t.verify();
    }
    // via Metronome
    {
        const wrap = comptime metronome(.Wrap);
        const swift = comptime metronome(.Swift);
        var t = Test(if (showdown)
            .{ wrap, HIT, ~CRIT, MIN_DMG, MIN_WRAP, swift, ~CRIT, MIN_DMG }
        else
            .{ ~CRIT, wrap, MIN_WRAP, ~CRIT, MIN_DMG, HIT, ~CRIT, swift, ~CRIT, MIN_DMG }).init(
            &.{
                .{ .species = .Victreebel, .moves = &.{ .Metronome, .VineWhip } },
                .{ .species = .Seel, .moves = &.{.Bubble} },
            },
            &.{
                .{ .species = .Kadabra, .moves = &.{.Splash} },
                .{ .species = .MrMime, .moves = &.{.Splash} },
            },
        );
        defer t.deinit();

        t.actual.p1.get(1).pp[0] = 1;

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(1), Move.Metronome });
        t.expected.p2.get(1).hp -= 22;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(153, 1335296); //  (1/163) * (216/256) * (221/256) * (1/39)
        try expectEqual(0, t.actual.p1.get(1).pp[0]);

        const n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{ swtch(2), forced }, choices[0..n]);

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.Swift, P2.ident(2), Move.Metronome });
        t.expected.p2.get(2).hp -= 59;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(forced, swtch(2)));
        try t.expectProbability(17, 125184); // (1/163) * (221/256) * (1/39)
        try expectEqual(PP.init(63, 3), t.actual.p1.get(1).pp[0]);

        try t.verify();
    }
    // Underflow borrows from PP Up bits in DecrementPP (0xC0 -> 0xBF) on cartridge
    {
        var t = Test((if (showdown)
            .{ HIT, ~CRIT, MIN_DMG, MIN_WRAP, HIT, ~CRIT, MIN_DMG, MIN_WRAP }
        else
            .{ MIN_WRAP, ~CRIT, MIN_DMG, HIT, MIN_WRAP, ~CRIT, MIN_DMG, HIT })).init(
            &.{
                .{ .species = .Victreebel, .moves = &.{ .Wrap, .VineWhip } },
                .{ .species = .Seel, .moves = &.{.Bubble} },
            },
            &.{
                .{ .species = .Kadabra, .moves = &.{.Splash} },
                .{ .species = .MrMime, .moves = &.{.Splash} },
            },
        );
        defer t.deinit();

        t.actual.p1.get(1).pp[0] = PP.init(1, 3);

        try t.log.expected.move(.{ P2.ident(1), Move.Splash, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Splash });
        try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(1) });
        t.expected.p2.get(1).hp -= 22;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(153, 8192); // (216/256) * (221/256) * (1/39)
        try expectEqual(PP.init(0, 3), t.actual.p1.get(1).pp[0]);

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(2) });
        t.expected.p2.get(2).hp -= 16;
        try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(forced, swtch(2)));
        try t.expectProbability(153, 8192); // (216/256) * (221/256) * (1/39)
        try expectEqual(PP.init(63, 2), t.actual.p1.get(1).pp[0]);

        try t.verify();
    }
}

test "Trapping sleep glitch" {
    // https://glitchcity.wiki/Trapping_move_and_sleep_glitch
    const MIN_WRAP = MIN;
    const SLP_5 = if (showdown) comptime ranged(5, 8 - 1) else 5;

    var t = Test(if (showdown)
        .{ HIT, ~CRIT, MIN_DMG, MIN_WRAP, HIT, SLP_5, HIT }
    else
        .{ MIN_WRAP, ~CRIT, MIN_DMG, HIT, HIT, SLP_5 }).init(
        &.{
            .{ .species = .Weepinbell, .moves = &.{ .Wrap, .SleepPowder } },
            .{ .species = .Gloom, .moves = &.{.Absorb} },
        },
        &.{
            .{ .species = .Sandshrew, .moves = &.{ .Scratch, .SandAttack } },
            .{ .species = .Magnemite, .moves = &.{ .ThunderShock, .SonicBoom } },
        },
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(1) });
    t.expected.p2.get(1).hp -= 11;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.cant(.{ P2.ident(1), .Bound });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(2061, 106496); // (216/256) * (229/256) * (1/39)

    const all_choices = &[_]Choice{ swtch(2), move(1), move(2) };
    const forced_choices = &[_]Choice{ swtch(2), forced };

    var n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, forced_choices, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, forced_choices, choices[0..n]);

    try t.log.expected.move(.{ P1.ident(1), Move.Wrap, P2.ident(1), Move.Wrap });
    t.expected.p2.get(1).hp -= 11;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    if (!showdown) try t.log.expected.cant(.{ P2.ident(1), .Bound });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(forced, forced));
    try t.expectProbability(3, 8);

    n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, all_choices, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, all_choices, choices[0..n]);

    try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
    try t.log.expected.move(.{ P1.ident(1), Move.SleepPowder, P2.ident(2) });
    t.expected.p2.get(2).status = Status.slp(5);
    try t.log.expected.status(.{
        P2.ident(2),
        t.expected.p2.get(2).status,
        .From,
        Move.SleepPowder,
    });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(2), swtch(2)));
    try t.expectProbability(191, 256);
    try expectEqual(t.expected.p2.get(2).status, t.actual.p2.get(1).status);

    n = t.battle.actual.choices(.P1, .Move, &choices);
    try expectEqualSlices(Choice, all_choices, choices[0..n]);
    n = t.battle.actual.choices(.P2, .Move, &choices);
    try expectEqualSlices(Choice, forced_choices, choices[0..n]);

    // Should not have a turn, can only pass!
    try t.log.expected.move(.{ P1.ident(1), Move.SleepPowder, P2.ident(2) });
    try t.log.expected.fail(.{ P2.ident(2), .Sleep });
    try t.log.expected.turn(.{5});

    try expectEqual(Result.Default, try t.update(move(2), forced));
    try if (showdown) t.expectProbability(191, 256) else t.expectProbability(1, 1);
    try expectEqual(t.expected.p2.get(2).status, t.actual.p2.get(1).status);

    try t.verify();
}

test "Partial trapping move Mirror Move glitch" {
    // https://glitchcity.wiki/Partial_trapping_move_Mirror_Move_link_battle_glitch
    // https://pkmn.cc/bulba-glitch-1#Mirror_Move_glitch
    const MIN_WRAP = MIN;

    {
        var t = Test((if (showdown)
            .{ ~HIT, HIT, ~CRIT, MAX_DMG, MIN_WRAP, HIT, ~CRIT, MAX_DMG, MIN_WRAP }
        else if (!desyncs)
            .{
                MIN_WRAP, ~CRIT, MAX_DMG, ~HIT, MIN_WRAP, ~CRIT, MAX_DMG, HIT,
                MIN_WRAP, ~CRIT, MAX_DMG, HIT,
            }
        else
            .{ MIN_WRAP, ~CRIT, MAX_DMG, ~HIT, MIN_WRAP, ~CRIT, MAX_DMG, HIT })).init(
            &.{.{ .species = .Pidgeot, .moves = &.{ .Agility, .MirrorMove } }},
            &.{
                .{ .species = .Moltres, .moves = &.{ .Leer, .FireSpin } },
                .{ .species = .Drowzee, .moves = &.{.Pound} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Agility, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Speed, 2 });
        try t.log.expected.move(.{ P2.ident(1), Move.FireSpin, P1.ident(1) });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(2)));
        try t.expectProbability(39, 128); // (78/256)

        try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.FireSpin, P2.ident(1), Move.MirrorMove });
        try t.log.expected.resisted(.{P2.ident(1)});
        t.expected.p2.get(1).hp -= 5;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.cant(.{ P2.ident(1), .Bound });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(2), move(1)));
        try t.expectProbability(18779, 1277952); // (178/256) * (211/256) * (1/39)

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        if (!desyncs) {
            try t.log.expected.move(.{ P1.ident(1), Move.FireSpin, P2.ident(2) });
            t.expected.p2.get(2).hp -= 12;
            try t.log.expected.damage(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2), .None });
            try t.log.expected.turn(.{4});
        }

        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(forced, swtch(2)));
        if (!desyncs) {
            try expectEqual(PP.init(30, 3), t.actual.p1.get(1).pp[1]);
            try t.expectProbability(18779, 1277952); // (178/256) * (211/256) * (1/39)
        } else {
            try t.expectProbability(1, 1);
        }

        try t.verify();
    }

    // Full paralysis in CheckPlayerStatusConditions / CheckEnemyStatusConditions prevents
    // GetCurrentMove from reading the diverged selected move, avoiding the link desync
    {
        const PAR_CAN = MAX;
        const PAR_CANT = MIN;
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                ~HIT, PAR_CAN, HIT, ~CRIT, MAX_DMG, MIN_WRAP, PAR_CANT,
            } else .{
                MIN_WRAP, ~CRIT,    MAX_DMG, ~HIT,
                PAR_CAN,  MIN_WRAP, ~CRIT,   MAX_DMG,
                HIT,      PAR_CANT,
            }
        // zig fmt: on
        ).init(
            &.{.{
                .species = .Pidgeot,
                .moves = &.{ .Agility, .MirrorMove },
                .status = Status.init(.PAR),
            }},
            &.{
                .{ .species = .Moltres, .moves = &.{ .Leer, .FireSpin } },
                .{ .species = .Drowzee, .moves = &.{.Pound} },
            },
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.FireSpin, P1.ident(1) });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P2.ident(1)});
        try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.FireSpin, P2.ident(1), Move.MirrorMove });
        try t.log.expected.resisted(.{P2.ident(1)});
        t.expected.p2.get(1).hp -= 5;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(2), move(2)));

        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.cant(.{ P1.ident(1), .Paralysis });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(forced, swtch(2)));

        try t.verify();
    }
}

test "Rage + Substitute bug" {
    // zig fmt: off
    var t = Test(
        if (showdown) .{
            HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, CRIT, MAX_DMG,
        } else .{
            ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG, HIT, CRIT, MAX_DMG, HIT,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Jigglypuff, .moves = &.{ .Splash, .Tackle } }},
        &.{.{ .species = .Electabuzz, .moves = &.{ .Substitute, .Rage } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Substitute });
    t.expected.p2.get(1).hp -= 83;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Splash, P1.ident(1) });
    try t.log.expected.activate(.{ P1.ident(1), .Splash });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);

    try t.log.expected.move(.{ P2.ident(1), Move.Rage, P1.ident(1) });
    t.expected.p1.get(1).hp -= 28;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Tackle, P2.ident(1) });
    try t.log.expected.activate(.{ P2.ident(1), .Substitute });
    if (!showdown) try t.log.expected.boost(.{ P2.ident(1), .Rage, 1 });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    // (255/256) * (242/256) * (204/256) * (246/256) * (1/39) ** 2
    try t.expectProbability(21505935, 45365592064);
    try expectEqual(if (showdown) 0 else 1, t.actual.p2.active.boosts.atk());

    try t.log.expected.move(.{ P2.ident(1), Move.Rage, P1.ident(1), Move.Rage });
    t.expected.p1.get(1).hp -= if (showdown) 28 else 42;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.move(.{ P1.ident(1), Move.Tackle, P2.ident(1) });
    try t.log.expected.crit(.{P2.ident(1)});
    try t.log.expected.end(.{ P2.ident(1), .Substitute });
    if (!showdown) try t.log.expected.boost(.{ P2.ident(1), .Rage, 1 });
    try t.log.expected.turn(.{4});

    try expectEqual(Result.Default, try t.update(move(2), forced));
    // (255/256) * (242/256) * (204/256) * (10/256) * (1/39) ** 2
    try t.expectProbability(874225, 45365592064);
    try expectEqual(if (showdown) 0 else 2, t.actual.p2.active.boosts.atk());
    try t.verify();
}

test "Rage stat modification error bug" {
    const PAR_CAN = MAX;
    var t = Test((if (showdown)
        .{ HIT, PAR_CAN, HIT, PAR_CAN, HIT, ~CRIT, MIN_DMG, PAR_CAN, HIT }
    else
        .{ HIT, PAR_CAN, HIT, PAR_CAN, ~CRIT, MIN_DMG, HIT, PAR_CAN, HIT })).init(
        &.{.{ .species = .Charizard, .moves = &.{ .Glare, .Rage } }},
        &.{.{ .species = .Sandshrew, .moves = &.{ .StunSpore, .SeismicToss } }},
    );
    defer t.deinit();
    try t.start();

    try expectEqual(298, t.actual.p1.active.stats.spe);
    try expectEqual(178, t.actual.p2.active.stats.spe);

    try t.log.expected.move(.{ P1.ident(1), Move.Glare, P2.ident(1) });
    t.expected.p2.get(1).status = Status.init(.PAR);
    try t.log.expected.status(.{ P2.ident(1), t.expected.p2.get(1).status, .None });
    try t.log.expected.move(.{ P2.ident(1), Move.StunSpore, P1.ident(1) });
    t.expected.p1.get(1).status = Status.init(.PAR);
    try t.log.expected.status(.{ P1.ident(1), t.expected.p1.get(1).status, .None });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(7040833, 16777216); // (191/256) ** 2 * (193/256)
    try expectEqual(74, t.actual.p1.active.stats.spe);
    try expectEqual(44, t.actual.p2.active.stats.spe);

    try t.log.expected.move(.{ P1.ident(1), Move.Rage, P2.ident(1) });
    t.expected.p2.get(1).hp -= 15;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.SeismicToss, P1.ident(1) });
    t.expected.p1.get(1).hp -= 100;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.boost(.{ P1.ident(1), .Rage, 1 });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    // (193/256) ** 2 * (255/256) ** 2 * (206/256) * (1/39)
    try t.expectProbability(83159323725, 7146825580544);
    try expectEqual(74, t.actual.p1.active.stats.spe);
    try expectEqual(if (showdown) 44 else 11, t.actual.p2.active.stats.spe);

    try t.verify();
}

test "Rage and Thrash / Petal Dance accuracy bug" {
    // https://www.youtube.com/watch?v=NC5gbJeExbs
    const THRASH_4 = MAX;
    const HIT_255 = comptime ranged(255, 256) - 1;
    const HIT_168 = comptime ranged(168, 256) - 1;
    const MISS_84 = comptime ranged(84 + @as(u8, @intFromBool(!pkmn.options.miss)), 256);

    // zig fmt: off
    var t = Test(
        if (showdown) .{
            THRASH_4, HIT_255, ~CRIT, MIN_DMG,
            HIT_168, ~CRIT, MIN_DMG,
            MISS_84,
        } else .{
            THRASH_4, ~CRIT, MIN_DMG, HIT_255,
            ~CRIT, MIN_DMG, HIT_168,
            ~CRIT, MIN_DMG, MISS_84,
        }
    // zig fmt: on
    ).init(
        &.{.{ .species = .Nidoking, .moves = &.{.Thrash} }},
        &.{.{ .species = .Onix, .moves = &.{.DoubleTeam} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.Thrash, P2.ident(1) });
    try t.log.expected.resisted(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 22;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.DoubleTeam, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Evasion, 1 });
    try t.log.expected.turn(.{2});

    // 255 -> 168
    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    try t.expectProbability(9095, 425984); // (255/256) * (214/256) * (1/39)

    try t.log.expected.move(.{ P1.ident(1), Move.Thrash, P2.ident(1), Move.Thrash });
    try t.log.expected.resisted(.{P2.ident(1)});
    t.expected.p2.get(1).hp -= 22;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.move(.{ P2.ident(1), Move.DoubleTeam, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Evasion, 1 });
    try t.log.expected.turn(.{3});

    // 168 -> 84
    try expectEqual(Result.Default, try t.update(forced, move(1)));
    try t.expectProbability(749, 53248); // (168/256) * (214/256) * (1/39)

    try t.log.expected.move(.{ P1.ident(1), Move.Thrash, P2.ident(1), Move.Thrash });
    try t.log.expected.lastmiss(.{});
    try t.log.expected.miss(.{P1.ident(1)});
    try t.log.expected.move(.{ P2.ident(1), Move.DoubleTeam, P2.ident(1) });
    try t.log.expected.boost(.{ P2.ident(1), .Evasion, 1 });
    try t.log.expected.turn(.{4});

    // should miss!
    try expectEqual(Result.Default, try t.update(forced, move(1)));
    try t.expectProbability(43, 128); // (1/2) * (172/256)

    try t.verify();
}

test "Substitute HP drain bug" {
    // https://pkmn.cc/bulba-glitch-1#Substitute_HP_drain_bug
    // https://glitchcity.wiki/Substitute_drain_move_not_missing_glitch
    {
        var t = Test((if (showdown)
            .{ HIT, ~CRIT, MIN_DMG, HIT, HIT, ~CRIT, MIN_DMG }
        else
            .{ ~CRIT, MIN_DMG, HIT, HIT, ~CRIT, MIN_DMG, HIT })).init(
            &.{.{ .species = .Butterfree, .moves = &.{.MegaDrain} }},
            &.{.{ .species = .Jolteon, .moves = &.{ .Substitute, .SonicBoom } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Substitute });
        t.expected.p2.get(1).hp -= 83;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.MegaDrain, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Substitute });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(1445, 65536); // (255/256) * (221/256) * (1/39)

        try t.log.expected.move(.{ P2.ident(1), Move.SonicBoom, P1.ident(1) });
        t.expected.p1.get(1).hp -= 20;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.MegaDrain, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Substitute });
        t.expected.p1.get(1).hp += 12;
        try t.log.expected.heal(.{
            P1.ident(1),
            t.expected.p1.get(1),
            t.set(.P1, 1),
            .Drain,
            P2.ident(1),
        });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(1), move(2)));
        try t.expectProbability(330905, 16777216); // (229/256) * (255/256) * (221/256) * (1/39)
        try t.verify();
    }
    // Pokémon Showdown incorrectly still heals if the attack did 0 damage
    {
        var t = Test((if (showdown) .{ HIT, ~CRIT } else .{ ~CRIT, MIN_DMG })).init(
            &.{.{ .species = .Sandshrew, .level = 1, .hp = 1, .moves = &.{.Absorb} }},
            &.{.{ .species = .Venusaur, .moves = &.{.Substitute} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Substitute });
        t.expected.p2.get(1).hp -= 90;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Absorb, P2.ident(1) });
        if (showdown) {
            try t.log.expected.resisted(.{P2.ident(1)});
            try t.log.expected.activate(.{ P2.ident(1), .Substitute });
            t.expected.p1.get(1).hp += 1;
            try t.log.expected.heal(.{
                P1.ident(1),
                t.expected.p1.get(1),
                t.set(.P1, 1),
                .Drain,
                P2.ident(1),
            });
        } else {
            try t.log.expected.lastmiss(.{});
            try t.log.expected.miss(.{P1.ident(1)});
        }
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(15045, 16384); // (255/256) * (236/256)
        try expectEqual(91, t.actual.p2.active.volatiles.substitute);

        try t.verify();
    }
}

test "Substitute 1/4 HP glitch" {
    // https://glitchcity.wiki/Substitute_%C2%BC_HP_glitch
    var t = Test(.{}).init(
        &.{
            .{ .species = .Pidgey, .hp = 4, .level = 3, .stats = .{}, .moves = &.{.Substitute} },
            .{ .species = .Pikachu, .hp = 5, .level = 6, .stats = .{}, .moves = &.{.Substitute} },
        },
        &.{.{ .species = .Rattata, .level = 4, .stats = .{}, .moves = &.{.FocusEnergy} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.FocusEnergy, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .FocusEnergy });
    try t.log.expected.move(.{ P1.ident(1), Move.Substitute, P1.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .Substitute });
    t.expected.p1.get(1).hp = 0;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.faint(.{ P1.ident(1), true });

    try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);

    try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(swtch(2), .{}));
    try t.expectProbability(1, 1);

    try t.log.expected.move(.{ P1.ident(2), Move.Substitute, P1.ident(2) });
    if (showdown) {
        try t.log.expected.fail(.{ P1.ident(2), .Weak });
        try t.log.expected.move(.{ P2.ident(1), Move.FocusEnergy, P2.ident(1) });
        try t.log.expected.turn(.{3});
    } else {
        try t.log.expected.start(.{ P1.ident(2), .Substitute });
        t.expected.p1.get(2).hp = 0;
        try t.log.expected.damage(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2), .None });
        try t.log.expected.faint(.{ P1.ident(2), false });
        try t.log.expected.win(.{.P2});
    }

    // Due to rounding, this should also cause the 1/4 HP glitch
    try expectEqual(if (showdown) Result.Default else Result.Lose, try t.update(move(1), move(1)));
    try t.expectProbability(1, 1);
    try t.verify();
}

test "Substitute + Confusion glitch" {
    // https://pkmn.cc/bulba-glitch-1#Substitute_.2B_Confusion_glitch
    // https://glitchcity.wiki/Confusion_and_Substitute_glitch
    const CFZ_5 = MAX;
    const CFZ_CAN = if (showdown) comptime ranged(128, 256) - 1 else MIN;
    const CFZ_CANT = if (showdown) CFZ_CAN + 1 else MAX;

    // Confused Pokémon has Substitute
    {
        var t = Test((if (showdown)
            .{ HIT, CFZ_5, CFZ_CAN, HIT, CFZ_CANT, HIT, CFZ_CANT }
        else
            .{ HIT, CFZ_5, CFZ_CAN, CFZ_CANT, CFZ_CANT })).init(
            &.{.{ .species = .Bulbasaur, .level = 6, .moves = &.{ .Substitute, .Growl, .Harden } }},
            &.{.{ .species = .Zubat, .level = 10, .moves = &.{.Supersonic} }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Supersonic, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Confusion });
        try t.log.expected.activate(.{ P1.ident(1), .Confusion });
        try t.log.expected.move(.{ P1.ident(1), Move.Substitute, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Substitute });
        t.expected.p1.get(1).hp -= 6;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(35, 128); // (140/256) * (1/2)
        try expectEqual(7, t.actual.p1.active.volatiles.substitute);

        try t.log.expected.move(.{ P2.ident(1), Move.Supersonic, P1.ident(1) });
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.activate(.{ P1.ident(1), .Confusion });
        try t.log.expected.turn(.{3});

        // If Substitute is up, opponent's sub takes damage for Confusion self-hit or 0 damage
        try expectEqual(Result.Default, try t.update(move(2), move(1)));
        // (140/256) * (3/4) * (1/2) vs. (3/4) * (1/2)
        try if (showdown) t.expectProbability(105, 512) else t.expectProbability(3, 8);
        try expectEqual(7, t.actual.p1.active.volatiles.substitute);

        try t.log.expected.move(.{ P2.ident(1), Move.Supersonic, P1.ident(1) });
        try t.log.expected.fail(.{ P1.ident(1), .None });
        try t.log.expected.activate(.{ P1.ident(1), .Confusion });
        try t.log.expected.turn(.{4});

        // Pokémon Showdown incorrectly applies damage to the confused Pokémon's sub when
        // selecting a self-targeting move
        try expectEqual(Result.Default, try t.update(move(3), move(1)));
        // (140/256) * (2/3) * (1/2) vs.  (2/3) * (1/2)
        try if (showdown) t.expectProbability(35, 192) else t.expectProbability(1, 3);
        try expectEqual(7, t.actual.p1.active.volatiles.substitute);

        try t.verify();
    }
    // Both Pokémon have Substitutes
    {
        var t = Test((if (showdown)
            .{ HIT, ~CRIT, MIN_DMG, HIT, CFZ_5, CFZ_CANT, CFZ_CAN, CFZ_CANT }
        else
            .{ ~CRIT, MIN_DMG, HIT, HIT, CFZ_5, CFZ_CANT, CFZ_CAN, CFZ_CANT })).init(
            &.{.{ .species = .Bulbasaur, .level = 6, .moves = &.{ .Substitute, .Tackle } }},
            &.{.{ .species = .Zubat, .level = 10, .moves = &.{ .Supersonic, .Substitute } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
        try t.log.expected.start(.{ P2.ident(1), .Substitute });
        t.expected.p2.get(1).hp -= 9;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        try t.log.expected.move(.{ P1.ident(1), Move.Tackle, P2.ident(1) });
        try t.log.expected.activate(.{ P2.ident(1), .Substitute });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(2), move(2)));
        try t.expectProbability(363, 16384); // (242/256) * (234/256) * (1/39)
        try expectEqual(7, t.actual.p2.active.volatiles.substitute);

        try t.log.expected.move(.{ P2.ident(1), Move.Supersonic, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Confusion });
        try t.log.expected.activate(.{ P1.ident(1), .Confusion });
        t.expected.p1.get(1).hp -= 5;
        try t.log.expected.damage(.{
            P1.ident(1),
            t.expected.p1.get(1),
            t.set(.P1, 1),
            .Confusion,
        });
        try t.log.expected.turn(.{3});

        // Opponent's sub doesn't take damage because confused user doesn't have one
        try expectEqual(Result.Default, try t.update(move(2), move(1)));
        try t.expectProbability(35, 128); // (140/256) * (1/2)
        try expectEqual(7, t.actual.p2.active.volatiles.substitute);

        try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
        try t.log.expected.fail(.{ P2.ident(1), .Substitute });
        try t.log.expected.activate(.{ P1.ident(1), .Confusion });
        try t.log.expected.move(.{ P1.ident(1), Move.Substitute, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Substitute });
        t.expected.p1.get(1).hp -= 6;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(move(1), move(2)));
        try t.expectProbability(3, 8); // (3/4) * (1/2)
        try expectEqual(7, t.actual.p1.active.volatiles.substitute);
        try expectEqual(7, t.actual.p2.active.volatiles.substitute);

        try t.log.expected.move(.{ P2.ident(1), Move.Substitute, P2.ident(1) });
        try t.log.expected.fail(.{ P2.ident(1), .Substitute });
        try t.log.expected.activate(.{ P1.ident(1), .Confusion });
        try t.log.expected.activate(.{ P2.ident(1), .Substitute });
        try t.log.expected.turn(.{5});

        // Opponent's sub takes damage for Confusion self-hit if both have one
        try expectEqual(Result.Default, try t.update(move(2), move(2)));
        try t.expectProbability(1, 3); // (2/3) * (1/2)
        try expectEqual(7, t.actual.p1.active.volatiles.substitute);
        try expectEqual(2, t.actual.p2.active.volatiles.substitute);

        try t.verify();
    }
}

test "Psywave infinite loop" {
    // https://pkmn.cc/bulba-glitch-1#Psywave_infinite_loop
    var t = Test(.{ HIT, HIT }).init(
        &.{.{ .species = .Charmander, .level = 1, .moves = &.{.Psywave} }},
        &.{.{ .species = .Rattata, .level = 3, .moves = &.{.TailWhip} }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P2.ident(1), Move.TailWhip, P1.ident(1) });
    try t.log.expected.boost(.{ P1.ident(1), .Defense, -1 });
    try t.log.expected.move(.{ P1.ident(1), Move.Psywave, P2.ident(1) });

    const result = if (!desyncs) Result.Default else Result.Error;
    if (!desyncs) try t.log.expected.turn(.{2});

    try expectEqual(result, try t.update(move(1), move(1)));
    try t.expectProbability(13005, 16384); // (255/256) * (204/256)
    try t.verify();
}

test "Transform + Mirror Move/Metronome PP error" {
    // https://pkmn.cc/bulba/Transform_glitches#Transform_.2B_Mirror_Move.2FMetronome_PP_error
    // https://www.youtube.com/watch?v=_c7tQkSyz7E

    // PP
    {
        var t = Test(.{ HIT, TIE_2, HIT, HIT }).init(
            &.{.{ .species = .Mew, .moves = &.{ .Transform, .IceBeam, .Psychic } }},
            &.{.{ .species = .Spearow, .moves = &.{ .Growl, .Leer, .MirrorMove } }},
        );
        defer t.deinit();

        try t.log.expected.move(.{ P1.ident(1), Move.Transform, P2.ident(1) });
        try t.log.expected.transform(.{ P1.ident(1), P2.ident(1) });
        try t.log.expected.move(.{ P2.ident(1), Move.Growl, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Attack, -1 });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(255, 256);
        try expectEqual(PP.init(16, 3), t.actual.p1.get(1).pp[2]);

        try t.log.expected.move(.{ P2.ident(1), Move.Growl, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Attack, -1 });
        try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.Growl, P2.ident(1), Move.MirrorMove });
        try t.log.expected.boost(.{ P2.ident(1), .Attack, -1 });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(3), move(1)));
        try t.expectProbability(65025, 131072); // (1/2) * (255/256) ** 2
        try expectEqual(PP.init(17, 3), t.actual.p1.get(1).pp[2]);
        try t.verify();
    }
    // IncrementMovePP carries into PP Up bits (0x3F -> 0x40) on cartridge; Showdown truncates
    // baseMoveSlots PP to 6 bits (63 -> 0) without modifying PP Ups
    {
        var t = Test(.{ HIT, TIE_2, HIT, HIT }).init(
            &.{.{ .species = .Mew, .moves = &.{ .Transform, .IceBeam, .Psychic } }},
            &.{.{ .species = .Spearow, .moves = &.{ .Growl, .Leer, .MirrorMove } }},
        );
        defer t.deinit();

        t.actual.p1.get(1).pp[2] = PP.init(63, 0);

        try t.log.expected.move(.{ P1.ident(1), Move.Transform, P2.ident(1) });
        try t.log.expected.transform(.{ P1.ident(1), P2.ident(1) });
        try t.log.expected.move(.{ P2.ident(1), Move.Growl, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Attack, -1 });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(255, 256);
        try expectEqual(PP.init(63, 0), t.actual.p1.get(1).pp[2]);

        try t.log.expected.move(.{ P2.ident(1), Move.Growl, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Attack, -1 });
        try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.Growl, P2.ident(1), Move.MirrorMove });
        try t.log.expected.boost(.{ P2.ident(1), .Attack, -1 });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(3), move(1)));
        try t.expectProbability(65025, 131072); // (1/2) * (255/256) ** 2
        try expectEqual(PP.init(0, 1), t.actual.p1.get(1).pp[2]);
        try t.verify();
    }
    // Struggle (pkmn/engine#15)
    {
        var t = Test((if (showdown)
            .{ HIT, ~CRIT, MIN_DMG, TIE_1, HIT, ~CRIT, MIN_DMG, HIT, ~CRIT, MIN_DMG }
        else
            .{
                ~CRIT, MIN_DMG, HIT,
                TIE_1, ~CRIT,   MIN_DMG,
                HIT,   ~CRIT,   MIN_DMG,
                HIT,
            })).init(
            &.{.{ .species = .Mew, .moves = &.{ .Transform, .IceBeam, .Psychic } }},
            &.{.{ .species = .Spearow, .moves = &.{ .Growl, .Leer, .MirrorMove } }},
        );
        defer t.deinit();

        t.actual.p2.get(1).pp = @splat(0);
        try t.start();

        try t.log.expected.move(.{ P1.ident(1), Move.Transform, P2.ident(1) });
        try t.log.expected.transform(.{ P1.ident(1), P2.ident(1) });
        try t.log.expected.move(.{ P2.ident(1), Move.Struggle, P1.ident(1) });
        t.expected.p1.get(1).hp -= 74;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        t.expected.p2.get(1).hp -= 37;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Recoil });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(0)));
        try t.expectProbability(1445, 65536); // (255/256) * (221/256) * (1/39)
        try expectEqual(5, t.actual.p1.active.move(3).pp);
        try expectEqual(PP.init(16, 3), t.actual.p1.get(1).pp[2]);

        try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.Struggle, P2.ident(1), Move.MirrorMove });
        t.expected.p2.get(1).hp -= 74;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
        t.expected.p1.get(1).hp -= 37;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .Recoil });
        try t.log.expected.move(.{ P2.ident(1), Move.Struggle, P1.ident(1) });
        t.expected.p1.get(1).hp -= 74;
        try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
        t.expected.p2.get(1).hp -= 37;
        try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .Recoil });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(3), move(0)));
        // (1/2) * (255/256) ** 2 * ((206/256) or (221/256)) * (221/256) * (1/39) ** 2
        try if (showdown)
            t.expectProbability(12650975, 55834574848)
        else
            t.expectProbability(2088025, 8589934592);
        try expectEqual(if (showdown) 4 else 5, t.actual.p1.active.move(3).pp);
        try expectEqual(PP.init(17, 3), t.actual.p1.get(1).pp[2]);
        try t.verify();
    }
    // Struggle softlock
    if (pkmn.options.miss) {
        // zig fmt: off
        var t = Test(
            if (showdown) .{
                HIT, TIE_1, HIT, HIT, HIT, ~HIT, HIT, ~CRIT, MIN_DMG, HIT,
            } else if (!desyncs) .{
                HIT, TIE_1, HIT, HIT,
                HIT, ~CRIT, MIN_DMG, ~HIT,
                ~CRIT, MIN_DMG, HIT, HIT,
            } else .{
                HIT, TIE_1, HIT, HIT,
                HIT, ~CRIT, MIN_DMG, ~HIT,
            }
        // zig fmt: on
        ).init(
            &.{
                .{ .species = .Ditto, .level = 34, .moves = &.{.Transform} },
                .{ .species = .Koffing, .moves = &.{.Explosion} },
            },
            &.{.{ .species = .Spearow, .level = 23, .moves = &.{ .Growl, .Leer, .MirrorMove } }},
        );
        defer t.deinit();

        t.actual.p1.get(1).pp[0] = 1;
        try t.start();

        var n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqualSlices(Choice, &[_]Choice{ swtch(2), move(1) }, choices[0..n]);

        try t.log.expected.move(.{ P1.ident(1), Move.Transform, P2.ident(1) });
        try t.log.expected.transform(.{ P1.ident(1), P2.ident(1) });
        try t.log.expected.move(.{ P2.ident(1), Move.Growl, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Attack, -1 });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(255, 256);

        try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.Growl, P2.ident(1), Move.MirrorMove });
        try t.log.expected.boost(.{ P2.ident(1), .Attack, -1 });
        try t.log.expected.move(.{ P2.ident(1), Move.Growl, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Attack, -1 });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(3), move(1)));
        try t.expectProbability(65025, 131072); // (1/2) * (255/256) ** 2

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.move(.{ P2.ident(1), Move.Growl, P1.ident(2) });
        try t.log.expected.boost(.{ P1.ident(2), .Attack, -1 });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(swtch(2), move(1)));
        try t.expectProbability(255, 256);

        try t.log.expected.move(.{ P1.ident(2), Move.Explosion, P2.ident(1) });
        try t.log.expected.lastmiss(.{});
        try t.log.expected.miss(.{P1.ident(2)});
        t.expected.p1.get(2).hp = 0;
        try t.log.expected.faint(.{ P1.ident(2), true });

        try expectEqual(Result{ .p1 = .Switch, .p2 = .Pass }, try t.update(move(1), move(1)));
        try t.expectProbability(1, 256);

        try t.log.expected.switched(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1) });
        try t.log.expected.turn(.{5});

        try expectEqual(Result.Default, try t.update(swtch(2), .{}));
        try t.expectProbability(1, 1);

        n = t.battle.actual.choices(.P1, .Move, &choices);
        try expectEqual(@intFromBool(!desyncs), n);
        if (!desyncs) {
            try t.log.expected.move(.{ P1.ident(1), Move.Struggle, P2.ident(1) });
            t.expected.p2.get(1).hp -= 34;
            try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
            t.expected.p1.get(1).hp -= 17;
            try t.log.expected.damage(.{
                P1.ident(1),
                t.expected.p1.get(1),
                t.set(.P1, 1),
                .Recoil,
            });
            try t.log.expected.move(.{ P2.ident(1), Move.Growl, P1.ident(1) });
            try t.log.expected.boost(.{ P1.ident(1), .Attack, -1 });
            try t.log.expected.turn(.{6});

            try expectEqualSlices(Choice, &[_]Choice{move(0)}, choices[0..n]);
            try expectEqual(Result.Default, try t.update(move(0), move(1)));
            try t.expectProbability(628575, 27262976); // (255/256) ** 2 * (232/256) * (1/39)
        }

        try t.verify();
    }
    // Disable softlock
    {
        var t = Test((if (showdown)
            .{ HIT, TIE_1, HIT, HIT, TIE_1, HIT }
        else if (!desyncs)
            .{ HIT, TIE_1, HIT, HIT, HIT, 0 }
        else
            .{ HIT, TIE_1, HIT, HIT, HIT })).init(
            &.{
                .{ .species = .Ditto, .level = 34, .moves = &.{.Transform} },
                .{ .species = .Koffing, .moves = &.{.Explosion} },
            },
            &.{
                .{ .species = .Spearow, .level = 23, .moves = &.{ .Growl, .Leer, .MirrorMove } },
                .{ .species = .Drowzee, .level = 23, .moves = &.{.Disable} },
            },
        );
        defer t.deinit();

        t.actual.p1.get(1).pp[0] = 1;
        try t.start();

        try t.log.expected.move(.{ P1.ident(1), Move.Transform, P2.ident(1) });
        try t.log.expected.transform(.{ P1.ident(1), P2.ident(1) });
        try t.log.expected.move(.{ P2.ident(1), Move.Growl, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Attack, -1 });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(255, 256);

        try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.Growl, P2.ident(1), Move.MirrorMove });
        try t.log.expected.boost(.{ P2.ident(1), .Attack, -1 });
        try t.log.expected.move(.{ P2.ident(1), Move.Growl, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Attack, -1 });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(3), move(1)));
        try t.expectProbability(65025, 131072); // (1/2) * (255/256) ** 2

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(swtch(2), swtch(2)));
        try t.expectProbability(1, if (showdown) 2 else 1);

        try t.log.expected.switched(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1) });
        try t.log.expected.move(.{ P2.ident(2), Move.Disable, P1.ident(1) });
        if (!desyncs) {
            try t.log.expected.fail(.{ P1.ident(1), .None });
            try t.log.expected.turn(.{5});
        }

        const result = if (!desyncs) Result.Default else Result.Error;
        try expectEqual(result, try t.update(swtch(2), move(1)));
        try t.expectProbability(35, 64); // (140/256)

        try t.verify();
    }
    // Disable ignores empty move slots with non-zero PP when another move still has PP
    {
        const DISABLE_DURATION_5 = comptime ranged(5, 9 - 1) - 1;
        var t = Test(if (showdown)
            .{ HIT, TIE_1, HIT, HIT, TIE_1, HIT, MAX, DISABLE_DURATION_5 }
        else
            .{ HIT, TIE_1, HIT, HIT, HIT, 2, 0, DISABLE_DURATION_5 }).init(
            &.{
                .{ .species = .Ditto, .level = 34, .moves = &.{.Transform} },
                .{ .species = .Koffing, .moves = &.{.Explosion} },
            },
            &.{
                .{ .species = .Spearow, .level = 23, .moves = &.{ .Growl, .Leer, .MirrorMove } },
                .{ .species = .Drowzee, .level = 23, .moves = &.{.Disable} },
            },
        );
        defer t.deinit();

        t.actual.p1.get(1).pp[0] = 2;
        try t.start();

        try t.log.expected.move(.{ P1.ident(1), Move.Transform, P2.ident(1) });
        try t.log.expected.transform(.{ P1.ident(1), P2.ident(1) });
        try t.log.expected.move(.{ P2.ident(1), Move.Growl, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Attack, -1 });
        try t.log.expected.turn(.{2});

        try expectEqual(Result.Default, try t.update(move(1), move(1)));
        try t.expectProbability(255, 256);

        try t.log.expected.move(.{ P1.ident(1), Move.MirrorMove, P1.ident(1) });
        try t.log.expected.move(.{ P1.ident(1), Move.Growl, P2.ident(1), Move.MirrorMove });
        try t.log.expected.boost(.{ P2.ident(1), .Attack, -1 });
        try t.log.expected.move(.{ P2.ident(1), Move.Growl, P1.ident(1) });
        try t.log.expected.boost(.{ P1.ident(1), .Attack, -1 });
        try t.log.expected.turn(.{3});

        try expectEqual(Result.Default, try t.update(move(3), move(1)));
        try t.expectProbability(65025, 131072); // (1/2) * (255/256) ** 2

        try t.log.expected.switched(.{ P1.ident(2), t.expected.p1.get(2), t.set(.P1, 2) });
        try t.log.expected.switched(.{ P2.ident(2), t.expected.p2.get(2), t.set(.P2, 2) });
        try t.log.expected.turn(.{4});

        try expectEqual(Result.Default, try t.update(swtch(2), swtch(2)));
        try t.expectProbability(1, if (showdown) 2 else 1);

        // Slot 1 (Transform, 1 PP) is the only valid move even though slot 3 (.None) has 1 PP
        try t.log.expected.switched(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1) });
        try t.log.expected.move(.{ P2.ident(2), Move.Disable, P1.ident(1) });
        try t.log.expected.start(.{ P1.ident(1), .Disable, Move.Transform });
        try t.log.expected.turn(.{5});

        try expectEqual(Result.Default, try t.update(swtch(2), move(1)));
        try t.expectProbability(35, 64); // (140/256) * (1/1)

        try t.verify();
    }
}

// Miscellaneous

test "MIN_CHANCE" {
    const PAR = Status.init(.PAR);
    const PAR_CAN = MAX;
    const CFZ_5 = if (showdown) MAX else 3;
    const CFZ_CAN = if (showdown) comptime ranged(128, 256) - 1 else MIN;
    const NO_FLINCH = comptime ranged(77, 256);
    const rollingKick = comptime metronome(.RollingKick);

    var t = Test(if (showdown)
        .{ TIE_1, PAR_CAN, HIT, CFZ_5, CFZ_CAN, PAR_CAN, HIT, CFZ_5, TIE_1 } ++
            util.repeat(.{ CFZ_CAN, PAR_CAN, rollingKick, HIT, ~CRIT, MIN_DMG, NO_FLINCH }, 2)
    else
        .{ TIE_1, PAR_CAN, HIT, CFZ_5, CFZ_CAN, PAR_CAN, HIT, CFZ_5, TIE_1 } ++
            util.repeat(.{
                CFZ_CAN, PAR_CAN, rollingKick, ~CRIT, MIN_DMG, HIT, NO_FLINCH,
            }, 2)).init(
        &.{.{ .species = .Hitmonlee, .status = PAR, .moves = &.{ .ConfuseRay, .Metronome } }},
        &.{.{ .species = .Hitmonlee, .status = PAR, .moves = &.{ .ConfuseRay, .Metronome } }},
    );
    defer t.deinit();

    try t.log.expected.move(.{ P1.ident(1), Move.ConfuseRay, P2.ident(1) });
    try t.log.expected.start(.{ P2.ident(1), .Confusion });
    try t.log.expected.activate(.{ P2.ident(1), .Confusion });
    try t.log.expected.move(.{ P2.ident(1), Move.ConfuseRay, P1.ident(1) });
    try t.log.expected.start(.{ P1.ident(1), .Confusion });
    try t.log.expected.turn(.{2});

    try expectEqual(Result.Default, try t.update(move(1), move(1)));
    // (1/2) * (193/256) * (255/256) * (1/2) * (193/256) * (255/256)
    try t.expectProbability(2422116225, 17179869184);

    try t.log.expected.activate(.{ P1.ident(1), .Confusion });
    try t.log.expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
    try t.log.expected.move(.{ P1.ident(1), Move.RollingKick, P2.ident(1), Move.Metronome });
    t.expected.p2.get(1).hp -= 108;
    try t.log.expected.damage(.{ P2.ident(1), t.expected.p2.get(1), t.set(.P2, 1), .None });
    try t.log.expected.activate(.{ P2.ident(1), .Confusion });
    try t.log.expected.move(.{ P2.ident(1), Move.Metronome, P2.ident(1) });
    try t.log.expected.move(.{ P2.ident(1), Move.RollingKick, P1.ident(1), Move.Metronome });
    t.expected.p1.get(1).hp -= 108;
    try t.log.expected.damage(.{ P1.ident(1), t.expected.p1.get(1), t.set(.P1, 1), .None });
    try t.log.expected.turn(.{3});

    try expectEqual(Result.Default, try t.update(move(2), move(2)));
    // (1/2) * ((1/2) * (193/256) * (1/163) * (216/256) * (213/256) * (1/39) * (179/256)) ** 2 *
    // (3/4)
    try t.expectProbability(13157887245320403, 41414425408375876996825088);

    try t.verify();
}

test "RNG overrides" {
    var expected_buf: [data.MAX_LOGS]u8 = undefined;
    var actual_buf: [data.MAX_LOGS]u8 = undefined;

    var expected_writer: Writer = .{ .buffer = &expected_buf };
    var actual_writer: Writer = .{ .buffer = &actual_buf };

    const expected: FixedLog = .{ .writer = &expected_writer };
    const actual: FixedLog = .{ .writer = &actual_writer };

    var options = pkmn.battle.options(actual, chance.NULL, calc.NULL);

    // Full
    {
        const Random = extern struct {
            state: u8 = 0,

            pub fn speedTie(_: @This()) bool {
                return true;
            }

            pub fn criticalHit(_: @This(), _: Player, _: u8) bool {
                return false;
            }

            pub fn damage(_: @This(), _: Player) u8 {
                return 239;
            }

            pub fn hit(_: @This(), _: Player, _: anytype) bool {
                return true;
            }

            pub fn confused(_: @This(), _: Player) bool {
                return false;
            }

            pub fn paralyzed(_: @This(), _: Player) bool {
                return false;
            }

            pub fn secondaryChance(_: @This(), _: Player, _: u8) bool {
                return true;
            }

            pub fn metronome(random: @This(), player: Player) Move {
                if (random.state == 0) {
                    return if (player == .P1) Move.Psybeam else Move.Sludge;
                } else {
                    return if (player == .P1) Move.Psychic else Move.Thrash;
                }
            }

            pub fn psywave(_: @This(), _: Player) u8 {
                return 1;
            }

            pub fn sleepDuration(_: @This(), _: Player) u3 {
                return 1;
            }

            pub fn disableDuration(_: @This(), _: Player) u4 {
                return 1;
            }

            pub fn confusionDuration(_: @This(), _: Player) u3 {
                return 2;
            }

            pub fn attackingDuration(_: @This(), _: Player) u3 {
                return 3;
            }

            pub fn distribution(_: @This(), _: Player) u3 {
                return 2;
            }

            pub fn moveSlot(_: @This(), _: Player, _: []data.MoveSlot, _: u4) u4 {
                return 2;
            }

            pub fn advance(_: @This(), _: usize) void {}
        };

        var battle = Battle.from(
            Random{},
            helpers.Side.init(&.{.{
                .species = .Chansey,
                .moves = &.{ .Spore, .Metronome, .ThunderShock, .Disable },
            }}),
            helpers.Side.init(&.{.{
                .species = .Chansey,
                .moves = &.{ .Metronome, .Psywave, .Barrage },
            }}),
        );

        try expectEqual(Result.Default, try battle.update(.{}, .{}, &NULL));

        var copy = battle;
        var p1 = copy.side(.P1);
        var p2 = copy.side(.P2);
        const t1 = copy.team(.P1);
        const t2 = copy.team(.P2);

        try expectEqual(Result.Default, try battle.update(move(1), move(1), &options));

        try expected.move(.{ P1.ident(1), Move.Spore, P2.ident(1) });
        p2.get(1).status = Status.slp(1);
        try expected.status(.{ P2.ident(1), p2.get(1).status, .From, Move.Spore });
        try expected.curestatus(.{ P2.ident(1), p2.get(1).status, .Message });
        p2.get(1).status = 0;
        try expected.turn(.{2});

        try expectLog(expected_buf[0..expected_writer.pos], actual_buf[0..actual_writer.pos]);
        expected_writer.reset();
        actual_writer.reset();

        try expectEqual(Result.Default, try battle.update(move(2), move(1), &options));

        try expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
        try expected.move(.{ P1.ident(1), Move.Psybeam, P2.ident(1), Move.Metronome });
        p2.get(1).hp -= 52;
        try expected.damage(.{ P2.ident(1), p2.get(1), t2.get(p2, 1), .None });
        try expected.start(.{ P2.ident(1), .Confusion });
        try expected.activate(.{ P2.ident(1), .Confusion });
        try expected.move(.{ P2.ident(1), Move.Metronome, P2.ident(1) });
        try expected.move(.{ P2.ident(1), Move.Sludge, P1.ident(1), Move.Metronome });
        p1.get(1).hp -= 52;
        try expected.damage(.{ P1.ident(1), p1.get(1), t1.get(p1, 1), .None });
        p1.get(1).status = Status.init(.PSN);
        try expected.status(.{ P1.ident(1), p1.get(1).status, .None });
        try expected.turn(.{3});

        try expectLog(expected_buf[0..expected_writer.pos], actual_buf[0..actual_writer.pos]);
        expected_writer.reset();
        actual_writer.reset();

        battle.state.rng.state += 1;
        try expectEqual(Result.Default, try battle.update(move(3), move(2), &options));

        try expected.move(.{ P1.ident(1), Move.ThunderShock, P2.ident(1) });
        p2.get(1).hp -= 32;
        try expected.damage(.{ P2.ident(1), p2.get(1), t2.get(p2, 1), .None });
        p2.get(1).status = Status.init(.PAR);
        try expected.status(.{ P2.ident(1), p2.get(1).status, .None });
        p1.get(1).hp -= 43;
        try expected.damage(.{ P1.ident(1), p1.get(1), t1.get(p1, 1), .Poison });
        try expected.end(.{ P2.ident(1), .Confusion });
        try expected.move(.{ P2.ident(1), Move.Psywave, P1.ident(1) });
        p1.get(1).hp -= 1;
        try expected.damage(.{ P1.ident(1), p1.get(1), t1.get(p1, 1), .None });
        try expected.turn(.{4});

        try expectLog(expected_buf[0..expected_writer.pos], actual_buf[0..actual_writer.pos]);
        expected_writer.reset();
        actual_writer.reset();

        try expectEqual(Result.Default, try battle.update(move(4), move(3), &options));

        try expected.move(.{ P1.ident(1), Move.Disable, P2.ident(1) });
        try expected.start(.{ P2.ident(1), .Disable, Move.Psywave });
        p1.get(1).hp -= 43;
        try expected.damage(.{ P1.ident(1), p1.get(1), t1.get(p1, 1), .Poison });
        try expected.end(.{ P2.ident(1), .Disable });
        try expected.move(.{ P2.ident(1), Move.Barrage, P1.ident(1) });
        p1.get(1).hp -= 19;
        try expected.damage(.{ P1.ident(1), p1.get(1), t1.get(p1, 1), .None });
        p1.get(1).hp -= 19;
        try expected.damage(.{ P1.ident(1), p1.get(1), t1.get(p1, 1), .None });
        try expected.hitcount(.{ P1.ident(1), 2 });
        try expected.turn(.{5});

        try expectLog(expected_buf[0..expected_writer.pos], actual_buf[0..actual_writer.pos]);
        expected_writer.reset();
        actual_writer.reset();

        try expectEqual(Result.Default, try battle.update(move(2), move(1), &options));

        try expected.move(.{ P1.ident(1), Move.Metronome, P1.ident(1) });
        try expected.move(.{ P1.ident(1), Move.Psychic, P2.ident(1), Move.Metronome });
        p2.get(1).hp -= 72;
        try expected.damage(.{ P2.ident(1), p2.get(1), t2.get(p2, 1), .None });
        try expected.boost(.{ P2.ident(1), .SpecialAttack, -1 });
        try expected.boost(.{ P2.ident(1), .SpecialDefense, -1 });
        p1.get(1).hp -= 43;
        try expected.damage(.{ P1.ident(1), p1.get(1), t1.get(p1, 1), .Poison });
        try expected.move(.{ P2.ident(1), Move.Metronome, P2.ident(1) });
        try expected.move(.{ P2.ident(1), Move.Thrash, P1.ident(1), Move.Metronome });
        p1.get(1).hp -= 107;
        try expected.damage(.{ P1.ident(1), p1.get(1), t1.get(p1, 1), .None });
        try expected.turn(.{6});

        try expectLog(expected_buf[0..expected_writer.pos], actual_buf[0..actual_writer.pos]);
        expected_writer.reset();
        actual_writer.reset();

        try expectEqual(p1.get(1).hp, battle.side(.P1).pokemon[0].hp);
        try expectEqual(p2.get(1).hp, battle.side(.P2).pokemon[0].hp);
    }
    // Partial
    if (showdown) {
        const Random = extern struct {
            rng: rng.PSRNG,

            pub fn damage(_: @This(), _: Player) u8 {
                return 217;
            }

            pub fn advance(self: *@This(), n: usize) void {
                self.rng.advance(n);
            }

            pub fn range(self: *@This(), comptime T: type, from: T, to: rng.PSRNG.Bound(T)) T {
                return self.rng.range(T, from, to);
            }

            pub fn chance(
                self: *@This(),
                comptime T: type,
                numerator: T,
                denominator: rng.PSRNG.Bound(T),
            ) bool {
                return self.rng.chance(T, numerator, denominator);
            }

            pub fn next(_: @This()) u8 {
                // TODO: ziglang/zig analysis issue...
                unreachable;
            }
        };

        var battle = Battle.from(
            Random{ .rng = rng.PSRNG.init(0x12345678) },
            helpers.Side.init(&.{.{
                .species = .Zapdos,
                .moves = &.{.Thunder},
            }}),
            helpers.Side.init(&.{.{
                .species = .Tauros,
                .moves = &.{.BodySlam},
            }}),
        );

        try expectEqual(Result.Default, try battle.update(.{}, .{}, &NULL));

        var copy = battle;
        var p1 = copy.side(.P1);
        var p2 = copy.side(.P2);
        const t1 = copy.team(.P1);
        const t2 = copy.team(.P2);

        try expectEqual(Result.Default, try battle.update(move(1), move(1), &options));

        try expected.move(.{ P2.ident(1), Move.BodySlam, P1.ident(1) });
        p1.get(1).hp -= 102;
        try expected.damage(.{ P1.ident(1), p1.get(1), t1.get(p1, 1), .None });
        p1.get(1).status = Status.init(.PAR);
        try expected.status(.{ P1.ident(1), p1.get(1).status, .None });
        try expected.move(.{ P1.ident(1), Move.Thunder, P2.ident(1) });
        p2.get(1).hp -= 191;
        try expected.damage(.{ P2.ident(1), p2.get(1), t2.get(p2, 1), .None });
        try expected.turn(.{2});

        try expectLog(expected_buf[0..expected_writer.pos], actual_buf[0..actual_writer.pos]);
        expected_writer.reset();
        actual_writer.reset();

        try expectEqual(p1.get(1).hp, battle.side(.P1).pokemon[0].hp);
        try expectEqual(p2.get(1).hp, battle.side(.P2).pokemon[0].hp);
    }
}

test "transitions" {
    if (!pkmn.options.calc or !pkmn.options.chance) return error.SkipZigTest;

    const seed = std.testing.random_seed;
    const allocator = std.testing.allocator;

    var discarding: std.Io.Writer.Discarding = .init(&.{});
    const drop = &discarding.writer;
    // DEBUG
    // var stderr = std.Io.File.stderr().writer(std.testing.io, &.{});
    // const writer = &stderr.interface;
    {
        var battle = Battle.init(
            seed,
            &.{.{
                .species = .Charmander,
                .hp = 5,
                .level = 5,
                .stats = .{},
                .moves = &.{.Scratch},
            }},
            &.{.{
                .species = .Squirtle,
                .hp = 4,
                .level = 5,
                .stats = .{},
                .moves = &.{.Tackle},
            }},
        );
        try expectEqual(Result.Default, try battle.update(.{}, .{}, &data.NULL));
        _ = try calc.transitions(
            battle.state,
            &battle.teams,
            move(1),
            move(1),
            allocator,
            null,
            drop,
            .{
                .durations = Durations{},
                .seed = seed,
                .cap = true,
            },
        );
    }
    if (!pkmn.options.miss) {
        var battle = Battle.init(
            seed,
            &.{.{
                .species = .Charmander,
                .hp = 5,
                .level = 5,
                .stats = .{},
                .moves = &.{.Scratch},
            }},
            &.{.{
                .species = .Charmander,
                .hp = 5,
                .level = 5,
                .stats = .{},
                .moves = &.{.SandAttack},
            }},
        );
        try expectEqual(Result.Default, try battle.update(.{}, .{}, &data.NULL));
        _ = try calc.transitions(
            battle.state,
            &battle.teams,
            move(1),
            move(1),
            allocator,
            null,
            drop,
            .{
                .durations = Durations{},
                .seed = seed,
                .cap = true,
            },
        );
    }
    // Multi-hit vs Substitute where high rolls break on hit 1 (skipping multi_hit) while low rolls
    // break on hit 2+ and damage or KO the target directly
    {
        var battle = Battle.init(
            seed,
            &.{.{ .species = .Kangaskhan, .moves = &.{.CometPunch} }},
            &.{.{ .species = .Diglett, .hp = 40, .moves = &.{.Splash} }},
        );
        try expectEqual(Result.Default, try battle.update(.{}, .{}, &data.NULL));
        battle.side(.P2).active.volatiles.Substitute = true;
        battle.side(.P2).active.volatiles.substitute = 43;
        _ = try calc.transitions(
            battle.state,
            &battle.teams,
            move(1),
            move(1),
            allocator,
            null,
            drop,
            .{
                .durations = Durations{},
                .seed = seed,
                .cap = true,
            },
        );
    }
    // Re-applying sleep on the turn a target wakes up (without a hit roll when !options.miss)
    {
        var battle = Battle.init(
            seed,
            &.{.{ .species = .Magneton, .moves = &.{.Spore} }},
            &.{.{ .species = .Electrode, .status = Status.slp(1), .moves = &.{.Splash} }},
        );
        try expectEqual(Result.Default, try battle.update(.{}, .{}, &data.NULL));
        var d: Durations = .{};
        d.p2.sleeps = chance.Sleeps.set(0, 0, 5);
        _ = try calc.transitions(
            battle.state,
            &battle.teams,
            move(1),
            move(@intFromBool(showdown)),
            allocator,
            null,
            drop,
            .{ .durations = d, .seed = seed, .cap = true },
        );
    }
    // Re-applying confusion on the turn a target snaps out (without a hit roll when !options.miss)
    {
        var battle = Battle.init(
            seed,
            &.{.{ .species = .Magneton, .moves = &.{.ConfuseRay} }},
            &.{.{ .species = .Electrode, .moves = &.{.Splash} }},
        );
        try expectEqual(Result.Default, try battle.update(.{}, .{}, &data.NULL));
        battle.side(.P2).active.volatiles.Confusion = true;
        battle.side(.P2).active.volatiles.confusion = 1;
        var d: Durations = .{};
        d.p2.confusion = 4;
        _ = try calc.transitions(
            battle.state,
            &battle.teams,
            move(1),
            move(1),
            allocator,
            null,
            drop,
            .{ .durations = d, .seed = seed, .cap = true },
        );
    }
    // Thrashing ending on the turn confusion snaps out (including when !options.overwrite)
    {
        var battle = Battle.init(
            seed,
            &.{.{ .species = .Electrode, .moves = &.{.Splash} }},
            &.{.{ .species = .Dragonair, .moves = &.{.PetalDance} }},
        );
        try expectEqual(Result.Default, try battle.update(.{}, .{}, &data.NULL));
        const p2 = battle.side(.P2);
        p2.last_selected_move = .PetalDance;
        p2.active.volatiles.Thrashing = true;
        p2.active.volatiles.attacks = 1;
        p2.active.volatiles.Confusion = true;
        p2.active.volatiles.confusion = 1;
        var d: Durations = .{};
        d.p2.confusion = 4;
        d.p2.attacking = 3;
        _ = try calc.transitions(
            battle.state,
            &battle.teams,
            move(1),
            move(@intFromBool(showdown)),
            allocator,
            null,
            drop,
            .{ .durations = d, .seed = seed, .cap = true },
        );
    }
    // Metronome returns null even when discovered on a later frontier branch (deferred past probe)
    {
        var checked_immediate = false;
        var checked_deferred = false;
        for (0..256) |s| {
            var battle = Battle.init(
                s,
                &.{.{ .species = .Clefable, .status = Status.init(.PAR), .moves = &.{.Metronome} }},
                &.{.{ .species = .Slowpoke, .moves = &.{.Splash} }},
            );
            try expectEqual(Result.Default, try battle.update(.{}, .{}, &data.NULL));

            var probe = battle.state;
            var opts = pkmn.battle.options(
                protocol.NULL,
                Chance(Rational(u128)){ .probability = .{} },
                Calc{},
            );
            _ = try probe.update(&battle.teams, move(1), .{}, &opts);
            const par = opts.chance.actions.p1.paralyzed == .true;
            if ((par and checked_deferred) or (!par and checked_immediate)) continue;

            const stats = try calc.transitions(
                battle.state,
                &battle.teams,
                move(1),
                .{},
                allocator,
                null,
                drop,
                .{ .durations = Durations{}, .cap = true },
            );
            try expectEqual(null, stats);
            if (par) checked_deferred = true else checked_immediate = true;
            if (checked_immediate and checked_deferred) break;
        }
        try expect(checked_immediate and checked_deferred);
    }
}

test "calc.update (Mirror Move Metronome)" {
    if (!pkmn.options.calc or !pkmn.options.chance) return error.SkipZigTest;

    const Random = extern struct {
        i: u8 = 0,

        pub fn metronome(self: *@This(), _: Player) Move {
            defer self.i += 1;
            return if (self.i == 0) .MirrorMove else .Splash;
        }

        pub fn advance(_: @This(), _: usize) void {}
        pub fn next(_: @This()) u8 {
            unreachable;
        }
        pub fn range(_: @This(), comptime T: type, _: T, _: anytype) T {
            unreachable;
        }
        pub fn chance(_: @This(), comptime T: type, _: T, _: anytype) bool {
            unreachable;
        }
    };

    var battle = Battle.from(
        Random{},
        helpers.Side.init(&.{.{ .species = .Clefable, .moves = &.{.MirrorMove} }}),
        helpers.Side.init(&.{.{ .species = .Slowpoke, .moves = &.{.Splash} }}),
    );
    try expectEqual(Result.Default, try battle.update(.{}, .{}, &data.NULL));
    battle.side(.P1).active.volatiles.Transform = true;
    battle.side(.P1).active.volatiles.transform = battle.active(.P2).int();
    battle.side(.P2).last_used_move = .Metronome;
    const before = battle.side(.P1).pokemon[0].pp[0];

    var opts = pkmn.battle.options(
        protocol.NULL,
        Chance(Rational(u128)){ .probability = .{} },
        calc.NULL,
    );
    var discarding: std.Io.Writer.Discarding = .init(&.{});
    const res = try calc.update(
        &battle,
        move(1),
        .{},
        &opts,
        std.testing.allocator,
        null,
        &discarding.writer,
        false,
    );
    try expectEqual(Result.Default, res);
    try expectEqual(3, opts.chance.actions.p1.pp);
    try expectEqual(
        if (showdown) (before +% 4) & PP.MASK else before +% 4,
        battle.side(.P1).pokemon[0].pp[0],
    );
}

fn Test(comptime rolls: anytype) type {
    return struct {
        const Self = @This();

        battle: struct {
            expected: [2]data.Side,
            actual: data.Battle(rng.FixedRNG(1, rolls.len)),
        },
        writer: struct {
            expected: std.Io.Writer.Allocating,
            actual: std.Io.Writer.Allocating,
        },
        log: struct {
            expected: Log(*std.Io.Writer),
            actual: Log(*std.Io.Writer),
        },

        expected: struct {
            p1: *data.Side,
            p2: *data.Side,
        },
        actual: struct {
            p1: *data.Side,
            p2: *data.Side,
        },

        options: pkmn.battle.Options(Log(*std.Io.Writer), Chance(Rational(u128)), Calc),
        offset: usize,

        pub fn init(pokemon1: []const Pokemon, pokemon2: []const Pokemon) *Self {
            var t = std.testing.allocator.create(Self) catch unreachable;

            t.battle.actual = Battle.fixed(rolls, pokemon1, pokemon2);
            t.battle.expected = t.battle.actual.state.sides;
            t.writer.expected = .init(std.testing.allocator);
            t.writer.actual = .init(std.testing.allocator);
            t.log.expected = .{ .writer = &t.writer.expected.writer };
            t.log.actual = .{ .writer = &t.writer.actual.writer };

            t.expected.p1 = &t.battle.expected[0];
            t.expected.p2 = &t.battle.expected[1];
            t.actual.p1 = t.battle.actual.side(.P1);
            t.actual.p2 = t.battle.actual.side(.P2);

            t.options = .{
                .log = t.log.actual,
                .chance = .{
                    .probability = .{},
                    .durations = helpers.durations(&t.battle.actual),
                },
                .calc = .{},
            };
            t.offset = 0;

            return t;
        }

        pub fn deinit(self: *Self) void {
            self.writer.expected.deinit();
            self.writer.actual.deinit();
            std.testing.allocator.destroy(self);
        }

        // Teams are immutable, so looking up sets through `expected`'s un-reordered side is safe
        // for `expected` log entries (which always use original 1-based ident slots). Use
        // `battle.actual.team(player).get(actual.p1, slot)` for post-switch `actual` slots.
        pub fn set(self: *const Self, player: Player, slot: u8) *const data.Set {
            return self.battle.actual.team(player).get(
                &self.battle.expected[@backingInt(player)],
                slot,
            );
        }

        pub fn start(self: *Self) !void {
            var expected_buf: [22]u8 = undefined;
            var actual_buf: [22]u8 = undefined;

            var expected_writer: Writer = .{ .buffer = &expected_buf };
            var actual_writer: Writer = .{ .buffer = &actual_buf };

            const expected: FixedLog = .{ .writer = &expected_writer };
            const actual: FixedLog = .{ .writer = &actual_writer };

            try expected.switched(.{ P1.ident(1), self.actual.p1.get(1), self.set(.P1, 1) });
            try expected.switched(.{ P2.ident(1), self.actual.p2.get(1), self.set(.P2, 1) });
            try expected.turn(.{1});

            var options =
                pkmn.battle.options(actual, Chance(Rational(u64)){ .probability = .{} }, Calc{});
            try expectEqual(Result.Default, try self.battle.actual.update(.{}, .{}, &options));
            try expectLog(&expected_buf, &actual_buf);
            if (!pkmn.options.chance) {
                try expectEqual(Rational(u64){ .p = 1, .q = 1 }, options.chance.probability);
            }
        }

        pub fn update(self: *Self, c1: Choice, c2: Choice) !Result {
            if (self.battle.actual.state.turn == 0) try self.start();

            const allocator = std.testing.allocator;
            var discarding: std.Io.Writer.Discarding = .init(&.{});
            const drop = &discarding.writer;
            // DEBUG
            // var stderr = std.Io.File.stderr().writer(std.testing.io, &.{});
            // const writer = &stderr.interface;
            // TODO: pass true to compute transitions
            const result = calc.update(
                &self.battle.actual,
                c1,
                c2,
                &self.options,
                allocator,
                null,
                drop,
                false,
            );

            try self.validate();
            return result;
        }

        pub fn expectProbability(self: *Self, p: u128, q: u128) !void {
            if (!pkmn.options.chance or !pkmn.options.miss) return;

            self.options.chance.probability.reduce();
            const r = self.options.chance.probability;
            // DEBUG(r);
            if (r.p != p or r.q != q) {
                print("expected {d}/{d}, found {f}\n", .{ p, q, r });
                return error.TestExpectedEqual;
            }
        }

        pub fn verify(self: *Self) !void {
            try self.validate();
            try expect(self.battle.actual.state.rng.exhausted());
        }

        fn validate(self: *Self) !void {
            if (log) {
                try protocol.expectLog(
                    data,
                    self.writer.expected.written(),
                    self.writer.actual.written(),
                    self.offset,
                );
                self.offset = self.writer.expected.written().len;
            }
            for (self.expected.p1.pokemon, 0..) |p, i| {
                try expectEqual(p.hp, self.actual.p1.pokemon[i].hp);
            }
            for (self.expected.p2.pokemon, 0..) |p, i| {
                try expectEqual(p.hp, self.actual.p2.pokemon[i].hp);
            }
        }
    };
}

fn expectLog(expected: []const u8, actual: []const u8) !void {
    return protocol.expectLog(data, expected, actual, 0);
}

fn metronome(comptime m: Move) U {
    const param = @backingInt(m);
    if (!showdown) return param;
    const range: u64 = @backingInt(Move.Struggle) - 2;
    const offset: u2 = if (param < @backingInt(Move.Metronome) - 1) 1 else 2;
    return comptime ranged((param - offset) + 1, range) - 1;
}

comptime {
    _ = @import("calc.zig");
    _ = @import("chance.zig");
    _ = @import("data.zig");
    _ = @import("helpers.zig");
    _ = @import("mechanics.zig");
}
