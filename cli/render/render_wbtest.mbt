///|
fn gen_stereo() -> @cqc.Generator[Array[Double]] {
  let gen_sample = @cqc.frequency([
    (2, @cqc.pure(0.0)),
    (1, @cqc.elements([1.0 / 65536.0, -1.0 / 65536.0, 1.0, -1.0, 1.5, -2.0])),
    (
      4,
      @cqc.int_range(-1200, 1200, inclusive=false).map(n => {
        n.to_double() / 1000.0
      }),
    ),
  ])
  @cqc.int_range(0, 40, inclusive=false).flat_map(frames => {
    gen_sample.array_with_size(frames * 2)
  })
}

///|
test "prop: stats are the peak, RMS, clipped samples and silent frames of the samples" {
  @qc.quick_check(
    @qc.forall(gen_stereo(), samples => {
      let pcm = samples.map(Float::from_double)
      let samples = pcm.map(Float::to_double)
      let stats = Stats::analyze(pcm[:], onsets=0)
      let frames = samples.length() / 2
      let loud = (i : Int32) => {
        samples[i * 2].abs() > SILENCE || samples[i * 2 + 1].abs() > SILENCE
      }
      let mut silent = 0
      while silent < frames && !loud(silent) {
        silent += 1
      }
      let mean_square = samples.fold(init=0.0, (a, x) => a + x * x) /
        @cmp.maximum(1, samples.length()).to_double()
      stats.frames == frames &&
      stats.peak == samples.fold(init=0.0, (a, x) => a.max(x.abs())) &&
      (stats.rms - mean_square.sqrt()).abs() < 1.0e-12 &&
      stats.clipped == samples.filter(x => x.abs() > 1.0).length() &&
      stats.leading_silence == silent
    }),
    max_success=500,
  )
}

///|
test "prop: a level has a dBFS value exactly when it is audible, rising with the level" {
  @qc.quick_check(
    @qc.forall(
      @cqc.int_range(0, 2000000, inclusive=false).zip(
        @cqc.int_range(1, 1000, inclusive=false),
      ),
      t => {
        let level = t.0.to_double() / 1000000.0
        let louder = level * (1.0 + t.1.to_double() / 100.0)
        match (dbfs(level), dbfs(louder)) {
          (None, _) => level <= SILENCE
          (Some(db), Some(louder_db)) =>
            level > SILENCE &&
            louder_db > db &&
            (@math.pow(10.0, db / 20.0) - level).abs() < 1.0e-9
          (Some(_), None) => false
        }
      },
    ),
    max_success=500,
  )
}

///|
fn sine(hz : Double, frames : Int32, amplitude : Double) -> Array[Float] {
  let samples = []
  for i in 0..<frames {
    let x = amplitude *
      @math.sin(2.0 * @math.PI * hz * i.to_double() / RATE.to_double())
    samples.push(Float::from_double(x))
    samples.push(Float::from_double(x))
  }
  samples
}

///|
test "prop: a sine's brightness is its frequency, whatever its level" {
  let gen = @cqc.int_range(100, 12000, inclusive=false).zip(
    @cqc.int_range(1, 4, inclusive=false).zip(
      @cqc.int_range(1, 100, inclusive=false),
    ),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (hz, (windows, percent)) = t
      let frames = windows * WINDOW
      let pcm = sine(hz.to_double(), frames, percent.to_double() / 100.0)
      let loud = Stats::analyze(pcm[:], onsets=0)
      let quiet = Stats::analyze(pcm.map(x => x * 0.125)[:], onsets=0)
      match (loud.brightness, quiet.brightness) {
        (Some(a), Some(b)) =>
          (a / hz.to_double() - 1.0).abs() < 0.02 && (a - b).abs() < 1.0e-6 * a
        _ => false
      }
    }),
    max_success=100,
  )
}

///|
test "prop: silence has no brightness, and a higher sine is brighter" {
  let gen = @cqc.int_range(100, 6000, inclusive=false).zip(
    @cqc.int_range(0, 3, inclusive=false),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (hz, frames) = t
      let silent : Array[Float] = Array::make(frames * 2 * WINDOW, 0.0)
      let low = Stats::analyze(sine(hz.to_double(), WINDOW, 0.5)[:], onsets=0)
      let high = Stats::analyze(
        sine(hz.to_double() * 1.5, WINDOW, 0.5)[:],
        onsets=0,
      )
      Stats::analyze(silent[:], onsets=0).brightness is None &&
      (match (low.brightness, high.brightness) {
        (Some(l), Some(h)) => h > l
        _ => false
      })
    }),
    max_success=100,
  )
}

