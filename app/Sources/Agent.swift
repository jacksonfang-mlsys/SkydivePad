import MediaPlayer
import AVFoundation
import UIKit

struct StepRecord: Codable { let action: String; let ok: Bool; let detail: String; let actSeconds: Double; let refreshSeconds: Double }
struct RunResult: Codable {
    var intent: String; var decidedBy: String
    var steps: [StepRecord] = []; var stopped = false; var ok = false
    var message = ""; var decideSeconds = 0.0; var totalSeconds = 0.0
}

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock(); private var v = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return v }
    func set() { lock.lock(); v = true; lock.unlock() }
    func reset() { lock.lock(); v = false; lock.unlock() }
}

struct Settings {
    static let d = UserDefaults.standard
    static var baseURL: String { get { d.string(forKey: "baseURL") ?? "https://api.openai.com/v1" } set { d.set(newValue, forKey: "baseURL") } }
    static var model: String { get { d.string(forKey: "model") ?? "gpt-6.1-sol" } set { d.set(newValue, forKey: "model") } }
    static var apiKey: String { get { Keychain.get("apiKey") ?? "" } set { Keychain.set("apiKey", newValue) } }
    static var useModel: Bool { get { d.bool(forKey: "useModel") } set { d.set(newValue, forKey: "useModel") } }
    static var wakeWord: Bool { get { d.bool(forKey: "wakeWord") } set { d.set(newValue, forKey: "wakeWord") } }
    /// Speech recognition: "local" = Apple on-device, "remote" = an OpenAI-compatible /audio/transcriptions endpoint.
    static var asrMode: String { get { d.string(forKey: "asrMode") ?? "local" } set { d.set(newValue, forKey: "asrMode") } }
    static var asrURL: String { get { d.string(forKey: "asrURL") ?? "https://api.openai.com/v1/audio/transcriptions" } set { d.set(newValue, forKey: "asrURL") } }
    static var asrModel: String { get { d.string(forKey: "asrModel") ?? "gpt-4o-mini-transcribe" } set { d.set(newValue, forKey: "asrModel") } }
    /// Empty = reuse the model API key.
    static var asrKey: String { get { Keychain.get("asrKey") ?? "" } set { Keychain.set("asrKey", newValue) } }
    static var voiceLocale: String { get { d.string(forKey: "voiceLocale") ?? "en-US" } set { d.set(newValue, forKey: "voiceLocale") } }
    nonisolated(unsafe) static var maxSteps = 24
    /// With the wake word on, only speech starting with "Skydive" is a command. Returns the command or nil.
    static func stripWake(_ text: String) -> String? {
        guard wakeWord else { return text }
        guard let r = text.range(of: #"^\s*(hey |ok |okay )?(sky ?dive|skydive|sky ?drive|天空)[\s,，。.!]*"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let rest = String(text[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? nil : rest
    }
    static var brain: Brain { useModel && !model.isEmpty ? ModelBrain(baseURL: baseURL, model: model, apiKey: apiKey) : StubBrain() }
}

enum Keychain {
    static func set(_ k: String, _ v: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: k]
        SecItemDelete(q as CFDictionary)
        guard !v.isEmpty else { return }
        var a = q; a[kSecValueData as String] = Data(v.utf8); a[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(a as CFDictionary, nil)
    }
    static func get(_ k: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: k, kSecReturnData as String: true]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

/// intent -> observe -> decide -> act -> observe ... until done, stopped or out of steps.
/// Pause and resume for whatever is playing, without trusting the app to name its play button.
enum Media {
    nonisolated(unsafe) static var lastRect: CGRect?          // where the last playing video was (touch coordinates)
    nonisolated(unsafe) static var lastSeen = Date.distantPast
    static let cell = 16
    nonisolated(unsafe) static var zh = false
    nonisolated(unsafe) static var said = ""                  // what to tell the user about the last pause/resume
    nonisolated(unsafe) static var doubleTapWorked = false    // this player toggles on a double tap: skip the slower attempts next time
    /// Which 16-point squares of the screen changed by themselves over half a second.
    static func scan() -> (on: [Bool], gw: Int, gh: Int)? {
        guard let a = Device.thumb() else { return nil }
        Thread.sleep(forTimeInterval: 0.45)
        let w = Device.thumbW
        guard let b = Device.thumb(), a.count == b.count, w > 0 else { return nil }
        let cs = cell, gw = w / cs, gh = (a.count / w) / cs
        var on = [Bool](repeating: false, count: gw * gh)
        for gy in 0..<gh { for gx in 0..<gw {
            var n = 0
            for y in stride(from: gy * cs, to: gy * cs + cs, by: 2) { for x in stride(from: gx * cs, to: gx * cs + cs, by: 2) where abs(Int(a[y * w + x]) - Int(b[y * w + x])) > 20 { n += 1 } }
            on[gy * gw + gx] = n >= 4
        } }
        return (on, gw, gh)
    }
    /// The largest area that is moving: a playing video. Small movers (an animated thumbnail, a spinner, a meter) do not count.
    static func video() -> CGRect? {
        guard let (on, gw, gh) = scan() else { return nil }
        var seen = [Bool](repeating: false, count: on.count), best: [Int] = []
        for s in 0..<on.count where on[s] && !seen[s] {
            var group: [Int] = [], queue = [s]; seen[s] = true
            while let c = queue.popLast() {
                group.append(c)
                let x = c % gw, y = c / gw
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1), (2, 0), (-2, 0), (0, 2), (0, -2)] {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, ny >= 0, nx < gw, ny < gh, on[ny * gw + nx], !seen[ny * gw + nx] else { continue }
                    seen[ny * gw + nx] = true; queue.append(ny * gw + nx)
                }
            }
            if group.count > best.count { best = group }
        }
        guard best.count >= 150 else { return nil }
        let xs = best.map { $0 % gw }, ys = best.map { $0 / gw }, c = Double(cell)
        return CGRect(x: Double(xs.min()!) * c, y: Double(ys.min()!) * c, width: Double(xs.max()! - xs.min()! + 1) * c, height: Double(ys.max()! - ys.min()! + 1) * c)
    }
    /// Is the picture inside this area moving?
    static func active(in r: CGRect) -> Bool {
        guard let (on, gw, gh) = scan() else { return false }
        let x0 = max(0, Int(r.minX) / cell), x1 = min(gw - 1, Int(r.maxX) / cell), y0 = max(0, Int(r.minY) / cell), y1 = min(gh - 1, Int(r.maxY) / cell)
        guard x1 >= x0, y1 >= y0 else { return false }
        var n = 0
        for y in y0...y1 { for x in x0...x1 where on[y * gw + x] { n += 1 } }
        return n >= max(30, (x1 - x0 + 1) * (y1 - y0 + 1) * 8 / 100)
    }
    /// The player, when the app says where it is (YouTube lists "Video Player" even while its controls are hidden).
    static func player(_ obs: Observation) -> CGRect? {
        obs.elements.first { $0.label.lowercased() == "video player" && $0.rect.width > obs.size.width * 0.45 }?.rect
    }
    /// Button names learned from the model, by command. Kept between launches.
    static var learned: [String: [String]] {
        get { UserDefaults.standard.dictionary(forKey: "learnedButtons") as? [String: [String]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "learnedButtons") }
    }
    static func forget() { learned = [:] }
    /// The names did not match: let the model read the control list and point at the button for this command.
    static func askForButton(_ cmd: String, _ obs: Observation) -> ScreenElement? {
        let p = player(obs)
        let near = obs.elements.filter { e in [9, 43].contains(e.type) && e.enabled && !e.label.isEmpty && (p == nil || p!.insetBy(dx: -20, dy: -20).contains(e.center)) }
        guard Settings.useModel, !near.isEmpty else { return nil }
        let list = near.enumerated().map { "[\($0.offset)] \"\($0.element.label)\" at \(Int($0.element.center.x)),\(Int($0.element.center.y))" }.joined(separator: "\n")
        final class Box: @unchecked Sendable { var reply = "" }
        let box = Box(), sem = DispatchSemaphore(value: 0)
        let user = "Controls on a media player:\n\(list)\n\nWhich one is the button to \(cmd.replacingOccurrences(of: "_", with: " "))? Reply with its number only, or none."
        let base = Settings.baseURL, model = Settings.model, key = Settings.apiKey
        Task.detached { box.reply = (try? await Router.ask(system: "You identify buttons of a video player from their names. Never guess: reply none if no name clearly fits.", user: user, baseURL: base, model: model, apiKey: key)) ?? ""; sem.signal() }
        _ = sem.wait(timeout: .now() + 9)
        guard let n = Int(box.reply.filter(\.isNumber)), near.indices.contains(n) else { return nil }
        return near[n]
    }
    static func remember(_ cmd: String, _ label: String) {
        var all = learned; var names = all[cmd] ?? []
        if !names.contains(label.lowercased()) { names.append(label.lowercased()); all[cmd] = Array(names.suffix(8)); learned = all }
    }
    static func button(_ cmd: String, _ obs: Observation) -> ScreenElement? {
        let names: [String]
        switch cmd {
        case "pause": names = ["pause", "pause video", "暂停", "暂停播放"]
        case "play": names = ["play", "play video", "播放", "继续播放", "resume"]
        case "next": names = ["next video", "next track", "下一个", "下一个视频", "下一首"]
        case "previous": names = ["previous video", "previous track", "上一个", "上一个视频", "上一首"]
        case "fullscreen": names = ["fullscreen", "full screen", "enter full screen", "enter fullscreen", "全屏"]
        case "exit_fullscreen": names = ["exit fullscreen", "exit full screen", "退出全屏", "fullscreen", "full screen"]
        default: names = ["skip", "skip ad", "skip ads", "跳过广告", "跳过"]
        }
        for n in names + (learned[cmd] ?? []) {
            if let e = obs.elements.first(where: { e in
                let l = e.label.lowercased().trimmingCharacters(in: .whitespaces)
                return [9, 43].contains(e.type) && e.enabled && (l == n || (cmd == "skip_ad" && l.hasPrefix("skip ad")))
            }) { return e }
        }
        return nil
    }
    /// The line of text right under the player: the title of what is playing.
    static func title(_ obs: Observation) -> String {
        guard let p = player(obs) else { return "" }
        return obs.elements.filter { $0.rect.midY > p.maxY && $0.rect.midY < p.maxY + 130 && $0.rect.midX > p.minX && $0.rect.midX < p.maxX }.map(\.label).max { $0.count < $1.count } ?? ""
    }
    static func showsAd(_ obs: Observation) -> Bool {
        button("skip_ad", obs) != nil || obs.elements.contains { ["visit advertiser", "skip"].contains($0.label.lowercased()) }
    }
    /// Full screen is a state of the picture, not a button press: the player takes (nearly) the whole height.
    static func isFull(_ obs: Observation) -> Bool { (player(obs)?.height ?? 0) > obs.size.height * 0.8 }
    static func setFullScreen(_ want: Bool, obs: Observation) throws -> String {
        let cmd = want ? "fullscreen" : "exit_fullscreen"
        var o = try Device.observe(ocr: false, controls: true)
        guard player(o) != nil else { said = zh ? "屏幕上没有正在看的视频" : "There is no video open to resize"; return "no player control on this screen" }
        if isFull(o) == want { said = want ? (zh ? "已经是全屏了" : "Already full screen") : (zh ? "现在不是全屏" : "It is not full screen"); return "already \(want ? "full screen" : "windowed")" }
        for attempt in 0..<3 {
            try AgentLoop.checkStop()
            guard let p = player(o) else { break }
            if attempt > 0 {
                if button(cmd, o) == nil {   // controls hidden: show them
                    try Device.tap(o.dev(CGPoint(x: p.minX + p.width * 0.25, y: p.minY + p.height * 0.3))); Thread.sleep(forTimeInterval: 0.35)
                    o = try Device.observe(ocr: false, controls: true)
                }
                guard let e = button(cmd, o) else { continue }
                try Device.tap(o.dev(e.center))
            } else {   // first, because it works whether or not the controls are showing: swipe up (or down) on the picture
                let x = p.midX, a = p.minY + p.height * (want ? 0.7 : 0.3), b = p.minY + p.height * (want ? 0.2 : 0.8)
                try Device.swipe(o.dev(CGPoint(x: x, y: a)), o.dev(CGPoint(x: x, y: b)))
            }
            Thread.sleep(forTimeInterval: 1.0)
            o = try Device.observe(ocr: false, controls: true)
            if player(o) != nil, isFull(o) == want { lastSeen = Date(); return want ? "now full screen" : "left full screen" }
        }
        said = want ? (zh ? "没能切到全屏" : "I couldn't switch to full screen") : (zh ? "没能退出全屏" : "I couldn't leave full screen")
        return "no player control worked: the picture did not change size"
    }
    /// The command a player's own button stands for, so a model that reaches for the button gets the reliable path instead.
    static func command(for e: ScreenElement) -> String? {
        switch e.label.lowercased() {
        case "play", "play video": return "play"
        case "pause", "pause video": return "pause"
        case "next video": return "next"
        case "previous video": return "previous"
        case "fullscreen", "full screen", "enter full screen": return "fullscreen"
        case "exit full screen", "exit fullscreen": return "exit_fullscreen"
        default: return nil
        }
    }
    static func describe(_ cmd: String) -> String {
        switch cmd {
        case "pause": return zh ? "已暂停" : "Paused"
        case "play": return zh ? "已继续播放" : "Playing"
        case "next": return zh ? "已切到下一个" : "Next video"
        case "previous": return zh ? "已回到上一个" : "Previous video"
        case "fullscreen": return zh ? "已全屏" : "Full screen"
        case "exit_fullscreen": return zh ? "已退出全屏" : "Left full screen"
        case "volume_up": return zh ? "声音调大了" : "Louder"
        case "volume_down": return zh ? "声音调小了" : "Quieter"
        case "volume_max": return zh ? "声音开到最大" : "Volume at maximum"
        case "mute": return zh ? "已静音" : "Muted"
        default: return zh ? "已跳过广告" : "Ad skipped"
        }
    }
    /// One media command from start to finish, with no model call in between: player controls fade out after about three
    /// seconds, far sooner than a screenshot can go to a model and come back.
    static func run(_ cmd: String, obs: Observation) throws -> String {
        said = describe(cmd)
        // Sound is the iPad's, not the player's: the volume keys work in every app. Press until the level is where it should be.
        let step: [String: Float] = ["volume_up": 0.19, "volume_down": -0.19, "volume_max": 1, "mute": -1]
        if let change = step[cmd] {
            func level() -> Float { AVAudioSession.sharedInstance().outputVolume }
            let before = level(), target = min(1, max(0, before + change))
            SystemVolume.set(target)
            for _ in 0..<10 where abs(level() - target) > 0.04 { Thread.sleep(forTimeInterval: 0.1) }
            if abs(level() - target) > 0.04 { said = zh ? "没能调音量" : "I couldn't change the volume"; throw DeviceError.failed("the volume did not move: \(Int(before * 100))% -> \(Int(level() * 100))%") }
            return "volume \(Int(before * 100))% -> \(Int(level() * 100))%"
        }
        var obs = obs
        if ["fullscreen", "exit_fullscreen", "previous"].contains(cmd), player(obs) == nil, showsAd(obs) {
            said = zh ? "正在播广告，可以说“跳过广告”" : "An ad is playing. You can say \"skip ad\""
            return "no player control: an ad is playing"
        }
        if cmd == "fullscreen" || cmd == "exit_fullscreen" { return try setFullScreen(cmd == "fullscreen", obs: obs) }
        // The skip button only appears a few seconds into an ad: wait for it.
        if cmd == "skip_ad" {
            for _ in 0..<10 {
                try AgentLoop.checkStop()
                if let e = button(cmd, obs) { try Device.tap(obs.dev(e.center)); return "tapped \"\(e.label)\"" }
                Thread.sleep(forTimeInterval: 0.5); obs = try Device.observe(ocr: false, controls: true)
            }
            said = zh ? "现在没有可以跳过的广告" : "There is no ad to skip right now"
            return "no player control: no skip button appeared"
        }
        // During an ad there is no player in the list and tapping the picture opens the advertiser's page: skip first, never poke.
        if cmd != "pause" && cmd != "play", let e = button("skip_ad", obs) {
            try Device.tap(obs.dev(e.center)); Thread.sleep(forTimeInterval: 1.5)
            obs = try Device.observe(ocr: false, controls: true)
        }
        if let p = player(obs) {
            // A spot in the upper left of the picture, clear of every button: tapping it only shows or hides the controls.
            let reveal = CGPoint(x: p.minX + p.width * 0.25, y: p.minY + p.height * 0.3)
            var o = try Device.observe(ocr: false, controls: true)
            var asked = false
            for _ in 0..<3 {
                try AgentLoop.checkStop()
                if (cmd == "pause" && button("play", o) != nil && button("pause", o) == nil) || (cmd == "play" && button("pause", o) != nil) {
                    said = cmd == "pause" ? (zh ? "本来就是暂停的" : "It is already paused") : (zh ? "已经在播放了" : "Already playing")
                    return "already \(cmd == "pause" ? "paused" : "playing")"
                }
                if let e = button(cmd, o) {
                    let before = title(o)
                    try Device.tap(o.dev(e.center)); lastRect = p; lastSeen = Date()
                    Thread.sleep(forTimeInterval: cmd == "next" || cmd == "previous" ? 1.2 : 0.3)
                    let after = try Device.observe(ocr: false, controls: true)
                    switch cmd {
                    case "pause": if button("play", after) != nil || !active(in: p) { return "tapped \"\(e.label)\"; now paused" }
                    case "play": if button("pause", after) != nil || active(in: p) { return "tapped \"\(e.label)\"; now playing" }
                    case "next", "previous":
                        let now = title(after)
                        if !now.isEmpty, now == before { said = zh ? "按了按钮，但内容好像没换" : "I pressed it, but the video does not seem to have changed" }
                        return now.isEmpty || now == before ? "tapped \"\(e.label)\"; change not confirmed" : "tapped \"\(e.label)\"; now showing \"\(now)\""
                    default: return "tapped \"\(e.label)\""
                    }
                    // The tap did not take (the controls had just faded): look again.
                    o = after; continue
                }
                // Controls are showing but none has a name we know: ask once.
                if !asked, o.elements.contains(where: { [9, 43].contains($0.type) && !$0.label.isEmpty && $0.label.lowercased() != "video player" && p.contains($0.center) }) {
                    asked = true
                    if let e = askForButton(cmd, o) {
                        let label = e.label, was = title(o)
                        try Device.tap(o.dev(reveal)); Thread.sleep(forTimeInterval: 0.35)   // the question took a while: the controls have faded
                        try Device.tap(o.dev(reveal)); Thread.sleep(forTimeInterval: 0.35)
                        try Device.tap(o.dev(e.center)); Thread.sleep(forTimeInterval: 1.2)
                        let after = try Device.observe(ocr: false, controls: true)
                        let worked = cmd == "pause" ? !active(in: p) : cmd == "play" ? active(in: p) : (cmd == "next" || cmd == "previous") ? title(after) != was : false
                        if worked { remember(cmd, label); return "tapped \"\(label)\" (learned as \(cmd)); confirmed" }
                        said = zh ? "点了一个按钮，但无法确认是否生效" : "I pressed a button but can't confirm it worked"
                        return "tapped \"\(label)\"; effect not confirmed"
                    }
                }
                try Device.tap(o.dev(reveal)); Thread.sleep(forTimeInterval: 0.35)
                o = try Device.observe(ocr: false, controls: true)
            }
            if cmd != "pause" && cmd != "play" { said = zh ? "这个播放器上没有找到对应的按钮" : "This player offers no button for that right now"; return "the player showed no button for \(cmd)" }
        }
        if cmd == "pause" || cmd == "play" { return try toggle(pause: cmd == "pause", obs: obs) }
        if let e = button(cmd, obs) { try Device.tap(obs.dev(e.center)); return "tapped \"\(e.label)\"" }
        said = zh ? "没有找到可以操作的播放器" : "I can't find a player control for that"
        return "no player control for \(cmd) on this screen"
    }
    static func toggle(pause: Bool, obs: Observation) throws -> String {
        if let e = button(pause ? "pause" : "play", obs) { try Device.tap(obs.dev(e.center)); return "tapped \(e.kind) \"\(e.label)\"" }
        let r: CGRect
        if pause {
            guard let v = video() else { said = zh ? "没有发现正在播放的视频" : "Nothing seems to be playing"; return "nothing on screen looks like a playing video" }
            if let old = lastRect, abs(old.midX - v.midX) > 80 || abs(old.midY - v.midY) > 80 { doubleTapWorked = false }
            r = v; lastRect = v; lastSeen = Date()
        } else {
            guard let v = lastRect, Date().timeIntervalSince(lastSeen) < 1800 else {
                if video() != nil { said = zh ? "已经在播放了" : "Already playing"; return "it is already playing" }
                throw DeviceError.failed("there is no paused video I know of on this screen")
            }
            if active(in: v) { said = zh ? "已经在播放了" : "Already playing"; return "it is already playing" }
            r = v
        }
        let p = CGPoint(x: r.midX, y: r.midY)
        /// A video takes a moment to start, and a player's controls fade out by themselves: look twice.
        func reached() -> Bool { for _ in 0..<3 { Thread.sleep(forTimeInterval: 0.5); if active(in: r) == !pause { return true } }; return false }
        if doubleTapWorked {
            try Device.doubleTap(p)
            if reached() { lastSeen = Date(); return pause ? "paused with a double tap on the video" : "resumed with a double tap on the video" }
            doubleTapWorked = false
            throw DeviceError.failed("a double tap on the video did not \(pause ? "pause" : "resume") it this time")
        }
        // One tap on the picture shows the controls in most players (and pauses in a few).
        try Device.tap(p); Thread.sleep(forTimeInterval: 0.6)
        try AgentLoop.checkStop()
        if let o = try? Device.observe(ocr: false, controls: true), let e = button(pause ? "pause" : "play", o) {
            try Device.tap(o.dev(e.center))
            if reached() { lastSeen = Date(); return "tapped \(e.kind) \"\(e.label)\" in the player" }
        } else if active(in: r) == !pause, active(in: r) == !pause { lastSeen = Date(); return pause ? "paused with a tap on the video" : "resumed with a tap on the video" }
        try AgentLoop.checkStop()
        // Players that list no play button at all (Bilibili) toggle on a double tap.
        try Device.doubleTap(p)
        if reached() { lastSeen = Date(); doubleTapWorked = true; return pause ? "paused with a double tap on the video" : "resumed with a double tap on the video" }
        throw DeviceError.failed("tried the player's button, a tap and a double tap on the video; it is still \(pause ? "playing" : "paused")")
    }
}

