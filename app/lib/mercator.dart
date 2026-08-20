// Web Mercator helpers — DISPLAY ONLY (spec §2: analysis is UTM inside the
// engine). Display uses mercator so satellite tiles align exactly with the
// painted network.

import 'dart:math' as math;

const earthR = 6378137.0;
const mercHalf = math.pi * earthR;

double mercX(double lon) => earthR * lon * math.pi / 180.0;
double mercY(double lat) =>
    earthR * math.log(math.tan(math.pi / 4 + lat * math.pi / 360.0));
double lonFromMercX(double x) => x / earthR * 180.0 / math.pi;
double latFromMercY(double y) =>
    (2 * math.atan(math.exp(y / earthR)) - math.pi / 2) * 180.0 / math.pi;

/// Ground resolution of a mercator tile pixel at zoom z (mercator metres/px).
double tileRes(int z) => 2 * mercHalf / 256.0 / (1 << z);
