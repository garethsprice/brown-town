#if DEBUG
import AVFoundation
import BrownTownCore

/// A made-up room for demos and UI tests, where there is no real microphone.
/// Launch with `-DemoRoom YES`. It hears the app's real output, adds a quiet room
/// with a sudden loud noise, and saves both sounds to Documents for the video.
final class DemoRoom {
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "DemoRoom") }

    static let noiseStarts = 10.0
    static let noiseEnds = 18.0

    private let format: AVAudioFormat
    private var hiss: BrownNoiseGenerator
    private var time = 0.0
    private let appFile: AVAudioFile?
    private let roomFile: AVAudioFile?

    init(format: AVAudioFormat) {
        self.format = format
        hiss = BrownNoiseGenerator(sampleRate: format.sampleRate, seed: 2_024, tone: 1)
        let folder = URL.documentsDirectory
        appFile = try? AVAudioFile(forWriting: folder.appending(path: "app.caf"), settings: format.settings)
        roomFile = try? AVAudioFile(forWriting: folder.appending(path: "room.caf"), settings: format.settings)
        let start = String(Date().timeIntervalSince1970)
        try? start.write(to: folder.appending(path: "start.txt"), atomically: true, encoding: .utf8)
    }

    /// What a microphone near the speaker would pick up.
    func hear(_ output: AVAudioPCMBuffer) -> [Float] {
        let count = Int(output.frameLength)
        guard let app = output.floatChannelData,
              let room = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: output.frameLength),
              let roomOut = room.floatChannelData else { return [] }
        room.frameLength = output.frameLength
        var heard = [Float](repeating: 0, count: count)
        for i in 0 ..< count {
            let isLoud = time >= Self.noiseStarts && time < Self.noiseEnds
            // Loud part: rough chatter through a wall, about four bursts a second.
            let chatter = Float(0.55 + 0.45 * sin(2 * .pi * 4 * time))
            let sound = hiss.next() * (isLoud ? 0.35 * chatter : 0.015)
            for channel in 0 ..< Int(format.channelCount) { roomOut[channel][i] = sound }
            heard[i] = sound + 0.1 * app[0][i]
            time += 1 / format.sampleRate
        }
        try? appFile?.write(from: output)
        try? roomFile?.write(from: room)
        return heard
    }
}
#endif
