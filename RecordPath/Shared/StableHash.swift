import Foundation

/// A hash that comes out the same on every launch, unlike `Hasher`: for telling whether what
/// was worked out last time still stands.
struct StableHash {
    private(set) var value: UInt64 = 0xcbf2_9ce4_8422_2325

    mutating func mix(_ word: UInt64) {
        value = (value ^ word) &* 0x0000_0100_0000_01b3
        value ^= value >> 29
    }
    mutating func mix(_ number: Double) { mix(number.bitPattern) }
    mutating func mix(_ date: Date?) { mix(date?.timeIntervalSinceReferenceDate.bitPattern ?? 1) }
    mutating func mix(_ flag: Bool) { mix(flag ? 3 as UInt64 : 5) }
    mutating func mix(_ text: String?) {
        guard let text else { mix(7 as UInt64); return }
        for byte in text.utf8 { mix(UInt64(byte)) }
        mix(11 as UInt64)
    }
}
