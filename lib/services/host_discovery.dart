import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/hypr_models.dart';
import '../theme/hypr_theme.dart';
import 'sha256.dart';

/// Multi-phase LAN discovery for hyprlink-desktop hosts (remembered URLs, UDP broadcast, /24 fallback).
class HostDiscovery {
  static const serviceName = 'quickshell-ai-mobile-bridge';
  static const discoveryMagic = 'HYPRLINK_DISCOVER';

  static String normalizeBaseUrl(String raw) {
    var url = raw.trim();
    if (url.isEmpty) return '';
    url = url.replaceFirst(RegExp(r'^http://'), 'https://');
    if (!url.startsWith('https://')) url = 'https://$url';
    url = url.replaceFirst(RegExp(r'/+$'), '').replaceFirst(RegExp(r'/api/v1$'), '');
    final uri = Uri.tryParse(url);
    if (uri != null && !uri.hasPort) url = 'https://${uri.host}:${HyprTheme.defaultPort}';
    return url;
  }

  /// Probes a host without trusting it yet; returns health metadata and its TLS SHA-256 fingerprint.
  static Future<DiscoveredHost?> probe(
    String baseUrl, {
    Duration timeout = const Duration(milliseconds: 900),
  }) async {
    final url = normalizeBaseUrl(baseUrl);
    if (url.isEmpty) return null;

    var seenFingerprint = '';
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..connectionTimeout = timeout
      ..idleTimeout = const Duration(seconds: 4)
      ..badCertificateCallback = (cert, _, _) {
        seenFingerprint = sha256Fingerprint(cert.der);
        return true; // Discovery only reads unauthenticated /api/v1/health
      };

    final sw = Stopwatch()..start();
    try {
      final req = await client.getUrl(Uri.parse('$url/api/v1/health')).timeout(timeout);
      final resp = await req.close().timeout(timeout);
      final data = jsonDecode(await resp.transform(utf8.decoder).join().timeout(timeout));
      if (data is! Map || data['service'] != serviceName) return null;

      final port = (data['port'] as num?)?.toInt() ?? Uri.parse(url).port;
      final extraIps = (data['ips'] is List)
          ? (data['ips'] as List).map((e) => e.toString().trim()).where((s) => s.isNotEmpty)
          : const <String>[];
      final allUrls = <String>{
        url,
        for (final ip in extraIps) normalizeBaseUrl('$ip:$port'),
      }..remove('');

      return DiscoveredHost(
        ip: Uri.parse(url).host,
        baseUrl: url,
        hostname: (data['hostname'] ?? '').toString(),
        username: (data['username'] ?? '').toString(),
        fingerprint: seenFingerprint,
        latencyMs: sw.elapsedMilliseconds,
        allUrls: allUrls.toList(),
      );
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Broadcasts a lightweight UDP discovery packet on port 8766 and collects candidate URLs.
  static Future<List<String>> udpDiscover({Duration timeout = const Duration(milliseconds: 550)}) async {
    final urls = <String>{};
    RawDatagramSocket? sock;
    try {
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      sock.broadcastEnabled = true;
      final discPort = HyprTheme.defaultPort + 1;
      final payload = utf8.encode(discoveryMagic);

      final targets = <InternetAddress>{
        InternetAddress('255.255.255.255'),
        for (final prefix in await _localIpv4Prefixes()) InternetAddress('$prefix.255'),
      };

      final sub = sock.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = sock?.receive();
        if (dg == null) return;
        try {
          final data = jsonDecode(utf8.decode(dg.data));
          if (data is! Map || data['service'] != serviceName) return;
          final port = (data['port'] as num?)?.toInt() ?? HyprTheme.defaultPort;
          urls.add(normalizeBaseUrl('${dg.address.address}:$port'));
          if (data['ips'] is List) {
            for (final ip in data['ips'] as List) {
              final s = ip.toString().trim();
              if (s.isNotEmpty) urls.add(normalizeBaseUrl('$s:$port'));
            }
          }
        } catch (_) {}
      });

      for (final target in targets) {
        try {
          sock.send(payload, target, discPort);
        } catch (_) {}
      }
      await Future<void>.delayed(timeout);
      await sub.cancel();
    } catch (_) {
      // UDP broadcast blocked or unavailable on this interface.
    } finally {
      sock?.close();
    }
    return urls.toList();
  }

  /// Multi-phase discovery:
  /// 1. Fast probe of remembered URLs, `<hostname>.local`, and instant UDP LAN broadcast.
  /// 2. Optional `/24` subnet scan fallback (for networks that drop UDP broadcasts).
  static Future<List<DiscoveredHost>> scan({
    String? hint,
    Iterable<String> knownUrls = const [],
    String hostname = '',
    String? matchFingerprint,
    bool deepScan = true,
  }) async {
    final found = <String, DiscoveredHost>{};
    final probed = <String>{};

    Future<bool> probeBatch(Iterable<String> rawUrls, Duration timeout) async {
      final batch = <String>[];
      for (final raw in rawUrls) {
        final norm = normalizeBaseUrl(raw);
        if (norm.isNotEmpty && probed.add(norm)) batch.add(norm);
      }
      if (batch.isEmpty) return false;

      final results = await Future.wait(batch.map((u) => probe(u, timeout: timeout)));
      for (final host in results) {
        if (host == null) continue;
        found[host.baseUrl] = host;
        if (matchFingerprint != null && matchFingerprint.isNotEmpty && host.fingerprint == matchFingerprint) {
          return true;
        }
      }
      return false;
    }

    List<DiscoveredHost> sortedFound() => found.values.toList()..sort((a, b) => a.latencyMs.compareTo(b.latencyMs));

    // Phase 1: remembered addresses + mDNS .local + instant UDP discovery
    final udpFuture = udpDiscover();
    final quickCandidates = <String>[
      if (hint != null && hint.trim().isNotEmpty) hint,
      ...knownUrls,
      if (hostname.trim().isNotEmpty) '${hostname.trim()}.local:${HyprTheme.defaultPort}',
    ];
    if (await probeBatch(quickCandidates, const Duration(milliseconds: 900))) {
      return sortedFound();
    }

    final udpUrls = await udpFuture;
    if (await probeBatch(udpUrls, const Duration(milliseconds: 900)) || !deepScan) {
      return sortedFound();
    }

    // Phase 2: /24 subnet scan on all active IPv4 interfaces
    final prefixes = await _localIpv4Prefixes();
    final ips = <String>[
      for (final p in prefixes)
        for (var i = 1; i < 255; i++) '$p.$i:${HyprTheme.defaultPort}',
    ];
    for (var i = 0; i < ips.length; i += 48) {
      final slice = ips.sublist(i, (i + 48).clamp(0, ips.length));
      if (await probeBatch(slice, const Duration(milliseconds: 550))) break;
    }
    return sortedFound();
  }

  static Future<Set<String>> _localIpv4Prefixes() async {
    final prefixes = <String>{};
    try {
      for (final iface in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final addr in iface.addresses) {
          final parts = addr.address.split('.');
          if (parts.length == 4 && !addr.isLoopback) {
            prefixes.add('${parts[0]}.${parts[1]}.${parts[2]}');
          }
        }
      }
    } catch (_) {}
    return prefixes;
  }
}
