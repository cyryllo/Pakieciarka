//! Rozpływ prądu i mapa ciepła pakietu (bez temperatury).
//!
//! Model: każde ogniwo to rezystor (rezystancja wewnętrzna + zgrzewy na obu biegunach) między
//! węzłem blaszki na górze i na dole. Każdy pasek niklu między sąsiednimi ogniwami to rezystor
//! ρ·L/A. Obciążenie to źródło prądu między punktem podłączenia przewodu B+ i B−.
//! Wszystkie ogniwa mają to samo napięcie, więc w stanie bez obciążenia prądy są zerowe
//! i rozpływ zależy wyłącznie od rezystancji — napięcia ogniw można pominąć (superpozycja).
//! Układ równań węzłowych (symetryczny, dodatnio określony) rozwiązuje metoda gradientów
//! sprzężonych z prekondycjonerem Jacobiego.

use crate::calc::{StripChoice, StripPlan};
use crate::layout::{Layout, Side};
use serde::{Deserialize, Serialize};

/// Gdzie przewód główny jest przylutowany do blaszki B+ / B−.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub enum LeadPoint {
    /// Ogniwo najbliżej środka blaszki
    #[default]
    Center,
    /// Ogniwo na początku blaszki (najmniejszy numer)
    First,
    /// Ogniwo na końcu blaszki (największy numer)
    Last,
}

impl LeadPoint {
    pub const ALL: [LeadPoint; 3] = [LeadPoint::Center, LeadPoint::First, LeadPoint::Last];

