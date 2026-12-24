import 'package:camera/camera.dart';
import 'package:flutter/painting.dart' show BoxFit, applyBoxFit;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:necxa_flutter/utils/hold_id_camera.dart';

void main() {
  group('HoldIdCameraGeometry', () {
    test('targets only subStep == 2 (Hold ID) for uncropped sensor presets', () {
      expect(HoldIdCameraGeometry.isHoldIdSubStep(2), isTrue);
      for (final otherStep in [0, 1, 3, 4]) {
        expect(HoldIdCameraGeometry.isHoldIdSubStep(otherStep), isFalse);
        expect(
          HoldIdCameraGeometry.resolutionPresetsForSubStep(otherStep),
          [ResolutionPreset.high],
        );
      }
      expect(
        HoldIdCameraGeometry.resolutionPresetsForSubStep(2),
        [
          ResolutionPreset.max,
          ResolutionPreset.veryHigh,
          ResolutionPreset.high,
        ],
      );
    });

    test('resolves preview aspect ratio matching CameraPreview orientation precedence', () {
      const description = CameraDescription(
        name: '0',
        lensDirection: CameraLensDirection.back,
        sensorOrientation: 90,
      );

      final portraitValue = const CameraValue.uninitialized(description).copyWith(
        isInitialized: true,
        previewSize: const Size(1600, 1200),
        deviceOrientation: DeviceOrientation.portraitUp,
      );
      expect(
        HoldIdCameraGeometry.effectiveCameraOrientation(portraitValue),
        DeviceOrientation.portraitUp,
      );
      expect(
        HoldIdCameraGeometry.resolvePreviewAspectRatio(
          sensorAspectRatio: portraitValue.aspectRatio,
          effectiveOrientation:
              HoldIdCameraGeometry.effectiveCameraOrientation(portraitValue),
        ),
        closeTo(0.75, 0.001),
      );

      const lockedLandscapeValue = CameraValue(
        isInitialized: true,
        previewSize: Size(1600, 1200),
        isRecordingVideo: false,
        isTakingPicture: false,
        isStreamingImages: false,
        isRecordingPaused: false,
        flashMode: FlashMode.auto,
        exposureMode: ExposureMode.auto,
        focusMode: FocusMode.auto,
        exposurePointSupported: false,
        focusPointSupported: false,
        deviceOrientation: DeviceOrientation.portraitUp,
        description: description,
        lockedCaptureOrientation: DeviceOrientation.landscapeLeft,
      );
      expect(
        HoldIdCameraGeometry.effectiveCameraOrientation(lockedLandscapeValue),
        DeviceOrientation.landscapeLeft,
      );
      expect(
        HoldIdCameraGeometry.resolvePreviewAspectRatio(
          sensorAspectRatio: lockedLandscapeValue.aspectRatio,
          effectiveOrientation:
              HoldIdCameraGeometry.effectiveCameraOrientation(
                lockedLandscapeValue,
              ),
        ),
        closeTo(4 / 3, 0.001),
      );
    });

    test('covers 100% of the 1.32 Hold-ID viewport with no uncovered sidebars', () {
      const viewportSize = Size(360, 360 / 1.32);

      for (final sensorRatio in [4 / 3, 16 / 9]) {
        final previewAspect = HoldIdCameraGeometry.resolvePreviewAspectRatio(
          sensorAspectRatio: sensorRatio,
          effectiveOrientation: DeviceOrientation.portraitUp,
        );
        final boxSize = HoldIdCameraGeometry.computePreviewBoxSize(
          viewportSize: viewportSize,
          previewAspectRatio: previewAspect,
        );
        final fitted = applyBoxFit(BoxFit.cover, boxSize, viewportSize);

        expect(fitted.destination.width, greaterThanOrEqualTo(viewportSize.width - 0.01));
        expect(fitted.destination.height, greaterThanOrEqualTo(viewportSize.height - 0.01));
      }

      // Uncropped 4:3 sensor requires ~1.76x scale vs ~2.35x on 16:9, keeping more
      // vertical headroom while still filling 100% of the 1.32 container width.
      final cover43 = HoldIdCameraGeometry.computeCoverScale(
        viewportAspectRatio: 1.32,
        previewAspectRatio: 3 / 4,
      );
      final cover169 = HoldIdCameraGeometry.computeCoverScale(
        viewportAspectRatio: 1.32,
        previewAspectRatio: 9 / 16,
      );
      expect(cover43, closeTo(1.76, 0.01));
      expect(cover169, closeTo(2.3467, 0.01));
      expect(cover43, lessThan(cover169));
    });
  });
}
