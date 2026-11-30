// v0.2.2 の受け入れ検査（SPEC.md の V1〜V3）。
// CLAUDE_USAGE_SESSION_TOKEN_LIMIT の読み方と、割合の行の文字列・80% の境界を確かめる。
import { test, expect } from 'claude-code/testing'

import { limitLine, parseLimit } from './limit'

// v0.3.0（SPEC.md の W1）：単位は M だけ。1 以上 1,000 未満の M は不正（1000 も不正）。
test('V1: accepted spellings read as counts in millions', () => {
  const cases: [string, number][] = [
    ['10', 10_000_000],
    ['10M', 10_000_000],
    ['10m', 10_000_000],
    ['1.5', 1_500_000],
    ['1.5M', 1_500_000],
    ['１０Ｍ', 10_000_000],
    ['１．５', 1_500_000],
    ['  2M  ', 2_000_000],
    ['0.001', 1000],
    ['1.005', 1_005_000],
    ['999.999', 999_999_000],
  ]
  for (const [raw, value] of cases) {
    expect(parseLimit(raw)).toEqual({ kind: 'ok', value })
  }
})

test('V1: rejected values give a one-line note with the value cut to 20 characters', () => {
  const bad = [
    '0', '0M', '0.000', '-1', '+1', '0.0001', '1000', '500000', '500K', '1,000',
    '10 M', 'M', '.5', '1.', '1e3', '10MB', 'abc', '①', '²', '"1M"', '1G',
  ]
  for (const raw of bad) {
    const got = parseLimit(raw)
    expect(got.kind).toBe('invalid')
  }
  expect(parseLimit('abc')).toEqual({
    kind: 'invalid',
    note: 'lim not understood: "abc" (use 1.5 or 10M; above 0, below 1000)',
  })
  const long = 'x'.repeat(30)
  expect(parseLimit(long)).toEqual({
    kind: 'invalid',
    note: `lim not understood: "${'x'.repeat(20)}" (use 1.5 or 10M; above 0, below 1000)`,
  })
})

test('V2: unset means no value at all: missing, empty, or only spaces', () => {
  expect(parseLimit(undefined)).toEqual({ kind: 'unset' })
  expect(parseLimit('')).toEqual({ kind: 'unset' })
  expect(parseLimit('   ')).toEqual({ kind: 'unset' })
})

test('V3: the limit line text and the 80% warning', () => {
  const line = limitLine(161_700, 1_000_000)
  expect(line.text).toBe('lim 16.2%  161.7k / 1.0M')
  expect(line.warn).toBe(false)

  // Exactly 80% is not yellow.
  expect(limitLine(800_000, 1_000_000).warn).toBe(false)
  // Judged before rounding: 80.0004% is over 80, even though it shows as 80.0%.
  const over = limitLine(800_004, 1_000_000)
  expect(over.warn).toBe(true)
  expect(over.text).toBe('lim 80.0%  800.0k / 1.0M')
})
