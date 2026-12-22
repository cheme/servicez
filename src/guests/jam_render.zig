//! Render jam-codec encoded `AuthParams` as TOML or JSON.
//!
//! Input is streamed from guest memory through `src/jam.zig` into a writer
//! whose drain calls `corevm_yield_console_data_ext`; no decoded tree is kept
//! in memory.

const std = @import("std");
const builtin = @import("builtin");
const servicez = @import("servicez");
const jam = servicez.jam;
const OutputFormat = @import("example_format").OutputFormat;

const Writer = std.Io.Writer;

/// Scratch memory provided to host, to be filled with jam-codec bytes.
const scratch_len: usize = 64 * 1024;
var scratch: [scratch_len]u8 = undefined;

const WriteConsoleData = servicez.Import("corevm_yield_console_data_ext", fn (u32, []const u8) void);

fn writeConsoleData(stream: servicez.ConsoleStream, bytes: []const u8) void {
    if (bytes.len == 0) return;
    WriteConsoleData.trampoline(@intCast(@backingInt(stream)), bytes);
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

/// Renders jam-codec `AuthParams` from `encoded` as TOML or JSON.
/// Returns 0 on success, 1 for an invalid format, 2 for a decoding error,
/// 3 for an output error.
// TODO @cheme return an enum of differnt error and status, u32 is awkward
// TODO @cheme rename to RenderAuth
fn jamRenderExt(encoded: []const u8, format: OutputFormat) u32 {
    switch (format) {
        .toml, .json => {},
        _ => return 1,
    }

    var in_reader = std.Io.Reader.fixed(encoded);
    var out_buf: [256]u8 = undefined;
    var out_writer = consoleWriter(&out_buf);
    jam.render(format, &in_reader, &out_writer) catch return 2;
    out_writer.flush() catch return 3;
    return 0;
}

/// Renders a jam-codec `SignedAuthParams` (AuthParams followed by the
/// fixed-size SLH-DSA signature) from `encoded`.
fn jamRenderSignedExt(encoded: []const u8, format: OutputFormat) u32 {
    switch (format) {
        .toml, .json => {},
        _ => return 1,
    }

    var in_reader = std.Io.Reader.fixed(encoded);
    var out_buf: [256]u8 = undefined;
    var out_writer = consoleWriter(&out_buf);
    jam.renderSigned(format, &in_reader, &out_writer) catch return 2;
    out_writer.flush() catch return 3;
    return 0;
}

fn scratchPtr() u32 {
    return @truncate(@intFromPtr(&scratch));
}

fn scratchLen() u32 {
    return @intCast(scratch_len);
}

const JamRenderExt = servicez.Export("jam_render_ext", &jamRenderExt);
const JamRenderSignedExt = servicez.Export("jam_render_signed_ext", &jamRenderSignedExt);
const ScratchPtr = servicez.Export("jam_render_scratch_ptr", &scratchPtr);
const ScratchLen = servicez.Export("jam_render_scratch_len", &scratchLen);

comptime {
    if (!builtin.is_test) {
        servicez.Declarations(&.{ JamRenderExt, JamRenderSignedExt, ScratchPtr, ScratchLen, WriteConsoleData });
    }
}

test "render signed auth params" {
    // Minimal jam-codec AuthParams: 179 zero bytes.
    const data_bytes: [179]u8 = @splat(0);
    var encoded: [data_bytes.len + jam.slh_dsa_signature_length]u8 = undefined;
    @memcpy(encoded[0..data_bytes.len], &data_bytes);
    @memset(encoded[data_bytes.len..], 0xab);

    var in_reader = std.Io.Reader.fixed(&encoded);
    var buf: [65536]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buf);
    try jam.renderSigned(OutputFormat.toml, &in_reader, &writer);
    const rendered = writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, rendered, "data = {") != null);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "signature = \"0xabab") != null);

    var json_reader = std.Io.Reader.fixed(&encoded);
    var json_buf: [65536]u8 = undefined;
    var json_writer = std.Io.Writer.fixed(&json_buf);
    try jam.renderSigned(OutputFormat.json, &json_reader, &json_writer);
    const json = json_writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, json, "\"data\": {") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"signature\": \"0xabab") != null);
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
    try jam.render(OutputFormat.toml, &in_reader, &out_writer);
    try std.testing.expect(std.mem.indexOf(u8, out_writer.buffered(), "param = \"0x617574682d706172616d\"") != null);

    var json_reader = std.Io.Reader.fixed(&encoded);
    var json_buf: [8192]u8 = undefined;
    var json_writer = std.Io.Writer.fixed(&json_buf);
    try jam.render(OutputFormat.json, &json_reader, &json_writer);
    try std.testing.expect(std.mem.indexOf(u8, json_writer.buffered(), "\"param\": \"0x617574682d706172616d\"") != null);
}
