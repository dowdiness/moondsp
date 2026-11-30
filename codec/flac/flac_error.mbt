// 移植自 moonflac(https://github.com/Xcsa-ee/moonflac)
// 版权:Apache-2.0 (c) Xcsa-ee;来源 commit 151a1aca96925242f0d5f1ea19a79a30ce7b7068(2026-10-31)
// 移植说明:解码逻辑原样保留,仅适配包路径与依赖(见 docs/audio-codec.md)。

//
// FLAC 解码的错误类型。FLAC 文件是外部不可信输入：截断、非法字段、
// 校验失败都必须落到结构化错误上，绝不能 panic。
//
// 本类型不设"合法但未实现"的变体：RFC 9639 规定的合法解码路径已全部
// 实现，解码器遇到的非 Truncated 错误都表示码流违反规范。

///|
/// A recoverable FLAC decode failure. Every defect in the input returns this
/// error instead of panicking; callers can match it but not construct it.
#derive(Debug)
pub suberror FlacError {
  /// The input is not a FLAC stream: it does not start with `fLaC`.
  NotFlac
  /// The input ends before the data its headers declare.
  Truncated(String)
  /// A metadata block, frame header, subframe, or residual breaks RFC 9639.
  InvalidStream(String)
  /// A frame header's CRC-8 or a frame's CRC-16 does not match its bytes.
  CrcMismatch(String)
  /// The decoded samples do not match the MD5 that STREAMINFO records.
  Md5Mismatch
}
