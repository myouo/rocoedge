//! Managed dynamic local surfaces for multi-pass GAF composition.
//! SubViewports and per-pass sprites are allocated on demand within strict
//! `MAX_COMPOSITION_PASSES` and `MAX_COMPOSITION_DRAWS_PER_PASS` budgets.
use super::{
    to_transform, vector4, RocoEdgeGafRenderer, ShaderParamNames, SpriteSlot, MAX_BACKDROP_COPIES,
    MAX_BACKDROP_PIXELS,
};
use godot::classes::{
    back_buffer_copy, sub_viewport, BackBufferCopy, Node, Node2D, ResourceLoader, Shader,
    ShaderMaterial, Sprite2D, SubViewport, Texture2D, World2D,
};
use godot::obj::{InstanceId, NewGd, Singleton};
use godot::prelude::*;
use rocoedge_gaf::composition::{
    GafCompositionDraw, GafCompositionFilter, GafCompositionImage, GafCompositionPlan,
    MAX_COMPOSITION_DRAWS_PER_PASS, MAX_COMPOSITION_PASSES,
};
use rocoedge_gaf::{AnimationError, GafModel, GafRenderFrame, GafSourceBlendMode, Mat3x2};
use std::{collections::BTreeMap, rc::Rc};

/// Minimal idle FBO footprint retained for inactive compositing `SubViewport`s.
/// Keeps scene node identity stable while releasing large offscreen render
/// target VRAM when a GAF asset is reset (battle end, actor swap, view suspend).
const IDLE_SURFACE_SIZE: Vector2i = Vector2i::new(2, 2);

#[derive(Default)]
pub(super) struct CompositionState {
    passes: Vec<SurfaceSlot>,
    shader: Option<Gd<Shader>>,
    source_shader: Option<Gd<Shader>>,
    filter_shader: Option<Gd<Shader>>,
    previous: Option<GafCompositionPlan>,
    params: ShaderParamNames,
}

struct SurfaceSlot {
    viewport: Gd<SubViewport>,
    content: Gd<Node2D>,
    sprites: Vec<SpriteSlot>,
    active: usize,
}

struct BoundImage {
    texture: Gd<Texture2D>,
    region: Rect2,
    pivot: Vector2,
    premultiplied: bool,
}

/// Identity of one resolved composite input. Sampling the same viewport keeps
/// the same texture object even when its contents changed, so a cached draw can
/// stay installed while an earlier pass re-renders.
#[derive(Clone, Copy, PartialEq)]
struct SurfaceImageKey {
    texture: InstanceId,
    region: Rect2,
    pivot: Vector2,
    premultiplied: bool,
}

impl SurfaceImageKey {
    fn of(image: &BoundImage) -> Self {
        Self {
            texture: image.texture.instance_id(),
            region: image.region,
            pivot: image.pivot,
            premultiplied: image.premultiplied,
        }
    }

    fn matches(&self, image: &BoundImage) -> bool {
        self.texture == image.texture.instance_id()
            && self.region == image.region
            && self.pivot == image.pivot
            && self.premultiplied == image.premultiplied
    }
}

/// A composite draw already installed on one slot. The slot owns a private
/// material after this record exists, so unchanged draws can skip the uniform
/// and property writes without losing any authored state.
#[derive(Clone)]
pub(super) struct CompositionApplied {
    draw: GafCompositionDraw,
    image: SurfaceImageKey,
    masks: Vec<SurfaceImageKey>,
    original: Option<SurfaceImageKey>,
    flash: f64,
    backdrop: Option<(Transform2D, Rect2)>,
}

impl CompositionApplied {
    /// Keep the cached flash in step with a live material update from
    /// `GafRenderer::set_hit_flash_strength`. A stale value here lets the
    /// early unchanged path pass after the slot was hidden and reused, while
    /// the GPU uniform is still the flash it had when it was hidden.
    pub(super) fn set_flash(&mut self, flash: f64) {
        self.flash = flash;
    }

    fn matches(
        &self,
        draw: &GafCompositionDraw,
        image: &BoundImage,
        masks: &[BoundImage],
        original: Option<&BoundImage>,
        flash: f64,
        backdrop: Option<(Transform2D, Rect2)>,
    ) -> bool {
        self.flash == flash
            && self.backdrop == backdrop
            && self.draw == *draw
            && self.image.matches(image)
            && self.masks.len() == masks.len()
            && self
                .masks
                .iter()
                .zip(masks)
                .all(|(key, bound)| key.matches(bound))
            && match (&self.original, original) {
                (None, None) => true,
                (Some(key), Some(bound)) => key.matches(bound),
                _ => false,
            }
    }
}

