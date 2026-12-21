// Required first-start name entry screen so the app opens personalised as
// "[Logo] <FirstName>'s SpaceSyntax App". Stored strictly on-device.

import 'package:flutter/material.dart';

import '../paths.dart' show appDocs;
import '../user_profile.dart';

const _bg = Color(0xFF10141A);
const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);
const _teal = Color(0xFF3FB3C6);
const _err = Color(0xFFE24B3B);

/// Shared brand lockup: **Logo first** on the left, then
/// `"<FirstName>'s SpaceSyntax App"` right beside it.
class BrandTitleLockup extends StatelessWidget {
  final UserProfile? profile;
  final double iconSize;
  final double fontSize;
  final VoidCallback? onTap;

  const BrandTitleLockup({
    super.key,
    required this.profile,
    this.iconSize = 28,
    this.fontSize = 18,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final title = profile?.possessiveAppTitle ?? 'SpaceSyntax App';
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(iconSize * 0.24),
          child: Image.asset(
            'assets/icon.png',
            key: const ValueKey('brand-logo'),
            width: iconSize,
            height: iconSize,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => Container(
              width: iconSize,
              height: iconSize,
              color: _surface,
              alignment: Alignment.center,
              child: Icon(Icons.hub_outlined, size: iconSize * 0.65, color: _teal),
            ),
          ),
        ),
        SizedBox(width: iconSize * 0.36),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              title,
              key: const ValueKey('brand-title'),
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: FontWeight.w600,
                color: _text,
                letterSpacing: -0.2,
              ),
            ),
          ),
        ),
      ],
    );
    if (onTap == null) return row;
    return Tooltip(
      message: 'Edit your name',
      child: InkWell(
        key: const ValueKey('brand-title-tap'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: row,
        ),
      ),
    );
  }
}

/// Gate placed at the root of [ForegroundApp]: requires First Name and Last
/// Name once on first start before entering [child].
class ProfileGate extends StatefulWidget {
  final Widget child;
  final String? docsPath;

  const ProfileGate({super.key, required this.child, this.docsPath});

  @override
  State<ProfileGate> createState() => _ProfileGateState();
}

class _ProfileGateState extends State<ProfileGate> {
  UserProfile? _profile;

  String get _docs => widget.docsPath ?? appDocs;

  @override
  void initState() {
    super.initState();
    _profile = UserProfile.load(_docs);
  }

  void _saved(UserProfile p) {
    UserProfile.save(_docs, p);
    setState(() => _profile = p);
  }

  @override
  Widget build(BuildContext context) {
    if (_profile == null) {
      return WelcomeProfileScreen(onSaved: _saved);
    }
    return widget.child;
  }
}

/// First-start personalisation screen requiring First Name and Last Name.
class WelcomeProfileScreen extends StatefulWidget {
  final void Function(UserProfile profile) onSaved;
  final UserProfile? initial;

  const WelcomeProfileScreen({
    super.key,
    required this.onSaved,
    this.initial,
  });

  @override
  State<WelcomeProfileScreen> createState() => _WelcomeProfileScreenState();
}

class _WelcomeProfileScreenState extends State<WelcomeProfileScreen> {
  late final TextEditingController _first;
  late final TextEditingController _last;
  final _lastFocus = FocusNode();
  String? _error;

