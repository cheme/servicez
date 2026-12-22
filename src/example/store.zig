//! Merkle-proven external data store, ported from the `jam_public` tutorial
//! state store (`token-ledger-state-v2/src/merkle.rs`).
//!
//! Fixed-size binary tree (TREE_DEPTH = 15) with BLAKE2b-512 truncated to the
//! first 32 bytes, matching `blake2b_simd::State::new()` usage in jam_public.
//! Keys map to tree indices via `treeIndexFromKey`; leaves hash the value hash
//! together with the key. Proofs are fixed-size sibling paths plus the value
//! hash, so Rust hosts and Zig guests agree on a 512-byte encoding.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Hash = [32]u8;
pub const EMPTY_HASH: Hash = @splat(0);
pub const TREE_DEPTH: usize = 15;
pub const TREE_SIZE: usize = 1 << TREE_DEPTH;
pub const TREE_HASHES: usize = (TREE_SIZE * 2) - 1;
pub const TreeIndex = u16;

/// Encoded proof: 32-byte value hash followed by TREE_DEPTH 32-byte siblings.
pub const proof_size: usize = 32 + TREE_DEPTH * 32;

pub const Proof = struct {
    value: Hash,
    siblings: [TREE_DEPTH]Hash,

    pub fn encode(self: Proof) [proof_size]u8 {
        var out: [proof_size]u8 = undefined;
        @memcpy(out[0..32], self.value[0..]);
        for (self.siblings, 0..) |sibling, i| {
            const start = 32 + i * 32;
            @memcpy(out[start .. start + 32], sibling[0..]);
        }
        return out;
    }

    pub fn decode(bytes: []const u8) ?Proof {
        if (bytes.len != proof_size) return null;
        var proof: Proof = undefined;
        @memcpy(proof.value[0..], bytes[0..32]);
        for (0..TREE_DEPTH) |i| {
            const start = 32 + i * 32;
            @memcpy(proof.siblings[i][0..], bytes[start .. start + 32]);
        }
        return proof;
    }
};

/// BLAKE2b-512 over the concatenation of all parts, truncated to 32 bytes.
/// Empty input (or all-empty parts) hashes to EMPTY_HASH.
pub fn hashMultiple(parts: []const []const u8) Hash {
    var all_empty = true;
    for (parts) |part| {
        if (part.len != 0) {
            all_empty = false;
            break;
        }
    }
    if (parts.len == 0 or all_empty) return EMPTY_HASH;

    var hasher = std.crypto.hash.blake2.Blake2b512.init(.{});
    for (parts) |part| hasher.update(part);
    var out: [64]u8 = undefined;
    hasher.final(&out);
    return out[0..32].*;
}

pub fn hashPair(h1: Hash, h2: Hash) Hash {
    if (std.mem.eql(u8, h1[0..], EMPTY_HASH[0..]) and std.mem.eql(u8, h2[0..], EMPTY_HASH[0..])) {
        return EMPTY_HASH;
    }
    return hashMultiple(&.{ h1[0..], h2[0..] });
}

pub fn treeIndexFromKey(key: []const u8) TreeIndex {
    const hash = hashMultiple(&.{key});
    return @as(TreeIndex, hash[0]) | (@as(TreeIndex, hash[1] & 0xfe) << 8);
}

pub fn leafHash(value: Hash, key: []const u8) Hash {
    return hashMultiple(&.{ value[0..], key });
}

/// Verify that `key` maps to `proof.value` in the tree with `root`.
pub fn verifyProof(root: Hash, key: []const u8, proof: Proof) bool {
    var hash = leafHash(proof.value, key);
    var at = treeIndexFromKey(key);
    for (0..TREE_DEPTH) |depth| {
        if (at % 2 == 0) {
            hash = hashPair(hash, proof.siblings[depth]);
        } else {
            hash = hashPair(proof.siblings[depth], hash);
        }
        at /= 2;
    }
    return std.mem.eql(u8, hash[0..], root[0..]);
}

pub const MerkleTree = struct {
    hashes: std.AutoHashMap(TreeIndex, Hash),

    pub fn init(allocator: Allocator) MerkleTree {
        return .{ .hashes = std.AutoHashMap(TreeIndex, Hash).init(allocator) };
    }

    pub fn deinit(self: *MerkleTree) void {
        self.hashes.deinit();
    }

    pub fn getHash(self: *const MerkleTree, ix: TreeIndex) Hash {
        return self.hashes.get(ix) orelse EMPTY_HASH;
    }

    pub fn root(self: *const MerkleTree) Hash {
        return self.getHash(@intCast(TREE_HASHES - 1));
    }

    pub fn insert(self: *MerkleTree, ix: TreeIndex, value_hash: Hash) !void {
        var hash = value_hash;
        var at = ix;
        var offset: TreeIndex = 0;
        for (0..TREE_DEPTH) |depth| {
            try self.hashes.put(offset + at, hash);
            if (at % 2 == 0) {
                hash = hashPair(hash, self.getHash(offset + at + 1));
            } else {
                hash = hashPair(self.getHash(offset + at - 1), hash);
            }
            const shift: u6 = @intCast(TREE_DEPTH - depth);
            const step: TreeIndex = @intCast(@as(usize, 1) << shift);
            offset += step;
            at /= 2;
        }
        try self.hashes.put(offset + at, hash);
    }
};

const Entry = struct {
    // TODO @cheme allocated keys, could be some smallvec like impl
    key: []u8,
    value: Hash,
};

