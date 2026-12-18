//! An accessory application with an NSStatusItem. Carbon hotkeys deliver
//! only registered combinations and require no keyboard monitor.
const std = @import("std");
const objc = @import("objc.zig");
const menu = @import("../host/menu.zig");
const Id = objc.Id;
const get = objc.get;
const one = objc.one;
const setup = @import("shortcuts.zig");
const string = setup.string;
const Bind = *const fn (u32, u32, HotId, Id, u32, *Id) callconv(.c) i32;
var bind: Bind = undefined;
var unbind: *const fn (Id) callconv(.c) i32 = undefined;
var event_target: Id = null;
var refs: [2]Id = .{ null, null };
fn apply(enabled: bool) void {
    for (&refs) |*ref| {
        if (ref.* != null) _ = unbind(ref.*);
        ref.* = null;
    }
    if (!enabled) return;
    // kVK_F13 and kVK_ANSI_4. Both dispatch the same Select area command.
    const f13 = bind(105, 0, .{ .index = 0 }, event_target, 0, &refs[0]) == 0;
    const area = bind(21, 0x300, .{ .index = 0 }, event_target, 0, &refs[1]) == 0;
    if (!f13 or !area) setup.conflict(f13, area);
}
fn choose(_: Id, _: Id, item: Id) callconv(.c) void {
    const i = get(usize, item, "tag");
    if (i == menu.items.len) {
        setup.configure(false);
        apply(setup.enabled());
        return;
    }
    if (!menu.activate(i)) one(void, get(Id, objc.class("NSApplication"), "sharedApplication"), "terminate:", @as(Id, null));
}
fn target() !Id {
    const allocate: *const fn (Id, [*:0]const u8, usize) callconv(.c) Id = @ptrCast(@alignCast(try objc.symbol("objc_allocateClassPair")));
    const add: *const fn (Id, Id, *const @TypeOf(choose), [*:0]const u8) callconv(.c) bool = @ptrCast(@alignCast(try objc.symbol("class_addMethod")));
    const register: *const fn (Id) callconv(.c) void = @ptrCast(@alignCast(try objc.symbol("objc_registerClassPair")));
    const cls = allocate(objc.class("NSObject"), "ShotletMenu", 0) orelse return error.NoMenuTarget;
    if (!add(cls, objc.sel("selectAction:"), choose, "v@:@")) return error.NoMenuAction;
    register(cls);
    return get(Id, cls, "new");
}
const HotId = extern struct { sig: u32 = 0x53686f74, index: u32 };
const EventType = extern struct { class: u32 = 0x6b657962, kind: u32 = 5 };
var param: *const fn (Id, u32, u32, Id, u32, Id, *HotId) callconv(.c) i32 = undefined;
fn shortcut(_: Id, event: Id, _: Id) callconv(.c) i32 {
    var id: HotId = undefined;
    if (param(event, 0x2d2d2d2d, 0x686b6964, null, @sizeOf(HotId), null, &id) != 0 or id.sig != 0x53686f74 or id.index >= menu.shortcuts.len) return -9874;
    _ = menu.activate(id.index);
    return 0;
}
fn hotkeys(lib: *std.DynLib) !void {
    const app = lib.lookup(*const fn () callconv(.c) Id, "GetApplicationEventTarget") orelse return error.NoHotkeys;
    const install = lib.lookup(*const fn (Id, *const @TypeOf(shortcut), u32, *const EventType, Id, *Id) callconv(.c) i32, "InstallEventHandler") orelse return error.NoHotkeys;
    event_target = app();
    unbind = lib.lookup(@TypeOf(unbind), "UnregisterEventHotKey") orelse return error.NoHotkeys;
    bind = lib.lookup(Bind, "RegisterEventHotKey") orelse return error.NoHotkeys;
    param = lib.lookup(@TypeOf(param), "GetEventParameter") orelse return error.NoHotkeys;
    var handler: Id = null;
    if (install(app(), shortcut, 1, &.{}, null, &handler) != 0) return error.NoHotkeys;
    for ([_]u32{ 0, 13, 3 }, 0..) |code, i| {
        var ref: Id = null;
        if (bind(code, 0x300, .{ .index = @intCast(i) }, app(), 0, &ref) != 0) std.log.warn("Command+Shift+{c} unavailable", .{menu.shortcuts[i]});
    }
}
pub fn run(keys: bool, print_screen: ?bool) !void {
    try objc.load();
    const pool = objc.pool();
    defer get(void, pool, "drain");
    const app = get(Id, objc.class("NSApplication"), "sharedApplication") orelse return error.NoApp;
    _ = one(bool, app, "setActivationPolicy:", @as(isize, 1));
    const bar = get(Id, objc.class("NSStatusBar"), "systemStatusBar");
    const item = one(Id, bar, "statusItemWithLength:", @as(f64, -1)) orelse return error.NoTray;
    one(void, get(Id, item, "button"), "setTitle:", string("Shotlet"));
    const delegate = try target();
    const list = get(Id, objc.class("NSMenu"), "new");
    const make = objc.method(fn (Id, Id, Id, Id, Id) callconv(.c) Id);
    for (menu.items, 0..) |entry, i| {
        const row = make(list, objc.sel("addItemWithTitle:action:keyEquivalent:"), string(entry.title), objc.sel("selectAction:"), string(""));
        one(void, row, "setTarget:", delegate);
        one(void, row, "setTag:", i);
    }
    one(void, item, "setMenu:", list);
    if (keys) {
        var lib = try std.DynLib.open("/System/Library/Frameworks/Carbon.framework/Carbon");
        try hotkeys(&lib);
        if (print_screen == null) {
            const row = make(list, objc.sel("addItemWithTitle:action:keyEquivalent:"), string("Screenshot shortcuts..."), objc.sel("selectAction:"), string(""));
            one(void, row, "setTarget:", delegate);
            one(void, row, "setTag:", @as(usize, menu.items.len));
            setup.configure(true);
        }
        apply(print_screen orelse setup.enabled());
    }
    get(void, app, "run");
}
