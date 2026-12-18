const std = @import("std");
const builtin = @import("builtin");
pub const scale = @import("scale.zig");
pub const utils = @import("utils.zig");
pub const jam = @import("jam.zig");

pub const zig_version_api = 1;
pub const polkavm_export_section = ".polkavm_exports";
pub const polkavm_import_section = ".polkavm_imports";
pub const polkavm_metadata_section = ".polkavm_metadata_dyn";

pub const riscv32 = builtin.target.cpu.arch == .riscv32; // * 2 on riscv64
pub const riscv64 = builtin.target.cpu.arch == .riscv64;

pub const is_freestanding = builtin.target.os.tag == .freestanding;

// TODO should be is_32 (not just riscv32)
pub const Reg = if (riscv32) u32 else u64; // * 2 on riscv64
// TODO should be is_32 (not just riscv32)
pub const ReturnTy = if (riscv32) u64 else u128; // * 2 on riscv64

// thats two reg packed sa
// const SHIFT: usize = core::mem::size_of::<Reg>() * 8;
// (a0 as ReturnTy) | ((a1 as ReturnTy) << SHIFT)

// note is comptime
pub const ExternMetadata = struct {
    //const ExternMetadata = packed struct {
    version: u8, // issue: this need to be written as a single byte and here extren align it to u32
    flags: u32,
    symbol: []const u8,
    input_regs: u8,
    output_regs: u8,
    index: ?u32 = null,
};

pub fn ExternMetadataEnc(em: ExternMetadata) type {
    if (em.version != 1) @compileError("Unsuported dynamic metadata version");
    return extern struct {
        pub const encoded_size = 1 + 4 + 4 + em.symbol.len + 1 + 1 + 1 + if (em.index != null) 4 else 0;
        data: [encoded_size]u8,
    };
}

pub fn externMetadataEnc(meta: ExternMetadata) ExternMetadataEnc(meta) {
    comptime {
        if (meta.version != 1) @compileError("Unsuported dynamic metadata version");
        var d_ix = 0;
        var data: [ExternMetadataEnc(meta).encoded_size]u8 = undefined;
        // unsigned char version
        data[d_ix] = meta.version;
        d_ix += 1;
        // unsigned int flags (always 0? at least in capi)
        const flags: [4]u8 = @bitCast(meta.flags);
        for (d_ix..d_ix + 4) |i| {
            data[i] = flags[i - d_ix];
        }
        d_ix += 4;
        // unsigned int flags
        const sl: [4]u8 = @bitCast(@as(u32, @intCast(meta.symbol.len)));
        for (d_ix..d_ix + 4) |i| {
            data[i] = sl[i - d_ix];
        }
        d_ix += 4;
        for (d_ix..d_ix + meta.symbol.len) |i| {
            data[i] = meta.symbol[i - d_ix];
        }
        d_ix += meta.symbol.len;
        // unsigned char input_regs
        data[d_ix] = meta.input_regs;
        d_ix += 1;
        // unsigned char output_regs
        data[d_ix] = meta.output_regs;
        d_ix += 1;
        if (meta.index) |i| {
            data[d_ix] = 1;
            // TODO likely byte ordering issue here
            data[d_ix + 1] = @intCast((i << 24) >> 24);
            data[d_ix + 2] = @intCast((i << 16) >> 24);
            data[d_ix + 3] = @intCast((i << 8) >> 24);
            data[d_ix + 4] = @intCast(i >> 24);
        } else {
            data[d_ix] = 0;
        }
        return .{ .data = data };
    }
}

/// Minimal freestanding memory primitives; Zig static libraries do not bundle compiler_rt.
/// Kept intrinsic-free so they never lower into a call to themselves.
fn guestMemcpy(dest: ?[*]u8, src: ?[*]const u8, len: usize) callconv(.c) ?[*]u8 {
    @setRuntimeSafety(false);
    @disableIntrinsics();
    const d = dest orelse return dest;
    const s = src orelse return dest;
    var i: usize = 0;
    while (i < len) : (i += 1) d[i] = s[i];
    return dest;
}

fn guestMemset(dest: ?[*]u8, value: c_int, len: usize) callconv(.c) ?[*]u8 {
    @setRuntimeSafety(false);
    @disableIntrinsics();
    const d = dest orelse return dest;
    const byte: u8 = @truncate(@as(c_uint, @bitCast(value)));
    var i: usize = 0;
    while (i < len) : (i += 1) d[i] = byte;
    return dest;
}

