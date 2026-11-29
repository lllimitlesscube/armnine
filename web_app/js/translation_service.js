const MAX_CACHE_ENTRIES = 500;

/**
 * 2-layer free English -> Thai dictionary & translation service:
 * 1. Instant 0ms lookup in curated `data/vocab_core.json`.
 * 2. Free online Thai translation (MyMemory) + English dictionary (DictionaryAPI)
 *    with bounded LRU memory caching and concurrent batching.
 */
export class TranslationService {
  constructor({ fetchImpl = null, coreData = null } = {}) {
    this._fetch = fetchImpl || ((...args) => globalThis.fetch(...args));
    this._coreDict = new Map();
    this._cache = new Map();
    this._inFlight = new Map();
    this._initialized = false;

    if (coreData && typeof coreData === 'object') {
      this._loadObject(coreData);
      this._initialized = true;
    }
  }

  _loadObject(obj) {
    for (const [k, v] of Object.entries(obj)) {
      if (v && typeof v === 'object') {
        this._coreDict.set(k.toLowerCase(), v);
      }
    }
  }

  async initialize(dataUrl = 'data/vocab_core.json') {
    if (this._initialized) return;
    this._initialized = true;
    try {
      const res = await this._fetch(dataUrl);
      if (!res.ok) return;
      const json = await res.json();
      this._loadObject(json);
    } catch {
      // Continue cleanly with online lookup only.
    }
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
   * Progressive lookup: emits local dictionary entry immediately (0ms) or
   * invokes [onUpdate] as online Thai translation & English dictionary resolve.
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
      if (!enrichOnline || cached.phonetic) return cached;
    }

    await this.initialize();

    const core = this._coreDict.get(key);
    if (core) {
      const entry = {
        word: display,
        thaiMeaning: core.th || '',
        phonetic: core.ipa || null,
        partOfSpeech: core.pos || null,
        englishDefinition: null,
        exampleSentence: core.example || null,
        source: 'พจนานุกรมในเครื่อง',
      };
      this._putCache(key, entry);
      onUpdate?.(entry);
      return entry;
    }

    const resolved = await this.translateWord(display, { enrichOnline });
    onUpdate?.(resolved);
    return resolved;
  }

  async translateWord(rawWord, { enrichOnline = true } = {}) {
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

        const core = this._coreDict.get(key);
        if (core) {
          const entry = {
            word: display,
            thaiMeaning: core.th || '',
            phonetic: core.ipa || null,
            partOfSpeech: core.pos || null,
            englishDefinition: null,
            exampleSentence: core.example || null,
            source: 'พจนานุกรมในเครื่อง',
          };
          this._putCache(key, entry);
          return entry;
        }

        const [onlineThai, dictInfo] = await Promise.all([
          this._fetchOnlineThai(key),
          enrichOnline ? this._fetchDictionary(key) : Promise.resolve(null),
        ]);

        let thaiMeaning = onlineThai;
        let source = 'แปลออนไลน์';

        if (!thaiMeaning) {
          if (dictInfo?.definition) {
            thaiMeaning = 'ดูคำอธิบายภาษาอังกฤษด้านล่าง (ออฟไลน์)';
            source = 'พจนานุกรม';
          } else {
            thaiMeaning = 'ไม่พบคำแปล (ต้องเชื่อมต่ออินเทอร์เน็ตสำหรับคำศัพท์ใหม่)';
            source = 'ออฟไลน์';
          }
        }

        const entry = {
          word: display,
          thaiMeaning,
          phonetic: dictInfo?.phonetic || null,
          partOfSpeech: dictInfo?.partOfSpeech || null,
          englishDefinition: dictInfo?.definition || null,
          exampleSentence: dictInfo?.example || null,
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

  async translateBatch(words, { concurrency = 4, enrichOnline = false } = {}) {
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
        chunk.map((w) => this.translateWord(w, { enrichOnline }))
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

  async _fetchOnlineThai(word) {
    try {
      const url = `https://api.mymemory.translated.net/get?q=${encodeURIComponent(word)}&langpair=en|th`;
      const res = await this._fetchWithTimeout(url, 4000);
      if (!res.ok) return null;
      const json = await res.json();
      const translated = json?.responseData?.translatedText?.trim();
      if (!translated || translated.toLowerCase() === word.toLowerCase()) {
        return null;
      }
      return translated;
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
