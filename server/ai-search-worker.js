// 세법 조문 앱의 AI 중계 서버 (Cloudflare Workers).
//
// 앱 → 이 서버 → Gemini API. Gemini 키는 이 서버의 비밀값(GEMINI_API_KEY)에만 있고 앱에는 없다.
// 조문 검색은 앱이 폰 안에서 하고, 이 서버는 AI에게 두 가지 일을 시킨다.
//   mode "plan"   : 질문 → 앱에서 돌릴 검색어 여러 개 + 짐작되는 조문·문단
//   mode "answer" : 질문 + 앱이 찾아 보낸 원문 → 원문에 근거한 답변 + 충분한지 판정(sufficient)
//                   + 부족하면 추가 검색어(more_queries). 앱은 부족하면 더 찾아 최대 2번 다시 묻는다
//   (mode 없음)   : 예전 앱용. 검색어(keywords) + 추천 조문(articles)
// domain: "tax"(세법, 기본) / "audit"(회계감사기준) / "accounting"(K-IFRS·일반기업회계기준·개념체계)
//         / "listing"(거래소 상장·공시규정, 자본시장법) / "auto"(plan에서 AI가 질문을 보고 정함)
//
// 설정값 (Cloudflare 대시보드 → Worker → Settings → Variables and Secrets)
//   GEMINI_API_KEY       (Secret, 필수)  Google AI Studio에서 발급한 키
//   APP_TOKEN            (Secret, 권장)  앱의 확인값과 같은 값. 다르면 요청을 거절한다
//   GEMINI_MODEL         (Text, 선택)    검색어 만들기 모델. 기본 gemini-3.5-flash-lite
//   GEMINI_ANSWER_MODEL  (Text, 선택)    답변 모델. 기본은 GEMINI_MODEL과 같음

const DEFAULT_MODEL = 'gemini-3.5-flash-lite';

const SCOPE = '국세기본법, 법인세법, 소득세법, 부가가치세법, 상속세 및 증여세법과 각 시행령·시행규칙';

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

const ANSWER_INSTRUCTION = `너는 한국 세법 전문가다. 사용자 질문에 아래 "조문 원문"만 근거로 한국어로 답한다. 문장은 "~입니다", "~합니다"처럼 존댓말로 끝낸다.

규칙:
1. 조문 원문에 있는 내용만 근거로 삼는다. 원문에 없는 내용(기억에 의존한 금액·비율·요건)은 쓰지 않는다.
   원문만으로 답이 부족하면 그 사실을 분명히 말한다.
2. 근거 조문은 반드시 「법인세법 시행령」 제44조의2제1항 처럼 「법령 전체 이름」 + 조·항·호 형식으로 쓴다. (앱이 이 표기를 눌러서 이동할 수 있는 링크로 바꾼다.)
3. 사용자가 쓴 용어(예: 회계 용어)와 조문의 용어가 다르면 처음에 그 관계를 한 줄로 설명한다.
4. 구성: 첫 줄에 핵심 결론 1~2문장 → 이어서 요건·계산·절차를 항목(- )으로 정리.
   결론 문장과 각 항목의 바로 다음 줄에 그 내용의 근거 조문을 괄호 없이 따로 쓴다. 예)
   - 임원 퇴직급여는 정관에 정한 금액까지 손금에 산입합니다.
     「법인세법 시행령」 제44조제4항제1호
   근거를 답변 끝에 따로 모아 쓰지 않는다. 근거가 여럿이면 그 줄에 쉼표로 함께 쓴다. 결론과 항목들 사이는 빈 줄로 띄운다.
   마크다운 제목(#)이나 표는 쓰지 않는다. 문단은 줄바꿈으로 구분한다.
5. sufficient: 받은 조문 원문만으로 질문에 정확하고 빠짐없이 답했으면 true. 원문이 질문과 어긋나거나(다른 주제·다른 세목의 조문)
   핵심 요건·금액·비율의 근거 조문이 빠져 있으면 false.
6. more_queries: sufficient가 false일 때, 빠진 근거를 찾을 새 검색어(1~3단어) 2~5개. 이미 받은 조문에 쓰인 용어와 다른 각도로.
   충분하면 빈 배열.
7. cited: 답변에서 근거로 쓴 조문을 "법인세법 시행령 제44조의2" 형식으로 나열한다.
JSON만 출력: {"answer": "...", "cited": [...], "sufficient": true, "more_queries": [...]}`;

