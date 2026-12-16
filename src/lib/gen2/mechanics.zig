const DEBUG = @import("../common/debug.zig").print;

const common = @import("../common/data.zig");
const data = @import("data.zig");
const generated = @import("generated.zig");
const pkmn = @import("../pkmn.zig");
const protocol = @import("../common/protocol.zig");
const rng = @import("../common/rng.zig");
const std = @import("std");
const util = @import("../common/util.zig");

const Activate = protocol.Activate;
const ActivePokemon = data.ActivePokemon;
const assert = std.debug.assert;
const Boost = protocol.Boost;
const Boosts = data.Boosts;
const Choice = common.Choice;
const Damage = protocol.Damage;
const Effectiveness = data.Effectiveness;
const End = protocol.End;
const expectEqual = std.testing.expectEqual;
const expectEqualSlices = std.testing.expectEqualSlices;
const expectEqualStrings = std.testing.expectEqualStrings;
const Fail = protocol.Fail;
const Gen12 = rng.Gen12;
const Heal = protocol.Heal;
const ID = common.ID;
const Item = data.Item;
const Move = data.Move;
const Player = common.Player;
const PointerType = util.PointerType;
const Result = common.Result;
const Set = data.Set;
const showdown = pkmn.options.showdown;
const Side = data.Side;
const Start = protocol.Start;
const Stats = data.Stats;
const Status = data.Status;
const Team = data.Team;
const Teams = data.Teams;
const TriAttack = data.TriAttack;
const Type = data.Type;
const Types = data.Types;
const Volatiles = data.Volatiles;
const Weather = data.Weather;

fn q16(comptime ratios: [13][2]u32) [13]u32 {
    var mults: [13]u32 = undefined;
    for (ratios, 0..) |r, i| mults[i] = ((r[0] << 16) + r[1] - 1) / r[1];
    return mults;
}

// Fixed-point Q16 ceil multipliers for Gen 2's stage ratios;
// STAT_BOOSTS is exact for 0..=2856 (inputs 0..=999) and
// ACCURACY_BOOSTS is exact for 0..=1292 (inputs 0..=765).
// zig fmt: off
const STAT_BOOSTS = q16(.{
    .{ 25, 100 }, // -6
    .{ 28, 100 }, // -5
    .{ 33, 100 }, // -4
    .{ 40, 100 }, // -3
    .{ 50, 100 }, // -2
    .{ 66, 100 }, // -1
    .{   1,  1 }, //  0
    .{ 15,  10 }, // +1
    .{  2,   1 }, // +2
    .{ 25,  10 }, // +3
    .{  3,   1 }, // +4
    .{ 35,  10 }, // +5
    .{  4,   1 }, // +6
});

const ACCURACY_BOOSTS = q16(.{
    .{  33, 100 }, // -6
    .{  36, 100 }, // -5
    .{  43, 100 }, // -4
    .{  50, 100 }, // -3
    .{  60, 100 }, // -2
    .{  75, 100 }, // -1
    .{   1,   1 }, //  0
    .{ 133, 100 }, // +1
    .{ 166, 100 }, // +2
    .{   2,   1 }, // +3
    .{ 233, 100 }, // +4
    .{ 133,  50 }, // +5
    .{   3,   1 }, // +6
});

const CRITICAL_HITS = &[_]u8{
    256 / 15, //  0
    256 /  8, // +1
    256 /  4, // +2
    256 /  3, // +3
    256 /  2, // +4
};
// zig fmt: on

const MAX_STAT_VALUE = 999;

const STATS = [_][]const u8{ "atk", "def", "spe", "spa", "spd" };

pub const Context = struct {
    damage: u16 = 0, // wCurDamage
    effectiveness: u16 = Effectiveness.neutral, // wTypeModifier
    bp: u8, // wPlayerMoveStructPower
    type: Type, // BATTLE_VARS_MOVE_TYPE
    accuracy: u8, // wEnemyMoveStruct + MOVE_ACC
    move: Move, // wCurPlayerMove
    hit: u3 = 0,
    from: Move = .None,
    mslot: u4, // wCurMoveNum
    first: bool, // wEnemyGoesFirst
    miss: bool = false, // wAttackMissed
    crit: bool = false, // wCriticalHit = 1
    ohko: bool = false, // wCriticalHit = 2
    proc: bool = true, // wEffectFailed

    comptime {
        assert(@sizeOf(Context) == 16);
    }

    pub fn immune(self: *Context) bool {
        return self.effectiveness == 0;
    }
};

pub fn update(
    state: anytype,
    teams: *const Teams,
    c1: Choice,
    c2: Choice,
    options: anytype,
) !Result {
    assert(c1.type != .Pass or c2.type != .Pass or state.turn == 0);
    if (state.turn == 0) return start(state, teams, options);

    if (try turnOrder(state, c1, c2, options) == .P1) {
        if (try doTurn(state, teams, .P1, c1, .P2, c2, options)) |r| return r;
    } else {
        if (try doTurn(state, teams, .P2, c2, .P1, c1, options)) |r| return r;
    }

    return endTurn(state, options);
}

fn start(state: anytype, teams: *const Teams, options: anytype) !Result {
    const p1 = state.side(.P1);
    const p2 = state.side(.P2);

    const p1_slot = findFirstAlive(p1);
    assert(!showdown or p1_slot == 1);
    if (p1_slot == 0) return if (findFirstAlive(p2) == 0) .Tie else .Lose;

    const p2_slot = findFirstAlive(p2);
    assert(!showdown or p2_slot == 1);
    if (p2_slot == 0) return .Win;

    try switchIn(state, teams, .P1, p1_slot, .Initial, options);
    try switchIn(state, teams, .P2, p2_slot, .Initial, options);

    return endTurn(state, options);
}

fn findFirstAlive(side: *const Side) u8 {
    for (side.order, 0..) |id, i| {
        if (id == 0) break;
        if (side.pokemon[id - 1].hp > 0) return @intCast(i + 1);
    }
    return 0;
}

fn selectMove(state: anytype, player: Player, choice: Choice) void {
    if (choice.type == .Pass) return; // FIXME BATON PASS

    var side = state.side(player);
    var volatiles = &side.active.volatiles;

    // pre-battle menu
    const forced = forced: {
        if (volatiles.Recharging) break :forced true;
        // Pokémon Showdown removes Flinch at the end-of-turn in its residual handler
        if (!showdown) {
            volatiles.Flinch = false;
            state.foe(player).active.volatiles.Flinch = false;
        }
        break :forced (volatiles.Thrashing or volatiles.Charging or volatiles.Rollout);
    };

    // battle menu
    if (choice.type == .Switch) return;
    assert(choice.type == .Move and (!forced or choice.data == @intFromBool(showdown)));

    done: {
        if (forced) break :done;
        // pre-move select
        if (volatiles.Encore) {
            // TODO wCurPlayerMove = side.lastMove(true);
            // assert(wCurPlayerMove != .None);
            volatiles.Bide = false; // FIXME wPlayerCharging vs. SUBSTATUS_BIDE?
            const effect = Move.get(.Pound).effect; // TODO
            if (effect != .FuryCutter) volatiles.fury_cutter = 0;
            if (effect != .Rage) {
                volatiles.Rage = false;
                volatiles.rage = 0;
            }
            if (effect != .Protect and effect != .Endure) volatiles.protect = 0;
            return;
        }
        if (volatiles.Bide) break :done;
        // move select
        if (choice.data == 0) {
            const struggle = ok: {
                for (side.active.moves, 0..) |move, i| {
                    if (move.pp > 0 and volatiles.disable.move != i + 1) break :ok false;
                }
                break :ok true;
            };
            assert(struggle);
            // TODO wCurPlayerMove = .Struggle;
        } else {
            assert(showdown or side.active.volatiles.disable.move != choice.data);
            const move = side.active.move(choice.data);
            // You cannot *select* a move with 0 PP
            assert(move.pp != 0);
            // TODO wCurPlayerMove = move.id;
            // state.lastMove(player).index = @intCast(c.data);
        }
    }

    volatiles.Rage = false;
    volatiles.rage = 0;
    volatiles.fury_cutter = 0;
    volatiles.protect = 0;
}

const SwitchIn = enum { Initial, Switch, Drag };

fn switchIn(
    state: anytype,
    teams: *const Teams,
    player: Player,
    slot: u8,
    kind: SwitchIn,
    options: anytype,
) !void {
    var side = state.side(player);
    var foe = state.foe(player);

    var active = &side.active;
    const incoming = side.get(slot);
    const set = teams.get(player).get(side, slot);

    assert(incoming.hp != 0);
    assert(slot != 1 or kind == .Initial);

    if (showdown and kind != .Initial and side.stored().status == Status.TOX) {
        side.stored().status = Status.init(.PSN);
    }

    const out = side.order[0];
    side.order[0] = side.order[slot - 1];
    side.order[slot - 1] = out;

    side.last_used_move = .None;
    foe.active.volatiles.dirty = true;

    active.volatiles = .{};
    active.stats = set.stats;
    for (&active.moves, set.moves, incoming.pp) |*m, id, pp| {
        m.* = .{ .id = id, .pp = pp };
    }
    active.boosts = .{};
    active.types = set.types;
    active.species = set.species;

    statusModify(incoming.status, &active.stats);

    if (kind == .Drag) {
        try options.log.drag(.{ state.active(player), incoming, set });
    } else {
        try options.log.switched(.{ state.active(player), incoming, set });
    }

    if (side.conditions.Spikes and !active.types.includes(.Flying)) {
        incoming.hp -|= @max(set.stats.hp / 8, 1);
        try options.log.damage(.{ state.active(player), incoming, set, .Spikes });
    }
}

fn turnOrder(state: anytype, c1: Choice, c2: Choice, options: anytype) !Player {
    assert(c1.type != .Pass or c2.type != .Pass);

    if (c1.type == .Pass) return .P2;
    if (c2.type == .Pass) return .P1;

    // Pokémon Showdown always rolls for Quick Claw every turn, even if no Pokémon hold Quick Claw
    // TODO: add to pending and only commit roll on Pokémon Showdown if roll is used
    const qkc = showdown and try Rolls.quickClaw(state, .P1, options);

    if ((c1.type == .Switch) != (c2.type == .Switch)) {
        const m1 = .Pound; // TODO state.side(.P1).last_selected_move;
        const m2 = .Pound; // TODO state.side(.P2).last_selected_move;
        return if (c1.type == .Switch)
            if (m2 == .Pursuit) .P2 else .P1
        else if (m1 == .Pursuit) .P1 else .P2;
    }

    // https://www.smogon.com/forums/threads/adv-switch-priority.3622189/
    // > In Gen 1 it's irrelevant [which player switches first] because switches happen instantly on
    // > your own screen without waiting for the other player's choice (and their choice will appear
    // > to happen first for them too, unless they attacked in which case your switch happens first)
    // A cartridge-compatible implemention must not advance the RNG so we simply default to P1
    const double_switch = c1.type == .Switch and c2.type == .Switch;
    if (!showdown and double_switch) return .P1;

    const m1 = .Pound; // TODO state.side(.P1).last_selected_move;
    const m2 = .Pound; // TODO state.side(.P2).last_selected_move;
    const qkc1 = state.side(.P1).stored().item == .QuickClaw;
    const qkc2 = state.side(.P2).stored().item == .QuickClaw;
    if (!showdown or !double_switch) {
        const pri1 = Move.get(m1).priority;
        const pri2 = Move.get(m2).priority;
        if (pri1 != pri2) return if (pri1 > pri2) .P1 else .P2;

        if (!showdown) {
            // If both Pokémon have Quick Claw the cartridge checks them in order and exits early if
            // the first one procs, meaning the host has a slightly higher chance of going first
            if (qkc1 and try Rolls.quickClaw(state, .P1, options)) return .P1;
            if (qkc2 and try Rolls.quickClaw(state, .P2, options)) return .P2;
        }
    }

    const spe1: u16 = if (showdown and qkc and qkc1) 65535 else state.side(.P1).active.stats.spe;
    const spe2: u16 = if (showdown and qkc and qkc2) 65535 else state.side(.P2).active.stats.spe;
    if (spe1 == spe2) {
        // Pokémon Showdown's beforeTurnCallback shenanigans
        if (showdown and !double_switch and m1 == .Pursuit and m2 == .Pursuit) {
            state.rng.advance(1);
        }

        return if (try Rolls.speedTie(state, options)) .P1 else .P2;
    }

    return if (spe1 > spe2) .P1 else .P2;
}

fn doTurn(
    state: anytype,
    teams: *const Teams,
    player: Player,
    player_choice: Choice,
    foe_player: Player,
    foe_choice: Choice,
    options: anytype,
) !?Result {
    assert(player_choice.type != .Pass);

    const volatiles = &state.side(player).active.volatiles;
    const foe_volatiles = &state.foe(player).active.volatiles;

    // Technically this happens at the very beginning of update but its unused until now
    // TODO: move into state and pass into betweenTurns
    volatiles.frozen = false;
    foe_volatiles.frozen = false;

    volatiles.DestinyBond = false;
    if (try executeMove(state, teams, player, player_choice, true, options)) |r| return r;
    if (foe_choice.type == .Pass) return null;
    foe_volatiles.Protect = false;
    foe_volatiles.Endure = false;
    foe_volatiles.DestinyBond = false;
    if (try checkFaint(state, teams, foe_player, options)) |r| return r;
    if (try handleResidual(state, teams, player, options)) {
        if (try checkFaint(state, teams, player, options)) |r| return r;
    }

    // foe_volatiles.DestinyBond = false;
    if (try executeMove(state, teams, foe_player, foe_choice, false, options)) |r| return r;
    volatiles.Protect = false;
    volatiles.Endure = false;
    volatiles.DestinyBond = false;
    if (try checkFaint(state, teams, player, options)) |r| return r;
    if (try handleResidual(state, teams, foe_player, options)) {
        if (try checkFaint(state, teams, foe_player, options)) |r| return r;
    }

    // FIXME
    return betweenTurns(state, teams, 0, options);
}

fn executeMove(
    state: anytype,
    teams: *const Teams,
    player: Player,
    choice: Choice,
    first: bool,
    options: anytype,
) !?Result {
    if (choice.type == .Switch) {
        try switchIn(state, teams, player, choice.data, .Switch, options);
        return null;
    }

    assert(choice.type == .Move);
    var mslot: u4 = @intCast(choice.data);
    _ = &mslot;
    var move = Move.Pound; // TODO
    _ = &move;

    if (!try beforeMove(state, player, move, options)) return null;

    // FIXME: need damage from doTurn
    const m = Move.get(move);
    var context: Context = .{
        .move = move,
        .mslot = mslot,
        .first = first,
        .accuracy = m.accuracy,
        .bp = m.bp,
        .type = m.type,
    };
    try generated.runMove(state, teams, player, &context, options);
    return null;
}

