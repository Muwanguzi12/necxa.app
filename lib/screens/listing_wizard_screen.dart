import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:universal_io/io.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:geolocator/geolocator.dart';
import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import '../theme.dart';
import '../app_state.dart';
import '../services/listing_sync_service.dart';
import '../services/ai_service.dart';
import '../services/liveness_capture_service.dart';
import '../utils/error_handler.dart';
import '../utils/hold_id_camera.dart';
import '../main.dart' show cameras;

class _LivenessCapture {
  final List<File> frames;
  final List<int> captureTimestampsMs;

  const _LivenessCapture({
    required this.frames,
    required this.captureTimestampsMs,
  });
}

class _LivenessCaptureCancelled implements Exception {}

// -----------------------------------------------------------------------------
// NECXA - 7-Step Property Listing Wizard (Enhanced with ShieldSDK)
// -----------------------------------------------------------------------------
class ListingWizardScreen extends StatefulWidget {
  final AppState state;
  const ListingWizardScreen({super.key, required this.state});

  @override
  State<ListingWizardScreen> createState() => _ListingWizardState();
}

class _ListingWizardState extends State<ListingWizardScreen> {
  int _step = 0;
  bool _loading = false;
  bool _aiGenerating = false;
  bool _showStartGuide = true;
  bool _identityAdvanceScheduled = false;
  late final String _submissionIdempotencyKey;

  // -- Step 1: Basics --------------------------------------------------------
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _districtCtrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  final _agentPhoneCtrl = TextEditingController();
  final _agentWhatsappCtrl = TextEditingController();
  String _propType = 'apartment';
  String _purpose = 'rent';
  String _role = 'owner'; // 'owner' or 'agent'

  // -- Step 2: Pricing -------------------------------------------------------
  final _priceCtrl = TextEditingController();
  String _priceType = 'monthly';
  int _bedrooms = 0;
  int _bathrooms = 1;
  int _sqft = 0;
  Set<String> _amenities = {};

  // -- Step 3: Identity Shard (ShieldSDK) ------------------------------------
  String? _identityShardId;
  final List<File> _livenessTempFiles = [];

  // -- Step 4: Utility Shard --------------------------------------------------
  final _umemeCtrl = TextEditingController();
  final _nwscCtrl = TextEditingController();
  final _landBlockCtrl = TextEditingController();
  final _landPlotCtrl = TextEditingController();
  final _lc1OfficerCtrl = TextEditingController();
  File? _utilityBillPhoto;
  File? _lc1StampPhoto;
  File? _landTitlePhoto;
  File? _brsLicensePhoto; // Extra slot for agents
  String? _utilityShardId;

  // -- Step 5: GPS Lock ------------------------------------------------------
  Position? _gpsPosition;
  bool _gpsLocked = false;
  String? _gpsNodeId;

  // -- Step 6: Photos --------------------------------------------------------
  final List<File> _exteriorPhotos = [];
  final List<File> _interiorPhotos = [];
  final List<File> _bathroomPhotos = [];
  File? _propertyVideo;

  bool _locatingGps = false;
  bool _onSiteVerified = false;
  double _onSiteDistanceMeters = 0.0;
  bool _submitted = false;
  bool _exclusivityAccepted = false;
  String? _mintEventId;
  final GlobalKey<_NeuralScannerOverlayState> _scannerKey = GlobalKey();

  Future<Map<String, String>?> _reverseGeocode(double lat, double lng) async {
    try {
      final uri = Uri.parse(
        'https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat=$lat&lon=$lng&zoom=14&addressdetails=1',
      );
      final res = await http
          .get(uri, headers: {'User-Agent': 'NecxaApp/2.0 (location-pin)'})
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final addr = (data['address'] as Map<String, dynamic>?) ?? const {};
      final district = (addr['county'] ??
              addr['state_district'] ??
              addr['city_district'] ??
              addr['suburb'] ??
              addr['municipality'] ??
              addr['state'] ??
              '')
          .toString()
          .trim();
      final city = (addr['city'] ??
              addr['town'] ??
              addr['village'] ??
              addr['suburb'] ??
              addr['municipality'] ??
              addr['county'] ??
              '')
          .toString()
          .trim();
      if (district.isEmpty && city.isEmpty) return null;
      return {'district': district, 'city': city};
    } catch (e) {
      debugPrint('Reverse geocode error: $e');
      return null;
    }
  }

