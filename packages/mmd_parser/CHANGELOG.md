## Unreleased

- Added VMD (Vocaloid Motion Data) support: `VmdModel.parse` /
  `toBytes()` for both header versions (`0002`, legacy `file`),
  all six track types (bone, morph, camera, light, self-shadow,
  display/IK), Shift-JIS (CP932) name fields with a vendored
  Unicode.org mapping table, and verbatim interpolation-block
  preservation (byte-identical round-trips).
- Added `VmdSampler` for fractional-frame sampling: per-axis
  Bézier position easing, slerped rotation, linear morph weights,
  discrete IK/display state. Bone curve side (left/right key) is
  configurable; right is the default.
- `PmxReader`/`PmxWriter` gained `readUint32`/`writeUint32` and
  fixed-width Shift-JIS name helpers.

## 1.0.0

- Complete rewrite as a typed, immutable model (`PmxModel.parse` /
  `toBytes()`) replacing the previous callback/`Map<String, dynamic>` API.
- Full PMX 2.0 and 2.1 support, including the previously missing textures
  section, QDEF vertices, flip/impulse morphs, joint types 1–5, and
  soft bodies.
- Lossless round-trip writing; header index sizes and encoding preserved.
- Bounds-checked reader throwing `PmxFormatException` with byte offset
  and section on malformed input.
- Requires Dart ^3.14.0. Drops the `utf_convert` dependency.
