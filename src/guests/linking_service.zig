//! Linking service: exposes PVM dependency registration, trampoline pointer
//! lookup and accumulation root management through host functions defined by
//! the Rust host examples.
//!
//! The host maintains a merkle-proven external store (port of the `jam_public`
//! tutorial state store, see `src/example/store.zig` and the Rust host `store.rs`).
//! Operations:
//! - `linking_register_pvm(name_ptr, name_len, out_root_ptr)` registers a PVM
//!   blob dependency by name. The host updates the store with the blob hash
//!   and writes the new store root to `out_root_ptr` (32 bytes).
//! - `linking_get_function_pointer(pvm_ptr, pvm_len, func_ptr, func_len,
//!   bundle_ptr, bundle_len)` is the refine path. `bundle` is the passed store
//!   root (32 bytes) followed by a proof (512 bytes) that the PVM blob is in
//!   the store. The service checks the proof against the passed root with
//!   `example/store.zig`, remembers that root as the refine root, then resolves
//!   the function pointer through the host. The host only returns a pointer
//!   when the PVM blob name was registered first.
//! - `linking_accumulate(new_root_ptr)` is the accumulate path. It stores the
//!   new root returned by registration through a host function, reads the
//!   host-managed stored root, and errors if it differs from the root used to
//!   check the proof in the prior refine call.
//!
//! `linking_get_function_pointer` returns a packed u64: status in the high 32
//! bits (0 = ok, 1 = pvm not registered, 2 = function not found, 3 = invalid
//! proof, 4 = invalid proof bundle) and the trampoline program counter in the
//! low 32 bits.

const std = @import("std");
const builtin = @import("builtin");
const servicez = @import("servicez");
const store = @import("example_store");

// TODO @cheme use a proper enum...
pub const STATUS_OK: u32 = 0;
pub const STATUS_NOT_REGISTERED: u32 = 1;
pub const STATUS_FUNCTION_NOT_FOUND: u32 = 2;
pub const STATUS_INVALID_PROOF: u32 = 3;
pub const STATUS_INVALID_PROOF_BUNDLE: u32 = 4;

/// Size of the passed root + proof bundle for `linking_get_function_pointer`.
pub const proof_bundle_len: usize = 32 + store.proof_size;

/// Host-filled scratch memory for names, roots and proof bundles.
const scratch_len: usize = 8192;
var scratch: [scratch_len]u8 = undefined;

/// Root used to check the proof in the prior refine call, and whether a
/// refine call has recorded one.
var refine_root: store.Hash = store.EMPTY_HASH;
var refine_root_set: bool = false;

/// Host-filled output for the stored root during accumulate.
var stored_root_buf: store.Hash = store.EMPTY_HASH;

const HostRegisterPvm = servicez.Import("host_linking_register_pvm", fn ([]const u8, u32) u32);
const HostGetFunctionPointer = servicez.Import("host_linking_get_function_pointer", fn ([]const u8, []const u8) u64);
const HostStoreRoot = servicez.Import("host_linking_store_root", fn (u32) u32);
const HostGetStoredRoot = servicez.Import("host_linking_get_stored_root", fn (u32) u32);

fn packResult(status: u32, pointer: u32) u64 {
    return (@as(u64, status) << 32) | @as(u64, pointer);
}

fn scratchPtr() u32 {
    return @truncate(@intFromPtr(&scratch));
}

fn scratchLen() u32 {
    return @intCast(scratch_len);
}

/// Registers a PVM blob dependency by name. `out_root_ptr` points to 32
/// bytes where the host writes the new store root.
fn registerPvm(name: []const u8, out_root_ptr: u32) u32 {
    return HostRegisterPvm.trampoline(name, out_root_ptr);
}

/// Refine path. `bundle` is the passed store root (32 bytes) followed by a
/// proof (512 bytes) that the PVM blob is in the store.
fn getFunctionPointer(pvm_name: []const u8, func_name: []const u8, bundle: []const u8) u64 {
    if (bundle.len != proof_bundle_len) {
        return packResult(STATUS_INVALID_PROOF_BUNDLE, 0);
    }

    var root: store.Hash = undefined;
    @memcpy(root[0..], bundle[0..32]);
    const proof = store.Proof.decode(bundle[32..]) orelse {
        return packResult(STATUS_INVALID_PROOF_BUNDLE, 0);
    };

    // Function pointer access asserts the blob was registered by checking
    // the proof of existence attached during refine against the passed
    // store root. TODO: this should be done by another function in the
    // future so a function pointer access does not pay this heavy proof
    // cost on every call.
    if (!store.verifyProof(root, pvm_name, proof)) {
        return packResult(STATUS_INVALID_PROOF, 0);
    }

    refine_root = root;
    refine_root_set = true;

    return HostGetFunctionPointer.trampoline(pvm_name, func_name);
}

/// Accumulate path. `new_root_ptr` points to the new root returned by
/// registration. Stores the new root through the host, reads the host-managed
/// stored root, and errors if it differs from the root used to check the
/// proof in the prior refine call. Returns 0 on success, 1 on root mismatch,
/// 2 if there is no recorded refine root, 3 on a host error.
// TODO @cheme see rust version comments
fn accumulate(new_root_ptr: u32) u32 {
    const store_status = HostStoreRoot.trampoline(new_root_ptr);
    if (store_status != STATUS_OK) return 3;

    const stored_ptr: u32 = @intCast(@intFromPtr(&stored_root_buf));
    const get_status = HostGetStoredRoot.trampoline(stored_ptr);
    if (get_status != STATUS_OK) return 3;

    if (!refine_root_set) return 2;

    if (!std.mem.eql(u8, stored_root_buf[0..], refine_root[0..])) return 1;

    return 0;
}

const ScratchPtr = servicez.Export("linking_scratch_ptr", &scratchPtr);
const ScratchLen = servicez.Export("linking_scratch_len", &scratchLen);
const RegisterPvm = servicez.Export("linking_register_pvm", &registerPvm);
const GetFunctionPointer = servicez.Export("linking_get_function_pointer", &getFunctionPointer);
const Accumulate = servicez.Export("linking_accumulate", &accumulate);

comptime {
    if (!builtin.is_test) {
        servicez.Declarations(&.{
            ScratchPtr,
            ScratchLen,
            RegisterPvm,
            GetFunctionPointer,
            Accumulate,
            HostRegisterPvm,
            HostGetFunctionPointer,
            HostStoreRoot,
            HostGetStoredRoot,
        });
    }
}

test "packed pointer result keeps status and pointer separate" {
    const packed_value = packResult(STATUS_NOT_REGISTERED, 0x1234);
    const status: u32 = @truncate(packed_value >> 32);
    const pointer: u32 = @truncate(packed_value);
    try std.testing.expectEqual(STATUS_NOT_REGISTERED, status);
    try std.testing.expectEqual(@as(u32, 0x1234), pointer);
    try std.testing.expectEqual(@as(usize, 544), proof_bundle_len);
}
