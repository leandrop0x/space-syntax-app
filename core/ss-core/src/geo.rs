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
    /// Zone containing a lon/lat (spec §2: chosen from the pin, used for the whole study).
    pub fn for_pin(lat: f64, lon: f64) -> UtmZone {
        let zone = (((lon + 180.0) / 6.0).floor() as i32 % 60 + 1) as u8;
        UtmZone { zone, north: lat >= 0.0 }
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
