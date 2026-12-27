import 'package:flutter/material.dart';
import '../theme.dart';
import '../app_state.dart';
import '../services/audio_service.dart';

class SoundSettingsScreen extends StatefulWidget {
  final AppState state;
  const SoundSettingsScreen({super.key, required this.state});

  @override
  State<SoundSettingsScreen> createState() => _SoundSettingsScreenState();
}

class _SoundSettingsScreenState extends State<SoundSettingsScreen> {
  final _audio = AudioService();
  bool _isThemePlaying = false;

  static const _tones = <({String id, String title, String sub})>[
    (
      id: 'necxa_notif_1',
      title: 'Necxa Chord',
      sub: 'Warm acoustic guitar strum notification',
    ),
    (
      id: 'necxa_notif_2',
      title: 'Necxa Chime',
      sub: 'Bright mallet bell alert tone',
    ),
    (
      id: 'necxa_notif_3',
      title: 'Necxa Echo',
      sub: 'Soft shimmering drop tone',
    ),
  ];

  @override
  void dispose() {
    if (_isThemePlaying) {
      _audio.stopCompanyTheme();
    }
    super.dispose();
  }

  Future<void> _selectTone(String toneId) async {
    await widget.state.setNotificationTone(toneId);
    await _audio.playNotification(toneId: toneId);
    if (mounted) setState(() {});
  }

  Future<void> _toggleCompanyTheme() async {
    if (_isThemePlaying) {
      await _audio.stopCompanyTheme();
      if (mounted) setState(() => _isThemePlaying = false);
    } else {
      setState(() => _isThemePlaying = true);
      await _audio.playCompanyTheme(loop: true, volume: 0.8);
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeTone = widget.state.notificationTone;
    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text('SOUNDS & RINGTONES', style: syne(sz: 16, w: FontWeight.w800, ls: 1)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios, size: 20),
          onPressed: () => widget.state.go('profile'),
        ),
      ),
      body: GestureDetector(
        onHorizontalDragEnd: (details) {
          if (details.primaryVelocity != null && details.primaryVelocity! > 0) {
            widget.state.go('profile');
          }
        },
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            _sectionHeader('GENERAL'),
            _toggleTile(
              'In-App Sounds',
              'Play sounds for sent and received messages',
              widget.state.soundEnabled,
              (v) => widget.state.setSoundEnabled(v),
            ),

            const SizedBox(height: 32),
            _sectionHeader('NECXA NOTIFICATION TONES'),
            for (final tone in _tones)
              _toneTile(
                tone.title,
                tone.sub,
                selected: activeTone == tone.id,
                onTap: () => _selectTone(tone.id),
              ),

            const SizedBox(height: 32),
            _sectionHeader('NECXA COMPANY THEME'),
            _soundTile(
              'Necxa Theme Song',
              _isThemePlaying ? 'Playing official Necxa brand theme — tap to stop' : 'Official Necxa brand theme music',
              _toggleCompanyTheme,
              icon: _isThemePlaying ? Icons.stop_rounded : Icons.play_arrow_rounded,
            ),

            const SizedBox(height: 32),
            _sectionHeader('SYSTEM & UI SOUNDS'),
            _soundTile('Crystal Click', 'Signature Necxa UI sound', () => _audio.playUiSound()),
            _soundTile('Message Sent', 'Subtle confirmation chime', () => _audio.playSentMessage(widget.state)),
            _soundTile('Incoming Ringtone', 'Play your active phone ringtone', () => _audio.playRingtone()),
            _soundTile('Alarm Tone', 'Test your system alarm sound', () => _audio.playAlarm()),

            const SizedBox(height: 40),
            Center(
              child: Text(
                'Custom Necxa tones are bundled offline for instant playback.',
                textAlign: TextAlign.center,
                style: dm(sz: 11, c: C.dim),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 0, 16),
      child: Text(title, style: syne(sz: 11, w: FontWeight.w800, c: C.dim, ls: 1.2)),
    );
  }

  Widget _toggleTile(String title, String sub, bool val, Function(bool) onChanged) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: C.border),
      ),
      child: SwitchListTile(
        value: val,
        onChanged: onChanged,
        activeThumbColor: C.brand,
        title: Text(title, style: syne(sz: 14, w: FontWeight.w600)),
        subtitle: Text(sub, style: dm(sz: 11, c: C.dim)),
      ),
    );
  }

  Widget _toneTile(
    String title,
    String sub, {
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: selected ? C.brand : C.border, width: selected ? 1.5 : 1),
      ),
      child: ListTile(
        onTap: onTap,
        title: Text(title, style: syne(sz: 14, w: FontWeight.w600)),
        subtitle: Text(sub, style: dm(sz: 11, c: C.dim)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Icon(Icons.check_circle_rounded, color: C.brand, size: 20),
              ),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: C.brand.withOpacity(.1), shape: BoxShape.circle),
              child: Icon(Icons.play_arrow_rounded, color: C.brand, size: 20),
            ),
          ],
        ),
      ),
    );
  }

  Widget _soundTile(
    String title,
    String sub,
    VoidCallback onTap, {
    IconData icon = Icons.play_arrow_rounded,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: C.border),
      ),
      child: ListTile(
        onTap: onTap,
        title: Text(title, style: syne(sz: 14, w: FontWeight.w600)),
        subtitle: Text(sub, style: dm(sz: 11, c: C.dim)),
        trailing: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: C.brand.withOpacity(.1), shape: BoxShape.circle),
          child: Icon(icon, color: C.brand, size: 20),
        ),
      ),
    );
  }
}

