//! A recording's file handed on: to the clipboard (its uri, and the bytes
//! as video/mp4 or image/gif), or copied where the person chooses.

const std = @import("std");
const uri_mod = @import("../uri.zig");
const env_mod = @import("../app/env.zig");
const config = @import("../app/config.zig");
const deliver = @import("../app/deliver.zig");
const filename = @import("../app/filename.zig");
const sys = @import("../platform/api.zig").sys;
const window = @import("../platform/api.zig").window;
const desktop = @import("../platform/api.zig").desktop;
const settings_mod = @import("settings.zig");

/// Larger files go on the clipboard as a file reference only.
const max_clipboard_bytes = 256 * 1024 * 1024;

pub fn mimeOf(path: []const u8) []const u8 {
    return if (std.ascii.endsWithIgnoreCase(path, ".gif")) "image/gif" else "video/mp4";
}

/// Copy: the file as text/uri-list (file managers, chat apps) and, when
/// not too large, its bytes as its own type.
pub fn copyToClipboard(gpa: std.mem.Allocator, win: *window.Window, path: []const u8) !void {
    const uri = try uri_mod.fileUriList(gpa, path);
    errdefer gpa.free(uri);
    const size = try sys.fileSize(path);
    const bytes: []u8 = if (size <= max_clipboard_bytes) try sys.readFileAlloc(gpa, path, max_clipboard_bytes) else &.{};
    errdefer gpa.free(bytes);
    const both = [_][]const u8{ "text/uri-list", mimeOf(path) };
    try win.setClipboardFile(if (bytes.len > 0) &both else both[0..1], uri, bytes);
}

/// Ask where (the desktop's save dialog, as a screenshot's Save As does:
/// deliver.askTarget) and copy the recording there; the new path, or null
/// when cancelled.
pub fn saveAs(gpa: std.mem.Allocator, env: env_mod.Env, bus: *desktop.Bus, src: []const u8) !?[]u8 {
    var dir_buf: [1024]u8 = undefined;
    const cfg = config.load(gpa, env.home);
    const dir = try settings_mod.outputDir(gpa, &cfg.record, env.home, &dir_buf);
    const name = std.fs.path.basename(src);
    const opts: desktop.SaveOptions = .{ .title = "Save Recording", .current_name = name, .current_folder = dir };
    const file = switch (try deliver.askTarget(gpa, bus, opts, filename.extension(src), null)) {
        .path => |p| p,
        .cancelled => return null,
        .unavailable => return error.NoFileChooser,
    };
    errdefer file.abort(gpa);
    const path = file.name;
    if (!std.mem.eql(u8, path, src)) try sys.copyAtomic(src, path, 0o600);
    return path;
}

const testutil = @import("../testutil.zig");

test "failed replacement preserves the recording, successful replacement commits it" {
    const gpa = std.testing.allocator;
    var tmp = try testutil.TmpDir.init("shotlet-files");
    defer tmp.deinit();
    var a: [256]u8 = undefined;
    var b: [256]u8 = undefined;
    const pa = try tmp.join(&a, "a.mp4");
    const pb = try tmp.join(&b, "b.mp4");
    try tmp.write("a.mp4", "video bytes");
    try tmp.write("b.mp4", "original");
    // A directory opens for reading on Linux but fails during the copy.
    try std.testing.expectError(error.IsDir, sys.copyAtomic(tmp.path, pb, 0o600));
    const original = try sys.readFileAlloc(gpa, pb, 64);
    defer gpa.free(original);
    try std.testing.expectEqualStrings("original", original);
    try sys.copyAtomic(pa, pb, 0o600);
    const got = try sys.readFileAlloc(gpa, pb, 64);
    defer gpa.free(got);
    try std.testing.expectEqualStrings("video bytes", got);
    try std.testing.expectEqualStrings("image/gif", mimeOf("/x/A.GIF"));
}
