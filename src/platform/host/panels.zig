//! Native window adapter for the same settings pages and history grid
//! used in the full desktop backend.
const std = @import("std");
const native = @import("../api/capture.zig").native;
const window = @import("window.zig");
const sys = @import("sys.zig");
const settings = @import("settings.zig");
const history = @import("history.zig");
const store = @import("../../app/history.zig");
const Panel = @import("../../app/history_ui/panel.zig").Panel;
const layout = @import("../../app/history_ui/layout.zig");
const App = @import("../../ui/settings/app.zig").App;
const text = @import("../../gfx/text.zig");
const scale = @import("../../ui/scale.zig");
const Point = @import("../../geom.zig").Point;
const env = @import("../../app/env.zig").Env{ .home = "", .runtime_dir = "", .session = .{} };

pub fn action(panel: *Panel, id: []const u8, kind: layout.Action) !void {
    const gpa = panel.gpa;
    switch (kind) {
        .copy => {
            var img = try history.load(gpa, id);
            errdefer img.deinit(gpa);
            try panel.win.setClipboardImage(img.pixels, img.width, img.height);
        },
        .save => {
            const path = try panel.win.chooseSavePath() orelse return;
            defer gpa.free(path);
            const data = try store.readFile(gpa, panel.root(), id, .image);
            defer gpa.free(data);
            var out = try std.Io.Dir.cwd().createFileAtomic(sys.io, path, .{ .permissions = if (@import("builtin").os.tag == .windows) .default_file else .fromMode(0o600) });
            defer out.deinit(sys.io);
            try out.file.writeStreamingAll(sys.io, data);
            try out.link(sys.io);
        },
        .annotate => try @import("menu.zig").launch(&.{ "history", id }),
        .pin => {
            var buf: [1400]u8 = undefined;
            try @import("menu.zig").launch(&.{ "pin", try store.entryPath(&buf, panel.root(), id, "image.png") });
        },
        .delete => unreachable,
    }
}

pub fn show(gpa: std.mem.Allocator, recent: bool) !void {
    if (native == void) return error.NoDisplayBackend;
    if (@import("../../app/env.zig").xdg.state_home == null) return error.NoStateDirectory;
    var host = try native.Window.init();
    defer host.deinit();
    text.init(gpa);
    defer text.deinit();
    const k = scale.of(host.scale120);
    const lw: u32 = if (recent) layout.panel_w + 2 * layout.pad else 720;
    const lh: u32 = if (recent) layout.max_panel_h + 2 * layout.pad else 780;
    const w = @min(host.max_w, @as(u32, @intCast(scale.px(lw, k))));
    const h = @min(host.max_h, @as(u32, @intCast(scale.px(lh, k))));
    if (w == 0 or h == 0) return error.ScreenTooSmall;
    const pixels = try gpa.alloc(u32, @as(usize, w) * h);
    var win = window.Window{ .alloc = gpa, .width = w, .height = h, .pixels = pixels, .scale120 = host.scale120, .surfaces = .{.{ .width = w, .height = h, .scale120 = host.scale120, .logical_w = lw, .logical_h = lh, .alive = true, .configured = true }} };
    if (recent) {
        var panel = Panel{ .gpa = gpa, .env = env, .cfg = settings.current, .win = win, .searchable = @import("../../ocr/tesseract.zig").available() };
        defer panel.deinit();
        panel.root_len = (try history.root(&panel.root_buf)).len;
        try panel.load();
        panel.startOcr();
        var client = Client{ .view = .{ .history = &panel }, .pixels = pixels, .w = w, .h = h };
        try client.run(&host);
    } else {
        defer win.deinit();
        var bus: ?@import("backend.zig").desktop.Bus = null;
        var app = App{ .alloc = gpa, .env = env, .cfg = settings.current, .st = .{ .env = env }, .win = &win, .bus = &bus };
        defer app.regions.deinit(gpa);
        defer app.frame.deinit(gpa);
        var client = Client{ .view = .{ .settings = &app }, .pixels = pixels, .w = w, .h = h };
        try client.run(&host);
        try @import("../../app/config.zig").save(gpa, "", &app.cfg);
    }
}
const Client = struct {
    view: union(enum) { history: *Panel, settings: *App },
    pixels: []u32,
    w: u32,
    h: u32,
    result: enum { editing, cancel } = .editing,
    failure: ?anyerror = null,
    held: bool = false,
    pinned: bool = false,
    fn run(self: *Client, host: anytype) !void {
        self.paint();
        if (self.failure) |err| return err;
        try host.show(self);
        if (self.failure) |err| return err;
    }
    pub fn surface(self: *Client) *window.Window {
        return switch (self.view) {
            .history => |v| &v.win,
            .settings => |v| v.win,
        };
    }
    pub fn dirty(self: *Client) bool {
        return switch (self.view) {
            .history => |v| v.dirty,
            .settings => |v| v.st.dirty,
        };
    }
    fn handle(self: *Client, e: window.InputEvent) !void {
        switch (self.view) {
            .history => |v| if (e == .frame_done) {
                try v.render();
            } else if (!try v.onEvent(e)) self.close(),
            .settings => |v| if (e == .frame_done) {
                try v.redraw();
            } else if (try v.onEvent(e) != .keep) self.close(),
        }
    }
    pub fn event(self: *Client, e: window.InputEvent) void {
        self.handle(e) catch |err| {
            self.failure = err;
            self.close();
        };
    }
    pub fn tick(self: *Client) u32 {
        if (self.view == .history) {
            const v = self.view.history;
            v.expireNotice();
            v.pollOcr();
        }
        return 100;
    }
    pub fn paint(self: *Client) void {
        self.event(.frame_done);
    }
    pub fn close(self: *Client) void {
        self.result = .cancel;
    }
    pub fn dragging(self: *Client) bool {
        return self.held;
    }
    pub fn cancelDrag(self: *Client) void {
        self.held = false;
    }
    pub fn button(self: *Client, p: Point, b: window.Button, down: bool) void {
        self.held = down;
        self.event(.{ .pointer_button = .{ .x = @floatFromInt(p.x), .y = @floatFromInt(p.y), .button = b, .pressed = down } });
    }
    pub fn move(self: *Client, p: Point) void {
        self.event(.{ .pointer_motion = .{ .x = @floatFromInt(p.x), .y = @floatFromInt(p.y) } });
    }
    pub fn key(self: *Client, k: window.Key) void {
        self.event(.{ .key = k });
    }
};
