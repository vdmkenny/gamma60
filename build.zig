const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const gamma60 = b.addModule("gamma60", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    gamma60.addAnonymousImport("sort.g60", .{ .root_source_file = b.path("examples/sort.g60") });
    const clap = b.dependency("clap", .{ .target = target, .optimize = optimize }).module("clap");
    const command_line = b.createModule(.{
        .root_source_file = b.path("src/command_line.zig"),
        .imports = &.{.{ .name = "gamma60", .module = gamma60 }},
    });

    const emulator = b.addExecutable(.{
        .name = "gamma60",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "gamma60", .module = gamma60 },
                .{ .name = "clap", .module = clap },
                .{ .name = "command_line", .module = command_line },
            },
        }),
    });
    b.installArtifact(emulator);

    const run = b.addRunArtifact(emulator);
    run.addPassthruArgs();
    b.step("run", "Run the emulator").dependOn(&run.step);

    // The window needs a C++ compiler and packages that the rest does not.
    if (b.option(bool, "desk", "Also build gamma60-desk, the operator's desk in a window") orelse false) {
        addDesk(b, target, optimize, &.{
            .{ .name = "gamma60", .module = gamma60 },
            .{ .name = "clap", .module = clap },
            .{ .name = "command_line", .module = command_line },
        });
    }

    const run_tests = b.addRunArtifact(b.addTest(.{ .root_module = gamma60 }));
    const test_step = b.step("test", "Run the tests");
    test_step.dependOn(&run_tests.step);

    // 3 at 12.50, 10 at 0.99 and 1 at 149.00: exponent 48, mantissa 0000019640.
    expectRun(b, test_step, emulator, "examples/invoice.g60", &.{ "1023", "1024" },
        \\At rest at 20780 us
        \\ 1023  22000000  |R   |
        \\ 1024  00313100  | YY |
        \\
    );
    // 12 at 149.95.
    expectRun(b, test_step, emulator, "examples/invoice_line.g60", &.{ "2000", "2002", "2003", "2008", "2009", "2010" },
        \\At rest at 1990 us
        \\ 2000  22172514  |ROUL|
        \\ 2002  24004342  |T 32|
        \\ 2003  00004142  |  12|
        \\ 2008  00005241  |  *1|
        \\ 2009  47515153  |799,|
        \\ 2010  44400000  |40  |
        \\
    );

    // Printed at the full speed of five lines a second.
    expectRun(b, test_step, emulator, "examples/invoice_list.g60", &.{},
        \\At rest at 1168710 us
        \\DESIGNATION  QTE         PRIX        TOTAL
        \\ROULEMENT 32  12      *149,95     *1799,40
        \\VIS M6 X 20  400          ,35      *140,00
        \\COURROIE A40   3       *82,50      *247,50
        \\
        \\TOTAL                             *2186,90
        \\The printer calls the operator (green lamp)
        \\
    );

    expectRun(b, test_step, emulator, "examples/lamps.g60", &.{},
        \\At rest at 2401100 us
        \\LAMPE 1
        \\LAMPE 2
        \\LAMPE 3
        \\
    );
    const punched = b.addRunArtifact(emulator);
    punched.addArg("punch");
    punched.addFileArg(b.path("examples/addition.g60"));
    const brought_in = b.addRunArtifact(emulator);
    brought_in.addArgs(&.{ "run", "--reader" });
    brought_in.addFileArg(punched.captureStdOut(.{}));
    brought_in.addFileArg(b.path("examples/loader.g60"));
    brought_in.addCheck(.{ .expect_stdout_match = "PRIX EN CENTIMES :\nThe desk waits for an order\n" });
    test_step.dependOn(&brought_in.step);

    const answered = b.addRunArtifact(emulator);
    answered.addArgs(&.{ "run", "--reader" });
    answered.addFileArg(b.path("examples/prices.txt"));
    answered.addFileArg(b.path("examples/addition.g60"));
    answered.expectStdOutEqual(
        \\At rest at 11904620 us
        \\PRIX EN CENTIMES :
        \\12500
        \\PRIX EN CENTIMES :
        \\35
        \\PRIX EN CENTIMES :
        \\8250
        \\PRIX EN CENTIMES :
        \\
        \\TOTAL FRANCS    *207,85
        \\
    );
    test_step.dependOn(&answered.step);

    const tape_punched = b.addRunArtifact(emulator);
    tape_punched.addArgs(&.{ "run", "--peba" });
    const stock = tape_punched.addOutputFileArg("stock.ptp");
    tape_punched.addFileArg(b.path("examples/tape_punch.g60"));
    const tape_listed = b.addRunArtifact(emulator);
    tape_listed.addArgs(&.{ "run", "--leba" });
    tape_listed.addFileArg(stock);
    tape_listed.addFileArg(b.path("examples/tape_list.g60"));
    tape_listed.expectStdOutEqual(
        \\At rest at 968870 us
        \\
        \\ROULEMENT 32  12      *149,95
        \\VIS M6 X 20  400          ,35
        \\COURROIE A40   3       *82,50
        \\The printer calls the operator (green lamp)
        \\
    );
    test_step.dependOn(&tape_listed.step);

    const zones_listed = b.addRunArtifact(emulator);
    zones_listed.addArgs(&.{ "run", "--leba" });
    zones_listed.addFileArg(stock);
    zones_listed.addFileArg(b.path("examples/tape_zones.g60"));
    zones_listed.expectStdOutEqual(
        \\At rest at 968870 us
        \\
        \\ROULEMENT 32  12      *149,95
        \\VIS M6 X 20  400          ,35
        \\COURROIE A40   3       *82,50
        \\The printer calls the operator (green lamp)
        \\
    );
    test_step.dependOn(&zones_listed.step);

    const cards_punched = b.addRunArtifact(emulator);
    cards_punched.addArgs(&.{ "run", "--stacker" });
    const deck = cards_punched.addOutputFileArg("stock.crd");
    cards_punched.addFileArg(b.path("examples/card_punch.g60"));
    const cards_listed = b.addRunArtifact(emulator);
    cards_listed.addArgs(&.{ "run", "--cards" });
    cards_listed.addFileArg(deck);
    cards_listed.addFileArg(b.path("examples/card_list.g60"));
    cards_listed.expectStdOutEqual(
        \\At rest at 2359070 us
        \\
        \\ROULEMENT 32     12    *149,95
        \\VIS M6 X 20     400        ,35
        \\COURROIE A40      3     *82,50
        \\The card unit calls the operator (green lamp)
        \\
    );
    test_step.dependOn(&cards_listed.step);

    const recorded = b.addRunArtifact(emulator);
    recorded.addArgs(&.{ "run", "--tape" });
    const old_stock = recorded.addPrefixedOutputFileArg("5=", "stock.tap");
    recorded.addFileArg(b.path("examples/stock_master.g60"));
    const updated = b.addRunArtifact(emulator);
    updated.addArgs(&.{ "run", "--protect", "5", "--tape" });
    updated.addPrefixedFileArg("5=", old_stock);
    updated.addArg("--tape");
    const new_stock = updated.addPrefixedOutputFileArg("6=", "new.tap");
    updated.addArg("--cards");
    updated.addFileArg(b.path("examples/stock_moves.crd"));
    updated.addFileArg(b.path("examples/stock_update.g60"));
    updated.expectStdOutEqual(
        \\At rest at 4168970 us
        \\
        \\CODE  DESIGNATION   ANCIEN ENTREES SORTIES  NOUVEAU        VALEUR
        \\
        \\A040  COURROIE A40       3      10       4  +     9  +    *742,50
        \\B032  ROULEMENT 32      12               5  +     7  +   *1049,65   A COMMANDER
        \\C001  INCONNU                   20
        \\E010  ECROU M6 ZIN    1200             800  +   400  +     *48,00   A COMMANDER
        \\E012  ECROU M8 ZIN     950     500          +  1450  +    *261,00
        \\J120  JOINT 120 MM      64      40      21  +    83  +    *282,20
        \\M003  MOTEUR 3 KW        2               1  +     1  +   *4150,00
        \\P008  POULIE 80 MM      15               3  +    12  +    *447,00
        \\V620  VIS M6 X 20      400             175  +   225  +     *78,75   A COMMANDER
        \\V825  VIS M8 X 25      310     200          +   510  +    *244,80
        \\Z999  INCONNU                            2
        \\
        \\VALEUR DU STOCK                                      +   *8999,90
        \\The card unit calls the operator (green lamp)
        \\The printer calls the operator (green lamp)
        \\Drive 5 calls the operator (green lamp)
        \\Drive 6 calls the operator (green lamp)
        \\
    );
    test_step.dependOn(&updated.step);

    // The new file serves as the old one, with no cards.
    const unchanged = b.addRunArtifact(emulator);
    unchanged.addArgs(&.{ "run", "--protect", "5", "--tape" });
    unchanged.addPrefixedFileArg("5=", new_stock);
    unchanged.addArg("--tape");
    _ = unchanged.addPrefixedOutputFileArg("6=", "newer.tap");
    unchanged.addArg("--cards");
    unchanged.addFileArg(b.addWriteFiles().add("none.crd", ""));
    unchanged.addFileArg(b.path("examples/stock_update.g60"));
    unchanged.addCheck(.{ .expect_stdout_match = "VALEUR DU STOCK                                      +   *8999,90\n" });
    test_step.dependOn(&unchanged.step);

    const checker = b.addExecutable(.{
        .name = "check_citations",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/check_citations.zig"),
            .target = b.graph.host,
            .imports = &.{.{ .name = "gamma60", .module = gamma60 }},
        }),
    });
    const run_checker = b.addRunArtifact(checker);
    run_checker.addDirectoryArg(b.path("src"));
    // The directory's contents are not tracked as inputs.
    run_checker.has_side_effects = true;
    const check_step = b.step("check", "Check formatting and citations");
    check_step.dependOn(&run_checker.step);
    check_step.dependOn(&b.addFmt(.{ .paths = &.{ b.path("src"), b.path("tools"), b.path("build.zig") }, .check = true }).step);

    const docs = b.addUpdateSourceFiles();
    for ([_]struct { []const u8, []const u8 }{
        .{ "bibliography", "docs/BIBLIOGRAPHY.md" },
        .{ "register", "docs/REGISTER.md" },
    }) |document| {
        const command, const path = document;
        const write = b.addRunArtifact(emulator);
        write.addArg(command);
        docs.addCopyFileToSource(write.captureStdOut(.{}), path);
    }
    b.step("docs", "Write the bibliography and the register").dependOn(&docs.step);
}

