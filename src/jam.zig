//! Jam related structs and jam-codec stream rendering.

const std = @import("std");
const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;
const scale = @import("scale.zig");
const utils = @import("utils.zig");
const BoundedArray = utils.BoundedArray;
const FName = utils.FName;
const DecodeError = scale.DecodeError;

pub const AuthParam = ArrayList(u8);

pub const Authorization = ArrayList(u8);

pub const WorkPayload = ArrayList(u8);

pub const CodeHash = [32]u8;

pub const HeaderHash = [32]u8;

pub const StateRootHash = [32]u8;

pub const BeefyRootHash = [32]u8;

pub const WorkPackageHash = [32]u8;

pub const CoreIndex = u16;

pub const ServiceId = u32;

pub const Slot = u32;

pub const Gas = u64;

// TODO if it gets big change workpackage items container.
pub const max_workitems_per_package = 4;

pub const AuthParams = struct {
    const Self = @This();
    param: AuthParam,
    package: WorkPackage,
    core: CoreIndex,
    pub fn deinit(self: *Self, alloc: Allocator) void {
        self.param.deinit(alloc);
        self.package.deinit(alloc);
    }
};

pub const WorkPackage = struct {
    const Self = @This();
    version: u32,
    authorization: Authorization,
    auth_code_host: ServiceId,
    authorizer: Authorizer,
    context: RefineContext,
    items: BoundedArray(WorkItem, max_workitems_per_package),
    // TODO deinit should be automated.
    pub fn deinit(self: *Self, alloc: Allocator) void {
        self.authorization.deinit(alloc);
        self.authorizer.deinit(alloc);
        for (self.items.slice()) |item| {
            @constCast(&item).deinit(alloc);
        }
    }
};

pub const Authorizer = struct {
    const Self = @This();
    code_hash: CodeHash,
    param: AuthParam,
    pub fn deinit(self: *Self, alloc: Allocator) void {
        self.param.deinit(alloc);
    }
};

pub const RefineContext = struct {
    const Self = @This();
    anchor: HeaderHash,
    state_root: StateRootHash,
    beefy_root: BeefyRootHash,
    lookup_anchor: HeaderHash,
    lookup_anchor_slot: Slot,
    prerequisite: ?WorkPackageHash,
};

pub const WorkItem = struct {
    const Self = @This();
    service: ServiceId,
    code_hash: CodeHash,
    payload: WorkPayload,
    gas_limit: Gas,
    pub fn deinit(self: *Self, alloc: Allocator) void {
        self.payload.deinit(alloc);
    }
};

// TODO @cheme dsa primitives should be under example or guest too
/// Signature size of the SLH-DSA-SHAKE-128f verifier guest.
pub const slh_dsa_signature_length = 17088;

// TODO @cheme dsa primitives should be under example or guest too
/// Wrapper rendered by the signed jam-codec service: the encoded AuthParams
/// followed by the raw SLH-DSA signature bytes.
pub const SignedAuthParams = struct {
    data: AuthParams,
    signature: [slh_dsa_signature_length]u8,
};

