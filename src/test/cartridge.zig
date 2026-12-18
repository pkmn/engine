const emu = @import("emu");
const emu_options = @import("emu_options");
const fuzz = @import("fuzz.zig");
const gen1 = @import("cartridge/gen1/fuzz.zig");
const pkmn = @import("pkmn");
const std = @import("std");

const gb = emu.gb;
const pokered = emu.pokered;

pub const pkmn_options = pkmn.Options{ .internal = true };

comptime {
    if (pkmn.options.showdown) {
        @compileError("cartridge integration harness requires -Dshowdown=false");
    }
}

const Config = struct {
    gen: u8 = 1,
    cycles: ?u32 = null,
    duration_ns: ?u64 = null,
    seed: ?u64 = null,
    threads: usize = 1,
    skip_gfx: bool = false,
    replay_path: ?[]const u8 = null,
};

fn parseArgs(args: []const []const u8, err: *std.Io.Writer) Config {
    var cfg: Config = .{};
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--skip-gfx")) {
            cfg.skip_gfx = true;
        } else if (fuzz.matchFlag(args, &i, "--gen")) |val| {
            cfg.gen = std.fmt.parseUnsigned(u8, val, 10) catch
                badArg(err, "--gen", val, args[0]);
            if (cfg.gen != 1) badArg(err, "--gen", val, args[0]);
        } else if (fuzz.matchFlag(args, &i, "--cycles")) |val| {
            cfg.cycles = std.fmt.parseUnsigned(u32, val, 10) catch
                badArg(err, "--cycles", val, args[0]);
            if (cfg.cycles.? == 0) badArg(err, "--cycles", val, args[0]);
        } else if (fuzz.matchFlag(args, &i, "--duration")) |val| {
            cfg.duration_ns = fuzz.parseDuration(val) orelse
                badArg(err, "--duration", val, args[0]);
        } else if (fuzz.matchFlag(args, &i, "--seed")) |val| {
            cfg.seed = std.fmt.parseUnsigned(u64, val, 0) catch
                badArg(err, "--seed", val, args[0]);
        } else if (fuzz.matchFlag(args, &i, "--threads")) |val| {
            cfg.threads = std.fmt.parseUnsigned(usize, val, 10) catch
                badArg(err, "--threads", val, args[0]);
            if (cfg.threads == 0) cfg.threads = 1;
        } else if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            usageAndExit(err, args[0], 0);
        } else if (arg.len > 0 and arg[0] != '-' and cfg.replay_path == null) {
            cfg.replay_path = arg;
        } else {
            err.print("Unknown argument: {s}\n", .{arg}) catch {};
            usageAndExit(err, args[0], 1);
        }
    }
    if (cfg.replay_path == null and cfg.cycles == null and cfg.duration_ns == null and
        cfg.seed == null)
    {
        usageAndExit(err, args[0], 1);
    }
    return cfg;
}

fn badArg(err: *std.Io.Writer, flag: []const u8, val: []const u8, prog: []const u8) noreturn {
    err.print("Invalid value for {s}: {s}\n", .{ flag, val }) catch {};
    usageAndExit(err, prog, 1);
}

fn usageAndExit(err: *std.Io.Writer, prog: []const u8, code: u8) noreturn {
    err.print(
        \\Usage: {s} [file] [options]
        \\  file               Replay a saved .cart.bin failure file in strict mode
        \\  --gen <N>          Generation (default: 1)
        \\  --cycles <N>       Run coverage-guided battles until all species & moves >= N
        \\  --duration <T>     Run fuzzer for duration (e.g. 10s, 5m, 1h)
        \\  --seed <u64>       Deterministic seed (single battle if no --cycles/--duration)
        \\  --threads <N>      Worker threads for --cycles / --duration (default: 1)
        \\  --skip-gfx         Enable opt-in leaf graphics skip hooks (strict by default)
        \\
    , .{prog}) catch {};
    std.process.exit(code);
}

