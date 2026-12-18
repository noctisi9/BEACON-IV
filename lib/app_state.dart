import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'models/device.dart';
import 'services/adb_service.dart';
import 'services/scrcpy_service.dart';

class UsbDevice {
  UsbDevice(this.serial, this.state);
  final String serial;
  final String state;
}

class AppState extends ChangeNotifier {
  String binDir = '';
  AdbService adb = AdbService('');
  ScrcpyService scrcpy = ScrcpyService('');
  bool ready = false;

  final List<Device> devices = [];
  Map<String, String> adbStates = {};
  final Set<String> busy = {};
  final ScrcpyOptions opts = ScrcpyOptions();

  void Function(String message)? toast;
  Timer? _timer;
  bool _polling = false;

  static final _sep = Platform.pathSeparator;

  File get _file {
    final base = Platform.environment['APPDATA'] ?? Directory.current.path;
    return File('$base${_sep}scrcpy$_sep' 'devices.json');
  }

  static String _userDir(String sub) {
    final home = Platform.environment['USERPROFILE'] ?? Directory.current.path;
    return '$home$_sep$sub${_sep}Beacon IV';
  }

  static String _safe(String s) => s.replaceAll(RegExp(r'[^A-Za-z0-9 _.-]'), '_');

  static String _stamp() {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${n.year}${two(n.month)}${two(n.day)}-${two(n.hour)}${two(n.minute)}${two(n.second)}';
  }

  // ---------- lifecycle ----------

