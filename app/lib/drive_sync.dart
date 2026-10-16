// P34: pins and corrections between Android devices, through the user's own
// Google Drive app-data folder (scope drive.appdata and nothing else).
//
// This is the Android half of the cloud_sync.dart seam. What travels, and the
// rules that govern it (last writer wins per study, nothing is ever deleted by
// syncing, results never travel), are unchanged and live in cloud_sync.dart;
// this file only stores and fetches the same key/value pairs iCloud does: one
// Drive file per key, named exactly as the iCloud key (`study:<id>`,
// `studyw:<id>`, `studyr:<id>`), its content exactly the iCloud value.
//
// There is deliberately NO delete method anywhere in this file.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

import 'cloud_sync.dart' show CloudBackend;
import 'paths.dart' show appDocs;

const driveAppDataScope = 'https://www.googleapis.com/auth/drive.appdata';

/// One file in the app-data folder.
class DriveFile {
  final String id;
  final String name;
  final DateTime? modified;
  const DriveFile(this.id, this.name, this.modified);
}

/// What the backend needs from Drive. The real thing is [GoogleDriveFiles];
/// tests use a fake. No `delete` on purpose.
abstract class DriveFiles {
  /// True when this device already holds Drive permission (no prompt).
  Future<bool> ready();
  Future<List<DriveFile>> list();
  Future<String> read(String id);
  Future<DriveFile> create(String name, String content);
  Future<DriveFile> update(String id, String content);
}

/// The on/off switch (Library -> Sync pins with Google Drive). Off by default.
class DriveSyncSwitch {
  final File file;
  DriveSyncSwitch(this.file);
  bool get on {
    try {
      return file.existsSync();
    } catch (_) {
      return false;
    }
  }

  void set(bool v) {
    try {
      if (v) {
        file.writeAsStringSync('on');
      } else if (file.existsSync()) {
        file.deleteSync();
      }
    } catch (_) {}
  }
}

class DriveCloudBackend implements CloudBackend {
  final DriveFiles files;
  final DriveSyncSwitch Function() _switch;
  DriveCloudBackend(this.files, this._switch);

  // name -> what we last saw in Drive
  final _cache = <String, ({String id, DateTime? modified, String content})>{};
  Future<void> _tail = Future.value();

  @override
  bool get pollsOnForeground => true;

  /// Drive operations one at a time: pushes are fired without waiting, and two
  /// at once for a study not yet in Drive would create it twice.
  Future<T> _serial<T>(Future<T> Function() f) {
    final run = _tail.then((_) => f());
    _tail = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  @override
  Future<bool> available() async {
    if (!_switch().on) return false;
    try {
      return await files.ready();
    } catch (_) {
      return false;
    }
  }

  static bool _ours(String name) =>
      name.startsWith('study:') ||
      name.startsWith('studyw:') ||
      name.startsWith('studyr:');

  /// Newest file per name (another device racing us may have made a twin).
  Map<String, DriveFile> _newest(List<DriveFile> all) {
    final out = <String, DriveFile>{};
    for (final f in all) {
      if (!_ours(f.name)) continue;
      final have = out[f.name];
      if (have == null ||
          (f.modified ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true))
              .isAfter(have.modified ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true))) {
        out[f.name] = f;
      }
    }
    return out;
  }

  @override
  Future<Map<String, String>> getAll() => _serial(() async {
        final out = <String, String>{};
        final newest = _newest(await files.list());
        for (final f in newest.values) {
          final c = _cache[f.name];
          if (c != null && c.id == f.id && f.modified != null && c.modified == f.modified) {
            out[f.name] = c.content;
            continue;
          }
          try {
            final content = await files.read(f.id);
            _cache[f.name] = (id: f.id, modified: f.modified, content: content);
            out[f.name] = content;
          } catch (_) {
            // one unreadable file never costs the others
          }
        }
        return out;
      });

  @override
  Future<void> put(String key, String value) => _serial(() async {
        if (!_ours(key)) return;
        var c = _cache[key];
        if (c == null) {
          final f = _newest(await files.list())[key];
          if (f != null) {
            c = (id: f.id, modified: f.modified, content: '');
          }
        }
        if (c != null && c.content == value) return; // nothing to say
        final DriveFile f = c == null
            ? await files.create(key, value)
            : await files.update(c.id, value);
        _cache[key] = (id: f.id, modified: f.modified, content: value);
      });

  @override
  void onRemoteChange(void Function() cb) {
    // Drive has no push channel; the Library re-syncs on open and when the
    // app returns to the foreground (CloudBackend.pollsOnForeground).
  }
}

// ----------------------------------------------------------- the real Drive

class _AuthClient extends http.BaseClient {
  final Map<String, String> _headers;
  final http.Client _inner = http.Client();
  _AuthClient(this._headers);
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request..headers.addAll(_headers));
  @override
  void close() => _inner.close();
}

