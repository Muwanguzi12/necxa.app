import '../utils/necxa_user.dart';

/// Utilities for normalizing active live stream queues and resolving
/// circular next/previous transitions for viewer vertical swipe navigation.
class LiveStreamQueue {
  LiveStreamQueue._();

  static String channelIdOf(Map<String, dynamic> stream) {
    return (stream['channelId'] ??
            stream['channelName'] ??
            stream['roomName'] ??
            stream['id'] ??
            '')
        .toString()
        .trim();
  }

  static String? hostIdOf(Map<String, dynamic> stream) {
    final raw = (stream['hostId'] ?? stream['userId'])?.toString().trim();
    return (raw == null || raw.isEmpty) ? null : raw;
  }

  static String hostNameOf(Map<String, dynamic> stream) {
    final meta = stream['metadata'];
    if (meta is Map) {
      final fromMeta = NecxaUser.nameOrNull(meta);
      if (fromMeta != null) return fromMeta;
    }
    return NecxaUser.name(stream, fallback: 'Necxa Creator');
  }

  static String hostAvatarOf(Map<String, dynamic> stream) {
    final meta = stream['metadata'] as Map?;
    final raw =
        (stream['avatar'] ??
                stream['hostAvatar'] ??
                meta?['avatar'] ??
                meta?['hostAvatar'] ??
                '')
            .toString()
            .trim();
    return raw;
  }

  static List<Map<String, dynamic>> normalizeQueue(
    Iterable<Map<String, dynamic>>? streams, {
    required String currentChannelId,
    String? currentHostId,
    String? currentHostName,
    String? currentHostAvatar,
  }) {
    final byChannel = <String, Map<String, dynamic>>{};
    if (streams != null) {
      for (final raw in streams) {
        final copy = Map<String, dynamic>.from(raw);
        final channelId = channelIdOf(copy);
        if (channelId.isEmpty) continue;
        copy['channelId'] = channelId;
        byChannel.putIfAbsent(channelId, () => copy);
      }
    }

    final normalizedCurrentId = currentChannelId.trim();
    if (normalizedCurrentId.isNotEmpty &&
        !byChannel.containsKey(normalizedCurrentId)) {
      final currentEntry = <String, dynamic>{
        'channelId': normalizedCurrentId,
        if (currentHostId != null && currentHostId.trim().isNotEmpty)
          'hostId': currentHostId.trim(),
        'hostName': NecxaUser.name(
          {'hostName': currentHostName},
          fallback: 'Necxa Creator',
        ),
        'avatar': (currentHostAvatar ?? '').trim(),
      };
      return [currentEntry, ...byChannel.values];
    }

    return byChannel.values.toList();
  }

  static int indexOfChannel(
    List<Map<String, dynamic>> queue,
    String channelId,
  ) {
    if (queue.isEmpty) return -1;
    final target = channelId.trim();
    final idx = queue.indexWhere((s) => channelIdOf(s) == target);
    return idx >= 0 ? idx : 0;
  }

  static int? adjacentIndex(
    List<Map<String, dynamic>> queue,
    int currentIndex,
    int delta,
  ) {
    if (queue.length <= 1 || delta == 0) return null;
    final safeCurrent = currentIndex.clamp(0, queue.length - 1);
    return ((safeCurrent + delta) % queue.length + queue.length) % queue.length;
  }
}
