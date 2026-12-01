// v0.3.0：上限の読み方（環境変数とコマンドで共通）と、/usage-monitor の引数の解釈。
// 描画から切り離してあり、どちらも値を保存しない。割合の行は v0.2.2 のまま。

export type LimitSetting =
  | { kind: 'unset' }
  | { kind: 'ok'; value: number }
  | { kind: 'invalid'; note: string }

/** 上限に対する割合の行を yellow にする境界（%）。ちょうど 80% は含めない。 */
const WARN_PERCENT = 80
/** 上限の割合を red にする境界（%）。ちょうど 100% は含めない。 */
const OVER_PERCENT = 100
/** 80% 超の色（橙）。 */
const ORANGE = '#ff8c00'
/** 単位は M（100 万トークン）だけ。小数部は 3 桁まで（0.001M = 1,000）。 */
const VALUE = /^([0-9]+(?:\.[0-9]{1,3})?)[mM]?$/
const MILLION = 1_000_000
/** 1 以上、1,000,000,000 未満だけ受け付ける。 */
const MAX_VALUE = 1_000_000_000

/** 全角の英数字と記号（U+FF01〜U+FF5E）を半角にする。空白は直さない。 */
const toHalf = (s: string): string => s.replace(/[\uFF01-\uFF5E]/g, c => String.fromCharCode(c.charCodeAt(0) - 0xfee0))

const invalid = (trimmed: string): ValueResult => ({
  kind: 'invalid',
  note: `lim not understood: "${trimmed.slice(0, 20)}" (use 1.5 or 10M; above 0, below 1000)`,
})

type ValueResult = { kind: 'ok'; value: number } | { kind: 'invalid'; note: string }

/** 値を 1 つ読む（前後の空白は除いてある前提でなくてよい）。空や未設定は呼ぶ側で決める。 */
const readValue = (raw: string): ValueResult => {
  const trimmed = raw.trim()
  const m = VALUE.exec(toHalf(trimmed))
  if (m === null) return invalid(trimmed)
  // Round after multiplying: 1.005 * 1e6 is not exact in floating point and must read as 1,005,000.
  const value = Math.round(Number(m[1]) * MILLION)
  if (!Number.isSafeInteger(value) || value < 1 || value >= MAX_VALUE) return invalid(trimmed)
  return { kind: 'ok', value }
}

/** 環境変数の値を読む。未設定と空白だけは「未設定」（行を出さない）。 */
export const parseLimit = (raw: string | undefined): LimitSetting => {
  if (raw === undefined || raw.trim() === '') return { kind: 'unset' }
  return readValue(raw)
}

export type Command =
  | { kind: 'toggle' }
  | { kind: 'show' }
  | { kind: 'off' }
  | { kind: 'on' }
  | { kind: 'set'; value: number }
  | { kind: 'invalid'; note: string }
  | { kind: 'usage' }

/**
 * /usage-monitor の引数を読む。語の区切りは空白（全角の空白を含む）。
 * `limit` と `off` は大文字・小文字と全角・半角を区別しない。`limit` の後ろは全体を 1 つの値として読む。
 */
export const parseCommand = (args: string): Command => {
  const trimmed = args.trim()
  if (trimmed === '') return { kind: 'toggle' }

  // trimmed has no leading space, so the first word ends at the first whitespace (-1: none).
  const cut = trimmed.search(/\s/)
  const word = toHalf(cut < 0 ? trimmed : trimmed.slice(0, cut)).toLowerCase()
  const rest = cut < 0 ? '' : trimmed.slice(cut).trim()
  if (word !== 'limit') return { kind: 'usage' }
  if (rest === '') return { kind: 'show' }
  if (toHalf(rest).toLowerCase() === 'off') return { kind: 'off' }
  if (toHalf(rest).toLowerCase() === 'on') return { kind: 'on' }

  const value = readValue(rest)
  if (value.kind === 'ok') return { kind: 'set', value: value.value }
  return { kind: 'invalid', note: value.note }
}

/** 1000 → "1.0k"、1,000,000 → "1.0M"、999,950 以上は M（表示の境界）。 */
export const compact = (n: number): string =>
  n >= 999_950 ? `${(n / 1_000_000).toFixed(1)}M` : n >= 1000 ? `${(n / 1000).toFixed(1)}k` : String(n)

/**
 * 上限に対する行。割合は丸める前の値で 80% を判定し、表示は小数 1 桁。
 * 例：`limit 161.7k / 1.0M`
 */
export const limitLine = (used: number, limit: number): { text: string; warn: boolean; over: boolean } => {
  const ratio = (used / limit) * 100
  return {
    text: `limit ${compact(used)} / ${compact(limit)}`,
    warn: ratio > WARN_PERCENT,
    over: ratio > OVER_PERCENT,
  }
}

/**
 * 横棒の行（ul）。満ちたマスは使用量が 0 なら 0、上限以上なら全部、それ以外は 1 以上 width − 1 以下
 * （0 より大きいのに 1 マスも出ない、または 100% 未満で満杯に見える、を防ぐ）。
 * 割合は小数 1 桁で切り捨てる。色は lim の行と同じ判定（80% 超は橙、100% 超は赤、他は magenta）。
 */
export const limitBar = (
  used: number,
  limit: number,
  width: number,
): { filled: number; free: number; percent: string; limit: string; color: string } => {
  const filled =
    used === 0 ? 0 : used >= limit ? width : Math.min(width - 1, Math.max(1, Math.round((used * width) / limit)))
  const tenths = Math.floor((used * 1000) / limit)
  return {
    filled,
    free: width - filled,
    percent: `${(tenths / 10).toFixed(1)}%`,
    limit: compact(limit),
    color: limitColor(limitLine(used, limit)) ?? 'magenta',
  }
}

/** 行の色：100% 超は赤、80% 超は橙（ちょうど 100% は橙のまま）。80% 以下は既定の色。 */
export const limitColor = (line: { warn: boolean; over: boolean }): string | undefined => {
  if (line.over) return 'red'
  if (line.warn) return ORANGE
  return undefined
}
