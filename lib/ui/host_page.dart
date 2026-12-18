import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/host_service.dart';

class HostPage extends StatelessWidget {
  const HostPage({super.key, required this.host});
  final HostService host;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: host,
      builder: (context, _) {
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.desktop_windows, size: 32),
                        const SizedBox(width: 14),
                        const Expanded(
                          child: Text('Share this PC to your phone',
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                        ),
                        host.running
                            ? FilledButton.tonal(
                                onPressed: host.stop, child: const Text('Stop sharing'))
                            : FilledButton(
                                onPressed: host.start, child: const Text('Start sharing')),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (host.error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(host.error!, style: const TextStyle(color: Colors.redAccent)),
                      ),
                    Text(host.running
                        ? 'Sharing is ON. Viewers: ${host.viewers}   Controllers: ${host.controllers}'
                        : 'Sharing is OFF.'),
                  ],
                ),
              ),
            ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Connect from the Beacon IV phone app',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 10),
                    _row(context, 'PIN', host.pin, big: true),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(onPressed: host.newPin, child: const Text('New PIN')),
                    ),
                    const SizedBox(height: 6),
                    const Text('PC address (the phone usually finds it automatically):'),
                    const SizedBox(height: 6),
                    if (host.ips.isEmpty)
                      const Text('No network address found. Connect to Wi-Fi or a hotspot.',
                          style: TextStyle(color: Colors.orangeAccent)),
                    for (final ip in host.ips) _row(context, 'IP', '$ip:${HostService.port}'),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: host.refreshIps,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Refresh addresses'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text(
                'Tips\n'
                '- Phone and PC must be on the same Wi-Fi, or the PC joined to the phone\'s hotspot.\n'
                '- First time, Windows asks to allow Beacon IV through the firewall: allow it. '
                'Or run Allow-Beacon-Firewall.bat once as Administrator.\n'
                '- To control windows that run as Administrator, start Beacon IV as Administrator too.\n'
                '- Smoother video: pick a lighter quality preset in the phone app.',
                style: TextStyle(height: 1.5, color: Colors.grey),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _row(BuildContext context, String label, String value, {bool big = false}) {
    return Row(
      children: [
        SizedBox(width: 40, child: Text(label, style: const TextStyle(color: Colors.grey))),
        SelectableText(value,
            style: TextStyle(
                fontSize: big ? 28 : 15,
                fontWeight: FontWeight.bold,
                letterSpacing: big ? 4 : 0)),
        IconButton(
          icon: const Icon(Icons.copy, size: 18),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: value));
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text('Copied $value')));
          },
        ),
      ],
    );
  }
}
