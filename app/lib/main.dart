import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'core/api/tikum_api.dart' show tikumRetry;
import 'core/providers.dart' show textScaleProvider;
import 'core/router.dart';
import 'core/theme.dart';
import 'features/auth/auth_state.dart';

void main() =>
    runApp(const ProviderScope(retry: tikumRetry, child: TikumApp()));

class TikumApp extends ConsumerStatefulWidget {
  const TikumApp({super.key});

  @override
  ConsumerState<TikumApp> createState() => _TikumAppState();
}

class _TikumAppState extends ConsumerState<TikumApp> {
  /// Bridges [authProvider] to the router's refreshListenable.
  late final ValueNotifier<AuthState> _auth;
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    _auth = ValueNotifier(ref.read(authProvider));
    ref.listenManual<AuthState>(authProvider, (previous, next) {
      _auth.value = next;
    });
    _router = createRouter(auth: _auth);
  }

  @override
  void dispose() {
    _router.dispose();
    _auth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Tikum',
      theme: tikumTheme(),
      routerConfig: _router,
      debugShowCheckedModeBanner: false,
      builder: (context, child) =>
          TikumTextScale(child: child ?? const SizedBox.shrink()),
    );
  }
}

/// Applies the app-wide text size ([textScaleProvider], Settings > Text
/// size) to everything below it, on top of the phone's own font size
/// setting (so 1.5x on the phone and "Large" in the app gives 1.5 x 1.15).
class TikumTextScale extends ConsumerWidget {
  const TikumTextScale({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scale = ref.watch(textScaleProvider);
    final system = MediaQuery.textScalerOf(context).scale(14) / 14;
    return MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(system * scale)),
      child: child,
    );
  }
}
