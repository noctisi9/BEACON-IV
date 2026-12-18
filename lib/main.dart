import 'package:flutter/material.dart';
import 'ui/home_page.dart';

void main() => runApp(const BeaconApp());

class BeaconApp extends StatelessWidget {
  const BeaconApp({super.key});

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
      home: const HomePage(),
    );
  }
}
