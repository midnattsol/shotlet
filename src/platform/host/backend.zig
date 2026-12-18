//! Services used by the shared editor inside an OS-managed window.
pub const sys = @import("sys.zig");
pub const window = @import("window.zig");
pub const fonts = @import("fonts.zig");
pub const proc = @import("../api/proc.zig");
pub const capture = @import("../api/capture.zig");
pub const shell = @import("../api/shell.zig");
pub const desktop = struct {
    pub const Addresses = struct {};
    pub const Appearance = @import("../api/desktop.zig").Appearance;
    pub const Bus = struct {};
    pub const Dialog = struct {};
};
pub const ocr = @import("../../ocr/tesseract.zig");
pub const libs = @import("libs.zig");
