const builtin = @import("builtin");
const pkmn = @import("pkmn");
const std = @import("std");

pub const pkmn_options = pkmn.Options{ .internal = true };

const Frame = struct {
    log: []u8 = &.{},
    state: []u8,
    result: pkmn.Result = pkmn.Result.Default,
    c1: pkmn.Choice = .{},
    c2: pkmn.Choice = .{},
    extra: []u8,
};

var gen: u8 = 0;
var panic_claimed: std.atomic.Value(bool) = .init(false);

threadlocal var last: ?u64 = null;
threadlocal var initial: []u8 = &.{};
threadlocal var writer: ?std.Io.Writer.Allocating = null;
threadlocal var frames: ?std.array_list.Aligned(Frame, null) = null;

const transitions = true; // DEBUG

const showdown = pkmn.options.showdown;
const chance = pkmn.options.chance;
const flags: u8 = @as(u8, @intFromBool(showdown)) |
    (@as(u8, @intFromBool(!showdown and !pkmn.options.desyncs)) << 1);

const endian = builtin.cpu.arch.endian();

pub const Coverage = struct {
    pub const NUM_SPECIES = pkmn.gen1.Species.size;
    /// Moves 1..164 (Pound..Substitute); Struggle (165) is exercised via 0-PP moves.
    pub const NUM_MOVES = pkmn.gen1.Move.size - 1;

    species: [NUM_SPECIES]u32 = @splat(0),
    moves: [NUM_MOVES]u32 = @splat(0),

    pub fn minSpecies(self: *const Coverage) u32 {
        var m: u32 = std.math.maxInt(u32);
        for (self.species) |c| m = @min(m, c);
        return m;
    }

    pub fn minMoves(self: *const Coverage, opts: pkmn.gen1.helpers.Options) u32 {
        var m: u32 = std.math.maxInt(u32);
        for (self.moves, 0..) |c, i| {
            const mv: pkmn.gen1.Move = @fromBackingInt(@intCast(i + 1));
            if (!opts.allowed(mv)) continue;
            m = @min(m, c);
        }
        return m;
    }

    pub fn coveredSpecies(self: *const Coverage, target: u32) usize {
        var n: usize = 0;
        for (self.species) |c| {
            if (c >= target) n += 1;
        }
        return n;
    }

    pub fn coveredMoves(self: *const Coverage, target: u32, opts: pkmn.gen1.helpers.Options) usize {
        var n: usize = 0;
        for (self.moves, 0..) |c, i| {
            const mv: pkmn.gen1.Move = @fromBackingInt(@intCast(i + 1));
            if (!opts.allowed(mv)) continue;
            if (c >= target) n += 1;
        }
        return n;
    }

    pub fn reachedCycles(
        self: *const Coverage,
        cycles: u32,
        opts: pkmn.gen1.helpers.Options,
    ) bool {
        return self.minSpecies() >= cycles and self.minMoves(opts) >= cycles;
    }

    pub fn neededSpecies(
        self: *const Coverage,
        buf: *[NUM_SPECIES]pkmn.gen1.Species,
        target: u32,
    ) []const pkmn.gen1.Species {
        var n: usize = 0;
        for (self.species, 0..) |cnt, i| {
            if (cnt < target) {
                buf[n] = @fromBackingInt(@intCast(i + 1));
                n += 1;
            }
        }
        return buf[0..n];
    }

    pub fn neededMoves(
        self: *const Coverage,
        buf: *[NUM_MOVES]pkmn.gen1.Move,
        target: u32,
        opts: pkmn.gen1.helpers.Options,
    ) []const pkmn.gen1.Move {
        var n: usize = 0;
        for (self.moves, 0..) |cnt, i| {
            const mv: pkmn.gen1.Move = @fromBackingInt(@intCast(i + 1));
            if (!opts.allowed(mv)) continue;
            if (cnt < target) {
                buf[n] = mv;
                n += 1;
            }
        }
        return buf[0..n];
    }
};

