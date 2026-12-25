import UserNotifications
import SwiftUI
import Combine

@main
struct SkydivePadApp: App {
    @StateObject private var model = AppModel()
    var body: some Scene { WindowGroup { MainView().environmentObject(model) } }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var lines: [String] = []
    @Published var engineReady = false
    @Published var engineNote = "Starting…"
    @Published var running = false
    let voice = Voice()
    let overlay = Overlay()
    @Published var state = OverlayState()
    private var bag = Set<AnyCancellable>()
    private var phase: OverlayState.Phase = .idle, command = "", detail = ""
    func refreshOverlay() {
        var st = OverlayState()
        let live = voice.partial
        if running { st.phase = phase; st.caption = command; st.detail = detail }
        else if voice.listening { st.phase = live.isEmpty && (phase == .done || phase == .failed) ? phase : .listening; st.caption = live.isEmpty ? command : live; st.detail = live.isEmpty ? detail : "" }
        else { st.phase = .idle; st.caption = command; st.detail = detail.isEmpty ? L("Listening is paused", "监听已暂停") : detail }
        st.level = voice.listening ? (voice.level * 9).rounded(.up) / 9 : 0
        overlay.update(st)
        if st != state { state = st }
    }
    func setListening(_ on: Bool) {
        if on { keepAlive.stop(); voice.start(locale: UserDefaults.standard.string(forKey: "voiceLocale") ?? "en-US") }
        else { voice.stop(); keepAlive.start() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.refreshOverlay(); self.overlay.refreshControls() }
    }
    let keepAlive = KeepAlive()
    let cancel = CancelFlag()
    private let speaker = AVSpeechSynthesizerBox()