fn beforeMove(state: anytype, player: Player, move: Move, options: anytype) !bool {
    var log = options.log;
    var side = state.side(player);
    // const foe = state.foe(player);
    var active = &side.active;
    var stored = side.stored();
    const ident = state.active(player);
    var volatiles = &active.volatiles;

    if (volatiles.Recharging) {
        volatiles.Recharging = false;
        resetCant(volatiles);
        try log.cant(.{ ident, .Recharge });
        return false;
    }

    if (Status.is(stored.status, .SLP)) slp: {
        const before = stored.status;
        // Even if the EXT bit is set this will still correctly modify the sleep duration
        stored.status -= 1;

        if (Status.duration(stored.status) == 0) {
            try log.curestatus(.{ ident, before, .Message });
            stored.status = 0; // clears EXT if present
            resetCant(volatiles);
            volatiles.Nightmare = false;
        } else {
            try log.cant(.{ ident, .Sleep });
            if (move == .Snore or move == .SleepTalk) break :slp;
            resetCant(volatiles);
            return false;
        }
    }

    if (Status.is(stored.status, .FRZ) and !(move == .FlameWheel or move == .SacredFire)) {
        resetCant(volatiles);
        try log.cant(.{ ident, .Freeze });
        return false;
    }

    if (volatiles.Flinch) {
        // Pokémon Showdown doesn't clear Flinch until its imaginary "residual" phase, meaning
        // Pokémon can sometimes flinch multiple times from the same original hit
        // if (!showdown) volatiles.Flinch = false;
        volatiles.Flinch = false;
        resetCant(volatiles);
        try log.cant(.{ ident, .Flinch });
        return false;
    }

    if (volatiles.disable.duration > 0) {
        volatiles.disable.duration -= 1;

        if (volatiles.disable.duration == 0) {
            volatiles.disable.move = 0;
            try log.end(.{ ident, .Disable });
        }
    }

    if (volatiles.Confusion) {
        assert(volatiles.confusion > 0);
        volatiles.confusion -= 1;

        if (volatiles.confusion == 0) {
            volatiles.Confusion = false;
            try log.end(.{ ident, .Confusion });
        } else {
            try log.activate(.{ ident, .Confusion });

            if (try Rolls.confused(state, player, options)) {
                volatiles.BeatUp = false;
                volatiles.Flinch = false;
                resetCant(volatiles);

                // TODO HitConfusion

                return false;
            }
        }
    }

    if (volatiles.Attract) {
        try log.activate(.{ ident, .Attract });

        if (try Rolls.attract(state, player, options)) {
            resetCant(volatiles);
            try log.cant(.{ ident, .Attract });
            return false;
        }
    }

    if (side.active.volatiles.disable.move != 0) {
        // A Pokémon that transforms after being disable may end up with less move slots
        const m = side.active.moves[side.active.volatiles.disable.move - 1].id;
        if (m != .None and m == move) {
            side.active.volatiles.Charging = false;
            resetCant(volatiles);
            try options.log.cant(.{ ident, .Disable, move });
            return false;
        }
    }

    if (Status.is(stored.status, .PAR) and try Rolls.paralyzed(state, player, options)) {
        resetCant(volatiles);
        try log.cant(.{ ident, .Paralysis });
        return false;
    }

    return true;
}

fn resetCant(volatiles: *align(8) Volatiles) void {
    volatiles.Bide = false;
    volatiles.Thrashing = false;
    volatiles.Charging = false;
    volatiles.Underground = false;
    volatiles.Flying = false;
    volatiles.Rollout = false;

    volatiles.fury_cutter = 0;
}

pub fn canMove(
    state: anytype,
    teams: *const Teams,
    player: Player,
    context: *Context,
    options: anytype,
) !bool {
    var side = state.side(player);
    const volatiles = &side.active.volatiles;

    // FIXME: pass in target to avoid lookup?
    const target = if (Move.get(context.move).target == .Self) player else player.foe();
    try options.log.move(.{
        state.active(player),
        context.move,
        state.active(target),
        context.from,
    });

    const charging = false; // TODO charging uses doUse
    const skip_pp = charging or context.move == .Struggle or
        (volatiles.BeatUp or volatiles.Thrashing or volatiles.Bide);
    if (!skip_pp) {
        const set = teams.get(player).stored(side);
        _ = decrementPP(side, set, context.move, context.mslot); // TODO if no pp return
    }

    return true;
}

pub fn canCharge(
    state: anytype,
    teams: *const Teams,
    player: Player,
    context: *Context,
    options: anytype,
) !bool {
    _ = .{ state, teams, player, context, options };
    // TODO skipsuncharge account for SolarBeam
    return true;
}

pub fn decrementPP(side: *Side, set: *const Set, move: Move, mslot: u4) bool {
    var active = &side.active;
    const volatiles = &active.volatiles;

    assert(move != .Struggle);
    assert(!volatiles.Charging and !volatiles.BeatUp and !volatiles.Thrashing and !volatiles.Bide);

    const move_slot = active.move(mslot);
    if (move_slot.pp == 0) return false;

    move_slot.pp = @as(u6, @intCast(move_slot.pp)) -% 1;
    if (volatiles.Transform) return true;

    const stored_pp = &side.stored().pp[mslot - 1];
    assert(stored_pp.* > 0);

    if (set.moves[mslot - 1] == .Mimic and move != .Mimic) return true;

    stored_pp.* = @as(u6, @intCast(stored_pp.*)) -% 1;
    assert(active.move(mslot).pp == stored_pp.*);

    return true;
}

pub fn doMove(
    comptime secondary: bool,
    state: anytype,
    teams: *const Teams,
    player: Player,
    context: *Context,
    options: anytype,
) !void {
    try checkCriticalHit(state, teams, player, context, options);
    try calcDamage(state, teams, player, context, options);
    try adjustDamage(state, teams, player, context, options);
    try randomizeDamage(state, teams, player, context, options);
    try checkHit(state, teams, player, context, options);
    if (secondary) try effectChance(state, teams, player, context, options);
    try applyDamage(state, teams, player, context, options);
    try reportOutcome(state, teams, player, context, options);
}

pub fn afterMove(
    comptime kings: bool,
    state: anytype,
    teams: *const Teams,
    player: Player,
    context: *Context,
    options: anytype,
) !bool {
    if (try destinyBond(state, teams, player, context, options)) return false;
    try buildRage(state, teams, player, context, options);
    if (kings) try kingsRock(state, teams, player, context, options);
    return true;
}

pub fn checkCriticalHit(
    state: anytype,
    teams: *const Teams,
    player: Player,
    context: *Context,
    options: anytype,
) !void {
    const move = Move.get(context.move);
    if (context.bp == 0) return;

    const side = state.side(player);
    const pokemon = side.stored();
    const set = teams.get(player).stored(side);

    var stage: u8 =
        if ((set.species == .Chansey and pokemon.item == .LuckyPunch) or
        (set.species == .Farfetchd and pokemon.item == .Stick)) 2 else 0;
    if (stage == 0) {
        if (side.active.volatiles.FocusEnergy) stage += 1;
        if (move.effect.isHighCritical()) stage += 2;
        if (pokemon.item == .ScopeLens) stage += 1;
    }
    assert(stage <= 4);

    context.crit = try Rolls.criticalHit(state, player, context.hit, CRITICAL_HITS[stage], options);
}

pub fn calcDamage(
    state: anytype,
    teams: *const Teams,
    player: Player,
    context: *Context,
    options: anytype,
) !void {
    _ = .{ state, teams, player, context, options };
}

const FORESIGHT: Types = .{ .type1 = .Normal, .type2 = .Fighting };

pub fn adjustDamage(
    state: anytype,
    _: *const Teams,
    player: Player,
    context: *Context,
    _: anytype,
) !void {
    if (context.move == .Struggle) return;

    const side = state.side(player);
    const foe = state.foe(player);
    const types = foe.active.types;

    var d: u32 = context.damage;
    if ((context.type == .Water and state.field.weather == .Rain) or
        (context.type == .Fire and state.field.weather == .Sun))
    {
        d = d *% 15 / 10;
    } else if ((context.type == .Water and state.field.weather == .Sun) or
        ((context.type == .Fire or context.move == .SolarBeam) and state.field.weather == .Rain))
    {
        d = d *% @backingInt(Effectiveness.Resisted) / 10;
    }

    if (side.active.types.includes(context.type)) d +%= d / 2;

    const neutral = @backingInt(Effectiveness.Neutral);
    const foresight = foe.active.volatiles.Foresight and FORESIGHT.includes(context.type);
    const eff1: u32 = if (foresight and types.type1 == .Ghost)
        neutral
    else
        @backingInt(context.type.effectiveness(types.type1));
    const eff2: u32 = if (foresight and types.type2 == .Ghost)
        neutral
    else
        @backingInt(context.type.effectiveness(types.type2));

    // Type effectiveness matchup precedence only matters with (NVE, SE)
    if (!showdown and (eff1 + eff2) == Effectiveness.mismatch and
        Type.precedence(context.type, types.type1) > Type.precedence(context.type, types.type2))
    {
        assert(eff2 != neutral);
        d = d *% eff2 / 10;
        assert(types.type1 != types.type2);
        assert(eff1 != neutral);
        d = d *% eff1 / 10;
    } else {
        if (eff1 != neutral) d = d *% eff1 / 10;
        if (types.type1 != types.type2 and eff2 != neutral) d = d *% eff2 / 10;
    }

    context.effectiveness =
        @intCast(if (types.type1 == types.type2) eff1 * neutral else eff1 * eff2);
    context.damage = @intCast(d);
}

pub fn randomizeDamage(
    state: anytype,
    _: *const Teams,
    player: Player,
    context: *Context,
    options: anytype,
) !void {
    if (context.damage <= 1) return;
    const random = try Rolls.damage(state, player, context.hit, options);
    options.calc.base(player.foe(), context.damage);
    context.damage = @intCast(@as(u32, context.damage) *% random / 255);
    options.calc.final(player.foe(), context.damage);
}

pub fn applyDamage(
    state: anytype,
    teams: *const Teams,
    player: Player,
    context: *Context,
    options: anytype,
) !void {
    // TODO failuretext (if not Bide) + applydamage
    _ = .{ state, teams, player, context, options };
}

// TODO: set damage = 0 if missed and not (High) Jump Kick
pub fn checkHit(
    state: anytype,
    _: *const Teams,
    player: Player,
    context: *Context,
    options: anytype,
) !void {
    const side = state.side(player);
    const foe = state.foe(player);

    const move = Move.get(context.move);

    if (move.effect == .DreamEater and !Status.is(foe.stored().status, .SLP)) {
        context.miss = true;
        return;
    }
    if (foe.active.volatiles.Protect) {
        context.miss = true;
        return;
    }
    const drain = move.effect == .DrainHP or move.effect == .DreamEater;
    if (drain and foe.active.volatiles.Substitute) {
        context.miss = true;
        return;
    }
    if (foe.active.volatiles.LockOn) {
        foe.active.volatiles.LockOn = false;
        context.miss = foe.active.volatiles.Flying and move.extra.underground;
        return;
    }
    assert(!(foe.active.volatiles.Flying and foe.active.volatiles.Underground));
    if (foe.active.volatiles.Flying) {
        if (!move.extra.flying) {
            context.miss = true;
            return;
        }
    } else if (foe.active.volatiles.Underground) {
        if (!move.extra.underground) {
            context.miss = true;
            return;
        }
    }
    if (move.effect == .Thunder) {
        if (state.field.weather == .Rain) {
            context.miss = false;
            return;
        } else if (state.field.weather == .Sun) {
            // This latter part gets applied in a separate Thunder accuracy handler
            // on the cartridge but it makes more sense to just do it here
            context.accuracy = Gen12.percent(50) + 1;
        }
    }
    if (move.effect == .AlwaysHit) {
        context.miss = false;
        return;
    }

    var accuracy: u32 = context.accuracy;
    assert(accuracy > 0);
    if (foe.active.boosts.evasion <= side.active.boosts.accuracy or
        !foe.active.volatiles.Foresight)
    {
        var boost = ACCURACY_BOOSTS[@as(u4, @intCast(@as(i8, side.active.boosts.accuracy) + 6))];
        accuracy = (accuracy * boost) >> 16;
        boost = ACCURACY_BOOSTS[@as(u4, @intCast(@as(i8, -foe.active.boosts.evasion) + 6))];
        accuracy = (accuracy * boost) >> 16;
        accuracy = @min(255, @max(1, accuracy));
    }

    if (foe.stored().item == .BrightPowder) {
        accuracy -|= 20;
    }

    // The accuracy roll is skipped entirely if maxed
    context.miss = if (accuracy == 255)
        false
    else
        !try Rolls.hit(state, player, @intCast(accuracy), options);
}

fn checkFaint(
    state: anytype,
    teams: *const Teams,
    player: Player,
    options: anytype,
) @TypeOf(options.log).Error!?Result {
    const side = state.side(player);
    const foe = state.foe(player);

    const player_fainted = side.stored().hp == 0;
    const foe_fainted = foe.stored().hp == 0;
    if (!(player_fainted or foe_fainted)) return null;

    const player_out = player_fainted and findFirstAlive(side) == 0;
    const foe_out = foe_fainted and findFirstAlive(foe) == 0;
    const more = player_out or foe_out;

    if (player_fainted) try faint(state, teams, player, !(more or foe_fainted), options);
    if (foe_fainted) try faint(state, teams, player.foe(), !more, options);

    if (player_out and foe_out) {
        try options.log.tie(.{});
        return .Tie;
    } else if (player_out) {
        try options.log.win(.{player.foe()});
        return if (player == .P1) .Lose else .Win;
    } else if (foe_out) {
        try options.log.win(.{player});
        return if (player == .P1) .Win else .Lose;
    }

    const player_choice: Choice.Type = if (player_fainted) .Switch else .Pass;
    const foe_choice: Choice.Type = if (foe_fainted) .Switch else .Pass;
    if (player == .P1) return .{ .p1 = player_choice, .p2 = foe_choice };
    return .{ .p1 = foe_choice, .p2 = player_choice };
}

fn faint(
    state: anytype,
    teams: *const Teams,
    player: Player,
    done: bool,
    options: anytype,
) !void {
    var side = state.side(player);
    var foe = state.foe(player);
    assert(side.stored().hp == 0);

    var foe_volatiles = &foe.active.volatiles;
    foe_volatiles.BeatUp = false;

    // We always need to clear status for Pokémon Showdown's Sleep/Freeze Clause Mod
    const status = side.stored().status;

    side.stored().status = 0;
    // This shouldn't matter, but Pokémon Showdown decides double switching priority based on speed,
    // and resets a Pokémon's stats when it faints... only it still factors in paralysis -_-
    if (showdown) {
        const spe = teams.get(player).stored(side).stats.spe;
        side.active.stats.spe = if (Status.is(status, .PAR)) @max(spe / 4, 1) else spe;
    }

    try options.log.faint(.{ state.active(player), done });
    options.calc.capped(player);
}

// TODO: see if we can move *before* applyDamage and include failuretext logic
pub fn reportOutcome(
    state: anytype,
    _: *const Teams,
    player: Player,
    context: *Context,
    options: anytype,
) !void {
    const foe_ident = state.active(player.foe());
    if (context.crit) try options.log.crit(.{foe_ident});
    if (!context.immune()) {
        if (context.effectiveness > Effectiveness.neutral) {
            try options.log.supereffective(.{foe_ident});
        } else if (context.effectiveness < Effectiveness.neutral) {
            try options.log.resisted(.{foe_ident});
        }
    }
}

pub fn effectChance(
    state: anytype,
    _: *const Teams,
    player: Player,
    context: *Context,
    options: anytype,
) !void {
    const rate = Move.get(context.move).chance;
    const sub = state.foe(player).active.volatiles.Substitute;
    if (rate == 0 or context.miss) {
        if (!showdown and !sub) state.rng.advance(1);
        context.proc = false;
        return;
    }
    // FIXME: only commit secondary chance roll if effect actually is successful (doesn't fail)
    context.proc = !sub and try Rolls.secondaryChance(state, player, rate, options);
}

