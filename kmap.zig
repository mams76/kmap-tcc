const std = @import("std");
const assert = std.debug.assert;
const math = std.math;
const mem = std.mem;

const Perf = @import("Perf.zig");
const SumBitSet = @import("BitSet.zig");

const State = enum(u8) {
    set = '1',
    unset = '0',
    x = 'X',

    pub fn fromNumber(n: usize, output_len: usize) [16]State {
        assert(output_len <= 16);
        var states: [16]State = @splat(.x);
        const mask: u8 = 0x0001;
        for (0..output_len) |k| {
            const i: u6 = @intCast(k);
            const is_set = (n >> i) & mask;
            if (is_set == 1) {
                states[i] = .set;
            } else {
                states[i] = .unset;
            }
        }
        return states;
    }
};

const CombineErrors = error{
    MismatchSize,
    OutOfMemory,
    Failed,
    Overflow,
};

const Minterm = struct {
    body: []const State,
    terms: std.ArrayListUnmanaged(u8),
    combined: bool = false,
    essential: bool = false,
    covered: bool = false,
    symbol: ?u8 = null,

    pub fn countState(self: Minterm, state: State) usize {
        var count: usize = 0;

        for (self.body) |s| count += @intFromBool(s == state);

        return count;
    }
    pub fn combine(self: *Minterm, other: *Minterm, allocator: std.mem.Allocator) CombineErrors!Minterm {
        if (self.body.len != other.body.len) return CombineErrors.MismatchSize;
        var differ_count: usize = 0;
        var position: usize = 0;
        for (self.body, other.body, 0..) |s, o, i| {
            if (s != o) {
                differ_count += 1;
                position = i;
            }
        }
        if (differ_count != 1) return CombineErrors.Failed;

        var body = try allocator.alloc(State, self.body.len);

        @memcpy(body, self.body);
        body[position] = .x;
        self.combined = true;
        other.combined = true;

        var minterm: Minterm = .{
            .body = body,
            .terms = .empty,
            .combined = false,
        };
        for (0..self.terms.items.len) |i| try minterm.terms.append(allocator, self.terms.items[i]);
        for (0..other.terms.items.len) |i| try minterm.terms.append(allocator, other.terms.items[i]);

        return minterm;
    }

    pub fn canCombine(self: Minterm, other: Minterm) bool {
        if (self.body.len != other.body.len) return false;
        var differ_count: usize = 0;
        var position: usize = 0;
        for (self.body, other.body, 0..) |s, o, i| {
            if (s != o) {
                differ_count += 1;
                position = i;
            }
        }
        return differ_count == 1;
    }

    pub fn format(self: Minterm, comptime fmt: []const u8, options: std.fmt.FormatOptions, writer: anytype) !void {
        _ = fmt;
        _ = options;

        const len = self.body.len;
        for (1..self.body.len + 1) |i| {
            try writer.print("{c}", .{@intFromEnum(self.body[len - i])});
        }
        try writer.print("(", .{});
        for (0..self.terms.items.len) |i| {
            try writer.print("{d},", .{self.terms.items[i]});
        }
        try writer.print(")", .{});
        if (self.combined == false) try writer.print("*", .{});
        return;
    }

    pub fn expression(self: Minterm, allocator: std.mem.Allocator) ![]const u8 {
        const count_set = self.countState(.set);
        const count_unset = self.countState(.unset);
        var buffer = try allocator.alloc(u8, count_set + (2 * count_unset));
        var i: usize = 0;
        const len = self.body.len - 1;
        for (0..self.body.len, 0..) |j, k| {
            const s = self.body[len - j];
            if (s == .set) {
                buffer[i] = 'A' + @as(u8, @intCast(k));
                i += 1;
            } else if (s == .unset) {
                buffer[i] = 'A' + @as(u8, @intCast(k));
                buffer[i + 1] = '\'';
                i += 2;
            }
        }
        return buffer;
    }

    pub fn eql(self: Minterm, other: Minterm) bool {
        return mem.eql(State, self.body, other.body);
    }
    pub fn eql_ptr(self: *Minterm, other: *Minterm) bool {
        return eql(self.*, other.*);
    }
};

