import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/money.dart';
import '../../core/local_date.dart';
import '../../shared/ui.dart';
import 'points_table.dart';
import 'report_models.dart';
import 'report_state.dart';
import 'trend_chart.dart';

/// One currency's net sales: value or honest unknown, trend and table.
/// From 840 logical pixels the chart and table sit side by side.
class MetricSection extends ConsumerWidget {
  const MetricSection({super.key, required this.report, required this.series});

  final NetSalesSeries report;
  final CurrencySeries series;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copy = ref.watch(copyProvider);
    final total = series.totalMinor;
    final provisional = series.points.any((point) => point.coverage == Coverage.partial);
    final amount = total == null
        ? copy.text('metric.unknown')
        : formatMinor(total, series.currency, copy.locale);
    final spokenAmount = total == null ? amount : spokenMinor(total, series.currency, copy.locale);
    final through = throughDate(report.toLocalExclusive);
    void filterDay(String day) {
      ref
          .read(reportFilterProvider.notifier)
          .apply(
            ReportFilter(
              locationId: report.location.id,
              fromLocal: day,
              toLocalExclusive: addLocalDays(day, 1),
              currency: series.currency,
            ),
          );
    }

    final canNarrow = series.points.length > 1 || report.currencies.length > 1;
    final chart = TrendChart(
      key: ValueKey(report.snapshotId),
      series: series,
      fromLocal: report.fromLocal,
      through: through,
      onFilterDay: canNarrow ? filterDay : null,
    );
    final table = PointsTable(series: series, onFilterDay: canNarrow ? filterDay : null);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Space.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                copy.text('metric.title', {'currency': series.currency}),
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            const SizedBox(height: Space.s),
            Semantics(
              label: total != null && provisional
                  ? copy.text('metric.observed', {'amount': spokenAmount})
                  : spokenAmount,
              excludeSemantics: true,
              child: Text(
                total != null && provisional ? copy.text('metric.observed', {'amount': amount}) : amount,
                style: Theme.of(context).textTheme.displaySmall,
              ),
            ),
            if (total == null)
              Text(copy.text('metric.unknownReason'), style: TextStyle(color: context.tokens.muted)),
            Text(
              copy.plural('metric.lines', series.contributors),
              style: TextStyle(color: context.tokens.muted),
            ),
            const SizedBox(height: Space.l),
            LayoutBuilder(
              builder: (context, constraints) => constraints.maxWidth >= 808
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: chart),
                        const SizedBox(width: Space.xl),
                        Expanded(child: table),
                      ],
                    )
                  : Column(
                      children: [
                        chart,
                        const SizedBox(height: Space.l),
                        table,
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