fn handleResidual(state: anytype, teams: *const Teams, player: Player, options: anytype) !bool {
    var side = state.side(player);
    var stored = side.stored();
    const set = teams.get(player).stored(side);
    const ident = state.active(player);
    var volatiles = &side.active.volatiles;

    // TODO if (stored.hp == 0) return;
    assert(stored.hp > 0);

    const brn = Status.is(stored.status, .BRN);
    if (brn or Status.is(stored.status, .PSN)) {
        var damage: u16 = undefined;
        if (volatiles.Toxic) {
            volatiles.toxic += 1;
            damage = @max(set.stats.hp / 16, 1) * volatiles.toxic;
        } else {
            damage = @max(set.stats.hp / 8, 1);
        }

        stored.hp -|= damage;
        // Pokémon Showdown uses damage [of] here but its not relevant in Generation II
        try options.log.damage(.{
            ident,
            stored,
            set,
            if (brn) Damage.Burn else Damage.Poison,
        });
        if (stored.hp == 0) return true;
    }

    if (volatiles.LeechSeed) {
        var foe = state.foe(player);
        var foe_stored = foe.stored();
        const foe_set = teams.get(player.foe()).stored(foe);
        const foe_ident = state.active(player.foe());

        // if (foe_stored.hp == 0) {
        //     assert(showdown);
        //     return;
        // }

        const damage = @max(set.stats.hp / 8, 1);
        stored.hp -|= damage;
        // As above, Pokémon Showdown uses damage [of] but its not relevant
        try options.log.damage(.{ ident, stored, set, .LeechSeed });

        const before = foe_stored.hp;
        foe_stored.hp = @min(foe_stored.hp + damage, foe_set.stats.hp);
        // Pokémon Showdown uses the less specific heal here instead of drain... because reasons?
        if (foe_stored.hp > before) {
            try options.log.heal(.{ foe_ident, foe_stored, foe_set, .Silent });
        }
        if (stored.hp == 0) return true;
    }

    if (volatiles.Nightmare) {
        stored.hp -|= @max(set.stats.hp / 4, 1);
        // ibid
        try options.log.damage(.{ ident, stored, set, .Nightmare });
        if (stored.hp == 0) return true;
    }

    if (volatiles.Curse) {
        stored.hp -|= @max(set.stats.hp / 4, 1);
        // ibid
        try options.log.damage(.{ ident, stored, set, .Curse });
        if (stored.hp == 0) return true;
    }

    return false;
}

fn betweenTurns(state: anytype, teams: *const Teams, mslot: u4, options: anytype) !?Result {
    const players = comptime std.enums.values(Player);

    if (try checkFaint(state, teams, .P1, options)) |r| return r;

    // Future Sight
    inline for (players) |player| {
        var side = state.side(player);
        var future_sight = &side.conditions.future_sight;

        if (future_sight.count > 0) {
            future_sight.count -= 1;
            assert(future_sight.count != 0);
            if (future_sight.count == 1) {
                try options.log.end(.{ state.active(player), .FutureSight });
                // TODO doMove
            }
        }
    }
    if (try checkFaint(state, teams, .P1, options)) |r| return r;

    // Weather
    if (state.field.weather != .None) {
        state.field.weather_duration -= 1;

        if (state.field.weather_duration == 0) {
            state.field.weather = .None;
            try options.log.weather(.{ state.field.weather, protocol.Weather.None });
        } else {
            try options.log.weather(.{ state.field.weather, protocol.Weather.Upkeep });
            if (state.field.weather == .Sandstorm) {
                inline for (players) |player| {
                    var side = state.side(player);
                    const active = side.active;
                    if (!(active.volatiles.Underground or active.types.sandstormImmune())) {
                        const set = teams.get(player).stored(side);
                        side.stored().hp -|= @max(set.stats.hp / 8, 1);
                        try options.log.damage(.{
                            state.active(player),
                            side.stored(),
                            set,
                            .Sandstorm,
                        });
                    }
                }
                if (try checkFaint(state, teams, .P1, options)) |r| return r;
            }
        }
    }

    // Binding
    inline for (players) |player| {
        var side = state.side(player);
        var volatiles = &side.active.volatiles;
        const ident = state.active(player);

        if (volatiles.bind.duration > 0 and !volatiles.Substitute) {
            volatiles.bind.duration -= 1;
            if (volatiles.bind.duration == 0) {
                const reason = @backingInt(End.Bind) + volatiles.bind.reason - 1;
                try options.log.end(.{ ident, @as(End, @fromBackingInt(reason)) });
            } else {
                var reason = @backingInt(Activate.Bind) + volatiles.bind.reason - 1;
                try options.log.activate(.{ ident, @as(Activate, @fromBackingInt(reason)) });

                reason = @backingInt(Damage.Bind) + volatiles.bind.reason - 1;
                const set = teams.get(player).stored(side);
                side.stored().hp -|= @max(set.stats.hp / 16, 1);
                try options.log.damage(.{
                    ident,
                    side.stored(),
                    set,
                    @as(Damage, @fromBackingInt(reason)),
                });
            }
        }
    }
    if (try checkFaint(state, teams, .P1, options)) |r| return r;

    // Perish Song
    inline for (players) |player| {
        var side = state.side(player);
        var volatiles = &side.active.volatiles;

        if (volatiles.PerishSong) {
            volatiles.perish_song -= 1;

            assert(volatiles.perish_song < 3);
            const reason = @backingInt(Start.PerishSong0) + volatiles.perish_song;
            try options.log.start(.{ state.active(player), @as(Start, @fromBackingInt(reason)) });

            if (volatiles.perish_song == 0) {
                volatiles.PerishSong = false;
                side.stored().hp = 0;
            }
        }
    }
    if (try checkFaint(state, teams, .P1, options)) |r| return r;

    // Leftovers
    inline for (players) |player| {
        const side = state.side(player);
        var stored = side.stored();

        if (stored.item == .Leftovers) {
            const set = teams.get(player).stored(side);
            const before = stored.hp;
            stored.hp = @min(stored.hp + @max(set.stats.hp / 16, 1), set.stats.hp);
            if (stored.hp > before) {
                try options.log.heal(.{ state.active(player), stored, set, .Leftovers });
            }
        }
    }

    // Mystery Berry
    inline for (players) |player| {
        const stored = state.side(player).stored();

        if (stored.item == .MysteryBerry) {
            // TODO stored and active moves, transform, etc
        }
    }

    // Defrost
    inline for (players) |player| {
        var side = state.side(player);

        if (Status.is(side.stored().status, .FRZ) and
            !side.active.volatiles.frozen and
            try Rolls.defrost(state, player, options))
        {
            try options.log.curestatus(.{ state.active(player), side.stored().status, .Message });
            side.stored().status = 0;
        }
    }

    // Side Conditions
    if (showdown) {
        inline for (players) |player| {
            try updateSideCondition(state, player, "Reflect", "reflect", options);
        }
        inline for (players) |player| {
            try updateSideCondition(state, player, "LightScreen", "light_screen", options);
        }
        inline for (players) |player| {
            try updateSideCondition(state, player, "Safeguard", "safeguard", options);
        }
    } else {
        inline for (players) |player| {
            try updateSideCondition(state, player, "Safeguard", "safeguard", options);
        }
        inline for (players) |player| {
            try updateSideCondition(state, player, "LightScreen", "light_screen", options);
            try updateSideCondition(state, player, "Reflect", "reflect", options);
        }
    }

    // Healing items
    inline for (players) |player| {
        var side = state.side(player);
        var stored = side.stored();
        const ident = state.active(player);

        const item = stored.item;
        const num = @backingInt(item);
        if (num >= @backingInt(Item.Berry)) {
            if (num <= @backingInt(Item.GoldBerry)) {
                const set = teams.get(player).stored(side);
                const half = set.stats.hp / 2;
                const proc = if (showdown) stored.hp <= half else stored.hp < half;
                if (proc) {
                    assert(stored.hp != 0);
                    try options.log.enditem(.{ ident, item, .Eat });
                    stored.item = .None;

                    const offset = num - @backingInt(Item.Berry);
                    assert(offset < 3);
                    stored.hp = @min(stored.hp + ((offset + 1) * 10), set.stats.hp);
                    const reason: Heal = @fromBackingInt(@backingInt(Heal.Berry) + offset);
                    try options.log.heal(.{ ident, stored, set, reason });
                }
            } else if (num < @backingInt(Item.BitterBerry)) {
                const status = stored.status;
                const proc = if (item == .MiracleBerry)
                    Status.any(status) or side.active.volatiles.Confusion
                else
                    Status.is(
                        status,
                        @fromBackingInt(@intCast(num - @backingInt(Item.MintBerry) + 2)),
                    );

                if (proc) {
                    try options.log.enditem(.{ ident, item, .Eat });
                    stored.item = .None;

                    // FIXME wtf?
                    // side.active.volatiles.Toxic = false;
                    // side.active.volatiles.Nightmare = false;
                    if (item == .MiracleBerry and side.active.volatiles.Confusion) {
                        side.active.volatiles.Confusion = false;
                        try options.log.end(.{ ident, .Confusion });
                    }
                    if (Status.any(status)) {
                        stored.status = 0;

                        // FIXME recalc stats

                        try options.log.curestatus(.{ ident, status, .Message });
                    }
                }
            } else if (num == @backingInt(Item.BitterBerry)) {
                if (side.active.volatiles.Confusion) {
                    try options.log.enditem(.{ ident, stored.item, .Eat });
                    stored.item = .None;

                    side.active.volatiles.Confusion = false;
                    try options.log.end(.{ ident, .Confusion });
                }
            }
        }
    }

    // Encore
    inline for (players) |player| {
        var side = state.side(player);
        var volatiles = &side.active.volatiles;

        if (volatiles.Encore) {
            volatiles.encore -= 1;

            if (volatiles.encore == 0 or side.active.move(mslot).pp == 0) {
                volatiles.Encore = false;
                try options.log.end(.{ state.active(player), .Encore });
            }
        }
    }

    return null;
}

fn updateSideCondition(
    state: anytype,
    player: Player,
    comptime key: []const u8,
    comptime value: []const u8,
    options: anytype,
) !void {
    var side = state.side(player);
    if (@field(side.conditions, key)) {
        @field(side.conditions, value) -= 1;

        if (@field(side.conditions, value) == 0) {
            @field(side.conditions, key) = false;
            try options.log.sideend(.{ player, @field(protocol.Side, key) });
        }
    }
}

fn endTurn(state: anytype, options: anytype) @TypeOf(options.log).Error!Result {
    state.turn += 1;

    if (pkmn.options.mod and state.turn > 1000) {
        try options.log.tie(.{});
        return .Tie;
    } else if (state.turn >= 65535) {
        return .Error;
    }

    try options.log.turn(.{state.turn});

    return .Default;
}

pub fn buildRage(
    state: anytype,
    teams: *const Teams,
    player: Player,
    context: *Context,
    options: anytype,
) !void {
    assert(!context.miss); // TODO
    var foe = state.foe(player);
    if (foe.active.volatiles.Rage) {
        const foe_ident = state.active(player.foe());
        if (showdown) {
            if (foe.active.boosts.atk < 6 and foe.active.stats.atk < MAX_STAT_VALUE) {
                modifyStat(teams, foe, teams.get(player.foe()), .up, .atk, 1);
                try options.log.boost(.{ foe_ident, .Rage, 1 });
            }
        } else {
            foe.active.volatiles.rage +|= 1;
            try options.log.activate(.{ foe_ident, .Rage });
        }
    }
}

pub fn kingsRock(
    state: anytype,
    _: *const Teams,
    player: Player,
    context: *Context,
    options: anytype,
) !void {
    assert(!context.miss); // TODO
    var foe = state.foe(player);
    const flinch = state.side(player).stored().item == .KingsRock and
        !foe.active.volatiles.Substitute and
        try Rolls.item(state, player, options);
    if (flinch) {
        foe.active.volatiles.Recharging = false;
        foe.active.volatiles.Flinch = true;
    }
}

pub fn destinyBond(
    state: anytype,
    _: *const Teams,
    player: Player,
    _: *Context,
    options: anytype,
) !bool {
    const foe = state.foe(player);
    if (foe.stored().hp > 0) return false;

    if (foe.active.volatiles.DestinyBond) {
        state.side(player).stored().hp = 0;
        try options.log.activate(.{ state.active(player.foe()), .DestinyBond });
    }
    return true;
}

