//! Layout of the quick access thumbnails in logical pixels: the card
//! stack (newest at the bottom), each card's controls and menu, the GNOME
//! hint above them, and hit testing.

const std = @import("std");
const Rect = @import("../../ui/shapes.zig").Rect;
const theme = @import("../../ui/theme.zig");
const cardmenu = @import("../../ui/cardmenu.zig");

// layout, logical pixels
pub const card_w = 240;
pub const card_h = 150;
pub const gap = 12;
/// room for the cards' shadow (theme.card_shadow), outside the input
/// region
pub const pad = theme.card_room;
/// distance from the screen edges to the window (layer shell)
pub const edge = 8;
pub const hint_h = 52;
pub const max_cards = 5;

/// `primary` and `secondary`: the two buttons along the bottom
/// (pill_actions).
pub const Control = enum { body, close, annotate, pin, primary, secondary, menu, hint };

pub const menu_items = [_]struct { label: []const u8, action: Action }{
    .{ .label = "Copy", .action = .copy },
    .{ .label = "Save", .action = .save },
    .{ .label = "Save as\u{2026}", .action = .save_as },
    .{ .label = "Show in Files", .action = .show_in_files },
    .{ .label = "Annotate", .action = .annotate },
    .{ .label = "Pin to screen", .action = .pin },
    .{ .label = "Close", .action = .close },
};

pub const Action = enum {
    copy,
    save,
    save_as,
    annotate,
    pin,
    close,
    show_in_files,

    pub fn label(a: Action) []const u8 {
        return switch (a) {
            .copy => "Copy",
            .save => "Save",
            .save_as => "Save as\u{2026}",
            .annotate => "Annotate",
            .pin => "Pin to screen",
            .close => "Close",
            .show_in_files => "Show in Files",
        };
    }
};

/// Whether menu item `a` is dimmed (does nothing): Annotate without the
/// annotations to reopen, Show in Files until the capture is saved (the
/// kept copy lives in Shotlet's own state folder, no place to send
/// anyone), Save once it is (done; Save As... still saves elsewhere).
pub fn menuDim(a: Action, editable: bool, saved: bool) bool {
    return switch (a) {
        .annotate => !editable,
        .show_in_files => !saved,
        .save => saved,
        else => false,
    };
}

/// Move within the visible menu. Copy and Close are always available.
pub fn nextRow(current: ?u8, backward: bool, editable: bool, saved: bool) u8 {
    const n: u8 = menu_items.len;
    var row: u8 = current orelse if (backward) @as(u8, 0) else n - 1;
    while (true) {
        row = if (backward) (row + n - 1) % n else (row + 1) % n;
        if (!menuDim(menu_items[row].action, editable, saved)) return row;
    }
}

test "menu navigation wraps and skips disabled actions" {
    try std.testing.expectEqual(Action.copy, menu_items[nextRow(null, false, false, false)].action);
    try std.testing.expectEqual(Action.close, menu_items[nextRow(0, true, true, true)].action);
    try std.testing.expectEqual(Action.save_as, menu_items[nextRow(0, false, true, true)].action);
    try std.testing.expectEqual(Action.pin, menu_items[nextRow(2, false, false, false)].action);
}

test "Annotate and Show in Files dim until they apply, Save once done" {
    try std.testing.expect(menuDim(.show_in_files, true, false));
    try std.testing.expect(!menuDim(.show_in_files, false, true));
    try std.testing.expect(menuDim(.annotate, false, true));
    try std.testing.expect(!menuDim(.annotate, true, false));
    try std.testing.expect(!menuDim(.copy, false, false));
    try std.testing.expect(menuDim(.save, true, true));
    try std.testing.expect(!menuDim(.save, true, false));
    try std.testing.expect(!menuDim(.save_as, true, true));
}

/// The bottom buttons: Save (which ends the card) and Copy until the
/// capture is saved; then Copy alone, across both (Save is done, as
/// CleanShot X's Save writes to the folder without asking; Save As...
/// is in the menu).
pub fn pillActions(saved: bool) []const Action {
    return if (saved) &.{.copy} else &.{ .save, .copy };
}

/// What a card shows that changes where its controls are.
pub const Look = struct { menu: bool = false, saved: bool = false };

/// Where control `c` is on a card whose capture is `saved` or not, null
/// when the card has none: saved, the primary button takes both
/// buttons' room.
pub fn placedRect(c: Control, saved: bool) ?Rect {
    if (!saved) return controlRect(c);
    return switch (c) {
        .secondary => null,
        .primary => blk: {
            const a = controlRect(.primary);
            const b = controlRect(.secondary);
            break :blk .{ .x = a.x, .y = a.y, .w = b.x + b.w - a.x, .h = a.h };
        },
        else => controlRect(c),
    };
}

/// What is under a logical point.
pub const Hit = struct { card: usize = 0, control: Control, item: u8 = 0 };

/// Card i's rectangle (0 = newest, at the bottom) in a window of height h.
pub fn cardRect(i: usize, h: i32) Rect {
    const y = h - pad - card_h - @as(i32, @intCast(i)) * (card_h + gap);
    return .{ .x = pad, .y = y, .w = card_w, .h = card_h };
}

