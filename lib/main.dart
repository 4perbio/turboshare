import 'package:material_ui/material_ui.dart';

import 'app/controller.dart';
import 'ui/receiver_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TurboShareApp());
}

const _seed = Color(0xFF0D9488);

class TurboShareApp extends StatefulWidget {
  const TurboShareApp({super.key});

  @override
  State<TurboShareApp> createState() => _TurboShareAppState();
}

class _TurboShareAppState extends State<TurboShareApp> {
  final controller = AppController();

  @override
  void initState() {
    super.initState();
    controller.init();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  ThemeData _theme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: _seed,
      brightness: brightness,
    );
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      visualDensity: VisualDensity.standard,
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TurboShare',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      home: ReceiverScreen(controller: controller),
    );
  }
}
