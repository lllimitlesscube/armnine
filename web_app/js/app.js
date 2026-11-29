import { OcrEngine } from './ocr_engine.js';
import { VocabStorageService } from './storage_service.js';
import { TranslationService } from './translation_service.js';
import {
  computeBrightnessGain,
  mapBrightnessToHardwareEv,
  mapImageRectToElementRect,
  mapTapToNormalizedVideoPoint,
} from './vocab_extractor.js';

const NORM_RETICLE = { left: 0.14, top: 0.30, width: 0.72, height: 0.16 };
const DEMO_WORDS = [
  'computer',
  'vision',
  'algorithm',
  'recognize',
  'vocabulary',
  'comprehension',
  'translate',
  'pronunciation',
  'research',
  'efficient',
  'knowledge',
  'practice',
];

const translationService = new TranslationService();
const storageService = new VocabStorageService();
const ocrEngine = new OcrEngine();

const els = {
  viewCamera: document.getElementById('view-camera'),
  viewCapture: document.getElementById('view-capture'),
  viewSaved: document.getElementById('view-saved'),

  cameraStage: document.getElementById('camera-stage'),
  cameraVideo: document.getElementById('camera-video'),
  reticleBox: document.getElementById('reticle-box'),
  focusReticle: document.getElementById('focus-reticle'),
  focusSquare: document.querySelector('#focus-reticle .focus-square'),
  focusSun: document.getElementById('focus-sun'),
  aeAfLockRow: document.getElementById('aeaf-lock-row'),
  btnZoom: document.getElementById('btn-zoom'),
  cameraFallback: document.getElementById('camera-fallback'),
  fallbackTitle: document.getElementById('fallback-title'),
  fallbackDesc: document.getElementById('fallback-desc'),

  btnRetryCamera: document.getElementById('btn-retry-camera'),
  btnFallbackUpload: document.getElementById('btn-fallback-upload'),
  btnFallbackDemo: document.getElementById('btn-fallback-demo'),

  ocrDot: document.getElementById('ocr-dot'),
  ocrStatusText: document.getElementById('ocr-status-text'),
  btnBrightness: document.getElementById('btn-brightness'),
  brightnessPanel: document.getElementById('brightness-panel'),
  brightnessSlider: document.getElementById('brightness-slider'),
  brightnessValue: document.getElementById('brightness-value'),
  btnBrightnessReset: document.getElementById('btn-brightness-reset'),
  btnTorch: document.getElementById('btn-torch'),
  btnOpenSaved: document.getElementById('btn-open-saved'),
  savedCountBadge: document.getElementById('saved-count-badge'),

  detectedStrip: document.getElementById('detected-strip'),
  liveDictCard: document.getElementById('live-dict-card'),

  btnGallery: document.getElementById('btn-gallery'),
  btnShutter: document.getElementById('btn-shutter'),
  btnPause: document.getElementById('btn-pause'),
  pauseLabel: document.getElementById('pause-label'),
  pauseIconCircle: document.getElementById('pause-icon-circle'),
  fileInput: document.getElementById('file-input'),

  btnCaptureBack: document.getElementById('btn-capture-back'),
  captureTitle: document.getElementById('capture-title'),
  btnTranslateAll: document.getElementById('btn-translate-all'),
  captureCanvasBox: document.getElementById('capture-canvas-box'),
  captureImg: document.getElementById('capture-img'),
  captureOverlayCanvas: document.getElementById('capture-overlay-canvas'),
  demoPassageContainer: document.getElementById('demo-passage-container'),
  captureLoading: document.getElementById('capture-loading'),
  captureCardWrap: document.getElementById('capture-card-wrap'),
  captureDictCard: document.getElementById('capture-dict-card'),
  captureCountLabel: document.getElementById('capture-count-label'),
  captureWordList: document.getElementById('capture-word-list'),

  btnSavedBack: document.getElementById('btn-saved-back'),
  savedHeaderCount: document.getElementById('saved-header-count'),
  savedSearch: document.getElementById('saved-search'),
  savedListScroll: document.getElementById('saved-list-scroll'),
};

const state = {
  activeView: 'camera',
  stream: null,
  videoTrack: null,
  torchOn: false,
  cameraReady: false,
  livePaused: false,
  ocrBusy: false,
  ocrTimer: null,
  lastWordsSignature: '',

  supportsZoom: false,
  zoomMin: 1,
  zoomMax: 1,
  zoomCurrent: 1,
  supportsHardwareExposure: false,
  exposureMin: -2,
  exposureMax: 2,
  exposureStep: 0.1,
  brightnessLevel: 0,
  brightnessPanelOpen: false,
  focusVisible: false,
  aeAfLocked: false,
  focusDimTimer: null,
  focusHideTimer: null,
  focusRestoreTimer: null,
  longPressTimer: null,
  touchStartX: 0,
  touchStartY: 0,
  touchStartBrightness: 0,
  isDraggingExposure: false,
  pinchStartDist: 0,
  pinchStartZoom: 1,
  suppressNextClick: false,

  lockedNormalized: null,
  pendingNormalized: null,
  pendingStability: 0,
  liveEntry: null,
  liveLoading: false,
  liveLookupToken: 0,

  captureDemoMode: false,
  captureImageSize: { width: 0, height: 0 },
  captureAllWords: [],
  captureUniqueWords: [],
  captureSelectedNormalized: null,
  captureSelectedEntry: null,
  captureSelectedLine: '',
  captureLineTranslation: null,
  captureLineTranslating: false,
  captureLoadingWord: false,
  captureLookupToken: 0,
  captureBatchMap: new Map(),
  captureBatchBusy: false,
};

function speakWord(text) {
  const clean = (text || '').trim();
  if (!clean || typeof globalThis.speechSynthesis === 'undefined') return;
  try {
    globalThis.speechSynthesis.cancel();
    const utterance = new SpeechSynthesisUtterance(clean);
    utterance.lang = 'en-US';
    utterance.rate = 0.9;
    globalThis.speechSynthesis.speak(utterance);
  } catch {
    // ข้ามข้อผิดพลาดของระบบสังเคราะห์เสียงบนอุปกรณ์ที่ไม่รองรับ
  }
}

function createSvgIcon(pathMarkup, size = 17, fill = 'none') {
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  svg.setAttribute('width', String(size));
  svg.setAttribute('height', String(size));
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('fill', fill);
  if (fill === 'none') {
    svg.setAttribute('stroke', 'currentColor');
    svg.setAttribute('stroke-width', '1.9');
    svg.setAttribute('stroke-linecap', 'round');
    svg.setAttribute('stroke-linejoin', 'round');
  }
  svg.innerHTML = pathMarkup;
  return svg;
}

