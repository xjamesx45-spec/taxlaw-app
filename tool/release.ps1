# 새 앱 버전을 GitHub Releases에 올린다. 앱은 이 릴리스를 보고 "새 버전" 안내를 띄운다 (lib/updater.dart).
#
#   1) pubspec.yaml 의 version(예: 1.2.0+3)과 lib/version.dart 의 appVersion/appBuild 를 함께 올리고 커밋·push
#   2) powershell -ExecutionPolicy Bypass -File tool\release.ps1 -Notes "바뀐 점 한두 줄"
#
# 올리는 파일: taxlaw-app-android-arm64.apk (폰), taxlaw-app-windows.zip (PC)
# GitHub 권한은 이 PC의 git 로그인(git credential)을 쓴다. 화면에 출력하지 않는다.
# 주의: 앱 안에 AI 중계 서버 확인값이 들어 있다. 사용자가 알고 공개 릴리스로 올리기로 함 (2026-12).
param([string]$Notes = '', [switch]$NoBuild)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root
$repo = 'xjamesx45-spec/taxlaw-app'

# 버전 확인
$pub = (Select-String -Path pubspec.yaml -Pattern '^version:\s*(\d+\.\d+\.\d+)\+(\d+)').Matches[0]
$ver = $pub.Groups[1].Value; $build = [int]$pub.Groups[2].Value
$vd = Get-Content lib\version.dart -Raw -Encoding UTF8
if ($vd -notmatch "appVersion = '$([regex]::Escape($ver))'" -or $vd -notmatch "appBuild = $build;") {
  throw "lib/version.dart 가 pubspec 버전($ver+$build)과 다릅니다"
}
$tag = "v$ver+$build"

# 올린 커밋이어야 한다 (릴리스가 그 커밋을 가리킴)
git fetch -q origin
$head = (git rev-parse HEAD).Trim()
$remote = (git rev-parse origin/main).Trim()
if ($head -ne $remote) { throw '먼저 커밋을 push 하세요 (HEAD가 origin/main과 다릅니다)' }
if (git status --porcelain -- lib android windows pubspec.yaml) { throw '커밋하지 않은 앱 코드 변경이 있습니다' }

if (-not $NoBuild) {
  flutter build apk --release --split-per-abi --target-platform android-arm64 --dart-define-from-file=tool/.app_secrets.json
  if ($LASTEXITCODE -ne 0) { throw 'APK 빌드 실패' }
  powershell -ExecutionPolicy Bypass -File tool\package_windows.ps1
  if ($LASTEXITCODE -ne 0) { throw 'Windows 빌드 실패' }
}
$apk = Join-Path $root 'build\app\outputs\flutter-apk\app-arm64-v8a-release.apk'
$zip = Get-ChildItem (Join-Path $root 'dist') -Filter '실무법규집-windows-*.zip' | Sort-Object LastWriteTime | Select-Object -Last 1
if (-not (Test-Path $apk) -or -not $zip) { throw '올릴 파일이 없습니다' }

# GitHub 권한 (git에 저장된 로그인). PowerShell 5.1 파이프는 외부 프로그램 입력을 바꿔 버려서 파일로 넘긴다
$credIn = [IO.Path]::GetTempFileName(); $credOut = [IO.Path]::GetTempFileName()
try {
  [IO.File]::WriteAllText($credIn, "protocol=https`nhost=github.com`n`n", (New-Object Text.UTF8Encoding $false))
  Start-Process git -ArgumentList 'credential', 'fill' -NoNewWindow -Wait `
    -RedirectStandardInput $credIn -RedirectStandardOutput $credOut
  $token = ((Get-Content $credOut) | Where-Object { $_ -like 'password=*' }) -replace '^password=', ''
} finally {
  Remove-Item $credIn, $credOut -Force -Confirm:$false -ErrorAction SilentlyContinue
}
if (-not $token) { throw 'git에 저장된 GitHub 로그인이 없습니다' }
$h = @{ Authorization = "Bearer $token"; Accept = 'application/vnd.github+json'; 'User-Agent' = 'taxlaw-release' }

try {
  Invoke-RestMethod -Headers $h -Uri "https://api.github.com/repos/$repo/releases/tags/$([uri]::EscapeDataString($tag))" | Out-Null
  throw "이미 $tag 릴리스가 있습니다. 버전을 올려 주세요."
} catch {
  if ($_.Exception.Response.StatusCode.value__ -ne 404) { throw }
}

$body = @{
  tag_name = $tag
  target_commitish = $head
  name = "실무 법규집 $ver"
  body = $(if ($Notes) { $Notes } else { "실무 법규집 $ver" })
} | ConvertTo-Json
$rel = Invoke-RestMethod -Method Post -Headers $h -ContentType 'application/json; charset=utf-8' `
  -Uri "https://api.github.com/repos/$repo/releases" -Body ([Text.Encoding]::UTF8.GetBytes($body))

foreach ($a in @(@($apk, 'taxlaw-app-android-arm64.apk'), @($zip.FullName, 'taxlaw-app-windows.zip'))) {
  Invoke-RestMethod -Method Post -Headers $h -ContentType 'application/octet-stream' `
    -Uri "https://uploads.github.com/repos/$repo/releases/$($rel.id)/assets?name=$($a[1])" -InFile $a[0] | Out-Null
  Write-Output "올림: $($a[1])"
}
Write-Output "릴리스: $($rel.html_url)"
