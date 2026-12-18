//! Screen coordinates here are signed physical pixels, including displays
//! to the left of the primary one.
const std = @import("std");
const win = @import("win32.zig");
const H = win.Handle;
const Rect = @import("../../geom.zig").Rect;
const Point = extern struct { x: i32, y: i32 };
const Bounds = extern struct { left: i32, top: i32, right: i32, bottom: i32 };
extern "user32" fn GetCursorPos(*Point) callconv(.winapi) i32;
const tray = @import("tray.zig");
const wide = std.unicode.utf8ToUtf16LeStringLiteral;
extern "user32" fn EnumWindows(*const fn (H, *Choices) callconv(.winapi) i32, *Choices) callconv(.winapi) i32;
extern "user32" fn GetWindowTextW(H, [*]u16, i32) callconv(.winapi) i32;
extern "user32" fn IsWindowVisible(H) callconv(.winapi) i32;
extern "user32" fn IsIconic(H) callconv(.winapi) i32;
const Choices = struct {
    menu: H,
    windows: [128]H = undefined,
    count: usize = 0,
    fn append(hwnd: H, self: *Choices) callconv(.winapi) i32 {
        if (IsWindowVisible(hwnd) == 0 or IsIconic(hwnd) != 0) return 1;
        var title: [256]u16 = undefined;
        const n = GetWindowTextW(hwnd, &title, title.len);
        if (n <= 0) return 1;
        for (title[0..@intCast(n)]) |*ch| if (ch.* == '&' or ch.* == '\t') {
            ch.* = ' ';
        };
        if (tray.AppendMenuW(self.menu, 0, self.count + 1, @ptrCast(&title)) == 0) return 1;
        self.windows[self.count] = hwnd;
        self.count += 1;
        return @intFromBool(self.count < self.windows.len);
    }
};
extern "user32" fn GetWindowRect(H, *Bounds) callconv(.winapi) i32;
extern "user32" fn GetAsyncKeyState(i32) callconv(.winapi) i16;
extern "user32" fn mouse_event(u32, u32, u32, u32, usize) callconv(.winapi) void;

pub fn screens() Rect {
    return .{ .x = win.GetSystemMetrics(76), .y = win.GetSystemMetrics(77), .w = win.GetSystemMetrics(78), .h = win.GetSystemMetrics(79) };
}
fn cursor() !Point {
    var pt: Point = undefined;
    if (GetCursorPos(&pt) == 0) return error.NoPointer;
    return pt;
}
pub fn pick(io: std.Io) !Rect {
    const ws = @import("window.zig");
    const instance = ws.GetModuleHandleW(null) orelse return error.NoModule;
    const owner = ws.CreateWindowExW(0, wide("STATIC"), wide("Shotlet"), 0, 0, 0, 0, 0, null, null, instance, null) orelse return error.NoWindow;
    defer _ = ws.DestroyWindow(owner);
    var choices = Choices{ .menu = tray.CreatePopupMenu() orelse return error.NoMenu };
    defer _ = tray.DestroyMenu(choices.menu);
    _ = EnumWindows(Choices.append, &choices);
    if (choices.count == 0) return error.NoWindow;
    _ = tray.SetForegroundWindow(owner);
    const pt = try cursor();
    const id = tray.TrackPopupMenu(choices.menu, 0x102, pt.x, pt.y, 0, owner, null);
    if (id <= 0 or id > choices.count) return error.Cancelled;
    const hwnd = choices.windows[@intCast(id - 1)];
    _ = tray.SetForegroundWindow(hwnd);
    try io.sleep(.fromMilliseconds(180), .awake);
    var b: Bounds = undefined;
    if (GetWindowRect(hwnd, &b) == 0) return error.NoWindow;
    return Rect.intersect(screens(), .fromEdges(b.left, b.top, b.right, b.bottom)) orelse error.NoWindow;
}
pub fn scroll(r: Rect) !void {
    const pt = try cursor();
    if (pt.x < r.x or pt.y < r.y or pt.x >= r.right() or pt.y >= r.bottom()) return error.PointerOutsideRegion;
    if (GetAsyncKeyState(17) < 0 or GetAsyncKeyState(16) < 0 or GetAsyncKeyState(18) < 0) return error.ReleaseModifiers;
    mouse_event(0x800, 0, 0, @bitCast(@as(i32, -120)), 0);
}
