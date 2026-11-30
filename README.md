# 세법 조문 열람 앱 (개인용)

법인세법·소득세법·부가가치세법·상속세 및 증여세법과 각 시행령·시행규칙을 조문 단위로 보는 안드로이드 앱.

- 데이터: 법제처 국가법령정보 Open API → `tool/collect.dart` → `assets/data/*.json`
- 자동 업데이트: `.github/workflows/update-laws.yml` (매주 월요일 06:00 KST, Secret `LAW_OC` 필요)
- 앱은 실행할 때 `lib/config.dart`의 주소에서 `catalog.json`을 확인하고, 개정된 법령만 내려받는다.

## 명령
```
dart tool/collect.dart          # 바뀐 법령만 받기 (인증키: tool/.law_oc 또는 LAW_OC)
dart tool/check.dart            # 조문 구조·인용 링크 점검
flutter test
flutter build apk --release --dart-define-from-file=tool/.app_secrets.json
```

`tool/.app_secrets.json`(깃 제외)에는 AI 중계 서버의 확인값이 들어 있다: `{"AI_SEARCH_TOKEN": "..."}`
이 파일 없이 빌드하면 AI 검색은 서버에서 거절된다(일반 검색은 정상).
