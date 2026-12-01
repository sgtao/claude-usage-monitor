#!/usr/bin/env bash
# =============================================================================
# install.sh — claude-usage-monitor（プラグイン usage-monitor）のインストール支援
#
# クローン／tarball を展開したこのリポジトリの内容を、指定の場所へコピーし、
# Claude Code に登録（claude plugin marketplace add + install）する。
#
# Usage:
#   bash scripts/install.sh                     # ユーザー: ~/.claude/plugins へコピー → user スコープで登録
#   bash scripts/install.sh --project [DIR]     # リポジトリ: DIR(省略時はカレント)/.claude/plugins へコピー → project スコープで登録
#   bash scripts/install.sh --target DIR        # 任意: DIR へコピー → user スコープで登録
#   bash scripts/install.sh --zip [FILE]        # Claude Desktop にアップロードする ZIP を作る（既定: dist/usage-monitor-<版>.zip）
#   bash scripts/install.sh --uninstall [--project [DIR] | --target DIR]   # このプラグインだけを外す
#   bash scripts/install.sh --status [--project [DIR]]   # 入っている状態を表示（読み取りだけ）
#   bash scripts/install.sh --help              # ヘルプ表示
#
# Options:
#   -y, --yes        確認なしで実行（CI / 自動化向け）
#   --no-register    コピーだけ行い、claude への登録はしない
#   --dry-run        何も変更せず、実行内容だけ表示
#
# Environment variables:
#   CLAUDE_PLUGINS_DIR  - ユーザーモードのコピー先を上書き（デフォルト: ~/.claude/plugins）
# =============================================================================
set -euo pipefail

# ─── 設定 ─────────────────────────────────────────────────────────────────────
PLUGINS_DIR_DEFAULT="${HOME}/.claude/plugins"
PAYLOAD_ITEMS=".claude-plugin hooks types docs README.md README.ja.md LICENSE"   # コピー対象（.git などは含めない）
MODE=""            # user | project | target
PROJECT_DIR=""     # --project のリポジトリ
TARGET_DIR=""      # --target のコピー先
ASSUME_YES=0       # -y / --yes で 1
DRY_RUN=0          # --dry-run で 1
REGISTER=1         # --no-register で 0
UNINSTALL=0        # --uninstall で 1（このプラグインだけを外す）
STATUS=0           # --status で 1（読み取りだけ。何も変えない）
ZIP_MODE=0         # --zip で 1（Claude Desktop にアップロードする ZIP を作る）
ZIP_OUT=""         # --zip の出力先（省略時は dist/usage-monitor-<版>.zip）
ZIP_ITEMS=".claude-plugin hooks types docs scripts assets README.md README.ja.md LICENSE"   # ZIP に入れるもの

# ─── 色定義（TTY 時のみ有効） ─────────────────────────────────────────────────
if [ -t 1 ]; then
  C_INFO='\033[0;34m' C_WARN='\033[0;33m' C_ERR='\033[0;31m'
  C_OK='\033[0;32m'   C_BOLD='\033[1m'    C_RESET='\033[0m'
else
  C_INFO='' C_WARN='' C_ERR='' C_OK='' C_BOLD='' C_RESET=''
fi

# ─── ログヘルパー ─────────────────────────────────────────────────────────────
info()    { printf "${C_INFO}${C_BOLD}[INFO]${C_RESET} %s\n"    "$*"; }
warn()    { printf "${C_WARN}${C_BOLD}[WARN]${C_RESET} %s\n"    "$*"; }
error()   { printf "${C_ERR}${C_BOLD}[ERROR]${C_RESET} %s\n"    "$*" >&2; }
success() { printf "${C_OK}${C_BOLD}[OK]${C_RESET} %s\n"        "$*"; }

