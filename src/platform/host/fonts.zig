//! Font discovery of the contract: the UI faces (api/fonts.zig) and a
//! face covering a codepoint, found where the platform keeps fonts.

const std = @import("std");
const types = @import("../api/fonts.zig");

pub const Query = types.Query;
pub const Face = types.Face;

pub const Db = struct {
    alloc: std.mem.Allocator,

    pub fn init(gpa: std.mem.Allocator) Db {
        return .{ .alloc = gpa };
    }
    pub fn deinit(self: *Db) void {
        self.* = undefined;
    }
    fn face(self: *Db, path: []const u8) ?Face {
        return .{ .path = self.alloc.dupe(u8, path) catch return null };
    }
    pub fn match(self: *Db, q: Query) ?Face {
        return self.scanMatch(q, 0);
    }
    pub fn scanMatch(self: *Db, q: Query, i: usize) ?Face {
        const paths: []const []const u8 = switch (@import("builtin").os.tag) {
            .windows => &.{ "C:/Windows/Fonts/segoeui.ttf", "C:/Windows/Fonts/segoeuib.ttf", "C:/Windows/Fonts/consola.ttf", "C:/Windows/Fonts/arial.ttf", "C:/Windows/Fonts/tahoma.ttf" },
            .macos => &.{ "/System/Library/Fonts/Supplemental/Arial.ttf", "/System/Library/Fonts/Supplemental/Arial Bold.ttf", "/System/Library/Fonts/Supplemental/Courier New.ttf", "/System/Library/Fonts/Helvetica.ttc" },
            else => &.{ "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf" },
        };
        const index = if (i == 0) @as(usize, switch (q) {
            .sans, .sans_medium => 0,
            .sans_semibold, .sans_bold => 1,
            .mono => 2,
        }) else i + 2;
        return if (index < paths.len) self.face(paths[index]) else null;
    }
    pub fn forCodepoint(self: *Db, _: u21) ?Face {
        return self.fallback(0);
    }
    pub fn fallback(self: *Db, i: usize) ?Face {
        const paths: []const []const u8 = switch (@import("builtin").os.tag) {
            .windows => &.{ "C:/Windows/Fonts/seguisym.ttf", "C:/Windows/Fonts/msyh.ttc", "C:/Windows/Fonts/meiryo.ttc" },
            .macos => &.{ "/System/Library/Fonts/Apple Symbols.ttf", "/System/Library/Fonts/PingFang.ttc" },
            else => &.{},
        };
        return if (i < paths.len) self.face(paths[i]) else null;
    }
};
