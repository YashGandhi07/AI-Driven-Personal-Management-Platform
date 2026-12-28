import AppIntents
import AvenureKit

/// Siri and Shortcuts. The device must be unlocked, because answers contain the person's plans.
struct AskAvenure: AppIntent {
    static let title: LocalizedStringResource = "Ask Avenure"
    static let description = IntentDescription("Plan, change or look up something in your own words.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresLocalDeviceAuthentication
    @Parameter(title: "Request", requestValueDialog: "What would you like to do?") var request: String
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let s = try Services.open().get(), text = SensitiveText.redacted(request)
        guard let r = Assistant.reply(to: text, pending: nil, s.store.snapshot()) else { return .result(value: Conversation.without, dialog: "\(Conversation.without)") }
        var out = r.text
        if let p = r.proposal {
            try await requestConfirmation(dialog: "\(r.text)")
            out = s.perform(p.command) ?? Assistant.reply(to: "yes", pending: p, s.store.snapshot())!.text
        }
        return .result(value: out, dialog: "\(out)")
    }
}
struct WhatIsNext: AppIntent {
    static let title: LocalizedStringResource = "What's next"
    static let description = IntentDescription("Says the next item in your plan.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresLocalDeviceAuthentication
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let t = Assistant.reply(to: "what's next", pending: nil, try Services.open().get().store.snapshot())!.text
        return .result(value: t, dialog: "\(t)")
    }
}
struct StartFocus: AppIntent {
    static let title: LocalizedStringResource = "Start a focus session"
    static let description = IntentDescription("Starts the focus timer and opens it.")
    static let supportedModes: IntentModes = .foreground
    @Parameter(title: "Minutes", default: 25, inclusiveRange: (1, 240)) var minutes: Int
    @Parameter(title: "On", default: "Focus") var subject: String
    @MainActor func perform() async throws -> some IntentResult {
        let s = try Services.open().get()
        s.timer.start(String(subject.prefix(80)), minutes: minutes); s.nav?.open(.focus)
        return .result()
    }
}
struct AvenureShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: WhatIsNext(), phrases: ["What's next in \(.applicationName)", "Next in \(.applicationName)"], shortTitle: "What's next", systemImageName: "calendar")
        AppShortcut(intent: AskAvenure(), phrases: ["Ask \(.applicationName)", "Tell \(.applicationName)"], shortTitle: "Ask Avenure", systemImageName: "bubble")
        AppShortcut(intent: StartFocus(), phrases: ["Start focus in \(.applicationName)", "Focus with \(.applicationName)"], shortTitle: "Start focus", systemImageName: "target")
    }
}
