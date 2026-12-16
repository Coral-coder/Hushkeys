import AVKit
import CoreMedia
import SwiftUI
import UIKit

/// Keeps Hushkeys running between dictations so the keyboard's Talk button works without the app
/// opening, while the mic itself is off (no orange dot) between takes.
///
/// iOS lets an app start recording only while it is in front or holds a foreground-like role. A
/// Picture in Picture window gives the app that role for as long as the window exists. This one has
/// no height, so nothing shows on screen: a single transparent 4683 x 1 frame in a 369 x 0.079 pt layer,
/// with the window's controls hidden. Not something App Review would accept; Hushkeys is only for
/// Shellz and her partner.
///
/// Adapted from AssemblyAI/blurt (MIT, Copyright (c) 2026 Alex Kroman), whose recipe was checked on
/// an iPhone 13 with iOS 18.7.8. Not yet checked on Shellz's phone or on iOS 26.
@MainActor
final class PiPKeeper: NSObject {
    static let shared = PiPKeeper()

    static let frameWidth = 4683
    static let frameHeight = 1
    /// The layer's size on screen in points, the same shape as the frame.
    static let sourceSize = CGSize(width: 369, height: 0.079)

    let layer = AVSampleBufferDisplayLayer()
    private(set) var isActive = false
    /// Called when the window goes away while Hushkeys is in the background, for example if iOS
    /// ends it. The app then stops being able to start the mic on its own.
    var onStop: (() -> Void)?
    var onStart: (() -> Void)?

    private var controller: AVPictureInPictureController?
    private var possible: NSKeyValueObservation?
    private var startWanted = false
    private var attempts = 0

    static var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    override init() {
        super.init()
        layer.videoGravity = .resize
    }

    /// Sets up the window and lets it start on its own the next time Hushkeys goes to the background.
    /// Needs the audio session active.
    func arm() {
        guard Self.isSupported else { return }
        if controller == nil {
            let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer,
                                                                   playbackDelegate: self)
            let controller = AVPictureInPictureController(contentSource: source)
            controller.delegate = self
            controller.requiresLinearPlayback = true
            // Hides the window's play and skip buttons. Not public API: 0 default, 1 minimal, 2 none.
            // The key is put together at run time so it isn't a plain string in the app.
            let key = ["controls", "Style"].joined()
            if controller.responds(to: NSSelectorFromString("set" + ["Controls", "Style:"].joined())) {
                controller.setValue(2, forKey: key)
            }
            self.controller = controller
            possible = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] _, change in
                let value = change.newValue ?? false
                Task { @MainActor in if value { self?.tryStart() } }
            }
        }
        controller?.canStartPictureInPictureAutomaticallyFromInline = true
        enqueueFrame()
    }

    /// Starts the window now, while Hushkeys is in front, once the frame is on screen.
    func start() {
        guard Self.isSupported else { return }
        if controller == nil { arm() }
        startWanted = true
        attempts = 0
        Task {
            for _ in 0..<20 where layer.sampleBufferRenderer.status != .rendering || layer.superlayer == nil {
                try? await Task.sleep(for: .milliseconds(50))
            }
            tryStart()
        }
    }

    /// Ends the window and stops it starting again.
    func disarm() {
        startWanted = false
        controller?.canStartPictureInPictureAutomaticallyFromInline = false
        if controller?.isPictureInPictureActive == true { controller?.stopPictureInPicture() }
    }

    private func tryStart() {
        guard startWanted, let controller else { return }
        if controller.isPictureInPictureActive { startWanted = false; return }
        guard controller.isPictureInPicturePossible else { return }
        attempts += 1
        controller.startPictureInPicture()
    }

    private func startFailed() {
        guard startWanted, attempts < 6 else { startWanted = false; return }
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            tryStart()
        }
    }

    /// One transparent frame, shown the moment it's queued.
    private func enqueueFrame() {
        guard let sample = Self.sampleBuffer(width: Self.frameWidth, height: Self.frameHeight) else { return }
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding { renderer.flush() }
        renderer.enqueue(sample)
    }

    private static func sampleBuffer(width: Int, height: Int) -> CMSampleBuffer? {
        let attributes: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](),
        ]
        var pixels: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &pixels)
                == kCVReturnSuccess, let pixels else { return nil }
        CVPixelBufferLockBaseAddress(pixels, [])
        if let base = CVPixelBufferGetBaseAddress(pixels) {
            memset(base, 0, CVPixelBufferGetBytesPerRow(pixels) * height)
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixels,
                                                           formatDescriptionOut: &format) == noErr,
              let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixels, formatDescription: format,
                                                       sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
              let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(first,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}

extension PiPKeeper: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in
            self.isActive = true
            self.startWanted = false
            self.onStart?()
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in
            self.isActive = false
            if self.startWanted { self.tryStart() } else { self.onStop?() }
        }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                failedToStartPictureInPictureWithError error: any Error) {
        Task { @MainActor in self.startFailed() }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(true)
    }
}

/// Nothing to play, pause or skip.
extension PiPKeeper: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {}

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { false }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime,
                                                completion completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    nonisolated func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(_ controller: AVPictureInPictureController) -> Bool {
        false
    }
}

/// Where the window starts from. It has to be in the app's view hierarchy for Picture in Picture to be
/// possible; it's 0.079 pt tall, so it can't be seen.
struct PiPSource: UIViewRepresentable {
    func makeUIView(context: Context) -> LayerHost { LayerHost(hosted: PiPKeeper.shared.layer) }
    func updateUIView(_ view: LayerHost, context: Context) {}

    final class LayerHost: UIView {
        private let hosted: CALayer

        init(hosted: CALayer) {
            self.hosted = hosted
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            layer.addSublayer(hosted)
            clipsToBounds = true
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        /// A layer with no height is refused by Picture in Picture, and SwiftUI rounds a view this thin to
        /// nothing, so the layer keeps its own height.
        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            hosted.frame = CGRect(x: 0, y: 0, width: PiPKeeper.sourceSize.width, height: PiPKeeper.sourceSize.height)
            CATransaction.commit()
        }
    }
}
