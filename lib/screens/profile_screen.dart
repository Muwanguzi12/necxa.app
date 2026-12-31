import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import '../theme.dart';
import '../app_state.dart';
import '../widgets/vault_widget.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/commerce_service.dart';
import '../services/support_service.dart';
import '../services/smooth_action.dart';
import '../services/media_delivery_service.dart';
import '../utils/property_exclusivity.dart';
import '../data.dart';

const String necxaSupportUrl = 'https://goobox.necxa.uk';
const String necxaTermsUrl = 'https://goobox.necxa.uk/terms';
const String necxaPolicyUrl = 'https://goobox.necxa.uk/policy';
const String necxaCompanyUrl = 'https://www.necxa.uk';

class ProfileScreen extends StatefulWidget {
  final AppState state;
  const ProfileScreen({super.key, required this.state});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen>
    with TickerProviderStateMixin {
  bool _showDetails = false;
  bool _isManageMode = false;
  final Set<String> _selectedPostIds = {};
  final ScrollController _scrollCtrl = ScrollController();
  late Future<CommerceDashboardData> _vendorDashboard;

  @override
  void initState() {
    super.initState();
    _vendorDashboard = CommerceService().fetchVendorDashboard();
  }

  void _refreshVendorDashboard() {
    setState(() {
      _vendorDashboard = CommerceService().fetchVendorDashboard();
    });
  }
  // High-Tech Colors

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: C.bg,
      body: Stack(
        children: [
          // Background Glow / Ambient Light
          Positioned(
            top: -100,
            right: -100,
            child: Container(
              width: 300,
              height: 300,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: C.purple.withOpacity(.08),
              ),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 80, sigmaY: 80),
                child: const SizedBox(),
              ),
            ),
          ),

