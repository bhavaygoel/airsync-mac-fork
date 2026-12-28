import AppKit
import SwiftUI
import XCTest
@testable import CallAudioUI

/// Renders the call audio buttons. CI publishes the PNGs when SNAPSHOT_OUTPUT_DIR is set.
final class CallAudioControlsSnapshotTests: XCTestCase {
    @MainActor
    func testRendersEveryState() throws {
        let states: [(String, CallAudioControls.Status, Bool)] = [
            ("call-audio-off", .off, false),
            ("call-audio-connecting", .connecting, false),
            ("call-audio-on", .on, false),
            ("call-audio-muted", .on, true),
            ("call-audio-failed", .failed("Start Shizuku on the phone and allow AirSync"), false),
        ]
        var withPhoneMic = CallAudioControls(status: .on, isMuted: false)
        withPhoneMic.phoneMicOn = true
        let folder = ProcessInfo.processInfo.environment["SNAPSHOT_OUTPUT_DIR"]
        var views: [(String, AnyView)] = states.map { name, status, muted in
            (name, AnyView(CallAudioControls(status: status, isMuted: muted)))
        }
        views.append(("call-audio-phone-mic-on", AnyView(withPhoneMic)))
        views.append(("call-dial", AnyView(CallDialField(number: .constant("+91 98123 45678"), error: nil))))
        views.append(("call-dial-error", AnyView(CallDialField(
            number: .constant("*123#"), error: "Enter a phone number: digits, with + for a country code"))))
        for (name, content) in views {
            let view = NSHostingView(rootView: content
                .padding(20)
                .frame(width: 320)
                .background(Color(nsColor: .windowBackgroundColor)))
            view.frame = CGRect(origin: .zero, size: view.fittingSize)
            view.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            if let folder {
                try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
            }
        }
    }
}