pub const Effects = struct {
    pub fn attract(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        const side = state.side(player);
        var foe = state.foe(player);

        if (context.miss) {
            if (!showdown) return options.log.fail(.{ state.active(player.foe()), .None });
            try options.log.lastmiss(.{});
            return options.log.miss(.{state.active(player)});
        }

        const gender: u8 = @backingInt(teams.get(player).stored(side).dvs.gender);
        const foe_gender: u8 = @backingInt(teams.get(player.foe()).stored(foe).dvs.gender);
        if (gender + foe_gender != 1) {
            return options.log.immune(.{ state.active(player.foe()), .None });
        } else if (foe.active.volatiles.Flying or foe.active.volatiles.Underground) {
            try options.log.lastmiss(.{});
            return options.log.miss(.{state.active(player)});
        } else if (foe.active.volatiles.Attract) {
            return options.log.fail(.{ state.active(player.foe()), .None });
        }

        foe.active.volatiles.Attract = true;
        try options.log.start(.{ state.active(player.foe()), .Attract });
    }

    pub fn batonPass(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        _ = .{ state, teams, player, context, options }; // TODO
    }

    pub fn beatUp(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        _ = .{ state, teams, player, context, options }; // TODO
    }

    pub fn bellyDrum(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        assert(!context.miss);
        var side = state.side(player);
        const team = teams.get(player);
        const set = team.stored(side);

        const ident = state.active(player);

        assert(side.active.boosts.atk >= -6 and side.active.boosts.atk <= 6);
        if (side.active.boosts.atk == 6 or side.active.stats.atk == MAX_STAT_VALUE) {
            return options.log.fail(.{ ident, .None });
        }

        const hp = @max(set.stats.hp / 2, 1);
        if (side.stored().hp <= hp) {
            modifyStat(teams, side, team, .up, .atk, 2);
            try options.log.boost(.{ ident, .Attack, @as(i8, 2), .Silent });
            return options.log.fail(.{ ident, .None });
        } else {
            side.stored().hp -= hp;
            try options.log.damage(.{ ident, side.stored(), set, .None });

            const before = side.active.boosts.atk;
            var i: usize = 0;
            while (i < 6 and side.active.stats.atk < MAX_STAT_VALUE) : (i += 1) {
                modifyStat(teams, side, team, .up, .atk, 2);
            }
            try options.log.boost(.{ ident, .Attack, @as(i8, side.active.boosts.atk) - before });
        }
    }

    pub const bide = struct {
        pub fn store(
            state: anytype,
            _: *const Teams,
            player: Player,
            context: *Context,
            options: anytype,
        ) !void {
            var side = state.side(player);
            var volatiles = &side.active.volatiles;

            const ident = state.active(player);

            if (!volatiles.Bide) return;

            volatiles.attacks -= 1;
            if (volatiles.attacks != 0) return options.log.activate(.{ ident, .Bide });

            volatiles.Bide = false;
            try options.log.end(.{ ident, .Bide });

            context.damage = volatiles.bide *% 2;
            volatiles.bide = 0;

            if (context.damage == 0) context.miss = true;
        }

        pub fn unleash(
            state: anytype,
            teams: *const Teams,
            player: Player,
            context: *Context,
            options: anytype,
        ) !void {
            _ = .{ state, teams, player, context, options }; // TODO
        }
    };

    pub fn binding(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var foe = state.foe(player);

        if (context.miss) return;
        if (foe.active.volatiles.bind.duration > 0) return;
        if (foe.active.volatiles.Substitute) return;

        foe.active.volatiles.bind = .{
            .duration = Rolls.bindingDuration(state, player, options),
            .reason = Move.get(context.move).extra.protocol,
        };
    }

    pub fn burnChance(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var foe = state.foe(player);
        var foe_stored = foe.stored();

        if (context.miss) return;
        // Nothing is immune to Fire-type, but Ghosts are immune to burnChance called by Tri Attack
        if (context.immune()) return;
        if (foe.active.volatiles.Substitute) return;
        if (Status.any(foe_stored.status)) {
            if (Status.is(foe_stored.status, .FRZ)) {
                assert(Move.get(context.move).type == .Fire or context.move == .TriAttack);
                try options.log.curestatus(.{
                    state.active(player.foe()),
                    foe_stored.status,
                    .Message,
                });
                foe_stored.status = 0;
            }
            return;
        }
        if (!context.proc) return;
        if (foe.conditions.Safeguard) return;
        if (foe.active.types.includes(Move.get(context.move).type) and context.move != .TriAttack) {
            return;
        }

        foe_stored.status = Status.init(.BRN);
        foe.active.stats.atk = @max(foe.active.stats.atk / 2, 1);

        try options.log.status(.{ state.active(player.foe()), foe_stored.status, .None });

        // TODO: check for status berry
    }

    pub fn confusion(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        _ = .{ state, teams, player, context, options }; // TODO
    }

    pub fn confusionChance(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        _ = .{ state, teams, player, context, options }; // TODO
    }

    pub fn conversion(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);

        var n: u3 = 0;
        for (side.active.moves) |m| {
            if (convertible(side.active, m.id)) n += 1;
        }
        if (n == 0) return options.log.fail(.{ state.active(player), .None });

        side.active.types.type1 = try Rolls.conversion(state, player, n, options);
        side.active.types.type2 = side.active.types.type1;
    }

    pub fn conversion2(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        if (context.miss) return options.log.fail(.{ state.active(player), .None });

        var side = state.side(player);

        const last = state.foe(player).lastMove(false);
        if (last == .None) return options.log.fail(.{ state.active(player), .None });
        const move = Move.get(last);
        if (move.type == .@"???") return options.log.fail(.{ state.active(player), .None });

        side.active.types.type1 = try Rolls.conversion2(state, player, move.type, options);
        side.active.types.type2 = side.active.types.type1;
    }

    pub fn counter(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        _: anytype,
    ) !void {
        assert(context.move == .Counter or context.move == .MirrorCoat);

        const foe = state.foe(player);

        context.miss = true;
        const last = foe.lastMove(false);

        if (last == .None) return;
        if (last == context.move) return;

        const immune = context.immune();
        context.effectiveness = Effectiveness.neutral;
        if (immune) {
            context.damage = 0;
            return;
        }

        const move = Move.get(last);
        if (move.bp == 0) return;
        if (move.type.special() != (context.move == .MirrorCoat)) return;
        if (context.damage == 0) return;

        context.damage *|= 2;
        context.miss = false;
    }

    pub fn curse(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);
        var foe = state.foe(player);
        const team = teams.get(player);

        const ident = state.active(player);
        const foe_ident = state.active(player.foe());

        if (side.active.types.includes(.Ghost)) {
            if (foe.active.volatiles.Flying or foe.active.volatiles.Underground) {
                try options.log.lastmiss(.{});
                return options.log.miss(.{state.active(player)});
            } else if (foe.active.volatiles.Substitute) {
                return options.log.activate(.{ foe_ident, .SubstituteBlock, context.move });
            } else if (foe.active.volatiles.Curse) {
                return options.log.fail(.{ foe_ident, .None });
            }

            foe.active.volatiles.Curse = true;
            try options.log.start(.{ foe_ident, .Curse });

            const set = team.stored(side);
            side.stored().hp -|= @max(set.stats.hp / 2, 1);
            try options.log.damage(.{ ident, side.stored(), set, .Curse });
        } else {
            const stats = &side.active.stats;
            const boosts = &side.active.boosts;

            const max_atk = boosts.atk == 6 or stats.atk == MAX_STAT_VALUE;
            const max_def = boosts.def == 6 or stats.def == MAX_STAT_VALUE;
            if (max_atk and max_def) return options.log.fail(.{ ident, .None });

            if (!(boosts.spe == -6 or stats.spe == 1)) {
                assert(boosts.spe >= -6 and boosts.spe <= 6);
                modifyStat(teams, side, team, .down, .spe, 1);
                try options.log.boost(.{ ident, .Speed, @as(i8, -1) });
            }
            if (!max_atk) {
                assert(boosts.atk >= -6 and boosts.atk <= 6);
                modifyStat(teams, side, team, .up, .atk, 1);
                try options.log.boost(.{ ident, .Attack, @as(i8, 1) });
            }
            if (!max_def) {
                assert(boosts.def >= -6 and boosts.def <= 6);
                modifyStat(teams, side, team, .up, .def, 1);
                try options.log.boost(.{ ident, .Defense, @as(i8, 1) });
            }
        }
    }

    pub fn defenseCurl(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        _: anytype,
    ) !void {
        state.side(player).active.volatiles.DefenseCurl = true;
    }

    pub fn defrost(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);
        if (!Status.is(side.stored().status, .FRZ)) return;
        try options.log.curestatus(.{ state.active(player), side.stored().status, .Message });
        side.stored().status = 0;
    }

    pub fn destinyBond(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        state.side(player).active.volatiles.DestinyBond = true;
        try options.log.singlemove(.{ state.active(player), Move.DestinyBond });
    }

    pub fn disable(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var foe = state.foe(player);
        var volatiles = &foe.active.volatiles;
        const foe_ident = state.active(player.foe());

        if (context.miss) {
            if (!showdown) return options.log.fail(.{ foe_ident, .None });
            try options.log.lastmiss(.{});
            return options.log.miss(.{state.active(player)});
        }
        if (volatiles.disable.move != 0) return options.log.fail(.{ foe_ident, .None });

        const last = state.foe(player).lastMove(false);
        if (last == .None or last == .Struggle) return options.log.fail(.{ foe_ident, .None });

        var slot: u3 = 0;
        for (foe.active.moves, 0..) |m, i| {
            if (m.id == .None) break;
            if (m.id == last) {
                slot = @intCast(i + 1);
                break;
            }
        }
        if (slot == 0) return options.log.fail(.{ foe_ident, .None });
        const move = foe.active.move(slot);
        if (move.pp == 0) return options.log.fail(.{ foe_ident, .None });

        volatiles.disable.move = slot;
        volatiles.disable.duration = Rolls.disableDuration(state, player, options);

        try options.log.start(.{ foe_ident, .Disable, move.id });
    }

    pub const double = struct {
        pub fn flying(
            state: anytype,
            _: *const Teams,
            player: Player,
            context: *Context,
            _: anytype,
        ) !void {
            if (state.foe(player).active.volatiles.Flying) context.damage *|= 2;
        }

        pub fn underground(
            state: anytype,
            _: *const Teams,
            player: Player,
            context: *Context,
            _: anytype,
        ) !void {
            if (state.foe(player).active.volatiles.Underground) context.damage *|= 2;
        }

        pub fn minimize(
            state: anytype,
            _: *const Teams,
            player: Player,
            context: *Context,
            _: anytype,
        ) !void {
            if (state.foe(player).active.volatiles.minimized) context.damage *|= 2;
        }
    };

    pub fn drainHP(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        const side = state.side(player);
        var stored = side.stored();
        const set = teams.get(player).stored(side);
        const ident = state.active(player);

        assert(context.damage != 0);

        if (stored.hp == set.stats.hp) return;
        stored.hp = @min(set.stats.hp, stored.hp + @max(context.damage / 2, 1));

        try options.log.heal(.{ ident, stored, set, .Drain, state.active(player.foe()) });
    }

    pub fn encore(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var foe = state.foe(player);
        var volatiles = &foe.active.volatiles;
        const foe_ident = state.active(player.foe());

        const last = state.foe(player).lastMove(true);
        const failed = last == .None or last == .Struggle or
            last == .Encore or last == .MirrorMove;
        if (failed) return options.log.fail(.{ foe_ident, .None });

        var slot: u3 = 0;
        for (foe.active.moves, 0..) |m, i| {
            if (m.id == .None) break;
            if (m.id == last) {
                slot = @intCast(i + 1);
                break;
            }
        }
        if (slot == 0) return options.log.fail(.{ foe_ident, .None });
        const move = foe.active.move(slot);
        if (move.pp == 0) return options.log.fail(.{ foe_ident, .None });

        if (context.miss) {
            if (!showdown) return options.log.fail(.{ foe_ident, .None });
            try options.log.lastmiss(.{});
            return options.log.miss(.{state.active(player)});
        }
        if (volatiles.Encore) return options.log.fail(.{ foe_ident, .None });

        volatiles.Encore = true;
        volatiles.encore = Rolls.encoreDuration(state, player, options);

        try options.log.start(.{ foe_ident, .Encore, move.id });
    }

    pub fn explode(state: anytype, _: *const Teams, player: Player, _: *Context, _: anytype) !void {
        var side = state.side(player);
        var stored = side.stored();

        stored.hp = 0;
        // Pokémon Showdown sets the status to 0 on faint(), and we need to do the same to be able
        // to correctly implement Pokémon Showdown's dumb speed-based switch mechanics
        if (!showdown) stored.status = 0;
        side.active.volatiles.LeechSeed = false;
        side.active.volatiles.DestinyBond = false;
    }

    pub fn falseSwipe(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        _: anytype,
    ) !void {
        const foe = state.foe(player);
        assert(foe.stored().hp > 0);
        // FIXME crit?
        if (context.damage >= foe.stored().hp) context.damage = foe.stored().hp - 1;
    }

    pub fn fixedDamage(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        const side = state.side(player);
        const foe = state.foe(player);
        const set = teams.get(player).stored(side);

        context.damage = switch (Move.get(context.move).effect) {
            .SuperFang => @max(foe.stored().hp / 2, 1),
            .LevelDamage => set.level,
            .FixedDamage => if (context.move == .SonicBoom) 20 else 40,
            .Psywave => try Rolls.psywave(
                state,
                player,
                @intCast(@as(u16, set.level) * 3 / 2),
                options,
            ),
            else => unreachable,
        };
    }

    pub fn flinchChance(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        _: anytype,
    ) !void {
        const foe = state.foe(player);
        const status = foe.stored().status;
        var volatiles = &foe.active.volatiles;

        if (volatiles.Substitute) return;
        if (Status.is(status, .FRZ) or Status.is(status, .SLP)) return;
        if (!context.first) return;
        if (!context.proc) return;

        volatiles.Flinch = true;
        volatiles.Recharging = false;
    }

    pub fn flyDig(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        _ = .{ state, teams, player, context, options }; // TODO
    }

    pub fn focusEnergy(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);

        if (side.active.volatiles.FocusEnergy) {
            return if (!showdown) try options.log.fail(.{ state.active(player), .None });
        }

        side.active.volatiles.FocusEnergy = true;
        try options.log.start(.{ state.active(player), .FocusEnergy });
    }

    pub fn forceSwitch(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        assert(!context.miss); // FIXME ensure checkHit handles fail message

        const foe = state.foe(player);
        const foe_team = teams.get(player.foe());

        if (context.first) return options.log.fail(.{ state.active(player), .None });

        var slots: [5]u4 = undefined;
        var n: u4 = 0;
        var i: usize = 0;
        for (foe.order, 0..) |id, j| {
            if (id == 0) break;
            if (foe_team.sets[id - 1].species == .None) break;
            n += 1;
            if (j == 0) continue;
            if (foe.pokemon[id - 1].hp > 0) {
                slots[i] = @intCast(j + 1);
                i += 1;
            }
        }

        if (i == 0) return options.log.fail(.{ state.active(player), .None });

        const slot = try Rolls.forceSwitch(state, player, slots[0..i], n, options);
        try switchIn(state, teams, player.foe(), slot, .Drag, options);
    }

    pub fn foresight(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var foe = state.foe(player);

        if (context.miss) {
            if (!showdown) return options.log.fail(.{ state.active(player), .None });
            try options.log.lastmiss(.{});
            return options.log.miss(.{state.active(player)});
        }

        if (foe.active.volatiles.Flying or foe.active.volatiles.Underground) {
            try options.log.lastmiss(.{});
            return options.log.miss(.{state.active(player)});
        } else if (foe.active.volatiles.Foresight) {
            return options.log.fail(.{ state.active(player), .None });
        }

        foe.active.volatiles.Foresight = true;
        try options.log.start(.{ state.active(player.foe()), .Foresight });
    }

    pub fn freezeChance(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var foe = state.foe(player);
        var foe_stored = foe.stored();
        const foe_ident = state.active(player.foe());

        if (foe.active.volatiles.Substitute) return;
        if (Status.any(foe_stored.status)) return;

        // Nothing is immune to Ice-type, but Ghosts are immune to freezeChance called by Tri Attack
        if (context.immune()) return;
        if (state.field.weather == .Sun) return;
        if (foe.active.types.includes(Move.get(context.move).type) and context.move != .TriAttack) {
            return;
        }
        if (!context.proc) return;
        if (foe.conditions.Safeguard) return;
        // Freeze Clause Mod
        if (pkmn.options.mod) for (foe.pokemon) |p| if (Status.is(p.status, .FRZ)) return;

        foe_stored.status = Status.init(.FRZ);
        try options.log.status(.{ foe_ident, foe_stored.status, .None });

        // TODO: check for status berry

        foe.active.volatiles.Recharging = false;
        foe.active.volatiles.frozen = true;
    }

    // TODO FIXME showdown calls this before calcDamage (after checkHit) and modifies context.bp!
    pub fn furyCutter(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        _: anytype,
    ) !void {
        var side = state.side(player);
        var volatiles = &side.active.volatiles;

        if (context.miss) {
            volatiles.fury_cutter = 0;
            return;
        }

        assert(volatiles.fury_cutter <= 5);
        if (volatiles.fury_cutter < 5) volatiles.fury_cutter += 1;
        const shift: u3 = @intCast(volatiles.fury_cutter - 1);

        if (showdown) {
            context.bp <<= shift;
            assert(context.bp <= 160);
        } else {
            context.damage = @intCast(@min(65535, @as(u32, context.damage) << @as(u5, shift)));
        }
    }

    pub fn futureSight(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        _ = .{ state, teams, player, context, options }; // TODO
    }

    pub fn happiness(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        _: anytype,
    ) !void {
        const val = teams.get(player).stored(state.side(player)).happiness;
        const frustration = Move.get(context.move).effect == .Frustration;
        context.bp = @intCast((@as(u16, if (frustration) 255 - val else val) * 10) / 25);
    }

    pub fn haze(
        state: anytype,
        teams: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);
        var stats = unmodifiedStats(teams, side, teams.get(player));
        side.active.boosts = .{};
        inline for (STATS) |s| @field(side.active.stats, s) = @field(stats, s);
        statusModify(side.stored().status, &side.active.stats);

        var foe = state.foe(player);
        stats = unmodifiedStats(teams, foe, teams.get(player.foe()));
        foe.active.boosts = .{};
        inline for (STATS) |s| @field(foe.active.stats, s) = @field(stats, s);
        statusModify(foe.stored().status, &foe.active.stats);

        try options.log.clearallboost(.{});
    }

    pub fn heal(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);
        var stored = side.stored();
        const team = teams.get(player);
        const set = team.stored(side);
        const ident = state.active(player);

        if (set.stats.hp == stored.hp) return options.log.fail(.{ ident, .None });

        const rest = context.move == .Rest;
        if (rest) {
            // Adding the sleep status runs the sleep condition handler to roll duration
            if (showdown) state.rng.advance(1);
            side.active.volatiles.Toxic = false;
            stored.status = Status.slf(3);
            recomputeStats(teams, side, team);
            try options.log.status(.{ ident, stored.status, .From, Move.Rest });
            stored.hp = set.stats.hp;
        } else {
            stored.hp = @min(set.stats.hp, stored.hp + (set.stats.hp / 2));
        }
        try options.log.heal(.{ ident, stored, set, if (rest) Heal.Silent else Heal.None });
    }

    pub fn healBell(
        state: anytype,
        teams: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);
        side.active.volatiles.Nightmare = false;

        try options.log.cureteam(.{state.active(player)});
        for (&side.pokemon) |*p| p.status = 0;

        // We technically only need to recompute stats if the active Pokémon was burned/paralyzed,
        // but adding a branch to check for that is probably more expensive than just recomputing
        recomputeStats(teams, side, teams.get(player));
    }

    pub fn hiddenPower(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        _: anytype,
    ) !void {
        const set = teams.get(player).stored(state.side(player));
        context.bp = set.dvs.power();
        context.type = set.dvs.type;
    }

    pub fn hyperBeam(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        state.side(player).active.volatiles.Recharging = true;
        try options.log.mustrecharge(.{state.active(player)});
    }

    pub fn leechSeed(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var foe = state.foe(player);

        if (showdown) {
            // Invulnerability trumps type immunity on Pokémon Showdown
            const invulnerable = foe.active.volatiles.Underground or foe.active.volatiles.Flying;
            if (!invulnerable and foe.active.types.includes(.Grass)) {
                return options.log.immune(.{ state.active(player.foe()), .None });
            }
            try checkHit(state, teams, player, context, options);
            if (context.miss) {
                try options.log.lastmiss(.{});
                return options.log.miss(.{state.active(player)});
            }
            if (foe.active.volatiles.LeechSeed) return;
        } else {
            try checkHit(state, teams, player, context, options);
            const miss =
                context.miss or foe.active.types.includes(.Grass) or foe.active.volatiles.LeechSeed;
            if (miss) {
                try options.log.lastmiss(.{});
                return options.log.miss(.{state.active(player)});
            }
        }

        foe.active.volatiles.LeechSeed = true;

        try options.log.start(.{ state.active(player.foe()), .LeechSeed });
    }

    pub fn lockOn(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var foe = state.foe(player);
        const foe_ident = state.active(player.foe());

        if (foe.active.volatiles.Substitute) {
            return options.log.activate(.{ foe_ident, .SubstituteBlock, context.move });
        } else if (context.miss) {
            return options.log.fail(.{ foe_ident, .None });
        }

        foe.active.volatiles.LockOn = true;
        try options.log.activate(.{ state.active(player), .LockOn });
    }

    const MAGNITUDE_POWER = [_]u8{ 10, 30, 50, 70, 90, 110, 150 };

    pub fn magnitude(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        const num = try Rolls.magnitude(state, player, options);
        try options.log.activate(.{ state.active(player), .Magnitude, num });
        context.bp = MAGNITUDE_POWER[num - 4];
    }

    pub fn meanLook(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        var foe = state.foe(player);

        if (foe.active.volatiles.Flying or foe.active.volatiles.Underground) {
            if (!showdown) return options.log.fail(.{ state.active(player.foe()), .None });
            try options.log.lastmiss(.{});
            return options.log.miss(.{state.active(player)});
        } else if (foe.active.volatiles.Trapped) {
            return options.log.fail(.{ state.active(player.foe()), .None });
        }

        foe.active.volatiles.Trapped = true;
    }

    pub fn metronome(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) anyerror!void {
        var side = state.side(player);

        side.last_used_move = .None;
        side.active.volatiles.dirty = false;

        // if (wPlayerCharging) ???
        // wPlayerCharging = 1

        // FIXME
        context.move = try Rolls.metronome(state, player, options);
        context.from = .Metronome;
        return generated.runMove(state, teams, player, context, options);
    }

    pub fn mimic(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);

        if (context.miss) {
            if (!showdown) return options.log.fail(.{ state.active(player.foe()), .None });
            try options.log.lastmiss(.{});
            return options.log.miss(.{state.active(player)});
        }

        const move = state.foe(player).lastMove(false);
        if (move == .None or move == .Struggle) {
            return options.log.fail(.{ state.active(player.foe()), .None });
        }

        var slot: u4 = 0;
        for (side.active.moves, 0..) |m, i| {
            if (m.id == move) return options.log.fail(.{ state.active(player.foe()), .None });
            if (m.id == .Mimic) slot = @intCast(i + 1);
        }
        assert(slot != 0 and slot == context.mslot);

        side.active.move(slot).id = move;
        side.active.move(slot).pp = 5;
        try options.log.start(.{ state.active(player), .Mimic, move });
    }

    pub fn mirrorMove(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) anyerror!void {
        var side = state.side(player);
        const foe = state.foe(player);

        side.last_used_move = .None;
        side.active.volatiles.dirty = false;

        const last = foe.lastMove(false);

        if (last == .None) return options.log.fail(.{ state.active(player), .None });
        const knows = knows: for (side.active.moves) |m| {
            if (last == m.id) break :knows true;
        } else false;
        if (knows) return options.log.fail(.{ state.active(player), .None });

        // if (wPlayerCharging) ???
        // wPlayerCharging = 1

        // FIXME
        context.move = last;
        context.from = .MirrorMove;
        return generated.runMove(state, teams, player, context, options);
    }

    pub fn mist(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);

        if (side.active.volatiles.Mist) return options.log.fail(.{ state.active(player), .None });
        side.active.volatiles.Mist = true;

        try options.log.start(.{ state.active(player), .Mist });
    }

    pub fn weatherHeal(
        state: anytype,
        teams: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        const side = state.side(player);
        var stored = side.stored();
        const set = teams.get(player).stored(side);
        const ident = state.active(player);

        if (stored.hp == set.stats.hp) return options.log.fail(.{ ident, .None });

        stored.hp = switch (state.field.weather) {
            .Sun => set.stats.hp,
            .None => @min(set.stats.hp, stored.hp + (set.stats.hp / 2)),
            else => @min(set.stats.hp, stored.hp + (set.stats.hp / 4)),
        };

        try options.log.heal(.{ ident, stored, set, .None });
    }

    pub fn multiHit(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        _ = .{ state, teams, player, context, options }; // TODO
    }

    pub fn nightmare(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var foe = state.foe(player);
        var foe_volatiles = &foe.active.volatiles;
        const foe_ident = state.active(player.foe());

        if (foe_volatiles.Flying or foe_volatiles.Underground) {
            if (!showdown) return options.log.fail(.{ state.active(player.foe()), .None });
            try options.log.lastmiss(.{});
            return options.log.miss(.{state.active(player)});
        } else if (foe_volatiles.Substitute) {
            return options.log.activate(.{ foe_ident, .SubstituteBlock, context.move });
        } else if (!Status.is(foe.stored().status, .SLP) or foe_volatiles.Nightmare) {
            return options.log.fail(.{ foe_ident, .None });
        }

        foe_volatiles.Nightmare = true;
        try options.log.start(.{ state.active(player.foe()), .Nightmare });
    }

    pub const ohko = struct {
        // OHKO calls adjustDamage but only actually cares about immunity
        pub fn immune(
            state: anytype,
            _: *const Teams,
            player: Player,
            context: *Context,
            _: anytype,
        ) !void {
            const move = Move.get(context.move);

            assert(move.type == .Normal or move.type == .Ground);
            const foe = state.foe(player);
            const zero = if (move.type == .Normal)
                foe.active.types.includes(.Ghost) and !foe.active.volatiles.Foresight
            else
                foe.active.types.includes(.Flying);
            context.effectiveness = if (zero) 0 else Effectiveness.neutral;
        }

        pub fn damage(
            state: anytype,
            teams: *const Teams,
            player: Player,
            context: *Context,
            options: anytype,
        ) !void {
            const side = state.side(player);
            const foe = state.foe(player);
            const set = teams.get(player).stored(side);
            const foe_set = teams.get(player.foe()).stored(foe);

            const foe_ident = state.active(player.foe());

            context.damage = 0;
            if (context.immune()) {
                context.miss = true;
                return options.log.immune(.{ foe_ident, .None });
            }
            if (set.level < foe_set.level) {
                context.miss = true;
                return options.log.immune(.{ foe_ident, .OHKO });
            }
            const delta = set.level - foe_set.level;

            context.accuracy = 2 * delta +| Gen12.percent(30);
            try checkHit(state, teams, player, context, options);
            if (!context.miss) context.damage = 65535;
            context.ohko = true;
        }
    };

    pub fn painSplit(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);
        var foe = state.foe(player);
        const set = teams.get(player).stored(side);
        const foe_set = teams.get(player.foe()).stored(foe);

        const ident = state.active(player);
        const foe_ident = state.active(player.foe());

        if (context.miss) return options.log.fail(.{ foe_ident, .None });
        if (foe.active.volatiles.Substitute) {
            return options.log.activate(.{ foe_ident, .SubstituteBlock, context.move });
        }

        const avg = @max((foe.stored().hp + side.stored().hp) / 2, 1);
        foe.stored().hp = @min(foe_set.stats.hp, avg);
        side.stored().hp = @min(set.stats.hp, avg);

        try options.log.sethp(.{ foe_ident, foe.stored(), foe_set, .Silent });
        try options.log.sethp(.{ ident, side.stored(), set, .None });
    }

    pub fn paralyze(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var foe = state.foe(player);
        const foe_ident = state.active(player.foe());

        if (Status.is(foe.stored().status, .PAR)) {
            return options.log.fail(.{ foe_ident, .Paralysis });
        }
        if (context.immune()) return options.log.immune(.{ foe_ident, .None });
        if (Status.any(foe.stored().status)) return options.log.fail(.{ foe_ident, .None });
        if (context.miss) {
            try options.log.lastmiss(.{});
            return options.log.miss(.{state.active(player)});
        } else if (foe.active.volatiles.Substitute) {
            return options.log.activate(.{ foe_ident, .SubstituteBlock, context.move });
        }

        foe.stored().status = Status.init(.PAR);
        foe.active.stats.spe = @max(foe.active.stats.spe / 4, 1);

        try options.log.status(.{ foe_ident, foe.stored().status, .None });
    }

    pub fn paralyzeChance(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var foe = state.foe(player);
        var foe_stored = foe.stored();

        if (foe.active.volatiles.Substitute) return;
        if (Status.any(foe_stored.status)) return;
        if (context.immune()) return;
        if (!context.proc) return;
        if (foe.conditions.Safeguard) return;

        foe_stored.status = Status.init(.PAR);
        foe.active.stats.spe = @max(foe.active.stats.spe / 4, 1);

        try options.log.status(.{ state.active(player.foe()), foe_stored.status, .None });

        // TODO: check for status berry
    }

    pub fn payDay(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        if (!showdown or !state.foe(player).active.volatiles.Substitute) {
            try options.log.fieldactivate(.{}); // FIXME .PayDay
        }
    }

    pub fn perishSong(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);
        var foe = state.foe(player);

        if (side.active.volatiles.PerishSong and foe.active.volatiles.PerishSong) {
            return options.log.fail(.{ state.active(player.foe()), .None });
        }
        if (!side.active.volatiles.PerishSong) {
            side.active.volatiles.PerishSong = true;
            side.active.volatiles.perish_song = 4;
            try options.log.start(.{ state.active(player), .PerishSong3Silent });
        }
        if (!foe.active.volatiles.PerishSong) {
            foe.active.volatiles.PerishSong = true;
            foe.active.volatiles.perish_song = 4;
            try options.log.start(.{ state.active(player.foe()), .PerishSong3Silent });
        }

        try options.log.fieldactivate(.{}); // FIXME .PerishSong
    }

    pub fn poison(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var foe = state.foe(player);
        var foe_stored = foe.stored();
        const foe_ident = state.active(player.foe());

        const toxic = context.move == .Toxic;
        if (context.immune() or foe.active.types.includes(.Poison)) {
            return options.log.immune(.{ foe_ident, .None });
        } else if (Status.any(foe_stored.status)) {
            // Pokémon Showdown considers Toxic to be a status even in Generation II and so
            // will not include a fail reason for Toxic vs. Poison or vice-versa...
            return options.log.fail(.{ foe_ident, if (Status.is(foe_stored.status, .PSN))
                if (!showdown)
                    Fail.Poison
                else if (toxic == (foe_stored.status == Status.TOX))
                    if (toxic) Fail.Toxic else Fail.Poison
                else
                    Fail.None
            else
                Fail.None });
        } else if (foe.active.volatiles.Substitute) {
            return options.log.activate(.{ foe_ident, .SubstituteBlock, context.move });
        } else if (context.miss) {
            try options.log.lastmiss(.{});
            return options.log.miss(.{state.active(player)});
        }

        foe_stored.status = Status.init(.PSN);
        if (toxic) {
            if (showdown) foe_stored.status = Status.TOX;
            foe.active.volatiles.Toxic = true;
            foe.active.volatiles.toxic = 0;
        }

        try options.log.status(.{ foe_ident, foe_stored.status, .None });

        // TODO: check for status berry
    }

    pub fn poisonChance(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var foe = state.foe(player);
        var foe_stored = foe.stored();

        if (foe.active.volatiles.Substitute) return;
        if (Status.any(foe_stored.status)) return if (showdown) state.rng.advance(1);
        if (context.immune() or foe.active.types.includes(.Poison)) return;
        if (!context.proc) return;
        if (foe.conditions.Safeguard) return;

        foe_stored.status = Status.init(.PSN);

        try options.log.status(.{ state.active(player.foe()), foe_stored.status, .None });

        // TODO: check for status berry
    }

    pub fn present(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        _ = .{ state, teams, player, context, options }; // TODO
    }

    pub fn protect(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);
        var volatiles = &side.active.volatiles;

        const failed = !context.first or volatiles.Substitute or
            !try Rolls.protect(state, player, volatiles.protect, options);
        if (failed) {
            volatiles.protect = 0;
            return options.log.fail(.{ state.active(player), .None });
        }

        volatiles.protect = @min(8, volatiles.protect + 1);
        if (context.move == .Endure) {
            volatiles.Endure = true;
        } else {
            volatiles.Protect = true;
        }
        try options.log.singleturn(.{ state.active(player), context.move });
    }

    pub fn psychUp(
        state: anytype,
        teams: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);
        const foe = state.foe(player);

        // Pokémon Showdown should fail when the enemy has no boosts/unboosts but doesn't
        if (!showdown and @backingInt(foe.active.boosts) == 0) {
            return options.log.fail(.{ state.active(player), .None });
        }

        side.active.boosts = foe.active.boosts;
        recomputeStats(teams, side, teams.get(player));
        statusModify(side.stored().status, &side.active.stats);
        try options.log.copyboost(.{ state.active(player), state.active(player.foe()) });
    }

    pub fn pursuit(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        _: anytype,
    ) !void {
        // TODO: remove switching variable and just look at Choice saved in Battle struct?
        if (state.foe(player).active.volatiles.switching) context.damage *|= 2;
    }

    pub const rage = struct {
        pub fn start(
            state: anytype,
            _: *const Teams,
            player: Player,
            _: *Context,
            options: anytype,
        ) !void {
            state.side(player).active.volatiles.Rage = true;
            try options.log.singlemove(.{ state.active(player), Move.Rage });
        }

        pub fn damage(
            state: anytype,
            _: *const Teams,
            player: Player,
            context: *Context,
            _: anytype,
        ) !void {
            const side = state.side(player);
            context.damage *|= (side.active.volatiles.rage +| 1);
        }
    };

    pub fn rainDance(
        state: anytype,
        _: *const Teams,
        _: Player,
        _: *Context,
        options: anytype,
    ) !void {
        return weather(state, .Rain, options);
    }

    pub fn rapidSpin(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);

        if (side.active.volatiles.LeechSeed) {
            try options.log.end(.{ state.active(player), .LeechSeedFrom });
            side.active.volatiles.LeechSeed = false;
        }

        if (side.conditions.Spikes) {
            try options.log.sideend(.{ player, protocol.Side.Spikes, state.active(player) });
            side.conditions.Spikes = false;
        }

        if (side.active.volatiles.bind.duration > 0) {
            const reason = @backingInt(End.Bind) + side.active.volatiles.bind.reason - 1;
            try options.log.end(.{ state.active(player), @as(End, @fromBackingInt(reason)) });
            side.active.volatiles.bind = .{};
        }
    }

    pub fn recoil(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);
        var stored = side.stored();
        const set = teams.get(player).stored(side);
        const ident = state.active(player);

        assert(context.damage > 0);

        const damage: i16 = @intCast(@max(context.damage / 4, 1));
        stored.hp = @intCast(@max(@as(i16, @intCast(stored.hp)) - damage, 0));

        try options.log.damage(.{ ident, stored, set, .Recoil });
    }

    pub fn reversal(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        const side = state.side(player);
        const stored = side.stored();
        const set = teams.get(player).stored(side);

        // Pokémon Showdown Gen II implementation incorrectly inherits Gen IV's table instead
        context.bp = if (showdown) power: {
            const x = @max(1, stored.hp * 64 / set.stats.hp);
            if (x < 2) break :power 200;
            if (x < 6) break :power 150;
            if (x < 13) break :power 100;
            if (x < 22) break :power 80;
            if (x < 43) break :power 40;
            break :power 20;
        } else power: {
            const x = stored.hp * 48 / set.stats.hp;
            if (x < 2) break :power 200;
            if (x < 5) break :power 150;
            if (x < 10) break :power 100;
            if (x < 17) break :power 80;
            if (x < 33) break :power 40;
            break :power 20;
        };

        try calcDamage(state, teams, player, context, options);
    }

    pub const rollout = struct {
        pub fn check(
            state: anytype,
            _: *const Teams,
            player: Player,
            _: *Context,
            _: anytype,
        ) !void {
            var side = state.side(player);

            if (!side.active.volatiles.Rollout) {
                side.active.volatiles.attacks = 0;
            } else {
                // TODO SkipToBattleCommand(doturn_command)
            }
        }

        pub fn power(
            state: anytype,
            _: *const Teams,
            player: Player,
            context: *Context,
            _: anytype,
        ) !void {
            var side = state.side(player);

            if (Status.is(side.stored().status, .SLP)) return;

            if (side.active.volatiles.attacks > 0) {
                // TODO set wSomeoneIsRampaging
            }

            if (context.miss) {
                side.active.volatiles.Rollout = false;
                return;
            }

            assert(side.active.volatiles.attacks < 5);
            side.active.volatiles.attacks += 1;
            side.active.volatiles.Rollout = side.active.volatiles.attacks != 5;

            const shift: u5 = @intCast(side.active.volatiles.attacks - 1 +
                @intFromBool(side.active.volatiles.DefenseCurl));
            context.damage = @intCast(@min(65535, @as(u32, context.damage) << shift));
        }
    };

    pub fn sandstorm(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        if (state.field.weather != .Sandstorm) return weather(state, .Sandstorm, options);
        return options.log.fail(.{ state.active(player), .None });
    }

    pub fn safeguard(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        return screens(state, player, "Safeguard", "safeguard", options);
    }

    pub fn reflect(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        return screens(state, player, "Reflect", "reflect", options);
    }

    pub fn lightScreen(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        return screens(state, player, "LightScreen", "light_screen", options);
    }

    fn screens(
        state: anytype,
        player: Player,
        comptime key: []const u8,
        comptime value: []const u8,
        options: anytype,
    ) !void {
        var side = state.side(player);

        if (@field(side.conditions, key)) {
            return options.log.fail(.{ state.active(player), .None });
        }

        @field(side.conditions, key) = true;
        @field(side.conditions, value) = 5;
        try options.log.sidestart(.{ player, @field(protocol.Side, key) });
    }

    pub fn sketch(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);

        side.last_used_move = .None;
        side.active.volatiles.dirty = false;

        if (showdown) {
            // yes, actually "Splash". '|nothing' gets blindly mapped to  '|-activate||move:Splash'
            try options.log.activate(.{ state.active(player), .Splash });
        } else {
            try options.log.fail(.{ state.active(player), .None });
        }
    }

    pub fn sleep(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var foe = state.foe(player);
        var foe_stored = foe.stored();
        const foe_ident = state.active(player.foe());

        if (Status.is(foe_stored.status, .SLP)) {
            return options.log.fail(.{ foe_ident, .Sleep });
        }
        if (context.miss) {
            try options.log.lastmiss(.{});
            return options.log.miss(.{state.active(player)});
        }
        if (Status.any(foe_stored.status)) {
            return options.log.fail(.{ foe_ident, .None });
        }

        if (foe.active.volatiles.Substitute) {
            return options.log.activate(.{ foe_ident, .SubstituteBlock, context.move });
        }

        // Sleep Clause Mod
        if (pkmn.options.mod) {
            for (foe.pokemon) |p| {
                if (Status.is(p.status, .SLP) and !Status.is(p.status, .EXT)) return;
            }
        }

        foe_stored.status = Status.slp(Rolls.sleepDuration(state, player, options));
        try options.log.status(.{ foe_ident, foe_stored.status, .From, context.move });
    }

    pub fn sleepTalk(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        const side = state.side(player);

        if (!Status.is(side.stored().status, .SLP)) {
            return if (!showdown) try options.log.fail(.{ state.active(player), .None });
        }

        var n: u3 = 0;
        for (side.active.moves, 0..) |m, i| {
            if (m.id != .None and context.mslot - 1 != i and Move.get(m.id).extra.sleep_talk) {
                n += 1;
            }
        }
        if (n == 0) return options.log.fail(.{ state.active(player), .None });

        _ = try Rolls.sleepTalk(state, player, n, context.mslot, options); // TODO
    }

    pub fn snore(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !bool {
        if (Status.is(state.side(player).stored().status, .SLP)) return true;
        context.damage = 0;
        context.miss = true; // TODO is this necessary?
        if (!showdown) try options.log.fail(.{ state.active(player), .None });
        return false;
    }

    pub fn spikes(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        var foe = state.foe(player);
        if (foe.conditions.Spikes) return options.log.fail(.{ state.active(player), .None });

        foe.conditions.Spikes = true;
        try options.log.sidestart(.{ player.foe(), protocol.Side.Spikes });
    }

    pub fn spite(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var foe = state.foe(player);

        const last = foe.lastMove(false);
        if (context.miss or last == .None or last == .Struggle) {
            return options.log.fail(.{ state.active(player.foe()), .None });
        }

        var slot: u4 = 0;
        for (foe.active.moves, 0..) |m, i| {
            if (m.id == last) slot = @intCast(i + 1);
        }
        // If the move was called via Metronome it might not exist
        if (slot == 0 or foe.active.move(slot).pp == 0) {
            return options.log.fail(.{ state.active(player.foe()), .None });
        }

        // Pokémon Showdown always deducts 4 instead of randomizing
        const pp = @min(
            foe.active.move(slot).pp,
            if (showdown) 4 else try Rolls.spite(state, player, options),
        );
        foe.active.move(slot).pp -= pp;
        if (!foe.active.volatiles.Transform) {
            const stored_pp = &foe.stored().pp[slot - 1];
            assert(stored_pp.* > 0);

            stored_pp.* -= pp;
            assert(foe.active.move(slot).pp == stored_pp.*);
        }

        try options.log.activate(.{ state.active(player.foe()), .Spite, last, pp });
    }

    pub fn splash(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        try options.log.activate(.{ state.active(player), .Splash });
    }

    pub fn substitute(
        state: anytype,
        teams: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);
        const set = teams.get(player).stored(side);
        if (side.active.volatiles.Substitute) {
            return options.log.fail(.{ state.active(player), .Substitute });
        }

        assert(set.stats.hp <= 1023);
        const hp: u8 = @intCast(set.stats.hp / 4);

        if (hp == 0 or side.stored().hp <= hp) {
            return options.log.fail(.{ state.active(player), .Weak });
        }

        side.stored().hp -= hp;
        side.active.volatiles.substitute = hp;
        side.active.volatiles.Substitute = true;
        side.active.volatiles.bind = .{};
        try options.log.start(.{ state.active(player), .Substitute });
        try options.log.damage(.{ state.active(player), side.stored(), set, .None });
    }

    pub fn sunnyDay(
        state: anytype,
        _: *const Teams,
        _: Player,
        _: *Context,
        options: anytype,
    ) !void {
        return weather(state, .Sun, options);
    }

    fn weather(state: anytype, w: Weather, options: anytype) !void {
        state.field.weather = w;
        state.field.weather_duration = 5;
        try options.log.weather(.{ w, protocol.Weather.None });
    }

    pub fn teleport(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        if (showdown) return;

        try options.log.fail(.{ state.active(player), .None });
        try options.log.laststill(.{});
    }

    pub fn thief(
        state: anytype,
        _: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        const side = state.side(player);
        const foe = state.foe(player);

        if (side.stored().item != .None or foe.stored().item == .None) return;
        // Pokémon Showdown incorrectly allows you steal Mail
        if (!showdown and foe.stored().item.isMail()) return;
        if (!context.proc) return;

        side.stored().item = foe.stored().item;
        foe.stored().item = .None;

        try options.log.item(.{
            state.active(player),
            side.stored().item,
            state.active(player.foe()),
        });
    }

    pub fn thrashing(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);
        if (Status.is(side.stored().status, .SLP)) return;

        assert(!side.active.volatiles.Thrashing);
        side.active.volatiles.Thrashing = true;
        side.active.volatiles.attacks = Rolls.attackingDuration(state, player, options);
        // TODO wSomeoneIsRampaging = true;
    }

    pub fn transform(
        state: anytype,
        _: *const Teams,
        player: Player,
        _: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);
        const foe = state.foe(player);
        const foe_ident = state.active(player.foe());

        side.last_used_move = .None;
        side.active.volatiles.dirty = false;

        if (foe.active.volatiles.Transform) {
            return options.log.fail(.{ state.active(player), .None });
        } else if (foe.active.volatiles.Flying or foe.active.volatiles.Underground) {
            if (!showdown) return options.log.fail(.{ state.active(player), .None });
            try options.log.lastmiss(.{});
            return options.log.miss(.{state.active(player)});
        }

        side.active.volatiles.Transform = true;
        side.active.volatiles.transform = foe_ident.int();
        side.active.volatiles.disable = .{};

        // HP is not copied by Transform
        side.active.stats.atk = foe.active.stats.atk;
        side.active.stats.def = foe.active.stats.def;
        side.active.stats.spe = foe.active.stats.spe;
        side.active.stats.spa = foe.active.stats.spa;
        side.active.stats.spd = foe.active.stats.spd;

        side.active.species = foe.active.species;
        side.active.types = foe.active.types;
        side.active.boosts = foe.active.boosts;
        for (foe.active.moves, 0..) |m, i| {
            side.active.moves[i].id = m.id;
            side.active.moves[i].pp = if (m.id != .None) if (m.id == .Sketch) 1 else 5 else 0;
        }

        try options.log.transform(.{ state.active(player), foe_ident });
    }

    pub fn triAttack(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        // FIXME only commit effectchance and triattack rolls if actually does something...
        try effectChance(state, teams, player, context, options);
        if (context.proc) {
            try switch (try Rolls.triAttack(state, player, options)) {
                .PAR => paralyzeChance(state, teams, player, context, options),
                .FRZ => freezeChance(state, teams, player, context, options),
                .BRN => burnChance(state, teams, player, context, options),
            };
        } else if (!showdown) state.rng.advance(1);
    }

    pub fn tripleKick(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        _ = .{ state, teams, player, context, options }; // TODO
    }

    const STAT_UP_REASONS =
        [_]Boost{ .Attack, .Defense, .Speed, .SpecialAttack, .SpecialDefense };

    pub fn allStatUpChance(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var side = state.side(player);
        const team = teams.get(player);

        const stats = &side.active.stats;
        const boosts = &side.active.boosts;

        if (!context.proc) return;
        const boost_stats = [_]Boosts.Boost{ .atk, .def, .spe, .spa, .spd };
        inline for (boost_stats, STAT_UP_REASONS) |s, r| {
            const val = boosts.get(s);
            assert(val >= -6 and val <= 6);
            if (val < 6 and statField(stats, s).* < MAX_STAT_VALUE) {
                modifyStat(teams, side, team, .up, s, 1);
                try options.log.boost(.{ state.active(player), r, 1 });
            }
        }
    }

    const StatMod = struct {
        stat: Boosts.Boost,
        n: u2 = 1,
        reason: Boost,
    };

    pub fn boost(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        const side = state.side(player);
        const ident = state.active(player);
        const move = Move.get(context.move);
        const secondary = move.effect == .AttackUpChance or move.effect == .DefenseUpChance;
        if (context.miss or (secondary and !context.proc)) {
            if (!secondary) try options.log.fail(.{ ident, .None });
            return;
        }

        const mod: StatMod = switch (move.effect) {
            .AttackUp1, .AttackUpChance => .{ .stat = .atk, .reason = .Attack },
            .AttackUp2, .Swagger => .{ .stat = .atk, .n = 2, .reason = .Attack },
            .Rage => .{ .stat = .atk, .reason = if (showdown) .Rage else .Attack },
            .DefenseUp1, .DefenseUpChance, .DefenseCurl, .SkullBash => .{
                .stat = .def,
                .reason = .Defense,
            },
            .DefenseUp2 => .{ .stat = .def, .n = 2, .reason = .Defense },
            .SpeedUp2 => .{ .stat = .spe, .n = 2, .reason = .Speed },
            .SpAtkUp1 => .{ .stat = .spa, .reason = .SpecialAttack },
            .SpDefUp2 => .{ .stat = .spd, .n = 2, .reason = .SpecialDefense },
            .EvasionUp1 => .{ .stat = .evasion, .reason = .Evasion },
            else => unreachable,
        };
        const val = side.active.boosts.get(mod.stat);
        assert(val >= -6 and val <= 6);
        const capped = mod.stat != .evasion and
            statField(&side.active.stats, mod.stat).* == MAX_STAT_VALUE;
        if (val == 6 or capped) {
            if (!secondary) try options.log.fail(.{ ident, .None });
            return;
        }

        modifyStat(teams, side, teams.get(player), .up, mod.stat, mod.n);
        try options.log.boost(.{ ident, mod.reason, mod.n });
        if (context.move == .Minimize) side.active.volatiles.minimized = true;
    }

    pub fn unboost(
        state: anytype,
        teams: *const Teams,
        player: Player,
        context: *Context,
        options: anytype,
    ) !void {
        var log = options.log;
        const foe = state.foe(player);
        const foe_ident = state.active(player.foe());

        const move = Move.get(context.move);
        const mod: StatMod = switch (move.effect) {
            .AttackDown1, .AttackDownChance => .{ .stat = .atk, .reason = .Attack },
            .AttackDown2 => .{ .stat = .atk, .n = 2, .reason = .Attack },
            .DefenseDown1, .DefenseDownChance => .{ .stat = .def, .reason = .Defense },
            .DefenseDown2 => .{ .stat = .def, .n = 2, .reason = .Defense },
            .SpeedDown1, .SpeedDownChance => .{ .stat = .spe, .reason = .Speed },
            .SpeedDown2 => .{ .stat = .spe, .n = 2, .reason = .Speed },
            .SpDefDownChance => .{ .stat = .spd, .reason = .SpecialDefense },
            .AccuracyDown1, .AccuracyDownChance => .{ .stat = .accuracy, .reason = .Accuracy },
            .EvasionDown1 => .{ .stat = .evasion, .reason = .Evasion },
            else => unreachable,
        };
        const secondary = switch (move.effect) {
            .AttackDownChance,
            .DefenseDownChance,
            .SpeedDownChance,
            .SpDefDownChance,
            .AccuracyDownChance,
            => true,
            else => false,
        };
        if (foe.active.volatiles.Mist) {
            if (!secondary) {
                try log.activate(.{ foe_ident, .Mist });
                try log.fail(.{ foe_ident, .None });
            }
            return;
        }
        const fail = foe.active.volatiles.Substitute or context.miss or !context.proc;
        const val = foe.active.boosts.get(mod.stat);
        assert(val >= -6 and val <= 6);
        if (fail or val == -6) {
            if (!secondary) try log.fail(.{ foe_ident, .None });
            return;
        }
        if (foe.active.volatiles.Flying or foe.active.volatiles.Underground) {
            try log.lastmiss(.{});
            return log.miss(.{state.active(player)});
        }
        if (mod.stat != .accuracy and mod.stat != .evasion and
            statField(&foe.active.stats, mod.stat).* == 1)
        {
            if (!secondary) try log.fail(.{ foe_ident, .None });
            return;
        }

        modifyStat(teams, foe, teams.get(player.foe()), .down, mod.stat, mod.n);
        try log.boost(.{ foe_ident, mod.reason, -@as(i8, mod.n) });
    }
};