function renderDictCard(
  container,
  {
    entry,
    isLoading,
    onSpeak,
    onToggleSave,
    onClose,
    compact = false,
    lineText = '',
    lineTranslation = null,
    lineTranslating = false,
    onTranslateLine = null,
  }
) {
  container.replaceChildren();

  if (!entry && !isLoading) {
    const idle = document.createElement('div');
    idle.className = 'dict-idle';
    idle.appendChild(
      createSvgIcon(
        '<path d="M8 3H5a2 2 0 0 0-2 2v3m18 0V5a2 2 0 0 0-2-2h-3m0 18h3a2 2 0 0 0 2-2v-3M3 16v3a2 2 0 0 0 2 2h3"></path>',
        18
      )
    );
    const label = document.createElement('span');
    label.textContent = 'เล็งกรอบไปที่คำศัพท์ภาษาอังกฤษเพื่อแปลทันที';
    idle.appendChild(label);
    container.appendChild(idle);
    return;
  }

  const header = document.createElement('div');
  header.className = 'dict-header';

  const hwWrap = document.createElement('div');
  hwWrap.className = 'dict-headword-wrap';

  const hw = document.createElement('span');
  hw.className = 'dict-headword';
  hw.textContent = entry?.word || 'กำลังค้นหา...';
  hwWrap.appendChild(hw);

  if (entry?.partOfSpeech) {
    const pos = document.createElement('span');
    pos.className = 'dict-pos';
    pos.textContent = entry.partOfSpeech;
    hwWrap.appendChild(pos);
  }
  if (entry?.phonetic) {
    const ipa = document.createElement('span');
    ipa.className = 'dict-ipa';
    ipa.textContent = entry.phonetic;
    hwWrap.appendChild(ipa);
  }

  header.appendChild(hwWrap);

  const actions = document.createElement('div');
  actions.className = 'dict-actions';

  const speakBtn = document.createElement('button');
  speakBtn.type = 'button';
  speakBtn.className = 'icon-circle';
  speakBtn.setAttribute('aria-label', 'ฟังเสียงอ่าน');
  speakBtn.appendChild(
    createSvgIcon(
      '<polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"></polygon><path d="M15.54 8.46a5 5 0 0 1 0 7.07"></path>',
      16
    )
  );
  speakBtn.addEventListener('click', () => onSpeak?.(entry?.word || ''));
  actions.appendChild(speakBtn);

  const isSaved = entry ? storageService.isSaved(entry.word) : false;
  const saveBtn = document.createElement('button');
  saveBtn.type = 'button';
  saveBtn.className = `icon-circle${isSaved ? ' saved' : ''}`;
  saveBtn.setAttribute('aria-label', isSaved ? 'บันทึกแล้ว' : 'บันทึกคำศัพท์');
  saveBtn.appendChild(
    isSaved
      ? createSvgIcon('<path d="M6 2h12a1 1 0 0 1 1 1v19l-7-4-7 4V3a1 1 0 0 1 1-1z"></path>', 15, 'currentColor')
      : createSvgIcon('<path d="M19 21l-7-5-7 5V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2z"></path>', 15)
  );
  saveBtn.addEventListener('click', () => {
    if (entry) onToggleSave?.(entry);
  });
  actions.appendChild(saveBtn);

  if (onClose) {
    const closeBtn = document.createElement('button');
    closeBtn.type = 'button';
    closeBtn.className = 'icon-circle';
    closeBtn.setAttribute('aria-label', 'ปิด');
    closeBtn.appendChild(
      createSvgIcon('<line x1="18" y1="6" x2="6" y2="18"></line><line x1="6" y1="6" x2="18" y2="18"></line>', 15)
    );
    closeBtn.addEventListener('click', onClose);
    actions.appendChild(closeBtn);
  }

  header.appendChild(actions);
  container.appendChild(header);

  const meaningBox = document.createElement('div');
  meaningBox.className = 'dict-meaning-box';
  meaningBox.textContent = entry?.thaiMeaning || (isLoading ? 'กำลังแปลคำศัพท์...' : '');
  container.appendChild(meaningBox);

  if (!compact && entry?.englishDefinition) {
    const def = document.createElement('div');
    def.className = 'dict-def';
    def.textContent = entry.englishDefinition;
    container.appendChild(def);
  }

  if (!compact && entry?.exampleSentence) {
    const ex = document.createElement('div');
    ex.className = 'dict-example';
    ex.textContent = `“${entry.exampleSentence}”`;
    container.appendChild(ex);
  }

  if (lineTranslation?.thai) {
    const lineBox = document.createElement('div');
    lineBox.className = 'dict-line-box';
    const orig = document.createElement('div');
    orig.className = 'dict-line-orig';
    orig.textContent = lineTranslation.original;
    lineBox.appendChild(orig);
    const thLine = document.createElement('div');
    thLine.textContent = lineTranslation.thai;
    lineBox.appendChild(thLine);
    container.appendChild(lineBox);
  }

  const hasMultiWordLine =
    typeof lineText === 'string' && lineText.trim().split(/\s+/).length >= 2;
  if (entry?.source || hasMultiWordLine) {
    const footer = document.createElement('div');
    footer.className = 'dict-footer';

    const src = document.createElement('div');
    src.className = 'dict-source';
    if (entry?.source) {
      src.textContent = isLoading ? `${entry.source} · กำลังอัปเดต...` : entry.source;
    }
    footer.appendChild(src);

    if (hasMultiWordLine && onTranslateLine && !lineTranslation?.thai) {
      const lineBtn = document.createElement('button');
      lineBtn.type = 'button';
      lineBtn.className = 'dict-line-btn';
      lineBtn.disabled = Boolean(lineTranslating);
      lineBtn.textContent = lineTranslating ? 'กำลังแปลประโยค...' : 'แปลทั้งบรรทัด';
      lineBtn.addEventListener('click', onTranslateLine);
      footer.appendChild(lineBtn);
    }

    container.appendChild(footer);
  }
}

function updateSavedCounts() {
  const count = storageService.items.length;
  els.savedCountBadge.textContent = String(count);
  els.savedHeaderCount.textContent = `${count} คำ`;
}

function renderLiveCard() {
  els.reticleBox.classList.toggle('locked', Boolean(state.lockedNormalized));
  renderDictCard(els.liveDictCard, {
    entry: state.liveEntry,
    isLoading: state.liveLoading,
    onSpeak: speakWord,
    onToggleSave: (entry) => {
      storageService.toggleSave(entry);
      updateSavedCounts();
      renderLiveCard();
    },
    onClose: state.liveEntry
      ? () => {
          state.lockedNormalized = null;
          state.liveEntry = null;
          state.liveLoading = false;
          renderLiveCard();
          renderDetectedStrip(state.lastWordsSignature ? state.lastWordsSignature.split('|') : []);
        }
      : null,
  });
}

