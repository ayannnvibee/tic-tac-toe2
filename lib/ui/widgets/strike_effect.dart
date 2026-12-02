import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../domain/domain.dart';
import '../theme/game_colors.dart';

/// Plays the placing effect over a freshly placed mark, once: a hammer
/// smashes the human's X into the cell, a sword slashes the computer's O.
///
/// The mark itself ([child]) pops in at the moment of impact. With
/// [animate] false, or with reduce motion on, the mark is simply shown.
class StrikeEffect extends StatefulWidget {
  const StrikeEffect({
    super.key,
    required this.mark,
    required this.cellSize,
    required this.animate,
    required this.child,
  });

  final Mark mark;
  final double cellSize;
  final bool animate;
  final Widget child;

  static const Duration duration = Duration(milliseconds: 520);

  /// The share of [duration] spent swinging before the tool lands.
  static const double impactAt = 0.42;

  static const String hammer = '🔨';
  static const String sword = '🗡️';

  @override
  State<StrikeEffect> createState() => _StrikeEffectState();
}

class _StrikeEffectState extends State<StrikeEffect>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: StrikeEffect.duration,
  );

  bool _playing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_playing || _controller.isCompleted) return;
    if (widget.animate && !MediaQuery.disableAnimationsOf(context)) {
      _playing = true;
      _controller.forward().whenComplete(() {
        if (mounted) setState(() => _playing = false);
      });
    } else {
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_playing) return widget.child;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => _frame(context, _controller.value),
    );
  }

  Widget _frame(BuildContext context, double t) {
    const impact = StrikeEffect.impactAt;
    final side = widget.cellSize;
    final isHammer = widget.mark == Mark.x;
    final colors = context.gameColors;
    final tint = isHammer ? colors.xMark : colors.oMark;

    // The mark pops in with a small overshoot after the hit.
    final after = ((t - impact) / (1 - impact)).clamp(0.0, 1.0);
    final markScale = t < impact
        ? 0.0
        : Curves.elasticOut.transform(after).clamp(0.0, 1.25);

    // The tool swings or slashes in, then fades away.
    final swing = Curves.easeInCubic.transform((t / impact).clamp(0.0, 1.0));
    final toolOpacity = t < impact
        ? 1.0
        : (1 - ((t - impact) / 0.3)).clamp(0.0, 1.0);
    final toolSize = side * 0.5;

    final tool = Text(
      isHammer ? StrikeEffect.hammer : StrikeEffect.sword,
      style: TextStyle(fontSize: toolSize, height: 1),
    );

    final Widget movingTool;
    if (isHammer) {
      // Raised back over the top-right corner, then swung down onto the mark.
      movingTool = Positioned(
        right: side * 0.02,
        top: side * 0.02,
        child: Transform.rotate(
          angle: -1.1 * (1 - swing) + 0.15,
          alignment: Alignment.bottomLeft,
          child: tool,
        ),
      );
    } else {
      // Slashes from the top-left corner down through the middle.
      final travel = side * 0.45;
      movingTool = Positioned(
        left: -side * 0.1 + travel * swing,
        top: -side * 0.1 + travel * swing,
        child: Transform.rotate(angle: math.pi / 4, child: tool),
      );
    }

    return SizedBox.square(
      dimension: side,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          if (t >= impact)
            CustomPaint(
              size: Size.square(side),
              painter: _ImpactPainter(
                progress: after,
                color: tint,
                slash: !isHammer,
              ),
            ),
          Transform.scale(scale: markScale, child: widget.child),
          IgnorePointer(
            child: Opacity(
              opacity: toolOpacity,
              child: SizedBox.square(
                dimension: side,
                child: Stack(clipBehavior: Clip.none, children: [movingTool]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The burst at the moment of impact: a shock ring for the hammer, a bright
/// streak for the sword.
class _ImpactPainter extends CustomPainter {
  _ImpactPainter({
    required this.progress,
    required this.color,
    required this.slash,
  });

  final double progress;
  final Color color;
  final bool slash;

  @override
  void paint(Canvas canvas, Size size) {
    final fade = (1 - progress).clamp(0.0, 1.0);
    if (fade <= 0) return;
    final centre = size.center(Offset.zero);
    final side = size.shortestSide;
    final paint = Paint()
      ..color = color.withValues(alpha: 0.55 * fade)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    if (slash) {
      final reach = side * (0.2 + 0.25 * progress);
      paint.strokeWidth = side * 0.06 * fade + 1;
      canvas.drawLine(
        centre - Offset(reach, reach),
        centre + Offset(reach, reach),
        paint,
      );
    } else {
      paint.strokeWidth = side * 0.05 * fade + 1;
      canvas.drawCircle(centre, side * (0.15 + 0.3 * progress), paint);
      // A few sparks flying out from the hit.
      final sparks = Paint()
        ..color = color.withValues(alpha: 0.7 * fade)
        ..strokeWidth = side * 0.03 + 0.5
        ..strokeCap = StrokeCap.round;
      for (var i = 0; i < 6; i++) {
        final angle = i * math.pi / 3 + math.pi / 6;
        final direction = Offset(math.cos(angle), math.sin(angle));
        final inner = side * (0.22 + 0.2 * progress);
        canvas.drawLine(
          centre + direction * inner,
          centre + direction * (inner + side * 0.08),
          sparks,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_ImpactPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.slash != slash;
}
