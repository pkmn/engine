const emu = @import("emu");
const emu_options = @import("emu_options");
const log_mod = @import("log.zig");
const pkmn = @import("pkmn");
const state = @import("state.zig");
const std = @import("std");

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const gb = emu.gb;
const pokered = emu.pokered;
const Battle = pkmn.gen1.Battle(pkmn.gen1.PRNG);
const Choice = pkmn.Choice;
const Helpers = pkmn.gen1.helpers;
const LinkBattle = pokered.LinkBattle;
const PP = pkmn.gen1.PP;
const PSRNG = pkmn.PSRNG;
const Result = pkmn.Result;
const Status = pkmn.gen1.Status;
const Symbols = pokered.Symbols;
const Type = pkmn.gen1.Type;

const Fixture = struct {
    rom: []u8,
    patched_rom: []u8,
    sym: gb.Sym,
    syms: Symbols,
    trap_table: gb.TrapTable,
    lb: LinkBattle,

    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    var instance: ?Fixture = null;

    pub fn get() !*Fixture {
        if (instance) |*f| return f;
        const alloc = arena.allocator();
        const io = std.testing.io;
        const cwd = std.Io.Dir.cwd();

        const rom = try cwd.readFileAlloc(
            io,
            emu_options.pokered_rom,
            alloc,
            .limited(2 * 1024 * 1024),
        );
        const sym_text = try cwd.readFileAlloc(
            io,
            emu_options.pokered_sym,
            alloc,
            .limited(4 * 1024 * 1024),
        );
        const sym = try gb.Sym.parse(alloc, sym_text);
        const syms = try Symbols.resolve(rom, &sym);
        const patched_rom = try alloc.alloc(u8, rom.len);

        instance = .{
            .rom = rom,
            .patched_rom = patched_rom,
            .sym = sym,
            .syms = syms,
            .trap_table = undefined,
            .lb = undefined,
        };
        const f = &instance.?;
        pokered.hooks.buildTrapTable(&f.trap_table, f.rom, f.patched_rom, &f.syms, false);
        f.lb.initWithTraps(&f.trap_table, &f.syms, .{ .skip_gfx = false });
        return f;
    }
};

test "pkmn.gen1.Type <-> pokered.Type bijection" {
    try expectEqual(pokered.Type.NORMAL, state.TYPE_TO_GB[@backingInt(Type.Normal)]);
    try expectEqual(pokered.Type.BUG, state.TYPE_TO_GB[@backingInt(Type.Bug)]);
    try expectEqual(pokered.Type.GHOST, state.TYPE_TO_GB[@backingInt(Type.Ghost)]);
    try expectEqual(pokered.Type.FIRE, state.TYPE_TO_GB[@backingInt(Type.Fire)]);
    try expectEqual(pokered.Type.DRAGON, state.TYPE_TO_GB[@backingInt(Type.Dragon)]);
    for (0..Type.size) |i| {
        const t: Type = @fromBackingInt(@intCast(i));
        try expectEqual(@as(?Type, t), state.typeFromGb(state.TYPE_TO_GB[i]));
    }
    try expectEqual(@as(?Type, null), state.typeFromGb(0x06)); // BIRD
}

test "toSetup, PRNG normalization, and pokered state roundtrip" {
    const f = try Fixture.get();
    const syms = &f.syms;

    var rand = PSRNG.init(0x123456789ABCDEF0);
    for ([_]bool{ true, false }) |cleric| {
        var battle = Helpers.Battle.random(&rand, .{ .cleric = cleric });
        if (!cleric) {
            // Ensure Rest self-sleep EXT bit and mid-seed RNG index are tested
            battle.side(.P1).pokemon[0].status = Status.slf(2);
            for (0..5) |_| _ = battle.state.rng.next();
            try expectEqual(@as(u8, 5), battle.state.rng.src.index);
        }

        const setup = state.toSetup(&battle);
        var gb1: gb.Machine = undefined;
        gb1.init(f.rom);
        var gb2: gb.Machine = undefined;
        gb2.init(f.rom);
        pokered.state.injectConsole(&gb1, syms, &setup, true);
        pokered.state.injectConsole(&gb2, syms, &setup, false);

        const s1 = pokered.state.extractConsole(&gb1.bus, syms);
        const s2 = pokered.state.extractConsole(&gb2.bus, syms);
        try expect(pokered.state.checkMirror(&s1, &s2) == null);

        // Verify PRNG normalization matches pkmn.gen1.Battle.state.rng
        try expectEqual(battle.state.rng.src.index, s1.rng_index);
        for (0..9) |i| {
            const gb_norm = if (i < s1.rng_index)
                5 *% s1.rng_list[i] +% 1
            else
                s1.rng_list[i];
            try expectEqual(battle.state.rng.src.seed[i], gb_norm);
        }

        // Verify every injected party member roundtrips accurately
        for ([_]pkmn.Player{ .P1, .P2 }) |p| {
            const exp_side = battle.side(p);
            const exp_team = battle.team(p);
            const act_side = if (p == .P1) &s1.player else &s1.enemy;
            for (exp_side.pokemon, exp_team.sets, 0..) |mon, set, i| {
                if (set.species == .None) break;
                try expectEqual(@backingInt(set.species), act_side.pokemon[i].species);
                try expectEqual(mon.hp, act_side.pokemon[i].hp);
                try expectEqual(mon.status & 0x7F, act_side.pokemon[i].status);
                try expectEqual(set.level, act_side.pokemon[i].level);
                try expectEqual(
                    state.TYPE_TO_GB[@backingInt(set.types.type1)],
                    act_side.pokemon[i].type1,
                );
                try expectEqual(
                    state.TYPE_TO_GB[@backingInt(set.types.type2)],
                    act_side.pokemon[i].type2,
                );
                try expectEqual(set.stats.hp, act_side.pokemon[i].stats.hp);
                try expectEqual(set.stats.atk, act_side.pokemon[i].stats.atk);
                try expectEqual(set.stats.def, act_side.pokemon[i].stats.def);
                try expectEqual(set.stats.spe, act_side.pokemon[i].stats.spe);
                try expectEqual(set.stats.spc, act_side.pokemon[i].stats.spc);
                for (set.moves, mon.pp, 0..) |mv, pp, m_idx| {
                    try expectEqual(@backingInt(mv), act_side.pokemon[i].moves[m_idx].id);
                    try expectEqual(pp, act_side.pokemon[i].moves[m_idx].pp);
                }
            }
        }
    }
}

fn runMatchedBattle(
    f: *const Fixture,
    initial: pkmn.gen1.Battle(pkmn.gen1.PRNG),
    script: []const [2]Choice,
    opts: pokered.Options,
) !struct {
    result: Result,
    snap: pokered.ConsoleSnapshot,
    instructions: u64,
} {
    var battle = initial;
    var lb: LinkBattle = undefined;
    lb.init(f.rom, &f.syms, opts);
    const setup = state.toSetup(&battle);
    lb.reset(&setup);

    const pkmn_start = try battle.update(.{}, .{}, &pkmn.gen1.NULL);
    const gb_start = lb.start();
    switch (gb_start) {
        .turn_start => try expectEqual(pkmn_start, Result.Default),
        .desync => |d| {
            std.debug.print("START DESYNC: {s}\n", .{d.detail.str()});
            return error.TestExpectedEqual;
        },
        .frozen => |fr| {
            std.debug.print(
                "START FROZEN: gb1={x:0>2}:{x:0>4} gb2={x:0>2}:{x:0>4}\n",
                .{ fr.gb1_bank, fr.gb1_pc, fr.gb2_bank, fr.gb2_pc },
            );
            return error.TestExpectedEqual;
        },
        else => {
            std.debug.print("START UNEXPECTED: {any}\n", .{gb_start});
            return error.TestExpectedEqual;
        },
    }
    const start_snap = lb.snapshot();
    if (state.compareBattle(&battle, &start_snap.gb1, &start_snap.gb2, .turn)) |diff| {
        std.debug.print("START MISMATCH: {s}\n", .{diff.str()});
        return error.TestExpectedEqual;
    }

    var last_res = pkmn_start;
    for (script, 0..) |pair, turn_i| {
        const p1_order = battle.side(.P1).order;
        const p2_order = battle.side(.P2).order;
        const p_res = try battle.update(pair[0], pair[1], &pkmn.gen1.NULL);
        const g_out = lb.step(state.toAction(pair[0], p1_order), state.toAction(pair[1], p2_order));
        last_res = p_res;

        switch (g_out) {
            .turn_start => {
                try expectEqual(p_res, Result.Default);
                const snap = lb.snapshot();
                if (state.compareBattle(&battle, &snap.gb1, &snap.gb2, .turn)) |diff| {
                    std.debug.print("TURN {d} MISMATCH: {s}\n", .{ turn_i + 1, diff.str() });
                    return error.TestExpectedEqual;
                }
            },
            .faint_switch => {
                try expectEqual(p_res, state.toResult(g_out).?);
                const snap = lb.snapshot();
                if (state.compareBattle(&battle, &snap.gb1, &snap.gb2, .faint)) |diff| {
                    std.debug.print("FAINT {d} MISMATCH: {s}\n", .{ turn_i + 1, diff.str() });
                    return error.TestExpectedEqual;
                }
            },
            .battle_end => {
                const r = state.toResult(g_out).?;
                try expectEqual(p_res, r);
                const snap = lb.snapshot();
                if (state.compareBattle(&battle, &snap.gb1, &snap.gb2, .end)) |diff| {
                    std.debug.print("END {d} MISMATCH: {s}\n", .{ turn_i + 1, diff.str() });
                    return error.TestExpectedEqual;
                }
                return .{
                    .result = r,
                    .snap = snap.gb1,
                    .instructions = lb.total_instructions,
                };
            },
            .desync => |d| {
                std.debug.print("TURN {d} DESYNC: {s}\n", .{ turn_i + 1, d.detail.str() });
                return error.TestExpectedEqual;
            },
            .frozen => |fr| {
                std.debug.print(
                    "TURN {d} FROZEN: gb1={x:0>2}:{x:0>4} gb2={x:0>2}:{x:0>4}\n",
                    .{ turn_i + 1, fr.gb1_bank, fr.gb1_pc, fr.gb2_bank, fr.gb2_pc },
                );
                return error.TestExpectedEqual;
            },
            .softlock => |p| {
                std.debug.print("TURN {d} SOFTLOCK: {s}\n", .{ turn_i + 1, @tagName(p) });
                return error.TestExpectedEqual;
            },
        }
    }

    const final_snap = lb.snapshot();
    return .{
        .result = last_res,
        .snap = final_snap.gb1,
        .instructions = lb.total_instructions,
    };
}

