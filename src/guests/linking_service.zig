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

const ExternMetadata = servicez.ExternMetadata;
const ReturnTy = servicez.ReturnTy;
const Reg = servicez.Reg;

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

const HostRegisterPvm = struct {
    pub const metadata_symbol: []const u8 = "host_linking_register_pvm";
    pub const metadata_enc = servicez.externMetadataEnc(metadata);
    const metadata = ExternMetadata{
        .version = 1,
        .flags = 0,
        .symbol = metadata_symbol,
        .input_regs = 3,
        .output_regs = 1,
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
        return asm volatile (".insn r 0xb, 0, 0, zero, zero, zero\n\n.8byte " ++ metadata_symbol ++ "_METADATA\n\n"
            : [ret] "={A0}" (-> ReturnTy),
            : [a0] "{A0}" (a0),
              [a1] "{A1}" (a1),
              [a2] "{A2}" (a2),
              [a3] "{A3}" (a3),
              [a4] "{A4}" (a4),
              [a5] "{A5}" (a5),
            : .{ .t0 = true, .t1 = true, .t2 = true, .a1 = true, .a2 = true, .a3 = true, .a4 = true, .a5 = true });
    }
};

const HostGetFunctionPointer = struct {
    pub const metadata_symbol: []const u8 = "host_linking_get_function_pointer";
    pub const metadata_enc = servicez.externMetadataEnc(metadata);
    const metadata = ExternMetadata{
        .version = 1,
        .flags = 0,
        .symbol = metadata_symbol,
        .input_regs = 4,
        .output_regs = 1,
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
        return asm volatile (".insn r 0xb, 0, 0, zero, zero, zero\n\n.8byte " ++ metadata_symbol ++ "_METADATA\n\n"
            : [ret] "={A0}" (-> ReturnTy),
            : [a0] "{A0}" (a0),
              [a1] "{A1}" (a1),
              [a2] "{A2}" (a2),
              [a3] "{A3}" (a3),
              [a4] "{A4}" (a4),
              [a5] "{A5}" (a5),
            : .{ .t0 = true, .t1 = true, .t2 = true, .a1 = true, .a2 = true, .a3 = true, .a4 = true, .a5 = true });
    }
};

const HostStoreRoot = struct {
    pub const metadata_symbol: []const u8 = "host_linking_store_root";
    pub const metadata_enc = servicez.externMetadataEnc(metadata);
    const metadata = ExternMetadata{
        .version = 1,
        .flags = 0,
        .symbol = metadata_symbol,
        .input_regs = 1,
        .output_regs = 1,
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
        return asm volatile (".insn r 0xb, 0, 0, zero, zero, zero\n\n.8byte " ++ metadata_symbol ++ "_METADATA\n\n"
            : [ret] "={A0}" (-> ReturnTy),
            : [a0] "{A0}" (a0),
              [a1] "{A1}" (a1),
              [a2] "{A2}" (a2),
              [a3] "{A3}" (a3),
              [a4] "{A4}" (a4),
              [a5] "{A5}" (a5),
            : .{ .t0 = true, .t1 = true, .t2 = true, .a1 = true, .a2 = true, .a3 = true, .a4 = true, .a5 = true });
    }
};

const HostGetStoredRoot = struct {
    pub const metadata_symbol: []const u8 = "host_linking_get_stored_root";
    pub const metadata_enc = servicez.externMetadataEnc(metadata);
    const metadata = ExternMetadata{
        .version = 1,
        .flags = 0,
        .symbol = metadata_symbol,
        .input_regs = 1,
        .output_regs = 1,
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
        return asm volatile (".insn r 0xb, 0, 0, zero, zero, zero\n\n.8byte " ++ metadata_symbol ++ "_METADATA\n\n"
            : [ret] "={A0}" (-> ReturnTy),
            : [a0] "{A0}" (a0),
              [a1] "{A1}" (a1),
              [a2] "{A2}" (a2),
              [a3] "{A3}" (a3),
              [a4] "{A4}" (a4),
              [a5] "{A5}" (a5),
            : .{ .t0 = true, .t1 = true, .t2 = true, .a1 = true, .a2 = true, .a3 = true, .a4 = true, .a5 = true });
    }
};

fn sliceFromAddr(comptime T: type, addr: u32, len: u32) []const T {
    if (len == 0) return &.{};
    const ptr: [*]const T = @ptrFromInt(@as(usize, addr));
    return ptr[0..len];
}

fn packResult(status: u32, pointer: u32) u64 {
    return (@as(u64, status) << 32) | @as(u64, pointer);
}

const ScratchPtr = struct {
    pub const metadata_symbol: []const u8 = "linking_scratch_ptr";
    pub const metadata_enc = servicez.externMetadataEnc(metadata);
    const metadata = ExternMetadata{
        .version = 1,
        .flags = 0,
        .symbol = metadata_symbol,
        .input_regs = 0,
        .output_regs = 1,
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
        return @truncate(@intFromPtr(&scratch));
    }
};

const ScratchLen = struct {
    pub const metadata_symbol: []const u8 = "linking_scratch_len";
    pub const metadata_enc = servicez.externMetadataEnc(metadata);
    const metadata = ExternMetadata{
        .version = 1,
        .flags = 0,
        .symbol = metadata_symbol,
        .input_regs = 0,
        .output_regs = 1,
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
        return @intCast(scratch_len);
    }
};

