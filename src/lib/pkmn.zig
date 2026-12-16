/// Configured Options for the pkmn package.
pub const options = @import("common/options.zig");
/// Configures the behavior of the pkmn package.
pub const Options = options.Options;

/// The minimum size in bytes required to hold all choice options.
pub const MAX_CHOICES = gen1.MAX_CHOICES;
/// The optimal size in bytes required to hold all choice options.
/// At least as large as `MAX_CHOICES`.
pub const CHOICES_SIZE = gen1.CHOICES_SIZE;
/// The maximum number of bytes possibly logged by a single update (depends on `options.showdown`;
/// see `docs/PROTOCOL.md#size` for details).
pub const MAX_LOGS = gen1.MAX_LOGS;
/// The optimal size in bytes required to hold the largest amount of log data possible from a
/// single update. At least as large as `MAX_LOGS` (512 bytes; 256 bytes is recommended in practice
/// — see `docs/PROTOCOL.md#size`).
pub const LOGS_SIZE = gen1.LOGS_SIZE;

/// Representation of one of the battle's participants.
pub const Player = @import("common/data.zig").Player;
/// A choice made by a player during battle.
pub const Choice = @import("common/data.zig").Choice;
/// The result of the battle - all results other than 'None' should be
/// considered terminal.
pub const Result = @import("common/data.zig").Result;

/// Helpers for working with bit-packed arrays of non-powers-of-2 types.
pub const Array = @import("common/array.zig").Array;
/// Optimized optional representation which stores the empty None value as a sentinel.
pub const Optional = @import("common/optional.zig").Optional;

/// Pokémon Showdown's RNG (backed by a Generation V & VI RNG).
pub const PSRNG = @import("common/rng.zig").PSRNG;

/// Namespace for helpers related to protocol message logging.
pub const protocol = if (options.internal) @import("common/protocol.zig") else struct {
    /// Logs protocol information to its `WriterT` during a battle update when
    /// `options.log` is enabled.
    pub const Log = @import("common/protocol.zig").Log;
    /// `Log` type backed by the optimized `Writer`. Intended to be intialized with
    /// a `LOGS_SIZE`-sized buffer.
    pub const FixedLog = @import("common/protocol.zig").FixedLog;
    /// Minimal logging helper optimized for efficiently writing the individual
    /// protocol bytes into a fixed buffer. Note that this is **not** a
    /// `std.Io.Writer` and should not be used for general purpose writing.
    pub const Writer = @import("common/protocol.zig").Writer;
    /// Null object pattern implementation of `Log` backed by a null writer.
    /// Ignores anything sent to it, though protocol logging should additionally
    /// be turned off entirely with `options.log`.
    pub const NULL = @import("common/protocol.zig").NULL;
};

/// Specialization of a rational number used by the engine to compute probabilties.
pub const Rational = @import("common/rational.zig").Rational;

/// Namespace for cross-generation battle-related types.
pub const battle = @import("common/battle.zig");

