import CFLAC
import FLAC

/// Owns the C pointers in a decoded frame for the duration of its write callback.
final class FrameCallbackStorage {
  private var release: [() -> Void] = []
  deinit { for dispose in release { dispose() } }

  private func copy<T>(_ values: [T]) -> UnsafeMutablePointer<T>? {
    guard !values.isEmpty else { return nil }
    let pointer = UnsafeMutablePointer<T>.allocate(capacity: values.count)
    values.withUnsafeBufferPointer { pointer.initialize(from: $0.baseAddress!, count: $0.count) }
    let count = values.count
    release.append {
      pointer.deinitialize(count: count)
      pointer.deallocate()
    }
    return pointer
  }

  func populate(_ frame: inout FLAC__Frame, from pcm: PCMFrame) {
    frame.header.crc = pcm.headerCRC
    frame.footer.crc = pcm.frameCRC
    withUnsafeMutableBytes(of: &frame.subframes) { buffer in
      let native = buffer.bindMemory(to: FLAC__Subframe.self)
      for (i, sub) in pcm.subframes.enumerated() {
        native[i].wasted_bits = UInt32(sub.wastedBits)
        switch sub.coding {
        case .constant:
          native[i].type = FLAC__SUBFRAME_TYPE_CONSTANT
          native[i].data.constant.value = sub.values[0]
        case .verbatim:
          native[i].type = FLAC__SUBFRAME_TYPE_VERBATIM
          if sub.sampleBits > 32 {
            native[i].data.verbatim.data_type = FLAC__VERBATIM_SUBFRAME_DATA_TYPE_INT64
            native[i].data.verbatim.data.int64 = UnsafePointer(copy(sub.values))
          } else {
            native[i].data.verbatim.data_type = FLAC__VERBATIM_SUBFRAME_DATA_TYPE_INT32
            native[i].data.verbatim.data.int32 = UnsafePointer(copy(sub.values.map { Int32($0) }))
          }
        case .fixed, .lpc:
          var contents = FLAC__EntropyCodingMethod_PartitionedRiceContents()
          contents.parameters = copy(sub.riceParameters)
          contents.raw_bits = copy(sub.rawBits)
          contents.capacity_by_order = UInt32(sub.partitionOrder)
          var entropy = FLAC__EntropyCodingMethod()
          entropy.type = FLAC__EntropyCodingMethodType(rawValue: UInt32(sub.riceMethod))
          entropy.data.partitioned_rice.order = UInt32(sub.partitionOrder)
          entropy.data.partitioned_rice.contents = UnsafePointer(copy([contents]))
          let residual = UnsafePointer(copy(sub.residual))
          if sub.coding == .fixed {
            native[i].type = FLAC__SUBFRAME_TYPE_FIXED
            var fixed = FLAC__Subframe_Fixed()
            fixed.order = UInt32(sub.values.count)
            fixed.entropy_coding_method = entropy
            fixed.residual = residual
            withUnsafeMutableBytes(of: &fixed.warmup) { destination in
              sub.values.withUnsafeBytes { destination.copyMemory(from: $0) }
            }
            native[i].data.fixed = fixed
          } else {
            native[i].type = FLAC__SUBFRAME_TYPE_LPC
            var lpc = FLAC__Subframe_LPC()
            lpc.order = UInt32(sub.values.count)
            lpc.entropy_coding_method = entropy
            lpc.residual = residual
            lpc.qlp_coeff_precision = UInt32(sub.precision)
            lpc.quantization_level = Int32(sub.shift)
            withUnsafeMutableBytes(of: &lpc.warmup) { destination in
              sub.values.withUnsafeBytes { destination.copyMemory(from: $0) }
            }
            withUnsafeMutableBytes(of: &lpc.qlp_coeff) { destination in
              sub.coefficients.withUnsafeBytes { destination.copyMemory(from: $0) }
            }
            native[i].data.lpc = lpc
          }
        }
      }
    }
  }
}
