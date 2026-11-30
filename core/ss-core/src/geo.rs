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
        // Wrap delta-longitude across the antimeridian so a study near +-180 E/W
        // (e.g. Taveuni / Fiji, UTM zones 1 and 60) never jumps by 360 degrees.
        let dlon = ((lon - self.lon0() + 180.0).rem_euclid(360.0)) - 180.0;
        let dlam = dlon.to_radians();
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
        let lon_deg = ((lon.to_degrees() + 180.0).rem_euclid(360.0)) - 180.0;
        (lat.to_degrees(), lon_deg)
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

/// Nearest distance from `p` to the segment a-b.
pub fn point_seg_dist(p: Pt, a: Pt, b: Pt) -> f64 {
    let (dx, dy) = (b.x - a.x, b.y - a.y);
    if dx == 0.0 && dy == 0.0 {
        return p.dist(&a);
    }
    let t = (((p.x - a.x) * dx + (p.y - a.y) * dy) / (dx * dx + dy * dy)).clamp(0.0, 1.0);
    Pt { x: a.x + t * dx, y: a.y + t * dy }.dist(&p)
}

///Iterative Ramer-Douglas-Peucker simplification for an open polyline.
fn dp_open(poly: &[Pt], tol: f64) -> Vec<Pt> {
    let n = poly.len();
    if n <= 2 || tol <= 0.0 {
        return poly.to_vec();
    }
    let mut keep = vec![false; n];
    keep[0] = true;
    keep[n - 1] = true;
    let mut stack = vec![(0usize, n - 1)];
    while let Some((lo, hi)) = stack.pop() {
        if hi <= lo + 1 {
            continue;
        }
        let (a, b) = (poly[lo], poly[hi]);
        let mut best_d = -1.0f64;
        let mut best_i = lo;
        for (i, &p) in poly.iter().enumerate().take(hi).skip(lo + 1) {
            let d = point_seg_dist(p, a, b);
            if d > best_d {
                best_d = d;
                best_i = i;
            }
        }
        if best_d > tol {
            keep[best_i] = true;
            stack.push((lo, best_i));
            stack.push((best_i, hi));
        }
    }
    (0..n).filter(|&i| keep[i]).map(|i| poly[i]).collect()
}

/// Kolovou et al. (2017, SSS11) Ramer-Douglas-Peucker simplification before
/// splitting polylines into straight `depthmapX` segments.
///
/// Endpoints `poly[0]` and `poly[last]` are never moved. Closed self-loops
/// (`poly[0]` == `poly[last]`) are split at their farthest point first and
/// guaranteed to retain at least 3 distinct corners (4 vertices with closing
/// point) so a real loop never collapses into two coincident chords.
pub fn simplify_polyline_dp(poly: &[Pt], tol: f64) -> Vec<Pt> {
    let n = poly.len();
    if n <= 2 || tol <= 0.0 {
        return poly.to_vec();
    }
    if poly[0].dist(&poly[n - 1]) <= 1e-6 && n >= 4 {
        let mut k1 = 1usize;
        let mut max_d = -1.0f64;
        for (i, &p) in poly.iter().enumerate().take(n - 1).skip(1) {
            let d = p.dist(&poly[0]);
            if d > max_d {
                max_d = d;
                k1 = i;
            }
        }
        if max_d <= 1e-6 {
            return poly.to_vec();
        }
        let h1 = dp_open(&poly[..=k1], tol);
        let h2 = dp_open(&poly[k1..], tol);
        let mut out = h1;
        out.extend_from_slice(&h2[1..]);
        if out.len() < 4 {
            // Loop is narrower than 2 * tol: retain the vertex farthest from
            // the diameter chord [poly[0], poly[k1]] so it stays a triangle.
            let mut k2 = None;
            let mut best_off = 1e-6f64;
            for (i, &p) in poly.iter().enumerate().take(n - 1).skip(1) {
                if i == k1 {
                    continue;
                }
                let d = point_seg_dist(p, poly[0], poly[k1]);
                if d > best_off {
                    best_off = d;
                    k2 = Some(i);
                }
            }
            if let Some(idx) = k2 {
                out = if idx < k1 {
                    vec![poly[0], poly[idx], poly[k1], poly[n - 1]]
                } else {
                    vec![poly[0], poly[k1], poly[idx], poly[n - 1]]
                };
            }
        }
        return out;
    }
    dp_open(poly, tol)
}