function renderDetectedStrip(words) {
  if (!words || words.length === 0) {
    els.detectedStrip.classList.add('hidden');
    els.detectedStrip.replaceChildren();
    return;
  }

  els.detectedStrip.classList.remove('hidden');
  els.detectedStrip.replaceChildren();
  const limit = Math.min(10, words.length);
  for (let i = 0; i < limit; i++) {
    const item = typeof words[i] === 'string'
      ? { text: words[i], normalized: words[i] }
      : words[i];
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = `word-pill${item.normalized === state.lockedNormalized ? ' selected' : ''}`;
    btn.textContent = item.text;
    btn.addEventListener('click', () => {
      selectLiveWord(item.text, item.normalized);
    });
    els.detectedStrip.appendChild(btn);
  }
}

async function selectLiveWord(displayWord, normalized) {
  if (state.lockedNormalized === normalized && state.liveEntry) return;
  const token = ++state.liveLookupToken;
  state.lockedNormalized = normalized;
  state.liveLoading = true;
  renderLiveCard();

  await translationService.lookupProgressive(displayWord, (entry) => {
    if (token !== state.liveLookupToken || state.lockedNormalized !== normalized) return;
    state.liveEntry = entry;
    state.liveLoading = false;
    renderLiveCard();
  });

  if (token === state.liveLookupToken) {
    state.liveLoading = false;
    renderLiveCard();
  }
}

function setOcrStatus(status) {
  els.ocrDot.classList.toggle('ready', status === 'ready');
  const labelMap = {
    loading: 'Loading OCR',
    ready: 'OCR Ready',
    unavailable: 'Offline Dict',
  };
  els.ocrStatusText.textContent = labelMap[status] || 'Initializing';
}

function showView(name) {
  state.activeView = name;
  els.viewCamera.classList.toggle('hidden', name !== 'camera');
  els.viewCapture.classList.toggle('hidden', name !== 'capture');
  els.viewSaved.classList.toggle('hidden', name !== 'saved');

  if (name === 'camera') {
    scheduleNextLiveScan(300);
  } else {
    clearTimeout(state.ocrTimer);
  }
  if (name === 'saved') {
    renderSavedList();
  }
}

async function startCamera() {
  els.cameraFallback.classList.add('hidden');
  if (!globalThis.isSecureContext || !navigator.mediaDevices?.getUserMedia) {
    showCameraFallback(
      'ต้องเปิดผ่าน HTTPS บน Safari',
      'iOS Safari อนุญาตให้ใช้กล้องเฉพาะหน้าเว็บ HTTPS (หรือ localhost) — คุณยังสามารถถ่ายภาพจากปุ่มด้านล่าง หรือทดลองหน้าตัวอย่างได้ทันที'
    );
    return;
  }

  try {
    stopCamera();
    const stream = await navigator.mediaDevices.getUserMedia({
      audio: false,
      video: {
        facingMode: { ideal: 'environment' },
        width: { ideal: 1280 },
        height: { ideal: 720 },
      },
    });
    state.stream = stream;
    state.videoTrack = stream.getVideoTracks()[0] || null;
    els.cameraVideo.srcObject = stream;
    await els.cameraVideo.play();
    state.cameraReady = true;

    const caps = state.videoTrack?.getCapabilities?.();
    els.btnTorch.classList.toggle('hidden', !caps?.torch);

    if (caps?.zoom && typeof caps.zoom.min === 'number' && caps.zoom.max > caps.zoom.min) {
      state.supportsZoom = true;
      state.zoomMin = caps.zoom.min;
      state.zoomMax = Math.min(caps.zoom.max, 6);
      state.zoomCurrent = Math.max(caps.zoom.min, Math.min(caps.zoom.max, 1));
      els.btnZoom.classList.remove('hidden');
      updateZoomBadge();
    } else {
      state.supportsZoom = false;
      els.btnZoom.classList.add('hidden');
    }

    if (
      caps?.exposureCompensation &&
      typeof caps.exposureCompensation.min === 'number' &&
      caps.exposureCompensation.max > caps.exposureCompensation.min
    ) {
      state.supportsHardwareExposure = true;
      state.exposureMin = caps.exposureCompensation.min;
      state.exposureMax = caps.exposureCompensation.max;
      state.exposureStep = caps.exposureCompensation.step || 0;
    } else {
      state.supportsHardwareExposure = false;
    }

    if (state.brightnessLevel !== 0) {
      applyBrightness(state.brightnessLevel);
    }

    if (Array.isArray(caps?.focusMode) && caps.focusMode.includes('continuous')) {
      try {
        await state.videoTrack.applyConstraints({
          advanced: [{ focusMode: 'continuous' }],
        });
      } catch {
        // ข้ามหากระบบเปิดโฟกัสอัตโนมัติต่อเนื่องไว้แล้วหรือไม่รองรับ
      }
    }

    scheduleNextLiveScan(500);
  } catch {
    state.cameraReady = false;
    showCameraFallback(
      'ต้องการสิทธิ์การใช้งานกล้อง',
      'อนุญาตให้ Safari เข้าถึงกล้องเพื่อสแกนคำศัพท์แบบสด หรือกดปุ่มด้านล่างเพื่อถ่ายภาพ/เลือกจากคลังภาพ'
    );
  }
}

function stopCamera() {
  clearTimeout(state.ocrTimer);
  if (state.stream) {
    for (const track of state.stream.getTracks()) {
      track.stop();
    }
    state.stream = null;
    state.videoTrack = null;
  }
  state.cameraReady = false;
}

function showCameraFallback(title, desc) {
  els.fallbackTitle.textContent = title;
  els.fallbackDesc.textContent = desc;
  els.cameraFallback.classList.remove('hidden');
}

function scheduleNextLiveScan(delayMs) {
  clearTimeout(state.ocrTimer);
  if (
    state.activeView !== 'camera' ||
    !state.cameraReady ||
    state.livePaused ||
    document.hidden
  ) {
    return;
  }
  state.ocrTimer = setTimeout(runLiveScanStep, delayMs);
}

