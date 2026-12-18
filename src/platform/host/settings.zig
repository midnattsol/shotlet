const std = @import("std");
const spec = @import("../../cli/spec.zig");
const config = @import("../../app/config.zig");
const model = @import("../../app/config/model.zig");
const parse = @import("../../app/config/parse.zig");
const env = @import("../../app/env.zig");
const sys = @import("sys.zig");
pub const command: spec.Command = .{ .id = .settings, .group = .settings, .name = "settings", .summary = "Show preferences or change one setting", .usage = &.{"settings [--set KEY=VALUE]"}, .options = &.{ .{ .long = "open", .help = "Open the settings window" }, .{ .long = "set", .value = "KEY=VALUE", .help = "Set a preference using the displayed format" } } };
pub var current: config.Config = .{ .history = false };
pub fn init(gpa: std.mem.Allocator) void {
    env.xdg.config_home = env.xdg.state_home;
    if (env.xdg.config_home == null) return;
    var buf: env.PathBuf = undefined;
    parse.readInto(gpa, env.configPath(&buf, "", "config") catch return, &current);
    config.rebase(&current);
}
fn supported(k: []const u8) bool {
    for ([_][]const u8{ "default_color", "default_thickness", "beautify_always", "beautify_background", "beautify_padding", "beautify_corners", "beautify_shadow", "history", "history_max", "history_max_mb", "loupe", "loupe_zoom", "record_format", "record_fps", "record_gif_fps", "record_gif_dither", "record_quality" }) |name| if (std.mem.eql(u8, k, name)) return true;
    return std.mem.startsWith(u8, k, model.bind_prefix);
}
pub fn run(gpa: std.mem.Allocator, setting: ?[]const u8) !void {
    var buf: [256]u8 = undefined;
    var line: [512]u8 = undefined;
    for (0..model.n_keys) |i| {
        const key = model.keyName(i);
        if (!supported(key)) continue;
        if (setting) |s| {
            if (env.xdg.config_home == null) return error.NoStateDirectory;
            const sep = std.mem.indexOfScalar(u8, s, '=') orelse return error.ExpectedKeyValue;
            if (!std.mem.eql(u8, s[0..sep], key)) continue;
            const value = s[sep + 1 ..];
            var candidate = current;
            parse.applyValue(&candidate, key, value);
            if (!std.ascii.eqlIgnoreCase(model.formatValue(&candidate, i, &buf), value)) return error.InvalidValue;
            try config.save(gpa, "", &candidate);
            current = candidate;
            return;
        }
        try std.Io.File.stdout().writeStreamingAll(sys.io, try std.fmt.bufPrint(&line, "{s}={s}\n", .{ key, model.formatValue(&current, i, &buf) }));
    }
    if (setting != null) return error.UnknownSetting;
}
