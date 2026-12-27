@preconcurrency import AVFoundation
import CoreGraphics
import CoreImage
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

struct WallpaperTiming: Sendable {
    static let rates = [10, 12, 15, 20, 24, 30, 60]
    static let covers = [500, 1000, 1500]
    let fps: Int
    let coverMilliseconds: Int
    var duration: CMTime { CMTime(value: Int64(2 * fps), timescale: Int32(fps)) }
    // At 15 fps a half-second falls between frames. Use the frame visible
    // at that instant for both the JPEG and the still-image-time marker.
    var coverFrame: Int { fps * coverMilliseconds / 1000 }
    var coverTime: CMTime { CMTime(value: Int64(coverFrame), timescale: Int32(fps)) }
    // Empirical estimate from wake tests, not an iOS playback guarantee.
    var estimatedWindow: ClosedRange<Int> { max(0, coverFrame - 13)...coverFrame }

    static func sourceOffset(frame: Int, window: ClosedRange<Int>, length: Double) -> Double {
        let span = max(1, window.upperBound - window.lowerBound)
        let elapsed = min(span, max(0, frame - window.lowerBound))
        // The right edge of the trim range is exclusive.
        return Double(elapsed) / Double(span) * max(0, length - 1.0 / 60000)
    }

    init(fps: Int = 60, coverMilliseconds: Int = 500) {
        self.fps = Self.rates.contains(fps) ? fps : 60
        self.coverMilliseconds = Self.covers.contains(coverMilliseconds) ? coverMilliseconds : 500
    }
}

// This type has no mutable stored state. Its work is intentionally performed
// off the main actor because Photos invokes its transaction block on a private
// serial queue.
final class LivePhotoWriter: @unchecked Sendable {
    func createResources(
        from inputURL: URL,
        startTime: TimeInterval,
        duration: TimeInterval,
        mode: LivePhotoExportMode,
        wallpaperSpeed: Double = 1,
        motionWindow: ClosedRange<Int>? = nil,
        timing: WallpaperTiming = WallpaperTiming(),
        calibration: Bool = false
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
            duration: CMTime(seconds: min(mode.maximumDuration, max(mode == .wallpaper ? 0 : 1, duration)), preferredTimescale: 60000)
        )

