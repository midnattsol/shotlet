//! One AppKit window on the main thread. A local event loop hands only
//! content clicks and editor keys to Zig. AppKit owns the title bar,
//! window movement, minimization, closing and application events.
const std = @import("std");
const ui = @import("../../ui/capture_editor.zig");
const Code = @import("../api/keys.zig").Code;
const objc = @import("objc.zig");
const Id = objc.Id;
const get = objc.get;
const one = objc.one;

pub const Window = struct {
    pool: Id,
    app: Id,
    scale120: u32,
    max_w: u32,
    max_h: u32,

    pub fn init() !Window {
        try objc.load();
        const pool = objc.pool();
        errdefer get(void, pool, "drain");
        const app = get(Id, objc.class("NSApplication"), "sharedApplication") orelse return error.NoApplication;
        _ = one(bool, app, "setActivationPolicy:", @as(isize, 0));
        get(void, app, "finishLaunching");
        const screen = get(Id, get(Id, objc.class("NSScreen"), "screens"), "firstObject") orelse return error.NoDisplay;
        const frame = try objc.visibleFrame(screen);
        const k = std.math.clamp(get(f64, screen, "backingScaleFactor"), 1, 4);
        return .{ .pool = pool, .app = app, .scale120 = @intFromFloat(@round(k * 120)), .max_w = @intFromFloat(@max(0, frame.size.w - 24) * k), .max_h = @intFromFloat(@max(0, frame.size.h - 64) * k) };
    }

    pub fn deinit(self: *Window) void {
        get(void, self.pool, "drain");
    }

    pub fn show(self: *Window, ed: anytype) !void {
        const k = @import("../../ui/scale.zig").of(self.scale120);
        const size: objc.Size = .{ .w = @as(f64, @floatFromInt(ed.w)) / k, .h = @as(f64, @floatFromInt(ed.h)) / k };
        const frame: objc.Rect = .{ .origin = .{ .x = 0, .y = 0 }, .size = size };
        const create = objc.method(fn (Id, Id, objc.Rect, usize, usize, bool) callconv(.c) Id);
        const overlay = @hasField(@TypeOf(ed.*), "overlay");
        const win = create(objc.alloc(if (overlay) "NSPanel" else "NSWindow"), objc.sel("initWithContentRect:styleMask:backing:defer:"), frame, if (overlay) 128 else 7, 2, false) orelse return error.CreateWindow;
        if (ed.pinned) one(void, win, "setLevel:", @as(isize, 3));
        one(void, win, "setReleasedWhenClosed:", false);
        defer get(void, win, "release");
        defer one(void, win, "orderOut:", @as(Id, null));
        const title = one(Id, objc.class("NSString"), "stringWithUTF8String:", @as([*:0]const u8, "Shotlet"));
        one(void, win, "setTitle:", title);
        const view = one(Id, objc.alloc("NSImageView"), "initWithFrame:", frame) orelse return error.CreateView;
        defer get(void, view, "release");
        const bitmap = try makeBitmap(ed);
        defer get(void, bitmap, "release");
        one(void, bitmap, "setSize:", size);
        const data = get(?[*]u8, bitmap, "bitmapData") orelse return error.NoBitmapData;
        const image = one(Id, objc.alloc("NSImage"), "initWithSize:", size) orelse return error.CreateImage;
        defer get(void, image, "release");
        one(void, image, "setCacheMode:", @as(usize, 3)); // NSImageCacheNever
        one(void, image, "addRepresentation:", bitmap);
        one(void, view, "setImage:", image);
        one(void, win, "setContentView:", view);
        @memcpy(data[0 .. ed.pixels.len * 4], std.mem.sliceAsBytes(ed.pixels));
        if (overlay) {
            one(void, win, "setHasShadow:", false);
            one(void, win, "setHidesOnDeactivate:", false);
            one(void, win, "setLevel:", @as(isize, 3));
            one(void, win, "setFrameTopLeftPoint:", objc.Point{ .x = @as(f64, @floatFromInt(ed.overlay.x)) / k, .y = @as(f64, @floatFromInt(ed.screen_h - ed.overlay.y)) / k });
            get(void, self.app, "deactivate");
            get(void, win, "orderFrontRegardless");
        } else {
            get(void, win, "center");
            one(void, win, "makeKeyAndOrderFront:", @as(Id, null));
            one(void, self.app, "activateIgnoringOtherApps:", true);
        }
        try self.events(win, view, ed, data);
    }

    fn events(self: *Window, win: Id, view: Id, ed: anytype, data: [*]u8) !void {
        const mode = try objc.constant("NSDefaultRunLoopMode");
        one(void, win, "setAcceptsMouseMovedEvents:", true);
        const next = objc.method(fn (Id, Id, usize, Id, Id, bool) callconv(.c) Id);
        const selector = objc.sel("nextEventMatchingMask:untilDate:inMode:dequeue:");
        while (ed.result == .editing and get(bool, win, "isVisible")) {
            const pool = objc.pool();
            defer get(void, pool, "drain");
            const ms = ed.tick();
            if (ed.result != .editing) break;
            if (ed.dirty()) {
                ed.paint();
                @memcpy(data[0 .. ed.pixels.len * 4], std.mem.sliceAsBytes(ed.pixels));
                one(void, view, "setNeedsDisplay:", true);
                get(void, self.app, "updateWindows");
            }
            const future = one(Id, objc.class("NSDate"), "dateWithTimeIntervalSinceNow:", @as(f64, @floatFromInt(ms)) / 1000);
            const ev = next(self.app, selector, std.math.maxInt(usize), future, mode, true) orelse continue;
            if (get(Id, ev, "window") != win or !handle(ed, ev)) one(void, self.app, "sendEvent:", ev);
            get(void, self.app, "updateWindows");
        }
    }
};

