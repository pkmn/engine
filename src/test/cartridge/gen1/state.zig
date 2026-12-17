const emu = @import("emu");
const pkmn = @import("pkmn");
const std = @import("std");

const pokered = emu.pokered;
const Battle = pkmn.gen1.Battle(pkmn.gen1.PRNG);
const Boosts = pkmn.gen1.Boosts;
const Choice = pkmn.Choice;
const ConsoleSnapshot = pokered.ConsoleSnapshot;
const Desync = pkmn.gen1.Desync;
const Diff = pokered.Diff;
const Move = pkmn.gen1.Move;
const MoveSlot = pkmn.gen1.MoveSlot;
const Player = pkmn.Player;
const Result = pkmn.Result;
const Side = pkmn.gen1.Side;
const SideSnapshot = pokered.SideSnapshot;
const Species = pkmn.gen1.Species;
const Stats = pkmn.gen1.Stats;
const Team = pkmn.gen1.Team;
const Type = pkmn.gen1.Type;
const Types = pkmn.gen1.Types;
const Volatiles = pkmn.gen1.Volatiles;

// Maps pkmn.gen1.Type (0..14) to pokered constants/type_constants.asm values.
pub const TYPE_TO_GB: [Type.size]u8 = .{
    pokered.Type.NORMAL,
    pokered.Type.FIGHTING,
    pokered.Type.FLYING,
    pokered.Type.POISON,
    pokered.Type.GROUND,
    pokered.Type.ROCK,
    pokered.Type.BUG,
    pokered.Type.GHOST,
    pokered.Type.FIRE,
    pokered.Type.WATER,
    pokered.Type.GRASS,
    pokered.Type.ELECTRIC,
    pokered.Type.PSYCHIC,
    pokered.Type.ICE,
    pokered.Type.DRAGON,
};

pub fn typeFromGb(raw: u8) ?Type {
    for (TYPE_TO_GB, 0..) |v, i| {
        if (v == raw) return @fromBackingInt(@intCast(i));
    }
    return null;
}

fn speciesFromDex(dex: u8) Species {
    if (dex >= 1 and dex <= Species.size) return @fromBackingInt(@intCast(dex));
    return .None;
}

fn moveFromRaw(raw: u8) Move {
    if (raw == 0xFF) return .SKIP_TURN;
    if (raw <= @backingInt(Move.Struggle)) return @fromBackingInt(@intCast(raw));
    return .None;
}

fn typesFromGb(type1: u8, type2: u8) Types {
    return .{
        .type1 = typeFromGb(type1) orelse .Normal,
        .type2 = typeFromGb(type2) orelse .Normal,
    };
}

fn statsFromGb(s: pokered.Stats) Stats(u16) {
    return .{ .hp = s.hp, .atk = s.atk, .def = s.def, .spe = s.spe, .spc = s.spc };
}

fn boostsFromGb(b: pokered.Boosts) Boosts {
    return Boosts.init(.{
        .atk = @intCast(b.atk),
        .def = @intCast(b.def),
        .spe = @intCast(b.spe),
        .spc = @intCast(b.spc),
        .accuracy = @intCast(b.accuracy),
        .evasion = @intCast(b.evasion),
    });
}

fn volatilesFromGb(v: pokered.Volatiles) Volatiles {
    return .{
        .Bide = v.bide,
        .Thrashing = v.thrashing,
        .MultiHit = v.multi_hit,
        .Flinch = v.flinch,
        .Charging = v.charging,
        .Binding = v.binding,
        .Invulnerable = v.invulnerable,
        .Confusion = v.confusion,
        .Mist = v.mist,
        .FocusEnergy = v.focus_energy,
        .Substitute = v.substitute,
        .Recharging = v.recharging,
        .Rage = v.rage,
        .LeechSeed = v.leech_seed,
        .Toxic = v.toxic,
        .LightScreen = v.light_screen,
        .Reflect = v.reflect,
        .Transform = v.transform,
        .confusion = @truncate(v.confusion_turns),
        .attacks = @truncate(v.attacks),
        .state = v.bide_damage,
        // pokered stores max_hp / 4 and breaks on strict sub < dmg; pkmn stores max_hp / 4 + 1.
        .substitute = if (v.substitute) v.substitute_hp +% 1 else 0,
        .disable_move = @truncate(v.disable_move),
        .disable_duration = @truncate(v.disable_duration),
        .toxic = @truncate(v.toxic_counter),
    };
}

fn movesFromGb(raw: [4]pokered.MoveSlot) [4]MoveSlot {
    var out: [4]MoveSlot = undefined;
    for (0..4) |i| {
        out[i] = .{
            .id = moveFromRaw(raw[i].id),
            .pp = raw[i].pp,
        };
    }
    return out;
}

