// v0.3.2 の受け入れ検査（SPEC.md の v0.3.2 の節、Y1〜Y6）。実装の前に書いた。実装のときは変えない。
// 棒の満ちたマスと空きは同じ文字 █ なので、帯の文字列では区別できない。要素の props と文字数で確かめる。
import { test, expect, mock } from 'claude-code/testing'

import { parseCommand } from './limit'

const PROPS = {
  hasSurvey: false, isCollapsed: false, isWorking: false, maxRows: 20,
  bodyColumns: 100, scroll: { offset: 0, bodyRows: 19 }, view: {},
}
const BAND = { plugin: 'usage-monitor', component: 'AbovePrompt', surface: 'terminal' } as const
const ORANGE = '#ff8c00'
const WAITING = 'waiting for the first rate-limit reading…'
const GUIDE = '戻す上限がありません。/usage-monitor limit 10M のように指定してください。'
const NOTE = 'lim not understood: "abc" (use 1.5 or 10M; above 0, below 1000)'
const USAGE_TEXT = '使い方：/usage-monitor（表示の切り替え）、/usage-monitor limit 10M、/usage-monitor limit off、/usage-monitor limit on、/usage-monitor limit（確認）'
const B = (n: number) => '█'.repeat(n)

const world = (on: any, usage: { v: any }, seen: { spec?: any } = {}) => {
  mock.clock(on, { now: Date.parse('2026-11-29T00:00:00Z') })
  on('command.register', (_: any, e: any) => {
    seen.spec = e
    return { value: { command: 'usage-monitor' } }
  })
  on('session.usage', () => ({ value: usage.v }))
  on('session.start', (_: any, e: any) => ({ cwd: e.cwd }))
  on('session.measure', (_: any, e: any) => ({ changed: e.changed }))
  on('turn.complete', (_: any, e: any) => ({ text: e.answer }))
  on('ui.render', ($: any, e: any) => {
    const { Text } = $.ui.resolve(e)
    return h(Text, null, 'engine-row')
  })
}
const win = (p: number) => ({ kind: 'five_hour', percentUsed: p, resetsAt: '2026-11-29T05:00:00Z' })
const usageOf = (...rl: any[]) => ({ startedAt: 0, context: {}, rateLimits: rl, cost: { usd: 1 } })
const start = ($: any) => $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
const cmd = async ($: any, args: string): Promise<string> => {
  const r: any = await $.command.run({ command: 'usage-monitor', args } as any)
  return r.text
}
/** 1 ターン分を足す。指定しない欄は 0。 */
const turn = ($: any, usage: Record<string, number>, extra: object = {}) => $.turn.complete({
  answer: '', durationMs: 1, isAborted: false, turnId: 't', reason: 'answer',
  usage: {
    input_tokens: 0, output_tokens: 0, cache_read_input_tokens: 0, cache_creation_input_tokens: 0,
    model: 'm', ...usage,
  },
  ...extra,
})
const band = async ($: any, props: object = {}): Promise<string> => {
  const ui = await $.ui.mount({ ...BAND, props: { ...PROPS, ...props } })
  const boxes = await ui.findAll({ type: 'Box' })
  const text: string = boxes[0]?.text ?? (await ui.find({ type: 'Text' }))?.text ?? ''
  await ui.unmount()
  return text
}

type Leaf = { text: string; color?: string; dim: boolean }
/** 子を持たない Text を、描く順に集める。 */
const leaves = (nodes: any[], out: Leaf[] = []): Leaf[] => {
  for (const n of nodes) {
    if (n === null || typeof n !== 'object') continue
    const children: any[] = n.children ?? []
    if (n.type === 'Text' && children.every(c => typeof c !== 'object')) {
      out.push({ text: children.join(''), color: n.props?.color, dim: n.props?.dimColor === true })
    } else leaves(children, out)
  }
  return out
}
/** ul の行。行がなければ null。 */
const ulRow = async ($: any, props: object = {}) => {
  const ui = await $.ui.mount({ ...BAND, props: { ...PROPS, ...props } })
  const found = await ui.findAll({ key: 'ul' })
  await ui.unmount()
  if (found.length === 0) return null
  const all = leaves(found[0]!.children as any[])
  const cells = all.filter(l => /^█+$/.test(l.text))
  const filled = cells.filter(l => !l.dim)
  const percent = all.find(l => l.text.endsWith('%'))
  return {
    filled: filled.reduce((s, l) => s + l.text.length, 0),
    free: cells.filter(l => l.dim).reduce((s, l) => s + l.text.length, 0),
    fillColors: [...new Set(filled.map(l => l.color))],
    percent: percent?.text,
    percentColor: percent?.color,
  }
}

test('Y1: the whole band with a rate-limit row, the ul row and the lim text', async ($, on) => {
  world(on, { v: usageOf(win(10)) })
  await start($)
  await cmd($, 'limit 1M')
  await turn($, { input_tokens: 100_000, output_tokens: 61_700, cache_read_input_tokens: 5000 })
  expect(await band($)).toBe(
    `USAGE MONITOR■ account ■ this session █ free x5h[${B(43)}]10.0%+0.0%⟳ 5h00mul[${B(43)}]16.1% / 1.0Mses166.7ktok │in 100.0kout 61.7kcache 5.0k│ cost $1.00│ limit 161.7k / 1.0Mengine-row`,
  )
})

