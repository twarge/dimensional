// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// The round numbers a drag goes by, and which of them the hand is told of.
struct DragStepsTests {
    @Test func theStepAndTheMarkSuitTheView() {
        // A millimeter six points wide: steps of one, marks every five.
        #expect(DragSteps.step(unitsPerPoint: 1.0 / 6) == 1)
        #expect(DragSteps.mark(unitsPerPoint: 1.0 / 6) == 5)
        // Zoomed far out, both are coarser; far in, finer.
        #expect(DragSteps.step(unitsPerPoint: 2) == 10)
        #expect(DragSteps.mark(unitsPerPoint: 2) == 50)
        #expect(DragSteps.step(unitsPerPoint: 0.001) == 0.01)
        #expect(DragSteps.mark(unitsPerPoint: 0.001) == 0.05)
        // A mark is always a whole number of steps.
        for perPoint in [0.0007, 0.003, 0.02, 0.11, 0.6, 3, 17] {
            let step = DragSteps.step(unitsPerPoint: perPoint), mark = DragSteps.mark(unitsPerPoint: perPoint)
            #expect(mark >= step)
            #expect(abs((mark / step).rounded() - mark / step) < 1e-9)
        }
    }

    @Test func aMarkIsFeltOnArrivingAndNotAgainWhileOnIt() {
        // An eighth of a turn, among steps of five degrees.
        #expect(DragSteps.landed(from: 40, to: 45, on: 45))
        #expect(!DragSteps.landed(from: 45, to: 45, on: 45))
        #expect(!DragSteps.landed(from: 45, to: 50, on: 45))
        #expect(DragSteps.landed(from: 95, to: 90, on: 45))
        // Back where it began is a mark too, and so is the far side of it.
        #expect(DragSteps.landed(from: 5, to: 0, on: 45))
        #expect(DragSteps.landed(from: -40, to: -45, on: 45))
        // From one mark straight onto the next.
        #expect(DragSteps.landed(from: 10, to: 20, on: 10))
        // What arithmetic leaves of a step does not hide a mark, or make one.
        #expect(DragSteps.landed(from: 44.999, to: 45.0000001, on: 45))
        #expect(!DragSteps.landed(from: 40, to: 44, on: 45))
    }

    @Test func anArrowIsCaughtByAMarkAndHeldALittleFurther() {
        // Ten points to the millimeter: marks on whole fives, caught from
        // four points off and held to six.
        let perPoint = 0.1
        #expect(DragSteps.mark(unitsPerPoint: perPoint) == 5)
        // Clear of a mark, it comes out in tenths.
        var pulled = DragSteps.caught(3.4123, from: 3.2, unitsPerPoint: perPoint, fine: 0.1)
        #expect(pulled.value == 3.4 && !pulled.landed)
        // Within four points, the mark has it, and says so once.
        pulled = DragSteps.caught(4.65, from: 4.5, unitsPerPoint: perPoint, fine: 0.1)
        #expect(pulled.value == 5 && pulled.landed)
        pulled = DragSteps.caught(5.2, from: 5, unitsPerPoint: perPoint, fine: 0.1)
        #expect(pulled.value == 5 && !pulled.landed)
        // Held as far as six points, which would not have caught it.
        pulled = DragSteps.caught(5.56, from: 5, unitsPerPoint: perPoint, fine: 0.1)
        #expect(pulled.value == 5 && !pulled.landed)
        pulled = DragSteps.caught(5.56, from: 5.7, unitsPerPoint: perPoint, fine: 0.1)
        #expect(pulled.value == 5.6 && !pulled.landed)
        // Let go past that.
        pulled = DragSteps.caught(5.7, from: 5, unitsPerPoint: perPoint, fine: 0.1)
        #expect(pulled.value == 5.7 && !pulled.landed)
        // Zero is a mark, from either side.
        pulled = DragSteps.caught(-0.3, from: -0.6, unitsPerPoint: perPoint, fine: 0.1)
        #expect(pulled.value == 0 && pulled.landed)

        // Zoomed far out there is no mark near, and it is as it was: tenths.
        pulled = DragSteps.caught(23.71, from: 20, unitsPerPoint: 0.5, fine: 0.1)
        #expect(pulled.value == 23.7 && !pulled.landed)
        // Zoomed far in the marks are whole millimeters and no finer, and
        // arriving on one by a tenth is still arriving.
        #expect(DragSteps.mark(unitsPerPoint: 0.001) < 1)
        pulled = DragSteps.caught(2.96, from: 2.9, unitsPerPoint: 0.001, fine: 0.1)
        #expect(pulled.value == 3 && pulled.landed)
        pulled = DragSteps.caught(2.94, from: 3, unitsPerPoint: 0.001, fine: 0.1)
        #expect(pulled.value == 2.9 && !pulled.landed)
        // A spacing that comes out in halves has its marks on fives.
        pulled = DragSteps.caught(20.3, from: 21, unitsPerPoint: 0.1, fine: 0.5)
        #expect(pulled.value == 20 && pulled.landed)
        pulled = DragSteps.caught(21.2, from: 20, unitsPerPoint: 0.1, fine: 0.5)
        #expect(pulled.value == 21 && !pulled.landed)
    }

