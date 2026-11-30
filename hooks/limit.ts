// v0.2.2：CLAUDE_USAGE_SESSION_TOKEN_LIMIT の読み方と、上限に対する割合の行。
// 描画から切り離してあり、読むのは描画のたびに行う（この関数は値を保存しない）。

export type LimitSetting =
  | { kind: 'unset' }
  | { kind: 'ok'; value: number }
  | { kind: 'invalid'; note: string }

/** 1000 のような整数、または 1,000 のような 3 桁区切り（単位なし）。 */
const PLAIN = /^(\d+|\d{1,3}(?:,\d{3})+)$/
/** 1K、1.5M のような単位つき。小数部は 3 桁まで。 */
const UNIT = /^(\d+(?:\.\d{1,3})?)([kKmM])$/
const UNIT_SCALE: Record<string, number> = { k: 1_000, m: 1_000_000 }
/** 上限の割合を yellow にする境界（%）。ちょうど 80% は含めない。 */
const WARN_PERCENT = 80

const invalid = (raw: string): LimitSetting => ({
  kind: 'invalid',
  note: `lim not understood: "${raw.slice(0, 20)}" (use 1000, 1K, 1M)`,
})

/** 環境変数の値を読む。全角は NFKC で半角にしてから、10 進で数える。 */
export const parseLimit = (raw: string | undefined): LimitSetting => {
  if (raw === undefined) return { kind: 'unset' }
  const trimmed = raw.trim()
  if (trimmed === '') return { kind: 'unset' }

  const text = trimmed.normalize('NFKC')
  let value: number
  const plain = PLAIN.exec(text)
  const unit = UNIT.exec(text)
  if (plain !== null) {
    value = Number(plain[1].replace(/,/g, ''))
  } else if (unit !== null) {
    // Round after multiplying: 1.005K is 1004.9999… in floating point and must read as 1005.
    value = Math.round(Number(unit[1]) * UNIT_SCALE[unit[2].toLowerCase()])
  } else {
    return invalid(trimmed)
  }

  if (!Number.isSafeInteger(value) || value < 1) return invalid(trimmed)
  return { kind: 'ok', value }
}

/** 1000 → "1.0k"、1,000,000 → "1.0M"、999,950 以上は M（表示の境界）。 */
export const compact = (n: number): string =>
  n >= 999_950 ? `${(n / 1_000_000).toFixed(1)}M` : n >= 1000 ? `${(n / 1000).toFixed(1)}k` : String(n)

/**
 * 上限に対する行。割合は丸める前の値で 80% を判定し、表示は小数 1 桁。
 * 例：`lim 16.2%  161.7k / 1.0M`
 */
export const limitLine = (used: number, limit: number): { text: string; warn: boolean } => {
  const ratio = (used / limit) * 100
  return {
    text: `lim ${ratio.toFixed(1)}%  ${compact(used)} / ${compact(limit)}`,
    warn: ratio > WARN_PERCENT,
  }
}
