import AvenureKit
import SwiftUI

/// The conversation: what was said, what waits for a yes, and whether Avenure is listening. Kept encrypted on this
/// device and never synced.
@Observable final class TalkModel {
    enum State { case idle, listening, thinking, speaking }
    @ObservationIgnored private let store: Store
    @ObservationIgnored weak var services: Services?
    private(set) var messages: [ChatMessage] = []
    private(set) var pending: Proposal?
    /// Takes back the last change made here; gone as soon as something else is said.
    private(set) var undo: (() -> Bool)?
    private(set) var state = State.idle
    private(set) var level: Float = 0
    private(set) var hearing = ""
    private(set) var problem: VoiceProblem?
    @ObservationIgnored private let listener = Listener()
    @ObservationIgnored private let speaker = Speaker()
    @ObservationIgnored private var call: Task<Void, Never>?
    /// Where the visible conversation starts; older messages are in the history.
    private(set) var since = Date.now
    var current: [ChatMessage] { messages.filter { $0.at >= since } }
    var inCall: Bool { call != nil }

    init(store: Store) { self.store = store; messages = (try? store.db.local("chat", as: [ChatMessage].self)) ?? [] }

    private func note(_ m: ChatMessage) {
        messages.append(m); messages = messages.suffix(500)
        do { try store.db.setLocal("chat", messages) } catch { store.problem = "The conversation couldn't be saved. " + error.localizedDescription }
    }
    func clear() { messages = []; pending = nil; undo = nil; try? store.db.setLocal("chat", messages) }

