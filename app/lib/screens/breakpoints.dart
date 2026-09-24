// One width rule for the whole app (review round 2026-09-24, P23).
//
// Below [wideBreakpoint] every screen keeps its phone layout. At or above it —
// an iPad in either orientation, an iPhone in landscape, any Mac window of
// reasonable size — screens use the width instead of floating a phone-sized
// column in the middle of it. The results screen introduced this 700-point
// line; every other screen now switches at the same place, so the app changes
// shape once, everywhere, rather than screen by screen.

import 'package:flutter/widgets.dart';

/// The width, in logical points, at which a screen switches to its wide layout.
const wideBreakpoint = 700.0;

/// True when [constraints] are wide enough for the wide layout.
bool isWide(BoxConstraints constraints) =>
    constraints.maxWidth >= wideBreakpoint;

/// Reading text keeps a comfortable measure on a wide screen: a line of prose
/// should not run the full width of a desktop window.
const readingWidth = 640.0;

/// A wide screen's side panel: the list and controls that sit beside a map.
/// The width the pin and pipeline screens' rails already had.
const sidePanelWidth = 400.0;
