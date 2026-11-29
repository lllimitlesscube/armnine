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

/// 4-layer English -> Thai vocabulary translator:
/// 1. Curated academic dictionary (`assets/vocab_core.json`, 0ms, IPA + examples).
/// 2. Full NECTEC LEXiTRON English-Thai dictionary (`assets/lexitron_en_th.json`, 0ms).
/// 3. Google ML Kit On-Device Translator (`en` -> `th`).
/// 4. Sanitized MyMemory online fallback + DictionaryAPI enrichment.
class TranslationService {
  TranslationService({http.Client? httpClient})
    : _http = httpClient ?? http.Client();

  static const int _maxCacheEntries = 500;
  static final RegExp _thaiCharsRegex = RegExp(r'[\u0E00-\u0E7F]');
  static final RegExp _uppercaseGarbageRegex = RegExp(r'[A-Z]{3,}');
  static final RegExp _urlRegex = RegExp(r'https?://|www\.', caseSensitive: false);

  final http.Client _http;
  final Map<String, Map<String, dynamic>> _coreDict = {};
  final Map<String, List<String>> _lexitronDict = {};
  final LinkedHashMap<String, VocabEntry> _memoryCache = LinkedHashMap();
  final Map<String, Future<VocabEntry>> _inFlight = {};

  final ValueNotifier<TranslationModelStatus> modelStatus = ValueNotifier(
    TranslationModelStatus.checking,
  );

  OnDeviceTranslator? _mlTranslator;
  OnDeviceTranslatorModelManager? _modelManager;
  bool _initialized = false;

  /// Generates ordered base-word candidates for inflected English forms.
  static List<String> lemmatizeCandidates(String word) {
    final w = word.trim().toLowerCase();
    if (w.isEmpty) return const [];
    final candidates = <String>[w];
    void add(String c) {
      if (c.length >= 2 && !candidates.contains(c)) {
        candidates.add(c);
      }
    }

    if (w.endsWith("'s") || w.endsWith("’s")) {
      add(w.substring(0, w.length - 2));
    }
    if (w.endsWith('ies') && w.length > 4) {
      add('${w.substring(0, w.length - 3)}y');
    }
    if (w.endsWith('ves') && w.length > 4) {
      add('${w.substring(0, w.length - 3)}f');
      add('${w.substring(0, w.length - 3)}fe');
    }
    if (w.endsWith('es') && w.length > 3) {
      add(w.substring(0, w.length - 2));
      add(w.substring(0, w.length - 1));
    } else if (w.endsWith('s') && !w.endsWith('ss') && w.length > 3) {
      add(w.substring(0, w.length - 1));
    }
    if (w.endsWith('ied') && w.length > 4) {
      add('${w.substring(0, w.length - 3)}y');
    }
    if (w.endsWith('ed') && w.length > 4) {
      final stem = w.substring(0, w.length - 2);
      add(stem);
      add('${stem}e');
      if (stem.length >= 3 && stem[stem.length - 1] == stem[stem.length - 2]) {
        add(stem.substring(0, stem.length - 1));
      }
    }
    if (w.endsWith('ing') && w.length > 5) {
      final stem = w.substring(0, w.length - 3);
      add(stem);
      add('${stem}e');
      if (stem.length >= 3 && stem[stem.length - 1] == stem[stem.length - 2]) {
        add(stem.substring(0, stem.length - 1));
      }
    }
    if (w.endsWith('iest') && w.length > 5) {
      add('${w.substring(0, w.length - 4)}y');
    } else if (w.endsWith('est') && w.length > 4) {
      add(w.substring(0, w.length - 3));
      add('${w.substring(0, w.length - 3)}e');
    }
    if (w.endsWith('ier') && w.length > 4) {
      add('${w.substring(0, w.length - 3)}y');
    } else if (w.endsWith('er') && w.length > 4) {
      add(w.substring(0, w.length - 2));
      add('${w.substring(0, w.length - 2)}e');
    }
    if (w.endsWith('ly') && w.length > 4) {
      add(w.substring(0, w.length - 2));
      add('${w.substring(0, w.length - 2)}le');
    }
    return candidates;
  }

  static String? pickBestMyMemoryTranslation(
    String word,
    Map<String, dynamic> payload,
  ) {
    final candidates = <_MyMemoryCandidate>[];
    final matches = payload['matches'];
    if (matches is List) {
      for (final m in matches) {
        if (m is Map<String, dynamic>) {
          final text = _sanitizeThai(m['translation'] as String? ?? '');
          candidates.add(
            _MyMemoryCandidate(
              text: text,
              segment: (m['segment'] as String? ?? '').trim(),
              quality: (m['quality'] as num?)?.toDouble() ?? 0,
              match: (m['match'] as num?)?.toDouble() ?? 0,
              createdBy: (m['created-by'] as String? ?? ''),
            ),
          );
        }
      }
    }

    final data = payload['responseData'] as Map<String, dynamic>?;
    final topText = _sanitizeThai(data?['translatedText'] as String? ?? '');
    if (topText.isNotEmpty) {
      candidates.add(
        _MyMemoryCandidate(
          text: topText,
          segment: word,
          quality: 50,
          match: 0.9,
          createdBy: 'top',
        ),
      );
    }

    String? bestText;
    var bestScore = double.negativeInfinity;
    final targetLower = word.trim().toLowerCase();

    for (final c in candidates) {
      if (_isGarbageThai(word, c.text)) continue;
      var score = c.match * 100 + c.quality * 0.4;
      if (c.segment.toLowerCase() == targetLower) score += 20;
      if (c.createdBy == 'MT!' || c.createdBy.toLowerCase() == 'microsoft') {
        score += 35;
      }
      if (c.text.length <= 36) score += 15;
      if (c.text.length > 80) score -= 25;

      if (score > bestScore) {
        bestScore = score;
        bestText = c.text;
      }
    }
    return bestText;
  }