// Converts a pkmn.gen1.Battle into a raw pokered.Setup ready for LinkBattle.reset.
pub fn toSetup(battle: *const Battle) pokered.Setup {
    var setup: pokered.Setup = .{
        .p1 = toParty(battle.side(.P1), battle.team(.P1)),
        .p2 = toParty(battle.side(.P2), battle.team(.P2)),
        .rng_index = battle.state.rng.src.index,
    };
    // Invert pkmn's eager 5*x+1 PRNG step for bytes already consumed in the current 9-byte cycle.
    for (0..9) |i| {
        const val = battle.state.rng.src.seed[i];
        setup.rng_list[i] = if (i < battle.state.rng.src.index) 205 *% (val -% 1) else val;
    }
    return setup;
}

fn toParty(side: *const Side, team: *const Team) pokered.Party {
    var party: pokered.Party = .{};
    for (side.pokemon, team.sets, 0..) |mon, set, i| {
        if (set.species == .None) break;
        party.count += 1;
        var pm: pokered.PartyMon = .{
            .species = @backingInt(set.species),
            .hp = mon.hp,
            .status = mon.status & 0x7F,
            .type1 = TYPE_TO_GB[@backingInt(set.types.type1)],
            .type2 = TYPE_TO_GB[@backingInt(set.types.type2)],
            .level = set.level,
            .stats = .{
                .hp = set.stats.hp,
                .atk = set.stats.atk,
                .def = set.stats.def,
                .spe = set.stats.spe,
                .spc = set.stats.spc,
            },
        };
        for (set.moves, mon.pp, 0..) |mv, pp, m_idx| {
            pm.moves[m_idx] = .{
                .id = @backingInt(mv),
                .pp = pp,
            };
        }
        party.pokemon[i] = pm;
    }
    return party;
}

// Translates a pkmn.Choice (1-based reordered slots) into a native pokered.Action.
pub fn toAction(choice: Choice, order: [6]u8) pokered.Action {
    return switch (choice.type) {
        .Pass => .pass,
        .Move => .{ .move = choice.data },
        .Switch => .{ .switch_to = if (choice.data >= 1 and choice.data <= 6)
            order[choice.data - 1] - 1
        else
            0 },
    };
}

pub fn toPlayer(side: pokered.Side) Player {
    return switch (side) {
        .p1 => .P1,
        .p2 => .P2,
    };
}

// Converts a non-error pokered.Outcome into its corresponding pkmn.Result.
pub fn toResult(out: pokered.Outcome) ?Result {
    return switch (out) {
        .turn_start => Result.Default,
        .faint_switch => |fs| .{
            .type = .None,
            .p1 = if (fs.p1) .Switch else .Pass,
            .p2 = if (fs.p2) .Switch else .Pass,
        },
        .battle_end => |w| switch (w) {
            .p1 => Result.Win,
            .p2 => Result.Lose,
            .tie => Result.Tie,
        },
        .desync, .softlock, .frozen => null,
    };
}

pub const CompareMode = enum { turn, faint, end };

// Compares pkmn.gen1.Battle against synced gb1 (P1) and gb2 (P2) snapshots.
// Uses gb1.player for P1 and gb2.player for P2 so both sides' authoritative PP is verified
// (pokered only decrements PP on the owning console).
pub fn compareBattle(
    expected: *const Battle,
    gb1: *const ConsoleSnapshot,
    gb2: *const ConsoleSnapshot,
    mode: CompareMode,
) ?Diff {
    // Compare Gen12 PRNG with eager-vs-lazy wrap normalization:
    // pkmn updates seed[i] = 5*val + 1 immediately on read, while pokered updates all 9 bytes
    // lazily when index wraps from 8 -> 9 -> 0.
    if (expected.state.rng.src.index != gb1.rng_index) {
        return Diff.format(
            "MISMATCH rng.index: pkmn={d} gb={d}",
            .{ expected.state.rng.src.index, gb1.rng_index },
        );
    }
    for (0..9) |i| {
        const exp_val = expected.state.rng.src.seed[i];
        const gb_val = if (i < gb1.rng_index)
            5 *% gb1.rng_list[i] +% 1
        else
            gb1.rng_list[i];
        if (exp_val != gb_val) {
            return Diff.format(
                "MISMATCH rng.seed[{d}] (idx={d}): pkmn={d} gb_norm={d} (gb_raw={d})",
                .{ i, gb1.rng_index, exp_val, gb_val, gb1.rng_list[i] },
            );
        }
    }

    if (compareSide(
        "P1",
        expected.side(.P1),
        expected.team(.P1),
        if (pkmn.options.desyncs) expected.desync(.P1) else null,
        &gb1.player,
        &gb2.enemy,
        mode,
    )) |d| return d;
    if (compareSide(
        "P2",
        expected.side(.P2),
        expected.team(.P2),
        if (pkmn.options.desyncs) expected.desync(.P2) else null,
        &gb2.player,
        &gb1.enemy,
        mode,
    )) |d| return d;
    return null;
}