impl CompositionState {
    fn filter_shader(&mut self) -> Result<Gd<Shader>, AnimationError> {
        if self.filter_shader.is_none() {
            self.filter_shader = ResourceLoader::singleton()
                .load("res://Assets/Shaders/gaf_composite_filter.gdshader")
                .and_then(|value| value.try_cast::<Shader>().ok());
        }
        self.filter_shader
            .clone()
            .ok_or_else(|| AnimationError::state("Composite filter shader is unavailable."))
    }
    pub(super) fn clear(&mut self) {
        for pass in &mut self.passes {
            pass.viewport
                .set_update_mode(sub_viewport::UpdateMode::DISABLED);
            // Keep the allocated render target. Reopening the same composition
            // after an invalidation must not rebuild every FBO, and a retained
            // size is bounded by the authored pass count. `dispose` drops the
            // viewports with the project node at teardown.
            for slot in &mut pass.sprites {
                slot.sprite.set_visible(false);
                slot.sprite.set_texture(Gd::<Texture2D>::null_arg());
                slot.sprite
                    .set_material(Gd::<godot::classes::Material>::null_arg());
                slot.material = None;
                slot.applied_composition = None;
                slot.visible = false;
                if let Some(copy) = &mut slot.backdrop {
                    copy.set_copy_mode(back_buffer_copy::CopyMode::DISABLED);
                }
            }
            pass.active = 0;
        }
        self.previous = None;
    }

    /// Clear all composite pass state and shrink every allocated `SubViewport`
    /// back to `IDLE_SURFACE_SIZE` so large offscreen FBO VRAM is reclaimed once
    /// an asset is detached (battle exit, actor retirement, or hidden preview).
    /// Intra-animation `clear()` intentionally preserves surface sizes so
    /// frame-to-frame playback never recreates render targets; `prepare` reclaims
    /// them later only when the aggregate retained area would exceed
    /// `MAX_COMPOSITION_PIXELS`.
    pub(super) fn release_surfaces(&mut self) {
        self.clear();
        for pass in &mut self.passes {
            if pass.viewport.get_size() != IDLE_SURFACE_SIZE {
                pass.viewport.set_size(IDLE_SURFACE_SIZE);
            }
        }
    }

    pub(super) fn dispose(&mut self) {
        self.release_surfaces();
        self.passes.clear();
        self.shader = None;
        self.source_shader = None;
        self.filter_shader = None;
    }

    fn shader(&mut self, source: bool) -> Result<Gd<Shader>, AnimationError> {
        let (cache, path) = if source {
            (
                &mut self.source_shader,
                "res://Assets/Shaders/gaf_composite_source.gdshader",
            )
        } else {
            (
                &mut self.shader,
                "res://Assets/Shaders/gaf_composite.gdshader",
            )
        };
        if cache.is_none() {
            *cache = ResourceLoader::singleton()
                .load(path)
                .and_then(|value| value.try_cast::<Shader>().ok());
        }
        cache
            .clone()
            .ok_or_else(|| AnimationError::state(format!("Composite shader unavailable: {path}")))
    }

    fn ensure_pass_chain(base: &mut Gd<Node2D>) -> Result<(), AnimationError> {
        let root = match base.get_node_or_null("Composition") {
            Some(node) => node,
            None => {
                let mut created = Node::new_alloc();
                created.set_name("Composition");
                base.add_child(&created);
                created
            }
        };
        // Deeper surfaces draw first in Godot's viewport topological order.
        // Build the 8-deep Pass7 -> ... -> Pass0 chain once on first composite
        // frame so a pass may only sample an earlier pass without reparenting.
        let mut parent = root;
        for depth in (0..MAX_COMPOSITION_PASSES).rev() {
            let pass_name = format!("Pass{depth}");
            let mut viewport = match parent.get_node_or_null(&pass_name) {
                Some(node) => node.try_cast::<SubViewport>().map_err(|_| {
                    AnimationError::state(format!(
                        "Authored composite surface is invalid: {pass_name}"
                    ))
                })?,
                None => {
                    let mut created = SubViewport::new_alloc();
                    created.set_name(&pass_name);
                    created.set_disable_3d(true);
                    created.set_transparent_background(true);
                    created.set_world_2d(&World2D::new_gd());
                    created.set_size(IDLE_SURFACE_SIZE);
                    created.set_update_mode(sub_viewport::UpdateMode::DISABLED);
                    created.set_disable_input(true);
                    parent.add_child(&created);
                    created
                }
            };
            if viewport.get_node_or_null("Content").is_none() {
                let mut content = Node2D::new_alloc();
                content.set_name("Content");
                viewport.add_child(&content);
            }
            parent = viewport.upcast();
        }
        Ok(())
    }

