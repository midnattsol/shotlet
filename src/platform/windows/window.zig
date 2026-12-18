//! A single fixed-size Win32 client. GDI presents a top-down DIB in
//! WM_PAINT, so multiple mouse moves can share one redraw.
const std = @import("std");
const win = @import("win32.zig");
const H = win.Handle;
const Code = @import("../api/keys.zig").Code;
const ui = @import("../../ui/capture_editor.zig");
const Point = @import("../../geom.zig").Point;
const wide = std.unicode.utf8ToUtf16LeStringLiteral;

const Rect = extern struct { left: i32, top: i32, right: i32, bottom: i32 };
const Paint = extern struct { dc: ?H, erase: i32, area: Rect, restore: i32, update: i32, reserved: [32]u8 };
pub const Msg = extern struct { hwnd: ?H, msg: u32, wp: usize, lp: isize, time: u32, x: i32, y: i32, private: u32 };
pub const Class = extern struct {
    style: u32 = 0,
    proc: *const @TypeOf(callback) = callback,
    extra_class: i32 = 0,
    extra_window: i32 = 0,
    instance: H,
    icon: ?H = null,
    cursor: ?H,
    background: ?H = null,
    menu: ?H = null,
    name: [*:0]const u16 = wide("ShotletCapture"),
};

pub extern "kernel32" fn GetModuleHandleW(?[*:0]const u16) callconv(.winapi) ?H;
extern "user32" fn SetTimer(H, usize, u32, ?*anyopaque) callconv(.winapi) usize;
extern "user32" fn SetCursor(?H) callconv(.winapi) ?H;
extern "user32" fn GetKeyboardState(*[256]u8) callconv(.winapi) i32;
extern "user32" fn ToUnicode(u32, u32, *const [256]u8, [*]u16, i32, u32) callconv(.winapi) i32;
extern "user32" fn GetKeyState(i32) callconv(.winapi) i16;
pub extern "user32" fn LoadIconW(?H, usize) callconv(.winapi) ?H;
extern "user32" fn LoadCursorW(?H, usize) callconv(.winapi) ?H;
pub extern "user32" fn RegisterClassW(*const Class) callconv(.winapi) u16;
pub extern "user32" fn UnregisterClassW([*:0]const u16, H) callconv(.winapi) i32;
extern "user32" fn AdjustWindowRect(*Rect, u32, i32) callconv(.winapi) i32;
pub extern "user32" fn CreateWindowExW(u32, [*:0]const u16, [*:0]const u16, u32, i32, i32, i32, i32, ?H, ?H, H, ?H) callconv(.winapi) ?H;
pub extern "user32" fn DestroyWindow(H) callconv(.winapi) i32;
pub extern "user32" fn DefWindowProcW(H, u32, usize, isize) callconv(.winapi) isize;
pub extern "user32" fn GetMessageW(*Msg, ?H, u32, u32) callconv(.winapi) i32;
pub extern "user32" fn DispatchMessageW(*const Msg) callconv(.winapi) isize;
extern "user32" fn BeginPaint(H, *Paint) callconv(.winapi) ?H;
extern "user32" fn EndPaint(H, *const Paint) callconv(.winapi) i32;
extern "user32" fn InvalidateRect(H, ?*const Rect, i32) callconv(.winapi) i32;
extern "user32" fn SetCapture(H) callconv(.winapi) ?H;
extern "user32" fn ReleaseCapture() callconv(.winapi) i32;
extern "gdi32" fn SetDIBitsToDevice(H, i32, i32, u32, u32, i32, i32, u32, u32, [*]const u32, *const win.BitmapInfo, u32) callconv(.winapi) i32;

threadlocal var active: ?*anyopaque = null;
threadlocal var dispatch: *const fn (*anyopaque, H, u32, usize, isize) isize = undefined;

pub const Window = struct {
    scale120: u32,
    max_w: u32,
    max_h: u32,
    sw: i32,
    sh: i32,

    pub fn init() !Window {
        _ = win.SetProcessDPIAware();
        const sw = win.GetSystemMetrics(0);
        const sh = win.GetSystemMetrics(1);
        return .{ .scale120 = win.desktopScale(), .sw = sw, .sh = sh, .max_w = @intCast(@max(0, sw - 64)), .max_h = @intCast(@max(0, sh - 140)) };
    }

    pub fn deinit(_: *Window) void {}

    pub fn show(self: *Window, ed: anytype) !void {
        const Client = @TypeOf(ed);
        dispatch = struct {
            fn route(ptr: *anyopaque, hwnd: H, msg: u32, wp: usize, lp: isize) isize {
                const client: Client = @ptrCast(@alignCast(ptr));
                return handle(client, hwnd, msg, wp, lp);
            }
        }.route;
        active = ed;
        defer active = null;
        const instance = GetModuleHandleW(null) orelse return error.NoModule;
        const class: Class = .{ .instance = instance, .icon = LoadIconW(instance, 1), .cursor = LoadCursorW(null, 32512) };
        if (RegisterClassW(&class) == 0) return error.RegisterWindow;
        defer _ = UnregisterClassW(class.name, instance);
        const overlay = @hasField(@TypeOf(ed.*), "overlay");
        const style = if (overlay) 0x90000000 else 0x10ca0000; // visible, caption, system menu, minimize
        var bounds: Rect = .{ .left = 0, .top = 0, .right = @intCast(ed.w), .bottom = @intCast(ed.h) };
        if (AdjustWindowRect(&bounds, style, 0) == 0) return error.WindowSize;
        const w = bounds.right - bounds.left;
        const h = bounds.bottom - bounds.top;
        const x = if (overlay) ed.overlay.x else @divTrunc(self.sw - w, 2);
        const y = if (overlay) ed.overlay.y else @divTrunc(self.sh - h, 2);
        // Keep the document under the pointer active during scrolling.
        const flags: u32 = if (overlay) 0x08000088 else if (ed.pinned) 8 else 0;
        const hwnd = CreateWindowExW(flags, class.name, if (overlay) wide("Shotlet Scroll") else wide("Shotlet"), style, x, y, w, h, null, null, instance, null) orelse return error.CreateWindow;
        defer _ = DestroyWindow(hwnd);
        if (!ed.pinned and SetTimer(hwnd, 1, ed.tick(), null) == 0) return error.NoTimer;
        while (ed.result == .editing) {
            var msg: Msg = undefined;
            const rc = GetMessageW(&msg, null, 0, 0);
            if (rc < 0) return error.GetMessage;
            if (rc == 0) return;
            _ = DispatchMessageW(&msg);
        }
    }
};

