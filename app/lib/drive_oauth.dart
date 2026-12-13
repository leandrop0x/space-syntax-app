// L3.1 (build 53): Cross-platform Google Drive OAuth 2.0 (PKCE) for macOS,
// iOS, Linux, and Windows, targeting `drive.appdata` only.
//
// - Desktop (macOS, Linux, Windows): RFC 8252 loopback redirect
//   (`http://127.0.0.1:<ephemeral-port>/callback`) + S256 PKCE in the user's
//   default browser, zero third-party SDKs.
// - iOS: native `ASWebAuthenticationSession` over the existing
//   `dev.leandrop0x.foreground/cloud` channel + S256 PKCE.
// - Refresh tokens live in:
//     * macOS / iOS: native Keychain (`SecItem*` on the cloud channel)
//     * Linux: `secret-tool` (libsecret) with chmod-0600 fallback file
//     * Windows: private file in the app container directory
//
// Android continues to use Play Services via `GoogleDriveFiles` in
// `drive_sync.dart` (identified by package name + signing SHA-1).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;

import 'drive_sync.dart' show DriveFile, DriveFiles, driveAppDataScope;
import 'paths.dart' show containerRoot;

const _cloudChannel = MethodChannel('dev.leandrop0x.foreground/cloud');
const _googleAuthEndpoint = 'https://accounts.google.com/o/oauth2/v2/auth';
const _googleTokenEndpoint = 'https://oauth2.googleapis.com/token';

/// OAuth 2.0 client IDs from Google Cloud project `spacesyntaxapp` (991993815670).
/// Passed at build time via `--dart-define` (or filled in once registered).
class DriveOAuthConfig {
  static const String desktopClientId = String.fromEnvironment(
    'DRIVE_DESKTOP_CLIENT_ID',
    defaultValue:
        '991993815670-rbeqd80j47jdbqv1nfb7cfetjepq49nm.apps.googleusercontent.com',
  );
  static const String desktopClientSecret = String.fromEnvironment(
    'DRIVE_DESKTOP_CLIENT_SECRET',
    defaultValue: '',
  );
  static const String iosClientId = String.fromEnvironment(
    'DRIVE_IOS_CLIENT_ID',
    defaultValue:
        '991993815670-h8oh5n7lnb5k44uf4p8osongfv0qojkv.apps.googleusercontent.com',
  );

  @visibleForTesting
  static String? debugDesktopClientId;
  @visibleForTesting
  static String? debugDesktopClientSecret;
  @visibleForTesting
  static String? debugIosClientId;

  static String get activeDesktopClientId =>
      debugDesktopClientId ?? desktopClientId;
  static String get activeDesktopClientSecret =>
      debugDesktopClientSecret ?? desktopClientSecret;
  static String get activeIosClientId => debugIosClientId ?? iosClientId;

  static bool get desktopConfigured => activeDesktopClientId.isNotEmpty;
  static bool get iosConfigured => activeIosClientId.isNotEmpty;

  /// Reversed iOS client ID used as the custom callback URL scheme
  /// (`com.googleusercontent.apps.<prefix>`).
  static String? iosCallbackScheme(String clientId) {
    const suffix = '.apps.googleusercontent.com';
    if (!clientId.endsWith(suffix)) return null;
    final prefix = clientId.substring(0, clientId.length - suffix.length);
    if (prefix.isEmpty) return null;
    return 'com.googleusercontent.apps.$prefix';
  }
}

/// Stored OAuth token bundle for Google Drive `drive.appdata`.
class OAuthTokens {
  final String accessToken;
  final String? refreshToken;
  final DateTime expiresAt;

  const OAuthTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });

  bool get isExpired =>
      DateTime.now().toUtc().isAfter(expiresAt.subtract(const Duration(seconds: 60)));

  Map<String, dynamic> toJson() => {
        'access_token': accessToken,
        if (refreshToken != null && refreshToken!.isNotEmpty)
          'refresh_token': refreshToken,
        'expires_at': expiresAt.toUtc().toIso8601String(),
      };

  static OAuthTokens? fromJson(Map<String, dynamic> m) {
    final access = m['access_token'] as String?;
    final exp = DateTime.tryParse('${m['expires_at']}')?.toUtc();
    if (access == null || access.isEmpty || exp == null) return null;
    return OAuthTokens(
      accessToken: access,
      refreshToken: m['refresh_token'] as String?,
      expiresAt: exp,
    );
  }
}

