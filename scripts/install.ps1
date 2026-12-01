<#
.SYNOPSIS
  usage-monitor（claude-usage-monitor）のインストール支援（Windows 向け）。scripts/install.sh と同じ動き。

.DESCRIPTION
  既定はユーザー（user スコープ）へのコピーと登録。-Project <DIR> は project スコープ、
  -Target <DIR> はそのフォルダへコピーして user スコープで登録。
  -Uninstall はこのプラグインだけを外す。-Zip は Claude Desktop にアップロードする ZIP を作る。
  -Status は読み取りだけで、状態を表示する。

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1
  powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Uninstall -Yes
  powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Zip

.NOTES
  Windows PowerShell 5.1 を必須、PowerShell 7 は入っていれば確かめる。
  -ExecutionPolicy Bypass はこの 1 回の実行だけに効き、このスクリプトは実行ポリシーを変えない。
#>
[CmdletBinding()]
param(
  [string]$Project,
  [string]$Target,
  [switch]$Uninstall,
  [switch]$Zip,
  [string]$ZipOut,
  [switch]$Status,
  [switch]$Yes,
  [switch]$NoRegister,
  [switch]$DryRun,
  [switch]$Help
)

$ErrorActionPreference = 'Stop'

$Root      = Split-Path -Parent $PSScriptRoot
$Market    = 'claude-usage-monitor'
$Plugin    = 'usage-monitor'
$Id        = "$Plugin@$Market"
$PayloadItems = @('.claude-plugin', 'hooks', 'types', 'docs', 'README.md', 'README.ja.md', 'LICENSE')
$ZipItems     = @('.claude-plugin', 'hooks', 'types', 'docs', 'scripts', 'assets', 'README.md', 'README.ja.md', 'LICENSE')

function Write-Info([string]$m) { Write-Host "[INFO] $m" -ForegroundColor Cyan }
function Write-Warn([string]$m) { Write-Host "[WARN] $m" -ForegroundColor Yellow }
function Write-Err([string]$m)  { Write-Host "[ERROR] $m" -ForegroundColor Red }
function Write-Ok([string]$m)   { Write-Host "[OK] $m" -ForegroundColor Green }

function Show-Help {
  @"
install.ps1 — usage-monitor プラグインのインストール支援（Windows）

  powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1                 ユーザーへコピーし、user スコープで登録
  powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Project <DIR>  DIR\.claude\plugins へコピーし、project スコープで登録
  powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Target <DIR>   DIR へコピーし、user スコープで登録
  ... -Uninstall [-Project <DIR> | -Target <DIR>]   このプラグインだけを外す
  ... -Zip [-ZipOut <FILE>]                        Claude Desktop にアップロードする ZIP を作る
  ... -Status [-Project <DIR>]                     状態を表示（何も変えない）

  -Yes        確認なしで実行      -NoRegister  コピーだけ行い、登録しない
  -DryRun     何も変えず、実行内容だけ表示

環境変数 CLAUDE_PLUGINS_DIR（コピー先の既定を上書き）、CLAUDE_CONFIG_DIR（~\.claude の場所）。
"@ | Write-Host
}

function Get-ClaudeConfigDir {
  if ($env:CLAUDE_CONFIG_DIR) { return $env:CLAUDE_CONFIG_DIR }
  return (Join-Path $env:USERPROFILE '.claude')
}

function Get-UserPluginsDir {
  if ($env:CLAUDE_PLUGINS_DIR) { return $env:CLAUDE_PLUGINS_DIR }
  return (Join-Path $env:USERPROFILE '.claude\plugins')
}

# claude を指定フォルダで実行し、終了コードと出力を返す（claude が無ければ $null）
function Invoke-Claude([string]$Dir, [string[]]$CmdArgs) {
  if (-not (Get-Command claude -ErrorAction SilentlyContinue)) { return $null }
  $prev = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'   # 標準エラーを例外にしない
  Push-Location $Dir
  try {
    $out = & claude @CmdArgs 2>&1 | Out-String
    return [pscustomobject]@{ Code = $LASTEXITCODE; Out = $out }
  } finally { Pop-Location; $ErrorActionPreference = $prev }
}

function Get-PluginRecords {
  $tmp = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([IO.Path]::GetRandomFileName()))
  try {
    $r = Invoke-Claude $tmp.FullName @('plugin', 'list', '--json')
    if (-not $r -or $r.Code -ne 0) { return @() }
    try { return @(($r.Out | ConvertFrom-Json) | Where-Object { $_.id -eq $Id }) } catch { return @() }
  } finally { Remove-Item -Recurse -Force $tmp.FullName -ErrorAction SilentlyContinue }
}

