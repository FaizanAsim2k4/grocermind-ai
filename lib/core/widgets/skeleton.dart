import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'motion.dart';

/// Our own shimmer: no package. One controller sweeps a light band across everything
/// inside it, so several placeholders shine together. With "reduce animations" on, the
/// placeholders stay still.
class Shimmer extends StatefulWidget {
  final Widget child;
  const Shimmer({super.key, required this.child});

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Start or stop when "reduce animations" changes (MediaQuery is read here, not in build).
    _still = reduceMotion(context);
    if (_still) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_still) return widget.child;
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) => ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (bounds) {
          final x = -1.0 + 3.0 * _c.value; // band travels from left of the box to right of it
          return LinearGradient(
            begin: Alignment(x - 1, 0),
            end: Alignment(x + 1, 0),
            colors: const [Color(0x00FFFFFF), Color(0x99FFFFFF), Color(0x00FFFFFF)],
            stops: const [0.2, 0.5, 0.8],
          ).createShader(bounds);
        },
        child: child,
      ),
    );
  }
}

/// A rounded grey block that stands in for text, an icon or a card.
class SkeletonBox extends StatelessWidget {
  final double? width;
  final double height;
  final double radius;
  const SkeletonBox({super.key, this.width, this.height = 14, this.radius = 8});

  @override
  Widget build(BuildContext context) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: AppColors.line,
          borderRadius: BorderRadius.circular(radius),
        ),
      );
}

/// Same size and shape as an inventory row, so the list does not jump when data arrives.
class SkeletonItemTile extends StatelessWidget {
  const SkeletonItemTile({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: const Row(
        children: [
          SkeletonBox(width: 44, height: 44, radius: 12),
          SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(width: 140, height: 14),
                SizedBox(height: 8),
                SkeletonBox(width: 90, height: 12),
              ],
            ),
          ),
          SizedBox(width: 12),
          SkeletonBox(width: 48, height: 14),
        ],
      ),
    );
  }
}

/// A column of [count] item placeholders.
class SkeletonList extends StatelessWidget {
  final int count;
  final EdgeInsetsGeometry padding;
  final bool scrollable;
  const SkeletonList({
    super.key,
    this.count = 6,
    this.padding = const EdgeInsets.fromLTRB(20, 0, 20, 20),
    this.scrollable = true,
  });

  @override
  Widget build(BuildContext context) {
    final rows = [
      for (var i = 0; i < count; i++) ...[
        if (i > 0) const SizedBox(height: 10),
        const SkeletonItemTile(),
      ],
    ];
    return Semantics(
      label: 'Loading',
      excludeSemantics: true,
      child: Shimmer(
        child: scrollable
            ? ListView(
                physics: const NeverScrollableScrollPhysics(),
                padding: padding,
                children: rows,
              )
            : Padding(padding: padding, child: Column(children: rows)),
      ),
    );
  }
}

/// Placeholder for a summary card plus a chart (Analytics).
class SkeletonChartPage extends StatelessWidget {
  const SkeletonChartPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading',
      excludeSemantics: true,
      child: Shimmer(
        child: ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          children: const [
            SkeletonBox(height: 44, radius: 12),
            SizedBox(height: 16),
            SkeletonBox(height: 96, radius: 16),
            SizedBox(height: 16),
            SkeletonBox(height: 200, radius: 16),
            SizedBox(height: 16),
            SkeletonBox(height: 14, width: 120),
            SizedBox(height: 12),
            SkeletonItemTile(),
            SizedBox(height: 10),
            SkeletonItemTile(),
          ],
        ),
      ),
    );
  }
}

/// Placeholder for the meal plan: a day strip and three meal cards.
class SkeletonMealPage extends StatelessWidget {
  const SkeletonMealPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading',
      excludeSemantics: true,
      child: Shimmer(
        child: ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.all(20),
          children: [
            const SkeletonBox(height: 56, radius: 14),
            const SizedBox(height: 16),
            for (var i = 0; i < 3; i++) ...[
              const SkeletonBox(height: 110, radius: 16),
              const SizedBox(height: 12),
            ],
          ],
        ),
      ),
    );
  }
}
