const std = @import("std");

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const node = b.option(bool, "node", "Build a Node addon") orelse false;
    const node_import_lib =
        b.option([]const u8, "node-import-library", "Path to node import library (Windows)");
    const demo = if (try exists(b, "src/tools/demo.zig"))
        b.option(bool, "demo", "Build the demo library") orelse false
    else
        false;
    const wasm = b.option(bool, "wasm", "Build a WASM library") orelse false;
    const wasm_stack_size =
        b.option(u64, "wasm-stack-size", "The size of WASM stack") orelse std.wasm.page_size;
    const dynamic = b.option(bool, "dynamic", "Build a dynamic library") orelse false;
    const strip = b.option(bool, "strip", "Strip debugging symbols from binary");
    const unwind_tables: ?std.lang.UnwindTables =
        if ((strip orelse false) and target.result.os.tag != .windows) .none else null;
    const pic = b.option(bool, "pic", "Force position independent code");
    const emit_asm = b.option(bool, "emit-asm", "Output .s (assembly code)") orelse false;
    const emit_ll = b.option(bool, "emit-ll", "Output .ll (LLVM IR)") orelse false;

    const json = @embedFile("package.json");
    var parsed = try std.json.parseFromSlice(std.json.Value, b.allocator, json, .{});
    defer parsed.deinit();
    const version = parsed.value.object.get("version").?.string;
    const description = parsed.value.object.get("description").?.string;
    var repository = std.mem.splitScalar(u8, parsed.value.object.get("repository").?.string, ':');
    std.debug.assert(std.mem.eql(u8, repository.first(), "github"));

    const showdown =
        b.option(bool, "showdown", "Enable Pokémon Showdown compatibility mode") orelse false;
    const log = b.option(bool, "log", "Enable protocol message logging") orelse false;
    const chance = b.option(bool, "chance", "Enable update probability tracking") orelse false;
    const calc = b.option(bool, "calc", "Enable damage calculator support") orelse false;
    const desyncs = b.option(bool, "desyncs", "Enable cartridge link-battle desyncs");
    const extra = b.option([]const []const u8, "option", "Enable extra option");

    if (showdown and (desyncs orelse false)) {
        std.log.err("Option -Ddesyncs=true is incompatible with -Dshowdown\n", .{});
        return error.InvalidOption;
    }

    const options = b.addOptions();
    options.addOption(?bool, "showdown", showdown);
    options.addOption(?bool, "log", log);
    options.addOption(?bool, "chance", chance);
    options.addOption(?bool, "calc", calc);
    options.addOption(?bool, "desyncs", desyncs);

    var mod = showdown;
    if (extra) |opts| {
        for (opts) |opt| {
            if (std.mem.indexOfScalar(u8, opt, '=')) |i| {
                const val = if (std.mem.eql(u8, opt[i + 1 ..], "true"))
                    true
                else if (std.mem.eql(u8, opt[i + 1 ..], "false"))
                    false
                else {
                    std.log.err("Invalid option: {s}\n", .{opt});
                    return error.InvalidOption;
                };
                if (std.mem.eql(u8, opt[0..i], "mod")) mod = val;
                options.addOption(?bool, opt[0..i], val);
            } else {
                if (std.mem.eql(u8, opt, "mod")) mod = true;
                options.addOption(?bool, opt, true);
            }
        }
    }

    const name = if (showdown) "pkmn-showdown" else "pkmn";

    const pkmn = b.addModule("pkmn", .{
        .root_source_file = b.path("src/lib/pkmn.zig"),
        .imports = &.{.{ .name = "build_options", .module = options.createModule() }},
    });

    var c = false;
    if (node) {
        const addon = b.fmt("{s}.node", .{name});
        const path = b.path("src/lib/node.zig");
        const lib = b.addLibrary(.{
            .linkage = .dynamic,
            .name = addon,
            .root_module = b.createModule(.{
                .root_source_file = path,
                .optimize = optimize,
                .target = target,
                .strip = strip,
                .unwind_tables = unwind_tables,
                .pic = pic,
            }),
        });
        lib.discard_local_symbols = strip orelse false;
        lib.root_module.addOptions("build_options", options);
        lib.root_module.addImport("napi", b.createModule(.{
            .root_source_file = b.path("src/lib/common/napi.zig"),
        }));
        lib.root_module.link_libc = true;
        if (node_import_lib) |il| {
            lib.root_module.addObjectFile(b.path(il));
        } else if (target.result.os.tag == .windows) {
            var err = std.Io.File.stderr().writer(b.graph.io, &.{});
            try err.interface.writeAll("Must provide --node-import-library path on Windows\n");
            std.process.exit(1);
        }
        lib.linker_allow_shlib_undefined = true;
        b.getInstallStep().dependOn(&b.addInstallArtifact(lib, .{
            .dest_dir = .{ .override = .lib },
            .dest_sub_path = addon,
            .implib_dir = .disabled,
            .pdb_dir = .disabled,
        }).step);
    } else if (wasm) {
        const path = "src/lib/wasm.zig";
        try buildWasm(b, name, path, optimize, strip, pic, wasm_stack_size, null, options);
    } else if (demo) {
        const path = "src/tools/demo.zig";
        const n = if (showdown) "demo-showdown" else "demo";
        try buildWasm(b, n, path, optimize, strip, pic, wasm_stack_size, pkmn, options);
    } else if (dynamic) {
        const path = b.path("src/lib/c.zig");
        const lib = b.addLibrary(.{
            .linkage = .dynamic,
            .name = name,
            .root_module = b.createModule(.{
                .root_source_file = path,
                .optimize = optimize,
                .target = target,
                .strip = strip,
                .unwind_tables = unwind_tables,
                .pic = pic,
            }),
        });
        lib.discard_local_symbols = strip orelse false;
        lib.root_module.addOptions("build_options", options);
        lib.root_module.addIncludePath(b.path("src/include"));
        b.installArtifact(lib);
        c = true;
    } else {
        const path = b.path("src/lib/c.zig");
        const lib = b.addLibrary(.{
            .linkage = .static,
            .name = name,
            .root_module = b.createModule(.{
                .root_source_file = path,
                .optimize = optimize,
                .target = target,
                .strip = strip,
                .unwind_tables = unwind_tables,
                .pic = pic,
            }),
        });
        lib.discard_local_symbols = strip orelse false;
        lib.root_module.addOptions("build_options", options);
        lib.root_module.addIncludePath(b.path("src/include"));
        if (target.result.os.tag != .macos) {
            lib.bundle_compiler_rt = true;
        }
        if (emit_asm) {
            b.getInstallStep().dependOn(&b.addInstallFileWithDir(
                lib.getEmittedAsm(),
                .prefix,
                b.fmt("{s}.s", .{name}),
            ).step);
        }
        if (emit_ll) {
            b.getInstallStep().dependOn(&b.addInstallFileWithDir(
                lib.getEmittedLlvmIr(),
                .prefix,
                b.fmt("{s}.ll", .{name}),
            ).step);
        }
        b.installArtifact(lib);
        c = true;
    }

    if (c) {
        const path = b.path("src/include/pkmn.h");
        const header = b.addInstallFileWithDir(path, .header, "pkmn.h");
        b.getInstallStep().dependOn(&header.step);

        const cflags = if (showdown)
            " -DPKMN_SHOWDOWN"
        else if (!(desyncs orelse !mod))
            " -DPKMN_DESYNCS=0"
        else
            "";
        const content = b.fmt(
            \\prefix=${{pcfiledir}}/../..
            \\includedir=${{prefix}}/include
            \\libdir=${{prefix}}/lib
            \\
            \\Name: lib{0s}
            \\URL: https://github.com/{1s}
            \\Description: {2s}
            \\Version: {3s}
            \\Cflags: -I${{includedir}}{4s}
            \\Libs: -L${{libdir}} -l{0s}
        , .{ name, repository.next().?, description, version, cflags });

        const pc = b.fmt("lib{s}.pc", .{name});
        const write_file = b.addWriteFiles();
        const pkgconfig = write_file.add(pc, content);
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(
            pkgconfig,
            .prefix,
            b.fmt("share/pkgconfig/{s}", .{pc}),
        ).step);
    }

    const config: Config = .{
        .target = target,
        .optimize = optimize,
        .pic = pic,
        .strip = strip,
        .unwind_tables = unwind_tables,
    };

    // TODO: tests can be run multiple times due to @imports
    const tests = TestStep.create(b, options, config);

    var exes: std.ArrayList(*std.Build.Step) = .empty;
    const tools: ToolConfig = .{
        .showdown = showdown,
        .module = pkmn,
        .general = config,
        .tool = .{
            .tests = if (tests.build) tests.step else null,
            .exes = &exes,
        },
    };

    var benchmark_config = tools;
    benchmark_config.general.optimize = .fast;
    benchmark_config.general.strip = true;
    benchmark_config.general.unwind_tables = if (target.result.os.tag != .windows) .none else null;
    benchmark_config.tool.install = true;
    const benchmark = try tool(b, "src/test/benchmark.zig", benchmark_config);

    var fuzz_config = tools;
    fuzz_config.general.strip = false;
    fuzz_config.general.unwind_tables = null;
    fuzz_config.tool.name = "fuzz";
    fuzz_config.tool.single_threaded = false;
    const fuzz = try tool(b, "src/test/fuzz.zig", fuzz_config);

    const analyze = try tool(b, "src/tools/analyze.zig", tools);
    const dump = try tool(b, "src/tools/dump.zig", tools);
    const serde = try tool(b, "src/tools/serde.zig", tools);
    const transitions = try tool(b, "src/tools/transitions.zig", tools);

    if (analyze) |t| b.step("analyze", "Run LLVM analysis tool").dependOn(t);
    if (benchmark) |t| b.step("benchmark", "Install benchmark binary").dependOn(t);
    if (dump) |t| b.step("dump", "Run protocol dump tool").dependOn(t);
    if (fuzz) |t| b.step("fuzz", "Run fuzz tester").dependOn(t);
    if (serde) |t| b.step("serde", "Run serialization/deserialization tool").dependOn(t);
    b.step("test", "Run all tests").dependOn(tests.step);
    const install_tools = b.step("tools", "Install tools");
    for (exes.items) |t| install_tools.dependOn(t);
    if (!showdown) {
        const has_gen1_test = try exists(b, "src/test/cartridge/gen1/test.zig");
        const has_cartridge = try exists(b, "src/test/cartridge.zig");
        if (has_gen1_test or has_cartridge) {
            const emu_test_step = if (has_gen1_test)
                b.step("test-emu", "Run emulator/cartridge harness tests")
            else
                null;
            const cartridge_step = if (has_cartridge)
                b.step("cartridge", "Run cartridge integration tests")
            else
                null;

            if (emu_test_step) |s| b.declareDependencyStep(s, "emu");
            if (cartridge_step) |s| b.declareDependencyStep(s, "emu");

            if (b.dependencyStep(emu_test_step orelse cartridge_step.?, "emu", .{})) |dep| {
                const emu = dep.module("emu");
                const emu_pokered = &dep.package.top_level_steps.get("pokered").?.step;
                if (emu_test_step) |s| s.dependOn(emu_pokered);
                if (cartridge_step) |s| s.dependOn(emu_pokered);

                if (dep.package.named_lazy_paths.get("pokered.gbc")) |pokered_rom| {
                    const pokered_sym = dep.namedLazyPath("pokered.sym");
                    const emu_opts = b.addOptions();
                    emu_opts.addOptionPath("pokered_rom", pokered_rom);
                    emu_opts.addOptionPath("pokered_sym", pokered_sym);
                    const emu_opts_mod = emu_opts.createModule();

                    if (emu_test_step) |step| {
                        const test_opts = b.addOptions();
                        test_opts.addOption(?bool, "showdown", false);
                        test_opts.addOption(?bool, "log", log);
                        test_opts.addOption(?bool, "chance", chance);
                        test_opts.addOption(?bool, "calc", calc);
                        test_opts.addOption(?bool, "desyncs", desyncs);
                        test_opts.addOption(?bool, "internal", true);
                        const pkmn_internal = b.createModule(.{
                            .root_source_file = b.path("src/lib/pkmn.zig"),
                            .imports = &.{.{
                                .name = "build_options",
                                .module = test_opts.createModule(),
                            }},
                        });
                        const gen1_tests = b.addTest(.{
                            .root_module = b.createModule(.{
                                .root_source_file = b.path("src/test/cartridge/gen1/test.zig"),
                                .optimize = optimize,
                                .target = target,
                                .single_threaded = true,
                                .imports = &.{
                                    .{ .name = "emu", .module = emu },
                                    .{ .name = "emu_options", .module = emu_opts_mod },
                                    .{ .name = "pkmn", .module = pkmn_internal },
                                },
                            }),
                            .filters = if (tests.filter) |f| &.{f} else &.{},
                        });
                        step.dependOn(&b.addRunArtifact(gen1_tests).step);
                    }

                    if (cartridge_step) |step| {
                        const cartridge_exe = b.addExecutable(.{
                            .name = "cartridge",
                            .root_module = b.createModule(.{
                                .root_source_file = b.path("src/test/cartridge.zig"),
                                .target = target,
                                .optimize = optimize,
                                .strip = strip,
                                .unwind_tables = unwind_tables,
                                .pic = pic,
                                .imports = &.{
                                    .{ .name = "emu", .module = emu },
                                    .{ .name = "emu_options", .module = emu_opts_mod },
                                    .{ .name = "pkmn", .module = pkmn },
                                },
                            }),
                        });
                        cartridge_exe.discard_local_symbols = strip orelse false;
                        const run_cartridge = b.addRunArtifact(cartridge_exe);
                        run_cartridge.addPassthruArgs();
                        step.dependOn(&run_cartridge.step);
                    }
                }
            }
        }
    }
    if (transitions) |t| {
        b.step("transitions", "Visualize transitions algorithm search").dependOn(t);
    }
}

