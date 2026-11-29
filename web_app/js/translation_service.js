const MAX_CACHE_ENTRIES = 500;
const THAI_CHAR_REGEX = /[\u0E00-\u0E7F]/g;
const UPPERCASE_GARBAGE_REGEX = /[A-Z]{3,}/;
const URL_REGEX = /https?:\/\/|www\./i;

/**
 * Generates ordered base-word candidates for inflected English forms
 * (e.g. `attached` -> `attach`, `studies` -> `study`, `focused` -> `focus`).
 */
export function lemmatizeCandidates(word) {
  const w = (word || '').trim().toLowerCase();
  if (!w) return [];
  const candidates = [w];
  const add = (c) => {
    if (c && c.length >= 2 && !candidates.includes(c)) {
      candidates.push(c);
    }
  };

  if (w.endsWith("'s") || w.endsWith("’s")) {
    add(w.slice(0, -2));
  }
  if (w.endsWith('ies') && w.length > 4) {
    add(`${w.slice(0, -3)}y`);
  }
  if (w.endsWith('ves') && w.length > 4) {
    add(`${w.slice(0, -3)}f`);
    add(`${w.slice(0, -3)}fe`);
  }
  if (w.endsWith('es') && w.length > 3) {
    add(w.slice(0, -2));
    add(w.slice(0, -1));
  } else if (w.endsWith('s') && !w.endsWith('ss') && w.length > 3) {
    add(w.slice(0, -1));
  }
  if (w.endsWith('ied') && w.length > 4) {
    add(`${w.slice(0, -3)}y`);
  }
  if (w.endsWith('ed') && w.length > 4) {
    const stem = w.slice(0, -2);
    add(stem);
    add(`${stem}e`);
    if (stem.length >= 3 && stem[stem.length - 1] === stem[stem.length - 2]) {
      add(stem.slice(0, -1));
    }
  }
  if (w.endsWith('ing') && w.length > 5) {
    const stem = w.slice(0, -3);
    add(stem);
    add(`${stem}e`);
    if (stem.length >= 3 && stem[stem.length - 1] === stem[stem.length - 2]) {
      add(stem.slice(0, -1));
    }
  }
  if (w.endsWith('iest') && w.length > 5) {
    add(`${w.slice(0, -4)}y`);
  } else if (w.endsWith('est') && w.length > 4) {
    add(w.slice(0, -3));
    add(`${w.slice(0, -3)}e`);
  }
  if (w.endsWith('ier') && w.length > 4) {
    add(`${w.slice(0, -3)}y`);
  } else if (w.endsWith('er') && w.length > 4) {
    add(w.slice(0, -2));
    add(`${w.slice(0, -2)}e`);
  }
  if (w.endsWith('ly') && w.length > 4) {
    add(w.slice(0, -2));
    add(`${w.slice(0, -2)}le`);
  }
  return candidates;
}

function sanitizeThaiCandidate(text) {
  if (typeof text !== 'string') return '';
  let s = text.replace(/\s+/g, ' ').trim();
  const openCount = (s.match(/\(/g) || []).length;
  const closeCount = (s.match(/\)/g) || []).length;
  if (closeCount > openCount) {
    s = s.replace(/\)+$/g, '').trim();
  } else if (openCount > closeCount) {
    s = s.replace(/^\(+/g, '').trim();
  }
  return s;
}

function isGarbageThai(word, text) {
  if (!text) return true;
  if (text.toLowerCase() === (word || '').trim().toLowerCase()) return true;
  if (UPPERCASE_GARBAGE_REGEX.test(text)) return true;
  if (URL_REGEX.test(text)) return true;
  const thaiMatches = text.match(THAI_CHAR_REGEX);
  const thaiCount = thaiMatches ? thaiMatches.length : 0;
  if (thaiCount < 2) return true;
  if (text.endsWith('.') && thaiCount <= 3 && text.length <= 5) return true;
  return false;
}

/**
 * Parses Google Translate's `translate_a/single?client=gtx&dt=t&dt=bd` payload
 * into `{ thaiMeaning, partOfSpeech }`, rejecting 1-char abbreviations or
 * echoed input strings.
 */
