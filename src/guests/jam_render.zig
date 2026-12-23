//! Render jam-codec encoded `AuthParams` as TOML or JSON.
//!
//! Input is streamed from guest memory through `src/jam.zig` into a writer
//! whose drain calls `corevm_yield_console_data_ext`; no decoded tree is kept
//! in memory.

const std = @import("std");
const builtin = @import("builtin");
const servicez = @import("servicez");
const jam = servicez.jam;

const ExternMetadata = servicez.ExternMetadata;
const ReturnTy = servicez.ReturnTy;
const Reg = servicez.Reg;
const Writer = std.Io.Writer;

/// Scratch memory provided to host, to be filled with jam-codec bytes.
const scratch_len: usize = 64 * 1024;
var scratch: [scratch_len]u8 = undefined;

const WriteConsoleData = struct {
    pub const metadata_symbol: []const u8 = "corevm_yield_console_data_ext";
    pub const metadata_enc = servicez.externMetadataEnc(metadata);
    const metadata = ExternMetadata{
        .version = 1,
        .flags = 0,
        .symbol = metadata_symbol,
        .input_regs = 3, // TODO @cheme should be four
        .output_regs = 0,
        .index = null,
        .extras = &.{},
    };

    pub fn trampoline(
        stream: Reg,
        address: Reg,
        len: Reg,
        a3: Reg,
        a4: Reg,
        a5: Reg,
    ) callconv(.c) ReturnTy {
        return asm volatile (".insn r 0xb, 0, 0, zero, zero, zero\n\n.8byte " ++ metadata_symbol ++ "_METADATA\n\n"
            : [ret] "={A0}" (-> ReturnTy),
            : [stream] "{A0}" (stream),
              [address] "{A1}" (address),
              [len] "{A2}" (len),
              [a3] "{A3}" (a3),
              [a4] "{A4}" (a4),
              [a5] "{A5}" (a5),
            : .{});
    }
};

fn writeConsoleData(stream: servicez.ConsoleStream, bytes: []const u8) void {
    if (bytes.len == 0) return;
    const bytes_ptr: *const u8 = @ptrCast(bytes);
    _ = WriteConsoleData.trampoline(
        @intCast(@backingInt(stream)),
        @intCast(@intFromPtr(bytes_ptr)),
        @intCast(bytes.len),
        0,
        0,
        0,
    );
}

fn consoleDrain(w: *Writer, data: []const []const u8, splat: usize) Writer.Error!usize {
    try consoleFlush(w);
    if (data.len == 0) return 0;

    var written: usize = 0;
    for (data[0 .. data.len - 1]) |d| {
        writeConsoleData(.stdout, d);
        written += d.len;
    }
    for (0..splat) |_| {
        writeConsoleData(.stdout, data[data.len - 1]);
        written += data[data.len - 1].len;
    }
    return written;
}

fn consoleFlush(w: *Writer) Writer.Error!void {
    writeConsoleData(.stdout, w.buffer[0..w.end]);
    w.end = 0;
}

fn consoleWriter(buffer: []u8) Writer {
    return .{
        .vtable = &.{
            .drain = consoleDrain,
            .flush = consoleFlush,
            .rebase = Writer.failingRebase,
        },
        .buffer = buffer,
    };
}

const JamRenderExt = struct {
    pub const metadata_symbol: []const u8 = "jam_render_ext";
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

    /// a0 = pointer to jam-codec bytes, a1 = byte length, a2 = output format
    /// (0 = TOML, 1 = JSON). Returns 0 on success, 1 for an invalid format,
    /// 2 for a decoding error, 3 for an output error.
    pub fn trampoline(
        a0: Reg,
        a1: Reg,
        a2: Reg,
        a3: Reg,
        a4: Reg,
        a5: Reg,
    ) callconv(.c) ReturnTy {
        _ = .{ a3, a4, a5 };
        // TODO @cheme return an enum casted to reg, this is terrible (get at least proper error codes).
        if (a2 > std.math.maxInt(u32)) return 1;
        const format = jam.OutputFormat.fromInt(@intCast(a2)) orelse return 1;

        const len: usize = @intCast(a1);
        const encoded: []const u8 = if (len == 0) &.{} else blk: {
            const ptr: [*]const u8 = @ptrFromInt(@as(usize, @intCast(a0)));
            break :blk ptr[0..len];
        };

        var in_reader = std.Io.Reader.fixed(encoded);
        var out_buf: [256]u8 = undefined;
        var out_writer = consoleWriter(&out_buf);
        // TODO render should be generic over its imp aka current renderType, this render function need to be
        // rename to renderAuth. Generally , the service should have type as param, and type be a schema, probably
        // simpler here to just rename render to renderAuth.
        jam.render(format, &in_reader, &out_writer) catch return 2;
        out_writer.flush() catch return 3;
        return 0;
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

    /// a0 = pointer to jam-codec bytes of SignedAuthParams (AuthParams
    /// followed by the fixed-size SLH-DSA signature), a1 = byte length,
    /// a2 = output format (0 = TOML, 1 = JSON).
    pub fn trampoline(
        a0: Reg,
        a1: Reg,
        a2: Reg,
        a3: Reg,
        a4: Reg,
        a5: Reg,
    ) callconv(.c) ReturnTy {
        _ = .{ a3, a4, a5 };
        if (a2 > std.math.maxInt(u32)) return 1;
        const format = jam.OutputFormat.fromInt(@intCast(a2)) orelse return 1;

        const len: usize = @intCast(a1);
        const encoded: []const u8 = if (len == 0) &.{} else blk: {
            const ptr: [*]const u8 = @ptrFromInt(@as(usize, @intCast(a0)));
            break :blk ptr[0..len];
        };

        var in_reader = std.Io.Reader.fixed(encoded);
        var out_buf: [256]u8 = undefined;
        var out_writer = consoleWriter(&out_buf);
        jam.renderSigned(format, &in_reader, &out_writer) catch return 2;
        out_writer.flush() catch return 3;
        return 0;
    }
};

const ScratchPtr = struct {
    pub const metadata_symbol: []const u8 = "jam_render_scratch_ptr";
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
    pub const metadata_symbol: []const u8 = "jam_render_scratch_len";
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

const exports: []const servicez.ExportDef = &.{
    .{ .T = JamRenderExt, .name = "jam_render_ext" },
    .{ .T = JamRenderSignedExt, .name = "jam_render_signed_ext" },
    .{ .T = ScratchPtr, .name = "jam_render_scratch_ptr" },
    .{ .T = ScratchLen, .name = "jam_render_scratch_len" },
};

test "render signed auth params" {
    // Minimal jam-codec AuthParams: 179 zero bytes.
    const data_bytes: [179]u8 = @splat(0);
    var encoded: [data_bytes.len + jam.slh_dsa_signature_length]u8 = undefined;
    @memcpy(encoded[0..data_bytes.len], &data_bytes);
    @memset(encoded[data_bytes.len..], 0xab);

    var in_reader = std.Io.Reader.fixed(&encoded);
    var buf: [65536]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buf);
    try jam.renderSigned(.toml, &in_reader, &writer);
    const rendered = writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, rendered, "data = {") != null);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "signature = \"0xabab") != null);

    var json_reader = std.Io.Reader.fixed(&encoded);
    var json_buf: [65536]u8 = undefined;
    var json_writer = std.Io.Writer.fixed(&json_buf);
    try jam.renderSigned(.json, &json_reader, &json_writer);
    const json = json_writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, json, "\"data\": {") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"signature\": \"0xabab") != null);
}

