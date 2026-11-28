import AVKit
import CoreMedia
import SwiftUI
import UIKit

// MARK: - PiP 플로팅 가사
// 가사를 그림으로 그려서 "영상"처럼 PiP 창에 띄워요.
// PiP 창은 iOS가 업데이트를 막지 않아서 백그라운드에서도 실시간으로 바뀌어요.

final class LyricsPiPManager: NSObject, ObservableObject,
                              AVPictureInPictureControllerDelegate,
                              AVPictureInPictureSampleBufferPlaybackDelegate {
    static let shared = LyricsPiPManager()

    let displayLayer = AVSampleBufferDisplayLayer()
    @Published var isActive = false
    @Published var isPossible = false
    var onLog: ((String) -> Void)?

    private var controller: AVPictureInPictureController?
    private var possibleObservation: NSKeyValueObservation?
    private let size = CGSize(width: 900, height: 300)
    private var title = ""
    private var current = "♪"
    private var next = ""

    override init() {
        super.init()
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
    }

    func setup() {
        guard controller == nil else { return }
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            onLog?("PiP 지원 안 함")
            return
        }
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: displayLayer,
                                                                playbackDelegate: self)
        let c = AVPictureInPictureController(contentSource: source)
        c.delegate = self
        c.canStartPictureInPictureAutomaticallyFromInline = true   // 홈으로 나가면 자동으로 뜸
        c.requiresLinearPlayback = true
        controller = c
        possibleObservation = c.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] c, _ in
            let possible = c.isPictureInPicturePossible
            DispatchQueue.main.async { self?.isPossible = possible }
        }
        render()
    }

    func start() { controller?.startPictureInPicture() }
    func stop() { controller?.stopPictureInPicture() }

    func update(title: String, current: String, next: String) {
        guard title != self.title || current != self.current || next != self.next else { return }
        self.title = title
        self.current = current
        self.next = next
        render()
    }

    /// 현재 내용을 한 프레임으로 그려서 PiP에 보냄
    func render() {
        guard let pb = makePixelBuffer() else { return }
        draw(into: pb)
        guard let sb = makeSampleBuffer(pb) else { return }
        if displayLayer.status == .failed { displayLayer.flush() }
        displayLayer.enqueue(sb)
    }

    // MARK: 그리기

    private func makePixelBuffer() -> CVPixelBuffer? {
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any]
        ]
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, Int(size.width), Int(size.height),
                            kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
        return pb
    }

    private func draw(into pb: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb),
                                  width: Int(size.width), height: Int(size.height),
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                    | CGBitmapInfo.byteOrder32Little.rawValue) else { return }

        ctx.setFillColor(UIColor(red: 0.07, green: 0.07, blue: 0.09, alpha: 1).cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)

        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }

        let w = size.width - 80
        drawText(title, in: CGRect(x: 40, y: 18, width: w, height: 44),
                 maxSize: 28, weight: .medium, color: UIColor(white: 0.6, alpha: 1))
        drawText(current, in: CGRect(x: 40, y: 70, width: w, height: 140),
                 maxSize: 66, weight: .heavy, color: .white)
        drawText(next, in: CGRect(x: 40, y: 218, width: w, height: 64),
                 maxSize: 38, weight: .semibold, color: UIColor(white: 0.55, alpha: 1))
    }

    private func drawText(_ text: String, in rect: CGRect, maxSize: CGFloat,
                          weight: UIFont.Weight, color: UIColor) {
        guard !text.isEmpty else { return }
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byWordWrapping
        var fontSize = maxSize
        while true {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fontSize, weight: weight),
                .foregroundColor: color,
                .paragraphStyle: para
            ]
            let bounds = (text as NSString).boundingRect(
                with: CGSize(width: rect.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin], attributes: attrs, context: nil)
            if bounds.height <= rect.height || fontSize <= 20 {
                let y = rect.minY + max(0, (rect.height - bounds.height) / 2)
                (text as NSString).draw(with: CGRect(x: rect.minX, y: y, width: rect.width, height: rect.height),
                                        options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                        attributes: attrs, context: nil)
                return
            }
            fontSize -= 4
        }
    }

    private func makeSampleBuffer(_ pb: CVPixelBuffer) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb,
                                                     formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb,
                                                 formatDescription: format, sampleTiming: &timing,
                                                 sampleBufferOut: &sb)
        if let sb, let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sb
    }

    // MARK: PiP 재생 콜백 (가사는 "라이브 영상"으로 취급)

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    setPlaying playing: Bool) {}

    func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        false
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    skipByInterval skipInterval: CMTime,
                                    completion completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    // MARK: PiP 상태

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        DispatchQueue.main.async { self.isActive = true }
        onLog?("플로팅 시작")
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        DispatchQueue.main.async { self.isActive = false }
        onLog?("플로팅 종료")
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        onLog?("플로팅 시작 실패: \(error.localizedDescription)")
    }
}

// 앱 화면 안에 PiP 미리보기를 붙여두는 뷰 (PiP는 화면에 있는 레이어에서 시작해야 해요)
struct PiPLayerView: UIViewRepresentable {
    func makeUIView(context: Context) -> LayerHostView {
        let v = LayerHostView()
        v.hostedLayer = LyricsPiPManager.shared.displayLayer
        DispatchQueue.main.async { LyricsPiPManager.shared.setup() }
        return v
    }

    func updateUIView(_ uiView: LayerHostView, context: Context) {}
}

final class LayerHostView: UIView {
    var hostedLayer: CALayer? {
        didSet {
            oldValue?.removeFromSuperlayer()
            if let l = hostedLayer { layer.addSublayer(l) }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        hostedLayer?.frame = bounds
    }
}