    fn bind(
        &mut self,
        base: &mut Gd<Node2D>,
        plan: &GafCompositionPlan,
    ) -> Result<(), AnimationError> {
        if self.passes.len() < plan.passes.len() {
            Self::ensure_pass_chain(base)?;
        }
        for index in self.passes.len()..plan.passes.len() {
            let mut path = "Composition".to_string();
            for depth in (index..MAX_COMPOSITION_PASSES).rev() {
                path.push_str(&format!("/Pass{depth}"));
            }
            let viewport = base
                .get_node_or_null(&path)
                .and_then(|node| node.try_cast::<SubViewport>().ok())
                .ok_or_else(|| {
                    AnimationError::state(format!("Authored composite surface is absent: {path}"))
                })?;
            let content = viewport
                .get_node_or_null("Content")
                .and_then(|node| node.try_cast::<Node2D>().ok())
                .ok_or_else(|| AnimationError::state("Authored composite content is absent."))?;
            self.passes.push(SurfaceSlot {
                viewport,
                content,
                sprites: Vec::new(),
                active: 0,
            });
        }
        for (pass, selected) in self.passes.iter_mut().zip(&plan.passes) {
            if selected.draws.len() > MAX_COMPOSITION_DRAWS_PER_PASS {
                return Err(AnimationError::argument(
                    "Composite surface sprite capacity exceeded.",
                ));
            }
            for index in pass.sprites.len()..selected.draws.len() {
                let backdrop_name = format!("Backdrop{index}");
                let backdrop = match pass.content.get_node_or_null(&backdrop_name) {
                    Some(node) => node.try_cast::<BackBufferCopy>().map_err(|_| {
                        AnimationError::state("Authored composite backdrop is absent.")
                    })?,
                    None => {
                        let mut created = BackBufferCopy::new_alloc();
                        created.set_name(&backdrop_name);
                        created.set_copy_mode(back_buffer_copy::CopyMode::DISABLED);
                        pass.content.add_child(&created);
                        created
                    }
                };
                let sprite_name = format!("Sprite{index}");
                let sprite = match pass.content.get_node_or_null(&sprite_name) {
                    Some(node) => node.try_cast::<Sprite2D>().map_err(|_| {
                        AnimationError::state("Authored composite sprite is absent.")
                    })?,
                    None => {
                        let mut created = Sprite2D::new_alloc();
                        created.set_name(&sprite_name);
                        created.set_visible(false);
                        created.set_centered(false);
                        created.set_region_enabled(true);
                        created.set_region_filter_clip_enabled(true);
                        pass.content.add_child(&created);
                        created
                    }
                };
                pass.sprites.push(SpriteSlot {
                    sprite,
                    material: None,
                    plain: false,
                    applied: None,
                    applied_composition: None,
                    flash: None,
                    visible: false,
                    source_blend: None,
                    backdrop: Some(backdrop),
                });
            }
        }
        Ok(())
    }

    fn image(
        &self,
        selected: GafCompositionImage,
        model: &GafModel,
        textures: &BTreeMap<u32, Gd<Texture2D>>,
        plan: &GafCompositionPlan,
    ) -> Result<BoundImage, AnimationError> {
        match selected {
            GafCompositionImage::Element(id) => {
                let element = model
                    .elements()
                    .get(&id)
                    .ok_or_else(|| AnimationError::argument("Composite element is absent."))?;
                let texture = textures
                    .get(&element.atlas)
                    .cloned()
                    .ok_or_else(|| AnimationError::argument("Composite atlas is absent."))?;
                Ok(BoundImage {
                    texture,
                    region: Rect2::new(
                        Vector2::new(element.origin.x, element.origin.y),
                        Vector2::new(element.size.x, element.size.y),
                    ),
                    pivot: Vector2::new(element.pivot.x, element.pivot.y),
                    premultiplied: false,
                })
            }
            GafCompositionImage::Surface(index) => {
                let pass = self
                    .passes
                    .get(index)
                    .ok_or_else(|| AnimationError::state("Composite surface slot is absent."))?;
                let resolution = plan
                    .passes
                    .get(index)
                    .ok_or_else(|| {
                        AnimationError::argument("Composite surface descriptor is absent.")
                    })?
                    .resolution;
                let texture = pass
                    .viewport
                    .get_texture()
                    .ok_or_else(|| AnimationError::state("Composite surface texture is absent."))?
                    .upcast();
                Ok(BoundImage {
                    texture,
                    region: Rect2::new(
                        Vector2::ZERO,
                        Vector2::new(resolution.width() as f32, resolution.height() as f32),
                    ),
                    pivot: Vector2::ZERO,
                    premultiplied: true,
                })
            }
        }
    }

