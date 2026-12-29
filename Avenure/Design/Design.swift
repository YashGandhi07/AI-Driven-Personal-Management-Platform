import SwiftUI
import AvenureKit

/// The approved design's values. Dark is the design; light keeps the same roles.
enum Ink {
    // SwiftUI may ask for these on its drawing thread, so the closures must not belong to the main actor.
    nonisolated private static func pair(_ dark: Color, _ light: Color) -> Color {
        #if os(iOS)
        Color(UIColor { @Sendable in $0.userInterfaceStyle == .light ? UIColor(light) : UIColor(dark) })
        #else
        Color(NSColor(name: nil) { @Sendable in $0.bestMatch(from: [.aqua, .darkAqua]) == .aqua ? NSColor(light) : NSColor(dark) })
        #endif
    }
    static let ground = pair(.black, Color(red: 0.957, green: 0.957, blue: 0.949))
    static let card = pair(Color(red: 0.082, green: 0.082, blue: 0.09), .white)
    static let raised = pair(Color(red: 0.15, green: 0.15, blue: 0.157), Color(red: 0.91, green: 0.91, blue: 0.9))
    static var line: Color { strong ? pair(.white.opacity(0.5), .black.opacity(0.5)) : pair(.white.opacity(0.13), .black.opacity(0.12)) }
    static let strongLine = pair(.white.opacity(0.28), .black.opacity(0.35))
    static let text = pair(.white, Color(red: 0.06, green: 0.06, blue: 0.07))
    /// Settings, Accessibility, Increase contrast. Root redraws everything when it changes.
    private static var strong: Bool { UserDefaults.standard.bool(forKey: "contrast") }
    static var quiet: Color { strong ? pair(.white.opacity(0.88), .black.opacity(0.85)) : pair(.white.opacity(0.66), .black.opacity(0.62)) }
    /// Fills only; text on it is always black.
    static let lime = Color(red: 0.859, green: 0.98, blue: 0.169)
    /// Lime as text or a thin line. On a light ground lime itself can't be read.
    static let limeText = pair(lime, Color(red: 0.33, green: 0.4, blue: 0))
    static let red = Color(red: 0.945, green: 0.263, blue: 0.208)
    static let redText = pair(Color(red: 1, green: 0.36, blue: 0.32), Color(red: 0.75, green: 0.12, blue: 0.09))
    static let amber = pair(Color(red: 1, green: 0.62, blue: 0.04), Color(red: 0.68, green: 0.38, blue: 0))
    /// The main button: white on black, black on light.
    static let button = pair(.white, Color(red: 0.06, green: 0.06, blue: 0.07))
    static let onButton = pair(.black, .white)
}

extension Font {
    static let screen = Font.largeTitle.weight(.bold)
    static let section = Font.title3.weight(.semibold)
    static let row = Font.body.weight(.medium)
}

/// Avenure's own mark: three pieces that make an A and a road.
nonisolated struct Mark: Shape {
    static let pieces: [[CGPoint]] = [
        [(0.47, 0), (0.55, 0), (1, 1), (0.775, 1), (0.50, 0.34), (0.205, 0.61), (0.225, 0.52)],
        [(0.355, 0.57), (0.455, 0.655), (0.235, 1), (0, 1)],
        [(0.465, 0.70), (0.605, 0.905), (0.385, 0.905)],
    ].map { $0.map { CGPoint(x: $0.0, y: $0.1) } }
    func path(in r: CGRect) -> Path {
        Path { p in
            for piece in Self.pieces {
                p.addLines(piece.map { CGPoint(x: r.minX + $0.x * r.width, y: r.minY + $0.y * r.height) }); p.closeSubpath()
            }
        }
    }
}

