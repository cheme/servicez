//! Post-quantum signature verification primitives using SLH-DSA (FIPS 205).
//! Parameter set: SLH-DSA-SHAKE-128f.

const std = @import("std");
const builtin = @import("builtin");
const servicez = @import("servicez");
const slh_dsa = @import("slh_dsa");

const Scheme = slh_dsa.SlhDsaShake_128f;
const PublicKey = Scheme.PublicKey;
const Signature = Scheme.Signature;

pub const public_key_length: u32 = @intCast(PublicKey.encoded_length);
pub const signature_length: u32 = @intCast(Signature.encoded_length);

/// Guest-owned scratch buffer the host can fill with public key, signature,
/// message and context before calling the verification primitives.
const scratch_len: usize = public_key_length + signature_length + 64 * 1024;
var scratch: [scratch_len]u8 = undefined;

fn verifyRaw(
    pk_bytes: *const [PublicKey.encoded_length]u8,
    sig_bytes: *const [Signature.encoded_length]u8,
    msg: []const u8,
    ctx: []const u8,
) u32 {
    const pk = PublicKey.fromBytes(pk_bytes.*);
    const sig = Signature.fromBytes(sig_bytes.*);
    sig.verifyWithContext(msg, pk, ctx) catch return 0;
    return 1;
}

fn verify(pk: *const [PublicKey.encoded_length]u8, sig: *const [Signature.encoded_length]u8, msg: []const u8) u32 {
    return verifyRaw(pk, sig, msg, "");
}

fn verifyWithContext(
    pk: *const [PublicKey.encoded_length]u8,
    sig: *const [Signature.encoded_length]u8,
    msg: []const u8,
    ctx: []const u8,
) u32 {
    return verifyRaw(pk, sig, msg, ctx);
}

fn publicKeyLength() u32 {
    return public_key_length;
}

fn signatureLength() u32 {
    return signature_length;
}

fn scratchPtr() u32 {
    return @truncate(@intFromPtr(&scratch));
}

fn scratchLen() u32 {
    return @intCast(scratch_len);
}

const PublicKeyLength = servicez.Export("slh_dsa_public_key_length", &publicKeyLength);
const SignatureLength = servicez.Export("slh_dsa_signature_length", &signatureLength);
const ScratchPtr = servicez.Export("slh_dsa_scratch_ptr", &scratchPtr);
const ScratchLen = servicez.Export("slh_dsa_scratch_len", &scratchLen);
const Verify = servicez.Export("slh_dsa_verify", &verify);
const VerifyWithContext = servicez.Export("slh_dsa_verify_with_context", &verifyWithContext);

// SLH-DSA verification keeps a full signature on the stack.
const min_stack_size: u32 = 256 * 1024;

comptime {
    if (!builtin.is_test) {
        servicez.Declarations(&.{ PublicKeyLength, SignatureLength, ScratchPtr, ScratchLen, Verify, VerifyWithContext });
        @export(&min_stack_size, .{
            .name = "slh_dsa_min_stack_size",
            .section = ".polkavm_min_stack_size",
            .linkage = .strong,
        });
    }
}

test "generated signature verifies natively" {
    const seed: [Scheme.seed_length]u8 = .{
        0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x11,
        0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x11,
        0x22, 0x22, 0x22, 0x22, 0x22, 0x22, 0x22, 0x22,
        0x22, 0x22, 0x22, 0x22, 0x22, 0x22, 0x22, 0x22,
        0x33, 0x33, 0x33, 0x33, 0x33, 0x33, 0x33, 0x33,
        0x33, 0x33, 0x33, 0x33, 0x33, 0x33, 0x33, 0x33,
    };
    const kp = Scheme.KeyPair.generateDeterministic(seed);
    const msg = "post-quantum signature verification from polkavm";
    const pk_bytes = kp.public_key.toBytes();

    const sig = kp.sign(msg, null);
    const sig_bytes = sig.toBytes();
    try std.testing.expectEqual(@as(u32, 1), verifyRaw(&pk_bytes, &sig_bytes, msg, ""));
    try std.testing.expectEqual(@as(u32, 0), verifyRaw(&pk_bytes, &sig_bytes, "modified message", ""));
    try std.testing.expectEqual(@as(u32, 0), verifyRaw(&pk_bytes, &sig_bytes, msg, "wrong context"));

    const context = "polkajam";
    const sig_ctx = try kp.signWithContext(msg, null, context);
    const sig_ctx_bytes = sig_ctx.toBytes();
    try std.testing.expectEqual(@as(u32, 1), verifyRaw(&pk_bytes, &sig_ctx_bytes, msg, context));
    try std.testing.expectEqual(@as(u32, 0), verifyRaw(&pk_bytes, &sig_ctx_bytes, msg, ""));
}