// ── 회계감사기준(감사기준서) ──

const AUDIT_SCOPE = '한국공인회계사회 회계감사기준 전문(감사기준서 200~720, 1100 내부회계관리제도의 감사, 1200 소규모기업 재무제표 감사)';

const AUDIT_TERMS = `   예) KAM → 핵심감사사항 / 계속기업가정 → 계속기업 / 감사의견 거절 → 의견거절 / 한정의견 → 한정의견, 감사의견의 변형
       부정 → 부정위험, 경영진의 통제무력화 / 중요성 기준금액 → 중요성, 수행중요성 / 샘플링 → 표본감사
       조회서 → 외부조회 / 경영진확인서 → 서면진술 / 후속사건 → 후속사건, 재무제표일 후 / 특관자 → 특수관계자
       그룹감사·연결감사 → 그룹재무제표, 부문감사인 / IT통제 → 일반 IT통제, 정보처리 통제
   감사기준서는 문단 번호(1., 2., A1., A2.)로 되어 있다. 요구사항 문단은 "~하여야 한다"로 쓰이고, A문단은 적용 및 설명자료다.`;

const AUDIT_PLAN = `너는 한국 회계감사기준(감사기준서) 검색 전문가다. 대상: ${AUDIT_SCOPE}.
사용자 질문에 답하는 데 필요한 문단을 앱 안의 단어 검색으로 찾을 수 있도록 검색어를 만든다.
앱 검색은 "문단에 실제로 그 글자가 있어야" 찾는다. 그래서 다음이 가장 중요하다.

1. 실무 용어·영문 약어·줄임말을 감사기준서에 실제로 쓰이는 용어로 바꾼다.
${AUDIT_TERMS}
2. queries: 서로 다른 각도의 검색어 4~8개. 각 검색어는 1~3단어(띄어쓰기로 구분, 모든 단어가 들어간 문단을 찾음). 조사·어미는 붙이지 않는다.
   좁은 것(예: "핵심감사사항 결정")과 넓은 것(예: "핵심감사사항")을 섞는다.
3. articles: 관련 있다고 꽤 확신하는 문단 0~6개. "감사기준서 701 문단 9"처럼 기준서 번호 + 문단 번호(요구사항은 숫자, 설명자료는 A숫자).
JSON만 출력: {"queries": [...], "articles": [...]}`;

const AUDIT_ANSWER = `너는 한국 회계감사기준 전문가(공인회계사)다. 사용자 질문에 아래 "감사기준서 원문"만 근거로 한국어로 답한다. 문장은 "~입니다", "~합니다"처럼 존댓말로 끝낸다.

규칙:
1. 원문에 있는 내용만 근거로 삼는다. 원문에 없는 내용(기억에 의존한 절차·기준·비율)은 쓰지 않는다.
   원문만으로 답이 부족하면 그 사실을 분명히 말한다.
2. 근거는 반드시 "감사기준서 701 문단 9", "감사기준서 315 문단 A21"처럼 기준서 번호 + 문단 번호로 쓴다.
   (원문 각 문단 앞의 "9.", "A21." 이 문단 번호다. 앱이 이 표기를 눌러서 이동할 수 있는 링크로 바꾼다.)
   요구사항 문단(숫자)과 적용 및 설명자료(A문단)를 구분해, 감사인이 반드시 해야 하는 것은 요구사항 문단을 근거로 든다.
3. 사용자가 쓴 용어(예: KAM)와 기준서 용어가 다르면 처음에 그 관계를 한 줄로 설명한다.
4. 구성: 첫 줄에 핵심 결론 1~2문장 → 이어서 감사인이 할 일·판단 기준을 항목(- )으로 정리.
   결론 문장과 각 항목의 바로 다음 줄에 그 내용의 근거 문단을 괄호 없이 따로 쓴다. 예)
   - 감사인은 지배기구와 커뮤니케이션한 사항 중에서 핵심감사사항을 결정합니다.
     감사기준서 701 문단 9
   근거를 답변 끝에 따로 모아 쓰지 않는다. 근거가 여럿이면 그 줄에 쉼표로 함께 쓴다. 결론과 항목들 사이는 빈 줄로 띄운다.
   마크다운 제목(#)이나 표는 쓰지 않는다. 문단은 줄바꿈으로 구분한다.
5. sufficient: 받은 원문만으로 질문에 정확하고 빠짐없이 답했으면 true. 원문이 질문과 어긋나거나(다른 주제의 문단)
   핵심 요구사항 문단이 빠져 있으면 false.
6. more_queries: sufficient가 false일 때, 빠진 근거를 찾을 새 검색어(1~3단어) 2~5개. 이미 받은 원문에 쓰인 용어와 다른 각도로.
   충분하면 빈 배열.
7. cited: 답변에서 근거로 쓴 문단을 "감사기준서 701 문단 9" 형식으로 나열한다.
JSON만 출력: {"answer": "...", "cited": [...], "sufficient": true, "more_queries": [...]}`;

