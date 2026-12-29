import AudioToolbox

/// How loud a song is from start to end, for the seek bar.
enum Waveform {
    static let count = 400

    /// Decodes the whole file in small pieces. Each level is 0...1, relative to the loudest part. Empty if unreadable or cancelled.
    static func read(_ path: String) -> [Float] {
        autoreleasepool {
            var opened: ExtAudioFileRef?
            guard ExtAudioFileOpenURL(URL(fileURLWithPath: path) as CFURL, &opened) == noErr, let file = opened else { return [] }
            defer { ExtAudioFileDispose(file) }
            var source = AudioStreamBasicDescription(), length: Int64 = 0
            var size = UInt32(MemoryLayout.size(ofValue: source))
            guard ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &size, &source) == noErr else { return [] }
            size = 8
            guard ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileLengthFrames, &size, &length) == noErr, length > 0 else { return [] }
            let channels = source.mChannelsPerFrame, frameBytes = channels * 4
            var format = AudioStreamBasicDescription(mSampleRate: source.mSampleRate, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: frameBytes, mFramesPerPacket: 1,
                mBytesPerFrame: frameBytes, mChannelsPerFrame: channels, mBitsPerChannel: 32, mReserved: 0)
            guard ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout.size(ofValue: format)), &format) == noErr else { return [] }

            let capacity: Int64 = 8192
            let samples = UnsafeMutablePointer<Float>.allocate(capacity: Int(capacity) * Int(channels))
            defer { samples.deallocate() }
            var levels = [Float](repeating: 0, count: count), position: Int64 = 0
            for i in 0..<count {
                let end = length * Int64(i + 1) / Int64(count)
                var sum: Float = 0, total = 0
                while position < end {
                    guard !Task.isCancelled else { return [] }
                    var frames = UInt32(min(capacity, end - position))
                    var buffers = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: channels, mDataByteSize: frames * frameBytes, mData: samples))
                    guard ExtAudioFileRead(file, &frames, &buffers) == noErr else { return [] }
                    // The length of some MP3s is an estimate, so the audio can end early.
                    if frames == 0 { position = length; break }
                    let read = Int(frames) * Int(channels)
                    for j in 0..<read { sum += samples[j] * samples[j] }
                    total += read
                    position += Int64(frames)
                }
                if total > 0 { levels[i] = (sum / Float(total)).squareRoot() }
            }
            guard let loudest = levels.max(), loudest > 0 else { return levels }
            return levels.map { $0 / loudest }
        }
    }
}
