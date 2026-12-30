import AVFoundation

let sampleRate = 16_000.0

private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!

private func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter) -> [Float] {
    let capacity = AVAudioFrameCount(Double(buffer.frameLength) * sampleRate / buffer.format.sampleRate) + 64
    guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return [] }
    var used = false
    converter.convert(to: out, error: nil) { _, status in
        if used { status.pointee = .noDataNow; return nil }
        used = true
        status.pointee = .haveData
        return buffer
    }
    return Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
}

/// Records the default microphone as 16 kHz mono. `onChunk` runs on an audio thread.
final class Recorder {
    private var engine: AVAudioEngine?
    private let lock = NSLock()
    private var samples: [Float] = []
    private var observer: NSObjectProtocol?

    func start(onChunk: @escaping ([Float]) -> Void) throws {
        lock.withLock { samples = [] }
        try open(onChunk)
    }

    private func open(_ onChunk: @escaping ([Float]) -> Void) throws {
        close()
        let engine = AVAudioEngine() // a new one each time, so it follows the current default microphone
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let converter = AVAudioConverter(from: format, to: target) else {
            throw EngineError(message: "No microphone was found.")
        }
        converter.downmix = true
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            let chunk = convert(buffer, with: converter)
            self.lock.withLock { self.samples += chunk }
            onChunk(chunk)
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        self.engine = engine
        // Headphones came or went: carry on with the new microphone, keeping what was said so far.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                guard let self, self.engine === engine, !engine.isRunning else { return }
                do { try self.open(onChunk) } catch { NSLog("Tote: microphone lost: %@", error.localizedDescription) }
            }
        }
    }

    private func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    func stop() -> [Float] {
        close()
        return lock.withLock {
            defer { samples = [] }
            return samples
        }
    }
}

/// Reads an audio file piece by piece as 16 kHz mono.
final class AudioFileReader {
    private let file: AVAudioFile
    private let converter: AVAudioConverter

    init(_ url: URL) throws {
        file = try AVAudioFile(forReading: url)
        guard let c = AVAudioConverter(from: file.processingFormat, to: target) else {
            throw EngineError(message: "This audio format is not supported.")
        }
        c.downmix = true
        converter = c
    }

    func next() throws -> [Float]? {
        guard file.framePosition < file.length,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(file.processingFormat.sampleRate * 5)) else { return nil }
        try file.read(into: buffer)
        return buffer.frameLength == 0 ? nil : convert(buffer, with: converter)
    }

    func all() throws -> [Float] {
        var out: [Float] = []
        while let c = try next() { out += c }
        return out
    }
}
