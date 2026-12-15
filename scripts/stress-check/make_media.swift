// Writes a synthetic test movie (no external content): H.264 640x360 25 fps
// with a moving bar, plus two AAC audio tracks tagged eng/fra (different
// tones) so audio-track switching can be checked; then the same samples as a
// Matroska file (<out>.mkv: Duration, Cues, eng/fre audio and subtitle tracks).
// Usage: make_media <out.mp4> [seconds]
import AVFoundation
import CoreVideo

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let seconds = Int(CommandLine.arguments.dropFirst(2).first ?? "120") ?? 120
let width = 640, height = 360, fps: Int32 = 25, sampleRate = 48_000.0
try? FileManager.default.removeItem(at: out)

let writer = try AVAssetWriter(outputURL: out, fileType: .mp4)
writer.shouldOptimizeForNetworkUse = true
let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
    AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 1_200_000, AVVideoMaxKeyFrameIntervalKey: 50],
])
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width,
    kCVPixelBufferHeightKey as String: height,
])
writer.add(video)
var audios: [(AVAssetWriterInput, Double)] = []
for (language, tone) in [("eng", 440.0), ("fra", 660.0)] {
    let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 96_000,
    ])
    input.languageCode = language
    input.marksOutputTrackAsEnabled = language == "eng"
    writer.add(input)
    audios.append((input, tone))
}
guard writer.startWriting() else { fatalError("writer: \(String(describing: writer.error))") }
writer.startSession(atSourceTime: .zero)

// Interleaved: per video frame, 1920 samples (40 ms) of a sine tone per audio track.
var asbd = AudioStreamBasicDescription(mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
    mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8, mFramesPerPacket: 1,
    mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
var format: CMAudioFormatDescription?
CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                               magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
let samplesPerFrame = Int(sampleRate) / Int(fps)

func appendVideo(_ frame: Int) {
    var buffer: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
    guard let buffer else { fatalError("pixel buffer") }
    CVPixelBufferLockBaseAddress(buffer, [])
    let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    let shade = UInt8((frame * 2) % 200 + 30), bar = (frame * 8) % width
    for y in 0..<height {
        let row = base + y * stride
        let green = UInt8(y * 200 / height)
        for x in 0..<width {
            let onBar = abs(x - bar) < 12
            row[x * 4] = onBar ? 255 : shade
            row[x * 4 + 1] = onBar ? 255 : green
            row[x * 4 + 2] = onBar ? 255 : 80
            row[x * 4 + 3] = 255
        }
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps))
}

func appendAudio(_ input: AVAssetWriterInput, tone: Double, start: Int, count: Int) {
    var samples = [Float](repeating: 0, count: count * 2)
    for i in 0..<count {
        let v = Float(sin(2 * .pi * tone * Double(start + i) / sampleRate) * 0.2)
        samples[i * 2] = v; samples[i * 2 + 1] = v
    }
    var block: CMBlockBuffer?
    let bytes = count * 8
    CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil,
                                       customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &block)
    samples.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: bytes) }
    var sample: CMSampleBuffer?
    CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format!,
        sampleCount: count, presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: CMTimeScale(sampleRate)),
        packetDescriptions: nil, sampleBufferOut: &sample)
    input.append(sample!)
}

// Feed whichever input is ready (blocking on one input can deadlock the writer).
let frames = seconds * Int(fps)
var nextVideo = 0
var nextAudio = [0, 0]
var idle = 0
while nextVideo < frames || nextAudio.contains(where: { $0 < frames }) {
    var progressed = false
    if nextVideo < frames, video.isReadyForMoreMediaData { appendVideo(nextVideo); nextVideo += 1; progressed = true }
    for (index, (input, tone)) in audios.enumerated() where nextAudio[index] < frames && input.isReadyForMoreMediaData {
        appendAudio(input, tone: tone, start: nextAudio[index] * samplesPerFrame, count: samplesPerFrame)
        nextAudio[index] += 1; progressed = true
    }
    if progressed { idle = 0 } else {
        idle += 1; usleep(500)
        if idle > 20_000 { fatalError("writer stalled: \(String(describing: writer.error))") }
    }
}
video.markAsFinished()
audios.forEach { $0.0.markAsFinished() }

