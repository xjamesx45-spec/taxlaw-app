# 실무 법규집 앱 — 작업 메모

개인용 안드로이드·Windows 데스크톱 앱(Flutter). 국세기본법·법인세법·소득세법·부가가치세법·상속세 및 증여세법, 자본시장법과 각 시행령·시행규칙, 회계감사기준(감사기준서), K-IFRS·일반기업회계기준(각 개념체계 포함)을 조문·문단 단위로 보고, 조문 속 인용(제○조제○항)을 눌러 이동한다. 사용자는 세무·회계 실무자이고 한국어로 소통한다.

## 구조
- `lib/` 앱
  - `models.dart` 데이터 구조, `repository.dart` 데이터 읽기·업데이트(앱 실행 시 GitHub의 catalog.json 확인 → 개정분만 내려받기)
  - `linker.dart` 인용 분석 (같은 조, 나열 이어받기, 법/영/규칙 약칭, 「법령명」, 동법). 테스트: `test/linker_test.dart`
  - `search.dart` 폰 안 검색 (띄어쓰기 무시, 조사 제거, 동의어, 조문 번호), `ai_search.dart` AI 질문 (영역 판단 tax/audit/accounting → 검색어 → 앱 검색 → 원문으로 답변·충분한지 판정 → 부족하거나 근거가 원문에 없으면 최대 2번 더 찾기. 이어서 묻기: 최근 3개 대화(history)를 보내고 앞 답변의 근거 조문을 다시 읽힘. 화면은 대화형, 아래 질문 칸(Enter 보내기, Shift+Enter 줄바꿈). 화면 테스트는 `aiPostOverride`). 테스트: `test/ai_search_test.dart`(가짜 서버)
  - `screens/` 화면, `widgets/law_text.dart` 링크 표시, `widgets/law_image.dart` 수식 그림
- `tool/collect.dart` 법제처 Open API 수집기 → `assets/data/*.json`, `assets/data/img/*.img`
- `tool/check.dart` 받은 데이터의 조문 구조·인용 링크 점검 (현재 인용 약 1.6만 개 중 99.8% 대상 존재)
- `.github/workflows/update-laws.yml` 매주 월 06:00 KST 자동 수집 (Secret `LAW_OC`)
- 회계감사기준: `tool/collect_ksa.dart`가 한국공인회계사회 게시판(boardId `acc0102`)의 "회계감사기준 전문[全文] (YYYY년 개정)" 첨부 Word를 받아 `assets/data/ksa_<번호>.json`과 catalog의 `audit` 묶음을 만든다. 글 번호(bltnNo)가 version. `.github/workflows/update-ksa.yml` 매월 1일 09:00 KST
  - `tool/docx_reader.dart` Word 자동번호 계산. 규칙(시작 번호 재지정은 번호가 처음 쓰일 때 그 수준 이하에만 적용, 구역 나누기만 있는 빈 문단은 세지 않음, 번호가 줄어드는 원문 결함은 앞 번호+1)은 2026 전문의 목차 문단 범위·본문 상호 인용과 대조해 정했다. 표 안에 번호 문단이 있으면 2단 배치용 표로 보고 풀어서 읽는다
  - 데이터: 소제목 하나 = Article(`label` "문단 15", `key` "s3", `keys` ["p15"]), 번호 문단 = Paragraph(`id` "15"/"A21"), (a)(i) = Item/SubItem, 보론 = Article(`keys` ["app1"]). 인용은 `linker.dart`의 `linkifyKsa` (LinkTarget 키 "p15", "pA21", "app1", 기준서 첫 화면은 "")
  - 출처 표시(`source`)를 목록 위와 본문 끝에 보여 준다. 사용자가 비상업적 이용·출처 표시 조건으로 공개 저장소에 올리기로 결정함 (2026-12)
