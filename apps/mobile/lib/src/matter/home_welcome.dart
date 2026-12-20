import 'package:flutter/material.dart';

import '../design/manisa_localization.dart';
import '../design/manisa_theme.dart';

/// The first home has one entry point for both setup paths.
class HomeWelcome extends StatelessWidget {
  const HomeWelcome({required this.name, required this.onAdd, super.key});

  final String name;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topRight,
                  end: Alignment.bottomLeft,
                  colors: [ManisaColors.ink, ManisaColors.tealPressed],
                ),
              ),
              child: ExcludeSemantics(
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: SizedBox(
                      width: 290,
                      height: 194,
                      child: CustomPaint(
                        painter: _ConnectedHome(),
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Icon(
                              Icons.wifi_rounded,
                              size: 40,
                              color: ManisaColors.tealPressed,
                            ),
                            Positioned(
                              left: 14,
                              top: 45,
                              child: Icon(
                                Icons.lightbulb_outline_rounded,
                                size: 25,
                                color: Colors.white,
                              ),
                            ),
                            Positioned(
                              right: 14,
                              bottom: 45,
                              child: Icon(
                                Icons.thermostat_rounded,
                                size: 25,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      name,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const AppText(
                    'دستگاه‌های خانه را از همین‌جا کنترل کنید.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  Tooltip(
                    message: context.tr('افزودن'),
                    excludeFromSemantics: true,
                    child: FilledButton.icon(
                      key: const ValueKey('home-add'),
                      onPressed: onAdd,
                      icon: const Icon(Icons.add_rounded),
                      label: const AppText(
                        'افزودن دستگاه یا اتاق',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ConnectedHome extends CustomPainter {
  const _ConnectedHome();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final center = size.center(Offset.zero);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = const Color(0x2881D5CF);
    for (final radius in [70.0, 90.0, 110.0]) {
      canvas.drawCircle(center, radius, line);
    }
    line.color = const Color(0xFF81D5CF);
    for (final sign in [-1, 1]) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.scale(sign.toDouble(), sign.toDouble());
      canvas.drawCircle(const Offset(118.5, 39.5), 23, line);
      canvas.drawPath(
        Path()
          ..moveTo(28, 8)
          ..lineTo(58, 8)
          ..cubicTo(80, 8, 70, 39.5, 95, 39.5),
        line,
      );
      canvas.drawCircle(
        const Offset(58, 8),
        3,
        Paint()..color = ManisaColors.mint,
      );
      canvas.drawCircle(
        const Offset(54, -45),
        3,
        Paint()..color = const Color(0xFF81D5CF),
      );
      canvas.restore();
    }
    final house = Path()
      ..moveTo(101, 86)
      ..quadraticBezierTo(101, 80, 107, 75)
      ..lineTo(138, 50)
      ..quadraticBezierTo(145, 44, 152, 50)
      ..lineTo(183, 75)
      ..quadraticBezierTo(189, 80, 189, 86)
      ..lineTo(189, 129)
      ..quadraticBezierTo(189, 143, 175, 143)
      ..lineTo(115, 143)
      ..quadraticBezierTo(101, 143, 101, 129)
      ..close();
    canvas.drawPath(
      house,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [Colors.white, Color(0xFF81D5CF)],
        ).createShader(house.getBounds()),
    );
  }

  @override
  bool shouldRepaint(_ConnectedHome oldDelegate) => false;
}
