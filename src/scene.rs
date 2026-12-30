//! The scene: falling petals, the drifts they pile up into, and the drawing.

use crate::glyphs;
use std::f64::consts::{PI, TAU};
use std::fmt::Write;

// ---------------------------------------------------------------- colours

type Color = [f64; 3];

fn hex(text: &str) -> Option<Color> {
    let digits = text.strip_prefix('#').unwrap_or(text);
    if digits.len() != 6 || !digits.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    let v = u32::from_str_radix(digits, 16).ok()?;
    Some([(v >> 16) as f64, (v >> 8 & 255) as f64, (v & 255) as f64])
}

fn lerp(a: Color, b: Color, t: f64) -> Color {
    [0, 1, 2].map(|i| a[i] + (b[i] - a[i]) * t)
}

fn shade(c: Color, k: f64) -> Color {
    c.map(|v| v * k)
}

/// Colours are quantised to steps of 8, so neighbouring cells share escapes.
fn quantise(c: Color) -> [u8; 3] {
    c.map(|v| v.clamp(0.0, 255.0) as u8 & !7)
}

pub struct Config {
    far: Color,
    mid: Color,
    near: Color,
    /// petals torn loose by a beat, glowing crest
    flash: Color,
    /// tint of fallen petals, blossom centres
    pile: Color,
    quadrant: bool,
}

impl Default for Config {
    fn default() -> Self {
        Config::read(|_| None)
    }
}

impl Config {
    /// Missing and malformed values fall back to the defaults.
    pub fn read<'a>(get: impl Fn(&str) -> Option<&'a str>) -> Self {
        let color = |key, default| get(key).and_then(hex).or(hex(default)).unwrap();
        Config {
            far: color("far", "#c45c90"),
            mid: color("mid", "#ec74a6"),
            near: color("near", "#ff9fc2"),
            flash: color("flash", "#ff4d6d"),
            pile: color("pile", "#e0435f"),
            quadrant: get("glyphs") == Some("quadrant"),
        }
    }

    fn petal(&self, size: Size) -> Color {
        match size {
            Size::Big | Size::Bloom => self.near,
            Size::Mid => self.mid,
            Size::Small => self.far,
        }
    }
}

// ---------------------------------------------------------------- random numbers

struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        // splitmix64
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        z ^ (z >> 31)
    }
    /// 0 <= f < 1
    fn f(&mut self) -> f64 {
        (self.next() >> 11) as f64 / (1u64 << 53) as f64
    }
    /// 0 <= n < limit
    fn below(&mut self, limit: usize) -> usize {
        (self.f() * limit as f64) as usize
    }
    fn chance(&mut self, p: f64) -> bool {
        self.f() < p
    }
}

// ---------------------------------------------------------------- petals

#[derive(Clone, Copy, PartialEq)]
enum Size {
    Big,
    Mid,
    Small,
    Bloom,
}

/// X = petal, O = red blossom centre
type Shape = &'static [&'static str];

impl Size {
    /// Tumble phases: flat, tilted one way, tilted the other way, edge-on.
    fn shapes(self) -> &'static [Shape] {
        match self {
            Size::Big => &[
                &[".XX.", "XXXX", "XXXX", ".X.X"], // petal with a notch at the tip
                &["XX..", "XXX.", ".XXX", "..XX"],
                &["..XX", ".XXX", "XXX.", "XX.."],
                &[".XXX.", "XXXXX"],
            ],
            Size::Mid => &[
                &[".X.", "XXX", "XX."],
                &["XX.", "XXX", ".XX"],
                &[".XX", "XXX", "XX."],
                &["XXXX"],
            ],
            Size::Small => &[&["XX", "X."], &["XX"], &[".X", "XX"]],
            Size::Bloom => &[
                &["..X..", ".XXX.", "XXOXX", ".XXX.", ".X.X."],
                &[".X.X.", "XXXXX", ".XOX.", "XXXXX", "..X.."],
            ],
        }
    }

    /// How many pixels a landed petal adds to the drift.
    fn mass(self) -> usize {
        match self {
            Size::Big => 5,
            Size::Mid => 3,
            Size::Small => 2,
            Size::Bloom => 8,
        }
    }
}

struct Petal {
    size: Size,
    depth: f64,
    term: f64,
    x: f64,
    y: f64,
    vx: f64,
    vy: f64,
    phase: f64,
    spin: f64,
    flash: f64,
    slot: u64,
    steer: Option<f64>,
    /// part of the constant fall; beat bursts are extra and not counted in its budget
    steady: bool,
}

