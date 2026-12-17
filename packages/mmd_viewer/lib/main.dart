import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:flutter/gestures.dart'
    show PointerScrollEvent, kMiddleMouseButton, kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_scene/scene.dart' as fscene;
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'mmd_animator.dart';
import 'mmd_bundle.dart';
import 'mmd_compute_worker.dart';
import 'orbit_camera.dart';
import 'pmx_to_scene.dart';
import 'src/actor_document.dart';
import 'src/studio_theme.dart';
import 'widgets/actor_panel.dart';
import 'widgets/camera_hud.dart';
import 'widgets/camera_panel.dart';
import 'widgets/panel_host.dart';
import 'widgets/playback_bar.dart';
import 'widgets/sequence_panel.dart';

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
      theme: buildStudioTheme(),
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
  fscene.Scene? _scene;
  fscene.PerspectiveCamera? _camera;
  Future<void>? _sceneInitFuture;
  late final OrbitCameraController _orbitController;
  Timer? _loopTimer;
  final Stopwatch _clockWatch = Stopwatch();
  int _lastTickMicros = 0;
  int _lastClockUiMicros = 0;
  bool _cameraDirty = true;
  double _lastScaleValue = 1.0;
  Offset? _lastSecondaryPanPos;
  String? _sceneError;

  /// True once the scene graph exists AND flutter_scene's engine resources
  /// (shader libraries, GPU backend) have finished loading, so the first
  /// visible frame actually renders. The studio UI stays hidden until then.
  bool _sceneReady = false;

  /// Scene document: every loaded actor plus selection state. Each actor owns
  /// its own compute worker; only the primary actor's camera track drives the
  /// viewport camera.
  final ActorDocument _actors = ActorDocument();
  final Map<String, StreamSubscription<MmdFrameResult>> _actorSubs = {};
  Uint8List? _cameraVmdBytes;
  double _accumulatedWorkerDt = 0.0;
  final Map<String, MmdFrameResult> _pendingWorkerFrames = {};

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
  StudioPanelKind? _openPanel;
  double _panelWidth = Studio.panelWidth;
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
    _sceneInitFuture = _initScene();
    _tryLoadExampleModel();
  }

  void _initAudio() {
    try {
      // Registers the media_kit (libmpv) audio backend on Windows/Linux;
      // a no-op on Android/iOS/macOS/web, which use just_audio's own
      // native plugins.
      JustAudioMediaKit.ensureInitialized();
      final player = AudioPlayer();
      _audioPlayer = player;
      _audioPositionSub = player.positionStream.listen((pos) {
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
    for (final sub in _actorSubs.values) {
      sub.cancel();
    }
    _actorSubs.clear();
    for (final actor in _actors.actors) {
      actor.worker?.dispose();
      actor.sceneResult?.detach();
    }
    _audioPositionSub?.cancel();
    _audioPlayer?.dispose();
    _frameClock.dispose();
    _perfLine.dispose();
    final scene = _scene;
    _scene = null;
    _camera = null;
    scene?.dispose();
    super.dispose();
  }

  Future<void> _initScene() async {
    try {
      // Scene() eagerly touches the Flutter GPU context and fails fast when
      // none is available (headless test runs), so keep construction inside
      // try/catch and gate SceneView on a non-null _scene.
      final scene = fscene.Scene();
      if (!mounted) {
        scene.dispose();
        return;
      }

      // Soft studio rig paired with the MMD emissive ambient floor so models
      // keep gentle 3D form without pitch-black undersides. flutter_scene
      // light intensities are unitless multipliers (default ~3.0), not lux.
      scene.directionalLight = fscene.DirectionalLight(
        direction: vm.Vector3(-0.30, -0.45, 0.84)..normalize(),
        color: vm.Vector3(1.0, 0.99, 0.98),
        intensity: 3.0,
      );
      void addFill(
        String name,
        vm.Vector3 direction,
        vm.Vector3 color,
        double intensity,
      ) {
        final node = fscene.Node(name: name);
        // The node's rotation is identity, so the local aim direction is
        // also the world-space travel direction.
        node.addComponent(
          fscene.DirectionalLightComponent.aimed(
            fscene.DirectionalLight(
              direction: direction..normalize(),
              color: color,
              intensity: intensity,
            ),
            direction,
          ),
        );
        scene.add(node);
      }

      addFill(
        'fill',
        vm.Vector3(0.45, 0.25, 0.85),
        vm.Vector3(0.88, 0.92, 1.0),
        1.2,
      );
      addFill(
        'back',
        vm.Vector3(0.0, -0.40, -0.92),
        vm.Vector3(0.95, 0.95, 1.0),
        0.9,
      );

      // Reference floor: 60x60 double-sided XZ quad at y = 0.
      final floorMat = fscene.PhysicallyBasedMaterial()
        ..baseColorFactor = vm.Vector4(0.14, 0.16, 0.19, 1.0)
        ..metallicFactor = 0.0
        ..roughnessFactor = 0.95
        ..doubleSided = true;
      scene.add(
        fscene.Node(
          name: 'reference-floor',
          mesh: fscene.Mesh(
            fscene.PlaneGeometry(width: 60.0, depth: 60.0),
            floorMat,
          ),
        ),
      );

      final camera = fscene.PerspectiveCamera(
        fovRadiansY: _fovDegrees * vm.degrees2Radians,
        fovNear: 0.05,
        fovFar: 500.0,
      );
      // flutter_scene skips frames (and logs "not ready to render") until
      // its static engine resources finish loading. Wait for them here so
      // the boot screen absorbs the cost and the studio UI only appears
      // once the viewport can draw its first frame.
      await fscene.Scene.initializeStaticResources();
      if (!mounted) {
        scene.dispose();
        return;
      }
      setState(() {
        _scene = scene;
        _camera = camera;
        _sceneReady = true;
        _sceneError = null;
      });
      _syncOrbitCamera();
    } catch (e) {
      if (mounted) {
        setState(() => _sceneError = e.toString());
      }
    }
  }

  void _syncOrbitCamera() {
    final camera = _camera;
    if (camera == null) return;
    _cameraDirty = false;
    _orbitController.applyToCamera(camera, fovDegrees: _fovDegrees);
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
      _cameraVmdBytes = bytes;
      _forEachWorker((worker) => worker.setCameraVmd(bytes));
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
      await _sceneInitFuture;
      final scene = _scene;
      if (scene == null) {
        _showMessage(
          '3D renderer unavailable: ${_sceneError ?? "not initialized"}',
          isError: true,
        );
        return;
      }
      if (!_actors.canAddActor) {
        _showMessage(
          'Actor limit reached (${_actors.maxActors} actors)',
          isError: true,
        );
        return;
      }

      final model = PmxModel.parse(bytes);
      final name = model.name.isNotEmpty ? model.name : label;
      final actor = _actors.addActor(name: name);
      if (actor == null) {
        _showMessage(
          'Actor limit reached (${_actors.maxActors} actors)',
          isError: true,
        );
        return;
      }

      final converter = PmxSceneConverter(
        resolveTexture: resolver?.resolve,
        useTextureAlpha: actor.useTextureAlpha,
      );
      final result = await converter.toFlutterScene(model, scene: scene);
      if (!mounted) {
        result.detach();
        _actors.removeActor(actor.id);
        return;
      }

      actor.model = model;
      actor.sceneResult = result;
      actor.submeshes = result.submeshes;
      actor.bounds = result.bounds;
      actor.textureStatus = resolver != null && resolver.totalRequested > 0
          ? '${resolver.resolvedCount}/${resolver.totalRequested} tex'
          : (model.textures.isNotEmpty && kIsWeb && resolver == null)
          ? '0/${model.textures.length} tex (use ZIP)'
          : null;

      final worker = MmdComputeWorker.create();
      actor.worker = worker;
      _actorSubs[actor.id] = worker.results.listen(
        (res) => _handleWorkerFrame(actor, res),
      );
      worker.setModel(
        generation: actor.generation,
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
      // Bring the new actor up to date with the current playlist and camera.
      for (final item in _sequence) {
        final motionBytes = item.bytes;
        if (motionBytes != null) {
          worker.registerMotion(item.id, motionBytes);
        }
      }
      final camBytes = _cameraVmdBytes;
      if (camBytes != null) {
        worker.setCameraVmd(camBytes);
      }
      unawaited(_initActorWorker(actor));

      setState(() => _poseDirty = true);
      _resetCameraToModel();
      _showMessage('Loaded PMX: $name');
    } catch (e) {
      _showMessage('Failed to parse PMX ($label): $e', isError: true);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _initActorWorker(Actor actor) async {
    final worker = actor.worker;
    if (worker == null) return;
    try {
      await worker.init();
      if (!mounted) return;
      actor.workerReady = true;
      setState(() => _poseDirty = true);
    } catch (_) {
      // Ignore if disposed before init completes.
    }
  }

  void _removeActor(String id) {
    final actor = _actors.actorById(id);
    if (actor == null) return;
    final name = actor.name;
    _actorSubs.remove(id)?.cancel();
    actor.worker?.dispose();
    actor.worker = null;
    actor.sceneResult?.detach();
    actor.sceneResult = null;
    _actors.removeActor(id);
    setState(() => _poseDirty = true);
    _resetCameraToModel();
    _showMessage('Removed actor: $name');
  }

  void _setActorVisible(Actor actor, bool visible) {
    _actors.setVisible(actor.id, visible);
    final scene = _scene;
    if (scene != null) {
      for (final s in actor.submeshes) {
        if (visible) {
          if (s.node.parent == null) scene.add(s.node);
        } else {
          s.node.parent?.remove(s.node);
        }
      }
    }
    setState(() => _poseDirty = true);
  }

  void _setActorPhysics(Actor actor, bool enabled) {
    _actors.setPhysicsEnabled(actor.id, enabled);
    actor.worker?.resetPhysics();
    setState(() => _poseDirty = true);
  }

  void _setActorTextureAlpha(Actor actor, bool enabled) {
    _actors.setTextureAlpha(actor.id, enabled);
    for (final s in actor.submeshes) {
      s.setUseTextureAlpha(enabled);
    }
  }

  void _setActorRole(Actor actor, ActorRole role) {
    final wasBackdrop = actor.role == ActorRole.backdrop;
    _actors.setRole(actor.id, role);
    if (role == ActorRole.backdrop && !wasBackdrop) {
      actor.worker?.resetPhysics();
    }
    setState(() => _poseDirty = true);
  }

  void _clearCameraVmd() {
    _cameraVmdBytes = null;
    _forEachWorker((worker) => worker.setCameraVmd(null));
    setState(() {
      _cameraVmd = null;
      if (!(_activeItem?.hasCamera ?? false)) {
        _setFollowVmdCamera(false);
      }
      _poseDirty = true;
    });
  }

  void _togglePanel(StudioPanelKind kind) {
    setState(() => _openPanel = _openPanel == kind ? null : kind);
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
        bytes: bytes,
      );
      if (!mounted) return false;

      // Camera-only VMDs automatically attach to the dedicated Camera VMD slot
      // so they play simultaneously with bone/morph motion VMDs.
      if (item.isCameraOnly) {
        _cameraVmdBytes = bytes;
        _forEachWorker((worker) => worker.setCameraVmd(bytes));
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

      _forEachWorker((worker) => worker.registerMotion(item.id, bytes));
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
    final bounds = _actors.framingBounds;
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
    final bounds = _actors.framingBounds;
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

    final scene = _scene;
    if (scene != null && _cameraDirty && !_followVmdCamera) {
      _syncOrbitCamera();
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

    // Apply completed worker frames, at most one per actor per tick.
    // flutter_scene uploads are plain CPU buffer writes, so this stays
    // synchronous and cheap enough for the UI thread.
    if (_pendingWorkerFrames.isNotEmpty) {
      final pending = Map<String, MmdFrameResult>.of(_pendingWorkerFrames);
      _pendingWorkerFrames.clear();
      for (final entry in pending.entries) {
        final actor = _actors.actorById(entry.key);
        if (actor != null) _applyWorkerFrame(actor, entry.value);
      }
    }

    // Dispatch a non-blocking frame evaluation to every idle actor worker.
    // The UI isolate returns immediately (< 0.05 ms per worker).
    if (_poseDirty || _isPlaying) {
      if (_activeItem == null && _cameraVmd == null) {
        _poseDirty = false;
        _resetSubmeshesToBindPose();
      } else {
        final dt = _isPlaying ? _accumulatedWorkerDt : 0.0;
        _accumulatedWorkerDt = 0.0;
        _poseDirty = false;
        // A motion VMD records the model name it was authored for in its
        // header, so the VMDs — not the editor — decide which actors a
        // track animates: route it only to actors whose PMX name matches.
        // When no actor matches (or the header is empty) every actor
        // receives the motion, keeping generic VMDs working as before.
        final active = _activeItem;
        final targeted = <String>{
          if (active != null)
            for (final a in _actors.actors)
              if (actorTargetsVmdModel(a, active.vmd.modelName)) a.id,
        };
        for (final actor in _actors.actors) {
          if (!actor.visible || !actor.workerReady) continue;
          final worker = actor.worker;
          if (worker == null || worker.isBusy) continue;
          final receivesMotion =
              targeted.isEmpty || targeted.contains(actor.id);
          worker.requestFrame(
            motionId: receivesMotion ? active?.id : null,
            frame: _currentFrame,
            deltaSeconds: dt,
            physicsEnabled: actor.physicsEnabled,
          );
        }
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

  void _resetSubmeshesToBindPose() {
    for (final actor in _actors.actors) {
      for (final s in actor.submeshes) {
        s.resetToBindPose();
      }
    }
  }

  void _forEachWorker(void Function(MmdComputeWorker worker) action) {
    for (final actor in _actors.actors) {
      final worker = actor.worker;
      if (worker != null) action(worker);
    }
  }

  void _handleWorkerFrame(Actor actor, MmdFrameResult res) {
    if (!mounted || res.modelGeneration != actor.generation) return;
    _pendingWorkerFrames[actor.id] = res;
  }

  void _applyWorkerFrame(Actor actor, MmdFrameResult res) {
    if (!mounted || res.modelGeneration != actor.generation) return;
    final submeshes = actor.submeshes;

    _perfVmdUs = res.vmdMicros;
    _perfMorphUs = res.morphMicros;
    _perfBoneUs = res.boneMicros;
    _perfPhysUs = res.physicsMicros;
    _perfSkinUs = res.skinMicros;

    _uploadStopwatch
      ..reset()
      ..start();

    final count = math.min(res.positions.length, submeshes.length);
    for (var i = 0; i < count; i++) {
      final s = submeshes[i];
      s.uploadPositions(res.positions[i]);
      if (i < res.normals.length) {
        s.uploadNormals(res.normals[i]);
      }
    }

    for (final entry in res.uvUpdates.entries) {
      final idx = entry.key;
      if (idx >= 0 && idx < submeshes.length) {
        submeshes[idx].uploadTexCoords(entry.value);
      }
    }

    final matColors = res.materialColors;
    if (matColors != null) {
      for (var i = 0; i < submeshes.length; i++) {
        final o = i * 4;
        if (o + 3 >= matColors.length) break;
        final s = submeshes[i];
        s.applyMaterialColor(
          matColors[o],
          matColors[o + 1],
          matColors[o + 2],
          matColors[o + 3],
        );
      }
    }

    // Only the primary actor's camera track drives the viewport camera.
    final cam = identical(actor, _actors.primary) ? res.camera : null;
    final camera = _camera;
    if (_followVmdCamera && cam != null && cam.length >= 10 && camera != null) {
      camera.position.setValues(cam[0], cam[1], cam[2]);
      camera.target.setValues(cam[3], cam[4], cam[5]);
      camera.up.setValues(cam[6], cam[7], cam[8]);
      camera.fovRadiansY = cam[9].clamp(
        10.0 * vm.degrees2Radians,
        120.0 * vm.degrees2Radians,
      );
    }

    _perfUploadUs = _uploadStopwatch.elapsedMicroseconds;
  }

  String _formatPerfLine(int windowMs) {
    final fps = (_perfTicks * 1000 / windowMs).toStringAsFixed(1);
    if (_actors.isEmpty) return '$fps f/s · no model';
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
        await player.setAudioSource(
          _BytesAudioSource(audio.bytes, audio.mimeType),
        );
      }
      await player.setVolume(_isMuted ? 0.0 : _volume);
      await player.setSpeed(_speed);
      final targetPos = _audioDurationForFrame(_currentFrame, audio);
      await player.seek(targetPos);
      if (autoPlay) {
        // just_audio's play() resumes from the current position.
        await player.play();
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
    _forEachWorker((worker) => worker.resetPhysics());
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
    _forEachWorker((worker) => worker.unregisterMotion(removedId));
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
    _forEachWorker((worker) => worker.resetPhysics());
    _prepareActiveAudio(autoPlay: _isPlaying);
  }

  void _clearSequence() {
    _forEachWorker((worker) => worker.clearMotions());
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

  @override
  Widget build(BuildContext context) {
    // Keep the whole studio UI hidden until the renderer is truly ready;
    // a scene-init failure falls through so the error placeholder shows.
    if (!_sceneReady && _sceneError == null) {
      return const _StudioBootScreen();
    }
    final size = MediaQuery.sizeOf(context);
    final isWide = size.width >= 880;
    final active = _activeItem;
    final openPanel = _openPanel;
    final panelInset = openPanel != null && isWide ? _panelWidth : 0.0;

    final Widget? panel = switch (openPanel) {
      StudioPanelKind.actors => ActorPanel(
        actors: _actors.actors,
        selectedId: _actors.selectedId,
        maxActors: _actors.maxActors,
        onAddModel: _pickPmxOrZipFile,
        onSelect: (id) => setState(() => _actors.select(id)),
        onRemove: _removeActor,
        onSetRole: (id, role) {
          final actor = _actors.actorById(id);
          if (actor != null) _setActorRole(actor, role);
        },
        onSetVisible: (id, visible) {
          final actor = _actors.actorById(id);
          if (actor != null) _setActorVisible(actor, visible);
        },
        onSetPhysics: (id, enabled) {
          final actor = _actors.actorById(id);
          if (actor != null) _setActorPhysics(actor, enabled);
        },
        onSetTextureAlpha: (id, enabled) {
          final actor = _actors.actorById(id);
          if (actor != null) _setActorTextureAlpha(actor, enabled);
        },
      ),
      StudioPanelKind.sequence => SequencePanel(
        sequence: _sequence,
        activeSequenceIndex: _activeSequenceIndex,
        onAddVmds: _pickVmdFiles,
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
      ),
      StudioPanelKind.camera => CameraPanel(
        cameraVmd: _cameraVmd,
        fovDegrees: _fovDegrees,
        orbitDistance: _orbitController.distance,
        onUploadCameraVmd: _pickCameraVmdFile,
        onClearCameraVmd: _clearCameraVmd,
        onResetCamera: _resetCameraToModel,
        onFovChanged: (deg) {
          setState(() {
            _fovDegrees = deg;
            _cameraDirty = true;
          });
        },
      ),
      null => null,
    };

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          // --- Viewport layer: the 3D scene fills the window. ---
          if (_scene != null && _camera != null)
            Listener(
              onPointerSignal: (event) {
                if (_followVmdCamera) return;
                if (event is PointerScrollEvent) {
                  _orbitController.dollyBy(-event.scrollDelta.dy * 0.015);
                  _cameraDirty = true;
                }
              },
              onPointerDown: (event) {
                if (_followVmdCamera) return;
                final isPanButton =
                    (event.buttons &
                        (kSecondaryMouseButton | kMiddleMouseButton)) !=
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
              onPointerCancel: (_) => _lastSecondaryPanPos = null,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onScaleStart: (_) => _lastScaleValue = 1.0,
                onScaleUpdate: (details) {
                  if (_followVmdCamera) return;
                  if (_lastSecondaryPanPos != null) return;
                  if (details.pointerCount >= 2) {
                    final scaleDelta = details.scale - _lastScaleValue;
                    _lastScaleValue = details.scale;
                    if (scaleDelta.abs() > 1e-4) {
                      _orbitController.dollyBy(scaleDelta * 8.0);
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
                child: ColoredBox(
                  // The scene clears to transparent; this dark backdrop
                  // replaces the old Filament background color (#14171C).
                  color: const Color(0xFF14171C),
                  child: fscene.SceneView(_scene!, camera: _camera),
                ),
              ),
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
          if (_actors.isEmpty && !_isLoading)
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
          if (_isLoading) const Center(child: CircularProgressIndicator()),

          // --- Floating chrome layer: toolbar, rail, panels, transport. ---
          Positioned.fill(
            child: SafeArea(
              child: Stack(
                children: [
                  if (openPanel != null && !isWide)
                    Positioned.fill(
                      child: GestureDetector(
                        onTap: () => setState(() => _openPanel = null),
                        child: const ColoredBox(color: Colors.black54),
                      ),
                    ),
                  if (openPanel != null)
                    Positioned(
                      top: 0,
                      right: 0,
                      bottom: 0,
                      child: StudioPanelHost(
                        kind: openPanel,
                        width: isWide ? _panelWidth : size.width - 16,
                        onWidthChanged: isWide
                            ? (w) => setState(
                                () => _panelWidth = w.clamp(
                                  Studio.minPanelWidth,
                                  Studio.maxPanelWidth,
                                ),
                              )
                            : (_) {},
                        onClose: () => setState(() => _openPanel = null),
                        child: panel!,
                      ),
                    ),
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    top: isWide ? 8 : 56,
                    right: panelInset + 8,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.max(240.0, size.width - 24 - panelInset),
                      ),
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
                  Positioned(
                    left: 8,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: StudioRail(
                        activeKind: openPanel,
                        onToggle: _togglePanel,
                      ),
                    ),
                  ),
                  Positioned(
                    top: 8,
                    left: 8,
                    child: StudioToolbar(
                      actorCount: _actors.length,
                      actorCap: _actors.maxActors,
                      onPickAny: _pickAnyMmdFiles,
                      onPickModel: _pickPmxOrZipFile,
                      onPickVmd: _pickVmdFiles,
                      onPickCameraVmd: _pickCameraVmdFile,
                    ),
                  ),
                  // Only the transport bar follows the frame counter.
                  // Rebuilding the whole page every tick is what held
                  // playback near 20 FPS in debug.
                  Positioned(
                    left: 8,
                    right: panelInset + 8,
                    bottom: 8,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 980),
                        child: ValueListenableBuilder<double>(
                          valueListenable: _frameClock,
                          builder: (context, _, __) => PlaybackBar(
                            hasMotion: active != null || _cameraVmd != null,
                            isPlaying: _isPlaying,
                            frameClock: _frameClock,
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
                                if (willPlay &&
                                    maxF > 0 &&
                                    _currentFrame >= maxF) {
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
                              _forEachWorker((worker) => worker.resetPhysics());
                              _audioPlayer?.pause();
                              _seekAudioToFrame(0.0);
                            },
                            onStepFrame: (delta) {
                              if (active == null && _cameraVmd == null) return;
                              final maxF = _effectiveMaxFrame.toDouble();
                              final target = (_currentFrame + delta).clamp(
                                0.0,
                                maxF,
                              );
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
                              _forEachWorker((worker) => worker.resetPhysics());
                              _seekAudioToFrame(frame);
                            },
                            onSpeedChanged: (s) {
                              setState(() => _speed = s);
                              _audioPlayer?.setSpeed(s);
                            },
                            onCycleLoopMode: () {
                              const modes = MmdLoopMode.values;
                              setState(() {
                                _loopMode =
                                    modes[(_loopMode.index + 1) % modes.length];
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
                            onNextTrack: () =>
                                _selectSequenceItem(_activeSequenceIndex + 1),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// In-memory audio track served through just_audio's streaming proxy so
/// playback and seeking work on every backend (including the media_kit
/// desktop plugin) without touching the file system. Supports byte-range
/// requests so the player can seek inside the track.
class _BytesAudioSource extends StreamAudioSource {
  // ignore: experimental_member_use
  _BytesAudioSource(this._bytes, this._mimeType);

  final Uint8List _bytes;
  final String? _mimeType;

  @override
  // ignore: experimental_member_use
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final from = start ?? 0;
    final to = end ?? _bytes.length;
    // ignore: experimental_member_use
    return StreamAudioResponse(
      sourceLength: _bytes.length,
      contentLength: to - from,
      offset: from,
      stream: Stream.value(_bytes.sublist(from, to)),
      contentType: _mimeType ?? 'application/octet-stream',
    );
  }
}

/// Full-screen boot state shown until flutter_scene's engine resources are
/// ready, so the studio UI only appears once the viewport can render.
class _StudioBootScreen extends StatelessWidget {
  const _StudioBootScreen();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: Studio.background,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: Studio.accent,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'MMD Studio Viewer',
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onSurface,
                letterSpacing: 0.4,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Preparing 3D stage…',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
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
