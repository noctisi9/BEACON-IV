import 'dart:ui' show AppExitResponse;
import 'package:flutter/material.dart';
import '../app_state.dart';
import '../models/device.dart';
import '../services/host_service.dart';
import 'host_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final s = AppState();
  final host = HostService();
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    s.toast = (m) {
      if (!mounted) return;
      final sm = ScaffoldMessenger.of(context);
      sm.hideCurrentSnackBar();
      sm.showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 6)));
    };
    _life = AppLifecycleListener(onExitRequested: () async {
      s.shutdown();
      await host.stop();
      return AppExitResponse.exit;
    });
    s.init();
    host.init();
  }

  @override
  void dispose() {
    _life.dispose();
    s.shutdown();
    host.stop();
    s.dispose();
    host.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Row(children: [
            Image.asset('assets/icon_small.png', width: 28, height: 28,
                errorBuilder: (_, __, ___) => const SizedBox.shrink()),
            const SizedBox(width: 10),
            const Text('Beacon IV'),
          ]),
          bottom: const TabBar(tabs: [
            Tab(icon: Icon(Icons.smartphone), text: 'Phones'),
            Tab(icon: Icon(Icons.desktop_windows), text: 'This PC'),
          ]),
        ),
        body: TabBarView(
          children: [
            ListenableBuilder(listenable: s, builder: (context, _) => _phonesTab()),
            HostPage(host: host),
          ],
        ),
      ),
    );
  }

  // ---------- Phones tab ----------

  Widget _phonesTab() {
    final usb = s.usbDevices;
    return Column(
      children: [
        if (!s.ready) _missingBanner(),
        _actionBar(),
        _optionsBar(),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              if (s.devices.isEmpty && usb.isEmpty) _emptyHint(),
              for (final d in s.devices) _deviceCard(d),
              if (usb.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 16, 4, 8),
                  child: Text('Plugged in via USB',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                ),
                for (final u in usb) _usbCard(u),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _missingBanner() => MaterialBanner(
        backgroundColor: Colors.red.shade900,
        leading: const Icon(Icons.error_outline),
        content: Text(
            'scrcpy.exe / adb.exe not found in:\n${s.binDir}\nUse the build from GitHub Actions (it bundles them).'),
        actions: const [SizedBox.shrink()],
      );

  Widget _actionBar() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        child: Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilledButton.icon(
              onPressed: s.ready ? () => _deviceDialog() : null,
              icon: const Icon(Icons.add),
              label: const Text('Add device'),
            ),
            OutlinedButton.icon(
              onPressed: s.ready ? s.mirrorAll : null,
              icon: const Icon(Icons.grid_view),
              label: const Text('Mirror all'),
            ),
            OutlinedButton.icon(
              onPressed: s.ready ? () => s.connectAll() : null,
              icon: const Icon(Icons.wifi),
              label: const Text('Connect all'),
            ),
            OutlinedButton.icon(
              onPressed: s.ready ? _pairDialog : null,
              icon: const Icon(Icons.qr_code_2),
              label: const Text('Pair (Android 11+)'),
            ),
          ],
        ),
      );

  Widget _optionsBar() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _chip('Stay awake', s.opts.stayAwake, (v) => s.opts.stayAwake = v),
            _chip('Screen off', s.opts.screenOff, (v) => s.opts.screenOff = v),
            _chip('No audio', s.opts.noAudio, (v) => s.opts.noAudio = v),
            _chip('Always on top', s.opts.alwaysOnTop, (v) => s.opts.alwaysOnTop = v),
            _chip('Record', s.opts.record, (v) => s.opts.record = v),
            const SizedBox(width: 8),
            const Text('Max size:'),
            DropdownButton<int>(
              value: s.opts.maxSize,
              items: const [
                DropdownMenuItem(value: 0, child: Text('Original')),
                DropdownMenuItem(value: 1920, child: Text('1920')),
                DropdownMenuItem(value: 1280, child: Text('1280')),
                DropdownMenuItem(value: 1024, child: Text('1024')),
                DropdownMenuItem(value: 800, child: Text('800')),
              ],
              onChanged: (v) {
                s.opts.maxSize = v ?? 0;
                setState(() {});
              },
            ),
            const Text('(options apply to the next mirror you start)',
                style: TextStyle(fontSize: 12, color: Colors.grey)),
          ],
        ),
      );

  Widget _chip(String label, bool value, void Function(bool) set) => FilterChip(
        label: Text(label),
        selected: value,
        onSelected: (v) {
          set(v);
          setState(() {});
        },
      );

  Widget _emptyHint() => const Padding(
        padding: EdgeInsets.all(32),
        child: Text(
          'No devices yet.\n\n'
          '- Easiest: plug a phone in with USB once (USB debugging on) and press "Make wireless".\n'
          '- Android 11+: Developer options > Wireless debugging > use "Pair (Android 11+)" above.\n'
          '- Or press "Add device" and type the phone\'s IP address.\n\n'
          'In a mirror window: Ctrl+C / Ctrl+V share clipboard text with the phone, '
          'and dropping a file on the window copies it to the phone (an APK installs).',
          style: TextStyle(height: 1.5),
        ),
      );

  Widget _statusChip(String state, bool mirroring) {
    late final Color c;
    late final String t;
    if (mirroring) {
      c = Colors.lightBlueAccent;
      t = 'Mirroring';
    } else if (state == 'device') {
      c = Colors.greenAccent;
      t = 'Online';
    } else if (state == 'unauthorized') {
      c = Colors.orangeAccent;
      t = 'Allow on phone';
    } else {
      c = Colors.grey;
      t = 'Offline';
    }
    return Chip(
      label: Text(t, style: TextStyle(color: c, fontSize: 12)),
      side: BorderSide(color: c),
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _shotButton(String serial, String title, bool enabled) {
    final working = s.busy.contains('shot-$serial');
    return IconButton(
      tooltip: 'Screenshot',
      onPressed: enabled && !working ? () => s.screenshot(serial, title) : null,
      icon: working
          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.photo_camera_outlined),
    );
  }

  Widget _deviceCard(Device d) {
    final online = s.isOnline(d);
    final mirroring = s.isMirroring(d.id);
    final busy = s.busy.contains(d.id);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            const Icon(Icons.smartphone, size: 32),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(d.name,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  Text(d.address, style: const TextStyle(color: Colors.grey)),
                ],
              ),
            ),
            _statusChip(s.stateOf(d), mirroring),
            const SizedBox(width: 8),
            _shotButton(d.address, d.name, online),
            if (busy)
              const SizedBox(
                  width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
            else ...[
              OutlinedButton(
                onPressed: online ? () => s.disconnect(d) : () => s.connect(d),
                child: Text(online ? 'Disconnect' : 'Connect'),
              ),
              const SizedBox(width: 8),
              mirroring
                  ? FilledButton.tonal(
                      onPressed: () => s.stopMirror(d.id), child: const Text('Stop'))
                  : FilledButton(onPressed: () => s.mirror(d), child: const Text('Mirror')),
            ],
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'edit') _deviceDialog(existing: d);
                if (v == 'remove') s.removeDevice(d);
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit')),
                PopupMenuItem(value: 'remove', child: Text('Remove')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _usbCard(UsbDevice u) {
    final mirroring = s.isMirroring(u.serial);
    final busy = s.busy.contains(u.serial);
    final ok = u.state == 'device';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            const Icon(Icons.usb, size: 32),
            const SizedBox(width: 14),
            Expanded(
              child: Text(u.serial,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
            _statusChip(u.state, mirroring),
            const SizedBox(width: 8),
            _shotButton(u.serial, 'USB ${u.serial}', ok),
            if (busy)
              const SizedBox(
                  width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
            else ...[
              OutlinedButton(
                onPressed: ok ? () => _usbNameDialog(u) : null,
                child: const Text('Make wireless'),
              ),
              const SizedBox(width: 8),
              mirroring
                  ? FilledButton.tonal(
                      onPressed: () => s.stopMirror(u.serial), child: const Text('Stop'))
                  : FilledButton(
                      onPressed: ok ? () => s.mirrorUsb(u) : null,
                      child: const Text('Mirror')),
            ],
          ],
        ),
      ),
    );
  }

  // ---------- dialogs ----------

  Future<void> _deviceDialog({Device? existing}) async {
    final name = TextEditingController(text: existing?.name ?? '');
    final addr = TextEditingController(text: existing?.address ?? '');
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'Add device' : 'Edit device'),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'Name (e.g. Samsung A20)')),
            const SizedBox(height: 8),
            TextField(
                controller: addr,
                decoration: const InputDecoration(
                    labelText: 'IP address (port defaults to 5555)',
                    hintText: '192.168.1.20')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    if (go == true && addr.text.trim().isNotEmpty) {
      if (existing == null) {
        final d = s.addDevice(name.text, addr.text);
        s.connect(d);
      } else {
        s.editDevice(existing, name.text, addr.text);
      }
    }
    name.dispose();
    addr.dispose();
  }

  Future<void> _usbNameDialog(UsbDevice u) async {
    final name = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Make wireless'),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text(
                'The phone and PC must be on the same Wi-Fi (or the PC on the phone\'s hotspot). '
                'After this you can unplug the cable.'),
            const SizedBox(height: 8),
            TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'Name (e.g. Samsung A20)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Go')),
        ],
      ),
    );
    if (go == true) s.usbToWifi(u, name.text.trim());
    name.dispose();
  }

  Future<void> _pairDialog() async {
    final name = TextEditingController();
    final pairAddr = TextEditingController();
    final code = TextEditingController();
    final connAddr = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Pair over Wi-Fi (Android 11+)'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text(
                'Phone: Developer options > Wireless debugging. Tap "Pair device with pairing code" '
                'for the first two fields; the IP & port on the main Wireless debugging screen go in the last one.'),
            const SizedBox(height: 8),
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
            TextField(
                controller: pairAddr,
                decoration: const InputDecoration(labelText: 'Pairing IP:port')),
            TextField(
                controller: code, decoration: const InputDecoration(labelText: 'Pairing code')),
            TextField(
                controller: connAddr,
                decoration: const InputDecoration(labelText: 'Connect IP:port (main screen)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Pair')),
        ],
      ),
    );
    if (go == true && pairAddr.text.trim().isNotEmpty && code.text.trim().isNotEmpty) {
      s.pairAndAdd(
        name: name.text,
        pairAddress: pairAddr.text,
        code: code.text,
        connectAddress: connAddr.text,
      );
    }
    name.dispose();
    pairAddr.dispose();
    code.dispose();
    connAddr.dispose();
  }
}
