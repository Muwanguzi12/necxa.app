import 'package:flutter_test/flutter_test.dart';
import 'package:necxa_flutter/utils/live_stream_queue.dart';

void main() {
  test('normalizes mixed live stream schemas and anchors current channel', () {
    final queue = LiveStreamQueue.normalizeQueue(
      const [
        {'channelId': 'live_a', 'hostId': 'h1', 'hostName': 'Alice'},
        {'channelName': 'live_b', 'hostId': 'h2', 'metadata': {'hostName': 'Bob'}},
        {'channelId': 'live_a', 'hostId': 'h1', 'hostName': 'Duplicate Alice'},
      ],
      currentChannelId: 'live_current',
      currentHostId: 'h0',
      currentHostName: 'Zara',
    );

    expect(queue.length, 3);
    expect(LiveStreamQueue.channelIdOf(queue[0]), 'live_current');
    expect(LiveStreamQueue.hostNameOf(queue[0]), 'Zara');
    expect(LiveStreamQueue.channelIdOf(queue[1]), 'live_a');
    expect(LiveStreamQueue.channelIdOf(queue[2]), 'live_b');
    expect(LiveStreamQueue.hostNameOf(queue[2]), 'Bob');
  });

  test('adjacentIndex wraps circularly up and down across multiple lives', () {
    final queue = LiveStreamQueue.normalizeQueue(
      const [
        {'channelId': 'live_1', 'hostName': 'Host 1'},
        {'channelId': 'live_2', 'hostName': 'Host 2'},
        {'channelId': 'live_3', 'hostName': 'Host 3'},
      ],
      currentChannelId: 'live_1',
    );

    expect(LiveStreamQueue.adjacentIndex(queue, 0, 1), 1);
    expect(LiveStreamQueue.adjacentIndex(queue, 2, 1), 0);
    expect(LiveStreamQueue.adjacentIndex(queue, 0, -1), 2);
    expect(LiveStreamQueue.adjacentIndex(queue, 1, -1), 0);
  });

  test('adjacentIndex returns null when only one live stream exists', () {
    final queue = LiveStreamQueue.normalizeQueue(
      const [
        {'channelId': 'live_only', 'hostName': 'Solo Host'},
      ],
      currentChannelId: 'live_only',
    );

    expect(LiveStreamQueue.adjacentIndex(queue, 0, 1), isNull);
    expect(LiveStreamQueue.adjacentIndex(queue, 0, -1), isNull);
  });
}
