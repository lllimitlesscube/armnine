import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_study_vocab/utils/vocab_extractor.dart';

void main() {
  group('VocabExtractor.normalizeWord', () {
    test('strips leading and trailing punctuation and lowercases', () {
      expect(VocabExtractor.normalizeWord('"(Algorithm),"'), 'algorithm');
      expect(VocabExtractor.normalizeWord('Vocabulary!'), 'vocabulary');
      expect(VocabExtractor.normalizeWord('well-known.'), 'well-known');
      expect(VocabExtractor.normalizeWord("student's"), "student's");
    });

    test('filters out numbers, symbols, and single-letter noise', () {
      expect(VocabExtractor.normalizeWord('12345'), isNull);
      expect(VocabExtractor.normalizeWord('a'), isNull);
      expect(VocabExtractor.normalizeWord('---'), isNull);
      expect(VocabExtractor.normalizeWord('v1.2'), isNull);
      expect(VocabExtractor.normalizeWord('foo--bar'), isNull);
    });
  });

  group('VocabExtractor.extractWordsFromTokens & uniqueWords', () {
    test('extracts valid English words and preserves first-seen order', () {
      const tokens = [
        RawTextToken(
          text: 'Chapter',
          boundingBox: Rect.fromLTWH(10, 10, 80, 20),
          lineText: 'Chapter 1: Smart Study',
        ),
        RawTextToken(
          text: '1:',
          boundingBox: Rect.fromLTWH(95, 10, 20, 20),
          lineText: 'Chapter 1: Smart Study',
        ),
        RawTextToken(
          text: 'Smart',
          boundingBox: Rect.fromLTWH(120, 10, 60, 20),
          lineText: 'Chapter 1: Smart Study',
        ),
        RawTextToken(
          text: 'smart.',
          boundingBox: Rect.fromLTWH(120, 40, 60, 20),
          lineText: 'Study smart.',
        ),
      ];

      final extracted = VocabExtractor.extractWordsFromTokens(tokens);
      expect(extracted.map((w) => w.normalized), ['chapter', 'smart', 'smart']);

      final unique = VocabExtractor.uniqueWords(extracted);
      expect(unique.map((w) => w.normalized), ['chapter', 'smart']);
    });
  });

  group('VocabExtractor.findReticleTarget', () {
    test('picks word inside reticle center over peripheral words', () {
      const imageSize = Size(1000, 1000);
      const reticle = Rect.fromLTWH(0.2, 0.3, 0.6, 0.2);

      const tokens = [
        RawTextToken(
          text: 'Outside',
          boundingBox: Rect.fromLTWH(50, 50, 120, 40),
          lineText: 'Outside',
        ),
        RawTextToken(
          text: 'Target',
          boundingBox: Rect.fromLTWH(440, 380, 120, 40),
          lineText: 'Target',
        ),
        RawTextToken(
          text: 'Edge',
          boundingBox: Rect.fromLTWH(210, 310, 60, 30),
          lineText: 'Edge',
        ),
      ];

      final words = VocabExtractor.extractWordsFromTokens(tokens);
      final target = VocabExtractor.findReticleTarget(
        words,
        imageSize,
        reticle,
      );
      expect(target?.normalized, 'target');
    });
  });

  group('VocabExtractor.mapImageRectToWidgetRect', () {
    test('maps contain and cover coordinates accurately', () {
      const box = Rect.fromLTWH(100, 200, 200, 100);
      const imageSize = Size(1000, 1000);
      const widgetSize = Size(500, 1000);

      final containRect = VocabExtractor.mapImageRectToWidgetRect(
        box,
        imageSize,
        widgetSize,
        cover: false,
      );
      expect(containRect.left, closeTo(50, 0.01));
      expect(containRect.top, closeTo(350, 0.01));
      expect(containRect.width, closeTo(100, 0.01));

      final coverRect = VocabExtractor.mapImageRectToWidgetRect(
        box,
        imageSize,
        widgetSize,
        cover: true,
      );
      expect(coverRect.left, closeTo(-150, 0.01));
      expect(coverRect.top, closeTo(200, 0.01));
      expect(coverRect.width, closeTo(200, 0.01));
    });
  });
}
