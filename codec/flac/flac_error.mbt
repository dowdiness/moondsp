// Ported from moonflac (https://github.com/Xcsa-ee/moonflac), Copyright Xcsa-ee,
// Apache-2.0; source commit 151a1aca96925242f0d5f1ea19a79a30ce7b7068 (2026-10-31).
// Modified for moondsp; see docs/audio-codec.md and the git history of codec/flac.

//
// FLAC decode errors. A FLAC file is untrusted input: truncation, invalid
// fields, and failed checks all become errors, never panics.
//
// There is no "valid but unsupported" case: every decoding path RFC 9639
// allows is implemented, so any error other than Truncated means the stream breaks it.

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