    /// Choose the retained size of every tracked surface for this frame. Small
    /// changes reuse the current bucket; when the aggregate would exceed the
    /// shared composition budget, unused surfaces are reclaimed first and the
    /// active passes fall back to this frame's exact requirement. Counting every
    /// tracked target prevents independent width/height high-water marks from
    /// multiplying into a cross-product larger than the documented budget.
    fn surface_targets(&self, plan: &GafCompositionPlan) -> Vec<Vector2i> {
        let bucket = |value: i32| value.saturating_add(63) / 64 * 64;
        let mut grow = Vec::with_capacity(self.passes.len());
        let mut bucketed = Vec::with_capacity(self.passes.len());
        let mut required_targets = Vec::with_capacity(self.passes.len());
        for (index, pass) in self.passes.iter().enumerate() {
            let current = pass.viewport.get_size();
            if let Some(selected) = plan.passes.get(index) {
                let required = Vector2i::new(
                    (selected.resolution.width() as i32).max(2),
                    (selected.resolution.height() as i32).max(2),
                );
                let coarse = Vector2i::new(bucket(required.x), bucket(required.y));
                required_targets.push(required);
                bucketed.push(coarse);
                grow.push(Vector2i::new(
                    current.x.max(coarse.x),
                    current.y.max(coarse.y),
                ));
            } else {
                required_targets.push(current);
                bucketed.push(current);
                grow.push(current);
            }
        }
        let total_pixels = |sizes: &[Vector2i]| -> u64 {
            sizes.iter().fold(0_u64, |total, size| {
                total.saturating_add(
                    u64::try_from(size.x.max(0))
                        .unwrap_or(0)
                        .saturating_mul(u64::try_from(size.y.max(0)).unwrap_or(0)),
                )
            })
        };
        let retain_pixel_ceiling = crate::media::device_tier::composition_surface_retain_pixels(
            crate::media::device_tier::current_device_tier(),
        );
        if total_pixels(&grow) <= retain_pixel_ceiling {
            return grow;
        }
        // Reclaim surfaces this plan no longer uses, then retry with the coarse
        // bucket before rounding down to the exact requirement.
        let mut reclaimed = bucketed;
        for target in reclaimed.iter_mut().skip(plan.passes.len()) {
            *target = IDLE_SURFACE_SIZE;
        }
        if total_pixels(&reclaimed) <= retain_pixel_ceiling {
            return reclaimed;
        }
        let mut exact = required_targets;
        for target in exact.iter_mut().skip(plan.passes.len()) {
            *target = IDLE_SURFACE_SIZE;
        }
        exact
    }

