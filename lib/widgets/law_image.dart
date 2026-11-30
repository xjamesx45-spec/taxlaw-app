import 'package:material_ui/material_ui.dart';

import '../config.dart';

/// 조문 속 수식·표 그림. 앱에 들어 있는 그림을 먼저 쓰고, 없으면(개정으로 새로 생긴 그림)
/// 업데이트 서버 → 법제처 순서로 받아온다. 누르면 크게 볼 수 있다.
class LawImage extends StatelessWidget {
  final String seq;
  const LawImage(this.seq, {super.key});

  Widget _image({BoxFit fit = BoxFit.contain}) {
    Widget fromLaw() => Image.network(
          'https://www.law.go.kr/flDownload.do?flSeq=$seq',
          fit: fit,
          errorBuilder: (_, _, _) => const Padding(
            padding: EdgeInsets.all(8),
            child: Text('(그림을 불러올 수 없습니다)'),
          ),
        );
    Widget fromRemote() => remoteDataBaseUrl.isEmpty
        ? fromLaw()
        : Image.network('$remoteDataBaseUrl/img/$seq.img',
            fit: fit, errorBuilder: (_, _, _) => fromLaw());
    return Image.asset('assets/data/img/$seq.img',
        fit: fit, errorBuilder: (_, _, _) => fromRemote());
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: GestureDetector(
        onTap: () => showDialog<void>(
          context: context,
          builder: (ctx) => Dialog(
            insetPadding: const EdgeInsets.all(8),
            backgroundColor: Colors.white,
            child: GestureDetector(
              onTap: () => Navigator.of(ctx).pop(),
              child: InteractiveViewer(
                maxScale: 5,
                child: Padding(padding: const EdgeInsets.all(8), child: _image()),
              ),
            ),
          ),
        ),
        child: Container(
          // 그림 배경이 흰색이라 어두운 테마에서도 읽히도록 흰 바탕에 둔다
          color: Colors.white,
          padding: const EdgeInsets.all(6),
          child: LayoutBuilder(
            builder: (context, c) => ConstrainedBox(
              constraints: BoxConstraints(maxWidth: c.maxWidth),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: _image(fit: BoxFit.none),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
