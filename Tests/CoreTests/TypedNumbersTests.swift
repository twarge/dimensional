// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

@testable import DimensionalCore
import Testing

/// What the inspector's fields say of a number, and make of one typed.
@Suite struct TypedNumbersTests {
    /// A plain number is shown to so many places, unless that leaves too
    /// little of it.
    @Test(arguments: [
        (0, 6, "0"), (17.944, 6, "17.944"), (0.7071067811865476, 4, "0.7071"), (1234.5678912, 4, "1234.5679"),
        (-7.5260568e-6, 6, "-7.5260568e-6"), (-7.2065825e-8, 6, "-7.2065825e-8"), (5.1234567890123e-13, 6, "5.1234568e-13"),
        (0.0123456789, 4, "0.012345679"), (0.00002, 4, "2e-5"), (0.03, 4, "0.03"), (0.0300000000001, 4, "0.03"),
        (6.02214076e23, 4, "6.0221408e23"), (100_000, 4, "100000"),
    ])
    func aPlainNumberIsShownWhateverItsSize(value: Double, places: Int, shown: String) {
        #expect(TypedNumbers.plain(value, places: places) == shown)
    }

    /// A length keeps to its places: what is smaller is nothing to it.
    @Test func aMeasureIsShownToItsPlaces() {
        #expect(TypedNumbers.measure(1.6e-9) == "0")
        #expect(TypedNumbers.measure(12.34567) == "12.3457")
        #expect(TypedNumbers.list([5, 20.5], isMeasure: true) == "5, 20.5")
        #expect(TypedNumbers.list([486.1, 3e-9]) == "486.1, 3e-9")
    }

    /// What a field shows of a small number can be typed back into it.
    @Test(arguments: [-7.2065825e-8, 5.1234e-13, 2.5e15, 0.012345])
    func aNumberShownIsReadAsItself(value: Double) throws {
        #expect(try Calculator.entry(TypedNumbers.plain(value)).value == value)
    }

    /// A small constant typed over another is a change; arithmetic's own
    /// loss is not.
    @Test func smallNumbersDiffer() {
        #expect(TypedNumbers.differ(6e-13, 5e-13))
        #expect(TypedNumbers.differ(0, 5e-13))
        #expect(!TypedNumbers.differ(0, 0))
        #expect(!TypedNumbers.differ(0.1 + 0.2, 0.3))
    }

    /// A table is given back as it was, however small its numbers, and one
    /// with a line that is not two numbers is not taken at all: `1.5 × 10⁻⁹`
    /// was read as 1.5.
    @Test func aTableIsReadAsItIsWritten() {
        let rows: [SIMD2<Double>] = [[20, 1.5e-9], [80, 0.0123456789012], [2_000_000, 3e-12]]
        #expect(TypedNumbers.table(rows) == "20  1.5e-9\n80  0.0123456789012\n2000000  3e-12")
        #expect(TypedNumbers.rows(in: TypedNumbers.table(rows)) == rows)
        #expect(TypedNumbers.rows(in: "20, 0.01\n\n80\t0.04\n") == [[20, 0.01], [80, 0.04]])
        for wrong in ["20 1.5 × 10⁻⁹\n80 0.04", "20 0.01\n80", "20 0.01 3\n80 0.04", "20 nan\n80 0.04"] {
            #expect(TypedNumbers.rows(in: wrong) == nil, "\(wrong)")
        }
    }
}
