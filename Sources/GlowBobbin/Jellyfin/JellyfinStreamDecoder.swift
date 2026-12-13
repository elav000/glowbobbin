import AVFoundation
import AudioToolbox

/// Parses a static Jellyfin HTTP response incrementally and decodes its audio
/// packets to PCM for AudioEngine's player node. URLSession calls this object on
/// a private serial delegate queue; no network or decoding work runs in the
/// audio render callback.
final class JellyfinStreamDecoder: NSObject, URLSessionDataDelegate {
    enum Failure: Error {
        case parser(OSStatus)
        case converter
        case httpStatus(Int)
        case unsupportedFormat
        case rangeNotHonored
        case invalidResponse
    }

    var onFormat: ((AVAudioFormat) -> Void)?
    var onPCM: ((AVAudioPCMBuffer) -> Void)?
    var onEnd: ((Error?) -> Void)?

    private let baseRequest: URLRequest
    private let delegateQueue: OperationQueue
    private var session: URLSession!
    private var task: URLSessionDataTask?
    private var parser: AudioFileStreamID?
    private var converter: AVAudioConverter?
    private var sourceFormat: AVAudioFormat?
    private var outputFormat: AVAudioFormat?
    private var discontinuity = false
    private var ended = false
    private var retryCount = 0
    private var requestGeneration = 0
    private var nextByteOffset: Int64 = 0
    private let chunkSize: Int64 = 256 * 1024
    private var totalBytes: Int64?
    private(set) var stallCount = 0
    private(set) var receivedBytes: Int64 = 0
    private(set) var contentLength: Int64?

    init(request: URLRequest, configuration: URLSessionConfiguration = .ephemeral) {
        self.baseRequest = request
        let queue = OperationQueue()
        self.delegateQueue = queue
        super.init()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
    }

    func start() throws {
        var stream: AudioFileStreamID?
        let status = AudioFileStreamOpen(Unmanaged.passUnretained(self).toOpaque(),
            { context, stream, property, _ in
                Unmanaged<JellyfinStreamDecoder>.fromOpaque(context).takeUnretainedValue()
                    .foundProperty(stream, property)
            },
            { context, bytes, packets, data, descriptions in
                Unmanaged<JellyfinStreamDecoder>.fromOpaque(context).takeUnretainedValue()
                    .foundPackets(bytes: bytes, packets: packets, data: data,
                                  descriptions: descriptions)
            }, 0, &stream)
        guard status == noErr, let stream else { throw Failure.parser(status) }
        parser = stream
        startChunk(at: 0)
    }

    func cancel() {
        session.invalidateAndCancel()
        delegateQueue.addOperation { [self] in
            requestGeneration += 1
            task = nil
            if let parser { AudioFileStreamClose(parser) }
            parser = nil
            converter = nil
            ended = true
        }
    }

