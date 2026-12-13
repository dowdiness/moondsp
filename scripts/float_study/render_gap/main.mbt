// Main package for docs/performance/float-study/voice-render-gap.py: four
// STRIKE-shaped voices rendered through `HitVoice::render`, or ticked in the
// caller's own loop, exported so Node can time them under V8 flags. See
// voice.md, "wasm-gc: rendering through `render`".

///|
fn tuning(hz : Double, drop : Double) -> @hit_voice.HitTuning {
  @hit_voice.HitTuning(
    step_turns=hz / 48000.0,
    ratio=1.5,
    peak_turns=0.5,
    decay_s=0.3,
    depth_decay_share=0.3,
    pitch_drop_ratio=drop,
    pitch_drop_decay_s=0.035,
    drive=1.5,
    sample_rate=@dsp.SampleRate(48000.0),
  ) catch {
    _ => abort("a probe setting was refused")
  }
}

///|
let tunings : FixedArray[@hit_voice.HitTuning] = [
  tuning(89.35, 2.0),
  tuning(252.7, 1.0),
]

///|
let four : FixedArray[@hit_voice.HitVoice] = FixedArray::makei(4, i => {
  @hit_voice.HitVoice(
    attack_s=0.003,
    sample_rate=@dsp.SampleRate(48000.0),
    tuning=tunings[i % 2],
  ) catch {
    _ => abort("a probe setting was refused")
  }
})

///|
let block : FixedArray[Float] = FixedArray::make(256, 0.0)

///|
let blocks : Ref[Int32] = { val: 0, }

///|
#export_name("run_render_4")
pub fn run_render_4(n : Int32) -> Float {
  for _ in 0..<n {
    blocks.val += 1
    for i, v in four {
      v.strike(tunings[(blocks.val + i) % 2])
      v.render(block)
    }
  }
  block[0]
}

///|
#export_name("run_inline_4")
pub fn run_inline_4(n : Int32) -> Float {
  for _ in 0..<n {
    blocks.val += 1
    for i, v in four {
      v.strike(tunings[(blocks.val + i) % 2])
      for j in 0..<256 {
        block[j] = v.tick()
      }
    }
  }
  block[0]
}

///|
#export_name("run_render_4_same")
pub fn run_render_4_same(n : Int32) -> Float {
  for _ in 0..<n {
    for v in four {
      v.strike(tunings[0])
      v.render(block)
    }
  }
  block[0]
}

///|
#export_name("run_inline_4_same")
pub fn run_inline_4_same(n : Int32) -> Float {
  for _ in 0..<n {
    for v in four {
      v.strike(tunings[0])
      for j in 0..<256 {
        block[j] = v.tick()
      }
    }
  }
  block[0]
}

///|
#export_name("run_render_1")
pub fn run_render_1(n : Int32) -> Float {
  for _ in 0..<n {
    blocks.val += 1
    four[0].strike(tunings[blocks.val % 2])
    four[0].render(block)
  }
  block[0]
}

///|
#export_name("run_sum_1")
pub fn run_sum_1(n : Int32) -> Float {
  let mut sum : Float = 0.0
  for _ in 0..<n {
    blocks.val += 1
    four[0].strike(tunings[blocks.val % 2])
    for _ in 0..<256 {
      sum += four[0].tick()
    }
  }
  sum
}
