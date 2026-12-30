//! hanami: pixel cherry blossoms with physics, a visualizer for cliamp 3.
//!  * petals and blossoms drift down at an angle, tumble, land and settle into soft drifts;
//!  * the crest of the drifts glows with the spectrum (bass on the left, treble on the right);
//!  * on a beat the drifts jump, a handful of petals is torn from the sky and a gust blows;
//!  * drawn with Unicode 16 octants: 2x4 solid pixels per cell.
//! https://github.com/niteover/cliamp-plugin-hanami  (MIT)

mod glyphs;
pub mod scene;

use cliamp_plugin::{Frame, Reply, Value, call, json, plugin};
use scene::{Config, Scene};
use std::cell::RefCell;

thread_local! {
    static SCENE: RefCell<Option<Scene>> = const { RefCell::new(None) };
}

fn new_scene() -> Scene {
    let config = call("config", json!({})).unwrap_or(Value::Null);
    let seed = call("time", json!({})).ok().and_then(|t| t.as_f64()).unwrap_or(7.0);
    Scene::new(Config::read(|key| config[key].as_str()), seed as u64)
}

fn handle(method: &str, _: &Value) -> Reply {
    match method {
        "vis.init" => SCENE.set(Some(new_scene())),
        "vis.destroy" => SCENE.set(None),
        #[cfg(feature = "bench")]
        "command.test" => return bench(),
        _ => {}
    }
    Ok(Value::Null)
}

fn draw(frame: &Frame) -> Vec<u8> {
    // a frame can arrive without vis.init: after a timeout the host starts a fresh instance
    SCENE.with_borrow_mut(|scene| {
        scene
            .get_or_insert_with(new_scene)
            .render(&frame.bands, frame.number, frame.rows, frame.cols)
            .into_bytes()
    })
}

#[cfg(feature = "bench")]
fn bench() -> Reply {
    let now = || call("time", json!({})).ok().and_then(|t| t.as_f64()).unwrap_or(0.0);
    let mut out = Vec::new();
    for (rows, cols) in [(10, 80), (32, 114), (62, 234), (150, 500), (250, 900)] {
        let mut scene = Scene::new(Config::default(), 7);
        let (mut sum, mut worst) = (0.0, 0.0f64);
        for n in 0..200u64 {
            let level = if n % 12 == 0 { 0.95 } else { 0.3 };
            let start = now();
            scene.render(&[level; 10], n, rows, cols);
            let ms = now() - start;
            sum += ms;
            worst = worst.max(ms);
        }
        out.push(json!(format!("{cols}x{rows}: avg {:.1} ms, worst {worst} ms", sum / 200.0)));
    }
    Ok(Value::Array(out))
}

plugin!(handle, draw);
