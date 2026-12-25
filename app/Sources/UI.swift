import SwiftUI
import AVFoundation
import Speech

/// English unless the user switched to Chinese.
func L(_ en: String, _ zh: String) -> String {
    let pick = UserDefaults.standard.string(forKey: "uiLang") ?? "en"
    return pick == "zh" ? zh : en
}

extension View {
    /// Liquid Glass on iPadOS 26 and later, a material on older systems.
    @ViewBuilder func glass(_ radius: CGFloat = 26, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            let g: Glass = tint.map { Glass.regular.tint($0) } ?? .regular
            self.glassEffect(interactive ? g.interactive() : g, in: .rect(cornerRadius: radius))
        } else {
            self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(.white.opacity(0.18)))
        }
    }
}

/// Colours for the two appearances. The interface is ink on paper or light on graphite; colour is kept for the orb.
struct Theme {
    let dark: Bool
    var bg: Color { dark ? Color(red: 0.035, green: 0.037, blue: 0.045) : Color(red: 0.957, green: 0.949, blue: 0.933) }
    var text: Color { dark ? .white : Color(red: 0.07, green: 0.07, blue: 0.09) }
    var dim: Color { text.opacity(dark ? 0.58 : 0.60) }
    var faint: Color { text.opacity(dark ? 0.34 : 0.38) }
    var line: Color { text.opacity(dark ? 0.11 : 0.09) }
    var surface: Color { dark ? Color.white.opacity(0.045) : Color.white.opacity(0.62) }
    var well: Color { dark ? Color.black.opacity(0.30) : Color.black.opacity(0.045) }
    var good: Color { dark ? Color(red: 0.45, green: 0.93, blue: 0.72) : Color(red: 0.05, green: 0.55, blue: 0.38) }
    var warn: Color { dark ? Color(red: 1.0, green: 0.72, blue: 0.35) : Color(red: 0.80, green: 0.45, blue: 0.05) }
    var bad: Color { dark ? Color(red: 1.0, green: 0.50, blue: 0.50) : Color(red: 0.78, green: 0.16, blue: 0.20) }
    /// The orb's aurora: violet, blue, mint.
    static let aurora: [Color] = [Color(red: 0.62, green: 0.48, blue: 1.0), Color(red: 0.30, green: 0.62, blue: 1.0), Color(red: 0.35, green: 0.92, blue: 0.80)]
}
private struct ThemeKey: EnvironmentKey { static let defaultValue = Theme(dark: true) }
extension EnvironmentValues { var theme: Theme { get { self[ThemeKey.self] } set { self[ThemeKey.self] = newValue } } }

/// A slow, quiet field of light behind everything, so the glass has something moving to refract.
struct Backdrop: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.theme) private var th
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let w = { (k: Double, p: Double) in Float(sin(t * k + p)) }
            let c: (Double) -> Color = { v in th.dark ? Color(red: v * 0.95, green: v * 0.97, blue: v * 1.12) : Color(red: 1 - v * 0.55, green: 1 - v * 0.62, blue: 1 - v * 0.75) }
            ZStack {
                th.bg
                MeshGradient(width: 3, height: 3,
                             points: [[0, 0], [0.5 + 0.10 * w(0.21, 0), 0], [1, 0],
                                      [0, 0.5 + 0.12 * w(0.17, 1)], [0.5 + 0.20 * w(0.13, 2), 0.5 + 0.20 * w(0.19, 4)], [1, 0.5 + 0.12 * w(0.23, 3)],
                                      [0, 1], [0.5 + 0.10 * w(0.15, 5), 1], [1, 1]],
                             colors: [c(0.02), c(0.07), c(0.03), c(0.09), c(0.16), c(0.05), c(0.01), c(0.08), c(0.03)])
                ForEach(0..<3, id: \.self) { i in
                    let k = Double(i)
                    Circle().fill(RadialGradient(colors: [Theme.aurora[i].opacity(th.dark ? 0.16 : 0.20), .clear], center: .center, startRadius: 0, endRadius: 300))
                        .frame(width: 600, height: 600)
                        .offset(x: 300 * cos(t * (0.07 + 0.02 * k) + k * 2.1), y: 240 * sin(t * (0.06 + 0.015 * k) + k * 1.3))
                        .blendMode(th.dark ? .screen : .multiply)
                }
            }
        }.ignoresSafeArea()
    }
}

