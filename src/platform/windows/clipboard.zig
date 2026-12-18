const std = @import("std");
const win = @import("win32.zig");
const H = win.Handle;
extern "user32" fn GetActiveWindow() callconv(.winapi) ?H;
extern "user32" fn OpenClipboard(H) callconv(.winapi) i32;
extern "user32" fn CloseClipboard() callconv(.winapi) i32;
extern "user32" fn EmptyClipboard() callconv(.winapi) i32;
extern "user32" fn SetClipboardData(u32, H) callconv(.winapi) ?H;
extern "kernel32" fn GlobalAlloc(u32, usize) callconv(.winapi) ?H;
extern "kernel32" fn GlobalLock(H) callconv(.winapi) ?[*]u8;
extern "kernel32" fn GlobalUnlock(H) callconv(.winapi) i32;
extern "kernel32" fn GlobalFree(H) callconv(.winapi) ?H;

fn publish(format: u32, header: []const u8, data: []const u8) !void {
    const block = GlobalAlloc(2, header.len + data.len) orelse return error.OutOfMemory;
    errdefer _ = GlobalFree(block);
    const bytes = GlobalLock(block) orelse return error.ClipboardLock;
    @memcpy(bytes[0..header.len], header);
    @memcpy(bytes[header.len..][0..data.len], data);
    _ = GlobalUnlock(block);
    if (OpenClipboard(GetActiveWindow() orelse return error.NoOwner) == 0) return error.ClipboardInUse;
    defer _ = CloseClipboard();
    if (EmptyClipboard() == 0 or SetClipboardData(format, block) == null) return error.ClipboardWrite;
}
pub fn image(_: std.mem.Allocator, pixels: []const u32, w: u32, h: u32) !void {
    const info: win.BitmapInfo = .{ .width = @intCast(w), .height = -@as(i32, @intCast(h)) };
    try publish(8, std.mem.asBytes(&info)[0..40], std.mem.sliceAsBytes(pixels));
}
pub fn text(gpa: std.mem.Allocator, data: []const u8) !void {
    const wide = try std.unicode.utf8ToUtf16LeAllocZ(gpa, data);
    defer gpa.free(wide);
    try publish(13, "", std.mem.sliceAsBytes(wide[0 .. wide.len + 1]));
}
extern "user32" fn GetClipboardData(u32) callconv(.winapi) ?H;
extern "kernel32" fn GlobalSize(H) callconv(.winapi) usize;
pub fn read(gpa: std.mem.Allocator, max: usize) !?[]u8 {
    if (OpenClipboard(GetActiveWindow() orelse return null) == 0) return null;
    defer _ = CloseClipboard();
    const block = GetClipboardData(13) orelse return null;
    const ptr: [*]const u16 = @ptrCast(@alignCast(GlobalLock(block) orelse return null));
    defer _ = GlobalUnlock(block);
    const wide = std.mem.sliceTo(ptr[0..@min(max + 1, GlobalSize(block) / 2)], 0);
    if (wide.len > max) return null;
    const data = try std.unicode.utf16LeToUtf8Alloc(gpa, wide);
    if (data.len <= max) return data;
    gpa.free(data);
    return null;
}
