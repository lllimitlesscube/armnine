import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_study_vocab/main.dart';
import 'package:smart_study_vocab/models/scanned_word.dart';
import 'package:smart_study_vocab/services/tts_service.dart';
import 'package:smart_study_vocab/services/vocab_storage_service.dart';
import 'package:smart_study_vocab/widgets/vocab_detail_card.dart';

void main() {
  testWidgets('VocabDetailCard renders darkOverlay and editorialLight variants',
      (tester) async {
    final storage = VocabStorageService();
    final tts = TtsService();
    addTearDown(storage.dispose);

    const entry = VocabEntry(
      word: 'Vocabulary',
      thaiMeaning: 'คำศัพท์',
      phonetic: '/vəˈkæb.jə.lər.i/',
      partOfSpeech: 'noun',
      source: 'พจนานุกรมในเครื่อง',
    );

    await tester.pumpWidget(
      SmartStudyApp(
        homeOverride: Scaffold(
          body: Column(
            children: [
              VocabDetailCard(
                entry: entry,
                isLoading: false,
                isSaved: false,
                variant: VocabCardVariant.darkOverlay,
                onSpeak: () => tts.speak('Vocabulary'),
                onToggleSave: () {},
              ),
              VocabDetailCard(
                entry: entry,
                isLoading: false,
                isSaved: true,
                variant: VocabCardVariant.editorialLight,
                onSpeak: () => tts.speak('Vocabulary'),
                onToggleSave: () {},
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Vocabulary'), findsNWidgets(2));
    expect(find.text('คำศัพท์'), findsNWidgets(2));
    expect(find.text('noun'), findsNWidgets(2));
  });
}
