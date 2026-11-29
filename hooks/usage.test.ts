// nextBaseline の境界の検査（独立した審査の指摘 1・2 の再現）。
import { test, expect } from 'claude-code/testing'

import { nextBaseline } from './usage'

const A = '2026-11-29T05:00:00Z'
const B = '2026-11-29T10:00:00Z'
const T0 = Date.parse('2026-11-29T00:00:00Z')
const at = (ms: number) => ms
const L = (p: number, r?: string) => ({ kind: 'five_hour', percentUsed: p, resetsAt: r })

test('a reading without a reset time keeps the reset time it was tied to', () => {
  const b1 = nextBaseline(undefined, L(10, A), T0)
  const b2 = nextBaseline(b1, L(20), T0)
  const b3 = nextBaseline(b2, L(40, B), at(Date.parse(A) + 60_000))
  expect(b3).toEqual({ percent: 40, resetsAt: B })
})

test('a clock behind the reset time does not move the reset time early', () => {
  const b1 = nextBaseline(undefined, L(10, A), T0)
  const b2 = nextBaseline(b1, L(40, B), Date.parse(A) - 120_000)
  expect(b2.percent).toBe(10)
  const b3 = nextBaseline(b2, L(45, B), Date.parse(A) + 60_000)
  expect(b3).toEqual({ percent: 45, resetsAt: B })
})

test('a wobble before the reset time keeps the baseline', () => {
  const b1 = nextBaseline(undefined, L(10, A), T0)
  const b2 = nextBaseline(b1, L(20, '2026-11-29T05:00:30Z'), T0)
  const b3 = nextBaseline(b2, L(25, '2026-11-29T04:59:30Z'), T0)
  expect(b3.percent).toBe(10)
})
