//! Hardware memory tier classification and slow-but-stable resource budgets for
//! low-RAM mobile devices (typically 3–4 GB Android phones).
//!
//! Tier detection stays purely in Rust (`/proc/meminfo` on Android + optional
//! `ROCOEDGE_MEMORY_TIER=low|standard` override for deterministic testing) so
//! no additional Godot FFI exports are required on `RocoEdgeRuntimeHost`.
use rocoedge_gaf::composition::MAX_COMPOSITION_PIXELS;
use rocoedge_gaf::texture::{LOW_RAM_COMBAT_ATLAS_PIXELS, MAX_COMBAT_ATLAS_PIXELS};
use std::sync::OnceLock;

/// Total system RAM ceiling in KiB classified as `LowRam` on mobile (4.5 GiB).
/// 3 GB phones report ~2.7–2.9 GiB in `/proc/meminfo`; 4 GB phones report
/// ~3.5–3.9 GiB; 6 GB+ phones report ~5.4 GiB+.
pub(crate) const LOW_RAM_THRESHOLD_KIB: u64 = 4_608 * 1024;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum DeviceMemoryTier {
    Standard,
    LowRam,
}

static DETECTED_TIER: OnceLock<DeviceMemoryTier> = OnceLock::new();

pub(crate) fn parse_proc_meminfo_total_kib(content: &str) -> Option<u64> {
    for line in content.lines() {
        let Some(rest) = line.strip_prefix("MemTotal:") else {
            continue;
        };
        let value = rest.split_whitespace().next()?;
        return value.parse::<u64>().ok();
    }
    None
}

pub(crate) fn classify_total_ram_kib(total_kib: u64) -> DeviceMemoryTier {
    if total_kib > 0 && total_kib <= LOW_RAM_THRESHOLD_KIB {
        DeviceMemoryTier::LowRam
    } else {
        DeviceMemoryTier::Standard
    }
}

pub(crate) fn detect_for_target(
    is_mobile: bool,
    env_override: Option<&str>,
    total_ram_kib: Option<u64>,
) -> DeviceMemoryTier {
    if let Some(raw) = env_override {
        match raw.trim().to_ascii_lowercase().as_str() {
            "low" | "low_ram" | "1" | "true" => return DeviceMemoryTier::LowRam,
            "standard" | "normal" | "0" | "false" => return DeviceMemoryTier::Standard,
            _ => {}
        }
    }
    if !is_mobile {
        return DeviceMemoryTier::Standard;
    }
    total_ram_kib.map_or(DeviceMemoryTier::Standard, classify_total_ram_kib)
}

pub(crate) fn current_device_tier() -> DeviceMemoryTier {
    *DETECTED_TIER.get_or_init(|| {
        let is_mobile = cfg!(any(target_os = "android", target_os = "ios"));
        let env_override = std::env::var("ROCOEDGE_MEMORY_TIER").ok();
        let total_ram_kib = if is_mobile && env_override.is_none() {
            std::fs::read_to_string("/proc/meminfo")
                .ok()
                .and_then(|text| parse_proc_meminfo_total_kib(&text))
        } else {
            None
        };
        detect_for_target(is_mobile, env_override.as_deref(), total_ram_kib)
    })
}

pub(crate) const fn is_low_ram(tier: DeviceMemoryTier) -> bool {
    matches!(tier, DeviceMemoryTier::LowRam)
}

pub(crate) const fn media_cache_limit(tier: DeviceMemoryTier, standard_limit: u64) -> u64 {
    match tier {
        DeviceMemoryTier::LowRam => 224 << 20,
        DeviceMemoryTier::Standard => standard_limit,
    }
}

pub(crate) const fn image_decode_permits(tier: DeviceMemoryTier) -> usize {
    match tier {
        DeviceMemoryTier::LowRam => 1,
        DeviceMemoryTier::Standard => 2,
    }
}

pub(crate) const fn preparation_output_bytes(
    tier: DeviceMemoryTier,
    standard_limit: u64,
) -> u64 {
    match tier {
        DeviceMemoryTier::LowRam => 160 << 20,
        DeviceMemoryTier::Standard => standard_limit,
    }
}

pub(crate) const fn preparation_optional_output_bytes(
    tier: DeviceMemoryTier,
    standard_limit: u64,
) -> u64 {
    match tier {
        DeviceMemoryTier::LowRam => 64 << 20,
        DeviceMemoryTier::Standard => standard_limit,
    }
}

pub(crate) const fn preparation_scratch_bytes(
    tier: DeviceMemoryTier,
    standard_limit: u64,
) -> u64 {
    match tier {
        DeviceMemoryTier::LowRam => 64 << 20,
        DeviceMemoryTier::Standard => standard_limit,
    }
}