test "pkmn.gen1.Battle vs LinkBattle lockstep parity" {
    const f = try Fixture.get();

    const m1: Choice = .{ .type = .Move, .data = 1 };
    const sw2: Choice = .{ .type = .Switch, .data = 2 };
    const pass: Choice = .{};

    // 1. Speed tie 1v1: rng[0] = 128 (P1 host wins tie) vs 127 (P2 wins)
    {
        var b_p1_wins = Helpers.Battle.init(
            1,
            &.{.{ .species = .Mewtwo, .moves = &.{.HyperBeam}, .hp = 1 }},
            &.{.{ .species = .Mewtwo, .moves = &.{.HyperBeam}, .hp = 1 }},
        );
        b_p1_wins.state.rng.src.seed = .{ 128, 250, 220, 10, 250, 220, 10, 10, 10 };
        const res = try runMatchedBattle(f, b_p1_wins, &.{.{ m1, m1 }}, .{});
        try expectEqual(Result.Win, res.result);

        var b_p2_wins = b_p1_wins;
        b_p2_wins.state.rng.src.seed[0] = 127;
        const res2 = try runMatchedBattle(f, b_p2_wins, &.{.{ m1, m1 }}, .{});
        try expectEqual(Result.Lose, res2.result);
    }

    // 2. Voluntary switch + faint replacement switch + strict vs skip_gfx equivalence
    {
        var b = Helpers.Battle.init(
            42,
            &.{
                .{ .species = .Bulbasaur, .moves = &.{ .Tackle, .Growl } },
                .{ .species = .Charmander, .moves = &.{ .Scratch, .Ember } },
            },
            &.{
                .{ .species = .Squirtle, .moves = &.{ .Tackle, .TailWhip }, .hp = 10 },
                .{ .species = .Pikachu, .moves = &.{ .ThunderShock, .Growl } },
            },
        );
        b.state.rng.src.seed = .{ 100, 50, 200, 10, 20, 30, 40, 60, 70 };
        const script = [_][2]Choice{
            .{ sw2, m1 },
            .{ m1, m1 },
            .{ pass, sw2 },
            .{ m1, m1 },
        };
        const strict = try runMatchedBattle(f, b, &script, .{ .skip_gfx = false });
        const fast = try runMatchedBattle(f, b, &script, .{ .skip_gfx = true });
        try expectEqual(strict.result, fast.result);
        try expectEqual(strict.snap, fast.snap);
        try expect(fast.instructions < strict.instructions);
    }

    // 3. Double-KO Explosion: 1v1 Tie AND 2v2 dual faint switch
    {
        var b1 = Helpers.Battle.init(
            7,
            &.{.{ .species = .Electrode, .moves = &.{.Explosion}, .hp = 100 }},
            &.{.{ .species = .Chansey, .moves = &.{.Splash}, .hp = 1 }},
        );
        b1.state.rng.src.seed = .{ 10, 20, 30, 40, 50, 60, 70, 80, 90 };
        const r1 = try runMatchedBattle(f, b1, &.{.{ m1, m1 }}, .{});
        try expectEqual(Result.Tie, r1.result);

        var b2 = Helpers.Battle.init(
            8,
            &.{
                .{ .species = .Electrode, .moves = &.{.Explosion}, .hp = 100 },
                .{ .species = .Pikachu, .moves = &.{.Tackle} },
            },
            &.{
                .{ .species = .Chansey, .moves = &.{.Splash}, .hp = 1 },
                .{ .species = .Rattata, .moves = &.{.Tackle} },
            },
        );
        b2.state.rng.src.seed = .{ 10, 20, 30, 40, 50, 60, 70, 80, 90 };
        const r2 = try runMatchedBattle(f, b2, &.{
            .{ m1, m1 },
            .{ sw2, sw2 },
            .{ m1, m1 },
        }, .{});
        try expectEqual(Result.Default, r2.result);
    }
}

test "log.extractFromPkmn and PrintText event alignment" {
    const f = try Fixture.get();
    const text_syms = &f.syms.text;

    // Construct a synthetic Gen 1 binary log: Crit + SuperEffective + Cant(Recharge) + Faint
    const stream = [_]u8{
        @backingInt(pkmn.protocol.ArgType.Crit),           0x11,
        @backingInt(pkmn.protocol.ArgType.SuperEffective), 0x11,
        @backingInt(pkmn.protocol.ArgType.Cant),           0x01,
        @backingInt(pkmn.protocol.Cant.Recharge),          @backingInt(pkmn.protocol.ArgType.Faint),
        0x11,
    };
    const decoded = log_mod.extractFromPkmn(&stream);
    switch (decoded) {
        .ok => |ev| {
            try expectEqual(@as(usize, 2), ev.len);
            try expectEqual(pokered.Event.crit, ev.items[0]);
            try expectEqual(pokered.Event.cant_recharge, ev.items[1]);
            try expectEqual(@as(usize, 1), ev.eff_len);
            try expectEqual(pokered.EffEvent.super_effective, ev.effs[0]);
            try expectEqual(@as(u8, 1), ev.faints);
        },
        .err => return error.TestExpectedEqual,
    }

    // Synthetic matching PrintText log (with an extra spurious dual-type SE before the real SE)
    var gb_log: pokered.TextLog = .{};
    gb_log.append(.{
        .bank = 0x0F,
        .addr = 0x5000,
        .far_bank = text_syms.super_effective.bank,
        .far_addr = text_syms.super_effective.addr,
    });
    gb_log.append(.{
        .bank = 0x0F,
        .addr = 0x5000,
        .far_bank = text_syms.crit.bank,
        .far_addr = text_syms.crit.addr,
    });
    gb_log.append(.{
        .bank = 0x0F,
        .addr = 0x5000,
        .far_bank = text_syms.super_effective.bank,
        .far_addr = text_syms.super_effective.addr,
    });
    gb_log.append(.{
        .bank = 0x0F,
        .addr = 0x5000,
        .far_bank = text_syms.must_recharge.bank,
        .far_addr = text_syms.must_recharge.addr,
    });
    gb_log.append(.{
        .bank = 0x0F,
        .addr = 0x5000,
        .far_bank = text_syms.enemy_fainted.bank,
        .far_addr = text_syms.enemy_fainted.addr,
    });

    const gb_ev = text_syms.extract(&gb_log);
    try expectEqual(@as(usize, 2), gb_ev.len);
    try expectEqual(pokered.Event.crit, gb_ev.items[0]);
    try expectEqual(pokered.Event.cant_recharge, gb_ev.items[1]);
    try expectEqual(@as(usize, 2), gb_ev.eff_len);
    try expectEqual(@as(u8, 1), gb_ev.faints);

    try expect(log_mod.compareLogs(text_syms, &stream, &gb_log) == null);
}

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

fn initChance(battle: *const Battle) if (pkmn.options.chance)
    pkmn.gen1.Chance(pkmn.Rational(u128))
else
    @TypeOf(pkmn.gen1.chance.NULL) {
    if (!pkmn.options.chance) return pkmn.gen1.chance.NULL;
    var durations: pkmn.gen1.chance.Durations = .{};
    inline for (.{ .P1, .P2 }) |player| {
        var d = durations.get(player);
        for (battle.side(player).pokemon, 0..) |p, i| {
            if (Status.is(p.status, .SLP)) {
                d.sleeps = pkmn.Array(6, u3).set(d.sleeps, i, 1);
            }
        }
    }
    return .{ .probability = .{}, .durations = durations };
}

const Expectation = enum {
    match,
    desync_or_freeze,
    softlock,
};

const Scenario = struct {
    battle: Battle,
    script: []const [2]Choice,
    expect: Expectation = .match,
    expected_final: ?Result = null,
    turn_budget: u64 = pokered.TURN_BUDGET,
};

const M0: Choice = .{ .type = .Move, .data = 0 };
const M1: Choice = .{ .type = .Move, .data = 1 };
const M2: Choice = .{ .type = .Move, .data = 2 };
const M3: Choice = .{ .type = .Move, .data = 3 };
const M4: Choice = .{ .type = .Move, .data = 4 };
const SW2: Choice = .{ .type = .Switch, .data = 2 };
const SW3: Choice = .{ .type = .Switch, .data = 3 };
const PASS: Choice = .{};

fn makeBattle(
    seed: [9]u8,
    p1: []const Helpers.Pokemon,
    p2: []const Helpers.Pokemon,
) Battle {
    var b = Helpers.Battle.init(1, p1, p2);
    b.state.rng.src.seed = seed;
    b.state.rng.src.index = 0;
    return b;
}