    fn prepare(
        &mut self,
        base: &mut Gd<Node2D>,
        model: &GafModel,
        textures: &BTreeMap<u32, Gd<Texture2D>>,
        plan: &GafCompositionPlan,
    ) -> Result<f32, AnimationError> {
        self.bind(base, plan)?;
        let normal_shader = self.shader(false)?;
        let source_shader = self.shader(true)?;
        let previous = self.previous.take();
        let targets = self.surface_targets(plan);
        let resized: Vec<bool> = self
            .passes
            .iter()
            .zip(&targets)
            .map(|(pass, target)| pass.viewport.get_size() != *target)
            .collect();
        for (pass, target) in self.passes.iter_mut().zip(&targets) {
            if pass.viewport.get_size() != *target {
                pass.viewport.set_size(*target);
            }
        }
        let filter_shader = if plan
            .passes
            .iter()
            .any(|pass| pass.draws.iter().any(|draw| draw.filter.is_some()))
        {
            Some(self.filter_shader()?)
        } else {
            None
        };
        let mut changed = Vec::with_capacity(plan.passes.len());
        let mut copied_pixels = 0.0_f32;
        for (index, selected) in plan.passes.iter().enumerate() {
            let dependency_changed = selected.draws.iter().any(|draw| {
                let dirty = |image: GafCompositionImage| match image {
                    GafCompositionImage::Element(_) => false,
                    GafCompositionImage::Surface(index) => {
                        changed.get(index).copied().unwrap_or(true)
                    }
                };
                dirty(draw.image)
                    || draw.masks.iter().any(|mask| dirty(mask.image))
                    || match draw.filter {
                        Some(GafCompositionFilter::Shadow { original, .. }) => {
                            dirty(GafCompositionImage::Surface(original))
                        }
                        _ => false,
                    }
            });
            let dirty = dependency_changed
                || resized.get(index).copied().unwrap_or(false)
                || previous.as_ref().and_then(|old| old.passes.get(index)) != Some(selected);
            changed.push(dirty);
            if !dirty {
                continue;
            }
            let mut prepared = Vec::with_capacity(selected.draws.len());
            for draw in &selected.draws {
                let image = self.image(draw.image, model, textures, plan)?;
                let masks = draw
                    .masks
                    .iter()
                    .map(|mask| self.image(mask.image, model, textures, plan))
                    .collect::<Result<Vec<_>, _>>()?;
                let original = match draw.filter {
                    Some(GafCompositionFilter::Shadow { original, .. }) => Some(self.image(
                        GafCompositionImage::Surface(original),
                        model,
                        textures,
                        plan,
                    )?),
                    _ => None,
                };
                prepared.push((image, masks, original));
            }
            let pass = self
                .passes
                .get_mut(index)
                .ok_or_else(|| AnimationError::state("Composite pass is absent."))?;
            let density = selected.resolution.pixels_per_unit();
            pass.content.set_scale(Vector2::new(density, density));
            pass.content.set_position(Vector2::new(
                -selected.rect.x * density,
                -selected.rect.y * density,
            ));
            hide_surplus(&mut pass.sprites, pass.active, selected.draws.len());
            let mut copies = 0;
            for ((slot, draw), (image, masks, original)) in
                pass.sprites.iter_mut().zip(&selected.draws).zip(prepared)
            {
                let rect = draw_rect(draw, &image);
                let local_rect = Rect2::new(
                    (rect.position - Vector2::new(selected.rect.x, selected.rect.y)) * density,
                    rect.size * density,
                );
                if draw.blend.is_some() {
                    copies += 1;
                    if let Some(clipped) = local_rect.intersect(Rect2::new(
                        Vector2::ZERO,
                        Vector2::new(
                            selected.resolution.width() as f32,
                            selected.resolution.height() as f32,
                        ),
                    )) {
                        copied_pixels +=
                            clipped.size.x.max(0.0).ceil() * clipped.size.y.max(0.0).ceil();
                    }
                    if copied_pixels > MAX_BACKDROP_PIXELS {
                        return Err(AnimationError::argument(
                            "Composite pass backdrop-copy pixel budget exceeded.",
                        ));
                    }
                }
                if copies > MAX_BACKDROP_COPIES {
                    return Err(AnimationError::argument(
                        "Composite pass backdrop-copy count exceeded.",
                    ));
                }
                apply(
                    slot,
                    draw,
                    &image,
                    &masks,
                    &normal_shader,
                    &source_shader,
                    filter_shader.as_ref(),
                    original.as_ref(),
                    0.0,
                    Some((Transform2D::IDENTITY, local_rect)),
                    &self.params,
                )?;
            }
            pass.active = selected.draws.len();
            // The authored viewport chain renders all dependencies first.
            pass.viewport
                .set_update_mode(sub_viewport::UpdateMode::ONCE);
        }
        for pass in self.passes.iter_mut().skip(plan.passes.len()) {
            pass.viewport
                .set_update_mode(sub_viewport::UpdateMode::DISABLED);
            hide_surplus(&mut pass.sprites, pass.active, 0);
            pass.active = 0;
        }
        Ok(copied_pixels)
    }
}

