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

# ─── M2: --uninstall（隔離した HOME と CLAUDE_CONFIG_DIR で動かす） ──────────────
# 実際の設定は触らない。claude は ~/.local/bin にあり、PATH を絞っても見つかる。
iso_new() { ISO="$(mktemp -d "${TMP}/iso.XXXX")"; mkdir -p "${ISO}/fakehome" "${ISO}/proj" "${ISO}/neutral"; }
iso_run() { ( cd "${ISO}/neutral" && env HOME="${ISO}/fakehome" CLAUDE_CONFIG_DIR="${ISO}/fakehome/.claude" "$@" ); }
# 登録やインストール記録がまだ残っているか（0 = 残っている）
user_left() {
  grep -qs -E 'usage-monitor@claude-usage-monitor|"claude-usage-monitor"' \
    "${ISO}/fakehome/.claude/settings.json" "${ISO}/fakehome/.claude/plugins/installed_plugins.json" \
    "${ISO}/fakehome/.claude/plugins/known_marketplaces.json"
}
user_copy()  { [[ -e "${ISO}/fakehome/.claude/plugins/claude-usage-monitor" ]]; }
user_cache() { [[ -e "${ISO}/fakehome/.claude/plugins/cache/claude-usage-monitor" ]]; }
proj_left()  { grep -qs -E 'usage-monitor@claude-usage-monitor|"claude-usage-monitor"' "${ISO}/proj/.claude/settings.json"; }
proj_copy()  { [[ -e "${ISO}/proj/.claude/plugins/claude-usage-monitor" ]]; }
# 設定ファイルの指紋（claude 自身が書くバックアップや .claude.json は含めない）
snap() {
  ( cd "${ISO}" && shasum fakehome/.claude/settings.json proj/.claude/settings.json \
      fakehome/.claude/plugins/installed_plugins.json fakehome/.claude/plugins/known_marketplaces.json 2>/dev/null ) \
    | sed 's|  | |' ; ( cd "${ISO}" && ls -d fakehome/.claude/plugins/claude-usage-monitor proj/.claude/plugins/claude-usage-monitor 2>/dev/null )
}

echo "[5] --uninstall（user）で、プラグイン・登録・コピー先・キャッシュが消える"
iso_new
if iso_run bash "${INSTALL}" -y >/dev/null 2>&1 && user_left; then
  iso_run bash "${INSTALL}" --uninstall -y >"${ISO}/u.log" 2>&1; rc=$?
  if [[ ${rc} -eq 0 ]] && ! user_left && ! user_copy && ! user_cache; then
    ok "user の削除で、設定・記録・コピー先・キャッシュが残らない"
  else
    ng "user の削除後に残ったもの（終了 ${rc}、設定 $(user_left && echo 残り || echo なし)、コピー $(user_copy && echo 残り || echo なし)、キャッシュ $(user_cache && echo 残り || echo なし)）"
  fi
else
  ng "事前のインストールができなかった"
fi

echo "[6] user と project の両方があるとき、片方を消しても残す側が壊れない"
iso_new
iso_run bash "${INSTALL}" -y >/dev/null 2>&1
iso_run bash "${INSTALL}" --project "${ISO}/proj" -y >/dev/null 2>&1
user_before="$(shasum "${ISO}/fakehome/.claude/settings.json" | cut -c1-40)"
iso_run bash "${INSTALL}" --uninstall --project "${ISO}/proj" -y >"${ISO}/p.log" 2>&1; rc=$?
user_after="$(shasum "${ISO}/fakehome/.claude/settings.json" | cut -c1-40)"
if [[ ${rc} -eq 0 ]] && ! proj_left && [[ "${user_before}" == "${user_after}" ]] \
   && grep -qs 'usage-monitor@claude-usage-monitor' "${ISO}/fakehome/.claude/plugins/installed_plugins.json" \
   && iso_run claude plugin list --json | grep -q '"errors"' ; then
  ng "残す側に読み込みエラーがある（項目 errors）"
elif [[ ${rc} -eq 0 ]] && ! proj_left && [[ "${user_before}" == "${user_after}" ]] \
   && grep -qs 'usage-monitor@claude-usage-monitor' "${ISO}/fakehome/.claude/plugins/installed_plugins.json"; then
  ok "project の削除で、user の設定と記録が変わらない"
else
  ng "project の削除で、残す側が変わった、または終了コードが ${rc}"
