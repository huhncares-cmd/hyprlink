import 'dart:convert';
import 'dart:typed_data';

const _crlfCrlf = [13, 10, 13, 10];
const _maxFrameBytes = 16 * 1024 * 1024;
const _maxHeaderBytes = 64 * 1024;
final _contentLengthRe = RegExp(r'content-length:\s*(\d+)', caseSensitive: false);

/// Parses a multipart MJPEG byte stream into individual complete JPEG frames.
Stream<Uint8List> parseMjpegStream(Stream<List<int>> chunks) async* {
  final buf = BytesBuilder(copy: false);
  var data = Uint8List(0);
  var offset = 0;

  await for (final chunk in chunks) {
    if (offset == 0 && data.isEmpty) {
      buf.add(chunk);
    } else {
      final rem = data.length - offset;
      if (rem > 0) buf.add(Uint8List.sublistView(data, offset));
      buf.add(chunk);
      offset = 0;
    }
    data = buf.takeBytes();

    while (true) {
      final headerEnd = _indexOfSeq(data, offset, _crlfCrlf);
      if (headerEnd < 0) {
        if (data.length - offset > _maxHeaderBytes) {
          throw const FormatException('MJPEG header exceeds size limit');
        }
        break;
      }

      final headerStr = ascii.decode(Uint8List.sublistView(data, offset, headerEnd), allowInvalid: true);
      final lenMatch = _contentLengthRe.firstMatch(headerStr);
      if (lenMatch == null) {
        offset = headerEnd + 4;
        continue;
      }

      final frameLen = int.tryParse(lenMatch.group(1) ?? '') ?? 0;
      final bodyStart = headerEnd + 4;
      final bodyEnd = bodyStart + frameLen;
      if (frameLen <= 0 || frameLen > _maxFrameBytes) {
        offset = bodyStart;
        continue;
      }
      if (bodyEnd > data.length) break;

      yield Uint8List.fromList(Uint8List.sublistView(data, bodyStart, bodyEnd));
      offset = bodyEnd;
      if (offset + 2 <= data.length && data[offset] == 13 && data[offset + 1] == 10) {
        offset += 2;
      }
    }

    if (offset >= data.length) {
      data = Uint8List(0);
      offset = 0;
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
