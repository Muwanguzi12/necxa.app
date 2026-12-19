import 'package:flutter/material.dart';
import '../app_state.dart';
import '../services/device_health_service.dart';
import '../theme.dart';

class DeviceHealthScreen extends StatefulWidget {
  final AppState state;
  const DeviceHealthScreen({super.key, required this.state});

  @override
  State<DeviceHealthScreen> createState() => _DeviceHealthScreenState();
}

class _DeviceHealthScreenState extends State<DeviceHealthScreen> {
  final DeviceHealthService _health = DeviceHealthService.instance;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _health.addListener(_onChanged);
    _refresh();
  }

  @override
  void dispose() {
    _health.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    await _health.refreshTelemetry();
    if (mounted) setState(() => _refreshing = false);
  }

  String _formatDuration(Duration d) {
    final mins = d.inMinutes;
    final secs = d.inSeconds % 60;
    if (mins == 0) return '${secs}s';
    if (mins < 60) return '${mins}m ${secs}s';
    final hrs = d.inHours;
    return '${hrs}h ${mins % 60}m';
  }

  String _thermalLabel(DeviceThermalLevel level) {
    switch (level) {
      case DeviceThermalLevel.hot:
        return 'High Temp — Pause Heavy Use';
      case DeviceThermalLevel.warm:
        return 'Warm — Saver Enabled';
      case DeviceThermalLevel.normal:
        return 'Cool & Healthy';
    }
  }

  Color _thermalColor(DeviceThermalLevel level) {
    switch (level) {
      case DeviceThermalLevel.hot:
        return Colors.redAccent;
      case DeviceThermalLevel.warm:
        return Colors.orangeAccent;
      case DeviceThermalLevel.normal:
        return C.green;
    }
  }

  @override
  Widget build(BuildContext context) {
    final snap = _health.snapshot;
    final saverActive = _health.isBatterySaverActive;
    final nightMode = DeviceHealthService.isNightComfortWindow();
    final thermalColor = _thermalColor(snap.thermalLevel);

    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios_new_rounded, size: 20, color: C.text),
          onPressed: () => widget.state.go('profile'),
        ),
        title: Text(
          'Battery & Wellbeing',
          style: syne(sz: 17, w: FontWeight.w800, c: C.text),
        ),
        actions: [
          IconButton(
            onPressed: _refreshing ? null : _refresh,
            tooltip: 'Refresh device status',
            icon: _refreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, color: C.brand),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 36),
        children: [
          // 1. Live Device Status Card
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: C.card,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: saverActive
                    ? Colors.amberAccent.withValues(alpha: 0.45)
                    : C.text.withValues(alpha: 0.08),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: thermalColor.withValues(alpha: 0.14),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        snap.isCharging
                            ? Icons.battery_charging_full_rounded
                            : Icons.battery_std_rounded,
                        color: thermalColor,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            snap.level != null
                                ? 'Battery ${snap.level}%${snap.isCharging ? ' • Charging' : ''}'
                                : 'Device Status Active',
                            style: syne(sz: 16, w: FontWeight.w800, c: C.text),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${_thermalLabel(snap.thermalLevel)}${snap.temperatureC != null ? ' • ${snap.temperatureC!.toStringAsFixed(1)}°C' : ''}',
                            style: dm(
                              sz: 12,
                              w: FontWeight.w600,
                              c: thermalColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _statusPill(
                      icon: Icons.bolt_rounded,
                      label: saverActive ? 'Battery Saver ON' : 'Balanced Mode',
                      color: saverActive ? Colors.amberAccent : C.brand,
                    ),
                    _statusPill(
                      icon: Icons.timer_outlined,
                      label:
                          'Session: ${_formatDuration(_health.activeSessionDuration)}',
                      color: const Color(0xFF00E5FF),
                    ),
                    if (nightMode)
                      _statusPill(
                        icon: Icons.nightlight_round,
                        label: 'Night Comfort Hours',
                        color: Colors.purpleAccent,
                      ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 24),
          _sectionTitle('BATTERY OPTIMIZATION'),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: C.card,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: C.text.withValues(alpha: 0.06)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Battery Saver Mode',
                  style: dm(sz: 14, w: FontWeight.w700, c: C.text),
                ),
                const SizedBox(height: 4),
                Text(
                  'Auto activates when system Power Saver turns on, battery drops to 20% or below, or device warms up.',
                  style: dm(sz: 12, c: C.dim, h: 1.4),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    _modeChip(
                      'Auto (Recommended)',
                      BatterySaverPreference.auto,
                    ),
                    _modeChip('Always On', BatterySaverPreference.alwaysOn),
                    _modeChip('Off', BatterySaverPreference.off),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Active optimizations when enabled: pauses video autoplay & preloading, caps live polling rates, releases feed screen wake-locks, and trims background image caches.',
                  style: dm(sz: 11, c: C.dim, h: 1.4),
                ),
              ],
            ),
          ),

          const SizedBox(height: 24),
          _sectionTitle('SCREEN TIME & USER WELLBEING'),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: C.card,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: C.text.withValues(alpha: 0.06)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Break & Eye-Rest Reminders',
                            style: dm(sz: 14, w: FontWeight.w700, c: C.text),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Gentle prompt after continuous scrolling to rest your eyes and stretch.',
                            style: dm(sz: 12, c: C.dim),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        _health.resetSessionTimer();
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Session timer reset.'),
                          ),
                        );
                      },
                      child: Text('Reset Timer', style: dm(sz: 12, c: C.brand)),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [30, 45, 60, 0].map((mins) {
                    final selected = _health.breakReminderMinutes == mins;
                    return ChoiceChip(
                      label: Text(
                        mins == 0 ? 'Off' : '$mins min',
                        style: dm(
                          sz: 12,
                          w: selected ? FontWeight.w700 : FontWeight.w500,
                          c: selected ? Colors.black : C.text,
                        ),
                      ),
                      selected: selected,
                      selectedColor: C.brand,
                      backgroundColor: C.text.withValues(alpha: 0.06),
                      onSelected: (_) => _health.setBreakReminderMinutes(mins),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),

          const SizedBox(height: 24),
          _sectionTitle('DEVICE & BATTERY HEALTH GUIDANCE'),
          const SizedBox(height: 10),
          for (final tip in DeviceHealthService.deviceBatteryTips)
            _guidanceCard(
              icon: Icons.battery_saver_rounded,
              accent: C.green,
              tip: tip,
            ),

          const SizedBox(height: 20),
          _sectionTitle('USER HEALTH & SAFETY GUIDANCE'),
          const SizedBox(height: 10),
          for (final tip in DeviceHealthService.userSafetyHealthTips)
            _guidanceCard(
              icon: Icons.health_and_safety_outlined,
              accent: const Color(0xFF00E5FF),
              tip: tip,
            ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String text) => Text(
    text,
    style: syne(sz: 11, w: FontWeight.w800, c: C.dim, ls: 1.4),
  );

  Widget _statusPill({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Text(label, style: dm(sz: 12, w: FontWeight.w700, c: color)),
        ],
      ),
    );
  }

  Widget _modeChip(String label, BatterySaverPreference mode) {
    final selected = _health.batteryPreference == mode;
    return ChoiceChip(
      label: Text(
        label,
        style: dm(
          sz: 12,
          w: selected ? FontWeight.w700 : FontWeight.w500,
          c: selected ? Colors.black : C.text,
        ),
      ),
      selected: selected,
      selectedColor: C.brand,
      backgroundColor: C.text.withValues(alpha: 0.06),
      onSelected: (_) => _health.setBatteryPreference(mode),
    );
  }

  Widget _guidanceCard({
    required IconData icon,
    required Color accent,
    required GuidanceTip tip,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: C.text.withValues(alpha: 0.06)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tip.title,
                  style: dm(sz: 13, w: FontWeight.w700, c: C.text),
                ),
                const SizedBox(height: 4),
                Text(
                  tip.summary,
                  style: dm(sz: 12, c: C.dim, h: 1.45),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
