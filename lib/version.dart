/// 앱 버전. pubspec.yaml의 version(1.1.0+2)과 같게 유지한다 (tool/release.ps1이 확인).
/// 앱 안 업데이트는 GitHub 릴리스 태그(v1.1.0+2)의 빌드 번호(+ 뒤)로 새 버전인지 판단한다.
const appVersion = '1.1.0';
const appBuild = 2;