    /// The answer, after everything it stands for has been done.
    @discardableResult func say(_ raw: String) async -> String {
        // Card numbers and passwords are removed before anything is kept or read.
        let text = SensitiveText.redacted(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !text.isEmpty else { return "" }
        let before = current
        note(ChatMessage(.person, text)); state = .thinking
        let back = undo; undo = nil
        if let back, text.wholeMatch(of: /(?i)(?:please )?undo(?: (?:that|it|this))?[.!]?/) != nil { return took(back()) }
        let snapshot = store.snapshot()
        var reply = Assistant.reply(to: text, pending: pending, snapshot)
        // Not a command, or one that names nothing Avenure can find: the model may understand it better.
        if case .ask = Interpreter.read(text, snapshot), let r = reply, r.proposal == nil, r.decision == nil, let better = await Conversation.hear(text, history: before, snapshot), better.proposal != nil { reply = better }
        if reply == nil { reply = await Conversation.hear(text, history: before, snapshot) ?? Reply(text: Conversation.without) }
        var out = reply!.text
        if case .confirmed(let c) = reply!.decision { undo = store.undoable { if let why = services?.perform(c) { out = why } } }
        pending = reply!.proposal
        note(ChatMessage(.avenure, out)); state = .idle
        return out
    }
    private func took(_ ok: Bool) -> String {
        let out = ok ? "Done, that's taken back." : "I couldn't take that back, because it was changed since."
        note(ChatMessage(.avenure, out)); state = .idle; return out
    }
    /// The change was made on the Review changes screen.
    func reviewed() {
        guard case .move(let o, _) = pending?.command, let now = store.occurrences(in: DateInterval(start: o.start.addingTimeInterval(-86_400), duration: 21 * 86_400)).first(where: { $0.id == o.id }), now.start != o.start else { return }
        pending = nil; note(ChatMessage(.avenure, "Done. \(o.title) is now \(now.start.relative)."))
    }

    /// Hands-free: listen, answer, listen again, until the person hangs up or says nothing.
    func startCall() {
        guard call == nil else { listener.stop(); return }          // a second tap ends the sentence early
        problem = nil
        call = Task {
            defer { state = .idle; hearing = ""; level = 0; AudioSession.release(); call = nil }
            while !Task.isCancelled {
                state = .listening; hearing = ""
                do {
                    let heard = try await listener.listen(level: { self.level = $0 }, partial: { self.hearing = $0 })
                    let answer = await say(heard)
                    guard !Task.isCancelled else { return }
                    state = .speaking; await speaker.speak(answer)
                } catch VoiceProblem.nothingHeard { return }
                catch let p as VoiceProblem { problem = p; return }
                catch { if !Task.isCancelled { problem = .unsupported }; return }
            }
        }
    }
    /// Ends listening and speaking at once and starts a fresh conversation.
    func hangUp() { call?.cancel(); listener.stop(); speaker.stop(); pending = nil; undo = nil; since = .now; problem = nil }
    func pause() { call?.cancel(); listener.stop(); speaker.stop() }
    func installSpeech() async { do { try await Listener.install(); problem = nil } catch { problem = .unsupported } }
}

struct TalkView: View {
    @Environment(TalkModel.self) private var talk
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @Environment(\.scenePhase) private var phase
    @State private var text = ""
    @State private var installing = false
    @AppStorage(Prefs.captions) private var captions = true
    var body: some View {
        let reply = talk.current.last { $0.role == .avenure }, asked = talk.current.last { $0.role == .person }
        Screen(top: .brand) {
            Waveform(level: talk.level, state: talk.state).frame(height: 130).padding(.vertical, 24)
            if talk.state == .listening { Text(talk.hearing.isEmpty ? "Listening…" : talk.hearing).font(.title3).foregroundStyle(Ink.quiet).accessibilityAddTraits(.updatesFrequently) }
            else if let asked { Text(asked.text).font(.title3).foregroundStyle(Ink.quiet) }
            if talk.state == .thinking { ProgressView().tint(Ink.limeText).accessibilityLabel("Thinking") }
            else if talk.state == .speaking, !captions { Text("Speaking…").font(.title2) }
            else if talk.state != .listening {
                Text(reply?.text ?? "What would you like to change today?").font((reply?.text.count ?? 0) > 90 ? .title2.weight(.semibold) : .largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("reply").textSelection(.enabled)
            }
            if let p = talk.pending, talk.state == .idle || talk.state == .speaking {
                if case .move(let o, let to) = p.command { Button { nav.sheet = .review([Change(occurrence: o, to: to, reason: "You asked for it")]) } label: { Rows { Row("Review changes", icon: "slider.horizontal.3") } }.buttonStyle(.quiet) }
                HStack(spacing: 12) { Button("Yes") { send("yes") }.buttonStyle(.main); Button("No") { send("no") }.buttonStyle(.outline) }
            } else if talk.undo != nil, talk.state == .idle || talk.state == .speaking {
                Button("Undo") { send("undo") }.buttonStyle(.outline)
            } else if reply == nil, talk.state == .idle {
                ForEach(["What's next?", "Add a task to call the bank tomorrow at 10", "Start a 25 minute focus session"], id: \.self) { s in Button { send(s) } label: { Rows { Row(s, chevron: false) } }.buttonStyle(.quiet) }
            }
            if let p = talk.problem {
                Text(p.localizedDescription).foregroundStyle(Ink.amber)
                if case .needsModel = p { Button(installing ? "Downloading…" : "Download from Apple") { installing = true; Task { await talk.installSpeech(); installing = false } }.buttonStyle(.outline).disabled(installing) }
                if case .refused = p { Button("Open Settings") { SystemSettings.open() }.buttonStyle(.outline) }
            }
        } trailing: { IconButton(symbol: "clock.arrow.circlepath", label: "Conversation history") { nav.go(.chat) } } bottom: {
            HStack(spacing: 10) {
                TextField("Type a message", text: $text, axis: .vertical).lineLimit(1...4).textFieldStyle(.plain).submitLabel(.send).onSubmit { send(text) }.accessibilityIdentifier("message")
                if !text.isEmpty { Button { send(text) } label: { Image(systemName: "arrow.up").font(.headline).foregroundStyle(.black).frame(width: 38, height: 38).background(Ink.lime, in: .circle) }.buttonStyle(.quiet).accessibilityLabel("Send").disabled(talk.state == .thinking) }
            }
            .padding(.horizontal, 16).frame(minHeight: 52).background(Ink.card, in: .rect(cornerRadius: 16)).overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Ink.line) }
            HStack {
                Spacer()
                Button { talk.startCall() } label: { Image(systemName: talk.state == .listening ? "waveform" : "mic.fill").font(.title2).foregroundStyle(Ink.onButton).frame(width: 68, height: 68).background(Ink.button, in: .circle) }.accessibilityLabel(talk.state == .listening ? "Finish speaking" : "Talk")
                Spacer()
                Button { talk.hangUp() } label: { Image(systemName: "phone.down.fill").font(.title2).foregroundStyle(.white).frame(width: 68, height: 68).background(Ink.red, in: .circle) }.accessibilityLabel("End conversation").disabled(!talk.inCall && talk.current.isEmpty).opacity(!talk.inCall && talk.current.isEmpty ? 0.45 : 1)
                Spacer()
            }
            .buttonStyle(.quiet)
        }
        .onChange(of: nav.sheet == nil) { _, closed in if closed { talk.reviewed() } }
        .onChange(of: phase) { if phase == .background { talk.pause() } }
        .onDisappear { talk.pause() }
    }
    private func send(_ s: String) { let s = s; text = ""; Task { await talk.say(s) } }
}

