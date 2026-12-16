///|
pub struct Compilation {
  delay : DelayConfig
  master : MasterConfig
}

///|
pub fn compile_for(
  self : PlaybackInput,
  request : @compiled.Request,
) -> (@compiled.Output, Compilation) raise SourceProblem {
  let tracked = self.resolve()
  let score = tracked.score
  let job = score_job(Write(tracked), request.window, request.hz, request.keys)
  let compiled = for result = job.advance() {
    if result is Some(s) {
      break s
    }
    continue job.advance()
  }
  (
    @compiled.pack(compiled.program, self.catalog),
    { delay: score.delay, master: score.master, },
  )
}