// --- Squares (S2, spec §2/§10): point-in-polygon and interior-point helpers ---

/// Ray-casting point-in-polygon (odd-even rule). `ring` need not be
/// explicitly closed (first == last); the wrap-around edge is always
/// included.
pub fn point_in_polygon(p: Pt, ring: &[Pt]) -> bool {
    let n = ring.len();
    if n < 3 {
        return false;
    }
    let mut inside = false;
    let mut j = n - 1;
    for i in 0..n {
        let (xi, yi) = (ring[i].x, ring[i].y);
        let (xj, yj) = (ring[j].x, ring[j].y);
        if (yi > p.y) != (yj > p.y) {
            let x_int = xi + (p.y - yi) * (xj - xi) / (yj - yi);
            if p.x < x_int {
                inside = !inside;
            }
        }
        j = i;
    }
    inside
}

/// Nearest distance from `p` to the ring's own boundary (min over every
/// edge, wrap-around included).
pub fn dist_to_ring(p: Pt, ring: &[Pt]) -> f64 {
    let n = ring.len();
    if n < 2 {
        return f64::MAX;
    }
    let mut best = f64::MAX;
    let mut j = n - 1;
    for i in 0..n {
        let d = point_seg_dist(p, ring[j], ring[i]);
        if d < best {
            best = d;
        }
        j = i;
    }
    best
}

/// S2 change C: "interior" means inside AND clear of the wall — a point
/// exactly on the ring, or a hair's breadth inside it from floating-point
/// noise, does not count.
pub fn strictly_inside(p: Pt, ring: &[Pt], min_dist_m: f64) -> bool {
    point_in_polygon(p, ring) && dist_to_ring(p, ring) >= min_dist_m
}

/// Area-weighted polygon centroid (not the vertex average, which a concave
/// ring can place outside its own outline). Falls back to the vertex
/// average only for degenerate input (near-zero signed area).
pub fn polygon_centroid(ring: &[Pt]) -> Pt {
    let n = ring.len();
    let vertex_avg = || {
        let (sx, sy) = ring.iter().fold((0.0, 0.0), |(sx, sy), p| (sx + p.x, sy + p.y));
        Pt { x: sx / n.max(1) as f64, y: sy / n.max(1) as f64 }
    };
    if n < 3 {
        return vertex_avg();
    }
    let mut area = 0.0;
    let mut cx = 0.0;
    let mut cy = 0.0;
    let mut j = n - 1;
    for i in 0..n {
        let cross = ring[j].x * ring[i].y - ring[i].x * ring[j].y;
        area += cross;
        cx += (ring[j].x + ring[i].x) * cross;
        cy += (ring[j].y + ring[i].y) * cross;
        j = i;
    }
    area *= 0.5;
    if area.abs() < 1e-6 {
        return vertex_avg();
    }
    Pt { x: cx / (6.0 * area), y: cy / (6.0 * area) }
}

/// S2 change E: when the centroid falls outside a concave ring, the
/// midpoint of the WIDEST interior interval of a horizontal scanline
/// through the ring's bbox vertical centre — strictly interior by
/// construction, since it sits in the middle of the polygon's own
/// cross-section at that height. `None` only for genuinely degenerate
/// input (a self-intersecting or near-empty ring), where the caller falls
/// further back to a ring node.
pub fn scanline_interior_point(ring: &[Pt]) -> Option<Pt> {
    let n = ring.len();
    if n < 3 {
        return None;
    }
    let (mut y0, mut y1) = (f64::MAX, f64::MIN);
    for p in ring {
        y0 = y0.min(p.y);
        y1 = y1.max(p.y);
    }
    let y = (y0 + y1) / 2.0;
    let mut xs: Vec<f64> = Vec::new();
    let mut j = n - 1;
    for i in 0..n {
        let (a, b) = (ring[j], ring[i]);
        if (a.y <= y && b.y > y) || (b.y <= y && a.y > y) {
            let t = (y - a.y) / (b.y - a.y);
            xs.push(a.x + t * (b.x - a.x));
        }
        j = i;
    }
    if xs.len() < 2 {
        return None;
    }
    xs.sort_by(|a, b| a.partial_cmp(b).unwrap());
    let mut best: Option<(f64, f64)> = None;
    let mut k = 0;
    while k + 1 < xs.len() {
        let (x0, x1) = (xs[k], xs[k + 1]);
        if best.map(|(bx0, bx1)| x1 - x0 > bx1 - bx0).unwrap_or(true) {
            best = Some((x0, x1));
        }
        k += 2;
    }
    best.map(|(x0, x1)| Pt { x: (x0 + x1) / 2.0, y })
}

