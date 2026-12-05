import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../app/theme.dart';
import '../core/api_client.dart';
import '../core/copy.dart';
import '../core/local_date.dart';
import '../features/report/report_models.dart';
import '../features/session/session_controller.dart';

/// Inclusive "through" date shown to people for a half-open interval.
String throughDate(String toExclusive) => addLocalDays(toExclusive, -1);

String formatInstant(CopyCatalog copy, DateTime instant) =>
    DateFormat.yMMMd(copy.locale).add_jm().format(instant.toLocal());

bool isSessionEnded(Object error) => error is ServiceRejected && error.status == 401;

/// Maps every failure to authored copy; codes never reach people raw except
/// inside the generic refusal message.
String failureText(CopyCatalog copy, Object error) => switch (error) {
  ServiceUnreachable() => copy.text('error.unreachable'),
  ServiceTimedOut() => copy.text('error.timeout'),
  ServiceRejected(status: 401) => copy.text('error.sessionEnded'),
  ServiceRejected(code: 'LOCATION_UNAVAILABLE') => copy.text('error.locationUnavailable'),
  ServiceRejected(code: 'DETAIL_FORBIDDEN') => copy.text('error.detailForbidden'),
  ServiceRejected(code: 'RATE_LIMITED') => copy.text('error.rateLimited'),
  ServiceRejected(code: 'SERVICE_BUSY') => copy.text('error.busy'),
  ServiceRejected(:final code) => copy.text('error.rejected', {'code': code}),
  _ => copy.text('error.malformed'),
};

class CoverageStyle {
  const CoverageStyle(this.icon, this.color, this.label);
  final IconData icon;
  final Color color;
  final String label;

  static CoverageStyle of(BuildContext context, CopyCatalog copy, Coverage coverage) {
    final tokens = context.tokens;
    return switch (coverage) {
      Coverage.complete => CoverageStyle(Icons.check_circle_outline, tokens.complete, copy.text('coverage.complete')),
      Coverage.partial => CoverageStyle(Icons.timelapse, tokens.partial, copy.text('coverage.partial')),
      Coverage.missing => CoverageStyle(Icons.help_outline, tokens.missing, copy.text('coverage.missing')),
    };
  }
}

/// Failure with a recovery action. A 401 offers signing in again, which also
/// purges the scoped state on this device.
class ErrorPanel extends ConsumerWidget {
  const ErrorPanel({super.key, required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copy = ref.watch(copyProvider);
    final ended = isSessionEnded(error);
    final token = ended ? ref.read(sessionTokenProvider) : null;
    final failure = error;
    final reference = failure is ServiceRejected ? failure.correlationId : null;
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.all(Space.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.error_outline, color: context.tokens.error),
                const SizedBox(width: Space.s),
                Expanded(child: Text(failureText(copy, error))),
              ],
            ),
            if (reference != null) ...[
              const SizedBox(height: Space.s),
              Text(copy.text('error.reference', {'id': reference}), style: TextStyle(color: context.tokens.muted)),
            ],
            const SizedBox(height: Space.m),
            FilledButton(
              onPressed: token == null ? onRetry : () => ref.read(sessionProvider.notifier).expire(token),
              child: Text(copy.text(ended ? 'error.signInAgain' : 'common.retry')),
            ),
          ],
        ),
      ),
    );
  }
}
