import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart' show Intl;

/// Raised when `public/retailpulse.model.json` breaks the content contract.
class CopyFormatException implements Exception {
  const CopyFormatException(this.reason);
  final String reason;

  @override
  String toString() => 'CopyFormatException: $reason';
}

const _rtlLanguages = {'ar', 'fa', 'he', 'ur'};
final _placeholder = RegExp(r'\{([A-Za-z][A-Za-z0-9]*)\}');

Set<String> _placeholdersOf(String template) =>
    _placeholder.allMatches(template).map((m) => m.group(1)!).toSet();

/// Typed adapter for all authored UI copy. Business data never comes from here.
///
/// Language order: explicit/saved preference, then supported device locales,
/// then the catalog default. Every locale must carry the same keys and the
/// same named placeholders, so a lookup can never surface a raw key.
class CopyCatalog {
  CopyCatalog._(this.locale, this._entries);

  final String locale;
  final Map<String, String> _entries;

  TextDirection get direction => _rtlLanguages.contains(locale.split('-').first)
      ? TextDirection.rtl
      : TextDirection.ltr;

  static CopyCatalog decode(
    String source, {
    List<String> preferred = const [],
  }) {
    final Object? root;
    try {
      root = jsonDecode(source);
    } on FormatException {
      throw const CopyFormatException('not_json');
    }
    if (root is! Map<String, Object?> || root['schemaVersion'] != 1) {
      throw const CopyFormatException('schema_version');
    }
    final defaultLocale = root['defaultLocale'];
    final locales = root['locales'];
    if (defaultLocale is! String || locales is! Map<String, Object?>) {
      throw const CopyFormatException('locales');
    }
    final dictionaries = {
      for (final entry in locales.entries)
        entry.key: _dictionary(entry.key, entry.value),
    };
    final base = dictionaries[defaultLocale];
    if (base == null) throw const CopyFormatException('default_locale');
    for (final entry in dictionaries.entries) {
      _checkParity(base, entry.value, entry.key);
    }
    final chosen = _choose(preferred, dictionaries.keys, defaultLocale);
    return CopyCatalog._(chosen, dictionaries[chosen]!);
  }

  static Map<String, String> _dictionary(String locale, Object? value) {
    if (value is! Map<String, Object?>) {
      throw CopyFormatException('locale_shape:$locale');
    }
    return {
      for (final entry in value.entries)
        entry.key: switch (entry.value) {
          final String text when text.trim().isNotEmpty => text,
          _ => throw CopyFormatException('empty:$locale:${entry.key}'),
        },
    };
  }

  static void _checkParity(
    Map<String, String> base,
    Map<String, String> other,
    String locale,
  ) {
    if (base.length != other.length || !base.keys.every(other.containsKey)) {
      throw CopyFormatException('key_parity:$locale');
    }
    for (final key in base.keys) {
      final expected = _placeholdersOf(base[key]!);
      final actual = _placeholdersOf(other[key]!);
      if (expected.length != actual.length || !expected.containsAll(actual)) {
        throw CopyFormatException('placeholder_parity:$locale:$key');
      }
    }
  }

  static String _choose(
    List<String> preferred,
    Iterable<String> supported,
    String fallback,
  ) {
    for (final candidate in preferred) {
      final language = candidate.replaceAll('_', '-').split('-').first;
      for (final locale in supported) {
        if (locale == candidate || locale == language) return locale;
      }
    }
    return fallback;
  }

  /// Resolves [key] and fills named placeholders from [values].
  String text(String key, [Map<String, Object> values = const {}]) {
    final template = _entries[key];
    if (template == null) throw StateError('Copy key is not authored: $key');
    return template.replaceAllMapped(_placeholder, (match) {
      final value = values[match.group(1)];
      if (value == null) {
        throw StateError('Missing placeholder ${match.group(1)} for $key');
      }
      return value.toString();
    });
  }

  /// Locale-aware plural choice between `<key>.one` and `<key>.other`.
  String plural(String key, int count, [Map<String, Object> values = const {}]) {
    final suffix = Intl.pluralLogic(
      count,
      locale: locale,
      one: 'one',
      other: 'other',
    );
    return text('$key.$suffix', {...values, 'count': count});
  }
}
