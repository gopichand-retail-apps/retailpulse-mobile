import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/copy.dart';
import '../../shared/ui.dart';
import '../import/import_page.dart';
import '../session/scope.dart';
import '../session/session_controller.dart';
import 'drilldown_page.dart';
import 'filter_sheet.dart';
import 'metric_section.dart';
import 'report_models.dart';
import 'report_state.dart';

/// Scope, period and source state first, then the selected metric. On resume
/// the app re-reads permissions and the report, so revoked access disappears.
class OverviewPage extends ConsumerStatefulWidget {
  const OverviewPage({super.key, required this.scope});

  final Scope scope;

  @override
  ConsumerState<OverviewPage> createState() => _OverviewPageState();
}

class _OverviewPageState extends ConsumerState<OverviewPage> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    _ensureFilter();
  }

  @override
  void didUpdateWidget(OverviewPage old) {
    super.didUpdateWidget(old);
    if (old.scope != widget.scope) _ensureFilter();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _ensureFilter() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(reportFilterProvider.notifier).ensureDefault(widget.scope, ref.read(clockProvider)());
    });
  }

  Future<void> _refresh() async {
    final reload = await ref.read(sessionProvider.notifier).refreshScope();
    if (reload && mounted) ref.invalidate(seriesProvider);
  }

  Future<void> _openFilters(List<String> currencies) async {
    final session = ref.read(sessionProvider).value;
    final current = ref.read(reportFilterProvider);
    if (session == null || current == null) return;
    final chosen = await showModalBottomSheet<ReportFilter>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => FilterSheet(scope: widget.scope, current: current, currencies: currencies),
    );
    if (chosen != null && _stillHasAccess(session)) {
      ref.read(reportFilterProvider.notifier).apply(chosen);
    }
  }

  Future<void> _openImport() async {
    final session = ref.read(sessionProvider).value;
    if (session == null || !session.scope.canImport) return;
    final imported = await Navigator.of(context)
        .push<ReportFilter>(MaterialPageRoute(builder: (_) => ImportPage(scope: widget.scope)));
    if (imported == null || !_stillHasAccess(session)) return;
    await ref.read(sessionProvider.notifier).refreshScope();
    if (!_stillHasAccess(session)) return;
    final previous = ref.read(reportFilterProvider);
    ref.read(reportFilterProvider.notifier).apply(imported);
    if (imported == previous) ref.invalidate(seriesProvider);
  }

  bool _stillHasAccess(Session originating) {
    if (!mounted) return false;
    final active = ref.read(sessionProvider).value;
    return active != null && active.loginKey == originating.loginKey && active.scope.hasSameAccessAs(originating.scope);
  }

  @override
  Widget build(BuildContext context) {
    final copy = ref.watch(copyProvider);
    final series = ref.watch(seriesProvider);
    final currencies = series.value?.currencies.map((entry) => entry.currency).toList() ?? const <String>[];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.scope.businessName.isEmpty ? copy.text('app.title') : widget.scope.businessName),
        actions: [
          IconButton(
            tooltip: copy.text('overview.filters'),
            icon: const Icon(Icons.tune),
            onPressed: widget.scope.locations.isEmpty ? null : () => _openFilters(currencies),
          ),
          PopupMenuButton<String>(
            tooltip: copy.text('overview.menu'),
            onSelected: (choice) => switch (choice) {
              'import' => _openImport(),
              'refresh' => _refresh(),
              _ => ref.read(sessionProvider.notifier).signOut(),
            },
            itemBuilder: (_) => [
              if (widget.scope.canImport) PopupMenuItem(value: 'import', child: Text(copy.text('overview.import'))),
              PopupMenuItem(value: 'refresh', child: Text(copy.text('overview.refresh'))),
              PopupMenuItem(value: 'signOut', child: Text(copy.text('overview.signOut'))),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: widget.scope.locations.isEmpty
            ? Padding(padding: const EdgeInsets.all(Space.l), child: Text(copy.text('overview.noLocations')))
            : RefreshIndicator(
                onRefresh: _refresh,
                child: series.when(
                  skipLoadingOnRefresh: false,
                  data: (value) => value == null
                      ? _Loading(copy: copy)
                      : _ReportBody(
                          report: value,
                          scope: widget.scope,
                          onImport: _openImport,
                          onFilters: () => _openFilters(currencies),
                        ),
                  error: (error, _) => ListView(
                    children: [ErrorPanel(error: error, onRetry: () => ref.invalidate(seriesProvider))],
                  ),
                  loading: () => _Loading(copy: copy),
                ),
              ),
      ),
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading({required this.copy});
  final CopyCatalog copy;

  @override
  Widget build(BuildContext context) => ListView(
    children: [
      const LinearProgressIndicator(),
      Padding(padding: const EdgeInsets.all(Space.l), child: Text(copy.text('app.loading'))),
    ],
  );
}

class _ReportBody extends ConsumerWidget {
  const _ReportBody({required this.report, required this.scope, required this.onImport, required this.onFilters});

  final NetSalesSeries report;
  final Scope scope;
  final VoidCallback onImport;
  final VoidCallback onFilters;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copy = ref.watch(copyProvider);
    final location = scope.locations.where((entry) => entry.location.id == report.location.id).firstOrNull;
    final filter = ref.watch(reportFilterProvider);
    return ListView(
      padding: const EdgeInsets.all(Space.l),
      children: [
        _PeriodBar(report: report, currency: filter?.currency, onTap: onFilters),
        const SizedBox(height: Space.m),
        _StatusBlock(report: report),
        if (location != null && !location.hasData) ...[
          const SizedBox(height: Space.l),
          _Onboarding(location: location, canImport: scope.canImport, onImport: onImport),
        ],
        for (final currency in report.currencies) ...[
          const SizedBox(height: Space.l),
          MetricSection(report: report, series: currency),
        ],
        const SizedBox(height: Space.l),
        if (report.detailAllowed && scope.canDrill)
          FilledButton.tonal(
            onPressed: () =>
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DrillDownPage(report: report))),
            child: Text(copy.text('drill.open')),
          )
        else
          Text(copy.text('error.detailForbidden'), style: TextStyle(color: context.tokens.muted)),
        const SizedBox(height: Space.l),
        _Freshness(report: report, copy: copy),
      ],
    );
  }
}

