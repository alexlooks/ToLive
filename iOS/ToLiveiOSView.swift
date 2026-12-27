import AVFoundation
import AVKit
import PhotosUI
import SwiftUI
import UIKit

private enum WallpaperPlaybackSpeed: Double, CaseIterable, Identifiable {
    case normal = 1
    case oneAndHalf = 1.5
    case double = 2

    var id: Double { rawValue }

    var label: String {
        switch self {
        case .normal: return "1×"
        case .oneAndHalf: return "1.5×"
        case .double: return "2×"
        }
    }
}

private struct WallpaperSettings: DynamicProperty {
    @AppStorage("wallpaper.speed") var speedValue = 1.0
    @AppStorage("wallpaper.debug") var debug = false
    @AppStorage("wallpaper.focus") var useMotionWindow = false
    @AppStorage("wallpaper.autoAlign") var autoAlign = true
    @AppStorage("wallpaper.fps") var outputFPS = 10
    @AppStorage("wallpaper.coverMS") var coverMS = 1500
    @AppStorage("wallpaper.start") var startSeconds = 0.0
    @AppStorage("wallpaper.end") var endSeconds = 1.5

    var speed: WallpaperPlaybackSpeed { WallpaperPlaybackSpeed(rawValue: speedValue) ?? .normal }
    var timing: WallpaperTiming { WallpaperTiming(fps: outputFPS, coverMilliseconds: coverMS) }
    var motionStart: Int {
        min(timing.fps * 2 - 2, max(0, Int((startSeconds * Double(timing.fps)).rounded())))
    }
    var motionEnd: Int {
        min(timing.fps * 2 - 1, max(motionStart + 1, Int((endSeconds * Double(timing.fps)).rounded())))
    }


    var window: ClosedRange<Int>? {
        if useMotionWindow { return motionStart...motionEnd }
        return autoAlign ? timing.estimatedWindow : nil
    }

    func reset() {
        autoAlign = true
        speedValue = 1
        debug = false
        useMotionWindow = false
        outputFPS = 10
        coverMS = 1500
        startSeconds = 0
        endSeconds = 1.5
    }
}

struct ScreenCalibrationView: View {
    let language: AppLanguage
    private var settings = WallpaperSettings()

