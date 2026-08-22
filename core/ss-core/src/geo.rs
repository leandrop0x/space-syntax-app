//! WGS84 <-> UTM projection (Snyder series, mm-level accuracy at study extents).
//! Spec §2: all metric processing happens in the UTM zone containing the pin.

const A: f64 = 6_378_137.0;
const F: f64 = 1.0 / 298.257_223_563;
const K0: f64 = 0.9996;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pt {
    pub x: f64,
    pub y: f64,
}

impl Pt {
    pub fn dist(&self, o: &Pt) -> f64 {
        ((self.x - o.x).powi(2) + (self.y - o.y).powi(2)).sqrt()
    }
}

#[derive(Clone, Copy, Debug)]
pub struct UtmZone {
    pub zone: u8,
    pub north: bool,
}

impl UtmZone {
    /// Zone containing a lon/lat (spec §2: chosen from the pin, used for the
    /// whole study). Longitude picks the zone, latitude the hemisphere, so
    /// the projection adapts to wherever the analyst is working.
    pub fn for_pin(lat: f64, lon: f64) -> UtmZone {
        // normalise longitude first: a region picker can hand us 181 or -181
        let lon = ((lon + 180.0).rem_euclid(360.0)) - 180.0;
        let zone = ((lon + 180.0) / 6.0).floor().clamp(0.0, 59.0) as u8 + 1;
        UtmZone { zone, north: lat >= 0.0 }
    }

    /// UTM is only defined between 80 S and 84 N. Above that the series
    /// degrades badly and the polar stereographic systems (UPS) take over.
    /// No street network of interest lies beyond these limits — the
    /// northernmost settlement is about 82.5 N — but a study there must say
    /// so rather than return quietly wrong distances.
    pub fn is_within_utm_limits(lat: f64) -> bool {
        (-80.0..=84.0).contains(&lat)
    }

    pub fn epsg(&self) -> u32 {
        if self.north { 32600 + self.zone as u32 } else { 32700 + self.zone as u32 }
    }

    fn lon0(&self) -> f64 {
        (self.zone as f64 - 1.0) * 6.0 - 180.0 + 3.0
    }

    pub fn project(&self, lat: f64, lon: f64) -> Pt {
        let e2 = F * (2.0 - F);
        let ep2 = e2 / (1.0 - e2);
        let phi = lat.to_radians();
        let dlam = (lon - self.lon0()).to_radians();
        let (sin_p, cos_p) = (phi.sin(), phi.cos());
        let n = A / (1.0 - e2 * sin_p * sin_p).sqrt();
        let t = (sin_p / cos_p).powi(2);
        let c = ep2 * cos_p * cos_p;
        let a_ = dlam * cos_p;
        let e4 = e2 * e2;
        let e6 = e4 * e2;
        let m = A
            * ((1.0 - e2 / 4.0 - 3.0 * e4 / 64.0 - 5.0 * e6 / 256.0) * phi
                - (3.0 * e2 / 8.0 + 3.0 * e4 / 32.0 + 45.0 * e6 / 1024.0) * (2.0 * phi).sin()
                + (15.0 * e4 / 256.0 + 45.0 * e6 / 1024.0) * (4.0 * phi).sin()
                - (35.0 * e6 / 3072.0) * (6.0 * phi).sin());
        let x = K0
            * n
            * (a_ + (1.0 - t + c) * a_.powi(3) / 6.0
                + (5.0 - 18.0 * t + t * t + 72.0 * c - 58.0 * ep2) * a_.powi(5) / 120.0)
            + 500_000.0;
        let mut y = K0
            * (m + n * (sin_p / cos_p)
                * (a_ * a_ / 2.0
                    + (5.0 - t + 9.0 * c + 4.0 * c * c) * a_.powi(4) / 24.0
                    + (61.0 - 58.0 * t + t * t + 600.0 * c - 330.0 * ep2) * a_.powi(6) / 720.0));
        if !self.north {
            y += 10_000_000.0;
        }
        Pt { x, y }
    }