async function runLiveScanStep() {
  if (
    state.activeView !== 'camera' ||
    !state.cameraReady ||
    state.livePaused ||
    document.hidden ||
    state.ocrBusy
  ) {
    return;
  }

  state.ocrBusy = true;
  try {
    const viewW = els.cameraStage.clientWidth;
    const viewH = els.cameraStage.clientHeight;
    const ocrGain = state.supportsHardwareExposure
      ? 1
      : computeBrightnessGain(state.brightnessLevel);
    const { unique, target } = await ocrEngine.recognizeLiveReticle(
      els.cameraVideo,
      viewW,
      viewH,
      NORM_RETICLE,
      { brightnessGain: ocrGain }
    );

    if (state.activeView === 'camera' && !state.livePaused) {
      const signature = unique.slice(0, 10).map((w) => w.normalized).join('|');
      if (signature !== state.lastWordsSignature) {
        state.lastWordsSignature = signature;
        renderDetectedStrip(unique);
      }

      if (target) {
        if (target.normalized !== state.lockedNormalized) {
          if (target.normalized === state.pendingNormalized) {
            state.pendingStability += 1;
          } else {
            state.pendingNormalized = target.normalized;
            state.pendingStability = 1;
          }
          if (state.pendingStability >= 2) {
            selectLiveWord(target.text, target.normalized);
          }
        }
      }
    }
  } catch {
    // ข้ามข้อผิดพลาดชั่วคราวของเฟรม OCR เพื่อให้กล้องสแกนต่อได้ลื่นไหล
  } finally {
    state.ocrBusy = false;
    const nextDelay = state.lockedNormalized ? 1000 : 600;
    scheduleNextLiveScan(nextDelay);
  }
}

async function toggleTorch() {
  if (!state.videoTrack) return;
  try {
    const next = !state.torchOn;
    await state.videoTrack.applyConstraints({ advanced: [{ torch: next }] });
    state.torchOn = next;
    els.btnTorch.classList.toggle('active', next);
  } catch {
    // อุปกรณ์หรือเบราว์เซอร์นี้ไม่รองรับการเปิดแฟลช
  }
}

function toggleBrightnessPanel() {
  state.brightnessPanelOpen = !state.brightnessPanelOpen;
  els.brightnessPanel.classList.toggle('hidden', !state.brightnessPanelOpen);
  els.btnBrightness.classList.toggle(
    'active',
    state.brightnessPanelOpen || Math.abs(state.brightnessLevel) > 0.01
  );
}

async function applyBrightness(level) {
  const clamped = Math.max(-1, Math.min(1, Number(level) || 0));
  state.brightnessLevel = clamped;
  els.brightnessSlider.value = String(Math.round(clamped * 100));

  const evDisplay = state.supportsHardwareExposure
    ? mapBrightnessToHardwareEv(
        clamped,
        state.exposureMin,
        state.exposureMax,
        state.exposureStep
      )
    : clamped * 2;
  const formatted = Math.abs(evDisplay) < 0.05
    ? '0.0'
    : `${evDisplay > 0 ? '+' : ''}${evDisplay.toFixed(1)}`;
  els.brightnessValue.textContent = formatted;

  // อัปเดตตำแหน่งไอคอนพระอาทิตย์ข้างกรอบโฟกัส
  // ด้านบน (10%) = สว่างสุด (+1), ด้านล่าง (90%) = มืดสุด (-1)
  const sunPercent = 50 - clamped * 40;
  els.focusSun.style.top = `${sunPercent.toFixed(1)}%`;

  const isAdjusted = Math.abs(clamped) > 0.01;
  els.btnBrightnessReset.classList.toggle('hidden', !isAdjusted);
  els.btnBrightness.classList.toggle(
    'active',
    state.brightnessPanelOpen || isAdjusted
  );

  if (state.supportsHardwareExposure && state.videoTrack) {
    els.cameraVideo.style.filter = '';
    try {
      await state.videoTrack.applyConstraints({
        advanced: [{ exposureCompensation: evDisplay }],
      });
    } catch {
      // สลับไปใช้ปรับแสงภาพตัวอย่างแทนหากกล้องไม่ยอมรับค่า exposureCompensation
      const gain = computeBrightnessGain(clamped);
      els.cameraVideo.style.filter = isAdjusted ? `brightness(${gain.toFixed(2)})` : '';
    }
  } else {
    const gain = computeBrightnessGain(clamped);
    els.cameraVideo.style.filter = isAdjusted ? `brightness(${gain.toFixed(2)})` : '';
  }
}

function updateZoomBadge() {
  els.btnZoom.textContent = `${state.zoomCurrent.toFixed(1)}×`;
  els.btnZoom.classList.toggle('zoomed', state.zoomCurrent > state.zoomMin + 0.05);
}

async function applyZoom(nextZoom) {
  if (!state.supportsZoom || !state.videoTrack) return;
  const clamped = Math.max(state.zoomMin, Math.min(state.zoomMax, nextZoom));
  if (Math.abs(clamped - state.zoomCurrent) < 0.03) return;
  state.zoomCurrent = clamped;
  updateZoomBadge();
  try {
    await state.videoTrack.applyConstraints({ advanced: [{ zoom: clamped }] });
  } catch {
    // ข้ามหากอุปกรณ์ไม่รองรับคำสั่งซูมนี้
  }
}

function cycleZoom() {
  if (!state.supportsZoom) return;
  const presets = [1, 1.5, 2].filter((z) => z >= state.zoomMin && z <= state.zoomMax);
  if (presets.length === 0) {
    presets.push(state.zoomMin, (state.zoomMin + state.zoomMax) / 2);
  }
  const next = presets.find((z) => z > state.zoomCurrent + 0.15) ?? presets[0];
  applyZoom(next);
}

function showFocusReticle(localX, localY, stageWidth, { lock = false } = {}) {
  state.focusVisible = true;
  state.aeAfLocked = lock;
  els.aeAfLockRow.classList.toggle('hidden', !lock);

  els.focusReticle.style.left = `${localX}px`;
  els.focusReticle.style.top = `${localY}px`;
  els.focusReticle.classList.toggle('flip-left', localX > stageWidth - 104);
  els.focusReticle.classList.remove('dimmed', 'hidden');

  els.focusSquare.classList.remove('pulse-lock');
  void els.focusReticle.offsetWidth;
  if (lock) {
    els.focusSquare.classList.add('pulse-lock');
  }

  refreshFocusHideTimers();
}

function refreshFocusHideTimers() {
  clearTimeout(state.focusDimTimer);
  clearTimeout(state.focusHideTimer);
  if (!state.focusVisible) return;

  if (state.aeAfLocked) {
    els.focusReticle.classList.remove('dimmed');
    return;
  }

  state.focusDimTimer = setTimeout(() => {
    els.focusReticle.classList.add('dimmed');
  }, 1600);

  state.focusHideTimer = setTimeout(() => {
    state.focusVisible = false;
    els.focusReticle.classList.add('hidden');
  }, 3400);
}

