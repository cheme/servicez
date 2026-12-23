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

// TODO @cheme just have the scale api codec for only binary and use it for ExternMetadata type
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

// TODO @cheme test at end of file or its own one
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

// TODO @cheme rename scalar to single, void to none.
// TODO @cheme likely we want to split scalar/wide.
// want an enum of how to encode a type in a register,
// currently this makes little sense -> reg_alinged(nb), byte_aligned(nb), bit_aligned(nb), likely
// not an enum but three coomptime field is better then define a reg mapping layout that would drive
// trampoline generation. This for any types.
const TypeKind = enum { void, scalar, wide, slice };

fn typeKind(comptime T: type) TypeKind {
    if (T == void) return .void;
    return switch (@typeInfo(T)) {
        .bool => .scalar,
        .int => |info| if (info.bits <= @bitSizeOf(Reg))
            .scalar
        else if (info.bits == @bitSizeOf(Reg) * 2)
            .wide
        else
            @compileError("unsupported PVM register width: " ++ @typeName(T)),
        .@"enum" => |info| if (@bitSizeOf(info.tag_type) <= @bitSizeOf(Reg))
            .scalar
        else
            @compileError("unsupported PVM enum tag width: " ++ @typeName(T)),
        .pointer => |info| if (info.size == .slice) .slice else .scalar,
        else => @compileError("unsupported PVM register type: " ++ @typeName(T)),
    };
}

/// Number of PVM registers a value of type `T` occupies, matching the
/// polkavm-derive Rust ABI mapping:
/// - `void` (`()`) -> 0 registers
/// - bool, integers fitting one register, pointers -> 1 register
/// - integers spanning two registers (u128/i128 on 64-bit, u64/i64 on 32-bit)
///   -> 2 registers
/// - slices (`[]const u8`, `[]u8`, ...) -> 2 registers (pointer, length)
pub fn registerCount(comptime T: type) u8 {
    return switch (typeKind(T)) {
        .void => 0,
        .scalar => 1,
        .wide, .slice => 2,
    };
}

// TODO @cheme primitiveToOneReg returning opt Reg and matching if possible from type first.
fn scalarToReg(comptime T: type, value: T) Reg {
    return switch (@typeInfo(T)) {
        .bool => @intFromBool(value),
        .@"enum" => |info| blk: {
            const tag_value = @backingInt(value);
            if (comptime @typeInfo(info.tag_type).int.signedness == .signed) {
                const SignedReg = @Int(.signed, @bitSizeOf(Reg));
                const wide: SignedReg = @intCast(tag_value);
                break :blk @bitCast(wide);
            }
            break :blk @intCast(tag_value);
        },
        .int => |info| if (info.signedness == .signed) blk: {
            // Sign-extend signed arguments to a full register, matching the
            // Rust `IntoHost` mapping (`value as i64 as u64`).
            const SignedReg = @Int(.signed, @bitSizeOf(Reg));
            const wide: SignedReg = @intCast(value);
            break :blk @bitCast(wide);
        } else @intCast(value),
        .pointer => |info| if (info.size == .slice)
            @compileError("slices are handled as pointer+length pairs")
        else
            @intFromPtr(value),
        else => @compileError("unsupported PVM argument type: " ++ @typeName(T)),
    };
}

// TODO @cheme todo naming don t like scalar
fn regToScalar(comptime T: type, r: Reg) T {
    return switch (@typeInfo(T)) {
        .bool => r != 0,
        .@"enum" => |info| blk: {
            const Tag = info.tag_type;
            const tag: Tag = if (comptime @typeInfo(Tag).int.signedness == .signed) blk2: {
                const SignedReg = @Int(.signed, @bitSizeOf(Reg));
                const wide: SignedReg = @bitCast(r);
                break :blk2 @truncate(wide);
            } else @truncate(r);
            break :blk @fromBackingInt(@intCast(tag));
        },
        .int => |info| if (info.signedness == .signed) blk: {
            const U = @Int(.unsigned, info.bits);
            const u: U = @truncate(r);
            break :blk @bitCast(u);
        } else @truncate(r),
        .pointer => |info| if (info.size == .slice)
            @compileError("slices are handled as pointer+length pairs")
        else
            @ptrFromInt(@as(usize, @intCast(r))),
        else => @compileError("unsupported PVM return type: " ++ @typeName(T)),
    };
}

