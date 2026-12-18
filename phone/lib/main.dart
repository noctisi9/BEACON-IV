import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'discovery.dart';
import 'viewer_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BeaconPhoneApp());
}

class BeaconPhoneApp extends StatelessWidget {
  const BeaconPhoneApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Beacon IV',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xFF6C5CE7),
      ),
      home: const ConnectPage(),
    );
  }
}

class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key});

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  final _ip = TextEditingController();
  final _pin = TextEditingController();
  final _discovery = Discovery();

  @override
  void initState() {
    super.initState();
    _discovery.start();
    _loadSaved();
  }

  Future<void> _loadSaved() async {
    final p = await SharedPreferences.getInstance();
    _ip.text = p.getString('ip') ?? '';
    _pin.text = p.getString('pin') ?? '';
  }

  @override
  void dispose() {
    _discovery.stop();
    _ip.dispose();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    var host = _ip.text.trim();
    var port = 8765;
    if (host.contains(':')) {
      final parts = host.split(':');
      host = parts[0];
      port = int.tryParse(parts[1]) ?? 8765;
    }
    final pin = _pin.text.trim();
    if (host.isEmpty || pin.length != 6) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter the PC address and the 6-digit PIN shown on the PC.')));
      return;
    }
    final p = await SharedPreferences.getInstance();
    await p.setString('ip', _ip.text.trim());
    await p.setString('pin', pin);
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ViewerPage(host: host, port: port, pin: pin)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Beacon IV')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('On your PC: open Beacon IV > This PC > Start sharing.',
              style: TextStyle(color: Colors.grey)),
          const SizedBox(height: 16),
          Row(children: [
            const Expanded(
                child: Text('PCs found on this network',
                    style: TextStyle(fontWeight: FontWeight.bold))),
            TextButton(onPressed: _discovery.clear, child: const Text('Clear')),
          ]),
          ValueListenableBuilder<List<HostInfo>>(
            valueListenable: _discovery.hosts,
            builder: (context, list, _) {
              if (list.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('Searching... or type the address below.',
                      style: TextStyle(color: Colors.grey)),
                );
              }
              return Column(
                children: [
                  for (final h in list)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.desktop_windows),
                        title: Text(h.name),
                        subtitle: Text('${h.ip}:${h.port}'),
                        onTap: () => _ip.text = '${h.ip}:${h.port}',
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _ip,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
                labelText: 'PC address', hintText: '192.168.1.10  or  192.168.1.10:8765'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pin,
            keyboardType: TextInputType.number,
            maxLength: 6,
            decoration: const InputDecoration(labelText: '6-digit PIN (shown on the PC)'),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _connect,
            icon: const Icon(Icons.cast_connected),
            label: const Text('Connect'),
          ),
        ],
      ),
    );
  }
}