/// Arc length along a CLOSED ring from index `i` to index `j`, the shorter
/// of the two directions around it — S2 change B's "within 5 m along the
/// ring" contiguity test.
pub fn ring_arc_dist(ring: &[Pt], i: usize, j: usize) -> f64 {
    let n = ring.len();
    if n == 0 || i >= n || j >= n {
        return f64::MAX;
    }
    let seg_len = |a: usize, b: usize| ring[a].dist(&ring[b]);
    let forward = |mut a: usize, b: usize| -> f64 {
        let mut d = 0.0;
        while a != b {
            let nxt = (a + 1) % n;
            d += seg_len(a, nxt);
            a = nxt;
        }
        d
    };
    let fwd = forward(i, j);
    let full = (0..n).fold(0.0, |acc, k| acc + seg_len(k, (k + 1) % n));
    fwd.min(full - fwd)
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

    #[test]
    fn antimeridian_projection_stays_continuous() {
        // Fiji / Taveuni straddles +-180 E/W (zone 60 east of +174 E, zone 1
        // east of -180 W). A study pinned at +179.99 E with a street node 2 km
        // east at -179.99 W must project ~2.1 km apart, not wrap 360 degrees.
        let z60 = UtmZone::for_pin(-16.8, 179.99);
        assert_eq!(z60.zone, 60);
        let a = z60.project(-16.8, 179.99);
        let b = z60.project(-16.8, -179.99);
        let d = a.dist(&b);
        assert!((d - 2132.0).abs() < 20.0, "antimeridian distance jumped to {d} m");
        let (lat_b, lon_b) = z60.unproject(b);
        assert!((lat_b - -16.8).abs() < 1e-6);
        assert!((lon_b - -179.99).abs() < 1e-6, "unprojected lon={lon_b}");
    }

    #[test]
    fn douglas_peucker_removes_jitter_keeps_bends_and_loops() {
        // 1. Sub-tolerance GPS jitter (1.5 m) on a 200 m straight street collapses to 2 pts
        let jitter = vec![
            Pt { x: 0.0, y: 0.0 },
            Pt { x: 50.0, y: 1.2 },
            Pt { x: 120.0, y: -1.4 },
            Pt { x: 200.0, y: 0.0 },
        ];
        assert_eq!(simplify_polyline_dp(&jitter, 3.0), vec![jitter[0], jitter[3]]);

        // 2. Genuine 90-degree curve (radius 60 m -> ~17.6 m off chord) retains corners
        let arc: Vec<Pt> = (0..=8)
            .map(|i| {
                let a = i as f64 / 8.0 * std::f64::consts::FRAC_PI_2;
                Pt { x: 60.0 * a.sin(), y: 60.0 * (1.0 - a.cos()) }
            })
            .collect();
        let simp = simplify_polyline_dp(&arc, 3.0);
        assert!(simp.len() >= 3, "real curve must retain interior bend(s): {simp:?}");
        assert_eq!(simp.first(), arc.first());
        assert_eq!(simp.last(), arc.last());

        // 3. Narrow closed loop (width 2 m < 2 * 3.0 m) still retains >= 4 vertices (triangle)
        let narrow_loop = vec![
            Pt { x: 0.0, y: 0.0 },
            Pt { x: 20.0, y: 1.0 },
            Pt { x: 40.0, y: 0.0 },
            Pt { x: 20.0, y: -1.0 },
            Pt { x: 0.0, y: 0.0 },
        ];
        let sl = simplify_polyline_dp(&narrow_loop, 3.0);
        assert!(sl.len() >= 4, "closed loop must never collapse to 2 chords: {sl:?}");
        assert_eq!(sl.first(), sl.last());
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

    fn square_ring() -> Vec<Pt> {
        vec![
            Pt { x: 0.0, y: 0.0 },
            Pt { x: 20.0, y: 0.0 },
            Pt { x: 20.0, y: 20.0 },
            Pt { x: 0.0, y: 20.0 },
        ]
    }

    #[test]
    fn point_in_polygon_square() {
        let r = square_ring();
        assert!(point_in_polygon(Pt { x: 10.0, y: 10.0 }, &r));
        assert!(!point_in_polygon(Pt { x: 30.0, y: 10.0 }, &r));
        assert!(!point_in_polygon(Pt { x: -5.0, y: 10.0 }, &r));
    }

    #[test]
    fn strictly_inside_respects_buffer() {
        let r = square_ring();
        assert!(strictly_inside(Pt { x: 10.0, y: 10.0 }, &r, 0.5));
        assert!(!strictly_inside(Pt { x: 0.2, y: 10.0 }, &r, 0.5), "too close to the wall");
        assert!(!strictly_inside(Pt { x: 25.0, y: 10.0 }, &r, 0.5), "outside entirely");
    }

    #[test]
    fn polygon_centroid_square_is_its_middle() {
        let c = polygon_centroid(&square_ring());
        assert!((c.x - 10.0).abs() < 1e-9 && (c.y - 10.0).abs() < 1e-9, "{c:?}");
    }

    #[test]
    fn polygon_centroid_concave_c_shape_falls_outside() {
        // a "C" bracket: a thin left bar (x 0-4, full height) plus a top
        // and bottom bar (x 4-20), open in the middle-right (x 4-20,
        // y 4-16). The AREA-weighted centroid (not just the vertex
        // average) still lands in that open notch for a bracket this thin.
        let c_ring = vec![
            Pt { x: 0.0, y: 0.0 },
            Pt { x: 20.0, y: 0.0 },
            Pt { x: 20.0, y: 4.0 },
            Pt { x: 4.0, y: 4.0 },
            Pt { x: 4.0, y: 16.0 },
            Pt { x: 20.0, y: 16.0 },
            Pt { x: 20.0, y: 20.0 },
            Pt { x: 0.0, y: 20.0 },
        ];
        let centroid = polygon_centroid(&c_ring);
        assert!(
            !point_in_polygon(centroid, &c_ring),
            "this fixture must actually exercise the E fallback: centroid {centroid:?}"
        );
        let fb = scanline_interior_point(&c_ring).expect("scanline must find an interior interval");
        assert!(strictly_inside(fb, &c_ring, 0.5), "scanline fallback must itself be interior: {fb:?}");
    }

    #[test]
    fn scanline_widest_interval_picks_the_wider_leg_not_the_first_found() {
        // a "staple" (π) shape: two legs of UNEQUAL width (left 0-3, right
        // 10-20) joined by a top bar (y 16-20); open notch between the legs
        // (x 3-10, y 0-16). A horizontal scanline through the bbox centre
        // (y=10) sits below the top bar, in the legs-only region, and
        // crosses TWO separate intervals: the narrow left leg and the wide
        // right leg. The widest-interval rule must pick the right leg, not
        // whichever interval a naive "first interval found" scan would hit.
        let staple = vec![
            Pt { x: 0.0, y: 0.0 },
            Pt { x: 3.0, y: 0.0 },
            Pt { x: 3.0, y: 16.0 },
            Pt { x: 10.0, y: 16.0 },
            Pt { x: 10.0, y: 0.0 },
            Pt { x: 20.0, y: 0.0 },
            Pt { x: 20.0, y: 20.0 },
            Pt { x: 0.0, y: 20.0 },
        ];
        let p = scanline_interior_point(&staple).unwrap();
        assert!((p.y - 10.0).abs() < 1e-9, "scanline runs through the bbox centre y: {p:?}");
        assert!(p.x > 10.0 && p.x < 20.0, "widest interval is the right leg, not the left or the notch: {p:?}");
        assert!(strictly_inside(p, &staple, 0.5), "the chosen point must itself be interior: {p:?}");
    }

    #[test]
    fn ring_arc_dist_takes_the_shorter_way_around() {
        let r = square_ring(); // perimeter 80, each side 20
        // index 0 and 1 are adjacent (one side, 20 m) either way
        assert!((ring_arc_dist(&r, 0, 1) - 20.0).abs() < 1e-9);
        // index 0 and 2 are opposite corners: 40 m either way around a
        // square ring (two sides each direction)
        assert!((ring_arc_dist(&r, 0, 2) - 40.0).abs() < 1e-9);
    }
}
