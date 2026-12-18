const builtin = @import("builtin");
const pkmn = @import("pkmn");
const std = @import("std");

const assert = std.debug.assert;
const showdown = pkmn.options.showdown;

const GEN1_TEAMS = @embedFile("fixtures/teams/gen1ou.bin");

const LogState = if (pkmn.options.log) struct {
    buf: [pkmn.LOGS_SIZE]u8 = undefined,
    writer: pkmn.protocol.Writer = .{ .buffer = &.{} },

    fn init(self: *@This()) pkmn.protocol.FixedLog {
        self.writer = .{ .buffer = &self.buf };
        return .{ .writer = &self.writer };
    }

    fn consume(self: *@This()) void {
        std.mem.doNotOptimizeAway(&self.buf);
        std.mem.doNotOptimizeAway(self.writer.pos);
    }

    fn reset(self: *@This()) void {
        self.consume();
        self.writer.reset();
    }
} else struct {
    fn init(_: *@This()) @TypeOf(pkmn.protocol.NULL) {
        return pkmn.protocol.NULL;
    }

    fn consume(_: *@This()) void {}

    fn reset(_: *@This()) void {}
};

fn loadGen1Teams() [GEN1_TEAMS.len / @sizeOf(pkmn.gen1.Team)]pkmn.gen1.helpers.Side {
    comptime assert(GEN1_TEAMS.len > 0 and GEN1_TEAMS.len % @sizeOf(pkmn.gen1.Team) == 0);
    const n = GEN1_TEAMS.len / @sizeOf(pkmn.gen1.Team);
    var sides: [n]pkmn.gen1.helpers.Side = undefined;
    for (0..n) |t| {
        const off = t * @sizeOf(pkmn.gen1.Team);
        var team = std.mem.bytesToValue(
            pkmn.gen1.Team,
            GEN1_TEAMS[off..][0..@sizeOf(pkmn.gen1.Team)],
        );
        if (comptime builtin.cpu.arch.endian() == .big) {
            for (&team.sets) |*set| {
                std.mem.byteSwapAllFields(pkmn.gen1.Stats(u16), &set.stats);
            }
        }
        var out: pkmn.gen1.helpers.Side = .{ .team = team };
        for (team.sets, 0..) |set, i| {
            if (set.species == .None) break;
            out.side.pokemon[i].hp = set.stats.hp;
            for (set.moves, 0..) |m, j| {
                if (m == .None) break;
                const max_pp: u6 = @intCast(@min(pkmn.gen1.Move.pp(m) / 5 * 8, 61));
                out.side.pokemon[i].pp[j] = pkmn.gen1.PP.init(max_pp, 3);
            }
            out.side.order[i] = @as(u4, @intCast(i)) + 1;
        }
        sides[t] = out;
    }
    return sides;
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    var err = std.Io.File.stderr().writer(init.io, &.{});

    var random_teams = false;
    var pos: [3][]const u8 = undefined;
    var npos: usize = 0;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--random")) {
            random_teams = true;
        } else if (std.mem.eql(u8, a, "-h") or std.mem.eql(u8, a, "--help")) {
            usageAndExit(&err.interface, args[0], 0);
        } else if (a.len > 0 and a[0] == '-') {
            errorAndExit(&err.interface, "flag", a, args[0]);
        } else {
            if (npos >= pos.len) usageAndExit(&err.interface, args[0], 1);
            pos[npos] = a;
            npos += 1;
        }
    }
    if (npos < 2) usageAndExit(&err.interface, args[0], 1);

    const gen = std.fmt.parseUnsigned(u8, pos[0], 10) catch
        errorAndExit(&err.interface, "gen", pos[0], args[0]);
    if (gen < 1 or gen > 9) errorAndExit(&err.interface, "gen", pos[0], args[0]);

    var arg: []const u8 = pos[1];
    var warmup: ?usize = null;
    const index = std.mem.indexOfScalar(u8, arg, '/');
    if (index) |idx| {
        warmup = std.fmt.parseUnsigned(usize, arg[0..idx], 10) catch
            errorAndExit(&err.interface, "warmup", pos[1], args[0]);
        if (warmup.? == 0) errorAndExit(&err.interface, "warmup", pos[1], args[0]);
        arg = arg[(idx + 1)..arg.len];
    }
    const battles = std.fmt.parseUnsigned(usize, arg, 10) catch
        errorAndExit(&err.interface, "battles", pos[1], args[0]);
    if (battles == 0) errorAndExit(&err.interface, "battles", pos[1], args[0]);

    const seed = if (npos > 2) std.fmt.parseUnsigned(u64, pos[2], 0) catch
        errorAndExit(&err.interface, "seed", pos[2], args[0]) else seed: {
        var secret: [std.Random.DefaultCsprng.secret_seed_length]u8 = undefined;
        init.io.random(&secret);
        var csprng = std.Random.DefaultCsprng.init(secret);
        const random = csprng.random();
        break :seed random.int(usize);
    };

    try benchmark(init.io, gen, seed, battles, warmup, random_teams);
}