  Future<void> init() async {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    binDir = Platform.environment['SCRCPY_DIR'] ?? '$exeDir${_sep}scrcpy';
    adb = AdbService(binDir);
    scrcpy = ScrcpyService(binDir);
    ready = adb.available && scrcpy.available;
    await _load();
    notifyListeners();
    if (!ready) return;
    await adb.startServer();
    unawaited(connectAll(silent: true));
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => refresh());
    await refresh();
  }

  void shutdown() {
    _timer?.cancel();
    scrcpy.stopAll();
  }

  // ---------- persistence ----------

  Future<void> _load() async {
    try {
      if (await _file.exists()) {
        final list = jsonDecode(await _file.readAsString()) as List;
        devices
          ..clear()
          ..addAll(list.map((e) => Device.fromJson(e as Map<String, dynamic>)));
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      await _file.parent.create(recursive: true);
      await _file.writeAsString(jsonEncode(devices.map((d) => d.toJson()).toList()));
    } catch (_) {}
  }

  // ---------- state ----------

  String stateOf(Device d) => adbStates[d.address] ?? 'offline';
  bool isOnline(Device d) => stateOf(d) == 'device';
  bool isMirroring(String key) => scrcpy.isRunning(key);

  List<UsbDevice> get usbDevices => adbStates.entries
      .where((e) => !e.key.contains(':') && !e.key.startsWith('adb-'))
      .map((e) => UsbDevice(e.key, e.value))
      .toList();

  Future<void> refresh() async {
    if (_polling || !ready) return;
    _polling = true;
    try {
      final next = await adb.devices();
      if (!mapEquals(next, adbStates)) {
        adbStates = next;
        notifyListeners();
      }
    } finally {
      _polling = false;
    }
  }

  static String normalizeAddress(String raw) {
    final t = raw.trim();
    return t.contains(':') ? t : '$t:5555';
  }

  // ---------- device list ----------

  Device addDevice(String name, String address) {
    final d = Device(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name.trim().isEmpty ? address : name.trim(),
      address: normalizeAddress(address),
    );
    devices.add(d);
    _save();
    notifyListeners();
    return d;
  }

  void editDevice(Device d, String name, String address) {
    d.name = name.trim().isEmpty ? address : name.trim();
    d.address = normalizeAddress(address);
    _save();
    notifyListeners();
  }

  Future<void> removeDevice(Device d) async {
    scrcpy.stop(d.id);
    await adb.disconnect(d.address);
    devices.remove(d);
    await _save();
    await refresh();
    notifyListeners();
  }

  // ---------- actions ----------

  Future<void> _withBusy(String key, Future<void> Function() job) async {
    busy.add(key);
    notifyListeners();
    try {
      await job();
    } finally {
      busy.remove(key);
      notifyListeners();
    }
  }

  Future<bool> connect(Device d, {bool silent = false}) async {
    var ok = false;
    await _withBusy(d.id, () async {
      final r = await adb.connect(d.address);
      ok = r.ok;
      if (!ok && !silent) {
        toast?.call(r.out.isEmpty ? 'Could not connect to ${d.name}' : r.out);
      }
      await refresh();
    });
    return ok;
  }

  Future<void> disconnect(Device d) async {
    scrcpy.stop(d.id);
    await _withBusy(d.id, () async {
      await adb.disconnect(d.address);
      await refresh();
    });
  }

  Future<void> connectAll({bool silent = false}) async {
    await Future.wait(devices.where((d) => !isOnline(d)).map((d) => connect(d, silent: silent)));
  }

  Future<void> mirror(Device d) async {
    if (scrcpy.isRunning(d.id)) return;
    if (!isOnline(d)) {
      final ok = await connect(d);
      if (!ok) return;
    }
    await _launch(d.id, d.address, d.name);
  }

  /// Connects (if needed) and mirrors every saved device that is not already mirrored.
  Future<void> mirrorAll() async {
    if (devices.isEmpty) {
      toast?.call('No saved devices yet.');
      return;
    }
    for (final d in devices) {
      await mirror(d);
    }
  }

  Future<void> mirrorUsb(UsbDevice u) => _launch(u.serial, u.serial, 'USB ${u.serial}');

  Future<void> _launch(String key, String serial, String title) async {
    String? recordPath;
    if (opts.record) {
      final dir = Directory(_userDir('Videos'));
      try {
        await dir.create(recursive: true);
        recordPath = '${dir.path}$_sep${_safe(title)}-${_stamp()}.mkv';
      } catch (_) {}
    }
    try {
      await scrcpy.start(
        key: key,
        serial: serial,
        title: title,
        o: opts,
        recordPath: recordPath,
        onExit: (code, err) {
          notifyListeners();
          if (code != 0) {
            toast?.call('$title closed: ${err.isEmpty ? 'exit code $code' : err}');
          } else if (recordPath != null) {
            toast?.call('Recording saved: $recordPath');
          }
        },
      );
    } catch (e) {
      toast?.call('Could not start scrcpy: $e');
    }
    notifyListeners();
  }

  void stopMirror(String key) {
    scrcpy.stop(key);
  }

  Future<void> screenshot(String serial, String title) async {
    await _withBusy('shot-$serial', () async {
      final bytes = await adb.screencap(serial);
      if (bytes == null) {
        toast?.call('Screenshot failed. Is the phone online and unlocked?');
        return;
      }
      final dir = Directory(_userDir('Pictures'));
      try {
        await dir.create(recursive: true);
        final path = '${dir.path}$_sep${_safe(title)}-${_stamp()}.png';
        await File(path).writeAsBytes(bytes);
        toast?.call('Screenshot saved: $path');
      } catch (e) {
        toast?.call('Could not save screenshot: $e');
      }
    });
  }

  /// Android 11+: pair with code, then save + connect.
  Future<void> pairAndAdd({
    required String name,
    required String pairAddress,
    required String code,
    required String connectAddress,
  }) async {
    await _withBusy('pair', () async {
      final r = await adb.pair(pairAddress.trim(), code.trim());
      if (!r.ok) {
        toast?.call(r.out.isEmpty ? 'Pairing failed' : r.out);
        return;
      }
      toast?.call('Paired successfully');
      if (connectAddress.trim().isNotEmpty) {
        final d = addDevice(name, connectAddress);
        await connect(d);
      }
    });
  }

  /// USB phone -> TCP mode -> save + connect over Wi-Fi.
  Future<void> usbToWifi(UsbDevice u, String name) async {
    await _withBusy(u.serial, () async {
      try {
        final ip = await adb.enableWifi(u.serial);
        final address = '$ip:5555';
        var d = devices.where((x) => x.address == address).firstOrNull;
        d ??= addDevice(name.isEmpty ? 'Phone $ip' : name, address);
        final r = await adb.connect(address);
        toast?.call(r.ok
            ? '${d.name} is now wireless. You can unplug the cable.'
            : r.out);
        await refresh();
      } catch (e) {
        toast?.call(e.toString());
      }
    });
  }
}