///|
test "prop: two tones' brightness is their frequencies weighted by their levels" {
  let gen = @cqc.int_range(200, 2000, inclusive=false).zip(
    @cqc.int_range(3000, 10000, inclusive=false).zip(
      @cqc.int_range(1, 9, inclusive=false),
    ),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (low, (high, tenths)) = t
      let a = tenths.to_double() / 10.0
      let b = 1.0 - a
      let frames = 2 * WINDOW
      let x = sine(low.to_double(), frames, 0.5 * a)
      let y = sine(high.to_double(), frames, 0.5 * b)
      let mixed = x.mapi((i, v) => v + y[i])
      let expected = (a * low.to_double() + b * high.to_double()) / (a + b)
      match Stats::analyze(mixed[:], onsets=0).brightness {
        Some(hz) => (hz / expected - 1.0).abs() < 0.03
        None => false
      }
    }),
    max_success=100,
  )
}

///|
test "layer_brightness and layer_notes_per_second aggregate over active parts only" {
  let silent_part : Stats = {
    frames: 2 * RATE,
    peak: 0.0,
    rms: 0.0,
    clipped: 0,
    leading_silence: 2 * RATE,
    brightness: None,
    onsets: 0,
  }
  let active_a : Stats = {
    frames: 2 * RATE,
    peak: 0.5,
    rms: 0.1,
    clipped: 0,
    leading_silence: 0,
    brightness: Some(2000.0),
    onsets: 8,
  }
  let active_b : Stats = {
    frames: 2 * RATE,
    peak: 0.5,
    rms: 0.3,
    clipped: 0,
    leading_silence: 0,
    brightness: Some(4000.0),
    onsets: 4,
  }
  let whole_diluted : Stats = {
    frames: 9 * RATE,
    peak: 0.5,
    rms: 0.08,
    clipped: 0,
    leading_silence: 2 * RATE,
    brightness: Some(1500.0),
    onsets: 12,
  }
  fn layer(stats : Stats, parts : Array[Stats]) -> Layer {
    let sections = parts.map(stats => { referenced: true, stats, })
    {
      definition: Some("layer"),
      stats,
      sections: sections[:],
      silent_parts: [],
    }
  }
  let sparse = layer(whole_diluted, [
    silent_part, active_a, silent_part, active_b,
  ])
  // Active frames: 4s with 12 onsets => 3.0 notes/s (not 12/9 = 1.33).
  assert_true((layer_notes_per_second(sparse) - 3.0).abs() < 1.0e-9)
  // RMS*frames weighted brightness: (0.1*2000 + 0.3*4000) / 0.4 = 3500.0.
  match layer_brightness(sparse) {
    Some(hz) => assert_true((hz - 3500.0).abs() < 1.0e-9)
    None => fail("expected active brightness")
  }
  // Silent layer across all parts reports None brightness and 0.0 notes/s.
  let muted = layer(
    { ..silent_part, frames: 4 * RATE, leading_silence: 4 * RATE, },
    [silent_part, silent_part],
  )
  assert_true(layer_brightness(muted) is None)
  assert_eq(layer_notes_per_second(muted), 0.0)
  // Pattern with no sections falls back to whole-render stats.
  let pattern_layer = layer(active_a, [])
  assert_eq(layer_brightness(pattern_layer), Some(2000.0))
  assert_true((layer_notes_per_second(pattern_layer) - 4.0).abs() < 1.0e-9)
}

///|
test "skipping leading silence preserves a fractional onset carried across a block" {
  let source =
    #|delay(0.04);
    #|song(
    #|  bpm(480),
    #|  section("a", 1/4, s("bd sd").fast(2).pan(sine).room(1).delay(0.5)),
    #|  part("p", "a", 2047/192000)
    #|)
  let player = player_with(sample_store(@bank.files()))
  let cue = match @check.check(source, player) {
    Accepted(accepted) => accepted.cue
    Refused(r) => fail(r.message())
  }
  cue.start()
  let baseline = @offline.capture(player, @offline.Frames(2048)).samples()
  assert_true(baseline[512:4096].iter().any(sample => sample != 0.0))
  let playback = cue.player
  let start = cue.start_skipping_leading_silence(max_skip_frames=2048U)
  assert_eq(start, 128L)
  for block = start.to_int(); block < 2048; block = block + BLOCK {
    assert_true(playback.process() is None)
    for i in 0..<BLOCK {
      assert_eq(playback.output().left()[i], baseline[2 * (block + i)])
      assert_eq(playback.output().right()[i], baseline[2 * (block + i) + 1])
    }
  }
}