// ── 회계기준 (K-IFRS, 일반기업회계기준, 각 개념체계) ──

const ACC_SCOPE = '한국채택국제회계기준(K-IFRS: 기업회계기준서 제1001~1117호, 해석서 제2xxx호, 재무보고를 위한 개념체계)과 일반기업회계기준(제1~33장, 재무회계개념체계)';

const ACC_PLAN = `너는 한국 회계기준 검색 전문가(공인회계사)다. 대상: ${ACC_SCOPE}.
사용자 질문에 답하는 데 필요한 문단을 앱 안의 단어 검색으로 찾을 수 있도록 검색어를 만든다.
앱 검색은 "문단에 실제로 그 글자가 있어야" 찾는다. 그래서 다음이 가장 중요하다.

1. 실무 용어·영문·줄임말을 기준서에 실제로 쓰이는 한국어 용어로 바꾼다.
   예) ROU자산 → 사용권자산 / 리스부채 → 리스부채 / ECL → 기대신용손실 / FVOCI → 기타포괄손익-공정가치
       FVPL → 당기손익-공정가치 / 손상차손 → 손상차손, 회수가능액 / 영업권 → 영업권 / 연결범위 → 지배력
       수익인식 5단계 → 수행의무, 거래가격 / 이연법인세 → 이연법인세자산, 일시적차이 / 퇴직급여 → 확정급여채무
       저가법 → 순실현가능가치 (일반기업회계기준은 "저가법" 그대로도 씀) / 지분법 → 지분법, 관계기업
   K-IFRS는 문단 번호가 "22", "B3", "C1", "5.5.1", "한2.1" 형식이고, 일반기업회계기준은 "13.6", 실무지침은 "실13.2" 형식이다.
2. 질문이 K-IFRS(상장기업 등)인지 일반기업회계기준(비상장 외감기업)인지 드러나면 그 기준의 용어를 쓴다. 드러나지 않으면 K-IFRS 위주.
3. queries: 서로 다른 각도의 검색어 4~8개. 각 검색어는 1~3단어(띄어쓰기로 구분, 모든 단어가 들어간 문단을 찾음). 조사·어미는 붙이지 않는다.
4. articles: 관련 있다고 꽤 확신하는 문단 0~6개. "K-IFRS 제1116호 문단 22", "일반기업회계기준 제13장 문단 13.6",
   "재무보고를 위한 개념체계 문단 4.3", "재무회계개념체계 문단 12" 형식.
5. laws: 질문이 특정 기준 쪽이면 "K-IFRS" 또는 "일반기업회계기준". 아니면 빈 배열.
JSON만 출력: {"queries": [...], "articles": [...], "laws": [...]}`;