- 회계기준(K-IFRS·일반기업회계기준·각 개념체계, catalog `accounting` 묶음, 법령군 4개 = 검색 범위 4개): `tool/collect_kasb.dart`가 한국회계기준원 홈페이지 목록(`ingAccountingList.do`, `List3003.do`)에서 기준서별 HWP를 `POST /commonFile/fileDownload.do`(fileNo, fileSeq)로 받아 `assets/data/kifrs_<번호>.json`, `kgaap_<장>.json`, `kifrs_cf`, `kgaap_cf`, `kgaap_tr`을 만든다. version = "fileNo-fileSeq". `--cache <폴더>`로 받은 HWP 재사용
  - db.kasb.or.kr(회계기준열람서비스)는 API가 있지만 robots.txt가 수집을 금지하므로 쓰지 않는다. 회계기준원 서버가 느리다(요청당 수십 초)
  - `tool/hwp_reader.dart` HWP 5.0 읽기(OLE → 압축 해제 → PARA_TEXT). 각주·머리말 제외, 표는 행 단위
  - 넣는 범위: 본문·부록(용어 정의·적용지침·시행일)·일반기업회계기준 실무지침. 적용사례·결론도출근거·기타 참고사항·위원 명단은 뺀다. 구역 경계는 원문의 한 칸짜리 표로만 판단(제1110호 부록 B 안의 "적용사례" 소제목 때문)
  - 문단 번호는 글자로 되어 있다: "22", "B3", "5.5.1", "한2.1", "13.6", "실13.2", 재무회계개념체계는 "7." 형식. 인용은 `linkifyKasb` (키 "p22", "p13.6")
  - 저작권: K-IFRS 파일 앞의 국제회계기준재단 안내에 따르면 "기준서 본문" 한국어판은 한국 내 사용에 한해 재출간 허용. 결론도출근거·적용사례·개념체계는 그 범위가 아니다. 사용자가 한국 내에서만 쓰는 조건으로 공개 저장소에 올리기로 결정함 (2026-12)
- 상장·공시 (catalog `kospi` 유가증권시장 / `kosdaq` 코스닥시장 묶음, 각 = 상장규정 · 공시규정(각 규정+시행세칙) · 자본시장법): `tool/collect_krx.dart`가 KRX 법무포털(rule.krx.co.kr, 세션 쿠키+CSRF)의 `regulationListData.do` 목록에서 OBOOKID(고정 번호: 유가 상장 15/16, 공시 12/13, 코스닥 상장 20/112, 공시 17/110)로 현행 BOOKID(= version)를 찾고 `regulationViewPop.do` HTML을 읽는다(부칙·별표 제외). 자본시장법은 `tool/laws.json`의 두 묶음에 같은 법령군 `capital`로 들어 있고 `collect.dart`가 한 번만 받는다. `Catalog.allDocs`/`allFamilies`는 중복을 뺀다
  - 거래소 법령군의 `baseLaw: "capital"` → 규정 속 "법"·"영"·"법 시행령"은 자본시장법, "규정"·"세칙"은 같은 법령군, "상장규정"·"공시규정" 약칭은 같은 시장, 그 밖의 약칭("상법")은 링크 안 함 (`link_context.dart`의 `catalogLinkContext`, `linker.dart`의 `_krxRefRe`). AI 영역 `listing`
  - 출처 표시 필요. 사용자가 비상업적 이용·출처 표시 조건으로 공개 저장소에 올리기로 결정함 (2026-12)