    /// Returns an HTTP byte range for a requested time when the parser knows
    /// enough packet geometry. The caller restarts scheduling at that time.
    func seek(to fraction: Double, duration: TimeInterval,
              completion: @escaping (Bool) -> Void) {
        delegateQueue.addOperation { [self] in
            let result = seekOnDelegateQueue(to: fraction, duration: duration)
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func seekOnDelegateQueue(to fraction: Double, duration: TimeInterval) -> Bool {
        guard let parser, let format = sourceFormat,
              format.streamDescription.pointee.mFramesPerPacket > 0,
              duration > 0 else { return false }
        let frame = max(0, min(0.99, fraction)) * duration * format.sampleRate
        let packet = Int64(frame / Double(format.streamDescription.pointee.mFramesPerPacket))
        var offset: Int64 = 0
        var flags: AudioFileStreamSeekFlags = []
        guard AudioFileStreamSeek(parser, packet, &offset, &flags) == noErr,
              offset > 0 else { return false }
        task?.cancel()
        converter = sourceFormat.flatMap { source in
            outputFormat.flatMap { AVAudioConverter(from: source, to: $0) }
        }
        discontinuity = true
        ended = false
        retryCount = 0
        requestGeneration += 1
        nextByteOffset = offset
        startChunk(at: offset)
        return true
    }

    private func startChunk(at offset: Int64) {
        var request = baseRequest
        let upper = min(totalBytes ?? Int64.max, offset + chunkSize) - 1
        request.setValue("bytes=\(offset)-\(upper)", forHTTPHeaderField: "Range")
        task = session.dataTask(with: request)
        task?.resume()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard dataTask === task else { completionHandler(.cancel); return }
        guard let response = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(Failure.httpStatus(0))
            return
        }
        guard (200..<300).contains(response.statusCode) else {
            completionHandler(.cancel)
            finish(Failure.httpStatus(response.statusCode))
            return
        }
        if response.statusCode != 206 {
            completionHandler(.cancel)
            finish(Failure.rangeNotHonored)
            return
        }
        let range = response.value(forHTTPHeaderField: "Content-Range") ?? ""
        let pieces = range.replacingOccurrences(of: "bytes ", with: "")
            .split(separator: "/")
        let bounds = pieces.first?.split(separator: "-") ?? []
        guard pieces.count == 2, bounds.count == 2,
              let start = Int64(bounds[0]), start == nextByteOffset,
              let count = Int64(pieces[1]), count > 0 else {
            completionHandler(.cancel)
            finish(Failure.invalidResponse)
            return
        }
        totalBytes = count
        contentLength = count
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard dataTask === task, let parser else { return }
        receivedBytes += Int64(data.count)
        nextByteOffset += Int64(data.count)
        retryCount = 0
        let flags: AudioFileStreamParseFlags = discontinuity ? [.discontinuity] : []
        discontinuity = false
        let status = data.withUnsafeBytes { bytes in
            AudioFileStreamParseBytes(parser, UInt32(bytes.count), bytes.baseAddress, flags)
        }
        if status != noErr {
            task?.cancel()
            finish(Failure.parser(status))
        }
    }

    func urlSession(_ session: URLSession, task completedTask: URLSessionTask,
                    didCompleteWithError error: Error?) {
        guard completedTask === task else { return }
        if let error = error as NSError?, error.code == NSURLErrorCancelled { return }
        if error != nil && retryCount < 3 {
            retryCount += 1
            stallCount += 1
            let offset = nextByteOffset
            let generation = requestGeneration
            let delay = Double(1 << (retryCount - 1)) * 0.5
            task = nil
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                self.delegateQueue.addOperation {
                    guard !self.ended, self.requestGeneration == generation else { return }
                    self.startChunk(at: offset)
                }
            }
            return
        }
        if error == nil, let totalBytes, nextByteOffset < totalBytes {
            startChunk(at: nextByteOffset)
            return
        }
        finish(error)
    }

    private func foundProperty(_ parser: AudioFileStreamID,
                               _ property: AudioFileStreamPropertyID) {
        guard property == kAudioFileStreamProperty_ReadyToProducePackets else { return }
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioFileStreamGetProperty(parser, kAudioFileStreamProperty_DataFormat,
                                         &size, &asbd) == noErr,
              asbd.mSampleRate > 0, asbd.mChannelsPerFrame > 0,
              let source = AVAudioFormat(streamDescription: &asbd),
              let output = AVAudioFormat(standardFormatWithSampleRate: asbd.mSampleRate,
                                         channels: asbd.mChannelsPerFrame),
              let converter = AVAudioConverter(from: source, to: output) else {
            finish(Failure.unsupportedFormat)
            return
        }
        sourceFormat = source
        outputFormat = output
        var cookieSize: UInt32 = 0
        var writable = DarwinBoolean(false)
        if AudioFileStreamGetPropertyInfo(parser, kAudioFileStreamProperty_MagicCookieData,
                                          &cookieSize, &writable) == noErr, cookieSize > 0 {
            var cookie = Data(count: Int(cookieSize))
            let status = cookie.withUnsafeMutableBytes { bytes in
                AudioFileStreamGetProperty(parser, kAudioFileStreamProperty_MagicCookieData,
                                           &cookieSize, bytes.baseAddress!)
            }
            if status == noErr { converter.magicCookie = cookie }
        }
        self.converter = converter
        onFormat?(output)
    }