struct Waveform: View {
    let level: Float; let state: TalkModel.State
    @Environment(\.still) private var still
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still || state == .idle)) { t in
            Canvas { c, size in
                let n = 43, gap = size.width / CGFloat(n), time = still ? 0 : t.date.timeIntervalSinceReferenceDate
                for i in 0..<n {
                    let x = Double(i) / Double(n - 1)
                    // Two swells, as drawn in the design; the voice makes them grow.
                    let shape = exp(-pow((x - 0.34) / 0.06, 2)) + 0.85 * exp(-pow((x - 0.68) / 0.06, 2)) + 0.22 * exp(-pow((x - 0.5) / 0.32, 2))
                    let motion = state == .idle ? 1 : 0.6 + 0.4 * sin(time * 7 + Double(i) * 0.9)
                    let loud = state == .listening ? 0.25 + 1.1 * Double(level) : 1
                    let h = max(5, min(1, shape * motion * loud) * size.height * (0.8 + 0.2 * Double((i * 7) % 5) / 4))
                    c.fill(Path(roundedRect: CGRect(x: (CGFloat(i) + 0.5) * gap - 1.7, y: (size.height - h) / 2, width: 3.4, height: h), cornerRadius: 1.7), with: .color(Ink.limeText))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct ChatHistory: View {
    @Environment(TalkModel.self) private var talk
    @State private var asking = false
    var body: some View {
        Screen("Conversations") {
            if talk.messages.isEmpty { Status(symbol: "bubble", title: "Nothing here yet", text: "What you say to Avenure is kept only on this device.") }
            ForEach(talk.messages) { m in
                VStack(alignment: m.role == .person ? .trailing : .leading, spacing: 3) {
                    Text(m.text).padding(.horizontal, 14).padding(.vertical, 10).background(m.role == .person ? Ink.raised : Ink.card, in: .rect(cornerRadius: 16)).textSelection(.enabled)
                    Text(m.at.relative).font(.caption).foregroundStyle(Ink.quiet)
                }
                .frame(maxWidth: .infinity, alignment: m.role == .person ? .trailing : .leading).accessibilityElement(children: .combine).accessibilityLabel((m.role == .person ? "You: " : "Avenure: ") + m.text)
            }
            if !talk.messages.isEmpty {
                Text("Answers in open conversation are written by a model on this device and can be wrong.").font(.footnote).foregroundStyle(Ink.quiet)
                Button("Delete all conversations") { asking = true }.buttonStyle(Outline(color: Ink.redText)).confirmationDialog("Delete all conversations?", isPresented: $asking) { Button("Delete", role: .destructive) { talk.clear() } }
            }
        }
        .defaultScrollAnchor(.bottom)
    }
}
