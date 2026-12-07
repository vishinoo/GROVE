/*
  Listening for what to do with the highlighted text.

  On-device speech where the Mac has it, so an instruction about someone's
  private writing does not have to leave the laptop. It ends itself: a second
  and a half after the words stop, or eight seconds in, whichever is first —
  and if nothing was said the panel simply offers the choices instead.
*/

import AVFoundation
import Speech

final class Voice {
  private let engine = AVAudioEngine()
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var quiet: Timer?
  private var cap: Timer?
  private var finished: ((String?) -> Void)?
  private var latest = ""
  /** Already listening: a second start would tear the first one down mid-sentence. */
  var busy: Bool { task != nil }

  /**
    Why the last attempt heard nothing: a reason, or "" for real silence.

    A microphone that never opened reports exactly what a microphone nobody
    spoke into reports — nothing — so the one line in the log was "mic: three
    silences, closing it" either way, for a dead recogniser and for a quiet
    room. That is the same lie as a check that passes without running, and it
    is the whole reason a press that does nothing has nowhere to be read
    about. Every way out of starting now says which it was.
  */
  nonisolated(unsafe) static var trouble = ""

  private func failed(_ why: String) {
    Voice.trouble = why
    Log.say("mic: could not start — \(why)")
    end()
  }

  func listen(partial: @escaping (String) -> Void, done: @escaping (String?) -> Void) {
    stop()
    finished = done
    latest = ""
    Voice.trouble = ""
    SFSpeechRecognizer.requestAuthorization { status in
      DispatchQueue.main.async {
        guard status == .authorized else {
          self.failed("speech recognition is not allowed — Privacy & Security › Speech Recognition")
          return
        }
        AVCaptureDevice.requestAccess(for: .audio) { granted in
          DispatchQueue.main.async {
            granted ? self.start(partial) : self.failed("the microphone is not allowed — Privacy & Security › Microphone")
          }
        }
      }
    }
  }

  private func start(_ partial: @escaping (String) -> Void) {
    guard let recognizer = SFSpeechRecognizer() else { failed("there is no recogniser for this language"); return }
    guard recognizer.isAvailable else { failed("the recogniser is not available right now"); return }
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.contextualStrings = Heard.hints
    if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
    self.request = request

    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    input.removeTap(onBus: 0)
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
    engine.prepare()
    // The one that actually happens: another app holding the input, or a
    // route with no microphone on it at all. It arrives as a CoreAudio
    // number and nothing else, so the number is kept — it is the useful part.
    do { try engine.start() } catch {
      failed("the audio input would not open — \(error.localizedDescription)")
      return
    }

    task = recognizer.recognitionTask(with: request) { [weak self] result, error in
      guard let self else { return }
      DispatchQueue.main.async {
        if let result {
          self.latest = Heard.fix(result.bestTranscription.formattedString)
          partial(self.latest)
          self.quiet?.invalidate()
          // Two and a half seconds of quiet: a breath mid-sentence is not the end of it.
          self.quiet = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { _ in self.end() }
          if result.isFinal { self.end() }
        } else if error != nil {
          self.end()
        }
      }
    }
    cap = Timer.scheduledTimer(withTimeInterval: 25, repeats: false) { [weak self] _ in self?.end() }
  }

  private func end() {
    let said = latest.trimmingCharacters(in: .whitespacesAndNewlines)
    let callback = finished
    finished = nil
    stop()
    callback?(said.isEmpty ? nil : said)
  }

  func stop() {
    quiet?.invalidate(); quiet = nil
    cap?.invalidate(); cap = nil
    if engine.isRunning { engine.stop() }
    engine.inputNode.removeTap(onBus: 0)
    request?.endAudio(); request = nil
    task?.cancel(); task = nil
  }
}
