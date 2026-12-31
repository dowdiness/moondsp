///|
/// The player that a score is checked for, measured with and heard on in Live.
pub const RATE : Int32 = 48000

///|
pub const BLOCK : Int32 = 128

///|
#derive(Eq, @debug.Debug)
pub(all) enum Refusal {
  /// With its place in the text, if it has one.
  Unready(@mini.SourceProblem, @mini.TextPosition?)
  OffTempo(@meter.TempoOutOfRange)
  Uncued(@player.AdmissionError)
}

///|
pub fn Refusal::message(self : Refusal) -> String {
  match self {
    Unready(problem, _) => problem.message()
    OffTempo(error) => error.message()
    Uncued(error) => "\{error}"
  }
}

///|
/// `problem` in the source `text`.
pub fn Refusal::unready(
  text : String,
  problem : @mini.SourceProblem,
) -> Refusal {
  Unready(problem, problem.at().map(at => @mini.TextPosition(text, at)))
}

///|
#derive(Eq, @debug.Debug)
pub(all) struct Warning {
  position : @mini.TextPosition
  message : String
}

///|
/// A score that a player accepts, ready to play on that player. Only `check`
/// makes one, so whatever takes it cannot be given a refused score.
pub struct AcceptedScore {
  player : @player.Player
  /// The player's waveforms. `check` loads none.
  store : @moondsp.SampleStore
  cue : @player.Cue
  /// What the cue was compiled from.
  song : @song.Song
  info : @mini.ScoreInfo
  text : String
  warnings : Array[Warning]
  /// Nearest its limit first. There is always one, for the text.
  budgets : Array[@song.Spending]
}

///|
/// The same score, to be played at another tempo.
pub fn AcceptedScore::with_tempo(
  self : AcceptedScore,
  tempo : @meter.Tempo,
) -> AcceptedScore raise @player.FitError {
  { ..self, cue: self.cue.with_tempo(tempo), }
}

///|
pub(all) enum Verdict {
  Accepted(AcceptedScore)
  Refused(Refusal)
}

///|
/// Nothing can be said of the score.
#derive(Eq, @debug.Debug)
pub(all) suberror CheckError {
  /// A project's sample does not fit the others.
  UnusableSample(String)
  UnreadableSource(@mini.DraftEditError)
}

///|
pub fn CheckError::message(self : CheckError) -> String {
  match self {
    UnusableSample(message) => message
    UnreadableSource(InvalidEdit(message)) =>
      "cannot read the source: \{message}"
    UnreadableSource(WrongBase) => "cannot read the source: stale draft version"
    UnreadableSource(IdentityExhausted) =>
      "cannot read the source: source identities exhausted"
  }
}

///|
/// Add the samples of a project to `catalog`.
pub fn add_samples(
  catalog : @palette.Catalog,
  samples : ArrayView[@sample_files.Entry],
) -> @palette.Catalog raise CheckError {
  for entry in samples; catalog = catalog {
    let next = @sample_files.declare_sample(catalog, entry.name, entry.root) catch {
      ManifestError(message) => raise UnusableSample(message)
    }
    continue next
  } nobreak {
    catalog
  }
}

///|
/// Read the score, with the sounds written above it and the `samples` of its
/// project, and ask a player to accept it. Opens no recording.
pub fn check(
  text : String,
  samples~ : ArrayView[@sample_files.Entry] = [],
) -> Verdict raise CheckError {
  let bank = @presets.standard()
  let samples = add_samples(bank.catalog(), samples)
  let { score, sounds, .. } = @text.read(text, bank, samples) catch {
    problem => return Refused(Refusal::unready(text, problem))
  }
  admit(score, sounds)
}

///|
fn player_with(
  store : @moondsp.SampleStore,
  sounds : @sound_bank.Sounds,
) -> @player.Player {
  try {
    let context = @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(RATE.to_double()),
      block_size=BLOCK,
      samples=store,
    )
    @player.Player(context, sounds)
  } catch {
    error => abort("\{RATE} Hz in \{BLOCK}-frame blocks: \{error}")
  }
}

///|
fn admit(
  text : String,
  sounds : @sound_bank.Sounds,
) -> Verdict raise CheckError {
  let catalog = sounds.catalog()
  let draft = @mini.Draft(text, catalog~) catch {
    error => raise UnreadableSource(error)
  }
  let store = try! @moondsp.SampleStore(
    max_entries=catalog.samples().length(),
    max_frames=FrameCount(@presets.DEFAULT_SAMPLE_MAX_FRAMES),
    capacity=ScalarCount(@presets.DEFAULT_STORE_SCALARS),
  )
  let player = player_with(store, sounds)
  let { info, spendings, } = match
    draft.check_playback_within(player.query_window()) {
    Ok(playable) => playable
    Err(diagnostic) =>
      return Refused(Refusal::unready(text, diagnostic.problem))
  }
  ignore(
    @meter.Tempo(info.bpm()) catch {
      error => return Refused(OffTempo(error))
    },
  )
  let input = match draft.prepare_playback() {
    Ok(input) => input
    Err(diagnostic) =>
      return Refused(Refusal::unready(text, diagnostic.problem))
  }
  let song = input.to_song() catch {
    error => return Refused(Refusal::unready(text, error))
  }
  let (cue, compiled) = player.compile_measured(song) catch {
    Source(error) =>
      return Refused(
        Refusal::unready(text, @mini.SourceProblem::from_song(error)),
      )
    Refused(error) => return Refused(Uncued(error))
  }
  let warnings = info
    .warnings()
    .map(warning => {
      position: @mini.TextPosition(text, warning.at),
      message: warning.message,
    })
  let budgets = @song.nearest_limits([..spendings, ..compiled])
  Accepted({ player, store, cue, song, info, text, warnings, budgets, })
}