const SharedState = struct {
    rom: []const u8,
    trap_table: *const gb.TrapTable,
    sym: *const gb.Sym,
    syms: *const pokered.Symbols,
    io: std.Io,
    skip_gfx: bool,
    master_seed: u64,
    target_cycles: ?u32,
    duration_ns: ?u64,
    start_time: std.Io.Timestamp,

    stop: std.atomic.Value(bool) = .init(false),
    next_idx: std.atomic.Value(u64) = .init(0),
    battles: std.atomic.Value(u64) = .init(0),
    turns: std.atomic.Value(u64) = .init(0),
    desyncs: std.atomic.Value(u32) = .init(0),
    freezes: std.atomic.Value(u32) = .init(0),
    softlocks: std.atomic.Value(u32) = .init(0),
    coverage: fuzz.AtomicCoverage = .{},
};

const WorkerResult = struct {
    failure: ?gen1.Failure = null,
    initial: pkmn.gen1.Battle(pkmn.gen1.PRNG) = undefined,
    choices: std.ArrayList([2]pkmn.Choice) = .empty,
};

fn workerMain(shared: *SharedState, out: *WorkerResult, alloc: std.mem.Allocator) void {
    var recorded: std.ArrayList([2]pkmn.Choice) = .empty;
    defer recorded.deinit(alloc);

    var lb: pokered.LinkBattle = undefined;
    lb.initWithTraps(shared.trap_table, shared.syms, .{
        .skip_gfx = shared.skip_gfx,
        .turn_budget = pokered.TURN_BUDGET,
    });

    while (!shared.stop.load(.acquire)) {
        if (shared.duration_ns) |dur| {
            if (shared.start_time.untilNow(shared.io, .awake).toNanoseconds() >= dur) {
                shared.stop.store(true, .release);
                break;
            }
        }
        var cov_snap: ?fuzz.Coverage = null;
        if (shared.target_cycles) |target| {
            const snap = shared.coverage.snapshot();
            if (snap.reachedCycles(target)) {
                shared.stop.store(true, .release);
                break;
            }
            cov_snap = snap;
        }

        const idx = shared.next_idx.fetchAdd(1, .monotonic);
        const battle_seed = if (idx == 0)
            shared.master_seed
        else
            fuzz.splitmix64(shared.master_seed ^ (idx *% 0x9E3779B97F4A7C15));
        const choice_seed = fuzz.splitmix64(battle_seed ^ 0xD1B54A32D192ED03);
        var rand = pkmn.PSRNG.init(battle_seed);

        const initial = fuzz.generateBattle(
            &rand,
            if (cov_snap) |*c| c else null,
            shared.target_cycles orelse 0,
            .{ .cleric = rand.chance(u8, 1, 2) },
        );
        recorded.clearRetainingCapacity();

        const res = gen1.runSingleBattle(
            &lb,
            shared.syms,
            initial,
            battle_seed,
            choice_seed,
            &recorded,
            alloc,
        ) catch |e| {
            shared.stop.store(true, .release);
            const last = if (recorded.items.len > 0)
                recorded.items[recorded.items.len - 1]
            else
                [2]pkmn.Choice{ .{}, .{} };
            out.failure = .{
                .seed = battle_seed,
                .turn = recorded.items.len,
                .reason = pokered.Diff.format("UNEXPECTED error: {t}", .{e}),
                .c1 = last[0],
                .c2 = last[1],
                .gb1_texts = lb.text1,
                .gb2_texts = lb.text2,
            };
            out.initial = initial;
            out.choices.appendSlice(alloc, recorded.items) catch {};
            return;
        };

        _ = shared.battles.fetchAdd(1, .monotonic);
        _ = shared.turns.fetchAdd(res.turns, .monotonic);
        shared.coverage.recordBattle(&initial);
        if (res.desync) _ = shared.desyncs.fetchAdd(1, .monotonic);
        if (res.freeze) _ = shared.freezes.fetchAdd(1, .monotonic);
        if (res.softlock) _ = shared.softlocks.fetchAdd(1, .monotonic);

        if (res.failure) |fail| {
            shared.stop.store(true, .release);
            out.failure = fail;
            out.initial = initial;
            out.choices.appendSlice(alloc, recorded.items) catch {};
            return;
        }
    }
}

