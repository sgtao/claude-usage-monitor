// v0.2.2 の受け入れ検査（SPEC.md の V1〜V3）。
// CLAUDE_USAGE_SESSION_TOKEN_LIMIT の読み方と、割合の行の文字列・80% の境界を確かめる。
import { test, expect } from 'claude-code/testing'

import { limitLine, parseLimit } from './limit'

test('V1: accepted spellings read as decimal counts', () => {
  const cases: [string, number][] = [
    ['1000', 1000],
    ['1K', 1000],
    ['1k', 1000],
    ['1M', 1_000_000],
    ['1m', 1_000_000],
    ['1.5M', 1_500_000],
    ['1,000', 1000],
    ['１０００', 1000],
    ['１Ｋ', 1000],
    ['１，０００', 1000],
    ['  1K  ', 1000],
    ['1.005K', 1005],
  ]
  for (const [raw, value] of cases) {
    expect(parseLimit(raw)).toEqual({ kind: 'ok', value })
  }
})

test('V1: rejected values give a one-line note with the value cut to 20 characters', () => {
  const bad = ['abc', '0', '-1', '1.5', '1.0001K', '1KB', '1G', '1e6', '1,00', '1 K', '"1M"', '99999999999999999']
  for (const raw of bad) {
    const got = parseLimit(raw)
    expect(got.kind).toBe('invalid')
  }
  expect(parseLimit('abc')).toEqual({
    kind: 'invalid',
    note: 'lim not understood: "abc" (use 1000, 1K, 1M)',
  })
  const long = 'x'.repeat(30)
  expect(parseLimit(long)).toEqual({
    kind: 'invalid',
    note: `lim not understood: "${'x'.repeat(20)}" (use 1000, 1K, 1M)`,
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
