const DEBUG = @import("../common/debug.zig").print;

const chance = @import("chance.zig");
const common = @import("../common/data.zig");
const data = @import("data.zig");
const optional = @import("../common/optional.zig");
const pkmn = @import("../pkmn.zig");
const protocol = @import("../common/protocol.zig");
const rational = @import("../common/rational.zig");
const std = @import("std");
const util = @import("../common/util.zig");

const Action = chance.Action;
const Actions = chance.Actions;
const assert = std.debug.assert;
const Chance = chance.Chance;
const Choice = common.Choice;
const Duration = chance.Duration;
const Durations = chance.Durations;
const enabled = pkmn.options.calc;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualSlices = std.testing.expectEqualSlices;
const isPointerTo = util.isPointerTo;
const Observation = chance.Observation;
const Optional = optional.Optional;
const Player = common.Player;
const PointerType = util.PointerType;
const Rational = rational.Rational;
const Result = common.Result;
const Sleeps = chance.Sleeps;

const tty = true; // DEBUG
const summary = false; // DEBUG

/// Information relevant to damage calculation that occured during a Generation I battle `update`.
pub const Summaries = extern struct {
    /// Relevant information for Player 1.
    p1: Summary = .{},
    /// Relevant information for Player 2.
    p2: Summary = .{},

    comptime {
        assert(@sizeOf(Summaries) == 12);
    }

    /// Returns the `Summary` for the given `player`.
    pub fn get(self: anytype, player: Player) PointerType(@TypeOf(self), Summary) {
        assert(isPointerTo(self, Summaries));
        return if (player == .P1) &self.p1 else &self.p2;
    }
};

/// Information relevant to damage calculation that occured during a Generation I battle `update`
/// for a single player.
pub const Summary = extern struct {
    /// The computed raw damage values.
    damage: Damage = .{},

    /// Intermediate raw damage values computed during a calculation.
    pub const Damage = extern struct {
        /// The base computed damage before the damage roll is applied.
        base: u16 = 0,
        /// The final computed damage that gets applied to the Pokémon. May exceed the target's HP
        // (to determine the *actual* damage done compare the target's stored HP before and after).
        final: u16 = 0,
        /// Whether higher direct damage will saturate / result in the same outcome (e.g. additional
        /// direct damage gets ignored due to it already breaking a Substitute or causing the target
        /// to faint). Note that this field does not get set in scenarios where the target would
        /// only be guaranteed to faint due to some sort of subsequent recoil or residual damage.
        capped: bool = false,

        // NOTE: 15 bits padding

        comptime {
            assert(@sizeOf(Damage) == 6);
        }
    };

    comptime {
        assert(@sizeOf(Summary) == 6);
    }
};

/// Allows for forcing the value of specific RNG events during a Generation I battle `update` via
/// `overrides` and tracks `summaries` of information relevant to damage calculation.
pub const Calc = struct {
    /// Overrides the normal behavior of the RNG during an `update` to force specific outcomes.
    overrides: Actions = .{},
    /// Information relevant to damage calculation.
    summaries: Summaries = .{},

    pub fn overridden(
        self: Calc,
        player: Player,
        comptime field: Action.Field,
    ) ?@FieldType(Action, @tagName(field)) {
        if (!enabled) return null;

        const val = @field(self.overrides.get(player), @tagName(field));
        return if (switch (@typeInfo(@TypeOf(val))) {
            .@"enum" => val != .None,
            .int => val != 0,
            else => unreachable,
        }) val else null;
    }

    pub fn confusion(self: *Calc, player: Player) void {
        if (!enabled) return;

        if (chance.unhazed(self.overrides.get(player).confusion) == .started) {
            self.overrides.get(player).confusion = .None;
        }
    }

    pub fn base(self: *Calc, player: Player, val: u16) void {
        if (!enabled) return;

        self.summaries.get(player).damage.base = val;
    }

    pub fn final(self: *Calc, player: Player, val: u16) void {
        if (!enabled) return;

        self.summaries.get(player).damage.final = val;
    }

    pub fn capped(self: *Calc, player: Player) void {
        if (!enabled) return;

        self.summaries.get(player).damage.capped = true;
    }
};

/// Null object pattern implementation of Generation I `Calc` which does nothing, though damage
/// calculator support should additionally be turned off entirely via `options.calc`.
pub const NULL: Null = .{};

const Null = struct {
    pub fn overridden(
        self: Null,
        player: Player,
        comptime field: Action.Field,
    ) ?@FieldType(Action, @tagName(field)) {
        _ = .{ self, player };
        return null;
    }

    pub fn confusion(self: Null, player: Player) void {
        _ = .{ self, player };
    }

    pub fn base(self: Null, player: Player, val: u16) void {
        _ = .{ self, player, val };
    }

    pub fn final(self: Null, player: Player, val: u16) void {
        _ = .{ self, player, val };
    }

    pub fn capped(self: Null, player: Player) void {
        _ = .{ self, player };
    }
};

pub const Stats = struct {
    frontier: usize = 0,
    updates: usize = 0,
    seen: usize = 0,
    saved: usize = 0,
};

pub const Options = struct {
    durations: Durations,
    seed: ?u64 = null,
    cap: bool = false,
};

pub const MAX_FRONTIER = 90;

