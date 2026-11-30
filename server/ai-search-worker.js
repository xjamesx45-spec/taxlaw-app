// 세법 조문 앱의 AI 검색 중계 서버 (Cloudflare Workers).
//
// 앱 → 이 서버 → Gemini API. Gemini 키는 이 서버의 비밀값(GEMINI_API_KEY)에만 있고 앱에는 없다.
// 하는 일: 질문을 "조문에 실제로 쓰이는 법령 용어 검색어"로 바꿔 돌려준다. 조문 검색은 앱이 한다.
//
// 설정값 (Cloudflare 대시보드 → Worker → Settings → Variables and Secrets)
//   GEMINI_API_KEY  (Secret, 필수)  Google AI Studio에서 발급한 키
//   APP_TOKEN       (Secret, 권장)  앱의 aiSearchToken과 같은 값. 다르면 요청을 거절한다
//   GEMINI_MODEL    (Text, 선택)    기본값 gemini-3.5-flash-lite

const DEFAULT_MODEL = 'gemini-3.5-flash-lite';

const INSTRUCTION = `너는 한국 세법 조문 검색 도우미다.
사용자의 질문을 법인세법, 소득세법, 부가가치세법, 상속세 및 증여세법(각 시행령·시행규칙 포함)의 조문에서 찾기 위한 검색어로 바꾼다.

규칙:
1. keywords: 해당 조문 본문이나 제목에 실제로 쓰이는 법령 용어 2~6개. 명사형으로, 조사 없이.
   일상어·옛 용어는 현행 법령 용어로 바꾼다. 예) 접대비→기업업무추진비, 퇴직금→퇴직급여, 법인차→업무용승용차
2. articles: 관련 있다고 확신하는 조문 0~5개. 형식은 "법인세법 시행령 제44조", "소득세법 제20조의3"처럼 법령 전체 이름 + 조 번호.
   확신이 없으면 빈 배열로 둔다. 지어내지 않는다.
3. 다른 설명 없이 JSON만 출력한다: {"keywords": [...], "articles": [...]}`;

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8' },
  });
}

async function callGemini(env, question, withThinkingConfig) {
  const model = env.GEMINI_MODEL || DEFAULT_MODEL;
  const generationConfig = {
    responseMimeType: 'application/json',
    temperature: 0.2,
    maxOutputTokens: 600,
  };
  if (withThinkingConfig) generationConfig.thinkingConfig = { thinkingLevel: 'MINIMAL' };
  return fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, {
    method: 'POST',
    headers: { 'content-type': 'application/json', 'x-goog-api-key': env.GEMINI_API_KEY },
    body: JSON.stringify({
      systemInstruction: { parts: [{ text: INSTRUCTION }] },
      contents: [{ role: 'user', parts: [{ text: question }] }],
      generationConfig,
    }),
  });
}

function strings(v, max) {
  return Array.isArray(v)
    ? v.filter((x) => typeof x === 'string' && x.trim()).map((x) => x.trim()).slice(0, max)
    : [];
}

export default {
  async fetch(request, env) {
    if (request.method !== 'POST') return json({ error: 'POST only' }, 405);
    if (!env.GEMINI_API_KEY) return json({ error: 'GEMINI_API_KEY not set' }, 500);
    if (env.APP_TOKEN && request.headers.get('x-app-token') !== env.APP_TOKEN) {
      return json({ error: 'unauthorized' }, 401);
    }

    let question;
    try {
      question = String((await request.json()).q || '').trim();
    } catch {
      return json({ error: 'bad request' }, 400);
    }
    if (!question || question.length > 300) return json({ error: 'question length' }, 400);

    // 생각(thinking) 설정을 지원하지 않는 모델이면 설정 없이 한 번 더 시도
    let res = await callGemini(env, question, true);
    if (res.status === 400) res = await callGemini(env, question, false);

    if (res.status === 429) return json({ error: 'quota' }, 429); // 무료 한도 초과
    if (!res.ok) return json({ error: 'upstream', status: res.status, detail: (await res.text()).slice(0, 300) }, 502);

    const data = await res.json();
    const text = (data.candidates?.[0]?.content?.parts || []).map((p) => p.text || '').join('');
    let out;
    try {
      out = JSON.parse(text.replace(/^```(?:json)?\s*|\s*```$/g, ''));
    } catch {
      return json({ error: 'parse', text: text.slice(0, 300) }, 502);
    }
    return json({ keywords: strings(out.keywords, 8), articles: strings(out.articles, 5) });
  },
};
