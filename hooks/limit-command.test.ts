// v0.3.0 の受け入れ検査（SPEC.md の W2）。/usage-monitor の引数の解釈を、描画と切り離して確かめる。
// 6 通り：切り替え（toggle）、指定（set）、解除（off）、確認（show）、不正な値（invalid）、不明（usage）。
import { test, expect } from 'claude-code/testing'

import { parseCommand } from './limit'

test('W2: no argument, or only spaces, toggles the band', () => {
  expect(parseCommand('')).toEqual({ kind: 'toggle' })
  expect(parseCommand('   ')).toEqual({ kind: 'toggle' })
  expect(parseCommand('　')).toEqual({ kind: 'toggle' })
})

test('W2: limit with a valid value sets the limit', () => {
  expect(parseCommand('limit 10M')).toEqual({ kind: 'set', value: 10_000_000 })
  expect(parseCommand('limit 10')).toEqual({ kind: 'set', value: 10_000_000 })
  expect(parseCommand('limit 0.5')).toEqual({ kind: 'set', value: 500_000 })
  expect(parseCommand('  LIMIT   1.5m  ')).toEqual({ kind: 'set', value: 1_500_000 })
  expect(parseCommand('ｌｉｍｉｔ　１０Ｍ')).toEqual({ kind: 'set', value: 10_000_000 })
})

test('W2: limit off clears the limit, case and width insensitive', () => {
  expect(parseCommand('limit off')).toEqual({ kind: 'off' })
  expect(parseCommand('Limit OFF')).toEqual({ kind: 'off' })
  expect(parseCommand('ｌｉｍｉｔ　ｏｆｆ')).toEqual({ kind: 'off' })
})

test('W2: limit alone is a check and changes nothing', () => {
  expect(parseCommand('limit')).toEqual({ kind: 'show' })
  expect(parseCommand('  limit  ')).toEqual({ kind: 'show' })
})

test('W2: an invalid value is reported, the rest of the word is one value', () => {
  expect(parseCommand('limit 10 M')).toEqual({
    kind: 'invalid',
    note: 'lim not understood: "10 M" (use 1.5 or 10M; above 0, below 1000)',
  })
  expect(parseCommand('limit 10M x').kind).toBe('invalid')
  expect(parseCommand('limit off now').kind).toBe('invalid')
  expect(parseCommand('limit 1000').kind).toBe('invalid')
  expect(parseCommand('limit 500K').kind).toBe('invalid')
})

test('W2: anything else is usage, including off alone and limits', () => {
  expect(parseCommand('foo')).toEqual({ kind: 'usage' })
  expect(parseCommand('limits 1')).toEqual({ kind: 'usage' })
  expect(parseCommand('off')).toEqual({ kind: 'usage' })
  expect(parseCommand('limit10M')).toEqual({ kind: 'usage' })
})
