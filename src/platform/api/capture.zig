//! Capture types and the primary-display entry point for capture-only ports.
const std = @import("std");
const png = @import("../../gfx/png.zig");

pub const native = switch (@import("builtin").os.tag) {
    .windows => @import("../windows/capture.zig"),
    .macos => @import("../macos/capture.zig"),
    else => void,
};

pub const Source = enum { primary, screens, window };

/// The returned pixels belong to the caller. Host tests use file input.
pub fn snapshot(gpa: std.mem.Allocator, io: std.Io, mode: Source) !png.Image {
    if (native == void) return error.NoDisplayBackend;
    return native.capture(gpa, io, mode);
}

pub const Mode = enum { annotate, area, text, pin, region };

/// Resolve the preview selection to original pixels before sampling.
pub fn selectRegion(gpa: std.mem.Allocator, io: std.Io, preview: bool) !@import("../../geom.zig").Rect {
    if (native == void) return error.NoDisplayBackend;
    var image = try snapshot(gpa, io, .primary);
    defer image.deinit(gpa);
    var win = try native.Window.init();
    defer win.deinit();
    var editor = try @import("../../ui/capture_editor.zig").Editor.init(gpa, &image, win.max_w, win.max_h, win.scale120, .region, null);
    defer editor.deinit();
    editor.preview_space = preview;
    try win.show(&editor);
    if (editor.failure) |err| return err;
    if (editor.result != .save) return error.Cancelled;
    return editor.core.doc.sel orelse error.Cancelled;
}

/// True means the edited image should be written to the selected output.
pub fn edit(gpa: std.mem.Allocator, image: *png.Image, save_path: *?[]u8, recent: *@import("../host/history.zig").Session, mode: Mode) !bool {
    if (native == void) return error.NoDisplayBackend;
    var window = try native.Window.init();
    defer window.deinit();
    var editor = try @import("../../ui/capture_editor.zig").Editor.init(gpa, image, window.max_w, window.max_h, window.scale120, mode, recent);
    defer editor.deinit();
    if (mode != .pin) try window.show(&editor);
    if (mode == .pin or editor.core.win.pin_requested) {
        try editor.makePin();
        try window.show(&editor);
        return false;
    }
    const save = try editor.finish();
    save_path.* = editor.save_path;
    editor.save_path = null;
    return save;
}

/// How the last capture got its pixels, for Settings and `shotlet
/// permissions`: the shell integration, the compositor directly, or a
/// portal (with its permission).
pub const Path = enum {
    direct,
    portal,
    shell,
};

/// Whether a scrolling capture can run here, asked before the person
/// picks a region: it needs frames of the region while the content
/// scrolls, from the shell integration or the compositor directly.
pub const ScrollSupport = enum {
    available,
    /// the shell integration would do it: installed, it loads at the
    /// next login
    shell_needs_login,
    /// the shell integration would do it: not installed (or disabled)
    shell_missing,
    /// the shell integration would do it: installed but not running
    /// (turned off, failed, out of date)
    shell_off,
    /// neither the shell integration nor direct capture here
    unsupported,
};

/// `shotlet permissions ...` as parsed: show where captures stand, or
/// forget what they keep (src/cli/cmds_more.zig has its words).
pub const PermissionsCli = union(enum) {
    status,
    reset: struct {
        /// only list what would go
        dry_run: bool = false,
    },
};
