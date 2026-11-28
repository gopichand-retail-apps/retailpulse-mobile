import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/api_client.dart';
import '../../core/copy.dart';
import '../../core/local_date.dart';
import '../../core/money.dart';
import '../../shared/ui.dart';
import '../report/report_state.dart';
import '../session/scope.dart';
import 'file_source.dart';
import 'import_repository.dart';

/// Owner import: choose source, location and file; review the preview; then
/// confirm. Nothing is stored until confirmation. Pops with the filter that
/// shows the imported coverage.
class ImportPage extends ConsumerStatefulWidget {
  const ImportPage({super.key, required this.scope});

  final Scope scope;

  @override
  ConsumerState<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends ConsumerState<ImportPage> {
  late String? _sourceId = widget.scope.sources.firstOrNull?.id;
  late String? _locationId = widget.scope.locations.firstOrNull?.location.id;
  bool _includesReturns = false;
  bool _completeCoverage = false;
  String _coverageFrom = '';
  String _coverageThrough = '';
  bool _picking = false;
  bool _committing = false;
  Completer<void>? _previewRequest;
  bool _unknownOutcome = false;
  PickedExport? _file;
  ImportPreview? _preview;
  ImportReceipt? _receipt;
  String? _problem;

  bool get _locked => _committing || _unknownOutcome || _receipt != null;
  bool get _busy => _picking || _committing || _previewRequest != null;

  @override
  void dispose() {
    _previewRequest?.complete();
    super.dispose();
  }

  String _importProblem(CopyCatalog copy, Object error) => switch (error) {
    ExportFileTooLarge() ||
    ServiceRejected(code: 'EXPORT_TOO_LARGE' || 'BODY_TOO_LARGE') => copy.text('import.tooLarge'),
    ExportFileNotText() => copy.text('import.notText'),
    ServiceRejected(code: 'EXPORT_HEADER_INVALID') => copy.text('import.headerInvalid'),
    ServiceRejected(code: 'EXPORT_MALFORMED') => copy.text('import.malformed'),
    ServiceRejected(code: 'COVERAGE_REQUIRED') => copy.text('import.coverageRequired'),
    ServiceRejected(code: 'COVERAGE_INVALID') => copy.text('import.rangeInvalid'),
    ServiceRejected(code: 'IMPORT_DECLARATION_CONFLICT') => copy.text('import.declarationConflict'),
    ServiceRejected(code: 'PREVIEW_STALE') => copy.text('import.stale'),
    ServiceRejected(code: 'PREVIEW_EXPIRED') => copy.text('import.expired'),
    _ => failureText(copy, error),
  };

  void _changeInput(VoidCallback change) {
    if (_locked) return;
    setState(() {
      _previewRequest?.complete();
      _previewRequest = null;
      _preview = null;
      _problem = null;
      change();
    });
  }

  Future<void> _choose() async {
    if (_locked || _picking) return;
    setState(() => _picking = true);
    try {
      final picked = await ref.read(exportFileSourceProvider).pick();
      if (picked != null && mounted) _changeInput(() => _file = picked);
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _problem = _importProblem(ref.read(copyProvider), error));
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _previewFile() async {
    final sourceId = _sourceId;
    final locationId = _locationId;
    final file = _file;
    if (_busy || _locked || sourceId == null || locationId == null || file == null) {
      return;
    }
    final from = _coverageFrom.trim();
    final through = _coverageThrough.trim();
    final explicitRange = from.isNotEmpty || through.isNotEmpty || _completeCoverage;
    final copy = ref.read(copyProvider);
    if (explicitRange && (tryParseLocalDate(from) == null || tryParseLocalDate(through) == null)) {
      setState(() => _problem = copy.text('import.rangeInvalid'));
      return;
    }
    final end = explicitRange ? addLocalDays(through, 1) : null;
    if (end != null && (end.length != 10 || from.compareTo(through) > 0 || localDaysBetween(from, end) > 92)) {
      setState(() => _problem = copy.text('import.rangeInvalid'));
      return;
    }

    final request = Completer<void>();
    setState(() {
      _preview = null;
      _problem = null;
      _previewRequest = request;
    });
    try {
      final preview = await ref
          .read(importRepositoryProvider)
          .preview(
            sourceId: sourceId,
            locationId: locationId,
            csv: file.text,
            includesReturns: _includesReturns,
            completeCoverage: _completeCoverage,
            coverageFrom: explicitRange ? from : null,
            coverageToExclusive: end,
            abort: request.future,
          );
      if (mounted && identical(_previewRequest, request)) {
        setState(() => _preview = preview);
      }
    } on Exception catch (error) {
      if (mounted && identical(_previewRequest, request)) {
        setState(() => _problem = _importProblem(copy, error));
      }
    } finally {
      if (mounted && identical(_previewRequest, request)) {
        setState(() => _previewRequest = null);
      }
    }
  }

  Future<void> _commit() async {
    final preview = _preview;
    if (_busy || _receipt != null || preview == null) return;
    setState(() {
      _committing = true;
      _problem = null;
    });
    try {
      final receipt = await ref.read(importRepositoryProvider).commit(preview);
      if (mounted) {
        setState(() {
          _receipt = receipt;
          _unknownOutcome = false;
        });
      }
    } on ApiFailure catch (error) {
      if (!mounted) return;
      setState(() {
        switch (error) {
          case ServiceRejected(code: 'PREVIEW_STALE' || 'PREVIEW_EXPIRED' || 'IMPORT_DECLARATION_CONFLICT'):
            _preview = null;
            _unknownOutcome = false;
          case ServiceTimedOut() || ServiceUnreachable() || ResponseMalformed():
            _unknownOutcome = true;
            return;
          default:
            break;
        }
        _problem = _importProblem(ref.read(copyProvider), error);
      });
    } finally {
      if (mounted) setState(() => _committing = false);
    }
  }

  void _viewReport() {
    final committed = _receipt!.confirmation;
    Navigator.of(context).pop(
      ReportFilter(
        locationId: committed.locationId,
        fromLocal: committed.coverageFrom,
        toLocalExclusive: committed.coverageToExclusive,
      ),
    );
  }

  Widget _dateField(String label, ValueChanged<String> onChanged) => TextField(
    enabled: !_locked,
    keyboardType: TextInputType.datetime,
    decoration: InputDecoration(labelText: label, hintText: 'YYYY-MM-DD'),
    onChanged: onChanged,
  );

  @override
  Widget build(BuildContext context) {
    final copy = ref.watch(copyProvider);
    final ready = _sourceId != null && _locationId != null && _file != null && !_busy;
    return Scaffold(
      appBar: AppBar(title: Text(copy.text('import.title'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(Space.l),
          children: [
            Text(copy.text('import.intro')),
            const SizedBox(height: Space.l),
            DropdownButtonFormField<String>(
              initialValue: _sourceId,
              decoration: InputDecoration(labelText: copy.text('import.source')),
              items: [
                for (final source in widget.scope.sources) DropdownMenuItem(value: source.id, child: Text(source.name)),
              ],
              onChanged: _locked ? null : (value) => _changeInput(() => _sourceId = value),
            ),
            const SizedBox(height: Space.m),
            DropdownButtonFormField<String>(
              initialValue: _locationId,
              decoration: InputDecoration(labelText: copy.text('import.location')),
              items: [
                for (final entry in widget.scope.locations)
                  DropdownMenuItem(value: entry.location.id, child: Text(entry.location.name)),
              ],
              onChanged: _locked ? null : (value) => _changeInput(() => _locationId = value),
            ),
            const SizedBox(height: Space.m),
            _dateField(copy.text('filter.from'), (value) => _changeInput(() => _coverageFrom = value)),
            const SizedBox(height: Space.m),
            _dateField(copy.text('filter.through'), (value) => _changeInput(() => _coverageThrough = value)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(copy.text('import.complete')),
              subtitle: Text(copy.text('import.completeHelp')),
              value: _completeCoverage,
              onChanged: _locked ? null : (value) => _changeInput(() => _completeCoverage = value),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(copy.text('import.returns')),
              value: _includesReturns,
              onChanged: _locked ? null : (value) => _changeInput(() => _includesReturns = value),
            ),
            const SizedBox(height: Space.s),
            Text(
              _file == null
                  ? copy.text('import.noFile')
                  : copy.text('import.chosen', {'name': _file!.name, 'size': _file!.bytes}),
            ),
            const SizedBox(height: Space.s),
            Wrap(
              spacing: Space.m,
              runSpacing: Space.s,
              children: [
                OutlinedButton(
                  onPressed: _picking || _locked ? null : _choose,
                  child: Text(copy.text('import.choose')),
                ),
                FilledButton(
                  onPressed: ready && !_locked ? _previewFile : null,
                  child: Text(copy.text('import.preview')),
                ),
              ],
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(top: Space.l),
                child: LinearProgressIndicator(),
              ),
            if (_problem != null) _Problem(text: _problem!),
            if (_preview != null) ...[
              const SizedBox(height: Space.xl),
              _PreviewCard(preview: _preview!, scope: widget.scope, fileName: _file!.name),
            ],
            if (_unknownOutcome) ...[
              const SizedBox(height: Space.l),
              Semantics(liveRegion: true, child: Text(copy.text('import.unknownOutcome'))),
            ],
            if (_preview != null && _receipt == null) ...[
              const SizedBox(height: Space.l),
              FilledButton(
                onPressed: _busy ? null : _commit,
                child: Text(copy.text(_unknownOutcome ? 'import.checkAgain' : 'import.confirm')),
              ),
            ],
            if (_receipt != null) ...[
              const SizedBox(height: Space.xl),
              _ReceiptCard(receipt: _receipt!),
              const SizedBox(height: Space.l),
              FilledButton(onPressed: _viewReport, child: Text(copy.text('import.viewReport'))),
            ],
          ],
        ),
      ),
    );
  }
}

class _Problem extends StatelessWidget {
  const _Problem({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Space.l),
    child: Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, color: context.tokens.error),
          const SizedBox(width: Space.s),
          Expanded(child: Text(text)),
        ],
      ),
    ),
  );
}

