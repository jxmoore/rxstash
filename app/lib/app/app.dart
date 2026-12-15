import 'package:material_ui/material_ui.dart';

/// Root widget. The real theme, router, and adaptive shell arrive in #12.
class RxStashApp extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'RxStash',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1B8A7A)),
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1B8A7A),
          brightness: Brightness.dark,
        ),
      ),
      home: const Scaffold(body: Center(child: Text('RxStash'))),
    );
  }
}
