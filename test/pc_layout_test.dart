import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taxlaw_app/ai_search.dart';
import 'package:taxlaw_app/link_context.dart';
import 'package:taxlaw_app/linker.dart';
import 'package:taxlaw_app/main.dart';
import 'package:taxlaw_app/models.dart';
import 'package:taxlaw_app/reader.dart';
import 'package:taxlaw_app/repository.dart';
import 'package:flutter/gestures.dart';
import 'package:taxlaw_app/screens/article_list_screen.dart';
import 'package:taxlaw_app/screens/article_screen.dart';
import 'package:taxlaw_app/screens/export_screen.dart';
import 'package:taxlaw_app/screens/search_screen.dart';
import 'package:taxlaw_app/screens/wide_home_screen.dart';
import 'package:taxlaw_app/settings.dart';

/// PC·폴드 두 칸 화면과 폰 화면을 실제 세법 데이터로 그려 본다.
/// 스크린샷은 build/screenshots/ 에 저장된다 (커밋하지 않음).
/// 화면 확인용 PNG를 원하면: SHOTS=1 flutter test test/pc_layout_test.dart  (PowerShell: $env:SHOTS=1)
final _shots = Platform.environment['SHOTS'] == '1';

Future<void> _loadFonts() async {
  // 테스트 기본 글꼴은 네모 칸이라, 스크린샷용으로 맑은 고딕과 아이콘 글꼴을 넣는다
  final malgun = File(r'C:\Windows\Fonts\malgun.ttf');
  if (malgun.existsSync()) {
    final bytes = malgun.readAsBytesSync();
    for (final family in ['Roboto', 'Segoe UI', 'FlutterTest']) {
      await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  }
  final icons = File('build/unit_test_assets/fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) {
    await (FontLoader('MaterialIcons')
          ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync()))))
        .load();
  }
}

Future<void> _shot(WidgetTester tester, String name) async {
  if (!_shots) return;
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_rootKey));
    final image = await boundary.toImage();
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('build/screenshots/$name.png')..createSync(recursive: true);
    file.writeAsBytesSync(png!.buffer.asUint8List());
    // ignore: avoid_print
    print('saved ${file.absolute.path}');
  });
}

final _rootKey = GlobalKey();

Future<void> _pumpApp(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(RepaintBoundary(key: _rootKey, child: const TaxLawApp()));
  await tester.pumpAndSettle();
}

