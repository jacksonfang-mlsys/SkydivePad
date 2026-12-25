import UIKit
import Vision

/// One recognised piece of on-screen text, in screen points.
struct ScreenText { let text: String; let rect: CGRect; var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) } }

/// One accessibility element of the app in front, in upright screen points.
struct ScreenElement {
    let type: Int; let label: String; let value: String; let rect: CGRect; let enabled: Bool; let selected: Bool
    var focused = false
    var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
    /// No name, or a developer's asset name ("player hd2 mini back b") that says nothing to a user.
    var unnamed: Bool {
        guard [9, 43, 14, 17].contains(type), rect.width < 160, rect.height < 160 else { return false }
        if label.isEmpty { return true }
        let l = label.lowercased()
        let ascii = l.unicodeScalars.allSatisfy { $0.value < 128 }
        return ascii && ["icon", "btn", " hd", "hd2", "newui", "mediaplayer", "_", "img", "button"].contains(where: { l.contains($0) }) && l.split(separator: " ").count >= 2
    }
    // XCUIElementType raw values
    static let names: [Int: String] = [9: "button", 10: "radio button", 12: "checkbox", 14: "menu button", 15: "combo box", 16: "menu button", 17: "toolbar button",
                                       20: "key", 33: "slider", 37: "segmented control", 38: "picker", 39: "picker wheel", 40: "switch", 41: "toggle", 42: "link",
                                       43: "image", 44: "app icon", 45: "search field", 49: "text field", 50: "password field", 51: "date picker", 52: "text area",
                                       54: "menu item", 56: "menu item", 75: "cell", 79: "stepper", 80: "tab"]
    var kind: String { ScreenElement.names[type] ?? "" }
}

