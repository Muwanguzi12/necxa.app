import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';

/// Holds camera configuration and viewport geometry helpers scoped exclusively
/// to the Listing Wizard "Hold ID" step (`subStep == 2`).
///
/// Other verification steps (`subStep == 0, 1, 3`) continue using their
/// existing `ResolutionPreset.high` and scaling logic untouched.
class HoldIdCameraGeometry {
  HoldIdCameraGeometry._();

  /// Sub-step index for "Hold ID next to face" in `_Step3Identity`.
  static const int holdIdSubStep = 2;

  /// Prioritized presets for Hold-ID so CameraX selects the full uncropped
  /// `4:3` sensor when supported instead of cropping to `16:9` (`high`),
  /// safely falling back if a device camera HAL rejects higher presets.
  static const List<ResolutionPreset> holdIdResolutionPresets = [
    ResolutionPreset.max,
    ResolutionPreset.veryHigh,
    ResolutionPreset.high,
  ];

  /// Default preset list for all non-Hold-ID verification steps.
  static const List<ResolutionPreset> defaultResolutionPresets = [
    ResolutionPreset.high,
  ];

  /// Returns `true` only when [subStep] is the Hold-ID capture step (`2`).
  static bool isHoldIdSubStep(int subStep) => subStep == holdIdSubStep;

  /// Returns the ordered [ResolutionPreset] candidates for [subStep].
  static List<ResolutionPreset> resolutionPresetsForSubStep(int subStep) {
    return isHoldIdSubStep(subStep)
        ? holdIdResolutionPresets
        : defaultResolutionPresets;
  }

  /// Resolves the orientation that `CameraPreview` uses to compute its
  /// intrinsic `AspectRatio`.
  static DeviceOrientation effectiveCameraOrientation(CameraValue value) {
    return value.recordingOrientation ??
        value.previewPauseOrientation ??
        value.lockedCaptureOrientation ??
        value.deviceOrientation;
  }

  /// Returns `true` when [orientation] places the camera stream in landscape.
  static bool isOrientationLandscape(DeviceOrientation orientation) {
    return orientation == DeviceOrientation.landscapeLeft ||
        orientation == DeviceOrientation.landscapeRight;
  }

  /// Matches `CameraPreview`'s internal aspect ratio calculation from the
  /// controller's raw [sensorAspectRatio] (`width / height`, landscape) and
  /// [effectiveOrientation].
  static double resolvePreviewAspectRatio({
    required double sensorAspectRatio,
    required DeviceOrientation effectiveOrientation,
  }) {
    final safeSensorAspect =
        sensorAspectRatio.isFinite && sensorAspectRatio > 0
            ? sensorAspectRatio
            : (4.0 / 3.0);
    return isOrientationLandscape(effectiveOrientation)
        ? safeSensorAspect
        : (1.0 / safeSensorAspect);
  }

  /// Computes the uniform scale factor needed for a child of
  /// [previewAspectRatio] to cover 100% of a viewport of [viewportAspectRatio]
  /// (`BoxFit.cover`, with no maximum clamp leaving uncovered side margins).
  static double computeCoverScale({
    required double viewportAspectRatio,
    required double previewAspectRatio,
  }) {
    if (!viewportAspectRatio.isFinite ||
        viewportAspectRatio <= 0 ||
        !previewAspectRatio.isFinite ||
        previewAspectRatio <= 0) {
      return 1.0;
    }
    return math.max(
      viewportAspectRatio / previewAspectRatio,
      previewAspectRatio / viewportAspectRatio,
    );
  }

  /// Computes the child `SizedBox` dimensions before `FittedBox(fit: cover)`
  /// scales it to completely fill [viewportSize].
  static Size computePreviewBoxSize({
    required Size viewportSize,
    required double previewAspectRatio,
  }) {
    final safeWidth = viewportSize.width.isFinite && viewportSize.width > 0
        ? viewportSize.width
        : 1.0;
    final safeAspect =
        previewAspectRatio.isFinite && previewAspectRatio > 0
            ? previewAspectRatio
            : (3.0 / 4.0);
    return Size(safeWidth, safeWidth / safeAspect);
  }
}
