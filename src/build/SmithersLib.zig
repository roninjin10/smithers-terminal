const SmithersLib = @This();

const std = @import("std");
const RunStep = std.Build.Step.Run;
const Config = @import("Config.zig");

step: *std.Build.Step,
artifact: *std.Build.Step.InstallArtifact,
output: std.Build.LazyPath,
dsym: ?std.Build.LazyPath,
pkg_config: ?std.Build.LazyPath,

pub fn initShared(
    b: *std.Build,
    config: *const Config,
) !SmithersLib {
    const target = config.target;
    const lib = b.addLibrary(.{
        .name = "smithers",
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/smithers/main.zig"),
            .target = target,
            .optimize = config.optimize,
            .strip = config.strip,
            .omit_frame_pointer = config.strip,
            .unwind_tables = if (config.strip) .none else .sync,
        }),
        .version = std.SemanticVersion{ .major = 0, .minor = 1, .patch = 0 },
    });

    lib.linkLibC();

    if (target.result.os.tag.isDarwin()) {
        try @import("apple_sdk").addPaths(b, lib);
        lib.addLibraryPath(.{ .cwd_relative = "/opt/homebrew/opt/sqlite/lib" });
        lib.addIncludePath(.{ .cwd_relative = "/opt/homebrew/opt/sqlite/include" });
    }

    lib.root_module.linkSystemLibrary("sqlite3", .{
        .preferred_link_mode = .dynamic,
        .search_strategy = .paths_first,
    });

    lib.installHeadersDirectory(
        b.path("include"),
        "",
        .{ .include_extensions = &.{"smithers.h"} },
    );

    const dsymutil: ?std.Build.LazyPath = dsymutil: {
        if (!target.result.os.tag.isDarwin()) {
            break :dsymutil null;
        }

        const dsymutil = RunStep.create(b, "dsymutil");
        dsymutil.addArgs(&.{"dsymutil"});
        dsymutil.addFileArg(lib.getEmittedBin());
        dsymutil.addArgs(&.{"-o"});
        const output = dsymutil.addOutputFileArg("libsmithers.dSYM");
        break :dsymutil output;
    };

    const pc: std.Build.LazyPath = pc: {
        const wf = b.addWriteFiles();
        break :pc wf.add("libsmithers.pc", b.fmt(
            \\prefix={s}
            \\includedir=${{prefix}}/include
            \\libdir=${{prefix}}/lib
            \\
            \\Name: libsmithers
            \\URL: https://github.com/ghostty-org/ghostty
            \\Description: Smithers AI agent library
            \\Version: 0.1.0
            \\Requires: sqlite3
            \\Cflags: -I${{includedir}}
            \\Libs: -L${{libdir}} -lsmithers
        , .{b.install_prefix}));
    };

    return .{
        .step = &lib.step,
        .artifact = b.addInstallArtifact(lib, .{}),
        .output = lib.getEmittedBin(),
        .dsym = dsymutil,
        .pkg_config = pc,
    };
}

pub fn initStatic(
    b: *std.Build,
    config: *const Config,
) !SmithersLib {
    const lib = b.addLibrary(.{
        .name = "smithers",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/smithers/main.zig"),
            .target = config.target,
            .optimize = config.optimize,
            .strip = config.strip,
            .omit_frame_pointer = config.strip,
            .unwind_tables = if (config.strip) .none else .sync,
        }),
        .use_llvm = true,
    });

    lib.linkLibC();

    if (config.target.result.os.tag.isDarwin()) {
        try @import("apple_sdk").addPaths(b, lib);
        lib.addLibraryPath(.{ .cwd_relative = "/opt/homebrew/opt/sqlite/lib" });
        lib.addIncludePath(.{ .cwd_relative = "/opt/homebrew/opt/sqlite/include" });
    }

    lib.root_module.linkSystemLibrary("sqlite3", .{
        .preferred_link_mode = .dynamic,
        .search_strategy = .paths_first,
    });
    lib.bundle_compiler_rt = true;
    lib.bundle_ubsan_rt = true;

    return .{
        .step = &lib.step,
        .artifact = b.addInstallArtifact(lib, .{}),
        .output = lib.getEmittedBin(),
        .dsym = null,
        .pkg_config = null,
    };
}

pub fn install(
    self: *const SmithersLib,
    step: *std.Build.Step,
) void {
    const b = step.owner;
    step.dependOn(&self.artifact.step);
    if (self.pkg_config) |pkg_config| {
        step.dependOn(&b.addInstallFileWithDir(
            pkg_config,
            .prefix,
            "share/pkgconfig/libsmithers.pc",
        ).step);
    }
}

pub fn installHeader(self: *const SmithersLib) void {
    const b = self.step.owner;
    const header_install = b.addInstallHeaderFile(
        b.path("include/smithers.h"),
        "smithers.h",
    );
    b.getInstallStep().dependOn(&header_install.step);
}

pub fn initTestCli(
    b: *std.Build,
    config: *const Config,
) *std.Build.Step.Compile {
    const exe = b.addExecutable(.{
        .name = "smithers-test",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/smithers/test_cli.zig"),
            .target = config.target,
            .optimize = config.optimize,
        }),
    });

    exe.linkLibC();

    if (config.target.result.os.tag.isDarwin()) {
        @import("apple_sdk").addPaths(b, exe) catch {};
        exe.addLibraryPath(.{ .cwd_relative = "/opt/homebrew/opt/sqlite/lib" });
        exe.addIncludePath(.{ .cwd_relative = "/opt/homebrew/opt/sqlite/include" });
    }

    exe.root_module.linkSystemLibrary("sqlite3", .{
        .preferred_link_mode = .dynamic,
        .search_strategy = .paths_first,
    });

    return exe;
}