Future<void> _openLawList(WidgetTester tester) async {
  await tester.tap(find.text('세법'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('법인세법'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('법').first);
  // 조문 목록은 FutureBuilder로 읽는다
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Settings.instance.load();
    final catalog =
        Catalog.fromJson(jsonDecode(File('assets/data/catalog.json').readAsStringSync()));
    LawRepository.instance
        .initForTest(Directory.systemTemp.createTempSync('taxlaw_test'), catalog);
    for (final m in catalog.allDocs) {
      if (m.file.isNotEmpty) await LawRepository.instance.loadDoc(m.id);
    }
    await _loadFonts();
  });
  // 검색 색인 Future는 만든 테스트의 가짜 시간에 묶이므로 테스트마다 새로 만든다
  setUp(() => LawRepository.instance.resetSearchIndexForTest());

  testWidgets('넓은 PC 창: 목록과 본문을 두 칸으로, 인용은 오른쪽 칸에서 연다', (tester) async {
    await _pumpApp(tester, const Size(1400, 900));
    expect(find.byType(WideHomeScreen), findsOneWidget);
    expect(find.text('왼쪽 목록에서 조문을 고르세요.'), findsOneWidget);
    await _shot(tester, 'pc_1_home');

    await _openLawList(tester);
    final item = find.textContaining('대손금의 손금불산입');
    await tester.scrollUntilVisible(item, 300, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    await tester.tap(item);
    await tester.pumpAndSettle();

    // 새 화면으로 넘어가지 않고 오른쪽 칸에 열린다
    expect(find.byType(ArticleScreen), findsNothing);
    expect(find.text('제19조의2(대손금의 손금불산입)'), findsOneWidget);
    final reader = ReaderScope.maybeOf(tester.element(find.byType(ReaderPane)))!;
    expect(reader.current!.article.label, '제19조의2');
    expect(reader.canBack, isFalse);
    await _shot(tester, 'pc_2_article');

    // 본문 속 인용 "제28조…"를 누르면 오른쪽 칸만 바뀌고 뒤로 가기가 생긴다
    await tester.tapOnText(find.textRange.ofSubstring('제28조제1항제4호나목'));
    await tester.pumpAndSettle();
    expect(find.byType(ArticleScreen), findsNothing);
    expect(reader.current!.article.label, '제28조');
    expect(reader.current!.highlight?.para, 1);
    expect(reader.canBack, isTrue);
    await _shot(tester, 'pc_3_link');

    await tester.tap(find.byTooltip('뒤로'));
    await tester.pumpAndSettle();
    expect(reader.current!.article.label, '제19조의2');
    expect(reader.canForward, isTrue);

    await tester.tap(find.byTooltip('앞으로'));
    await tester.pumpAndSettle();
    expect(reader.current!.article.label, '제28조');

    await tester.tap(find.byTooltip('다음 조'));
    await tester.pumpAndSettle();
    expect(reader.current!.article.label, isNot('제28조'));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('폰 화면은 그대로: 조문을 누르면 새 화면으로', (tester) async {
    await _pumpApp(tester, const Size(400, 850));
    expect(find.byType(WideHomeScreen), findsNothing);
    await _shot(tester, 'phone_1_home');

    await _openLawList(tester);
    final item = find.textContaining('대손금의 손금불산입');
    await tester.scrollUntilVisible(item, 300, scrollable: find.byType(Scrollable).last);
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(find.byType(ArticleScreen), findsOneWidget);
    await _shot(tester, 'phone_2_article');
  });

  test('두 칸 조건: 폴드 펼친 화면만, 일반 폰은 가로로 돌려도 한 칸', () {
    // 테스트 기본 플랫폼은 안드로이드
    expect(useWideLayout(const Size(716, 833)), isTrue); // 폴드 안쪽 세로
    expect(useWideLayout(const Size(833, 716)), isTrue); // 폴드 안쪽 가로
    expect(useWideLayout(const Size(400, 850)), isFalse); // 일반 폰·폴드 바깥 화면
    expect(useWideLayout(const Size(900, 400)), isFalse); // 일반 폰 가로
  });

  testWidgets('펼친 폴드: 두 칸, 밀어서 다음 조, 뒤로 버튼, 접으면 읽던 조문 유지', (tester) async {
    await _pumpApp(tester, const Size(716, 833));
    expect(find.byType(WideHomeScreen), findsOneWidget);

    await _openLawList(tester);
    final item = find.textContaining('대손금의 손금불산입');
    await tester.scrollUntilVisible(item, 300, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(find.byType(ArticleScreen), findsNothing);
    final reader = ReaderScope.maybeOf(tester.element(find.byType(ReaderPane)))!;
    expect(reader.current!.article.label, '제19조의2');
    await _shot(tester, 'fold_1_article');

    await tester.tapOnText(find.textRange.ofSubstring('제28조제1항제4호나목'));
    await tester.pumpAndSettle();
    expect(reader.current!.article.label, '제28조');
    await _shot(tester, 'fold_2_link');

    // 안드로이드 뒤로 버튼: 오른쪽 칸 기록부터 되돌린다
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(reader.current!.article.label, '제19조의2');

    // 왼쪽으로 밀면 다음 조
    // 실제 안드로이드처럼 기기 터치 감도를 준다 (없으면 본문 선택이 가로 드래그를 가져간다)
    tester.view.gestureSettings = const ui.GestureSettings(physicalTouchSlop: 8);
    await tester.pump();
    await tester.fling(find.byType(ReaderPane), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    expect(reader.current!.article.label, '제20조');

    // 기록이 없으면 왼쪽 목록이 한 단계 올라간다
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('시행령'), findsOneWidget); // 법 / 시행령 / 시행규칙 고르는 화면

    // 접으면 읽던 조문이 한 칸 화면으로 열린다
    tester.view.physicalSize = const Size(400, 850);
    await tester.pumpAndSettle();
    expect(find.byType(WideHomeScreen), findsNothing);
    expect(find.byType(ArticleScreen), findsOneWidget);
    expect(find.text('제20조'), findsWidgets);
  });

  Future<void> search(WidgetTester tester, String q) async {
    await tester.enterText(find.byType(TextField), q);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
  }

  testWidgets('펼친 폴드: 검색 결과는 왼쪽, 조문은 오른쪽. 다른 법령 인용을 누르면 왼쪽 목록도 따라간다',
      (tester) async {
    await _pumpApp(tester, const Size(716, 833));
    await tester.tap(find.text('조문 검색 · AI 검색'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsOneWidget);
    expect(find.byType(WideHomeScreen), findsOneWidget); // 전체 화면이 아니라 왼쪽 칸

    await search(tester, '대손충당금');
    final hit = find.textContaining('법인세법 시행령 제61조');
    await tester.scrollUntilVisible(hit, 300, scrollable: find.byType(Scrollable).last);
    await tester.tap(hit.first);
    await tester.pumpAndSettle();
    expect(find.byType(ArticleScreen), findsNothing);
    expect(find.byType(SearchScreen), findsOneWidget); // 검색 결과는 그대로
    final reader = ReaderScope.maybeOf(tester.element(find.byType(ReaderPane)))!;
    expect(reader.current!.doc.name, '법인세법 시행령');
    expect(reader.current!.article.label, '제61조');
    await _shot(tester, 'fold_3_search');

    // 오른쪽 본문의 "법 제34조제1항" → 법인세법 제34조. 왼쪽은 법인세법 조문 목록으로 바뀌고 제34조가 보인다
    final link = find.textRange.ofSubstring('법 제34조제1항');
    await tester.ensureVisible(find.descendant(
        of: find.byType(ReaderPane), matching: find.textContaining('법 제34조제1항')).first);
    await tester.pumpAndSettle();
    await tester.tapOnText(link.first);
    await tester.pumpAndSettle();
    expect(reader.current!.doc.name, '법인세법');
    expect(reader.current!.article.label, '제34조');
    expect(find.byType(SearchScreen), findsNothing);
    expect(find.byType(ArticleListScreen), findsOneWidget);
    final selected = find.byWidgetPredicate((w) => w is ListTile && w.selected);
    expect(selected, findsOneWidget);
    expect(selected.hitTestable(), findsOneWidget); // 목록에서 화면 안에 보인다
    await _shot(tester, 'fold_4_follow');

    // 뒤로 → 오른쪽은 시행령 제61조, 왼쪽 목록도 시행령으로
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(reader.current!.article.label, '제61조');
    expect(find.text('법인세법 시행령'), findsWidgets);
    expect(selected.hitTestable(), findsOneWidget);
  });

  testWidgets('PC 단축키: Ctrl+F·Esc, Alt+←/→, Ctrl+= / - / 0, Ctrl+휠', (tester) async {
    await _pumpApp(tester, const Size(1400, 900));
    final settings = Settings.instance;
    await settings.resetFontSize();

    // Ctrl+F: 왼쪽 칸에 검색
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsOneWidget);
    await search(tester, '대손금');
    await tester.tap(find.textContaining('법인세법 제19조의2').first);
    await tester.pumpAndSettle();
    final reader = ReaderScope.maybeOf(tester.element(find.byType(ReaderPane)))!;
    expect(reader.current!.article.label, '제19조의2');
    await _shot(tester, 'pc_4_search');

    // 인용 → Alt+← / Alt+→
    await tester.tapOnText(find.textRange.ofSubstring('제28조제1항제4호나목'));
    await tester.pumpAndSettle();
    expect(reader.current!.article.label, '제28조');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(reader.current!.article.label, '제19조의2');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();
    expect(reader.current!.article.label, '제28조');

    // Ctrl+F를 다시 누르면 쌓인 목록을 걷고 검색 화면으로, Esc로 닫기
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsOneWidget);
    expect(find.byType(ArticleListScreen), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsNothing);

    // 글자 크기
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    expect(settings.fontSize.value, 18);
    await tester.sendKeyEvent(LogicalKeyboardKey.minus);
    expect(settings.fontSize.value, 17);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
    expect(settings.fontSize.value, Settings.defaultFontSize);

    // Ctrl+휠 위로 → 글자 크게, 본문은 스크롤되지 않는다
    final body = find.descendant(of: find.byType(ReaderPane), matching: find.byType(Scrollable));
    final before = tester.state<ScrollableState>(body).position.pixels;
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    final at = tester.getCenter(find.byType(ReaderPane));
    await tester.sendEventToBinding(mouse.hover(at));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -100)));
    await tester.pumpAndSettle();
    expect(settings.fontSize.value, Settings.defaultFontSize + 1);
    expect(tester.state<ScrollableState>(body).position.pixels, before);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settings.resetFontSize();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  Future<void> openStandard(WidgetTester tester, String name) async {
    await tester.tap(find.text('회계감사기준'));
    await tester.pumpAndSettle();
    final item = find.text(name);
    await tester.scrollUntilVisible(item, 300, scrollable: find.byType(Scrollable).last);
    await tester.tap(item);
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
  }

  testWidgets('회계감사기준(폰): 기준서 목록 → 소제목 목록 → 본문, 문단 인용으로 이동', (tester) async {
    await _pumpApp(tester, const Size(400, 850));
    expect(find.text('회계감사기준'), findsOneWidget);
    await tester.tap(find.text('회계감사기준'));
    await tester.pumpAndSettle();
    await _shot(tester, 'ksa_1_standards');
    expect(find.text('감사기준서 200'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await openStandard(tester, '감사기준서 200');
    expect(find.textContaining('출처: 한국공인회계사회'), findsOneWidget);
    await _shot(tester, 'ksa_2_sections');

    final item = find.text('전문가적 의구심').first;
    await tester.scrollUntilVisible(item, 300, scrollable: find.byType(Scrollable).last);
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(find.byType(ArticleScreen), findsOneWidget);
    expect(find.text('전문가적 의구심 (문단 15)'), findsOneWidget);
    await _shot(tester, 'ksa_3_article');

    await tester.tapOnText(find.textRange.ofSubstring('A21'));
    await tester.pumpAndSettle();
    expect(find.byType(ArticleScreen, skipOffstage: false), findsNWidgets(2));
    expect(find.textContaining('A21. '), findsOneWidget);
    await _shot(tester, 'ksa_4_link');
  });

  testWidgets('회계감사기준(PC): 다른 기준서 인용을 누르면 왼쪽 목록도 그 기준서로', (tester) async {
    await _pumpApp(tester, const Size(1400, 900));
    await openStandard(tester, '감사기준서 200');
    final item = find.text('재무제표의 작성(문단 4 참조)');
    await tester.scrollUntilVisible(item, 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(item);
    await tester.pumpAndSettle();
    final reader = ReaderScope.maybeOf(tester.element(find.byType(ReaderPane)))!;
    expect(reader.current!.doc.name, '감사기준서 200');
    await _shot(tester, 'ksa_pc_1');
    await tester.ensureVisible(find.textContaining('감사기준서 210은'));
    await tester.pumpAndSettle();
    await tester.tapOnText(find.textRange.ofSubstring('감사기준서 210').first);
    await tester.pumpAndSettle();
    expect(reader.current!.doc.name, '감사기준서 210');
    expect(find.descendant(of: find.byType(ArticleListScreen), matching: find.text('감사기준서 210')),
        findsOneWidget); // 왼쪽 목록도 210으로
    await _shot(tester, 'ksa_pc_2');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  Future<void> settleLoad(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
  }

  testWidgets('회계기준(폰): 범위 4개 → K-IFRS 목록 → 제1116호 → 본문, 문단 인용으로 이동', (tester) async {
    await _pumpApp(tester, const Size(400, 850));
    final tile = find.text('회계기준');
    await tester.scrollUntilVisible(tile, 200, scrollable: find.byType(Scrollable).last);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.text('K-IFRS 개념체계'), findsOneWidget);
    expect(find.text('재무회계개념체계'), findsOneWidget);
    await _shot(tester, 'kasb_1_scopes');

    await tester.tap(find.text('K-IFRS'));
    await tester.pumpAndSettle();
    final std = find.text('K-IFRS 제1116호');
    await tester.scrollUntilVisible(std, 300, scrollable: find.byType(Scrollable).last);
    await _shot(tester, 'kasb_2_standards');
    await tester.tap(std);
    await settleLoad(tester);
    expect(find.textContaining('출처: 한국회계기준원'), findsOneWidget);
    await _shot(tester, 'kasb_3_sections');

    final sec = find.text('사용권자산의 최초 측정');
    await tester.scrollUntilVisible(sec, 300, scrollable: find.byType(Scrollable).last);
    await tester.tap(sec);
    await tester.pumpAndSettle();
    expect(find.byType(ArticleScreen), findsOneWidget);
    await _shot(tester, 'kasb_4_article');
  });

  testWidgets('회계기준(PC): 개념체계는 바로 목차, 일반기업회계기준 다른 장 인용으로 이동', (tester) async {
    await _pumpApp(tester, const Size(1400, 900));
    await tester.tap(find.text('회계기준'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('일반기업회계기준'));
    await tester.pumpAndSettle();
    final ch = find.text('일반기업회계기준 제13장');
    await tester.scrollUntilVisible(ch, 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(ch);
    await settleLoad(tester);
    await tester.tap(find.text('적용범위').first);
    await tester.pumpAndSettle();
    final reader = ReaderScope.maybeOf(tester.element(find.byType(ReaderPane)))!;
    expect(reader.current!.doc.name, '일반기업회계기준 제13장');
    await _shot(tester, 'kasb_pc_1');
    await tester.tapOnText(find.textRange.ofSubstring('제27장').first);
    await tester.pumpAndSettle();
    expect(reader.current!.doc.name, '일반기업회계기준 제27장');
    await _shot(tester, 'kasb_pc_2');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('유가증권시장(폰): 상장규정·공시규정·자본시장법 → 시행세칙 → 조문, 규정 인용으로 이동', (tester) async {
    await _pumpApp(tester, const Size(400, 850));
    final tile = find.text('유가증권시장');
    await tester.scrollUntilVisible(tile, 200, scrollable: find.byType(Scrollable).last);
    expect(find.text('상장규정 · 공시규정 · 자본시장과 금융투자업에 관한 법률'), findsNWidgets(2)); // 두 시장
    await _shot(tester, 'krx_0_home');
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.text('유가증권시장 공시규정'), findsOneWidget);
    expect(find.text('자본시장과 금융투자업에 관한 법률'), findsOneWidget);
    await _shot(tester, 'krx_1_set');

    await tester.tap(find.text('유가증권시장 상장규정'));
    await tester.pumpAndSettle();
    expect(find.text('규정'), findsOneWidget);
    await _shot(tester, 'krx_2_kinds');
    await tester.tap(find.text('시행세칙'));
    await settleLoad(tester);
    final art = find.textContaining('명목회사의 기준');
    await tester.scrollUntilVisible(art, 300, scrollable: find.byType(Scrollable).last);
    await _shot(tester, 'krx_3_list');
    await tester.tap(art);
    await tester.pumpAndSettle();
    expect(find.byType(ArticleScreen), findsOneWidget);
    await _shot(tester, 'krx_4_article');

    await tester.tapOnText(find.textRange.ofSubstring('제2조제1항제19호').first);
    await settleLoad(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('제2조(정의)'), findsWidgets);
    expect(find.text('유가증권시장 상장규정'), findsWidgets);
    await _shot(tester, 'krx_5_link');
  });

  Future<void> openSearch(WidgetTester tester) async {
    await tester.tap(find.text('조문 검색 · AI 검색'));
    await tester.pumpAndSettle();
  }

  /// 첫 줄(묶음)에서 [name]이 보일 때까지 오른쪽 화살표를 누르고 누른다
  Future<void> pickGroup(WidgetTester tester, String name) async {
    final bar = find.byKey(const ValueKey('groupChips'));
    final chip = find.descendant(of: bar, matching: find.text(name));
    for (var i = 0; i < 10 && chip.evaluate().isEmpty; i++) {
      await tester.tap(find.descendant(of: bar, matching: find.byTooltip('뒤 범위')));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();
  }

  bool chipSelected(WidgetTester tester, String label) =>
      tester.widget<ChoiceChip>(find.ancestor(of: find.text(label), matching: find.byType(ChoiceChip))).selected;

  testWidgets('검색 범위 두 단계: 묶음(세법) → 그 안의 법령(법인세법)', (tester) async {
    await _pumpApp(tester, const Size(1400, 900));
    await openSearch(tester);
    // 처음: 묶음 한 줄만, "전체"가 골라져 있다
    expect(find.byKey(const ValueKey('groupChips')), findsOneWidget);
    expect(find.text('세법 전체'), findsNothing);
    expect(chipSelected(tester, '전체'), isTrue);
    await _shot(tester, 'scope_1_groups');

    await pickGroup(tester, '세법');
    expect(chipSelected(tester, '세법 전체'), isTrue);
    expect(find.text('국세기본법'), findsOneWidget);
    await tester.tap(find.text('법인세법'));
    await tester.pumpAndSettle();
    expect(chipSelected(tester, '법인세법'), isTrue);
    expect(chipSelected(tester, '세법'), isTrue);
    await _shot(tester, 'scope_2_tax');

    // 법령이 하나뿐인 묶음은 둘째 줄 없이 바로
    await pickGroup(tester, '회계감사기준');
    expect(chipSelected(tester, '회계감사기준'), isTrue);
    expect(find.textContaining('회계감사기준 전체'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('코스닥시장(PC): 세트 전체를 검색 범위로, 화살표·휠로 좌우 이동', (tester) async {
    await _pumpApp(tester, const Size(1400, 900));
    await openSearch(tester);
    final bar = find.byKey(const ValueKey('groupChips'));
    double offset() => tester.state<ScrollableState>(find.descendant(of: bar, matching: find.byType(Scrollable))).position.pixels;
    // 처음에는 왼쪽 끝: 오른쪽 화살표만
    expect(find.descendant(of: bar, matching: find.byTooltip('앞 범위')), findsNothing);
    final before = offset();
    await tester.sendEventToBinding(PointerScrollEvent(position: tester.getCenter(bar), scrollDelta: const Offset(0, 60)));
    await tester.pump();
    expect(offset(), greaterThan(before)); // 마우스 휠(세로)로 가로 이동

    await pickGroup(tester, '코스닥시장');
    expect(chipSelected(tester, '코스닥시장 전체'), isTrue);
    expect(find.text('상장규정'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '상장폐지');
    await tester.pump(const Duration(milliseconds: 400));
    await settleLoad(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('코스닥시장 상장규정'), findsWidgets);
    expect(find.textContaining('유가증권시장 상장규정'), findsNothing);
    await _shot(tester, 'krx_pc_search');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));


  testWidgets('PC: Claude 프로젝트용 내보내기 화면 (폰에는 버튼이 없다)', (tester) async {
    await _pumpApp(tester, const Size(1400, 900));
    await tester.tap(find.byTooltip('Claude 프로젝트용 내보내기'));
    await settleLoad(tester);
    await tester.pumpAndSettle();
    expect(find.text('Claude 프로젝트용 내보내기'), findsOneWidget);
    await tester.tap(find.text('법인세법'));
    await tester.tap(find.text('K-IFRS'));
    await tester.pumpAndSettle();
    await _shot(tester, 'export_pc');
    final btn = find.textContaining('내보내기 (2개 범위');
    await tester.scrollUntilVisible(btn, 300,
        scrollable: find.descendant(of: find.byType(ExportScreen), matching: find.byType(Scrollable)).first);
    expect(btn, findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('AI 대화(PC): 아래 질문 칸, Enter 보내기·Shift+Enter 줄바꿈, 이어서 묻기', (tester) async {
    final bodies = <Map<String, dynamic>>[];
    aiPostOverride = (body, _) async {
      bodies.add(body);
      if (body['mode'] == 'plan') return {'domain': 'tax', 'queries': ['대손금'], 'articles': ['법인세법 제19조의2']};
      final follow = body['history'] != null;
      return {
        'answer': follow
            ? '대손금을 손금에 넣으려면 대손사유가 있어야 합니다.\n「법인세법」 제19조의2제1항'
            : '대손금은 일정한 요건을 갖추면 손금에 산입합니다.\n「법인세법」 제19조의2제1항\n\n'
                '- 채무자의 파산 등으로 회수할 수 없는 채권이 대상입니다.\n  「법인세법 시행령」 제19조의2제1항',
        'cited': ['법인세법 제19조의2'],
        'sufficient': true,
        'more_queries': [],
      };
    };
    addTearDown(() => aiPostOverride = null);
    await _pumpApp(tester, const Size(1400, 900));
    await openSearch(tester);
    await tester.tap(find.text('AI 질문'));
    await tester.pumpAndSettle();
    expect(find.text('AI 질문'), findsWidgets);
    final input = find.byKey(const ValueKey('aiInput'));
    expect(input, findsOneWidget);
    // 질문 칸은 화면 아래쪽
    expect(tester.getRect(input).top, greaterThan(700));
    await _shot(tester, 'chat_0_empty');

    await tester.tap(input);
    await tester.enterText(input, '대손금은 언제 손금이 돼?');
    // Shift+Enter: 보내지 않고 줄을 바꾼다
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(bodies, isEmpty);
    // Enter: 보낸다
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settleLoad(tester);
    await tester.pumpAndSettle();
    expect(bodies.first['q'], '대손금은 언제 손금이 돼?');
    expect(find.text('대손금은 언제 손금이 돼?'), findsOneWidget); // 질문 말풍선
    expect(find.textContaining('일정한 요건을 갖추면', findRichText: true), findsOneWidget);
    expect(find.text('이어서 질문하기'), findsOneWidget);
    await _shot(tester, 'chat_1_answer');

    // 이어서 묻기: 앞 대화가 함께 간다
    await tester.enterText(input, '그럼 요건은?');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settleLoad(tester);
    await tester.pumpAndSettle();
    final plan2 = bodies.where((b) => b['mode'] == 'plan').last;
    expect((plan2['history'] as List).single['q'], '대손금은 언제 손금이 돼?');
    expect(find.textContaining('대손사유가 있어야', findRichText: true), findsOneWidget);
    await _shot(tester, 'chat_2_follow');

    // 새 대화
    await tester.tap(find.byTooltip('새 대화'));
    await tester.pumpAndSettle();
    expect(find.text('그럼 요건은?'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('AI 답변: 근거 줄은 본문 아래 작게, 눌러서 이동', (tester) async {
    tester.view.physicalSize = const Size(400, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const answer = '부가가치세법에서 재화는 재산 가치가 있는 물건과 권리를 말합니다.\n'
        '「부가가치세법」 제2조제1호\n\n'
        '- 물건은 상품, 제품, 원료, 기계, 건물 등 모든 유체물과 전기, 가스 등 관리할 수 있는 자연력을 말합니다.\n'
        '  「부가가치세법 시행령」 제2조제1항\n\n'
        '- 권리는 광업권, 특허권, 저작권 등 물건 외에 재산적 가치가 있는 모든 것을 말합니다.\n'
        '  「부가가치세법 시행령」 제2조제2항';
    final catalog = LawRepository.instance.catalog;
    await tester.pumpWidget(RepaintBoundary(
      key: _rootKey,
      child: MaterialApp(
        theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2B4C7E))),
        home: Scaffold(
          body: Builder(builder: (context) {
            final scheme = Theme.of(context).colorScheme;
            return ListView(children: [
              Card(
                margin: const EdgeInsets.all(12),
                color: scheme.surface,
                elevation: 0,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12), side: BorderSide(color: scheme.outlineVariant)),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: answerLines(
                        answer, catalogLinkContext(catalog, docId: answerDocId, kind: ''), scheme),
                  ),
                ),
              ),
            ]);
          }),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(isCitationLine('  「부가가치세법 시행령」 제2조제1항'), isTrue);
    expect(isCitationLine('「부가가치세법」 제2조에 따라 과세합니다.'), isFalse);
    expect(isCitationLine('K-IFRS 제1116호 문단 23'), isTrue);
    expect(find.textContaining('제2조제1호', findRichText: true), findsOneWidget);
    await _shot(tester, 'ai_answer_lines');
  });

  testWidgets('폰에는 내보내기 버튼이 없다', (tester) async {
    await _pumpApp(tester, const Size(400, 850));
    expect(find.byTooltip('Claude 프로젝트용 내보내기'), findsNothing);
  });
}
