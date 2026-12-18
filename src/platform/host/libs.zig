const std = @import("std");
pub const Lib = if (@import("builtin").os.tag == .windows) @import("../api/capture.zig").native.Lib else std.DynLib;
pub fn open(base: []const u8, versions: []const []const u8) ?Lib {
    var buf: [256]u8 = undefined;
    for (versions) |v| {
        const patterns: []const []const u8 = switch (@import("builtin").os.tag) {
            .windows => &.{ "C:/Program Files/Tesseract-OCR/lib{s}-{s}.dll", "C:/Program Files/Tesseract-OCR/{s}{s}.dll" },
            .macos => &.{ "/opt/homebrew/lib/lib{s}.{s}.dylib", "/usr/local/lib/lib{s}.{s}.dylib" },
            else => return null,
        };
        inline for (0..2) |i| {
            const name = std.fmt.bufPrint(&buf, comptime patterns[i], .{ base, v }) catch return null;
            if (Lib.open(name)) |lib| return lib else |_| {}
        }
    }
    return null;
}
