import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:google_mlkit_translation/google_mlkit_translation.dart';
import 'package:http/http.dart' as http;

import '../models/scanned_word.dart';

enum TranslationModelStatus {
  checking,
  downloading,
  ready,
  offlineFallback,
}

/// 3-layer English -> Thai vocabulary translator with non-blocking local-first
/// emission, bounded LRU memory cache, and concurrent batch translation.
class TranslationService {
  TranslationService({http.Client? httpClient})
    : _http = httpClient ?? http.Client();

  static const int _maxCacheEntries = 500;

  final http.Client _http;
  final Map<String, Map<String, dynamic>> _coreDict = {};
  final LinkedHashMap<String, VocabEntry> _memoryCache = LinkedHashMap();
  final Map<String, Future<VocabEntry>> _inFlight = {};

  final ValueNotifier<TranslationModelStatus> modelStatus = ValueNotifier(
    TranslationModelStatus.checking,
  );

  OnDeviceTranslator? _mlTranslator;
  OnDeviceTranslatorModelManager? _modelManager;
  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    await _loadCoreDictionary();
    unawaited(_prepareMlKitModel());
  }

  Future<void> _loadCoreDictionary() async {
    try {
      final raw = await rootBundle.loadString('assets/vocab_core.json');
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      for (final entry in decoded.entries) {
        if (entry.value is Map<String, dynamic>) {
          _coreDict[entry.key.toLowerCase()] =
              entry.value as Map<String, dynamic>;
        }
      }
    } catch (_) {
      // Non-fatal: translator continues via ML Kit and online fallback.
    }
  }

  Future<void> _prepareMlKitModel() async {
    try {
      _modelManager ??= OnDeviceTranslatorModelManager();
      final thaiCode = TranslateLanguage.thai.bcpCode;
      final enCode = TranslateLanguage.english.bcpCode;

      var hasThai = await _modelManager!.isModelDownloaded(thaiCode);
      var hasEn = await _modelManager!.isModelDownloaded(enCode);

      if (!hasThai || !hasEn) {
        modelStatus.value = TranslationModelStatus.downloading;
        if (!hasEn) {
          hasEn = await _modelManager!.downloadModel(
            enCode,
            isWifiRequired: false,
          );
        }
        if (!hasThai) {
          hasThai = await _modelManager!.downloadModel(
            thaiCode,
            isWifiRequired: false,
          );
        }
      }

      if (hasThai && hasEn) {
        _mlTranslator ??= OnDeviceTranslator(
          sourceLanguage: TranslateLanguage.english,
          targetLanguage: TranslateLanguage.thai,
        );
        modelStatus.value = TranslationModelStatus.ready;
      } else {
        modelStatus.value = TranslationModelStatus.offlineFallback;
      }
    } catch (_) {
      modelStatus.value = TranslationModelStatus.offlineFallback;
    }
  }

  Future<void> retryModelDownload() async {
    if (modelStatus.value == TranslationModelStatus.downloading) return;
    modelStatus.value = TranslationModelStatus.checking;
    await _prepareMlKitModel();
  }

  /// Streams local/on-device translation immediately (<10ms when cached/offline),
  /// then yields an enriched entry with IPA & examples if online lookup succeeds.
  Stream<VocabEntry> translateWordStream(
    String rawWord, {
    bool enrichOnline = true,
  }) async* {
    final display = rawWord.trim();
    final key = display.toLowerCase();
    if (key.isEmpty) {
      yield const VocabEntry(
        word: '',
        thaiMeaning: '',
        source: 'พจนานุกรมในเครื่อง',
      );
      return;
    }

    final cached = _getCached(key);
    if (cached != null) {
      yield cached;
      if (!enrichOnline || cached.phonetic != null) return;
    }

    await initialize();

    // 1. Instant bundled dictionary lookup (0 ms).
    final core = _coreDict[key];
    if (core != null) {
      final entry = VocabEntry(
        word: display,
        thaiMeaning: (core['th'] as String?) ?? '',
        phonetic: core['ipa'] as String?,
        partOfSpeech: core['pos'] as String?,
        exampleSentence: core['example'] as String?,
        source: 'พจนานุกรมในเครื่อง',
      );
      _putCache(key, entry);
      yield entry;
      return;
    }

    // 2. Fast on-device ML Kit translation.
    String? thaiTranslation;
    var sourceLabel = 'แปลออฟไลน์';
    if (modelStatus.value == TranslationModelStatus.ready &&
        _mlTranslator != null) {
      try {
        final translated = (await _mlTranslator!.translateText(key)).trim();
        if (translated.isNotEmpty && translated.toLowerCase() != key) {
          thaiTranslation = translated;
        }
      } catch (_) {}
    }

    if (thaiTranslation != null) {
      final fastEntry = VocabEntry(
        word: display,
        thaiMeaning: thaiTranslation,
        source: sourceLabel,
      );
      _putCache(key, fastEntry);
      yield fastEntry;

      if (!enrichOnline) return;
      final dictInfo = await _fetchEnglishDictionary(key);
      if (dictInfo != null) {
        final enriched = fastEntry.copyWith(
          phonetic: dictInfo.phonetic,
          partOfSpeech: dictInfo.partOfSpeech,
          englishDefinition: dictInfo.definition,
          exampleSentence: dictInfo.example,
        );
        _putCache(key, enriched);
        yield enriched;
      }
      return;
    }

    // 3. Fallback when offline Thai model is unavailable: parallel free APIs.
    final resolved = await translateWord(display, enrichOnline: enrichOnline);
    yield resolved;
  }

  /// One-shot translation with in-flight deduplication and bounded cache.
  Future<VocabEntry> translateWord(
    String rawWord, {
    bool enrichOnline = true,
  }) {
    final display = rawWord.trim();
    final key = display.toLowerCase();
    if (key.isEmpty) {
      return Future.value(
        const VocabEntry(
          word: '',
          thaiMeaning: '',
          source: 'พจนานุกรมในเครื่อง',
        ),
      );
    }

    final cached = _getCached(key);
    if (cached != null) {
      return Future.value(cached);
    }

    return _inFlight.putIfAbsent(key, () async {
      try {
        final result = await _resolveWord(
          display,
          key,
          enrichOnline: enrichOnline,
        );
        _putCache(key, result);
        return result;
      } finally {
        _inFlight.remove(key);
      }
    });
  }

  /// Translates a list of words concurrently in bounded chunks.
  Future<Map<String, VocabEntry>> translateBatch(
    List<String> words, {
    int concurrency = 4,
    bool enrichOnline = false,
  }) async {
    await initialize();
    final results = <String, VocabEntry>{};
    final queue = <String>[];
    final seen = <String>{};
    for (final w in words) {
      final trimmed = w.trim();
      final key = trimmed.toLowerCase();
      if (key.isNotEmpty && seen.add(key)) {
        queue.add(trimmed);
      }
    }

    for (var i = 0; i < queue.length; i += concurrency) {
      final chunk = queue.sublist(
        i,
        (i + concurrency).clamp(0, queue.length),
      );
      final entries = await Future.wait(
        chunk.map((w) => translateWord(w, enrichOnline: enrichOnline)),
      );
      for (final entry in entries) {
        results[entry.normalizedKey] = entry;
      }
    }
    return results;
  }

  Future<VocabEntry> _resolveWord(
    String displayWord,
    String key, {
    required bool enrichOnline,
  }) async {
    await initialize();

    final core = _coreDict[key];
    if (core != null) {
      return VocabEntry(
        word: displayWord,
        thaiMeaning: (core['th'] as String?) ?? '',
        phonetic: core['ipa'] as String?,
        partOfSpeech: core['pos'] as String?,
        exampleSentence: core['example'] as String?,
        source: 'พจนานุกรมในเครื่อง',
      );
    }

    String? thaiTranslation;
    var sourceLabel = 'แปลออฟไลน์';

    if (modelStatus.value == TranslationModelStatus.ready &&
        _mlTranslator != null) {
      try {
        final cleaned = (await _mlTranslator!.translateText(key)).trim();
        if (cleaned.isNotEmpty && cleaned.toLowerCase() != key) {
          thaiTranslation = cleaned;
        }
      } catch (_) {}
    }

    final dictFuture = enrichOnline
        ? _fetchEnglishDictionary(key)
        : Future<_DictionaryInfo?>.value(null);
    final onlineThaiFuture = thaiTranslation == null
        ? _fetchFreeOnlineThai(key)
        : Future<String?>.value(null);

    final dictInfo = await dictFuture;
    if (thaiTranslation == null) {
      final onlineThai = await onlineThaiFuture;
      if (onlineThai != null && onlineThai.isNotEmpty) {
        thaiTranslation = onlineThai;
        sourceLabel = 'แปลออนไลน์';
      }
    }

    if (thaiTranslation == null || thaiTranslation.isEmpty) {
      if (dictInfo != null && dictInfo.definition != null) {
        thaiTranslation = 'กำลังเตรียมโมเดลภาษาไทย (ดูคำอธิบายด้านล่าง)';
        sourceLabel = 'พจนานุกรม';
      } else {
        thaiTranslation = 'ยังไม่มีคำแปลออฟไลน์';
        sourceLabel = 'ออฟไลน์';
      }
    }

    return VocabEntry(
      word: displayWord,
      thaiMeaning: thaiTranslation,
      phonetic: dictInfo?.phonetic,
      partOfSpeech: dictInfo?.partOfSpeech,
      englishDefinition: dictInfo?.definition,
      exampleSentence: dictInfo?.example,
      source: sourceLabel,
    );
  }

  VocabEntry? _getCached(String key) {
    final existing = _memoryCache.remove(key);
    if (existing != null) {
      _memoryCache[key] = existing;
    }
    return existing;
  }

  void _putCache(String key, VocabEntry entry) {
    _memoryCache.remove(key);
    if (_memoryCache.length >= _maxCacheEntries) {
      _memoryCache.remove(_memoryCache.keys.first);
    }
    _memoryCache[key] = entry;
  }

  Future<String?> _fetchFreeOnlineThai(String word) async {
    try {
      final uri = Uri.https('api.mymemory.translated.net', '/get', {
        'q': word,
        'langpair': 'en|th',
      });
      final res = await _http.get(uri).timeout(const Duration(seconds: 4));
      if (res.statusCode != 200) return null;
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final data = json['responseData'] as Map<String, dynamic>?;
      final translated = (data?['translatedText'] as String?)?.trim();
      if (translated == null ||
          translated.isEmpty ||
          translated.toLowerCase() == word.toLowerCase()) {
        return null;
      }
      return translated;
    } catch (_) {
      return null;
    }
  }

  Future<_DictionaryInfo?> _fetchEnglishDictionary(String word) async {
    try {
      final uri = Uri.https(
        'api.dictionaryapi.dev',
        '/api/v2/entries/en/$word',
      );
      final res = await _http.get(uri).timeout(const Duration(seconds: 4));
      if (res.statusCode != 200) return null;
      final list = jsonDecode(res.body);
      if (list is! List || list.isEmpty) return null;

      final first = list.first as Map<String, dynamic>;
      String? phonetic = (first['phonetic'] as String?)?.trim();
      if (phonetic == null || phonetic.isEmpty) {
        final phonetics = first['phonetics'] as List<dynamic>?;
        if (phonetics != null) {
          for (final item in phonetics) {
            if (item is Map<String, dynamic>) {
              final text = (item['text'] as String?)?.trim();
              if (text != null && text.isNotEmpty) {
                phonetic = text;
                break;
              }
            }
          }
        }
      }

      String? partOfSpeech;
      String? definition;
      String? example;

      final meanings = first['meanings'] as List<dynamic>?;
      if (meanings != null && meanings.isNotEmpty) {
        final firstMeaning = meanings.first as Map<String, dynamic>;
        partOfSpeech = firstMeaning['partOfSpeech'] as String?;
        final defs = firstMeaning['definitions'] as List<dynamic>?;
        if (defs != null && defs.isNotEmpty) {
          final firstDef = defs.first as Map<String, dynamic>;
          definition = firstDef['definition'] as String?;
          example = firstDef['example'] as String?;
        }
      }

      return _DictionaryInfo(
        phonetic: phonetic,
        partOfSpeech: partOfSpeech,
        definition: definition,
        example: example,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> dispose() async {
    await _mlTranslator?.close();
    modelStatus.dispose();
    _http.close();
  }
}

class _DictionaryInfo {
  const _DictionaryInfo({
    this.phonetic,
    this.partOfSpeech,
    this.definition,
    this.example,
  });

  final String? phonetic;
  final String? partOfSpeech;
  final String? definition;
  final String? example;
}