fn compareSide(
    label: []const u8,
    exp: *const Side,
    team: *const Team,
    desync: ?*const Desync,
    act: *const SideSnapshot,
    enemy: *const SideSnapshot,
    mode: CompareMode,
) ?Diff {
    const exp_active_idx = exp.order[0] - 1;
    if (exp_active_idx != act.active_index) {
        return Diff.format(
            "MISMATCH {s} active_index: pkmn={d} gb={d}",
            .{ label, exp_active_idx, act.active_index },
        );
    }

    const exp_stored = exp.stored();
    if (exp_stored.hp != act.active.hp) {
        return Diff.format(
            "MISMATCH {s} active.hp: pkmn={d} gb={d}",
            .{ label, exp_stored.hp, act.active.hp },
        );
    }
    if (mode == .turn or exp_stored.hp > 0) {
        if ((exp_stored.status & 0x7F) != act.active.status) {
            return Diff.format(
                "MISMATCH {s} active.status: pkmn=0x{x:0>2} gb=0x{x:0>2}",
                .{ label, exp_stored.status, act.active.status },
            );
        }
        const act_species = speciesFromDex(act.active.species);
        if (exp.active.species != act_species) {
            return Diff.format(
                "MISMATCH {s} active.species: pkmn={s} gb={s}",
                .{ label, @tagName(exp.active.species), @tagName(act_species) },
            );
        }
        const act_types = typesFromGb(act.active.type1, act.active.type2);
        if (!std.meta.eql(exp.active.types, act_types)) {
            return Diff.format(
                "MISMATCH {s} active.types: pkmn={any} gb={any}",
                .{ label, exp.active.types, act_types },
            );
        }
        const act_stats = statsFromGb(act.active.stats);
        if (!std.meta.eql(exp.active.stats, act_stats)) {
            return Diff.format(
                "MISMATCH {s} active.stats: pkmn={any} gb={any}",
                .{ label, exp.active.stats, act_stats },
            );
        }
        const act_boosts = boostsFromGb(act.active.boosts);
        if (!std.meta.eql(exp.active.boosts, act_boosts)) {
            return Diff.format(
                "MISMATCH {s} active.boosts: pkmn={any} gb={any}",
                .{ label, exp.active.boosts, act_boosts },
            );
        }
        const gb_active_moves = movesFromGb(act.active.moves);
        if (!std.meta.eql(exp.active.moves, gb_active_moves)) {
            return Diff.format(
                "MISMATCH {s} active.moves: pkmn={any} gb={any}",
                .{ label, exp.active.moves, gb_active_moves },
            );
        }
        if (desync) |d| {
            const gb_enemy_active_pp = [4]u8{
                enemy.active.moves[0].pp,
                enemy.active.moves[1].pp,
                enemy.active.moves[2].pp,
                enemy.active.moves[3].pp,
            };
            if (!std.mem.eql(u8, &d.active_pp, &gb_enemy_active_pp)) {
                return Diff.format(
                    "MISMATCH {s} enemy active_pp: pkmn={any} gb={any}",
                    .{ label, d.active_pp, gb_enemy_active_pp },
                );
            }
        }
        const act_disabled = moveFromRaw(act.active.disabled);
        if (exp.active.disabled != act_disabled) {
            return Diff.format(
                "MISMATCH {s} active.disabled: pkmn={s} gb={s}",
                .{ label, @tagName(exp.active.disabled), @tagName(act_disabled) },
            );
        }
        const act_vol = volatilesFromGb(act.active.volatiles);
        if (diffVolatiles(label, exp.active.volatiles, act_vol, mode == .end)) |d| return d;
        if (exp.active.volatiles.Bide and
            exp.active.volatiles.state != act.active.volatiles.bide_damage)
        {
            return Diff.format(
                "MISMATCH {s} bide.damage: pkmn={d} gb={d}",
                .{ label, exp.active.volatiles.state, act.active.volatiles.bide_damage },
            );
        }
    }

    // Compare stored party HP/status/PP (owner wPartyMon1..6PP and opponent wEnemyMon1..6PP)
    for (0..6) |i| {
        if (team.sets[i].species == .None) break;
        const gb_party_pp = [4]u8{
            act.pokemon[i].moves[0].pp,
            act.pokemon[i].moves[1].pp,
            act.pokemon[i].moves[2].pp,
            act.pokemon[i].moves[3].pp,
        };
        if (!std.mem.eql(u8, &exp.pokemon[i].pp, &gb_party_pp)) {
            return Diff.format(
                "MISMATCH {s} party[{d}].pp: pkmn={any} gb={any}",
                .{ label, i, exp.pokemon[i].pp, gb_party_pp },
            );
        }
        if (desync) |d| {
            const gb_enemy_party_pp = [4]u8{
                enemy.pokemon[i].moves[0].pp,
                enemy.pokemon[i].moves[1].pp,
                enemy.pokemon[i].moves[2].pp,
                enemy.pokemon[i].moves[3].pp,
            };
            if (!std.mem.eql(u8, &d.party_pp[i], &gb_enemy_party_pp)) {
                return Diff.format(
                    "MISMATCH {s} enemy party[{d}].pp: pkmn={any} gb={any}",
                    .{ label, i, d.party_pp[i], gb_enemy_party_pp },
                );
            }
        }
        if (i == exp_active_idx) continue;
        if (exp.pokemon[i].hp != act.pokemon[i].hp) {
            return Diff.format(
                "MISMATCH {s} party[{d}].hp: pkmn={d} gb={d}",
                .{ label, i, exp.pokemon[i].hp, act.pokemon[i].hp },
            );
        }
        if ((exp.pokemon[i].status & 0x7F) != act.pokemon[i].status) {
            return Diff.format(
                "MISMATCH {s} party[{d}].status: pkmn=0x{x:0>2} gb=0x{x:0>2}",
                .{ label, i, exp.pokemon[i].status, act.pokemon[i].status },
            );
        }
        for (0..4) |m_idx| {
            const act_mv = moveFromRaw(act.pokemon[i].moves[m_idx].id);
            if (team.sets[i].moves[m_idx] != act_mv) {
                return Diff.format(
                    "MISMATCH {s} party[{d}].moves[{d}]: pkmn={s} gb={s}",
                    .{ label, i, m_idx, @tagName(team.sets[i].moves[m_idx]), @tagName(act_mv) },
                );
            }
        }
    }
    return null;
}

