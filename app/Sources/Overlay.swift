import AVKit
import SwiftUI
import Combine

/// What the floating bar shows.
extension OverlayState.Phase {
    var label: String {
        switch self {
        case .idle: return L("PAUSED", "已暂停"); case .listening: return L("LISTENING", "聆听中"); case .thinking: return L("THINKING", "思考中")
        case .acting: return L("WORKING", "执行中"); case .done: return L("DONE", "已完成"); case .failed: return L("FAILED", "未完成")
        }
    }
}

struct OverlayState: Equatable {
    enum Phase: String { case idle = "Paused", listening = "Listening", thinking = "Thinking", acting = "Working", done = "Done", failed = "Failed" }
    var phase: Phase = .idle
    var caption = ""      // live words, or the command being run
    var detail = ""       // last step or reply
    var level: Float = 0  // microphone loudness while listening
    var label: String { phase.label }
    var color: UIColor {
        switch phase {
        case .idle: return UIColor(white: 0.55, alpha: 1)
        case .listening: return UIColor(red: 0.06, green: 0.73, blue: 0.51, alpha: 1)
        case .thinking: return UIColor(red: 0.96, green: 0.62, blue: 0.04, alpha: 1)
        case .acting: return UIColor(red: 0.23, green: 0.51, blue: 0.96, alpha: 1)
        case .done: return UIColor(red: 0.06, green: 0.73, blue: 0.51, alpha: 1)
        case .failed: return UIColor(red: 0.94, green: 0.27, blue: 0.27, alpha: 1)
        }
    }
}

