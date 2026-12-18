//! Common process arguments, pipe requests and collected output.

pub const Envp = [*:null]const ?[*:0]const u8;

pub const Pipes = struct {
    stdin: bool = false,
    /// Best-effort pipe size for high-throughput streams.
    stdin_capacity: ?usize = null,
    stdout: bool = false,
    /// a second input, read by the child as fd 3 (`pipe:3`)
    fd3: bool = false,
    /// keep stderr (else discarded)
    stderr: bool = false,
};

pub const Output = struct { status: ?u8, out: []u8 };