fn diffVolatiles(label: []const u8, lhs: Volatiles, rhs: Volatiles, at_end: bool) ?Diff {
    const bool_fields = .{
        "Bide",        "Thrashing",    "MultiHit",  "Flinch",    "Charging",
        "Binding",     "Invulnerable", "Confusion", "Mist",      "FocusEnergy",
        "Substitute",  "Recharging",   "Rage",      "LeechSeed", "Toxic",
        "LightScreen", "Reflect",      "Transform",
    };
    inline for (bool_fields) |field| {
        const dead = comptime std.mem.eql(u8, field, "Flinch") or
            std.mem.eql(u8, field, "Recharging");
        if ((!dead or !at_end) and @field(lhs, field) != @field(rhs, field)) {
            return Diff.format(
                "MISMATCH {s} volatiles.{s}: pkmn={} gb={}",
                .{ label, field, @field(lhs, field), @field(rhs, field) },
            );
        }
    }
    if (lhs.Confusion and lhs.confusion != rhs.confusion) {
        return Diff.format(
            "MISMATCH {s} volatiles.confusion: pkmn={d} gb={d}",
            .{ label, lhs.confusion, rhs.confusion },
        );
    }
    if ((lhs.Bide or lhs.Thrashing or lhs.Binding) and lhs.attacks != rhs.attacks) {
        return Diff.format(
            "MISMATCH {s} volatiles.attacks: pkmn={d} gb={d}",
            .{ label, lhs.attacks, rhs.attacks },
        );
    }
    if (lhs.Substitute and lhs.substitute != rhs.substitute) {
        return Diff.format(
            "MISMATCH {s} volatiles.substitute: pkmn={d} gb={d}",
            .{ label, lhs.substitute, rhs.substitute },
        );
    }
    if (lhs.disable_move != rhs.disable_move or lhs.disable_duration != rhs.disable_duration) {
        return Diff.format(
            "MISMATCH {s} volatiles.disable: pkmn=({d},{d}) gb=({d},{d})",
            .{
                label,            lhs.disable_move,     lhs.disable_duration,
                rhs.disable_move, rhs.disable_duration,
            },
        );
    }
    if (lhs.Toxic and lhs.toxic != rhs.toxic) {
        return Diff.format(
            "MISMATCH {s} volatiles.toxic: pkmn={d} gb={d}",
            .{ label, lhs.toxic, rhs.toxic },
        );
    }
    return null;
}