/// The centrepiece: a glass sphere that breathes, rings that follow the microphone, and a rim of moving light while it works.
struct Orb: View {
    let state: OverlayState; let on: Bool; var size: CGFloat = 150
    @Environment(\.theme) private var th
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let busy = state.phase == .thinking || state.phase == .acting
            let lv = CGFloat(min(1, max(0, state.level)))
            let breath = 1 + (on ? 0.025 : 0.012) * sin(t * (busy ? 5.5 : 1.6))
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    let k = CGFloat(i)
                    Circle().stroke(th.text.opacity((on ? 0.16 : 0.07) - 0.04 * Double(i)), lineWidth: 1)
                        .frame(width: size * (1.28 + 0.30 * k) + lv * 46 * (k + 1), height: size * (1.28 + 0.30 * k) + lv * 46 * (k + 1))
                        .scaleEffect(1 + 0.012 * sin(t * 1.3 + Double(i)))
                }
                Circle().strokeBorder(AngularGradient(colors: Theme.aurora + [th.text.opacity(0.05), Theme.aurora[0]], center: .center, angle: .degrees(t * (busy ? 150 : on ? 38 : 12))), lineWidth: busy ? 3 : 2)
                    .frame(width: size * 1.12, height: size * 1.12).blur(radius: busy ? 2.5 : 0.6).opacity(on ? 1 : 0.45)
                Circle().fill(AngularGradient(colors: Theme.aurora + [Theme.aurora[0]], center: .center, angle: .degrees(-t * 22)))
                    .frame(width: size, height: size).blur(radius: 18).opacity(on ? 0.95 : 0.35)
                Circle().fill(RadialGradient(colors: [.white.opacity(0.95), .white.opacity(0.18), .clear], center: .init(x: 0.34, y: 0.27), startRadius: 1, endRadius: size * 0.62))
                    .frame(width: size, height: size).blendMode(.plusLighter)
                Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.8), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 1).frame(width: size, height: size)
            }
            .scaleEffect(breath)
            .shadow(color: Theme.aurora[1].opacity(on ? 0.45 : 0.12), radius: 46, y: 18)
            .frame(width: size * 2.1, height: size * 1.9)
        }
    }
}

struct Panel<Content: View>: View {
    let title: String; var trailing: String = ""; @Binding var open: Bool; @ViewBuilder var content: Content
    @Environment(\.theme) private var th
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.snappy(duration: 0.28)) { open.toggle() } } label: {
                HStack(spacing: 10) {
                    Text(title.uppercased()).font(.system(size: 12, weight: .semibold)).tracking(1.6).foregroundStyle(th.dim)
                    Spacer()
                    if !trailing.isEmpty { Text(trailing).font(.system(size: 13)).foregroundStyle(th.faint).lineLimit(1) }
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(th.faint).rotationEffect(.degrees(open ? 180 : 0))
                }.padding(.horizontal, 20).padding(.vertical, 17).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: 14) { content }.padding(.horizontal, 20).padding(.bottom, 20)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(th.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .glass(24)
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(th.line))
    }
}

struct StatusDot: View {
    let ok: Bool; var onText = L("Ready", "就绪"); var offText = L("Needed", "未就绪")
    @Environment(\.theme) private var th
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(ok ? th.good : th.warn).frame(width: 7, height: 7).shadow(color: (ok ? th.good : th.warn).opacity(0.8), radius: 4)
            Text(ok ? onText : offText).font(.system(size: 12, weight: .medium)).foregroundStyle(ok ? th.dim : th.warn)
        }
    }
}

struct PermissionRow: View {
    let title: String, desc: String, ok: Bool; var action: String? = nil; var run: () -> Void = {}
    @Environment(\.theme) private var th
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(th.text)
                Text(desc).font(.system(size: 12)).foregroundStyle(th.faint).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            StatusDot(ok: ok)
            if let action, !ok {
                Button(action, action: run).font(.system(size: 13, weight: .semibold)).foregroundStyle(th.text)
                    .padding(.horizontal, 12).padding(.vertical, 7).background(th.well, in: Capsule()).overlay(Capsule().strokeBorder(th.line))
            }
        }
    }
}

