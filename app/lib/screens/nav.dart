// Getting around (P12, docs/ux-round-2026-09-18.md §1).
//
// "Right now we don't have any at all - have to close the app." Every screen
// did have a back button; what was missing on a desktop was a way HOME, any
// keyboard shortcut, a menu, and a window title saying where you are — so
// the way back was not found, which on a Mac is the same as not there. This
// file is all four: a Studies button beside every back button, Esc / ⌘[ /
// ⌘⇧H / ⌘R, a native Go menu, and a title that follows the screen.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'regions_screen.dart';

final navigatorKey = GlobalKey<NavigatorState>();

/// Back one screen. Respects a screen that refuses to be left (a region
/// download in progress), exactly like its own back button.
Future<void> goBack() async {
  await navigatorKey.currentState?.maybePop();
}

/// All the way back to Studies, one screen at a time so any screen that
/// refuses to be left still gets its say.
Future<void> goHome() async {
  final nav = navigatorKey.currentState;
  if (nav == null) return;
  while (nav.canPop()) {
    if (!await nav.maybePop()) break;
  }
}

/// The Regions page, from wherever you are.
Future<void> goRegions() async {
  await goHome();
  final nav = navigatorKey.currentState;
  if (nav == null || nav.canPop()) return;
  nav.push(MaterialPageRoute(builder: (_) => const RegionsScreen()));
}

/// Esc: leave a text field first (typing a coordinate and pressing Esc should
/// not throw away the screen), otherwise back — which also closes a dialog.
void _escape() {
  final focus = FocusManager.instance.primaryFocus;
  final ctx = focus?.context;
  if (ctx != null &&
      (ctx.widget is EditableText ||
          ctx.findAncestorWidgetOfExactType<EditableText>() != null) &&
      ModalRoute.of(ctx) is PageRoute) {
    focus!.unfocus();
    return;
  }
  goBack();
}

const _home = SingleActivator(LogicalKeyboardKey.keyH, meta: true, shift: true);
const _regions = SingleActivator(LogicalKeyboardKey.keyR, meta: true);
const _back = SingleActivator(LogicalKeyboardKey.bracketLeft, meta: true);
const _homeCtrl =
    SingleActivator(LogicalKeyboardKey.keyH, control: true, shift: true);
const _regionsCtrl = SingleActivator(LogicalKeyboardKey.keyR, control: true);
const _backCtrl =
    SingleActivator(LogicalKeyboardKey.bracketLeft, control: true);

/// Wraps the navigator: keyboard shortcuts everywhere (Mac, Windows, and iPad
/// with a keyboard), and on the Mac the menu bar.
class AppNavigation extends StatelessWidget {
  final Widget child;
  const AppNavigation({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    Widget w = CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): _escape,
        _back: goBack,
        _home: goHome,
        _regions: goRegions,
        _backCtrl: goBack,
        _homeCtrl: goHome,
        _regionsCtrl: goRegions,
      },
      child: Focus(autofocus: true, child: child),
    );
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      w = PlatformMenuBar(menus: _macMenus(), child: w);
    }
    return w;
  }
}

/// The Mac menu bar: the standard application and window items, and Go.
/// Provided items are offered only where the platform has them.
List<PlatformMenuItem> _macMenus() {
  List<PlatformMenuItem> provided(List<PlatformProvidedMenuItemType> types) => [
        for (final t in types)
          if (PlatformProvidedMenuItem.hasMenu(t)) PlatformProvidedMenuItem(type: t),
      ];
  PlatformMenuItemGroup group(List<PlatformMenuItem> items) =>
      PlatformMenuItemGroup(members: items);
  return [
    PlatformMenu(label: 'SpaceSyntaxApp', menus: [
      group(provided([PlatformProvidedMenuItemType.about])),
      group(provided([PlatformProvidedMenuItemType.servicesSubmenu])),
      group(provided([
        PlatformProvidedMenuItemType.hide,
        PlatformProvidedMenuItemType.hideOtherApplications,
        PlatformProvidedMenuItemType.showAllApplications,
      ])),
      group(provided([PlatformProvidedMenuItemType.quit])),
    ]),
    PlatformMenu(label: 'Go', menus: [
      group(const [
        PlatformMenuItem(label: 'Studies', shortcut: _home, onSelected: goHome),
        PlatformMenuItem(label: 'Regions', shortcut: _regions, onSelected: goRegions),
      ]),
      group(const [
        PlatformMenuItem(label: 'Back', shortcut: _back, onSelected: goBack),
      ]),
    ]),
    PlatformMenu(label: 'Window', menus: [
      group(provided([
        PlatformProvidedMenuItemType.minimizeWindow,
        PlatformProvidedMenuItemType.zoomWindow,
        PlatformProvidedMenuItemType.toggleFullScreen,
      ])),
      group(provided([PlatformProvidedMenuItemType.arrangeWindowsInFront])),
    ]),
  ];
}

const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);

/// The round control every screen already uses for back.
class RoundNavButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  const RoundNavButton(
      {super.key, required this.icon, required this.tooltip, this.onTap});

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(22),
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: _surface,
              border: Border.all(color: _border),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Icon(icon,
                size: 18,
                color: onTap == null
                    ? const Color(0xFF4A5461)
                    : const Color(0xFFB8C2CE)),
          ),
        ),
      );
}

String get _cmd => Platform.isMacOS || Platform.isIOS ? '⌘' : 'Ctrl+';

/// Back and Studies, side by side, top left — the same two on every screen.
/// [onBack] defaults to popping this screen; null [enabled] greys both out.
class BackHome extends StatelessWidget {
  final VoidCallback? onBack;
  final bool enabled;
  final bool showHome;
  const BackHome({
    super.key,
    this.onBack,
    this.enabled = true,
    this.showHome = true,
  });

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        RoundNavButton(
          icon: Icons.arrow_back,
          tooltip: 'Back (Esc)',
          onTap: enabled ? (onBack ?? () => Navigator.of(context).maybePop()) : null,
        ),
        if (showHome) ...[
          const SizedBox(width: 8),
          RoundNavButton(
            icon: Icons.home_outlined,
            tooltip: 'Studies ($_cmd⇧H)',
            onTap: enabled ? goHome : null,
          ),
        ],
      ]);
}

const _window = MethodChannel('dev.leandrop0x.foreground/window');

/// Sets the Mac window's title while this screen is the one in front: the
/// most recently shown title wins, and closing a screen restores the one
/// behind it. Nothing on phones, where there is no title bar.
class WindowTitle extends StatefulWidget {
  final String title;
  final Widget child;
  const WindowTitle({super.key, required this.title, required this.child});

  @override
  State<WindowTitle> createState() => _WindowTitleState();
}

class _WindowTitleState extends State<WindowTitle> {
  static final _stack = <_WindowTitleState>[];

  void _apply() {
    if (!Platform.isMacOS && !Platform.isWindows && !Platform.isLinux) return;
    _window.invokeMethod('setTitle', widget.title).catchError((_) => null);
  }

  @override
  void initState() {
    super.initState();
    _stack.add(this);
    _apply();
  }

  @override
  void didUpdateWidget(WindowTitle old) {
    super.didUpdateWidget(old);
    if (old.title != widget.title && _stack.isNotEmpty && _stack.last == this) {
      _apply();
    }
  }

  @override
  void dispose() {
    final wasTop = _stack.isNotEmpty && _stack.last == this;
    _stack.remove(this);
    if (wasTop && _stack.isNotEmpty) _stack.last._apply();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
