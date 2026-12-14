import 'package:flutter/material.dart';
import 'ui/home_page.dart';

void main() => runApp(const ScrcpyApp());

class ScrcpyApp extends StatelessWidget {
  const ScrcpyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'scrcpy',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xFF3DDC84),
      ),
      home: const HomePage(),
    );
  }
}
