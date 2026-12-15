import '../errors.dart';
import '../reader.dart';
import '../writer.dart';
import 'header.dart';

/// One entry in a display frame: a bone or a morph reference.
sealed class DisplayFrameElement {
  const DisplayFrameElement();

  /// On-disk element type byte: 0 = bone, 1 = morph.
  int get typeByte;

  int get index;

  static DisplayFrameElement read(PmxReader reader, PmxGlobals globals) {
    final typeOffset = reader.offset;
    final type = reader.readByte();
    return switch (type) {
      0 => BoneElement(
        reader.readIndex(globals.boneIndexSize, signed: true, what: 'bone'),
      ),
      1 => MorphElement(
        reader.readIndex(globals.morphIndexSize, signed: true, what: 'morph'),
      ),
      _ => throw PmxFormatException(
        'Unknown display frame element type: $type (expected 0 or 1)',
        offset: typeOffset,
        section: 'display frames',
      ),
    };
  }

  void write(PmxWriter writer, PmxGlobals globals);
}

/// A bone entry in a display frame.
class BoneElement extends DisplayFrameElement {
  const BoneElement(this.boneIndex);

  final int boneIndex;

  @override
  int get typeByte => 0;

  @override
  int get index => boneIndex;

  @override
  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeByte(typeByte);
    writer.writeIndex(
      globals.boneIndexSize,
      boneIndex,
      signed: true,
      what: 'bone',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BoneElement && other.boneIndex == boneIndex;

  @override
  int get hashCode => Object.hash(BoneElement, boneIndex);

  @override
  String toString() => 'BoneElement($boneIndex)';
}

/// A morph entry in a display frame.
class MorphElement extends DisplayFrameElement {
  const MorphElement(this.morphIndex);

  final int morphIndex;

  @override
  int get typeByte => 1;

  @override
  int get index => morphIndex;

  @override
  void write(PmxWriter writer, PmxGlobals globals) {
    writer.writeByte(typeByte);
    writer.writeIndex(
      globals.morphIndexSize,
      morphIndex,
      signed: true,
      what: 'morph',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MorphElement && other.morphIndex == morphIndex;

  @override
  int get hashCode => Object.hash(MorphElement, morphIndex);

  @override
  String toString() => 'MorphElement($morphIndex)';
}

/// A PMX display frame (UI grouping of bones/morphs).
class PmxDisplayFrame {
  PmxDisplayFrame({
    required this.name,
    required this.englishName,
    required this.isSpecial,
    required List<DisplayFrameElement> elements,
  }) : elements = List.unmodifiable(elements);

  final String name;
  final String englishName;

  /// Raw special-frame flag byte, preserved verbatim.
  final int isSpecial;

  final List<DisplayFrameElement> elements;

  static PmxDisplayFrame read(PmxReader reader, PmxGlobals globals) {
    final encoding = globals.textEncoding;
    final name = reader.readText(encoding);
    final englishName = reader.readText(encoding);
    final isSpecial = reader.readByte();
    final count = reader.readCount('display frame elements');
    return PmxDisplayFrame(
      name: name,
      englishName: englishName,
      isSpecial: isSpecial,
      elements: [
        for (var i = 0; i < count; i++)
          DisplayFrameElement.read(reader, globals),
      ],
    );
  }

  void write(PmxWriter writer, PmxGlobals globals) {
    final encoding = globals.textEncoding;
    writer.writeText(name, encoding);
    writer.writeText(englishName, encoding);
    writer.writeByte(isSpecial);
    writer.writeInt32(elements.length);
    for (final element in elements) {
      element.write(writer, globals);
    }
  }

  @override
  bool operator ==(Object other) =>
      other is PmxDisplayFrame &&
      other.name == name &&
      other.englishName == englishName &&
      other.isSpecial == isSpecial &&
      _listEquals(other.elements, elements);

  @override
  int get hashCode => Object.hash(
    PmxDisplayFrame,
    name,
    englishName,
    isSpecial,
    Object.hashAll(elements),
  );

  @override
  String toString() =>
      'PmxDisplayFrame(name: $name, elements: ${elements.length})';
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