/// A spot the wind carries petals to: drifts grow there.
struct Drift {
    x: f64,
    width: f64,
    weight: f64,
}

/// The way to the nearest drift spot, in a world that wraps around.
fn to_nearest(drifts: &[Drift], x: f64, width: f64) -> f64 {
    drifts
        .iter()
        .map(|d| (d.x - x + width * 1.5).rem_euclid(width) - width / 2.0)
        .min_by(|a, b| a.abs().total_cmp(&b.abs()))
        .unwrap_or(0.0)
}

/// The spectrum level under a pixel column, smoothed between bands.
fn band_at(bands: &[f64], x: usize, width: usize) -> f64 {
    let Some(last) = bands.len().checked_sub(1) else { return 0.0 };
    let f = x as f64 / (width.max(2) - 1) as f64 * last as f64;
    let i = (f as usize).min(last);
    let t = (1.0 - ((f - i as f64) * PI).cos()) / 2.0;
    bands[i] + (bands[(i + 1).min(last)] - bands[i]) * t
}

// ---------------------------------------------------------------- canvas

#[derive(Clone, Copy)]
struct Cell {
    mask: u8,
    priority: f64,
    color: Color,
}

const EMPTY: Cell = Cell { mask: 0, priority: -1.0, color: [0.0; 3] };

struct Canvas {
    cols: usize,
    rows: usize,
    cells: Vec<Cell>,
}

impl Canvas {
    /// The highest priority drawn into a cell gives it its colour.
    fn dot(&mut self, x: i64, y: i64, color: Color, priority: f64) {
        if x < 0 || y < 0 || x >= self.cols as i64 * 2 || y >= self.rows as i64 * 4 {
            return;
        }
        let (x, y) = (x as usize, y as usize);
        let cell = &mut self.cells[y / 4 * self.cols + x / 2];
        cell.mask |= 1 << (y % 4 * 2 + x % 2);
        if cell.priority < priority {
            cell.priority = priority;
            cell.color = color;
        }
    }

    fn text(&self, quadrant: bool) -> String {
        let mut out = String::with_capacity(self.cells.len() * 6);
        for (r, row) in self.cells.chunks(self.cols).enumerate() {
            if r > 0 {
                out.push('\n');
            }
            let mut last = None;
            for cell in row {
                if cell.mask == 0 {
                    out.push(' ');
                    continue;
                }
                let color = quantise(cell.color);
                if last != Some(color) {
                    let [r, g, b] = color;
                    let _ = write!(out, "\x1b[38;2;{r};{g};{b}m");
                    last = Some(color);
                }
                out.push(if quadrant {
                    glyphs::quadrant(cell.mask)
                } else {
                    glyphs::OCTANT[cell.mask as usize]
                });
            }
            out.push_str("\x1b[0m");
        }
        out
    }
}

// ---------------------------------------------------------------- scene

/// Starting drift pixels dropped per frame, so a big window does not stall.
const SEED_PER_FRAME: usize = 150;

pub struct Scene {
    config: Config,
    rng: Rng,
    /// size in pixels: 2 per column, 4 per row
    w: usize,
    h: usize,
    /// fall speed and wind, scaled to the window
    fall: f64,
    drag: f64,
    petals: Vec<Petal>,
    /// layer colours of each pixel column, bottom up; the length is the drift height
    pile: Vec<Vec<Color>>,
    total: usize,
    drifts: Vec<Drift>,
    seed_loose: usize,
    seed_drift: usize,
    wind: f64,
    prev_bands: Vec<f64>,
    flux_avg: f64,
    cooldown: i32,
    canvas: Canvas,
}

impl Scene {
    pub fn new(config: Config, seed: u64) -> Self {
        Scene {
            config,
            rng: Rng(seed),
            w: 0,
            h: 0,
            fall: 1.0,
            drag: 1.0,
            petals: Vec::new(),
            pile: Vec::new(),
            total: 0,
            drifts: Vec::new(),
            seed_loose: 0,
            seed_drift: 0,
            wind: 0.0,
            prev_bands: Vec::new(),
            flux_avg: 0.0,
            cooldown: 0,
            canvas: Canvas { cols: 0, rows: 0, cells: Vec::new() },
        }
    }

