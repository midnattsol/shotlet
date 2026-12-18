const std = @import("std");
const menu = @import("../host/menu.zig");
const win = @import("window.zig");
const H = @import("win32.zig").Handle;
const wide = std.unicode.utf8ToUtf16LeStringLiteral;
const Point = extern struct { x: i32, y: i32 };
const Icon = extern struct {
    size: u32 = @offsetOf(Icon, "balloon"),
    hwnd: H,
    id: u32 = 1,
    flags: u32 = 7,
    msg: u32 = 0x8001,
    icon: ?H,
    tip: [128]u16 = @splat(0),
    state: u32 = 0,
    mask: u32 = 0,
    info: [256]u16 = @splat(0),
    version: u32 = 0,
    title: [64]u16 = @splat(0),
    info_flags: u32 = 0,
    guid: [16]u8 = @splat(0),
    balloon: ?H = null,
};
extern "shell32" fn Shell_NotifyIconW(u32, *const Icon) callconv(.winapi) i32;
pub extern "user32" fn CreatePopupMenu() callconv(.winapi) ?H;
pub extern "user32" fn AppendMenuW(H, u32, usize, [*:0]const u16) callconv(.winapi) i32;
pub extern "user32" fn DestroyMenu(H) callconv(.winapi) i32;
pub extern "user32" fn TrackPopupMenu(H, u32, i32, i32, i32, H, ?H) callconv(.winapi) i32;
extern "user32" fn GetCursorPos(*Point) callconv(.winapi) i32;
pub extern "user32" fn SetForegroundWindow(H) callconv(.winapi) i32;
extern "user32" fn PostQuitMessage(i32) callconv(.winapi) void;
extern "user32" fn RegisterHotKey(H, i32, u32, u32) callconv(.winapi) i32;
extern "user32" fn UnregisterHotKey(H, i32) callconv(.winapi) i32;
extern "user32" fn FindWindowW([*:0]const u16, ?[*:0]const u16) callconv(.winapi) ?H;
extern "user32" fn MessageBoxW(?H, [*:0]const u16, [*:0]const u16, u32) callconv(.winapi) i32;
const print_id = 100;
fn registerPrint(hwnd: H) bool {
    while (RegisterHotKey(hwnd, print_id, 0x4000, 0x2c) == 0) {
        const msg = wide("Print Screen is busy. Turn off the Print Screen shortcut in Windows Settings > Accessibility > Keyboard, or release it in the other app. You may need to sign out and back in. Retry or use Ctrl+Shift+A.");
        if (MessageBoxW(null, msg, wide("Shotlet"), 0x35) != 4) return false;
    }
    return true;
}
fn popup(hwnd: H) void {
    const m = CreatePopupMenu() orelse return;
    defer _ = DestroyMenu(m);
    inline for (menu.items, 1..) |item, id| _ = AppendMenuW(m, 0, id, wide(item.title));
    var point: Point = undefined;
    if (GetCursorPos(&point) == 0) return;
    _ = SetForegroundWindow(hwnd);
    const choice = TrackPopupMenu(m, 0x102, point.x, point.y, 0, hwnd, null);
    if (choice > 0 and !menu.activate(@intCast(choice - 1))) PostQuitMessage(0);
}
fn callback(hwnd: H, msg: u32, wp: usize, lp: isize) callconv(.winapi) isize {
    switch (msg) {
        0x8001 => if (lp == 0x205 or lp == 0x202) popup(hwnd),
        0x312 => {
            if (wp == print_id) _ = menu.activate(0);
            if (wp > 0 and wp <= menu.shortcuts.len) _ = menu.activate(wp - 1);
        },
        0x10 => PostQuitMessage(0),
        else => return win.DefWindowProcW(hwnd, msg, wp, lp),
    }
    return 0;
}
pub fn run(keys: bool, print_screen: ?bool) !void {
    if (FindWindowW(wide("ShotletTray"), wide("Shotlet tray")) != null) return;
    const instance = win.GetModuleHandleW(null) orelse return error.NoModule;
    const class = win.Class{ .instance = instance, .cursor = null, .proc = callback, .name = wide("ShotletTray") };
    if (win.RegisterClassW(&class) == 0) return error.RegisterWindow;
    defer _ = win.UnregisterClassW(class.name, instance);
    const hwnd = win.CreateWindowExW(0, class.name, wide("Shotlet tray"), 0, 0, 0, 0, 0, null, null, instance, null) orelse return error.NoWindow;
    defer _ = win.DestroyWindow(hwnd);
    var icon = Icon{ .hwnd = hwnd, .icon = win.LoadIconW(instance, 1) };
    @memcpy(icon.tip[0..7], wide("Shotlet"));
    if (Shell_NotifyIconW(0, &icon) == 0) return error.NoTray;
    defer _ = Shell_NotifyIconW(2, &icon);
    if (keys) for (menu.shortcuts, 1..) |key, i| {
        if (RegisterHotKey(hwnd, @intCast(i), 0x4006, key) == 0) std.log.warn("Ctrl+Shift+{c} already in use", .{key});
    };
    defer if (keys) {
        for (1..menu.shortcuts.len + 1) |i| _ = UnregisterHotKey(hwnd, @intCast(i));
    };
    const owns_print = keys and (print_screen orelse false) and registerPrint(hwnd);
    defer if (owns_print) {
        _ = UnregisterHotKey(hwnd, print_id);
    };
    var msg: win.Msg = undefined;
    while (true) {
        const rc = win.GetMessageW(&msg, null, 0, 0);
        if (rc < 0) return error.GetMessage;
        if (rc == 0) return;
        _ = win.DispatchMessageW(&msg);
    }
}