  @override
  void initState() {
    super.initState();
    _first = TextEditingController(text: widget.initial?.firstName ?? '');
    _last = TextEditingController(text: widget.initial?.lastName ?? '');
  }

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _lastFocus.dispose();
    super.dispose();
  }

  UserProfile? get _previewProfile {
    final f = _first.text.trim();
    if (f.isEmpty) return null;
    return UserProfile(
      firstName: f,
      lastName: _last.text.trim(),
      updated: DateTime.now().toUtc(),
    );
  }

  void _submit() {
    final first = _first.text.trim();
    final last = _last.text.trim();
    if (first.isEmpty || last.isEmpty) {
      setState(() => _error = 'Please enter both your first name and last name.');
      return;
    }
    widget.onSaved(UserProfile(
      firstName: first,
      lastName: last,
      updated: DateTime.now().toUtc(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: _surface,
                  border: Border.all(color: _border),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    BrandTitleLockup(
                      profile: _previewProfile,
                      iconSize: 34,
                      fontSize: 18.5,
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Welcome — enter your name to personalise your app and '
                      'credit your exported reports.',
                      style: TextStyle(fontSize: 13.5, color: _dim, height: 1.45),
                    ),
                    const SizedBox(height: 20),
                    TextField(
                      key: const ValueKey('profile-first-name'),
                      controller: _first,
                      autofocus: true,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      onChanged: (_) => setState(() => _error = null),
                      onSubmitted: (_) => _lastFocus.requestFocus(),
                      style: const TextStyle(color: _text, fontSize: 15),
                      decoration: InputDecoration(
                        labelText: 'First name',
                        hintText: 'e.g. Leandro',
                        labelStyle: const TextStyle(color: _dim),
                        hintStyle: const TextStyle(color: _dim),
                        filled: true,
                        fillColor: _bg,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: _border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: _border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: _teal, width: 1.4),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      key: const ValueKey('profile-last-name'),
                      controller: _last,
                      focusNode: _lastFocus,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.done,
                      onChanged: (_) => setState(() => _error = null),
                      onSubmitted: (_) => _submit(),
                      style: const TextStyle(color: _text, fontSize: 15),
                      decoration: InputDecoration(
                        labelText: 'Last name',
                        hintText: 'e.g. Poco',
                        labelStyle: const TextStyle(color: _dim),
                        hintStyle: const TextStyle(color: _dim),
                        filled: true,
                        fillColor: _bg,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: _border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: _border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: _teal, width: 1.4),
                        ),
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        key: const ValueKey('profile-error'),
                        style: const TextStyle(color: _err, fontSize: 12.5),
                      ),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      key: const ValueKey('profile-continue'),
                      onPressed: _submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: _teal,
                        foregroundColor: const Color(0xFF0A1016),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Continue',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Saved only on this device — no account, nothing sent to any server.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11.5, color: _dim),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Dialog to update First Name and Last Name anytime from the Library header.
Future<UserProfile?> showEditProfileDialog(
  BuildContext context,
  UserProfile? current,
) async {
  final firstCtl = TextEditingController(text: current?.firstName ?? '');
  final lastCtl = TextEditingController(text: current?.lastName ?? '');
  String? err;
  final saved = await showDialog<UserProfile>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        backgroundColor: _surface,
        title: const Text(
          'Your name',
          style: TextStyle(color: _text, fontSize: 17),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('edit-profile-first'),
              controller: firstCtl,
              textCapitalization: TextCapitalization.words,
              style: const TextStyle(color: _text),
              decoration: const InputDecoration(
                labelText: 'First name',
                labelStyle: TextStyle(color: _dim),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('edit-profile-last'),
              controller: lastCtl,
              textCapitalization: TextCapitalization.words,
              style: const TextStyle(color: _text),
              decoration: const InputDecoration(
                labelText: 'Last name',
                labelStyle: TextStyle(color: _dim),
              ),
            ),
            if (err != null) ...[
              const SizedBox(height: 8),
              Text(err!, style: const TextStyle(color: _err, fontSize: 12)),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: _dim)),
          ),
          TextButton(
            onPressed: () {
              final f = firstCtl.text.trim();
              final l = lastCtl.text.trim();
              if (f.isEmpty || l.isEmpty) {
                setD(() => err = 'Both first and last name are required.');
                return;
              }
              Navigator.pop(
                ctx,
                UserProfile(
                  firstName: f,
                  lastName: l,
                  updated: DateTime.now().toUtc(),
                ),
              );
            },
            child: const Text('Save', style: TextStyle(color: _teal)),
          ),
        ],
      ),
    ),
  );
  firstCtl.dispose();
  lastCtl.dispose();
  return saved;
}
