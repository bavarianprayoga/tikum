# Plan: App shell and design system

**Source PRD**: `docs/prds/tikum-frontend.prd.md`
**Selected Milestone**: 1 — App shell and design system
**Complexity**: Medium

## Summary
Turn the Figma "Tikum Mockup 8 Golden Rules" design system into Flutter: dark theme tokens, the three typefaces, the icon set, and the generic components every later screen reuses. Wire a 5-tab shell (Home, Discover, Create, Inbox, Sessions) with the top bar's Notifications and Profile, each showing a placeholder until its milestone. No sample data or models yet; milestone 2 adds the data layer.

## Decisions this plan makes (team to confirm in the PR)
| Decision | Choice | Why |
|---|---|---|
| Router | `go_router` | Official package. `StatefulShellRoute` keeps a back stack per tab; invite links can open a route directly later |
| State management | `flutter_riverpod`, no code generation, **added in milestone 2** | M1 has no data, so adding it now would be unused |
| HTTP library | none until the API phase | Frontend only |
| Icons | Export the Figma icons as SVG, render with `flutter_svg` | The icons are single stroke vectors (2 px, round caps); exporting keeps them identical to the mockup |
| Fonts | Bundle the font files in the app (no runtime download) | Works offline; all three fonts are SIL OFL |
| Feature folders | Delete `features/activities`; rename `features/profile` → `features/users` | "Activities" became "Sessions" in Figma; `users` matches the API module |
| Theme | Dark only | PRD: light theme is out of scope. Light values stay in the Figma Theme collection |

## Patterns to Mirror
| Category | Source | Pattern |
|---|---|---|
| Folders | `app/CLAUDE.md` | Shared code in `lib/core/`, one folder per feature in `lib/features/<feature>/`, names match `api/src/<module>/` |
| Naming | Figma component sets (page `644:16270`) | Widget names and constructor options mirror Figma components and variant props: `Button(style: ButtonStyle.secondary, size: ButtonSize.small)` for `Button / Style=Secondary, Size=Small` |
| Tokens | Figma variable collection `Theme` (`VariableCollectionId:166:1572`), mode Dark | One Dart constant per variable, same names in camelCase (`Ink muted` → `inkMuted`) |
| Errors | — | No existing error handling in the app. M1 has no I/O, so none is added |
| Logging | — | None exists; none added |
| Tests | `app/test/widget_test.dart` | `flutter_test` widget tests in `app/test/`. The existing counter test breaks once `main.dart` changes and is replaced |
| Workflow | `README.md` (Team rules) | Branch from an up-to-date `main` as `feat/<name>`, merge through a PR one teammate approves |

## Design tokens (from Figma, Dark mode)
| Token | Hex | Token | Hex |
|---|---|---|---|
| canvas | `#0a0200` | accent | `#613dc1` |
| surface | `#1f1f1f` | alert | `#d7263d` |
| surfaceMuted | `#2c2b29` | alertSubtle | `#3a1d20` |
| ink | `#f3efe0` | scrim | `#000000` |
| inkMuted | `#b3b1a6` | category/automotive | `#d05353` |
| inkSubtle | `#7e7d76` | category/games | `#9366ab` |
| onInk | `#1f1f1f` | category/entertainment | `#cfac59` |
| onColor | `#f3efe0` | category/sports | `#6d9e88` |
| border | `#353432` | category/food & drinks | `#4a86c5` |
| borderStrong | `#55534e` | category/creative & learning | `#c46a95` |
| | | category/others | `#7d7a74` |

**Type** (the file has no text styles; this scale comes from the 5,299 text layers on the page):
- Plus Jakarta Sans (400/500/600/700): body and headings. Most used: 15 Medium, 14 Regular, 13 Medium/Regular, 12 Regular/Medium, 16 SemiBold, 20 SemiBold/Bold, 24 SemiBold.
- Barlow Condensed (600/700): caps labels and tags (12 Bold +6% tracking, 13 SemiBold/Bold), big numbers (20–22 Bold).
- Roboto Mono (400/500): meta text 11 px (times, counts).

**Shapes**: pill buttons radius 24 (Large h47, padding 14/20); chips radius 16 (h32); search field radius 22 (h42); tags radius 6 (h20); dialog radius 20 (w348, padding 24); session card radius 14. Frame width 412 (Android Compact).