    pub fn unproject(&self, p: Pt) -> (f64, f64) {
        let e2 = F * (2.0 - F);
        let ep2 = e2 / (1.0 - e2);
        let e1 = (1.0 - (1.0 - e2).sqrt()) / (1.0 + (1.0 - e2).sqrt());
        let x = p.x - 500_000.0;
        let y = if self.north { p.y } else { p.y - 10_000_000.0 };
        let m = y / K0;
        let mu = m / (A * (1.0 - e2 / 4.0 - 3.0 * e2 * e2 / 64.0 - 5.0 * e2.powi(3) / 256.0));
        let phi1 = mu
            + (3.0 * e1 / 2.0 - 27.0 * e1.powi(3) / 32.0) * (2.0 * mu).sin()
            + (21.0 * e1 * e1 / 16.0 - 55.0 * e1.powi(4) / 32.0) * (4.0 * mu).sin()
            + (151.0 * e1.powi(3) / 96.0) * (6.0 * mu).sin()
            + (1097.0 * e1.powi(4) / 512.0) * (8.0 * mu).sin();
        let (sin1, cos1) = (phi1.sin(), phi1.cos());
        let c1 = ep2 * cos1 * cos1;
        let t1 = (sin1 / cos1).powi(2);
        let n1 = A / (1.0 - e2 * sin1 * sin1).sqrt();
        let r1 = A * (1.0 - e2) / (1.0 - e2 * sin1 * sin1).powf(1.5);
        let d = x / (n1 * K0);
        let lat = phi1
            - (n1 * sin1 / cos1 / r1)
                * (d * d / 2.0
                    - (5.0 + 3.0 * t1 + 10.0 * c1 - 4.0 * c1 * c1 - 9.0 * ep2) * d.powi(4) / 24.0
                    + (61.0 + 90.0 * t1 + 298.0 * c1 + 45.0 * t1 * t1 - 252.0 * ep2 - 3.0 * c1 * c1)
                        * d.powi(6)
                        / 720.0);
        let lon = self.lon0().to_radians()
            + (d - (1.0 + 2.0 * t1 + c1) * d.powi(3) / 6.0
                + (5.0 - 2.0 * c1 + 28.0 * t1 - 3.0 * c1 * c1 + 8.0 * ep2 + 24.0 * t1 * t1)
                    * d.powi(5)
                    / 120.0)
                / cos1;
        (lat.to_degrees(), lon.to_degrees())
    }
}

/// Bearing of the vector a->b in degrees [0, 360).
pub fn bearing(a: Pt, b: Pt) -> f64 {
    let d = (b.x - a.x).atan2(b.y - a.y).to_degrees();
    if d < 0.0 { d + 360.0 } else { d }
}

/// Absolute angular difference between two bearings, in [0, 180].
pub fn ang_diff(b1: f64, b2: f64) -> f64 {
    let mut d = (b1 - b2).abs() % 360.0;
    if d > 180.0 {
        d = 360.0 - d;
    }
    d
}

pub fn polyline_len(poly: &[Pt]) -> f64 {
    poly.windows(2).map(|w| w[0].dist(&w[1])).sum()
}

/// Point at metric distance `d` along a polyline (clamped to the end).
/// Nearest point on a polyline to `p`: returns (distance, segment index,
/// parameter t in [0,1] along that segment, projected point).
pub fn project_to_polyline(p: Pt, poly: &[Pt]) -> (f64, usize, f64, Pt) {
    let mut best = (f64::INFINITY, 0usize, 0.0f64, poly[0]);
    for i in 0..poly.len().saturating_sub(1) {
        let (a, b) = (poly[i], poly[i + 1]);
        let (dx, dy) = (b.x - a.x, b.y - a.y);
        let l2 = dx * dx + dy * dy;
        let t = if l2 == 0.0 {
            0.0
        } else {
            (((p.x - a.x) * dx + (p.y - a.y) * dy) / l2).clamp(0.0, 1.0)
        };
        let q = Pt { x: a.x + t * dx, y: a.y + t * dy };
        let d = p.dist(&q);
        if d < best.0 {
            best = (d, i, t, q);
        }
    }
    best
}

/// Split a polyline at a point on segment `seg`: returns the two halves,
/// both ending/starting at the split point (consecutive duplicates removed).
pub fn split_polyline(poly: &[Pt], seg: usize, at: Pt) -> (Vec<Pt>, Vec<Pt>) {
    let mut first: Vec<Pt> = poly[..=seg].to_vec();
    first.push(at);
    let mut second: Vec<Pt> = vec![at];
    second.extend_from_slice(&poly[seg + 1..]);
    let dedupe = |v: Vec<Pt>| -> Vec<Pt> {
        let mut out: Vec<Pt> = Vec::with_capacity(v.len());
        for p in v {
            if out.last().map(|l| l.dist(&p) > 1e-6).unwrap_or(true) {
                out.push(p);
            }
        }
        out
    };
    (dedupe(first), dedupe(second))
}