    fn new_petal(&mut self, at: Option<(f64, f64)>, steady: bool) -> Petal {
        let rng = &mut self.rng;
        let r = rng.f();
        let mut size = if r < 0.3 {
            Size::Big
        } else if r < 0.8 {
            Size::Mid
        } else {
            Size::Small
        };
        if rng.below(15) == 0 {
            size = Size::Bloom;
        }
        let depth = match size {
            Size::Big | Size::Bloom => 1.0,
            Size::Mid => 0.6,
            Size::Small => 0.3,
        };
        let term = 0.10 + depth * 0.18 + rng.f() * 0.08;
        let (x, y) = at.unwrap_or_else(|| (rng.f() * self.w as f64, -3.0 - rng.f() * 6.0));
        Petal {
            size,
            depth,
            term,
            x,
            y,
            vx: (rng.f() - 0.5) * 0.15,
            vy: term,
            phase: rng.f() * TAU,
            spin: 0.012 + rng.f() * 0.02,
            flash: 0.0,
            slot: rng.below(8) as u64,
            steer: None,
            steady,
        }
    }

    // ------------------------------------------------ drifts (sandpile physics)

    fn wrap(&self, x: i64) -> usize {
        x.rem_euclid(self.w as i64) as usize
    }

    fn height(&self, x: i64) -> usize {
        self.pile[self.wrap(x)].len()
    }

    /// Slopes are at most "1 down per 3 across": this keeps the hills gentle.
    /// Tops get randomly rounded.
    fn lower_near(&mut self, x: i64, dir: i64) -> bool {
        let h = self.height(x);
        (1..=2).any(|k| self.height(x + dir * k) + 1 < h)
            || (self.height(x + dir) < h && self.rng.chance(0.3))
    }

    /// Drop a pixel: it rolls down the slope.
    fn add_dot(&mut self, x: f64, color: Color) {
        let mut x = self.wrap(x.floor() as i64) as i64;
        for _ in 0..120 {
            let left = self.lower_near(x, -1);
            let right = self.lower_near(x, 1);
            let step = match (left, right) {
                (true, true) => if self.rng.chance(0.5) { -1 } else { 1 },
                (true, false) => -1,
                (false, true) => 1,
                (false, false) => break,
            };
            x = self.wrap(x + step) as i64;
        }
        if self.pile[x as usize].len() < self.h {
            self.pile[x as usize].push(color);
            self.total += 1;
        }
    }

    /// Remove the top pixel; neighbours that become too steep slide into the gap.
    fn take_top(&mut self, x: i64, depth: u32) -> Option<Color> {
        let x = self.wrap(x);
        let color = self.pile[x].pop()?;
        self.total -= 1;
        if depth < 6 {
            for side in [-1, 1] {
                let n = x as i64 + side;
                if self.height(n) > self.pile[x].len() + 1
                    && let Some(c) = self.take_top(n, depth + 1)
                {
                    self.add_dot(x as f64, c);
                }
            }
        }
        Some(color)
    }

    /// Fallen petals are pinker and a bit darker.
    fn fallen(&mut self, base: Color) -> Color {
        shade(lerp(base, self.config.pile, 0.45), 0.88 + self.rng.f() * 0.12)
    }

    /// How many petals fall at a loudness factor of `k`.
    fn fall_count(&self, k: f64) -> usize {
        let (rows, cols) = (self.canvas.rows as f64, self.canvas.cols as f64);
        (rows * cols / 75.0 * 1.1 * (rows / 25.0).min(1.0) * k) as usize + 4
    }

    fn resize(&mut self, rows: usize, cols: usize) {
        if self.canvas.rows == rows && self.canvas.cols == cols {
            return;
        }
        (self.w, self.h) = (cols * 2, rows * 4);
        let (w, h) = (self.w as f64, self.h as f64);
        self.fall = (h / 55.0).max(0.35);
        self.drag = (w / 200.0).max(1.0);
        self.canvas = Canvas { cols, rows, cells: vec![EMPTY; rows * cols] };
        self.pile = vec![Vec::new(); self.w];
        self.total = 0;
        let count = (self.w / 26).max(4);
        self.drifts = (0..count)
            .map(|i| Drift {
                x: (i as f64 + self.rng.f() * 0.6) * w / count as f64,
                width: 4.0 + self.rng.f() * 8.0,
                weight: 0.2 + self.rng.f() * 1.6,
            })
            .collect();
        // the scene does not start on bare ground: small drifts already lie at the drift spots
        let seed = (w * h * 0.02).floor();
        self.seed_loose = (seed * 0.35) as usize;
        self.seed_drift = (seed * 0.65) as usize;
        self.petals.clear();
        for _ in 0..self.fall_count(1.0) {
            let at = (self.rng.f() * w, self.rng.f() * h * 0.8);
            let petal = self.new_petal(Some(at), true);
            self.petals.push(petal);
        }
    }

