import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme.dart';

// -- OBJECTIVE CARD -------------------------------------------
class ObjectiveCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData? icon;
  final String? imageAsset;
  final List<Color> colors;
  final VoidCallback onTap;
  final bool isSelected;

  const ObjectiveCard({
    super.key,
    required this.title,
    required this.subtitle,
    this.icon,
    this.imageAsset,
    required this.colors,
    required this.onTap,
    this.isSelected = false,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        margin: const EdgeInsets.only(bottom: 16),
        height: 120,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isSelected
              ? colors
              : [colors[0].withAlpha(26), colors[1].withAlpha(13)],
          ),
          border: Border.all(
            color: isSelected ? C.text : colors[0].withAlpha(77),
            width: isSelected ? 2 : 1,
          ),
          boxShadow: isSelected ? [
            BoxShadow(color: colors[0].withAlpha(102), blurRadius: 20, spreadRadius: 0)
          ] : [],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Stack(
            children: [
              Positioned(
                right: -15, bottom: -15,
                child: imageAsset != null
                    ? Opacity(
                        opacity: 0.22,
                        child: Image.asset(
                          imageAsset!,
                          width: 120,
                          height: 120,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => icon != null
                              ? Icon(icon, color: C.text.withAlpha(13), size: 100)
                              : const SizedBox(width: 100, height: 100),
                        ),
                      )
                    : (icon != null
                        ? Icon(icon, color: C.text.withAlpha(13), size: 100)
                        : const SizedBox()),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                child: Row(
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: isSelected ? Colors.black26 : colors[0].withAlpha(51),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSelected ? C.text : colors[0].withAlpha(77),
                          width: 1.5,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Center(
                        child: imageAsset != null
                            ? ClipOval(
                                child: Image.asset(
                                  imageAsset!,
                                  width: 52,
                                  height: 52,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => icon != null
                                      ? Icon(icon, color: isSelected ? C.text : colors[0], size: 28)
                                      : const SizedBox(),
                                ),
                              )
                            : (icon != null
                                ? Icon(icon, color: isSelected ? C.text : colors[0], size: 28)
                                : const SizedBox()),
                      ),
                    ),
                    SizedBox(width: 20),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            title, 
                            style: syne(
                              sz: 18, 
                              w: FontWeight.w900, 
                              c: isSelected ? C.text : C.text,
                              ls: 1,
                            )
                          ),
                          SizedBox(height: 4),
                          Text(
                            subtitle, 
                            style: dm(
                              sz: 12,
                              c: isSelected ? C.text.withAlpha(204) : C.dim
                            )
                          ),
                        ],
                      ),
                    ),
                    if (isSelected) 
                      Icon(Icons.check_circle, color: C.text, size: 24),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// -- PREMIUM PROGRESS STEPPER ---------------------------------
class PremiumStepper extends StatelessWidget {
  final int currentStep;
  final int totalSteps;
  final Color accentColor;

  PremiumStepper({
    super.key,
    required this.currentStep,
    required this.totalSteps,
    required this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      child: Column(
        children: [
          Row(
            children: List.generate(totalSteps, (i) {
              final active = i <= currentStep;
              return Expanded(
                child: AnimatedContainer(
                  duration: Duration(milliseconds: 500),
                  height: 4,
                  margin: EdgeInsets.only(right: i == totalSteps - 1 ? 0 : 6),
                  decoration: BoxDecoration(
                    color: active ? accentColor : C.dim,
                    borderRadius: BorderRadius.circular(2),
                    boxShadow: active ? [
                      BoxShadow(color: accentColor.withAlpha(102), blurRadius: 4)
                    ] : [],
                  ),
                ),
              );
            }),
          ),
          SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('STEP ${currentStep + 1}', style: syne(sz: 10, w: FontWeight.w800, c: accentColor, ls: 1)),
              Text('OF $totalSteps', style: syne(sz: 10, w: FontWeight.w800, c: C.dim, ls: 1)),
            ],
          ),
        ],
      ),
    );
  }
}

// -- GLASS CARD -----------------------------------------------
class GlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets? padding;
  final double? height;

  GlassCard({super.key, required this.child, this.padding, this.height});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      padding: padding ?? EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: C.text.withAlpha(8),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: C.dim),
      ),
      child: child,
    );
  }
}
// -- TIMELINE TRACK -------------------------------------------
class TimelineTrack extends StatelessWidget {
  final String label;
  final double startTime; // 0.0 to 1.0
  final double endTime;   // 0.0 to 1.0
  final Color color;
  final Function(double, double) onRangeChanged;
  final bool isSelected;

