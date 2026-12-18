import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'mjpeg_client.dart';

class Preset {
  const Preset(this.name, this.w, this.fps, this.q);
  final String name;
  final int w;
  final int fps;
  final int q;
}

const presets = [
  Preset('Lite', 800, 20, 11),
  Preset('Smooth', 960, 30, 9),
  Preset('Balanced', 1280, 24, 7),
  Preset('Sharp', 1600, 15, 4),
];

class ViewerPage extends StatefulWidget {
  const ViewerPage({super.key, required this.host, required this.port, required this.pin});
  final String host;
  final int port;
  final String pin;

  @override
  State<ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends State<ViewerPage> {
  ui.Image? _img;
  String _status = 'Connecting...';
  Preset _preset = presets[2];
  bool _barOpen = false;
  int _fps = 0;
  int _frames = 0;

  MjpegClient? _client;
  WebSocket? _ws;
  Timer? _retry;
  Timer? _fpsTimer;
  bool _disposed = false;

  // frame decoding: always show the newest frame, skip stale ones
  Uint8List? _pending;
  bool _decoding = false;

  Size _viewSize = Size.zero;

  // touch state
  final Map<int, Offset> _ptrs = {};
  Offset? _downPos;
  bool _moved = false;
  bool _dragging = false;
  bool _twoFinger = false;
  bool _longPressed = false;
  double _lastScrollY = 0;
  Timer? _longPressTimer;
  int _lastMoveSent = 0;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _fpsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _fps = _frames;
        _frames = 0;
      });
    });
    _connect();
  }

  @override
  void dispose() {
    _disposed = true;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _retry?.cancel();
    _fpsTimer?.cancel();
    _longPressTimer?.cancel();
    _client?.stop();
    _ws?.close();
    _img?.dispose();
    super.dispose();
  }

  // ---------- connection ----------

  Future<void> _connect() async {
    _retry?.cancel();
    _client?.stop();
    await _ws?.close();
    _ws = null;
    if (_disposed) return;
    setState(() => _status = 'Connecting...');

    final base = '${widget.host}:${widget.port}';
    try {
      _ws = await WebSocket.connect('ws://$base/ctl?pin=${widget.pin}')
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      _fail('Could not connect. Check the address, PIN, that sharing is on, and the same Wi-Fi.');
      return;
    }
    if (_disposed) {
      _ws?.close();
      return;
    }

    final p = _preset;
    final url = Uri.parse(
        'http://$base/stream?pin=${widget.pin}&w=${p.w}&fps=${p.fps}&q=${p.q}');
    _client = MjpegClient(url);
    _client!.start(onFrame: _onFrame, onError: _fail);
  }

  void _fail(String message) {
    if (_disposed) return;
    setState(() => _status = '$message\nRetrying...');
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 3), _connect);
  }

  void _send(Map<String, dynamic> m) {
    final ws = _ws;
    if (ws != null && ws.readyState == WebSocket.open) ws.add(jsonEncode(m));
  }

  // ---------- video ----------

  void _onFrame(Uint8List jpeg) {
    _pending = jpeg;
    if (!_decoding) _decodeLoop();
  }

  Future<void> _decodeLoop() async {
    _decoding = true;
    while (_pending != null && !_disposed) {
      final bytes = _pending!;
      _pending = null;
      try {
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        codec.dispose();
        if (_disposed) {
          frame.image.dispose();
          break;
        }
        final old = _img;
        setState(() => _img = frame.image);
        _frames++;
        if (old != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
        }
      } catch (_) {}
    }
    _decoding = false;
  }

  // ---------- touch -> mouse ----------

  Offset _norm(Offset p) {
    final img = _img;
    final size = _viewSize;
    if (img == null || size.isEmpty) return const Offset(0.5, 0.5);
    final ia = img.width / img.height;
    final va = size.width / size.height;
    double dw, dh;
    if (va > ia) {
      dh = size.height;
      dw = dh * ia;
    } else {
      dw = size.width;
      dh = dw / ia;
    }
    final ox = (size.width - dw) / 2;
    final oy = (size.height - dh) / 2;
    return Offset(((p.dx - ox) / dw).clamp(0.0, 1.0), ((p.dy - oy) / dh).clamp(0.0, 1.0));
  }

  void _sendMove(Offset local, {bool force = false}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - _lastMoveSent < 14) return;
    _lastMoveSent = now;
    final n = _norm(local);
    _send({'a': 'move', 'x': n.dx, 'y': n.dy});
  }

  void _onDown(PointerDownEvent e) {
    _ptrs[e.pointer] = e.localPosition;
    if (_ptrs.length == 1) {
      _downPos = e.localPosition;
      _moved = false;
      _dragging = false;
      _twoFinger = false;
      _longPressed = false;
      _sendMove(e.localPosition, force: true);
      _longPressTimer?.cancel();
      _longPressTimer = Timer(const Duration(milliseconds: 500), () {
        if (!_moved && _ptrs.length == 1) {
          _longPressed = true;
          _send({'a': 'click', 'b': 'r'});
          HapticFeedback.mediumImpact();
        }
      });
    } else {
      _longPressTimer?.cancel();
      if (_dragging) {
        _send({'a': 'up', 'b': 'l'});
        _dragging = false;
      }
      _twoFinger = true;
      _lastScrollY = _avgY();
    }
  }

  double _avgY() {
    if (_ptrs.isEmpty) return 0;
    return _ptrs.values.map((o) => o.dy).reduce((a, b) => a + b) / _ptrs.length;
  }

  void _onMove(PointerMoveEvent e) {
    if (!_ptrs.containsKey(e.pointer)) return;
    _ptrs[e.pointer] = e.localPosition;
    if (_ptrs.length >= 2) {
      final y = _avgY();
      final dy = y - _lastScrollY;
      if (dy.abs() > 14) {
        _send({'a': 'scroll', 'd': dy > 0 ? 120 : -120});
        _lastScrollY = y;
      }
      return;
    }
    if (_twoFinger || _longPressed) return;
    final down = _downPos;
    if (down == null) return;
    if (!_moved && (e.localPosition - down).distance > 10) {
      _moved = true;
      _longPressTimer?.cancel();
      _sendMove(down, force: true);
      _send({'a': 'down', 'b': 'l'});
      _dragging = true;
    }
    if (_dragging) _sendMove(e.localPosition);
  }

  void _onUp(PointerUpEvent e) {
    _ptrs.remove(e.pointer);
    if (_ptrs.isNotEmpty) return;
    _longPressTimer?.cancel();
    if (_dragging) {
      _sendMove(e.localPosition, force: true);
      _send({'a': 'up', 'b': 'l'});
    } else if (!_moved && !_twoFinger && !_longPressed && _downPos != null) {
      _sendMove(_downPos!, force: true);
      _send({'a': 'click', 'b': 'l'});
    }
    _dragging = false;
    _twoFinger = false;
  }

  void _onCancel(PointerCancelEvent e) {
    _ptrs.remove(e.pointer);
    if (_ptrs.isEmpty) {
      _longPressTimer?.cancel();
      if (_dragging) _send({'a': 'up', 'b': 'l'});
      _dragging = false;
      _twoFinger = false;
    }
  }

  // ---------- keyboard + quality ----------

  void _openKeyboard() {
    final ctrl = TextEditingController();
    var prev = '';
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        Widget key(String label, int vk) =>
            ActionChip(label: Text(label), onPressed: () => _send({'a': 'key', 'vk': vk}));
        Widget combo(String label, List<int> vks) =>
            ActionChip(label: Text(label), onPressed: () => _send({'a': 'combo', 'vks': vks}));
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: ctrl,
                  autofocus: true,
                  decoration: const InputDecoration(hintText: 'Type here, it goes to the PC'),
                  onChanged: (t) {
                    if (t.length > prev.length && t.startsWith(prev)) {
                      _send({'a': 'text', 's': t.substring(prev.length)});
                    } else if (t.length < prev.length) {
                      for (var i = 0; i < prev.length - t.length; i++) {
                        _send({'a': 'key', 'vk': 8});
                      }
                    } else if (t != prev) {
                      _send({'a': 'text', 's': t});
                    }
                    prev = t;
                    if (t.length > 60) {
                      ctrl.clear();
                      prev = '';
                    }
                  },
                  onSubmitted: (_) => _send({'a': 'key', 'vk': 13}),
                ),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 0, children: [
                  key('Enter', 13),
                  key('Backspace', 8),
                  key('Esc', 27),
                  key('Tab', 9),
                  key('Space', 32),
                  key('Del', 46),
                  key('Home', 36),
                  key('End', 35),
                  key('PgUp', 33),
                  key('PgDn', 34),
                  key('Left', 37),
                  key('Up', 38),
                  key('Right', 39),
                  key('Down', 40),
                  key('Win', 91),
                  combo('Alt+Tab', [18, 9]),
                  combo('Win+D', [91, 68]),
                  combo('Alt+F4', [18, 115]),
                  combo('Ctrl+C', [17, 67]),
                  combo('Ctrl+V', [17, 86]),
                  combo('Ctrl+A', [17, 65]),
                  combo('Ctrl+Z', [17, 90]),
                ]),
              ],
            ),
          ),
        );
      },
    ).whenComplete(ctrl.dispose);
  }

  void _openQuality() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('Video quality', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
            for (final p in presets)
              ListTile(
                title: Text(p.name),
                subtitle: Text('${p.w}px wide, ${p.fps} fps'),
                trailing: p == _preset ? const Icon(Icons.check) : null,
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => _preset = p);
                  _connect();
                },
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Text('Laggy? Pick Lite or Smooth. Want it crisp? Pick Sharp.',
                  style: TextStyle(color: Colors.grey)),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- build ----------

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            LayoutBuilder(builder: (context, c) {
              _viewSize = Size(c.maxWidth, c.maxHeight);
              return Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: _onDown,
                onPointerMove: _onMove,
                onPointerUp: _onUp,
                onPointerCancel: _onCancel,
                child: SizedBox.expand(
                  child: _img == null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(_status,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white70)),
                          ),
                        )
                      : RawImage(
                          image: _img,
                          fit: BoxFit.contain,
                          filterQuality: FilterQuality.low,
                        ),
                ),
              );
            }),
            Positioned(
              top: 6,
              right: 6,
              child: SafeArea(
                child: Material(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(24),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_barOpen) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text('$_fps fps',
                              style: const TextStyle(color: Colors.white70, fontSize: 12)),
                        ),
                        IconButton(
                            tooltip: 'Keyboard',
                            onPressed: _openKeyboard,
                            icon: const Icon(Icons.keyboard, color: Colors.white)),
                        IconButton(
                            tooltip: 'Quality',
                            onPressed: _openQuality,
                            icon: const Icon(Icons.tune, color: Colors.white)),
                        IconButton(
                            tooltip: 'Disconnect',
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close, color: Colors.white)),
                      ],
                      IconButton(
                        tooltip: 'Menu',
                        onPressed: () => setState(() => _barOpen = !_barOpen),
                        icon: Icon(_barOpen ? Icons.chevron_right : Icons.menu,
                            color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
