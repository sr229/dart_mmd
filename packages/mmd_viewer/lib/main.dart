import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'mmd_animator.dart';
import 'mmd_bundle.dart';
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

  Scene? _scene;
  late final Node _cameraNode;
  late final PerspectiveProjection _projection;
  late final CameraComponent _cameraComponent;
  late final OrbitCameraController _orbitController;
  late final Node _vmdCameraNode;
  late final PerspectiveProjection _vmdProjection;
  late final CameraComponent _vmdCameraComponent;
  String? _sceneError;

  Node? _modelNode;
  PmxModel? _pmxModel;
  String? _textureStatus;
  List<MeshGeometry> _geometries = const [];
  vm.Aabb3? _modelBounds;
  MmdSkinningEvaluator? _skinningEvaluator;

  final List<MmdSequenceItem> _sequence = [];
  int _activeSequenceIndex = -1;
  int _nextSequenceId = 0;

  bool _isPlaying = false;
  double _currentFrame = 0.0;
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

  MmdSequenceItem? get _activeItem =>
      (_activeSequenceIndex >= 0 && _activeSequenceIndex < _sequence.length)
      ? _sequence[_activeSequenceIndex]
      : null;

  @override
  void initState() {
    super.initState();
    _initAudio();
    _initScene();
    _tryLoadExampleModel();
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
    _audioPositionSub?.cancel();
    _audioPlayer?.dispose();
    super.dispose();
  }

  void _initScene() {
    _projection = PerspectiveProjection(
      fovRadiansY: _fovDegrees * vm.degrees2Radians,
      near: 0.05,
      far: 500.0,
    );
    _cameraComponent = CameraComponent(
      projection: _projection,
      activateOnMount: true,
    );
    _orbitController = OrbitCameraController(
      target: vm.Vector3(0.0, 10.0, 0.0),
      distance: 28.0,
      azimuth: 0.0,
      polar: 0.15,
      minDistance: 0.5,
      maxDistance: 250.0,
    );
    _vmdProjection = PerspectiveProjection(
      fovRadiansY: _fovDegrees * vm.degrees2Radians,
      near: 0.05,
      far: 500.0,
    );
    _vmdCameraComponent = CameraComponent(
      projection: _vmdProjection,
      activateOnMount: false,
    );

    try {
      final scene = Scene();
      _cameraNode = Node(name: 'main_camera')
        ..addComponent(_cameraComponent)
        ..addComponent(_orbitController);
      _vmdCameraNode = Node(name: 'vmd_camera')
        ..addComponent(_vmdCameraComponent);
      scene.root.add(_cameraNode);
      scene.root.add(_vmdCameraNode);

      // Key + fill directional lights so PBR materials are clearly lit.
      final keyLight = Node(name: 'key_light')
        ..lookAtFrom(vm.Vector3(10.0, 20.0, 15.0), vm.Vector3.zero())
        ..addComponent(
          DirectionalLightComponent(
            DirectionalLight(
              color: vm.Vector3(1.0, 1.0, 1.0),
              intensity: 2.2,
            ),
          ),
        );
      final fillLight = Node(name: 'fill_light')
        ..lookAtFrom(vm.Vector3(-12.0, 8.0, -10.0), vm.Vector3.zero())
        ..addComponent(
          DirectionalLightComponent(
            DirectionalLight(
              color: vm.Vector3(0.7, 0.85, 1.0),
              intensity: 0.9,
            ),
          ),
        );
      scene.root.add(keyLight);
      scene.root.add(fillLight);
      _scene = scene;
    } catch (e) {
      _cameraNode = Node(name: 'main_camera');
      _vmdCameraNode = Node(name: 'vmd_camera');
      _sceneError = e.toString();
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
      _showMessage('Load a VMD motion first to attach ${file.name}', isError: true);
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
        _showMessage(
          'No .pmx or .vmd files found in $label',
          isError: true,
        );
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
      final model = PmxModel.parse(bytes);
      final converter = PmxSceneConverter(
        resolveTexture: resolver?.resolve,
      );
      final result = await converter.toPrimitives(model);
      if (!mounted) return;

      if (_modelNode != null) {
        _scene?.root.remove(_modelNode!);
      }
      _modelNode = result.node;
      _scene?.root.add(result.node);

      final texStatus = resolver != null && resolver.totalRequested > 0
          ? '${resolver.resolvedCount}/${resolver.totalRequested} tex'
          : (model.textures.isNotEmpty && kIsWeb && resolver == null)
          ? '0/${model.textures.length} tex (use ZIP)'
          : null;

      setState(() {
        _pmxModel = model;
        _textureStatus = texStatus;
        _geometries = result.geometries;
        _modelBounds = result.bounds;
        _skinningEvaluator = MmdSkinningEvaluator(model);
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
    if (_scene == null) return;
    if (enabled) {
      _vmdCameraComponent.makeActive();
    } else {
      _cameraComponent.makeActive();
    }
  }

  void _resetCameraToModel() {
    setState(() => _setFollowVmdCamera(false));
    final bounds = _modelBounds;
    if (bounds != null) {
      _orbitController.frame(bounds, margin: 1.4);
    } else {
      _orbitController.target = vm.Vector3(0.0, 10.0, 0.0);
    }
  }

  void _applyCameraPreset(CameraPreset preset) {
    setState(() => _setFollowVmdCamera(false));
    final bounds = _modelBounds;
    if (bounds != null) {
      _orbitController.frame(bounds, margin: 1.4);
    }
    final (targetAzimuth, targetPolar) = switch (preset) {
      CameraPreset.front => (0.0, 0.12),
      CameraPreset.back => (math.pi, 0.12),
      CameraPreset.left => (-math.pi / 2, 0.12),
      CameraPreset.right => (math.pi / 2, 0.12),
      CameraPreset.top => (0.0, math.pi / 2 - 0.05),
    };
    // Reset relative to current orbit angles by applying delta.
    _orbitController.orbitBy(targetAzimuth, targetPolar);
  }

  void _onSceneTick(Duration elapsed, double deltaSeconds) {
    if (_autoOrbit && !_followVmdCamera) {
      _orbitController.orbitBy(deltaSeconds * 0.6, 0.0);
    }

    final item = _activeItem;
    if (item != null && _isPlaying) {
      var nextFrame = _currentFrame + deltaSeconds * kMmdFps * _speed;

      // Keep motion synced to the audio clock when an audio track is playing.
      final audio = item.audio;
      final audioPos = _lastAudioPosition;
      if (audio != null && audioPos != null) {
        final audioFrame =
            ((audioPos.inMilliseconds - audio.offsetMs) / 1000.0) * kMmdFps;
        if (audioFrame >= 0 && (audioFrame - nextFrame).abs() > 5.0) {
          nextFrame = audioFrame;
        }
      }

      if (item.maxFrame <= 0) {
        _advanceAfterTrackEnd();
      } else if (nextFrame >= item.maxFrame) {
        _advanceAfterTrackEnd(overflow: nextFrame - item.maxFrame);
      } else {
        setState(() {
          _currentFrame = nextFrame;
          _poseDirty = true;
        });
      }
    }

    if (_poseDirty) {
      _poseDirty = false;
      _applyCurrentFramePose();
    }
  }

  void _advanceAfterTrackEnd({double overflow = 0.0}) {
    switch (_loopMode) {
      case MmdLoopMode.single:
        final maxF = _activeItem?.maxFrame ?? 0;
        final target = maxF > 0 ? (overflow % maxF) : 0.0;
        setState(() {
          _currentFrame = target;
          _poseDirty = true;
        });
        _seekAudioToFrame(target);
      case MmdLoopMode.sequence:
        if (_sequence.isEmpty) return;
        final nextIdx = (_activeSequenceIndex + 1) % _sequence.length;
        setState(() {
          _activeSequenceIndex = nextIdx;
          _currentFrame = 0.0;
          _setFollowVmdCamera(_sequence[nextIdx].hasCamera);
          _poseDirty = true;
        });
        _prepareActiveAudio(autoPlay: true);
      case MmdLoopMode.off:
        if (_activeSequenceIndex + 1 < _sequence.length) {
          setState(() {
            _activeSequenceIndex++;
            _currentFrame = 0.0;
            _setFollowVmdCamera(_sequence[_activeSequenceIndex].hasCamera);
            _poseDirty = true;
          });
          _prepareActiveAudio(autoPlay: true);
        } else {
          setState(() {
            _isPlaying = false;
            _currentFrame = (_activeItem?.maxFrame ?? 0).toDouble();
            _poseDirty = true;
          });
          _audioPlayer?.pause();
        }
    }
  }

  void _applyCurrentFramePose() {
    final item = _activeItem;
    final evaluator = _skinningEvaluator;
    if (item == null) {
      evaluator?.resetToBindPose(_geometries);
      return;
    }

    final sample = item.sampler.sample(_currentFrame);
    if (evaluator != null && _geometries.isNotEmpty) {
      evaluator.applySample(sample, _geometries);
    }

    if (_followVmdCamera && sample.camera != null) {
      final cam = vmdCameraTransform(sample.camera!);
      _vmdCameraNode.lookAtFrom(cam.eye, cam.target, up: cam.up);
      _vmdProjection.fovRadiansY = cam.fovRadians;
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
    try {
      await player.seek(_audioDurationForFrame(frame, audio));
    } catch (_) {}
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
    _prepareActiveAudio(autoPlay: _isPlaying);
  }

  void _clearSequence() {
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
    final isWide = MediaQuery.sizeOf(context).width >= 880;
    final active = _activeItem;

    final inspector = InspectorPanel(
      pmxModel: _pmxModel,
      textureStatus: _textureStatus,
      sequence: _sequence,
      activeSequenceIndex: _activeSequenceIndex,
      fovDegrees: _fovDegrees,
      orbitDistance: _orbitController.distance,
      onUploadPmx: _pickPmxOrZipFile,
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
      onFovChanged: (deg) {
        setState(() {
          _fovDegrees = deg;
          _projection.fovRadiansY = deg * vm.degrees2Radians;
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
                      if (_scene != null)
                        CameraControls(
                          controller: _orbitController,
                          enabled: !_followVmdCamera,
                          child: SceneView(
                            _scene!,
                            onTick: _onSceneTick,
                          ),
                        )
                      else
                        Container(
                          color: Theme.of(context).colorScheme.surface,
                          alignment: Alignment.bottomCenter,
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            _sceneError ?? '3D viewport unavailable',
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
                            hasVmdCamera: active?.hasCamera ?? false,
                            onSelectPreset: _applyCameraPreset,
                            onResetCamera: _resetCameraToModel,
                            onZoomIn: () => _orbitController.dollyBy(1.5),
                            onZoomOut: () => _orbitController.dollyBy(-1.5),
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
                      if (_isLoading)
                        const Center(child: CircularProgressIndicator()),
                    ],
                  ),
                ),
                if (isWide && _showInspector) inspector,
              ],
            ),
          ),
          PlaybackBar(
            hasMotion: active != null,
            isPlaying: _isPlaying,
            currentFrame: _currentFrame,
            maxFrame: active?.maxFrame ?? 0,
            speed: _speed,
            loopMode: _loopMode,
            hasAudio: active?.audio != null,
            isMuted: _isMuted,
            volume: _volume,
            hasPreviousTrack: _activeSequenceIndex > 0,
            hasNextTrack:
                _activeSequenceIndex >= 0 &&
                _activeSequenceIndex + 1 < _sequence.length,
            activeTrackName: active?.name,
            onTogglePlay: () {
              if (active == null) return;
              final willPlay = !_isPlaying;
              setState(() {
                if (willPlay &&
                    active.maxFrame > 0 &&
                    _currentFrame >= active.maxFrame) {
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
              _audioPlayer?.pause();
              _seekAudioToFrame(0.0);
            },
            onStepFrame: (delta) {
              if (active == null) return;
              final maxF = active.maxFrame.toDouble();
              final target = (_currentFrame + delta).clamp(0.0, maxF);
              setState(() {
                _isPlaying = false;
                _currentFrame = target;
                _poseDirty = true;
              });
              _audioPlayer?.pause();
              _seekAudioToFrame(target);
            },
            onSeek: (frame) {
              setState(() {
                _currentFrame = frame;
                _poseDirty = true;
              });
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
