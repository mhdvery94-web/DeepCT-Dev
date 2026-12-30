export function monotonicNowMs(): number {
  return performance.now();
}

export function estimateRemainingSeconds(
  progressPercent: number,
  baselinePercent: number,
  elapsedMs: number,
): number | undefined {
  if (![progressPercent, baselinePercent, elapsedMs].every(Number.isFinite) || elapsedMs < 1000) {
    return undefined;
  }

  const progress = Math.max(0, Math.min(100, progressPercent));
  const baseline = Math.max(0, Math.min(progress, baselinePercent));
  const completedSinceBaseline = progress - baseline;
  if (completedSinceBaseline < 2) return undefined;

  const remainingMs = (elapsedMs * (100 - progress)) / completedSinceBaseline;
  if (!Number.isFinite(remainingMs)) return undefined;
  return Math.max(0, Math.min(7 * 24 * 60 * 60, Math.round(remainingMs / 1000)));
}

/** Measured on 28 December 2026: 949 frames in 707 s over the direct Ethernet path. */
const DEFAULT_SECONDS_PER_FRAME = 0.75;

export function estimatePredictionRemainingSeconds(
  expectedFrames: number,
  generatedFrames: number,
  elapsedSeconds: number,
  secondsAtLastFrame = elapsedSeconds,
): number | undefined {
  if (!(expectedFrames > generatedFrames)) return undefined;

  // Progress arrives in batches. Dividing by the clock instead of the time of the
  // last reported frame would make the estimate grow between two updates.
  const secondsPerFrame = generatedFrames > 0
    ? secondsAtLastFrame / generatedFrames
    : DEFAULT_SECONDS_PER_FRAME;
  return Math.max(1, Math.round(secondsPerFrame * expectedFrames - elapsedSeconds));
}
