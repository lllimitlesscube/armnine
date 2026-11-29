import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/scanned_word.dart';
import '../theme/app_theme.dart';
import '../utils/vocab_extractor.dart';

/// Immutable snapshot of OCR word overlays painted onto the viewfinder or
/// captured page canvas. Driven via [ValueListenable] so live OCR updates do
/// not trigger widget tree rebuilds.
class OverlayFrameData {
  const OverlayFrameData({
    this.words = const [],
    this.imageSize = Size.zero,
    this.selectedNormalized,
  });

  final List<ScannedWord> words;
  final Size imageSize;
  final String? selectedNormalized;

  OverlayFrameData copyWith({
    List<ScannedWord>? words,
    Size? imageSize,
    String? selectedNormalized,
    bool clearSelection = false,
  }) {
    return OverlayFrameData(
      words: words ?? this.words,
      imageSize: imageSize ?? this.imageSize,
      selectedNormalized: clearSelection
          ? null
          : (selectedNormalized ?? this.selectedNormalized),
    );
  }
}

/// Paints restrained optical hairline word boxes directly from [listenable].
class WordOverlayPainter extends CustomPainter {
  WordOverlayPainter({
    required this.listenable,
    this.cover = true,
  }) : super(repaint: listenable);

  final ValueListenable<OverlayFrameData> listenable;
  final bool cover;

  static final Paint _passiveFill = Paint()
    ..color = Colors.white.withValues(alpha: 0.08)
    ..style = PaintingStyle.fill;

  static final Paint _passiveStroke = Paint()
    ..color = Colors.white.withValues(alpha: 0.30)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.9;

  static final Paint _activeFill = Paint()
    ..color = AppTheme.goldDark.withValues(alpha: 0.18)
    ..style = PaintingStyle.fill;

  static final Paint _activeStroke = Paint()
    ..color = AppTheme.goldDark
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.75;

  @override
  void paint(Canvas canvas, Size size) {
    final data = listenable.value;
    if (data.words.isEmpty || data.imageSize == Size.zero) return;

    for (final word in data.words) {
      final mapped = VocabExtractor.mapImageRectToWidgetRect(
        word.boundingBox,
        data.imageSize,
        size,
        cover: cover,
      );
      if (mapped.isEmpty) continue;

      final padded = mapped.inflate(2.0);
      final rrect = RRect.fromRectAndRadius(padded, const Radius.circular(4));
      final isSelected = word.normalized == data.selectedNormalized;

      canvas.drawRRect(rrect, isSelected ? _activeFill : _passiveFill);
      canvas.drawRRect(rrect, isSelected ? _activeStroke : _passiveStroke);
    }
  }

  @override
  bool shouldRepaint(covariant WordOverlayPainter oldDelegate) {
    return oldDelegate.listenable != listenable || oldDelegate.cover != cover;
  }
}
