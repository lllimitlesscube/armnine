import {
  computeCoverCropRect,
  extractWordsFromOcr,
  pickCenterWord,
  preprocessGrayscaleRgba,
  uniqueWords,
} from './vocab_extractor.js';

/**
 * ระบบอ่านข้อความ OCR บนเบราว์เซอร์ด้วย Tesseract.js บน Web Worker
 * นำ Canvas ที่สร้างไว้กลับมาใช้ซ้ำเพื่อลดการจองหน่วยความจำ และตัดเฉพาะกรอบเล็งตอนสแกนสดให้เร็วบน iPhone
 */
export class OcrEngine {
  constructor() {
    this._worker = null;
    this._initPromise = null;
    this._liveCanvas = document.createElement('canvas');
    this._liveCtx = this._liveCanvas.getContext('2d', { willReadFrequently: true });
    this._pageCanvas = document.createElement('canvas');
    this._pageCtx = this._pageCanvas.getContext('2d', { willReadFrequently: true });
    this._ocrWorkCanvas = document.createElement('canvas');
    this._ocrWorkCtx = this._ocrWorkCanvas.getContext('2d', { willReadFrequently: true });
  }

  async ensureReady(onStatusChange) {
    if (this._worker) return this._worker;
    if (this._initPromise) return this._initPromise;

    this._initPromise = (async () => {
      onStatusChange?.('loading');
      if (!globalThis.Tesseract || typeof globalThis.Tesseract.createWorker !== 'function') {
        onStatusChange?.('unavailable');
        throw new Error('Tesseract.js failed to load');
      }

      const worker = await globalThis.Tesseract.createWorker('eng', 1, {
        logger: () => {},
      });
      this._worker = worker;
      onStatusChange?.('ready');
      return worker;
    })();

    try {
      return await this._initPromise;
    } catch (err) {
      this._initPromise = null;
      throw err;
    }
  }

  /**
   * ตัดเฉพาะพื้นที่กรอบเล็งจาก <video> ปรับความคมชัดแบบเบา
   * แล้วส่งอ่าน OCR โดยไม่ต้องประมวลผลพิกเซลทั้งหน้าจอ
   */
  async recognizeLiveReticle(
    videoEl,
    viewW,
    viewH,
    normReticle,
    { brightnessGain = 1 } = {}
  ) {
    const worker = await this.ensureReady();
    const videoW = videoEl.videoWidth;
    const videoH = videoEl.videoHeight;
    if (!videoW || !videoH) return { words: [], unique: [], target: null };

    const crop = computeCoverCropRect(videoW, videoH, viewW, viewH, normReticle);
    if (crop.sw < 8 || crop.sh < 8) {
      return { words: [], unique: [], target: null };
    }

    const scale = Math.min(1, 480 / crop.sw);
    const outW = Math.max(1, Math.round(crop.sw * scale));
    const outH = Math.max(1, Math.round(crop.sh * scale));

    if (this._liveCanvas.width !== outW || this._liveCanvas.height !== outH) {
      this._liveCanvas.width = outW;
      this._liveCanvas.height = outH;
    }

    this._liveCtx.drawImage(
      videoEl,
      crop.sx,
      crop.sy,
      crop.sw,
      crop.sh,
      0,
      0,
      outW,
      outH
    );

    // กลับสีอัตโนมัติเมื่อหน้าจอมืด + เพิ่มความคมชัดตัวอักษรสำหรับหนังสือและแชต
    const imgData = this._liveCtx.getImageData(0, 0, outW, outH);
    preprocessGrayscaleRgba(imgData.data, {
      brightnessGain,
      autoInvert: true,
    });
    this._liveCtx.putImageData(imgData, 0, 0);

    const result = await worker.recognize(this._liveCanvas);
    const words = extractWordsFromOcr(result?.data?.words || [], 48);
    const unique = uniqueWords(words);
    const target = pickCenterWord(words, outW, outH);
    return { words, unique, target };
  }

  /**
   * อ่านข้อความ OCR ทั้งหน้าจากเฟรมกล้องที่ถ่ายหรือรูปภาพที่อัปโหลด
   */
  async recognizeFullImage(
    source,
    sourceW,
    sourceH,
    { brightnessGain = 1 } = {}
  ) {
    const worker = await this.ensureReady();
    if (!sourceW || !sourceH) {
      return { width: 0, height: 0, words: [], unique: [], dataUrl: '' };
    }

    const scale = Math.min(1, 1800 / Math.max(sourceW, sourceH));
    const outW = Math.max(1, Math.round(sourceW * scale));
    const outH = Math.max(1, Math.round(sourceH * scale));

    this._pageCanvas.width = outW;
    this._pageCanvas.height = outH;
    this._pageCtx.drawImage(source, 0, 0, outW, outH);

    const gain = Number(brightnessGain) || 1;
    if (Math.abs(gain - 1) > 0.02) {
      const imgData = this._pageCtx.getImageData(0, 0, outW, outH);
      const data = imgData.data;
      for (let i = 0; i < data.length; i += 4) {
        data[i] = Math.min(255, data[i] * gain);
        data[i + 1] = Math.min(255, data[i + 1] * gain);
        data[i + 2] = Math.min(255, data[i + 2] * gain);
      }
      this._pageCtx.putImageData(imgData, 0, 0);
    }

    const dataUrl = this._pageCanvas.toDataURL('image/jpeg', 0.90);

    // ประมวลผลสีบน Canvas แยก (กลับสีอัตโนมัติถ้าพื้นหลังมืด) โดยรักษา
    // ขนาดพิกเซลให้ตรงกับภาพสีต้นฉบับทุกประการ
    this._ocrWorkCanvas.width = outW;
    this._ocrWorkCanvas.height = outH;
    this._ocrWorkCtx.drawImage(this._pageCanvas, 0, 0);
    const workImgData = this._ocrWorkCtx.getImageData(0, 0, outW, outH);
    preprocessGrayscaleRgba(workImgData.data, {
      brightnessGain: 1,
      autoInvert: true,
    });
    this._ocrWorkCtx.putImageData(workImgData, 0, 0);

    const result = await worker.recognize(this._ocrWorkCanvas);
    const rawWords = [];
    if (Array.isArray(result?.data?.lines) && result.data.lines.length > 0) {
      for (const line of result.data.lines) {
        const lineText = typeof line?.text === 'string' ? line.text : '';
        if (Array.isArray(line?.words)) {
          for (const w of line.words) {
            rawWords.push({ ...w, lineText });
          }
        }
      }
    }
    const words = extractWordsFromOcr(
      rawWords.length > 0 ? rawWords : (result?.data?.words || []),
      42
    );
    const unique = uniqueWords(words);
    return { width: outW, height: outH, words, unique, dataUrl };
  }

  async terminate() {
    if (this._worker) {
      await this._worker.terminate();
      this._worker = null;
      this._initPromise = null;
    }
  }
}