comptime {
    if (builtin.os.tag == .freestanding and !builtin.is_test) {
        @export(&guestMemcpy, .{ .name = "memcpy", .linkage = .strong });
        @export(&guestMemset, .{ .name = "memset", .linkage = .strong });
    }
}

// TODO see if rust impl would allow 0 or 1 so can be just u1
pub const ConsoleStream = enum(u2) {
    stdout = 1,
    stderr = 2,
};

test "compact_integers_encoded_as_expected" {
    const expectEqual = std.testing.expectEqual;
    const expect = std.testing.expect;
    const tests = .{
        .{ 0, "00" },
        .{ 63, "fc" },
        .{ 64, "0101" },
        .{ 16383, "fdff" },
        .{ 16384, "02000100" },
        .{ 1073741823, "feffffff" },
        .{ 1073741824, "0300000040" },
        .{ (1 << 32) - 1, "03ffffffff" },
        .{ 1 << 32, "070000000001" },
        .{ 1 << 40, "0b000000000001" },
        .{ 1 << 48, "0f00000000000001" },
        .{ (1 << 56) - 1, "0fffffffffffffff" },
        .{ 1 << 56, "130000000000000001" },
        .{ std.math.maxInt(u64), "13ffffffffffffffff" },
    };
    var hex_buf: [9]u8 = undefined;
    var buf: [16]u8 = undefined;
    inline for (tests) |t| {
        const result = std.fmt.hexToBytes(&hex_buf, t[1]) catch unreachable;
        try expectEqual(result.len, scale.CompactInt.compact_len(64, t[0]));
        var out = std.Io.Writer.fixed(&buf);
        try scale.CompactInt.encode(64, t[0], &out);
        const written = out.end;
        //std.debug.print("{any} : {any}\n\n", .{ written, result });
        try expect(std.mem.eql(u8, result, buf[0..written]));
        var in_read = std.Io.Reader.fixed(&buf);
        const r = try scale.CompactInt.decode(64, &in_read);
        try expectEqual(t[0], r);
    }
}

// ---------------------------------------------------------------------------
// Metaprogramming import/export API
// ---------------------------------------------------------------------------

/// Signature of every PVM trampoline: six input registers, packed two-register
/// return value.
pub const TrampolineFn = @Fn(
    &.{ Reg, Reg, Reg, Reg, Reg, Reg },
    &[_]std.lang.Type.Fn.ParamAttributes{ .{}, .{}, .{}, .{}, .{}, .{} },
    ReturnTy,
    std.lang.Type.Fn.Attributes{ .@"callconv" = std.lang.CallingConvention.c },
);

/// Calling convention used by trampolines (C ABI on the current target).
pub const is_riscv = builtin.target.cpu.arch == .riscv64 or builtin.target.cpu.arch == .riscv32;

/// Call a PVM import by symbol name through an inline `ecalli`.
pub fn callImport(comptime name: []const u8, a0: Reg, a1: Reg, a2: Reg, a3: Reg, a4: Reg, a5: Reg) ReturnTy {
    if (comptime is_riscv) {
        return asm volatile (".insn r 0xb, 0, 0, zero, zero, zero\n\n.8byte " ++ name ++ "_METADATA\n\n"
            : [ret] "={A0}" (-> ReturnTy),
            : [a0] "{A0}" (a0),
              [a1] "{A1}" (a1),
              [a2] "{A2}" (a2),
              [a3] "{A3}" (a3),
              [a4] "{A4}" (a4),
              [a5] "{A5}" (a5),
            : .{ .t0 = true, .t1 = true, .t2 = true, .a1 = true, .a2 = true, .a3 = true, .a4 = true, .a5 = true });
    }
    return @intCast(@as(u128, a0) + a1 + a2 + a3 + a4 + a5);
}