// TODO rewrit wide, allows larger than 2 Reg and same code path for one Reg.
fn wideToRegs(comptime T: type, value: T) [2]Reg {
    // TODO @cheme avoid using a Int when we want just a bit buffer... actually rather
    // convenient indeed.
    const U = @Int(.unsigned, @bitSizeOf(T));
    const u: U = @bitCast(value);
    const shift: std.math.Log2Int(U) = @intCast(@bitSizeOf(Reg));
    return .{ @truncate(u), @truncate(u >> shift) };
}

fn regsToWide(comptime T: type, lo: Reg, hi: Reg) T {
    const U = @Int(.unsigned, @bitSizeOf(T));
    const shift: std.math.Log2Int(U) = @intCast(@bitSizeOf(Reg));
    const u: U = @as(U, lo) | (@as(U, hi) << shift);
    return @bitCast(u);
}

fn sliceToRegs(s: anytype) [2]Reg {
    return .{ @intCast(@intFromPtr(s.ptr)), @intCast(s.len) };
}

fn regsToSlice(comptime T: type, ptr_reg: Reg, len_reg: Reg) T {
    const info = @typeInfo(T).pointer;
    const E = info.child;
    const len: usize = @intCast(len_reg);
    if (len == 0) {
        return if (comptime info.attrs.@"const") &.{} else @constCast(&[_]E{});
    }
    // TODO @cheme going by usize is dirty, it assimilate ptr len with arch len...
    const ptr: [*]const E = @ptrFromInt(@as(usize, @intCast(ptr_reg)));
    const s = ptr[0..len];
    return if (comptime info.attrs.@"const") s else @constCast(s);
}

fn packReturn(comptime Ret: type, value: Ret) ReturnTy {
    if (comptime Ret == void) return 0;
    return switch (comptime typeKind(Ret)) {
        .void => unreachable,
        .scalar => @as(ReturnTy, scalarToReg(Ret, value)),
        .wide => blk: {
            const parts = wideToRegs(Ret, value);
            break :blk @as(ReturnTy, parts[0]) | (@as(ReturnTy, parts[1]) << @bitSizeOf(Reg));
        },
        .slice => blk: {
            const parts = sliceToRegs(value);
            break :blk @as(ReturnTy, parts[0]) | (@as(ReturnTy, parts[1]) << @bitSizeOf(Reg));
        },
    };
}

fn unpackReturn(comptime Ret: type, raw: ReturnTy) Ret {
    if (comptime Ret == void) return {};
    return switch (comptime typeKind(Ret)) {
        .void => unreachable,
        .scalar => regToScalar(Ret, @truncate(raw)),
        .wide => regsToWide(Ret, @truncate(raw), @truncate(raw >> @bitSizeOf(Reg))),
        .slice => regsToSlice(Ret, @truncate(raw), @truncate(raw >> @bitSizeOf(Reg))),
    };
}

fn paramTypes(comptime F: type) [@typeInfo(F).@"fn".param_types.len]type {
    var result: [@typeInfo(F).@"fn".param_types.len]type = undefined;
    inline for (@typeInfo(F).@"fn".param_types, 0..) |opt, i| {
        result[i] = opt orelse @compileError("generic parameters are not supported");
    }
    return result;
}

fn signatureRegs(comptime F: type) struct { in: u8, out: u8 } {
    const info = @typeInfo(F).@"fn";
    var in_regs: u8 = 0;
    for (info.param_types) |opt| in_regs += registerCount(opt.?);
    return .{ .in = in_regs, .out = registerCount(info.return_type.?) };
}

// TODO @cheme "logic" is not ok naming, just have function for zig. An trampoline
// or interface or whatever when Reg.
/// Canonicalize a logic function type into an `@Fn` type with the default Zig
/// calling convention. Logic functions never use `callconv(.c)`; only the
/// generated trampolines do.
/// TODO @cheme this function makes no sense at this point (just recreting a fn).
/// could only be something like sanitize.
fn LogicFn(comptime Sig: type) type {
    const info = switch (@typeInfo(Sig)) {
        .@"fn" => |f| f,
        else => @compileError("expected a function type, got " ++ @typeName(Sig)),
    };
    if (info.is_generic) @compileError("generic functions are not supported");
    var params: [info.param_types.len]type = undefined;
    var attrs: [info.param_attrs.len]std.lang.Type.Fn.ParamAttributes = undefined;
    inline for (0..info.param_types.len) |i| {
        params[i] = info.param_types[i] orelse @compileError("generic parameters are not supported");
        attrs[i] = info.param_attrs[i];
    }
    const ret = info.return_type orelse @compileError("generic return types are not supported");
    return @Fn(&params, &attrs, ret, .{ .@"callconv" = .auto });
}

