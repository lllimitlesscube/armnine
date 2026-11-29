const EDGE_TRIM_REGEX = /^[^a-zA-Z]+|[^a-zA-Z]+$/g;
const VALID_WORD_REGEX = /^[a-zA-Z][a-zA-Z'-]{1,28}[a-zA-Z]$|^[a-zA-Z]{2}$/;

/**
 * Strips leading/trailing punctuation and validates that [raw] is a genuine
 * English vocabulary word (2-30 chars, alphabetic core, no repeated symbols).
 * Returns lowercase normalized string or null.
 */
export function normalizeWord(raw) {
  if (typeof raw !== 'string') return null;
  const trimmed = raw.trim().replace(EDGE_TRIM_REGEX, '');
  if (trimmed.length < 2 || trimmed.length > 30) return null;
  if (!VALID_WORD_REGEX.test(trimmed)) return null;
  if (trimmed.includes('--') || trimmed.includes("''")) return null;
  return trimmed.toLowerCase();
}

export function displayWord(raw) {
  if (typeof raw !== 'string') return '';
  return raw.trim().replace(EDGE_TRIM_REGEX, '');
}

/**
 * Extracts validated words + bounding boxes from Tesseract.js `data.words`
 * (or compatible `{ text, bbox: { x0, y0, x1, y1 }, confidence }` records).
 */
export function extractWordsFromOcr(ocrWords, minConfidence = 45) {
  if (!Array.isArray(ocrWords)) return [];
  const results = [];
  for (const item of ocrWords) {
    if (!item || typeof item.text !== 'string') continue;
    const confidence = typeof item.confidence === 'number' ? item.confidence : 100;
    if (confidence < minConfidence) continue;
    const normalized = normalizeWord(item.text);
    if (!normalized) continue;
    const bbox = item.bbox || { x0: 0, y0: 0, x1: 0, y1: 0 };
    const lineText = typeof item.lineText === 'string'
      ? item.lineText
      : (typeof item.line?.text === 'string' ? item.line.text : '');
    results.push({
      text: displayWord(item.text),
      normalized,
      lineText: lineText.replace(/\s+/g, ' ').trim(),
      bbox: {
        x0: bbox.x0 ?? 0,
        y0: bbox.y0 ?? 0,
        x1: bbox.x1 ?? 0,
        y1: bbox.y1 ?? 0,
      },
    });
  }
  return results;
}

/**
 * Deduplicates extracted words in reading order.
 */
export function uniqueWords(words) {
  const seen = new Set();
  const out = [];
  for (const w of words) {
    if (!seen.has(w.normalized)) {
      seen.add(w.normalized);
      out.push(w);
    }
  }
  return out;
}

/**
 * Picks the word closest to the center of an image crop (used after cropping
 * the live video stream to the on-screen reticle).
 */
export function pickCenterWord(words, cropWidth, cropHeight) {
  if (!Array.isArray(words) || words.length === 0) return null;
  const cx = cropWidth / 2;
  const cy = cropHeight / 2;
  let best = null;
  let bestScore = Infinity;

  for (const word of words) {
    const { x0, y0, x1, y1 } = word.bbox;
    const wx = (x0 + x1) / 2;
    const wy = (y0 + y1) / 2;
    const dist = Math.hypot(wx - cx, wy - cy);
    const containsCenter = cx >= x0 && cx <= x1 && cy >= y0 && cy <= y1;
    const score = containsCenter ? dist * 0.25 : dist;
    if (score < bestScore) {
      bestScore = score;
      best = word;
    }
  }
  return best;
}

/**
 * Computes the exact source pixel rectangle in a <video> rendered with
 * `object-fit: cover` corresponding to [normReticle] (`{ left, top, width, height }` in 0..1).
 */
export function computeCoverCropRect(
  videoW,
  videoH,
  viewW,
  viewH,
  normReticle = { left: 0.14, top: 0.30, width: 0.72, height: 0.16 }
) {
  if (videoW <= 0 || videoH <= 0 || viewW <= 0 || viewH <= 0) {
    return { sx: 0, sy: 0, sw: 0, sh: 0 };
  }
  const scale = Math.max(viewW / videoW, viewH / videoH);
  const renderedW = videoW * scale;
  const renderedH = videoH * scale;
  const offsetX = (viewW - renderedW) / 2;
  const offsetY = (viewH - renderedH) / 2;

  const rx = normReticle.left * viewW;
  const ry = normReticle.top * viewH;
  const rw = normReticle.width * viewW;
  const rh = normReticle.height * viewH;

  const rawSx = (rx - offsetX) / scale;
  const rawSy = (ry - offsetY) / scale;
  const rawSw = rw / scale;
  const rawSh = rh / scale;

  const sx = Math.max(0, Math.min(videoW - 1, Math.round(rawSx)));
  const sy = Math.max(0, Math.min(videoH - 1, Math.round(rawSy)));
  const sw = Math.max(1, Math.min(videoW - sx, Math.round(rawSw)));
  const sh = Math.max(1, Math.min(videoH - sy, Math.round(rawSh)));
  return { sx, sy, sw, sh };
}

/**
 * Maps an OCR bounding box from [imageW x imageH] into display element
 * [elemW x elemH] for `contain` (captured photo) or `cover` (live video).
 */
export function mapImageRectToElementRect(
  bbox,
  imageW,
  imageH,
  elemW,
  elemH,
  cover = false
) {
  if (imageW <= 0 || imageH <= 0 || elemW <= 0 || elemH <= 0) {
    return { left: 0, top: 0, width: 0, height: 0 };
  }
  const scaleX = elemW / imageW;
  const scaleY = elemH / imageH;
  const scale = cover ? Math.max(scaleX, scaleY) : Math.min(scaleX, scaleY);

  const renderedW = imageW * scale;
  const renderedH = imageH * scale;
  const offsetX = (elemW - renderedW) / 2;
  const offsetY = (elemH - renderedH) / 2;

  const left = bbox.x0 * scale + offsetX;
  const top = bbox.y0 * scale + offsetY;
  const width = (bbox.x1 - bbox.x0) * scale;
  const height = (bbox.y1 - bbox.y0) * scale;
  return { left, top, width, height };
}

/**
 * Converts a tap coordinate `(tapX, tapY)` on an `object-fit: cover` <video>
 * container into normalized `[0..1]` camera sensor coordinates for WebRTC
 * `pointsOfInterest`.
 */
export function mapTapToNormalizedVideoPoint(tapX, tapY, viewW, viewH, videoW, videoH) {
  if (viewW <= 0 || viewH <= 0 || videoW <= 0 || videoH <= 0) {
    return { x: 0.5, y: 0.5 };
  }
  const scale = Math.max(viewW / videoW, viewH / videoH);
  const renderedW = videoW * scale;
  const renderedH = videoH * scale;
  const offsetX = (viewW - renderedW) / 2;
  const offsetY = (viewH - renderedH) / 2;

  const vx = (tapX - offsetX) / scale;
  const vy = (tapY - offsetY) / scale;

  return {
    x: Math.max(0, Math.min(1, vx / videoW)),
    y: Math.max(0, Math.min(1, vy / videoH)),
  };
}

/**
 * Maps a normalized brightness slider value `level` in `[-1, 1]` (`0` neutral)
 * to a linear pixel/preview brightness multiplier (`0.55x` to `1.65x`).
 */
export function computeBrightnessGain(level) {
  const clamped = Math.max(-1, Math.min(1, Number(level) || 0));
  if (clamped === 0) return 1;
  return clamped > 0 ? 1 + clamped * 0.65 : 1 + clamped * 0.45;
}

/**
 * Maps a normalized brightness slider value `level` in `[-1, 1]` to a
 * hardware `exposureCompensation` EV value within `[min, max]` snapped to `step`.
 */
export function mapBrightnessToHardwareEv(level, min, max, step = 0) {
  if (!(max > min)) return min;
  const clamped = Math.max(-1, Math.min(1, Number(level) || 0));
  const center = min <= 0 && max >= 0 ? 0 : (min + max) / 2;
  let ev = clamped >= 0
    ? center + clamped * (max - center)
    : center + clamped * (center - min);

  if (step > 0) {
    ev = Math.round((ev - min) / step) * step + min;
  }
  return Math.max(min, Math.min(max, Number(ev.toFixed(4))));
}

/**
 * Converts RGBA pixel buffer in-place to high-contrast grayscale suitable for
 * Tesseract. When `autoInvert` is enabled and mean luminance is dark (< 115),
 * inverts pixels so white-on-dark UI/chat text becomes dark ink on white paper.
 */
export function preprocessGrayscaleRgba(
  data,
  { brightnessGain = 1, autoInvert = true } = {}
) {
  if (!data || data.length < 4) {
    return { inverted: false, meanLum: 255 };
  }
  const gain = Number(brightnessGain) || 1;
  const pixelCount = Math.floor(data.length / 4);
  let lumSum = 0;

  for (let i = 0; i < data.length; i += 4) {
    const lum = Math.min(
      255,
      (data[i] * 0.299 + data[i + 1] * 0.587 + data[i + 2] * 0.114) * gain
    );
    lumSum += lum;
    data[i] = lum;
  }

  const meanLum = lumSum / Math.max(1, pixelCount);
  const inverted = Boolean(autoInvert && meanLum < 115);

  for (let i = 0; i < data.length; i += 4) {
    const base = inverted ? 255 - data[i] : data[i];
    const stretched = Math.max(0, Math.min(255, (base - 128) * 1.45 + 128));
    data[i] = stretched;
    data[i + 1] = stretched;
    data[i + 2] = stretched;
  }

  return { inverted, meanLum };
}