pub fn windowSize(n: usize, hint: bool) [2]u32 {
    const k: u32 = @intCast(@max(n, 1));
    return .{ card_w + 2 * pad, 2 * pad + k * card_h + (k - 1) * gap + if (hint) @as(u32, hint_h) else 0 };
}

/// Controls inside a card, relative to its top-left.
pub fn controlRect(c: Control) Rect {
    const pw = (card_w - 16 - 6) / 2;
    return switch (c) {
        .close => .{ .x = 8, .y = 8, .w = 26, .h = 26 },
        .annotate => .{ .x = card_w - 8 - 26 - 6 - 26, .y = 8, .w = 26, .h = 26 },
        .pin => .{ .x = card_w - 8 - 26, .y = 8, .w = 26, .h = 26 },
        .primary => .{ .x = 8, .y = card_h - 8 - 30, .w = pw, .h = 30 },
        .secondary => .{ .x = 8 + pw + 6, .y = card_h - 8 - 30, .w = pw, .h = 30 },
        else => .{ .x = 0, .y = 0, .w = card_w, .h = card_h },
    };
}

pub const menu_row = cardmenu.row_h;

pub fn menuTop() i32 {
    return cardmenu.top(menu_items.len, card_h);
}

/// Hit test at logical x, y with n cards (looks: whether each card shows
/// its menu, and whether its capture is saved).
pub fn hitTest(x: i32, y: i32, h: i32, n: usize, looks: []const Look, hint: bool) ?Hit {
    for (0..n) |i| {
        const r = cardRect(i, h);
        if (!r.contains(x, y)) continue;
        const lx = x - r.x;
        const ly = y - r.y;
        const look: Look = if (i < looks.len) looks[i] else .{};
        if (look.menu) {
            if (cardmenu.rowAt(menu_items.len, card_h, ly)) |row| return .{ .card = i, .control = .menu, .item = @intCast(row) };
            return .{ .card = i, .control = .body };
        }
        for ([_]Control{ .close, .annotate, .pin, .primary, .secondary }) |c| {
            const cr = placedRect(c, look.saved) orelse continue;
            if (cr.contains(lx, ly)) return .{ .card = i, .control = c };
        }
        return .{ .card = i, .control = .body };
    }
    if (hint) {
        if (hintRect().contains(x, y)) return .{ .control = .hint };
    }
    return null;
}

test "layout: newest card in the corner, controls where the mockup has them" {
    const t = std.testing;
    const sz = windowSize(2, false);
    try t.expectEqual([2]u32{ 240 + 2 * pad, 2 * pad + 2 * 150 + 12 }, sz);
    const h: i32 = @intCast(sz[1]);
    try t.expectEqual(@as(i32, h - pad - 150), cardRect(0, h).y);
    try t.expect(cardRect(1, h).y < cardRect(0, h).y);
    const none = [_]Look{ .{}, .{} };
    // close top-left, pin top-right, the two buttons at the bottom
    const r0 = cardRect(0, h);
    try t.expectEqual(Control.close, hitTest(r0.x + 12, r0.y + 12, h, 2, &none, false).?.control);
    try t.expectEqual(Control.pin, hitTest(r0.x + card_w - 14, r0.y + 14, h, 2, &none, false).?.control);
    try t.expectEqual(Control.primary, hitTest(r0.x + 20, r0.y + card_h - 20, h, 2, &none, false).?.control);
    try t.expectEqual(Control.secondary, hitTest(r0.x + card_w - 20, r0.y + card_h - 20, h, 2, &none, false).?.control);
    // Save, then Copy; Show in Files is in the menu
    try t.expectEqualSlices(Action, &.{ .save, .copy }, pillActions(false));
    // saved: Copy alone, across both buttons' room
    try t.expectEqualSlices(Action, &.{.copy}, pillActions(true));
    const saved = [_]Look{ .{ .saved = true }, .{} };
    try t.expectEqual(Control.primary, hitTest(r0.x + 20, r0.y + card_h - 20, h, 2, &saved, false).?.control);
    try t.expectEqual(Control.primary, hitTest(r0.x + card_w - 20, r0.y + card_h - 20, h, 2, &saved, false).?.control);
    try t.expect(placedRect(.secondary, true) == null);
    try t.expectEqual(Control.body, hitTest(r0.x + 120, r0.y + 70, h, 2, &none, false).?.control);
    try t.expectEqual(@as(usize, 1), hitTest(r0.x + 120, cardRect(1, h).y + 70, h, 2, &none, false).?.card);
    // the shadow margin is not a card
    try t.expect(hitTest(4, h - 4, h, 2, &none, false) == null);
    // a card's menu takes its clicks
    const menus = [_]Look{ .{ .menu = true }, .{} };
    const m = hitTest(r0.x + 50, r0.y + menuTop() + menu_row * 2 + 5, h, 2, &menus, false).?;
    try t.expectEqual(Control.menu, m.control);
    try t.expectEqual(Action.save_as, menu_items[m.item].action);
    const s = hitTest(r0.x + 50, r0.y + menuTop() + menu_row * 3 + 5, h, 2, &menus, false).?;
    try t.expectEqual(Action.show_in_files, menu_items[s.item].action);
}

/// The GNOME hint's pill, above the cards.
pub fn hintRect() Rect {
    return .{ .x = pad, .y = pad, .w = card_w, .h = hint_h - gap };
}