test('Y1: no ul row without a limit or after off', async ($, on) => {
  world(on, { v: usageOf(win(10)) })
  await start($)
  expect(await ulRow($)).toBeNull()
  await cmd($, 'limit 10M')
  expect(await ulRow($)).not.toBeNull()
  await cmd($, 'limit off')
  expect(await ulRow($)).toBeNull()
})

test('Y2: cells and percent from zero to over the limit', async ($, on) => {
  world(on, { v: usageOf() })
  await start($)
  await cmd($, 'limit 0.001')
  let used = 0
  const table: [number, number, string][] = [
    [0, 0, '0.0%'], [1, 1, '0.1%'], [500, 22, '50.0%'], [989, 42, '98.9%'],
    [999, 42, '99.9%'], [1000, 43, '100.0%'], [1500, 43, '150.0%'],
  ]
  for (const [total, filled, percent] of table) {
    if (total > used) await turn($, { input_tokens: total - used })
    used = total
    const r = await ulRow($)
    expect([total, r?.filled, r?.free, r?.percent]).toEqual([total, filled, 43 - filled, percent])
  }
})

test('Y2: the percent is cut off, not rounded', async ($, on) => {
  world(on, { v: usageOf() })
  await start($)
  await cmd($, 'limit 1M')
  await turn($, { input_tokens: 999_600 })
  const r = await ulRow($)
  expect(r?.percent).toBe('99.9%')
  expect(r?.free).toBe(1)
})

test('Y2: a tiny nonzero use shows one cell even when the percent reads 0.0', async ($, on) => {
  world(on, { v: usageOf() })
  await start($)
  await cmd($, 'limit 10M')
  await turn($, { input_tokens: 1 })
  const r = await ulRow($)
  expect(r?.filled).toBe(1)
  expect(r?.percent).toBe('0.0%')
})

test('Y2: the narrowest bar keeps one free cell below the limit', async ($, on) => {
  world(on, { v: usageOf() })
  await start($)
  await cmd($, 'limit 0.001')
  await turn($, { input_tokens: 960 })
  const r = await ulRow($, { bodyColumns: 40 })
  expect(r?.filled).toBe(9)
  expect(r?.free).toBe(1)
})

test('Y2: cache writes count, cache reads and subagent turns do not', async ($, on) => {
  world(on, { v: usageOf() })
  await start($)
  await cmd($, 'limit 0.001')
  await turn($, { input_tokens: 100, output_tokens: 100, cache_creation_input_tokens: 100, cache_read_input_tokens: 5000 })
  await turn($, { input_tokens: 500 }, { agentId: 'a1' })
  expect((await ulRow($))?.percent).toBe('30.0%')
})

test('Y3: magenta up to 80, orange above 80 up to 100, red above 100', async ($, on) => {
  world(on, { v: usageOf() })
  await start($)
  await cmd($, 'limit 1M')
  let used = 0
  const table: [number, string][] = [
    [100, 'magenta'], [800_000, 'magenta'], [800_001, ORANGE], [1_000_000, ORANGE], [1_000_001, 'red'],
  ]
  for (const [total, color] of table) {
    await turn($, { input_tokens: total - used })
    used = total
    const r = await ulRow($)
    expect([total, r?.fillColors, r?.percentColor]).toEqual([total, [color], color])
  }
})

test('Y4: without rate limits, ul takes the place of the waiting line and grows after a turn', async ($, on) => {
  world(on, { v: usageOf() })
  await start($)
  expect(await band($)).toContain(WAITING)
  await cmd($, 'limit 10M')
  expect(await band($)).toBe(
    `USAGE MONITOR■ account ■ this session █ free xul[${B(43)}]0.0% / 10.0Mses0tok │in 0out 0cache 0│ cost $1.00│ limit 0 / 10.0Mengine-row`,
  )
  await turn($, { input_tokens: 5_000_000 })
  const r = await ulRow($)
  expect(r?.filled).toBe(22)
  expect(r?.percent).toBe('50.0%')
  await cmd($, 'limit off')
  expect(await band($)).toContain(WAITING)
  expect(await ulRow($)).toBeNull()
})

test('Y4: an env limit also hides the waiting line; rate rows come back above ul', async ($, on) => {
  mock.env(on, { CLAUDE_USAGE_SESSION_TOKEN_LIMIT: '2M' })
  world(on, { v: usageOf() })
  await start($)
  expect(await band($)).not.toContain(WAITING)
  expect(await ulRow($)).not.toBeNull()
  await $.session.measure({ context: {}, rateLimits: [win(10)], cost: { usd: 1 }, changed: ['rateLimits'] } as any)
  const text = await band($)
  expect(text).toContain('5h00mul[')
  expect(text).not.toContain(WAITING)
})

