import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/hypr_models.dart';
import '../theme/hypr_theme.dart';
import 'sha256.dart';

/// Multi-phase LAN discovery for hyprlink-desktop hosts (remembered URLs, UDP broadcast, /24 fallback).
class HostDiscovery {
  static const serviceName = 'quickshell-ai-mobile-bridge';
  static const discoveryMagic = 'HYPRLINK_DISCOVER';
  static const int _maxHealthBytes = 16 * 1024;
  static const int _maxIpsPerResponse = 8;
  static const int _maxTotalUdpUrls = 16;

  static final RegExp _ipv4Re = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$');

  /// Returns true only for local/private LAN IP literals (RFC1918, CGNAT, link-local, IPv6 ULA/link-local).
  static bool isAllowedLanIp(String raw) {
    final ip = raw.trim().split('%').first;
    if (ip.isEmpty || ip.length > 64) return false;
    final m = _ipv4Re.firstMatch(ip);
    if (m != null) {
      final a = int.tryParse(m.group(1)!) ?? -1;
      final b = int.tryParse(m.group(2)!) ?? -1;
      final c = int.tryParse(m.group(3)!) ?? -1;
      final d = int.tryParse(m.group(4)!) ?? -1;
      if (a < 0 || a > 255 || b < 0 || b > 255 || c < 0 || c > 255 || d < 0 || d > 255) return false;
      return a == 10 ||
          (a == 172 && b >= 16 && b <= 31) ||
          (a == 192 && b == 168) ||
          (a == 100 && b >= 64 && b <= 127) ||
          (a == 169 && b == 254);
    }
    if (ip.contains(':')) {
      final lower = ip.toLowerCase();
      if (!RegExp(r'^[0-9a-f:]+$').hasMatch(lower)) return false;
      final first = lower.split(':').first;
      if (first.isNotEmpty && first.length <= 4) {
        final v = int.tryParse(first, radix: 16);
        if (v == null) return false;
        return (v & 0xFE00) == 0xFC00 || (v & 0xFFC0) == 0xFE80;
      }
    }
    return false;
  }

  static Future<String> _readLimitedUtf8(HttpClientResponse resp, int maxBytes, Duration timeout) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in resp.timeout(timeout)) {
      if (builder.length + chunk.length > maxBytes) {
        throw const HttpException('Health response too large');
      }
      builder.add(chunk);
    }
    return utf8.decode(builder.takeBytes(), allowMalformed: false);
  }

  static String normalizeBaseUrl(String raw) {
    var url = raw.trim();
    if (url.isEmpty) return '';
    // Support bare unbracketed IPv6 literals (e.g. "fd00::1" or "fe80::1%wlan0")
    if (!url.contains('://') && !url.startsWith('[') && ':'.allMatches(url).length >= 2) {
      final cleanIp = url.split('%').first.trim();
      if (cleanIp.isEmpty) return '';
      url = 'https://[$cleanIp]';
    } else {
      url = url.replaceFirst(RegExp(r'^https?://', caseSensitive: false), 'https://');
      if (!url.startsWith('https://')) url = 'https://$url';
    }
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return '';
    final host = uri.host.split('%').first.trim();
    if (host.isEmpty) return '';
    final port = uri.hasPort ? uri.port : HyprTheme.defaultPort;
    if (port < 1 || port > 65535) return '';
    final formattedHost = host.contains(':') ? '[$host]' : host;
    return 'https://$formattedHost:$port';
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
      req.followRedirects = false;
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        return null;
      }
      final data = jsonDecode(await _readLimitedUtf8(resp, _maxHealthBytes, timeout));
      if (data is! Map || data['service'] != serviceName) return null;

      final rawPort = (data['port'] as num?)?.toInt() ?? Uri.parse(url).port;
      final port = (rawPort >= 1 && rawPort <= 65535) ? rawPort : Uri.parse(url).port;
      final extraIps = (data['ips'] is List)
          ? (data['ips'] as List)
              .map((e) => e.toString().trim().split('%').first)
              .where((s) => s.isNotEmpty && isAllowedLanIp(s))
              .take(_maxIpsPerResponse)
          : const <String>[];
      final allUrls = <String>{
        url,
        for (final ip in extraIps) normalizeBaseUrl(ip.contains(':') ? '[$ip]:$port' : '$ip:$port'),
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
        if (event != RawSocketEvent.read || urls.length >= _maxTotalUdpUrls) return;
        final dg = sock?.receive();
        if (dg == null || dg.data.length > 2048) return;
        try {
          final data = jsonDecode(utf8.decode(dg.data));
          if (data is! Map || data['service'] != serviceName) return;
          final port = (data['port'] as num?)?.toInt() ?? HyprTheme.defaultPort;
          if (port < 1 || port > 65535) return;
          final senderIp = dg.address.address.split('%').first;
          if (isAllowedLanIp(senderIp) && urls.length < _maxTotalUdpUrls) {
            final u = normalizeBaseUrl(senderIp.contains(':') ? '[$senderIp]:$port' : '$senderIp:$port');
            if (u.isNotEmpty) urls.add(u);
          }
          if (data['ips'] is List) {
            var count = 0;
            for (final ip in data['ips'] as List) {
              if (count >= _maxIpsPerResponse || urls.length >= _maxTotalUdpUrls) break;
              final s = ip.toString().trim().split('%').first;
              if (s.isNotEmpty && isAllowedLanIp(s)) {
                final u = normalizeBaseUrl(s.contains(':') ? '[$s]:$port' : '$s:$port');
                if (u.isNotEmpty) {
                  urls.add(u);
                  count++;
                }
              }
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
          if (parts.length != 4 || addr.isLoopback) continue;
          final a = int.tryParse(parts[0]) ?? -1;
          final b = int.tryParse(parts[1]) ?? -1;
          // Restrict automatic /24 subnet scans strictly to RFC1918 private LAN ranges
          // (never scan cellular CGNAT 100.64.0.0/10 or public IPv4 space).
          final isRfc1918 = a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168);
          if (isRfc1918) {
            prefixes.add('${parts[0]}.${parts[1]}.${parts[2]}');
          }
        }
      }
    } catch (_) {}
    return prefixes;
  }
}
