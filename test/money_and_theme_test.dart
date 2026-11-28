import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:retailpulse/app/theme.dart';
import 'package:retailpulse/core/money.dart';

double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  test('formats integer minor units with the currency precision and an unambiguous code', () {
    expect(formatMinor(6049, 'USD', 'en'), 'USD 60.49');
    expect(formatMinor(4200, 'CAD', 'en'), 'CAD 42.00', reason: r'CAD must not render as a bare $');
    expect(formatMinor(-200, 'USD', 'en'), '-USD 2.00');
    expect(formatMinor(4200, 'JPY', 'en'), 'JPY 4,200');
    expect(spokenMinor(4200, 'CAD', 'en'), '42.00 CAD');
    expect(spokenMinor(-200, 'USD', 'en'), '-2.00 USD');
  });

  test('every text and status token meets 4.5:1 on its theme background', () {
    for (final tokens in [RetailPulseTokens.light, RetailPulseTokens.dark]) {
      for (final foreground in [
        tokens.ink,
        tokens.muted,
        tokens.accent,
        tokens.secondarySeries,
        tokens.complete,
        tokens.partial,
        tokens.missing,
        tokens.error,
      ]) {
        expect(
          contrast(foreground, tokens.paper),
          greaterThanOrEqualTo(4.5),
          reason: '${tokens.name} $foreground',
        );
      }
    }
  });
}