pub const AtomicCoverage = struct {
    species: [Coverage.NUM_SPECIES]std.atomic.Value(u32) =
        @splat(std.atomic.Value(u32).init(0)),
    moves: [Coverage.NUM_MOVES]std.atomic.Value(u32) =
        @splat(std.atomic.Value(u32).init(0)),

    pub fn recordBattle(self: *AtomicCoverage, b: anytype) void {
        inline for (.{ .P1, .P2 }) |p| {
            for (b.team(p).sets) |set| {
                if (set.species == .None) break;
                const sp = @backingInt(set.species);
                if (sp >= 1 and sp <= Coverage.NUM_SPECIES) {
                    _ = self.species[sp - 1].fetchAdd(1, .monotonic);
                }
                for (set.moves) |mv_id| {
                    const mv = @backingInt(mv_id);
                    if (mv >= 1 and mv <= Coverage.NUM_MOVES) {
                        _ = self.moves[mv - 1].fetchAdd(1, .monotonic);
                    }
                }
            }
        }
    }

    pub fn snapshot(self: *const AtomicCoverage) Coverage {
        var cov: Coverage = .{};
        for (0..Coverage.NUM_SPECIES) |i| {
            cov.species[i] = self.species[i].load(.monotonic);
        }
        for (0..Coverage.NUM_MOVES) |i| {
            cov.moves[i] = self.moves[i].load(.monotonic);
        }
        return cov;
    }
};

pub fn splitmix64(x_in: u64) u64 {
    var x = x_in +% 0x9E3779B97F4A7C15;
    x = (x ^ (x >> 30)) *% 0xBF58476D1CE4E5B9;
    x = (x ^ (x >> 27)) *% 0x94D049BB133111EB;
    return x ^ (x >> 31);
}

pub fn parseDuration(s: []const u8) ?u64 {
    if (s.len < 2) return null;
    const mod: u64 = switch (s[s.len - 1]) {
        's' => 1,
        'm' => std.time.s_per_min,
        'h' => std.time.s_per_hour,
        'd' => std.time.s_per_day,
        else => return null,
    };
    const val = std.fmt.parseUnsigned(u64, s[0 .. s.len - 1], 10) catch return null;
    return val * mod * std.time.ns_per_s;
}

pub fn matchFlag(args: []const []const u8, i: *usize, name: []const u8) ?[]const u8 {
    const arg = args[i.*];
    if (std.mem.eql(u8, arg, name)) {
        if (i.* + 1 >= args.len) return null;
        i.* += 1;
        return args[i.*];
    }
    if (std.mem.startsWith(u8, arg, name) and arg.len > name.len and arg[name.len] == '=') {
        return arg[name.len + 1 ..];
    }
    return null;
}

pub fn generateBattle(
    rand: *pkmn.PSRNG,
    cov: ?*const Coverage,
    target_cycles: u32,
    opts: pkmn.gen1.helpers.Options,
) pkmn.gen1.Battle(pkmn.gen1.PRNG) {
    var sp_buf: [Coverage.NUM_SPECIES]pkmn.gen1.Species = undefined;
    var mv_buf: [Coverage.NUM_MOVES]pkmn.gen1.Move = undefined;

    var gen_opts = opts;
    if (cov) |c| {
        if (target_cycles > 0) {
            gen_opts.species = c.neededSpecies(&sp_buf, target_cycles);
            gen_opts.moves = c.neededMoves(&mv_buf, target_cycles, opts);
        }
    }

    var battle = pkmn.gen1.helpers.Battle.random(rand, gen_opts);
    ensureAlive(battle.side(.P1), battle.team(.P1));
    ensureAlive(battle.side(.P2), battle.team(.P2));
    return battle;
}

fn ensureAlive(side: *pkmn.gen1.Side, team: *const pkmn.gen1.Team) void {
    for (side.pokemon, team.sets) |mon, set| {
        if (set.species == .None) break;
        if (mon.hp > 0) return;
    }
    side.pokemon[0].hp = @max(team.sets[0].stats.hp, 1);
}

