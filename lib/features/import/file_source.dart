import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Largest export the app will read, matching the service limit.
const maxExportBytes = 1024 * 1024;

class PickedExport {
  const PickedExport({required this.name, required this.bytes, required this.text});
  final String name;
  final int bytes;
  final String text;
}

class ExportFileTooLarge implements Exception {
  const ExportFileTooLarge();
}

class ExportFileNotText implements Exception {
  const ExportFileNotText();
}

/// Reads at most [limit] bytes, cancelling the stream as soon as the limit is
/// passed, then decodes strict UTF-8. Nothing beyond the bound is buffered.
Future<PickedExport> readBoundedExport(String name, Stream<List<int>> source, {int limit = maxExportBytes}) async {
  final buffer = BytesBuilder(copy: false);
  await for (final chunk in source) {
    if (buffer.length + chunk.length > limit) throw const ExportFileTooLarge();
    buffer.add(chunk);
  }
  final bytes = buffer.takeBytes();
  try {
    return PickedExport(name: name, bytes: bytes.length, text: utf8.decode(bytes));
  } on FormatException {
    throw const ExportFileNotText();
  }
}

/// Lets the owner choose an export through the platform document picker.
/// Android uses the Storage Access Framework, so no storage permission is
/// requested; the app receives only the one document the owner picks.
abstract interface class ExportFileSource {
  /// Returns null when the owner cancels the picker.
  Future<PickedExport?> pick();
}

class SystemExportFileSource implements ExportFileSource {
  const SystemExportFileSource();

  @override
  Future<PickedExport?> pick() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'CSV',
          extensions: ['csv'],
          mimeTypes: ['text/csv', 'text/comma-separated-values', 'text/plain'],
          uniformTypeIdentifiers: ['public.comma-separated-values-text'],
        ),
      ],
    );
    if (file == null) return null;
    return readBoundedExport(file.name, file.openRead());
  }
}

final exportFileSourceProvider = Provider<ExportFileSource>((ref) => const SystemExportFileSource());
