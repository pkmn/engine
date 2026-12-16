const builtin = @import("builtin");
const pkmn = @import("pkmn");
const std = @import("std");

const gen1 = pkmn.gen1.helpers;

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);

    var err = std.Io.File.stderr().writer(init.io, &.{});
    if (args.len < 2) usageAndExit(&err.interface, args[0]);

    const gen = std.fmt.parseUnsigned(u8, args[1], 10) catch
        errorAndExit(&err.interface, "gen", args[1], args[0]);
    if (gen < 1 or gen > 9) errorAndExit(&err.interface, "gen", args[1], args[0]);
    const seed = if (args.len > 2) std.fmt.parseUnsigned(u64, args[2], 10) catch
        errorAndExit(&err.interface, "seed", args[2], args[0]) else null;

    var out = std.Io.File.stdout().writer(init.io, &.{});
    var w = &out.interface;

    var prng = if (seed) |s| pkmn.PSRNG.init(s) else null;
    const battle = switch (gen) {
        1 => if (prng) |*p| gen1.Battle.random(p, .{}) else GEN1,
        else => unreachable,
    };

    try w.writeStruct(battle, builtin.cpu.arch.endian());

    const serialized = std.mem.toBytes(battle);
    const deserialized = std.mem.bytesToValue(@TypeOf(battle), &serialized);
    try std.testing.expectEqual(battle, deserialized);
}

fn errorAndExit(err: *std.Io.Writer, msg: []const u8, arg: []const u8, cmd: []const u8) noreturn {
    err.print("Invalid {s}: {s}\n", .{ msg, arg }) catch {};
    usageAndExit(err, cmd);
}

fn usageAndExit(err: *std.Io.Writer, cmd: []const u8) noreturn {
    err.print("Usage: {s} <GEN> <SEED?>\n", .{cmd}) catch {};
    std.process.exit(1);
}

