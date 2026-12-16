import type { SourceProblem } from "./live/src/authoring";
type Decision = "accepted" | "restart-required" | "expired" | "repeat-too-short" | "end-out-of-range" | "evaluation-limit" | "fault";
export const CURRENT_RUN: number;
export const LOCAL_SAMPLES: number;
export function createArena(): WebAssembly.Memory;
export function connectScores(memory: WebAssembly.Memory, reader: WebAssembly.Module, engine: WebAssembly.Exports, rate: number, frames: number): { boundary(): boolean };
export function scoreCompiler(memory: WebAssembly.Memory, compiler: typeof import("./live/src/generated/authoring.js")): {
  publish(id: number, run: number, restart: boolean, wire: string): SourceProblem | null;
  decision(): Decision | null;
};
