import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/copy.dart';
import '../../shared/ui.dart';
import 'report_models.dart';
import 'trend_chart.dart';

/// The chart's accessible equivalent: one row per day, each read by screen
/// readers as a single sentence. Narrow widths or large text switch to labeled
/// rows instead of columns, so nothing scrolls horizontally.
class PointsTable extends ConsumerWidget {
  const PointsTable({super.key, required this.series, this.onFilterDay});

  final CurrencySeries series;
  final ValueChanged<String>? onFilterDay;

  VoidCallback? _action(SeriesPoint point) => onFilterDay == null ? null : () => onFilterDay!(point.start);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copy = ref.watch(copyProvider);
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 480 || scale > 1.3;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(copy.text('table.title'), style: Theme.of(context).textTheme.titleMedium),
            ),
            const SizedBox(height: Space.s),
            if (!compact) _HeaderRow(copy: copy),
            for (final point in series.points)
              Semantics(
                container: true,
                button: onFilterDay != null,
                onTap: _action(point),
                hint: onFilterDay == null ? null : copy.text("chart.filterDay"),
                excludeSemantics: true,
                label: copy.text('table.rowLabel', {
                  'date': point.start,
                  'value': pointValueText(copy, point, series.currency),
                  'lines': copy.plural('metric.lines', point.contributors),
                  'coverage': coverageText(copy, point.coverage),
                }),
                child: InkWell(
                  onTap: _action(point),
                  child: compact
                      ? _CompactRow(copy: copy, point: point, currency: series.currency)
                      : _WideRow(copy: copy, point: point, currency: series.currency),
                ),
              ),
          ],
        );
      },
    );
  }
}

const _numbers = TextStyle(fontFeatures: tabularFigures);

class _HeaderRow extends StatelessWidget {
  const _HeaderRow({required this.copy});
  final CopyCatalog copy;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: context.tokens.muted, fontWeight: FontWeight.w600);
    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.xs),
        child: Row(
          children: [
            Expanded(flex: 3, child: Text(copy.text('table.date'), style: style)),
            Expanded(
              flex: 3,
              child: Text(copy.text('table.value'), style: style, textAlign: TextAlign.end),
            ),
            Expanded(
              flex: 2,
              child: Text(copy.text('table.lines'), style: style, textAlign: TextAlign.end),
            ),
            const SizedBox(width: Space.m),
            Expanded(flex: 3, child: Text(copy.text('table.coverage'), style: style)),
          ],
        ),
      ),
    );
  }
}

class _WideRow extends StatelessWidget {
  const _WideRow({required this.copy, required this.point, required this.currency});
  final CopyCatalog copy;
  final SeriesPoint point;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final style = CoverageStyle.of(context, copy, point.coverage);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: Row(
        children: [
          Expanded(flex: 3, child: Text(point.start, style: _numbers)),
          Expanded(
            flex: 3,
            child: Text(pointValueText(copy, point, currency), style: _numbers, textAlign: TextAlign.end),
          ),
          Expanded(
            flex: 2,
            child: Text('${point.contributors}', style: _numbers, textAlign: TextAlign.end),
          ),
          const SizedBox(width: Space.m),
          Expanded(
            flex: 3,
            child: Row(
              children: [
                Icon(style.icon, size: 18, color: style.color),
                const SizedBox(width: Space.xs),
                Flexible(child: Text(style.label)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CompactRow extends StatelessWidget {
  const _CompactRow({required this.copy, required this.point, required this.currency});
  final CopyCatalog copy;
  final SeriesPoint point;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final style = CoverageStyle.of(context, copy, point.coverage);
    final muted = TextStyle(color: context.tokens.muted);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(point.start, style: const TextStyle(fontWeight: FontWeight.w600)),
          Wrap(
            spacing: Space.s,
            children: [
              Text(copy.text('table.value'), style: muted),
              Text(pointValueText(copy, point, currency), style: _numbers),
            ],
          ),
          Wrap(
            spacing: Space.s,
            children: [
              Text(copy.text('table.lines'), style: muted),
              Text('${point.contributors}', style: _numbers),
            ],
          ),
          Wrap(
            spacing: Space.s,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(style.icon, size: 18, color: style.color),
              Text(style.label),
            ],
          ),
        ],
      ),
    );
  }
}