// TODO @cheme this should be under scale.zig: likely redundant with another impl or is
// it the polkavm specific scheme?
// /// JAM compact integer encoding (leading-ones prefix), as used by the Rust
/// `jam-codec` crate. This differs from the legacy SCALE compact encoding in
/// `scale.zig`.
pub const CompactInt = struct {
    fn compactExtraBytes(x: u64) usize {
        var l: usize = 0;
        while (l < 8) : (l += 1) {
            if (x < (@as(u64, 1) << @intCast(7 * (l + 1)))) return l;
        }
        return 8;
    }

    pub fn decode(comptime L: u16, in: *std.Io.Reader) !@Int(.unsigned, L) {
        const prefix = try in.takeByte();
        const l: usize = @intCast(@clz(~prefix));
        var buf: [8]u8 = @splat(0);
        if (l > 0) {
            const n = try in.readSliceShort(buf[0..l]);
            if (n != l) return DecodeError.NotEnoughBytes;
        }
        var x: u64 = std.mem.readInt(u64, &buf, .little);
        if (l < 8) {
            const mask: u8 = @as(u8, 0x7f) >> @as(u3, @intCast(l));
            const high: u64 = @as(u64, prefix & mask) << @as(u6, @intCast(8 * l));
            x |= high;
        }
        if (compactExtraBytes(x) != l) return DecodeError.InvalidEncoding;
        if (L < 64) {
            const max: u64 = std.math.maxInt(@Int(.unsigned, L));
            if (x > max) return DecodeError.InvalidEncoding;
        }
        return @intCast(x);
    }

    pub fn encode(comptime L: u16, val: @Int(.unsigned, L), out: *std.Io.Writer) !void {
        const x: u64 = @intCast(val);
        const l = compactExtraBytes(x);
        if (l == 8) {
            try out.writeByte(0xff);
            try out.writeInt(u64, x, .little);
            return;
        }
        const shift: u3 = @intCast(l);
        const high: u8 = @intCast(x >> @as(u6, @intCast(8 * l)));
        const prefix: u8 = ~(@as(u8, 0xff) >> shift) | high;
        try out.writeByte(prefix);
        if (l > 0) {
            var buf: [8]u8 = undefined;
            std.mem.writeInt(u64, &buf, x, .little);
            try out.writeAll(buf[0..l]);
        }
    }
};

// TODO @cheme under util
fn isBoundedArray(comptime T: type) bool {
    return utils.isFnType(T, BoundedArray);
}

// TODO @cheme under util
fn boundedArrayElem(comptime T: type) type {
    const field_types = @typeInfo(T).@"struct".field_types;
    return @typeInfo(field_types[0]).array.child;
}

// TODO @cheme under util
fn isByteSeq(comptime T: type) bool {
    if (T == ArrayList(u8)) return true;
    switch (@typeInfo(T)) {
        .array => |a| return a.child == u8,
        else => {},
    }
    if (isBoundedArray(T)) return boundedArrayElem(T) == u8;
    return false;
}

// TODO @cheme under util
fn isStruct(comptime T: type) bool {
    if (isBoundedArray(T)) return false;
    if (T == ArrayList(u8)) return false;
    return switch (@typeInfo(T)) {
        .@"struct" => true,
        else => false,
    };
}

// TODO @cheme under util
fn isOptional(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .optional => true,
        else => false,
    };
}

// TODO @cheme under util
fn isArrayContainer(comptime T: type) bool {
    if (isBoundedArray(T)) return !isByteSeq(T);
    return switch (@typeInfo(T)) {
        .array => |a| a.child != u8,
        else => false,
    };
}

// TODO @cheme under util
fn structFieldCount(comptime T: type) comptime_int {
    return @typeInfo(T).@"struct".field_names.len;
}

// TODO @cheme those container, stato and output format under example for display to other format.
const ContainerKind = enum { root, object, array };

const Container = struct {
    kind: ContainerKind,
    first: bool = true,
    seq_len: usize = 0,
};

// TODO @cheme ok for example only, is there a tests to check it errors properly if over this (even if test
// have something clean).
const max_render_depth = 16;

/// Validate that `format` is an enum with `toml` and `json` variants and
/// return whether JSON output was selected. The format enum lives in example
/// code; the jam library only relies on these variant names.
pub fn isJsonFormat(format: anytype) bool {
    const Format = @TypeOf(format);
    switch (@typeInfo(Format)) {
        .@"enum" => {},
        else => @compileError("output format must be an enum"),
    }
    if (!@hasField(Format, "toml") or !@hasField(Format, "json")) {
        @compileError("output format enum must define 'toml' and 'json' variants");
    }
    return format == .json;
}

