import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'dart:ui';
import 'package:video_player/video_player.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:share_plus/share_plus.dart';
import '../theme.dart';
import '../app_state.dart';
import '../widgets/necxa_video_player.dart';
import '../data.dart';
import 'package:audioplayers/audioplayers.dart';
import 'dart:async';
import 'dart:convert';
import 'sound_hub_screen.dart';
import 'live_studio_screen.dart';
import '../models/music_models.dart';
import '../models/user_persona_model.dart';
import '../widgets/checkout_overlay.dart';
import '../widgets/necxa_experience_sheet.dart';
import '../widgets/follow_sync_button.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../services/commerce_service.dart';
import '../services/screen_wakelock_service.dart';
import '../services/device_health_service.dart';
import '../utils/content_sanitizer.dart';
import '../utils/product_thumbnail.dart';
import '../utils/community_comments.dart';
import '../widgets/live_gift_sheet.dart';
import '../services/discovery_search_service.dart';
import '../services/filter_catalogue_service.dart';
import '../services/media_delivery_service.dart';
import 'package:url_launcher/url_launcher.dart';

String? _extractListingImageUrl(dynamic value) =>
    extractListingImageUrl(value);

List<String> _listingPhotoUrls(dynamic rawPhotos) =>
    listingPhotoUrls(rawPhotos);

String? _primaryListingImageUrl(Map<String, dynamic> listing) =>
    resolveProductThumbnailUrl(listing);

int communityDestinationTabIndex(String? destination) =>
    destination == 'shop' ? 1 : 0;

bool useCommunityDesktopLayout(double width, {bool isWeb = kIsWeb}) =>
    isWeb && width >= 980;

double communityModalMaxWidth(double width, {bool isWeb = kIsWeb}) =>
    isWeb && width >= 720 ? 680 : width;

class CommunityScreen extends StatefulWidget {
  final AppState state;
  const CommunityScreen({super.key, required this.state});

  @override
  State<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends State<CommunityScreen> {
  late PageController _pageController;
  final FocusNode _keyboardFocusNode = FocusNode(
    debugLabel: 'community-web-shortcuts',
  );
  int _selectedTab = 0; // 0: Feed, 1: Shop
  int _currentPageIndex = 0;
  List<Map<String, dynamic>> _currentItems = [];
  Future<List<Map<String, dynamic>>>? _itemsFuture;
  int _currentFeedLimit = 10;
  int _currentShopLimit = 10;
  bool _showLiveOverlay = false;
  bool _loadingLiveStreams = false;
  List<Map<String, dynamic>> _activeLiveStreams = [];
  Timer? _liveRefreshTimer;

  String get _wakeLockId => 'community_${identityHashCode(this)}';

  @override
  void initState() {
    super.initState();
    _syncAmbientWakeLock();
    DeviceHealthService.instance.addListener(_syncAmbientWakeLock);
    final pendingDestination = widget.state.pendingDestinationTab;
    _selectedTab = communityDestinationTabIndex(
      pendingDestination ?? widget.state.creatorTab,
    );
    if (pendingDestination != null) {
      widget.state.pendingDestinationTab = null;
    }
    _currentPageIndex = _selectedTab == 0
        ? widget.state.communityFeedIndex
        : widget.state.communityShopIndex;
    _pageController = PageController(initialPage: _currentPageIndex);
    _refreshFuture();
    widget.state.addListener(_onStateUpdate);
  }

  void _onStateUpdate() {
    if (!mounted) return;

    if (widget.state.isFeedCleanMode && _showLiveOverlay) {
      _showLiveOverlay = false;
      _liveRefreshTimer?.cancel();
    }

    // 🚀 NEURAL DESTINATION WARP: Consume pending tab switch from upload wizard
    final dest = widget.state.pendingDestinationTab;
    if (dest != null) {
      widget.state.pendingDestinationTab = null; // consume immediately
      final targetTabIndex = communityDestinationTabIndex(dest);
      if (_selectedTab != targetTabIndex) {
        setState(() {
          _selectedTab = targetTabIndex;
          _currentPageIndex = 0;
          _pageController.jumpToPage(0);
        });
        _refreshFuture(force: true); // Force fresh data so new upload is at top
        return;
      }
    }

    // Instead of unconditionally calling _refreshFuture() and causing an infinite loop,
    // we simply trigger a rebuild. The FutureBuilder will use the synchronous cache
    // from widget.state.social.feedPosts / shopListings to display data immediately.
    setState(() {});
  }

  void _refreshFuture({bool force = false}) {
    setState(() {
      _itemsFuture = _selectedTab == 0
          ? widget.state.social.fetchPosts(
              forceRefresh: force,
              limit: _currentFeedLimit,
            )
          : widget.state.social.fetchListings(
              forceRefresh: force,
              limit: _currentShopLimit,
            );

      // 🚀 DEEP LINK JUMP: If we have a target post ID, jump to it once items load
      if (widget.state.communityPostId != null) {
        _itemsFuture!.then((items) {
          final idx = items.indexWhere(
            (it) => it['id'] == widget.state.communityPostId,
          );
          if (idx != -1 && mounted) {
            setState(() {
              _currentPageIndex = idx;
              _pageController.jumpToPage(idx);
              widget.state.communityPostId = null; // Consume the ID
            });
          }
        });
      }
    });
  }

  void _syncAmbientWakeLock() {
    if (DeviceHealthService.instance.allowAmbientFeedWakeLock) {
      ScreenWakeLockService.instance.acquire(_wakeLockId);
    } else {
      ScreenWakeLockService.instance.release(_wakeLockId);
    }
  }

  @override
  void dispose() {
    DeviceHealthService.instance.removeListener(_syncAmbientWakeLock);
    ScreenWakeLockService.instance.release(_wakeLockId);
    _liveRefreshTimer?.cancel();
    widget.state.removeListener(_onStateUpdate);
    _pageController.dispose();
    _keyboardFocusNode.dispose();
    super.dispose();
  }

  void _selectTab(int tabIndex) {
    if (tabIndex == _selectedTab) return;
    setState(() {
      _selectedTab = tabIndex;
      _currentItems = [];
      _currentPageIndex = _selectedTab == 0
          ? widget.state.communityFeedIndex
          : widget.state.communityShopIndex;
      if (_pageController.hasClients) {
        _pageController.jumpToPage(_currentPageIndex);
      }
      _refreshFuture(force: true);
    });
  }

  void _movePage(int delta) {
    if (_currentItems.isEmpty || !_pageController.hasClients) return;
    final target = (_currentPageIndex + delta).clamp(
      0,
      _currentItems.length - 1,
    );
    if (target == _currentPageIndex) return;
    _pageController.animateToPage(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  KeyEventResult _handleWebKeyEvent(FocusNode node, KeyEvent event) {
    if (!kIsWeb || event is! KeyDownEvent) return KeyEventResult.ignored;
    if (FocusManager.instance.primaryFocus?.context?.widget is EditableText) {
      return KeyEventResult.ignored;
    }

    if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
        event.logicalKey == LogicalKeyboardKey.pageDown ||
        event.logicalKey == LogicalKeyboardKey.space) {
      _movePage(1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp ||
        event.logicalKey == LogicalKeyboardKey.pageUp) {
      _movePage(-1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_showLiveOverlay) {
        setState(() => _showLiveOverlay = false);
        _liveRefreshTimer?.cancel();
      } else {
        widget.state.go('home');
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _handleHorizontalSwipe(DragEndDetails details) {
    if (details.primaryVelocity == null) return;
    if (details.primaryVelocity! > 500) {
      widget.state.go('home');
    } else if (details.primaryVelocity! < -500) {
      if (_currentItems.isNotEmpty &&
          _currentPageIndex < _currentItems.length) {
        final currentPost = _currentItems[_currentPageIndex];
        final authorId =
            currentPost['author_id'] ??
            currentPost['user_id'] ??
            currentPost['lister_id'];
        if (authorId != null) {
          widget.state.targetProfileId = authorId;
          widget.state.go('public_profile');
        }
      }
    }
  }

  void _handlePendingHandoff() {
    if (widget.state.pendingCheckoutListing == null) return;
    final listing = widget.state.pendingCheckoutListing!;
    widget.state.pendingCheckoutListing = null;
    setState(() {
      _selectedTab = 1;
    });
    widget.state.selectedListing = listing;
    widget.state.showCheckoutOverlay = true;
    widget.state.notify();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black, // Pure black primary background
      child: Focus(
        focusNode: _keyboardFocusNode,
        autofocus: kIsWeb,
        onKeyEvent: _handleWebKeyEvent,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final canvas = GestureDetector(
              onHorizontalDragEnd: _handleHorizontalSwipe,
              child: PopScope(
                canPop: !widget.state.showGiftFloat,
                onPopInvokedWithResult: (didPop, result) {
                  if (didPop) return;
                  if (widget.state.showGiftFloat) {
                    widget.state.showGiftFloat = false;
                    widget.state.notify();
                  }
                },
                child: ListenableBuilder(
                  listenable: widget.state,
                  builder: (context, _) {
                    // 🧪 NEURAL HANDOFF DETECTION
                    if (widget.state.pendingCheckoutListing != null) {
                      SchedulerBinding.instance.addPostFrameCallback(
                        (_) => _handlePendingHandoff(),
                      );
                    }

                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        Positioned.fill(
                          child: FutureBuilder<List<Map<String, dynamic>>>(
                            future: _itemsFuture,
                            builder: (context, snapshot) {
                              // 1. SMART CACHE BINDING
                              // Prioritize the synchronous in-memory cache directly from SocialService.
                              // This prevents UI flickering and bypasses the infinite loading spinner issue.
                              final items = _selectedTab == 0
                                  ? widget.state.social.feedPosts
                                  : widget.state.social.shopListings;

                              if (items.isEmpty &&
                                  snapshot.connectionState ==
                                      ConnectionState.waiting) {
                                return Center(
                                  child: CircularProgressIndicator(
                                    color: C.brand,
                                  ),
                                );
                              }

                              _currentItems = items; // Update local tracker

                              if (items.isEmpty) {
                                return _buildEmptyState(
                                  hasError: snapshot.hasError,
                                );
                              }

                              SchedulerBinding.instance.addPostFrameCallback((
                                _,
                              ) {
                                if (!mounted || items.isEmpty) return;
                                final visibleIndex = _currentPageIndex < 0
                                    ? 0
                                    : (_currentPageIndex >= items.length
                                          ? items.length - 1
                                          : _currentPageIndex);
                                widget.state.social.smartLoadEngagement(
                                  items,
                                  visibleIndex,
                                  isShop: _selectedTab == 1,
                                );
                              });

                              // Check for deep-link handover from Profile
                              if (widget.state.communityPostId != null &&
                                  items.isNotEmpty) {
                                final targetId = widget.state.communityPostId;
                                final idx = items.indexWhere(
                                  (it) => it['id'] == targetId,
                                );
                                if (idx != -1) {
                                  // Clear before jump to avoid loops
                                  widget.state.communityPostId = null;
                                  SchedulerBinding.instance
                                      .addPostFrameCallback((_) {
                                        if (_pageController.hasClients) {
                                          _pageController.jumpToPage(idx);
                                        }
                                      });
                                }
                              }

                              return RefreshIndicator(
                                onRefresh: () async {
                                  _refreshFuture(force: true);
                                  await _itemsFuture;
                                },
                                color: C.brand,
                                backgroundColor: Colors.black,
                                child: NotificationListener<ScrollNotification>(
                                  onNotification: (notification) {
                                    if (notification
                                        is ScrollUpdateNotification) {
                                      final velocity =
                                          notification.scrollDelta?.abs() ?? 0;
                                      if (velocity > 50 && _selectedTab == 0) {
                                        // 🚀 NEURAL SYNC: Fast scrolling triggers prefetch
                                        widget.state.social.triggerPrefetch();
                                      }
                                    }
                                    return false;
                                  },
                                  child: PageView.builder(
                                    key: ValueKey(_selectedTab),
                                    controller: _pageController,
                                    scrollDirection: Axis.vertical,
                                    physics: const BouncingScrollPhysics(),
                                    itemCount: items.length,
                                    onPageChanged: (index) {
                                      _currentPageIndex = index;
                                      if (index >= 0 && index < items.length) {
                                        unawaited(
                                          widget.state.persona
                                              .recordPostOrListingInteraction(
                                                items[index],
                                                PersonaEventType.watchShort,
                                              ),
                                        );
                                      }
                                      widget.state.social.smartLoadEngagement(
                                        items,
                                        index,
                                        isShop: _selectedTab == 1,
                                      );
                                      if (_selectedTab == 0) {
                                        widget.state.communityFeedIndex = index;

                                        // 🚀 INFINITE PAGINATION TRIGGER (Near the end of Feed)
                                        if (index >= items.length - 2 &&
                                            items.isNotEmpty &&
                                            !widget.state.social.isSyncing(
                                              'feed',
                                            )) {
                                          final oldestTime =
                                              items.last['created_at'];
                                          if (oldestTime != null) {
                                            _currentFeedLimit += 10;
                                            widget.state.social
                                                .fetchOlderFeed(oldestTime)
                                                .then((_) {
                                                  if (mounted) _refreshFuture();
                                                });
                                          }
                                        }
                                      } else {
                                        widget.state.communityShopIndex = index;

                                        // 🚀 INFINITE PAGINATION TRIGGER (Near the end of Shop)
                                        if (index >= items.length - 2 &&
                                            items.isNotEmpty &&
                                            !widget.state.social.isSyncing(
                                              'shop',
                                            )) {
                                          final oldestTime =
                                              items.last['created_at'];
                                          if (oldestTime != null) {
                                            _currentShopLimit += 10;
                                            widget.state.social
                                                .fetchOlderListings(oldestTime)
                                                .then((_) {
                                                  if (mounted) _refreshFuture();
                                                });
                                          }
                                        }
                                      }
                                    },
                                    itemBuilder: (context, index) {
                                      if (index >= items.length) {
                                        return const SizedBox.shrink();
                                      }
                                      final item = items[index];

                                      if (_selectedTab == 0) {
                                        return _ReelItem(
                                          post: item,
                                          state: widget.state,
                                        );
                                      } else {
                                        return _ShopReelItem(
                                          listing: item,
                                          state: widget.state,
                                        );
                                      }
                                    },
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        // Top HUD Layer
                        Positioned(
                          top: MediaQuery.of(context).padding.top + 10,
                          left: 16,
                          right: 16,
                          child: AnimatedOpacity(
                            opacity: widget.state.isFeedCleanMode ? 0.0 : 1.0,
                            duration: const Duration(milliseconds: 300),
                            child: IgnorePointer(
                              ignoring: widget.state.isFeedCleanMode,
                              child: _buildTopHUDContent(),
                            ),
                          ),
                        ),
                        // Checkout Overlay
                        if (widget.state.showCheckoutOverlay)
                          CheckoutOverlay(state: widget.state),

                        // ── Smart Live Pipeline (Active Streams) ──
                        if (!widget.state.isFeedCleanMode &&
                            !widget.state.showCheckoutOverlay)
                          Positioned(
                            left: 16,
                            right: 16,
                            bottom: MediaQuery.of(context).padding.bottom + 92,
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 240),
                              reverseDuration: const Duration(
                                milliseconds: 180,
                              ),
                              transitionBuilder: (child, animation) {
                                return FadeTransition(
                                  opacity: animation,
                                  child: ScaleTransition(
                                    scale: Tween<double>(
                                      begin: 0.96,
                                      end: 1,
                                    ).animate(animation),
                                    alignment: Alignment.bottomCenter,
                                    child: child,
                                  ),
                                );
                              },
                              child: _showLiveOverlay
                                  ? _buildLivePipeline()
                                  : const SizedBox.shrink(
                                      key: ValueKey('live-overlay-hidden'),
                                    ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            );

            if (!useCommunityDesktopLayout(constraints.maxWidth)) {
              return canvas;
            }
            return _buildDesktopShell(canvas, constraints.maxWidth);
          },
        ),
      ),
    );
  }

  Widget _buildDesktopShell(Widget canvas, double width) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0.15, -0.2),
          radius: 1.15,
          colors: [Color(0xFF0B2030), Color(0xFF03070D), Colors.black],
        ),
      ),
      child: SafeArea(
        child: Row(
          children: [
            SizedBox(width: 220, child: _buildDesktopNavigation()),
            Expanded(
              child: Center(
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 720),
                  margin: const EdgeInsets.symmetric(vertical: 16),
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: Colors.black,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: C.dim),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black87,
                        blurRadius: 34,
                        offset: Offset(0, 14),
                      ),
                    ],
                  ),
                  child: canvas,
                ),
              ),
            ),
            if (width >= 1220)
              SizedBox(width: 240, child: _buildDesktopGuide()),
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopNavigation() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 24, 14, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const NecxaLogo(size: 48),
          const SizedBox(height: 18),
          Text(
            'COMMUNITY',
            style: syne(sz: 17, w: FontWeight.w900, c: C.text, ls: 1.4),
          ),
          const SizedBox(height: 5),
          Text('Create, discover and shop.', style: dm(sz: 11, c: C.dim)),
          const SizedBox(height: 30),
          _desktopNavButton(
            icon: Icons.home_outlined,
            label: 'Home',
            onTap: () => widget.state.go('home'),
          ),
          _desktopNavButton(
            icon: Icons.play_circle_outline_rounded,
            label: 'Feed',
            selected: _selectedTab == 0,
            onTap: () => _selectTab(0),
          ),
          _desktopNavButton(
            icon: Icons.storefront_outlined,
            label: 'Shop',
            selected: _selectedTab == 1,
            onTap: () => _selectTab(1),
          ),
          _desktopNavButton(
            icon: Icons.search_rounded,
            label: 'Discover',
            onTap: () => _showSearchSheet(context),
          ),
          _desktopNavButton(
            icon: Icons.sensors_rounded,
            label: 'Live now',
            accent: const Color(0xFFFF5267),
            onTap: _toggleLiveOverlay,
          ),
          const Spacer(),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => _showUploadOptions(context),
              icon: Icon(Icons.add_rounded),
              label: const Text('Create'),
              style: FilledButton.styleFrom(
                backgroundColor: C.brand,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _desktopNavButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool selected = false,
    Color? accent,
  }) {
    final color = accent ?? (selected ? C.brand : C.sub);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
          decoration: BoxDecoration(
            color: selected ? C.brand.withValues(alpha: 0.12) : null,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? C.brand.withValues(alpha: 0.35)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(width: 12),
              Text(
                label,
                style: dm(sz: 13, w: FontWeight.w700, c: color),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopGuide() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 28, 24, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'QUICK CONTROLS',
            style: syne(sz: 11, w: FontWeight.w900, c: C.dim, ls: 1.3),
          ),
          const SizedBox(height: 16),
          _keyboardHint('↑  ↓', 'Previous / next'),
          _keyboardHint('Space', 'Next item'),
          _keyboardHint('Esc', 'Close / go home'),
          const SizedBox(height: 28),
          Text(
            _selectedTab == 0 ? 'Feed content pipeline' : 'Shop pipeline',
            style: syne(sz: 16, w: FontWeight.w800, c: C.text),
          ),
          const SizedBox(height: 8),
          Text(
            _selectedTab == 0
                ? 'Create, verify, publish, engage, and distribute creator content.'
                : 'Create a product listing, verify inventory, accept checkout, and track delivery.',
            style: dm(sz: 12, c: C.dim),
          ),
          const SizedBox(height: 18),
          _buildPipelineStages(
            _selectedTab == 0
                ? const [
                    ('Create', Icons.add_circle_outline),
                    ('Verify', Icons.verified_outlined),
                    ('Publish', Icons.publish_outlined),
                    ('Engage', Icons.forum_outlined),
                  ]
                : const [
                    ('Create product', Icons.inventory_2_outlined),
                    ('Verify listing', Icons.verified_outlined),
                    ('Checkout', Icons.shopping_cart_checkout),
                    ('Track delivery', Icons.local_shipping_outlined),
                  ],
          ),
          const Spacer(),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton.icon(
                onPressed: () => _showUploadOptions(context),
                icon: Icon(
                  _selectedTab == 0
                      ? Icons.add_photo_alternate_outlined
                      : Icons.add_business_outlined,
                  size: 18,
                ),
                label: Text(
                  _selectedTab == 0
                      ? 'Start feed content'
                      : 'Start shop listing',
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: C.brand,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => _refreshFuture(force: true),
                icon: Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Refresh pipeline'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: C.sub,
                  side: BorderSide(color: C.dim),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPipelineStages(List<(String, IconData)> stages) {
    return Column(
      children: [
        for (var index = 0; index < stages.length; index++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Icon(stages[index].$2, size: 17, color: C.brand),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    stages[index].$1,
                    style: dm(sz: 12, w: FontWeight.w700, c: C.sub),
                  ),
                ),
                if (index < stages.length - 1)
                  Icon(Icons.arrow_forward_rounded, size: 14, color: C.dim),
              ],
            ),
          ),
      ],
    );
  }

  Widget _keyboardHint(String keyLabel, String action) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Container(
            constraints: const BoxConstraints(minWidth: 42),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: C.text.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: C.dim),
            ),
            child: Text(
              keyLabel,
              textAlign: TextAlign.center,
              style: dm(sz: 10, w: FontWeight.w700, c: C.sub),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(action, style: dm(sz: 11, c: C.dim)),
          ),
        ],
      ),
    );
  }

  Widget _buildTopHUDContent() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Left: Back chevron (<) + Live indicator/button (📺 LIVE)
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            GestureDetector(
              onTap: () => widget.state.go('home'),
              child: Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.3),
                  shape: BoxShape.circle,
                  border: Border.all(color: C.text.withValues(alpha: 0.1)),
                ),
                child: Icon(Icons.arrow_back_ios_new, color: C.text, size: 16),
              ),
            ),
            const SizedBox(width: 8),
            _buildLiveButton(),
          ],
        ),

        // Center: Segmented capsule toggle (Feed | Shop)
        GestureDetector(
          onTap: () {
            setState(() {
              _selectedTab = _selectedTab == 0 ? 1 : 0;
              _currentItems = []; // Clear stale data

              // 🚀 RESTORE PERSISTENCE: Use saved index from AppState for the target tab
              _currentPageIndex = _selectedTab == 0
                  ? widget.state.communityFeedIndex
                  : widget.state.communityShopIndex;

              if (_pageController.hasClients) {
                _pageController.jumpToPage(_currentPageIndex);
              }
              // 🚀 FORCE SYNC: Ensure the Smart Loader triggers immediately on tab switch
              _refreshFuture(force: true);
            });
          },
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: C.text.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(30),
              border: Border.all(color: C.text.withValues(alpha: 0.1)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: _selectedTab == 0 ? C.text : Colors.transparent,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Text(
                    'Feed',
                    style: syne(
                      sz: 12,
                      w: FontWeight.bold,
                      c: _selectedTab == 0 ? Colors.black : C.sub,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: _selectedTab == 1 ? C.text : Colors.transparent,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Text(
                    'Shop',
                    style: syne(
                      sz: 12,
                      w: FontWeight.bold,
                      c: _selectedTab == 1 ? Colors.black : C.sub,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Right: Cloud upload (☁️⬆️), network sync dots (traffic light), and Search (🔍)
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            GestureDetector(
              onTap: () => _showUploadOptions(context),
              child: Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.3),
                  shape: BoxShape.circle,
                  border: Border.all(color: C.text.withValues(alpha: 0.1)),
                ),
                child: Icon(
                  Icons.cloud_upload_outlined,
                  color: C.text,
                  size: 18,
                ),
              ),
            ),
            const SizedBox(width: 8),
            _buildSyncDots(),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () => _showSearchSheet(context),
              child: Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.3),
                  shape: BoxShape.circle,
                  border: Border.all(color: C.text.withValues(alpha: 0.1)),
                ),
                child: Icon(Icons.search_rounded, color: C.text, size: 18),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildLivePipeline() {
    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        key: const ValueKey('live-overlay-visible'),
        constraints: const BoxConstraints(maxWidth: 520),
        child: Material(
          color: Colors.transparent,
          child: Container(
            height: 194,
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
            decoration: BoxDecoration(
              color: const Color(0xF2111419),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: C.dim),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black54,
                  blurRadius: 20,
                  offset: Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: Color(0xFFFF334E),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Text(
                      'LIVE Now',
                      style: syne(sz: 13, w: FontWeight.w900, c: C.text),
                    ),
                    const SizedBox(width: 10),
                    // ── Go Live shortcut button ──
                    GestureDetector(
                      onTap: () {
                        _toggleLiveOverlay();
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => LiveStudioScreen(
                              state: widget.state,
                              channelName:
                                  '${widget.state.myDisplayName ?? 'User'}_Live',
                              isHost: true,
                              hostId: widget.state.user?.id,
                              hostName: widget.state.myDisplayName,
                              hostAvatar: widget.state.myAvatarUrl,
                            ),
                          ),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFFF334E), Color(0xFFFF6B35)],
                          ),
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(
                                0xFFFF334E,
                              ).withValues(alpha: 0.4),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.wifi_tethering_rounded,
                              size: 12,
                              color: Colors.white,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Go Live',
                              style: syne(
                                sz: 11,
                                w: FontWeight.w800,
                                c: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Spacer(),
                    if (_activeLiveStreams.isNotEmpty)
                      TextButton(
                        onPressed: () => _showLiveDirectory(_activeLiveStreams),
                        style: TextButton.styleFrom(
                          foregroundColor: C.sub,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        child: const Text('View All'),
                      ),
                    IconButton(
                      onPressed: _toggleLiveOverlay,
                      tooltip: 'Collapse live streams',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: C.sub,
                        size: 22,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Expanded(child: _buildLiveStreamRail()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLiveButton() {
    return Tooltip(
      message: _showLiveOverlay ? 'Hide live streams' : 'Show live streams',
      child: InkResponse(
        onTap: _toggleLiveOverlay,
        radius: 20,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 36,
          height: 36,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: _showLiveOverlay
                ? const Color(0x33FF334E)
                : Colors.black.withValues(alpha: 0.3),
            shape: BoxShape.circle,
            border: Border.all(
              color: _showLiveOverlay
                  ? const Color(0xFFFF334E)
                  : C.text.withValues(alpha: 0.12),
              width: 1.5,
            ),
          ),
          child: Image.asset(
            'assets/images/live_icon.png',
            fit: BoxFit.contain,
          ),
        ),
      ),
    );
  }

  void _toggleLiveOverlay() {
    final opening = !_showLiveOverlay;
    setState(() => _showLiveOverlay = opening);
    _liveRefreshTimer?.cancel();
    if (!opening) return;

    _loadLiveStreams();
    _liveRefreshTimer = Timer.periodic(
      DeviceHealthService.instance.liveRefreshInterval,
      (_) {
        if (!DeviceHealthService.instance.isBackgrounded) {
          _loadLiveStreams(quiet: true);
        }
      },
    );
  }

  Future<void> _loadLiveStreams({bool quiet = false}) async {
    if (_loadingLiveStreams) return;
    _loadingLiveStreams = true;
    if (!quiet && mounted) setState(() {});
    try {
      final streams = await widget.state.live.getActiveStreams();
      if (!mounted) return;
      setState(() {
        if (_showLiveOverlay) _activeLiveStreams = streams;
        _loadingLiveStreams = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingLiveStreams = false);
    }
  }

  Widget _buildLiveStreamRail() {
    if (_loadingLiveStreams && _activeLiveStreams.isEmpty) {
      return Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            color: Color(0xFFFF334E),
            strokeWidth: 2,
          ),
        ),
      );
    }
    if (_activeLiveStreams.isEmpty) {
      return Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.videocam_off_outlined, color: C.dim, size: 22),
            const SizedBox(width: 10),
            Text('No live streams right now', style: dm(sz: 12, c: C.dim)),
          ],
        ),
      );
    }

    return ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: _activeLiveStreams.length,
      separatorBuilder: (_, __) => const SizedBox(width: 10),
      itemBuilder: (context, index) =>
          _buildLiveStreamTile(_activeLiveStreams[index]),
    );
  }

  Widget _buildLiveStreamTile(
    Map<String, dynamic> stream, {
    VoidCallback? onTap,
  }) {
    final metadata = Map<String, dynamic>.from(
      stream['metadata'] as Map? ?? const {},
    );
    final hostName =
        (stream['hostName'] ?? metadata['hostName'] ?? 'Necxa Creator')
            .toString();
    final avatar = (stream['avatar'] ?? metadata['avatar'] ?? '').toString();
    final preview = (stream['thumbnail'] ?? metadata['thumbnail'] ?? avatar)
        .toString();
    final viewerCount =
        int.tryParse((stream['viewerCount'] ?? 0).toString()) ?? 0;
    final subtitle = (metadata['title'] ?? 'Live').toString();

    return InkWell(
      onTap: onTap ?? () => _openLiveStream(stream),
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: 88,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    width: 88,
                    height: 86,
                    child: preview.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: preview,
                            fit: BoxFit.cover,
                            errorWidget: (_, __, ___) =>
                                _liveStreamPlaceholder(),
                          )
                        : _liveStreamPlaceholder(),
                  ),
                ),
                Positioned(
                  left: 5,
                  bottom: 5,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFF334E),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      'LIVE',
                      style: syne(sz: 8, w: FontWeight.w900, c: C.text),
                    ),
                  ),
                ),
                Positioned(
                  right: 5,
                  bottom: 5,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.person, color: C.text, size: 8),
                        const SizedBox(width: 2),
                        Text(
                          _compactCount(viewerCount),
                          style: dm(sz: 8, w: FontWeight.bold, c: C.text),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              hostName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: syne(sz: 10, w: FontWeight.w800, c: C.text),
            ),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: dm(sz: 9, c: C.dim),
            ),
          ],
        ),
      ),
    );
  }

  Widget _liveStreamPlaceholder() {
    return Container(
      color: const Color(0xFF252932),
      alignment: Alignment.center,
      child: Icon(Icons.person, color: C.dim, size: 30),
    );
  }

  String _compactCount(int value) {
    if (value >= 1000000) {
      return '${(value / 1000000).toStringAsFixed(value >= 10000000 ? 0 : 1)}M';
    }
    if (value >= 1000) {
      return '${(value / 1000).toStringAsFixed(value >= 10000 ? 0 : 1)}K';
    }
    return value.toString();
  }

  void _openLiveStream(Map<String, dynamic> stream) {
    final channelName = stream['channelId']?.toString() ?? '';
    if (channelName.isEmpty) return;
    _liveRefreshTimer?.cancel();
    setState(() => _showLiveOverlay = false);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LiveStudioScreen(
          state: widget.state,
          channelName: channelName,
          isHost: false,
          hostId: stream['hostId']?.toString(),
          hostName:
              (stream['hostName'] ?? (stream['metadata'] as Map?)?['hostName'])
                  ?.toString(),
          hostAvatar:
              (stream['avatar'] ?? (stream['metadata'] as Map?)?['avatar'])
                  ?.toString(),
          initialStreams: List<Map<String, dynamic>>.from(_activeLiveStreams),
        ),
      ),
    );
  }

  void _showLiveDirectory(List<Map<String, dynamic>> streams) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF111419),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(8)),
      ),
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * 0.62,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 10, 12),
                child: Row(
                  children: [
                    Icon(Icons.sensors_rounded, color: Color(0xFFFF334E)),
                    const SizedBox(width: 9),
                    Text(
                      'LIVE Now',
                      style: syne(sz: 17, w: FontWeight.w900, c: C.text),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      tooltip: 'Close',
                      icon: Icon(Icons.close, color: C.sub),
                    ),
                  ],
                ),
              ),
              Divider(color: C.dim, height: 1),
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.all(16),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 116,
                    mainAxisExtent: 126,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 14,
                  ),
                  itemCount: streams.length,
                  itemBuilder: (_, index) => _buildLiveStreamTile(
                    streams[index],
                    onTap: () async {
                      Navigator.pop(sheetContext);
                      await Future<void>.delayed(
                        const Duration(milliseconds: 180),
                      );
                      if (!mounted) return;
                      _openLiveStream(streams[index]);
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSyncDots() {
    return StreamBuilder<List<ConnectivityResult>>(
      stream: Connectivity().onConnectivityChanged,
      builder: (context, snapshot) {
        final results = snapshot.data ?? [];
        final isOffline =
            results.length == 1 && results.first == ConnectivityResult.none;
        final isSyncing = widget.state.social.isSyncing(
          _selectedTab == 0 ? 'feed' : 'shop',
        );

        // Color Logic per User Request:
        // Red: Fetching/Offline
        // Yellow: Loading/Syncing
        // Green: Success (We'll show all three but highlight the active one)

        final Color redCol = (isOffline || isSyncing)
            ? const Color(0xFFFF5252)
            : C.dim;
        final Color yellowCol = isSyncing ? const Color(0xFFFFD740) : C.dim;
        final Color greenCol = (!isOffline && !isSyncing)
            ? const Color(0xFF69F0AE)
            : C.dim;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _dot(redCol, sz: 3.5, isPulse: isOffline),
            const SizedBox(height: 2.5),
            _dot(yellowCol, sz: 3.5, isPulse: isSyncing),
            const SizedBox(height: 2.5),
            _dot(greenCol, sz: 3.5),
          ],
        );
      },
    );
  }

  Widget _dot(Color color, {double sz = 4, bool isPulse = false}) {
    return Container(
      width: sz,
      height: sz,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: (color == C.dim || isPulse)
            ? null
            : [
                BoxShadow(
                  color: color.withOpacity(0.4),
                  blurRadius: 3,
                  spreadRadius: 1,
                ),
              ],
      ),
    );
  }

  // Bottom nav removed per updated design specs

  Widget _buildEmptyState({bool hasError = false}) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            hasError ? Icons.wifi_off_rounded : Icons.satellite_alt_outlined,
            size: 80,
            color: C.text.withOpacity(0.1),
          ),
          const SizedBox(height: 24),
          Text(
            hasError ? 'Network Disconnected' : 'Feed is Empty',
            style: syne(sz: 20, w: FontWeight.w900, c: C.text),
          ),
          const SizedBox(height: 8),
          Text(
            hasError
                ? 'Please check your internet connection'
                : 'No content available right now',
            style: dm(sz: 14, c: C.text.withOpacity(0.5)),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 32),
          GestureDetector(
            onTap: () {
              setState(() {
                _itemsFuture = _selectedTab == 0
                    ? widget.state.social.fetchPosts(forceRefresh: true)
                    : widget.state.social.fetchListings(forceRefresh: true);
              });
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              decoration: BoxDecoration(
                color: C.brand.withOpacity(0.2),
                borderRadius: BorderRadius.circular(30),
                border: Border.all(color: C.brand),
              ),
              child: Text(
                'RETRY SYNC',
                style: dm(sz: 13, w: FontWeight.bold, c: C.brand, ls: 1),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showUploadOptions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: kIsWeb,
      backgroundColor: Colors.transparent,
      builder: (context) => SafeArea(
        child: Align(
          alignment: kIsWeb ? Alignment.center : Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: communityModalMaxWidth(
                MediaQuery.sizeOf(context).width,
              ),
            ),
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF0D121B),
                borderRadius: BorderRadius.circular(kIsWeb ? 24 : 28),
                border: Border.all(color: C.dim),
              ),
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: C.dim,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'CREATE CONTENT',
                    style: syne(sz: 18, w: FontWeight.w900, c: C.text, ls: 1),
                  ),
                  const SizedBox(height: 32),
                  _uploadOption(
                    icon: Icons.post_add_rounded,
                    title: 'New Post',
                    sub: 'Upload music, art, or videos',
                    onTap: () {
                      Navigator.pop(context);
                      widget.state.go('upload');
                    },
                  ),
                  const SizedBox(height: 16),
                  _uploadOption(
                    icon: Icons.live_tv_rounded,
                    title: 'Go Live',
                    sub: 'Start a superior live shop session',
                    color: Colors.red,
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => LiveStudioScreen(
                            state: widget.state,
                            channelName:
                                '${widget.state.myDisplayName ?? 'User'}_Live',
                            isHost: true,
                            hostId: widget.state.user?.id,
                            hostName: widget.state.myDisplayName,
                            hostAvatar: widget.state.myAvatarUrl,
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _uploadOption({
    required IconData icon,
    required String title,
    required String sub,
    required VoidCallback onTap,
    Color? color,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: C.text.withOpacity(0.05),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: C.dim),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: (color ?? C.brand).withOpacity(0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color ?? C.brand, size: 24),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: syne(sz: 15, w: FontWeight.bold, c: C.text),
                  ),
                  Text(sub, style: dm(sz: 11, c: C.dim)),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_ios_rounded, color: C.dim, size: 14),
          ],
        ),
      ),
    );
  }

  void _showSearchSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Align(
        alignment: kIsWeb ? Alignment.center : Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: communityModalMaxWidth(MediaQuery.sizeOf(context).width),
          ),
          child: _CommunitySearchSheet(
            state: widget.state,
            initialTab: _selectedTab,
          ),
        ),
      ),
    );
  }
}