function Test-MarketplaceRegistered {
  $tmp = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([IO.Path]::GetRandomFileName()))
  try {
    $r = Invoke-Claude $tmp.FullName @('plugin', 'marketplace', 'list', '--json')
    if (-not $r -or $r.Code -ne 0) { return $false }
    try { return [bool](@($r.Out | ConvertFrom-Json) | Where-Object { $_.name -eq $Market }) } catch { return $false }
  } finally { Remove-Item -Recurse -Force $tmp.FullName -ErrorAction SilentlyContinue }
}

function Copy-Payload([string]$Dest, [string[]]$Items) {
  New-Item -ItemType Directory -Force -Path $Dest | Out-Null
  foreach ($item in $Items) {
    $src = Join-Path $Root $item
    if (-not (Test-Path $src)) { continue }
    $dst = Join-Path $Dest $item
    if (Test-Path $dst) { Remove-Item -Recurse -Force $dst }
    Copy-Item -Recurse -Force $src $dst
  }
}

function Confirm-Action([string]$Question) {
  if ($Yes) { return $true }
  if ([Console]::IsInputRedirected) {
    Write-Err "非対話環境のため確認できません。続けるには -Yes を付けてください（何も変更していません）"
    return $false
  }
  $answer = Read-Host "$Question [y/N]"
  return ($answer -match '^[Yy]$')
}

# ─── 状態の表示（読み取りだけ） ─────────────────────────────────────────────
function Show-Status([string]$ProjectDir) {
  Write-Info "状態（読み取りだけ。何も変えません）: $Id"
  $records = Get-PluginRecords
  if ($records.Count -eq 0) { Write-Info "記録: なし（claude にこのプラグインは入っていません）" }
  foreach ($p in $records) {
    Write-Info ("記録: scope={0} version={1} enabled={2}" -f $p.scope, $p.version, $p.enabled)
    if ($p.readFromFolder) { Write-Info "  読み込み元: $($p.readFromFolder)" }
    if ($p.errors) { Write-Warn "読み込みエラー: $(@($p.errors) -join '; ')" }
  }
  if (Test-MarketplaceRegistered) { Write-Info "登録: $Market あり" } else { Write-Info "登録: なし" }
  $userDest = Join-Path (Get-UserPluginsDir) $Market
  if (Test-Path $userDest) { Write-Info "コピー（user 既定の場所）: あり（$userDest）" } else { Write-Info "コピー（user 既定の場所）: なし" }
  if ($ProjectDir) {
    $pd = Join-Path $ProjectDir ".claude\plugins\$Market"
    if (Test-Path $pd) { Write-Info "コピー（project）: あり（$pd）" } else { Write-Info "コピー（project）: なし（$ProjectDir）" }
  }
  $cache = Join-Path (Get-ClaudeConfigDir) "plugins\cache\$Market"
  if (Test-Path $cache) { Write-Info "キャッシュ: あり（$cache）" } else { Write-Info "キャッシュ: なし" }
  if (@(Get-PluginRecords | Where-Object { $_.errors }).Count -gt 0) {
    Write-Warn "読み込みエラーがあります。コピー先を移動・削除していないか確かめてください"
  }
}

# ─── 導入後の登録の確認 ─────────────────────────────────────────────────────
function Test-AfterInstall {
  $recs = Get-PluginRecords
  if ($recs.Count -eq 0) { Write-Warn "登録の確認：一覧に見つかりません（$Id）。/reload-plugins の後に、もう一度確かめてください"; return }
  if (@($recs | Where-Object { $_.errors }).Count -gt 0) { Write-Warn "登録の確認：読み込みエラーがあります（$Id）。-Status で確かめてください"; return }
  Write-Ok "登録の確認：問題ありません（$Id）"
}

