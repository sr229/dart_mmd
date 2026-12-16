# mmd_viewer

MMD Studio Viewer — a Flutter desktop/web viewer for MikuMikuDance models
(PMX) and motions (VMD), rendered with [flutter_scene](https://pub.dev/packages/flutter_scene)
and simulated with [flutter_scene_rapier](https://pub.dev/packages/flutter_scene_rapier).

## Features

- **PMX rendering** via a glTF-style converter (`lib/pmx_to_scene.dart`) that maps
  PMX materials to PBR materials, meshes to `scene` geometry, and textures to
  `Texture2D` instances, with per-submesh skinning updates streamed from a
  compute-worker frame pipeline.
- **VMD playback**: keyframed bone transforms, morph (expression) animation,
  and VMD camera tracks, with orbit-camera control when no camera track is active.
- **Rigid-body physics**: the native Rapier engine (`lib/src/mmd_physics_rapier.dart`)
  drives PMX rigid bodies and joints; a pure-Dart PBD solver
  (`lib/src/mmd_physics_pbd.dart`) is the fallback when the native shim is
  unavailable or the model has nothing dynamic to simulate.
- **Three-point lighting** (key/fill/back directional lights), a reference floor,
  and an inspector panel for texture alpha toggling and material inspection.

## Architecture

| Piece | File |
|---|---|
| App shell, playback, gestures, worker protocol | `lib/main.dart` |
| PMX → flutter_scene conversion | `lib/pmx_to_scene.dart` |
| Orbit camera (perspective, applied to `fscene.PerspectiveCamera`) | `lib/orbit_camera.dart` |
| Animation/skinning (runs in isolate worker) | `lib/mmd_animator.dart`, `lib/mmd_compute_worker.dart` |
| Physics backends (Rapier native, PBD fallback) | `lib/src/mmd_physics_*.dart` |
| Parsers (PMX/VMD/PMD) | `packages/mmd_parser` |

## Running

```sh
flutter pub get
flutter run -d windows   # or: -d linux, -d chrome
flutter test             # unit + widget tests
```

Physics on desktop uses a prebuilt native shim downloaded by the
`flutter_scene_rapier` build hook (or built from source with a Rust toolchain
when `FLUTTER_SCENE_RAPIER_BUILD_FROM_SOURCE=1`).

## Deployment

Pushes to `main` that touch `packages/mmd_viewer` or `packages/mmd_parser`
build the web release and deploy it to GitHub Pages
(`.github/workflows/deploy-pages.yml`).