pub fn pickChoice(rand: *pkmn.PSRNG, list: []const pkmn.Choice) pkmn.Choice {
    if (list.len == 1) return list[0];
    // Favor moves over switches (~70% move, ~30% switch) when both exist
    var moves: [pkmn.CHOICES_SIZE]pkmn.Choice = undefined;
    var n_moves: usize = 0;
    var switches: [pkmn.CHOICES_SIZE]pkmn.Choice = undefined;
    var n_switches: usize = 0;
    for (list) |c| {
        if (c.type == .Move) {
            moves[n_moves] = c;
            n_moves += 1;
        } else if (c.type == .Switch) {
            switches[n_switches] = c;
            n_switches += 1;
        }
    }
    if (n_moves > 0 and n_switches > 0) {
        if (rand.chance(u8, 7, 10)) {
            return moves[rand.range(usize, 0, n_moves)];
        }
        return switches[rand.range(usize, 0, n_switches)];
    }
    return list[rand.range(usize, 0, list.len)];
}

pub const Config = struct {
    gen: u8 = 1,
    duration_ns: ?u64 = null,
    cycles: ?u32 = null,
    seed: ?u64 = null,
    threads: usize = 1,
};

fn parseArgs(args: []const []const u8, err: *std.Io.Writer) Config {
    var cfg: Config = .{};
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (matchFlag(args, &i, "--gen")) |val| {
            cfg.gen = std.fmt.parseUnsigned(u8, val, 10) catch
                errorAndExit(err, "gen", val, args[0]);
            if (cfg.gen < 1 or cfg.gen > 9) errorAndExit(err, "gen", val, args[0]);
        } else if (matchFlag(args, &i, "--duration")) |val| {
            cfg.duration_ns = parseDuration(val) orelse
                errorAndExit(err, "duration", val, args[0]);
        } else if (matchFlag(args, &i, "--cycles")) |val| {
            cfg.cycles = std.fmt.parseUnsigned(u32, val, 10) catch
                errorAndExit(err, "cycles", val, args[0]);
            if (cfg.cycles.? == 0) errorAndExit(err, "cycles", val, args[0]);
        } else if (matchFlag(args, &i, "--seed")) |val| {
            cfg.seed = std.fmt.parseUnsigned(u64, val, 0) catch
                errorAndExit(err, "seed", val, args[0]);
        } else if (matchFlag(args, &i, "--threads")) |val| {
            cfg.threads = std.fmt.parseUnsigned(usize, val, 10) catch
                errorAndExit(err, "threads", val, args[0]);
            if (cfg.threads == 0) cfg.threads = 1;
        } else if (std.mem.eql(u8, args[i], "--help") or std.mem.eql(u8, args[i], "-h")) {
            usageAndExit(err, args[0], 0);
        } else {
            errorAndExit(err, "argument", args[i], args[0]);
        }
    }
    if (cfg.duration_ns == null and cfg.cycles == null and cfg.seed == null) {
        usageAndExit(err, args[0], 1);
    }
    return cfg;
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const allocator = init.gpa;
    const args = try init.minimal.args.toSlice(arena);
    var err = std.Io.File.stderr().writer(init.io, &.{});

    if (args.len > 1) {
        var cfg = parseArgs(args, &err.interface);
        gen = cfg.gen;
        if (cfg.seed == null) {
            var secret: [std.Random.DefaultCsprng.secret_seed_length]u8 = undefined;
            init.io.random(&secret);
            var csprng = std.Random.DefaultCsprng.init(secret);
            cfg.seed = csprng.random().int(u64);
        }
        try fuzz(init.io, allocator, cfg);
    } else {
        var in: [4096]u8 = undefined;
        var stdin = std.Io.File.stdin().reader(init.io, &in);
        var r = &stdin.interface;

        if (try r.takeByte() != flags) {
            err.interface.print(
                "Cannot process frame with mismatched -Dshowdown/-Ddesyncs options\n",
                .{},
            ) catch {};
            usageAndExit(&err.interface, args[0], 1);
        }

        gen = try r.takeByte();
        if (gen < 1 or gen > 9) errorAndExit(&err.interface, "gen", gen, args[0]);

        const size = try r.takeInt(i16, endian);
        if (size != -1 and size != 0) errorAndExit(&err.interface, "log size", size, args[0]);

        _ = try r.takeInt(i32, endian);
        _ = try switch (gen) {
            1 => r.takeStruct(pkmn.gen1.Battle(pkmn.gen1.PRNG), endian),
            else => unreachable,
        };
        if (size != 0) _ = try r.takeByte();

        const durations = try switch (gen) {
            1 => r.takeStruct(pkmn.gen1.chance.Durations, endian),
            else => unreachable,
        };
        var battle = try switch (gen) {
            1 => r.takeStruct(pkmn.gen1.Battle(pkmn.gen1.PRNG), endian),
            else => unreachable,
        };
        _ = try r.takeStruct(pkmn.Result, endian);
        const c1 = try r.takeStruct(pkmn.Choice, endian);
        const c2 = try r.takeStruct(pkmn.Choice, endian);

        switch (gen) {
            1 => {
                var chance_ = if (chance) pkmn.gen1.Chance(pkmn.Rational(u128)){
                    .probability = .{},
                    .durations = durations,
                } else pkmn.gen1.chance.NULL;
                const options = pkmn.battle.options(
                    pkmn.protocol.NULL,
                    &chance_,
                    pkmn.gen1.calc.NULL,
                );
                const result = update(&battle, c1, c2, &options, allocator);
                std.debug.assert(!pkmn.options.mod or result.type != .Error);
            },
            else => unreachable,
        }
    }
}

