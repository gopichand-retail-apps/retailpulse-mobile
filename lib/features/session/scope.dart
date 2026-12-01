import 'package:flutter/foundation.dart' show setEquals;

import '../../core/json.dart';
import '../report/report_models.dart';

/// A location the signed-in person may read, with its committed coverage.
class ScopeLocation {
  const ScopeLocation({
    required this.location,
    required this.coverageFrom,
    required this.coverageToExclusive,
    required this.lastIngestAt,
  });

  final ReportLocation location;
  final String? coverageFrom;
  final String? coverageToExclusive;
  final DateTime? lastIngestAt;

  bool get hasData => coverageFrom != null && coverageToExclusive != null;

  factory ScopeLocation.fromJson(JsonMap json) {
    final coverage = json.raw['coverage'] == null ? null : json.object('coverage');
    return ScopeLocation(
      location: ReportLocation.fromJson(json),
      coverageFrom: coverage?.localDate('from'),
      coverageToExclusive: coverage?.localDate('toExclusive'),
      lastIngestAt: coverage?.instant('lastIngestAt'),
    );
  }
}

class DataSource {
  const DataSource({required this.id, required this.name});
  final String id;
  final String name;

  factory DataSource.fromJson(JsonMap json) => DataSource(id: json.string('id'), name: json.string('name'));
}

/// What the service says this person may see and do. Capabilities only shape
/// the UI; the service enforces every one of them again on each request.
class Scope {
  const Scope({
    required this.personName,
    required this.role,
    required this.businessName,
    required this.locations,
    required this.sources,
    required this.canImport,
    required this.canDrill,
  });

  const Scope.empty()
    : personName = '',
      role = 'restricted_viewer',
      businessName = '',
      locations = const [],
      sources = const [],
      canImport = false,
      canDrill = false;

  final String personName;
  final String role;
  final String businessName;
  final List<ScopeLocation> locations;
  final List<DataSource> sources;
  final bool canImport;
  final bool canDrill;

  /// Report and import routes can survive metadata refreshes with the same grants.
  bool hasSameAccessAs(Scope other) =>
      role == other.role &&
      canImport == other.canImport &&
      canDrill == other.canDrill &&
      setEquals(
        locations.map((entry) => entry.location.id).toSet(),
        other.locations.map((entry) => entry.location.id).toSet(),
      ) &&
      setEquals(sources.map((entry) => entry.id).toSet(), other.sources.map((entry) => entry.id).toSet());

  factory Scope.fromJson(Object? body) {
    final json = JsonMap.of(body, 'scope');
    final person = json.object('person');
    final capabilities = json.object('capabilities');
    return Scope(
      personName: person.string('displayName'),
      role: person.string('role'),
      businessName: json.object('business').string('name'),
      locations: json.list('locations', ScopeLocation.fromJson),
      sources: json.list('sources', DataSource.fromJson),
      canImport: capabilities.boolean('import'),
      canDrill: capabilities.boolean('detail'),
    );
  }
}