// ── Horizontal Video Scrubber / Progress Indicator ─────────────
class _VideoScrubber extends StatefulWidget {
  final VideoPlayerController? controller;
  const _VideoScrubber({this.controller});

  @override
  State<_VideoScrubber> createState() => _VideoScrubberState();
}

class _VideoScrubberState extends State<_VideoScrubber> {
  bool _isDragging = false;
  double _dragValue = 0.0;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (controller == null || !controller.value.isInitialized) {
      return const SizedBox.shrink();
    }

    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final durationMs = value.duration.inMilliseconds;
        final positionMs = value.position.inMilliseconds;
        if (durationMs <= 0) return const SizedBox.shrink();

        final progress = _isDragging
            ? _dragValue
            : (positionMs / durationMs).clamp(0.0, 1.0);

        return LayoutBuilder(
          builder: (context, constraints) {
            final trackWidth = constraints.maxWidth;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (details) {
                setState(() {
                  _isDragging = true;
                  _dragValue = (details.localPosition.dx / trackWidth).clamp(
                    0.0,
                    1.0,
                  );
                });
              },
              onHorizontalDragUpdate: (details) {
                setState(() {
                  _dragValue = (details.localPosition.dx / trackWidth).clamp(
                    0.0,
                    1.0,
                  );
                });
              },
              onHorizontalDragEnd: (details) async {
                final targetMs = (_dragValue * durationMs).round();
                await controller.seekTo(Duration(milliseconds: targetMs));
                setState(() {
                  _isDragging = false;
                });
              },
              onTapDown: (details) async {
                final tapProgress = (details.localPosition.dx / trackWidth)
                    .clamp(0.0, 1.0);
                final targetMs = (tapProgress * durationMs).round();
                await controller.seekTo(Duration(milliseconds: targetMs));
              },
              child: Container(
                height: 18,
                color: Colors.transparent,
                alignment: Alignment.center,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.centerLeft,
                  children: [
                    // Background track
                    Container(
                      height: 2.5,
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    // Buffered progress (if available)
                    if (value.buffered.isNotEmpty) ...[
                      Builder(
                        builder: (_) {
                          final bufferedEnd =
                              value.buffered.last.end.inMilliseconds;
                          final bufferedFraction = (bufferedEnd / durationMs)
                              .clamp(0.0, 1.0);
                          return Container(
                            height: 2.5,
                            width: trackWidth * bufferedFraction,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.38),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          );
                        },
                      ),
                    ],
                    // Played progress bar
                    Container(
                      height: 2.5,
                      width: trackWidth * progress,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    // Circular thumb indicator
                    Positioned(
                      left: (trackWidth * progress - 5).clamp(
                        0.0,
                        trackWidth - 10,
                      ),
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.45),
                              blurRadius: 3,
                              offset: const Offset(0, 1),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _ReelItem extends StatefulWidget {
  final Map<String, dynamic> post;
  final AppState state;
  const _ReelItem({required this.post, required this.state});

  @override
  State<_ReelItem> createState() => _ReelItemState();
}

class _ReelItemState extends State<_ReelItem> with TickerProviderStateMixin {
  // ── Global In-Memory Caches (Smart & Lazy Loading Policy) ──
  static final Map<String, Map<String, dynamic>> _creatorProfileCache = {};
  static final Map<String, MusicTrack> _trackMemoryCache = {};

  bool _isLiked = false;
  int _likesCount = 0;
  int _commentsCount = 0;
  Map<String, dynamic>? _profile;
  final AudioPlayer _audioPlayer = AudioPlayer();
  bool _audioInitialized = false;
  bool _isPlaying = true;
  final GlobalKey<NecxaVideoPlayerState> _videoKey = GlobalKey();
  VideoPlayerController? _activeVideoController;

  // Memoized metadata parsed lazily once per post
  List<String> _cachedHashtags = const [];
  List<String> _cachedMentions = const [];

  // ── UX States ──
  bool _isExpanded = false;
  bool _isDescExpanded = false;
  bool _isCleanMode = false;
  bool _showCleanHint = false;
  late AnimationController _pulseController;
  late AnimationController _expandController;
  late AnimationController _discController;
  Timer? _collapseTimer;

  // ── Smart & Lazy Metadata Destination Resolvers ──
  String get creatorName {
    return NecxaUser.name(
      _profile ??
          widget.post['profiles'] ??
          widget.post['author'] ??
          widget.post['user'] ??
          widget.post['creator'] ??
          widget.post,
    );
  }

  String? get creatorAvatarUrl {
    final photo = _profile?['photo_url'] ?? _profile?['avatar_url'];
    if (photo != null && photo.toString().trim().isNotEmpty) {
      return photo.toString().trim();
    }
    final embedded = widget.post['profiles'] ??
        widget.post['author'] ??
        widget.post['user'] ??
        widget.post['creator'];
    if (embedded is Map) {
      final ePhoto = embedded['photo_url'] ?? embedded['avatar_url'];
      if (ePhoto != null && ePhoto.toString().trim().isNotEmpty) {
        return ePhoto.toString().trim();
      }
    }
    final direct = widget.post['author_avatar'] ??
        widget.post['avatar_url'] ??
        widget.post['profile_photo'] ??
        widget.post['user_avatar'];
    if (direct != null && direct.toString().trim().isNotEmpty) {
      return direct.toString().trim();
    }
    return null;
  }

  bool get isCreatorVerified {
    if (_profile?['is_verified'] == true) return true;
    final embedded = widget.post['profiles'] ??
        widget.post['author'] ??
        widget.post['user'] ??
        widget.post['creator'];
    if (embedded is Map && embedded['is_verified'] == true) return true;
    return widget.post['is_verified'] == true;
  }

  String get videoDescription {
    final d = widget.post['content'] ??
        widget.post['description'] ??
        widget.post['caption'] ??
        widget.post['title'] ??
        widget.post['text'] ??
        '';
    return d.toString().trim();
  }

  @override
  void initState() {
    super.initState();
    _isLiked = widget.post['is_liked'] == true || widget.post['is_liked'] == 1;
    _likesCount = widget.post['likes_count'] ?? 0;
    _commentsCount = widget.post['comments_count'] ?? 0;

    // 🚀 SMART LOADING: Immediate synchronous resolution from embedded post or memory cache
    _resolveImmediateProfile();
    _precomputeMetadata();

    // 🚀 LAZY HYDRATION: Background load db/network data without stalling first frame playback
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _hydrateData();
    });
    _initAudio();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);

    _expandController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );

    _discController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    );
    if (_isPlaying) _discController.repeat();
  }

  void _resolveImmediateProfile() {
    // 1. Embedded profile object inside post map
    final embedded = widget.post['profiles'] ??
        widget.post['author'] ??
        widget.post['user'] ??
        widget.post['creator'];
    if (embedded is Map<String, dynamic>) {
      _profile = embedded;
      final pId = embedded['id']?.toString();
      if (pId != null && pId.isNotEmpty) {
        _creatorProfileCache[pId] = embedded;
      }
      return;
    } else if (embedded is Map) {
      final converted = Map<String, dynamic>.from(embedded);
      _profile = converted;
      final pId = converted['id']?.toString();
      if (pId != null && pId.isNotEmpty) {
        _creatorProfileCache[pId] = converted;
      }
      return;
    }

    // 2. In-memory cache from previous visits/reels
    final authorId = (widget.post['author_id'] ??
            widget.post['user_id'] ??
            widget.post['lister_id'])
        ?.toString();
    if (authorId != null && authorId.isNotEmpty && _creatorProfileCache.containsKey(authorId)) {
      _profile = _creatorProfileCache[authorId];
    }
  }

  void _precomputeMetadata() {
    _cachedHashtags = _extractHashtags(videoDescription);
    _cachedMentions = _extractMentions(videoDescription);
  }

  @override
  void didUpdateWidget(covariant _ReelItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post['id'] != widget.post['id']) {
      _activeVideoController = null;
      _profile = null;
      _track = null;
      _resolveImmediateProfile();
      _precomputeMetadata();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _hydrateData();
      });
    }
    _isLiked = widget.post['is_liked'] == true || widget.post['is_liked'] == 1;
    _likesCount = (widget.post['likes_count'] as num?)?.toInt() ?? 0;
    _commentsCount = (widget.post['comments_count'] as num?)?.toInt() ?? 0;
  }

  String get _engagementTargetType =>
      widget.post['listing_id'] == null ? 'post' : 'listing';

  String get _engagementTargetId =>
      (widget.post['listing_id'] ?? widget.post['id']).toString();

  Future<void> _initAudio() async {
    final audioUrl = widget.post['audio_url'];
    final isVideo = widget.post['media_type'] == 'video';

    // Only play secondary audio if it's NOT a video (videos have baked-in audio)
    if (audioUrl != null && !isVideo) {
      try {
        await _audioPlayer.setReleaseMode(ReleaseMode.loop);
        await _audioPlayer.setSourceUrl(audioUrl);
        await _audioPlayer.resume();
        if (mounted) {
          setState(() {
            _audioInitialized = true;
            _isPlaying = true;
          });
        }
      } catch (e) {
        debugPrint('Feed Audio Player Error: $e');
      }
    }
  }

  MusicTrack? _track;

  Future<void> _hydrateData() async {
    // 1. Lazy profile fetching with smart caching
    final profileId = (widget.post['author_id'] ??
            widget.post['user_id'] ??
            widget.post['lister_id'])
        ?.toString();
    if (profileId != null && profileId.isNotEmpty) {
      if (_creatorProfileCache.containsKey(profileId)) {
        if (mounted && _profile == null) {
          setState(() => _profile = _creatorProfileCache[profileId]);
        }
      } else {
        try {
          final p = await widget.state.social.getProfile(profileId);
          if (p != null) {
            _creatorProfileCache[profileId] = p;
            if (mounted) {
              setState(() => _profile = p);
            }
          }
        } catch (e) {
          debugPrint('Smart profile load error: $e');
        }
      }
    }

    // 2. Lazy music track fetching with smart caching
    final trackId = widget.post['music_track_id']?.toString();
    if (trackId != null && trackId.isNotEmpty) {
      if (_trackMemoryCache.containsKey(trackId)) {
        if (mounted && _track == null) {
          setState(() => _track = _trackMemoryCache[trackId]);
        }
      } else {
        try {
          final t = await widget.state.music.getTrackById(trackId);
          if (mounted && t != null) {
            _trackMemoryCache[trackId] = t;
            setState(() => _track = t);
          }
        } catch (e) {
          debugPrint('Smart track load error: $e');
        }
      }
    }
  }

  void _goToSoundHub() async {
    final trackId = widget.post['music_track_id'];
    if (trackId == null) return;

    // Show a small loader or feedback
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Opening Sound Hub...'),
        duration: Duration(milliseconds: 500),
      ),
    );

    final track = await widget.state.music.getTrackById(trackId);
    if (track != null && mounted) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => SoundHubScreen(track: track, state: widget.state),
        ),
      );
    }
  }

  void _openTagSearch(String tag) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Align(
        alignment: kIsWeb ? Alignment.center : Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: communityModalMaxWidth(MediaQuery.sizeOf(context).width),
          ),
          child: _CommunitySearchSheet(state: widget.state, initialTab: 0),
        ),
      ),
    );
  }

  void _handleLike() async {
    if (widget.state.user == null) return;

    // Optimistic UI update
    setState(() {
      _isLiked = !_isLiked;
      if (_isLiked) {
        _likesCount++;
      } else {
        _likesCount--;
      }
    });

    // Background push
    try {
      await widget.state.social.toggleReaction(
        _engagementTargetId,
        targetType: _engagementTargetType,
        localPostId: widget.post['id']?.toString(),
      );
    } catch (e) {
      // Revert if failed
      if (mounted) {
        setState(() {
          _isLiked = !_isLiked;
          if (_isLiked) {
            _likesCount++;
          } else {
            _likesCount--;
          }
        });
      }
    }
  }

  void _showComments() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _CommentSheet(
        post: widget.post,
        state: widget.state,
        targetId: _engagementTargetId,
        targetType: _engagementTargetType,
      ),
    ).then((_) {
      // Refresh count if needed
    });
  }

  @override
  void dispose() {
    _audioPlayer.dispose();
    _pulseController.dispose();
    _expandController.dispose();
    _discController.dispose();
    _collapseTimer?.cancel();
    super.dispose();
  }

  void _toggleExpanded() {
    setState(() {
      _isExpanded = !_isExpanded;
      if (_isExpanded) {
        // 🚀 SYNC: Pause when expanding to focus on creator
        if (_isPlaying) _togglePlayPause();
        _expandController.forward();
        _startCollapseTimer();
      } else {
        _expandController.reverse();
        _collapseTimer?.cancel();
      }
    });
  }

  void _startCollapseTimer() {
    _collapseTimer?.cancel();
    _collapseTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _isExpanded) {
        setState(() {
          _isExpanded = false;
          _expandController.reverse();
        });
      }
    });
  }

  void _enterCleanMode() {
    setState(() {
      _isCleanMode = true;
      _isExpanded = false;
      _expandController.reverse();
      _showCleanHint = true;
      // 🚀 SYNC: Ensure playing in clean mode
      if (!_isPlaying) _togglePlayPause();
    });
    widget.state.isFeedCleanMode = true;
    widget.state.notify();

    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) setState(() => _showCleanHint = false);
    });
  }

  void _exitCleanMode() {
    if (_isCleanMode) {
      setState(() => _isCleanMode = false);
      widget.state.isFeedCleanMode = false;
      widget.state.notify();
      // Optional: pause if they were just watching clean?
    }
  }

  void _collapseIfExpanded() {
    if (_isExpanded) {
      setState(() {
        _isExpanded = false;
        _expandController.reverse();
        _collapseTimer?.cancel();
      });
    }
  }

  void _togglePlayPause() {
    if (_videoKey.currentState != null) {
      _videoKey.currentState!.togglePlay();
    } else {
      setState(() {
        _isPlaying = !_isPlaying;
        if (_isPlaying) {
          _audioPlayer.resume();
          _discController.repeat();
        } else {
          _audioPlayer.pause();
          _discController.stop();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final mediaUrl = widget.post['media_url'];
    // Robust Type Detection & URL selection
    final String? hlsUrl =
        (widget.post['hls_url']?.toString().isNotEmpty ?? false)
        ? widget.post['hls_url']
        : null;
    final String? dashUrl =
        (widget.post['dash_url']?.toString().isNotEmpty ?? false)
        ? widget.post['dash_url']
        : null;
    // media_url is the authoritative published master (the validated MP4).
    // Prefer it over adaptive derivatives that may be stale or audio-incomplete.
    final String? videoUrl = mediaUrl ?? hlsUrl ?? dashUrl;
    final username = creatorName;
    final description = videoDescription;
    final isVerified = isCreatorVerified;

    final bool isVideo =
        widget.post['media_type'] == 'video' ||
        (videoUrl != null &&
            (videoUrl.toLowerCase().contains('.mp4') ||
                videoUrl.toLowerCase().contains('.mov') ||
                videoUrl.toLowerCase().contains('.m3u8')));

    return Stack(
      fit: StackFit.expand,
      children: [
        // 1. SMART ADAPTIVE BACKGROUND (Blurred Cover)
        if (mediaUrl != null && mediaUrl.isNotEmpty)
          Stack(
            fit: StackFit.expand,
            children: [
              CachedNetworkImage(
                imageUrl: MediaDeliveryService.instance.resolveUrl(
                  mediaUrl,
                  variant: MediaVariant.feedThumb,
                ),
                fit: BoxFit.cover,
                errorWidget: (context, error, stack) =>
                    _buildFallbackBackground(),
              ),
              ClipRect(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                  child: Container(
                    color: const Color(0x660A0F2C),
                  ), // 40% opacity Night Blue
                ),
              ),
              Container(color: Colors.black26),
            ],
          ),

        // 2. MAIN CONTENT LAYER (Actual Ratio - Contain)
        mediaUrl != null && mediaUrl.isNotEmpty
            ? Center(
                child: isVideo
                    ? NecxaVideoPlayer(
                        key: _videoKey,
                        url: videoUrl ?? '',
                        audioUrl: widget.post['audio_url'],
                        adaptive: true, // 🚀 RESTORED: Always original size
                        lowDataMode: widget.state.isDataSaverMode || DeviceHealthService.instance.isBatterySaverActive,
                        onControllerReady: (ctrl) {
                          if (mounted) {
                            setState(() => _activeVideoController = ctrl);
                          }
                        },
                        onToggle: (playing) => setState(() {
                          _isPlaying = playing;
                          if (playing) {
                            _discController.repeat();
                          } else {
                            _discController.stop();
                          }
                        }),
                      )
                    : GestureDetector(
                        onTap: () {
                          setState(() {
                            _isPlaying = !_isPlaying;
                            if (_isPlaying) {
                              _audioPlayer.resume();
                              _discController.repeat();
                            } else {
                              _audioPlayer.pause();
                              _discController.stop();
                            }
                          });
                        },
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            CachedNetworkImage(
                              imageUrl: MediaDeliveryService.instance.resolveUrl(
                                mediaUrl,
                                variant: MediaVariant.feedStandard,
                              ),
                              fit: BoxFit.contain,
                              placeholder: (context, url) => Center(
                                child: CircularProgressIndicator(
                                  color: C.brand,
                                  strokeWidth: 2,
                                ),
                              ),
                              errorWidget: (context, url, error) => Stack(
                                children: [
                                  _buildFallbackBackground(),
                                  Center(
                                    child: Icon(
                                      Icons.broken_image_outlined,
                                      color: C.dim,
                                      size: 48,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
              )
            : _buildFallbackBackground(),

        // 2. NEURAL GESTURE LAYER (DEAD SPACE ONLY)
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (_isCleanMode) {
                _exitCleanMode();
              } else if (_isExpanded) {
                _toggleExpanded();
              } else {
                _togglePlayPause();
              }
            },
            onLongPress: () {
              setState(() => _isCleanMode = true);
              Future.delayed(const Duration(seconds: 3), () {
                if (mounted) setState(() => _isCleanMode = false);
              });
            },
            child: Container(color: Colors.transparent),
          ),
        ),

        // 3. UI Layer (TOP LAYER)
        AnimatedOpacity(
          opacity: _isCleanMode ? 0.0 : 1.0,
          duration: const Duration(milliseconds: 300),
          child: IgnorePointer(
            ignoring: _isCleanMode,
            child: Stack(
              children: [
                // Scrim
                IgnorePointer(
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black26,
                          Colors.transparent,
                          Colors.black87,
                        ],
                      ),
                    ),
                  ),
                ),

                // 🚀 UNIFIED BOTTOM CONTROLS
                // Avatar, Scrubber, [Search Similar Videos + Dynamic Metadata] alongside Rotating Disc
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: MediaQuery.of(context).padding.bottom + 14,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 1. Creator Bubble (Floating Avatar)
                      _buildExpandableBubble(),
                      const SizedBox(height: 10),

                      // 2. Video Progress Scrubber Bar (Horizontal line with thumb)
                      _VideoScrubber(
                        controller:
                            _activeVideoController ??
                            _videoKey.currentState?.controller,
                      ),
                      // 1.5mm (~6px) gap below playhead
                      const SizedBox(height: 6),

                      // 3. Row: Left column (Search bar + 2mm gap + Metadata) opposite Rotating Sound Disc
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // Similar-Video Search Button (transparent glassmorphic, chamfered ends, reduced height)
                                _buildSimilarSearchButton(),
                                // 2mm (~7.5px) gap below the search linear button
                                const SizedBox(height: 7.5),
                                // Content creator identity, description chip, hashtags, mentions
                                _buildDynamicMetadataRow(
                                  username: username,
                                  description: description,
                                  isVerified: isVerified,
                                ),
                                // Music / Sound marquee pill
                                if (_track != null || widget.post['music_track_id'] != null) ...[
                                  const SizedBox(height: 6),
                                  _buildSoundMarqueeRow(),
                                ],
                                // Shop Reel inline buy card if linked to a listing
                                if (widget.post['listings'] != null) ...[
                                  const SizedBox(height: 6),
                                  if (widget.post['is_promoted'] == true)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 4),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF00E5FF).withAlpha(30),
                                          borderRadius: BorderRadius.circular(20),
                                          border: Border.all(color: const Color(0xFF00E5FF).withAlpha(100)),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(Icons.campaign_rounded, color: Color(0xFF00E5FF), size: 10),
                                            const SizedBox(width: 4),
                                            const Text(
                                              'Sponsored',
                                              style: TextStyle(fontSize: 10, color: Color(0xFF00E5FF), fontWeight: FontWeight.w600),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  _buildMiniBuyCard(widget.post['listings']),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),

                          // Rotating Sound Disc (opposite both search linear button and below contents)
                          GestureDetector(
                            onTap: _goToSoundHub,
                            child: _buildRotatingDisc(),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        if (_isCleanMode)
          GestureDetector(
            onTap: () {
              _exitCleanMode();
              _togglePlayPause();
            },
            child: Container(
              color: Colors.transparent,
              child: _showCleanHint
                  ? Center(
                      child: Text(
                        'Tap to exit clean mode',
                        style: dm(sz: 13, c: C.dim),
                      ),
                    )
                  : null,
            ),
          ),

        // 4. Side Action Hub (positioned directly above bottom controls)
        Positioned(
          right: 16,
          bottom: MediaQuery.of(context).padding.bottom + 140,
          child: AnimatedOpacity(
            opacity: _isCleanMode ? 0.0 : 1.0,
            duration: const Duration(milliseconds: 300),
            child: IgnorePointer(
              ignoring: _isCleanMode,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _actionButton(
                    icon: _isLiked ? Icons.favorite : Icons.favorite_outline,
                    label: kNum(_likesCount),
                    iconColor: _isLiked ? Colors.redAccent : C.text,
                    onTap: _handleLike,
                  ),
                  const SizedBox(height: 14),
                  _actionButton(
                    icon: Icons.chat_bubble_outline,
                    label: kNum(_commentsCount),
                    onTap: _showComments,
                  ),
                  const SizedBox(height: 14),
                  ListenableBuilder(
                    listenable: widget.state,
                    builder: (context, _) {
                      final totalGifts =
                          ((widget.post['gifts_count'] as num?)?.toInt() ?? 0) +
                          widget.state.giftCountDeltaFor(
                            widget.post['id']?.toString(),
                          );
                      return _actionButton(
                        icon: Icons.card_giftcard,
                        label: totalGifts > 0 ? kNum(totalGifts) : 'Gift',
                        iconColor: Colors.amberAccent,
                        onTap: () {
                      final receiverId = widget.post['author_id']?.toString();
                      if (receiverId == widget.state.user?.id) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'You cannot send a gift to yourself.',
                            ),
                          ),
                        );
                        return;
                      }
                      widget.state.targetProfileId = widget.post['author_id'];
                      widget.state.listingId = widget.post['id'];
                      widget.state.giftContextType = 'creator_post';
                      widget.state.giftReceiverName = username;
                      widget.state.showGiftFloat = true;
                      widget.state.notify();
                    },
                      );
                    },
                  ),
                  const SizedBox(height: 14),
                  _actionButton(
                    icon: Icons.share_outlined,
                    label: 'Share',
                    onTap: () async {
                      final String urlToShare = mediaUrl ?? 'https://necxa.app';
                      final String shareText =
                          'Check out this amazing post on Necxa!\n\n${description.isNotEmpty ? '"$description"\n\n' : ''}$urlToShare';
                      await SharePlus.instance.share(
                        ShareParams(
                          text: shareText,
                          subject: 'Necxa Post by @$username',
                        ),
                      );

                      // 🚀 REDIS NOTIFICATION
                      widget.state.social.notifySocialEvent(
                        'share',
                        widget.post['id'],
                      );
                      unawaited(
                        widget.state.persona.recordPostOrListingInteraction(
                          widget.post,
                          PersonaEventType.share,
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 14),
                  _actionButton(
                    icon: Icons.more_horiz,
                    label: 'More',
                    onTap: () => _showPostOptions(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _showPostOptions() {
    final bool isOwner = widget.state.user?.id == widget.post['author_id'];
    final postId = widget.post['id']?.toString();
    final isSaved = postId != null && widget.state.saved.contains(postId);

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        decoration: BoxDecoration(
          color: const Color(0xFF0D121B),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
          border: Border.all(color: C.text.withOpacity(0.1)),
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: C.dim,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 24),
              if (postId != null)
                ListTile(
                  leading: Icon(
                    isSaved ? Icons.bookmark : Icons.bookmark_border_rounded,
                    color: C.brand,
                  ),
                  title: Text(
                    isSaved ? 'Remove from Saved' : 'Save Post',
                    style: dm(sz: 16, c: C.text),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    widget.state.toggleSavePost(postId);
                  },
                ),
              if (!isOwner && postId != null)
                ListTile(
                  leading: Icon(Icons.visibility_off_outlined, color: C.sub),
                  title: Text('Not Interested', style: dm(sz: 16, c: C.text)),
                  subtitle: Text(
                    "We'll hide this post and show fewer posts like this.",
                    style: dm(sz: 12, c: C.dim),
                  ),
                  onTap: () async {
                    Navigator.pop(context);
                    await widget.state.notInterested(postId, 'post');
                    if (mounted) {
                      ScaffoldMessenger.of(this.context).showSnackBar(
                        SnackBar(
                          content: Row(
                            children: [
                              const Icon(
                                Icons.check_circle_outline,
                                color: C.brand,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Post hidden. You will see fewer posts like this.',
                                  style: dm(sz: 13, c: C.text),
                                ),
                              ),
                            ],
                          ),
                          backgroundColor: const Color(0xFF131923),
                          behavior: SnackBarBehavior.floating,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          duration: const Duration(seconds: 3),
                        ),
                      );
                    }
                  },
                ),
              if (isOwner && postId != null)
                ListTile(
                  leading: Icon(
                    Icons.delete_outline_rounded,
                    color: Colors.redAccent,
                  ),
                  title: Text(
                    'Delete Post',
                    style: dm(sz: 16, c: Colors.redAccent),
                  ),
                  onTap: () async {
                    Navigator.pop(context);
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (dialogContext) => AlertDialog(
                        backgroundColor: const Color(0xFF0D121B),
                        title: Text(
                          'Delete this post?',
                          style: syne(c: C.text, w: FontWeight.w800),
                        ),
                        content: Text(
                          'This removes the post from Community and cannot be undone.',
                          style: dm(c: C.sub),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () =>
                                Navigator.pop(dialogContext, false),
                            child: const Text('Cancel'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(dialogContext, true),
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.redAccent,
                            ),
                            child: const Text('Delete'),
                          ),
                        ],
                      ),
                    );
                    if (confirmed != true || !mounted) return;
                    final messenger = ScaffoldMessenger.of(this.context);
                    try {
                      await widget.state.social.deletePost(postId);
                      if (mounted) {
                        messenger.showSnackBar(
                          const SnackBar(content: Text('Post deleted')),
                        );
                      }
                    } catch (_) {
                      if (mounted) {
                        messenger.showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Could not delete this post. Try again.',
                            ),
                            backgroundColor: Colors.redAccent,
                          ),
                        );
                      }
                    }
                  },
                ),
              if (!isOwner && postId != null)
                ListTile(
                  leading: Icon(
                    Icons.report_problem_outlined,
                    color: Colors.orangeAccent,
                  ),
                  title: Text('Report Content', style: dm(sz: 16, c: C.text)),
                  subtitle: Text(
                    'Sent for review by Necxa AI & team at Goobox.',
                    style: dm(sz: 12, c: C.dim),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _showReportReasonsDialog(postId);
                  },
                ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  void _showReportReasonsDialog(String postId) {
    final reasons = [
      'Inappropriate or adult content',
      'Spam, misleading or fraud',
      'Hate speech, harassment or bullying',
      'Violence or dangerous content',
      'Copyright or intellectual property violation',
      'Other content policy violation',
    ];

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) => Container(
        decoration: BoxDecoration(
          color: const Color(0xFF0D121B),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
          border: Border.all(color: C.text.withOpacity(0.1)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: C.dim,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.orangeAccent.withOpacity(0.15),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.shield_outlined,
                      color: Colors.orangeAccent,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Report Content',
                          style: syne(sz: 18, w: FontWeight.w700, c: C.text),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Reviewed by Necxa AI & team at Goobox',
                          style: dm(sz: 12, c: C.dim),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(color: Colors.white10),
              ...reasons.map(
                (reason) => ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  leading: const Icon(
                    Icons.flag_outlined,
                    color: Colors.orangeAccent,
                    size: 18,
                  ),
                  title: Text(reason, style: dm(sz: 14, c: C.text)),
                  trailing: Icon(Icons.chevron_right, color: C.dim, size: 18),
                  onTap: () async {
                    Navigator.pop(sheetContext);
                    final messenger = ScaffoldMessenger.of(this.context);
                    try {
                      await widget.state.reportContent(
                        postId,
                        'post',
                        reason,
                        details:
                            'Reported from community reel via moderation engine',
                      );
                      if (mounted) {
                        messenger.showSnackBar(
                          SnackBar(
                            content: Row(
                              children: [
                                const Icon(
                                  Icons.verified_user_outlined,
                                  color: C.brand,
                                  size: 18,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Report submitted. Necxa AI & Goobox team will review this content.',
                                    style: dm(sz: 13, c: C.text),
                                  ),
                                ),
                              ],
                            ),
                            backgroundColor: const Color(0xFF131923),
                            behavior: SnackBarBehavior.floating,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            duration: const Duration(seconds: 4),
                          ),
                        );
                      }
                    } catch (_) {
                      if (mounted) {
                        messenger.showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Could not submit report. Please try again.',
                            ),
                            backgroundColor: Colors.redAccent,
                          ),
                        );
                      }
                    }
                  },
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }

  Widget _actionButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? iconColor,
  }) {
    final activeColor = iconColor ?? C.text;
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.3),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: activeColor, size: 20),
          ),
          const SizedBox(height: 2),
          Text(
            label.toUpperCase(),
            style: dm(sz: 8, w: FontWeight.w700, c: C.text, ls: 1),
          ),
        ],
      ),
    );
  }

  // ── DYNAMIC METADATA & BOTTOM FEED CONTROLS ─────────────────

  Widget _buildSimilarSearchButton() {
    return GestureDetector(
      onTap: () {
        showModalBottomSheet(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) => Align(
            alignment: kIsWeb ? Alignment.center : Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: communityModalMaxWidth(MediaQuery.sizeOf(context).width),
              ),
              child: _CommunitySearchSheet(state: widget.state, initialTab: 0),
            ),
          ),
        );
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Container(
            height: 32,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              gradient: LinearGradient(
                colors: [
                  const Color(0xFF00E5FF).withValues(alpha: 0.16),
                  const Color(0xFF0052D4).withValues(alpha: 0.22),
                  const Color(0xFF0A0F2C).withValues(alpha: 0.45),
                ],
                stops: const [0.0, 0.5, 1.0],
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
              ),
              border: Border.all(
                color: const Color(0xFF00E5FF).withValues(alpha: 0.38),
                width: 0.9,
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF00E5FF).withValues(alpha: 0.08),
                  blurRadius: 6,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: Row(
              children: [
                const SizedBox(width: 5),
                Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    color: const Color(0xFF00E5FF).withValues(alpha: 0.22),
                    border: Border.all(
                      color: const Color(0xFF00E5FF).withValues(alpha: 0.55),
                      width: 0.8,
                    ),
                  ),
                  child: const Icon(
                    Icons.search_rounded,
                    color: Color(0xFF00E5FF),
                    size: 14,
                  ),
                ),
                const SizedBox(width: 7),
                Container(
                  width: 1,
                  height: 13,
                  color: Colors.white.withValues(alpha: 0.2),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Search similar videos',
                    style: dm(
                      sz: 11.5,
                      w: FontWeight.w600,
                      c: Colors.white,
                      ls: 0.2,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Icon(
                    Icons.north_east_rounded,
                    color: const Color(0xFF00E5FF).withValues(alpha: 0.9),
                    size: 14,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDynamicMetadataRow({
    required String username,
    required String description,
    required bool isVerified,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // 1. Content creator identity (Fixed left side, independently visible)
        _buildCreatorIdentity(username, isVerified),

        // Subtle separator
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: Text(
            '|',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.25),
              fontSize: 12,
              fontWeight: FontWeight.w300,
            ),
          ),
        ),

        // 2. Horizontally scrollable metadata chips: [Description Chip] [Hashtags...] [Mentions...]
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Chip 1: Video Description
                _buildDescriptionChip(description, username, isVerified),

                // Chips 2 & 3: Hashtags and Mentions
                ..._buildTagAndMentionChips(description),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCreatorIdentity(String username, bool isVerified) {
    return GestureDetector(
      onTap: () {
        final authorId = widget.post['author_id'] ??
            widget.post['user_id'] ??
            widget.post['lister_id'] ??
            _profile?['id'];
        if (authorId != null && authorId.toString().isNotEmpty) {
          widget.state.targetProfileId = authorId.toString();
          widget.state.go('public_profile');
        }
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 100),
            child: Text(
              username,
              style: syne(
                sz: 13,
                w: FontWeight.w700,
                c: Colors.white,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (isVerified) ...[
            const SizedBox(width: 3),
            const Icon(
              Icons.verified,
              color: Color(0xFF00E5FF),
              size: 12,
            ),
          ],
          const SizedBox(width: 2),
          const Icon(
            Icons.chevron_right_rounded,
            color: Color(0xFF00E5FF),
            size: 15,
          ),
        ],
      ),
    );
  }

  Widget _buildDescriptionChip(
    String description,
    String username,
    bool isVerified,
  ) {
    String cleanDesc = description
        .replaceAll(RegExp(r'(#[a-zA-Z0-9_]+s*)+$'), '')
        .replaceAll(RegExp(r'(@[a-zA-Z0-9_]+s*)+$'), '')
        .trim();
    if (cleanDesc.isEmpty) cleanDesc = description.trim();
    if (cleanDesc.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(right: 5),
      child: GestureDetector(
        onTap: () => _showDescriptionSheet(
          context,
          description,
          username,
          isVerified,
        ),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 150),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
          decoration: BoxDecoration(
            color: const Color(0xFF0A0F2C).withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.16),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
                blurRadius: 4,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  cleanDesc,
                  style: dm(
                    sz: 11,
                    w: FontWeight.w500,
                    c: Colors.white.withValues(alpha: 0.95),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 3),
              Icon(
                Icons.chevron_right_rounded,
                color: const Color(0xFF00E5FF).withValues(alpha: 0.8),
                size: 13,
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildTagAndMentionChips(String description) {
    final List<Widget> chips = [];
    final hashtags = _cachedHashtags.isNotEmpty ? _cachedHashtags : _extractHashtags(description);
    for (final tag in hashtags) {
      chips.add(
        Padding(
          padding: const EdgeInsets.only(right: 5),
          child: GestureDetector(
            onTap: () => _openTagSearch(tag),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
              decoration: BoxDecoration(
                color: const Color(0xFF0A0F2C).withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: const Color(0xFF00E5FF).withValues(alpha: 0.35),
                  width: 0.8,
                ),
              ),
              child: Text(
                tag,
                style: dm(
                  sz: 10.5,
                  w: FontWeight.w600,
                  c: const Color(0xFF00E5FF),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final mentions = _cachedMentions.isNotEmpty ? _cachedMentions : _extractMentions(description);
    for (final mention in mentions) {
      chips.add(
        Padding(
          padding: const EdgeInsets.only(right: 5),
          child: GestureDetector(
            onTap: () => _openTagSearch(mention),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
              decoration: BoxDecoration(
                color: const Color(0xFF0A0F2C).withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: const Color(0xFF7C4DFF).withValues(alpha: 0.5),
                  width: 0.8,
                ),
              ),
              child: Text(
                mention,
                style: dm(
                  sz: 10.5,
                  w: FontWeight.w600,
                  c: const Color(0xFFB388FF),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return chips;
  }

  List<String> _extractHashtags(String description) {
    final List<String> result = [];
    final rawTags = widget.post['tags'] ?? widget.post['hashtags'];
    if (rawTags is List) {
      for (final t in rawTags) {
        final s = t.toString().trim();
        if (s.isNotEmpty && !s.startsWith('@')) {
          result.add(s.startsWith('#') ? s : '#$s');
        }
      }
    } else if (rawTags is String && rawTags.trim().isNotEmpty) {
      for (final s in ContentSanitizer.sanitizeTags(rawTags)) {
        if (!s.startsWith('@')) {
          result.add(s.startsWith('#') ? s : '#$s');
        }
      }
    }

    final inlineTags = ContentSanitizer.extractHashtagsFromText(description);
    result.addAll(inlineTags);

    if (result.isEmpty) {
      result.addAll(['#NightVibes', '#StreetStyle', '#NecxaMoments']);
    }

    return result.toSet().toList();
  }

  List<String> _extractMentions(String description) {
    final List<String> result = [];
    final mentionRegex = RegExp(r'@[a-zA-Z0-9_]+');
    for (final m in mentionRegex.allMatches(description)) {
      final mention = m.group(0);
      if (mention != null && mention.isNotEmpty) {
        result.add(mention);
      }
    }

    final rawMentions = widget.post['mentions'];
    if (rawMentions is List) {
      for (final m in rawMentions) {
        final s = m.toString().trim();
        if (s.isNotEmpty) {
          result.add(s.startsWith('@') ? s : '@$s');
        }
      }
    }
    return result.toSet().toList();
  }

  void _showDescriptionSheet(
    BuildContext context,
    String description,
    String username,
    bool isVerified,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Align(
        alignment: kIsWeb ? Alignment.center : Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: communityModalMaxWidth(MediaQuery.sizeOf(context).width),
            maxHeight: MediaQuery.sizeOf(context).height * 0.65,
          ),
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF0A0F2C).withValues(alpha: 0.96),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.12),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.5),
                  blurRadius: 20,
                  offset: const Offset(0, -4),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Drag handle
                Center(
                  child: Container(
                    margin: const EdgeInsets.only(top: 10, bottom: 8),
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                // Header: Creator identity + Close button
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Text(
                              username,
                              style: syne(
                                sz: 16,
                                w: FontWeight.w700,
                                c: Colors.white,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (isVerified) ...[
                              const SizedBox(width: 6),
                              const Icon(
                                Icons.verified,
                                color: Color(0xFF00E5FF),
                                size: 15,
                              ),
                            ],
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.close_rounded,
                          color: Colors.white70,
                          size: 20,
                        ),
                        onPressed: () => Navigator.of(ctx).pop(),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ),
                const Divider(color: Colors.white12, height: 1),
                // Content: Scrollable full description
                Flexible(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          description,
                          style: dm(
                            sz: 14,
                            w: FontWeight.w400,
                            c: Colors.white.withValues(alpha: 0.95),
                            h: 1.5,
                          ),
                        ),
                        const SizedBox(height: 16),
                        // Tags & mentions in wrap
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ...(_cachedHashtags.isNotEmpty ? _cachedHashtags : _extractHashtags(description)).map(
                              (tag) => GestureDetector(
                                onTap: () {
                                  Navigator.of(ctx).pop();
                                  _openTagSearch(tag);
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF00E5FF).withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(
                                      color: const Color(0xFF00E5FF).withValues(alpha: 0.4),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Text(
                                    tag,
                                    style: dm(sz: 12, w: FontWeight.w600, c: const Color(0xFF00E5FF)),
                                  ),
                                ),
                              ),
                            ),
                            ...(_cachedMentions.isNotEmpty ? _cachedMentions : _extractMentions(description)).map(
                              (mention) => GestureDetector(
                                onTap: () {
                                  Navigator.of(ctx).pop();
                                  _openTagSearch(mention);
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF7C4DFF).withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(
                                      color: const Color(0xFF7C4DFF).withValues(alpha: 0.4),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Text(
                                    mention,
                                    style: dm(sz: 12, w: FontWeight.w600, c: const Color(0xFFB388FF)),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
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

  Widget _buildExpandableBubble() {
    return GestureDetector(
      onTap: () {}, // Handled by children to prevent whole-stack interception
      child: Stack(
        alignment: Alignment.centerLeft,
        clipBehavior: Clip.none, // Allow glow to breathe without capturing hits
        children: [
          // Expanded Panel (Grows from Avatar)
          SizeTransition(
            sizeFactor: _expandController,
            axis: Axis.horizontal,
            axisAlignment: -1,
            child: GestureDetector(
              onTap: () {
                _startCollapseTimer();
                // Custom logic for panel expansion if needed
              },
              child: _buildExpandedPanel(),
            ),
          ),

          // Avatar (The primary toggle)
          GestureDetector(
            onTap: () {
              if (!_isExpanded) _toggleExpanded();
              _startCollapseTimer();
            },
            child: _buildAvatar(),
          ),
        ],
      ),
    );
  }

  Widget _buildAvatar() {
    final photoUrl = creatorAvatarUrl;
    final username = creatorName;

    return ScaleTransition(
      scale: Tween(begin: 1.0, end: 1.05).animate(
        CurvedAnimation(parent: _expandController, curve: Curves.easeOut),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Glowing Pulse Ring
          ScaleTransition(
            scale: Tween(begin: 0.9, end: 1.2).animate(_pulseController),
            child: FadeTransition(
              opacity: Tween(begin: 0.6, end: 0.0).animate(_pulseController),
              child: Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xFF00E5FF),
                ),
              ),
            ),
          ),

          // Outer Ring
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFF00E5FF), width: 1.5),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x3300E5FF),
                  blurRadius: 8,
                  spreadRadius: 1,
                ),
              ],
            ),
          ),

          // Actual Avatar
          GestureDetector(
            onTap: () {
              if (_isExpanded) {
                // Navigate to profile
                final authorId =
                    widget.post['author_id'] ??
                    widget.post['user_id'] ??
                    widget.post['lister_id'];
                if (authorId != null && authorId.toString().isNotEmpty) {
                  widget.state.targetProfileId = authorId.toString();
                  widget.state.go('public_profile');
                }
              } else {
                _toggleExpanded();
              }
            },
            child: CircleAvatar(
              radius: 21,
              backgroundColor: const Color(0xFF0A0F2C),
              backgroundImage: photoUrl != null && photoUrl.isNotEmpty
                  ? CachedNetworkImageProvider(
                      MediaDeliveryService.instance.resolveUrl(
                        photoUrl,
                        variant: MediaVariant.avatarSmall,
                      ),
                    )
                  : null,
              child: photoUrl == null || photoUrl.isEmpty
                  ? Text(
                      username.isNotEmpty ? username[0].toUpperCase() : 'U',
                      style: syne(c: C.text, w: FontWeight.bold),
                    )
                  : null,
            ),
          ),

          // Status Dot (Legacy)
          Positioned(
            top: 2,
            right: 2,
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: const Color(0xFF00E5FF),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.black, width: 2),
              ),
            ),
          ),

          // 🚀 PROFESSIONAL FOLLOW BUTTON (+)
          Positioned(
            bottom: -2,
            child: ListenableBuilder(
              listenable: widget.state,
              builder: (context, _) {
                final authorId = widget.post['author_id'];
                final isFollowed = widget.state.followed.contains(authorId);

                return AnimatedScale(
                  scale: (isFollowed || authorId == widget.state.user?.id)
                      ? 0.0
                      : 1.0,
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutBack,
                  child: GestureDetector(
                    onTap: () {
                      if (authorId != null) {
                        widget.state.toggleFollow(authorId);
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Color(0xFF00E5FF),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(color: Colors.black26, blurRadius: 4),
                        ],
                      ),
                      child: Icon(Icons.add, color: Colors.black, size: 14),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExpandedPanel() {
    final username = creatorName;
    final description = widget.post['content'] ?? 'it’s so wonderful';

    return Container(
      height: 46,
      margin: const EdgeInsets.only(left: 20), // Offset for avatar
      padding: const EdgeInsets.fromLTRB(28, 4, 12, 4),
      constraints: const BoxConstraints(maxWidth: 260),
      decoration: BoxDecoration(
        color: const Color(0xFF0A0F2C).withOpacity(0.5),
        borderRadius: BorderRadius.circular(23),
        border: Border.all(color: C.text.withOpacity(0.08)),
        boxShadow: [
          BoxShadow(color: Colors.black.withOpacity(0.2), blurRadius: 15),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // User Info
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      username,
                      style: syne(sz: 13, w: FontWeight.bold, c: C.text),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),

              // Follow Button
              FollowSyncButton(
                state: widget.state,
                targetUserId: widget.post['author_id']?.toString() ?? '',
                compact: true,
                onToggled: _startCollapseTimer,
              ),

              const SizedBox(width: 8),

              // Creator Chat
              GestureDetector(
                onTap: () {
                  _startCollapseTimer();
                  final authorId = widget.post['author_id'];
                  if (authorId != null) {
                    final postTitle =
                        widget.post['title'] ??
                        widget.post['content'] ??
                        'your recent post';
                    // Truncate long content
                    final shortTitle = postTitle.length > 30
                        ? '${postTitle.substring(0, 30)}...'
                        : postTitle;

                    widget.state.openCreatorChat(
                      authorId,
                      creatorName,
                      _profile?['photo_url'],
                      initialContextText: "Hi! I saw your post: $shortTitle",
                      context: 'social',
                    );
                  }
                },
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: C.text.withOpacity(0.1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.chat_bubble_outline_rounded,
                    color: Color(0xFF00E5FF),
                    size: 16,
                  ),
                ),
              ),

              const SizedBox(width: 8),

              // Global Mute Toggle (Sync)
              ListenableBuilder(
                listenable: widget.state,
                builder: (context, _) {
                  return GestureDetector(
                    onTap: () {
                      _startCollapseTimer();
                      widget.state.setGlobalMute(!widget.state.isGlobalMuted);
                    },
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: widget.state.isGlobalMuted
                            ? Colors.redAccent.withOpacity(0.2)
                            : C.text.withOpacity(0.1),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        widget.state.isGlobalMuted
                            ? Icons.volume_off
                            : Icons.volume_up,
                        color: widget.state.isGlobalMuted
                            ? Colors.redAccent
                            : const Color(0xFF00E5FF),
                        size: 16,
                      ),
                    ),
                  );
                },
              ),

              const SizedBox(width: 8),

              // Menu
              GestureDetector(
                onTap: () {
                  _startCollapseTimer();
                  _showThreeDotMenu(context);
                },
                child: Icon(Icons.more_horiz, color: C.text, size: 18),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showThreeDotMenu(BuildContext context) {
    final RenderBox box = context.findRenderObject() as RenderBox;
    final Offset position = box.localToGlobal(Offset.zero);

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Menu',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (_, __, ___) {
        return Stack(
          children: [
            Positioned(
              left: 16,
              bottom:
                  MediaQuery.of(context).padding.bottom +
                  195, // Above the panel
              child: Material(
                color: Colors.transparent,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
                    child: Container(
                      width: 180,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0A0F2C).withOpacity(0.8),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: C.dim),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _menuItem(
                            'Enter Clean Mode ✨',
                            Icons.auto_awesome,
                            isAccent: true,
                            onTap: () {
                              Navigator.pop(context);
                              _enterCleanMode();
                            },
                          ),
                          _menuItem(
                            'Mute',
                            Icons.volume_off_outlined,
                            onTap: () => Navigator.pop(context),
                          ),
                          _menuItem(
                            'Save',
                            Icons.bookmark_border,
                            onTap: () {
                              Navigator.pop(context);
                              widget.state.toggleSavePost(widget.post['id']);
                            },
                          ),
                          _menuItem(
                            'Not Interested',
                            Icons.sentiment_dissatisfied,
                            onTap: () async {
                              Navigator.pop(context);
                              await widget.state.notInterested(
                                widget.post['id'],
                                'post',
                              );
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Row(
                                      children: [
                                        const Icon(
                                          Icons.check_circle_outline,
                                          color: C.brand,
                                          size: 18,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            'Post hidden. You will see fewer posts like this.',
                                            style: dm(sz: 13, c: C.text),
                                          ),
                                        ),
                                      ],
                                    ),
                                    backgroundColor: const Color(0xFF131923),
                                    behavior: SnackBarBehavior.floating,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                );
                              }
                            },
                          ),
                          _menuItem(
                            'Report',
                            Icons.flag_outlined,
                            color: Colors.redAccent,
                            onTap: () {
                              Navigator.pop(context);
                              final postId = widget.post['id']?.toString();
                              if (postId != null) {
                                _showReportReasonsDialog(postId);
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _menuItem(
    String label,
    IconData icon, {
    Color? color,
    bool isAccent = false,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(
              icon,
              size: 18,
              color: color ?? (isAccent ? const Color(0xFF00E5FF) : C.sub),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: dm(
                  sz: 13,
                  c: color ?? (isAccent ? const Color(0xFF00E5FF) : C.text),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSoundMarqueeRow() {
    final title = _track?.title ?? 'Official Sound';
    final artist = _track?.artistName ?? '';
    final platform = _track?.distributorLabel;

    return GestureDetector(
      onTap: _goToSoundHub,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.55),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withOpacity(0.12)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.music_note_rounded, size: 13, color: Color(0xFF00E5FF)),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                artist.isNotEmpty ? '$title • $artist' : title,
                style: const TextStyle(
                  fontSize: 11,
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (platform != null) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                decoration: BoxDecoration(
                  color: const Color(0xFF00E5FF).withOpacity(0.18),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  platform,
                  style: const TextStyle(
                    fontSize: 9,
                    color: Color(0xFF00E5FF),
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildRotatingDisc() {
    final artUrl = _track?.albumArtUrl;
    return RotationTransition(
      turns: _discController,
      child: Container(
        width: 42,
        height: 42,
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const SweepGradient(
            colors: [Colors.black, Colors.grey, Colors.black],
          ),
          border: Border.all(color: C.dim, width: 2),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.5),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: const BoxDecoration(
            color: Colors.black,
            shape: BoxShape.circle,
          ),
          child: artUrl != null && artUrl.isNotEmpty
              ? Image.network(
                  artUrl,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Icon(Icons.music_note, color: C.text, size: 14),
                )
              : Icon(Icons.music_note, color: C.text, size: 14),
        ),
      ),
    );
  }

  Widget _buildGalleryViewer(List<String> urls) {
    return PageView.builder(
      scrollDirection: Axis.horizontal,
      itemCount: urls.length,
      itemBuilder: (context, i) => Image.network(
        urls[i],
        fit: BoxFit.contain,
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return Center(
            child: CircularProgressIndicator(strokeWidth: 2, color: C.dim),
          );
        },
      ),
    );
  }

  Widget _buildMiniBuyCard(Map<String, dynamic> listing) {
    final url = _primaryListingImageUrl(listing);
    final price = num.tryParse(listing['price']?.toString() ?? '0') ?? 0;

    return GestureDetector(
      onTap: () {
        widget.state.selectedListing = listing;
        widget.state.showCheckoutOverlay = true;
        widget.state.notify();
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: C.text.withOpacity(0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: C.dim),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    width: 30,
                    height: 30,
                    color: C.text.withOpacity(0.05),
                    child: url != null && url.isNotEmpty
                        ? Image.network(
                            url,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stack) => Icon(
                              Icons.shopping_bag_outlined,
                              color: C.dim,
                              size: 14,
                            ),
                          )
                        : Icon(
                            Icons.shopping_bag_outlined,
                            color: C.dim,
                            size: 14,
                          ),
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'BUY NOW',
                      style: syne(sz: 10, w: FontWeight.w900, c: C.text, ls: 1),
                    ),
                    Text(
                      ugx(price),
                      style: dm(
                        sz: 11,
                        w: FontWeight.bold,
                        c: const Color(0xFF00E5FF),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 8),
                Icon(Icons.arrow_forward_ios, color: C.dim, size: 10),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFallbackBackground() {
    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [C.cardDk, C.bg],
        ),
      ),
      child: Center(child: Icon(Icons.style_outlined, size: 100, color: C.dim)),
    );
  }
}

// ── UI HELPERS ─────────────────────────────────────────────────────────────

class PillarVsync extends TickerProvider {
  final TickerProvider tp;
  PillarVsync(this.tp);
  @override
  Ticker createTicker(TickerCallback onTick) => tp.createTicker(onTick);
}

// ── Shop Reel Item ────────────────────────────────────────────────────────
class _ShopReelItem extends StatefulWidget {
  final Map<String, dynamic> listing;
  final AppState state;
  const _ShopReelItem({required this.listing, required this.state});

  @override
  State<_ShopReelItem> createState() => _ShopReelItemState();
}

class _ShopReelItemState extends State<_ShopReelItem>
    with TickerProviderStateMixin {
  final GlobalKey<NecxaVideoPlayerState> _videoKey =
      GlobalKey<NecxaVideoPlayerState>();
  VideoPlayerController? _activeVideoController;
  bool _buyPanelVisible = false;
  Timer? _buyPanelTimer;

  bool _isLiked = false;
  int _likesCount = 0;
  int _commentsCount = 0;

  // New Bubble States
  bool _isExpanded = false;
  bool _isDescExpanded = false;
  late AnimationController _pulseController;
  late AnimationController _expandController;
  Timer? _collapseTimer;

  @override
  void initState() {
    super.initState();
    _isLiked =
        widget.listing['is_liked'] == true || widget.listing['is_liked'] == 1;
    _likesCount = widget.listing['likes_count'] ?? 0;
    _commentsCount = widget.listing['comments_count'] ?? 0;

    // 🚀 CLEVER LOADING: Delay the buy panel by 4s to save data and focus on media
    _buyPanelTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _buyPanelVisible = true);
    });

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);

    _expandController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
  }

  @override
  void didUpdateWidget(covariant _ShopReelItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.listing['id'] != widget.listing['id']) {
      _activeVideoController = null;
      _isDescExpanded = false;
      _buyPanelTimer?.cancel();
      _buyPanelVisible = false;
      // Restart 4s attention timer for newly swiped product
      _buyPanelTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _buyPanelVisible = true);
      });
    }
    _isLiked =
        widget.listing['is_liked'] == true || widget.listing['is_liked'] == 1;
    _likesCount = (widget.listing['likes_count'] as num?)?.toInt() ?? 0;
    _commentsCount = (widget.listing['comments_count'] as num?)?.toInt() ?? 0;
  }

  void _toggleExpanded() {
    setState(() {
      _isExpanded = !_isExpanded;
      if (_isExpanded) {
        _expandController.forward();
        _startCollapseTimer();
      } else {
        _expandController.reverse();
        _collapseTimer?.cancel();
      }
    });
  }

  void _startCollapseTimer() {
    _collapseTimer?.cancel();
    _collapseTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _isExpanded) {
        setState(() {
          _isExpanded = false;
          _expandController.reverse();
        });
      }
    });
  }

  @override
  void dispose() {
    _buyPanelTimer?.cancel();
    _pulseController.dispose();
    _expandController.dispose();
    _collapseTimer?.cancel();
    super.dispose();
  }

  void _togglePlayPause() {
    if (_videoKey.currentState != null) {
      _videoKey.currentState!.togglePlay();
    }
  }

  Future<void> _handleLike() async {
    if (widget.state.user == null) return;
    final wasLiked = _isLiked;
    final oldLikesCount = _likesCount;
    setState(() {
      _isLiked = !wasLiked;
      _likesCount += _isLiked ? 1 : -1;
      if (_likesCount < 0) _likesCount = 0;
    });

    try {
      await widget.state.social.toggleReaction(
        widget.listing['id'],
        targetType: 'listing',
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLiked = wasLiked;
          _likesCount = oldLikesCount;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // 🚀 FILM HUB: Background always prioritizes the main media_url (Video/Reel)
    // Using explicit backend path if available
    final photos = (widget.listing['photos'] is String)
        ? (jsonDecode(widget.listing['photos']) as List? ?? [])
        : (widget.listing['photos'] as List? ?? []);
    final firstPhoto = photos.isNotEmpty ? photos[0] : null;

    final mediaUrl =
        widget.listing['media_url'] ??
        widget.listing['film_hub_content'] ??
        (widget.listing['hls_url'] ?? widget.listing['video_url']) ??
        firstPhoto;
    final price = widget.listing['price'] ?? 0;
    final title = widget.listing['title'] ?? 'Luxury Shard';
    final description = widget.listing['description'] ?? '';
    final rawProf = widget.listing['profiles'] ?? widget.listing['lister'];
    final prof = (rawProf is List && rawProf.isNotEmpty)
        ? rawProf[0]
        : (rawProf is Map ? rawProf : null);
    final vendorName = NecxaUser.name(prof ?? widget.listing);

    return Stack(
      fit: StackFit.expand,
      children: [
        // 1. ADAPTIVE BACKGROUND (Blurred Cover)
        if (mediaUrl != null && mediaUrl.isNotEmpty)
          Stack(
            fit: StackFit.expand,
            children: [
              Image.network(
                mediaUrl,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stack) => _buildFallback(),
              ),
              ClipRect(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                  child: Container(color: const Color(0x660A0F2C)),
                ),
              ),
              Container(color: Colors.black45),
            ],
          ),

        // 2. MAIN CONTENT LAYER (Actual Ratio - Contain)
        if (mediaUrl != null && mediaUrl.isNotEmpty)
          Center(
            child:
                (widget.listing['media_type'] == 'video' ||
                    mediaUrl.toLowerCase().contains('.mp4') ||
                    mediaUrl.toLowerCase().contains('.mov') ||
                    mediaUrl.toLowerCase().contains('.m3u8'))
                ? NecxaVideoPlayer(
                    key: _videoKey,
                    url: mediaUrl,
                    adaptive:
                        true, // 🚀 FILM HUB: Always use original aspect ratio
                    lowDataMode: widget.state.isDataSaverMode || DeviceHealthService.instance.isBatterySaverActive,
                    state: widget.state,
                    onControllerReady: (ctrl) {
                      if (mounted) {
                        setState(() => _activeVideoController = ctrl);
                      }
                    },
                  )
                : Image.network(
                    mediaUrl,
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stack) =>
                        const SizedBox.shrink(),
                  ),
          )
        else
          _buildFallback(),

        // 3. Clean Mode & Play/Pause Listener (DEAD SPACE ONLY)
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onLongPress: () {
            widget.state.isFeedCleanMode = true;
            widget.state.notify();
            Future.delayed(const Duration(seconds: 3), () {
              widget.state.isFeedCleanMode = false;
              widget.state.notify();
            });
          },
          onTap: () {
            if (widget.state.isFeedCleanMode) {
              widget.state.isFeedCleanMode = false;
              widget.state.notify();
              _togglePlayPause();
            } else {
              _togglePlayPause();
            }
          },
          child: Container(color: Colors.transparent),
        ),

        // 4. OVERLAY GRADIENT
        AnimatedOpacity(
          opacity: widget.state.isFeedCleanMode ? 0.0 : 1.0,
          duration: const Duration(milliseconds: 300),
          child: IgnorePointer(
            ignoring: true,
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black26, Colors.transparent, Colors.black],
                ),
              ),
            ),
          ),
        ),

        // 5. SIDE ACTION HUB (RIGHT)
        Positioned(
          right: 16,
          bottom: MediaQuery.of(context).padding.bottom + 200,
          child: AnimatedOpacity(
            opacity: widget.state.isFeedCleanMode ? 0.0 : 1.0,
            duration: const Duration(milliseconds: 300),
            child: IgnorePointer(
              ignoring: widget.state.isFeedCleanMode,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _shopAction(
                    icon: _isLiked ? Icons.favorite : Icons.favorite_outline,
                    label: kNum(_likesCount),
                    iconColor: _isLiked ? Colors.redAccent : C.text,
                    onTap: _handleLike,
                  ),
                  const SizedBox(height: 16),
                  _shopAction(
                    icon: Icons.chat_bubble_outline,
                    label: kNum(_commentsCount),
                    onTap: () =>
                        _showCommentSheet(context, widget.listing['id']),
                  ),
                  const SizedBox(height: 16),
                  _shopAction(
                    icon: Icons.message_outlined,
                    label: 'Chat',
                    iconColor: const Color(0xFF00E5FF),
                    onTap: () {
                      final authorId =
                          widget.listing['author_id'] ??
                          widget.listing['user_id'] ??
                          widget.listing['lister_id'];
                      if (authorId != null) {
                        final vendorName =
                            NecxaUser.name(widget.listing);
                        final vendorAvatar = widget.listing['lister_avatar'];
                        final title = widget.listing['title'] ?? 'your item';

                        widget.state.openCreatorChat(
                          authorId,
                          vendorName,
                          vendorAvatar,
                          initialContextText: "Hi! I am interested in: $title",
                          context: 'vendor',
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 16),
                  ListenableBuilder(
                    listenable: widget.state,
                    builder: (context, _) {
                      final totalGifts =
                          ((widget.listing['gifts_count'] as num?)?.toInt() ??
                              0) +
                          widget.state.giftCountDeltaFor(
                            widget.listing['id']?.toString(),
                          );
                      return _shopAction(
                        icon: Icons.card_giftcard,
                        label: totalGifts > 0 ? kNum(totalGifts) : 'Gift',
                        iconColor: Colors.amberAccent,
                        onTap: () {
                          if (authorId == widget.state.user?.id) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'You cannot send a gift to yourself.',
                                ),
                              ),
                            );
                            return;
                          }
                          widget.state.targetProfileId = authorId;
                          widget.state.listingId = widget.listing['id'];
                          widget.state.giftContextType = 'listing';
                          widget.state.giftReceiverName = vendorName;
                          widget.state.showGiftFloat = true;
                          widget.state.notify();
                        },
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  _shopAction(
                    icon: Icons.star_outline,
                    label: 'Reviews',
                    iconColor: Colors.orangeAccent,
                    onTap: () => _showReviewSheet(context),
                  ),
                  const SizedBox(height: 16),
                  _shopAction(
                    icon: Icons.share_outlined,
                    label: 'Share',
                    onTap: () async {
                      final title = widget.listing['title'] ?? 'Luxury Product';
                      final sku = widget.listing['sku'] ?? 'sku';
                      final url =
                          "https://app.necxa.uk/listing/${widget.listing['id']}?sku=$sku";
                      // External Share Linkage
                      debugPrint('🔗 Sharing linkage: $url');
                      await SharePlus.instance.share(
                        ShareParams(
                          text: 'View $title on NECXA\n$url',
                          subject: title.toString(),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),

        // 5. UNIFIED BOTTOM COMMERCE UI
        Positioned(
          left: 16,
          right: 16,
          bottom: MediaQuery.of(context).padding.bottom + 14,
          child: AnimatedOpacity(
            opacity: widget.state.isFeedCleanMode ? 0.0 : 1.0,
            duration: const Duration(milliseconds: 300),
            child: IgnorePointer(
              ignoring: widget.state.isFeedCleanMode,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 1. Creator Info Bubble + Display Name (Inline, fades when panel is expanded)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      _buildExpandableBubble(),
                      AnimatedBuilder(
                        animation: _expandController,
                        builder: (context, _) {
                          final double opacity =
                              (1.0 - _expandController.value * 2.5).clamp(
                                0.0,
                                1.0,
                              );
                          if (opacity <= 0.0) return const SizedBox.shrink();
                          return Opacity(
                            opacity: opacity,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 10),
                              child: GestureDetector(
                                onTap: () {
                                  final authorId =
                                      widget.listing['lister_id'] ??
                                      widget.listing['user_id'];
                                  if (authorId != null) {
                                    widget.state.targetProfileId = authorId;
                                    widget.state.go('public_profile');
                                  }
                                },
                                child: Text(
                                  vendorName,
                                  style: syne(
                                    sz: 14,
                                    w: FontWeight.w700,
                                    c: Colors.white,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // 2. Video Progress Scrubber Bar (Horizontal line with thumb)
                  _VideoScrubber(
                    controller:
                        _activeVideoController ??
                        _videoKey.currentState?.controller,
                  ),
                  const SizedBox(height: 10),

                  // 3. Product Title, Price & Experience Action
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      // Product Title + Price Pill
                      Expanded(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Flexible(
                              child: Text(
                                title,
                                style: syne(
                                  sz: 15,
                                  w: FontWeight.w900,
                                  c: Colors.white,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(
                                  0xFF00E5FF,
                                ).withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: const Color(
                                    0xFF00E5FF,
                                  ).withValues(alpha: 0.4),
                                  width: 0.8,
                                ),
                              ),
                              child: Text(
                                ugx(num.tryParse(price.toString()) ?? 0),
                                style: dm(
                                  sz: 13,
                                  w: FontWeight.bold,
                                  c: const Color(0xFF00E5FF),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),

                      // 👤 EXPERIENCE → Button (Immediately accessible on product view)
                      GestureDetector(
                        onTap: () {
                          NecxaExperienceSheet.show(
                            context: context,
                            listing: widget.listing,
                            state: widget.state,
                            onBuyNow: () {
                              widget.state.selectedListing = widget.listing;
                              widget.state.showCheckoutOverlay = true;
                              widget.state.notify();
                            },
                          );
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(
                              0xFF0A1324,
                            ).withValues(alpha: 0.85),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: const Color(0xFF00E5FF),
                              width: 1.3,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(
                                  0xFF00E5FF,
                                ).withValues(alpha: 0.25),
                                blurRadius: 10,
                                spreadRadius: 0.5,
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 18,
                                height: 18,
                                child: Stack(
                                  children: [
                                    const Positioned(
                                      left: 0,
                                      top: 2,
                                      child: Icon(
                                        Icons.person_outline_rounded,
                                        color: Color(0xFF00E5FF),
                                        size: 14,
                                      ),
                                    ),
                                    Positioned(
                                      right: 0,
                                      top: 0,
                                      child: Icon(
                                        Icons.auto_awesome,
                                        color: const Color(0xFF00E5FF),
                                        size: 8,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                'EXPERIENCE',
                                style: syne(
                                  sz: 11,
                                  w: FontWeight.w900,
                                  c: const Color(0xFF00E5FF),
                                  ls: 0.8,
                                ),
                              ),
                              const SizedBox(width: 4),
                              const Icon(
                                Icons.arrow_forward_rounded,
                                color: Color(0xFF00E5FF),
                                size: 14,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),

                  // 4. Product Description with '>' Expand Chevron
                  _buildShopDescriptionRow(description),

                  // 5. Smart 4s Delayed Buy Overlay (pops up only after customer gives attention)
                  AnimatedCrossFade(
                    firstChild: const SizedBox.shrink(),
                    secondChild: Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: _buildExpandedBuyPanel(context),
                    ),
                    crossFadeState: _buyPanelVisible
                        ? CrossFadeState.showSecond
                        : CrossFadeState.showFirst,
                    duration: const Duration(milliseconds: 350),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLoadingPlaceholder() {
    return Container(
      width: double.infinity,
      height: 90,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.3),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: C.text.withOpacity(0.05)),
      ),
      child: Row(
        children: [
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: C.text.withOpacity(0.05),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Center(
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Color(0xFF00E5FF),
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(width: 120, height: 10, color: C.dim),
              const SizedBox(height: 8),
              Container(width: 80, height: 10, color: C.dim),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildShopDescriptionRow(String description) {
    if (description.isEmpty) return const SizedBox.shrink();

    return GestureDetector(
      onTap: () {
        setState(() {
          _isDescExpanded = !_isDescExpanded;
        });
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Flexible(
            child: Text(
              description,
              style: dm(
                sz: 12,
                w: FontWeight.w500,
                c: Colors.white.withValues(alpha: 0.85),
              ),
              maxLines: _isDescExpanded ? null : 1,
              overflow: _isDescExpanded
                  ? TextOverflow.visible
                  : TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 6),
          Icon(
            _isDescExpanded
                ? Icons.keyboard_arrow_down_rounded
                : Icons.chevron_right_rounded,
            color: const Color(0xFF00E5FF),
            size: 16,
          ),
        ],
      ),
    );
  }

  String? get authorId =>
      widget.listing['author_id'] ??
      widget.listing['user_id'] ??
      widget.listing['lister_id'];

  Widget _buildExpandableBubble() {
    return GestureDetector(
      onTap: () {}, // Handled by children
      child: Stack(
        alignment: Alignment.centerLeft,
        clipBehavior: Clip.none,
        children: [
          // Expanded Panel (Grows from Avatar)
          SizeTransition(
            sizeFactor: _expandController,
            axis: Axis.horizontal,
            axisAlignment: -1,
            child: GestureDetector(
              onTap: () {
                _startCollapseTimer();
              },
              child: _buildExpandedPanel(),
            ),
          ),

          // Avatar (The primary toggle)
          GestureDetector(
            onTap: () {
              if (!_isExpanded) _toggleExpanded();
              _startCollapseTimer();
            },
            child: _buildAvatar(),
          ),
        ],
      ),
    );
  }

  Widget _buildAvatar() {
    // 🚀 LOCAL-FIRST: Prioritize denormalized data from SQLite
    final String photoUrl = widget.listing['lister_avatar'] ?? '';
    final String username = NecxaUser.name(widget.listing);

    return ScaleTransition(
      scale: Tween(begin: 1.0, end: 1.05).animate(
        CurvedAnimation(parent: _expandController, curve: Curves.easeOut),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Glowing Pulse Ring
          ScaleTransition(
            scale: Tween(begin: 0.9, end: 1.2).animate(_pulseController),
            child: FadeTransition(
              opacity: Tween(begin: 0.6, end: 0.0).animate(_pulseController),
              child: Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xFF00E5FF),
                ),
              ),
            ),
          ),

          // Outer Ring
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFF00E5FF), width: 1.5),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x3300E5FF),
                  blurRadius: 8,
                  spreadRadius: 1,
                ),
              ],
            ),
          ),

          // Actual Avatar
          GestureDetector(
            onTap: () {
              if (_isExpanded) {
                if (authorId != null) {
                  widget.state.targetProfileId = authorId;
                  widget.state.go('public_profile');
                }
              } else {
                _toggleExpanded();
              }
            },
            child: CircleAvatar(
              radius: 21,
              backgroundColor: const Color(0xFF0A0F2C),
              backgroundImage: NetworkImage(photoUrl),
              child: null,
            ),
          ),

          // Professional Follow Button (+)
          Positioned(
            bottom: -2,
            child: ListenableBuilder(
              listenable: widget.state,
              builder: (context, _) {
                final isFollowed =
                    authorId != null &&
                    widget.state.followed.contains(authorId);

                return AnimatedScale(
                  scale: (isFollowed || authorId == widget.state.user?.id)
                      ? 0.0
                      : 1.0,
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutBack,
                  child: GestureDetector(
                    onTap: () {
                      if (authorId != null) {
                        widget.state.toggleFollow(authorId!);
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Color(0xFF00E5FF),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(color: Colors.black26, blurRadius: 4),
                        ],
                      ),
                      child: Icon(Icons.add, color: Colors.black, size: 14),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExpandedPanel() {
    final rawProf = widget.listing['profiles'] ?? widget.listing['lister'];
    final prof = (rawProf is List && rawProf.isNotEmpty)
        ? rawProf[0]
        : (rawProf is Map ? rawProf : null);
    final username = NecxaUser.name(prof ?? widget.listing);

    return Container(
      height: 46,
      margin: const EdgeInsets.only(left: 20),
      padding: const EdgeInsets.fromLTRB(28, 4, 12, 4),
      constraints: const BoxConstraints(maxWidth: 240),
      decoration: BoxDecoration(
        color: const Color(0xFF0A0F2C).withOpacity(0.5),
        borderRadius: BorderRadius.circular(23),
        border: Border.all(color: C.text.withOpacity(0.08)),
        boxShadow: [
          BoxShadow(color: Colors.black.withOpacity(0.2), blurRadius: 15),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // User Info
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      username,
                      style: syne(sz: 13, w: FontWeight.bold, c: C.text),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),

              // Follow Button
              FollowSyncButton(
                state: widget.state,
                targetUserId: authorId ?? '',
                compact: true,
                onToggled: _startCollapseTimer,
              ),

              const SizedBox(width: 8),

              // Creator Chat
              GestureDetector(
                onTap: () {
                  _startCollapseTimer();
                  if (authorId != null) {
                    final title = widget.listing['title'] ?? 'your item';
                    widget.state.openCreatorChat(
                      authorId!,
                      username,
                      prof?['photo_url'] ?? prof?['avatar_url'],
                      initialContextText: "Hi! I am interested in: $title",
                      context: 'vendor',
                    );
                  }
                },
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: C.text.withOpacity(0.1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.chat_bubble_outline_rounded,
                    color: Color(0xFF00E5FF),
                    size: 16,
                  ),
                ),
              ),

              const SizedBox(width: 8),

              // Global Mute Toggle (Sync)
              ListenableBuilder(
                listenable: widget.state,
                builder: (context, _) {
                  return GestureDetector(
                    onTap: () {
                      _startCollapseTimer();
                      widget.state.setGlobalMute(!widget.state.isGlobalMuted);
                    },
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: widget.state.isGlobalMuted
                            ? Colors.redAccent.withOpacity(0.2)
                            : C.text.withOpacity(0.1),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        widget.state.isGlobalMuted
                            ? Icons.volume_off
                            : Icons.volume_up,
                        color: widget.state.isGlobalMuted
                            ? Colors.redAccent
                            : const Color(0xFF00E5FF),
                        size: 16,
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedBuyPanel(BuildContext context) {
    // 🚀 MINIATURES: Strictly use photos or fallback to thumbnail_url (Never the main video)
    // Guard: SQLite rows not read through getCachedListings() may still hold a raw JSON string.
    final url = _primaryListingImageUrl(widget.listing);
    final price = widget.listing['price'] ?? 0;
    final title = widget.listing['title'] ?? 'Product';

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Colors.black.withOpacity(0.5),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: C.dim),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  width: 60,
                  height: 60,
                  color: C.text.withOpacity(0.05),
                  child: url != null && url.isNotEmpty
                      ? Image.network(
                          url,
                          fit: BoxFit.cover,
                          cacheWidth:
                              120, // Internal Converter: Force 2x scaling for 60px display
                          cacheHeight: 120,
                          loadingBuilder: (context, child, progress) {
                            if (progress == null) return child;
                            return Center(
                              child: CircularProgressIndicator(
                                strokeWidth: 1,
                                color: C.text.withOpacity(0.2),
                              ),
                            );
                          },
                          errorBuilder: (context, error, stack) => Center(
                            child: Icon(
                              Icons.shopping_bag_outlined,
                              color: C.dim,
                              size: 20,
                            ),
                          ),
                        )
                      : Center(
                          child: Icon(
                            Icons.shopping_bag_outlined,
                            color: C.dim,
                            size: 20,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: syne(sz: 13, w: FontWeight.w900, c: C.text),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      ugx(num.tryParse(price.toString()) ?? 0),
                      style: dm(
                        sz: 14,
                        w: FontWeight.bold,
                        c: const Color(0xFF00E5FF),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'SKU: ${widget.listing['sku'] ?? 'N/A'}',
                      style: dm(sz: 9, c: C.dim),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () {
                  widget.state.selectedListing = widget.listing;
                  widget.state.showCheckoutOverlay = true;
                  widget.state.notify();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: C.text,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(color: C.text.withOpacity(0.2), blurRadius: 10),
                    ],
                  ),
                  child: Text(
                    'Buy Now',
                    style: syne(sz: 11, w: FontWeight.w900, c: Colors.black),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _shopAction({
    required IconData icon,
    required String label,
    Color? iconColor,
    required VoidCallback onTap,
  }) {
    final activeColor = iconColor ?? C.text;
    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              Icon(Icons.circle, color: Colors.transparent, size: 34),
              Icon(icon, color: activeColor, size: 22),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            label.toUpperCase(),
            style: syne(sz: 10, w: FontWeight.w800, c: C.text, ls: 0.5),
          ),
        ],
      ),
    );
  }

  Widget _buildFallback() => Container(
    color: C.cardDk,
    child: Center(
      child: Icon(Icons.shopping_cart_outlined, size: 80, color: C.dim),
    ),
  );

  void _showCommentSheet(BuildContext context, String postId) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _CommentSheet(
        post: widget.listing,
        state: widget.state,
        targetType: 'listing',
      ),
    );
  }

  void _showReviewSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) =>
          _ReviewSheet(listing: widget.listing, state: widget.state),
    );
  }
}

// ── Comment Sheet ─────────────────────────────────────────────────────────
class _CommentSheet extends StatefulWidget {
  final Map<String, dynamic> post;
  final AppState state;
  final String? targetId;
  final String targetType;
  const _CommentSheet({
    required this.post,
    required this.state,
    this.targetId,
    this.targetType = 'post',
  });

  @override
  State<_CommentSheet> createState() => _CommentSheetState();
}

class _CommentSheetState extends State<_CommentSheet> {
  static const List<String> _quickEmojis = [
    '🔥',
    '❤️',
    '😂',
    '🙌',
    '👏',
    '💯',
    '👑',
  ];

  static const List<String> _starterChips = [
    '🔥 Love this',
    '👏 Great vibe',
    '✨ Looks amazing',
    '❓ Quick question',
  ];

  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _inputFocusNode = FocusNode();

  bool _sending = false;
  bool _initialLoading = true;
  bool _loadError = false;
  CommentSortMode _sortMode = CommentSortMode.top;
  List<Map<String, dynamic>> _comments = [];
  final Set<String> _expandedThreadIds = <String>{};

  // Active 1-level reply target
  String? _replyParentId;
  String? _replyToUserId;
  String? _replyToUserName;

  // Cache resolved identities to avoid redundant lookups in same session
  static final Map<String, Map<String, dynamic>> _identityCache = {};

  String get _entityId =>
      (widget.targetId ?? widget.post['id'])?.toString() ?? '';

  String? get _creatorId =>
      (widget.post['author_id'] ??
              widget.post['lister_id'] ??
              widget.post['user_id'])
          ?.toString();

  String get _creatorName => NecxaUser.name(widget.post);

  bool get _viewerIsCreator {
    final uid = widget.state.user?.id;
    final cid = _creatorId;
    return uid != null && cid != null && uid.toLowerCase() == cid.toLowerCase();
  }

  @override
  void initState() {
    super.initState();
    _loadCachedThenRemote();
  }

  Future<void> _loadCachedThenRemote() async {
    try {
      final cached = await widget.state.social.fetchComments(
        _entityId,
        targetType: widget.targetType,
        forceRefresh: false,
      );
      if (!mounted) return;
      setState(() {
        _comments = cached;
        _initialLoading = cached.isEmpty;
        _loadError = false;
      });
    } catch (_) {}

    await _smartRefreshComments();
  }

  Future<void> _smartRefreshComments() async {
    try {
      final comments = await widget.state.social.fetchComments(
        _entityId,
        targetType: widget.targetType,
        forceRefresh: true,
      );
      if (!mounted) return;
      setState(() {
        _comments = comments;
        _initialLoading = false;
        _loadError = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _initialLoading = false;
        if (_comments.isEmpty) _loadError = true;
      });
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  Future<void> _postComment({
    String? overrideText,
    Map<String, dynamic>? giftBadge,
  }) async {
    final text = (overrideText ?? _ctrl.text).trim();
    if (text.isEmpty || widget.state.user == null || _entityId.isEmpty) return;

    final parentId = _replyParentId;
    final replyToUserId = _replyToUserId;
    final replyToUserName = _replyToUserName;

    setState(() => _sending = true);
    try {
      await widget.state.social.postComment(
        _entityId,
        text,
        targetType: widget.targetType,
        localPostId: widget.post['id']?.toString(),
        parentId: parentId,
        replyToUserId: replyToUserId,
        replyToUserName: replyToUserName,
        giftBadge: giftBadge,
      );
      if (overrideText == null) _ctrl.clear();
      if (parentId != null) {
        _expandedThreadIds.add(parentId);
      }
      _clearReplyTarget();
      final refreshedLocal = await widget.state.social.fetchComments(
        _entityId,
        targetType: widget.targetType,
        forceRefresh: false,
      );
      if (mounted) {
        setState(() => _comments = refreshedLocal);
        FocusScope.of(context).unfocus();
      }
      Future.delayed(const Duration(seconds: 1), _smartRefreshComments);
    } catch (e) {
      debugPrint('Comment Error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Comment could not be posted. Try again.'),
          ),
        );
      }
    }
    if (mounted) setState(() => _sending = false);
  }

  Future<Map<String, dynamic>?> _getIdentity(String userId) async {
    if (_identityCache.containsKey(userId)) return _identityCache[userId];
    final profile = await widget.state.social.getProfile(userId);
    if (profile != null) _identityCache[userId] = profile;
    return profile;
  }

  void _startReply(Map<String, dynamic> comment, String authorName) {
    final targetId = comment['id']?.toString() ?? '';
    if (targetId.isEmpty) return;
    final rootParentId = CommunityCommentsHelper.resolveRootParentId(
      targetId,
      _comments,
    );
    final isReplyingToNested =
        CommunityCommentsHelper.normalizedParentId(comment) != null;

    setState(() {
      _replyParentId = rootParentId;
      _replyToUserId =
          (comment['user_id'] ?? comment['author_id'])?.toString();
      _replyToUserName = authorName;
    });

    if (isReplyingToNested) {
      final mention = '@$authorName ';
      if (!_ctrl.text.startsWith(mention)) {
        _ctrl.text = '$mention${_ctrl.text}';
        _ctrl.selection = TextSelection.fromPosition(
          TextPosition(offset: _ctrl.text.length),
        );
      }
    }
    _inputFocusNode.requestFocus();
  }

  void _clearReplyTarget() {
    if (_replyParentId == null && _replyToUserName == null) return;
    setState(() {
      _replyParentId = null;
      _replyToUserId = null;
      _replyToUserName = null;
    });
  }

  void _insertEmoji(String emoji) {
    final current = _ctrl.text;
    final selection = _ctrl.selection;
    if (selection.isValid && selection.start >= 0 && selection.end >= 0) {
      final updated = current.replaceRange(
        selection.start,
        selection.end,
        emoji,
      );
      _ctrl.value = TextEditingValue(
        text: updated,
        selection: TextSelection.collapsed(
          offset: selection.start + emoji.length,
        ),
      );
    } else {
      _ctrl.text = '$current$emoji';
      _ctrl.selection = TextSelection.collapsed(offset: _ctrl.text.length);
    }
    _inputFocusNode.requestFocus();
  }

  Future<void> _toggleCommentLike(Map<String, dynamic> comment) async {
    final commentId = comment['id']?.toString() ?? '';
    if (commentId.isEmpty) return;
    if (widget.state.user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign in to like comments.')),
      );
      return;
    }

    HapticFeedback.lightImpact();
    final wasLiked = CommunityCommentsHelper.readBool(comment['is_liked']);
    final prevCount = CommunityCommentsHelper.readInt(comment['likes_count']);
    final nextLiked = !wasLiked;
    final nextCount = (prevCount + (nextLiked ? 1 : -1)).clamp(0, 999999999);
    final nextCreatorLiked = _viewerIsCreator ? nextLiked : null;

    setState(() {
      final idx = _comments.indexWhere(
        (c) => c['id']?.toString() == commentId,
      );
      if (idx != -1) {
        final updated = Map<String, dynamic>.from(_comments[idx]);
        updated['is_liked'] = nextLiked ? 1 : 0;
        updated['likes_count'] = nextCount;
        if (nextCreatorLiked != null) {
          updated['creator_liked'] = nextCreatorLiked ? 1 : 0;
        }
        _comments[idx] = updated;
      }
    });

    final synced = await widget.state.social.toggleCommentLike(
      postId: _entityId,
      commentId: commentId,
      targetType: widget.targetType,
      nextLiked: nextLiked,
      nextLikesCount: nextCount,
      nextCreatorLiked: nextCreatorLiked,
    );
    if (synced != null && mounted) {
      setState(() {
        final idx = _comments.indexWhere(
          (c) => c['id']?.toString() == commentId,
        );
        if (idx != -1) {
          final updated = Map<String, dynamic>.from(_comments[idx]);
          updated['is_liked'] = synced['is_liked'] == true ? 1 : 0;
          updated['likes_count'] =
              (synced['likes_count'] as num?)?.toInt() ?? nextCount;
          if (synced['creator_liked'] is bool) {
            updated['creator_liked'] = synced['creator_liked'] == true ? 1 : 0;
          }
          _comments[idx] = updated;
        }
      });
    }
  }

  Future<void> _togglePin(Map<String, dynamic> comment) async {
    final commentId = comment['id']?.toString() ?? '';
    if (commentId.isEmpty || !_viewerIsCreator) return;
    final currentlyPinned = CommunityCommentsHelper.readBool(
      comment['is_pinned'],
    );
    final nextPinned = !currentlyPinned;
    HapticFeedback.selectionClick();

    setState(() {
      _comments = _comments.map((c) {
        final updated = Map<String, dynamic>.from(c);
        final id = updated['id']?.toString();
        if (id == commentId) {
          updated['is_pinned'] = nextPinned ? 1 : 0;
        } else if (nextPinned) {
          updated['is_pinned'] = 0;
        }
        return updated;
      }).toList();
    });

    await widget.state.social.pinComment(
      postId: _entityId,
      commentId: commentId,
      targetType: widget.targetType,
      pinned: nextPinned,
    );
  }

  Future<void> _deleteComment(Map<String, dynamic> comment) async {
    final commentId = comment['id']?.toString() ?? '';
    if (commentId.isEmpty) return;

    setState(() {
      _comments.removeWhere(
        (c) =>
            c['id']?.toString() == commentId ||
            c['parent_id']?.toString() == commentId,
      );
    });

    await widget.state.social.deleteComment(
      postId: _entityId,
      commentId: commentId,
      targetType: widget.targetType,
      localPostId: widget.post['id']?.toString(),
    );
  }

  Future<void> _openComposerGiftPicker() async {
    final receiverId = _creatorId?.trim() ?? '';
    final senderId = widget.state.user?.id;
    if (senderId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign in before sending a gift.')),
      );
      return;
    }
    if (receiverId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Creator details are unavailable.')),
      );
      return;
    }
    if (senderId.toLowerCase() == receiverId.toLowerCase()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You cannot send a gift to yourself.')),
      );
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => LiveGiftPickerSheet(
        state: widget.state,
        receiverId: receiverId,
        receiverName: _creatorName,
        contextType: widget.targetType == 'listing'
            ? 'listing'
            : 'creator_post',
        contextId: _entityId,
        contextNote: _ctrl.text.trim().isEmpty ? null : _ctrl.text.trim(),
        onDismiss: () => Navigator.pop(ctx),
        onGiftSent: (gift, result) {
          final draft = _ctrl.text.trim();
          final message = draft.isNotEmpty
              ? draft
              : 'Sent a ${gift.name} ${gift.emoji}';
          unawaited(
            _postComment(
              overrideText: message,
              giftBadge: {
                'key': gift.id,
                'emoji': gift.emoji,
                'name': gift.name,
                'price_shs': gift.ugxValue,
              },
            ),
          );
          if (draft.isNotEmpty) {
            _ctrl.clear();
          }
        },
      ),
    );
  }

  void _openCommentAuthorProfile(String? userId) {
    final cleanId = userId?.trim();
    if (cleanId == null || cleanId.isEmpty) return;
    widget.state.targetProfileId = cleanId;
    Navigator.pop(context);
    widget.state.go('public_profile');
  }

  void _showCommentActions({
    required Map<String, dynamic> comment,
    required String authorName,
    required bool isReply,
  }) {
    final commentId = comment['id']?.toString() ?? '';
    final commentUserId =
        (comment['user_id'] ?? comment['author_id'])?.toString();
    final viewerId = widget.state.user?.id;
    final canDelete =
        viewerId != null &&
        (viewerId == commentUserId || _viewerIsCreator);
    final isPinned = CommunityCommentsHelper.readBool(comment['is_pinned']);
    final content = (comment['content'] ?? '').toString();

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF121824),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: C.dim.withOpacity(0.5),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              ListTile(
                leading: Icon(Icons.reply_rounded, color: C.text),
                title: Text('Reply to $authorName', style: dm(sz: 14, c: C.text)),
                onTap: () {
                  Navigator.pop(ctx);
                  _startReply(comment, authorName);
                },
              ),
              ListTile(
                leading: Icon(Icons.copy_rounded, color: C.text),
                title: Text('Copy comment', style: dm(sz: 14, c: C.text)),
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: content));
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Comment copied')),
                    );
                  }
                },
              ),
              if (_viewerIsCreator && !isReply)
                ListTile(
                  leading: Icon(
                    isPinned
                        ? Icons.push_pin_outlined
                        : Icons.push_pin_rounded,
                    color: Colors.amberAccent,
                  ),
                  title: Text(
                    isPinned ? 'Unpin comment' : 'Pin comment',
                    style: dm(sz: 14, c: C.text),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _togglePin(comment);
                  },
                ),
              if (canDelete)
                ListTile(
                  leading: const Icon(
                    Icons.delete_outline_rounded,
                    color: Colors.redAccent,
                  ),
                  title: Text(
                    'Delete comment',
                    style: dm(sz: 14, c: Colors.redAccent),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _deleteComment(comment);
                  },
                )
              else if (commentId.isNotEmpty)
                ListTile(
                  leading: const Icon(
                    Icons.flag_outlined,
                    color: Colors.orangeAccent,
                  ),
                  title: Text(
                    'Report comment',
                    style: dm(sz: 14, c: Colors.orangeAccent),
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await widget.state.social.reportContent(
                      commentId,
                      'comment',
                      'Inappropriate comment',
                      details: content,
                    );
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Thanks. Comment reported for review.'),
                        ),
                      );
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final threads = CommunityCommentsHelper.organizeThreads(
      _comments,
      sortMode: _sortMode,
    );
    final totalCount = _comments.length;

    return DraggableScrollableSheet(
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.95,
      builder: (_, scrollController) => Container(
        decoration: BoxDecoration(
          color: const Color(0xFF0D121B),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          border: Border.all(color: C.text.withOpacity(0.1)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: C.dim.withOpacity(0.6),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Text(
                    'Comments',
                    style: syne(sz: 18, w: FontWeight.w800, c: C.text),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: C.brand.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      kNum(totalCount),
                      style: dm(sz: 12, w: FontWeight.w700, c: C.brand),
                    ),
                  ),
                  const Spacer(),
                  _sortChip('Top', CommentSortMode.top),
                  const SizedBox(width: 6),
                  _sortChip('Newest', CommentSortMode.newest),
                  const SizedBox(width: 6),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    tooltip: 'Close',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.close_rounded, color: C.dim, size: 20),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Divider(height: 1, color: C.text.withOpacity(0.06)),
            Expanded(
              child: _buildBody(threads, scrollController),
            ),
            _buildInput(),
          ],
        ),
      ),
    );
  }

  Widget _sortChip(String label, CommentSortMode mode) {
    final active = _sortMode == mode;
    return GestureDetector(
      onTap: () {
        if (_sortMode == mode) return;
        HapticFeedback.selectionClick();
        setState(() => _sortMode = mode);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active ? C.brand.withOpacity(0.2) : C.text.withOpacity(0.05),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active ? C.brand.withOpacity(0.6) : C.text.withOpacity(0.08),
          ),
        ),
        child: Text(
          label,
          style: dm(
            sz: 12,
            w: active ? FontWeight.w700 : FontWeight.w500,
            c: active ? C.brand : C.dim,
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    List<CommentThreadNode> threads,
    ScrollController scrollController,
  ) {
    if (_initialLoading) {
      return ListView.builder(
        controller: scrollController,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        itemCount: 5,
        itemBuilder: (_, __) => _buildSkeletonRow(),
      );
    }

    if (_loadError && threads.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Comments could not be loaded.', style: dm(sz: 13, c: C.dim)),
            const SizedBox(height: 8),
            IconButton(
              onPressed: _loadCachedThenRemote,
              tooltip: 'Retry',
              icon: const Icon(Icons.refresh_rounded, color: C.brand),
            ),
          ],
        ),
      );
    }

    if (threads.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: C.brand.withOpacity(0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.chat_bubble_outline_rounded,
                  color: C.brand,
                  size: 28,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'No comments yet',
                style: syne(sz: 16, w: FontWeight.w700, c: C.text),
              ),
              const SizedBox(height: 6),
              Text(
                'Start the conversation or tap a quick starter below.',
                textAlign: TextAlign.center,
                style: dm(sz: 13, c: C.dim),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: _starterChips
                    .map(
                      (chip) => ActionChip(
                        backgroundColor: C.text.withOpacity(0.06),
                        side: BorderSide(color: C.text.withOpacity(0.1)),
                        label: Text(chip, style: dm(sz: 12, c: C.text)),
                        onPressed: _sending
                            ? null
                            : () => _postComment(overrideText: chip),
                      ),
                    )
                    .toList(),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      color: C.brand,
      onRefresh: _smartRefreshComments,
      child: ListView.builder(
        controller: scrollController,
        itemCount: threads.length,
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
        itemBuilder: (context, i) => _buildThreadNode(threads[i]),
      ),
    );
  }

  Widget _buildSkeletonRow() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: C.text.withOpacity(0.07),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 110,
                  height: 10,
                  decoration: BoxDecoration(
                    color: C.text.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  height: 12,
                  decoration: BoxDecoration(
                    color: C.text.withOpacity(0.05),
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  width: 180,
                  height: 12,
                  decoration: BoxDecoration(
                    color: C.text.withOpacity(0.05),
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildThreadNode(CommentThreadNode node) {
    final rootId = node.root['id']?.toString() ?? '';
    final replies = node.replies;
    final isExpanded =
        replies.length <= 2 || _expandedThreadIds.contains(rootId);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildResolvedCommentRow(node.root, isReply: false),
        if (replies.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 26, bottom: 12),
            child: Container(
              padding: const EdgeInsets.only(left: 14),
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(
                    color: C.text.withOpacity(0.12),
                    width: 1.5,
                  ),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (isExpanded)
                    for (final reply in replies)
                      _buildResolvedCommentRow(reply, isReply: true),
                  if (replies.length > 2)
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          if (_expandedThreadIds.contains(rootId)) {
                            _expandedThreadIds.remove(rootId);
                          } else {
                            _expandedThreadIds.add(rootId);
                          }
                        });
                      },
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          isExpanded
                              ? 'Hide replies'
                              : 'View ${replies.length} replies',
                          style: dm(sz: 12, w: FontWeight.w700, c: C.brand),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildResolvedCommentRow(
    Map<String, dynamic> c, {
    required bool isReply,
  }) {
    final iden = c['metadata']?['identity'] ?? c['identity'];
    if (iden != null) {
      return _buildCommentRow(
        comment: c,
        name: (iden['user_name'] ?? 'Necxa User').toString(),
        avatar: iden['user_avatar']?.toString(),
        isVerified: iden['is_verified'] == true,
        isReply: isReply,
      );
    }

    final cachedName = c['user_name']?.toString();
    if (cachedName != null && cachedName.isNotEmpty) {
      return _buildCommentRow(
        comment: c,
        name: cachedName,
        avatar: c['user_avatar']?.toString(),
        isVerified: false,
        isReply: isReply,
      );
    }

    final commentUserId = c['user_id'] ?? c['author_id'];
    return FutureBuilder<Map<String, dynamic>?>(
      future: commentUserId == null
          ? Future.value(null)
          : _getIdentity(commentUserId.toString()),
      builder: (context, profSnap) {
        final prof = profSnap.data;
        final cUsername =
            prof?['display_name']?.toString() ?? 'Necxa User';
        final cAvatar = prof?['photo_url']?.toString();

        return _buildCommentRow(
          comment: c,
          name: cUsername,
          avatar: cAvatar,
          isVerified: false,
          isReply: isReply,
        );
      },
    );
  }

  Widget _buildCommentRow({
    required Map<String, dynamic> comment,
    required String name,
    required String? avatar,
    required bool isVerified,
    required bool isReply,
  }) {
    final commentUserId =
        (comment['user_id'] ?? comment['author_id'])?.toString();
    final isCreatorComment =
        _creatorId != null &&
        commentUserId != null &&
        _creatorId!.toLowerCase() == commentUserId.toLowerCase();
    final content = (comment['content'] ?? '').toString();
    final createdAt = comment['created_at'];
    final timeAgo = CommunityCommentsHelper.formatRelativeTime(createdAt);
    final isPending = comment['sync_status'] == 'pending';
    final isPinned = CommunityCommentsHelper.readBool(comment['is_pinned']);
    final isLiked = CommunityCommentsHelper.readBool(comment['is_liked']);
    final creatorLiked = CommunityCommentsHelper.readBool(
      comment['creator_liked'],
    );
    final likesCount = CommunityCommentsHelper.readInt(comment['likes_count']);
    final giftBadge = CommunityCommentsHelper.parseGiftBadge(comment);

    final rowContent = Padding(
      padding: EdgeInsets.only(bottom: isReply ? 12 : 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: () => _openCommentAuthorProfile(commentUserId),
            child: Container(
              padding: const EdgeInsets.all(1.5),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: giftBadge != null
                      ? Colors.amberAccent
                      : C.brand.withOpacity(0.35),
                  width: giftBadge != null ? 1.5 : 1,
                ),
              ),
              child: CircleAvatar(
                radius: isReply ? 14 : 17,
                backgroundColor: C.text.withOpacity(0.06),
                backgroundImage: avatar != null && avatar.isNotEmpty
                    ? NetworkImage(avatar)
                    : null,
                child: avatar == null || avatar.isEmpty
                    ? Text(
                        name.isEmpty ? 'N' : name[0].toUpperCase(),
                        style: dm(
                          sz: isReply ? 11 : 12,
                          w: FontWeight.bold,
                          c: C.brand,
                        ),
                      )
                    : null,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isPinned && !isReply)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.push_pin_rounded,
                          size: 12,
                          color: Colors.amberAccent,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Pinned by creator',
                          style: dm(
                            sz: 11,
                            w: FontWeight.w700,
                            c: Colors.amberAccent,
                          ),
                        ),
                      ],
                    ),
                  ),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 2,
                  children: [
                    GestureDetector(
                      onTap: () => _openCommentAuthorProfile(commentUserId),
                      child: Text(
                        name,
                        style: dm(sz: 13, w: FontWeight.w800, c: C.sub),
                      ),
                    ),
                    if (isVerified)
                      const Icon(
                        Icons.verified,
                        size: 12,
                        color: Color(0xFF00E5FF),
                      ),
                    if (isCreatorComment)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: C.brand.withOpacity(0.18),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'Creator',
                          style: dm(sz: 10, w: FontWeight.w700, c: C.brand),
                        ),
                      ),
                    if (timeAgo.isNotEmpty)
                      Text(timeAgo, style: dm(sz: 11, c: C.dim)),
                    if (isPending)
                      Tooltip(
                        message: 'Sending...',
                        child: Icon(
                          Icons.schedule_rounded,
                          size: 12,
                          color: C.dim,
                        ),
                      ),
                  ],
                ),
                if (giftBadge != null) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.amber.withOpacity(0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: Colors.amberAccent.withOpacity(0.45),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          (giftBadge['emoji'] ?? '🎁').toString(),
                          style: const TextStyle(fontSize: 14),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Gifted ${giftBadge['name'] ?? 'Gift'}',
                          style: dm(
                            sz: 12,
                            w: FontWeight.w700,
                            c: Colors.amberAccent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 5),
                _buildRichCommentText(content),
                const SizedBox(height: 8),
                Row(
                  children: [
                    GestureDetector(
                      onTap: () => _startReply(comment, name),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          'Reply',
                          style: dm(sz: 12, w: FontWeight.w700, c: C.dim),
                        ),
                      ),
                    ),
                    if (creatorLiked) ...[
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.pinkAccent.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Liked by creator',
                          style: dm(
                            sz: 10,
                            w: FontWeight.w700,
                            c: Colors.pinkAccent,
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    GestureDetector(
                      onTap: () => _toggleCommentLike(comment),
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              isLiked
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              size: 16,
                              color: isLiked ? Colors.redAccent : C.dim,
                            ),
                            if (likesCount > 0) ...[
                              const SizedBox(width: 4),
                              Text(
                                kNum(likesCount),
                                style: dm(
                                  sz: 12,
                                  w: FontWeight.w600,
                                  c: isLiked ? Colors.redAccent : C.dim,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => _showCommentActions(
                        comment: comment,
                        authorName: name,
                        isReply: isReply,
                      ),
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 4, top: 2, bottom: 2),
                        child: Icon(
                          Icons.more_horiz_rounded,
                          size: 16,
                          color: C.dim,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final wrapped = GestureDetector(
      onDoubleTap: () => _toggleCommentLike(comment),
      onLongPress: () => _showCommentActions(
        comment: comment,
        authorName: name,
        isReply: isReply,
      ),
      child: rowContent,
    );

    if (giftBadge == null) return wrapped;

    return Container(
      margin: EdgeInsets.only(bottom: isReply ? 10 : 14),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Colors.amber.withOpacity(0.14),
            Colors.orange.withOpacity(0.05),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.amberAccent.withOpacity(0.35)),
      ),
      child: wrapped,
    );
  }

  Widget _buildRichCommentText(String content) {
    final tokens = CommunityCommentsHelper.tokenizeText(content);
    if (tokens.isEmpty) {
      return Text(
        content,
        style: dm(sz: 14, c: C.text.withOpacity(0.92), h: 1.4),
      );
    }
    return Text.rich(
      TextSpan(
        style: dm(sz: 14, c: C.text.withOpacity(0.92), h: 1.4),
        children: tokens.map((token) {
          switch (token.type) {
            case CommentTokenType.mention:
              return TextSpan(
                text: token.value,
                style: dm(
                  sz: 14,
                  w: FontWeight.w700,
                  c: const Color(0xFF00E5FF),
                  h: 1.4,
                ),
              );
            case CommentTokenType.hashtag:
              return TextSpan(
                text: token.value,
                style: dm(sz: 14, w: FontWeight.w700, c: C.brand, h: 1.4),
              );
            case CommentTokenType.text:
              return TextSpan(text: token.value);
          }
        }).toList(),
      ),
    );
  }

  Widget _buildInput() {
    return Container(
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        12,
        MediaQuery.of(context).viewInsets.bottom + 12,
      ),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.55),
        border: Border(top: BorderSide(color: C.text.withOpacity(0.08))),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_replyToUserName != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: C.brand.withOpacity(0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(Icons.reply_rounded, size: 14, color: C.brand),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Replying to $_replyToUserName',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: dm(sz: 12, w: FontWeight.w600, c: C.text),
                    ),
                  ),
                  GestureDetector(
                    onTap: _clearReplyTarget,
                    child: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: C.dim,
                    ),
                  ),
                ],
              ),
            ),
          SizedBox(
            height: 32,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _quickEmojis.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, idx) {
                final emoji = _quickEmojis[idx];
                return InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => _insertEmoji(emoji),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: C.text.withOpacity(0.06),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(emoji, style: const TextStyle(fontSize: 16)),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              IconButton(
                onPressed: _sending ? null : _openComposerGiftPicker,
                tooltip: 'Send gift',
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.card_giftcard_rounded,
                  color: Colors.amberAccent,
                  size: 22,
                ),
                style: IconButton.styleFrom(
                  backgroundColor: Colors.amberAccent.withOpacity(0.12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  focusNode: _inputFocusNode,
                  style: dm(sz: 14, c: C.text),
                  decoration: InputDecoration(
                    hintText: _replyToUserName != null
                        ? 'Write a reply...'
                        : 'Add a comment...',
                    hintStyle: dm(sz: 14, c: C.dim),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  maxLines: 4,
                  minLines: 1,
                ),
              ),
              IconButton(
                onPressed: _sending ? null : () => _postComment(),
                icon: _sending
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          color: C.brand,
                          strokeWidth: 2,
                        ),
                      )
                    : const Icon(Icons.arrow_upward_rounded, color: C.brand),
                style: IconButton.styleFrom(
                  backgroundColor: C.brand.withOpacity(0.14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Community Search Sheet (Unified Discovery) ─────────────────────────────
class _CommunitySearchSheet extends StatefulWidget {
  final AppState state;
  final int initialTab;
  const _CommunitySearchSheet({required this.state, this.initialTab = 0});

  @override
  State<_CommunitySearchSheet> createState() => _CommunitySearchSheetState();
}

enum _DiscoverCategory {
  all('All'),
  profiles('Profiles'),
  vendors('Vendors'),
  content('Content'),
  shop('Shop'),
  hashtags('Hashtags'),
  sounds('Sounds'),
  effects('Effects'),
  lives('Lives');

  final String label;
  const _DiscoverCategory(this.label);
}

class _CommunitySearchSheetState extends State<_CommunitySearchSheet> {
  final TextEditingController _ctrl = TextEditingController();
  DiscoverySearchBundle _bundle = const DiscoverySearchBundle();
  bool _loading = false;
  Timer? _searchDebounce;
  int _searchGeneration = 0;
  late _DiscoverCategory _category;

  // Shop filters
  String _tagInput = '';
  double _minPrice = 0;
  double _maxPrice = 1000000;

  @override
  void initState() {
    super.initState();
    _category = widget.initialTab == 1
        ? _DiscoverCategory.shop
        : _DiscoverCategory.all;
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  void _scheduleSearch(String query) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(
      const Duration(milliseconds: 280),
      () => _search(query),
    );
  }

  Future<void> _search(String query) async {
    final generation = ++_searchGeneration;
    final trimmed = query.trim();

    if (trimmed.isEmpty && _category != _DiscoverCategory.lives && _category != _DiscoverCategory.shop) {
      setState(() {
        _bundle = const DiscoverySearchBundle();
        _loading = false;
      });
      return;
    }

    setState(() => _loading = true);

    try {
      final tagsList = _tagInput.trim().isNotEmpty
          ? _tagInput.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList()
          : null;

      Future<List<Map<String, dynamic>>> runShopSearch(String q) =>
          widget.state.social.searchShopListings(
            q,
            tags: tagsList,
            minPrice: _minPrice > 0 ? _minPrice : null,
            maxPrice: _maxPrice < 1000000 ? _maxPrice : null,
          );

      if (trimmed.isEmpty && _category == _DiscoverCategory.lives) {
        final lives = await DiscoverySearchService.searchLives(
          '',
          fetchStreams: () => widget.state.live.getActiveStreams(),
        );
        if (!mounted || generation != _searchGeneration) return;
        setState(() => _bundle = DiscoverySearchBundle(lives: lives));
        return;
      }

      if (trimmed.isEmpty && _category == _DiscoverCategory.shop) {
        final shop = await runShopSearch('');
        if (!mounted || generation != _searchGeneration) return;
        setState(() => _bundle = DiscoverySearchBundle(shopListings: shop));
        return;
      }

      final nextBundle = await DiscoverySearchService.searchAll(
        query: trimmed,
        shopSearch: runShopSearch,
        fetchLives: () => widget.state.live.getActiveStreams(),
        excludeUserId: null,
      );
      if (!mounted || generation != _searchGeneration) return;
      setState(() => _bundle = nextBundle);
    } catch (_) {
      if (mounted && generation == _searchGeneration) {
        setState(() => _bundle = const DiscoverySearchBundle());
      }
    } finally {
      if (mounted && generation == _searchGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  void _openProfile(String userId) {
    if (userId.isEmpty) return;
    Navigator.pop(context);
    widget.state.targetProfileId = userId;
    widget.state.go('public_profile');
  }

  void _openListing(Map<String, dynamic> listing) {
    Navigator.pop(context);
    widget.state.selectedListing = listing;
    widget.state.showCheckoutOverlay = true;
    widget.state.notify();
  }

  Future<void> _openSound(MusicTrack track) async {
    Navigator.pop(context);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SoundHubScreen(
          state: widget.state,
          track: track,
        ),
      ),
    );
  }

  Future<void> _openLive(Map<String, dynamic> stream) async {
    final channelName = (stream['channel_name'] ?? stream['channel_id'] ?? stream['id'] ?? '').toString();
    if (channelName.isEmpty) return;
    final allLives = _bundle.lives;
    final idx = allLives.indexWhere(
      (s) => (s['channel_name'] ?? s['channel_id'] ?? s['id'] ?? '').toString() == channelName,
    );
    Navigator.pop(context);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LiveStudioScreen(
          state: widget.state,
          channelName: channelName,
          isHost: false,
          hostName: (stream['host_name'] ?? stream['username'] ?? 'Creator').toString(),
          hostId: (stream['host_id'] ?? stream['user_id'] ?? '').toString(),
          hostAvatar: stream['host_avatar']?.toString(),
          initialStreams: allLives.isNotEmpty ? List<Map<String, dynamic>>.from(allLives) : null,
          initialStreamIndex: idx >= 0 ? idx : null,
        ),
      ),
    );
  }

  Future<void> _openLink(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    Navigator.pop(context);
    if (uri.scheme == 'necxa') {
      final target = uri.host.isNotEmpty ? uri.host : uri.path.replaceAll('/', '');
      if (target == 'profile' && uri.queryParameters['id'] != null) {
        widget.state.targetProfileId = uri.queryParameters['id'];
        widget.state.go('public_profile');
        return;
      }
      if (target == 'shop') {
        widget.state.go('community');
        return;
      }
    }
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Widget _sectionHeader(String title, int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
      child: Row(
        children: [
          Text(
            title.toUpperCase(),
            style: syne(sz: 11, w: FontWeight.w800, c: C.brand, ls: 1.0),
          ),
          const SizedBox(width: 6),
          Text(
            '($count)',
            style: dm(sz: 11, c: C.dim),
          ),
        ],
      ),
    );
  }

  Widget _buildLinkTile(String url) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
      leading: CircleAvatar(
        radius: 20,
        backgroundColor: C.brand.withOpacity(0.16),
        child: const Icon(Icons.link_rounded, color: C.brand, size: 20),
      ),
      title: Text(
        'Open Link',
        style: syne(sz: 13, w: FontWeight.w700, c: C.text),
      ),
      subtitle: Text(
        url,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: dm(sz: 12, c: C.brand),
      ),
      trailing: Icon(Icons.open_in_new_rounded, color: C.dim, size: 16),
      onTap: () => _openLink(url),
    );
  }

  Widget _buildProfileTile(Map<String, dynamic> user, {bool vendorBadge = false}) {
    final name = resolveProfileDisplayName(user);
    final avatarUrl = user['avatar_url'] as String?;
    final username = (user['username'] ?? '').toString().trim();
    final email = (user['email'] ?? '').toString().trim();
    final isVendor = vendorBadge || user['is_agent'] == true;
    final subParts = <String>[
      if (username.isNotEmpty) '@$username',
      if (isVendor) 'Vendor / Agent',
      if (username.isEmpty && email.isNotEmpty) email,
    ];
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
      leading: CircleAvatar(
        radius: 20,
        backgroundColor: C.brand.withOpacity(0.18),
        backgroundImage: (avatarUrl != null && avatarUrl.isNotEmpty)
            ? NetworkImage(avatarUrl)
            : null,
        child: (avatarUrl == null || avatarUrl.isEmpty)
            ? Text(
                name.isNotEmpty ? name[0].toUpperCase() : '?',
                style: syne(sz: 15, w: FontWeight.bold, c: C.brand),
              )
            : null,
      ),
      title: Text(name, style: syne(sz: 13, w: FontWeight.w700, c: C.text)),
      subtitle: Text(
        subParts.isEmpty ? 'Necxa Profile' : subParts.join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: dm(sz: 12, c: isVendor ? C.gold : C.dim),
      ),
      trailing: Icon(Icons.arrow_forward_ios, color: C.dim, size: 13),
      onTap: () => _openProfile((user['id'] ?? '').toString()),
    );
  }

  Widget _buildPostTile(Map<String, dynamic> post) {
    final profile = post['profiles'] as Map<String, dynamic>? ?? {};
    final avatarUrl = profile['avatar_url'] as String?;
    final authorName = resolveProfileDisplayName(profile);
    final title = (post['title'] ?? post['content'] ?? '').toString();
    final authorId = (post['author_id'] ?? profile['id'] ?? '').toString();

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
      leading: CircleAvatar(
        radius: 20,
        backgroundColor: C.brand.withOpacity(0.2),
        backgroundImage: (avatarUrl != null && avatarUrl.isNotEmpty)
            ? NetworkImage(avatarUrl)
            : null,
        child: (avatarUrl == null || avatarUrl.isEmpty)
            ? Text(
                authorName.isNotEmpty ? authorName[0].toUpperCase() : '?',
                style: syne(sz: 15, w: FontWeight.bold, c: C.brand),
              )
            : null,
      ),
      title: Text(
        authorName,
        style: syne(sz: 13, w: FontWeight.w700, c: C.text),
      ),
      subtitle: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: dm(sz: 12, c: C.dim),
      ),
      trailing: Icon(Icons.arrow_forward_ios, color: C.dim, size: 13),
      onTap: () {
        if (authorId.isNotEmpty) {
          _openProfile(authorId);
        } else {
          Navigator.pop(context);
        }
      },
    );
  }

  Widget _buildShopTile(Map<String, dynamic> post) {
    final title = (post['title'] ?? 'Listing').toString();
    final price = post['price_ugx'] ?? post['price'] ?? 0;
    final mediaUrl = _primaryListingImageUrl(post);
    final category = (post['category'] ?? '').toString().trim();
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
      leading: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: C.card2,
          borderRadius: BorderRadius.circular(10),
          image: mediaUrl != null
              ? DecorationImage(
                  image: NetworkImage(mediaUrl),
                  fit: BoxFit.cover,
                )
              : null,
        ),
        child: mediaUrl == null
            ? Icon(Icons.shopping_bag_outlined, color: C.dim, size: 20)
            : null,
      ),
      title: Text(
        title,
        style: syne(sz: 13, w: FontWeight.w700, c: C.text),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        'UGX $price${category.isNotEmpty ? ' · $category' : ''}',
        style: dm(sz: 12, w: FontWeight.bold, c: const Color(0xFF00E5FF)),
      ),
      trailing: Icon(Icons.arrow_forward_ios, color: C.dim, size: 13),
      onTap: () => _openListing(post),
    );
  }

  Widget _buildHashtagTile(Map<String, dynamic> tagItem) {
    final tag = (tagItem['tag'] ?? '').toString();
    final count = tagItem['count'] ?? 0;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
      leading: CircleAvatar(
        radius: 20,
        backgroundColor: C.brand.withOpacity(0.14),
        child: const Icon(Icons.tag_rounded, color: C.brand, size: 20),
      ),
      title: Text('#$tag', style: syne(sz: 13, w: FontWeight.w700, c: C.text)),
      subtitle: Text('$count matching posts', style: dm(sz: 12, c: C.dim)),
      trailing: Icon(Icons.arrow_forward_ios, color: C.dim, size: 13),
      onTap: () {
        _ctrl.text = '#$tag';
        setState(() => _category = _DiscoverCategory.content);
        _search('#$tag');
      },
    );
  }

  Widget _buildSoundTile(MusicTrack track) {
    final art = track.albumArtUrl;
    final genre = (track.genre ?? '').trim();
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
      leading: CircleAvatar(
        radius: 20,
        backgroundColor: Colors.purpleAccent.withOpacity(0.18),
        backgroundImage: (art != null && art.isNotEmpty)
            ? NetworkImage(art)
            : null,
        child: (art == null || art.isEmpty)
            ? const Icon(Icons.music_note_rounded, color: Colors.purpleAccent, size: 20)
            : null,
      ),
      title: Text(track.title, style: syne(sz: 13, w: FontWeight.w700, c: C.text), maxLines: 1),
      subtitle: Text(
        '${track.artistName}${genre.isNotEmpty ? ' · $genre' : ''}',
        style: dm(sz: 12, c: C.dim),
        maxLines: 1,
      ),
      trailing: Icon(Icons.arrow_forward_ios, color: C.dim, size: 13),
      onTap: () => _openSound(track),
    );
  }

  Widget _buildEffectTile(NecxaFilterMeta effect) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
      leading: CircleAvatar(
        radius: 20,
        backgroundColor: Colors.amberAccent.withOpacity(0.16),
        child: const Icon(Icons.auto_awesome_rounded, color: Colors.amberAccent, size: 20),
      ),
      title: Text(effect.displayName, style: syne(sz: 13, w: FontWeight.w700, c: C.text)),
      subtitle: Text(
        '${effect.category} filter${(effect.description ?? '').isNotEmpty ? ' · ${effect.description}' : ''}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: dm(sz: 12, c: C.dim),
      ),
      trailing: Icon(Icons.arrow_forward_ios, color: C.dim, size: 13),
      onTap: () {
        Navigator.pop(context);
        widget.state.go('upload');
      },
    );
  }

  Widget _buildLiveTile(Map<String, dynamic> stream) {
    final title = (stream['title'] ?? 'Live Stream').toString();
    final host = (stream['host_name'] ?? stream['username'] ?? 'Creator').toString();
    final viewers = stream['viewer_count'] ?? stream['viewers'] ?? 0;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
      leading: CircleAvatar(
        radius: 20,
        backgroundColor: C.red.withOpacity(0.18),
        child: const Icon(Icons.live_tv_rounded, color: C.red, size: 20),
      ),
      title: Text(title, style: syne(sz: 13, w: FontWeight.w700, c: C.text), maxLines: 1),
      subtitle: Text('LIVE · $host · $viewers watching', style: dm(sz: 12, c: C.red)),
      trailing: Icon(Icons.arrow_forward_ios, color: C.dim, size: 13),
      onTap: () => _openLive(stream),
    );
  }

  List<Widget> _buildVisibleItems() {
    final items = <Widget>[];

    bool show(_DiscoverCategory c) =>
        _category == _DiscoverCategory.all || _category == c;

    if (_bundle.detectedLink != null && _category == _DiscoverCategory.all) {
      items.add(_sectionHeader('Link', 1));
      items.add(_buildLinkTile(_bundle.detectedLink!));
    }
    if (show(_DiscoverCategory.lives) && _bundle.lives.isNotEmpty) {
      if (_category == _DiscoverCategory.all) items.add(_sectionHeader('Live Streams', _bundle.lives.length));
      items.addAll(_bundle.lives.map(_buildLiveTile));
    }
    if (show(_DiscoverCategory.profiles) && _bundle.profiles.isNotEmpty) {
      if (_category == _DiscoverCategory.all) items.add(_sectionHeader('Profiles', _bundle.profiles.length));
      items.addAll(_bundle.profiles.map(_buildProfileTile));
    }
    if (show(_DiscoverCategory.vendors) && _bundle.vendors.isNotEmpty) {
      if (_category == _DiscoverCategory.all) items.add(_sectionHeader('Vendors', _bundle.vendors.length));
      items.addAll(_bundle.vendors.map((v) => _buildProfileTile(v, vendorBadge: true)));
    }
    if (show(_DiscoverCategory.shop) && _bundle.shopListings.isNotEmpty) {
      if (_category == _DiscoverCategory.all) items.add(_sectionHeader('Shop & Commodities', _bundle.shopListings.length));
      items.addAll(_bundle.shopListings.map(_buildShopTile));
    }
    if (show(_DiscoverCategory.content) && _bundle.posts.isNotEmpty) {
      if (_category == _DiscoverCategory.all) items.add(_sectionHeader('Content', _bundle.posts.length));
      items.addAll(_bundle.posts.map(_buildPostTile));
    }
    if (show(_DiscoverCategory.hashtags) && _bundle.hashtags.isNotEmpty) {
      if (_category == _DiscoverCategory.all) items.add(_sectionHeader('Hashtags', _bundle.hashtags.length));
      items.addAll(_bundle.hashtags.map(_buildHashtagTile));
    }
    if (show(_DiscoverCategory.sounds) && _bundle.sounds.isNotEmpty) {
      if (_category == _DiscoverCategory.all) items.add(_sectionHeader('Sounds', _bundle.sounds.length));
      items.addAll(_bundle.sounds.map(_buildSoundTile));
    }
    if (show(_DiscoverCategory.effects) && _bundle.effects.isNotEmpty) {
      if (_category == _DiscoverCategory.all) items.add(_sectionHeader('Effects & Filters', _bundle.effects.length));
      items.addAll(_bundle.effects.map(_buildEffectTile));
    }

    return items;
  }

  @override
  Widget build(BuildContext context) {
    final visibleItems = _buildVisibleItems();
    return DraggableScrollableSheet(
      initialChildSize: 0.88,
      minChildSize: 0.5,
      maxChildSize: 0.96,
      builder: (_, scrollController) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            color: const Color(0xFF0D121B).withOpacity(0.97),
            child: Column(
              children: [
                const SizedBox(height: 12),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: C.dim,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 14),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    'DISCOVER',
                    style: syne(sz: 20, w: FontWeight.w900, c: C.text),
                  ),
                ),
                const SizedBox(height: 14),

                // Search Field
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Container(
                    decoration: BoxDecoration(
                      color: C.text.withOpacity(0.07),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: C.brand.withOpacity(0.25)),
                    ),
                    child: TextField(
                      controller: _ctrl,
                      autofocus: true,
                      onChanged: _scheduleSearch,
                      onSubmitted: _search,
                      style: dm(sz: 15, c: C.text),
                      decoration: InputDecoration(
                        hintText: 'Profiles, vendors, #tags, sounds, effects, lives, links…',
                        hintStyle: dm(sz: 13, c: C.dim),
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          color: C.dim,
                          size: 18,
                        ),
                        suffixIcon: _loading
                            ? const Padding(
                                padding: EdgeInsets.all(14),
                                child: SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: C.brand,
                                  ),
                                ),
                              )
                            : (_ctrl.text.isNotEmpty
                                ? IconButton(
                                    icon: Icon(Icons.close, color: C.dim, size: 16),
                                    onPressed: () {
                                      _ctrl.clear();
                                      _search('');
                                    },
                                  )
                                : null),
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                // Category Chips
                SizedBox(
                  height: 36,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    scrollDirection: Axis.horizontal,
                    itemCount: _DiscoverCategory.values.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, i) {
                      final cat = _DiscoverCategory.values[i];
                      final selected = cat == _category;
                      return ChoiceChip(
                        label: Text(
                          cat.label,
                          style: dm(
                            sz: 12,
                            w: selected ? FontWeight.bold : FontWeight.w500,
                            c: selected ? Colors.black : C.sub,
                          ),
                        ),
                        selected: selected,
                        selectedColor: C.brand,
                        backgroundColor: C.text.withOpacity(0.06),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                        side: BorderSide(
                          color: selected ? C.brand : C.border,
                        ),
                        onSelected: (_) {
                          setState(() => _category = cat);
                          if (cat == _DiscoverCategory.lives ||
                              cat == _DiscoverCategory.shop ||
                              _ctrl.text.trim().isNotEmpty) {
                            _search(_ctrl.text);
                          }
                        },
                      );
                    },
                  ),
                ),

                // SHOP FILTERS (Only in Shop mode)
                if (_category == _DiscoverCategory.shop) ...[
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          height: 38,
                          decoration: BoxDecoration(
                            color: C.text.withOpacity(0.05),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: TextField(
                            onChanged: (v) {
                              _tagInput = v;
                              _scheduleSearch(_ctrl.text);
                            },
                            style: dm(sz: 13, c: C.text),
                            decoration: InputDecoration(
                              hintText: 'Filter by tags (e.g. fashion, electronics)',
                              hintStyle: dm(sz: 12, c: C.dim),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              border: InputBorder.none,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Price Range (UGX): ${_minPrice.toInt()} - ${_maxPrice >= 1000000 ? '1M+' : _maxPrice.toInt()}',
                          style: dm(sz: 11, w: FontWeight.bold, c: C.sub),
                        ),
                        RangeSlider(
                          values: RangeValues(_minPrice, _maxPrice),
                          min: 0,
                          max: 1000000,
                          divisions: 100,
                          activeColor: const Color(0xFF00E5FF),
                          inactiveColor: C.dim,
                          onChanged: (vals) {
                            setState(() {
                              _minPrice = vals.start;
                              _maxPrice = vals.end;
                            });
                          },
                          onChangeEnd: (_) => _search(_ctrl.text),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 8),

                // Results
                Expanded(
                  child: visibleItems.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.explore_outlined,
                                color: C.dim,
                                size: 48,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                _ctrl.text.trim().isEmpty
                                    ? 'Search profiles, vendors, shop, #hashtags, sounds, effects, lives, or paste a link'
                                    : 'No matching ${_category.label.toLowerCase()} found',
                                textAlign: TextAlign.center,
                                style: dm(sz: 13, c: C.dim),
                              ),
                            ],
                          ),
                        )
                      : ListView.builder(
                          controller: scrollController,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 4,
                          ),
                          itemCount: visibleItems.length,
                          itemBuilder: (_, i) => visibleItems[i],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReviewSheet extends StatefulWidget {
  final Map<String, dynamic> listing;
  final AppState state;
  const _ReviewSheet({required this.listing, required this.state});

  @override
  _ReviewSheetState createState() => _ReviewSheetState();
}

class _ReviewSheetState extends State<_ReviewSheet> {
  final _commerce = CommerceService();
  bool _canReview = false;
  bool _isLoading = true;
  bool _isLoadingMore = false;
  List<Map<String, dynamic>> _reviews = [];
  String? _eligibleOrderId;
  String? _nextCursor;

  @override
  void initState() {
    super.initState();
    _loadReviews();
  }

  Future<void> _loadReviews() async {
    final listingId = widget.listing['id']?.toString();
    if (listingId == null || listingId.isEmpty) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }
    try {
      final results = await Future.wait([
        _commerce.fetchReviews(listingId: listingId),
        _commerce.reviewEligibility(listingId),
      ]);
      final reviewData = results[0];
      final eligibility = results[1];
      if (!mounted) return;
      setState(() {
        _reviews = List<Map<String, dynamic>>.from(
          reviewData['reviews'] ?? const [],
        );
        _nextCursor = reviewData['nextCursor']?.toString();
        _canReview = eligibility['eligible'] == true;
        _eligibleOrderId = eligibility['orderId']?.toString();
      });
    } catch (_) {
      // Keep the review sheet usable when the network is temporarily unavailable.
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _loadMore() async {
    final listingId = widget.listing['id']?.toString();
    if (_isLoadingMore || listingId == null || _nextCursor == null) return;
    setState(() => _isLoadingMore = true);
    try {
      final data = await _commerce.fetchReviews(
        listingId: listingId,
        cursor: _nextCursor,
      );
      if (!mounted) return;
      setState(() {
        _reviews.addAll(
          List<Map<String, dynamic>>.from(data['reviews'] ?? const []),
        );
        _nextCursor = data['nextCursor']?.toString();
      });
    } finally {
      if (mounted) setState(() => _isLoadingMore = false);
    }
  }

  Future<void> _openReviewForm() async {
    final orderId = _eligibleOrderId;
    if (orderId == null) return;
    final submitted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) =>
          _SubmitCommerceReviewSheet(orderId: orderId, commerce: _commerce),
    );
    if (submitted == true) {
      setState(() {
        _isLoading = true;
        _reviews = [];
        _nextCursor = null;
      });
      await _loadReviews();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.7,
      decoration: BoxDecoration(
        color: Color(0xFF121212),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          Container(
            width: 40,
            height: 4,
            margin: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              color: C.dim,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Text(
            'VERIFIED REVIEWS',
            style: syne(sz: 14, w: FontWeight.w900, c: C.text, ls: 2),
          ),
          Divider(color: C.dim, height: 30),
          Expanded(
            child: _isLoading
                ? Center(
                    child: CircularProgressIndicator(color: Colors.amberAccent),
                  )
                : _reviews.isEmpty
                ? Center(
                    child: Text(
                      'No verified reviews yet.',
                      style: dm(c: C.dim),
                    ),
                  )
                : ListView.builder(
                    itemCount: _reviews.length,
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    itemBuilder: (context, index) {
                      final r = _reviews[index];
                      final prof = r['buyer'] ?? {};
                      final avatarUrl = prof['avatar_url']?.toString() ?? '';
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(
                                  radius: 14,
                                  backgroundImage: avatarUrl.isEmpty
                                      ? null
                                      : NetworkImage(avatarUrl),
                                  child: avatarUrl.isEmpty
                                      ? Icon(Icons.person, size: 14)
                                      : null,
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  prof['full_name'] ?? 'Buyer',
                                  style: syne(
                                    sz: 12,
                                    w: FontWeight.bold,
                                    c: C.text,
                                  ),
                                ),
                                const Spacer(),
                                Row(
                                  children: List.generate(
                                    5,
                                    (i) => Icon(
                                      Icons.star,
                                      size: 12,
                                      color: i < (r['rating'] ?? 0)
                                          ? Colors.amberAccent
                                          : C.dim,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(
                              r['comment'] ?? '',
                              style: dm(sz: 14, c: C.sub, h: 1.4),
                            ),
                            if (r['seller_response']?.toString().isNotEmpty ==
                                true) ...[
                              const SizedBox(height: 10),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: C.text.withAlpha(13),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  'Seller: ${r['seller_response']}',
                                  style: dm(sz: 12, c: C.sub),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
          ),
          if (_nextCursor != null)
            TextButton.icon(
              onPressed: _isLoadingMore ? null : _loadMore,
              icon: _isLoadingMore
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(Icons.expand_more_rounded),
              label: const Text('LOAD MORE'),
            ),
          if (_canReview)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 40),
              child: _buildPrimaryButton(
                text: 'WRITE A REVIEW',
                onPressed: _openReviewForm,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPrimaryButton({
    required String text,
    required VoidCallback onPressed,
  }) {
    return GestureDetector(
      onTap: onPressed,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: BoxDecoration(
          color: const Color(0xFF6C63FF),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF6C63FF).withOpacity(0.3),
              blurRadius: 15,
            ),
          ],
        ),
        child: Center(
          child: Text(
            text.toUpperCase(),
            style: syne(sz: 14, w: FontWeight.w900, c: C.text, ls: 1.5),
          ),
        ),
      ),
    );
  }
}

class _SubmitCommerceReviewSheet extends StatefulWidget {
  const _SubmitCommerceReviewSheet({
    required this.orderId,
    required this.commerce,
  });

  final String orderId;
  final CommerceService commerce;

  @override
  State<_SubmitCommerceReviewSheet> createState() =>
      _SubmitCommerceReviewSheetState();
}

class _SubmitCommerceReviewSheetState
    extends State<_SubmitCommerceReviewSheet> {
  final _commentController = TextEditingController();
  int _rating = 5;
  bool _submitting = false;

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final comment = _commentController.text.trim();
    if (_submitting || comment.length < 3) return;
    setState(() => _submitting = true);
    try {
      await widget.commerce.submitReview(
        orderId: widget.orderId,
        rating: _rating,
        comment: comment,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
      setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Container(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
        decoration: BoxDecoration(
          color: Color(0xFF121212),
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: C.dim,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 22),
              Text(
                'RATE YOUR PURCHASE',
                style: syne(sz: 15, w: FontWeight.w900, c: C.text),
              ),
              const SizedBox(height: 14),
              Row(
                children: List.generate(
                  5,
                  (index) => IconButton(
                    tooltip: '${index + 1} stars',
                    onPressed: () => setState(() => _rating = index + 1),
                    icon: Icon(
                      index < _rating ? Icons.star : Icons.star_border,
                      color: Colors.amberAccent,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _commentController,
                minLines: 3,
                maxLines: 6,
                maxLength: 2000,
                style: dm(c: C.text),
                decoration: InputDecoration(
                  hintText: 'Share what arrived and how the purchase went',
                  hintStyle: dm(c: C.dim),
                  filled: true,
                  fillColor: C.text.withAlpha(13),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _submitting ? null : _submit,
                  child: _submitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('PUBLISH VERIFIED REVIEW'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
