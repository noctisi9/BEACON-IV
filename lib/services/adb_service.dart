import 'dart:async';
import 'dart:convert';
import 'dart:io';

class AdbResult {
  AdbResult(this.code, this.out);
  final int code;
  final String out;
  bool get ok => code == 0;
}

class AdbService {
  AdbService(this.dir);
  final String dir;

  String get adbPath => '$dir${Platform.pathSeparator}adb.exe';
  bool get available => dir.isNotEmpty && File(adbPath).existsSync();

  /// Starts the adb server detached so it never holds our pipes open.
  Future<void> startServer() async {
    try {
      await Process.start(adbPath, ['start-server'],
          workingDirectory: dir, mode: ProcessStartMode.detached);
      await Future.delayed(const Duration(milliseconds: 1200));
    } catch (_) {}
  }

  Future<AdbResult> run(List<String> args,
      {Duration timeout = const Duration(seconds: 10)}) async {
    try {
      final p = await Process.start(adbPath, args, workingDirectory: dir);
      final so = p.stdout.transform(utf8.decoder).join();
      final se = p.stderr.transform(utf8.decoder).join();
      final code = await p.exitCode.timeout(timeout, onTimeout: () {
        p.kill();
        return -1;
      });
      const grace = Duration(seconds: 2);
      final text = (await so.timeout(grace, onTimeout: () => '')) +
          (await se.timeout(grace, onTimeout: () => ''));
      return AdbResult(code, text);
    } catch (e) {
      return AdbResult(-2, e.toString());
    }
  }

  /// serial -> state (device / offline / unauthorized)
  Future<Map<String, String>> devices() async {
    final r = await run(['devices'], timeout: const Duration(seconds: 6));
    final m = <String, String>{};
    for (final line in LineSplitter.split(r.out)) {
      final t = line.trim();
      if (t.isEmpty || t.startsWith('List of') || t.startsWith('*')) continue;
      final parts = t.split(RegExp(r'\s+'));
      if (parts.length >= 2) m[parts[0]] = parts[1];
    }
    return m;
  }

  Future<AdbResult> connect(String address) async {
    final r = await run(['connect', address], timeout: const Duration(seconds: 8));
    final ok = r.out.contains('connected to');
    return AdbResult(ok ? 0 : 1, r.out.trim());
  }

  Future<void> disconnect(String address) =>
      run(['disconnect', address], timeout: const Duration(seconds: 5));

  /// Android 11+ wireless debugging pairing.
  Future<AdbResult> pair(String hostPort, String code) async {
    final r = await run(['pair', hostPort, code], timeout: const Duration(seconds: 15));
    final ok = r.out.contains('Successfully paired');
    return AdbResult(ok ? 0 : 1, r.out.trim());
  }

  /// Switches a USB-connected phone to TCP mode and returns its Wi-Fi IP.
  Future<String> enableWifi(String serial) async {
    var res = await run(['-s', serial, 'shell', 'ip', '-f', 'inet', 'addr', 'show', 'wlan0']);
    var m = RegExp(r'inet (\d+\.\d+\.\d+\.\d+)').firstMatch(res.out);
    if (m == null) {
      // Phone may be the hotspot or use another interface name.
      res = await run(['-s', serial, 'shell', 'ip', 'route']);
      m = RegExp(r'src (\d+\.\d+\.\d+\.\d+)').firstMatch(res.out);
    }
    if (m == null) {
      throw 'Could not read the phone\'s IP. Is Wi-Fi or hotspot on?';
    }
    final t = await run(['-s', serial, 'tcpip', '5555']);
    if (!t.out.contains('restarting')) {
      throw t.out.trim().isEmpty ? 'adb tcpip failed' : t.out.trim();
    }
    await Future.delayed(const Duration(seconds: 2));
    return m.group(1)!;
  }
}