const State = struct {
    in: *std.Io.Reader,
    out: *std.Io.Writer,
    json: bool,
    stack: [max_render_depth]Container = undefined,
    stack_len: usize = 0,

    fn init(format: anytype, in: *std.Io.Reader, out: *std.Io.Writer) State {
        var st = State{
            .in = in,
            .out = out,
            .json = isJsonFormat(format),
            .stack = undefined,
            .stack_len = 1,
        };
        // TODO @cheme, likely root is useless (empty stack is root, maybe a bool to know if close, any may not worth three variant enum...).
        st.stack[0] = .{ .kind = .root, .first = true };
        return st;
    }

    fn push(self: *State, container: Container) !void {
        if (self.stack_len >= max_render_depth) return DecodeError.InvalidEncoding;
        self.stack[self.stack_len] = container;
        self.stack_len += 1;
    }

    fn writeIndent(self: *State, depth: usize) !void {
        // TODO @cheme tab?
        for (0..depth) |_| try self.out.writeAll("  ");
    }

    /// Indentation for a member of the currently open container, or for a
    /// closing tag after the container has been popped.
    fn indentDepth(self: *State) usize {
        if (self.json) return self.stack_len * 2;
        return if (self.stack_len == 0) 0 else (self.stack_len - 1) * 2;
    }

    fn beginMember(self: *State) !void {
        const c = &self.stack[self.stack_len - 1];
        if (self.json) {
            if (!c.first) try self.out.writeByte(',');
            try self.out.writeByte('\n');
            try self.writeIndent(self.indentDepth());
            c.first = false;
            return;
        }
        switch (c.kind) {
            .root => {
                if (!c.first) try self.out.writeByte('\n');
                c.first = false;
            },
            .object, .array => {
                if (!c.first) try self.out.writeByte(',');
                try self.out.writeByte('\n');
                try self.writeIndent(self.indentDepth());
                c.first = false;
            },
        }
    }

    fn writeKey(self: *State, name: []const u8) !void {
        if (self.json) {
            try self.out.writeByte('"');
            try self.out.writeAll(name);
            try self.out.writeAll("\": ");
        } else {
            try self.out.writeAll(name);
            try self.out.writeAll(" = ");
        }
    }

    fn openObject(self: *State) !void {
        try self.out.writeByte('{');
        try self.push(.{ .kind = .object, .first = true });
    }

    fn openArray(self: *State) !void {
        try self.out.writeByte('[');
        try self.push(.{ .kind = .array, .first = true });
    }

    fn closeContainers(self: *State, count: usize) !void {
        var n = count;
        while (n > 0) : (n -= 1) {
            if (self.stack_len == 0) return DecodeError.InvalidEncoding;
            self.stack_len -= 1;
            const c = self.stack[self.stack_len];
            switch (c.kind) {
                .root => {
                    if (self.json) {
                        try self.out.writeByte('\n');
                        try self.writeIndent(0);
                        try self.out.writeByte('}');
                    }
                },
                .object => {
                    try self.out.writeByte('\n');
                    try self.writeIndent(self.indentDepth());
                    try self.out.writeByte('}');
                },
                .array => {
                    if (!c.first) {
                        try self.out.writeByte('\n');
                        try self.writeIndent(self.indentDepth());
                    }
                    try self.out.writeByte(']');
                },
            }
        }
    }

    // TODO @cheme confusing naming
    fn writeHexBytes(self: *State, size: usize) !void {
        try self.out.writeAll("\"0x");
        var buf: [64]u8 = undefined;
        var remaining = size;
        const hex = "0123456789abcdef";
        while (remaining > 0) {
            const chunk = @min(remaining, buf.len);
            const n = try self.in.readSliceShort(buf[0..chunk]);
            if (n != chunk) return DecodeError.NotEnoughBytes;
            for (buf[0..n]) |b| {
                try self.out.writeByte(hex[b >> 4]);
                try self.out.writeByte(hex[b & 0x0f]);
            }
            remaining -= chunk;
        }
        try self.out.writeByte('"');
    }
};

