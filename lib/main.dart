import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/scanner_home_screen.dart';
import 'services/translation_service.dart';
import 'services/tts_service.dart';
import 'services/vocab_storage_service.dart';
import 'theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setSystemUIOverlayStyle(AppTheme.darkStatusBar);
  runApp(const SmartStudyApp());
}

class SmartStudyApp extends StatefulWidget {
  const SmartStudyApp({
    super.key,
    this.homeOverride,
  });

  final Widget? homeOverride;

  @override
  State<SmartStudyApp> createState() => _SmartStudyAppState();
}

class _SmartStudyAppState extends State<SmartStudyApp> {
  late final TranslationService _translationService;
  late final TtsService _ttsService;
  late final VocabStorageService _storageService;

  @override
  void initState() {
    super.initState();
    _translationService = TranslationService();
    _ttsService = TtsService();
    _storageService = VocabStorageService();
  }

  @override
  void dispose() {
    _translationService.dispose();
    _ttsService.stop();
    _storageService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Smart Study Vocab',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      home: widget.homeOverride ??
          ScannerHomeScreen(
            translationService: _translationService,
            ttsService: _ttsService,
            storageService: _storageService,
          ),
    );
  }
}
