import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/widgets/bars.dart';
import '../core/widgets/icon.dart';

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
      _Frame.auth(
        '1a Login: error',
        'Log out, continue with alvin@mail.com, then submit a short password',
      ),
      _Frame.auth(
        '1e Reset link sent',
        'On the password page, tap "Forgot password?", then "Send reset link"',
      ),
      _Frame.auth('1b Sign up', 'Log out, then continue with a new email'),
      _Frame.auth(
        '1b Sign up: error',
        'On Create a password, use a short password or two different ones',
      ),
      _Frame.auth(
        '1c Onboarding',
        'Sign up, or tap "Choose interests" on Home for the interests',
      ),
      _Frame.auth(
        '1d Reset password',
        'On the password page, tap "Forgot password?"',
      ),
    ],
  ),
  (
    'Tabs',
    [
      _Frame.tab('4a Home', '/home'),
      _Frame.tab(
        '4b Home (no interests)',
        '/home',
        hint: 'Skip the interests after sign up',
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
      _Frame.tab(
        '8b Sessions (nothing today)',
        '/sessions',
        hint: 'Shown when nothing is scheduled today; sample data has sessions today, so the list opens at Today',
      ),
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
      _Frame.session(
        '9z Share link',
        's11',
        hint: 'More, then Share link opens the Android share sheet',
      ),
      _Frame.session(
        '9aa Add to calendar',
        's11',
        hint: 'More, then Add to calendar opens the phone calendar app',
      ),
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
        '10e Edit session (scrolled)',
        '/session/s19/edit',
        hint: 'Scroll down to the Creates a new session fields',
      ),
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
      _Frame.session('10d Cancel session', 's17', hint: 'Tap "Cancel session"'),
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
  (
    'Chat',
    [
      _Frame.tab('7a Social: Messages', '/inbox'),
      _Frame.tab('7c Social: Friends', '/inbox', hint: 'Tap "Friends"'),
      _Frame.push('7b Message requests', '/message-requests'),
      _Frame.push(
        '7b Request deleted',
        '/message-requests',
        hint: 'Tap "Delete" on Andre',
      ),
      _Frame.push('12a Session chat', '/chat/c-s1'),
      _Frame.push(
        '12a Message unsent',
        '/chat/c-s1',
        hint: 'Long-press your message, then "Unsend message"',
      ),
      _Frame.push(
        '12b DM options sheet',
        '/chat/c-dm-raka',
        hint: 'Tap the more button',
      ),
      _Frame.push('12c Archived chat', '/chat/c-s5'),
      _Frame.push('12d Direct chat', '/chat/c-dm-raka'),
      _Frame.push('12e Group chat', '/chat/c-sunmori'),
      _Frame.push('12f New message', '/new-message'),
      _Frame.push(
        '12g Message options',
        '/chat/c-s1',
        hint: 'Long-press a message from Raka',
      ),
      _Frame.push(
        '12g Own message options',
        '/chat/c-s1',
        hint: 'Long-press your message',
      ),
      _Frame.push('12i Session chat: Badminton', '/chat/c-s11'),
      _Frame.push('12j Session chat: Futsal', '/chat/c-s13'),
      _Frame.push('12k Session chat: Car Meetup', '/chat/c-s17'),
      _Frame.push('12l Session chat: Coffee Cupping', '/chat/c-s19'),
      _Frame.push('12m Archived chat: Futsal 5v5 (8 Nov)', '/chat/c-s12'),
      _Frame.push(
        '12n Archived chat: Padel for Beginners (13 Nov)',
        '/chat/c-s9',
      ),
      _Frame.push(
        '12o Message request chat',
        '/chat/c-dm-andre',
        hint: 'Tap the more button for the options',
      ),
      _Frame.push(
        '12p Attach sheet',
        '/chat/c-s1',
        hint: 'Tap the image button',
      ),
      _Frame.push(
        '12q Attachments picked',
        '/chat/c-s1',
        hint: 'Tap the image button, "Choose photos or videos", pick, "Add"',
      ),
      _Frame.push(
        '12q More than 10 items',
        '/chat/c-s1',
        hint: 'Pick 11 or more items (use "Add more")',
      ),
      _Frame.push(
        '12r Album sent',
        '/chat/c-s1',
        hint: 'Pick two or more items, add a caption, tap Send',
      ),
      _Frame.push('12s Media viewer', '/chat/c-dm-raka/media/m-dm-raka-1/0'),
      _Frame.push(
        '12s Saved to gallery',
        '/chat/c-dm-raka/media/m-dm-raka-1/0',
        hint: 'Tap download',
      ),
      _Frame.push('12t Media viewer: own photo', '/chat/c-s1/media/m-s1-5/0'),
    ],
  ),
  (
    'Profile & settings',
    [
      _Frame.push('2a Profile', '/profile'),
      _Frame.push(
        '2a Profile saved',
        '/profile',
        hint: 'Tap "Edit profile", then "Save changes"',
      ),
      _Frame.push('2b Edit profile', '/profile/edit'),
      _Frame.push(
        '2b Discard changes?',
        '/profile/edit',
        hint: 'Change a field, then tap Back',
      ),
      _Frame.push('2c Other profile: Raka', '/user/u-raka'),
      _Frame.push('2c Lina requested', '/user/u-lina'),
      _Frame.push('2c Unfriend dialog', '/user/u-raka', hint: 'Tap "Friends"'),
      _Frame.push('2d Friends', '/friends'),
      _Frame.push('2e Settings', '/settings'),
      _Frame.push('2f Change password', '/settings/password'),
      _Frame.push(
        '2f Change password: error',
        '/settings/password',
        hint: 'Type two different new passwords, then "Update password"',
      ),
      _Frame.push('2g Blocked users', '/settings/blocked'),
      _Frame.push(
        '2h Log out / Delete account',
        '/settings',
        hint: 'Scroll down, tap "Log out" or "Delete account"',
      ),
      _Frame.push(
        '2i Settings: lower sections',
        '/settings',
        hint: 'Scroll down',
      ),
      _Frame.push('2j Add friends', '/friends/add'),
      _Frame.push('2k Text size sheet', '/settings', hint: 'Tap "Text size"'),
      _Frame.push('2k Theme sheet', '/settings', hint: 'Tap "Theme"'),
    ],
  ),
  (
    'Notifications',
    [
      _Frame.push('3a Notifications: Sessions', '/notifications'),
      _Frame.push(
        '3a Invitation declined',
        '/notifications',
        hint: 'Tap Morning Run 5K, then "Decline", then Back',
      ),
      _Frame.push(
        '3b Notifications: System',
        '/notifications',
        hint: 'Tap "System"',
      ),
      _Frame.tab(
        '3c Unread bell',
        '/home',
        hint: 'The bell shows a dot while notifications are unread',
      ),
      _Frame.push(
        '3d Notifications: Friends',
        '/notifications',
        hint: 'Tap "Friends"',
      ),
      _Frame.push(
        '3d Friend request declined',
        '/notifications',
        hint: 'Tap "Friends", then "Decline" on Nadia',
      ),
    ],
  ),
  (
    'Report',
    [
      _Frame.session('9g Report host', 's11', hint: 'Tap "Report host"'),
      _Frame.session(
        '9l Report session',
        's11',
        hint: 'Tap the more button, then "Report session"',
      ),
      _Frame.push(
        '12h Report message',
        '/chat/c-s1',
        hint: 'Long-press a message from Raka, then "Report message"',
      ),
      _Frame.session(
        '9a Report sent',
        's11',
        hint: 'Tap "Report host", pick a reason, then "Submit report"',
      ),
      _Frame.push(
        '12a Report sent',
        '/chat/c-s1',
        hint: 'Report a message from Raka, pick a reason, then "Submit report"',
      ),
    ],
  ),
  (
    'Built in Flutter (not in Figma)',
    [
      _Frame.push('Help & feedback', '/settings/help'),
      _Frame.push('Terms & privacy policy', '/settings/terms'),
    ],
  ),
];

/// Debug-only index of the milestone-2 to milestone-5 Figma frames.
/// Tapping a row opens that frame's screen in the matching state.
class DevFramesScreen extends StatelessWidget {
  const DevFramesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const TikumPageHeader(title: 'Figma frames'),
      body: ListView(
        padding: TikumInsets.page,
        children: [
          for (final (title, frames) in _groups) ...[
            Padding(
              padding: const EdgeInsets.only(
                top: TikumSpace.lg,
                bottom: TikumSpace.xs,
              ),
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
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: context.colors.border)),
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
                          color: context.colors.inkMuted,
                        ),
                      ),
                  ],
                ),
              ),
              if (navigable)
                TikumIcon(
                  TikumIcons.chevronRight,
                  size: 18,
                  color: context.colors.inkMuted,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
