import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_study_vocab/services/translation_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('TranslationService resolves bundled core dictionary immediately', () async {
    final mockClient = MockClient((_) async => http.Response('{}', 404));
    final service = TranslationService(httpClient: mockClient);

    final results = await service.translateWordStream('Algorithm').toList();
    expect(results, isNotEmpty);
    expect(results.first.word, 'Algorithm');
    expect(results.first.thaiMeaning, contains('อัลกอริทึม'));
    expect(results.first.source, 'พจนานุกรมในเครื่อง');
  });

  test('TranslationService.translateBatch translates unique words concurrently',
      () async {
    final mockClient = MockClient((request) async {
      if (request.url.host == 'api.mymemory.translated.net') {
        return http.Response(
          jsonEncode({
            'responseData': {'translatedText': 'ตัวอย่าง'},
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });
    final service = TranslationService(httpClient: mockClient);

    final batch = await service.translateBatch(
      ['Algorithm', 'algorithm', 'Vocabulary'],
      concurrency: 2,
    );
    expect(batch.keys, containsAll(['algorithm', 'vocabulary']));
    expect(batch.length, 2);
    expect(batch['vocabulary']?.thaiMeaning, contains('คำศัพท์'));
  });
}
