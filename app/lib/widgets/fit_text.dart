import 'dart:math' as math;

import 'package:flutter/material.dart';

/// [text] in [style], made smaller (down to [minSize]) until it fits in
/// [maxLines] of the space it's given; cut off with "…" only below that.
class FitText extends StatelessWidget {
  final String text;
  final TextStyle style;
  final int maxLines;
  final double minSize;
  final TextAlign textAlign;

  const FitText(
    this.text, {
    super.key,
    required this.style,
    this.maxLines = 1,
    this.minSize = 9,
    this.textAlign = TextAlign.start,
  });

  /// The largest size from [style]'s down to [minSize], in half points, at
  /// which [text] fits [maxWidth] in [maxLines] (or [minSize] if none does).
  static double sizeFor(
    String text,
    TextStyle style, {
    required double maxWidth,
    required int maxLines,
    required double minSize,
    TextScaler textScaler = TextScaler.noScaling,
    TextDirection textDirection = TextDirection.ltr,
  }) {
    final start = style.fontSize ?? 14;
    if (!maxWidth.isFinite) return start;
    for (var size = start; size > minSize; size -= 0.5) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: style.copyWith(fontSize: size),
        ),
        maxLines: maxLines,
        textDirection: textDirection,
        textScaler: textScaler,
      )..layout(maxWidth: maxWidth);
      final fits = !painter.didExceedMaxLines && painter.width <= maxWidth;
      painter.dispose();
      if (fits) return size;
    }
    return math.min(start, minSize);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final size = sizeFor(
        text,
        style,
        maxWidth: box.maxWidth,
        maxLines: maxLines,
        minSize: minSize,
        textScaler: MediaQuery.textScalerOf(context),
        textDirection: Directionality.of(context),
      );
      return Text(
        text,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        textAlign: textAlign,
        style: style.copyWith(fontSize: size),
      );
    },
  );
}