fn addDesk(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    imports: []const std.Build.Module.Import,
) void {
    // Each returns null on the first pass, while its package is being fetched.
    const zgui = b.lazyDependency("zgui", .{ .target = target, .optimize = optimize, .backend = .glfw_opengl3 }) orelse return;
    const zglfw = b.lazyDependency("zglfw", .{ .target = target, .optimize = optimize }) orelse return;
    const zopengl = b.lazyDependency("zopengl", .{ .target = target }) orelse return;

    const desk = b.addExecutable(.{
        .name = "gamma60-desk",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/desk/window/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = imports,
        }),
    });
    desk.root_module.addImport("zgui", zgui.module("root"));
    const imgui = zgui.artifact("imgui");
    // Without this GLFW's header asks for the system's OpenGL headers, which
    // nothing here uses.
    imgui.root_module.addCMacro("GLFW_INCLUDE_NONE", "");
    if (target.result.os.tag == .macos) {
        const system_sdk = b.lazyDependency("system_sdk", .{}) orelse return;
        for ([_]*std.Build.Module{ imgui.root_module, desk.root_module }) |module| {
            module.addFrameworkPath(system_sdk.path("macos12/System/Library/Frameworks"));
            module.addSystemIncludePath(system_sdk.path("macos12/usr/include"));
            module.addLibraryPath(system_sdk.path("macos12/usr/lib"));
        }
    }
    desk.root_module.linkLibrary(imgui);
    desk.root_module.addImport("zglfw", zglfw.module("root"));
    desk.root_module.linkLibrary(zglfw.artifact("glfw"));
    desk.root_module.addImport("zopengl", zopengl.module("root"));
    b.installArtifact(desk);
}

/// Runs an example and compares what it prints, with some words of core.
fn expectRun(b: *std.Build, step: *std.Build.Step, emulator: *std.Build.Step.Compile, path: []const u8, addresses: []const []const u8, output: []const u8) void {
    const run = b.addRunArtifact(emulator);
    run.addArg("run");
    for (addresses) |address| run.addArgs(&.{ "--dump", address });
    run.addFileArg(b.path(path));
    run.expectStdOutEqual(output);
    step.dependOn(&run.step);
}
