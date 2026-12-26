//! Audit real `.gaf.bin` corpora for pre-slice and post-slice `Rect2::encloses`
//! atlas element bounds invariants across natural and simulated downscale factors.
//!
//! Usage:
//!   cargo run --release -p rocoedge-gaf --example audit_atlas_bounds -- <dir> [--raw-unbounded]
//!
//! Uses the exact same production constants and helpers from `rocoedge_gaf::texture`
//! (`COMBAT_PET_ACTIONS`, `combat_decoded_atlas_budget`, `MAX_UPLOAD_SLICE_DIM`,
//! `scaled_dimension`, `combat_pixel_scale`) as `heads/roco_edge/crates/rocoedge`:
//! - Selects `Spirit` pet models, applies `with_verified_action_aliases`, and
//!   filters `COMBAT_PET_ACTIONS` to sequences present on `Spirit` (requiring `IDLE`).
//!   Note: production scopes action aliasing to logical `gaf/Pet/` paths, whereas
//!   this offline auditor scans content-addressed body directories without path
//!   metadata and assumes every `Spirit` timeline in the directory is a pet body.
//!   Keep that assumption in mind when pointing the tool at mixed effect corpora.
//! - Reports exact per-action resolution counts across the corpus so missing
//!   sequences are never hidden.
//! - Crops via `into_cropped_atlas_regions`, computes `combat_pixel_scale` against
//!   the shared 128M-pixel combat budget (512 MiB in RGBA8), scales via
//!   `into_atlas_pixel_scale_bounded`
//!   (or raw `into_atlas_pixel_scale` when `--raw-unbounded` is passed), plans
//!   slicing via `plan_slice_large_atlases`, and verifies `validate_atlas_element_bounds`.

use std::collections::BTreeMap;
use std::env;
use std::fs;
use std::path::PathBuf;
use std::process::ExitCode;

use rocoedge_gaf::texture::{
  combat_decoded_atlas_budget, combat_pixel_scale, plan_slice_large_atlases, scaled_dimension,
  AtlasRowFormat, SourceAtlasPlan, COMBAT_PET_ACTIONS, MAX_UPLOAD_SLICE_DIM,
};
use rocoedge_gaf::GafBinary;