# ─── ヘルプ ───────────────────────────────────────────────────────────────────
usage() {
  cat <<'EOF'
install.sh — usage-monitor プラグインのインストール支援

Usage:
  bash scripts/install.sh                  ~/.claude/plugins へコピーし、user スコープで登録
  bash scripts/install.sh --project [DIR]  DIR(省略時はカレント)/.claude/plugins へコピーし、project スコープで登録
  bash scripts/install.sh --target DIR     DIR へコピーし、user スコープで登録
  bash scripts/install.sh --zip [FILE]     Claude Desktop にアップロードする ZIP を作る（既定: dist/usage-monitor-<版>.zip）
  bash scripts/install.sh --uninstall      このプラグインだけを外す（user。--project DIR / --target DIR も可）
  bash scripts/install.sh --status         入っている状態を表示（何も変えない。--project DIR も可）
  bash scripts/install.sh --help           このヘルプを表示

Options:
  -y, --yes        確認なしで実行
  --no-register    コピーだけ行い、claude への登録はしない
  --dry-run        何も変更せず、実行内容だけ表示

Environment:
  CLAUDE_PLUGINS_DIR   ユーザーモードのコピー先を上書き（デフォルト: ~/.claude/plugins）

コピー先は <場所>/claude-usage-monitor になる。プラグインはこの場所から読み込まれる
ため、インストール後にこのフォルダを移動・削除しないこと。
EOF
}

# ─── リポジトリルート（scripts/ の1つ上）を解決 ───────────────────────────────
resolve_root() {
  cd "$(dirname "${BASH_SOURCE[0]}")" && cd .. && pwd -P
}

# ─── JSON から最初の "key": "value" の value を取り出す（jq 不要） ────────────
json_first_string() {
  local file="$1" key="$2"
  sed -n "s/.*\"${key}\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" "${file}" | head -n 1
}

# ─── 相対パス・~ を含まない絶対パスへ解決（存在するディレクトリ用） ────────────
abs_dir() {
  ( cd "$1" 2>/dev/null && pwd -P )
}

# ─── 登録済みマーケットプレイスの登録元を返す（例: "Folder (/path)" "GitHub (owner/repo)"。未登録・取得失敗なら空） ─
registered_marketplace_source() {
  local name="$1"
  claude plugin marketplace list 2>/dev/null | awk -v n="${name}" '
    $1 == "❯" { f = ($2 == n); next }
    f && /Source: / { sub(/^[[:space:]]*Source: /, ""); sub(/[[:space:]]+$/, ""); print; exit }'
}

# ─── 確認ゲート（y/Y のときのみ 0 を返す） ────────────────────────────────────
confirm() {
  local answer
  printf "%b[CONFIRM]%b %s [y/N] " "${C_BOLD}" "${C_RESET}" "$1"
  read -r answer
  [[ "${answer}" =~ ^[Yy]$ ]]
}

# ─── 登録コマンドを claude 実行ディレクトリ付きで流す ─────────────────────────
run_claude() {
  ( cd "${RUN_DIR}" && claude plugin "$@" )
}

# ─── コピー（既存の同名インストールは中身を入れ替える） ────────────────────────
copy_payload() {
  local root="$1" dest="$2" item
  mkdir -p "${dest}"
  for item in ${PAYLOAD_ITEMS}; do
    [[ -e "${root}/${item}" ]] || continue
    rm -rf "${dest:?}/${item}"
    cp -R "${root}/${item}" "${dest}/"
  done
}

