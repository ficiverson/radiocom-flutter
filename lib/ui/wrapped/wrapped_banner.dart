import 'dart:math' as math;

import 'package:flutter/material.dart';

class WrappedBanner extends StatefulWidget {
  final double height;
  final VoidCallback onTap;
  final VoidCallback? onClose;
  final Widget child;
  final bool showRibbons;

  const WrappedBanner({
    Key? key,
    required this.height,
    required this.onTap,
    required this.child,
    this.onClose,
    this.showRibbons = false,
  }) : super(key: key);

  @override
  State<WrappedBanner> createState() => _WrappedBannerState();
}

class _WrappedBannerState extends State<WrappedBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(seconds: 6))
      ..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  static const _ribbons = [
    'assets/graphics/wrapped/ribbon1.png',
    'assets/graphics/wrapped/ribbon2.png',
    'assets/graphics/wrapped/ribbon3.png',
    'assets/graphics/wrapped/ribbon4.png',
    'assets/graphics/wrapped/ribbon5.png',
  ];

  Widget _ribbonLayer() {
    final compact = widget.height < 80;
    if (compact) {
      return Stack(
        clipBehavior: Clip.none,
        children: [
          _ribbon(top: -8, left: -6, size: 34, asset: _ribbons[0], phase: 0.0),
          _ribbon(bottom: -8, left: 30, size: 28, asset: _ribbons[2], phase: 2.4),
          _ribbon(top: -6, right: 54, size: 26, asset: _ribbons[3], phase: 1.1),
          _ribbon(bottom: -8, right: -6, size: 32, asset: _ribbons[4], phase: 3.0),
        ],
      );
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        _ribbon(top: -8, left: 6, size: 40, asset: _ribbons[0], phase: 0.0),
        _ribbon(top: 10, right: 44, size: 34, asset: _ribbons[1], phase: 1.6),
        _ribbon(bottom: -10, left: 70, size: 38, asset: _ribbons[2], phase: 2.4),
        _ribbon(bottom: -6, right: 10, size: 44, asset: _ribbons[3], phase: 1.1),
        _ribbon(top: -6, right: 90, size: 30, asset: _ribbons[4], phase: 3.0),
      ],
    );
  }

  Widget _ribbon({
    required double size,
    required String asset,
    required double phase,
    double? top,
    double? left,
    double? right,
    double? bottom,
  }) {
    return Positioned(
      top: top,
      left: left,
      right: right,
      bottom: bottom,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, child) {
          final t = _ctrl.value * 2 * math.pi + phase;
          return Transform.translate(
            offset: Offset(math.sin(t) * 3, math.cos(t) * 4),
            child: Transform.rotate(angle: math.sin(t) * 0.08, child: child),
          );
        },
        child: Opacity(
          opacity: 0.55,
          child: Image.asset(asset, width: size),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const radius = 16.0;
    const stroke = 2.5;
    return GestureDetector(
      onTap: widget.onTap,
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) => CustomPaint(
            foregroundPainter: _GradientBorderPainter(_ctrl.value, radius, stroke),
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF07060B),
                borderRadius: BorderRadius.circular(radius),
              ),
              child: Stack(
                children: [
                  if (widget.showRibbons)
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(radius),
                        child: IgnorePointer(child: _ribbonLayer()),
                      ),
                    ),
                  Positioned.fill(child: widget.child),
                  if (widget.onClose != null)
                    Positioned(
                      top: 2,
                      right: 2,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.onClose,
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Icon(Icons.close,
                              size: 18,
                              color: Colors.white.withValues(alpha: 0.7)),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GradientBorderPainter extends CustomPainter {
  final double t;
  final double radius;
  final double stroke;

  _GradientBorderPainter(this.t, this.radius, this.stroke);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final inset = rect.deflate(stroke / 2);
    final rrect =
        RRect.fromRectAndRadius(inset, Radius.circular(radius - stroke / 2));
    final shader = SweepGradient(
      colors: const [
        Color(0xFFEAFF00),
        Color(0xFFB3E5FF),
        Color(0xFF2D7DFF),
        Color(0xFF0A2472),
        Color(0xFFEAFF00),
      ],
      transform: GradientRotation(t * 2 * math.pi),
    ).createShader(rect);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..shader = shader;
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant _GradientBorderPainter old) => old.t != t;
}
