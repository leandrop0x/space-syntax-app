// On-device analyst profile (first name + last name), prompted once on first
// start to personalise the app header ("[Logo] Leandro's SpaceSyntax App") and
// optionally credit PDF Atlas covers and REPRODUCE.txt exports.
//
// Stored strictly on-device in `$appDocs/profile.json` — no accounts, no
// servers, never transmitted anywhere.

import 'dart:convert';
import 'dart:io';

import 'paths.dart' show appDocs;

const _profileFile = 'profile.json';

class UserProfile {
  final String firstName;
  final String lastName;
  final DateTime updated;

  const UserProfile({
    required this.firstName,
    required this.lastName,
    required this.updated,
  });

  String get fullName => '$firstName $lastName'.trim();

  /// "Leandro's SpaceSyntax App" (or "Carlos' SpaceSyntax App" when first name
  /// ends with 's').
  String get possessiveAppTitle {
    final f = firstName.trim();
    if (f.isEmpty) return 'SpaceSyntax App';
    final suffix = f.toLowerCase().endsWith('s') ? "'" : "'s";
    return '$f$suffix SpaceSyntax App';
  }

  Map<String, dynamic> toJson() => {
        'first_name': firstName.trim(),
        'last_name': lastName.trim(),
        'updated': updated.toUtc().toIso8601String(),
      };

  static UserProfile? fromJson(Map<String, dynamic> m) {
    final first = '${m['first_name'] ?? ''}'.trim();
    final last = '${m['last_name'] ?? ''}'.trim();
    if (first.isEmpty || last.isEmpty) return null;
    final upd = DateTime.tryParse('${m['updated']}')?.toUtc() ??
        DateTime.now().toUtc();
    return UserProfile(firstName: first, lastName: last, updated: upd);
  }

  static UserProfile? load(String docs) {
    try {
      final f = File('$docs/$_profileFile');
      if (!f.existsSync()) return null;
      return fromJson(jsonDecode(f.readAsStringSync()) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  static void save(String docs, UserProfile profile) {
    final dir = Directory(docs)..createSync(recursive: true);
    final f = File('${dir.path}/$_profileFile');
    final tmp = File('${f.path}.tmp')
      ..writeAsStringSync(jsonEncode(profile.toJson()));
    tmp.renameSync(f.path);
  }

  /// Convenience loader using [appDocs]; returns null safely if paths are not
  /// yet initialized (e.g. bare unit tests).
  static UserProfile? loadCurrent() {
    try {
      return load(appDocs);
    } catch (_) {
      return null;
    }
  }
}