impl RocoEdgeGafRenderer {
    pub(super) fn submit_composition(
        &mut self,
        frame: &GafRenderFrame,
        root: &rocoedge_gaf::GafDisplayNode,
    ) -> Result<(), AnimationError> {
        let canvas = self.base().get_global_transform_with_canvas();
        let a = canvas.basis_xform(Vector2::RIGHT);
        let b = canvas.basis_xform(Vector2::DOWN);
        let model_to_viewport = Mat3x2::new(a.x, a.y, b.x, b.y, 0.0, 0.0);
        let plan = if crate::media::device_tier::is_low_ram(
            crate::media::device_tier::current_device_tier(),
        ) {
            GafCompositionPlan::build_for_transform_clamped_density(
                &frame.model,
                root,
                model_to_viewport,
                1.0,
            )
        } else {
            GafCompositionPlan::build_for_transform(&frame.model, root, model_to_viewport)
        }
        .map_err(|error| AnimationError::argument(format!("GAF composition: {error}")))?;
        let prefix = plan
            .output
            .iter()
            .position(|draw| draw.blend.is_some())
            .unwrap_or(plan.output.len());
        let suffix = plan.output.len() - prefix;
        self.bind_sprite_slots(prefix)?;
        self.bind_composite_slots(suffix)?;
        let (model, textures) = {
            let binding = self.binding.ready()?;
            for texture in binding.textures.values() {
                if !texture.is_instance_valid() {
                    return Err(AnimationError::argument(
                        "GAF atlas is no longer available.",
                    ));
                }
            }
            (Rc::clone(&binding.model), Rc::clone(&binding.textures))
        };
        let mut base = self.base().clone();
        let pass_copy_pixels = self
            .composition
            .prepare(&mut base, &model, &textures, &plan)?;
        let normal_shader = self.composition.shader(false)?;
        let source_shader = self.composition.shader(true)?;
        let mut prepared = Vec::with_capacity(plan.output.len());
        let mut copies = 0;
        let mut pixels = pass_copy_pixels;
        let viewport_rect = self.base().get_viewport_rect();
        for draw in &plan.output {
            let image = self
                .composition
                .image(draw.image, &model, &textures, &plan)?;
            let masks = draw
                .masks
                .iter()
                .map(|mask| self.composition.image(mask.image, &model, &textures, &plan))
                .collect::<Result<Vec<_>, _>>()?;
            let screen = canvas * draw_rect(draw, &image);
            if draw.blend.is_some() {
                copies += 1;
                if let Some(rect) = screen.intersect(viewport_rect) {
                    pixels += rect.size.x.max(0.0).ceil() * rect.size.y.max(0.0).ceil();
                }
                if copies > MAX_BACKDROP_COPIES || pixels > MAX_BACKDROP_PIXELS {
                    return Err(AnimationError::argument(
                        "Composite output backdrop-copy budget exceeded.",
                    ));
                }
            }
            prepared.push((image, masks, screen));
        }
        self.using_composition = true;
        hide_surplus(&mut self.pool, self.active_sprites, prefix);
        hide_surplus(&mut self.composite_pool, self.active_composites, suffix);
        self.active_sprites = prefix;
        self.active_composites = suffix;
        self.pending_receipt = None;
        self.drawing_frame = None;
        let copy_transform = self.base().get_canvas_transform().affine_inverse();
        for (index, (draw, (image, masks, rect))) in plan.output.iter().zip(prepared).enumerate() {
            let slot = if index < prefix {
                self.pool.get_mut(index)
            } else {
                self.composite_pool.get_mut(index - prefix)
            }
            .ok_or_else(|| AnimationError::state("Composite output sprite slot is absent."))?;
            apply(
                slot,
                draw,
                &image,
                &masks,
                &normal_shader,
                &source_shader,
                None,
                None,
                self.hit_flash_strength,
                Some((copy_transform, rect)),
                &self.params,
            )?;
        }
        let output_count = plan.output.len();
        self.composition.previous = Some(plan);
        self.using_composition = true;
        self.accepted = Some(frame.stamp);
        self.last_draw_count = Some(output_count);
        self.drawing_frame = Some(frame.clone());
        self.pending_receipt = Some(frame.stamp);
        Ok(())
    }
}

fn hide_surplus(slots: &mut [SpriteSlot], active: usize, retained: usize) {
    for slot in slots.iter_mut().take(active).skip(retained) {
        slot.sprite.set_visible(false);
        slot.visible = false;
        if let Some(copy) = &mut slot.backdrop {
            copy.set_copy_mode(back_buffer_copy::CopyMode::DISABLED);
        }
    }
}

fn draw_rect(draw: &GafCompositionDraw, image: &BoundImage) -> Rect2 {
    to_transform(draw.transform)
        * draw
            .bounds
            .map_or(Rect2::new(-image.pivot, image.region.size), |rect| {
                Rect2::new(
                    Vector2::new(rect.x, rect.y),
                    Vector2::new(rect.width as f32, rect.height as f32),
                )
            })
}