fn run(sc: Scenario) !void {
    if (sc.expect != .match and !pkmn.options.desyncs) return error.SkipZigTest;

    const f = try Fixture.get();
    const lb = &f.lb;
    const syms = &f.syms;

    var battle = sc.battle;
    lb.opts.turn_budget = sc.turn_budget;
    const setup = state.toSetup(&battle);
    lb.reset(&setup);

    var log_buf: LogBuf = .{};
    const log = if (pkmn.options.log) log_buf.init() else pkmn.protocol.NULL;
    var chance_ = initChance(&battle);
    var calc_ = if (pkmn.options.calc) pkmn.gen1.Calc{} else pkmn.gen1.calc.NULL;
    var battle_opts = pkmn.battle.options(log, &chance_, &calc_);

    const p_start = try battle.update(.{}, .{}, &battle_opts);
    if (pkmn.options.chance) chance_.reset();
    if (pkmn.options.log) log_buf.reset();
    const g_start = lb.start();
    switch (g_start) {
        .turn_start => try std.testing.expectEqual(Result.Default, p_start),
        else => {
            std.debug.print("start outcome: {any}\n", .{g_start});
            return error.TestExpectedEqual;
        },
    }

    if (state.compareBattle(&battle, &lb.snap1, &lb.snap2, .turn)) |diff| {
        std.debug.print("start state: {s}\n", .{diff.str()});
        return error.TestExpectedEqual;
    }

    var last_res = p_start;
    for (sc.script, 0..) |pair, turn_i| {
        const turn = turn_i + 1;
        const p1_order = battle.side(.P1).order;
        const p2_order = battle.side(.P2).order;
        const p_res = try battle.update(pair[0], pair[1], &battle_opts);
        if (pkmn.options.chance) chance_.reset();
        const pkmn_log_bytes = if (pkmn.options.log) log_buf.written() else &.{};
        defer if (pkmn.options.log) log_buf.reset();
        const g_out = lb.step(state.toAction(pair[0], p1_order), state.toAction(pair[1], p2_order));
        last_res = p_res;

        const is_pkmn_err = p_res.type == .Error;
        const is_gb_err = switch (g_out) {
            .desync, .frozen => true,
            else => false,
        };

        if (is_pkmn_err or is_gb_err) {
            if (sc.expect == .desync_or_freeze and is_pkmn_err and is_gb_err) return;
            std.debug.print(
                "turn {d} error mismatch: pkmn={any} gb={any}\n",
                .{ turn, p_res, g_out },
            );
            return error.TestExpectedEqual;
        }

        if (pkmn.options.log) {
            if (log_mod.compareLogs(&syms.text, pkmn_log_bytes, &lb.text1)) |diff| {
                std.debug.print("turn {d} log: {s}\n", .{ turn, diff.str() });
                return error.TestExpectedEqual;
            }
        }

        switch (g_out) {
            .turn_start => {
                try std.testing.expectEqual(Result.Default, p_res);
                if (state.compareBattle(&battle, &lb.snap1, &lb.snap2, .turn)) |diff| {
                    std.debug.print("turn {d} state: {s}\n", .{ turn, diff.str() });
                    return error.TestExpectedEqual;
                }
            },
            .faint_switch => {
                try std.testing.expectEqual(state.toResult(g_out).?, p_res);
                if (state.compareBattle(&battle, &lb.snap1, &lb.snap2, .faint)) |diff| {
                    std.debug.print("turn {d} faint state: {s}\n", .{ turn, diff.str() });
                    return error.TestExpectedEqual;
                }
            },
            .battle_end => {
                try std.testing.expectEqual(state.toResult(g_out).?, p_res);
                if (state.compareBattle(&battle, &lb.snap1, &lb.snap2, .end)) |diff| {
                    std.debug.print("turn {d} end state: {s}\n", .{ turn, diff.str() });
                    return error.TestExpectedEqual;
                }
                break;
            },
            .softlock => |who| {
                std.debug.print(
                    "turn {d} unexpected softlock on {s}\n",
                    .{ turn, @tagName(state.toPlayer(who)) },
                );
                return error.TestExpectedEqual;
            },
            .desync, .frozen => unreachable,
        }
    }

    if (sc.expect == .softlock) {
        var c1_buf: [pkmn.gen1.CHOICES_SIZE]Choice = undefined;
        var c2_buf: [pkmn.gen1.CHOICES_SIZE]Choice = undefined;
        const n1 = battle.choices(.P1, last_res.p1, &c1_buf);
        const n2 = battle.choices(.P2, last_res.p2, &c2_buf);
        try std.testing.expect(n1 == 0 or n2 == 0);
        const probe1 = n1 == 0;
        const probe2 = n2 == 0;
        const c1 = if (probe1) PASS else c1_buf[0];
        const c2 = if (probe2) PASS else c2_buf[0];
        const g_out = lb.stepWithProbe(
            state.toAction(c1, battle.side(.P1).order),
            state.toAction(c2, battle.side(.P2).order),
            probe1,
            probe2,
        );
        switch (g_out) {
            .softlock => |who| {
                const exp_who: pkmn.Player = if (probe1) .P1 else .P2;
                try std.testing.expectEqual(exp_who, state.toPlayer(who));
                return;
            },
            else => {
                std.debug.print("expected cartridge softlock, got {any}\n", .{g_out});
                return error.TestExpectedEqual;
            },
        }
    }

    if (sc.expect == .desync_or_freeze) {
        std.debug.print("expected desync/freeze, completed normally ({any})\n", .{last_res});
        return error.TestExpectedEqual;
    }

    if (sc.expected_final) |exp| {
        try std.testing.expectEqual(exp, last_res);
    }
}

test "Speed tie (P1 host)" {
    try run(.{
        .battle = makeBattle(
            .{ 128, 250, 220, 10, 250, 220, 10, 10, 10 },
            &.{.{ .species = .Mewtwo, .moves = &.{.HyperBeam}, .hp = 1 }},
            &.{.{ .species = .Mewtwo, .moves = &.{.HyperBeam}, .hp = 1 }},
        ),
        .script = &.{.{ M1, M1 }},
        .expected_final = Result.Win,
    });
}

test "Speed tie (P2 client)" {
    try run(.{
        .battle = makeBattle(
            .{ 127, 250, 220, 10, 250, 220, 10, 10, 10 },
            &.{.{ .species = .Mewtwo, .moves = &.{.HyperBeam}, .hp = 1 }},
            &.{.{ .species = .Mewtwo, .moves = &.{.HyperBeam}, .hp = 1 }},
        ),
        .script = &.{.{ M1, M1 }},
        .expected_final = Result.Lose,
    });
}

test "Quick Attack priority" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 220, 10, 250, 220, 10, 250, 220, 10 },
            &.{.{ .species = .Snorlax, .moves = &.{.QuickAttack}, .hp = 1 }},
            &.{.{ .species = .Electrode, .moves = &.{.HyperBeam}, .hp = 1 }},
        ),
        .script = &.{.{ M1, M1 }},
        .expected_final = Result.Win,
    });
}

test "1/256 miss" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 220, 255, 250, 220, 10, 250, 220, 10 },
            &.{.{ .species = .Electrode, .moves = &.{.Thunderbolt} }},
            &.{.{ .species = .Snorlax, .moves = &.{.BodySlam} }},
        ),
        .script = &.{ .{ M1, M1 }, .{ M1, M1 } },
    });
}

test "Dual-type precedence" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 220, 10, 250, 220, 10, 250, 220, 10 },
            &.{.{ .species = .Charizard, .moves = &.{ .Flamethrower, .Earthquake, .IceBeam } }},
            &.{
                .{ .species = .Gyarados, .moves = &.{ .Surf, .Thunderbolt } },
                .{ .species = .Omastar, .moves = &.{ .Surf, .Blizzard } },
            },
        ),
        .script = &.{ .{ M3, M1 }, .{ M1, SW2 }, .{ M2, M1 } },
    });
}

test "Critical hit + Focus Energy bug" {
    try run(.{
        .battle = makeBattle(
            .{ 1, 220, 10, 20, 220, 10, 15, 220, 10 },
            &.{.{ .species = .Persian, .moves = &.{ .FocusEnergy, .Slash, .BodySlam } }},
            &.{.{ .species = .Snorlax, .moves = &.{ .Reflect, .Amnesia, .Tackle } }},
        ),
        .script = &.{ .{ M1, M1 }, .{ M2, M2 }, .{ M3, M3 } },
    });
}

test "Transform crit rate + PP" {
    try run(.{
        .battle = makeBattle(
            .{ 40, 220, 10, 40, 220, 10, 40, 220, 10 },
            &.{
                .{ .species = .Ditto, .moves = &.{.Transform} },
                .{ .species = .Snorlax, .moves = &.{.Splash} },
            },
            &.{.{ .species = .Electrode, .moves = &.{ .Tackle, .Thunderbolt, .Agility } }},
        ),
        .script = &.{ .{ M1, M3 }, .{ M1, M1 }, .{ SW2, M1 } },
    });
}

test "Confusion self-hit Reflect" {
    try run(.{
        .battle = makeBattle(
            .{ 10, 200, 200, 200, 200, 200, 200, 200, 200 },
            &.{.{ .species = .Alakazam, .moves = &.{ .ConfuseRay, .Reflect, .Splash } }},
            &.{.{ .species = .Machamp, .moves = &.{ .Reflect, .SwordsDance, .Tackle } }},
        ),
        .script = &.{ .{ M1, M1 }, .{ M2, M3 }, .{ M3, M3 }, .{ M3, M3 } },
    });
}

test "Haze resets + status cure" {
    try run(.{
        .battle = makeBattle(
            .{ 10, 220, 10, 250, 220, 10, 250, 220, 10 },
            &.{.{
                .species = .Weezing,
                .moves = &.{ .Haze, .Toxic, .Smokescreen },
                .status = Status.init(.PAR),
            }},
            &.{.{
                .species = .Snorlax,
                .moves = &.{ .Amnesia, .Reflect, .Tackle },
                .status = Status.init(.BRN),
            }},
        ),
        .script = &.{ .{ M3, M1 }, .{ M1, M2 }, .{ M2, M3 } },
    });
}

test "Toxic + Leech Seed counter" {
    try run(.{
        .battle = makeBattle(
            .{ 10, 10, 10, 10, 10, 10, 10, 10, 10 },
            &.{.{ .species = .Venusaur, .moves = &.{ .Toxic, .LeechSeed, .Splash } }},
            &.{.{ .species = .Chansey, .moves = &.{ .Splash, .SoftBoiled } }},
        ),
        .script = &.{ .{ M1, M1 }, .{ M2, M1 }, .{ M3, M1 }, .{ M3, M2 }, .{ M3, M1 } },
    });
}

test "Substitute 1/4 HP glitch" {
    try run(.{
        .battle = makeBattle(
            .{ 100, 100, 100, 100, 100, 100, 100, 100, 100 },
            &.{
                // Chansey max_hp = 703, 703 / 4 = 175
                .{ .species = .Chansey, .moves = &.{.Substitute}, .hp = 175 },
                .{ .species = .Pikachu, .moves = &.{.Tackle} },
            },
            &.{.{ .species = .Snorlax, .moves = &.{.Splash} }},
        ),
        .script = &.{ .{ M1, M1 }, .{ SW2, PASS }, .{ M1, M1 } },
    });
}