/// Raw PVM trampoline signature with exactly `in_regs` register parameters.
// TODO @cheme, should just be the fix prototype, no need for var one. Should not need this.
fn rawTrampolineType(comptime in_regs: u8) type {
    const params: [in_regs]type = @splat(Reg);
    const attrs: [in_regs]std.lang.Type.Fn.ParamAttributes = @splat(.{});
    return @Fn(&params, &attrs, ReturnTy, .{ .@"callconv" = std.lang.CallingConvention.c });
}

// TODO @cheme anytype not needed, we just expect a struct of n type from params, easy to build. : std.meta.ArgsTuple(F
// But not really needed function,
// TODO [6]Reg as a type alias
fn packArgs(comptime params: []const type, args: anytype) [6]Reg {
    // TODO @cheme uninit should be fine
    var regs: [6]Reg = @splat(0);
    comptime var index: usize = 0;
    inline for (params, 0..) |T, i| {
        switch (comptime typeKind(T)) {
            .void => {},
            .scalar => {
                regs[index] = scalarToReg(T, args[i]);
                index += 1;
            },
            .wide => {
                const parts = wideToRegs(T, args[i]);
                regs[index] = parts[0];
                regs[index + 1] = parts[1];
                index += 2;
            },
            .slice => {
                const parts = sliceToRegs(args[i]);
                regs[index] = parts[0];
                regs[index + 1] = parts[1];
                index += 2;
            },
        }
    }
    return regs;
}

// TODO [6]Reg as a type alias
fn unpackArgs(comptime F: type, regs: [6]Reg) std.meta.ArgsTuple(F) {
    const params = paramTypes(F);
    var args: std.meta.ArgsTuple(F) = undefined;
    comptime var index: usize = 0;
    inline for (params, 0..) |T, i| {
        switch (comptime typeKind(T)) {
            .void => args[i] = {},
            .scalar => {
                args[i] = regToScalar(T, regs[index]);
                index += 1;
            },
            .wide => {
                args[i] = regsToWide(T, regs[index], regs[index + 1]);
                index += 2;
            },
            .slice => {
                args[i] = regsToSlice(T, regs[index], regs[index + 1]);
                index += 2;
            },
        }
    }
    return args;
}

fn callRawImport(comptime name: []const u8, comptime in_regs: u8, regs: [6]Reg) ReturnTy {
    if (comptime riscv32 or riscv64) {
        const Raw = rawTrampolineType(in_regs);
        const tramp: *const Raw = @extern(*const Raw, .{ .name = name ++ "_trampoline" });
        // TODO still not sure if we want to call with less params or not
        return switch (in_regs) {
            0 => tramp(),
            1 => tramp(regs[0]),
            2 => tramp(regs[0], regs[1]),
            3 => tramp(regs[0], regs[1], regs[2]),
            4 => tramp(regs[0], regs[1], regs[2], regs[3]),
            5 => tramp(regs[0], regs[1], regs[2], regs[3], regs[4]),
            6 => tramp(regs[0], regs[1], regs[2], regs[3], regs[4], regs[5]),
            else => unreachable,
        };
    }
    // TODO @cheme else unreachable or have a global with all define or whatever, pass a native resolve import?
    // TODO @cheme very questionable native strat bellow, just would silence error... -> remove
    // Native tests have no PVM host: return a deterministic sum so tests can
    // still exercise the typed trampoline's argument packing.
    return @as(ReturnTy, regs[0]) + @as(ReturnTy, regs[1]) + @as(ReturnTy, regs[2]) +
        @as(ReturnTy, regs[3]) + @as(ReturnTy, regs[4]) + @as(ReturnTy, regs[5]);
}

