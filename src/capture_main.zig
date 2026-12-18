//! Entry point for the native capture and annotation ports.
const std = @import("std");
const builtin = @import("builtin");
const parse = @import("cli/parse.zig");
const spec = @import("cli/spec.zig");
const png = @import("gfx/png.zig");
const Rect = @import("geom.zig").Rect;
const capture = @import("platform/api/capture.zig");

const menu = @import("platform/host/menu.zig");
const settings = @import("platform/host/settings.zig");
const history = @import("platform/host/history.zig");
const control = @import("platform/host/control.zig");
const session = @import("platform/host/session.zig");
const output_option: spec.Option = .{ .long = "out", .short = 'o', .kind = .file, .value = "FILE", .default = "shotlet.png", .help = "Create a new PNG without overwriting existing files" };

fn selection(comptime id: spec.Id, summary: []const u8) spec.Command {
    return .{ .id = id, .name = @tagName(id), .group = .capture, .summary = summary, .usage = &.{@tagName(id) ++ " [--edit] [--out FILE]"}, .options = &.{ .{ .long = "edit", .help = "Annotate before saving" }, output_option, history.editable, history.option } };
}
const screens = selection(.screens, "Capture all displays in a single PNG");
const window = selection(.window, "Choose a window to capture");
const area: spec.Command = .{ .id = .area, .name = "area", .group = .capture, .summary = "Select an area of the primary display and annotate it", .usage = &.{"area [--out FILE]"}, .options = &.{ output_option, history.editable, history.option } };
const text: spec.Command = .{ .id = .text, .name = "text", .group = .capture, .summary = "Select an area and copy its text with Tesseract", .usage = &.{"text"} };
const fullscreen: spec.Command = .{ .id = .fullscreen, .name = "fullscreen", .group = .capture, .summary = "Save the primary display as a PNG", .usage = &.{"fullscreen [--out FILE]"}, .options = &.{ output_option, history.option } };
const pin: spec.Command = .{
    .id = .pin,
    .name = "pin",
    .group = .edit_pin,
    .summary = "Keep a PNG above other windows until Esc",
    .usage = &.{"pin FILE"},
    .args = &.{.{ .name = "FILE", .kind = .file, .required = true, .help = "PNG to pin" }},
};
const edit: spec.Command = .{
    .id = .edit,
    .name = "edit",
    .group = .edit_pin,
    .summary = "Annotate a PNG in a window and save a new copy",
    .usage = &.{"edit FILE [--out FILE]"},
    .options = &.{ output_option, history.editable, history.option },
    .args = &.{.{ .name = "FILE", .kind = .file, .required = true, .help = "PNG to edit" }},
};

const shot: spec.Command = .{
    .id = .shot,
    .name = "shot",
    .group = .capture,
    .summary = "Save a screenshot as a PNG",
    .usage = &.{ "", "daemon [--no-shortcuts]", "settings [--set KEY=VALUE]", "window [--edit] [--out FILE]", "screens [--edit] [--out FILE]", "history [ID]", "area [--out FILE]", "text", "fullscreen [--out FILE]", "edit FILE [--out FILE]", "pin FILE", "scroll [--region X,Y,W,H] [--seconds N] [--out FILE]", "record [--gif] [--region X,Y,W,H] [--seconds N] [--out FILE]", "shot [--edit] [--from FILE] [--sel X,Y,W,H] [--out FILE]" },
    .description = "With no arguments, open the primary display in the editor. Use shot to save directly or edit FILE to annotate a PNG.",
    .options = &.{
        .{ .long = "edit", .help = "Open the editor. Ctrl+S saves, Enter copies and Esc cancels" },
        .{ .long = "from", .kind = .file, .value = "FILE", .help = "Read a PNG instead of capturing the screen" },
        .{ .long = "sel", .kind = .rect, .value = "X,Y,W,H", .help = "Crop in pixels from the top left" },
        history.editable,
        history.option,
        output_option,
    },
};

pub fn main(init: std.process.Init) !void {
    @import("platform/api.zig").sys.io = init.io;
    @import("platform/api.zig").sys.executable_path = init.environ_map.get("PATH") orelse "";
    @import("platform/api/switches.zig").init(init.environ_map);
    const arena = init.arena.allocator();
    try history.init(arena, init.environ_map);
    settings.init(arena);
    const argv = try init.minimal.args.toSlice(arena);
    if (@import("builtin").os.tag == .macos and (argv.len <= 1 or (argv.len == 2 and std.mem.startsWith(u8, argv[1], "-psn_")))) {
        const exe = try std.process.executablePathAlloc(init.io, arena);
        if (std.mem.endsWith(u8, exe, ".app/Contents/MacOS/shotlet")) {
            const home = init.environ_map.get("HOME") orelse return error.NoHome;
            const pictures = try std.fs.path.join(arena, &.{ home, "Pictures" });
            std.process.setCurrentPath(init.io, pictures) catch try std.process.setCurrentPath(init.io, home);
            return menu.run(true, null);
        }
    }
    const args: []const [:0]const u8 = if (argv.len <= 1) &.{ "shot", "--edit" } else argv[1..];
    const io = init.io;
    var msg = std.Io.Writer.Allocating.init(arena);
    if (parse.isHelp(args[0])) return help(io, &msg, &shot);
    if (std.mem.eql(u8, args[0], "--version") or std.mem.eql(u8, args[0], "-V"))
        return std.Io.File.stdout().writeStreamingAll(io, "shotlet " ++ @import("version").string ++ "\n");
    const command = for ([_]*const spec.Command{ &shot, &menu.command, &settings.command, &screens, &window, &history.command, &area, &fullscreen, &text, &edit, &pin, &session.scroll, &session.record }) |cmd| {
        if (cmd.named(args[0])) break cmd;
    } else {
        try std.Io.File.stderr().writeStreamingAll(io, "Run 'shotlet --help' to see available commands.\n");
        std.process.exit(2);
    };
    switch (try parse.forCommand(arena, command, args[1..])) {
        .help => return help(io, &msg, command),
        .fail => |f| {
            try @import("cli/errors.zig").write(&msg.writer, f);
            try std.Io.File.stderr().writeStreamingAll(io, msg.written());
            std.process.exit(2);
        },
        .run => |p| save(io, p) catch |err| {
            if (err == error.Cancelled) return;
            std.debug.print("shotlet {s}: {s}\n", .{ command.name, @errorName(err) });
            std.process.exit(1);
        },
        else => unreachable,
    }
}

