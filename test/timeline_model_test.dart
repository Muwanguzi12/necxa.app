import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:necxa_flutter/models/edit_models.dart';
import 'package:necxa_flutter/services/timeline_playback_controller.dart';

void main() {
  group('Timeline playback', () {
    test('keeps playhead in project time across clip boundaries', () {
      final tracks = <TimelineTrack>[
        TimelineTrack(
          id: 'video-1',
          type: TrackType.video,
          label: 'Video',
          icon: Icons.videocam,
          clips: [
            TimelineClip(
              id: 'clip-1',
              start: Duration.zero,
              duration: const Duration(seconds: 3),
              operation: TrimOperation(
                start: Duration.zero,
                end: const Duration(seconds: 3),
                maxDuration: const Duration(seconds: 3),
              ),
            ),
            TimelineClip(
              id: 'clip-2',
              start: const Duration(seconds: 3),
              duration: const Duration(seconds: 2),
              operation: TrimOperation(
                start: Duration.zero,
                end: const Duration(seconds: 2),
                maxDuration: const Duration(seconds: 2),
              ),
            ),
          ],
        ),
      ];

      expect(
        TimelinePlaybackController.projectDuration(tracks),
        const Duration(seconds: 5),
      );
      expect(
        TimelinePlaybackController.resolve(tracks, const Duration(seconds: 3))
            .ofType(TrackType.video)
            .single
            .id,
        'clip-2',
      );
    });
  });

  group('Project clock frame accuracy', () {
    for (final rate in [24, 25, 30, 60]) {
      test('seeks and steps exactly one frame at ${rate} FPS', () {
        final tracks = <TimelineTrack>[
          TimelineTrack(
            id: 'video-main',
            type: TrackType.video,
            label: 'Video',
            icon: Icons.videocam,
            clips: [
              TimelineClip(
                id: 'frame-test-clip',
                start: Duration.zero,
                duration: const Duration(seconds: 4),
                operation: TrimOperation(
                  start: Duration.zero,
                  end: const Duration(seconds: 4),
                  maxDuration: const Duration(seconds: 4),
                ),
              ),
            ],
          ),
        ];
        final clock = TimelinePlaybackController(frameRate: rate);
        addTearDown(clock.dispose);

        clock.seekToFrame(rate, tracks);
        expect(clock.state.currentTime, clock.frameTime(rate));
        expect(clock.frameAt(clock.state.currentTime), rate);

        final before = clock.state.currentTime;
        clock.stepForwardFrame(tracks);
        expect(
          clock.state.currentTime,
          clock.frameTime(rate + 1),
        );
        expect(
          clock.state.currentTime - before,
          clock.frameDuration,
        );
      });
    }

    test('refreshes project time when playhead moves within the same clip', () {
      final clip = TimelineClip(
        id: 'same-visual-clip',
        start: Duration.zero,
        duration: const Duration(seconds: 5),
        operation: TrimOperation(
          start: Duration.zero,
          end: const Duration(seconds: 5),
          maxDuration: const Duration(seconds: 5),
        ),
      );
      final tracks = <TimelineTrack>[
        TimelineTrack(
          id: 'video-main',
          type: TrackType.video,
          label: 'Video',
          icon: Icons.videocam,
          clips: [clip],
        ),
      ];
      final clock = TimelinePlaybackController();
      addTearDown(clock.dispose);

      clock.seek(const Duration(milliseconds: 400), tracks);
      final firstActiveIds = clock.state.activeClipIds;
      expect(firstActiveIds, {'same-visual-clip'});

      // Simulates the playhead advancing while an asynchronous decoder load
      // is still preparing the same clip: identity is unchanged, time is not.
      clock.seek(const Duration(milliseconds: 2400), tracks);

      expect(clock.state.activeClipIds, firstActiveIds);
      expect(clock.state.currentTime, const Duration(milliseconds: 2400));
      expect(
        TimelinePlaybackController.resolve(tracks, clock.state.currentTime)
            .ofType(TrackType.video)
            .single
            .id,
        'same-visual-clip',
      );
    });

    test('updates frame addressing when the project FPS changes', () {
      final clock = TimelinePlaybackController();
      addTearDown(clock.dispose);

      expect(clock.frameRate, 30);
      clock.setFrameRate(24);

      expect(clock.frameRate, 24);
      expect(clock.frameDuration, const Duration(microseconds: 41667));
      expect(clock.frameTime(24), const Duration(seconds: 1));
      expect(clock.frameAt(const Duration(seconds: 1)), 24);
    });

    test('updates active clip identity after a clip is removed', () {
      final first = TimelineClip(
        id: 'first',
        start: Duration.zero,
        duration: const Duration(seconds: 2),
        operation: TrimOperation(
          start: Duration.zero,
          end: const Duration(seconds: 2),
          maxDuration: const Duration(seconds: 2),
        ),
      );
      final second = TimelineClip(
        id: 'second',
        start: const Duration(seconds: 2),
        duration: const Duration(seconds: 2),
        operation: TrimOperation(
          start: Duration.zero,
          end: const Duration(seconds: 2),
          maxDuration: const Duration(seconds: 2),
        ),
      );
      final tracks = <TimelineTrack>[
        TimelineTrack(
          id: 'video-main',
          type: TrackType.video,
          label: 'Video',
          icon: Icons.videocam,
          clips: [first, second],
        ),
      ];
      final clock = TimelinePlaybackController();
      addTearDown(clock.dispose);

      clock.seek(const Duration(milliseconds: 2500), tracks);
      expect(clock.state.activeClipIds, contains('second'));

      tracks.single.clips.remove(first);
      clock.updateProject(tracks);
      expect(clock.state.activeClipIds, contains('second'));
      expect(clock.state.activeClipIds, isNot(contains('first')));
    });
  });

  group('Timeline model helpers', () {
    test('creates a track when a clip of that type is added', () {
      final tracks = <TimelineTrack>[
        TimelineTrack(
          id: 'video-1',
          type: TrackType.video,
          label: 'Video',
          icon: Icons.videocam,
          clips: [
            TimelineClip(
              id: 'clip-1',
              start: Duration.zero,
              duration: const Duration(seconds: 3),
              operation: TrimOperation(
                start: Duration.zero,
                end: const Duration(seconds: 3),
                maxDuration: const Duration(seconds: 3),
              ),
            ),
          ],
        ),
      ];

      TimelineModelUtils.ensureTrackForType(tracks, TrackType.text, label: 'Text');

      expect(tracks.any((track) => track.type == TrackType.text), isTrue);
    });

    test('removes empty non-video tracks', () {
      final tracks = <TimelineTrack>[
        TimelineTrack(
          id: 'video-1',
          type: TrackType.video,
          label: 'Video',
          icon: Icons.videocam,
          clips: [
            TimelineClip(
              id: 'clip-1',
              start: Duration.zero,
              duration: const Duration(seconds: 1),
              operation: TrimOperation(
                start: Duration.zero,
                end: const Duration(seconds: 1),
                maxDuration: const Duration(seconds: 1),
              ),
            ),
          ],
        ),
        TimelineTrack(
          id: 'text-1',
          type: TrackType.text,
          label: 'Text',
          icon: Icons.text_fields,
          clips: const [],
        ),
      ];

      TimelineModelUtils.pruneEmptyTracks(tracks);

      expect(tracks.where((track) => track.type == TrackType.text), isEmpty);
    });

    test('inserts a clip into a newly created track when needed', () {
      final tracks = <TimelineTrack>[
        TimelineTrack(
          id: 'video-1',
          type: TrackType.video,
          label: 'Video',
          icon: Icons.videocam,
          clips: [],
        ),
      ];

      final inserted = TimelineModelUtils.insertClip(
        tracks,
        TimelineClip(
          id: 'image-1',
          start: Duration.zero,
          duration: const Duration(seconds: 3),
          operation: TrimOperation(
            start: Duration.zero,
            end: const Duration(seconds: 3),
            maxDuration: const Duration(seconds: 3),
          ),
        ),
        TrackType.images,
      );

      expect(tracks.where((track) => track.type == TrackType.images), hasLength(1));
      expect(tracks.firstWhere((track) => track.type == TrackType.images).clips.single.id, 'image-1');
      expect(inserted.id, 'image-1');
    });

    test('serializes shared audio clip metadata', () {
      final operation = AudioClipOperation(
        sourceType: 'music',
        sourceUrl: 'https://cdn.example.com/track.mp3',
        label: 'Intro Beat',
        volume: 0.75,
      );

      final json = operation.toJson();

      expect(json['sourceType'], 'music');
      expect(json['label'], 'Intro Beat');
      expect(json['volume'], 0.75);
    });

    test('inserts a shared text overlay clip into the text track', () {
      final tracks = <TimelineTrack>[];
      final clip = TimelineModelUtils.insertTextClip(tracks, text: 'Hello', start: Duration.zero);

      expect(clip.operation is TextOverlay, isTrue);
      expect(tracks.single.type, TrackType.text);
      expect(tracks.single.clips.single.id, clip.id);
    });
  });
}
