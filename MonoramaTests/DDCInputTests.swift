@testable import Monorama
import XCTest

/// DDC behaviour with an injected I2C transport, so no hardware is touched.
final class DDCInputTests: XCTestCase {
    private final class ScriptedTransport {
        var writes: [[UInt8]] = []
        var writeResult: Int32 = 0
        var defaultReply: [UInt8] = []
        var replies: [([UInt8], Int32)] = []

        func make() -> DDCTransport {
            DDCTransport(
                write: { [weak self] bytes, _, _ in
                    self?.writes.append(bytes)
                    return self?.writeResult ?? -1
                },
                read: { [weak self] length, _, _ in
                    guard let self else { return ([UInt8](repeating: 0, count: length), -1) }
                    if var next = self.replies.first {
                        self.replies.removeFirst()
                        if next.0.count < length {
                            next.0 += [UInt8](repeating: 0, count: length - next.0.count)
                        }
                        return (Array(next.0.prefix(length)), next.1)
                    }
                    var reply = self.defaultReply
                    if reply.count < length {
                        reply += [UInt8](repeating: 0, count: length - reply.count)
                    }
                    return (Array(reply.prefix(length)), 0)
                }
            )
        }
    }

    private func controller(_ transport: ScriptedTransport) -> DDCInputController {
        DDCInputController(
            readRetryDelay: 0,
            settleAfterWrite: 0
        ) { _ in
            transport.make()
        }
    }

    private let inputReply: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x60, 0x00, 0x00, 0x0E, 0x1B, 0x1B, 0xDA, 0x3A]

    // Invariants: INV-06.
    func testReadsInputReplyWithoutHardware() throws {
        let transport = ScriptedTransport()
        transport.defaultReply = inputReply
        let display = Fixtures.panelA()
        let input = try controller(transport).readInput(for: display)
        XCTAssertEqual(input.code, 0x1B)
    }

    // Invariants: INV-06, INV-08.
    func testNoReplyIsUnreadableAndCapabilityIsUnverified() {
        let transport = ScriptedTransport()
        transport.defaultReply = [UInt8](repeating: 0, count: 12)
        let controller = controller(transport)

        guard case .unverified = controller.capability(for: Fixtures.panelA()) else {
            return XCTFail("A silent monitor should be unverified, not unsupported")
        }
        XCTAssertThrowsError(try controller.readInput(for: Fixtures.panelA()))
    }

    // Invariants: INV-06.
    func testUnsupportedTransportIsReportedAsUnsupported() {
        let controller = DDCInputController { _ in nil }
        let display = Fixtures.panelA()

        guard case .unsupported = controller.capability(for: display) else {
            return XCTFail("A nil transport should be unsupported")
        }
        XCTAssertThrowsError(try controller.readInput(for: display)) { error in
            guard case InputServiceError.unsupported = error else {
                return XCTFail("Expected unsupported, got \(error)")
            }
        }
    }

    // Invariants: INV-08.
    func testWriteWithoutReadbackIsUnconfirmedNotSuccess() throws {
        let transport = ScriptedTransport()
        transport.defaultReply = [UInt8](repeating: 0, count: 12)
        let outcome = try controller(transport).setInput(Fixtures.hdmi1, for: Fixtures.panelA())

        guard case .unconfirmed = outcome else {
            return XCTFail("A write with no readable result must be unconfirmed")
        }
    }

    // Invariants: INV-08.
    func testWriteWithWrongReadbackFails() {
        let transport = ScriptedTransport()
        // Reply reports HDMI 1 while the profile requests DisplayPort 1.
        transport.defaultReply = inputReply
        let display = Fixtures.panelA()

        XCTAssertThrowsError(try controller(transport).setInput(Fixtures.displayPort1, for: display)) { error in
            guard case InputServiceError.outcomeUnverified = error else {
                return XCTFail("Expected an unverified result, got \(error)")
            }
        }
    }

    // Invariants: INV-06.
    func testCapabilityStringYieldsAdvertisedInputs() {
        let transport = ScriptedTransport()
        transport.defaultReply = Array("(prot(monitor)vcp(60(0f 11 1b)))".utf8)
        let inputs = controller(transport).supportedInputs(for: Fixtures.panelA())
        XCTAssertEqual(inputs?.map(\.code), [0x0F, 0x11, 0x1B])
    }

    // Invariants: INV-06.
    func testGarbageCapabilityStringReturnsNoList() {
        let transport = ScriptedTransport()
        transport.defaultReply = Array("not a capability string".utf8)
        XCTAssertNil(controller(transport).supportedInputs(for: Fixtures.panelA()))
    }

    // Invariants: INV-06.
    func testMalformedInputReplyIsUnreadable() {
        let transport = ScriptedTransport()
        transport.defaultReply = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x38, 0xF8, 0x3A]
        XCTAssertThrowsError(try controller(transport).readInput(for: Fixtures.panelA()))
    }
}
