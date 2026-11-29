import { test, expect, mock } from 'claude-code/testing'

const PROPS = { hasSurvey: false, isCollapsed: false, isWorking: false, maxRows: 20, bodyColumns: 100, scroll: { offset: 0, bodyRows: 19 }, view: {} }
const T0 = Date.parse('2026-11-29T00:00:00Z')
const A = '2026-11-29T05:00:00Z'
const B = '2026-11-29T10:00:00Z'
const world = (on: any, usage: { v: any }) => {
  const clock = mock.clock(on, { now: T0 })
  on('command.register', () => ({ value: { command: 'usage-monitor' } }))
  on('session.usage', () => ({ value: usage.v }))
  on('session.start', (_: any, e: any) => ({ cwd: e.cwd }))
  on('session.measure', (_: any, e: any) => ({ changed: e.changed }))
  on('turn.complete', (_: any, e: any) => ({ text: e.answer }))
  return clock
}
const win = (p: number, resetsAt = A) => ({ kind: 'five_hour', percentUsed: p, resetsAt })
const start = ($: any) => $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
const measure = ($: any, p: number, r = A) => $.session.measure({ context: {}, rateLimits: [win(p, r)], cost: { usd: 1 }, changed: ['rateLimits'] })
const band = async ($: any) => {
  const ui = await $.ui.mount({ plugin: 'usage-monitor', component: 'AbovePrompt', surface: 'terminal', props: PROPS })
  const text: string = (await ui.findAll({ type: 'Box' }))[0]?.text ?? ''
  await ui.unmount()
  return text
}

test('AC-F1 after a reset the gain counts from the new window', async ($, on) => {
  const clock = world(on, { v: { startedAt: 0, context: {}, rateLimits: [win(80)], cost: { usd: 1 } } })
  await start($)
  await measure($, 90); expect((await band($)).includes('90.0%+10.0%')).toBe(true)
  await clock.set(Date.parse(A) + 60_000)
  await measure($, 2, B); expect((await band($)).includes('2.0%+0.0%')).toBe(true)
  await measure($, 30, B); expect((await band($)).includes('30.0%+28.0%')).toBe(true)
})

test('AC-F1 a reset that lands above the old baseline is noticed by its time', async ($, on) => {
  const clock = world(on, { v: { startedAt: 0, context: {}, rateLimits: [win(10)], cost: { usd: 1 } } })
  await start($)
  await clock.set(Date.parse(A) + 60_000)
  await measure($, 40, B); expect((await band($)).includes('40.0%+0.0%')).toBe(true)
})

test('AC-F1 a reset time that wobbles before it passes keeps the baseline', async ($, on) => {
  world(on, { v: { startedAt: 0, context: {}, rateLimits: [win(10)], cost: { usd: 1 } } })
  await start($)
  await measure($, 20, '2026-11-29T05:00:30Z'); await measure($, 25, '2026-11-29T04:59:30Z')
  expect((await band($)).includes('25.0%+15.0%')).toBe(true)
})

test('AC-F2 a second session.start keeps gain and tokens', async ($, on) => {
  const usage = { v: { startedAt: 0, context: {}, rateLimits: [win(10)], cost: { usd: 1 } } }
  world(on, usage)
  await start($); await measure($, 25)
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't', reason: 'answer', usage: { input_tokens: 100, output_tokens: 50, cache_read_input_tokens: 1000, cache_creation_input_tokens: 500, model: 'm' } } as any)
  usage.v = { startedAt: 0, context: {}, rateLimits: [win(25)], cost: { usd: 1 } }
  await start($)
  const t = await band($)
  expect(t.includes('25.0%+15.0%')).toBe(true)
  expect(t.includes('ses1.6ktok')).toBe(true)
})
