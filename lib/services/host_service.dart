import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'input_injector.dart';

/// Shares this PC's screen (MJPEG via bundled ffmpeg) and accepts mouse/keyboard
/// from the Beacon IV phone app. Protected by a PIN.
class HostService extends ChangeNotifier {
  static const port = 8765;
  static const discoveryPort = 8766;
  static final _sep = Platform.pathSeparator;

  late final String ffmpegPath = () {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    return '$exeDir${_sep}ffmpeg${_sep}ffmpeg.exe';
  }();

  final InputInjector input = InputInjector();

  HttpServer? _server;
  RawDatagramSocket? _udp;
  Timer? _beacon;
  final Set<Process> _procs = {};
  final Map<String, int> _fails = {};

  bool running = false;
  String? error;
  String pin = '';
  List<String> ips = [];
  int viewers = 0;
  int controllers = 0;

  bool get ffmpegAvailable => File(ffmpegPath).existsSync();

  File get _pinFile {
    final base = Platform.environment['APPDATA'] ?? Directory.current.path;
    return File('$base${_sep}BeaconIV$_sep' 'pin.txt');
  }

  Future<void> init() async {
    try {
      if (await _pinFile.exists()) {
        final t = (await _pinFile.readAsString()).trim();
        if (RegExp(r'^\d{6}$').hasMatch(t)) pin = t;
      }
    } catch (_) {}
    if (pin.isEmpty) await newPin();
    await refreshIps();
  }

  Future<void> newPin() async {
    pin = (Random.secure().nextInt(900000) + 100000).toString();
    try {
      await _pinFile.parent.create(recursive: true);
      await _pinFile.writeAsString(pin);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> refreshIps() async {
    final list = <String>[];
    try {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          if (!a.isLoopback && !a.address.startsWith('169.254.')) list.add(a.address);
        }
      }
    } catch (_) {}
    ips = list;
    notifyListeners();
  }

