import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:retailpulse/features/import/file_source.dart';

Stream<List<int>> chunks(List<List<int>> parts, {void Function()? onCancel}) {
  final controller = StreamController<List<int>>(onCancel: onCancel);
  scheduleMicrotask(() async {
    for (final part in parts) {
      if (controller.isClosed) return;
      controller.add(part);
      await Future<void>.delayed(Duration.zero);
    }
    await controller.close();
  });
  return controller.stream;
}

void main() {
  test('reads a UTF-8 export within the limit', () async {
    final picked = await readBoundedExport(
      'sales.csv',
      chunks([utf8.encode('a,b\n'), utf8.encode('café,1\n')]),
      limit: 64,
    );
    expect(picked.name, 'sales.csv');
    expect(picked.text, 'a,b\ncafé,1\n');
    expect(picked.bytes, 12);
  });

  test('stops reading as soon as the limit is exceeded', () async {
    var cancelled = false;
    final reading = readBoundedExport(
      'big.csv',
      chunks([List.filled(40, 65), List.filled(40, 65), List.filled(40, 65)], onCancel: () => cancelled = true),
      limit: 64,
    );
    await expectLater(reading, throwsA(isA<ExportFileTooLarge>()));
    expect(cancelled, isTrue);
  });

  test('refuses bytes that are not UTF-8 text', () async {
    await expectLater(
      readBoundedExport('bin.csv', chunks([[0xC3, 0x28]]), limit: 64),
      throwsA(isA<ExportFileNotText>()),
    );
  });
}