const SharedState = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    master_seed: u64,
    duration_ns: ?u64,
    target_cycles: ?u32,
    single_battle: bool,
    start_time: std.Io.Timestamp,
    stop: std.atomic.Value(bool) = .init(false),
    next_idx: std.atomic.Value(u64) = .init(0),
    coverage: AtomicCoverage = .{},
};

pub fn fuzz(io: std.Io, allocator: std.mem.Allocator, cfg: Config) !void {
    std.debug.assert(cfg.gen >= 1 and cfg.gen <= 9);
    gen = cfg.gen;

    const single = cfg.duration_ns == null and cfg.cycles == null;
    var shared: SharedState = .{
        .io = io,
        .allocator = allocator,
        .master_seed = cfg.seed.?,
        .duration_ns = cfg.duration_ns,
        .target_cycles = cfg.cycles,
        .single_battle = single,
        .start_time = std.Io.Clock.awake.now(io),
    };

    const n_threads = if (single) 1 else cfg.threads;
    if (n_threads == 1) {
        try workerMain(&shared);
    } else {
        const threads = try allocator.alloc(std.Thread, n_threads);
        defer allocator.free(threads);
        for (0..n_threads) |t| {
            threads[t] = try std.Thread.spawn(.{}, workerEntry, .{&shared});
        }
        for (threads) |t| t.join();
    }
}

fn workerEntry(shared: *SharedState) void {
    workerMain(shared) catch |e| std.debug.panic("fuzz worker error: {t}", .{e});
}

