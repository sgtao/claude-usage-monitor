// F3（解説メモの補章）：ses 行の cache は、読み込みと書き込みの合計にする。
// 入力 100、出力 50、キャッシュ読み 1000、書き 500 のターンの後の帯の全文を toBe で比べる。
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
const usageOf = (...rl: any[]) => ({ startedAt: 0, context: {}, rateLimits: rl, cost: { usd: 1 } })
const start = ($: any) => $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
const band = async ($: any, props: object = {}) => {
  const ui = await $.ui.mount({ ...BAND, props: { ...PROPS, ...props } })
  const boxes = await ui.findAll({ type: 'Box' })
  const text: string = boxes[0]?.text ?? (await ui.find({ type: 'Text' }))?.text ?? ''
  await ui.unmount()
  return text
}

test('F3: キャッシュ書き込みを含めて cache 1.5k、合計 1.6k になる', async ($, on) => {
  world(on, { v: usageOf() })
  await start($)
  await $.turn.complete({
    answer: '', durationMs: 1, isAborted: false, turnId: 't', reason: 'answer',
    usage: { input_tokens: 100, output_tokens: 50, cache_read_input_tokens: 1000, cache_creation_input_tokens: 500, model: 'm' },
  })
  expect(await band($)).toBe('USAGE MONITOR■ account ■ this session █ free xwaiting for the first rate-limit reading…ses1.6ktok │in 100out 50cache 1.5k│ cost $1.00engine-row')
})
