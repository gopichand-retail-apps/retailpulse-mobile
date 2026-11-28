import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/copy.dart';

/// Composition-root values. `main.dart` overrides them; tests override them
/// with synthetic doubles. Reading one without an override is a wiring bug.
final apiClientProvider = Provider<ApiClient>(
  (ref) => throw StateError('apiClientProvider is configured at startup'),
);

final copyProvider = Provider<CopyCatalog>(
  (ref) => throw StateError('copyProvider is configured at startup'),
);

/// Device clock; overridden in tests that depend on today's date.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);