export function parseGoogleTranslateResponse(sourceText, payload, { isSentence = false } = {}) {
  if (!Array.isArray(payload) || !Array.isArray(payload[0])) return null;

  const primary = payload[0]
    .map((seg) => (Array.isArray(seg) && typeof seg[0] === 'string' ? seg[0] : ''))
    .join('')
    .replace(/\s+/g, ' ')
    .trim();

  let partOfSpeech = null;
  const meanings = [];
  const seen = new Set();

  const pushMeaning = (raw) => {
    const clean = sanitizeThaiCandidate(raw);
    if (!clean) return;
    if (isSentence) {
      if (clean.toLowerCase() === (sourceText || '').trim().toLowerCase()) return;
      if (!(clean.match(THAI_CHAR_REGEX)?.length >= 1)) return;
    } else if (isGarbageThai(sourceText, clean)) {
      return;
    }
    if (!seen.has(clean)) {
      seen.add(clean);
      meanings.push(clean);
    }
  };

  pushMeaning(primary);

  if (!isSentence && Array.isArray(payload[1])) {
    for (const group of payload[1]) {
      if (!Array.isArray(group)) continue;
      if (!partOfSpeech && typeof group[0] === 'string' && group[0].trim()) {
        partOfSpeech = group[0].trim();
      }
      if (Array.isArray(group[1])) {
        for (const alt of group[1]) {
          if (typeof alt === 'string') {
            pushMeaning(alt);
            if (meanings.length >= 3) break;
          }
        }
      }
      if (meanings.length >= 3) break;
    }
  }

  if (meanings.length === 0) return null;
  return {
    thaiMeaning: meanings.slice(0, 3).join(', '),
    partOfSpeech,
  };
}

/**
 * Expands texting abbreviations in a full sentence using [slangDict]
 * (e.g. `"bro what are you doing rn"` -> `"bro what are you doing right now"`).
 */
export function expandSlangForSentence(sentence, slangDict) {
  if (typeof sentence !== 'string' || !sentence.trim()) return '';
  if (!slangDict || typeof slangDict.get !== 'function') return sentence.trim();
  return sentence
    .trim()
    .replace(/\b[a-zA-Z']+\b/g, (token) => {
      const entry = slangDict.get(token.toLowerCase());
      return entry?.expand ? entry.expand : token;
    });
}

/**
 * Scores MyMemory `matches` and `responseData.translatedText`, filtering out
 * corrupted TM strings (e.g. `NAME OF TRANSLATORS`, abbreviations like `ร.`).
 */
export function pickBestMyMemoryTranslation(word, payload) {
  if (!payload || typeof payload !== 'object') return null;

  const candidates = [];
  if (Array.isArray(payload.matches)) {
    for (const m of payload.matches) {
      if (!m || typeof m.translation !== 'string') continue;
      candidates.push({
        text: sanitizeThaiCandidate(m.translation),
        segment: typeof m.segment === 'string' ? m.segment.trim() : '',
        quality: Number(m.quality) || 0,
        match: Number(m.match) || 0,
        createdBy: String(m['created-by'] || ''),
      });
    }
  }
  const topText = payload?.responseData?.translatedText;
  if (typeof topText === 'string') {
    candidates.push({
      text: sanitizeThaiCandidate(topText),
      segment: word,
      quality: 50,
      match: 0.9,
      createdBy: 'top',
    });
  }

  let bestText = null;
  let bestScore = -Infinity;
  const targetLower = (word || '').trim().toLowerCase();

  for (const c of candidates) {
    if (isGarbageThai(word, c.text)) continue;
    let score = c.match * 100 + c.quality * 0.4;
    if (c.segment.toLowerCase() === targetLower) score += 20;
    if (c.createdBy === 'MT!' || c.createdBy.toLowerCase() === 'microsoft') {
      score += 35;
    }
    if (c.text.length <= 36) score += 15;
    if (c.text.length > 80) score -= 25;
    if (/[0-9]\./.test(c.text)) score -= 20;

    if (score > bestScore) {
      bestScore = score;
      bestText = c.text;
    }
  }
  return bestText;
}

/**
 * Google-Translate-Plus English -> Thai translation service:
 * 1. Modern slang & texting dictionary (`data/slang_en_th.json`, 0ms, accurate for `rn`, `bro`, `ngl`, `tbh`, etc.).
 * 2. Instant offline dictionary (`data/vocab_core.json` + 35k `data/lexitron_en_th.json`, 0ms).
 * 3. Live Google Translate neural engine (`translate.googleapis.com`, CORS `*`) + DictionaryAPI IPA/examples,
 *    with sanitized MyMemory fallback.
 */
