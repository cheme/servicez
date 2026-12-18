const std = @import("std");

fn exeExample(
    b: *std.Build,
    name: [:0]const u8,
    main: [:0]const u8,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    mod: *std.Build.Module,
) void {
    const test_z_exe = b.addExecutable(.{
        .name = name,

        .root_module = b.createModule(.{
            .root_source_file = b.path(main),
            .target = target,
            .optimize = optimize,
            .pic = true,
            .strip = false,
            .imports = &.{
                .{ .name = "servicez", .module = mod },
            },
        }),
        .linkage = .static,
        .use_lld = true,
    });
    test_z_exe.link_emit_relocs = true; // emit reloc needed for polkavm linker
    test_z_exe.pie = true;
    test_z_exe.lto = .none;
    // TODO could skip it (at least not define in example produce ok output?)
    test_z_exe.entry = .{ .symbol_name = "run" };
    test_z_exe.discard_local_symbols = true;
    test_z_exe.link_z_notext = false;
    //test_z_exe.link_z_lazy = false;
    //test_z_exe.link_z_notext = true;
    //test_z_exe.link_z_lazy = true;
    //test_z_exe.link_z_max_page_size =
    // -- TODO    test_z_exe.link_data_sections = true;
    // -- TODO test_z_exe.link_function_sections = true;

    b.installArtifact(test_z_exe);
}

fn soExample(
    b: *std.Build,
    name: [:0]const u8,
    main: [:0]const u8,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    mod: *std.Build.Module,
) void {
    soExampleWithImports(b, name, main, target, optimize, mod, &.{});
}

