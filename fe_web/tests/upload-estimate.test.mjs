import test from 'node:test';
import assert from 'node:assert/strict';
import { estimatePredictionRemainingSeconds, estimateRemainingSeconds } from '../src/lib/upload-estimate.ts';

test('estimates remaining upload time from progress gained in the current phase', () => {
  assert.equal(estimateRemainingSeconds(50, 0, 60_000), 60);
});

test('resume progress is used as a baseline instead of assuming a fresh upload', () => {
  assert.equal(estimateRemainingSeconds(75, 50, 30_000), 30);
});

test('waits for enough progress and elapsed time before showing an estimate', () => {
  assert.equal(estimateRemainingSeconds(1, 0, 30_000), undefined);
  assert.equal(estimateRemainingSeconds(20, 0, 999), undefined);
});

test('returns zero at completion and rejects invalid measurements', () => {
  assert.equal(estimateRemainingSeconds(100, 0, 60_000), 0);
  assert.equal(estimateRemainingSeconds(Number.NaN, 0, 60_000), undefined);
});

test('before the first frame, a prediction is estimated from the measured GPU rate', () => {
  // 949 frames took 707 s on the direct Ethernet path (28 December 2026).
  assert.equal(estimatePredictionRemainingSeconds(949, 0, 0), 712);
  assert.equal(estimatePredictionRemainingSeconds(949, 0, 12), 700);
});

test('once frames arrive, the rate of this run replaces the default', () => {
  assert.equal(estimatePredictionRemainingSeconds(100, 25, 50, 50), 150);
});

test('the estimate counts down while waiting for the next progress update', () => {
  // The server last reported 15 frames at 12 s; the clock has moved on since.
  assert.equal(estimatePredictionRemainingSeconds(47, 15, 17, 12), 21);
  assert.equal(estimatePredictionRemainingSeconds(47, 15, 23, 12), 15);
});

test('an overdue prediction never shows a negative or zero estimate', () => {
  assert.equal(estimatePredictionRemainingSeconds(10, 0, 500), 1);
});

test('a prediction with nothing left to generate has no estimate', () => {
  assert.equal(estimatePredictionRemainingSeconds(0, 0, 5), undefined);
  assert.equal(estimatePredictionRemainingSeconds(10, 10, 5), undefined);
});
