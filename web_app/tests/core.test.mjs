import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

import { VocabStorageService } from '../js/storage_service.js';
import {
  expandSlangForSentence,
  lemmatizeCandidates,
  parseGoogleTranslateResponse,
  pickBestMyMemoryTranslation,
  TranslationService,
} from '../js/translation_service.js';
import {
  computeBrightnessGain,
  computeCoverCropRect,
  extractWordsFromOcr,
  mapBrightnessToHardwareEv,
  mapImageRectToElementRect,
  mapTapToNormalizedVideoPoint,
  normalizeWord,
  pickCenterWord,
  preprocessGrayscaleRgba,
  uniqueWords,
} from '../js/vocab_extractor.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const coreJsonPath = path.resolve(__dirname, '../data/vocab_core.json');
const lexitronJsonPath = path.resolve(__dirname, '../data/lexitron_en_th.json');
const slangJsonPath = path.resolve(__dirname, '../data/slang_en_th.json');
const coreJson = JSON.parse(fs.readFileSync(coreJsonPath, 'utf8'));
const lexitronJson = JSON.parse(fs.readFileSync(lexitronJsonPath, 'utf8'));
const slangJson = JSON.parse(fs.readFileSync(slangJsonPath, 'utf8'));

test('normalizeWord cleans punctuation and rejects noise', () => {
  assert.equal(normalizeWord('"(Algorithm),"'), 'algorithm');
  assert.equal(normalizeWord('well-known.'), 'well-known');
  assert.equal(normalizeWord("student's"), "student's");
  assert.equal(normalizeWord('12345'), null);
  assert.equal(normalizeWord('a'), null);
  assert.equal(normalizeWord('foo--bar'), null);
});

test('extractWordsFromOcr filters low confidence and deduplicates', () => {
  const words = extractWordsFromOcr([
    { text: 'Chapter', confidence: 92, bbox: { x0: 10, y0: 10, x1: 90, y1: 30 } },
    { text: 'Noise', confidence: 20, bbox: { x0: 10, y0: 40, x1: 60, y1: 60 } },
    { text: 'chapter.', confidence: 88, bbox: { x0: 10, y0: 70, x1: 90, y1: 90 } },
    { text: 'Vision', confidence: 95, bbox: { x0: 100, y0: 70, x1: 180, y1: 90 } },
  ]);

  assert.deepEqual(
    words.map((w) => w.normalized),
    ['chapter', 'chapter', 'vision']
  );
  assert.deepEqual(
    uniqueWords(words).map((w) => w.normalized),
    ['chapter', 'vision']
  );
});

test('pickCenterWord prefers word containing crop center', () => {
  const words = extractWordsFromOcr([
    { text: 'Edge', confidence: 90, bbox: { x0: 10, y0: 10, x1: 50, y1: 30 } },
    { text: 'Target', confidence: 90, bbox: { x0: 180, y0: 80, x1: 260, y1: 120 } },
  ]);
  const picked = pickCenterWord(words, 400, 200);
  assert.equal(picked?.normalized, 'target');
});

test('computeCoverCropRect handles object-fit cover scaling accurately', () => {
  const crop = computeCoverCropRect(1280, 720, 390, 844, {
    left: 0.14,
    top: 0.30,
    width: 0.72,
    height: 0.16,
  });
  assert.ok(crop.sx >= 0 && crop.sy >= 0);
  assert.ok(crop.sw > 0 && crop.sh > 0);
  assert.ok(crop.sx + crop.sw <= 1280);
  assert.ok(crop.sy + crop.sh <= 720);
});

test('mapImageRectToElementRect projects contain & cover boxes accurately', () => {
  const contain = mapImageRectToElementRect(
    { x0: 100, y0: 200, x1: 300, y1: 300 },
    1000,
    1000,
    500,
    1000,
    false
  );
  assert.ok(Math.abs(contain.left - 50) < 0.01);
  assert.ok(Math.abs(contain.top - 350) < 0.01);
  assert.ok(Math.abs(contain.width - 100) < 0.01);
});