pub(crate) fn preparation_cpu_permits(tier: DeviceMemoryTier, workers: usize) -> usize {
    match tier {
        // Strictly serial PNG/LZ4 decode on low-RAM phones: slower load, minimal RSS spike.
        DeviceMemoryTier::LowRam => 1,
        DeviceMemoryTier::Standard => {
            if cfg!(any(target_os = "android", target_os = "ios")) {
                workers.saturating_sub(1).clamp(1, 2)
            } else {
                workers.saturating_sub(1).clamp(1, 6)
            }
        }
    }
}

pub(crate) const fn combat_atlas_pixel_ceiling(tier: DeviceMemoryTier) -> u64 {
    match tier {
        DeviceMemoryTier::LowRam => LOW_RAM_COMBAT_ATLAS_PIXELS,
        DeviceMemoryTier::Standard => MAX_COMBAT_ATLAS_PIXELS,
    }
}

pub(crate) const fn derived_cache_max_disk_bytes(
    tier: DeviceMemoryTier,
    standard_limit: u64,
) -> u64 {
    match tier {
        DeviceMemoryTier::LowRam => 256 * 1024 * 1024,
        DeviceMemoryTier::Standard => standard_limit,
    }
}

pub(crate) const fn derived_cache_lru_interval(
    tier: DeviceMemoryTier,
    standard_interval: u64,
) -> u64 {
    match tier {
        DeviceMemoryTier::LowRam => 4,
        DeviceMemoryTier::Standard => standard_interval,
    }
}

/// Soft FBO retention ceiling per GAF renderer when keeping unused pass targets
/// warm. Lowering this on low-RAM phones reclaims idle SubViewport surfaces
/// aggressively without rejecting any valid composition plan.
pub(crate) const fn composition_surface_retain_pixels(tier: DeviceMemoryTier) -> u64 {
    match tier {
        DeviceMemoryTier::LowRam => 1024 * 1024,
        DeviceMemoryTier::Standard => MAX_COMPOSITION_PIXELS as u64,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_proc_meminfo_memtotal_kib() {
        let sample = "MemTotal:        3812456 kB\nMemFree:          182340 kB\n";
        assert_eq!(parse_proc_meminfo_total_kib(sample), Some(3_812_456));
        assert_eq!(parse_proc_meminfo_total_kib("MemFree: 123 kB\n"), None);
    }

    #[test]
    fn classifies_3gb_and_4gb_phones_as_low_ram_and_6gb_plus_as_standard() {
        assert_eq!(classify_total_ram_kib(2_900_000), DeviceMemoryTier::LowRam);
        assert_eq!(classify_total_ram_kib(3_900_000), DeviceMemoryTier::LowRam);
        assert_eq!(
            classify_total_ram_kib(LOW_RAM_THRESHOLD_KIB),
            DeviceMemoryTier::LowRam
        );
        assert_eq!(
            classify_total_ram_kib(LOW_RAM_THRESHOLD_KIB + 1),
            DeviceMemoryTier::Standard
        );
        assert_eq!(
            classify_total_ram_kib(5_800_000),
            DeviceMemoryTier::Standard
        );
        assert_eq!(classify_total_ram_kib(0), DeviceMemoryTier::Standard);
    }

    #[test]
    fn desktop_ignores_small_meminfo_unless_explicitly_overridden() {
        assert_eq!(
            detect_for_target(false, None, Some(3_000_000)),
            DeviceMemoryTier::Standard
        );
        assert_eq!(
            detect_for_target(false, Some("low"), None),
            DeviceMemoryTier::LowRam
        );
        assert_eq!(
            detect_for_target(true, Some("standard"), Some(3_000_000)),
            DeviceMemoryTier::Standard
        );
        assert_eq!(
            detect_for_target(true, None, Some(3_700_000)),
            DeviceMemoryTier::LowRam
        );
    }

    #[test]
    fn low_ram_combat_pet_post_slice_fits_inside_low_ram_output_budget() {
        let pre_slice = rocoedge_gaf::texture::combat_decoded_atlas_budget_for_pixels(
            rocoedge_gaf::texture::AtlasRowFormat::Rgba4444,
            combat_atlas_pixel_ceiling(DeviceMemoryTier::LowRam),
        );
        let post_slice = rocoedge_gaf::texture::max_sliced_atlas_bytes(pre_slice);
        let output_limit = preparation_output_bytes(DeviceMemoryTier::LowRam, 384 << 20);
        assert!(
            post_slice <= output_limit,
            "low-RAM post-slice ceiling ({post_slice}) must fit within low-RAM output budget ({output_limit})"
        );
        assert_eq!(preparation_cpu_permits(DeviceMemoryTier::LowRam, 8), 1);
        assert_eq!(image_decode_permits(DeviceMemoryTier::LowRam), 1);
    }
}
