import type { AudioEngine } from "./audio";
import type { Notice } from "./notice";

type Take = { stop(): void; finished: Promise<Blob> };

function startTake(engine: AudioEngine): Take {
  const tap = engine.captureOutput();
  let recorder: MediaRecorder;
  try {
    recorder = new MediaRecorder(tap.stream);
    recorder.start();
  } catch (error) {
    tap.dispose();
    throw error;
  }
  const finished = new Promise<Blob>((resolve, reject) => {
    const chunks: Blob[] = [];
    recorder.ondataavailable = ({ data }) => { if (data.size) chunks.push(data); };
    recorder.onerror = () => reject(new Error("Audio recording failed. Try starting a new take."));
    recorder.onstop = () => {
      if (!chunks.length) reject(new Error("No audio was recorded. Try a longer take."));
      else resolve(new Blob(chunks, { type: chunks[0].type || recorder.mimeType }));
    };
  }).finally(tap.dispose);
  return { finished, stop: () => recorder.stop() };
}

type Idle = "paused" | "ready";
type Finishing = { kind: "finishing"; after: Idle };
type Phase = Idle | { kind: "recording"; stop(after: Idle): void } | Finishing;

export function mountRecording(button: HTMLButtonElement, engine: AudioEngine, notice: Notice) {
  if (typeof MediaRecorder === "undefined") {
    button.disabled = true;
    button.title = "Audio recording is unavailable in this browser";
    return null;
  }
  let phase: Phase = "paused";
  const lifetime = new AbortController();

  function enter(next: Phase) {
    phase = next;
    const idle = typeof next === "string";
    button.dataset.recording = String(!idle);
    button.textContent = idle ? "Record" : "Save take";
    button.title = next === "paused" ? "Play the score to record its audio"
      : next === "ready" ? "Record the playing audio" : "Finish recording and download the audio";
    const click = next === "ready" ? record : !idle && next.kind === "recording" ? () => next.stop("ready") : null;
    button.onclick = click;
    button.disabled = click === null;
  }
  function record() {
    let take: Take;
    try {
      take = startTake(engine);
    } catch (error) {
      notice.say(`Couldn't start recording: ${error instanceof Error ? error.message : error}`);
      return;
    }
    // An encoder that ends on its own leaves playback ready for another take.
    const finishing: Finishing = { kind: "finishing", after: "ready" };
    enter({ kind: "recording", stop(after) {
      finishing.after = after;
      enter(finishing);
      take.stop();
    } });
    function settled(report: () => void) {
      if (lifetime.signal.aborted) return; // The tap is released, but there is no UI to receive the result.
      enter(finishing.after);
      report();
    }
    void take.finished.then(audio => settled(() => {
      const extension = audio.type.split(";")[0].split("/")[1];
      const link = document.createElement("a");
      link.download = `moondsp-take.${extension === "mp4" ? "m4a" : extension}`;
      const url = URL.createObjectURL(audio);
      link.href = url;
      link.click();
      window.setTimeout(() => URL.revokeObjectURL(url), 0);
      notice.say(`Recording downloaded as ${link.download}.`, { transient: true });
    }), error => settled(() => notice.say(error instanceof Error ? error.message : String(error))));
  }
  enter(phase);
  return {
    setPlaying(playing: boolean) {
      const idle: Idle = playing ? "ready" : "paused";
      if (typeof phase === "string") enter(idle);
      else if (phase.kind === "finishing") phase.after = idle;
      else if (!playing) phase.stop("paused");
    },
    dispose() {
      lifetime.abort();
      if (typeof phase !== "string" && phase.kind === "recording") phase.stop("paused");
      button.onclick = null;
    },
  };
}
