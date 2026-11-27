import 'package:material_ui/material_ui.dart';

import 'core/router.dart';
import 'core/theme.dart';

void main() => runApp(const TikumApp());

class TikumApp extends StatefulWidget {
  const TikumApp({super.key});

  @override
  State<TikumApp> createState() => _TikumAppState();
}

class _TikumAppState extends State<TikumApp> {
  late final _router = createRouter();

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Tikum',
      theme: tikumTheme(),
      routerConfig: _router,
      debugShowCheckedModeBanner: false,
    );
  }
}