fi
# 登録が user 側でまだ使われているので、コピーは残る（登録が指すフォルダは消さない）
if proj_copy && grep -q '消しません' "${ISO}/p.log"; then ok "登録が残るあいだは、project のコピー先を消さない（理由を表示）"; else ng "登録が残っているのに project のコピー先を消した"; fi
iso_run bash "${INSTALL}" --uninstall -y >/dev/null 2>&1
iso_run bash "${INSTALL}" --uninstall --project "${ISO}/proj" -y >/dev/null 2>&1
if ! user_left && ! user_copy && ! proj_left && ! proj_copy; then
  ok "両方を消したあと、残るものがない"
else
  ng "両方を消したあと、残ったもの（user $(user_left && echo 残り || echo なし)、project のコピー $(proj_copy && echo 残り || echo なし)）"
fi

echo "[7] 2 回目の実行は終了コード 0 で、何も変えない"
iso_new
iso_run bash "${INSTALL}" -y >/dev/null 2>&1
iso_run bash "${INSTALL}" --uninstall -y >/dev/null 2>&1
before="$(snap)"
iso_run bash "${INSTALL}" --uninstall -y >"${ISO}/again.log" 2>&1; rc=$?
if [[ ${rc} -eq 0 && "${before}" == "$(snap)" ]]; then
  ok "2 回目も終了コード 0、設定の指紋が一致"
else
  ng "2 回目の実行（終了 ${rc}）で変わった"
fi

echo "[8] 端末でなく -y もないときは、何も変えず終了コード 1"
iso_new
iso_run bash "${INSTALL}" -y >/dev/null 2>&1
before="$(snap)"
iso_run bash "${INSTALL}" --uninstall </dev/null >"${ISO}/nt.log" 2>&1; rc=$?
if [[ ${rc} -eq 1 && "${before}" == "$(snap)" ]] && user_left && grep -q '非対話' "${ISO}/nt.log"; then
  ok "端末でない実行は、確認なしでは何もしない"
else
  ng "端末でない実行（終了 ${rc}）で変わった、または確認なしで消した"
fi

echo "[9] --dry-run は何も変えない"
before="$(snap)"
iso_run bash "${INSTALL}" --uninstall --dry-run >/dev/null 2>&1; rc=$?
if [[ ${rc} -eq 0 && "${before}" == "$(snap)" ]] && user_left; then
  ok "--dry-run の前後で指紋が一致"
else
  ng "--dry-run（終了 ${rc}）で変わった"
fi

echo "[10] claude がないときは、何も消さず終了コード 1"
before="$(snap)"
iso_run env PATH="${ISO}/nobin:/usr/bin:/bin" bash "${INSTALL}" --uninstall -y >"${ISO}/nc.log" 2>&1; rc=$?
if [[ ${rc} -eq 1 && "${before}" == "$(snap)" ]] && grep -q 'claude' "${ISO}/nc.log" && ! grep -q '不明な引数' "${ISO}/nc.log"; then
  ok "claude がなければ何も変えない"
else
  ng "claude がないのに変わった、または終了コード ${rc}"
fi

echo "[11] コピー先に .git があれば消さない"
iso_new
iso_run bash "${INSTALL}" -y >/dev/null 2>&1
mkdir -p "${ISO}/fakehome/.claude/plugins/claude-usage-monitor/.git"
iso_run bash "${INSTALL}" --uninstall -y >/dev/null 2>&1; rc=$?
if [[ ${rc} -eq 0 ]] && user_copy && ! user_left; then
  ok ".git のあるコピー先は残し、登録は消した"
else
  ng ".git のあるコピー先の扱いが不合格（終了 ${rc}）"
fi

echo "[12] --status は何も変えず、状態を表示する"
iso_new
iso_run bash "${INSTALL}" -y >/dev/null 2>&1
before="$(snap)"
iso_run bash "${INSTALL}" --status >"${ISO}/st.log" 2>&1; rc=$?
if [[ ${rc} -eq 0 && "${before}" == "$(snap)" ]] && grep -q 'usage-monitor@claude-usage-monitor' "${ISO}/st.log" && grep -q 'user' "${ISO}/st.log"; then
  ok "--status は指紋が一致し、user の記録を表示する"
else
  ng "--status（終了 ${rc}）で変わった、または表示がない"
fi

echo "[13] --status は、読み込みエラーがあると警告する"
mv "${ISO}/fakehome/.claude/plugins/claude-usage-monitor" "${ISO}/moved" 2>/dev/null
iso_run bash "${INSTALL}" --status >"${ISO}/st2.log" 2>&1
if grep -q '読み込みエラー' "${ISO}/st2.log"; then
  ok "コピー先がないとき、読み込みエラーを警告する"