/// Full store used by hosts/tests: entries plus merkle tree, can produce proofs.
/// TODO @cheme put allocator out (use as unmangaed, also allow two different alloc?).
pub const Store = struct {
    allocator: Allocator,
    tree: MerkleTree,
    entries: std.AutoHashMap(TreeIndex, Entry),

    pub fn init(allocator: Allocator) Store {
        return .{
            .allocator = allocator,
            .tree = MerkleTree.init(allocator),
            .entries = std.AutoHashMap(TreeIndex, Entry).init(allocator),
        };
    }

    pub fn deinit(self: *Store) void {
        var it = self.entries.valueIterator();
        while (it.next()) |entry| self.allocator.free(entry.key);
        self.entries.deinit();
        self.tree.deinit();
    }

    pub fn set(self: *Store, key: []const u8, value: Hash) !void {
        const ix = treeIndexFromKey(key);
        const gop = try self.entries.getOrPut(ix);
        if (gop.found_existing) {
            if (!std.mem.eql(u8, gop.value_ptr.key, key)) return error.KeyCollision;
            gop.value_ptr.value = value;
        } else {
            const owned = try self.allocator.dupe(u8, key);
            gop.value_ptr.* = .{ .key = owned, .value = value };
        }
        try self.tree.insert(ix, leafHash(value, key));
    }

    pub fn get(self: *const Store, key: []const u8) ?Hash {
        const ix = treeIndexFromKey(key);
        const entry = self.entries.get(ix) orelse return null;
        if (!std.mem.eql(u8, entry.key, key)) return null;
        return entry.value;
    }

    pub fn root(self: *const Store) Hash {
        return self.tree.root();
    }

    pub fn prove(self: *const Store, key: []const u8) ?Proof {
        const ix = treeIndexFromKey(key);
        const entry = self.entries.get(ix) orelse return null;
        if (!std.mem.eql(u8, entry.key, key)) return null;

        var proof = Proof{
            .value = entry.value,
            .siblings = undefined,
        };
        var at = ix;
        var offset: TreeIndex = 0;
        for (0..TREE_DEPTH) |depth| {
            if (at % 2 == 0) {
                proof.siblings[depth] = self.tree.getHash(offset + at + 1);
            } else {
                proof.siblings[depth] = self.tree.getHash(offset + at - 1);
            }
            const shift: u6 = @intCast(TREE_DEPTH - depth);
            const step: TreeIndex = @intCast(@as(usize, 1) << shift);
            offset += step;
            at /= 2;
        }
        return proof;
    }
};

test "blake2b hash multiple matches blake2b_simd first 32 bytes" {
    const expected = [_]u8{
        0xe4, 0xcf, 0xa3, 0x9a, 0x3d, 0x37, 0xbe, 0x31,
        0xc5, 0x96, 0x09, 0xe8, 0x07, 0x97, 0x07, 0x99,
        0xca, 0xa6, 0x8a, 0x19, 0xbf, 0xaa, 0x15, 0x13,
        0x5f, 0x16, 0x50, 0x85, 0xe0, 0x1d, 0x41, 0xa6,
    };
    const hash = hashMultiple(&.{"hello"});
    try std.testing.expectEqualSlices(u8, &expected, &hash);
    try std.testing.expectEqualSlices(u8, &EMPTY_HASH, &hashMultiple(&.{}));
}

test "store proves pvm blob existence and updates root on register" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const empty_root = store.root();
    try std.testing.expectEqualSlices(u8, &EMPTY_HASH, &empty_root);

    const blob_hash = hashMultiple(&.{"slh-dsa-verify pvm blob bytes"});
    try store.set("slh-dsa-verify", blob_hash);

    const root0 = store.root();
    try std.testing.expect(!std.mem.eql(u8, root0[0..], EMPTY_HASH[0..]));
    const got = store.get("slh-dsa-verify").?;
    try std.testing.expectEqualSlices(u8, &blob_hash, &got);

    const proof = store.prove("slh-dsa-verify").?;
    try std.testing.expect(verifyProof(root0, "slh-dsa-verify", proof));

    const encoded = proof.encode();
    const decoded = Proof.decode(&encoded).?;
    try std.testing.expect(verifyProof(root0, "slh-dsa-verify", decoded));
    const short: []const u8 = encoded[0 .. encoded.len - 1];
    try std.testing.expect(Proof.decode(short) == null);

    // Wrong key, root, value or sibling must fail.
    try std.testing.expect(!verifyProof(root0, "jam-render", decoded));
    var bad_root = root0;
    bad_root[0] ^= 0x01;
    try std.testing.expect(!verifyProof(bad_root, "slh-dsa-verify", decoded));
    var bad_proof = decoded;
    bad_proof.value[0] ^= 0x01;
    try std.testing.expect(!verifyProof(root0, "slh-dsa-verify", bad_proof));
    var bad_sibling = decoded;
    bad_sibling.siblings[3][0] ^= 0x01;
    try std.testing.expect(!verifyProof(root0, "slh-dsa-verify", bad_sibling));

    // Registering a dependency updates the store and produces a new root.
    try store.set("dep:slh-dsa-verify", blob_hash);
    const root1 = store.root();
    try std.testing.expect(!std.mem.eql(u8, root0[0..], root1[0..]));
    // The old proof is for the old root and must not verify against the new one.
    try std.testing.expect(!verifyProof(root1, "slh-dsa-verify", decoded));
    const proof1 = store.prove("slh-dsa-verify").?;
    try std.testing.expect(verifyProof(root1, "slh-dsa-verify", proof1));
    try std.testing.expect(store.prove("unknown") == null);
}