test "Combine Minterm" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    const allocator = arena.allocator();
    defer arena.deinit();
    const m1: Minterm = .{ .body = &.{ .set, .set, .unset, .x } };
    const m2: Minterm = .{ .body = &.{ .set, .unset, .unset, .x } };
    const expected_result: Minterm = .{ .body = &.{ .set, .x, .unset, .x } };

    try std.testing.expectEqualDeep(expected_result, m1.combine(m2, allocator));
    try std.testing.expectEqualDeep(expected_result, m2.combine(m1, allocator));

    const m3: Minterm = .{ .body = &.{ .unset, .set, .unset, .x } };
    const m4: Minterm = .{ .body = &.{ .set, .unset, .unset, .x } };

    try std.testing.expectEqual(CombineErrors.Failed, m3.combine(m4, allocator));
    try std.testing.expectEqual(CombineErrors.Failed, m4.combine(m3, allocator));
}

pub fn initialMinterms(tt: TruthTable, allocator: std.mem.Allocator) ![]Minterm {
    assert(math.isPowerOfTwo(tt.len));

    const minterm_count = blk: {
        var count: usize = 0;
        for (tt) |s| {
            if (s == .unset) continue;
            count += 1;
        }
        break :blk count;
    };

    assert(minterm_count > 0);

    const minterm_len: usize = math.log2(tt.len);

    var minterms = try allocator.alloc(Minterm, minterm_count);
    var i: usize = 0;
    for (tt, 0..) |s, k| {
        if (s == .unset) continue;
        const states = State.fromNumber(k, minterm_len);
        const body = try allocator.alloc(State, minterm_len);
        @memcpy(body, states[0..minterm_len]);
        minterms[i] = .{
            .body = body,
            .terms = .empty,
        };
        try minterms[i].terms.append(allocator, @intCast(k));
        i += 1;
    }
    return minterms;
}

const TruthTable = []const State;

const Bin = []Minterm;

pub fn sortIntoBins(minterms: []Minterm, allocator: std.mem.Allocator) ![]Bin {
    var scope = Perf.scope_fn(@src());
    defer scope.close();
    assert(minterms.len > 0);
    const len = minterms[0].body.len;
    for (minterms) |mt| {
        assert(mt.body.len == len);
    }

    var bins = try allocator.alloc(Bin, len + 1);
    var count: [64]u8 = @splat(0);
    for (minterms) |mt| count[mt.countState(.set)] += 1;

    for (count[0 .. len + 1], 0..) |c, i| {
        bins[i] = try allocator.alloc(Minterm, c);
    }

    for (minterms) |mt| {
        const minterm_count = mt.countState(.set);
        bins[minterm_count][count[minterm_count] - 1] = mt;
        count[minterm_count] -= 1;
    }

    return bins;
}

pub fn deduplicate(comptime T: type, slice_ptr: *[]T, eql: fn (T, T) bool) usize {
    var scope = Perf.scope_fn(@src());
    defer scope.close();
    if (slice_ptr.len == 0) return 0;
    var i: usize = 0;
    var count: usize = 0;
    while (i < slice_ptr.len) : (i += 1) {
        var j: usize = i + 1;
        while (j < slice_ptr.len) : (j += 1) {
            if (eql(slice_ptr.*[i], slice_ptr.*[j])) {
                const last = slice_ptr.len - 1;
                slice_ptr.*[j] = slice_ptr.*[last];
                slice_ptr.len -= 1;
                j -= 1;
                count += 1;
            }
        }
    }
    return count;
}

pub fn deduplicateBA(comptime T: type, ba: *std.ArrayListUnmanaged(T), eql: fn (T, T) bool) usize {
    if (ba.items.len == 0) return 0;
    var i: usize = 0;
    var count: usize = 0;
    while (i < ba.items.len) : (i += 1) {
        var j: usize = i + 1;
        while (j < ba.items.len) : (j += 1) {
            if (eql(ba.items[i], ba.items[j])) {
                _ = ba.swapRemove(j);
                j -= 1;
                count += 1;
            }
        }
    }
    return count;
}

const GenErrors = error{
    NoCombinationsFound,
    OutOfMemory,
};

