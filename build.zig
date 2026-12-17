const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    // Tests, fuzzers and the oracle always use Debug. Consumers pick their own mode.
    const optimize: std.lang.Optimize = if (b.pkg_hash.len == 0) .debug else b.standardOptimizeOption(.{});

    // The one exported module. Everything below is a developer step, so a
    // consumer's fetch graph stops at this module.
    const mod = b.addModule("image", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    // compress: zlib and DEFLATE for PNG, TIFF, and ICO's PNG entries, and
    // Brotli for JPEG XL's brob boxes. Unused until those formats land; Zig
    // compiles only what is referenced.
    const compress = b.dependency("compress", .{ .target = target, .optimize = optimize }).module("compress");
    mod.addImport("compress", compress);

    if (b.pkg_hash.len != 0) return;

    // Every step below needs testingx, which is lazy so a consumer never
    // fetches it. On the first configure pass it is not fetched yet, and the
    // build system fetches it and reruns this script.
    const testingx = b.lazyDependency("testingx", .{ .target = target }) orelse return;
    const runner: std.Build.Step.Compile.TestRunner = .{
        .path = testingx.path("src/runner.zig"),
        .mode = .simple,
    };

    const filter = b.option([]const u8, "test-filter", "Unit test name substring");
    const mod_tests = b.addTest(.{
        .root_module = mod,
        .test_runner = runner,
        .filters = if (filter) |name| &.{name} else &.{},
    });
    // Run one binary in separate processes: std.testing's allocator and
    // I/O are global. Leave cross-target execution (including QEMU) to Zig.
    const os = target.result.os.tag;
    const run_mod_tests = if (filter == null and target.query.isNative() and (os == .linux or os == .macos)) blk: {
        const run = b.addSystemCommand(&.{"sh"});
        run.addFileArg(b.path("test/unit.sh"));
        run.addArtifactArg(mod_tests);
        break :blk run;
    } else b.addRunArtifact(mod_tests);
    // testingx takes the last --seed, so a replay can override the default.
    run_mod_tests.addArg("--seed=0x287ed909");
    run_mod_tests.addPassthruArgs();
    // Zig keeps unnamed discovery tests even when no named test matches.
    if (filter) |name| run_mod_tests.addArg(b.fmt("--filter={s}", .{name}));
    const test_step = b.step("test", "Run the unit tests and each fuzz target once over its seeds");
    test_step.dependOn(&run_mod_tests.step);
    b.step("test-unit", "Run the unit tests alone").dependOn(&run_mod_tests.step);

    // The guide's examples are real programs against the public module,
    // tested with everything else so the guide cannot show code that does
    // not build.
    const examples = b.addTest(.{
        .name = "examples",
        .root_module = b.createModule(.{
            .root_source_file = b.path("docs/examples/root.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "image", .module = mod }},
        }),
        .test_runner = runner,
    });
    const run_examples = b.addRunArtifact(examples);
    test_step.dependOn(&run_examples.step);
    b.step("test-examples", "Run the guide examples alone").dependOn(&run_examples.step);

    // The fuzz targets import `image`, and `compress` to build inputs (zlib
    // streams for PNG, say).
    const fuzz_imports: []const std.Build.Module.Import = &.{
        .{ .name = "image", .module = mod },
        .{ .name = "compress", .module = compress },
    };

    // The fuzz targets on Zig's coverage-guided fuzzer
    // (test/fuzz/zig_fuzz.zig). It needs the default test runner, which
    // speaks the build system's fuzzing protocol. Without --fuzz it runs
    // each target once over its seeds, as part of `test`.
    const zig_fuzz = b.addTest(.{
        .name = "fuzz-zig",
        // Zig 0.17.1's x86 Debug backend emits no coverage PCs. Only the
        // instrumented campaign needs LLVM, not the everyday seed run.
        .use_llvm = b.option(bool, "fuzz-llvm", "Use LLVM for fuzz coverage"),
        .root_module = b.createModule(.{
            .root_source_file = b.path("test/fuzz/zig_fuzz.zig"),
            .target = target,
            .optimize = optimize,
            .imports = fuzz_imports,
        }),
    });
    const run_zig_fuzz = b.addRunArtifact(zig_fuzz);
    test_step.dependOn(&run_zig_fuzz.step);
    b.step("fuzz-zig", "Run the fuzz targets on Zig's fuzzer (with --fuzz)").dependOn(&run_zig_fuzz.step);

    // The fuzz driver `just fuzz` runs (test/fuzz/main.zig).
    const fuzz = b.addExecutable(.{
        .name = "fuzz",
        .root_module = b.createModule(.{
            .root_source_file = b.path("test/fuzz/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = fuzz_imports,
        }),
    });
    b.step("fuzz", "Build the fuzz driver").dependOn(&b.addInstallArtifact(fuzz, .{}).step);

    // The differential harness `just oracle` runs (test/oracle/compare.zig)
    // against the C oracle the justfile builds. It takes its corpora and
    // fuzzed inputs from the fuzz targets.
    const fuzz_targets = b.createModule(.{
        .root_source_file = b.path("test/fuzz/targets.zig"),
        .target = target,
        .optimize = optimize,
        .imports = fuzz_imports,
    });
    const compare = b.addExecutable(.{
        .name = "oracle-compare",
        .root_module = b.createModule(.{
            .root_source_file = b.path("test/oracle/compare.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "image", .module = mod },
                .{ .name = "fuzz", .module = fuzz_targets },
            },
        }),
    });
    b.step("oracle", "Build the oracle comparison").dependOn(&b.addInstallArtifact(compare, .{}).step);
    // Its own tests (the tolerance comparison) need no oracle.
    const compare_tests = b.addTest(.{
        .name = "oracle-compare",
        .root_module = compare.root_module,
        .test_runner = runner,
    });
    b.step("test-compare", "Test the optional oracle harness").dependOn(&b.addRunArtifact(compare_tests).step);

    // The benchmark's Zig arm, bench-image: bench/zig's operations under
    // the C arms' harness (bench/c/arm.c). Built with -Dbench-optimize,
    // fast unless set.
    const bench_optimize = b.option(std.lang.Optimize, "bench-optimize", "The Zig arm's mode") orelse .fast;
    const bench_image = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = bench_optimize,
        .imports = &.{.{ .name = "compress", .module = compress }},
    });
    const bench_ops = b.addObject(.{
        .name = "bench-image-ops",
        .root_module = b.createModule(.{
            .root_source_file = b.path("bench/zig/root.zig"),
            .target = target,
            .optimize = bench_optimize,
            .imports = &.{.{ .name = "image", .module = bench_image }},
        }),
    });
    const bench = b.addExecutable(.{
        .name = "bench-image",
        .root_module = b.createModule(.{ .target = target, .optimize = bench_optimize, .link_libc = true }),
    });
    bench.root_module.addCSourceFile(.{
        .file = b.path("bench/c/arm.c"),
        .flags = &.{ "-std=gnu11", "-O2", "-DBENCH_EXTERNAL_INIT" },
    });
    bench.root_module.addObject(bench_ops);
    b.step("bench", "Build the benchmark's Zig arm").dependOn(&b.addInstallArtifact(bench, .{}).step);
}
