import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'widgets/bars.dart';
import 'widgets/icon.dart';

/// How a frame row opens its screen.
enum _FrameNav { push, go, none }

class _Frame {
  /// Push a session details screen.
  const _Frame.session(this.name, String this.sessionId, {this.hint})
    : path = null,
      nav = _FrameNav.push;

  /// Switch to a tab route.
  const _Frame.tab(this.name, String this.path, {this.hint})
    : sessionId = null,
      nav = _FrameNav.go;

  /// Push any other route (create form, location flow, host screens).
  const _Frame.push(this.name, String this.path, {this.hint})
    : sessionId = null,
      nav = _FrameNav.push;

  /// Not navigable: [hint] explains how to reach the state.
  const _Frame.auth(this.name, String this.hint)
    : sessionId = null,
      path = null,
      nav = _FrameNav.none;

  final String name;
  final String? sessionId;
  final String? path;
  final _FrameNav nav;
  final String? hint;

  String? get route {
    final id = sessionId;
    if (id != null) return '/session/$id';
    return path;
  }

  String get subtitle => [?hint, ?route].join(' · ');
}

const _groups = <(String, List<_Frame>)>[
  (
    'Auth',
    [
      _Frame.auth('1a Login', 'Log out, then open the app'),
      _Frame.auth('1a Login: error', 'Log out, then submit a short password'),
      _Frame.auth(
        '1e Reset link sent',
        'Log out, tap "Forgot password?", then "Send reset link"',
      ),
      _Frame.auth('1b Sign up', 'Log out, then tap "Sign up"'),
      _Frame.auth(
        '1b Sign up: error',
        'On Sign up, use a taken username or a short password',
      ),
      _Frame.auth(
        '1c Onboarding: interests',
        'Sign up, or tap "Choose interests" on Home',
      ),
      _Frame.auth('1d Reset password', 'Log out, tap "Forgot password?"'),
    ],
  ),
  (
    'Tabs',
    [
      _Frame.tab('4a Home', '/home'),
      _Frame.tab(
        '4b Home (no interests)',
        '/home',
        hint: 'Skip onboarding after sign up',
      ),
      _Frame.tab('5a Discover', '/discover'),
      _Frame.tab('5b Category: Sports', '/discover/category/sports'),
      _Frame.tab(
        '5c Filter sheet',
        '/discover/category/sports',
        hint: 'Tap a filter chip',
      ),
      _Frame.tab(
        '5d Search results',
        '/discover',
        hint: 'Search "padel" or "underwater hockey"',
      ),
      _Frame.tab('8a Sessions', '/sessions'),
      _Frame.tab('8c Sessions: past', '/sessions', hint: 'Tap "Past"'),
    ],
  ),
  (
    'Session details',
    [
      _Frame.session('9a Joined, before deadline', 's11'),
      _Frame.session('9b Joined, after deadline', 's13-after-deadline'),
      _Frame.session('9c Not joined, request', 's15'),
      _Frame.session('9j Request sent', 's15-requested'),
      _Frame.session('9n Not joined, no friends going', 's14'),
      _Frame.session('9x Open session, reserved spots', 's25'),
      _Frame.session('9m Full', 's4-full'),
      _Frame.session('9d Invited (reschedule)', 's6'),
      _Frame.session('9ab Invited by a friend', 's4'),
      _Frame.session(
        '9r Invitation accepted',
        's6',
        hint: 'Tap "Accept & join"',
      ),
      _Frame.session('9o Invitation expired', 's10-expired'),
      _Frame.session('9q Joined, rescheduled', 's10'),
      _Frame.session('9s Joined, open session', 's18'),
      _Frame.session('9h Rescheduled (old)', 's5'),
      _Frame.session('9p Rescheduled (old): Padel', 's9'),
      _Frame.session('9v Rescheduled (old): Futsal', 's12'),
      _Frame.session('9y Replaced (old)', 's23'),
      _Frame.session('9t Ended', 's16'),
      _Frame.session('9f Leave dialog', 's11', hint: 'Tap "Leave session"'),
      _Frame.session('9k Options sheet', 's11', hint: 'Tap the more button'),
    ],
  ),
  (
    'Create session',
    [
      _Frame.push('6a Create session', '/create/new'),
      _Frame.push(
        '6b Fee: per person',
        '/create/new',
        hint: 'Tap "Per person"',
      ),
      _Frame.push(
        '6c Fee: split total',
        '/create/new',
        hint: 'Tap "Split total"',
      ),
      _Frame.push(
        '6i Category: Others',
        '/create/new',
        hint: 'Choose the Others category',
      ),
      _Frame.push(
        '6l Create session: filled',
        '/create/new',
        hint: 'Fill every field and scroll down',
      ),
      _Frame.push(
        '6a Missing fields',
        '/create/new',
        hint: 'Tap "Create session" with empty fields',
      ),
      _Frame.push(
        '6d Leave without creating?',
        '/create/new',
        hint: 'Type a name, then tap Close',
      ),
      _Frame.push('6e Location: map', '/create/location'),
      _Frame.push('6f Location: search', '/create/location/search'),
      _Frame.push(
        '6g Area for this pin',
        '/create/location',
        hint: 'Tap "Change"',
      ),
      _Frame.push('6h Venue details', '/create/location/details'),
      _Frame.tab(
        '6j Create entry: drafts',
        '/home',
        hint: 'Tap the Create tab',
      ),
      _Frame.push('6k Host again', '/create/new?hostAgain=s22'),
    ],
  ),
  (
    'Host',
    [
      _Frame.session('9i Your session', 's19'),
      _Frame.session('9e Under minimum', 's17'),
      _Frame.session('9u Ongoing', 's1'),
      _Frame.session('9w Ended', 's22'),
      _Frame.push('10a Edit session', '/session/s19/edit'),
      _Frame.push(
        '10b Create a new session?',
        '/session/s19/edit',
        hint: 'Change the start time, then tap "Save changes"',
      ),
      _Frame.session('10c Reschedule sheet', 's17', hint: 'Tap "Reschedule"'),
      _Frame.session(
        '10c Reschedule: time error',
        's17',
        hint: 'Tap "Reschedule", then pick today at a time before now',
      ),
      _Frame.session(
        '10d Cancel session',
        's17',
        hint: 'Tap "Cancel session"',
      ),
      _Frame.push('11a Participants', '/session/s19/participants'),
      _Frame.push('11a Participants: full', '/session/s1-full/participants'),
      _Frame.push('11b Mark attendance', '/session/s22/attendance'),
      _Frame.push('11c Invite friends', '/session/s1/invite'),
      _Frame.push(
        '11d Request approved',
        '/session/s19/participants',
        hint: 'Tap approve on Andre',
      ),
      _Frame.push(
        '11e Request declined',
        '/session/s19/participants',
        hint: 'Tap decline on Dita',
      ),
    ],
  ),
];

