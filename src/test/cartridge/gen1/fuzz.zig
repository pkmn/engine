const builtin = @import("builtin");
const emu = @import("emu");
const fuzz = @import("../../fuzz.zig");
const log_mod = @import("log.zig");
const pkmn = @import("pkmn");
const state = @import("state.zig");
const std = @import("std");

const pokered = emu.pokered;
const Battle = pkmn.gen1.Battle(pkmn.gen1.PRNG);
const Choice = pkmn.Choice;
const Diff = pokered.Diff;
const LinkBattle = pokered.LinkBattle;
const PSRNG = pkmn.PSRNG;
const Result = pkmn.Result;
const Symbols = pokered.Symbols;
const TextLog = pokered.TextLog;

const endian = builtin.cpu.arch.endian();
const CART_MAGIC = "CART";
const CART_VERSION: u8 = 1;
const DUMP_DIR = "logs";
const MAX_TURNS: usize = 1000;

pub const Failure = struct {
    seed: u64,
    turn: usize,
    reason: Diff,
    c1: Choice = .{},
    c2: Choice = .{},
    gb1_texts: TextLog = .{},
    gb2_texts: TextLog = .{},
};

pub const RunResult = struct {
    turns: usize = 0,
    desync: bool = false,
    freeze: bool = false,
    softlock: bool = false,
    failure: ?Failure = null,
};

const LogBuf = struct {
    buf: [pkmn.gen1.LOGS_SIZE]u8 = undefined,
    stream: pkmn.protocol.Writer = undefined,

    fn init(self: *LogBuf) pkmn.protocol.FixedLog {
        self.stream = .{ .buffer = &self.buf };
        return .{ .writer = &self.stream };
    }

    fn reset(self: *LogBuf) void {
        self.stream.reset();
    }

    fn written(self: *const LogBuf) []const u8 {
        return self.buf[0..self.stream.pos];
    }
};

fn failResult(
    lb: *const LinkBattle,
    seed: u64,
    turn: usize,
    c1: Choice,
    c2: Choice,
    reason: Diff,
) RunResult {
    return .{
        .turns = turn,
        .failure = .{
            .seed = seed,
            .turn = turn,
            .c1 = c1,
            .c2 = c2,
            .reason = reason,
            .gb1_texts = lb.text1,
            .gb2_texts = lb.text2,
        },
    };
}

pub fn runSingleBattle(
    lb: *LinkBattle,
    syms: *const Symbols,
    initial: Battle,
    seed: u64,
    choice_seed: u64,
    recorded_choices: ?*std.ArrayList([2]Choice),
    alloc: ?std.mem.Allocator,
) !RunResult {
    return runBattle(lb, syms, initial, seed, choice_seed, null, recorded_choices, alloc);
}

pub fn replayScript(
    rom: []const u8,
    syms: *const Symbols,
    initial: Battle,
    seed: u64,
    choices: []const [2]Choice,
) !RunResult {
    var lb: LinkBattle = undefined;
    lb.init(rom, syms, .{ .skip_gfx = false, .turn_budget = pokered.TURN_BUDGET });
    return runBattle(&lb, syms, initial, seed, 0, choices, null, null);
}

