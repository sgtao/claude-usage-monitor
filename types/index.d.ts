export type Limit = { kind: string; percentUsed: number; resetsAt?: string }

/** v0.3.0：/usage-monitor limit で指定した上限。null は指定なし（環境変数を使う）。 */
export type LimitCommand = { kind: 'set'; value: number } | { kind: 'off'; last?: number } | null

export type Tokens = {
  input: number
  output: number
  cacheRead: number
  cacheWrite: number
  turns: number
}

declare module 'claude-code' {
  interface PluginState {
    'usage-monitor': {
      limits: Limit[]
      baseline: Record<string, { percent: number; resetsAt?: string }>
      tokens: Tokens
      usd: number | null
      isHidden: boolean
      limitCommand: LimitCommand
    }
  }
}