#[allow(clippy::too_many_arguments)]
fn apply(
    slot: &mut SpriteSlot,
    draw: &GafCompositionDraw,
    image: &BoundImage,
    masks: &[BoundImage],
    normal: &Gd<Shader>,
    source: &Gd<Shader>,
    filter_shader: Option<&Gd<Shader>>,
    original: Option<&BoundImage>,
    flash: f64,
    backdrop: Option<(Transform2D, Rect2)>,
    params: &ShaderParamNames,
) -> Result<(), AnimationError> {
    let unchanged = !slot.plain
        && slot
            .applied_composition
            .as_ref()
            .is_some_and(|applied| applied.matches(draw, image, masks, original, flash, backdrop));
    if unchanged {
        // `hide_surplus` may have hidden this slot, and it always disables an
        // owned backdrop. The installed material, texture and uniforms remain
        // valid, so only those two presentation facts need restoring.
        if !slot.visible {
            slot.sprite.set_visible(true);
            slot.visible = true;
        }
        if draw.blend.is_some() {
            if let (Some((transform, rect)), Some(copy)) = (backdrop, &mut slot.backdrop) {
                copy.set_global_transform(transform);
                copy.set_rect(rect);
                copy.set_copy_mode(back_buffer_copy::CopyMode::RECT);
            }
        }
        return Ok(());
    }
    // Fast path: when only the sprite transform (and/or backdrop rect) changed
    // and there are no masks (whose relative shader matrix depends on draw.transform),
    // keep the installed private material, texture, and all shader uniforms intact.
    let transform_only = !slot.plain
        && draw.masks.is_empty()
        && slot.material.is_some()
        && slot.applied_composition.as_ref().is_some_and(|applied| {
            applied.flash == flash
                && applied.draw.image == draw.image
                && applied.draw.color == draw.color
                && applied.draw.color_matrix == draw.color_matrix
                && applied.draw.masks.is_empty()
                && applied.draw.blend == draw.blend
                && applied.draw.filter == draw.filter
                && applied.draw.bounds == draw.bounds
                && applied.image.matches(image)
                && match (&applied.original, original) {
                    (None, None) => true,
                    (Some(key), Some(bound)) => key.matches(bound),
                    _ => false,
                }
        });
    if transform_only {
        if let Some(copy) = &mut slot.backdrop {
            if let Some((transform, rect)) = backdrop.filter(|_| draw.blend.is_some()) {
                copy.set_global_transform(transform);
                copy.set_rect(rect);
                copy.set_copy_mode(back_buffer_copy::CopyMode::RECT);
            } else {
                copy.set_copy_mode(back_buffer_copy::CopyMode::DISABLED);
            }
        }
        slot.sprite.set_transform(to_transform(draw.transform));
        if !slot.visible {
            slot.sprite.set_visible(true);
            slot.visible = true;
        }
        if let Some(applied) = slot.applied_composition.as_mut() {
            applied.draw.transform = draw.transform;
            applied.backdrop = backdrop;
        }
        return Ok(());
    }
    // A flat draw may have shared the renderer's immutable plain material.
    // Composite draws carry their own shader and uniforms, so never mutate a
    // material this slot does not exclusively own.
    let mut material = if slot.plain {
        ShaderMaterial::new_gd()
    } else {
        slot.material.clone().unwrap_or_else(ShaderMaterial::new_gd)
    };
    let shader = if draw.filter.is_some() {
        filter_shader.ok_or_else(|| AnimationError::state("Filter shader is absent."))?
    } else if draw.blend.is_some() {
        source
    } else {
        normal
    };
    material.set_shader(shader);
    if let Some(filter) = &draw.filter {
        material.set_shader_parameter(&params.input_size, &Variant::from(image.region.size));
        match filter {
            GafCompositionFilter::Blur { width, horizontal } => {
                material.set_shader_parameter(&params.filter_kind, &Variant::from(1));
                material.set_shader_parameter(&params.blur_width, &Variant::from(*width));
                material.set_shader_parameter(
                    &params.blur_direction,
                    &Variant::from(if *horizontal {
                        Vector2::RIGHT
                    } else {
                        Vector2::DOWN
                    }),
                );
                material.set_shader_parameter(&params.original_image, &Variant::nil());
            }
            GafCompositionFilter::Shadow {
                original_offset,
                displacement,
                color,
                strength,
                inner,
                knockout,
                ..
            } => {
                let original = original
                    .ok_or_else(|| AnimationError::state("Shadow's original image is absent."))?;
                material.set_shader_parameter(&params.filter_kind, &Variant::from(2));
                material.set_shader_parameter(
                    &params.original_image,
                    &Variant::from(original.texture.clone()),
                );
                material.set_shader_parameter(
                    &params.original_size,
                    &Variant::from(original.region.size),
                );
                material.set_shader_parameter(
                    &params.original_offset,
                    &Variant::from(Vector2::new(original_offset.x, original_offset.y)),
                );
                material.set_shader_parameter(
                    &params.displacement,
                    &Variant::from(Vector2::new(displacement.x, displacement.y)),
                );
                material.set_shader_parameter(&params.glow_color, &Variant::from(vector4(*color)));
                material.set_shader_parameter(&params.glow_strength, &Variant::from(*strength));
                material.set_shader_parameter(&params.inner, &Variant::from(*inner));
                material.set_shader_parameter(&params.knockout, &Variant::from(*knockout));
            }
        }
    } else {
        material.set_shader_parameter(&params.original_image, &Variant::nil());
    }
    material.set_shader_parameter(
        &params.input_premultiplied,
        &Variant::from(image.premultiplied),
    );
    material.set_shader_parameter(&params.tint_mult, &Variant::from(vector4(draw.color.mult)));
    material.set_shader_parameter(
        &params.tint_offset,
        &Variant::from(vector4(draw.color.offset)),
    );
    material.set_shader_parameter(&params.hit_flash_strength, &Variant::from(flash));
    let matrix = draw.color_matrix.unwrap_or([
        1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0,
        0.0, 0.0,
    ]);
    for (row_name, row) in params.row.iter().zip(matrix.chunks_exact(4).take(4)) {
        let values: [f32; 4] = row
            .try_into()
            .map_err(|_| AnimationError::state("Invalid matrix row."))?;
        material.set_shader_parameter(row_name, &Variant::from(Vector4::from_array(values)));
    }
    let offset = matrix
        .get(16..20)
        .ok_or_else(|| AnimationError::state("Invalid matrix offset."))?;
    let values: [f32; 4] = offset
        .try_into()
        .map_err(|_| AnimationError::state("Invalid matrix offset."))?;
    material.set_shader_parameter(
        &params.matrix_offset,
        &Variant::from(Vector4::from_array(values) / 255.0),
    );
    material.set_shader_parameter(&params.mask_count, &Variant::from(draw.masks.len() as i32));
    for (index, (mask, bound)) in draw.masks.iter().zip(masks).enumerate() {
        let inverse = mask
            .transform
            .invert()
            .filter(|value| value.is_finite())
            .ok_or_else(|| AnimationError::argument("Invalid composite mask transform."))?;
        let relative = draw.transform * inverse;
        if let Some(mask_names) = params.masks.get(index) {
            material
                .set_shader_parameter(&mask_names.texture, &Variant::from(bound.texture.clone()));
            material.set_shader_parameter(
                &mask_names.x,
                &Variant::from(Vector3::new(relative.m11, relative.m21, relative.m31)),
            );
            material.set_shader_parameter(
                &mask_names.y,
                &Variant::from(Vector3::new(relative.m12, relative.m22, relative.m32)),
            );
            material.set_shader_parameter(
                &mask_names.rect,
                &Variant::from(Vector4::new(
                    bound.region.position.x,
                    bound.region.position.y,
                    bound.region.size.x,
                    bound.region.size.y,
                )),
            );
            material.set_shader_parameter(&mask_names.pivot, &Variant::from(bound.pivot));
            material.set_shader_parameter(
                &mask_names.clip,
                &Variant::from(mask.coverage == rocoedge_gaf::composition::GafMaskCoverage::Clip),
            );
        }
    }
    for mask_names in params.masks.iter().skip(draw.masks.len()) {
        material.set_shader_parameter(&mask_names.texture, &Variant::nil());
    }
    material.set_shader_parameter(
        &params.source_mode,
        &Variant::from(match draw.blend {
            Some(GafSourceBlendMode::Add) => 1,
            Some(GafSourceBlendMode::Lighten) => 2,
            Some(GafSourceBlendMode::HardLight) => 3,
            Some(GafSourceBlendMode::Multiply) => 4,
            Some(GafSourceBlendMode::Screen) => 5,
            Some(GafSourceBlendMode::Overlay) => 6,
            None => 0,
        }),
    );
    if let Some(copy) = &mut slot.backdrop {
        if let Some((transform, rect)) = backdrop.filter(|_| draw.blend.is_some()) {
            copy.set_global_transform(transform);
            copy.set_rect(rect);
            copy.set_copy_mode(back_buffer_copy::CopyMode::RECT);
        } else {
            copy.set_copy_mode(back_buffer_copy::CopyMode::DISABLED);
        }
    }
    slot.sprite.set_texture(&image.texture);
    if let Some(bounds) = draw.bounds {
        let offset = Vector2::new(bounds.x, bounds.y);
        slot.sprite.set_region_rect(Rect2::new(
            image.region.position + image.pivot + offset,
            Vector2::new(bounds.width as f32, bounds.height as f32),
        ));
        slot.sprite.set_offset(offset);
    } else {
        slot.sprite.set_region_rect(image.region);
        slot.sprite.set_offset(-image.pivot);
    }
    slot.sprite.set_transform(to_transform(draw.transform));
    slot.sprite.set_material(&material);
    slot.sprite.set_visible(true);
    slot.material = Some(material);
    slot.visible = true;
    slot.applied = None;
    slot.plain = false;
    slot.applied_composition = Some(CompositionApplied {
        draw: draw.clone(),
        image: SurfaceImageKey::of(image),
        masks: masks.iter().map(SurfaceImageKey::of).collect(),
        original: original.map(SurfaceImageKey::of),
        flash,
        backdrop,
    });
    slot.flash = Some(flash);
    Ok(())
}
