# AI 검색 중계 서버 설정 (무료)

앱 → **Cloudflare Worker(이 폴더의 `ai-search-worker.js`)** → Gemini API

Gemini 키를 앱에 넣지 않기 위한 중계 서버입니다. Cloudflare Workers 무료 요금제로 충분합니다.

## 1. Gemini API 키 발급 (Google AI Studio)
1. https://aistudio.google.com 에 구글 계정으로 로그인
2. **Get API key → Create API key**
3. 키를 복사해 둡니다. **결제(Billing)는 연결하지 마세요.** 연결하지 않으면 무료 한도를 넘어도 요금이 나가지 않고, 한도 초과 오류만 납니다.

## 2. Cloudflare Worker 만들기
1. https://dash.cloudflare.com 가입/로그인
2. **Workers & Pages → Create → Create Worker** → 이름 예: `taxlaw-ai` → Deploy
3. **Edit code** → 기존 코드를 지우고 `ai-search-worker.js` 내용을 붙여넣기 → **Deploy**
4. Worker의 **Settings → Variables and Secrets → Add**
   - `GEMINI_API_KEY` (Type: Secret) = 1번에서 복사한 키
   - `APP_TOKEN` (Type: Secret) = 아무 긴 문자열 (앱의 `lib/config.dart` `aiSearchToken`과 같게)
5. Worker 주소(예: `https://taxlaw-ai.<계정>.workers.dev`)를 앱의 `lib/config.dart` `aiSearchUrl`에 넣고 APK를 다시 빌드합니다.

## 비용과 한도
- Gemini 무료 요금제 한도 안에서는 무료입니다. 한도를 넘으면 앱에 "AI 검색 사용 한도를 넘었습니다" 알림이 뜹니다.
- 무료 요금제에 보낸 질문은 Google이 서비스 개선에 사용할 수 있습니다(세법 질문만 보내므로 개인정보는 넣지 마세요).
- 모델을 바꾸려면 Worker 변수에 `GEMINI_MODEL`을 추가합니다 (기본값 `gemini-3.5-flash-lite`).