pub fn transitions(
    state: anytype,
    teams: *const data.Teams,
    c1: Choice,
    c2: Choice,
    allocator: std.mem.Allocator,
    out: ?*std.Io.Writer,
    err: *std.Io.Writer,
    options: Options,
) !?Stats {
    var stats: Stats = .{};

    const cap = options.cap;

    var seen: std.array_hash_map.Auto(Actions, void) = .empty;
    defer seen.deinit(allocator);
    var frontier: std.array_list.Aligned(Actions, null) = .empty;
    defer frontier.deinit(allocator);

    const d = options.durations;

    var opts = pkmn.battle.options(
        protocol.NULL,
        Chance(Rational(u128)){ .probability = .{}, .durations = d },
        Calc{},
    );

    var s = state;
    _ = try s.update(teams, c1, c2, &opts);
    stats.updates += 1;

    if (opts.chance.actions.p1.metronome != .None or opts.chance.actions.p2.metronome != .None) {
        return null;
    }

    const p1 = s.side(.P1);
    const p2 = s.side(.P2);
    const p1_lvl = teams.p1.stored(p1).level;
    const p2_lvl = teams.p2.stored(p2).level;

    var p: Rational(u256) = .{ .p = 0, .q = 1 };
    try frontier.append(allocator, opts.chance.actions);

    var i: usize = 0;
    while (i < frontier.items.len) : (i += 1) {
        const f = frontier.items[i];
        const saved = stats.saved;

        try debug(out, f, .{
            .shape = true,
            .color = i,
            .bold = true,
            .background = true,
            .indent = false,
        });

        var a: Actions = .{
            .p1 = .{ .duration = f.p1.duration },
            .p2 = .{ .duration = f.p2.duration },
        };

        // zig fmt: off
        for (Rolls.speedTie(f.p1)) |tie| { a.p1.speed_tie = tie; a.p2.speed_tie = tie;
        for (Rolls.sleep(f.p1, d.p1)) |p1_slp| { a.p1.sleep = p1_slp;
        for (Rolls.sleep(f.p2, d.p2)) |p2_slp| { a.p2.sleep = p2_slp;
        for (Rolls.disable(f.p1, d.p1, p1_slp)) |p1_dis| { a.p1.disable = p1_dis;
        for (Rolls.disable(f.p2, d.p2, p2_slp)) |p2_dis| { a.p2.disable = p2_dis;
        for (Rolls.attacking(f.p1, d.p1, p1_slp)) |p1_atk| { a.p1.attacking = p1_atk;
        for (Rolls.attacking(f.p2, d.p2, p2_slp)) |p2_atk| { a.p2.attacking = p2_atk;
        for (Rolls.confusion(f.p1, d.p1, tie, p1_atk, p1_slp)) |p1_cfz| { a.p1.confusion = p1_cfz;
        for (Rolls.confusion(f.p2, d.p2, tie, p2_atk, p2_slp)) |p2_cfz| { a.p2.confusion = p2_cfz;
        for (Rolls.confused(f.p1, p1_cfz)) |p1_cfzd| { a.p1.confused = p1_cfzd;
        for (Rolls.confused(f.p2, p2_cfz)) |p2_cfzd| { a.p2.confused = p2_cfzd;
        for (Rolls.paralyzed(f.p1, p1_cfzd)) |p1_par| { a.p1.paralyzed = p1_par;
        for (Rolls.paralyzed(f.p2, p2_cfzd)) |p2_par| { a.p2.paralyzed = p2_par;
        for (Rolls.binding(f.p1, d.p1, p1_par)) |p1_bind| { a.p1.binding = p1_bind;
        for (Rolls.binding(f.p2, d.p2, p2_par)) |p2_bind| { a.p2.binding = p2_bind;
        for (Rolls.hit(f.p1, p1_par)) |p1_hit| { a.p1.hit = p1_hit;
        for (Rolls.hit(f.p2, p2_par)) |p2_hit| { a.p2.hit = p2_hit;
        for (Rolls.psywave(f.p1, p1_lvl, p1_hit)) |p1_psywave| { a.p1.psywave = p1_psywave;
        for (Rolls.psywave(f.p2, p2_lvl, p2_hit)) |p2_psywave| { a.p2.psywave = p2_psywave;
        for (Rolls.moveSlot(f.p1, p1_hit)) |p1_slot| { a.p1.move_slot = p1_slot;
        for (Rolls.moveSlot(f.p2, p2_hit)) |p2_slot| { a.p2.move_slot = p2_slot;
        for (Rolls.multiHit(f.p1, p1_hit)) |p1_multi| { a.p1.multi_hit = p1_multi;
        for (Rolls.multiHit(f.p2, p2_hit)) |p2_multi| { a.p2.multi_hit = p2_multi;
        for (Rolls.secondaryChance(f.p1, p1_hit)) |p1_sec| { a.p1.secondary_chance = p1_sec;
        for (Rolls.secondaryChance(f.p2, p2_hit)) |p2_sec| { a.p2.secondary_chance = p2_sec;
        for (Rolls.criticalHit(f.p1, p1_hit)) |p1_crit| { a.p1.critical_hit = p1_crit;
        for (Rolls.criticalHit(f.p2, p2_hit)) |p2_crit| { a.p2.critical_hit = p2_crit;

        var p1_dmg = Rolls.damage(f.p1, p1_hit);
        while (p1_dmg.min < p1_dmg.max) : (p1_dmg.min += 1) {
            a.p1.damage = @intCast(p1_dmg.min);

            var p2_dmg = Rolls.damage(f.p2, p2_hit);

            const p1_min: u9 = @intCast(p1_dmg.min);
            const p2_min: u9 = @intCast(p2_dmg.min);

            while (p2_dmg.min < p2_dmg.max) : (p2_dmg.min += 1) {
                a.p2.damage = @intCast(p2_dmg.min);

                opts.calc.overrides = a;
                opts.calc.summaries = .{};
                opts.chance = .{ .probability = .{}, .durations = d };
                const q = &opts.chance.probability;

                s = state;
                _ = try s.update(teams, c1, c2, &opts);

                stats.updates += 1;

                if (opts.chance.actions.p1.metronome != .None or
                    opts.chance.actions.p2.metronome != .None) return null;

                const summaries = &opts.calc.summaries;
                const p1_max: u9 = if (p2_dmg.min != p2_min)
                    @intCast(p1_dmg.min)
                else
                    Rolls.coalesce(.P1, @as(u8, @intCast(p1_dmg.min)), summaries, cap);
                const p2_max: u9 =
                    Rolls.coalesce(.P2, @as(u8, @intCast(p2_dmg.min)), summaries, cap);

                if (opts.chance.actions.matches(f)) {
                    if (!opts.chance.actions.relax().eql(a)) {
                        if (!summary) {
                            try debug(out, opts.chance.actions, .{
                                .p1_max = p1_max,
                                .p2_max = p2_max,
                                .color = i,
                                .dim = true,
                            });
                        }

                        p1_dmg.min = p1_max;
                        p2_dmg.min = p2_max;
                        continue;
                    }

                    if (!summary) {
                        try debug(out, opts.chance.actions, .{
                            .p1_max = p1_max,
                            .p2_max = p2_max,
                            .color = i,
                        });
                    }

                    for (p1_min..p1_max + 1) |p1d| {
                        for (p2_dmg.min..p2_max + 1) |p2d| {
                            var acts = opts.chance.actions;
                            acts.p1.damage = @intCast(p1d);
                            acts.p2.damage = @intCast(p2d);
                            if ((try seen.getOrPut(allocator, acts)).found_existing) {
                                die(err, "already seen {f}", .{acts}, options.seed);
                                return error.TestUnexpectedResult;
                            }
                        }
                    }
                    if (p1_max != p1_min) try q.update(p1_max - p1_min + 1, 1);
                    if (p2_max != p2_dmg.min) try q.update(p2_max - p2_dmg.min + 1, 1);

                    q.reduce();
                    try p.add(q);
                    p.reduce();

                    stats.saved += 1;

                    if (p.q < p.p) {
                        die(err, "improper fraction {f}", .{p}, options.seed);
                        return error.TestUnexpectedResult;
                    }
                } else {
                    if (!opts.chance.actions.matchesAny(frontier.items, i)) {
                        try frontier.append(allocator, opts.chance.actions);

                        try debug(out, opts.chance.actions, .{
                            .p1_max = p1_max,
                            .p2_max = p2_max,
                            .dim = true,
                            .newline = false,
                        });
                        if (out) |w| try w.writeAll(" → ");
                        try debug(out, opts.chance.actions, .{
                            .shape = true,
                            .color = frontier.items.len - 1,
                            .dim = true,
                            .background = true,
                            .indent = false,
                        });
                    } else if (!summary) {
                        try debug(out, opts.chance.actions, .{
                            .p1_max = p1_max,
                            .p2_max = p2_max,
                            .dim = true,
                        });
                    }
                }

                p1_dmg.min = p1_max;
                p2_dmg.min = p2_max;
            }

        }}}}}}}}}}}}}}}}}}}}}}}}}}}}
        // zig fmt: on

        assert(stats.saved > saved);
    }

    assert(frontier.items.len == i);
    stats.frontier = i;

    stats.seen = seen.count();

    p.reduce();
    if (p.p != 1 or p.q != 1) {
        die(err, "expected 1, found {f}", .{p}, options.seed);
        return error.TestExpectedEqual;
    }

    return stats;
}