fn buildWasm(
    b: *std.Build,
    name: []const u8,
    root_src_file: []const u8,
    optimize: std.lang.Optimize,
    strip: ?bool,
    pic: ?bool,
    wasm_stack_size: u64,
    import: ?*std.Build.Module,
    options: *std.Build.Step.Options,
) !void {
    const mode = switch (optimize) {
        .fast, .safe => .small,
        else => optimize,
    };
    // https://webassembly.org/features/
    const features = std.Target.wasm.featureSet(&.{
        .atomics,
        .bulk_memory,
        // .exception_handling,
        .extended_const,
        // .half_precision,
        // .multimemory,
        .multivalue,
        .mutable_globals,
        .nontrapping_fptoint,
        .reference_types,
        // .relaxed_simd,
        .sign_ext,
        .simd128,
        // .tail_call,
    });
    const freestanding = b.resolveTargetQuery(.{
        .cpu_arch = .wasm32,
        .os_tag = .freestanding,
        .cpu_features_add = features,
    });
    const path = b.path(root_src_file);
    const exe = b.addExecutable(.{
        .name = name,
        .root_module = b.createModule(.{
            .root_source_file = path,
            .optimize = mode,
            .target = freestanding,
            .strip = strip,
            .unwind_tables = if (strip orelse false) .none else null,
            .pic = pic,
        }),
    });
    exe.discard_local_symbols = strip orelse false;

    b.dependOnFileContents(path);
    var file = try b.package.root.root_dir.handle.openFile(b.graph.io, root_src_file, .{});
    defer file.close(b.graph.io);
    var reader = file.reader(b.graph.io, &.{});
    const bytes = try reader.interface.allocRemaining(b.allocator, .unlimited);
    exe.root_module.export_symbol_names = try exports(b, bytes);
    exe.entry = .disabled;

    if (import) |i| {
        exe.root_module.addImport("pkmn", i);
    } else {
        exe.root_module.addOptions("build_options", options);
    }
    exe.stack_size = wasm_stack_size;

    const opt = if (optimize == .debug)
        null
    else if (exists(b, "./node_modules/.bin/wasm-opt") catch false)
        "./node_modules/.bin/wasm-opt"
    else
        b.findProgram(.{ .names = &.{"wasm-opt"} });
    if (opt) |wasm_opt| {
        const out = b.fmt("{s}.wasm", .{name});
        const sh = b.addSystemCommand(&.{
            wasm_opt,
            "--enable-bulk-memory",
            "--enable-simd",
            "-O4",
        });
        sh.addArtifactArg(exe);
        sh.addArg("-o");
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(
            sh.addOutputFileArg(out),
            .lib,
            out,
        ).step);
    } else {
        b.getInstallStep().dependOn(&b.addInstallArtifact(exe, .{
            .dest_dir = .{ .override = .lib },
        }).step);
    }
}

