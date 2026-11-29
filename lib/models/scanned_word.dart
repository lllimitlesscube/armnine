import 'dart:ui';

/// A single English word detected in a camera frame or photo along with its
/// bounding box in the image's rotated coordinate space.
class ScannedWord {
  const ScannedWord({
    required this.text,
    required this.normalized,
    required this.boundingBox,
    required this.lineText,
  });

  /// Original OCR token text (trimmed of edge punctuation).
  final String text;

  /// Lowercase normalized key used for dictionary lookup & caching.
  final String normalized;

  /// Bounding box in image coordinates (after applying rotation).
  final Rect boundingBox;

  /// Full text line containing this word for context.
  final String lineText;
}

/// A translated vocabulary card with optional dictionary metadata and
/// bookmark persistence support.
class VocabEntry {
  const VocabEntry({
    required this.word,
    required this.thaiMeaning,
    required this.source,
    this.phonetic,
    this.partOfSpeech,
    this.englishDefinition,
    this.exampleSentence,
    this.savedAt,
  });

  final String word;
  final String thaiMeaning;
  final String source;
  final String? phonetic;
  final String? partOfSpeech;
  final String? englishDefinition;
  final String? exampleSentence;
  final DateTime? savedAt;

  String get normalizedKey => word.trim().toLowerCase();

  VocabEntry copyWith({
    String? word,
    String? thaiMeaning,
    String? source,
    String? phonetic,
    String? partOfSpeech,
    String? englishDefinition,
    String? exampleSentence,
    DateTime? savedAt,
  }) {
    return VocabEntry(
      word: word ?? this.word,
      thaiMeaning: thaiMeaning ?? this.thaiMeaning,
      source: source ?? this.source,
      phonetic: phonetic ?? this.phonetic,
      partOfSpeech: partOfSpeech ?? this.partOfSpeech,
      englishDefinition: englishDefinition ?? this.englishDefinition,
      exampleSentence: exampleSentence ?? this.exampleSentence,
      savedAt: savedAt ?? this.savedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'word': word,
      'thaiMeaning': thaiMeaning,
      'source': source,
      'phonetic': phonetic,
      'partOfSpeech': partOfSpeech,
      'englishDefinition': englishDefinition,
      'exampleSentence': exampleSentence,
      'savedAt': savedAt?.toIso8601String(),
    };
  }

  factory VocabEntry.fromJson(Map<String, dynamic> json) {
    return VocabEntry(
      word: (json['word'] as String?) ?? '',
      thaiMeaning: (json['thaiMeaning'] as String?) ?? '',
      source: (json['source'] as String?) ?? 'AI Offline',
      phonetic: json['phonetic'] as String?,
      partOfSpeech: json['partOfSpeech'] as String?,
      englishDefinition: json['englishDefinition'] as String?,
      exampleSentence: json['exampleSentence'] as String?,
      savedAt: json['savedAt'] != null
          ? DateTime.tryParse(json['savedAt'] as String)
          : null,
    );
  }
}