    fn seed_step(&mut self) {
        let weights: f64 = self.drifts.iter().map(|d| d.weight).sum();
        for _ in 0..SEED_PER_FRAME {
            let x = if self.seed_loose > 0 {
                self.seed_loose -= 1;
                self.rng.below(self.w) as f64
            } else if self.seed_drift > 0 {
                self.seed_drift -= 1;
                let mut r = self.rng.f() * weights;
                let spot = self.drifts.iter().find(|d| {
                    r -= d.weight;
                    r <= 0.0
                });
                let (x, width) = spot.map_or((0.0, 4.0), |d| (d.x, d.width));
                x + (self.rng.f() + self.rng.f() - 1.0) * width * 1.5
            } else {
                return;
            };
            let base = [self.config.far, self.config.mid, self.config.near][self.rng.below(3)];
            let color = self.fallen(base);
            self.add_dot(x, color);
        }
    }

    // ------------------------------------------------ frame

    pub fn render(&mut self, input: &[f32], frame: u64, rows: usize, cols: usize) -> String {
        if rows < 2 || cols < 4 {
            return String::new();
        }
        self.resize(rows, cols);
        self.seed_step();

        let bands: Vec<f64> = input
            .iter()
            .map(|&b| if b.is_nan() { 0.0 } else { b.clamp(0.0, 1.0) as f64 })
            .collect();
        let energy = bands.iter().sum::<f64>() / bands.len().max(1) as f64;
        let time = frame as f64;

        let beat = self.listen(&bands);
        let push = 0.10 + (time * 0.003).sin() * 0.06 + self.wind;
        if let Some(flux) = beat {
            self.jump(&bands, flux);
        }
        let step = push * 0.02 * self.drag;
        for d in &mut self.drifts {
            d.x = (d.x + step).rem_euclid(self.w as f64);
        }
        self.blow(push);
        self.melt();

        self.canvas.cells.fill(EMPTY);
        self.move_petals(energy, push, frame);
        self.draw_drifts(&bands);
        self.canvas.text(self.config.quadrant)
    }

    /// Beat detection and the gust it brings. Returns the strength of a beat.
    fn listen(&mut self, bands: &[f64]) -> Option<f64> {
        let flux = bands
            .iter()
            .zip(&self.prev_bands)
            .map(|(now, before)| (now - before).max(0.0))
            .sum::<f64>()
            .min(2.0);
        self.prev_bands = bands.to_vec();
        self.flux_avg = self.flux_avg * 0.9 + flux * 0.1;
        self.cooldown = (self.cooldown - 1).max(0);
        let beat = self.cooldown == 0 && flux > self.flux_avg * 1.5 + 0.05;
        if beat {
            self.cooldown = 10;
            self.wind += 0.18 + flux * 0.2;
        }
        self.wind = (self.wind * 0.92).min(0.5);
        beat.then_some(flux)
    }

    fn jump(&mut self, bands: &[f64], flux: f64) {
        let (w, h) = (self.w as f64, self.h as f64);
        let small = (self.canvas.rows as f64 / 25.0).min(1.0); // calmer in a short window
        // petals fly off the crests, more where that frequency is loud
        for _ in 0..((w * 0.12 * small) as usize).min(40) {
            let x = self.rng.below(self.w);
            let b = band_at(bands, x, self.w);
            if self.pile[x].is_empty() || !self.rng.chance(b + 0.15) {
                continue;
            }
            self.take_top(x as i64, 0);
            let y = h - self.pile[x].len() as f64 - 2.0;
            let mut petal = self.new_petal(Some((x as f64, y)), false);
            petal.size = Size::Small;
            petal.depth = 0.3;
            petal.vy = -(0.4 + b * 1.1 + self.rng.f() * 0.3);
            petal.vx = (self.rng.f() - 0.3) * 0.8;
            petal.flash = 0.5 + b * 0.5;
            self.petals.push(petal);
        }
        // and a handful is torn from the sky
        let (bx, by) = (self.rng.f() * w, self.rng.f() * h * 0.3);
        for _ in 0..(((2.0 + flux * 4.0) * small) as usize).max(1) {
            let at = (bx + (self.rng.f() - 0.5) * 24.0, by + (self.rng.f() - 0.5) * 8.0);
            let mut petal = self.new_petal(Some(at), false);
            petal.vx = 0.3 + self.rng.f() * 0.6;
            petal.flash = 1.0;
            self.petals.push(petal);
        }
    }

