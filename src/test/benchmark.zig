const pkmn = @import("pkmn");
const std = @import("std");

const showdown = pkmn.options.showdown;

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

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    var err = std.Io.File.stderr().writer(init.io, &.{});

    if (args.len < 3 or args.len > 5) usageAndExit(&err.interface, args[0]);

    const gen = std.fmt.parseUnsigned(u8, args[1], 10) catch
        errorAndExit(&err.interface, "gen", args[1], args[0]);
    if (gen < 1 or gen > 9) errorAndExit(&err.interface, "gen", args[1], args[0]);

    var arg: []u8 = @constCast(args[2]);
    var warmup: ?usize = null;
    const index = std.mem.indexOfScalar(u8, arg, '/');
    if (index) |i| {
        warmup = std.fmt.parseUnsigned(usize, arg[0..i], 10) catch
            errorAndExit(&err.interface, "warmup", args[2], args[0]);
        if (warmup.? == 0) errorAndExit(&err.interface, "warmup", args[2], args[0]);
        arg = arg[(i + 1)..arg.len];
    }
    const battles = std.fmt.parseUnsigned(usize, arg, 10) catch
        errorAndExit(&err.interface, "battles", args[2], args[0]);
    if (battles == 0) errorAndExit(&err.interface, "battles", args[2], args[0]);

    const seed = if (args.len > 3) std.fmt.parseUnsigned(u64, args[3], 0) catch
        errorAndExit(&err.interface, "seed", args[3], args[0]) else seed: {
        var secret: [std.Random.DefaultCsprng.secret_seed_length]u8 = undefined;
        init.io.random(&secret);
        var csprng = std.Random.DefaultCsprng.init(secret);
        const random = csprng.random();
        break :seed random.int(usize);
    };

    try benchmark(init.io, gen, seed, battles, warmup);
}

pub fn benchmark(io: std.Io, gen: u8, seed: u64, battles: usize, warmup: ?usize) !void {
    std.debug.assert(gen >= 1 and gen <= 9);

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
            1 => pkmn.gen1.helpers.Battle.random(&random, .{ .cleric = showdown }),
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

        std.debug.assert(!showdown or battle.side(.P1).get(1).hp > 0);
        std.debug.assert(!showdown or battle.side(.P2).get(1).hp > 0);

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
        std.debug.assert(!pkmn.options.mod or result.type != .Error);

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
    usageAndExit(err, cmd);
}

fn usageAndExit(err: *std.Io.Writer, cmd: []const u8) noreturn {
    err.print("Usage: {s} <GEN> <(WARMUP/)BATTLES> <SEED?>\n", .{cmd}) catch {};
    std.process.exit(1);
}
