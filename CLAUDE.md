# 세법 조문 앱 — 작업 메모

개인용 안드로이드·Windows 데스크톱 앱(Flutter). 법인세법·소득세법·부가가치세법·상속세 및 증여세법과 각 시행령·시행규칙을 조문 단위로 보고, 조문 속 인용(제○조제○항)을 눌러 이동한다. 사용자는 세무·회계 실무자이고 한국어로 소통한다.

## 구조
- `lib/` 앱
  - `models.dart` 데이터 구조, `repository.dart` 데이터 읽기·업데이트(앱 실행 시 GitHub의 catalog.json 확인 → 개정분만 내려받기)
  - `linker.dart` 인용 분석 (같은 조, 나열 이어받기, 법/영/규칙 약칭, 「법령명」, 동법). 테스트: `test/linker_test.dart`
  - `search.dart` 폰 안 검색 (띄어쓰기 무시, 조사 제거, 동의어, 조문 번호), `ai_search.dart` AI 검색 클라이언트
  - `screens/` 화면, `widgets/law_text.dart` 링크 표시, `widgets/law_image.dart` 수식 그림
- `tool/collect.dart` 법제처 Open API 수집기 → `assets/data/*.json`, `assets/data/img/*.img`
- `tool/check.dart` 받은 데이터의 조문 구조·인용 링크 점검 (현재 인용 약 1.6만 개 중 99.8% 대상 존재)
- `.github/workflows/update-laws.yml` 매주 월 06:00 KST 자동 수집 (Secret `LAW_OC`)
- `server/ai-search-worker.js` AI 검색 중계 서버 (Cloudflare Worker `taxlaw-ai.xjamesx45.workers.dev`, Gemini `gemini-3.5-flash-lite`). AI는 검색어·추천 조문만 만들고 검색은 앱이 한다

## 깃에 없는 파일 (PC마다 직접 복사)
- `tool/.law_oc` 법제처 API 인증키(OC)
- `tool/.app_secrets.json` AI 중계 서버 확인값 `{"AI_SEARCH_TOKEN": "..."}`
- `%USERPROFILE%\.android\debug.keystore` APK 서명 키. 다른 키로 빌드하면 폰에 덮어 설치가 안 된다

## 명령
```
dart tool/collect.dart            # 개정된 법령만 받기 (--force: 전부)
dart tool/check.dart              # 데이터 점검 / dart tool/check.dart corp_decree 19-2
flutter test
flutter build apk --release --dart-define-from-file=tool/.app_secrets.json
flutter build windows --release --dart-define-from-file=tool/.app_secrets.json   # → build\windows\x64\runner\Release\taxlaw_app.exe
```

## 주의
- 릴리스 빌드에는 `AndroidManifest.xml`의 INTERNET 권한이 필요하다 (빠지면 업데이트·AI 검색 실패)
- 법제처 API 오류 문구 "사용자 정보 검증에 실패"는 OC 값이 틀린 경우에도 나온다 (IP 등록은 필요 없었다)
- GitHub Actions가 `assets/data`를 커밋하므로 작업 전 `git pull` 할 것
- Windows 빌드에는 Visual Studio("C++를 사용한 데스크톱 개발")와 Windows 개발자 모드가 필요하다
- `windows/runner/*.cpp`에는 한글을 직접 쓰지 말 것 (MSVC가 코드 페이지 949로 읽어 경고→빌드 실패). 창 제목은 `\uXXXX`로 이스케이프

## 원격 작업 (폰에서 Remote Control)
- 사용자가 폰으로 세션을 볼 때는 결과물(스크린샷, APK)을 `SendUserFile`로 보낸다. PC 화면 변경은 위젯 테스트로 PNG를 만들어 보여 준다
- 화면 PNG: `$env:SHOTS=1; flutter test test/pc_layout_test.dart` → `build\screenshots\` (PC 1400×900, 펼친 폴드 716×833, 폰 400×850)
- 폰 전송 한도는 30MB라 전체 APK(약 53MB)는 안 간다. 폰(폴드8)에 보낼 땐 `flutter build apk --release --split-per-abi --target-platform android-arm64 --dart-define-from-file=tool/.app_secrets.json` → `app-arm64-v8a-release.apk`(약 20MB). 이 APK는 versionCode가 2001처럼 커지므로, 한 번 설치한 뒤에는 전체 APK(versionCode 1)를 덮어 설치할 수 없다
- 두 칸 화면 조건은 `lib/reader.dart`의 `useWideLayout` (PC 폭 900 이상, 안드로이드는 폭 600·짧은 변 550 이상 = 펼친 폴드)
- APK에는 `AI_SEARCH_TOKEN`이 들어 있으므로 GitHub Releases 등 공개된 곳에 올리지 않는다
- 진행 중인 PC 모드 작업: `docs/pc-mode.md`

## 다음 후보 기능
역참조(이 조문을 인용하는 시행령·시행규칙), 즐겨찾기·메모, 개정 알림·신구 비교, 별표·서식, 기본통칙·예규·심판례, 플레이스토어 내부 테스트 배포