test "Substitute + Dream Eater / Mega Drain / Explosion" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 220, 10, 250, 220, 10, 250, 220, 10 },
            &.{.{
                .species = .Gengar,
                .moves = &.{ .Hypnosis, .DreamEater, .MegaDrain, .Explosion },
            }},
            &.{.{ .species = .Chansey, .moves = &.{ .Substitute, .Splash } }},
        ),
        .script = &.{
            .{ M3, M1 }, // Chansey subs? Gengar faster: MegaDrain hits, Chansey sets Sub
            .{ M4, M2 }, // Gengar Explosion breaks Sub -> Gengar survives on cartridge!
            .{ M1, M1 }, // Hypnosis puts Chansey to sleep
            .{ M2, M0 }, // Dream Eater drains sleeping Chansey
        },
    });
}

test "Bide unleash hits Ghost" {
    try run(.{
        .battle = makeBattle(
            .{ 0, 250, 220, 10, 250, 220, 10, 250, 220 },
            &.{.{ .species = .Snorlax, .moves = &.{.Bide} }},
            &.{.{ .species = .Gengar, .moves = &.{ .NightShade, .Splash } }},
        ),
        .script = &.{ .{ M1, M1 }, .{ M0, M1 }, .{ M0, M2 }, .{ M1, M2 } },
    });
}

test "Counter normal reflection" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 220, 10, 250, 220, 10, 250, 220, 10 },
            &.{.{ .species = .Chansey, .moves = &.{ .Counter, .Splash } }},
            &.{.{ .species = .Snorlax, .moves = &.{ .BodySlam, .IceBeam } }},
        ),
        .script = &.{ .{ M1, M1 }, .{ M1, M2 } },
    });
}

test "Wrap switch PP underflow" {
    var b = makeBattle(
        .{ 1, 250, 220, 10, 1, 250, 220, 10, 1 },
        &.{.{ .species = .Dragonite, .moves = &.{ .Wrap, .Tackle } }},
        &.{
            .{ .species = .Chansey, .moves = &.{.Splash} },
            .{ .species = .Snorlax, .moves = &.{.Splash} },
        },
    );
    b.side(.P1).pokemon[0].pp[0] = 1; // 1 PP Wrap -> underflows to 63 if foe switches!
    try run(.{
        .battle = b,
        .script = &.{
            .{ M1, M1 }, // Dragonite uses Wrap (PP 1 -> 0, traps Chansey)
            .{ M0, SW2 }, // Chansey switches -> Dragonite auto-Wraps & underflows PP to 63
            .{ M0, M0 }, // Trapped turn
        },
    });
}

test "Hyper Beam KO vs recharge" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 220, 10, 250, 220, 10, 250, 220, 10 },
            &.{.{ .species = .Tauros, .moves = &.{ .HyperBeam, .Tackle } }},
            &.{
                .{ .species = .Rattata, .moves = &.{.Splash}, .hp = 1 },
                .{ .species = .Snorlax, .moves = &.{.Splash} },
            },
        ),
        .script = &.{
            .{ M1, M1 }, // Hyper Beam KOs Rattata -> no recharge!
            .{ PASS, SW2 }, // P2 sends Snorlax
            .{ M1, M1 }, // Hyper Beam hits Snorlax -> Recharging!
            .{ M0, M1 }, // Tauros must recharge
            .{ M2, M1 }, // Tauros can act normally again
        },
    });
}

test "Rage + Thrash" {
    try run(.{
        .battle = makeBattle(
            .{ 0, 250, 220, 10, 250, 220, 10, 0, 250 },
            &.{.{ .species = .Primeape, .moves = &.{.Rage} }},
            &.{.{ .species = .Tauros, .moves = &.{.Thrash} }},
        ),
        .script = &.{ .{ M1, M1 }, .{ M0, M0 }, .{ M0, M0 }, .{ M0, M1 } },
    });
}

test "Metronome + Mirror Move" {
    try run(.{
        .battle = makeBattle(
            .{ 33, 250, 220, 10, 250, 220, 10, 45, 250 },
            &.{.{ .species = .Clefable, .moves = &.{ .Metronome, .Splash } }},
            &.{.{ .species = .Pidgeot, .moves = &.{ .MirrorMove, .Tackle } }},
        ),
        .script = &.{ .{ M1, M2 }, .{ M2, M1 }, .{ M1, M1 } },
    });
}

test "Fly invulnerability + Swift" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 253, 10, 100, 250, 253, 100, 250, 253 },
            &.{.{
                .species = .Zapdos,
                .moves = &.{ .Fly, .Tackle },
                .status = Status.init(.PAR),
            }},
            &.{.{ .species = .Starmie, .moves = &.{ .Swift, .Thunderbolt } }},
        ),
        .script = &.{
            .{ M1, M2 }, // Starmie Thunderbolt hits, Zapdos not full-PAR (100 >= 63) -> flies up
            .{ M0, M1 }, // Starmie Swift hits flying Zapdos, Zapdos descends (100 >= 63)
            .{ M2, M2 },
        },
    });
}

test "Rest self-sleep + status stat reapply" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 220, 10, 250, 220, 10, 250, 220, 10 },
            &.{.{
                .species = .Snorlax,
                .moves = &.{ .Rest, .Amnesia, .BodySlam },
                .hp = 100,
                .status = Status.init(.BRN),
            }},
            &.{.{
                .species = .Alakazam,
                .moves = &.{ .Agility, .Psychic },
                .status = Status.init(.PAR),
            }},
        ),
        .script = &.{
            .{ M2, M1 }, // Agility reapplies Snorlax's burn; Amnesia reapplies Alakazam's PAR
            .{ M1, M2 }, // Snorlax uses Rest -> full HP, self-sleep 2 turns
            .{ M0, M2 }, // Sleeping turn 1
            .{ M0, M2 }, // Wakes up on turn 2
            .{ M3, M2 }, // Snorlax attacks normally
        },
    });
}

test "Mimic + Disable" {
    try run(.{
        .battle = makeBattle(
            .{ 10, 0, 10, 1, 0, 250, 220, 10, 250 },
            &.{.{ .species = .Alakazam, .moves = &.{ .Disable, .Mimic, .Recover } }},
            &.{.{ .species = .Snorlax, .moves = &.{ .Tackle, .Growl, .Splash } }},
        ),
        .script = &.{ .{ M1, M3 }, .{ M2, M3 }, .{ M3, M3 }, .{ M3, M3 } },
    });
}

test "Struggle at 0 PP" {
    var b = makeBattle(
        .{ 250, 220, 10, 250, 220, 10, 250, 220, 10 },
        &.{.{ .species = .Snorlax, .moves = &.{.Tackle} }},
        &.{.{ .species = .Chansey, .moves = &.{.Splash} }},
    );
    b.side(.P1).pokemon[0].pp[0] = 0;
    try run(.{
        .battle = b,
        .script = &.{ .{ M0, M1 }, .{ M0, M1 } },
    });
}

test "Non-Cleric fainted lead" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 220, 10, 250, 220, 10, 250, 220, 10 },
            &.{
                .{ .species = .Rattata, .moves = &.{.Tackle}, .hp = 0 },
                .{
                    .species = .Pikachu,
                    .moves = &.{.Thunderbolt},
                    .hp = 50,
                    .status = Status.init(.PAR),
                },
            },
            &.{
                .{ .species = .Magikarp, .moves = &.{.Splash}, .hp = 0 },
                .{ .species = .Bulbasaur, .moves = &.{.Tackle}, .status = Status.init(.BRN) },
            },
        ),
        .script = &.{ .{ M1, M1 }, .{ M1, M1 } },
    });
}

test "Multi-hit / Twineedle / OHKO / Conversion / Mist" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 220, 10, 250, 220, 10, 10, 250, 220 },
            &.{.{ .species = .Beedrill, .moves = &.{ .Twineedle, .FuryAttack, .HornDrill } }},
            &.{.{ .species = .Porygon, .moves = &.{ .Conversion, .Mist, .Recover } }},
        ),
        .script = &.{ .{ M1, M1 }, .{ M2, M2 }, .{ M3, M3 } },
    });
}

test "Explosion double-KO tie" {
    try run(.{
        .battle = makeBattle(
            .{ 10, 20, 30, 40, 50, 60, 70, 80, 90 },
            &.{.{ .species = .Electrode, .moves = &.{.Explosion}, .hp = 100 }},
            &.{.{ .species = .Chansey, .moves = &.{.Splash}, .hp = 1 }},
        ),
        .script = &.{.{ M1, M1 }},
        .expected_final = Result.Tie,
    });
}

// =========================================================================
// Known Cartridge Desyncs, Freezes, and Softlocks (Bidirectional checks!)
// =========================================================================

test "Psywave level 1 freeze" {
    try run(.{
        .battle = makeBattle(
            .{ 10, 20, 30, 40, 50, 60, 70, 80, 90 },
            &.{.{ .species = .Alakazam, .level = 1, .moves = &.{.Psywave} }},
            &.{.{ .species = .Chansey, .moves = &.{.Splash} }},
        ),
        .script = &.{.{ M1, M1 }},
        .expect = .desync_or_freeze,
        .turn_budget = 2_000_000,
    });
}

test "Psywave 0-damage desync" {
    try run(.{
        .battle = makeBattle(
            .{ 10, 0, 10, 20, 30, 40, 50, 60, 70 },
            &.{.{ .species = .Alakazam, .level = 100, .moves = &.{.Psywave} }},
            &.{.{ .species = .Chansey, .moves = &.{.Splash} }},
        ),
        .script = &.{.{ M1, M1 }},
        .expect = .desync_or_freeze,
    });
}

test "Division by 0 freeze" {
    var b = makeBattle(
        .{ 250, 220, 10, 250, 220, 10, 250, 220, 10 },
        &.{.{ .species = .Snorlax, .moves = &.{ .Splash, .Tackle } }},
        &.{.{ .species = .Cloyster, .moves = &.{ .Barrier, .Reflect } }},
    );
    b.team(.P2).sets[0].stats.def = 256;
    try run(.{
        .battle = b,
        .script = &.{
            .{ M1, M1 }, // Cloyster Barrier -> Def = 512
            .{ M1, M2 }, // Cloyster Reflect -> Def = 1024 during damage calc
            .{ M2, M2 }, // Snorlax Tackle -> Divide by 0 infinite loop
        },
        .expect = .desync_or_freeze,
        .turn_budget = 2_000_000,
    });
}

