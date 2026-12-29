import AVFoundation
import AvenureKit
import PhotosUI
import SwiftUI
import Vision

/// What a picture says, worked out on this device by Apple's Vision. The picture is never sent anywhere.
enum PictureReader {
    static func foods(_ i: CGImage) async -> PhotoFoodSuggestions {
        let r = try? await ClassifyImageRequest().perform(on: i)
        return PhotoFood.suggestions((r ?? []).map { ($0.identifier, $0.confidence) })
    }
    static func label(_ i: CGImage) async -> LabelReading {
        var q = RecognizeTextRequest(); q.recognitionLevel = .accurate; q.usesLanguageCorrection = false
        let found = (try? await q.perform(on: i)) ?? []
        // Rows of a table come back as separate boxes: put boxes at the same height on one line, left to right.
        var rows: [(y: Double, parts: [(x: Double, text: String)])] = []
        for o in found.sorted(by: { $0.boundingBox.origin.y > $1.boundingBox.origin.y }) {
            guard let t = o.topCandidates(1).first?.string else { continue }
            let y = Double(o.boundingBox.origin.y + o.boundingBox.height / 2), x = Double(o.boundingBox.origin.x)
            if let n = rows.indices.last, abs(rows[n].y - y) < Double(o.boundingBox.height) * 0.6 { rows[n].parts.append((x, t)) } else { rows.append((y, [(x, t)])) }
        }
        return LabelReader.read(rows.map { $0.parts.sorted { $0.x < $1.x }.map(\.text).joined(separator: " ") })
    }
    static func barcode(_ i: CGImage) async -> String? {
        ((try? await DetectBarcodesRequest().perform(on: i)) ?? []).compactMap(\.payloadString).first { (8...14).contains($0.count) && $0.allSatisfy(\.isNumber) }
    }
}

enum ProductLookup {
    /// Sends the barcode number and nothing else, without cookies or a cache.
    static func product(_ code: String) async throws -> Food {
        let r = try FoodSources.offProduct(code, allowed: Prefs.on.bool(forKey: Prefs.foodLookup))
        let s = URLSession(configuration: .ephemeral); defer { s.finishTasksAndInvalidate() }
        let (data, answer) = try await s.data(for: r)
        Shared.note("Barcode number to Open Food Facts")
        if (answer as? HTTPURLResponse)?.statusCode == 404 { throw FoodSourceError.notFound }
        return try FoodSources.parseOFFProduct(data)
    }
}

/// The camera. The session runs on its own queue; pictures are handed over in memory and not stored.
final nonisolated class Camera: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.avenure.camera"), output = AVCapturePhotoOutput()
    private var front = false, waiting: CheckedContinuation<Data?, Never>?     // used only on `queue`

    static var allowed: Bool? { switch AVCaptureDevice.authorizationStatus(for: .video) { case .authorized: true; case .notDetermined: nil; default: false } }
    static var exists: Bool { AVCaptureDevice.default(for: .video) != nil }

    private func device() -> AVCaptureDevice? {
        #if os(iOS)
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: front ? .front : .back)
        #else
        AVCaptureDevice.default(for: .video)
        #endif
    }
    private func configure() {
        session.beginConfiguration(); defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)
        session.sessionPreset = .photo
        if let d = device(), let i = try? AVCaptureDeviceInput(device: d), session.canAddInput(i) { session.addInput(i) }
        if session.outputs.isEmpty, session.canAddOutput(output) { session.addOutput(output) }
    }
    func start() { queue.async { if self.session.inputs.isEmpty { self.configure() }; if !self.session.isRunning { self.session.startRunning() } } }
    func stop() { queue.async { self.light(false); if self.session.isRunning { self.session.stopRunning() }; self.waiting?.resume(returning: nil); self.waiting = nil } }
    func flip() { queue.async { self.front.toggle(); self.configure() } }
    func light(_ on: Bool) {
        #if os(iOS)
        queue.async { guard let d = self.device(), d.hasTorch, (try? d.lockForConfiguration()) != nil else { return }; d.torchMode = on ? .on : .off; d.unlockForConfiguration() }
        #endif
    }
    func picture() async -> Data? {
        await withCheckedContinuation { k in
            queue.async {
                guard self.waiting == nil, self.output.connection(with: .video)?.isActive == true else { k.resume(returning: nil); return }
                self.waiting = k
                self.output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
            }
        }
    }
    func photoOutput(_ o: AVCapturePhotoOutput, didFinishProcessingPhoto p: AVCapturePhoto, error: (any Error)?) {
        let d = error == nil ? p.fileDataRepresentation() : nil
        queue.async { self.waiting?.resume(returning: d); self.waiting = nil }
    }
}