const imports: []const servicez.ExportDef = &.{
    .{ .T = WriteConsoleData, .name = "corevm_yield_console_data_ext" },
};

comptime {
    if (!builtin.is_test) {
        asm (servicez.metaExports(exports));
        asm (servicez.metaImports2(imports));
        servicez.exportExports(exports);
        servicez.exportImports(imports);
    }
}

test "render jam-codec auth params to a buffer" {
    const encoded = [_]u8{
        10,  97,  117, 116, 104, 45,  112, 97,  114, 97,  109, 2,   0,   0,   0,   19,
        97,  117, 116, 104, 111, 114, 105, 122, 97,  116, 105, 111, 110, 45,  116, 111,
        107, 101, 110, 42,  0,   0,   0,   17,  17,  17,  17,  17,  17,  17,  17,  17,
        17,  17,  17,  17,  17,  17,  17,  17,  17,  17,  17,  17,  17,  17,  17,  17,
        17,  17,  17,  17,  17,  17,  17,  3,   1,   2,   3,   33,  33,  33,  33,  33,
        33,  33,  33,  33,  33,  33,  33,  33,  33,  33,  33,  33,  33,  33,  33,  33,
        33,  33,  33,  33,  33,  33,  33,  33,  33,  33,  33,  33,  34,  34,  34,  34,
        34,  34,  34,  34,  34,  34,  34,  34,  34,  34,  34,  34,  34,  34,  34,  34,
        34,  34,  34,  34,  34,  34,  34,  34,  34,  34,  34,  34,  35,  35,  35,  35,
        35,  35,  35,  35,  35,  35,  35,  35,  35,  35,  35,  35,  35,  35,  35,  35,
        35,  35,  35,  35,  35,  35,  35,  35,  35,  35,  35,  35,  36,  36,  36,  36,
        36,  36,  36,  36,  36,  36,  36,  36,  36,  36,  36,  36,  36,  36,  36,  36,
        36,  36,  36,  36,  36,  36,  36,  36,  36,  36,  36,  36,  4,   210, 4,   0,
        0,   1,   37,  37,  37,  37,  37,  37,  37,  37,  37,  37,  37,  37,  37,  37,
        37,  37,  37,  37,  37,  37,  37,  37,  37,  37,  37,  37,  37,  37,  37,  37,
        37,  37,  2,   7,   0,   0,   0,   49,  49,  49,  49,  49,  49,  49,  49,  49,
        49,  49,  49,  49,  49,  49,  49,  49,  49,  49,  49,  49,  49,  49,  49,  49,
        49,  49,  49,  49,  49,  49,  49,  49,  11,  72,  101, 108, 108, 111, 44,  32,
        74,  65,  77,  33,  64,  75,  76,  0,   0,   0,   0,   0,   9,   0,   0,   0,
        50,  50,  50,  50,  50,  50,  50,  50,  50,  50,  50,  50,  50,  50,  50,  50,
        50,  50,  50,  50,  50,  50,  50,  50,  50,  50,  50,  50,  50,  50,  50,  50,
        4,   0,   1,   2,   250, 64,  0,   0,   0,   0,   0,   0,   0,   3,   0,
    };
    var in_reader = std.Io.Reader.fixed(&encoded);
    var buf: [8192]u8 = undefined;
    var out_writer = std.Io.Writer.fixed(&buf);
    try jam.render(.toml, &in_reader, &out_writer);
    try std.testing.expect(std.mem.indexOf(u8, out_writer.buffered(), "param = \"0x617574682d706172616d\"") != null);

    var json_reader = std.Io.Reader.fixed(&encoded);
    var json_buf: [8192]u8 = undefined;
    var json_writer = std.Io.Writer.fixed(&json_buf);
    try jam.render(.json, &json_reader, &json_writer);
    try std.testing.expect(std.mem.indexOf(u8, json_writer.buffered(), "\"param\": \"0x617574682d706172616d\"") != null);
}