let done = DispatchSemaphore(value: 0)
writer.finishWriting { done.signal() }
done.wait()
guard writer.status == .completed else { fatalError("writer: \(String(describing: writer.error))") }
print("MEDIA \(out.lastPathComponent) \(seconds)s")

// MARK: - Matroska (remuxed from the MP4's compressed samples)

func vint(_ size: Int) -> [UInt8] { [0x01] + (0..<7).reversed().map { UInt8((size >> ($0 * 8)) & 0xFF) } }
func el(_ id: [UInt8], _ payload: [UInt8]) -> [UInt8] { id + vint(payload.count) + payload }
func uint(_ id: [UInt8], _ value: Int) -> [UInt8] { el(id, (0..<8).reversed().map { UInt8((value >> ($0 * 8)) & 0xFF) }) }
func str(_ id: [UInt8], _ value: String) -> [UInt8] { el(id, Array(value.utf8)) }
func float(_ id: [UInt8], _ value: Double) -> [UInt8] { el(id, (0..<8).reversed().map { UInt8((value.bitPattern >> UInt64($0 * 8)) & 0xFF) }) }

struct Frame { var track: Int; var ms: Int; var data: [UInt8]; var key: Bool; var duration: Int? }
let asset = AVURLAsset(url: out)
let reader = try AVAssetReader(asset: asset)
var blocks: [Frame] = []
var avcC: [UInt8] = []
let assetTracks = asset.tracks(withMediaType: .video) + asset.tracks(withMediaType: .audio)
var outputs: [(AVAssetReaderTrackOutput, Int)] = []
for (index, track) in assetTracks.enumerated() {
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(output); outputs.append((output, index + 1))
    if index == 0, let description = track.formatDescriptions.first {
        let atoms = CMFormatDescriptionGetExtension(description as! CMFormatDescription,
            extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        avcC = [UInt8]((atoms?["avcC"] as? Data) ?? Data())
    }
}
reader.startReading()
for (output, number) in outputs {
    while let sample = output.copyNextSampleBuffer() {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
        let count = CMSampleBufferGetNumSamples(sample)
        var sizes = [Int](repeating: 0, count: count)
        var sizeCount = 0
        CMSampleBufferGetSampleSizeArray(sample, entryCount: count, arrayToFill: &sizes, entriesNeededOut: &sizeCount)
        var bytes = [UInt8](repeating: 0, count: CMBlockBufferGetDataLength(block))
        CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: &bytes)
        var offset = 0
        for i in 0..<count {
            var timing = CMSampleTimingInfo()
            CMSampleBufferGetSampleTimingInfo(sample, at: i, timingInfoOut: &timing)
            var key = true
            if number == 1, let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]],
               i < attachments.count, attachments[i][kCMSampleAttachmentKey_NotSync] as? Bool == true { key = false }
            let size = sizeCount == count ? sizes[i] : bytes.count / count
            blocks.append(Frame(track: number, ms: Int(CMTimeGetSeconds(timing.presentationTimeStamp) * 1000),
                                data: Array(bytes[offset..<offset + size]), key: key, duration: nil))
            offset += size
        }
    }
}
guard reader.status == .completed, !avcC.isEmpty else { fatalError("reader: \(String(describing: reader.error))") }
// Subtitles: tracks 4 (eng) and 5 (fre), a 3 s line every 5 s.
for t in stride(from: 1, to: seconds, by: 5) {
    blocks.append(Frame(track: 4, ms: t * 1000, data: Array("Subtitle line \(t / 5 + 1)".utf8), key: true, duration: 3000))
    blocks.append(Frame(track: 5, ms: t * 1000, data: Array("Sous-titre \(t / 5 + 1)".utf8), key: true, duration: 3000))
}
blocks.sort { ($0.ms, $0.track) < ($1.ms, $1.track) }

