import 'package:material_ui/material_ui.dart';

import '../../data/supporter/supporter_models.dart';

/// Vector-crisp `e305` slime mascot logo badge rendered in any of the 6
/// Catppuccin Mocha [AppIconOption] colorways.
class AppLogoBadge extends StatelessWidget {
  const AppLogoBadge({
    super.key,
    required this.option,
    this.size = 44,
    this.showLockOverlay = false,
  });

  final AppIconOption option;
  final double size;
  final bool showLockOverlay;

  @override
  Widget build(BuildContext context) {
    final info = AppIconOptions.byOption(option);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: info.backgroundColor,
              borderRadius: BorderRadius.circular(size * 0.26),
              border: Border.all(
                color: info.foregroundColor.withValues(alpha: 0.35),
                width: 1.5,
              ),
            ),
            child: CustomPaint(
              painter: _SlimeLogoPainter(
                bodyColor: info.foregroundColor,
                eyeColor: info.accentColor,
              ),
            ),
          ),
          if (showLockOverlay)
            Positioned(
              right: 2,
              bottom: 2,
              child: Container(
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.72),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.lock_rounded,
                  size: 12,
                  color: Colors.white,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SlimeLogoPainter extends CustomPainter {
  const _SlimeLogoPainter({
    required this.bodyColor,
    required this.eyeColor,
  });

  final Color bodyColor;
  final Color eyeColor;

  @override
  void paint(Canvas canvas, Size size) {
    // Scale the exact 512×512 slime mascot SVG into the badge with comfortable
    // inset padding (~76% width, optically centered).
    final scale = (size.shortestSide * 0.76) / 374.0;
    final dx = (size.width / 2) - (256.0 * scale);
    final dy = (size.height / 2) - (277.5 * scale);

    canvas.save();
    canvas.translate(dx, dy);
    canvas.scale(scale, scale);

    final bodyPath = Path()
      ..moveTo(256, 112)
      ..cubicTo(365, 112, 443, 205, 443, 318)
      ..cubicTo(443, 405, 382, 443, 256, 443)
      ..cubicTo(130, 443, 69, 405, 69, 318)
      ..cubicTo(69, 205, 147, 112, 256, 112)
      ..close();

    final bodyPaint = Paint()
      ..color = bodyColor
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawPath(bodyPath, bodyPaint);

    final eyePaint = Paint()
      ..color = eyeColor
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    canvas.drawOval(
      Rect.fromCenter(center: const Offset(196, 296), width: 38, height: 50),
      eyePaint,
    );
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(316, 296), width: 38, height: 50),
      eyePaint,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(_SlimeLogoPainter oldDelegate) =>
      oldDelegate.bodyColor != bodyColor || oldDelegate.eyeColor != eyeColor;
}