        if mode == .wallpaper {
            if let window = motionWindow {
                guard window.lowerBound >= 0, window.lowerBound < window.upperBound,
                      window.upperBound < timing.fps * 2 else { throw iOSLivePhotoError.cannotExport }
            }
            let normalizedURL = folder.appending(path: "normalized.mov")
            defer { try? FileManager.default.removeItem(at: normalizedURL) }
            try await normalizeWallpaper(
                asset: asset,
                range: timeRange,
                playbackSpeed: wallpaperSpeed,
                wallpaperDuration: timing.duration,
                motionWindow: motionWindow,
                calibration: calibration,
                output: normalizedURL
            )
            let normalized = AVURLAsset(url: normalizedURL)
            let normalizedRange = CMTimeRange(start: .zero, duration: try await normalized.load(.duration))
            guard normalizedRange.duration == timing.duration else { throw iOSLivePhotoError.cannotExport }
            try await exportVideo(asset: normalized, timeRange: normalizedRange, identifier: identifier, outputURL: videoURL, mode: mode, timing: timing)
            try await makeCover(asset: normalized, timeRange: normalizedRange, identifier: identifier, outputURL: imageURL, coverTime: timing.coverTime)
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
        wallpaperDuration: CMTime,
        motionWindow: ClosedRange<Int>?,
        calibration: Bool,
        output: URL
    ) async throws {
        guard let source = try await asset.loadTracks(withMediaType: .video).first else {
            throw iOSLivePhotoError.noVideoTrack
        }
        let speed = min(2, max(1, playbackSpeed))
        let available = try await source.load(.timeRange)
        let selected = CMTimeRangeGetIntersection(range, otherRange: available)
        guard selected.duration.seconds.isFinite, selected.duration.seconds > 0 else {
            throw iOSLivePhotoError.cannotExport
        }
        let size = try await source.load(.naturalSize)
        let transform = try await source.load(.preferredTransform)
        let bounds = CGRect(origin: .zero, size: size).applying(transform)
        guard bounds.width > 0, bounds.height > 0 else { throw iOSLivePhotoError.cannotExport }
        let scale = max(1080 / bounds.width, 1920 / bounds.height)
        let fitted = transform
            .concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: (1080 - bounds.width * scale) / 2, y: (1920 - bounds.height * scale) / 2))
        // Sample by presentation time, including variable-frame-rate sources.
        // Keep only two decoded frames in memory and restart for short selections.
        func openReader() throws -> (AVAssetReader, AVAssetReaderTrackOutput) {
            let reader = try AVAssetReader(asset: asset)
            let frames = AVAssetReaderTrackOutput(track: source, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            reader.timeRange = selected
            guard reader.canAdd(frames) else { throw iOSLivePhotoError.cannotExport }
            reader.add(frames)
            guard reader.startReading() else { throw reader.error ?? iOSLivePhotoError.cannotExport }
            return (reader, frames)
        }
        let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: 1080, AVVideoHeightKey: 1920,
            AVVideoCompressionPropertiesKey: [AVVideoExpectedSourceFrameRateKey: Int(wallpaperDuration.timescale),
                                               AVVideoAllowFrameReorderingKey: false,
                                               AVVideoAverageBitRateKey: 16_000_000]
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 1080, kCVPixelBufferHeightKey as String: 1920,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]])
        guard writer.canAdd(input) else { throw iOSLivePhotoError.cannotExport }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? iOSLivePhotoError.cannotExport }
        writer.startSession(atSourceTime: .zero)
        defer { if writer.status == .writing { writer.cancelWriting() } }
        guard let pool = adaptor.pixelBufferPool else { throw iOSLivePhotoError.cannotExport }
        let context = CIContext(options: [.cacheIntermediates: false])
        let canvas = CGRect(x: 0, y: 0, width: 1080, height: 1920)
        // The track transform uses top-left coordinates, Core Image uses bottom-left.
        let transformCI = CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -size.height)
            .concatenating(fitted).concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 1920))
        var (reader, frames) = try openReader()
        defer { reader.cancelReading() }
        var current = frames.copyNextSampleBuffer()
        var next = frames.copyNextSampleBuffer()
        var previousOffset = -1.0
        // Compare the local source frame interval with the actual sampling step.
        // Fitting a clip to a small window can skip several source frames per output.
        let actionLength = min(selected.duration.seconds, wallpaperDuration.seconds * speed)
        let samplingStep = motionWindow.map {
            actionLength / Double(max(1, $0.upperBound - $0.lowerBound))
        } ?? (speed / Double(wallpaperDuration.timescale))
        for index in 0..<wallpaperDuration.value {
            try Task.checkCancellation()
            let pts = CMTime(value: index, timescale: wallpaperDuration.timescale)
            let offset: Double
            if let window = motionWindow {
                // Map the action once into the visible frames, holding both endpoints.
                offset = WallpaperTiming.sourceOffset(frame: Int(index), window: window, length: actionLength)
            } else {
                offset = (pts.seconds * speed).truncatingRemainder(dividingBy: selected.duration.seconds)
            }
            if offset < previousOffset {
                reader.cancelReading()
                (reader, frames) = try openReader()
                current = frames.copyNextSampleBuffer()
                next = frames.copyNextSampleBuffer()
            }
            previousOffset = offset
            let time = selected.start.seconds + offset
            while let candidate = next, candidate.presentationTimeStamp.seconds <= time + 0.000001 {
                current = candidate
                next = frames.copyNextSampleBuffer()
            }
            guard reader.status != .failed, let current, let image = current.imageBuffer else {
                throw reader.error ?? iOSLivePhotoError.cannotExport
            }
            let deadline = ContinuousClock.now + .seconds(10)
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, ContinuousClock.now < deadline else {
                    throw writer.error ?? iOSLivePhotoError.cannotExport
                }
                try await Task.sleep(for: .milliseconds(2))
            }
            try autoreleasepool {
                var pixel: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixel) == kCVReturnSuccess,
                      let pixel else { throw iOSLivePhotoError.cannotExport }
                var frame = CIImage(cvPixelBuffer: image)
                if let next, let following = next.imageBuffer {
                    let interval = next.presentationTimeStamp.seconds - current.presentationTimeStamp.seconds
                    if interval > samplingStep + 0.00001, interval < 0.1 {
                        let weight = (time - current.presentationTimeStamp.seconds) / interval
                        if weight > 0.001 && weight < 1 {
                            frame = frame.applyingFilter("CIDissolveTransition", parameters: [
                                kCIInputTargetImageKey: CIImage(cvPixelBuffer: following), kCIInputTimeKey: weight])
                        }
                    }
                }
                var rendered = frame.transformed(by: transformCI)
                if calibration {
                    let label = String(format: "#%03d  +%04d ms", Int(index), Int((offset * 1000).rounded()))
                    guard let text = CIFilter(name: "CITextImageGenerator", parameters: [
                        "inputText": label, "inputFontName": "Menlo-Bold", "inputFontSize": 82.0
                    ])?.outputImage else { throw iOSLivePhotoError.cannotExport }
                    let plate = CIImage(color: .white).cropped(to: CGRect(x: 110, y: 860, width: 860, height: 200))
                    let mark = text.transformed(by: CGAffineTransform(translationX: 540 - text.extent.midX,
                                                                      y: 960 - text.extent.midY))
                    rendered = mark.composited(over: plate).composited(over: rendered)
                }
                context.render(rendered, to: pixel, bounds: canvas,
                               colorSpace: CGColorSpaceCreateDeviceRGB())
                guard adaptor.append(pixel, withPresentationTime: pts) else {
                    throw writer.error ?? iOSLivePhotoError.cannotExport
                }
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: wallpaperDuration)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? iOSLivePhotoError.cannotExport }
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

    private func exportVideo(asset: AVAsset, timeRange: CMTimeRange, identifier: String, outputURL: URL, mode: LivePhotoExportMode, timing: WallpaperTiming? = nil) async throws {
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
            metadataEnd: timing?.duration,
            wallpaperCover: timing?.coverTime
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
        metadataEnd: CMTime? = nil,
        wallpaperCover: CMTime? = nil
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            let group = DispatchGroup()
            let queue = DispatchQueue(label: "cn.iamlook.tolive.remux", attributes: .concurrent)

            for (output, input) in tracks {
                group.enter()
                var motionTemplate: CMSampleBuffer?
                var motionIndex: Int64 = 0
                input.requestMediaDataWhenReady(on: queue) {
                    while input.isReadyForMoreMediaData {
                        var next = output.copyNextSampleBuffer()
                        // The bundled motion samples are identical. Rebuild their timeline
                        // from zero and keep the separate still marker aligned with the JPEG.
                        if input.mediaType == .metadata, let metadataEnd {
                            // Reader emits zero-sample edit events before actual metadata.
                            // Rebuild timestamps explicitly, including the still marker.
                            if let original = next {
                                if original.numSamples == 0 { continue }
                                if original.totalSampleSize == 144 {
                                    motionTemplate = original
                                } else {
                                    var timing = CMSampleTimingInfo(duration: original.duration,
                                        presentationTimeStamp: wallpaperCover ?? original.outputPresentationTimeStamp,
                                        decodeTimeStamp: .invalid)
                                    guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault,
                                        sampleBuffer: original, sampleTimingEntryCount: 1,
                                        sampleTimingArray: &timing, sampleBufferOut: &next) == noErr else {
                                        writer.cancelWriting()
                                        group.leave()
                                        return
                                    }
                                }
                            }
                            if let template = motionTemplate {
                                let pts = CMTime(value: motionIndex, timescale: metadataEnd.timescale)
                                next = nil
                                if pts < metadataEnd {
                                    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: metadataEnd.timescale),
                                        presentationTimeStamp: pts, decodeTimeStamp: .invalid)
                                    // A timing-only copy retains the template's leading trim.
                                    var size = template.totalSampleSize
                                    if CMSampleBufferCreateReady(allocator: kCFAllocatorDefault,
                                        dataBuffer: template.dataBuffer, formatDescription: template.formatDescription,
                                        sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                        sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &next) != noErr {
                                        writer.cancelWriting()
                                    }
                                    motionIndex += 1
                                }
                            }
                        }
                        guard let sample = next else {
                            input.markAsFinished()
                            group.leave()
                            return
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
                if let metadataEnd, writer.status == .writing { writer.endSession(atSourceTime: metadataEnd) }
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
