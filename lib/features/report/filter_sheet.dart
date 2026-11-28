import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/copy.dart';
import '../../core/local_date.dart';
import '../session/scope.dart';
import 'report_state.dart';

/// Period, location and currency. Dates are typed as YYYY-MM-DD with a
/// calendar alternative; "through" is inclusive for people and converted to
/// the service's exclusive bound. Cancel keeps the current report unchanged.
class FilterSheet extends ConsumerStatefulWidget {
  const FilterSheet({super.key, required this.scope, required this.current, required this.currencies});

  final Scope scope;
  final ReportFilter current;
  final List<String> currencies;

  @override
  ConsumerState<FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends ConsumerState<FilterSheet> {
  final _form = GlobalKey<FormState>();
  final _fromFocus = FocusNode();
  final _throughFocus = FocusNode();
  late final TextEditingController _from;
  late final TextEditingController _through;
  late String _locationId;
  String? _currency;

  @override
  void initState() {
    super.initState();
    _from = TextEditingController(text: widget.current.fromLocal);
    _through = TextEditingController(text: addLocalDays(widget.current.toLocalExclusive, -1));
    _locationId = widget.current.locationId;
    _currency = widget.current.currency;
  }

  @override
  void dispose() {
    _from.dispose();
    _through.dispose();
    _fromFocus.dispose();
    _throughFocus.dispose();
    super.dispose();
  }

  String? _dateError(CopyCatalog copy, String? value) =>
      tryParseLocalDate(value?.trim() ?? '') == null ? copy.text('filter.invalidDate') : null;

  String? _rangeError(CopyCatalog copy, String? value) {
    final basic = _dateError(copy, value);
    if (basic != null || _dateError(copy, _from.text) != null) return basic;
    final days = localDaysBetween(_from.text.trim(), addLocalDays(value!.trim(), 1));
    if (days < 1) return copy.text('filter.order');
    if (days > maxReportDays) return copy.text('filter.tooLong', {'days': maxReportDays});
    return null;
  }

  Future<void> _pick(TextEditingController controller) async {
    final initial = tryParseLocalDate(controller.text.trim()) ?? DateTime.now();
    final chosen = await showDatePicker(
      context: context,
      initialDate: DateTime(initial.year, initial.month, initial.day),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (chosen != null) controller.text = localDateOf(chosen);
  }

  void _apply(CopyCatalog copy) {
    if (!_form.currentState!.validate()) {
      (_dateError(copy, _from.text) != null ? _fromFocus : _throughFocus).requestFocus();
      return;
    }
    Navigator.of(context).pop(
      ReportFilter(
        locationId: _locationId,
        fromLocal: _from.text.trim(),
        toLocalExclusive: addLocalDays(_through.text.trim(), 1),
        currency: _currency,
      ),
    );
  }

  Widget _dateField(CopyCatalog copy, TextEditingController c, FocusNode f, String label, String pick) {
    return TextFormField(
      controller: c,
      focusNode: f,
      keyboardType: TextInputType.datetime,
      decoration: InputDecoration(
        labelText: copy.text(label),
        suffixIcon: IconButton(
          tooltip: copy.text(pick),
          icon: const Icon(Icons.calendar_month_outlined),
          onPressed: () => _pick(c),
        ),
      ),
      validator: (value) => c == _from ? _dateError(copy, value) : _rangeError(copy, value),
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = ref.watch(copyProvider);
    final zone = widget.scope.locations
        .where((entry) => entry.location.id == _locationId)
        .map((entry) => entry.location.timeZone)
        .firstOrNull;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Space.xl),
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(copy.text('filter.title'), style: Theme.of(context).textTheme.titleLarge),
              ),
              const SizedBox(height: Space.l),
              DropdownButtonFormField<String>(
                initialValue: _locationId,
                decoration: InputDecoration(labelText: copy.text('filter.location')),
                items: [
                  for (final entry in widget.scope.locations)
                    DropdownMenuItem(value: entry.location.id, child: Text(entry.location.name)),
                ],
                onChanged: (value) => setState(() => _locationId = value ?? _locationId),
              ),
              if (zone != null)
                Padding(
                  padding: const EdgeInsets.only(top: Space.s),
                  child: Text(copy.text('filter.zone', {'zone': zone}), style: TextStyle(color: context.tokens.muted)),
                ),
              const SizedBox(height: Space.l),
              _dateField(copy, _from, _fromFocus, 'filter.from', 'filter.pickFrom'),
              const SizedBox(height: Space.m),
              _dateField(copy, _through, _throughFocus, 'filter.through', 'filter.pickThrough'),
              const SizedBox(height: Space.l),
              DropdownButtonFormField<String?>(
                initialValue: _currency,
                decoration: InputDecoration(labelText: copy.text('filter.currency')),
                items: [
                  DropdownMenuItem(child: Text(copy.text('overview.allCurrencies'))),
                  for (final code in widget.currencies) DropdownMenuItem(value: code, child: Text(code)),
                ],
                onChanged: (value) => setState(() => _currency = value),
              ),
              const SizedBox(height: Space.xl),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: Space.m,
                children: [
                  TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(copy.text('common.cancel'))),
                  FilledButton(onPressed: () => _apply(copy), child: Text(copy.text('common.apply'))),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