async function triggerHardwareFocus(point, { lock = false } = {}) {
  if (!state.videoTrack) return;
  const caps = state.videoTrack.getCapabilities?.() || {};
  const focusModes = Array.isArray(caps.focusMode) ? caps.focusMode : [];
  const exposureModes = Array.isArray(caps.exposureMode) ? caps.exposureMode : [];

  clearTimeout(state.focusRestoreTimer);

  let applied = false;
  // 1. ลองส่งทั้งพิกัด pointsOfInterest และโหมดโฟกัส/แสงแบบ single-shot
  const withPoi = {};
  if ('pointsOfInterest' in caps || focusModes.length > 0) {
    withPoi.pointsOfInterest = [point];
  }
  if (focusModes.includes('single-shot')) {
    withPoi.focusMode = 'single-shot';
  }
  if (exposureModes.includes('single-shot')) {
    withPoi.exposureMode = 'single-shot';
  }

  if (Object.keys(withPoi).length > 0) {
    try {
      await state.videoTrack.applyConstraints({ advanced: [withPoi] });
      applied = true;
    } catch {
      // ข้ามไปใช้คำสั่ง focusMode อย่างเดียวด้านล่าง
    }
  }

  // 2. แผนสำรองหากเบราว์เซอร์ไม่รองรับ pointsOfInterest (พบบ่อยบนมือถือ WebRTC)
  if (!applied) {
    const modeOnly = {};
    if (focusModes.includes('single-shot')) {
      modeOnly.focusMode = 'single-shot';
    } else if (focusModes.includes('manual')) {
      modeOnly.focusMode = 'manual';
    }
    if (Object.keys(modeOnly).length > 0) {
      try {
        await state.videoTrack.applyConstraints({ advanced: [modeOnly] });
        applied = true;
      } catch {
        // ข้ามหากแทร็กกล้องไม่รองรับ focusMode
      }
    }
  }

  // 3. หากไม่ได้ล็อก AE/AF ไว้ ให้กลับสู่โหมดติดตามต่อเนื่องหลังผ่านไป 1.8 วินาที
  if (!lock && focusModes.includes('continuous')) {
    state.focusRestoreTimer = setTimeout(async () => {
      try {
        const restore = { focusMode: 'continuous' };
        if (exposureModes.includes('continuous')) {
          restore.exposureMode = 'continuous';
        }
        await state.videoTrack?.applyConstraints({ advanced: [restore] });
      } catch {
        // ข้ามหากคืนค่า continuous ไม่สำเร็จ
      }
    }, 1800);
  }
}

async function handleTapToFocus(clientX, clientY, { lock = false } = {}) {
  if (!state.cameraReady || state.activeView !== 'camera') return;
  const rect = els.cameraStage.getBoundingClientRect();
  const localX = Math.max(40, Math.min(rect.width - 40, clientX - rect.left));
  const localY = Math.max(60, Math.min(rect.height - 60, clientY - rect.top));

  showFocusReticle(localX, localY, rect.width, { lock });

  const point = mapTapToNormalizedVideoPoint(
    localX,
    localY,
    rect.width,
    rect.height,
    els.cameraVideo.videoWidth,
    els.cameraVideo.videoHeight
  );
  await triggerHardwareFocus(point, { lock });

  if (!state.livePaused) {
    scheduleNextLiveScan(180);
  }
}

function togglePause() {
  state.livePaused = !state.livePaused;
  els.btnPause.classList.toggle('active', state.livePaused);
  els.pauseLabel.textContent = state.livePaused ? 'สแกนต่อ' : 'พักภาพ';
  els.pauseIconCircle.replaceChildren(
    state.livePaused
      ? createSvgIcon('<polygon points="6 4 20 12 6 20 6 4"></polygon>', 18, 'currentColor')
      : createSvgIcon('<rect x="6" y="4" width="4" height="16" rx="1"></rect><rect x="14" y="4" width="4" height="16" rx="1"></rect>', 18, 'currentColor')
  );
  if (!state.livePaused) {
    scheduleNextLiveScan(250);
  } else {
    clearTimeout(state.ocrTimer);
  }
}

/* ---------- มุมมองที่ 2: ผลการสแกนภาพและหน้าหนังสือตัวอย่าง ---------- */
async function openCapturedSource(source, sourceW, sourceH) {
  state.captureDemoMode = false;
  state.captureAllWords = [];
  state.captureUniqueWords = [];
  state.captureSelectedNormalized = null;
  state.captureSelectedEntry = null;
  state.captureBatchMap.clear();

  els.captureTitle.textContent = 'ผลการสแกนหน้ากระดาษ';
  els.captureCanvasBox.classList.remove('demo-page');
  els.demoPassageContainer.classList.add('hidden');
  els.captureImg.classList.add('hidden');
  els.captureOverlayCanvas.classList.add('hidden');
  els.captureLoading.classList.remove('hidden');
  els.captureCardWrap.classList.add('hidden');
  renderCaptureWordList();

  showView('capture');

  try {
    const ocrGain = state.supportsHardwareExposure
      ? 1
      : computeBrightnessGain(state.brightnessLevel);
    const { width, height, words, unique, dataUrl } = await ocrEngine.recognizeFullImage(
      source,
      sourceW,
      sourceH,
      { brightnessGain: source === els.cameraVideo ? ocrGain : 1 }
    );

    state.captureImageSize = { width, height };
    state.captureAllWords = words;
    state.captureUniqueWords = unique;

    els.captureImg.src = dataUrl;
    els.captureImg.classList.remove('hidden');
    els.captureOverlayCanvas.classList.remove('hidden');
    els.captureLoading.classList.add('hidden');

    drawCaptureOverlays();
    renderCaptureWordList();

    if (unique.length > 0) {
      selectCaptureWord(unique[0]);
    }
  } catch {
    els.captureLoading.classList.add('hidden');
    els.captureCountLabel.textContent = 'ไม่สามารถอ่านข้อความจากภาพได้';
  }
}

function openDemoTextbookPage() {
  state.captureDemoMode = true;
  state.captureAllWords = [];
  state.captureUniqueWords = DEMO_WORDS.map((w) => ({
    text: w,
    normalized: w,
    bbox: { x0: 0, y0: 0, x1: 0, y1: 0 },
  }));
  state.captureSelectedNormalized = null;
  state.captureSelectedEntry = null;
  state.captureBatchMap.clear();

  els.captureTitle.textContent = 'หน้าหนังสือตัวอย่าง';
  els.captureCanvasBox.classList.add('demo-page');
  els.captureImg.classList.add('hidden');
  els.captureOverlayCanvas.classList.add('hidden');
  els.captureLoading.classList.add('hidden');
  els.demoPassageContainer.classList.remove('hidden');

  renderDemoPassage();
  renderCaptureWordList();
  showView('capture');

  if (state.captureUniqueWords.length > 0) {
    selectCaptureWord(state.captureUniqueWords[0]);
  }
}