          CustomScrollView(
            controller: _scrollCtrl,
            physics: const BouncingScrollPhysics(),
            slivers: [
              _buildSliverHeader(),
              SliverToBoxAdapter(child: _buildIdentityRow()),
              SliverToBoxAdapter(child: _buildMetricsBar()),
              SliverToBoxAdapter(child: _buildActionTiles()),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 0,
                  ).copyWith(bottom: 40),
                  child: VaultWidget(state: widget.state),
                ),
              ),
              SliverToBoxAdapter(child: _buildVendorDashboard()),
              // ── My Properties (private only) ──
              // Smart-loaded: cached data first, lazy fetch, 5-min stale guard
              SliverToBoxAdapter(child: _MyPropertiesList(state: widget.state)),
              _buildStickyTabs(),
              _buildTabContent(),
              SliverPadding(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.paddingOf(context).bottom + 110,
                ),
              ),
            ],
          ),

          // Bottom Navigation (Futuristic)
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: _buildFloatingBottomNav(),
          ),

          // Top Nav HUD
          _buildTopHUD(),

          // Manage Action Bar
          if (_isManageMode) _buildManageActionBar(),
        ],
      ),
    );
  }

  Widget _buildTopHUD() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: ClipRRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Container(
            padding: EdgeInsets.fromLTRB(
              20,
              MediaQuery.of(context).padding.top + 10,
              20,
              15,
            ),
            decoration: BoxDecoration(
              color: C.bg.withOpacity(.6),
              border: Border(bottom: BorderSide(color: C.dim)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _HUDButton(
                  icon: Icons.arrow_back_ios_new,
                  onTap: () => widget.state.go('home'),
                ),
                Text('Profile', style: syne(sz: 18, w: FontWeight.w700)),
                _HUDButton(
                  icon: Icons.settings_outlined,
                  onTap: () => _showMoreOptions(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSliverHeader() {
    return SliverToBoxAdapter(
      child: SizedBox(height: MediaQuery.paddingOf(context).top + 74),
    );
  }

  Widget _buildIdentityRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        children: [
          // Squircle Avatar
          Stack(
            alignment: Alignment.center,
            children: [
              // Glow Pulse
              _AvatarGlow(),
              // Frame
              Container(
                width: 132,
                height: 132,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(56),
                  gradient: LinearGradient(colors: [C.brand, C.purple]),
                ),
                padding: const EdgeInsets.all(2),
                child: Container(
                  decoration: BoxDecoration(
                    color: C.bg,
                    borderRadius: BorderRadius.circular(54),
                  ),
                  padding: const EdgeInsets.all(4),
                  child: GestureDetector(
                    onTap: () => widget.state.updateAvatar(),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(50),
                      child: Container(
                        color: C.brand.withOpacity(.1),
                        child: ListenableBuilder(
                          listenable: widget.state,
                          builder: (context, _) {
                            final photoUrl =
                                widget.state.myProfile?['photo_url'];
                            return photoUrl != null
                                ? CachedNetworkImage(
                                    imageUrl: MediaDeliveryService.instance
                                        .resolveUrl(
                                          photoUrl,
                                          variant: MediaVariant.avatarMedium,
                                        ),
                                    fit: BoxFit.cover,
                                    placeholder: (_, __) => Center(
                                      child: CircularProgressIndicator(
                                        color: C.brand,
                                        strokeWidth: 1.5,
                                      ),
                                    ),
                                    errorWidget: (_, __, ___) => Icon(
                                      Icons.person,
                                      color: C.brand,
                                      size: 50,
                                    ),
                                  )
                                : Icon(
                                    Icons.person,
                                    color: C.brand,
                                    size: 50,
                                  );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // Upload Button Overlay
              Positioned(
                bottom: 0,
                right: 0,
                child: GestureDetector(
                  onTap: () => widget.state.updateAvatar(),
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [C.brand, C.purple],
                      ),
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: C.brand.withOpacity(.4),
                          blurRadius: 10,
                        ),
                      ],
                      border: Border.all(color: C.bg, width: 2.5),
                    ),
                    child: Icon(
                      Icons.add_a_photo_rounded,
                      color: C.text,
                      size: 18,
                    ),
                  ),
                ),
              ),
              // Verification Shield
              Positioned(
                bottom: 8,
                right: 8,
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: C.brand,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.verified_user,
                    color: C.text,
                    size: 16,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ListenableBuilder(
            listenable: widget.state,
            builder: (context, _) {
              final name = NecxaUser.name(
                widget.state.myProfile,
                email: widget.state.user?.email,
              );
              return GestureDetector(
                onTap: _showEditNameSheet,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        name.toUpperCase(),
                        style: syne(
                          sz: 30,
                          w: FontWeight.w900,
                          ls: -1,
                          fs: FontStyle.italic,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: C.brand.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: C.brand.withValues(alpha: 0.35),
                          width: 0.8,
                        ),
                      ),
                      child: Icon(Icons.edit_rounded, size: 14, color: C.brand),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: C.brand.withOpacity(.1),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: C.brand.withOpacity(.3)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.bolt, color: C.brand, size: 12),
                    const SizedBox(width: 4),
                    Text(
                      widget.state.isAgent
                          ? 'Verified Agent'
                          : 'Verified Member',
                      style: dm(sz: 10, w: FontWeight.w700, c: C.brand),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ListenableBuilder(
            listenable: widget.state,
            builder: (context, _) {
              final bio = widget.state.myProfile?['bio']?.toString().trim();
              final hasBio = bio != null && bio.isNotEmpty;
              return GestureDetector(
                onTap: _showEditBioSheet,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: C.text.withOpacity(.03),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: C.text.withOpacity(.06)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          hasBio ? '"$bio"' : 'Tap to add your biography...',
                          style: dm(sz: 13, fs: FontStyle.italic, c: hasBio ? C.sub : C.dim),
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(Icons.edit_outlined, size: 14, color: C.brand),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  void _showEditNameSheet() {
    final currentName = widget.state.myDisplayName ?? '';
    final controller = TextEditingController(text: currentName);
    bool isSaving = false;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(sheetCtx).viewInsets.bottom,
          ),
          child: Container(
            decoration: BoxDecoration(
              color: C.card,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              border: Border.all(color: C.border),
            ),
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Set Public Profile Name',
                      style: syne(sz: 18, w: FontWeight.bold),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: isSaving ? null : () => Navigator.pop(sheetCtx),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'This name represents you uniformly across your profile, community chats, vendor store, and video posts.',
                  style: dm(c: C.dim, sz: 12),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: controller,
                  enabled: !isSaving,
                  autofocus: true,
                  textCapitalization: TextCapitalization.words,
                  maxLength: 35,
                  style: dm(c: C.text, sz: 15, w: FontWeight.w600),
                  decoration: InputDecoration(
                    hintText: 'Enter your public profile name...',
                    hintStyle: dm(c: C.dim, sz: 13),
                    filled: true,
                    fillColor: C.bg,
                    counterText: '',
                    prefixIcon: Icon(Icons.person_outline_rounded, color: C.brand, size: 20),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: C.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: C.brand),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: C.brand,
                      disabledBackgroundColor: C.brand.withValues(alpha: .4),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: isSaving
                        ? null
                        : () async {
                            final newName = controller.text.trim();
                            if (newName.isEmpty) return;
                            setSheetState(() => isSaving = true);
                            try {
                              final ok = await widget.state.updateProfileName(newName);
                              if (ctx.mounted) {
                                Navigator.pop(sheetCtx);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      ok
                                          ? 'Public profile name updated uniformly!'
                                          : 'Could not sync name to server, updated locally.',
                                    ),
                                    backgroundColor: ok ? const Color(0xFF00E5FF) : Colors.amber,
                                  ),
                                );
                              }
                            } catch (e) {
                              if (ctx.mounted) {
                                setSheetState(() => isSaving = false);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Failed to update name: $e'),
                                    backgroundColor: Colors.redAccent,
                                  ),
                                );
                              }
                            }
                          },
                    child: isSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.black,
                            ),
                          )
                        : Text(
                            'Save Public Name',
                            style: syne(
                              sz: 14,
                              w: FontWeight.bold,
                              c: Colors.black,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showEditBioSheet() {
    final currentBio = widget.state.myProfile?['bio']?.toString() ?? '';
    final controller = TextEditingController(text: currentBio);
    bool isSaving = false;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(sheetCtx).viewInsets.bottom,
          ),
          child: Container(
            decoration: BoxDecoration(
              color: C.card,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              border: Border.all(color: C.border),
            ),
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Edit Biography', style: syne(sz: 18, w: FontWeight.bold)),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: isSaving ? null : () => Navigator.pop(sheetCtx),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  enabled: !isSaving,
                  maxLines: 4,
                  maxLength: 250,
                  style: dm(c: C.text, sz: 14),
                  decoration: InputDecoration(
                    hintText: 'Tell the community about yourself, your listings, and services...',
                    hintStyle: dm(c: C.dim, sz: 13),
                    filled: true,
                    fillColor: C.bg,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: C.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: C.brand),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: C.brand,
                      disabledBackgroundColor: C.brand.withValues(alpha: .4),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: isSaving
                        ? null
                        : () async {
                            final newBio = controller.text.trim();
                            setSheetState(() => isSaving = true);
                            try {
                              final ok = await widget.state.updateBio(newBio);
                              if (sheetCtx.mounted) {
                                Navigator.pop(sheetCtx);
                              }
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    backgroundColor: C.card,
                                    behavior: SnackBarBehavior.floating,
                                    content: Text(
                                      ok
                                          ? 'Biography updated successfully.'
                                          : 'Biography saved locally. Will sync when back online.',
                                      style: dm(c: ok ? C.brand : Colors.orangeAccent),
                                    ),
                                  ),
                                );
                              }
                            } catch (e) {
                              if (sheetCtx.mounted) {
                                setSheetState(() => isSaving = false);
                              }
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    backgroundColor: C.card,
                                    behavior: SnackBarBehavior.floating,
                                    content: Text('Failed to save biography: $e', style: dm(c: Colors.redAccent)),
                                  ),
                                );
                              }
                            }
                          },
                    child: isSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                          )
                        : Text('Save Biography', style: syne(sz: 14, w: FontWeight.bold, c: Colors.black)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMetricsBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 20),
        decoration: BoxDecoration(
          color: C.text.withOpacity(.03),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: C.text.withOpacity(.05)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            ListenableBuilder(
              listenable: widget.state,
              builder: (context, _) {
                return _MetricItem(
                  label: 'Earnings',
                  value: '${widget.state.ncxBalance.toStringAsFixed(0)} NCX',
                  color: C.brand,
                );
              },
            ),
            _MetricSeparator(),
            ListenableBuilder(
              listenable: widget.state,
              builder: (context, _) {
                final rep = widget.state.myReputation.toStringAsFixed(1);
                return _MetricItem(
                  label: 'Reputation',
                  value: '$rep / 10',
                  color: C.purple,
                  trend: true,
                );
              },
            ),
            _MetricSeparator(),
            ListenableBuilder(
              listenable: widget.state,
              builder: (context, _) {
                final posts = widget.state.myPostsCount;
                return _MetricItem(
                  label: 'Posts',
                  value: posts.toString().padLeft(2, '0'),
                  color: C.text,
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionTiles() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
      child: Row(
        children: [
          Expanded(
            child: _ActionTile(
              label: 'Share Profile',
              icon: Icons.share,
              color: Colors.blueAccent,
              onTap: () {
                final user = widget.state.user;
                if (user != null) {
                  final username =
                      user.email?.split('@')[0] ?? user.id.substring(0, 8);
                  Share.share(
                    'Check out my space on Necxa: https://necxa.com/@$username',
                  );
                }
              },
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: _ActionTile(
              label: 'Sync Contacts',
              icon: Icons.sync,
              color: C.purple,
              onTap: () {
                // In future, triggers contact sync.
                widget.state.go('chat');
              },
            ),
          ),
          if (widget.state.isAgent) ...[
            const SizedBox(width: 16),
            Expanded(
              child: _ActionTile(
                label: 'Agent Hub',
                icon: Icons.business_center_outlined,
                color: C.green,
                onTap: () {},
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildVendorDashboard() {
    if (widget.state.user == null) return const SizedBox();
    return FutureBuilder<CommerceDashboardData>(
      future: _vendorDashboard,
      builder: (context, snapshot) {
        final dashboard = snapshot.data;
        final isLoading =
            snapshot.connectionState == ConnectionState.waiting &&
            dashboard == null;
        final hasError = snapshot.hasError && dashboard == null;
        final hasActivity =
            dashboard != null &&
            (dashboard.listings.isNotEmpty || dashboard.totalOrders > 0);

        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 40),
          child: Material(
            color: C.card,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(color: C.border),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => widget.state.go('vendor-dashboard'),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: C.brand.withOpacity(.12),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.storefront_outlined,
                            color: C.brandDk,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Vendor Dashboard',
                            style: syne(sz: 17, w: FontWeight.w800),
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, color: C.sub),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _MetricItem(
                          label: 'Listings',
                          value: isLoading || hasError
                              ? '�'
                              : '${dashboard?.activeListings ?? 0}',
                          color: C.brandDk,
                        ),
                        _MetricSeparator(),
                        _MetricItem(
                          label: 'Orders',
                          value: isLoading || hasError
                              ? '�'
                              : '${dashboard?.totalOrders ?? 0}',
                          color: C.blue,
                        ),
                        _MetricSeparator(),
                        _MetricItem(
                          label: 'Sales',
                          value: isLoading || hasError
                              ? '�'
                              : '${(dashboard?.grossSalesUgx ?? 0) ~/ 1000}K',
                          color: C.green,
                        ),
                      ],
                    ),
                    if (isLoading) ...[
                      const SizedBox(height: 18),
                      LinearProgressIndicator(minHeight: 2),
                    ] else if (hasError) ...[
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Live statistics are unavailable. The dashboard is still accessible.',
                              style: dm(sz: 12, c: C.sub),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Retry vendor statistics',
                            onPressed: _refreshVendorDashboard,
                            icon: Icon(Icons.refresh_rounded, size: 19),
                          ),
                        ],
                      ),
                    ] else if (!hasActivity) ...[
                      const SizedBox(height: 18),
                      Text(
                        'Manage listings, orders, inventory and delivery handoffs.',
                        style: dm(sz: 12, c: C.sub),
                      ),
                    ] else if (dashboard.openOrders > 0 ||
                        dashboard.lowStockListings > 0) ...[
                      const SizedBox(height: 18),
                      Text(
                        '${dashboard.openOrders} open order${dashboard.openOrders == 1 ? '' : 's'}  |  ${dashboard.lowStockListings} low-stock listing${dashboard.lowStockListings == 1 ? '' : 's'}',
                        style: dm(sz: 12, c: C.sub),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildStickyTabs() {
    return SliverPersistentHeader(
      pinned: true,
      delegate: _SliverAppBarDelegate(
        minHeight: 60,
        maxHeight: 60,
        child: ClipRRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
            child: Container(
              color: C.bg.withOpacity(.8),
              child: Row(
                children: [
                  _ProfileTab(
                    label: 'My Posts',
                    active: !_showDetails,
                    onTap: () => setState(() {
                      _showDetails = false;
                      _isManageMode = false;
                      _selectedPostIds.clear();
                    }),
                  ),
                  _ProfileTab(
                    label: 'Details',
                    active: _showDetails,
                    onTap: () => setState(() {
                      _showDetails = true;
                      _isManageMode = false;
                      _selectedPostIds.clear();
                    }),
                  ),
                  if (!_showDetails)
                    Padding(
                      padding: const EdgeInsets.only(right: 16),
                      child: _HUDButton(
                        icon: _isManageMode ? Icons.close : Icons.edit_note,
                        onTap: () => setState(() {
                          _isManageMode = !_isManageMode;
                          if (!_isManageMode) _selectedPostIds.clear();
                        }),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTabContent() {
    if (_showDetails) {
      return SliverToBoxAdapter(
        child: ListenableBuilder(
          listenable: widget.state.persona,
          builder: (context, _) {
            final persona = widget.state.persona.profile;
            final profileDistrict =
                widget.state.myProfile?['district']?.toString().trim() ?? '';
            final locationValue = profileDistrict.isNotEmpty
                ? profileDistrict
                : (persona.primaryLocation ?? 'Kampala, Uganda');
            final languagesValue = persona.languages.isNotEmpty
                ? persona.languages.map((e) => e.label).join(', ')
                : 'English';
            final interestsValue = persona.interests.isNotEmpty
                ? persona.interests.take(4).map((e) => e.label).join(', ')
                : 'Learning from your activity...';
            final passionsValue = persona.passions.isNotEmpty
                ? persona.passions.take(3).map((e) => e.label).join(', ')
                : 'Emerging';
            final characterValue = persona.characters.isNotEmpty
                ? persona.characters.take(3).map((e) => e.label).join(', ')
                : 'Developing';

            return Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _DetailRow(
                    icon: Icons.location_on_outlined,
                    label: 'Location',
                    value: locationValue,
                  ),
                  _DetailRow(
                    icon: Icons.translate_rounded,
                    label: 'Languages',
                    value: languagesValue,
                  ),
                  _DetailRow(
                    icon: Icons.auto_awesome_outlined,
                    label: 'Interests',
                    value: interestsValue,
                  ),
                  _DetailRow(
                    icon: Icons.local_fire_department_outlined,
                    label: 'Passions',
                    value: passionsValue,
                  ),
                  _DetailRow(
                    icon: Icons.psychology_outlined,
                    label: 'Character',
                    value: characterValue,
                  ),
                  if (persona.allowSensitiveInference &&
                      persona.religions.isNotEmpty)
                    _DetailRow(
                      icon: Icons.volunteer_activism_outlined,
                      label: 'Faith / Religion',
                      value: persona.religions.map((e) => e.label).join(', '),
                    ),
                  const _DetailRow(
                    icon: Icons.shield_moon_outlined,
                    label: 'Member Level',
                    value: 'Trusted Member',
                  ),
                  const _DetailRow(
                    icon: Icons.sync_problem_outlined,
                    label: 'Status',
                    value: 'Active',
                    statusColor: C.green,
                  ),
                  if (widget.state.isDriver)
                    _DetailRow(
                      icon: Icons.local_shipping_outlined,
                      label: 'Driver Status',
                      value: widget.state.currentDriverProfile?.isVerified == true
                          ? 'Verified'
                          : 'Pending',
                      statusColor:
                          widget.state.currentDriverProfile?.isVerified == true
                          ? C.green
                          : Colors.orange,
                    ),
                  const _DetailRow(
                    icon: Icons.currency_exchange_outlined,
                    label: 'Currency',
                    value: 'UGX (Shilling)',
                  ),
                  const _DetailRow(
                    icon: Icons.security_outlined,
                    label: 'Security',
                    value: 'Biometrics On',
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    activeThumbColor: C.brand,
                    title: Text(
                      'Personalized Discovery',
                      style: syne(sz: 13, w: FontWeight.bold, c: C.text),
                    ),
                    subtitle: Text(
                      'Adapt feed & shop ranking from your interests, languages, and activity.',
                      style: dm(sz: 11, c: C.dim),
                    ),
                    value: persona.allowPersonalization,
                    onChanged: (val) =>
                        widget.state.persona.setAllowPersonalization(val),
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    activeThumbColor: C.brand,
                    title: Text(
                      'Faith & Cultural Insights',
                      style: syne(sz: 13, w: FontWeight.bold, c: C.text),
                    ),
                    subtitle: Text(
                      'Allow inferring faith/religious context from shared posts & bio.',
                      style: dm(sz: 11, c: C.dim),
                    ),
                    value: persona.allowSensitiveInference,
                    onChanged: (val) =>
                        widget.state.persona.setAllowSensitiveInference(val),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () => widget.state.persona.resetPersona(),
                      icon: Icon(Icons.restart_alt, size: 16, color: C.dim),
                      label: Text(
                        'Reset Learned Insights',
                        style: dm(sz: 12, c: C.dim),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );
    }

    return FutureBuilder<List<Map<String, dynamic>>>(
      future: widget.state.social.fetchUserPosts(widget.state.user?.id ?? ''),
      builder: (context, snapshot) {
        // Show loading only if we have no data at all (neither cache nor network)
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const SliverToBoxAdapter(
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(40),
                child: CircularProgressIndicator(color: C.brand),
              ),
            ),
          );
        }

        final list = snapshot.data ?? [];
        if (list.isEmpty && snapshot.connectionState == ConnectionState.done) {
          return SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(40),
              child: Center(
                child: Text(
                  'No posts yet',
                  style: syne(sz: 14, c: C.dim),
                ),
              ),
            ),
          );
        }

        return SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 1,
            ),
            delegate: SliverChildBuilderDelegate((context, index) {
              final post = list[index];
              final id = post['id'] as String;
              final isSelected = _selectedPostIds.contains(id);

              return _ContentGridItem(
                data: post,
                isManageMode: _isManageMode,
                isSelected: isSelected,
                onTap: () {
                  if (_isManageMode) {
                    setState(() {
                      if (isSelected) {
                        _selectedPostIds.remove(id);
                      } else {
                        _selectedPostIds.add(id);
                      }
                    });
                  } else {
                    widget.state.go('community', extra: id);
                  }
                },
              );
            }, childCount: list.length),
          ),
        );
      },
    );
  }

  Widget _buildFloatingBottomNav() {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final bottomPad = bottomInset > 0 ? bottomInset + 8 : 20.0;
    return Container(
      height: 64 + bottomPad + 16,
      padding: EdgeInsets.fromLTRB(24, 0, 24, bottomPad),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [C.bg, Colors.transparent],
        ),
      ),
      child: Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(32),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Container(
              height: 64,
              width: double.infinity,
              decoration: BoxDecoration(
                color: C.text.withOpacity(.05),
                borderRadius: BorderRadius.circular(32),
                border: Border.all(color: C.text.withOpacity(.1)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _NavBtn(
                    icon: Icons.home_filled,
                    onTap: () => widget.state.go('home'),
                  ),
                  if (!kIsWeb)
                    _NavBtn(
                      icon: Icons.bolt,
                      onTap: () => widget.state.go('community'),
                    ),
                  if (kIsWeb)
                    _NavBtn(
                      icon: Icons.live_tv_rounded,
                      onTap: () => widget.state.go('live'),
                    ),
                  if (!kIsWeb)
                    // Center Pulse
                    _NavCenterBtn(onTap: () => widget.state.go('upload')),
                  _NavBtn(
                    icon: Icons.local_shipping_outlined,
                    onTap: () => widget.state.go('transport'),
                  ),
                  _NavBtn(
                    icon: Icons.chat_bubble_outline,
                    onTap: () => widget.state.go('chat'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showMoreOptions() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => _MoreOptionsSheet(state: widget.state),
    );
  }

  Widget _buildManageActionBar() {
    return Positioned(
      bottom: 120,
      left: 24,
      right: 24,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: C.bg.withOpacity(.8),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: C.dim),
            ),
            child: Row(
              children: [
                Text(
                  '${_selectedPostIds.length} selected',
                  style: syne(sz: 12, w: FontWeight.bold),
                ),
                const Spacer(),
                if (_selectedPostIds.isNotEmpty) ...[
                  _ManageAction(
                    icon: Icons.lock_outline,
                    label: 'Private',
                    color: C.purple,
                    onTap: () => _handleBatchPrivacy('private'),
                  ),
                  const SizedBox(width: 12),
                  _ManageAction(
                    icon: Icons.public,
                    label: 'Public',
                    color: C.brand,
                    onTap: () => _handleBatchPrivacy('public'),
                  ),
                  const SizedBox(width: 12),
                  _ManageAction(
                    icon: Icons.delete_outline,
                    label: 'Delete',
                    color: Colors.redAccent,
                    onTap: _handleBatchDelete,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _handleBatchDelete() async {
    if (_selectedPostIds.isEmpty) return;
    final ids = _selectedPostIds.toList();
    setState(() {
      _isManageMode = false;
      _selectedPostIds.clear();
    });
    await widget.state.social.bulkDeletePosts(ids);
  }

  void _handleBatchPrivacy(String v) async {
    if (_selectedPostIds.isEmpty) return;
    final ids = _selectedPostIds.toList();
    setState(() {
      _isManageMode = false;
      _selectedPostIds.clear();
    });
    await widget.state.social.bulkUpdatePostPrivacy(ids, v);
  }
}

// -- Supporting Widgets ------------------------------------------

class _AvatarGlow extends StatefulWidget {
  @override
  State<_AvatarGlow> createState() => _AvatarGlowState();
}

class _AvatarGlowState extends State<_AvatarGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  )..repeat();
  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, child) => Container(
        width: 180,
        height: 180,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: Color.lerp(
                C.brand,
                C.purple,
                _ctrl.value,
              )!.withOpacity(.15),
              blurRadius: 40 + (10 * _ctrl.value),
              spreadRadius: 2,
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricItem extends StatelessWidget {
  final String label, value;
  final Color color;
  final bool trend;
  const _MetricItem({
    required this.label,
    required this.value,
    required this.color,
    this.trend = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          label,
          style: dm(sz: 10, w: FontWeight.w500, c: C.dim),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Text(
              value,
              style: syne(
                sz: 18,
                w: FontWeight.w900,
                fs: FontStyle.italic,
                c: color,
              ),
            ),
            if (trend) ...[
              const SizedBox(width: 4),
              Icon(Icons.trending_up, color: C.brand, size: 14),
            ],
          ],
        ),
      ],
    );
  }
}

class _MetricSeparator extends StatelessWidget {
  @override
  Widget build(BuildContext context) =>
      Container(width: 1, height: 24, color: C.dim);
}

class _ActionTile extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  const _ActionTile({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 60,
        decoration: BoxDecoration(
          color: color.withOpacity(.1),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: color.withOpacity(.3)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 10),
            Text(
              label,
              style: syne(sz: 13, w: FontWeight.w600, c: color),
            ),
          ],
        ),
      ),
    );
  }
}

class _HUDButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _HUDButton({required this.icon, required this.onTap});
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: C.text.withOpacity(.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: C.text.withOpacity(.1)),
      ),
      child: Icon(icon, color: C.text, size: 18),
    ),
  );
}

class _ProfileTab extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;
  const _ProfileTab({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 60,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: active ? C.brand : C.dim,
                width: active ? 2 : 1,
              ),
            ),
          ),
          child: Center(
            child: Text(
              label,
              style: syne(
                sz: 13,
                w: FontWeight.w600,
                c: active ? C.brand : C.dim,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ContentGridItem extends StatelessWidget {
  final Map<String, dynamic> data;
  final bool isManageMode;
  final bool isSelected;
  final VoidCallback onTap;

  const _ContentGridItem({
    required this.data,
    this.isManageMode = false,
    this.isSelected = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isPrivate = data['visibility'] == 'private';
    final isVideo = data['media_type'] == 'video';
    final mediaUrl = data['media_url'] as String?;
    final thumbUrl = data['thumbnail_url'] as String?;

    return GestureDetector(
      onTap: onTap,
      child: Stack(
        children: [
          Container(
            decoration: BoxDecoration(
              color: C.text.withOpacity(.05),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isSelected ? C.brand : C.text.withOpacity(.1),
              ),
              image: (thumbUrl != null || mediaUrl != null)
                  ? DecorationImage(
                      image: CachedNetworkImageProvider(
                        MediaDeliveryService.instance.resolveUrl(
                          thumbUrl ?? mediaUrl!,
                          variant: MediaVariant.feedThumb,
                        ),
                      ),
                      fit: BoxFit.cover,
                      colorFilter: isVideo
                          ? ColorFilter.mode(
                              Colors.black.withOpacity(0.3),
                              BlendMode.darken,
                            )
                          : null,
                    )
                  : null,
            ),
            child: (thumbUrl == null && mediaUrl == null)
                ? Center(child: Icon(Icons.bolt, color: C.dim))
                : isVideo
                ? Center(
                    child: Icon(
                      Icons.play_arrow_rounded,
                      color: C.sub,
                      size: 32,
                    ),
                  )
                : null,
          ),

          if (isPrivate)
            Positioned(
              top: 8,
              left: 8,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.lock, color: C.sub, size: 10),
              ),
            ),

          if (isManageMode) ...[
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  color: isSelected
                      ? C.brand.withOpacity(.3)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: isSelected ? C.brand : Colors.black26,
                  shape: BoxShape.circle,
                  border: Border.all(color: C.dim),
                ),
                child: Icon(
                  isSelected ? Icons.check : Icons.circle_outlined,
                  color: C.text,
                  size: 14,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ManageAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _ManageAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withOpacity(.1),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: dm(sz: 9, w: FontWeight.bold, c: color),
          ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String label, value;
  final Color? statusColor;
  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
    this.statusColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        color: C.text.withOpacity(.03),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: C.text.withOpacity(.05)),
      ),
      child: Row(
        children: [
          Icon(icon, color: C.dim, size: 20),
          const SizedBox(width: 16),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: dm(sz: 10, w: FontWeight.w500, c: C.dim),
              ),
              const SizedBox(height: 4),
              Text(
                value,
                style: syne(
                  sz: 13,
                  w: FontWeight.w700,
                  c: statusColor ?? C.sub,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NavBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _NavBtn({required this.icon, required this.onTap});
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Icon(icon, color: C.dim, size: 26),
  );
}

class _NavCenterBtn extends StatelessWidget {
  final VoidCallback onTap;
  const _NavCenterBtn({required this.onTap});
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(colors: [C.brand, C.purple]),
      ),
      child: Icon(Icons.add, color: C.bg, size: 28),
    ),
  );
}

class _MoreOptionsSheet extends StatelessWidget {
  final AppState state;
  const _MoreOptionsSheet({required this.state});

  Future<void> _openExternalLink(BuildContext context, String url) async {
    try {
      final opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!opened && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to open this link right now.')),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to open this link right now.')),
        );
      }
    }
  }

  Future<void> _openSupportLink(BuildContext context) async {
    // Show dual-path support sheet instead of immediately opening browser
    await _showSupportSheet(context);
  }

  /// Shows the in-app support bottom sheet with two paths:
  ///   1. Submit a ticket directly from within Necxa (opens support chat room)
  ///   2. Open goobox.necxa.uk in the browser as fallback
  Future<void> _showSupportSheet(BuildContext context) async {
    final categories = [
      ('Account & Login', Icons.person_outline, 'account'),
      ('Orders & Payments', Icons.payment_outlined, 'payments'),
      ('Listings & Products', Icons.storefront_outlined, 'listings'),
      ('Content & Reports', Icons.flag_outlined, 'content'),
      ('Technical Issue', Icons.build_outlined, 'technical'),
      ('Other', Icons.help_outline, 'general'),
    ];

    final subjectCtrl = TextEditingController();
    final messageCtrl = TextEditingController();
    String selectedCategory = 'general';
    bool submitting = false;
    bool submitted = false;

    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          if (submitted) {
            return Container(
              height: 280,
              decoration: BoxDecoration(
                color: C.surface,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.check_circle, color: C.brand, size: 56),
                  const SizedBox(height: 16),
                  Text('Request Sent!', style: syne(sz: 20, w: FontWeight.w700, c: C.text)),
                  const SizedBox(height: 8),
                  Text(
                    'Our support team will respond in your Necxa chat.',
                    style: dm(sz: 13, c: C.dim),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text('Close', style: dm(sz: 14, c: C.brand)),
                  ),
                ],
              ),
            );
          }

          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Container(
              decoration: BoxDecoration(
                color: C.surface,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Handle + header
                  Center(
                    child: Container(
                      margin: const EdgeInsets.only(top: 12, bottom: 8),
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: C.dim.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    child: Row(
                      children: [
                        Icon(Icons.support_agent_rounded, color: C.brand, size: 22),
                        const SizedBox(width: 10),
                        Text('Contact Necxa Support',
                            style: syne(sz: 17, w: FontWeight.w700, c: C.text)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Category chips
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Text('Category', style: dm(sz: 12, w: FontWeight.w600, c: C.dim)),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 38,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: categories.length,
                      itemBuilder: (_, i) {
                        final (label, icon, value) = categories[i];
                        final active = selectedCategory == value;
                        return GestureDetector(
                          onTap: () => setSheet(() => selectedCategory = value),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            margin: const EdgeInsets.only(right: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: active ? C.brand : C.dim.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(icon, size: 13, color: active ? Colors.black : C.dim),
                                const SizedBox(width: 5),
                                Text(label,
                                    style: syne(sz: 11, w: FontWeight.w600,
                                        c: active ? Colors.black : C.dim)),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Subject
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: TextField(
                      controller: subjectCtrl,
                      style: dm(sz: 14, c: C.text),
                      decoration: InputDecoration(
                        hintText: 'Subject (optional)',
                        hintStyle: dm(sz: 14, c: C.dim),
                        filled: true,
                        fillColor: C.dim.withValues(alpha: 0.1),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Message
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: TextField(
                      controller: messageCtrl,
                      style: dm(sz: 14, c: C.text),
                      maxLines: 4,
                      minLines: 3,
                      decoration: InputDecoration(
                        hintText: 'Describe your issue...',
                        hintStyle: dm(sz: 14, c: C.dim),
                        filled: true,
                        fillColor: C.dim.withValues(alpha: 0.1),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Submit button
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        onPressed: submitting ? null : () async {
                          final msg = messageCtrl.text.trim();
                          if (msg.isEmpty) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(content: Text('Please describe your issue.')),
                            );
                            return;
                          }
                          setSheet(() => submitting = true);
                          final subject = subjectCtrl.text.trim().isEmpty
                              ? 'Support Request'
                              : subjectCtrl.text.trim();
                          final res = await SupportService().submitSupportTicket(
                            subject: subject,
                            message: msg,
                            category: selectedCategory,
                          );
                          setSheet(() {
                            submitting = false;
                            submitted = res['success'] == true;
                          });
                          if (res['success'] != true && ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(content: Text(
                                res['error']?.toString() ?? 'Failed to send request. Try again.')),
                            );
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: C.brand,
                          foregroundColor: Colors.black,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: submitting
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  color: Colors.black,
                                  strokeWidth: 2,
                                ),
                              )
                            : Text('Send to Support',
                                style: syne(sz: 14, w: FontWeight.w700, c: Colors.black)),
                      ),
                    ),
                  ),

                  // Divider + external link fallback
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      children: [
                        Expanded(child: Divider(color: C.dim.withValues(alpha: 0.2))),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text('or', style: dm(sz: 12, c: C.dim)),
                        ),
                        Expanded(child: Divider(color: C.dim.withValues(alpha: 0.2))),
                      ],
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      final uri = await SupportService().createGooboxUri();
                      if (context.mounted) {
                        try {
                          await launchUrl(uri, mode: LaunchMode.externalApplication);
                        } catch (_) {}
                      }
                    },
                    icon: Icon(Icons.open_in_new, size: 14, color: C.dim),
                    label: Text('Open goobox.necxa.uk',
                        style: dm(sz: 13, c: C.dim)),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .9,
        ),
        decoration: BoxDecoration(
          color: C.bg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(40)),
          border: Border(top: BorderSide(color: C.dim)),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                onTap: () {
                  final user = state.user;
                  if (user != null) {
                    final username =
                        user.email?.split('@')[0] ?? user.id.substring(0, 8);
                    Share.share(
                      'Check out my space on Necxa: https://necxa.com/@$username',
                    );
                  }
                },
                child: const _SheetBtn(
                  label: 'Share Profile',
                  icon: Icons.share_outlined,
                  color: C.brand,
                ),
              ),
              const SizedBox(height: 16),
              // Theme Switcher Segment
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: C.text.withOpacity(.03),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: C.text.withOpacity(.05)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Display Theme',
                      style: syne(
                        sz: 13,
                        w: FontWeight.bold,
                        c: C.sub,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Light mode is available as an accessibility option.',
                      style: syne(sz: 11, c: C.sub.withValues(alpha: .55)),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _ThemeToggleBtn(
                          label: 'Dark',
                          icon: Icons.dark_mode,
                          activeColor: Colors.black,
                          isActive: state.themeMode == ThemeMode.dark,
                          onTap: () {
                            state.setTheme(ThemeMode.dark);
                            Navigator.pop(context);
                          },
                        ),
                        _ThemeToggleBtn(
                          label: 'Light (Accessibility)',
                          icon: Icons.accessibility_new_rounded,
                          activeColor: Colors.yellow.shade700,
                          isActive: state.themeMode == ThemeMode.light,
                          onTap: () {
                            state.setTheme(ThemeMode.light);
                            Navigator.pop(context);
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              GestureDetector(
                onTap: () {
                  Navigator.pop(context);
                  state.go('sound-settings');
                },
                child: const _SheetBtn(
                  label: 'Sounds & Ringtones',
                  icon: Icons.volume_up_outlined,
                  color: Colors.orangeAccent,
                ),
              ),
              const SizedBox(height: 16),
              GestureDetector(
                onTap: () {
                  Navigator.pop(context);
                  state.go('privacy-security');
                },
                child: const _SheetBtn(
                  label: 'Privacy & Security',
                  icon: Icons.lock_outline,
                  color: C.purple,
                ),
              ),
              const SizedBox(height: 16),
              GestureDetector(
                onTap: () {
                  Navigator.pop(context);
                  state.go('device-health');
                },
                child: const _SheetBtn(
                  label: 'Battery & Wellbeing',
                  subtitle: 'Device health, break reminders & safety tips',
                  icon: Icons.health_and_safety_outlined,
                  color: C.green,
                ),
              ),
              const SizedBox(height: 24),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'NECXA SUPPORT & LEGAL',
                  style: syne(sz: 11, w: FontWeight.w800, c: C.dim, ls: 1.2),
                ),
              ),
              const SizedBox(height: 12),
              GestureDetector(
                onTap: () => _openSupportLink(context),
                child: const _SheetBtn(
                  label: 'Necxa Support',
                  subtitle: 'goobox.necxa.uk',
                  icon: Icons.help_outline,
                  color: C.green,
                  opensExternally: true,
                ),
              ),
              const SizedBox(height: 12),
              GestureDetector(
                onTap: () => _openExternalLink(context, necxaTermsUrl),
                child: const _SheetBtn(
                  label: 'Necxa Terms',
                  subtitle: 'goobox.necxa.uk/terms',
                  icon: Icons.description_outlined,
                  color: C.brand,
                  opensExternally: true,
                ),
              ),
              const SizedBox(height: 12),
              GestureDetector(
                onTap: () => _openExternalLink(context, necxaPolicyUrl),
                child: const _SheetBtn(
                  label: 'Privacy Policy',
                  subtitle: 'goobox.necxa.uk/policy',
                  icon: Icons.policy_outlined,
                  color: C.purple,
                  opensExternally: true,
                ),
              ),
              const SizedBox(height: 12),
              GestureDetector(
                onTap: () => _openExternalLink(context, necxaCompanyUrl),
                child: const _SheetBtn(
                  label: 'Necxa Technology Ltd',
                  subtitle:
                      'Necxa is a product of Necxa Technology Ltd � www.necxa.uk',
                  icon: Icons.business_outlined,
                  color: Colors.blueAccent,
                  opensExternally: true,
                ),
              ),
              const SizedBox(height: 32),
              GestureDetector(
                onTap: () async {
                  Navigator.pop(context);
                  await state.logout();
                  state.go('login');
                },
                child: const _SheetBtn(
                  label: 'Log Out',
                  icon: Icons.logout,
                  color: Colors.redAccent,
                ),
              ),
              const SizedBox(height: 40),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemeToggleBtn extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool isActive;
  final Color activeColor;
  final VoidCallback onTap;

  const _ThemeToggleBtn({
    required this.label,
    required this.icon,
    required this.isActive,
    required this.activeColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isActive
                  ? activeColor.withOpacity(.2)
                  : C.text.withOpacity(.05),
              shape: BoxShape.circle,
              border: Border.all(
                color: isActive ? activeColor : Colors.transparent,
              ),
            ),
            child: Icon(icon, color: isActive ? activeColor : C.dim, size: 24),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: dm(
              sz: 11,
              w: isActive ? FontWeight.bold : FontWeight.normal,
              c: isActive ? activeColor : C.dim,
            ),
          ),
        ],
      ),
    );
  }
}

class _SheetBtn extends StatelessWidget {
  final String label;
  final String? subtitle;
  final IconData icon;
  final Color color;
  final bool opensExternally;
  const _SheetBtn({
    required this.label,
    required this.icon,
    required this.color,
    this.subtitle,
    this.opensExternally = false,
  });
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
    decoration: BoxDecoration(
      color: C.text.withOpacity(.03),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: C.text.withOpacity(.05)),
    ),
    child: Row(
      children: [
        Icon(icon, color: color, size: 24),
        const SizedBox(width: 20),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: syne(sz: 15, w: FontWeight.w600)),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(subtitle!, style: dm(sz: 10, c: C.dim)),
              ],
            ],
          ),
        ),
        if (opensExternally)
          Icon(
            Icons.open_in_new_rounded,
            color: C.dim,
            size: 16,
          ),
      ],
    ),
  );
}

class _SliverAppBarDelegate extends SliverPersistentHeaderDelegate {
  _SliverAppBarDelegate({
    required this.minHeight,
    required this.maxHeight,
    required this.child,
  });
  final double minHeight;
  final double maxHeight;
  final Widget child;
  @override
  double get minExtent => minHeight;
  @override
  double get maxExtent => maxHeight;
  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => SizedBox.expand(child: child);
  @override
  bool shouldRebuild(_SliverAppBarDelegate oldDelegate) =>
      maxHeight != oldDelegate.maxHeight ||
      minHeight != oldDelegate.minHeight ||
      child != oldDelegate.child;
}




class _MyPropertiesList extends StatefulWidget {
  final AppState state;
  const _MyPropertiesList({required this.state});
  @override
  State<_MyPropertiesList> createState() => _MyPropertiesListState();
}

class _MyPropertiesListState extends State<_MyPropertiesList> {
  // ── Smart Loading Pipeline ──────────────────────────────────────────────
  // Session-level cache: persists across profile rebuilds so scrolling back
  // never triggers a new network call. Cleared only on logout (via AppState).
  static List<dynamic>? _sessionCache;
  static DateTime? _lastFetchAt;
  static const _staleDuration = Duration(minutes: 5);

  List<dynamic> _listings = [];
  bool _loading = true;   // true only on cold start (no cache at all)
  bool _refreshing = false; // silent background refresh — no spinner shown

  bool get _isStale =>
      _lastFetchAt == null ||
      DateTime.now().difference(_lastFetchAt!) > _staleDuration;

  @override
  void initState() {
    super.initState();
    _initSmartLoad();
  }

  /// Smart pipeline:
  /// 1. If session cache exists → paint instantly, then silently refresh if stale.
  /// 2. If no cache → show spinner, fetch, cache result, paint.
  void _initSmartLoad() {
    if (_sessionCache != null) {
      // Paint immediately from cache — zero spinner, zero bandwidth
      _listings = _sessionCache!;
      _loading = false;
      if (_isStale) _backgroundRefresh();
    } else {
      _fetch();
    }
  }

  /// Cold fetch: shows spinner (first ever load or after logout).
  Future<void> _fetch() async {
    try {
      List<dynamic> data = [];
      try {
        data = await SmoothAction.myListings();
      } catch (err) {
        debugPrint('[_MyPropertiesList] SmoothAction notice: $err');
      }

      // Resilient fallback: Direct Supabase client query for user's properties
      if (data.isEmpty) {
        final uid = Supabase.instance.client.auth.currentUser?.id;
        if (uid != null) {
          final res = await Supabase.instance.client
              .from('properties')
              .select('*')
              .eq('lister_id', uid)
              .order('created_at', ascending: false);
          if (res is List) data = res;
        }
      }

      if (!mounted) return;
      _sessionCache = data;
      _lastFetchAt = DateTime.now();
      setState(() { _listings = data; _loading = false; });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  /// Silent background refresh: no spinner, no layout jump.
  Future<void> _backgroundRefresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      List<dynamic> data = [];
      try {
        data = await SmoothAction.myListings();
      } catch (_) {}

      if (data.isEmpty) {
        final uid = Supabase.instance.client.auth.currentUser?.id;
        if (uid != null) {
          final res = await Supabase.instance.client
              .from('properties')
              .select('*')
              .eq('lister_id', uid)
              .order('created_at', ascending: false);
          if (res is List) data = res;
        }
      }

      if (!mounted) return;
      _sessionCache = data;
      _lastFetchAt = DateTime.now();
      if (data.toString() != _listings.toString()) {
        setState(() => _listings = data);
      }
    } catch (_) {} finally {
      _refreshing = false;
    }
  }

  void _editPrice(Map<String, dynamic> prop) {
    final ctrl = TextEditingController(text: prop['price']?.toString() ?? '');
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: C.bg,
        title: Text('Edit Price', style: dm(c: C.text)),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          style: dm(c: C.text),
          decoration: InputDecoration(
            labelText: 'New Price (UGX)',
            labelStyle: dm(c: C.dim),
            enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: C.border)),
            focusedBorder: const OutlineInputBorder(borderSide: BorderSide(color: C.brand)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text('Cancel', style: dm(c: C.dim))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: C.brand),
            onPressed: () async {
              final val = double.tryParse(ctrl.text);
              if (val != null && val > 0) {
                Navigator.pop(c);
                await SmoothAction.updatePropertyPrice(prop['id'], val);
                // Optimistically clear cache timestamp so next background refresh
                // is treated as stale and fetches immediately
                _lastFetchAt = null;
                _backgroundRefresh();
              }
            },
            child: Text('Save', style: dm(c: C.bg)),
          ),
        ],
      ),
    );
  }

  void _extendAvailability(Map<String, dynamic> prop) {
    final exclusivity = PropertyExclusivityHelper.fromJson(prop);
    if (!exclusivity.canExtend) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Only active, available properties can be extended.'),
        ),
      );
      return;
    }

    var confirmedNotTaken = true;
    final nextEndsAt = PropertyExclusivityHelper.computeExtendedEndsAt(
      currentEndsAt: exclusivity.endsAt,
    );
    final nextDuration = nextEndsAt.difference(DateTime.now().toUtc());

    showDialog(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          backgroundColor: C.bg,
          title: Text(
            'Extend Availability (+10 Days)',
            style: syne(sz: 16, c: C.text),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'If this property has not yet been taken externally, extend its Necxa availability for another 10 days without giving it out outside Necxa.',
                style: dm(sz: 13, c: C.sub, h: 1.45),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: C.green.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: C.green.withValues(alpha: 0.35)),
                ),
                child: Text(
                  'New Necxa availability window: ${PropertyExclusivityHelper.formatDuration(nextDuration)} (${exclusivity.extensionsCount + 1}x extension)',
                  style: dm(sz: 11.5, w: FontWeight.w700, c: C.green),
                ),
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: C.green,
                value: confirmedNotTaken,
                onChanged: (v) =>
                    setDialogState(() => confirmedNotTaken = v ?? false),
                title: Text(
                  'I confirm this property is NOT yet taken externally and will remain exclusive to Necxa for 10 more days.',
                  style: dm(sz: 12, w: FontWeight.w600, c: C.text),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: Text('Cancel', style: dm(c: C.dim)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: C.green),
              onPressed: !confirmedNotTaken
                  ? null
                  : () async {
                      Navigator.pop(dialogCtx);
                      try {
                        final res =
                            await SmoothAction.extendPropertyAvailability(
                              prop['id'].toString(),
                              notTakenExternally: confirmedNotTaken,
                            );
                        if (!mounted) return;
                        setState(() {
                          prop['exclusivity_ends_at'] =
                              res['exclusivity_ends_at'] ??
                              nextEndsAt.toIso8601String();
                          prop['exclusivity_extensions_count'] =
                              res['exclusivity_extensions_count'] ??
                              (exclusivity.extensionsCount + 1);
                          prop['last_extended_at'] =
                              res['last_extended_at'] ??
                              DateTime.now().toUtc().toIso8601String();
                        });
                        _lastFetchAt = null;
                        _backgroundRefresh();
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Property availability extended for another 10 days on Necxa.',
                            ),
                          ),
                        );
                      } catch (e) {
                        if (!mounted) return;
                        ScaffoldMessenger.of(
                          context,
                        ).showSnackBar(SnackBar(content: Text(e.toString())));
                      }
                    },
              child: Text(
                'Extend +10 Days',
                style: dm(c: C.bg, w: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _delist(Map<String, dynamic> prop) {
    final exclusivity = PropertyExclusivityHelper.fromJson(prop);
    if (exclusivity.isLocked) {
      showDialog(
        context: context,
        builder: (c) => AlertDialog(
          backgroundColor: C.bg,
          title: Text('10-Day Transparency Lock', style: syne(sz: 16, c: C.text)),
          content: Text(exclusivity.ownerExplanation, style: dm(sz: 13, c: C.sub, h: 1.45)),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: C.brand),
              onPressed: () => Navigator.pop(c),
              child: Text('Understood', style: dm(c: C.bg, w: FontWeight.bold)),
            ),
          ],
        ),
      );
      return;
    }

    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: C.bg,
        title: Text('Delist Property?', style: dm(c: C.text)),
        content: Text(
          'Your 10-day Necxa exclusive period has finished. You are free to delist and give out this house off-platform or on any other platform.',
          style: dm(c: C.sub, h: 1.4),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text('Cancel', style: dm(c: C.dim))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () async {
              Navigator.pop(c);
              try {
                await SmoothAction.delistProperty(prop['id']);
                _lastFetchAt = null; // Force immediate refresh
                _backgroundRefresh();
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(e.toString())),
                );
              }
            },
            child: Text('Delist', style: dm(c: C.bg)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator(color: C.brand)));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('My Properties', style: syne(sz: 18, w: FontWeight.bold, c: C.text)),
              if (_listings.isNotEmpty)
                Text('${_listings.length} listed', style: dm(sz: 12, c: C.dim)),
            ],
          ),
        ),
        if (_listings.isEmpty)
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 24),
            padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 20),
            decoration: BoxDecoration(
              color: C.card,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: C.border),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: C.brand.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.home_work_outlined, color: C.brand, size: 24),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('No properties listed yet', style: dm(w: FontWeight.bold, c: C.text, sz: 14)),
                      const SizedBox(height: 4),
                      Text('Your active listings appear here with a 10-day Necxa transparency window before off-platform handover.', style: dm(c: C.dim, sz: 12)),
                    ],
                  ),
                ),
              ],
            ),
          )
        else
          SizedBox(
            height: 282,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: _listings.length,
            itemBuilder: (context, i) {
              final prop = _listings[i];
              final images = prop['images'] as List<dynamic>? ?? [];
              final thumb = images.isNotEmpty ? images[0] : null;
              final exclusivity = PropertyExclusivityHelper.fromJson(prop);

              return Container(
                width: 226,
                margin: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: C.card,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: C.border),
                ),
                clipBehavior: Clip.hardEdge,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: thumb != null 
                        ? CachedNetworkImage(
              imageUrl: MediaDeliveryService.instance.resolveUrl(
                thumb,
                variant: MediaVariant.feedThumb,
              ),
              fit: BoxFit.cover,
            ) 
                        : Container(color: C.dim),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(prop['title'] ?? 'Property', maxLines: 1, overflow: TextOverflow.ellipsis, style: dm(w: FontWeight.bold, c: C.text)),
                          Text(ugx(num.tryParse('${prop['price']}') ?? 0), style: dm(sz: 12, c: C.brand, w: FontWeight.bold)),
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                            decoration: BoxDecoration(
                              color: (exclusivity.isLocked ? C.brand : C.green).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              exclusivity.isLocked
                                  ? 'Locked · ${exclusivity.countdownLabel}${exclusivity.extensionsCount > 0 ? ' (×${exclusivity.extensionsCount})' : ''}'
                                  : '10d passed · Extend or Free',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: dm(
                                sz: 10,
                                w: FontWeight.w700,
                                c: exclusivity.isLocked ? C.brand : C.green,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () => _editPrice(prop),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: C.text,
                                    side: BorderSide(color: C.border),
                                    padding: EdgeInsets.zero,
                                    minimumSize: const Size(0, 32),
                                  ),
                                  child: Text('Edit Price', style: dm(sz: 11, c: C.text)),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: ElevatedButton(
                                  onPressed: () => _delist(prop),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: (exclusivity.isLocked ? C.dim : Colors.redAccent).withValues(alpha: .12),
                                    foregroundColor: exclusivity.isLocked ? C.dim : Colors.redAccent,
                                    elevation: 0,
                                    padding: EdgeInsets.zero,
                                    minimumSize: const Size(0, 32),
                                  ),
                                  child: Text(
                                    exclusivity.isLocked ? 'Locked' : 'Delist',
                                    style: dm(sz: 11, c: exclusivity.isLocked ? C.dim : Colors.redAccent),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (exclusivity.canExtend) ...[
                            const SizedBox(height: 6),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: () => _extendAvailability(prop),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: C.green,
                                  side: BorderSide(color: C.green.withValues(alpha: 0.45)),
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(0, 30),
                                ),
                                icon: const Icon(Icons.update, size: 13),
                                label: Text(
                                  'Extend +10d Availability',
                                  style: dm(sz: 10.5, w: FontWeight.w700, c: C.green),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}
