// WHAT: QR-Code als Bild (PLAN D42).
// WHY: schwarz auf weiß mit Rand: Kameras lesen hellen Rand und hohen Kontrast am sichersten, auch im dunklen Design.

import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';
import 'package:simpleshare/ui/theme.dart';

class QrView extends StatelessWidget {
  const QrView({required this.data, this.size = 220, super.key});

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    final QrImage image = QrImage(QrCode(payload: QrPayload.fromString(data)));
    return Semantics(
      label: data,
      child: Container(
        color: AppColors.qrLight,
        padding: const EdgeInsets.all(Gap.m),
        child: SizedBox.square(
          dimension: size,
          child: CustomPaint(painter: _QrPainter(image)),
        ),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.image);

  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    final int n = image.moduleCount;
    final double cell = size.width / n;
    final Paint dark = Paint()..color = AppColors.qrDark;
    for (final int row in Iterable<int>.generate(n)) {
      for (final int col in Iterable<int>.generate(n).where((int c) => image.isDark(row, c))) {
        // WHY etwas größer: sonst bleiben zwischen Nachbarzellen feine helle Linien (Rundung).
        canvas.drawRect(Rect.fromLTWH(col * cell, row * cell, cell + 0.5, cell + 0.5), dark);
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}
