import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/clock.dart' show toJakarta;
import '../../core/format.dart' show dayLabel;
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart' show showTikumToast;
import 'auth_frame.dart';
import 'auth_widgets.dart';

/// Shown instead of the app while the API answers `403 ACCOUNT_SUSPENDED`
/// ([Suspended]): no tabs and no way back in, only sign-out, after which the
/// router goes to Login.
class SuspendedScreen extends ConsumerStatefulWidget {
  const SuspendedScreen({super.key});

  @override
  ConsumerState<SuspendedScreen> createState() => _SuspendedScreenState();
}

class _SuspendedScreenState extends ConsumerState<SuspendedScreen>
    with SubmitOnce<SuspendedScreen> {
  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final until = auth is Suspended ? auth.until : null;
    return TikumAuthFrame(
      children: [
        const Align(alignment: Alignment.centerLeft, child: TikumLogo()),
        Semantics(
          header: true,
          child: Text('Your account is suspended', style: TikumText.title24),
        ),
        // Null once signed out, while the screen fades out to Login.
        if (until != null)
          Text(
            'You can use Tikum again on '
            '${dayLabel(until)} ${toJakarta(until).year}',
            style: TikumText.body14.copyWith(color: context.colors.inkMuted),
          ),
        TikumButton(
          label: 'Log out',
          onPressed: submitting
              ? null
              : () => submit(
                  () => ref.read(authProvider.notifier).signOut(),
                  onError: (message) => showTikumToast(context, message),
                ),
        ),
      ],
    );
  }
}