/// Generate a typed import trampoline with the exact `@Fn` signature `F`.
// TODO @cheme no need to generate: single prototype with 6 registers.. keep it simple
// TODO well actually having right size, why not.
fn ImportImpl(comptime name: []const u8, comptime F: type) type {
    const params = paramTypes(F);
    const Ret = @typeInfo(F).@"fn".return_type.?;
    const in_regs = signatureRegs(F).in;
    return switch (params.len) {
        0 => struct {
            fn call() Ret {
                const regs = packArgs(&params, .{});
                return unpackReturn(Ret, callRawImport(name, in_regs, regs));
            }
        },
        1 => struct {
            fn call(p0: params[0]) Ret {
                const regs = packArgs(&params, .{p0});
                return unpackReturn(Ret, callRawImport(name, in_regs, regs));
            }
        },
        2 => struct {
            fn call(p0: params[0], p1: params[1]) Ret {
                const regs = packArgs(&params, .{ p0, p1 });
                return unpackReturn(Ret, callRawImport(name, in_regs, regs));
            }
        },
        3 => struct {
            fn call(p0: params[0], p1: params[1], p2: params[2]) Ret {
                const regs = packArgs(&params, .{ p0, p1, p2 });
                return unpackReturn(Ret, callRawImport(name, in_regs, regs));
            }
        },
        4 => struct {
            fn call(p0: params[0], p1: params[1], p2: params[2], p3: params[3]) Ret {
                const regs = packArgs(&params, .{ p0, p1, p2, p3 });
                return unpackReturn(Ret, callRawImport(name, in_regs, regs));
            }
        },
        5 => struct {
            fn call(p0: params[0], p1: params[1], p2: params[2], p3: params[3], p4: params[4]) Ret {
                const regs = packArgs(&params, .{ p0, p1, p2, p3, p4 });
                return unpackReturn(Ret, callRawImport(name, in_regs, regs));
            }
        },
        6 => struct {
            fn call(p0: params[0], p1: params[1], p2: params[2], p3: params[3], p4: params[4], p5: params[5]) Ret {
                const regs = packArgs(&params, .{ p0, p1, p2, p3, p4, p5 });
                return unpackReturn(Ret, callRawImport(name, in_regs, regs));
            }
        },
        else => @compileError("too many PVM function parameters: " ++ name),
    };
}

// TODO @cheme useless or bad function, just pass variadic len Reg, if we reduce
// number of Reg in proto let s do it properly.
fn invokeExport(comptime F: type, comptime impl: *const F, regs: [6]Reg) ReturnTy {
    const args = unpackArgs(F, regs);
    const result = @call(.auto, impl, args);
    return packReturn(@typeInfo(F).@"fn".return_type.?, result);
}

/// Generate raw C-callconv export trampolines for `F` with exact register
/// arity. Each trampoline unpacks registers into typed arguments (slices from
/// pointer+length pairs), calls the plain logic function, and packs the result.
fn ExportImpl(comptime F: type, comptime impl: *const F) type {
    return struct {
        fn call0() callconv(.c) ReturnTy {
            const regs: [6]Reg = .{ 0, 0, 0, 0, 0, 0 };
            return invokeExport(F, impl, regs);
        }
        fn call1(a0: Reg) callconv(.c) ReturnTy {
            const regs: [6]Reg = .{ a0, 0, 0, 0, 0, 0 };
            return invokeExport(F, impl, regs);
        }
        fn call2(a0: Reg, a1: Reg) callconv(.c) ReturnTy {
            const regs: [6]Reg = .{ a0, a1, 0, 0, 0, 0 };
            return invokeExport(F, impl, regs);
        }
        fn call3(a0: Reg, a1: Reg, a2: Reg) callconv(.c) ReturnTy {
            const regs: [6]Reg = .{ a0, a1, a2, 0, 0, 0 };
            return invokeExport(F, impl, regs);
        }
        fn call4(a0: Reg, a1: Reg, a2: Reg, a3: Reg) callconv(.c) ReturnTy {
            const regs: [6]Reg = .{ a0, a1, a2, a3, 0, 0 };
            return invokeExport(F, impl, regs);
        }
        fn call5(a0: Reg, a1: Reg, a2: Reg, a3: Reg, a4: Reg) callconv(.c) ReturnTy {
            const regs: [6]Reg = .{ a0, a1, a2, a3, a4, 0 };
            return invokeExport(F, impl, regs);
        }
        fn call6(a0: Reg, a1: Reg, a2: Reg, a3: Reg, a4: Reg, a5: Reg) callconv(.c) ReturnTy {
            const regs: [6]Reg = .{ a0, a1, a2, a3, a4, a5 };
            return invokeExport(F, impl, regs);
        }
    };
}

fn exportTrampoline(comptime in_regs: u8, comptime E: type) *const rawTrampolineType(in_regs) {
    return switch (in_regs) {
        0 => &E.call0,
        1 => &E.call1,
        2 => &E.call2,
        3 => &E.call3,
        4 => &E.call4,
        5 => &E.call5,
        6 => &E.call6,
        else => @compileError("too many input registers"),
    };
}

