import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../models/scanned_word.dart';
import '../services/translation_service.dart';
import '../services/tts_service.dart';
import '../services/vocab_storage_service.dart';
import '../theme/app_theme.dart';
import '../utils/vocab_extractor.dart';
import '../widgets/vocab_detail_card.dart';
import '../widgets/word_overlay_painter.dart';

/// Displays a frozen camera photo, gallery image, or printed textbook sample
/// with header-only image dimension inspection and concurrent batch translation.
class CapturedScanScreen extends StatefulWidget {
  const CapturedScanScreen({
    super.key,
    required this.translationService,
    required this.ttsService,
    required this.storageService,
    this.imagePath,
    this.demoMode = false,
  });

  final String? imagePath;
  final bool demoMode;
  final TranslationService translationService;
  final TtsService ttsService;
  final VocabStorageService storageService;

  @override
  State<CapturedScanScreen> createState() => _CapturedScanScreenState();
}

class _CapturedScanScreenState extends State<CapturedScanScreen> {
  final TextRecognizer _textRecognizer = TextRecognizer(
    script: TextRecognitionScript.latin,
  );
  final ValueNotifier<OverlayFrameData> _overlayData = ValueNotifier(
    const OverlayFrameData(),
  );

  bool _scanning = true;
  String? _error;
  Size _imageSize = Size.zero;
  List<ScannedWord> _allWords = const [];
  List<ScannedWord> _uniqueWords = const [];
  String? _selectedNormalized;
  VocabEntry? _selectedEntry;
  bool _loadingSelection = false;
  final Map<String, VocabEntry> _batchTranslated = {};
  bool _batchTranslating = false;
  StreamSubscription<VocabEntry>? _activeTranslationSub;

  @override
  void initState() {
    super.initState();
    widget.storageService.addListener(_onStorageChanged);
    if (widget.demoMode) {
      _loadDemoPage();
    } else {
      _scanPhoto();
    }
  }

  @override
  void dispose() {
    _activeTranslationSub?.cancel();
    widget.storageService.removeListener(_onStorageChanged);
    _overlayData.dispose();
    _textRecognizer.close();
    super.dispose();
  }

  void _onStorageChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadDemoPage() async {
    const sampleWords = [
      'computer',
      'vision',
      'algorithm',
      'recognize',
      'vocabulary',
      'comprehension',
      'translate',
      'pronunciation',
      'knowledge',
      'research',
      'efficient',
      'practice',
    ];
    final words = sampleWords
        .map(
          (w) => ScannedWord(
            text: w,
            normalized: w,
            boundingBox: Rect.zero,
            lineText: w,
          ),
        )
        .toList();

    setState(() {
      _scanning = false;
      _allWords = words;
      _uniqueWords = words;
    });
    _selectWord(words.first);
  }

