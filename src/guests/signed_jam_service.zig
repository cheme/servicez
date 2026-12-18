//! Service forwarding to the SLH-DSA verifier and jam-render blobs.
//!
//! The service never decodes the jam-codec payload; it only forwards pointers
//! and lengths to the imported Zig service exports.

const std = @import("std");
const builtin = @import("builtin");
const servicez = @import("servicez");

const ReturnTy = servicez.ReturnTy;
const Reg = servicez.Reg;

/// Host-filled scratch memory. The host places the public key, signature,
/// jam-codec encoded data and signed wrapper here before calling the exports.
const scratch_len: usize = 64 * 1024;
var scratch: [scratch_len]u8 = undefined;

// Exposed functions of the two Zig service blobs.
const SlhDsaVerify = servicez.Import("slh_dsa_verify", 4, 1);
const JamRenderSignedExt = servicez.Import("jam_render_signed_ext", 3, 1);

fn unpackLenAndFormat(packed_value: u64) struct { msg_len: u32, format: u32 } {
    return .{
        .msg_len = @truncate(packed_value),
        .format = @truncate(packed_value >> 32),
    };
}

fn scratchPtr(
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

fn scratchLen(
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

fn serviceVerify(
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

fn serviceRenderSigned(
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

/// a0..a2 = pk/sig/msg pointers, a3 = msg_len in low 32 bits and format in
/// high 32 bits, a4 = signed pointer, a5 = signed length.
fn serviceVerifyAndRender(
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

const ScratchPtr = servicez.Export("service_scratch_ptr", 0, 1, &scratchPtr);
const ScratchLen = servicez.Export("service_scratch_len", 0, 1, &scratchLen);
const ServiceVerify = servicez.Export("service_verify", 4, 1, &serviceVerify);
const ServiceRenderSigned = servicez.Export("service_render_signed", 3, 1, &serviceRenderSigned);
const ServiceVerifyAndRender = servicez.Export("service_verify_and_render", 6, 1, &serviceVerifyAndRender);

comptime {
    if (!builtin.is_test) {
        servicez.Declarations(&.{
            ScratchPtr,
            ScratchLen,
            ServiceVerify,
            ServiceRenderSigned,
            ServiceVerifyAndRender,
            SlhDsaVerify,
            JamRenderSignedExt,
        });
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