else
  ng "読み込みエラーの警告がない"
fi

echo "[14] シェルスクリプトは LF に固定される（.gitattributes）"
if [[ "$(git -C "${ROOT}" check-attr eol -- scripts/install.sh | awk -F': ' '{print $3}')" == "lf" ]]; then
  ok "scripts/install.sh は eol=lf"
else
  ng "scripts/install.sh の eol が lf ではない（.gitattributes がない）"
fi

echo "[15] 導入後に登録を確かめ、結果を表示する"
iso_new
out="$(iso_run bash "${INSTALL}" -y 2>&1)"
if grep -q '登録の確認：問題ありません' <<<"${out}"; then
  ok "導入の後に、登録の確認が合格と表示される"
else
  ng "導入後の登録の確認の表示がない"
fi

echo "[16] インストールの 5 通り（既定、--project、--target、--no-register、--dry-run）"
iso_new
r1=0; iso_run bash "${INSTALL}" -y >/dev/null 2>&1 || r1=1
iso_new
iso_run bash "${INSTALL}" --project "${ISO}/proj" -y >/dev/null 2>&1 || r1=1
[[ -d "${ISO}/proj/.claude/plugins/claude-usage-monitor" ]] || r1=1
iso_new
iso_run bash "${INSTALL}" --target "${ISO}/tgt" -y >/dev/null 2>&1 || r1=1
[[ -d "${ISO}/tgt/claude-usage-monitor" ]] || r1=1
iso_new
iso_run bash "${INSTALL}" --no-register -y >/dev/null 2>&1 || r1=1
[[ -d "${ISO}/fakehome/.claude/plugins/claude-usage-monitor" ]] || r1=1
! grep -qs 'usage-monitor' "${ISO}/fakehome/.claude/settings.json" || r1=1
iso_new
iso_run bash "${INSTALL}" --dry-run -y >/dev/null 2>&1 || r1=1
[[ ! -e "${ISO}/fakehome/.claude/plugins/claude-usage-monitor" ]] || r1=1
if [[ ${r1} -eq 0 ]]; then
  ok "5 通りがすべて期待どおり（コピー先、登録、--no-register は登録なし、--dry-run は何も作らない）"
else
  ng "インストールの 5 通りのどれかが期待と違う"
fi

echo "[17] install.ps1 は BOM 付き UTF-8 で、ZIP に Compress-Archive を使わない（Windows の区切り問題を避ける）"
ps1="${ROOT}/scripts/install.ps1"
if [[ "$(head -c 3 "${ps1}" | od -An -tx1 | tr -d ' \n')" == "efbbbf" ]] \
   && ! grep -q 'Compress-Archive' "${ps1}" && grep -q 'ZipFileExtensions' "${ps1}"; then
  ok "BOM あり、ZIP は ZipArchive で作る"
else
  ng "install.ps1 の BOM または ZIP の作り方が合格しない"
fi
echo "[18] install.ps1 の主な機能が揃っている（構文の検査は Windows で行う）"
missing=""
for word in '-Project' '-Target' '-Uninstall' '-Zip' '-Status' '-Yes' '-NoRegister' '-DryRun' 'function Uninstall-Plugin' 'function Show-Status' 'function New-PluginZip'; do
  grep -q -- "${word}" "${ps1}" || missing="${missing} ${word}"
done
if [[ -z "${missing}" ]]; then ok "機能の一覧が揃う"; else ng "足りないもの:${missing}"; fi

echo "[19] 文書と版（v0.3.1）：使い方が 3 つの文書と CHANGELOG に書かれ、版は 0.3.1"
docs_ok=1
for f in README.md README.ja.md docs/share-and-install-guide.md; do
  for word in '--zip' '--uninstall' '--status'; do grep -q -- "${word}" "${ROOT}/${f}" || docs_ok=0; done
done
grep -q '0.3.1' "${ROOT}/CHANGELOG.md" || docs_ok=0
grep -q '"version": "0.3.1"' "${ROOT}/.claude-plugin/plugin.json" || docs_ok=0
if [[ ${docs_ok} -eq 1 ]]; then ok "文書の使い方と版 0.3.1 が揃う"; else ng "文書または版に、使い方や 0.3.1 がない"; fi

echo ""
echo "結果: ${pass} 件合格、${fail} 件不合格"
[[ "${fail}" -eq 0 ]]