# ─── ZIP の作成（Claude Desktop の Customize > Plugins > Upload plugin 用） ────
# 作業ツリーの内容から、上位フォルダ claude-usage-monitor/ を 1 段にした ZIP を作る。
# 作る前に validate（claude があるとき）、作ったあとに中身を確かめる。不合格なら ZIP を残さない。
build_zip() {
  local root="$1" version="$2" out stage item top="claude-usage-monitor" list

  command -v zip &>/dev/null || { error "zip コマンドが見つかりません。ZIP は作りません"; return 1; }

  out="${ZIP_OUT:-${root}/dist/usage-monitor-${version}.zip}"
  case "${out}" in
    /*) ;;
    *)  out="$(pwd -P)/${out}" ;;
  esac

  # 配布する内容に未コミットの変更があれば確認する（端末でなく -y もなければ止める）
  if git -C "${root}" rev-parse --is-inside-work-tree &>/dev/null; then
    if [[ -n "$(git -C "${root}" status --porcelain -- ${ZIP_ITEMS} 2>/dev/null)" ]]; then
      warn "配布する内容に未コミットの変更があります（ZIP には作業中の内容が入ります）"
      if [[ "${DRY_RUN}" -eq 0 && "${ASSUME_YES}" -ne 1 ]]; then
        if [ ! -t 0 ]; then
          error "非対話環境のため確認できません。続けるには -y を付けてください"
          return 1
        fi
        confirm "このまま ZIP を作りますか？" || { info "中止しました"; return 0; }
      fi
    fi
  fi

  info "作成先      : ${out}（版 ${version}）"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    info "--dry-run のため、何も作っていません"
    return 0
  fi

  stage="$(mktemp -d)"
  mkdir -p "${stage}/${top}"
  for item in ${ZIP_ITEMS}; do
    [[ -e "${root}/${item}" ]] || continue
    cp -R "${root}/${item}" "${stage}/${top}/"
  done
  # 自動生成の型定義と、テストは ZIP に入れない
  rm -rf "${stage}/${top}/.claude-plugin/types" "${stage}/${top}/scripts/test"

  if command -v claude &>/dev/null; then
    if ! ( cd "${stage}" && claude plugin validate "${top}" ) >"${stage}/validate.log" 2>&1; then
      cat "${stage}/validate.log" >&2
      error "validate が不合格のため、ZIP を作りませんでした"
      rm -rf "${stage}"
      return 1
    fi
    success "validate 合格"
  else
    warn "claude が見つからないため validate は実行しません（構成だけ確かめます）"
  fi

  mkdir -p "$(dirname "${out}")"
  rm -f "${out}"
  if ! ( cd "${stage}" && zip -q -r -X "${out}" "${top}" ); then
    error "zip の作成に失敗しました"
    rm -rf "${stage}"
    return 1
  fi
  rm -rf "${stage}"

  # 作った ZIP の中身を確かめる（不合格なら残さない）
  list="$(zipinfo -1 "${out}")"
  local problem=""
  if ! grep -qx "${top}/.claude-plugin/plugin.json" <<<"${list}"; then
    problem="${top}/.claude-plugin/plugin.json がありません"
  elif grep -E -q '(^|/)(\.git|\.githooks)/|\.claude-plugin/types/|scripts/test/|(^|/)dist/|\.DS_Store$' <<<"${list}"; then
    problem="入れないものが入っています"
  elif [[ -n "$(awk -v t="${top}/" 'index($0, t) != 1' <<<"${list}")" ]]; then
    problem="上位のフォルダが ${top} の 1 つではありません"
  fi
  if [[ -n "${problem}" ]]; then
    rm -f "${out}"
    error "ZIP の中身が不合格（${problem}）。ZIP は残しませんでした"
    return 1
  fi

  local files size
  files="$(grep -vc '/$' <<<"${list}" || true)"
  size="$(du -h "${out}" | awk '{print $1}')"
  success "ZIP を作成しました: ${out}（${files} ファイル、${size}）"
  info "Claude Desktop：Customize > Plugins > Add > Upload plugin で、この ZIP を選んでください"
  info "同じ名前の手元の版（user など）があると、そちらが優先されます。反映には /reload-plugins か起動し直しが必要です"
  return 0
}


# ─── 状態の表示（読み取りだけ。何も変えない） ─────────────────────────────────
show_status() {
  local market="$1" plugin="$2" pdir="$3"
  local id="${plugin}@${market}" base dest cache_root="${CLAUDE_CONFIG_DIR:-${HOME}/.claude}/plugins/cache/${market}" list

  echo ""
  info "状態（読み取りだけ。何も変えません）: ${id}"
  if command -v claude &>/dev/null; then
    list="$(plugin_list)"
    if grep -q "\"id\":[[:space:]]*\"${id}\"" <<<"${list}"; then
      if command -v python3 &>/dev/null; then
        local detail
        detail="$(python3 -c '
import json, sys
ident = sys.argv[1]
for p in json.load(sys.stdin):
    if p.get("id") == ident:
        print("記録: scope=%s version=%s enabled=%s" % (p.get("scope"), p.get("version"), p.get("enabled")))
        print("  読み込み元: %s" % (p.get("readFromFolder") or p.get("installPath") or "（不明）"))
        if p.get("errors"):
            print("  読み込みエラー: " + "; ".join(p["errors"]))
' "${id}" <<<"${list}" 2>/dev/null || true)"
        while IFS= read -r line; do
          case "${line}" in
            *読み込みエラー*) warn "${line}" ;;
            *)                info "${line}" ;;
          esac
        done <<<"${detail}"
        if grep -q '読み込みエラー' <<<"${detail}"; then
          warn "読み込みエラーがあります。コピー先を移動・削除していないか確かめてください"
        fi
      else
        info "記録: あり（python3 がないため、詳細は省きます）"
      fi
    else
      info "記録: なし（このプラグインは claude に入っていません）"
    fi
    if grep -q '"usage-monitor@synced"' <<<"${list}"; then
      info "アカウントの版: usage-monitor@synced があります（消す方法は --uninstall の表示を見てください）"
    fi
    if grep -q "\"name\":[[:space:]]*\"${market}\"" <<<"$(mkt_list)"; then
      info "登録: ${market} あり"
    else
      info "登録: なし"
    fi
  else
    warn "claude コマンドが見つかりません（記録と登録は確かめられません）"
  fi

  base="${CLAUDE_PLUGINS_DIR:-$PLUGINS_DIR_DEFAULT}"
  dest="${base}/${market}"
  if [[ -d "${dest}" ]]; then info "コピー（user 既定の場所）: あり（${dest}）"; else info "コピー（user 既定の場所）: なし"; fi
  if [[ -n "${pdir}" ]]; then
    if [[ -d "${pdir}/.claude/plugins/${market}" ]]; then
      info "コピー（project）: あり（${pdir}/.claude/plugins/${market}）"
    else
      info "コピー（project）: なし（${pdir}）"
    fi
  fi
  if [[ -d "${cache_root}" ]]; then info "キャッシュ: あり（${cache_root}）"; else info "キャッシュ: なし"; fi
  return 0
}

# ─── 導入後の登録の確認（読み込みエラーがないかを見る） ───────────────────────────
post_install_check() {
  local id="$1" list
  if ! command -v python3 &>/dev/null; then
    info "登録の確認：python3 がないため省きます"
    return 0
  fi
  list="$(plugin_list)"
  local code=0
  python3 -c '
import json, sys
ident = sys.argv[1]
found = [p for p in json.load(sys.stdin) if p.get("id") == ident]
if not found:
    sys.exit(2)
if any(p.get("errors") for p in found):
    sys.exit(1)
' "${id}" <<<"${list}" 2>/dev/null || code=$?
  case "${code}" in
    0) success "登録の確認：問題ありません（${id}）" ;;
    1) warn "登録の確認：読み込みエラーがあります（${id}）。--status で確かめてください" ;;
    *) warn "登録の確認：一覧に見つかりません（${id}）。/reload-plugins の後に、もう一度確かめてください" ;;
  esac
  return 0
}

# ─── アンインストール（このプラグインだけ） ───────────────────────────────────
# 1. CLI でプラグインの記録を外す（JSON は直接書かない）
# 2. CLI で登録を外す。claude のスコープは一時フォルダかリポジトリから実行する（ホームだと登録が残るため）
# 3. 登録がもう指していないときだけ、コピー先を消す（.git があるもの、登録が残るものは消さない）
# 4. このプラグインの記録が 0 件になったら、キャッシュを消す
# synced（アカウントの版）は消さず、消し方だけ表示する。
plugin_list()  { claude plugin list --json 2>/dev/null || true; }
mkt_list()     { claude plugin marketplace list --json 2>/dev/null || true; }

uninstall_plugin() {
  local root="$1" market="$2" plugin="$3" mode="$4" pdir="$5" tdir="$6"
  local id="${plugin}@${market}" scope base dest run_dir tmpdir="" out rc kept=0
  local cache_root="${CLAUDE_CONFIG_DIR:-${HOME}/.claude}/plugins/cache/${market}"

  command -v claude &>/dev/null || { error "claude コマンドが見つかりません。何も消しませんでした"; return 1; }

  case "${mode}" in
    user)    scope="user";    base="${CLAUDE_PLUGINS_DIR:-$PLUGINS_DIR_DEFAULT}" ;;
    target)  scope="user";    base="${tdir}" ;;
    project)
      scope="project"
      [[ -n "${pdir}" ]] || pdir="$(pwd -P)"
      if [[ ! -d "${pdir}" ]]; then error "リポジトリのディレクトリが存在しません: ${pdir}"; return 1; fi
      pdir="$(abs_dir "${pdir}")"
      base="${pdir}/.claude/plugins" ;;
  esac
  dest="${base}/${market}"
  if [[ "${scope}" == "project" ]]; then
    run_dir="${pdir}"
  else
    tmpdir="$(mktemp -d)"
    run_dir="${tmpdir}"
    trap 'rm -rf "${tmpdir}"' RETURN
  fi

  echo ""
  info "モード      : ${mode}（スコープ: ${scope}）"
  info "消すもの    : プラグイン ${id} の ${scope} 側の記録と、登録 ${market}（${scope}）"
  if [[ -d "${dest}" ]]; then info "コピー先    : ${dest}（登録が残っていなければ消す）"; fi
  info "キャッシュ  : ${cache_root}（このプラグインの記録が 0 件のときだけ）"
  if grep -q '"usage-monitor@synced"' <<<"$(plugin_list)"; then
    info "アカウントの版 usage-monitor@synced は消しません。消すには、このマシンだけなら claude plugin disable usage-monitor@synced、アカウントからなら Customize > Plugins の Remove"
  fi
  echo ""

  if [[ "${DRY_RUN}" -eq 1 ]]; then
    info "--dry-run のため、何も変更していません"
    return 0
  fi
  if [[ "${ASSUME_YES}" -ne 1 ]]; then
    if [ ! -t 0 ]; then
      error "非対話環境のため確認できません。続けるには -y を付けてください（何も変更していません）"
      return 1
    fi
    if ! confirm "上記を削除しますか？"; then
      info "中止しました"
      return 0
    fi
  fi

  # 1. プラグインの記録を外す（記録がなければ何もしない）
  rc=0; out="$( (cd "${run_dir}" && claude plugin uninstall "${id}" --scope "${scope}" --json) 2>&1 )" || rc=$?
  if [[ ${rc} -ne 0 ]] && ! grep -q 'not_installed' <<<"${out}"; then
    error "プラグインの記録を外せませんでした: ${out}"
    return 1
  fi
  success "プラグインの記録を外しました（${scope}）"

  # 2. 登録を外す（記録がなければ何もしない）
  rc=0; out="$( (cd "${run_dir}" && claude plugin marketplace remove "${market}" --scope "${scope}" --json) 2>&1 )" || rc=$?
  if [[ ${rc} -ne 0 ]] && ! grep -q 'not_configured' <<<"${out}"; then
    error "登録を外せませんでした: ${out}"
    return 1
  fi

  # 3. コピー先：登録がもう指していないときだけ消す
  if grep -q "\"name\":[[:space:]]*\"${market}\"" <<<"$(mkt_list)"; then
    warn "登録が残っているため、コピー先は消しません: ${dest}"
    warn "  残りのスコープ（別の場所の登録）を外すと、消せます"
    kept=1
  elif [[ -d "${dest}" ]]; then
    if [[ "$(abs_dir "${dest}")" == "${root}" ]]; then
      warn "コピー元そのものなので、消しません: ${dest}"
    elif [[ -d "${dest}/.git" ]]; then
      warn ".git があるため、コピー先は消しません: ${dest}"
      kept=1
    elif [[ ! -f "${dest}/.claude-plugin/marketplace.json" ]]; then
      warn "このプラグインのコピーと確認できないため、消しません: ${dest}"
      kept=1
    else
      local item
      for item in ${PAYLOAD_ITEMS}; do rm -rf "${dest:?}/${item}"; done
      if rmdir "${dest}" 2>/dev/null; then
        success "コピー先を消しました: ${dest}"
      else
        warn "コピー先に別のものが残っているため、フォルダは残しました: ${dest}"
        kept=1
      fi
    fi
  fi

  # 4. このプラグインの記録が 0 件のときだけ、キャッシュを消す
  if grep -q "\"id\":[[:space:]]*\"${id}\"" <<<"$(plugin_list)"; then
    warn "ほかのスコープに記録が残っているため、キャッシュは残しました"
    kept=1
  elif [[ -d "${cache_root}" ]]; then
    rm -rf "${cache_root}"
    success "キャッシュを消しました: ${cache_root}"
  fi

  if [[ "${kept}" -eq 0 ]]; then
    success "アンインストールが完了しました: ${id}（${scope}）"
  else
    warn "一部を残しました（上の表示を確認してください）"
  fi
  info "起動中の Claude Code では /reload-plugins を入力するか、起動し直してください"
  return 0
}

# ─── エントリポイント ─────────────────────────────────────────────────────────
main() {
  # 引数解析
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --user)
        [[ -z "${MODE}" ]] || { error "--user / --project / --target は同時に指定できません"; exit 1; }
        MODE="user" ;;
      --project)
        [[ -z "${MODE}" ]] || { error "--user / --project / --target は同時に指定できません"; exit 1; }
        MODE="project"
        if [[ $# -gt 1 && "$2" != -* ]]; then PROJECT_DIR="$2"; shift; fi ;;
      --target)
        [[ -z "${MODE}" ]] || { error "--user / --project / --target は同時に指定できません"; exit 1; }
        MODE="target"
        if [[ $# -lt 2 || "$2" == -* ]]; then error "--target にはディレクトリを指定してください"; exit 1; fi
        TARGET_DIR="$2"; shift ;;
      --uninstall) UNINSTALL=1 ;;
      --status)    STATUS=1 ;;
      --zip)
        ZIP_MODE=1
        if [[ $# -gt 1 && "$2" != -* ]]; then ZIP_OUT="$2"; shift; fi ;;
      -y|--yes)      ASSUME_YES=1 ;;
      --no-register) REGISTER=0 ;;
      --dry-run)     DRY_RUN=1 ;;
      -h|--help)     usage; exit 0 ;;
      *)             error "不明な引数: $1"; usage; exit 1 ;;
    esac
    shift
  done
  if [[ "${ZIP_MODE}" -eq 1 && -n "${MODE}" ]]; then
    error "--zip は --user / --project / --target と同時に指定できません"
    exit 1
  fi
  if [[ "${ZIP_MODE}" -eq 1 && "${UNINSTALL}" -eq 1 ]]; then
    error "--zip と --uninstall は同時に指定できません"
    exit 1
  fi
  if [[ "${STATUS}" -eq 1 && ( "${ZIP_MODE}" -eq 1 || "${UNINSTALL}" -eq 1 ) ]]; then
    error "--status は --zip や --uninstall と同時に指定できません"
    exit 1
  fi
  if [[ "${UNINSTALL}" -eq 1 && "${REGISTER}" -eq 0 ]]; then
    error "--uninstall と --no-register は同時に指定できません"
    exit 1
  fi
  [[ -n "${MODE}" ]] || MODE="user"

  # ソース（このリポジトリ）の検証と名前の取得
  local root plugin_name market_name
  root="$(resolve_root)"
  if [[ ! -f "${root}/.claude-plugin/plugin.json" || ! -f "${root}/.claude-plugin/marketplace.json" ]]; then
    error ".claude-plugin/plugin.json または marketplace.json が見つかりません: ${root}"
    exit 1
  fi
  plugin_name="$(json_first_string "${root}/.claude-plugin/plugin.json" name)"
  market_name="$(json_first_string "${root}/.claude-plugin/marketplace.json" name)"
  if [[ -z "${plugin_name}" || -z "${market_name}" ]]; then
    error "プラグイン名・マーケットプレイス名を JSON から読み取れませんでした"
    exit 1
  fi

  # --zip は ZIP を作るだけで、コピーも登録もしない
  if [[ "${ZIP_MODE}" -eq 1 ]]; then
    local ver
    ver="$(json_first_string "${root}/.claude-plugin/plugin.json" version)"
    if [[ -z "${ver}" ]]; then error "版を plugin.json から読み取れませんでした"; exit 1; fi
    build_zip "${root}" "${ver}" || exit 1
    exit 0
  fi

  # --status は読み取りだけ
  if [[ "${STATUS}" -eq 1 ]]; then
    local st_pdir=""
    if [[ "${MODE}" == "project" ]]; then st_pdir="${PROJECT_DIR:-$(pwd -P)}"; fi
    show_status "${market_name}" "${plugin_name}" "${st_pdir}"
    exit 0
  fi

  # --uninstall は、このプラグインだけを外して終わる
  if [[ "${UNINSTALL}" -eq 1 ]]; then
    local un_mode="${MODE}"
    uninstall_plugin "${root}" "${market_name}" "${plugin_name}" "${un_mode}" "${PROJECT_DIR}" "${TARGET_DIR}" || exit 1
    exit 0
  fi

  # モードごとの コピー先の親ディレクトリ / スコープ / claude 実行ディレクトリ
  local base scope
  RUN_DIR="${HOME}"
  case "${MODE}" in
    user)
      base="${CLAUDE_PLUGINS_DIR:-$PLUGINS_DIR_DEFAULT}"
      scope="user" ;;
    project)
      [[ -n "${PROJECT_DIR}" ]] || PROJECT_DIR="$(pwd -P)"
      if [[ ! -d "${PROJECT_DIR}" ]]; then error "リポジトリのディレクトリが存在しません: ${PROJECT_DIR}"; exit 1; fi
      PROJECT_DIR="$(abs_dir "${PROJECT_DIR}")"
      base="${PROJECT_DIR}/.claude/plugins"
      scope="project"
      RUN_DIR="${PROJECT_DIR}" ;;
    target)
      base="${TARGET_DIR}"
      scope="user" ;;
  esac

  # コピー先の絶対パス（親が未作成でも解決できるよう、存在する祖先から組み立てる）
  local dest in_place=0
  dest="${base}/${market_name}"
  case "${dest}" in
    /*) ;;
    *)  dest="$(pwd -P)/${dest#./}" ;;
  esac
  dest="${dest%/}"
  if [[ -d "${dest}" ]]; then
    dest="$(abs_dir "${dest}")"
    [[ "${dest}" == "${root}" ]] && in_place=1
  fi

  # 既存のコピー先が「このプラグインのインストール」でなければ触らない
  if [[ -e "${dest}" && "${in_place}" -eq 0 && ! -f "${dest}/.claude-plugin/marketplace.json" ]]; then
    if [[ -n "$(ls -A "${dest}" 2>/dev/null)" ]]; then
      error "コピー先が既に存在し、このプラグインのインストールではないため中止します: ${dest}"
      exit 1
    fi
  fi

  # claude の有無と、既存登録の確認
  local have_claude=0 current_source=""
  if command -v claude &>/dev/null; then
    have_claude=1
    current_source="$(registered_marketplace_source "${market_name}" || true)"
  fi
  if [[ "${REGISTER}" -eq 1 && "${have_claude}" -eq 0 ]]; then
    warn "claude コマンドが見つかりません。コピーのみ行い、登録コマンドを案内します"
    REGISTER=0
  fi

  # 実行内容の表示
  echo ""
  info "モード      : ${MODE}（スコープ: ${scope}）"
  info "コピー元    : ${root}"
  if [[ "${in_place}" -eq 1 ]]; then
    info "コピー先    : ${dest}（コピー元と同じ場所のため、コピーせず登録のみ）"
  else
    info "コピー先    : ${dest}"
    [[ -d "${dest}" ]] && warn "既存のインストールを入れ替えます: ${dest}"
  fi
  if [[ "${REGISTER}" -eq 1 ]]; then
    info "登録        : claude plugin marketplace add ${dest} --scope ${scope}"
    info "              claude plugin install ${plugin_name}@${market_name} --scope ${scope}"
    if [[ -n "${current_source}" && "${current_source}" != "Folder (${dest})" ]]; then
      warn "マーケットプレイス '${market_name}' は既に別の登録元で登録されています: ${current_source}"
      warn "  登録は名前ごとに1つだけ（user / project 共通）。実行すると ${dest} に付け替わり、"
      warn "  インストール済みの ${plugin_name} も以後ここから更新されます"
    fi
  else
    info "登録        : しない"
  fi
  echo ""

  if [[ "${DRY_RUN}" -eq 1 ]]; then
    info "--dry-run のため、何も変更していません"
    exit 0
  fi

  # 確認ゲート
  if [[ "${ASSUME_YES}" -ne 1 ]]; then
    if [ ! -t 0 ]; then
      warn "非対話環境のため確認をスキップしました。実行するには -y を付けてください"
      exit 0
    fi
    if ! confirm "上記の内容で実行しますか？"; then
      info "中止しました"
      exit 0
    fi
  fi

  # コピー
  if [[ "${in_place}" -eq 0 ]]; then
    copy_payload "${root}" "${dest}"
    dest="$(abs_dir "${dest}")"
    success "コピー完了: ${dest}"
  fi

  # 登録
  if [[ "${REGISTER}" -eq 1 ]]; then
    if ! run_claude marketplace add "${dest}" --scope "${scope}"; then
      error "マーケットプレイスの登録に失敗しました。手動で実行してください:"
      error "  claude plugin marketplace add \"${dest}\" --scope ${scope}"
      error "  claude plugin install ${plugin_name}@${market_name} --scope ${scope}"
      exit 1
    fi
    if ! run_claude install "${plugin_name}@${market_name}" --scope "${scope}"; then
      error "プラグインのインストールに失敗しました。手動で実行してください:"
      error "  claude plugin install ${plugin_name}@${market_name} --scope ${scope}"
      exit 1
    fi
    success "登録完了: ${plugin_name}@${market_name}（スコープ: ${scope}）"
    post_install_check "${plugin_name}@${market_name}"
    info "起動中の Claude Code では /reload-plugins を入力するか、起動し直してください"
    if [[ "${MODE}" == "project" ]]; then
      info "project スコープの設定は ${PROJECT_DIR}/.claude/settings.json に書かれます（コピー先は絶対パスで記録されます）"
    fi
  else
    info "あとで登録するときは、次の2行を実行してください:"
    info "  claude plugin marketplace add \"${dest}\" --scope ${scope}"
    info "  claude plugin install ${plugin_name}@${market_name} --scope ${scope}"
  fi
}

main "$@"
