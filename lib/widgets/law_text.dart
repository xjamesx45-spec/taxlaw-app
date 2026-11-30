import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../linker.dart';
import '../navigation.dart';
import 'law_image.dart';

/// 인용은 눌러서 이동할 수 있는 링크로, 개정 표시는 작은 회색 글자로 보여준다.
class LawText extends StatefulWidget {
  final String text;
  final LinkContext linkContext;
  final TextStyle? style;

  const LawText(this.text, {super.key, required this.linkContext, this.style});

  @override
  State<LawText> createState() => _LawTextState();
}

class _LawTextState extends State<LawText> {
  final _recognizers = <TapGestureRecognizer>[];

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  static final _imgRe = RegExp(r'\n?\{\{img:(\d+)\}\}\n?');

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final text = widget.text;
    if (!text.contains('{{img:')) return _rich(context, text);

    // 수식 그림이 섞여 있으면 글 / 그림 / 글 … 순서로 세로로 쌓는다
    final children = <Widget>[];
    var pos = 0;
    for (final m in _imgRe.allMatches(text)) {
      if (m.start > pos) children.add(_rich(context, text.substring(pos, m.start)));
      children.add(LawImage(m.group(1)!));
      pos = m.end;
    }
    if (pos < text.length) children.add(_rich(context, text.substring(pos)));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
  }

  Widget _rich(BuildContext context, String text) {
    final scheme = Theme.of(context).colorScheme;
    final base = widget.style ?? DefaultTextStyle.of(context).style;
    final spans = <InlineSpan>[];
    for (final seg in linkify(text, widget.linkContext)) {
      switch (seg) {
        case LinkSeg(:final target) when target.docId == answerDocId:
          // AI 답변 속 "제1항"처럼 어느 법령인지 모르는 인용은 링크하지 않는다
          spans.add(TextSpan(text: seg.text));
        case LinkSeg(:final target):
          final r = TapGestureRecognizer()..onTap = () => openTarget(context, target);
          _recognizers.add(r);
          spans.add(TextSpan(
            text: seg.text,
            recognizer: r,
            style: TextStyle(
              color: scheme.primary,
              decoration: TextDecoration.underline,
              decorationColor: scheme.primary.withValues(alpha: 0.4),
            ),
          ));
        case NoteSeg():
          spans.add(TextSpan(
            text: seg.text,
            style: TextStyle(
              color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
              fontSize: (base.fontSize ?? 16) * 0.8,
            ),
          ));
        case PlainSeg():
          spans.add(TextSpan(text: seg.text));
      }
    }
    return Text.rich(TextSpan(style: base, children: spans));
  }
}
