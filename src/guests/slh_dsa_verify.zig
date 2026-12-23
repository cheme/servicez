//! Post-quantum signature verification primitives using SLH-DSA (FIPS 205).
//! Parameter set: SLH-DSA-SHAKE-128f.

const std = @import("std");
const builtin = @import("builtin");
const servicez = @import("servicez");
const slh_dsa = @import("slh_dsa");

const Scheme = slh_dsa.SlhDsaShake_128f;
const PublicKey = Scheme.PublicKey;
const Signature = Scheme.Signature;

const ReturnTy = servicez.ReturnTy;
const Reg = servicez.Reg;
const ExternMetadata = servicez.ExternMetadata;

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

// TODO @cheme should be in servicez util
fn sliceFromAddr(comptime T: type, addr: u32, len: u32) []const T {
    if (len == 0) return &.{};
    const ptr: [*]const T = @ptrFromInt(@as(usize, addr));
    return ptr[0..len];
}

fn verifyFromAddrs(pk_addr: u32, sig_addr: u32, msg_addr: u32, msg_len: u32, ctx_addr: u32, ctx_len: u32) u32 {
    const pk: *const [PublicKey.encoded_length]u8 = @ptrFromInt(@as(usize, pk_addr));
    const sig: *const [Signature.encoded_length]u8 = @ptrFromInt(@as(usize, sig_addr));
    return verifyRaw(pk, sig, sliceFromAddr(u8, msg_addr, msg_len), sliceFromAddr(u8, ctx_addr, ctx_len));
}

const PublicKeyLength = struct {
    pub const metadata_symbol: []const u8 = "slh_dsa_public_key_length";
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
        return public_key_length;
    }
};

const SignatureLength = struct {
    pub const metadata_symbol: []const u8 = "slh_dsa_signature_length";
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
        return signature_length;
    }
};

const ScratchPtr = struct {
    pub const metadata_symbol: []const u8 = "slh_dsa_scratch_ptr";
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
    pub const metadata_symbol: []const u8 = "slh_dsa_scratch_len";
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

const Verify = struct {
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
        _ = .{ a4, a5 };
        return verifyFromAddrs(@truncate(a0), @truncate(a1), @truncate(a2), @truncate(a3), 0, 0);
    }
};

const VerifyWithContext = struct {
    pub const metadata_symbol: []const u8 = "slh_dsa_verify_with_context";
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

    pub fn trampoline(
        a0: Reg,
        a1: Reg,
        a2: Reg,
        a3: Reg,
        a4: Reg,
        a5: Reg,
    ) callconv(.c) ReturnTy {
        return verifyFromAddrs(@truncate(a0), @truncate(a1), @truncate(a2), @truncate(a3), @truncate(a4), @truncate(a5));
    }
};

const exports: []const servicez.ExportDef = &.{
    .{ .T = PublicKeyLength, .name = "slh_dsa_public_key_length" },
    .{ .T = SignatureLength, .name = "slh_dsa_signature_length" },
    .{ .T = ScratchPtr, .name = "slh_dsa_scratch_ptr" },
    .{ .T = ScratchLen, .name = "slh_dsa_scratch_len" },
    .{ .T = Verify, .name = "slh_dsa_verify" },
    .{ .T = VerifyWithContext, .name = "slh_dsa_verify_with_context" },
};

// SLH-DSA verification keeps a full signature on the stack.
const min_stack_size: u32 = 256 * 1024;

comptime {
    asm (servicez.metaExports(exports));
    if (!builtin.is_test) {
        servicez.exportExports(exports);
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