enum AgentLoop {
    /// The current run's stop flag, so long actions (wheels, scrolling, searching) can give up at once.
    nonisolated(unsafe) static var cancelNow: CancelFlag?
    static func checkStop() throws { if cancelNow?.isSet == true { throw DeviceError.failed("stopped") } }
    static func execute(_ a: Action, obs: Observation) throws -> String {
        let w = obs.size.width, h = obs.size.height
        switch a {
        case .tap(let x, let y):
            let p = CGPoint(x: x / 1000 * w, y: y / 1000 * h); try Device.tap(obs.dev(p)); return "tapped (\(Int(p.x)),\(Int(p.y)))"
        case .tapEl(let n0, let nm):
            var n = n0
            func norm(_ s: String) -> String { s.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " \"'“”.:")) }
            let want = norm(nm)
            // The number and the name must agree. Models misread long lists; the name is the more reliable half.
            // An icon has no usable name to cross-check: the number read off its tag is all there is.
            if !want.isEmpty, !(obs.elements.indices.contains(n) && (norm(obs.elements[n].label) == want || obs.elements[n].unnamed)) {
                let same = obs.elements.indices.filter { norm(obs.elements[$0].label) == want }
                if same.count == 1 { n = same[0] }
                else if obs.elements.indices.contains(n), !norm(obs.elements[n].label).isEmpty, !norm(obs.elements[n].label).contains(want), !want.contains(norm(obs.elements[n].label)) {
                    throw DeviceError.failed("control \(n) is \"\(obs.elements[n].label)\", not \"\(nm)\"" + (same.isEmpty ? "; no control has that name" : "; controls named that: \(same.map(String.init).joined(separator: ", "))"))
                }
            }
            guard obs.elements.indices.contains(n) else { throw DeviceError.failed("there is no control number \(n) on this screen") }
            let e = obs.elements[n]
            let note = try Device.touch(e, obs: obs) { try Device.tap($0) }
            return "tapped \(e.kind) \"\(e.label)\" at (\(Int(e.center.x)),\(Int(e.center.y)))" + note
        case .keys(let seq):
            let names: [Character: [String]] = ["+": ["add", "plus", "+"], "-": ["subtract", "minus", "-", "−"], "*": ["multiply", "times", "×"], "x": ["multiply", "times", "×"], "×": ["multiply", "times"],
                                                "/": ["divide", "÷"], "÷": ["divide"], "=": ["equals", "equal", "="], ".": ["decimal", "point", "."], "%": ["percent", "%"],
                                                "c": ["all clear", "clear", "ac", "c"]]
            let keyEls = obs.elements.filter { $0.type == 20 || $0.type == 9 }
            var pts: [CGPoint] = []
            for ch in seq.lowercased() {
                let want = ch.isNumber ? [String(ch)] : (names[ch] ?? [String(ch)])
                var hit: ScreenElement?
                for w in want { if let e = keyEls.first(where: { $0.label.lowercased() == w }) { hit = e; break } }
                guard let e = hit else { throw DeviceError.failed("there is no key for \"\(ch)\" on this screen; nothing was pressed") }
                pts.append(e.center)
            }
            for p in pts { try checkStop(); try Device.tap(obs.dev(p)); Thread.sleep(forTimeInterval: 0.12) }
            return "pressed \(pts.count) keys: \(seq)"
        case .setEl(let n, let want):
            guard obs.elements.indices.contains(n) else { throw DeviceError.failed("there is no control number \(n) on this screen") }
            let e = obs.elements[n]
            switch e.type {
            case 39: return try Wheel.set(e, to: want, obs: obs)
            case 40, 41, 12: return try Setter.toggle(e, to: want, obs: obs)
            case 33: return try Setter.slider(e, to: want, obs: obs)
            default: throw DeviceError.failed("control \(n) is a \(e.kind); set_el works on picker wheels, switches, checkboxes and sliders")
            }
        case .enter: try Device.type("\n"); return "pressed enter"
        case .space: try Device.type(" "); return "pressed space"
        case .media(let cmd): return try Media.run(cmd, obs: obs)
        case .doubleTap(let x, let y):
            let p = CGPoint(x: x / 1000 * w, y: y / 1000 * h); try Device.doubleTap(obs.dev(p)); return "double tapped (\(Int(p.x)),\(Int(p.y)))"
        case .hideKeyboard:
            let keys = obs.elements.filter { $0.type == 20 }
            guard keys.count >= 20 else { return "no keyboard is showing" }
            // The dismiss key is the last key of the bottom row.
            // The dismiss key is the bottom-right one; it is not always reported, so aim at the corner of the key grid.
            let corner = CGPoint(x: keys.map(\.rect.midX).max() ?? 0, y: keys.map(\.rect.midY).max() ?? 0)
            try Device.tap(obs.dev(corner)); Thread.sleep(forTimeInterval: 0.8)
            if Device.elements(screen: obs.size).filter({ $0.type == 20 }).count >= 20 { throw DeviceError.failed("the keyboard is still showing") }
            return "keyboard hidden"
        case .holdEl(let n, _):
            guard obs.elements.indices.contains(n) else { throw DeviceError.failed("there is no control number \(n) on this screen") }
            let note = try Device.touch(obs.elements[n], obs: obs) { try Device.hold($0); Thread.sleep(forTimeInterval: 0.3) }
            return "held \(obs.elements[n].kind) \"\(obs.elements[n].label)\"" + note
        case .scrollTo(let name):
            let want = name.lowercased()
            // The request may name the item in another language ("第 35 行" for "Row 35"): a number in the name must match as a whole number.
            let nums = want.split(whereSeparator: { !$0.isNumber }).map(String.init)
            func matches(_ label: String) -> Bool {
                let l = label.lowercased()
                if l.contains(want) { return true }
                guard !nums.isEmpty, l.count < 40 else { return false }
                let ln = l.split(whereSeparator: { !$0.isNumber }).map(String.init)
                return nums.allSatisfy { ln.contains($0) }
            }
            func visible() -> Bool {
                Device.elements(screen: obs.size).contains { matches($0.label) && $0.rect.midY > 125 && $0.rect.midY < obs.size.height - 60 }
            }
            if visible() { return "\"\(name)\" is already visible" }
            var last = ""
            for dir in [false, true] {           // down the page first, then back up
                for _ in 0..<12 {
                    try checkStop()
                    let (a, b) = scrollPath(up: dir, elements: Device.elements(screen: obs.size), size: obs.size)
                    try Device.swipe(obs.dev(a), obs.dev(b)); Thread.sleep(forTimeInterval: 0.9)
                    // The list may still be coasting: it counts only if the item is still there a moment later.
                    if visible() { Thread.sleep(forTimeInterval: 0.7); if visible() { return "scrolled until \"\(name)\" was visible" } }
                    let sig = Device.elements(screen: obs.size).map { "\($0.label)\(Int($0.rect.midY))" }.joined()
                    if sig == last { break }; last = sig
                }
            }
            throw DeviceError.failed("scrolled to both ends without finding \"\(name)\"")
        case .tapText(let t):
            let all = obs.matches(t)
            guard let hit = all.first else { throw DeviceError.failed("no on-screen text matching \"\(t)\"") }
            if all.count > 1 {
                let where_ = all.prefix(5).map { "(\(Int($0.rect.midX / w * 1000)),\(Int($0.rect.midY / h * 1000)))" }.joined(separator: " ")
                throw DeviceError.failed("\"\(t)\" appears \(all.count) times, at \(where_). Look at the screenshot and use click X Y on the one you mean")
            }
            try Device.tap(obs.dev(hit.center)); return "tapped \"\(hit.text)\" at (\(Int(hit.center.x)),\(Int(hit.center.y)))"
        case .type(let s): try Device.type(s); return "typed \(s.count) characters"
        case .clear: try Device.type(String(repeating: "\u{8}", count: 60)); return "cleared the field"
        case .scroll(let up):
            let (a, b) = scrollPath(up: up, elements: obs.elements, size: obs.size)
            try Device.swipe(obs.dev(a), obs.dev(b)); return "swiped (\(Int(a.x)),\(Int(a.y))) -> (\(Int(b.x)),\(Int(b.y)))"
        case .swipe(let x1, let y1, let x2, let y2):
            try Device.swipe(obs.dev(CGPoint(x: x1 / 1000 * w, y: y1 / 1000 * h)), obs.dev(CGPoint(x: x2 / 1000 * w, y: y2 / 1000 * h))); return "swiped"
        case .openApp(let name):
            let key = name.lowercased().trimmingCharacters(in: .whitespaces)
            if let id = knownApps[key] ?? (name.contains(".") && !name.contains(" ") ? name : nil) {
                if (try? Device.launch(id)) != nil { return "launched \(id)" }
            }
            return try openBySearch(name, obs: obs)
        case .home: try Device.home(); return "pressed home"
        case .wait(let ms): Thread.sleep(forTimeInterval: Double(min(ms, 5000)) / 1000); return "waited"
        case .done(let m): return m
        }
    }

    /// A scrolling swipe must not start on or cross a control that reacts to dragging (a picker wheel, a slider):
    /// that would change its value instead of scrolling. Pick a path that misses them.
    static func scrollPath(up: Bool, elements: [ScreenElement], size: CGSize) -> (CGPoint, CGPoint) {
        let w = size.width, h = size.height
        let draggable = elements.filter { [33, 38, 39, 51].contains($0.type) }.map { $0.rect.insetBy(dx: -12, dy: -12) }
        let top = (Device.keyboardTop ?? h)
        for x in [0.5, 0.25, 0.75, 0.08, 0.92] as [CGFloat] {
            for (y0, y1) in [(0.65, 0.35), (0.5, 0.2), (0.85, 0.55), (0.4, 0.14)] as [(CGFloat, CGFloat)] {
                let hi = min(y0 * h, top - 20), lo = y1 * h
                guard hi - lo > h * 0.18 else { continue }
                let lane = CGRect(x: x * w - 4, y: lo, width: 8, height: hi - lo)
                if draggable.contains(where: { $0.intersects(lane) }) { continue }
                let a = CGPoint(x: x * w, y: up ? lo : hi), b = CGPoint(x: x * w, y: up ? hi : lo)
                return (a, b)
            }
        }
        let x = w * 0.015   // nothing free: use the very edge, outside any control
        return (CGPoint(x: x, y: h * (up ? 0.35 : 0.65)), CGPoint(x: x, y: h * (up ? 0.65 : 0.35)))
    }

    /// Any installed app, by the name under its icon: tap the icon if it is on the home screen, otherwise find it with the system search.
    static func openBySearch(_ name: String, obs: Observation) throws -> String {
        let want = name.lowercased().trimmingCharacters(in: .whitespaces)
        func icon(_ types: Set<Int>) -> ScreenElement? {
            let els = Device.elements(screen: obs.size).filter { types.contains($0.type) }
            return els.first { $0.label.lowercased() == want } ?? els.first { $0.label.lowercased().hasPrefix(want) }
        }
        try Device.home(); Thread.sleep(forTimeInterval: 1.0)
        if let e = icon([44]) { try Device.tap(obs.dev(e.center)); return "opened \(e.label) from the home screen" }
        let w = obs.size.width, h = obs.size.height
        try Device.swipe(obs.dev(CGPoint(x: w / 2, y: h * 0.35)), obs.dev(CGPoint(x: w / 2, y: h * 0.6)), duration: 0.25)
        Thread.sleep(forTimeInterval: 1.2)
        try Device.type(name); Thread.sleep(forTimeInterval: 1.5)
        if let e = icon([44]) { try Device.tap(obs.dev(e.center)); return "opened \(e.label) from search" }
        try? Device.home()
        throw DeviceError.failed("no app named \"\(name)\" was found on this iPad")
    }

    /// `verify` is an optional per-step check used by the test suite.
    static func run(intent: String, brain: Brain, cancel: CancelFlag,
                    onStep: (@Sendable (String) -> Void)? = nil,
                    verify: ((Observation, Observation, Int) -> (Bool, String))? = nil) async -> RunResult {
        let t0 = Date()
        var r = RunResult(intent: intent, decidedBy: brain.name)
        var history: [String] = []
        var failures = 0
        var unchangedRun = 0
        // "Play X" is finished as soon as X has been opened in a player; without this the model keeps tapping videos.
        let wantsPlay = intent.lowercased().range(of: #"\b(play|watch)\b|播放|放一|放个|放点|看一?个"#, options: .regularExpression) != nil
        var videosOpened = 0
        var reflections = 0, guardStart = 0
        defer { brain.stopThinking() }
        /// Act on a slow look. true: the run goes on with its plan; false: it is over (r says how).
        func apply(_ v: Planner.Verdict, claimed: String?) -> Bool {
            reflections += 1
            if v.completed || !v.shouldContinue {
                r.ok = v.completed
                r.message = v.completed ? (claimed ?? (v.message.isEmpty ? "done" : v.message)) : (v.message.isEmpty ? "I could not finish that" : v.message)
                return false
            }
            guardStart = r.steps.count; unchangedRun = 0; failures = 0
            history.append("checked: not finished. New plan: \(v.plan.replacingOccurrences(of: "\n", with: " "))")
            onStep?("… plan: \(v.plan)")
            return true
        }
        /// Ask for the slow look and wait for it, where nothing sensible can be done without it. nil: no second look to be had.
        func reflect(_ trigger: String, _ obs: Observation, claimed: String? = nil) async -> Bool? {
            guard reflections < 3 else { return nil }
            onStep?("… checking the screen and planning")
            brain.stopThinking()   // a newer look replaces one still on its way
            guard let v = await brain.reflect(intent: intent, obs: obs, history: history, trigger: trigger) else { return nil }
            return apply(v, claimed: claimed)
        }
        do {
            var obs = try Device.observe()
            outer: while r.steps.count < Settings.maxSteps {
                if cancel.isSet { r.stopped = true; break }
                // A look made in the background has arrived: take its plan (or its word that the job is done or cannot be).
                if let v = brain.takeVerdict(), !apply(v, claimed: nil) { break }
                // A long stretch without finishing gets another look, while the actions go on.
                if reflections < 3, r.steps.count - guardStart >= 6, !brain.thinking {
                    guardStart = r.steps.count
                    brain.startReflect(intent: intent, obs: obs, history: history, trigger: "six actions without finishing")
                }
                let td = Date()
                let actions = try await brain.decide(intent: intent, obs: obs, history: history)
                if cancel.isSet { r.stopped = true; break }
                r.decideSeconds += Date().timeIntervalSince(td)
                if actions.isEmpty { r.message = history.isEmpty ? "I did not understand that command." : "done"; r.ok = !history.isEmpty; break }
                let stepsAtReply = r.steps.count; var verifiedLast = false
                let planned = brain.batch(actions, keyIndexes: Set(obs.elements.indices.filter { obs.elements[$0].type == 20 }), fieldIndexes: Set(obs.elements.indices.filter { [45, 49, 50, 52].contains(obs.elements[$0].type) }))
                for var a in planned {
                    if cancel.isSet { r.stopped = true; break outer }
                    // Player buttons fade and toggle: never let the model press them itself.
                    if case .tapEl(let n, _) = a, obs.elements.indices.contains(n), Media.player(obs) != nil, let c = Media.command(for: obs.elements[n]) { a = .media(c) }
                    let pendingDone = planned.last.flatMap { $0.isDone ? $0 : nil }
                    if case .done(let m) = a {
                        // A done that follows an action in the same reply counts only when that action was verified.
                        if r.steps.count == stepsAtReply || verifiedLast {
                            if m != "@media", brain.shouldVerify(steps: r.steps.count), let goOn = await reflect("the assistant says it is finished: \"\(m)\"", obs, claimed: m) {
                                if goOn { break }
                                break outer
                            }
                            r.message = m == "@media" ? Media.said : m; r.ok = true; break outer
                        }
                        break
                    }
                    // Loop guards, counted since the last plan: flailing gets a new plan, and only then gives up.
                    let recent = r.steps.dropFirst(guardStart)
                    var stuck: String? = nil
                    // The same action four times, or four actions in a row that changed nothing.
                    if recent.filter({ $0.action == a.description }).count >= 3, !a.changesScreen { stuck = "kept repeating \(a.description) without getting anywhere" }
                    else if unchangedRun >= 4 { stuck = "nothing I tried changed the screen" }
                    else {
                        // A,B,A,B and about to do A again.
                        let d = recent.suffix(4).map(\.action)
                        if d.count == 4, d[0] != d[1], d[0] == d[2], d[1] == d[3], d[0] == a.description { stuck = "going in circles" }
                        // The same action over and over. Scrolling legitimately repeats, so it gets a longer leash.
                        let limit = a.changesScreen ? 6 : 3
                        if recent.suffix(limit).count == limit, recent.suffix(limit).allSatisfy({ $0.action == a.description }) { stuck = "the same action was about to repeat again without finishing" }
                    }
                    if let why = stuck {
                        if let goOn = await reflect("the assistant is stuck: \(why). It was about to run \(a.description)", obs) {
                            if goOn { break }
                            break outer
                        }
                        r.message = "stopped: \(why)"; break outer
                    }
                    // What this tap is aimed at: a content item (a video card or title), as opposed to a button.
                    var opening: ScreenElement?
                    if case .tapEl(let n, _) = a, obs.elements.indices.contains(n) {
                        let e = obs.elements[n], l = e.label.lowercased()
                        if e.type == 75 || l.count >= 24 || l.contains(" views") || l.contains("watch live") { opening = e }
                    }
                    if opening != nil, videosOpened >= 1, !brain.multiStep { r.message = "stopped: a video is already open, not opening another"; break outer }
                    let ta = Date()
                    var ok = true; var detail: String
                    var searched = false
                    if case .scrollTo = a { searched = r.steps.contains { $0.action == a.description && !$0.ok } }
                    if searched { ok = false; detail = "already scrolled this screen to both ends without finding it: it is not here, go another way" }
                    else { do { detail = try execute(a, obs: obs) } catch { ok = false; detail = error.localizedDescription } }
                    let act = Date().timeIntervalSince(ta)
                    Device.timing.append(String(format: "act %@ %.2fs + settle %.2f", String(a.description.prefix(24)), act, a.changesScreen ? 1.1 : 0.45))
                    // Actions that verify themselves, followed by a done in the same reply: finish now, no need to look again.
                    var selfVerified = false
                    switch a { case .setEl, .home, .openApp, .media: selfVerified = ok && !brain.multiStep; default: break }
                    if selfVerified, case .done(let m)? = pendingDone {
                        r.steps.append(StepRecord(action: a.description, ok: true, detail: detail, actSeconds: act, refreshSeconds: 0))
                        onStep?("✓ \(a.description) — \(detail)")
                        r.message = m == "@media" ? Media.said : m; r.ok = true; break outer
                    }
                    var selfChecked = false   // these already waited and checked their own effect
                    switch a { case .tapEl, .setEl, .holdEl, .hideKeyboard: selfChecked = true; default: break }
                    Thread.sleep(forTimeInterval: a.changesScreen ? 0.9 : selfChecked ? 0.1 : 0.45)   // let scrolling and transitions settle before looking
                    // A player command that found nothing to press ends here: the model must not go looking for substitutes.
                    if case .media = a, detail.hasPrefix("no player control") || detail.hasPrefix("the player showed no button") || detail.hasPrefix("nothing on screen looks") {
                        r.steps.append(StepRecord(action: a.description, ok: false, detail: detail, actSeconds: act, refreshSeconds: 0))
                        onStep?("✗ \(a.description) — \(detail)"); r.message = Media.said; break outer
                    }
                    switch a { case .tapEl, .tapText, .tap: Device.waitUntilStill(obs.size); default: break }
                    let after = try Device.observe()
                    // Tell the brain whether anything visibly happened, so a tap that missed is not taken for done.
                    let changed = obs.signature != after.signature
                    unchangedRun = changed ? 0 : unchangedRun + 1
                    if cancel.isSet { r.stopped = true; break outer }
                    if ok, let verify { let (v, d) = verify(obs, after, r.steps.count); ok = v; detail += " | verify: " + d }
                    r.steps.append(StepRecord(action: a.description, ok: ok, detail: detail, actSeconds: act, refreshSeconds: after.seconds))
                    onStep?("\(ok ? "✓" : "✗") \(a.description) — \(detail)")
                    switch a {
                    case .setEl, .home, .openApp, .hideKeyboard, .doubleTap, .media: verifiedLast = ok   // a second double tap would undo the first, so it is never repeated to "make sure"
                    case .tapEl, .holdEl: verifiedLast = ok && changed && !detail.contains("nothing on screen changed")
                    default: verifiedLast = false
                    }
                    history.append("\(a.description) -> \(ok ? "ok, " + detail : "FAILED: " + detail)\(ok ? (changed ? "; screen changed" : "; screen unchanged") : "")")
                    obs = after
                    // A newly opened video takes a moment to appear, and often starts with an ad: give it a few seconds.
                    var opened = false
                    if ok, changed, opening != nil {
                        var look = after
                        for i in 0..<(wantsPlay ? 4 : 1) {
                            if i > 0 { Thread.sleep(forTimeInterval: 0.5); look = try Device.observe(ocr: false, controls: true) }
                            if Media.player(look) != nil || Media.showsAd(look) || (wantsPlay && (Media.video()?.width ?? 0) > 300) { opened = true; Media.lastSeen = Date(); break }
                        }
                    }
                    if opened, let item = opening {
                        videosOpened += 1
                        if wantsPlay && !brain.multiStep {
                            let name = String(item.label.prefix(50))
                            r.message = name.unicodeScalars.contains { $0.value > 0x2E80 } ? "正在播放 \(name)" : "Playing \(name)"; r.ok = true; break outer
                        }
                    }
                    if !ok {
                        failures += 1
                        if brain.recovers, failures >= 3, let goOn = await reflect("three actions have failed, the last with: \(detail)", obs) {
                            if goOn { break }
                            break outer
                        }
                        if !brain.recovers || failures >= 3 { r.message = detail; break outer }
                        break   // let the brain look again and try another way
                    }
                }
            }
        } catch { r.message = error.localizedDescription }
        if r.stopped { r.ok = false; r.message = "stopped" }
        r.totalSeconds = Date().timeIntervalSince(t0)
        return r
    }
}