fn workerMain(shared: *SharedState) !void {
    const allocator = shared.allocator;
    const save = pkmn.options.log and builtin.mode == .debug;
    defer if (frames != null) deinit(allocator);

    const base_opts: pkmn.gen1.helpers.Options = .{
        .cleric = showdown,
        .block = false,
        .durations = chance,
    };

    while (!shared.stop.load(.acquire)) {
        if (shared.duration_ns) |dur| {
            if (shared.start_time.untilNow(shared.io, .awake).toNanoseconds() >= dur) {
                shared.stop.store(true, .release);
                break;
            }
        }
        var cov_snap: ?Coverage = null;
        if (shared.target_cycles) |target| {
            const snap = shared.coverage.snapshot();
            if (snap.reachedCycles(target, base_opts)) {
                shared.stop.store(true, .release);
                break;
            }
            cov_snap = snap;
        }

        const idx = shared.next_idx.fetchAdd(1, .monotonic);
        if (shared.single_battle and idx > 0) break;

        const battle_seed = if (idx == 0)
            shared.master_seed
        else
            splitmix64(shared.master_seed ^ (idx *% 0x9E3779B97F4A7C15));
        last = battle_seed;
        var random = pkmn.PSRNG.init(battle_seed);

        var gen_opts = base_opts;
        if (!showdown) gen_opts.cleric = random.chance(u8, 1, 2);

        var battle = switch (gen) {
            1 => generateBattle(
                &random,
                if (cov_snap) |*c| c else null,
                shared.target_cycles orelse 0,
                gen_opts,
            ),
            else => unreachable,
        };
        if (shared.target_cycles != null) shared.coverage.recordBattle(&battle);

        const max = switch (gen) {
            1 => pkmn.gen1.MAX_LOGS,
            else => unreachable,
        };

        var log: ?pkmn.protocol.Log(*std.Io.Writer) = null;
        if (save) {
            if (frames != null) deinit(allocator);
            initial = try allocator.dupe(u8, std.mem.toBytes(battle)[0..]);
            frames = std.array_list.Aligned(Frame, null).empty;
            writer = std.Io.Writer.Allocating.init(allocator);
            log = pkmn.protocol.Log(*std.Io.Writer){ .writer = &writer.?.writer };
        }

        std.debug.assert(!showdown or battle.side(.P1).get(1).hp > 0);
        std.debug.assert(!showdown or battle.side(.P2).get(1).hp > 0);

        switch (gen) {
            1 => {
                var chance_ = if (chance) chance: {
                    var durations = pkmn.gen1.chance.Durations{};
                    // Pokémon which start the battle sleeping must have seen prior .started or
                    // .continuing observations which would have set their counter >= 1
                    if (!showdown) {
                        inline for (.{ .P1, .P2 }) |player| {
                            var d = durations.get(player);
                            for (battle.side(player).pokemon, 0..) |p, i| {
                                if (pkmn.gen1.Status.is(p.status, .SLP)) {
                                    d.sleeps = pkmn.Array(6, u3).set(d.sleeps, i, 1);
                                }
                            }
                        }
                    }
                    break :chance pkmn.gen1.Chance(pkmn.Rational(u128)){
                        .probability = .{},
                        .durations = durations,
                    };
                } else pkmn.gen1.chance.NULL;
                const options = pkmn.battle.options(
                    if (save) log.? else pkmn.protocol.NULL,
                    &chance_,
                    pkmn.gen1.calc.NULL,
                );
                try run(&battle, &random, save, max, allocator, options);
            },
            else => unreachable,
        }
    }
}

fn run(
    battle: anytype,
    random: *pkmn.PSRNG,
    save: bool,
    max: usize,
    allocator: std.mem.Allocator,
    options: anytype,
) !void {
    var choices: [pkmn.CHOICES_SIZE]pkmn.Choice = undefined;

    var c1 = pkmn.Choice{};
    var c2 = pkmn.Choice{};

    var p1 = pkmn.PSRNG.init(random.newSeed());
    var p2 = pkmn.PSRNG.init(random.newSeed());

    var result = update(battle, c1, c2, &options, allocator);
    while (result.type == .None) : (result = update(battle, c1, c2, &options, allocator)) {
        var n = battle.choices(.P1, result.p1, &choices);
        if (n == 0) break;
        c1 = pickChoice(&p1, choices[0..n]);
        n = battle.choices(.P2, result.p2, &choices);
        if (n == 0) break;
        c2 = pickChoice(&p2, choices[0..n]);

        if (save) {
            std.debug.assert(writer.?.written().len <= max);
            try frames.?.append(allocator, .{
                .result = result,
                .c1 = c1,
                .c2 = c2,
                .state = try allocator.dupe(u8, std.mem.toBytes(battle.*)[0..]),
                .log = try writer.?.toOwnedSlice(),
                .extra = if (chance)
                    try allocator.dupe(u8, std.mem.toBytes(options.chance.durations)[0..])
                else
                    &.{},
            });
        }
    }

    std.debug.assert(!pkmn.options.mod or result.type != .Error);
}

pub fn update(
    battle: anytype,
    c1: pkmn.Choice,
    c2: pkmn.Choice,
    options: anytype,
    allocator: std.mem.Allocator,
) pkmn.Result {
    if (!chance) return battle.update(c1, c2, options) catch unreachable;
    var discarding: std.Io.Writer.Discarding = .init(&.{});
    const drop = &discarding.writer;
    // DEBUG
    // const stderr = std.Io.File.stderr().writer(std.testing.io, &.{});
    // const writer = &stderr.interface;
    return switch (gen) {
        1 => pkmn.gen1.calc.update(battle, c1, c2, options, allocator, null, drop, transitions),
        else => unreachable,
    } catch unreachable;
}

