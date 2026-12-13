import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme.dart';

/// One value per SVG in app/assets/icons/. `file` is the asset name without extension.
enum TikumIcons {
  alert('alert'),
  archive('archive'),
  arrowLeft('arrow-left'),
  ban('ban'),
  bell('bell'),
  bellOff('bell-off'),
  calendar('calendar'),
  camera('camera'),
  caretDown('caret-down'),
  chat('chat'),
  check('check'),
  checkDouble('check-double'),
  chevronDown('chevron-down'),
  chevronLeft('chevron-left'),
  chevronRight('chevron-right'),
  clear('clear'),
  clock('clock'),
  coins('coins'),
  compose('compose'),
  copy('copy'),
  create('create'),
  discover('discover'),
  download('download'),
  eye('eye'),
  eyeOff('eye-off'),
  file('file'),
  fileText('file-text'),
  filter('filter'),
  flag('flag'),
  forward('forward'),
  help('help'),
  history('history'),
  home('home'),
  image('image'),
  inbox('inbox'),
  info('info'),
  key('key'),
  link('link'),
  locate('locate'),
  lock('lock'),
  logout('logout'),
  mail('mail'),
  minus('minus'),
  more('more'),
  pencil('pencil'),
  pin('pin'),
  plus('plus'),
  pushpin('pushpin'),
  repeat('repeat'),
  reply('reply'),
  search('search'),
  send('send'),
  sessions('sessions'),
  settings('settings'),
  shield('shield'),
  shieldCheck('shield-check'),
  shieldX('shield-x'),
  star('star'),
  tag('tag'),
  ticket('ticket'),
  trash('trash'),
  user('user'),
  userPlus('user-plus'),
  users('users'),
  x('x');

  const TikumIcons(this.asset);
  final String asset;
}

/// SVG icon tinted with `color` (ColorFilter srcIn). Excluded from semantics
/// unless semanticLabel is set.
class TikumIcon extends StatelessWidget {
  const TikumIcon(
    this.icon, {
    super.key,
    this.size = 24,
    this.color,
    this.semanticLabel,
  });

  final TikumIcons icon;
  final double size;

  /// Defaults to the palette's ink.
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final svg = SvgPicture.asset(
      'assets/icons/${icon.asset}.svg',
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(
        color ?? context.colors.ink,
        BlendMode.srcIn,
      ),
    );
    final label = semanticLabel;
    if (label == null) {
      return ExcludeSemantics(child: svg);
    }
    return Semantics(
      label: label,
      image: true,
      child: ExcludeSemantics(child: svg),
    );
  }
}
