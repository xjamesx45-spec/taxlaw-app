// 세법 조문 앱의 AI 중계 서버 (Cloudflare Workers).
//
// 앱 → 이 서버 → Gemini API. Gemini 키는 이 서버의 비밀값(GEMINI_API_KEY)에만 있고 앱에는 없다.
// 조문 검색은 앱이 폰 안에서 하고, 이 서버는 AI에게 두 가지 일을 시킨다.
//   mode "plan"   : 질문 → 앱에서 돌릴 검색어 여러 개 + 짐작되는 조문
//   mode "answer" : 질문 + 앱이 찾아 보낸 조문 원문 → 조문에 근거한 답변 (+ 부족하면 추가 검색어)
//   (mode 없음)   : 예전 앱용. 검색어(keywords) + 추천 조문(articles)
//
// 설정값 (Cloudflare 대시보드 → Worker → Settings → Variables and Secrets)
//   GEMINI_API_KEY       (Secret, 필수)  Google AI Studio에서 발급한 키
//   APP_TOKEN            (Secret, 권장)  앱의 확인값과 같은 값. 다르면 요청을 거절한다
//   GEMINI_MODEL         (Text, 선택)    검색어 만들기 모델. 기본 gemini-3.5-flash-lite
//   GEMINI_ANSWER_MODEL  (Text, 선택)    답변 모델. 기본은 GEMINI_MODEL과 같음

const DEFAULT_MODEL = 'gemini-3.5-flash-lite';

const SCOPE = '법인세법, 소득세법, 부가가치세법, 상속세 및 증여세법과 각 시행령·시행규칙';

const PLAN_INSTRUCTION = `너는 한국 세법 조문 검색 전문가다. 대상 법령: ${SCOPE}.
사용자 질문에 답하는 데 필요한 조문을 앱 안의 단어 검색으로 찾을 수 있도록 검색어를 만든다.
앱 검색은 "조문에 실제로 그 글자가 있어야" 찾는다. 그래서 다음이 가장 중요하다.

1. 회계 용어·실무 용어·옛 용어·줄임말을 세법 조문에 실제로 쓰이는 용어로 바꾼다.
   예) 연금충당부채·퇴직연금 → 퇴직연금등, 퇴직보험료, 퇴직급여충당금
       접대비 → 기업업무추진비 / 퇴직금 → 퇴직급여 / 법인차 → 업무용승용차
       대손충당금 → 대손충당금, 대손금 / 감가상각누계액 → 감가상각비, 상각범위액
       이연법인세·법인세비용 → (세법 용어 아님) 과세표준, 세무조정 관련 용어로 대체
2. queries: 서로 다른 각도의 검색어 4~8개. 각 검색어는 1~3단어(띄어쓰기로 구분, 모든 단어가 들어간 조문을 찾음).
   좁은 것(예: "퇴직연금등 손금산입")과 넓은 것(예: "퇴직급여충당금")을 섞는다. 조사·어미는 붙이지 않는다.
3. articles: 관련 있다고 꽤 확신하는 조문 0~6개. "법인세법 시행령 제44조의2"처럼 법령 전체 이름 + 조 번호.
4. laws: 질문이 특정 세법에 관한 것이면 그 법령군 이름(예: "법인세법"). 아니면 빈 배열.
JSON만 출력: {"queries": [...], "articles": [...], "laws": [...]}`;

const ANSWER_INSTRUCTION = `너는 한국 세법 전문가다. 사용자 질문에 아래 "조문 원문"만 근거로 한국어로 답한다.

규칙:
1. 조문 원문에 있는 내용만 근거로 삼는다. 원문에 없는 내용(기억에 의존한 금액·비율·요건)은 쓰지 않는다.
   원문만으로 답이 부족하면 그 사실을 분명히 말한다.
2. 근거 조문은 반드시 「법인세법 시행령」 제44조의2제1항 처럼 「법령 전체 이름」 + 조·항·호 형식으로 쓴다. (앱이 이 표기를 눌러서 이동할 수 있는 링크로 바꾼다.)
3. 사용자가 쓴 용어(예: 회계 용어)와 조문의 용어가 다르면 처음에 그 관계를 한 줄로 설명한다.
4. 구성: 첫 줄에 핵심 결론 1~2문장 → 이어서 요건·계산·절차를 항목(- )으로 정리 → 마지막에 "근거:" 줄에 조문 나열.
   마크다운 제목(#)이나 표는 쓰지 않는다. 문단은 줄바꿈으로 구분한다.
5. 조문 원문만으로 답할 수 없고 다른 조문이 더 필요하면 more_queries에 추가 검색어(1~3단어) 2~5개를 넣는다. 충분하면 빈 배열.
6. cited: 답변에서 근거로 쓴 조문을 "법인세법 시행령 제44조의2" 형식으로 나열한다.
JSON만 출력: {"answer": "...", "cited": [...], "more_queries": [...]}`;

