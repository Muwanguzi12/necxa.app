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

  group('Track-aware active clip resolution', () {
    test('preserves track identity and deterministic project ordering', () {
      TimelineClip makeClip(String id) => TimelineClip(
        id: id,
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
          id: 'video-background',
          type: TrackType.video,
          label: 'Background',
          icon: Icons.videocam,
          clips: [makeClip('background-clip')],
        ),
        TimelineTrack(
          id: 'video-foreground',
          type: TrackType.video,
          label: 'Foreground',
          icon: Icons.videocam,
          clips: [makeClip('foreground-clip'), makeClip('second-foreground-clip')],
        ),
        TimelineTrack(
          id: 'image-overlay',
          type: TrackType.images,
          label: 'Image overlay',
          icon: Icons.image,
          clips: [makeClip('image-clip')],
        ),
      ];

      final active = TimelinePlaybackController.resolve(
        tracks,
        const Duration(seconds: 2),
      );
      final videoEntries = active.entriesOfType(TrackType.video).toList();

      expect(videoEntries.map((entry) => entry.clip.id), [
        'background-clip',
        'foreground-clip',
        'second-foreground-clip',
      ]);
      expect(videoEntries.map((entry) => entry.trackId), [
        'video-background',
        'video-foreground',
        'video-foreground',
      ]);
      expect(videoEntries.map((entry) => entry.trackIndex), [0, 1, 1]);
      expect(videoEntries.map((entry) => entry.clipIndex), [0, 0, 1]);
      expect(
        active.onTrack('video-foreground').map((entry) => entry.clip.id),
        ['foreground-clip', 'second-foreground-clip'],
      );

      // Existing type-only callers continue to receive the same clip objects
      // in the same order.
      expect(
        active.ofType(TrackType.video).map((clip) => clip.id),
        videoEntries.map((entry) => entry.clip.id),
      );
      expect(active.all.map((clip) => clip.id), [
        'background-clip',
        'foreground-clip',
        'second-foreground-clip',
        'image-clip',
      ]);
    });

    test('excludes invisible tracks and hidden clips from track-aware results', () {
      TimelineClip makeClip(String id, {bool hidden = false}) => TimelineClip(
        id: id,
        start: Duration.zero,
        duration: const Duration(seconds: 5),
        isHidden: hidden,
        operation: TrimOperation(
          start: Duration.zero,
          end: const Duration(seconds: 5),
          maxDuration: const Duration(seconds: 5),
        ),
      );

      final tracks = <TimelineTrack>[
        TimelineTrack(
          id: 'visible-track',
          type: TrackType.video,
          label: 'Visible',
          icon: Icons.videocam,
          clips: [
            makeClip('visible-clip'),
            makeClip('hidden-clip', hidden: true),
          ],
        ),
        TimelineTrack(
          id: 'invisible-track',
          type: TrackType.video,
          label: 'Invisible',
          icon: Icons.videocam,
          isVisible: false,
          clips: [makeClip('invisible-track-clip')],
        ),
      ];

      final active = TimelinePlaybackController.resolve(
        tracks,
        const Duration(seconds: 2),
      );

      expect(active.entries, hasLength(1));
      expect(active.entries.single.trackId, 'visible-track');
      expect(active.entries.single.clip.id, 'visible-clip');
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

  group('Frame-accurate project clock', () {
    for (final rate in [24, 25, 30, 60]) {
      test('seeks and steps one frame at ${rate} FPS', () {
        final tracks = <TimelineTrack>[
          TimelineTrack(
            id: 'video-main',
            type: TrackType.video,
            label: 'Video',
            icon: Icons.videocam,
            clips: [
              TimelineClip(
                id: 'frame-clip',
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
        final clock = TimelinePlaybackController(frameRate: rate);
        addTearDown(clock.dispose);

        clock.seekToFrame(rate, tracks);
        expect(clock.state.currentTime, clock.frameTime(rate));
        expect(clock.frameAt(clock.state.currentTime), rate);

        final before = clock.state.currentTime;
        clock.stepForwardFrame(tracks);
        expect(clock.state.currentTime - before, clock.frameDuration);
        expect(clock.state.currentTime, clock.frameTime(rate + 1));
      });
    }

    test('updates the project timebase when FPS changes', () {
      final clock = TimelinePlaybackController();
      addTearDown(clock.dispose);

      clock.setFrameRate(24);
      expect(clock.frameRate, 24);
      expect(clock.frameDuration, const Duration(microseconds: 41667));
      expect(clock.frameTime(24), const Duration(seconds: 1));
      expect(clock.frameAt(const Duration(seconds: 1)), 24);
    });

    test('resolves active clips with stable track and clip positions', () {
      final first = TimelineClip(
        id: 'first',
        start: Duration.zero,
        duration: const Duration(seconds: 3),
        operation: TrimOperation(
          start: Duration.zero,
          end: const Duration(seconds: 3),
          maxDuration: const Duration(seconds: 3),
        ),
      );
      final second = TimelineClip(
        id: 'second',
        start: Duration.zero,
        duration: const Duration(seconds: 3),
        operation: TrimOperation(
          start: Duration.zero,
          end: const Duration(seconds: 3),
          maxDuration: const Duration(seconds: 3),
        ),
      );
      final tracks = <TimelineTrack>[
        TimelineTrack(
          id: 'video-back',
          type: TrackType.video,
          label: 'Back',
          icon: Icons.videocam,
          clips: [first],
        ),
        TimelineTrack(
          id: 'video-front',
          type: TrackType.video,
          label: 'Front',
          icon: Icons.videocam,
          clips: [second],
        ),
      ];

      final active = TimelinePlaybackController.resolve(
        tracks,
        const Duration(seconds: 1),
      );

      expect(active.entries, hasLength(2));
      expect(active.entries[0].trackId, 'video-back');
      expect(active.entries[0].trackIndex, 0);
      expect(active.entries[0].clipIndex, 0);
      expect(active.entries[0].clip.id, 'first');
      expect(active.entries[1].trackId, 'video-front');
      expect(active.onTrack('video-front').single.clip.id, 'second');
    });

    test('keeps active clip identity while playhead advances inside the clip', () {
      final clip = TimelineClip(
        id: 'same-clip',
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
      final activeIds = clock.state.activeClipIds;
      clock.seek(const Duration(milliseconds: 2400), tracks);

      expect(clock.state.activeClipIds, activeIds);
      expect(clock.state.currentTime, const Duration(milliseconds: 2400));
      expect(
        TimelinePlaybackController.resolve(tracks, clock.state.currentTime)
            .ofType(TrackType.video)
            .single
            .id,
        'same-clip',
      );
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