pub fn update(
    battle: anytype,
    c1: Choice,
    c2: Choice,
    options: anytype,
    allocator: std.mem.Allocator,
    out: ?*std.Io.Writer,
    err: *std.Io.Writer,
    transition: bool,
) !Result {
    const durations = options.chance.durations;
    options.chance.reset();

    if (!pkmn.options.chance or !pkmn.options.calc) return battle.update(c1, c2, options);

    const original = battle.*;

    // Perfom the actual update
    const result = battle.update(c1, c2, options);
    var overrides = options.chance.actions;
    const updated = options.chance.durations;

    if (transition) {
        // Ensure we can generate all transitions from the same original state
        // (we must change the battle's RNG from a FixedRNG to a PRNG because
        // the transitions function relies on RNG for discovery of states)
        if (try transitions(unfix(original.state), &original.teams, c1, c2, allocator, out, err, .{
            .durations = durations,
            .cap = true,
        })) |stats| try expect(stats.frontier <= MAX_FRONTIER);
    }

    // Demonstrate that we can produce the same state by forcing the RNG to behave the
    // same as we observed.
    var override = pkmn.battle.options(
        protocol.NULL,
        Chance(Rational(u128)){ .probability = .{}, .durations = durations },
        Calc{ .overrides = overrides },
    );
    var copy = original;
    var overridden = copy.update(c1, c2, &override);
    try expectEqual(result, overridden);
    try expectEqualActions(overrides, override.chance.actions);
    try expectEqual(updated, override.chance.durations);

    // The actual battle excluding its RNG field should match a copy updated with
    // overridden RNG (the copy RNG may have advanced because of no-ops; with
    // options.key, duration rolls are normalized to 2 so internal durations differ)
    if (!pkmn.options.key) {
        copy.state.rng = battle.state.rng;
        try expectEqual(battle.*, copy);

        // Demonstrate that even with the duration rolls changed, the duration
        // fields on their own are sufficient to achieve the same outcomes
        // NB: The actual battle bytes will differ because the durations won't match
        overrides.p1.duration = if (overrides.p1.duration > 0) 2 else 0;
        overrides.p2.duration = if (overrides.p2.duration > 0) 2 else 0;

        override = pkmn.battle.options(
            protocol.NULL,
            Chance(Rational(u128)){ .probability = .{}, .durations = durations },
            Calc{ .overrides = overrides },
        );
        copy = original;
        overridden = copy.update(c1, c2, &override);
        try expectEqual(result, overridden);
        try expectEqualActions(overrides, override.chance.actions);
        try expectEqual(updated, override.chance.durations);
    }

    return result;
}

fn expectEqualActions(expected: Actions, actual: Actions) !void {
    return expectEqual(expected, actual) catch |e| switch (e) {
        error.TestExpectedEqual => {
            std.debug.print("expected {f}, found {f}\n", .{ expected, actual });
            return e;
        },
    };
}

