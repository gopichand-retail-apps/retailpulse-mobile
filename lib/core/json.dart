/// Raised when a service response does not match its contract. The field
/// path helps diagnosis; response values are never included.
class MalformedResponse implements Exception {
  const MalformedResponse(this.field);
  final String field;

  @override
  String toString() => 'MalformedResponse($field)';
}

/// Strict readers for decoded JSON. Each accessor validates type and shape.
extension type JsonMap(Map<String, Object?> raw) {
  static JsonMap of(Object? value, String field) {
    if (value is Map<String, Object?>) return JsonMap(value);
    throw MalformedResponse(field);
  }

  String string(String key) => switch (raw[key]) {
    final String value when value.isNotEmpty => value,
    _ => throw MalformedResponse(key),
  };

  String? optionalString(String key) => switch (raw[key]) {
    null => null,
    final String value => value,
    _ => throw MalformedResponse(key),
  };

  int integer(String key) => switch (raw[key]) {
    final int value => value,
    _ => throw MalformedResponse(key),
  };

  int? optionalInteger(String key) => switch (raw[key]) {
    null => null,
    final int value => value,
    _ => throw MalformedResponse(key),
  };

  bool boolean(String key) => switch (raw[key]) {
    final bool value => value,
    _ => throw MalformedResponse(key),
  };

  JsonMap object(String key) => JsonMap.of(raw[key], key);

  List<T> list<T>(String key, T Function(JsonMap item) read) => switch (raw[key]) {
    final List<Object?> items => [for (final item in items) read(JsonMap.of(item, key))],
    _ => throw MalformedResponse(key),
  };

  DateTime instant(String key) {
    final parsed = DateTime.tryParse(string(key));
    if (parsed == null || !parsed.isUtc) throw MalformedResponse(key);
    return parsed;
  }

  String localDate(String key) {
    final value = string(key);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw MalformedResponse(key);
    }
    return value;
  }
}
