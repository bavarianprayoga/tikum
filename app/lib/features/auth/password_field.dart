import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';

/// Obscured [TikumTextField] with an eye toggle at the right of the box.
/// The label is drawn here (same style as TikumTextField's) so the toggle
/// can sit over the 42px box.
class TikumPasswordField extends StatefulWidget {
  const TikumPasswordField({
    super.key,
    required this.label,
    this.hint,
    this.controller,
    this.errorText,
    this.helperText,
    this.onChanged,
    this.textInputAction,
  });

  final String label;
  final String? hint;
  final TextEditingController? controller;
  final String? errorText;
  final String? helperText;
  final ValueChanged<String>? onChanged;
  final TextInputAction? textInputAction;

  @override
  State<TikumPasswordField> createState() => _TikumPasswordFieldState();
}

class _TikumPasswordFieldState extends State<TikumPasswordField> {
  bool _obscured = true;

  void _toggle() => setState(() => _obscured = !_obscured);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Read with the field (semanticLabel), not twice.
        ExcludeSemantics(
          child: Text(
            widget.label,
            style: TikumText.body12Medium.copyWith(
              color: context.colors.inkMuted,
            ),
          ),
        ),
        const SizedBox(height: TikumSpace.xs),
        Stack(
          children: [
            TikumTextField(
              semanticLabel: widget.label,
              hint: widget.hint,
              controller: widget.controller,
              errorText: widget.errorText,
              helperText: widget.helperText,
              obscureText: _obscured,
              onChanged: widget.onChanged,
              textInputAction: widget.textInputAction,
              keyboardType: TextInputType.visiblePassword,
              // Reserves the space; the tappable eye is drawn on top.
              trailingIcon: _obscured ? TikumIcons.eye : TikumIcons.eyeOff,
            ),
            Positioned(
              top: 0,
              right: 0,
              width: 48,
              height: 42,
              child: Semantics(
                button: true,
                label: _obscured ? 'Show password' : 'Hide password',
                onTap: _toggle,
                excludeSemantics: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggle,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