- `Catalog.withGroupsFrom`: 서버(GitHub) 목록에 없는 묶음은 앱에 든 것을 유지한다 (새 묶음을 앱에 먼저 넣어도 업데이트 확인 때 사라지지 않게)
- PC 전용 "Claude 프로젝트용 내보내기" (`screens/export_screen.dart`, 첫 화면 오른쪽 위 버튼): 고른 범위의 원문을 Markdown(`export.dart`의 `docToMarkdown`)으로 `문서\실무 법규집 내보내기\날짜\`에 저장하고 프로젝트 지침 글을 함께 만든다. claude.ai 프로젝트에 자동으로 올리는 공개 API는 없어서 파일 끌어다 놓기는 사용자가 한다
- 다른 PC로 옮기기: `tool/package_windows.ps1` (빌드 → `dist\실무법규집-windows-날짜.zip`, `-OneDrive`면 OneDrive\실무 법규집\에 복사). zip은 약 16MB라 `SendUserFile`로도 보낼 수 있다
- 앱 안 업데이트 (`updater.dart`, `screens/update_dialog.dart`): 앱을 켤 때·새로고침 때 GitHub 릴리스 `releases/latest`의 태그(`v1.1.0+2`)를 보고 빌드 번호가 크면 첫 화면에 "새 버전" 카드. 안드로이드는 APK를 받아 설치 화면(MethodChannel `taxlaw/update`, FileProvider `${applicationId}.updates`, 처음 한 번 "이 출처 허용"), Windows는 zip을 풀고 새 taxlaw_app.exe를 설치 모드(`--install-to <앱 폴더> --log <파일>`, `main`에서 `runWindowsInstallerIfRequested`, 화면 없음)로 띄운 뒤 앱이 끝난다. 새 앱이 파일이 풀릴 때까지 다시 시도하며 복사하고 새 버전을 실행. PowerShell(회사 PC 정책에 막힘)·배치 파일(명령마다 콘솔 창이 뜸)은 쓰지 않는다(1.2.3부터). 기록은 %TEMP%PdatesPdate.log
  - 새 버전 내기: `pubspec.yaml` version과 `lib/version.dart`를 함께 올리고 커밋·push → `powershell -ExecutionPolicy Bypass -File tool\release.ps1 -Notes "바뀐 점"` (APK arm64 + Windows zip을 릴리스에 올림, git에 저장된 GitHub 로그인 사용)
  - 안드로이드 릴리스는 arm64 전용 APK만 올린다 (versionCode = 2000 + 빌드 번호. 전체 APK는 versionCode가 작아 덮어 설치 불가)
- `server/ai-search-worker.js` AI 검색 중계 서버 (Cloudflare Worker `taxlaw-ai.xjamesx45.workers.dev`, Gemini `gemini-3.5-flash-lite`). AI는 검색어·추천 조문만 만들고 검색은 앱이 한다. 고치면 Cloudflare 대시보드에 코드를 붙여 넣어 배포해야 한다 (깃 push만으로는 반영 안 됨). Gemini는 일부 지역(홍콩 등)에서 "User location is not supported"로 거절하므로 Worker의 Settings → General → Placement를 Smart로 둔다. 그래도 나면 wrangler 배포 + `placement.region`(예: "gcp:us-east4") 지정 필요(대시보드에는 없음)

## 깃에 없는 파일 (PC마다 직접 복사)
- `tool/.law_oc` 법제처 API 인증키(OC)
- `tool/.app_secrets.json` AI 중계 서버 확인값 `{"AI_SEARCH_TOKEN": "..."}`
- `%USERPROFILE%\.android\debug.keystore` APK 서명 키. 다른 키로 빌드하면 폰에 덮어 설치가 안 된다

## 명령
```
dart tool/collect.dart            # 개정된 법령만 받기 (--force: 전부)
dart tool/check.dart              # 데이터 점검 / dart tool/check.dart corp_decree 19-2
dart run tool/collect_ksa.dart    # 회계감사기준 (새 전문만, --force, --file 전문.zip)
dart run tool/collect_kasb.dart   # K-IFRS·일반기업회계기준 (바뀐 것만, --force, --cache 폴더)
powershell -ExecutionPolicy Bypass -File tool\package_windows.ps1 [-OneDrive]   # 다른 PC용 zip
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
- APK·PC 앱에는 `AI_SEARCH_TOKEN`이 들어 있다. 사용자가 이를 알고 GitHub Releases(공개)에 올리기로 결정함 (2026-12). 중계 서버의 기기별·하루 사용량 제한은 나중에 하기로 함 (남용되면 토큰을 바꾸고 다시 빌드)
- 진행 중인 PC 모드 작업: `docs/pc-mode.md`

## 다음 후보 기능
역참조(이 조문을 인용하는 시행령·시행규칙), 즐겨찾기·메모, 개정 알림·신구 비교, 별표·서식, 기본통칙·예규·심판례, 플레이스토어 내부 테스트 배포