    /// A handle's drag goes by whole steps from where it began, which is
    /// zero, and as it is asked with no step.
    @Test func aDragGoesByWholeStepsFromWhereItBegan() {
        #expect(DragSteps.stepped(7.4, by: 5) == 5)
        #expect(DragSteps.stepped(7.6, by: 5) == 10)
        #expect(DragSteps.stepped(-7.6, by: 5) == -10)
        #expect(DragSteps.stepped(20, by: 15) == 15 && DragSteps.stepped(24, by: 15) == 30)
        // Zero is zero, and not less than nothing.
        #expect(DragSteps.stepped(-2.4, by: 5).sign == .plus)
        // With no step, which is what the freeing key asks, it is as asked.
        #expect(DragSteps.stepped(7.4, by: nil) == 7.4)
        #expect(DragSteps.stepped(7.4, by: 0) == 7.4)
    }

    /// A slide is stepped along each axis its handle slides on, and along
    /// no other; lined up with something, only along what that left free.
    @Test func aSlideIsSteppedAlongItsAxesAndOnlyWhereItIsFree() {
        let x = SIMD3<Double>(1, 0, 0), y = SIMD3<Double>(0, 1, 0)
        let slide = SIMD3<Double>(7.4, -3.1, 0.7)
        #expect(DragSteps.stepped(slide, along: [x], by: 5) == SIMD3(5, -3.1, 0.7))
        #expect(DragSteps.stepped(slide, along: [x, y], by: 5) == SIMD3(5, -5, 0.7))
        #expect(DragSteps.stepped(slide, along: [x, y], by: nil) == slide)
        // A snap has fixed it along x: that is the snap's, and y is stepped.
        #expect(DragSteps.stepped(slide, along: [x, y], by: 5, free: [y]) == SIMD3(7.4, -5, 0.7))
        // Fixed every way, it is where the snap put it.
        #expect(DragSteps.stepped(slide, along: [x, y], by: 5, free: []) == slide)
        // Free along a line that is on neither axis, neither is stepped.
        let askew = simd_normalize(SIMD3<Double>(1, 1, 0))
        #expect(DragSteps.stepped(slide, along: [x, y], by: 5, free: [askew]) == slide)
        // Axes that are not the document's: 7.4 along one a sixth of a turn round.
        let tilted = SIMD3<Double>(cos(.pi / 6), sin(.pi / 6), 0)
        #expect(simd_distance(DragSteps.stepped(tilted * 7.4, along: [tilted], by: 5), tilted * 5) < 1e-12)
    }

    /// The size of a step as it is chosen and kept: zero kept is the size
    /// that suits the view, less is none, and anything else is the size.
    @Test func aStepSizeIsKeptAsANumber() {
        #expect(StepSize(stored: 0) == .automatic && StepSize(stored: -1) == .off && StepSize(stored: 2.5) == .every(2.5))
        for size in [StepSize.automatic, .off, .every(0.5), .every(15)] { #expect(StepSize(stored: size.stored) == size) }
        #expect(StepSize.automatic.size(automatic: 1) == 1)
        #expect(StepSize.off.size(automatic: 1) == nil)
        #expect(StepSize.every(5).size(automatic: 1) == 5)
        // A size that is no size is the view's.
        #expect(StepSize.every(0).size(automatic: 1) == 1 && StepSize(stored: StepSize.every(-3).stored) == .automatic)
    }
}
