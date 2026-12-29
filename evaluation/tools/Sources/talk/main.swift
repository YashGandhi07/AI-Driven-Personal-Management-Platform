import AvenureKit
import Foundation

// Reads one JSON object per line, {"text": …, "events": [{"title", "at"}]}, and writes what Avenure answers.
// With --model, what the rules can't read goes to Apple's on-device model, as in the app.
struct Case: Codable { var text: String; var events: [Event]? }
struct Event: Codable { var title: String; var at: String }
struct Result: Codable { var kind: String; var title: String?; var date: String?; var answer: String? }

var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "America/Toronto")!
let now = calendar.date(from: DateComponents(year: 2027, month: 1, day: 5, hour: 10))!        // a Tuesday
let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.timeZone = calendar.timeZone; format.dateFormat = "yyyy-MM-dd HH:mm"
let model = CommandLine.arguments.contains("--model")

func result(_ r: Reply?) -> Result {
    guard let r else { return Result(kind: "chat") }
    guard let c = r.proposal?.command else { return Result(kind: "answer", answer: r.text) }
    return switch c {
    case .addEvent(let i): Result(kind: "event", title: i.title, date: format.string(from: i.start), answer: r.text)
    case .addTask(let t): Result(kind: "task", title: t.title, date: t.due.map(format.string), answer: r.text)
    case .move(let o, let to): Result(kind: "move", title: o.title, date: format.string(from: to), answer: r.text)
    case .cancel(let o): Result(kind: "cancel", title: o.title, answer: r.text)
    default: Result(kind: "other", answer: r.text)
    }
}
while let line = readLine() {
    let c = try JSONDecoder().decode(Case.self, from: Data(line.utf8))
    let events = c.events ?? [Event(title: "Team sync", at: "2027-01-05 11:30"), Event(title: "Gym", at: "2027-01-05 13:00")]
    let items = events.map { PlanItem(title: $0.title, category: .other, start: format.date(from: $0.at)!, minutes: 45, timeZone: calendar.timeZone.identifier) }
    let s = Snapshot(now: now, calendar: calendar, occurrences: Planner.occurrences(items, in: DateInterval(start: calendar.startOfDay(for: now), duration: 14 * 86_400)))
    var r = Assistant.reply(to: c.text, pending: nil, s), by = "rules"
    if r == nil, model { by = "model"; r = await Conversation.hear(c.text, history: [], s) }
    var out = result(r); if by == "model" { out.kind = "model:" + out.kind }
    print(String(decoding: try JSONEncoder().encode(out), as: UTF8.self)); fflush(stdout)
}

extension Date { var time: String { formatted(date: .omitted, time: .shortened) } }     // as in the app