struct Field: View {
    let label: String, hint: String; @Binding var text: String; var secret = false
    @Environment(\.theme) private var th
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(th.dim)
            HStack {
                Group { if secret { SecureField(hint, text: $text) } else { TextField(hint, text: $text) } }
                    .textInputAutocapitalization(.never).autocorrectionDisabled().foregroundStyle(th.text).font(.system(size: 15))
                Button(L("Paste", "粘贴")) { if let s = UIPasteboard.general.string { text = s.trimmingCharacters(in: .whitespacesAndNewlines) } }
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(th.dim)
            }.padding(.horizontal, 14).padding(.vertical, 11)
             .background(th.well, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
             .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(th.line))
        }
    }
}

/// A row of choices drawn as one pill with a sliding highlight.
struct Choice: View {
    let options: [(String, String)]; @Binding var value: String
    @Environment(\.theme) private var th
    @Namespace private var ns
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { o in
                Text(o.1).font(.system(size: 13, weight: value == o.0 ? .semibold : .regular)).foregroundStyle(value == o.0 ? th.text : th.dim)
                    .padding(.horizontal, 12).padding(.vertical, 7).frame(maxWidth: .infinity)
                    .background { if value == o.0 { Capsule().fill(th.dark ? Color.white.opacity(0.14) : Color.white).shadow(color: .black.opacity(th.dark ? 0 : 0.10), radius: 4, y: 1).matchedGeometryEffect(id: "sel", in: ns) } }
                    .contentShape(Capsule()).onTapGesture { withAnimation(.snappy(duration: 0.25)) { value = o.0 } }
                    .accessibilityAddTraits(.isButton)
            }
        }.padding(3).background(th.well, in: Capsule()).overlay(Capsule().strokeBorder(th.line))
    }
}