#if os(iOS)
struct Preview: UIViewRepresentable {
    let session: AVCaptureSession
    final class V: UIView { override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self } }
    func makeUIView(context: Context) -> V { let v = V(), l = v.layer as! AVCaptureVideoPreviewLayer; l.session = session; l.videoGravity = .resizeAspectFill; return v }
    func updateUIView(_ v: V, context: Context) {}
}
#else
struct Preview: NSViewRepresentable {
    let session: AVCaptureSession
    func makeNSView(context: Context) -> NSView { let v = NSView(), l = AVCaptureVideoPreviewLayer(session: session); l.videoGravity = .resizeAspectFill; v.layer = l; v.wantsLayer = true; return v }
    func updateNSView(_ v: NSView, context: Context) {}
}
#endif

struct ScanView: View {
    let type: MealType
    enum Mode: String, CaseIterable { case barcode, meal, label }
    @State private var mode = Mode.meal
    @State private var camera = Camera()
    @State private var allowed = Camera.allowed
    @State private var light = false
    @State private var working = false
    @State private var message: String?
    @State private var asking: String?                       // a barcode waiting for permission to be looked up
    @State private var pick: PhotosPickerItem?
    @State private var picked: Data?
    @State private var draft: Draft?
    @State private var label: LabelReading?
    @Environment(Nav.self) private var nav
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    struct Draft: Hashable { var meal: Meal; var photo: Data?; var maybe: [LoggedFood] = []; var unknown: [String]; func hash(into h: inout Hasher) { h.combine(meal.id) } }

    var body: some View {
        NavigationStack {
            Group { if allowed == false { off } else { scanner } }
                .background(Ink.ground).foregroundStyle(Ink.text).toolbar(.hidden)
                .navigationDestination(item: $draft) { ReviewMeal(meal: $0.meal, new: true, photo: $0.photo, maybe: $0.maybe, unknown: $0.unknown) }
                .sheet(isPresented: Binding(get: { label != nil }, set: { if !$0 { label = nil } })) { if let l = label {
                    ManualFood(name: "", amounts: l.per100g(assumingGramsPerMillilitre: 1) ?? NutrientAmounts(), source: .label, portion: l.servingGrams.map { Portion(name: l.servingDescription ?? "serving", grams: $0) }) { f in label = nil; review(f) }.presentationBackground(Ink.ground)
                } }
        }
        .task { if allowed == nil, Camera.exists { allowed = await AVCaptureDevice.requestAccess(for: .video) }; if allowed == true { camera.start() } }
        .onDisappear { camera.stop() }
        .onChange(of: pick) { Task { if let d = try? await pick?.loadTransferable(type: Data.self) { picked = d; pick = nil; await read(d) } } }
        .confirmationDialog("Look up this barcode?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible) {
            Button("Look it up") { if let c = asking { Prefs.on.set(true, forKey: Prefs.foodLookup); Task { await look(c) } } }
        } message: { Text("Only the number is sent to Open Food Facts, a free public database. You can turn this off in Settings, AI & privacy.") }
    }