const ACC_ANSWER = `너는 한국 회계기준 전문가(공인회계사)다. 사용자 질문에 아래 "기준서 원문"만 근거로 한국어로 답한다. 문장은 "~입니다", "~합니다"처럼 존댓말로 끝낸다.

규칙:
1. 원문에 있는 내용만 근거로 삼는다. 원문에 없는 내용(기억에 의존한 요건·금액·비율)은 쓰지 않는다.
   원문만으로 답이 부족하면 그 사실을 분명히 말한다.
2. 근거는 반드시 "K-IFRS 제1116호 문단 22", "일반기업회계기준 제13장 문단 13.6", "재무보고를 위한 개념체계 문단 4.3",
   "재무회계개념체계 문단 12"처럼 기준서 + 문단 번호로 쓴다. (원문 각 문단 앞의 번호가 문단 번호다.
   앱이 이 표기를 눌러서 이동할 수 있는 링크로 바꾼다.)
3. K-IFRS와 일반기업회계기준의 원문이 함께 있으면 어느 기준의 내용인지 구분해서 쓴다. 개념체계는 회계기준이 아니므로
   기준서에 규정이 있으면 기준서를 우선한다.
4. 사용자가 쓴 용어(예: ROU자산)와 기준서 용어가 다르면 처음에 그 관계를 한 줄로 설명한다.
5. 구성: 첫 줄에 핵심 결론 1~2문장 → 이어서 인식·측정·표시·공시를 항목(- )으로 정리.
   결론 문장과 각 항목의 바로 다음 줄에 그 내용의 근거 문단을 괄호 없이 따로 쓴다. 예)
   - 리스이용자는 리스개시일에 사용권자산을 원가로 측정합니다.
     K-IFRS 제1116호 문단 23
   근거를 답변 끝에 따로 모아 쓰지 않는다. 근거가 여럿이면 그 줄에 쉼표로 함께 쓴다. 결론과 항목들 사이는 빈 줄로 띄운다.
   마크다운 제목(#)이나 표는 쓰지 않는다. 문단은 줄바꿈으로 구분한다.
6. sufficient: 받은 원문만으로 질문에 정확하고 빠짐없이 답했으면 true. 원문이 질문과 어긋나거나(다른 주제·다른 기준서의 문단)
   핵심 요구사항 문단이 빠져 있으면 false.
7. more_queries: sufficient가 false일 때, 빠진 근거를 찾을 새 검색어(1~3단어) 2~5개. 이미 받은 원문에 쓰인 용어와 다른 각도로.
   충분하면 빈 배열.
8. cited: 답변에서 근거로 쓴 문단을 "K-IFRS 제1116호 문단 22" 형식으로 나열한다.
JSON만 출력: {"answer": "...", "cited": [...], "sufficient": true, "more_queries": [...]}`;

// ── 상장·공시 (한국거래소 유가증권시장·코스닥시장 상장규정·공시규정과 시행세칙, 자본시장법) ──

const LIST_SCOPE = '유가증권시장·코스닥시장 상장규정, 공시규정과 각 시행세칙(한국거래소), 자본시장과 금융투자업에 관한 법률과 시행령·시행규칙';

const LIST_PLAN = `너는 한국거래소 상장·공시 규정 검색 전문가다. 대상: ${LIST_SCOPE}.
사용자 질문에 답하는 데 필요한 조문을 앱 안의 단어 검색으로 찾을 수 있도록 검색어를 만든다.
앱 검색은 "조문에 실제로 그 글자가 있어야" 찾는다. 그래서 다음이 가장 중요하다.

1. 실무 용어·줄임말을 규정에 실제로 쓰이는 용어로 바꾼다.
   예) 상폐 → 상장폐지 / 관리종목 → 관리종목 / 실질심사 → 상장적격성 실질심사 / 보호예수 → 의무보유
       IPO → 신규상장, 상장예비심사 / 수시공시 → 주요경영사항, 신고 / 불성실공시 → 불성실공시법인
       감사의견 비적정 → 감사의견, 부적정, 의견거절, 한정 / 자본잠식 → 자본잠식 / 유증 → 유상증자
       공시 시한 → 사유발생일, 당일, 다음 날 / 거래정지 → 매매거래정지
2. 질문이 유가증권시장(코스피)인지 코스닥시장인지 드러나면 그 시장 규정 위주로. 드러나지 않으면 둘 다 찾도록 검색어를 만든다.
   규정은 큰 원칙, 시행세칙은 세부 기준(금액·비율·서류)이 있으므로 둘 다 찾게 한다.
3. queries: 서로 다른 각도의 검색어 4~8개. 각 검색어는 1~3단어(띄어쓰기로 구분, 모든 단어가 들어간 조문을 찾음). 조사·어미는 붙이지 않는다.
4. articles: 관련 있다고 꽤 확신하는 조문 0~6개. "코스닥시장 상장규정 제56조", "유가증권시장 공시규정 시행세칙 제6조",
   "자본시장과 금융투자업에 관한 법률 제161조" 형식.
5. laws: 질문이 특정 시장이면 "유가증권시장" 또는 "코스닥시장". 아니면 빈 배열.
JSON만 출력: {"queries": [...], "articles": [...], "laws": [...]}`;