    /// Strong wind blows the crests downwind, like drifting snow.
    fn blow(&mut self, push: f64) {
        for _ in 0..(self.w as f64 * (push - 0.4) * 0.12).max(0.0) as usize {
            let x = self.rng.below(self.w) as i64;
            if self.height(x) > self.height(x + 1)
                && let Some(c) = self.take_top(x, 0)
            {
                self.add_dot(x as f64 + 1.0 + (push * 3.0).floor(), c);
            }
        }
    }

    /// The drifts must not bury the screen: cap the volume and let it slowly melt.
    fn melt(&mut self) {
        let over = self.total as f64 - (self.w * self.h) as f64 * 0.05;
        let count = if over > 0.0 {
            (over / 30.0).ceil() as usize
        } else {
            self.rng.chance(0.15) as usize
        };
        // crests melt first, the thin carpet on the ground lasts longer
        for _ in 0..count {
            let crest = (0..8).find_map(|_| {
                let x = self.rng.below(self.w) as i64;
                let h = self.height(x);
                (h >= 3 && h >= self.height(x - 1) && h >= self.height(x + 1)).then_some(x)
            });
            if let Some(x) = crest {
                self.take_top(x, 0);
            } else if self.rng.chance(0.2) {
                let x = self.rng.below(self.w) as i64;
                self.take_top(x, 0);
            }
        }
    }

    fn move_petals(&mut self, energy: f64, push: f64, frame: u64) {
        let (w, h) = (self.w as f64, self.h as f64);
        let time = frame as f64;
        // the constant fall: louder = denser
        let target = self.fall_count(0.7 + energy * 1.2).min(500);
        let steady = self.petals.iter().filter(|p| p.steady).count();
        for _ in steady..target {
            let petal = self.new_petal(None, true);
            self.petals.push(petal);
        }
        let mut excess = steady.saturating_sub(target);

        let speed = 0.6 + energy * 0.9;
        let petals = std::mem::take(&mut self.petals);
        for mut p in petals {
            // gravity: accelerate to terminal velocity (petals thrown up slow down first)
            p.vy = (p.vy + 0.06).min(p.term * speed);
            p.vx *= 0.97;
            if p.y > h * 0.6 {
                // steer towards the nearest drift spot; they move slowly, so re-check every 8 frames
                let steer = match p.steer {
                    Some(s) if !(frame + p.slot).is_multiple_of(8) => s,
                    _ if to_nearest(&self.drifts, p.x, w) > 0.0 => 0.02,
                    _ => -0.02,
                };
                p.steer = Some(steer);
                p.vx += steer;
            }
            let sway = (time * 0.05 + p.phase).sin() * 0.15;
            p.x += (push * (0.5 + p.depth) + p.vx + sway) * self.drag;
            p.y += p.vy * self.fall;
            if p.x >= w + 4.0 {
                p.x -= w + 8.0;
            } else if p.x < -5.0 {
                p.x += w + 8.0;
            }
            p.flash = (p.flash - 0.025).max(0.0);

            let (x, y) = (p.x.floor() as i64, p.y.floor() as i64);
            let base = self.config.petal(p.size);
            if p.vy > 0.0 && y + 3 >= self.h as i64 - self.height(x + 1) as i64 {
                self.land(&p, self.wrap(x + 1) as f64, base);
                if p.steady {
                    if excess > 0 {
                        excess -= 1;
                    } else {
                        let petal = self.new_petal(None, true);
                        self.petals.push(petal);
                    }
                }
                continue;
            }
            let shapes = p.size.shapes();
            let shape = shapes[(time * p.spin + p.phase) as usize % shapes.len()];
            let color = lerp(base, self.config.flash, p.flash.min(1.0));
            for (dy, line) in shape.iter().enumerate() {
                for (dx, ch) in line.bytes().enumerate() {
                    let color = match ch {
                        b'X' => color,
                        b'O' => self.config.pile,
                        _ => continue,
                    };
                    self.canvas.dot(x + dx as i64, y + dy as i64, color, 2.0 + p.depth);
                }
            }
            self.petals.push(p);
        }
    }

