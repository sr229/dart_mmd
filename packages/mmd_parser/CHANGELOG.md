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
