//! implemnet prime example service in zig
const ExportOptions = @import("std").builtin.ExportOptions;
const ExternOptions = @import("std").builtin.ExternOptions;
const std = @import("std");
const Allocator = std.mem.Allocator;
const ArrayListUnmanaged = std.ArrayListUnmanaged;
const builtin = @import("builtin");

const servicez = @import("servicez");
const mod_scale = servicez.scale;
const ExternMetadata = servicez.ExternMetadata;
const utils = servicez.utils;
const mod_jam = servicez.jam;
const AuthParams = mod_jam.AuthParams;
const BoundedArray = utils.BoundedArray;
const typeApply = mod_scale.typeApply;
const ReturnTy = servicez.ReturnTy;
const Reg = servicez.Reg;
const CoreIndex = mod_jam.CoreIndex;
const ServiceId = mod_jam.ServiceId;
const WorkPayload = mod_jam.WorkPayload;
const WorkPackageHash = mod_jam.WorkPackageHash;
const WorkOutput = mod_jam.WorkOutput;
const Slot = mod_jam.Slot;
const Hash = mod_jam.Hash;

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

const RefineExt = struct {
    pub const metadata_symbol: []const u8 = "refine_ext";
    pub const metadata_enc = servicez.externMetadataEnc(metadata);
    const metadata = ExternMetadata{
        .version = 1,
        .flags = 0,
        .symbol = metadata_symbol,
        .input_regs = 2,
        .output_regs = 2,
        .index = null,
        .extras = &.{},
    };

    pub fn trampoline(
        a0: Reg,
        a1: Reg,
        a2: Reg,
        a3: Reg,
        a4: Reg,
        a5: Reg,
    ) callconv(.c) ReturnTy {
        _ = .{ a0, a1, a2, a3, a4, a5 };
        return 0;
    }
};

const AccumulateExt = struct {
    pub const metadata_symbol: []const u8 = "accumulate_ext";
    pub const metadata_enc = servicez.externMetadataEnc(metadata);
    const metadata = ExternMetadata{
        .version = 1,
        .flags = 0,
        .symbol = metadata_symbol,
        .input_regs = 2,
        .output_regs = 2,
        .index = null,
        .extras = &.{},
    };

    pub fn trampoline(
        a0: Reg,
        a1: Reg,
        a2: Reg,
        a3: Reg,
        a4: Reg,
        a5: Reg,
    ) callconv(.c) ReturnTy {
        _ = .{ a0, a1, a2, a3, a4, a5 };
        return 0;
    }
};

fn refine(
    _core_index: CoreIndex,
    _item_index: usize,
    _service_id: ServiceId,
    _payload: WorkPayload,
    _package_hash: WorkPackageHash,
) WorkOutput {
    _ = _core_index;
    _ = _item_index;
    _ = _service_id;
    _ = _package_hash;
    _ = _payload;
    //        let last_max =
    //            if payload.is_empty() { 0u64 } else { u64::decode(&mut &payload[..]).unwrap_or(0) };
    //        let range_start = last_max + core_index as u64 * PRIMES_PER_CORE as u64;
    //        let range_end = range_start + PRIMES_PER_CORE as u64;
    //        let primes = primes_in_range(range_start, range_end);
    //        info!("prime: Found {} primes in range [{range_start}, {range_end})", primes.len());
    //        primes.encode().into()
}

fn accumulate(_slot: Slot, _id: ServiceId, _item_count: usize) ?Hash {
    _ = _slot;
    _ = _id;
    _ = _item_count;
    //        const MAX_PRIME_KEY: &[u8] = b"max";
    //        const TOTAL_PRIMES_KEY: &[u8] = b"total";
    //
    //        let mut max_prime = accumulate::get_storage(MAX_PRIME_KEY)
    //            .map(|data| u64::decode(&mut &data[..]).expect("Failed to decode max prime"))
    //            .unwrap_or(0);
    //        let mut total_primes = accumulate::get_storage(TOTAL_PRIMES_KEY)
    //            .map(|data| u64::decode(&mut &data[..]).expect("Failed to decode total primes"))
    //            .unwrap_or(0);
    //
    //        for i in 0..item_count {
    //            if let Some(AccumulateItem::WorkItem(w)) = accumulate::accumulate_item(i) {
    //                let segment = w.result.expect("Prime sieve refinement failed").0;
    //                let primes: Vec<u64> =
    //                    Vec::decode(&mut &segment[..]).expect("Prime sieve refinement failed");
    //                max_prime = max_prime.max(*primes.last().expect("No primes found"));
    //                total_primes += primes.len() as u64;
    //                accumulate::set_storage(&i.to_le_bytes(), &segment).expect("Failed to set storage");
    //            }
    //        }
    //        accumulate::set_storage(MAX_PRIME_KEY, &max_prime.encode()).expect("Failed to set storage");
    //        accumulate::set_storage(TOTAL_PRIMES_KEY, &total_primes.encode())
    //            .expect("Failed to set storage");
    //        info!("prime: Accumulated {} primes, max prime is {}", total_primes, max_prime);
    //        None
}

//        #[polkavm_derive::polkavm_export]
//        extern "C" fn refine_ext(ptr: u32, size: u32) -> (u64, u64) {
//            $crate::startup::load_protocol_parameters();
//            let $crate::jam_types::RefineParams {
//                core_index,
//                item_index,
//                service_id,
//                payload,
//                package_hash,
//            } = $crate::mem::decode_buf(ptr, size);
//            let result = <$service_impl as $crate::Service>::refine(
//                core_index,
//                item_index as _,
//                service_id,
//                payload,
//                package_hash,
//            );
//            let result = result.leak();
//            (result.as_ptr() as u64, result.len() as u64)
//        }
//        #[polkavm_derive::polkavm_export]
//        extern "C" fn accumulate_ext(ptr: u32, size: u32) -> (u64, u64) {
//            $crate::startup::load_protocol_parameters();
//            let $crate::jam_types::AccumulateParams { slot, service_id, item_count } =
//                $crate::mem::decode_buf(ptr, size);
//            let maybe_hash =
//                <$service_impl as $crate::Service>::accumulate(slot, service_id, item_count as _);
//            if let Some(hash) = maybe_hash {
//                let hash = ::alloc::boxed::Box::leak(::alloc::boxed::Box::new(hash));
//                (hash.as_ptr() as u64, hash.len() as u64)
//            } else {
//                (0, 0)
//            }
//        }
//    };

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
    //std.debug.assert(false);
}

const exports: []const servicez.ExportDef = &.{
    .{ .T = RefineExt, .name = "refine_ext" },
    .{ .T = AccumulateExt, .name = "accumulate_ext" },
};

comptime {
    asm (servicez.metaExports(exports));
    if (!builtin.is_test) {
        servicez.exportExports(exports);
    }
}