fn errorAndExit(err: *std.Io.Writer, msg: []const u8, arg: anytype, cmd: []const u8) noreturn {
    err.print("Invalid {s}: {any}\n", .{ msg, arg }) catch {};
    usageAndExit(err, cmd, 1);
}

fn usageAndExit(err: *std.Io.Writer, cmd: []const u8, code: u8) noreturn {
    err.print(
        \\Usage: {s} [options]
        \\  --gen <N>          Generation (default: 1)
        \\  --duration <T>     Run fuzzer for duration (e.g. 10s, 5m, 1h)
        \\  --cycles <N>       Run coverage-guided battles until all species & moves >= N
        \\  --seed <u64>       Deterministic seed (single battle if no --duration/--cycles)
        \\  --threads <N>      Worker threads (default: 1)
        \\
    , .{cmd}) catch {};
    std.process.exit(code);
}

fn deinit(allocator: std.mem.Allocator) void {
    std.debug.assert(initial.len > 0);
    allocator.free(initial);
    for (frames.?.items) |frame| {
        allocator.free(frame.state);
        allocator.free(frame.log);
        allocator.free(frame.extra);
    }
    frames.?.deinit(allocator);
    frames = null;
    std.debug.assert(writer != null);
    writer.?.deinit();
    writer = null;
}

fn dump(seed: u64) !void {
    const io = std.Options.debug_io;
    var buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &buf);

    if (try std.Io.File.stdout().isTty(io) or builtin.mode != .debug) {
        try stdout.interface.print("0x{X}\n", .{seed});
    } else {
        try stdout.interface.writeInt(u64, seed, endian);
        try display(&stdout.interface, false);
    }
    try stdout.interface.flush();

    // Write the last state information to the logs/ directory
    // so that it can easily be turned into a regression testcase
    var n: [1024]u8 = undefined;
    const ext = if (showdown) "showdown" else "pkmn";
    const name = try std.fmt.bufPrint(&n, "logs/0x{X}.{s}.bin", .{ seed, ext });

    const dir = std.Io.Dir.cwd();
    dir.createDir(io, "logs", .default_dir) catch |err| switch (err) {
        error.PathAlreadyExists => {},
        else => return err,
    };

    const file = dir.createFile(io, name, .{}) catch |err| switch (err) {
        error.PathAlreadyExists => try dir.openFile(io, name, .{}),
        else => return err,
    };
    defer file.close(io);
    var w = file.writer(io, &buf);
    try display(&w.interface, true);
    try w.flush();

    var p: [1024]u8 = undefined;
    const size = try file.realPath(io, &p);
    dir.deleteFile(io, "logs/dump.bin") catch {};
    dir.symLink(io, p[0..size], "logs/dump.bin", .{}) catch return;
}

fn display(w: *std.Io.Writer, final: bool) !void {
    try w.writeByte(flags);
    try w.writeByte(gen);
    try w.writeInt(i16, -1, endian);
    try w.writeInt(i32, if (final) switch (gen) {
        1 => @as(i32, @intCast(@sizeOf(pkmn.gen1.chance.Durations))),
        else => unreachable,
    } else @as(i32, 0), endian);
    try w.writeAll(initial);

    if (frames) |fs| {
        if (final) {
            if (fs.items.len == 0) return;
            const f = fs.items[fs.items.len - 1];
            try w.writeByte(0);
            try w.writeAll(f.extra);
            try w.writeAll(f.state);
            try w.writeStruct(f.result, endian);
            try w.writeStruct(f.c1, endian);
            try w.writeStruct(f.c2, endian);
        } else {
            for (fs.items) |f| {
                try w.writeAll(f.log);
                try w.writeAll(f.state);
                try w.writeStruct(f.result, endian);
                try w.writeStruct(f.c1, endian);
                try w.writeStruct(f.c2, endian);
            }
        }
    }
    if (writer) |*b| try w.writeAll(b.written());
}

pub const panic = std.debug.FullPanic(panicFn);

fn panicFn(msg: []const u8, ra: ?usize) noreturn {
    @branchHint(.cold);
    if (!panic_claimed.swap(true, .acq_rel)) {
        if (last) |seed| dump(seed) catch unreachable;
    }
    std.debug.defaultPanic(msg, ra);
}
