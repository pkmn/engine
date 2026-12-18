const DEBUG = @import("../common/debug.zig").print;

const chance = @import("chance.zig");
const common = @import("../common/data.zig");
const data = @import("data.zig");
const pkmn = @import("../pkmn.zig");
const protocol = @import("../common/protocol.zig");
const rng = @import("../common/rng.zig");
const std = @import("std");
const util = @import("../common/util.zig");

const assert = std.debug.assert;
const Boost = protocol.Boost;
const Choice = common.Choice;
const Damage = protocol.Damage;
const Effectiveness = data.Effectiveness;
const expectEqual = std.testing.expectEqual;
const Fail = protocol.Fail;
const Gen12 = rng.Gen12;
const Heal = protocol.Heal;
const ID = common.ID;
const Move = data.Move;
const MoveSlot = data.MoveSlot;
const Player = common.Player;
const PointerType = util.PointerType;
const PP = data.PP;
const q16 = data.q16;
const Result = common.Result;
const Set = data.Set;
const showdown = pkmn.options.showdown;
const Side = data.Side;
const Species = data.Species;
const Stats = data.Stats;
const Status = data.Status;
const Team = data.Team;
const Teams = data.Teams;
const Type = data.Type;

// Fixed-point Q16 ceil multipliers for Gen 1's stage ratios; exact for values in 0..=1020.
// zig fmt: off
const BOOSTS = q16(.{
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
// zig fmt: on

const MAX_STAT_VALUE = 999;

// Glitch Move 0x00 (wPlayerSelectedMove == 0 after thawing before ever selecting a move):
// pokered reads Moves + 255 * 6 inside base_stats/raticate.asm (anim 90 = Fissure, glitch effect
// 0x74 omitted here, 102 BP, glitch type 0x7A >= SPECIAL with no STAB and 1x effectiveness,
// 80/256 accuracy from RaticatePicFront high byte 0x50). Pokémon Showdown clones Fissure with
// accuracy = 100 * 81 / 256 -> floor(31.640625 * 255 / 100) = 80.
const GLITCH_MOVE: Move.Data = .{
    .effect = .None,
    .bp = 102,
    .type = .Fire,
    .accuracy = 80,
    .target = .Other,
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

    var p1 = state.side(.P1);
    var p2 = state.side(.P2);
    if (p1.stored().hp == 0 or p2.stored().hp == 0) return replace(state, teams, c1, c2, options);

    const s1 = selectMove(state, .P1, c1, c2);
    const s2 = selectMove(state, .P2, c2, c1);

    // On cartridge, SwitchPlayerMon / SwitchEnemyMon run during move selection before turn order;
    // Pokémon Showdown defers voluntary switches to doTurn
    if (!showdown) {
        if (c1.type == .Switch) try switchIn(state, teams, .P1, c1.data, false, options);
        if (c2.type == .Switch) try switchIn(state, teams, .P2, c2.data, false, options);
    }

    const first = (try turnOrder(state, c1, c2, options)) orelse return .Error;
    if (first == .P1) {
        if (try doTurn(state, teams, .P1, c1, s1, .P2, c2, s2, options)) |r| return r;
    } else {
        if (try doTurn(state, teams, .P2, c2, s2, .P1, c1, s1, options)) |r| return r;
    }

    if (p1.active.volatiles.attacks == 0) p1.active.volatiles.Binding = false;
    if (p2.active.volatiles.attacks == 0) p2.active.volatiles.Binding = false;

    return endTurn(state, teams, options);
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

    if (pkmn.options.desyncs) {
        for (0..2) |p| {
            for (0..6) |i| state.desyncs[p].party_pp[i] = state.sides[p].pokemon[i].pp;
        }
    }

    try switchIn(state, teams, .P1, p1_slot, true, options);
    try switchIn(state, teams, .P2, p2_slot, true, options);

    return endTurn(state, teams, options);
}

fn replace(
    state: anytype,
    teams: *const Teams,
    c1: Choice,
    c2: Choice,
    options: anytype,
) !Result {
    const r1 = state.side(.P1).stored().hp == 0;
    const r2 = state.side(.P2).stored().hp == 0;
    assert(r1 or r2);
    assert(if (r1) c1.type == .Switch else c1.type == .Pass);
    assert(if (r2) c2.type == .Switch else c2.type == .Pass);

    // Pokémon Showdown orders double faint replacements by Speed (rolling a speed tie if equal)
    if (showdown and r1 and r2 and try speedOrder(state, options) == .P2) {
        try switchIn(state, teams, .P2, c2.data, false, options);
        try switchIn(state, teams, .P1, c1.data, false, options);
    } else {
        if (r1) try switchIn(state, teams, .P1, c1.data, false, options);
        if (r2) try switchIn(state, teams, .P2, c2.data, false, options);
    }

    return endTurn(state, teams, options);
}

fn findFirstAlive(side: *const Side) u8 {
    for (side.pokemon, 0..) |pokemon, i| if (pokemon.hp > 0) return side.order[i];
    return 0;
}

const SelectMove = enum { ok, skip, desync };

fn selectMove(state: anytype, player: Player, choice: Choice, foe_choice: Choice) SelectMove {
    if (pkmn.options.calc and choice.type == .Pass) return .ok;
    assert(choice.type != .Pass);

    var side = state.side(player);
    var volatiles = &side.active.volatiles;
    const stored = side.stored();

    assert(!isForced(side.active) or
        (choice.type == .Move and choice.data == @intFromBool(showdown)));

    // pre-battle menu
    if (volatiles.Recharging or volatiles.Rage) {
        var result: SelectMove = .ok;
        // GLITCH: MainInBattleLoop skips clearing FLINCHED for both sides when the local player
        // is Recharging or using Rage, leaving FLINCHED set on one device and cleared on the
        // other. Defer desync until .FlinchedCheck (or turn end if not erased by faint/new flinch).
        if (pkmn.options.desyncs and volatiles.Flinch) {
            @branchHint(.unlikely);
            const foe_volatiles = &state.foe(player).active.volatiles;
            if (!foe_volatiles.Recharging and !foe_volatiles.Rage) {
                volatiles.Flinch = false;
                result = .desync;
            }
        }
        if (showdown and state.foe(player).active.volatiles.Binding) result = .skip;
        setPerceived(state, player);
        return result;
    }
    var result: SelectMove = .ok;
    // Pokémon Showdown removes Flinch at the end-of-turn in its residual handler
    if (!showdown) {
        if (pkmn.options.desyncs and volatiles.Flinch) {
            @branchHint(.unlikely);
            const foe_volatiles = &state.foe(player).active.volatiles;
            if (foe_volatiles.Recharging or foe_volatiles.Rage) result = .desync;
        }
        volatiles.Flinch = false;
    }
    if (volatiles.Thrashing or volatiles.Charging) {
        if (showdown and state.foe(player).active.volatiles.Binding) result = .skip;
        setPerceived(state, player);
        return result;
    }

    // battle menu: switching clears BattleStatus1 (including FLINCHED) on both devices
    if (choice.type == .Switch) return .ok;

    // pre-move select
    if (Status.is(stored.status, .FRZ) or Status.is(stored.status, .SLP) or volatiles.Bide) {
        assert(choice.data == @intFromBool(showdown));
        if (showdown and volatiles.Bide and state.foe(player).active.volatiles.Binding) {
            result = .skip;
        }
        setPerceived(state, player);
        return result;
    }
    if (volatiles.Binding) {
        assert(choice.data == @intFromBool(showdown));
        setPerceived(state, player);
        // GLITCH: MainInBattleLoop checks only METRONOME (missing MIRROR_MOVE), leaving
        // wPlayerSelectedMove as the trapping move while wEnemySelectedMove (perceived) becomes
        // MirrorMove; desync occurs in beforeMove (disabled) or executeMove (GetCurrentMove)
        // unless stopped first by confusion self-hit or full paralysis
        if (foe_choice.type == .Switch) {
            const last_move = state.lastMove(player);
            const last = side.active.move(last_move.index);
            if (last.id == .Metronome) {
                // MainInBattleLoop overwrites wPlayerSelectedMove with METRONOME without calling
                // GetCurrentMove, leaving wPlayerMovePower/Type intact (e.g. Wrap/Bind = Normal)
                if (pkmn.options.desyncs and selectedMoveCounterable(side, last_move)) {
                    last_move.overwritten = true;
                }
                side.last_selected_move = last.id;
            }
        }
        return result;
    }

    if (state.foe(player).active.volatiles.Binding) {
        assert(choice.data == @intFromBool(showdown));
        // executeMove returns early on SKIP_TURN before beforeMove checks skip_turn
        setSkipTurn(state, player);
        return result;
    }

    // move select
    volatiles.state = 0;
    if (choice.data == 0) {
        const struggle = ok: {
            for (side.active.moves, 0..) |move, i| {
                if (move.id == .None) break;
                if (PP.value(move.pp) > 0 and volatiles.disable_move != i + 1) break :ok false;
            }
            break :ok true;
        };
        assert(struggle);
    }
    saveMove(state, player, choice);

    return result;
}

fn setSelectedMove(state: anytype, player: Player, id: Move) void {
    state.side(player).last_selected_move = id;
    const last = state.lastMove(player);
    last.counter = id == .Counter;
    if (pkmn.options.desyncs) last.quick_attack = id == .QuickAttack;
}

fn setSkipTurn(state: anytype, player: Player) void {
    const side = state.side(player);
    const last = state.lastMove(player);
    // Setting CANNOT_MOVE does not touch wPlayerMovePower/wPlayerMoveType; snapshot whether the
    // existing buffer was counterable before clobbering last_selected_move (Counter desync only)
    if (pkmn.options.desyncs and selectedMoveCounterable(side, last)) last.overwritten = true;
    setSelectedMove(state, player, .SKIP_TURN);
}

fn setPerceived(state: anytype, player: Player) void {
    const side = state.side(player);
    const last = state.lastMove(player);
    // LinkBattleExchangeData sends STRUGGLE / NO_ACTION when wPlayerSelectedMove matches them,
    // and otherwise sends wPlayerMoveListIndex so the opponent loads wEnemyMonMoves[index - 1].
    // Pokémon Showdown's Side#commitChoices omits this check when move selection is skipped.
    if (!showdown and (side.last_selected_move == .Struggle or
        side.last_selected_move == .SKIP_TURN))
    {
        last.counter = false;
        if (pkmn.options.desyncs) last.quick_attack = false;
        return;
    }
    const index = last.index;
    const id = if (index > 0) side.active.moves[index - 1].id else .None;
    last.counter = id == .Counter;
    if (pkmn.options.desyncs) last.quick_attack = id == .QuickAttack;
}

fn saveMove(state: anytype, player: Player, choice: Choice) void {
    const side = state.side(player);
    const last = state.lastMove(player);

    assert(choice.type == .Move);
    if (choice.data == 0) {
        // AnyMoveToSelect returns early on Struggle before PrintMenuItem / GetCurrentMove,
        // leaving wPlayerMovePower / wPlayerMoveType unchanged from the previous turn
        if (pkmn.options.desyncs and selectedMoveCounterable(side, last)) last.overwritten = true;
        setSelectedMove(state, player, .Struggle);
    } else {
        assert(side.active.volatiles.disable_move != choice.data);
        const move = side.active.move(choice.data);
        // You cannot *select* a move with 0 PP, though a 0 PP move can be used automatically
        assert(PP.value(move.pp) != 0);

        setSelectedMove(state, player, move.id);
        last.index = @intCast(choice.data);
        // PrintMenuItem calls GetCurrentMove on the player's device, reloading wPlayerMove*
        if (!showdown) last.overwritten = false;
    }
}

fn switchIn(
    state: anytype,
    teams: *const Teams,
    player: Player,
    slot: u8,
    initial: bool,
    options: anytype,
) !void {
    var side = state.side(player);
    var foe = state.foe(player);
    var active = &side.active;
    const incoming = side.get(slot);
    const set = teams.get(player).get(side, slot);

    assert(incoming.hp != 0);
    assert(slot != 1 or initial);

    if (showdown and !initial and side.stored().status == Status.TOX) {
        side.stored().status = Status.init(.PSN);
    }

    const out = side.order[0];
    side.order[0] = side.order[slot - 1];
    side.order[slot - 1] = out;

    state.lastMove(player).index = 1;

    side.last_used_move = .None;
    foe.last_used_move = .None;

    active.stats = set.stats;
    active.species = set.species;
    active.types = set.types;
    active.boosts = .{};
    active.disabled = .None;
    active.volatiles = .{};
    for (&active.moves, set.moves, incoming.pp) |*m, id, pp| {
        m.* = .{ .id = id, .pp = pp };
    }
    if (pkmn.options.desyncs) {
        const d = state.desync(player);
        d.active_pp = d.party_pp[side.order[0] - 1];
        d.charge = false;
    }

    statusModify(incoming.status, &active.stats);
    options.chance.switched(player, slot);

    foe.active.volatiles.Binding = false;

    try options.log.switched(.{ state.active(player), incoming, set });
}

fn priorityOrder(p1_qa: bool, p1_ctr: bool, p2_qa: bool, p2_ctr: bool) ?Player {
    if (p1_qa != p2_qa) return if (p1_qa) .P1 else .P2;
    if (p1_ctr != p2_ctr) return if (p1_ctr) .P2 else .P1;
    return null;
}

fn turnOrder(state: anytype, c1: Choice, c2: Choice, options: anytype) !?Player {
    if (pkmn.options.calc) {
        assert(c1.type != .Pass or c2.type != .Pass);
        if (c1.type == .Pass) return .P2;
        if (c2.type == .Pass) return .P1;
    } else {
        assert(c1.type != .Pass and c2.type != .Pass);
    }

    // Pokémon Showdown schedules voluntary switches in turnOrder: single switches outprioritize
    // moves, and double switches compare pre-switch Speed without checking stale move priority
    if (showdown and (c1.type == .Switch or c2.type == .Switch)) {
        if ((c1.type == .Switch) != (c2.type == .Switch)) {
            return if (c1.type == .Switch) .P1 else .P2;
        }
        return try speedOrder(state, options);
    }

    const m1 = state.side(.P1).last_selected_move;
    const m2 = state.side(.P2).last_selected_move;
    if (!pkmn.options.desyncs) {
        return priorityOrder(
            m1 == .QuickAttack,
            m1 == .Counter,
            m2 == .QuickAttack,
            m2 == .Counter,
        ) orelse try speedOrder(state, options);
    }

    // On cartridge, MainInBattleLoop compares each device's own wPlayerSelectedMove against its
    // wEnemySelectedMove (which LinkBattleExchangeData / SelectEnemyMove may overwrite from
    // wPlayerMoveListIndex when move selection is skipped). If the two devices disagree on
    // whether to roll BattleRandom for a speed tie or on who moves first, the link battle desyncs.
    const last1 = state.lastMove(.P1);
    const last2 = state.lastMove(.P2);
    const o1 = priorityOrder(
        m1 == .QuickAttack,
        m1 == .Counter,
        last2.quick_attack,
        last2.counter,
    );
    const o2 = priorityOrder(
        last1.quick_attack,
        last1.counter,
        m2 == .QuickAttack,
        m2 == .Counter,
    );
    if (o1 == o2) return o1 orelse try speedOrder(state, options);

    const spe1 = state.side(.P1).active.stats.spe;
    const spe2 = state.side(.P2).active.stats.spe;
    if (spe1 == spe2) return null;

    const faster: Player = if (spe1 > spe2) .P1 else .P2;
    const first = o1 orelse faster;
    return if (first == (o2 orelse faster)) first else null;
}

fn speedOrder(state: anytype, options: anytype) !Player {
    const spe1 = state.side(.P1).active.stats.spe;
    const spe2 = state.side(.P2).active.stats.spe;
    if (spe1 == spe2) return if (try Rolls.speedTie(state, options)) .P1 else .P2;
    return if (spe1 > spe2) .P1 else .P2;
}

fn doTurn(
    state: anytype,
    teams: *const Teams,
    player: Player,
    player_choice: Choice,
    player_select: SelectMove,
    foe_player: Player,
    foe_choice: Choice,
    foe_select: SelectMove,
    options: anytype,
) !?Result {
    assert(player_choice.type != .Pass);
    assert(state.side(player).stored().hp > 0 and state.side(foe_player).stored().hp > 0);

    var residual = true;
    if (player_choice.type == .Switch) {
        // Pokémon Showdown defers voluntary switches to doTurn rather than before turnOrder
        if (showdown) try switchIn(state, teams, player, player_choice.data, false, options);
    } else {
        // A cartridge multi-hit move breaking Substitute on hit 2+ and KOing on hit 3+ does not
        // saturate higher rolls (a higher roll can break Substitute on hit 1 and leave foe alive)
        const foe_sub = !showdown and state.side(foe_player).active.volatiles.Substitute;
        if (try executeMove(
            state,
            teams,
            player,
            player_choice,
            player_select,
            &residual,
            options,
        )) |r| return r;
        if (try checkFaint(state, teams, foe_player, !foe_sub, options)) |r| return r;
    }
    if (residual) try handleResidual(state, teams, player, options);
    if (try checkFaint(state, teams, player, false, options)) |r| {
        if (pkmn.options.desyncs and r.type == .None) {
            const foe_side = state.side(foe_player);
            if (freezeRechargeDesync(foe_side) or
                (foe_select == .desync and !foe_side.active.volatiles.Flinch))
            {
                @branchHint(.unlikely);
                return .Error;
            }
        }
        return r;
    }

    if (!showdown) options.chance.clearPending();

    residual = true;
    var second_select = foe_select;
    const calc = pkmn.options.calc and foe_choice.type == .Pass;
    if (foe_choice.type == .Switch) {
        if (showdown) try switchIn(state, teams, foe_player, foe_choice.data, false, options);
    } else if (!calc) {
        // A fresh mid-turn Flinch proc from the faster move sets FLINCHED on both devices,
        // resolving any MainInBattleLoop asymmetry before the second Pokémon acts.
        if (pkmn.options.desyncs and second_select == .desync) {
            @branchHint(.unlikely);
            if (state.side(foe_player).active.volatiles.Flinch) second_select = .ok;
        }
        const player_sub = !showdown and state.side(player).active.volatiles.Substitute;
        if (try executeMove(
            state,
            teams,
            foe_player,
            foe_choice,
            second_select,
            &residual,
            options,
        )) |r| return r;
        if (try checkFaint(state, teams, player, !player_sub, options)) |r| return r;
    }
    if (residual) try handleResidual(state, teams, foe_player, options);
    if (try checkFaint(state, teams, foe_player, false, options)) |r| {
        if (pkmn.options.desyncs and r.type == .None) {
            const player_side = state.side(player);
            if (freezeRechargeDesync(player_side) or
                (player_select == .desync and !player_side.active.volatiles.Flinch))
            {
                @branchHint(.unlikely);
                return .Error;
            }
        }
        return r;
    }

    // If an asymmetric FLINCHED (MainInBattleLoop) or NEEDS_TO_RECHARGE (.freeze1/.freeze2) bit
    // was neither cleared nor erased by fainting before turn end, GB1 and GB2 still disagree.
    if (pkmn.options.desyncs) {
        const p1 = state.side(player);
        const p2 = state.side(foe_player);
        if (freezeRechargeDesync(p1) or freezeRechargeDesync(p2) or
            (player_select == .desync and !p1.active.volatiles.Flinch) or
            (second_select == .desync and !p2.active.volatiles.Flinch))
        {
            @branchHint(.unlikely);
            return .Error;
        }
    }

    // Flinch is bugged on Pokémon Showdown because it gets implemented with a duration which causes
    // it to get removed in the non-existent "residual" phase instead of during move selection
    if (showdown) {
        state.side(.P1).active.volatiles.Flinch = false;
        state.side(.P2).active.volatiles.Flinch = false;
    }

    return null;
}

fn freezeRechargeDesync(side: *const Side) bool {
    return Status.is(side.stored().status, .FRZ) and side.active.volatiles.Recharging;
}

fn executeMove(
    state: anytype,
    teams: *const Teams,
    player: Player,
    choice: Choice,
    select: SelectMove,
    residual: *bool,
    options: anytype,
) !?Result {
    assert(choice.type == .Move);

    var side = state.side(player);
    if (side.last_selected_move == .SKIP_TURN) {
        if (!showdown and state.foe(player).active.volatiles.Binding) {
            try options.log.cant(.{ state.active(player), .Bound });
        }
        return null;
    }

    // Pokémon Showdown clears target.subFainted in runMove (after cannotmove, before BeforeMove),
    // leaving foe.subFainted stale when a .Self move (Mirror Move / Metronome) calls another move
    if (showdown) {
        const self_target = side.last_selected_move != .None and
            Move.get(side.last_selected_move).target == .Self;
        (if (self_target) side else state.foe(player)).stored().sub_fainted = false;
    }

    var mslot: u4 = @intCast(choice.data);
    var auto = showdown;

    // When move selection was skipped (choice.data == 0, not Struggle), cartridge uses
    // wPlayerMoveListIndex (lastMove.index) for DecrementPP and sends it in LinkBattleExchangeData
    // so the opponent loads wEnemyMonMoves[index - 1] into wEnemySelectedMove, whereas the local
    // device keeps wPlayerSelectedMove (last_selected_move).
    if (mslot == 0 and side.last_selected_move != .Struggle) {
        // choice.data == 0 only happens with Struggle on Pokémon Showdown
        assert(!showdown);
        mslot = @intCast(state.lastMove(player).index);
        auto = true;
    } else if (showdown and side.last_selected_move != .Struggle) {
        // Pokémon Showdown tracks the last selected move slot separately from the choice index
        mslot = @intCast(state.lastMove(player).index);
    }

    const perceived = if (!showdown and auto)
        side.active.move(mslot).id
    else
        side.last_selected_move;

    var skip_can = false;
    var skip_pp = false;
    switch (try beforeMove(state, teams, player, perceived, select, residual, options)) {
        .done => return null,
        .skip_can => skip_can = true,
        .skip_pp => skip_pp = true,
        .ok => {},
        .err => return .Error,
    }

    if (!skip_can) {
        // On cartridge, ExecutePlayerMove calls GetCurrentMove (reading wPlayerSelectedMove) while
        // ExecuteEnemyMove skips GetCurrentMove when CHARGING_UP and otherwise reads
        // wEnemySelectedMove (perceived). Rage continuations (skip_pp) also skip GetCurrentMove.
        if (pkmn.options.desyncs and !skip_pp) {
            if (side.active.volatiles.Charging) {
                if (state.desync(player).charge) return .Error;
            } else if (perceived != side.last_selected_move) {
                if (side.last_selected_move == .None and perceived == .Fissure) {
                    // Glitch Move 0x00 shares MoveNum = 90 (Fissure); both devices stay in sync
                    // iff Fissure reaches MoveHitTest (user speed >= foe speed, target not
                    // Flying-type) and both miss (checked in doCartridgeDamage).
                    const foe = state.foe(player);
                    if (side.active.stats.spe < foe.active.stats.spe or
                        foe.active.types.immune(.Ground))
                    {
                        return .Error;
                    }
                } else if (sameChargeGroup(side.last_selected_move, perceived)) {
                    // Both devices enter ChargeEffect before DisplayUsedMoveText with matching
                    // CHARGING_UP/INVULNERABLE bits, deferring the move mismatch until release (or
                    // Counter if only one of the two Charge moves is Normal-type).
                    state.desync(player).charge = true;
                    try options.log.move(.{
                        state.active(player),
                        side.last_selected_move,
                        ID{},
                        Move.None,
                    });
                    setCounterable(state, player, Move.get(perceived), false);
                    try Effects.charge(state, player, options);
                    return null;
                } else {
                    return .Error;
                }
            }
        }
        switch (try canMove(state, teams, player, mslot, auto, skip_pp, .None, residual, options)) {
            .done => return null,
            .ok => {},
            .err => return .Error,
        }
    }

    return doMove(state, teams, player, mslot, auto, residual, options);
}

fn sameChargeGroup(a: Move, b: Move) bool {
    @branchHint(.cold);
    if (a == .None or a == .SKIP_TURN or b == .None or b == .SKIP_TURN) return false;
    if (Move.get(a).effect != .Charge or Move.get(b).effect != .Charge) return false;
    return (a == .Fly or a == .Dig) == (b == .Fly or b == .Dig);
}

const BeforeMove = enum { done, skip_can, skip_pp, ok, err };

fn beforeMove(
    state: anytype,
    teams: *const Teams,
    player: Player,
    perceived: Move,
    select: SelectMove,
    residual: *bool,
    options: anytype,
) !BeforeMove {
    var log = options.log;
    var side = state.side(player);
    const foe = state.foe(player);
    const stored = side.stored();
    const ident = state.active(player);
    var volatiles = &side.active.volatiles;

    if (Status.is(stored.status, .SLP)) {
        try handleSleep(side, player, ident, options);
        return .done;
    }
    if (Status.is(stored.status, .FRZ)) {
        try log.cant(.{ ident, .Freeze });
        side.last_used_move = .None;
        return .done;
    }
    if ((showdown and select == .skip) or foe.active.volatiles.Binding) {
        try log.cant(.{ ident, .Bound });
        return .done;
    }
    if (volatiles.Flinch) {
        // Pokémon Showdown doesn't clear Flinch until its imaginary "residual" phase, meaning
        // Pokémon can sometimes flinch multiple times from the same original hit
        if (!showdown) volatiles.Flinch = false;
        try log.cant(.{ ident, .Flinch });
        return .done;
    }
    if (pkmn.options.desyncs and select == .desync) return .err;
    if (volatiles.Recharging) {
        volatiles.Recharging = false;
        try log.cant(.{ ident, .Recharge });
        return .done;
    }

    if (volatiles.disable_duration > 0) try handleDisable(side, player, ident, options);
    // Pokémon Showdown's disable condition has a single onBeforeMove handler
    if (showdown) {
        if (try disabled(side, side.last_selected_move, ident, options)) |r| return r;
    }

    if (volatiles.Confusion) {
        const result = try handleConfusion(state, teams, player, options);
        if (result != .ok) return result;
    }
    if (!showdown) {
        if (try disabled(side, perceived, ident, options)) |r| return r;
    }

    if (Status.is(stored.status, .PAR) and try Rolls.paralyzed(state, player, options)) {
        clearInterrupted(state, player, options);
        // GLITCH: Invulnerable is not cleared, resulting in permanent Fly/Dig invulnerability
        try log.cant(.{ ident, .Paralysis });
        return .done;
    }
    if (volatiles.Bide) {
        try handleBide(state, teams, player, residual, options);
        return .done;
    }
    if (volatiles.Thrashing) {
        try handleThrashing(state, player, options);
        return .skip_can;
    }
    if (volatiles.Binding) {
        try handleBinding(state, teams, player, options);
        return .done;
    }

    return if (volatiles.Rage) .skip_pp else .ok;
}

fn handleSleep(side: *Side, player: Player, ident: ID, options: anytype) !void {
    var stored = side.stored();
    const before = stored.status;
    const slf = Status.is(stored.status, .EXT);
    // Even if the EXT bit is set this will still correctly modify the sleep duration
    if (options.calc.overridden(player, .sleep)) |obs| switch (chance.unhazed(obs)) {
        .started, .ended => stored.status = 0,
        .continuing => if (Status.duration(stored.status) > 1) {
            stored.status -= 1;
        },
        else => unreachable,
    } else {
        stored.status -= 1;
    }

    const duration = Status.duration(stored.status);
    try options.chance.sleep(player, if (slf)
        .None
    else if (duration == 0) .ended else .continuing);

    if (duration == 0) {
        try options.log.curestatus(.{ ident, before, .Message });
        stored.status = 0; // clears EXT if present
    } else {
        try options.log.cant(.{ ident, .Sleep });
    }
    side.last_used_move = .None;
}

fn handleDisable(side: *Side, player: Player, ident: ID, options: anytype) !void {
    @branchHint(.cold);
    var volatiles = &side.active.volatiles;
    volatiles.disable_duration = decrement(.disable, player, options, volatiles.disable_duration);
    try options.chance.disable(
        player,
        if (volatiles.disable_duration == 0) .ended else .continuing,
    );

    if (volatiles.disable_duration == 0) {
        volatiles.disable_move = 0;
        side.active.disabled = .None;
        try options.log.end(.{ ident, .Disable });
    }
}

fn handleConfusion(
    state: anytype,
    teams: *const Teams,
    player: Player,
    options: anytype,
) !BeforeMove {
    @branchHint(.cold);
    const side = state.side(player);
    const foe = state.foe(player);
    const ident = state.active(player);
    var volatiles = &side.active.volatiles;

    assert(volatiles.confusion > 0);
    if (options.calc.overridden(player, .confusion)) |obs| switch (chance.unhazed(obs)) {
        .started => if (options.chance.observed(.confusion, player) != 1) {
            volatiles.confusion = 0;
        } else if (volatiles.confusion > 1) {
            volatiles.confusion -= 1;
        },
        .ended => volatiles.confusion = 0,
        .continuing => if (volatiles.confusion > 1) {
            volatiles.confusion -= 1;
        },
        .overwritten => {},
        else => unreachable,
    } else {
        volatiles.confusion -= 1;
    }

    try options.chance.confusion(player, if (volatiles.confusion == 0) .ended else .continuing);

    if (volatiles.confusion == 0) {
        volatiles.Confusion = false;
        try options.log.end(.{ ident, .Confusion });
        return .ok;
    }

    try options.log.activate(.{ ident, .Confusion });
    if (!try Rolls.confused(state, player, options)) return .ok;

    assert(!volatiles.MultiHit and !volatiles.Flinch);
    clearInterrupted(state, player, options);
    volatiles.Invulnerable = false;
    {
        // This feels (and is) disgusting but the cartridge literally just overwrites the
        // opponent's defense with the user's defense and resets it after. As a result of this the
        // *opponent's* Reflect impacts confusion self-hit damage
        const def = foe.active.stats.def;
        foe.active.stats.def = side.active.stats.def;
        defer foe.active.stats.def = def;
        if (!calcDamage(state, teams, player, player.foe(), null, false, options)) return .err;
    }

    const uncapped = state.last_damage;
    // Skipping adjustDamage / randomizeDamage / checkHit
    _ = try applyDamage(state, teams, player, player.foe(), .Confusion, options);
    // Pokémon Showdown thinks that confusion damage is uncapped ¯\_(ツ)_/¯
    if (showdown) {
        state.last_damage = uncapped;
    } else {
        // HandleSelfConfusionDamage overwrites MovePower=40, MoveType=NORMAL on both sides without
        // restoring them (which also doubles Rage's BP from 20 to 40 on subsequent Rage turns)
        state.lastMove(player).counterable = true;
        state.lastMove(player).overwritten = true;
    }

    return .done;
}

fn clearInterrupted(state: anytype, player: Player, options: anytype) void {
    var volatiles = &state.side(player).active.volatiles;
    if (!volatiles.Rage) volatiles.state = 0;
    volatiles.Bide = false;
    volatiles.Thrashing = false;
    volatiles.Charging = false;
    volatiles.Binding = false;
    if (pkmn.options.desyncs) state.desync(player).charge = false;

    options.chance.observe(.attacking, player, .None);
    options.chance.observe(.binding, player, .None);
}

fn handleBide(
    state: anytype,
    teams: *const Teams,
    player: Player,
    residual: *bool,
    options: anytype,
) !void {
    @branchHint(.cold);
    const side = state.side(player);
    const foe = state.foe(player);
    const ident = state.active(player);
    var volatiles = &side.active.volatiles;

    assert(!volatiles.Thrashing and !volatiles.Rage);

    if (showdown) {
        // Pokémon Showdown doesn't implement Bide potentially overflowing in the event of
        // OHKO-move damage, but we can fake this incorrect behavior by simply saturating the
        // addition because 65535 is sufficient to faint any Pokémon anyway
        volatiles.state +|= state.last_damage;
    } else {
        volatiles.state +%= state.last_damage;
    }

    volatiles.attacks = decrement(.attacking, player, options, volatiles.attacks);
    try options.chance.attacking(player, if (volatiles.attacks == 0) .ended else .continuing);

    if (volatiles.attacks != 0) {
        try options.log.activate(.{ ident, .Bide });
        return;
    }

    volatiles.Bide = false;
    try options.log.end(.{ ident, .Bide });

    // UnleashEnergy sets MovePower=1 (MoveType is already NORMAL) before checking for 0 damage
    if (!showdown) {
        state.lastMove(player).counterable = true;
        if (pkmn.options.desyncs) state.lastMove(player).overwritten = true;
    }

    state.last_damage = if (showdown) volatiles.state *| 2 else volatiles.state *% 2;
    volatiles.state = 0;

    if (state.last_damage == 0) {
        try options.log.fail(.{ ident, .None });
        return;
    }

    const sub = showdown and foe.active.volatiles.Substitute;
    _ = try applyDamage(state, teams, player.foe(), player.foe(), .None, options);
    if (foe.stored().hp > 0 and !sub) try buildRage(state, teams, player.foe(), options);

    // For reasons passing understanding, Pokémon Showdown still inflicts residual damage to Bide's
    // user even if the above damage has caused the foe to faint. It's simpler to always run
    // residual here regardless of whether the foe fainted and opt-out of the default flow
    if (showdown) {
        residual.* = false;
        try handleResidual(state, teams, player, options);
    }
}

fn handleThrashing(state: anytype, player: Player, options: anytype) !void {
    @branchHint(.cold);
    var side = state.side(player);
    var volatiles = &side.active.volatiles;
    const ident = state.active(player);

    try options.log.move(.{
        ident,
        side.last_selected_move,
        state.active(player.foe()),
        side.last_selected_move,
    });

    volatiles.attacks = decrement(.attacking, player, options, volatiles.attacks);
    try options.chance.attacking(player, if (volatiles.attacks == 0) .ended else .continuing);

    if (volatiles.attacks == 0) {
        const overwritten = volatiles.Confusion;

        volatiles.Thrashing = false;
        volatiles.Confusion = true;
        volatiles.confusion = Rolls.confusionDuration(state, player, options);

        // On Pokémon Showdown this could leak information to the opponent that thrashing has ended
        // (the engine's protocol is always from the omniscient perspective and clients can be
        // expected to recognize this pattern and pass the information only to the correct player)
        try options.log.start(.{ ident, .ConfusionSilent });
        options.chance.observe(.confusion, player, if (overwritten)
            if (pkmn.options.overwrite) .overwritten else .continuing
        else
            .started);
        if (!overwritten) options.calc.confusion(player);
    }

    // This shouldn't actually set last_used_move, but Pokémon Showdown sets last used in useMove
    // and doesn't have the notion of skipping canMove semantics
    if (showdown) side.last_used_move = side.last_selected_move;
}

fn handleBinding(state: anytype, teams: *const Teams, player: Player, options: anytype) !void {
    const side = state.side(player);
    var volatiles = &side.active.volatiles;

    volatiles.attacks = decrement(.binding, player, options, volatiles.attacks);
    try options.chance.binding(player, if (volatiles.attacks == 0) .ended else .continuing);

    try options.log.move(.{
        state.active(player),
        side.last_selected_move,
        state.active(player.foe()),
        side.last_selected_move,
    });
    const sub = showdown and state.foe(player).active.volatiles.Substitute;
    if (showdown or state.last_damage != 0) {
        _ = try applyDamage(state, teams, player.foe(), player.foe(), .None, options);
    }
    // On cartridge, partial-trapping continuations jump to GetPlayerAnimationType /
    // GetEnemyAnimationType with wMoveMissed cleared and call HandleBuildingRage even when
    // wDamage == 0 (e.g. Wrap vs. Ghost)
    if (state.foe(player).stored().hp > 0 and !sub) {
        try buildRage(state, teams, player.foe(), options);
    }
}

const CanMove = enum { done, ok, err };

fn canMove(
    state: anytype,
    teams: *const Teams,
    player: Player,
    mslot: u4,
    auto: bool,
    skip_pp: bool,
    from: Move,
    residual: *bool,
    options: anytype,
) !CanMove {
    var side = state.side(player);
    const player_ident = state.active(player);
    const glitch = side.last_selected_move == .None;
    const move = if (glitch) GLITCH_MOVE else Move.get(side.last_selected_move);

    var reason = from;
    if (side.active.volatiles.Charging) {
        assert(from == .None);
        side.active.volatiles.Charging = false;
        side.active.volatiles.Invulnerable = false;
        reason = side.last_selected_move;
    } else if (move.effect == .Charge) {
        try options.log.move(.{ player_ident, side.last_selected_move, ID{}, from });
        setCounterable(state, player, move, false);
        try Effects.charge(state, player, options);
        return .done;
    }

    const id = if (glitch) .Fissure else side.last_selected_move;
    side.last_used_move = id;
    if (skip_pp) {
        assert(from == .None and side.active.volatiles.Rage and id == .Rage);
        reason = id;
    } else {
        decrementPP(side, mslot, auto);
        // Subsequent Rage turns skip GetCurrentMove, preserving overwritten MovePower=40
        setCounterable(state, player, move, glitch);
    }

    const target = if (move.target == .Self) player else player.foe();
    try options.log.move(.{ player_ident, id, state.active(target), reason });

    if (move.effect.onBegin()) {
        if (try onBegin(state, teams, player, move, mslot, residual, options)) |r| {
            assert(r.type == .Error);
            return .err;
        }
        return .done;
    }

    if (move.effect == .Thrashing) {
        Effects.thrashing(state, player, options);
    } else if (move.effect == .Binding) {
        // Pokémon Showdown handles this after hit/miss checks and damage calculation, though clears
        // Recharging in onTryMove (required for the Hyper Beam automatic selection glitch)
        if (showdown) {
            state.foe(player).active.volatiles.Recharging = false;
        } else {
            try Effects.binding(state, player, options);
        }
    }

    return .ok;
}

fn isCounterable(move: Move.Data) bool {
    return move.bp > 0 and (!showdown or move.effect != .OHKO) and
        (move.type == .Normal or move.type == .Fighting);
}

fn selectedMoveCounterable(side: *const Side, last: *const data.MoveDetails) bool {
    if (last.overwritten) return true;
    const m = side.last_selected_move;
    if (m == .None or m == .SKIP_TURN or m == .Struggle) return false;
    return isCounterable(Move.get(m));
}

fn setCounterable(state: anytype, player: Player, move: Move.Data, glitch: bool) void {
    // The Counter desync is caused by the cartridge not calling GetCurrentMove until now, meaning
    // in cases where an early return happens the data for a player's last selected move does not
    // get reloaded and HandleCounterMove actually bases its success/failure off stale information.
    // Counter itself has 1 BP and Fighting type, so its exclusion is tracked separately via
    // lastMove(player).counter (wEnemySelectedMove != COUNTER).
    const last = state.lastMove(player);
    last.counterable = !glitch and isCounterable(move);
    // Executing Struggle calls GetCurrentMove, loading Struggle's counterable 50 BP Normal into
    // wPlayerMove*; mark overwritten so selectedMoveCounterable sees it while selected = .Struggle
    if (!showdown) {
        last.overwritten =
            pkmn.options.desyncs and state.side(player).last_selected_move == .Struggle;
    }
}

fn decrementPP(side: *Side, mslot: u4, auto: bool) void {
    if (side.last_selected_move == .Struggle) return;

    var active = &side.active;
    const volatiles = &active.volatiles;

    assert(!volatiles.Rage and !volatiles.Thrashing and !volatiles.MultiHit);
    if (volatiles.Bide) return;

    const active_slot = active.move(mslot);
    assert(PP.value(active_slot.pp) > 0 or auto);
    active_slot.pp = if (showdown) (active_slot.pp -% 1) & PP.MASK else active_slot.pp -% 1;
    if (volatiles.Transform) return;

    const stored_pp = &side.stored().pp[mslot - 1];
    assert(PP.value(stored_pp.*) > 0 or auto);
    stored_pp.* = if (showdown) (stored_pp.* -% 1) & PP.MASK else stored_pp.* -% 1;
    assert(active_slot.pp == stored_pp.*);
}

fn incrementPP(
    state: anytype,
    set: *const Set,
    player: Player,
    mslot: u4,
    options: anytype,
) void {
    @branchHint(.cold);
    const side = state.side(player);
    var active = &side.active;
    const volatiles = &active.volatiles;

    // Pokémon Showdown does not refund Mirror Move's active PP when copying Struggle,
    // though it still increments stored PP for a Transformed Pokémon
    const struggle = showdown and side.last_selected_move == .Struggle;
    if (!struggle) {
        const move_slot = active.move(mslot);
        move_slot.pp = if (showdown) (move_slot.pp +% 1) & PP.MASK else move_slot.pp +% 1;
    } else if (!volatiles.Transform) return;

    // GLITCH: No check for Transform means an empty/incorrect stored slot can get incremented
    // (Pokémon Showdown skips incrementing stored PP if the slot was empty before Transform)
    if (showdown and volatiles.Transform and set.moves[mslot - 1] == .None) return;

    const n = options.calc.overridden(player, .pp) orelse 1;
    assert(mslot > 0 and mslot <= 4);
    const stored_pp = &side.stored().pp[mslot - 1];

    if (!volatiles.Transform) {
        stored_pp.* = if (showdown) (stored_pp.* +% 1) & PP.MASK else stored_pp.* +% 1;
        if (pkmn.options.desyncs) {
            const inc = options.chance.pp(player, n);
            if (inc != 0) {
                const d = state.desync(player);
                d.active_pp[mslot - 1] +%= inc;
                d.party_pp[side.order[0] - 1][mslot - 1] +%= inc;
            }
        }
        return;
    }

    const inc = options.chance.pp(player, n);
    if (inc == 0) return;
    stored_pp.* = if (showdown) (stored_pp.* +% inc) & PP.MASK else stored_pp.* +% inc;
    if (pkmn.options.desyncs) {
        const d = state.desync(player);
        d.active_pp[mslot - 1] +%= inc;
        d.party_pp[side.order[0] - 1][mslot - 1] +%= inc;
    }
}

// Pokémon Showdown does hit/multi/crit/damage instead of crit/damage/hit/multi
fn doMove(
    state: anytype,
    teams: *const Teams,
    player: Player,
    mslot: u4,
    auto: bool,
    residual: *bool,
    options: anytype,
) !?Result {
    // Loop instead of recursing through mirrorMove/metronome: avoids unbounded stack growth on
    // Mirror Move <-> Metronome chains (LLVM cannot tail-call error-union sret returns, and
    // @call(.always_tail, ...) is unavailable on WASM/stage2_x86_64), drops anyerror annotations,
    // and lets LLVM inline doMove into executeMove.
    while (true) {
        const side = state.side(player);
        const glitch = side.last_selected_move == .None;
        const move = if (glitch) GLITCH_MOVE else Move.get(side.last_selected_move);

        // Counter reads state.last_damage before clearing it
        if (side.last_selected_move == .Counter) {
            return counterDamage(state, teams, player, move, options);
        }

        // Due to control flow shenanigans we need to clear last_damage for Pokémon Showdown
        if (showdown) state.last_damage = 0;

        // The cartridge handles set damage moves in applyDamage, short-circuited here to simplify
        if (move.effect == .SuperFang or move.effect == .SpecialDamage) {
            return specialDamage(state, teams, player, move, options);
        }
        if (move.bp == 0) {
            // Clear last_damage before Mirror Move / Metronome re-enter (e.g. if calling Counter)
            state.last_damage = 0;
            if (move.effect == .MirrorMove or move.effect == .Metronome) {
                const next = if (move.effect == .MirrorMove)
                    try mirrorMove(state, teams, player, mslot, auto, residual, options)
                else
                    try metronome(state, teams, player, mslot, auto, residual, options);
                switch (next) {
                    .done => return null,
                    .ok => continue,
                    .err => return .Error,
                }
            }
            return doStatusMove(state, teams, player, move, options);
        }

        assert(move.target != .Self);
        return if (showdown)
            doShowdownDamage(state, teams, player, move, glitch, options)
        else
            doCartridgeDamage(state, teams, player, move, glitch, options);
    }
}

fn doCartridgeDamage(
    state: anytype,
    teams: *const Teams,
    player: Player,
    move: Move.Data,
    glitch: bool,
    options: anytype,
) !?Result {
    var log = options.log;
    const side = state.side(player);
    const foe = state.foe(player);
    const foe_ident = state.active(player.foe());

    // Cartridge rolls for crit on all >0 BP moves (even OHKO which can't crit)
    const crit = try checkCriticalHit(state, teams, player, move, options);
    state.last_damage = 0;

    // Disassembly does a check to allow 0 BP MultiHit moves but this isn't possible in practice
    assert(move.effect != .MultiHit or move.bp > 0);
    if (move.effect == .OHKO) {
        if (side.active.stats.spe < foe.active.stats.spe) {
            try log.immune(.{ foe_ident, .OHKO });
            return null;
        }
        // This can overflow after adjustDamage, but will still be sufficient to OHKO
        state.last_damage = 65535;
    } else {
        // GLITCH: HandleSelfConfusionDamage overwrites MovePower=40 without restoring it, and
        // subsequent Rage turns skip GetCurrentMove, keeping Rage at 40 BP instead of 20 BP
        var dmg_move = move;
        if (side.active.volatiles.Rage and state.lastMove(player).overwritten) {
            dmg_move.bp = 40;
        }
        if (!calcDamage(state, teams, player, player.foe(), dmg_move, crit, options)) {
            try options.chance.commit(player, .err);
            return .Error;
        }
    }
    const effectiveness = if (glitch) Effectiveness.neutral else adjustDamage(state, player);
    try randomizeDamage(state, player, options);

    const zero = state.last_damage == 0;
    const hit_result = try moveHit(state, player, move, true, options);
    assert(hit_result != .mist);

    if (hit_result != .hit or zero) {
        if (effectiveness == 0 or hit_result == .immune) {
            try log.immune(.{ foe_ident, .None });
            if (move.effect == .Binding) {
                // Rather obnoxiously, the cartridge sets the Binding volatile in canMove and
                // then simply clears it later on if the move happens to miss in moveHit.
                // However, moveHit can return .hit and we'll still end up in the outer miss
                // handling block because attacking into an immune Pokemon does zero damage
                // (considered missing)
                assert(zero);
                // Thus we still need to actually save the hit result (but not the crit roll).
                // Using .miss for this commit would accomplish what we want, but is somewhat
                // misleading as its entirely possible the move actually did hit (and the target
                // is now trapped) so we use the .binding value instead which is effectively
                // identical, just doesn't claim to know about the actual results of the hit
                // roll)
                try options.chance.commit(player, .binding);
            } else {
                // The .glitch option allows for conditionally committing if we are in a
                // division-by-zero freeze alternative timeline scenario
                try options.chance.commit(player, .glitch);
            }
        } else {
            try options.chance.commit(player, if (hit_result == .hit) .hit else .miss);
            try log.lastmiss(.{});
            try log.miss(.{state.active(player)});
        }
        try missSideEffects(state, teams, player, move, false, options);
        return null;
    }
    if (pkmn.options.desyncs and glitch) {
        // Glitch Move 0x00 hit on the local device (or both hit -> 102 BP vs OHKO)
        state.last_damage = 0;
        try options.chance.commit(player, .miss);
        return .Error;
    }
    try options.chance.commit(player, .hit);
    assert(state.last_damage > 0);
    assert(effectiveness != 0);

    const nullified = try applyHits(state, teams, player, move, crit, effectiveness, options);

    // Substitute being broken nullifies the move's effect completely so even
    // if an effect was intended to "always happen" it will still get skipped
    if (nullified) return null;

    // On the cartridge, AlwaysHappenSideEffects runs inside the hit loop after each hit (before
    // checking faint). Multi-hit setup runs inside applyHits so hit-1 Substitute breaks skip it
    // while later breaks complete the remaining hits; all other AlwaysHappenSideEffects only occur
    // on single-hit moves and run here.
    if (move.effect.alwaysHappens()) try alwaysHappens(state, teams, player, move, options);

    if (foe.stored().hp == 0) return null;

    // On the cartridge Rage is not considered to be "special" and thus gets executed for a second
    // time here (after being executed in the "always happens" block above) but that doesn't matter
    // since its idempotent (on the cartridge, but not in the implementation below)
    if (!move.effect.isSpecial()) try moveEffect(state, teams, player, move, options);

    return null;
}

fn doShowdownDamage(
    state: anytype,
    teams: *const Teams,
    player: Player,
    move: Move.Data,
    glitch: bool,
    options: anytype,
) !?Result {
    var log = options.log;
    const side = state.side(player);
    const foe = state.foe(player);
    const foe_ident = state.active(player.foe());

    // Pokémon Showdown checks invulnerability, type immunity, and OHKO speed before accuracy
    var immune = false;
    const outcome: enum { hit, miss, invulnerable, immune, ohko } = outcome: {
        if (foe.active.volatiles.Invulnerable and move.effect != .Swift) {
            break :outcome .invulnerable;
        }
        immune = !glitch and foe.active.types.immune(move.type);
        if (immune and move.effect != .Binding) break :outcome .immune;
        if (move.effect == .OHKO and side.active.stats.spe < foe.active.stats.spe) {
            break :outcome .ohko;
        }
        if (move.effect == .Swift) break :outcome .hit;
        break :outcome switch (try moveHit(state, player, move, true, options)) {
            .hit => .hit,
            .miss => .miss,
            .immune => .immune,
            .mist => unreachable,
        };
    };

    if (outcome != .hit) {
        @branchHint(.unlikely);
        switch (outcome) {
            .ohko => try log.immune(.{ foe_ident, .OHKO }),
            .immune => try log.immune(.{ foe_ident, .None }),
            .miss, .invulnerable => {
                try log.lastmiss(.{});
                try log.miss(.{state.active(player)});
            },
            .hit => unreachable,
        }
        try missSideEffects(state, teams, player, move, outcome == .miss, options);
        return null;
    }

    if (immune) {
        assert(move.effect == .Binding);
        // This should be handled much earlier but Pokémon Showdown does it here... ¯\_(ツ)_/¯
        try Effects.binding(state, player, options);
        assert(state.last_damage == 0 and foe.stored().hp > 0);
        // Pokémon Showdown logs |-damage| here instead of |-immune| because logic...
        if (foe.active.volatiles.Substitute) {
            try log.activate(.{ foe_ident, .Substitute });
        } else {
            const foe_set = teams.get(player.foe()).stored(foe);
            try log.damage(.{ foe_ident, foe.stored(), foe_set, .None });
            try buildRage(state, teams, player.foe(), options);
        }
        return null;
    }

    // Pokémon Showdown rolls multi-hit count before critical hit and damage calculation
    if (move.effect.isMulti()) try Effects.multiHit(state, player, move, options);

    const crit = move.effect != .OHKO and try checkCriticalHit(state, teams, player, move, options);

    var effectiveness = Effectiveness.neutral;
    // Disassembly does a check to allow 0 BP MultiHit moves but this isn't possible in practice
    assert(move.effect != .MultiHit or move.bp > 0);
    if (move.effect == .OHKO) {
        state.last_damage = 65535;
    } else {
        const ok = calcDamage(state, teams, player, player.foe(), move, crit, options);
        assert(ok);
        if (!glitch) effectiveness = adjustDamage(state, player);
        try randomizeDamage(state, player, options);
    }

    const nullified = try applyHits(state, teams, player, move, crit, effectiveness, options);

    // This should be handled much earlier but Pokémon Showdown does it here... ¯\_(ツ)_/¯
    if (move.effect == .Binding) try Effects.binding(state, player, options);

    // Substitute being broken nullifies the move's effect completely so even
    // if an effect was intended to "always happen" it will still get skipped
    if (nullified) return null;

    if (move.effect.alwaysHappens()) try alwaysHappens(state, teams, player, move, options);

    if (foe.stored().hp == 0) return null;

    // Pokémon Showdown builds Rage at the wrong time for non-MultiHit, non-Explode moves
    if (move.effect != .Explode and !move.effect.isMulti() and !foe.active.volatiles.Substitute) {
        try buildRage(state, teams, player.foe(), options);
    }

    // Pokémon Showdown handles Twineedle's secondary effect in applyHits before |-hitcount|
    if (!move.effect.isSpecial() and move.effect != .Twineedle) {
        try moveEffect(state, teams, player, move, options);
    }

    return null;
}

fn missSideEffects(
    state: anytype,
    teams: *const Teams,
    player: Player,
    move: Move.Data,
    accuracy_miss: bool,
    options: anytype,
) !void {
    if (move.effect == .JumpKick) {
        // Recoil is supposed to be damage/8 but damage will always be 0 here
        assert(state.last_damage == 0);
        state.last_damage = 1;
        _ = try applyDamage(state, teams, player, player.foe(), .None, options);
    } else if (move.effect == .Explode) {
        // Pokémon Showdown skips user fainting on 1/256 accuracy miss if target.subFainted is set
        if (!showdown or !accuracy_miss or !state.foe(player).stored().sub_fainted) {
            try Effects.explode(state, player);
        }
        try buildRage(state, teams, player.foe(), options);
    }
}

fn applyHits(
    state: anytype,
    teams: *const Teams,
    player: Player,
    move: Move.Data,
    crit: bool,
    effectiveness: u16,
    options: anytype,
) !bool {
    var log = options.log;
    const side = state.side(player);
    const foe = state.foe(player);
    const foe_ident = state.active(player.foe());

    // Pokémon Showdown only builds Rage for Disable/Explosion (hit/miss) when attacking into a sub
    const sub = showdown and foe.active.volatiles.Substitute;

    assert(showdown or !side.active.volatiles.MultiHit);
    var hits: usize = if (showdown and side.active.volatiles.MultiHit)
        side.active.volatiles.attacks
    else
        1;
    var nullified = false;
    var hit: usize = 0;
    while (hit < hits) {
        if (hit == 0) {
            if (crit) try log.crit(.{foe_ident});
            if (effectiveness > Effectiveness.neutral) {
                try log.supereffective(.{foe_ident});
            } else if (effectiveness < Effectiveness.neutral) {
                try log.resisted(.{foe_ident});
            }
        }
        const broke = try applyDamage(state, teams, player.foe(), player.foe(), .None, options);
        nullified = nullified or broke;
        if (hit == 0 and move.effect == .OHKO) try log.ohko(.{});
        hit += 1;

        // On cartridge, TwoToFiveAttacksEffect runs in AlwaysHappenSideEffects after hit 1
        // (before checking faint), so breaking Substitute on hit 1 zeroes MoveEffect and skips it
        // while breaking on hit 2+ leaves MultiHit set. Showdown sets MultiHit up before damage.
        if (!showdown and hit == 1 and !broke and move.effect.isMulti()) {
            try Effects.multiHit(state, player, move, options);
            hits = side.active.volatiles.attacks;
        }

        if (foe.stored().hp == 0) break;
        if (!showdown or move.effect == .Explode or (move.effect.isMulti() and !sub)) {
            try buildRage(state, teams, player.foe(), options);
        }
        // Pokémon Showdown ends a multi-hit attack whenever target.subFainted is set
        if (showdown and foe.stored().sub_fainted) break;
    }

    if (side.active.volatiles.MultiHit) {
        side.active.volatiles.MultiHit = false;
        assert((showdown and foe.stored().sub_fainted) or foe.stored().hp == 0 or
            side.active.volatiles.attacks == hit);
        side.active.volatiles.attacks = 0;
        // Pokémon Showdown incorrectly emits |-status| before |-hitcount| for Twineedle,
        // and skips it when target.subFainted ended the attack before the final rolled hit
        if (showdown and move.effect == .Twineedle and !foe.stored().sub_fainted and
            foe.stored().hp > 0)
        {
            try Effects.poison(state, player, Move.get(.PoisonSting), options);
        }
        try log.hitcount(.{ foe_ident, @as(u4, @intCast(hit)) });
    }

    return nullified;
}

fn doStatusMove(
    state: anytype,
    teams: *const Teams,
    player: Player,
    move: Move.Data,
    options: anytype,
) !?Result {
    assert(move.bp == 0);

    if (showdown and move.target != .Self) {
        switch (try moveHit(state, player, move, false, options)) {
            .hit => {},
            .mist => {
                @branchHint(.unlikely);
                const foe_ident = state.active(player.foe());
                if (!state.foe(player).active.volatiles.Substitute) {
                    try options.log.activate(.{ foe_ident, .Mist });
                }
                try options.log.fail(.{ foe_ident, .None });
                return null;
            },
            .miss => {
                @branchHint(.unlikely);
                try options.log.lastmiss(.{});
                try options.log.miss(.{state.active(player)});
                if (move.effect == .Disable) try buildRage(state, teams, player.foe(), options);
                return null;
            },
            .immune => unreachable,
        }
    }

    if (move.effect.onEnd()) {
        try onEnd(state, teams, player, move, options);
        return null;
    }

    assert(move.effect == .Disable);
    if (!showdown) {
        try buildRage(state, teams, player.foe(), options);
        return Effects.disable(state, player, move, options);
    } else {
        const result = try Effects.disable(state, player, move, options);
        try buildRage(state, teams, player.foe(), options);
        return result;
    }
}

fn checkCriticalHit(
    state: anytype,
    teams: *const Teams,
    player: Player,
    move: Move.Data,
    options: anytype,
) !bool {
    assert(move.bp > 0);
    const side = state.side(player);

    // Pokémon Showdown erroneously uses the untransformed species' base speed after Transform
    const species = if (showdown) teams.get(player).stored(side).species else side.active.species;
    var rate: u16 = Species.chance(species);
    // GLITCH: Focus Energy reduces critical hit rate instead of increasing it
    rate = if (side.active.volatiles.FocusEnergy) rate / 2 else @min(rate * 2, 255);
    rate = if (move.effect == .HighCritical) @min(rate * 4, 255) else rate / 2;

    const spurious = !showdown and (move.target == .Depends or move.effect == .OHKO);
    return Rolls.criticalHit(state, player, @intCast(rate), spurious, options);
}

fn calcDamage(
    state: anytype,
    teams: *const Teams,
    player: Player,
    target_player: Player,
    m: ?Move.Data,
    crit: bool,
    options: anytype,
) bool {
    // Confusion (indicated when m == null) just needs a 40 BP physical move
    const cfz = m == null;
    const move = m orelse Move.get(.Pound);
    assert(move.bp != 0);

    const side = state.side(player);
    const team = teams.get(player);
    const target = state.side(target_player);
    const target_team = teams.get(target_player);

    const special = move.type.special();

    var atk = attack(side, team, crit, special);
    var def = defense(target, target_team, crit, special, cfz);

    // Pokémon Showdown erroneously skips this for confusion's self-hit damage, but the
    // intermediate product still fits easily in u32 because confusion is only 40 BP (even with
    // stat boosts or stat-down overflow raising attack above 999)
    if ((!showdown or !cfz) and (atk > 255 or def > 255)) {
        // GLITCH: GetDamageVarsFor*Attack checks `hl == 0` before truncating `l` to 8 bits, so
        // stats in 1024..1027 wrap to 0 on cartridge (Pokémon Showdown clamps after truncating)
        atk = if (showdown) @max((atk / 4) & 255, 1) else @max(atk / 4, 1) & 255;
        // GLITCH: not adjusted to be a min of 1 on cartridge (can lead to division-by-zero freeze)
        def = @max((def / 4) & 255, if (!pkmn.options.desyncs) 1 else 0);
    }

    const lvl: u32 = team.stored(side).level *% @as(u8, if (crit) 2 else 1);

    def = if (move.effect == .Explode) @max(def / 2, 1) else def;

    if (def == 0) return false;

    var d: u32 = (lvl * 2 / 5) + 2;
    d *%= @as(u32, move.bp);
    d *%= atk;
    d /= def;
    d /= 50;
    d = @min(997, d);
    d += 2;

    // Whether or not a critical hit occurred can change whether a division-by-zero freeze is
    // encountered so we need to make sure that in the event of a miss we commit the status of the
    // crit roll. The alternative to doing this extra work is to *always* commit the crit roll but
    // that results in counter intuitive probabilities in the common case
    if (pkmn.options.chance and pkmn.options.desyncs and move.effect != .Explode) {
        atk = attack(side, team, !crit, special);
        def = defense(target, target_team, !crit, special, false);
        if ((atk > 255 or def > 255) and (def / 4) & 255 == 0) options.chance.glitch();
    }

    state.last_damage = @intCast(d);

    return true;
}

fn attack(side: *const Side, team: *const Team, crit: bool, special: bool) u32 {
    return if (crit)
        if (special) team.stored(side).stats.spc else team.stored(side).stats.atk
    else if (special) side.active.stats.spc else side.active.stats.atk;
}

fn defense(target: *const Side, team: *const Team, crit: bool, special: bool, cfz: bool) u32 {
    return if (crit)
        if (special) team.stored(target).stats.spc else team.stored(target).stats.def
    else
    // GLITCH: not capped to MAX_STAT_VALUE, can be 999 * 2 = 1998
    if (special)
        target.active.stats.spc *
            @as(u2, if (target.active.volatiles.LightScreen) 2 else 1)
    else
        // Pokémon Showdown doesn't apply the opponent's Reflect to confusion's self-hit
        target.active.stats.def *
            @as(u2, if ((!showdown or !cfz) and target.active.volatiles.Reflect) 2 else 1);
}

fn adjustDamage(state: anytype, player: Player) u16 {
    const side = state.side(player);
    const foe = state.foe(player);
    const types = foe.active.types;
    const move = Move.get(side.last_selected_move);

    var d = state.last_damage;
    if (side.active.types.includes(move.type)) d +%= d / 2;

    const neutral = @backingInt(Effectiveness.Neutral);
    const eff1: u16 = @backingInt(move.type.effectiveness(types.type1));
    const eff2: u16 = @backingInt(move.type.effectiveness(types.type2));

    // Type effectiveness matchup precedence only matters with (NVE, SE)
    if (!showdown and (eff1 + eff2) == Effectiveness.mismatch and
        Type.precedence(move.type, types.type1) > Type.precedence(move.type, types.type2))
    {
        assert(eff2 != neutral);
        d = @truncate(@as(u32, d) * eff2 / 10);
        assert(types.type1 != types.type2);
        assert(eff1 != neutral);
        d = @truncate(@as(u32, d) * eff1 / 10);
    } else {
        if (eff1 != neutral) d = @truncate(@as(u32, d) * eff1 / 10);
        if (types.type1 != types.type2 and eff2 != neutral) {
            d = @truncate(@as(u32, d) * eff2 / 10);
        }
    }

    state.last_damage = d;
    return if (types.type1 == types.type2) eff1 * neutral else eff1 * eff2;
}

fn randomizeDamage(state: anytype, player: Player, options: anytype) !void {
    if (state.last_damage <= 1) return;
    const random = try Rolls.damage(state, player, options);
    options.calc.base(player.foe(), state.last_damage);
    state.last_damage = @intCast(@as(u32, state.last_damage) *% random / 255);
    options.calc.final(player.foe(), state.last_damage);
}

fn specialDamage(
    state: anytype,
    teams: *const Teams,
    player: Player,
    move: Move.Data,
    options: anytype,
) !?Result {
    const side = state.side(player);
    const foe = state.foe(player);

    if (!try checkHit(state, player, move, options)) return null;

    state.last_damage = switch (side.last_selected_move) {
        .SuperFang => @max(foe.stored().hp / 2, 1),
        .SeismicToss, .NightShade => teams.get(player).stored(side).level,
        .SonicBoom => 20,
        .DragonRage => 40,
        // GLITCH: if power = 0 then a desync occurs (mod rolls [1, max) and fails when max <= 1)
        .Psywave => power: {
            const max: u8 = @truncate(@as(u16, teams.get(player).stored(side).level) * 3 / 2);
            // GLITCH: Psywave infinite glitch loop
            if (max <= 1) return if (!pkmn.options.desyncs) null else .Error;
            break :power try Rolls.psywave(state, player, max, options);
        },
        else => unreachable,
    };

    if (state.last_damage == 0) {
        assert(pkmn.options.desyncs);
        return .Error;
    }

    const sub = showdown and foe.active.volatiles.Substitute;
    _ = try applyDamage(state, teams, player.foe(), player.foe(), .None, options);
    if (state.foe(player).stored().hp > 0 and !sub) {
        try buildRage(state, teams, player.foe(), options);
    }

    return null;
}

fn counterDamage(
    state: anytype,
    teams: *const Teams,
    player: Player,
    move: Move.Data,
    options: anytype,
) !?Result {
    @branchHint(.cold);
    const foe = state.foe(player);

    if (showdown) {
        if (!try checkHit(state, player, move, options)) return null;
    } else {
        // Cartridge rolls for crit on all >0 BP moves (even Counter: HandleCounterMove doesn't
        // clear wCriticalHitOrOHKO so PrintCriticalOHKOText still fires, without changing damage)
        _ = try checkCriticalHit(state, teams, player, move, options);
    }

    if (state.last_damage == 0) {
        try options.log.fail(.{ state.active(player), .None });
        return null;
    }

    const foe_last = state.lastMove(player.foe());
    const used = !foe_last.counter and foe_last.counterable;

    if (!pkmn.options.desyncs) {
        if (!used) {
            try options.log.fail(.{ state.active(player), .None });
            return null;
        }
    } else {
        const selected = foe.last_selected_move != .Counter and
            selectedMoveCounterable(foe, foe_last);

        if (!used and !selected) {
            try options.log.fail(.{ state.active(player), .None });
            return null;
        }

        // GLITCH: Counter desync
        if (!used or !selected) return .Error;
    }

    state.last_damage *|= 2;

    // Pokémon Showdown calls moveHit before Counter
    if (!showdown and !try checkHit(state, player, move, options)) return null;

    const sub = showdown and foe.active.volatiles.Substitute;
    _ = try applyDamage(state, teams, player.foe(), player.foe(), .None, options);
    if (state.foe(player).stored().hp > 0 and !sub) {
        try buildRage(state, teams, player.foe(), options);
    }
    return null;
}

fn applyDamage(
    state: anytype,
    teams: *const Teams,
    target_player: Player,
    sub_player: Player,
    reason: Damage,
    options: anytype,
) !bool {
    assert(showdown or state.last_damage != 0);

    var target = state.side(target_player);
    // GLITCH: Substitute + Confusion glitch
    // We check if the target has a Substitute but then apply damage to the "sub player" which
    // isn't guaranteed to be the same (e.g. crash or confusion damage) or to even have a Substitute
    if (target.active.volatiles.Substitute) {
        var subbed = state.side(sub_player);
        if (!subbed.active.volatiles.Substitute) return false;
        if (state.last_damage >= subbed.active.volatiles.substitute) {
            subbed.active.volatiles.substitute = 0;
            subbed.active.volatiles.Substitute = false;
            if (showdown) subbed.stored().sub_fainted = true;
            // state.last_damage is not updated with the amount of HP the Substitute had
            try options.log.end(.{ state.active(sub_player), .Substitute });
            if (reason != .Confusion and
                (showdown or !state.foe(target_player).active.volatiles.MultiHit))
            {
                options.calc.capped(sub_player);
            }
            return true;
        } else {
            // Safe to truncate since less than subbed.volatiles.substitute which is a u8
            subbed.active.volatiles.substitute -= @intCast(state.last_damage);
            try options.log.activate(.{ state.active(sub_player), .Substitute });
            return false;
        }
    }

    const stored = target.stored();
    const set = teams.get(target_player).stored(target);
    state.last_damage = @min(state.last_damage, stored.hp);
    stored.hp -= state.last_damage;
    try options.log.damage(.{ state.active(target_player), stored, set, reason });
    return false;
}

fn mirrorMove(
    state: anytype,
    teams: *const Teams,
    player: Player,
    mslot: u4,
    auto: bool,
    residual: *bool,
    options: anytype,
) !CanMove {
    @branchHint(.cold);
    const side = state.side(player);
    const foe = state.foe(player);

    // MirrorMoveCopyMove writes wEnemyUsedMove into wPlayerSelectedMove before checking for
    // failure, whereas Pokémon Showdown returns early before updating lastSelectedMove
    if (!showdown) setSelectedMove(state, player, foe.last_used_move);

    if (foe.last_used_move == .None or foe.last_used_move == .MirrorMove) {
        try options.log.fail(.{ state.active(player), .None });
        return .done;
    }

    if (showdown) setSelectedMove(state, player, foe.last_used_move);
    incrementPP(state, teams.get(player).stored(side), player, mslot, options);

    return canMove(state, teams, player, mslot, auto, false, .MirrorMove, residual, options);
}

fn metronome(
    state: anytype,
    teams: *const Teams,
    player: Player,
    mslot: u4,
    auto: bool,
    residual: *bool,
    options: anytype,
) !CanMove {
    @branchHint(.cold);
    const side = state.side(player);

    setSelectedMove(state, player, try Rolls.metronome(state, player, options));
    incrementPP(state, teams.get(player).stored(side), player, mslot, options);

    return canMove(state, teams, player, mslot, auto, false, .Metronome, residual, options);
}

const Hit = enum(u8) { hit, miss, immune, mist };

fn checkHit(state: anytype, player: Player, move: Move.Data, options: anytype) !bool {
    switch (try moveHit(state, player, move, false, options)) {
        .hit => {
            if (!showdown) try options.chance.commit(player, .hit);
            return true;
        },
        .mist => {
            assert(!showdown);
            const foe_ident = state.active(player.foe());
            try options.log.activate(.{ foe_ident, .Mist });
            try options.log.fail(.{ foe_ident, .None });
        },
        .miss => {
            try options.log.lastmiss(.{});
            try options.log.miss(.{state.active(player)});
        },
        .immune => unreachable,
    }

    if (!showdown) try options.chance.commit(player, .miss);
    return false;
}

// Parameterized on comptime `damage` (true from doCartridgeDamage / doShowdownDamage, false from
// doStatusMove / checkHit) so damage-only checks (Swift, DreamEater, Rage/Thrashing) and
// status-only checks (Sleep + Recharging, Mist + isStatDown, plus Showdown's Invulnerable check
// already performed in doShowdownDamage) are elided at comptime and moveHit inlines cleanly into
// executeMove without duplicating MoveHitTest
fn moveHit(
    state: anytype,
    player: Player,
    move: Move.Data,
    comptime damage: bool,
    options: anytype,
) !Hit {
    var side = state.side(player);
    const foe = state.foe(player);

    const result: Hit = result: {
        assert(!side.active.volatiles.Bide);

        // Invulnerability trumps everything on Pokémon Showdown (checked in doShowdownDamage)
        if (showdown and !damage and foe.active.volatiles.Invulnerable) break :result .miss;
        if (damage and move.effect == .DreamEater and (!Status.is(foe.stored().status, .SLP) or
            (showdown and foe.active.volatiles.Substitute)))
        {
            if (showdown) return .immune;
            break :result .immune;
        }
        if (!showdown) {
            if (damage and move.effect == .Swift) return .hit;
            if (foe.active.volatiles.Invulnerable) break :result .miss;
        }

        // Hyper Beam + Sleep glitch needs to be special cased here due to control flow differences
        if (showdown and !damage and move.effect == .Sleep and foe.active.volatiles.Recharging) {
            return .hit;
        }

        // Conversion / Haze / Light Screen / Reflect qualify but do not call moveHit
        var mist = false;
        if (!damage and foe.active.volatiles.Mist and move.effect.isStatDown()) {
            if (!showdown) break :result .mist;
            mist = true;
        }

        // GLITCH: Thrash / Petal Dance / Rage get their accuracy overwritten on subsequent hits
        const acc = side.active.volatiles.state;
        var overwrite = damage and (move.effect == .Rage or move.effect == .Thrashing);
        const overwritten = overwrite and acc > 0;
        assert(!overwritten or (0 < acc and acc <= 255 and !side.active.volatiles.Bide));

        var accuracy: u32 = if (overwritten) acc else move.accuracy;
        var boost = BOOSTS[@as(u4, @intCast(@as(i8, side.active.boosts.accuracy()) + 6))];
        accuracy = (accuracy * boost) >> 16;
        boost = BOOSTS[@as(u4, @intCast(@as(i8, -foe.active.boosts.evasion()) + 6))];
        accuracy = (accuracy * boost) >> 16;
        accuracy = @min(255, @max(1, accuracy));

        // Pokémon Showdown only overwrites if the volatile is present
        if (showdown) overwrite = side.active.volatiles.Rage or side.active.volatiles.Thrashing;
        if (overwrite) side.active.volatiles.state = @intCast(accuracy);

        // GLITCH: max accuracy is 255 so 1/256 chance of miss
        if (try Rolls.hit(state, player, @intCast(accuracy), options)) {
            // Pokémon Showdown reports miss instead of fail when Mist-blocked moves 1/256 miss
            if (!showdown or !mist) {
                @branchHint(.likely);
                return .hit;
            }
            break :result .mist;
        }
        break :result .miss;
    };

    if (!showdown or damage or !foe.active.volatiles.Invulnerable) state.last_damage = 0;

    side.active.volatiles.Binding = false;
    options.chance.observe(.binding, player, .None);

    return result;
}

fn checkFaint(
    state: anytype,
    teams: *const Teams,
    player: Player,
    cap: bool,
    options: anytype,
) @TypeOf(options.log).Error!?Result {
    if (state.side(player).stored().hp > 0) return null;
    return handleFaint(state, teams, player, cap, options);
}

// Split out from checkFaint so its hp > 0 fast-path guard inlines into doTurn while faint
// resolution stays out-of-line
fn handleFaint(
    state: anytype,
    teams: *const Teams,
    player: Player,
    cap: bool,
    options: anytype,
) @TypeOf(options.log).Error!?Result {
    @branchHint(.cold);
    const side = state.side(player);
    const foe = state.foe(player);
    const foe_fainted = foe.stored().hp == 0;

    const player_out = findFirstAlive(side) == 0;
    const foe_out = foe_fainted and findFirstAlive(foe) == 0;
    const more = player_out or foe_out;

    if (try faint(state, teams, player, !(more or foe_fainted), cap, options)) |r| return r;
    if (foe_fainted) if (try faint(state, teams, player.foe(), !more, false, options)) |r| return r;

    assert(!side.active.volatiles.MultiHit);
    assert(!foe.active.volatiles.MultiHit);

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

    const foe_choice: Choice.Type = if (foe_fainted) .Switch else .Pass;
    if (player == .P1) return .{ .p1 = .Switch, .p2 = foe_choice };
    return .{ .p1 = foe_choice, .p2 = .Switch };
}

fn faint(
    state: anytype,
    teams: *const Teams,
    player: Player,
    done: bool,
    cap: bool,
    options: anytype,
) !?Result {
    @branchHint(.cold);
    var side = state.side(player);
    var foe = state.foe(player);
    assert(side.stored().hp == 0);

    var foe_volatiles = &foe.active.volatiles;
    assert(!foe_volatiles.MultiHit);
    if (!showdown and foe_volatiles.Bide) {
        assert(!foe_volatiles.Thrashing and !foe_volatiles.Rage);
        foe_volatiles.state = foe_volatiles.state & 255;
        if (pkmn.options.desyncs and foe_volatiles.state != 0) return .Error;
    }

    // Clearing these is not strictly necessary as provided the battle hasn't ended the side that
    // just fainted will need to switch in a replacement and all of this gets cleared in switchIn
    // anyway. However, we would like to ensure the battle state presented to the players at each
    // decision point is consistent so we avoid "optimizing" this out
    // (we do always need to clear status though for Pokémon Showdown's Sleep/Freeze Clause Mod)
    side.active.disabled = .None;
    side.active.volatiles = .{};
    side.last_used_move = .None;
    foe.last_used_move = .None;
    const status = side.stored().status;

    side.stored().status = 0;
    // This shouldn't matter, but Pokémon Showdown decides double switching priority based on speed,
    // and resets a Pokémon's stats when it faints... only it still factors in paralysis -_-
    if (showdown) {
        const spe = teams.get(player).stored(side).stats.spe;
        side.active.stats.spe = if (Status.is(status, .PAR)) @max(spe / 4, 1) else spe;
    }

    try options.log.faint(.{ state.active(player), done });
    // We can only safely set capped if the faint occured as the direct result of an opponent's
    // move (as opposed to due to residual damage, recoil, Explosion, etc)
    if (cap) options.calc.capped(player);
    return null;
}

fn handleResidual(state: anytype, teams: *const Teams, player: Player, options: anytype) !void {
    const side = state.side(player);
    const status = side.stored().status;
    if (!Status.is(status, .BRN) and !Status.is(status, .PSN) and
        !side.active.volatiles.LeechSeed) return;
    return applyResidual(state, teams, player, options);
}

// Split out from handleResidual so its BRN/PSN/LeechSeed guard inlines into doTurn while the
// residual damage body stays out-of-line
fn applyResidual(state: anytype, teams: *const Teams, player: Player, options: anytype) !void {
    @branchHint(.cold);
    var side = state.side(player);
    var stored = side.stored();
    const set = teams.get(player).stored(side);
    const ident = state.active(player);
    var volatiles = &side.active.volatiles;
    // Toxic counter can reach 32 on a lethal PSN/BRN + Leech Seed turn (at maxhp == 31) before
    // faint() clears volatiles; track locally in u8 so Leech Seed heals the full 32 HP without
    // overflowing the 5-bit Volatiles.toxic field.
    var toxic: u8 = volatiles.toxic;

    const brn = Status.is(stored.status, .BRN);
    if (brn or Status.is(stored.status, .PSN)) {
        var damage = @max(set.stats.hp / 16, 1);
        if (volatiles.Toxic) {
            toxic += 1;
            volatiles.toxic +|= 1;
            damage *= toxic;
        }
        damage = @min(damage, stored.hp);

        if (!showdown or damage > 0) {
            stored.hp -= damage;
            // Pokémon Showdown uses damage [of] here but its not relevant in Generation I
            try options.log.damage(.{
                ident,
                stored,
                set,
                if (brn) Damage.Burn else Damage.Poison,
            });
        }
    }

    if (volatiles.LeechSeed) {
        var foe = state.foe(player);
        var foe_stored = foe.stored();
        const foe_set = teams.get(player.foe()).stored(foe);
        const foe_ident = state.active(player.foe());

        if (foe_stored.hp == 0) {
            assert(showdown);
            return;
        }

        var damage = @max(set.stats.hp / 16, 1);

        // GLITCH: Leech Seed + Toxic glitch
        if (volatiles.Toxic) {
            toxic += 1;
            volatiles.toxic +|= 1;
            damage *= toxic;
        }

        const amount = @min(damage, stored.hp);
        stored.hp -= amount;

        // As above, Pokémon Showdown uses damage [of] but its not relevant
        if (!showdown or amount > 0) try options.log.damage(.{ ident, stored, set, .LeechSeed });

        const before = foe_stored.hp;
        // Uncapped damage is added back to the foe
        foe_stored.hp = @min(foe_stored.hp + damage, foe_set.stats.hp);
        // Pokémon Showdown uses the less specific heal here instead of drain... because reasons?
        if (foe_stored.hp > before) {
            try options.log.heal(.{ foe_ident, foe_stored, foe_set, .Silent });
        }
    }
}

fn endTurn(
    state: anytype,
    teams: *const Teams,
    options: anytype,
) @TypeOf(options.log).Error!Result {
    assert(!state.side(.P1).active.volatiles.MultiHit);
    assert(!state.side(.P2).active.volatiles.MultiHit);

    state.turn += 1;

    if (pkmn.options.mod and pkmn.options.ebc and checkEBC(state, teams)) {
        @branchHint(.cold);
        try options.log.tie(.{});
        return .Tie;
    }

    if (pkmn.options.mod and state.turn > 1000) {
        @branchHint(.cold);
        try options.log.tie(.{});
        return .Tie;
    } else if (state.turn >= 65535) {
        @branchHint(.cold);
        return .Error;
    }

    try options.log.turn(.{state.turn});

    return .Default;
}

fn checkEBC(state: anytype, teams: *const Teams) bool {
    const p1 = state.side(.P1);
    const id = p1.order[0];
    if (id != 0) {
        const pokemon = &p1.pokemon[id - 1];
        const m = p1.active.moves[0];
        if (pokemon.hp > 0 and !Status.is(pokemon.status, .FRZ) and
            m.id != .None and m.id != .Transform and PP.value(m.pp) != 0)
        {
            return false;
        }
    }
    return checkEBCSlow(state, teams);
}

// Split out from checkEBC so the common fast path (P1 active alive, unfrozen, non-Transform move
// with PP > 0) inlines into endTurn/update while the full party scan stays out-of-line
fn checkEBCSlow(state: anytype, teams: *const Teams) bool {
    @branchHint(.cold);
    for (&state.sides, 0..) |*side, i| {
        const player: Player = @fromBackingInt(@intCast(i));
        const team = teams.get(player);
        const foe = state.foe(player);
        const foe_team = teams.get(player.foe());
        for (&side.order, 0..) |id, j| {
            if (id == 0) break;
            const pokemon = &side.pokemon[id - 1];
            if (pokemon.hp == 0 or Status.is(pokemon.status, .FRZ)) continue;
            const set = &team.sets[id - 1];

            const transform = transform: {
                if (j == 0) {
                    for (side.active.moves) |m| {
                        if (m.id == .None) break :transform true;
                        if (m.id != .Transform) break :transform false;
                    }
                } else {
                    for (set.moves) |m| {
                        if (m == .None) break :transform true;
                        if (m != .Transform) break :transform false;
                    }
                }
                break :transform true;
            };
            if (transform and foe_transform: {
                for (&foe.order, 0..) |fid, k| {
                    if (fid == 0) break;
                    if (foe.pokemon[fid - 1].hp == 0) continue;
                    if (k == 0) {
                        for (foe.active.moves) |m| {
                            if (m.id == .None) break;
                            if (m.id != .Transform) break :foe_transform false;
                        }
                    } else {
                        for (foe_team.sets[fid - 1].moves) |m| {
                            if (m == .None) break;
                            if (m != .Transform) break :foe_transform false;
                        }
                    }
                }
                break :foe_transform true;
            }) continue;

            const no_pp = no_pp: {
                if (j == 0) {
                    for (side.active.moves) |m| if (PP.value(m.pp) != 0) break :no_pp false;
                } else {
                    for (pokemon.pp) |pp| if (PP.value(pp) != 0) break :no_pp false;
                }
                break :no_pp true;
            };
            if (no_pp and foe_ghosts: {
                for (&foe.order, 0..) |fid, k| {
                    if (fid == 0) break;
                    if (foe.pokemon[fid - 1].hp == 0) continue;
                    const types = if (k == 0) foe.active.types else foe_team.sets[fid - 1].types;
                    if (!types.includes(.Ghost)) break :foe_ghosts false;
                }
                break :foe_ghosts true;
            }) continue;

            return false;
        }
    }

    return true;
}

fn disabled(side: *Side, perceived: Move, ident: ID, options: anytype) !?BeforeMove {
    if (side.active.disabled != .None) {
        assert(side.active.volatiles.disable_move != 0);
        const last = if (showdown and side.active.volatiles.Bide)
            .Bide
        else
            side.last_selected_move;
        const local = side.active.disabled == last;
        const remote = side.active.disabled == perceived;
        // On cartridge, CheckPlayerStatusConditions / CheckEnemyStatusConditions compare
        // DisabledMoveNumber against wPlayerSelectedMove on the local device and
        // wEnemySelectedMove (perceived) on the opponent's device
        if (pkmn.options.desyncs and local != remote) return .err;
        if (local) {
            side.active.volatiles.Charging = false;
            // Pokémon Showdown's disable onBeforeMove skips partialtrappinglock's onAfterMove,
            // so partiallytrapped expires at turn end and deletes partialtrappinglock
            if (showdown and side.active.volatiles.Binding) {
                side.active.volatiles.attacks = 0;
                options.chance.observe(.binding, ident.player, .None);
            }
            try options.log.cant(.{ ident, .Disable, last });
            return .done;
        }
    }
    return null;
}

fn buildRage(state: anytype, teams: *const Teams, who: Player, options: anytype) !void {
    const side = state.side(who);
    if (side.active.volatiles.Rage and side.active.boosts.atk() < 6) {
        return applyRageBoost(state, teams, who, options);
    }
}

// Split out from buildRage so the Rage/boost guard inlines into executeMove while the boost call
// stays out-of-line
fn applyRageBoost(state: anytype, teams: *const Teams, who: Player, options: anytype) !void {
    @branchHint(.cold);
    return Effects.boost(state, teams, who, Move.get(.Rage), options);
}

fn onBegin(
    state: anytype,
    teams: *const Teams,
    player: Player,
    move: Move.Data,
    mslot: u8,
    residual: *bool,
    options: anytype,
) !?Result {
    switch (move.effect) {
        .Confusion => try Effects.confusion(state, player, move, options),
        .Conversion => try Effects.conversion(state, player, options),
        .FocusEnergy => try Effects.focusEnergy(state, player, options),
        .Haze => try Effects.haze(state, teams, player, options),
        .Heal => try Effects.heal(state, teams, player, options),
        .LeechSeed => try Effects.leechSeed(state, player, move, options),
        .LightScreen => try Effects.lightScreen(state, player, options),
        .Mimic => try Effects.mimic(state, player, move, mslot, options),
        .Mist => try Effects.mist(state, player, options),
        .Paralyze => try Effects.paralyze(state, player, move, options),
        .Poison => try Effects.poison(state, player, move, options),
        .Reflect => try Effects.reflect(state, player, options),
        .Splash => try Effects.splash(state, player, options),
        .Substitute => try Effects.substitute(state, teams, player, residual, options),
        .SwitchAndTeleport => try Effects.switchAndTeleport(state, player, move, options),
        .Transform => return Effects.transform(state, player, options),
        else => unreachable,
    }
    return null;
}

fn onEnd(
    state: anytype,
    teams: *const Teams,
    player: Player,
    move: Move.Data,
    options: anytype,
) !void {
    return switch (move.effect) {
        .Bide => Effects.bide(state, player, options),
        // zig fmt: off
        .AttackUp1, .AttackUp2, .DefenseUp1, .DefenseUp2,
        .EvasionUp1, .SpecialUp1, .SpecialUp2, .SpeedUp2 =>
            Effects.boost(state, teams, player, move, options),
        .AccuracyDown1, .AttackDown1, .DefenseDown1, .DefenseDown2, .SpeedDown1 =>
            Effects.unboost(state, teams, player, move, options),
        // zig fmt: on
        .Sleep => Effects.sleep(state, player, move, options),
        else => unreachable,
    };
}

fn alwaysHappens(
    state: anytype,
    teams: *const Teams,
    player: Player,
    move: Move.Data,
    options: anytype,
) !void {
    return switch (move.effect) {
        .DrainHP, .DreamEater => Effects.drainHP(state, teams, player, options),
        .Explode => if (!showdown or !state.foe(player).stored().sub_fainted) {
            try Effects.explode(state, player);
        },
        .PayDay => Effects.payDay(state, player, options),
        .Rage => Effects.rage(state, player),
        .Recoil => Effects.recoil(state, teams, player, options),
        .JumpKick => {},
        else => unreachable,
    };
}

fn moveEffect(
    state: anytype,
    teams: *const Teams,
    player: Player,
    move: Move.Data,
    options: anytype,
) !void {
    switch (move.effect) {
        .BurnChance1, .BurnChance2 => try Effects.burnChance(state, player, move, options),
        .ConfusionChance => try Effects.confusion(state, player, move, options),
        .FlinchChance1, .FlinchChance2 => try Effects.flinchChance(state, player, move, options),
        .FreezeChance => try Effects.freezeChance(state, player, move, options),
        .HyperBeam => try Effects.hyperBeam(state, player, options),
        .MultiHit, .DoubleHit => unreachable,
        // Pokémon Showdown handles Twineedle's secondary effect in applyHits before |-hitcount|
        .Twineedle => {
            if (showdown) unreachable;
            try Effects.poison(state, player, Move.get(.PoisonSting), options);
        },
        .ParalyzeChance1, .ParalyzeChance2 => try Effects.paralyzeChance(
            state,
            player,
            move,
            options,
        ),
        .PoisonChance1, .PoisonChance2 => try Effects.poison(state, player, move, options),
        // zig fmt: off
        .AttackDownChance, .DefenseDownChance, .SpecialDownChance, .SpeedDownChance =>
            try Effects.unboost(state, teams, player, move, options),
        // zig fmt: on
        else => {},
    }
}

pub const Effects = struct {
    fn bide(state: anytype, player: Player, options: anytype) !void {
        @branchHint(.cold);
        var side = state.side(player);

        side.active.volatiles.Bide = true;
        assert(!side.active.volatiles.Thrashing and !side.active.volatiles.Rage);

        side.active.volatiles.state = 0;
        side.active.volatiles.attacks = Rolls.attackingDuration(state, player, options);
        options.chance.observe(.attacking, player, .started);

        try options.log.start(.{ state.active(player), .Bide });
    }

    fn burnChance(state: anytype, player: Player, move: Move.Data, options: anytype) !void {
        var foe = state.foe(player);
        var foe_stored = foe.stored();

        if (foe.active.volatiles.Substitute) return;

        if (Status.any(foe_stored.status)) {
            if (showdown and !foe.active.types.includes(move.type)) state.rng.advance(1);
            // GLITCH: Freeze top move selection desync can occur if thawed Pokémon is slower
            if (Status.is(foe_stored.status, .FRZ)) {
                assert(move.type == .Fire);
                try options.log.curestatus(.{
                    state.active(player.foe()),
                    foe_stored.status,
                    .Message,
                });
                foe_stored.status = 0;
            }
            return;
        }

        if (foe.active.types.includes(move.type)) return;
        if (!try Rolls.secondaryChance(state, player, move.effect == .BurnChance1, options)) {
            return;
        }

        foe_stored.status = Status.init(.BRN);
        foe.active.stats.atk = @max(foe.active.stats.atk / 2, 1);

        try options.log.status(.{ state.active(player.foe()), foe_stored.status, .None });
    }

    fn charge(state: anytype, player: Player, options: anytype) !void {
        @branchHint(.cold);
        var side = state.side(player);
        var volatiles = &side.active.volatiles;

        volatiles.Charging = true;
        const move = side.last_selected_move;
        if (move == .Fly or move == .Dig) volatiles.Invulnerable = true;
        try options.log.laststill(.{});
        try options.log.prepare(.{ state.active(player), move });
    }

    fn confusion(state: anytype, player: Player, move: Move.Data, options: anytype) !void {
        @branchHint(.cold);
        var foe = state.foe(player);
        const sub = foe.active.volatiles.Substitute;

        if (move.effect == .ConfusionChance) {
            if (!try Rolls.confusionChance(state, player, options)) return;
        } else {
            if (showdown) {
                if (!try checkHit(state, player, move, options)) return;
                if (sub) return options.log.fail(.{ state.active(player.foe()), .None });
            } else {
                if (sub) return options.log.fail(.{ state.active(player.foe()), .None });
                if (!try checkHit(state, player, move, options)) return;
            }
        }

        if (foe.active.volatiles.Confusion) {
            if (!showdown and move.effect == .Confusion) {
                try options.log.fail(.{ state.active(player.foe()), .None });
            }
            return;
        }
        foe.active.volatiles.Confusion = true;

        foe.active.volatiles.confusion = Rolls.confusionDuration(state, player, options);
        options.chance.observe(.confusion, player.foe(), .started);
        options.calc.confusion(player.foe());

        try options.log.start(.{ state.active(player.foe()), .Confusion });
    }

    fn conversion(state: anytype, player: Player, options: anytype) !void {
        @branchHint(.cold);
        const foe = state.foe(player);

        if (foe.active.volatiles.Invulnerable) {
            try options.log.lastmiss(.{});
            return options.log.miss(.{state.active(player)});
        }

        state.side(player).active.types = foe.active.types;
        return options.log.start(.{
            state.active(player),
            .TypeChange,
            foe.active.types,
            state.active(player.foe()),
        });
    }

    fn disable(state: anytype, player: Player, move: Move.Data, options: anytype) !?Result {
        @branchHint(.cold);
        var foe = state.foe(player);
        var volatiles = &foe.active.volatiles;
        const foe_ident = state.active(player.foe());
        const enemy_pp: ?*const [4]u8 =
            if (pkmn.options.desyncs) &state.desync(player.foe()).active_pp else null;

        // Pokémon Showdown checks hit/miss earlier in doMove, and checks PP (emitting |-fail|)
        // before silently returning if the target is already disabled
        if (!showdown) {
            if (!try checkHit(state, player, move, options)) return null;
            if (volatiles.disable_move != 0) {
                try options.log.fail(.{ foe_ident, .None });
                return null;
            }
        }

        // DisableEffect tests total PP with PP.MASK, then tests the rolled slot's raw PP byte
        // without PP.MASK (so PP Up bits or bit-6 carry make a 0-PP slot selectable on cartridge).
        var n: u4 = 0;
        var owner_n: u4 = 0;
        var enemy_n: u4 = 0;
        var owner_or: u8 = 0;
        var enemy_or: u8 = 0;
        for (foe.active.moves, 0..) |m, i| {
            owner_or |= m.pp;
            const owner_ok = m.pp != 0;
            const enemy_ok = if (enemy_pp) |epp| ok: {
                enemy_or |= epp[i];
                break :ok epp[i] != 0;
            } else owner_ok;
            if (m.id != .None) {
                if (owner_ok) owner_n += 1;
                if (enemy_ok) enemy_n += 1;
                if (owner_ok or enemy_ok) n += 1;
            }
        }
        const owner_any = PP.value(owner_or) != 0;
        const enemy_any = if (enemy_pp != null) PP.value(enemy_or) != 0 else owner_any;

        // GLITCH: ExecuteEnemyMove never decrements wEnemyMonPP (desyncing if devices disagree on
        // masked total PP), and Transform + Mirror Move / Metronome can leave PP > 0 only in empty
        // slots (softlocking DisableEffect's non-empty slot loop)
        if (pkmn.options.desyncs) {
            if (owner_any != enemy_any) return .Error;
            if (owner_any and (owner_n == 0 or enemy_n == 0)) return .Error;
        }

        // Technically this is still considered simply a "miss" on the cartridge,
        // but diverging from Pokémon Showdown here would mostly just be pedantic
        if (!owner_any or n == 0) {
            // DisableEffect rolls BattleRandom for a non-empty slot before checking total PP
            if (!showdown) {
                _ = try Rolls.moveSlot(state, player, &foe.active.moves, null, 0, true, options);
            }
            try options.log.fail(.{ foe_ident, .None });
            return null;
        }
        // Pokémon Showdown's addVolatile('disable') returns false without emitting |-fail|
        if (showdown and volatiles.disable_move != 0) return null;

        const slot = try Rolls.moveSlot(
            state,
            player,
            &foe.active.moves,
            enemy_pp,
            n,
            false,
            options,
        );
        // GLITCH: ExecuteEnemyMove never decrements wEnemyMonPP, so rolling a slot where one
        // device sees raw PP == 0 (re-rolling) and the other sees != 0 (disabling) desyncs
        if (enemy_pp) |epp| {
            if ((foe.active.moves[slot - 1].pp != 0) != (epp[slot - 1] != 0)) return .Error;
        }

        volatiles.disable_move = @intCast(slot);
        volatiles.disable_duration = Rolls.disableDuration(state, player, options);
        options.chance.observe(.disable, player.foe(), .started);

        const id = foe.active.move(volatiles.disable_move).id;
        foe.active.disabled = id;
        try options.log.start(.{ foe_ident, .Disable, id });
        return null;
    }

    fn drainHP(state: anytype, teams: *const Teams, player: Player, options: anytype) !void {
        const side = state.side(player);
        var stored = side.stored();
        const set = teams.get(player).stored(side);
        const ident = state.active(player);

        if (state.last_damage == 0) {
            assert(showdown);
            if (!state.foe(player).active.volatiles.Substitute) return;
        }

        const drain = @max(state.last_damage / 2, 1);
        state.last_damage = drain;

        if (stored.hp == set.stats.hp) return;
        stored.hp = @min(set.stats.hp, stored.hp + drain);

        try options.log.heal(.{ ident, stored, set, .Drain, state.active(player.foe()) });
    }

    fn explode(state: anytype, player: Player) !void {
        var side = state.side(player);
        var stored = side.stored();

        stored.hp = 0;
        // Pokémon Showdown sets the status to 0 on faint(), and we need to do the same to be able
        // to correctly implement Pokémon Showdown's dumb speed-based switch mechanics (and it
        // leaves Leech Seed active so AfterMoveSelf still heals the foe if the foe survived)
        if (!showdown) {
            stored.status = 0;
            side.active.volatiles.LeechSeed = false;
        }
    }

    fn flinchChance(state: anytype, player: Player, move: Move.Data, options: anytype) !void {
        @branchHint(.cold);
        var volatiles = &state.foe(player).active.volatiles;

        if (volatiles.Substitute) return;
        if (!try Rolls.secondaryChance(state, player, move.effect == .FlinchChance1, options)) {
            return;
        }

        volatiles.Flinch = true;
        volatiles.Recharging = false;
    }

    fn focusEnergy(state: anytype, player: Player, options: anytype) !void {
        @branchHint(.cold);
        var side = state.side(player);
        const ident = state.active(player);

        if (side.active.volatiles.FocusEnergy) {
            if (!showdown) try options.log.fail(.{ ident, .None });
            return;
        }
        side.active.volatiles.FocusEnergy = true;

        try options.log.start(.{ ident, .FocusEnergy });
    }

    fn freezeChance(state: anytype, player: Player, move: Move.Data, options: anytype) !void {
        var foe = state.foe(player);
        var foe_stored = foe.stored();
        const foe_ident = state.active(player.foe());

        if (foe.active.volatiles.Substitute) return;

        if (Status.any(foe_stored.status)) {
            if (showdown and !foe.active.types.includes(move.type)) state.rng.advance(1);
            return;
        }

        if (foe.active.types.includes(move.type)) return;
        if (!try Rolls.secondaryChance(state, player, true, options)) return;
        // Freeze Clause Mod
        if (pkmn.options.mod) for (foe.pokemon) |p| if (Status.is(p.status, .FRZ)) return;

        foe_stored.status = Status.init(.FRZ);
        // GLITCH: .freeze1 (attacker's device) calls ClearHyperBeam, whereas .freeze2 (victim's
        // device) does not (Pokémon Showdown leaves Recharging set). Under desyncs, leave
        // Recharging set so doTurn only errors if the victim survives the turn (fainting to Leech
        // Seed clears BattleStatus2 on both devices).
        if (foe.active.volatiles.Recharging and !pkmn.options.desyncs and !showdown) {
            foe.active.volatiles.Recharging = false;
        }

        try options.log.status(.{ foe_ident, foe_stored.status, .None });
    }

    fn haze(state: anytype, teams: *const Teams, player: Player, options: anytype) !void {
        @branchHint(.cold);
        var log = options.log;
        var side = state.side(player);
        var foe = state.foe(player);

        var foe_stored = foe.stored();

        const player_ident = state.active(player);
        const foe_ident = state.active(player.foe());

        side.active.boosts = .{};
        foe.active.boosts = .{};

        copyStats(&side.active.stats, unmodifiedStats(teams, side, teams.get(player)));
        copyStats(&foe.active.stats, unmodifiedStats(teams, foe, teams.get(player.foe())));

        try log.activate(.{ player_ident, .Haze });
        try log.clearallboost(.{});

        // Pokémon Showdown clears P1 then P2 instead of status -> side -> foe
        if (showdown) {
            for (&state.sides, 0..) |*s, i| {
                const p: Player = @fromBackingInt(@intCast(i));
                if (p != player and Status.any(s.stored().status)) {
                    if (Status.is(s.stored().status, .FRZ) or Status.is(s.stored().status, .SLP)) {
                        setSkipTurn(state, p);
                    }
                    try log.curestatus(.{ foe_ident, foe_stored.status, .Silent });
                    s.stored().status = 0;
                    options.chance.haze(.sleep, p);
                } else if (s.stored().status == Status.TOX) {
                    s.stored().status = Status.init(.PSN);
                    try log.status(.{ state.active(p), s.stored().status, .None });
                }
                try clearVolatiles(state, p, options);
            }
        } else {
            if (Status.any(foe_stored.status)) {
                if (Status.is(foe_stored.status, .FRZ) or Status.is(foe_stored.status, .SLP)) {
                    setSkipTurn(state, player.foe());
                    options.chance.haze(.sleep, player.foe());
                }
                try log.curestatus(.{ foe_ident, foe_stored.status, .Silent });
                foe_stored.status = 0;
            }
            try clearVolatiles(state, player, options);
            try clearVolatiles(state, player.foe(), options);
        }
    }

    fn heal(state: anytype, teams: *const Teams, player: Player, options: anytype) !void {
        var side = state.side(player);
        var stored = side.stored();
        const set = teams.get(player).stored(side);
        const ident = state.active(player);

        // GLITCH: HP recovery move failure glitches
        const delta = set.stats.hp - stored.hp;
        if (delta == 0 or (delta & 255 == 255 and stored.hp % 256 != 0)) {
            return options.log.fail(.{ ident, .None });
        }

        const rest = side.last_selected_move == .Rest;
        if (rest) {
            // Adding the sleep status runs the sleep condition handler to roll duration
            if (showdown) state.rng.advance(1);
            stored.status = Status.slf(2);
            try options.log.status(.{ ident, stored.status, .From, Move.Rest });
            stored.hp = set.stats.hp;
        } else {
            stored.hp = @min(set.stats.hp, stored.hp + (set.stats.hp / 2));
        }
        try options.log.heal(.{ ident, stored, set, if (rest) Heal.Silent else Heal.None });
    }

    fn hyperBeam(state: anytype, player: Player, options: anytype) !void {
        state.side(player).active.volatiles.Recharging = true;
        try options.log.mustrecharge(.{state.active(player)});
    }

    fn leechSeed(state: anytype, player: Player, move: Move.Data, options: anytype) !void {
        var foe = state.foe(player);

        if (showdown) {
            // Invulnerability trumps type immunity on Pokémon Showdown
            if (!foe.active.volatiles.Invulnerable and foe.active.types.includes(.Grass)) {
                return options.log.immune(.{ state.active(player.foe()), .None });
            }
            if (!try checkHit(state, player, move, options)) return;
            if (foe.active.volatiles.LeechSeed) return;
        } else {
            if (!try checkHit(state, player, move, options)) return;
            if (foe.active.types.includes(.Grass) or foe.active.volatiles.LeechSeed) {
                try options.log.lastmiss(.{});
                return options.log.miss(.{state.active(player)});
            }
        }

        foe.active.volatiles.LeechSeed = true;

        try options.log.start(.{ state.active(player.foe()), .LeechSeed });
    }

    fn lightScreen(state: anytype, player: Player, options: anytype) !void {
        @branchHint(.cold);
        var side = state.side(player);
        const ident = state.active(player);

        if (side.active.volatiles.LightScreen) return options.log.fail(.{ ident, .None });
        side.active.volatiles.LightScreen = true;

        try options.log.start(.{ ident, .LightScreen });
    }

    fn mimic(state: anytype, player: Player, move: Move.Data, mslot: u8, options: anytype) !void {
        @branchHint(.cold);
        var side = state.side(player);
        var foe = state.foe(player);

        assert(!pkmn.options.desyncs or
            side.active.move(mslot).id == .Mimic or
            side.active.move(mslot).id == .Metronome or
            side.active.move(mslot).id == .MirrorMove);
        if (!try checkHit(state, player, move, options)) return;

        const rslot =
            try Rolls.moveSlot(state, player, &foe.active.moves, null, 0, false, options);
        side.active.move(mslot).id = foe.active.move(rslot).id;

        try options.log.start(.{ state.active(player), .Mimic, side.active.move(mslot).id });
    }

    fn mist(state: anytype, player: Player, options: anytype) !void {
        @branchHint(.cold);
        var side = state.side(player);
        const ident = state.active(player);

        if (side.active.volatiles.Mist) {
            if (!showdown) try options.log.fail(.{ ident, .None });
            return;
        }
        side.active.volatiles.Mist = true;

        try options.log.start(.{ ident, .Mist });
    }

    fn multiHit(state: anytype, player: Player, move: Move.Data, options: anytype) !void {
        var side = state.side(player);

        assert(!side.active.volatiles.MultiHit);
        side.active.volatiles.MultiHit = true;

        side.active.volatiles.attacks = if (move.effect == .MultiHit)
            try Rolls.distribution(state, .MultiHit, player, options)
        else
            2;
    }

    fn paralyze(state: anytype, player: Player, move: Move.Data, options: anytype) !void {
        var log = options.log;
        var foe = state.foe(player);
        var foe_stored = foe.stored();
        const foe_ident = state.active(player.foe());

        // Only Thunder Wave checks for type-immunity, not Glare
        const immune = move.type == .Electric and foe.active.types.immune(move.type);

        if (showdown) {
            // Invulnerability trumps type immunity on Pokémon Showdown
            if (immune and !foe.active.volatiles.Invulnerable) {
                return log.immune(.{ foe_ident, .None });
            } else if (!try checkHit(state, player, move, options)) return;
        }
        if (Status.any(foe_stored.status)) {
            return log.fail(.{
                foe_ident,
                if (Status.is(foe_stored.status, .PAR)) Fail.Paralysis else Fail.None,
            });
        }
        if (!showdown) {
            if (immune) return log.immune(.{ foe_ident, .None });
            if (!try checkHit(state, player, move, options)) return;
        }

        foe_stored.status = Status.init(.PAR);
        foe.active.stats.spe = @max(foe.active.stats.spe / 4, 1);

        try log.status(.{ foe_ident, foe_stored.status, .None });
    }

    fn paralyzeChance(state: anytype, player: Player, move: Move.Data, options: anytype) !void {
        var foe = state.foe(player);
        var foe_stored = foe.stored();

        if (foe.active.volatiles.Substitute) return;

        if (Status.any(foe_stored.status)) {
            return if (showdown and !foe.active.types.includes(move.type)) state.rng.advance(1);
        }

        // Body Slam can't paralyze a Normal type Pokémon
        if (foe.active.types.includes(move.type)) return;
        if (!try Rolls.secondaryChance(state, player, move.effect == .ParalyzeChance1, options)) {
            return;
        }

        foe_stored.status = Status.init(.PAR);
        foe.active.stats.spe = @max(foe.active.stats.spe / 4, 1);

        try options.log.status(.{ state.active(player.foe()), foe_stored.status, .None });
    }

    fn payDay(state: anytype, player: Player, options: anytype) !void {
        @branchHint(.cold);
        if (!showdown or !state.foe(player).active.volatiles.Substitute) {
            try options.log.fieldactivate(.{});
        }
    }

    fn poison(state: anytype, player: Player, move: Move.Data, options: anytype) !void {
        var log = options.log;
        var foe = state.foe(player);
        var foe_stored = foe.stored();
        const foe_ident = state.active(player.foe());
        const toxic = state.side(player).last_selected_move == .Toxic;

        if (showdown and move.effect == .Poison and !try checkHit(state, player, move, options)) {
            return;
        } else if (foe.active.volatiles.Substitute) {
            if (move.effect != .Poison) return;
            return log.fail(.{ foe_ident, .None });
        } else if (Status.any(foe_stored.status)) {
            if (move.effect != .Poison) return if (showdown) state.rng.advance(1);
            // Pokémon Showdown considers Toxic to be a status even in Generation I and so
            // will not include a fail reason for Toxic vs. Poison or vice-versa...
            return log.fail(.{ foe_ident, if (Status.is(foe_stored.status, .PSN))
                if (!showdown)
                    Fail.Poison
                else if (toxic == (foe_stored.status == Status.TOX))
                    if (toxic) Fail.Toxic else Fail.Poison
                else
                    Fail.None
            else
                Fail.None });
        } else if (foe.active.types.includes(.Poison)) {
            if (move.effect != .Poison) return if (showdown) state.rng.advance(1);
            return log.immune(.{ foe_ident, .None });
        }

        if (move.effect == .Poison) {
            if (!showdown and !try checkHit(state, player, move, options)) return;
        } else {
            if (!try Rolls.poisonChance(state, player, move.effect == .PoisonChance1, options)) {
                return;
            }
        }

        foe_stored.status = Status.init(.PSN);
        if (toxic) {
            if (showdown) foe_stored.status = Status.TOX;
            foe.active.volatiles.Toxic = true;
            foe.active.volatiles.toxic = 0;
        }

        try log.status(.{ foe_ident, foe_stored.status, .None });
    }

    fn rage(state: anytype, player: Player) !void {
        @branchHint(.cold);
        var volatiles = &state.side(player).active.volatiles;
        assert(!volatiles.Bide);
        volatiles.Rage = true;
    }

    fn recoil(state: anytype, teams: *const Teams, player: Player, options: anytype) !void {
        var side = state.side(player);
        var stored = side.stored();
        const set = teams.get(player).stored(side);

        assert(showdown or state.last_damage > 0);
        if (showdown and state.last_damage == 0) return;

        const damage: i16 = @intCast(@max(state.last_damage /
            @as(u8, if (side.last_selected_move == .Struggle) 2 else 4), 1));
        stored.hp = @intCast(@max(@as(i16, @intCast(stored.hp)) - damage, 0));

        try options.log.damage(.{ state.active(player), stored, set, .Recoil });
    }

    fn reflect(state: anytype, player: Player, options: anytype) !void {
        var side = state.side(player);
        const ident = state.active(player);

        if (side.active.volatiles.Reflect) return options.log.fail(.{ ident, .None });
        side.active.volatiles.Reflect = true;

        try options.log.start(.{ ident, .Reflect });
    }

    fn sleep(state: anytype, player: Player, move: Move.Data, options: anytype) !void {
        var foe = state.foe(player);
        var foe_stored = foe.stored();
        const foe_ident = state.active(player.foe());

        if (foe.active.volatiles.Recharging) {
            // Hit test not applied if the target is recharging (bypass)
            // The volatile itself actually gets cleared below since on Pokémon Showdown
            // the Sleep Clause Mod might activate, causing us to not actually bypass
        } else {
            if (Status.any(foe_stored.status)) {
                return options.log.fail(.{
                    foe_ident,
                    if (Status.is(foe_stored.status, .SLP)) Fail.Sleep else Fail.None,
                });
            }
            // If moveHit in doMove didn't return true Pokémon Showdown wouldn't be in here
            if (!showdown and !try checkHit(state, player, move, options)) return;
        }

        // Sleep Clause Mod
        if (pkmn.options.mod) {
            for (foe.pokemon) |p| {
                if (Status.is(p.status, .SLP) and !Status.is(p.status, .EXT)) return;
            }
        }
        foe.active.volatiles.Recharging = false;

        foe_stored.status = Status.slp(Rolls.sleepDuration(state, player, options));
        options.chance.observe(.sleep, player.foe(), .started);

        const last = state.side(player).last_selected_move;
        try options.log.status(.{ foe_ident, foe_stored.status, .From, last });
    }

    fn splash(state: anytype, player: Player, options: anytype) !void {
        @branchHint(.cold);
        try options.log.activate(.{ state.active(player), .Splash });
    }

    fn substitute(
        state: anytype,
        teams: *const Teams,
        player: Player,
        residual: *bool,
        options: anytype,
    ) !void {
        var side = state.side(player);
        const set = teams.get(player).stored(side);
        if (side.active.volatiles.Substitute) {
            return options.log.fail(.{ state.active(player), .Substitute });
        }

        assert(set.stats.hp <= 1023);
        // Will be 0 if HP is <= 3 meaning that the user gets a 1 HP Substitute for "free"
        const hp: u8 = @intCast(set.stats.hp / 4);
        // Pokénon Showdown incorrectly checks for 1/4 HP based on `target.maxhp / 4` which returns
        // a floating point value and thus only correctly implements the Substitute 1/4 glitch when
        // the target's HP is exactly divisible by 4 (here we're using an inlined divCeil routine to
        // avoid having to convert to floating point)
        const required_hp = if (showdown) @divFloor(set.stats.hp - 1, 4) + 1 else hp;
        if (side.stored().hp < required_hp) {
            return options.log.fail(.{ state.active(player), .Weak });
        }

        // GLITCH: can leave the user with 0 HP (faints later) because didn't check '<=' above
        side.stored().hp -= hp;
        side.active.volatiles.substitute = hp + 1;
        side.active.volatiles.Substitute = true;
        try options.log.start(.{ state.active(player), .Substitute });
        if (hp > 0) {
            try options.log.damage(.{ state.active(player), side.stored(), set, .None });
            if (showdown and side.stored().hp == 0) residual.* = false;
        }
    }

    fn switchAndTeleport(state: anytype, player: Player, move: Move.Data, options: anytype) !void {
        @branchHint(.cold);
        // Whirlwind/Roar should not roll to hit/reset damage but Pokémon Showdown does anyway
        if (showdown) {
            if (state.side(player).last_selected_move == .Teleport) return;
            _ = try checkHit(state, player, move, options);
            state.last_damage = 0;
        } else {
            try options.log.fail(.{ state.active(player), .None });
            try options.log.laststill(.{});
        }
    }

    fn thrashing(state: anytype, player: Player, options: anytype) void {
        @branchHint(.cold);
        var volatiles = &state.side(player).active.volatiles;
        assert(!volatiles.Thrashing);
        assert(!volatiles.Bide);

        volatiles.Thrashing = true;
        volatiles.attacks = Rolls.attackingDuration(state, player, options);

        options.chance.observe(.attacking, player, .started);
    }

    fn transform(state: anytype, player: Player, options: anytype) !?Result {
        @branchHint(.cold);
        var side = state.side(player);
        const foe = state.foe(player);
        const foe_ident = state.active(player.foe());

        // GLITCH: TransformEffect_ checks wPlayerBattleStatus1.INVULNERABLE on the user's device
        // (failing) while overwriting `a` with hWhoseTurn (1) on the opponent's device (succeeding)
        if (!showdown and side.active.volatiles.Invulnerable) {
            if (pkmn.options.desyncs) return .Error;
            state.lastMove(player).index = 1;
            try options.log.fail(.{ state.active(player), .None });
            return null;
        }

        side.active.volatiles.Transform = true;
        // foe could themselves be transformed
        side.active.volatiles.transform = if (foe.active.volatiles.transform != 0)
            foe.active.volatiles.transform
        else
            foe_ident.int();

        // HP is not copied by Transform
        copyStats(&side.active.stats, &foe.active.stats);

        side.active.species = foe.active.species;
        side.active.types = foe.active.types;
        side.active.boosts = foe.active.boosts;
        state.lastMove(player).index = 1;
        for (foe.active.moves, 0..) |m, i| {
            const pp: u8 = if (m.id != .None) 5 else 0;
            side.active.moves[i] = .{ .id = m.id, .pp = pp };
            if (pkmn.options.desyncs) state.desync(player).active_pp[i] = pp;
        }

        try options.log.transform(.{ state.active(player), foe_ident });
        return null;
    }

    fn binding(state: anytype, player: Player, options: anytype) !void {
        var side = state.side(player);
        var foe = state.foe(player);

        if (side.active.volatiles.Binding) return;
        side.active.volatiles.Binding = true;
        // GLITCH: Hyper Beam automatic selection glitch if Recharging gets cleared on miss
        // (Pokémon Showdown clears Recharging in onTryMove instead)
        if (!showdown) {
            foe.active.volatiles.Recharging = false;
        } else if (foe.stored().hp == 0) return state.rng.advance(1);

        side.active.volatiles.attacks =
            try Rolls.distribution(state, .Binding, player, options) - 1;
        options.chance.observe(.binding, player, .started);
    }

    const StatMod = struct {
        stat: data.Boosts.Boost,
        n: u2 = 1,
        reason: Boost,
    };

    fn boost(
        state: anytype,
        teams: *const Teams,
        player: Player,
        move: Move.Data,
        options: anytype,
    ) !void {
        const mod: StatMod = switch (move.effect) {
            .AttackUp1 => .{ .stat = .atk, .reason = .Attack },
            .AttackUp2 => .{ .stat = .atk, .n = 2, .reason = .Attack },
            .Rage => .{ .stat = .atk, .reason = .Rage },
            .DefenseUp1 => .{ .stat = .def, .reason = .Defense },
            .DefenseUp2 => .{ .stat = .def, .n = 2, .reason = .Defense },
            .SpeedUp2 => .{ .stat = .spe, .n = 2, .reason = .Speed },
            .SpecialUp1 => .{ .stat = .spc, .reason = .SpecialAttack },
            .SpecialUp2 => .{ .stat = .spc, .n = 2, .reason = .SpecialAttack },
            .EvasionUp1 => .{ .stat = .evasion, .reason = .Evasion },
            else => unreachable,
        };
        const side = state.side(player);
        const ident = state.active(player);
        if (!try modifyStat(teams, side, teams.get(player), ident, .up, mod, true, options)) return;
        // Pokémon Showdown doesn't re-apply status modifiers after Rage boosts
        if (showdown and move.effect == .Rage) return;

        // GLITCH: Stat modification errors glitch
        statusModify(state.foe(player).stored().status, &state.foe(player).active.stats);
    }

    fn unboost(
        state: anytype,
        teams: *const Teams,
        player: Player,
        move: Move.Data,
        options: anytype,
    ) !void {
        const foe = state.foe(player);
        const foe_ident = state.active(player.foe());
        const secondary = move.effect.isStatDownChance();

        if (foe.active.volatiles.Substitute) {
            return if (!secondary) options.log.fail(.{ foe_ident, .None });
        }

        if (secondary) {
            const proc = try Rolls.unboost(state, player, options);
            if (!proc or foe.active.volatiles.Invulnerable) return;
        } else {
            // checkHit already checks for Invulnerable
            if (!showdown and !try checkHit(state, player, move, options)) return;
        }

        const mod: StatMod = switch (move.effect) {
            .AttackDown1, .AttackDownChance => .{ .stat = .atk, .reason = .Attack },
            .DefenseDown1, .DefenseDownChance => .{ .stat = .def, .reason = .Defense },
            .DefenseDown2 => .{ .stat = .def, .n = 2, .reason = .Defense },
            .SpeedDown1, .SpeedDownChance => .{ .stat = .spe, .reason = .Speed },
            .SpecialDownChance => .{ .stat = .spc, .reason = .SpecialAttack },
            .AccuracyDown1 => .{ .stat = .accuracy, .reason = .Accuracy },
            else => unreachable,
        };
        const fail = showdown or !secondary;
        if (!try modifyStat(
            teams,
            foe,
            teams.get(player.foe()),
            foe_ident,
            .down,
            mod,
            fail,
            options,
        )) return;

        // GLITCH: Stat modification errors glitch
        statusModify(foe.stored().status, &foe.active.stats);
    }

    fn modifyStat(
        teams: *const Teams,
        side: *Side,
        team: *const Team,
        ident: ID,
        comptime dir: enum { up, down },
        mod: StatMod,
        fail: bool,
        options: anytype,
    ) !bool {
        var log = options.log;
        const up = dir == .up;
        const limit: i4 = if (up) 6 else -6;
        const delta: i8 = if (up) mod.n else -@as(i8, mod.n);
        const undo: i8 = if (up) -1 else 1;
        const base_reason: Boost = if (mod.stat == .atk) .Attack else mod.reason;

        var val = side.active.boosts.get(mod.stat);
        assert(val >= -6 and val <= 6);
        if (val == limit) {
            if (fail) try log.fail(.{ ident, .None });
            return false;
        }
        val = @intCast(if (up) @min(6, @as(i8, val) + mod.n) else @max(-6, @as(i8, val) - mod.n));
        side.active.boosts.set(mod.stat, val);

        if (mod.stat != .accuracy and mod.stat != .evasion) {
            const ptr = statField(&side.active.stats, mod.stat);
            const bound: u16 = if (up) MAX_STAT_VALUE else 1;
            if (ptr.* == bound) {
                side.active.boosts.set(mod.stat, val + @as(i4, undo));
                if (showdown) {
                    if (mod.stat == .spc) {
                        try log.boost(.{ ident, .SpecialAttack, delta });
                        try log.boost(.{ ident, .SpecialAttack, undo });
                        try log.boost(.{ ident, .SpecialDefense, delta });
                        try log.boost(.{ ident, .SpecialDefense, undo });
                    } else {
                        try log.boost(.{ ident, mod.reason, delta });
                        try log.boost(.{ ident, base_reason, undo });
                        if (up and mod.reason == .Rage) return false;
                    }
                }
                try log.fail(.{ ident, .None });
                return false;
            }
            const mult = BOOSTS[@as(u4, @intCast(@as(i8, val) + 6))];
            const base: u32 = statField(unmodifiedStats(teams, side, team), mod.stat).*;
            const scaled = (base * mult) >> 16;
            ptr.* = @intCast(if (up) @min(MAX_STAT_VALUE, scaled) else @max(1, scaled));
        }

        if (mod.stat == .spc) {
            try log.boost(.{ ident, .SpecialAttack, delta });
            try log.boost(.{ ident, .SpecialDefense, delta });
        } else {
            try log.boost(.{ ident, mod.reason, delta });
        }
        return true;
    }
};

fn statField(stats: anytype, stat: data.Boosts.Boost) PointerType(@TypeOf(stats), u16) {
    assert(util.isPointerTo(stats, Stats(u16)));
    return switch (stat) {
        .atk => &stats.atk,
        .def => &stats.def,
        .spe => &stats.spe,
        .spc => &stats.spc,
        .accuracy, .evasion => unreachable,
    };
}

fn copyStats(dst: *Stats(u16), src: *const Stats(u16)) void {
    dst.atk = src.atk;
    dst.def = src.def;
    dst.spe = src.spe;
    dst.spc = src.spc;
}

fn unmodifiedStats(teams: *const Teams, side: *const Side, team: *const Team) *const Stats(u16) {
    if (!side.active.volatiles.Transform) return &team.stored(side).stats;
    const id = ID.from(side.active.volatiles.transform);
    return &teams.get(id.player).sets[id.id - 1].stats;
}

fn statusModify(status: u8, stats: *Stats(u16)) void {
    if (Status.is(status, .PAR)) {
        stats.spe = @max(stats.spe / 4, 1);
    } else if (Status.is(status, .BRN)) {
        stats.atk = @max(stats.atk / 2, 1);
    }
}

fn isForced(active: anytype) bool {
    return active.volatiles.Recharging or active.volatiles.Rage or
        active.volatiles.Thrashing or active.volatiles.Charging;
}

fn clearVolatiles(state: anytype, who: Player, options: anytype) !void {
    @branchHint(.cold);
    var log = options.log;
    var side = state.side(who);
    var volatiles = &side.active.volatiles;
    const ident = state.active(who);

    if (volatiles.disable_move != 0) {
        volatiles.disable_move = 0;
        volatiles.disable_duration = 0;
        side.active.disabled = .None;
        options.chance.haze(.disable, who);
        try log.end(.{ ident, .DisableSilent });
    }
    if (volatiles.Confusion) {
        // volatiles.confusion is left unchanged
        volatiles.Confusion = false;
        options.chance.haze(.confusion, who);
        try log.end(.{ ident, .ConfusionSilent });
    }
    if (volatiles.Mist) {
        volatiles.Mist = false;
        try log.end(.{ ident, .MistSilent });
    }
    if (volatiles.FocusEnergy) {
        volatiles.FocusEnergy = false;
        try log.end(.{ ident, .FocusEnergySilent });
    }
    if (volatiles.LeechSeed) {
        volatiles.LeechSeed = false;
        try log.end(.{ ident, .LeechSeedSilent });
    }
    if (!showdown and volatiles.Toxic) {
        volatiles.Toxic = false;
        // volatiles.toxic is left unchanged, except on Pokémon Showdown which clears it (below)
    }
    if (volatiles.LightScreen) {
        volatiles.LightScreen = false;
        try log.end(.{ ident, .LightScreenSilent });
    }
    if (volatiles.Reflect) {
        volatiles.Reflect = false;
        try log.end(.{ ident, .ReflectSilent });
    }
    if (showdown and volatiles.Toxic) {
        volatiles.Toxic = false;
        // Pokémon Showdown erroneously clears the toxic counter
        volatiles.toxic = 0;
        try log.end(.{ ident, .ToxicSilent });
    }
}

fn decrement(
    comptime field: chance.Action.Field,
    player: Player,
    options: anytype,
    n: anytype,
) @TypeOf(n) {
    return if (options.calc.overridden(player, field)) |obs| switch (chance.unhazed(obs)) {
        .started, .ended => 0,
        .continuing => if (n > 1) n - 1 else n,
        else => unreachable,
    } else n - 1;
}

pub const Rolls = struct {
    fn speedTie(state: anytype, options: anytype) !bool {
        const p1 = if (options.calc.overridden(.P1, .speed_tie)) |player|
            player == .P1
        else if (@hasDecl(@TypeOf(state.rng), "speedTie"))
            state.rng.speedTie()
        else if (showdown)
            state.rng.range(u8, 0, 2) == 0
        else
            // P1 is the link host (USING_INTERNAL_CLOCK), which inverts the < 128 speed-tie roll
            state.rng.next() >= Gen12.percent(50) + 1;

        try options.chance.speedTie(p1);
        return p1;
    }

    fn criticalHit(
        state: anytype,
        player: Player,
        rate: u8,
        spurious: bool,
        options: anytype,
    ) !bool {
        const overridden = if (spurious) null else options.calc.overridden(player, .critical_hit);
        const crit = if (overridden) |val|
            val == .true
        else if (@hasDecl(@TypeOf(state.rng), "criticalHit"))
            state.rng.criticalHit(player, rate)
        else if (showdown)
            state.rng.chance(u8, rate, 256)
        else
            std.math.rotl(u8, state.rng.next(), 3) < rate;

        if (spurious) return false;
        try options.chance.criticalHit(player, crit, rate);
        return crit;
    }

    fn damage(state: anytype, player: Player, options: anytype) !u8 {
        const roll = if (options.calc.overridden(player, .damage)) |val|
            val
        else if (@hasDecl(@TypeOf(state.rng), "damage"))
            state.rng.damage(player)
        else roll: {
            if (showdown) break :roll state.rng.range(u8, 217, 256);
            while (true) {
                const r = std.math.rotr(u8, state.rng.next(), 1);
                if (r >= 217) break :roll r;
            }
        };

        assert(roll >= 217 and roll <= 255);
        try options.chance.damage(player, roll);
        return roll;
    }

    const uN = if (pkmn.options.miss) u8 else u9;
    fn hit(state: anytype, player: Player, accuracy: u8, options: anytype) !bool {
        const acc: uN = if (pkmn.options.miss) accuracy else @as(uN, accuracy) + 1;
        const overridden = if (!pkmn.options.miss and acc == 256)
            null
        else
            options.calc.overridden(player, .hit);
        const ok = if (overridden) |val|
            val == .true
        else if (@hasDecl(@TypeOf(state.rng), "hit"))
            state.rng.hit(player, acc)
        else if (showdown)
            state.rng.chance(uN, acc, 256)
        else
            state.rng.next() < acc;

        try options.chance.hit(player, ok, acc);
        return ok;
    }

    fn confused(state: anytype, player: Player, options: anytype) !bool {
        const cfz = if (options.calc.overridden(player, .confused)) |val|
            val == .true
        else if (@hasDecl(@TypeOf(state.rng), "confused"))
            state.rng.confused(player)
        else if (showdown)
            !state.rng.chance(u8, 128, 256)
        else
            state.rng.next() >= Gen12.percent(50) + 1;

        try options.chance.confused(player, cfz);
        return cfz;
    }

    fn paralyzed(state: anytype, player: Player, options: anytype) !bool {
        const par = if (options.calc.overridden(player, .paralyzed)) |val|
            val == .true
        else if (@hasDecl(@TypeOf(state.rng), "paralyzed"))
            state.rng.paralyzed(player)
        else if (showdown)
            state.rng.chance(u8, 63, 256)
        else
            state.rng.next() < Gen12.percent(25);

        try options.chance.paralyzed(player, par);
        return par;
    }

    fn confusionChance(state: anytype, player: Player, options: anytype) !bool {
        const proc = if (options.calc.overridden(player, .secondary_chance)) |val|
            val == .true
        else if (@hasDecl(@TypeOf(state.rng), "secondaryChance"))
            state.rng.secondaryChance(player, 25)
        else if (showdown)
            state.rng.chance(u8, 25, 256)
        else
            state.rng.next() < Gen12.percent(10);

        try options.chance.secondaryChance(player, proc, 25);
        return proc;
    }

    fn secondaryChance(state: anytype, player: Player, low: bool, options: anytype) !bool {
        const rate: u8 = if (low) 26 else 77;

        const proc = if (options.calc.overridden(player, .secondary_chance)) |val|
            val == .true
        else if (@hasDecl(@TypeOf(state.rng), "secondaryChance"))
            state.rng.secondaryChance(player, rate)
        else if (showdown)
            state.rng.chance(u8, rate, 256)
        else
            state.rng.next() < 1 + (if (low) Gen12.percent(10) else Gen12.percent(30));

        try options.chance.secondaryChance(player, proc, rate);
        return proc;
    }

    fn poisonChance(state: anytype, player: Player, low: bool, options: anytype) !bool {
        const rate: u8 = if (low) 52 else 103;

        const proc = if (options.calc.overridden(player, .secondary_chance)) |val|
            val == .true
        else if (@hasDecl(@TypeOf(state.rng), "secondaryChance"))
            state.rng.secondaryChance(player, rate)
        else if (showdown)
            state.rng.chance(u8, rate, 256)
        else
            state.rng.next() < 1 + (if (low) Gen12.percent(20) else Gen12.percent(40));

        try options.chance.secondaryChance(player, proc, rate);
        return proc;
    }

    fn unboost(state: anytype, player: Player, options: anytype) !bool {
        const proc = if (options.calc.overridden(player, .secondary_chance)) |val|
            val == .true
        else if (@hasDecl(@TypeOf(state.rng), "secondaryChance"))
            state.rng.secondaryChance(player, 85)
        else if (showdown)
            state.rng.chance(u8, 85, 256)
        else
            state.rng.next() < Gen12.percent(33) + 1;

        try options.chance.secondaryChance(player, proc, 85);
        return proc;
    }

    fn metronome(state: anytype, player: Player, options: anytype) !Move {
        const move: Move = if (options.calc.overridden(player, .metronome)) |val|
            val
        else if (@hasDecl(@TypeOf(state.rng), "metronome"))
            state.rng.metronome(player)
        else if (showdown)
            Move.METRONOME[state.rng.range(u8, 0, Move.METRONOME.len)]
        else move: {
            while (true) {
                const r = state.rng.next();
                if (r == 0 or r == @backingInt(Move.Metronome)) continue;
                if (r >= @backingInt(Move.Struggle)) continue;
                break :move @fromBackingInt(r);
            }
        };

        try options.chance.metronome(player, move);
        return move;
    }

    fn psywave(state: anytype, player: Player, max: u8, options: anytype) !u8 {
        const min: u8 = @intFromBool(!pkmn.options.desyncs);
        const power = if (options.calc.overridden(player, .psywave)) |val|
            val - 1
        else if (@hasDecl(@TypeOf(state.rng), "psywave"))
            state.rng.psywave(player)
        else if (showdown)
            state.rng.range(u8, min, max)
        else power: {
            while (true) {
                const r = state.rng.next();
                if (r >= min and r < max) break :power r;
            }
        };

        assert(power >= min and power < max);
        try options.chance.psywave(player, power, max);
        return power;
    }

    fn sleepDuration(state: anytype, player: Player, options: anytype) u3 {
        const duration: u3 = (if (options.calc.overridden(player, .duration)) |val|
            if (val >= 1 and val <= 7) @as(u3, @intCast(val)) else null
        else
            null) orelse if (@hasDecl(@TypeOf(state.rng), "sleepDuration"))
            state.rng.sleepDuration(player)
        else if (showdown)
            state.rng.range(u3, 1, 8)
        else duration: {
            while (true) {
                const r = state.rng.next() & 7;
                if (r != 0) break :duration @intCast(r);
            }
        };

        assert(duration >= 1 and duration <= 7);
        options.chance.duration(player, duration);
        return duration;
    }

    fn disableDuration(state: anytype, player: Player, options: anytype) u4 {
        const duration: u4 = (if (options.calc.overridden(player, .duration)) |val|
            if (val >= 1 and val <= 8) val else null
        else
            null) orelse if (@hasDecl(@TypeOf(state.rng), "disableDuration"))
            state.rng.disableDuration(player)
        else if (showdown)
            state.rng.range(u4, 1, 9)
        else
            @intCast((state.rng.next() & 7) + 1);

        assert(duration >= 1 and duration <= 8);
        options.chance.duration(player, duration);
        return duration;
    }

    fn confusionDuration(state: anytype, player: Player, options: anytype) u3 {
        const duration: u3 = (if (options.calc.overridden(player, .duration)) |val|
            if (val >= 2 and val <= 5) @as(u3, @intCast(val)) else null
        else
            null) orelse if (@hasDecl(@TypeOf(state.rng), "confusionDuration"))
            state.rng.confusionDuration(player)
        else if (showdown)
            state.rng.range(u3, 2, 6)
        else
            @intCast((state.rng.next() & 3) + 2);

        assert(duration >= 2 and duration <= 5);
        options.chance.duration(player, duration);
        return duration;
    }

    fn attackingDuration(state: anytype, player: Player, options: anytype) u3 {
        const duration: u3 = (if (options.calc.overridden(player, .duration)) |val|
            if (val >= 2 and val <= 3) @as(u3, @intCast(val)) else null
        else
            null) orelse if (@hasDecl(@TypeOf(state.rng), "attackingDuration"))
            state.rng.attackingDuration(player)
        else if (showdown)
            state.rng.range(u3, 2, 4)
        else
            @intCast((state.rng.next() & 1) + 2);

        assert(duration >= 2 and duration <= 3);
        options.chance.duration(player, duration);
        return duration;
    }

    const DISTRIBUTION = [_]u3{ 2, 2, 2, 3, 3, 3, 4, 5 };

    fn distribution(
        state: anytype,
        comptime effect: Move.Effect,
        player: Player,
        options: anytype,
    ) !u3 {
        const roll = if (effect == .Binding) .duration else .multi_hit;
        const n: u3 = (if (options.calc.overridden(player, roll)) |val|
            if (val >= 2 and val <= 5) @as(u3, @intCast(val)) else null
        else
            null) orelse if (@hasDecl(@TypeOf(state.rng), "distribution"))
            state.rng.distribution(player)
        else if (showdown)
            DISTRIBUTION[state.rng.range(u3, 0, DISTRIBUTION.len)]
        else n: {
            const r = (state.rng.next() & 3);
            break :n @intCast((if (r < 2) r else state.rng.next() & 3) + 2);
        };

        assert(n >= 2 and n <= 5);
        if (effect == .Binding) {
            options.chance.duration(player, n);
        } else {
            try options.chance.multiHit(player, n);
        }
        return n;
    }

    fn moveSlot(
        state: anytype,
        player: Player,
        moves: []MoveSlot,
        enemy_pp: ?*const [4]u8,
        check_pp: u4,
        spurious: bool,
        options: anytype,
    ) !u4 {
        // TODO: consider throwing error instead of rerolling?
        const overridden = if (spurious) null else options.calc.overridden(player, .move_slot);
        const slot: u4 = (if (overridden) |val|
            if (moveSlotValid(moves[val - 1], enemy_pp, val - 1, check_pp)) val else null
        else
            null) orelse if (@hasDecl(@TypeOf(state.rng), "moveSlot"))
            state.rng.moveSlot(player, moves, check_pp)
        else slot: {
            if (showdown) {
                if (check_pp == 0) {
                    var i: usize = moves.len;
                    while (i > 0) {
                        i -= 1;
                        if (moves[i].id != .None) {
                            break :slot state.rng.range(u4, 0, @as(u4, @intCast(i + 1))) + 1;
                        }
                    }
                } else {
                    var r = state.rng.range(u4, 0, check_pp) + 1;
                    var i: usize = 0;
                    while (i < moves.len and r > 0) : (i += 1) {
                        if (moves[i].id != .None and moves[i].pp > 0) {
                            r -= 1;
                            if (r == 0) break :slot @intCast(i + 1);
                        }
                    }
                }
            }

            while (true) {
                const r: u4 = @intCast(state.rng.next() & 3);
                if (moveSlotValid(moves[r], enemy_pp, r, check_pp)) break :slot r + 1;
            }
        };

        if (spurious) return 0;
        try options.chance.moveSlot(player, slot, moves, check_pp);
        return slot;
    }

    fn moveSlotValid(m: MoveSlot, enemy_pp: ?*const [4]u8, idx: usize, check_pp: u4) bool {
        return m.id != .None and (check_pp == 0 or m.pp != 0 or
            (pkmn.options.desyncs and enemy_pp != null and enemy_pp.?[idx] != 0));
    }
};

test "RNG agreement" {
    if (!showdown) return;
    var expected: [256]u32 = undefined;
    for (0..expected.len) |i| {
        expected[i] = @intCast(i * 0x1000000);
    }

    var spe: rng.FixedRNG(1, expected.len) = .{ .rolls = expected };
    var cfz: rng.FixedRNG(1, expected.len) = .{ .rolls = expected };
    var par: rng.FixedRNG(1, expected.len) = .{ .rolls = expected };
    var brn: rng.FixedRNG(1, expected.len) = .{ .rolls = expected };
    var eff: rng.FixedRNG(1, expected.len) = .{ .rolls = expected };

    for (0..expected.len) |i| {
        try expectEqual(spe.range(u8, 0, 2) == 0, !(i >= Gen12.percent(50) + 1));
        try expectEqual(!cfz.chance(u8, 128, 256), i >= Gen12.percent(50) + 1);
        try expectEqual(par.chance(u8, 63, 256), i < Gen12.percent(25));
        try expectEqual(brn.chance(u8, 26, 256), i < Gen12.percent(10) + 1);
        try expectEqual(eff.chance(u8, 85, 256), i < Gen12.percent(33) + 1);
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
            const foe = state.foe(player);

            const active = &side.active;
            const stored = side.stored();

            // While players are not given any input options on the cartridge in these cases,
            // Pokémon Showdown instead produces a list with a single move that must be chosen
            //
            // Given that no input is allowed on the cartridge 'Pass' seems like it would be logical
            // here when not in compatibility mode, but the engine needs to be able to differentiate
            // between passing while waiting for an opponent's forced switch after fainting and
            // passing due to being forced into using a move. Instead of introducing another option
            // we simply repurpose Move with no move slot, even though pedantically this is not
            // strictly correct as the player would not have been presented the option to move or
            // switch at all
            if (isForced(active)) {
                out[n] = .{ .type = .Move, .data = @intFromBool(showdown) };
                n += 1;
                return n;
            }

            var slot: usize = 2;
            while (slot <= 6) : (slot += 1) {
                const id = side.order[slot - 1];
                if (id == 0) break;
                out[n] = .{ .type = .Switch, .data = @intCast(slot) };
                n += @intFromBool(side.pokemon[id - 1].hp != 0);
            }

            // All of these happen after "FIGHT" (indicating you are not switching) but before you
            // are allowed to select a move (Pokémon Showdown presents a single semi-locked/Fight
            // move option, represented as 'move 1' in compatibility mode)
            if (active.volatiles.Bide or active.volatiles.Binding or foe.active.volatiles.Binding or
                Status.is(stored.status, .FRZ) or Status.is(stored.status, .SLP))
            {
                out[n] = .{ .type = .Move, .data = @intFromBool(showdown) };
                n += 1;
                return n;
            }

            const before = n;
            const disable_move = active.volatiles.disable_move;
            slot = 1;
            while (slot <= 4) : (slot += 1) {
                const m = active.moves[slot - 1];
                if (m.id == .None) break;
                out[n] = .{ .type = .Move, .data = @intCast(slot) };
                n += @intFromBool(PP.value(m.pp) != 0) & @intFromBool(disable_move != slot);
            }
            // Struggle (Pokémon Showdown would use 'move 1' here)
            if (n == before) {
                // GLITCH: AnyMoveToSelect checks all 4 PP slots (including empty ones after
                // Transform + Mirror Move / Metronome) and omits PP.MASK when a move is disabled
                // (so PP Up bits on another 0-PP move open the move menu with no selectable move).
                if (pkmn.options.desyncs) {
                    var other: u8 = 0;
                    for (active.moves, 1..) |m, s| {
                        if (s != disable_move) other |= m.pp;
                    }
                    if ((if (disable_move == 0) other & PP.MASK else other) != 0) return n;
                }
                out[n] = .{ .type = .Move, .data = 0 };
                n += 1;
            }
        },
    }
    return n;
}
