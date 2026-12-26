import XCTest
@testable import FeatureLogic

final class FindMyMacAlarmTests: XCTestCase {
    private final class FakeSound: AlarmSoundPlaying {
        private(set) var events: [String] = []
        func startLooping() { events.append("start") }
        func stop() { events.append("stop") }
    }

    private final class FakeVolume: SystemVolumeControlling {
        var volume = 20
        var isMuted = false
        func setVolume(_ percent: Int) { volume = percent }
        func setMuted(_ muted: Bool) { isMuted = muted }
    }

    private final class ManualScheduler {
        private(set) var pending: [() -> Void] = []
        func schedule(_ delay: TimeInterval, _ work: @escaping () -> Void) { pending.append(work) }
        func runAll() { let work = pending; pending.removeAll(); work.forEach { $0() } }
    }

    private let sound = FakeSound()
    private let volume = FakeVolume()
    private let scheduler = ManualScheduler()
    private lazy var alarm = FindMyMacAlarm(sound: sound, volumeControl: volume,
                                            schedule: { [scheduler] delay, work in scheduler.schedule(delay, work) })

    func testRingsLoudlyAndRestoresVolume() {
        alarm.start()
        XCTAssertEqual(sound.events, ["start"])
        XCTAssertEqual(volume.volume, FindMyMacAlarm.ringVolume)
        alarm.stop()
        XCTAssertEqual(sound.events, ["start", "stop"])
        XCTAssertEqual(volume.volume, 20)
        XCTAssertFalse(alarm.isRinging)
    }

    func testUnmutesWhileRingingAndMutesAgainAfter() {
        volume.isMuted = true
        alarm.start()
        XCTAssertFalse(volume.isMuted)
        alarm.stop()
        XCTAssertTrue(volume.isMuted)
    }

    func testNeverLowersALouderVolume() {
        volume.volume = 90
        alarm.start()
        XCTAssertEqual(volume.volume, 90)
    }

    func testStopsByItselfAfterTheLimit() {
        alarm.start()
        scheduler.runAll()
        XCTAssertFalse(alarm.isRinging)
        XCTAssertEqual(volume.volume, 20)
    }

    func testRepeatedStartDoesNotStackAndExtendsTheRing() {
        alarm.start()
        alarm.start()
        XCTAssertEqual(sound.events, ["start"])
        // Only the newest timeout counts; the first one must not stop the extended ring early.
        let firstTimeout = scheduler.pending[0]
        firstTimeout()
        XCTAssertTrue(alarm.isRinging)
        scheduler.pending[1]()
        XCTAssertFalse(alarm.isRinging)
    }

    func testStopWithoutStartDoesNothing() {
        alarm.stop()
        XCTAssertTrue(sound.events.isEmpty)
        XCTAssertEqual(volume.volume, 20)
    }

    func testTimeoutAfterManualStopDoesNothing() {
        alarm.start()
        alarm.stop()
        volume.volume = 55 // user changed it afterwards
        scheduler.runAll()
        XCTAssertEqual(volume.volume, 55)
        XCTAssertEqual(sound.events, ["start", "stop"])
    }

    func testReportsEveryWayARingEnds() {
        var stops = 0
        alarm.onStopped = { stops += 1 }
        alarm.start(); alarm.stop()
        XCTAssertEqual(stops, 1)
        alarm.start(); scheduler.runAll()
        XCTAssertEqual(stops, 2, "the time limit counts as an end too")
        alarm.stop()
        XCTAssertEqual(stops, 2, "stopping while silent reports nothing")
    }
}