struct Observation {
    let png: Data               // raw capture, always in the device's portrait orientation
    let image: UIImage          // upright, as the user sees the screen
    let size: CGSize            // upright screen size in points
    var texts: [ScreenText]     // upright coordinates
    let seconds: Double
    var elements: [ScreenElement] = []
    var turns = 0               // clockwise quarter turns applied to the raw capture to make it upright
    var rawSize: CGSize = .zero
    /// What is on screen, for telling whether an action changed anything.
    var signature: String { texts.map { "\($0.text)@\(Int($0.rect.midY / 6))" }.joined(separator: "|") + "#" + elements.map { "\($0.label)=\($0.value)\($0.selected ? "*" : "")@\(Int($0.rect.midY / 6))" }.joined(separator: "|") }
    /// Upright point -> the portrait-fixed point the touch synthesizer expects.
    func dev(_ p: CGPoint) -> CGPoint {
        switch turns {
        case 1: return CGPoint(x: p.y, y: rawSize.height - p.x)
        case 2: return CGPoint(x: rawSize.width - p.x, y: rawSize.height - p.y)
        case 3: return CGPoint(x: rawSize.width - p.y, y: p.x)
        default: return p
        }
    }
    func matches(_ needle: String) -> [ScreenText] {
        let n = needle.lowercased().trimmingCharacters(in: .whitespaces)
        let exact = texts.filter { $0.text.lowercased().trimmingCharacters(in: .whitespaces) == n }
        return exact.isEmpty ? texts.filter { $0.text.lowercased().contains(n) } : exact
    }
    func find(_ needle: String) -> ScreenText? { matches(needle).first }
    func has(_ needle: String) -> Bool { find(needle) != nil }
    var textDump: String { texts.map { "\"\($0.text)\" @(\(Int($0.rect.midX)),\(Int($0.rect.midY)))" }.joined(separator: "\n") }
    /// JPEG for the model, longest edge capped.
    func jpeg(maxEdge: CGFloat = 1280, quality: CGFloat = 0.6, grid: Bool = false, marks: Bool = false) -> Data? {
        let img = image
        let k = min(1, maxEdge / max(img.size.width, img.size.height))
        let sz = CGSize(width: img.size.width * k, height: img.size.height * k)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        return UIGraphicsImageRenderer(size: sz, format: fmt).jpegData(withCompressionQuality: quality) { ctx in
            img.draw(in: CGRect(origin: .zero, size: sz))
            // Number tags on controls that have no usable name, so the model can point at an icon by number instead of guessing pixels.
            if marks {
                let c = ctx.cgContext
                let font = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .heavy)
                for (i, e) in elements.enumerated() where e.unnamed {
                    let q = sz.width / max(size.width, 1)   // control frames are in points, the picture may be in pixels
                    let r = CGRect(x: e.rect.minX * q, y: e.rect.minY * q, width: e.rect.width * q, height: e.rect.height * q)
                    c.setStrokeColor(UIColor(red: 1, green: 0.85, blue: 0, alpha: 0.95).cgColor); c.setLineWidth(1.5); c.stroke(r.insetBy(dx: -1, dy: -1))
                    let t = "\(i)" as NSString
                    let ts = t.size(withAttributes: [.font: font])
                    let box = CGRect(x: max(0, r.minX - 1), y: max(0, r.minY - ts.height - 1), width: ts.width + 6, height: ts.height + 1)
                    c.setFillColor(UIColor(red: 1, green: 0.85, blue: 0, alpha: 1).cgColor); c.fill(box)
                    t.draw(at: CGPoint(x: box.minX + 3, y: box.minY), withAttributes: [.font: font, .foregroundColor: UIColor.black])
                }
            }
            guard grid else { return }
            // Ruler: a line every 100 units of the 0-1000 scale, labelled, so the model can read coordinates off the picture.
            let c = ctx.cgContext
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .bold), .foregroundColor: UIColor.white,
                                                        .backgroundColor: UIColor(red: 0.85, green: 0, blue: 0.4, alpha: 0.9)]
            for i in 1..<20 {
                let major = i % 2 == 0
                c.setStrokeColor(UIColor(red: 0.85, green: 0, blue: 0.4, alpha: major ? 0.55 : 0.22).cgColor); c.setLineWidth(1)
                let x = sz.width * CGFloat(i) / 20, y = sz.height * CGFloat(i) / 20
                c.move(to: CGPoint(x: x, y: 0)); c.addLine(to: CGPoint(x: x, y: sz.height))
                c.move(to: CGPoint(x: 0, y: y)); c.addLine(to: CGPoint(x: sz.width, y: y)); c.strokePath()
                if major {
                    let t = "\(i * 50)" as NSString
                    t.draw(at: CGPoint(x: x + 2, y: 1), withAttributes: attrs); t.draw(at: CGPoint(x: x + 2, y: sz.height - 17), withAttributes: attrs)
                    t.draw(at: CGPoint(x: 1, y: y + 2), withAttributes: attrs); t.draw(at: CGPoint(x: sz.width - 30, y: y + 2), withAttributes: attrs)
                }
            }
        }
    }
}

enum DeviceError: Error, LocalizedError {
    case notReady(String), failed(String)
    var errorDescription: String? { switch self { case .notReady(let s), .failed(let s): return s } }
}

/// Blocking wrapper around SDEngine. Call from a background task.
enum Device {
    static func start() -> (Bool, String) { var l: NSString?; let ok = SDEngine.startSession(&l); return (ok, (l ?? "") as String) }
    static var ready: Bool { SDEngine.isReady() }