pub fn genImplicants(
    bins: []Bin,
    prime_implicants: *std.ArrayListUnmanaged(Minterm),
    allocator: std.mem.Allocator,
) GenErrors![]Bin {
    var scope = Perf.scope_fn(@src());
    defer scope.close();
    defer {
        for (bins) |mts| {
            for (mts) |mt| {
                if (mt.combined == false) {
                    prime_implicants.append(allocator, mt) catch unreachable;
                }
            }
        }
    }

    var combinations: isize = 0;
    for (1..bins.len) |i| {
        for (bins[i]) |m| for (bins[i - 1]) |n| {
            const can_combine = m.canCombine(n);
            combinations += @intFromBool(can_combine);
        };
    }
    if (combinations == 0) return GenErrors.NoCombinationsFound;
    var implicants = try allocator.alloc(Minterm, @intCast(combinations));
    for (1..bins.len) |i| {
        for (bins[i]) |*m| for (bins[i - 1]) |*n| {
            const mt = m.combine(n, allocator) catch {
                continue;
            };
            implicants[@intCast(combinations - 1)] = mt;
            combinations -= 1;
        };
    }
    assert(combinations == 0);
    const bs = try sortIntoBins(implicants, allocator);
    for (bs) |*minterms| _ = deduplicate(Minterm, minterms, Minterm.eql);
    return bs;
}

pub fn findEssential(intial_terms: *std.ArrayListUnmanaged(usize), primes: *std.ArrayListUnmanaged(Minterm), essentials: *std.ArrayListUnmanaged(*Minterm), allocator: std.mem.Allocator) !std.AutoArrayHashMap(usize, std.ArrayListUnmanaged(*Minterm)) {
    var map: std.AutoArrayHashMap(usize, std.ArrayListUnmanaged(*Minterm)) = .init(allocator);
    for (intial_terms.items) |it| {
        try map.put(it, .empty);
    }
    for (primes.items) |*pi| {
        for (pi.terms.items) |t| {
            const value = map.getEntry(t);
            if (value) |v| {
                try v.value_ptr.append(allocator, pi);
            }
        }
    }
    brk: while (true) {
        var iter = map.iterator();
        while (iter.next()) |kv| {
            if (kv.value_ptr.items.len == 1) { //essential
                var mt = kv.value_ptr.items[0];
                if (mt.essential == true) continue;
                mt.essential = true;
                try essentials.append(allocator, mt);
                assert(map.swapRemove(kv.key_ptr.*));
                continue :brk;
            }
        } else {
            break :brk;
        }
    }

    return map;
}

pub var mintermsSymbolMap: std.AutoArrayHashMapUnmanaged(*Minterm, void) = undefined;

pub const Symbol = enum(u8) {
    initial = 'K',
    _,
    pub fn get(mt: *Minterm) Symbol {
        const id = mintermsSymbolMap.getIndex(mt).?;
        return @enumFromInt(id);
    }
    pub fn char(self: Symbol) u8 {
        return @intFromEnum(self) + Symbol.initial;
    }

    pub fn fromString(comptime str: []const u8) []const Symbol {
        comptime var symbols: []const Symbol = &.{};
        inline for (str) |c| {
            symbols = symbols ++ .{@as(Symbol, @enumFromInt(c))};
        }
        return symbols;
    }

    pub fn eql(self: Symbol, other: Symbol) bool {
        return self == other;
    }
};

pub const Term = struct {
    symbols: []const Symbol,
    pub fn format(self: Term, comptime fmt: []const u8, options: std.fmt.FormatOptions, writer: anytype) !void {
        _ = fmt;
        _ = options;
        writer.print("{s}", .{@as([]const u8, @ptrCast(self.symbols))}) catch {};
    }

    pub fn eql(self: Term, other: Term) bool {
        return mem.eql(Symbol, self.symbols, other.symbols);
    }
};

