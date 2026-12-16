import 'dart:convert';
import 'dart:typed_data';

const _crlfCrlf = [13, 10, 13, 10];
const _maxFrameBytes = 16 * 1024 * 1024;
const _maxHeaderBytes = 64 * 1024;
final _contentLengthRe = RegExp(r'content-length:\s*(\d+)', caseSensitive: false);

/// Parses a multipart MJPEG byte stream into individual complete JPEG frames.
Stream<Uint8List> parseMjpegStream(Stream<List<int>> chunks) async* {
  final pending = BytesBuilder(copy: false);
  int? expectedFrameLen;

  await for (final chunk in chunks) {
    if (chunk.isEmpty) continue;
    pending.add(chunk);

    // Avoid O(N^2) re-copying while accumulating a known frame body that is not yet complete.
    if (expectedFrameLen != null && pending.length < expectedFrameLen) {
      continue;
    }

    final data = pending.takeBytes();
    var offset = 0;
    expectedFrameLen = null;

    while (offset < data.length) {
      final headerEnd = _indexOfSeq(data, offset, _crlfCrlf);
      if (headerEnd < 0) {
        if (data.length - offset > _maxHeaderBytes) {
          throw const FormatException('MJPEG header exceeds size limit');
        }
        break;
      }
      if (headerEnd - offset > _maxHeaderBytes) {
        throw const FormatException('MJPEG header exceeds size limit');
      }

      final headerStr = ascii.decode(Uint8List.sublistView(data, offset, headerEnd), allowInvalid: true);
      final lenMatch = _contentLengthRe.firstMatch(headerStr);
      if (lenMatch == null) {
        offset = headerEnd + 4;
        continue;
      }

      final frameLen = int.tryParse(lenMatch.group(1) ?? '') ?? 0;
      final bodyStart = headerEnd + 4;
      if (frameLen > _maxFrameBytes) {
        throw const FormatException('MJPEG frame exceeds size limit');
      }
      if (frameLen <= 0) {
        offset = bodyStart;
        continue;
      }
      final bodyEnd = bodyStart + frameLen;
      if (bodyEnd > data.length) {
        expectedFrameLen = bodyEnd - offset;
        break;
      }

      yield Uint8List.fromList(Uint8List.sublistView(data, bodyStart, bodyEnd));
      offset = bodyEnd;
      if (offset + 2 <= data.length && data[offset] == 13 && data[offset + 1] == 10) {
        offset += 2;
      }
    }

    if (offset < data.length) {
      pending.add(Uint8List.sublistView(data, offset));
    }
  }
}

int _indexOfSeq(Uint8List data, int start, List<int> seq) {
  final limit = data.length - seq.length;
  for (var i = start; i <= limit; i++) {
    var match = true;
    for (var j = 0; j < seq.length; j++) {
      if (data[i + j] != seq[j]) {
        match = false;
        break;
      }
    }
    if (match) return i;
  }
  return -1;
}
