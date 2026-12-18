import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// Reads an MJPEG HTTP stream and hands out each complete JPEG.
/// JPEG data never contains FFD9 inside entropy-coded data, so scanning for
/// FFD8..FFD9 is a safe, fast way to split frames.
class MjpegClient {
  MjpegClient(this.url);
  final Uri url;

  HttpClient? _http;
  StreamSubscription<List<int>>? _sub;
  bool _stopped = false;

  Future<void> start({
    required void Function(Uint8List jpeg) onFrame,
    required void Function(String message) onError,
  }) async {
    try {
      _http = HttpClient()..connectionTimeout = const Duration(seconds: 6);
      final req = await _http!.getUrl(url);
      final res = await req.close();
      if (res.statusCode != 200) {
        onError(res.statusCode == 403
            ? 'Wrong PIN'
            : res.statusCode == 429
                ? 'Too many wrong PINs, wait a minute'
                : 'PC refused the stream (${res.statusCode})');
        return;
      }

      var buf = Uint8List(1 << 20);
      var len = 0;
      var scanned = 0;
      var start = -1;

      _sub = res.listen(
        (chunk) {
          if (_stopped) return;
          if (len + chunk.length > buf.length) {
            final bigger = Uint8List((len + chunk.length) * 2);
            bigger.setRange(0, len, buf);
            buf = bigger;
          }
          buf.setRange(len, len + chunk.length, chunk);
          len += chunk.length;

          var i = scanned;
          while (i < len - 1) {
            if (start < 0) {
              if (buf[i] == 0xFF && buf[i + 1] == 0xD8) {
                start = i;
                i += 2;
              } else {
                i++;
              }
            } else if (buf[i] == 0xFF && buf[i + 1] == 0xD9) {
              onFrame(Uint8List.fromList(buf.sublist(start, i + 2)));
              final rest = len - (i + 2);
              buf.setRange(0, rest, buf, i + 2);
              len = rest;
              start = -1;
              i = 0;
            } else {
              i++;
            }
          }

          // Drop bytes we no longer need so the buffer stays small.
          final keep = start >= 0 ? start : i;
          if (keep > 0) {
            final rest = len - keep;
            buf.setRange(0, rest, buf, keep);
            len = rest;
            i -= keep;
            if (start >= 0) start = 0;
          }
          scanned = i;
        },
        onError: (_) {
          if (!_stopped) onError('Stream interrupted');
        },
        onDone: () {
          if (!_stopped) onError('Stream ended');
        },
        cancelOnError: true,
      );
    } catch (_) {
      if (!_stopped) onError('Cannot reach the PC. Check the IP, that sharing is on, and the same Wi-Fi.');
    }
  }

  void stop() {
    _stopped = true;
    _sub?.cancel();
    _http?.close(force: true);
  }
}