pub fn benchmark(
    io: std.Io,
    gen: u8,
    seed: u64,
    battles: usize,
    warmup: ?usize,
    random_teams: bool,
) !void {
    assert(gen >= 1 and gen <= 9);

    const teams = if (!random_teams) loadGen1Teams() else undefined;

    var choices: [pkmn.CHOICES_SIZE]pkmn.Choice = undefined;
    var log: LogState = .{};
    var random = pkmn.PSRNG.init(seed);

    var time: u64 = 0;
    var turns: usize = 0;

    var i: usize = 0;
    const w = warmup orelse 0;
    const num = battles + w;
    while (i < num) : (i += 1) {
        if (warmup != null and i == w) random = pkmn.PSRNG.init(seed);

        var battle = switch (gen) {
            1 => if (random_teams)
                pkmn.gen1.helpers.Battle.random(&random, .{ .cleric = showdown })
            else blk: {
                const r = pkmn.gen1.helpers.prng(&random);
                const s1 = teams[random.range(usize, 0, teams.len)];
                const s2 = teams[random.range(usize, 0, teams.len)];
                break :blk pkmn.gen1.helpers.Battle.from(r, s1, s2);
            },
            else => unreachable,
        };
        var options = switch (gen) {
            1 => pkmn.battle.options(
                log.init(),
                if (pkmn.options.chance) pkmn.gen1.Chance(pkmn.Rational(f64)){
                    .probability = .{},
                    .durations = pkmn.gen1.helpers.durations(&battle),
                } else pkmn.gen1.chance.NULL,
                if (pkmn.options.calc) pkmn.gen1.Calc{} else pkmn.gen1.calc.NULL,
            ),
            else => unreachable,
        };

        assert(!showdown or battle.side(.P1).get(1).hp > 0);
        assert(!showdown or battle.side(.P2).get(1).hp > 0);

        var c1 = pkmn.Choice{};
        var c2 = pkmn.Choice{};

        var p1 = pkmn.PSRNG.init(random.newSeed());
        var p2 = pkmn.PSRNG.init(random.newSeed());

        var timer = std.Io.Clock.awake.now(io);

        var result = try battle.update(c1, c2, &options);
        while (result.type == .None) : (result = try battle.update(c1, c2, &options)) {
            log.reset();
            if (pkmn.options.chance) {
                std.mem.doNotOptimizeAway(&options.chance);
                options.chance.reset();
            }
            if (pkmn.options.calc) {
                std.mem.doNotOptimizeAway(&options.calc);
                options.calc = .{};
            }
            var n = battle.choices(.P1, result.p1, &choices);
            if (n == 0) break;
            c1 = choices[p1.range(u8, 0, n)];
            n = battle.choices(.P2, result.p2, &choices);
            if (n == 0) break;
            c2 = choices[p2.range(u8, 0, n)];
        }
        log.consume();
        if (pkmn.options.chance) std.mem.doNotOptimizeAway(&options.chance);
        if (pkmn.options.calc) std.mem.doNotOptimizeAway(&options.calc);

        const t: u64 = @intCast(timer.untilNow(io, .awake).toNanoseconds());
        assert(!pkmn.options.mod or result.type != .Error);

        if (i >= w) {
            time += t;
            turns += battle.state.turn;
        }
    }

    var out = std.Io.File.stdout().writer(io, &.{});
    try out.interface.print("{d},{d},{d}\n", .{ time, turns, random.src.seed });
}

fn errorAndExit(err: *std.Io.Writer, msg: []const u8, arg: []const u8, cmd: []const u8) noreturn {
    err.print("Invalid {s}: {s}\n", .{ msg, arg }) catch {};
    usageAndExit(err, cmd, 1);
}

fn usageAndExit(err: *std.Io.Writer, cmd: []const u8, code: u8) noreturn {
    err.print("Usage: {s} [--random] <GEN> <(WARMUP/)BATTLES> <SEED?>\n", .{cmd}) catch {};
    std.process.exit(code);
}
