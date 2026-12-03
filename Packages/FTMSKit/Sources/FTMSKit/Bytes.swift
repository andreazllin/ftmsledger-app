/// Errors raised while decoding a GATT value.
public enum FTMSParseError: Error, Equatable, Sendable {
    /// The value was empty or shorter than its fixed header.
    case tooShort(needed: Int, available: Int)
    /// A flagged field would run off the end of the buffer.
    case truncated(field: String, needed: Int, remaining: Int)
    /// Every flagged field was read and bytes were left over.
    case trailingBytes(Int)
    /// The pace fields fit neither the one-byte nor the two-byte layout.
    case paceWidthMismatch(remaining: Int)
}

/// A little-endian cursor over a byte array.
///
/// Fixed offsets are wrong as soon as an optional field is absent, so every
/// decoder in FTMSKit walks the value with this cursor instead.
public struct ByteReader: Sendable {
    public let bytes: [UInt8]
    public private(set) var offset: Int

    public init(_ bytes: [UInt8], offset: Int = 0) {
        self.bytes = bytes
        self.offset = offset
    }

    public var remaining: Int { bytes.count - offset }
    public var isAtEnd: Bool { offset >= bytes.count }

    public mutating func u8(_ field: String = "uint8") throws(FTMSParseError) -> UInt8 {
        try need(1, field)
        defer { offset += 1 }
        return bytes[offset]
    }

    public mutating func u16(_ field: String = "uint16") throws(FTMSParseError) -> UInt16 {
        try need(2, field)
        defer { offset += 2 }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    public mutating func s16(_ field: String = "sint16") throws(FTMSParseError) -> Int16 {
        Int16(bitPattern: try u16(field))
    }

    public mutating func u24(_ field: String = "uint24") throws(FTMSParseError) -> UInt32 {
        try need(3, field)
        defer { offset += 3 }
        return UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16
    }

    public mutating func u32(_ field: String = "uint32") throws(FTMSParseError) -> UInt32 {
        try need(4, field)
        defer { offset += 4 }
        return UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
    }

    public mutating func rest() -> [UInt8] {
        defer { offset = bytes.count }
        return Array(bytes[offset...])
    }

    private func need(_ count: Int, _ field: String) throws(FTMSParseError) {
        if remaining < count {
            throw .truncated(field: field, needed: count, remaining: remaining)
        }
    }
}

/// A little-endian byte writer, used by the simulator and the control-point codec.
public struct ByteWriter: Sendable {
    public private(set) var bytes: [UInt8] = []

    public init() {}

    public mutating func u8(_ value: UInt8) { bytes.append(value) }

    public mutating func u16(_ value: UInt16) {
        bytes.append(UInt8(value & 0xFF))
        bytes.append(UInt8(value >> 8))
    }

    public mutating func s16(_ value: Int16) { u16(UInt16(bitPattern: value)) }

    public mutating func u24(_ value: UInt32) {
        bytes.append(UInt8(value & 0xFF))
        bytes.append(UInt8((value >> 8) & 0xFF))
        bytes.append(UInt8((value >> 16) & 0xFF))
    }

    public mutating func u32(_ value: UInt32) {
        u16(UInt16(value & 0xFFFF))
        u16(UInt16(value >> 16))
    }
}

/// Hex strings for fixtures and debug logs.
public enum Hex {
    /// Parses hex with optional separators: spaces, dashes, colons, or a `0x` prefix.
    public static func bytes(_ text: String) -> [UInt8]? {
        var cleaned = text
        if cleaned.hasPrefix("0x") || cleaned.hasPrefix("0X") {
            cleaned.removeFirst(2)
        }
        let digits = cleaned.unicodeScalars.filter { !" -:\t".unicodeScalars.contains($0) }
        guard digits.count.isMultiple(of: 2) else { return nil }
        var result: [UInt8] = []
        result.reserveCapacity(digits.count / 2)
        var high: UInt8?
        for scalar in digits {
            guard let nibble = nibble(scalar) else { return nil }
            if let h = high {
                result.append(h << 4 | nibble)
                high = nil
            } else {
                high = nibble
            }
        }
        return result
    }

    public static func string(_ bytes: [UInt8], separator: String = " ") -> String {
        bytes.map { byte in
            let digits = "0123456789ABCDEF".unicodeScalars.map(Character.init)
            return String([digits[Int(byte >> 4)], digits[Int(byte & 0x0F)]])
        }
        .joined(separator: separator)
    }

    private static func nibble(_ scalar: Unicode.Scalar) -> UInt8? {
        switch scalar.value {
        case 0x30...0x39: UInt8(scalar.value - 0x30)
        case 0x41...0x46: UInt8(scalar.value - 0x41 + 10)
        case 0x61...0x66: UInt8(scalar.value - 0x61 + 10)
        default: nil
        }
    }
}
