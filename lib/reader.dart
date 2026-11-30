import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:material_ui/material_ui.dart';

import 'linker.dart';
import 'models.dart';

/// PC에서 두 칸 화면을 쓸 최소 창 폭
const wideLayoutMinWidth = 900.0;

/// 폴드 안쪽 화면·태블릿에서 두 칸 화면을 쓸 최소 폭과 최소 짧은 변.
/// 짧은 변 조건이 있어서 일반 폰(폴드 바깥 화면 포함)을 가로로 돌려도 한 칸 그대로다.
const touchWideMinWidth = 600.0;
const touchWideMinShortestSide = 550.0;

bool get isDesktop => switch (defaultTargetPlatform) {
      TargetPlatform.windows || TargetPlatform.linux || TargetPlatform.macOS => true,
      _ => false,
    };

/// 두 칸 화면을 쓸지: PC는 넓은 창, 폰은 폴드를 펼쳤을 때(또는 태블릿).
bool useWideLayout(Size size) {
  if (isDesktop) return size.width >= wideLayoutMinWidth;
  return size.width >= touchWideMinWidth && size.shortestSide >= touchWideMinShortestSide;
}

/// 두 칸 화면에서 왼쪽 목록 칸의 폭
double listPaneWidth(double totalWidth) => totalWidth >= 1000 ? 360 : 300;

/// 오른쪽 칸에 보여 줄 조문 하나
class ReaderEntry {
  final LawDoc doc;
  final int index;
  final LinkTarget? highlight;
  const ReaderEntry(this.doc, this.index, [this.highlight]);

  Article get article => doc.articles[index];
}

/// 오른쪽 칸 조문이 무엇 때문에 바뀌었는지 (왼쪽 목록을 따라 움직일지 정할 때 쓴다)
enum ReaderSource {
  list, // 왼쪽 조문 목록을 눌렀다 → 목록은 그대로
  search, // 왼쪽 검색 결과·AI 답변을 눌렀다 → 검색 화면 유지
  link, // 오른쪽 본문 속 인용을 눌렀다 → 왼쪽 목록도 그 법령·조문으로
  history, // 뒤로/앞으로
  step, // 앞뒤 조로 넘김
}

/// 오른쪽 칸의 현재 조문과 뒤로/앞으로 이동 기록
class ReaderController extends ChangeNotifier {
  final _history = <ReaderEntry>[];
  int _pos = -1;

  /// 마지막 변경의 원인
  ReaderSource lastSource = ReaderSource.list;

  /// PC 단축키(Ctrl+F)로 왼쪽 칸 검색창에 커서를 두기 위한 것
  final searchFocus = FocusNode(debugLabel: 'search');

  ReaderEntry? get current => _pos < 0 ? null : _history[_pos];
  bool get canBack => _pos > 0;
  bool get canForward => _pos < _history.length - 1;

  void _changed(ReaderSource source) {
    lastSource = source;
    notifyListeners();
  }

  /// 새 조문을 연다. 앞으로 가기 기록은 지워진다.
  void open(LawDoc doc, int index,
      {LinkTarget? highlight, ReaderSource source = ReaderSource.list}) {
    final cur = current;
    if (cur != null && cur.doc.id == doc.id && cur.index == index && highlight == null) return;
    _history.removeRange(_pos + 1, _history.length);
    _history.add(ReaderEntry(doc, index, highlight));
    _pos = _history.length - 1;
    _changed(source);
  }

  /// 같은 법령 안에서 앞뒤 조로 넘길 때: 기록을 새로 쌓지 않고 현재 항목을 바꾼다.
  void step(int delta) {
    final cur = current;
    if (cur == null) return;
    final i = cur.index + delta;
    if (i < 0 || i >= cur.doc.articles.length) return;
    _history[_pos] = ReaderEntry(cur.doc, i);
    _changed(ReaderSource.step);
  }

  void back() {
    if (!canBack) return;
    _pos--;
    _changed(ReaderSource.history);
  }

  void forward() {
    if (!canForward) return;
    _pos++;
    _changed(ReaderSource.history);
  }

  @override
  void dispose() {
    searchFocus.dispose();
    super.dispose();
  }
}

/// 왼쪽 칸 Navigator의 화면 이름 (지금 맨 위 화면이 무엇인지 알기 위해)
const searchRouteName = 'search';
const listRouteName = 'list'; // arguments: 법령 id

/// 왼쪽 칸에 쌓인 화면들을 기억한다
class TopRouteObserver extends NavigatorObserver {
  final stack = <Route<dynamic>>[];
  Route<dynamic>? get top => stack.isEmpty ? null : stack.last;
  bool has(String name) => stack.any((r) => r.settings.name == name);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => stack.add(route);
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => stack.remove(route);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => stack.remove(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final i = stack.indexOf(oldRoute!);
    if (i >= 0 && newRoute != null) stack[i] = newRoute;
  }
}

/// Ctrl을 누른 채 휠을 돌리면 스크롤하지 않는다 (PC에서 Ctrl+휠은 글자 크기)
class CtrlWheelPhysics extends ScrollPhysics {
  const CtrlWheelPhysics({super.parent});

  @override
  CtrlWheelPhysics applyTo(ScrollPhysics? ancestor) =>
      CtrlWheelPhysics(parent: buildParent(ancestor));

  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) =>
      !HardwareKeyboard.instance.isControlPressed && super.shouldAcceptUserOffset(position);
}

/// 두 칸 화면 안에서 [ReaderController]를 찾게 해 준다. 폰 화면에서는 없다(null).
class ReaderScope extends InheritedNotifier<ReaderController> {
  const ReaderScope({super.key, required ReaderController controller, required super.child})
      : super(notifier: controller);

  /// 다시 그리기 없이 컨트롤러만 찾는다 (버튼 누를 때 등)
  static ReaderController? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ReaderScope>()?.notifier;

  /// 컨트롤러가 바뀔 때마다 다시 그린다 (선택 표시 등)
  static ReaderController? watch(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ReaderScope>()?.notifier;
}

/// 오른쪽 칸(본문) 안인지 표시한다. 인용 링크가 어느 칸에서 눌렸는지 구분할 때 쓴다.
class InReaderPane extends InheritedWidget {
  const InReaderPane({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<InReaderPane>() != null;

  @override
  bool updateShouldNotify(InReaderPane oldWidget) => false;
}
