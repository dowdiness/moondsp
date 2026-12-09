import type { AudioEngine } from "./audio";
import type { Notice } from "./notice";
import { afterTake, recordingButton, updateTake, type Idle, type TakeEvent, type TakePhase } from "./recording-state";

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

export function mountRecording(button: HTMLButtonElement, engine: AudioEngine, notice: Notice) {
  if (typeof MediaRecorder === "undefined") {
    button.disabled = true;
    button.title = "Audio recording is unavailable in this browser";
    return null;
  }
  const lifetime = new AbortController();
  let onPlayback = idlePlayback;

  function render(phase: Idle): void;
  function render(phase: TakePhase, save: () => void): void;
  function render(phase: Idle | TakePhase, save: (() => void) | null = null) {
    const view = recordingButton(phase);
    button.dataset.recording = String(view.recording);
    button.textContent = view.label;
    button.title = view.title;
    button.onclick = view.action === "record" ? record : view.action === "save" ? save : null;
    button.disabled = view.action === null;
  }
  function idlePlayback(playing: boolean) {
    render(playing ? "ready" : "paused");
  }
  function record() {
    let take: Take;
    try {
      take = startTake(engine);
    } catch (error) {
      notice.say(`Couldn't start recording: ${error instanceof Error ? error.message : error}`);
      return;
    }
    let phase: TakePhase = "recording";
    const save = () => apply("save");
    function apply(event: TakeEvent) {
      const next = updateTake(phase, event);
      phase = next.phase;
      render(phase, save);
      if (next.stop) take.stop();
    }
    onPlayback = playing => apply(playing ? "play" : "pause");
    render(phase, save);
    function settled(report: () => void) {
      if (lifetime.signal.aborted) return; // The tap is released, but there is no UI to receive the result.
      onPlayback = idlePlayback;
      render(afterTake(phase));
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
  idlePlayback(false);
  return {
    setPlaying: (playing: boolean) => onPlayback(playing),
    dispose() {
      lifetime.abort();
      onPlayback(false);
      button.onclick = null;
    },
  };
}
