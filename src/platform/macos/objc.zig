//! Minimal typed Objective-C dispatch for AppKit. Dynamic lookup keeps
//! cross-builds independent of SDK search paths and third-party bindings.
const std = @import("std");

pub const Id = ?*anyopaque;
pub const Size = extern struct { w: f64, h: f64 };
pub const Point = extern struct { x: f64, y: f64 };
pub const Rect = extern struct { origin: Point, size: Size };

pub var class: *const fn ([*:0]const u8) callconv(.c) Id = undefined;
pub var sel: *const fn ([*:0]const u8) callconv(.c) Id = undefined;
var send: *anyopaque = undefined;
var appkit: *anyopaque = undefined;

pub fn load() !void {
    // AppKit and its registered classes must stay loaded until process exit.
    appkit = std.c.dlopen("/System/Library/Frameworks/AppKit.framework/AppKit", .{ .NOW = true }) orelse return error.NoAppKit;
    class = @ptrCast(@alignCast(try symbol("objc_getClass")));
    sel = @ptrCast(@alignCast(try symbol("sel_registerName")));
    send = try symbol("objc_msgSend");
}

pub fn symbol(name: [*:0]const u8) !*anyopaque {
    return std.c.dlsym(appkit, name) orelse error.MissingAppKitSymbol;
}

pub fn constant(name: [*:0]const u8) !Id {
    const ptr: *const Id = @ptrCast(@alignCast(try symbol(name)));
    return ptr.*;
}

pub fn method(comptime F: type) *const F {
    return @ptrCast(@alignCast(send));
}

pub fn get(comptime R: type, obj: Id, name: [*:0]const u8) R {
    return method(fn (Id, Id) callconv(.c) R)(obj, sel(name));
}

pub fn one(comptime R: type, obj: Id, name: [*:0]const u8, arg: anytype) R {
    return method(fn (Id, Id, @TypeOf(arg)) callconv(.c) R)(obj, sel(name), arg);
}

pub fn alloc(name: [*:0]const u8) Id {
    return get(Id, class(name), "alloc");
}

pub fn pool() Id {
    return get(Id, alloc("NSAutoreleasePool"), "init");
}

/// Intel returns large structs via a hidden output pointer. Apple
/// Silicon uses the regular dispatch entry point for every result.
pub fn visibleFrame(screen: Id) !Rect {
    if (@import("builtin").cpu.arch == .x86_64) {
        const stret: *const fn (*Rect, Id, Id) callconv(.c) void = @ptrCast(@alignCast(try symbol("objc_msgSend_stret")));
        var result: Rect = undefined;
        stret(&result, screen, sel("visibleFrame"));
        return result;
    }
    return get(Rect, screen, "visibleFrame");
}