  Future<void> _scanPhoto() async {
    final path = widget.imagePath;
    if (path == null) {
      setState(() {
        _scanning = false;
        _error = 'ไม่พบไฟล์ภาพสำหรับสแกน';
      });
      return;
    }

    try {
      // Read width & height from image header without decoding full pixels.
      final buffer = await ui.ImmutableBuffer.fromFilePath(path);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final decodedSize = Size(
        descriptor.width.toDouble(),
        descriptor.height.toDouble(),
      );
      descriptor.dispose();
      buffer.dispose();

      final inputImage = InputImage.fromFilePath(path);
      final recognized = await _textRecognizer.processImage(inputImage);
      final extracted = VocabExtractor.extractFromRecognizedText(recognized);
      final unique = VocabExtractor.uniqueWords(extracted);

      if (!mounted) return;
      _overlayData.value = OverlayFrameData(
        words: extracted,
        imageSize: decodedSize,
        selectedNormalized: unique.isNotEmpty ? unique.first.normalized : null,
      );
      setState(() {
        _scanning = false;
        _imageSize = decodedSize;
        _allWords = extracted;
        _uniqueWords = unique;
      });

      if (unique.isNotEmpty) {
        _selectWord(unique.first);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _scanning = false;
        _error = 'ไม่สามารถอ่านข้อความจากภาพได้: $e';
      });
    }
  }

  void _selectWord(ScannedWord word) {
    HapticFeedback.selectionClick();
    _activeTranslationSub?.cancel();

    _overlayData.value = _overlayData.value.copyWith(
      selectedNormalized: word.normalized,
    );
    setState(() {
      _selectedNormalized = word.normalized;
      _loadingSelection = true;
      _selectedEntry = _batchTranslated[word.normalized];
    });

    _activeTranslationSub = widget.translationService
        .translateWordStream(word.text, enrichOnline: true)
        .listen(
          (entry) {
            if (!mounted || _selectedNormalized != word.normalized) return;
            setState(() {
              _selectedEntry = entry;
              _batchTranslated[word.normalized] = entry;
              _loadingSelection = false;
            });
          },
          onDone: () {
            if (mounted && _selectedNormalized == word.normalized) {
              setState(() => _loadingSelection = false);
            }
          },
        );
  }

  Future<void> _translateAllWords() async {
    if (_batchTranslating || _uniqueWords.isEmpty) return;
    setState(() => _batchTranslating = true);

    final pending = _uniqueWords
        .take(30)
        .where((w) => !_batchTranslated.containsKey(w.normalized))
        .map((w) => w.text)
        .toList();

    final translated = await widget.translationService.translateBatch(
      pending,
      concurrency: 4,
      enrichOnline: false,
    );

    if (!mounted) return;
    setState(() {
      _batchTranslated.addAll(translated);
      _batchTranslating = false;
    });
  }

  void _handleImageTap(TapUpDetails details, Size widgetSize) {
    if (_allWords.isEmpty || _imageSize == Size.zero) return;
    for (final word in _allWords) {
      final mapped = VocabExtractor.mapImageRectToWidgetRect(
        word.boundingBox,
        _imageSize,
        widgetSize,
        cover: false,
      );
      if (mapped.inflate(8).contains(details.localPosition)) {
        _selectWord(word);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selectedEntry;
    final isSaved =
        selected != null && widget.storageService.isSaved(selected.word);

    return Scaffold(
      backgroundColor: AppTheme.paperBackground,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back, size: 22),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          widget.demoMode ? 'หน้าหนังสือตัวอย่าง' : 'ผลการสแกนหน้ากระดาษ',
        ),
        actions: [
          if (_uniqueWords.isNotEmpty)
            TextButton(
              onPressed: _batchTranslating ? null : _translateAllWords,
              child: _batchTranslating
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: AppTheme.oxfordNavy,
                      ),
                    )
                  : const Text(
                      'แปลทั้งหมด',
                      style: TextStyle(
                        color: AppTheme.oxfordNavy,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            flex: 5,
            child: Container(
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              decoration: BoxDecoration(
                color: widget.demoMode
                    ? AppTheme.paperSurface
                    : AppTheme.opticalBlack,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.paperBorder),
              ),
              clipBehavior: Clip.antiAlias,
              child: _scanning
                  ? const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppTheme.oxfordNavy,
                          ),
                          SizedBox(height: 12),
                          Text(
                            'กำลังตรวจจับข้อความในภาพ...',
                            style: TextStyle(
                              color: AppTheme.inkSecondary,
                              fontSize: 13.5,
                            ),
                          ),
                        ],
                      ),
                    )
                  : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: AppTheme.inkSecondary),
                        ),
                      ),
                    )
                  : widget.demoMode
                  ? _buildSampleAcademicPage()
                  : _buildPhotoWithOverlay(),
            ),
          ),
          if (selected != null || _loadingSelection)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: VocabDetailCard(
                entry: selected,
                isLoading: _loadingSelection,
                isSaved: isSaved,
                compact: true,
                variant: VocabCardVariant.editorialLight,
                onSpeak: () {
                  if (selected != null) {
                    widget.ttsService.speak(selected.word);
                  }
                },
                onToggleSave: () async {
                  if (selected != null) {
                    await widget.storageService.toggleSave(selected);
                  }
                },
              ),
            ),
          Expanded(
            flex: 4,
            child: Container(
              decoration: const BoxDecoration(
                color: AppTheme.paperSurface,
                border: Border(top: BorderSide(color: AppTheme.paperBorder)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Row(
                      children: [
                        Text(
                          'คำศัพท์ที่ตรวจพบ (${_uniqueWords.length})',
                          style: const TextStyle(
                            color: AppTheme.inkPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        const Spacer(),
                        const Text(
                          'แตะคำเพื่อดูคำแปล',
                          style: TextStyle(
                            color: AppTheme.inkSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1, color: AppTheme.paperBorder),
                  Expanded(
                    child: _uniqueWords.isEmpty
                        ? const Center(
                            child: Text(
                              'ไม่พบคำศัพท์ภาษาอังกฤษในภาพ ลองถ่ายให้ชัดและมีแสงสว่างเพียงพอ',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: AppTheme.inkSecondary,
                                fontSize: 13.5,
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.only(bottom: 24),
                            itemCount: _uniqueWords.length,
                            separatorBuilder: (_, _) => const Divider(
                              height: 1,
                              indent: 16,
                              color: AppTheme.paperBorder,
                            ),
                            itemBuilder: (context, index) {
                              final word = _uniqueWords[index];
                              final translated =
                                  _batchTranslated[word.normalized];
                              final isSelected =
                                  word.normalized == _selectedNormalized;
                              final wordSaved = widget.storageService.isSaved(
                                word.text,
                              );

                              return ListTile(
                                dense: true,
                                tileColor: isSelected
                                    ? AppTheme.paperBackground
                                    : null,
                                onTap: () => _selectWord(word),
                                title: Text(
                                  word.text,
                                  style: TextStyle(
                                    color: isSelected
                                        ? AppTheme.oxfordNavy
                                        : AppTheme.inkPrimary,
                                    fontWeight: isSelected
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    fontSize: 15,
                                  ),
                                ),
                                subtitle: Text(
                                  translated?.thaiMeaning ?? 'แตะเพื่อแปลคำนี้',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: translated != null
                                        ? AppTheme.oxfordNavy
                                        : AppTheme.inkSecondary,
                                    fontSize: 13,
                                  ),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      icon: const Icon(
                                        CupertinoIcons.speaker_2,
                                        size: 18,
                                        color: AppTheme.inkSecondary,
                                      ),
                                      onPressed: () =>
                                          widget.ttsService.speak(word.text),
                                    ),
                                    if (wordSaved)
                                      const Icon(
                                        CupertinoIcons.bookmark_fill,
                                        size: 15,
                                        color: AppTheme.goldLight,
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPhotoWithOverlay() {
    return RepaintBoundary(
      child: InteractiveViewer(
        minScale: 1.0,
        maxScale: 4.0,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = Size(constraints.maxWidth, constraints.maxHeight);
            return GestureDetector(
              onTapUp: (details) => _handleImageTap(details, size),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.file(
                    File(widget.imagePath!),
                    fit: BoxFit.contain,
                    cacheWidth: 1600,
                  ),
                  CustomPaint(
                    painter: WordOverlayPainter(
                      listenable: _overlayData,
                      cover: false,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildSampleAcademicPage() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'SECTION 4.2 · OPTICAL CHARACTER RECOGNITION',
            style: TextStyle(
              color: AppTheme.inkSecondary,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Mobile Computer Vision in Language Study',
            style: TextStyle(
              color: AppTheme.inkPrimary,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 12),
          Text.rich(
            TextSpan(
              style: const TextStyle(
                color: AppTheme.inkPrimary,
                fontSize: 14.5,
                height: 1.75,
              ),
              children: [
                const TextSpan(text: 'Modern '),
                _interactiveSpan('computer'),
                const TextSpan(text: ' '),
                _interactiveSpan('vision'),
                const TextSpan(text: ' relies on an on-device '),
                _interactiveSpan('algorithm'),
                const TextSpan(text: ' to '),
                _interactiveSpan('recognize'),
                const TextSpan(text: ' printed '),
                _interactiveSpan('vocabulary'),
                const TextSpan(text: ' directly from textbooks. Fast lookup improves reading '),
                _interactiveSpan('comprehension'),
                const TextSpan(text: ' because students can '),
                _interactiveSpan('translate'),
                const TextSpan(text: ' unfamiliar terms and hear accurate '),
                _interactiveSpan('pronunciation'),
                const TextSpan(text: ' without breaking focus. Applying '),
                _interactiveSpan('research'),
                const TextSpan(text: ' in an '),
                _interactiveSpan('efficient'),
                const TextSpan(text: ' mobile workflow builds lasting '),
                _interactiveSpan('knowledge'),
                const TextSpan(text: ' through daily '),
                _interactiveSpan('practice'),
                const TextSpan(text: '.'),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'แตะคำที่ขีดเส้นใต้ในย่อหน้าเพื่อดูคำแปลภาษาไทยและฟังเสียงอ่าน',
            style: TextStyle(
              color: AppTheme.inkSecondary,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  InlineSpan _interactiveSpan(String word) {
    final isSelected = word == _selectedNormalized;
    final match = _uniqueWords.firstWhere(
      (w) => w.normalized == word,
      orElse: () => ScannedWord(
        text: word,
        normalized: word,
        boundingBox: Rect.zero,
        lineText: word,
      ),
    );

    return TextSpan(
      text: word,
      style: TextStyle(
        color: isSelected ? AppTheme.oxfordNavy : AppTheme.inkPrimary,
        fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
        backgroundColor: isSelected
            ? AppTheme.goldDark.withValues(alpha: 0.30)
            : AppTheme.paperBackground,
        decoration: TextDecoration.underline,
        decorationColor: isSelected ? AppTheme.oxfordNavy : AppTheme.goldLight,
        decorationThickness: isSelected ? 2.0 : 1.2,
      ),
      recognizer: TapGestureRecognizer()..onTap = () => _selectWord(match),
    );
  }
}