let aac = [UInt8]([0x11, 0x90])  // AudioSpecificConfig: AAC-LC, 48 kHz, stereo
func trackEntry(_ number: Int, type: Int, codec: String, language: String, privateData: [UInt8]? = nil, extra: [UInt8] = []) -> [UInt8] {
    el([0xAE], uint([0xD7], number) + uint([0x73, 0xC5], number) + uint([0x83], type) + str([0x86], codec)
        + str([0x22, 0xB5, 0x9C], language) + uint([0x9C], 0) + (privateData.map { el([0x63, 0xA2], $0) } ?? []) + extra)
}
let tracksElement = el([0x16, 0x54, 0xAE, 0x6B],
    trackEntry(1, type: 1, codec: "V_MPEG4/ISO/AVC", language: "und", privateData: avcC,
               extra: el([0xE0], uint([0xB0], width) + uint([0xBA], height)))
    + trackEntry(2, type: 2, codec: "A_AAC", language: "eng", privateData: aac, extra: el([0xE1], float([0xB5], sampleRate) + uint([0x9F], 2)))
    + trackEntry(3, type: 2, codec: "A_AAC", language: "fre", privateData: aac, extra: el([0xE1], float([0xB5], sampleRate) + uint([0x9F], 2)))
    + trackEntry(4, type: 17, codec: "S_TEXT/UTF8", language: "eng")
    + trackEntry(5, type: 17, codec: "S_TEXT/UTF8", language: "fre"))
let info = el([0x15, 0x49, 0xA9, 0x66], uint([0x2A, 0xD7, 0xB1], 1_000_000) + float([0x44, 0x89], Double(seconds * 1000))
    + str([0x4D, 0x80], "stress-check") + str([0x57, 0x41], "stress-check"))

// Clusters start at video keyframes; Cues point at them (fixed-width values,
// so the Cues size is known before the positions are).
var clusters: [[UInt8]] = []
var clusterTimes: [Int] = []
var current: [UInt8] = []
var clusterStart = 0
func flush() { if !current.isEmpty { clusters.append(el([0x1F, 0x43, 0xB6, 0x75], uint([0xE7], clusterStart) + current)); current = [] } }
for frame in blocks {
    if frame.track == 1, frame.key, current.isEmpty || frame.ms - clusterStart >= 1900 {
        flush(); clusterStart = frame.ms; clusterTimes.append(frame.ms)
    }
    if clusterTimes.isEmpty { clusterStart = 0; clusterTimes.append(0) }
    let relative = frame.ms - clusterStart
    let header: [UInt8] = [0x80 | UInt8(frame.track), UInt8((relative >> 8) & 0xFF), UInt8(relative & 0xFF)]
    if let duration = frame.duration {
        current += el([0xA0], el([0xA1], header + [0x00] + frame.data) + uint([0x9B], duration))
    } else {
        current += el([0xA3], header + [frame.key ? 0x80 : 0x00] + frame.data)
    }
}
flush()
func cues(_ positions: [Int]) -> [UInt8] {
    el([0x1C, 0x53, 0xBB, 0x6B], zip(clusterTimes, positions).flatMap { time, position in
        el([0xBB], uint([0xB3], time) + el([0xB7], uint([0xF7], 1) + uint([0xF1], position)))
    })
}
let headLength = info.count + tracksElement.count + cues(Array(repeating: 0, count: clusters.count)).count
var positions: [Int] = []
var position = headLength
for cluster in clusters { positions.append(position); position += cluster.count }
let segmentData = info + tracksElement + cues(positions) + clusters.flatMap { $0 }
let ebml = el([0x1A, 0x45, 0xDF, 0xA3], uint([0x42, 0x86], 1) + uint([0x42, 0xF7], 1) + uint([0x42, 0xF2], 4) + uint([0x42, 0xF3], 8)
    + str([0x42, 0x82], "matroska") + uint([0x42, 0x87], 4) + uint([0x42, 0x85], 2))
let mkv = out.deletingPathExtension().appendingPathExtension("mkv")
try Data(ebml + el([0x18, 0x53, 0x80, 0x67], segmentData)).write(to: mkv)
print("MEDIA \(mkv.lastPathComponent) \(blocks.count) blocks, \(clusters.count) clusters")
