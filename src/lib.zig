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

// TODO @cheme is it not target.abi?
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
    extras: []const u8,
};

pub fn ExternMetadataEnc(meta: ExternMetadata) type {
    if (meta.version != 1) @compileError("Unsuported dynamic metadata version");
    return extern struct {
        pub const encoded_size = 1 + 4 + 4 + meta.symbol.len + 1 + 1 + 1 + if (meta.index != null) 4 else 0 + 4 + meta.extras.len;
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
        const el: [4]u8 = @bitCast(@as(u32, @intCast(meta.extras.len)));
        for (d_ix..d_ix + 4) |i| {
            data[i] = el[i - d_ix];
        }
        d_ix += 4;
        for (d_ix..d_ix + meta.extras.len) |i| {
            data[i] = meta.extras[i - d_ix];
        }
        d_ix += meta.extras.len;

        return .{ .data = data };
    }
}

pub const ExportDef = struct {
    T: type,
    // TODO name from T. symbol?
    name: []const u8,

    fn meta(self: ExportDef) []const u8 {
        //const name = @typeName(self.T);
        const padding = if (riscv32) "" else "\n.4byte 0\n";
        const version = "\n.byte 0x01";
        //const s1 = "\n.8byte ";
        const m = self.name ++ "_METADATA)";
        const s2 = "\nauipc zero, %pcrel_hi(";
        const t = self.name ++ "_trampoline)";

        return version ++ s2 ++ m ++ padding ++ s2 ++ t ++ padding;
    }
};

pub fn metaExports(exs: []const ExportDef) []const u8 {
    var r: []const u8 = ".pushsection " ++ polkavm_export_section ++
        \\,"Ra",@note
        \\
    ;
    inline for (exs) |e| {
        r = r ++ e.meta();
    }

    return r ++
        \\
        \\.popsection
    ;
}

// TODO global new export:
//                #[cfg(target_arch = "riscv64")]
//                ::core::arch::global_asm!(
//                    ".pushsection .polkavm_exports,\"Ra\",@note\n",
//                    ".byte 1\n", // Version.
//                    "auipc zero, %pcrel_hi({metadata})\n",
//                    ".4byte 0\n",
//                    "auipc zero, %pcrel_hi({function})\n",
//                    ".4byte 0\n",
//                    ".popsection\n",
//                    metadata = sym METADATA,
//                    function = sym trampoline,
//                );

pub fn metaImports2(exs: []const ExportDef) []const u8 {
    // check unique indexes, expect small number of imports
    comptime {
        for (exs, 0..) |import1, i|
            for (exs[i + 1 ..]) |import2|
                if (@hasField(import1.T, "index") and @hasField(import2.T, "index") and import1.T.index == import2.T.index) @compileError("duplicated import index");
    }
    var r: []const u8 = ".pushsection " ++ polkavm_import_section ++
        \\,"R",@note
        \\
    ;
    inline for (exs) |e| {
        r = r ++ e.meta();
    }

    return r ++
        \\
        \\.popsection
    ;
}

pub fn metaImports(exs: []const ExportDef) []const u8 {
    // check unique indexes, expect small number of imports
    comptime {
        for (exs, 0..) |import1, i|
            for (exs[i + 1 ..]) |import2|
                if (import1.T.index == import2.T.index) @compileError("duplicated import index");
    }
    var r: []const u8 = ".pushsection " ++ polkavm_import_section ++
        \\,"R",@note
        \\
    ;
    inline for (exs) |e| {
        r = r ++ e.meta();
    }

    return r ++
        \\
        \\.popsection
    ;
}

pub fn exportExports(exs: []const ExportDef) void {
    inline for (exs) |e| {
        @export(&e.T.trampoline, .{ .name = e.name ++ "_trampoline", .section = ".text.polkavm_exports" ++ e.name, .linkage = .strong });
        @export(&e.T.metadata_enc, .{ .name = e.name ++ "_METADATA", .section = ".polkavm_metadata_dyn", .linkage = .strong });
    }
}

pub fn exportImports(exs: []const ExportDef) void {
    inline for (exs) |e| {
        @export(&e.T.trampoline, .{ .name = e.name ++ "_trampoline", .section = ".text.polkavm_imports" ++ e.name, .linkage = .strong });
        @export(&e.T.metadata_enc, .{ .name = e.name ++ "_METADATA", .section = ".polkavm_metadata_dyn", .linkage = .strong });
    }
}

/// Minimal freestanding memory primitives; Zig static libraries do not bundle compiler_rt.
/// Kept intrinsic-free so they never lower into a call to themselves.
fn guestMemcpy(dest: ?[*]u8, src: ?[*]const u8, len: usize) callconv(.c) ?[*]u8 {
    // TODO @cheme is it needed?
    @setRuntimeSafety(false);
    // TODO @cheme is it needed?
    @disableIntrinsics();
    const d = dest orelse return dest;
    const s = src orelse return dest;
    // TODO @cheme just use @memcpy
    var i: usize = 0;
    while (i < len) : (i += 1) d[i] = s[i];
    return dest;
}

fn guestMemset(dest: ?[*]u8, value: c_int, len: usize) callconv(.c) ?[*]u8 {
    @setRuntimeSafety(false);
    @disableIntrinsics();
    const d = dest orelse return dest;
    const byte: u8 = @truncate(@as(c_uint, @bitCast(value)));
    // TODO @cheme just use @memset
    var i: usize = 0;
    while (i < len) : (i += 1) d[i] = byte;
    return dest;
}

comptime {
    if (builtin.os.tag == .freestanding and !builtin.is_test) {
        // TODO @cheme we only want those when called from the build pvm,
        // should be declared in the guests code. TODO make an util that
        // add these from the lib implementation depending on a comptime
        // conf and that is always call from the guest as part of the
        // main entrypoint/pvm declaration util from this servicez lib.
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
