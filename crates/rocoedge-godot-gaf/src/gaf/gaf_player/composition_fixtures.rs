//! Isolated external-format renderer fixtures; no production resource routing.
use super::RocoEdgeGafPlayer;
use godot::prelude::*;
use rocoedge_gaf::{GafModel, GafSourceBlendMode, GafSourceBlendPlacement};
use std::rc::Rc;

#[derive(Clone, Copy, Debug, PartialEq, Eq, GodotConvert, Var, Export)]
#[godot(via=i32)]
pub enum RocoEdgeGafFixtureBlend {
    Normal,
    Add,
    Lighten,
    HardLight,
}

impl RocoEdgeGafPlayer {
    /// JSON is the actual external GAF interchange format, parsed by its owner.
    /// Source projections are selected only by this isolated fixture adapter.
    pub(super) fn initialize_composition_source(
        &mut self,
        source: GString,
        textures: VarDictionary,
        linkage: GString,
        sequence: GString,
        blend: RocoEdgeGafFixtureBlend,
        objects: PackedInt32Array,
        source_ordered_filters: bool,
    ) -> bool {
        if !self.can_initialize() {
            return false;
        }
        let result = (|| {
            let textures = Self::textures_from_dictionary(&textures)?;
            let mut model =
                GafModel::parse(&source.to_string()).map_err(|error| error.to_string())?;
            if source_ordered_filters {
                model = model.with_source_filter_chain(rocoedge_gaf::GafBlurPasses::One);
            }
            let mode = match blend {
                RocoEdgeGafFixtureBlend::Normal => None,
                RocoEdgeGafFixtureBlend::Add => Some(GafSourceBlendMode::Add),
                RocoEdgeGafFixtureBlend::Lighten => Some(GafSourceBlendMode::Lighten),
                RocoEdgeGafFixtureBlend::HardLight => Some(GafSourceBlendMode::HardLight),
            };
            if let Some(mode) = mode {
                let timeline = model
                    .by_name(&linkage.to_string())
                    .map_err(|error| error.to_string())?
                    .id;
                let placements = objects
                    .as_slice()
                    .iter()
                    .map(|object| {
                        u32::try_from(*object)
                            .map(|object| GafSourceBlendPlacement {
                                timeline,
                                object,
                                mode,
                                frames: None,
                            })
                            .map_err(|error| format!("Invalid source fixture object: {error}"))
                    })
                    .collect::<Result<Vec<_>, _>>()?;
                model = model
                    .with_source_blends(&placements)
                    .map_err(|error| error.to_string())?;
            } else if !objects.is_empty() {
                return Err("Normal fixture does not accept source blend objects.".to_string());
            }
            if !sequence.is_empty() {
                model = model
                    .with_full_timeline_sequence(&linkage.to_string(), &sequence.to_string())
                    .map_err(|error| error.to_string())?;
            }
            if self.initialize_model(Rc::new(model), textures, &linkage.to_string(), "fixture") {
                Ok(())
            } else {
                Err("Composition fixture initialization failed.".to_string())
            }
        })();
        if let Err(error) = result {
            godot_warn!("rocoedge: composition fixture rejected: {error}");
            return false;
        }
        true
    }
}
