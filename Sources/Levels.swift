import Accelerate
import AVFoundation

struct Levels {
    var microphone: Float = 0
    var system: Float = 0

    mutating func observe(_ sample: CMSampleBuffer, source: Source) throws {
        guard let desc = sample.formatDescription,
              let format = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee,
              format.mFormatID == kAudioFormatLinearPCM, format.mBitsPerChannel == 32,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0 else {
            throw RecorderError("Cannot meter the \(source.rawValue) audio format.")
        }
        let peak = try sample.withAudioBufferList { buffers, _ in
            buffers.reduce(Float.zero) { highest, buffer in
                guard let data = buffer.mData, buffer.mDataByteSize >= 4 else { return highest }
                var value: Float = 0
                vDSP_maxmgv(data.assumingMemoryBound(to: Float.self), 1, &value, vDSP_Length(buffer.mDataByteSize / 4))
                return max(highest, value)
            }
        }
        switch source {
        case .microphone: microphone = max(microphone, peak)
        case .system: system = max(system, peak)
        }
    }
}
