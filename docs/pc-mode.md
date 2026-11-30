# PC 모드 작업 지시서

Windows 데스크톱 앱(`flutter build windows`)은 빌드·실행까지 되지만, 화면은 아직 폰 화면을 그대로 넓혀 놓은 상태다. 아래 순서로 PC에 맞게 다듬는다. 한 단계를 끝낼 때마다 확인 → 커밋 → push → 결과 보고 순서로 진행한다.

## 지켜야 할 것
- **폰 화면은 바뀌지 않아야 한다.** PC 전용 동작은 화면 폭(예: 900px 이상)이나 `Platform.isWindows`로 나눈다.
- 작업 시작 전에 `git pull`한다. GitHub Actions가 매주 `assets/data`를 커밋한다.
- 단계마다 `flutter test`, `flutter build windows --release --dart-define-from-file=tool/.app_secrets.json`, `flutter build apk --release --dart-define-from-file=tool/.app_secrets.json`이 모두 통과해야 커밋한다.
- 새 패키지는 Windows와 Android를 모두 지원하는지 확인한 뒤 넣는다.
- `windows/runner/*.cpp`에는 한글을 직접 쓰지 않는다 (CLAUDE.md 주의사항 참고).

## 사용자는 폰으로 확인한다 (Remote Control)
사용자는 PC 앞에 없고 폰에서 이 세션을 본다.
- **화면 변경은 스크린샷으로 보여 준다.** 위젯 테스트에서 PC 크기(예: 1400×900)와 폰 크기(예: 400×850)로 화면을 그려 PNG로 저장하고, `SendUserFile`로 보낸다. 테스트용 데이터는 `test/`의 기존 방식을 따른다. 스크린샷 파일은 커밋하지 않는다.
- 폰에 설치할 APK를 만들었으면 `build\app\outputs\flutter-apk\app-release.apk`를 `SendUserFile`로 보낸다. 보내지지 않으면(용량 제한 등) 그 사실을 알리고 PC에 남겨 둔다.
- **APK를 GitHub Releases나 공개 저장소에 올리지 않는다.** APK 안에 AI 서버 확인값(`AI_SEARCH_TOKEN`)이 들어 있어서, 공개 저장소에 올리면 누구나 꺼낼 수 있다.
- 비밀값 파일(`tool/.law_oc`, `tool/.app_secrets.json`)과 서명 키는 이 PC에 이미 있다. 내용을 대화에 출력하지 않는다.

## 단계
1. **두 칸 화면**: 넓은 창에서는 왼쪽에 법령·조문 목록, 오른쪽에 조문 본문을 둔다. 목록이나 인용 링크를 누르면 새 화면으로 넘어가지 않고 오른쪽 칸만 바뀐다. 오른쪽 칸에 뒤로/앞으로 이동 기록을 둔다.
2. **키보드**: `Ctrl+F`는 검색창, `Alt+←`/`Alt+→`는 뒤로/앞으로, `Esc`는 검색 닫기. `Ctrl++`/`Ctrl+-`/`Ctrl+0`과 `Ctrl+마우스 휠`로 글자 크기를 바꾸고, 그 값을 `settings.dart`에 저장한다.
3. **마우스**: 인용 링크에 마우스를 올리면 해당 조문 미리보기를 띄운다. 본문은 드래그로 선택·복사할 수 있게 한다(`SelectionArea`). 조문 제목을 오른쪽 클릭하면 "법인세법 제19조의2" 형식으로 인용을 복사한다.
4. **검색 화면**: 넓은 창에서는 검색 결과 목록과 선택한 조문을 나란히 보여 준다. AI 질문 답변의 근거 조문도 오른쪽 칸에서 연다.
5. **창**: 최소 창 크기를 정한다(`windows/runner/main.cpp`의 기본 크기 1280×720은 유지). 창 크기·위치 기억은 패키지가 필요하면 먼저 사용자에게 묻는다.
6. **마무리**: CLAUDE.md의 구조 설명을 갱신하고, PC 앱을 다른 PC에 옮기는 방법(`build\windows\x64\runner\Release` 폴더 전체를 압축)을 적는다.

각 단계의 세부 디자인은 진행하면서 사용자에게 스크린샷으로 확인받는다. 방향이 여럿이면 하나를 추천하고 물어본다.