fn unfix(actual: anytype) data.State(data.PRNG) {
    return .{
        .sides = actual.sides,
        .turn = actual.turn,
        .last_damage = actual.last_damage,
        .last_moves = actual.last_moves,
        .rng = .{ .src = .{
            .seed = if (pkmn.options.showdown)
                0x12345678
            else
                .{ 123, 234, 56, 78, 9, 101, 112, 131, 4 },
        } },
        .desyncs = actual.desyncs,
    };
}

fn die(w: *std.Io.Writer, comptime fmt: []const u8, v: anytype, seed: ?u64) void {
    w.print(fmt, v) catch return;
    if (seed) |s| return w.print(" {d}\n", .{s}) catch return;
    return w.writeByte('\n') catch return;
}

const Style = struct {
    shape: bool = false,
    p1_max: u9 = 0,
    p2_max: u9 = 0,
    color: ?usize = null,
    bold: bool = false,
    background: bool = false,
    dim: bool = false,
    newline: bool = true,
    indent: bool = true,
};

fn debug(out: ?*std.Io.Writer, actions: Actions, style: Style) !void {
    const writer = out orelse return;
    if (style.indent) try writer.writeAll("  ");
    if (tty) {
        const mod: usize = if (style.dim) 2 else 1;
        const background: usize = if (style.background) 4 else 3;
        const color: usize = if (style.color) |c| (c % 6) + 1 else 7;

        if (style.dim or style.bold) try writer.print("\x1b[{d}m", .{mod});
        try writer.print("\x1b[{d}{d}m", .{ background, color });
        const p1 = if (style.p1_max != 0 and style.p1_max != actions.p1.damage) style.p1_max else 0;
        const p2 = if (style.p2_max != 0 and style.p2_max != actions.p2.damage) style.p2_max else 0;
        if (p1 != 0 or p2 != 0) {
            assert(!style.shape);
            try format(writer, actions, p1, p2);
        } else {
            try actions.fmt(writer, style.shape);
        }
        try writer.writeAll("\x1b[0m");
    } else {
        if (style.dim) try writer.writeAll("  ");
        try actions.fmt(writer, style.shape);
    }
    if (style.newline) try writer.writeByte('\n');
}

fn format(writer: *std.Io.Writer, actions: Actions, p1: u9, p2: u9) !void {
    var input: [1024]u8 = undefined;
    var output: [1024]u8 = undefined;

    var w = std.Io.Writer.fixed(&input);
    try actions.fmt(&w, false);
    var len = w.buffered().len;
    @memcpy(output[0..len], input[0..len]);

    var find: [16]u8 = undefined;
    var repl: [22]u8 = undefined;
    if (p1 != 0 and actions.p1.damage != 0) {
        const n = try std.fmt.bufPrint(&find, "P1 = (damage:{d}", .{actions.p1.damage});
        const r = try std.fmt.bufPrint(&repl, "P1 = (damage:{d}…{d}", .{ actions.p1.damage, p1 });
        const diff = r.len - n.len;
        assert(std.mem.replace(u8, input[0..len], n, r, output[0 .. len + diff]) == 1);
        @memcpy(input[0 .. len + diff], output[0 .. len + diff]);
        len += diff;
    }
    if (p2 != 0 and actions.p2.damage != 0) {
        const n = try std.fmt.bufPrint(&find, "P2 = (damage:{d}", .{actions.p2.damage});
        const r = try std.fmt.bufPrint(&repl, "P2 = (damage:{d}…{d}", .{ actions.p2.damage, p2 });
        const diff = r.len - n.len;
        assert(std.mem.replace(u8, input[0..len], n, r, output[0 .. len + diff]) == 1);
        len += diff;
    }

    try writer.writeAll(output[0..len]);
}