    init() {
        voice.onCommand = { [weak self] text in Task { @MainActor in
            guard let cmd = Settings.stripWake(text) else { self?.log("… heard \"\(text)\" (no wake word, ignored)"); return }
            self?.submit(cmd, spoken: true)
        } }
        voice.onStopWord = { [weak self] in Task { @MainActor in self?.stop() } }
        voice.isBusy = { [weak self] in self?.busyFlag.isSet ?? false }
        voice.$partial.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refreshOverlay() }.store(in: &bag)
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            let a = AVAudioSession.sharedInstance()
            let t = "\(Date()) listening=\(self.voice.listening) buffers=\(self.voice.buffers) level=\(self.voice.level) note=\(self.voice.note) diag=\(self.voice.diag) \(self.voice.echoNote) \(self.voice.rawInfo) pip=\(self.overlay.active) muted=\(AVAudioApplication.shared.isInputMuted) perm=\(AVAudioApplication.shared.recordPermission.rawValue) avail=\(a.isInputAvailable) gain=\(a.inputGain) mode=\(a.mode.rawValue) sr=\(a.sampleRate) ds=\(a.inputDataSource?.dataSourceName ?? "-") state=\(UIApplication.shared.applicationState.rawValue) cat=\(a.category.rawValue) in=\(a.currentRoute.inputs.map { $0.portType.rawValue }) other=\(a.isOtherAudioPlaying)"
            try? t.write(to: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("voice.txt"), atomically: true, encoding: .utf8)
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.overlay.restoreIfWanted() }
        }
        voice.$level.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refreshOverlay() }.store(in: &bag)
        voice.$listening.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refreshOverlay() }.store(in: &bag)
        overlay.isListening = { [weak self] in self?.voice.listening ?? false }
        // The play/pause button on the floating bar: pause = stop the current run, or pause listening when idle.
        overlay.onToggle = { [weak self] play in Task { @MainActor in
            guard let self else { return }
            if !play, self.running { self.stop() } else { self.setListening(play) }
        } }
        Task { await startEngine() }
    }

    func log(_ s: String) {
        lines.append(s); if lines.count > 300 { lines.removeFirst(lines.count - 300) }
        // Keep the log on disk too, so a failed spoken command can be diagnosed afterwards. Holds command text and action results only.
        let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("log.txt")
        let line = Data("\(Date()) \(s)\n".utf8)
        if let h = try? FileHandle(forWritingTo: u) { h.seekToEndOfFile(); h.write(line); try? h.close() } else { try? line.write(to: u) }
    }

    func startEngine() async {
        engineNote = "Connecting to the automation service…"
        let (ok, note) = await Task.detached { Device.start() }.value
        engineReady = ok
        try? "\(Date()) ok=\(ok)\n\(note)".write(to: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("engine.txt"), atomically: true, encoding: .utf8)
        engineNote = ok ? "Ready 已就绪" : "Not ready 未就绪"
        if !ok { log(note) }
        keepAlive.start()
        let env = ProcessInfo.processInfo.environment
        if env["SKYDIVE_SYNTH"] == "daemon" { SDEngine.setDaemonSynth(true) }
        if let v = env["SKYDIVE_IMPLICIT"], let d = Double(v) { SDEngine.setImplicitInterval(d) }
        try? "after keepalive, script=\(env["SKYDIVE_SCRIPT"] ?? "nil") ok=\(ok)".write(to: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("engine2.txt"), atomically: true, encoding: .utf8)
        if let sc = env["SKYDIVE_SCRIPT"], ok { await AutoTest.script(sc, model: self) }
        if let url = env["SKYDIVE_AUTOTEST"], ok { await AutoTest.run(url: url, model: self) }
    }

    func submit(_ text: String, spoken: Bool = false) {
        var words = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").map(String.init)
        // The recogniser sometimes doubles the first word ("Open open FaceTime").
        while words.count > 1, words[0].lowercased() == words[1].lowercased() { words.removeFirst() }
        let t = words.joined(separator: " ")
        guard !t.isEmpty else { return }
        guard engineReady else { log("⚠︎ engine not ready"); return }
        guard !running else {
            // Do not drop what the user said while a task is running: run it next, in order.
            if waiting.count < 3 { waiting.append((t, spoken)); log("… queued \"\(t)\" (runs after the current task)") } else { log("… queue full, dropped \"\(t)\"") }
            return
        }
        running = true; cancel.reset(); busyFlag.set(); AgentLoop.cancelNow = cancel
        log("\(spoken ? "🎙" : "⌨︎") \(t)")
        command = t; detail = ""; phase = .thinking; refreshOverlay()
        banner("🎙 " + t, id: "heard")
        let brain = Settings.brain
        Task {
            let r = await Task.detached { [cancel] in
                await AgentLoop.run(intent: t, brain: brain, cancel: cancel, onStep: { s in Task { @MainActor in self.log("  " + s); self.phase = .acting; self.detail = s; self.refreshOverlay() } })
            }.value
            self.running = false; self.busyFlag.reset()
            self.phase = r.ok ? .done : .failed
            self.detail = r.ok ? (r.message.isEmpty || r.message == "ok" ? "Done" : r.message) : (r.stopped ? "Stopped" : (r.message.isEmpty ? "That did not work" : r.message))
            self.refreshOverlay()
            self.log(r.ok ? "✓ done in \(String(format: "%.1f", r.totalSeconds))s" : "✗ \(r.message)")
            self.banner((r.ok ? "✓ " : "✗ ") + self.detail, id: "result")
            if r.stopped { self.waiting.removeAll() }
            else if !self.waiting.isEmpty { let n = self.waiting.removeFirst(); self.submit(n.0, spoken: n.1) }
        }
    }

    private var waiting: [(String, Bool)] = []
    let busyFlag = CancelFlag()   // readable from the audio thread
    func stop() {
        waiting.removeAll()
        guard running, !cancel.isSet else { return }
        cancel.set(); AgentLoop.cancelNow = cancel; log("■ stop requested")
        phase = .failed; detail = L("Stopping…", "正在停止…"); refreshOverlay()
    }

    /// "Save & Start": listen and float the bar, like MiniSkydive's "Save & Launch Floating Capsule".
    /// When another app's video has taken the floating bar away, say what was heard and what happened with a short banner instead.
    func banner(_ text: String, id: String) {
        guard voice.listening, !overlay.active, UIApplication.shared.applicationState != .active else { return }
        let c = UNMutableNotificationContent(); c.title = "SkydivePad"; c.body = String(text.prefix(120)); c.interruptionLevel = .active
        let nc = UNUserNotificationCenter.current()
        nc.removeDeliveredNotifications(withIdentifiers: ["heard", "result"])
        nc.add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { nc.removeDeliveredNotifications(withIdentifiers: [id]) }
    }
    func launch() { UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }; overlay.show(); DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self.setListening(true) } }
    func shutdown() { stop(); setListening(false); overlay.hide() }
}

import AVFoundation
final class AVSpeechSynthesizerBox { private let s = AVSpeechSynthesizer(); func say(_ t: String) { s.speak(AVSpeechUtterance(string: t)) } }