## Files to Change
| File | Action | Why |
|---|---|---|
| `app/lib/features/activities/` | DELETE | Tab renamed to Sessions |
| `app/lib/features/profile/` | RENAME → `app/lib/features/users/` | Match API `users` module |
| `app/pubspec.yaml` | UPDATE | Add `go_router`, `flutter_svg`; declare fonts and `assets/icons/` |
| `app/assets/fonts/*.ttf` | CREATE | Plus Jakarta Sans, Barlow Condensed, Roboto Mono (only the weights above) |
| `app/assets/icons/*.svg` | CREATE | 53 icons from the `icon/*` sets (51 sets at 24 px, plus `eye` Show/Hide), and the tab bar and bell icons drawn inside `TabBar` and `TopBar` |
| `app/lib/core/theme.dart` | CREATE | Colour tokens, text styles, `ThemeData` (dark), status bar style |
| `app/lib/core/widgets/icon.dart` | CREATE | `TikumIcon(TikumIcons.chat, size: 20)` over the SVG assets, tinted by colour |
| `app/lib/core/widgets/buttons.dart` | CREATE | `Button` (Primary / Secondary / Destructive / Secondary Destructive × Large / Medium / Small), `TextButton`, `IconButton` |
| `app/lib/core/widgets/inputs.dart` | CREATE | `TextField` (Placeholder / Filled / Focused / Error, single / multi line), `SearchField`, `Toggle`, `Chip` (Category / Neutral), `SegmentedControl` |
| `app/lib/core/widgets/labels.dart` | CREATE | `Tag` (6 styles), `Badge`, `Avatar`, `Divider`, `SectionHeader`, `SectionTitle` |
| `app/lib/core/widgets/feedback.dart` | CREATE | `Dialog` + scrim, sheet scaffold (`SheetGrabber`, `SheetTitle`), `Toast`, `EmptyState`, `Notice`, `Callout` |
| `app/lib/core/widgets/bars.dart` | CREATE | `TopBar` (unread dot), `PageHeader`, `TabBar` (5 tabs, Create as the plus pill) |
| `app/lib/core/router.dart` | CREATE | `go_router` with a 5-branch shell; `/notifications`, `/profile` above the shell; `/dev/components` in debug builds |
| `app/lib/features/{home,discover,sessions,chats,notifications,users}/*_screen.dart` | CREATE | One placeholder screen per tab and top-bar target (`PageHeader` + `EmptyState`) |
| `app/lib/core/dev_components_screen.dart` | CREATE | Debug-only gallery of every M1 component, for side-by-side checks with Figma |
| `app/lib/main.dart` | UPDATE | `MaterialApp.router`, dark theme, title "Tikum" |
| `app/test/widget_test.dart` | DELETE | Counter test for the template app |
| `app/test/shell_test.dart` | CREATE | Shell navigation test (Task 8) |

Feature-specific components (`SessionCard`, `SessionTicket`, `SlotMeter`, `ChatMessage`, `Composer`, `MapView`, `FilterSheet`, rows, etc.) are built in the milestone whose screens first use them.

## Tasks
### Task 1: Branch and folder cleanup
- **Action**: From an up-to-date `main`, create `feat/app-shell`. `git rm` `features/activities/.gitkeep`; `git mv features/profile features/users`. Create `.claude/progress/app-shell.md` (gitignored) and update it after each task.
- **Mirror**: README team rules.
- **Validate**: `git status` shows one delete and one rename.

### Task 2: Fonts, icons, dependencies
- **Action**: `flutter pub add go_router flutter_svg`. Add the 8 font files (Plus Jakarta Sans 400/500/600/700, Barlow Condensed 600/700, Roboto Mono 400/500) under `assets/fonts/` and declare 3 families in `pubspec.yaml`. Export the `Size=24` variant of each of the 51 `icon/*` sets, both `icon/eye` states, and the icons drawn inside `TabBar` (Home, Discover, Inbox, Sessions) and `TopBar` (bell) as SVG into `assets/icons/<name>.svg`, keeping Figma's names (`chevron-right.svg`).
- **Mirror**: Figma component names.
- **Validate**: `flutter pub get` succeeds alongside `material_ui`; the icon count matches the Figma set count.