fn unmodifiedStats(teams: *const Teams, side: *const Side, team: *const Team) *const Stats(u16) {
    if (!side.active.volatiles.Transform) return &team.stored(side).stats;
    const id = ID.from(side.active.volatiles.transform);
    return &teams.get(id.player).sets[id.id - 1].stats;
}

fn recomputeStats(teams: *const Teams, side: *Side, team: *const Team) void {
    const stats = unmodifiedStats(teams, side, team);
    inline for (STATS) |s| {
        const mod = STAT_BOOSTS[@as(u4, @intCast(@as(i8, @field(side.active.boosts, s)) + 6))];
        const stat: u32 = @field(stats, s);
        const val = (stat * mod) >> 16;
        @field(side.active.stats, s) = @intCast(@max(1, @min(MAX_STAT_VALUE, val)));
    }
}

fn statusModify(status: u8, stats: *Stats(u16)) void {
    if (Status.is(status, .PAR)) {
        stats.spe = @max(stats.spe / 4, 1);
    } else if (Status.is(status, .BRN)) {
        stats.atk = @max(stats.atk / 2, 1);
    }
}

fn modifyStat(
    teams: *const Teams,
    side: *Side,
    team: *const Team,
    comptime dir: enum { up, down },
    stat: Boosts.Boost,
    n: u2,
) void {
    const up = dir == .up;
    const cur: i8 = side.active.boosts.get(stat);
    const val: i4 = @intCast(if (up) @min(6, cur + n) else @max(-6, cur - n));
    side.active.boosts.set(stat, val);
    if (stat == .accuracy or stat == .evasion) return;

    const mod = STAT_BOOSTS[@as(u4, @intCast(@as(i8, val) + 6))];
    const base: u32 = statField(unmodifiedStats(teams, side, team), stat).*;
    const scaled = (base * mod) >> 16;
    const ptr = statField(&side.active.stats, stat);
    ptr.* = @intCast(@max(1, @min(MAX_STAT_VALUE, scaled)));
    if (stat == .atk and Status.is(side.stored().status, .BRN)) {
        ptr.* = @max(ptr.* / 2, 1);
    } else if (stat == .spe and Status.is(side.stored().status, .PAR)) {
        ptr.* = @max(ptr.* / 4, 1);
    }
}

