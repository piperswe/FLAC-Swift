// The C and C++ metadata_manip suites perform the same edits and assert the
// same cursor positions and block layouts after each operation.
public enum ReleaseChainEdit {
  case sampleRate(UInt32)
  case application(Int)
  case move(forward: Bool)
  case insertPadding(UInt32, after: Bool, allowed: Bool)
  case delete(replaceWithPadding: Bool, allowed: Bool)
  case mergePadding, sortPadding
  case write(usePadding: Bool, preserveStats: Bool)
  case verify(String, index: Int)
}

extension ReleaseFixtures {
  public static func exerciseChain(_ act: (ReleaseChainEdit) throws -> Void) throws {
    func move(_ forward: Bool, _ index: Int, _ layout: String) throws {
      try act(.move(forward: forward))
      try act(.verify(layout, index: index))
    }
    func write(_ padding: Bool, _ layout: String, _ index: Int, preserve: Bool = false) throws {
      try act(.write(usePadding: padding, preserveStats: preserve))
      try act(.verify(layout, index: index))
    }
    try act(.sampleRate(32000))
    try write(false, "S32000 V P1234", 0, preserve: true)
    try move(true, 1, "S32000 V P1234")
    try move(true, 2, "S32000 V P1234")
    let applications: [(Int, Bool, String)] = [
      (1230, false, ""), (26, false, ""), (28, false, ""), (36, false, ""),
      (33, true, ""), (29, true, " P0"), (16, true, " P13"), (50, true, " P13"),
      (56, true, " P7"), (67, true, ""),
    ]
    for (length, padding, tail) in applications {
      try act(.application(length))
      try write(padding, "S32000 V Ad" + String(length) + tail, 2)
    }
    try move(false, 1, "S32000 V Ad67")
    try move(false, 0, "S32000 V Ad67")
    try act(.insertPadding(30, after: false, allowed: false))
    try move(true, 1, "S32000 V Ad67")
    try act(.insertPadding(30, after: true, allowed: true))
    try act(.verify("S32000 V P30 Ad67", index: 2))
    try act(.insertPadding(17, after: false, allowed: true))
    try act(.verify("S32000 V P17 P30 Ad67", index: 2))
    try act(.insertPadding(0, after: false, allowed: true))
    let middle = "S32000 V P0 P17 P30 Ad67"
    try act(.verify(middle, index: 2))
    for index in 3...5 { try move(true, index, middle) }
    try act(.insertPadding(57, after: true, allowed: true))
    try act(.verify(middle + " P57", index: 6))
    try act(.insertPadding(99, after: false, allowed: true))
    try act(.verify(middle + " P99 P57", index: 6))
    try act(.mergePadding)
    try write(true, "S32000 V P55 Ad67 P160", 0)
    try act(.sortPadding)
    try write(true, "S32000 V Ad67 P219", 0)
    try move(true, 1, "S32000 V Ad67 P219")
    try move(true, 2, "S32000 V Ad67 P219")
    for (replace, state) in [
      (true, "S32000 V P71 P219"), (false, "S32000 V P219"), (true, "S32000 V P219"),
      (false, "S32000 V"),
    ] {
      try act(.delete(replaceWithPadding: replace, allowed: true))
      try act(.verify(state, index: 1))
      if state != "S32000 V" { try move(true, 2, state) }
    }
    try move(false, 0, "S32000 V")
    try act(.delete(replaceWithPadding: false, allowed: false))
    try act(.mergePadding)
    try write(false, "S32000 V", 0)
    try act(.sortPadding)
    try write(false, "S32000 V", 0)
  }
}
