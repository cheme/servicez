//! Service forwarding to the SLH-DSA verifier and jam-render blobs.
//!
//! The service never decodes the jam-codec payload; it only forwards pointers
//! and lengths to the imported Zig service exports.

const std = @import("std");
const builtin = @import("builtin");
const servicez = @import("servicez");

const ExternMetadata = servicez.ExternMetadata;
const ReturnTy = servicez.ReturnTy;
const Reg = servicez.Reg;

/// Host-filled scratch memory. The host places the public key, signature,
/// jam-codec encoded data and signed wrapper here before calling the exports.
const scratch_len: usize = 64 * 1024;
var scratch: [scratch_len]u8 = undefined;

// Exposed functions of the two Zig service blobs.
const SlhDsaVerify = struct {
    pub const metadata_symbol: []const u8 = "slh_dsa_verify";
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

const JamRenderSignedExt = struct {
    pub const metadata_symbol: []const u8 = "jam_render_signed_ext";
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

fn unpackLenAndFormat(packed_value: u64) struct { msg_len: u32, format: u32 } {
    return .{
        .msg_len = @truncate(packed_value),
        .format = @truncate(packed_value >> 32),
    };
}

const ScratchPtr = struct {
    pub const metadata_symbol: []const u8 = "service_scratch_ptr";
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
    pub const metadata_symbol: []const u8 = "service_scratch_len";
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

const ServiceVerify = struct {
    pub const metadata_symbol: []const u8 = "service_verify";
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
        _ = .{ a4, a5 };
        const verified: u32 = @truncate(SlhDsaVerify.trampoline(a0, a1, a2, a3, 0, 0));
        return verified;
    }
};

const ServiceRenderSigned = struct {
    pub const metadata_symbol: []const u8 = "service_render_signed";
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
        _ = .{ a3, a4, a5 };
        const status: u32 = @truncate(JamRenderSignedExt.trampoline(a0, a1, a2, 0, 0, 0));
        return status;
    }
};

const ServiceVerifyAndRender = struct {
    pub const metadata_symbol: []const u8 = "service_verify_and_render";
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

    /// a0..a2 = pk/sig/msg pointers, a3 = msg_len in low 32 bits and format in
    /// high 32 bits, a4 = signed pointer, a5 = signed length.
    pub fn trampoline(
        a0: Reg,
        a1: Reg,
        a2: Reg,
        a3: Reg,
        a4: Reg,
        a5: Reg,
    ) callconv(.c) ReturnTy {
        const unpacked = unpackLenAndFormat(@intCast(a3));
        const verified: u32 = @truncate(SlhDsaVerify.trampoline(a0, a1, a2, @intCast(unpacked.msg_len), 0, 0));
        if (verified != 1) {
            return 0x100 | (verified & 0xff);
        }
        const status: u32 = @truncate(JamRenderSignedExt.trampoline(a4, a5, @intCast(unpacked.format), 0, 0, 0));
        return status;
    }
};

const exports: []const servicez.ExportDef = &.{
    .{ .T = ScratchPtr, .name = "service_scratch_ptr" },
    .{ .T = ScratchLen, .name = "service_scratch_len" },
    .{ .T = ServiceVerify, .name = "service_verify" },
    .{ .T = ServiceRenderSigned, .name = "service_render_signed" },
    .{ .T = ServiceVerifyAndRender, .name = "service_verify_and_render" },
};

const imports: []const servicez.ExportDef = &.{
    .{ .T = SlhDsaVerify, .name = "slh_dsa_verify" },
    .{ .T = JamRenderSignedExt, .name = "jam_render_signed_ext" },
};

comptime {
    asm (servicez.metaExports(exports));
    asm (servicez.metaImports2(imports));
    if (!builtin.is_test) {
        servicez.exportExports(exports);
        servicez.exportImports(imports);
    }
}

test "unpack message length and format" {
    const unpacked = unpackLenAndFormat((@as(u64, 1) << 32) | 1234);
    try std.testing.expectEqual(@as(u32, 1234), unpacked.msg_len);
    try std.testing.expectEqual(@as(u32, 1), unpacked.format);

    const toml = unpackLenAndFormat(42);
    try std.testing.expectEqual(@as(u32, 42), toml.msg_len);
    try std.testing.expectEqual(@as(u32, 0), toml.format);
}