fn statField(stats: anytype, stat: Boosts.Boost) PointerType(@TypeOf(stats), u16) {
    assert(util.isPointerTo(stats, Stats(u16)));
    return switch (stat) {
        .atk => &stats.atk,
        .def => &stats.def,
        .spe => &stats.spe,
        .spa => &stats.spa,
        .spd => &stats.spd,
        .accuracy, .evasion => unreachable,
    };
}

fn isForced(active: anytype) bool {
    return active.volatiles.Recharging or active.volatiles.Rage or
        active.volatiles.Thrashing or active.volatiles.Charging or
        active.volatiles.Rollout;
}

fn convertible(active: ActivePokemon, m: Move) bool {
    if (m == .None) return false;
    const t = Move.get(m).type;
    return t != .@"???" and !active.types.includes(t);
}

pub const Rolls = struct {
    fn speedTie(state: anytype, options: anytype) !bool {
        const p1 = if (options.calc.overridden(.P1, 0, .speed_tie)) |player|
            player == .P1
        else if (showdown)
            state.rng.range(u8, 0, 2) == 0
        else
            // P1 is the link host (USING_INTERNAL_CLOCK), which inverts the < 128 speed-tie roll
            state.rng.next() >= Gen12.percent(50) + 1;

        try options.chance.speedTie(p1);
        return p1;
    }

    fn quickClaw(state: anytype, player: Player, options: anytype) !bool {
        const qkc = if (options.calc.overridden(player, 0, .quick_claw)) |val|
            val == .true
        else if (showdown)
            state.rng.chance(u8, 60, 256)
        else
            state.rng.next() < 60;

        try options.chance.quickClaw(player, qkc);
        return qkc;
    }

    fn hit(state: anytype, player: Player, accuracy: u8, options: anytype) !bool {
        const ok = if (options.calc.overridden(player, 0, .hit)) |val|
            val == .true
        else if (showdown)
            state.rng.chance(u8, accuracy, 256)
        else
            state.rng.next() < accuracy;

        try options.chance.hit(player, ok, accuracy);
        return ok;
    }

    fn criticalHit(state: anytype, player: Player, i: u3, rate: u8, options: anytype) !bool {
        _ = .{ player, options };
        const crit = if (options.calc.overridden(player, i, .critical_hits)) |val|
            val == .true
        else if (showdown)
            state.rng.chance(u8, rate, 256)
        else
            state.rng.next() < rate;

        try options.chance.criticalHit(player, i, crit, rate);
        return crit;
    }

    fn damage(state: anytype, player: Player, i: u3, options: anytype) !u8 {
        _ = .{ player, options };
        const roll = if (options.calc.overridden(player, i, .damages)) |val|
            val
        else roll: {
            if (showdown) break :roll state.rng.range(u8, 217, 256);
            while (true) {
                const r = std.math.rotr(u8, state.rng.next(), 1);
                if (r >= 217) break :roll r;
            }
        };

        assert(roll >= 217 and roll <= 255);
        try options.chance.damage(player, i, roll);
        return roll;
    }

    fn confused(state: anytype, player: Player, options: anytype) !bool {
        const cfz = if (options.calc.overridden(player, 0, .confused)) |val|
            val == .true
        else if (showdown)
            !state.rng.chance(u8, 128, 256)
        else
            state.rng.next() >= Gen12.percent(50) + 1;

        try options.chance.confused(player, cfz);
        return cfz;
    }

    fn attract(state: anytype, player: Player, options: anytype) !bool {
        const cant = if (options.calc.overridden(player, 0, .attract)) |val|
            val == .true
        else if (showdown)
            state.rng.chance(u8, 1, 2)
        else
            state.rng.next() >= Gen12.percent(50) + 1;

        try options.chance.attract(player, cant);
        return cant;
    }

    fn paralyzed(state: anytype, player: Player, options: anytype) !bool {
        const par = if (options.calc.overridden(player, 0, .paralyzed)) |val|
            val == .true
        else if (showdown)
            state.rng.chance(u8, 63, 256)
        else
            state.rng.next() < Gen12.percent(25);

        try options.chance.paralyzed(player, par);
        return par;
    }

    fn defrost(state: anytype, player: Player, options: anytype) !bool {
        const thaw = if (options.calc.overridden(player, 0, .defrost)) |val|
            val == .true
        else if (showdown)
            state.rng.chance(u8, 25, 256)
        else
            state.rng.next() < Gen12.percent(10);

        try options.chance.defrost(player, thaw);
        return thaw;
    }

    fn secondaryChance(state: anytype, player: Player, rate: u8, options: anytype) !bool {
        // GLITCH: 100% secondary chance will still fail 1/256 of the time
        const proc = if (options.calc.overridden(player, 0, .secondary_chance)) |val|
            val == .true
        else if (showdown)
            state.rng.chance(u8, rate, 256)
        else
            state.rng.next() < rate;

        try options.chance.secondaryChance(player, proc, rate);
        return proc;
    }

    fn item(state: anytype, player: Player, options: anytype) !bool {
        const proc = if (options.calc.overridden(player, 0, .item)) |val|
            val == .true
        else if (showdown)
            state.rng.chance(u8, 30, 256)
        else
            state.rng.next() < 30;

        try options.chance.item(player, proc);
        return proc;
    }

    fn triAttack(state: anytype, player: Player, options: anytype) !TriAttack {
        const status: TriAttack = if (options.calc.overridden(player, 0, .tri_attack)) |val|
            @fromBackingInt(@backingInt(val) - 1)
        else if (showdown)
            @fromBackingInt(state.rng.range(u2, 0, 3))
        else loop: {
            while (true) {
                const r = std.math.rotr(u8, state.rng.next(), 4) & 3;
                if (r != 0) break :loop @fromBackingInt(@intCast(r - 1));
            }
        };

        try options.chance.triAttack(player, status);
        return status;
    }

    fn present(state: anytype, player: Player, options: anytype) !u8 {
        const power = if (options.calc.overridden(player, 0, .present)) |val|
            @as(u8, val - 1) * 40
        else if (showdown) power: {
            const r = state.rng.range(u8, 0, 10);
            if (r < 2) break :power 0;
            if (r < 6) break :power 40;
            if (r < 9) break :power 80;
            break :power 120;
        } else power: {
            const r = state.rng.next();
            if (r <= Gen12.percent(40)) break :power 40;
            if (r <= Gen12.percent(70) + 1) break :power 80;
            if (r <= Gen12.percent(80)) break :power 120;
            break :power 0;
        };

        assert(power <= 120);
        try options.chance.present(player, power);
        return power;
    }

    fn magnitude(state: anytype, player: Player, options: anytype) !u8 {
        const num: u8 = if (options.calc.overridden(player, 0, .magnitude)) |val|
            @as(u8, val) + 3
        else if (showdown) num: {
            const r = state.rng.range(u8, 0, 100);
            if (r < 5) break :num 4;
            if (r < 15) break :num 5;
            if (r < 35) break :num 6;
            if (r < 65) break :num 7;
            if (r < 85) break :num 8;
            if (r < 95) break :num 9;
            break :num 10;
        } else num: {
            const r = state.rng.next();
            if (r <= Gen12.percent(5) + 1) break :num 4;
            if (r <= Gen12.percent(15) + 1) break :num 5;
            if (r <= Gen12.percent(35)) break :num 6;
            if (r <= Gen12.percent(65) + 1) break :num 7;
            if (r <= Gen12.percent(85) + 1) break :num 8;
            if (r <= Gen12.percent(95)) break :num 9;
            break :num 10;
        };

        assert(num >= 4 and num <= 10);
        try options.chance.magnitude(player, num);
        return num;
    }

    fn tripleKick(state: anytype, player: Player, options: anytype) !u2 {
        const hits: u2 = if (options.calc.overridden(player, 0, .triple_kick)) |val|
            val
        else if (showdown)
            state.rng.range(u2, 1, 4)
        else power: {
            while (true) {
                const r = state.rng.next() & 3;
                if (r != 0) break :power @intCast(r);
            }
        };

        assert(hits >= 1 and hits <= 3);
        try options.chance.tripleKick(player, hits);
        return hits;
    }

    fn spite(state: anytype, player: Player, options: anytype) !u3 {
        assert(!showdown);
        const pp: u3 = if (options.calc.overridden(player, 0, .spite)) |val|
            val
        else
            @intCast((state.rng.next() & 3) + 2);

        assert(pp >= 2 and pp <= 5);
        try options.chance.spite(player, pp);
        return pp;
    }

    fn conversion2(state: anytype, player: Player, mtype: Type, options: anytype) !Type {
        var i: u8 = 0;
        const neutral = @backingInt(Effectiveness.Neutral);
        assert(mtype != .@"???");
        const ty: Type = if (options.calc.overridden(player, 0, .conversion_2)) |val|
            @fromBackingInt(@backingInt(val) - 1)
        else if (showdown) ty: {
            // Conversion 2 can at most choose between 7 types (vs. a Grass-type attack)
            var types: [7]Type = undefined;
            for (Type.SHOWDOWN) |t| {
                if (@backingInt(mtype.effectiveness(t)) < neutral) {
                    types[i] = t;
                    i += 1;
                }
            }
            assert(i > 0 and i <= 7);
            break :ty types[state.rng.range(u8, 0, i)];
        } else ty: {
            while (true) {
                const r = state.rng.next() & 0b11111;
                if (r == 6) continue; // BIRD
                if (r > 9 and r < 20) continue; // UNUSED_TYPES
                if (r > 27) continue; // TYPES_END

                const t = Type.conversion2(r);
                if (@backingInt(mtype.effectiveness(t)) < neutral) {
                    break :ty t;
                }
            }
        };

        assert(ty != .@"???");
        try options.chance.conversion2(player, ty, mtype, i);
        return ty;
    }

    fn protect(state: anytype, player: Player, count: u8, options: anytype) !bool {
        assert(count <= 8);
        const num = if (count == 8) 0 else @as(u8, 255) >> @intCast(count);

        const ok = if (options.calc.overridden(player, 0, .protect)) |val|
            val == .true
        else if (showdown)
            state.rng.chance(u8, num, 255)
        else protected: {
            while (true) {
                const r = state.rng.next();
                if (r != 0) break :protected !(num <= r - 1);
            }
        };

        try options.chance.protect(player, num, ok);
        return ok;
    }

    fn conversion(state: anytype, player: Player, n: u4, options: anytype) !Type {
        assert(n > 0);

        const active = state.side(player).active;
        const moves = active.moves;

        // TODO: consider throwing error instead of rerolling?
        const overridden = if (options.calc.overridden(player, 0, .move_slot)) |val|
            if (convertible(active, moves[val - 1].id)) val else null
        else
            null;

        const slot: u4 = overridden orelse slot: {
            if (showdown) {
                var r = state.rng.range(u4, 0, n) + 1;
                var i: usize = 0;
                while (i < moves.len and r > 0) : (i += 1) {
                    if (convertible(active, moves[i].id)) {
                        r -= 1;
                        if (r == 0) break :slot @intCast(i + 1);
                    }
                }
                break :slot @intCast(i + 1);
            } else {
                while (true) {
                    const r: u4 = @intCast(state.rng.next() & 3);
                    if (convertible(active, moves[r].id)) break :slot @intCast(r + 1);
                }
            }
        };

        assert(n >= 1 and n <= 4);
        assert(slot >= 1 and slot <= 4);
        try options.chance.moveSlot(player, slot, n);
        return Move.get(active.move(slot).id).type;
    }

    fn sleepTalk(state: anytype, player: Player, n: u4, mslot: u4, options: anytype) !u4 {
        assert(n > 0);

        const active = state.side(player).active;
        const moves = active.moves;

        // TODO: consider throwing error instead of rerolling?
        const overridden = if (options.calc.overridden(player, 0, .move_slot)) |val|
            if (val != mslot and moves[val - 1].id != .None and
                Move.get(moves[val - 1].id).extra.sleep_talk) val else null
        else
            null;

        const slot: u4 = overridden orelse slot: {
            if (showdown) {
                var r = state.rng.range(u4, 0, n) + 1;
                var i: usize = 0;
                while (i < moves.len and r > 0) : (i += 1) {
                    if (i + 1 != mslot and moves[i].id != .None and
                        Move.get(moves[i].id).extra.sleep_talk)
                    {
                        r -= 1;
                        if (r == 0) break :slot @intCast(i + 1);
                    }
                }
                break :slot @intCast(i + 1);
            } else {
                while (true) {
                    const r: u4 = @intCast(state.rng.next() & 3);
                    if (r + 1 == mslot or moves[r].id == .None or
                        !Move.get(moves[r].id).extra.sleep_talk) continue;
                    break :slot @intCast(r + 1);
                }
            }
        };

        assert(n >= 1 and n <= 4);
        assert(slot >= 1 and slot <= 4);
        try options.chance.moveSlot(player, slot, n);
        return slot;
    }

    fn forceSwitch(
        state: anytype,
        player: Player,
        slots: []u4,
        n: u4,
        options: anytype,
    ) !u4 {
        const foe = state.foe(player);

        assert(slots.len <= 5);
        assert(n > 0 and n <= 6);

        // TODO: consider throwing error instead of rerolling?
        const overridden = if (options.calc.overridden(player, 0, .force_switch)) |val| val: {
            for (slots) |slot| if (slot == val) break :val if (foe.get(slot).hp > 0) val else null;
            break :val null;
        } else null;

        const slot: u4 = overridden orelse slot: {
            if (showdown) {
                break :slot slots[state.rng.range(u4, 0, @as(u4, @intCast(slots.len)))];
            } else {
                while (true) {
                    const r = state.rng.next() & 7;
                    if (r <= 1 or r > n) continue;
                    if (foe.get(r).hp > 0) break :slot @intCast(r);
                }
            }
        };

        assert(n >= 1 and n <= 6);
        assert(slot >= 1 and slot <= 6);
        try options.chance.forceSwitch(player, slot, @intCast(slots.len));
        return slot;
    }

    const DISTRIBUTION = [_]u3{ 2, 2, 2, 3, 3, 3, 4, 5 };

    fn multiHit(state: anytype, player: Player, options: anytype) !u3 {
        const n: u3 = if (options.calc.overridden(player, 0, .multi_hit)) |val|
            @intCast(val)
        else if (showdown)
            DISTRIBUTION[state.rng.range(u3, 0, DISTRIBUTION.len)]
        else n: {
            const r = (state.rng.next() & 3);
            break :n @intCast((if (r < 2) r else state.rng.next() & 3) + 2);
        };

        assert(n >= 2 and n <= 5);
        try options.chance.multiHit(player, n);
        return n;
    }

    fn psywave(state: anytype, player: Player, max: u8, options: anytype) !u8 {
        const power = if (options.calc.overridden(player, 0, .psywave)) |val|
            val
        else if (showdown)
            state.rng.range(u8, 1, max)
        else power: {
            while (true) {
                const r = state.rng.next();
                if (r != 0 and r < max) break :power r;
            }
        };

        assert(power != 0 and power < max);
        try options.chance.psywave(player, power, max);
        return power;
    }

    fn metronome(state: anytype, player: Player, options: anytype) !Move {
        const moves = state.side(player).active.moves;

        var n: u3 = 0;
        for (moves) |m| {
            if (m.id == .None) break;
            if (Move.get(m.id).extra.metronome) n += 1;
        }

        // TODO: consider throwing error instead of rerolling?
        const overridden = if (options.calc.overridden(player, 0, .metronome)) |val| val: {
            for (moves) |m| if (m.id == val) break :val null;
            break :val val;
        } else null;

        const move: Move = overridden orelse move: {
            if (showdown) {
                var known: [4]u8 = undefined;
                var k: usize = 0;
                for (moves) |m| {
                    if (m.id == .None) break;
                    if (!Move.get(m.id).extra.metronome) continue;
                    const id = @backingInt(m.id);
                    var i = k;
                    while (i > 0 and known[i - 1] > id) : (i -= 1) known[i] = known[i - 1];
                    known[i] = id;
                    k += 1;
                }
                var r = state.rng.range(u8, 0, @as(u8, @intCast(Move.METRONOME.len - n)));
                for (known[0..k]) |id| {
                    if (id > @backingInt(Move.METRONOME[r])) break;
                    r += 1;
                }
                break :move Move.METRONOME[r];
            } else {
                outer: while (true) {
                    const r = state.rng.next();
                    if (r == 0 or r > Move.size) continue;
                    const selected: Move = @fromBackingInt(r);
                    if (!Move.get(selected).extra.metronome) continue;
                    for (moves) |m| if (m.id == selected) continue :outer;
                    break :move selected;
                }
            }
        };

        assert(Move.get(move).extra.metronome);
        try options.chance.metronome(player, move, n);
        return move;
    }

    fn sleepDuration(state: anytype, player: Player, options: anytype) u3 {
        const duration: u3 = if (options.calc.overridden(player, 0, .duration)) |val|
            @intCast(val)
        else if (showdown)
            state.rng.range(u3, 1, 7)
        else duration: {
            while (true) {
                const r = state.rng.next() & 7;
                if (r != 0 and r != 7) break :duration @intCast(r);
            }
        };

        assert(duration >= 1 and duration <= 6);
        options.chance.duration(player, duration);
        return duration + 1;
    }

    fn confusionDuration(state: anytype, player: Player, self: bool, options: anytype) u3 {
        const duration: u3 = if (options.calc.overridden(player, 0, .duration)) |val|
            @intCast(val)
        else if (showdown)
            // Pokémon Showdown incorrectly uses the same duration for self-confusion
            state.rng.range(u3, 2, 6)
        else
            @intCast((state.rng.next() & if (self) 1 else 3) + 2);

        assert(duration >= 2 and duration <= if (!showdown and self) 3 else 5);
        options.chance.duration(player, duration);
        return duration;
    }

    fn disableDuration(state: anytype, player: Player, options: anytype) u4 {
        const duration: u3 = if (options.calc.overridden(player, 0, .duration)) |val|
            @intCast(val)
        else if (showdown)
            // Pokémon Showdown incorrectly inherits Generation III's Disable duration
            state.rng.range(u3, 2, 6)
        else duration: {
            while (true) {
                const r = state.rng.next() & 7;
                if (r != 0) break :duration @intCast(r);
            }
        };

        assert(duration >= (if (showdown) 2 else 1) and duration <= (if (showdown) 5 else 7));
        options.chance.duration(player, duration);
        return if (showdown) duration else @as(u4, duration) + 1;
    }

    fn attackingDuration(state: anytype, player: Player, options: anytype) u3 {
        const duration: u3 = if (options.calc.overridden(player, 0, .duration)) |val|
            @intCast(val)
        else if (showdown)
            state.rng.range(u3, 2, 4)
        else
            @intCast((state.rng.next() & 1) + 2); // BUG: thrash is + 1 not +2

        assert(duration >= 2 and duration <= 3);
        options.chance.duration(player, duration);
        return duration;
    }

    fn bindingDuration(state: anytype, player: Player, options: anytype) u3 {
        const duration: u3 = (if (options.calc.overridden(player, 0, .duration)) |val|
            @intCast(val)
        else if (showdown)
            // TODO: PS does range(3, 6) here which after subtracting 1 is actually 2-4 not 2-5!
            state.rng.range(u3, 2, 5)
        else
            @intCast((state.rng.next() & 3) + 2));

        assert(duration >= 2 and duration <= 5);
        options.chance.duration(player, duration);
        return duration + 1;
    }

    // TODO: consider sharing implementation with bindingDuration
    fn encoreDuration(state: anytype, player: Player, options: anytype) u3 {
        const duration: u3 = (if (options.calc.overridden(player, 0, .duration)) |val|
            @intCast(val)
        else if (showdown)
            state.rng.range(u3, 2, 6)
        else
            @intCast((state.rng.next() & 3) + 2));

        assert(duration >= 2 and duration <= 5);
        options.chance.duration(player, duration);
        return duration + 1;
    }
};

