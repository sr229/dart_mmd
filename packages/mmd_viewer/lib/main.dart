import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:flutter/gestures.dart'
    show PointerScrollEvent, kMiddleMouseButton, kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:thermion_flutter/thermion_flutter.dart' as thermion;
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vector_math/vector_math_64.dart' as vm64;

import 'mmd_animator.dart';
import 'mmd_bundle.dart';
import 'mmd_compute_worker.dart';
import 'orbit_camera.dart';
import 'pmx_to_scene.dart';
import 'widgets/camera_hud.dart';
import 'widgets/inspector_panel.dart';
import 'widgets/playback_bar.dart';

void main() {
  runApp(const MmdViewerApp());
}

class MmdViewerApp extends StatelessWidget {
  const MmdViewerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MMD Studio Viewer',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.cyan,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const MmdViewerPage(),
    );
  }
}

class MmdViewerPage extends StatefulWidget {
  const MmdViewerPage({super.key});

  @override
  State<MmdViewerPage> createState() => _MmdViewerPageState();
}

class _MmdViewerPageState extends State<MmdViewerPage> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  thermion.ThermionViewer? _viewer;
  Future<void>? _viewerInitFuture;
  thermion.UbershaderMaterialInstance? _floorMaterial;
  thermion.ColorGrading? _colorGrading;
  late final OrbitCameraController _orbitController;
  Timer? _loopTimer;
  final Stopwatch _clockWatch = Stopwatch();
  int _lastTickMicros = 0;
  int _lastClockUiMicros = 0;
  double _viewportAspect = 16.0 / 9.0;
  bool _cameraDirty = true;
  bool _cameraUpdateInFlight = false;
  bool _uploadInFlight = false;
  double _lastScaleValue = 1.0;
  Offset? _lastSecondaryPanPos;
  String? _sceneError;

  PmxSceneResult? _sceneResult;
  PmxModel? _pmxModel;
  String? _textureStatus;
  bool _useTextureAlpha = false;
  bool _physicsEnabled = true;
  List<PmxSubmesh> _submeshes = const [];
  vm.Aabb3? _modelBounds;
  int _modelGeneration = 0;

  final MmdComputeWorker _worker = MmdComputeWorker.create();
  StreamSubscription<MmdFrameResult>? _workerSub;
  bool _workerReady = false;
  double _accumulatedWorkerDt = 0.0;
  MmdFrameResult? _pendingWorkerFrame;

  final List<MmdSequenceItem> _sequence = [];
  int _activeSequenceIndex = -1;
  int _nextSequenceId = 0;
  MmdSequenceItem? _cameraVmd;

  bool _isPlaying = false;
  double _currentFrame = 0.0;

  /// Frame counter for the playback UI only. Playback advances [_currentFrame]
  /// every scene tick; publishing that through [setState] rebuilt the whole app
  /// (inspector list, transport bar, app bar) 30-60 times a second, which is
  /// most of the frame cost in a debug build. The transport bar listens to this
  /// notifier instead, and everything else stays on [setState].
  final ValueNotifier<double> _frameClock = ValueNotifier<double>(0.0);

  // Debug-only frame-cost readout, so the per-phase split is measurable on the
  // target machine instead of guessed at.
  final ValueNotifier<String> _perfLine = ValueNotifier<String>('');
  final Stopwatch _uploadStopwatch = Stopwatch();
  int _perfTicks = 0;
  int _perfVmdUs = 0;
  int _perfMorphUs = 0;
  int _perfBoneUs = 0;
  int _perfPhysUs = 0;
  int _perfSkinUs = 0;
  int _perfUploadUs = 0;
  DateTime _perfWindowStart = DateTime.now();
  double _speed = 1.0;
  MmdLoopMode _loopMode = MmdLoopMode.sequence;
  bool _poseDirty = false;

  bool _autoOrbit = false;
  bool _followVmdCamera = false;
  double _fovDegrees = 45.0;
  bool _showInspector = true;
  bool _isLoading = false;

  AudioPlayer? _audioPlayer;
  StreamSubscription<Duration>? _audioPositionSub;
  Duration? _lastAudioPosition;
  double _volume = 1.0;
  bool _isMuted = false;
  String? _loadedAudioKey;
  bool _audioSeekInFlight = false;
  double? _pendingAudioSeekFrame;

  MmdSequenceItem? get _activeItem =>
      (_activeSequenceIndex >= 0 && _activeSequenceIndex < _sequence.length)
      ? _sequence[_activeSequenceIndex]
      : null;

  bool get _hasAnyCameraTrack =>
      _cameraVmd != null || (_activeItem?.hasCamera ?? false);

  int get _effectiveMaxFrame {
    final motionMax = _activeItem?.maxFrame ?? 0;
    final camMax = _cameraVmd?.maxFrame ?? 0;
    return math.max(motionMax, camMax);
  }

  @override
  void initState() {
    super.initState();
    _orbitController = OrbitCameraController(
      target: vm.Vector3(0.0, 10.0, 0.0),
      distance: 28.0,
      azimuth: 0.0,
      polar: 0.15,
      minDistance: 0.5,
      maxDistance: 250.0,
    );
    _clockWatch.start();
    _loopTimer = Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _onTick(),
    );
    _initAudio();
    _initWorker();
    _viewerInitFuture = _initThermion();
    _tryLoadExampleModel();
  }

  Future<void> _initWorker() async {
    _workerSub = _worker.results.listen(_handleWorkerFrame);
    try {
      await _worker.init();
      _workerReady = true;
    } catch (_) {
      // Ignore if disposed before init completes.
    }
  }

  void _initAudio() {
    try {
      final player = AudioPlayer();
      _audioPlayer = player;
      _audioPositionSub = player.onPositionChanged.listen((pos) {
        _lastAudioPosition = pos;
      });
    } catch (_) {
      // Headless widget tests may not have audio platform channels.
    }
  }

  @override
  void dispose() {
    _loopTimer?.cancel();
    _clockWatch.stop();
    _workerSub?.cancel();
    _worker.dispose();
    _audioPositionSub?.cancel();
    _audioPlayer?.dispose();
    _frameClock.dispose();
    _perfLine.dispose();
    final viewer = _viewer;
    final sceneResult = _sceneResult;
    final floorMat = _floorMaterial;
    final colorGrading = _colorGrading;
    _viewer = null;
    _sceneResult = null;
    _floorMaterial = null;
    _colorGrading = null;
    if (viewer != null) {
      unawaited(_disposeViewer(viewer, sceneResult, floorMat, colorGrading));
    }
    super.dispose();
  }

  Future<void> _disposeViewer(
    thermion.ThermionViewer viewer,
    PmxSceneResult? sceneResult,
    thermion.UbershaderMaterialInstance? floorMat,
    thermion.ColorGrading? colorGrading,
  ) async {
    try {
      await viewer.setRendering(false);
    } catch (_) {}
    if (colorGrading != null) {
      try {
        await viewer.view.setColorGrading(null);
      } catch (_) {}
      try {
        await colorGrading.dispose();
      } catch (_) {}
    }
    if (sceneResult != null) {
      await sceneResult.dispose(viewer);
    }
    if (floorMat != null) {
      try {
        await floorMat.materialInstance.destroy();
      } catch (_) {}
    }
    try {
      await thermion.ThermionFlutterPlugin.instance.destroyTextureForView(
        viewer.view,
      );
    } catch (_) {}
    try {
      await viewer.dispose();
    } catch (_) {}
    try {
      await thermion.ThermionFlutterPlugin.instance.onViewerDisposed(
        viewer.view,
      );
    } catch (_) {}
  }

  Future<void> _initThermion() async {
    try {
      final viewer = await thermion.ThermionFlutterPlugin.createViewer();
      if (!mounted) {
        await _disposeViewer(viewer, null, null, null);
        return;
      }

      // Unlock framerate so Filament renders at the display's native vsync rate
      // (60/120/144 Hz) on its own native render thread without blocking UI.
      viewer.app.setTargetFramerate(0);
      // Filament takes linear RGB; (0.008, 0.010, 0.014) matches dark #14171C.
      await viewer.setBackgroundColor(0.008, 0.010, 0.014, 1.0);
      await viewer.setPostProcessing(true);
      await viewer.setAntiAliasing(false, true, false);
      await viewer.setShadowsEnabled(false);

      // Use Khronos PBR Neutral tone mapping so anime/toon colors stay
      // faithful without ACES shadow crushing or hue shifts.
      final cgBuilder = await viewer.view.createColorGradingBuilder();
      final toneMapper = await thermion.ToneMapper.pbrNeutral(viewer.app);
      final colorGrading = await cgBuilder.toneMapper(toneMapper).build();
      await cgBuilder.dispose();
      await toneMapper.dispose();
      await viewer.view.setColorGrading(colorGrading);
      _colorGrading = colorGrading;

      // Soft studio rig paired with the MMD emissive ambient floor so models
      // keep gentle 3D form without pitch-black undersides.
      await viewer.addDirectLight(
        thermion.DirectLight.sun(
          color: const thermion.LinearColor(1.0, 0.99, 0.98),
          intensity: 55000.0,
          castShadows: false,
          direction: vm64.Vector3(-0.30, -0.45, 0.84)..normalize(),
        ),
      );
      await viewer.addDirectLight(
        thermion.DirectLight(
          type: thermion.LightType.DIRECTIONAL,
          color: const thermion.LinearColor(0.88, 0.92, 1.0),
          intensity: 25000.0,
          castShadows: false,
          position: vm64.Vector3.zero(),
          direction: vm64.Vector3(0.45, 0.25, 0.85)..normalize(),
        ),
      );
      await viewer.addDirectLight(
        thermion.DirectLight(
          type: thermion.LightType.DIRECTIONAL,
          color: const thermion.LinearColor(0.95, 0.95, 1.0),
          intensity: 20000.0,
          castShadows: false,
          position: vm64.Vector3.zero(),
          direction: vm64.Vector3(0.0, -0.40, -0.92)..normalize(),
        ),
      );

      await _addReferenceFloor(viewer);
      await _syncOrbitCamera(viewer);
      await viewer.setRendering(true);

      if (!mounted) {
        await _disposeViewer(viewer, null, _floorMaterial, _colorGrading);
        return;
      }
      setState(() {
        _viewer = viewer;
        _sceneError = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _sceneError = e.toString());
      }
    }
  }

  Future<void> _addReferenceFloor(thermion.ThermionViewer viewer) async {
    const half = 30.0;
    final floorGeom = thermion.Geometry(
      Float32List.fromList([
        -half, 0.0, -half,
        half, 0.0, -half,
        half, 0.0, half,
        -half, 0.0, half,
      ]),
      const [0, 2, 1, 0, 3, 2],
      normals: Float32List.fromList([
        0.0, 1.0, 0.0,
        0.0, 1.0, 0.0,
        0.0, 1.0, 0.0,
        0.0, 1.0, 0.0,
      ]),
      uvs: Float32List.fromList([0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0]),
      indexType: thermion.IndexType.USHORT,
    );
    final floorMat = await viewer.app.createUbershaderMaterial(
      doubleSided: true,
      alphaMode: thermion.AlphaMode.OPAQUE,
    );
    await floorMat.setBaseColorFactor(0.14, 0.16, 0.19, 1.0);
    await floorMat.setMetallicFactor(0.0);
    await floorMat.setRoughnessFactor(0.95);
    await floorMat.setDoubleSided(true);
    _floorMaterial = floorMat;
    await viewer.createGeometry(
      floorGeom,
      materialInstances: [floorMat.materialInstance],
    );
  }

  Future<void> _syncOrbitCamera(thermion.ThermionViewer viewer) async {
    if (_cameraUpdateInFlight) return;
    _cameraUpdateInFlight = true;
    _cameraDirty = false;
    try {
      final camera = await viewer.getActiveCamera();
      await _orbitController.applyToCamera(
        camera,
        fovDegrees: _fovDegrees,
        aspect: _viewportAspect,
      );
    } catch (_) {
      // Ignore transient camera errors during shutdown.
    } finally {
      _cameraUpdateInFlight = false;
    }
  }

  Future<void> _tryLoadExampleModel() async {
    try {
      const path = 'packages/mmd_parser/example/model.pmx';
      final data = await rootBundle.load(path);
      if (!mounted) return;
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      await _loadPmxBytes(bytes, label: 'model.pmx');
    } catch (_) {
      // No bundled example model; user can upload via the UI.
    }
  }

  Future<void> _pickPmxOrZipFile() async {
    const zipOrPmxGroup = XTypeGroup(
      label: 'Model Bundles & PMX (*.zip, *.pmx)',
      extensions: ['zip', 'pmx'],
    );
    const zipGroup = XTypeGroup(
      label: 'ZIP Model Bundles (*.zip)',
      extensions: ['zip'],
    );
    const pmxGroup = XTypeGroup(
      label: 'PMX Models (*.pmx)',
      extensions: ['pmx'],
    );
    final file = await openFile(
      acceptedTypeGroups: [zipOrPmxGroup, zipGroup, pmxGroup],
    );
    if (file == null) return;
    await _handlePickedFile(file);
  }

  Future<void> _pickCameraVmdFile() async {
    const typeGroup = XTypeGroup(
      label: 'VMD Camera Motion (*.vmd)',
      extensions: ['vmd'],
    );
    final file = await openFile(acceptedTypeGroups: [typeGroup]);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    await _loadCameraVmdBytes(bytes, name: file.name);
  }

  Future<bool> _loadCameraVmdBytes(
    Uint8List bytes, {
    required String name,
    bool silent = false,
  }) async {
    try {
      final vmd = VmdModel.parse(bytes);
      if (vmd.cameraFrames.isEmpty) {
        _showMessage('"$name" has no camera keyframes', isError: true);
        return false;
      }
      final item = MmdSequenceItem(
        id: 'cam_${_nextSequenceId++}',
        name: name,
        vmd: vmd,
      );
      if (!mounted) return false;
      _worker.setCameraVmd(bytes);
      setState(() {
        _cameraVmd = item;
        _setFollowVmdCamera(true);
        _poseDirty = true;
      });
      if (!silent) {
        _showMessage('Loaded Camera VMD: $name');
      }
      return true;
    } catch (e) {
      _showMessage('Failed to parse Camera VMD ($name): $e', isError: true);
      return false;
    }
  }

  Future<void> _pickVmdFiles() async {
    const typeGroup = XTypeGroup(
      label: 'VMD Motions & Camera (*.vmd)',
      extensions: ['vmd'],
    );
    final files = await openFiles(acceptedTypeGroups: [typeGroup]);
    if (files.isEmpty) return;
    await _loadVmdFiles(files);
  }

  Future<void> _pickAnyMmdFiles() async {
    const allGroup = XTypeGroup(
      label: 'All MMD Files (*.zip, *.pmx, *.vmd, audio)',
      extensions: ['zip', 'pmx', 'vmd', ...kSupportedAudioExtensions],
    );
    const zipGroup = XTypeGroup(
      label: 'ZIP Model Bundles (*.zip)',
      extensions: ['zip'],
    );
    const pmxGroup = XTypeGroup(
      label: 'PMX Models (*.pmx)',
      extensions: ['pmx'],
    );
    const vmdGroup = XTypeGroup(
      label: 'VMD Motions & Camera (*.vmd)',
      extensions: ['vmd'],
    );
    const audioGroup = XTypeGroup(
      label: 'Audio Tracks (*.mp3, *.wav, *.ogg, *.m4a)',
      extensions: kSupportedAudioExtensions,
    );
    final files = await openFiles(
      acceptedTypeGroups: [allGroup, zipGroup, pmxGroup, vmdGroup, audioGroup],
    );
    if (files.isEmpty) return;

    final vmds = <XFile>[];
    final audios = <XFile>[];
    for (final f in files) {
      final lower = f.name.toLowerCase();
      if (lower.endsWith('.vmd')) {
        vmds.add(f);
      } else if (isAudioFileName(lower)) {
        audios.add(f);
      } else {
        await _handlePickedFile(f);
      }
    }
    if (vmds.isNotEmpty) {
      await _loadVmdFiles(vmds);
    }
    if (audios.isNotEmpty) {
      await _attachPickedAudio(audios.first);
    }
  }

  Future<void> _attachPickedAudio(XFile file, {int? targetIndex}) async {
    final idx = targetIndex ?? _activeSequenceIndex;
    if (idx < 0 || idx >= _sequence.length) {
      _showMessage(
        'Load a VMD motion first to attach ${file.name}',
        isError: true,
      );
      return;
    }
    final bytes = await file.readAsBytes();
    final track = MmdAudioTrack(
      name: file.name,
      bytes: bytes,
      mimeType: mimeTypeForAudioFile(file.name),
    );
    if (!mounted) return;
    setState(() {
      _sequence[idx].audio = track;
      if (idx == _activeSequenceIndex) {
        _loadedAudioKey = null;
      }
    });
    if (idx == _activeSequenceIndex) {
      await _prepareActiveAudio(autoPlay: _isPlaying);
    }
    _showMessage('Attached audio "${file.name}" to ${_sequence[idx].name}');
  }

  Future<void> _pickAudioForItem(int index) async {
    const audioGroup = XTypeGroup(
      label: 'Audio Tracks (*.mp3, *.wav, *.ogg, *.m4a, *.aac, *.flac)',
      extensions: kSupportedAudioExtensions,
    );
    final file = await openFile(acceptedTypeGroups: [audioGroup]);
    if (file == null) return;
    await _attachPickedAudio(file, targetIndex: index);
  }

  Future<void> _handlePickedFile(XFile file) async {
    final lower = file.name.toLowerCase();
    final bytes = await file.readAsBytes();
    if (lower.endsWith('.zip')) {
      await _loadZipBundle(bytes, label: file.name);
    } else if (lower.endsWith('.pmx')) {
      final resolver = PmxTextureResolver.fromDisk(kIsWeb ? null : file.path);
      await _loadPmxBytes(bytes, label: file.name, resolver: resolver);
    } else if (lower.endsWith('.vmd')) {
      await _addVmdBytes(bytes, name: file.name);
    }
  }

  Future<void> _loadZipBundle(Uint8List bytes, {required String label}) async {
    setState(() => _isLoading = true);
    try {
      final bundle = extractMmdZip(bytes);
      if (bundle.pmxEntries.isEmpty && bundle.vmdEntries.isEmpty) {
        _showMessage('No .pmx or .vmd files found in $label', isError: true);
        return;
      }

      if (bundle.pmxEntries.isNotEmpty) {
        ZipModelEntry? selected = bundle.pmxEntries.first;
        if (bundle.pmxEntries.length > 1 && mounted) {
          setState(() => _isLoading = false);
          selected = await _promptSelectZipPmx(bundle.pmxEntries);
          if (selected == null) return;
        }
        final resolver = PmxTextureResolver.fromZip(bundle, selected.directory);
        await _loadPmxBytes(
          selected.bytes,
          label: selected.fileName,
          resolver: resolver,
        );
      }

      if (bundle.vmdEntries.isNotEmpty) {
        var added = 0;
        for (final vmdEntry in bundle.vmdEntries) {
          final pairedAudio = _findMatchingAudioInZip(
            vmdEntry,
            bundle.audioEntries,
            totalVmds: bundle.vmdEntries.length,
          );
          if (await _addVmdBytes(
            vmdEntry.bytes,
            name: vmdEntry.fileName,
            audio: pairedAudio,
            silent: true,
          )) {
            added++;
          }
        }
        if (added > 0) {
          _showMessage('Added $added VMD(s) from $label');
        }
      }
    } catch (e) {
      _showMessage('Failed to read ZIP ($label): $e', isError: true);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<ZipModelEntry?> _promptSelectZipPmx(List<ZipModelEntry> entries) {
    return showDialog<ZipModelEntry>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Select PMX Model in ZIP'),
        children: [
          for (final entry in entries)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(entry),
              child: Text(entry.path),
            ),
        ],
      ),
    );
  }

  Future<void> _loadPmxBytes(
    Uint8List bytes, {
    required String label,
    PmxTextureResolver? resolver,
  }) async {
    setState(() => _isLoading = true);
    try {
      await _viewerInitFuture;
      final viewer = _viewer;
      if (viewer == null) {
        _showMessage(
          '3D renderer unavailable: ${_sceneError ?? "not initialized"}',
          isError: true,
        );
        return;
      }

      final model = PmxModel.parse(bytes);
      final converter = PmxSceneConverter(
        resolveTexture: resolver?.resolve,
        useTextureAlpha: _useTextureAlpha,
      );
      final result = await converter.toThermionScene(model, viewer);
      if (!mounted) {
        await result.dispose(viewer);
        return;
      }

      final previous = _sceneResult;
      _sceneResult = result;
      if (previous != null) {
        await previous.dispose(viewer);
      }

      final texStatus = resolver != null && resolver.totalRequested > 0
          ? '${resolver.resolvedCount}/${resolver.totalRequested} tex'
          : (model.textures.isNotEmpty && kIsWeb && resolver == null)
          ? '0/${model.textures.length} tex (use ZIP)'
          : null;

      final generation = ++_modelGeneration;
      _worker.setModel(
        generation: generation,
        pmxBytes: bytes,
        submeshes: [
          for (final s in result.submeshes)
            RawSubmeshSpec(
              materialIndex: s.materialIndex,
              vertexIndices: s.vertexIndices,
              bindTexCoords: s.bindTexCoords,
              baseDiffuse: Float32List.fromList([
                s.baseDiffuse.x,
                s.baseDiffuse.y,
                s.baseDiffuse.z,
                s.baseDiffuse.w,
              ]),
            ),
        ],
      );

      setState(() {
        _pmxModel = model;
        _textureStatus = texStatus;
        _submeshes = result.submeshes;
        _modelBounds = result.bounds;
        _poseDirty = true;
      });
      _resetCameraToModel();
      _showMessage('Loaded PMX: ${model.name.isNotEmpty ? model.name : label}');
    } catch (e) {
      _showMessage('Failed to parse PMX ($label): $e', isError: true);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  MmdAudioTrack? _findMatchingAudioInZip(
    ZipModelEntry vmdEntry,
    List<ZipModelEntry> audioEntries, {
    required int totalVmds,
  }) {
    if (audioEntries.isEmpty) return null;
    String stem(String name) {
      final dot = name.lastIndexOf('.');
      return (dot < 0 ? name : name.substring(0, dot)).toLowerCase();
    }

    final vmdStem = stem(vmdEntry.fileName);
    ZipModelEntry? match;
    for (final a in audioEntries) {
      if (stem(a.fileName) == vmdStem) {
        match = a;
        break;
      }
    }
    match ??= (totalVmds == 1 && audioEntries.length == 1)
        ? audioEntries.first
        : null;
    if (match == null) return null;
    return MmdAudioTrack(
      name: match.fileName,
      bytes: match.bytes,
      mimeType: mimeTypeForAudioFile(match.fileName),
    );
  }

  Future<bool> _addVmdBytes(
    Uint8List bytes, {
    required String name,
    MmdAudioTrack? audio,
    bool silent = false,
  }) async {
    try {
      final vmd = VmdModel.parse(bytes);
      final item = MmdSequenceItem(
        id: 'seq_${_nextSequenceId++}',
        name: name,
        vmd: vmd,
        audio: audio,
      );
      if (!mounted) return false;

      // Camera-only VMDs automatically attach to the dedicated Camera VMD slot
      // so they play simultaneously with bone/morph motion VMDs.
      if (item.isCameraOnly) {
        _worker.setCameraVmd(bytes);
        setState(() {
          _cameraVmd = item;
          _setFollowVmdCamera(true);
          _poseDirty = true;
        });
        if (!silent) {
          _showMessage('Loaded Camera VMD: $name');
        }
        return true;
      }

      _worker.registerMotion(item.id, bytes);
      final wasEmpty = _activeSequenceIndex < 0;
      setState(() {
        _sequence.add(item);
        if (wasEmpty) {
          _activeSequenceIndex = 0;
          _currentFrame = 0.0;
          if (item.hasCamera) {
            _setFollowVmdCamera(true);
          }
        }
        _poseDirty = true;
      });
      if (wasEmpty && item.audio != null) {
        await _prepareActiveAudio(autoPlay: _isPlaying);
      }
      if (!silent) {
        _showMessage('Added VMD: $name');
      }
      return true;
    } catch (e) {
      _showMessage('Failed to parse VMD ($name): $e', isError: true);
      return false;
    }
  }

  Future<void> _loadVmdFiles(List<XFile> files) async {
    var added = 0;
    for (final file in files) {
      final bytes = await file.readAsBytes();
      if (await _addVmdBytes(bytes, name: file.name, silent: true)) {
        added++;
      }
    }
    if (added == 0 || !mounted) return;
    _showMessage('Added $added VMD motion(s) to sequence');
  }

  void _showMessage(String text, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }

  void _setFollowVmdCamera(bool enabled) {
    _followVmdCamera = enabled;
    if (!enabled) {
      _cameraDirty = true;
    }
  }

  void _resetCameraToModel() {
    setState(() => _setFollowVmdCamera(false));
    final bounds = _modelBounds;
    if (bounds != null) {
      _orbitController.frame(bounds, margin: 1.4, fovDegrees: _fovDegrees);
    } else {
      _orbitController.target = vm.Vector3(0.0, 10.0, 0.0);
      _orbitController.distance = 28.0;
      _orbitController.setAngles(0.0, 0.15);
    }
    _cameraDirty = true;
  }

  void _applyCameraPreset(CameraPreset preset) {
    setState(() => _setFollowVmdCamera(false));
    final bounds = _modelBounds;
    if (bounds != null) {
      _orbitController.frame(bounds, margin: 1.4, fovDegrees: _fovDegrees);
    }
    final (targetAzimuth, targetPolar) = switch (preset) {
      CameraPreset.front => (0.0, 0.12),
      CameraPreset.back => (math.pi, 0.12),
      CameraPreset.left => (-math.pi / 2, 0.12),
      CameraPreset.right => (math.pi / 2, 0.12),
      CameraPreset.top => (0.0, math.pi / 2 - 0.05),
    };
    _orbitController.setAngles(targetAzimuth, targetPolar);
    _cameraDirty = true;
  }

  void _onTick() {
    if (!mounted) return;
    final nowMicros = _clockWatch.elapsedMicroseconds;
    final prevMicros = _lastTickMicros;
    _lastTickMicros = nowMicros;
    final deltaSeconds = prevMicros == 0
        ? 0.0
        : ((nowMicros - prevMicros) / 1000000.0).clamp(0.0, 0.1);

    if (_autoOrbit && !_followVmdCamera) {
      _orbitController.orbitBy(deltaSeconds * 0.6, 0.0);
      _cameraDirty = true;
    }

    final viewer = _viewer;
    if (viewer != null && _cameraDirty && !_followVmdCamera) {
      unawaited(_syncOrbitCamera(viewer));
    }

    final item = _activeItem;
    final maxF = _effectiveMaxFrame;
    if ((item != null || _cameraVmd != null) && _isPlaying) {
      var nextFrame = _currentFrame + deltaSeconds * kMmdFps * _speed;

      // Keep motion synced to the audio clock when an audio track is playing.
      final audio = item?.audio;
      final audioPos = _lastAudioPosition;
      if (audio != null && audioPos != null) {
        final audioFrame =
            ((audioPos.inMilliseconds - audio.offsetMs) / 1000.0) * kMmdFps;
        if (audioFrame >= 0 && (audioFrame - nextFrame).abs() > 5.0) {
          nextFrame = audioFrame;
        }
      }

      if (maxF <= 0) {
        _advanceAfterTrackEnd();
      } else if (nextFrame >= maxF) {
        _advanceAfterTrackEnd(overflow: nextFrame - maxF);
      } else {
        // Deliberately not setState: update _frameClock at ~10 Hz so the
        // transport bar stays smooth without forcing 60 Hz Flutter repaints.
        _currentFrame = nextFrame;
        if (nowMicros - _lastClockUiMicros >= 100000) {
          _lastClockUiMicros = nowMicros;
          _frameClock.value = nextFrame;
        }
        _accumulatedWorkerDt += deltaSeconds;
      }
    }

    // Apply at most one completed worker frame at a time without blocking the
    // Flutter UI thread; Thermion processes buffer updates on its native thread.
    final pending = _pendingWorkerFrame;
    if (pending != null && !_uploadInFlight && viewer != null) {
      _pendingWorkerFrame = null;
      unawaited(_applyWorkerFrame(pending, viewer));
    }

    // Dispatch a non-blocking frame evaluation to the background worker isolate
    // whenever it is idle. The UI isolate returns immediately (< 0.05 ms).
    if (_workerReady && (_poseDirty || _isPlaying) && !_worker.isBusy) {
      if (_activeItem == null && _cameraVmd == null) {
        _poseDirty = false;
        if (viewer != null) {
          unawaited(_resetSubmeshesToBindPose(viewer));
        }
      } else {
        final dt = _isPlaying ? _accumulatedWorkerDt : 0.0;
        _accumulatedWorkerDt = 0.0;
        _poseDirty = false;
        _worker.requestFrame(
          motionId: _activeItem?.id,
          frame: _currentFrame,
          deltaSeconds: dt,
          physicsEnabled: _physicsEnabled,
        );
      }
    }

    if (kDebugMode && (_isPlaying || _autoOrbit)) {
      _perfTicks++;
      final now = DateTime.now();
      final windowMs = now.difference(_perfWindowStart).inMilliseconds;
      if (windowMs >= 500) {
        _perfLine.value = _formatPerfLine(windowMs);
        _perfTicks = 0;
        _perfWindowStart = now;
      }
    }
  }

  Future<void> _resetSubmeshesToBindPose(thermion.ThermionViewer viewer) async {
    final futures = <Future<void>>[
      for (final s in _submeshes) s.resetToBindPose(viewer),
    ];
    await Future.wait(futures);
  }

  void _handleWorkerFrame(MmdFrameResult res) {
    if (!mounted || res.modelGeneration != _modelGeneration) return;
    _pendingWorkerFrame = res;
  }

  Future<void> _applyWorkerFrame(
    MmdFrameResult res,
    thermion.ThermionViewer viewer,
  ) async {
    if (!mounted || res.modelGeneration != _modelGeneration) return;
    _uploadInFlight = true;

    _perfVmdUs = res.vmdMicros;
    _perfMorphUs = res.morphMicros;
    _perfBoneUs = res.boneMicros;
    _perfPhysUs = res.physicsMicros;
    _perfSkinUs = res.skinMicros;

    _uploadStopwatch
      ..reset()
      ..start();

    try {
      final ops = <Future<void>>[];
      final count = math.min(res.positions.length, _submeshes.length);
      final quatCount = res.tangentQuats.length;
      for (var i = 0; i < count; i++) {
        final s = _submeshes[i];
        ops.add(s.uploadPositions(res.positions[i]));
        if (i < quatCount) {
          ops.add(s.uploadTangentQuats(res.tangentQuats[i]));
        }
      }

      for (final entry in res.uvUpdates.entries) {
        final idx = entry.key;
        if (idx >= 0 && idx < _submeshes.length) {
          final s = _submeshes[idx];
          ops.add(s.uploadTexCoords(entry.value));
          s.uvDirty = true;
        }
      }

      final matColors = res.materialColors;
      if (matColors != null) {
        for (var i = 0; i < _submeshes.length; i++) {
          final o = i * 4;
          if (o + 3 >= matColors.length) break;
          final s = _submeshes[i];
          ops.add(
            s.applyMaterialColor(
              viewer,
              matColors[o],
              matColors[o + 1],
              matColors[o + 2],
              matColors[o + 3],
            ),
          );
        }
      }

      final cam = res.camera;
      if (_followVmdCamera && cam != null && cam.length >= 10) {
        ops.add(() async {
          final camera = await viewer.getActiveCamera();
          final fovDeg = (cam[9] * vm.radians2Degrees).clamp(10.0, 120.0);
          final safeAspect = _viewportAspect.isFinite && _viewportAspect > 0.01
              ? _viewportAspect
              : 1.0;
          await camera.setProjectionFromVerticalFieldOfView(
            fovDeg,
            0.05,
            500.0,
            safeAspect,
          );
          await camera.lookAt(
            vm64.Vector3(cam[0], cam[1], cam[2]),
            focus: vm64.Vector3(cam[3], cam[4], cam[5]),
            up: vm64.Vector3(cam[6], cam[7], cam[8]),
          );
        }());
      }

      await Future.wait(ops);
      _perfUploadUs = _uploadStopwatch.elapsedMicroseconds;
      // Yield briefly to the OS/Win32 message loop so pointer clicks, sliders,
      // and window dragging are never starved by continuous FFI uploads.
      await Future<void>.delayed(const Duration(milliseconds: 4));
    } catch (_) {
      // Ignore transient upload errors if model/viewer is disposed mid-frame.
    } finally {
      _uploadInFlight = false;
    }
  }

  String _formatPerfLine(int windowMs) {
    final fps = (_perfTicks * 1000 / windowMs).toStringAsFixed(1);
    if (_pmxModel == null) return '$fps f/s · no model';
    String ms(int us) => '${(us / 1000).toStringAsFixed(1)}ms';
    return '$fps f/s · ui upload ${ms(_perfUploadUs)} · worker '
        'vmd ${ms(_perfVmdUs)} morph ${ms(_perfMorphUs)} '
        'bones ${ms(_perfBoneUs)} phys ${ms(_perfPhysUs)} '
        'skin ${ms(_perfSkinUs)}';
  }

  void _advanceAfterTrackEnd({double overflow = 0.0}) {
    switch (_loopMode) {
      case MmdLoopMode.single:
        final maxF = _activeItem?.maxFrame ?? 0;
        final target = maxF > 0 ? (overflow % maxF) : 0.0;
        _currentFrame = target;
        _frameClock.value = target;
        _poseDirty = true;
        _seekAudioToFrame(target);
      case MmdLoopMode.sequence:
        if (_sequence.isEmpty) return;
        final nextIdx = (_activeSequenceIndex + 1) % _sequence.length;
        setState(() {
          _activeSequenceIndex = nextIdx;
          _currentFrame = 0.0;
          _frameClock.value = 0.0;
          _setFollowVmdCamera(_sequence[nextIdx].hasCamera);
          _poseDirty = true;
        });
        _prepareActiveAudio(autoPlay: true);
      case MmdLoopMode.off:
        if (_activeSequenceIndex + 1 < _sequence.length) {
          setState(() {
            _activeSequenceIndex++;
            _currentFrame = 0.0;
            _frameClock.value = 0.0;
            _setFollowVmdCamera(_sequence[_activeSequenceIndex].hasCamera);
            _poseDirty = true;
          });
          _prepareActiveAudio(autoPlay: true);
        } else {
          final endFrame = (_activeItem?.maxFrame ?? 0).toDouble();
          setState(() {
            _isPlaying = false;
            _currentFrame = endFrame;
            _frameClock.value = endFrame;
            _poseDirty = true;
          });
          _audioPlayer?.pause();
        }
    }
  }

  Duration _audioDurationForFrame(double frame, MmdAudioTrack audio) {
    final ms = ((frame / kMmdFps) * 1000.0).round() + audio.offsetMs;
    return Duration(milliseconds: math.max(0, ms));
  }

  Future<void> _prepareActiveAudio({required bool autoPlay}) async {
    final player = _audioPlayer;
    final item = _activeItem;
    if (player == null) return;
    if (item == null || item.audio == null) {
      _loadedAudioKey = null;
      _lastAudioPosition = null;
      await player.stop();
      return;
    }

    final audio = item.audio!;
    final key = '${item.id}:${audio.name}';
    try {
      if (_loadedAudioKey != key) {
        _loadedAudioKey = key;
        _lastAudioPosition = null;
        await player.setSource(
          BytesSource(audio.bytes, mimeType: audio.mimeType),
        );
      }
      await player.setVolume(_isMuted ? 0.0 : _volume);
      await player.setPlaybackRate(_speed);
      final targetPos = _audioDurationForFrame(_currentFrame, audio);
      await player.seek(targetPos);
      if (autoPlay) {
        await player.resume();
      } else {
        await player.pause();
      }
    } catch (_) {
      // Ignore transient web/audio decode errors.
    }
  }

  Future<void> _seekAudioToFrame(double frame) async {
    final player = _audioPlayer;
    final audio = _activeItem?.audio;
    if (player == null || audio == null) return;
    if (_audioSeekInFlight) {
      _pendingAudioSeekFrame = frame;
      return;
    }
    _audioSeekInFlight = true;
    try {
      await player.seek(_audioDurationForFrame(frame, audio));
    } catch (_) {
      // Ignore transient platform audio seek errors.
    } finally {
      _audioSeekInFlight = false;
      final pending = _pendingAudioSeekFrame;
      _pendingAudioSeekFrame = null;
      if (pending != null && mounted) {
        unawaited(_seekAudioToFrame(pending));
      }
    }
  }

  void _selectSequenceItem(int index) {
    if (index < 0 || index >= _sequence.length) return;
    final selected = _sequence[index];
    setState(() {
      _activeSequenceIndex = index;
      _currentFrame = 0.0;
      if (selected.hasCamera) {
        _setFollowVmdCamera(true);
      } else if (_followVmdCamera) {
        _setFollowVmdCamera(false);
      }
      _poseDirty = true;
    });
    _worker.resetPhysics();
    _prepareActiveAudio(autoPlay: _isPlaying);
  }

  void _moveSequenceItem(int oldIndex, int newIndex) {
    if (newIndex < 0 || newIndex >= _sequence.length) return;
    setState(() {
      final item = _sequence.removeAt(oldIndex);
      _sequence.insert(newIndex, item);
      if (_activeSequenceIndex == oldIndex) {
        _activeSequenceIndex = newIndex;
      } else if (_activeSequenceIndex == newIndex) {
        _activeSequenceIndex = oldIndex;
      }
    });
  }

  void _removeSequenceItem(int index) {
    final removedId = _sequence[index].id;
    _worker.unregisterMotion(removedId);
    setState(() {
      _sequence.removeAt(index);
      if (_sequence.isEmpty) {
        _activeSequenceIndex = -1;
        _isPlaying = false;
        _currentFrame = 0.0;
        _setFollowVmdCamera(false);
      } else if (_activeSequenceIndex >= _sequence.length) {
        _activeSequenceIndex = _sequence.length - 1;
        _currentFrame = 0.0;
      }
      _poseDirty = true;
    });
    _worker.resetPhysics();
    _prepareActiveAudio(autoPlay: _isPlaying);
  }

  void _clearSequence() {
    _worker.clearMotions();
    setState(() {
      _sequence.clear();
      _activeSequenceIndex = -1;
      _isPlaying = false;
      _currentFrame = 0.0;
      _setFollowVmdCamera(false);
      _poseDirty = true;
    });
    _prepareActiveAudio(autoPlay: false);
  }

  Future<void> _toggleTextureAlpha(bool enabled) async {
    setState(() => _useTextureAlpha = enabled);
    final viewer = _viewer;
    final sceneResult = _sceneResult;
    if (viewer == null || sceneResult == null) return;
    for (final s in _submeshes) {
      if (s.baseDiffuse.w >= 0.999 && s.hasTexture && s.hasTextureAlpha) {
        await PmxSceneConverter.swapSubmeshAlphaMode(
          viewer: viewer,
          sampler: sceneResult.sampler,
          submesh: s,
          alphaMode: enabled
              ? thermion.AlphaMode.MASK
              : thermion.AlphaMode.OPAQUE,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 880;
    final active = _activeItem;

    final inspector = InspectorPanel(
      pmxModel: _pmxModel,
      textureStatus: _textureStatus,
      useTextureAlpha: _useTextureAlpha,
      physicsEnabled: _physicsEnabled,
      sequence: _sequence,
      activeSequenceIndex: _activeSequenceIndex,
      cameraVmd: _cameraVmd,
      fovDegrees: _fovDegrees,
      orbitDistance: _orbitController.distance,
      onUploadPmx: _pickPmxOrZipFile,
      onToggleTextureAlpha: _toggleTextureAlpha,
      onTogglePhysics: (enabled) => setState(() {
        _physicsEnabled = enabled;
        _worker.resetPhysics();
        _poseDirty = true;
      }),
      onAddVmds: _pickVmdFiles,
      onUploadCameraVmd: _pickCameraVmdFile,
      onClearCameraVmd: () {
        _worker.setCameraVmd(null);
        setState(() {
          _cameraVmd = null;
          if (!(_activeItem?.hasCamera ?? false)) {
            _setFollowVmdCamera(false);
          }
          _poseDirty = true;
        });
      },
      onSelectSequenceItem: _selectSequenceItem,
      onAttachAudioToItem: _pickAudioForItem,
      onRemoveAudioFromItem: (idx) {
        if (idx < 0 || idx >= _sequence.length) return;
        setState(() {
          _sequence[idx].audio = null;
          if (idx == _activeSequenceIndex) {
            _loadedAudioKey = null;
          }
        });
        if (idx == _activeSequenceIndex) {
          _prepareActiveAudio(autoPlay: false);
        }
      },
      onAudioOffsetChanged: (idx, offsetMs) {
        if (idx < 0 || idx >= _sequence.length) return;
        setState(() => _sequence[idx].audio?.offsetMs = offsetMs);
        if (idx == _activeSequenceIndex) {
          _seekAudioToFrame(_currentFrame);
        }
      },
      onMoveSequenceItem: _moveSequenceItem,
      onRemoveSequenceItem: _removeSequenceItem,
      onClearSequence: _clearSequence,
      onFovChanged: (deg) {
        setState(() {
          _fovDegrees = deg;
          _cameraDirty = true;
        });
      },
      onResetCamera: _resetCameraToModel,
    );

    return Scaffold(
      key: _scaffoldKey,
      appBar: AppBar(
        title: const Text('MMD Studio Viewer'),
        actions: [
          FilledButton.tonalIcon(
            onPressed: _pickAnyMmdFiles,
            icon: const Icon(Icons.upload_file, size: 18),
            label: const Text('Upload ZIP / PMX / VMD'),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: isWide ? 'Toggle Inspector' : 'Open Inspector',
            icon: Icon(
              isWide
                  ? (_showInspector ? Icons.view_sidebar : Icons.menu_open)
                  : Icons.tune,
            ),
            onPressed: () {
              if (isWide) {
                setState(() => _showInspector = !_showInspector);
              } else {
                _scaffoldKey.currentState?.openEndDrawer();
              }
            },
          ),
          const SizedBox(width: 4),
        ],
      ),
      endDrawer: isWide ? null : Drawer(child: SafeArea(child: inspector)),
      body: Column(
        children: [
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (_viewer != null)
                        LayoutBuilder(
                          builder: (context, constraints) {
                            if (constraints.maxHeight > 0 &&
                                constraints.maxWidth > 0) {
                              final aspect =
                                  constraints.maxWidth / constraints.maxHeight;
                              if ((aspect - _viewportAspect).abs() > 1e-4) {
                                _viewportAspect = aspect;
                                _cameraDirty = true;
                              }
                            }
                            return Listener(
                              onPointerSignal: (event) {
                                if (_followVmdCamera) return;
                                if (event is PointerScrollEvent) {
                                  _orbitController.dollyBy(
                                    -event.scrollDelta.dy * 0.015,
                                  );
                                  _cameraDirty = true;
                                }
                              },
                              onPointerDown: (event) {
                                if (_followVmdCamera) return;
                                final isPanButton =
                                    (event.buttons &
                                        (kSecondaryMouseButton |
                                            kMiddleMouseButton)) !=
                                    0;
                                if (isPanButton) {
                                  _lastSecondaryPanPos = event.localPosition;
                                }
                              },
                              onPointerMove: (event) {
                                if (_followVmdCamera) return;
                                final prev = _lastSecondaryPanPos;
                                if (prev != null) {
                                  final delta = event.localPosition - prev;
                                  _lastSecondaryPanPos = event.localPosition;
                                  _orbitController.panBy(delta.dx, delta.dy);
                                  _cameraDirty = true;
                                }
                              },
                              onPointerUp: (_) => _lastSecondaryPanPos = null,
                              onPointerCancel: (_) =>
                                  _lastSecondaryPanPos = null,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onScaleStart: (_) => _lastScaleValue = 1.0,
                                onScaleUpdate: (details) {
                                  if (_followVmdCamera) return;
                                  if (_lastSecondaryPanPos != null) return;
                                  if (details.pointerCount >= 2) {
                                    final scaleDelta =
                                        details.scale - _lastScaleValue;
                                    _lastScaleValue = details.scale;
                                    if (scaleDelta.abs() > 1e-4) {
                                      _orbitController.dollyBy(
                                        scaleDelta * 8.0,
                                      );
                                    }
                                    _orbitController.panBy(
                                      details.focalPointDelta.dx,
                                      details.focalPointDelta.dy,
                                    );
                                  } else {
                                    _orbitController.orbitBy(
                                      -details.focalPointDelta.dx * 0.008,
                                      details.focalPointDelta.dy * 0.008,
                                    );
                                  }
                                  _cameraDirty = true;
                                },
                                child: thermion.ThermionWidget(
                                  viewer: _viewer!,
                                ),
                              ),
                            );
                          },
                        )
                      else
                        Container(
                          color: Theme.of(context).colorScheme.surface,
                          alignment: Alignment.bottomCenter,
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            _sceneError ?? 'Initializing 3D viewport...',
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ),
                      Positioned(
                        top: 12,
                        left: 12,
                        right: 12,
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: CameraHud(
                            autoOrbit: _autoOrbit,
                            followVmdCamera: _followVmdCamera,
                            hasVmdCamera: _hasAnyCameraTrack,
                            onSelectPreset: _applyCameraPreset,
                            onResetCamera: _resetCameraToModel,
                            onZoomIn: () {
                              _orbitController.dollyBy(1.5);
                              _cameraDirty = true;
                            },
                            onZoomOut: () {
                              _orbitController.dollyBy(-1.5);
                              _cameraDirty = true;
                            },
                            onToggleAutoOrbit: () =>
                                setState(() => _autoOrbit = !_autoOrbit),
                            onToggleVmdCamera: () => setState(() {
                              _setFollowVmdCamera(!_followVmdCamera);
                              _poseDirty = true;
                            }),
                          ),
                        ),
                      ),
                      if (_pmxModel == null && !_isLoading)
                        Center(
                          child: _EmptyViewportCard(
                            onUploadPmx: _pickPmxOrZipFile,
                            onUploadVmds: _pickVmdFiles,
                          ),
                        ),
                      if (kDebugMode)
                        Positioned(
                          left: 12,
                          bottom: 12,
                          child: ValueListenableBuilder<String>(
                            valueListenable: _perfLine,
                            builder: (context, line, _) => IgnorePointer(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.55),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  line,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11,
                                    color: Colors.white70,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (_isLoading)
                        const Center(child: CircularProgressIndicator()),
                    ],
                  ),
                ),
                if (isWide && _showInspector) inspector,
              ],
            ),
          ),
          // Only the transport bar follows the frame counter. Rebuilding the
          // whole page every tick is what held playback near 20 FPS in debug.
          ValueListenableBuilder<double>(
            valueListenable: _frameClock,
            builder: (context, _, __) => PlaybackBar(
              hasMotion: active != null || _cameraVmd != null,
              isPlaying: _isPlaying,
              currentFrame: _currentFrame,
              maxFrame: _effectiveMaxFrame,
              speed: _speed,
              loopMode: _loopMode,
              hasAudio: active?.audio != null,
              isMuted: _isMuted,
              volume: _volume,
              hasPreviousTrack: _activeSequenceIndex > 0,
              hasNextTrack:
                  _activeSequenceIndex >= 0 &&
                  _activeSequenceIndex + 1 < _sequence.length,
              activeTrackName: active?.name ?? _cameraVmd?.name,
              onTogglePlay: () {
                if (active == null && _cameraVmd == null) return;
                final willPlay = !_isPlaying;
                final maxF = _effectiveMaxFrame;
                setState(() {
                  if (willPlay && maxF > 0 && _currentFrame >= maxF) {
                    _currentFrame = 0.0;
                  }
                  _isPlaying = willPlay;
                  _poseDirty = true;
                });
                _prepareActiveAudio(autoPlay: willPlay);
              },
              onStop: () {
                setState(() {
                  _isPlaying = false;
                  _currentFrame = 0.0;
                  _poseDirty = true;
                });
                _worker.resetPhysics();
                _audioPlayer?.pause();
                _seekAudioToFrame(0.0);
              },
              onStepFrame: (delta) {
                if (active == null && _cameraVmd == null) return;
                final maxF = _effectiveMaxFrame.toDouble();
                final target = (_currentFrame + delta).clamp(0.0, maxF);
                setState(() {
                  _isPlaying = false;
                  _currentFrame = target;
                  _frameClock.value = target;
                  _poseDirty = true;
                });
                _audioPlayer?.pause();
                _seekAudioToFrame(target);
              },
              onSeek: (frame) {
                setState(() {
                  _currentFrame = frame;
                  _frameClock.value = frame;
                  _poseDirty = true;
                });
                _worker.resetPhysics();
                _seekAudioToFrame(frame);
              },
              onSpeedChanged: (s) {
                setState(() => _speed = s);
                _audioPlayer?.setPlaybackRate(s);
              },
              onCycleLoopMode: () {
                const modes = MmdLoopMode.values;
                setState(() {
                  _loopMode = modes[(_loopMode.index + 1) % modes.length];
                });
              },
              onToggleMute: () {
                setState(() => _isMuted = !_isMuted);
                _audioPlayer?.setVolume(_isMuted ? 0.0 : _volume);
              },
              onVolumeChanged: (v) {
                setState(() {
                  _volume = v;
                  _isMuted = v == 0.0;
                });
                _audioPlayer?.setVolume(_isMuted ? 0.0 : _volume);
              },
              onPreviousTrack: () =>
                  _selectSequenceItem(_activeSequenceIndex - 1),
              onNextTrack: () => _selectSequenceItem(_activeSequenceIndex + 1),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyViewportCard extends StatelessWidget {
  const _EmptyViewportCard({
    required this.onUploadPmx,
    required this.onUploadVmds,
  });

  final VoidCallback onUploadPmx;
  final VoidCallback onUploadVmds;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      color: colors.surfaceContainerHigh.withValues(alpha: 0.9),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.view_in_ar, size: 48, color: colors.primary),
              const SizedBox(height: 12),
              Text('MMD Studio Viewer', style: theme.textTheme.titleLarge),
              const SizedBox(height: 6),
              Text(
                'Upload a .zip bundle (PMX + textures) or a .pmx file, plus '
                'one or more .vmd motion files to play an MMD sequence.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: onUploadPmx,
                    icon: const Icon(Icons.folder_zip),
                    label: const Text('Upload ZIP / PMX'),
                  ),
                  OutlinedButton.icon(
                    onPressed: onUploadVmds,
                    icon: const Icon(Icons.animation),
                    label: const Text('Upload VMD(s)'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
