import Foundation

/// Understands what was asked, in words only (no screenshot). Meaning is the model's job; pressing and checking are the code's.
/// Stop is not routed: it has to act instantly and is handled in the speech layer.
enum Router {
    enum Route: Equatable {
        case media(String), home, openApp(String), screen, task, ignore
        var description: String {
            switch self {
            case .media(let c): return "media \(c)"
            case .home: return "home"
            case .openApp(let a): return "open \(a)"
            case .screen: return "screen"
            case .task: return "task"
            case .ignore: return "ignore"
            }
        }
    }

    static let system = """
    You sort one spoken request to an iPad voice assistant. The text comes from speech recognition: it may be English, Chinese or mixed, \
    with misheard or filler words; judge what the speaker most likely meant.
    First check how many things are asked for. One sentence often holds several ("leave full screen and then look up something", \
    "open an app, then play something in it", "pause it and go home"): two or more things are always task, even when the first one alone \
    would be a media, home or open line.
    Reply with exactly one line:
      media pause | media play | media next | media previous | media fullscreen | media exit_fullscreen | media skip_ad
          control of the video or music that is playing, and nothing else
      media volume_up | media volume_down | media volume_max | media mute
          the sound louder, quieter, as loud as it goes, or silent ("大点声", "小声一点", "静音"), in any app, with or without a video
    home            go to the iPad home screen, and nothing else. Also leaving, quitting or closing an app ("exit YouTube", "退出油管", \
    "把这个应用关掉"): naming an app or "this app" means home, never exit_fullscreen
      open APPNAME    only open an app (give its usual name), with nothing to do inside it
      screen          one simple thing done to what is on screen now: tap something, type, scroll, flip a switch, answer a question about it
      task            two or more things in one request, or anything needing several steps or finding something first: searching, finding or playing particular content, \
    going somewhere else in an app, filling in a form, setting a timer or a date
      ignore          not a request at all: a stray word, a hesitation, background noise
    A media line is only right when the request is about a video or music player. Words like next, previous or pause can also mean an \
    ordinary button (a form's Next, pausing a download): that is screen. If unsure between a media line and screen, answer screen.
    """

    static func parse(_ reply: String) -> Route {
        let line = reply.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: CharacterSet(charactersIn: " `\"'.")) ?? ""
        let low = line.lowercased()
        if low.hasPrefix("media ") {
            let c = String(low.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            return ["pause", "play", "next", "previous", "fullscreen", "exit_fullscreen", "skip_ad", "volume_up", "volume_down", "volume_max", "mute"].contains(c) ? .media(c) : .screen
        }
        if low == "home" { return .home }
        if low == "ignore" { return .ignore }
        if low == "task" { return .task }
        if low.hasPrefix("open ") { return .openApp(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)) }
        return .screen
    }

    /// A small fast model is enough for sorting; other endpoints use whatever model is configured.
    static func modelName(_ baseURL: String, _ configured: String) -> String { baseURL.contains("api.openai.com") ? "gpt-4o-mini" : configured }

    static func route(_ text: String, playerOnScreen: Bool, baseURL: String, model: String, apiKey: String) async throws -> Route {
        let user = "A video player is \(playerOnScreen ? "" : "not ")visible on screen.\nRequest: \(text)"
        return parse(try await ask(system: system, user: user, baseURL: baseURL, model: model, apiKey: apiKey))
    }

    /// One short text-only completion.
    static func ask(system: String, user: String, baseURL: String, model: String, apiKey: String) async throws -> String {
        guard let url = URL(string: baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/chat/completions") else { throw DeviceError.failed("bad base URL") }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: ["model": modelName(baseURL, model), "temperature": 0, "max_tokens": 20,
                                                                  "messages": [["role": "system", "content": system], ["role": "user", "content": user]]])
        let t = Date()
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let j = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let msg = ((j["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String else {
            throw DeviceError.failed("router HTTP \((resp as? HTTPURLResponse)?.statusCode ?? -1): \(String(data: data.prefix(200), encoding: .utf8) ?? "")")
        }
        Device.timing.append(String(format: "router %.2fs", Date().timeIntervalSince(t)))
        return msg
    }
}
