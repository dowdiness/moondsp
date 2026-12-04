///|
fn gen_stereo() -> @cqc.Generator[Array[Double]] {
  let gen_sample = @cqc.frequency([
    (2, @cqc.pure(0.0)),
    (1, @cqc.elements([1.0 / 65536.0, -1.0 / 65536.0, 1.0, -1.0, 1.5, -2.0])),
    (4, @cqc.int_range(-1200, 1200).map(n => n.to_double() / 1000.0)),
  ])
  @cqc.int_range(0, 40).flat_map(frames => {
    gen_sample.array_with_size(frames * 2)
  })
}

///|
test "prop: stats are the peak, RMS, clipped samples and silent frames of the samples" {
  @qc.quick_check(
    @qc.forall(gen_stereo(), samples => {
      let stats = Stats::of(samples[:], onsets=0)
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
    @qc.forall(@cqc.int_range(0, 2000000).zip(@cqc.int_range(1, 1000)), t => {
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
    }),
    max_success=500,
  )
}

///|
fn gen_declarations() -> @cqc.Generator[
  (String, Array[(String, Array[String])]),
] {
  let decoys = ["// let fake = s(\"bd\");\n", "/* let fake2 = ; */", " ", "\n"]
  @cqc.int_range(1, 5).flat_map(count => {
    @cqc.int_range(0, 3)
    .array_with_size(count)
    .flat_map(noise => {
      @cqc.int_range(0, 1)
      .array_with_size(count)
      .map(refer => {
        let names = [ for i in 0..<count => "l\{i}" ]
        let text = StringBuilder()
        let expected = []
        for i, name in names {
          let references = if i > 0 && refer[i] == 1 {
            [names[i - 1]]
          } else {
            []
          }
          let body = match references {
            [earlier] => "stack(\{earlier}, s(\"let x = ; hh\"))"
            _ => "s(\"bd(3,8)\").gain(0.5)"
          }
          text.write_string("\{decoys[noise[i]]}let \{name} = \{body};\n")
          expected.push((name, references))
        }
        let all = names.join(", ")
        text.write_string("stack(\{all})")
        (text.to_string(), expected)
      })
    })
  })
}

///|
test "prop: declarations are found with the declarations they refer to, outside quotes and comments" {
  @qc.quick_check(
    @qc.forall(gen_declarations(), t => {
      let (text, expected) = t
      bindings(text).map(b => (b.name, b.references)) == expected
    }),
    max_success=300,
  )
}

///|
test "prop: silencing declarations keeps the score valid and drops their sound" {
  @qc.quick_check(
    @qc.forall(gen_declarations(), t => {
      let (text, _) = t
      let all = bindings(text)
      let silenced = silence(text, all)
      accepted(text) &&
      accepted(silenced) &&
      bindings(silenced).map(b => silenced[b.start:b.end].to_owned()) ==
      all.map(_ => " s(\"~\")")
    }),
    max_success=300,
  )
}

///|
fn gen_layered_song() -> @cqc.Generator[String] {
  let sounds = [
    "s(\"bd sd\").gain(0.5)", "note(\"60 64\").s(\"pluck\").room(0.4)", "chord(\"C Am\").s(\"pad\").pan(-0.5)",
  ]
  @cqc.int_range(1, 3).flat_map(count => {
    @cqc.int_range(1, (1 << count) - 1)
    .array_with_size(2)
    .flat_map(masks => {
      @cqc.int_range(0, 1)
      .array_with_size(2)
      .map(inline => {
        let lets = [
          for i in 0..<count => "let v\{i} = \{sounds[i]};\n"
        ].join("")
        let sections = masks.mapi((i, mask) => {
          let used = [ for j in 0..<count if ((mask >> j) & 1) == 1 => "v\{j}" ]
          if inline[i] == 1 {
            used.push("s(\"hh*4\").gain(0.2)")
          }
          let layers = used.join(",")
          "section(\"s\{i}\",1,stack(\{layers}))"
        })
        let defs = sections.join(",")
        "\{lets}song(bpm(120),\{defs},part(\"p0\",\"s0\"),part(\"p1\",\"s1\"))"
      })
    })
  })
}

///|
test "prop: the solo layers and what is left add up to the whole render" {
  let store = sample_store(@bank.files())
  @qc.quick_check(
    @qc.forall(gen_layered_song(), text => {
      let (player, score) = prepare(text, store) catch { _ => return false }
      let frames = 4L * RATE.to_int64()
      let (whole, whole_onsets) = play(player, score, frames) catch {
        _ => return false
      }
      let solos = solo_layers(text, store, frames) catch { _ => return false }
      let declared = bindings(text).filter(b => b.references.is_empty())
      let (rest, rest_onsets, rest_heard) = try {
        let (p, s) = prepare(silence(text, declared), store)
        let (samples, onsets) = play(p, s, frames)
        (samples, onsets, solos.iter().any(l => l.0 == "(rest)"))
      } catch {
        _ => return false
      }
      let layer_solos = solos.filter(l => l.0 != "(rest)")
      layer_solos.map(l => l.0) == declared.map(b => b.name) &&
      rest_heard == (Stats::of(rest[:], onsets=0).peak > 0.0) &&
      layer_solos.fold(init=rest_onsets.length(), (n, l) => {
        n + l.2.length() - rest_onsets.length()
      }) ==
      whole_onsets.length() &&
      whole
      .iter()
      .mapi((i, x) => (i, x))
      .all(p => {
        let (i, x) = p
        let sum = layer_solos.fold(init=rest[i], (a, l) => a + l.1[i] - rest[i])
        (sum - x).abs() < 1.0e-9
      })
    }),
    max_success=6,
  )
}

///|
fn sine(hz : Double, frames : Int32, amplitude : Double) -> Array[Double] {
  let samples = []
  for i in 0..<frames {
    let x = amplitude *
      @math.sin(2.0 * @math.PI * hz * i.to_double() / RATE.to_double())
    samples.push(x)
    samples.push(x)
  }
  samples
}

///|
test "prop: a sine's brightness is its frequency, whatever its level" {
  let gen = @cqc.int_range(100, 12000).zip(
    @cqc.int_range(1, 4).zip(@cqc.int_range(1, 100)),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (hz, (windows, percent)) = t
      let frames = windows * WINDOW
      let loud = Stats::of(sine(hz.to_double(), frames, 0.5)[:], onsets=0)
      let quiet = Stats::of(
        sine(hz.to_double(), frames, 0.5 * percent.to_double() / 100.0)[:],
        onsets=0,
      )
      match (loud.brightness, quiet.brightness) {
        (Some(a), Some(b)) =>
          (a / hz.to_double() - 1.0).abs() < 0.02 && (a - b).abs() < 1.0e-6 * a
        _ => false
      }
    }),
    max_success=200,
  )
}