struct Brand: View {
    var body: some View {
        HStack(spacing: 9) {
            Mark().fill(Ink.red).frame(width: 29, height: 25)
            Text("Avenure").font(.title2.weight(.semibold)).fixedSize()
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Avenure")
    }
}

// MARK: - Buttons

struct Main: ButtonStyle {
    @Environment(\.isEnabled) private var on
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.headline).multilineTextAlignment(.center).padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(on ? Ink.onButton : Ink.quiet)
            .background(on ? Ink.button : Ink.raised, in: .rect(cornerRadius: 14))
            .opacity(c.isPressed ? 0.8 : 1).contentShape(.rect)
    }
}
struct Outline: ButtonStyle {
    var color = Ink.text
    var filled = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.headline).multilineTextAlignment(.center).padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 54).foregroundStyle(color)
            .background(filled ? Ink.card : .clear, in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(color == Ink.text ? Ink.strongLine : color, lineWidth: 1.2) }
            .opacity(c.isPressed ? 0.7 : 1).contentShape(.rect)
    }
}
struct Plain: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { c.label.opacity(c.isPressed ? 0.6 : 1).contentShape(.rect) }
}
extension ButtonStyle where Self == Main { static var main: Main { Main() } }
extension ButtonStyle where Self == Outline { static var outline: Outline { Outline() } }
extension ButtonStyle where Self == Plain { static var quiet: Plain { Plain() } }

/// Underlined text button, as in "More goals" and "Contact support".
struct LinkButton: View {
    let title: String; let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View { Button(action: action) { Text(title).underline().frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.quiet) }
}

// MARK: - Surfaces

struct Card<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(Ink.card, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line) }
    }
}

/// Rows on one card with hairlines between them.
struct Rows<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    row
                    if row.id != rows.last?.id { Rectangle().fill(Ink.line).frame(height: 1).padding(.leading, 14) }
                }
            }
        }
        .background(Ink.card, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line) }
    }
}

/// Icon, title, optional second line, value and chevron. The row used on almost every screen.
struct Row: View {
    var icon: String?
    var title: String
    var detail: String?
    var value: String?
    var chevron = true
    var tint = Ink.text
    init(_ title: String, icon: String? = nil, detail: String? = nil, value: String? = nil, chevron: Bool = true, tint: Color = Ink.text) {
        self.title = title; self.icon = icon; self.detail = detail; self.value = value; self.chevron = chevron; self.tint = tint
    }
    var body: some View {
        HStack(spacing: 14) {
            if let icon { Image(systemName: icon).font(.title3).frame(width: 30).foregroundStyle(tint).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.row).foregroundStyle(tint)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(Ink.quiet) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if let value { Text(value).foregroundStyle(Ink.quiet).multilineTextAlignment(.trailing) }
            if chevron { Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(tint == Ink.text ? Ink.text : tint).accessibilityHidden(true) }
        }
        .padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 54).contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct SwitchRow: View {
    let title: String; var icon: String?; var detail: String?
    @Binding var on: Bool
    init(_ title: String, icon: String? = nil, detail: String? = nil, on: Binding<Bool>) { self.title = title; self.icon = icon; self.detail = detail; _on = on }
    var body: some View {
        Toggle(isOn: $on) {
            HStack(spacing: 14) {
                if let icon { Image(systemName: icon).font(.title3).frame(width: 30).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.row)
                    if let detail { Text(detail).font(.subheadline).foregroundStyle(Ink.quiet) }
                }
            }
        }
        .toggleStyle(.switch).tint(Color(red: 0.70, green: 0.86, blue: 0.1)).padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 54)
    }
}

struct Segments<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var choice: T
    var lime = true
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var space
    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.0) { value, label in
                Button { withAnimation(still ? nil : .snappy(duration: 0.22)) { choice = value } } label: {
                    Text(label).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, minHeight: 40)
                        .foregroundStyle(choice == value ? (lime ? .black : Ink.onButton) : Ink.text)
                        .background { if choice == value { RoundedRectangle(cornerRadius: 11).fill(lime ? Ink.lime : Ink.button).matchedGeometryEffect(id: "on", in: space) } }
                        .contentShape(.rect)
                }
                .buttonStyle(.quiet).accessibilityAddTraits(choice == value ? .isSelected : [])
            }
        }
        .padding(3).background(Ink.card, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line) }
    }
}

struct Chip: View {
    let label: String; let on: Bool; let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label).font(.subheadline.weight(.semibold)).lineLimit(1).padding(.horizontal, 15).frame(minHeight: 42)
                .foregroundStyle(on ? .black : Ink.text).background(on ? Ink.lime : Ink.card, in: .rect(cornerRadius: 12))
                .overlay { if !on { RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.line) } }.contentShape(.rect)
        }
        .buttonStyle(.quiet).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A row in the outlined single-field style used in onboarding.
