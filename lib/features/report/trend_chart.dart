import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/copy.dart';
import '../../core/money.dart';
import 'report_models.dart';

/// Daily bars with a textual summary. Outlined bars show provisional amounts,
/// diamonds show partial days with unknown net and circles show missing days.
class TrendChart extends ConsumerStatefulWidget {
  const TrendChart({
    super.key,
    required this.series,
    required this.fromLocal,
    required this.through,
    this.onFilterDay,
  });

  final CurrencySeries series;
  final String fromLocal;
  final String through;
  final ValueChanged<String>? onFilterDay;

  @override
  ConsumerState<TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends ConsumerState<TrendChart> {
  int? _selected;

  List<SeriesPoint> get _points => widget.series.points;

  void _select(int? index) {
    if (index == null || _points.isEmpty) return;
    setState(() => _selected = index.clamp(0, _points.length - 1));
  }

  String _valueText(CopyCatalog copy, SeriesPoint point) =>
      pointValueText(copy, point, widget.series.currency);

  String _summary(CopyCatalog copy) {
    final known = _points.where((p) => p.valueMinor != null).toList();
    final missing = _points.where((p) => p.coverage == Coverage.missing).length;
    final unknown = _points.length - known.length - missing;
    return [
      if (known.isEmpty) copy.text('chart.none') else _range(copy, known),
      if (missing > 0) copy.plural('chart.gaps', missing),
      if (unknown > 0) copy.plural('chart.unknown', unknown),
    ].join(' ');
  }

  String _range(CopyCatalog copy, List<SeriesPoint> known) {
    final low = known.reduce((a, b) => b.valueMinor! < a.valueMinor! ? b : a);
    final high = known.reduce((a, b) => b.valueMinor! > a.valueMinor! ? b : a);
    return copy.text('chart.range', {
      'low': _valueText(copy, low),
      'lowDate': low.start,
      'high': _valueText(copy, high),
      'highDate': high.start,
    });
  }

  String _annotation(CopyCatalog copy, int index) {
    final point = _points[index];
    return copy.text('chart.selected', {
      'date': point.start,
      'value': _valueText(copy, point),
      'coverage': coverageText(copy, point.coverage),
    });
  }

  @override
  Widget build(BuildContext context) {
    final copy = ref.watch(copyProvider);
    final tokens = context.tokens;
    final index = _selected;
    final selected = index != null && index < _points.length ? index : null;
    final selectedText = selected == null ? null : _annotation(copy, selected);
    final next = (selected ?? -1) + 1;
    final previous = (selected ?? 0) - 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Focus(
          onKeyEvent: (node, event) {
            if (event is! KeyDownEvent) return KeyEventResult.ignored;
            final delta = switch (event.logicalKey) {
              LogicalKeyboardKey.arrowRight => 1,
              LogicalKeyboardKey.arrowLeft => -1,
              _ => 0,
            };
            if (delta == 0) return KeyEventResult.ignored;
            _select((selected ?? -1) + delta);
            return KeyEventResult.handled;
          },
          child: Semantics(
            label: copy.text('chart.label', {
              'currency': widget.series.currency,
              'from': widget.fromLocal,
              'through': widget.through,
              'summary': _summary(copy),
            }),
            hint: copy.text('chart.hint'),
            value: selectedText ?? copy.text('chart.unselected'),
            increasedValue: next < _points.length ? _annotation(copy, next) : null,
            decreasedValue: previous >= 0 ? _annotation(copy, previous) : null,
            onIncrease: next < _points.length ? () => _select(next) : null,
            onDecrease: previous >= 0 ? () => _select(previous) : null,
            child: GestureDetector(
              onTapDown: (details) {
                final box = context.findRenderObject() as RenderBox?;
                final width = box?.size.width ?? 1;
                _select((details.localPosition.dx / width * _points.length).floor());
              },
              child: SizedBox(
                height: 160,
                width: double.infinity,
                child: CustomPaint(
                  key: const ValueKey("daily-sales-plot"),
                  painter: _BarsPainter(
                    points: _points,
                    selected: selected,
                    bar: tokens.accent,
                    selection: tokens.secondarySeries,
                    baseline: tokens.muted,
                    missing: tokens.missing,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (selectedText != null)
          Padding(
            padding: const EdgeInsets.only(top: Space.s),
            child: Text(selectedText, style: const TextStyle(fontFeatures: tabularFigures)),
          ),
        if (selected != null && widget.onFilterDay != null)
          TextButton(
            onPressed: () => widget.onFilterDay!(_points[selected].start),
            child: Text(copy.text('chart.filterDay')),
          ),
      ],
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter({
    required this.points,
    required this.selected,
    required this.bar,
    required this.selection,
    required this.baseline,
    required this.missing,
  });

  final List<SeriesPoint> points;
  final int? selected;
  final Color bar;
  final Color selection;
  final Color baseline;
  final Color missing;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    final values = points.map((p) => p.valueMinor).whereType<int>();
    final top = math.max(0, values.fold<int>(0, math.max));
    final bottom = math.min(0, values.fold<int>(0, math.min));
    final span = math.max(1, top - bottom).toDouble();
    const inset = 6.0;
    final plotHeight = math.max(0.0, size.height - 2 * inset);
    final zeroY = inset + plotHeight * top / span;
    final slot = size.width / points.length;
    final barWidth = math.max(1.0, slot * 0.7);
    canvas.drawLine(Offset(0, zeroY), Offset(size.width, zeroY), Paint()..color = baseline);
    for (var i = 0; i < points.length; i++) {
      final point = points[i];
      final centerX = slot * i + slot / 2;
      final emphasis = i == selected;
      if (point.valueMinor == null) {
        final radius = math.min(barWidth / 2, 5.0);
        final partial = point.coverage == Coverage.partial;
        final paint = Paint()
          ..color = emphasis ? selection : (partial ? bar : missing)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5;
        if (partial) {
          canvas.drawPath(
            Path()
              ..moveTo(centerX, zeroY - radius)
              ..lineTo(centerX + radius, zeroY)
              ..lineTo(centerX, zeroY + radius)
              ..lineTo(centerX - radius, zeroY)
              ..close(),
            paint,
          );
        } else {
          canvas.drawCircle(Offset(centerX, zeroY), radius, paint);
        }
        continue;
      }
      final height = plotHeight * point.valueMinor! / span;
      final rect = Rect.fromLTRB(
        centerX - barWidth / 2,
        math.min(zeroY, zeroY - height),
        centerX + barWidth / 2,
        math.max(zeroY, zeroY - height),
      );
      final outlined = point.coverage == Coverage.partial;
      canvas.drawRect(
        rect.height < 1 ? rect.inflate(0.5) : rect,
        Paint()
          ..color = emphasis ? selection : bar
          ..style = outlined ? PaintingStyle.stroke : PaintingStyle.fill
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.points != points ||
      old.selected != selected ||
      old.bar != bar ||
      old.selection != selection ||
      old.baseline != baseline ||
      old.missing != missing;
}

/// Shared label for a series point, used by the chart and the table.
String pointValueText(CopyCatalog copy, SeriesPoint point, String currency) {
  final value = point.valueMinor;
  if (value == null) {
    return copy.text(point.coverage == Coverage.partial ? 'table.unknownNet' : 'table.noData');
  }
  final amount = formatMinor(value, currency, copy.locale);
  return point.coverage == Coverage.partial ? copy.text('metric.observed', {'amount': amount}) : amount;
}

String coverageText(CopyCatalog copy, Coverage coverage) => switch (coverage) {
  Coverage.complete => copy.text('coverage.complete'),
  Coverage.partial => copy.text('coverage.partial'),
  Coverage.missing => copy.text('coverage.missing'),
};
