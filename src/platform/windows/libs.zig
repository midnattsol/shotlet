const std = @import("std");
extern "kernel32" fn LoadLibraryExW([*:0]const u16, ?*anyopaque, u32) callconv(.winapi) ?*anyopaque;
extern "kernel32" fn GetProcAddress(*anyopaque, [*:0]const u8) callconv(.winapi) ?*anyopaque;
extern "kernel32" fn FreeLibrary(*anyopaque) callconv(.winapi) i32;
pub const Lib = struct {
    handle: *anyopaque,
    pub fn open(name: []const u8) !Lib {
        var buf: [260]u16 = undefined;
        const n = try std.unicode.utf8ToUtf16Le(&buf, name);
        buf[n] = 0;
        // Limit dependency lookup to the DLL's own directory and System32.
        return .{ .handle = LoadLibraryExW(buf[0..n :0], null, 0x900) orelse return error.Unavailable };
    }
    pub fn lookup(self: *Lib, comptime T: type, name: [:0]const u8) ?T {
        return @ptrCast(@alignCast(GetProcAddress(self.handle, name.ptr) orelse return null));
    }
    pub fn close(self: *Lib) void {
        _ = FreeLibrary(self.handle);
    }
};