class _PreviewCard extends ConsumerWidget {
  const _PreviewCard({required this.preview, required this.scope, required this.fileName});

  final ImportPreview preview;
  final Scope scope;
  final String fileName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copy = ref.watch(copyProvider);
    final reviewed = preview.confirmation;
    final location = scope.locations.firstWhere((entry) => entry.location.id == reviewed.locationId).location;
    final source = scope.sources.firstWhere((entry) => entry.id == reviewed.sourceId);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Space.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(copy.text('import.previewTitle'), style: Theme.of(context).textTheme.titleLarge),
            ),
            const SizedBox(height: Space.s),
            Text(
              copy.text('import.coverage', {
                'from': reviewed.coverageFrom,
                'through': throughDate(reviewed.coverageToExclusive),
                'location': location.name,
              }),
            ),
            Text(copy.text('import.reviewFile', {'source': source.name, 'file': fileName})),
            Text(copy.text(reviewed.completeCoverage ? 'import.reviewComplete' : 'import.reviewObserved')),
            Text(copy.text(reviewed.includesReturns ? 'import.reviewReturns' : 'import.reviewNoReturns')),
            Text(
              copy.text('import.counts', {
                'accepted': preview.accepted,
                'corrections': preview.corrections,
                'duplicates': preview.duplicates,
                'rejected': preview.rejected,
              }),
            ),
            if (preview.alreadyImported) Text(copy.text('import.alreadyImported')),
            for (final total in preview.totals)
              Text(
                copy.plural('import.total', total.lines, {
                  'currency': total.currency,
                  'amount': formatMinor(total.netMinor, total.currency, copy.locale),
                }),
                style: const TextStyle(fontFeatures: tabularFigures),
              ),
            if (preview.ignoredColumns.isNotEmpty)
              Text(copy.text('import.ignored', {'columns': preview.ignoredColumns.join(', ')})),
            if (preview.rejections.isNotEmpty) ...[
              const SizedBox(height: Space.m),
              Text(copy.text('import.rejectedTitle'), style: Theme.of(context).textTheme.titleMedium),
              for (final rejection in preview.rejections)
                Text(
                  copy.text('import.rejectedRow', {
                    'row': rejection.row,
                    'reason': copy.text('reason.${rejection.reason}'),
                  }),
                ),
              if (preview.rejectionsTruncated) Text(copy.text('import.rejectedMore')),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReceiptCard extends ConsumerWidget {
  const _ReceiptCard({required this.receipt});
  final ImportReceipt receipt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copy = ref.watch(copyProvider);
    return Semantics(
      liveRegion: true,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(Space.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.check_circle_outline, color: context.tokens.complete),
                  const SizedBox(width: Space.s),
                  Text(copy.text('import.committed'), style: Theme.of(context).textTheme.titleMedium),
                ],
              ),
              Text(
                copy.text('import.receipt', {
                  'batch': receipt.batchId.substring(0, 8),
                  'revision': receipt.revision,
                  'time': formatInstant(copy, receipt.committedAt),
                }),
              ),
              if (receipt.replayed) Text(copy.text('import.replayed')),
            ],
          ),
        ),
      ),
    );
  }
}
