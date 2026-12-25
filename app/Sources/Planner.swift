import Foundation

/// The slow half of the loop, after MiniSkydive's act-then-reflect design (Apache-2.0): the screen model presses quickly,
/// and a reasoning model lays out the route for longer requests and checks the result when the quick one stops, repeats itself or gets stuck.
enum Planner {
    struct Verdict { let completed: Bool, shouldContinue: Bool, plan: String, message: String }

    static let system = """
    The sound is changed with the assistant's own `media volume_up / volume_down / volume_max / mute`, never through Control Center or Settings.
    A dark floating capsule labelled LISTENING or WORKING is this assistant itself, lying over the app: it is not part of the app and not the screen you are on. Never tap it.
    You plan and check the work of an assistant that operates an iPad for the user by tapping, typing and scrolling. \
    You see the request, the actions already run, the current screenshot and its controls. You do not act yourself.

    Reply with one JSON object and nothing else:
    {"task_completed": true|false, "should_continue": true|false, "next_action_plan": "...", "message": "..."}

    - task_completed: true only if the screenshot shows that EVERY part of the request is done. Do not take the assistant's word for it. \
    For a question, true once it can be answered from this screen; put the answer in message.
    - should_continue: false only if finished, or if nothing more can be done without the user (a permission, sign-in or payment prompt, \
    an app that is not installed, a request too unclear to act on).
    - next_action_plan: when continuing, short numbered steps from THIS screen to the goal, the first one naming a control that is on screen now.
    - message: a few words for the user, in the language of the request: the outcome, the answer, or what is blocking. Empty while continuing.

    The assistant can: open_app NAME (goes straight to any app from anywhere, so switch apps with it and never via the home screen), \
    press home, tap a control, type, press enter, scroll, scroll_to a name, set picker wheels and switches, and control a video player.

    How apps work, for planning:
    - What the request needs is often not on the current page. Get to it: close or collapse what is open (Back, Close, Done, Cancel, \
    Collapse, the X button), then go to the app's home page or tab, then use its Search or menu.
    - Opening an app that is already open changes nothing, so it never helps to go back to a starting page.
    - A search means: tap Search, type, press enter, then tap the matching result.
    - If the last attempts did nothing or went round in circles, do not repeat them: plan a different route.
    - Never plan sending messages, paying, deleting data or changing account settings unless the user asked for exactly that.
    """

    /// Endpoints other than OpenAI's use whatever model is configured.
    static func modelName(_ baseURL: String, _ configured: String) -> String { baseURL.contains("api.openai.com") ? "gpt-6.1-sol" : configured }

    static func parse(_ reply: String) -> Verdict? {
        guard let a = reply.firstIndex(of: "{"), let b = reply.lastIndex(of: "}"), a < b,
              let j = (try? JSONSerialization.jsonObject(with: Data(reply[a...b].utf8))) as? [String: Any],
              let done = j["task_completed"] as? Bool else { return nil }
        let plan = (j["next_action_plan"] as? String) ?? (j["next_action_plan"] as? [String])?.joined(separator: "\n") ?? ""
        return Verdict(completed: done, shouldContinue: j["should_continue"] as? Bool ?? !done, plan: plan, message: j["message"] as? String ?? "")
    }

    static func ask(user: String, jpeg: Data, baseURL: String, model: String, apiKey: String) async throws -> Verdict {
        guard let url = URL(string: baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/chat/completions") else { throw DeviceError.failed("bad base URL") }
        let messages: [[String: Any]] = [["role": "system", "content": system], ["role": "user", "content": [
            ["type": "text", "text": user], ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + jpeg.base64EncodedString()]]]]]
        let best = modelName(baseURL, model)
        // The reasoning model first; if this key or endpoint does not have it, the configured model still gives a second look.
        var bodies: [[String: Any]] = [["model": best, "messages": messages, "reasoning_effort": "low", "max_completion_tokens": 4000]]
        bodies.append(["model": model, "messages": messages, "max_tokens": 600, "temperature": 0])
        var last = "no reply"
        for body in bodies {
            var req = URLRequest(url: url, timeoutInterval: 30)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let t = Date()
            let (data, resp) = try await cancellable(req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? -1
            let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let msg = ((j?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String
            let u = j?["usage"] as? [String: Any]
            Device.timing.append(String(format: "planner %@ %.2fs HTTP %d in=%d out=%d", body["model"] as? String ?? "", Date().timeIntervalSince(t), status,
                                        u?["prompt_tokens"] as? Int ?? 0, u?["completion_tokens"] as? Int ?? 0))
            if status == 200, let v = msg.flatMap(parse) { return v }
            last = "planner HTTP \(status): " + String(String(data: data.prefix(200), encoding: .utf8) ?? "")
            if status == 401 || status == 429 { break }
        }
        throw DeviceError.failed(last)
    }

    /// A reasoning reply takes seconds: the stop button must not have to wait for it.
    static func cancellable(_ req: URLRequest) async throws -> (Data, URLResponse) {
        let call = Task { try await URLSession.shared.data(for: req) }
        let watch = Task {
            while !Task.isCancelled {
                if AgentLoop.cancelNow?.isSet == true { call.cancel(); return }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        defer { watch.cancel() }
        // Cancelling the run also drops a call that was started beside it.
        return try await withTaskCancellationHandler { try await call.value } onCancel: { call.cancel() }
    }
}
