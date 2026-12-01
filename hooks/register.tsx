import { atom, read, update } from 'claude-code'
import type { Register } from 'claude-code'

import type { Limit, LimitCommand, Tokens } from '../types'

import { compact, limitBar, limitColor, limitLine, parseCommand, parseLimit, type LimitSetting } from './limit'
import { nextBaseline, type Baseline } from './usage'

// compact lives in limit.ts; re-exported so existing imports keep working.
export { compact }

const limits = atom({ plugin: 'usage-monitor', key: 'limits' } as const, [])
const baseline = atom({ plugin: 'usage-monitor', key: 'baseline' } as const, {} as Record<string, Baseline>)
const tokens = atom({ plugin: 'usage-monitor', key: 'tokens' } as const, {
  input: 0,
  output: 0,
  cacheRead: 0,
  cacheWrite: 0,
  turns: 0,
})
const usd = atom({ plugin: 'usage-monitor', key: 'usd' } as const, null)
const isHidden = atom({ plugin: 'usage-monitor', key: 'isHidden' } as const, false)
const limitCommand = atom({ plugin: 'usage-monitor', key: 'limitCommand' } as const, null)

const USAGE =
  '使い方：/usage-monitor（表示の切り替え）、/usage-monitor limit 10M、/usage-monitor limit off、/usage-monitor limit on、/usage-monitor limit（確認）'

/** `limit on` で戻す値がないときの返答。 */
const GUIDE = '戻す上限がありません。/usage-monitor limit 10M のように指定してください。'

/** 上限を指定したときの返答。帯が非表示なら、その旨を足す。 */
const setReply = (value: number, hidden: boolean): string =>
  `上限を ${compact(value)} にしました。${hidden ? '帯は非表示です。' : ''}`

const LABEL: Record<string, string> = {
  five_hour: '5h',
  seven_day: '7d',
  spend_limit: '$ ',
}

/**
 * One glyph for every bar cell. The "free" part used to be `░`, but in some renderers (e.g. the
 * desktop app's fallback font) `░` is narrower than `█`, so the filled part looked ~10% longer
 * than its real share. Using the same glyph keeps each cell the same width; "free" is just dimmed.
 */
const BAR = '█'

/** Cells of a stacked bar: account share, this session's share, the rest free. */
export const segments = (
  percent: number,
  gain: number,
  width: number,
): { account: number; session: number; free: number } => {
  const total = Math.max(0, Math.min(100, percent))
  const mine = Math.max(0, Math.min(total, gain))
  const cells = (p: number): number => Math.round((p / 100) * width)
  // A nonzero share of this session always shows at least one cell.
  const session = mine > 0 ? Math.min(width, Math.max(1, cells(mine))) : 0
  const used = Math.min(width, Math.max(cells(total), session))
  return { account: used - session, session, free: width - used }
}

export const until = (iso: string | undefined, now: number): string => {
  if (iso === undefined) return ''
  const reset = Date.parse(iso)
  if (Number.isNaN(reset)) return ''
  const mins = Math.max(0, Math.round((reset - now) / 60000))
  const d = Math.floor(mins / 1440)
  const h = Math.floor((mins % 1440) / 60)
  const m = mins % 60
  return d > 0 ? `${d}d${h}h` : `${h}h${String(m).padStart(2, '0')}m`
}

/**
 * 上限の決め方。コマンドの指定があればそれを使い（環境変数の値も注意も見ない）、
 * 解除中なら何も出さず、指定がなければ環境変数を読む。環境変数は保存しない。
 */
const effectiveLimit = async ($: any): Promise<LimitSetting> => {
  const cmd: LimitCommand = await read($, limitCommand)
  if (cmd === null) return parseLimit(await $.env.get('CLAUDE_USAGE_SESSION_TOKEN_LIMIT').catch(() => undefined))
  if (cmd.kind === 'set') return { kind: 'ok', value: cmd.value }
  return { kind: 'unset' }
}

