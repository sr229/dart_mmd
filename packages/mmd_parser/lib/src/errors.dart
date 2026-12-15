/// Thrown when PMX bytes are structurally invalid.
class PmxFormatException implements Exception {
  PmxFormatException(this.message, {this.offset, this.section});

  final String message;

  /// Byte offset in the input where parsing failed, if known.
  final int? offset;

  /// PMX section being parsed when the failure occurred, if known.
  final String? section;

  @override
  String toString() {
    final where = [
      if (section != null) 'section: $section',
      if (offset != null) 'offset: $offset',
    ].join(', ');
    return where.isEmpty
        ? 'PmxFormatException: $message'
        : 'PmxFormatException: $message ($where)';
  }
}
