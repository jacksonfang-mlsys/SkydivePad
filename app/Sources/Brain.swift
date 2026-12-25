import UIKit

/// Actions use the MiniSkydive-style one-line grammar. Coordinates from a model are 0...1000
/// (relative to the screenshot); `tapText` is resolved against on-screen text.
enum Action: Equatable, CustomStringConvertible {
    case tap(x: Double, y: Double)          // 0...1000
    case tapText(String)
    case tapEl(Int, String)
    case setEl(Int, String)
    case keys(String)
    case enter
    case hideKeyboard
    case media(String)   // pause, play, next, previous, fullscreen, exit_fullscreen, skip_ad
    case space
    case doubleTap(x: Double, y: Double)
    case holdEl(Int, String)
    case scrollTo(String)
    case type(String)
    case clear
    case scroll(up: Bool)
    case swipe(x1: Double, y1: Double, x2: Double, y2: Double)
    case openApp(String)
    case home
    case wait(ms: Int)
    case done(String)

    var description: String {
        switch self {
        case .tap(let x, let y): return "click \(Int(x)) \(Int(y))"
        case .tapText(let t): return "click_text \(t)"
        case .tapEl(let n, let nm): return "click_el \(n)\(nm.isEmpty ? "" : " " + nm)"
        case .setEl(let n, let v): return "set_el \(n) \(v)"
        case .keys(let k): return "keys \(k)"
        case .enter: return "press enter"
        case .space: return "press space"
        case .media(let c): return "media \(c)"
        case .hideKeyboard: return "hide_keyboard"
        case .doubleTap(let x, let y): return "double_click \(Int(x)) \(Int(y))"
        case .holdEl(let n, let nm): return "hold_el \(n)\(nm.isEmpty ? "" : " " + nm)"
        case .scrollTo(let t): return "scroll_to \(t)"
        case .type(let t): return "type \(t)"
        case .clear: return "clear"
        case .scroll(let up): return "scroll \(up ? "up" : "down")"
        case .swipe(let a, let b, let c, let d): return "swipe \(Int(a)) \(Int(b)) \(Int(c)) \(Int(d))"
        case .openApp(let a): return "open_app \(a)"
        case .home: return "press home"
        case .wait(let ms): return "wait \(ms)"
        case .done(let t): return "done \(t)"
        }
    }

    static func parse(line raw: String) -> Action? {
        var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("```") || line.isEmpty { return nil }
        line = line.replacingOccurrences(of: #"^(?:[-*•]|\d+[.)])\s+"#, with: "", options: .regularExpression)
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        guard let verb = parts.first?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "(:")) else { return nil }
        let rest = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
        let nums = rest.replacingOccurrences(of: #"[(),\[\]]"#, with: " ", options: .regularExpression).split(separator: " ").compactMap { Double($0) }
        func unquote(_ s: String) -> String { s.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”")) }
        switch verb {
        case "click", "tap": return nums.count >= 2 ? .tap(x: nums[0], y: nums[1]) : (rest.isEmpty ? nil : .tapText(unquote(rest)))
        case "click_el", "tap_el", "click_element":
            let p = rest.split(separator: " ", maxSplits: 1).map(String.init)
            guard let n = p.first.flatMap({ Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))) }) else { return nil }
            return .tapEl(n, p.count > 1 ? unquote(p[1]) : "")
        case "keys", "press_keys": return rest.isEmpty ? nil : .keys(unquote(rest).replacingOccurrences(of: " ", with: ""))
        case "set_el", "set":
            let p = rest.split(separator: " ", maxSplits: 1).map(String.init)
            guard p.count == 2, let n = Int(p[0].trimmingCharacters(in: CharacterSet(charactersIn: "[]"))) else { return nil }
            return .setEl(n, unquote(p[1]))
        case "click_text", "tap_text": return rest.isEmpty ? nil : .tapText(unquote(rest))
        case "type", "input": return rest.isEmpty ? nil : .type(unquote(rest))
        case "clear", "clear_field": return .clear
        case "scroll": return .scroll(up: rest.lowercased().contains("up"))
        case "swipe", "drag": return nums.count >= 4 ? .swipe(x1: nums[0], y1: nums[1], x2: nums[2], y2: nums[3]) : nil
        case "open_app", "launch": return rest.isEmpty ? nil : .openApp(unquote(rest))
        case "press", "key":
            let k = rest.lowercased()
            if k.contains("space") { return .space }
            return k.contains("home") ? .home : (k.contains("enter") || k.contains("return") || k.contains("go") || k.contains("search")) ? .enter : nil
        case "enter", "submit": return .enter
        case "media":
            let c = rest.lowercased().trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "_")
            return ["pause", "play", "next", "previous", "fullscreen", "exit_fullscreen", "skip_ad", "volume_up", "volume_down", "volume_max", "mute"].contains(c) ? .media(c) : nil
        case "hide_keyboard", "dismiss_keyboard": return .hideKeyboard
        case "double_click", "double_tap", "doubleclick": return nums.count >= 2 ? .doubleTap(x: nums[0], y: nums[1]) : nil
        case "hold_el", "long_press_el":
            let p = rest.split(separator: " ", maxSplits: 1).map(String.init)
            guard let n = p.first.flatMap({ Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))) }) else { return nil }
            return .holdEl(n, p.count > 1 ? unquote(p[1]) : "")
        case "scroll_to", "find": return rest.isEmpty ? nil : .scrollTo(unquote(rest))
        case "home": return .home
        case "wait", "sleep": return .wait(ms: Int(nums.first ?? 500))
        case "done", "finish": return .done(unquote(rest))
        default: return nil
        }
    }
}

