//! Use the system capture tool so macOS handles screen recording consent.
pub const Window = @import("window.zig").Window;

const std = @import("std");
const png = @import("../../gfx/png.zig");

pub fn capture(gpa: std.mem.Allocator, io: std.Io, mode: @import("../api/capture.zig").Source) !png.Image {
    if (mode == .screens) return @import("frames.zig").screens(gpa);
    var nonce: [16]u8 = undefined;
    try io.randomSecure(&nonce);
    var buf: [96]u8 = undefined;
    const path = try std.fmt.bufPrint(&buf, "/tmp/shotlet-{x}/screen.png", .{&nonce});
    const dir = std.fs.path.dirname(path).?;
    try std.Io.Dir.createDirAbsolute(io, dir, .fromMode(0o700));
    defer std.Io.Dir.deleteDirAbsolute(io, dir) catch {};
    defer std.Io.Dir.deleteFileAbsolute(io, path) catch {};

    var child = try std.process.spawn(io, .{ .argv = if (mode == .window) &.{ "/usr/sbin/screencapture", "-x", "-i", "-W", "-o", "-t", "png", path } else &.{ "/usr/sbin/screencapture", "-x", "-m", "-t", "png", path } });
    defer child.kill(io);
    if (!(try child.wait(io)).success()) return error.CheckScreenRecordingPermission;
    return png.readFile(gpa, io, path);
}
pub const clipboard = @import("clipboard.zig");
pub const Frames = @import("frames.zig").Frames;

pub fn saveDialog(gpa: std.mem.Allocator) !?[]u8 {
    const objc = @import("objc.zig");
    const Id = objc.Id;
    const panel = objc.get(Id, objc.class("NSSavePanel"), "savePanel") orelse return error.SaveDialogFailed;
    const name = objc.one(Id, objc.class("NSString"), "stringWithUTF8String:", @as([*:0]const u8, "shotlet.png"));
    objc.one(void, panel, "setNameFieldStringValue:", name);
    if (objc.get(isize, panel, "runModal") != 1) return null;
    const url = objc.get(Id, panel, "URL") orelse return error.SaveDialogFailed;
    const path = objc.get(?[*:0]const u8, url, "fileSystemRepresentation") orelse return error.SaveDialogFailed;
    return try gpa.dupe(u8, std.mem.span(path));
}
pub const tray = @import("tray.zig");
