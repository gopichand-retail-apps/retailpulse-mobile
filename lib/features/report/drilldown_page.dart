import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/api_client.dart';
import '../../core/copy.dart';
import '../../core/money.dart';
import '../../shared/ui.dart';
import 'report_models.dart';
import 'report_repository.dart';
import 'report_state.dart';

/// Rows kept in memory for one snapshot; beyond this people narrow the period.
const maxDrillRows = 1000;

/// Contributing lines of one snapshot, paged by an opaque server cursor. The
/// service rechecks access on every page; on expiry or revocation the rows
/// already shown are cleared so nothing outlives the person's permission.
class DrillDownPage extends ConsumerStatefulWidget {
  const DrillDownPage({super.key, required this.report});

  final NetSalesSeries report;

  @override
  ConsumerState<DrillDownPage> createState() => _DrillDownPageState();
}

class _DrillDownPageState extends ConsumerState<DrillDownPage> {
  final _rows = <DrillRow>[];
  Completer<void>? _abort;
  String? _cursor;
  bool _started = false;
  bool _loading = false;
  Object? _error;

  bool get _hasMore => !_started || (_cursor != null && _rows.length < maxDrillRows);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _abort?.complete();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) return;
    final abort = _abort = Completer<void>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await ref
          .read(reportRepositoryProvider)
          .rows(widget.report.snapshotId, cursor: _cursor, abort: abort.future);
      if (!mounted) return;
      setState(() {
        _started = true;
        _rows.addAll(page.rows.take(maxDrillRows - _rows.length));
        _cursor = page.nextCursor;
      });
    } on RequestCancelled {
      return;
    } on ApiFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        if (failure is ServiceRejected && const [401, 403, 404, 410].contains(failure.status)) _rows.clear();
        _error = failure;
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _backToFreshReport() {
    ref.invalidate(seriesProvider);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final copy = ref.watch(copyProvider);
    final report = widget.report;
    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverAppBar(pinned: true, title: Text(copy.text('drill.title'))),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(Space.l),
                child: Text(
                  copy.text('drill.snapshot', {
                    'location': report.location.name,
                    'from': report.fromLocal,
                    'through': throughDate(report.toLocalExclusive),
                    'version': report.formulaVersion,
                    'revision': report.revision,
                  }),
                  style: TextStyle(color: context.tokens.muted),
                ),
              ),
            ),
            SliverList.builder(
              itemCount: _rows.length,
              itemBuilder: (context, index) => _RowTile(key: ValueKey(_rows[index].id), row: _rows[index], copy: copy),
            ),
            SliverToBoxAdapter(child: _footer(copy)),
          ],
        ),
      ),
    );
  }

  Widget _footer(CopyCatalog copy) {
    final error = _error;
    final padding = const EdgeInsets.all(Space.l);
    if (error is ServiceRejected && error.code == 'SNAPSHOT_EXPIRED') {
      return Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(liveRegion: true, child: Text(copy.text('drill.expired'))),
            const SizedBox(height: Space.m),
            FilledButton(onPressed: _backToFreshReport, child: Text(copy.text('drill.refresh'))),
          ],
        ),
      );
    }
    if (error != null) return ErrorPanel(error: error, onRetry: _load);
    if (_loading) return Padding(padding: padding, child: const LinearProgressIndicator());
    if (_rows.isEmpty) return Padding(padding: padding, child: Text(copy.text('drill.empty')));
    if (_cursor != null && _rows.length >= maxDrillRows) {
      return Padding(padding: padding, child: Text(copy.text('drill.limit', {'count': maxDrillRows})));
    }
    if (_hasMore) {
      return Padding(
        padding: padding,
        child: OutlinedButton(onPressed: _load, child: Text(copy.text('drill.more'))),
      );
    }
    return const SizedBox(height: Space.xl);
  }
}

class _RowTile extends StatelessWidget {
  const _RowTile({super.key, required this.row, required this.copy});

  final DrillRow row;
  final CopyCatalog copy;

  @override
  Widget build(BuildContext context) {
    final detail = row.isReturn
        ? copy.text('drill.return', {
            'original': row.originalLine ?? '',
            'date': row.businessDate,
            'revision': row.documentRevision,
          })
        : copy.text('drill.sale', {'date': row.businessDate, 'revision': row.documentRevision});
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: copy.text('drill.rowLabel', {
        'kind': copy.text(row.isReturn ? 'drill.kindReturn' : 'drill.kindSale'),
        'document': row.documentRef,
        'line': row.lineRef,
        'sku': row.sku,
        'date': row.businessDate,
        'amount': spokenMinor(row.netMinor, row.currency, copy.locale),
      }),
      child: ListTile(
        title: Text(copy.text('drill.line', {'document': row.documentRef, 'line': row.lineRef, 'sku': row.sku})),
        subtitle: Text(detail),
        trailing: Text(
          formatMinor(row.netMinor, row.currency, copy.locale),
          style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontFeatures: tabularFigures),
        ),
      ),
    );
  }
}