export class TranslationService {
  constructor({
    fetchImpl = null,
    coreData = null,
    lexitronData = null,
    slangData = null,
  } = {}) {
    this._fetch = fetchImpl || ((...args) => globalThis.fetch(...args));
    this._slangDict = new Map();
    this._coreDict = new Map();
    this._lexitronDict = new Map();
    this._cache = new Map();
    this._inFlight = new Map();
    this._initialized = false;

    if (slangData && typeof slangData === 'object') {
      this._loadSlangObject(slangData);
    }
    if (coreData && typeof coreData === 'object') {
      this._loadCoreObject(coreData);
    }
    if (lexitronData && typeof lexitronData === 'object') {
      this._loadLexitronObject(lexitronData);
    }
    if (coreData && lexitronData && slangData) {
      this._initialized = true;
    }
  }

  _loadSlangObject(obj) {
    for (const [k, v] of Object.entries(obj)) {
      if (v && typeof v === 'object') {
        this._slangDict.set(k.toLowerCase(), v);
      }
    }
  }

  _loadCoreObject(obj) {
    for (const [k, v] of Object.entries(obj)) {
      if (v && typeof v === 'object') {
        this._coreDict.set(k.toLowerCase(), v);
      }
    }
  }

  _loadLexitronObject(obj) {
    for (const [k, v] of Object.entries(obj)) {
      if (Array.isArray(v) && v.length >= 2) {
        this._lexitronDict.set(k.toLowerCase(), v);
      }
    }
  }

  async initialize(
    coreUrl = 'data/vocab_core.json',
    lexitronUrl = 'data/lexitron_en_th.json',
    slangUrl = 'data/slang_en_th.json'
  ) {
    if (this._initialized) return;
    this._initialized = true;
    await Promise.all([
      this._slangDict.size === 0 ? this._fetchJsonInto(slangUrl, (j) => this._loadSlangObject(j)) : Promise.resolve(),
      this._coreDict.size === 0 ? this._fetchJsonInto(coreUrl, (j) => this._loadCoreObject(j)) : Promise.resolve(),
      this._lexitronDict.size === 0 ? this._fetchJsonInto(lexitronUrl, (j) => this._loadLexitronObject(j)) : Promise.resolve(),
    ]);
  }

  async _fetchJsonInto(url, loader) {
    try {
      const res = await this._fetch(url);
      if (!res.ok) return;
      const json = await res.json();
      loader(json);
    } catch {
      // Continue cleanly if offline.
    }
  }

  _lookupLocalDictionary(display, key) {
    const slang = this._slangDict.get(key);
    if (slang) {
      return {
        isSlang: true,
        entry: {
          word: display,
          thaiMeaning: slang.th || '',
          phonetic: null,
          partOfSpeech: slang.pos || 'slang',
          englishDefinition: null,
          exampleSentence: null,
          source: 'สแลงและคำย่อสมัยใหม่',
        },
      };
    }

    const candidates = lemmatizeCandidates(key);
    for (const cand of candidates) {
      const core = this._coreDict.get(cand);
      if (core) {
        return {
          isSlang: false,
          entry: {
            word: display,
            thaiMeaning: core.th || '',
            phonetic: core.ipa || null,
            partOfSpeech: core.pos || null,
            englishDefinition: null,
            exampleSentence: core.example || null,
            source: 'พจนานุกรมในเครื่อง',
          },
        };
      }
    }

    for (const cand of candidates) {
      const lex = this._lexitronDict.get(cand);
      if (lex) {
        return {
          isSlang: false,
          entry: {
            word: display,
            thaiMeaning: lex[1] || '',
            phonetic: null,
            partOfSpeech: lex[0] || null,
            englishDefinition: null,
            exampleSentence: null,
            source: 'พจนานุกรม LEXiTRON',
          },
        };
      }
    }

    return null;
  }

  _getCached(key) {
    if (!this._cache.has(key)) return null;
    const value = this._cache.get(key);
    this._cache.delete(key);
    this._cache.set(key, value);
    return value;
  }

