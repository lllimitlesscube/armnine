const STORAGE_KEY = 'smart_study_saved_vocab_web_v1';

/**
 * คลังคำศัพท์ที่บันทึกไว้ในเครื่องด้วย localStorage (หรือรับ storage
 * จำลองเข้ามาสำหรับการรัน Unit Test)
 */
export class VocabStorageService {
  constructor(storage = null) {
    this._storage = storage || (typeof globalThis.localStorage !== 'undefined' ? globalThis.localStorage : null);
    this._items = [];
    this._loaded = false;
  }

  loadAll() {
    if (this._loaded) return this._items;
    this._loaded = true;
    if (!this._storage) return this._items;
    try {
      const raw = this._storage.getItem(STORAGE_KEY);
      if (!raw) return this._items;
      const parsed = JSON.parse(raw);
      if (Array.isArray(parsed)) {
        this._items = parsed.filter((x) => x && typeof x.word === 'string');
      }
    } catch {
      this._items = [];
    }
    return this._items;
  }

  get items() {
    this.loadAll();
    return this._items;
  }

  isSaved(word) {
    const key = (word || '').trim().toLowerCase();
    if (!key) return false;
    return this.items.some((e) => e.word.trim().toLowerCase() === key);
  }

  toggleSave(entry) {
    this.loadAll();
    const key = (entry?.word || '').trim().toLowerCase();
    if (!key) return false;

    const idx = this._items.findIndex((e) => e.word.trim().toLowerCase() === key);
    if (idx >= 0) {
      this._items.splice(idx, 1);
      this._persist();
      return false;
    }

    this._items.unshift({
      ...entry,
      savedAt: new Date().toISOString(),
    });
    this._persist();
    return true;
  }

  remove(word) {
    this.loadAll();
    const key = (word || '').trim().toLowerCase();
    this._items = this._items.filter((e) => e.word.trim().toLowerCase() !== key);
    this._persist();
  }

  search(query) {
    const q = (query || '').trim().toLowerCase();
    if (!q) return this.items;
    return this.items.filter(
      (item) =>
        item.word.toLowerCase().includes(q) ||
        (item.thaiMeaning || '').toLowerCase().includes(q)
    );
  }

  _persist() {
    if (!this._storage) return;
    try {
      this._storage.setItem(STORAGE_KEY, JSON.stringify(this._items));
    } catch {
      // ข้ามข้อผิดพลาดกรณีพื้นที่เก็บข้อมูลเต็มโดยไม่ให้แอปค้าง
    }
  }
}
