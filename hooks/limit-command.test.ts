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

// ── N2：返答と帯（W3、W4）。band.test.ts の world、band、turn を写して使う ──
import { mock } from 'claude-code/testing'

const PROPS = {
  hasSurvey: false, isCollapsed: false, isWorking: false, maxRows: 20,
  bodyColumns: 100, scroll: { offset: 0, bodyRows: 19 }, view: {},
}
const BAND = { plugin: 'usage-monitor', component: 'AbovePrompt', surface: 'terminal' } as const
const USAGE_TEXT = '使い方：/usage-monitor（表示の切り替え）、/usage-monitor limit 10M、/usage-monitor limit off、/usage-monitor limit on、/usage-monitor limit（確認）'

const world = (on: any, usage: { v: any }) => {
  mock.clock(on, { now: Date.parse('2026-11-29T00:00:00Z') })
  on('command.register', () => ({ value: { command: 'usage-monitor' } }))
  on('session.usage', () => ({ value: usage.v }))
  on('session.start', (_: any, e: any) => ({ cwd: e.cwd }))
  on('session.measure', (_: any, e: any) => ({ changed: e.changed }))
  on('turn.complete', (_: any, e: any) => ({ text: e.answer }))
  on('ui.render', ($: any, e: any) => {
    const { Text } = $.ui.resolve(e)
    return h(Text, null, 'engine-row')
  })
}
const win = (p: number, resetsAt = '2026-11-29T05:00:00Z', kind = 'five_hour') => ({ kind, percentUsed: p, resetsAt })
const usageOf = (...rl: any[]) => ({ startedAt: 0, context: {}, rateLimits: rl, cost: { usd: 1 } })
const start = ($: any) => $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
const turn = ($: any) => $.turn.complete({
  answer: '', durationMs: 1, isAborted: false, turnId: 't', reason: 'answer',
  usage: { input_tokens: 100, output_tokens: 50, cache_read_input_tokens: 1000, cache_creation_input_tokens: 0, model: 'm' },
})
const band = async ($: any) => {
  const ui = await $.ui.mount({ ...BAND, props: PROPS })
  const boxes = await ui.findAll({ type: 'Box' })
  const text: string = boxes[0]?.text ?? (await ui.find({ type: 'Text' }))?.text ?? ''
  await ui.unmount()
  return text
}
const cmd = async ($: any, args: string): Promise<string> => {
  const r: any = await $.command.run({ command: 'usage-monitor', args } as any)
  return r.text
}

test('W3: limit replies match the table', async ($, on) => {
  world(on, { v: usageOf(win(10)) })
  await start($)
  expect(await cmd($, 'limit 10M')).toBe('上限を 10.0M にしました。')
  expect(await cmd($, 'limit 0.5')).toBe('上限を 500.0k にしました。')
  expect(await cmd($, 'limit 10M')).toBe('上限を 10.0M にしました。')
  expect(await cmd($, 'limit')).toBe('上限：10.0M（出どころ：コマンド）')
  expect(await cmd($, 'limit off')).toBe('lim の行を消しました。')
  expect(await cmd($, 'limit')).toBe('上限：なし（off）')
  expect(await cmd($, 'limit 2M')).toBe('上限を 2.0M にしました。')
  expect(await cmd($, 'limit 10 M')).toBe(
    'lim not understood: "10 M" (use 1.5 or 10M; above 0, below 1000)\n指定は変えていません。',
  )
  expect(await cmd($, 'foo')).toBe(USAGE_TEXT)
  expect(await cmd($, 'limit')).toBe('上限：2.0M（出どころ：コマンド）')
})

test('W3: with no command and no env value, limit says none', async ($, on) => {
  world(on, { v: usageOf(win(10)) })
  await start($)
  expect(await cmd($, 'limit')).toBe('上限：なし')
})

test('W3: limit while the band is hidden adds the hidden note, and the hidden state does not change', async ($, on) => {
  world(on, { v: usageOf(win(10)) })
  await start($)
  expect(await cmd($, '')).toBe('USAGE MONITOR を切り替えました。')
  expect(await cmd($, 'limit 10M')).toBe('上限を 10.0M にしました。帯は非表示です。')
  expect(await band($)).toBe('engine-row')
  expect(await cmd($, 'limit 10 M')).toContain('指定は変えていません。')
  expect(await band($)).toBe('engine-row')
})

test('W3: an invalid or unknown argument changes neither the limit nor the band', async ($, on) => {
  world(on, { v: usageOf(win(10)) })
  await start($)
  expect(await cmd($, 'limit 10M')).toBe('上限を 10.0M にしました。')
  expect(await cmd($, 'limit 1000')).toContain('指定は変えていません。')
  expect(await cmd($, 'off')).toBe(USAGE_TEXT)
  expect(await cmd($, 'limits 1')).toBe(USAGE_TEXT)
  expect(await cmd($, 'limit')).toBe('上限：10.0M（出どころ：コマンド）')
  expect(await band($)).not.toBe('engine-row')
})

test('W4: the command limit shows on the band after a turn, and the ratio grows', async ($, on) => {
  world(on, { v: usageOf(win(10)) })
  await start($)
  await cmd($, 'limit 10M')
  await turn($)
  // 入力 100 + 出力 50 + キャッシュ書き込み 0 = 150
  expect(await band($)).toContain('limit 150 / 10.0M')
})

test('W4: the command wins over the env value; off hides the line and the env note', async ($, on) => {
  mock.env(on, { CLAUDE_USAGE_SESSION_TOKEN_LIMIT: '2M' })
  world(on, { v: usageOf(win(10)) })
  await start($)
  await turn($)
  expect(await band($)).toContain('limit 150 / 2.0M')
  await cmd($, 'limit 10M')
  expect(await band($)).toContain('limit 150 / 10.0M')
  await cmd($, 'limit off')
  expect(await band($)).not.toContain('lim ')
})

test('W4: an invalid env value gives a note only when no command is set', async ($, on) => {
  mock.env(on, { CLAUDE_USAGE_SESSION_TOKEN_LIMIT: 'abc' })
  world(on, { v: usageOf(win(10)) })
  await start($)
  expect(await band($)).toContain('lim not understood: "abc" (use 1.5 or 10M; above 0, below 1000)')
  await cmd($, 'limit 10M')
  expect(await band($)).not.toContain('lim not understood')
  await cmd($, 'limit off')
  expect(await band($)).not.toContain('lim not understood')
})

test('W4: the lim text sits on the ses row, after the cost, not on its own row', async ($, on) => {
  world(on, { v: usageOf(win(10)) })
  await start($)
  await cmd($, 'limit 10M')
  await turn($)
  expect(await band($)).toContain('$1.00│ limit 150 / 10.0M')
})
