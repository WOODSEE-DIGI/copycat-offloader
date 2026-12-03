//
//  XXHash64.swift
//  CopyCatOffloader
//

import Foundation

/// Streaming XXH64 (64-bit xxHash). Non-cryptographic, designed for very fast
/// integrity checks — several times faster than MD5 on large files.
struct XXHash64 {
    private static let prime1: UInt64 = 0x9E3779B185EBCA87
    private static let prime2: UInt64 = 0xC2B2AE3D27D4EB4F
    private static let prime3: UInt64 = 0x165667B19E3779F9
    private static let prime4: UInt64 = 0x85EBCA77C2B2AE63
    private static let prime5: UInt64 = 0x27D4EB2F165667C5

    private var v1: UInt64
    private var v2: UInt64
    private var v3: UInt64
    private var v4: UInt64
    private var totalLength: UInt64 = 0
    private var buffer: [UInt8] = []

    init(seed: UInt64 = 0) {
        v1 = seed &+ Self.prime1 &+ Self.prime2
        v2 = seed &+ Self.prime2
        v3 = seed
        v4 = seed &- Self.prime1
    }

    mutating func update(_ data: Data) {
        totalLength &+= UInt64(data.count)
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            var offset = 0

            if !buffer.isEmpty {
                let take = min(32 - buffer.count, bytes.count)
                buffer.append(contentsOf: bytes[0..<take])
                offset = take
                if buffer.count == 32 {
                    consumeBlock(buffer)
                    buffer.removeAll(keepingCapacity: true)
                }
            }

            while offset + 32 <= bytes.count {
                let base = bytes.baseAddress!.advanced(by: offset)
                consumeBlock { Self.read64(base, $0) }
                offset += 32
            }

            if offset < bytes.count {
                buffer.append(contentsOf: bytes[offset...])
            }
        }
    }

    mutating func finalize() -> UInt64 {
        var hash: UInt64
        if totalLength >= 32 {
            hash = Self.rotateLeft(v1, 1)
                &+ Self.rotateLeft(v2, 7)
                &+ Self.rotateLeft(v3, 12)
                &+ Self.rotateLeft(v4, 18)
            hash = Self.mergeRound(hash, v1)
            hash = Self.mergeRound(hash, v2)
            hash = Self.mergeRound(hash, v3)
            hash = Self.mergeRound(hash, v4)
        } else {
            hash = Self.prime5 // seed is 0 in this implementation
        }
        hash &+= totalLength

        if !buffer.isEmpty {
            buffer.withUnsafeBytes { raw in
                let base = raw.baseAddress!
                var offset = 0
                while offset + 8 <= buffer.count {
                    let k1 = Self.round(0, Self.read64(base, offset))
                    hash ^= k1
                    hash = Self.rotateLeft(hash, 27) &* Self.prime1 &+ Self.prime4
                    offset += 8
                }
                if offset + 4 <= buffer.count {
                    let value = UInt32(littleEndian: base.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
                    hash ^= UInt64(value) &* Self.prime1
                    hash = Self.rotateLeft(hash, 23) &* Self.prime2 &+ Self.prime3
                    offset += 4
                }
                while offset < buffer.count {
                    hash ^= UInt64(base.load(fromByteOffset: offset, as: UInt8.self)) &* Self.prime5
                    hash = Self.rotateLeft(hash, 11) &* Self.prime1
                    offset += 1
                }
            }
        }

        hash ^= hash >> 33
        hash &*= Self.prime2
        hash ^= hash >> 29
        hash &*= Self.prime3
        hash ^= hash >> 32
        return hash
    }

    /// Convenience for one-shot hashing.
    static func hash(_ data: Data, seed: UInt64 = 0) -> UInt64 {
        var hasher = XXHash64(seed: seed)
        hasher.update(data)
        return hasher.finalize()
    }

    // MARK: - Internals

    private mutating func consumeBlock(_ block: [UInt8]) {
        block.withUnsafeBytes { raw in
            let base = raw.baseAddress!
            consumeBlock { Self.read64(base, $0) }
        }
    }

    private mutating func consumeBlock(_ read: (Int) -> UInt64) {
        v1 = Self.round(v1, read(0))
        v2 = Self.round(v2, read(8))
        v3 = Self.round(v3, read(16))
        v4 = Self.round(v4, read(24))
    }

    private static func round(_ accumulator: UInt64, _ input: UInt64) -> UInt64 {
        rotateLeft(accumulator &+ input &* prime2, 31) &* prime1
    }

    private static func mergeRound(_ accumulator: UInt64, _ value: UInt64) -> UInt64 {
        let rounded = round(0, value)
        var result = accumulator ^ rounded
        result = result &* prime1 &+ prime4
        return result
    }

    private static func rotateLeft(_ value: UInt64, _ amount: UInt64) -> UInt64 {
        (value << amount) | (value >> (64 - amount))
    }

    private static func read64(_ base: UnsafeRawPointer, _ offset: Int) -> UInt64 {
        UInt64(littleEndian: base.loadUnaligned(fromByteOffset: offset, as: UInt64.self))
    }
}

extension XXHash64 {
    /// Lowercase 16-character hexadecimal digest.
    mutating func hexDigest() -> String {
        let text = String(finalize(), radix: 16)
        return String(repeating: "0", count: max(0, 16 - text.count)) + text
    }
}
