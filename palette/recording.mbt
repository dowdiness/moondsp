///|
/// What becomes of the channels of a stereo recording.
#derive(Eq, Debug)
pub(all) enum ChannelPolicy {
  /// Their mean.
  Mono
  Preserve
}

///|
/// An immutable WAV or FLAC file. The player chooses the output rate, so
/// decoding and conversion wait until a cue first needs this waveform.
pub struct Recording {
  bytes : Bytes
  channels : ChannelPolicy
}

///|
/// Snapshots share the file. Independently read copies compare by content.
pub impl Eq for Recording with fn equal(self, other) {
  self.channels == other.channels &&
  (physical_equal(self.bytes, other.bytes) || self.bytes == other.bytes)
}

///|
/// A diagnostic about a score should never dump its recordings.
pub impl Debug for Recording with fn to_repr(self) {
  Debug::to_repr((self.bytes.length(), self.channels))
}

///|
/// Why a sample cannot be declared. The first is always its name.
#derive(Eq, Debug)
pub suberror DeclarationError {
  /// The second is what was written as its root.
  InvalidRoot(String, String)
  RejectedName(String, SoundNameError)
}

///|
pub impl Show for DeclarationError with fn output(self, logger) {
  match self {
    InvalidRoot(name, _) =>
      logger <+ "sample '\{name}' needs a root note such as A4"
    RejectedName(name, BankFull(limit)) =>
      logger <+ "sample '\{name}' is one more than the \{limit} of a catalog"
    // The others have the name.
    RejectedName(_, error) => Show::output(error, logger)
  }
}

///|
fn Catalog::append_written(
  self : Catalog,
  name : String,
  root : String,
  waveform : SampleSource,
) -> Catalog raise DeclarationError {
  guard @pitch.RootPitch::parse(root) is Some(pitch) else {
    raise InvalidRoot(name, root)
  }
  self.append_sample(name, pitch, waveform) catch {
    error => raise RejectedName(name, error)
  }
}

///|
/// Add a sample that plays unchanged at `root`, such as `A4` or `60.5`. The host brings
/// its waveform. For a file use `add_recording`.
pub fn Catalog::add_sample(
  self : Catalog,
  name : String,
  root~ : String,
) -> Catalog raise DeclarationError {
  self.append_written(name, root, External)
}

///|
/// Add a WAV or FLAC file as the sample `name`, which plays unchanged at `root`. A
/// score that is read with this catalog has the file with it. It is decoded when a
/// player first needs it, so a broken one is told there.
pub fn Catalog::add_recording(
  self : Catalog,
  name : String,
  bytes : Bytes,
  root~ : String,
  channels~ : ChannelPolicy = Preserve,
) -> Catalog raise DeclarationError {
  self.append_written(name, root, File({ bytes, channels, }))
}
