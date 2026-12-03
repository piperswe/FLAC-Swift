// Desktop command diagnostics from FLAC 1.5.0. See COPYING.GPL.
@_spi(Native) import FLAC
import Foundation

enum Verbosity {
  case quiet, errors, normal
}

extension Command {
  func message(_ text: String) { FileHandle.standardError.write(Data(text.utf8)) }

  func inspectTestTags(_ file: FileHandle) throws {
    guard let length = try? file.seekToEnd() else { return }
    try file.seek(toOffset: 0)
    guard let prefix = try file.read(upToCount: 3), prefix.count == 3 else {
      if !quietErrors { message("\(inputName): ERROR checking for ID3v2 tag\n") }
      throw CommandError.reported
    }
    if prefix.elementsEqual("ID3".utf8) {
      if !quietErrors {
        message("\(inputName): WARNING, ID3v2 tag found. This is non-standard and strongly discouraged\n")
      }
      if warningsAsErrors { throw CommandError.reported }
    }
    if length >= 128 {
      try file.seek(toOffset: length - 128)
      if try file.read(upToCount: 3)?.elementsEqual("TAG".utf8) == true && !quietErrors {
        message("\(inputName): NOTE, found something that looks like an ID3v1 tag. If decoding returns an error, this ID3v1 tag is probably the cause.\n")
      }
    }
    try file.seek(toOffset: 0)
  }

  func announce() {
    if replayGain && (padding < 0 || explicitPadding && padding < 190) && !quietErrors {
      message("NOTE: --replay-gain may leave a small PADDING block even with --no-padding\n")
    }
    guard verbosity == .normal else { return }
    if keepForeign {
      message(
        "NOTE: --keep-foreign-metadata is a new feature; make sure to test the output file before deleting the original.\n"
      )
    }
    message(
      "\nflac 1.5.0\nCopyright (C) 2000-2009  Josh Coalson, 2011-2025  Xiph.Org Foundation\n"
        + "flac comes with ABSOLUTELY NO WARRANTY.  This is free software, and you are\n"
        + "welcome to redistribute it under certain conditions.  Type `flac' for details.\n\n")
  }

  func encoded(bytes: UInt64, inputBytes: UInt64) {
    guard verbosity == .normal else { return }
    let ratio = inputBytes == 0 ? "N/A" : String(format: "%.3f", Double(bytes) / Double(inputBytes))
    message("\(inputName): \(verify ? "Verify OK, " : "")wrote \(bytes) bytes, ratio=\(ratio)\n")
  }
}

struct CommandDecoder {
  private let decoder: FLACDecoder
  private let finishNative: () throws -> Void

  init(
    _ command: Command, inspect: Bool = false,
    onMetadata: @escaping (FLACMetadata) throws -> Void = { _ in },
    onFrame: @escaping (PCMFrame) throws -> Void
  ) {
    var streamInfo: StreamInfo?
    var recoveryChecksum = PCMChecksum()
    var endedLinks = 0
    var samples: UInt64 = 0
    var lastSample: UInt64 = 0
    var lastTime = clock()
    var displayed = ""
    func name() -> String {
      command.followLinks ? "\(command.inputName), stream \(endedLinks)" : command.inputName
    }
    func updateProgress() {
      guard command.mode != .encode, command.verbosity == .normal else { return }
      let progress: String
      if let total = streamInfo?.totalSamples, total > 0 {
        let percent = Int((Double(samples) * 100 / Double(total)).rounded())
        guard percent != 100 else { return }
        let prefix =
          command.mode == .test ? "testing, " : command.mode == .analyze ? "analyzing, " : ""
        progress = "\(prefix)\(percent)% complete"
      } else {
        let verb =
          command.mode == .test ? "tested" : command.mode == .analyze ? "analyzed" : "wrote"
        progress = "\(verb) \(samples) samples"
      }
      let prefix =
        displayed.isEmpty ? name() + ": " : String(repeating: "\u{8}", count: displayed.count)
      command.message(prefix + progress)
      displayed = progress
    }
    func report() throws {
      guard command.mode != .encode else { return }
      updateProgress()
      let prefix =
        displayed.isEmpty ? name() + ": " : String(repeating: "\u{8}", count: displayed.count)
      if command.recover, let info = streamInfo {
        let error: String?
        if info.md5.contains(where: { $0 != 0 }) && recoveryChecksum.digest() != info.md5 {
          error = "ERROR, MD5 signature mismatch"
        } else if info.totalSamples > samples {
          error = "ERROR, decoded number of samples is smaller than the total number of samples set in the STREAMINFO"
        } else {
          error = nil
        }
        if let error {
          if !command.quietErrors { command.message(prefix + error + "\n") }
          return
        }
      }
      let warning: String?
      if let streamInfo {
        if streamInfo.md5.allSatisfy({ $0 == 0 }) {
          warning = "cannot check MD5 signature since it was unset in the STREAMINFO"
        } else if streamInfo.totalSamples == 0 {
          warning = "cannot check total number of samples since it was unset in the STREAMINFO"
        } else {
          warning = nil
        }
      } else {
        warning = "cannot check MD5 signature since there was no STREAMINFO"
      }
      if let warning, !command.quietErrors { command.message("\(prefix)WARNING, \(warning)\n") }
      if command.verbosity == .normal {
        let text =
          command.mode == .test
          ? "ok           " : command.mode == .analyze ? "done           " : "done"
        command.message((warning == nil ? prefix : "") + text + "         \n")
      }
      if warning != nil && command.warningsAsErrors { throw CommandError.reported }
    }
    decoder = FLACDecoder(
      verifyMD5: !command.recover, verifyStreamInfo: !command.recover,
      inspectSubframes: inspect, recoverErrors: command.recover,
      serialNumber: command.decodeSerial, followLinks: command.followLinks,
      onRecovery: { issue in
        guard command.recover && !command.quietErrors else { return }
        let code: (Int, String)
        switch issue {
        case .lostSync: code = (0, "LOST_SYNC")
        case .badHeader: code = (1, "BAD_HEADER")
        case .frameChecksum: code = (2, "FRAME_CRC_MISMATCH")
        case .unparseableStream: code = (3, "UNPARSEABLE_STREAM")
        case .missingFrame: code = (6, "MISSING_FRAME")
        }
        command.message("\(command.inputName): *** Got error code \(code.0):FLAC__STREAM_DECODER_ERROR_STATUS_\(code.1) after processing \(samples) samples\n")
      },
      onLinkEnd: { _ in
        if command.followLinks {
          try report()
          endedLinks += 1
        }
      },
      onMetadata: {
        samples = 0
        lastSample = 0
        displayed = ""
        recoveryChecksum = PCMChecksum()
        streamInfo = $0.streamInfo
        try onMetadata($0)
      },
      onFrame: { frame in
        if command.recover { recoveryChecksum.append(frame.samples, depth: frame.format.bitsPerSample) }
        samples += UInt64(frame.sampleCount)
        if command.verbosity == .normal && samples - lastSample > 25000 {
          lastSample = samples
          let now = clock()
          if Double(now - lastTime) > Double(CLOCKS_PER_SEC) / 4 {
            updateProgress()
            lastTime = now
          }
        }
        try onFrame(frame)
      })
    finishNative = { if endedLinks == 0 { try report() } }
  }

  func feed(_ bytes: [UInt8]) throws { try decoder.feed(bytes) }
  func finish(beforeReport: () throws -> Void = {}) throws {
    try decoder.finish()
    try beforeReport()
    try finishNative()
  }
}