/// Helper functions that efficiently return valid ranges for various RNG events based on the
/// state of an `Action` and other events to be used to construct a "transitions" function.
pub const Rolls = struct {
    const PLAYER_NONE = [_]Optional(Player){.None};
    const PLAYERS = [_]Optional(Player){ .P1, .P2 };

    /// Returns a slice with the correct range of values for speed ties given the `action` state.
    pub fn speedTie(action: Action) []const Optional(Player) {
        return if (action.speed_tie == .None) &PLAYER_NONE else &PLAYERS;
    }

    const SLP_NONE = [_]Optional(Observation(.sleep)){.None};
    const SLP_STARTED = [_]Optional(Observation(.sleep)){.started};
    const SLP_ENDED = [_]Optional(Observation(.sleep)){.ended};
    const SLP_ALL = [_]Optional(Observation(.sleep)){ .started, .continuing, .ended };
    const SLP = [_]Optional(Observation(.sleep)){ .continuing, .ended };

    /// Returns a slice with a range of values for sleep given the `action` state and observed
    /// `durations`.
    pub fn sleep(action: Action, duration: Duration) []const Optional(Observation(.sleep)) {
        if (action.sleep == .None) return &SLP_NONE;
        const slp = Sleeps.get(duration.sleeps, 0);
        // Without the 1/256 miss glitch, 100%-accurate Spore has no hit roll to discover the
        // stay-asleep branch when a sleeping target wakes up and is immediately re-slept.
        return if ((slp == 0 and action.speed_tie != .None) or
            (!pkmn.options.miss and slp > 0 and slp < 7 and action.sleep == .started))
            &SLP_ALL
        else switch (chance.unhazed(action.sleep)) {
            .started => &SLP_STARTED,
            else => if (slp >= 7) &SLP_ENDED else &SLP,
        };
    }

    const DIS_NONE = [_]Optional(Observation(.disable)){.None};
    const DIS_STARTED = [_]Optional(Observation(.disable)){.started};
    const DIS_CONTINUING = [_]Optional(Observation(.disable)){.continuing};
    const DIS_ENDED = [_]Optional(Observation(.disable)){.ended};
    const DIS_ALL = [_]Optional(Observation(.disable)){ .started, .continuing, .ended };
    const DIS = [_]Optional(Observation(.disable)){ .continuing, .ended };

    /// Returns a slice with a range of values for disable given the `action`, observed `durations`,
    /// and the state of the `parent` (observation of the player's Pokémon sleep status).
    pub fn disable(
        action: Action,
        duration: Duration,
        parent: Optional(Observation(.sleep)),
    ) []const Optional(Observation(.disable)) {
        if (action.disable == .None) return &DIS_NONE;
        return if ((duration.disable == 0 and action.speed_tie != .None) or
            (duration.disable > 0 and duration.disable < 8 and
                (parent == .None or parent == .started) and
                (action.disable == .started or action.disable == .haze_continuing)))
            &DIS_ALL
        else switch (chance.unhazed(action.disable)) {
            .started => &DIS_STARTED,
            else => if (duration.disable >= 8)
                &DIS_ENDED
            else if (parent != .None and parent != .started)
                &DIS_CONTINUING
            else
                &DIS,
        };
    }

    const ATK_NONE = [_]Optional(Observation(.attacking)){.None};
    const ATK_STARTED = [_]Optional(Observation(.attacking)){.started};
    const ATK_CONTINUING = [_]Optional(Observation(.attacking)){.continuing};
    const ATK_ENDED = [_]Optional(Observation(.attacking)){.ended};
    const ATK = [_]Optional(Observation(.attacking)){ .continuing, .ended };

    /// FIXME document
    pub fn attacking(
        action: Action,
        duration: Duration,
        parent: Optional(Observation(.sleep)),
    ) []const Optional(Observation(.attacking)) {
        return switch (action.attacking) {
            .None => &ATK_NONE,
            .started => &ATK_STARTED,
            else => if (duration.attacking >= 3)
                &ATK_ENDED
            else if ((parent == .continuing or parent == .ended) or duration.attacking < 2)
                &ATK_CONTINUING
            else
                &ATK,
        };
    }

    const CFZ_NONE = [_]Optional(Observation(.confusion)){.None};
    const CFZ_STARTED = [_]Optional(Observation(.confusion)){.started};
    const CFZ_OVERWRITTEN = [_]Optional(Observation(.confusion)){
        .started,
        if (pkmn.options.overwrite) .overwritten else .continuing,
    };
    const CFZ_CONTINUING = [_]Optional(Observation(.confusion)){.continuing};
    const CFZ_ENDED = [_]Optional(Observation(.confusion)){.ended};
    const CFZ = [_]Optional(Observation(.confusion)){ .continuing, .ended };
    const CFZ_TIE = [_]Optional(Observation(.confusion)){ .started, .continuing, .ended };
    const CFZ_TIE_END = [_]Optional(Observation(.confusion)){ .started, .ended };

    /// FIXME document
    pub fn confusion(
        action: Action,
        duration: Duration,
        tie: Optional(Player),
        sibling: Optional(Observation(.attacking)),
        parent: Optional(Observation(.sleep)),
    ) []const Optional(Observation(.confusion)) {
        const awake = parent == .None or parent == .started;
        return switch (chance.unhazed(action.confusion)) {
            .None => &CFZ_NONE,
            .started => if (sibling == .ended and duration.confusion < 5)
                &CFZ_OVERWRITTEN
            else if (tie != .None and awake and duration.confusion >= 2)
                if (duration.confusion >= 5) &CFZ_TIE_END else &CFZ_TIE
            else if (!pkmn.options.miss and awake and
                duration.confusion >= 2 and duration.confusion < 5)
                // Without the 1/256 miss glitch, 100%-accurate Confuse Ray has no hit roll to
                // discover the stay-confused branch when a target snaps out and is re-confused.
                &CFZ_TIE
            else
                &CFZ_STARTED,
            else => if (duration.confusion >= 5)
                if (tie != .None and awake) &CFZ_TIE_END else &CFZ_ENDED
            else if (!awake or duration.confusion < 2)
                &CFZ_CONTINUING
            else if (tie != .None)
                &CFZ_TIE
            else
                &CFZ,
        };
    }

    const BND_NONE = [_]Optional(Observation(.binding)){.None};
    const BND_STARTED = [_]Optional(Observation(.binding)){.started};
    const BND_ENDED = [_]Optional(Observation(.binding)){.ended};
    const BND = [_]Optional(Observation(.binding)){ .continuing, .ended };

    /// Returns a slice with a range of values for binding given the `action`, observed `durations`,
    /// and the state of the `parent` (whether the player's Pokémon was fully paralyzed).
    pub fn binding(
        action: Action,
        duration: Duration,
        parent: Optional(bool),
    ) []const Optional(Observation(.binding)) {
        if (parent == .true) return &BND_NONE;
        return switch (action.binding) {
            .None => &BND_NONE,
            .started => &BND_STARTED,
            else => if (duration.binding >= 4) &BND_ENDED else &BND,
        };
    }

    const BOOL_NONE = [_]Optional(bool){.None};
    const BOOLS = [_]Optional(bool){ .false, .true };

    /// Returns a slice with the correct range of values for hits given the `action` state
    /// and the state of the `parent` (whether the player's Pokémon was fully paralyzed).
    pub fn hit(action: Action, parent: Optional(bool)) []const Optional(bool) {
        if (parent == .true) return &BOOL_NONE;
        return if (action.hit == .None) &BOOL_NONE else &BOOLS;
    }

    /// Returns a slice with the correct range of values for critical hits given the `action` state
    /// and the state of the `parent` (whether the player's Pokémon's move hit).
    pub fn criticalHit(action: Action, parent: Optional(bool)) []const Optional(bool) {
        if (pkmn.options.showdown and parent == .false) return &BOOL_NONE;
        return if (action.critical_hit == .None) &BOOL_NONE else &BOOLS;
    }

    /// Returns a slice with the correct range of values for secondary chances hits given the
    /// `action` state and the state of the `parent` (whether the player's Pokémon's move hit).
    pub fn secondaryChance(action: Action, parent: Optional(bool)) []const Optional(bool) {
        if (parent == .false) return &BOOL_NONE;
        return if (@field(action, "secondary_chance") == .None) &BOOL_NONE else &BOOLS;
    }

    /// The min and max bounds on iteration over damage rolls.
    pub const Range = struct { min: usize, max: usize };

    /// Returns the range bounding damage rolls given the `action` state and the state of
    /// the `parent` (whether the player's Pokémon's move hit).
    pub fn damage(action: Action, parent: Optional(bool)) Range {
        return if (parent == .false or action.damage == 0)
            .{ .min = 0, .max = 1 }
        else
            .{ .min = 217, .max = 256 };
    }

    /// Returns the max damage roll which will produce the same damage as `roll`
    /// given the base damage in `summaries`.
    pub fn coalesce(player: Player, roll: u8, summaries: *Summaries, cap: bool) u8 {
        if (roll == 0) return roll;

        const dmg = summaries.get(player.foe()).damage;
        if (dmg.base == 0 or (cap and dmg.capped)) return 255;

        // Closed form solution for max damage roll provided by Orion Taylor (taylorott)
        return @min(255, roll + ((254 - ((@as(u32, dmg.base) * roll) % 255)) / dmg.base));
    }

    /// Returns a slice with the correct range of values for confused given the `action` state and
    /// the state of the `parent` (observation of the player's Pokémon confusion status).
    pub fn confused(
        action: Action,
        parent: Optional(Observation(.confusion)),
    ) []const Optional(bool) {
        const done = parent == .None or parent == .ended;
        return if (done or action.confused == .None) &BOOL_NONE else &BOOLS;
    }

    /// Returns a slice with the correct range of values for paralysis given the `action` state
    /// and the state of the `parent` (whether the player's Pokémon was confused).
    pub fn paralyzed(action: Action, parent: Optional(bool)) []const Optional(bool) {
        if (parent == .true) return &BOOL_NONE;
        return if (action.paralyzed == .None) &BOOL_NONE else &BOOLS;
    }

    const SLOT_NONE = [_]u3{0};
    const SLOT = [_]u3{ 1, 2, 3, 4 };

    /// Returns a slice with a range of values for move slots given the `action` state
    /// and the state of the `parent` (whether the player's Pokémon's move hit).
    ///
    /// These slots may or **may not be valid** as slots may be unset / have 0 PP.
    pub fn moveSlot(action: Action, parent: Optional(bool)) []const u3 {
        if (parent == .false) return &SLOT_NONE;
        return if (action.move_slot == 0) &SLOT_NONE else &SLOT;
    }

    const MULTI_NONE = [_]u3{0};
    const MULTI = [_]u3{ 2, 3, 4, 5 };

    /// Returns a slice with the correct range of values for multi hit given the `action` state
    /// and the state of the `parent` (whether the player's Pokémon's move hit).
    pub fn multiHit(action: Action, parent: Optional(bool)) []const u3 {
        if (parent == .false) return &MULTI_NONE;
        return if (action.multi_hit == 0) &MULTI_NONE else &MULTI;
    }

    const PSYWAVE_NONE = [_]u8{0};
    const PSYWAVE = init: {
        var rolls: [255]u8 = undefined;
        for (0..255) |i| rolls[i] = @intCast(i + 1);
        break :init rolls;
    };

    /// Returns a slice with the correct range of values for psywave given the `action` state,
    /// the Pokémon's `level`, and the state of the `parent` (whether the Pokémon's move hit).
    pub fn psywave(
        action: Action,
        level: u8,
        parent: Optional(bool),
    ) []const u8 {
        if (parent == .false or action.psywave == 0) return &PSYWAVE_NONE;
        const max: u8 = @truncate(@as(u16, level) * 3 / 2);
        if (max <= 1) return &PSYWAVE_NONE;
        const min: usize = @intFromBool(!pkmn.options.desyncs);
        return PSYWAVE[min..max];
    }

    const MOVE_NONE = [_]data.Move{.None};

    /// Returns a slice with the correct range of values for metronome given the `action` state.
    pub fn metronome(action: Action) []const data.Move {
        return if (action.metronome == .None) &MOVE_NONE else &data.Move.METRONOME;
    }
};