let knownApps: [String: String] = [
    "youtube": "com.google.ios.youtube", "油管": "com.google.ios.youtube", "chrome": "com.google.chrome.ios", "gmail": "com.google.Gmail",
    "google maps": "com.google.Maps", "spotify": "com.spotify.client", "netflix": "com.netflix.Netflix", "telegram": "ph.telegra.Telegraph",
    "whatsapp": "net.whatsapp.WhatsApp", "wechat": "com.tencent.xin", "微信": "com.tencent.xin", "bilibili": "tv.danmaku.bilianime", "哔哩哔哩": "tv.danmaku.bilianime",
    "tiktok": "com.zhiliaoapp.musically", "x": "com.atebits.Tweetie2", "twitter": "com.atebits.Tweetie2", "linear": "com.linear", "claude": "com.anthropic.claude",
    "settings": "com.apple.Preferences", "设置": "com.apple.Preferences",
    "safari": "com.apple.mobilesafari", "notes": "com.apple.mobilenotes", "备忘录": "com.apple.mobilenotes",
    "maps": "com.apple.Maps", "地图": "com.apple.Maps", "photos": "com.apple.mobileslideshow", "照片": "com.apple.mobileslideshow",
    "calendar": "com.apple.mobilecal", "日历": "com.apple.mobilecal", "clock": "com.apple.mobiletimer", "时钟": "com.apple.mobiletimer",
    "files": "com.apple.DocumentsApp", "文件": "com.apple.DocumentsApp", "app store": "com.apple.AppStore", "music": "com.apple.Music",
    "facetime": "com.apple.facetime", "messages": "com.apple.MobileSMS", "信息": "com.apple.MobileSMS", "mail": "com.apple.mobilemail", "邮件": "com.apple.mobilemail",
    "camera": "com.apple.camera", "相机": "com.apple.camera", "reminders": "com.apple.reminders", "提醒事项": "com.apple.reminders",
    "weather": "com.apple.weather", "天气": "com.apple.weather", "calculator": "com.apple.calculator", "计算器": "com.apple.calculator",
    "contacts": "com.apple.MobileAddressBook", "通讯录": "com.apple.MobileAddressBook", "books": "com.apple.iBooks", "podcasts": "com.apple.podcasts",
    "tv": "com.apple.tv", "apple tv": "com.apple.tv", "shortcuts": "com.apple.shortcuts", "快捷指令": "com.apple.shortcuts", "freeform": "com.apple.freeform",
    "home": "com.apple.Home", "stocks": "com.apple.stocks", "voice memos": "com.apple.VoiceMemos", "translate": "com.apple.Translate",
    "photo booth": "com.apple.Photo-Booth", "find my": "com.apple.findmy", "tips": "com.apple.tips", "news": "com.apple.news", "health": "com.apple.Health",
    "音乐": "com.apple.Music", "app 商店": "com.apple.AppStore", "wallet": "com.apple.Passbook", "passwords": "com.apple.Passwords", "games": "com.apple.games",
    "skydivepad": Bundle.main.bundleIdentifier ?? "",
]