/// Secure token storage abstraction; tests inject an in-memory store.
abstract class OAuthTokenStore {
  Future<OAuthTokens?> read();
  Future<void> write(OAuthTokens tokens);
  Future<void> clear();
}

/// In-memory store for unit tests.
class MemoryTokenStore implements OAuthTokenStore {
  OAuthTokens? tokens;
  @override
  Future<OAuthTokens?> read() async => tokens;
  @override
  Future<void> write(OAuthTokens t) async => tokens = t;
  @override
  Future<void> clear() async => tokens = null;
}

/// Native Apple Keychain (iOS & macOS) via the `dev.leandrop0x.foreground/cloud`
/// channel (`SecItem*` in AppDelegate / MainFlutterWindow).
class AppleKeychainTokenStore implements OAuthTokenStore {
  static const _account = 'google_drive_oauth';

  @override
  Future<OAuthTokens?> read() async {
    try {
      final raw = await _cloudChannel
          .invokeMethod<String>('keychainGet', {'account': _account});
      if (raw == null || raw.isEmpty) return null;
      return OAuthTokens.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(OAuthTokens tokens) async {
    await _cloudChannel.invokeMethod('keychainSet', {
      'account': _account,
      'value': jsonEncode(tokens.toJson()),
    });
  }

  @override
  Future<void> clear() async {
    try {
      await _cloudChannel
          .invokeMethod('keychainDelete', {'account': _account});
    } catch (_) {}
  }
}

/// Linux (`secret-tool` when a keyring daemon is running, otherwise chmod-0600
/// file in app container) and Windows (private file in app container).
class DesktopTokenStore implements OAuthTokenStore {
  final File Function() _fallbackFile;
  DesktopTokenStore(this._fallbackFile);

  static const _service = 'dev.leandrop0x.foreground.drive';

  Future<bool> _hasSecretTool() async {
    if (!Platform.isLinux) return false;
    try {
      final r = await Process.run('which', const ['secret-tool']);
      return r.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<OAuthTokens?> read() async {
    if (await _hasSecretTool()) {
      try {
        final r = await Process.run(
          'secret-tool',
          const ['lookup', 'service', _service, 'account', 'oauth'],
        );
        if (r.exitCode == 0) {
          final raw = '${r.stdout}'.trim();
          if (raw.isNotEmpty) {
            return OAuthTokens.fromJson(
                jsonDecode(raw) as Map<String, dynamic>);
          }
        }
      } catch (_) {}
    }
    try {
      final f = _fallbackFile();
      if (!f.existsSync()) return null;
      return OAuthTokens.fromJson(
          jsonDecode(f.readAsStringSync()) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(OAuthTokens tokens) async {
    final encoded = jsonEncode(tokens.toJson());
    if (await _hasSecretTool()) {
      try {
        final p = await Process.start('secret-tool', const [
          'store',
          '--label=SpaceSyntaxApp Google Drive Sync',
          'service',
          _service,
          'account',
          'oauth',
        ]);
        p.stdin.write(encoded);
        await p.stdin.close();
        if (await p.exitCode == 0) return;
      } catch (_) {}
    }
    final f = _fallbackFile();
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(encoded);
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['600', f.path]);
      } catch (_) {}
    }
  }

  @override
  Future<void> clear() async {
    if (await _hasSecretTool()) {
      try {
        await Process.run(
          'secret-tool',
          const ['clear', 'service', _service, 'account', 'oauth'],
        );
      } catch (_) {}
    }
    try {
      final f = _fallbackFile();
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }
}

/// Cryptographically random URL-safe string (RFC 7636 PKCE verifier / state).
String randomUrlSafe(int bytes) {
  final rng = math.Random.secure();
  final data = List<int>.generate(bytes, (_) => rng.nextInt(256));
  return base64UrlEncode(data).replaceAll('=', '');
}

/// S256 PKCE challenge for [verifier].
String pkceChallenge(String verifier) =>
    base64UrlEncode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');

/// Builds Google's OAuth 2.0 authorization URL (`drive.appdata` only).
Uri buildGoogleAuthUri({
  required String clientId,
  required String redirectUri,
  required String state,
  required String codeChallenge,
}) =>
    Uri.parse(_googleAuthEndpoint).replace(queryParameters: {
      'client_id': clientId,
      'redirect_uri': redirectUri,
      'response_type': 'code',
      'scope': driveAppDataScope,
      'state': state,
      'code_challenge': codeChallenge,
      'code_challenge_method': 'S256',
      'access_type': 'offline',
      'prompt': 'consent',
    });

/// HTTP POST helper for token exchange & refresh; injectable in tests.
typedef TokenPostFn = Future<({int statusCode, String body})> Function(
  Uri uri,
  Map<String, String> formBody,
);

Future<({int statusCode, String body})> _defaultTokenPost(
  Uri uri,
  Map<String, String> formBody,
) async {
  final client = http.Client();
  try {
    final resp = await client
        .post(
          uri,
          headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
          body: formBody,
        )
        .timeout(const Duration(seconds: 20));
    return (statusCode: resp.statusCode, body: resp.body);
  } finally {
    client.close();
  }
}

/// Launches [uri] in the OS default browser on desktop platforms.
typedef BrowserLauncher = Future<bool> Function(Uri uri);

Future<bool> _defaultLaunchBrowser(Uri uri) async {
  final s = uri.toString();
  try {
    if (Platform.isMacOS) {
      final r = await Process.run('open', [s]);
      return r.exitCode == 0;
    }
    if (Platform.isLinux) {
      final r = await Process.run('xdg-open', [s]);
      return r.exitCode == 0;
    }
    if (Platform.isWindows) {
      final r = await Process.run('cmd', ['/c', 'start', '', s]);
      return r.exitCode == 0;
    }
  } catch (_) {}
  return false;
}

/// Manages PKCE sign-in, token refresh, and sign-out for desktop & iOS.
class DriveOAuthClient {
  final OAuthTokenStore store;
  final TokenPostFn _post;
  final BrowserLauncher _launchBrowser;
  final String Function() clientId;
  final String Function() _clientSecret;
  final bool isIos;

  DriveOAuthClient({
    required this.store,
    required this.clientId,
    String Function()? clientSecret,
    this.isIos = false,
    TokenPostFn? post,
    BrowserLauncher? launchBrowser,
  })  : _clientSecret = clientSecret ?? (() => ''),
        _post = post ?? _defaultTokenPost,
        _launchBrowser = launchBrowser ?? _defaultLaunchBrowser;

  /// Exchanges an authorization code for access + refresh tokens.
  Future<OAuthTokens?> exchangeCode({
    required String code,
    required String codeVerifier,
    required String redirectUri,
  }) async {
    final cid = clientId();
    final secret = _clientSecret();
    final form = <String, String>{
      'client_id': cid,
      if (secret.isNotEmpty) 'client_secret': secret,
      'code': code,
      'code_verifier': codeVerifier,
      'grant_type': 'authorization_code',
      'redirect_uri': redirectUri,
    };
    final resp = await _post(Uri.parse(_googleTokenEndpoint), form);
    if (resp.statusCode != 200) return null;
    final m = jsonDecode(resp.body) as Map<String, dynamic>;
    final access = m['access_token'] as String?;
    final expiresIn = (m['expires_in'] as num?)?.toInt() ?? 3600;
    if (access == null || access.isEmpty) return null;
    final tokens = OAuthTokens(
      accessToken: access,
      refreshToken: m['refresh_token'] as String?,
      expiresAt: DateTime.now().toUtc().add(Duration(seconds: expiresIn)),
    );
    await store.write(tokens);
    return tokens;
  }

  /// Refreshes an expired access token using the stored refresh token.
  Future<OAuthTokens?> refresh(OAuthTokens current) async {
    final rt = current.refreshToken;
    final cid = clientId();
    if (rt == null || rt.isEmpty || cid.isEmpty) return null;
    final secret = _clientSecret();
    final form = <String, String>{
      'client_id': cid,
      if (secret.isNotEmpty) 'client_secret': secret,
      'refresh_token': rt,
      'grant_type': 'refresh_token',
    };
    final resp = await _post(Uri.parse(_googleTokenEndpoint), form);
    if (resp.statusCode != 200) return null;
    final m = jsonDecode(resp.body) as Map<String, dynamic>;
    final access = m['access_token'] as String?;
    final expiresIn = (m['expires_in'] as num?)?.toInt() ?? 3600;
    if (access == null || access.isEmpty) return null;
    final updated = OAuthTokens(
      accessToken: access,
      refreshToken: (m['refresh_token'] as String?) ?? rt,
      expiresAt: DateTime.now().toUtc().add(Duration(seconds: expiresIn)),
    );
    await store.write(updated);
    return updated;
  }

  /// Returns a valid access token without prompting UI, refreshing if needed.
  Future<String?> validAccessToken({bool forceRefresh = false}) async {
    final t = await store.read();
    if (t == null) return null;
    if (!forceRefresh && !t.isExpired) return t.accessToken;
    final refreshed = await refresh(t);
    return refreshed?.accessToken;
  }

  /// Interactive sign-in (loopback PKCE on desktop, ASWebAuthenticationSession
  /// on iOS). Returns null on success, or a plain-language reason on failure.
  Future<String?> signIn({Duration timeout = const Duration(minutes: 3)}) async {
    final cid = clientId();
    if (cid.isEmpty) {
      return 'Google Drive sign-in is not yet configured for this platform build.';
    }
    return isIos ? _signInIos(cid) : _signInDesktop(cid, timeout: timeout);
  }

  Future<String?> _signInIos(String clientId) async {
    final scheme = DriveOAuthConfig.iosCallbackScheme(clientId);
    if (scheme == null) {
      return 'Invalid Google Drive iOS client configuration.';
    }
    final redirectUri = '$scheme:/oauth2redirect';
    final verifier = randomUrlSafe(48);
    final state = randomUrlSafe(24);
    final authUrl = buildGoogleAuthUri(
      clientId: clientId,
      redirectUri: redirectUri,
      state: state,
      codeChallenge: pkceChallenge(verifier),
    );
    try {
      final callbackUrl = await _cloudChannel.invokeMethod<String>('webAuth', {
        'url': authUrl.toString(),
        'callbackScheme': scheme,
      });
      if (callbackUrl == null || callbackUrl.isEmpty) return 'Cancelled.';
      final uri = Uri.parse(callbackUrl);
      if (uri.queryParameters['error'] != null) return 'Cancelled.';
      if (uri.queryParameters['state'] != state) {
        return 'Sign-in verification failed. Please try again.';
      }
      final code = uri.queryParameters['code'];
      if (code == null || code.isEmpty) return 'Google did not return a code.';
      final tokens = await exchangeCode(
        code: code,
        codeVerifier: verifier,
        redirectUri: redirectUri,
      );
      return tokens == null ? 'Could not complete Google sign-in.' : null;
    } on PlatformException catch (e) {
      if (e.code == 'canceled') return 'Cancelled.';
      return 'Could not sign in to Google.';
    } catch (_) {
      return 'Could not sign in to Google.';
    }
  }

  Future<String?> _signInDesktop(
    String clientId, {
    required Duration timeout,
  }) async {
    HttpServer? server;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final redirectUri = 'http://127.0.0.1:${server.port}/callback';
      final verifier = randomUrlSafe(48);
      final state = randomUrlSafe(24);
      final authUrl = buildGoogleAuthUri(
        clientId: clientId,
        redirectUri: redirectUri,
        state: state,
        codeChallenge: pkceChallenge(verifier),
      );
      final launched = await _launchBrowser(authUrl);
      if (!launched) {
        return 'Could not open your browser for Google sign-in.';
      }
      final completer = Completer<({String? code, String? error})>();
      late StreamSubscription<HttpRequest> sub;
      sub = server.listen((req) async {
        if (req.uri.path != '/callback') {
          req.response
            ..statusCode = HttpStatus.notFound
            ..write('Not found');
          await req.response.close();
          return;
        }
        final q = req.uri.queryParameters;
        final err = q['error'];
        final gotState = q['state'];
        final code = q['code'];
        final ok = err == null && gotState == state && code != null && code.isNotEmpty;
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.html
          ..write(ok
              ? '<html><body style="font-family:sans-serif;background:#10141A;color:#EDF1F6;padding:40px">'
                  '<h2>SpaceSyntaxApp connected to Google Drive</h2>'
                  '<p>You can close this tab and return to SpaceSyntaxApp.</p>'
                  '</body></html>'
              : '<html><body style="font-family:sans-serif;background:#10141A;color:#EDF1F6;padding:40px">'
                  '<h2>Sign-in not completed</h2>'
                  '<p>You can close this tab and try again in SpaceSyntaxApp.</p>'
                  '</body></html>');
        await req.response.close();
        if (!completer.isCompleted) {
          completer.complete(
            ok ? (code: code, error: null) : (code: null, error: err ?? 'Cancelled.'),
          );
        }
        await sub.cancel();
      });

      final res = await completer.future.timeout(
        timeout,
        onTimeout: () => (code: null, error: 'Sign-in timed out.'),
      );
      if (res.code == null) {
        return res.error == 'access_denied' ? 'Cancelled.' : (res.error ?? 'Cancelled.');
      }
      final tokens = await exchangeCode(
        code: res.code!,
        codeVerifier: verifier,
        redirectUri: redirectUri,
      );
      return tokens == null ? 'Could not complete Google sign-in.' : null;
    } catch (e) {
      debugPrint('desktop drive sign-in: $e');
      return 'Could not sign in to Google.';
    } finally {
      await server?.close(force: true);
    }
  }

  Future<void> signOut() => store.clear();
}

class _OAuthHttpClient extends http.BaseClient {
  final String _token;
  final http.Client _inner = http.Client();
  _OAuthHttpClient(this._token);
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => _inner
      .send(request..headers['Authorization'] = 'Bearer $_token')
      .timeout(const Duration(seconds: 30));
  @override
  void close() => _inner.close();
}

/// `DriveFiles` backed by [DriveOAuthClient] (macOS, iOS, Linux, Windows).
class OAuthDriveFiles implements DriveFiles {
  final DriveOAuthClient oauth;
  OAuthDriveFiles(this.oauth);

  Future<T> _api<T>(Future<T> Function(drive.DriveApi) f) async {
    Future<T> attempt({required bool forceRefresh}) async {
      final token = await oauth.validAccessToken(forceRefresh: forceRefresh);
      if (token == null) throw StateError('Drive permission missing');
      final client = _OAuthHttpClient(token);
      try {
        return await f(drive.DriveApi(client));
      } finally {
        client.close();
      }
    }

    try {
      return await attempt(forceRefresh: false);
    } on drive.DetailedApiRequestError catch (e) {
      if (e.status == 401) {
        return await attempt(forceRefresh: true);
      }
      rethrow;
    }
  }

  @override
  Future<bool> ready() async => (await oauth.validAccessToken()) != null;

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
        final m = await api.files.get(
          id,
          downloadOptions: drive.DownloadOptions.fullMedia,
        ) as drive.Media;
        return utf8.decode(await m.stream.expand((c) => c).toList());
      });

  drive.Media _media(String content) {
    final b = utf8.encode(content);
    return drive.Media(
      Stream.value(b),
      b.length,
      contentType: 'application/json',
    );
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

/// Default platform OAuth client for non-Android OSes.
DriveOAuthClient createPlatformDriveOAuth() {
  if (Platform.isIOS) {
    return DriveOAuthClient(
      store: AppleKeychainTokenStore(),
      clientId: () => DriveOAuthConfig.activeIosClientId,
      isIos: true,
    );
  }
  if (Platform.isMacOS) {
    return DriveOAuthClient(
      store: AppleKeychainTokenStore(),
      clientId: () => DriveOAuthConfig.activeDesktopClientId,
      clientSecret: () => DriveOAuthConfig.activeDesktopClientSecret,
    );
  }
  return DriveOAuthClient(
    store: DesktopTokenStore(() => File('$containerRoot/.drive_tokens.json')),
    clientId: () => DriveOAuthConfig.activeDesktopClientId,
    clientSecret: () => DriveOAuthConfig.activeDesktopClientSecret,
  );
}