/// Turns a picker wheel to a value. Tapping the row under the centre moves the wheel one step, so step and re-read until it matches.
enum Wheel {
    static func number(_ s: String) -> Int? {
        var d = ""; for ch in s { if ch.isNumber { d.append(ch) } else if !d.isEmpty { break } }
        return Int(d)
    }
    static func read(_ e: ScreenElement, screen: CGSize) -> String? {
        Device.elements(screen: screen).first { $0.type == 39 && abs($0.rect.midX - e.rect.midX) < 8 && abs($0.rect.midY - e.rect.midY) < 8 }?.value
    }
    static func set(_ e: ScreenElement, to want: String, obs: Observation) throws -> String {
        guard let target = number(want) else { throw DeviceError.failed("set_el needs a number, got \"\(want)\"") }
        guard var cur = number(e.value) else { throw DeviceError.failed("cannot read this wheel's value (\"\(e.value)\")") }
        let start = cur
        var row: CGFloat = 0          // distance from the centre to the next row, found by trying
        var taps = 0
        func tap(_ dir: Int, _ dist: CGFloat) throws {
            try AgentLoop.checkStop()
            try Device.tap(obs.dev(CGPoint(x: e.rect.midX, y: e.rect.midY + CGFloat(dir) * dist))); taps += 1
            Thread.sleep(forTimeInterval: 0.45)
        }
        if cur != target, row == 0 {
            for dist in [34, 44, 54, 26] as [CGFloat] where dist < e.rect.height / 2 {
                try tap(target > cur ? 1 : -1, dist)
                guard let v = read(e, screen: obs.size).flatMap(number) else { continue }
                if v != cur { cur = v; row = dist; break }
            }
            guard row > 0 else { throw DeviceError.failed("the wheel did not move (still \(cur))") }
        }
        var rounds = 0
        while cur != target, rounds < 6, taps < 90 {
            rounds += 1
            for _ in 0..<min(abs(target - cur), 30) { try tap(target > cur ? 1 : -1, row) }
            Thread.sleep(forTimeInterval: 0.3)
            guard let v = read(e, screen: obs.size).flatMap(number) else { break }
            cur = v
        }
        guard cur == target else { throw DeviceError.failed("wheel is at \(cur), wanted \(target) (started at \(start))") }
        return "wheel set to \(target) (was \(start))"
    }
}


