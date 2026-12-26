import XCTest
@testable import FeatureLogic

final class CallAudioPauseCoordinatorTests: XCTestCase {
    private final class FakePlayer: MediaPlaybackControlling {
        var isPlaying = false
        private(set) var events: [String] = []
        func pause() { events.append("pause"); isPlaying = false }
        func resume() { events.append("resume"); isPlaying = true }
    }

    /// Runs scheduled work only when the test says so.
    private final class ManualScheduler {
        private(set) var pending: [() -> Void] = []
        func schedule(_ delay: TimeInterval, _ work: @escaping () -> Void) { pending.append(work) }
        func runAll() { let work = pending; pending.removeAll(); work.forEach { $0() } }
    }

    private var player: FakePlayer!
    private var scheduler: ManualScheduler!
    private var enabled = true
    private var coordinator: CallAudioPauseCoordinator!

    override func setUp() {
        super.setUp()
        player = FakePlayer()
        scheduler = ManualScheduler()
        enabled = true
        coordinator = CallAudioPauseCoordinator(
            player: player,
            isEnabled: { [unowned self] in self.enabled },
            schedule: { [unowned self] delay, work in self.scheduler.schedule(delay, work) }
        )
    }

    func testPausesWhilePlayingAndResumesAfterTheCall() {
        player.isPlaying = true
        coordinator.callStarted(id: "1")
        XCTAssertEqual(player.events, ["pause"])
        coordinator.callsEnded()
        XCTAssertEqual(player.events, ["pause"], "resume waits for the delay")
        scheduler.runAll()
        XCTAssertEqual(player.events, ["pause", "resume"])
    }

    func testDoesNothingWhenNothingIsPlaying() {
        coordinator.callStarted(id: "1")
        coordinator.callsEnded()
        scheduler.runAll()
        XCTAssertTrue(player.events.isEmpty, "must never start playback that wasn't running")
    }

    func testDoesNothingWhenTurnedOff() {
        enabled = false
        player.isPlaying = true
        coordinator.callStarted(id: "1")
        coordinator.callsEnded()
        scheduler.runAll()
        XCTAssertTrue(player.events.isEmpty)
    }

    func testRingingThenAnsweredPausesOnce() {
        player.isPlaying = true
        coordinator.callStarted(id: "1") // ringing
        coordinator.callStarted(id: "1") // answered
        XCTAssertEqual(player.events, ["pause"])
    }

    func testSecondCallBeforeResumeCancelsTheResume() {
        player.isPlaying = true
        coordinator.callStarted(id: "1")
        coordinator.callsEnded()
        coordinator.callStarted(id: "2") // call waiting, or a call right after
        scheduler.runAll()
        XCTAssertEqual(player.events, ["pause"])
        coordinator.callsEnded()
        scheduler.runAll()
        XCTAssertEqual(player.events, ["pause", "resume"])
    }

    func testUserPausedMusicThemselvesBeforeTheCall() {
        player.isPlaying = false
        coordinator.callStarted(id: "1")
        player.isPlaying = true // user started something during the call
        coordinator.callsEnded()
        scheduler.runAll()
        XCTAssertTrue(player.events.isEmpty, "only resumes what the call paused")
    }

    func testDisconnectDuringCallLeavesPlaybackPaused() {
        player.isPlaying = true
        coordinator.callStarted(id: "1")
        coordinator.phoneDisconnected()
        coordinator.callsEnded()
        scheduler.runAll()
        XCTAssertEqual(player.events, ["pause"])
        XCTAssertFalse(coordinator.isHoldingPlaybackForCall)
    }

    func testTurningTheSettingOffMidCallStillResumes() {
        player.isPlaying = true
        coordinator.callStarted(id: "1")
        enabled = false
        coordinator.callsEnded()
        scheduler.runAll()
        XCTAssertEqual(player.events, ["pause", "resume"], "what was paused is always given back")
    }
}