fn main() -> ExitCode {
  let mut dir: Option<PathBuf> = None;
  let mut raw_unbounded = false;
  for arg in env::args_os().skip(1) {
    if arg == "--raw-unbounded" {
      raw_unbounded = true;
    } else if dir.is_none() {
      dir = Some(PathBuf::from(arg));
    } else {
      eprintln!("unexpected argument: {}", arg.to_string_lossy());
      return ExitCode::from(2);
    }
  }
  let Some(dir) = dir else {
    eprintln!("usage: audit_atlas_bounds <gaf-bodies-dir> [--raw-unbounded]");
    return ExitCode::from(2);
  };
  let entries = match fs::read_dir(&dir) {
    Ok(entries) => entries,
    Err(error) => {
      eprintln!("failed to read {}: {error}", dir.display());
      return ExitCode::from(2);
    }
  };

  let mut paths = Vec::new();
  for entry in entries.flatten() {
    paths.push(entry.path());
  }
  paths.sort();

  let mut gaf_count = 0_usize;
  let mut pet_count = 0_usize;
  let mut skipped_no_idle = 0_usize;
  let mut alias_fail = 0_usize;
  let mut seq_fail = 0_usize;
  let mut crop_fail = 0_usize;
  let mut scale_err = 0_usize;
  let mut plan_err = 0_usize;
  let mut max_atlases = 0_usize;
  let mut max_region_px = 0_u64;
  let mut checked_cases = 0_usize;
  let mut downscaled_nat = 0_usize;
  let mut sliced_nat = 0_usize;
  let mut sliced_sim = 0_usize;
  let mut pre_fails_nat = 0_usize;
  let mut post_fails_nat = 0_usize;
  let mut pre_fails_sim = 0_usize;
  let mut post_fails_sim = 0_usize;
  let mut action_hits: BTreeMap<&'static str, usize> = COMBAT_PET_ACTIONS
    .iter()
    .copied()
    .map(|name| (name, 0_usize))
    .collect();
  let mut actions_resolved_total = 0_usize;
  let mut actions_missing_total = 0_usize;

  for path in paths {
    let Ok(bytes) = fs::read(&path) else {
      continue;
    };
    if bytes.get(..4) == Some(b"\x89PNG".as_slice()) || bytes.len() < 4 {
      continue;
    }
    let Ok(model) = GafBinary::read(&bytes) else {
      continue;
    };
    gaf_count += 1;

    let is_pet = model
      .timelines()
      .values()
      .any(|timeline| timeline.name.as_deref() == Some("Spirit"));
    if !is_pet {
      continue;
    }
    pet_count += 1;

    let file_label = path
      .file_name()
      .map(|name| name.to_string_lossy().into_owned())
      .unwrap_or_else(|| path.display().to_string());

    let aliased = match model.with_verified_action_aliases("Spirit", COMBAT_PET_ACTIONS) {
      Ok(model) => model,
      Err(error) => {
        alias_fail += 1;
        eprintln!("ALIAS_FAIL {file_label}: {error}");
        continue;
      }
    };
    let Ok(root) = aliased.by_name("Spirit") else {
      seq_fail += 1;
      eprintln!("SEQ_FAIL {file_label}: missing Spirit timeline after alias");
      continue;
    };
    let actions: Vec<&str> = COMBAT_PET_ACTIONS
      .iter()
      .copied()
      .filter(|action| root.sequences.contains_key(*action))
      .collect();
    if !actions.contains(&"IDLE") {
      skipped_no_idle += 1;
      continue;
    }
    for &action in COMBAT_PET_ACTIONS {
      if root.sequences.contains_key(action) {
        if let Some(count) = action_hits.get_mut(action) {
          *count += 1;
        }
        actions_resolved_total += 1;
      } else {
        actions_missing_total += 1;
      }
    }
    let projected = match aliased.for_sequences(&actions, "Spirit") {
      Ok(model) => model,
      Err(error) => {
        seq_fail += 1;
        eprintln!("SEQ_FAIL {file_label}: {error}");
        continue;
      }
    };
    let (cropped, regions) = match projected.into_cropped_atlas_regions() {
      Ok(value) => value,
      Err(error) => {
        crop_fail += 1;
        eprintln!("CROP_FAIL {file_label}: {error}");
        continue;
      }
    };

    max_atlases = max_atlases.max(regions.len());
    for region in regions.values() {
      let px = u64::from(region.width.max(0) as u32) * u64::from(region.height.max(0) as u32);
      max_region_px = max_region_px.max(px);
    }

    let natural_scale = match combat_pixel_scale(&regions, AtlasRowFormat::Rgba8) {
      Ok(scale) => scale,
      Err(error) => {
        scale_err += 1;
        eprintln!("SCALE_ERR (natural) {file_label}: {error}");
        continue;
      }
    };
    if natural_scale < 1.0 {
      downscaled_nat += 1;
    }

    let regimes = [
      ("natural", natural_scale, true),
      ("sim_0.94", 0.9437281_f32, false),
      ("sim_0.83", 0.8319425_f32, false),
      ("sim_0.71", 0.7123456_f32, false),
    ];

    for (label, test_scale, is_natural) in regimes {
      checked_cases += 1;
      let mut src_dims_map = BTreeMap::new();
      let mut src_dims = Vec::with_capacity(regions.len());
      for (&atlas_id, region) in &regions {
        let w = scaled_dimension(region.width.max(0) as u32, test_scale);
        let h = scaled_dimension(region.height.max(0) as u32, test_scale);
        src_dims_map.insert(atlas_id, (w, h));
        src_dims.push((atlas_id, w, h, AtlasRowFormat::Rgba8));
      }

      let scaled_res = if test_scale < 1.0 {
        if raw_unbounded {
          cropped.clone().into_atlas_pixel_scale(test_scale)
        } else {
          cropped
            .clone()
            .into_atlas_pixel_scale_bounded(test_scale, &src_dims_map)
        }
      } else {
        Ok(cropped.clone())
      };
      let scaled_model = match scaled_res {
        Ok(model) => model,
        Err(error) => {
          scale_err += 1;
          eprintln!("SCALE_ERR ({label}) {file_label}: {error}");
          continue;
        }
      };

      if let Err(error) = scaled_model.validate_atlas_element_bounds(&src_dims_map) {
        if is_natural {
          pre_fails_nat += 1;
        } else {
          pre_fails_sim += 1;
        }
        eprintln!(
          "PRE_FAIL ({label}) {file_label} atlases={} scale={test_scale}: {error}",
          regions.len()
        );
      }

      match plan_slice_large_atlases(scaled_model, &src_dims, MAX_UPLOAD_SLICE_DIM) {
        Ok(Some(plan)) => {
          if is_natural {
            sliced_nat += 1;
          } else {
            sliced_sim += 1;
          }
          let mut out_dims = BTreeMap::new();
          for (&atlas_id, source_plan) in &plan.per_source {
            match source_plan {
              SourceAtlasPlan::Keep { id } => {
                if let Some(&dims) = src_dims_map.get(&atlas_id) {
                  out_dims.insert(*id, dims);
                }
              }
              SourceAtlasPlan::Split(pages) => {
                for page in pages {
                  out_dims.insert(page.id, (page.width, page.height));
                }
              }
              SourceAtlasPlan::DropUnused => {}
            }
          }
          if let Err(error) = plan.rebound_model.validate_atlas_element_bounds(&out_dims) {
            if is_natural {
              post_fails_nat += 1;
            } else {
              post_fails_sim += 1;
            }
            eprintln!(
              "POST_FAIL ({label}) {file_label} atlases={} scale={test_scale}: {error}",
              regions.len()
            );
          }
        }
        Ok(None) => {}
        Err(error) => {
          plan_err += 1;
          eprintln!("PLAN_ERR ({label}) {file_label}: {error}");
        }
      }
    }
  }

  let coverage_parts: Vec<String> = COMBAT_PET_ACTIONS
    .iter()
    .map(|&name| {
      let count = action_hits.get(name).copied().unwrap_or(0);
      format!("{name}={count}/{pet_count}")
    })
    .collect();
  println!("ACTION_COVERAGE: {}", coverage_parts.join(" "));
  println!(
    "SUMMARY: mode={} budget_bytes={} max_slice_dim={} gaf={} pets={} skipped_no_idle={} alias_fail={} seq_fail={} crop_fail={} scale_err={} plan_err={} actions_resolved_total={} actions_missing_total={} checked_cases={} downscaled_nat={} max_atlases={} max_region_px={} sliced_nat={} sliced_sim={} pre_fails_nat={} post_fails_nat={} pre_fails_sim={} post_fails_sim={}",
    if raw_unbounded { "raw_unbounded" } else { "bounded" },
    combat_decoded_atlas_budget(AtlasRowFormat::Rgba8),
    MAX_UPLOAD_SLICE_DIM,
    gaf_count,
    pet_count,
    skipped_no_idle,
    alias_fail,
    seq_fail,
    crop_fail,
    scale_err,
    plan_err,
    actions_resolved_total,
    actions_missing_total,
    checked_cases,
    downscaled_nat,
    max_atlases,
    max_region_px,
    sliced_nat,
    sliced_sim,
    pre_fails_nat,
    post_fails_nat,
    pre_fails_sim,
    post_fails_sim,
  );

  let total_failures = alias_fail
    + seq_fail
    + crop_fail
    + scale_err
    + plan_err
    + pre_fails_nat
    + post_fails_nat
    + pre_fails_sim
    + post_fails_sim;
  if total_failures > 0 {
    ExitCode::FAILURE
  } else {
    ExitCode::SUCCESS
  }
}