    fn land(&mut self, petal: &Petal, x: f64, base: Color) {
        let color = self.fallen(base);
        // the wind sometimes carries a landed petal towards the nearest drift spot
        let x = if self.rng.chance(0.3) {
            let way = to_nearest(&self.drifts, x, self.w as f64).clamp(-6.0, 6.0);
            x + way + (self.rng.f() - 0.5) * 2.0
        } else {
            x
        };
        for _ in 0..petal.size.mass() {
            let offset = self.rng.below(3) as f64 - 1.0;
            self.add_dot(x + offset, color);
        }
    }

    fn draw_drifts(&mut self, bands: &[f64]) {
        for (x, column) in self.pile.iter().enumerate() {
            let Some((&crest, body)) = column.split_last() else { continue };
            let bottom = self.h as i64 - 1;
            for (k, &c) in body.iter().enumerate() {
                let light = 0.6 + 0.4 * k as f64 / body.len() as f64;
                self.canvas.dot(x as i64, bottom - k as i64, shade(c, light), 1.0);
            }
            // crest: light, glowing red where its frequency is loud
            let glow = band_at(bands, x, self.w);
            let color = lerp(lerp(crest, self.config.near, 0.6), self.config.flash, glow * glow);
            self.canvas.dot(x as i64, bottom - body.len() as i64, color, 1.0);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Checks the frame size and returns the characters without escapes.
    fn plain(frame: &str, rows: usize, cols: usize) -> String {
        let mut out = String::new();
        let mut chars = frame.chars();
        while let Some(c) = chars.next() {
            if c == '\x1b' {
                chars.by_ref().find(|&c| c == 'm').expect("unterminated escape");
            } else {
                out.push(c);
            }
        }
        assert_eq!(out.split('\n').count(), rows);
        assert!(out.split('\n').all(|line| line.chars().count() == cols));
        out
    }

    #[test]
    fn frames_keep_their_size_and_the_drifts_stay_low() {
        for (rows, cols) in [(2, 4), (5, 74), (10, 80), (62, 234)] {
            let mut scene = Scene::new(Config::default(), 1);
            let mut halfway = 0;
            for n in 0..3000 {
                if n == 1500 {
                    halfway = scene.petals.len();
                }
                let level = if n % 12 == 0 { 1.0 } else { 0.2 };
                let frame = scene.render(&[level; 10], n, rows, cols);
                if n % 50 == 0 {
                    plain(&frame, rows, cols);
                }
            }
            assert_eq!(scene.total, scene.pile.iter().map(Vec::len).sum::<usize>());
            assert!(scene.total as f64 <= (scene.w * scene.h) as f64 * 0.15 + 40.0);
            // beat bursts land and disappear: the number of petals levels off
            assert!(scene.petals.len() < halfway * 5 / 4 + 20, "{halfway} -> {}", scene.petals.len());
        }
    }

    #[test]
    fn survives_odd_input_and_resizes() {
        let mut scene = Scene::new(Config::default(), 2);
        assert_eq!(scene.render(&[0.5; 10], 0, 1, 3), "");
        for (n, (rows, cols)) in [(10, 80), (40, 20), (2, 200), (30, 90)].into_iter().enumerate() {
            for bands in [&[][..], &[f32::NAN, 9.0, -3.0], &[f32::INFINITY; 128], &[0.4]] {
                plain(&scene.render(bands, n as u64, rows, cols), rows, cols);
            }
        }
    }

    #[test]
    fn a_beat_throws_petals_but_silence_does_not() {
        let mut scene = Scene::new(Config::default(), 3);
        for n in 0..100 {
            scene.render(&[0.0; 10], n, 30, 100);
        }
        assert!(scene.petals.iter().all(|p| p.steady));
        scene.render(&[0.9; 10], 100, 30, 100);
        assert!(scene.petals.iter().any(|p| !p.steady && p.vy < 0.0));
    }

    #[test]
    fn reads_colours_and_glyphs() {
        let c = Config::read(|k| match k {
            "far" => Some("#010203"),
            "mid" => Some("ff0000"),
            "near" => Some("+12345"),
            "glyphs" => Some("quadrant"),
            _ => None,
        });
        assert_eq!(c.far, [1.0, 2.0, 3.0]);
        assert_eq!(c.mid, [255.0, 0.0, 0.0]);
        assert_eq!(c.near, Config::default().near);
        let frame = Scene::new(c, 4).render(&[0.5; 10], 0, 30, 100);
        assert!(plain(&frame, 30, 100).chars().all(|c| " \n▘▝▀▖▌▞▛▗▚▐▜▄▙▟█".contains(c)));
    }
}