fn makeBitmap(ed: anytype) !Id {
    const init = objc.method(fn (Id, Id, Id, isize, isize, isize, isize, bool, bool, Id, usize, isize, isize) callconv(.c) Id);
    const sel = objc.sel("initWithBitmapDataPlanes:pixelsWide:pixelsHigh:bitsPerSample:samplesPerPixel:hasAlpha:isPlanar:colorSpaceName:bitmapFormat:bytesPerRow:bitsPerPixel:");
    const rgb = try objc.constant("NSDeviceRGBColorSpace");
    // Opaque BGRA bytes: alpha first in the little-endian 32-bit word.
    return init(objc.alloc("NSBitmapImageRep"), sel, null, ed.w, ed.h, 8, 4, true, false, rgb, 0x201, ed.w * 4, 32) orelse error.CreateBitmap;
}

fn handle(ed: anytype, event: Id) bool {
    const kind = get(usize, event, "type");
    switch (kind) {
        1...7, 25, 26, 27 => {
            const pt = get(objc.Point, event, "locationInWindow");
            const k = @import("../../ui/scale.zig").of(ed.surface().surfaces[0].scale120);
            const x: i32 = @intFromFloat(@floor(pt.x * k));
            const y = @as(i32, @intCast(ed.h)) - 1 - @as(i32, @intFromFloat(@floor(pt.y * k)));
            const p = @import("../../geom.zig").Point{ .x = x, .y = y };
            if (!ed.dragging() and (x < 0 or y < 0 or x >= ed.w or y >= ed.h)) return false;
            switch (kind) {
                1, 2 => ed.button(p, .left, kind == 1),
                3, 4 => ed.button(p, .right, kind == 3),
                25, 26 => ed.button(p, .middle, kind == 25),
                else => ed.move(p),
            }
            const cursor: [*:0]const u8 = switch (ed.surface().cursor) {
                .text => "IBeamCursor",
                .crosshair => "crosshairCursor",
                .grab => "openHandCursor",
                .grabbing => "closedHandCursor",
                .resize_ew => "resizeLeftRightCursor",
                .resize_ns => "resizeUpDownCursor",
                else => "arrowCursor",
            };
            get(void, get(Id, objc.class("NSCursor"), cursor), "set");
        },
        22 => {
            const unit: f64 = if (get(bool, event, "hasPreciseScrollingDeltas")) 1 else 10;
            ed.event(.{ .pointer_axis = .{ .value = -unit * get(f64, event, "scrollingDeltaY") } });
        },
        10, 11, 12 => {
            const mods = get(usize, event, "modifierFlags");
            const ctrl = mods & ((1 << 20) | (1 << 18)) != 0;
            const shift = mods & (1 << 17) != 0;
            const alt = mods & (1 << 19) != 0;
            const code: Code = switch (get(u16, event, "keyCode")) {
                36, 76 => .enter,
                53 => .escape,
                123 => .left,
                124 => .right,
                125 => .down,
                126 => .up,
                48 => .tab,
                49 => .space,
                51 => .backspace,
                117 => .delete,
                115 => .home,
                119 => .end,
                116 => .page_up,
                121 => .page_down,
                54, 55, 59, 62 => .ctrl_left,
                56, 60 => .shift_left,
                58, 61 => .alt_left,
                27 => .minus,
                24 => .equal,
                33 => .bracket_left,
                30 => .bracket_right,
                43 => .comma,
                47 => .period,
                44 => .slash,
                122 => .f1,
                else => blk: {
                    if (kind == 12) return false;
                    const chars = get(Id, event, "charactersIgnoringModifiers");
                    if (get(usize, chars, "length") != 1) break :blk .other;
                    const c = one(u16, chars, "characterAtIndex:", @as(usize, 0));
                    if (c > 127) break :blk .other;
                    break :blk Code.letter(@intCast(c)) orelse Code.digit(@intCast(c)) orelse .other;
                },
            };
            const down = if (kind == 12) switch (code) {
                .ctrl_left => ctrl,
                .shift_left => shift,
                .alt_left => alt,
                else => false,
            } else kind == 10;
            var key: ui.Key = .{ .code = code, .pressed = down, .ctrl = ctrl, .shift = shift, .alt = alt, .caps = mods & (1 << 16) != 0, .repeat = kind == 10 and get(bool, event, "isARepeat") };
            if (kind == 10) {
                const chars = if (ctrl) get(Id, event, "charactersIgnoringModifiers") else get(Id, event, "characters");
                if (get(?[*:0]const u8, chars, "UTF8String")) |str| ui.typed(&key, std.mem.span(str));
            }
            ed.key(key);
        },
        else => return false,
    }
    return true;
}
