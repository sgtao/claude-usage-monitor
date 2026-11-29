// 移行の前後で同じ帯の文字列になることを確かめる基準の検査（SPEC.md「同等性の基準」の 9 場面）。
// 期待値は、コミット 8c788c6 の実際の出力を写したもの。帯の全体を toBe で比べる（includes は使わない）。
import { test, expect, mock } from 'claude-code/testing'

const PROPS = {
  hasSurvey: false, isCollapsed: false, isWorking: false, maxRows: 20,
  bodyColumns: 100, scroll: { offset: 0, bodyRows: 19 }, view: {},
}
const BAND = { plugin: 'usage-monitor', component: 'AbovePrompt', surface: 'terminal' } as const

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
const measure = ($: any, rl: any[]) => $.session.measure({ context: {}, rateLimits: rl, cost: { usd: 1 }, changed: ['rateLimits'] })
// 基準の検査では、ターンのキャッシュ書き込みは 0 にする
const turn = ($: any, extra: object = {}) => $.turn.complete({
  answer: '', durationMs: 1, isAborted: false, turnId: 't', reason: 'answer',
  usage: { input_tokens: 100, output_tokens: 50, cache_read_input_tokens: 1000, cache_creation_input_tokens: 0, model: 'm' },
  ...extra,
})
// 帯全体（自分の行と、下の層の行）の文字列
const band = async ($: any, props: object = {}) => {
  const ui = await $.ui.mount({ ...BAND, props: { ...PROPS, ...props } })
  const boxes = await ui.findAll({ type: 'Box' })
  const text: string = boxes[0]?.text ?? (await ui.find({ type: 'Text' }))?.text ?? ''
  await ui.unmount()
  return text
}

test('① 読み取り前は「待ち」の 1 行だけを出す', async ($, on) => {
  world(on, { v: usageOf() })
  await start($)
  expect(await band($)).toBe('USAGE MONITOR■ account ■ this session █ free xwaiting for the first rate-limit reading…ses0tok │in 0out 0cache 0│ cost $1.00engine-row')
})

test('② 5h の増分あり（+10.0%）', async ($, on) => {
  world(on, { v: usageOf(win(80)) })
  await start($)
  await measure($, [win(90)])
  expect(await band($)).toBe('USAGE MONITOR■ account ■ this session █ free x5h[███████████████████████████████████████████]90.0%+10.0%⟳ 5h00mses0tok │in 0out 0cache 0│ cost $1.00engine-row')
})

test('③ 5h と 7d の 2 行', async ($, on) => {
  const seven = win(20, '2026-12-03T00:00:00Z', 'seven_day')
  world(on, { v: usageOf(win(40), seven) })
  await start($)
  await measure($, [win(45), seven])
  expect(await band($)).toBe('USAGE MONITOR■ account ■ this session █ free x5h[███████████████████████████████████████████]45.0%+5.0%⟳ 5h00m7d[███████████████████████████████████████████]20.0%+0.0%⟳ 4d0hses0tok │in 0out 0cache 0│ cost $1.00engine-row')
})

test('④ spend_limit が 120% のとき、バーは満杯で数値はそのまま', async ($, on) => {
  world(on, { v: usageOf({ kind: 'spend_limit', percentUsed: 120 }) })
  await start($)
  expect(await band($)).toBe('USAGE MONITOR■ account ■ this session █ free x$ [███████████████████████████████████████████]120.0%+0.0%⟳ ses0tok │in 0out 0cache 0│ cost $1.00engine-row')
})

test('⑤ キャッシュ書き込み 0 のターンの後の ses 行', async ($, on) => {
  world(on, { v: usageOf(win(10)) })
  await start($)
  await measure($, [win(12)])
  await turn($)
  expect(await band($)).toBe('USAGE MONITOR■ account ■ this session █ free x5h[███████████████████████████████████████████]12.0%+2.0%⟳ 5h00mses1.1ktok │in 100out 50cache 1.0k│ cost $1.00engine-row')
})

test('⑥ サブエージェントのターンは ses に数えない', async ($, on) => {
  world(on, { v: usageOf(win(10)) })
  await start($)
  await turn($)
  await turn($, { agentId: 'a1' })
  expect(await band($)).toBe('USAGE MONITOR■ account ■ this session █ free x5h[███████████████████████████████████████████]10.0%+0.0%⟳ 5h00mses1.1ktok │in 100out 50cache 1.0k│ cost $1.00engine-row')
})

test('⑦ コマンドと [x] で非表示になり、下の層の行は残る', async ($, on) => {
  world(on, { v: usageOf(win(10)) })
  await start($)
  const r: any = await $.command.run({ command: 'usage-monitor', args: '' } as any)
  expect(r.text).toBe('USAGE MONITOR を切り替えました。')
  expect(await band($)).toBe('engine-row')
  await $.command.run({ command: 'usage-monitor', args: '' } as any)
  const ui = await $.ui.mount({ ...BAND, props: PROPS })
  await ui.press({ key: 'hide' })
  await ui.unmount()
  expect(await band($)).toBe('engine-row')
})

test('⑧ アンケート表示中は帯を出さない', async ($, on) => {
  world(on, { v: usageOf(win(10)) })
  await start($)
  expect(await band($, { hasSurvey: true })).toBe('engine-row')
})

test('⑨ 幅 40・80・200 の帯の文字列', async ($, on) => {
  world(on, { v: usageOf(win(10)) })
  await start($)
  await measure($, [win(12)])
  const outs: string[] = []
  for (const c of [40, 80, 200]) outs.push(await band($, { bodyColumns: c }))
  expect(outs[0]).toBe('USAGE MONITOR■ account ■ this session █ free x5h[██████████]12.0%+2.0%⟳ 5h00mses0tok │in 0out 0cache 0│ cost $1.00engine-row')
  expect(outs[1]).toBe('USAGE MONITOR■ account ■ this session █ free x5h[████████████████████████████]12.0%+2.0%⟳ 5h00mses0tok │in 0out 0cache 0│ cost $1.00engine-row')
  expect(outs[2]).toBe('USAGE MONITOR■ account ■ this session █ free x5h[█████████████████████████████████████████████]12.0%+2.0%⟳ 5h00mses0tok │in 0out 0cache 0│ cost $1.00engine-row')
})