/// Build the ABI struct type describing an import or export: the metadata
/// symbol, its encoded metadata blob, the trampoline function pointer and the
/// register counts. Generated with `@Struct` and `@Fn`.
fn makeAbi(comptime name: []const u8, comptime input_regs: u8, comptime output_regs: u8, comptime trampoline: *const TrampolineFn) type {
    const meta = externMetadataEnc(.{
        .version = 1,
        .flags = 0,
        .symbol = name,
        .input_regs = input_regs,
        .output_regs = output_regs,
        .index = null,
    });
    const meta_val: @TypeOf(meta) = meta;
    const name_val: []const u8 = name;
    const tramp_val: *const TrampolineFn = trampoline;
    const in_val: u8 = input_regs;
    const out_val: u8 = output_regs;
    const field_names = [_][:0]const u8{ "metadata_symbol", "trampoline", "metadata_enc", "input_regs", "output_regs" };
    const field_types = [_]type{ []const u8, *const TrampolineFn, @TypeOf(meta), u8, u8 };
    const attrs = [_]std.lang.Type.Struct.FieldAttributes{
        .{ .@"comptime" = true, .default_value_ptr = @ptrCast(&name_val) },
        .{ .@"comptime" = true, .default_value_ptr = @ptrCast(&tramp_val) },
        .{ .@"comptime" = true, .default_value_ptr = @ptrCast(&meta_val) },
        .{ .@"comptime" = true, .default_value_ptr = @ptrCast(&in_val) },
        .{ .@"comptime" = true, .default_value_ptr = @ptrCast(&out_val) },
    };
    return @Struct(.auto, null, &field_names, &field_types, &attrs);
}

/// ABI kind: import (`.polkavm_imports`) or export (`.polkavm_exports`).
pub const AbiKind = enum { imp, exp };

/// Generate an import type from only its name and register counts. The
/// trampoline body calls `callImport`, and the returned type exposes
/// `trampoline`, `metadata_enc`, `metadata_symbol`, `input_regs`,
/// `output_regs` and `abi_kind`.
pub fn Import(comptime name: []const u8, comptime in_regs: u8, comptime out_regs: u8) type {
    const Impl = struct {
        fn call(a0: Reg, a1: Reg, a2: Reg, a3: Reg, a4: Reg, a5: Reg) callconv(.c) ReturnTy {
            return callImport(name, a0, a1, a2, a3, a4, a5);
        }
    };
    const ABI = makeAbi(name, in_regs, out_regs, &Impl.call);
    return selfRegister(name, .imp, ABI);
}

/// Generate an export type from only its name, register counts and target
/// implementation function.
pub fn Export(comptime name: []const u8, comptime in_regs: u8, comptime out_regs: u8, comptime impl: *const TrampolineFn) type {
    const ABI = makeAbi(name, in_regs, out_regs, impl);
    return selfRegister(name, .exp, ABI);
}

fn abiSection(comptime name: []const u8, comptime kind: AbiKind) []const u8 {
    const section = if (kind == .imp) ".polkavm_imports" else ".polkavm_exports";
    const flags = if (kind == .imp) "R" else "Ra";
    const padding = if (riscv32) "" else "\n.4byte 0\n";
    return ".pushsection " ++ section ++ ",\"" ++ flags ++ "\",@note\n" ++
        "\n.byte 0x01" ++
        "\nauipc zero, %pcrel_hi(" ++ name ++ "_METADATA)" ++ padding ++
        "\nauipc zero, %pcrel_hi(" ++ name ++ "_trampoline)" ++ padding ++
        "\n.popsection\n";
}

fn abiSymbols(comptime kind: AbiKind) []const u8 {
    return if (kind == .imp) ".text.polkavm_imports" else ".text.polkavm_exports";
}

/// Wrap a generated ABI struct in a type that registers itself: when the
/// returned type is referenced, its `comptime` block emits the note section
/// entry and the exported trampoline + metadata symbols (skipped in native
/// tests).
fn selfRegister(comptime name: []const u8, comptime kind: AbiKind, comptime ABI: type) type {
    return struct {
        pub const abi: ABI = .{};
        pub const metadata_symbol: []const u8 = abi.metadata_symbol;
        pub const metadata_enc = abi.metadata_enc;
        pub const trampoline = abi.trampoline;
        pub const input_regs: u8 = abi.input_regs;
        pub const output_regs: u8 = abi.output_regs;
        pub const abi_kind: AbiKind = kind;

        comptime {
            if (!builtin.is_test) {
                asm (abiSection(name, kind));
                @export(trampoline, .{ .name = name ++ "_trampoline", .section = abiSymbols(kind) ++ name, .linkage = .strong });
                @export(&metadata_enc, .{ .name = name ++ "_METADATA", .section = ".polkavm_metadata_dyn", .linkage = .strong });
            }
        }
    };
}

/// Reference every generated declaration type so its self-registration
/// comptime block runs. Call inside a `comptime` block.
pub fn Declarations(comptime types: []const type) void {
    for (types) |T| {
        _ = T;
    }
}