pub const BSum = struct {
    terms: []SumBitSet,
    pub fn format(self: BSum, comptime fmt: []const u8, options: std.fmt.FormatOptions, writer: anytype) !void {
        _ = fmt;
        _ = options;
        var count: usize = 0;
        try writer.print("(", .{});
        for (self.terms) |t| {
            if (count != 0) try writer.print("+", .{});
            for (0..t.size) |i| {
                if (t.get(i) == 1) {
                    try writer.print("{c}", .{@intFromEnum(Symbol.initial) + @as(u8, @intCast(i))});
                }
            }
            count += 1;
        }
        try writer.print(")", .{});
    }
    pub fn fromMinterms(minterms: []*Minterm, max_implicants: usize, allocator: std.mem.Allocator) !BSum {
        var scope = Perf.scope_fn(@src());
        defer scope.close();
        var bsum: BSum = undefined;

        assert(minterms.len > 0);
        assert(max_implicants > 0);
        bsum.terms = try allocator.alloc(SumBitSet, minterms.len);
        for (minterms, 0..) |mt, i| {
            const id = Symbol.get(mt);
            bsum.terms[i] = try .init(max_implicants, allocator);
            bsum.terms[i].set(@intFromEnum(id), 1);
        }
        return bsum;
    }

    pub fn merge(self: *BSum, allocator: std.mem.Allocator) !usize {
        var scope = Perf.scope_fn(@src());
        defer scope.close();
        var count: usize = 0;
        var arena: std.heap.ArenaAllocator = .init(allocator);
        defer arena.deinit();
        var temp: SumBitSet = try .init(self.terms[0].size, arena.allocator());
        var buckets: [][]*SumBitSet = try arena.allocator().alloc([]*SumBitSet, self.terms[0].size);
        var bin_count: []usize = try arena.allocator().alloc(usize, self.terms[0].size);
        @memset(bin_count, 0);
        for (self.terms) |t| {
            bin_count[t.ones] += 1;
        }
        for (bin_count, 0..) |bc, i| {
            buckets[i] = try arena.allocator().alloc(*SumBitSet, bc);
        }
        for (self.terms) |*t| {
            buckets[t.ones][bin_count[t.ones] - 1] = t;
            bin_count[t.ones] -= 1;
        }

        for (buckets[0 .. buckets.len - 1], buckets[1..buckets.len]) |b1, b2| {
            for (b1) |mn| if (mn.alive) for (b2) |mx| if (mx.alive) {
                SumBitSet.xorSIMD(mn.*, mx.*, &temp);
                if (temp.ones == 1) {
                    count += 1;
                    mx.alive = false;
                }
                temp.clear();
            };
        }

        assert(self.terms.len > 0);
        return count;
    }

    pub fn product(self: BSum, other: BSum, allocator: std.mem.Allocator) !BSum {
        var scope = Perf.scope_fn(@src());
        defer scope.close();
        assert(self.terms.len > 0);
        assert(other.terms.len > 0);
        const bit_set_len = self.terms[0].size;
        var self_alives: usize = 0;
        var other_alives: usize = 0;
        for (self.terms) |a| self_alives += @intFromBool(a.alive);
        for (other.terms) |a| other_alives += @intFromBool(a.alive);
        const product_len = self_alives * other_alives;
        const product_sum = try allocator.alloc(SumBitSet, product_len);
        for (product_sum) |*ps| {
            ps.* = try .init(bit_set_len, allocator);
        }
        var idx: usize = 0;
        for (self.terms) |st| if (st.alive) for (other.terms) |bt| if (bt.alive) {
            defer idx += 1;
            SumBitSet.orSIMD(st, bt, &product_sum[idx]);
        };
        return .{ .terms = product_sum };
    }

    pub fn minimalMinterms(self: BSum, allocator: std.mem.Allocator) ![]*Minterm {
        var scope = Perf.scope_fn(@src());
        defer scope.close();
        var current_minimun: usize = 1 << 63;
        var current_minimun_idx: usize = 0;
        for (self.terms, 0..) |t, i| if (t.alive) {
            var t_count: usize = 0;
            for (0..t.size) |s| {
                const bit = t.get(s);
                if (bit == 1) {
                    const mt = mintermsSymbolMap.keys()[s];
                    t_count += mt.countState(.set);
                    t_count += mt.countState(.unset);
                }
            }
            if (current_minimun > t_count) {
                current_minimun = t_count;
                current_minimun_idx = i;
            }
        };
        const len = self.terms[current_minimun_idx].ones;
        var minterms = try allocator.alloc(*Minterm, len);
        var idx: usize = 0;
        for (0..self.terms[current_minimun_idx].size) |s| {
            const bit = self.terms[current_minimun_idx].get(s);
            if (bit == 1) {
                const mt = mintermsSymbolMap.keys()[s];
                minterms[idx] = mt;
                idx += 1;
            }
        }
        return minterms;
    }
};