struct Picked<T: Hashable>: View {
    let title: String; let options: [(T, String)]; @Binding var choice: T
    init(_ title: String, _ options: [(T, String)], _ choice: Binding<T>) { self.title = title; self.options = options; _choice = choice }
    var body: some View {
        Menu {
            Picker(title, selection: $choice) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.inline)
        } label: { Rows { Row(title, value: options.first { $0.0 == choice }?.1 ?? "") } }
        .menuStyle(.button).buttonStyle(.quiet)
    }
}

struct Field: View {
    let title: String; @Binding var text: String; var secret = false
    init(_ title: String, text: Binding<String>, secret: Bool = false) { self.title = title; _text = text; self.secret = secret }
    @State private var shown = false
    var body: some View {
        HStack {
            Group { if secret && !shown { SecureField(title, text: $text) } else { TextField(title, text: $text) } }.textFieldStyle(.plain)
            if secret { Button { shown.toggle() } label: { Image(systemName: shown ? "eye.slash" : "eye").frame(width: 44, height: 44) }.buttonStyle(.quiet).accessibilityLabel(shown ? "Hide password" : "Show password") }
        }
        .padding(.leading, 16).padding(.trailing, secret ? 4 : 16).frame(minHeight: 54)
        .background(Ink.card, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.strongLine) }
    }
}

/// A photograph from the asset catalogue. Without one it draws the subject's symbol, never a made-up picture.
struct Photo: View {
    let name: String; var symbol = "photo"
    var body: some View {
        // The clear base takes the proposed size, so a wide photo can't stretch the screen.
        Color.clear.overlay {
            if Photo.exists(name) { Image(name).resizable().scaledToFill() }
            else {
                LinearGradient(colors: [Color(white: 0.2), Color(white: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay { Image(systemName: symbol).font(.system(size: 34, weight: .light)).foregroundStyle(.white.opacity(0.35)) }
            }
        }
        .clipped().accessibilityHidden(true)
    }
    static func exists(_ name: String) -> Bool {
        #if os(iOS)
        UIImage(named: name) != nil
        #else
        NSImage(named: name) != nil
        #endif
    }
}

struct Bars: View {
    let bars: [ChartBar]; let label: (Date) -> String; let value: (Double) -> String; let spoken: String
    var body: some View {
        let top = max(bars.map(\.value).max() ?? 0, 0.0001), empty = bars.allSatisfy { $0.value == 0 }
        let step = max(1, Int((Double(bars.count) / 7).rounded(.up)))
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: bars.count > 8 ? 5 : 10) {
                ForEach(bars) { b in
                    RoundedRectangle(cornerRadius: 3).fill(b.value > 0 ? Ink.lime : Ink.raised)
                        .frame(height: empty || b.value == 0 ? 3 : max(4, 118 * b.value / top)).frame(maxWidth: .infinity)
                        .accessibilityElement().accessibilityLabel(label(b.start)).accessibilityValue(value(b.value))
                }
            }
            .frame(height: 122, alignment: .bottom)
            .background(alignment: .top) { VStack { ForEach(0..<4) { i in Rectangle().fill(Ink.line).frame(height: 1); if i < 3 { Spacer() } } } }
            .overlay(alignment: .topLeading) { if !empty { Text(value(top)).font(.caption2).foregroundStyle(Ink.quiet).padding(.horizontal, 3).background(Ink.ground).offset(y: -8).accessibilityHidden(true) } }
            HStack(spacing: bars.count > 8 ? 5 : 10) {
                ForEach(Array(bars.enumerated()), id: \.element.id) { i, b in
                    Text(i % step == 0 ? label(b.start) : " ").font(.caption2).foregroundStyle(Ink.quiet).fixedSize().frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.top, 8).accessibilityElement(children: .contain).accessibilityLabel(spoken)
    }
}

// MARK: - Screens

/// The frame every screen shares: header, title, scrolling content and an optional button pinned at the bottom.
struct Screen<Content: View, Bottom: View, Trailing: View>: View {
    enum Top { case brand, back, backBrand, centered, backCentered }
    var title: String?, top: Top, hero: String?, note: String?
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content
    @ViewBuilder var bottom: Bottom
    @Environment(\.dismiss) private var dismiss

    init(_ title: String? = nil, top: Top = .back, hero: String? = nil, note: String? = nil, @ViewBuilder content: () -> Content,
         @ViewBuilder trailing: () -> Trailing, @ViewBuilder bottom: () -> Bottom) {
        self.title = title; self.top = top; self.hero = hero; self.note = note
        self.trailing = trailing(); self.content = content(); self.bottom = bottom()
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    if top != .brand, top != .centered { BackButton { dismiss() } }
                    if top == .brand || top == .backBrand { Brand() }
                    Spacer(minLength: 0)
                    trailing
                }
                .frame(minHeight: 44).overlay { if top == .centered || top == .backCentered { Brand() } }.padding(.bottom, hero == nil ? 0 : 92)
                if let title { Text(title).font(.screen).accessibilityAddTraits(.isHeader) }
                if let note { Text(note).foregroundStyle(Ink.quiet).padding(.top, -8) }
                content
            }
            .padding(.horizontal, 20).padding(.bottom, 24).frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
            .background(alignment: .top) { if let hero { Hero(name: hero).frame(height: 320).padding(.top, -70) } }
        }
        .scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) { bottom }.padding(.horizontal, 20).padding(.vertical, Bottom.self == EmptyView.self ? 0 : 10).frame(maxWidth: 620).frame(maxWidth: .infinity).background(Ink.ground)
        }
        .background(Ink.ground).foregroundStyle(Ink.text).toolbar(.hidden)
        #if os(iOS)
        .navigationBarBackButtonHidden()
        #endif
    }
}