const GEN1: pkmn.gen1.Battle(pkmn.gen1.PRNG) = .{
    .teams = .{
        .p1 = .{ .sets = .{ .{
            .stats = .{ .hp = 233, .atk = 98, .def = 108, .spe = 128, .spc = 76 },
            .moves = .{ .SonicBoom, .Constrict, .Clamp, .HornDrill },
            .species = .Caterpie,
            .types = .{ .type1 = .Bug, .type2 = .Bug },
        }, .{
            .stats = .{ .hp = 217, .atk = 252, .def = 118, .spe = 186, .spc = 82 },
            .moves = .{ .Stomp, .PoisonSting, .Bite, .Bind },
            .species = .Hitmonlee,
            .types = .{ .type1 = .Fighting, .type2 = .Fighting },
        }, .{
            .stats = .{ .hp = 231, .atk = 134, .def = 168, .spe = 124, .spc = 138 },
            .moves = .{ .Flamethrower, .Disable, .SpikeCannon, .SuperFang },
            .species = .Squirtle,
            .types = .{ .type1 = .Water, .type2 = .Water },
        }, .{
            .stats = .{ .hp = 273, .atk = 158, .def = 178, .spe = 118, .spc = 188 },
            .moves = .{ .PinMissile, .Growl, .MirrorMove, .BoneClub },
            .species = .Porygon,
            .types = .{ .type1 = .Normal, .type2 = .Normal },
        }, .{
            .stats = .{ .hp = 335, .atk = 230, .def = 230, .spe = 230, .spc = 230 },
            .moves = .{ .TriAttack, .Kinesis, .JumpKick, .PoisonSting },
            .species = .Mew,
            .types = .{ .type1 = .Psychic, .type2 = .Psychic },
        }, .{
            .stats = .{ .hp = 462, .atk = 258, .def = 168, .spe = 98, .spc = 168 },
            .moves = .{ .SonicBoom, .PoisonPowder, .Bide, .Headbutt },
            .species = .Snorlax,
            .types = .{ .type1 = .Normal, .type2 = .Normal },
        } } },
        .p2 = .{ .sets = .{ .{
            .stats = .{ .hp = 281, .atk = 256, .def = 196, .spe = 246, .spc = 146 },
            .moves = .{ .Blizzard, .Bind, .DoubleEdge, .Strength },
            .species = .Scyther,
            .types = .{ .type1 = .Bug, .type2 = .Flying },
        }, .{
            .stats = .{ .hp = 289, .atk = 190, .def = 188, .spe = 238, .spc = 238 },
            .moves = .{ .HighJumpKick, .NightShade, .HyperFang, .TakeDown },
            .species = .Ninetales,
            .types = .{ .type1 = .Fire, .type2 = .Fire },
        }, .{
            .stats = .{ .hp = 277, .atk = 222, .def = 242, .spe = 152, .spc = 132 },
            .moves = .{ .ThunderWave, .FuryAttack, .StringShot, .WingAttack },
            .species = .Sandslash,
            .types = .{ .type1 = .Ground, .type2 = .Ground },
        }, .{
            .stats = .{ .hp = 261, .atk = 146, .def = 136, .spe = 126, .spc = 116 },
            .moves = .{ .DefenseCurl, .PoisonGas, .DrillPeck, .Thunderbolt },
            .species = .Venonat,
            .types = .{ .type1 = .Bug, .type2 = .Poison },
        }, .{
            .stats = .{ .hp = 233, .atk = 138, .def = 148, .spe = 98, .spc = 188 },
            .moves = .{ .SeismicToss, .DragonRage, .HornAttack, .FirePunch },
            .species = .Oddish,
            .types = .{ .type1 = .Grass, .type2 = .Poison },
        }, .{
            .stats = .{ .hp = 223, .atk = 140, .def = 106, .spe = 126, .spc = 106 },
            .moves = .{ .EggBomb, .VineWhip, .Struggle, .IcePunch },
            .species = .NidoranM,
            .types = .{ .type1 = .Poison, .type2 = .Poison },
        } } },
    },
    .state = .{
        .sides = .{ .{
            .active = .{
                .stats = .{ .hp = 233, .atk = 98, .def = 108, .spe = 128, .spc = 76 },
                .species = .Caterpie,
                .types = .{ .type1 = .Bug, .type2 = .Bug },
                .boosts = .init(.{ .spc = -2 }),
                .disabled = .Constrict,
                .volatiles = .{
                    .Thrashing = true,
                    .Confusion = true,
                    .Substitute = true,
                    .Toxic = true,
                    .LightScreen = true,
                    .attacks = 3,
                    .state = 235,
                    .substitute = 42,
                    .disable_duration = 4,
                    .disable_move = 2,
                    .confusion = 2,
                    .toxic = 4,
                },
                .moves = .{
                    .{ .id = .SonicBoom, .pp = 10 },
                    .{ .id = .Constrict, .pp = 24 },
                    .{ .id = .Clamp, .pp = 10 },
                    .{ .id = .HornDrill, .pp = 7 },
                },
            },
            .pokemon = .{
                .{ .hp = 208, .pp = .{ 10, 24, 10, 7 }, .status = 8 },
                .{ .hp = 68, .pp = .{ 9, 55, 22, 10 } },
                .{ .hp = 21, .pp = .{ 0, 2, 4, 0 }, .status = 133 },
                .{ .hp = 81, .pp = .{ 16, 40, 22, 4 } },
                .{ .hp = 114, .pp = .{ 9, 0, 15, 13 } },
                .{ .hp = 135, .pp = .{ 5, 3, 2, 8 }, .status = 2 },
            },
            .order = .{ 1, 3, 4, 2, 5, 6 },
            .last_selected_move = .JumpKick,
            .last_used_move = .SpikeCannon,
        }, .{
            .active = .{
                .stats = .{ .hp = 281, .atk = 134, .def = 168, .spe = 124, .spc = 138 },
                .species = .Squirtle,
                .types = .{ .type1 = .Water, .type2 = .Water },
                .volatiles = .{
                    .Bide = true,
                    .Toxic = true,
                    .Transform = true,
                    .attacks = 2,
                    .state = 100,
                    .transform = 0b0011,
                },
                .moves = .{
                    .{ .id = .Flamethrower, .pp = 5 },
                    .{ .id = .Disable, .pp = 5 },
                    .{ .id = .SpikeCannon, .pp = 5 },
                    .{ .id = .SuperFang, .pp = 5 },
                },
            },
            .pokemon = .{
                .{ .hp = 230, .pp = .{ 1, 26, 5, 9 }, .status = 8 },
                .{ .hp = 125, .pp = .{ 9, 5, 4, 26 } },
                .{ .hp = 23, .pp = .{ 1, 17, 52, 30 } },
                .{ .hp = 133, .pp = .{ 45, 39, 26, 22 } },
                .{ .hp = 193, .pp = .{ 11, 1, 6, 11 }, .status = 2 },
                .{ .hp = 130, .pp = .{ 6, 0, 5, 10 } },
            },
            .order = .{ 1, 2, 3, 4, 5, 6 },
            .last_selected_move = .DrillPeck,
            .last_used_move = .EggBomb,
        } },
        .turn = 609,
        .last_damage = 84,
        .last_moves = .{
            .{
                .index = 2,
                .counterable = true,
                .counter = false,
                .quick_attack = false,
                .overwritten = true,
            },
            .{
                .index = 1,
                .counterable = false,
                .counter = true,
                .quick_attack = true,
                .overwritten = false,
            },
        },
        .rng = .{ .src = if (pkmn.options.showdown) .{ .seed = 0x31415926 } else .{
            .seed = .{ 114, 155, 42, 78, 253, 19, 117, 37, 253 },
            .index = 7,
        } },
        .desyncs = if (pkmn.options.desyncs) .{ .{
            .active_pp = .{ 10, 24, 10, 7 },
            .party_pp = .{
                .{ 10, 24, 10, 7 },
                .{ 9, 55, 22, 10 },
                .{ 0, 2, 4, 0 },
                .{ 16, 40, 22, 4 },
                .{ 9, 0, 15, 13 },
                .{ 5, 3, 2, 8 },
            },
        }, .{
            .active_pp = .{ 5, 5, 5, 5 },
            .party_pp = .{
                .{ 1, 26, 5, 9 },
                .{ 9, 5, 4, 26 },
                .{ 1, 17, 52, 30 },
                .{ 45, 39, 26, 22 },
                .{ 11, 1, 6, 11 },
                .{ 6, 0, 5, 10 },
            },
        } } else .{},
    },
};