/// A floating bar that stays above other apps. iPadOS has no overlay-window API for apps, so the bar is
/// drawn as video frames and shown through system Picture in Picture.
final class Overlay: NSObject, ObservableObject, AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
    static let size = CGSize(width: 1040, height: 200)
    let layer = AVSampleBufferDisplayLayer()
    @Published var active = false { didSet { Device.barShown = active } }
    @Published var note = ""
    var isListening: () -> Bool = { false }
    var onToggle: ((Bool) -> Void)?          // true = resume listening, false = stop the run / pause
    private var pip: AVPictureInPictureController?
    private var state = OverlayState()
    private var timer: Timer?
    private var frame: Int64 = 0
    private(set) var plainStyle = false

    override init() {
        super.init()
        layer.videoGravity = .resizeAspect
    }

    /// Call once the layer is in a window.
    func prepare() {
        guard pip == nil, AVPictureInPictureController.isPictureInPictureSupported() else {
            if pip == nil { note = "Picture in Picture is not supported here." }
            return
        }
        let c = AVPictureInPictureController(contentSource: .init(sampleBufferDisplayLayer: layer, playbackDelegate: self))
        c.delegate = self
        c.requiresLinearPlayback = true
        // Hide the play/pause, skip and progress controls so the bar does not read as a video (non-public setting; ignored if absent).
        if c.responds(to: NSSelectorFromString("setControlsStyle:")) { c.setValue(2, forKey: "controlsStyle"); plainStyle = true }
        c.canStartPictureInPictureAutomaticallyFromInline = true
        pip = c
        push()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.push() }
    }

    /// True from show() until hide(): the user wants the bar. iPadOS allows one Picture in Picture window for the whole
    /// system, so another app's video takes the bar away; `wanted` stays true and the bar is put back when the app is next opened.
    private(set) var wanted = false
    func show() { wanted = true; prepare(); push(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.pip?.startPictureInPicture() } }
    func hide() { wanted = false; pip?.stopPictureInPicture() }
    func restoreIfWanted() { if wanted, !active { show() } }

    func update(_ s: OverlayState) { guard s != state else { return }; state = s; push() }

    private func push() {
        if layer.status == .failed { layer.flush() }
        guard let buf = Overlay.render(state, frame: frame) else { return }
        frame += 1
        layer.enqueue(buf)
    }

    // MARK: drawing
    static func image(_ s: OverlayState) -> UIImage {
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in draw(s, in: ctx.cgContext) }
    }

    static func draw(_ s: OverlayState, in cg: CGContext) {
        let r = CGRect(origin: .zero, size: size)
        let space = CGColorSpaceCreateDeviceRGB()
        // glass-like body: deep blue-grey gradient, a soft top highlight and a tint of the state colour
        let body = CGGradient(colorsSpace: space, colors: [UIColor(white: 0.17, alpha: 1).cgColor, UIColor(white: 0.05, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
        cg.drawLinearGradient(body, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        let tint = CGGradient(colorsSpace: space, colors: [s.color.withAlphaComponent(0.30).cgColor, s.color.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
        cg.drawRadialGradient(tint, startCenter: CGPoint(x: 100, y: size.height / 2), startRadius: 0, endCenter: CGPoint(x: 100, y: size.height / 2), endRadius: 420, options: [])
        let hi = CGGradient(colorsSpace: space, colors: [UIColor(white: 1, alpha: 0.16).cgColor, UIColor(white: 1, alpha: 0).cgColor] as CFArray, locations: [0, 1])!
        cg.drawLinearGradient(hi, start: .zero, end: CGPoint(x: 0, y: 70), options: [])
        // orb
        let c = CGPoint(x: 100, y: size.height / 2)
        let glow = CGGradient(colorsSpace: space, colors: [s.color.withAlphaComponent(0.55).cgColor, s.color.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
        cg.drawRadialGradient(glow, startCenter: c, startRadius: 30, endCenter: c, endRadius: 92, options: [])
        cg.saveGState(); cg.addEllipse(in: CGRect(x: c.x - 50, y: c.y - 50, width: 100, height: 100)); cg.clip()
        let orb = CGGradient(colorsSpace: space, colors: [UIColor.white.cgColor, s.color.cgColor, s.color.withAlphaComponent(0.55).cgColor] as CFArray, locations: [0, 0.45, 1])!
        cg.drawRadialGradient(orb, startCenter: CGPoint(x: c.x - 16, y: c.y - 20), startRadius: 0, endCenter: c, endRadius: 56, options: [.drawsAfterEndLocation])
        cg.restoreGState()
        // status + caption + detail
        let x: CGFloat = 196, w = size.width - x - 40
        (s.phase.label as NSString).draw(at: CGPoint(x: x, y: 30), withAttributes: [.font: UIFont.systemFont(ofSize: 25, weight: .bold), .foregroundColor: s.color, .kern: 2.2])
        let hint = (s.phase == .thinking || s.phase == .acting ? L("say “stop” to cancel", "说“stop”可打断") : "") as NSString
        let hf = UIFont.systemFont(ofSize: 23, weight: .regular)
        hint.draw(at: CGPoint(x: size.width - hint.size(withAttributes: [.font: hf]).width - 40, y: 32), withAttributes: [.font: hf, .foregroundColor: UIColor(white: 1, alpha: 0.42)])
        let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingHead
        let cap = (s.caption.isEmpty ? (s.phase == .listening ? L("Say a command…", "请说指令…") : "SkydivePad") : s.caption) as NSString
        cap.draw(in: CGRect(x: x, y: 70, width: w, height: 58), withAttributes: [.font: UIFont.systemFont(ofSize: 44, weight: .semibold), .foregroundColor: UIColor(white: 1, alpha: s.caption.isEmpty ? 0.45 : 1), .paragraphStyle: para])
        let para2 = NSMutableParagraphStyle(); para2.lineBreakMode = .byTruncatingTail
        (s.detail as NSString).draw(in: CGRect(x: x, y: 134, width: w, height: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 27, weight: .regular), .foregroundColor: UIColor(white: 1, alpha: 0.6), .paragraphStyle: para2])
        // microphone level: nine bars at the right, lit by loudness, so it is obvious the bar is hearing you
        if s.phase == .listening {
            let n = 9, lit = Int((Float(n) * s.level).rounded(.up))
            for i in 0..<n {
                let h = CGFloat(14 + i * 5), bx = size.width - 150 + CGFloat(i) * 12
                cg.setFillColor((i < lit ? s.color : UIColor(white: 1, alpha: 0.14)).cgColor)
                cg.addPath(UIBezierPath(roundedRect: CGRect(x: bx, y: 60 - h, width: 7, height: h), cornerRadius: 3).cgPath); cg.fillPath()
            }
        }
        _ = r
    }

    static func render(_ s: OverlayState, frame: Int64) -> CMSampleBuffer? {
        var pb: CVPixelBuffer?
        let attrs: [CFString: Any] = [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
        CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
        guard let pb else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        if let cg = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                              bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            cg.translateBy(x: 0, y: size.height); cg.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(cg); draw(s, in: cg); UIGraphicsPopContext()
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        var fd: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &fd)
        guard let fd else { return nil }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb, formatDescription: fd, sampleTiming: &timing, sampleBufferOut: &sb)
        if let sb, let arr = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true), CFArrayGetCount(arr) > 0 {
            let d = unsafeBitCast(CFArrayGetValueAtIndex(arr, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(d, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sb
    }

    // MARK: PiP delegates
    func pictureInPictureControllerDidStartPictureInPicture(_ c: AVPictureInPictureController) { active = true; note = "" }
    func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) { active = false }
    func pictureInPictureController(_ c: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) { active = false; note = "Floating bar could not start: \(error.localizedDescription)" }
    func pictureInPictureController(_ c: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) { done(true) }

    func pictureInPictureController(_ c: AVPictureInPictureController, setPlaying playing: Bool) { onToggle?(playing); c.invalidatePlaybackState() }
    func pictureInPictureControllerTimeRangeForPlayback(_ c: AVPictureInPictureController) -> CMTimeRange { CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity) }
    func pictureInPictureControllerIsPlaybackPaused(_ c: AVPictureInPictureController) -> Bool { !isListening() }
    func pictureInPictureController(_ c: AVPictureInPictureController, didTransitionToRenderSize s: CMVideoDimensions) {}
    func pictureInPictureController(_ c: AVPictureInPictureController, skipByInterval i: CMTime, completion: @escaping () -> Void) { completion() }
    func refreshControls() { pip?.invalidatePlaybackState() }
}

/// Hosts the display layer in the app window (PiP needs it on screen) and doubles as the in-app preview of the bar.
struct OverlayPreview: UIViewRepresentable {
    let overlay: Overlay
    final class V: UIView {
        var l: CALayer?
        var onWindow: (() -> Void)?
        override func layoutSubviews() { super.layoutSubviews(); l?.frame = bounds }
        override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { onWindow?() } }
    }
    func makeUIView(context: Context) -> V {
        let v = V(); v.l = overlay.layer; v.layer.addSublayer(overlay.layer)
        v.layer.cornerRadius = 34; v.layer.cornerCurve = .continuous; v.layer.masksToBounds = true
        v.onWindow = { [overlay] in DispatchQueue.main.async { overlay.prepare() } }
        return v
    }
    func updateUIView(_ v: V, context: Context) {}
}
