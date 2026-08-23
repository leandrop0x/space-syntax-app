// Where the iPad share sheet points from.
//
// On iPhone the share sheet is a modal card and needs no anchor. On iPad it is
// a popover, and UIActivityViewController REFUSES to present without a source
// rectangle in the presenting view's coordinate space:
//
//   PlatformException(sharePositionOrigin: argument must be set,
//   {{0, 0}, {0, 0}} must be non-zero and within coordinate space of source view)
//
// Every share in this app hit that, which meant that on iPad the atlas and the
// export bundle were built correctly and then thrown away at the last step.
// The file was fine; it just never reached the user.

import 'package:flutter/widgets.dart';

/// The on-screen rectangle of the widget that started the share.
///
/// Falls back to a small rect near the top-right — where the share button sits
/// — rather than returning null, because a wrong-but-valid anchor still
/// presents the sheet whereas a missing one throws.
Rect shareAnchor(BuildContext context) {
  try {
    final box = context.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize && box.size.width > 0 && box.size.height > 0) {
      final origin = box.localToGlobal(Offset.zero);
      return origin & box.size;
    }
    final size = MediaQuery.maybeOf(context)?.size;
    if (size != null && size.width > 0) {
      return Rect.fromLTWH(size.width - 80, 40, 40, 40);
    }
  } catch (_) {
    // fall through to the constant below
  }
  return const Rect.fromLTWH(0, 0, 1, 1);
}
