import AppKit
import CryptoKit
import SwiftUI

// Measures how close other people (or a photo of you) get to unlocking. Saves a nickname and scores, never pictures or face data.

struct FaceTest: Codable {
    enum Who: String, Codable, CaseIterable {
        case stranger, family, picture, me
        var label: String {
            switch self {
            case .stranger: "Someone else"
            case .family: "Close family"
            case .picture: "Photo or video of me"
            case .me: "Me"
            }
        }
        var needsName: Bool { self == .stranger || self == .family }
    }
    let date: Date
    let who: Who
    let name: String           // a nickname or number, so repeat scans count as one person
    let unlocked: Bool         // the real lock-screen rule would have let them in
    let best: Float            // highest 6-read score in the scan; a cut-off above this keeps them out
    let scores: [Float]        // every read
    let brightness: Double
    let registration: String   // results only count for the registration they were made against
}

struct FaceTestSummary: Equatable {
    let who: FaceTest.Who
    let people: Int, scans: Int, unlocked: Int
    let lowest: Float, highest: Float
}

func summarise(_ tests: [FaceTest]) -> [FaceTestSummary] {
    FaceTest.Who.allCases.compactMap { who in
        let t = tests.filter { $0.who == who }
        guard let low = t.map(\.best).min(), let high = t.map(\.best).max() else { return nil }
        return FaceTestSummary(who: who, people: Set(t.map { $0.name.lowercased() }).count, scans: t.count,
                               unlocked: t.filter(\.unlocked).count, lowest: low, highest: high)
    }
}

/// If none of `people` got in, the true share of people who would could still be this high (95% confidence).
func highestPossibleRate(people: Int) -> Double { people > 0 ? 1 - pow(0.05, 1 / Double(people)) : 1 }

/// A short fingerprint of the registration. It can't be turned back into a face.
func registrationID(_ template: [Float]) -> String {
    SHA256.hash(data: template.withUnsafeBytes { Data($0) }).prefix(4).map { String(format: "%02x", $0) }.joined()
}

final class FaceTestModel: ObservableObject {
    static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/facelock/face-tests.json")

    @Published var who = FaceTest.Who.stranger
    @Published var name = ""
    @Published var running = false
    @Published var faceStatus = "Starting camera…"
    @Published var result = "Ask first, then have them look at the camera."
    @Published var tests: [FaceTest] = []

    let capture = FaceCapture()
    private var decider: UnlockDecider?
    private var template: [Float] = []
    private var scores: [Float] = []
    private var lumas: [Double] = []
    private var unlocked = false
    private var deadline = Date.distantPast

    var canStart: Bool { !running && (!who.needsName || !name.trimmingCharacters(in: .whitespaces).isEmpty) }

    /// Only results made against the face registered now.
    var current: [FaceTest] {
        guard let face = FaceStore.shared.enrollment else { return [] }
        let id = registrationID(face.template)
        return tests.filter { $0.registration == id }
    }

    func open() {
        do {
            if let data = try? Data(contentsOf: Self.file) { tests = try JSONDecoder().decode([FaceTest].self, from: data) }
            try capture.configure()
        } catch { faceStatus = "\(error)"; return }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            capture.start(embedEvery: 1) { sample in DispatchQueue.main.async { self.handle(sample) } }
        }
    }

    func close() {
        running = false
        DispatchQueue.global(qos: .userInitiated).async { [self] in capture.stop() }
    }

    func start() {
        guard let face = FaceStore.shared.enrollment else { result = "Register your face in FaceLock first."; return }
        template = face.template
        decider = UnlockDecider(template: template)
        scores = []; lumas = []; unlocked = false
        deadline = Date().addingTimeInterval(scanSeconds)
        result = "Look at the camera…"
        running = true
    }

    /// The lock screen's own decider, but it keeps going after a match so the highest score is known.
    private func handle(_ s: FrameSample) {
        faceStatus = switch s.faceCount {
        case 0: "No face: move into the picture"
        case 1: "Face in frame ✓"
        default: "More than one face: only the person being tested"
        }
        guard running, decider != nil else { return }
        if case .unlock = decider!.feed(s) { unlocked = true }
        if s.faceCount == 1, let e = s.embedding { scores.append(cosine(e, template)) }
        if let l = s.frameLuma { lumas.append(l) }
        if scores.count >= maxReads || Date() > deadline { finish() }
    }

    private func finish() {
        running = false
        guard let best = decider?.best else { result = "Couldn't read that face well enough. Add light and try again. Nothing was saved."; return }
        let test = FaceTest(date: Date(), who: who, name: who.needsName ? name.trimmingCharacters(in: .whitespaces) : "",
                            unlocked: unlocked, best: best, scores: scores, brightness: median(lumas) ?? 0,
                            registration: registrationID(template))
        do {
            // Written before it's shown, so a result on screen is always a saved one.
            try JSONEncoder().encode(tests + [test]).write(to: Self.file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
            tests.append(test)
            result = String(format: unlocked ? "Would have unlocked your Mac (%.2f)" : "Kept out (best %.2f, needs %.2f)", best, matchThreshold)
        } catch { result = "Could not save the result: \(error.localizedDescription)" }
    }
}

struct FaceTestView: View {
    @ObservedObject var model: FaceTestModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CameraPreview(session: model.capture.session)
                .scaleEffect(x: -1, y: 1)
                .frame(width: 400, height: 300)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("Camera preview. \(model.faceStatus)")
            Text(model.faceStatus).font(.callout).foregroundStyle(.secondary)

            Picker("Who is it?", selection: $model.who) {
                ForEach(FaceTest.Who.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .disabled(model.running)
            if model.who.needsName {
                TextField("Nickname or number (same one each time)", text: $model.name)
                    .textFieldStyle(.roundedBorder)
                    .disabled(model.running)
            }
            HStack {
                Button(model.running ? "Testing…" : "Start test") { model.start() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canStart)
                Text(model.result).font(.headline).fixedSize(horizontal: false, vertical: true)
            }

            Divider()
            if model.current.isEmpty {
                Text("No results yet for your current registration.").foregroundStyle(.secondary)
            }
            ForEach(summarise(model.current), id: \.who) { line($0) }
            Text("Only the nickname and scores are saved, on this Mac. No pictures or face data.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 440)
    }

    private func line(_ s: FaceTestSummary) -> some View {
        let count = s.who.needsName ? "\(s.people) \(s.people == 1 ? "person" : "people"), " : ""
        let scans = "\(s.scans) \(s.scans == 1 ? "scan" : "scans")"
        let range = String(format: "best scores %.2f to %.2f", s.lowest, s.highest)
        return VStack(alignment: .leading, spacing: 2) {
            Text("**\(s.who.label)**: \(count)\(scans), \(s.unlocked) unlocked")
                .foregroundStyle(s.unlocked > 0 && s.who != .me ? Color.red : Color.primary)
            Text(s.who == .stranger && s.unlocked == 0
                 ? range + String(format: ". Too few people to be sure: the true rate could be as high as %.0f%%.", highestPossibleRate(people: s.people) * 100)
                 : range)
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