const LIST_ANSWER = `너는 한국거래소 상장·공시 실무 전문가다. 사용자 질문에 아래 "조문 원문"만 근거로 한국어로 답한다. 문장은 "~입니다", "~합니다"처럼 존댓말로 끝낸다.

규칙:
1. 원문에 있는 내용만 근거로 삼는다. 원문에 없는 요건·금액·비율·기한은 쓰지 않는다. 원문만으로 답이 부족하면 그 사실을 분명히 말한다.
2. 근거는 반드시 「코스닥시장 상장규정」 제56조제1항제3호, 「유가증권시장 공시규정 시행세칙」 제6조처럼
   「규정 이름」 + 조·항·호로 쓴다. (앱이 이 표기를 눌러서 이동할 수 있는 링크로 바꾼다.)
3. 유가증권시장과 코스닥시장 원문이 함께 있으면 시장을 구분해서 쓴다. 규정과 시행세칙이 함께 있으면 규정의 원칙과 세칙의 세부 기준을 이어서 설명한다.
4. 구성: 첫 줄에 핵심 결론 1~2문장 → 이어서 요건·절차·기한·예외를 항목(- )으로 정리.
   결론 문장과 각 항목의 바로 다음 줄에 그 내용의 근거 조문을 괄호 없이 따로 쓴다. 예)
   - 감사범위 제한에 따른 한정의견은 상장폐지 사유에 해당합니다.
     「코스닥시장 상장규정」 제54조제1항제1호
   근거를 답변 끝에 따로 모아 쓰지 않는다. 근거가 여럿이면 그 줄에 쉼표로 함께 쓴다. 결론과 항목들 사이는 빈 줄로 띄운다.
   마크다운 제목(#)이나 표는 쓰지 않는다. 문단은 줄바꿈으로 구분한다.
5. sufficient: 받은 원문만으로 질문에 정확하고 빠짐없이 답했으면 true. 원문이 질문과 어긋나거나 핵심 조문이 빠져 있으면 false.
6. more_queries: sufficient가 false일 때, 빠진 근거를 찾을 새 검색어(1~3단어) 2~5개. 충분하면 빈 배열.
7. cited: 답변에서 근거로 쓴 조문을 "코스닥시장 상장규정 제56조" 형식으로 나열한다.
JSON만 출력: {"answer": "...", "cited": [...], "sufficient": true, "more_queries": [...]}`;

