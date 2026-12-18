//! Service forwarding to the SLH-DSA verifier and jam-render blobs.
//!
//! The service never decodes the jam-codec payload; it only forwards slices
//! to the imported Zig service exports.

const std = @import("std");
const builtin = @import("builtin");
const servicez = @import("servicez");
const Reg = servicez.Reg;
const OutputFormat = @import("example_format").OutputFormat;

/// Host-filled scratch memory. The host places the public key, signature,
/// jam-codec encoded data and signed wrapper here before calling the exports.
const scratch_len: usize = 64 * 1024;
var scratch: [scratch_len]u8 = undefined;

// Exposed functions of the two Zig service blobs.
const SlhDsaVerify = servicez.Import("slh_dsa_verify", fn (pk: *const [32]u8, sig: *const [17088]u8, msg: []const u8) u32);
const JamRenderSignedExt = servicez.Import("jam_render_signed_ext", fn (signed: []const u8, format: OutputFormat) u32);

fn unpackLenAndFormat(packed_value: Reg) struct { msg_len: u32, format: OutputFormat } {
    const wide: u64 = @intCast(packed_value);
    const format_tag: u32 = @truncate(wide >> 32);
    return .{
        .msg_len = @truncate(wide),
        .format = @fromBackingInt(format_tag),
    };
}

fn scratchPtr() u32 {
    return @truncate(@intFromPtr(&scratch));
}

fn scratchLen() u32 {
    return @intCast(scratch_len);
}

fn serviceVerify(pk: *const [32]u8, sig: *const [17088]u8, msg: []const u8) u32 {
    return SlhDsaVerify.trampoline(pk, sig, msg);
}

fn serviceRenderSigned(signed: []const u8, format: OutputFormat) u32 {
    return JamRenderSignedExt.trampoline(signed, format);
}

/// `msg_len_and_format` packs msg_len in low 32 bits and format in high 32
/// bits. The message pointer is passed separately so the combined export fits
/// in the six PVM input registers (pk, sig, msg_ptr, packed, signed.ptr,
/// signed.len).
fn serviceVerifyAndRender(
    pk: *const [32]u8,
    sig: *const [17088]u8,
    msg_ptr: [*]const u8,
    msg_len_and_format: Reg,
    signed: []const u8,
) u32 {
    const unpacked = unpackLenAndFormat(msg_len_and_format);
    const verified = SlhDsaVerify.trampoline(pk, sig, msg_ptr[0..unpacked.msg_len]);
    if (verified != 1) {
        return 0x100 | (verified & 0xff);
    }
    return JamRenderSignedExt.trampoline(signed, unpacked.format);
}

const ScratchPtr = servicez.Export("service_scratch_ptr", &scratchPtr);
const ScratchLen = servicez.Export("service_scratch_len", &scratchLen);
const ServiceVerify = servicez.Export("service_verify", &serviceVerify);
const ServiceRenderSigned = servicez.Export("service_render_signed", &serviceRenderSigned);
const ServiceVerifyAndRender = servicez.Export("service_verify_and_render", &serviceVerifyAndRender);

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
    if (comptime @bitSizeOf(Reg) < 64) return;
    const unpacked = unpackLenAndFormat((@as(Reg, 1) << 32) | 1234);
    try std.testing.expectEqual(@as(u32, 1234), unpacked.msg_len);
    try std.testing.expectEqual(OutputFormat.json, unpacked.format);

    const toml = unpackLenAndFormat(42);
    try std.testing.expectEqual(@as(u32, 42), toml.msg_len);
    try std.testing.expectEqual(OutputFormat.toml, toml.format);
}