test "Rolls.speedTie" {
    const actions: Actions = .{ .p1 = .{ .speed_tie = .P2 } };
    try expectEqualSlices(Optional(Player), &.{ .P1, .P2 }, Rolls.speedTie(actions.p1));
    try expectEqualSlices(Optional(Player), &.{.None}, Rolls.speedTie(actions.p2));
}

test "Rolls.sleep" {
    const d1: Duration = .{ .sleeps = Sleeps.set(0, 0, 1) };
    const d7: Duration = .{ .sleeps = Sleeps.set(0, 0, 7) };
    try expectEqualSlices(Optional(Observation(.sleep)), &.{.None}, Rolls.sleep(.{}, .{}));
    try expectEqualSlices(
        Optional(Observation(.sleep)),
        &.{ .started, .continuing, .ended },
        Rolls.sleep(.{ .sleep = .started, .speed_tie = .P1 }, .{}),
    );
    try expectEqualSlices(
        Optional(Observation(.sleep)),
        &.{.started},
        Rolls.sleep(.{ .sleep = .started }, .{}),
    );
    try expectEqualSlices(
        Optional(Observation(.sleep)),
        if (pkmn.options.miss) &.{.started} else &.{ .started, .continuing, .ended },
        Rolls.sleep(.{ .sleep = .started }, d1),
    );
    try expectEqualSlices(
        Optional(Observation(.sleep)),
        &.{.started},
        Rolls.sleep(.{ .sleep = .started }, d7),
    );
    try expectEqualSlices(
        Optional(Observation(.sleep)),
        &.{.started},
        Rolls.sleep(.{ .sleep = .haze_started, .speed_tie = .P1 }, d1),
    );
    try expectEqualSlices(
        Optional(Observation(.sleep)),
        &.{ .continuing, .ended },
        Rolls.sleep(.{ .sleep = .continuing }, d1),
    );
    try expectEqualSlices(
        Optional(Observation(.sleep)),
        &.{.ended},
        Rolls.sleep(.{ .sleep = .haze_continuing }, d7),
    );
}

