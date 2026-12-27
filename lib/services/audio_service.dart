import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_ringtone_player/flutter_ringtone_player.dart';
import '../app_state.dart';

class AudioService {
  static final AudioService _instance = AudioService._internal();
  factory AudioService() => _instance;
  AudioService._internal();

  static const String notifTone1Asset = 'sounds/necxa_notif_1.mp3'; // Chord
  static const String notifTone2Asset = 'sounds/necxa_notif_2.mp3'; // Chime
  static const String notifTone3Asset = 'sounds/necxa_notif_3.mp3'; // Echo
  static const String companyThemeAsset = 'sounds/necxa_theme.mp3'; // Theme

  static const Map<String, String> notificationToneAssets = {
    'necxa_notif_1': notifTone1Asset,
    'necxa_notif_2': notifTone2Asset,
    'necxa_notif_3': notifTone3Asset,
  };

  final AudioPlayer _sfxPlayer = AudioPlayer();
  final AudioPlayer _themePlayer = AudioPlayer();

  String selectedToneId = 'necxa_notif_1';

  Future<void> _playAsset(
    AudioPlayer player,
    String assetPath, {
    double volume = 0.9,
    bool loop = false,
  }) async {
    try {
      await player.stop();
      await player.setReleaseMode(loop ? ReleaseMode.loop : ReleaseMode.release);
      await player.setVolume(volume.clamp(0.0, 1.0));
      await player.play(AssetSource(assetPath));
    } catch (e) {
      debugPrint('AudioService asset playback failed ($assetPath): $e');
      if (player == _sfxPlayer) {
        await FlutterRingtonePlayer().playNotification();
      }
    }
  }

  /// Plays a Necxa notification sound by tone ID (defaults to selected tone).
  Future<void> playNotification({String? toneId}) async {
    final asset =
        notificationToneAssets[toneId ?? selectedToneId] ?? notifTone1Asset;
    await _playAsset(_sfxPlayer, asset, volume: 0.9);
  }

  /// Plays the Necxa company theme song.
  Future<void> playCompanyTheme({bool loop = false, double volume = 0.75}) async {
    await _playAsset(_themePlayer, companyThemeAsset, volume: volume, loop: loop);
  }

  /// Stops the Necxa company theme song.
  Future<void> stopCompanyTheme() async {
    try {
      await _themePlayer.stop();
    } catch (_) {}
  }

  /// Plays a system ringtone (e.g. for calls or long alerts)
  Future<void> playRingtone() async {
    await FlutterRingtonePlayer().playRingtone();
  }

  /// Plays a system alarm sound
  Future<void> playAlarm() async {
    await FlutterRingtonePlayer().playAlarm();
  }

  /// Plays a crisp Necxa UI confirmation sound
  Future<void> playUiSound() async {
    await _playAsset(_sfxPlayer, notifTone3Asset, volume: 0.6);
  }

  /// Stops any playing sound
  Future<void> stop() async {
    try {
      await _sfxPlayer.stop();
    } catch (_) {}
    try {
      await _themePlayer.stop();
    } catch (_) {}
    await FlutterRingtonePlayer().stop();
  }

  // ── APP INTEGRATION ──────────────────────────────────────────

  /// Plays sound for incoming chat message based on user settings
  Future<void> playIncomingMessage(AppState state) async {
    if (!state.soundEnabled) return;
    selectedToneId = state.notificationTone;
    await playNotification(toneId: state.notificationTone);
  }

  /// Plays sound for sent message (subtle chime)
  Future<void> playSentMessage(AppState state) async {
    if (!state.soundEnabled) return;
    await _playAsset(_sfxPlayer, notifTone3Asset, volume: 0.45);
  }
}