/// Debug-only index of the milestone-2 and milestone-3 Figma frames.
/// Tapping a row opens that frame's screen in the matching state.
class DevFramesScreen extends StatelessWidget {
  const DevFramesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const TikumPageHeader(title: 'Figma frames'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          for (final (title, frames) in _groups) ...[
            Padding(
              padding: const EdgeInsets.only(top: 16, bottom: 4),
              child: Text(title, style: TikumText.title16Bold),
            ),
            for (final frame in frames) _FrameRow(frame),
          ],
        ],
      ),
    );
  }
}

class _FrameRow extends StatelessWidget {
  const _FrameRow(this.frame);

  final _Frame frame;

  void _open(BuildContext context) {
    final route = frame.route;
    if (route == null) return;
    switch (frame.nav) {
      case _FrameNav.push:
        context.push(route);
      case _FrameNav.go:
        context.go(route);
      case _FrameNav.none:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final navigable = frame.nav != _FrameNav.none && frame.route != null;
    final subtitle = frame.subtitle;
    return Semantics(
      button: navigable,
      child: InkWell(
        onTap: navigable ? () => _open(context) : null,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: TikumColors.border)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(frame.name, style: TikumText.body15Medium),
                    if (subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        style: TikumText.body12.copyWith(
                          color: TikumColors.inkMuted,
                        ),
                      ),
                  ],
                ),
              ),
              if (navigable)
                const TikumIcon(
                  TikumIcons.chevronRight,
                  size: 18,
                  color: TikumColors.inkMuted,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
