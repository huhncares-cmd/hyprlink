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
      expect(state.sessions, hasLength(1));
      expect(state.history.single.isUser, isTrue);
      expect(state.history.single.steps.single.title, 'Run command');
    });
  });
}