function renderDemoPassage() {
  const container = els.demoPassageContainer;
  container.replaceChildren();

  const kicker = document.createElement('div');
  kicker.className = 'demo-kicker';
  kicker.textContent = 'SECTION 4.2 · OPTICAL CHARACTER RECOGNITION';
  container.appendChild(kicker);

  const heading = document.createElement('h2');
  heading.className = 'demo-heading';
  heading.textContent = 'Mobile Computer Vision in Language Study';
  container.appendChild(heading);

  const p = document.createElement('p');
  p.className = 'demo-passage';

  const segments = [
    ['text', 'Modern '],
    ['term', 'computer'],
    ['text', ' '],
    ['term', 'vision'],
    ['text', ' relies on an on-device '],
    ['term', 'algorithm'],
    ['text', ' to '],
    ['term', 'recognize'],
    ['text', ' printed '],
    ['term', 'vocabulary'],
    ['text', ' directly from textbooks. Fast lookup improves reading '],
    ['term', 'comprehension'],
    ['text', ' because students can '],
    ['term', 'translate'],
    ['text', ' unfamiliar terms and hear accurate '],
    ['term', 'pronunciation'],
    ['text', ' without breaking focus. Applying '],
    ['term', 'research'],
    ['text', ' in an '],
    ['term', 'efficient'],
    ['text', ' mobile workflow builds lasting '],
    ['term', 'knowledge'],
    ['text', ' through daily '],
    ['term', 'practice'],
    ['text', '.'],
  ];

  for (const [kind, value] of segments) {
    if (kind === 'text') {
      p.appendChild(document.createTextNode(value));
    } else {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = `demo-term${value === state.captureSelectedNormalized ? ' selected' : ''}`;
      btn.textContent = value;
      btn.addEventListener('click', () => {
        selectCaptureWord({ text: value, normalized: value, bbox: { x0: 0, y0: 0, x1: 0, y1: 0 } });
      });
      p.appendChild(btn);
    }
  }
  container.appendChild(p);

  const note = document.createElement('p');
  note.className = 'demo-note';
  note.textContent = 'แตะคำที่ขีดเส้นใต้ในย่อหน้าเพื่อดูคำแปลภาษาไทยและฟังเสียงอ่าน';
  container.appendChild(note);
}

function drawCaptureOverlays() {
  if (state.captureDemoMode) return;
  const canvas = els.captureOverlayCanvas;
  const elemW = canvas.clientWidth;
  const elemH = canvas.clientHeight;
  if (!elemW || !elemH) return;

  const dpr = Math.min(globalThis.devicePixelRatio || 1, 2);
  canvas.width = Math.round(elemW * dpr);
  canvas.height = Math.round(elemH * dpr);

  const ctx = canvas.getContext('2d');
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  ctx.clearRect(0, 0, elemW, elemH);

  const { width: imgW, height: imgH } = state.captureImageSize;
  for (const word of state.captureAllWords) {
    const r = mapImageRectToElementRect(word.bbox, imgW, imgH, elemW, elemH, false);
    if (r.width <= 0 || r.height <= 0) continue;

    const isSelected = word.normalized === state.captureSelectedNormalized;
    ctx.fillStyle = isSelected ? 'rgba(232, 190, 84, 0.20)' : 'rgba(255, 255, 255, 0.09)';
    ctx.strokeStyle = isSelected ? '#E8BE54' : 'rgba(255, 255, 255, 0.34)';
    ctx.lineWidth = isSelected ? 1.75 : 0.9;

    const x = r.left - 2;
    const y = r.top - 2;
    const w = r.width + 4;
    const h = r.height + 4;
    ctx.beginPath();
    if (ctx.roundRect) {
      ctx.roundRect(x, y, w, h, 4);
    } else {
      ctx.rect(x, y, w, h);
    }
    ctx.fill();
    ctx.stroke();
  }
}

function renderCaptureCard() {
  if (!state.captureSelectedEntry && !state.captureLoadingWord) {
    els.captureCardWrap.classList.add('hidden');
    return;
  }
  els.captureCardWrap.classList.remove('hidden');
  renderDictCard(els.captureDictCard, {
    entry: state.captureSelectedEntry,
    isLoading: state.captureLoadingWord,
    compact: true,
    lineText: state.captureSelectedLine,
    lineTranslation: state.captureLineTranslation,
    lineTranslating: state.captureLineTranslating,
    onTranslateLine: translateSelectedLine,
    onSpeak: speakWord,
    onToggleSave: (entry) => {
      storageService.toggleSave(entry);
      updateSavedCounts();
      renderCaptureCard();
      renderCaptureWordList();
    },
  });
}

async function translateSelectedLine() {
  const line = state.captureSelectedLine;
  if (!line || state.captureLineTranslating) return;
  const token = state.captureLookupToken;
  state.captureLineTranslating = true;
  renderCaptureCard();

  try {
    const res = await translationService.translateSentence(line);
    if (token !== state.captureLookupToken) return;
    state.captureLineTranslation = res;
  } finally {
    if (token === state.captureLookupToken) {
      state.captureLineTranslating = false;
      renderCaptureCard();
    }
  }
}