extension Action {
    /// Actions after which the screen is a different one, so the next step needs a fresh look.
    var changesScreen: Bool { switch self { case .openApp, .home, .scroll, .swipe, .scrollTo, .enter, .hideKeyboard: return true; default: return false } }
    /// After these the model must look again before going on.
    var needsCheck: Bool { switch self { case .type, .clear, .setEl, .keys, .holdEl, .doubleTap: return true; default: return false } }
    var isDone: Bool { if case .done = self { return true }; return false }
}

extension Brain {
    /// What to run from one reply. Rule plans run as given.
    func batch(_ actions: [Action], keyIndexes: Set<Int>, fieldIndexes: Set<Int>) -> [Action] { actions }
    var recovers: Bool { false }
    /// A longer request: a reply's "done" and the shortcuts that assume one step are not taken on trust.
    var multiStep: Bool { false }
    /// Should this "done", after this many actions, be looked at again?
    func shouldVerify(steps: Int) -> Bool { false }
    /// A second, slower look. nil: there is none to be had, so the loop behaves as it would without it.
    func reflect(intent: String, obs: Observation, history: [String], trigger: String) async -> Planner.Verdict? { nil }
    /// The same look without waiting for it: started here, picked up with `takeVerdict` once it has arrived.
    func startReflect(intent: String, obs: Observation, history: [String], trigger: String) {}
    func takeVerdict() -> Planner.Verdict? { nil }
    var thinking: Bool { false }
    func stopThinking() {}
}

protocol Brain {
    var name: String { get }
    /// Next actions for the intent, given the current screen and what was already done.
    func decide(intent: String, obs: Observation, history: [String]) async throws -> [Action]
    func batch(_ actions: [Action], keyIndexes: Set<Int>, fieldIndexes: Set<Int>) -> [Action]
    /// true: a failed step is reported back to the brain so it can try something else. false: a failed step ends the run.
    var recovers: Bool { get }
    var multiStep: Bool { get }
    func shouldVerify(steps: Int) -> Bool
    func reflect(intent: String, obs: Observation, history: [String], trigger: String) async -> Planner.Verdict?
    func startReflect(intent: String, obs: Observation, history: [String], trigger: String)
    func takeVerdict() -> Planner.Verdict?
    var thinking: Bool { get }
    func stopThinking()
}

/// Deterministic rules, no network. Plans the whole command on the first call, then reports done.
struct StubBrain: Brain {
    let name = "stub"
    func decide(intent: String, obs: Observation, history: [String]) async throws -> [Action] {
        if !history.isEmpty { return [.done("ok")] }
        return StubBrain.plan(intent)
    }
    static func plan(_ intent: String) -> [Action] {
        let s = intent.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".。!！"))
        let l = s.lowercased()
        func m(_ pattern: String, in str: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let r = re.firstMatch(in: str, range: NSRange(str.startIndex..., in: str)) else { return nil }
            return (0..<r.numberOfRanges).map { i in Range(r.range(at: i), in: str).map { String(str[$0]) } ?? "" }
        }
        var n = 1
        if let g = m(#"(\d+)\s*(?:times|次|下)"#, in: l), let k = Int(g[1]) { n = max(1, min(k, 50)) }
        if m(#"\bhome\b|主屏|回到桌面|返回桌面"#, in: l) != nil { return [.home] }
        if let g = m(#"(?:open|launch|打开|启动)\s*(?:the\s+)?(.+)$"#, in: l) {
            var app = g[1].trimmingCharacters(in: CharacterSet(charactersIn: " .!?。"))
            for suf in [" app", " application", "应用"] where app.hasSuffix(suf) { app = String(app.dropLast(suf.count)).trimmingCharacters(in: .whitespaces) }
            return [.openApp(knownApps[app] ?? app)]
        }
        if let g = m(#"(?:type|enter|input|输入)\s+["“]?(.+?)["”]?(?:\s+(?:in|into)\s+(?:the\s+)?(.+))?$"#, in: s) {
            var acts: [Action] = []
            if !g[2].isEmpty { acts.append(.tapText(g[2])) }
            return acts + [.type(g[1])]
        }
        if let g = m(#"(?:scroll|swipe|滑动|滚动|往|向)\s*(up|down|上|下)?"#, in: l), l.contains("scroll") || l.contains("swipe") || l.contains("滑") || l.contains("滚") {
            return [.scroll(up: g[1] == "up" || g[1] == "上")]
        }
        if let g = m(#"(?:tap|click|press|点击|点一下|点)\s*(?:on\s+)?(?:the\s+)?(.+?)(?:\s*\d+\s*(?:times|次|下))?$"#, in: l) {
            var t = g[1].trimmingCharacters(in: .whitespaces)
            for suffix in [" button", "按钮"] where t.hasSuffix(suffix) && t.count > suffix.count + 1 { _ = suffix }
            if t.hasSuffix("按钮") { t = String(t.dropLast(2)) }
            return Array(repeating: Action.tapText(t), count: n)
        }
        return []
    }
}

