// Current GPS position, for centring a map on where the analyst is standing
// (pin screen and region downloader). Wraps geolocator so callers get either
// a coordinate or a plain-language explanation of why not.

import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:geolocator/geolocator.dart';

/// Where the person turns location back on, in the words of their own device
/// (the iPhone path is not the Android one).
String locationSettingsPath({
  required bool isAndroid,
  required bool isMacOS,
  bool isWindows = false,
  bool isLinux = false,
}) {
  if (isAndroid) return 'Settings > Apps > SpaceSyntaxApp > Permissions > Location.';
  if (isMacOS) {
    return 'System Settings > Privacy & Security > Location Services > SpaceSyntaxApp.';
  }
  if (isWindows) return 'Settings > Privacy & security > Location.';
  if (isLinux) return 'System Settings > Privacy > Location Services.';
  return 'Settings > SpaceSyntaxApp > Location.';
}

/// Where this device is right now. Throws with a message fit for a snackbar
/// when location is off, refused, or cannot get a fix.
Future<(double lat, double lon)> currentLatLon() async {
  try {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw Exception('Location is turned off — enable it in Settings.');
    }
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) {
      p = await Geolocator.requestPermission();
    }
    if (p == LocationPermission.denied || p == LocationPermission.deniedForever) {
      throw Exception(
          'Location not allowed. ${locationSettingsPath(isAndroid: Platform.isAndroid, isMacOS: Platform.isMacOS, isWindows: Platform.isWindows, isLinux: Platform.isLinux)}');
    }
    final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 20)));
    return (pos.latitude, pos.longitude);
  } on TimeoutException {
    throw Exception('Could not get a GPS fix — try again with a clearer sky.');
  } on UnimplementedError {
    throw Exception(
        'Live GPS is not available on this Linux system — search for a place or click on the map.');
  } on MissingPluginException {
    throw Exception(
        'Live GPS is not available on this Linux system — search for a place or click on the map.');
  }
}