fn runBattle(
    lb: *LinkBattle,
    syms: *const Symbols,
    initial: Battle,
    seed: u64,
    choice_seed: u64,
    script: ?[]const [2]Choice,
    recorded_choices: ?*std.ArrayList([2]Choice),
    alloc: ?std.mem.Allocator,
) !RunResult {
    var battle = initial;
    lb.opts.turn_budget = pokered.TURN_BUDGET;
    const setup = state.toSetup(&battle);
    lb.reset(&setup);

    var log_buf: LogBuf = .{};
    const log = if (pkmn.options.log) log_buf.init() else pkmn.protocol.NULL;
    var chance_ = if (pkmn.options.chance) pkmn.gen1.Chance(pkmn.Rational(u128)){
        .probability = .{},
        .durations = pkmn.gen1.helpers.durations(&battle),
    } else pkmn.gen1.chance.NULL;
    var calc_ = if (pkmn.options.calc) pkmn.gen1.Calc{} else pkmn.gen1.calc.NULL;
    var battle_opts = pkmn.battle.options(log, &chance_, &calc_);

    var p_res = try battle.update(.{}, .{}, &battle_opts);
    if (pkmn.options.chance) chance_.reset();
    if (pkmn.options.log) log_buf.reset();

    const g_start = lb.start();
    switch (g_start) {
        .turn_start => {
            if (!std.meta.eql(p_res, Result.Default)) {
                return failResult(
                    lb,
                    seed,
                    0,
                    .{},
                    .{},
                    Diff.format("START result: pkmn={any} gb={any}", .{ p_res, Result.Default }),
                );
            }
        },
        else => {
            return failResult(
                lb,
                seed,
                0,
                .{},
                .{},
                Diff.format("START unexpected outcome: {any}", .{g_start}),
            );
        },
    }

    if (state.compareBattle(&battle, &lb.snap1, &lb.snap2, .turn)) |diff| {
        return failResult(lb, seed, 0, .{}, .{}, diff);
    }

    var p1_rng = PSRNG.init(choice_seed);
    var p2_rng = PSRNG.init(choice_seed ^ 0x9E3779B97F4A7C15);
    var c1_buf: [pkmn.gen1.CHOICES_SIZE]Choice = undefined;
    var c2_buf: [pkmn.gen1.CHOICES_SIZE]Choice = undefined;

    const limit = if (script) |s| s.len else MAX_TURNS;
    var turn: usize = 0;
    while (p_res.type == .None and turn < limit) {
        turn += 1;
        const n1 = battle.choices(.P1, p_res.p1, &c1_buf);
        const n2 = battle.choices(.P2, p_res.p2, &c2_buf);

        // Softlock check: if pkmn.choices() returns 0, verify cartridge MoveSelectionMenu softlocks
        if (n1 == 0 or n2 == 0) {
            const probe1 = n1 == 0;
            const probe2 = n2 == 0;
            const pair: [2]Choice = if (script) |s| s[turn - 1] else .{
                if (probe1) .{} else fuzz.pickChoice(&p1_rng, c1_buf[0..n1]),
                if (probe2) .{} else fuzz.pickChoice(&p2_rng, c2_buf[0..n2]),
            };
            if (recorded_choices) |rc| try rc.append(alloc.?, pair);
            const g_out = lb.stepWithProbe(
                state.toAction(pair[0], battle.side(.P1).order),
                state.toAction(pair[1], battle.side(.P2).order),
                probe1,
                probe2,
            );
            if (g_out == .softlock) return .{ .turns = turn, .softlock = true };
            return failResult(
                lb,
                seed,
                turn,
                pair[0],
                pair[1],
                Diff.format(
                    "SOFTLOCK mismatch: pkmn choices=({d},{d}) gb={any}",
                    .{ n1, n2, g_out },
                ),
            );
        }

        const pair: [2]Choice = if (script) |s| s[turn - 1] else .{
            fuzz.pickChoice(&p1_rng, c1_buf[0..n1]),
            fuzz.pickChoice(&p2_rng, c2_buf[0..n2]),
        };
        if (recorded_choices) |rc| try rc.append(alloc.?, pair);

        const p1_order = battle.side(.P1).order;
        const p2_order = battle.side(.P2).order;
        p_res = try battle.update(pair[0], pair[1], &battle_opts);
        if (pkmn.options.chance) chance_.reset();
        const pkmn_log_bytes = if (pkmn.options.log) log_buf.written() else &.{};
        defer if (pkmn.options.log) log_buf.reset();

        const g_out = lb.step(state.toAction(pair[0], p1_order), state.toAction(pair[1], p2_order));

        const is_pkmn_err = p_res.type == .Error;
        const is_gb_desync = g_out == .desync;
        const is_gb_frozen = g_out == .frozen;
        if (is_pkmn_err or is_gb_desync or is_gb_frozen) {
            if (is_pkmn_err and (is_gb_desync or is_gb_frozen)) {
                return .{ .turns = turn, .desync = is_gb_desync, .freeze = is_gb_frozen };
            }
            const reason = switch (g_out) {
                .desync => |d| Diff.format(
                    "ERROR mismatch: pkmn={any} gb={s}",
                    .{ p_res, d.detail.str() },
                ),
                else => Diff.format("ERROR mismatch: pkmn={any} gb={any}", .{ p_res, g_out }),
            };
            return failResult(lb, seed, turn, pair[0], pair[1], reason);
        }

        if (pkmn.options.log) {
            if (log_mod.compareLogs(&syms.text, pkmn_log_bytes, &lb.text1)) |diff| {
                return failResult(lb, seed, turn, pair[0], pair[1], diff);
            }
        }

        const mode: state.CompareMode = switch (g_out) {
            .turn_start => .turn,
            .faint_switch => .faint,
            .battle_end => .end,
            .softlock => |who| return failResult(
                lb,
                seed,
                turn,
                pair[0],
                pair[1],
                Diff.format("UNEXPECTED softlock on {s}", .{@tagName(state.toPlayer(who))}),
            ),
            .desync, .frozen => unreachable,
        };
        const g_res = state.toResult(g_out).?;
        if (!std.meta.eql(p_res, g_res)) {
            return failResult(
                lb,
                seed,
                turn,
                pair[0],
                pair[1],
                Diff.format("RESULT mismatch: pkmn={any} gb={any}", .{ p_res, g_res }),
            );
        }
        if (state.compareBattle(&battle, &lb.snap1, &lb.snap2, mode)) |diff| {
            return failResult(lb, seed, turn, pair[0], pair[1], diff);
        }
        if (g_out == .battle_end) return .{ .turns = turn };
    }

    return .{ .turns = turn };
}

