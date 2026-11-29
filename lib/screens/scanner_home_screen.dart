import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/scanned_word.dart';
import '../services/camera_input_image_converter.dart';
import '../services/translation_service.dart';
import '../services/tts_service.dart';
import '../services/vocab_storage_service.dart';
import '../theme/app_theme.dart';
import '../utils/vocab_extractor.dart';
import '../widgets/vocab_detail_card.dart';
import '../widgets/word_overlay_painter.dart';
import 'captured_scan_screen.dart';
import 'saved_vocab_screen.dart';

/// Optical matte-dark camera viewfinder for Smart Study Vocab.
/// Live OCR frame updates drive [ValueNotifier]s directly so the camera preview
/// and widget tree do not rebuild on every frame.
class ScannerHomeScreen extends StatefulWidget {
  const ScannerHomeScreen({
    super.key,
    required this.translationService,
    required this.ttsService,
    required this.storageService,
  });

  final TranslationService translationService;
  final TtsService ttsService;
  final VocabStorageService storageService;

  @override
  State<ScannerHomeScreen> createState() => _ScannerHomeScreenState();
}

class _ScannerHomeScreenState extends State<ScannerHomeScreen>
    with WidgetsBindingObserver {
  static const Rect _normalizedReticle = Rect.fromLTWH(0.14, 0.30, 0.72, 0.16);

  final TextRecognizer _textRecognizer = TextRecognizer(
    script: TextRecognitionScript.latin,
  );
  final ImagePicker _imagePicker = ImagePicker();

  final ValueNotifier<OverlayFrameData> _overlayData = ValueNotifier(
    const OverlayFrameData(),
  );
  final ValueNotifier<List<ScannedWord>> _uniqueWordsNotifier = ValueNotifier(
    const [],
  );
  final ValueNotifier<VocabEntry?> _activeEntryNotifier = ValueNotifier(null);
  final ValueNotifier<bool> _loadingEntryNotifier = ValueNotifier(false);
  final ValueNotifier<String?> _lockedWordNotifier = ValueNotifier(null);
  final ValueNotifier<Offset?> _focusPointNotifier = ValueNotifier(null);
  final ValueNotifier<bool> _focusDimmedNotifier = ValueNotifier(false);
  final ValueNotifier<bool> _aeAfLockedNotifier = ValueNotifier(false);
  final ValueNotifier<double> _exposureNotifier = ValueNotifier(0.0);
  final ValueNotifier<double> _zoomNotifier = ValueNotifier(1.0);

  CameraController? _cameraController;
  List<CameraDescription> _cameras = const [];
  bool _initializingCamera = true;
  bool _permissionDenied = false;
  String? _cameraError;

  bool _livePaused = false;
  bool _processingFrame = false;
  bool _capturingPhoto = false;
  bool _torchOn = false;
  DateTime _lastFrameTime = DateTime.fromMillisecondsSinceEpoch(0);

  double _minZoom = 1.0;
  double _maxZoom = 4.0;
  double _currentZoom = 1.0;
  double _baseZoom = 1.0;

  double _minExposure = -2.0;
  double _maxExposure = 2.0;
  double _currentExposure = 0.0;
  double _dragStartExposure = 0.0;
  Offset? _dragStartFocalPoint;

  Timer? _focusDimTimer;
  Timer? _focusIndicatorTimer;
  StreamSubscription<VocabEntry>? _translationSub;

  String? _pendingNormalized;
  int _pendingStabilityCount = 0;
  String _lastWordsSignature = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.translationService.initialize();
    widget.storageService.loadAll();
    _initCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusDimTimer?.cancel();
    _focusIndicatorTimer?.cancel();
    _translationSub?.cancel();
    _overlayData.dispose();
    _uniqueWordsNotifier.dispose();
    _activeEntryNotifier.dispose();
    _loadingEntryNotifier.dispose();
    _lockedWordNotifier.dispose();
    _focusPointNotifier.dispose();
    _focusDimmedNotifier.dispose();
    _aeAfLockedNotifier.dispose();
    _exposureNotifier.dispose();
    _zoomNotifier.dispose();
    _disposeCamera();
    _textRecognizer.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) {
      if (state == AppLifecycleState.resumed && _permissionDenied) {
        _initCamera();
      }
      return;
    }
    if (state == AppLifecycleState.inactive) {
      _disposeCamera();
    } else if (state == AppLifecycleState.resumed) {
      _initCamera();
    }
  }

  Future<void> _disposeCamera() async {
    final controller = _cameraController;
    _cameraController = null;
    if (controller != null) {
      try {
        if (controller.value.isStreamingImages) {
          await controller.stopImageStream();
        }
      } catch (_) {}
      try {
        await controller.dispose();
      } catch (_) {}
    }
  }

  Future<void> _initCamera() async {
    if (!mounted) return;
    setState(() {
      _initializingCamera = true;
      _cameraError = null;
      _permissionDenied = false;
    });

    try {
      final status = await Permission.camera.request();
      if (!status.isGranted) {
        if (!mounted) return;
        setState(() {
          _initializingCamera = false;
          _permissionDenied = true;
        });
        return;
      }

      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        if (!mounted) return;
        setState(() {
          _initializingCamera = false;
          _cameraError = 'ไม่พบกล้องบนอุปกรณ์นี้';
        });
        return;
      }

      final backCamera = _cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => _cameras.first,
      );

      final controller = CameraController(
        backCamera,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
      );

      await controller.initialize();
      await controller.setFocusMode(FocusMode.auto);

      final minZoom = await controller.getMinZoomLevel();
      final maxZoom = await controller.getMaxZoomLevel();
      var minExp = -2.0;
      var maxExp = 2.0;
      try {
        minExp = await controller.getMinExposureOffset();
        maxExp = await controller.getMaxExposureOffset();
      } catch (_) {}

      if (!mounted) {
        await controller.dispose();
        return;
      }

      _cameraController = controller;
      _minZoom = minZoom;
      _maxZoom = maxZoom.clamp(minZoom, 6.0);
      _currentZoom = minZoom;
      _zoomNotifier.value = minZoom;
      _minExposure = minExp;
      _maxExposure = maxExp > minExp ? maxExp : minExp + 4.0;
      _currentExposure = 0.0;
      _exposureNotifier.value = 0.0;

      setState(() {
        _initializingCamera = false;
        _torchOn = false;
      });

      await _startImageStream();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initializingCamera = false;
        _cameraError = 'ไม่สามารถเปิดกล้องได้: $e';
      });
    }
  }

  Future<void> _startImageStream() async {
    final controller = _cameraController;
    if (controller == null ||
        !controller.value.isInitialized ||
        controller.value.isStreamingImages) {
      return;
    }
    try {
      await controller.startImageStream(_onCameraFrame);
    } catch (_) {}
  }

  Future<void> _stopImageStream() async {
    final controller = _cameraController;
    if (controller == null || !controller.value.isStreamingImages) return;
    try {
      await controller.stopImageStream();
    } catch (_) {}
  }

  Future<void> _onCameraFrame(CameraImage image) async {
    if (!mounted || _livePaused || _processingFrame || _capturingPhoto) return;

    final now = DateTime.now();
    final throttleMs = _lockedWordNotifier.value != null ? 550 : 360;
    if (now.difference(_lastFrameTime).inMilliseconds < throttleMs) return;

    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;

    _processingFrame = true;
    _lastFrameTime = now;

    try {
      final inputImage = CameraInputImageConverter.fromCameraImage(
        image: image,
        camera: controller.description,
        deviceOrientation: controller.value.deviceOrientation,
      );
      if (inputImage == null) return;

      final recognized = await _textRecognizer.processImage(inputImage);
      final extracted = VocabExtractor.extractFromRecognizedText(recognized);
      final unique = VocabExtractor.uniqueWords(extracted);
      final effectiveSize = CameraInputImageConverter.effectiveImageSize(
        image,
        controller.description,
        controller.value.deviceOrientation,
      );

      if (!mounted || _livePaused) return;

      _overlayData.value = OverlayFrameData(
        words: extracted,
        imageSize: effectiveSize,
        selectedNormalized: _lockedWordNotifier.value,
      );

      final signature = unique.take(10).map((w) => w.normalized).join('|');
      if (signature != _lastWordsSignature) {
        _lastWordsSignature = signature;
        _uniqueWordsNotifier.value = unique;
      }

      final target = VocabExtractor.findReticleTarget(
        extracted,
        effectiveSize,
        _normalizedReticle,
      );
      if (target != null) {
        _handleLiveTarget(target);
      }
    } catch (_) {
      // Keep stream resilient on transient OCR errors.
    } finally {
      _processingFrame = false;
    }
  }

  void _handleLiveTarget(ScannedWord target) {
    if (target.normalized == _lockedWordNotifier.value) return;

    if (target.normalized == _pendingNormalized) {
      _pendingStabilityCount += 1;
    } else {
      _pendingNormalized = target.normalized;
      _pendingStabilityCount = 1;
    }

    // Require 2 consecutive matching frames to eliminate reticle jitter.
    if (_pendingStabilityCount >= 2) {
      _selectAndTranslate(target.text, target.normalized);
    }
  }

  void _selectAndTranslate(String displayWord, String normalized) {
    if (_lockedWordNotifier.value == normalized &&
        _activeEntryNotifier.value != null) {
      return;
    }

    _translationSub?.cancel();
    _lockedWordNotifier.value = normalized;
    _overlayData.value = _overlayData.value.copyWith(
      selectedNormalized: normalized,
    );
    _loadingEntryNotifier.value = true;

    _translationSub = widget.translationService
        .translateWordStream(displayWord, enrichOnline: true)
        .listen(
          (entry) {
            if (!mounted || _lockedWordNotifier.value != normalized) return;
            _activeEntryNotifier.value = entry;
            _loadingEntryNotifier.value = false;
          },
          onDone: () {
            if (mounted && _lockedWordNotifier.value == normalized) {
              _loadingEntryNotifier.value = false;
            }
          },
        );
  }

  void _clearSelection() {
    _translationSub?.cancel();
    _lockedWordNotifier.value = null;
    _activeEntryNotifier.value = null;
    _loadingEntryNotifier.value = false;
    _overlayData.value = _overlayData.value.copyWith(clearSelection: true);
  }

  Future<void> _captureAndOpenPage() async {
    final controller = _cameraController;
    if (controller == null ||
        !controller.value.isInitialized ||
        _capturingPhoto) {
      return;
    }

    HapticFeedback.mediumImpact();
    setState(() => _capturingPhoto = true);

    try {
      await _stopImageStream();
      final photo = await controller.takePicture();
      if (!mounted) return;
      await Navigator.of(context).push(
        CupertinoPageRoute(
          builder: (_) => CapturedScanScreen(
            imagePath: photo.path,
            translationService: widget.translationService,
            ttsService: widget.ttsService,
            storageService: widget.storageService,
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ถ่ายภาพไม่สำเร็จ: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _capturingPhoto = false);
        if (!_livePaused) {
          await _startImageStream();
        }
      }
    }
  }

  Future<void> _pickFromGallery() async {
    try {
      final picked = await _imagePicker.pickImage(source: ImageSource.gallery);
      if (picked == null || !mounted) return;
      await _stopImageStream();
      if (!mounted) return;
      await Navigator.of(context).push(
        CupertinoPageRoute(
          builder: (_) => CapturedScanScreen(
            imagePath: picked.path,
            translationService: widget.translationService,
            ttsService: widget.ttsService,
            storageService: widget.storageService,
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('เปิดคลังภาพไม่สำเร็จ: $e')),
        );
      }
    } finally {
      if (mounted && !_livePaused) {
        await _startImageStream();
      }
    }
  }

  void _openDemoPage() {
    Navigator.of(context).push(
      CupertinoPageRoute(
        builder: (_) => CapturedScanScreen(
          demoMode: true,
          translationService: widget.translationService,
          ttsService: widget.ttsService,
          storageService: widget.storageService,
        ),
      ),
    );
  }

  Future<void> _toggleTorch() async {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;
    try {
      final next = !_torchOn;
      await controller.setFlashMode(next ? FlashMode.torch : FlashMode.off);
      setState(() => _torchOn = next);
    } catch (_) {}
  }

  Future<void> _togglePause() async {
    HapticFeedback.selectionClick();
    final next = !_livePaused;
    setState(() => _livePaused = next);
    if (next) {
      await _stopImageStream();
    } else {
      await _startImageStream();
    }
  }

  Future<void> _applyCameraFocus(
    Offset localPosition,
    BoxConstraints constraints, {
    required bool lock,
  }) async {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;

    final clampedX = localPosition.dx.clamp(40.0, constraints.maxWidth - 40.0);
    final clampedY = localPosition.dy.clamp(60.0, constraints.maxHeight - 60.0);
    final dx = (clampedX / constraints.maxWidth).clamp(0.0, 1.0);
    final dy = (clampedY / constraints.maxHeight).clamp(0.0, 1.0);

    _aeAfLockedNotifier.value = lock;
    _focusDimmedNotifier.value = false;
    _focusPointNotifier.value = Offset(clampedX, clampedY);
    _scheduleFocusReticleTimers(locked: lock);

    try {
      await controller.setFocusPoint(Offset(dx, dy));
      await controller.setExposurePoint(Offset(dx, dy));
      await controller.setFocusMode(
        lock ? FocusMode.locked : FocusMode.auto,
      );
      await controller.setExposureMode(
        lock ? ExposureMode.locked : ExposureMode.auto,
      );
    } catch (_) {}
  }

  void _scheduleFocusReticleTimers({required bool locked}) {
    _focusDimTimer?.cancel();
    _focusIndicatorTimer?.cancel();
    if (locked) return;

    _focusDimTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) _focusDimmedNotifier.value = true;
    });
    _focusIndicatorTimer = Timer(const Duration(milliseconds: 3400), () {
      if (mounted) _focusPointNotifier.value = null;
    });
  }

  Future<void> _setHardwareExposure(double nextExposure) async {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;
    final clamped = nextExposure.clamp(_minExposure, _maxExposure);
    if ((clamped - _currentExposure).abs() < 0.04) return;
    _currentExposure = clamped;
    _exposureNotifier.value = clamped;
    _focusDimmedNotifier.value = false;
    _scheduleFocusReticleTimers(locked: _aeAfLockedNotifier.value);
    try {
      await controller.setExposureOffset(clamped);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.darkStatusBar,
      child: Scaffold(
        backgroundColor: AppTheme.opticalBlack,
        body: Stack(
          fit: StackFit.expand,
          children: [
            _buildCameraLayer(),
            // Subtle top & bottom gradient scrims for legible chrome without blur.
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.18, 0.65, 1.0],
                    colors: [
                      Colors.black.withValues(alpha: 0.62),
                      Colors.transparent,
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.72),
                    ],
                  ),
                ),
              ),
            ),
            if (!_initializingCamera &&
                _cameraError == null &&
                !_permissionDenied)
              _buildReticleOverlay(),
            SafeArea(
              child: Column(
                children: [
                  _buildTopBar(),
                  _buildAeAfLockBanner(),
                  const Spacer(),
                  _buildZoomPill(),
                  _buildDetectedRibbon(),
                  _buildDictionaryDock(),
                  _buildBottomShutterBar(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCameraLayer() {
    if (_initializingCamera) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(
              strokeWidth: 2,
              color: AppTheme.goldDark,
            ),
            SizedBox(height: 12),
            Text(
              'กำลังเตรียมกล้อง...',
              style: TextStyle(
                color: AppTheme.opticalInkSecondary,
                fontSize: 13.5,
              ),
            ),
          ],
        ),
      );
    }

    if (_permissionDenied || _cameraError != null) {
      return Container(
        color: AppTheme.opticalSurface,
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.06),
                  shape: BoxShape.circle,
                  border: Border.all(color: AppTheme.opticalBorder),
                ),
                child: const Icon(
                  CupertinoIcons.camera,
                  color: AppTheme.goldDark,
                  size: 26,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                _permissionDenied
                    ? 'ต้องการสิทธิ์การใช้งานกล้อง'
                    : 'กล้องไม่พร้อมใช้งาน',
                style: const TextStyle(
                  color: AppTheme.opticalInkPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _permissionDenied
                    ? 'อนุญาตการเข้าถึงกล้องเพื่อสแกนคำศัพท์จากหนังสือ หรือเปิดภาพจากคลังภาพ'
                    : (_cameraError ?? 'ไม่พบกล้องบนอุปกรณ์นี้'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppTheme.opticalInkSecondary,
                  fontSize: 13.5,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  if (_permissionDenied)
                    FilledButton(
                      onPressed: openAppSettings,
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.oxfordNavy,
                        foregroundColor: Colors.white,
                      ),
                      child: const Text('เปิดการตั้งค่า'),
                    ),
                  OutlinedButton(
                    onPressed: _initCamera,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.opticalInkPrimary,
                      side: const BorderSide(color: AppTheme.opticalBorder),
                    ),
                    child: const Text('ลองใหม่'),
                  ),
                  FilledButton(
                    onPressed: _openDemoPage,
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.12),
                      foregroundColor: AppTheme.opticalInkPrimary,
                    ),
                    child: const Text('เปิดหน้าตัวอย่าง'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final controller = _cameraController!;
    return LayoutBuilder(
      builder: (context, constraints) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) => _applyCameraFocus(
            details.localPosition,
            constraints,
            lock: false,
          ),
          onLongPressStart: (details) {
            HapticFeedback.mediumImpact();
            _applyCameraFocus(
              details.localPosition,
              constraints,
              lock: true,
            );
          },
          onScaleStart: (details) {
            _baseZoom = _currentZoom;
            _dragStartExposure = _currentExposure;
            _dragStartFocalPoint = details.localFocalPoint;
          },
          onScaleUpdate: (details) async {
            if (details.pointerCount >= 2) {
              final next = (_baseZoom * details.scale).clamp(
                _minZoom,
                _maxZoom,
              );
              if ((next - _currentZoom).abs() < 0.04) return;
              _currentZoom = next;
              _zoomNotifier.value = next;
              try {
                await controller.setZoomLevel(next);
              } catch (_) {}
            } else if (_focusPointNotifier.value != null &&
                _dragStartFocalPoint != null) {
              final dy = details.localFocalPoint.dy - _dragStartFocalPoint!.dy;
              if (dy.abs() > 8) {
                final span = (_maxExposure - _minExposure).clamp(1.0, 8.0);
                await _setHardwareExposure(
                  _dragStartExposure - (dy / 180.0) * (span / 2),
                );
              }
            }
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: FittedBox(
                  fit: BoxFit.cover,
                  child: SizedBox(
                    width: controller.value.previewSize?.height ?? 720,
                    height: controller.value.previewSize?.width ?? 1280,
                    child: CameraPreview(controller),
                  ),
                ),
              ),
              CustomPaint(
                painter: WordOverlayPainter(
                  listenable: _overlayData,
                  cover: true,
                ),
              ),
              ValueListenableBuilder<Offset?>(
                valueListenable: _focusPointNotifier,
                builder: (context, point, _) {
                  if (point == null) return const SizedBox.shrink();
                  final flipLeft = point.dx > constraints.maxWidth - 104;
                  return ValueListenableBuilder<bool>(
                    valueListenable: _focusDimmedNotifier,
                    builder: (context, dimmed, _) {
                      return ValueListenableBuilder<double>(
                        valueListenable: _exposureNotifier,
                        builder: (context, exposure, _) {
                          final norm = _maxExposure > _minExposure
                              ? ((exposure - _minExposure) /
                                      (_maxExposure - _minExposure))
                                  .clamp(0.0, 1.0)
                              : 0.5;
                          return Positioned(
                            left: point.dx - (flipLeft ? 64 : 36),
                            top: point.dy - 44,
                            child: IgnorePointer(
                              child: AnimatedOpacity(
                                opacity: dimmed ? 0.42 : 1.0,
                                duration: const Duration(milliseconds: 240),
                                child: CustomPaint(
                                  size: const Size(100, 88),
                                  painter: _CameraFocusSquarePainter(
                                    sunNormalized: norm,
                                    flipLeft: flipLeft,
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      );
                    },
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildReticleOverlay() {
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final rect = Rect.fromLTRB(
            _normalizedReticle.left * constraints.maxWidth,
            _normalizedReticle.top * constraints.maxHeight,
            _normalizedReticle.right * constraints.maxWidth,
            _normalizedReticle.bottom * constraints.maxHeight,
          );
          return Stack(
            children: [
              Positioned.fromRect(
                rect: rect,
                child: ValueListenableBuilder<String?>(
                  valueListenable: _lockedWordNotifier,
                  builder: (context, locked, _) {
                    return CustomPaint(
                      painter: _OpticalReticlePainter(active: locked != null),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Vocab Scanner',
                style: TextStyle(
                  color: AppTheme.opticalInkPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 2),
              ValueListenableBuilder<TranslationModelStatus>(
                valueListenable: widget.translationService.modelStatus,
                builder: (context, status, _) {
                  final (label, dotColor) = switch (status) {
                    TranslationModelStatus.ready => (
                      'Offline Ready',
                      AppTheme.goldDark,
                    ),
                    TranslationModelStatus.downloading => (
                      'Syncing TH',
                      AppTheme.opticalInkSecondary,
                    ),
                    TranslationModelStatus.checking => (
                      'Checking',
                      AppTheme.opticalInkSecondary,
                    ),
                    TranslationModelStatus.offlineFallback => (
                      'Online Mode',
                      AppTheme.opticalInkSecondary,
                    ),
                  };
                  return GestureDetector(
                    onTap: status == TranslationModelStatus.offlineFallback
                        ? widget.translationService.retryModelDownload
                        : null,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: dotColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          label,
                          style: const TextStyle(
                            color: AppTheme.opticalInkSecondary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
          const Spacer(),
          _TopChromeButton(
            onTap: _toggleTorch,
            active: _torchOn,
            child: Icon(
              _torchOn ? CupertinoIcons.bolt_fill : CupertinoIcons.bolt_slash,
              color: _torchOn ? AppTheme.goldDark : AppTheme.opticalInkPrimary,
              size: 18,
            ),
          ),
          const SizedBox(width: 8),
          ListenableBuilder(
            listenable: widget.storageService,
            builder: (context, _) {
              final count = widget.storageService.items.length;
              return _TopChromeButton(
                onTap: () {
                  Navigator.of(context).push(
                    CupertinoPageRoute(
                      builder: (_) => SavedVocabScreen(
                        storageService: widget.storageService,
                        ttsService: widget.ttsService,
                      ),
                    ),
                  );
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      CupertinoIcons.bookmark_fill,
                      color: AppTheme.goldDark,
                      size: 16,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '$count',
                      style: const TextStyle(
                        color: AppTheme.opticalInkPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildAeAfLockBanner() {
    return ValueListenableBuilder<bool>(
      valueListenable: _aeAfLockedNotifier,
      builder: (context, locked, _) {
        if (!locked) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppTheme.goldDark,
              borderRadius: BorderRadius.circular(6),
            ),
            child: const Text(
              'AE/AF LOCK',
              style: TextStyle(
                color: AppTheme.opticalBlack,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.7,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildZoomPill() {
    return ValueListenableBuilder<double>(
      valueListenable: _zoomNotifier,
      builder: (context, zoom, _) {
        if (zoom <= 1.05) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppTheme.opticalChrome,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.opticalBorder, width: 0.75),
            ),
            child: Text(
              '${zoom.toStringAsFixed(1)}×',
              style: const TextStyle(
                color: AppTheme.goldDark,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDetectedRibbon() {
    return ValueListenableBuilder<List<ScannedWord>>(
      valueListenable: _uniqueWordsNotifier,
      builder: (context, words, _) {
        if (words.isEmpty) return const SizedBox.shrink();
        return ValueListenableBuilder<String?>(
          valueListenable: _lockedWordNotifier,
          builder: (context, locked, _) {
            final count = words.length.clamp(0, 10);
            return SizedBox(
              height: 34,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                scrollDirection: Axis.horizontal,
                itemCount: count,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (context, index) {
                  final word = words[index];
                  final isSelected = word.normalized == locked;
                  return GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _selectAndTranslate(word.text, word.normalized);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppTheme.goldDark
                            : AppTheme.opticalChrome,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isSelected
                              ? AppTheme.goldDark
                              : AppTheme.opticalBorder,
                          width: 0.75,
                        ),
                      ),
                      child: Text(
                        word.text,
                        style: TextStyle(
                          color: isSelected
                              ? AppTheme.opticalBlack
                              : AppTheme.opticalInkPrimary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildDictionaryDock() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      child: ValueListenableBuilder<VocabEntry?>(
        valueListenable: _activeEntryNotifier,
        builder: (context, entry, _) {
          return ValueListenableBuilder<bool>(
            valueListenable: _loadingEntryNotifier,
            builder: (context, isLoading, _) {
              return ListenableBuilder(
                listenable: widget.storageService,
                builder: (context, _) {
                  final isSaved =
                      entry != null && widget.storageService.isSaved(entry.word);
                  return VocabDetailCard(
                    entry: entry,
                    isLoading: isLoading,
                    isSaved: isSaved,
                    variant: VocabCardVariant.darkOverlay,
                    onSpeak: () {
                      if (entry != null) {
                        widget.ttsService.speak(entry.word);
                      }
                    },
                    onToggleSave: () async {
                      if (entry != null) {
                        await widget.storageService.toggleSave(entry);
                      }
                    },
                    onClose: entry != null ? _clearSelection : null,
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildBottomShutterBar() {
    final cameraReady =
        _cameraController != null && _cameraController!.value.isInitialized;

    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 0, 28, 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _ControlCircleButton(
            icon: CupertinoIcons.photo_on_rectangle,
            label: 'คลังภาพ',
            onTap: _pickFromGallery,
          ),
          GestureDetector(
            onTap: cameraReady ? _captureAndOpenPage : _openDemoPage,
            child: Container(
              width: 70,
              height: 70,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 3),
              ),
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _capturingPhoto ? AppTheme.goldDark : Colors.white,
                ),
                child: _capturingPhoto
                    ? const Padding(
                        padding: EdgeInsets.all(18),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.black,
                        ),
                      )
                    : Icon(
                        cameraReady
                            ? CupertinoIcons.camera_fill
                            : CupertinoIcons.book,
                        color: AppTheme.inkPrimary,
                        size: 24,
                      ),
              ),
            ),
          ),
          _ControlCircleButton(
            icon: _livePaused
                ? CupertinoIcons.play_fill
                : CupertinoIcons.pause_fill,
            label: _livePaused ? 'สแกนต่อ' : 'พักภาพ',
            active: _livePaused,
            onTap: _togglePause,
          ),
        ],
      ),
    );
  }
}

class _TopChromeButton extends StatelessWidget {
  const _TopChromeButton({
    required this.onTap,
    required this.child,
    this.active = false,
  });

  final VoidCallback onTap;
  final Widget child;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          color: AppTheme.opticalChrome,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: active ? AppTheme.goldDark : AppTheme.opticalBorder,
            width: 0.75,
          ),
        ),
        alignment: Alignment.center,
        child: child,
      ),
    );
  }
}

class _ControlCircleButton extends StatelessWidget {
  const _ControlCircleButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 56,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: active ? AppTheme.goldDark : AppTheme.opticalChrome,
                border: Border.all(
                  color: active ? AppTheme.goldDark : AppTheme.opticalBorder,
                  width: 0.75,
                ),
              ),
              child: Icon(
                icon,
                color: active ? AppTheme.opticalBlack : AppTheme.opticalInkPrimary,
                size: 19,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              style: const TextStyle(
                color: AppTheme.opticalInkSecondary,
                fontSize: 11,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OpticalReticlePainter extends CustomPainter {
  const _OpticalReticlePainter({required this.active});

  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final bracketPaint = Paint()
      ..color = active ? AppTheme.goldDark : Colors.white.withValues(alpha: 0.85)
      ..strokeWidth = active ? 2.0 : 1.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.square;

    const len = 18.0;
    const r = 10.0;

    // Top-left
    canvas.drawPath(
      Path()
        ..moveTo(0, len)
        ..lineTo(0, r)
        ..quadraticBezierTo(0, 0, r, 0)
        ..lineTo(len, 0),
      bracketPaint,
    );
    // Top-right
    canvas.drawPath(
      Path()
        ..moveTo(size.width - len, 0)
        ..lineTo(size.width - r, 0)
        ..quadraticBezierTo(size.width, 0, size.width, r)
        ..lineTo(size.width, len),
      bracketPaint,
    );
    // Bottom-left
    canvas.drawPath(
      Path()
        ..moveTo(0, size.height - len)
        ..lineTo(0, size.height - r)
        ..quadraticBezierTo(0, size.height, r, size.height)
        ..lineTo(len, size.height),
      bracketPaint,
    );
    // Bottom-right
    canvas.drawPath(
      Path()
        ..moveTo(size.width - len, size.height)
        ..lineTo(size.width - r, size.height)
        ..quadraticBezierTo(
          size.width,
          size.height,
          size.width,
          size.height - r,
        )
        ..lineTo(size.width, size.height - len),
      bracketPaint,
    );

    // Subtle reading guide baseline in center.
    final baselinePaint = Paint()
      ..color = (active ? AppTheme.goldDark : Colors.white).withValues(
        alpha: active ? 0.35 : 0.16,
      )
      ..strokeWidth = 0.75;
    final midY = size.height / 2;
    canvas.drawLine(
      Offset(20, midY),
      Offset(size.width - 20, midY),
      baselinePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _OpticalReticlePainter oldDelegate) {
    return oldDelegate.active != active;
  }
}

class _CameraFocusSquarePainter extends CustomPainter {
  const _CameraFocusSquarePainter({
    required this.sunNormalized,
    required this.flipLeft,
  });

  final double sunNormalized;
  final bool flipLeft;

  @override
  void paint(Canvas canvas, Size size) {
    final squareLeft = flipLeft ? 28.0 : 0.0;
    const squareSize = 72.0;
    const squareTop = 8.0;
    final box = Rect.fromLTWH(squareLeft, squareTop, squareSize, squareSize);

    final boxPaint = Paint()
      ..color = AppTheme.goldDark
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    canvas.drawRect(box, boxPaint);

    // 4 inward midpoint tick marks like iOS Camera.
    const tick = 6.0;
    canvas.drawLine(
      Offset(box.center.dx, box.top),
      Offset(box.center.dx, box.top + tick),
      boxPaint,
    );
    canvas.drawLine(
      Offset(box.center.dx, box.bottom),
      Offset(box.center.dx, box.bottom - tick),
      boxPaint,
    );
    canvas.drawLine(
      Offset(box.left, box.center.dy),
      Offset(box.left + tick, box.center.dy),
      boxPaint,
    );
    canvas.drawLine(
      Offset(box.right, box.center.dy),
      Offset(box.right - tick, box.center.dy),
      boxPaint,
    );

    // Attached vertical exposure sun rail.
    final railX = flipLeft ? 10.0 : box.right + 14.0;
    const railTop = 4.0;
    final railBottom = size.height - 4.0;
    final railPaint = Paint()
      ..color = AppTheme.goldDark.withValues(alpha: 0.45)
      ..strokeWidth = 1.0;

    canvas.drawLine(
      Offset(railX, railTop),
      Offset(railX, railBottom),
      railPaint,
    );

    final sunY = railBottom - sunNormalized * (railBottom - railTop);
    final sunBgPaint = Paint()..color = Colors.black.withValues(alpha: 0.65);
    canvas.drawCircle(Offset(railX, sunY), 7.5, sunBgPaint);
    canvas.drawCircle(
      Offset(railX, sunY),
      3.5,
      Paint()..color = AppTheme.goldDark,
    );
  }

  @override
  bool shouldRepaint(covariant _CameraFocusSquarePainter oldDelegate) {
    return oldDelegate.sunNormalized != sunNormalized ||
        oldDelegate.flipLeft != flipLeft;
  }
}
