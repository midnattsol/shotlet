const std = @import("std");
const types = @import("../api/window.zig");

pub const InputEvent = types.InputEvent;
pub const Key = types.Key;
pub const KeyCode = types.KeyCode;
pub const Button = types.Button;
pub const max_surfaces = types.max_surfaces;
pub const max_outputs = types.max_outputs;
pub const Rect = types.Rect;
pub const Layer = types.Layer;
pub const OpenOptions = types.OpenOptions;
pub const Cursor = types.Cursor;
pub const Dropped = types.Dropped;
pub const DragState = types.DragState;
pub const DragIcon = types.DragIcon;

pub const Surface = types.SoftwareSurface;
pub const Window = struct {
    scale120: u32 = 120,
    frame_pending: bool = false,
    maximized: bool = true,
    tiled: bool = false,
    pin_requested: bool = false,
    alloc: std.mem.Allocator,
    pixels: []u32,
    surfaces: [1]Surface,
    width: u32,
    height: u32,
    ctrl: bool = false,
    shift: bool = false,
    alt: bool = false,
    cursor: Cursor = .arrow,
    accept_mimes: []const []const u8 = &.{},
    dropped: ?Dropped = null,
    copied_image: bool = false,
    pub fn deinit(self: *Window) void {
        self.alloc.free(self.pixels);
    }
    pub fn backBuffer(self: *Window) ![]u32 {
        return self.pixels;
    }
    pub fn present(self: *Window) !void {
        try self.presentSurface(0);
    }
    pub fn keyName(_: *Window, code: KeyCode, _: []u8) []const u8 {
        return code.label();
    }
    pub fn surfaceList(self: *Window) []Surface {
        return &self.surfaces;
    }
    pub fn backBufferOf(self: *Window, i: u8) ![]u32 {
        if (i != 0) return error.NoSuchSurface;
        return self.pixels;
    }
    pub fn presentSurface(_: *Window, i: u8) !void {
        if (i != 0) return error.NoSuchSurface;
    }
    pub fn setCursor(self: *Window, c: Cursor) !void {
        self.cursor = c;
    }
    pub fn setTextInput(_: *Window, _: bool, _: ?Rect) !void {}
    pub fn preedit(_: *const Window) []const u8 {
        return "";
    }
    const native = @import("../api/capture.zig").native;
    pub fn chooseSavePath(self: *Window) !?[]u8 {
        if (native == void) return error.NoDisplayBackend;
        return native.saveDialog(self.alloc);
    }

    pub fn setClipboardImage(self: *Window, pixels: []u32, w: u32, h: u32) !void {
        if (native == void) return error.Unavailable;
        try native.clipboard.image(self.alloc, pixels, w, h);
        self.copied_image = true;
        self.alloc.free(pixels);
    }
    pub fn setClipboardText(self: *Window, data: []u8) !void {
        if (native == void) return error.Unavailable;
        try native.clipboard.text(self.alloc, data);
        self.alloc.free(data);
    }
    pub fn clipboardText(_: *Window, gpa: std.mem.Allocator, max: usize, _: i64) !?[]u8 {
        if (native == void) return null;
        return native.clipboard.read(gpa, max);
    }
};
