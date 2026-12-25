//! mb_core: het rekenwerk van de vijanden (scripts/enemies/enemy_manager.gd) in gecompileerde code (godot-rust).
//! Zelfde uitkomst als de GDScript-code, bit voor bit; zie README.md "Rust-kern (mb_core)".
//! Klassen: MbEnemyCore (enemy.rs, de natuurkunde-stap; sinds versie 5 ook proj.rs: scan-cache, projectiel-stap,
//! doelkeuze) en MbEnemyRender (render.rs, de render-buffers).
//! Geen threads, geen extra crates, alleen core/alloc-dingen uit std: draagbaar naar Android/arm64 (Switch-lader).

use godot::prelude::*;

mod enemy;
mod ground;
mod render;
mod shared;

struct MbCoreExtension;

#[gdextension]
unsafe impl ExtensionLibrary for MbCoreExtension {}