test "RNG agreement" {
    if (!showdown) return;
    var expected: [256]u32 = undefined;
    for (0..expected.len) |i| {
        expected[i] = @intCast(i * 0x1000000);
    }

    var spe: rng.FixedRNG(2, expected.len) = .{ .rolls = expected };
    var qkc: rng.FixedRNG(2, expected.len) = .{ .rolls = expected };
    var cfz: rng.FixedRNG(2, expected.len) = .{ .rolls = expected };
    var atr: rng.FixedRNG(2, expected.len) = .{ .rolls = expected };
    var frz: rng.FixedRNG(2, expected.len) = .{ .rolls = expected };
    var fcb: rng.FixedRNG(2, expected.len) = .{ .rolls = expected };

    for (0..expected.len) |i| {
        try expectEqual(spe.range(u8, 0, 2) == 0, !(i >= Gen12.percent(50) + 1));
        try expectEqual(qkc.chance(u8, 60, 256), i < 60);
        try expectEqual(!cfz.chance(u8, 128, 256), i >= Gen12.percent(50) + 1);
        try expectEqual(atr.chance(u8, 1, 2), i < Gen12.percent(50) + 1);
        try expectEqual(frz.chance(u8, 25, 256), i < Gen12.percent(10));
        try expectEqual(fcb.chance(u8, 30, 256), !(30 <= i));
    }
}

