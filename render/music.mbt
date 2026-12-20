///|
/// Why a complete render could not produce the requested audio.
pub(all) suberror RenderError {
  InvalidLength(Length)
  InvalidEnding(Ending)
  TooLong
  InvalidSampleRate(Int32)
  InvalidBlockSize(Int32)
  InvalidTempo(Double)
  InvalidSource(@mini.SourceProblem)
  InvalidMusic(@scheduler.FitError)
  Setup(@player.SetupError)
  Store(@moondsp.StoreConfigError)
  Sample(@scheduler.SampleError)
  TimeOverflow
  TransportExhausted
  RejectedNotes(Int32)
}

///|
pub fn RenderError::message(self : RenderError) -> String {
  match self {
    InvalidLength(length) => length.problem()
    InvalidEnding(ending) => ending.problem()
    TooLong => "a recording cannot exceed \{MAX_FRAMES} stereo frames"
    InvalidSampleRate(rate) => "unsupported sample rate: \{rate} Hz"
    InvalidBlockSize(size) => "unsupported block size: \{size} frames"
    InvalidTempo(bpm) => "unsupported tempo: \{bpm} BPM"
    InvalidSource(problem) => problem.to_string()
    InvalidMusic(problem) => problem.message()
    Setup(problem) => problem.message()
    Store(_) => "the sound bank exceeds the sample store's capacity"
    Sample(problem) => problem.message()
    TimeOverflow => "a musical time could not be represented"
    TransportExhausted => "the render exceeds the transport's range"
    RejectedNotes(1) => "the sound bank rejected one note"
    RejectedNotes(count) => "the sound bank rejected \{count} notes"
  }
}

///|
pub impl Show for RenderError with fn output(self, logger) {
  logger.write_string(self.message())
}

///|
fn RenderError::from_capture(error : CaptureError) -> RenderError {
  match error {
    InvalidLength(length) => InvalidLength(length)
    Faulted(TransportExhausted) => TransportExhausted
    RejectedNotes(n) => RejectedNotes(n)
  }
}

///|
const BLOCK : Int32 = 128

///|
/// Validate caller-supplied sizes before building voices or allocating PCM.
priv struct Request {
  end_ : Endpoint?
  rate : @transport.SampleRate
}

///|
fn Request::Request(
  length : Length?,
  sample_rate : Int32,
) -> Request raise RenderError {
  let rate = standard_rate(sample_rate)
  let end_ = length.map(length => length.endpoint(rate)) catch {
    InvalidDuration(value) => raise InvalidLength(value)
  }
  { end_, rate, }
}

///|
fn Request::window(
  self : Request,
  tempo : @transport.Tempo,
  song : @time.Rational?,
  ending : Ending,
) -> @cuts.Window raise RenderError {
  let body = match self.end_ {
    Some(endpoint) =>
      endpoint.measure(self.rate, tempo) catch {
        InvalidDuration(value) => raise InvalidLength(value)
      }
    None => {
      let duration = song.unwrap_or(@time.Rational::from_int(1))
      // At the supported recording rates an entire song beyond the clock
      // horizon also exceeds the stereo buffer. No length was supplied.
      @cuts.measure(duration, self.rate, tempo) catch {
        Unreachable | TooLong => raise TooLong
      }
    }
  }
  @cuts.Ending::window(ending, body, self.rate, tempo) catch {
    InvalidExtension => raise InvalidEnding(ending)
    TooLong => raise TooLong
  }
}

///|
/// A player with the standard instruments and recordings. Compile, start
/// and replace cues outside the audio callback. Cues share loaded waveforms.
pub fn player(
  sample_rate~ : Int32 = 48000,
  block_size~ : Int32 = BLOCK,
  sounds~ : @player.Sounds = @sounds.standard(),
) -> @player.Player raise RenderError {
  let ctx = standard_context(standard_rate(sample_rate), block_size~)
  @player.Player(ctx, sounds, load_sample=sample => load_sample(ctx, sample)) catch {
    error => raise Setup(error)
  }
}

///|
/// Render any playable source (Mini text, a frozen draft, or a `@score.Pattern`
/// / `@song.Song`) into owned stereo audio using the unified playback engine.
/// By default plays one cycle of a pattern or one pass of a song, with `Cut`
/// ending. Use `ending=LetRing(Seconds(2))` to keep decay tails without
/// starting the next phrase.
pub fn[S : @player.Source] audio(
  source : S,
  length? : Length,
  ending~ : Ending = Cut,
  sample_rate~ : Int32 = 48000,
  bpm? : Double,
  sounds~ : @player.Sounds = @sounds.standard(),
) -> Audio raise RenderError {
  let request = Request(length, sample_rate)
  let override_tempo = match bpm {
    Some(value) => Some(recording_tempo(value))
    None => None
  }
  let player = player(sample_rate~, sounds~)
  let cue = player.compile(source) catch {
    Input(InvalidEdit(message)) => raise InvalidSource(Mistake(0, message))
    Input(WrongBase) => raise InvalidSource(Mistake(0, "wrong draft base"))
    Input(IdentityExhausted) => raise InvalidSource(OverLimit(Length))
    Source(problem) => raise InvalidSource(problem)
    Refused(Unfit(error)) => raise InvalidMusic(error)
    Refused(IncompatibleCatalog) =>
      raise InvalidSource(Mistake(0, "incompatible catalog"))
  }
  let tempo = override_tempo.unwrap_or(cue.score().tempo())
  let duration = match cue.score().info.layout() {
    Loop => None
    Song(duration, ..) => Some(duration)
  }
  let window = request.window(tempo, duration, ending)
  guard window.frames > 0 else {
    return { rate: request.rate.hz().to_int(), pcm: [], }
  }
  cue.start() catch {
    StartFaulted(TransportExhausted) => raise TransportExhausted
    PlaybackChanged => raise TransportExhausted
    Sample(error) => raise Sample(error)
  }
  if override_tempo is Some(t) {
    player.set_tempo(t) catch {
      error => raise InvalidMusic(error)
    }
  }
  let pcm = @take.record(player, Export(window)) catch {
    error => raise RenderError::from_capture(CaptureError::from_take(error))
  }
  { rate: request.rate.hz().to_int(), pcm, }
}