const RegisterPvm = struct {
    pub const metadata_symbol: []const u8 = "linking_register_pvm";
    pub const metadata_enc = servicez.externMetadataEnc(metadata);
    const metadata = ExternMetadata{
        .version = 1,
        .flags = 0,
        .symbol = metadata_symbol,
        .input_regs = 3,
        .output_regs = 1,
        .index = null,
        .extras = &.{},
    };

    /// a0 = blob name pointer, a1 = blob name length, a2 = out pointer where
    /// the host writes the new store root (32 bytes).
    pub fn trampoline(
        a0: Reg,
        a1: Reg,
        a2: Reg,
        a3: Reg,
        a4: Reg,
        a5: Reg,
    ) callconv(.c) ReturnTy {
        _ = .{ a3, a4, a5 };
        const status: u32 = @truncate(HostRegisterPvm.trampoline(a0, a1, a2, 0, 0, 0));
        return status;
    }
};

const GetFunctionPointer = struct {
    pub const metadata_symbol: []const u8 = "linking_get_function_pointer";
    pub const metadata_enc = servicez.externMetadataEnc(metadata);
    const metadata = ExternMetadata{
        .version = 1,
        .flags = 0,
        .symbol = metadata_symbol,
        .input_regs = 6,
        .output_regs = 1,
        .index = null,
        .extras = &.{},
    };

    /// Refine path. a0 = blob name pointer, a1 = blob name length,
    /// a2 = function name pointer, a3 = function name length,
    /// a4 = root+proof bundle pointer (32-byte passed store root followed by
    /// the 512-byte proof), a5 = bundle length (must be 544).
    pub fn trampoline(
        a0: Reg,
        a1: Reg,
        a2: Reg,
        a3: Reg,
        a4: Reg,
        a5: Reg,
    ) callconv(.c) ReturnTy {
        const bundle_len: usize = @intCast(a5);
        if (bundle_len != proof_bundle_len) {
            return packResult(STATUS_INVALID_PROOF_BUNDLE, 0);
        }

        const bundle = sliceFromAddr(u8, @intCast(a4), @intCast(a5));
        var root: store.Hash = undefined;
        @memcpy(root[0..], bundle[0..32]);
        const proof = store.Proof.decode(bundle[32..]) orelse {
            return packResult(STATUS_INVALID_PROOF_BUNDLE, 0);
        };

        const pvm_name = sliceFromAddr(u8, @intCast(a0), @intCast(a1));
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

        const packed_value: u64 = @truncate(HostGetFunctionPointer.trampoline(a0, a1, a2, a3, 0, 0));
        return packed_value;
    }
};

// TODO @cheme see rust version comments
const Accumulate = struct {
    pub const metadata_symbol: []const u8 = "linking_accumulate";
    pub const metadata_enc = servicez.externMetadataEnc(metadata);
    const metadata = ExternMetadata{
        .version = 1,
        .flags = 0,
        .symbol = metadata_symbol,
        .input_regs = 1,
        .output_regs = 1,
        .index = null,
        .extras = &.{},
    };

    /// Accumulate path. a0 = pointer to the new root returned by registration.
    /// Stores the new root through the host, reads the host-managed stored
    /// root, and errors if it differs from the root used to check the proof in
    /// the prior refine call. Returns 0 on success, 1 on root mismatch,
    /// 2 if there is no recorded refine root, 3 on a host error.
    pub fn trampoline(
        a0: Reg,
        a1: Reg,
        a2: Reg,
        a3: Reg,
        a4: Reg,
        a5: Reg,
    ) callconv(.c) ReturnTy {
        _ = .{ a1, a2, a3, a4, a5 };

        const store_status: u32 = @truncate(HostStoreRoot.trampoline(a0, 0, 0, 0, 0, 0));
        if (store_status != STATUS_OK) return 3;

        const stored_ptr: Reg = @intCast(@intFromPtr(&stored_root_buf));
        const get_status: u32 = @truncate(HostGetStoredRoot.trampoline(stored_ptr, 0, 0, 0, 0, 0));
        if (get_status != STATUS_OK) return 3;

        if (!refine_root_set) return 2;

        if (!std.mem.eql(u8, stored_root_buf[0..], refine_root[0..])) return 1;

        return 0;
    }
};

const exports: []const servicez.ExportDef = &.{
    .{ .T = ScratchPtr, .name = "linking_scratch_ptr" },
    .{ .T = ScratchLen, .name = "linking_scratch_len" },
    .{ .T = RegisterPvm, .name = "linking_register_pvm" },
    .{ .T = GetFunctionPointer, .name = "linking_get_function_pointer" },
    .{ .T = Accumulate, .name = "linking_accumulate" },
};

const imports: []const servicez.ExportDef = &.{
    .{ .T = HostRegisterPvm, .name = "host_linking_register_pvm" },
    .{ .T = HostGetFunctionPointer, .name = "host_linking_get_function_pointer" },
    .{ .T = HostStoreRoot, .name = "host_linking_store_root" },
    .{ .T = HostGetStoredRoot, .name = "host_linking_get_stored_root" },
};

comptime {
    asm (servicez.metaExports(exports));
    asm (servicez.metaImports2(imports));
    if (!builtin.is_test) {
        servicez.exportExports(exports);
        servicez.exportImports(imports);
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