/// Assembly trampoline for an import: executes the PVM `ecalli` external call
/// using the metadata symbol and returns to the caller with the result in the
/// output registers.
fn importTrampolineAsm(comptime name: []const u8) []const u8 {
    return ".pushsection .text\n" ++
        ".globl " ++ name ++ "_trampoline\n" ++
        ".type " ++ name ++ "_trampoline, @function\n" ++
        name ++ "_trampoline:\n" ++
        ".insn r 0xb, 0, 0, zero, zero, zero\n" ++
        ".8byte " ++ name ++ "_METADATA\n" ++
        "ret\n" ++
        ".size " ++ name ++ "_trampoline, .-" ++ name ++ "_trampoline\n" ++
        ".popsection\n";
}

/// Emit the note section entry and exported metadata/trampoline symbols for a
/// generated import or export (skipped in native tests).
// TODO @cheme fn returning type should start uppercase...
// TODO @cheme replace is_import by an enum
fn registerAbi(comptime name: []const u8, comptime is_import: bool, comptime input_regs: u8, comptime output_regs: u8, comptime tramp_ptr: anytype) type {
    const meta = externMetadataEnc(.{
        .version = 1,
        .flags = 0,
        .symbol = name,
        .input_regs = input_regs,
        .output_regs = output_regs,
        .index = null,
        .extras = &.{},
    });
    return struct {
        pub const metadata_symbol: []const u8 = name;
        pub const metadata_enc: @TypeOf(meta) = meta;
        comptime {
            if (!builtin.is_test) {
                const padding = if (riscv32) "" else "\n.4byte 0\n";
                const section = if (is_import) polkavm_import_section else polkavm_export_section;
                asm (".pushsection " ++ section ++ ",\"Ra\",@note\n" ++
                        "\n.byte 0x01" ++
                        "\nauipc zero, %pcrel_hi(" ++ name ++ "_METADATA)" ++ padding ++
                        "\nauipc zero, %pcrel_hi(" ++ name ++ "_trampoline)" ++ padding ++
                        "\n.popsection\n");
                if (is_import) {
                    asm (importTrampolineAsm(name));
                } else {
                    @export(tramp_ptr, .{ .name = name ++ "_trampoline", .linkage = .strong });
                }
                @export(&metadata_enc, .{ .name = name ++ "_METADATA", .section = ".polkavm_metadata_dyn", .linkage = .strong });
            }
        }
    };
}

/// Generate an import type from its name and typed logic signature:
/// `servicez.Import("get_third_number", fn () u32)`.
/// Register counts are derived from the signature types; a slice parameter is
/// passed as its pointer and length registers.
pub fn Import(comptime name: []const u8, comptime Sig: type) type {
    const sig_info = switch (@typeInfo(Sig)) {
        .@"fn" => |f| f,
        else => @compileError("Import expects a function type"),
    };
    if (!std.meta.eql(sig_info.attrs.@"callconv", .auto)) {
        @compileError("import signature '" ++ name ++ "' must not use callconv(.c); only the generated trampoline does");
    }
    const F = LogicFn(Sig);
    const counts = signatureRegs(F);
    if (counts.in > 6) @compileError("too many input registers for import " ++ name);
    if (counts.out > 2) @compileError("too many output registers for import " ++ name);
    const Impl = ImportImpl(name, F);
    const ABI = registerAbi(name, true, counts.in, counts.out, &Impl.call);
    return struct {
        pub const trampoline = &Impl.call;
        pub const metadata_symbol: []const u8 = name;
        pub const metadata_enc = ABI.metadata_enc;
        // TODO @cheme remove this field or the two previous one, redundant
        pub const abi = ABI;
    };
}

