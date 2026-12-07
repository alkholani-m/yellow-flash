import 'dart:math' as math;
import 'package:flutter/material.dart';

class ShurikenProgressBar extends StatefulWidget {
  final double progress; // 0.0 to 1.0
  final double speedMBps;
  final String fileName;

  const ShurikenProgressBar({
    super.key,
    required this.progress,
    required this.speedMBps,
    required this.fileName,
  });

  @override
  State<ShurikenProgressBar> createState() => _ShurikenProgressBarState();
}

class _ShurikenProgressBarState extends State<ShurikenProgressBar>
    with SingleTickerProviderStateMixin {
  late AnimationController _spinController;

  @override
  void initState() {
    super.initState();
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450), // دوران سريع جداً كالبرق
    )..repeat();
  }

  @override
  void dispose() {
    _spinController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final percent = (widget.progress * 100).toStringAsFixed(1);
    final speed = widget.speedMBps.toStringAsFixed(1);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF121216).withOpacity(0.92),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFFFFD600).withOpacity(0.6),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFFFD600).withOpacity(0.18),
            blurRadius: 18,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // اسم الملف والسرعة
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  widget.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFD600).withOpacity(0.15),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFFFD600)),
                ),
                child: Text(
                  '$speed MB/s',
                  style: const TextStyle(
                    color: Color(0xFFFFD600),
                    fontWeight: FontWeight.w900,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // مسار الشوريكين المتحرك
          LayoutBuilder(
            builder: (context, constraints) {
              const double shurikenSize = 36.0;
              final double maxTravel =
                  (constraints.maxWidth - shurikenSize).clamp(0.0, double.infinity);
              final double currentLeft = maxTravel * widget.progress.clamp(0.0, 1.0);

              return SizedBox(
                height: 44,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    // خلفية المسار
                    Container(
                      height: 8,
                      width: constraints.maxWidth,
                      decoration: BoxDecoration(
                        color: Colors.white12,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    // خط الطاقة الأصفر خلف الشوريكين
                    Container(
                      height: 8,
                      width: currentLeft + (shurikenSize / 2),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [
                            Color(0xFFFF9100),
                            Color(0xFFFFD600),
                            Color(0xFFFFFF8D),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(4),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFFFFD600).withOpacity(0.8),
                            blurRadius: 10,
                            spreadRadius: 1,
                          ),
                        ],
                      ),
                    ),
                    // الشوريكين الدوار المتحرك
                    Positioned(
                      left: currentLeft,
                      child: AnimatedBuilder(
                        animation: _spinController,
                        builder: (context, child) {
                          return Transform.rotate(
                            angle: _spinController.value * 2 * math.pi,
                            child: child,
                          );
                        },
                        child: CustomPaint(
                          size: const Size(shurikenSize, shurikenSize),
                          painter: _ShurikenPainter(),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '$percent %',
              style: const TextStyle(
                color: Color(0xFFFFD600),
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShurikenPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerRadius = size.width / 2;
    final innerRadius = size.width * 0.18;

    final bladePaint = Paint()
      ..shader = const RadialGradient(
        colors: [Color(0xFFFFFF8D), Color(0xFFFFD600), Color(0xFFFF8F00)],
      ).createShader(Rect.fromCircle(center: center, radius: outerRadius))
      ..style = PaintingStyle.fill;

    final glowPaint = Paint()
      ..color = const Color(0xFFFFD600).withOpacity(0.5)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);

    final path = Path();
    const int points = 4;
    for (int i = 0; i < points * 2; i++) {
      final radius = i.isEven ? outerRadius : innerRadius;
      final angle = (i * math.pi) / points;
      final x = center.dx + radius * math.cos(angle);
      final y = center.dy + radius * math.sin(angle);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();

    canvas.drawPath(path, glowPaint);
    canvas.drawPath(path, bladePaint);

    // ثقب الشوريكين الأوسط
    final holePaint = Paint()..color = const Color(0xFF0D0D0F);
    canvas.drawCircle(center, size.width * 0.11, holePaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}