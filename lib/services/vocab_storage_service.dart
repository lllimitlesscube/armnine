import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/scanned_word.dart';

/// Local persistent storage for bookmarked vocabulary cards.
class VocabStorageService extends ChangeNotifier {
  static const String _storageKey = 'smart_study_saved_vocab_v1';

  final List<VocabEntry> _items = [];
  bool _loaded = false;

  List<VocabEntry> get items => List.unmodifiable(_items);

  Future<void> loadAll() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw) as List<dynamic>;
      _items
        ..clear()
        ..addAll(
          decoded
              .whereType<Map<String, dynamic>>()
              .map(VocabEntry.fromJson),
        );
      notifyListeners();
    } catch (_) {
      // Keep empty list if prefs fail.
    }
  }

  bool isSaved(String word) {
    final key = word.trim().toLowerCase();
    return _items.any((e) => e.normalizedKey == key);
  }

  Future<bool> toggleSave(VocabEntry entry) async {
    await loadAll();
    final key = entry.normalizedKey;
    final existingIdx = _items.indexWhere((e) => e.normalizedKey == key);
    if (existingIdx >= 0) {
      _items.removeAt(existingIdx);
      await _persist();
      notifyListeners();
      return false;
    } else {
      _items.insert(0, entry.copyWith(savedAt: DateTime.now()));
      await _persist();
      notifyListeners();
      return true;
    }
  }

  Future<void> remove(String word) async {
    await loadAll();
    final key = word.trim().toLowerCase();
    _items.removeWhere((e) => e.normalizedKey == key);
    await _persist();
    notifyListeners();
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(_items.map((e) => e.toJson()).toList());
      await prefs.setString(_storageKey, encoded);
    } catch (_) {}
  }
}