    pub fn label(self) -> &'static str {
        match self {
            LeadPoint::Center => "środek blaszki",
            LeadPoint::First => "początek blaszki",
            LeadPoint::Last => "koniec blaszki",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct HeatSettings {
    /// Rezystancja jednego punktu zgrzewu [mΩ]
    pub weld_mohm_per_spot: f64,
    /// Punkty zgrzewu na jeden biegun (łączą się równolegle)
    pub spots_per_terminal: usize,
    pub lead: LeadPoint,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct LinkHeat {
    pub current_a: f64,
    pub heat_w: f64,
    pub resistance_mohm: f64,
    pub drop_mv: f64,
    /// Dopuszczalny prąd taśmy użytej na tym pasku [A]
    pub rating_a: f64,
}

impl LinkHeat {
    pub fn overloaded(&self) -> bool {
        self.current_a > self.rating_a * 1.001
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct CellHeat {
    pub current_a: f64,
    /// Ciepło w ogniwie i jego zgrzewach [W]
    pub heat_w: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct HeatResult {
    /// W kolejności `layout.links`
    pub links: Vec<LinkHeat>,
    /// W kolejności `layout.cells`
    pub cells: Vec<CellHeat>,
    pub nickel_w: f64,
    pub cells_w: f64,
    pub welds_w: f64,
    /// Rezystancja całego pakietu między przewodami [mΩ]
    pub pack_mohm: f64,
    pub max_link_w: f64,
    pub max_link_a: f64,
    /// Nierównomierność prądu w grupie: (maks − min) / średnia, dla każdej grupy
    pub group_spread: Vec<f64>,
    pub lead_neg_cell: usize,
    pub lead_pos_cell: usize,
    pub converged: bool,
}

impl HeatResult {
    pub fn overloaded(&self) -> usize {
        self.links.iter().filter(|l| l.overloaded()).count()
    }

    pub fn total_w(&self) -> f64 {
        self.nickel_w + self.cells_w + self.welds_w
    }

    /// Indeksy pasków posortowane od najgorętszego.
    pub fn hottest_links(&self, n: usize) -> Vec<usize> {
        let mut idx: Vec<usize> = (0..self.links.len()).collect();
        idx.sort_by(|&a, &b| self.links[b].heat_w.total_cmp(&self.links[a].heat_w));
        idx.truncate(n);
        idx
    }
}

fn strip_ohm(c: &StripChoice, rho: f64, length_mm: f64) -> f64 {
    let area = (c.thickness_mm * c.width_mm * c.layers as f64).max(1e-6);
    rho * (length_mm / 1000.0) / area
}

/// Ogniwo blaszki o numerze odczepu `tap`, do którego przylutowano przewód.
fn lead_cell(layout: &Layout, tap: usize, lead: LeadPoint) -> (usize, Side) {
    let plate = layout.plates.iter().find(|p| p.tap == tap).expect("blaszka odczepu");
    let cells = &plate.cells;
    let pick = match lead {
        LeadPoint::First => *cells.iter().min_by_key(|&&c| layout.cells[c].order).unwrap(),
        LeadPoint::Last => *cells.iter().max_by_key(|&&c| layout.cells[c].order).unwrap(),
        LeadPoint::Center => *cells
            .iter()
            .min_by(|&&a, &&b| {
                let d = |c: usize| (layout.cells[c].x - plate.cx).powi(2) + (layout.cells[c].y - plate.cy).powi(2);
                d(a).total_cmp(&d(b))
            })
            .unwrap(),
    };
    (pick, plate.side)
}

pub fn simulate(layout: &Layout, cell_ir_mohm: f64, plan: &StripPlan, load_a: f64, set: &HeatSettings) -> HeatResult {
    let n = layout.cells.len();
    let node = |cell: usize, side: Side| if side == Side::Top { cell } else { n + cell };
    let rho = plan.material.resistivity();
    let load = load_a.max(0.0);

    // blaszka (strona, grupa) → numer odczepu
    let tap_of = |side: Side, group: usize| {
        layout.plates.iter().find(|p| p.side == side && p.groups.contains(&group)).map(|p| p.tap).unwrap_or(0)
    };

    // krawędzie sieci: (węzeł a, węzeł b, rezystancja Ω); dla pasków także dopuszczalny prąd taśmy
    let mut edges: Vec<(usize, usize, f64)> = Vec::with_capacity(layout.links.len() + n);
    let mut ratings: Vec<f64> = Vec::with_capacity(layout.links.len());
    for l in &layout.links {
        let (ca, cb) = (&layout.cells[l.a], &layout.cells[l.b]);
        let len = ((ca.x - cb.x).powi(2) + (ca.y - cb.y).powi(2)).sqrt();
        let tap = tap_of(l.side, ca.group);
        let strip = if l.series {
            &plan.series
        } else if tap == 0 || tap == layout.s {
            &plan.terminal
        } else {
            &plan.parallel
        };
        edges.push((node(l.a, l.side), node(l.b, l.side), strip_ohm(strip, rho, len).max(1e-7)));
        ratings.push(strip.rating_a);
    }
    let weld_ohm = set.weld_mohm_per_spot / 1000.0 / set.spots_per_terminal.max(1) as f64;
    let cell_ohm = cell_ir_mohm / 1000.0 + 2.0 * weld_ohm;
    for i in 0..n {
        edges.push((node(i, Side::Top), node(i, Side::Bottom), cell_ohm.max(1e-6)));
    }

    let (neg_cell, neg_side) = lead_cell(layout, 0, set.lead);
    let (pos_cell, pos_side) = lead_cell(layout, layout.s, set.lead);
    let ground = node(neg_cell, neg_side);
    let source = node(pos_cell, pos_side);

    // G·V = J, węzeł B− uziemiony (V = 0); prąd obciążenia wypływa z węzła B+
    let m = 2 * n;
    let mut diag = vec![0.0; m];
    for &(a, b, r) in &edges {
        diag[a] += 1.0 / r;
        diag[b] += 1.0 / r;
    }
    let matvec = |x: &[f64], y: &mut [f64]| {
        y.iter_mut().for_each(|v| *v = 0.0);
        for &(a, b, r) in &edges {
            let g = 1.0 / r;
            let d = x[a] - x[b];
            y[a] += g * d;
            y[b] -= g * d;
        }
        y[ground] = 0.0;
    };
    let mut rhs = vec![0.0; m];
    rhs[source] = -load;

    let mut v = vec![0.0; m];
    let mut r = rhs.clone();
    let precond = |r: &[f64], z: &mut [f64]| {
        for i in 0..m {
            z[i] = if i == ground || diag[i] == 0.0 { 0.0 } else { r[i] / diag[i] };
        }
    };
    let mut z = vec![0.0; m];
    precond(&r, &mut z);
    let mut p = z.clone();
    let mut rz: f64 = r.iter().zip(&z).map(|(a, b)| a * b).sum();
    let norm_b = rhs.iter().map(|x| x * x).sum::<f64>().sqrt().max(1e-30);
    let mut ap = vec![0.0; m];
    let mut converged = load == 0.0;
    for _ in 0..(20 * m).max(200) {
        if converged {
            break;
        }
        matvec(&p, &mut ap);
        let pap: f64 = p.iter().zip(&ap).map(|(a, b)| a * b).sum();
        if pap.abs() < 1e-300 {
            break;
        }
        let alpha = rz / pap;
        for i in 0..m {
            v[i] += alpha * p[i];
            r[i] -= alpha * ap[i];
        }
        if r.iter().map(|x| x * x).sum::<f64>().sqrt() < 1e-11 * norm_b {
            converged = true;
            break;
        }
        precond(&r, &mut z);
        let rz_new: f64 = r.iter().zip(&z).map(|(a, b)| a * b).sum();
        let beta = rz_new / rz;
        rz = rz_new;
        for i in 0..m {
            p[i] = z[i] + beta * p[i];
        }
    }
    v[ground] = 0.0;

    let links: Vec<LinkHeat> = edges[..layout.links.len()]
        .iter()
        .zip(&ratings)
        .map(|(&(a, b, r), &rating_a)| {
            let i = (v[a] - v[b]) / r;
            LinkHeat {
                current_a: i.abs(),
                heat_w: i * i * r,
                resistance_mohm: r * 1000.0,
                drop_mv: (v[a] - v[b]).abs() * 1000.0,
                rating_a,
            }
        })
        .collect();
    let cells: Vec<CellHeat> = (0..n)
        .map(|c| {
            let i = (v[node(c, Side::Top)] - v[node(c, Side::Bottom)]) / cell_ohm;
            CellHeat { current_a: i.abs(), heat_w: i * i * cell_ohm }
        })
        .collect();

    let nickel_w = links.iter().map(|l| l.heat_w).sum();
    let welds_w: f64 = cells.iter().map(|c| c.current_a.powi(2) * 2.0 * weld_ohm).sum();
    let cells_w = cells.iter().map(|c| c.heat_w).sum::<f64>() - welds_w;
    let group_spread = (0..layout.s)
        .map(|g| {
            let cur: Vec<f64> = layout.cells.iter().enumerate().filter(|(_, c)| c.group == g).map(|(i, _)| cells[i].current_a).collect();
            let avg = cur.iter().sum::<f64>() / cur.len().max(1) as f64;
            let (mn, mx) = cur.iter().fold((f64::MAX, 0.0f64), |(a, b), &x| (a.min(x), b.max(x)));
            if avg > 1e-12 { (mx - mn) / avg } else { 0.0 }
        })
        .collect();

    HeatResult {
        max_link_w: links.iter().map(|l| l.heat_w).fold(0.0, f64::max),
        max_link_a: links.iter().map(|l| l.current_a).fold(0.0, f64::max),
        links,
        cells,
        nickel_w,
        cells_w,
        welds_w,
        pack_mohm: if load > 0.0 { (v[source] - v[ground]).abs() / load * 1000.0 } else { 0.0 },
        group_spread,
        lead_neg_cell: neg_cell,
        lead_pos_cell: pos_cell,
        converged,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::calc::{pack_stats, strip_plan, StripMaterial, StripSettings};
    use crate::cells::builtin_cells;
    use crate::layout::{build_layout, LayoutParams};

    fn run(s: usize, p: usize, load: f64, lead: LeadPoint) -> (Layout, HeatResult) {
        let cell = builtin_cells().into_iter().find(|c| c.name.contains("30Q")).unwrap();
        let layout = build_layout(s, p, cell.diameter_mm, &LayoutParams::default());
        let st = pack_stats(&cell, s, p, load);
        let set = StripSettings { material: StripMaterial::PureNickel, max_thickness_mm: 0.2, width_mm: 0.0 };
        let plan = strip_plan(&set, &st, layout.min_series_links, cell.diameter_mm, layout.pitch);
        let hs = HeatSettings { weld_mohm_per_spot: 0.5, spots_per_terminal: 2, lead };
        let r = simulate(&layout, cell.ir_mohm, &plan, load, &hs);
        (layout, r)
    }

    #[test]
    fn energy_balance_and_total_current() {
        let (layout, r) = run(4, 3, 20.0, LeadPoint::Center);
        assert!(r.converged);
        // moc dostarczona = I²·R_pakietu = suma strat
        let p_in = 20.0f64.powi(2) * r.pack_mohm / 1000.0;
        assert!((p_in - r.total_w()).abs() < 1e-6 * p_in.max(1.0), "{p_in} vs {}", r.total_w());
        // przez każdą grupę płynie cały prąd obciążenia
        for g in 0..layout.s {
            let sum: f64 = layout.cells.iter().enumerate().filter(|(_, c)| c.group == g).map(|(i, _)| r.cells[i].current_a).sum();
            assert!((sum - 20.0).abs() < 1e-6, "grupa {g}: {sum}");
        }
    }

    #[test]
    fn large_pack_converges_quickly() {
        let t = std::time::Instant::now();
        let (_, r) = run(24, 20, 100.0, LeadPoint::First);
        assert!(r.converged);
        let ms = t.elapsed().as_millis();
        eprintln!("24S20P: {ms} ms");
        assert!(ms < 3000, "za wolno: {ms} ms");
    }

    #[test]
    fn series_chain_carries_full_current() {
        let (_, r) = run(3, 1, 10.0, LeadPoint::Center);
        for l in &r.links {
            assert!((l.current_a - 10.0).abs() < 1e-6);
        }
        assert!(r.group_spread.iter().all(|&s| s < 1e-9));
    }

    #[test]
    fn corner_lead_is_less_even_than_center() {
        let (_, center) = run(2, 6, 30.0, LeadPoint::Center);
        let (_, corner) = run(2, 6, 30.0, LeadPoint::First);
        let worst = |r: &HeatResult| r.group_spread.iter().copied().fold(0.0, f64::max);
        assert!(worst(&corner) > worst(&center));
        assert!(corner.max_link_w > center.max_link_w);
        // przy przewodzie w rogu pierwszy pasek blaszki bieguna niesie prawie cały prąd
        assert!(corner.max_link_a > center.max_link_a);
    }
}
