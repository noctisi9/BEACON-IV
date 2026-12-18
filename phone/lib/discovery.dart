import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';

class HostInfo {
  HostInfo(this.name, this.ip, this.port);
  final String name;
  final String ip;
  final int port;
}

/// Listens for the PC's UDP "BEACON4|name|port" broadcasts.
class Discovery {
  RawDatagramSocket? _sock;
  final Map<String, HostInfo> _hosts = {};
  final ValueNotifier<List<HostInfo>> hosts = ValueNotifier([]);

  Future<void> start() async {
    try {
      _sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 8766, reuseAddress: true);
      _sock!.listen((e) {
        if (e != RawSocketEvent.read) return;
        final d = _sock?.receive();
        if (d == null) return;
        final parts = utf8.decode(d.data, allowMalformed: true).split('|');
        if (parts.length >= 3 && parts[0] == 'BEACON4') {
          final ip = d.address.address;
          _hosts[ip] = HostInfo(parts[1], ip, int.tryParse(parts[2]) ?? 8765);
          hosts.value = _hosts.values.toList();
        }
      });
    } catch (_) {}
  }

  void clear() {
    _hosts.clear();
    hosts.value = [];
  }

  void stop() {
    _sock?.close();
    _sock = null;
  }
}