/// Any OpenAI-compatible chat-completions endpoint with image input.
struct ModelBrain: Brain {
    let baseURL: String, model: String, apiKey: String
    var name: String { "model:\(model)" }
    var recovers: Bool { true }
    /// What this run has learned about the request. One brain serves one run at a time; decide() resets it on a new one.
    final class Memo: @unchecked Sendable {
        var intent: String?; var plan = ""; var onScreen = false; var multiStep = false
        /// The slow look running beside the loop, and what it brought back.
        let lock = NSLock(); var call: Task<Void, Never>?; var arrived: Planner.Verdict?; var running = false
    }
    let memo = Memo()
    var multiStep: Bool { memo.multiStep }
    func shouldVerify(steps: Int) -> Bool { memo.onScreen && (memo.multiStep || steps != 1) }

    var thinking: Bool { memo.lock.withLock { memo.running } }
    func startReflect(intent: String, obs: Observation, history: [String], trigger: String) {
        guard memo.onScreen, !thinking else { return }
        memo.lock.withLock { memo.running = true; memo.arrived = nil }
        memo.call = Task.detached { [self] in
            let v = await reflect(intent: intent, obs: obs, history: history, trigger: trigger)
            if !Task.isCancelled { memo.lock.withLock { memo.arrived = v; memo.running = false } }
        }
    }
    func takeVerdict() -> Planner.Verdict? { memo.lock.withLock { let v = memo.arrived; memo.arrived = nil; return v } }
    func stopThinking() { memo.call?.cancel(); memo.call = nil; memo.lock.withLock { memo.running = false; memo.arrived = nil } }

    /// What the device itself can tell about a video, so that nobody has to guess it from the picture.
    static func playerState(_ obs: Observation) -> String {
        guard Media.player(obs) != nil else { return "" }
        return "\nMeasured: the video is \(Media.isFull(obs) ? "full screen" : "NOT full screen")\(Media.showsAd(obs) ? ", and an advertisement is playing" : "")."
    }
    static func controls(_ obs: Observation) -> String {
        obs.elements.isEmpty ? "" : "\nControls (number, kind, name, value, centre x,y in 0-1000):\n" +
            obs.elements.enumerated().map { i, e in "[\(i)] \(e.unnamed ? "icon" : e.kind) \"\(e.unnamed ? "" : e.label)\"\(e.value.isEmpty ? "" : " value=\(e.value)")\(e.selected ? " selected" : "")\(e.focused ? " HAS THE KEYBOARD (type goes here)" : "")\(e.enabled ? "" : " disabled") (\(Int(e.rect.midX / obs.size.width * 1000)),\(Int(e.rect.midY / obs.size.height * 1000)))" }.joined(separator: "\n")
    }