test('mapTapToNormalizedVideoPoint maps center and edges under cover fit', () => {
  const center = mapTapToNormalizedVideoPoint(195, 422, 390, 844, 1280, 720);
  assert.ok(Math.abs(center.x - 0.5) < 0.01);
  assert.ok(Math.abs(center.y - 0.5) < 0.01);

  const clamped = mapTapToNormalizedVideoPoint(-50, 9999, 390, 844, 1280, 720);
  assert.ok(clamped.x >= 0 && clamped.x <= 1);
  assert.ok(clamped.y >= 0 && clamped.y <= 1);
});

test('computeBrightnessGain and mapBrightnessToHardwareEv compute expected bounds', () => {
  assert.equal(computeBrightnessGain(0), 1);
  assert.ok(Math.abs(computeBrightnessGain(1) - 1.65) < 0.001);
  assert.ok(Math.abs(computeBrightnessGain(-1) - 0.55) < 0.001);
  assert.equal(computeBrightnessGain(3), 1.65);

  assert.equal(mapBrightnessToHardwareEv(0, -2, 2, 0.25), 0);
  assert.equal(mapBrightnessToHardwareEv(1, -2, 2, 0.25), 2);
  assert.equal(mapBrightnessToHardwareEv(-1, -2, 2, 0.25), -2);
  assert.equal(mapBrightnessToHardwareEv(0.3, -2, 2, 0.5), 0.5);
});

test('lemmatizeCandidates produces base forms for inflected words', () => {
  assert.ok(lemmatizeCandidates('studies').includes('study'));
  assert.ok(lemmatizeCandidates('focused').includes('focus'));
  assert.ok(lemmatizeCandidates('running').includes('run'));
  assert.ok(lemmatizeCandidates('cameras').includes('camera'));
  assert.ok(lemmatizeCandidates('attached').includes('attach'));
});

test('pickBestMyMemoryTranslation rejects garbage abbreviations and corrupted TM tags', () => {
  const realPayload = {
    responseData: { translatedText: 'ร.' },
    matches: [
      { segment: 'real', translation: 'ร.', quality: 74, match: 0.99, 'created-by': 'MateCat' },
      { segment: 'Real', translation: 'จริง', quality: 0, match: 0.97, 'created-by': 'MateCat' },
    ],
  };
  assert.equal(pickBestMyMemoryTranslation('Real', realPayload), 'จริง');

  const focusPayload = {
    responseData: { translatedText: 'ได้รับโฟกัสNAME OF TRANSLATORS' },
    matches: [
      { segment: 'focus', translation: 'ได้รับโฟกัสNAME OF TRANSLATORS', quality: 0, match: 1, 'created-by': 'Public_Corpora' },
      { segment: 'focus', translation: 'โฟกัส', quality: 74, match: 0.98, 'created-by': 'MateCat' },
    ],
  };
  assert.equal(pickBestMyMemoryTranslation('focus', focusPayload), 'โฟกัส');
});

test('TranslationService resolves LEXiTRON entries and lemmatized forms accurately', async () => {
  const service = new TranslationService({
    coreData: coreJson,
    lexitronData: lexitronJson,
    slangData: slangJson,
    fetchImpl: async () => ({ ok: false, json: async () => ({}) }),
  });

  const realRes = await service.translateWord('Real', { enrichOnline: false });
  assert.equal(realRes.thaiMeaning, 'แท้จริง, มีตัวตน, จริงใจ');
  assert.equal(realRes.partOfSpeech, 'adj');
  assert.equal(realRes.source, 'พจนานุกรม LEXiTRON');

  const attachedRes = await service.translateWord('Attached', { enrichOnline: false });
  assert.ok(attachedRes.thaiMeaning.length >= 2);
  assert.equal(attachedRes.source, 'พจนานุกรม LEXiTRON');
});

test('preprocessGrayscaleRgba auto-inverts dark images and keeps light images uninverted', () => {
  const darkBuf = new Uint8ClampedArray([
    10, 10, 10, 255,
    240, 240, 240, 255,
    12, 12, 12, 255,
    15, 15, 15, 255,
  ]);
  const darkRes = preprocessGrayscaleRgba(darkBuf, { autoInvert: true });
  assert.equal(darkRes.inverted, true);
  assert.ok(darkBuf[0] > 200);
  assert.ok(darkBuf[4] < 40);

  const lightBuf = new Uint8ClampedArray([
    240, 240, 240, 255,
    20, 20, 20, 255,
    245, 245, 245, 255,
    235, 235, 235, 255,
  ]);
  const lightRes = preprocessGrayscaleRgba(lightBuf, { autoInvert: true });
  assert.equal(lightRes.inverted, false);
  assert.ok(lightBuf[0] > 200);
  assert.ok(lightBuf[4] < 40);
});