test "Hyper Beam + Freeze desync" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 253, 10, 250, 253, 10, 0, 250, 253 },
            &.{.{ .species = .Tauros, .moves = &.{.HyperBeam} }},
            &.{.{ .species = .Articuno, .moves = &.{.IceBeam} }},
        ),
        .script = &.{
            // Tauros Hyper Beam -> Recharging; Articuno Ice Beam freezes Tauros
            .{ M1, M1 },
        },
        .expect = .desync_or_freeze,
    });
}

test "Bide faint low-byte desync" {
    try run(.{
        .battle = makeBattle(
            .{ 1, 250, 220, 10, 250, 220, 10, 250, 220 },
            &.{.{ .species = .Snorlax, .moves = &.{.Bide} }},
            &.{
                .{ .species = .Chansey, .moves = &.{ .NightShade, .Explosion }, .level = 50 },
                .{ .species = .Rattata, .moves = &.{.Splash} },
            },
        ),
        .script = &.{
            .{ M1, M1 }, // Snorlax Bide (3 turns); Chansey Night Shade deals 50 dmg
            .{ M0, M2 }, // Chansey explodes -> FaintEnemyPokemon zeroes only high byte
        },
        .expect = .desync_or_freeze,
    });
}

test "Start frozen thaw desync" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 220, 10, 250, 220, 10, 250, 220, 10 },
            &.{.{ .species = .Charizard, .moves = &.{.Ember} }},
            &.{.{ .species = .Snorlax, .moves = &.{.Tackle}, .status = Status.init(.FRZ) }},
        ),
        .script = &.{
            // Charizard Ember thaws Snorlax before Snorlax ever selected a move
            .{ M1, M0 },
        },
        .expect = .desync_or_freeze,
    });
}

test "Invulnerable Transform desync" {
    try run(.{
        .battle = makeBattle(
            // Turn 1 PAR 100 (>=63 flies up), Turn 2 PAR 10 (<63 stuck invuln), Turn 3 PAR 100
            .{ 100, 10, 100, 100, 100, 100, 100, 100, 100 },
            &.{.{
                .species = .Mew,
                .moves = &.{ .Fly, .Transform },
                .status = Status.init(.PAR),
            }},
            &.{.{ .species = .Snorlax, .moves = &.{.Splash} }},
        ),
        .script = &.{
            .{ M1, M1 },
            .{ M0, M1 },
            .{ M2, M1 },
        },
        .expect = .desync_or_freeze,
    });
}

test "Flinch + Rage desync" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 253, 10, 250, 253, 10, 0, 250, 253 },
            &.{.{ .species = .Tauros, .moves = &.{.Rage} }},
            &.{.{ .species = .Snorlax, .moves = &.{.Headbutt} }},
        ),
        .script = &.{
            .{ M1, M1 }, // Tauros Rage -> USING_RAGE; Snorlax Headbutt flinches Tauros
            .{ M0, M1 }, // Tauros using Rage & Flinched, Snorlax not -> desync
        },
        .expect = .desync_or_freeze,
    });
}

test "Partial trapping Mirror Move switch desync" {
    try run(.{
        .battle = makeBattle(
            .{ 0, 250, 253, 250, 1, 250, 253, 10, 250 },
            &.{.{ .species = .Pidgeot, .moves = &.{ .Splash, .MirrorMove } }},
            &.{
                .{ .species = .Dragonite, .moves = &.{.Wrap} },
                .{ .species = .Snorlax, .moves = &.{.Splash} },
            },
        ),
        .script = &.{
            .{ M1, M1 }, // Pidgeot Splash; Dragonite Wrap misses (acc=250 >= 216)
            .{ M2, M1 }, // Pidgeot Mirror Move -> Wrap hits Dragonite (dur=1 -> 3 turns)
            .{ M0, SW2 }, // Dragonite switches while Pidgeot lastMove points to MirrorMove
        },
        .expect = .desync_or_freeze,
    });
}

test "Counter confusion + paralysis desync" {
    try run(.{
        .battle = makeBattle(
            .{ 10, 3, 200, 10, 10, 10, 250, 253, 10 },
            &.{.{ .species = .Jolteon, .moves = &.{ .Thunderbolt, .Splash } }},
            &.{.{
                .species = .Chansey,
                .level = 35,
                .moves = &.{ .ConfuseRay, .ThunderWave, .Counter },
            }},
        ),
        .script = &.{
            .{ M2, M1 }, // Jolteon Splash; Chansey Confuse Ray (hit=10, dur=3 -> 5 turns)
            .{ M1, M2 }, // Jolteon hits self in confusion (200); Chansey Thunder Wave (10)
            .{ M1, M3 }, // Jolteon clears cfz (10), full PAR (10) -> Counter desync
        },
        .expect = .desync_or_freeze,
    });
}

test "Freeze top move selection desync" {
    var b = makeBattle(
        .{ 60, 253, 10, 0, 250, 253, 10, 250, 253 },
        &.{
            .{ .species = .Slowbro, .moves = &.{ .Psychic, .Amnesia, .Splash } },
            .{ .species = .Spearow, .level = 8, .moves = &.{.Peck} },
        },
        &.{.{ .species = .Mew, .moves = &.{ .Blizzard, .FireBlast } }},
    );
    b.side(.P1).pokemon[0].pp[0] = 0;
    try run(.{
        .battle = b,
        .script = &.{
            .{ M2, M1 }, // Slowbro selects Amnesia (slot 2), Mew Blizzard freezes Slowbro
            .{ SW2, M2 }, // P1 switches to Spearow, Mew Fire Blast KOs Spearow
            .{ SW2, PASS }, // Slowbro switches back in
            .{ M0, M2 }, // Mew Fire Blast thaws Slowbro -> top move Psychic vs Amnesia
        },
        .expect = .desync_or_freeze,
    });
}

test "Transform + Mirror Move PP softlock" {
    var b = makeBattle(
        .{ 10, 128, 10, 10, 10, 250, 253, 255, 10 },
        &.{
            .{ .species = .Ditto, .level = 34, .moves = &.{.Transform} },
            .{ .species = .Koffing, .moves = &.{.Explosion} },
        },
        &.{.{ .species = .Spearow, .level = 23, .moves = &.{ .Growl, .Leer, .MirrorMove } }},
    );
    b.side(.P1).pokemon[0].pp[0] = 1;
    try run(.{
        .battle = b,
        .script = &.{
            .{ M1, M1 }, // Ditto Transforms into Spearow (Transform PP 1->0)
            .{ M3, M1 }, // Ditto Mirror Move -> Growl (puts 1 PP into empty party slot 3)
            .{ SW2, M1 }, // Switch to Koffing, Spearow Growl
            .{ M1, M1 }, // Koffing Explosion misses (roll 255) and faints
            .{ SW2, PASS }, // Ditto returns: slot 1 0 PP, empty slot 3 1 PP -> SOFTLOCK
        },
        .expect = .softlock,
    });
}

test "Disable on Transform + Mirror Move PP freeze" {
    var b = makeBattle(
        .{ 10, 128, 10, 10, 10, 10, 10, 10, 10 },
        &.{
            .{ .species = .Ditto, .level = 34, .moves = &.{.Transform} },
            .{ .species = .Koffing, .moves = &.{.Explosion} },
        },
        &.{
            .{ .species = .Spearow, .level = 23, .moves = &.{ .Growl, .Leer, .MirrorMove } },
            .{ .species = .Drowzee, .level = 23, .moves = &.{.Disable} },
        },
    );
    b.side(.P1).pokemon[0].pp[0] = 1;
    try run(.{
        .battle = b,
        .script = &.{
            .{ M1, M1 }, // Ditto Transforms, Spearow Growl
            .{ M3, M1 }, // Ditto Mirror Move -> Growl (puts 1 PP into empty party slot 3)
            .{ SW2, SW2 }, // Both switch (Koffing vs Drowzee)
            .{ SW2, M1 }, // Ditto switches back in, Drowzee Disable -> infinite loop freeze!
        },
        .expect = .desync_or_freeze,
        .turn_budget = 2_000_000,
    });
}

test "Switch + Haze poison residual order" {
    try run(.{
        .battle = makeBattle(
            .{ 100, 100, 100, 100, 100, 100, 100, 100, 100 },
            &.{
                .{ .species = .Pikachu, .moves = &.{.Splash} },
                .{
                    .species = .Snorlax,
                    .hp = 1,
                    .status = Status.init(.PSN),
                    .moves = &.{.Splash},
                },
            },
            &.{.{ .species = .Electrode, .moves = &.{.Haze} }},
        ),
        .script = &.{.{ SW2, M1 }},
    });
}

test "Stale Quick Attack priority on double switch" {
    try run(.{
        .battle = makeBattle(
            .{ 200, 200, 200, 200, 200, 200, 200, 200, 200 },
            &.{
                .{ .species = .Pikachu, .moves = &.{.QuickAttack} },
                .{
                    .species = .Snorlax,
                    .hp = 1,
                    .status = Status.init(.BRN),
                    .moves = &.{.Splash},
                },
            },
            &.{
                .{ .species = .Electrode, .moves = &.{.Splash} },
                .{
                    .species = .Snorlax,
                    .hp = 1,
                    .status = Status.init(.BRN),
                    .moves = &.{.Splash},
                },
            },
        ),
        .script = &.{
            .{ M1, M1 }, // P1 Pikachu uses Quick Attack -> stale last_selected_move = QuickAttack
            .{ SW2, SW2 }, // Both switch into 1-HP burned Snorlax; P1 goes first via stale QA
            .{ SW2, PASS }, // Faint replacement returns Pikachu
        },
    });
}

test "Auto-selected Binding slot 2 on target switch" {
    try run(.{
        .battle = makeBattle(
            .{ 1, 250, 255, 10, 1, 250, 255, 10, 255 },
            &.{.{ .species = .Dragonite, .moves = &.{ .Splash, .Wrap } }},
            &.{
                .{ .species = .Snorlax, .moves = &.{.Splash} },
                .{ .species = .Chansey, .moves = &.{.Splash} },
            },
        ),
        .script = &.{
            .{ M2, M1 }, // Dragonite uses Wrap (slot 2)
            .{ M0, SW2 }, // Dragonite auto-selects Wrap while Snorlax switches to Chansey
        },
    });
}

