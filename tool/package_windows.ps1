# 다른 PC에 옮길 Windows 앱 묶음(zip)을 만든다.
#
#   powershell -ExecutionPolicy Bypass -File tool\package_windows.ps1            빌드 → dist\실무법규집-windows-날짜.zip
#   powershell -ExecutionPolicy Bypass -File tool\package_windows.ps1 -OneDrive  위 + OneDrive\실무 법규집\ 에 복사 (다른 PC에서 OneDrive로 받기)
#   -NoBuild  이미 빌드한 것을 묶기만
#
# 주의: 앱 안에 AI 중계 서버 확인값이 들어 있다. GitHub Releases 등 공개된 곳에 올리지 말 것.
param([switch]$OneDrive, [switch]$NoBuild)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root

if (-not $NoBuild) {
  flutter build windows --release --dart-define-from-file=tool/.app_secrets.json
  if ($LASTEXITCODE -ne 0) { throw '빌드 실패' }
}
$release = Join-Path $root 'build\windows\x64\runner\Release'
if (-not (Test-Path (Join-Path $release 'taxlaw_app.exe'))) { throw "빌드 결과가 없습니다: $release" }

$date = Get-Date -Format 'yyyyMMdd'
$dist = Join-Path $root 'dist'
New-Item -ItemType Directory -Force $dist | Out-Null
$zip = Join-Path $dist "실무법규집-windows-$date.zip"

# zip 안에 "실무 법규집" 폴더 하나로 넣는다
$stage = Join-Path ([IO.Path]::GetTempPath()) ("taxlaw_pkg_" + [Guid]::NewGuid().ToString('N'))
$app = Join-Path $stage '실무 법규집'
New-Item -ItemType Directory -Force $app | Out-Null
Copy-Item -Path (Join-Path $release '*') -Destination $app -Recurse
$readme = @"
실무 법규집 (Windows)

1. 이 zip을 원하는 곳(예: 문서 폴더)에 압축을 풉니다.
2. '실무 법규집' 폴더 안의 taxlaw_app.exe 를 실행합니다.
   바탕화면에 두려면 taxlaw_app.exe 를 오른쪽 클릭 → 보내기 → 바탕 화면에 바로 가기 만들기.
3. 처음 실행할 때 Windows가 '알 수 없는 게시자' 경고를 띄우면 '추가 정보' → '실행'을 누릅니다.

- 법령·기준서 데이터는 앱을 켤 때 인터넷에서 자동으로 최신으로 받습니다.
- 앱 기능이 바뀌면 새 zip으로 폴더를 통째로 바꾸면 됩니다 (설정은 유지됩니다).
- 개인용입니다. 이 파일을 공개된 곳에 올리지 마세요.

만든 날: $date
"@
[IO.File]::WriteAllText((Join-Path $app '읽어보기.txt'), $readme, (New-Object Text.UTF8Encoding $true))

if (Test-Path $zip) { Remove-Item $zip -Confirm:$false }
Compress-Archive -Path $app -DestinationPath $zip
Remove-Item $stage -Recurse -Force -Confirm:$false
$mb = [Math]::Round((Get-Item $zip).Length / 1MB, 1)
Write-Output "만듦: $zip ($mb MB)"

if ($OneDrive) {
  $od = $env:OneDrive
  if (-not $od -or -not (Test-Path $od)) { throw 'OneDrive 폴더를 찾지 못했습니다' }
  $target = Join-Path $od '실무 법규집'
  New-Item -ItemType Directory -Force $target | Out-Null
  # 예전 묶음은 지우고 최신 것만 둔다
  Get-ChildItem $target -Filter '실무법규집-windows-*.zip' | Remove-Item -Confirm:$false
  Copy-Item $zip $target
  Write-Output "OneDrive에 복사: $target"
}