    private var scanner: some View {
        VStack(spacing: 16) {
            ZStack {
                if Camera.exists { Preview(session: camera.session) }
                else { Color(white: 0.08); if let picked, let i = Pictures.image(picked) { Color.clear.overlay { i.resizable().scaledToFill() }.clipped() } else { Text("No camera here. Choose a photo below.").foregroundStyle(.white.opacity(0.7)) } }
                Corners().padding(.horizontal, 34).frame(height: mode == .barcode ? 170 : 340)
                if working { ProgressView().controlSize(.large).tint(.white).padding(24).background(.black.opacity(0.6), in: .rect(cornerRadius: 16)) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).clipped().ignoresSafeArea(edges: .top)
            .overlay(alignment: .top) {
                HStack { BackButton { dismiss() }; Spacer()
                    if Camera.exists { IconButton(symbol: light ? "bolt.fill" : "bolt", label: light ? "Turn light off" : "Turn light on") { light.toggle(); camera.light(light) }; IconButton(symbol: "arrow.triangle.2.circlepath.camera", label: "Switch camera") { light = false; camera.flip() } } }
                    .foregroundStyle(.white).padding(.horizontal, 20)
            }
            if let message { Text(message).multilineTextAlignment(.center).padding(.horizontal, 20) }
            Segments(options: Mode.allCases.map { ($0, $0.rawValue.capitalized) }, choice: $mode).frame(maxWidth: 380).padding(.horizontal, 20).onChange(of: mode) { message = nil }
            HStack {
                PhotosPicker(selection: $pick, matching: .images) { [picked] in
                    Thumb(data: picked)
                }
                .buttonStyle(.quiet).accessibilityLabel("Choose a photo")
                Spacer()
                Button { Task { await shoot() } } label: { Circle().fill(Ink.button).frame(width: 66, height: 66).padding(6).overlay { Circle().strokeBorder(Ink.button, lineWidth: 4) } }.buttonStyle(.quiet).disabled(working || !Camera.exists).accessibilityLabel("Take picture")
                Spacer()
                Color.clear.frame(width: 58, height: 58)
            }
            .padding(.horizontal, 30).padding(.bottom, 16)
        }
    }
    private var off: some View {
        Screen {
            Status(symbol: "camera", title: "Camera access is off", text: "Allow the camera to scan food, or log your meal without it.").padding(.top, 60)
            Button("Open Settings") {
                #if os(iOS)
                openURL(URL(string: UIApplication.openSettingsURLString)!)
                #else
                openURL(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                #endif
            }
            .buttonStyle(.main)
            Button("Log meal manually") { nav.sheet = .addMeal(type) }.buttonStyle(.outline)
            LinkButton("Not now") { dismiss() }.frame(maxWidth: .infinity)
        }
    }

    private func shoot() async {
        working = true; message = nil
        if let d = await camera.picture() { picked = d; await read(d) } else { message = "The picture couldn't be taken. Try again."; working = false }
    }
    private func read(_ d: Data) async {
        working = true; message = nil; defer { working = false }
        guard let i = Pictures.cg(d, longest: 2000) else { message = "That picture couldn't be opened."; return }
        switch mode {
        case .meal:
            let s = await PictureReader.foods(i), e = FoodTable.estimate(from: s)
            if s.isEmpty { message = "No food was recognised. Try more light and the whole plate, or add the meal by hand."; return }
            // What was seen, never a dish name that was guessed.
            draft = Draft(meal: Meal(type: type, eatenAt: .now, title: e.items.map(\.food.name).joined(separator: ", "), items: e.items), photo: d, maybe: e.maybe, unknown: e.unknown)
        case .barcode:
            guard let code = await PictureReader.barcode(i) else { message = "No barcode was found. Fill the frame with it and hold still."; return }
            if let known = store.meals.flatMap(\.items).first(where: { $0.food.barcode == code })?.food { review(known) }
            else if Prefs.on.bool(forKey: Prefs.foodLookup), Prefs.on.object(forKey: Prefs.ask) as? Bool == false { await look(code) } else { asking = code }
        case .label:
            let l = await PictureReader.label(i)
            if l.foundAnything { label = l } else { message = "The nutrition table couldn't be read. Hold the camera flat above it." }
        }
    }
    private func look(_ code: String) async {
        working = true; defer { working = false }
        do { review(try await ProductLookup.product(code)) }
        catch FoodSourceError.notFound { message = "This product isn't in Open Food Facts. Scan its label instead." }
        catch { message = "The product couldn't be looked up. Check your connection, or scan the label instead." }
    }
    private func review(_ f: Food) {
        let g = f.portions.first?.grams ?? 100
        guard let i = try? LoggedFood(food: f, amount: .mass(g, .gram), portionIsEstimated: true) else { return }
        draft = Draft(meal: Meal(type: type, eatenAt: .now, title: f.name, items: [i]), photo: nil, unknown: [])
    }
}

private struct Thumb: View {
    let data: Data?
    var body: some View {
        Group { if let i = data.flatMap(Pictures.image) { i.resizable().scaledToFill() } else { Image(systemName: "photo.on.rectangle").font(.title2) } }
            .frame(width: 58, height: 58).background(Ink.card).clipShape(.rect(cornerRadius: 12)).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.strongLine) }
    }
}

private struct Corners: View {
    var body: some View {
        GeometryReader { g in
            Path { p in
                let w = g.size.width, h = g.size.height, l: CGFloat = 40, r: CGFloat = 14
                for (x, y, sx, sy) in [(0.0, 0.0, 1.0, 1.0), (w, 0, -1, 1), (0, h, 1, -1), (w, h, -1, -1)] {
                    p.move(to: CGPoint(x: x, y: y + sy * l)); p.addLine(to: CGPoint(x: x, y: y + sy * r)); p.addQuadCurve(to: CGPoint(x: x + sx * r, y: y), control: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x + sx * l, y: y))
                }
            }
            .stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}
