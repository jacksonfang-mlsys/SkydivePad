import AVFoundation
import Speech

/// Keeps the app running while another app is in front, by playing silence.
final class KeepAlive {
    private let engine = AVAudioEngine(); private let player = AVAudioPlayerNode(); private var on = false
    func start() {
        guard !on else { return }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playback, options: [.mixWithOthers]); try s.setActive(true)
            let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
            engine.attach(player); engine.connect(player, to: engine.mainMixerNode, format: fmt)
            let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 44100)!; buf.frameLength = 44100
            try engine.start(); player.scheduleBuffer(buf, at: nil, options: .loops); player.play(); on = true
        } catch { print("keepalive failed: \(error)") }
    }
    func stop() { guard on else { return }; player.stop(); engine.stop(); engine.detach(player); on = false }
}

/// Continuous speech-to-text with end-of-utterance detection. Recording also keeps the app alive in the background.
final class Voice: NSObject, ObservableObject {
    @Published var listening = false
    @Published var partial = ""
    @Published var note = ""
    @Published var level: Float = 0      // microphone loudness 0...1, so the user can see it hears them
    var onCommand: ((String) -> Void)?
    var onStopWord: (() -> Void)?

    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var timer: Timer?
    private var lastText = ""
    private(set) var buffers = 0
    private(set) var peak: Float = 0
    @Published var diag = ""
    static let stopWords = ["stop", "cancel", "停止", "停下", "取消", "别动"]
    /// Set by the app while a task is running.
    var isBusy: () -> Bool = { false }
    /// Is this utterance a request to stop? Deliberately generous while a task runs: a short interjection then means "stop",
    /// and the recogniser often hears the English word "stop" as something else ("トフス", "斯多普", "Sttop").
    static func meansStop(_ text: String, busy: Bool) -> Bool {
        let low = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " 。.,，!！?？、\n"))
        if low.isEmpty { return false }
        let words = ["stop", "stopp", "sttop", "cancel", "abort", "halt", "wait", "hold on", "never mind", "nevermind", "enough",
                     "停", "停止", "停下", "停一下", "停下来", "取消", "别动", "别点了", "不要了", "算了", "等一下", "等等", "够了", "暂停", "不对", "错了",
                     "ストップ", "スト", "トフス", "스톱"]
        // With nothing running there is nothing to stop, and "暂停" is then meant for the video.
        if !busy && low == "暂停" { return false }
        if words.contains(low) { return true }
        // Idle: only the bare word stops. "停止秒表" or "取消计时器" are commands.
        guard busy else { return false }
        if ["stop", "停止", "停下", "停下来", "取消", "暂停", "ストップ"].contains(where: { low.hasSuffix($0) || low.hasPrefix($0) }) && low.count <= 5 { return true }
        // Kana or hangul from a Chinese/English speaker is a misheard short word, mid-task that means stop.
        // Other short pieces do not: people pause mid-sentence, and the next instruction often starts with two or three characters.
        return low.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value) })
    }

    func start(locale: String) {
        if Settings.asrMode != "apple" {   // local model or custom endpoint: only the microphone is needed
            AVAudioApplication.requestRecordPermission { mic in
                DispatchQueue.main.async { if mic { self.begin(locale: locale) } else { self.note = "Microphone permission was not granted." } }
            }
            return
        }
        SFSpeechRecognizer.requestAuthorization { st in
            AVAudioApplication.requestRecordPermission { mic in
                DispatchQueue.main.async {
                    guard st == .authorized, mic else { self.note = "Microphone or speech permission was not granted."; return }
                    self.begin(locale: locale)
                }
            }
        }
    }

    private var lastLocale = "en-US", watching = false, restarts = 0
    /// The microphone goes silent (all-zero samples) when the audio route or session is reconfigured underneath the engine,
    /// for example when Picture in Picture starts. Rebuild the tap when that happens.
    private func watch() {
        guard !watching else { return }; watching = true
        let nc = NotificationCenter.default
        let again: (Notification) -> Void = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                guard let self, self.listening else { return }
                self.restarts += 1; self.diag = "mic restarted \(self.restarts)x"
                self.engine.inputNode.removeTap(onBus: 0); self.engine.stop(); self.engine.reset()
                self.begin(locale: self.lastLocale)
            }
        }
        nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main, using: again)
        nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main, using: again)
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { n in
            if (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.ended.rawValue { again(n) }
        }
    }
    private var zeroRun = 0
    private var recent: [Float] = []
    private var utterance: [Float] = []
    private var liveTick = 0
    var echoNote = ""
    private var pending = ""
    private var flush: DispatchWorkItem?
    private var rawPeak: Float = 0
    var rawInfo = ""

    private func begin(locale: String) {
        lastLocale = locale; watch()
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker])
            try s.setActive(true)
            if let builtIn = s.availableInputs?.first(where: { $0.portType == .builtInMic }) { try? s.setPreferredInput(builtIn) }
            let input = engine.inputNode
            input.removeTap(onBus: 0)
            // Echo cancellation: take the iPad's own speaker output (a video, music) out of the microphone signal,
            // so playback neither drowns the user's voice nor gets heard as a command.
            if !engine.isRunning {
                do {
                    try input.setVoiceProcessingEnabled(true)
                    input.isVoiceProcessingAGCEnabled = true
                    // Voice processing turns other apps' audio down by default; keep that to the minimum.
                    input.voiceProcessingOtherAudioDuckingConfiguration = AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
                    echoNote = "echo cancel on"
                } catch { echoNote = "echo cancel unavailable: \(error.localizedDescription)" }
            }
            if Settings.asrMode == "local" {
                let dir = Bundle.main.resourcePath! + "/Models"
                let lang = "auto"   // SenseVoice detects Chinese / English itself, so mixed speech works
                guard SDSpeech.load(fromDirectory: dir, language: lang) else { note = "The on-device speech model is missing from this build."; return }
                SDSpeech.reset()
                let inFmt = input.outputFormat(forBus: 0)
                let outFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
                guard let conv = AVAudioConverter(from: inFmt, to: outFmt) else { note = "Could not convert microphone audio."; return }
                input.installTap(onBus: 0, bufferSize: 4096, format: inFmt) { [weak self] buf, _ in self?.local(buf, conv: conv, outFmt: outFmt) }
                engine.prepare(); try engine.start()
                listening = true; note = "SenseVoice-Small · on this iPad"
                return
            }
            recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale))
            guard let recognizer, recognizer.isAvailable else { note = "Speech recognition is not available for \(locale)."; return }
            if Settings.asrMode == "remote" {
                let rate = input.outputFormat(forBus: 0).sampleRate
                input.installTap(onBus: 0, bufferSize: 2048, format: input.outputFormat(forBus: 0)) { [weak self] buf, _ in self?.vad(buf, rate: rate) }
                engine.prepare(); try engine.start()
                listening = true; note = "custom speech endpoint · \(Settings.asrModel)"
                return
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { [weak self] buf, _ in
                guard let self else { return }
                self.buffers += 1
                if let ch = buf.floatChannelData?[0] { var m: Float = 0; for i in 0..<Int(buf.frameLength) { m = max(m, abs(ch[i])) }; self.peak = max(self.peak, m) }
                self.request?.append(buf)
            }
            engine.prepare(); try engine.start()
            diag = "route in=\(s.currentRoute.inputs.map { $0.portType.rawValue }) out=\(s.currentRoute.outputs.map { $0.portType.rawValue }) sr=\(input.outputFormat(forBus: 0).sampleRate)"
            listening = true; note = recognizer.supportsOnDeviceRecognition ? "on-device recognition" : "server recognition"
            newUtterance()
        } catch { note = "Could not start listening: \(error.localizedDescription)" }
    }

    private func newUtterance() {
        task?.cancel(); request?.endAudio()
        guard listening, let recognizer else { return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        request = req; lastText = ""; partial = ""
        task = recognizer.recognitionTask(with: req) { [weak self] res, err in
            DispatchQueue.main.async {
                guard let self, self.request === req else { return }
                if let res {
                    let text = res.bestTranscription.formattedString
                    self.partial = text; self.lastText = text
                    let low = text.lowercased()
                    if Voice.stopWords.contains(where: { low.hasSuffix($0) || low == $0 }) { self.onStopWord?() }
                    self.timer?.invalidate()
                    self.timer = Timer.scheduledTimer(withTimeInterval: 1.1, repeats: false) { [weak self] _ in self?.finish() }
                    if res.isFinal { self.finish() }
                } else if let err {
                    self.diag = "recognition error: \(err.localizedDescription)"
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if self.request === req { self.newUtterance() } }
                }
            }
        }
    }

    private func finish() {
        timer?.invalidate()
        let text = lastText.trimmingCharacters(in: .whitespacesAndNewlines)
        lastText = ""
        newUtterance()
        let low = text.lowercased()
        if !text.isEmpty, !Voice.stopWords.contains(where: { low == $0 }) { onCommand?(text) }
    }

    func stop() {
        listening = false; timer?.invalidate(); task?.cancel(); request?.endAudio(); request = nil
        engine.inputNode.removeTap(onBus: 0); engine.stop(); partial = ""
    }

    // MARK: on-device model (Silero VAD + SenseVoice)
    private let asrQueue = DispatchQueue(label: "skydivepad.asr")
    private var wasSpeaking = false
    private func local(_ buf: AVAudioPCMBuffer, conv: AVAudioConverter, outFmt: AVAudioFormat) {
        if let r = buf.floatChannelData?[0] { var m: Float = 0; for i in 0..<Int(buf.frameLength) { m = max(m, abs(r[i])) }; rawPeak = m }
        rawInfo = "raw peak=\(rawPeak) fmt=\(buf.format.sampleRate)/\(buf.format.channelCount)ch frames=\(buf.frameLength)"
        let cap = AVAudioFrameCount(Double(buf.frameLength) * 16000 / buf.format.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: cap) else { return }
        var fed = false; var err: NSError?
        conv.convert(to: out, error: &err) { _, st in if fed { st.pointee = .noDataNow; return nil }; fed = true; st.pointee = .haveData; return buf }
        guard err == nil, out.frameLength > 0, let ch = out.floatChannelData?[0] else { return }
        let samples = Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
        buffers += 1
        var sum: Float = 0; for v in samples { sum += v * v }
        let lv = min(1, (sum / Float(samples.count)).squareRoot() * 12)
        if buffers % 2 == 0 { DispatchQueue.main.async { self.level = lv } }
        zeroRun = sum == 0 ? zeroRun + 1 : 0
        if zeroRun == 25 {   // about 2.5 s of exact silence: the input is dead, not quiet
            zeroRun = 0
            DispatchQueue.main.async {
                guard self.listening else { return }
                self.restarts += 1; self.diag = "mic silent, restarted \(self.restarts)x"
                self.engine.inputNode.removeTap(onBus: 0); self.engine.stop(); self.engine.reset()
                self.begin(locale: self.lastLocale)
            }
        }
        asrQueue.async { [weak self] in
            guard let self else { return }
            var speaking: ObjCBool = false
            let texts = samples.withUnsafeBufferPointer { SDSpeech.feed($0.baseAddress!, count: Int32($0.count), speaking: &speaking) }
            let sp = speaking.boolValue
            // Live caption: the model is not a streaming one, but it is fast, so while the user is still talking
            // re-read what has been said so far a few times a second and show that.
            var live: String?
            self.recent.append(contentsOf: samples)
            if sp {
                if self.utterance.isEmpty { self.utterance = Array(self.recent.suffix(16000 * 6 / 10)) } else { self.utterance.append(contentsOf: samples) }
                if self.utterance.count > 16000 * 15 { self.utterance.removeFirst(self.utterance.count - 16000 * 15) }
                self.liveTick += 1
                if self.liveTick % 4 == 0, self.utterance.count > 16000 * 5 / 10 {
                    live = self.utterance.withUnsafeBufferPointer { SDSpeech.transcribe($0.baseAddress!, count: Int32($0.count)) }
                }
            } else { self.utterance.removeAll(keepingCapacity: true); self.liveTick = 0 }
            if self.recent.count > 16000 { self.recent.removeFirst(self.recent.count - 16000) }
            DispatchQueue.main.async {
                guard self.listening else { return }
                if sp != self.wasSpeaking { self.wasSpeaking = sp; if sp { self.partial = self.pending.isEmpty ? "…" : self.pending + "…" } }
                if sp, let live, !live.isEmpty, self.isBusy(), Voice.meansStop(live, busy: true), live.count <= 6 { self.onStopWord?() }   // act on "stop" before the sentence even ends
                if sp, let live, !live.isEmpty { self.partial = (self.pending.isEmpty ? "" : self.pending + "，") + live.trimmingCharacters(in: CharacterSet(charactersIn: " 。.,，\n")) + "…" }
                if sp { self.flush?.cancel(); self.flush = nil }
                for raw in texts {
                    let text = raw.trimmingCharacters(in: CharacterSet(charactersIn: " 。.,，!！?？\n"))
                    guard !text.isEmpty else { continue }
                    let low = text.lowercased()
                    if Voice.meansStop(text, busy: self.isBusy()) { self.pending = ""; self.flush?.cancel(); self.flush = nil; self.partial = text; self.onStopWord?(); continue }
                    // Speech in a script the user does not speak (kana, hangul) is noise or a mishearing: do not run it as a command.
                    if low.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value) }) { continue }
                    // People pause mid-sentence. Join the pieces and send the command only after a real gap.
                    self.pending += (self.pending.isEmpty ? "" : "，") + text
                    self.partial = self.pending
                }
                if !sp, !self.pending.isEmpty, self.flush == nil {
                    let w = DispatchWorkItem { [weak self] in
                        guard let self else { return }
                        let t = self.pending; self.pending = ""; self.flush = nil
                        if !t.isEmpty { self.onCommand?(t) }
                    }
                    self.flush = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: w)
                }
            }
        }
    }

    // MARK: remote recognition (energy-based utterance detection, then one upload per utterance)
    private var seg: [Float] = []; private var speechFrames = 0; private var silentFrames = 0; private var inSpeech = false
    private func vad(_ buf: AVAudioPCMBuffer, rate: Double) {
        guard let ch = buf.floatChannelData?[0] else { return }
        let n = Int(buf.frameLength); buffers += 1
        var sum: Float = 0; for i in 0..<n { sum += ch[i] * ch[i]; peak = max(peak, abs(ch[i])) }
        let loud = (sum / Float(max(n, 1))).squareRoot() > 0.012
        if loud { if !inSpeech { inSpeech = true; DispatchQueue.main.async { self.partial = "…" } }; speechFrames += n; silentFrames = 0 }
        else if inSpeech { silentFrames += n }
        if inSpeech { seg.append(contentsOf: UnsafeBufferPointer(start: ch, count: n)) }
        let tooLong = Double(seg.count) > rate * 12
        if inSpeech, Double(silentFrames) > rate * 0.7 || tooLong {
            let clip = seg, spoken = Double(speechFrames) / rate
            seg = []; speechFrames = 0; silentFrames = 0; inSpeech = false
            if spoken > 0.25 { Task { await self.transcribe(clip, rate: rate) } } else { DispatchQueue.main.async { self.partial = "" } }
        }
    }
    static func wav(_ x: [Float], rate: Double) -> Data {
        var d = Data(); let n = UInt32(x.count * 2)
        func le<T: FixedWidthInteger>(_ v: T) { var v = v.littleEndian; withUnsafeBytes(of: &v) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); le(36 + n); d.append(contentsOf: Array("WAVEfmt ".utf8)); le(UInt32(16)); le(UInt16(1)); le(UInt16(1))
        le(UInt32(rate)); le(UInt32(rate) * 2); le(UInt16(2)); le(UInt16(16)); d.append(contentsOf: Array("data".utf8)); le(n)
        for v in x { le(Int16(max(-1, min(1, v)) * 32767)) }
        return d
    }
    /// One clip to an OpenAI-compatible transcription endpoint. Returns the text or throws.
    static func transcribeRemote(wav: Data, language: String?) async throws -> String {
        guard let url = URL(string: Settings.asrURL) else { throw DeviceError.failed("bad speech endpoint URL") }
        let key = Settings.asrKey.isEmpty ? Settings.apiKey : Settings.asrKey
        let b = "sdp-" + UUID().uuidString
        var body = Data()
        func field(_ n: String, _ v: String) { body.append("--\(b)\r\nContent-Disposition: form-data; name=\"\(n)\"\r\n\r\n\(v)\r\n".data(using: .utf8)!) }
        field("model", Settings.asrModel)
        if let language { field("language", language) }
        body.append("--\(b)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"clip.wav\"\r\nContent-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(wav); body.append("\r\n--\(b)--\r\n".data(using: .utf8)!)
        var req = URLRequest(url: url, timeoutInterval: 30); req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(b)", forHTTPHeaderField: "Content-Type")
        if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        req.httpBody = body
        let (d, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard code == 200, let j = try JSONSerialization.jsonObject(with: d) as? [String: Any], let t = j["text"] as? String else {
            throw DeviceError.failed("speech endpoint HTTP \(code): \(String(data: d.prefix(200), encoding: .utf8) ?? "")")
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private func transcribe(_ clip: [Float], rate: Double) async {
        do {
            let text = try await Voice.transcribeRemote(wav: Voice.wav(clip, rate: rate), language: nil)
            await MainActor.run {
                self.partial = text
                let low = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!?。！"))
                if Voice.stopWords.contains(low) { self.onStopWord?() } else if !low.isEmpty { self.onCommand?(text) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if self.partial == text { self.partial = "" } }
            }
        } catch { await MainActor.run { self.diag = error.localizedDescription; self.note = error.localizedDescription; self.partial = "" } }
    }
}