///|
/// Render a Mini score in isolation, honoring its tempo, arrangement and
/// effects. By default play one cycle of a pattern or one pass of a song.
/// The default ending is Cut. Use ending=LetRing(Seconds(2)) to include
/// two seconds of decay without starting the next phrase.
pub fn mini(
  source : String,
  length? : Length,
  ending~ : Ending = Cut,
  sample_rate~ : Int32 = 48000,
  sounds~ : @player.Sounds = @sounds.standard(),
) -> Audio raise RenderError {
  let request = Request(length, sample_rate)
  let catalog = sounds.catalog() catch { error => raise Setup(error) }
  let text = @mini.read_score(source, catalog~) catch {
    error => raise InvalidSource(error)
  }
  let tempo = recording_tempo(text.info.bpm())
  let duration = match text.info.layout() {
    Loop => None
    Song(duration, ..) => Some(duration)
  }
  let window = request.window(tempo, duration, ending)
  let clock = @transport.Clock::at_start(tempo, request.rate)
  let block = clock.block_span(try! @transport.BlockFrames(BLOCK))
  guard clock.advance(window.onsets_until.reinterpret_as_uint()) is Completed else {
    raise TransportExhausted
  }
  let material = text.music(block~, until=clock.position()) catch {
    error => raise InvalidSource(error)
  }
  let snapshot = match material {
    Pattern(pattern) => @scheduler.PlaybackSnapshot(pattern)
    Song(song, false) => @scheduler.PlaybackSnapshot(song)
    Song(song, true) => @scheduler.PlaybackSnapshot(song.repeat())
  }
  request.record(snapshot, tempo, window, mix=text.info, sounds~)
}

///|
/// Render a MoonBit pattern or song with the standard sound bank. Each
/// call owns its voices, transport and effects. The default duration is one
/// cycle of a pattern or one pass of a song, even for a repeating song.
/// Cut stops there. LetRing adds decay. KeepPlaying continues the score
/// for the extra length, respecting the song's own repeat setting.
pub fn[M : @scheduler.Playable] music(
  music : M,
  length? : Length,
  ending~ : Ending = Cut,
  sample_rate~ : Int32 = 48000,
  bpm? : Double,
  sounds~ : @player.Sounds = @sounds.standard(),
) -> Audio raise RenderError {
  let request = Request(length, sample_rate)
  let snapshot = @scheduler.PlaybackSnapshot(music)
  let tempo = recording_tempo(
    bpm.unwrap_or_else(() => snapshot.bpm().unwrap_or(@mini.DEFAULT_BPM)),
  )
  let window = request.window(tempo, snapshot.song_duration(), ending)
  request.record(snapshot, tempo, window, sounds~)
}

///|
fn recording_tempo(bpm : Double) -> @transport.Tempo raise RenderError {
  @transport.Tempo(bpm) catch {
    _ => raise InvalidTempo(bpm)
  }
}

///|
/// All one-shot recordings use the same interval queries and signal chain.
fn Request::record(
  self : Request,
  snapshot : @scheduler.PlaybackSnapshot,
  tempo : @transport.Tempo,
  window : @cuts.Window,
  mix? : @mini.ScoreInfo,
  sounds~ : @player.Sounds = @sounds.standard(),
) -> Audio raise RenderError {
  guard window.frames > 0 else {
    return { rate: self.rate.hz().to_int(), pcm: [], }
  }
  let ctx = standard_context(self.rate)
  let renderer = sounds.offline_renderer(ctx, load_sample=sample => {
    load_sample(ctx, sample)
  }) catch {
    error => raise Setup(error)
  }
  renderer.begin_recording(snapshot, tempo~) catch {
    error => raise InvalidMusic(error)
  }
  let bus = @master.Bus(ctx, @moondsp.Bpm::assume_valid(tempo.bpm()))
  if mix is Some(score) {
    @player.apply_mix(bus, score, tempo)
  }
  let recorder = @take.Recorder(window)
  while true {
    let size = window.next_block(renderer, recorder.written(), ctx.block_size())
    guard size > 0 else { break }
    let status = renderer.render(
      output=bus.output.mut_view(end=size),
      reverb_send=bus.reverb_send.mut_view(end=size),
      delay_send=bus.delay_send.mut_view(end=size),
    ) catch {
      TimeOverflow => raise TimeOverflow
      Sample(error) => raise Sample(error)
    }
    guard status is Completed else { raise TransportExhausted }
    ignore(bus.finish(@master.DEFAULT_GAIN, frames=size))
    recorder.append(bus.output_view.view(end=size))
  }
  let dropped = renderer.rejected_note_count()
  guard dropped == 0 else { raise RejectedNotes(dropped) }
  { rate: self.rate.hz().to_int(), pcm: recorder.finish(), }
}