  _putCache(key, entry) {
    if (this._cache.has(key)) {
      this._cache.delete(key);
    } else if (this._cache.size >= MAX_CACHE_ENTRIES) {
      const oldestKey = this._cache.keys().next().value;
      if (oldestKey !== undefined) {
        this._cache.delete(oldestKey);
      }
    }
    this._cache.set(key, entry);
  }

  /**
   * Emits instant local/slang dictionary translation immediately (0ms), then
   * upgrades with Google Translate neural translation & IPA phonetics when online.
   */
  async lookupProgressive(rawWord, onUpdate, { enrichOnline = true } = {}) {
    const display = (rawWord || '').trim();
    const key = display.toLowerCase();
    if (!key) {
      const empty = { word: '', thaiMeaning: '', source: 'พจนานุกรมในเครื่อง' };
      onUpdate?.(empty);
      return empty;
    }

    const cached = this._getCached(key);
    if (cached) {
      onUpdate?.(cached);
      if (!enrichOnline || cached.source === 'Google Translate' || cached.source === 'สแลงและคำย่อสมัยใหม่') {
        return cached;
      }
    }

    await this.initialize();

    const local = this._lookupLocalDictionary(display, key);
    if (local) {
      this._putCache(key, local.entry);
      onUpdate?.(local.entry);

      if (local.isSlang || !enrichOnline) {
        return local.entry;
      }

      // Upgrade in background with Google Translate neural meaning + DictionaryAPI IPA.
      const [googleRes, dictInfo] = await Promise.all([
        this._fetchGoogleTranslate(key),
        local.entry.phonetic ? Promise.resolve(null) : this._fetchDictionary(key),
      ]);

      const upgraded = {
        ...local.entry,
        thaiMeaning: googleRes?.thaiMeaning || local.entry.thaiMeaning,
        partOfSpeech: local.entry.partOfSpeech || googleRes?.partOfSpeech || dictInfo?.partOfSpeech || null,
        phonetic: local.entry.phonetic || dictInfo?.phonetic || null,
        englishDefinition: local.entry.englishDefinition || dictInfo?.definition || null,
        exampleSentence: local.entry.exampleSentence || dictInfo?.example || null,
        source: googleRes ? 'Google Translate' : local.entry.source,
      };
      this._putCache(key, upgraded);
      onUpdate?.(upgraded);
      return upgraded;
    }

    const resolved = await this.translateWord(display, { enrichOnline });
    onUpdate?.(resolved);
    return resolved;
  }

  async translateWord(rawWord, { enrichOnline = true, useGoogle = true } = {}) {
    const display = (rawWord || '').trim();
    const key = display.toLowerCase();
    if (!key) {
      return { word: '', thaiMeaning: '', source: 'พจนานุกรมในเครื่อง' };
    }

    const cached = this._getCached(key);
    if (cached) return cached;

    if (this._inFlight.has(key)) {
      return this._inFlight.get(key);
    }

    const promise = (async () => {
      try {
        await this.initialize();

        const local = this._lookupLocalDictionary(display, key);
        if (local?.isSlang) {
          this._putCache(key, local.entry);
          return local.entry;
        }

        if (!useGoogle && !enrichOnline && local) {
          this._putCache(key, local.entry);
          return local.entry;
        }

        const [googleRes, dictInfo] = await Promise.all([
          useGoogle ? this._fetchGoogleTranslate(key) : Promise.resolve(null),
          local?.entry.phonetic
            ? Promise.resolve(null)
            : (enrichOnline ? this._fetchDictionary(key) : Promise.resolve(null)),
        ]);

        let thaiMeaning = googleRes?.thaiMeaning || local?.entry.thaiMeaning || null;
        let source = googleRes
          ? 'Google Translate'
          : (local ? local.entry.source : 'แปลออนไลน์');

        if (!thaiMeaning) {
          thaiMeaning = await this._fetchOnlineThaiFallback(key);
        }

        if (!thaiMeaning) {
          if (dictInfo?.definition) {
            thaiMeaning = 'ดูคำอธิบายภาษาอังกฤษด้านล่าง';
            source = 'พจนานุกรม';
          } else {
            thaiMeaning = 'ไม่พบคำแปล (ตรวจสอบอินเทอร์เน็ตหรือสแกนคำหลัก)';
            source = 'ออฟไลน์';
          }
        }

        const entry = {
          word: display,
          thaiMeaning,
          phonetic: local?.entry.phonetic || dictInfo?.phonetic || null,
          partOfSpeech:
            local?.entry.partOfSpeech ||
            googleRes?.partOfSpeech ||
            dictInfo?.partOfSpeech ||
            null,
          englishDefinition: local?.entry.englishDefinition || dictInfo?.definition || null,
          exampleSentence: local?.entry.exampleSentence || dictInfo?.example || null,
          source,
        };
        this._putCache(key, entry);
        return entry;
      } finally {
        this._inFlight.delete(key);
      }
    })();

    this._inFlight.set(key, promise);
    return promise;
  }