// TODO @cheme typeApply as initially written is not strictly scale, should put scale under a streamcodec directory and have this
// api in the rout of streamcodec lib with scale being an impl and possibly those toml/json instead of being in example.
/// Stream callback for `scale.typeApply`. It renders directly from the input
/// reader to the output writer and never stores decoded data.
fn Renderer(comptime T: type) type {
    return struct {
        const Self = @This();
        st: *State,
        pending_closes: usize = 0,
        field_name: ?[]const u8 = null,

        fn openValue(self: Self, comptime C: type, close_after: usize) !Renderer(C) {
            if (comptime isStruct(C) and structFieldCount(C) == 0) {
                try self.st.out.writeAll("{}");
                try self.st.closeContainers(close_after);
                return Renderer(C){ .st = self.st, .pending_closes = 0 };
            }
            if (comptime isArrayContainer(C)) {
                try self.st.openArray();
                return Renderer(C){ .st = self.st, .pending_closes = 1 + close_after };
            }
            if (comptime isStruct(C)) {
                try self.st.openObject();
                return Renderer(C){ .st = self.st, .pending_closes = 1 + close_after };
            }
            return Renderer(C){ .st = self.st, .pending_closes = close_after };
        }

        pub fn onStartSeq(self: Self) anyerror!?usize {
            const size = try CompactInt.decode(32, self.st.in);
            if (comptime isByteSeq(T)) return @intCast(size);
            if (size == 0) {
                try self.st.closeContainers(self.pending_closes);
                return 0;
            }
            self.st.stack[self.st.stack_len - 1].seq_len = @intCast(size);
            return @intCast(size);
        }

        pub fn onByteSeq(self: Self, size: usize) anyerror!void {
            try self.st.writeHexBytes(size);
            try self.st.closeContainers(self.pending_closes);
        }

        pub fn onInt(self: Self, comptime bits: comptime_int) anyerror!void {
            _ = bits;
            const info = switch (@typeInfo(T)) {
                .int => |i| i,
                else => unreachable,
            };
            if (info.bits % 8 == 0) {
                const val = try self.st.in.takeInt(T, .little);
                try self.st.out.print("{d}", .{val});
            } else {
                const bytes = @divCeil(info.bits, 8);
                const Unsigned = @Int(.unsigned, 8 * bytes);
                const raw = try self.st.in.takeInt(Unsigned, .little);
                if (raw > @as(Unsigned, std.math.maxInt(T))) return DecodeError.InvalidEncoding;
                const val: T = @intCast(raw);
                try self.st.out.print("{d}", .{val});
            }
            try self.st.closeContainers(self.pending_closes);
        }

        pub fn onField(self: Self, comptime name: FName, comptime C: type) anyerror!Renderer(C) {
            const last = comptime blk: {
                const field_names = @typeInfo(T).@"struct".field_names;
                break :blk std.mem.eql(u8, field_names[field_names.len - 1], name);
            };
            const close_after = if (last) self.pending_closes else 0;

            if (comptime isOptional(C)) {
                return Renderer(C){ .st = self.st, .pending_closes = close_after, .field_name = name };
            }

            try self.st.beginMember();
            try self.st.writeKey(name);
            return self.openValue(C, close_after);
        }

        pub inline fn deinitFieldOnErr(self: Self, comptime name: FName, C: type) void {
            _ = .{ self, name, C };
        }

        pub fn onSeq(self: Self, i: usize, comptime C: type) anyerror!Renderer(C) {
            const container = &self.st.stack[self.st.stack_len - 1];
            const last = i + 1 == container.seq_len;
            const close_after = if (last) self.pending_closes else 0;
            try self.st.beginMember();
            return self.openValue(C, close_after);
        }

        pub inline fn deinitSeqOnErr(self: Self, i: usize, C: type) void {
            _ = .{ self, i, C };
        }

        pub fn onOption(self: Self, comptime C: type) anyerror!?Renderer(C) {
            const tag = try self.st.in.takeByte();
            switch (tag) {
                0 => {
                    if (self.st.json) {
                        try self.st.beginMember();
                        if (self.field_name) |name| try self.st.writeKey(name);
                        try self.st.out.writeAll("null");
                    }
                    try self.st.closeContainers(self.pending_closes);
                    return null;
                },
                1 => {
                    try self.st.beginMember();
                    if (self.field_name) |name| try self.st.writeKey(name);
                    return try self.openValue(C, self.pending_closes);
                },
                else => return DecodeError.InvalidEncoding,
            }
        }
    };
}

/// Render any type supported by `scale.typeApply` from a jam-codec stream.
pub fn renderType(
    comptime T: type,
    format: anytype,
    in: *std.Io.Reader,
    out: *std.Io.Writer,
) !void {
    var st = State.init(format, in, out);
    if (st.json) try out.writeByte('{');
    var renderer = Renderer(T){ .st = &st, .pending_closes = 1 };
    try scale.typeApply(T, &renderer);
    try out.writeByte('\n');
}

