import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:retailpulse/core/copy.dart';

String catalog({
  Map<String, Map<String, String>>? locales,
  int schemaVersion = 1,
  String defaultLocale = 'en',
}) {
  return jsonEncode({
    'schemaVersion': schemaVersion,
    'app': 'retailpulse',
    'defaultLocale': defaultLocale,
    'locales':
        locales ??
        {
          'en': {
            'greeting': 'Hello {name}',
            'rows.one': '{count} record',
            'rows.other': '{count} records',
          },
          'ar': {
            'greeting': 'مرحبا {name}',
            'rows.one': 'سجل {count}',
            'rows.other': '{count} سجلات',
          },
        },
  });
}

void main() {
  test('resolves the preferred supported locale and interpolates names', () {
    final copy = CopyCatalog.decode(catalog(), preferred: ['fr-CA', 'ar-EG']);
    expect(copy.locale, 'ar');
    expect(copy.direction, TextDirection.rtl);
    expect(copy.text('greeting', {'name': 'Sam'}), 'مرحبا Sam');
  });

  test('falls back to the default locale for unsupported preferences', () {
    final copy = CopyCatalog.decode(catalog(), preferred: ['de']);
    expect(copy.locale, 'en');
    expect(copy.direction, TextDirection.ltr);
    expect(copy.plural('rows', 1), '1 record');
    expect(copy.plural('rows', 3), '3 records');
  });

  test('never renders a raw key or a missing placeholder', () {
    final copy = CopyCatalog.decode(catalog());
    expect(() => copy.text('absent.key'), throwsStateError);
    expect(() => copy.text('greeting'), throwsStateError);
  });

  test('rejects catalogs that break the content contract', () {
    final broken = <String, String>{
      'schema version': catalog(schemaVersion: 2),
      'default locale missing': catalog(defaultLocale: 'pt'),
      'locale parity': catalog(
        locales: {
          'en': {'a': 'A', 'b': 'B'},
          'es': {'a': 'A'},
        },
      ),
      'placeholder parity': catalog(
        locales: {
          'en': {'a': 'Hi {name}'},
          'es': {'a': 'Hola {nombre}'},
        },
      ),
      'empty value': catalog(
        locales: {
          'en': {'a': ' '},
        },
      ),
      'not json': '{',
    };
    for (final entry in broken.entries) {
      expect(
        () => CopyCatalog.decode(entry.value),
        throwsA(isA<CopyFormatException>()),
        reason: entry.key,
      );
    }
  });
}