pub fn writeReplayFile(
    io: std.Io,
    seed: u64,
    initial: *const Battle,
    choices: []const [2]Choice,
) !void {
    const cwd = std.Io.Dir.cwd();
    cwd.createDir(io, DUMP_DIR, .default_dir) catch |err| switch (err) {
        error.PathAlreadyExists => {},
        else => return err,
    };

    var name_buf: [512]u8 = undefined;
    const path = try std.fmt.bufPrint(&name_buf, "{s}/0x{X}.cart.bin", .{ DUMP_DIR, seed });
    const file = try cwd.createFile(io, path, .{});
    defer file.close(io);

    var buf: [4096]u8 = undefined;
    var writer = file.writer(io, &buf);
    const w = &writer.interface;

    try w.writeAll(CART_MAGIC);
    try w.writeByte(CART_VERSION);
    try w.writeInt(u64, seed, .little);
    try w.writeAll(&std.mem.toBytes(initial.*));
    try w.writeInt(u32, @intCast(choices.len), .little);
    for (choices) |pair| {
        try w.writeStruct(pair[0], endian);
        try w.writeStruct(pair[1], endian);
    }
    try writer.flush();
}

// Also writes logs/0x<SEED>.pkmn.bin compatible with src/tools/debug.ts when -Dlog is enabled.
pub fn writePkmnDebugFile(
    io: std.Io,
    seed: u64,
    initial: *const Battle,
    choices: []const [2]Choice,
) !void {
    if (!pkmn.options.log) return;
    const cwd = std.Io.Dir.cwd();
    cwd.createDir(io, DUMP_DIR, .default_dir) catch |err| switch (err) {
        error.PathAlreadyExists => {},
        else => return err,
    };

    var name_buf: [512]u8 = undefined;
    const path = try std.fmt.bufPrint(&name_buf, "{s}/0x{X}.pkmn.bin", .{ DUMP_DIR, seed });
    const file = try cwd.createFile(io, path, .{});
    defer file.close(io);

    var buf: [4096]u8 = undefined;
    var writer = file.writer(io, &buf);
    const w = &writer.interface;

    var battle = initial.*;
    var log_buf: LogBuf = .{};
    const log = log_buf.init();
    var chance_ = if (pkmn.options.chance) pkmn.gen1.Chance(pkmn.Rational(u128)){
        .probability = .{},
        .durations = pkmn.gen1.helpers.durations(&battle),
    } else pkmn.gen1.chance.NULL;
    var calc_ = if (pkmn.options.calc) pkmn.gen1.Calc{} else pkmn.gen1.calc.NULL;
    var battle_opts = pkmn.battle.options(log, &chance_, &calc_);

    // Header matching src/test/fuzz.zig & src/tools/debug.ts
    const flags: u8 = @as(u8, @intFromBool(!pkmn.options.desyncs)) << 1;
    try w.writeByte(flags);
    try w.writeByte(1); // gen = 1
    try w.writeInt(i16, -1, endian);
    try w.writeInt(i32, 0, endian);
    try w.writeAll(&std.mem.toBytes(initial.*));

    const start_res = try battle.update(.{}, .{}, &battle_opts);
    if (pkmn.options.chance) chance_.reset();
    try w.writeAll(log_buf.written());
    if (start_res.type == .Error) try w.writeByte(0);
    try w.writeAll(&std.mem.toBytes(battle));
    try w.writeStruct(start_res, endian);
    const first_c1: Choice = if (choices.len > 0) choices[0][0] else .{};
    const first_c2: Choice = if (choices.len > 0) choices[0][1] else .{};
    try w.writeStruct(first_c1, endian);
    try w.writeStruct(first_c2, endian);
    log_buf.reset();

    for (choices, 0..) |pair, i| {
        const res = try battle.update(pair[0], pair[1], &battle_opts);
        if (pkmn.options.chance) chance_.reset();
        try w.writeAll(log_buf.written());
        if (res.type == .Error) try w.writeByte(0);
        try w.writeAll(&std.mem.toBytes(battle));
        try w.writeStruct(res, endian);
        const next_c1: Choice = if (i + 1 < choices.len) choices[i + 1][0] else .{};
        const next_c2: Choice = if (i + 1 < choices.len) choices[i + 1][1] else .{};
        try w.writeStruct(next_c1, endian);
        try w.writeStruct(next_c2, endian);
        log_buf.reset();
        if (res.type != .None) break;
    }

    try writer.flush();
}

