import XCTest
@testable import Baranka

final class DFGTTests: XCTestCase {
    func testRangeBytes() {
        XCTAssertEqual(DFGT.range(900), [0xf8, 0x81, 0x84, 0x03, 0, 0, 0])
        XCTAssertEqual(DFGT.range(270), [0xf8, 0x81, 0x0e, 0x01, 0, 0, 0])
        XCTAssertEqual(DFGT.range(5000), DFGT.range(900))
        XCTAssertEqual(DFGT.range(1), DFGT.range(40))
    }

    func testAutocenterOff() {
        XCTAssertEqual(DFGT.autocenter(0), [[0xf5, 0, 0, 0, 0, 0, 0]])
    }

    func testAutocenterMax() {
        // Совпадает с lg4ff_set_autocenter_default при magnitude = 0xffff.
        XCTAssertEqual(DFGT.autocenter(1), [[0xfe, 0x0d, 0x07, 0x07, 0xff, 0, 0], [0x14, 0, 0, 0, 0, 0, 0]])
    }

    func testAutocenterGrows() {
        let weak = DFGT.autocenter(0.2)[0][4], strong = DFGT.autocenter(0.6)[0][4]
        XCTAssertLessThan(weak, strong)
    }

    func testConstantForce() {
        XCTAssertEqual(DFGT.constantForce(0), DFGT.stopForce)
        // Байт больше 0x80 тянет руль влево.
        XCTAssertEqual(DFGT.constantForce(-1), [0x11, 0x08, 0xff, 0x80, 0, 0, 0])
        XCTAssertEqual(DFGT.constantForce(1), [0x11, 0x08, 0x01, 0x80, 0, 0, 0])
        XCTAssertEqual(DFGT.constantForce(3), DFGT.constantForce(1))
    }

    func testCommandsAreSevenBytes() {
        let all = DFGT.switchToNative + DFGT.autocenter(0.5) + [DFGT.range(540), DFGT.constantForce(0.3), DFGT.stopForce]
        XCTAssertTrue(all.allSatisfy { $0.count == 7 })
    }
}

final class DFGTButtonsTests: XCTestCase {
    func testButtonNumbersUniqueAndInRange() {
        let numbers = DFGTButtons.groups.flatMap { $0.buttons.map(\.number) }
        XCTAssertEqual(numbers.count, Set(numbers).count)
        XCTAssertTrue(numbers.allSatisfy { (1...WheelState.buttonCount).contains($0) })
        XCTAssertEqual(DFGTButtons.unnamed, [])
    }

    func testLabels() {
        XCTAssertEqual(DFGTButtons.label(for: 1), "✕")
        XCTAssertEqual(DFGTButtons.label(for: 21), "PS")
        XCTAssertEqual(DFGTButtons.label(for: 20), "GT")
    }
}

final class WheelStateTests: XCTestCase {
    func testSteeringAngle() {
        var s = WheelState()
        s.apply(page: 1, usage: 0x30, value: 0, logicalMax: 16383)
        XCTAssertEqual(s.angle(range: 900), -450, accuracy: 0.01)
        s.apply(page: 1, usage: 0x30, value: 16383, logicalMax: 16383)
        XCTAssertEqual(s.angle(range: 900), 450, accuracy: 0.01)
        s.apply(page: 1, usage: 0x30, value: 8192, logicalMax: 16383)
        XCTAssertEqual(s.angle(range: 900), 0, accuracy: 0.1)
    }

    func testPedalsInverted() {
        var s = WheelState()
        XCTAssertEqual(s.gas, 0)
        s.apply(page: 1, usage: 0x31, value: 0)
        XCTAssertEqual(s.gas, 1)
        s.apply(page: 1, usage: 0x32, value: 128)
        XCTAssertEqual(s.brake, 127.0 / 255, accuracy: 0.001)
    }

    func testButtonsAndHat() {
        var s = WheelState()
        XCTAssertTrue(s.apply(page: 9, usage: 18, value: 1))
        XCTAssertEqual(s.buttons, [18])
        XCTAssertFalse(s.apply(page: 9, usage: 18, value: 1))
        s.apply(page: 9, usage: 18, value: 0)
        XCTAssertTrue(s.buttons.isEmpty)
        XCTAssertNil(s.hatAngle)
        s.apply(page: 1, usage: 0x39, value: 2)
        XCTAssertEqual(s.hatAngle, 90)
    }

    func testUnknownElementIgnored() {
        var s = WheelState()
        XCTAssertFalse(s.apply(page: 0xff00, usage: 1, value: 42))
        XCTAssertFalse(s.apply(page: 9, usage: 99, value: 1))
    }
}

final class BindingsTests: XCTestCase {
    func testWeaponPaddlesAreTriggersWhenArmed() {
        let b = Bindings.shared
        b.resetToDefaults()
        XCTAssertEqual(b.actions(for: [5], armed: false, gliding: false), [.gearForward])
        XCTAssertEqual(b.actions(for: [5], armed: true, gliding: false), [.rocket])
        XCTAssertEqual(b.actions(for: [12], armed: true, gliding: false), [.gun])
        XCTAssertEqual(b.actions(for: [11], armed: false, gliding: false), [])
    }

    func testShifterIsElevatorWhenGliding() {
        let b = Bindings.shared
        b.resetToDefaults()
        XCTAssertEqual(b.actions(for: [13], armed: false, gliding: false), [.gearReverse])
        XCTAssertEqual(b.actions(for: [13], armed: false, gliding: true), [.pitchUp])
        XCTAssertEqual(b.actions(for: [14], armed: true, gliding: true), [.pitchDown])
    }

    func testToggleAddsAndRemoves() {
        let b = Bindings.shared
        b.resetToDefaults()
        b.toggle(.horn, button: 7)
        XCTAssertEqual(b.buttons(.horn), [20, 7])
        b.toggle(.horn, button: 20)
        XCTAssertEqual(b.buttons(.horn), [7])
        b.resetToDefaults()
        XCTAssertEqual(b.buttons(.horn), [20])
    }
}
