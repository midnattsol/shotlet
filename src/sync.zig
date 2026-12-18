//! The program's thread primitives, on the platform's futex (api.sys;
//! std's need an Io instance, which PipeWire's callback threads do not
//! have): a mutex, and an event counter to wait on with a timeout. Used
//! by recording, OCR, the history's background reading and the optional
//! native libraries (optlib.zig).

const std = @import("std");
const sys = @import("platform/api.zig").sys;

const wait = sys.futexWait;
const wake = sys.futexWake;

pub const Mutex = struct {
    /// 0 unlocked, 1 locked, 2 locked with waiters
    state: std.atomic.Value(u32) = .init(0),

    pub fn lock(self: *Mutex) void {
        if (self.state.cmpxchgStrong(0, 1, .acquire, .monotonic) == null) return;
        while (self.state.swap(2, .acquire) != 0) wait(&self.state, 2, null);
    }

    pub fn unlock(self: *Mutex) void {
        if (self.state.swap(0, .release) == 2) wake(&self.state, 1);
    }
};

/// A counter bumped by `signal`; `waitPast(seen, ms)` sleeps until it
/// moves past `seen` or the time is up, and returns the current value.
pub const Event = struct {
    seq: std.atomic.Value(u32) = .init(0),

    pub fn signal(self: *Event) void {
        _ = self.seq.fetchAdd(1, .release);
        wake(&self.seq, std.math.maxInt(i32));
    }

    pub fn current(self: *const Event) u32 {
        return self.seq.load(.acquire);
    }

    pub fn waitPast(self: *Event, seen: u32, timeout_ms: u32) u32 {
        const now = self.seq.load(.acquire);
        if (now != seen) return now;
        wait(&self.seq, seen, timeout_ms);
        return self.seq.load(.acquire);
    }
};

test "mutex and event across threads" {
    const S = struct {
        m: Mutex = .{},
        ev: Event = .{},
        n: u64 = 0,
        fn work(self: *@This()) void {
            for (0..10_000) |_| {
                self.m.lock();
                self.n += 1;
                self.m.unlock();
            }
            self.ev.signal();
        }
    };
    var s: S = .{};
    const seen = s.ev.current();
    const t1 = try std.Thread.spawn(.{}, S.work, .{&s});
    const t2 = try std.Thread.spawn(.{}, S.work, .{&s});
    t1.join();
    t2.join();
    try std.testing.expectEqual(@as(u64, 20_000), s.n);
    try std.testing.expect(s.ev.waitPast(seen, 10) != seen);
}

/// A single reusable thread for successive jobs from one caller. Keep the
/// worker in place until deinit, and the argument alive until join.
pub const Worker = struct {
    thread: ?std.Thread = null,
    state: std.atomic.Value(u32) = .init(idle),
    job: *const fn (*anyopaque) void = undefined,
    data: *anyopaque = undefined,

    const idle = 0;
    const busy = 1;
    const stopping = 2;

    pub fn submit(self: *Worker, comptime f: anytype, arg: anytype) void {
        const Job = struct {
            fn run(data: *anyopaque) void {
                f(@as(@TypeOf(arg), @ptrCast(@alignCast(data))));
            }
        };
        std.debug.assert(self.ready());
        if (self.thread == null)
            self.thread = std.Thread.spawn(.{}, loop, .{self}) catch return f(arg);
        self.job = Job.run;
        self.data = arg;
        self.state.store(busy, .release);
        wake(&self.state, 1);
    }

    fn loop(self: *Worker) void {
        while (true) switch (self.state.load(.acquire)) {
            idle => wait(&self.state, idle, null),
            busy => {
                self.job(self.data);
                self.state.store(idle, .release);
                wake(&self.state, 1);
            },
            else => return,
        };
    }

    pub fn ready(self: *Worker) bool {
        return self.state.load(.acquire) == idle;
    }

    pub fn join(self: *Worker) void {
        while (!self.ready()) wait(&self.state, busy, null);
    }

    pub fn deinit(self: *Worker) void {
        const t = self.thread orelse return;
        self.join();
        self.state.store(stopping, .release);
        wake(&self.state, 1);
        t.join();
        self.* = .{};
    }
};

test "reusable worker publishes results and drains its final job" {
    const Work = struct {
        fn add(n: *u32) void {
            n.* += 1;
        }
    };
    var worker: Worker = .{};
    var n: u32 = 0;
    for (0..100) |i| {
        worker.join();
        try std.testing.expectEqual(i, n);
        worker.submit(Work.add, &n);
    }
    worker.deinit();
    try std.testing.expectEqual(100, n);
}
