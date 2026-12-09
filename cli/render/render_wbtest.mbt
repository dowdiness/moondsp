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
      let stats = Stats::of(pcm[:], onsets=0)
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
      let loud = Stats::of(pcm[:], onsets=0)
      let quiet = Stats::of(pcm.map(x => x * 0.125)[:], onsets=0)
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
      let low = Stats::of(sine(hz.to_double(), WINDOW, 0.5)[:], onsets=0)
      let high = Stats::of(sine(hz.to_double() * 1.5, WINDOW, 0.5)[:], onsets=0)
      Stats::of(silent[:], onsets=0).brightness is None &&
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
      match Stats::of(mixed[:], onsets=0).brightness {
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
  let sparse : Layer = {
    name: "hats",
    stats: whole_diluted,
    sections: [silent_part, active_a, silent_part, active_b],
  }
  // Active frames: 4s with 12 onsets => 3.0 notes/s (not 12/9 = 1.33).
  assert_true((layer_notes_per_second(sparse) - 3.0).abs() < 1.0e-9)
  // RMS*frames weighted brightness: (0.1*2000 + 0.3*4000) / 0.4 = 3500.0.
  match layer_brightness(sparse) {
    Some(hz) => assert_true((hz - 3500.0).abs() < 1.0e-9)
    None => fail("expected active brightness")
  }
  // Silent layer across all parts reports None brightness and 0.0 notes/s.
  let muted : Layer = {
    name: "unused",
    stats: { ..silent_part, frames: 4 * RATE, leading_silence: 4 * RATE, },
    sections: [silent_part, silent_part],
  }
  assert_true(layer_brightness(muted) is None)
  assert_eq(layer_notes_per_second(muted), 0.0)
  // Pattern with no sections falls back to whole-render stats.
  let pattern_layer : Layer = { name: "loop", stats: active_a, sections: [], }
  assert_eq(layer_brightness(pattern_layer), Some(2000.0))
  assert_true((layer_notes_per_second(pattern_layer) - 4.0).abs() < 1.0e-9)
}

///|
test "muted_for_solo keeps transitive dependencies and dependents only" {
  let source =
    #|let kick = s("bd");
    #|let hats = s("hh");
    #|let beat = stack(kick, hats);
    #|let sparse = stack(kick, s("sd"));
    #|let keys = note("C4").s("piano_c4");
    #|stack(beat, sparse, keys)
  let decls = @mini.Draft(source).declarations()
  @debug.assert_eq(muted_for_solo(decls, "kick").map(d => d.name), [
    "hats", "keys",
  ])
  @debug.assert_eq(muted_for_solo(decls, "hats").map(d => d.name), [
    "kick", "sparse", "keys",
  ])
  @debug.assert_eq(muted_for_solo(decls, "beat").map(d => d.name), [
    "sparse", "keys",
  ])
  @debug.assert_eq(muted_for_solo(decls, "sparse").map(d => d.name), [
    "hats", "beat", "keys",
  ])
  @debug.assert_eq(muted_for_solo(decls, "keys").map(d => d.name), [
    "kick", "hats", "beat", "sparse",
  ])
}

///|
fn solo_waveforms(
  text : String,
  decls : Array[@mini.LetDeclaration],
  store : @moondsp.SampleStore,
  frames : Int64,
) -> Array[(ReadOnlyArray[Float], OnsetCounts)] raise RenderFailure {
  decls.map(d => {
    render_solo(
      silence_declarations(text, muted_for_solo(decls, d.name)),
      store,
      frames,
    )
  })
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
  let (cue, decls) = match @check.check(source, p) {
    Accepted(cue, declarations~, ..) => (cue, declarations)
    Refused(r) => fail(r.message())
  }
  let frames = RATE.to_int64() / 2L
  let (whole, whole_onsets) = play(p, cue, frames)
  let solos = solo_waveforms(source, decls, store, frames)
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
    "s(\"bd sd\").gain(0.5)", "note(\"60 64\").s(\"pluck\").room(0.4)", "chord(\"C Am\").s(\"pad\").pan(-0.5)",
  ]
  @cqc.int_range(1, 3, inclusive=false).flat_map(count => {
    @cqc.int_range(1, (1 << count) - 1, inclusive=false)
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
test "prop: the solo layers and what is left add up to the whole render" {
  let store = sample_store(@bank.files())
  @qc.quick_check(
    @qc.forall(gen_layered_song(), text => {
      let p = player_with(store)
      let (cue, decls) = match
        (@check.check(text, p) catch { _ => return false }) {
        Accepted(cue, declarations~, ..) => (cue, declarations)
        Refused(_) => return false
      }
      let frames = RATE.to_int64()
      let (whole, whole_onsets) = play(p, cue, frames) catch {
        _ => return false
      }
      let solos = solo_waveforms(text, decls, store, frames) catch {
        _ => return false
      }
      let (rest, rest_onsets) = render_solo(
        silence_declarations(text, decls),
        store,
        frames,
      ) catch {
        _ => return false
      }
      solos.fold(init=rest_onsets.total, (n, l) => {
        n + l.1.total - rest_onsets.total
      }) ==
      whole_onsets.total &&
      whole
      .iter()
      .mapi((i, x) => (i, x))
      .all(pair => {
        let (i, x) = pair
        let sum = solos.fold(init=rest[i], (a, l) => a + l.0[i] - rest[i])
        // Up to three independently rounded layers, plus the remaining render.
        (sum - x).abs() < 4.8e-7
      })
    }),
    max_success=5,
  )
}