/// Decode jam-codec encoded `AuthParams` as a stream and render TOML or JSON.
pub fn render(format: anytype, in: *std.Io.Reader, out: *std.Io.Writer) !void {
    return renderType(AuthParams, format, in, out);
}

/// Decode jam-codec encoded `SignedAuthParams` as a stream and render TOML or
/// JSON.
pub fn renderSigned(format: anytype, in: *std.Io.Reader, out: *std.Io.Writer) !void {
    return renderType(SignedAuthParams, format, in, out);
}

// TODO @cheme move it to example output_format
const TestFormat = enum { toml, json };

test "compact int matches jam-codec encoding" {
    const cases = .{
        .{ @as(u64, 0), &[_]u8{0x00} },
        .{ 1, &[_]u8{0x01} },
        .{ 63, &[_]u8{0x3f} },
        .{ 64, &[_]u8{0x40} },
        .{ 127, &[_]u8{0x7f} },
        .{ 128, &[_]u8{ 0x80, 0x80 } },
        .{ 16383, &[_]u8{ 0xbf, 0xff } },
        .{ 16384, &[_]u8{ 0xc0, 0x00, 0x40 } },
        .{ 1073741823, &[_]u8{ 0xf0, 0xff, 0xff, 0xff, 0x3f } },
        .{ 1073741824, &[_]u8{ 0xf0, 0x00, 0x00, 0x00, 0x40 } },
        .{ @as(u64, 1) << 32, &[_]u8{ 0xf1, 0x00, 0x00, 0x00, 0x00 } },
        .{ @as(u64, 1) << 56, &[_]u8{ 0xff, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01 } },
        .{ std.math.maxInt(u64), &[_]u8{ 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff } },
    };
    inline for (cases) |c| {
        const value: u64 = c[0];
        const expected: []const u8 = c[1];
        var encoded: [16]u8 = undefined;
        var out = std.Io.Writer.fixed(&encoded);
        try CompactInt.encode(64, value, &out);
        try std.testing.expectEqualSlices(u8, expected, out.buffered());
        var in = std.Io.Reader.fixed(expected);
        try std.testing.expectEqual(value, try CompactInt.decode(64, &in));
    }
    // Non-canonical multi-byte encoding must be rejected.
    var bad = std.Io.Reader.fixed(&[_]u8{ 0x80, 0x00 });
    try std.testing.expectError(DecodeError.InvalidEncoding, CompactInt.decode(64, &bad));
}

test "render jam-codec auth params as toml and json" {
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

    var toml_in = std.Io.Reader.fixed(&encoded);
    var toml_buf: [8192]u8 = undefined;
    var toml_out = std.Io.Writer.fixed(&toml_buf);
    try render(TestFormat.toml, &toml_in, &toml_out);
    const toml = toml_out.buffered();
    try std.testing.expect(std.mem.indexOf(u8, toml, "param = \"0x617574682d706172616d\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, toml, "version = 2") != null);
    try std.testing.expect(std.mem.indexOf(u8, toml, "auth_code_host = 42") != null);
    try std.testing.expect(std.mem.indexOf(u8, toml, "lookup_anchor_slot = 1234") != null);
    try std.testing.expect(std.mem.indexOf(u8, toml, "service = 7") != null);
    try std.testing.expect(std.mem.indexOf(u8, toml, "service = 9") != null);
    try std.testing.expect(std.mem.indexOf(u8, toml, "gas_limit = 5000000") != null);
    try std.testing.expect(std.mem.indexOf(u8, toml, "core = 3") != null);

    var json_in = std.Io.Reader.fixed(&encoded);
    var json_buf: [8192]u8 = undefined;
    var json_out = std.Io.Writer.fixed(&json_buf);
    try render(TestFormat.json, &json_in, &json_out);
    const json = json_out.buffered();
    try std.testing.expect(std.mem.indexOf(u8, json, "\"param\": \"0x617574682d706172616d\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"version\": 2") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"prerequisite\": \"0x2525252525252525252525252525252525252525252525252525252525252525\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"service\": 7") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"core\": 3") != null);
    try std.testing.expectEqual(@as(u8, '}'), json[json.len - 2]);
}

