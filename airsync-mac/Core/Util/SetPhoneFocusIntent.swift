//
//  SetPhoneFocusIntent.swift
//  airsync-mac
//
//  Fork: a Shortcuts action that turns the phone's Do Not Disturb on or off, for a Shortcuts
//  automation on the Mac such as "When a Focus turns on" (where macOS offers it), a keyboard
//  shortcut or a menu bar shortcut.
//

import AppIntents

struct SetPhoneFocusIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Phone Do Not Disturb"
    static var description = IntentDescription("Turns Do Not Disturb on or off on the phone connected to AirSync.")

    @Parameter(title: "Turn On", default: true)
    var turnOn: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Set phone Do Not Disturb to \(\.$turnOn)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if !FocusFollower.shared.setPhone(on: turnOn) {
            throw SetPhoneFocusError.notConnected
        }
        return .result()
    }
}

enum SetPhoneFocusError: Error, CustomLocalizedStringResourceConvertible {
    case notConnected

    var localizedStringResource: LocalizedStringResource {
        "No connected phone takes Do Not Disturb requests. Update AirSync on the phone and connect it."
    }
}
