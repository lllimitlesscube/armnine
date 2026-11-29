import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../models/scanned_word.dart';
import '../services/tts_service.dart';
import '../services/vocab_storage_service.dart';
import '../theme/app_theme.dart';

/// Editorial Light Paper vocabulary notebook with iOS inset-grouped list,
/// real-time search, pronunciation playback, and swipe-to-remove.
class SavedVocabScreen extends StatefulWidget {
  const SavedVocabScreen({
    super.key,
    required this.storageService,
    required this.ttsService,
  });

  final VocabStorageService storageService;
  final TtsService ttsService;

  @override
  State<SavedVocabScreen> createState() => _SavedVocabScreenState();
}

class _SavedVocabScreenState extends State<SavedVocabScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    widget.storageService.addListener(_onChanged);
    widget.storageService.loadAll();
  }

  @override
  void dispose() {
    widget.storageService.removeListener(_onChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.storageService.items;
    final trimmedQuery = _query.trim().toLowerCase();
    final filtered = trimmedQuery.isEmpty
        ? all
        : all.where((item) {
            return item.word.toLowerCase().contains(trimmedQuery) ||
                item.thaiMeaning.toLowerCase().contains(trimmedQuery);
          }).toList();

    return Scaffold(
      backgroundColor: AppTheme.paperBackground,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back, size: 22),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('คลังคำศัพท์ที่บันทึก'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Text(
                '${all.length} คำ',
                style: const TextStyle(
                  color: AppTheme.inkSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: CupertinoSearchTextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _query = v),
              placeholder: 'ค้นหาคำศัพท์ หรือคำแปลภาษาไทย',
              backgroundColor: AppTheme.paperSurface,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              borderRadius: BorderRadius.circular(12),
              style: const TextStyle(
                color: AppTheme.inkPrimary,
                fontSize: 14.5,
              ),
              placeholderStyle: const TextStyle(
                color: AppTheme.inkSecondary,
                fontSize: 14.5,
              ),
            ),
          ),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            CupertinoIcons.book,
                            size: 42,
                            color: AppTheme.inkSecondary,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            all.isEmpty
                                ? 'ยังไม่มีคำศัพท์ที่บันทึก'
                                : 'ไม่พบคำศัพท์ที่ค้นหา',
                            style: const TextStyle(
                              color: AppTheme.inkPrimary,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'สแกนคำศัพท์จากกล้องแล้วแตะไอคอน Bookmark เพื่อเก็บไว้ทบทวน',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppTheme.inkSecondary,
                              fontSize: 13.5,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 28),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final item = filtered[index];
                      final isFirst = index == 0;
                      final isLast = index == filtered.length - 1;
                      return _InsetVocabRow(
                        entry: item,
                        isFirst: isFirst,
                        isLast: isLast,
                        onSpeak: () => widget.ttsService.speak(item.word),
                        onDelete: () => widget.storageService.remove(item.word),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _InsetVocabRow extends StatelessWidget {
  const _InsetVocabRow({
    required this.entry,
    required this.isFirst,
    required this.isLast,
    required this.onSpeak,
    required this.onDelete,
  });

  final VocabEntry entry;
  final bool isFirst;
  final bool isLast;
  final VoidCallback onSpeak;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.vertical(
      top: isFirst ? const Radius.circular(14) : Radius.zero,
      bottom: isLast ? const Radius.circular(14) : Radius.zero,
    );

    return ClipRRect(
      borderRadius: radius,
      child: Dismissible(
        key: ValueKey(entry.normalizedKey),
        direction: DismissDirection.endToStart,
        onDismissed: (_) => onDelete(),
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 20),
          color: AppTheme.destructive,
          child: const Icon(CupertinoIcons.trash, color: Colors.white, size: 20),
        ),
        child: Container(
          decoration: BoxDecoration(
            color: AppTheme.paperSurface,
            border: Border(
              top: isFirst
                  ? const BorderSide(color: AppTheme.paperBorder)
                  : BorderSide.none,
              left: const BorderSide(color: AppTheme.paperBorder),
              right: const BorderSide(color: AppTheme.paperBorder),
              bottom: BorderSide(
                color: AppTheme.paperBorder,
                width: isLast ? 1.0 : 0.6,
              ),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(16, 13, 10, 13),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        Text(
                          entry.word,
                          style: const TextStyle(
                            color: AppTheme.inkPrimary,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                          ),
                        ),
                        if (entry.partOfSpeech != null &&
                            entry.partOfSpeech!.isNotEmpty)
                          Text(
                            entry.partOfSpeech!,
                            style: const TextStyle(
                              color: AppTheme.inkSecondary,
                              fontSize: 12.5,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        if (entry.phonetic != null &&
                            entry.phonetic!.isNotEmpty)
                          Text(
                            entry.phonetic!,
                            style: const TextStyle(
                              color: AppTheme.inkSecondary,
                              fontSize: 12.5,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      entry.thaiMeaning,
                      style: const TextStyle(
                        color: AppTheme.oxfordNavy,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (entry.exampleSentence != null &&
                        entry.exampleSentence!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        '“${entry.exampleSentence!}”',
                        style: const TextStyle(
                          color: AppTheme.inkSecondary,
                          fontSize: 12.5,
                          fontStyle: FontStyle.italic,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                onPressed: onSpeak,
                icon: const Icon(
                  CupertinoIcons.speaker_2,
                  color: AppTheme.oxfordNavy,
                  size: 19,
                ),
                tooltip: 'ฟังเสียงอ่าน',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
