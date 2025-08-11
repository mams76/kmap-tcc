const std = @import("std");

const Perf = @This();

var p_blocks: [1024]PerfBlock = @splat(.{});
var last_root_elapsed: u64 = 0;
var pbegin: i128 = 0;
var global_parent_index: usize = 0;
var parent_index: usize = undefined;
var ticks_per_unit: f64 = undefined;
pub fn init() void {
    const begin = std.time.nanoTimestamp();
    const tbegin = getTime();
    pbegin = tbegin;
    var current: i128 = 0;
    while (current - begin < std.time.ns_per_ms) {
        current = std.time.nanoTimestamp();
    }
    ticks_per_unit = @floatFromInt(getTime() - tbegin);
    //std.debug.print("ticks_per_unit: {d}\n", .{ticks_per_unit});
}
pub inline fn getTime() u64 {
    var lower: u32 = undefined;
    var higher: u32 = undefined;
    lower = asm volatile ("rdtsc"
        : [lower] "={eax}" (-> u32),
        :
        : "edx", "eax"
    );
    higher = asm volatile ("movl %%edx, %[higher]"
        : [higher] "=r" (-> u32),
        :
        : "edx"
    );
    return (@as(u64, higher) << 32) | (@as(u64, lower));
}

const PerfBlock = struct {
    elapsed: u64 = 0,
    root_elapsed: u64 = 0,
    parent_index: usize = 0,
    count: u64 = 0,
    name: []const u8 = &.{},
    begin: i128 = 0,
    pub fn close(self: *PerfBlock) void {
        const end: u64 = @intCast(getTime() - self.begin);
        global_parent_index = self.parent_index;
        Perf.p_blocks[self.parent_index].elapsed -|= end;
        self.elapsed += end;
        self.root_elapsed = last_root_elapsed + end;
        self.count += 1;
    }
};

pub fn scope(comptime name: []const u8, index: usize) *PerfBlock {
    var self = &Perf.p_blocks[index];
    self.parent_index = global_parent_index;
    self.name = name;
    last_root_elapsed = self.root_elapsed;
    global_parent_index = index;

    self.begin = getTime();
    return self;
}

pub fn scope_fn(src: std.builtin.SourceLocation) *PerfBlock {
    const index = src.line;
    var self = &Perf.p_blocks[index];
    self.parent_index = global_parent_index;
    self.name = src.fn_name;
    last_root_elapsed = self.root_elapsed;
    global_parent_index = index;

    self.begin = getTime();
    return self;
}

pub fn summary() void {
    const total_time: f64 = @floatFromInt(getTime() - pbegin);
    std.debug.print("\nTotal time: {d} ms\n", .{total_time / ticks_per_unit});
    std.debug.print("Scope, Hits, Total Time (milliseconds), Average Time per Hit (nanoseconds)\n", .{});
    for (Perf.p_blocks[1..]) |blk| {
        if (blk.elapsed > 0) {
            std.debug.print("   {s: <30}[{d: >10}]: {d:0>10.10} us, {d: >10.10} ns per hit", .{ blk.name, blk.count, @as(f64, @floatFromInt(blk.elapsed)) / ticks_per_unit, (1_000_000 * @as(f64, @floatFromInt(blk.elapsed)) / ticks_per_unit) / @as(f64, @floatFromInt(blk.count)) });
            std.debug.print("\n", .{});
        }
    }
}
