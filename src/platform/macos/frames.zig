//! Repeated display reads go straight to a BGRA bitmap. The single-shot
//! command can still use the system screenshot tool independently.
const std = @import("std");
const png = @import("../../gfx/png.zig");
const Rect = @import("../../geom.zig").Rect;
const Box = @import("objc.zig").Rect;
const H = *anyopaque;
const Api = struct {
    CGDisplayBounds: *const fn (u32) callconv(.c) Box,
    CGGetActiveDisplayList: *const fn (u32, [*]u32, *u32) callconv(.c) i32,
    CGMainDisplayID: *const fn () callconv(.c) u32,
    CGDisplayCreateImage: *const fn (u32) callconv(.c) ?H,
    CGImageGetWidth: *const fn (H) callconv(.c) usize,
    CGImageGetHeight: *const fn (H) callconv(.c) usize,
    CGImageRelease: *const fn (H) callconv(.c) void,
    CGPreflightScreenCaptureAccess: *const fn () callconv(.c) bool,
    CGRequestScreenCaptureAccess: *const fn () callconv(.c) bool,
    CGColorSpaceCreateDeviceRGB: *const fn () callconv(.c) ?H,
    CGColorSpaceRelease: *const fn (H) callconv(.c) void,
    CGBitmapContextCreate: *const fn ([*]u32, usize, usize, usize, usize, H, u32) callconv(.c) ?H,
    CGContextDrawImage: *const fn (H, Box, H) callconv(.c) void,
    CGContextRelease: *const fn (H) callconv(.c) void,
    fn load(lib: *std.DynLib) !Api {
        var api: Api = undefined;
        inline for (comptime std.meta.fieldNames(Api)) |name| @field(api, name) = lib.lookup(@FieldType(Api, name), name) orelse return error.NoDisplayAPI;
        if (!api.CGPreflightScreenCaptureAccess() and !api.CGRequestScreenCaptureAccess()) return error.CheckScreenRecordingPermission;
        return api;
    }
};
pub const Frames = struct {
    gpa: std.mem.Allocator,
    lib: std.DynLib,
    api: Api,
    display: u32,
    ctx: H,
    width: u32,
    height: u32,
    pixels: []u32,
    area: Rect,
    sw: usize,
    sh: usize,
    pub fn init(gpa: std.mem.Allocator, region: ?Rect) !Frames {
        var lib = try std.DynLib.open("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics");
        errdefer lib.close();
        const api = try Api.load(&lib);
        const display = api.CGMainDisplayID();
        const frame = api.CGDisplayCreateImage(display) orelse return error.CaptureFailed;
        defer api.CGImageRelease(frame);
        const w = api.CGImageGetWidth(frame);
        const h = api.CGImageGetHeight(frame);
        if (w == 0 or h == 0 or w > png.max_side or h > png.max_side) return error.InvalidDisplaySize;
        const r = if (region) |area| area.clip(@intCast(w), @intCast(h)) orelse return error.OutsideDisplay else Rect.ofSize(@intCast(w), @intCast(h));
        if (r.w * r.h > png.max_pixels) return error.InvalidDisplaySize;
        const pixels = try gpa.alloc(u32, @intCast(r.w * r.h));
        errdefer gpa.free(pixels);
        const space = api.CGColorSpaceCreateDeviceRGB() orelse return error.NoColorSpace;
        defer api.CGColorSpaceRelease(space);
        const ctx = api.CGBitmapContextCreate(pixels.ptr, @intCast(r.w), @intCast(r.h), 8, @intCast(r.w * 4), space, 0x2002) orelse return error.BitmapFailed;
        return .{ .gpa = gpa, .lib = lib, .api = api, .display = display, .ctx = ctx, .width = @intCast(r.w), .height = @intCast(r.h), .pixels = pixels, .area = r, .sw = w, .sh = h };
    }
    pub fn deinit(self: *Frames) void {
        self.api.CGContextRelease(self.ctx);
        self.gpa.free(self.pixels);
        self.lib.close();
    }
    pub fn displaySize(self: *Frames) [2]i32 {
        return .{ @intCast(self.sw), @intCast(self.sh) };
    }
    pub fn scroll(self: *Frames) !void {
        const Point = @import("objc.zig").Point;
        const allowed = self.lib.lookup(*const fn () callconv(.c) bool, "CGPreflightPostEventAccess") orelse return error.NoEventAPI;
        if (!allowed()) return error.CheckAccessibilityPermission;
        const make = self.lib.lookup(*const fn (?H, u32, u32, i32, ...) callconv(.c) ?H, "CGEventCreateScrollWheelEvent") orelse return error.NoEventAPI;
        const position = self.lib.lookup(*const fn (H) callconv(.c) Point, "CGEventGetLocation") orelse return error.NoEventAPI;
        const post = self.lib.lookup(*const fn (u32, H) callconv(.c) void, "CGEventPost") orelse return error.NoEventAPI;
        const release = self.lib.lookup(*const fn (H) callconv(.c) void, "CFRelease") orelse return error.NoEventAPI;
        const event = make(null, 0, 1, -60) orelse return error.ScrollFailed;
        defer release(event);
        const current = self.lib.lookup(*const fn (?H) callconv(.c) ?H, "CGEventCreate") orelse return error.NoEventAPI;
        const pointer = current(null) orelse return error.NoPointer;
        defer release(pointer);
        const flags = self.lib.lookup(*const fn (H) callconv(.c) u64, "CGEventGetFlags") orelse return error.NoEventAPI;
        if (flags(pointer) & 0x1e0000 != 0) return error.ReleaseModifiers;
        const point = position(pointer);
        const bounds = self.api.CGDisplayBounds(self.display);
        const x = (point.x - bounds.origin.x) * @as(f64, @floatFromInt(self.sw)) / bounds.size.w;
        const y = (point.y - bounds.origin.y) * @as(f64, @floatFromInt(self.sh)) / bounds.size.h;
        const r = self.area;
        if (x < @as(f64, @floatFromInt(r.x)) or y < @as(f64, @floatFromInt(r.y)) or x >= @as(f64, @floatFromInt(r.right())) or y >= @as(f64, @floatFromInt(r.bottom()))) return error.PointerOutsideRegion;
        post(0, event);
    }
    pub fn next(self: *Frames) ![]const u32 {
        const api = self.api;
        const frame = api.CGDisplayCreateImage(self.display) orelse return error.CaptureFailed;
        defer api.CGImageRelease(frame);
        if (api.CGImageGetWidth(frame) != self.sw or api.CGImageGetHeight(frame) != self.sh) return error.FrameSizeChanged;
        const r = self.area;
        api.CGContextDrawImage(self.ctx, .{ .origin = .{ .x = @floatFromInt(-r.x), .y = @floatFromInt(r.y + r.h - @as(i32, @intCast(self.sh))) }, .size = .{ .w = @floatFromInt(self.sw), .h = @floatFromInt(self.sh) } }, frame);
        return self.pixels;
    }
};