function renderCaptureWordList() {
  const unique = state.captureUniqueWords;
  els.captureCountLabel.textContent = `คำศัพท์ที่ตรวจพบ (${unique.length})`;
  els.captureWordList.replaceChildren();

  if (unique.length === 0) {
    const empty = document.createElement('div');
    empty.className = 'saved-empty';
    empty.textContent = 'ไม่พบคำศัพท์ภาษาอังกฤษในภาพ ลองถ่ายให้ชัดและมีแสงสว่างเพียงพอ';
    els.captureWordList.appendChild(empty);
    return;
  }

  for (const word of unique) {
    const translated = state.captureBatchMap.get(word.normalized);
    const isSelected = word.normalized === state.captureSelectedNormalized;
    const isSaved = storageService.isSaved(word.text);

    const row = document.createElement('div');
    row.className = `capture-word-row${isSelected ? ' selected' : ''}${translated ? ' translated' : ''}`;
    row.addEventListener('click', () => selectCaptureWord(word));

    const main = document.createElement('div');
    main.className = 'capture-word-main';

    const en = document.createElement('div');
    en.className = 'capture-word-en';
    en.textContent = word.text;
    main.appendChild(en);

    const th = document.createElement('div');
    th.className = 'capture-word-th';
    th.textContent = translated?.thaiMeaning || 'แตะเพื่อแปลคำนี้';
    main.appendChild(th);

    row.appendChild(main);

    const right = document.createElement('div');
    right.className = 'dict-actions';

    const spk = document.createElement('button');
    spk.type = 'button';
    spk.className = 'icon-circle';
    spk.style.background = 'var(--paper-bg)';
    spk.style.borderColor = 'var(--paper-border)';
    spk.style.color = 'var(--ink-secondary)';
    spk.setAttribute('aria-label', 'ฟังเสียงอ่าน');
    spk.appendChild(
      createSvgIcon(
        '<polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"></polygon><path d="M15.54 8.46a5 5 0 0 1 0 7.07"></path>',
        15
      )
    );
    spk.addEventListener('click', (e) => {
      e.stopPropagation();
      speakWord(word.text);
    });
    right.appendChild(spk);

    if (isSaved) {
      const bm = document.createElement('span');
      bm.style.color = 'var(--gold-light)';
      bm.appendChild(
        createSvgIcon('<path d="M6 2h12a1 1 0 0 1 1 1v19l-7-4-7 4V3a1 1 0 0 1 1-1z"></path>', 14, 'currentColor')
      );
      right.appendChild(bm);
    }

    row.appendChild(right);
    els.captureWordList.appendChild(row);
  }
}

async function selectCaptureWord(word) {
  const token = ++state.captureLookupToken;
  state.captureSelectedNormalized = word.normalized;
  state.captureSelectedLine = word.lineText || '';
  state.captureLineTranslation = null;
  state.captureLineTranslating = false;
  state.captureSelectedEntry = state.captureBatchMap.get(word.normalized) || null;
  state.captureLoadingWord = true;

  if (state.captureDemoMode) {
    renderDemoPassage();
  } else {
    drawCaptureOverlays();
  }
  renderCaptureCard();
  renderCaptureWordList();

  await translationService.lookupProgressive(word.text, (entry) => {
    if (token !== state.captureLookupToken || state.captureSelectedNormalized !== word.normalized) {
      return;
    }
    state.captureSelectedEntry = entry;
    state.captureBatchMap.set(word.normalized, entry);
    state.captureLoadingWord = false;
    renderCaptureCard();
    renderCaptureWordList();
  });

  if (token === state.captureLookupToken) {
    state.captureLoadingWord = false;
    renderCaptureCard();
  }
}

async function translateAllCaptureWords() {
  if (state.captureBatchBusy || state.captureUniqueWords.length === 0) return;
  state.captureBatchBusy = true;
  els.btnTranslateAll.disabled = true;
  els.btnTranslateAll.textContent = 'กำลังแปล...';

  try {
    const pending = state.captureUniqueWords
      .slice(0, 60)
      .filter((w) => !state.captureBatchMap.has(w.normalized))
      .map((w) => w.text);

    const results = await translationService.translateBatch(pending, {
      concurrency: 5,
      enrichOnline: false,
      useGoogle: true,
    });
    for (const [k, v] of results.entries()) {
      state.captureBatchMap.set(k, v);
    }
    renderCaptureWordList();
  } finally {
    state.captureBatchBusy = false;
    els.btnTranslateAll.disabled = false;
    els.btnTranslateAll.textContent = 'แปลทั้งหมด';
  }
}

/* ---------- มุมมองที่ 3: คลังคำศัพท์ที่บันทึกไว้ ---------- */
function renderSavedList() {
  updateSavedCounts();
  const filtered = storageService.search(els.savedSearch.value);
  els.savedListScroll.replaceChildren();

  if (filtered.length === 0) {
    const empty = document.createElement('div');
    empty.className = 'saved-empty';
    const title = document.createElement('strong');
    title.textContent =
      storageService.items.length === 0
        ? 'ยังไม่มีคำศัพท์ที่บันทึก'
        : 'ไม่พบคำศัพท์ที่ค้นหา';
    empty.appendChild(title);
    empty.appendChild(
      document.createTextNode('สแกนคำศัพท์จากกล้องแล้วแตะไอคอน Bookmark เพื่อเก็บไว้ทบทวน')
    );
    els.savedListScroll.appendChild(empty);
    return;
  }

  const group = document.createElement('div');
  group.className = 'saved-group';

  for (const item of filtered) {
    const row = document.createElement('div');
    row.className = 'saved-row';

    const main = document.createElement('div');
    main.style.minWidth = '0';
    main.style.flex = '1';

    const top = document.createElement('div');
    const en = document.createElement('span');
    en.className = 'saved-word-en';
    en.textContent = item.word;
    top.appendChild(en);

    if (item.partOfSpeech) {
      const pos = document.createElement('span');
      pos.className = 'saved-word-meta';
      pos.style.fontStyle = 'italic';
      pos.textContent = item.partOfSpeech;
      top.appendChild(pos);
    }
    if (item.phonetic) {
      const ipa = document.createElement('span');
      ipa.className = 'saved-word-meta';
      ipa.textContent = item.phonetic;
      top.appendChild(ipa);
    }
    main.appendChild(top);

    const th = document.createElement('div');
    th.className = 'saved-word-th';
    th.textContent = item.thaiMeaning || '';
    main.appendChild(th);

    if (item.exampleSentence) {
      const ex = document.createElement('div');
      ex.className = 'saved-word-ex';
      ex.textContent = `“${item.exampleSentence}”`;
      main.appendChild(ex);
    }

    row.appendChild(main);

    const actions = document.createElement('div');
    actions.className = 'dict-actions';

    const spk = document.createElement('button');
    spk.type = 'button';
    spk.className = 'icon-circle';
    spk.style.background = 'var(--paper-bg)';
    spk.style.borderColor = 'var(--paper-border)';
    spk.style.color = 'var(--oxford-navy)';
    spk.setAttribute('aria-label', 'ฟังเสียงอ่าน');
    spk.appendChild(
      createSvgIcon(
        '<polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"></polygon><path d="M15.54 8.46a5 5 0 0 1 0 7.07"></path>',
        15
      )
    );
    spk.addEventListener('click', () => speakWord(item.word));
    actions.appendChild(spk);

    const del = document.createElement('button');
    del.type = 'button';
    del.className = 'icon-circle';
    del.style.background = 'var(--paper-bg)';
    del.style.borderColor = 'var(--paper-border)';
    del.style.color = 'var(--destructive)';
    del.setAttribute('aria-label', 'ลบคำศัพท์');
    del.appendChild(
      createSvgIcon('<polyline points="3 6 5 6 21 6"></polyline><path d="M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6m3 0V4a1 1 0 0 1 1-1h6a1 1 0 0 1 1 1v2"></path>', 15)
    );
    del.addEventListener('click', () => {
      storageService.remove(item.word);
      renderSavedList();
    });
    actions.appendChild(del);

    row.appendChild(actions);
    group.appendChild(row);
  }

  els.savedListScroll.appendChild(group);
}