test "Disable vs drained 0-PP move desync" {
    var b = makeBattle(
        .{ 10, 250, 255, 10, 10, 0, 10, 255, 10 },
        &.{.{ .species = .Chansey, .moves = &.{ .Splash, .Growl } }},
        &.{.{ .species = .Drowzee, .moves = &.{ .Splash, .Disable } }},
    );
    b.side(.P1).pokemon[0].pp[0] = 1;
    b.side(.P1).pokemon[0].pp[1] = 1;
    try run(.{
        .battle = b,
        .script = &.{
            .{ M1, M1 }, // Chansey drains Splash to 0 PP (wEnemyMonPP still 1)
            .{ M2, M1 }, // Chansey drains Growl to 0 PP (wEnemyMonPP still 1)
            .{ M0, M2 }, // Chansey Struggles, Drowzee Disables -> GB1 fails, GB2 succeeds!
        },
        .expect = .desync_or_freeze,
    });
}

test "Rage 40 BP confusion overwrite" {
    try run(.{
        .battle = makeBattle(
            .{ 200, 200, 10, 10, 10, 200, 10, 200, 200 },
            &.{.{ .species = .Primeape, .moves = &.{.Rage} }},
            &.{.{ .species = .Snorlax, .moves = &.{ .ConfuseRay, .Splash } }},
        ),
        .script = &.{
            .{ M1, M1 }, // Primeape starts Rage (20 BP), Snorlax uses Confuse Ray
            .{ M0, M2 }, // Primeape hits self in confusion (overwrites MovePower = 40!)
            .{ M0, M2 }, // Primeape hits Snorlax with permanently 40 BP Rage
        },
    });
}

test "Sleeping Quick Attack switch-in turn-order desync" {
    try run(.{
        .battle = makeBattle(
            .{ 100, 100, 100, 100, 100, 100, 100, 100, 100 },
            &.{
                .{ .species = .Snorlax, .moves = &.{.Splash} },
                .{
                    .species = .Rhyhorn,
                    .status = Status.slf(2),
                    .moves = &.{ .QuickAttack, .Splash },
                },
            },
            &.{.{ .species = .Electrode, .moves = &.{.Splash} }},
        ),
        .script = &.{
            .{ M1, M1 }, // Snorlax sets wPlayerSelectedMove = Splash
            .{ SW2, M1 }, // Switch to sleeping Rhyhorn (index reset to 1 = Quick Attack)
            .{ M0, M1 }, // GB1 sees Splash (P2 first), GB2 loads Quick Attack (P1 first) -> DESYNC
        },
        .expect = .desync_or_freeze,
    });
}

test "Sleeping Quick Attack speed-tie switch desync" {
    try run(.{
        .battle = makeBattle(
            .{ 100, 100, 100, 100, 100, 100, 100, 100, 100 },
            &.{
                .{ .species = .Snorlax, .moves = &.{.Splash} },
                .{
                    .species = .Electrode,
                    .status = Status.slf(3),
                    .moves = &.{ .QuickAttack, .Splash },
                },
                .{ .species = .Starmie, .moves = &.{.Splash} },
            },
            &.{.{ .species = .Starmie, .moves = &.{.Splash} }},
        ),
        .script = &.{
            .{ M1, M1 }, // Snorlax Splash
            .{ SW2, M1 }, // Switch to sleeping Electrode (outspeeds Starmie)
            .{ M0, M1 }, // Both GBs agree Electrode goes first (no desync yet!)
            .{ SW3, M1 }, // Switch to Starmie (ties speed): GB1 rolls BattleRandom, GB2 skips!
        },
        .expect = .desync_or_freeze,
    });
}

test "Multi-hit breaking Substitute on hit 2+ continues" {
    try run(.{
        .battle = makeBattle(
            .{ 200, 200, 200, 255, 255, 200, 200, 200, 200 },
            &.{.{ .species = .Kangaskhan, .moves = &.{ .Splash, .CometPunch } }},
            &.{.{ .species = .Slowpoke, .moves = &.{ .Substitute, .Splash } }},
        ),
        .script = &.{
            .{ M1, M1 }, // Slowpoke puts up Substitute (95 HP)
            .{ M2, M2 }, // 5-hit Comet Punch breaks Sub on hit 4 and hits Slowpoke on hit 5!
        },
    });
}

test "Multi-hit breaking Substitute on hit 1 skips hit-count roll" {
    try run(.{
        .battle = makeBattle(
            .{ 10, 255, 10, 10, 10, 10, 10, 10, 10 },
            &.{.{ .species = .Kangaskhan, .moves = &.{.CometPunch} }},
            &.{.{ .species = .Diglett, .moves = &.{ .Substitute, .Splash } }},
        ),
        .script = &.{
            .{ M1, M1 }, // Diglett sets 55 HP Sub, Kangaskhan crits Comet Punch -> breaks Sub hit 1
            .{ M1, M2 }, // Next turn verifies RNG stayed 100% in sync (no hit-count roll consumed)
        },
    });
}

test "Counter vs paralyzed non-counterable slot 2 desync" {
    try run(.{
        .battle = makeBattle(
            .{ 200, 250, 255, 10, 10, 250, 10, 255, 10 },
            &.{.{
                .species = .Electrode,
                .status = Status.init(.PAR),
                .moves = &.{ .Tackle, .Toxic },
            }},
            &.{.{ .species = .Chansey, .moves = &.{ .Splash, .Counter } }},
        ),
        .script = &.{
            .{ M1, M1 }, // Electrode uses Tackle (slot 1, counterable), Chansey Splash
            .{ M2, M2 }, // Electrode selects Toxic (slot 2), full-paralyzed -> Counter desync!
        },
        .expect = .desync_or_freeze,
    });
}

test "Leech Seed at 0 HP after Burn" {
    try run(.{
        .battle = makeBattle(
            .{ 10, 10, 10, 10, 10, 10, 10, 10, 10 },
            &.{
                .{
                    .species = .Snorlax,
                    .hp = 1,
                    .status = Status.init(.BRN),
                    .moves = &.{.Splash},
                },
                .{ .species = .Chansey, .moves = &.{.Splash} },
            },
            &.{.{ .species = .Venusaur, .hp = 200, .moves = &.{.LeechSeed} }},
        ),
        .script = &.{
            .{ M1, M1 }, // Venusaur seeds Snorlax; Snorlax burns to 0 HP then Leech Seed logs+heals
            .{ SW2, PASS },
        },
    });
}

test "0-damage Binding continuation builds Rage" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 255, 10, 1, 250, 10, 250, 255, 10 },
            &.{.{ .species = .Weezing, .moves = &.{.Wrap} }},
            &.{.{ .species = .Haunter, .moves = &.{.Rage} }},
        ),
        .script = &.{
            .{ M1, M1 }, // Haunter starts Rage; Weezing Wrap is immune (0 dmg) yet sets Binding
            .{ M0, M0 }, // 0-damage Wrap continuation still builds Haunter's Rage (+1 Atk)
        },
    });
}

test "Thaw stale Hyper Beam desync" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 255, 10, 250, 255, 10, 250, 255, 10 },
            &.{
                .{ .species = .Primeape, .moves = &.{.HyperBeam} },
                .{
                    .species = .Sandshrew,
                    .status = Status.init(.FRZ),
                    .moves = &.{ .SleepPowder, .Splash },
                },
            },
            &.{.{ .species = .Seel, .moves = &.{ .Splash, .Flamethrower } }},
        ),
        .script = &.{
            .{ M1, M1 }, // Primeape uses Hyper Beam (recharging), Seel uses Splash
            .{ M0, M1 }, // Primeape recharges
            .{ SW2, M1 }, // Switch to frozen Sandshrew
            .{ M0, M2 }, // Seel thaws Sandshrew -> GB1=HyperBeam, GB2=SleepPowder
        },
        .expect = .desync_or_freeze,
    });
}

test "Hyper Beam automatic selection via Metronome desync" {
    try run(.{
        .battle = makeBattle(
            .{ 0, 250, 255, 250, 63, 250, 255, 10, 0 },
            &.{.{ .species = .Chansey, .moves = &.{ .SoftBoiled, .Metronome } }},
            &.{.{ .species = .Tentacool, .moves = &.{.Wrap} }},
        ),
        .script = &.{
            .{ M2, M1 }, // Tentacool misses Wrap, Chansey Metronomes Hyper Beam
            .{ M0, M1 }, // Wrap miss clears Recharging -> GB1=HyperBeam, GB2=Metronome
        },
        .expect = .desync_or_freeze,
    });
}

test "Disable Metronome while Raging desync" {
    try run(.{
        .battle = makeBattle(
            .{ 99, 250, 255, 10, 10, 1, 7, 250, 255 },
            &.{.{ .species = .Caterpie, .moves = &.{ .Splash, .Metronome } }},
            &.{.{ .species = .Golduck, .moves = &.{ .Splash, .Disable } }},
        ),
        .script = &.{
            .{ M2, M1 }, // Golduck Splash, Caterpie Metronome -> Rage
            .{ M0, M2 }, // Golduck Disables Metronome -> GB1 uses Rage, GB2 sees Disable
        },
        .expect = .desync_or_freeze,
    });
}

test "Thaw mismatched move stopped by confusion self-hit" {
    try run(.{
        .battle = makeBattle(
            .{ 10, 3, 250, 255, 10, 250, 250, 255, 10 },
            &.{.{ .species = .Slowbro, .status = Status.init(.FRZ), .moves = &.{.Psychic} }},
            &.{.{ .species = .Mew, .moves = &.{ .ConfuseRay, .Ember } }},
        ),
        .script = &.{
            .{ M0, M1 }, // Mew confuses frozen Slowbro
            .{ M0, M2 }, // Mew thaws Slowbro; confusion self-hit stops pre-GetCurrentMove
        },
    });
}

test "Flinch + Rage cleared by KO before check" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 217, 10, 250, 217, 10, 10, 250, 217 },
            &.{.{ .species = .Snorlax, .moves = &.{ .Headbutt, .QuickAttack } }},
            &.{
                .{ .species = .Caterpie, .hp = 200, .moves = &.{.Rage} },
                .{ .species = .Chansey, .moves = &.{.Splash} },
            },
        ),
        .script = &.{
            .{ M1, M1 }, // Caterpie starts Rage; Snorlax Headbutt flinches Caterpie
            .{ M2, M0 }, // Snorlax Quick Attack KOs Caterpie before .FlinchedCheck
            .{ PASS, SW2 },
        },
    });
}