    private func foundPackets(bytes: UInt32, packets: UInt32,
                              data: UnsafeRawPointer,
                              descriptions: UnsafeMutablePointer<AudioStreamPacketDescription>?) {
        guard let sourceFormat, let outputFormat, let converter,
              packets > 0, bytes > 0 else { return }
        let input: AVAudioBuffer
        let estimatedFrames: Int
        if sourceFormat.streamDescription.pointee.mFormatID == kAudioFormatLinearPCM {
            let bytesPerFrame = Int(sourceFormat.streamDescription.pointee.mBytesPerFrame)
            guard sourceFormat.isInterleaved || sourceFormat.channelCount == 1,
                  bytesPerFrame > 0, Int(bytes) % bytesPerFrame == 0 else {
                task?.cancel(); finish(Failure.converter); return
            }
            let frames = Int(bytes) / bytesPerFrame
            guard let pcm = AVAudioPCMBuffer(pcmFormat: sourceFormat,
                                             frameCapacity: AVAudioFrameCount(frames)) else {
                task?.cancel(); finish(Failure.converter); return
            }
            pcm.frameLength = AVAudioFrameCount(frames)
            guard let destinationBuffer = UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList)
                    .first, Int(destinationBuffer.mDataByteSize) >= Int(bytes),
                  let destination = destinationBuffer.mData else {
                task?.cancel(); finish(Failure.converter); return
            }
            memcpy(destination, data, Int(bytes))
            input = pcm
            estimatedFrames = frames
        } else {
            let largestPacket: Int
            if let descriptions {
                let packetSizes = UnsafeBufferPointer(start: descriptions, count: Int(packets))
                largestPacket = packetSizes.map { Int($0.mDataByteSize) }.max() ?? 0
            } else {
                largestPacket = 0
            }
            // Packet descriptions may leave gaps in the callback's byte span.
            // AVAudioCompressedBuffer allocates packetCapacity * maximumPacketSize,
            // so sizing only for the largest described packet can underallocate.
            let maximumPacketSize = Self.maximumPacketSize(
                byteCount: Int(bytes), packetCount: Int(packets), largestPacket: largestPacket)
            let compressed = AVAudioCompressedBuffer(format: sourceFormat,
                                                     packetCapacity: packets,
                                                     maximumPacketSize: maximumPacketSize)
            guard Int(bytes) <= Int(compressed.byteCapacity) else {
                task?.cancel(); finish(Failure.converter); return
            }
            memcpy(compressed.data, data, Int(bytes))
            compressed.byteLength = bytes
            compressed.packetCount = packets
            if let descriptions, let destination = compressed.packetDescriptions {
                destination.update(from: descriptions, count: Int(packets))
            }
            input = compressed
            let framesPerPacket = Int(sourceFormat.streamDescription.pointee.mFramesPerPacket)
            estimatedFrames = framesPerPacket > 0 ? Int(packets) * framesPerPacket : 0
        }

        var supplied = false
        let estimatedBuffers = estimatedFrames > 0 ? estimatedFrames / 8192 + 32 : 256
        let maximumBuffers = max(32, min(512, estimatedBuffers))
        for outputIndex in 0..<maximumBuffers {
            guard let pcm = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: 8192) else { break }
            var error: NSError?
            let status = converter.convert(to: pcm, error: &error) { _, inputStatus in
                if supplied {
                    inputStatus.pointee = .noDataNow
                    return nil
                }
                supplied = true
                inputStatus.pointee = .haveData
                return input
            }
            if error != nil { task?.cancel(); finish(Failure.converter); return }
            if pcm.frameLength > 0 { onPCM?(pcm) }
            if status != .haveData { break }
            if outputIndex == maximumBuffers - 1 {
                task?.cancel()
                finish(Failure.converter)
            }
        }
    }

    static func maximumPacketSize(byteCount: Int, packetCount: Int,
                                  largestPacket: Int) -> Int {
        max(largestPacket, (byteCount + packetCount - 1) / packetCount)
    }

    private func finish(_ error: Error?) {
        guard !ended else { return }
        ended = true
        onEnd?(error)
    }
}
