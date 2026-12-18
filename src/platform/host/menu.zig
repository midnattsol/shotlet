//! Shared menu entries and commands. The native event loop owns the menu
//! and registers shortcuts. Launches use an argument vector, never a shell.
const std = @import("std");
const sys = @import("sys.zig");
const spec = @import("../../cli/spec.zig");
const native = @import("../api/capture.zig").native;
pub const command: spec.Command = .{ .id = .daemon, .group = .settings, .name = "daemon", .summary = "Show the tray menu and enable global capture shortcuts", .usage = &.{"daemon [--no-shortcuts | --print-screen]"}, .options = &.{ .{ .long = "print-screen", .help = "Use Print Screen for area captures (F13 and Command+Shift+4 on macOS)" }, .{ .long = "no-shortcuts", .help = "Only show the menu" } } };
const Entry = struct { title: [:0]const u8, args: []const []const u8 = &.{} };
pub const items = [_]Entry{
    .{ .title = "Select area", .args = &.{"area"} },
    .{ .title = "Choose window", .args = &.{ "window", "--edit" } },
    .{ .title = "Capture display", .args = &.{ "shot", "--edit" } },
    .{ .title = "Capture all displays", .args = &.{ "screens", "--edit" } },
    .{ .title = "Copy text", .args = &.{"text"} },
    .{ .title = "Scrolling capture", .args = &.{ "scroll", "--select", "--auto", "--edit" } },
    .{ .title = "Scrolling capture (manual)", .args = &.{ "scroll", "--select", "--edit" } },
    .{ .title = "Record a region", .args = &.{ "record", "--select", "--seconds", "600" } },
    .{ .title = "Start recording", .args = &.{ "record", "--seconds", "600" } },
    .{ .title = "Pause recording", .args = &.{ "record", "--pause" } },
    .{ .title = "Resume recording", .args = &.{ "record", "--resume" } },
    .{ .title = "Stop and save", .args = &.{ "record", "--stop" } },
    .{ .title = "Discard recording", .args = &.{ "record", "--discard" } },
    .{ .title = "Recent captures", .args = &.{ "history", "--browse" } },
    .{ .title = "Settings", .args = &.{ "settings", "--open" } },
    .{ .title = "Quit Shotlet" },
};
pub const shortcuts = "AWF";

fn reap(proc: std.process.Child) void {
    var child = proc;
    const status = child.wait(sys.io) catch return;
    if (!status.success()) std.log.warn("Shotlet command failed", .{});
}
pub fn activate(index: usize) bool {
    if (index >= items.len) return true;
    const args = items[index].args;
    if (args.len == 0) return false;
    launch(args) catch |err| std.log.err("Could not launch command ({t})", .{err});
    return true;
}
pub fn openHistory() void {
    launch(&.{ "history", "--browse" }) catch |err| std.log.warn("Cannot open history ({t})", .{err});
}
pub fn launch(args: []const []const u8) !void {
    var path: [4096]u8 = undefined;
    const executable = path[0..try std.process.executablePath(sys.io, &path)];
    var argv: [8][]const u8 = undefined;
    argv[0] = executable;
    @memcpy(argv[1..][0..args.len], args);
    var child = try std.process.spawn(sys.io, .{ .argv = argv[0 .. args.len + 1] });
    errdefer child.kill(sys.io);
    const thread = try std.Thread.spawn(.{}, reap, .{child});
    thread.detach();
}
pub fn run(keys: bool, print_screen: ?bool) !void {
    if (native == void) return error.NoDisplayBackend;
    if (!keys and print_screen == true) return error.ConflictingOptions;
    try native.tray.run(keys, print_screen);
}