/// Namespace for Generation I Pokémon.
pub const gen1 = struct {
    const data = @import("gen1/data.zig");
    /// The minimum size in bytes required to hold all Generation I choice options.
    pub const MAX_CHOICES = data.MAX_CHOICES;
    /// The maximum number of bytes possibly logged by a single Generation I update (271 on
    /// cartridge, 289 in `-Dshowdown` mode; see `docs/PROTOCOL.md#generation-i`).
    pub const MAX_LOGS = data.MAX_LOGS;
    /// The optimal size in bytes required to hold all Generation I choice options.
    /// At least as large as MAX_CHOICES.
    pub const CHOICES_SIZE = data.CHOICES_SIZE;
    /// The optimal size in bytes required to hold the largest amount of log data possible from a
    /// single Generation I update. At least as large as `MAX_LOGS` (512 bytes; 256 bytes is
    /// recommended in practice — see `docs/PROTOCOL.md#generation-i`).
    pub const LOGS_SIZE = data.LOGS_SIZE;
    ///  Null object pattern implementation of pkmn.battle.Options for Generation I.
    pub const NULL = data.NULL;
    /// The pseudo random number generator used by Generation I.
    pub const PRNG = data.PRNG;
    /// Representation of a Generation I battle.
    pub const Battle = data.Battle;
    /// Representation of the mutable state of a Generation I battle.
    pub const State = data.State;
    /// Opponent-side cartridge WRAM required to detect Generation I link-battle desyncs.
    pub const Desync = data.Desync;
    /// Representation of one side of a Generation I Pokémon battle.
    pub const Side = data.Side;
    /// Mutable party-slot state for a single Generation I Pokémon.
    pub const Pokemon = data.Pokemon;
    /// Immutable team definitions for both players of a Generation I battle.
    pub const Teams = data.Teams;
    /// Immutable team definition for a single player in a Generation I battle.
    pub const Team = data.Team;
    /// Representation of the state for single Generation I Pokémon while active in battle.
    pub const ActivePokemon = data.ActivePokemon;
    /// Immutable static set definition for a single Generation I Pokémon.
    pub const Set = data.Set;
    /// Representation of a Generation I Pokémon's move slot while active in battle.
    pub const MoveSlot = data.MoveSlot;
    /// Bitfield helpers for a Generation I & II move PP byte.
    pub const PP = data.PP;
    /// Details required to detect desyncs based on the move last selected/executed by players.
    pub const MoveDetails = data.MoveDetails;
    /// Bitfield representation of a Generation I & II Pokémon's major status condition.
    pub const Status = data.Status;
    /// Bitfield representation of volatile statuses and associated data in Generation I.
    pub const Volatiles = data.Volatiles;
    /// Representation of a Pokémon's stats in Generation I.
    pub const Stats = data.Stats;
    /// Representation of a Pokémon's boosts in Generation I.
    pub const Boosts = data.Boosts;
    /// Representation of a Generation I Pokémon move.
    pub const Move = data.Move;
    /// Representation of a Generation I Pokémon species.
    pub const Species = data.Species;
    /// Representation of a Generation I type in Pokémon.
    pub const Type = data.Type;
    /// Representation of a Generation I Pokémon's typing.
    pub const Types = data.Types;
    /// Modifiers for the effectiveness of a type vs. another type in Pokémon.
    pub const Effectiveness = data.Effectiveness;
    /// Representation of a Generation I Pokémon's determinant values.
    pub const DVs = data.DVs;

    /// Tracks chance actions and their associated probability during a
    /// Generation I battle update when `options.chance` is enabled.
    pub const Chance = @import("gen1/chance.zig").Chance;
    /// Namespace for types associated with tracking Generation I Pokémon chance outcomes.
    pub const chance = struct {
        /// Actions taken by a hypothetical "chance player" that convey
        /// information about which RNG events were observed during a Generation
        /// I battle `update`. This can additionally be provided as input to the
        /// `update` call via the `Calc` when `options.calc` is enabled to
        /// override the normal behavior of the RNG in order to force specific
        /// outcomes.
        pub const Actions = @import("gen1/chance.zig").Actions;
        /// Information about the RNG that was observed during a Generation I
        /// battle `update` for a single player.
        pub const Action = @import("gen1/chance.zig").Action;
        /// TODO
        pub const Durations = @import("gen1/chance.zig").Durations;
        /// TODO
        pub const Duration = @import("gen1/chance.zig").Duration;
        /// Null object pattern implementation of Generation I `Chance` which
        /// does nothing, though chance tracking should additionally be turned
        /// off entirely via `options.chance`.
        pub const NULL = @import("gen1/chance.zig").NULL;
    };
    /// Allows for forcing the value of specific RNG events during a Generation I battle `update`
    /// via `overrides` and tracks `summaries` of information relevant to damage calculation.
    pub const Calc = @import("gen1/calc.zig").Calc;
    /// Namespace for types associated with supported Generation I Pokémon damage calc features.
    pub const calc = if (options.internal) @import("gen1/calc.zig") else struct {
        /// Information relevant to damage calculation that occured during a Generation I
        /// battle `update`.
        pub const Summaries = @import("gen1/calc.zig").Summaries;
        /// Information relevant to damage calculation that occured during a Generation I
        /// battle `update` for a single player.
        pub const Summary = @import("gen1/calc.zig").Summary;
        /// Null object pattern implementation of Generation I `Calc` which does nothing,
        /// though damage calculator support should additionally be turned off
        /// entirely via `options.calc`.
        pub const NULL = @import("gen1/calc.zig").NULL;
        /// TODO
        pub const MAX_FRONTIER = @import("gen1/calc.zig").MAX_FRONTIER;
        /// TODO
        pub const Rolls = @import("gen1/calc.zig").Rolls;
    };
    /// Provides helpers for initializing Generation I Pokémon battles.
    pub const helpers = @import("gen1/helpers.zig");
};

/// TODO
pub const gen2 = struct {
    const data = @import("gen2/data.zig");
    pub const MAX_CHOICES = data.MAX_CHOICES;
    pub const MAX_LOGS = data.MAX_LOGS;
    pub const CHOICES_SIZE = data.CHOICES_SIZE;
    pub const LOGS_SIZE = data.LOGS_SIZE;
    pub const NULL = data.NULL;
    pub const PRNG = data.PRNG;
    pub const Battle = data.Battle;
    pub const State = data.State;
    pub const Field = data.Field;
    pub const Weather = data.Weather;
    pub const Side = data.Side;
    pub const Pokemon = data.Pokemon;
    pub const Teams = data.Teams;
    pub const Team = data.Team;
    pub const ActivePokemon = data.ActivePokemon;
    pub const Set = data.Set;
    pub const Gender = data.Gender;
    pub const DVs = data.DVs;
    pub const MoveSlot = data.MoveSlot;
    pub const PP = data.PP;
    pub const Status = data.Status;
    pub const TriAttack = data.TriAttack;
    pub const Volatiles = data.Volatiles;
    pub const Stats = data.Stats;
    pub const Boosts = data.Boosts;
    pub const Item = data.Item;
    pub const Move = data.Move;
    pub const Species = data.Species;
    pub const Type = data.Type;
    pub const Types = data.Types;
    pub const Effectiveness = data.Effectiveness;

    pub const Chance = @import("gen2/chance.zig").Chance;
    pub const chance = struct {
        pub const Actions = @import("gen2/chance.zig").Actions;
        pub const Action = @import("gen2/chance.zig").Action;
        pub const NULL = @import("gen2/chance.zig").NULL;
    };
    pub const Calc = @import("gen2/calc.zig").Calc;
    pub const calc = if (options.internal) @import("gen2/calc.zig") else struct {
        pub const Summaries = @import("gen2/calc.zig").Summaries;
        pub const Summary = @import("gen2/calc.zig").Summary;
        pub const NULL = @import("gen2/calc.zig").NULL;
    };
    pub const helpers = @import("gen2/helpers.zig");
};

// Internal APIs used by other pkmn libraries, not actually part of the public API.
pub const js = if (options.internal) @import("common/js.zig") else {};
pub const util = if (options.internal) @import("common/util.zig") else {};
pub const bindings = if (options.internal) struct {
    pub const c = @import("bindings/c.zig");
    pub const node = @import("bindings/node.zig");
    pub const wasm = @import("bindings/wasm.zig");
} else {};