  /**
   * Translates a full OCR line/sentence with slang expansion using Google Translate.
   */
  async translateSentence(rawSentence) {
    const trimmed = (rawSentence || '').replace(/\s+/g, ' ').trim();
    if (!trimmed) return null;
    await this.initialize();

    const expanded = expandSlangForSentence(trimmed, this._slangDict);
    const googleRes = await this._fetchGoogleTranslate(expanded, { isSentence: true });
    if (googleRes?.thaiMeaning) {
      return {
        original: trimmed,
        expanded,
        thai: googleRes.thaiMeaning,
        source: 'Google Translate',
      };
    }

    const fallback = await this._fetchOnlineThaiFallback(expanded);
    if (fallback) {
      return {
        original: trimmed,
        expanded,
        thai: fallback,
        source: 'แปลออนไลน์',
      };
    }
    return null;
  }

  async translateBatch(
    words,
    { concurrency = 5, enrichOnline = false, useGoogle = true } = {}
  ) {
    await this.initialize();
    const queue = [];
    const seen = new Set();
    for (const w of words) {
      const trimmed = (w || '').trim();
      const key = trimmed.toLowerCase();
      if (key && !seen.has(key)) {
        seen.add(key);
        queue.push(trimmed);
      }
    }

    const results = new Map();
    for (let i = 0; i < queue.length; i += concurrency) {
      const chunk = queue.slice(i, i + concurrency);
      const entries = await Promise.all(
        chunk.map((w) =>
          this.translateWord(w, { enrichOnline, useGoogle })
        )
      );
      for (const entry of entries) {
        results.set(entry.word.toLowerCase(), entry);
      }
    }
    return results;
  }

  async _fetchWithTimeout(url, timeoutMs = 4000) {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    try {
      return await this._fetch(url, { signal: controller.signal });
    } finally {
      clearTimeout(timer);
    }
  }

  async _fetchGoogleTranslate(text, { isSentence = false } = {}) {
    try {
      const dtParams = isSentence ? 'dt=t' : 'dt=t&dt=bd';
      const url = `https://translate.googleapis.com/translate_a/single?client=gtx&sl=en&tl=th&${dtParams}&q=${encodeURIComponent(text)}`;
      const res = await this._fetchWithTimeout(url, 3800);
      if (!res.ok) return null;
      const json = await res.json();
      return parseGoogleTranslateResponse(text, json, { isSentence });
    } catch {
      return null;
    }
  }

  async _fetchOnlineThaiFallback(word) {
    try {
      const url = `https://api.mymemory.translated.net/get?q=${encodeURIComponent(word)}&langpair=en|th`;
      const res = await this._fetchWithTimeout(url, 4000);
      if (!res.ok) return null;
      const json = await res.json();
      return pickBestMyMemoryTranslation(word, json);
    } catch {
      return null;
    }
  }

  async _fetchDictionary(word) {
    try {
      const url = `https://api.dictionaryapi.dev/api/v2/entries/en/${encodeURIComponent(word)}`;
      const res = await this._fetchWithTimeout(url, 4000);
      if (!res.ok) return null;
      const list = await res.json();
      if (!Array.isArray(list) || list.length === 0) return null;

      const first = list[0];
      let phonetic = first?.phonetic?.trim() || null;
      if (!phonetic && Array.isArray(first?.phonetics)) {
        for (const p of first.phonetics) {
          if (p?.text?.trim()) {
            phonetic = p.text.trim();
            break;
          }
        }
      }

      const firstMeaning = first?.meanings?.[0];
      const firstDef = firstMeaning?.definitions?.[0];
      return {
        phonetic,
        partOfSpeech: firstMeaning?.partOfSpeech || null,
        definition: firstDef?.definition || null,
        example: firstDef?.example || null,
      };
    } catch {
      return null;
    }
  }
}
