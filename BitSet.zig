const std = @import("std");
const assert = std.debug.assert;

const Perf = @import("Perf.zig");

const ChunkSize = std.simd.suggestVectorLengthForCpu(u8, @import("builtin").target.cpu).?;
const VectorType = @Vector(ChunkSize, u8);
pub const BitSet = @This();
buffer: []u8,
alive: bool = true,
size: usize,
ones: usize,
pub fn init(size: usize, allocator: std.mem.Allocator) !BitSet {
    assert(size > 0);
    var buffer_size = try std.math.divCeil(usize, size, 8);
    buffer_size = ((buffer_size / ChunkSize) + 1) * 64;
    const buffer = try allocator.alloc(u8, buffer_size);
    @memset(buffer, 0);
    return .{
        .buffer = buffer,
        .size = size,
        .ones = 0,
    };
}

pub fn clear(self: *BitSet) void {
    @memset(self.buffer, 0);
    self.ones = 0;
}
pub inline fn zeros(self: BitSet) usize {
    return self.size - self.ones;
}
pub fn set(self: *BitSet, at: usize, value: u1) void {
    assert(at < self.size);
    var buffer = self.buffer;
    const buffer_pos = at / 8;
    const bit_offset: u3 = @intCast(at % 8);
    const byte = buffer[buffer_pos];
    const mask = @as(u8, 1) << bit_offset;
    const set_byte = (byte & ~mask) | (@as(u8, value) << bit_offset);
    buffer[buffer_pos] = set_byte;

    self.ones += @intFromBool(byte != set_byte and value == 1);
    self.ones -= @intFromBool(byte != set_byte and value == 0);
    return;
}

pub fn get(self: BitSet, at: usize) u1 {
    assert(at < self.size);
    const buffer = self.buffer;
    const buffer_pos = at / 8;
    const bit_offset: u3 = @intCast(at % 8);
    const byte = buffer[buffer_pos];
    return @intCast((byte >> bit_offset) & 1);
}

pub fn toggle(self: *BitSet, at: usize) void {
    assert(at < self.size);
    var bit = self.get(at);
    bit = ~bit;
    self.set(at, bit);
    return;
}

pub fn xor(self: BitSet, other: BitSet, result: *BitSet) void {
    var scope = Perf.scope_fn(@src());
    defer scope.close();
    assert(self.size == other.size);
    var ones: usize = 0;
    for (result.buffer[0..self.size], self.buffer[0..self.size], other.buffer[0..self.size]) |*r, s, o| {
        r.* = s ^ o;
        ones += @popCount(r.*);
    }
    result.ones = ones;
    result.size = self.size;
    return;
}

pub fn xorSIMD(self: BitSet, other: BitSet, result: *BitSet) void {
    var scope = Perf.scope_fn(@src());
    defer scope.close();
    assert(self.size == other.size);
    var sv: VectorType = undefined;
    var ov: VectorType = undefined;
    var ones: usize = 0;
    var i: usize = 0;
    while (i < self.buffer.len) : (i += ChunkSize) {
        sv = self.buffer[i..][0..ChunkSize].*;
        ov = other.buffer[i..][0..ChunkSize].*;
        const result_v = sv ^ ov;
        result.buffer[i..][0..ChunkSize].* = result_v;
        ones += @reduce(.Add, @popCount(result_v));
    }
    result.ones = ones;
    result.size = self.size;
    return;
}

pub fn eql(self: BitSet, other: BitSet) bool {
    var scope = Perf.scope_fn(@src());
    defer scope.close();
    return std.mem.eql(u8, self.buffer, other.buffer);
}

pub fn eqlSIMD(self: BitSet, other: BitSet) bool {
    var scope = Perf.scope_fn(@src());
    defer scope.close();
    var i: usize = 0;
    while (i < self.buffer.len) : (i += ChunkSize) {
        const sv: VectorType = self.buffer[i..][0..ChunkSize].*;
        const ov: VectorType = other.buffer[i..][0..ChunkSize].*;
        const result: @Vector(ChunkSize, bool) = sv == ov;
        const equal = @reduce(.And, result);
        if (!equal) return false;
    }
    return true;
}

pub fn @"or"(self: BitSet, other: BitSet, result: *BitSet) void {
    var scope = Perf.scope_fn(@src());
    defer scope.close();
    assert(self.size == other.size);
    var ones: usize = 0;
    for (result.buffer[0..self.size], self.buffer[0..self.size], other.buffer[0..self.size]) |*r, s, o| {
        r.* = s | o;
        ones += @popCount(r.*);
    }
    result.ones = ones;
    return;
}

pub fn orSIMD(self: BitSet, other: BitSet, result: *BitSet) void {
    var scope = Perf.scope_fn(@src());
    defer scope.close();
    assert(self.size == other.size);
    var sv: VectorType = undefined;
    var ov: VectorType = undefined;
    var ones: usize = 0;
    var i: usize = 0;
    while (i < self.buffer.len) : (i += ChunkSize) {
        sv = self.buffer[i..][0..ChunkSize].*;
        ov = other.buffer[i..][0..ChunkSize].*;
        const result_v = sv | ov;
        result.buffer[i..][0..ChunkSize].* = result_v;
        ones += @reduce(.Add, @popCount(result_v));
    }
    result.ones = ones;
    result.size = self.size;
    return;
}
