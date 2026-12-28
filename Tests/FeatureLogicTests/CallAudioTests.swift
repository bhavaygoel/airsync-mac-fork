import XCTest
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
@testable import FeatureLogic

/// The packet vectors were computed with Python's `cryptography` package; the Android app's
/// CallAudioLinkTest checks the same values, so both apps agree on the wire format.
final class CallAudioTests: XCTestCase {
    private let key = SymmetricKey(data: Data(0..<32))

    private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    func testMatchesTheSharedVectors() throws {
        var mac = CallAudioSealer(key: key, direction: .macToPhone)
        var phone = CallAudioSealer(key: key, direction: .phoneToMac)
        XCTAssertEqual(hex(try XCTUnwrap(mac.seal(CallAudio.hello))), "001e055fbff9753497883c5d09fc898c531d47d6fa01ac19ce646f6829e8cc7f")
        XCTAssertEqual(hex(try XCTUnwrap(phone.seal(CallAudio.hello))), "001eed15289deb6e950e382169e025305cd1781cc3cd94485756d2b2d79e73e8")
        XCTAssertEqual(hex(try XCTUnwrap(phone.seal(Data([1, 2, 3, 4])))), "0014bffa3ce917019fb891f7a8ce468fbe31d9e54352")
    }

    func testPacketsOpenInOrderHoweverTheStreamIsCut() throws {
        var sealer = CallAudioSealer(key: key, direction: .phoneToMac)
        var opener = CallAudioOpener(key: key, direction: .phoneToMac)
        var reader = CallAudioPacketReader()
        var stream = try XCTUnwrap(sealer.seal(Data([1])))
        stream.append(try XCTUnwrap(sealer.seal(Data([2, 3]))))
        var opened: [Data] = []
        for byte in stream {
            for packet in try XCTUnwrap(reader.append(Data([byte]))) {
                opened.append(try XCTUnwrap(opener.open(packet)))
            }
        }
        XCTAssertEqual(opened, [Data([1]), Data([2, 3])])
    }

    func testRepeatedAlteredAndWrongDirectionPacketsFail() throws {
        var sealer = CallAudioSealer(key: key, direction: .macToPhone)
        let packet = Data(try XCTUnwrap(sealer.seal(Data([1]))).dropFirst(2))

        var opener = CallAudioOpener(key: key, direction: .macToPhone)
        XCTAssertNotNil(opener.open(packet))
        XCTAssertNil(opener.open(packet))

        var other = CallAudioOpener(key: key, direction: .phoneToMac)
        XCTAssertNil(other.open(packet))

        var altered = packet
        altered[0] ^= 1
        var fresh = CallAudioOpener(key: key, direction: .macToPhone)
        XCTAssertNil(fresh.open(altered))
    }

    func testBadLengthsAreRefused() {
        var reader = CallAudioPacketReader()
        XCTAssertNil(reader.append(Data([0x7f, 0x7f])))
        var short = CallAudioPacketReader()
        XCTAssertNil(short.append(Data([0, 1, 0])))
    }

    func testFramerCutsWholeFrames() {
        var framer = CallAudioFramer()
        XCTAssertEqual(framer.append(Data(count: CallAudio.frameBytes - 1)).count, 0)
        XCTAssertEqual(framer.append(Data(count: CallAudio.frameBytes + 2)).count, 2)
    }

    func testPlayoutKeepsTheNewestAudioAndFillsSilence() {
        var playout = CallAudioPlayout(capacity: 2)
        playout.write(Data([1, 0, 2, 0, 0xff, 0xff]))
        XCTAssertEqual(playout.read(3), [2, -1, 0])
    }

    func testDialNumberTakesPlainNumbersOnly() {
        XCTAssertEqual(CallAudio.dialNumber("+91 98123-45678"), "+919812345678")
        XCTAssertEqual(CallAudio.dialNumber("(022) 1234.5678"), "02212345678")
        for bad in ["**21*5551234#", "*#06#", "12", "1234567890123456", "tel:12345", "123;456", "1+234", "", "+", "१२३४"] {
            XCTAssertNil(CallAudio.dialNumber(bad), bad)
        }
    }

    func testAnAbandonedDialDoesNotTakeTheNextCall() {
        var policy = CallAudioPolicy()
        XCTAssertEqual(policy.userWantsMac(), .nothing)
        policy.userStoppedWaiting()
        XCTAssertEqual(policy.callChanged(to: .talking), .nothing)
    }

    func testPhoneState() {
        XCTAssertEqual(CallAudio.phoneState(fields: ["on": true])?.on, true)
        XCTAssertEqual(CallAudio.phoneState(fields: ["on": false, "reason": "noShizuku"])?.failure, .noShizuku)
        XCTAssertEqual(CallAudio.phoneState(fields: ["on": false, "reason": "new"])?.failure, .ended)
        XCTAssertNil(CallAudio.phoneState(fields: [:]))
    }

    func testPhoneSaysWhenItsMicStaysOn() {
        XCTAssertTrue(CallAudio.phoneMicStaysOn(fields: ["on": true, "phoneMicOn": true]))
        XCTAssertFalse(CallAudio.phoneMicStaysOn(fields: ["on": true]))
        XCTAssertFalse(CallAudio.phoneMicStaysOn(fields: ["on": false, "phoneMicOn": true]))
    }

    func testAnsweringOnTheMacStartsAudioOnceTheCallIsUp() {
        var policy = CallAudioPolicy()
        XCTAssertEqual(policy.callChanged(to: .ringing), .nothing)
        XCTAssertEqual(policy.userWantsMac(), .nothing)
        XCTAssertEqual(policy.callChanged(to: .talking), .start)
        XCTAssertEqual(policy.callChanged(to: .talking), .nothing)
        XCTAssertEqual(policy.callChanged(to: .over), .stop)
        XCTAssertEqual(policy.callChanged(to: .talking), .nothing)
    }

    func testAnsweringOnThePhoneLeavesTheAudioThereUntilAsked() {
        var policy = CallAudioPolicy()
        XCTAssertEqual(policy.callChanged(to: .talking), .nothing)
        XCTAssertEqual(policy.userWantsMac(), .start)
        XCTAssertEqual(policy.userWantsPhone(), .stop)
    }

    func testAFailedStreamIsNotRestartedByLaterCallEvents() {
        var policy = CallAudioPolicy()
        _ = policy.callChanged(to: .talking)
        XCTAssertEqual(policy.userWantsMac(), .start)
        policy.streamEnded()
        XCTAssertEqual(policy.callChanged(to: .talking), .nothing)
        XCTAssertEqual(policy.userWantsMac(), .start)
    }

    func testMeterTellsNothingSilenceAndSoundApart() {
        var meter = CallAudioMeter()
        XCTAssertEqual(meter.take(), "nothing")
        meter.add(Data(count: CallAudio.frameBytes * 50))
        XCTAssertEqual(meter.take(), "1.0 s, silent")
        meter.add([Int16](repeating: -16384, count: CallAudio.sampleRate / 2))
        XCTAssertEqual(meter.take(), "0.5 s, peak -6 dB")
        XCTAssertEqual(meter.take(), "nothing")
    }
}
