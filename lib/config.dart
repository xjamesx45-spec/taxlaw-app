/// 최신 법령 데이터를 받아올 주소 (GitHub 저장소의 assets/data 폴더).
/// 비어 있으면 앱에 들어 있는 데이터만 사용한다.
const String remoteDataBaseUrl =
    'https://raw.githubusercontent.com/xjamesx45-spec/taxlaw-app/main/assets/data';

/// AI 검색 중계 서버 주소 (server/ai-search-worker.js 를 Cloudflare Workers에 올린 주소).
/// 비어 있으면 AI 검색은 "설정되지 않음" 알림만 띄운다.
const String aiSearchUrl = '';

/// 중계 서버가 이 앱의 요청만 받도록 하는 값 (서버의 APP_TOKEN과 같아야 함).
/// 앱 안에 들어가므로 비밀번호 수준의 보안은 아니며, 무분별한 호출을 막는 용도다.
const String aiSearchToken = '';