/// Generate an export type from its name and plain logic function pointer:
/// `servicez.Export("add_numbers", &addNumbers)`.
/// The logic function must not use `callconv(.c)`; the generated trampoline
/// is the C-callconv entry point and maps slice parameters to pointer+length
/// register pairs.
pub fn Export(comptime name: []const u8, comptime impl: anytype) type {
    const PtrTy = @TypeOf(impl);
    const child = switch (@typeInfo(PtrTy)) {
        .pointer => |p| p.child,
        else => @compileError("Export expects a function pointer"),
    };
    const sig_info = switch (@typeInfo(child)) {
        .@"fn" => |f| f,
        else => @compileError("Export expects a function pointer"),
    };
    if (!std.meta.eql(sig_info.attrs.@"callconv", .auto)) {
        @compileError("export logic function '" ++ name ++ "' must not use callconv(.c); only the generated trampoline does");
    }
    const F = LogicFn(child);
    const counts = signatureRegs(F);
    if (counts.in > 6) @compileError("too many input registers for export " ++ name);
    if (counts.out > 2) @compileError("too many output registers for export " ++ name);
    const E = ExportImpl(F, @ptrCast(impl));
    const tramp = exportTrampoline(counts.in, E);
    const ABI = registerAbi(name, false, counts.in, counts.out, tramp);
    return struct {
        // TODO @cheme likely useless -> rem
        pub const logic = impl;
        pub const trampoline = tramp;
        pub const metadata_symbol: []const u8 = name;
        pub const metadata_enc = ABI.metadata_enc;
        // TODO @cheme remove this field or the two previous one, redundant
        pub const abi = ABI;
    };
}

/// Reference every generated declaration type so its self-registration
/// comptime block runs. Call inside a `comptime` block.
// TODO @cheme zig style naming should not be starting with uppercase...
pub fn Declarations(comptime types: []const type) void {
    for (types) |T| {
        _ = T;
    }
}

test "slice registers pack pointer and length" {
    const data = [_]u8{ 1, 2, 3 };
    const s: []const u8 = &data;
    const regs = packArgs(&.{ []const u8, u32 }, .{ s, 7 });
    try std.testing.expectEqual(@as(Reg, @intCast(@intFromPtr(s.ptr))), regs[0]);
    try std.testing.expectEqual(@as(Reg, 3), regs[1]);
    try std.testing.expectEqual(@as(Reg, 7), regs[2]);

    const back = regsToSlice([]const u8, regs[0], regs[1]);
    try std.testing.expectEqualSlices(u8, s, back);
    const empty = regsToSlice([]const u8, 0, 0);
    try std.testing.expectEqual(@as(usize, 0), empty.len);
}

test "wide integer registers pack low then high" {
    if (comptime @bitSizeOf(Reg) == 64) {
        const v: u128 = 0x112233445566778899aabbccddeeff00;
        const parts = wideToRegs(u128, v);
        try std.testing.expectEqual(@as(Reg, 0x99aabbccddeeff00), parts[0]);
        try std.testing.expectEqual(@as(Reg, 0x1122334455667788), parts[1]);
        try std.testing.expectEqual(v, regsToWide(u128, parts[0], parts[1]));
    }
}

test "enum registers use tag value" {
    const Fmt = enum(u2) { toml = 0, json = 1, _ };
    const ImportFmt = Import("test_import_format", fn ([]const u8, Fmt) u32);
    const data = [_]u8{ 1, 2, 3 };
    const result = ImportFmt.trampoline(&data, Fmt.json);
    const expected: ReturnTy = @as(ReturnTy, @intCast(@intFromPtr(&data))) + 3 + 1;
    try std.testing.expectEqual(expected, result);

    const Impl = struct {
        fn render(encoded: []const u8, format: Fmt) u32 {
            _ = encoded;
            return @backingInt(format);
        }
    };
    const Render = Export("test_export_format", &Impl.render);
    const packed_result = Render.trampoline(@intCast(@intFromPtr(&data)), data.len, 1);
    try std.testing.expectEqual(@as(ReturnTy, 1), packed_result);
}

test "export trampoline unpacks slices and packs scalar return" {
    const Impl = struct {
        fn sumSlice(s: []const u8) u32 {
            var total: u32 = 0;
            for (s) |b| total +%= b;
            return total;
        }
    };
    const SumSliceTest = Export("sum_slice_test", &Impl.sumSlice);
    const data = [_]u8{ 1, 2, 3 };
    const result = SumSliceTest.trampoline(@intCast(@intFromPtr(&data)), data.len);
    try std.testing.expectEqual(@as(ReturnTy, 6), result);
    try std.testing.expectEqual(@as(u32, 6), Impl.sumSlice(&data));
}

test "import trampoline packs slices as pointer and length" {
    const ImportSliceTest = Import("test_import_slice", fn ([]const u8, u32) u32);
    const data = [_]u8{ 1, 2, 3 };
    const result = ImportSliceTest.trampoline(&data, 7);
    const expected: ReturnTy = @as(ReturnTy, @intCast(@intFromPtr(&data))) + 3 + 7;
    try std.testing.expectEqual(expected, result);
}