pub fn point_along(poly: &[Pt], d: f64) -> Pt {
    let mut acc = 0.0;
    for w in poly.windows(2) {
        let seg = w[0].dist(&w[1]);
        if acc + seg >= d && seg > 0.0 {
            let f = (d - acc) / seg;
            return Pt { x: w[0].x + (w[1].x - w[0].x) * f, y: w[0].y + (w[1].y - w[0].y) * f };
        }
        acc += seg;
    }
    *poly.last().unwrap()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn utm_roundtrip_manila() {
        let z = UtmZone::for_pin(14.4059, 121.0237);
        assert_eq!(z.zone, 51);
        assert_eq!(z.epsg(), 32651);
        let p = z.project(14.4059, 121.0237);
        let (lat, lon) = z.unproject(p);
        assert!((lat - 14.4059).abs() < 1e-7);
        assert!((lon - 121.0237).abs() < 1e-7);
    }

    #[test]
    fn utm_local_scale_is_metric() {
        // Ground distances survive projection to within UTM's scale distortion
        // (< 0.1% this close to a zone's centre). 0.001 deg of longitude at
        // 14.4 N is 111320*cos(14.4)*0.001 = 107.82 m on the ground.
        let z = UtmZone::for_pin(14.4059, 121.0237);
        let a = z.project(14.4059, 121.0237);
        let b = z.project(14.4059, 121.0247);
        assert!((a.dist(&b) - 107.82).abs() < 0.5, "d={}", a.dist(&b));
        let c = z.project(14.4149, 121.0237); // 0.009 deg lat = 995.8 m (ellipsoidal meridian degree at 14.4N = 110,643 m)
        assert!((a.dist(&c) - 995.8).abs() < 2.0, "d={}", a.dist(&c));
    }

    #[test]
    fn bearings() {
        let o = Pt { x: 0.0, y: 0.0 };
        assert!((bearing(o, Pt { x: 0.0, y: 1.0 }) - 0.0).abs() < 1e-9);
        assert!((bearing(o, Pt { x: 1.0, y: 0.0 }) - 90.0).abs() < 1e-9);
        assert!((ang_diff(350.0, 10.0) - 20.0).abs() < 1e-9);
    }
}

#[cfg(test)]
mod global_tests {
    use super::*;

    /// Great-circle distance is not good enough to judge a projection, so use
    /// the ellipsoidal (Vincenty inverse) distance as truth.
    fn vincenty_m(lat1: f64, lon1: f64, lat2: f64, lon2: f64) -> f64 {
        let a = A;
        let f = F;
        let b = a * (1.0 - f);
        let (phi1, phi2) = (lat1.to_radians(), lat2.to_radians());
        let l = (lon2 - lon1).to_radians();
        let u1 = ((1.0 - f) * phi1.tan()).atan();
        let u2 = ((1.0 - f) * phi2.tan()).atan();
        let (sin_u1, cos_u1) = (u1.sin(), u1.cos());
        let (sin_u2, cos_u2) = (u2.sin(), u2.cos());
        let mut lam = l;
        let (mut sin_sig, mut cos_sig, mut sig, mut cos_sq_alpha, mut cos2_sig_m) =
            (0.0, 0.0, 0.0, 0.0, 0.0);
        for _ in 0..200 {
            let (sin_lam, cos_lam) = (lam.sin(), lam.cos());
            sin_sig = ((cos_u2 * sin_lam).powi(2)
                + (cos_u1 * sin_u2 - sin_u1 * cos_u2 * cos_lam).powi(2))
            .sqrt();
            if sin_sig == 0.0 {
                return 0.0;
            }
            cos_sig = sin_u1 * sin_u2 + cos_u1 * cos_u2 * cos_lam;
            sig = sin_sig.atan2(cos_sig);
            let sin_alpha = cos_u1 * cos_u2 * sin_lam / sin_sig;
            cos_sq_alpha = 1.0 - sin_alpha * sin_alpha;
            cos2_sig_m = if cos_sq_alpha == 0.0 {
                0.0
            } else {
                cos_sig - 2.0 * sin_u1 * sin_u2 / cos_sq_alpha
            };
            let c = f / 16.0 * cos_sq_alpha * (4.0 + f * (4.0 - 3.0 * cos_sq_alpha));
            let lam_prev = lam;
            lam = l + (1.0 - c)
                * f
                * sin_alpha
                * (sig
                    + c * sin_sig
                        * (cos2_sig_m + c * cos_sig * (-1.0 + 2.0 * cos2_sig_m * cos2_sig_m)));
            if (lam - lam_prev).abs() < 1e-12 {
                break;
            }
        }
        let u_sq = cos_sq_alpha * (a * a - b * b) / (b * b);
        let aa = 1.0 + u_sq / 16384.0 * (4096.0 + u_sq * (-768.0 + u_sq * (320.0 - 175.0 * u_sq)));
        let bb = u_sq / 1024.0 * (256.0 + u_sq * (-128.0 + u_sq * (74.0 - 47.0 * u_sq)));
        let d_sig = bb
            * sin_sig
            * (cos2_sig_m
                + bb / 4.0
                    * (cos_sig * (-1.0 + 2.0 * cos2_sig_m * cos2_sig_m)
                        - bb / 6.0
                            * cos2_sig_m
                            * (-3.0 + 4.0 * sin_sig * sin_sig)
                            * (-3.0 + 4.0 * cos2_sig_m * cos2_sig_m)));
        b * aa * (sig - d_sig)
    }