///|
fn solo_waveforms(
  render : OfflineRender,
) -> Array[(ArrayView[Float], OnsetCounts)] raise RenderFailure {
  render.spec.solos.map(solo => render.play(render.cue_solo(solo)))
}

///|
test "group let layer renders the sum of its member lets and separates from other layers" {
  let source =
    #|let kick = s("bd ~ sd ~").gain(0.5);
    #|let hats = s("hh*4").gain(0.2);
    #|let beat = stack(kick, hats);
    #|let keys = note("C4 E4").s("piano_c4");
    #|song(
    #|  bpm(480),
    #|  section("a", 1, stack(beat, keys)),
    #|  part("p1", "a")
    #|)
  let store = sample_store(@bank.files())
  let p = player_with(store)
  let accepted = match @check.check(source, p) {
    Accepted(accepted) => accepted
    Refused(r) => fail(r.message())
  }
  let render = OfflineRender(accepted, ending=Cut, layers=true)
  let (whole, whole_onsets) = render.play(render.cue)
  let solos = solo_waveforms(render)
  let (kick, kick_onsets) = solos[0]
  let (hats, hats_onsets) = solos[1]
  let (beat, beat_onsets) = solos[2]
  let (keys, keys_onsets) = solos[3]
  @debug.assert_eq(kick_onsets.total + hats_onsets.total, beat_onsets.total)
  @debug.assert_eq(beat_onsets.total + keys_onsets.total, whole_onsets.total)
  for i in 0..<whole.length() {
    // Solo renders round each layer separately; the whole mixes before rounding.
    assert_true((kick[i] + hats[i] - beat[i]).abs() < 2.4e-7)
    assert_true((beat[i] + keys[i] - whole[i]).abs() < 2.4e-7)
  }
}

///|
fn gen_layered_song() -> @cqc.Generator[String] {
  let sounds = [
    "s(\"bd sd\").gain(0.25)", "s(\"sd sd\").gain(0.125)", "s(\"hh ~\").pan(-0.5)",
  ]
  @cqc.int_range(1, sounds.length(), inclusive=true).flat_map(count => {
    @cqc.int_range(1, (1 << count) - 1, inclusive=true)
    .array_with_size(2)
    .flat_map(masks => {
      @cqc.elements([false, true])
      .array_with_size(2)
      .map(inline => {
        let lets = [
          for i in 0..<count => "let v\{i} = \{sounds[i]};\n"
        ].join("")
        let sections = masks.mapi((i, mask) => {
          let used = [ for j in 0..<count if ((mask >> j) & 1) == 1 => "v\{j}" ]
          if inline[i] {
            used.push("s(\"hh*4\").gain(0.2)")
          }
          let layers = used.join(",")
          "section(\"s\{i}\",1,stack(\{layers}))"
        })
        let defs = sections.join(",")
        "\{lets}song(bpm(480),\{defs},part(\"p0\",\"s0\"),part(\"p1\",\"s1\"))"
      })
    })
  })
}

///|
test "prop: disjoint dry drum solos plus inline audio reconstruct the mix" {
  let store = sample_store(@bank.files())
  @qc.quick_check(
    @qc.forall(gen_layered_song(), text => {
      let p = try! player_with(store)
      let accepted = match (@check.check(text, p) catch { _ => return false }) {
        Accepted(accepted) => accepted
        Refused(_) => return false
      }
      let render = OfflineRender(accepted, ending=Cut, layers=true) catch {
        _ => return false
      }
      let (whole, whole_onsets) = render.play(render.cue) catch {
        _ => return false
      }
      let solos = solo_waveforms(render) catch { _ => return false }
      solos.fold(init=0, (n, l) => n + l.1.total) == whole_onsets.total &&
      whole
      .iter()
      .mapi((i, x) => (i, x))
      .all(pair => {
        let (i, x) = pair
        let sum : Float = solos.fold(init=0.0, (a, l) => a + l.0[i])
        // Up to three independently rounded layers, plus the remaining render.
        (sum - x).abs() < 4.8e-7
      })
    }),
    max_success=5,
  )
}

///|
test "player_with rejects a catalog with host-defined instruments as IncompatibleCatalog" {
  let store = sample_store(@bank.files())
  let custom = @sound.Catalog::standard().add_instrument("stone")
  let mut incompatible = false
  try {
    let _ = player_with(store, catalog=custom)
  } catch {
    IncompatibleCatalog => incompatible = true
    _ => ()
  }
  assert_true(incompatible)
}