/* ---------- เชื่อมต่อ Event การกดและสัมผัสหน้าจอ ---------- */
els.btnRetryCamera.addEventListener('click', startCamera);
els.btnFallbackUpload.addEventListener('click', () => els.fileInput.click());
els.btnFallbackDemo.addEventListener('click', openDemoTextbookPage);
els.btnGallery.addEventListener('click', () => els.fileInput.click());
els.btnBrightness.addEventListener('click', toggleBrightnessPanel);
els.brightnessSlider.addEventListener('input', (e) => {
  applyBrightness(Number(e.target.value) / 100);
});
els.btnBrightnessReset.addEventListener('click', () => applyBrightness(0));
els.btnTorch.addEventListener('click', toggleTorch);
els.btnZoom.addEventListener('click', cycleZoom);
els.btnPause.addEventListener('click', togglePause);

els.cameraStage.addEventListener('click', (e) => {
  if (state.suppressNextClick) {
    state.suppressNextClick = false;
    return;
  }
  handleTapToFocus(e.clientX, e.clientY, { lock: false });
});

els.cameraStage.addEventListener(
  'touchstart',
  (e) => {
    clearTimeout(state.longPressTimer);
    if (e.touches.length === 2) {
      state.suppressNextClick = true;
      state.isDraggingExposure = false;
      if (state.supportsZoom) {
        state.pinchStartDist = Math.hypot(
          e.touches[0].clientX - e.touches[1].clientX,
          e.touches[0].clientY - e.touches[1].clientY
        );
        state.pinchStartZoom = state.zoomCurrent;
      }
      return;
    }

    if (e.touches.length === 1 && state.cameraReady && state.activeView === 'camera') {
      const t = e.touches[0];
      state.touchStartX = t.clientX;
      state.touchStartY = t.clientY;
      state.touchStartBrightness = state.brightnessLevel;
      state.isDraggingExposure = false;

      state.longPressTimer = setTimeout(() => {
        if (!state.isDraggingExposure) {
          state.suppressNextClick = true;
          navigator.vibrate?.(18);
          handleTapToFocus(t.clientX, t.clientY, { lock: true });
        }
      }, 500);
    }
  },
  { passive: true }
);

els.cameraStage.addEventListener(
  'touchmove',
  (e) => {
    if (e.touches.length === 2 && state.supportsZoom && state.pinchStartDist > 0) {
      clearTimeout(state.longPressTimer);
      const dist = Math.hypot(
        e.touches[0].clientX - e.touches[1].clientX,
        e.touches[0].clientY - e.touches[1].clientY
      );
      applyZoom(state.pinchStartZoom * (dist / state.pinchStartDist));
      return;
    }

    if (e.touches.length === 1) {
      const t = e.touches[0];
      const dx = Math.abs(t.clientX - state.touchStartX);
      const dy = t.clientY - state.touchStartY;
      if (dx > 10 || Math.abs(dy) > 10) {
        clearTimeout(state.longPressTimer);
      }

      if (state.focusVisible && Math.abs(dy) > 10) {
        state.isDraggingExposure = true;
        state.suppressNextClick = true;
        els.focusReticle.classList.remove('dimmed');
        applyBrightness(state.touchStartBrightness - dy / 160);
        refreshFocusHideTimers();
      }
    }
  },
  { passive: true }
);

els.cameraStage.addEventListener(
  'touchend',
  () => {
    clearTimeout(state.longPressTimer);
    if (state.isDraggingExposure) {
      state.isDraggingExposure = false;
      refreshFocusHideTimers();
    }
  },
  { passive: true }
);

els.cameraStage.addEventListener(
  'touchcancel',
  () => {
    clearTimeout(state.longPressTimer);
    state.isDraggingExposure = false;
  },
  { passive: true }
);
els.btnOpenSaved.addEventListener('click', () => showView('saved'));
els.btnSavedBack.addEventListener('click', () => showView('camera'));
els.btnCaptureBack.addEventListener('click', () => showView('camera'));
els.btnTranslateAll.addEventListener('click', translateAllCaptureWords);
els.savedSearch.addEventListener('input', renderSavedList);

els.btnShutter.addEventListener('click', () => {
  if (state.cameraReady && els.cameraVideo.videoWidth > 0) {
    openCapturedSource(
      els.cameraVideo,
      els.cameraVideo.videoWidth,
      els.cameraVideo.videoHeight
    );
  } else {
    openDemoTextbookPage();
  }
});

els.fileInput.addEventListener('change', async (e) => {
  const file = e.target.files?.[0];
  e.target.value = '';
  if (!file) return;
  const objectUrl = URL.createObjectURL(file);
  const img = new Image();
  img.onload = async () => {
    await openCapturedSource(img, img.naturalWidth, img.naturalHeight);
    URL.revokeObjectURL(objectUrl);
  };
  img.onerror = () => URL.revokeObjectURL(objectUrl);
  img.src = objectUrl;
});

els.captureOverlayCanvas.addEventListener('click', (e) => {
  if (state.captureDemoMode || state.captureAllWords.length === 0) return;
  const rect = els.captureOverlayCanvas.getBoundingClientRect();
  const tapX = e.clientX - rect.left;
  const tapY = e.clientY - rect.top;
  const { width: imgW, height: imgH } = state.captureImageSize;

  for (const word of state.captureAllWords) {
    const r = mapImageRectToElementRect(word.bbox, imgW, imgH, rect.width, rect.height, false);
    if (
      tapX >= r.left - 8 &&
      tapX <= r.left + r.width + 8 &&
      tapY >= r.top - 8 &&
      tapY <= r.top + r.height + 8
    ) {
      selectCaptureWord(word);
      return;
    }
  }
});

globalThis.addEventListener('resize', () => {
  if (state.activeView === 'capture' && !state.captureDemoMode) {
    drawCaptureOverlays();
  }
});

document.addEventListener('visibilitychange', () => {
  if (document.hidden) {
    clearTimeout(state.ocrTimer);
  } else if (state.activeView === 'camera' && state.cameraReady && !state.livePaused) {
    scheduleNextLiveScan(300);
  }
});

/* ---------- เริ่มการทำงานเมื่อเปิดแอป ---------- */
updateSavedCounts();
renderLiveCard();
translationService.initialize();
ocrEngine.ensureReady(setOcrStatus).catch(() => setOcrStatus('unavailable'));
startCamera();
