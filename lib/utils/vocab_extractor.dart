import 'dart:math' as math;
import 'dart:ui';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../models/scanned_word.dart';

/// Lightweight input record so [extractWordsFromElements] can also be tested
/// purely in unit tests without native ML Kit objects.
class RawTextToken {
  const RawTextToken({
    required this.text,
    required this.boundingBox,
    required this.lineText,
  });

  final String text;
  final Rect boundingBox;
  final String lineText;
}

class VocabExtractor {
  static final RegExp _edgeTrimRegex = RegExp(r"^[^a-zA-Z]+|[^a-zA-Z]+$");
  static final RegExp _validEnglishWordRegex = RegExp(
    r"^[a-zA-Z][a-zA-Z'-]{1,28}[a-zA-Z]$|^[a-zA-Z]{2}$",
  );

  /// Cleans punctuation around an OCR token and validates that it is a genuine
  /// English word (2–30 chars, alphabetic core, optional internal `'` or `-`).
  /// Returns `null` for numbers, symbols, single-letter noise, or URLs.
  static String? normalizeWord(String raw) {
    final trimmed = raw.trim().replaceAll(_edgeTrimRegex, '');
    if (trimmed.length < 2 || trimmed.length > 30) {
      return null;
    }
    if (!_validEnglishWordRegex.hasMatch(trimmed)) {
      return null;
    }
    // Reject tokens with consecutive punctuation like "--" or "''"
    if (trimmed.contains('--') || trimmed.contains("''")) {
      return null;
    }
    return trimmed.toLowerCase();
  }

  /// Preserves clean display casing while stripping surrounding punctuation.
  static String displayWord(String raw) {
    return raw.trim().replaceAll(_edgeTrimRegex, '');
  }

  /// Extracts [ScannedWord] items from ML Kit's [RecognizedText].
  static List<ScannedWord> extractFromRecognizedText(
    RecognizedText recognized,
  ) {
    final tokens = <RawTextToken>[];
    for (final block in recognized.blocks) {
      for (final line in block.lines) {
        for (final element in line.elements) {
          tokens.add(
            RawTextToken(
              text: element.text,
              boundingBox: element.boundingBox,
              lineText: line.text,
            ),
          );
        }
      }
    }
    return extractWordsFromTokens(tokens);
  }

  /// Pure-Dart extraction from raw OCR tokens.
  static List<ScannedWord> extractWordsFromTokens(List<RawTextToken> tokens) {
    final results = <ScannedWord>[];
    for (final token in tokens) {
      final normalized = normalizeWord(token.text);
      if (normalized == null) continue;
      results.add(
        ScannedWord(
          text: displayWord(token.text),
          normalized: normalized,
          boundingBox: token.boundingBox,
          lineText: token.lineText,
        ),
      );
    }
    return results;
  }

  /// Returns unique words in reading order (first occurrence kept).
  static List<ScannedWord> uniqueWords(List<ScannedWord> words) {
    final seen = <String>{};
    final unique = <ScannedWord>[];
    for (final word in words) {
      if (seen.add(word.normalized)) {
        unique.add(word);
      }
    }
    return unique;
  }

  /// Picks the word whose bounding box overlaps or is closest to the center of
  /// [normalizedReticle] (expressed in `[0..1]` fractions of [imageSize]).
  static ScannedWord? findReticleTarget(
    List<ScannedWord> words,
    Size imageSize,
    Rect normalizedReticle,
  ) {
    if (words.isEmpty || imageSize.width <= 0 || imageSize.height <= 0) {
      return null;
    }

    final reticleRect = Rect.fromLTRB(
      normalizedReticle.left * imageSize.width,
      normalizedReticle.top * imageSize.height,
      normalizedReticle.right * imageSize.width,
      normalizedReticle.bottom * imageSize.height,
    );
    final reticleCenter = reticleRect.center;

    ScannedWord? bestWord;
    var bestScore = double.infinity;

    for (final word in words) {
      final box = word.boundingBox;
      final overlapsReticle = reticleRect.overlaps(box);
      if (!overlapsReticle) continue;

      final distance = (box.center - reticleCenter).distance;
      // Strongly prefer words whose box directly contains the reticle center.
      final containsCenter = box.contains(reticleCenter);
      final score = containsCenter ? distance * 0.25 : distance;
      if (score < bestScore) {
        bestScore = score;
        bestWord = word;
      }
    }

    return bestWord;
  }

  /// Maps a bounding box from [imageSize] coordinates to [widgetSize]
  /// coordinates for either `BoxFit.cover` (live camera preview) or
  /// `BoxFit.contain` (captured photo view).
  static Rect mapImageRectToWidgetRect(
    Rect box,
    Size imageSize,
    Size widgetSize, {
    bool cover = false,
  }) {
    if (imageSize.width <= 0 ||
        imageSize.height <= 0 ||
        widgetSize.width <= 0 ||
        widgetSize.height <= 0) {
      return Rect.zero;
    }

    final scaleX = widgetSize.width / imageSize.width;
    final scaleY = widgetSize.height / imageSize.height;
    final scale = cover ? math.max(scaleX, scaleY) : math.min(scaleX, scaleY);

    final renderedWidth = imageSize.width * scale;
    final renderedHeight = imageSize.height * scale;
    final offsetX = (widgetSize.width - renderedWidth) / 2;
    final offsetY = (widgetSize.height - renderedHeight) / 2;

    return Rect.fromLTRB(
      box.left * scale + offsetX,
      box.top * scale + offsetY,
      box.right * scale + offsetX,
      box.bottom * scale + offsetY,
    );
  }
}