# ─── インストール（user / project / target） ───────────────────────────────
function Install-Plugin([string]$Mode, [string]$Dir) {
  if ($Mode -eq 'project') {
    $scope = 'project'
    $run = $Dir
    $base = Join-Path $Dir '.claude\plugins'
  } elseif ($Mode -eq 'target') {
    $scope = 'user'; $run = $env:TEMP; $base = $Dir
  } else {
    $scope = 'user'; $run = $env:TEMP; $base = Get-UserPluginsDir
  }
  $dest = Join-Path $base $Market
  Write-Info "モード      : $Mode（スコープ: $scope）"
  Write-Info "コピー元    : $Root"
  Write-Info "コピー先    : $dest"
  if ($NoRegister) { Write-Info "登録        : しない" } else { Write-Info "登録        : claude plugin marketplace add / install --scope $scope" }
  if ($DryRun) { Write-Info "-DryRun のため、何も変更していません"; return 0 }
  if (-not (Confirm-Action '上記の内容で実行しますか？')) { Write-Info "中止しました"; return 0 }

  Copy-Payload $dest $PayloadItems
  Write-Ok "コピー完了: $dest"
  if ($NoRegister) {
    Write-Info "あとで登録するときは、次の 2 行を実行してください（$scope）:"
    Write-Info "  claude plugin marketplace add `"$dest`" --scope $scope"
    Write-Info "  claude plugin install $Id --scope $scope"
    return 0
  }
  if (-not (Get-Command claude -ErrorAction SilentlyContinue)) {
    Write-Warn "claude コマンドが見つかりません。コピーのみ行いました（登録は上の 2 行で）"
    return 0
  }
  $r1 = Invoke-Claude $run @('plugin', 'marketplace', 'add', $dest, '--scope', $scope)
  if ($r1.Code -ne 0) { Write-Err "マーケットプレイスの登録に失敗しました: $($r1.Out)"; return 1 }
  $r2 = Invoke-Claude $run @('plugin', 'install', $Id, '--scope', $scope)
  if ($r2.Code -ne 0) { Write-Err "プラグインのインストールに失敗しました: $($r2.Out)"; return 1 }
  Write-Ok "登録完了: $Id（スコープ: $scope）"
  Test-AfterInstall
  Write-Info "起動中の Claude Code では /reload-plugins を入力するか、起動し直してください"
  return 0
}

# ─── アンインストール（このプラグインだけ） ─────────────────────────────────
function Uninstall-Plugin([string]$Mode, [string]$Dir) {
  if ($Mode -eq 'project') {
    $scope = 'project'; $run = $Dir; $base = Join-Path $Dir '.claude\plugins'
  } elseif ($Mode -eq 'target') {
    $scope = 'user'; $run = $env:TEMP; $base = $Dir
  } else {
    $scope = 'user'; $run = $env:TEMP; $base = Get-UserPluginsDir
  }
  $dest = Join-Path $base $Market
  $cache = Join-Path (Get-ClaudeConfigDir) "plugins\cache\$Market"

  if (-not (Get-Command claude -ErrorAction SilentlyContinue)) {
    Write-Err "claude コマンドが見つかりません。何も消しませんでした"
    return 1
  }
  Write-Info "消すもの: プラグイン $Id の $scope 側の記録と、登録 $Market（$scope）"
  if (Test-Path $dest) { Write-Info "コピー先: $dest（登録が残っていなければ消す）" }
  Write-Info "キャッシュ: $cache（このプラグインの記録が 0 件のときだけ）"
  if ($DryRun) { Write-Info "-DryRun のため、何も変更していません"; return 0 }
  if (-not (Confirm-Action '上記を削除しますか？')) { Write-Info "中止しました"; return 0 }

  $r1 = Invoke-Claude $run @('plugin', 'uninstall', $Id, '--scope', $scope, '--json')
  if ($r1.Code -ne 0 -and $r1.Out -notmatch 'not_installed') { Write-Err "プラグインの記録を外せませんでした: $($r1.Out)"; return 1 }
  $r2 = Invoke-Claude $run @('plugin', 'marketplace', 'remove', $Market, '--scope', $scope, '--json')
  if ($r2.Code -ne 0 -and $r2.Out -notmatch 'not_configured') { Write-Err "登録を外せませんでした: $($r2.Out)"; return 1 }

  $kept = $false
  if (Test-MarketplaceRegistered) {
    Write-Warn "登録が残っているため、コピー先は消しません: $dest"; $kept = $true
  } elseif (Test-Path $dest) {
    if (Test-Path (Join-Path $dest '.git')) {
      Write-Warn ".git があるため、コピー先は消しません: $dest"; $kept = $true
    } elseif (-not (Test-Path (Join-Path $dest '.claude-plugin\marketplace.json'))) {
      Write-Warn "このプラグインのコピーと確認できないため、消しません: $dest"; $kept = $true
    } else {
      foreach ($item in $PayloadItems) {
        $p = Join-Path $dest $item
        if (Test-Path $p) { Remove-Item -Recurse -Force $p }
      }
      if ((Get-ChildItem -Force $dest | Measure-Object).Count -eq 0) {
        Remove-Item -Force $dest
        Write-Ok "コピー先を消しました: $dest"
      } else {
        Write-Warn "コピー先に別のものが残っているため、フォルダは残しました: $dest"; $kept = $true
      }
    }
  }

  if (@(Get-PluginRecords).Count -gt 0) {
    Write-Warn "ほかのスコープに記録が残っているため、キャッシュは残しました"; $kept = $true
  } elseif (Test-Path $cache) {
    Remove-Item -Recurse -Force $cache
    Write-Ok "キャッシュを消しました: $cache"
  }

  if (-not $kept) { Write-Ok "アンインストールが完了しました: $Id（$scope）" } else { Write-Warn "一部を残しました（上の表示を確認してください）" }
  Write-Info "起動中の Claude Code では /reload-plugins を入力するか、起動し直してください"
  return 0
}

# ─── ZIP（Claude Desktop の Upload plugin 用。区切りは / にする） ─────────────
function New-PluginZip([string]$Version) {
  Add-Type -AssemblyName System.IO.Compression
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $top = 'claude-usage-monitor'
  $out = if ($ZipOut) { $ZipOut } else { Join-Path $Root "dist\usage-monitor-$Version.zip" }
  if (-not [IO.Path]::IsPathRooted($out)) { $out = Join-Path (Get-Location) $out }
  if ($DryRun) { Write-Info "作成先: $out（版 $Version）。-DryRun のため、何も作っていません"; return 0 }

  $stage = Join-Path ([IO.Path]::GetTempPath()) ([IO.Path]::GetRandomFileName())
  $stageTop = Join-Path $stage $top
  New-Item -ItemType Directory -Force -Path $stageTop | Out-Null
  try {
    foreach ($item in $ZipItems) {
      $src = Join-Path $Root $item
      if (Test-Path $src) { Copy-Item -Recurse -Force $src (Join-Path $stageTop $item) }
    }
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue (Join-Path $stageTop '.claude-plugin\types'), (Join-Path $stageTop 'scripts\test')

    if (Get-Command claude -ErrorAction SilentlyContinue) {
      $v = Invoke-Claude $stage @('plugin', 'validate', $top)
      if ($v.Code -ne 0) { Write-Err "validate が不合格のため、ZIP を作りませんでした: $($v.Out)"; return 1 }
      Write-Ok "validate 合格"
    } else {
      Write-Warn "claude が見つからないため validate は実行しません"
    }

    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $out) | Out-Null
    if (Test-Path $out) { Remove-Item -Force $out }
    $zip = [System.IO.Compression.ZipFile]::Open($out, 'Create')
    try {
      Get-ChildItem -Recurse -File -Force $stageTop | ForEach-Object {
        $rel = $_.FullName.Substring($stage.Length + 1) -replace '\\', '/'
        [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $_.FullName, $rel, [System.IO.Compression.CompressionLevel]::Optimal)
      }
    } finally { $zip.Dispose() }

    $chk = [System.IO.Compression.ZipFile]::OpenRead($out)
    try { $names = @($chk.Entries | ForEach-Object { $_.FullName }) } finally { $chk.Dispose() }
    $bad = @($names | Where-Object { $_ -notlike "$top/*" -or $_ -match '(^|/)(\.git|\.githooks)/|\.claude-plugin/types/|scripts/test/|(^|/)dist/|\.DS_Store$' })
    if ($bad.Count -gt 0) {
      Remove-Item -Force $out
      Write-Err "ZIP の中身が不合格（例: $($bad[0])）。ZIP は残しませんでした"; return 1
    }
    Write-Ok "ZIP を作成しました: $out"
    Write-Info "Claude Desktop：Customize > Plugins > Add > Upload plugin で、この ZIP を選んでください"
    return 0
  } finally { Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue }
}

# ─── エントリポイント ─────────────────────────────────────────────────────
if ($Help) { Show-Help; exit 0 }
if (-not (Test-Path (Join-Path $Root '.claude-plugin\plugin.json'))) { Write-Err ".claude-plugin\plugin.json が見つかりません: $Root"; exit 1 }
$manifest = Get-Content -Raw -Encoding UTF8 (Join-Path $Root '.claude-plugin\plugin.json') | ConvertFrom-Json
$version = [string]$manifest.version

if (($Zip -and ($Project -or $Target -or $Uninstall)) -or ($Status -and $Zip)) { Write-Err "-Zip と他の操作は同時に指定できません"; exit 1 }
if ($Project -and $Target) { Write-Err "-Project と -Target は同時に指定できません"; exit 1 }

if ($Zip) { exit (New-PluginZip $version) }

$mode = 'user'; $dir = $null
if ($Project) { $mode = 'project'; $dir = (Resolve-Path -LiteralPath $Project).Path }
if ($Target)  { $mode = 'target';  $dir = $Target }

if ($Status) {
  Show-Status $(if ($Project) { $dir } else { $null })
  exit 0
}
if ($Uninstall) { exit (Uninstall-Plugin $mode $dir) }
exit (Install-Plugin $mode $dir)
