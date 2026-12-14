import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/models/hypr_models.dart';
import 'package:hyprlink/services/host_discovery.dart';
import 'package:hyprlink/services/mjpeg_parser.dart';

void main() {
  group('HostDiscovery.normalizeBaseUrl', () {
    test('normalizes bare IPs, http URLs, trailing slashes, and api paths', () {
      expect(HostDiscovery.normalizeBaseUrl('192.168.1.20'), 'https://192.168.1.20:8765');
      expect(HostDiscovery.normalizeBaseUrl('http://10.0.0.5:9000/'), 'https://10.0.0.5:9000');
      expect(HostDiscovery.normalizeBaseUrl('https://host.local:8765/api/v1'), 'https://host.local:8765');
      expect(HostDiscovery.normalizeBaseUrl('   '), '');
    });
  });

  group('parseMjpegStream', () {
    test('extracts multiple complete JPEG frames split across arbitrary chunks', () async {
      final frame1 = Uint8List.fromList([0xFF, 0xD8, 0x01, 0x02, 0xFF, 0xD9]);
      final frame2 = Uint8List.fromList([0xFF, 0xD8, 0xAA, 0xBB, 0xCC, 0xFF, 0xD9]);
      final payload = BytesBuilder()
        ..add(ascii.encode('--frame\r\nContent-Type: image/jpeg\r\nContent-Length: ${frame1.length}\r\n\r\n'))
        ..add(frame1)
        ..add(ascii.encode('\r\n--frame\r\nContent-Type: image/jpeg\r\nContent-Length: ${frame2.length}\r\n\r\n'))
        ..add(frame2)
        ..add(ascii.encode('\r\n'));

      final bytes = payload.takeBytes();
      // Feed in tiny 7-byte slices to stress header + body reassembly across chunk boundaries.
      final chunks = <List<int>>[];
      for (var i = 0; i < bytes.length; i += 7) {
        chunks.add(bytes.sublist(i, (i + 7).clamp(0, bytes.length)));
      }

      final frames = await parseMjpegStream(Stream<List<int>>.fromIterable(chunks)).toList();
      expect(frames, hasLength(2));
      expect(frames[0], equals(frame1));
      expect(frames[1], equals(frame2));
    });
  });

  group('HyprAiState models', () {
    test('parses config, history, steps, and sessions safely', () {
      final state = HyprAiState.fromJson({
        'busy': true,
        'config': {'provider': 'gemini', 'model': 'gemini-2.5-pro', 'screen_context': false},
        'session': {'id': 'abc', 'title': 'Debug session'},
        'sessions': [
          {'id': 'abc', 'title': 'Debug session', 'updated': 1234.5, 'preview': 'hi'},
          {'id': '', 'title': 'ignored'},
        ],
        'history': [
          {
            'role': 'user',
            'text': 'hello',
            'steps': [
              {'type': 'tool', 'title': 'Run command', 'detail': 'uname -a'}
            ],
          }
        ],
      });

      expect(state.busy, isTrue);
      expect(state.provider, 'gemini');
      expect(state.model, 'gemini-2.5-pro');
      expect(state.screenContext, isFalse);
      expect(state.memoryWrites, isFalse);
      expect(state.sessions, hasLength(1));
      expect(state.history.single.isUser, isTrue);
      expect(state.history.single.steps.single.title, 'Run command');
    });
  });

  group('QR pairing payload & AI command confirmation parsing', () {
    test('parses valid v2 QR URI and rejects malformed or unpinned URIs', () {
      const fp64 = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      const uri = 'hyprlink://pair?v=2&t=abcdefghijklmnopqrstuvwxyz1234&fp=$fp64&h=archbox&u=https%3A%2F%2F192.168.1.20%3A8765';
      final parsed = QrPairingPayload.tryParse(uri);
      expect(parsed, isNotNull);
      expect(parsed!.version, 2);
      expect(parsed.hostname, 'archbox');
      expect(parsed.urls, ['https://192.168.1.20:8765']);
      expect(parsed.fingerprint.split(':'), hasLength(32));

      // Rejects missing/short fingerprint, non-https URLs, wrong version
      expect(QrPairingPayload.tryParse('hyprlink://pair?v=1&t=abcdefghijklmnopqrstuvwxyz1234&fp=$fp64&u=https://1.2.3.4:8765'), isNull);
      expect(QrPairingPayload.tryParse('hyprlink://pair?v=2&t=short&fp=$fp64&u=https://1.2.3.4:8765'), isNull);
      expect(QrPairingPayload.tryParse('hyprlink://pair?v=2&t=abcdefghijklmnopqrstuvwxyz1234&fp=bad&u=https://1.2.3.4:8765'), isNull);
      expect(QrPairingPayload.tryParse('hyprlink://pair?v=2&t=abcdefghijklmnopqrstuvwxyz1234&fp=$fp64&u=http://1.2.3.4:8765'), isNull);
    });

    test('parses pending AI command confirmation safely', () {
      final p = PendingCommandConfirmation.fromJson({
        'id': 'req123',
        'description': 'Check kernel',
        'command': 'uname -a',
        'sha256': 'deadbeef',
        'expires_at': 1234567890,
      });
      expect(p, isNotNull);
      expect(p!.command, 'uname -a');
      expect(PendingCommandConfirmation.fromJson({'id': 'only-id'}), isNull);
    });
  });
}
