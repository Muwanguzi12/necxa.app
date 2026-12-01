import 'package:flutter/material.dart';
import 'package:camera/camera.dart' hide ImageFormat;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:universal_io/io.dart';
import 'dart:async';
import 'dart:ui' as ui show ImageFilter;
import 'package:flutter/services.dart';
import '../theme.dart';
import 'pro_media_editor_screen.dart';
import 'responsive_media_editor.dart';
import '../widgets/campaign_ui_kit.dart';
import '../utils/content_sanitizer.dart';
import 'package:video_compress/video_compress.dart';
import 'package:video_thumbnail/video_thumbnail.dart';
import 'necxa_camera_capture_screen.dart';
import '../main.dart' show cameras;
import '../app_state.dart';
import '../models/music_models.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:geolocator/geolocator.dart';
import '../services/media_compression_service.dart';
import '../widgets/vault_buy_shards_overlay.dart';
import '../services/editor_export_service.dart';
import '../services/ai_service.dart';
import '../utils/error_handler.dart';
import '../models/camera_studio_result.dart';
import '../services/filter_catalogue_service.dart';

// --------------------------------------------------------------
// CREATOR TYPE ENUM
// --------------------------------------------------------------
enum CreatorType {
  unified, // ??  Automatic Content Selector (Photo/Video/Music)
  artist, // ?????  Artist Hub (Visual mood + beat track)
  audio, // ???  Podcast & Voice (Simplified audio-first)
}

enum _LiveCapturePreviewState {
  idle,
  permissionRequired,
  initializing,
  ready,
  unavailable,
}

class _PublishingStageException implements Exception {
  final String stage;
  final String userMessage;
  final Object cause;

  const _PublishingStageException({
    required this.stage,
    required this.userMessage,
    required this.cause,
  });

  @override
  String toString() => 'Publishing failed at $stage: $cause';
}

extension CreatorTypeX on CreatorType {
  String get label {
    switch (this) {
      case CreatorType.unified:
        return 'Create';
      case CreatorType.artist:
        return 'Artist Hub';
      case CreatorType.audio:
        return 'Voice & Music';
    }
  }

  String get subtitle {
    switch (this) {
      case CreatorType.unified:
        return 'Automatic selector for photos, videos, and music';
      case CreatorType.artist:
        return 'Select visual mood � Add your own beat';
      case CreatorType.audio:
        return 'Record or upload your next hit or podcast';
    }
  }

  String get emoji {
    switch (this) {
      case CreatorType.unified:
        return '?';
      case CreatorType.artist:
        return '?????';
      case CreatorType.audio:
        return '???';
    }
  }

  bool get hasMusicLayer => true;
  bool get hasAudio => true;
  bool get isArtist => this == CreatorType.artist;
  bool get isUnified => this == CreatorType.unified;
}

// --------------------------------------------------------------
// UPLOAD SCREEN
// --------------------------------------------------------------
class UploadScreen extends StatefulWidget {
  final AppState state;
  final MusicTrack? initialTrack;
  final String? initialObjective;
  final Map<String, dynamic>? initialLinkedListing;
  const UploadScreen({
    super.key,
    required this.state,
    this.initialTrack,
    this.initialObjective,
    this.initialLinkedListing,
  });

  @override
  State<UploadScreen> createState() => _UploadScreenState();
}

