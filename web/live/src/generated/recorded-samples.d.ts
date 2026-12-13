/** Recorded `/samples/vcsl/<name>.flac` assets and their absolute factory slots. */
export declare const RECORDED_SAMPLES: readonly { name: string; slot: number; seconds: number }[];
export declare function recordedBank(rate: number): { name: string; slot: number; frames: number }[];
export declare const SAMPLE_STORE_FRAMES: number;
export declare const SAMPLE_MAX_FRAMES: number;
/** Reserve for all recorded and generated factory samples at the context rate. */
export declare function factoryFrames(rate: number): number;
