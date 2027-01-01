import Foundation

/// Short pieces with a number and a length in front, as in HomeKit. Anything longer than 255 comes in several with the same number.
nonisolated struct PairingPieces {
    enum Kind: UInt8 { case identifier = 1, salt, publicKey, proof, encrypted, state, error, signature = 0x0A, info = 0x11 }

    private(set) var data = Data()

    init() {}

    mutating func add(_ kind: Kind, _ content: Data) {
        let content = Data(content)
        for start in stride(from: 0, to: max(content.count, 1), by: 255) {
            let part = content[start..<min(start + 255, content.count)]
            data += Data([kind.rawValue, UInt8(part.count)]) + part
        }
    }

    /// Kinds nobody knows are left out. Nil when it ends in the middle.
    static func read(_ data: Data) -> [Kind: Data]? {
        let bytes = [UInt8](data)
        var (result, place): ([Kind: Data], Int) = ([:], 0)
        while place + 2 <= bytes.count {
            let end = place + 2 + Int(bytes[place + 1])
            guard end <= bytes.count else { return nil }
            if let kind = Kind(rawValue: bytes[place]) { result[kind, default: Data()] += Data(bytes[(place + 2)..<end]) }
            place = end
        }
        return result
    }
}

/// Apple's compact form of a dictionary (OPACK). Only what a pairing needs: texts, data, numbers, yes and no.
nonisolated enum Opack {
    static func write(_ items: KeyValuePairs<String, Any>) -> Data {
        var data = Data([0xE0 + UInt8(items.count)])
        for (key, value) in items {
            data += text(key)
            data += (value as? Data).map { sized($0, short: 0x70, long: 0x91) } ?? text(value as? String ?? "")
        }
        return data
    }

    private static func text(_ text: String) -> Data { sized(Data(text.utf8), short: 0x40, long: 0x61) }

    private static func sized(_ content: Data, short: UInt8, long: UInt8) -> Data {
        content.count <= 0x20 ? Data([short + UInt8(content.count)]) + content
            : content.count <= 0xFF ? Data([long, UInt8(content.count)]) + content
            : Data([long + 1, UInt8(content.count & 0xFF), UInt8(content.count >> 8)]) + content
    }

    static func read(_ data: Data) -> [String: Any]? {
        var reader = Reader(bytes: [UInt8](data))
        return reader.value() as? [String: Any]
    }

    private struct Reader {
        let bytes: [UInt8]
        var place = 0
        /// Whatever came once is only pointed at the second time, such as a name that is also the model.
        var seen: [AnyHashable] = []

        mutating func number(_ size: Int) -> Int? {
            guard place + size <= bytes.count else { return nil }
            defer { place += size }
            let value = bytes[place..<(place + size)].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            return Int(exactly: value)
        }

        mutating func content(_ count: Int?) -> Data? {
            guard let count, count >= 0, count <= bytes.count - place else { return nil }
            defer { place += count }
            return Data(bytes[place..<(place + count)])
        }

        mutating func keep(_ value: AnyHashable?) -> Any? {
            guard let value else { return nil }
            if !seen.contains(value) { seen.append(value) }
            return value.base
        }

        func again(_ index: Int?) -> Any? { index.flatMap { seen.indices.contains($0) ? seen[$0].base : nil } }

        mutating func value(depth: Int = 0) -> Any? {
            guard depth < 8, let tag = number(1) else { return nil }
            switch tag {
            case 0x01: return true
            case 0x02: return false
            case 0x08...0x2F: return tag - 8
            case 0x30...0x33: return keep(number(1 << (tag - 0x30)).map(AnyHashable.init))
            case 0x35: return keep(content(4).map(AnyHashable.init))
            case 0x36: return keep(content(8).map(AnyHashable.init))
            case 0x40...0x60: return keep(content(tag - 0x40).map { AnyHashable(String(decoding: $0, as: UTF8.self)) })
            case 0x61...0x64: return keep(content(number(1 << (tag - 0x61))).map { AnyHashable(String(decoding: $0, as: UTF8.self)) })
            case 0x70...0x90: return keep(content(tag - 0x70).map(AnyHashable.init))
            case 0x91...0x94: return keep(content(number(1 << (tag - 0x91))).map(AnyHashable.init))
            case 0xA0...0xC0: return again(tag - 0xA0)
            case 0xC1...0xC4: return again(number(1 << (tag - 0xC1)))
            case 0xD0...0xDF:
                var list: [Any] = []
                while tag == 0xDF ? place < bytes.count && bytes[place] != 3 : list.count < tag - 0xD0 {
                    guard let item = value(depth: depth + 1) else { return nil }
                    list.append(item)
                }
                if tag == 0xDF { place += 1 }
                return list
            case 0xE0...0xEF:
                var (items, count): ([String: Any], Int) = ([:], 0)
                while tag == 0xEF ? place < bytes.count && bytes[place] != 3 : count < tag - 0xE0 {
                    guard let key = value(depth: depth + 1) as? String, let item = value(depth: depth + 1) else { return nil }
                    items[key] = item
                    count += 1
                }
                if tag == 0xEF { place += 1 }
                return items
            default: return nil
            }
        }
    }
}

/// SipHash-2-4. With it an iPhone recognizes a computer that it knows already.
nonisolated enum SipHash {
    static func tag(key: Data, text: String) -> Data {
        func word(_ data: Data) -> UInt64 { data.reversed().reduce(0) { $0 << 8 | UInt64($1) } }
        let (k0, k1) = (word(key.prefix(8)), word(key.dropFirst(8).prefix(8)))
        var v = [k0 ^ 0x736f6d6570736575, k1 ^ 0x646f72616e646f6d, k0 ^ 0x6c7967656e657261, k1 ^ 0x7465646279746573]
        func turn(_ x: UInt64, _ by: UInt64) -> UInt64 { x << by | x >> (64 - by) }
        func round() {
            v[0] &+= v[1]; v[1] = turn(v[1], 13) ^ v[0]; v[0] = turn(v[0], 32)
            v[2] &+= v[3]; v[3] = turn(v[3], 16) ^ v[2]
            v[0] &+= v[3]; v[3] = turn(v[3], 21) ^ v[0]
            v[2] &+= v[1]; v[1] = turn(v[1], 17) ^ v[2]; v[2] = turn(v[2], 32)
        }
        let bytes = Data(text.utf8)
        for start in stride(from: 0, through: bytes.count, by: 8) {
            var block = word(bytes.dropFirst(start).prefix(8))
            if start + 8 > bytes.count { block |= UInt64(bytes.count & 0xFF) << 56 }
            v[3] ^= block
            round(); round()
            v[0] ^= block
        }
        v[2] ^= 0xFF
        for _ in 0..<4 { round() }
        let end = v[0] ^ v[1] ^ v[2] ^ v[3]
        return Data((0..<6).map { UInt8(truncatingIfNeeded: end >> UInt64(8 * (5 - $0))) })
    }
}