### Task 3: Theme
- **Action**: In `core/theme.dart`, define `TikumColors` (the tokens table, as a `ThemeExtension`), a category colour lookup by category slug, `TikumText` (named styles from the type list), and `tikumDarkTheme` (`ThemeData`: scaffold = canvas, Plus Jakarta Sans default, colour scheme from tokens, light status-bar icons).
- **Mirror**: Figma variable names.
- **Validate**: `flutter analyze` clean.

### Task 4: Icon widget
- **Action**: `TikumIcon` renders `assets/icons/<name>.svg` at 14/16/18/20/24 px, tinted with the given colour (default `ink`). The `TikumIcons` enum lists every exported icon.
- **Validate**: The gallery (Task 7) shows all icons in ink colour.

### Task 5: Shared components
- **Action**: Build the widgets listed under `core/widgets/` in Files to Change. Each one matches its Figma component's variants, sizes, radii, padding and colours. Tap targets are at least 48 px, and icon-only buttons get a semantic label.
- **Mirror**: Figma variant props become constructor enums. Read each component with `get_design_context` before coding it.
- **Validate**: Each component appears in the gallery and matches its Figma component in a side-by-side screenshot.

### Task 6: Router, shell, placeholders
- **Action**: `core/router.dart` uses a `StatefulShellRoute.indexedStack` with branches `/home`, `/discover`, `/create`, `/inbox`, `/sessions`, wrapped in a scaffold with `TopBar` + `TabBar`. `/notifications` and `/profile` open above the shell with a back button. Each placeholder screen shows the Figma page title and an `EmptyState` ("Coming in milestone N"). `main.dart` switches to `MaterialApp.router`.
- **Mirror**: Figma `TopBar` (title left; bell with unread dot and avatar right) and `TabBar` (`Active=` variants).
- **Validate**: The app runs on the emulator, every tab is reachable, and back from Notifications/Profile returns to the same tab.

### Task 7: Debug component gallery
- **Action**: The `/dev/components` route exists only when `kDebugMode`, opened from a debug-only button on the Profile placeholder. It lists every M1 widget in all its variants.
- **Validate**: Screenshots of the gallery next to the Figma components show no material difference.

### Task 8: Tests
- **Action**: Replace `widget_test.dart` with `shell_test.dart`. The app starts on Home; tapping each tab shows its page; the bell opens Notifications and back returns to the previous tab; the avatar opens Profile.
- **Mirror**: `flutter_test` widget tests.
- **Validate**: `flutter test` passes.

### Task 9: Visual check and PR
- **Action**: On the emulator, screenshot Home with the TopBar and each `TabBar` state, and compare them with Figma `4a Home` and the `TabBar` / `TopBar` sets. Fix any differences, then open a PR `feat/app-shell` → `main` that lists the new dependencies and folder renames for the team to approve, with screenshots.
- **Validate**: CI (`flutter analyze`, `flutter test`, API jobs) is green.

## Validation
```bash
cd app
flutter pub get
flutter analyze
flutter test
flutter run   # emulator: check tabs, top bar, /dev/components
```

## Risks
| Risk | Likelihood | Mitigation |
|---|---|---|
| `go_router` or `flutter_svg` conflicts with the new `material_ui` package | Medium | Resolve in Task 2 before any widget work; if it fails, pin versions or drop to `Navigator` with an `IndexedStack` |
| Exported SVGs carry hard-coded colours | Medium | Tint with a colour filter in `TikumIcon`; check one icon in the gallery before exporting the rest |
| Category slugs aren't defined yet (3.3.4 only shows `sports`) | High | Use `sports`, `games`, `automotive`, `food_drinks`, `entertainment`, `creative_learning`, `others` and ask the backend teammate to use the same in `supabase/seed.sql` |
| Teammates reject a library or folder rename | Medium | Called out at the top of the PR before merge; nothing else depends on it yet |
| Figma frames are 412 px wide; real phones vary | Medium | Use flexible layouts (fill width, no fixed screen width); check on a 360 px emulator too |

## Acceptance
- [ ] All tasks complete
- [ ] `flutter analyze` and `flutter test` pass locally and in CI
- [ ] Every M1 component in the gallery matches its Figma component
- [ ] All 5 tabs, Notifications and Profile are reachable; back navigation keeps the tab
- [ ] PR lists the libraries and folder renames for team approval
