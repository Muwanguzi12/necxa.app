import 'package:flutter/material.dart';
import '../theme.dart';
import '../app_state.dart';
import '../services/app_security_service.dart';
import 'policies_screen.dart';
import '../utils/error_handler.dart';

class PrivacySecurityScreen extends StatefulWidget {
  final AppState state;
  const PrivacySecurityScreen({super.key, required this.state});

  @override
  State<PrivacySecurityScreen> createState() => _PrivacySecurityScreenState();
}

class _PrivacySecurityScreenState extends State<PrivacySecurityScreen> {
  final bool _biometricsEnabled = true;
  bool _escrowLock = true;
  final bool _twoFactorAuth = false;
  final AppSecurityService _security = AppSecurityService.instance;

  @override
  void initState() {
    super.initState();
    _security.addListener(_onSecurityChanged);
    _security.refreshPosture();
  }

  @override
  void dispose() {
    _security.removeListener(_onSecurityChanged);
    super.dispose();
  }

  void _onSecurityChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final posture = _security.posture;
    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text('PRIVACY & SECURITY', style: syne(sz: 16, w: FontWeight.w800, ls: 1)),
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
            _sectionHeader('NECXA SHIELD POSTURE'),
            Container(
              padding: const EdgeInsets.all(14),
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(
                color: C.card,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: posture.hasRiskIndicator
                      ? Colors.orangeAccent.withValues(alpha: 0.5)
                      : C.green.withValues(alpha: 0.4),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        posture.hasRiskIndicator
                            ? Icons.warning_amber_rounded
                            : Icons.verified_user_rounded,
                        color: posture.hasRiskIndicator
                            ? Colors.orangeAccent
                            : C.green,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          posture.hasRiskIndicator
                              ? 'Security Notice: Custom/Debug Environment Detected'
                              : 'Protected: RLS + JWT + TLS + Encrypted Backups Disabled',
                          style: dm(
                            sz: 13,
                            w: FontWeight.w700,
                            c: C.text,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Signed-in sessions are cryptographically checked server-side, chat & wallet ledgers are protected by Postgres RLS, and cloud/USB app data backups are disabled.',
                    style: dm(sz: 11, c: C.dim, h: 1.4),
                  ),
                ],
              ),
            ),
            _toggleTile(
              'Screen Capture Shield',
              'Block screenshots & screen recording on Vault Lock, Payment & Privacy screens',
              _security.screenCaptureShieldEnabled,
              (v) async {
                await _security.setScreenCaptureShieldEnabled(v);
                await _security.syncScreenProtection(
                  isAppLocked: widget.state.isAppLocked,
                  currentScreen: widget.state.screen,
                );
              },
              Icons.screenshot_monitor_outlined,
            ),

            const SizedBox(height: 28),
            _sectionHeader('IDENTITY INFRASTRUCTURE'),
            _toggleTile(
              'Biometric Auth', 
              'Require Facial/Fingerprint match for transactions', 
              widget.state.isBiometricsEnabled, 
              (v) => widget.state.setBiometricsEnabled(v),
              Icons.fingerprint,
            ),
            
            const SizedBox(height: 32),
            _sectionHeader('FINANCIAL SHIELDS'),
            _toggleTile(
              'Escrow Smart Lock', 
              'Automatically lock massive transfers in escrow', 
              _escrowLock, 
              (v) => setState(() => _escrowLock = v),
              Icons.shield_moon_outlined,
            ),
            _toggleTile(
              'Two-Factor Authentication', 
              'Secure login and withdrawals with a 2FA code', 
              widget.state.is2FAEnabled, 
              (v) => widget.state.set2FAEnabled(v),
              Icons.password,
            ),

            const SizedBox(height: 32),
            _sectionHeader('LEGAL, WELLBEING & POLICIES'),
            _actionTile('Community & Content Guidelines', 'View the Necxa network rules', Icons.policy_outlined, () {
              Navigator.push(context, MaterialPageRoute(builder: (_) => const PoliciesScreen()));
            }),
            _actionTile(
              'Battery, Device & User Wellbeing',
              'Battery saver controls, thermal care, break reminders & safety tips',
              Icons.health_and_safety_outlined,
              () => widget.state.go('device-health'),
            ),
            
            const SizedBox(height: 32),
            _sectionHeader('DATA MANAGEMENT'),
            _actionTile('Data Export', 'Download a copy of your activity and data nodes', Icons.download_outlined, () {
              _handleDataExport();
            }),
            _actionTile('Delete Account', 'Permanently destroy your Necxa presence', Icons.delete_forever, () {
              _handleDeleteAccount();
            }, isDestructive: true),
          ],
        ),
      ),
    );
  }

  void _handleDataExport() async {
    final user = widget.state.user;
    if (user == null) return;
    
    try {
      await widget.state.social.triggerDataExport(user.id, user.email ?? '');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Data export triggered! You will receive an email shortly.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed. ${getUserFriendlyError(e)}')),
        );
      }
    }
  }

  void _handleDeleteAccount() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: C.card,
        title: Text('DELETE ACCOUNT?', style: syne(sz: 18, w: FontWeight.w800, c: Colors.redAccent)),
        content: Text(
          'Your account will be marked for deletion. You have 14 days to cancel this request before all data is permanently purged.',
          style: dm(sz: 14, c: C.sub),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('CANCEL', style: dm(c: C.brand))),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await widget.state.social.requestAccountDeletion(widget.state.user!.id);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Account deletion scheduled (14-day window).')),
                );
              }
            },
            child: const Text('PROCEED', style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 0, 16),
      child: Text(title, style: syne(sz: 11, w: FontWeight.w800, c: C.dim, ls: 1.2)),
    );
  }

  Widget _toggleTile(String title, String sub, bool val, Function(bool) onChanged, IconData icon) {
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
        secondary: Icon(icon, color: C.brand),
        title: Text(title, style: syne(sz: 14, w: FontWeight.w600)),
        subtitle: Text(sub, style: dm(sz: 11, c: C.dim)),
      ),
    );
  }

  Widget _actionTile(String title, String sub, IconData icon, VoidCallback onTap, {bool isDestructive = false}) {
    final actColor = isDestructive ? Colors.redAccent : C.brand;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isDestructive ? Colors.redAccent.withOpacity(.2) : C.border),
      ),
      child: ListTile(
        onTap: onTap,
        leading: Icon(icon, color: actColor),
        title: Text(title, style: syne(sz: 14, w: FontWeight.w600, c: isDestructive ? Colors.redAccent : C.text)),
        subtitle: Text(sub, style: dm(sz: 11, c: C.dim)),
        trailing: Icon(Icons.arrow_forward_ios, size: 14, color: C.dim),
      ),
    );
  }
}