    /// `controls` asks for the control list without the (slow) text recognition.
    // The assistant's own floating bar lies over whatever app is in front and takes the taps meant for what is under it.
    // It is in no control list, so it is found by the status word it draws, and dragged out of the way like a finger would.
    nonisolated(unsafe) static var barShown = false
    nonisolated(unsafe) private static var bar: CGRect?      // in device coordinates
    nonisolated(unsafe) private static var parking = (top: CGPoint.zero, bottom: CGPoint.zero)
    static func barFrame(_ texts: [ScreenText]) -> CGRect? {
        let words: Set<String> = ["LISTENING", "THINKING", "WORKING", "PAUSED", "DONE", "FAILED", "聆听中", "思考中", "执行中", "已暂停", "已完成", "未完成"]
        guard barShown, let t = texts.first(where: { words.contains($0.text.trimmingCharacters(in: .whitespaces)) }) else { return nil }
        let k: CGFloat = 0.448   // points per drawn unit at the system's default size; the word is drawn at (196, 30) of 1040 x 200
        return CGRect(x: t.rect.minX - 196 * k, y: t.rect.minY - 32 * k, width: 1040 * k, height: 200 * k).insetBy(dx: -8, dy: -8)
    }
    /// Flick it to the parking place farther from `p`.
    private static func dragBar(awayFrom p: CGPoint) {
        guard let b = bar else { return }
        let far = { (q: CGPoint) in hypot(q.x - p.x, q.y - p.y) }
        try? swipe(CGPoint(x: b.midX, y: b.midY), far(parking.top) > far(parking.bottom) ? parking.top : parking.bottom)
        bar = nil
        Thread.sleep(forTimeInterval: 0.7)
    }
    /// Before pressing: the bar must not be over the point.
    private static func uncover(_ p: CGPoint) { if let b = bar, b.contains(p) { dragBar(awayFrom: p) } }

    static func observe(ocr: Bool = true, controls: Bool? = nil) throws -> Observation {
        var o = try look(ocr: ocr, controls: controls)
        guard ocr else { return o }
        func device(_ f: CGRect) -> CGRect {
            let a = o.dev(CGPoint(x: f.minX, y: f.minY)), b = o.dev(CGPoint(x: f.maxX, y: f.maxY))
            return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        }
        guard var f = barFrame(o.texts) else { bar = nil; return o }
        parking = (o.dev(CGPoint(x: f.midX, y: 70)), o.dev(CGPoint(x: f.midX, y: o.size.height - 70)))
        bar = device(f)
        // Along the top sit back buttons and search boxes, so the bar waits at the bottom.
        if f.midY < o.size.height / 2 {
            dragBar(awayFrom: parking.top)
            o = try look(ocr: ocr, controls: controls)
            guard let g = barFrame(o.texts) else { return o }
            f = g; bar = device(f)
        }
        o.texts.removeAll { f.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }   // its words are not the app's
        return o
    }