/// Compose the desktop at the main display's scale. Origins are in
/// desktop points, so a Retina screen can sit next to a 1x screen.
pub fn screens(gpa: std.mem.Allocator) !png.Image {
    var lib = try std.DynLib.open("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics");
    defer lib.close();
    const api = try Api.load(&lib);
    var ids: [32]u32 = undefined;
    var n: u32 = 0;
    if (api.CGGetActiveDisplayList(ids.len, &ids, &n) != 0 or n == 0) return error.NoDisplay;
    var x0: f64 = 0;
    var y0: f64 = 0;
    var x1: f64 = 0;
    var y1: f64 = 0;
    for (ids[0..n]) |id| {
        const b = api.CGDisplayBounds(id);
        x0 = @min(x0, b.origin.x);
        y0 = @min(y0, b.origin.y);
        x1 = @max(x1, b.origin.x + b.size.w);
        y1 = @max(y1, b.origin.y + b.size.h);
    }
    const main = api.CGMainDisplayID();
    const first = api.CGDisplayCreateImage(main) orelse return error.CaptureFailed;
    defer api.CGImageRelease(first);
    const scale = @as(f64, @floatFromInt(api.CGImageGetWidth(first))) / api.CGDisplayBounds(main).size.w;
    const width = @ceil((x1 - x0) * scale);
    const height = @ceil((y1 - y0) * scale);
    if (!(width > 0 and height > 0 and width <= png.max_side and height <= png.max_side and width * height <= png.max_pixels)) return error.InvalidDisplaySize;
    const w: u32 = @intFromFloat(width);
    const h: u32 = @intFromFloat(height);
    const pixels = try gpa.alloc(u32, w * h);
    errdefer gpa.free(pixels);
    @memset(pixels, 0xff000000);
    const space = api.CGColorSpaceCreateDeviceRGB() orelse return error.NoColorSpace;
    defer api.CGColorSpaceRelease(space);
    const ctx = api.CGBitmapContextCreate(pixels.ptr, w, h, 8, w * 4, space, 0x2002) orelse return error.BitmapFailed;
    defer api.CGContextRelease(ctx);
    for (ids[0..n]) |id| {
        const b = api.CGDisplayBounds(id);
        const frame = if (id == main) first else api.CGDisplayCreateImage(id) orelse return error.CaptureFailed;
        defer if (id != main) api.CGImageRelease(frame);
        api.CGContextDrawImage(ctx, .{ .origin = .{ .x = (b.origin.x - x0) * scale, .y = (y1 - b.origin.y - b.size.h) * scale }, .size = .{ .w = b.size.w * scale, .h = b.size.h * scale } }, frame);
    }
    return .{ .width = w, .height = h, .pixels = pixels };
}