class _UploadScreenState extends State<UploadScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  // -- Navigation ----------------------------------------------
  // NEW Campaign Hierarchy
  // Step 0: Goal Selection
  // Step 1: Setup (Budget/Target/Category)
  // Step 2: Creative (Film Hub)
  // Step 3: Review & Publish
  int _step = 0;
  String? _objectiveId; // awareness, conversion, sales

  // -- Creative Metadata ---------------------------------------
  MusicTrack? _bakedTrack;
  File? _visualFile;
  List<File> _multiFiles = [];
  final List<File> _productPhotos = []; // ?? Miniature product photos for Sales
  bool _isVideo = false;
  File? _preparedThumbnailFile;
  Map<String, dynamic>? _aiVerification;
  bool _visualAlreadyCompressed = false;
  bool _audioBakedIntoVisual = false;
  bool _expectedEmbeddedAudio = false;
  List<File>? _preparedVisualFiles;
  Map<String, dynamic>? _uploadedMediaCache;
  final Map<String, Map<String, dynamic>> _uploadedFileCache =
      <String, Map<String, dynamic>>{};
  NecxaFilterMeta? _cameraFilter;
  double _cameraFilterIntensity = 1.0;

  // -- Audio / Recording --
  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();
  File? _audioFile;
  Timer? _recTimer;

  // -- Artist Hub --
  File? _beatCoverFile;
  File? _artistArtFile;

  // -- Layers --
  List<Map<String, dynamic>> _overlays = [];
  File? _voiceOverFile;
  final Map<int, double> _startOffsets = {};
  final Map<int, double> _endOffsets = {};

  // -- Setup Metadata ------------------------------------------
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _descController = TextEditingController();
  final TextEditingController _tagsController = TextEditingController();
  final TextEditingController _priceController = TextEditingController();
  final TextEditingController _skuController = TextEditingController();
  final TextEditingController _stockController = TextEditingController();
  final TextEditingController _weightController = TextEditingController();
  final TextEditingController _lengthController = TextEditingController();
  final TextEditingController _widthController = TextEditingController();
  final TextEditingController _heightController = TextEditingController();

  String _title = '';
  String _desc = '';
  String _tags = '';
  final String _category = 'Standard';
  String _price = '';
  String _sku = '';
  String _stock = '';
  Map<String, dynamic>? _linkedListing;
  double? _pickupLatitude;
  double? _pickupLongitude;

  // -- Product Promotion Campaign Settings (Necxa Coins) --
  int _promotionDailySpend = 20; // Default 20 Coins / day
  int _promotionDurationDays = 7; // Default 7 days
  int get _totalPromotionCoins => _promotionDailySpend * _promotionDurationDays;

  void _openTopUpModal([int? neededCoins]) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => VaultBuyShardsOverlay(
        state: widget.state,
        minimumNcx: neededCoins ?? 0,
        purchaseContextType: 'product_promotion',
        purchaseContextId: _linkedListing?['id']?.toString(),
      ),
    ).then((_) {
      if (mounted) setState(() {});
    });
  }

  // -- Sync State ----------------------------------------------
  bool _isOptimizing = false;
  String _optimizingStatus = "";
  bool _agreedToPolicies = false;

  CameraController? _livePreviewController;
  CameraLensDirection _livePreviewLens = CameraLensDirection.front;
  _LiveCapturePreviewState _livePreviewState = _LiveCapturePreviewState.idle;
  int _livePreviewGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.initialLinkedListing != null) {
      _linkedListing = widget.initialLinkedListing;
      _objectiveId = 'sales';
      _title = _linkedListing!['title']?.toString() ?? '';
      _titleController.text = _title;
      _desc = _linkedListing!['description']?.toString() ?? '';
      _descController.text = _desc;
      _price = (_linkedListing!['price_ugx'] ?? _linkedListing!['price'] ?? '').toString();
      _priceController.text = _price;
      _sku = _linkedListing!['sku']?.toString() ?? '';
      _skuController.text = _sku;
      _stock = (_linkedListing!['stock_count'] ?? _linkedListing!['stock'] ?? '').toString();
      _stockController.text = _stock;
      if (_linkedListing!['weight_kg'] != null) {
        _weightController.text = _linkedListing!['weight_kg'].toString();
      }
      if (_linkedListing!['length_cm'] != null) {
        _lengthController.text = _linkedListing!['length_cm'].toString();
      }
      if (_linkedListing!['width_cm'] != null) {
        _widthController.text = _linkedListing!['width_cm'].toString();
      }
      if (_linkedListing!['height_cm'] != null) {
        _heightController.text = _linkedListing!['height_cm'].toString();
      }
      if (_linkedListing!['latitude'] != null) {
        _pickupLatitude = (_linkedListing!['latitude'] as num).toDouble();
      }
      if (_linkedListing!['longitude'] != null) {
        _pickupLongitude = (_linkedListing!['longitude'] as num).toDouble();
      }
      _step = 2; // Jump straight to Film Hub to capture or upload promotional reel!
    } else if (widget.initialObjective != null && widget.initialObjective!.isNotEmpty) {
      _objectiveId = widget.initialObjective;
      _step = 1; // Jump straight into Campaign Details / Sales Product setup
    }
    _bakedTrack = widget.initialTrack;
    if (_bakedTrack != null) {
      _title = _bakedTrack!.title;
      _titleController.text = _title;
    }

    _titleController.addListener(() => _title = _titleController.text);
    _descController.addListener(() => _desc = _descController.text);
    _tagsController.addListener(() => _tags = _tagsController.text);
    _priceController.addListener(() => _price = _priceController.text);
    _skuController.addListener(() => _sku = _skuController.text);
    _stockController.addListener(() => _stock = _stockController.text);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _livePreviewGeneration++;
    final livePreviewController = _livePreviewController;
    _livePreviewController = null;
    unawaited(livePreviewController?.dispose());
    _recTimer?.cancel();
    _recorder.dispose();
    _player.dispose();
    _titleController.dispose();
    _descController.dispose();
    _tagsController.dispose();
    _priceController.dispose();
    _skuController.dispose();
    _stockController.dispose();
    _weightController.dispose();
    _lengthController.dispose();
    _widthController.dispose();
    _heightController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_shouldRunLivePreview) unawaited(_startLivePreview());
      return;
    }
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      unawaited(_stopLivePreview());
    }
  }

  bool get _shouldRunLivePreview =>
      mounted && _step == 2 && _objectiveId == 'awareness';

  Future<void> _startLivePreview() async {
    if (!_shouldRunLivePreview) return;
    if (_livePreviewState == _LiveCapturePreviewState.initializing) return;
    final activeController = _livePreviewController;
    if (_livePreviewState == _LiveCapturePreviewState.ready &&
        activeController != null &&
        activeController.value.isInitialized &&
        activeController.description.lensDirection == _livePreviewLens) {
      return;
    }

    PermissionStatus permission;
    try {
      permission = await Permission.camera.status;
    } catch (error) {
      debugPrint('Live preview permission check failed: $error');
      if (mounted) {
        setState(
          () => _livePreviewState = _LiveCapturePreviewState.unavailable,
        );
      }
      return;
    }
    if (!permission.isGranted) {
      await _stopLivePreview(
        nextState: _LiveCapturePreviewState.permissionRequired,
      );
      return;
    }
    if (cameras.isEmpty) {
      await _stopLivePreview(nextState: _LiveCapturePreviewState.unavailable);
      return;
    }

    final generation = ++_livePreviewGeneration;
    final previousController = _livePreviewController;
    _livePreviewController = null;
    if (mounted) {
      setState(() => _livePreviewState = _LiveCapturePreviewState.initializing);
    }
    await previousController?.dispose();
    if (!_shouldRunLivePreview || generation != _livePreviewGeneration) return;

    final description = cameras.firstWhere(
      (camera) => camera.lensDirection == _livePreviewLens,
      orElse: () => cameras.first,
    );
    final controller = CameraController(
      description,
      ResolutionPreset.medium,
      enableAudio: false,
    );
    try {
      await controller.initialize();
      if (!_shouldRunLivePreview || generation != _livePreviewGeneration) {
        await controller.dispose();
        return;
      }
      _livePreviewController = controller;
      _livePreviewLens = description.lensDirection;
      if (mounted) {
        setState(() => _livePreviewState = _LiveCapturePreviewState.ready);
      }
    } on CameraException catch (error) {
      await controller.dispose();
      if (!mounted || generation != _livePreviewGeneration) return;
      final permissionDenied =
          error.code == 'CameraAccessDenied' ||
          error.code == 'CameraAccessDeniedWithoutPrompt' ||
          error.code == 'CameraAccessRestricted';
      setState(
        () => _livePreviewState = permissionDenied
            ? _LiveCapturePreviewState.permissionRequired
            : _LiveCapturePreviewState.unavailable,
      );
    } catch (error) {
      debugPrint('Live capture preview failed: $error');
      await controller.dispose();
      if (mounted && generation == _livePreviewGeneration) {
        setState(
          () => _livePreviewState = _LiveCapturePreviewState.unavailable,
        );
      }
    }
  }

  Future<void> _stopLivePreview({
    _LiveCapturePreviewState nextState = _LiveCapturePreviewState.idle,
  }) async {
    _livePreviewGeneration++;
    final controller = _livePreviewController;
    _livePreviewController = null;
    if (mounted && _livePreviewState != nextState) {
      setState(() => _livePreviewState = nextState);
    }
    await controller?.dispose();
  }

  Future<void> _enableLivePreviewCamera() async {
    var permission = await Permission.camera.request();
    if (permission.isPermanentlyDenied || permission.isRestricted) {
      await openAppSettings();
      permission = await Permission.camera.status;
    }
    if (!mounted) return;
    if (permission.isGranted) {
      await _startLivePreview();
    } else {
      setState(
        () => _livePreviewState = _LiveCapturePreviewState.permissionRequired,
      );
    }
  }

  // -- Helpers ---------------------------------------------------
  void _err(String m) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(m), backgroundColor: C.red));

  List<String> _cleanTags(String raw) =>
      ContentSanitizer.generateUnifiedTagPayload(raw, _desc);

  Future<void> _capturePickupLocation() async {
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      _err('Pickup location permission is required for delivery pricing');
      return;
    }
    final position = await Geolocator.getCurrentPosition(
      desiredAccuracy: LocationAccuracy.high,
    );
    if (!mounted) return;
    setState(() {
      _pickupLatitude = position.latitude;
      _pickupLongitude = position.longitude;
    });
  }

  // -- Media pickers ---------------------------------------------
  Future<void> _processResult(
    XFile? f,
    bool isVideo, {
    bool isFastSync = false,
  }) async {
    if (f == null) {
      return;
    }
    final file = File(f.path);
    _audioBakedIntoVisual = false;
    _expectedEmbeddedAudio = false;
    _visualAlreadyCompressed = false;
    _preparedVisualFiles = null;
    _uploadedMediaCache = null;
    _uploadedFileCache.clear();
    if (!mounted) return;
    final resumeLivePreview = _shouldRunLivePreview;
    if (resumeLivePreview) await _stopLivePreview();
    if (!mounted) return;
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ResponsiveMediaEditor(
          state: widget.state,
          initialImage: isVideo ? null : file,
          initialVideo: isVideo ? file : null,
          initialTrack: _bakedTrack,
          multiFiles: _multiFiles,
          isFastSync: isFastSync,
          initialFilter: _cameraFilter,
          initialFilterIntensity: _cameraFilterIntensity,
        ),
      ),
    );
    if (resumeLivePreview && _shouldRunLivePreview) {
      unawaited(_startLivePreview());
    }

    if (result is EditorExportResult && result.success) {
      final outputPath = result.outputPath;
      if (outputPath == null || outputPath.isEmpty) {
        _err('The verified export did not contain a publishable video');
        return;
      }
      final preparedVideo = File(outputPath);
      if (!await preparedVideo.exists()) {
        _err(
          'The verified export is no longer available. Please export again.',
        );
        return;
      }
      final thumbnailPath = result.thumbnailPath;
      final preparedThumbnail = thumbnailPath == null
          ? null
          : File(thumbnailPath);
      if (preparedThumbnail != null && !await preparedThumbnail.exists()) {
        _err(
          'The verified thumbnail is no longer available. Please export again.',
        );
        return;
      }
      if (!mounted) return;
      setState(() {
        _visualFile = preparedVideo;
        _multiFiles = [];
        _isVideo = true;
        _preparedThumbnailFile = preparedThumbnail;
        _aiVerification = {
          ...result.verificationPayload,
          'verified': true,
          'source': 'mobile_editor',
        };
        _visualAlreadyCompressed = true;
        _audioBakedIntoVisual = true;
        _expectedEmbeddedAudio = result.audioExpected;
        _preparedVisualFiles = [preparedVideo];
        _uploadedMediaCache = null;
        _uploadedFileCache.clear();
        _step = 3;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Verified. Ready to publish.')),
      );
      return;
    }

    if (result is Map) {
      final List? sequence = result['sequence'];
      final File? combinedFile = result['combined_file'];
      final File? enhanced =
          combinedFile ??
          (sequence != null && sequence.isNotEmpty
              ? (sequence.first as VideoClip).file
              : null);
      final MusicTrack? track = result['track'];

      if (sequence != null && sequence.isNotEmpty) {
        setState(() {
          if (combinedFile != null) {
            // A flattened desktop timeline is one final publishable video.
            _multiFiles = [];
          } else if (sequence.first is VideoClip) {
            _multiFiles = (sequence as List<VideoClip>)
                .map((c) => c.file)
                .toList();
          } else {
            _multiFiles = sequence as List<File>;
          }
        });
      }

      if (enhanced != null || (sequence != null && sequence.isNotEmpty)) {
        setState(() {
          _visualFile = enhanced;
          _isVideo = enhanced?.path.toLowerCase().endsWith('.mp4') ?? isVideo;
          _bakedTrack = track;
          _overlays = result['overlays'] ?? [];
          _voiceOverFile = result['voice_over'];
          _preparedThumbnailFile = null;
          _aiVerification = null;
          _visualAlreadyCompressed = combinedFile != null;
          _audioBakedIntoVisual = combinedFile != null;
          _expectedEmbeddedAudio = result['audio_expected'] == true;
          _preparedVisualFiles = combinedFile == null ? null : [combinedFile];
          _uploadedMediaCache = null;
          _uploadedFileCache.clear();
          if (track != null && (_title.isEmpty || _title == 'Original Sound')) {
            _title = track.title;
            _titleController.text = _title;
          }
          _step = 3; // Jump straight to Final Review.
        });
      }
    }
  }

  Future<void> _pickUnifiedMedia() async {
    // ?? TikTok Style: Pick multiple media (Images & Videos)
    final resumeLivePreview = _shouldRunLivePreview;
    if (resumeLivePreview) await _stopLivePreview();
    if (!mounted) return;
    try {
      final res = await ImagePicker().pickMultipleMedia();
      if (res.isNotEmpty) {
        setState(() {
          _audioBakedIntoVisual = false;
          _expectedEmbeddedAudio = false;
          _visualAlreadyCompressed = false;
          _preparedVisualFiles = null;
          _multiFiles = res.map((x) => File(x.path)).toList();
          _visualFile = _multiFiles.first;
          _isVideo =
              _visualFile!.path.toLowerCase().endsWith('.mp4') ||
              _visualFile!.path.toLowerCase().endsWith('.mov');
        });
        await _processResult(res.first, _isVideo);
      }
    } finally {
      if (resumeLivePreview && _shouldRunLivePreview) {
        unawaited(_startLivePreview());
      }
    }
  }

  Future<void> _captureMedia() async {
    if (cameras.isEmpty) {
      if (mounted) {
        setState(
          () => _livePreviewState = _LiveCapturePreviewState.unavailable,
        );
      }
      _err('No cameras detected on this device');
      return;
    }

    final resumeLivePreview = _shouldRunLivePreview;
    if (resumeLivePreview) await _stopLivePreview();
    if (!mounted) return;
    try {
      final dynamic result = await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => NecxaCameraCaptureScreen(
            cameras: cameras,
            initialLensDirection: _livePreviewLens,
            onLensChanged: (direction) => _livePreviewLens = direction,
          ),
        ),
      );

      if (!mounted) return;
      if (result == 'OPEN_GALLERY') {
        await _pickUnifiedMedia();
      } else if (result is CameraStudioResult) {
        setState(() {
          _audioBakedIntoVisual = false;
          _expectedEmbeddedAudio = false;
          _visualAlreadyCompressed = false;
          _preparedVisualFiles = null;
          _multiFiles = [..._multiFiles, ...result.clips];
          _visualFile = _multiFiles.isNotEmpty ? _multiFiles.first : null;
          _isVideo = true;
          _cameraFilter = result.filter;
          _cameraFilterIntensity = result.filterIntensity;
        });
        if (_multiFiles.isNotEmpty) {
          await _processResult(XFile(_multiFiles.first.path), true);
        }
      } else if (result is File) {
        await _processResult(XFile(result.path), true);
      } else if (result is List<File>) {
        setState(() {
          _audioBakedIntoVisual = false;
          _expectedEmbeddedAudio = false;
          _visualAlreadyCompressed = false;
          _preparedVisualFiles = null;
          _multiFiles = [..._multiFiles, ...result];
          _visualFile = _multiFiles.first;
          _isVideo = true;
        });
        await _processResult(XFile(_multiFiles.first.path), true);
      }
    } finally {
      if (resumeLivePreview && _shouldRunLivePreview) {
        unawaited(_startLivePreview());
      }
    }
  }

  // -- Step navigation --------------------------------------------
  void _next() {
    if (_step == 0) {
      if (_objectiveId == null) {
        _err('Select an objective to continue');
        return;
      }
    }
    if (_step == 1) {
      if (_title.isEmpty) {
        _err('Headline is required');
        return;
      }
      if (_objectiveId == 'sales' && _linkedListing == null && _price.isEmpty) {
        _err('Price is required for sales');
        return;
      }
      if (_objectiveId == 'sales' &&
          _linkedListing == null &&
          !RegExp(r'^\d{4}[A-Za-z]{3}$').hasMatch(_sku.trim())) {
        _err(
          'SKU is required and must contain 4 digits followed by 3 letters (example: 1234ABC)',
        );
        return;
      }
      if (_objectiveId == 'sales' &&
          _linkedListing == null &&
          (double.tryParse(_weightController.text) == null ||
              double.tryParse(_lengthController.text) == null ||
              double.tryParse(_widthController.text) == null ||
              double.tryParse(_heightController.text) == null)) {
        _err('Product weight and all package dimensions are required');
        return;
      }
      if (_objectiveId == 'sales' &&
          _linkedListing == null &&
          (_pickupLatitude == null || _pickupLongitude == null)) {
        _err('Pin the product pickup location before continuing');
        return;
      }
    }
    if (_step == 2) {
      if (_multiFiles.isEmpty && _visualFile == null) {
        _err('Assets are required for this campaign');
        return;
      }
    }
    if (_step == 3) {
      if (!_agreedToPolicies) {
        _err('Please agree to Necxa policies');
        return;
      }
      if (_linkedListing != null &&
          widget.state.coinBalance < _totalPromotionCoins) {
        _err(
          'Insufficient NCX Coins (${_totalPromotionCoins} needed, '
          '${widget.state.coinBalance.toInt()} available). Top up to launch.',
        );
        return;
      }
      _publishPost();
      return;
    }

    final previousStep = _step;
    setState(() => _step++);
    if (_step == 2) {
      unawaited(_startLivePreview());
    } else if (previousStep == 2) {
      unawaited(_stopLivePreview());
    }
  }

  Future<void> _publishPost() async {
    setState(() => _step = 99);
    try {
      if (_objectiveId == 'sales') {
        await _dispatchSalesCampaign();
      } else if (_objectiveId == 'conversion') {
        await _dispatchArtistCampaign();
      } else {
        await _dispatchSocialCampaign();
      }

      // Cleanup compression cache
      await VideoCompress.deleteAllCache();

      // ?? NEURAL DESTINATION WARP: Teleport user to where their content lives
      final destinationTab = (_objectiveId == 'sales') ? 'shop' : 'feed';
      final successMsg = (_objectiveId == 'sales' && _linkedListing != null)
          ? '📢 Product promoted for ${_promotionDurationDays} days!'
          : (_objectiveId == 'sales')
          ? '🛍️ Your product is LIVE in the Shop!'
          : (_objectiveId == 'conversion')
          ? '🎵 Your release is LIVE in the Feed!'
          : '✨ Your post is LIVE in the Feed!';

      _onShareSuccess(successMsg, destinationTab: destinationTab);
    } catch (e) {
      debugPrint('Upload error: $e');
      if (mounted) {
        setState(() {
          _step = 3;
          _isOptimizing = false;
        });
      }
      _err(
        e is _PublishingStageException
            ? e.userMessage
            : getUserFriendlyError(e),
      );
    } finally {
      if (mounted) setState(() => _isOptimizing = false);
    }
  }

  bool _isVideoFile(File file) {
    final path = file.path.toLowerCase();
    return path.endsWith('.mp4') ||
        path.endsWith('.mov') ||
        path.endsWith('.avi') ||
        path.endsWith('.m4v');
  }

  Future<Map<String, dynamic>> _verifyFileForPublishing(File file) async {
    Map<String, dynamic> report;
    if (_isVideoFile(file)) {
      final frameDirectory = await Directory.systemTemp.createTemp(
        'necxa_publish_frames_',
      );
      try {
        final frames = await NecxaAI.extractVideoFrameFiles(
          file,
          directory: frameDirectory,
        );
        if (frames.isEmpty) {
          throw Exception('Could not extract video frames for verification');
        }
        report = await NecxaAI.verifyVideoWorker(frames);
      } finally {
        try {
          await frameDirectory.delete(recursive: true);
        } catch (_) {}
      }
    } else {
      report = await NecxaAI.verifyPhotoWorker(file);
    }

    if (report['success'] == false) {
      throw Exception(
        report['error']?.toString() ??
            'AI verification is temporarily unavailable. Please try again.',
      );
    }
    final result = report['result'];
    final verified =
        NecxaAI.moderationVerified(report) ||
        report['verified'] == true ||
        report['safe'] == true ||
        (result is Map && result['verified'] == true);
    if (!verified) {
      throw Exception('AI verification flagged this media for review');
    }
    return {...report, 'verified': true};
  }

  Future<void> _ensureVisualVerification(List<File> files) async {
    if (_aiVerification?['verified'] == true) return;
    if (files.isEmpty) {
      throw Exception('No media is available for verification');
    }

    setState(() => _optimizingStatus = 'Running AI verification...');
    final reports = <Map<String, dynamic>>[];
    for (var index = 0; index < files.length; index++) {
      if (files.length > 1) {
        setState(
          () => _optimizingStatus =
              'Verifying asset ${index + 1} of ${files.length}...',
        );
      }
      reports.add(await _verifyFileForPublishing(files[index]));
    }
    _aiVerification = reports.length == 1
        ? reports.single
        : {
            'success': true,
            'verified': true,
            'assets': reports,
            'source': 'upload_screen',
          };
  }

  Future<Map<String, dynamic>> _uploadRequired(
    File file, {
    String bucket = 'community-media',
    String assetType = 'generic',
    String stage = 'media_upload',
    String userMessage =
        'Media upload failed. Your verified export was kept for retry.',
  }) async {
    try {
      if (!await file.exists()) {
        throw Exception('The prepared file is no longer available');
      }
      final stat = await file.stat();
      final cacheKey =
          '$bucket:${file.path}:${stat.size}:${stat.modified.microsecondsSinceEpoch}';
      final cached = _uploadedFileCache[cacheKey];
      if (cached != null) return Map<String, dynamic>.from(cached);

      final result = await widget.state.cloud.uploadMedia(
        file,
        bucket: bucket,
        assetType: assetType,
      );
      final url = result?['url']?.toString();
      if (result == null || url == null || url.isEmpty) {
        throw Exception('Storage returned no media URL');
      }
      _uploadedFileCache[cacheKey] = Map<String, dynamic>.from(result);
      return result;
    } catch (error) {
      if (error is _PublishingStageException) rethrow;
      throw _PublishingStageException(
        stage: stage,
        userMessage: userMessage,
        cause: error,
      );
    }
  }

  Future<T> _runPublishingStage<T>({
    required String stage,
    required String status,
    required String userMessage,
    required Future<T> Function() action,
  }) async {
    if (mounted) setState(() => _optimizingStatus = status);
    try {
      return await action();
    } catch (error) {
      if (error is _PublishingStageException) rethrow;
      throw _PublishingStageException(
        stage: stage,
        userMessage: userMessage,
        cause: error,
      );
    }
  }

  Future<String?> _registerReusableMediaAsset(
    String userId,
    Map<String, dynamic> data,
  ) async {
    if (mounted) {
      setState(() => _optimizingStatus = 'Registering reusable media...');
    }
    try {
      return await widget.state.social.registerMediaAsset(userId, data);
    } catch (error, stackTrace) {
      // Reusable-media registration enriches discovery but is not required to
      // publish the already verified post. The post records a pending flag so
      // this can be retried later without blocking the creator.
      debugPrint('Non-fatal reusable media registration failure: $error');
      debugPrintStack(stackTrace: stackTrace);
      return null;
    }
  }

  Future<Map<String, dynamic>> _optimizeMediaAssets() async {
    final cached = _uploadedMediaCache;
    if (cached != null) return Map<String, dynamic>.from(cached);

    String? visualUrl;
    List<String> multiUrls = [];
    String? mediaType;
    String? thumbUrl;

    if (_multiFiles.length > 1) {
      setState(() => _isOptimizing = true);
      final optimizedFiles = <File>[];

      final preparedFiles = _preparedVisualFiles;
      if (preparedFiles != null &&
          preparedFiles.length == _multiFiles.length &&
          preparedFiles.every((file) => file.existsSync())) {
        optimizedFiles.addAll(preparedFiles);
      } else {
        if (preparedFiles != null) _aiVerification = null;
        for (var index = 0; index < _multiFiles.length; index++) {
          final file = _multiFiles[index];
          if (_isVideoFile(file)) {
            setState(
              () => _optimizingStatus =
                  'Optimizing clip ${index + 1} of ${_multiFiles.length}...',
            );
            optimizedFiles.add(
              await MediaCompressionService.compressVideo(file),
            );
          } else {
            setState(
              () => _optimizingStatus =
                  'Compressing photo ${index + 1} of ${_multiFiles.length}...',
            );
            optimizedFiles.add(
              await MediaCompressionService.compressImage(file),
            );
          }
        }
        _preparedVisualFiles = List<File>.from(optimizedFiles);
      }

      // All optimized files are verified before any cloud upload begins.
      await _ensureVisualVerification(optimizedFiles);
      setState(() => _optimizingStatus = 'Uploading verified media...');
      for (var index = 0; index < optimizedFiles.length; index++) {
        final uploaded = await _uploadRequired(
          optimizedFiles[index],
          assetType: _isVideoFile(optimizedFiles[index]) ? 'video' : 'image',
          stage: 'gallery_upload',
          userMessage:
              'Asset ${index + 1} could not be uploaded. Successful uploads were kept for retry.',
        );
        multiUrls.add(uploaded['url'] as String);
      }
      visualUrl = multiUrls.first;
      mediaType = _isVideo ? 'video' : 'gallery';

      final firstFile = optimizedFiles.first;
      if (_isVideoFile(firstFile)) {
        setState(() => _optimizingStatus = 'Uploading cover photo...');
        final thumbPath = await VideoThumbnail.thumbnailFile(
          video: firstFile.path,
          thumbnailPath: (await getTemporaryDirectory()).path,
          imageFormat: ImageFormat.JPEG,
          quality: 40,
        );
        if (thumbPath == null) {
          throw Exception('Could not create the video cover photo');
        }
        thumbUrl =
            (await _uploadRequired(
                  File(thumbPath),
                  assetType: 'thumbnail',
                  stage: 'thumbnail_upload',
                  userMessage:
                      'The cover photo could not be uploaded. Please retry; the verified media was kept.',
                ))['url']
                as String;
      } else {
        thumbUrl = visualUrl;
      }
    } else if (_isVideo && _visualFile != null) {
      setState(() {
        _isOptimizing = true;
        _optimizingStatus = _visualAlreadyCompressed
            ? 'Preparing verified video...'
            : 'Compressing main video...';
      });

      final preparedFiles = _preparedVisualFiles;
      final hasPreparedVideo =
          preparedFiles != null &&
          preparedFiles.length == 1 &&
          preparedFiles.single.existsSync();
      if (preparedFiles != null && !hasPreparedVideo) {
        _aiVerification = null;
      }
      var visualToUpload = hasPreparedVideo
          ? preparedFiles.single
          : _visualFile!;
      if (!_visualAlreadyCompressed && visualToUpload == _visualFile) {
        visualToUpload = await MediaCompressionService.compressVideo(
          visualToUpload,
        );
        _preparedVisualFiles = [visualToUpload];
      }

      final streamCheck = await EditorExportService.inspectFinalMp4(
        visualToUpload,
        requireAudio: _audioBakedIntoVisual && _expectedEmbeddedAudio,
      );
      if (streamCheck['valid'] != true) {
        throw Exception(
          _expectedEmbeddedAudio
              ? 'The final MP4 is missing its expected audio or video stream.'
              : 'The final MP4 is missing its video stream.',
        );
      }
      await _ensureVisualVerification([visualToUpload]);

      var thumbnail = _preparedThumbnailFile;
      if (thumbnail != null && !thumbnail.existsSync()) thumbnail = null;
      if (thumbnail == null) {
        final thumbPath = await VideoThumbnail.thumbnailFile(
          video: visualToUpload.path,
          thumbnailPath: (await getTemporaryDirectory()).path,
          imageFormat: ImageFormat.JPEG,
          quality: 40,
        );
        if (thumbPath == null) {
          throw Exception('Could not create the video cover photo');
        }
        thumbnail = File(thumbPath);
        _preparedThumbnailFile = thumbnail;
      }

      setState(() => _optimizingStatus = 'Uploading verified video...');
      thumbUrl =
          (await _uploadRequired(
                thumbnail,
                assetType: 'thumbnail',
                stage: 'thumbnail_upload',
                userMessage:
                    'The cover photo could not be uploaded. Please retry; the verified video was kept.',
              ))['url']
              as String;
      visualUrl =
          (await _uploadRequired(
                visualToUpload,
                assetType: 'video',
                stage: 'verified_video_upload',
                userMessage:
                    'The verified video could not be uploaded. Please retry without exporting again.',
              ))['url']
              as String;
      mediaType = 'video';
    } else if (_visualFile != null || _multiFiles.isNotEmpty) {
      final source = _visualFile ?? _multiFiles.first;
      setState(() => _optimizingStatus = 'Compressing visual asset...');
      final preparedFiles = _preparedVisualFiles;
      final hasPreparedImage =
          preparedFiles != null &&
          preparedFiles.length == 1 &&
          preparedFiles.single.existsSync();
      if (preparedFiles != null && !hasPreparedImage) {
        _aiVerification = null;
      }
      final compressed = hasPreparedImage
          ? preparedFiles.single
          : _visualAlreadyCompressed
          ? source
          : await MediaCompressionService.compressImage(source);
      _preparedVisualFiles = [compressed];
      await _ensureVisualVerification([compressed]);
      setState(() => _optimizingStatus = 'Uploading verified image...');
      final result = await _uploadRequired(
        compressed,
        assetType: 'image',
        stage: 'verified_image_upload',
        userMessage:
            'The verified image could not be uploaded. Please retry without verifying again.',
      );
      visualUrl = result['url'] as String;
      mediaType = result['media_type'] as String? ?? 'image';
      thumbUrl = visualUrl;
      if (_multiFiles.isNotEmpty) multiUrls = [visualUrl];
    } else {
      throw Exception('No media is available for publishing');
    }

    final completed = <String, dynamic>{
      'visualUrl': visualUrl,
      'multiUrls': multiUrls,
      'mediaType': mediaType,
      'thumbUrl': thumbUrl,
    };
    _uploadedMediaCache = completed;
    return Map<String, dynamic>.from(completed);
  }

  Future<void> _dispatchSalesCampaign() async {
    final userId = widget.state.user?.id;
    if (userId == null || userId.isEmpty) {
      throw Exception('Please sign in before publishing');
    }
    // Prepare and verify every product photo before the first upload begins.
    final compressedProductPhotos = <File>[];
    final productPhotoVerifications = <Map<String, dynamic>>[];
    if (_productPhotos.isNotEmpty) {
      setState(() => _optimizingStatus = "Compressing Product Miniatures...");
      for (int i = 0; i < _productPhotos.length; i++) {
        setState(
          () => _optimizingStatus =
              "Compressing Photo ${i + 1} of ${_productPhotos.length}...",
        );
        final compressed = await MediaCompressionService.compressImage(
          _productPhotos[i],
        );
        compressedProductPhotos.add(compressed);
        setState(
          () => _optimizingStatus =
              'Verifying product photo ${i + 1} of ${_productPhotos.length}...',
        );
        productPhotoVerifications.add(
          await _verifyFileForPublishing(compressed),
        );
      }
    }

    final media = await _optimizeMediaAssets();
    final mediaType = media['mediaType'] as String?;
    var verification = _requiredVerificationReport();
    if (productPhotoVerifications.isNotEmpty) {
      verification = {
        'success': true,
        'verified': true,
        'visual': verification,
        'product_photos': productPhotoVerifications,
      };
      _aiVerification = verification;
    }

    // ??? Upload product photos only after all AI checks have passed.
    List<String> productPhotoUrls = [];
    if (compressedProductPhotos.isNotEmpty) {
      setState(() => _optimizingStatus = "Syncing Product Miniatures...");
      for (var index = 0; index < compressedProductPhotos.length; index++) {
        final uploaded = await _uploadRequired(
          compressedProductPhotos[index],
          bucket: 'listing-photos',
          assetType: 'product_image',
          stage: 'product_photo_upload',
          userMessage:
              'Product photo ${index + 1} could not be uploaded. Successful uploads were kept for retry.',
        );
        productPhotoUrls.add(uploaded['url'] as String);
      }
    }

    Map<String, dynamic> listing;
    if (_linkedListing != null) {
      // UPDATE EXISTING LISTING
      listing = await _runPublishingStage(
        stage: 'listing_update',
        status: 'Updating Shop listing...',
        userMessage:
            'Your media was uploaded, but the Shop listing could not be updated. Please retry.',
        action: () async => Map<String, dynamic>.from(
          await Supabase.instance.client
              .from('listings')
              .update({
                'media_url': media['visualUrl'],
                'media_type': mediaType,
                'thumbnail_url': media['thumbUrl'],
                'audio_url': _audioBakedIntoVisual
                    ? null
                    : _bakedTrack?.audioUrl,
                'is_verified': true,
                'ai_verification': verification,
                'photos': productPhotoUrls.isNotEmpty
                    ? productPhotoUrls
                    : (_linkedListing!['photos'] ?? []),
              })
              .eq('id', _linkedListing!['id'])
              .select()
              .single(),
        ),
      );
    } else {
      // CREATE NEW LISTING
      listing = await _runPublishingStage(
        stage: 'listing_creation',
        status: 'Creating Shop listing...',
        userMessage:
            'Your media was uploaded, but the Shop listing could not be created. Please retry.',
        action: () => widget.state.social.createListing(userId, {
          'title': _title,
          'description': _desc,
          'price': _price,
          'sku': _sku.trim().toUpperCase(),
          'tags': _cleanTags(_tags),
          'weight_kg': double.parse(_weightController.text),
          'length_cm': double.parse(_lengthController.text),
          'width_cm': double.parse(_widthController.text),
          'height_cm': double.parse(_heightController.text),
          'latitude': _pickupLatitude,
          'longitude': _pickupLongitude,
          'category': _category,
          'media_url': media['visualUrl'], // Film Hub / Video Content
          'thumbnail_url': media['thumbUrl'],
          'media_type': mediaType,
          'type': 'COMMERCIAL',
          'stock_count': _stock.isNotEmpty ? int.tryParse(_stock) ?? 999 : 999,
          'music_track_id': _bakedTrack?.id,
          'audio_url': _audioBakedIntoVisual ? null : _bakedTrack?.audioUrl,
          // Strictly separate: photos should only contain product miniatures
          'photos': productPhotoUrls.isNotEmpty ? productPhotoUrls : [],
          'status': 'active',
          'is_verified': true,
          'ai_verification': verification,
        }, aiResult: verification),
      );
    }
    await widget.state.social.logVerification(
      userId,
      'listing',
      verification,
      contentId: listing['id']?.toString(),
    );

    // Charge promotion fee if promoting an existing listing
    if (_linkedListing != null) {
      setState(() => _optimizingStatus = 'Charging promotion fee (${_totalPromotionCoins} NCX)...');
      await widget.state.payment.chargeProductPromotion(
        userId: userId,
        listingId: _linkedListing!['id'].toString(),
        totalCoins: _totalPromotionCoins,
        dailyCoins: _promotionDailySpend,
        durationDays: _promotionDurationDays,
      );
      widget.state.updateCoins(-_totalPromotionCoins);
    }
  }

  Future<void> _dispatchArtistCampaign() async {
    final userId = widget.state.user?.id;
    if (userId == null || userId.isEmpty) {
      throw Exception('Please sign in before publishing');
    }

    // Optimize and verify before charging the distribution fee.
    final media = await _optimizeMediaAssets();
    final verification = _requiredVerificationReport();
    final visualUrl = media['visualUrl'] as String?;
    final multiUrls = media['multiUrls'] as List<String>;
    final mediaType = media['mediaType'] as String?;
    final thumbUrl = media['thumbUrl'] as String?;

    await widget.state.payment.chargeArtistDistributionFee(userId, 150);
    widget.state.updateCoins(-150);

    // Optimize artist specific art
    String? beatCoverUrl;
    String? artistProfileUrl;
    if (_beatCoverFile != null) {
      final res = await _uploadRequired(
        _beatCoverFile!,
        bucket: 'artist-media',
      );
      beatCoverUrl = res['url'] as String;
    }
    if (_artistArtFile != null) {
      final res = await _uploadRequired(
        _artistArtFile!,
        bucket: 'artist-media',
      );
      artistProfileUrl = res['url'] as String;
    }

    String? audioUrl = _bakedTrack?.audioUrl;
    if (_audioFile != null) {
      final track = await widget.state.artistMusic.uploadTrack(
        artistId: userId,
        artistName: widget.state.artistName.isNotEmpty
            ? widget.state.artistName
            : (widget.state.user?.email?.split('@').first ?? 'Verified Artist'),
        audioFile: _audioFile!,
        coverFile: _artistArtFile,
        title: _title.isNotEmpty ? _title : 'New Artist Release',
        genre: widget.state.artistGenre.isNotEmpty ? widget.state.artistGenre : 'Music',
      );
      audioUrl = track.audioUrl;
      _bakedTrack = track;
    }

    // Register Media Asset
    String? mediaAssetId;
    if (visualUrl != null) {
      mediaAssetId = await _registerReusableMediaAsset(userId, {
        'asset_type': mediaType == 'video' ? 'original_sound' : 'image_asset',
        'url': audioUrl ?? visualUrl,
        'title': _title,
        'metadata': {
          'visual_url': visualUrl,
          'thumbnail_url': thumbUrl,
          'gallery': multiUrls,
          'is_artist_release': true,
        },
      });
    }

    final playbackAudioUrl = _audioBakedIntoVisual ? null : audioUrl;
    final post = await _runPublishingStage(
      stage: 'community_post_creation',
      status: 'Creating Feed post...',
      userMessage:
          'Your media was uploaded, but the Feed post could not be created. Please retry.',
      action: () => widget.state.social.createPost(userId, {
        'title': _title,
        'content': _desc,
        'tags': _cleanTags(_tags),
        'media_url': visualUrl,
        'thumbnail_url': thumbUrl,
        'media_type': mediaType,
        'media_asset_id': mediaAssetId,
        'audio_url': playbackAudioUrl,
        'music_track_id': _bakedTrack?.id,
        'creator_mode': 'artist',
        'is_fast_sync': true,
        'gallery_urls': multiUrls,
        'artist_metadata': {
          'beat_cover_url': beatCoverUrl,
          'artist_profile_url': artistProfileUrl,
        },
        'editing_metadata': {
          'objective': 'conversion',
          'layers': _multiFiles.length,
          'has_voice_over': _voiceOverFile != null,
          'audio_mixed_into_video': _audioBakedIntoVisual,
          'text_layers': _overlays.length,
          'overlays': _overlays,
          'start_offsets': _startOffsets,
          'end_offsets': _endOffsets,
          'media_registration_pending': mediaAssetId == null,
        },
        'status': 'verified',
        'is_verified': true,
        'ai_verification': verification,
      }),
    );
    await widget.state.social.logVerification(
      userId,
      'post',
      verification,
      contentId: post['id']?.toString(),
    );
  }

  Future<void> _dispatchSocialCampaign() async {
    final userId = widget.state.user?.id;
    if (userId == null || userId.isEmpty) {
      throw Exception('Please sign in before publishing');
    }
    final media = await _optimizeMediaAssets();
    final verification = _requiredVerificationReport();
    final visualUrl = media['visualUrl'] as String?;
    final multiUrls = media['multiUrls'] as List<String>;
    final mediaType = media['mediaType'] as String?;
    final thumbUrl = media['thumbUrl'] as String?;

    String? audioUrl = _bakedTrack?.audioUrl;
    if (_audioFile != null) {
      if (widget.state.isArtist) {
        final track = await widget.state.artistMusic.uploadTrack(
          artistId: userId,
          artistName: widget.state.artistName.isNotEmpty
              ? widget.state.artistName
              : (widget.state.user?.email?.split('@').first ?? 'Artist'),
          audioFile: _audioFile!,
          title: _title.isNotEmpty ? _title : 'Audio Track',
          genre: widget.state.artistGenre.isNotEmpty ? widget.state.artistGenre : 'Sound',
        );
        audioUrl = track.audioUrl;
        _bakedTrack = track;
      } else {
        final res = await _uploadRequired(
          _audioFile!,
          bucket: 'community-media',
          assetType: 'audio',
        );
        audioUrl = res['url'] as String;
      }
    }

    String? mediaAssetId;
    if (visualUrl != null) {
      mediaAssetId = await _registerReusableMediaAsset(userId, {
        'asset_type': mediaType == 'video' ? 'original_sound' : 'image_asset',
        'url': audioUrl ?? visualUrl,
        'title': _title,
        'metadata': {
          'visual_url': visualUrl,
          'thumbnail_url': thumbUrl,
          'gallery': multiUrls,
          'is_artist_release': false,
        },
      });
    }

    final playbackAudioUrl = _audioBakedIntoVisual ? null : audioUrl;
    final post = await _runPublishingStage(
      stage: 'community_post_creation',
      status: 'Creating Feed post...',
      userMessage:
          'Your media was uploaded, but the Feed post could not be created. Please retry.',
      action: () => widget.state.social.createPost(userId, {
        'title': _title,
        'content': _desc,
        'tags': _cleanTags(_tags),
        'media_url': visualUrl,
        'thumbnail_url': thumbUrl,
        'media_type': mediaType,
        'media_asset_id': mediaAssetId,
        'audio_url': playbackAudioUrl,
        'music_track_id': _bakedTrack?.id,
        'creator_mode': 'unified',
        'is_fast_sync': true,
        'gallery_urls': multiUrls,
        'editing_metadata': {
          'objective': 'awareness',
          'layers': _multiFiles.length,
          'has_voice_over': _voiceOverFile != null,
          'audio_mixed_into_video': _audioBakedIntoVisual,
          'text_layers': _overlays.length,
          'overlays': _overlays,
          'start_offsets': _startOffsets,
          'end_offsets': _endOffsets,
          'media_registration_pending': mediaAssetId == null,
        },
        'status': 'verified',
        'is_verified': true,
        'ai_verification': verification,
      }),
    );
    await widget.state.social.logVerification(
      userId,
      'post',
      verification,
      contentId: post['id']?.toString(),
    );
  }

  Map<String, dynamic> _requiredVerificationReport() {
    final report = _aiVerification;
    if (report == null || report['verified'] != true) {
      throw Exception('AI verification must finish before publishing');
    }
    return Map<String, dynamic>.from(report);
  }

  void _onShareSuccess(String msg, {String destinationTab = 'feed'}) {
    if (!mounted) return;

    // ?? NEURAL DESTINATION WARP
    // 1. Set the correct community tab BEFORE navigating
    widget.state.setCreatorTab(destinationTab);

    // 2. Navigate to CommunityScreen � user lands directly on their content
    widget.state.go('community');

    // 3. Show a premium confirmation banner
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              Icons.check_circle_rounded,
              color: C.text,
              size: 22,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    msg,
                    style: syne(sz: 13, w: FontWeight.bold, c: C.text),
                  ),
                  Text(
                    destinationTab == 'shop'
                        ? 'Tap Shop to see your product'
                        : 'Scroll to find your post',
                    style: dm(sz: 11, c: C.sub),
                  ),
                ],
              ),
            ),
          ],
        ),
        backgroundColor: destinationTab == 'shop'
            ? const Color(0xFFB8860B) // Gold for shop
            : const Color(0xFF0D7A3E), // Green for feed
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    );
  }

  // ------------------------------------------------------------
  // BUILD
  // ------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    Color accent = _objectiveId == 'sales' ? C.gold : C.brand;

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            _topBar(
              _getStepTitle(),
              () {
                if (_step > 0) {
                  final previousStep = _step;
                  setState(() => _step--);
                  if (_step == 2) {
                    unawaited(_startLivePreview());
                  } else if (previousStep == 2) {
                    unawaited(_stopLivePreview());
                  }
                } else {
                  widget.state.go('community');
                }
              },
            ),

            PremiumStepper(
              currentStep: _step,
              totalSteps: 4,
              accentColor: accent,
            ),

            Expanded(
              child: _step == 99
                  ? _buildLoading()
                  : SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 20,
                      ),
                      child: _buildCurrentStep(),
                    ),
            ),
          ],
        ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: (_step >= 2 && _step < 99) ? _buildPrimaryAction(accent) : null,
    );
  }

  String _getStepTitle() {
    switch (_step) {
      case 0:
        return 'Select Objective';
      case 1:
        return 'Campaign Setup';
      case 2:
        return 'Film Hub';
      case 3:
        return 'Review & Release';
      default:
        return 'Upload Portal';
    }
  }

  Widget _buildCurrentStep() {
    switch (_step) {
      case 0:
        return _buildObjectiveSelection();
      case 1:
        return _buildSetupStep();
      case 2:
        return _buildCreativeStep();
      case 3:
        return _buildFinalReview();
      default:
        return const SizedBox();
    }
  }

  // -- STEP 0: OBJECTIVE SELECTION -----------------------------
  Widget _buildObjectiveSelection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'CHOOSE YOUR GOAL',
          style: syne(sz: 12, w: FontWeight.w900, c: C.dim, ls: 2),
        ),
        const SizedBox(height: 16),
        ObjectiveCard(
          title: 'Awareness',
          subtitle: 'Community contribution & Social synergy',
          icon: Icons.auto_awesome,
          imageAsset: 'assets/images/objective_awareness.png',
          colors: const [Color(0xFF00E5FF), Color(0xFF3B82F6)],
          isSelected: _objectiveId == 'awareness',
          onTap: () => setState(() => _objectiveId = 'awareness'),
        ),
        ObjectiveCard(
          title: 'Conversion',
          subtitle: 'Artist Hub. Digital collectibles & Audio visual releases',
          icon: Icons.library_music,
          imageAsset: 'assets/images/objective_conversion.png',
          colors: const [Color(0xFFA855F7), Color(0xFF7B2FFF)],
          isSelected: _objectiveId == 'conversion',
          onTap: () {
            if (!widget.state.isArtist) {
              widget.state.go('artist_auth');
              return;
            }
            setState(() => _objectiveId = 'conversion');
          },
        ),
        ObjectiveCard(
          title: 'Sales',
          subtitle: 'Catalog-based commerce & Product listings',
          icon: Icons.shopping_bag_outlined,
          imageAsset: 'assets/images/objective_sales.png',
          colors: const [Color(0xFFF4A228), Color(0xFFEF4444)],
          isSelected: _objectiveId == 'sales',
          onTap: () => setState(() => _objectiveId = 'sales'),
        ),
      ],
    );
  }

  // -- STEP 1: CAMPAIGN SETUP ----------------------------------
  Widget _buildSetupStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'CAMPAIGN DETAILS',
          style: syne(sz: 12, w: FontWeight.w900, c: C.dim, ls: 2),
        ),
        const SizedBox(height: 24),
        GlassCard(
          child: Column(
            children: [
              if (_objectiveId == 'sales') ...[
                if (_linkedListing != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: const Color(0xFF00E5FF).withOpacity(0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0xFF00E5FF).withOpacity(0.3),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF00E5FF).withOpacity(0.15),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.campaign_rounded,
                            color: Color(0xFF00E5FF),
                            size: 18,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'PROMOTING PRODUCT',
                                style: syne(
                                  sz: 9,
                                  w: FontWeight.w900,
                                  c: const Color(0xFF00E5FF),
                                  ls: 1,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _linkedListing!['title']?.toString() ?? 'Product',
                                style: syne(
                                  sz: 13,
                                  w: FontWeight.bold,
                                  c: Colors.white,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                if (_linkedListing == null) ...[
                  _buildProductPhotoPicker(),
                  const SizedBox(height: 20),
                ],
                Divider(color: C.dim),
                const SizedBox(height: 20),
              ],
              _inputField(
                'Headline',
                'A catchy title for your content',
                _titleController,
              ),
              const SizedBox(height: 16),
              _inputField(
                'Description',
                'Tell the world more...',
                _descController,
                maxLines: 3,
              ),
              const SizedBox(height: 16),
              _inputField(
                'Hashtags',
                'Type words; # is added automatically',
                _tagsController,
              ),
              if (_objectiveId == 'sales' && _linkedListing == null) ...[
                const SizedBox(height: 16),
                _inputField(
                  'Price (UGX)',
                  'e.g. 25,000',
                  _priceController,
                  keyboardType: TextInputType.number,
                ),
                const SizedBox(height: 16),
                _inputField(
                  'SKU (Required)',
                  '1234ABC',
                  _skuController,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9A-Za-z]')),
                    LengthLimitingTextInputFormatter(7),
                    _UpperCaseTextFormatter(),
                  ],
                ),
                const SizedBox(height: 16),
                _inputField(
                  'Stock Quantity (Optional)',
                  'Leave empty for infinite, e.g. 10',
                  _stockController,
                  keyboardType: TextInputType.number,
                ),
                const SizedBox(height: 16),
                _inputField(
                  'Weight (kg)',
                  'e.g. 2.5',
                  _weightController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _inputField(
                        'Length (cm)',
                        '30',
                        _lengthController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _inputField(
                        'Width (cm)',
                        '20',
                        _widthController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _inputField(
                        'Height (cm)',
                        '10',
                        _heightController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    _pickupLatitude == null
                        ? Icons.add_location_alt_outlined
                        : Icons.location_on,
                    color: C.brand,
                  ),
                  title: Text(
                    _pickupLatitude == null
                        ? 'Pin pickup location'
                        : 'Pickup location pinned',
                    style: dm(sz: 14, c: C.text),
                  ),
                  subtitle: _pickupLatitude == null
                      ? null
                      : Text(
                          '${_pickupLatitude!.toStringAsFixed(5)}, ${_pickupLongitude!.toStringAsFixed(5)}',
                          style: dm(sz: 11, c: C.dim),
                        ),
                  onTap: _capturePickupLocation,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildProductPhotoPicker() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'PRODUCT MINIATURES (MAX 3)',
          style: syne(sz: 10, w: FontWeight.w900, c: C.dim, ls: 1.5),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 80,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            itemCount: _productPhotos.length < 3
                ? _productPhotos.length + 1
                : 3,
            itemBuilder: (context, i) {
              if (i == _productPhotos.length && i < 3) {
                return GestureDetector(
                  onTap: _pickProductPhoto,
                  child: Container(
                    width: 80,
                    margin: const EdgeInsets.only(right: 12),
                    decoration: BoxDecoration(
                      color: C.text.withAlpha(13),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: C.dim,
                        style: BorderStyle.solid,
                      ),
                    ),
                    child: Icon(
                      Icons.add_a_photo_outlined,
                      color: C.dim,
                      size: 24,
                    ),
                  ),
                );
              }
              return Container(
                width: 80,
                margin: const EdgeInsets.only(right: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  image: DecorationImage(
                    image: FileImage(_productPhotos[i]),
                    fit: BoxFit.cover,
                  ),
                  border: Border.all(color: C.dim),
                ),
                child: Align(
                  alignment: Alignment.topRight,
                  child: GestureDetector(
                    onTap: () => setState(() => _productPhotos.removeAt(i)),
                    child: Container(
                      margin: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.close,
                        size: 14,
                        color: C.text,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _pickProductPhoto() async {
    final ImagePicker picker = ImagePicker();
    final List<XFile> images = await picker.pickMultiImage(
      limit: 3 - _productPhotos.length,
    );
    if (images.isNotEmpty) {
      setState(() {
        _productPhotos.addAll(images.map((x) => File(x.path)));
      });
    }
  }

  Widget _buildLiveCapturePreview() {
    final controller = _livePreviewController;
    if (_livePreviewState == _LiveCapturePreviewState.ready &&
        controller != null &&
        controller.value.isInitialized) {
      final previewSize = controller.value.previewSize;
      if (previewSize == null) return CameraPreview(controller);
      return FittedBox(
        fit: BoxFit.cover,
        alignment: Alignment.center,
        child: SizedBox(
          width: previewSize.width,
          height: previewSize.height,
          child: CameraPreview(controller),
        ),
      );
    }

    if (_livePreviewState == _LiveCapturePreviewState.initializing) {
      return ColoredBox(
        color: Color(0xFF0C0D10),
        child: Center(
          child: SizedBox.square(
            dimension: 22,
            child: CircularProgressIndicator(
              color: C.dim,
              strokeWidth: 2,
            ),
          ),
        ),
      );
    }

    return ColoredBox(
      color: Color(0xFF111317),
      child: Center(
        child: Icon(Icons.videocam_outlined, color: C.dim, size: 58),
      ),
    );
  }

  Widget _buildEnableCameraOverlay() {
    return ColoredBox(
      color: Colors.black.withAlpha(156),
      child: Center(
        child: FilledButton.icon(
          onPressed: _enableLivePreviewCamera,
          style: FilledButton.styleFrom(
            backgroundColor: C.text,
            foregroundColor: Colors.black,
            minimumSize: const Size(0, 36),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
            visualDensity: VisualDensity.compact,
          ),
          icon: Icon(Icons.videocam_outlined, size: 17),
          label: Text(
            'Enable Camera',
            style: dm(sz: 11, w: FontWeight.w800, c: Colors.black),
          ),
        ),
      ),
    );
  }

  // -- STEP 2: FILM HUB ----------------------------------------
  Widget _buildCreativeStep() {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'ASSETS',
              style: syne(sz: 12, w: FontWeight.w900, c: C.dim, ls: 2),
            ),
            if (_multiFiles.isNotEmpty)
              Text(
                '${_multiFiles.length} TRACKS LOADED',
                style: syne(sz: 10, w: FontWeight.bold, c: C.brand),
              ),
          ],
        ),
        const SizedBox(height: 16),

        // ?? LIVE CONTENT CAPTURE BUTTON
        if (_objectiveId == 'awareness')
          Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: GestureDetector(
              onTap:
                  _livePreviewState ==
                      _LiveCapturePreviewState.permissionRequired
                  ? _enableLivePreviewCamera
                  : _captureMedia,
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withAlpha(102),
                      blurRadius: 15,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Stack(
                  children: [
                    Positioned.fill(child: _buildLiveCapturePreview()),
                    Positioned.fill(
                      child: ColoredBox(color: Colors.black.withAlpha(82)),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: C.dim,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.videocam,
                              color: C.text,
                              size: 32,
                            ),
                          ),
                          const SizedBox(width: 20),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'LIVE CAPTURE',
                                  style: syne(
                                    sz: 18,
                                    w: FontWeight.w900,
                                    c: C.text,
                                  ),
                                ),
                                Text(
                                  'Speed � Filters � 4K Mastery',
                                  style: dm(sz: 12, c: C.sub),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.arrow_forward_ios,
                            color: C.text,
                            size: 16,
                          ),
                        ],
                      ),
                    ),
                    if (_livePreviewState ==
                        _LiveCapturePreviewState.permissionRequired)
                      Positioned.fill(child: _buildEnableCameraOverlay()),
                  ],
                ),
              ),
            ),
          ),

        _buildMediaGrid(),
        const SizedBox(height: 24),
        if (_multiFiles.isNotEmpty)
          GestureDetector(
            onTap: () =>
                _processResult(XFile(_multiFiles.first.path), _isVideo),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: C.brand.withAlpha(26),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: C.brand.withAlpha(77)),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.movie_filter_outlined,
                    color: C.brand,
                    size: 32,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'OPEN FILM HUB',
                          style: syne(sz: 16, w: FontWeight.w900, c: C.brand),
                        ),
                        Text(
                          'Edit layers, tracks, and timing',
                          style: dm(sz: 11, c: C.dim),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.arrow_forward_ios, color: C.brand, size: 16),
                ],
              ),
            ),
          ),
      ],
    );
  }

  // -- STEP 3: FINAL REVIEW ------------------------------------
  Widget _buildFinalReview() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'FINAL SYNTHESIS',
          style: syne(sz: 12, w: FontWeight.w900, c: C.dim, ls: 2),
        ),
        const SizedBox(height: 16),
        GlassCard(
          child: Column(
            children: [
              _reviewRow('Objective', _objectiveId?.toUpperCase() ?? 'NONE'),
              if (_linkedListing != null)
                _reviewRow(
                  'Product',
                  _linkedListing!['title']?.toString() ?? 'Existing Listing',
                ),
              _reviewRow('Tracks', '${_multiFiles.length} Layers'),
              _reviewRow(
                'Sound',
                _bakedTrack != null
                    ? (_bakedTrack!.isDistributorLinked
                        ? '${_bakedTrack!.title} (${_bakedTrack!.distributorLabel})'
                        : _bakedTrack!.title)
                    : 'Original',
              ),
              Divider(color: C.dim, height: 32),
              Row(
                children: [
                  Checkbox(
                    value: _agreedToPolicies,
                    onChanged: (v) =>
                        setState(() => _agreedToPolicies = v ?? false),
                    activeColor: C.brand,
                  ),
                  Expanded(
                    child: Text(
                      'I agree to Necxa Content Policies',
                      style: dm(sz: 11, c: C.sub),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_linkedListing != null) ...[
          const SizedBox(height: 20),
          _buildPromotionBudgetCard(),
        ],
      ],
    );
  }

  Widget _buildPromotionBudgetCard() {
    final balance = widget.state.coinBalance.toInt();
    final total = _totalPromotionCoins;
    final sufficient = balance >= total;

    Widget stepperRow({
      required String label,
      required int value,
      required String unit,
      required VoidCallback onMinus,
      required VoidCallback onPlus,
    }) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(child: Text(label, style: dm(sz: 12, c: C.dim))),
            GestureDetector(
              onTap: onMinus,
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: const Color(0xFF1E2A42),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.white12),
                ),
                alignment: Alignment.center,
                child: const Icon(Icons.remove, color: Colors.white70, size: 14),
              ),
            ),
            SizedBox(
              width: 80,
              child: Text(
                '${value} ${unit}',
                textAlign: TextAlign.center,
                style: syne(sz: 13, w: FontWeight.w700, c: Colors.white),
              ),
            ),
            GestureDetector(
              onTap: onPlus,
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: const Color(0xFF1E2A42),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.white12),
                ),
                alignment: Alignment.center,
                child: const Icon(Icons.add, color: Colors.white70, size: 14),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF0A1628),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF00E5FF).withAlpha(77)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.campaign_rounded, color: Color(0xFF00E5FF), size: 20),
              const SizedBox(width: 8),
              Text(
                'PROMOTION BUDGET',
                style: syne(sz: 12, w: FontWeight.w900, c: const Color(0xFF00E5FF), ls: 1.5),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            _linkedListing!['title']?.toString() ?? 'Product',
            style: dm(sz: 11, c: Colors.white54),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 12),
          Divider(color: Colors.white10, height: 1),
          const SizedBox(height: 12),
          stepperRow(
            label: 'Daily Spend',
            value: _promotionDailySpend,
            unit: 'NCX / day',
            onMinus: () => setState(() {
              if (_promotionDailySpend > 10) _promotionDailySpend -= 10;
            }),
            onPlus: () => setState(() {
              if (_promotionDailySpend < 200) _promotionDailySpend += 10;
            }),
          ),
          stepperRow(
            label: 'Duration',
            value: _promotionDurationDays,
            unit: 'days',
            onMinus: () => setState(() {
              if (_promotionDurationDays > 1) _promotionDurationDays--;
            }),
            onPlus: () => setState(() {
              if (_promotionDurationDays < 30) _promotionDurationDays++;
            }),
          ),
          const SizedBox(height: 12),
          Divider(color: Colors.white10, height: 1),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Total Cost', style: dm(sz: 12, c: C.dim)),
              Text(
                '${total} NCX',
                style: syne(sz: 14, w: FontWeight.w900, c: const Color(0xFFFFC107)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Your Balance', style: dm(sz: 12, c: C.dim)),
              Text(
                '${balance} NCX',
                style: dm(sz: 12, w: FontWeight.bold, c: Colors.white70),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (sufficient)
            Row(
              children: [
                const Icon(Icons.check_circle_rounded, color: Color(0xFF4CAF50), size: 16),
                const SizedBox(width: 6),
                Text(
                  'Ready to Launch',
                  style: dm(sz: 12, w: FontWeight.bold, c: const Color(0xFF4CAF50)),
                ),
              ],
            )
          else ...[
            Row(
              children: [
                const Icon(Icons.warning_amber_rounded, color: Color(0xFFFFC107), size: 16),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Shortfall: ${total - balance} NCX needed',
                    style: dm(sz: 12, c: const Color(0xFFFFC107)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            GestureDetector(
              onTap: () => _openTopUpModal(total),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF00E5FF), Color(0xFF0088FF)],
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.add_circle_outline, color: Colors.black, size: 16),
                    const SizedBox(width: 6),
                    Text(
                      'Top Up Coins',
                      style: syne(sz: 13, w: FontWeight.w700, c: Colors.black),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _reviewRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: dm(sz: 12, c: C.dim)),
          Text(
            value,
            style: syne(sz: 12, w: FontWeight.bold, c: C.text),
          ),
        ],
      ),
    );
  }

  // -- SHARED WIDGETS -------------------------------------------
  Widget _buildTopAction(String label, Color accent, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: accent,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: accent.withAlpha(77),
              blurRadius: 12,
              spreadRadius: 0,
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label.toUpperCase(),
              style: syne(
                sz: 11,
                w: FontWeight.w900,
                c: Colors.black,
                ls: 1,
              ),
            ),
            const SizedBox(width: 4),
            const Icon(
              Icons.arrow_forward_ios_rounded,
              size: 11,
              color: Colors.black,
            ),
          ],
        ),
      ),
    );
  }

  Widget _topBar(String title, VoidCallback onBack) {
    final nextTitle = switch (_step) {
      0 => 'Configure Setup',
      1 => 'Film Hub',
      2 => 'Review & Release',
      3 => 'Publish',
      _ => 'Continue',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: SizedBox(
        height: 58,
        child: Row(
          children: [
            Expanded(
              flex: 5,
              child: ClipPath(
                clipper: _UploadBackSegmentClipper(),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF32105F).withAlpha(150),
                        border: Border.all(
                          color: const Color(0xFFB65CFF).withAlpha(220),
                          width: 1.5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF9B35FF).withAlpha(105),
                            blurRadius: 18,
                            spreadRadius: 1,
                          ),
                        ],
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: onBack,
                          child: Padding(
                            padding: const EdgeInsets.only(
                              left: 12,
                              right: 22,
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.chevron_left_rounded,
                                  color: Colors.white,
                                  size: 34,
                                ),
                                const SizedBox(width: 5),
                                Expanded(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: syne(
                                      sz: 13,
                                      w: FontWeight.w900,
                                      c: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              flex: 5,
              child: ClipPath(
                clipper: _UploadNextSegmentClipper(),
                child: Container(
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF00E5FF), Color(0xFF00BDEB)],
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                    ),
                    border: Border.all(
                      color: const Color(0xFF62F4FF),
                      width: 1.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF00DFFF).withAlpha(150),
                        blurRadius: 20,
                        spreadRadius: 1,
                      ),
                    ],
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: _next,
                      child: Padding(
                        padding: const EdgeInsets.only(
                          left: 23,
                          right: 10,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                nextTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: syne(
                                  sz: 13,
                                  w: FontWeight.w900,
                                  c: Colors.black,
                                ),
                              ),
                            ),
                            const Icon(
                              Icons.chevron_right_rounded,
                              color: Colors.black,
                              size: 32,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }


  Widget _inputField(
    String label,
    String hint,
    TextEditingController controller, {
    int maxLines = 1,
    TextInputType? keyboardType,
    List<TextInputFormatter>? inputFormatters,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: syne(sz: 11, w: FontWeight.w800, c: C.dim, ls: 1),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          maxLines: maxLines,
          keyboardType: keyboardType,
          inputFormatters: inputFormatters,
          style: dm(sz: 14, c: C.text),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: dm(sz: 14, c: C.dim),
            filled: true,
            fillColor: Colors.black26,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
            contentPadding: const EdgeInsets.all(16),
          ),
        ),
      ],
    );
  }

  Widget _buildMediaGrid() {
    if (_multiFiles.isEmpty) {
      return GestureDetector(
        onTap: _pickUnifiedMedia,
        child: Container(
          height: 160,
          width: double.infinity,
          decoration: BoxDecoration(
            color: C.text.withAlpha(13),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: C.dim),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.add_photo_alternate_outlined,
                color: C.dim,
                size: 40,
              ),
              const SizedBox(height: 12),
              Text('Tap to select media', style: dm(sz: 13, c: C.dim)),
            ],
          ),
        ),
      );
    }

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
      ),
      itemCount: _multiFiles.length + 1,
      itemBuilder: (context, i) {
        if (i == _multiFiles.length) {
          return GestureDetector(
            onTap: _pickUnifiedMedia,
            child: Container(
              decoration: BoxDecoration(
                color: C.dim,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: C.dim),
              ),
              child: Icon(Icons.add, color: C.dim),
            ),
          );
        }
        return Stack(
          children: [
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                image: DecorationImage(
                  image: FileImage(_multiFiles[i]),
                  fit: BoxFit.cover,
                ),
              ),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: GestureDetector(
                onTap: () => setState(() => _multiFiles.removeAt(i)),
                child: CircleAvatar(
                  radius: 10,
                  backgroundColor: Colors.black54,
                  child: Icon(Icons.close, size: 12, color: C.text),
                ),
              ),
            ),
            if (_multiFiles[i].path.toLowerCase().endsWith('.mp4'))
              Center(
                child: Icon(
                  Icons.play_circle_outline,
                  color: C.sub,
                  size: 30,
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildPrimaryAction(Color accent) {
    String label = 'Next';
    if (_step == 0) label = 'Configure Setup';
    if (_step == 1) label = 'Open Film Hub';
    if (_step == 2) label = 'Final Review';
    if (_step == 3) label = 'Publish Now';

    return GestureDetector(
      onTap: _next,
      child: Container(
        height: 60,
        margin: const EdgeInsets.symmetric(horizontal: 40),
        decoration: BoxDecoration(
          color: accent,
          borderRadius: BorderRadius.circular(30),
          boxShadow: [
            BoxShadow(
              color: accent.withAlpha(77),
              blurRadius: 20,
              spreadRadius: 0,
            ),
          ],
        ),
        child: Center(
          child: Text(
            label.toUpperCase(),
            style: syne(sz: 14, w: FontWeight.w900, c: Colors.black, ls: 2),
          ),
        ),
      ),
    );
  }

  Widget _buildLoading() {
    return Container(
      width: double.infinity,
      color: Colors.black,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // Cybernetic Ring
          Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 120,
                height: 120,
                child: CircularProgressIndicator(
                  valueColor: AlwaysStoppedAnimation<Color>(
                    C.brand.withAlpha(51),
                  ),
                  strokeWidth: 2,
                ),
              ),
              const SizedBox(
                width: 100,
                height: 100,
                child: CircularProgressIndicator(
                  valueColor: AlwaysStoppedAnimation<Color>(C.brand),
                  strokeWidth: 4,
                ),
              ),
              Icon(Icons.psychology_outlined, color: C.brand, size: 40),
            ],
          ),
          const SizedBox(height: 48),

          Text(
            'NEURAL SYNTHESIS',
            style: syne(sz: 16, w: FontWeight.w900, c: C.brand, ls: 6),
          ),
          const SizedBox(height: 16),

          TweenAnimationBuilder<int>(
            tween: IntTween(begin: 0, end: 4),
            duration: const Duration(seconds: 4),
            builder: (context, value, _) {
              final messages = [
                'Initializing neural pathways...',
                'Synthesizing multi-track layers...',
                'Baking 48kHz spatial audio...',
                'Polishing visual metadata...',
                'Synchronizing with the Mesh...',
              ];
              return Column(
                children: [
                  Text(
                    _isOptimizing
                        ? _optimizingStatus.toUpperCase()
                        : messages[value].toUpperCase(),
                    style: syne(
                      sz: 10,
                      w: FontWeight.bold,
                      c: _isOptimizing ? C.brand : C.sub,
                      ls: 1.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Step ${value + 1} of 5',
                    style: dm(sz: 10, c: C.dim),
                  ),
                ],
              );
            },
          ),

          const SizedBox(height: 60),
          // Progress bar at the bottom
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 60),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                backgroundColor: C.dim,
                valueColor: AlwaysStoppedAnimation<Color>(C.brand),
                minHeight: 2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}


class _UploadBackSegmentClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    const radius = 21.0;
    const point = 22.0;
    return Path()
      ..moveTo(radius, 0)
      ..lineTo(size.width - point - 8, 0)
      ..lineTo(size.width, size.height / 2)
      ..lineTo(size.width - point - 8, size.height)
      ..lineTo(radius, size.height)
      ..quadraticBezierTo(0, size.height, 0, size.height - radius)
      ..lineTo(0, radius)
      ..quadraticBezierTo(0, 0, radius, 0)
      ..close();
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class _UploadNextSegmentClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    const radius = 21.0;
    const notch = 22.0;
    return Path()
      ..moveTo(notch, 0)
      ..lineTo(size.width - radius, 0)
      ..quadraticBezierTo(size.width, 0, size.width, radius)
      ..lineTo(size.width, size.height - radius)
      ..quadraticBezierTo(size.width, size.height, size.width - radius, size.height)
      ..lineTo(notch, size.height)
      ..lineTo(0, size.height / 2)
      ..close();
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class _UpperCaseTextFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) => newValue.copyWith(text: newValue.text.toUpperCase());
}


