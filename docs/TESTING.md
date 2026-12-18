# Testing

In addition to [unit tests](#unit), the code in [`src/test`](../src/test) contains harnesses for
[integration testing](#integration) and [benchmarking](#benchmark) against Pokémon Showdown.

## Unit

Due to the various build options (e.g. `-Dshowdown` or `-Dlog`) and the stochastic nature of Pokémon
as a game, testing the pkmn engine requires a little extra work. Helper functions exist to remove
the majority of the boilerplate from the library's unit tests:

- `Test`: the main helper type for testing, a test can be initialized with `Test(rolls).init(p1,
  p2)` (`Test.deinit()` should be `defer`-ed immediately after initialization to free resources),
  expected updates and logs can be tracked on the `expected` fields and finally the `actual` state
  can be `verify`-ed at the end of the test. `expectProbability` can be used to check probabilities
  when `-Dchance` is enabled, and if `-Dcalc` is also enabled each update gets rerun on the original
  state with the chance actions from the original update used as overrides to ensure all RNG is
  accounted for.
- `Battle.fixed`: under the hood, `Test` uses this helper to create a battle with a `FixedRNG` that
  returns a fixed sequence of results ("rolls") - this provides complete control over whether or not
  events should occur. One problem is that `-Dshowdown` Pokemon Showdown compatibility mode requires
  a different number and order of rolls, meaning both must be specified. Furthermore, at the end of
  the test it's important to verify that all of the rolls provided were actually required with `try
  expect(battle.rng.exhausted())` - unexpectedly unused rolls could point to bugs (`Test.verify()`
  automatically checks that the `rng` is exhausted).

### Patches

The pkmn engine aims to match Pokémon Showdown when run in `-Dshowdown` compatibility mode, but
unfortunately it's impossible to match Pokémon Showdown's behavior without also duplicating its
incorrect architecture and event/handler/action system due to how this architecture results in many
artificial "speed ties" which cause RNG frame advances. This is deemed to be out of scope for the
pkmn engine, as it seeks to match Pokémon Showdown purely for practical reasons (to leverage for
integration testing purposes/to provide more "accurate" playouts for AI applications built to play
on Pokémon Showdown) only, and adding the byzantine logic and fields required to be able to
perfectly replicate Pokémon Showdown's bugs simply distracts from the goal of building an optimal
Pokémon battle engine.

In order to reconcile this, the pkmn engine instead aims to match a *patched* version of Pokémon
Showdown, where minimal changes have been made to Pokémon Showdown to improve correctness and
eliminate unnecessary nondeterministic elements:

- `Battle#eachEvent` and `Battle#fieldEvent` have been changed to not perform a
  `Battle#speedSort` in Generation I and II, which should result in events being executed in the
  order they're added, ultimately resulting in Player 1's events occurring before Player 2's
  regardless of speed, effectively recreating the cartridge's default "host" ordering semantics
- `BattleQueue#insertChoice` is patched to also obey "host" ordering in Generation I and II
- "priorities" have been added to various handler functions to break speed ties and ensure that
  there either no unnecessary rolls or events deterministically get resolved in the order they're
  resolved on the cartridge

These patches do **not** fix Pokémon Showdown implementation bugs beyond a subset of speed tie
semantics, and do **not** fix all issues regarding unnecessary RNG frame advances from speed ties
(e.g. moves with a `beforeTurnCallback` on Pokémon Showdown still potentially result in speed tie
rolls), they simply aim to make minimally intrusive changes that allow for Pokémon Showdown behavior
to be reproduced by the pkmn engine. These patches should also strictly result in a performance
improvement compared to vanilla Pokémon Showdown, as they cause Pokémon Showdown to perform less
sorting and RNG frame advances than it otherwise would, which effectively
["steelmans"](https://en.wikipedia.org/wiki/Straw_man#Steelmanning) the implementation for
benchmarking purposes.

### `showdown`

In order to verify Pokémon Showdown's behavior, many of the pkmn engine's unit tests are mirrored in
the [`showdown`](../src/test/showdown/) directory. It should be emphasized that these are tests
against [patched](#patches) Pokémon Showdown, **not** the pkmn engine (engine code isn't being
tested). Pokémon Showdown's own unit tests are inadequate for the pkmn engine's purposes as they
mostly cover the latest generation, don't use a fixed RNG, and don't verify logs (both of which
are crucial for matching Pokémon Showdown's RNG and output).

### Guidelines

The following guidelines should be taken into consideration when adding new unit tests:

1. Support should be added to the [`generate`](../src/tools/generate.ts) tool for the generation in
  question - `npm run generate  -- tests <GEN>` is used to first generate stubs for all of the
  effects that need to be tested (the generated stubs need to be massaged quite a bit, but serve as
  a good first rough draft).
2. Tests should be ordered such that they match the order from previous generations as closely as
   possible, and new effects should be grouped with similar effects. General engine/battle flow test
   cases should also be preserved from past generations where applicable.
3. Effects should have all of the behavior outlined in their descriptions on
   [Bulbapedia](https://bulbapedia.bulbagarden.net) and [Smogon](https://smogon.com/dex) tested
   (though these sources shouldn't be assumed to be correct). Additionally, any reported Pokémon
   Showdown bugs and all documented cartridge glitches should be tested.
4. Copy as much as possible from previous generations' test cases - preserving the original test
   makes it easier to see how much of the behavior has changed vs. remained over the generations. If
   the behavior has significantly diverged then coming up with a brand new test case might be
   preferable.
5. Ideally, every species, item, move, ability, etc should show up at least once in the test file -
   try to use as diverse a range of options as possible, though prefer movesets which are "natural"
   (choose similarly tiered species using moves that occur in their movesets, prefer that
   "signature" [moves](https://bulbapedia.bulbagarden.net/wiki/Signature_move) and
   [abilities](https://bulbapedia.bulbagarden.net/wiki/Signature_Ability) are present on the
   correct evolutionary lines, etc).
6. If creating a test for a Pokémon Showdown bug or a video demonstrating a glitch, prefer to match
   the original reproduction's setup.
7. Prefer most tests use the "default" stats (level 100, full stat experience in Generation I & II
   and no Effort Values in Generation III+, etc).
8. Long test cases that demonstrate the majority of an effects behavior are preferable to
   individually scoped testing (this is contrary to most testing best practices, but minimizing the
   amount of setup necessary is deemed preferable to the alternative).
9. For complex effects which interact with a wide variety of other effects (e/g. Substitute, Baton
   Pass), prefer to test just the "base" functionality in the complex effect's test case and its
   various interactions with other effects in the test case demonstrating the other effect's
   behavior.
10. Avoid unnecessary rolls and log messages. Fall back on moves like Splash where reasonable and
    avoid test setups involving speed ties unless speed ties are specifically being tested.
11. Avoid performing artificial alterations of the battle state mid-test unless required. Tests
    which require status should acquire it as part of the test (Pokémon Showdown's cleric clause
    means starting the battle with status is difficult), and HP/PP should ideally be manipulated
    before the test begins.
12. Minimize the number of sub-tests that are created - they should only be necessary if they
    involve a vastly different setup than the primary test case.
13. If behavior differs in single vs. double battle styles, test both. Otherwise choose a mix of
    single and double battles for testing.

## Integration

The [integration test](../src/test/integration.test.ts) exists to ensure the pkmn engine compiled in
Pokémon Showdown compatibility mode with `-Dshowdown` produces comparable output to
[patched](#patches) Pokémon Showdown. For each supported generation, both Pokémon Showdown and the
pkmn engine are run with an
[`ExhaustiveRunner`](https://github.com/smogon/pokemon-showdown/blob/master/sim/tools/exhaustive-runner.ts)
that attempts to use as many different effects as possible in the battles it randomly simulates and
the results are collected. While Pokémon Showdown always produces its text protocol streams, pkmn
must be built specially to opt-in to introspection support (`-Dlog`).

The pkmn [binary protocol](PROTOCOL.md) isn't expected to be equivalent to Pokémon Showdown for
several reasons:

- pkmn doesn't have any notion of a
  ['format'](https://github.com/smogon/pokemon-showdown/blob/master/config/formats.ts) or [custom
  'rules'](https://github.com/smogon/pokemon-showdown/blob/master/config/CUSTOM-RULES.md)
- the ordering of keyword arguments in Pokémon Showdown isn't strictly defined
- several of Pokémon Showdown's protocol messages are redundant/implementation specific
- pkmn always returns a single "stream" and always includes exact HP (i.e. Pokémon Showdown's
  "omniscient" stream) - other streams of information must be computed from this
- [despite what it may claim](https://pokemonshowdown.com/pages/rng), Pokémon Showdown does **not**
  implement the correct pseudo-random number generator for each format (it implements the Generation
  V & VI PRNG and applies it to all generations and performs a different amount of calls, with
  different arguments and in different order than the cartridge)

The integration test contains logic to configure Pokémon Showdown to produce the correct results and
for massaging the output from the pkmn engine into something which can be compared to Pokémon
Showdown. Care is taken to ensure that where they disagree the actual cartridge decompilations are
used as the arbiter of correctness, and in Generation I default cartridge mode is additionally
verified directly against compiled retail cartridge code via the [cartridge](#cartridge) harness.

Most integration test failures result in new unit tests being added, though the failing logs are
also saved as [fixtures](../src/test/regression/fixtures) which can then be replayed to protect
against [regressions](../src/test/regression/). The integration test also supports being run in
standalone mode for various durations, e.g. `npm run integration -- --duration=15m --threads=4`
which can be useful for [fuzzing](#fuzz) purposes.

### Cartridge

To verify Generation I cartridge mode (`-Dshowdown=false`, the default) directly against retail
machine code rather than Pokémon Showdown, [`src/test/cartridge/gen1`](../src/test/cartridge/gen1)
bridges `pkmn.gen1.Battle` to [`pkmn/emu`](https://github.com/pkmn/emu) (fetched lazily via
[`build.zig.zon`](../build.zig.zon)), which provides both the headless Sharp SM83 Game Boy emulator
(`emu.gb`) and the fast `pret/pokered` link-battle driver (`emu.pokered`) that runs two unmodified
`pokered.gbc` instances in lockstep.

- **ROM assembly:** `pret/pokered` and host-matched prebuilt `gbdev/rgbds` release archives are
  pinned as lazy dependencies inside [`pkmn/emu`](https://github.com/pkmn/emu). Running
  `zig build test-emu` or `zig build cartridge` transitively fetches them on demand into
  `zig-pkg/`, assembles `pokered.gbc` + `pokered.sym` (using `zig cc` for `pokered/tools`),
  verifies the retail Pokémon Red US Rev 0 SHA-1 (`ea9bcae617fdf159b045185467ae58b2e4a48b9a`), and
  caches the outputs in `.zig-cache/`. No copyrighted ROM files are checked into either repository.
- **Harness tests & scenarios (`zig build -Dlog test-emu`, or `-Doptimize=ReleaseFast` in CI):**
  verifies the `pkmn/engine` ↔ `emu.pokered` bridge (type bijections, PRNG normalization, state
  roundtrips, lockstep parity, `-Dlog` ↔ `PrintText` event alignment) plus curated Generation I
  mechanics, desync, freeze, and softlock test blocks (supports standard `-Dtest-filter="..."`).
- **Strict mode vs. `--skip-gfx`:** By default `emu.pokered.LinkBattle` executes `pokered.gbc` in
  **strict mode** with real hardware serial cable emulation and only minimal mandatory hooks (VBlank
  frame delays, audio silence, menu choice injection, and a read-only `PrintText` observer). An
  opt-in `--skip-gfx` flag skips leaf graphics routines (`BattleTransition`, sprite decompression,
  move animations, HP bar animation) and substitutes bit-exact utility leaf hooks (`CopyData`,
  `FillMemory`, `AddNTimes`, `IsInRestOfArray`, `Multiply`, `Divide`, `GetName`) for fast fuzzing,
  and automatically re-verifies any failure in strict mode before reporting.
- **Coverage fuzzing & replay:**
  - `npm run cartridge -- --cycles=1 --threads=4 --skip-gfx` runs coverage-guided link battles
    across all 151 species and 164 moves (both Cleric and non-Cleric teams, hardware `rDIV` seeds).
  - `npm run cartridge -- --duration=15m --threads=4 --skip-gfx` runs time-boxed multi-threaded
    fuzzing. Failures dump deterministic `logs/0x<SEED>.cart.bin` replays (reproducible via
    `npm run cartridge -- logs/0x<SEED>.cart.bin`) and `logs/0x<SEED>.pkmn.html` debug pages when
    `-Dlog` is enabled.
  - `npm run test:integration` includes a smoke test ([`cartridge.test.ts`](../src/test/cartridge.test.ts))
    gated on `addon.supports(false, true)`, mirroring `integration.test.ts` on `addon.supports(true, true)`.

### Unimplementable

Some of Pokémon Showdown's bugs are too convoluted to be implemented in the pkmn engine, even after
[patches](#patches) are applied. The engine tries its best to reproduce the behavior of even the
most misunderstood and broken mechanics of Pokémon Showdown, but in the same way that implementing
the cartridge behavior correctly is difficult starting from Pokémon Showdown's architecture,
implementing Pokémon Showdown's mechanics is also difficult starting from an architecture that
mirrors the cartridge.

For the purposes of the [benchmark](#benchmark) one could simply choose to not generate any sets
with problematic Pokémon / Items / Abilities / Moves, but for integration testing purposes it makes
sense to add some complexity to be able to test as much as possible (teams are validated before
starting a battle to ensure a battle isn't started with moves that have issues when used together,
and during a battle if Pokémon Showdown is observed to be in an undesirable state it simply aborts
and move to the next battle).

## Benchmark

Benchmarking the pkmn engine vs. Pokémon Showdown is slightly more complicated than simply using a
tool like [`hyperfine`](https://github.com/sharkdp/hyperfine) due to the need to account for the
runtime overhead and warmup period required by V8 (`hyperfine --warmup` is intended to help with
disk caching, not JIT warmup). As such, a [custom benchmark tool](../src/test/benchmark.ts) exists
which can be used to run the benchmark. The benchmark measures how long it takes to play out N
battles with uniformly random choices, excluding any set up time and time spent warming up the JS
configurations. This benchmark scenario is useful for approximating the [Monte Carlo tree
search](https://en.wikipedia.org/wiki/Monte_Carlo_tree_search) use case where various battles are
played out each turn to the end numerous times to determine the best course of action.

Notably, the benchmark doesn't attempt to measure the performance of Pokémon Showdown via either its
`BattleStream` abstraction or the `pokemon-showdown` binary. The `BattleStream` isn't that difficult
to use (though you need to use a special `RandomPlayerAI` that directly inspects the `Battle` to
avoid making unavailable choices and matches the AI used by all of the other configuration in
addition to directly accessing the `BattleStream`s internal `Battle` object to more easily be able
to grab the turn count and also to [patch fix various speed ties](#patches).), the main concern is
that due to Pokémon Showdown's poor handling of promises internally it's fairly trivial to encounter
race conditions that desync the benchmark. Pokémon Showdown's root `pokemon-showdown` binary is
technically the blessed approach to using the simulator, but `BattleStream` is effectively the same
thing but without the (sizeable) I/O overhead. Attempting to use the actual `pokemon-showdown`
binary is deemed too difficult as there would then be no way to inspect the `Battle` to avoid making
unavailable choices[^2], meaning it would be difficult to keep in sync with the other
configurations.

Before running the benchmark, care needs to be taken to set up the environment to be as stable as
possible, e.g. [disabling CPU performance scaling, Intel Turbo Boost,
etc](https://easyperf.net/blog/2019/08/02/Perf-measurement-environment-on-Linux). The benchmark tool
measures 3 different configurations:

- **`DirectBattle`**: this configuration introduces the concept of a `DirectBattle` which
  overrides the Pokémon Showdown `Battle` class to strip out unused functionality:

    1. methods which add to the battle log are overridden to drop any messages immediately
    2. `sendUpdates` is overridden to not send any updates
    3. `makeRequest` avoids serializing the request for each side

  The `DirectBattle` is then used synchronously as opposed to via the async `BattleStream` which is
  about 10% faster and obviates needing to care about races. This configuration minimizes string
  processing overhead and unnecessary delays due to `async` calls and is as close to as fast as
  Pokémon Showdown can be run (there is room for further optimization by simplifying choice parsing
  to not perform any verification, though this is significantly less trivial than the aforementioned
  optimizations). This is closer to how the pkmn engine runs without `-Dlog`. Finally,
  `DirectBattle` is [patched](#patches) to eliminate unnecessary as covered earlier.

- **`@pkmn/engine`**: this configuration uses the `@pmn/engine` driver package to run battles with
  the pkmn engine.

- **`libpkmn`**: this configuration runs battles directly with the `libpkmn` library and doesn't
  interface with JS at all. The benchmark runner invokes
  [`benchmark.zig`](../src/test/benchmark.zig) to directly run the benchmark and report the results.

Both pkmn engine configurations are intended to be used `-Dshowdown` build option but with all other
build options turned off. Both of the Pokémon Showdown configurations are run beforehand for a warmup
period to ensure the measured duration is representative of the actual best case runtime.

In order to ensure all configurations are testing the same thing, one must ensure that the exact
same battles are generated, the same sequence of moves are chosen, and the battle results are match.
As such, all benchmarks are run with the same PRNGs that have been initialized with the same seeds:
the TypeScript and Zig implementations load the same generated competitive team fixtures
([`src/test/fixtures/teams/`](../src/test/fixtures/teams/), packed canonicalized `.txt` for
TypeScript and precomputed binary `Team` structs `.bin` for Zig) and duplicate the random team
generation and move selection logic. Finally, in addition to total duration, the benchmarking tool
tracks and compares the total number of turns across all battles and the final RNG seed to serve as
a "checksum" and verify that all of the configurations are in agreement - Pokémon Showdown requires
that one:

- serialize the player's teams passed to the `Battle` constructor, as Pokémon Showdown mutates
  them
- drive both players with separate PRNGs from each other and from the `Battle`, as there is no
  guarantee around the order of operations (Pokémon Showdown has numerous races and
  [unpleasantries](https://github.com/smogon/pokemon-showdown/issues/8546))

Note that how long a given battle takes is heavily dependent on the teams in question. By default,
the benchmark samples teams uniformly from checked-in fixtures of competitive teams (102 valid
`[Gen 1] OU` teams in [`gen1ou.txt`](../src/test/fixtures/teams/gen1ou.txt) and
[`gen1ou.bin`](../src/test/fixtures/teams/gen1ou.bin), fetched from
[`pkmn/teams@c15035cf`](https://github.com/pkmn/teams/tree/c15035cf) via
`npm run generate -- teams`). Passing `--random` instead generates teams using ["Challenge
Cup"](https://bulbapedia.bulbagarden.net/wiki/Challenge_Cup) semantics (or `--all` runs and reports
both competitive and random numbers). Competitive teams exercise realistic metagame mechanics
(recovery, status, partial trapping, Explosion/Self-Destruct, Substitute, Counter, full level-100
stats), while `--random` covers all species and moves at the cost of including sub-optimal moves
(e.g. Thunder Shock alongside Thunderbolt), which lengthens battles (especially in cartridge mode,
where random teams average ~164 turns/battle vs. ~102 turns/battle for competitive OU). Even with
competitive teams, uniform-random playouts switch and use recovery/status moves indiscriminately, so
real playouts guided by a non-random policy will finish faster still (**experimentally, Challenge
Cup sets are roughly 2-3× slower than what would be typical in practice**).

[^2]: It's possible to remain in sync between configurations which can inspect `Battle` and those
that can't by always saving the raw result returned by the last RNG call and reapplying it to the
next request in the event of an "[Unavailable choice]" error (e.g. call the RNG and get back `r`,
attempt to choose the `r % N`-th choice, get rejected, on the next request don't generate a new `r`
but instead now make the `r % M`-th choice where `M` is the actual available choices post
rejection). Since it isn't especially important to demonstrate how much slower the (already slow)
async `BattleStream` API when you introduce syscall overhead into the mix, this workaround is left
as an exercise to the reader.

### Results

The results for the table below come from running the benchmarks against
[pkmn/engine@5c39e86b](https://github.com/pkmn/engine/commit/5c39e86b) on a `c4-standard-8` Google
Cloud Compute Engine machine with 30 GB of memory and an Intel Xeon 6985P-C CPU running 64-bit x86
Linux (Ubuntu 26.04.1 LTS, Node v26.15.0) which has undergone the pre-benchmark tuning detailed below
(that commit predates competitive `pkmn/teams` fixtures, so its row corresponds to `--random`;
running `npm run benchmark -- --battles=10000 --all` reports both `RBY` and `RBY (random)`):

| Generation       | `libpkmn` | `@pkmn/engine` | `DirectBattle` |
| ---------------- | --------- | -------------- | -------------- |
| **RBY (random)** | 99.6 ms   | 386 ms (3.87×) | 141 s (1414×)  |

*It's important to note that the relative performance differences between the various
configurations depend on the exact choice of machine used for testing (though the orders of
magnitude seen here are expected to hold).*

<details><summary>CPU Details</summary><pre>
Architecture:                            x86_64
CPU op-mode(s):                          32-bit, 64-bit
Address sizes:                           52 bits physical, 57 bits virtual
Byte Order:                              Little Endian
CPU(s):                                  8
On-line CPU(s) list:                     0-7
Vendor ID:                               GenuineIntel
Model name:                              Intel(R) Xeon(R) 6985P-C CPU @ 2.30GHz
CPU family:                              6
Model:                                   173
Thread(s) per core:                      2
Core(s) per socket:                      4
Socket(s):                               1
Stepping:                                1
CPU(s) scaling MHz:                      117%
CPU max MHz:                             2300.0000
CPU min MHz:                             2300.0000
BogoMIPS:                                4600.00
Flags:                                   fpu vme de pse tsc msr pae mce cx8 apic sep mtrr pge mca cmov pat pse36 clflush mmx fxsr sse sse2 ss ht syscall nx pdpe1gb rdtscp lm constant_tsc rep_good nopl xtopology nonstop_tsc cpuid aperfmperf tsc_known_freq pni pclmulqdq monitor ssse3 fma cx16 pcid sse4_1 sse4_2 x2apic movbe popcnt aes xsave avx f16c rdrand hypervisor lahf_lm abm 3dnowprefetch ssbd ibrs ibpb stibp ibrs_enhanced fsgsbase tsc_adjust bmi1 hle avx2 smep bmi2 erms invpcid rtm avx512f avx512dq rdseed adx smap avx512ifma clflushopt clwb avx512cd sha_ni avx512bw avx512vl xsaveopt xsavec xgetbv1 xsaves avx_vnni avx512_bf16 wbnoinvd arat avx512vbmi umip pku ospke waitpkg avx512_vbmi2 gfni vaes vpclmulqdq avx512_vnni avx512_bitalg avx512_vpopcntdq la57 rdpid bus_lock_detect cldemote movdiri movdir64b fsrm md_clear serialize tsxldtrk amx_bf16 avx512_fp16 amx_tile amx_int8 flush_l1d arch_capabilities
Hypervisor vendor:                       KVM
Virtualization type:                     full
L1d cache:                               192 KiB (4 instances)
L1i cache:                               256 KiB (4 instances)
L2 cache:                                8 MiB (4 instances)
L3 cache:                                504 MiB (1 instance)
NUMA node(s):                            1
NUMA node0 CPU(s):                       0-7
Vulnerability Gather data sampling:      Not affected
Vulnerability Ghostwrite:                Not affected
Vulnerability Indirect target selection: Not affected
Vulnerability Itlb multihit:             Not affected
Vulnerability L1tf:                      Not affected
Vulnerability Mds:                       Not affected
Vulnerability Meltdown:                  Not affected
Vulnerability Mmio stale data:           Not affected
Vulnerability Old microcode:             Not affected
Vulnerability Reg file data sampling:    Not affected
Vulnerability Retbleed:                  Not affected
Vulnerability Spec rstack overflow:      Not affected
Vulnerability Spec store bypass:         Mitigation; Speculative Store Bypass disabled via prctl
Vulnerability Spectre v1:                Mitigation; usercopy/swapgs barriers and __user pointer sanitization
Vulnerability Spectre v2:                Mitigation; Enhanced / Automatic IBRS; IBPB conditional; PBRSB-eIBRS SW sequence; BHI BHI_DIS_S
Vulnerability Srbds:                     Not affected
Vulnerability Tsa:                       Not affected
Vulnerability Tsx async abort:           Not affected
Vulnerability Vmscape:                   Not affected
</pre></details>
<details><summary>Setup</summary>

Provision a [spot](https://cloud.google.com/compute/docs/instances/spot) Google Cloud Compute Engine
instance with a [Minimal Ubuntu LTS](https://wiki.ubuntu.com/Minimal) image that's deleted after
after 30 minutes using the [`gcloud` command-line tool](https://cloud.google.com/sdk/gcloud) and SSH
into it:

```sh
# Configure to auto-terminate for safety; when done we can also manually run:
#
#    $ gcloud compute instances stop pkmn-engine-benchmark --zone=us-central1-a
#    $ gcloud compute instances delete pkmn-engine-benchmark --zone=us-central1-a
#
gcloud compute instances create pkmn-engine-benchmark \
	--zone=us-central1-a \
	--machine-type=c4-standard-8 \
	--min-cpu-platform="Intel Granite Rapids" \
	--boot-disk-type=hyperdisk-balanced \
	--image-project=ubuntu-os-cloud \
	--image-family=ubuntu-minimal-2604-lts-amd64 \
	--max-run-duration=30m \
	--provisioning-model=SPOT \
	--instance-termination-action=DELETE

# Need to wait a bit before SSH will succeed...
sleep 15
gcloud compute ssh pkmn-engine-benchmark --zone=us-central1-a
```

On the VM, install dependencies:

```sh
# Install system packages
sudo apt update
sudo apt --assume-yes install curl git libatomic1 xz-utils
# Shallow clone the pkmn engine code
git clone --depth 1 https://github.com/pkmn/engine.git
cd engine
# Set up Node
curl -fsSL https://raw.githubusercontent.com/tj/n/master/bin/n | sudo bash -s lts
# Install package dependencies, compile TypeScript, and put the locally installed Zig on the PATH
npm install
npm run compile
export PATH="$(pwd)/build/bin/zig:$PATH"
```

The tuning script can then be run as root to perform the benchmark:

```sh
sudo env "PATH=$PATH" bash ./benchmark.sh
```
</details>
<details><summary>Tuning</summary>

```sh
#!/bin/bash
set -euo pipefail

function cleanup() {
    # Turn back on hyperthreading
    for cpu in {1..7}
    do
      echo 1 > /sys/devices/system/cpu/cpu$cpu/online || true
    done

    # Remove CPU shielding
    for unit in init.scope system.slice user.slice
    do
      systemctl set-property --runtime -- "$unit" AllowedCPUs=0-7 || true
    done
}
trap cleanup EXIT

# Turn off hyperthreading based on /sys/devices/system/cpu/cpu*/topology/thread_siblings_list
for cpu in {4..7}
do
  echo 0 > /sys/devices/system/cpu/cpu$cpu/online
done

# Sadly we are unable to disable CPU boosting or change the CPU governor to performance

# Move userspace systemd units off CPUs 1-3 (cset shield does not support cgroup v2)
for unit in init.scope system.slice user.slice
do
  systemctl set-property --runtime -- "$unit" AllowedCPUs=0
done

# Drop filesystem cache
sync
echo 3 > /proc/sys/vm/drop_caches

# Run benchmark command within shield at highest possible priority
# (can pass '--battles=100000 --iterations=50' flags to execute regression benchmark)
systemd-run --scope --quiet --slice=benchmark.slice -p AllowedCPUs=1-3 -- \
  nice -n -19 node build/test/benchmark "$@"
```
</details>

### Regression

In addition to comparing the pkmn engine to Pokémon Showdown, the [benchmark
tool](../src/test/benchmark.ts) supports interleaved A/B benchmarking and regression tracking
directly against `libpkmn`:

- **Interleaved A/B (`--compare` / `--baseline` + `--candidate`):** builds baseline and candidate
  binaries and runs counterbalanced `AB`/`BA` interleaved pairs so clock scaling, thermal drift, and
  background noise affect both sides equally (defaulting to `--iterations=30 --battles=100000`).
  Each report prints cleaned `battles/sec` and time per battle, paired median `% time` change with a
  95% percentile bootstrap CI, Wilcoxon signed-rank and Mann-Whitney U `Z`/`p` values, `d50`/`d90`/
  `d95`/`d99` time percentile intervals, cross-build `(turns, seed)` checksum parity (failing unless
  `--allow-diff` is passed), and `__TEXT`/`.text` code-size delta:

```sh
# Compare working tree against HEAD on competitive OU teams (both cartridge and -Dshowdown)
npm --silent run benchmark -- --compare=HEAD

# Report both competitive OU and random Challenge Cup teams in one run (or --random for random only)
npm --silent run benchmark -- --compare=HEAD --all

# Compare two refs across the full 4-config matrix (bare + -Dlog -Dchance -Dcalc)
npm --silent run benchmark -- --compare=main..HEAD --matrix

# Target specific build options (--cartridge, --showdown, --log, --chance, --calc, --no-desyncs, --zig-opt)
npm --silent run benchmark -- --compare=HEAD --cartridge --log --chance --battles=200000

# Compare two pre-built binaries directly (with optional --json, --random, or --all)
npm --silent run benchmark -- --baseline=/path/to/before --candidate=/path/to/after
```

- **Sequential TSV snapshots (`--iterations`):** collects `N` samples from the same seed (`--seed`
  accepts either `a,b,c,d` or `u64`/`0x...`) and outputs a TSV that can later be compared or
  summarized (`--summary=text|json`, reporting the MAD-outlier-cleaned mean):

```sh
npm --silent run benchmark -- --iterations=50 > logs/before.tsv
# <make changes>
npm --silent run benchmark -- --iterations=50 logs/before.tsv
```

## Fuzz

The [integration](#integration) tests and a standalone [fuzz](../src/test/fuzz.zig) are also used
for [fuzzing](https://en.wikipedia.org/wiki/Fuzzing). A [GitHub
workflow](../.github/workflows/fuzz.yml) exists to run these tests on a schedule from random seeds
for various durations to attempt to uncover latent bugs. The fuzz tests differ from the benchmark in
that they run for predefined time durations as opposed to a given number of battles and enable the
[unimplementable](#unimplementable) effects that are usually excluded in `-Dshowdown` compatibility
mode. When run with the `-Dlog` flag, additional binary data is dumped on crashes to allow for
debugging with the help of [`fuzz.ts`](./fuzz.ts) and the [debug UI](https://pkmn.cc/debug.html)
rendered by [`debug.ts`](../src/tools/debug.ts). If `-Dchance` and `-Dcalc` are enabled the fuzz
test also ensures a `transitions` function can correctly detect all valid transitions without
crashing.

To run the fuzz tool locally use:

    $ npm run --silent fuzz -- --gen=1 --duration=1m --threads=4 [--showdown] [--cycles=1] [--seed=0x...]
