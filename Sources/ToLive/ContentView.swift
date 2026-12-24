import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var selectedVideoURL: URL?
    @State private var videoDuration: TimeInterval = 0
    @State private var startTime: Double = 0
    @State private var clipDuration: Double = 3
    @State private var conversionState: ConversionState = .idle
    @State private var isHoveringImport = false

    private let processor = LivePhotoProcessor()

    var body: some View {
        ZStack {
            background

            VStack(alignment: .leading, spacing: 0) {
                header
                Divider().overlay(.white.opacity(0.1))
                workspace
                statusBar
            }
            .background(.ultraThinMaterial.opacity(0.72))
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(.white.opacity(0.14), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.36), radius: 28, y: 18)
            .padding(30)
        }
        .frame(width: 660, height: 650)
        .preferredColorScheme(.dark)
    }

    private var background: some View {
        LinearGradient(
            colors: [Color(red: 0.025, green: 0.035, blue: 0.07), Color(red: 0.045, green: 0.055, blue: 0.1)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay(alignment: .topTrailing) {
            Circle()
                .fill(Color.cyan.opacity(0.16))
                .frame(width: 400)
                .blur(radius: 72)
                .offset(x: 140, y: -180)
        }
        .overlay(alignment: .bottomLeading) {
            Circle()
                .fill(Color.indigo.opacity(0.2))
                .frame(width: 330)
                .blur(radius: 86)
                .offset(x: -130, y: 170)
        }
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.cyan, .blue, .indigo],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "livephoto")
                    .font(.system(size: 24, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white)
            }
            .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 3) {
                Text("ToLive")
                    .font(.system(size: 25, weight: .bold, design: .rounded))
                Text("VIDEO → LIVE PHOTO")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .tracking(1.4)
                    .foregroundStyle(.cyan.opacity(0.9))
            }

            Spacer()

            Label("本地处理", systemImage: "lock.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.72))
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(.white.opacity(0.07), in: Capsule())
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
    }

    @ViewBuilder
    private var workspace: some View {
        VStack(alignment: .leading, spacing: 20) {
            if selectedVideoURL == nil {
                importArea
            } else {
                selectedVideo
                timingControls
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var importArea: some View {
        Button(action: chooseVideo) {
            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(.cyan.opacity(0.14))
                        .frame(width: 74, height: 74)
                    Image(systemName: "arrow.up.video.fill")
                        .font(.system(size: 28, weight: .medium))
                        .foregroundStyle(.cyan)
                }
                Text("选择视频")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                Text("支持 MP4、MOV 和 M4V\n视频仅在你的 Mac 上处理")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }
            .frame(maxWidth: .infinity, minHeight: 320)
            .background(.white.opacity(isHoveringImport ? 0.09 : 0.045))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        isHoveringImport ? .cyan.opacity(0.7) : .white.opacity(0.14),
                        style: StrokeStyle(lineWidth: 1, dash: [6, 6])
                    )
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHoveringImport = $0 }
    }

    private var selectedVideo: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.white.opacity(0.08))
                Image(systemName: "film.stack.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.cyan)
            }
            .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 4) {
                Text(selectedVideoURL?.lastPathComponent ?? "")
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("原片 \(timeText(videoDuration))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("更换", action: chooseVideo)
                .buttonStyle(.borderless)
                .foregroundStyle(.cyan)
        }
        .padding(14)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var timingControls: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("编辑片段")
                .font(.system(size: 15, weight: .semibold))

            timelineControl(title: "开始", value: $startTime, range: 0...maximumStartTime)
            timelineControl(title: "时长", value: $clipDuration, range: 1...maximumClipDuration)

            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.cyan)
                Text("封面取自片段的中间帧，动态片段最长 3 秒。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 2)
        }
        .padding(20)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func timelineControl(title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 14) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, alignment: .leading)
                .foregroundStyle(.secondary)
            Slider(value: value, in: range, step: 0.1)
                .tint(.cyan)
            Text(timeText(value.wrappedValue))
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.86))
                .frame(width: 56, alignment: .trailing)
        }
    }

    private var statusBar: some View {
        HStack(spacing: 12) {
            Image(systemName: statusSymbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(statusColor)
                .frame(width: 20)
            Text(conversionState.statusText)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(1)
            Spacer()
            Button(action: convertVideo) {
                HStack(spacing: 8) {
                    if isProcessing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.down.to.line.compact")
                    }
                    Text(isProcessing ? "处理中" : "导入到“照片”")
                }
                .font(.system(size: 13, weight: .bold))
                .padding(.horizontal, 15)
                .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            .foregroundStyle(selectedVideoURL == nil ? .white.opacity(0.32) : .black)
            .background(selectedVideoURL == nil ? .white.opacity(0.08) : .cyan, in: Capsule())
            .disabled(selectedVideoURL == nil || isProcessing)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
        .background(.black.opacity(0.15))
    }

    private var isProcessing: Bool {
        switch conversionState {
        case .preparing, .exporting, .importing:
            return true
        default:
            return false
        }
    }

    private var maximumStartTime: Double {
        max(0, videoDuration - clipDuration)
    }

    private var maximumClipDuration: Double {
        min(3, max(1, videoDuration))
    }

    private var statusColor: Color {
        switch conversionState {
        case .failed:
            return .red
        case .completed:
            return .mint
        case .preparing, .exporting, .importing:
            return .cyan
        case .idle:
            return .white.opacity(0.48)
        }
    }

    private var statusSymbol: String {
        switch conversionState {
        case .failed:
            return "exclamationmark.triangle.fill"
        case .completed:
            return "checkmark.circle.fill"
        case .preparing, .exporting, .importing:
            return "arrow.triangle.2.circlepath"
        case .idle:
            return "circle.fill"
        }
    }

    private func chooseVideo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .movie]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        selectedVideoURL = url
        Task { await loadVideoDuration(url) }
    }

    @MainActor
    private func loadVideoDuration(_ url: URL) async {
        let asset = AVURLAsset(url: url)
        let duration = try? await asset.load(.duration)
        videoDuration = duration?.seconds ?? 0
        clipDuration = min(3, max(1, videoDuration))
        startTime = 0
        conversionState = .idle
    }

    private func convertVideo() {
        guard let selectedVideoURL else { return }
        conversionState = .preparing

        Task {
            do {
                let request = LivePhotoRequest(
                    videoURL: selectedVideoURL,
                    startTime: startTime,
                    duration: clipDuration
                )
                conversionState = .exporting
                let output = try await processor.makeLivePhotoResources(request: request)
                conversionState = .importing
                try await processor.importIntoPhotoLibrary(output)
                conversionState = .completed
            } catch {
                conversionState = .failed("转换失败：\(error.localizedDescription)")
            }
        }
    }

    private func timeText(_ seconds: Double) -> String {
        String(format: "%.1f 秒", seconds)
    }
}