  static String _sanitizeThai(String raw) {
    var s = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    final openCount = '('.allMatches(s).length;
    final closeCount = ')'.allMatches(s).length;
    if (closeCount > openCount) {
      s = s.replaceAll(RegExp(r'\)+$'), '').trim();
    } else if (openCount > closeCount) {
      s = s.replaceAll(RegExp(r'^\(+'), '').trim();
    }
    return s;
  }

  static bool _isGarbageThai(String word, String text) {
    if (text.isEmpty) return true;
    if (text.toLowerCase() == word.trim().toLowerCase()) return true;
    if (_uppercaseGarbageRegex.hasMatch(text)) return true;
    if (_urlRegex.hasMatch(text)) return true;
    final thaiCount = _thaiCharsRegex.allMatches(text).length;
    if (thaiCount < 2) return true;
    if (text.endsWith('.') && thaiCount <= 3 && text.length <= 5) return true;
    return false;
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    await Future.wait([
      _loadCoreDictionary(),
      _loadLexitronDictionary(),
    ]);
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
    } catch (_) {}
  }

  Future<void> _loadLexitronDictionary() async {
    try {
      final raw = await rootBundle.loadString('assets/lexitron_en_th.json');
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      for (final entry in decoded.entries) {
        final val = entry.value;
        if (val is List && val.length >= 2) {
          _lexitronDict[entry.key.toLowerCase()] = [
            val[0].toString(),
            val[1].toString(),
          ];
        }
      }
    } catch (_) {}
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

  ({VocabEntry entry, bool needsEnrichment})? _lookupLocalDictionary(
    String display,
    String key,
  ) {
    final candidates = lemmatizeCandidates(key);
    for (final cand in candidates) {
      final core = _coreDict[cand];
      if (core != null) {
        return (
          entry: VocabEntry(
            word: display,
            thaiMeaning: (core['th'] as String?) ?? '',
            phonetic: core['ipa'] as String?,
            partOfSpeech: core['pos'] as String?,
            exampleSentence: core['example'] as String?,
            source: 'พจนานุกรมในเครื่อง',
          ),
          needsEnrichment: false,
        );
      }
    }

    for (final cand in candidates) {
      final lex = _lexitronDict[cand];
      if (lex != null) {
        return (
          entry: VocabEntry(
            word: display,
            thaiMeaning: lex[1],
            partOfSpeech: lex[0],
            source: 'พจนานุกรม LEXiTRON',
          ),
          needsEnrichment: true,
        );
      }
    }
    return null;
  }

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

    final local = _lookupLocalDictionary(display, key);
    if (local != null) {
      _putCache(key, local.entry);
      yield local.entry;
      if (enrichOnline && local.needsEnrichment) {
        final dictInfo = await _fetchEnglishDictionary(key);
        if (dictInfo != null) {
          final enriched = local.entry.copyWith(
            phonetic: dictInfo.phonetic ?? local.entry.phonetic,
            partOfSpeech: local.entry.partOfSpeech ?? dictInfo.partOfSpeech,
            englishDefinition: dictInfo.definition,
            exampleSentence: dictInfo.example,
          );
          _putCache(key, enriched);
          yield enriched;
        }
      }
      return;
    }

    String? thaiTranslation;
    if (modelStatus.value == TranslationModelStatus.ready &&
        _mlTranslator != null) {
      try {
        final translated = (await _mlTranslator!.translateText(key)).trim();
        if (translated.isNotEmpty && !_isGarbageThai(key, translated)) {
          thaiTranslation = translated;
        }
      } catch (_) {}
    }

    if (thaiTranslation != null) {
      final fastEntry = VocabEntry(
        word: display,
        thaiMeaning: thaiTranslation,
        source: 'แปลออฟไลน์',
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

    final resolved = await translateWord(display, enrichOnline: enrichOnline);
    yield resolved;
  }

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

    final local = _lookupLocalDictionary(displayWord, key);
    if (local != null) {
      if (!enrichOnline || !local.needsEnrichment) {
        return local.entry;
      }
      final dictInfo = await _fetchEnglishDictionary(key);
      if (dictInfo != null) {
        return local.entry.copyWith(
          phonetic: dictInfo.phonetic ?? local.entry.phonetic,
          partOfSpeech: local.entry.partOfSpeech ?? dictInfo.partOfSpeech,
          englishDefinition: dictInfo.definition,
          exampleSentence: dictInfo.example,
        );
      }
      return local.entry;
    }

    String? thaiTranslation;
    var sourceLabel = 'แปลออฟไลน์';

    if (modelStatus.value == TranslationModelStatus.ready &&
        _mlTranslator != null) {
      try {
        final cleaned = (await _mlTranslator!.translateText(key)).trim();
        if (cleaned.isNotEmpty && !_isGarbageThai(key, cleaned)) {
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
        thaiTranslation = 'ดูคำอธิบายภาษาอังกฤษด้านล่าง';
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
      return pickBestMyMemoryTranslation(word, json);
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

class _MyMemoryCandidate {
  const _MyMemoryCandidate({
    required this.text,
    required this.segment,
    required this.quality,
    required this.match,
    required this.createdBy,
  });

  final String text;
  final String segment;
  final double quality;
  final double match;
  final String createdBy;
}