fn pointer(lp: isize) Point {
    return .{ .x = @as(i16, @truncate(lp)), .y = @as(i16, @truncate(lp >> 16)) };
}

fn callback(hwnd: H, msg: u32, wp: usize, lp: isize) callconv(.winapi) isize {
    const ed = active orelse return DefWindowProcW(hwnd, msg, wp, lp);
    return dispatch(ed, hwnd, msg, wp, lp);
}
fn handle(ed: anytype, hwnd: H, msg: u32, wp: usize, lp: isize) isize {
    switch (msg) {
        0x000f => { // WM_PAINT
            var paint: Paint = undefined;
            const dc = BeginPaint(hwnd, &paint) orelse return 0;
            defer _ = EndPaint(hwnd, &paint);
            ed.paint();
            const info: win.BitmapInfo = .{ .width = @intCast(ed.w), .height = -@as(i32, @intCast(ed.h)) };
            _ = SetDIBitsToDevice(dc, 0, 0, ed.w, ed.h, 0, 0, 0, ed.h, ed.pixels.ptr, &info, 0);
            return 0;
        },
        0x0010 => ed.close(), // WM_CLOSE
        0x0113 => {
            _ = SetTimer(hwnd, 1, ed.tick(), null);
            if (!ed.dirty()) return 0;
        },
        0x0020 => {
            if (lp & 0xffff != 1) return DefWindowProcW(hwnd, msg, wp, lp);
            const id: usize = switch (ed.surface().cursor) {
                .arrow => 32512,
                .text => 32513,
                .crosshair => 32515,
                .grab, .grabbing => 32649,
                .resize_nwse => 32642,
                .resize_nesw => 32643,
                .resize_ew => 32644,
                .resize_ns => 32645,
            };
            _ = SetCursor(LoadCursorW(null, id));
            return 1;
        },
        0x0201, 0x0202, 0x0204, 0x0205, 0x0207, 0x0208 => {
            const down = msg == 0x201 or msg == 0x204 or msg == 0x207;
            ed.button(pointer(lp), if (msg <= 0x202) .left else if (msg <= 0x205) .right else .middle, down);
            if (down) {
                _ = SetCapture(hwnd);
            } else {
                _ = ReleaseCapture();
            }
        },
        0x0200 => ed.move(pointer(lp)),
        0x020a => {
            const delta = -@as(i32, @as(i16, @bitCast(@as(u16, @truncate(wp >> 16)))));
            ed.event(.{ .pointer_axis = .{ .value = @as(f64, @floatFromInt(delta)) / 12, .value120 = delta } });
        },
        0x0215 => if (ed.dragging()) ed.cancelDrag() else return 0,
        0x0100, 0x0101, 0x104, 0x105 => {
            if (msg >= 0x104 and wp != 18) return DefWindowProcW(hwnd, msg, wp, lp);
            const code: Code = switch (wp) {
                8 => .backspace,
                9 => .tab,
                13 => .enter,
                16 => .shift_left,
                17 => .ctrl_left,
                18 => .alt_left,
                27 => .escape,
                32 => .space,
                33 => .page_up,
                34 => .page_down,
                35 => .end,
                36 => .home,
                37 => .left,
                38 => .up,
                39 => .right,
                40 => .down,
                46 => .delete,
                112 => .f1,
                187 => .equal,
                189 => .minus,
                188 => .comma,
                190 => .period,
                191 => .slash,
                219 => .bracket_left,
                221 => .bracket_right,
                'A'...'Z' => Code.letter(@intCast(wp)).?,
                '0'...'9' => Code.digit(@intCast(wp)).?,
                else => .other,
            };
            var key: ui.Key = .{ .code = code, .pressed = msg & 1 == 0, .ctrl = GetKeyState(17) < 0, .shift = GetKeyState(16) < 0, .alt = GetKeyState(18) < 0, .caps = GetKeyState(20) & 1 != 0, .repeat = lp & (1 << 30) != 0 and msg & 1 == 0 };
            var state: [256]u8 = undefined;
            if (key.pressed and GetKeyboardState(&state) != 0) {
                if (key.ctrl and !key.alt) state[17] = 0;
                var wide_chars: [5]u16 = undefined;
                const n = ToUnicode(@intCast(wp), @intCast((lp >> 16) & 255), &state, &wide_chars, wide_chars.len, 0);
                if (n > 0 and n <= wide_chars.len) {
                    var buf: [16]u8 = undefined;
                    const len = std.unicode.utf16LeToUtf8(&buf, wide_chars[0..@intCast(n)]) catch 0;
                    if (key.alt and key.ctrl and len > 0) {
                        key.ctrl = false;
                        key.alt = false;
                    }
                    ui.typed(&key, buf[0..len]);
                }
            }
            ed.key(key);
        },
        else => return DefWindowProcW(hwnd, msg, wp, lp),
    }
    if (ed.dirty()) _ = InvalidateRect(hwnd, null, 0);
    return 0;
}
