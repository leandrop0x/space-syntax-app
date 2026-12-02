// Where the app keeps its work.
//
// iOS and macOS get their storage root from the container trick this app has
// used since build 4: iOS strips HOME from the environment, but the temp
// directory's PARENT is the container root, and `Documents` beside it is
// exactly what the Files app shows. That is load-bearing on those platforms
// and is left untouched.
//
// Android has no such layout. Its temp directory is the cache, which the
// system may purge whenever it likes — losing a study mid-analysis — and its
// parent is app-private data. So the root is resolved through path_provider
// there and the same `Documents` folder is created inside it.
//
// Resolved ONCE, before runApp, because the screens build their storage paths
// in field initialisers and cannot await anything.

import 'dart:io';

import 'package:path_provider/path_provider.dart';

late final String containerRoot;

/// Everything the app owns: studies, regions, tiles, the extract cache.
String get appDocs => '$containerRoot/Documents';

Future<void> initPaths() async {
  if (Platform.isIOS || Platform.isMacOS) {
    containerRoot = Directory.systemTemp.parent.path;
  } else if (Platform.isLinux) {
    // ~/.local/share/dev.leandrop0x.foreground -> Documents inside it
    containerRoot = (await getApplicationSupportDirectory()).path;
  } else {
    // .../<package>/files -> .../<package>
    containerRoot = (await getApplicationSupportDirectory()).parent.path;
  }
  Directory(appDocs).createSync(recursive: true);
}