test('Slang dictionary resolves rn, bro, nah, dont, wa, laew accurately and expands sentences', async () => {
  const service = new TranslationService({
    coreData: coreJson,
    lexitronData: lexitronJson,
    slangData: slangJson,
    fetchImpl: async () => ({ ok: false, json: async () => ({}) }),
  });

  for (const w of ['rn', 'bro', 'ngl', 'tbh', 'sus', 'nah', 'dont', 'wa', 'laew']) {
    const res = await service.translateWord(w);
    assert.equal(res.source, 'สแลงและคำย่อสมัยใหม่');
    assert.ok(res.thaiMeaning.length >= 2);
  }

  const expanded = expandSlangForSentence('bro what are you doing rn', service._slangDict);
  assert.equal(expanded, 'bro what are you doing right now');
});

test('parseGoogleTranslateResponse parses neural + dt=bd senses and TranslationService upgrades cleanly', async () => {
  const parsed = parseGoogleTranslateResponse('bright', [
    [['สว่าง', 'bright']],
    [['adjective', ['สว่าง', 'สดใส', 'ฉลาด']]],
  ]);
  assert.equal(parsed?.thaiMeaning, 'สว่าง, สดใส, ฉลาด');
  assert.equal(parsed?.partOfSpeech, 'adjective');

  const garbage = parseGoogleTranslateResponse('rn', [[['ร', 'rn']]]);
  assert.equal(garbage, null);

  const service = new TranslationService({
    coreData: coreJson,
    lexitronData: lexitronJson,
    slangData: slangJson,
    fetchImpl: async (url) => {
      if (String(url).includes('translate.googleapis.com')) {
        return {
          ok: true,
          json: async () => [
            [['จริง', 'real']],
            [['adjective', ['จริง', 'แท้จริง']]],
          ],
        };
      }
      return { ok: false, json: async () => ({}) };
    },
  });

  const updates = [];
  await service.lookupProgressive('Real', (e) => updates.push(e));
  assert.equal(updates.length, 2);
  assert.equal(updates[0].source, 'พจนานุกรม LEXiTRON');
  assert.equal(updates[1].source, 'Google Translate');
  assert.ok(updates[1].thaiMeaning.includes('จริง'));
});

test('TranslationService resolves bundled vocab_core and batches concurrently', async () => {
  const service = new TranslationService({
    coreData: coreJson,
    lexitronData: lexitronJson,
    slangData: slangJson,
    fetchImpl: async (url) => {
      if (String(url).includes('mymemory')) {
        return {
          ok: true,
          json: async () => ({ responseData: { translatedText: 'ทดสอบ' } }),
        };
      }
      return { ok: false, json: async () => ({}) };
    },
  });

  const updates = [];
  await service.lookupProgressive('Algorithm', (e) => updates.push(e));
  assert.ok(updates.length >= 1);
  assert.ok(updates[0].thaiMeaning.includes('อัลกอริทึม'));
  assert.equal(updates[0].source, 'พจนานุกรมในเครื่อง');

  const batch = await service.translateBatch(['Algorithm', 'algorithm', 'Vocabulary'], {
    concurrency: 2,
  });
  assert.equal(batch.size, 2);
  assert.ok(batch.get('vocabulary')?.thaiMeaning.includes('คำศัพท์'));
});

test('VocabStorageService saves, searches, and removes entries cleanly', () => {
  const memory = new Map();
  const mockStorage = {
    getItem: (k) => memory.get(k) ?? null,
    setItem: (k, v) => memory.set(k, v),
  };
  const storage = new VocabStorageService(mockStorage);

  const saved = storage.toggleSave({ word: 'Vision', thaiMeaning: 'การมองเห็น' });
  assert.equal(saved, true);
  assert.equal(storage.isSaved('vision'), true);
  assert.equal(storage.search('การมอง').length, 1);

  storage.remove('Vision');
  assert.equal(storage.isSaved('vision'), false);
  assert.equal(storage.items.length, 0);
});