const Config = struct {
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    pic: ?bool,
    strip: ?bool,
    unwind_tables: ?std.lang.UnwindTables,
};

const TestStep = struct {
    step: *std.Build.Step,
    build: bool,
    filter: ?[]const u8,

    pub fn create(b: *std.Build, options: *std.Build.Step.Options, config: Config) TestStep {
        const coverage = b.option([]const u8, "test-coverage", "Generate test coverage");
        const test_filter =
            b.option([]const u8, "test-filter", "Skip tests that do not match filter");

        const path = b.path("src/lib/test.zig");
        const tests = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = path,
                .optimize = config.optimize,
                .target = config.target,
                .single_threaded = true,
                .strip = config.strip,
                .unwind_tables = config.unwind_tables,
                .pic = config.pic,
            }),
            .filters = if (test_filter) |filter| &.{filter} else &.{},
        });
        tests.discard_local_symbols = config.strip orelse false;
        tests.root_module.addOptions("build_options", options);

        if (coverage) |c| {
            const kcov_run = b.addSystemCommand(&.{ "kcov", "--include-pattern=src/lib", c });
            kcov_run.addArtifactArg(tests);
            kcov_run.enableTestRunnerMode();
            return .{ .step = &kcov_run.step, .build = test_filter == null, .filter = test_filter };
        } else {
            const run_step = b.addRunArtifact(tests);
            return .{ .step = &run_step.step, .build = test_filter == null, .filter = test_filter };
        }
    }
};

