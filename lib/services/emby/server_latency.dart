import 'dart:async';
import 'dart:convert';
import 'dart:io';

class ServerLatencyResult {
  const ServerLatencyResult({
    required this.baseUrl,
    required this.reachable,
    this.duration,
    this.serverName = '',
    this.version = '',
    this.error = '',
  });

  final String baseUrl;
  final bool reachable;
  final Duration? duration;
  final String serverName;
  final String version;
  final String error;

  String get label {
    if (!reachable) return '不可达';
    final ms = duration?.inMilliseconds ?? 0;
    return '$ms ms';
  }
}

class DetectedServerEndpoint {
  const DetectedServerEndpoint({
    required this.https,
    required this.port,
    required this.latency,
  });

  final bool https;
  final int port;
  final ServerLatencyResult latency;
}

/// Measures a real Emby/Jellyfin public-info request rather than only a TCP
/// connect, so a reachable web page that is not a media server is not shown
/// as a healthy line.
Future<ServerLatencyResult> measureServerLatency(
  String baseUrl, {
  bool allowBadCertificate = false,
  Duration timeout = const Duration(seconds: 4),
}) async {
  final normalized = baseUrl.trim().replaceAll(RegExp(r'/$'), '');
  if (normalized.isEmpty) {
    return const ServerLatencyResult(
      baseUrl: '',
      reachable: false,
      error: '地址为空',
    );
  }
  final stopwatch = Stopwatch()..start();
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..badCertificateCallback = allowBadCertificate
        ? (cert, host, port) => true
        : null;
  try {
    final uri = Uri.parse('$normalized/System/Info/Public');
    final request = await client.getUrl(uri).timeout(timeout);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close().timeout(timeout);
    final body = await response.transform(utf8.decoder).join().timeout(timeout);
    stopwatch.stop();
    if (response.statusCode < 200 || response.statusCode >= 400) {
      return ServerLatencyResult(
        baseUrl: normalized,
        reachable: false,
        duration: stopwatch.elapsed,
        error: 'HTTP ${response.statusCode}',
      );
    }
    var serverName = '';
    var version = '';
    try {
      final json = jsonDecode(body);
      if (json is Map) {
        serverName = json['ServerName']?.toString() ?? '';
        version = json['Version']?.toString() ?? '';
      }
    } catch (_) {
      // Some reverse proxies return a login page for the public endpoint.
      // Reachability still counts, but there is no server identity to show.
    }
    return ServerLatencyResult(
      baseUrl: normalized,
      reachable: true,
      duration: stopwatch.elapsed,
      serverName: serverName,
      version: version,
    );
  } catch (e) {
    stopwatch.stop();
    return ServerLatencyResult(
      baseUrl: normalized,
      reachable: false,
      duration: stopwatch.elapsed,
      error: e.toString(),
    );
  } finally {
    client.close(force: true);
  }
}

/// Tries the standard Emby/Jellyfin endpoints for a host and returns the
/// fastest reachable one. An explicitly entered port is respected by the
/// caller and should not be passed through auto-detection.
Future<DetectedServerEndpoint?> detectServerEndpoint({
  required String host,
  String path = '',
  bool preferHttps = false,
  bool allowBadCertificate = false,
}) async {
  final cleanHost = host.trim();
  if (cleanHost.isEmpty) return null;
  final cleanPath = path.trim().isEmpty
      ? ''
      : (path.trim().startsWith('/') ? path.trim() : '/${path.trim()}');
  final candidates = <({bool https, int port})>[
    if (preferHttps) ...[
      (https: true, port: 443),
      (https: true, port: 8920),
      (https: false, port: 8096),
      (https: false, port: 80),
    ] else ...[
      (https: false, port: 8096),
      (https: true, port: 443),
      (https: true, port: 8920),
      (https: false, port: 80),
    ],
  ];
  final results = await Future.wait([
    for (final candidate in candidates)
      measureServerLatency(
        '${candidate.https ? 'https' : 'http'}://$cleanHost:${candidate.port}$cleanPath',
        allowBadCertificate: allowBadCertificate,
        timeout: const Duration(seconds: 3),
      ).then((latency) => (candidate: candidate, latency: latency)),
  ]);
  final reachable = results.where((r) => r.latency.reachable).toList()
    ..sort(
      (a, b) => (a.latency.duration ?? Duration.zero).compareTo(
        b.latency.duration ?? Duration.zero,
      ),
    );
  if (reachable.isEmpty) return null;
  final best = reachable.first;
  return DetectedServerEndpoint(
    https: best.candidate.https,
    port: best.candidate.port,
    latency: best.latency,
  );
}
