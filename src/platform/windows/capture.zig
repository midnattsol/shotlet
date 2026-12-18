//! Capture the primary monitor in physical pixels. A top-down 32-bit
//! BI_RGB bitmap already has the byte order of the shared PNG codec.
pub const Window = @import("window.zig").Window;

const std = @import("std");
const png = @import("../../gfx/png.zig");
const win = @import("win32.zig");
const Handle = win.Handle;
const BitmapInfo = win.BitmapInfo;

extern "gdi32" fn CreateCompatibleDC(dc: Handle) callconv(.winapi) ?Handle;
extern "gdi32" fn DeleteDC(dc: Handle) callconv(.winapi) i32;
extern "gdi32" fn SelectObject(dc: Handle, obj: Handle) callconv(.winapi) ?Handle;
extern "gdi32" fn DeleteObject(obj: Handle) callconv(.winapi) i32;
extern "gdi32" fn BitBlt(dst: Handle, x: i32, y: i32, w: i32, h: i32, src: Handle, sx: i32, sy: i32, op: u32) callconv(.winapi) i32;
extern "gdi32" fn CreateDIBSection(Handle, *const BitmapInfo, u32, *?[*]u32, ?Handle, u32) callconv(.winapi) ?Handle;
extern "gdi32" fn GdiFlush() callconv(.winapi) i32;
pub const clipboard = @import("clipboard.zig");
pub const Lib = @import("libs.zig").Lib;
const Rect = @import("../../geom.zig").Rect;

/// Keep the compatible DC and top-down DIB for the whole recording.
pub const Frames = struct {
    screen: Handle,
    mem: Handle,
    bitmap: Handle,
    prev: Handle,
    area: Rect,
    width: u32,
    height: u32,
    pixels: []u32,
    pub fn init(_: std.mem.Allocator, region: ?Rect) !Frames {
        _ = win.SetProcessDPIAware();
        const w = win.GetSystemMetrics(0);
        const h = win.GetSystemMetrics(1);
        if (w <= 0 or h <= 0) return error.NoDisplay;
        const r = if (region) |area| area.clip(@intCast(w), @intCast(h)) orelse return error.OutsideDisplay else Rect.ofSize(@intCast(w), @intCast(h));
        return open(r);
    }
    fn open(r: Rect) !Frames {
        if (r.w <= 0 or r.h <= 0) return error.NoDisplay;
        if (r.w > png.max_side or r.h > png.max_side or r.w * r.h > png.max_pixels) return error.InvalidDisplaySize;
        const screen = win.GetDC(null) orelse return error.NoDisplay;
        errdefer _ = win.ReleaseDC(null, screen);
        const mem = CreateCompatibleDC(screen) orelse return error.NoDisplay;
        errdefer _ = DeleteDC(mem);
        var ptr: ?[*]u32 = null;
        const info: BitmapInfo = .{ .width = r.w, .height = -r.h };
        const bitmap = CreateDIBSection(screen, &info, 0, &ptr, null, 0) orelse return error.BitmapFailed;
        errdefer _ = DeleteObject(bitmap);
        const pixels = ptr orelse return error.BitmapFailed;
        const prev = SelectObject(mem, bitmap) orelse return error.BitmapFailed;
        return .{ .screen = screen, .mem = mem, .bitmap = bitmap, .prev = prev, .area = r, .width = @intCast(r.w), .height = @intCast(r.h), .pixels = pixels[0..@intCast(r.w * r.h)] };
    }
    pub fn deinit(self: *Frames) void {
        _ = SelectObject(self.mem, self.prev);
        _ = DeleteObject(self.bitmap);
        _ = DeleteDC(self.mem);
        _ = win.ReleaseDC(null, self.screen);
    }
    pub fn displaySize(_: *Frames) [2]i32 {
        return .{ win.GetSystemMetrics(0), win.GetSystemMetrics(1) };
    }
    pub fn scroll(self: *Frames) !void {
        try @import("desktop.zig").scroll(self.area);
    }
    pub fn next(self: *Frames) ![]const u32 {
        const r = self.area;
        if (BitBlt(self.mem, 0, 0, r.w, r.h, self.screen, r.x, r.y, 0x40cc0020) == 0 or GdiFlush() == 0) return error.CaptureFailed;
        for (self.pixels) |*px| px.* |= 0xff000000;
        return self.pixels;
    }
};
pub fn capture(gpa: std.mem.Allocator, io: std.Io, mode: @import("../api/capture.zig").Source) !png.Image {
    _ = win.SetProcessDPIAware();
    const desktop = @import("desktop.zig");
    var src = switch (mode) {
        .primary => try Frames.init(gpa, null),
        .screens => try Frames.open(desktop.screens()),
        .window => try Frames.open(try desktop.pick(io)),
    };
    defer src.deinit();
    return .{ .width = src.width, .height = src.height, .pixels = try gpa.dupe(u32, try src.next()) };
}
pub const saveDialog = @import("dialog.zig").save;
pub const tray = @import("tray.zig");
pub const tryLock = win.tryLock;