test "Rolls.disable" {
    try expectEqualSlices(
        Optional(Observation(.disable)),
        &.{.None},
        Rolls.disable(.{}, .{}, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.disable)),
        &.{ .started, .continuing, .ended },
        Rolls.disable(.{ .disable = .started, .speed_tie = .P1 }, .{}, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.disable)),
        &.{ .started, .continuing, .ended },
        Rolls.disable(.{ .disable = .started }, .{ .disable = 1 }, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.disable)),
        &.{ .started, .continuing, .ended },
        Rolls.disable(.{ .disable = .haze_continuing }, .{ .disable = 7 }, .started),
    );
    try expectEqualSlices(
        Optional(Observation(.disable)),
        &.{.started},
        Rolls.disable(.{ .disable = .started }, .{}, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.disable)),
        &.{.started},
        Rolls.disable(.{ .disable = .haze_started }, .{ .disable = 1 }, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.disable)),
        &.{.ended},
        Rolls.disable(.{ .disable = .haze_continuing }, .{ .disable = 8 }, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.disable)),
        &.{.continuing},
        Rolls.disable(.{ .disable = .haze_continuing }, .{ .disable = 3 }, .continuing),
    );
    try expectEqualSlices(
        Optional(Observation(.disable)),
        &.{ .continuing, .ended },
        Rolls.disable(.{ .disable = .continuing }, .{ .disable = 3 }, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.disable)),
        &.{ .continuing, .ended },
        Rolls.disable(.{ .disable = .haze_ended }, .{ .disable = 3 }, .started),
    );
}

test "Rolls.confusion" {
    try expectEqualSlices(
        Optional(Observation(.confusion)),
        &.{.None},
        Rolls.confusion(.{}, .{}, .None, .None, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.confusion)),
        if (pkmn.options.overwrite) &.{ .started, .overwritten } else &.{ .started, .continuing },
        Rolls.confusion(.{ .confusion = .haze_started }, .{ .confusion = 4 }, .None, .ended, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.confusion)),
        &.{.started},
        Rolls.confusion(.{ .confusion = .started }, .{ .confusion = 5 }, .None, .ended, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.confusion)),
        if (pkmn.options.miss) &.{.started} else &.{ .started, .continuing, .ended },
        Rolls.confusion(.{ .confusion = .started }, .{ .confusion = 2 }, .None, .continuing, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.confusion)),
        &.{.ended},
        Rolls.confusion(
            .{ .confusion = .haze_continuing },
            .{ .confusion = 5 },
            .None,
            .None,
            .None,
        ),
    );
    try expectEqualSlices(
        Optional(Observation(.confusion)),
        &.{.continuing},
        Rolls.confusion(
            .{ .confusion = .continuing },
            .{ .confusion = 3 },
            .P1,
            .None,
            .continuing,
        ),
    );
    try expectEqualSlices(
        Optional(Observation(.confusion)),
        &.{.continuing},
        Rolls.confusion(.{ .confusion = .haze_ended }, .{ .confusion = 1 }, .P1, .None, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.confusion)),
        &.{ .started, .continuing, .ended },
        Rolls.confusion(.{ .confusion = .continuing }, .{ .confusion = 2 }, .P1, .None, .started),
    );
    try expectEqualSlices(
        Optional(Observation(.confusion)),
        &.{ .started, .continuing, .ended },
        Rolls.confusion(.{ .confusion = .started }, .{ .confusion = 4 }, .P2, .None, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.confusion)),
        &.{ .started, .ended },
        Rolls.confusion(.{ .confusion = .started }, .{ .confusion = 5 }, .P2, .None, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.confusion)),
        &.{ .started, .ended },
        Rolls.confusion(.{ .confusion = .ended }, .{ .confusion = 5 }, .P1, .None, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.confusion)),
        &.{ .continuing, .ended },
        Rolls.confusion(
            .{ .confusion = .haze_overwritten },
            .{ .confusion = 2 },
            .None,
            .None,
            .None,
        ),
    );
}

test "Rolls.attacking" {
    try expectEqualSlices(
        Optional(Observation(.attacking)),
        &.{.None},
        Rolls.attacking(.{}, .{}, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.attacking)),
        &.{.started},
        Rolls.attacking(.{ .attacking = .started }, .{}, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.attacking)),
        &.{.ended},
        Rolls.attacking(.{ .attacking = .continuing }, .{ .attacking = 3 }, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.attacking)),
        &.{.continuing},
        Rolls.attacking(.{ .attacking = .continuing }, .{ .attacking = 2 }, .ended),
    );
    try expectEqualSlices(
        Optional(Observation(.attacking)),
        &.{.continuing},
        Rolls.attacking(.{ .attacking = .ended }, .{ .attacking = 1 }, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.attacking)),
        &.{ .continuing, .ended },
        Rolls.attacking(.{ .attacking = .continuing }, .{ .attacking = 2 }, .started),
    );
}

test "Rolls.binding" {
    try expectEqualSlices(
        Optional(Observation(.binding)),
        &.{.None},
        Rolls.binding(.{ .binding = .continuing }, .{ .binding = 1 }, .true),
    );
    try expectEqualSlices(
        Optional(Observation(.binding)),
        &.{.None},
        Rolls.binding(.{}, .{}, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.binding)),
        &.{.started},
        Rolls.binding(.{ .binding = .started }, .{}, .false),
    );
    try expectEqualSlices(
        Optional(Observation(.binding)),
        &.{.ended},
        Rolls.binding(.{ .binding = .continuing }, .{ .binding = 4 }, .None),
    );
    try expectEqualSlices(
        Optional(Observation(.binding)),
        &.{ .continuing, .ended },
        Rolls.binding(.{ .binding = .ended }, .{ .binding = 3 }, .None),
    );
}