    var body: some View {
        Form {
            Section {
                Toggle(language.t("debug_overlay"), isOn: settings.$debug)
                Text(language.t("test_help")).font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Text(language.t("wallpaper_speed"))
                Picker(language.t("wallpaper_speed"), selection: settings.$speedValue) {
                    ForEach(WallpaperPlaybackSpeed.allCases) { speed in
                        Text(speed.label).tag(speed.rawValue)
                    }
                }.pickerStyle(.segmented)
                Text(language.t("wallpaper_speed_hint")).font(.footnote).foregroundStyle(.secondary)
            }
            timingControls
            Section {
                Button(language.t("reset_wallpaper")) { settings.reset() }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackground())
        .navigationTitle(language.t("calibrate"))
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var timingControls: some View {
        Section {
            Picker(language.t("output_fps"), selection: settings.$outputFPS) {
                ForEach(WallpaperTiming.rates, id: \.self) { fps in
                    Text("\(fps) fps" + (fps < 24 ? " · " + language.t("experimental") : "")).tag(fps)
                }
            }.pickerStyle(.menu)
            LabeledContent(language.t("cover_position"),
                           value: String(format: "#%03d · %.3f s", settings.timing.coverFrame, settings.timing.coverTime.seconds))
            Picker(language.t("cover_position"), selection: settings.$coverMS) {
                ForEach(WallpaperTiming.covers, id: \.self) { ms in Text(timeText(Double(ms) / 1000)).tag(ms) }
            }.pickerStyle(.segmented)
            Text(language.t("cover_help")).font(.footnote)
        }
        Section {
            if !settings.useMotionWindow {
                Toggle(language.t("auto_align"), isOn: settings.$autoAlign)
                if settings.autoAlign {
                    let range = settings.timing.estimatedWindow
                    LabeledContent(language.t("estimate"), value: String(format: "#%03d – #%03d", range.lowerBound, range.upperBound))
                    Text(language.t("align_help")).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Toggle(language.t("focus_motion"), isOn: settings.$useMotionWindow)
            if settings.useMotionWindow {
                Stepper("\(language.t("first_frame"))  #\(settings.motionStart)", value: Binding(
                    get: { settings.motionStart }, set: { settings.startSeconds = Double($0) / Double(settings.timing.fps) }
                ), in: 0...(settings.motionEnd - 1))
                Stepper("\(language.t("last_frame"))  #\(settings.motionEnd)", value: Binding(
                    get: { settings.motionEnd }, set: { settings.endSeconds = Double($0) / Double(settings.timing.fps) }
                ), in: (settings.motionStart + 1)...(settings.timing.fps * 2 - 1))
                Text(language.t("focus_help")).font(.footnote)
            }
        }
    }


    private func timeText(_ value: TimeInterval) -> String {
        let number = String(format: "%.1f", value)
        switch language {
        case .simplifiedChinese: return "\(number) 秒"
        case .english: return "\(number)s"
        case .japanese: return "\(number)秒"
        case .korean: return "\(number)초"
        }
    }


}

struct ToLiveiOSView: View {
    @AppStorage("appLanguage") private var languageCode = AppLanguage.simplifiedChinese.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @State private var pickerItem: PhotosPickerItem?
    @State private var selectedVideo: VideoTransferable?
    @State private var duration: TimeInterval = 0
    @State private var sourceFPS = ""
    @State private var clipDuration = 3.0
    @State private var clipStartTime = 0.0
    // Playback speed controls source length independently of output frame rate.
    private var settings = WallpaperSettings()
    private var wallpaperSpeed: WallpaperPlaybackSpeed { settings.speed }
    @State private var previewPlayer: AVPlayer?
    @State private var previewLoopObserver: Any?
    @State private var thumbnails: [UIImage] = []
    @State private var isScrubbing = false
    @State private var showLockPreview = true
    @State private var lastScrubTime = -Double.infinity
    @State private var phase: Phase = .ready
    private let writer = LivePhotoWriter()

    private var language: AppLanguage {
        AppLanguage(rawValue: languageCode) ?? .simplifiedChinese
    }

    private var detailForeground: Color {
        AppTheme.secondary(for: colorScheme)
    }

    var body: some View {
        ZStack {
            AppBackground()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    content
                    actionButtons
                    statusLine
                }
                .padding(20)
            }
            .foregroundStyle(AppTheme.primary(for: colorScheme))
            .allowsHitTesting(!phase.isWorking)

            if phase.isWorking {
                Color.black.opacity(0.14)
                    .ignoresSafeArea()
                    .allowsHitTesting(true)
            }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task { await loadVideo(item) }
        }
        .onChange(of: wallpaperSpeed) { old, speed in
            let maximum = min(max(0, duration - clipStartTime), speed.rawValue * 2)
            clipDuration = clipDuration >= old.rawValue * 2 - 0.001 ? maximum : min(clipDuration, maximum)
            updatePreviewRange()
        }
        .onChange(of: lockPreviewActive) { _, _ in updatePreviewRange() }
        .onAppear {
            if previewLoopObserver == nil, let selectedVideo { configurePreview(url: selectedVideo.url) }
        }
        .onDisappear { removePreviewLoopObserver() }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image("ToLiveMascot")
                .resizable()
                .scaledToFill()
                .frame(width: 54, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(AppTheme.border(for: colorScheme), lineWidth: 1))
            VStack(alignment: .leading, spacing: 3) {
                Text("ToLive")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                Text("VIDEO → LIVE PHOTO")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .tracking(1.3)
                    .foregroundStyle(AppTheme.accent(for: colorScheme))
            }
            Spacer()
            Label(language.t("free"), systemImage: "sparkles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.accent(for: colorScheme))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(AppTheme.accent(for: colorScheme).opacity(0.14), in: Capsule())
        }
    }

    @ViewBuilder
    private var content: some View {
        if let selectedVideo {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 13) {
                    Image(systemName: "film.stack.fill")
                        .foregroundStyle(AppTheme.accent(for: colorScheme))
                        .font(.title2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(selectedVideo.url.lastPathComponent)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text("\(language.t("original")) \(timeText(duration))\(sourceFPS)")
                            .font(.caption)
                            .foregroundStyle(AppTheme.secondary(for: colorScheme))
                    }
                    Spacer()
                    PhotosPicker(selection: $pickerItem, matching: .videos, photoLibrary: .shared()) {
                        Label(language.t("reselect"), systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accent(for: colorScheme))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(AppTheme.accent(for: colorScheme).opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(phase.isWorking)
                }
                .padding(16)
                .background(AppTheme.surface(for: colorScheme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                if let previewPlayer {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            if settings.window != nil {
                                Button { showLockPreview.toggle() } label: {
                                    Label(language.t(showLockPreview ? "lock_preview" : "preview"), systemImage: "arrow.triangle.2.circlepath")
                                }.font(.subheadline.weight(.semibold))
                            } else {
                                Label(language.t("preview"), systemImage: "livephoto").font(.subheadline.weight(.semibold))
                            }
                            Spacer()
                            Text("\(timeText(clipStartTime)) – \(timeText(clipStartTime + clipDuration))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(AppTheme.accent(for: colorScheme))
                        }
                        ZStack {
                            VideoPlayer(player: previewPlayer)
                            if lockPreviewActive, !isScrubbing, let window = settings.window {
                                LockPreview(clip: PreviewKey(url: selectedVideo.url, start: clipStartTime,
                                    length: clipDuration, window: window, fps: settings.timing.fps),
                                    onFailure: { showLockPreview = false })
                            }
                        }
                            .frame(height: 190)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(alignment: .bottomTrailing) {
                                Text(language.t("loop"))
                                    .foregroundStyle(.white)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(.black.opacity(0.48), in: Capsule())
                                    .padding(10)
                            }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(language.t("clip")).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(timeText(clipDuration))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(AppTheme.accent(for: colorScheme))
                    }
                    TrimFilmstrip(
                        thumbnails: thumbnails,
                        duration: duration,
                        maximumClipDuration: wallpaperSpeed.rawValue * 2,
                        clipDuration: $clipDuration,
                        clipStartTime: $clipStartTime,
                        scrub: scrubPreview,
                        finish: {
                            isScrubbing = false
                            updatePreviewRange()
                        }
                    )
                    Text("\(language.t("timeline_help"))\(timeText(clipStartTime))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(AppTheme.secondary(for: colorScheme))
                        .padding(.top, 6)

                }
            }
        } else {
            PhotosPicker(selection: $pickerItem, matching: .videos, photoLibrary: .shared()) {
                VStack(spacing: 16) {
                    Image(systemName: "arrow.up.video.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(AppTheme.accent(for: colorScheme))
                    Text(language.t("select_video"))
                        .font(.title3.weight(.semibold))
                    Text(language.t("local_only"))
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.secondary(for: colorScheme))
                }
                .frame(maxWidth: .infinity, minHeight: 310)
                .background(AppTheme.surface(for: colorScheme), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(AppTheme.border(for: colorScheme), style: StrokeStyle(lineWidth: 1, dash: [6, 6])))
            }
            .buttonStyle(.plain)
            .disabled(phase.isWorking)
        }
    }

    private var actionButtons: some View {
        VStack(spacing: 10) {
            exportButton(mode: .livePhoto, isPrimary: false)
            exportButton(mode: .wallpaper, isPrimary: true)
            if settings.debug {
                Label(language.t("debug_overlay"), systemImage: "timer")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent(for: colorScheme))
            }
            Text(language.t("wallpaper_hint"))
                .font(.caption2)
                .foregroundStyle(AppTheme.secondary(for: colorScheme))
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func exportButton(mode: LivePhotoExportMode, isPrimary: Bool) -> some View {
        Button {
            makeLivePhoto(mode: mode)
        } label: {
            HStack(spacing: 10) {
                if phase.isWorking {
                    ProgressView()
                        .controlSize(.regular)
                        .tint(isPrimary ? .white : AppTheme.accent(for: colorScheme))
                } else {
                    Image(systemName: mode == .wallpaper ? "rectangle.portrait.on.rectangle.portrait" : "livephoto")
                }
                Text(phase.isWorking ? actionTitle : language.t(mode == .wallpaper ? "export_wallpaper" : "save_live_photo"))
            }
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
        }
        .buttonStyle(.plain)
        .foregroundStyle(selectedVideo == nil ? AppTheme.disabled(for: colorScheme) : (isPrimary ? .white : AppTheme.accent(for: colorScheme)))
        .background(
            selectedVideo == nil
                ? AppTheme.surface(for: colorScheme)
                : (isPrimary ? AppTheme.accent(for: colorScheme).opacity(phase.isWorking ? 0.78 : 1) : AppTheme.surface(for: colorScheme)),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            if !isPrimary {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(AppTheme.border(for: colorScheme), lineWidth: 1)
            }
        }
        .disabled(selectedVideo == nil || phase.isWorking)
    }

    private var actionTitle: String {
        switch phase {
        case .converting: return language.t("creating")
        case .saving: return language.t("saving")
        case .loading: return language.t("reading")
        default: return language.t("save")
        }
    }

    private var statusLine: some View {
        HStack(spacing: 8) {
            Image(systemName: phase.symbol).foregroundStyle(phase.color(for: colorScheme))
            Text(phase.message(language)).font(.footnote).foregroundStyle(detailForeground)
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func loadVideo(_ item: PhotosPickerItem) async {
        phase = .loading
        do {
            let video = try await item.loadTransferable(type: VideoTransferable.self)
            guard let video else { throw iOSLivePhotoError.noVideoTrack }
            let asset = AVURLAsset(url: video.url)
            let assetDuration = try await asset.load(.duration).seconds
            guard assetDuration.isFinite, assetDuration > 0 else { throw iOSLivePhotoError.noVideoTrack }
            // Nominal rate is for display only. Export uses individual presentation timestamps.
            let videoTrack = try? await asset.loadTracks(withMediaType: .video).first
            if let fps = try? await videoTrack?.load(.nominalFrameRate), fps.isFinite, fps > 0 {
                sourceFPS = " · " + fps.formatted(.number.precision(.fractionLength(0...3))) + " fps"
            } else {
                sourceFPS = ""
            }
            selectedVideo = video
            duration = assetDuration
            clipDuration = min(wallpaperSpeed.rawValue * 2, assetDuration)
            clipStartTime = 0
            configurePreview(url: video.url)
            thumbnails = makeThumbnails(for: asset, duration: assetDuration)
            phase = .ready
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func makeLivePhoto(mode: LivePhotoExportMode) {
        guard let selectedVideo else { return }
        let calibration = mode == .wallpaper && settings.debug
        let timing = settings.timing
        let motionWindow = settings.window
        let speed = wallpaperSpeed.rawValue
        phase = .converting
        Task {
            do {
                let resources = try await writer.createResources(
                    from: selectedVideo.url,
                    startTime: clipStartTime,
                    duration: clipDuration,
                    mode: mode,
                    wallpaperSpeed: mode == .wallpaper ? speed : 1,
                    motionWindow: motionWindow,
                    timing: timing,
                    calibration: calibration
                )
                phase = .saving
                try await writer.saveToPhotoLibrary(resources)
                phase = .completed
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func timeText(_ value: TimeInterval) -> String {
        let number = String(format: "%.1f", value)
        switch language {
        case .simplifiedChinese: return "\(number) 秒"
        case .english: return "\(number)s"
        case .japanese: return "\(number)秒"
        case .korean: return "\(number)초"
        }
    }

    private func configurePreview(url: URL) {
        removePreviewLoopObserver()
        let player = AVPlayer(url: url)
        player.actionAtItemEnd = .none
        previewPlayer = player
        previewLoopObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: player.currentItem, queue: .main
        ) { [weak player] _ in
            Task { @MainActor in
                guard let player, previewPlayer === player, previewLoopObserver != nil else { return }
                updatePreviewRange()
            }
        }
        updatePreviewRange()
    }

    private func scrubPreview(_ seconds: Double) {
        guard let previewPlayer else { return }
        if !isScrubbing {
            isScrubbing = true
            previewPlayer.pause()
            previewPlayer.currentItem?.forwardPlaybackEndTime = .invalid
            lastScrubTime = -Double.infinity
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastScrubTime >= 1.0 / 15 else { return }
        lastScrubTime = now
        let tolerance = CMTime(value: 1, timescale: 12)
        previewPlayer.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                           toleranceBefore: tolerance, toleranceAfter: tolerance)
    }

    private var lockPreviewActive: Bool { showLockPreview && settings.window != nil }

    private func updatePreviewRange() {
        guard previewLoopObserver != nil, !isScrubbing, let previewPlayer else { return }
        let start = CMTime(seconds: clipStartTime, preferredTimescale: 600)
        previewPlayer.currentItem?.forwardPlaybackEndTime = CMTime(seconds: clipStartTime + clipDuration, preferredTimescale: 60000)
        previewPlayer.defaultRate = Float(wallpaperSpeed.rawValue)
        previewPlayer.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
        if lockPreviewActive { previewPlayer.pause(); return }
        previewPlayer.playImmediately(atRate: Float(wallpaperSpeed.rawValue))
    }

    private func removePreviewLoopObserver() {
        if let previewLoopObserver, let previewPlayer {
            previewPlayer.pause()
            NotificationCenter.default.removeObserver(previewLoopObserver)
            self.previewLoopObserver = nil
        }
    }

    private func makeThumbnails(for asset: AVAsset, duration: TimeInterval) -> [UIImage] {
        guard duration > 0 else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 180, height: 180)
        let count = min(10, max(5, Int(ceil(duration))))
        var result: [UIImage] = []
        for index in 0..<count {
            let progress = (Double(index) + 0.5) / Double(count)
            let time = CMTime(seconds: duration * progress, preferredTimescale: 600)
            if let image = try? generator.copyCGImage(at: time, actualTime: nil) {
                result.append(UIImage(cgImage: image))
            }
        }
        return result
    }
}

private struct PreviewKey: Equatable {
    let url: URL
    let start: Double
    let length: Double
    let window: ClosedRange<Int>
    let fps: Int
}

private struct LockPreview: View {
    let clip: PreviewKey
    let onFailure: () -> Void
    @State private var frame: CGImage?

    var body: some View {
        Color.black.overlay {
            if let frame {
                Image(decorative: frame, scale: 1).resizable().scaledToFill()
                    .frame(width: 190 * 9 / 16, height: 190).clipped()
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: clip) {
            frame = nil
            do {
                // Decode only the small visible region after a drag has ended.
                try await Task.sleep(for: .milliseconds(120))
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: clip.url))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 680, height: 384)
                generator.requestedTimeToleranceBefore = .zero
                generator.requestedTimeToleranceAfter = .zero
                let start = CMTime(seconds: clip.start, preferredTimescale: 600)
                var images: [CGImage] = []
                for index in clip.window {
                    try Task.checkCancellation()
                    let offset = WallpaperTiming.sourceOffset(frame: index, window: clip.window, length: clip.length)
                    let time = CMTimeAdd(start, CMTime(seconds: offset, preferredTimescale: 60000))
                    let image = try await generator.image(at: time).image
                    try Task.checkCancellation()
                    if images.isEmpty { frame = image }
                    images.append(image)
                }
                while !Task.isCancelled {
                    for image in images {
                        frame = image
                        try await Task.sleep(for: .seconds(1.0 / Double(clip.fps)))
                    }
                    try await Task.sleep(for: .milliseconds(550))
                }
            } catch {
                if !Task.isCancelled { onFailure() }
            }
        }
    }
}

private enum Phase: Equatable {
    case ready, loading, converting, saving, completed, failed(String)

    var isWorking: Bool { self == .loading || self == .converting || self == .saving }
    func message(_ language: AppLanguage) -> String {
        switch self {
        case .ready: return language.t("local_processing")
        case .loading: return language.t("reading")
        case .converting: return language.t("creating")
        case .saving: return language.t("saving")
        case .completed: return language.t("saved")
        case let .failed(message): return message
        }
    }
    var symbol: String {
        switch self {
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .loading, .converting, .saving: return "arrow.triangle.2.circlepath"
        case .ready: return "lock.fill"
        }
    }
    func color(for colorScheme: ColorScheme) -> Color {
        switch self {
        case .completed: return .mint
        case .failed: return .red
        case .loading, .converting, .saving: return .cyan
        case .ready:
            return AppTheme.secondary(for: colorScheme)
        }
    }
}

private struct TrimFilmstrip: View {
    let thumbnails: [UIImage]
    let duration: TimeInterval
    let maximumClipDuration: TimeInterval
    @Binding var clipDuration: TimeInterval
    @Binding var clipStartTime: TimeInterval
    let scrub: (TimeInterval) -> Void
    let finish: () -> Void
    @State private var moveOrigin: TimeInterval?
    @State private var leftOrigin: (start: TimeInterval, length: TimeInterval)?
    @State private var rightOrigin: (start: TimeInterval, length: TimeInterval)?
    private let pointsPerSecond: CGFloat = 56

    var body: some View {
        GeometryReader { viewport in
            ScrollView(.horizontal, showsIndicators: false) {
                let timelineWidth = max(viewport.size.width, CGFloat(duration) * pointsPerSecond)
                timeline(width: timelineWidth, height: viewport.size.height)
            }
        }
        .frame(height: 76)
        .accessibilityLabel("视频片段选择器")
        .accessibilityValue("起始时间 \(String(format: "%.1f", clipStartTime)) 秒")
    }

    private func timeline(width: CGFloat, height: CGFloat) -> some View {
        let selectionWidth = max(1, CGFloat(clipDuration) * pointsPerSecond)
        let selectionOffset = min(max(0, width - selectionWidth), max(0, CGFloat(clipStartTime) * pointsPerSecond))

        return ZStack(alignment: .leading) {
            thumbnailStrip(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))

            Color.black.opacity(0.42)
                .mask {
                    HStack(spacing: 0) {
                        Rectangle().frame(width: selectionOffset)
                        Color.clear.frame(width: selectionWidth)
                        Rectangle()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .allowsHitTesting(false)

            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(.cyan, lineWidth: 3)
                .frame(width: selectionWidth, height: height)
                .contentShape(Rectangle())
                .gesture(moveGesture())
                .overlay(alignment: .leading) {
                    handle
                        .contentShape(Rectangle())
                        .gesture(leftHandleGesture())
                }
                .overlay(alignment: .trailing) {
                    handle
                        .contentShape(Rectangle())
                        .gesture(rightHandleGesture())
                }
                .offset(x: selectionOffset)
        }
        .frame(width: width, height: height)
    }

    private func thumbnailStrip(width: CGFloat, height: CGFloat) -> some View {
        HStack(spacing: 1) {
            if thumbnails.isEmpty {
                Rectangle().fill(.white.opacity(0.1))
            } else {
                ForEach(Array(thumbnails.enumerated()), id: \.offset) { _, image in
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: (width - CGFloat(thumbnails.count - 1)) / CGFloat(thumbnails.count), height: height)
                        .clipped()
                }
            }
        }
        .frame(width: width, height: height)
        .background(.white.opacity(0.08))
    }

    private var handle: some View {
        Capsule()
            .fill(.white)
            .frame(width: 4, height: 28)
            .frame(maxHeight: .infinity)
            .padding(.horizontal, 7)
            .shadow(color: .black.opacity(0.35), radius: 3)
    }

    private func moveGesture() -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                if moveOrigin == nil { moveOrigin = clipStartTime }
                let delta = TimeInterval(value.translation.width / pointsPerSecond)
                clipStartTime = min(
                    max(0, (moveOrigin ?? 0) + delta),
                    max(0, duration - clipDuration)
                )
                scrub(clipStartTime)
            }
            .onEnded { _ in
                moveOrigin = nil
                finish()
            }
    }

    private func leftHandleGesture() -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                if leftOrigin == nil { leftOrigin = (clipStartTime, clipDuration) }
                guard let origin = leftOrigin else { return }
                let rightEdge = origin.start + origin.length
                let delta = TimeInterval(value.translation.width / pointsPerSecond)
                let minimumStart = max(0, rightEdge - maximumClipDuration)
                let maximumStart = max(0, rightEdge - 1)
                let newStart = min(maximumStart, max(minimumStart, origin.start + delta))
                clipStartTime = newStart
                clipDuration = rightEdge - newStart
                scrub(clipStartTime)
            }
            .onEnded { _ in
                leftOrigin = nil
                finish()
            }
    }

    private func rightHandleGesture() -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                if rightOrigin == nil { rightOrigin = (clipStartTime, clipDuration) }
                guard let origin = rightOrigin else { return }
                let delta = TimeInterval(value.translation.width / pointsPerSecond)
                let newEnd = min(
                    max(origin.start + 1, origin.start + origin.length + delta),
                    min(duration, origin.start + maximumClipDuration)
                )
                clipDuration = newEnd - origin.start
                scrub(max(clipStartTime, clipStartTime + clipDuration - 1.0 / 600))
            }
            .onEnded { _ in
                rightOrigin = nil
                finish()
            }
    }
}
