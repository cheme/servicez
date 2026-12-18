const std = @import("std");

const Dependency = union(enum) {
    service: *const Service,
    module: std.Build.Module.Import,
};

fn serviceDependency(service: *const Service) Dependency {
    return .{ .service = service };
}

fn moduleDependency(name: []const u8, module: *std.Build.Module) Dependency {
    return .{ .module = .{ .name = name, .module = module } };
}

const ServiceOptions = struct {
    name: []const u8,
    root: []const u8,
    output: ?[]const u8 = null,
    deps: []const Dependency = &.{},
    tests: bool = false,
};

const Service = struct {
    name: []const u8,
    output: ?[]const u8,
    compile: *std.Build.Step.Compile,
    link: *std.Build.Step.Run,
    blob: std.Build.LazyPath,
    install_blob: *std.Build.Step.InstallFile,
};

const ServiceContext = struct {
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    servicez: *std.Build.Module,
    polkatool: []const u8,
    test_step: *std.Build.Step,

    fn addService(ctx: ServiceContext, options: ServiceOptions) *Service {
        const b = ctx.b;
        var imports: std.ArrayList(std.Build.Module.Import) = .empty;
        imports.append(b.allocator, .{ .name = "servicez", .module = ctx.servicez }) catch @panic("OOM");
        for (options.deps) |dep| switch (dep) {
            .module => |imp| imports.append(b.allocator, imp) catch @panic("OOM"),
            .service => {},
        };

        const compile = b.addLibrary(.{
            .linkage = .static,
            .name = options.name,
            .use_llvm = true,
            .use_lld = true,
            .root_module = b.createModule(.{
                .root_source_file = b.path(options.root),
                .target = ctx.target,
                .optimize = ctx.optimize,
                .pic = true,
                .strip = false,
                .imports = imports.items,
            }),
        });
        compile.link_emit_relocs = true;
        compile.pie = true;
        compile.lto = .none;
        compile.discard_local_symbols = true;
        compile.link_z_notext = false;
        b.installArtifact(compile);

        for (options.deps) |dep| switch (dep) {
            .service => |service| compile.step.dependOn(&service.compile.step),
            .module => {},
        };

        const obj = compile.getEmittedBin().dirname().path(b, b.fmt("{s}_zcu.o", .{options.name}));
        const link = b.addSystemCommand(&.{ ctx.polkatool, "link" });
        link.addFileArg(obj);
        link.addArg("-o");
        const blob = link.addOutputFileArg(b.fmt("{s}.polkavm", .{options.name}));
        link.setName(b.fmt("link {s}", .{options.name}));
        link.step.dependOn(&compile.step);
        for (options.deps) |dep| switch (dep) {
            .service => |service| link.step.dependOn(&service.link.step),
            .module => {},
        };

        const install_blob = b.addInstallFileWithDir(blob, .prefix, b.fmt("polkavm/{s}.polkavm", .{options.name}));

        if (options.tests) {
            const unit_tests = b.addTest(.{
                .root_module = b.createModule(.{
                    .root_source_file = b.path(options.root),
                    .target = ctx.target,
                    .optimize = ctx.optimize,
                    .imports = imports.items,
                }),
            });
            const run_tests = b.addRunArtifact(unit_tests);
            ctx.test_step.dependOn(&run_tests.step);
        }

        const service = b.allocator.create(Service) catch @panic("OOM");
        service.* = .{
            .name = options.name,
            .output = options.output,
            .compile = compile,
            .link = link,
            .blob = blob,
            .install_blob = install_blob,
        };
        return service;
    }
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const polkatool = b.option([]const u8, "polkatool", "Path to polkatool") orelse "polkavm/target/debug/polkatool";

    const slh_dsa_dep = b.dependency("slh_dsa", .{ .target = target, .optimize = optimize });
    const slh_dsa_mod = slh_dsa_dep.module("slh_dsa");

    const servicez = b.addModule("servicez", .{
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

    const test_step = b.step("test", "Run unit tests");

    const lib_unit_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/lib.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    test_step.dependOn(&b.addRunArtifact(lib_unit_tests).step);

    const store_unit_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/example/store.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    test_step.dependOn(&b.addRunArtifact(store_unit_tests).step);

    const ctx = ServiceContext{
        .b = b,
        .target = target,
        .optimize = optimize,
        .servicez = servicez,
        .polkatool = polkatool,
        .test_step = test_step,
    };

    const prime = ctx.addService(.{
        .name = "prime",
        .root = "src/guests/prime.zig",
        .tests = true,
    });
    const test_z = ctx.addService(.{
        .name = "test_z",
        .root = "src/guests/test_z.zig",
        .tests = true,
    });
    const hello = ctx.addService(.{
        .name = "example-hello-world",
        .root = "src/guests/example-hello-world.zig",
        .output = "example-hello-world.polkavm",
    });
    const mt = ctx.addService(.{
        .name = "mt",
        .root = "src/guests/mt.zig",
    });
    const jam_render = ctx.addService(.{
        .name = "jam_render",
        .root = "src/guests/jam_render.zig",
        .output = "jam-render.polkavm",
        .deps = &.{moduleDependency("example_format", example_format_mod)},
        .tests = true,
    });
    const slh_dsa_verify = ctx.addService(.{
        .name = "slh_dsa_verify",
        .root = "src/guests/slh_dsa_verify.zig",
        .output = "slh-dsa-verify.polkavm",
        .deps = &.{moduleDependency("slh_dsa", slh_dsa_mod)},
        .tests = true,
    });
    const linking_service = ctx.addService(.{
        .name = "linking_service",
        .root = "src/guests/linking_service.zig",
        .output = "linking-service.polkavm",
        .deps = &.{moduleDependency("example_store", example_store_mod)},
        .tests = true,
    });
    const signed_jam_service = ctx.addService(.{
        .name = "signed_jam_service",
        .root = "src/guests/signed_jam_service.zig",
        .output = "signed-jam-service-zig.polkavm",
        .deps = &.{
            moduleDependency("example_format", example_format_mod),
            serviceDependency(slh_dsa_verify),
            serviceDependency(jam_render),
        },
        .tests = true,
    });

    const services = [_]*Service{
        prime,
        test_z,
        hello,
        mt,
        jam_render,
        slh_dsa_verify,
        linking_service,
        signed_jam_service,
    };

    const blobs_step = b.step("blobs", "Link guest services into PVM blobs");
    blobs_step.dependOn(b.getInstallStep());
    const update_blobs = b.addUpdateSourceFiles();
    for (services) |service| {
        blobs_step.dependOn(&service.install_blob.step);
        if (service.output) |output| {
            update_blobs.addCopyFileToSource(service.blob, b.fmt("polkavm/guest-programs/output/{s}", .{output}));
        }
    }

    const update_blobs_step = b.step("update-blobs", "Update host example PVM blobs in polkavm/guest-programs/output");
    update_blobs_step.dependOn(&update_blobs.step);
    update_blobs_step.dependOn(blobs_step);
}
