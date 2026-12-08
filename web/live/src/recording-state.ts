export type Idle = "paused" | "ready";
export type TakePhase = "recording" | { readonly after: Idle };
export type TakeEvent = "play" | "pause" | "save";

// After stop, only the destination can change; the encoder is already finishing.
export function updateTake(phase: TakePhase, event: TakeEvent): { phase: TakePhase; stop: boolean } {
  if (phase === "recording" && event === "play") return { phase, stop: false };
  return { phase: { after: event === "pause" ? "paused" : "ready" }, stop: phase === "recording" };
}

export function afterTake(phase: TakePhase): Idle {
  return phase === "recording" ? "ready" : phase.after;
}

export function recordingButton(phase: Idle | TakePhase) {
  switch (phase) {
    case "paused": return { label: "Record", title: "Play the score to record its audio", action: null, recording: false } as const;
    case "ready": return { label: "Record", title: "Record the playing audio", action: "record", recording: false } as const;
    default: return { label: "Save take", title: "Finish recording and download the audio", action: phase === "recording" ? "save" : null, recording: true } as const;
  }
}