test "Roll probabilities" {
    if (showdown) return;

    var present = [4]u8{ 0, 0, 0, 0 };
    var magnitude = [7]u8{ 0, 0, 0, 0, 0, 0, 0 };
    for (0..256) |i| {
        present[
            if (i <= Gen12.percent(40))
                1
            else if (i <= Gen12.percent(70) + 1)
                2
            else if (i <= Gen12.percent(80))
                3
            else
                0
        ] += 1;
        magnitude[
            if (i <= Gen12.percent(5) + 1)
                0
            else if (i <= Gen12.percent(15) + 1)
                1
            else if (i <= Gen12.percent(35))
                2
            else if (i <= Gen12.percent(65) + 1)
                3
            else if (i <= Gen12.percent(85) + 1)
                4
            else if (i <= Gen12.percent(95))
                5
            else
                6
        ] += 1;
    }

    try expectEqualSlices(u8, &.{ 51, 103, 77, 25 }, &present);
    try expectEqualSlices(u8, &.{ 14, 26, 50, 77, 51, 25, 13 }, &magnitude);
}

test "Rolls.speedTie" {
    if (showdown) return;
    var state: data.State(rng.FixedRNG(2, 2)) = .{
        .sides = .{ .{}, .{} },
        .rng = .{ .rolls = .{ 127, 128 } },
    };
    try expectEqual(false, try Rolls.speedTie(&state, &data.NULL));
    try expectEqual(true, try Rolls.speedTie(&state, &data.NULL));
}

test "Reasons" {
    const moves = [_]Move{ .Bind, .Wrap, .FireSpin, .Clamp, .Whirlpool };
    for (moves) |move| {
        const reason = Move.get(move).extra.protocol - 1;

        const activate: Activate = @fromBackingInt(@backingInt(Activate.Bind) + reason);
        try expectEqualStrings(@tagName(move), @tagName(activate));

        const damage: Damage = @fromBackingInt(@backingInt(Damage.Bind) + reason);
        try expectEqualStrings(@tagName(move), @tagName(damage));

        const end: End = @fromBackingInt(@backingInt(End.Bind) + reason);
        try expectEqualStrings(@tagName(move), @tagName(end));
    }

    const perish_song = [_]Start{ .PerishSong0, .PerishSong1, .PerishSong2, .PerishSong3 };
    for (perish_song, 0..) |ps, i| {
        const reason: Start = @fromBackingInt(@intCast(@backingInt(Start.PerishSong0) + i));
        try expectEqualStrings(@tagName(ps), @tagName(reason));
    }
}

pub fn choices(state: anytype, player: Player, request: Choice.Type, out: []Choice) u8 {
    assert(out.len >= data.MAX_CHOICES);
    var n: u8 = 0;
    switch (request) {
        .Pass => {
            out[n] = .{};
            n += 1;
        },
        .Switch => {
            const side = state.side(player);
            var slot: usize = 2;
            while (slot <= 6) : (slot += 1) {
                const id = side.order[slot - 1];
                if (id == 0) break;
                out[n] = .{ .type = .Switch, .data = @intCast(slot) };
                n += @intFromBool(side.pokemon[id - 1].hp != 0);
            }
            if (n == 0) {
                out[n] = .{};
                n += 1;
            }
        },
        .Move => {
            const side = state.side(player);

            const active = &side.active;
            const stored = side.stored();

            // While players are not given any input options on the cartridge in these cases,
            // Pokémon Showdown instead produces a list with a single move that must be chosen.
            //
            // Given that no input is allowed on the cartridge 'Pass' seems like it would be logical
            // here when not in compatibility mode, but the engine needs to be able to differentiate
            // between passing while waiting for an opponent's forced switch after fainting and
            // passing due to being forced into using a move. Instead of introducing another option
            // we simply repurpose Move with no move slot, even though pedantically this is not
            // strictly correct as the player would not have been presented the option to move or
            // switch at all.
            if (isForced(active)) {
                out[n] = .{ .type = .Move, .data = @intFromBool(showdown) };
                n += 1;
                return n;
            }

            var slot: usize = 2;
            while (!active.volatiles.Trapped and slot <= 6) : (slot += 1) {
                const id = side.order[slot - 1];
                if (id == 0) break;
                out[n] = .{ .type = .Switch, .data = @intCast(slot) };
                n += @intFromBool(side.pokemon[id - 1].hp != 0);
            }

            const limited = active.volatiles.Bide or active.volatiles.bind > 0;
            // On the cartridge, all of these happen after "FIGHT" (indicating you are not
            // switching) but before you are allowed to select a move. Pokémon Showdown instead
            // either disables all other moves in the case of limited or requires you to select a
            // move normally if sleeping/frozen/bound.
            if (!showdown and (limited or
                Status.is(stored.status, .FRZ) or Status.is(stored.status, .SLP)))
            {
                out[n] = .{ .type = .Move, .data = 0 };
                n += 1;
                return n;
            }

            slot = 1;
            // Pokémon Showdown handles Bide and Binding moves by checking if the move in question
            // is present in the Pokémon's moveset (which means moves called via Metronome / Mirror
            // Move will not result in forcing the subsequent use unless the user also had the
            // proc-ed move in their moveset) and disabling all other moves.
            if (limited) {
                assert(showdown);
                assert(side.last_selected_move != .None);
                while (slot <= 4) : (slot += 1) {
                    const m = active.moves[slot - 1];
                    if (m.id == .None) break;
                    if (m.id == if (active.volatiles.Bide) .Bide else side.last_selected_move) {
                        // Pokémon Showdown displays Struggle if limited to Bide but unable to pick
                        const struggle =
                            m.id == .Bide and (m.pp == 0 or active.volatiles.disable.move == slot);
                        const s = if (struggle) 0 else slot;
                        out[n] = .{ .type = .Move, .data = @intCast(s) };
                        n += 1;
                        return n;
                    }
                }
            }

            const before = n;
            const disable_move = active.volatiles.disable.move;
            slot = 1;
            while (slot <= 4) : (slot += 1) {
                const m = active.moves[slot - 1];
                if (m.id == .None) break;
                out[n] = .{ .type = .Move, .data = @intCast(slot) };
                n += @intFromBool(m.pp != 0) & @intFromBool(disable_move != slot);
            }
            // Struggle (Pokémon Showdown would use 'move 1' here)
            if (n == before) {
                out[n] = .{ .type = .Move, .data = 0 };
                n += 1;
            }
        },
    }
    return n;
}