    /// The projection must be usable anywhere, not just in the Philippines:
    /// correct zone and hemisphere, exact round-trip, and metric error small
    /// enough that a 2 km analysis radius is never mis-measured.
    #[test]
    fn projection_is_correct_worldwide() {
        // (name, lat, lon, expected EPSG)
        let places = [
            ("Manila", 14.5995, 120.9842, 32651u32),
            ("Sydney", -33.8688, 151.2093, 32756),
            ("Reykjavik", 64.1466, -21.9426, 32627),
            ("Quito", -0.1807, -78.4678, 32717),
            ("Nairobi", -1.2921, 36.8219, 32737),
            ("New York", 40.7128, -74.0060, 32618),
            ("Santiago", -33.4489, -70.6693, 32719),
            ("Auckland", -36.8485, 174.7633, 32760),
            ("Tromso", 69.6492, 18.9553, 32634),
            ("Ushuaia", -54.8019, -68.3030, 32719),
        ];
        for (name, lat, lon, epsg) in places {
            let z = UtmZone::for_pin(lat, lon);
            assert_eq!(z.epsg(), epsg, "{name}: wrong zone/hemisphere");
            // round trip
            let p = z.project(lat, lon);
            let (la, lo) = z.unproject(p);
            let dlat_m = (la - lat).abs() * 110_600.0;
            let dlon_m = (lo - lon).abs() * 111_320.0 * lat.to_radians().cos();
            assert!(dlat_m < 0.001 && dlon_m < 0.001,
                "{name}: round trip drifted {dlat_m} m / {dlon_m} m");
            // metric fidelity over a 2 km analysis radius, east and north
            for (dlat, dlon) in [(0.018, 0.0), (0.0, 0.018)] {
                let (lat2, lon2) = (lat + dlat, lon + dlon);
                let projected = p.dist(&z.project(lat2, lon2));
                let truth = vincenty_m(lat, lon, lat2, lon2);
                let err = (projected - truth).abs() / truth;
                assert!(err < 0.002,
                    "{name}: {:.3}% distance error over {:.0} m", err * 100.0, truth);
            }
        }
    }

    /// How wrong does a study get as it sits further from its zone's central
    /// meridian? This is the number that decides whether "use the pin's zone
    /// for the whole study" is safe worldwide.
    #[test]
    fn scale_error_grows_predictably_from_the_central_meridian() {
        let z = UtmZone::for_pin(14.6, 123.0); // zone 51, CM at 123 E
        for dlon in [0.0, 1.0, 2.0, 3.0, 4.0] {
            let lon = 123.0 + dlon;
            let p = z.project(14.6, lon);
            let truth = vincenty_m(14.6, lon, 14.6, lon + 0.018);
            let projected = p.dist(&z.project(14.6, lon + 0.018));
            let err_pct = (projected - truth) / truth * 100.0;
            let km_from_cm = dlon * 111.32 * 14.6f64.to_radians().cos();
            // Textbook UTM: -0.04% on the central meridian (k0 = 0.9996),
            // crossing zero near 180 km, and about +0.09% at the zone edge
            // (~323 km here). A study picks the zone of ITS OWN pin and
            // spans at most 2 x Rmax, so it can never sit more than a few km
            // beyond its pin - the worst realistic case is ~0.1%, i.e. 1 m
            // per km, an order of magnitude below OSM's own positional
            // accuracy. Beyond the zone (the 431 km row) the error keeps
            // growing, which is exactly why the zone is chosen per study.
            let expected_bound = if km_from_cm <= 330.0 { 0.1 } else { 0.25 };
            assert!(err_pct.abs() < expected_bound,
                "{err_pct}% at {km_from_cm} km from the central meridian");
        }
    }

    /// Worst case for UTM: a study sitting at the very edge of a zone, where
    /// the scale factor is largest. This is what a worldwide app must not get
    /// wrong silently.
    #[test]
    fn zone_edge_error_is_bounded() {
        // zone 51 runs 120-126 E, central meridian 123; its edge is 120 E
        let (lat, lon) = (14.6, 120.05);
        let z = UtmZone::for_pin(lat, lon);
        let p = z.project(lat, lon);
        let truth = vincenty_m(lat, lon, lat, lon + 0.018);
        let projected = p.dist(&z.project(lat, lon + 0.018));
        let err = (projected - truth).abs() / truth;
        // UTM's own scale error at a zone edge is about 0.04%
        assert!(err < 0.001, "zone-edge error {:.4}%", err * 100.0);
    }
}
