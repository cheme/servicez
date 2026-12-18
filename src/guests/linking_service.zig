//! Linking service: exposes PVM dependency registration and trampoline
//! pointer lookup through host functions defined by the Rust host examples.
//!
//! The service itself keeps no registry. Both operations forward to host
//! imports:
//! - `host_linking_register_pvm(name_ptr, name_len)` registers a PVM blob
//!   dependency by name and returns 0 on success.
//! - `host_linking_get_function_pointer(pvm_ptr, pvm_len, func_ptr, func_len)`
//!   returns a packed u64: status in the high 32 bits (0 = ok,
//!   1 = pvm not registered, 2 = function not found) and the trampoline
//!   program counter in the low 32 bits. The host only returns a pointer when
//!   the PVM blob name was registered first.

const std = @import("std");
const builtin = @import("builtin");
const servicez = @import("servicez");

const ExternMetadata = servicez.ExternMetadata;
const ReturnTy = servicez.ReturnTy;
const Reg = servicez.Reg;

/// Host-filled scratch memory for the blob and function names.
const scratch_len: usize = 4096;
var scratch: [scratch_len]u8 = undefined;

const HostRegisterPvm = struct {
    pub const metadata_symbol: []const u8 = "host_linking_register_pvm";
    pub const metadata_enc = servicez.externMetadataEnc(metadata);
    const metadata = ExternMetadata{
        .version = 1,
        .flags = 0,
        .symbol = metadata_symbol,
        .input_regs = 2,
        .output_regs = 1,
        .index = null,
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
        .input_regs = 2,
        .output_regs = 1,
        .index = null,
    };

    /// a0 = blob name pointer, a1 = blob name length.
    pub fn trampoline(
        a0: Reg,
        a1: Reg,
        a2: Reg,
        a3: Reg,
        a4: Reg,
        a5: Reg,
    ) callconv(.c) ReturnTy {
        _ = .{ a2, a3, a4, a5 };
        const status: u32 = @truncate(HostRegisterPvm.trampoline(a0, a1, 0, 0, 0, 0));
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
        .input_regs = 4,
        .output_regs = 1,
        .index = null,
    };

    /// a0 = blob name pointer, a1 = blob name length, a2 = function name
    /// pointer, a3 = function name length. Returns a packed u64: status in the
    /// high 32 bits and the trampoline program counter in the low 32 bits.
    pub fn trampoline(
        a0: Reg,
        a1: Reg,
        a2: Reg,
        a3: Reg,
        a4: Reg,
        a5: Reg,
    ) callconv(.c) ReturnTy {
        _ = .{ a4, a5 };
        const packed_value: u64 = @truncate(HostGetFunctionPointer.trampoline(a0, a1, a2, a3, 0, 0));
        return packed_value;
    }
};

const exports: []const servicez.ExportDef = &.{
    .{ .T = ScratchPtr, .name = "linking_scratch_ptr" },
    .{ .T = ScratchLen, .name = "linking_scratch_len" },
    .{ .T = RegisterPvm, .name = "linking_register_pvm" },
    .{ .T = GetFunctionPointer, .name = "linking_get_function_pointer" },
};

const imports: []const servicez.ExportDef = &.{
    .{ .T = HostRegisterPvm, .name = "host_linking_register_pvm" },
    .{ .T = HostGetFunctionPointer, .name = "host_linking_get_function_pointer" },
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
    const packed_value: u64 = (@as(u64, 1) << 32) | 0x1234;
    const status: u32 = @truncate(packed_value >> 32);
    const pointer: u32 = @truncate(packed_value);
    try std.testing.expectEqual(@as(u32, 1), status);
    try std.testing.expectEqual(@as(u32, 0x1234), pointer);
}