fn reportFailure(
    io: std.Io,
    err: *std.Io.Writer,
    rom: []const u8,
    sym: *const gb.Sym,
    syms: *const pokered.Symbols,
    skip_gfx: bool,
    fail: *const gen1.Failure,
    initial: *const pkmn.gen1.Battle(pkmn.gen1.PRNG),
    choices: []const [2]pkmn.Choice,
) !void {
    try err.print(
        "\nCARTRIDGE MISMATCH (seed=0x{X}, turn={d}, c1={any}, c2={any}):\n  {s}\n",
        .{ fail.seed, fail.turn, fail.c1, fail.c2, fail.reason.str() },
    );
    try pokered.events.printTrace(err, "gb1", sym, &fail.gb1_texts);
    try pokered.events.printTrace(err, "gb2", sym, &fail.gb2_texts);

    // If failure happened under --skip-gfx, automatically re-verify in strict mode
    if (skip_gfx) {
        try err.print("  Re-verifying failure in strict mode (skip_gfx=false)...\n", .{});
        const strict = try gen1.replayScript(rom, syms, initial.*, fail.seed, choices);
        if (strict.failure) |sf| {
            try err.print("  STRICT REPRODUCED at turn {d}: {s}\n", .{ sf.turn, sf.reason.str() });
        } else {
            try err.print(
                "  WARNING: PASSED in strict mode! Divergence caused by --skip-gfx hook!\n",
                .{},
            );
        }
    }

    try gen1.writeReplayFile(io, fail.seed, initial, choices);
    try gen1.writePkmnDebugFile(io, fail.seed, initial, choices);
    try err.print("  Saved replay: logs/0x{X}.cart.bin\n", .{fail.seed});
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const alloc = init.gpa;
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);

    var err_writer = std.Io.File.stderr().writer(io, &.{});
    var out_writer = std.Io.File.stdout().writer(io, &.{});
    const err = &err_writer.interface;
    const out = &out_writer.interface;

    const cfg = parseArgs(args, err);

    const cwd = std.Io.Dir.cwd();
    const rom = cwd.readFileAlloc(
        io,
        emu_options.pokered_rom,
        alloc,
        .limited(2 * 1024 * 1024),
    ) catch |e| {
        try err.print("Failed to read ROM {s}: {t}\n", .{ emu_options.pokered_rom, e });
        std.process.exit(2);
    };
    defer alloc.free(rom);

    const sym_text = cwd.readFileAlloc(
        io,
        emu_options.pokered_sym,
        alloc,
        .limited(4 * 1024 * 1024),
    ) catch |e| {
        try err.print("Failed to read symbols {s}: {t}\n", .{ emu_options.pokered_sym, e });
        std.process.exit(2);
    };
    defer alloc.free(sym_text);

    var sym = try gb.Sym.parse(alloc, sym_text);
    defer sym.deinit(alloc);

    const syms = try pokered.Symbols.resolve(rom, &sym);

    const patched_rom = try alloc.alloc(u8, rom.len);
    defer alloc.free(patched_rom);
    var trap_table: gb.TrapTable = undefined;
    pokered.hooks.buildTrapTable(&trap_table, rom, patched_rom, &syms, cfg.skip_gfx);

    // 1. Positional replay file mode (strict)
    if (cfg.replay_path) |rpath| {
        var loaded = try gen1.readReplayFile(io, alloc, rpath);
        defer loaded.deinit(alloc);
        const res = try gen1.replayScript(rom, &syms, loaded.initial, loaded.seed, loaded.choices);
        if (res.failure) |fail| {
            try reportFailure(
                io,
                err,
                rom,
                &sym,
                &syms,
                false,
                &fail,
                &loaded.initial,
                loaded.choices,
            );
            std.process.exit(1);
        }
        try out.print(
            "replay OK (seed=0x{X}, {d} turns, desync={}, freeze={}, softlock={})\n",
            .{ loaded.seed, res.turns, res.desync, res.freeze, res.softlock },
        );
        return;
    }

    // 2. Single-seed reproduction mode (when --seed is set without --cycles/--duration)
    if (cfg.seed != null and cfg.cycles == null and cfg.duration_ns == null) {
        const battle_seed = cfg.seed.?;
        const choice_seed = fuzz.splitmix64(battle_seed ^ 0xD1B54A32D192ED03);
        var rand = pkmn.PSRNG.init(battle_seed);
        const initial = fuzz.generateBattle(&rand, null, 0, .{
            .cleric = rand.chance(u8, 1, 2),
        });
        var recorded: std.ArrayList([2]pkmn.Choice) = .empty;
        defer recorded.deinit(alloc);

        var lb: pokered.LinkBattle = undefined;
        lb.initWithTraps(&trap_table, &syms, .{ .skip_gfx = cfg.skip_gfx });
        const res = try gen1.runSingleBattle(
            &lb,
            &syms,
            initial,
            battle_seed,
            choice_seed,
            &recorded,
            alloc,
        );
        if (res.failure) |fail| {
            try reportFailure(
                io,
                err,
                rom,
                &sym,
                &syms,
                cfg.skip_gfx,
                &fail,
                &initial,
                recorded.items,
            );
            std.process.exit(1);
        }
        try out.print(
            "seed 0x{X} OK ({d} turns, desync={}, freeze={}, softlock={})\n",
            .{ battle_seed, res.turns, res.desync, res.freeze, res.softlock },
        );
        return;
    }

    // 3. Coverage-guided (--cycles) or time-boxed (--duration) multi-threaded fuzzing
    const master_seed = cfg.seed orelse seed: {
        var secret: [std.Random.DefaultCsprng.secret_seed_length]u8 = undefined;
        io.random(&secret);
        var csprng = std.Random.DefaultCsprng.init(secret);
        break :seed csprng.random().int(u64);
    };

    var shared: SharedState = .{
        .rom = rom,
        .trap_table = &trap_table,
        .sym = &sym,
        .syms = &syms,
        .io = io,
        .skip_gfx = cfg.skip_gfx,
        .master_seed = master_seed,
        .target_cycles = cfg.cycles,
        .duration_ns = cfg.duration_ns,
        .start_time = std.Io.Clock.awake.now(io),
    };

    const n_threads = cfg.threads;
    const results = try alloc.alloc(WorkerResult, n_threads);
    defer {
        for (results) |*r| r.choices.deinit(alloc);
        alloc.free(results);
    }
    for (results) |*r| r.* = .{};

    if (n_threads == 1) {
        workerMain(&shared, &results[0], alloc);
    } else {
        const threads = try alloc.alloc(std.Thread, n_threads);
        defer alloc.free(threads);
        for (0..n_threads) |t| {
            threads[t] = try std.Thread.spawn(.{}, workerMain, .{ &shared, &results[t], alloc });
        }
        for (threads) |t| t.join();
    }

    const elapsed_ns = shared.start_time.untilNow(io, .awake).toNanoseconds();
    const elapsed_ms = @max(@divTrunc(elapsed_ns, std.time.ns_per_ms), 1);
    const cov = shared.coverage.snapshot();
    const battles = shared.battles.load(.monotonic);
    const turns = shared.turns.load(.monotonic);
    const tps = @divTrunc(turns * 1000, @as(u64, @intCast(elapsed_ms)));

    var first_fail: ?usize = null;
    for (results, 0..) |r, t| {
        if (r.failure != null) {
            first_fail = t;
            break;
        }
    }

    try out.print(
        "cartridge fuzz ({s}, threads={d}, seed=0x{X}): {d} battles, {d} turns " ++
            "({d} turns/s) in {d}ms | species={d}/{d} moves={d}/{d} | " ++
            "desyncs={d} freezes={d} softlocks={d}\n",
        .{
            if (cfg.skip_gfx) "skip-gfx" else "strict",
            n_threads,
            master_seed,
            battles,
            turns,
            tps,
            elapsed_ms,
            cov.coveredSpecies(cfg.cycles orelse 1),
            fuzz.Coverage.NUM_SPECIES,
            cov.coveredMoves(cfg.cycles orelse 1),
            fuzz.Coverage.NUM_MOVES,
            shared.desyncs.load(.monotonic),
            shared.freezes.load(.monotonic),
            shared.softlocks.load(.monotonic),
        },
    );

    if (first_fail) |idx| {
        const r = &results[idx];
        try reportFailure(
            io,
            err,
            rom,
            &sym,
            &syms,
            cfg.skip_gfx,
            &r.failure.?,
            &r.initial,
            r.choices.items,
        );
        std.process.exit(1);
    }
}
