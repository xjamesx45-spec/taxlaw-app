import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';

import 'linker.dart';
import 'models.dart';

/// PC 두 칸 화면을 쓸 최소 창 폭
const wideLayoutMinWidth = 900.0;

/// 넓은 창의 PC에서만 두 칸 화면을 쓴다. 폰·태블릿은 기존 화면 그대로.
bool useWideLayout(double width) {
  final desktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  return desktop && width >= wideLayoutMinWidth;
}

/// 오른쪽 칸에 보여 줄 조문 하나
class ReaderEntry {
  final LawDoc doc;
  final int index;
  final LinkTarget? highlight;
  const ReaderEntry(this.doc, this.index, [this.highlight]);

  Article get article => doc.articles[index];
}

/// 오른쪽 칸의 현재 조문과 뒤로/앞으로 이동 기록
class ReaderController extends ChangeNotifier {
  final _history = <ReaderEntry>[];
  int _pos = -1;

  ReaderEntry? get current => _pos < 0 ? null : _history[_pos];
  bool get canBack => _pos > 0;
  bool get canForward => _pos < _history.length - 1;

  /// 새 조문을 연다. 앞으로 가기 기록은 지워진다.
  void open(LawDoc doc, int index, {LinkTarget? highlight}) {
    final cur = current;
    if (cur != null && cur.doc.id == doc.id && cur.index == index && highlight == null) return;
    _history.removeRange(_pos + 1, _history.length);
    _history.add(ReaderEntry(doc, index, highlight));
    _pos = _history.length - 1;
    notifyListeners();
  }

  /// 같은 법령 안에서 앞뒤 조로 넘길 때: 기록을 새로 쌓지 않고 현재 항목을 바꾼다.
  void step(int delta) {
    final cur = current;
    if (cur == null) return;
    final i = cur.index + delta;
    if (i < 0 || i >= cur.doc.articles.length) return;
    _history[_pos] = ReaderEntry(cur.doc, i);
    notifyListeners();
  }

  void back() {
    if (!canBack) return;
    _pos--;
    notifyListeners();
  }

  void forward() {
    if (!canForward) return;
    _pos++;
    notifyListeners();
  }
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