test "Flinch + Rage resynced by re-flinch" {
    try run(.{
        .battle = makeBattle(
            .{ 50, 250, 217, 10, 250, 217, 10, 10, 200 },
            &.{.{ .species = .Chansey, .moves = &.{.Headbutt} }},
            &.{.{ .species = .Chansey, .moves = &.{.Rage} }},
        ),
        .script = &.{
            .{ M1, M1 }, // P2 starts Rage; P1 Headbutt flinches P2
            .{ M1, M0 }, // P1 wins tie and Headbutt re-flinches P2 on both devices
        },
    });
}

test "Flinch + Rage asleep WRAM desync" {
    try run(.{
        .battle = makeBattle(
            .{ 50, 250, 217, 10, 250, 217, 10, 10, 200 },
            &.{.{ .species = .Chansey, .moves = &.{ .Headbutt, .Spore } }},
            &.{.{ .species = .Chansey, .moves = &.{.Rage} }},
        ),
        .script = &.{
            .{ M1, M1 }, // P2 starts Rage; P1 Headbutt flinches P2
            .{ M2, M0 }, // P1 wins tie and Spores P2; Sleep skips .FlinchedCheck -> WRAM desync
        },
        .expect = .desync_or_freeze,
    });
}

test "Psywave 0-damage desync reconverging via Self-Destruct" {
    try run(.{
        .battle = makeBattle(
            .{ 142, 0, 138, 70, 135, 96, 51, 0, 199 },
            &.{
                .{ .species = .Mewtwo, .hp = 100, .moves = &.{.Psywave} },
                .{ .species = .Chansey, .moves = &.{.Splash} },
            },
            &.{
                .{ .species = .Snorlax, .hp = 350, .moves = &.{.SelfDestruct} },
                .{ .species = .Chansey, .moves = &.{.Splash} },
            },
        ),
        .script = &.{
            .{ M1, M1 }, // P1 Psywave rolls 0 (mid-turn desync); P2 Self-Destruct reconverges WRAM
        },
        .expect = .desync_or_freeze,
    });
}

test "Mirror Move partial trapping switch + full paralysis" {
    try run(.{
        .battle = makeBattle(
            .{ 0, 250, 255, 250, 200, 0, 250, 255, 10 },
            &.{.{
                .species = .Pidgeot,
                .status = Status.init(.PAR),
                .moves = &.{ .Agility, .MirrorMove },
            }},
            &.{
                .{ .species = .Moltres, .moves = &.{ .Leer, .FireSpin } },
                .{ .species = .Drowzee, .moves = &.{.Pound} },
            },
        ),
        .script = &.{
            .{ M2, M2 }, // Moltres misses Fire Spin; paralyzed Pidgeot mirrors Fire Spin (Binding)
            .{ M0, SW2 }, // Moltres switches out; Pidgeot is fully paralyzed pre-GetCurrentMove
            .{ M1, M1 }, // Turn 3 continues cleanly in sync
        },
    });
}

test "Full-paralyzed Struggle Counter after Surf" {
    var b = makeBattle(
        .{ 250, 250, 255, 10, 10, 250, 10, 255, 10 },
        &.{.{
            .species = .Starmie,
            .status = Status.init(.PAR),
            .moves = &.{.Surf},
        }},
        &.{.{ .species = .Chansey, .moves = &.{ .Splash, .Counter } }},
    );
    b.side(.P1).pokemon[0].pp[0] = 1;
    try run(.{
        .battle = b,
        .script = &.{
            .{ M1, M1 }, // Starmie uses Surf (drains to 0 PP, deals damage; MoveType=WATER)
            .{ M0, M2 }, // Starmie selects Struggle (skips GetCurrentMove), full-PAR -> fails
        },
    });
}

test "Full-paralyzed Struggle Counter after Tackle" {
    var b = makeBattle(
        .{ 250, 250, 255, 10, 10, 250, 10, 255, 10 },
        &.{.{
            .species = .Starmie,
            .status = Status.init(.PAR),
            .moves = &.{.Tackle},
        }},
        &.{.{ .species = .Chansey, .moves = &.{ .Splash, .Counter } }},
    );
    b.side(.P1).pokemon[0].pp[0] = 1;
    try run(.{
        .battle = b,
        .script = &.{
            .{ M1, M1 }, // Starmie uses Tackle (drains to 0 PP, deals damage; MoveType=NORMAL)
            .{ M0, M2 }, // Starmie selects Struggle (skips GetCurrentMove), full-PAR -> hits
        },
    });
}

test "Disable vs 0-PP move with PP Ups" {
    var b = makeBattle(
        .{ 10, 0, 2, 10, 10, 10, 10, 10, 10 },
        &.{.{ .species = .Chansey, .moves = &.{ .Splash, .Growl } }},
        &.{.{ .species = .Drowzee, .moves = &.{ .Splash, .Disable } }},
    );
    b.side(.P1).pokemon[0].pp[0] = PP.init(1, 3); // drains to 0xC0
    b.side(.P1).pokemon[0].pp[1] = PP.init(5, 3);
    try run(.{
        .battle = b,
        .script = &.{
            .{ M1, M1 }, // Chansey drains Splash (0xC1 -> 0xC0 while wEnemyMonPP stays 0xC1)
            .{ M2, M2 }, // Drowzee Disables slot 1: both see raw byte != 0 -> disables Splash
        },
    });
}

test "Disable + 0-PP move with PP Ups softlock" {
    var b = makeBattle(
        .{ 10, 1, 5, 10, 10, 10, 10, 10, 10 },
        &.{.{ .species = .Chansey, .moves = &.{ .Splash, .Growl } }},
        &.{.{ .species = .Drowzee, .moves = &.{ .Splash, .Disable } }},
    );
    b.side(.P1).pokemon[0].pp[0] = PP.init(1, 3); // drains to 0xC0
    b.side(.P1).pokemon[0].pp[1] = PP.init(5, 3);
    try run(.{
        .battle = b,
        .script = &.{
            .{ M1, M1 }, // Chansey drains Splash to 0xC0
            .{ M2, M2 }, // Drowzee Disables Growl -> Splash 0xC0 triggers softlock!
        },
        .expect = .softlock,
    });
}

test "Transform + Mirror Move bit-6 PP carry Disable" {
    var b = makeBattle(
        .{ 10, 10, 10, 10, 1, 2, 10, 10, 10 },
        &.{
            .{ .species = .Mew, .moves = &.{ .Transform, .Splash } },
            .{ .species = .Chansey, .moves = &.{.Splash} },
        },
        &.{
            .{ .species = .Spearow, .moves = &.{ .Growl, .MirrorMove } },
            .{ .species = .Drowzee, .moves = &.{.Disable} },
        },
    );
    b.side(.P1).pokemon[0].pp[1] = PP.init(63, 0); // Mirror Move increments 0x3F -> 0x40
    try run(.{
        .battle = b,
        .script = &.{
            .{ M1, M1 }, // Mew Transforms into Spearow; Spearow uses Growl
            .{ M2, M1 }, // Transformed Mew Mirror Moves -> stored slot 2 PP 0x3F -> 0x40
            .{ SW2, SW2 }, // Switch both out
            .{ SW2, M1 }, // Mew returns (slot 2 PP = 0x40); Drowzee Disables slot 2 cleanly
        },
    });
}

test "Thaw mismatched Charge release desync" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 250, 250, 250, 250, 250, 250, 250, 250 },
            &.{.{ .species = .Rapidash, .moves = &.{ .Ember, .Splash } }},
            &.{
                .{ .species = .Charmeleon, .hp = 1, .moves = &.{.SolarBeam} },
                .{ .species = .Spearow, .status = Status.init(.FRZ), .moves = &.{.RazorWind} },
            },
        ),
        .script = &.{
            .{ M1, M1 }, // Rapidash KOs Charmeleon (selected SolarBeam)
            .{ PASS, SW2 }, // P2 sends in frozen Spearow (slot 1 = RazorWind)
            .{ M1, M0 }, // Ember thaws Spearow -> both ChargeEffect (no invuln) in sync
            .{ M2, M0 }, // Release turn: GB2 uses SolarBeam, GB1 uses RazorWind -> DESYNC
        },
        .expect = .desync_or_freeze,
    });
}

test "Thaw mismatched Charge interrupted by paralysis Counter desync" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 250, 250, 250, 250, 250, 10, 250, 250 },
            &.{.{ .species = .Rapidash, .moves = &.{ .Ember, .Glare, .Counter } }},
            &.{
                .{ .species = .Charmeleon, .hp = 1, .moves = &.{.SolarBeam} },
                .{ .species = .Spearow, .status = Status.init(.FRZ), .moves = &.{.RazorWind} },
                .{ .species = .Chansey, .moves = &.{.Splash} },
            },
        ),
        .script = &.{
            .{ M1, M1 }, // Rapidash KOs Charmeleon (selected SolarBeam)
            .{ PASS, SW2 }, // P2 sends in frozen Spearow (slot 1 = RazorWind)
            .{ M1, M0 }, // Ember thaws Spearow -> ChargeEffect (GB2=SolarBeam, GB1=RazorWind)
            .{ M2, M0 }, // Glare full-PARs Spearow (clears Charging, preserves Move* mismatch)
            .{ M3, SW3 }, // Counter sees GB1 RazorWind (Normal) vs GB2 SolarBeam (Grass) -> DESYNC
        },
        .expect = .desync_or_freeze,
    });
}

test "Thaw mismatched Charge KO before release" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 250, 250, 250, 250, 250, 250, 250, 250 },
            &.{.{ .species = .Rapidash, .moves = &.{ .Ember, .FireBlast } }},
            &.{
                .{ .species = .Charmeleon, .hp = 1, .moves = &.{.SolarBeam} },
                .{
                    .species = .Spearow,
                    .hp = 120,
                    .status = Status.init(.FRZ),
                    .moves = &.{.RazorWind},
                },
            },
        ),
        .script = &.{
            .{ M1, M1 }, // Rapidash KOs Charmeleon (selected SolarBeam)
            .{ PASS, SW2 }, // P2 sends in frozen Spearow (slot 1 = RazorWind)
            .{ M1, M0 }, // Ember thaws Spearow -> ChargeEffect in sync
            .{ M2, M0 }, // Fire Blast KOs Spearow before release -> clean Win, no desync
        },
        .expected_final = Result.Win,
    });
}