/** `limit` だけのときの返答。 */
const limitStatus = async ($: any): Promise<string> => {
  const cmd: LimitCommand = await read($, limitCommand)
  if (cmd !== null && cmd.kind === 'set') return `上限：${compact(cmd.value)}（出どころ：コマンド）`
  if (cmd !== null) return '上限：なし（off）'
  const env = parseLimit(await $.env.get('CLAUDE_USAGE_SESSION_TOKEN_LIMIT').catch(() => undefined))
  if (env.kind === 'ok') return `上限：${compact(env.value)}（出どころ：環境変数）`
  if (env.kind === 'invalid') return env.note
  return '上限：なし'
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await $.command.register({
      name: 'usage-monitor',
      description: 'USAGE MONITOR の表示/非表示を切り替え',
      argumentHint: '[limit [10M|on|off]]',
    })
    const usage = await $.session.usage()
    await update($, limits, () => usage.rateLimits)
    // Starting again in the same session keeps the existing baselines (only a new window resets them).
    const now = await $.clock.now()
    await update($, baseline, b => {
      const out = { ...b }
      for (const l of usage.rateLimits) out[l.kind] = nextBaseline(b[l.kind], l, now)
      return out
    })
    await update($, usd, () => usage.cost?.usd ?? null)

    return next(e)
  })

  on('session.measure', async ($, e, next) => {
    await update($, limits, () => e.rateLimits)
    // The first reading seen for a window is this session's starting line; a reset starts a new one.
    const now = await $.clock.now()
    await update($, baseline, b => {
      const out = { ...b }
      for (const l of e.rateLimits) out[l.kind] = nextBaseline(b[l.kind], l, now)
      return out
    })
    await update($, usd, () => e.cost?.usd ?? null)

    return next(e)
  })

  on('turn.complete', async ($, e, next) => {
    const u = e.usage
    // Count only the main conversation: turns with an agentId come from subagents and are
    // deliberately left out, so `ses` shows this conversation's own usage.
    if (e.agentId === undefined && u !== undefined) {
      await update($, tokens, t => ({
        input: t.input + u.input_tokens,
        output: t.output + u.output_tokens,
        cacheRead: t.cacheRead + u.cache_read_input_tokens,
        cacheWrite: t.cacheWrite + (u.cache_creation_input_tokens ?? 0),
        turns: t.turns + 1,
      }))
    }

    return next(e)
  })

  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    if (e.props.hasSurvey || (await read($, isHidden))) {
      return next(e)
    }

    const { Box, Button, Text } = $.ui.resolve(e)
    const lim: Limit[] = await read($, limits)
    const b = await read($, baseline)
    const t: Tokens = await read($, tokens)
    const cost = await read($, usd)
    const now = await $.clock.now()

    // 42 columns go to the label, numbers and reset time. `█` is drawn ~1.3 cells wide in the desktop
    // app's font, so only ~3/4 of the remaining columns are used for the bar to keep the row from overflowing.
    const width = Math.max(10, Math.min(45, Math.floor((e.props.bodyColumns - 42) * 0.75)))
    const gain = (l: Limit): number => Math.max(0, l.percentUsed - (b[l.kind]?.percent ?? l.percentUsed))
    const total = t.input + t.output + t.cacheRead + t.cacheWrite
    const limitSetting = await effectiveLimit($)
    // Counted like ses but without cache reads: input + output + cache writes.
    const limitRow = limitSetting.kind === 'ok'
      ? limitLine(t.input + t.output + t.cacheWrite, limitSetting.value)
      : { text: '', warn: false, over: false }
    // 横棒の行（ul）。上限があるときだけ出す。使用量は lim の行と同じ数え方。
    const ul =
      limitSetting.kind === 'ok'
        ? limitBar(t.input + t.output + t.cacheWrite, limitSetting.value, width)
        : null

    return (
      <Box flexDirection="column" borderStyle="round" paddingX={1}>
        <Box justifyContent="space-between">
          <Text bold color="cyan">USAGE MONITOR</Text>
          <Text>
            <Text color="cyan">■</Text>
            <Text> account </Text>
            <Text color="magenta">■</Text>
            <Text> this session </Text>
            <Text dimColor>{BAR}</Text>
            <Text> free </Text>
          </Text>
          <Button key="hide" label="x" onPress={() => update($, isHidden, () => true)} />
        </Box>
        {lim.length === 0 ? (
          // 上限の横棒（ul）を出すときは、待ちの文を隠す。
          ul === null ? <Text dimColor>waiting for the first rate-limit reading…</Text> : null
        ) : (
          lim.map(l => {
            const g = gain(l)
            const s = segments(l.percentUsed, g, width)

            return (
              <Box key={l.kind} gap={1}>
                <Text bold>{LABEL[l.kind] ?? l.kind}</Text>
                <Text>
                  <Text dimColor>[</Text>
                  <Text color="cyan">{BAR.repeat(s.account)}</Text>
                  <Text color="magenta">{BAR.repeat(s.session)}</Text>
                  <Text dimColor>{BAR.repeat(s.free)}</Text>
                  <Text dimColor>]</Text>
                </Text>
                <Text color="cyan">{l.percentUsed.toFixed(1)}%</Text>
                <Text color="magenta">+{g.toFixed(1)}%</Text>
                <Text dimColor>⟳ {until(l.resetsAt, now)}</Text>
              </Box>
            )
          })
        )}
        {ul !== null ? (
          <Box key="ul" gap={1}>
            <Text bold>ul</Text>
            <Text>
              <Text dimColor>[</Text>
              <Text color={ul.color}>{BAR.repeat(ul.filled)}</Text>
              <Text dimColor>{BAR.repeat(ul.free)}</Text>
              <Text dimColor>]</Text>
            </Text>
            <Text color={ul.color}>{ul.percent}</Text>
            <Text dimColor> / </Text>
            <Text>{ul.limit}</Text>
          </Box>
        ) : null}
        <Box gap={1}>
          <Text bold>ses</Text>
          <Text color="magenta">{compact(total)}</Text>
          <Text dimColor>tok │</Text>
          <Text dimColor>in </Text>
          <Text>{compact(t.input)}</Text>
          <Text dimColor>out </Text>
          <Text>{compact(t.output)}</Text>
          <Text dimColor>cache </Text>
          <Text>{compact(t.cacheRead + t.cacheWrite)}</Text>
          {cost !== null ? <Text dimColor>│ cost </Text> : null}
          {cost !== null ? <Text>${cost.toFixed(2)}</Text> : null}
          {limitSetting.kind === 'ok' ? <Text dimColor>│ </Text> : null}
          {limitSetting.kind === 'ok' ? (
            <Text color={limitColor(limitRow)}>{limitRow.text}</Text>
          ) : null}
        </Box>
        {limitSetting.kind === 'invalid' ? <Text dimColor>{limitSetting.note}</Text> : null}
      </Box>
    )
  })

  on('command.run', { command: 'usage-monitor' }, async ($, e) => {
    const c = parseCommand(e.args)
    switch (c.kind) {
      case 'toggle':
        await update($, isHidden, h => !h)
        return { text: 'USAGE MONITOR を切り替えました。' }
      case 'show':
        return { text: await limitStatus($) }
      case 'off':
        // 直前の値を覚えておき、`limit on` で戻せるようにする（off を続けても残す）。
        await update($, limitCommand, p => ({
          kind: 'off' as const,
          last: p?.kind === 'set' ? p.value : p?.kind === 'off' ? p.last : undefined,
        }))
        return { text: 'lim の行を消しました。' }
      case 'on': {
        const cur: LimitCommand = await read($, limitCommand)
        if (cur !== null && cur.kind === 'off') {
          if (cur.last !== undefined) {
            const value = cur.last
            await update($, limitCommand, () => ({ kind: 'set' as const, value }))
            return { text: setReply(value, await read($, isHidden)) }
          }
          // 覚えた値がなければ、指定をなくして環境変数に戻す。
          await update($, limitCommand, () => null)
          const setting = await effectiveLimit($)
          if (setting.kind === 'ok') return { text: setReply(setting.value, await read($, isHidden)) }
          if (setting.kind === 'invalid') return { text: setting.note }
          return { text: GUIDE }
        }
        // 解除中でないときは、何も変えず確認の返答を返す。
        const status = await limitStatus($)
        return { text: status === '上限：なし' ? GUIDE : status }
      }
      case 'set': {
        await update($, limitCommand, () => ({ kind: 'set' as const, value: c.value }))
        return { text: setReply(c.value, await read($, isHidden)) }
      }
      case 'invalid':
        return { text: `${c.note}\n指定は変えていません。` }
      case 'usage':
        return { text: USAGE }
    }
  })
}