/// Switches and sliders: act, read the value back, and only then report success.
enum Setter {
    static func read(_ e: ScreenElement, screen: CGSize) -> ScreenElement? {
        Device.elements(screen: screen).first { $0.type == e.type && $0.label == e.label && abs($0.rect.midY - e.rect.midY) < 12 && abs($0.rect.midX - e.rect.midX) < 12 }
    }
    static func isOn(_ v: String) -> Bool { ["1", "on", "true", "yes"].contains(v.lowercased()) }
    static func toggle(_ e: ScreenElement, to want: String, obs: Observation) throws -> String {
        let w = want.lowercased()
        guard ["on", "off", "1", "0", "true", "false", "yes", "no"].contains(w) else { throw DeviceError.failed("a switch takes on or off, got \"\(want)\"") }
        let target = isOn(w)
        if isOn(e.value) == target { return "\(e.kind) \"\(e.label)\" was already \(target ? "on" : "off")" }
        // A labelled row may not toggle when tapped in the middle; the switch itself sits at its trailing end.
        for p in [CGPoint(x: e.rect.maxX - 30, y: e.rect.midY), e.center, CGPoint(x: e.rect.minX + 30, y: e.rect.midY)] {
            try Device.tap(obs.dev(p)); Thread.sleep(forTimeInterval: 0.6)
            if let now = read(e, screen: obs.size), isOn(now.value) == target { return "\(e.kind) \"\(e.label)\" is now \(target ? "on" : "off")" }
        }
        throw DeviceError.failed("\(e.kind) \"\(e.label)\" did not change")
    }
    static func slider(_ e: ScreenElement, to want: String, obs: Observation) throws -> String {
        guard let target = Wheel.number(want), (0...100).contains(target) else { throw DeviceError.failed("a slider takes a percentage 0-100, got \"\(want)\"") }
        guard var cur = Wheel.number(e.value) else { throw DeviceError.failed("cannot read this slider's value (\"\(e.value)\")") }
        let start = cur
        // Thumb travel is a little shorter than the frame; correct by reading back.
        var inset: CGFloat = 14
        for _ in 0..<5 where abs(cur - target) > 1 {
            let track = e.rect.width - 2 * inset
            let from = CGPoint(x: e.rect.minX + inset + track * CGFloat(cur) / 100, y: e.rect.midY)
            let to = CGPoint(x: e.rect.minX + inset + track * CGFloat(target) / 100, y: e.rect.midY)
            try Device.swipe(obs.dev(from), obs.dev(to), duration: 0.6); Thread.sleep(forTimeInterval: 0.5)
            guard let now = read(e, screen: obs.size).flatMap({ Wheel.number($0.value) }) else { break }
            if now == cur { inset += 6 }   // the drag did not grab the thumb
            cur = now
        }
        guard abs(cur - target) <= 2 else { throw DeviceError.failed("slider is at \(cur)%, wanted \(target)% (started at \(start)%)") }
        return "slider \"\(e.label)\" set to \(cur)% (was \(start)%)"
    }
}

/// The system volume through the slider MediaPlayer provides: exact and immediate, in the background too.
enum SystemVolume {
    @MainActor private static var view: MPVolumeView?
    static func set(_ value: Float) {
        DispatchQueue.main.sync {
            MainActor.assumeIsolated {
                if view == nil {
                    let v = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 100, height: 40))
                    UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first?.addSubview(v)
                    view = v
                }
            }
        }
        Thread.sleep(forTimeInterval: 0.15)   // the slider appears a moment after the view does
        DispatchQueue.main.sync {
            MainActor.assumeIsolated {
                guard let slider = view?.subviews.compactMap({ $0 as? UISlider }).first else { return }
                slider.value = value; slider.sendActions(for: .valueChanged)
            }
        }
    }
}