fn soExampleWithImports(
    b: *std.Build,
    name: [:0]const u8,
    main: [:0]const u8,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    mod: *std.Build.Module,
    extra_imports: []const std.Build.Module.Import,
) void {
    var imports: std.ArrayList(std.Build.Module.Import) = .empty;
    imports.append(b.allocator, .{ .name = "servicez", .module = mod }) catch @panic("OOM");
    imports.appendSlice(b.allocator, extra_imports) catch @panic("OOM");
    const test_z_exe = b.addLibrary(.{
        // no dyn for riscv!!
        .linkage = .static,
        //.linkage = .dynamic,
        .name = name,
        //version: ?std.SemanticVersion = null,
        //max_rss: u64 = 0,
        .use_llvm = true,
        .use_lld = true,
        //zig_lib_dir: ?LazyPath = null,

        .root_module = b.createModule(.{
            .root_source_file = b.path(main),
            .target = target,
            .optimize = optimize,
            .pic = true,
            .strip = false,
            .imports = imports.items,
        }),
    });

    test_z_exe.link_emit_relocs = true; // emit reloc needed for polkavm linker
    test_z_exe.pie = true;
    test_z_exe.lto = .none;
    // TODO could skip it (at least not define in example produce ok output?)
    //    test_z_exe.entry = .{ .symbol_name = "run" };
    test_z_exe.discard_local_symbols = true;
    test_z_exe.link_z_notext = false;
    //test_z_exe.link_z_lazy = false;
    //test_z_exe.link_z_notext = true;
    //test_z_exe.link_z_lazy = true;
    //test_z_exe.link_z_max_page_size =
    // -- TODO    test_z_exe.link_data_sections = true;
    // -- TODO test_z_exe.link_function_sections = true;

    //    const cp = test_z_exe.addObjCopy(.{
    //        .basename = null,
    //        .format = null,
    //        .only_section = null,
    //        .pad_to = null,
    //        .compress_debug = false,
    //        .strip = .none,
    //        .separate_debug_file = null,
    //    });
    //    const ib = b.addInstallBinFile(cp.getOutput(), "main2");
    // produce a
    b.installArtifact(test_z_exe);
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const slh_dsa_dep = b.dependency("slh_dsa", .{ .target = target, .optimize = optimize });
    const slh_dsa_mod = slh_dsa_dep.module("slh_dsa");

    const mod = b.addModule("servicez", .{
        .root_source_file = b.path("src/lib.zig"),
        .target = target,
    });

    const example_store_mod = b.addModule("example_store", .{
        .root_source_file = b.path("src/example/store.zig"),
        .target = target,
    });
    const example_format_mod = b.addModule("example_format", .{
        .root_source_file = b.path("src/example/output_format.zig"),
        .target = target,
    });

    soExample(b, "prime", "src/guests/prime.zig", target, optimize, mod);
    soExample(b, "test_z", "src/guests/test_z.zig", target, optimize, mod);
    soExample(b, "example-hello-world", "src/guests/example-hello-world.zig", target, optimize, mod);
    soExample(b, "mt", "src/guests/mt.zig", target, optimize, mod);
    soExampleWithImports(b, "jam_render", "src/guests/jam_render.zig", target, optimize, mod, &.{
        .{ .name = "example_format", .module = example_format_mod },
    });
    soExampleWithImports(b, "signed_jam_service", "src/guests/signed_jam_service.zig", target, optimize, mod, &.{
        .{ .name = "example_format", .module = example_format_mod },
    });
    soExampleWithImports(b, "linking_service", "src/guests/linking_service.zig", target, optimize, mod, &.{
        .{ .name = "example_store", .module = example_store_mod },
    });
    soExampleWithImports(b, "slh_dsa_verify", "src/guests/slh_dsa_verify.zig", target, optimize, mod, &.{
        .{ .name = "slh_dsa", .module = slh_dsa_mod },
    });

    //const tools_step = b.step("tools", "Compiles all tools required in the build process");
    //tools_step.dependOn(&test_z_exe.step);

    //    const run_cmd = b.addRunArtifact(test_z_exe);
    //    run_cmd.step.dependOn(b.getInstallStep());
    //    if (b.args) |args| {
    //        run_cmd.addArgs(args);
    //    }
    //
    //    const run_step = b.step("run", "Run the app");
    //    run_step.dependOn(&run_cmd.step);

    const lib_unit_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/lib.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    const run_lib_unit_tests = b.addRunArtifact(lib_unit_tests);

    const store_unit_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/example/store.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const run_store_unit_tests = b.addRunArtifact(store_unit_tests);

    const test_z_unit_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/guests/test_z.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "servicez", .module = mod },
            },
        }),
    });

    const prime_unit_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/guests/prime.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "servicez", .module = mod },
            },
        }),
    });

    const slh_dsa_unit_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/guests/slh_dsa_verify.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "servicez", .module = mod },
                .{ .name = "slh_dsa", .module = slh_dsa_mod },
            },
        }),
    });

    const jam_render_unit_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/guests/jam_render.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "servicez", .module = mod },
                .{ .name = "example_format", .module = example_format_mod },
            },
        }),
    });

    const signed_jam_service_unit_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/guests/signed_jam_service.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "servicez", .module = mod },
                .{ .name = "example_format", .module = example_format_mod },
            },
        }),
    });

    const linking_service_unit_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/guests/linking_service.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "servicez", .module = mod },
                .{ .name = "example_store", .module = example_store_mod },
            },
        }),
    });

    const run_test_z_unit_tests = b.addRunArtifact(test_z_unit_tests);
    const run_prime_unit_tests = b.addRunArtifact(prime_unit_tests);
    const run_slh_dsa_unit_tests = b.addRunArtifact(slh_dsa_unit_tests);
    const run_jam_render_unit_tests = b.addRunArtifact(jam_render_unit_tests);
    const run_signed_jam_service_unit_tests = b.addRunArtifact(signed_jam_service_unit_tests);
    const run_linking_service_unit_tests = b.addRunArtifact(linking_service_unit_tests);

    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&run_lib_unit_tests.step);
    test_step.dependOn(&run_store_unit_tests.step);
    test_step.dependOn(&run_test_z_unit_tests.step);
    test_step.dependOn(&run_prime_unit_tests.step);
    test_step.dependOn(&run_slh_dsa_unit_tests.step);
    test_step.dependOn(&run_jam_render_unit_tests.step);
    test_step.dependOn(&run_signed_jam_service_unit_tests.step);
    test_step.dependOn(&run_linking_service_unit_tests.step);
}
