import Foundation

/// Just enough arithmetic for signing in: whole numbers without a sign, for 2048 bits and a bit more.
/// CryptoKit has no SRP and no public big numbers.
///
/// Not constant in time. It runs on the person's own phone for one sign-in, nobody else can measure it there.
nonisolated struct BigNumber: Equatable, Comparable {
    /// The lowest first, without zeros at the end.
    private var limbs: [UInt32]

    private init(limbs: [UInt32]) {
        self.limbs = limbs
        while self.limbs.last == 0 { self.limbs.removeLast() }
    }

    init(_ value: UInt32) { self.init(limbs: [value]) }

    /// The highest byte first, as it goes over the wire.
    init(_ data: Data) {
        var limbs = [UInt32](repeating: 0, count: (data.count + 3) / 4)
        for (place, byte) in data.reversed().enumerated() { limbs[place / 4] |= UInt32(byte) << UInt32(8 * (place % 4)) }
        self.init(limbs: limbs)
    }

    init(hex: String) {
        let digits = Array((hex.count % 2 == 0 ? hex : "0" + hex).utf8)
        func value(_ digit: UInt8) -> UInt8 { digit < 58 ? digit - 48 : (digit | 32) - 87 }
        self.init(Data(stride(from: 0, to: digits.count, by: 2).map { value(digits[$0]) << 4 | value(digits[$0 + 1]) }))
    }

    var isZero: Bool { limbs.isEmpty }

    /// As short as possible.
    var data: Data {
        var bytes = limbs.flatMap { limb in (0..<4).map { UInt8(truncatingIfNeeded: limb >> UInt32(8 * $0)) } }
        while bytes.last == 0 { bytes.removeLast() }
        return Data(bytes.reversed())
    }

    /// With zeros in front.
    func data(length: Int) -> Data {
        let short = data
        return Data(repeating: 0, count: max(0, length - short.count)) + short
    }

    static func < (a: BigNumber, b: BigNumber) -> Bool {
        if a.limbs.count != b.limbs.count { return a.limbs.count < b.limbs.count }
        for (x, y) in zip(a.limbs.reversed(), b.limbs.reversed()) where x != y { return x < y }
        return false
    }

    static func + (a: BigNumber, b: BigNumber) -> BigNumber {
        var sum: [UInt32] = []
        var carry: UInt64 = 0
        for place in 0..<max(a.limbs.count, b.limbs.count) {
            carry += (place < a.limbs.count ? UInt64(a.limbs[place]) : 0) + (place < b.limbs.count ? UInt64(b.limbs[place]) : 0)
            sum.append(UInt32(truncatingIfNeeded: carry))
            carry >>= 32
        }
        sum.append(UInt32(carry))
        return BigNumber(limbs: sum)
    }

    /// `a` has to be the larger one.
    static func - (a: BigNumber, b: BigNumber) -> BigNumber {
        precondition(a >= b)
        var rest = a.limbs
        var borrow: Int64 = 0
        for place in rest.indices {
            var value = Int64(rest[place]) - (place < b.limbs.count ? Int64(b.limbs[place]) : 0) - borrow
            borrow = value < 0 ? 1 : 0
            if value < 0 { value += 1 << 32 }
            rest[place] = UInt32(value)
        }
        return BigNumber(limbs: rest)
    }

    static func * (a: BigNumber, b: BigNumber) -> BigNumber {
        guard !a.isZero, !b.isZero else { return BigNumber(0) }
        var result = [UInt32](repeating: 0, count: a.limbs.count + b.limbs.count)
        a.limbs.withUnsafeBufferPointer { a in
            b.limbs.withUnsafeBufferPointer { b in
                result.withUnsafeMutableBufferPointer { result in
                    for i in a.indices {
                        var carry: UInt64 = 0
                        for j in b.indices {
                            carry += UInt64(a[i]) * UInt64(b[j]) + UInt64(result[i + j])
                            result[i + j] = UInt32(truncatingIfNeeded: carry)
                            carry >>= 32
                        }
                        result[i + b.count] = UInt32(carry)
                    }
                }
            }
        }
        return BigNumber(limbs: result)
    }

    /// Long division after Knuth, only the rest is needed.
    static func % (a: BigNumber, b: BigNumber) -> BigNumber {
        precondition(!b.isZero)
        if a < b { return a }
        if b.limbs.count == 1 {
            let small = UInt64(b.limbs[0])
            return BigNumber(UInt32(a.limbs.reversed().reduce(UInt64(0)) { ($0 << 32 | UInt64($1)) % small }))
        }
        // The highest bit of the divisor has to be set, then every guess is off by two at most.
        let shift = UInt32(b.limbs.last!.leadingZeroBitCount)
        let divisor = b.shiftedUp(shift, extra: false)
        var rest = a.shiftedUp(shift, extra: true)
        let n = divisor.count
        let top = UInt64(divisor[n - 1]), second = UInt64(divisor[n - 2])
        for j in stride(from: rest.count - n - 1, through: 0, by: -1) {
            let high = UInt64(rest[j + n]) << 32 | UInt64(rest[j + n - 1])
            var guess = high / top
            var left = high % top
            while guess >> 32 != 0 || guess * second > (left << 32 | UInt64(rest[j + n - 2])) {
                guess -= 1
                left += top
                if left >> 32 != 0 { break }
            }
            var borrow: Int64 = 0
            var carry: UInt64 = 0
            for i in 0..<n {
                carry += guess * UInt64(divisor[i])
                let value = Int64(rest[i + j]) - borrow - Int64(carry & 0xFFFF_FFFF)
                rest[i + j] = UInt32(truncatingIfNeeded: value)
                borrow = value < 0 ? 1 : 0
                carry >>= 32
            }
            let last = Int64(rest[j + n]) - borrow - Int64(carry)
            rest[j + n] = UInt32(truncatingIfNeeded: last)
            if last < 0 {
                // One too many, so one goes back.
                var back: UInt64 = 0
                for i in 0..<n {
                    back += UInt64(rest[i + j]) + UInt64(divisor[i])
                    rest[i + j] = UInt32(truncatingIfNeeded: back)
                    back >>= 32
                }
                rest[j + n] = rest[j + n] &+ UInt32(back)
            }
        }
        var result = Array(rest[0..<n])
        if shift > 0 {
            for i in 0..<n { result[i] = result[i] >> shift | (i + 1 < n ? result[i + 1] << (32 - shift) : 0) }
        }
        return BigNumber(limbs: result)
    }

    private func shiftedUp(_ shift: UInt32, extra: Bool) -> [UInt32] {
        var result: [UInt32] = []
        var carry: UInt32 = 0
        for limb in limbs {
            result.append(limb << shift | carry)
            carry = shift == 0 ? 0 : limb >> (32 - shift)
        }
        if extra { result.append(carry) }
        return result
    }

    func power(_ exponent: BigNumber, modulo: BigNumber) -> BigNumber {
        var result = BigNumber(1) % modulo
        let base = self % modulo
        for limb in exponent.limbs.reversed() {
            for bit in stride(from: 31, through: 0, by: -1) {
                result = result * result % modulo
                if limb >> UInt32(bit) & 1 == 1 { result = result * base % modulo }
            }
        }
        return result
    }
}
