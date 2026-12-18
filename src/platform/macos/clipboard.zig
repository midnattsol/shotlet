const std = @import("std");
const objc = @import("objc.zig");
const Id = objc.Id;
fn publish(kind: [*:0]const u8, data: []const u8) !void {
    const t = try objc.constant(kind);
    const make = objc.method(fn (Id, Id, [*]const u8, usize) callconv(.c) Id);
    const blob = make(objc.class("NSData"), objc.sel("dataWithBytes:length:"), data.ptr, data.len) orelse return error.OutOfMemory;
    const pb = objc.get(Id, objc.class("NSPasteboard"), "generalPasteboard") orelse return error.NoPasteboard;
    _ = objc.get(isize, pb, "clearContents");
    const put = objc.method(fn (Id, Id, Id, Id) callconv(.c) bool);
    if (!put(pb, objc.sel("setData:forType:"), blob, t)) return error.ClipboardWrite;
}
pub fn image(gpa: std.mem.Allocator, pixels: []const u32, w: u32, h: u32) !void {
    const bytes = try @import("../../gfx/png.zig").encodeWith(gpa, pixels, w, h, .{ .alpha = .auto });
    defer gpa.free(bytes);
    try publish("NSPasteboardTypePNG", bytes);
}
pub fn text(_: std.mem.Allocator, data: []const u8) !void {
    try publish("NSPasteboardTypeString", data);
}
pub fn read(gpa: std.mem.Allocator, max: usize) !?[]u8 {
    const pb = objc.get(Id, objc.class("NSPasteboard"), "generalPasteboard") orelse return null;
    const s = objc.one(Id, pb, "stringForType:", try objc.constant("NSPasteboardTypeString")) orelse return null;
    const bytes = std.mem.span(objc.get(?[*:0]const u8, s, "UTF8String") orelse return null);
    if (bytes.len > max) return null;
    return try gpa.dupe(u8, bytes);
}