const ToolConfig = struct {
    showdown: ?bool,
    module: *std.Build.Module,
    general: Config,
    tool: struct {
        tests: ?*std.Build.Step,
        name: ?[]const u8 = null,
        single_threaded: bool = true,
        install: bool = false,
        exes: *std.ArrayList(*std.Build.Step),
    },
};

fn tool(b: *std.Build, path: []const u8, config: ToolConfig) !?*std.Build.Step {
    if (!try exists(b, path)) return null;
    var name = config.tool.name orelse std.fs.path.basename(path);
    const index = std.mem.lastIndexOfScalar(u8, name, '.');
    if (index) |i| name = name[0..i];
    if (config.showdown orelse false) name = b.fmt("{s}-showdown", .{name});

    const exe = b.addExecutable(.{
        .name = name,
        .root_module = b.createModule(.{
            .root_source_file = b.path(path),
            .target = config.general.target,
            .optimize = config.general.optimize,
            .single_threaded = config.tool.single_threaded,
            .strip = config.general.strip,
            .unwind_tables = config.general.unwind_tables,
            .pic = config.general.pic,
        }),
    });
    exe.discard_local_symbols = config.general.strip orelse false;
    exe.root_module.addImport("pkmn", config.module);

    if (config.tool.tests) |ts| ts.dependOn(&exe.step);
    const install = b.addInstallArtifact(exe, .{});
    config.tool.exes.append(b.allocator, &install.step) catch @panic("OOM");
    if (config.tool.install) return &install.step;

    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();

    return &run.step;
}

fn exists(b: *std.Build, path: []const u8) !bool {
    b.package.root.root_dir.handle.access(b.graph.io, path, .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => |e| return e,
    };
    b.dependOnFileMetadata(b.path(path));
    return true;
}

pub fn exports(b: *std.Build, bytes: []const u8) ![][]const u8 {
    var symbols: std.ArrayList([]const u8) = .empty;

    var it = std.mem.splitSequence(u8, bytes, "export ");
    _ = it.next();
    while (it.next()) |s| {
        if (std.mem.startsWith(u8, s, "const ")) {
            const i = std.mem.indexOf(u8, s[6..], " ").?;
            try symbols.append(b.allocator, s[6 .. 6 + i]);
        } else { // "fn "
            const i = std.mem.indexOf(u8, s[3..], "(").?;
            try symbols.append(b.allocator, s[3 .. 3 + i]);
        }
    }

    return symbols.items;
}