test('Y4: an invalid env value keeps the waiting line and the note, with no ul row', async ($, on) => {
  mock.env(on, { CLAUDE_USAGE_SESSION_TOKEN_LIMIT: 'abc' })
  world(on, { v: usageOf() })
  await start($)
  const text = await band($)
  expect(text).toContain(WAITING)
  expect(text).toContain(NOTE)
  expect(await ulRow($)).toBeNull()
})

test('Y5: on is read without regard to case and width', () => {
  expect(parseCommand('limit on')).toEqual({ kind: 'on' } as any)
  expect(parseCommand('  LIMIT   ON ')).toEqual({ kind: 'on' } as any)
  expect(parseCommand('ｌｉｍｉｔ　ｏｎ')).toEqual({ kind: 'on' } as any)
  expect(parseCommand('limit on now').kind).toBe('invalid')
  expect(parseCommand('on').kind).toBe('usage')
})

test('Y5: on brings back the value set before off, also after a second off', async ($, on) => {
  mock.env(on, { CLAUDE_USAGE_SESSION_TOKEN_LIMIT: '2M' })
  world(on, { v: usageOf() })
  await start($)
  await cmd($, 'limit 10M')
  await cmd($, 'limit off')
  await cmd($, 'limit off')
  expect(await ulRow($)).toBeNull()
  expect(await cmd($, 'limit on')).toBe('上限を 10.0M にしました。')
  expect(await cmd($, 'limit')).toBe('上限：10.0M（出どころ：コマンド）')
  expect(await band($)).toContain('limit 0 / 10.0M')
  expect(await ulRow($)).not.toBeNull()
})

test('Y5: a new value after off replaces the remembered one', async ($, on) => {
  world(on, { v: usageOf() })
  await start($)
  await cmd($, 'limit 10M')
  await cmd($, 'limit off')
  await cmd($, 'limit 2M')
  await cmd($, 'limit off')
  expect(await cmd($, 'limit on')).toBe('上限を 2.0M にしました。')
})

test('Y5: off with nothing set returns to the env value', async ($, on) => {
  mock.env(on, { CLAUDE_USAGE_SESSION_TOKEN_LIMIT: '2M' })
  world(on, { v: usageOf() })
  await start($)
  await cmd($, 'limit off')
  expect(await cmd($, 'limit on')).toBe('上限を 2.0M にしました。')
  expect(await cmd($, 'limit')).toBe('上限：2.0M（出どころ：環境変数）')
})

test('Y5: nothing to bring back gives the guide and cancels off', async ($, on) => {
  world(on, { v: usageOf() })
  await start($)
  expect(await cmd($, 'limit on')).toBe(GUIDE)
  await cmd($, 'limit off')
  expect(await cmd($, 'limit')).toBe('上限：なし（off）')
  expect(await cmd($, 'limit on')).toBe(GUIDE)
  expect(await cmd($, 'limit')).toBe('上限：なし')
})

test('Y5: with an invalid env value, on answers with the note only', async ($, on) => {
  mock.env(on, { CLAUDE_USAGE_SESSION_TOKEN_LIMIT: 'abc' })
  world(on, { v: usageOf() })
  await start($)
  expect(await cmd($, 'limit on')).toBe(NOTE)
  await cmd($, 'limit off')
  expect(await band($)).not.toContain(NOTE)
  expect(await cmd($, 'limit on')).toBe(NOTE)
  expect(await band($)).toContain(NOTE)
})

test('Y5: when already on, on changes nothing and answers like limit', async ($, on) => {
  mock.env(on, { CLAUDE_USAGE_SESSION_TOKEN_LIMIT: '2M' })
  world(on, { v: usageOf() })
  await start($)
  expect(await cmd($, 'limit on')).toBe('上限：2.0M（出どころ：環境変数）')
  await cmd($, 'limit 10M')
  expect(await cmd($, 'limit on')).toBe('上限：10.0M（出どころ：コマンド）')
  expect(await cmd($, 'limit on now')).toContain('指定は変えていません。')
  expect(await cmd($, 'limit')).toBe('上限：10.0M（出どころ：コマンド）')
})

test('Y5: on does not change the hidden band, and says so only when it sets a value', async ($, on) => {
  world(on, { v: usageOf() })
  await start($)
  await cmd($, 'limit 10M')
  await cmd($, '')
  await cmd($, 'limit off')
  expect(await cmd($, 'limit on')).toBe('上限を 10.0M にしました。帯は非表示です。')
  expect(await cmd($, 'limit on')).toBe('上限：10.0M（出どころ：コマンド）')
  expect(await band($)).toBe('engine-row')
})

test('Y6: the usage text and the argument hint mention on', async ($, on) => {
  const seen: { spec?: any } = {}
  world(on, { v: usageOf() }, seen)
  await start($)
  expect(await cmd($, 'foo')).toBe(USAGE_TEXT)
  expect(seen.spec?.argumentHint).toBe('[limit [10M|on|off]]')
  expect(seen.spec?.name).toBe('usage-monitor')
  expect(seen.spec?.description).toBe('USAGE MONITOR の表示/非表示を切り替え')
})
