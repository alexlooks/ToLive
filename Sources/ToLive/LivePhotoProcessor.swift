@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

struct LivePhotoRequest: Sendable {
    let videoURL: URL
    let startTime: TimeInterval
    let duration: TimeInterval
}

struct LivePhotoResources: Sendable {
    let imageURL: URL
    let pairedVideoURL: URL
    let assetIdentifier: String
}

enum LivePhotoProcessorError: LocalizedError {
    case noVideoTrack
    case cannotCreateImage
    case cannotCreateImageDestination
    case videoExportUnavailable
    case photoLibraryAccessDenied
    case photoLibraryImportFailed

    var errorDescription: String? {
        switch self {
        case .noVideoTrack:
            return "所选文件没有可用的视频轨道。"
        case .cannotCreateImage:
            return "无法从视频创建封面帧。"
        case .cannotCreateImageDestination:
            return "无法创建封面图片文件。"
        case .videoExportUnavailable:
            return "无法使用系统编码器导出此视频。"
        case .photoLibraryAccessDenied:
            return "请在系统设置中允许 ToLive 向“照片”添加内容。"
        case .photoLibraryImportFailed:
            return "“照片”未能导入生成的资源。"
        }
    }
}

@MainActor
final class LivePhotoProcessor {
    func makeLivePhotoResources(request: LivePhotoRequest) async throws -> LivePhotoResources {
        let canAccessResource = request.videoURL.startAccessingSecurityScopedResource()
        defer {
            if canAccessResource {
                request.videoURL.stopAccessingSecurityScopedResource()
            }
        }

        let asset = AVURLAsset(url: request.videoURL)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard !tracks.isEmpty else { throw LivePhotoProcessorError.noVideoTrack }

        let identifier = UUID().uuidString.lowercased()
        let outputDirectory = try makeOutputDirectory()
        let photoURL = outputDirectory.appending(path: "IMG_\(identifier).jpg")
        let videoURL = outputDirectory.appending(path: "IMG_\(identifier).mov")
        let timeRange = CMTimeRange(
            start: CMTime(seconds: max(0, request.startTime), preferredTimescale: 600),
            duration: CMTime(seconds: max(1, request.duration), preferredTimescale: 600)
        )

        try await exportVideo(asset: asset, timeRange: timeRange, identifier: identifier, to: videoURL)
        try await createStillImage(asset: asset, timeRange: timeRange, identifier: identifier, to: photoURL)

        return LivePhotoResources(
            imageURL: photoURL,
            pairedVideoURL: videoURL,
            assetIdentifier: identifier
        )
    }

    func importIntoPhotoLibrary(_ resources: LivePhotoResources) async throws {
        let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard authorization == .authorized || authorization == .limited else {
            throw LivePhotoProcessorError.photoLibraryAccessDenied
        }

        try await withCheckedThrowingContinuation { continuation in
            PHPhotoLibrary.shared().performChanges({
                let creationRequest = PHAssetCreationRequest.forAsset()
                creationRequest.addResource(with: .photo, fileURL: resources.imageURL, options: nil)
                creationRequest.addResource(with: .pairedVideo, fileURL: resources.pairedVideoURL, options: nil)
            }, completionHandler: { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? LivePhotoProcessorError.photoLibraryImportFailed)
                }
            })
        }
    }

    private func makeOutputDirectory() throws -> URL {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory
            .appending(path: "ToLive")
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func exportVideo(
        asset: AVAsset,
        timeRange: CMTimeRange,
        identifier: String,
        to outputURL: URL
    ) async throws {
        guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw LivePhotoProcessorError.videoExportUnavailable
        }

        let contentIdentifier = AVMutableMetadataItem()
        contentIdentifier.keySpace = .quickTimeMetadata
        contentIdentifier.key = AVMetadataKey.quickTimeMetadataKeyContentIdentifier.rawValue as NSString
        contentIdentifier.value = identifier as NSString

        exportSession.outputURL = outputURL
        exportSession.outputFileType = .mov
        exportSession.timeRange = timeRange
        exportSession.metadata = [contentIdentifier]
        try await exportSession.export(to: outputURL, as: .mov)
    }

    private func createStillImage(
        asset: AVAsset,
        timeRange: CMTimeRange,
        identifier: String,
        to outputURL: URL
    ) async throws {
        let imageGenerator = AVAssetImageGenerator(asset: asset)
        imageGenerator.appliesPreferredTrackTransform = true
        let midpoint = CMTimeAdd(timeRange.start, CMTimeMultiplyByFloat64(timeRange.duration, multiplier: 0.5))
        let image = try await imageGenerator.image(at: midpoint).image

        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw LivePhotoProcessorError.cannotCreateImageDestination
        }

        // MakerApple key 17 carries the identifier matched by the MOV metadata.
        let metadata: [CFString: Any] = [
            kCGImagePropertyMakerAppleDictionary: [17: identifier]
        ]
        CGImageDestinationAddImage(destination, image, metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw LivePhotoProcessorError.cannotCreateImage
        }
    }
}