struct MainView: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var listening = false
    @State private var floating = false
    @State private var micOK = AVAudioApplication.shared.recordPermission == .granted
    @State private var speechOK = SFSpeechRecognizer.authorizationStatus() == .authorized
    @State private var useModel = Settings.useModel
    @State private var baseURL = Settings.baseURL
    @State private var modelName = Settings.model
    @State private var apiKey = Settings.apiKey
    @State private var asrMode = Settings.asrMode
    @State private var asrURL = Settings.asrURL
    @State private var asrModel = Settings.asrModel
    @State private var asrKey = Settings.asrKey
    @State private var locale = Settings.voiceLocale
    @State private var wakeWord = Settings.wakeWord
    @State private var openAccess = false
    @State private var openModel = false
    @State private var openSpeech = false
    @State private var openLog = true
    @State private var openLook = false
    @AppStorage("uiLang") private var uiLang = "en"
    @AppStorage("appearance") private var appearance = "system"

    private var th: Theme { Theme(dark: appearance == "dark" || (appearance == "system" && scheme == .dark)) }
    private var on: Bool { listening || m.running }

    var body: some View {
        GeometryReader { geo in
            if geo.size.width < 600 { CompactBar(m: m).environment(\.theme, Theme(dark: true)) } else { full.environment(\.theme, th) }
        }
        .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
        .onAppear {
            for case let sc as UIWindowScene in UIApplication.shared.connectedScenes { sc.sizeRestrictions?.minimumSize = CGSize(width: 280, height: 84) }
        }
    }

    var full: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(spacing: 14) {
                    topBar
                    hero.padding(.top, 6)
                    startButton.padding(.bottom, 10)
                    Panel(title: L("Activity", "运行记录"), trailing: m.lines.isEmpty ? "" : "\(m.lines.filter { $0.hasPrefix("🎙") }.count)", open: $openLog) { logBody }
                    Panel(title: L("Access", "系统权限"), trailing: m.engineReady && micOK ? L("All set", "已就绪") : L("Action needed", "需要处理"), open: $openAccess) { accessBody }
                    Panel(title: L("Model", "模型"), trailing: useModel ? modelName : L("Built-in rules", "内置规则"), open: $openModel) { modelBody }
                    Panel(title: L("Speech", "语音"), trailing: asrMode == "local" ? L("On this iPad", "本机识别") : asrMode == "apple" ? "Apple" : L("Custom", "自定义"), open: $openSpeech) { speechBody }
                    Panel(title: L("Appearance", "外观"), trailing: appearance == "system" ? L("Automatic", "跟随系统") : appearance == "dark" ? L("Dark", "夜间") : L("Light", "白天"), open: $openLook) { lookBody }
                    Text("SkydivePad 0.1").font(.system(size: 11)).foregroundStyle(th.faint).padding(.top, 10)
                }.frame(maxWidth: 640).padding(.horizontal, 24).padding(.vertical, 22).frame(maxWidth: .infinity)
            }.scrollDismissesKeyboard(.interactively)
        }
        .onReceive(m.voice.$listening) { listening = $0; refreshPermissions() }
        .onReceive(m.overlay.$active) { floating = $0 }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in refreshPermissions() }
        .onChange(of: settingsKey) { _, _ in save() }
        .animation(.easeInOut(duration: 0.35), value: th.dark)
    }

    var topBar: some View {
        HStack(spacing: 10) {
            Text("SKYDIVEPAD").font(.system(size: 13, weight: .semibold)).tracking(3.2).foregroundStyle(th.dim)
            Spacer()
            pill(appearance == "dark" || (appearance == "system" && scheme == .dark) ? "sun.max" : "moon", label: nil) {
                appearance = th.dark ? "light" : "dark"
            }
            pill(nil, label: uiLang == "zh" ? "EN" : "中文") { uiLang = uiLang == "zh" ? "en" : "zh" }
        }
    }

    func pill(_ icon: String?, label: String?, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Group { if let icon { Image(systemName: icon).font(.system(size: 14, weight: .medium)) } else { Text(label ?? "").font(.system(size: 13, weight: .medium)) } }
                .foregroundStyle(th.text).frame(minWidth: 22).padding(.horizontal, 12).padding(.vertical, 9).glass(18, interactive: true)
        }.buttonStyle(.plain)
    }

    var hero: some View {
        let st = m.state
        return VStack(spacing: 4) {
            Orb(state: st, on: on)
            Text(on ? st.label : L("READY", "待命")).font(.system(size: 12, weight: .semibold)).tracking(2.4)
                .foregroundStyle(on ? Color(st.color) : th.faint).contentTransition(.opacity).animation(.easeInOut(duration: 0.25), value: st.label)
            Text(on ? (st.caption.isEmpty ? L("Say what you want done.", "说出你想做的事") : st.caption) : L("Say it. Your iPad does it.", "你说，iPad 来做"))
                .font(.system(size: 30, weight: .semibold)).foregroundStyle(th.text.opacity(on && st.caption.isEmpty ? 0.55 : 1))
                .multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.6).padding(.top, 6).padding(.horizontal, 10)
                .contentTransition(.opacity).animation(.easeInOut(duration: 0.2), value: st.caption)
            Text(on && !st.detail.isEmpty ? st.detail : (on ? L("Listening on this iPad. Say “stop” to cancel a task.", "在本机聆听。说“停止”可以中断任务") : L("Voice only. Works over any app once started.", "纯语音操作，启动后可在任何 app 上使用")))
                .font(.system(size: 14)).foregroundStyle(th.dim).multilineTextAlignment(.center).lineLimit(2).padding(.top, 2)
            // PiP needs its layer on screen; shown as a preview of the bar that floats over other apps.
            OverlayPreview(overlay: m.overlay).aspectRatio(Overlay.size.width / Overlay.size.height, contentMode: .fit).frame(maxWidth: on ? 330 : 150)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)).shadow(color: .black.opacity(on && !m.overlay.active ? 0.35 : 0), radius: 16, y: 8)
                // While the bar floats, the system paints a "playing in picture in picture" notice here: keep it out of sight.
                .opacity(on && !m.overlay.active ? 1 : 0.02).padding(.top, on ? 16 : 0)
        }.animation(.spring(duration: 0.45), value: on)
    }

    var startButton: some View {
        Button { if on { m.shutdown() } else { save(); m.launch() } } label: {
            HStack(spacing: 9) {
                Image(systemName: on ? "stop.fill" : "mic.fill").font(.system(size: 15, weight: .semibold))
                Text(on ? L("Stop", "停止") : L("Start", "启动")).font(.system(size: 17, weight: .semibold))
            }
            .foregroundStyle(on ? th.text : (th.dark ? Color.black : Color.white))
            .frame(width: 220).padding(.vertical, 16)
            .background {
                if on { Capsule().fill(th.well).overlay(Capsule().strokeBorder(th.line)) }
                else { Capsule().fill(th.dark ? Color.white : Color(red: 0.07, green: 0.07, blue: 0.09)).overlay(Sheen().clipShape(Capsule())) }
            }
            .shadow(color: .black.opacity(on ? 0 : (th.dark ? 0.5 : 0.22)), radius: 18, y: 10)
        }.buttonStyle(Press()).padding(.top, 14)
    }

    @ViewBuilder var logBody: some View {
        if m.lines.isEmpty { Text(L("Nothing yet. Start, then speak.", "暂无记录。启动后直接说话")).font(.system(size: 14)).foregroundStyle(th.faint) }
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(m.lines.suffix(40).enumerated()), id: \.offset) { _, l in
                if l.hasPrefix("🎙") || l.hasPrefix("⌨︎") {
                    Text(l.dropFirst(2).trimmingCharacters(in: .whitespaces)).font(.system(size: 16, weight: .semibold)).foregroundStyle(th.text).padding(.top, 8)
                } else {
                    Text(l).font(.system(size: 12, design: .monospaced)).foregroundStyle(l.contains("✗") || l.contains("⚠︎") ? th.bad : l.hasPrefix("✓") ? th.good : th.dim)
                }
            }
        }
    }

    @ViewBuilder var accessBody: some View {
        PermissionRow(title: L("Screen control", "屏幕控制"), desc: L("Developer Mode on and the developer disk image mounted (connect to a Mac once after each restart)", "需要开启开发者模式，并在每次重启后连一次 Mac 挂载开发者镜像"),
                      ok: m.engineReady, action: L("Retry", "重试")) { Task { await m.startEngine() } }
        Divider().overlay(th.line)
        PermissionRow(title: L("Microphone", "麦克风"), desc: L("Hears your commands, and “stop” at any time", "听取指令，可随时说“停止”"), ok: micOK, action: L("Allow", "去授权")) {
            AVAudioApplication.requestRecordPermission { _ in DispatchQueue.main.async { refreshPermissions() } }
        }
        if asrMode == "apple" {
            Divider().overlay(th.line)
            PermissionRow(title: L("Speech recognition", "语音识别"), desc: L("Apple on-device recognition", "Apple 本机识别"), ok: speechOK, action: L("Allow", "去授权")) {
                SFSpeechRecognizer.requestAuthorization { _ in DispatchQueue.main.async { refreshPermissions() } }
            }
        }
    }

    @ViewBuilder var modelBody: some View {
        Toggle(isOn: $useModel) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("Use a vision model", "使用视觉模型")).font(.system(size: 15, weight: .medium)).foregroundStyle(th.text)
                Text(L("Off: simple built-in rules, nothing leaves the iPad", "关闭后使用内置简单规则，数据不出 iPad")).font(.system(size: 12)).foregroundStyle(th.faint)
            }
        }.tint(Theme.aurora[1])
        if useModel {
            Field(label: "Base URL", hint: "https://api.example.com/v1", text: $baseURL)
            Field(label: L("Model", "模型名称"), hint: L("vision model name", "输入视觉模型名称"), text: $modelName)
            Field(label: "API Key", hint: "sk-...", text: $apiKey, secret: true)
        }
    }

    @ViewBuilder var speechBody: some View {
        Choice(options: [("local", L("On this iPad", "本机模型")), ("apple", "Apple"), ("remote", L("Custom", "自定义接口"))], value: $asrMode)
        if asrMode == "local" {
            Text(L("SenseVoice runs on the iPad and understands English and Chinese without switching.", "SenseVoice 在本机运行，中英文自动识别，无需切换")).font(.system(size: 12)).foregroundStyle(th.faint)
        } else if asrMode == "apple" {
            HStack { Text(L("Language", "语言")).font(.system(size: 15, weight: .medium)).foregroundStyle(th.text); Spacer()
                Choice(options: [("en-US", "English"), ("zh-CN", "中文")], value: $locale).frame(width: 210) }
        } else {
            Field(label: "ASR URL", hint: "https://api.openai.com/v1/audio/transcriptions", text: $asrURL)
            Field(label: "ASR Model", hint: "gpt-4o-mini-transcribe", text: $asrModel)
            Field(label: "ASR Key", hint: L("separate key (empty = reuse the model key)", "独立 ASR Key（留空则复用模型 Key）"), text: $asrKey, secret: true)
        }
        Toggle(isOn: $wakeWord) { Text(L("Only act on speech that starts with “Skydive”", "只执行以 “Skydive” 开头的话")).font(.system(size: 15, weight: .medium)).foregroundStyle(th.text) }.tint(Theme.aurora[1])
        if !m.voice.note.isEmpty { Text(m.voice.note).font(.system(size: 12)).foregroundStyle(th.faint) }
        if !m.overlay.note.isEmpty { Text(m.overlay.note).font(.system(size: 12)).foregroundStyle(th.warn) }
    }

    @ViewBuilder var lookBody: some View {
        Choice(options: [("system", L("Automatic", "跟随系统")), ("light", L("Light", "白天")), ("dark", L("Dark", "夜间"))], value: $appearance)
        Choice(options: [("en", "English"), ("zh", "中文")], value: $uiLang)
    }

    private var settingsKey: String { "\(useModel)|\(baseURL)|\(modelName)|\(apiKey.count)|\(apiKey.hashValue)|\(asrMode)|\(asrURL)|\(asrModel)|\(asrKey.hashValue)|\(locale)|\(wakeWord)" }
    func refreshPermissions() { micOK = AVAudioApplication.shared.recordPermission == .granted; speechOK = SFSpeechRecognizer.authorizationStatus() == .authorized }
    func save() {
        Settings.useModel = useModel; Settings.baseURL = baseURL; Settings.model = modelName; Settings.apiKey = apiKey
        Settings.asrMode = asrMode; Settings.asrURL = asrURL; Settings.asrModel = asrModel; Settings.asrKey = asrKey
        Settings.voiceLocale = locale; Settings.wakeWord = wakeWord
    }
}