///|
test "prop: silence has no brightness, and a higher sine is brighter" {
  let gen = @cqc.int_range(100, 6000).zip(@cqc.int_range(0, 3))
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (hz, frames) = t
      let silent = Array::make(frames * 2 * WINDOW, 0.0)
      let low = Stats::of(sine(hz.to_double(), WINDOW, 0.5)[:], onsets=0)
      let high = Stats::of(sine(hz.to_double() * 1.5, WINDOW, 0.5)[:], onsets=0)
      Stats::of(silent[:], onsets=0).brightness is None &&
      (match (low.brightness, high.brightness) {
        (Some(l), Some(h)) => h > l
        _ => false
      })
    }),
    max_success=200,
  )
}

///|
test "prop: two tones' brightness is their frequencies weighted by their levels" {
  let gen = @cqc.int_range(200, 2000).zip(
    @cqc.int_range(3000, 10000).zip(@cqc.int_range(1, 9)),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (low, (high, tenths)) = t
      let a = tenths.to_double() / 10.0
      let b = 1.0 - a
      let frames = 3 * WINDOW
      let x = sine(low.to_double(), frames, 0.5 * a)
      let y = sine(high.to_double(), frames, 0.5 * b)
      let mixed = x.mapi((i, v) => v + y[i])
      let expected = (a * low.to_double() + b * high.to_double()) / (a + b)
      match Stats::of(mixed[:], onsets=0).brightness {
        Some(hz) => (hz / expected - 1.0).abs() < 0.03
        None => false
      }
    }),
    max_success=200,
  )
}