    private static func look(ocr: Bool, controls: Bool?) throws -> Observation {
        let wantControls = controls ?? ocr
        let t = Date()
        var l: NSString?
        guard let png = SDEngine.screenshotPNG(&l), let img = UIImage(data: png), let cg = img.cgImage else {
            throw DeviceError.failed("screenshot failed: \(l ?? "")")
        }
        let tShot = Date().timeIntervalSince(t); var tOcr = 0.0, tEls = 0.0; let o0 = Date()
        let scale0 = UIScreen.main.scale
        let raw0 = CGSize(width: CGFloat(cg.width) / scale0, height: CGFloat(cg.height) / scale0)
        let guessTurns = lastTurns
        let guessSize = (guessTurns == 1 || guessTurns == 3) ? CGSize(width: raw0.height, height: raw0.width) : raw0
        let elGroup = DispatchGroup(); let elBox = ElBox()
        if wantControls && useElements {
            elGroup.enter()
            DispatchQueue.global(qos: .userInitiated).async { elBox.els = elements(screen: guessSize); elBox.size = guessSize; elGroup.leave() }
        }
        let scale = UIScreen.main.scale
        let rawSize = CGSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale)
        // The capture is always portrait-oriented. Read it once to learn which way the text runs,
        // then turn it upright so the model and the OCR see what the user sees.
        var (texts, turns) = ocr ? recognise(cg, size: rawSize) : ([], lastTurns)
        var upright = img, size = rawSize
        if ocr && texts.count < 3 { turns = lastTurns } else if ocr { lastTurns = turns }
        if turns != 0 {
            let o: UIImage.Orientation = turns == 1 ? .right : turns == 2 ? .down : .left
            let turned = UIImage(cgImage: cg, scale: 1, orientation: o)
            let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
            upright = UIGraphicsImageRenderer(size: turned.size, format: fmt).image { _ in turned.draw(at: .zero) }
            size = turns == 2 ? rawSize : CGSize(width: rawSize.height, height: rawSize.width)
            if ocr, let ucg = upright.cgImage { texts = recognise(ucg, size: size).0 }
        }
        tOcr = Date().timeIntervalSince(o0)
        var obs = Observation(png: png, image: upright, size: size, texts: texts, seconds: 0, turns: turns, rawSize: rawSize)
        let e0 = Date()
        if wantControls && useElements {
            // The control list was requested alongside the text recognition, assuming the iPad was not turned since the last look.
            elGroup.wait()
            obs.elements = (guessTurns == turns && elBox.size == size) ? elBox.els : elements(screen: size)
        }
        tEls = Date().timeIntervalSince(e0)
        if ocr { timing.append(String(format: "observe shot=%.2f ocr=%.2f controls=%.2f", tShot, tOcr, tEls)) }
        return Observation(png: png, image: upright, size: size, texts: texts, seconds: Date().timeIntervalSince(t), elements: obs.elements, turns: turns, rawSize: rawSize)
    }

    nonisolated(unsafe) private static var lastTurns = 0
    nonisolated(unsafe) static var useElements = true
    /// Per-stage timings of the current run, for diagnosing latency.
    nonisolated(unsafe) static var timing: [String] = []
    /// Top edge of the on-screen keyboard in upright points, when one is showing.
    nonisolated(unsafe) static var keyboardTop: CGFloat?

    /// Controls the front app exposes to accessibility: what can be pressed, typed into or toggled, with exact frames.
    static func elements(screen: CGSize) -> [ScreenElement] {
        // The accessibility request can stall on some screens; never let it hold up a step.
        let sem = DispatchSemaphore(value: 0); let box = JSONBox()
        DispatchQueue.global().async { var l: NSString?; box.s = SDEngine.elementsJSON(&l); sem.signal() }
        guard sem.wait(timeout: .now() + 5) == .success else { return [] }
        guard let j = box.s, let arr = try? JSONSerialization.jsonObject(with: Data(j.utf8)) as? [[String: Any]] else { return [] }
        var out: [ScreenElement] = []
        let bounds = CGRect(origin: .zero, size: screen)
        // The home screen reports frames in the fixed portrait space even when the iPad is held sideways; apps report upright ones.
        // A process whose frames run past the bottom of the upright screen but fit the portrait one is reporting sideways frames.
        var sideways = Set<Int>()
        if (lastTurns == 1 || lastTurns == 3), screen.width > screen.height {
            var over: [Int: Bool] = [:]
            for d in arr {
                let p = d["p"] as? Int ?? 0, x = d["x"] as? Double ?? 0, y = d["y"] as? Double ?? 0, w = d["w"] as? Double ?? 0, h = d["h"] as? Double ?? 0
                if (d["t"] as? Int ?? 0) != 44 { continue }   // judge by the app icons: only the home screen has them
                if x + w > screen.height + 2 { over[p] = false } else if y + h > screen.height + 2, over[p] == nil { over[p] = true }
            }
            sideways = Set(over.filter { $0.value }.keys)
        }
        func frame(_ d: [String: Any]) -> CGRect {
            let r = CGRect(x: d["x"] as? Double ?? 0, y: d["y"] as? Double ?? 0, width: d["w"] as? Double ?? 0, height: d["h"] as? Double ?? 0)
            guard sideways.contains(d["p"] as? Int ?? 0) else { return r }
            return lastTurns == 1 ? CGRect(x: screen.width - r.maxY, y: r.minX, width: r.height, height: r.width) : CGRect(x: r.minY, y: screen.height - r.maxX, width: r.height, height: r.width)
        }
        // Plain text on screen, used to name controls that have no name of their own (a video card, a list row).
        let statics: [(String, CGRect)] = arr.compactMap { d in
            guard (d["t"] as? Int) == 48, let l = d["l"] as? String, l.count >= 2 else { return nil }
            return (l.replacingOccurrences(of: "\n", with: " "), frame(d))
        }
        var derived = Set<String>()
        for d in arr {
            let t = d["t"] as? Int ?? 0
            guard ScreenElement.names[t] != nil else { continue }
            let r = frame(d)
            // The status bar belongs to the system: its "Return to <app>" button leaves the app being used.
            if r.midY < 28 { continue }
            if r.midX > screen.width || r.midX < 0 { continue }   // scrolled off sideways: a tap there cannot reach it
            var label = (d["l"] as? String ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            var isDerived = false
            if label.isEmpty, t == 75 || (t == 9 && r.width > 90 && r.height > 60), r.width * r.height < screen.width * screen.height * 0.35 {
                // Name it after the longest piece of text inside it: for a card that is the title.
                let inside = statics.filter { r.insetBy(dx: -2, dy: -2).contains(CGPoint(x: $0.1.midX, y: $0.1.midY)) }
                if let best = inside.max(by: { $0.0.count < $1.0.count }) { label = best.0; isDerived = true }
            }
            if (t == 43 || t == 75) && label.isEmpty { continue }
            if t == 38 { continue }   // the picker container; its wheels are the controls
            if out.contains(where: { $0.type == t && abs($0.rect.midX - r.midX) < 3 && abs($0.rect.midY - r.midY) < 3 && $0.label == label }) { continue }
            if isDerived { derived.insert("\(t):\(Int(r.midX)),\(Int(r.midY)),\(Int(r.width))") }
            out.append(ScreenElement(type: t, label: String(label.prefix(60)), value: String((d["v"] as? String ?? "").prefix(40)), rect: r,
                                     enabled: (d["e"] as? Bool) ?? true, selected: (d["s"] as? Bool) ?? false, focused: (d["f"] as? Bool) ?? false))
        }
        // A row that only wraps a real, named control (a switch, a slider, a field) is not a control itself: keep the inner one.
        let all = out
        out.removeAll { c in
            guard derived.contains("\(c.type):\(Int(c.rect.midX)),\(Int(c.rect.midY)),\(Int(c.rect.width))") else { return false }
            return all.contains { o in o.type != 75 && o.type != 43 && !o.unnamed && !(o.rect == c.rect) && c.rect.insetBy(dx: -2, dy: -2).contains(o.center) && !derived.contains("\(o.type):\(Int(o.rect.midX)),\(Int(o.rect.midY)),\(Int(o.rect.width))") }
        }
        // An on-screen keyboard covers whatever is under it, but the app still reports those controls.
        // Drop them so nothing aims a tap through the keyboard and hits a key instead.
        let keys = out.filter { $0.type == 20 }
        if keys.count >= 20, let top = keys.map(\.rect.minY).min(), top > screen.height * 0.3 {
            let cover = top - 78     // the suggestion bar sits above the first key row
            out.removeAll { $0.type != 20 && $0.rect.midY >= cover && !(($0.type == 9 || $0.type == 75) && $0.rect.midY < top) }
            keyboardTop = cover
        } else { keyboardTop = nil }
        out.sort { ($0.rect.midY, $0.rect.midX) < ($1.rect.midY, $1.rect.midX) }
        return Array(out.prefix(140))
    }

    /// OCR plus the clockwise quarter turns needed to make the text upright (from the direction text lines run).
    private static func recognise(_ cg: CGImage, size: CGSize) -> ([ScreenText], Int) {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        req.recognitionLanguages = ["en-US", "zh-Hans"]
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        var texts: [ScreenText] = []
        var votes = [0.0, 0.0, 0.0, 0.0]
        for o in req.results ?? [] {
            guard let c = o.topCandidates(1).first else { continue }
            let b = o.boundingBox   // normalised, origin bottom-left
            texts.append(ScreenText(text: c.string, rect: CGRect(x: b.minX * size.width, y: (1 - b.maxY) * size.height,
                                                                 width: b.width * size.width, height: b.height * size.height)))
            guard c.string.count >= 3 else { continue }
            let dx = (o.topRight.x - o.topLeft.x) * size.width, dy = -(o.topRight.y - o.topLeft.y) * size.height
            let wgt = Double(c.string.count)
            if abs(dx) >= abs(dy) { votes[dx >= 0 ? 0 : 2] += wgt } else { votes[dy < 0 ? 1 : 3] += wgt }
        }
        return (texts, votes.firstIndex(of: votes.max() ?? 0) ?? 0)
    }

    private static func check(_ ok: Bool, _ e: NSString?, _ what: String) throws { if !ok { throw DeviceError.failed("\(what) failed: \(e ?? "")") } }
    static func tap(_ p: CGPoint) throws { uncover(p); var e: NSString?; try check(SDEngine.tapX(p.x, y: p.y, error: &e), e, "tap") }
    static func swipe(_ a: CGPoint, _ b: CGPoint, duration: Double = 0.3) throws {
        var e: NSString?; try check(SDEngine.swipe(fromX: a.x, y: a.y, toX: b.x, y2: b.y, duration: duration, error: &e), e, "swipe")
    }
    static func doubleTap(_ p: CGPoint) throws { uncover(p); var e: NSString?; try check(SDEngine.doubleTapX(p.x, y: p.y, error: &e), e, "double tap") }
    static func hold(_ p: CGPoint, seconds: Double = 1.0) throws { uncover(p); var e: NSString?; try check(SDEngine.holdX(p.x, y: p.y, seconds: seconds, error: &e), e, "hold") }
    /// A small grey copy of the screen, for telling whether a touch changed anything at all.
    nonisolated(unsafe) static var thumbW = 0
    static func thumb() -> [UInt8]? {
        var l: NSString?
        guard let png = SDEngine.screenshotPNG(&l), let cg = UIImage(data: png)?.cgImage else { return nil }
        let w = cg.width / 2, h = cg.height / 2   // point resolution: one changed digit must show
        thumbW = w
        var px = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return px
    }
    static func differs(_ a: [UInt8]?, _ b: [UInt8]?) -> Bool {
        guard let a, let b, a.count == b.count else { return true }
        var n = 0
        for i in 0..<a.count where abs(Int(a[i]) - Int(b[i])) > 24 { n += 1; if n >= 3 { return true } }
        return false
    }
    /// Touch a control and make sure something happened. Rows often report a frame wider than the part that reacts
    /// (a menu's value, a switch, a label with a gesture), so if the middle does nothing try its trailing and leading ends.
    static func touch(_ e: ScreenElement, obs: Observation, _ gesture: (CGPoint) throws -> Void) throws -> String {
        var points = [e.center]
        if e.rect.width > 250 { points += [CGPoint(x: e.rect.maxX - 40, y: e.rect.midY), CGPoint(x: e.rect.minX + 40, y: e.rect.midY)] }
        let before = points.count > 1 ? thumb() : nil
        for (i, p) in points.enumerated() {
            try gesture(obs.dev(p))
            if points.count == 1 { return "" }
            Thread.sleep(forTimeInterval: 0.35)
            if differs(before, thumb()) { return i == 0 ? "" : " (the middle did nothing; its \(i == 1 ? "right" : "left") end reacted)" }
        }
        return " (nothing on screen changed)"
    }
    /// A tap that changes the page animates for a moment, and the old page's controls are still listed meanwhile:
    /// wait until two looks in a row agree (at most about two seconds).
    static func waitUntilStill(_ size: CGSize) {
        func look() -> String { elements(screen: size).map { "\($0.label)\(Int($0.rect.midX)),\(Int($0.rect.midY))" }.joined(separator: "|") }
        Thread.sleep(forTimeInterval: 0.3)
        var last = look()
        for _ in 0..<5 {
            Thread.sleep(forTimeInterval: 0.3)
            let now = look()
            if now == last { return }
            last = now
        }
    }
    static func type(_ s: String) throws { var e: NSString?; try check(SDEngine.typeText(s, error: &e), e, "type") }
    static func home() throws { var e: NSString?; try check(SDEngine.pressHome(&e), e, "home") }
    static func launch(_ bundle: String) throws {
        var e: NSString?
        if SDEngine.launchApp(bundle, method: "session", error: &e) { return }
        try check(SDEngine.launchApp(bundle, method: "ls", error: &e), e, "launch \(bundle)")
    }
}

final class JSONBox: @unchecked Sendable { var s: String? }
final class ElBox: @unchecked Sendable { var els: [ScreenElement] = []; var size: CGSize = .zero }