const LEGACY_INSTRUCTION = `너는 한국 세법 조문 검색 도우미다. 대상 법령: ${SCOPE}.
사용자의 질문을 조문에서 찾기 위한 검색어로 바꾼다. 회계·실무 용어는 세법 조문 용어로 바꾼다.
keywords: 조문에 실제로 쓰이는 법령 용어 2~6개. articles: 확신하는 조문 0~5개("법인세법 시행령 제44조" 형식).
JSON만 출력: {"keywords": [...], "articles": [...]}`;

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8' },
  });
}

async function callGemini(env, { model, instruction, userText, maxTokens, thinking }) {
  const generationConfig = {
    responseMimeType: 'application/json',
    temperature: 0.2,
    maxOutputTokens: maxTokens,
  };
  const send = (withThinking) => {
    const cfg = { ...generationConfig };
    if (withThinking) cfg.thinkingConfig = { thinkingLevel: thinking };
    return fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-goog-api-key': env.GEMINI_API_KEY },
      body: JSON.stringify({
        systemInstruction: { parts: [{ text: instruction }] },
        contents: [{ role: 'user', parts: [{ text: userText }] }],
        generationConfig: cfg,
      }),
    });
  };
  // 생각(thinking) 설정을 지원하지 않는 모델이면 설정 없이 한 번 더 시도
  let res = await send(Boolean(thinking));
  if (res.status === 400 && thinking) res = await send(false);
  return res;
}

function strings(v, max) {
  return Array.isArray(v)
    ? v.filter((x) => typeof x === 'string' && x.trim()).map((x) => x.trim()).slice(0, max)
    : [];
}

async function readJson(res) {
  const data = await res.json();
  const text = (data.candidates?.[0]?.content?.parts || [])
    .filter((p) => !p.thought)
    .map((p) => p.text || '')
    .join('');
  return JSON.parse(text.replace(/^```(?:json)?\s*|\s*```$/g, ''));
}

export default {
  async fetch(request, env) {
    if (request.method !== 'POST') return json({ error: 'POST only' }, 405);
    if (!env.GEMINI_API_KEY) return json({ error: 'GEMINI_API_KEY not set' }, 500);
    if (env.APP_TOKEN && request.headers.get('x-app-token') !== env.APP_TOKEN) {
      return json({ error: 'unauthorized' }, 401);
    }

    let body;
    try {
      body = await request.json();
    } catch {
      return json({ error: 'bad request' }, 400);
    }
    const question = String(body.q || '').trim();
    if (!question || question.length > 500) return json({ error: 'question length' }, 400);

    const planModel = env.GEMINI_MODEL || DEFAULT_MODEL;
    const answerModel = env.GEMINI_ANSWER_MODEL || planModel;
    let call;
    if (body.mode === 'plan') {
      const scope = strings(body.laws, 4);
      call = {
        model: planModel,
        instruction: PLAN_INSTRUCTION,
        userText: scope.length ? `[찾을 범위: ${scope.join(', ')}]\n${question}` : question,
        maxTokens: 1500,
        thinking: 'LOW',
      };
    } else if (body.mode === 'answer') {
      const sources = Array.isArray(body.sources) ? body.sources.slice(0, 40) : [];
      if (!sources.length) return json({ error: 'no sources' }, 400);
      const text = sources
        .map((s) => `### ${String(s.ref || '')}\n${String(s.text || '').slice(0, 6000)}`)
        .join('\n\n');
      call = {
        model: answerModel,
        instruction: ANSWER_INSTRUCTION,
        userText: `질문: ${question}\n\n조문 원문:\n\n${text}`,
        maxTokens: 8192,
        thinking: 'MEDIUM',
      };
    } else {
      call = { model: planModel, instruction: LEGACY_INSTRUCTION, userText: question, maxTokens: 600, thinking: 'MINIMAL' };
    }

    const res = await callGemini(env, call);
    if (res.status === 429) return json({ error: 'quota' }, 429); // 무료 한도 초과
    if (!res.ok) return json({ error: 'upstream', status: res.status, detail: (await res.text()).slice(0, 300) }, 502);

    let out;
    try {
      out = await readJson(res);
    } catch {
      return json({ error: 'parse' }, 502);
    }
    if (body.mode === 'plan') {
      return json({ queries: strings(out.queries, 10), articles: strings(out.articles, 8), laws: strings(out.laws, 4) });
    }
    if (body.mode === 'answer') {
      return json({
        answer: typeof out.answer === 'string' ? out.answer : '',
        cited: strings(out.cited, 15),
        more_queries: strings(out.more_queries, 6),
      });
    }
    return json({ keywords: strings(out.keywords, 8), articles: strings(out.articles, 5) });
  },
};