test "render optional prerequisite absent" {
    // Minimal jam-codec AuthParams with empty param, version 0, empty
    // authorization, zero authorizer, zero context, no items, core 0.
    const encoded = [_]u8{
        0, // param len 0
        0, 0, 0, 0, // version 0
        0, // authorization len 0
        0, 0, 0, 0, // auth_code_host 0
        0, 0, 0, 0, 0, 0, 0, 0, // code_hash 32 bytes
        0, 0, 0, 0, 0, 0, 0, 0, //
        0, 0, 0, 0, 0, 0, 0, 0, //
        0, 0, 0, 0, 0, 0, 0, 0, //
        0, // authorizer param len 0
        0, 0, 0, 0, 0, 0, 0, 0, // anchor 32
        0, 0, 0, 0, 0, 0, 0, 0, //
        0, 0, 0, 0, 0, 0, 0, 0, //
        0, 0, 0, 0, 0, 0, 0, 0, //
        0, 0, 0, 0, 0, 0, 0, 0, // state_root 32
        0, 0, 0, 0, 0, 0, 0, 0, //
        0, 0, 0, 0, 0, 0, 0, 0, //
        0, 0, 0, 0, 0, 0, 0, 0, //
        0, 0, 0, 0, 0, 0, 0, 0, // beefy_root 32
        0, 0, 0, 0, 0, 0, 0, 0, //
        0, 0, 0, 0, 0, 0, 0, 0, //
        0, 0, 0, 0, 0, 0, 0, 0, //
        0, 0, 0, 0, 0, 0, 0, 0, // lookup_anchor 32
        0, 0, 0, 0, 0, 0, 0, 0, //
        0, 0, 0, 0, 0, 0, 0, 0, //
        0, 0, 0, 0, 0, 0, 0, 0, //
        0, 0, 0, 0, // lookup_anchor_slot 0
        0, // prerequisite None
        0, // items len 0
        0, 0, // core 0
    };

    var toml_in = std.Io.Reader.fixed(&encoded);
    var toml_buf: [4096]u8 = undefined;
    var toml_out = std.Io.Writer.fixed(&toml_buf);
    try render(TestFormat.toml, &toml_in, &toml_out);
    const toml = toml_out.buffered();
    try std.testing.expect(std.mem.indexOf(u8, toml, "prerequisite") == null);
    try std.testing.expect(std.mem.indexOf(u8, toml, "items = []") != null);

    var json_in = std.Io.Reader.fixed(&encoded);
    var json_buf: [4096]u8 = undefined;
    var json_out = std.Io.Writer.fixed(&json_buf);
    try render(TestFormat.json, &json_in, &json_out);
    const json = json_out.buffered();
    try std.testing.expect(std.mem.indexOf(u8, json, "\"prerequisite\": null") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"items\": []") != null);
}

test "render signed auth params wrapper" {
    const data: [179]u8 = @splat(0);
    var encoded: [data.len + slh_dsa_signature_length]u8 = undefined;
    @memcpy(encoded[0..data.len], &data);
    @memset(encoded[data.len..], 0xcd);

    var toml_in = std.Io.Reader.fixed(&encoded);
    var toml_buf: [65536]u8 = undefined;
    var toml_out = std.Io.Writer.fixed(&toml_buf);
    try renderSigned(TestFormat.toml, &toml_in, &toml_out);
    const toml = toml_out.buffered();
    try std.testing.expect(std.mem.indexOf(u8, toml, "data = {") != null);
    try std.testing.expect(std.mem.indexOf(u8, toml, "signature = \"0xcdcd") != null);
    try std.testing.expect(std.mem.indexOf(u8, toml, "core = 0") != null);

    var json_in = std.Io.Reader.fixed(&encoded);
    var json_buf: [65536]u8 = undefined;
    var json_out = std.Io.Writer.fixed(&json_buf);
    try renderSigned(TestFormat.json, &json_in, &json_out);
    const json = json_out.buffered();
    try std.testing.expect(std.mem.indexOf(u8, json, "\"data\": {") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"signature\": \"0xcdcd") != null);
}
