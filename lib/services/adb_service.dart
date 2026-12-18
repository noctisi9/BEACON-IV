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

  /// PNG bytes of the phone screen, or null on failure.
  Future<List<int>?> screencap(String serial) async {
    try {
      final r = await Process.run(
        adbPath,
        ['-s', serial, 'exec-out', 'screencap', '-p'],
        workingDirectory: dir,
        stdoutEncoding: null,
        stderrEncoding: null,
      ).timeout(const Duration(seconds: 20));
      if (r.exitCode != 0) return null;
      final bytes = r.stdout as List<int>;
      return bytes.length > 100 ? bytes : null;
    } catch (_) {
      return null;
    }
  }

  static bool _isPrivate(String ip) =>
      ip.startsWith('192.168.') ||
      ip.startsWith('10.') ||
      RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip);

  static String? _pickIp(String text, RegExp re) {
    final all = re.allMatches(text).map((m) => m.group(1)!).toList();
    if (all.isEmpty) return null;
    return all.firstWhere(_isPrivate, orElse: () => all.first);
  }

  /// Switches a USB-connected phone to TCP mode and returns its Wi-Fi IP.
  Future<String> enableWifi(String serial) async {
    var res = await run(['-s', serial, 'shell', 'ip', '-f', 'inet', 'addr', 'show', 'wlan0']);
    var ip = _pickIp(res.out, RegExp(r'inet (\d+\.\d+\.\d+\.\d+)'));
    if (ip == null) {
      // Phone may be the hotspot or use another interface name.
      res = await run(['-s', serial, 'shell', 'ip', 'route']);
      ip = _pickIp(res.out, RegExp(r'src (\d+\.\d+\.\d+\.\d+)'));
    }
    if (ip == null) {
      throw 'Could not read the phone\'s IP. Is Wi-Fi or hotspot on?';
    }
    final t = await run(['-s', serial, 'tcpip', '5555']);
    if (!t.out.contains('restarting')) {
      throw t.out.trim().isEmpty ? 'adb tcpip failed' : t.out.trim();
    }
    await Future.delayed(const Duration(seconds: 2));
    return ip;
  }
}
