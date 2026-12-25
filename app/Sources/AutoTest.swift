import AVFoundation
import Speech
import UIKit

/// DEV-1 M0 matrix, run by the app itself on the iPad (launch with SKYDIVE_AUTOTEST=<test page URL>).
/// Results go to Documents/m0_native.json; cropped screenshots show only the test page.
enum AutoTest {
    struct Row: Codable { let test: String; let result: String; let evidence: String; let run: RunResult? }

    static func count(_ o: Observation) -> Int {
        guard let t = o.find("Tap count") else { return -1 }
        let tail = t.text.components(separatedBy: ":").last?.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "O", with: "0") ?? ""
        return Int(tail) ?? -1
    }

    static func save(_ o: Observation, _ name: String, docs: URL) {
        guard let img = o.image.cgImage else { return }
        let s = CGFloat(img.width) / o.size.width
        if let c = img.cropping(to: CGRect(x: 0, y: 130 * s, width: CGFloat(img.width), height: 560 * s)) {
            try? UIImage(cgImage: c).jpegData(compressionQuality: 0.7)?.write(to: docs.appendingPathComponent(name))
        }
    }

    /// Debug script: steps separated by ';'. '!sleep N', '!obs', '!reauth', '!url <u>' or a plain command for the stub brain.
    @MainActor static func script(_ sc: String, model: AppModel) async {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var out = ""
        func w(_ s: String) { out += s + "\n"; try? out.write(to: docs.appendingPathComponent("script.txt"), atomically: true, encoding: .utf8) }
        for raw in sc.split(separator: ";") {
            let c = raw.trimmingCharacters(in: .whitespaces)
            let t0 = Date()
            if c.hasPrefix("!appearance ") { UserDefaults.standard.set(String(c.dropFirst(12)), forKey: "appearance"); w("appearance set"); continue }
            if c.hasPrefix("!uilang ") { UserDefaults.standard.set(String(c.dropFirst(8)), forKey: "uiLang"); w("uiLang set"); continue }
            if c.hasPrefix("!stopafter ") {
                let f = CancelFlag(); AgentLoop.cancelNow = f
                DispatchQueue.global().asyncAfter(deadline: .now() + (Double(c.dropFirst(11)) ?? 3)) { f.set() }
                w("stop scheduled"); continue
            }
            if c == "!stopclear" { AgentLoop.cancelNow = nil; w("stop cleared"); continue }
            if c.hasPrefix("!routes ") {   // Documents/<file>: utterance<TAB>yes|no<TAB>accepted|answers
                let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(String(c.dropFirst(8)))
                let rows = ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").map { $0.split(separator: "\t").map(String.init) }.filter { $0.count == 3 && !$0[0].hasPrefix("#") }
                var good = 0, times: [Double] = []
                for r in rows {
                    let t = Date()
                    var got = "error"
                    do { got = try await Router.route(r[0], playerOnScreen: r[1] == "yes", baseURL: Settings.baseURL, model: Settings.model, apiKey: Settings.apiKey).description }
                    catch { got = "error: \(error.localizedDescription)" }
                    times.append(Date().timeIntervalSince(t))
                    let ok = r[2].split(separator: "|").contains { $0.lowercased() == got.lowercased() || ($0 == "screen" && got == "task") }
                    if ok { good += 1 } else { w("route MISS \(r[0]) -> \(got) (want \(r[2]))") }
                }
                times.sort()
                w("route \(good)/\(rows.count) median \(String(format: "%.2f", times.isEmpty ? 0 : times[times.count / 2]))s"); continue
            }
            if c == "!models" {   // ids of the models the saved key can use (listing costs nothing)
                var req = URLRequest(url: URL(string: Settings.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/models")!)
                req.setValue("Bearer \(Settings.apiKey)", forHTTPHeaderField: "Authorization")
                let data = (try? await URLSession.shared.data(for: req))?.0 ?? Data()
                let ids = (((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }.sorted()
                let skip = ["audio", "realtime", "tts", "transcribe", "image", "embedding", "moderation", "search", "whisper", "dall", "sora", "instruct"]
                for (i, chunk) in stride(from: 0, to: ids.count, by: 1).map({ ($0, ids[$0]) }).filter({ id in !skip.contains { id.1.contains($0) } }).map(\.1).enumerated().reduce(into: [[String]](), { a, x in if x.offset % 15 == 0 { a.append([]) }; a[a.count - 1].append(x.element) }).enumerated() { w("models \(i): " + chunk.joined(separator: " ")) }
                continue
            }
            if c == "!forget" { Media.forget(); w("forgot learned buttons"); continue }
            if c.hasPrefix("!stopword ") {
                let list = c.dropFirst(10).split(separator: "/").map(String.init)
                w("stopword " + list.map { "\($0)=\(Voice.meansStop($0, busy: false) ? "S" : "-")\(Voice.meansStop($0, busy: true) ? "S" : "-")" }.joined(separator: " ")); continue
            }
            if c.hasPrefix("!sleep") { try? await Task.sleep(nanoseconds: UInt64((Double(c.dropFirst(6).trimmingCharacters(in: .whitespaces)) ?? 1) * 1e9)); w("slept"); continue }
            if c.hasPrefix("!url") { let ok = await UIApplication.shared.open(URL(string: c.dropFirst(4).trimmingCharacters(in: .whitespaces))!); w("open url \(ok)"); continue }
            if c == "!volume" { w(String(format: "volume %.3f", AVAudioSession.sharedInstance().outputVolume)); continue }
            if c == "!bar" { await MainActor.run { model.launch() }; w("bar requested"); continue }
            if c.hasPrefix("!voice") { model.keepAlive.stop(); model.voice.start(locale: String(c.dropFirst(6)).trimmingCharacters(in: .whitespaces)); w("voice start requested"); continue }
            if c == "!mic" {
                // Try several audio session setups and report the loudest raw sample each one hears.
                model.voice.stop(); model.keepAlive.stop()
                let ses = AVAudioSession.sharedInstance()
                let setups: [(String, AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)] = [
                    ("record/measurement", .record, .measurement, []), ("record/default", .record, .default, []),
                    ("playAndRecord/default+mix+speaker", .playAndRecord, .default, [.mixWithOthers, .defaultToSpeaker]),
                    ("playAndRecord/default", .playAndRecord, .default, []), ("playAndRecord/voiceChat", .playAndRecord, .voiceChat, [])]
                for (name, cat, mode, opt) in setups {
                    var note = ""
                    do { try ses.setActive(false, options: .notifyOthersOnDeactivation) } catch { note += "deact:\(error.localizedDescription) " }
                    do { try ses.setCategory(cat, mode: mode, options: opt); try ses.setActive(true) } catch { note += "act:\(error.localizedDescription) " }
                    let eng = AVAudioEngine(); let box = PeakBox()
                    let fmt = eng.inputNode.outputFormat(forBus: 0)
                    eng.inputNode.installTap(onBus: 0, bufferSize: 2048, format: fmt) { b, _ in
                        if let r = b.floatChannelData?[0] { for i in 0..<Int(b.frameLength) { box.peak = max(box.peak, abs(r[i])) } }; box.n += 1 }
                    do { try eng.start() } catch { note += "start:\(error.localizedDescription) " }
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    eng.inputNode.removeTap(onBus: 0); eng.stop()
                    w("mic \(name): peak=\(box.peak) buffers=\(box.n) fmt=\(fmt.sampleRate)/\(fmt.channelCount) in=\(ses.currentRoute.inputs.map { $0.portName }) \(note)")
                }
                continue
            }
            if c.hasPrefix("!ax") {
                // "!ax" = summary with names, "!ax quiet" = counts only (for screens with personal content), "!ax loop N" = timing stress test
                let arg = c.dropFirst(3).trimmingCharacters(in: .whitespaces)
                let line: String = await Task.detached {
                    func once() -> (Double, [ScreenElement], Bool) {
                        let t = Date(); let sem = DispatchSemaphore(value: 0); let box = JSONBox()
                        DispatchQueue.global().async { var l: NSString?; box.s = SDEngine.elementsJSON(&l); sem.signal() }
                        let timedOut = sem.wait(timeout: .now() + 20) != .success
                        let els = timedOut ? [] : Device.elements(screen: (try? Device.observe(ocr: false))?.size ?? CGSize(width: 1366, height: 1024))
                        return (Date().timeIntervalSince(t), els, timedOut)
                    }
                    if arg.hasPrefix("loop") {
                        let n = Int(arg.dropFirst(4).trimmingCharacters(in: .whitespaces)) ?? 20
                        var times: [Double] = [], outs = 0, empty = 0
                        for _ in 0..<n { let (t, e, o) = once(); times.append(t); if o { outs += 1 }; if e.isEmpty { empty += 1 } }
                        times.sort()
                        return "ax loop n=\(n) median=\(String(format: "%.2f", times[n / 2]))s max=\(String(format: "%.2f", times.last ?? 0))s timeouts(>20s)=\(outs) empty=\(empty)"
                    }
                    if arg == "raw" {   // every element type the app exposes, before filtering, to see what the filter drops
                        var l: NSString?
                        let arr = (try? JSONSerialization.jsonObject(with: Data((SDEngine.elementsJSON(&l) ?? "[]").utf8)) as? [[String: Any]]) ?? []
                        var h: [Int: Int] = [:], labelled: [Int: Int] = [:]
                        for d in arr { let t = d["t"] as? Int ?? 0; h[t, default: 0] += 1; if !((d["l"] as? String) ?? "").isEmpty { labelled[t, default: 0] += 1 } }
                        return "ax raw total=\(arr.count) types(type:count/labelled)=" + h.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)/\(labelled[$0.key] ?? 0)" }.joined(separator: " ")
                    }
                    let (t, els, o) = once()
                    var kinds: [String: Int] = [:]; for e in els { kinds[e.kind, default: 0] += 1 }
                    let k = kinds.sorted { $0.value > $1.value }.map { "\($0.key)×\($0.value)" }.joined(separator: " ")
                    let names = arg == "quiet" ? "" : " | " + els.filter { !$0.label.isEmpty }.prefix(14).map { "\($0.kind):\($0.label.prefix(18))\($0.value.isEmpty ? "" : "=" + $0.value.prefix(8))" }.joined(separator: ", ")
                    return "ax \(String(format: "%.2f", t))s timeout=\(o) controls=\(els.count) [\(k)]\(names)"
                }.value
                w(line); continue
            }
            if c.hasPrefix("!bench ") { await bench(String(c.dropFirst(7)).trimmingCharacters(in: .whitespaces)); w("bench finished"); continue }
            if c.hasPrefix("!asrbench ") { await asrBench(String(c.dropFirst(10)).trimmingCharacters(in: .whitespaces)); w("asr bench finished"); continue }
            if c.hasPrefix("!setmodel ") { Settings.model = String(c.dropFirst(10)).trimmingCharacters(in: .whitespaces); w("model=\(Settings.model)"); continue }
            if c.hasPrefix("!wakeword ") { Settings.wakeWord = c.hasSuffix("on"); w("wakeWord=\(Settings.wakeWord)"); continue }
            if c.hasPrefix("!wake ") { w("wake(\(c.dropFirst(6))) -> \(Settings.stripWake(String(c.dropFirst(6))) ?? "nil")"); continue }
            if c == "!savesettings" {
                let env = ProcessInfo.processInfo.environment
                if let u = env["SKYDIVE_BASEURL"] { Settings.baseURL = u }
                if let m = env["SKYDIVE_MODEL"] { Settings.model = m }
                if let k = env["SKYDIVE_KEY"] { Settings.apiKey = k }
                Settings.useModel = true
            }
            if c == "!settings" || c == "!savesettings" { w("useModel=\(Settings.useModel) baseURL=\(Settings.baseURL) model=\(Settings.model) keySet=\(!Settings.apiKey.isEmpty)"); continue }
            if c == "!log" { w("voice.listening=\(model.voice.listening) buffers=\(model.voice.buffers) peak=\(model.voice.peak) diag=\(model.voice.diag) note=\(model.voice.note) partial=\(model.voice.partial)\n--- app log ---\n" + model.lines.joined(separator: "\n")); continue }
            let line: String = await Task.detached { () -> String in
                if c == "!reauth" { var l: NSString?; let ok = SDEngine.reauthorize(&l); return "reauth \(ok) \(l ?? "")" }
                if c.hasPrefix("!launch") {
                    let p = c.split(separator: " ").map(String.init); var e: NSString?
                    let ok = SDEngine.launchApp(p[2], method: p[1], error: &e); return "launch \(p[1]) \(p[2]) -> \(ok) \(e ?? "")"
                }
                if c == "!restart" { let (ok, n) = Device.start(); return "restart session \(ok) \(n)" }
                if c.hasPrefix("!do ") {   // run one raw action line against a fresh observation, no model
                    let line = String(c.dropFirst(4))
                    do { let o = try Device.observe()
                         guard let a = Action.parse(line: line) else { return "do: cannot parse" }
                         return "do \(line) -> " + (try AgentLoop.execute(a, obs: o)) } catch { return "do \(line) FAILED \(error)" }
                }
                if c == "!apps" { let l = SDEngine.installedApps().split(separator: "\n"); return "apps \(l.count): " + l.filter { !$0.hasPrefix("com.apple.") }.prefix(12).map { String($0).replacingOccurrences(of: "\t", with: "=") }.joined(separator: ", ") }
                if c.hasPrefix("!find ") {   // controls whose name starts with the text: type, size, position
                    let q = c.dropFirst(6).lowercased()
                    guard let o = try? Device.observe() else { return "no obs" }
                    return "find " + o.elements.filter { $0.label.lowercased().hasPrefix(q) }.map { "\($0.kind)(\($0.type)) \"\($0.label)\" \(Int($0.rect.minX)),\(Int($0.rect.minY)) \(Int($0.rect.width))x\(Int($0.rect.height))" }.joined(separator: " | ")
                }
                if c.hasPrefix("!near ") {   // every raw element, of any type, whose frame contains the point
                    let n = c.dropFirst(6).split(separator: " ").compactMap { Double($0) }
                    guard n.count == 2 else { return "near: need X Y" }
                    var l: NSString?
                    let arr = (try? JSONSerialization.jsonObject(with: Data((SDEngine.elementsJSON(&l) ?? "[]").utf8)) as? [[String: Any]]) ?? []
                    let hit = arr.filter { d in
                        let x = d["x"] as? Double ?? 0, y = d["y"] as? Double ?? 0, w = d["w"] as? Double ?? 0, h = d["h"] as? Double ?? 0
                        return n[0] >= x && n[0] <= x + w && n[1] >= y && n[1] <= y + h && w * h < 40000
                    }
                    return "near " + hit.map { "t\($0["t"] as? Int ?? 0) \"\($0["l"] as? String ?? "")\" id=\($0["id"] as? String ?? "") \(Int($0["x"] as? Double ?? 0)),\(Int($0["y"] as? Double ?? 0)) \(Int($0["w"] as? Double ?? 0))x\(Int($0["h"] as? Double ?? 0))" }.joined(separator: " | ")
                }
                if c.hasPrefix("!pic ") {   // a clean, full-quality screenshot saved under the given name
                    guard let o = try? Device.observe(ocr: false), let j = o.jpeg(maxEdge: 2048, quality: 0.9, grid: false, marks: false) else { return "no pic" }
                    try? j.write(to: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(String(c.dropFirst(5)) + ".jpg")); return "pic saved"
                }
                if c == "!shot" {
                    guard let o = try? Device.observe(), let j = o.jpeg(maxEdge: 1280, quality: 0.6, grid: false, marks: true) else { return "no shot" }
                    try? j.write(to: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("shot.jpg")); return "shot saved"
                }
                if c == "!rawicons" {
                    var l: NSString?
                    let arr = (try? JSONSerialization.jsonObject(with: Data((SDEngine.elementsJSON(&l) ?? "[]").utf8)) as? [[String: Any]]) ?? []
                    return "rawicons " + arr.filter { [44, 9, 43].contains($0["t"] as? Int ?? 0) }.map { "\($0["t"]!):\(($0["l"] as? String ?? "").prefix(10)) p\($0["p"]!) \($0["x"]!),\($0["y"]!) \($0["w"]!)x\($0["h"]!)" }.joined(separator: " | ")
                }
                if c.hasPrefix("!on ") {   // "!on <label or kind:xxx>|<action with # for the control number>": run an action on a control found by name
                    let p = c.dropFirst(4).split(separator: "|", maxSplits: 1).map(String.init)
                    guard p.count == 2 else { return "on: bad syntax" }
                    do { let o = try Device.observe()
                         let key = p[0].lowercased()
                         let i = key.hasPrefix("kind:") ? o.elements.firstIndex { $0.kind == key.dropFirst(5) } : (o.elements.firstIndex { $0.label.lowercased() == key } ?? o.elements.firstIndex { $0.label.lowercased().hasPrefix(key) })
                         guard let i else { return "on \(p[0]): NOT FOUND" }
                         let line = p[1].replacingOccurrences(of: "#", with: "\(i)")
                         guard let a = Action.parse(line: line) else { return "on: cannot parse \(line)" }
                         return "on \(p[0]) \(line) -> " + (try AgentLoop.execute(a, obs: o)) } catch { return "on \(p[0]) FAILED \(error)" }
                }
                if c == "!axlog" { var l: NSString?; let j = SDEngine.elementsJSON(&l) ?? ""; return "axlog json=\(j.count) chars; " + (l as String? ?? "").replacingOccurrences(of: "\n", with: " / ") }
                if c == "!timing" { let t = Device.timing.joined(separator: " | "); Device.timing.removeAll(); return "timing " + t }
                if c == "!state" { return "state " + (AutoTest.fixtureState() ?? "(not found)") }
                if c == "!list" {
                    guard let o = try? Device.observe() else { return "no obs" }
                    return "list " + o.elements.enumerated().map { "[\($0.offset)] \($0.element.kind) \"\($0.element.label.prefix(22))\"\($0.element.value.isEmpty ? "" : "=" + $0.element.value.prefix(12)) \(Int($0.element.rect.midX)),\(Int($0.element.rect.midY))" }.joined(separator: " | ")
                }
                if c == "!roots" {
                    var l: NSString?
                    let arr = (try? JSONSerialization.jsonObject(with: Data((SDEngine.elementsJSON(&l) ?? "[]").utf8)) as? [[String: Any]]) ?? []
                    var seen = Set<String>(); for d in arr { seen.insert("\(d["rw"] ?? "?")x\(d["rh"] ?? "?")") }
                    let o = try? Device.observe()
                    return "roots \(seen.sorted()) turns=\(o?.turns ?? -1) size=\(o?.size ?? .zero) raw=\(o?.rawSize ?? .zero)"
                }
                if c == "!player" { guard let o = try? Device.observe() else { return "no obs" }; return "player \(Media.player(o).map { "\(Int($0.width))x\(Int($0.height))" } ?? "none") title=\(Media.title(o)) buttons=\(o.elements.filter { ["play", "pause"].contains($0.label.lowercased()) }.map(\.label))" }
                if c == "!video" { if let r = Media.video() { return "video \(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height))" }; return "video none" }
                if c == "!moving" { let a = Device.thumb(); Thread.sleep(forTimeInterval: 1.2); return "moving \(Device.differs(a, Device.thumb()))" }
                if c == "!wheels" {
                    guard let o = try? Device.observe() else { return "no obs" }
                    return "wheels " + o.elements.enumerated().filter { [38, 39].contains($0.element.type) }.map { "[\($0.offset)] \($0.element.kind) l=\"\($0.element.label)\" v=\"\($0.element.value)\" \(Int($0.element.rect.minX)),\(Int($0.element.rect.minY)) \(Int($0.element.rect.width))x\(Int($0.element.rect.height))" }.joined(separator: " | ")
                }
                if c == "!obs" {
                    do { let o = try Device.observe(); return "obs ok \(o.texts.count) texts: " + o.texts.prefix(14).map { $0.text }.joined(separator: " | ") }
                    catch { return "obs FAILED \(error.localizedDescription)" }
                }
                let env = ProcessInfo.processInfo.environment
                let useModel = c.hasPrefix("!model "), useSaved = c.hasPrefix("!ai ")   // !ai uses the endpoint saved in the app's Settings
                var brain: Brain = StubBrain()
                if useSaved { brain = ModelBrain(baseURL: Settings.baseURL, model: env["SKYDIVE_STEPMODEL"] ?? Settings.model, apiKey: Settings.apiKey) }
                else if useModel { brain = ModelBrain(baseURL: env["SKYDIVE_BASEURL"] ?? "", model: env["SKYDIVE_MODEL"] ?? "mock", apiKey: env["SKYDIVE_KEY"] ?? "") }
                let r = await AgentLoop.run(intent: useSaved ? String(c.dropFirst(4)) : useModel ? String(c.dropFirst(7)) : c, brain: brain, cancel: AgentLoop.cancelNow ?? CancelFlag())
                return "run '\(c)' by=\(r.decidedBy) decide=\(String(format: "%.2f", r.decideSeconds))s ok=\(r.ok) msg=\(r.message) steps=" + r.steps.map { "\($0.action):\($0.ok):\(String(format: "%.2f", $0.actSeconds))s:\($0.detail)" }.joined(separator: " / ")
            }.value
            w("[\(String(format: "%.2f", Date().timeIntervalSince(t0)))s state=\(UIApplication.shared.applicationState.rawValue)] " + line)
        }
        w("SCRIPT DONE")
    }

    @MainActor static func run(url: String, model: AppModel) async {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        model.log("AUTOTEST \(url)")
        guard let u = URL(string: url) else { return }
        let opened = await UIApplication.shared.open(u)
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        let appState = UIApplication.shared.applicationState.rawValue
        let rows: [Row] = await Task.detached { () -> [Row] in
            var rows: [Row] = []
            let stub = StubBrain(); let cancel = CancelFlag()
            func go(_ intent: String, verify: ((Observation, Observation, Int) -> (Bool, String))? = nil) async -> RunResult {
                cancel.reset(); return await AgentLoop.run(intent: intent, brain: stub, cancel: cancel, verify: verify)
            }
            func obs() -> Observation? { try? Device.observe() }
            func add(_ t: String, _ pass: Bool, _ ev: String, _ r: RunResult? = nil) { rows.append(Row(test: t, result: pass ? "PASS" : "FAIL", evidence: ev, run: r)) }

            _ = await go("tap Reset Test")
            // 1 observation while another app (Safari) is in front and this app is in the background
            if let o = obs() {
                save(o, "native_01_initial.jpg", docs: docs)
                add("screen capture + on-screen text (app in background, Safari in front)", o.has("Test Button") && count(o) == 0,
                    "openURL=\(opened) appState=\(appState) (2=background); screenshot \(o.png.count) bytes, \(o.texts.count) text items in \(String(format: "%.2f", o.seconds))s; Tap count=\(count(o))")
            } else { add("screen capture + on-screen text", false, "observe failed") }
            // 2 tap
            var r = await go("Tap the Test Button") { b, a, _ in (count(a) == count(b) + 1, "Tap count \(count(b)) -> \(count(a))") }
            if let o = obs() { save(o, "native_02_after_tap.jpg", docs: docs) }
            add("tap", r.ok, r.steps.last?.detail ?? r.message, r)
            // 3 swipe
            r = await go("scroll down") { _, a, _ in (!a.has("Scroll state: top"), a.has("Scroll state: top") ? "still at top" : "top marker gone") }
            let back = await go("scroll up")
            let top = obs()?.has("Tap count") ?? false
            add("swipe", r.ok && back.ok && top, (r.steps.last?.detail ?? r.message) + "; scrolled back, test page top visible=\(top)", r)
            // 4 typing
            r = await go("type \"Skydive demo\" into Type here") { _, a, i in i == 0 ? (true, "field tapped") : (a.has("Field echo: Skydive demo"), a.find("Field echo")?.text ?? "echo not found") }
            if let o = obs() { save(o, "native_03_after_type.jpg", docs: docs) }
            add("typing", r.ok, r.steps.last?.detail ?? r.message, r)
            // 5 interruption
            _ = await go("tap Reset Test")
            cancel.reset()
            let t0 = Date()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2.0) { cancel.set() }
            r = await AgentLoop.run(intent: "tap the Test Button 10 times", brain: stub, cancel: cancel)
            let dt = Date().timeIntervalSince(t0)
            Thread.sleep(forTimeInterval: 1.5); let c1 = obs().map(count) ?? -1
            Thread.sleep(forTimeInterval: 1.5); let c2 = obs().map(count) ?? -1
            add("interruption (stop/cancel)", r.stopped && c1 > 0 && c1 < 10 && c1 == c2 && c1 == r.steps.count,
                "10 taps requested, stop set at 2.0s; loop halted after \(r.steps.count) taps at \(String(format: "%.2f", dt))s; Tap count stayed \(c1) -> \(c2)", r)
            // 6 cross-app
            var parts: [String] = []; var all = true
            func step(_ name: String, _ ok: Bool) { parts.append("\(name)=\(ok ? "ok" : "FAIL")"); all = all && ok }
            _ = await go("go home"); Thread.sleep(forTimeInterval: 1.0)
            step("home (test page gone)", !(obs()?.has("Skydive iPad Test Screen") ?? true))
            let rs = await go("open settings"); Thread.sleep(forTimeInterval: 1.5)
            let so = obs(); step("settings in front", rs.ok && (so?.has("General") ?? false || so?.has("Settings") ?? false) && !(so?.has("Skydive iPad Test Screen") ?? true))
            _ = await go("go home"); Thread.sleep(forTimeInterval: 1.0)
            _ = await go("open safari"); Thread.sleep(forTimeInterval: 2.0)
            let fo = obs(); step("back to Safari, test page state kept (Tap count \(c2))", (fo.map(count) ?? -1) == c2)
            add("cross-app", all, parts.joined(separator: "; "), rs)
            _ = await go("tap Reset Test")
            return rows
        }.value
        let out: [String: Any] = ["when": ISO8601DateFormatter().string(from: Date()), "device": UIDevice.current.model + " " + UIDevice.current.systemVersion,
                                  "executor": "in-app (SkydivePad process on the iPad)", "url": url]
        if let d = try? JSONEncoder().encode(rows), let arr = try? JSONSerialization.jsonObject(with: d) {
            var o = out; o["results"] = arr
            try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted]).write(to: docs.appendingPathComponent("m0_native.json"))
        }
        for r in rows { model.log("\(r.result) \(r.test): \(r.evidence)") }
        model.log("AUTOTEST DONE")
    }

    static func getJSON(_ u: String) async -> [String: Any]? {
        guard let url = URL(string: u), let (d, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }
    static func postJSON(_ u: String, _ obj: [String: Any]) async {
        guard let url = URL(string: u) else { return }
        var r = URLRequest(url: url); r.httpMethod = "POST"; r.httpBody = try? JSONSerialization.data(withJSONObject: obj)
        _ = try? await URLSession.shared.data(for: r)
    }

    /// Server-driven benchmark: fetch a job, open its page in Safari, run the instruction with the named model, report back.
    @MainActor static func bench(_ server: String) async {
        let saved = (Settings.maxSteps, ModelBrain.variant)
        Settings.maxSteps = 14
        defer { Settings.maxSteps = saved.0; ModelBrain.variant = saved.1; Device.useElements = true }
        while true {
            guard let job = await getJSON(server + "/next") else { try? await Task.sleep(nanoseconds: 2_000_000_000); continue }
            if job["done"] as? Bool == true { break }
            guard let run = job["run"] as? String, let urlS = job["url"] as? String, let url = URL(string: urlS),
                  let model = job["model"] as? String, let instruction = job["instruction"] as? String else { continue }
            ModelBrain.variant = job["variant"] as? String ?? "default"
            Device.useElements = ModelBrain.variant != "ocr" && ModelBrain.variant != "grid"
            ModelBrain.usage = (0, 0, 0)
            // The page follows the server by itself. This app can only open Safari while it is in front, so do that until the page reports in.
            var loaded = false
            for i in 0..<40 {
                if let st = await getJSON(server + "/state?run=" + run), st["run"] != nil { loaded = true; break }
                if i % 8 == 2, UIApplication.shared.applicationState == .active { _ = await UIApplication.shared.open(url) }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            if UIApplication.shared.applicationState != .background || !loaded {
                await postJSON(server + "/result", ["run": run, "ok": false, "message": "harness: test page not in front", "seconds": 0, "steps": 0, "harness_error": true]); continue
            }
            try? await Task.sleep(nanoseconds: 700_000_000)
            let brain: Brain = model == "rules" ? StubBrain() : ModelBrain(baseURL: Settings.baseURL, model: model, apiKey: Settings.apiKey)
            let r = await Task.detached { await AgentLoop.run(intent: instruction, brain: brain, cancel: CancelFlag()) }.value
            await postJSON(server + "/result", ["run": run, "ok": r.ok, "message": r.message, "seconds": r.totalSeconds, "decide_seconds": r.decideSeconds,
                "steps": r.steps.count, "actions": r.steps.map { "\($0.action) -> \($0.ok ? "ok" : "FAILED") \($0.detail)" },
                "calls": ModelBrain.usage.calls, "prompt_tokens": ModelBrain.usage.promptTokens, "completion_tokens": ModelBrain.usage.completionTokens])
        }
    }

    /// Speech-recognition benchmark: recognise audio files with the same on-device recogniser the app uses live.
    @MainActor static func asrBench(_ server: String) async {
        let tmp = FileManager.default.temporaryDirectory
        while true {
            guard let job = await getJSON(server + "/asr/next") else { break }
            if job["done"] as? Bool == true { break }
            guard let file = job["file"] as? String, let urlS = job["url"] as? String, let url = URL(string: urlS), let locale = job["locale"] as? String,
                  let (d, _) = try? await URLSession.shared.data(from: url) else { continue }
            let f = tmp.appendingPathComponent(file); try? d.write(to: f)
            let t0 = Date()
            if job["engine"] as? String == "sense" {
                // Decode the clip to 16 kHz mono and run the bundled SenseVoice model on it.
                var text = "", err = ""
                let lang = locale.hasPrefix("zh") ? "zh" : "en"
                if !SDSpeech.load(fromDirectory: Bundle.main.resourcePath! + "/Models", language: lang) { err = "model missing" }
                else if let af = try? AVAudioFile(forReading: f), let src = AVAudioPCMBuffer(pcmFormat: af.processingFormat, frameCapacity: AVAudioFrameCount(af.length)), (try? af.read(into: src)) != nil,
                        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false), let conv = AVAudioConverter(from: af.processingFormat, to: fmt),
                        let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(Double(af.length) * 16000 / af.processingFormat.sampleRate) + 1024) {
                    var fed = false
                    conv.convert(to: out, error: nil) { _, st in if fed { st.pointee = .endOfStream; return nil }; fed = true; st.pointee = .haveData; return src }
                    if let ch = out.floatChannelData?[0] { text = await Task.detached { SDSpeech.transcribe(ch, count: Int32(out.frameLength)) }.value }
                } else { err = "could not read clip" }
                await postJSON(server + "/asr/result", ["file": file, "engine": "sensevoice-on-device", "expected": job["text"] ?? "", "voice": job["voice"] ?? "", "locale": locale, "text": text, "error": err, "seconds": Date().timeIntervalSince(t0)])
                continue
            }
            if job["engine"] as? String == "remote" {
                Settings.asrModel = job["model"] as? String ?? Settings.asrModel
                var text = "", err = ""
                do { text = try await Voice.transcribeRemote(wav: d, language: nil) } catch { err = error.localizedDescription }
                await postJSON(server + "/asr/result", ["file": file, "engine": "remote:" + Settings.asrModel, "expected": job["text"] ?? "", "voice": job["voice"] ?? "", "locale": locale, "text": text, "error": err, "seconds": Date().timeIntervalSince(t0)])
                continue
            }
            let (text, err, onDevice): (String, String, Bool) = await withCheckedContinuation { cont in
                guard let rec = SFSpeechRecognizer(locale: Locale(identifier: locale)), rec.isAvailable else { cont.resume(returning: ("", "recognizer unavailable", false)); return }
                let req = SFSpeechURLRecognitionRequest(url: f); req.shouldReportPartialResults = false
                let od = rec.supportsOnDeviceRecognition; if od { req.requiresOnDeviceRecognition = true }
                var finished = false
                rec.recognitionTask(with: req) { res, e in
                    if finished { return }
                    if let res, res.isFinal { finished = true; cont.resume(returning: (res.bestTranscription.formattedString, "", od)) }
                    else if let e { finished = true; cont.resume(returning: ("", e.localizedDescription, od)) }
                }
            }
            await postJSON(server + "/asr/result", ["file": file, "engine": "apple-on-device", "expected": job["text"] ?? "", "voice": job["voice"] ?? "", "locale": locale, "text": text, "error": err, "on_device": onDevice, "seconds": Date().timeIntervalSince(t0)])
        }
    }
}

final class PeakBox: @unchecked Sendable { var peak: Float = 0; var n = 0 }

extension AutoTest {
    /// The gallery fixture publishes its state in one element with identifier "state".
    nonisolated static func fixtureState() -> String? {
        var l: NSString?
        let arr = (try? JSONSerialization.jsonObject(with: Data((SDEngine.elementsJSON(&l) ?? "[]").utf8)) as? [[String: Any]]) ?? []
        return arr.first { ($0["id"] as? String) == "state" }.flatMap { $0["l"] as? String }
    }
}