/// Drive v3 through `googleapis`, authorised with `google_sign_in` 7.x.
///
/// Authorisation only, never authentication: on Android sign-in needs a
/// serverClientId, authorisation (Play services) identifies the app by package
/// name and signing-key SHA-1 and does not. NOT exercised by the test suite
/// (no test touches a Google account).
class GoogleDriveFiles implements DriveFiles {
  static bool _inited = false;
  Future<void> _init() async {
    if (_inited) return;
    await GoogleSignIn.instance.initialize();
    _inited = true;
  }

  Future<Map<String, String>?> _headers({bool prompt = false}) async {
    await _init();
    final c = GoogleSignIn.instance.authorizationClient;
    return c.authorizationHeaders([driveAppDataScope], promptIfNecessary: prompt);
  }

  Future<T> _api<T>(Future<T> Function(drive.DriveApi) f) async {
    final h = await _headers();
    if (h == null) throw StateError('Drive permission missing');
    final client = _AuthClient(h);
    try {
      return await f(drive.DriveApi(client));
    } finally {
      client.close();
    }
  }

  @override
  Future<bool> ready() async => (await _headers()) != null;

  /// From a tap: asks for the Drive permission (account chooser + consent).
  /// Returns null on success, else a plain-language reason.
  static Future<String?> signIn() async {
    try {
      final g = GoogleDriveFiles();
      await g._init();
      await GoogleSignIn.instance.authorizationClient.authorizeScopes([driveAppDataScope]);
      return null;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return 'Cancelled.';
      debugPrint('drive sign-in: ${e.code} ${e.description}');
      return 'Could not sign in to Google (${e.code.name}).';
    } catch (e) {
      debugPrint('drive sign-in: $e');
      return 'Could not sign in to Google.';
    }
  }

  static Future<void> signOut() async {
    try {
      final g = GoogleDriveFiles();
      await g._init();
      await GoogleSignIn.instance.signOut();
    } catch (_) {}
  }

  @override
  Future<List<DriveFile>> list() => _api((api) async {
        final out = <DriveFile>[];
        String? page;
        do {
          final r = await api.files.list(
            spaces: 'appDataFolder',
            pageSize: 1000,
            pageToken: page,
            $fields: 'nextPageToken, files(id, name, modifiedTime)',
          );
          for (final f in r.files ?? const <drive.File>[]) {
            if (f.id != null && f.name != null) {
              out.add(DriveFile(f.id!, f.name!, f.modifiedTime?.toUtc()));
            }
          }
          page = r.nextPageToken;
        } while (page != null);
        return out;
      });

  @override
  Future<String> read(String id) => _api((api) async {
        final m = await api.files.get(id,
            downloadOptions: drive.DownloadOptions.fullMedia) as drive.Media;
        return utf8.decode(await m.stream.expand((c) => c).toList());
      });

  drive.Media _media(String content) {
    final b = utf8.encode(content);
    return drive.Media(Stream.value(b), b.length, contentType: 'application/json');
  }

  @override
  Future<DriveFile> create(String name, String content) => _api((api) async {
        final f = await api.files.create(
          drive.File(name: name, parents: ['appDataFolder']),
          uploadMedia: _media(content),
          $fields: 'id, name, modifiedTime',
        );
        return DriveFile(f.id!, f.name ?? name, f.modifiedTime?.toUtc());
      });

  @override
  Future<DriveFile> update(String id, String content) => _api((api) async {
        final f = await api.files.update(
          drive.File(),
          id,
          uploadMedia: _media(content),
          $fields: 'id, name, modifiedTime',
        );
        return DriveFile(f.id!, f.name ?? '', f.modifiedTime?.toUtc());
      });
}

// -------------------------------------------------------- wiring for the app

DriveSyncSwitch _appSwitch() => DriveSyncSwitch(File('$appDocs/.drive_sync'));

/// The Android backend: the real Drive behind the Library's switch.
CloudBackend androidDriveBackend() => DriveCloudBackend(GoogleDriveFiles(), _appSwitch);

/// What the Library's "Sync pins with Google Drive" switch does (Android).
class DriveSyncControl {
  static bool get isOn => _appSwitch().on;

  /// Signs in and asks for the Drive permission; the switch turns on only if
  /// that succeeded. Returns null on success, else why not.
  static Future<String?> turnOn() async {
    final why = await GoogleDriveFiles.signIn();
    if (why == null) _appSwitch().set(true);
    return why;
  }

  /// Signs out and stops syncing. Deletes nothing, here or in Drive.
  static Future<void> turnOff() async {
    _appSwitch().set(false);
    await GoogleDriveFiles.signOut();
  }
}