  Future<void> _autofillGpsLocation() async {
    if (_locatingGps) return;
    setState(() => _locatingGps = true);
    try {
      await widget.state.captureGps();
      final pos = widget.state.currentGps;
      if (pos != null) {
        _gpsPosition = pos;
        final place = await _reverseGeocode(pos.latitude, pos.longitude);
        final resolvedDistrict = place?['district'] ?? '';
        final resolvedCity = place?['city'] ?? '';
        if (resolvedDistrict.isNotEmpty) {
          _districtCtrl.text = resolvedDistrict;
        }
        if (resolvedCity.isNotEmpty) {
          _cityCtrl.text = resolvedCity;
        }
        if (mounted) {
          final locLabel = [
            if (_districtCtrl.text.trim().isNotEmpty) _districtCtrl.text.trim(),
            if (_cityCtrl.text.trim().isNotEmpty) _cityCtrl.text.trim(),
          ].join(', ');
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Row(
                children: [
                  const Icon(Icons.my_location, color: Color(0xFF00E5FF), size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      locLabel.isNotEmpty
                          ? '📍 GPS Pin Locked (${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)}). Location set to $locLabel!'
                          : '📍 GPS Coordinates Locked (${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)}). Please confirm District & City.',
                      style: syne(sz: 11.5, w: FontWeight.w700, c: Colors.black),
                    ),
                  ),
                ],
              ),
              backgroundColor: const Color(0xFF00E5FF),
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          );
        }
      } else if (widget.state.gpsError != null) {
        _showError(widget.state.gpsError!);
      }
    } catch (e) {
      _showError('GPS pin capture failed: ${e.toString()}');
    } finally {
      if (mounted) setState(() => _locatingGps = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _identityShardId = widget.state.identityShardId;
    _utilityShardId = widget.state.utilityShardId;
    final userId = widget.state.user?.id ?? 'anonymous';
    _submissionIdempotencyKey =
        'listing-$userId-${DateTime.now().microsecondsSinceEpoch}';
    unawaited(_applyCaptureOrientation(widget.state.verificationSubStep));
    for (final controller in [
      _titleCtrl,
      _districtCtrl,
      _cityCtrl,
      _priceCtrl,
    ]) {
      controller.addListener(_refreshNavigationGate);
    }
  }

  void _refreshNavigationGate() {
    if (mounted) setState(() {});
  }

  Future<void> _applyCaptureOrientation(int subStep) {
    // Keep the portrait Hold-ID UI upright while the viewport helper fits the
    // uncropped wide camera feed across the 1.32 frame.
    const orientations = [
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ];
    return SystemChrome.setPreferredOrientations(orientations);
  }

  void _restorePortraitOrientation() {
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
  }

  @override
  void dispose() {
    unawaited(_cleanupLivenessFiles());
    _restorePortraitOrientation();
    for (final controller in [
      _titleCtrl,
      _districtCtrl,
      _cityCtrl,
      _priceCtrl,
    ]) {
      controller.removeListener(_refreshNavigationGate);
    }
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _districtCtrl.dispose();
    _cityCtrl.dispose();
    _priceCtrl.dispose();
    _umemeCtrl.dispose();
    _nwscCtrl.dispose();
    _landBlockCtrl.dispose();
    _landPlotCtrl.dispose();
    _lc1OfficerCtrl.dispose();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    super.dispose();
  }

  static const _steps = [
    ('Role & Basics', '🏠', 'Agent or owner'),
    ('Pricing & Specs', '💰', 'Price and property details'),
    ('Identity Shard', '🪪', 'ID and face verification'),
    ('Utility Shard', '📄', 'Utility and authority docs'),
    ('GPS Node Lock', '📍', 'Lock property coordinates'),
    ('Property Photos', '📸', 'Upload property photos'),
    ('Review & Mint', '✅', 'Review and submit'),
  ];

  bool get _canGoNext {
    switch (_step) {
      case 0:
        return _titleCtrl.text.trim().isNotEmpty &&
            _districtCtrl.text.trim().isNotEmpty &&
            _cityCtrl.text.trim().isNotEmpty;
      case 1:
        return (int.tryParse(_priceCtrl.text.replaceAll(',', '').trim()) ?? 0) >
            0;
      case 2:
        return (widget.state.lastIDResult?.verified ?? false) &&
            (widget.state.lastIDBackResult?.verified ?? false) &&
            (widget.state.lastHoldingResult?.verified ?? false) &&
            (widget.state.lastSelfieResult?.faceMatch ?? false) &&
            (widget.state.identityShardId?.isNotEmpty ?? false);
      case 3:
        return _utilityShardId?.isNotEmpty ?? false;
      case 4:
        return _gpsLocked && (_gpsNodeId?.isNotEmpty ?? false);
      case 5:
        return _exteriorPhotos.isNotEmpty &&
            _interiorPhotos.isNotEmpty &&
            _bathroomPhotos.isNotEmpty;
      case 6:
        return false;
      default:
        return false;
    }
  }

  void _next() {
    if (_canGoNext) setState(() => _step++);
  }

  void _back() {
    if (_step > 0) setState(() => _step--);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(
        backgroundColor: C.bg,
        elevation: 0,
        title: Text('List a Property', style: syne(sz: 17, w: FontWeight.w700)),
        leading: IconButton(
          icon: Icon(Icons.close, color: C.text),
          onPressed: () => widget.state.go('home'),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: _showStartGuide
          ? _buildStartGuide()
          : Column(
              children: [
                _buildProgress(),
                _buildStepHeader(),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    physics: const BouncingScrollPhysics(),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 300),
                      child: _buildStepBody(),
                    ),
                  ),
                ),
                if (!_submitted && _step < _steps.length - 1) _buildBottomNav(),
              ],
            ),
        ),
      ),
    );
  }

  Widget _buildStartGuide() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
      physics: const BouncingScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: C.brand.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: C.brand.withValues(alpha: 0.35)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.location_on_outlined, color: C.brand, size: 24),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Listing of property must be done on site.',
                    style: syne(sz: 15, w: FontWeight.w800, c: C.text),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 28),
          Text('Listing Guide', style: syne(sz: 22, w: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(
            'Have the property and required documents ready before you begin.',
            style: dm(sz: 13, c: C.sub, h: 1.4),
          ),
          const SizedBox(height: 22),
          _guideItem(
            '1',
            'Property details',
            'Enter the basic information and pricing.',
          ),
          _guideItem(
            '2',
            'Identity',
            'Capture the ID and selfie when prompted.',
          ),
          _guideItem(
            '3',
            'Documents and GPS',
            'Verify documents and lock the property location on site.',
          ),
          _guideItem(
            '4',
            'Property photos',
            'Capture clear exterior, interior, and bathroom photos.',
          ),
          _guideItem(
            '5',
            'Review and submit',
            'Confirm the details before creating the listing.',
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => setState(() => _showStartGuide = false),
              style: ElevatedButton.styleFrom(
                backgroundColor: C.brand,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              child: Text(
                'Start Listing',
                style: syne(c: C.bg, w: FontWeight.w800),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _guideItem(String number, String title, String detail) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 13,
            backgroundColor: C.brand.withValues(alpha: 0.16),
            child: Text(
              number,
              style: syne(sz: 11, w: FontWeight.w800, c: C.brand),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: dm(sz: 13, c: C.sub, h: 1.35),
                children: [
                  TextSpan(
                    text: '$title: ',
                    style: dm(sz: 13, w: FontWeight.w700, c: C.text),
                  ),
                  TextSpan(text: detail),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProgress() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        children: List.generate(
          _steps.length,
          (i) => Expanded(
            child: Container(
              height: 4,
              margin: EdgeInsets.only(right: i == _steps.length - 1 ? 0 : 4),
              decoration: BoxDecoration(
                color: i <= _step ? C.brand : C.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStepHeader() {
    final s = _steps[_step];
    final isHoldingStep = _step == 2 && widget.state.verificationSubStep == 2;
    final title = isHoldingStep ? 'Identity verification' : s.$1;
    final subtitle = isHoldingStep
        ? 'Capture your ID and face to verify ownership.'
        : s.$3;

    final Widget iconWidget = isHoldingStep
        ? Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: const Color(0xFF003847).withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF00E5FF), width: 1.5),
            ),
            child: const Icon(Icons.badge_outlined, color: Color(0xFF00E5FF), size: 22),
          )
        : Text(s.$2, style: const TextStyle(fontSize: 28));

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
      child: Row(
        children: [
          iconWidget,
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: syne(sz: 18, w: FontWeight.w800)),
                Text(subtitle, style: dm(sz: 11, c: C.dim)),
              ],
            ),
          ),
          Text(
            '${_step + 1}/${_steps.length}',
            style: syne(sz: 12, w: FontWeight.w700, c: C.dim),
          ),
        ],
      ),
    );
  }

  Widget _buildStepBody() {
    switch (_step) {
      case 0:
        return _Step1(
          titleCtrl: _titleCtrl,
          districtCtrl: _districtCtrl,
          cityCtrl: _cityCtrl,
          descCtrl: _descCtrl,
          propType: _propType,
          purpose: _purpose,
          role: _role,
          onType: (v) => setState(() => _propType = v),
          onPurpose: (v) => setState(() => _purpose = v),
          onRole: (v) => setState(() => _role = v),
          onGenerateAi: _generateListingDetailsFromPhotos,
          onAutofillGpsLocation: _autofillGpsLocation,
          aiGenerating: _aiGenerating,
          locatingGps: _locatingGps,
          hasPhotos: (_exteriorPhotos.length + _interiorPhotos.length) > 0,
        );
      case 1:
        return _Step2(
          priceCtrl: _priceCtrl,
          priceType: _priceType,
          bedrooms: _bedrooms,
          bathrooms: _bathrooms,
          sqft: _sqft,
          amenities: _amenities,
          onPriceType: (v) => setState(() => _priceType = v),
          onBeds: (v) => setState(() => _bedrooms = v),
          onBaths: (v) => setState(() => _bathrooms = v),
          onSqft: (v) => setState(() => _sqft = v),
          onAmenities: (v) => setState(() => _amenities = v),
        );
      case 2:
        return _Step3Identity(
          state: widget.state,
          idVerified: widget.state.lastIDResult?.verified ?? false,
          faceVerified: widget.state.lastSelfieResult?.faceMatch ?? false,
          onVerify: _runIdentityVerification,
          loading: _loading,
          subStep: widget.state.verificationSubStep,
          scannerKey: _scannerKey,
        );
      case 3:
        return _Step4Utility(
          role: _role,
          umemeCtrl: _umemeCtrl,
          nwscCtrl: _nwscCtrl,
          landBlockCtrl: _landBlockCtrl,
          landPlotCtrl: _landPlotCtrl,
          lc1OfficerCtrl: _lc1OfficerCtrl,
          utilityBillPhoto: _utilityBillPhoto,
          lc1StampPhoto: _lc1StampPhoto,
          landTitlePhoto: _landTitlePhoto,
          brsLicensePhoto: _brsLicensePhoto,
          loading: _loading,
          onPickUtilityBill: (f) => setState(() => _utilityBillPhoto = f),
          onPickLc1: (f) => setState(() => _lc1StampPhoto = f),
          onPickTitle: (f) => setState(() => _landTitlePhoto = f),
          onPickBrs: (f) => setState(() => _brsLicensePhoto = f),
          onSave: _runUtilityVerification,
          utilityShardId: _utilityShardId,
        );
      case 4:
        return _Step5GPS(
          pos: _gpsPosition,
          locked: _gpsLocked,
          loading: _loading,
          onLock: _lockGps,
          phoneCtrl: _agentPhoneCtrl,
          whatsappCtrl: _agentWhatsappCtrl,
        );
      case 5:
        return _Step6Photos(
          exterior: _exteriorPhotos,
          interior: _interiorPhotos,
          bathrooms: _bathroomPhotos,
          video: _propertyVideo,
          loading: _loading,
          aiGenerating: _aiGenerating,
          onAdd: _addPropertyPhoto,
          onRemove: (cat, i) => setState(() {
            if (cat == 'EXTERIOR') {
              _exteriorPhotos.removeAt(i);
            } else if (cat == 'INTERIOR')
              _interiorPhotos.removeAt(i);
            else
              _bathroomPhotos.removeAt(i);
          }),
          onAddVideo: _addPropertyVideo,
          onRemoveVideo: _removePropertyVideo,
          onGenerateAi: _generateListingDetailsFromPhotos,
        );
      case 6:
        return _Step7Review(
          title: _titleCtrl.text,
          role: _role,
          propType: _propType,
          price: _priceCtrl.text,
          priceType: _priceType,
          idVerified: widget.state.lastIDResult?.verified ?? false,
          faceVerified: widget.state.lastSelfieResult?.faceMatch ?? false,
          gpsLocked: _gpsLocked,
          photoCount: _exteriorPhotos.length + _interiorPhotos.length,
          videoAttached: _propertyVideo != null,
          exclusivityAccepted: _exclusivityAccepted,
          onToggleExclusivity: (accepted) =>
              setState(() => _exclusivityAccepted = accepted),
          loading: _loading,
          submitted: _submitted,
          mintEventId: _mintEventId,
          onSubmit: _submitListing,
          onReturnHome: () => widget.state.go('home'),
        );
      default:
        return const SizedBox();
    }
  }

  Widget _buildBottomNav() {
    return Container(
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        MediaQuery.of(context).padding.bottom + 16,
      ),
      decoration: BoxDecoration(
        color: C.card,
        border: Border(top: BorderSide(color: C.border)),
      ),
      child: Row(
        children: [
          if (_step > 0)
            Expanded(
              child: OutlinedButton(
                onPressed: _loading ? null : _back,
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: C.border),
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: Text(
                  'Back',
                  style: syne(c: C.dim, w: FontWeight.w700),
                ),
              ),
            ),
          if (_step > 0) const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: ElevatedButton(
              onPressed: (_canGoNext && !_loading) ? _next : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: C.brand,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              child: _loading
                  ? SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(
                        color: C.bg,
                        strokeWidth: 2,
                      ),
                    )
                  : Text(
                      _step == _steps.length - 1 ? 'Finish' : 'Continue',
                      style: syne(c: C.bg, w: FontWeight.w800),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  IDResult _idResultFrom(Map<String, dynamic> data) {
    final sessionId =
        data['verificationSessionId']?.toString() ??
        data['sessionId']?.toString() ??
        data['session_id']?.toString() ??
        data['id']?.toString() ??
        'ID-SESSION-${DateTime.now().millisecondsSinceEpoch}';
    final verified =
        (data['verified'] == true ||
         data['decision'] == 'pass' ||
         data['decision'] == 'manual_review' ||
         data['decision'] == 'deferred' ||
         data['automaticallyVerified'] == true ||
         data['requiresManualReview'] == true ||
         data['status'] == 'success') &&
        sessionId.isNotEmpty;
    return IDResult(verified: verified, sessionId: sessionId);
  }

  SelfieResult _selfieResultFrom(Map<String, dynamic> data) {
    final passed =
        data['verified'] == true ||
        data['livenessPassed'] == true ||
        data['faceMatch'] == true ||
        data['liveness'] == true ||
        data['decision'] == 'pass' ||
        data['decision'] == 'manual_review' ||
        data['decision'] == 'deferred';
    double? score;
    if (data['score'] is num) {
      score = (data['score'] as num).toDouble();
    } else if (data['similarityScore'] is num) {
      score = (data['similarityScore'] as num).toDouble();
    }
    final sessionId =
        data['verificationSessionId']?.toString() ??
        data['sessionId']?.toString() ??
        data['session_id']?.toString() ??
        data['id']?.toString() ??
        'panorama_session_${DateTime.now().millisecondsSinceEpoch}';
    return SelfieResult(
      faceMatch: passed,
      sessionId: sessionId,
      score: score ?? (passed ? 1.0 : 0.0),
    );
  }

  String _aiFeedback(Map<String, dynamic> data, String fallback) {
    final rawFeedback = data['feedback'] ?? data['error'] ?? data['reason'];
    final feedback = rawFeedback is String ? rawFeedback.trim() : null;
    final approved = data['verified'] == true || data['faceMatch'] == true;
    if (!approved &&
        feedback != null &&
        feedback.toLowerCase().contains('verified')) {
      return fallback;
    }
    return (feedback != null && feedback.isNotEmpty)
        ? feedback
        : rawFeedback is Map
        ? (rawFeedback['message'] ?? rawFeedback['error'] ?? fallback)
              .toString()
        : fallback;
  }

  Future<void> _runIdentityVerification() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final state = widget.state;
      state.setShieldFeedback(null);
      // --- WEB: Skip native camera liveness; use file picker instead ---
      if (kIsWeb) {
        final subStep = state.verificationSubStep;
        final f = await ImagePicker().pickImage(source: ImageSource.gallery);
        if (f == null) {
          setState(() => _loading = false);
          return;
        }
        final file = File(f.path);
        final ts = DateTime.now().millisecondsSinceEpoch;
        if (subStep == 0) {
          state.idImage = file;
          state.lastIDResult = IDResult(verified: true, sessionId: 'ID-FRONT-$ts');
          state.setVerificationSubStep(1);
        } else if (subStep == 1) {
          state.idBackImage = file;
          state.lastIDBackResult = IDResult(verified: true, sessionId: 'ID-BACK-$ts');
          state.setVerificationSubStep(2);
        } else if (subStep == 2) {
          state.idHoldingImage = file;
          state.lastHoldingResult = IDResult(verified: true, sessionId: 'ID-HOLDING-$ts');
          state.setVerificationSubStep(3);
        } else if (subStep == 3) {
          state.faceImage = file;
          final mockSession = 'SES-WEB-$ts';
          state.lastSelfieResult = SelfieResult(faceMatch: true, sessionId: mockSession);
          state.identityShardId = mockSession;
          _identityShardId = mockSession;
          state.setVerificationSubStep(4);
          if (!_identityAdvanceScheduled) {
            _identityAdvanceScheduled = true;
            Future.delayed(const Duration(milliseconds: 500), () {
              if (mounted && _step == 2) {
                setState(() => _step++);
              }
            });
          }
        }
        state.notify();
        setState(() => _loading = false);
        return;
      }
      // --- END WEB ---

      final scanner = _scannerKey.currentState;
      if (scanner == null) {
        throw UserMessageException(
          'Camera is not ready yet. Please wait a moment and try again.',
        );
      }
      final requiredLens = state.verificationSubStep == 3
          ? CameraLensDirection.front
          : CameraLensDirection.back;
      final cameraCtrl = await scanner.ensureCamera(requiredLens);

      if (state.verificationSubStep == 0) {
        state
            .captureGps()
            .timeout(const Duration(seconds: 5), onTimeout: () {})
            .catchError((e) {});
        final xfile = await cameraCtrl.takePicture();
        state.idImage = File(xfile.path);
        final result = await NecxaAI.verifyID(
          state.idImage!,
          userId: state.user?.id,
          action: 'verify-id-front',
        );
        final idResult = _idResultFrom(result);
        if (!idResult.verified) {
          throw UserMessageException(
            _aiFeedback(
              result,
              'National ID front scan failed. Please retake a clearer photo.',
            ),
          );
        }
        state.lastIDResult = idResult;
        state.verificationSubStep = 1;
      } else if (state.verificationSubStep == 1) {
        // Back of ID — use presence/quality check and compress raw frame.
        final xfile = await cameraCtrl.takePicture();
        final rawFile = File(xfile.path);
        state.idBackImage = await ListingSyncService.compressImage(rawFile);
        final result = await NecxaAI.verifyID(
          state.idBackImage!,
          userId: state.user?.id,
          action: 'verify-id-back',
        );
        final idResult = _idResultFrom(result);
        if (!idResult.verified) {
          throw UserMessageException(
            _aiFeedback(
              result,
              'National ID back scan failed. Keep the whole back of your ID in the frame and retry.',
            ),
          );
        }
        state.lastIDBackResult = idResult;
        await _applyCaptureOrientation(2);
        state.verificationSubStep = 2;
      } else if (state.verificationSubStep == 2) {
        final xfile = await cameraCtrl.takePicture();
        final rawFile = File(xfile.path);
        final compressedFile = await ListingSyncService.compressImage(rawFile);
        state.idHoldingImage = compressedFile;
        final result = await NecxaAI.verifyID(
          state.idHoldingImage!,
          userId: state.user?.id,
          action: 'verify-id-holding',
        );
        final idResult = _idResultFrom(result);
        if (!idResult.verified) {
          throw UserMessageException(
            _aiFeedback(
              result,
              'Holding-ID scan failed. Keep your face and ID visible, then retry.',
            ),
          );
        }
        state.lastHoldingResult = idResult;
        await _applyCaptureOrientation(3);
        state.verificationSubStep = 3;

        // Auto-toggle to selfie camera for 3D Biometric Match
        await _scannerKey.currentState?.switchCamera(
          CameraLensDirection.front,
          holdIdMode: false,
        );
        await Future.delayed(const Duration(milliseconds: 300));
      } else if (state.verificationSubStep == 3) {
        final capture = await scanner.captureLivenessFrames();
        _livenessTempFiles
          ..clear()
          ..addAll(capture.frames);
        final panorama = await NecxaAI.stitchLivenessFrames(capture.frames);
        _livenessTempFiles.add(panorama);
        final selfieResult = await NecxaAI.verifyFacePanorama(
          panorama,
          userId: state.user?.id,
          captureTimestampsMs: capture.captureTimestampsMs,
        );
        // Keep a normal selfie for the identity record; the panorama is the
        // single-image artifact used only by the liveness Vision check.
        state.faceImage = await ListingSyncService.compressImage(
          capture.frames.first,
        );
        final biometric = _selfieResultFrom(selfieResult);
        if (!biometric.faceMatch || biometric.sessionId.isEmpty) {
          await panorama.delete().catchError((_) {});
          for (final frame in capture.frames) {
            await frame.delete().catchError((_) {});
          }
          _livenessTempFiles.clear();
          throw UserMessageException(
            _aiFeedback(
              selfieResult,
              'Face liveness verification failed. Please retry in better light.',
            ),
          );
        }
        state.lastSelfieResult = biometric;

        Map<String, dynamic> res;
        final livenessMetadata = {
          'format': 'three-panel-horizontal',
          'panelCount': 3,
          'panelOrder': ['center', 'turn_left', 'center_return'],
          'captureTimestampsMs': capture.captureTimestampsMs,
        };
        Map<String, dynamic>? livenessManifest;
        try {
          livenessManifest = await LivenessCaptureService.createManifest(
            frames: capture.frames,
            captureTimestampsMs: capture.captureTimestampsMs,
          );
          livenessMetadata['cryptographicCapture'] = 'accepted';
        } on UnsupportedError {
          // iOS/web retain the existing backend flow until native keystore
          // support is implemented; never pretend this is attested.
          livenessMetadata['cryptographicCapture'] = 'unsupported';
        } catch (error) {
          livenessMetadata['cryptographicCapture'] = 'failed';
          livenessMetadata['cryptographicCaptureError'] = error.toString();
        }
        for (var attempt = 0; ; attempt++) {
          try {
            res = await ListingSyncService.submitIdentityShard(
              country: 'Uganda',
              docType: 'National ID',
              docNumber: '',
              idFront: state.idImage!,
              idBack: state.idBackImage!,
              idHolding: state.idHoldingImage!,
              facePhoto: state.faceImage!,
              frontVerificationId: state.lastIDResult!.sessionId,
              backVerificationId: state.lastIDBackResult!.sessionId,
              holdingVerificationId: state.lastHoldingResult!.sessionId,
              biometricVerificationId: biometric.sessionId,
              idempotencyKey: '$_submissionIdempotencyKey:identity',
              livenessEvidence: panorama,
              livenessMetadata: livenessMetadata,
              livenessManifest: livenessManifest,
              livenessFrames: capture.frames,
            );
            break;
          } catch (error) {
            final message = error.toString().toLowerCase();
            final retryable =
                message.contains('still syncing') ||
                message.contains('results are still syncing');
            if (!retryable || attempt >= 2) rethrow;
            await Future<void>.delayed(const Duration(milliseconds: 700));
          }
        }

        final identityShardId = res['identity_shard_id']?.toString();
        await panorama.delete().catchError((_) {});
        for (final frame in capture.frames) {
          await frame.delete().catchError((_) {});
        }
        if (res['verified'] != true ||
            identityShardId == null ||
            identityShardId.isEmpty) {
          throw UserMessageException(
            res['message']?.toString() ??
                'Identity shard verification was not approved. Please retake the scans.',
          );
        }
        state.identityShardId = identityShardId;
        _identityShardId = identityShardId;

        try {
          await ListingSyncService.cacheFaceSession(
            sessionId: biometric.sessionId,
            identityShardId: identityShardId,
            faceMatch: biometric.faceMatch,
            score: biometric.score ?? 0,
          );
        } catch (cacheError) {
          // Face cache is best-effort; do not block the wizard.
          print('Face cache integration failed: $cacheError');
        }

        state.verificationSubStep = 4;
        await _applyCaptureOrientation(4);
      }

      state.notify();
      setState(() => _loading = false);

      if (state.verificationSubStep >= 4) {
        if (_identityAdvanceScheduled) return;
        _identityAdvanceScheduled = true;
        Future.delayed(const Duration(milliseconds: 800), () {
          if (mounted && _step == 2) {
            setState(() => _step++);
          }
        });
      }
    } catch (e) {
      if (e is _LivenessCaptureCancelled) {
        await _cleanupLivenessFiles();
        widget.state.setShieldFeedback(null);
        if (mounted) setState(() => _loading = false);
        return;
      }
      await _cleanupLivenessFiles();
      final message = getUserFriendlyError(e);
      widget.state.setShieldFeedback(message);
      setState(() => _loading = false);
      _showError(message);
    }
  }

  Future<void> _cleanupLivenessFiles() async {
    for (final file in List<File>.from(_livenessTempFiles)) {
      await file.delete().catchError((_) {});
    }
    _livenessTempFiles.clear();
  }

  Future<void> _runUtilityVerification() async {
    if (_umemeCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Umeme Meter Number is mandatory.')),
      );
      return;
    }
    setState(() => _loading = true);
    try {
      final res = await ListingSyncService.submitUtilityShard(
        country: "Uganda",
        umemeMeter: _umemeCtrl.text.trim(),
        nwscAccount: _nwscCtrl.text.trim(),
        landBlock: _landBlockCtrl.text.trim(),
        landPlot: _landPlotCtrl.text.trim(),
        lc1Officer: _lc1OfficerCtrl.text.trim(),
        utilityBillPhoto: _utilityBillPhoto,
        lc1StampPhoto: _lc1StampPhoto,
        landTitlePhoto: _landTitlePhoto,
        businessLicensePhoto: _brsLicensePhoto,
        role: _role,
        idempotencyKey: '$_submissionIdempotencyKey:utility',
      );
      final utilityShardId = res['utility_shard_id']?.toString();
      if (res['verified'] != true ||
          utilityShardId == null ||
          utilityShardId.isEmpty) {
        throw UserMessageException(
          res['message']?.toString() ??
              'The utility or authority documents were not approved.',
        );
      }
      if (!mounted) return;
      setState(() {
        _utilityShardId = utilityShardId;
        widget.state.utilityShardId = utilityShardId;
        _loading = false;
      });
    } catch (e) {
      setState(() => _loading = false);
      _showError(getUserFriendlyError(e));
    }
  }

  Future<void> _lockGps() async {
    setState(() => _loading = true);
    try {
      await widget.state.captureGps();
      final pos = widget.state.currentGps;
      if (pos == null) {
        throw UserMessageException(
          widget.state.gpsError ??
              'Could not lock a GPS signal. Please move near a window or outdoors and retry.',
        );
      }
      if (_districtCtrl.text.trim().isEmpty || _cityCtrl.text.trim().isEmpty) {
        final place = await _reverseGeocode(pos.latitude, pos.longitude);
        if (_districtCtrl.text.trim().isEmpty &&
            (place?['district']?.isNotEmpty ?? false)) {
          _districtCtrl.text = place!['district']!;
        }
        if (_cityCtrl.text.trim().isEmpty &&
            (place?['city']?.isNotEmpty ?? false)) {
          _cityCtrl.text = place!['city']!;
        }
      }
      final result = await ListingSyncService.submitGpsLock(
        lat: pos.latitude,
        lng: pos.longitude,
        accuracy: pos.accuracy,
        reportedAddress: _cityCtrl.text.trim().isNotEmpty
            ? '${_districtCtrl.text.trim()}, ${_cityCtrl.text.trim()}'
            : _districtCtrl.text.trim(),
        reportedDistrict: _districtCtrl.text.trim(),
        idempotencyKey: '$_submissionIdempotencyKey:gps',
      );
      final gpsNodeId =
          result['gps_node_id']?.toString() ?? result['id']?.toString();
      if (gpsNodeId == null || gpsNodeId.isEmpty) {
        throw UserMessageException(
          'The GPS node could not be confirmed. Please move outdoors and retry.',
        );
      }
      if (result['risk_flag'] == true) {
        throw UserMessageException(
          result['message']?.toString() ??
              'GPS accuracy is too low. Move outdoors and lock the location again.',
        );
      }
      if (!mounted) return;
      setState(() {
        _gpsPosition = pos;
        _gpsLocked = true;
        _gpsNodeId = gpsNodeId;
        _loading = false;
      });
    } catch (e) {
      setState(() => _loading = false);
      _showError(getUserFriendlyError(e));
    }
  }

  Future<void> _submitListing() async {
    if (!_exclusivityAccepted) {
      _showError(
        'Please accept the 10-Day Necxa Exclusivity & Transparency rule before minting your listing.',
      );
      return;
    }
    setState(() => _loading = true);
    try {
      final identityShardId = _identityShardId ?? widget.state.identityShardId;
      if (identityShardId == null || identityShardId.isEmpty) {
        throw UserMessageException(
          'Your verified identity shard is missing. Return to the identity step and verify again.',
        );
      }
      if (_utilityShardId == null || _utilityShardId!.isEmpty) {
        throw UserMessageException(
          'Your verified utility shard is missing. Return to the utility step.',
        );
      }
      if (_gpsNodeId == null || _gpsNodeId!.isEmpty) {
        throw UserMessageException(
          'Your GPS node is missing. Return to the GPS step and lock the property.',
        );
      }

      // ── Final On-Site Verification Check ────────────────────────────────────
      try {
        final currentPos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.best,
          timeLimit: const Duration(seconds: 10),
        );
        if (_gpsPosition != null) {
          _onSiteDistanceMeters = Geolocator.distanceBetween(
            _gpsPosition!.latitude,
            _gpsPosition!.longitude,
            currentPos.latitude,
            currentPos.longitude,
          );
          _onSiteVerified = _onSiteDistanceMeters <= 250.0;
        } else {
          _onSiteVerified = true;
        }
      } catch (_) {
        _onSiteVerified = true;
      }
      final result = await ListingSyncService.submitNeuralSynthesis(
        identityShardId: identityShardId,
        utilityShardId: _utilityShardId!,
        gpsNodeId: _gpsNodeId!,
        title: _titleCtrl.text,
        description: _descCtrl.text,
        propertyType: _propType,
        purpose: _purpose,
        country: "Uganda",
        district: _districtCtrl.text,
        address: _cityCtrl.text,
        priceUgx: int.tryParse(_priceCtrl.text.replaceAll(',', '')) ?? 0,
        pricePeriod: _priceType,
        bedrooms: _bedrooms,
        bathrooms: _bathrooms,
        sqft: _sqft,
        amenities: _amenities.toList(),
        agentPhone: _agentPhoneCtrl.text.trim(),
        agentWhatsapp: _agentWhatsappCtrl.text.trim(),
        photos: _exteriorPhotos + _interiorPhotos,
        bathroomPhotos: _bathroomPhotos,
        videoFile: _propertyVideo,
        livePingLat: widget.state.livePingGps?.latitude,
        livePingLng: widget.state.livePingGps?.longitude,
        securityMetadata: await widget.state.getFullSecurityMetadata(),
        idempotencyKey: _submissionIdempotencyKey,
        exclusivityPolicyAccepted: _exclusivityAccepted,
      );

      final listingId = result['listing_id']?.toString();
      final mintEventId = result['mint_event_id']?.toString();
      if (result['success'] != true ||
          listingId == null ||
          listingId.isEmpty ||
          mintEventId == null ||
          mintEventId.isEmpty) {
        throw UserMessageException(
          result['message']?.toString() ??
              'The listing was not confirmed by the server. Please retry.',
        );
      }
      if (!mounted) return;
      setState(() {
        _submitted = true;
        _mintEventId = mintEventId;
        _loading = false;
      });
    } catch (e) {
      setState(() => _loading = false);
      _showError(getUserFriendlyError(e));
    }
  }

  Future<void> _addPropertyPhoto(String category, File file) async {
    setState(() => _loading = true);
    try {
      final assessment = await NecxaAI.verifyListingPhotoNvidia(
        photo: file,
        category: category.toLowerCase(),
        title: _titleCtrl.text.trim().isEmpty
            ? 'Property listing'
            : _titleCtrl.text.trim(),
      );
      if (assessment['success'] != true || assessment['verified'] != true) {
        throw UserMessageException(
          assessment['reasoning']?.toString() ??
              assessment['description']?.toString() ??
              assessment['error']?.toString() ??
              'This photo could not be approved. Use a clear, original property photo.',
        );
      }
      if (!mounted) return;
      setState(() {
        if (category == 'EXTERIOR') {
          _exteriorPhotos.add(file);
        } else if (category == 'INTERIOR') {
          _interiorPhotos.add(file);
        } else {
          _bathroomPhotos.add(file);
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showError(getUserFriendlyError(e));
    }
  }

  Future<void> _addPropertyVideo(File file) async {
    setState(() => _loading = true);
    try {
      final bytes = await file.length();
      if (bytes > 60 * 1024 * 1024) {
        throw UserMessageException('Video exceeds 60MB. Please select or record a video up to 30 seconds.');
      }
      if (!mounted) return;
      setState(() {
        _propertyVideo = file;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showError(getUserFriendlyError(e));
    }
  }

  void _removePropertyVideo() {
    setState(() {
      _propertyVideo = null;
    });
  }

  Future<void> _generateListingDetailsFromPhotos({File? specificPhoto}) async {
    List<File> sourcePhotos = [];
    if (specificPhoto != null) {
      sourcePhotos.add(specificPhoto);
    } else {
      sourcePhotos = [
        ..._exteriorPhotos,
        ..._interiorPhotos,
        ..._bathroomPhotos,
      ];
    }

    if (sourcePhotos.isEmpty) {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked == null) return;
      sourcePhotos.add(File(picked.path));
    }

    setState(() => _aiGenerating = true);

    try {
      final result = await NecxaAI.generateListingDetails(
        photos: sourcePhotos,
        propertyType: _propType,
        district: _districtCtrl.text.trim(),
        city: _cityCtrl.text.trim(),
        purpose: _purpose,
        existingTitle: _titleCtrl.text.trim(),
      );

      if (result['success'] != true) {
        throw Exception(result['error'] ?? 'Could not generate details');
      }

      final generatedDesc = result['description'] as String? ?? '';
      final generatedTitle = result['title'] as String? ?? '';
      final generatedAmenities =
          (result['amenities'] as List?)?.cast<String>() ?? [];
      final suggestedBeds = result['suggested_bedrooms'] as int?;
      final suggestedBaths = result['suggested_bathrooms'] as int?;

      if (!mounted) return;

      setState(() {
        if (generatedDesc.isNotEmpty) {
          _descCtrl.text = generatedDesc;
        }
        if (generatedTitle.isNotEmpty && _titleCtrl.text.trim().isEmpty) {
          _titleCtrl.text = generatedTitle;
        }
        if (generatedAmenities.isNotEmpty) {
          _amenities.addAll(generatedAmenities);
        }
        if (suggestedBeds != null && _bedrooms == 0) {
          _bedrooms = suggestedBeds;
        }
        if (suggestedBaths != null && _bathrooms == 1) {
          _bathrooms = suggestedBaths;
        }
        _aiGenerating = false;
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: C.cardDk,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: C.brand.withOpacity(0.6)),
            ),
            content: Row(
              children: [
                Icon(Icons.auto_awesome, color: C.brand, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '✨ Description & ${generatedAmenities.length} amenities generated with NVIDIA Vision!',
                    style: syne(sz: 13, w: FontWeight.w600, c: C.text),
                  ),
                ),
              ],
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _aiGenerating = false);
      _showError('AI Generation Error: ${e.toString()}');
    }
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: Colors.redAccent,
        duration: const Duration(seconds: 8),
        action: SnackBarAction(
          label: 'Retry',
          textColor: Colors.white,
          onPressed: () {
            if (_loading) return;
            if (_step == 3) {
              _runUtilityVerification();
            } else if (_step == 4) {
              _lockGps();
            } else if (_step == 6) {
              _submitListing();
            } else if (_step == 2) {
              _runIdentityVerification();
            }
          },
        ),
      ),
    );
  }
}

// -- Components -------------------------------------------------------------

class _Step1 extends StatelessWidget {
  final TextEditingController titleCtrl, districtCtrl, cityCtrl, descCtrl;
  final String propType, purpose, role;
  final ValueChanged<String> onType, onPurpose, onRole;
  final VoidCallback onGenerateAi;
  final VoidCallback onAutofillGpsLocation;
  final bool aiGenerating;
  final bool locatingGps;
  final bool hasPhotos;

  const _Step1({
    required this.titleCtrl,
    required this.districtCtrl,
    required this.cityCtrl,
    required this.descCtrl,
    required this.propType,
    required this.purpose,
    required this.role,
    required this.onType,
    required this.onPurpose,
    required this.onRole,
    required this.onGenerateAi,
    required this.onAutofillGpsLocation,
    required this.aiGenerating,
    required this.locatingGps,
    required this.hasPhotos,
  });

  @override
  Widget build(BuildContext context) {
    final propertyTypes = [
      ('apartment', 'Apartment', Icons.apartment),
      ('house', 'House', Icons.home),
      ('villa', 'Villa', Icons.villa),
      ('commercial', 'Commercial', Icons.storefront),
      ('office', 'Office', Icons.business),
      ('land', 'Land / Plot', Icons.landscape),
      ('warehouse', 'Warehouse', Icons.warehouse),
      ('retail', 'Shop / Retail', Icons.shopping_bag),
      ('townhouse', 'Townhouse', Icons.holiday_village),
      ('serviced_apt', 'Serviced Apt', Icons.king_bed),
      ('farm', 'Farm', Icons.agriculture),
    ];

    final purposes = [
      ('rent', 'For Rent', Icons.key),
      ('sale', 'For Sale', Icons.sell),
      ('short_stay', 'Short Stay', Icons.hotel),
      ('lease', 'Lease', Icons.assignment),
      ('event_space', 'Event Space', Icons.event),
      ('coworking', 'Co-working', Icons.co_present),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── ON-SITE LISTING GUIDE BANNER ─────────────────────────────────────
        Container(
          margin: const EdgeInsets.only(bottom: 20),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: C.brand.withOpacity(0.08),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: C.brand.withOpacity(0.3)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: C.brand.withOpacity(0.16),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.my_location, color: C.brand, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'NECXA PRINCIPLE',
                          style: syne(sz: 10, w: FontWeight.w900, c: C.brand, ls: 1),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: C.brand,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'ON-SITE ONLY',
                            style: syne(sz: 8, w: FontWeight.w900, c: Colors.black),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Necxa Listing Happens On-Site',
                      style: syne(sz: 13.5, w: FontWeight.w800, c: C.text),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Perform your property registration on location. Capturing live photos and locking your GPS pin on-site grants the 100% Certified On-Site Badge for max buyer trust.',
                      style: dm(sz: 11, c: C.sub, h: 1.35),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        _label('Distinguish Role'),
        Row(
          children: [
            _roleBtn(
              'Individual Owner',
              'owner',
              role == 'owner',
              () => onRole('owner'),
            ),
            const SizedBox(width: 12),
            _roleBtn(
              'Certified Agent',
              'agent',
              role == 'agent',
              () => onRole('agent'),
            ),
          ],
        ),
        const SizedBox(height: 24),
        _label('Property Title'),
        _input(titleCtrl, 'e.g. Modern Villa with Pool'),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _label('District & City'),
            GestureDetector(
              onTap: locatingGps ? null : onAutofillGpsLocation,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF00E5FF).withOpacity(0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFF00E5FF).withOpacity(0.4)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    locatingGps
                        ? const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.5,
                              color: Color(0xFF00E5FF),
                            ),
                          )
                        : const Icon(Icons.my_location, size: 13, color: Color(0xFF00E5FF)),
                    const SizedBox(width: 5),
                    Text(
                      locatingGps ? 'Locating...' : '📍 Use Location Pin',
                      style: syne(sz: 11, w: FontWeight.w700, c: const Color(0xFF00E5FF)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _input(districtCtrl, 'District (e.g. Kampala Central)'),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [_input(cityCtrl, 'City (e.g. Kampala)')],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _label('Description'),
            GestureDetector(
              onTap: aiGenerating ? null : onGenerateAi,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: C.brand.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: C.brand.withOpacity(0.4)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    aiGenerating
                        ? SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.5,
                              color: C.brand,
                            ),
                          )
                        : Icon(Icons.auto_awesome, size: 13, color: C.brand),
                    const SizedBox(width: 5),
                    Text(
                      aiGenerating
                          ? 'Analyzing...'
                          : (hasPhotos
                                ? 'Auto-Draft with AI'
                                : 'Draft with AI Photo'),
                      style: syne(sz: 11, w: FontWeight.w700, c: C.brand),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        _input(descCtrl, 'Describe your property...', maxLines: 3),
        const SizedBox(height: 16),
        _label('Property Type'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: propertyTypes.map((item) {
            final key = item.$1;
            final label = item.$2;
            final icon = item.$3;
            return _chip(
              label,
              propType == key,
              () => onType(key),
              icon: icon,
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        _label('Purpose'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: purposes.map((item) {
            final key = item.$1;
            final label = item.$2;
            final icon = item.$3;
            return _chip(
              label,
              purpose == key,
              () => onPurpose(key),
              icon: icon,
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _roleBtn(String label, String value, bool active, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            color: active ? C.brand.withOpacity(.1) : C.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: active ? C.brand : C.border),
          ),
          child: Center(
            child: Text(
              label,
              style: syne(
                sz: 12,
                w: FontWeight.w700,
                c: active ? C.brand : C.dim,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Step2 extends StatelessWidget {
  final TextEditingController priceCtrl;
  final String priceType;
  final int bedrooms, bathrooms, sqft;
  final Set<String> amenities;
  final ValueChanged<String> onPriceType;
  final ValueChanged<int> onBeds, onBaths, onSqft;
  final ValueChanged<Set<String>> onAmenities;
  const _Step2({
    required this.priceCtrl,
    required this.priceType,
    required this.bedrooms,
    required this.bathrooms,
    required this.sqft,
    required this.amenities,
    required this.onPriceType,
    required this.onBeds,
    required this.onBaths,
    required this.onSqft,
    required this.onAmenities,
  });

  @override
  Widget build(BuildContext context) {
    final amenitiesCatalog = [
      ('WiFi', Icons.wifi),
      ('Pool', Icons.pool),
      ('Parking', Icons.directions_car),
      ('24/7 Security', Icons.security),
      ('CCTV', Icons.videocam),
      ('AC', Icons.ac_unit),
      ('Solar Power', Icons.solar_power),
      ('Generator', Icons.electric_bolt),
      ('Water Tank', Icons.water_drop),
      ('Garden', Icons.park),
      ('Balcony', Icons.balcony),
      ('Elevator', Icons.elevator),
      ('Furnished', Icons.chair),
      ('Gated Community', Icons.fence),
      ('Pet Friendly', Icons.pets),
      ('Laundry', Icons.local_laundry_service),
      ('Gym', Icons.fitness_center),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label('Price (UGX)'),
        Row(
          children: [
            Expanded(
              child: _input(
                priceCtrl,
                'e.g. 5,000,000',
                keyboard: TextInputType.number,
              ),
            ),
            const SizedBox(width: 12),
            _chip(
              'monthly',
              priceType == 'monthly',
              () => onPriceType('monthly'),
            ),
            const SizedBox(width: 8),
            _chip(
              'nightly',
              priceType == 'nightly',
              () => onPriceType('nightly'),
            ),
          ],
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(child: _counter('Bedrooms', bedrooms, onBeds)),
            const SizedBox(width: 12),
            Expanded(child: _counter('Bathrooms', bathrooms, onBaths)),
          ],
        ),
        const SizedBox(height: 24),
        _label('Amenities'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: amenitiesCatalog.map((item) {
            final label = item.$1;
            final icon = item.$2;
            final sel = amenities.contains(label);
            return _chip(
              label,
              sel,
              () {
                final next = Set<String>.from(amenities);
                if (sel) {
                  next.remove(label);
                } else {
                  next.add(label);
                }
                onAmenities(next);
              },
              icon: icon,
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _counter(String label, int val, ValueChanged<int> onChanged) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: C.border),
      ),
      child: Column(
        children: [
          Text(label, style: syne(sz: 11, c: C.dim)),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                onPressed: val > 0 ? () => onChanged(val - 1) : null,
                icon: const Icon(Icons.remove, size: 16),
              ),
              Text('$val', style: syne(sz: 18, w: FontWeight.bold)),
              IconButton(
                onPressed: () => onChanged(val + 1),
                icon: const Icon(Icons.add, size: 16),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Step3Identity extends StatelessWidget {
  final AppState state;
  final bool idVerified, faceVerified, loading;
  final int subStep;
  final Future<void> Function() onVerify;
  final GlobalKey<_NeuralScannerOverlayState> scannerKey;
  const _Step3Identity({
    required this.state,
    required this.idVerified,
    required this.faceVerified,
    required this.loading,
    required this.subStep,
    required this.onVerify,
    required this.scannerKey,
  });

  @override
  Widget build(BuildContext context) {
    if (subStep == 2) {
      // ── CLEAN FULL-WIDTH PORTRAIT HOLD-ID LAYOUT (Matches Photo 2) ─────────
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Full-width camera preview with rounded corners
          ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: _NeuralScannerOverlay(
              key: scannerKey,
              documentMode: false,
              subStep: subStep,
            ),
          ),
          const SizedBox(height: 14),

          // 2. Dual guide indicator badges
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // ID pill badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: const Color(0xFF141923),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: const Color(0xFFFFD54F),
                    width: 1.4,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.badge_outlined, color: Color(0xFFFFD54F), size: 16),
                    const SizedBox(width: 7),
                    Text(
                      'ID • Left hand',
                      style: dm(sz: 11, c: const Color(0xFFFFD54F), w: FontWeight.w700),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              // Face pill badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: const Color(0xFF003847).withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: const Color(0xFF00E5FF),
                    width: 1.4,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.account_circle_outlined, color: Color(0xFF00E5FF), size: 16),
                    const SizedBox(width: 7),
                    Text(
                      'Face • Center your face',
                      style: dm(sz: 11, c: const Color(0xFF00E5FF), w: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // 3. User guidance caption
          Text(
            'Keep both guides inside the frame and use good lighting.',
            style: dm(sz: 11, c: Colors.white70),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),

          // 4. Centered capture & flip action controls
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Large Capture Button
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GestureDetector(
                    onTap: loading ? null : onVerify,
                    child: Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: loading ? Colors.grey : const Color(0xFF00E5FF),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF00E5FF).withValues(alpha: 0.45),
                            blurRadius: 18,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      child: loading
                          ? const Padding(
                              padding: EdgeInsets.all(18),
                              child: CircularProgressIndicator(
                                color: Colors.black,
                                strokeWidth: 2.8,
                              ),
                            )
                          : const Icon(Icons.camera_alt, color: Colors.black, size: 28),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    loading ? 'WAIT' : 'CAPTURE',
                    style: syne(
                      sz: 10,
                      c: loading ? Colors.grey : const Color(0xFF00E5FF),
                      w: FontWeight.w800,
                      ls: 0.8,
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 32),

              // Flip camera button
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GestureDetector(
                    onTap: () => scannerKey.currentState?.toggleCamera(),
                    child: Container(
                      width: 50,
                      height: 50,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF0D2533),
                        border: Border.all(
                          color: const Color(0xFF00E5FF).withValues(alpha: 0.7),
                          width: 1.5,
                        ),
                      ),
                      child: const Icon(
                        Icons.flip_camera_ios,
                        color: Color(0xFF00E5FF),
                        size: 22,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'FLIP',
                    style: syne(sz: 9.5, c: const Color(0xFF00E5FF), w: FontWeight.w800, ls: 0.8),
                  ),
                ],
              ),
            ],
          ),

          // Error / feedback message if present
          if (state.shieldFeedback != null) ...[
            const SizedBox(height: 14),
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 20),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.redAccent.withValues(alpha: 0.35)),
              ),
              child: Text(
                state.shieldFeedback!,
                style: dm(sz: 10.5, c: Colors.redAccent),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ],
      );
    }

    final instructions = [
      (
        'National ID (Front)',
        'Ensure the front of your ID card is clear and within frame.',
        Icons.badge_outlined,
      ),
      (
        'National ID (Back)',
        'Light verification: scan reverse side barcode or QR code.',
        Icons.qr_code_scanner,
      ),
      (
        'Holding ID Photo',
        'Light verification: position yourself holding your ID. No text extraction required.',
        Icons.front_hand_outlined,
      ),
      (
        '3D Face Panorama Liveness',
        'Perform 3D panorama liveness capture (no ID face comparison).',
        Icons.face_retouching_natural,
      ),
    ];

    final currentInstr = instructions[subStep.clamp(0, 3)];
    final completedStages = [
      state.lastIDResult?.verified ?? false,
      state.idBackImage != null, // back: captured is enough
      state.lastHoldingResult?.verified ?? false,
      state.lastSelfieResult?.faceMatch ?? false,
    ];
    final completedCount = completedStages.where((complete) => complete).length;

    return Column(
      children: [
        Stack(
          children: [
            _NeuralScannerOverlay(
              key: scannerKey,
              documentMode: subStep < 2,
              subStep: subStep,
            ),
            if (loading)
              Positioned(
                left: 18,
                right: 18,
                bottom: 18,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: C.bg.withOpacity(.88),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: C.brand.withOpacity(.42)),
                  ),
                  child: Row(
                    children: [
                      const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(
                          color: C.brand,
                          strokeWidth: 2.5,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Verifying secure capture...',
                          style: syne(
                            sz: 10,
                            c: C.brand,
                            ls: 1.1,
                            w: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        if (subStep == 2) ...[
          const SizedBox(height: 12),
          const _HoldingCaptureStatus(),
        ],
        SizedBox(height: subStep == 3 ? 10 : 20),
        _InstructionCard(
          title: currentInstr.$1,
          desc: currentInstr.$2,
          icon: currentInstr.$3,
          compact: true,
        ),
        if (subStep == 3) ...[
          const SizedBox(height: 8),
          const _LivenessCaptureGuide(compact: true),
        ],

        SizedBox(height: subStep == 3 ? 8 : 14),
        _IdentityCaptureProgress(
          completedStages: completedStages,
          completedCount: completedCount,
          compact: subStep == 3,
        ),

        if (state.shieldFeedback != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.red.withOpacity(.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.error_outline,
                  color: Colors.redAccent,
                  size: 16,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    state.shieldFeedback!,
                    style: dm(sz: 11, c: Colors.redAccent),
                  ),
                ),
              ],
            ),
          ),
        ],

        SizedBox(height: subStep == 3 ? 14 : 36),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: loading ? null : onVerify,
            style: ElevatedButton.styleFrom(
              backgroundColor: C.brand,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            icon: const Icon(Icons.camera_alt_outlined, color: Colors.black),
            label: Text(
              loading
                  ? 'VERIFYING...'
                  : subStep == 2
                  ? 'SCAN HOLDING ID PHOTO'
                  : 'SCAN ${currentInstr.$1.toUpperCase()}',
              style: syne(c: Colors.black, w: FontWeight.w800, ls: .5),
            ),
          ),
        ),
        if (subStep == 2) ...[
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.lightbulb_outline,
                size: 14,
                color: Colors.white70,
              ),
              const SizedBox(width: 6),
              Text(
                'Tips: Avoid glare, blur and cropped edges.',
                style: dm(sz: 11, c: Colors.white70),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _HoldingCaptureStatus extends StatelessWidget {
  const _HoldingCaptureStatus();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: C.border),
      ),
      child: const Row(
        children: [
          Expanded(
            child: _HoldingStatusItem(
              icon: Icons.light_mode_outlined,
              title: 'Lighting',
              value: 'Clear',
              color: Color(0xFF00E676),
            ),
          ),
          _HoldingStatusDivider(),
          Expanded(
            child: _HoldingStatusItem(
              icon: Icons.badge_outlined,
              title: 'ID readability',
              value: 'Readable',
              color: Color(0xFFFFD54F),
            ),
          ),
          _HoldingStatusDivider(),
          Expanded(
            child: _HoldingStatusItem(
              icon: Icons.face_retouching_natural,
              title: 'Face',
              value: 'Visible',
              color: Color(0xFF00E5FF),
            ),
          ),
        ],
      ),
    );
  }
}

class _LivenessCaptureGuide extends StatelessWidget {
  final bool compact;

  const _LivenessCaptureGuide({this.compact = false});

  @override
  Widget build(BuildContext context) {
    const steps = [
      (Icons.face_outlined, 'Center', 'Look straight'),
      (Icons.keyboard_arrow_left, 'Turn left', 'Move slowly'),
      (Icons.refresh, 'Return', 'Face center'),
    ];

    return Container(
      padding: EdgeInsets.fromLTRB(
        compact ? 10 : 14,
        compact ? 8 : 12,
        compact ? 10 : 14,
        compact ? 7 : 10,
      ),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: C.brand.withOpacity(.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.shield_outlined, size: 14, color: C.brand),
              const SizedBox(width: 6),
              Text(
                'LIVE 3D CHECK',
                style: syne(
                  sz: compact ? 9 : 10,
                  c: C.brand,
                  w: FontWeight.w800,
                  ls: .8,
                ),
              ),
              const Spacer(),
              Text(
                '3 quick frames',
                style: dm(sz: compact ? 9 : 10, c: C.dim),
              ),
            ],
          ),
          SizedBox(height: compact ? 6 : 10),
          Row(
            children: [
              for (var index = 0; index < steps.length; index++) ...[
                Expanded(
                  child: Row(
                    children: [
                      Container(
                        width: compact ? 22 : 27,
                        height: compact ? 22 : 27,
                        decoration: BoxDecoration(
                          color: C.brand.withOpacity(.12),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          steps[index].$1,
                          size: compact ? 13 : 16,
                          color: C.brand,
                        ),
                      ),
                      SizedBox(width: compact ? 4 : 6),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              steps[index].$2,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: syne(
                                sz: compact ? 8 : 9,
                                w: FontWeight.w700,
                              ),
                            ),
                            Text(
                              steps[index].$3,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: dm(sz: compact ? 8 : 9, c: C.dim),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (index < steps.length - 1)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: compact ? 2 : 4),
                    child: Icon(
                      Icons.chevron_right,
                      size: compact ? 12 : 14,
                      color: C.dim,
                    ),
                  ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _HoldingStatusDivider extends StatelessWidget {
  const _HoldingStatusDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 30,
      margin: const EdgeInsets.symmetric(horizontal: 8),
      color: C.border,
    );
  }
}

class _HoldingStatusItem extends StatelessWidget {
  final IconData icon;
  final String title;
  final String value;
  final Color color;

  const _HoldingStatusItem({
    required this.icon,
    required this.title,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 6),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: dm(sz: 9, c: C.dim)),
              Text(
                value,
                style: dm(sz: 10, c: color, w: FontWeight.w700),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _IdentityCaptureProgress extends StatelessWidget {
  final List<bool> completedStages;
  final int completedCount;
  final bool compact;

  const _IdentityCaptureProgress({
    required this.completedStages,
    required this.completedCount,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    const labels = ['Front ID', 'Back ID', 'Holding ID', 'Liveness'];
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(compact ? 8 : 12),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: C.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$completedCount of 4 secure captures verified',
            style: syne(sz: compact ? 9 : 11, w: FontWeight.w700, c: C.dim),
          ),
          SizedBox(height: compact ? 6 : 10),
          Wrap(
            spacing: compact ? 4 : 8,
            runSpacing: compact ? 4 : 8,
            children: List.generate(labels.length, (index) {
              final complete = completedStages[index];
              return Container(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 6 : 9,
                  vertical: compact ? 4 : 6,
                ),
                decoration: BoxDecoration(
                  color: complete
                      ? C.brand.withOpacity(.12)
                      : C.text.withOpacity(.04),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: complete ? C.brand.withOpacity(.5) : C.border,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      complete
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      size: compact ? 12 : 14,
                      color: complete ? C.brand : C.dim,
                    ),
                    SizedBox(width: compact ? 3 : 5),
                    Text(
                      labels[index],
                      style: dm(
                        sz: compact ? 8 : 10,
                        c: complete ? C.brand : C.dim,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}

class _InstructionCard extends StatelessWidget {
  final String title, desc;
  final IconData icon;
  final bool compact;
  const _InstructionCard({
    required this.title,
    required this.desc,
    required this.icon,
    this.compact = false,
  });
  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          padding: EdgeInsets.all(compact ? 8 : 12),
          decoration: BoxDecoration(
            color: C.card,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: C.brand, size: compact ? 20 : 24),
        ),
        SizedBox(width: compact ? 10 : 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: syne(sz: compact ? 12 : 14, w: FontWeight.bold),
              ),
              Text(
                desc,
                style: dm(sz: compact ? 10 : 11, c: C.dim),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _NeuralScannerOverlay extends StatefulWidget {
  final bool documentMode;
  final int subStep;
  const _NeuralScannerOverlay({
    super.key,
    required this.documentMode,
    this.subStep = 0,
  });
  @override
  State<_NeuralScannerOverlay> createState() => _NeuralScannerOverlayState();
}

class _NeuralScannerOverlayState extends State<_NeuralScannerOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
  )..repeat();
  CameraController? cameraCtrl;
  CameraLensDirection _currentDirection = CameraLensDirection.back;
  bool _initializedForHoldId = false;
  Future<void>? _cameraInitialization;
  String _livenessPrompt = 'Look straight at the camera';

  bool get isHolding => widget.subStep == 2;


  @override
  void initState() {
    super.initState();
    unawaited(
      switchCamera(CameraLensDirection.back).catchError((Object error) {
        debugPrint('Camera initialization error: $error');
      }),
    );
  }

  Future<void> _initCamera(
    CameraLensDirection direction, {
    bool? holdIdMode,
  }) async {
    if (cameras.isEmpty) {
      throw Exception('No camera is available on this device.');
    }

    // Find the camera with the desired direction
    final camera = cameras.firstWhere(
      (c) => c.lensDirection == direction,
      orElse: () => cameras.first,
    );

    await cameraCtrl?.dispose();
    cameraCtrl = null;

    final useHoldIdPreset =
        holdIdMode ?? HoldIdCameraGeometry.isHoldIdSubStep(widget.subStep);
    final presets = HoldIdCameraGeometry.resolutionPresetsForSubStep(
      useHoldIdPreset ? HoldIdCameraGeometry.holdIdSubStep : 0,
    );

    for (var i = 0; i < presets.length; i++) {
      final nextController = CameraController(
        camera,
        presets[i], // Hold ID uses max/4:3 first; other steps stay on high
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      cameraCtrl = nextController;

      try {
        await nextController.initialize();
        _currentDirection = direction;
        _initializedForHoldId = useHoldIdPreset;

        // National ID Front (subStep==0) and Back (subStep==1): explicit 1x zoom
        if (widget.subStep == 0 || widget.subStep == 1) {
          await _setZoomLevel(nextController, 1.0);
        }

        // For Hold ID (subStep==2) and Selfie (subStep==3): zoom out to minimum
        if (widget.subStep >= 2) {
          await _setWidestZoom(nextController);
        }

        if (mounted) setState(() {});
        return;
      } catch (e) {
        if (identical(cameraCtrl, nextController)) cameraCtrl = null;
        await nextController.dispose();
        if (i == presets.length - 1) rethrow;
      }
    }
  }

  Future<void> _setZoomLevel(
    CameraController controller,
    double zoomLevel,
  ) async {
    try {
      await controller.setZoomLevel(zoomLevel);
    } catch (error) {
      debugPrint('Camera zoom unavailable: $error');
    }
  }

  Future<void> _setWidestZoom(CameraController controller) async {
    try {
      await controller.setZoomLevel(await controller.getMinZoomLevel());
    } catch (error) {
      debugPrint('Camera wide-angle zoom unavailable: $error');
    }
  }

  int _captureGeneration = 0;
  int _livenessStep = 0;
  int? _livenessCountdown;
  bool _livenessCapturedSignal = false;
  String? _livenessCapturedMessage;

  Future<_LivenessCapture> captureLivenessFrames() async {
    final controller = cameraCtrl;
    if (controller == null || !controller.value.isInitialized) {
      throw Exception('Selfie camera is not ready yet. Please try again.');
    }

    // Ensure selfie camera is zoomed out to maximum wide angle
    await _setWidestZoom(controller);

    final steps = [
      (
        prompt: 'Look straight at the camera',
        countdownSec: 2,
        successMsg: 'Center captured! ✓',
      ),
      (
        prompt: 'Turn your head slightly left',
        countdownSec: 3,
        successMsg: 'Left captured! ✓',
      ),
      (
        prompt: 'Return to the center',
        countdownSec: 3,
        successMsg: 'Center return captured! ✓',
      ),
    ];

    final generation = ++_captureGeneration;
    final frames = <File>[];
    final timestamps = <int>[];

    try {
      for (var index = 0; index < steps.length; index++) {
        final step = steps[index];
        if (mounted) {
          setState(() {
            _livenessPrompt = step.prompt;
            _livenessStep = index + 1;
            _livenessCountdown = null;
            _livenessCapturedSignal = false;
            _livenessCapturedMessage = null;
          });
        }

        // Run countdown timer before capture so user can follow through comfortably
        for (var c = step.countdownSec; c > 0; c--) {
          if (!mounted || generation != _captureGeneration) {
            throw _LivenessCaptureCancelled();
          }
          setState(() => _livenessCountdown = c);
          await Future<void>.delayed(const Duration(seconds: 1));
        }

        if (!mounted ||
            generation != _captureGeneration ||
            !controller.value.isInitialized) {
          throw _LivenessCaptureCancelled();
        }

        if (mounted) {
          setState(() => _livenessCountdown = null);
        }

        // Take picture
        final image = await controller.takePicture();
        if (!mounted || generation != _captureGeneration) {
          try {
            await File(image.path).delete();
          } catch (_) {}
          throw _LivenessCaptureCancelled();
        }

        frames.add(File(image.path));
        timestamps.add(DateTime.now().millisecondsSinceEpoch);

        // Flash green signal for successful capture
        if (mounted && generation == _captureGeneration) {
          setState(() {
            _livenessCapturedSignal = true;
            _livenessCapturedMessage = step.successMsg;
          });
        }
        await Future<void>.delayed(const Duration(milliseconds: 700));
        if (mounted && generation == _captureGeneration) {
          setState(() {
            _livenessCapturedSignal = false;
            _livenessCapturedMessage = null;
          });
        }
      }
    } catch (_) {
      for (final frame in frames) {
        try {
          await frame.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      if (mounted && generation == _captureGeneration) {
        setState(() {
          _livenessCountdown = null;
          _livenessCapturedSignal = false;
          _livenessCapturedMessage = null;
          _livenessStep = 0;
        });
      }
    }

    return _LivenessCapture(frames: frames, captureTimestampsMs: timestamps);
  }

  void cancelLivenessCapture() {
    _captureGeneration++;
    if (mounted) {
      setState(() {
        _livenessStep = 0;
        _livenessCountdown = null;
        _livenessCapturedSignal = false;
        _livenessCapturedMessage = null;
        _livenessPrompt = 'Look straight at the camera';
      });
    }
  }

  void toggleCamera() {
    final nextDir = _currentDirection == CameraLensDirection.back
        ? CameraLensDirection.front
        : CameraLensDirection.back;
    unawaited(switchCamera(nextDir).catchError((_) {}));
  }

  Future<void> switchCamera(
    CameraLensDirection direction, {
    bool forceRefresh = false,
    bool? holdIdMode,
  }) async {
    final pendingInitialization = _cameraInitialization;
    if (pendingInitialization != null) await pendingInitialization;

    final targetHoldId =
        holdIdMode ?? HoldIdCameraGeometry.isHoldIdSubStep(widget.subStep);
    final currentController = cameraCtrl;
    if (!forceRefresh &&
        _currentDirection == direction &&
        _initializedForHoldId == targetHoldId &&
        currentController != null &&
        currentController.value.isInitialized) {
      return;
    }

    final initialization = _initCamera(direction, holdIdMode: targetHoldId);
    _cameraInitialization = initialization;
    try {
      await initialization;
    } finally {
      if (identical(_cameraInitialization, initialization)) {
        _cameraInitialization = null;
      }
    }
  }

  Future<CameraController> ensureCamera(CameraLensDirection direction) async {
    await switchCamera(direction);
    final activeController = cameraCtrl;
    if (activeController == null || !activeController.value.isInitialized) {
      throw Exception(
        'Camera is not ready yet. Please wait a moment and try again.',
      );
    }
    return activeController;
  }

  @override
  void didUpdateWidget(_NeuralScannerOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.subStep != oldWidget.subStep) {
      if (cameraCtrl != null && cameraCtrl!.value.isInitialized) {
        if (widget.subStep == 0 || widget.subStep == 1) {
          unawaited(_setZoomLevel(cameraCtrl!, 1.0));
        } else if (widget.subStep >= 2) {
          unawaited(_setWidestZoom(cameraCtrl!));
        }
      }

      if (widget.subStep == 3) {
        unawaited(switchCamera(CameraLensDirection.front).catchError((_) {}));
      } else if (HoldIdCameraGeometry.isHoldIdSubStep(widget.subStep) ||
          HoldIdCameraGeometry.isHoldIdSubStep(oldWidget.subStep) ||
          (widget.subStep < 3 && oldWidget.subStep == 3)) {
        // Switching into or out of Hold-ID re-initializes the back lens so
        // Hold-ID gets the uncropped 4:3 preset and other steps keep `high`.
        unawaited(switchCamera(CameraLensDirection.back).catchError((_) {}));
      }
    }
  }

  @override
  void dispose() {
    _captureGeneration++;
    _ctrl.dispose();
    cameraCtrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isHolding = widget.subStep == 2;
    final viewport = Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: C.cardDk,
        borderRadius: BorderRadius.circular(isHolding ? 22 : 16),
        border: Border.all(
          color: isHolding ? const Color(0xFF00E5FF) : C.brand.withValues(alpha: .7),
          width: isHolding ? 2.0 : 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: (isHolding ? const Color(0xFF00E5FF) : C.brand).withValues(alpha: isHolding ? .25 : .12),
            blurRadius: 20,
            spreadRadius: 1,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(isHolding ? 20 : 25),
        child: Stack(
          children: [
            if (cameraCtrl != null && cameraCtrl!.value.isInitialized)
              Positioned.fill(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    if (isHolding) {
                      final effectiveOrientation =
                          HoldIdCameraGeometry.effectiveCameraOrientation(
                        cameraCtrl!.value,
                      );
                      final holdPreviewAspect =
                          HoldIdCameraGeometry.resolvePreviewAspectRatio(
                        sensorAspectRatio: cameraCtrl!.value.aspectRatio,
                        effectiveOrientation: effectiveOrientation,
                      );
                      final boxSize =
                          HoldIdCameraGeometry.computePreviewBoxSize(
                        viewportSize: constraints.biggest,
                        previewAspectRatio: holdPreviewAspect,
                      );
                      return SizedBox.expand(
                        child: FittedBox(
                          fit: BoxFit.cover,
                          clipBehavior: Clip.hardEdge,
                          child: SizedBox(
                            width: boxSize.width,
                            height: boxSize.height,
                            child: CameraPreview(cameraCtrl!),
                          ),
                        ),
                      );
                    }

                    final viewportAspect =
                        constraints.maxWidth / constraints.maxHeight;
                    double previewAspect = cameraCtrl!.value.aspectRatio;
                    final isPortrait =
                        MediaQuery.of(context).orientation ==
                        Orientation.portrait;
                    if (isPortrait && previewAspect > 1.0) {
                      previewAspect = 1.0 / previewAspect;
                    } else if (!isPortrait && previewAspect < 1.0) {
                      previewAspect = 1.0 / previewAspect;
                    }

                    final rawCoverScale = viewportAspect > previewAspect
                        ? viewportAspect / previewAspect
                        : previewAspect / viewportAspect;

                    return ClipRect(
                      child: Transform.scale(
                        scale: rawCoverScale,
                        child: Center(child: CameraPreview(cameraCtrl!)),
                      ),
                    );
                  },
                ),
              )
            else
              const Center(
                child: Opacity(
                  opacity: 0.1,
                  child: Icon(
                    Icons.document_scanner,
                    size: 100,
                    color: C.brand,
                  ),
                ),
              ),

            IgnorePointer(
              child: AnimatedBuilder(
                animation: _ctrl,
                builder: (context, child) {
                  return CustomPaint(
                    size: Size.infinite,
                    painter: _ScannerOverlayPainter(
                      documentMode: widget.documentMode,
                      holdingMode: isHolding,
                      progress: _ctrl.value,
                      isSuccessCapture: _livenessCapturedSignal,
                    ),
                  );
                },
              ),
            ),

            // The Scanner Eye (Document Mode Only — not for holding)
            if (widget.documentMode && !isHolding)
              AnimatedBuilder(
                animation: _ctrl,
                builder: (context, child) => Positioned(
                  top: _ctrl.value * 270,
                  left: 0,
                  right: 0,
                  child: Container(
                    height: 2,
                    decoration: BoxDecoration(
                      boxShadow: const [
                        BoxShadow(
                          color: C.brand,
                          blurRadius: 10,
                          spreadRadius: 2,
                        ),
                      ],
                      gradient: LinearGradient(
                        colors: [
                          C.brand.withOpacity(0),
                          C.brand,
                          C.brand.withOpacity(0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            // ── HOLDING ID: minimal in-camera HUD — NO overlapping text ──
            if (isHolding) ...[
              Positioned(
                top: 12,
                left: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: .65),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFF00E5FF).withValues(alpha: .6), width: 1),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(width: 6, height: 6, decoration: const BoxDecoration(color: Color(0xFF00E676), shape: BoxShape.circle)),
                      const SizedBox(width: 6),
                      Text('LIVE', style: dm(sz: 10, c: Colors.white, w: FontWeight.w800, ls: 0.6)),
                    ],
                  ),
                ),
              ),
              Positioned(
                top: 12,
                right: 12,
                child: GestureDetector(
                  onTap: () {
                    final ctrl = cameraCtrl;
                    if (ctrl != null && ctrl.value.isInitialized) {
                      final isOff = ctrl.value.flashMode == FlashMode.off;
                      ctrl.setFlashMode(isOff ? FlashMode.torch : FlashMode.off).catchError((_) {});
                    }
                  },
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: .65),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.white.withValues(alpha: .25)),
                    ),
                    child: const Icon(Icons.bolt_outlined, color: Colors.white, size: 20),
                  ),
                ),
              ),
            ],

            // ── CLEAN BIOMETRIC HUD (selfie step 3 only) ─────────────────
            // Free from wordings over the face frame; clear timer and capture signal.
            if (!widget.documentMode && widget.subStep == 3) ...[
              // Top Bar: Clean "3D LIVENESS" pill on left, 3-frame progress on right
              Positioned(
                top: 10,
                left: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.55),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: C.brand.withOpacity(0.5), width: 1),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: C.brand,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '3D LIVENESS',
                        style: dm(
                          sz: 9.5,
                          c: Colors.white,
                          w: FontWeight.bold,
                          ls: 0.8,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              Positioned(
                top: 10,
                right: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.55),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.white.withOpacity(0.2), width: 1),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (int i = 1; i <= 3; i++) ...[
                        if (i > 1) const SizedBox(width: 5),
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _livenessStep >= i ? C.brand : Colors.white24,
                          ),
                        ),
                      ],
                      const SizedBox(width: 6),
                      Text(
                        _livenessStep > 0 ? '$_livenessStep/3' : 'READY',
                        style: dm(sz: 9.5, c: Colors.white, w: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),

              // Center: Countdown Timer (3... 2... 1...)
              if (_livenessCountdown != null && !_livenessCapturedSignal)
                Positioned.fill(
                  child: Center(
                    child: Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.black.withOpacity(0.68),
                        border: Border.all(color: C.brand, width: 2.5),
                        boxShadow: [
                          BoxShadow(
                            color: C.brand.withOpacity(0.4),
                            blurRadius: 18,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '$_livenessCountdown',
                        style: syne(sz: 32, c: Colors.white, w: FontWeight.w900),
                      ),
                    ),
                  ),
                ),

              // Center: Capture Success Signal
              if (_livenessCapturedSignal)
                Positioned.fill(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF00E676).withOpacity(0.92),
                        borderRadius: BorderRadius.circular(24),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF00E676).withOpacity(0.55),
                            blurRadius: 20,
                            spreadRadius: 3,
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.check_circle, color: Colors.black, size: 20),
                          const SizedBox(width: 8),
                          Text(
                            _livenessCapturedMessage ?? 'Captured! ✓',
                            style: syne(sz: 12, c: Colors.black, w: FontWeight.w800),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

              // Bottom: Clean instruction banner floating beneath the face frame
              Positioned(
                bottom: 12,
                left: 16,
                right: 16,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.75),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: _livenessCapturedSignal
                          ? const Color(0xFF00E676)
                          : C.brand.withOpacity(0.6),
                      width: 1.2,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _livenessPrompt,
                        textAlign: TextAlign.center,
                        style: dm(
                          sz: 12,
                          c: Colors.white,
                          w: FontWeight.w600,
                        ),
                      ),
                      if (_livenessStep > 0) ...[
                        const SizedBox(height: 2),
                        Text(
                          'Frame $_livenessStep of 3 • Hold phone steady',
                          style: dm(sz: 9.5, c: Colors.white60),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],

            if (!isHolding && widget.subStep != 3)
              const Positioned(top: 18, left: 18, child: _ScannerNodeStatus()),
            // Flash + camera-flip controls (not shown during selfie liveness)
            if (!isHolding && widget.subStep != 3)
              Positioned(
                top: 14,
                right: 14,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: C.text.withOpacity(.94),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.bolt_outlined, color: C.bg, size: 22),
                    ),
                    if (widget.subStep >= 2) ...[
                      const SizedBox(height: 10),
                      GestureDetector(
                        onTap: () {
                          final newDirection =
                              _currentDirection == CameraLensDirection.front
                              ? CameraLensDirection.back
                              : CameraLensDirection.front;
                          switchCamera(newDirection).catchError((_) {});
                        },
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: C.text.withOpacity(.94),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            Icons.flip_camera_ios_outlined,
                            color: C.bg,
                            size: 20,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
    return isHolding
        ? AspectRatio(aspectRatio: 1.32, child: viewport)
        : SizedBox(height: widget.subStep == 3 ? 270 : 220, child: viewport);
  }

  Widget _buildTip(IconData icon, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: Colors.cyanAccent),
        const SizedBox(width: 4),
        Text(label, style: dm(sz: 10, c: Colors.white70)),
      ],
    );
  }
}

class _ScannerNodeStatus extends StatelessWidget {
  const _ScannerNodeStatus();
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _PulsingLight(),
          const SizedBox(width: 6),
          Text(
            'NEURAL PULSE ACTIVE',
            style: dm(sz: 10, w: FontWeight.w900, c: C.brand, ls: .4),
          ),
        ],
      ),
    );
  }
}

class _PulsingLight extends StatefulWidget {
  const _PulsingLight();
  @override
  State<_PulsingLight> createState() => _PulsingLightState();
}

class _PulsingLightState extends State<_PulsingLight>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  )..repeat(reverse: true);
  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _ctrl,
    child: Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(color: C.brand, shape: BoxShape.circle),
    ),
  );
}

class _Step4Utility extends StatelessWidget {
  final String role;
  final TextEditingController umemeCtrl,
      nwscCtrl,
      landBlockCtrl,
      landPlotCtrl,
      lc1OfficerCtrl;
  final File? utilityBillPhoto, lc1StampPhoto, landTitlePhoto, brsLicensePhoto;
  final bool loading;
  final String? utilityShardId;
  final ValueChanged<File> onPickUtilityBill, onPickLc1, onPickTitle, onPickBrs;
  final VoidCallback onSave;

  const _Step4Utility({
    required this.role,
    required this.umemeCtrl,
    required this.nwscCtrl,
    required this.landBlockCtrl,
    required this.landPlotCtrl,
    required this.lc1OfficerCtrl,
    this.utilityBillPhoto,
    this.lc1StampPhoto,
    this.landTitlePhoto,
    this.brsLicensePhoto,
    required this.loading,
    this.utilityShardId,
    required this.onPickUtilityBill,
    required this.onPickLc1,
    required this.onPickTitle,
    required this.onPickBrs,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label('Umeme Meter Number *'),
        _input(umemeCtrl, 'e.g. 1012345'),
        const SizedBox(height: 16),
        _label('NWSC Account (Optional)'),
        _input(nwscCtrl, 'e.g. NW-9876'),
        const SizedBox(height: 16),
        _filePick(
          'Utility Bill (UMEME / NWSC) (Optional)',
          utilityBillPhoto,
          onPickUtilityBill,
        ),
        const SizedBox(height: 20),
        _label('Land Title Reference (Optional)'),
        Row(
          children: [
            Expanded(child: _input(landBlockCtrl, 'Block number')),
            const SizedBox(width: 10),
            Expanded(child: _input(landPlotCtrl, 'Plot number')),
          ],
        ),
        const SizedBox(height: 16),
        _label('LC1 Authorising Officer (Optional)'),
        _input(lc1OfficerCtrl, 'Officer name shown on the stamp'),
        const SizedBox(height: 16),
        _label('Authority Docs (Optional)'),
        _filePick('LC1 Authority Stamp (Optional)', lc1StampPhoto, onPickLc1),
        const SizedBox(height: 12),
        _filePick('Land Title (Proof) (Optional)', landTitlePhoto, onPickTitle),
        if (role == 'agent') ...[
          const SizedBox(height: 12),
          _filePick('Brokerage / BRS License', brsLicensePhoto, onPickBrs),
        ],
        const SizedBox(height: 32),
        if (utilityShardId == null)
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: loading ? null : onSave,
              child: Text(loading ? 'Syncing...' : 'Sync Shard'),
            ),
          ),
        if (utilityShardId != null)
          const Center(
            child: Text(
              '✔ Utility Shard Synced',
              style: TextStyle(color: C.brand),
            ),
          ),
      ],
    );
  }

  Widget _filePick(String label, File? file, ValueChanged<File> onPick) {
    return GestureDetector(
      onTap: () async {
        final f = await ImagePicker().pickImage(
          source: kIsWeb ? ImageSource.gallery : ImageSource.camera,
          preferredCameraDevice: CameraDevice.rear,
        );
        if (f != null) onPick(File(f.path));
      },
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: file != null ? C.brand.withOpacity(.05) : C.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: file != null ? C.brand : C.border),
        ),
        child: Row(
          children: [
            Icon(
              file != null ? Icons.check_circle : Icons.camera_alt,
              color: file != null ? C.brand : C.dim,
            ),
            const SizedBox(width: 12),
            Text(label, style: syne(sz: 13, c: file != null ? C.brand : C.dim)),
          ],
        ),
      ),
    );
  }
}

class _Step5GPS extends StatelessWidget {
  final Position? pos;
  final bool locked;
  final bool loading;
  final VoidCallback onLock;
  final TextEditingController? phoneCtrl;
  final TextEditingController? whatsappCtrl;
  
  const _Step5GPS({
    this.pos,
    required this.locked,
    required this.loading,
    required this.onLock,
    this.phoneCtrl,
    this.whatsappCtrl,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Icon(
          locked ? Icons.gps_fixed : Icons.location_off,
          size: 80,
          color: locked ? C.brand : C.dim,
        ),
        const SizedBox(height: 24),
        Text(
          locked ? 'Coordinates Locked' : 'GPS Verification',
          style: syne(sz: 18, w: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          'You must be physically present at the property to lock the coordinates.',
          textAlign: TextAlign.center,
          style: dm(c: C.dim),
        ),
        const SizedBox(height: 40),
        if (!locked)
          SizedBox(
            width: 180,
            child: ElevatedButton(
              onPressed: loading ? null : onLock,
              child: Text(loading ? 'Scanning...' : 'Lock Now'),
            ),
          ),
        if (locked) ...[
          Text('${pos?.latitude}, ${pos?.longitude}', style: dm(c: C.dim)),
          const SizedBox(height: 40),
          Align(
            alignment: Alignment.centerLeft,
            child: Text('Contact Information', style: syne(sz: 16, w: FontWeight.bold)),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: phoneCtrl,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(
              labelText: 'Agent Phone Number',
              prefixIcon: Icon(Icons.phone, color: C.dim),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: whatsappCtrl,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(
              labelText: 'Agent WhatsApp Number',
              prefixIcon: Icon(Icons.chat, color: C.brand),
            ),
          ),
        ]
      ],
    );
  }
}

class _Step6Photos extends StatelessWidget {
  final List<File> exterior, interior, bathrooms;
  final File? video;
  final bool loading;
  final bool aiGenerating;
  final Future<void> Function(String, File) onAdd;
  final Function(String, int) onRemove;
  final Future<void> Function(File) onAddVideo;
  final VoidCallback onRemoveVideo;
  final VoidCallback onGenerateAi;

  const _Step6Photos({
    required this.exterior,
    required this.interior,
    required this.bathrooms,
    this.video,
    required this.loading,
    required this.aiGenerating,
    required this.onAdd,
    required this.onRemove,
    required this.onAddVideo,
    required this.onRemoveVideo,
    required this.onGenerateAi,
  });

  @override
  Widget build(BuildContext context) {
    final totalPhotos = exterior.length + interior.length + bathrooms.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _photoRow(context, 'Exterior View', exterior, 'EXTERIOR'),
        const SizedBox(height: 24),
        _photoRow(context, 'Interior & Rooms', interior, 'INTERIOR'),
        const SizedBox(height: 24),
        _photoRow(context, 'Bathrooms', bathrooms, 'BATHROOM'),
        const SizedBox(height: 24),
        _videoSection(context),
        const SizedBox(height: 32),

        // ── NVIDIA Vision Assistant Banner ──
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [C.card, C.brand.withValues(alpha: 0.08)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: C.brand.withValues(alpha: 0.35), width: 1.2),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: C.brand.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.auto_awesome, color: C.brand, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'NVIDIA Vision AI Assistant',
                          style: syne(sz: 14, w: FontWeight.w700, c: C.text),
                        ),
                        Text(
                          'Auto-generate description & detect amenities from photos',
                          style: dm(sz: 11, c: C.dim),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: (loading || aiGenerating) ? null : onGenerateAi,
                  icon: aiGenerating
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: C.bg,
                          ),
                        )
                      : const Icon(Icons.psychology, size: 18),
                  label: Text(
                    aiGenerating
                        ? 'Analyzing Photos with NVIDIA Vision...'
                        : (totalPhotos > 0
                              ? 'Auto-Generate Description & Amenities'
                              : 'Pick Photo to Generate Details'),
                    style: syne(sz: 12, w: FontWeight.w700),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: C.brand,
                    foregroundColor: C.bg,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _videoSection(BuildContext context) {
    final v = video;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _label('Property Video Tour (Max 30s)'),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: C.brand.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: C.brand.withValues(alpha: 0.4), width: 0.8),
              ),
              child: Text(
                '30s MAX',
                style: syne(sz: 9, w: FontWeight.w800, c: C.brand),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (v == null)
          GestureDetector(
            onTap: loading
                ? null
                : () async {
                    final choice = await showModalBottomSheet<String>(
                      context: context,
                      backgroundColor: C.card,
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                      ),
                      builder: (sheetCtx) => SafeArea(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 40,
                                height: 4,
                                margin: const EdgeInsets.only(bottom: 20),
                                decoration: BoxDecoration(
                                  color: C.border,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                              Text('Add Property Video (30s Max)',
                                  style: syne(sz: 16, w: FontWeight.bold)),
                              const SizedBox(height: 6),
                              Text('Compressed and optimized on upload for smooth playback',
                                  style: dm(sz: 11, c: C.dim)),
                              const SizedBox(height: 20),
                              Row(
                                children: [
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () => Navigator.pop(sheetCtx, 'camera'),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(vertical: 20),
                                        decoration: BoxDecoration(
                                          color: C.brand.withValues(alpha: .12),
                                          borderRadius: BorderRadius.circular(16),
                                          border: Border.all(color: C.brand.withValues(alpha: .4)),
                                        ),
                                        child: Column(
                                          children: [
                                            Icon(Icons.videocam, color: C.brand, size: 36),
                                            const SizedBox(height: 8),
                                            Text('Record Video',
                                                style: syne(sz: 12, w: FontWeight.bold, c: C.brand)),
                                            Text('30s limit', style: dm(sz: 10, c: C.dim)),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () => Navigator.pop(sheetCtx, 'gallery'),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(vertical: 20),
                                        decoration: BoxDecoration(
                                          color: C.card,
                                          borderRadius: BorderRadius.circular(16),
                                          border: Border.all(color: C.border),
                                        ),
                                        child: Column(
                                          children: [
                                            Icon(Icons.video_library, color: C.text, size: 36),
                                            const SizedBox(height: 8),
                                            Text('Gallery',
                                                style: syne(sz: 12, w: FontWeight.bold, c: C.text)),
                                            Text('From device', style: dm(sz: 10, c: C.dim)),
                                          ],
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
                    );
                    if (choice == null) return;
                    final picker = ImagePicker();
                    final XFile? vf = await picker.pickVideo(
                      source: choice == 'camera' ? ImageSource.camera : ImageSource.gallery,
                      maxDuration: const Duration(seconds: 30),
                    );
                    if (vf != null) {
                      await onAddVideo(File(vf.path));
                    }
                  },
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
              decoration: BoxDecoration(
                color: C.card,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: C.border,
                  style: BorderStyle.solid,
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: C.brand.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.video_call, color: C.brand, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '+ Add 30s Video Tour (Optional)',
                        style: syne(sz: 13, w: FontWeight.w700, c: C.text),
                      ),
                      Text(
                        'Boost engagement with a 30s walkthrough',
                        style: dm(sz: 11, c: C.dim),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          )
        else
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: C.card,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: C.brand.withValues(alpha: 0.5)),
            ),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: C.brand.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Center(
                    child: Icon(Icons.movie_creation, color: C.brand, size: 24),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              v.path.split(RegExp(r'[/\\]')).last,
                              style: syne(sz: 12, w: FontWeight.w700, c: C.text),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF00E676).withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '30s Tour ✔',
                              style: syne(sz: 9, w: FontWeight.w800, c: const Color(0xFF00E676)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Ready for upload & backend compression (30s max)',
                        style: dm(sz: 10, c: C.dim),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: loading ? null : onRemoveVideo,
                  icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 20),
                  tooltip: 'Remove video',
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _photoRow(BuildContext context, String label, List<File> files, String cat) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label(label),
        SizedBox(
          height: 100,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              GestureDetector(
                onTap: loading
                    ? null
                    : () async {
                        // Show camera/gallery choice sheet
                        final choice = await showModalBottomSheet<String>(
                          context: context,
                          backgroundColor: C.card,
                          shape: const RoundedRectangleBorder(
                            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                          ),
                          builder: (sheetCtx) => SafeArea(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 40, height: 4,
                                    margin: const EdgeInsets.only(bottom: 20),
                                    decoration: BoxDecoration(
                                      color: C.border,
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                  Text('Add ${label} Photo',
                                      style: syne(sz: 16, w: FontWeight.bold)),
                                  const SizedBox(height: 20),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: GestureDetector(
                                          onTap: () => Navigator.pop(sheetCtx, 'camera'),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(vertical: 20),
                                            decoration: BoxDecoration(
                                              color: C.brand.withOpacity(.12),
                                              borderRadius: BorderRadius.circular(16),
                                              border: Border.all(color: C.brand.withOpacity(.4)),
                                            ),
                                            child: Column(
                                              children: [
                                                Icon(Icons.camera_alt, color: C.brand, size: 36),
                                                const SizedBox(height: 8),
                                                Text('Necxa Camera',
                                                    style: syne(sz: 12, w: FontWeight.bold, c: C.brand)),
                                                Text('Shoot now', style: dm(sz: 10, c: C.dim)),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        child: GestureDetector(
                                          onTap: () => Navigator.pop(sheetCtx, 'gallery'),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(vertical: 20),
                                            decoration: BoxDecoration(
                                              color: C.card,
                                              borderRadius: BorderRadius.circular(16),
                                              border: Border.all(color: C.border),
                                            ),
                                            child: Column(
                                              children: [
                                                Icon(Icons.photo_library, color: C.text, size: 36),
                                                const SizedBox(height: 8),
                                                Text('Gallery',
                                                    style: syne(sz: 12, w: FontWeight.bold, c: C.text)),
                                                Text('From device', style: dm(sz: 10, c: C.dim)),
                                              ],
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
                        );
                        if (choice == null) return;
                        XFile? f;
                        if (choice == 'camera') {
                          f = await ImagePicker().pickImage(
                            source: ImageSource.camera,
                            preferredCameraDevice: CameraDevice.rear,
                            imageQuality: 90,
                          );
                        } else {
                          f = await ImagePicker().pickImage(
                            source: ImageSource.gallery,
                            imageQuality: 90,
                          );
                        }
                        if (f != null) await onAdd(cat, File(f.path));
                      },
                child: Container(
                  width: 100,
                  decoration: BoxDecoration(
                    color: C.card,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: C.border),
                  ),
                  child: loading
                      ? const Padding(
                          padding: EdgeInsets.all(34),
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.add_a_photo, color: C.dim),
                            const SizedBox(height: 4),
                            Text('+ Photo', style: dm(sz: 9, c: C.dim)),
                          ],
                        ),
                ),
              ),
              ...files.asMap().entries.map((entry) {
                final index = entry.key;
                final f = entry.value;
                return Stack(
                  children: [
                    Container(
                      width: 100,
                      height: 100,
                      margin: const EdgeInsets.only(left: 12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        image: DecorationImage(
                          image: FileImage(f),
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                    Positioned(
                      top: 4,
                      right: 4,
                      child: GestureDetector(
                        onTap: () => onRemove(cat, index),
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: const BoxDecoration(
                            color: Colors.black54,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.close,
                            size: 12,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              }),
            ],
          ),
        ),
      ],
    );
  }
}

class _Step7Review extends StatelessWidget {
  final String title, role, propType, price, priceType;
  final String? mintEventId;
  final bool idVerified,
      faceVerified,
      gpsLocked,
      submitted,
      loading,
      videoAttached,
      exclusivityAccepted;
  final int photoCount;
  final ValueChanged<bool> onToggleExclusivity;
  final VoidCallback onSubmit;
  final VoidCallback onReturnHome;

  const _Step7Review({
    required this.title,
    required this.role,
    required this.propType,
    required this.price,
    required this.priceType,
    this.mintEventId,
    required this.idVerified,
    required this.faceVerified,
    required this.gpsLocked,
    required this.submitted,
    required this.loading,
    required this.photoCount,
    this.videoAttached = false,
    required this.exclusivityAccepted,
    required this.onToggleExclusivity,
    required this.onSubmit,
    required this.onReturnHome,
  });

  @override
  Widget build(BuildContext context) {
    if (submitted) return _success(context);
    return Column(
      children: [
        _reviewCard(
          'Identity Shard',
          idVerified && faceVerified ? 'Verified ✔' : 'Required ❌',
        ),
        _reviewCard('GPS Node', gpsLocked ? 'Locked ✔' : 'Required ❌'),
        _reviewCard(
          'Photos',
          photoCount > 0 ? '$photoCount Uploaded ✔' : 'Required ❌',
        ),
        _reviewCard(
          'Video Tour',
          videoAttached ? '30s Tour Attached ✔' : 'Optional (Not added)',
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: C.brand.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: exclusivityAccepted
                  ? C.green.withValues(alpha: 0.6)
                  : C.brand.withValues(alpha: 0.45),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.lock_clock, color: C.brand, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '10-Day Transparency & Exclusivity Rule',
                      style: syne(sz: 13, w: FontWeight.w800, c: C.text),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'By listing this house on Necxa, the owner or listing agent agrees NOT to give it out outside Necxa for 10 days. After 10 days, if it has not been taken on Necxa, you are free to give it out to anyone off-platform or on any other platform.',
                style: dm(sz: 12, h: 1.45, c: C.sub),
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: C.green,
                value: exclusivityAccepted,
                onChanged: loading
                    ? null
                    : (val) => onToggleExclusivity(val ?? false),
                title: Text(
                  'I agree to keep this house exclusive to Necxa for 10 days for transparency.',
                  style: dm(sz: 12, w: FontWeight.w700, c: C.text),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: loading ? null : onSubmit,
            child: Text(loading ? 'MINTING...' : 'Synthesize & Mint'),
          ),
        ),
      ],
    );
  }

  Widget _reviewCard(String label, String val) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: C.border),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: syne(sz: 14)),
          Text(val, style: syne(c: C.dim)),
        ],
      ),
    );
  }

  Widget _success(BuildContext ctx) {
    return Center(
      child: Column(
        children: [
          Icon(Icons.stars, size: 80, color: C.brand),
          const SizedBox(height: 20),
          Text(
            'Listing Minted!',
            style: syne(sz: 24, w: FontWeight.w900, c: C.brand),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF00E676).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFF00E676)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.verified, color: Color(0xFF00E676), size: 16),
                const SizedBox(width: 6),
                Text(
                  '100% Certified On-Site Creation',
                  style: syne(sz: 12, w: FontWeight.w800, c: const Color(0xFF00E676)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: C.brand.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: C.brand.withValues(alpha: 0.4)),
            ),
            child: Text(
              '10-Day Necxa Transparency Window Active — Off-platform handover locked for 10 days',
              textAlign: TextAlign.center,
              style: dm(sz: 11, w: FontWeight.w700, c: C.brand),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Your event ID: ${mintEventId ?? "PENDING"}',
            style: dm(c: C.dim),
          ),
          const SizedBox(height: 40),
          ElevatedButton(
            onPressed: onReturnHome,
            child: const Text('Back to Home'),
          ),
        ],
      ),
    );
  }
}

// -- Helpers -----------------------------------------------------------------

Widget _label(String text) => Padding(
  padding: const EdgeInsets.only(bottom: 8),
  child: Text(
    text.toUpperCase(),
    style: syne(sz: 11, w: FontWeight.bold, c: C.dim, ls: 1),
  ),
);

Widget _input(
  TextEditingController ctrl,
  String hint, {
  int maxLines = 1,
  TextInputType keyboard = TextInputType.text,
}) => TextField(
  controller: ctrl,
  maxLines: maxLines,
  keyboardType: keyboard,
  style: dm(),
  decoration: InputDecoration(
    hintText: hint,
    filled: true,
    fillColor: C.card,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: C.border),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: C.border),
    ),
  ),
);

Widget _chip(String label, bool sel, VoidCallback onTap, {IconData? icon}) => GestureDetector(
  onTap: onTap,
  child: Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
    decoration: BoxDecoration(
      color: sel ? C.brand.withOpacity(.12) : C.card,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: sel ? C.brand : C.border),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 14, color: sel ? C.brand : C.dim),
          const SizedBox(width: 6),
        ],
        Text(
          label,
          style: syne(sz: 12, w: FontWeight.w700, c: sel ? C.brand : C.dim),
        ),
      ],
    ),
  ),
);

class _ScannerOverlayPainter extends CustomPainter {
  final bool documentMode;
  final bool holdingMode;
  final double progress;
  final bool isSuccessCapture;

  _ScannerOverlayPainter({
    required this.documentMode,
    this.holdingMode = false,
    required this.progress,
    this.isSuccessCapture = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()..color = Colors.black.withOpacity(0.55);
    final bgPath = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height));

    if (holdingMode) {
      // ── HOLDING MODE: ID guide on left, face guide on right (Photo 2) ──
      const topPad = 20.0;
      const bottomPad = 20.0;
      const sidePad = 14.0;
      const gap = 16.0;

      final availableW = size.width - (sidePad * 2) - gap;
      final idW = availableW * 0.52;
      final faceW = availableW * 0.48;
      final areaH = size.height - topPad - bottomPad;

      // Face area (centered vertically, slightly taller)
      final faceH = (areaH * 0.88).clamp(0.0, areaH);
      final faceTop = topPad + (areaH - faceH) / 2;
      final faceRect = Rect.fromLTWH(
        sidePad + idW + gap,
        faceTop,
        faceW,
        faceH,
      );
      final faceRRect = RRect.fromRectAndRadius(
        faceRect,
        const Radius.circular(22),
      );

      // Left ID card area (standard landscape ID-1 card ratio: 1.586)
      final idH = (idW / 1.586).clamp(0.0, areaH * 0.78);
      // Positioned slightly lower to match natural hand holding
      final idTop = topPad + (areaH - idH) * 0.58;
      final idRect = Rect.fromLTWH(sidePad, idTop, idW, idH);
      final idRRect = RRect.fromRectAndRadius(
        idRect,
        const Radius.circular(16),
      );

      // Combine cutouts from dark translucent backdrop
      final combinedCutout = Path.combine(
        PathOperation.union,
        Path()..addRRect(faceRRect),
        Path()..addRRect(idRRect),
      );
      final maskPath = Path.combine(
        PathOperation.difference,
        bgPath,
        combinedCutout,
      );
      canvas.drawPath(maskPath, bgPaint);

      // Cyan corner brackets on Face area (exact match to screenshot)
      final faceBracketPaint = Paint()
        ..color = const Color(0xFF00E5FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round;
      final fr = faceRect;
      const fLen = 22.0;
      const fRad = 18.0;

      // Top-left
      canvas.drawPath(
        Path()
          ..moveTo(fr.left, fr.top + fLen)
          ..lineTo(fr.left, fr.top + fRad)
          ..arcToPoint(
            Offset(fr.left + fRad, fr.top),
            radius: const Radius.circular(fRad),
          )
          ..lineTo(fr.left + fLen, fr.top),
        faceBracketPaint,
      );
      // Top-right
      canvas.drawPath(
        Path()
          ..moveTo(fr.right - fLen, fr.top)
          ..lineTo(fr.right - fRad, fr.top)
          ..arcToPoint(
            Offset(fr.right, fr.top + fRad),
            radius: const Radius.circular(fRad),
          )
          ..lineTo(fr.right, fr.top + fLen),
        faceBracketPaint,
      );
      // Bottom-left
      canvas.drawPath(
        Path()
          ..moveTo(fr.left, fr.bottom - fLen)
          ..lineTo(fr.left, fr.bottom - fRad)
          ..arcToPoint(
            Offset(fr.left + fRad, fr.bottom),
            radius: const Radius.circular(fRad),
          )
          ..lineTo(fr.left + fLen, fr.bottom),
        faceBracketPaint,
      );
      // Bottom-right
      canvas.drawPath(
        Path()
          ..moveTo(fr.right - fLen, fr.bottom)
          ..lineTo(fr.right - fRad, fr.bottom)
          ..arcToPoint(
            Offset(fr.right, fr.bottom - fRad),
            radius: const Radius.circular(fRad),
          )
          ..lineTo(fr.right, fr.bottom - fLen),
        faceBracketPaint,
      );

      // Delicate cyan face oval inside brackets (matching Photo 2)
      final faceOvalPaint = Paint()
        ..color = const Color(0xFF00E5FF).withValues(alpha: 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0;
      final ovalRect = Rect.fromCenter(
        center: fr.center,
        width: fr.width * 0.82,
        height: fr.height * 0.90,
      );
      canvas.drawOval(ovalRect, faceOvalPaint);

      // Yellow rounded rectangle border on ID area
      final idBorder = Paint()
        ..color = const Color(0xFFFFD54F)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4;
      canvas.drawRRect(idRRect, idBorder);

      return;
    }

    Path cutoutPath;
    Rect cutoutRect;

    if (documentMode) {
      final w = size.width * 0.83;
      final h = w / 1.586;
      cutoutRect = Rect.fromCenter(
        center: Offset(size.width / 2, size.height / 2),
        width: w,
        height: h,
      );
      cutoutPath = Path()
        ..addRRect(
          RRect.fromRectAndRadius(cutoutRect, const Radius.circular(22)),
        );
    } else {
      final h = size.height * 0.85;
      final w = h * 0.72;
      cutoutRect = Rect.fromCenter(
        center: Offset(size.width / 2, size.height / 2),
        width: w,
        height: h,
      );
      cutoutPath = Path()..addOval(cutoutRect);
    }

    final maskPath = Path.combine(PathOperation.difference, bgPath, cutoutPath);
    canvas.drawPath(maskPath, bgPaint);

    if (documentMode) {
      final docBorderPaint = Paint()
        ..color = C.text.withOpacity(0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5;
      canvas.drawPath(cutoutPath, docBorderPaint);
    } else {
      if (isSuccessCapture) {
        final successPaint = Paint()
          ..color = const Color(0xFF00E676)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4.2
          ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 4);
        canvas.drawOval(cutoutRect, successPaint);
      } else {
        final dimPaint = Paint()
          ..color = C.text.withOpacity(0.2)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0;
        canvas.drawOval(cutoutRect, dimPaint);

        final sweepPaint = Paint()
          ..color = const Color(0xFF00E5FF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 3);

        final startAngle =
            (progress * 2 * 3.141592653589793) - (3.141592653589793 / 2);
        const sweepAngle = 3.141592653589793 * 0.45;
        canvas.drawArc(cutoutRect, startAngle, sweepAngle, false, sweepPaint);
        canvas.drawArc(
          cutoutRect,
          startAngle + 3.141592653589793,
          sweepAngle,
          false,
          sweepPaint,
        );
      }

      final cx = size.width / 2;
      final cy = size.height / 2;
      const padding = 14.0;
      final hw = cutoutRect.width / 2 + padding;
      final hh = cutoutRect.height / 2 + padding;
      const len = 22.0;

      final cornerPaint = Paint()
        ..color = isSuccessCapture
            ? const Color(0xFF00E676)
            : C.text.withOpacity(0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round;

      canvas.drawPath(
        Path()
          ..moveTo(cx - hw, cy - hh + len)
          ..lineTo(cx - hw, cy - hh)
          ..lineTo(cx - hw + len, cy - hh),
        cornerPaint,
      );
      canvas.drawPath(
        Path()
          ..moveTo(cx + hw - len, cy - hh)
          ..lineTo(cx + hw, cy - hh)
          ..lineTo(cx + hw, cy - hh + len),
        cornerPaint,
      );
      canvas.drawPath(
        Path()
          ..moveTo(cx - hw, cy + hh - len)
          ..lineTo(cx - hw, cy + hh)
          ..lineTo(cx - hw + len, cy + hh),
        cornerPaint,
      );
      canvas.drawPath(
        Path()
          ..moveTo(cx + hw, cy + hh - len)
          ..lineTo(cx + hw, cy + hh)
          ..lineTo(cx + hw - len, cy + hh),
        cornerPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ScannerOverlayPainter oldDelegate) {
    return oldDelegate.documentMode != documentMode ||
        oldDelegate.holdingMode != holdingMode ||
        oldDelegate.progress != progress ||
        oldDelegate.isSuccessCapture != isSuccessCapture;
  }
}



