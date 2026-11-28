/// Reporting service origin chosen at build time with
/// `--dart-define=RP_API_BASE=...`. Debug builds may use plain HTTP to this
/// device's loopback (reached through an authorized `adb reverse` mapping);
/// every other build needs an HTTPS origin. Returns null when not allowed, and
/// the app then shows that no service is configured.
Uri? parseApiBase(String raw, {required bool debug}) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || !uri.hasAuthority || uri.userInfo.isNotEmpty) return null;
  if (uri.path.isNotEmpty && uri.path != '/') return null;
  if (uri.hasQuery || uri.hasFragment) return null;
  final origin = Uri(scheme: uri.scheme, host: uri.host, port: uri.hasPort ? uri.port : null);
  if (uri.scheme == 'https') return origin;
  final loopback = uri.host == '127.0.0.1' || uri.host == 'localhost';
  return uri.scheme == 'http' && loopback && debug ? origin : null;
}