fn help(io: std.Io, msg: *std.Io.Writer.Allocating, command: *const spec.Command) !void {
    try @import("cli/help.zig").command(&msg.writer, .{}, .of(command));
    try std.Io.File.stdout().writeStreamingAll(io, msg.written());
}

fn save(io: std.Io, p: parse.Parsed) !void {
    const gpa = std.heap.smp_allocator;
    if (p.id() == .daemon) return menu.run(!p.flag("no-shortcuts"), p.flag("print-screen"));
    if (p.id() == .settings and p.flag("open") or p.id() == .history and p.flag("browse")) {
        if (p.opts.len != 1 or p.arg(0) != null) return error.ConflictingOptions;
        return @import("platform/host/panels.zig").show(gpa, p.id() == .history);
    }
    if (p.id() == .settings) return settings.run(gpa, p.value("set"));
    if (p.id() == .record and try control.request(p)) return;
    if (p.id() == .history and p.arg(0) == null) return history.list(gpa);
    const interactive = p.id() == .history or p.id() == .edit or p.id() == .area or p.id() == .text or p.flag("edit");
    const owner = if (interactive and @import("app/env.zig").xdg.state_home != null)
        (try control.claimEditor()) orelse return
    else
        null;
    defer if (owner) |f| f.close(io);
    if (p.id() == .text and !@import("platform/api.zig").ocr.available()) return error.TesseractUnavailable;
    var name: [64]u8 = undefined;
    const dest = if (p.id() == .pin) "" else try destination(io, p.value("out"), &name, try session.extension(p));
    if (p.id() == .record) {
        var output = try createOutput(io, dest);
        defer output.deinit(io);
        _ = session.run(gpa, io, p, output.file) catch |err| switch (@as(anyerror, err)) {
            error.Discarded => return,
            else => return err,
        };
        return output.link(io);
    }
    if (p.flag("editable-history") and !interactive) return error.EditRequired;
    var recent = history.Session{ .enabled = p.flag("history") or settings.current.history or p.flag("editable-history"), .editable = p.flag("editable-history") };
    defer recent.deinit(gpa);
    var image = if (p.id() == .history) try recent.reopen(gpa, p.arg(0).?) else if (p.id() == .scroll)
        (try session.run(gpa, io, p, null)) orelse return error.MissingImage
    else if (p.value("from") orelse p.arg(0)) |path|
        try png.readFile(gpa, io, path)
    else
        try capture.snapshot(gpa, io, switch (p.id()) {
            .screens => .screens,
            .window => .window,
            else => .primary,
        });
    defer image.deinit(gpa);
    if (p.rect("sel")) |a| {
        const rect: Rect = .{ .x = a[0], .y = a[1], .w = a[2], .h = a[3] };
        const crop = try image.crop(gpa, rect);
        image.deinit(gpa);
        image = crop;
    }
    var chosen: ?[]u8 = null;
    defer if (chosen) |path| gpa.free(path);
    if ((interactive or p.id() == .pin) and !try capture.edit(gpa, &image, &chosen, &recent, switch (p.id()) {
        .pin => .pin,
        .area => .area,
        .text => .text,
        else => .annotate,
    })) return;
    var output = try createOutput(io, chosen orelse dest);
    defer output.deinit(io);
    const bytes = try png.encodeWith(gpa, image.pixels, image.width, image.height, .{ .alpha = .auto });
    defer gpa.free(bytes);
    try output.file.writeStreamingAll(io, bytes);
    try output.link(io);
    if (recent.enabled) history.remember(gpa, image, bytes, chosen orelse dest, &recent) catch |err| std.debug.print("Saved PNG, could not update history ({t})\n", .{err});
    if (interactive) std.debug.print("Saved {s}\n", .{chosen orelse dest});
}

fn createOutput(io: std.Io, dest: []const u8) !std.Io.File.Atomic {
    return std.Io.Dir.cwd().createFileAtomic(io, dest, .{
        .permissions = if (builtin.os.tag == .windows) .default_file else .fromMode(0o600),
    });
}

/// Check before opening the window. Atomic.link still protects against
/// another process creating the same file while the editor is open.
fn destination(io: std.Io, requested: ?[]const u8, buffer: []u8, ext: []const u8) ![]const u8 {
    for (0..10000) |i| {
        const path = requested orelse if (i == 0) try std.fmt.bufPrint(buffer, "shotlet.{s}", .{ext}) else try std.fmt.bufPrint(buffer, "shotlet-{d}.{s}", .{ i, ext });
        std.Io.Dir.cwd().access(io, path, .{}) catch |err| switch (err) {
            error.FileNotFound => return path,
            else => return err,
        };
        if (requested != null) return error.PathAlreadyExists;
    }
    return error.NoAvailableName;
}