test "Rolls.damage" {
    const actions: Actions = .{ .p2 = .{ .damage = 221 } };
    try expectEqual(Rolls.Range{ .min = 0, .max = 1 }, Rolls.damage(actions.p1, .None));
    try expectEqual(Rolls.Range{ .min = 217, .max = 256 }, Rolls.damage(actions.p2, .None));
    try expectEqual(Rolls.Range{ .min = 0, .max = 1 }, Rolls.damage(actions.p2, .false));
}

test "Rolls.coalesce" {
    var summaries = Summaries{ .p1 = .{ .damage = .{ .base = 74, .final = 69, .capped = true } } };
    try expectEqual(0, Rolls.coalesce(.P2, 0, &summaries, false));
    try expectEqual(241, Rolls.coalesce(.P2, 238, &summaries, false));
    try expectEqual(255, Rolls.coalesce(.P2, 238, &summaries, true));
    summaries.p1.damage.final = 74;
    try expectEqual(217, Rolls.coalesce(.P2, 217, &summaries, false));
    try expectEqual(255, Rolls.coalesce(.P2, 217, &summaries, true));
}

test "Rolls.hit" {
    const actions: Actions = .{ .p2 = .{ .hit = .true } };
    try expectEqualSlices(Optional(bool), &.{.None}, Rolls.hit(actions.p1, .None));
    try expectEqualSlices(Optional(bool), &.{ .false, .true }, Rolls.hit(actions.p2, .None));
    try expectEqualSlices(Optional(bool), &.{.None}, Rolls.hit(actions.p2, .true));
    try expectEqualSlices(Optional(bool), &.{ .false, .true }, Rolls.hit(actions.p2, .false));
}

test "Rolls.secondaryChance" {
    const actions: Actions = .{ .p1 = .{ .secondary_chance = .true } };
    try expectEqualSlices(
        Optional(bool),
        &.{ .false, .true },
        Rolls.secondaryChance(actions.p1, .None),
    );
    try expectEqualSlices(Optional(bool), &.{.None}, Rolls.secondaryChance(actions.p1, .false));
    try expectEqualSlices(Optional(bool), &.{.None}, Rolls.secondaryChance(actions.p2, .None));
}

test "Rolls.criticalHit" {
    const actions: Actions = .{ .p1 = .{ .critical_hit = .true } };
    try expectEqualSlices(
        Optional(bool),
        &.{ .false, .true },
        Rolls.criticalHit(actions.p1, .None),
    );
    try expectEqualSlices(
        Optional(bool),
        if (pkmn.options.showdown) &.{.None} else &.{ .false, .true },
        Rolls.criticalHit(actions.p1, .false),
    );
    try expectEqualSlices(Optional(bool), &.{.None}, Rolls.criticalHit(actions.p2, .None));
}

test "Rolls.confused" {
    const actions: Actions = .{ .p2 = .{ .confused = .true } };
    try expectEqualSlices(Optional(bool), &.{.None}, Rolls.confused(actions.p1, .None));
    try expectEqualSlices(
        Optional(bool),
        &.{ .false, .true },
        Rolls.confused(actions.p2, .continuing),
    );
    try expectEqualSlices(Optional(bool), &.{.None}, Rolls.confused(actions.p2, .ended));
}

test "Rolls.paralyzed" {
    const actions: Actions = .{ .p2 = .{ .paralyzed = .true } };
    try expectEqualSlices(Optional(bool), &.{.None}, Rolls.paralyzed(actions.p1, .None));
    try expectEqualSlices(Optional(bool), &.{ .false, .true }, Rolls.paralyzed(actions.p2, .None));
    try expectEqualSlices(Optional(bool), &.{ .false, .true }, Rolls.paralyzed(actions.p2, .false));
    try expectEqualSlices(Optional(bool), &.{.None}, Rolls.paralyzed(actions.p2, .true));
}

test "Rolls.moveSlot" {
    const actions: Actions = .{ .p2 = .{ .move_slot = 3 } };
    try expectEqualSlices(u3, &.{0}, Rolls.moveSlot(actions.p1, .None));
    try expectEqualSlices(u3, &.{ 1, 2, 3, 4 }, Rolls.moveSlot(actions.p2, .None));
    try expectEqualSlices(u3, &.{0}, Rolls.moveSlot(actions.p2, .false));
}

test "Rolls.multiHit" {
    const actions: Actions = .{ .p2 = .{ .multi_hit = 3 } };
    try expectEqualSlices(u3, &.{0}, Rolls.multiHit(actions.p1, .None));
    try expectEqualSlices(u3, &.{ 2, 3, 4, 5 }, Rolls.multiHit(actions.p2, .None));
    try expectEqualSlices(u3, &.{0}, Rolls.multiHit(actions.p2, .false));
}

test "Rolls.metronome" {
    const actions: Actions = .{ .p2 = .{ .metronome = .Surf } };
    try expectEqualSlices(data.Move, &.{.None}, Rolls.metronome(actions.p1));
    try expectEqual(@as(data.Move, @fromBackingInt(24)), Rolls.metronome(actions.p2)[23]);
}

test "Rolls.psywave" {
    const actions: Actions = .{ .p2 = .{ .psywave = 79 } };

    try expectEqualSlices(u8, &.{0}, Rolls.psywave(actions.p1, 100, .None));
    var rolls = Rolls.psywave(actions.p2, 100, .None);
    try expectEqual(if (!pkmn.options.desyncs) 2 else 1, rolls[0]);
    try expectEqual(150, rolls[rolls.len - 1]);
    rolls = Rolls.psywave(actions.p2, 81, .None);
    try expectEqual(121, rolls[rolls.len - 1]);
    rolls = Rolls.psywave(actions.p2, 170, .None);
    try expectEqual(255, rolls[rolls.len - 1]);
    try expectEqualSlices(u8, &.{0}, Rolls.psywave(actions.p2, 171, .None));
    rolls = Rolls.psywave(actions.p2, 172, .None);
    try expectEqual(2, rolls[rolls.len - 1]);
    try expectEqualSlices(u8, &.{0}, Rolls.psywave(actions.p2, 172, .false));
}