pub fn truthTableFromCsv(str: []const u8, allocator: std.mem.Allocator) !TruthTable {
    const array_len = str.len;
    if (!std.math.isPowerOfTwo(array_len)) return error.StringNotPowerOfTwo;
    var tt = try allocator.alloc(State, array_len);
    errdefer allocator.free(tt);
    for (str, 0..) |c, i| {
        tt[i] = switch (c) {
            '0' => .unset,
            '1' => .set,
            'x', 'X' => .x,
            else => return error.InvalidCharacter,
        };
    }
    return tt;
}

pub fn main() !void {
    var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    Perf.init();
    defer Perf.summary();
    const input = try std.process.argsAlloc(allocator);
    if (input.len != 2) {
        return error.InvalidArgumentCount;
    }
    const truth_table = try truthTableFromCsv(input[1], allocator);

    var initial_terms: std.ArrayListUnmanaged(usize) = .empty;

    var uncovered_initial_terms_idx: std.ArrayListUnmanaged(bool) = .empty;
    for (truth_table, 0..) |t, i| {
        if (t == .set) try initial_terms.append(allocator, i);
        try uncovered_initial_terms_idx.append(allocator, t == .set);
    }

    const minterms_from_tt = try initialMinterms(truth_table, allocator);
    var prime_implicants: std.ArrayListUnmanaged(Minterm) = .empty;
    var essentials: std.ArrayListUnmanaged(*Minterm) = .empty;

    //combine until it's not possible to combine any further.

    var bins = try sortIntoBins(minterms_from_tt, allocator);

    while (true) {
        bins = genImplicants(bins, &prime_implicants, allocator) catch |err| switch (err) {
            GenErrors.NoCombinationsFound => break,
            else => return err,
        };
    }

    mintermsSymbolMap = .empty;
    for (prime_implicants.items) |*it| {
        try mintermsSymbolMap.put(allocator, it, {});
    }

    var map = try findEssential(&initial_terms, &prime_implicants, &essentials, allocator);

    var iter = map.iterator();

    for (essentials.items) |mt| {
        for (mt.terms.items) |term| {
            uncovered_initial_terms_idx.items[term] = false;
        }
    }

    var last_sum: ?BSum = null;
    var mtms: std.ArrayListUnmanaged(*Minterm) = .empty;
    while (iter.next()) |it| {
        defer Perf.summary();
        defer mtms.clearRetainingCapacity();
        if (uncovered_initial_terms_idx.items[it.key_ptr.*]) {
            for (it.value_ptr.items) |mt| {
                if (!mt.essential) {
                    try mtms.append(allocator, mt);
                }
            }
        }
        const sum = if (mtms.items.len > 0) try BSum.fromMinterms(mtms.items, prime_implicants.items.len, allocator) else null;
        if (last_sum) |ls| {
            if (sum) |s| {
                last_sum = try ls.product(s, allocator);
                while (try last_sum.?.merge(allocator) > 0) {}
            }
        } else {
            last_sum = sum;
        }
    }
    const stdout = std.io.getStdOut().writer();
    for (essentials.items, 0..) |e, i| {
        try stdout.print("{s}(ess) {s} ", .{ try e.expression(allocator), if (i < essentials.items.len - 1) "+" else "" });
    }
    if (last_sum) |ls| {
        const minimal_minterms = try ls.minimalMinterms(allocator);
        if (minimal_minterms.len > 0) {
            try stdout.print("+ ", .{});
            for (minimal_minterms, 0..) |e, i| {
                try stdout.print("{s} {s} ", .{ try e.expression(allocator), if (i < minimal_minterms.len - 1) "+" else "" });
            }
        }
    }
}
