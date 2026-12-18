import 'dart:convert';
import 'dart:io';

class ScrcpyOptions {
  bool stayAwake = true;
  bool screenOff = false;
  bool noAudio = false;
  bool alwaysOnTop = false;
  bool record = false;

  /// 0 = original resolution
  int maxSize = 0;
}

class ScrcpyService {
  ScrcpyService(this.dir);
  final String dir;

  final Map<String, Process> _procs = {};

  String get exePath => '$dir${Platform.pathSeparator}scrcpy.exe';
  bool get available => dir.isNotEmpty && File(exePath).existsSync();

  bool isRunning(String key) => _procs.containsKey(key);

  Future<void> start({
    required String key,
    required String serial,
    required String title,
    required ScrcpyOptions o,
    String? recordPath,
    required void Function(int code, String err) onExit,
  }) async {
    final args = <String>[
      '--serial=$serial',
      '--window-title=$title',
      if (o.stayAwake) '--stay-awake',
      if (o.screenOff) '--turn-screen-off',
      if (o.noAudio) '--no-audio',
      if (o.alwaysOnTop) '--always-on-top',
      if (o.maxSize > 0) '--max-size=${o.maxSize}',
      if (recordPath != null) '--record=$recordPath',
    ];
    final p = await Process.start(exePath, args, workingDirectory: dir);
    _procs[key] = p;

    final lines = <String>[];
    void keep(String chunk) {
      for (final l in LineSplitter.split(chunk)) {
        if (l.trim().isEmpty) continue;
        lines.add(l.trim());
        if (lines.length > 6) lines.removeAt(0);
      }
    }

    p.stdout.transform(utf8.decoder).listen(keep);
    p.stderr.transform(utf8.decoder).listen(keep);
    p.exitCode.then((code) {
      _procs.remove(key);
      final err = lines.where((l) => l.startsWith('ERROR')).join('\n');
      onExit(code, err);
    });
  }

  void stop(String key) => _procs[key]?.kill();

  void stopAll() {
    for (final p in _procs.values) {
      p.kill();
    }
  }
}
