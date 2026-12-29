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
  TransportExhausted
  RejectedNotes(Int32)
}

///|
pub impl Show for RenderError with fn output(self, logger) {
  match self {
    InvalidLength(length) => logger.write_string(length.problem())
    InvalidEnding(ending) => logger.write_string(ending.problem())
    TooLong =>
      logger.write_string(
        "a recording cannot exceed \{MAX_FRAMES} stereo frames",
      )
    InvalidSampleRate(rate) =>
      logger.write_string("unsupported sample rate: \{rate} Hz")
    InvalidBlockSize(size) =>
      logger.write_string("unsupported block size: \{size} frames")
    InvalidTempo(bpm) => logger.write_string("unsupported tempo: \{bpm} BPM")
    InvalidSource(problem) => Show::output(problem, logger)
    InvalidMusic(problem) => Show::output(problem, logger)
    Setup(problem) => Show::output(problem, logger)
    Store(_) =>
      logger.write_string("the sound bank exceeds the sample store's capacity")
    Sample(problem) => Show::output(problem, logger)
    TransportExhausted =>
      logger.write_string("the render exceeds the transport's range")
    RejectedNotes(1) => logger.write_string("the sound bank rejected one note")
    RejectedNotes(count) =>
      logger.write_string("the sound bank rejected \{count} notes")
  }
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
  sounds~ : @sound_bank.Sounds = @sounds.standard(),
) -> @player.Player raise RenderError {
  let ctx = standard_context(standard_rate(sample_rate), block_size~)
  @player.Player(
    ctx,
    sounds,
    missing_samples=Loaded(sample => load_sample(ctx, sample)),
  ) catch {
    error => raise Setup(error)
  }
}

///|
/// Render any playable source (Mini text, a frozen draft, or a `@score.Pattern`
/// / `@song.Song`) into owned stereo audio using the unified playback engine.
/// By default plays one cycle of a pattern or one pass of a song, with `Cut`
/// ending. Use `ending=LetRing(Seconds(2))` to keep decay tails without
/// starting the next phrase.
fn map_compile_error(error : @player.CompileError) -> RenderError {
  match error {
    Input(InvalidEdit(message)) => InvalidSource(Mistake(0, message))
    Input(WrongBase) => InvalidSource(Mistake(0, "wrong draft base"))
    Input(IdentityExhausted) =>
      InvalidSource(Internal("the draft has run out of identities"))
    Source(problem) => InvalidSource(problem)
    Refused(Unfit(error)) => InvalidMusic(error)
    Refused(IncompatibleCatalog | UnplayableSound(_, _) as error) =>
      InvalidSource(Mistake(0, "\{error}"))
  }
}

///|
pub fn[S : @player.Source] audio(
  source : S,
  length? : Length,
  ending~ : Ending = Cut,
  sample_rate~ : Int32 = 48000,
  bpm? : Double,
  sounds~ : @sound_bank.Sounds = @sounds.standard(),
) -> Audio raise RenderError {
  let request = Request(length, sample_rate)
  let override_tempo = match bpm {
    Some(value) => Some(recording_tempo(value))
    None => None
  }
  let catalog = sounds.catalog()
  let prepared = S::prepare(source, catalog) catch {
    error => raise map_compile_error(error)
  }
  let info = prepared.info()
  let tempo = match override_tempo {
    Some(value) => value
    None => {
      let authored = info.bpm()
      @transport.Tempo(authored) catch {
        _ => raise InvalidMusic(InvalidTempo(authored))
      }
    }
  }
  let layout = info.layout()
  let duration = match layout {
    Loop => None
    Song(duration, ..) => Some(duration)
  }
  let window = request.window(tempo, duration, ending)
  let block_size = match layout {
    Song(song_duration, repeat=true) => {
      let pass_frames = (@cuts.measure(song_duration, request.rate, tempo) catch {
          Unreachable | TooLong =>
            @cuts.Span::from_frames(BLOCK.to_int64()).unwrap()
        }).frames
      guard pass_frames >= 1 else { raise InvalidMusic(RepeatShorterThanFrame) }
      if pass_frames < BLOCK {
        pass_frames
      } else {
        BLOCK
      }
    }
    _ => BLOCK
  }
  let clock = @transport.Clock::at_start(tempo, request.rate)
  let until = @time.Rational(
    window.onsets_until.to_int64() * tempo.milli_bpm().to_int64(),
    clock.ticks_per_cycle(),
  )
  let player = player(sample_rate~, block_size~, sounds~)
  let cue = player.compile_prepared_for_export(prepared, tempo, until) catch {
    error => raise map_compile_error(error)
  }
  guard window.frames > 0 else {
    return { sample_rate: request.rate.hz().to_int(), samples: [], }
  }
  cue.start() catch {
    StartFaulted(TransportExhausted) => raise TransportExhausted
    PlaybackChanged => raise TransportExhausted
    Sample(error) => raise Sample(error)
  }
  let pcm = @take.record(player, Export(window)) catch {
    error => raise RenderError::from_capture(CaptureError::from_take(error))
  }
  { sample_rate: request.rate.hz().to_int(), samples: pcm, }
}

///|
fn recording_tempo(bpm : Double) -> @transport.Tempo raise RenderError {
  @transport.Tempo(bpm) catch {
    _ => raise InvalidTempo(bpm)
  }
}