test "Thaw mismatched Charge invulnerability desync" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 250, 250, 250, 250, 250, 250, 250, 250 },
            &.{.{ .species = .Rapidash, .moves = &.{ .Ember, .Splash } }},
            &.{
                .{ .species = .Charmeleon, .hp = 1, .moves = &.{.Fly} },
                .{ .species = .Spearow, .status = Status.init(.FRZ), .moves = &.{.RazorWind} },
            },
        ),
        .script = &.{
            .{ M1, M1 }, // Rapidash KOs Charmeleon (selected Fly)
            .{ PASS, SW2 }, // P2 sends in frozen Spearow (slot 1 = RazorWind)
            .{ M1, M0 }, // Ember thaws Spearow -> GB2 INVULNERABLE (Fly) vs GB1 (RazorWind)
        },
        .expect = .desync_or_freeze,
    });
}

test "Psywave 0-damage desync reconverging via confusion self-KO" {
    try run(.{
        .battle = makeBattle(
            .{ 10, 2, 10, 10, 0, 200, 10, 10, 10 },
            &.{.{ .species = .Mewtwo, .moves = &.{ .ConfuseRay, .Psywave } }},
            &.{
                .{ .species = .Magnemite, .hp = 3, .moves = &.{.Splash} },
                .{ .species = .Chansey, .moves = &.{.Splash} },
            },
        ),
        .script = &.{
            .{ M1, M1 }, // Mewtwo confuses Magnemite; Magnemite does not self-hit
            .{ M2, M1 }, // Psywave 0: GB1 rerolls+KOs; GB2 deals 0 then confusion self-KOs
        },
        .expect = .desync_or_freeze,
    });
}

test "Disable PP desync reconverging via Thrash RNG" {
    var b = makeBattle(
        .{ 1, 200, 221, 10, 10, 0, 2, 180, 204 },
        &.{.{ .species = .Venomoth, .moves = &.{ .Disable, .Splash } }},
        &.{
            .{
                .species = .Nidoking,
                .hp = 45,
                .status = Status.init(.PSN),
                .moves = &.{ .Splash, .Thrash, .Growl, .Psybeam },
            },
            .{ .species = .Chansey, .moves = &.{.Splash} },
        },
    );
    b.side(.P2).pokemon[0].pp[0] = 1; // 0 PP Ups, 1 PP -> 0x00 on GB2, stays 0x01 on GB1
    try run(.{
        .battle = b,
        .script = &.{
            .{ M2, M1 }, // Nidoking drains Splash to 0x00 on GB2 (0x01 on GB1), takes 22 PSN
            .{ M2, M2 }, // Nidoking starts Thrash (3 turns), takes 22 PSN (hp=1)
            .{ M1, M0 }, // Disable picks slot 0 vs 2; Thrash resyncs rng_index before PSN KO
        },
        .expect = .desync_or_freeze,
    });
}

test "Glitch Move 0x00 vs Fissure miss" {
    try run(.{
        .battle = makeBattle(
            .{ 10, 250, 255, 10, 250, 255, 200, 250, 255 },
            &.{.{
                .species = .Mew,
                .status = Status.init(.FRZ),
                .moves = &.{ .Fissure, .Splash },
            }},
            &.{.{ .species = .Mew, .moves = &.{ .Ember, .MirrorMove } }},
        ),
        .script = &.{
            .{ M0, M1 }, // P2 wins tie (10), Ember thaws P1; 0x00 vs Fissure misses (200 >= 80)
            .{ M2, M2 }, // Turn 2 continues in sync; Mirror Move copies Fissure (wPlayerUsedMove)
        },
    });
}

test "Glitch Move 0x00 vs Fissure hit desync" {
    try run(.{
        .battle = makeBattle(
            .{ 10, 250, 255, 10, 250, 255, 10, 250, 255 },
            &.{.{
                .species = .Mew,
                .status = Status.init(.FRZ),
                .moves = &.{ .Fissure, .Splash },
            }},
            &.{.{ .species = .Mew, .moves = &.{.Ember} }},
        ),
        .script = &.{
            .{ M0, M1 }, // P2 wins tie, Ember thaws P1; 0x00 vs Fissure hits (10 < 76) -> DESYNC
        },
        .expect = .desync_or_freeze,
    });
}

test "Glitch Move 0x00 vs Fissure slower user desync" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 255, 10, 250, 255, 200, 250, 255, 200 },
            &.{.{
                .species = .Snorlax,
                .status = Status.init(.FRZ),
                .moves = &.{ .Fissure, .Splash },
            }},
            &.{.{ .species = .Mew, .moves = &.{.Ember} }},
        ),
        .script = &.{
            .{ M0, M1 }, // Ember thaws slower Snorlax -> Fissure fails speed check -> DESYNC
        },
        .expect = .desync_or_freeze,
    });
}

test "Glitch Move 0x00 vs Fissure Flying target desync" {
    try run(.{
        .battle = makeBattle(
            .{ 10, 250, 255, 10, 250, 255, 200, 250, 255 },
            &.{.{
                .species = .Mew,
                .status = Status.init(.FRZ),
                .moves = &.{ .Fissure, .Splash },
            }},
            &.{.{ .species = .Charizard, .moves = &.{.Ember} }},
        ),
        .script = &.{
            .{ M0, M1 }, // Charizard wins tie, Ember thaws Mew -> Ground immunity -> DESYNC
        },
        .expect = .desync_or_freeze,
    });
}

test "Hyper Beam + Freeze cleared by Leech Seed KO" {
    try run(.{
        .battle = makeBattle(
            .{ 10, 250, 255, 10, 250, 255, 10, 0, 250 },
            &.{.{ .species = .Exeggutor, .moves = &.{ .LeechSeed, .IceBeam } }},
            &.{
                .{ .species = .Krabby, .hp = 109, .moves = &.{.HyperBeam} },
                .{ .species = .Chansey, .moves = &.{.Splash} },
            },
        ),
        .script = &.{
            .{ M1, M1 }, // Exeggutor seeds Krabby; Krabby Hyper Beam (Recharging), takes 16 Seed
            .{ M2, M0 }, // Exeggutor Ice Beam freezes Krabby (0 < 26); Krabby FRZ then faints Seed
            .{ PASS, SW2 }, // Clean replacement, no desync
        },
    });
}

test "Flinch + Rage cleared at battle end by Poison" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 255, 10, 250, 255, 10, 10, 250, 255 },
            &.{
                .{
                    .species = .Farfetchd,
                    .hp = 19,
                    .status = Status.init(.PSN),
                    .moves = &.{.LowKick},
                },
                .{
                    .species = .Jolteon,
                    .hp = 11,
                    .status = Status.init(.PSN),
                    .moves = &.{.Dig},
                },
            },
            &.{.{ .species = .Zapdos, .moves = &.{.Rage} }},
        ),
        .script = &.{
            .{ M1, M1 }, // Zapdos uses Rage; Farfetch'd Low Kick flinches Zapdos, faints to PSN
            .{ SW2, PASS }, // P1 sends in last mon Jolteon
            .{ M1, M0 }, // Jolteon Digs then faints to PSN -> battle ends cleanly (Lose)
        },
        .expected_final = Result.Lose,
    });
}

test "Hyper Beam + Freeze cleared at battle end by Poison" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 255, 10, 250, 255, 10, 0, 250, 255 },
            &.{.{
                .species = .Lapras,
                .hp = 200,
                .status = Status.init(.PSN),
                .moves = &.{.Blizzard},
            }},
            &.{.{ .species = .Tauros, .moves = &.{.HyperBeam} }},
        ),
        .script = &.{
            .{ M1, M1 }, // Tauros Hyper Beam (Recharging), Lapras Blizzard freezes then faints PSN
        },
        .expected_final = Result.Lose,
    });
}

test "Metronome Wrap switch + full paralysis Counter" {
    try run(.{
        .battle = makeBattle(
            .{ 200, 35, 1, 250, 255, 10, 10, 10, 250 },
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
        ),
        .script = &.{
            .{ M1, M1 }, // Alakazam Splash; Haunter Metronome -> Wrap (Normal, 3 turns)
            .{ M0, SW2 }, // P2 switches to Dragonair (wSelected=METRONOME); Haunter full-PAR
            .{ SW2, M1 }, // P1 switches to Wartortle; Dragonair Dragon Rage (wDamage = 40)
            .{ SW2, M2 }, // P1 switches to Haunter; Dragonair Counter succeeds on both (80 dmg)
        },
    });
}

test "Offensive stat 1024..1027 rollover to 0" {
    try run(.{
        .battle = makeBattle(
            .{ 250, 220, 10, 10, 250, 220, 10, 250, 10 },
            &.{.{
                .species = .Porygon,
                .level = 58,
                .stats = .{},
                .moves = &.{ .Recover, .Psychic, .Sharpen },
            }},
            &.{.{
                .species = .Mewtwo,
                .level = 99,
                .stats = .{
                    .hp = 0xFFFF,
                    .atk = 0xFFFF,
                    .def = 0xFFFF,
                    .spe = 0xFFFF,
                    .spc = 12 * 12,
                },
                .moves = &.{ .Amnesia, .Recover, .Psychic },
            }},
        ),
        .script = &.{
            .{ M1, M1 }, // Mewtwo Amnesia (+2, 684); Porygon Recover (fail)
            .{ M1, M1 }, // Mewtwo Amnesia (+4, 999); Porygon Recover (fail)
            .{ M1, M1 }, // Mewtwo Amnesia (+5, 999 fail); Porygon Recover (fail)
            .{ M2, M2 }, // Mewtwo Recover (fail); Porygon Psychic drops Spc -> +4 (1026)
            .{ M3, M3 }, // Mewtwo Psychic with Spc=1026 (hl/4=0x0100 -> l=0); Porygon Sharpen
        },
    });
}
