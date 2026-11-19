//! implemnet prime example service in zig

const std = @import("std");

const primes_per_core = 10_000;
const CorePrimes = struct {
    nb: std.math.IntFittingRange(0, primes_per_core),
    vals: [primes_per_core]u64,
};

// TODO use alloc then comptime it??
const buff_len = 200;

/// Computes all prime numbers in the range `[start, end)` using a prime sieve.
pub fn primesInRange(start_i: u64, end: u64) CorePrimes {
    std.debug.assert(end <= start_i + primes_per_core);
    var result: CorePrimes = .{ .nb = 0, .vals = undefined };
    if (end <= 2 or start_i >= end) return result;
    const start = @max(start_i, 2); // likely not an actual optim (rather save the instruction)
    const limit = std.math.sqrt(end) + 1;

    // Simple sieve to find small primes up to sqrt(end)
    // TODO this means end need to be comptime or that this is damn bad unbounded mem algo (guess second one...).
    // TODO will need alloc...
    // TODO should be comptime sieve
    // TODO check algo may be able to limit depending on primes per core.
    //var is_prime_small_v: [limit + 1]bool = @splat(true);
    var is_prime_small_v: [buff_len]bool = @splat(true);
    is_prime_small_v[0] = false;
    if (limit >= 1) {
        is_prime_small_v[1] = false;
    }
    // pretty heavy compute, running this in all core is wrong,
    // in zig it should be comptime, but we have no static bound, yet could calc it lazilly
    // and store in preimages lazilly through other process.
    for (2..@as(usize, limit) + 1) |i| {
        if (is_prime_small_v[i]) {
            var j = i * i;
            while (j <= @as(usize, limit)) {
                j += i;
                is_prime_small_v[j] = false;
            }
        }
    }

    const is_prime_small = is_prime_small_v;
    // TODO better size limit or alloc , quite likely is_prime_small is just useless memory use here
    //var small_primes: [limit]u64 = undefined;
    var small_primes: [buff_len]u64 = undefined;
    var nb_small_primes: usize = 0;
    for (0..limit) |i| {
        if (is_prime_small[i]) {
            small_primes[nb_small_primes] = i;
            nb_small_primes += 1;
        }
    }

    // Segmented sieve for [start, end)
    const seg_len = @as(usize, end - start);
    // again instantiating makes little sense here.
    //var is_prime_seg: [seg_len]bool = @splat(true);
    var is_prime_seg: [buff_len]bool = @splat(true);

    for (0..nb_small_primes) |i| {
        const p = small_primes[i];
        const first = if (p * p >= start)
            @as(usize, p * p - start)
        else if (start % p == 0) 0 else @as(usize, p - (start % p));

        var j = first;
        while (j < seg_len) {
            const val = start + @as(u64, j);
            if (val != p) {
                is_prime_seg[j] = false;
            }
            j += p;
        }
    }

    for (0..seg_len) |i| {
        if (is_prime_seg[i]) {
            result.vals[@as(usize, result.nb)] = start + i;
            result.nb += 1;
        }
    }
    return result;
}

pub const tests = struct {
    test "check_primes" {
        const ranges = .{
            .{ 0, 200, 46 },
            .{ 10, 200, 42 },
            .{ 50, 200, 31 },
            .{ 100, 200, 21 },
            .{ 150, 200, 11 },
        };
        inline for (ranges) |r| {
            const start, const end, const nb = r;
            const firts = primesInRange(start, end);
            std.debug.print("\n{any}\n", .{firts.vals[0..firts.nb]});
            try std.testing.expectEqual(nb, firts.nb);
        }
        std.debug.assert(false);
    }
};
