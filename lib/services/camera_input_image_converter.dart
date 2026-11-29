import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

/// Converts live [CameraImage] frames into ML Kit [InputImage] objects across
/// both iOS (`bgra8888`) and Android (`nv21` or 3-plane `yuv_420_888`) using a
/// reusable scratch buffer to avoid per-frame allocations.
class CameraInputImageConverter {
  static const Map<DeviceOrientation, int> _orientations = {
    DeviceOrientation.portraitUp: 0,
    DeviceOrientation.landscapeLeft: 90,
    DeviceOrientation.portraitDown: 180,
    DeviceOrientation.landscapeRight: 270,
  };

  /// Reused across frames when Android delivers 3-plane YUV_420_888.
  /// Safe because live OCR frame processing is serialized one frame at a time.
  static Uint8List? _nv21Scratch;

  static InputImage? fromCameraImage({
    required CameraImage image,
    required CameraDescription camera,
    required DeviceOrientation deviceOrientation,
  }) {
    final rotation = _computeRotation(
      camera: camera,
      deviceOrientation: deviceOrientation,
    );
    if (rotation == null) return null;

    if (Platform.isIOS) {
      if (image.planes.isEmpty) return null;
      final plane = image.planes.first;
      return InputImage.fromBytes(
        bytes: plane.bytes,
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: rotation,
          format: InputImageFormat.bgra8888,
          bytesPerRow: plane.bytesPerRow,
        ),
      );
    }

    if (Platform.isAndroid) {
      if (image.planes.length == 1 &&
          image.format.group == ImageFormatGroup.nv21) {
        final plane = image.planes.first;
        return InputImage.fromBytes(
          bytes: plane.bytes,
          metadata: InputImageMetadata(
            size: Size(image.width.toDouble(), image.height.toDouble()),
            rotation: rotation,
            format: InputImageFormat.nv21,
            bytesPerRow: plane.bytesPerRow,
          ),
        );
      }

      if (image.planes.length >= 3) {
        final nv21Bytes = _yuv420ToNv21(image);
        return InputImage.fromBytes(
          bytes: nv21Bytes,
          metadata: InputImageMetadata(
            size: Size(image.width.toDouble(), image.height.toDouble()),
            rotation: rotation,
            format: InputImageFormat.nv21,
            bytesPerRow: image.width,
          ),
        );
      }
    }

    return null;
  }

  /// Computes the display-aligned image size after ML Kit applies rotation.
  static Size effectiveImageSize(
    CameraImage image,
    CameraDescription camera,
    DeviceOrientation deviceOrientation,
  ) {
    final rotation = _computeRotation(
      camera: camera,
      deviceOrientation: deviceOrientation,
    );
    final isRotated =
        rotation == InputImageRotation.rotation90deg ||
        rotation == InputImageRotation.rotation270deg;
    if (isRotated) {
      return Size(image.height.toDouble(), image.width.toDouble());
    }
    return Size(image.width.toDouble(), image.height.toDouble());
  }

  static InputImageRotation? _computeRotation({
    required CameraDescription camera,
    required DeviceOrientation deviceOrientation,
  }) {
    final sensorOrientation = camera.sensorOrientation;
    if (Platform.isIOS) {
      return InputImageRotationValue.fromRawValue(sensorOrientation);
    }

    var rotationCompensation = _orientations[deviceOrientation];
    if (rotationCompensation == null) return null;

    if (camera.lensDirection == CameraLensDirection.front) {
      rotationCompensation = (sensorOrientation + rotationCompensation) % 360;
    } else {
      rotationCompensation =
          (sensorOrientation - rotationCompensation + 360) % 360;
    }
    return InputImageRotationValue.fromRawValue(rotationCompensation);
  }

  static Uint8List _yuv420ToNv21(CameraImage image) {
    final width = image.width;
    final height = image.height;
    final ySize = width * height;
    final totalSize = ySize + (ySize ~/ 2);

    var nv21 = _nv21Scratch;
    if (nv21 == null || nv21.length != totalSize) {
      nv21 = Uint8List(totalSize);
      _nv21Scratch = nv21;
    }

    final yPlane = image.planes[0];
    final uPlane = image.planes[1];
    final vPlane = image.planes[2];

    final yBytes = yPlane.bytes;
    final uBytes = uPlane.bytes;
    final vBytes = vPlane.bytes;

    // Fast path when Y plane has no row-stride padding.
    var dstIndex = 0;
    if (yPlane.bytesPerRow == width) {
      nv21.setRange(0, ySize, yBytes, 0);
      dstIndex = ySize;
    } else {
      for (var row = 0; row < height; row++) {
        final srcRowStart = row * yPlane.bytesPerRow;
        nv21.setRange(dstIndex, dstIndex + width, yBytes, srcRowStart);
        dstIndex += width;
      }
    }

    final uvHeight = height ~/ 2;
    final uvWidth = width ~/ 2;
    final uPixelStride = uPlane.bytesPerPixel ?? 1;
    final vPixelStride = vPlane.bytesPerPixel ?? 1;
    final uRowStride = uPlane.bytesPerRow;
    final vRowStride = vPlane.bytesPerRow;

    for (var row = 0; row < uvHeight; row++) {
      final uRowStart = row * uRowStride;
      final vRowStart = row * vRowStride;
      for (var col = 0; col < uvWidth; col++) {
        nv21[dstIndex++] = vBytes[vRowStart + col * vPixelStride];
        nv21[dstIndex++] = uBytes[uRowStart + col * uPixelStride];
      }
    }

    return nv21;
  }
}
