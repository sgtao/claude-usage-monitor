# install-test.ps1 — install.ps1 の検査（Windows PowerShell 5.1 で実行する）
#
# 実行: powershell -ExecutionPolicy Bypass -File .\scripts\test\install-test.ps1
# 実際の設定は触らない（CLAUDE_CONFIG_DIR と CLAUDE_PLUGINS_DIR を一時フォルダに向ける）。
$ErrorActionPreference = 'Stop'
$Script   = Join-Path (Split-Path -Parent $PSScriptRoot) 'install.ps1'
$Pass = 0; $Fail = 0
function Ok([string]$m)  { $script:Pass++; Write-Host "  ok   $m" -ForegroundColor Green }
function Ng([string]$m)  { $script:Fail++; Write-Host "  NG   $m" -ForegroundColor Red }

$Tmp = Join-Path ([IO.Path]::GetTempPath()) ('im-' + [IO.Path]::GetRandomFileName())
New-Item -ItemType Directory -Path $Tmp | Out-Null
$env:CLAUDE_CONFIG_DIR  = Join-Path $Tmp 'config'
$env:CLAUDE_PLUGINS_DIR = Join-Path $Tmp 'plugins'
try {
  Write-Host "[1] -Zip で ZIP を作り、区切りが / で、上位フォルダが 1 つ"
  $zipPath = Join-Path $Tmp 'out.zip'
  & powershell -NoProfile -ExecutionPolicy Bypass -File $Script -Zip -ZipOut $zipPath -Yes | Out-Null
  if (Test-Path $zipPath) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $z = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
    try { $names = @($z.Entries | ForEach-Object { $_.FullName }) } finally { $z.Dispose() }
    $tops = @($names | ForEach-Object { $_.Split('/')[0] } | Sort-Object -Unique)
    $badSep = @($names | Where-Object { $_ -match '\\' })
    if ($tops.Count -eq 1 -and $tops[0] -eq 'claude-usage-monitor' -and $badSep.Count -eq 0 -and ($names -contains 'claude-usage-monitor/.claude-plugin/plugin.json')) { Ok "ZIP の構成" } else { Ng "ZIP の構成（上位: $($tops -join ',')、\ を含む: $($badSep.Count)）" }
  } else { Ng "ZIP ができなかった" }

  Write-Host "[2] -DryRun は何も作らない"
  $dry = Join-Path $Tmp 'dry.zip'
  & powershell -NoProfile -ExecutionPolicy Bypass -File $Script -Zip -ZipOut $dry -DryRun | Out-Null
  if (-not (Test-Path $dry)) { Ok "-DryRun で ZIP を作らない" } else { Ng "-DryRun で ZIP を作った" }

  Write-Host "[3] -Status は何も変えず、終了コード 0"
  $before = Get-ChildItem -Recurse -File $Tmp | Measure-Object | ForEach-Object { $_.Count }
  & powershell -NoProfile -ExecutionPolicy Bypass -File $Script -Status | Out-Null
  $code = $LASTEXITCODE
  $after = Get-ChildItem -Recurse -File $Tmp | Measure-Object | ForEach-Object { $_.Count }
  if ($code -eq 0 -and $before -eq $after) { Ok "-Status は変更なし" } else { Ng "-Status（終了 $code）で変わった" }

  Write-Host "[4] 非対話で -Yes がなければ、何も変えず終了コード 1"
  & powershell -NoProfile -ExecutionPolicy Bypass -File $Script -Uninstall < NUL | Out-Null
  if ($LASTEXITCODE -eq 1) { Ok "確認なしでは止まる" } else { Ng "確認なしの終了コード: $LASTEXITCODE" }
}
finally {
  Remove-Item -Recurse -Force $Tmp -ErrorAction SilentlyContinue
}
Write-Host ""
Write-Host "結果: $Pass 件合格、$Fail 件不合格"
if ($Fail -gt 0) { exit 1 }