extension Screen where Bottom == EmptyView {
    init(_ title: String? = nil, top: Top = .back, hero: String? = nil, note: String? = nil, @ViewBuilder content: () -> Content, @ViewBuilder trailing: () -> Trailing) {
        self.init(title, top: top, hero: hero, note: note, content: content, trailing: trailing, bottom: { EmptyView() })
    }
}
extension Screen where Trailing == EmptyView {
    init(_ title: String? = nil, top: Top = .back, hero: String? = nil, note: String? = nil, @ViewBuilder content: () -> Content, @ViewBuilder bottom: () -> Bottom) {
        self.init(title, top: top, hero: hero, note: note, content: content, trailing: { EmptyView() }, bottom: bottom)
    }
}
extension Screen where Trailing == EmptyView, Bottom == EmptyView {
    init(_ title: String? = nil, top: Top = .back, hero: String? = nil, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, top: top, hero: hero, note: note, content: content, trailing: { EmptyView() }, bottom: { EmptyView() })
    }
}

struct Hero: View {
    let name: String; var symbol = "building.2"
    @AppStorage("solid") private var solid = false         // Reduce transparency: a plainer picture behind text
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Photo(name: name, symbol: symbol).overlay(Ink.ground.opacity(solid ? 0.55 : 0))
            // The clock and the text on top follow the appearance, so the fade does too.
            .overlay { LinearGradient(stops: [.init(color: Ink.ground.opacity(scheme == .light ? 0.8 : 0.45), location: 0), .init(color: Ink.ground.opacity(scheme == .light ? 0.3 : 0), location: 0.4), .init(color: Ink.ground.opacity(0.7), location: 0.8), .init(color: Ink.ground, location: 1)], startPoint: .top, endPoint: .bottom) }
    }
}

struct BackButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "chevron.left").font(.title2.weight(.medium)).frame(width: 34, height: 44, alignment: .leading).contentShape(.rect) }
            .buttonStyle(.quiet).accessibilityLabel("Back").keyboardShortcut(.cancelAction)
    }
}
struct IconButton: View {
    let symbol: String; let label: String; var badge = false; let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title3).frame(width: 40, height: 44).contentShape(.rect)
                .overlay(alignment: .topTrailing) { if badge { Circle().fill(Ink.red).frame(width: 9, height: 9).offset(x: -5, y: 9) } }
        }
        .buttonStyle(.quiet).accessibilityLabel(badge ? label + ", unread" : label)
    }
}

/// Centered symbol, title and explanation: offline, expired code, camera off, empty day.
struct Status: View {
    let symbol: String; let title: String; let text: String
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 62, weight: .light)).symbolRenderingMode(.palette).foregroundStyle(Ink.limeText, Ink.text).frame(height: 88).accessibilityHidden(true)
            Text(title).font(.screen).accessibilityAddTraits(.isHeader)
            Text(text).foregroundStyle(Ink.quiet)
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 20)
    }
}