/// A band of light that crosses the Start button now and then.
struct Sheen: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { tl in
            let p = (tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4.2)) / 4.2
            GeometryReader { g in
                LinearGradient(colors: [.clear, Theme.aurora[0].opacity(0.55), Theme.aurora[2].opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: g.size.width * 0.45).offset(x: g.size.width * (CGFloat(p) * 2.2 - 0.7)).blendMode(.plusLighter).opacity(0.55)
            }
        }.allowsHitTesting(false)
    }
}

struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.96 : 1).animation(.spring(duration: 0.22), value: configuration.isPressed)
    }
}


/// The small window: what the app shows when it floats above other apps as a Slide Over window.
struct CompactBar: View {
    @ObservedObject var m: AppModel
    var body: some View {
        let st = m.state, on = m.voice.listening || m.running
        ZStack {
            Color(red: 0.035, green: 0.037, blue: 0.045).ignoresSafeArea()
            VStack(spacing: 6) {
                Orb(state: st, on: on, size: 84)
                Text(on ? st.label : L("READY", "待命")).font(.system(size: 11, weight: .semibold)).tracking(2).foregroundStyle(on ? Color(st.color) : .white.opacity(0.4))
                Text(st.caption.isEmpty ? L("Say what you want done.", "说出你想做的事") : st.caption)
                    .font(.system(size: 19, weight: .semibold)).foregroundStyle(.white.opacity(st.caption.isEmpty ? 0.45 : 1)).multilineTextAlignment(.center).lineLimit(3)
                if !st.detail.isEmpty { Text(st.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).lineLimit(2).multilineTextAlignment(.center) }
                Spacer(minLength: 0)
                Button { on ? m.shutdown() : m.launch() } label: {
                    Label(on ? L("Stop", "停止") : L("Start", "启动"), systemImage: on ? "stop.fill" : "mic.fill").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(on ? .white : .black).frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(on ? Color.white.opacity(0.12) : Color.white, in: Capsule())
                }.buttonStyle(Press())
            }.padding(18)
        }
    }
}
