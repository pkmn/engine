const emu = @import("emu");
const pkmn = @import("pkmn");

const pokered = emu.pokered;
const ArgType = pkmn.protocol.ArgType;
const Cant = pkmn.protocol.Cant;
const CureStatus = pkmn.protocol.CureStatus;
const Damage = pkmn.protocol.Damage;
const Diff = pokered.Diff;
const Event = pokered.Event;
const EventList = pokered.EventList;
const Heal = pkmn.protocol.Heal;
const MoveArg = pkmn.protocol.Move;
const Start = pkmn.protocol.Start;
const Status = pkmn.gen1.Status;
const StatusArg = pkmn.protocol.Status;
const TextLog = pokered.TextLog;
const TextSymbols = pokered.TextSymbols;

// Decodes a Gen 1 -Dlog binary protocol stream into verifiable pokered.EventList markers.
// Returns a Diff if the byte stream is malformed or truncated.
pub fn extractFromPkmn(bytes: []const u8) union(enum) { ok: EventList, err: Diff } {
    var out: EventList = .{};
    var i: usize = 0;
    while (i < bytes.len) {
        const tag: ArgType = @fromBackingInt(@intCast(bytes[i]));
        i += 1;
        switch (tag) {
            .None => {},
            .LastStill, .LastMiss, .Tie, .FieldActivate => {},
            .ClearAllBoost => out.push(.clear_all_boost),
            .OHKO => out.push(.ohko),
            .Turn => {
                if (i + 2 > bytes.len) return .{ .err = Diff.format("LOG truncated Turn", .{}) };
                i += 2;
            },
            .Win => {
                if (i + 1 > bytes.len) return .{ .err = Diff.format("LOG truncated Win", .{}) };
                i += 1;
            },
            .Faint => {
                if (i + 1 > bytes.len) return .{ .err = Diff.format("LOG truncated Faint", .{}) };
                out.faints += 1;
                i += 1;
            },
            .Miss, .MustRecharge => {
                if (i + 1 > bytes.len) {
                    return .{ .err = Diff.format("LOG truncated {s}", .{@tagName(tag)}) };
                }
                i += 1;
            },
            .Crit => {
                if (i + 1 > bytes.len) return .{ .err = Diff.format("LOG truncated Crit", .{}) };
                out.push(.crit);
                i += 1;
            },
            .SuperEffective => {
                if (i + 1 > bytes.len) {
                    return .{ .err = Diff.format("LOG truncated SuperEffective", .{}) };
                }
                out.pushEff(.super_effective);
                i += 1;
            },
            .Resisted => {
                if (i + 1 > bytes.len) {
                    return .{ .err = Diff.format("LOG truncated Resisted", .{}) };
                }
                out.pushEff(.resisted);
                i += 1;
            },
            .Transform => {
                if (i + 2 > bytes.len) {
                    return .{ .err = Diff.format("LOG truncated Transform", .{}) };
                }
                out.push(.transform);
                i += 2;
            },
            .Immune, .Fail, .HitCount, .Prepare => {
                if (i + 2 > bytes.len) {
                    return .{ .err = Diff.format("LOG truncated {s}", .{@tagName(tag)}) };
                }
                i += 2;
            },
            .End => {
                if (i + 2 > bytes.len) {
                    return .{ .err = Diff.format("LOG truncated End", .{}) };
                }
                const reason: pkmn.protocol.End = @fromBackingInt(@intCast(bytes[i + 1]));
                if (reason == .Confusion) out.push(.confused_no_more);
                i += 2;
            },
            .Boost => {
                if (i + 3 > bytes.len) return .{ .err = Diff.format("LOG truncated Boost", .{}) };
                i += 3;
            },
            .Switch, .Drag => {
                if (i + 8 > bytes.len) return .{ .err = Diff.format("LOG truncated Switch", .{}) };
                i += 8;
            },
            .Move => {
                if (i + 4 > bytes.len) return .{ .err = Diff.format("LOG truncated Move", .{}) };
                if (bytes[i + 1] == @backingInt(pkmn.gen1.Move.Counter)) out.counter_uses += 1;
                const kind: MoveArg = @fromBackingInt(@intCast(bytes[i + 3]));
                i += 4;
                if (kind == .From) {
                    if (i + 1 > bytes.len) {
                        return .{ .err = Diff.format("LOG truncated Move.From", .{}) };
                    }
                    i += 1;
                }
            },
            .Cant => {
                if (i + 2 > bytes.len) return .{ .err = Diff.format("LOG truncated Cant", .{}) };
                const reason: Cant = @fromBackingInt(@intCast(bytes[i + 1]));
                i += 2;
                switch (reason) {
                    .Disable => {
                        if (i + 1 > bytes.len) {
                            return .{ .err = Diff.format("LOG truncated Cant.Disable", .{}) };
                        }
                        i += 1;
                    },
                    .Recharge => out.push(.cant_recharge),
                    .Paralysis => out.push(.cant_paralysis),
                    .Sleep => out.push(.cant_sleep),
                    .Freeze => out.push(.cant_freeze),
                    .Flinch => out.push(.cant_flinch),
                    else => {},
                }
            },
            .Damage => {
                if (i + 7 > bytes.len) return .{ .err = Diff.format("LOG truncated Damage", .{}) };
                const reason: Damage = @fromBackingInt(@intCast(bytes[i + 6]));
                i += 7;
                switch (reason) {
                    .Poison => out.push(.hurt_poison),
                    .Burn => out.push(.hurt_burn),
                    .LeechSeed => out.push(.hurt_leech_seed),
                    else => {},
                }
            },
            .Heal => {
                if (i + 7 > bytes.len) return .{ .err = Diff.format("LOG truncated Heal", .{}) };
                const reason: Heal = @fromBackingInt(@intCast(bytes[i + 6]));
                i += 7;
                if (reason == .Drain) {
                    if (i + 1 > bytes.len) {
                        return .{ .err = Diff.format("LOG truncated Heal.Drain", .{}) };
                    }
                    i += 1;
                }
            },
            .Status => {
                if (i + 3 > bytes.len) return .{ .err = Diff.format("LOG truncated Status", .{}) };
                const reason: StatusArg = @fromBackingInt(@intCast(bytes[i + 2]));
                i += 3;
                if (reason == .From) {
                    if (i + 1 > bytes.len) {
                        return .{ .err = Diff.format("LOG truncated Status.From", .{}) };
                    }
                    i += 1;
                }
            },
            .CureStatus => {
                if (i + 3 > bytes.len) {
                    return .{ .err = Diff.format("LOG truncated CureStatus", .{}) };
                }
                const val = bytes[i + 1];
                const reason: CureStatus = @fromBackingInt(@intCast(bytes[i + 2]));
                i += 3;
                if (reason == .Message) {
                    if (Status.is(val, .SLP)) {
                        out.push(.woke_up);
                    } else if (Status.is(val, .FRZ)) {
                        out.push(.defrost);
                    }
                }
            },
            .Activate => {
                if (i + 2 > bytes.len) {
                    return .{ .err = Diff.format("LOG truncated Activate", .{}) };
                }
                const reason: pkmn.protocol.Activate = @fromBackingInt(@intCast(bytes[i + 1]));
                i += 2;
                if (reason == .Confusion) {
                    out.push(.is_confused);
                } else if (reason == .SubstituteBlock or reason == .Magnitude) {
                    if (i + 1 > bytes.len) {
                        return .{ .err = Diff.format("LOG truncated Activate arg", .{}) };
                    }
                    i += 1;
                } else if (reason == .Spite) {
                    if (i + 2 > bytes.len) {
                        return .{ .err = Diff.format("LOG truncated Activate.Spite", .{}) };
                    }
                    i += 2;
                }
            },
            .Start => {
                if (i + 2 > bytes.len) return .{ .err = Diff.format("LOG truncated Start", .{}) };
                const reason: Start = @fromBackingInt(@intCast(bytes[i + 1]));
                i += 2;
                if (reason == .Disable) {
                    out.push(.disable_start);
                    if (i + 1 > bytes.len) {
                        return .{ .err = Diff.format("LOG truncated Start.Disable", .{}) };
                    }
                    i += 1;
                } else if (reason == .Mimic or reason == .Encore) {
                    if (i + 1 > bytes.len) {
                        return .{ .err = Diff.format("LOG truncated Start arg", .{}) };
                    }
                    i += 1;
                } else if (reason == .TypeChange) {
                    if (i + 2 > bytes.len) {
                        return .{ .err = Diff.format("LOG truncated Start.TypeChange", .{}) };
                    }
                    i += 2;
                }
            },
            else => {
                return .{
                    .err = Diff.format("LOG unexpected Gen 1 ArgType: {s}", .{@tagName(tag)}),
                };
            },
        }
    }
    return .{ .ok = out };
}

