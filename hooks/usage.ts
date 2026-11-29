import type { Limit } from '../types'

/** The starting line of one limit window: its percentage, and the reset time it was read with. */
export type Baseline = { percent: number; resetsAt?: string }

/**
 * Returns the baseline to use after reading `l`. A new window starts (and the baseline is reset to
 * the current reading) when either:
 * - the percentage has dropped below the baseline, or
 * - the reset time has changed after the previous reset time has passed.
 * A reset time that changes before it has passed (a small wobble) keeps the baseline.
 */
export const nextBaseline = (prev: Baseline | undefined, l: Limit, now: number): Baseline => {
  if (prev === undefined) return { percent: l.percentUsed, resetsAt: l.resetsAt }
  const dropped = l.percentUsed < prev.percent
  const passed =
    prev.resetsAt !== undefined &&
    l.resetsAt !== undefined &&
    l.resetsAt !== prev.resetsAt &&
    Date.parse(prev.resetsAt) <= now
  if (dropped || passed) return { percent: l.percentUsed, resetsAt: l.resetsAt }
  return { percent: prev.percent, resetsAt: l.resetsAt }
}
