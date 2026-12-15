const build_options = @import("build_options");
const root = @import("root");

/// Configures the behavior of the pkmn package.
pub const Options = struct {
    showdown: ?bool = null,
    log: ?bool = null,
    chance: ?bool = null,
    calc: ?bool = null,
    desyncs: ?bool = null,
    mod: ?bool = null,
    advance: ?bool = null,
    ebc: ?bool = null,
    key: ?bool = null,
    miss: ?bool = null,
    overwrite: ?bool = null,
    internal: ?bool = null,
};

/// Whether or not Pokémon Showdown compatibility mode is enabled.
pub const showdown = get("showdown", false);
/// Whether or not protocol message logging is enabled.
pub const log = get("log", false);
/// Whether or not update probability tracking is enabled.
pub const chance = get("chance", false);
/// Whether or not damage calculator support is enabled.
pub const calc = get("calc", false);
/// Whether or not cartridge link-battle desyncs are enabled (defaults to `!mod`).
pub const desyncs = init: {
    if (mod and explicit("desyncs") == true) {
        @compileError(if (showdown)
            "option desyncs (true) is incompatible with showdown (true)."
        else
            "option desyncs (true) is incompatible with mod (true).");
    }
    break :init get("desyncs", !mod);
};

pub const mod = init: {
    if (showdown and explicit("mod") == false) {
        @compileError("option mod (false) is incompatible with showdown (true).");
    }
    break :init showdown or get("mod", false);
};
pub const advance = get("advance", true);
pub const ebc = get("ebc", true);
pub const key = get("key", false);
pub const miss = get("miss", true);
pub const overwrite = get("overwrite", true);
pub const internal = get("internal", false);

fn get(comptime name: []const u8, default: bool) bool {
    return explicit(name) orelse default;
}

fn explicit(comptime name: []const u8) ?bool {
    var build_enable: ?bool = null;
    var root_enable: ?bool = null;

    if (@hasDecl(root, "pkmn_options")) {
        root_enable = @field(@as(Options, root.pkmn_options), name);
    }
    if (@hasDecl(build_options, name)) {
        build_enable = @as(?bool, @field(build_options, name));
    }
    if (build_enable != null and root_enable != null) {
        if (build_enable.? != root_enable.?) {
            const r = name ++ " (" ++ (if (root_enable.?) "true" else "false") ++ ")";
            const b = name ++ " (" ++ (if (build_enable.?) "true" else "false") ++ ")";
            @compileError("root decl pkmn_options." ++ r ++ " != build option " ++ b ++ ".");
        }
    }

    return root_enable orelse build_enable;
}
