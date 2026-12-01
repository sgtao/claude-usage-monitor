#!/usr/bin/env bash
# =============================================================================
# install-test.sh — install.sh の検査（v0.3.1 の M1: --zip）
#
# 実際の claude は使わず、ZIP の中身と構成を確かめる。
# 壊した ZIP を check_zip に通して不合格になることも確かめる（検査が空振りしないため）。
#
# Usage: bash scripts/test/install-test.sh
# =============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
INSTALL="${ROOT}/scripts/install.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

pass=0
fail=0
ok()  { pass=$((pass + 1)); printf "  ✔ %s\n" "$1"; }
ng()  { fail=$((fail + 1)); printf "  ✘ %s\n" "$1"; }

# ─── ZIP の構成を確かめる（不合格なら理由を 1 行で返す） ────────────────────────
# 引数: <zip>。成功で 0、失敗で 1 と理由を標準出力に出す。
check_zip() {
  python3 - "$1" <<'PY'
import json, re, sys, zipfile
path = sys.argv[1]
try:
    z = zipfile.ZipFile(path)
except Exception as e:
    print(f"ZIP を開けません: {e}"); sys.exit(1)
names = z.namelist()
if any("\\" in n for n in names):
    print("区切りに \\ を含む項目があります"); sys.exit(1)
tops = {n.split("/", 1)[0] for n in names if n}
if len(tops) != 1:
    print(f"上位のフォルダが 1 つではありません: {sorted(tops)}"); sys.exit(1)
top = tops.pop()
def rel(n): return n[len(top) + 1:]
need = [".claude-plugin/plugin.json", ".claude-plugin/marketplace.json", "hooks/hooks.json",
        "hooks/register.tsx", "types/index.d.ts", "README.md", "README.ja.md", "LICENSE"]
have = {rel(n) for n in names}
for n in need:
    if n not in have:
        print(f"必要な項目がありません: {n}"); sys.exit(1)
banned = (".git/", ".githooks/", ".claude-plugin/types/", "dist/", "scripts/test/")
for n in names:
    r = rel(n)
    if r.startswith(banned) or r.endswith(".DS_Store") or "/.DS_Store" in r:
        print(f"入れないものが入っています: {r}"); sys.exit(1)
try:
    manifest = json.loads(z.read(f"{top}/.claude-plugin/plugin.json"))
except Exception as e:
    print(f"plugin.json を読めません: {e}"); sys.exit(1)
if manifest.get("name") != "usage-monitor" or not manifest.get("version"):
    print("plugin.json の name または version が正しくありません"); sys.exit(1)
if top != f"claude-usage-monitor":
    print(f"上位のフォルダ名が claude-usage-monitor ではありません: {top}"); sys.exit(1)
print(f"version={manifest['version']}")
PY
}

echo "[1] --zip で ZIP を作る"
out="${TMP}/out.zip"
if bash "${INSTALL}" --zip "${out}" -y >"${TMP}/log" 2>&1 && [[ -f "${out}" ]]; then
  ok "ZIP ができた"
else
  ng "ZIP ができなかった（$(tail -1 "${TMP}/log")）"
fi

echo "[2] 作った ZIP の構成"
if [[ -f "${out}" ]]; then
  if res="$(check_zip "${out}")"; then
    ok "構成が合格（${res}）"
  else
    ng "構成が不合格: ${res}"
  fi
else
  ng "ZIP がないので構成を確かめられない"
fi

echo "[3] 壊した ZIP が不合格になる（検査の空振り防止）"
python3 - "${TMP}" <<'PY'
import sys, zipfile, os
tmp = sys.argv[1]
def mk(name, entries):
    with zipfile.ZipFile(os.path.join(tmp, name), "w") as z:
        for arc, data in entries:
            z.writestr(arc, data)
mk("two-levels.zip", [("a/claude-usage-monitor/.claude-plugin/plugin.json", '{"name":"usage-monitor","version":"1"}'),
                      ("a/claude-usage-monitor/hooks/hooks.json", "{}")])
mk("no-manifest.zip", [("claude-usage-monitor/hooks/hooks.json", "{}")])
mk("backslash.zip", [("claude-usage-monitor\\.claude-plugin\\plugin.json", '{"name":"usage-monitor","version":"1"}')])
PY
for bad in two-levels no-manifest backslash; do
  if check_zip "${TMP}/${bad}.zip" >/dev/null; then
    ng "壊した ZIP（${bad}）が合格してしまった"
  else
    ok "壊した ZIP（${bad}）を不合格にした"
  fi
done

echo "[4] --dry-run は何も作らない"
dry="${TMP}/dry.zip"
if bash "${INSTALL}" --zip "${dry}" --dry-run >/dev/null 2>&1 && [[ ! -e "${dry}" ]]; then
  ok "--dry-run で ZIP を作らなかった"
else
  ng "--dry-run で ZIP を作ってしまった（または失敗した）"
fi

echo ""
echo "結果: ${pass} 件合格、${fail} 件不合格"
[[ "${fail}" -eq 0 ]]
