// F7（解説メモの補章）：表示の境界値。
// 増分があれば最低 1 マス、999,950 以上は M、解釈できない時刻は空文字。
import { test, expect } from 'claude-code/testing'

import { compact, segments, until } from './register'

test('F7: a nonzero session share shows at least one cell', () => {
  expect(segments(0.4, 0.4, 10)).toEqual({ account: 0, session: 1, free: 9 })
  expect(segments(40, 41, 10)).toEqual({ account: 0, session: 4, free: 6 })
})

test('F7: values from 999,950 are shown in M', () => {
  expect(compact(999_950)).toBe('1.0M')
  expect(compact(999_949)).toBe('999.9k')
})

test('F7: an unreadable reset time shows nothing', () => {
  expect(until('bad', Date.parse('2026-11-29T00:00:00Z'))).toBe('')
})