  Future<void> start() async {
    if (running) return;
    error = null;
    if (!ffmpegAvailable) {
      error = 'ffmpeg.exe not found at:\n$ffmpegPath\nUse the build from GitHub Actions.';
      notifyListeners();
      return;
    }
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    } catch (e) {
      error = 'Could not open port $port: $e';
      notifyListeners();
      return;
    }
    running = true;
    _server!.listen(_handle, onError: (_) {});
    await refreshIps();
    await _startBeacon();
    notifyListeners();
  }

  Future<void> stop() async {
    _beacon?.cancel();
    _udp?.close();
    _udp = null;
    for (final p in _procs.toList()) {
      p.kill();
    }
    _procs.clear();
    await _server?.close(force: true);
    _server = null;
    input.releaseAll();
    running = false;
    viewers = 0;
    controllers = 0;
    notifyListeners();
  }

  // ---------- LAN discovery ----------

  Future<void> _startBeacon() async {
    try {
      _udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      _udp!.broadcastEnabled = true;
    } catch (_) {
      return;
    }
    void send() {
      final data = utf8.encode('BEACON4|${Platform.localHostname}|$port');
      final targets = <String>{'255.255.255.255'};
      for (final ip in ips) {
        final p = ip.split('.');
        if (p.length == 4) targets.add('${p[0]}.${p[1]}.${p[2]}.255');
      }
      for (final t in targets) {
        try {
          _udp?.send(data, InternetAddress(t), discoveryPort);
        } catch (_) {}
      }
    }

    send();
    _beacon = Timer.periodic(const Duration(seconds: 2), (_) => send());
  }

  // ---------- HTTP ----------

  Future<void> _handle(HttpRequest req) async {
    final remote = req.connectionInfo?.remoteAddress.address ?? '?';
    if ((_fails[remote] ?? 0) >= 8) {
      req.response.statusCode = 429;
      await req.response.close();
      return;
    }
    if (req.uri.queryParameters['pin'] != pin) {
      _fails[remote] = (_fails[remote] ?? 0) + 1;
      req.response.statusCode = 403;
      await req.response.close();
      return;
    }
    _fails.remove(remote);

    switch (req.uri.path) {
      case '/info':
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'name': Platform.localHostname,
          'w': input.screenW,
          'h': input.screenH,
        }));
        await req.response.close();
        break;
      case '/stream':
        await _stream(req);
        break;
      case '/ctl':
        if (WebSocketTransformer.isUpgradeRequest(req)) {
          final ws = await WebSocketTransformer.upgrade(req);
          _control(ws);
        } else {
          req.response.statusCode = 400;
          await req.response.close();
        }
        break;
      default:
        req.response.statusCode = 404;
        await req.response.close();
    }
  }

  Future<void> _stream(HttpRequest req) async {
    final q = req.uri.queryParameters;
    final w = (int.tryParse(q['w'] ?? '') ?? 1280).clamp(480, 1920);
    final fps = (int.tryParse(q['fps'] ?? '') ?? 24).clamp(5, 60);
    final qv = (int.tryParse(q['q'] ?? '') ?? 7).clamp(2, 25);

    if (_procs.length >= 2) {
      req.response.statusCode = 503;
      await req.response.close();
      return;
    }

    final args = <String>[
      '-hide_banner',
      '-loglevel', 'error',
      '-fflags', 'nobuffer',
      '-flags', 'low_delay',
      '-f', 'gdigrab',
      '-framerate', '$fps',
      '-offset_x', '0',
      '-offset_y', '0',
      '-video_size', '${input.screenW}x${input.screenH}',
      '-draw_mouse', '1',
      '-i', 'desktop',
      '-vf', 'scale=$w:-2:flags=fast_bilinear',
      '-c:v', 'mjpeg',
      '-q:v', '$qv',
      '-pix_fmt', 'yuvj420p',
      '-f', 'mpjpeg',
      'pipe:1',
    ];

    Process p;
    try {
      p = await Process.start(ffmpegPath, args);
    } catch (_) {
      req.response.statusCode = 500;
      await req.response.close();
      return;
    }
    _procs.add(p);
    viewers++;
    notifyListeners();
    unawaited(p.stderr.drain<void>());

    req.response.bufferOutput = false;
    req.response.headers.contentType = ContentType('multipart', 'x-mixed-replace',
        parameters: {'boundary': 'ffmpeg'});
    try {
      await req.response.addStream(p.stdout);
    } catch (_) {
      // client went away
    } finally {
      p.kill();
      _procs.remove(p);
      viewers = max(0, viewers - 1);
      try {
        await req.response.close();
      } catch (_) {}
      notifyListeners();
    }
  }

  // ---------- control channel ----------

  void _control(WebSocket ws) {
    controllers++;
    notifyListeners();
    ws.listen(
      (data) {
        try {
          if (data is! String) return;
          _apply(jsonDecode(data) as Map<String, dynamic>);
        } catch (_) {}
      },
      onDone: () {
        controllers = max(0, controllers - 1);
        input.releaseAll();
        notifyListeners();
      },
      onError: (_) {},
      cancelOnError: true,
    );
  }

  void _apply(Map<String, dynamic> m) {
    switch (m['a']) {
      case 'move':
        input.moveNorm((m['x'] as num).toDouble(), (m['y'] as num).toDouble());
        break;
      case 'down':
        input.mouseDown(m['b'] == 'r');
        break;
      case 'up':
        input.mouseUp(m['b'] == 'r');
        break;
      case 'click':
        input.click(m['b'] == 'r');
        break;
      case 'scroll':
        input.wheel((m['d'] as num).toInt());
        break;
      case 'key':
        input.keyTap((m['vk'] as num).toInt());
        break;
      case 'combo':
        input.combo((m['vks'] as List).map((e) => (e as num).toInt()).toList());
        break;
      case 'text':
        input.typeText(m['s'] as String);
        break;
    }
  }
}