pub const Replay = struct {
    seed: u64,
    initial: Battle,
    choices: [][2]Choice,

    pub fn deinit(self: *Replay, alloc: std.mem.Allocator) void {
        alloc.free(self.choices);
    }
};

pub fn readReplayFile(
    io: std.Io,
    alloc: std.mem.Allocator,
    path: []const u8,
) !Replay {
    const cwd = std.Io.Dir.cwd();
    const bytes = try cwd.readFileAlloc(io, path, alloc, .limited(16 * 1024 * 1024));
    defer alloc.free(bytes);

    var r = std.Io.Reader.fixed(bytes);
    const magic = try r.take(4);
    if (!std.mem.eql(u8, magic, CART_MAGIC)) return error.InvalidReplayFile;
    const version = try r.takeByte();
    if (version != CART_VERSION) return error.UnsupportedReplayVersion;

    const seed = try r.takeInt(u64, .little);
    const battle_bytes = try r.take(@sizeOf(Battle));
    const initial = std.mem.bytesToValue(Battle, battle_bytes);
    const count = try r.takeInt(u32, .little);
    const choices = try alloc.alloc([2]Choice, count);
    errdefer alloc.free(choices);
    for (choices) |*pair| {
        pair[0] = try r.takeStruct(Choice, endian);
        pair[1] = try r.takeStruct(Choice, endian);
    }
    return .{ .seed = seed, .initial = initial, .choices = choices };
}
