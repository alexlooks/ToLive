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

struct ToLiveiOSView: View {
    @AppStorage("appLanguage") private var languageCode = AppLanguage.simplifiedChinese.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @State private var pickerItem: PhotosPickerItem?
    @State private var selectedVideo: VideoTransferable?
    @State private var duration: TimeInterval = 0
    @State private var clipDuration = 3.0
    @State private var clipStartTime = 0.0
    // 1.5× gives a more lively default while preserving the verified
    // two-second / 60 fps wallpaper container.
    @State private var wallpaperSpeed: WallpaperPlaybackSpeed = .oneAndHalf
    @State private var previewPlayer: AVPlayer?
    @State private var previewLoopObserver: Any?
    @State private var thumbnails: [UIImage] = []
    @State private var isScrubbing = false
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

            VStack(alignment: .leading, spacing: 28) {
                header
                content
                Spacer(minLength: 0)
                actionButtons
                statusLine
            }
            .padding(24)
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
        .onChange(of: wallpaperSpeed) { _, speed in
            let maximum = min(duration, speed.rawValue * 2)
            clipDuration = min(clipDuration, maximum)
            clipStartTime = min(clipStartTime, max(0, duration - clipDuration))
            updatePreviewRange()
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
                        Text("\(language.t("original")) \(timeText(duration))")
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
                            Label(language.t("preview"), systemImage: "livephoto")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("\(timeText(clipStartTime)) – \(timeText(clipStartTime + clipDuration))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(AppTheme.accent(for: colorScheme))
                        }
                        VideoPlayer(player: previewPlayer)
                            .frame(height: 190)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(alignment: .bottomTrailing) {
                                Text(language.t("loop"))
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

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(language.t("wallpaper_speed"))
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(language.t("wallpaper_speed_detail"))
                                .font(.caption)
                                .foregroundStyle(detailForeground)
                        }
                        Picker(language.t("wallpaper_speed"), selection: $wallpaperSpeed) {
                            ForEach(WallpaperPlaybackSpeed.allCases) { speed in
                                Text(speed.label).tag(speed)
                            }
                        }
                        .pickerStyle(.segmented)
                        Text(language.t("wallpaper_speed_hint"))
                            .font(.caption2)
                            .foregroundStyle(detailForeground)
                    }
                    .padding(.top, 4)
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
            selectedVideo = video
            duration = assetDuration
            clipDuration = min(wallpaperSpeed.rawValue * 2, max(1, assetDuration))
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
        phase = .converting
        Task {
            do {
                let resources = try await writer.createResources(
                    from: selectedVideo.url,
                    startTime: clipStartTime,
                    duration: clipDuration,
                    mode: mode,
                    wallpaperSpeed: mode == .wallpaper ? wallpaperSpeed.rawValue : 1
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
        previewLoopObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 20),
            queue: .main
        ) { _ in
            Task { @MainActor in
                guard !isScrubbing,
                      let currentPlayer = previewPlayer,
                      currentPlayer.rate > 0,
                      currentPlayer.currentTime().seconds >= clipStartTime + clipDuration - 0.05 else {
                    return
                }
                currentPlayer.seek(
                    to: CMTime(seconds: clipStartTime, preferredTimescale: 600),
                    toleranceBefore: .zero,
                    toleranceAfter: .zero
                )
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

    private func updatePreviewRange() {
        guard !isScrubbing, let previewPlayer else { return }
        let start = CMTime(seconds: clipStartTime, preferredTimescale: 600)
        previewPlayer.currentItem?.forwardPlaybackEndTime = .invalid
        previewPlayer.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
        previewPlayer.play()
    }

    private func removePreviewLoopObserver() {
        if let previewLoopObserver, let previewPlayer {
            previewPlayer.removeTimeObserver(previewLoopObserver)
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