// Verifies pkmn's -Dlog binary protocol stream matches gb1's PrintText event sequence.
pub fn compareLogs(
    text_syms: *const TextSymbols,
    pkmn_bytes: []const u8,
    gb1_log: *const TextLog,
) ?Diff {
    if (!pkmn.options.log) return null;

    const pkmn_ev = switch (extractFromPkmn(pkmn_bytes)) {
        .ok => |ev| ev,
        .err => |d| return d,
    };
    const gb_ev = text_syms.extract(gb1_log);

    // Compare ordered events. pokered runs CriticalHitTest before HandleCounterMove and prints
    // cosmetic CriticalHitText on a landing Counter even though Counter damage ignores crits
    // (pkmn intentionally treats Counter's crit roll as spurious and omits |-crit|).
    if (!eventsMatch(pkmn_ev.slice(), gb_ev.slice(), pkmn_ev.counter_uses)) {
        return Diff.format(
            "LOG MISMATCH events: pkmn={any} gb={any}",
            .{ pkmn_ev.slice(), gb_ev.slice() },
        );
    }
    // Every net SE/NVE logged by pkmn must appear in order in gb's PrintText stream
    // (pokered additionally prints spurious SE/NVE on net-neutral (SE, NVE) dual-type hits).
    var g_idx: usize = 0;
    for (pkmn_ev.effSlice()) |pe| {
        var found = false;
        while (g_idx < gb_ev.eff_len) : (g_idx += 1) {
            if (gb_ev.effs[g_idx] == pe) {
                g_idx += 1;
                found = true;
                break;
            }
        }
        if (!found) {
            return Diff.format(
                "LOG MISMATCH effectiveness: pkmn={any} gb={any}",
                .{ pkmn_ev.effSlice(), gb_ev.effSlice() },
            );
        }
    }
    // Every faint text printed by gb1 must be logged by pkmn (double-KO blackout suppresses
    // EnemyMonFaintedText on pokered, so gb_ev.faints <= pkmn_ev.faints is expected there).
    if (gb_ev.faints > pkmn_ev.faints) {
        return Diff.format(
            "LOG MISMATCH faints: pkmn={d} gb={d}",
            .{ pkmn_ev.faints, gb_ev.faints },
        );
    }
    return null;
}

fn eventsMatch(pkmn_ev: []const Event, gb_ev: []const Event, allowed_extra_crits: u8) bool {
    var pi: usize = 0;
    var gi: usize = 0;
    var extra: u8 = 0;
    while (pi < pkmn_ev.len and gi < gb_ev.len) {
        if (pkmn_ev[pi] == gb_ev[gi]) {
            pi += 1;
            gi += 1;
        } else if (gb_ev[gi] == .crit and extra < allowed_extra_crits) {
            extra += 1;
            gi += 1;
        } else {
            return false;
        }
    }
    while (gi < gb_ev.len and gb_ev[gi] == .crit and extra < allowed_extra_crits) {
        extra += 1;
        gi += 1;
    }
    return pi == pkmn_ev.len and gi == gb_ev.len;
}