    func reflect(intent: String, obs: Observation, history: [String], trigger: String) async -> Planner.Verdict? {
        guard memo.onScreen, let jpg = obs.jpeg(grid: false, marks: true) else { return nil }
        let user = "Request: \(intent)\nWhy you are asked now: \(trigger)\nCurrent plan:\n\(memo.plan.isEmpty ? "(none)" : memo.plan)\nActions already run:\n\(history.isEmpty ? "(none)" : history.joined(separator: "\n"))" + ModelBrain.playerState(obs) + ModelBrain.controls(obs)
        do {
            let v = try await Planner.ask(user: user, jpeg: jpg, baseURL: baseURL, model: model, apiKey: apiKey)
            if !v.completed && v.shouldContinue && !Task.isCancelled { memo.plan = v.plan }
            return v
        } catch {
            Device.timing.append("planner failed: \(error.localizedDescription)")
            return nil
        }
    }
    /// Experiment switch for A/B runs: "default", or "coords" (screenshot only, no on-screen text list, no click_text).
    nonisolated(unsafe) static var variant = "default"
    nonisolated(unsafe) static var lastUnparsed = ""
    nonisolated(unsafe) static var retrying = false
    nonisolated(unsafe) static var usage = (calls: 0, promptTokens: 0, completionTokens: 0)
    /// A model may only finish after looking at the result: `done` counts only as the first line of a reply.
    /// Otherwise run at most 3 actions, stopping after the first one that changes the screen.
    func batch(_ actions: [Action], keyIndexes: Set<Int>, fieldIndexes: Set<Int>) -> [Action] {
        if let first = actions.first, first.isDone { return [first] }
        var out: [Action] = []
        // Calculator-style keys may be sent several at a time. Any other tap can change the screen, so look again after it.
        for a in actions where !a.isDone {
            out.append(a)
            var isKey = false
            if case .tapEl(let n, _) = a, keyIndexes.contains(n) { isKey = true }
            var isTap = false
            switch a { case .tap, .tapText, .tapEl: isTap = true; default: break }
            // Tapping a text field and typing into it belong together.
            var isField = false
            if case .tapEl(let n, _) = a, fieldIndexes.contains(n) { isField = true }
            if a.changesScreen || a.needsCheck || (isTap && !isKey && !isField) || out.count == (isKey ? 8 : 3) { break }
        }
        // "action, then done" in one reply: keep the done. The loop honours it only if the action was verified to have worked,
        // which saves a whole look-and-ask round on one-step requests.
        if let i = actions.firstIndex(where: { $0.isDone }), i == out.count, i == actions.count - 1 { out.append(actions[i]) }
        return out
    }
    static let system = """
    You operate an iPad for the user. You see a screenshot of the current screen and a list of the actions already run.
    Reply with ONLY action lines, one per line, no prose, no code fences:
    click_el N NAME      (tap control number N from the "Controls" list, followed by its name copied from the list, e.g. click_el 14 Start. ALWAYS use this when the target is in that list. The name is checked against the number, so copy both from the same line)
    set_el N VALUE       (set control number N to VALUE and check it took. Works on a "picker wheel" (set_el 7 10), a "switch" or "checkbox" (set_el 6 on / off) and a "slider" (set_el 8 70, a percentage). ALWAYS use this for those controls: never tap or swipe a wheel or slider, and never tap a switch)
    hide_keyboard        (put the on-screen keyboard away. While it is showing, the controls under it are hidden and are not in the Controls list)
    press enter          (the keyboard's Return/Go/Search key: sends what you typed)
    hold_el N NAME       (long-press control N)
    scroll_to NAME       (scroll the list or page until a control called NAME is visible. Give NAME in the language the app shows, as it would be written on screen, e.g. scroll_to Row 35, scroll_to Show alert)
    keys SEQUENCE        (press on-screen "key" controls in order, e.g. keys 125+378= on a calculator. Use digits and + - * / . = % and C for clear. ALWAYS use this for calculators and keypads instead of tapping keys one by one)
    click_text TEXT      (tap the on-screen text TEXT; preferred whenever the target shows text, copy it from the "Text on screen" list)
    click X Y            (tap a target without text; X and Y are 0-1000 relative to the screenshot width and height)
    double_click X Y     (double tap; never on a video player)
    media COMMAND        (pause, play, next, previous, fullscreen, exit_fullscreen, skip_ad, volume_up, volume_down, volume_max, mute)
    type TEXT            (types into the focused field; click the field first)
    clear                (deletes the text in the focused field; use before type when replacing text)
    scroll up|down
    swipe X1 Y1 X2 Y2
    open_app NAME        (app name or bundle id)
    press home
    wait MS
    done SHORT_MESSAGE   (a few words to say back to the user)

    Rules:
    - To open an app ALWAYS use open_app with its name (open_app FaceTime, open_app YouTube). Do not press home first. open_app also searches the iPad for the app by name; if it still fails the app is probably not installed: reply done saying so. Do not hunt for it by scrolling.
    - A window titled "SkydivePad" showing a command log, and a small dark floating bar showing a status such as "Listening" or "Working", are your own control panel. Ignore their text and never tap them.
    - You carry out the request yourself with actions. Never answer by telling the user what to do or which app to open; `done` with instructions instead of actions is a failure. The request may be in any language: act on it the same way, and write the done message in that language.
    - Timers, alarms and dates are set with picker wheels: each wheel is a control with its current value (e.g. "15 min"). Set every wheel the request implies, including turning unused ones to 0 (a 10 second timer needs hours 0, minutes 0, seconds 10), check their values in the next Controls list, then press the Start/Save button.
    - Each line in "Actions already run" ends with what the screen did. "screen unchanged" means the action had no visible effect: do not repeat it, try a different control or method, or report that it cannot be done. After scrolling, "screen unchanged" means you reached the end.
    - A request to scroll is one scroll, then done. After typing an address or a search, send `press enter`.
    - After every action look at the new screenshot and Controls list first: if the request is already satisfied, reply `done` at once. A request may take many steps: keep going until all of it is done. Never tap the same control a second time unless the request asks for it: a second tap on a toggle such as Pause/Resume or Start/Stop undoes the first. A button whose name changed (Pause became Resume, Start became Stop) shows your tap worked.
    - "Stop"/"pause" a timer, stopwatch or playback means tap its Pause or Stop button once. "Cancel"/"delete"/"clear" means the Cancel or Delete button.
    - If the request is only a filler word, a complaint or a fragment with no object ("do it", "go on", "ok", "um"), do nothing: reply `done` asking what the user wants. Never invent a task from what happens to be on screen. A request that names something you cannot see yet ("tap row 35", "open the Privacy section") IS clear: use scroll_to NAME to bring it into view, then act.
    - To enter text: `click_el N NAME` on the field and `type TEXT` in the same reply. A field marked HAS THE KEYBOARD is already focused: just `type`, do not tap it again. When a keyboard is showing and you need a control that is not in the list, send hide_keyboard first.
    - Sound: only `media volume_up`, `media volume_down`, `media volume_max` or `media mute`. Never open Control Center or Settings for it.
    - Video and music players: NEVER tap, double tap or click the picture or its transport buttons yourself (they fade out before your tap lands). Use `media pause`, `media play`, `media next`, `media previous`, `media fullscreen`, `media exit_fullscreen` or `media skip_ad`; the device finds the button and checks the result. Put `done` on the next line when that was the whole request.
    - To play something: open it with ONE tap on its title or card. Once a video is open in a player the request is complete; reply `done`. Do not tap a second video.
    - If what the request needs is not on this screen, go to it: close or collapse what is open (Back, Close, Done, Collapse, X), go to the app's home page or tab, then use its Search. To switch to a different app, send open_app from wherever you are. It does not reset an app that is already in front, so it is no way to go back inside one.
    - A "Plan" may be given. Do its next unfinished step, judging from the screenshot what is already done; if the screen does not match the plan, trust the screen.
    - Do exactly what was asked, no more. "Tap the button" means one tap, not repeated taps.
    - "Actions already run" lists what was sent. "ok" means the tap or text was sent, NOT that it had the intended effect. Count them, then check the effect in this screenshot: the box is ticked, the field shows the text, the counter changed. If the effect is missing, the tap missed: try another way, do not repeat it and do not report success.
    - The "Controls" list gives every button, field, checkbox, switch and link the app exposes, with its state (value 1 or "on" = ticked, 0 = not ticked; a field's value is its text). Use it to pick targets and to verify effects. Controls without a usable name are icons. Each one is outlined in yellow in the screenshot with its control number in a yellow tag at its top-left corner, and is listed as "icon". To press an icon (play, pause, next, back, close, like, more ⋮), find it in the screenshot, read the number in its tag and send click_el N. Never guess coordinates for something that has a tag. Do not tap an icon the request is not about. To open or play an item in a grid or list (a video, a song, a note, a search result), tap its "cell" with click_el, or its title with click_text; "play anything"/"随便放一个" means tap the first cell.
    - click_text taps the middle of that text. To tick a checkbox or switch, tap the box itself with click X Y, not its label. To type, tap inside the input box (click X Y on the box, or its placeholder), not the label next to it, then type; the next screenshot must show your text in the box.
    - Small icons, close buttons (x) and +/- buttons without a text entry need click X Y aimed at the centre of the icon in the screenshot.
    - When a system alert or permission prompt is showing (location, notifications, tracking, "Allow"/"Don't Allow", sign-in, purchase), the Controls list contains ONLY that prompt's buttons and the app behind it cannot be used. A prompt never stops `press home` or `open_app`: if the request is to go home or open another app, just do it. Do not tap any of its buttons unless the user's request explicitly says which answer to give: these are the user's privacy and payment choices. Reply `done` naming the prompt and its options so the user can decide. A small Controls list that does not match what the request needs is a sign a prompt is in the way. Some system prompts (for example "Save Password?") are not in the Controls list at all: the list is then almost empty while the screenshot shows a dialog. Treat it the same way; if the user tells you which answer to give, tap it with click_text.
    - The browser's own toolbar and tab bar at the top are not part of the page. Do not tap them unless the user asked for a browser function.
    - After a tap on a button, tab, cell or link the rest of your reply is discarded and you get a new screenshot, so send one such tap per reply. Taps on "key" controls (calculator or keypad keys) may be sent up to 8 per reply, in order.
    - When ONE action completes the whole request (tap a named button, set a switch/slider/wheel, open an app, go home), put `done MESSAGE` on the line right after it in the same reply. The done is used only if the action is verified to have worked; otherwise you are shown the screen again. For anything needing two or more steps, or an answer read from the screen, do not add done until you have seen the result.
    - Give at most 3 actions per reply, and only ones whose targets you can see in this screenshot. You get a fresh screenshot after they run.
    - After opening an app, scrolling or pressing home, stop and wait for the new screenshot.
    - Reply `done <message>` only when this screenshot shows the request is complete. Never state a value you cannot read in this screenshot.
    - A dark floating capsule labelled LISTENING or WORKING is this assistant itself, lying over the app: it is not part of the app and not the screen you are on. Never tap it.
    - To find particular content, use the app's own search. Scrolling a home feed is no way to find something.
    - If the request is a question about the screen, answer it in the done message without acting.
    - Never send messages, pay, delete data or change account settings unless the user asked for exactly that.
    """
    func decide(intent: String, obs: Observation, history: [String]) async throws -> [Action] {
        // First understand the request from its words alone. Plain player, Home and open-app requests are then carried out
        // by the device directly; everything else goes on to the screen model below. No phrase lists.
        if history.isEmpty && memo.intent != intent {
            stopThinking(); memo.intent = intent; memo.plan = ""; memo.onScreen = false; memo.multiStep = false
            let zh = intent.unicodeScalars.contains { $0.value > 0x2E80 }
            let player = Media.player(obs) != nil || Date().timeIntervalSince(Media.lastSeen) < 600
            let route = (try? await Router.route(intent, playerOnScreen: player, baseURL: baseURL, model: model, apiKey: apiKey)) ?? .screen
            switch route {
            case .media(let c): Media.zh = zh; return [.media(c), .done("@media")]
            case .home: return [.home, .done(zh ? "已回到主屏幕" : "Home screen")]
            case .ignore: return [.done(zh ? "没听清要做什么" : "I didn't catch a request")]
            case .openApp(let name):
                if let id = knownApps[name.lowercased()] { return [.openApp(id), .done(zh ? "已打开 \(name)" : "Opened \(name)")] }
                return [.openApp(name), .done(zh ? "已打开 \(name)" : "Opened \(name)")]
            case .screen: memo.onScreen = true
            case .task:
                memo.onScreen = true; memo.multiStep = true
                // The plan is made beside the first actions, so the screen never sits still waiting for it.
                startReflect(intent: intent, obs: obs, history: [], trigger: "the assistant has just started: lay out the steps")
            }
        }
        guard let url = URL(string: baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/chat/completions") else { throw DeviceError.failed("bad base URL") }
        let grid = ModelBrain.variant == "grid"
        guard let jpg = obs.jpeg(grid: grid, marks: true) else { throw DeviceError.failed("could not encode screenshot") }
        let coordsOnly = ModelBrain.variant == "coords"
        let textList = coordsOnly ? "" : "\nText on screen (x,y are 0-1000):\n" +
            obs.texts.prefix(120).map { "\"\($0.text)\" (\(Int($0.rect.midX / obs.size.width * 1000)),\(Int($0.rect.midY / obs.size.height * 1000)))" }.joined(separator: "\n")
        let els = coordsOnly ? "" : ModelBrain.playerState(obs) + ModelBrain.controls(obs)
        let plan = memo.plan.isEmpty ? "" : "\nPlan:\n\(memo.plan)"
        let system = coordsOnly ? ModelBrain.system.split(separator: "\n").filter { !$0.contains("click_text") }.joined(separator: "\n").replacingOccurrences(of: "tap a target without text; ", with: "tap; ") : ModelBrain.system
        let user: [[String: Any]] = [
            ["type": "text", "text": "Request: \(intent)\(plan)\nActions already run:\n\(history.isEmpty ? "(none)" : history.joined(separator: "\n"))" + els + textList
                + (grid ? "\nThe screenshot has a pink ruler grid drawn over it: a line every 50 units, labelled every 100 on all four edges, in the same 0-1000 scale as click X Y. Read coordinates off the grid. The grid is not part of the screen." : "")],
            ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + jpg.base64EncodedString()]],
        ]
        let messages: [[String: Any]] = [["role": "system", "content": system], ["role": "user", "content": user]]
        // Older chat models take max_tokens + temperature; newer reasoning models only take max_completion_tokens.
        let chat: [String: Any] = ["model": model, "messages": messages, "temperature": 0, "max_tokens": 300]
        let reasoning: [String: Any] = ["model": model, "messages": messages, "max_completion_tokens": 2000]
        var quick = reasoning; quick["reasoning_effort"] = "low"
        let variants: [[String: Any]] = model.hasPrefix("gpt-5") || model.hasPrefix("gpt-6") ? [quick, reasoning] : [chat, reasoning]
        var data = Data(); var status = -1
        let tReq = Date()
        for body in variants {
            var req = URLRequest(url: url, timeoutInterval: 60)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (d, resp) = try await URLSession.shared.data(for: req)
            data = d; status = (resp as? HTTPURLResponse)?.statusCode ?? -1
            if status != 400 { break }
        }
        if status == 429, String(data: data, encoding: .utf8)?.contains("insufficient") == true {
            throw DeviceError.failed(intent.unicodeScalars.contains { $0.value > 0x2E80 } ? "模型账户余额用完了，请充值后再试" : "Your model account is out of credit. Add credit and try again.")
        }
        guard status == 200 else {
            throw DeviceError.failed("model HTTP \(status): \(String(data: data.prefix(300), encoding: .utf8) ?? "")")
        }
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let msg = ((j["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String else {
            throw DeviceError.failed("model reply not understood")
        }
        Device.timing.append(String(format: "model %.2fs image=%dKB prompt_tokens=%d out_tokens=%d", Date().timeIntervalSince(tReq), jpg.count / 1024, (j["usage"] as? [String: Any])?["prompt_tokens"] as? Int ?? 0, (j["usage"] as? [String: Any])?["completion_tokens"] as? Int ?? 0))
        if let u = j["usage"] as? [String: Any] {
            ModelBrain.usage.calls += 1
            ModelBrain.usage.promptTokens += u["prompt_tokens"] as? Int ?? 0; ModelBrain.usage.completionTokens += u["completion_tokens"] as? Int ?? 0
        }
        let parsed = msg.split(separator: "\n").compactMap { Action.parse(line: String($0)) }
        // A reply with no usable action line is the model talking instead of acting; keep what it said for the log.
        if parsed.isEmpty {
            ModelBrain.lastUnparsed = String(msg.prefix(200))
            // A stock refusal ("I'm unable to identify people in images") set off by faces in the screenshot is not an answer: ask once more.
            let low = msg.lowercased()
            if !ModelBrain.retrying, ["unable to", "can't", "cannot", "sorry", "无法", "不能", "抱歉"].contains(where: { low.contains($0) }) {
                ModelBrain.retrying = true; defer { ModelBrain.retrying = false }
                return try await decide(intent: intent + "\n(Nobody is asking you to identify or describe anyone. You are only pressing interface controls. Reply with action lines only.)", obs: obs, history: history)
            }
            return [.done(String(msg.prefix(120)))]
        }
        return parsed
    }
}
