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
  OffTempo(@transport.TempoOutOfRange)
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
  text : String
  warnings : Array[Warning]
  /// Nearest its limit first. There is always one, for the text.
  budgets : Array[@mini.Spending]
}

///|
pub(all) enum Verdict {
  Accepted(AcceptedScore)
  Refused(Refusal)
}

///|
pub struct Checked {
  verdict : Verdict
  /// The sounds the score can name, unless those written above it are wrong.
  catalog : @sound.Catalog?
}

///|
/// Nothing can be said of the score.
#derive(Eq, @debug.Debug)
pub(all) suberror CheckError {
  /// A project's sample does not fit the others or the sounds of the score.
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
  catalog : @sound.Catalog,
  samples : ArrayView[@sample_assets.Entry],
) -> @sound.Catalog raise CheckError {
  for entry in samples; catalog = catalog {
    match @sample_assets.declare_sample(catalog, entry.name, entry.root) {
      Ok(next) => continue next
      Err(message) => raise UnusableSample(message)
    }
  } nobreak {
    catalog
  }
}

///|
/// Read the score, with the sounds written above it and the `samples` of its
/// project, and ask a player to accept it. Opens no recording.
pub fn check(
  text : String,
  samples~ : ArrayView[@sample_assets.Entry] = [],
) -> Checked raise CheckError {
  let { score, sounds, } = @instrument.read(text, @sounds.standard()) catch {
    Mistake(at, message) =>
      return {
        verdict: Refused(Refusal::unready(text, Mistake(at, message))),
        catalog: None,
      }
  }
  let catalog = add_samples(sounds.catalog(), samples)
  { verdict: admit(score, sounds, catalog), catalog: Some(catalog), }
}

///|
fn player_with(
  store : @moondsp.SampleStore,
  sounds : @player.Sounds,
  catalog : @sound.Catalog,
) -> @player.Player {
  try {
    let context = @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(RATE.to_double()),
      block_size=BLOCK,
      samples=store,
    )
    @player.Player(context, sounds, catalog~)
  } catch {
    error => abort("\{RATE} Hz in \{BLOCK}-frame blocks: \{error}")
  }
}

///|
fn admit(
  text : String,
  sounds : @player.Sounds,
  catalog : @sound.Catalog,
) -> Verdict raise CheckError {
  let draft = @mini.Draft(text, catalog~) catch {
    error => raise UnreadableSource(error)
  }
  let store = try! @moondsp.SampleStore(
    max_entries=catalog.samples().length(),
    max_frames=FrameCount(@sample_bank.MAX_FRAMES),
    capacity=ScalarCount(@sample_bank.STORE_SCALARS),
  )
  let player = player_with(store, sounds, catalog)
  let { info, spendings, } = match
    draft.check_playback_within(player.query_window()) {
    Ok(playable) => playable
    Err(diagnostic) =>
      return Refused(Refusal::unready(text, diagnostic.problem()))
  }
  ignore(
    @transport.Tempo(info.bpm()) catch {
      error => return Refused(OffTempo(error))
    },
  )
  let input = match draft.prepare_playback() {
    Ok(input) => input
    Err(diagnostic) =>
      return Refused(Refusal::unready(text, diagnostic.problem()))
  }
  let (cue, compiled) = player.compile_measured(input) catch {
    Input(error) => raise UnreadableSource(error)
    Source(error) => return Refused(Refusal::unready(text, error))
    Refused(error) => return Refused(Uncued(error))
  }
  let warnings = cue.score().info
    .warnings()
    .map(warning => {
      position: @mini.TextPosition(text, warning.at()),
      message: warning.message(),
    })
  let budgets = @mini.nearest_limits([..spendings, ..compiled])
  Accepted({ player, store, cue, text, warnings, budgets, })
}
