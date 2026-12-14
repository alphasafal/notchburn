// Speaks text to an audio file with any installed voice, including Siri and Premium/Enhanced
// voices that the `say` command can't use.
//
//   swift Scripts/speak.swift --list                         English voices and their identifiers
//   swift Scripts/speak.swift <voice-id> <out.caf> "<text>" [rate 0…1, default 0.5]
//
// Pauses: [[slnc 300]] in the text becomes a 300 ms break.
// Run it with `swift` (not compiled): a compiled binary doesn't see Siri and Premium voices.
import AVFoundation

let arguments = CommandLine.arguments
let voices = AVSpeechSynthesisVoice.speechVoices()

if arguments.count == 2, arguments[1] == "--list" {
  for voice in voices where voice.language.hasPrefix("en") {
    let quality =
      voice.quality == .premium ? "premium" : voice.quality == .enhanced ? "enhanced" : "default"
    print(voice.identifier, voice.language, voice.name, quality, separator: "\t")
  }
  exit(0)
}

guard arguments.count >= 4 else {
  FileHandle.standardError.write(Data("usage: speak.swift <voice-id> <out.caf> <text> [rate]\n".utf8))
  exit(64)
}
let voiceID = arguments[1]
let output = URL(fileURLWithPath: arguments[2])
let rate = arguments.count > 4 ? Float(arguments[4]) ?? 0.5 : 0.5

guard let voice = voices.first(where: { $0.identifier == voiceID }) else {
  FileHandle.standardError.write(Data("Voice not installed: \(voiceID)\n".utf8))
  exit(2)
}

// [[slnc N]] pauses become SSML breaks; escape the few characters SSML cares about.
var body = arguments[3]
  .replacingOccurrences(of: "&", with: "and")
  .replacingOccurrences(of: "<", with: "")
  .replacingOccurrences(of: ">", with: "")
let pause = try NSRegularExpression(pattern: #"\[\[slnc (\d+)\]\]"#)
body = pause.stringByReplacingMatches(
  in: body, range: NSRange(body.startIndex..., in: body), withTemplate: #"<break time="$1ms"/>"#)

// Siri voices ignore `utterance.rate` for SSML, so the rate also goes in as a prosody percentage.
let percent = Int((rate / 0.5 * 100).rounded())
let utterance =
  AVSpeechUtterance(ssmlRepresentation: "<speak><prosody rate=\"\(percent)%\">\(body)</prosody></speak>")
  ?? AVSpeechUtterance(string: arguments[3])
utterance.voice = voice
utterance.rate = rate

// Some voices (Siri ones) never send the empty "done" buffer, so also stop when the delegate says
// the utterance finished, or when no audio has arrived for a moment after the first buffer.
final class Done: NSObject, AVSpeechSynthesizerDelegate {
  var finished = false
  func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { finished = true }
}
let done = Done()
let synthesizer = AVSpeechSynthesizer()
synthesizer.delegate = done
var file: AVAudioFile?
var frames: AVAudioFrameCount = 0
var lastBuffer = Date()
synthesizer.write(utterance) { buffer in
  guard let pcm = buffer as? AVAudioPCMBuffer else { return }
  if pcm.frameLength == 0 {
    done.finished = true
    return
  }
  if file == nil {
    file = try? AVAudioFile(
      forWriting: output, settings: pcm.format.settings, commonFormat: pcm.format.commonFormat,
      interleaved: pcm.format.isInterleaved)
  }
  try? file?.write(from: pcm)
  frames += pcm.frameLength
  lastBuffer = Date()
}
let deadline = Date().addingTimeInterval(90)
while !done.finished, Date() < deadline {
  RunLoop.main.run(until: Date().addingTimeInterval(0.05))
  if frames > 0, Date().timeIntervalSince(lastBuffer) > 1.5 { break }
}
file = nil  // close the file
exit(frames > 0 ? 0 : 1)