class _PeriodBar extends ConsumerWidget {
  const _PeriodBar({required this.report, required this.currency, required this.onTap});

  final NetSalesSeries report;
  final String? currency;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copy = ref.watch(copyProvider);
    return Semantics(
      button: true,
      hint: copy.text('overview.filters'),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                copy.text('overview.period', {
                  'location': report.location.name,
                  'from': report.fromLocal,
                  'through': throughDate(report.toLocalExclusive),
                }),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(
                currency == null
                    ? copy.text('overview.allCurrencies')
                    : copy.text('overview.oneCurrency', {'currency': currency!}),
                style: TextStyle(color: context.tokens.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusBlock extends ConsumerWidget {
  const _StatusBlock({required this.report});
  final NetSalesSeries report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copy = ref.watch(copyProvider);
    final style = CoverageStyle.of(context, copy, report.completeness);
    final (title, detail) = switch (report.completeness) {
      Coverage.complete => (copy.text('status.complete'), copy.text('status.completeDetail')),
      Coverage.partial => (
        copy.text('status.partial'),
        copy.text('status.partialDetail', {'missing': report.missingDays, 'partial': report.partialDays}),
      ),
      Coverage.missing => (copy.text('status.missing'), copy.text('status.missingDetail')),
    };
    return Semantics(
      container: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(style.icon, color: style.color),
          const SizedBox(width: Space.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(color: style.color, fontWeight: FontWeight.w600),
                ),
                Text(detail),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Onboarding extends ConsumerWidget {
  const _Onboarding({required this.location, required this.canImport, required this.onImport});

  final ScopeLocation location;
  final bool canImport;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copy = ref.watch(copyProvider);
    final values = {'location': location.location.name};
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Space.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(copy.text(canImport ? 'overview.emptyOwner' : 'overview.emptyOther', values)),
            if (canImport) ...[
              const SizedBox(height: Space.m),
              FilledButton(onPressed: onImport, child: Text(copy.text('overview.import'))),
            ],
          ],
        ),
      ),
    );
  }
}

class _Freshness extends StatelessWidget {
  const _Freshness({required this.report, required this.copy});
  final NetSalesSeries report;
  final CopyCatalog copy;

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(color: context.tokens.muted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final mark in report.watermarks) ...[
          Text(
            copy.text('freshness.import', {'time': formatInstant(copy, mark.lastIngestAt), 'source': mark.sourceName}),
            style: muted,
          ),
          Text(
            copy.text('freshness.bounds', {
              'location': report.location.name,
              'from': mark.earliestImportFrom,
              'through': throughDate(mark.latestImportToExclusive),
            }),
            style: muted,
          ),
          const SizedBox(height: Space.s),
        ],
        Text(
          copy.text('freshness.generated', {
            'time': formatInstant(copy, report.generatedAt),
            'revision': report.revision,
          }),
          style: muted,
        ),
        const SizedBox(height: Space.s),
        Text(copy.text('metric.formula', {'version': report.formulaVersion}), style: muted),
      ],
    );
  }
}