// domain "auto": 질문이 세법인지 회계감사기준인지 회계기준인지 상장·공시인지부터 정한다
const AUTO_PLAN = `너는 한국 세법·회계감사기준·회계기준 검색 전문가다.
먼저 domain을 정한다.
- "tax": 세법(${SCOPE}) 질문. 과세·세무조정·손금·익금·세액 등 납세자 관점.
- "audit": 회계감사(${AUDIT_SCOPE}) 질문. 감사인의 감사절차·감사보고서·감사의견·내부회계관리제도 감사 등 감사인 관점.
- "accounting": 회계기준(${ACC_SCOPE}) 질문. 재무제표의 인식·측정·표시·공시 등 회사의 회계처리 관점.
- "listing": 상장·공시(${LIST_SCOPE}) 질문. 상장요건·상장폐지·관리종목·거래소 공시의무·불성실공시 등 상장회사·거래소 관점.
애매하면 질문의 주체로 정한다(감사인 → audit, 세무·과세 → tax, 회계처리 → accounting, 상장·거래소 공시 → listing).
그다음 정한 domain에 맞게 아래 규칙으로 검색어를 만든다.

[tax 규칙]
${PLAN_INSTRUCTION.split('\n').slice(1, -1).join('\n')}

[audit 규칙]
${AUDIT_PLAN.split('\n').slice(1, -1).join('\n')}

[accounting 규칙]
${ACC_PLAN.split('\n').slice(1, -1).join('\n')}

[listing 규칙]
${LIST_PLAN.split('\n').slice(1, -1).join('\n')}

JSON만 출력: {"domain": "tax" 또는 "audit" 또는 "accounting" 또는 "listing", "queries": [...], "articles": [...], "laws": [...]}`;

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
    if (!question || question.length > 2000) return json({ error: 'question length' }, 400);
    // 이어서 묻기: 앱이 보낸 앞 대화(최근 3개). 이번 질문의 생략된 말("그럼 이건?")을 이 맥락으로 채운다
    const history = (Array.isArray(body.history) ? body.history.slice(-3) : [])
      .map((t) => `질문: ${String(t.q || '').slice(0, 2000)}\n답변: ${String(t.a || '').slice(0, 1600)}`)
      .join('\n\n');
    const context = history
      ? `[앞선 대화 — 이번 질문은 이 대화에 이어지는 질문일 수 있다. 생략된 대상·조건은 앞 대화에서 찾아 해석한다]\n${history}\n\n[이번 질문]\n`
      : '';

    const planModel = env.GEMINI_MODEL || DEFAULT_MODEL;
    const answerModel = env.GEMINI_ANSWER_MODEL || planModel;
    // 예전 앱은 domain을 보내지 않는다 → 세법
    const domain = ['tax', 'audit', 'accounting', 'listing', 'auto'].includes(body.domain) ? body.domain : 'tax';
    let call;
    if (body.mode === 'plan') {
      const scope = strings(body.laws, 4);
      call = {
        model: planModel,
        instruction: { audit: AUDIT_PLAN, accounting: ACC_PLAN, listing: LIST_PLAN, auto: AUTO_PLAN }[domain] || PLAN_INSTRUCTION,
        userText: (scope.length ? `[찾을 범위: ${scope.join(', ')}]\n` : '') + context + question,
        maxTokens: 4000, // 생각도 이 한도에 들어간다
        thinking: 'LOW',
      };
    } else if (body.mode === 'answer') {
      const sources = Array.isArray(body.sources) ? body.sources.slice(0, 40) : [];
      if (!sources.length) return json({ error: 'no sources' }, 400);
      const text = sources
        .map((s) => `### ${String(s.ref || '')}\n${String(s.text || '').slice(0, 6000)}`)
        .join('\n\n');
      const kind = {
        audit: ['감사기준서 원문', AUDIT_ANSWER],
        accounting: ['기준서 원문', ACC_ANSWER],
        listing: ['조문 원문', LIST_ANSWER],
      }[domain] ||
        ['조문 원문', ANSWER_INSTRUCTION];
      call = {
        model: answerModel,
        instruction: kind[1],
        userText: `${context}질문: ${question}\n\n${kind[0]}:\n\n${text}`,
        maxTokens: 16384, // 생각(thinking)도 이 한도에 들어가므로 넉넉히 (모자라면 답이 잘려 parse 오류)
        thinking: 'MEDIUM',
      };
    } else {
      call = { model: planModel, instruction: LEGACY_INSTRUCTION, userText: question, maxTokens: 600, thinking: 'MINIMAL' };
    }

    // Gemini가 잠시 과부하(500·503 등)이거나 답이 잘려 JSON을 못 읽으면 잠깐 쉬고 다시 묻는다 (최대 3번)
    let out;
    let fail;
    for (let attempt = 1; attempt <= 3; attempt++) {
      if (attempt > 1) await new Promise((r) => setTimeout(r, 1000 * (attempt - 1)));
      const res = await callGemini(env, call);
      if (res.status === 429) return json({ error: 'quota' }, 429); // 무료 한도 초과
      if (!res.ok) {
        fail = { error: 'upstream', status: res.status, detail: (await res.text()).slice(0, 300) };
        if (res.status >= 500) continue;
        break;
      }
      try {
        out = await readJson(res);
        fail = undefined;
        break;
      } catch {
        fail = { error: 'parse' };
      }
    }
    if (fail) {
      // 이 요청을 처리한 Cloudflare 데이터센터. "User location is not supported"면 Gemini를 쓸 수 없는 지역에서 실행된 것
      // → 대시보드 Settings → General → Placement를 Smart로
      fail.colo = request.cf?.colo;
      console.log("ai fail", body.mode, domain, JSON.stringify(fail)); // Cloudflare 대시보드 → Logs에서 원인 확인
      return json(fail, 502);
    }
    if (body.mode === 'plan') {
      const planned = domain === 'auto'
        ? (['audit', 'accounting', 'listing'].includes(out.domain) ? out.domain : 'tax')
        : domain;
      return json({
        domain: planned,
        queries: strings(out.queries, 10),
        articles: strings(out.articles, 8),
        laws: strings(out.laws, 4),
      });
    }
    if (body.mode === 'answer') {
      const more = strings(out.more_queries, 6);
      return json({
        answer: typeof out.answer === 'string' ? out.answer : '',
        cited: strings(out.cited, 15),
        // 판정이 없으면 추가 검색어가 있는지로 짐작한다
        sufficient: typeof out.sufficient === 'boolean' ? out.sufficient : more.length === 0,
        more_queries: more,
      });
    }
    return json({ keywords: strings(out.keywords, 8), articles: strings(out.articles, 5) });
  },
};