  TimelineTrack({
    super.key,
    required this.label,
    required this.startTime,
    required this.endTime,
    required this.color,
    required this.onRangeChanged,
    this.isSelected = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: EdgeInsets.symmetric(vertical: 4),
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isSelected ? C.text.withAlpha(13) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.layers_outlined, size: 12, color: color),
              SizedBox(width: 8),
              Text(label, style: syne(sz: 10, w: FontWeight.bold, c: C.sub)),
            ],
          ),
          SizedBox(height: 8),
          Stack(
            children: [
              // Track background
              Container(
                height: 24,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: C.dim,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              // Range segment
              Positioned(
                left: startTime * MediaQuery.of(context).size.width * 0.6,
                width: (endTime - startTime) * MediaQuery.of(context).size.width * 0.6,
                child: Container(
                  height: 24,
                  decoration: BoxDecoration(
                    color: color.withAlpha(153),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: color),
                  ),
                  child: Center(
                    child: Icon(Icons.drag_handle, size: 16, color: C.sub),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// -- MASKING PREVIEW ------------------------------------------
class MaskingPreview extends StatefulWidget {
  final Widget child;
  final List<Widget> overlays;
  final bool isMasked;
  final VoidCallback onToggle;

  MaskingPreview({
    super.key,
    required this.child,
    required this.overlays,
    this.isMasked = false,
    required this.onToggle,
  });

  @override
  State<MaskingPreview> createState() => _MaskingPreviewState();
}

class _MaskingPreviewState extends State<MaskingPreview> {
  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (!widget.isMasked) ...widget.overlays,
        
        // Mask Toggle Button
        Positioned(
          top: 60,
          left: 16,
          child: GestureDetector(
            onTap: widget.onToggle,
            child: AnimatedContainer(
              duration: Duration(milliseconds: 300),
              padding: EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: widget.isMasked ? C.brand : Colors.black38,
                shape: BoxShape.circle,
                border: Border.all(color: C.dim),
              ),
              child: Icon(
                widget.isMasked ? Icons.visibility_off : Icons.visibility,
                color: widget.isMasked ? Colors.black : C.text,
                size: 20,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// -- INTERLOCKING CHEVRON UPLOAD TOP BAR ----------------------
class UploadChevronTopBar extends StatelessWidget {
  final String title;
  final VoidCallback onBack;
  final String? actionLabel;
  final VoidCallback? onAction;

  const UploadChevronTopBar({
    super.key,
    required this.title,
    required this.onBack,
    this.actionLabel,
    this.onAction,
  });

  static const double _barHeight = 44.0;
  static const double _outerTip = 15.0;
  static const double _seamSlope = 11.0;
  static const double _seamGap = 2.0;

  @override
  Widget build(BuildContext context) {
    final hasAction = actionLabel != null && actionLabel!.trim().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          if (width <= 0) return const SizedBox(height: _barHeight);

          final leftPath = _buildLeftSegmentPath(
            width,
            _barHeight,
            hasRightSegment: hasAction,
          );
          final rightPath = hasAction
              ? _buildRightSegmentPath(width, _barHeight)
              : null;

          return SizedBox(
            width: width,
            height: _barHeight,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _ChevronRibbonPainter(
                      leftPath: leftPath,
                      rightPath: rightPath,
                    ),
                  ),
                ),
                // Left segment interactive content: < Title
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: hasAction ? width * 0.54 : width,
                  child: ClipPath(
                    clipper: _FixedPathClipper(leftPath),
                    child: Semantics(
                      button: true,
                      label: 'Back from $title',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: onBack,
                        child: Padding(
                          padding: EdgeInsets.only(
                            left: _outerTip + 2,
                            right: hasAction ? (width * 0.04 + 12) : _outerTip + 4,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const CustomPaint(
                                size: Size(7, 13),
                                painter: _SharpChevronIconPainter(
                                  isForward: false,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: dm(
                                      sz: 14,
                                      w: FontWeight.w700,
                                      c: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // Right segment interactive content: ActionLabel >
                if (hasAction && rightPath != null)
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    width: width * 0.52,
                    child: ClipPath(
                      clipper: _FixedPathClipper(
                        rightPath.shift(Offset(-(width * 0.48), 0)),
                      ),
                      child: Semantics(
                        button: true,
                        label: actionLabel,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onAction,
                          child: Padding(
                            padding: EdgeInsets.only(
                              left: width * 0.02 + 12,
                              right: _outerTip + 2,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: Text(
                                      actionLabel!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: dm(
                                        sz: 14,
                                        w: FontWeight.w700,
                                        c: const Color(0xFF04090D),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                const CustomPaint(
                                  size: Size(7, 13),
                                  painter: _SharpChevronIconPainter(
                                    isForward: true,
                                    color: Color(0xFF04090D),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  static Path _buildLeftSegmentPath(
    double w,
    double h, {
    required bool hasRightSegment,
  }) {
    final midY = h * 0.5;
    if (!hasRightSegment) {
      return _roundedPolygonPath(
        [
          const Offset(_outerTip, 0),
          Offset(w - _outerTip, 0),
          Offset(w, midY),
          Offset(w - _outerTip, h),
          Offset(_outerTip, h),
          Offset(0, midY),
        ],
        const [7, 7, 7, 7, 7, 7],
      );
    }

    final midX = w * 0.5;
    final seamTopX = midX - _seamSlope * 0.5 - _seamGap * 0.5;
    final seamTipX = midX + _seamSlope * 0.5 - _seamGap * 0.5;
    return _roundedPolygonPath(
      [
        const Offset(_outerTip, 0),
        Offset(seamTopX, 0),
        Offset(seamTipX, midY),
        Offset(seamTopX, h),
        Offset(_outerTip, h),
        Offset(0, midY),
      ],
      const [7, 3, 2.5, 3, 7, 7],
    );
  }

  static Path _buildRightSegmentPath(double w, double h) {
    final midY = h * 0.5;
    final midX = w * 0.5;
    final notchTopX = midX - _seamSlope * 0.5 + _seamGap * 0.5;
    final notchTipX = midX + _seamSlope * 0.5 + _seamGap * 0.5;
    return _roundedPolygonPath(
      [
        Offset(notchTopX, 0),
        Offset(w - _outerTip, 0),
        Offset(w, midY),
        Offset(w - _outerTip, h),
        Offset(notchTopX, h),
        Offset(notchTipX, midY),
      ],
      const [3, 7, 7, 7, 3, 2.5],
    );
  }

  static Path _roundedPolygonPath(List<Offset> points, List<double> radii) {
    final path = Path();
    final count = points.length;
    if (count < 3) return path;

    for (var i = 0; i < count; i++) {
      final prev = points[(i - 1 + count) % count];
      final curr = points[i];
      final next = points[(i + 1) % count];

      final toPrev = prev - curr;
      final toNext = next - curr;
      final lenPrev = toPrev.distance;
      final lenNext = toNext.distance;
      if (lenPrev == 0 || lenNext == 0) continue;

      final radius = math.min(
        radii[i],
        math.min(lenPrev * 0.4, lenNext * 0.4),
      );
      final start = curr + (toPrev / lenPrev) * radius;
      final end = curr + (toNext / lenNext) * radius;

      if (i == 0) {
        path.moveTo(start.dx, start.dy);
      } else {
        path.lineTo(start.dx, start.dy);
      }
      path.quadraticBezierTo(curr.dx, curr.dy, end.dx, end.dy);
    }

    path.close();
    return path;
  }
}

class _FixedPathClipper extends CustomClipper<Path> {
  final Path path;
  const _FixedPathClipper(this.path);

  @override
  Path getClip(Size size) => path;

  @override
  bool shouldReclip(covariant _FixedPathClipper oldClipper) =>
      oldClipper.path != path;
}

class _ChevronRibbonPainter extends CustomPainter {
  final Path leftPath;
  final Path? rightPath;

  const _ChevronRibbonPainter({
    required this.leftPath,
    this.rightPath,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    // 1. Left purple segment glow, glossy fill, sheen, and neon border
    canvas.drawPath(
      leftPath,
      Paint()
        ..color = const Color(0xFFA855F7).withValues(alpha: 0.55)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9.0),
    );
    canvas.drawPath(
      leftPath,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF3E0A6B),
            Color(0xFF6B16BD),
            Color(0xFF430973),
          ],
          stops: [0.0, 0.52, 1.0],
        ).createShader(rect),
    );

    canvas.save();
    canvas.clipPath(leftPath);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height * 0.48),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.14),
            Colors.white.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height * 0.48)),
    );
    canvas.restore();

    canvas.drawPath(
      leftPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..shader = const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            Color(0xFFA855F7),
            Color(0xFFE996FF),
            Color(0xFFF3D4FF),
          ],
        ).createShader(rect),
    );

    // 2. Right electric cyan segment glow, glossy fill, sheen, and rim
    final rPath = rightPath;
    if (rPath != null) {
      canvas.drawPath(
        rPath,
        Paint()
          ..color = const Color(0xFF00E5FF).withValues(alpha: 0.62)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10.0),
      );
      canvas.drawPath(
        rPath,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFF19E6FF),
              Color(0xFF7AF9FF),
              Color(0xFF00D4F2),
            ],
            stops: [0.0, 0.5, 1.0],
          ).createShader(rect),
      );

      canvas.save();
      canvas.clipPath(rPath);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, size.width, size.height * 0.46),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withValues(alpha: 0.34),
              Colors.white.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromLTWH(0, 0, size.width, size.height * 0.46)),
      );
      canvas.restore();

      canvas.drawPath(
        rPath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..shader = const LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              Color(0xFFFFFFFF),
              Color(0xFFA6FBFF),
              Color(0xFF2CEFFF),
            ],
          ).createShader(rect),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ChevronRibbonPainter oldDelegate) => true;
}

class _SharpChevronIconPainter extends CustomPainter {
  final bool isForward;
  final Color color;

  const _SharpChevronIconPainter({
    required this.isForward,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path();
    if (isForward) {
      path.moveTo(1, 1);
      path.lineTo(size.width - 1, size.height * 0.5);
      path.lineTo(1, size.height - 1);
    } else {
      path.moveTo(size.width - 1, 1);
      path.lineTo(1, size.height * 0.5);
      path.lineTo(size.width - 1, size.height - 1);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _SharpChevronIconPainter oldDelegate) =>
      oldDelegate.isForward != isForward || oldDelegate.color != color;
}




