// Current GPS position, for centring a map on where the analyst is standing
// (pin screen and region downloader). Wraps geolocator so callers get either
// a coordinate or a plain-language explanation of why not.

import 'dart:async';
import 'package:geolocator/geolocator.dart';

/// Where this device is right now. Throws with a message fit for a snackbar
/// when location is off, refused, or cannot get a fix.
Future<(double lat, double lon)> currentLatLon() async {
  if (!await Geolocator.isLocationServiceEnabled()) {
    throw Exception('Location is turned off — enable it in Settings.');
  }
  var p = await Geolocator.checkPermission();
  if (p == LocationPermission.denied) {
    p = await Geolocator.requestPermission();
  }
  if (p == LocationPermission.denied || p == LocationPermission.deniedForever) {
    throw Exception(
        'Location not allowed. Settings > SpaceSyntaxApp > Location.');
  }
  try {
    final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 20)));
    return (pos.latitude, pos.longitude);
  } on TimeoutException {
    throw Exception('Could not get a GPS fix — try again with a clearer sky.');
  }
}
