@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Photos
import UIKit
import UniformTypeIdentifiers

struct iOSLivePhotoResources: Sendable {
    let imageURL: URL
    let videoURL: URL
}

enum LivePhotoExportMode: Sendable {
    case livePhoto
    case wallpaper

    var maximumDuration: TimeInterval {
        switch self {
        case .livePhoto: return 3
        // A 2× wallpaper can contain four seconds of source footage, even
        // though the final paired video remains the compatible two seconds.
        case .wallpaper: return 4
        }
    }
}

enum iOSLivePhotoError: LocalizedError {
    case noVideoTrack
    case cannotExport
    case cannotCreateCover
    case photoAccessDenied
    case photoImportFailed

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: return AppLanguage.current.t("error_no_video")
        case .cannotExport: return AppLanguage.current.t("error_export")
        case .cannotCreateCover: return AppLanguage.current.t("error_cover")
        case .photoAccessDenied: return AppLanguage.current.t("error_permission")
        case .photoImportFailed: return AppLanguage.current.t("error_import")
        }
    }
}

// This type has no mutable stored state. Its work is intentionally performed
// off the main actor because Photos invokes its transaction block on a private
// serial queue.
final class LivePhotoWriter: @unchecked Sendable {
    // 120 complete frames at 60 fps: exactly two seconds. This is the
    // longest format verified to remain selectable as a moving wallpaper.
    private let wallpaperDuration = CMTime(value: 120, timescale: 60)
    func createResources(
        from inputURL: URL,
        startTime: TimeInterval,
        duration: TimeInterval,
        mode: LivePhotoExportMode,
        wallpaperSpeed: Double = 1
    ) async throws -> iOSLivePhotoResources {
        let asset = AVURLAsset(url: inputURL)
        guard try await !asset.loadTracks(withMediaType: .video).isEmpty else {
            throw iOSLivePhotoError.noVideoTrack
        }

        let identifier = UUID().uuidString.lowercased()
        let folder = URL.temporaryDirectory.appending(path: "ToLive-\(identifier)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let imageURL = folder.appending(path: "IMG_\(identifier).jpg")
        let videoURL = folder.appending(path: "IMG_\(identifier).mov")
        let timeRange = CMTimeRange(
            start: CMTime(seconds: max(0, startTime), preferredTimescale: 600),
            duration: CMTime(seconds: min(mode.maximumDuration, max(1, duration)), preferredTimescale: 600)
        )

        if mode == .wallpaper {
            let normalizedURL = folder.appending(path: "normalized.mov")
            defer { try? FileManager.default.removeItem(at: normalizedURL) }
            try await normalizeWallpaper(
                asset: asset,
                range: timeRange,
                playbackSpeed: wallpaperSpeed,
                output: normalizedURL
            )
            let normalized = AVURLAsset(url: normalizedURL)
            let normalizedRange = CMTimeRange(start: .zero, duration: try await normalized.load(.duration))
            try await exportVideo(asset: normalized, timeRange: normalizedRange, identifier: identifier, outputURL: videoURL, mode: mode)
            guard let templateURL = Bundle.main.url(forResource: "WallpaperMetadata", withExtension: "mov") else {
                throw iOSLivePhotoError.cannotExport
            }
            let templateDuration = try await AVURLAsset(url: templateURL).load(.duration).seconds
            guard templateDuration.isFinite, templateDuration > 0.5 else { throw iOSLivePhotoError.cannotExport }
            try await makeCover(asset: normalized, timeRange: normalizedRange, identifier: identifier, outputURL: imageURL, coverTime: CMTime(seconds: 0.5, preferredTimescale: 600))
        } else {
            try await exportVideo(asset: asset, timeRange: timeRange, identifier: identifier, outputURL: videoURL, mode: mode)
            try await makeCover(asset: asset, timeRange: timeRange, identifier: identifier, outputURL: imageURL)
        }
        return iOSLivePhotoResources(imageURL: imageURL, videoURL: videoURL)
    }

    private func normalizeWallpaper(
        asset: AVAsset,
        range: CMTimeRange,
        playbackSpeed: Double,
        output: URL
    ) async throws {
        guard let source = try await asset.loadTracks(withMediaType: .video).first else {
            throw iOSLivePhotoError.noVideoTrack
        }
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw iOSLivePhotoError.cannotExport
        }
        let available = try await asset.load(.duration)
        let requestedSourceDuration = CMTimeMultiplyByFloat64(
            wallpaperDuration,
            multiplier: min(2, max(1, playbackSpeed))
        )
        let requestedEnd = CMTimeAdd(range.start, requestedSourceDuration)
        let end = CMTimeMinimum(CMTimeMinimum(CMTimeRangeGetEnd(range), requestedEnd), available)
        let selected = CMTimeRange(start: range.start, end: end)
        guard selected.duration.seconds > 0 else { throw iOSLivePhotoError.cannotExport }
        try track.insertTimeRange(selected, of: source, at: .zero)
        // Preserve the selected action and retime metadata to match the output.
        let targetDuration = wallpaperDuration
        track.scaleTimeRange(CMTimeRange(start: .zero, duration: selected.duration), toDuration: targetDuration)
        let size = try await source.load(.naturalSize)
        let transform = try await source.load(.preferredTransform)
        let bounds = CGRect(origin: .zero, size: size).applying(transform)
        guard bounds.width > 0, bounds.height > 0 else { throw iOSLivePhotoError.cannotExport }
        let scale = max(1080 / bounds.width, 1920 / bounds.height)
        let fitted = transform
            .concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: (1080 - bounds.width * scale) / 2, y: (1920 - bounds.height * scale) / 2))
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(fitted, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: targetDuration)
        instruction.layerInstructions = [layer]
        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = CGSize(width: 1080, height: 1920)
        videoComposition.frameDuration = CMTime(value: 1, timescale: 60)
        videoComposition.instructions = [instruction]
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHEVCHighestQuality) else {
            throw iOSLivePhotoError.cannotExport
        }
        exporter.videoComposition = videoComposition
        try await exporter.export(to: output, as: .mov)
    }

    func saveToPhotoLibrary(_ resources: iOSLivePhotoResources) async throws {
        let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard authorization == .authorized || authorization == .limited else {
            throw iOSLivePhotoError.photoAccessDenied
        }

        try await withCheckedThrowingContinuation { continuation in
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, fileURL: resources.imageURL, options: nil)
                let videoOptions = PHAssetResourceCreationOptions()
                videoOptions.shouldMoveFile = true
                request.addResource(with: .pairedVideo, fileURL: resources.videoURL, options: videoOptions)
            }, completionHandler: { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? iOSLivePhotoError.photoImportFailed)
                }
            })
        }
    }

    private func exportVideo(asset: AVAsset, timeRange: CMTimeRange, identifier: String, outputURL: URL, mode: LivePhotoExportMode) async throws {
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw iOSLivePhotoError.cannotExport
        }

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = timeRange
        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { throw iOSLivePhotoError.cannotExport }
        reader.add(videoOutput)

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil)
        videoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput) else { throw iOSLivePhotoError.cannotExport }
        writer.add(videoInput)

        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let audioOutput: AVAssetReaderTrackOutput?
        let audioInput: AVAssetWriterInput?
        if let audioTrack = audioTracks.first {
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil)
            input.expectsMediaDataInRealTime = false
            guard reader.canAdd(output), writer.canAdd(input) else { throw iOSLivePhotoError.cannotExport }
            reader.add(output)
            writer.add(input)
            audioOutput = output
            audioInput = input
        } else {
            audioOutput = nil
            audioInput = nil
        }

        let contentIdentifier = AVMutableMetadataItem()
        contentIdentifier.keySpace = .quickTimeMetadata
        contentIdentifier.key = AVMetadataKey.quickTimeMetadataKeyContentIdentifier.rawValue as NSString
        contentIdentifier.value = identifier as NSString
        contentIdentifier.dataType = "com.apple.metadata.datatype.UTF-8"
        writer.metadata = [contentIdentifier]

        var wallpaperMetadataReader: AVAssetReader?
        var stillAdaptor: AVAssetWriterInputMetadataAdaptor?
        var wallpaperMetadataPairs: [(AVAssetReaderTrackOutput, AVAssetWriterInput)] = []
        if mode == .wallpaper {
            guard let metadataURL = Bundle.main.url(forResource: "WallpaperMetadata", withExtension: "mov") else {
                throw iOSLivePhotoError.cannotExport
            }
            let templateAsset = AVURLAsset(url: metadataURL)
            let templateDuration = try await templateAsset.load(.duration)
            guard templateDuration.seconds.isFinite, templateDuration.seconds > 0.5 else {
                throw iOSLivePhotoError.cannotExport
            }
            let metadataReader = try AVAssetReader(asset: templateAsset)
            for track in try await templateAsset.loadTracks(withMediaType: .metadata) {
                let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
                let formats = try await track.load(.formatDescriptions)
                let input = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: formats.first)
                guard metadataReader.canAdd(output), writer.canAdd(input) else { throw iOSLivePhotoError.cannotExport }
                metadataReader.add(output)
                writer.add(input)
                wallpaperMetadataPairs.append((output, input))
            }
            wallpaperMetadataReader = metadataReader
        } else {
            let metadataAdaptor = makeStillImageTimeAdaptor()
            guard writer.canAdd(metadataAdaptor.assetWriterInput) else { throw iOSLivePhotoError.cannotExport }
            writer.add(metadataAdaptor.assetWriterInput)
            stillAdaptor = metadataAdaptor
        }

        guard writer.startWriting(), reader.startReading(), wallpaperMetadataReader?.startReading() ?? true else { throw iOSLivePhotoError.cannotExport }
        writer.startSession(atSourceTime: timeRange.start)
        if let metadataAdaptor = stillAdaptor {
            let stillImageTime = CMTimeAdd(timeRange.start, CMTimeMultiplyByFloat64(timeRange.duration, multiplier: 0.5))
            let stillTimeItem = AVMutableMetadataItem()
            stillTimeItem.keySpace = AVMetadataKeySpace(rawValue: "mdta")
            stillTimeItem.key = "com.apple.quicktime.still-image-time" as NSString
            stillTimeItem.value = 0 as NSNumber
            stillTimeItem.dataType = "com.apple.metadata.datatype.int8"
            let frameDuration = CMTime(value: 1, timescale: 30)
            guard metadataAdaptor.append(AVTimedMetadataGroup(items: [stillTimeItem], timeRange: CMTimeRange(start: stillImageTime, duration: frameDuration))) else {
                throw iOSLivePhotoError.cannotExport
            }
            metadataAdaptor.assetWriterInput.markAsFinished()
        }

        try await copyTracks(
            reader: reader,
            writer: writer,
            tracks: [(videoOutput, videoInput)] + (audioOutput.flatMap { output in audioInput.map { (output, $0) } }.map { [$0] } ?? []) + wallpaperMetadataPairs,
            metadataEnd: mode == .wallpaper ? timeRange.duration : nil
        )
        if wallpaperMetadataReader?.status == .failed {
            throw wallpaperMetadataReader?.error ?? iOSLivePhotoError.cannotExport
        }
    }

    private func makeStillImageTimeAdaptor() -> AVAssetWriterInputMetadataAdaptor {
        let specification: NSDictionary = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as NSString: "mdta/com.apple.quicktime.still-image-time",
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as NSString: "com.apple.metadata.datatype.int8"
        ]
        var formatDescription: CMFormatDescription?
        CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
            allocator: kCFAllocatorDefault,
            metadataType: kCMMetadataFormatType_Boxed,
            metadataSpecifications: [specification] as CFArray,
            formatDescriptionOut: &formatDescription
        )
        let input = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: formatDescription)
        return AVAssetWriterInputMetadataAdaptor(assetWriterInput: input)
    }

    private func copyTracks(
        reader: AVAssetReader,
        writer: AVAssetWriter,
        tracks: [(AVAssetReaderTrackOutput, AVAssetWriterInput)],
        metadataEnd: CMTime? = nil
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            let group = DispatchGroup()
            let queue = DispatchQueue(label: "cn.iamlook.tolive.remux", attributes: .concurrent)

            for (output, input) in tracks {
                group.enter()
                var lastMotionSample: CMSampleBuffer?
                input.requestMediaDataWhenReady(on: queue) {
                    while input.isReadyForMoreMediaData {
                        var next = output.copyNextSampleBuffer()
                        // Preserve the template's 60 Hz cadence; never stretch the still marker.
                        if next == nil, let previous = lastMotionSample, let metadataEnd {
                            let step = CMTime(value: 1, timescale: 60)
                            let timestamp = CMTimeAdd(CMSampleBufferGetPresentationTimeStamp(previous), step)
                            if CMTimeCompare(CMTimeAdd(timestamp, step), metadataEnd) <= 0 {
                                var timing = CMSampleTimingInfo(duration: step, presentationTimeStamp: timestamp, decodeTimeStamp: .invalid)
                                let status = CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: previous, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &next)
                                if status != noErr {
                                    writer.cancelWriting()
                                }
                            }
                        }
                        guard let sample = next else {
                            input.markAsFinished()
                            group.leave()
                            return
                        }
                        if input.mediaType == .metadata, CMSampleBufferGetTotalSampleSize(sample) == 144 {
                            lastMotionSample = sample
                        }
                        if !input.append(sample) {
                            reader.cancelReading()
                            input.markAsFinished()
                            group.leave()
                            return
                        }
                    }
                }
            }

            group.notify(queue: queue) {
                writer.finishWriting {
                    if writer.status == .completed && reader.status != .failed {
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: writer.error ?? reader.error ?? iOSLivePhotoError.cannotExport)
                    }
                }
            }
        }
    }

    private func makeCover(asset: AVAsset, timeRange: CMTimeRange, identifier: String, outputURL: URL, coverTime: CMTime? = nil) async throws {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let midpoint = coverTime ?? CMTimeAdd(timeRange.start, CMTimeMultiplyByFloat64(timeRange.duration, multiplier: 0.5))
        let image = try await generator.image(at: midpoint).image

        // AVAssetImageGenerator frames are backed by a pixel buffer which ImageIO
        // can sometimes fail to encode directly on device. Encode it through UIKit
        // first, then use ImageIO only to add the Live Photo pairing metadata.
        guard let jpegData = UIImage(cgImage: image).jpegData(compressionQuality: 0.95) else {
            throw iOSLivePhotoError.cannotCreateCover
        }
        let untaggedURL = outputURL.deletingLastPathComponent().appending(path: "untagged-\(identifier).jpg")
        try jpegData.write(to: untaggedURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: untaggedURL) }

        guard let source = CGImageSourceCreateWithURL(untaggedURL as CFURL, nil),
              let destination = CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw iOSLivePhotoError.cannotCreateCover
        }
        // ImageIO expects MakerApple tag keys as strings. Its JPEG writer parses
        // the key as an integer internally; NSNumber keys cause an Objective-C
        // exception on iOS.
        let makerAppleProperties: [String: Any] = ["17": identifier]
        let properties: [CFString: Any] = [
            kCGImagePropertyMakerAppleDictionary: makerAppleProperties
        ]
        CGImageDestinationAddImageFromSource(destination, source, 0, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination),
              let size = try? outputURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 1_000 else {
            throw iOSLivePhotoError.cannotCreateCover
        }
    }
}
