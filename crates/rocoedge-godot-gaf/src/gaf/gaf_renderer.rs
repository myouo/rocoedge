//! GDExtension 渲染节点：把 GAF 绘制列表落到 Godot 的精灵与材质上，并回报绘制相位。
//!
//! `Scripts/Rendering/Godot/GafRenderer.cs`（187 行）的 1:1 移植。精灵池、图集区域、
//! shader 参数、2048 条绘制上限、路径唯一性、atlas 包围盒校验、场景槽位排序、
//! `FramePostDraw` 回执，一条不少。
//!
//! # 为什么这条回调链不会撞上 gdext 的绑定
//!
//! gdext 的 `&mut` 绑定是**按对象**的：同一个对象被绑两次会 panic，不同对象各绑各的。
//! 这条链上有两个对象，正好错开：
//!
//! - 驱动方 `RocoEdgeGafPlayer` 的 `_process` 持有**自己**的绑定，在里面推进播放；
//!   帧回调顺着 [`RenderConnection`] 落到渲染器上，此时渲染器**没有被绑定**，
//!   所以 [`RenderTarget::submit`] 可以安全地 `bind_mut`。
//! - 渲染器的 `on_frame_post_draw` 持有**自己**的绑定，里面派发绘制回执。回执最终会
//!   走到 `acknowledge_draw`，而它**不会重入提交**——下一帧要等下一次 `Advance`。
//!   所以这条回边不会绕回渲染器。这条推理依赖播放控制器的行为，改那边时回来看这里。
//!
//! [`RenderConnection`]: rocoedge_gaf::RenderConnection

use std::collections::{BTreeMap, HashSet};
use std::rc::Rc;

use godot::classes::{
    back_buffer_copy, BackBufferCopy, INode2D, Node2D, RenderingServer, ResourceLoader, Shader,
    ShaderMaterial, Sprite2D, Texture2D,
};
use godot::obj::{NewGd, Singleton};
use godot::prelude::*;

use rocoedge_gaf::{
    AnimationDrawReceipt, AnimationError, AnimationFrameStamp, AnimationInvalidation, Event,
    EventId, GafDrawItem, GafElement, GafFilter, GafFilterKind, GafModel, GafObjectKind,
    GafRenderFrame, GafSourceBlendMode, Mat3x2, RenderTarget,
};

mod composition;

/// shader 的 `res://` 路径。
const SHADER_PATH: &str = "res://Assets/Shaders/gaf.gdshader";

/// C# 的 `ColorMatrixNames`：颜色矩阵的 20 个分量名，顺序即校验顺序。
const COLOR_MATRIX_NAMES: [&str; 20] = [
    "rr", "gr", "br", "ar", "rg", "gg", "bg", "ag", "rb", "gb", "bb", "ab", "ra", "ga", "ba", "aa",
    "r", "g", "b", "a",
];

/// 一帧最多画多少个精灵。
const MAX_DRAWS: usize = rocoedge_gaf::renderability::MAX_FLAT_DRAWS;
/// 绘制路径的长度上限。
const MAX_PATH_LENGTH: usize = rocoedge_gaf::renderability::MAX_FLAT_PATH_LENGTH;
/// 一个绘制项最多挂几层遮罩——shader 里只声明了 `mask0..mask3`。
const MAX_MASKS: usize = rocoedge_gaf::renderability::MAX_FLAT_MASKS;
const MAX_COMPOSITE_SUFFIX: usize = rocoedge_gaf::renderability::MAX_COMPOSITE_SUFFIX;
const MAX_BACKDROP_COPIES: usize = rocoedge_gaf::renderability::MAX_BACKDROP_COPIES;
/// Sum of clipped screen-space copy rectangles per submitted source frame.
const MAX_BACKDROP_PIXELS: f32 = 4.0 * 1024.0 * 1024.0;

#[derive(Clone)]
pub(super) struct MaskParamNames {
    pub(super) texture: StringName,
    pub(super) x: StringName,
    pub(super) y: StringName,
    pub(super) rect: StringName,
    pub(super) pivot: StringName,
    pub(super) clip: StringName,
}

impl MaskParamNames {
    fn new(index: usize) -> Self {
        Self {
            texture: StringName::from(format!("mask{index}").as_str()),
            x: StringName::from(format!("mask_x{index}").as_str()),
            y: StringName::from(format!("mask_y{index}").as_str()),
            rect: StringName::from(format!("mask_rect{index}").as_str()),
            pivot: StringName::from(format!("mask_pivot{index}").as_str()),
            clip: StringName::from(format!("mask_clip{index}").as_str()),
        }
    }
}

#[derive(Clone)]
pub(super) struct ShaderParamNames {
    pub(super) tint_mult: StringName,
    pub(super) tint_offset: StringName,
    pub(super) hit_flash_strength: StringName,
    pub(super) mask_count: StringName,
    pub(super) row: [StringName; 4],
    pub(super) matrix_offset: StringName,
    pub(super) masks: [MaskParamNames; MAX_MASKS],
    pub(super) input_size: StringName,
    pub(super) input_premultiplied: StringName,
    pub(super) filter_kind: StringName,
    pub(super) blur_width: StringName,
    pub(super) blur_direction: StringName,
    pub(super) original_image: StringName,
    pub(super) original_size: StringName,
    pub(super) original_offset: StringName,
    pub(super) displacement: StringName,
    pub(super) glow_color: StringName,
    pub(super) glow_strength: StringName,
    pub(super) inner: StringName,
    pub(super) knockout: StringName,
    pub(super) source_mode: StringName,
}

impl Default for ShaderParamNames {
    fn default() -> Self {
        Self {
            tint_mult: StringName::from("tint_mult"),
            tint_offset: StringName::from("tint_offset"),
            hit_flash_strength: StringName::from("hit_flash_strength"),
            mask_count: StringName::from("mask_count"),
            row: [
                StringName::from("row0"),
                StringName::from("row1"),
                StringName::from("row2"),
                StringName::from("row3"),
            ],
            matrix_offset: StringName::from("matrix_offset"),
            masks: std::array::from_fn(MaskParamNames::new),
            input_size: StringName::from("input_size"),
            input_premultiplied: StringName::from("input_premultiplied"),
            filter_kind: StringName::from("filter_kind"),
            blur_width: StringName::from("blur_width"),
            blur_direction: StringName::from("blur_direction"),
            original_image: StringName::from("original_image"),
            original_size: StringName::from("original_size"),
            original_offset: StringName::from("original_offset"),
            displacement: StringName::from("displacement"),
            glow_color: StringName::from("glow_color"),
            glow_strength: StringName::from("glow_strength"),
            inner: StringName::from("inner"),
            knockout: StringName::from("knockout"),
            source_mode: StringName::from("source_mode"),
        }
    }
}

/// GAF 渲染节点。
///
/// Managed dynamic renderer infrastructure: sprite, backdrop and composition
/// viewport slots are allocated on demand within strict per-frame budgets
/// (`MAX_DRAWS`, `MAX_COMPOSITE_SUFFIX`, `MAX_COMPOSITION_PASSES`) instead of
/// pre-authoring 4,100+ idle nodes in every `GafRenderer.tscn`.
#[derive(GodotClass)]
#[class(base=Node2D)]
pub struct RocoEdgeGafRenderer {
    #[base]
    base: Base<Node2D>,

    #[export]
    compositing_enabled: bool,

    binding: RendererBinding,

    /// Dynamically pooled sprites in draw order. Materials are asset resources, not nodes.
    pool: Vec<SpriteSlot>,
    active_sprites: usize,
    composite_pool: Vec<SpriteSlot>,
    active_composites: usize,
    source_shaders: Option<SourceShaders>,
    composition: composition::CompositionState,
    using_composition: bool,
    plain_material: Option<Gd<ShaderMaterial>>,
    plain_material_flash: Option<f64>,
    hit_flash_strength: f64,
    params: ShaderParamNames,

    /// 已提交、等回执的帧凭据。
    pending_receipt: Option<AnimationFrameStamp>,
    /// At most two bounded Rc draw lists: current submission and last real draw.
    /// A failed partial submission cannot replace the latter recovery pose.
    drawing_frame: Option<GafRenderFrame>,
    presented_frame: Option<GafRenderFrame>,

    /// 最近一次被接受帧的凭据，用于丢过期帧。
    accepted: Option<AnimationFrameStamp>,

    /// The diagnostic surface only needs the count, not another full draw list.
    last_draw_count: Option<usize>,

    /// 绘制回执。对应 C# 的 `event Action<AnimationDrawReceipt> FrameDrawn`。
    drawn: Event<AnimationDrawReceipt>,
}

struct SpriteSlot {
    sprite: Gd<Sprite2D>,
    material: Option<Gd<ShaderMaterial>>,
    plain: bool,
    applied: Option<GafDrawItem>,
    /// Last composite draw and its resolved inputs. Only composition owns this;
    /// a flat submission clears it because it replaces the slot material.
    applied_composition: Option<composition::CompositionApplied>,
    flash: Option<f64>,
    visible: bool,
    source_blend: Option<GafSourceBlendMode>,
    backdrop: Option<Gd<BackBufferCopy>>,
}

/// Flat source-composite shaders. HardLight goes through the composition shader
/// because it requires the full display group; the other modes read the
/// backdrop directly in draw order.
struct SourceShaders {
    add: Gd<Shader>,
    lighten: Gd<Shader>,
    multiply: Gd<Shader>,
    screen: Gd<Shader>,
    overlay: Gd<Shader>,
}

enum RendererBinding {
    Empty,
    Ready(BoundRenderer),
}

struct BoundRenderer {
    model: Rc<GafModel>,
    textures: Rc<BTreeMap<u32, Gd<Texture2D>>>,
    shader: Gd<Shader>,
}

impl RendererBinding {
    fn ready(&self) -> Result<&BoundRenderer, AnimationError> {
        match self {
            Self::Ready(binding) => Ok(binding),
            Self::Empty => Err(AnimationError::state("GAF renderer is not initialized.")),
        }
    }
}

impl RocoEdgeGafRenderer {
    /// 载入 GAF shader。
    fn load_shader() -> Result<Gd<Shader>, AnimationError> {
        ResourceLoader::singleton()
            .load(SHADER_PATH)
            .and_then(|resource| resource.try_cast::<Shader>().ok())
            .ok_or_else(|| AnimationError::argument("GAF shader is unavailable."))
    }

    /// 绑定资产与贴图。对应 C# 的 `Initialize`。
    pub fn initialize(
        &mut self,
        model: Rc<GafModel>,
        textures: BTreeMap<u32, Gd<Texture2D>>,
    ) -> Result<(), AnimationError> {
        if matches!(self.binding, RendererBinding::Ready(_)) {
            return Err(AnimationError::state(
                "GAF renderer is already initialized.",
            ));
        }
        // 先全量校验：宁可初始化失败，也不要在某一帧画到一半才发现图集缺了。
        for element in model.elements().values() {
            validate_element(element, &textures)?;
        }
        // Unused text metadata does not constrain the selected linkage. Actual
        // text draws are checked with their path when a frame is submitted.
        let shader = Self::load_shader()?;
        self.binding = RendererBinding::Ready(BoundRenderer {
            model,
            textures: Rc::new(textures),
            shader,
        });
        Ok(())
    }

    /// Allocate or bind only the sprite slots needed by a submitted frame,
    /// capped at `MAX_DRAWS`. Preserves exact `Sprite{index}` draw order ahead
    /// of any source-composite suffix nodes.
    fn bind_sprite_slots(&mut self, required: usize) -> Result<(), AnimationError> {
        if required > MAX_DRAWS {
            return Err(AnimationError::state(
                "Scene-authored GAF sprite capacity exceeded.",
            ));
        }
        self.pool.reserve(required.saturating_sub(self.pool.len()));
        for index in self.pool.len()..required {
            let path = format!("Sprite{index}");
            let sprite = match self.base().get_node_or_null(&path) {
                Some(node) => node.try_cast::<Sprite2D>().map_err(|node| {
                    AnimationError::state(format!(
                        "Scene-authored GAF slot {path} has class {}; expected Sprite2D.",
                        node.get_class()
                    ))
                })?,
                None => {
                    let mut created = Sprite2D::new_alloc();
                    created.set_name(&path);
                    created.set_visible(false);
                    created.set_centered(false);
                    created.set_region_enabled(true);
                    created.set_region_filter_clip_enabled(true);
                    self.base_mut().add_child(&created);
                    if let Ok(target) = i32::try_from(index) {
                        if self.base().get_child_count() > target + 1 {
                            self.base_mut().move_child(&created, target);
                        }
                    }
                    created
                }
            };
            self.pool.push(SpriteSlot {
                sprite,
                material: None,
                plain: false,
                applied: None,
                applied_composition: None,
                flash: None,
                visible: false,
                source_blend: None,
                backdrop: None,
            });
        }
        Ok(())
    }

    fn bind_composite_slots(&mut self, required: usize) -> Result<(), AnimationError> {
        if required > MAX_COMPOSITE_SUFFIX {
            return Err(AnimationError::argument(
                "Source-composite suffix exceeds its 32-draw budget.",
            ));
        }
        if required > 0 && !self.compositing_enabled {
            let has_authored = self.base().get_node_or_null("Composite0").is_some();
            if !has_authored {
                return Err(AnimationError::state(
                    "Source compositing requires the authored compositing renderer scene.",
                ));
            }
        }
        if required > 0 && self.source_shaders.is_none() {
            let load = |path: &str| {
                ResourceLoader::singleton()
                    .load(path)
                    .and_then(|resource| resource.try_cast::<Shader>().ok())
                    .ok_or_else(|| {
                        AnimationError::argument(format!(
                            "Source-composite shader unavailable: {path}"
                        ))
                    })
            };
            self.source_shaders = Some(SourceShaders {
                add: load("res://Assets/Shaders/gaf_add.gdshader")?,
                lighten: load("res://Assets/Shaders/gaf_lighten.gdshader")?,
                multiply: load("res://Assets/Shaders/gaf_multiply.gdshader")?,
                screen: load("res://Assets/Shaders/gaf_screen.gdshader")?,
                overlay: load("res://Assets/Shaders/gaf_overlay.gdshader")?,
            });
        }
        for index in self.composite_pool.len()..required {
            let backdrop_name = format!("Backdrop{index}");
            let backdrop = match self.base().get_node_or_null(&backdrop_name) {
                Some(node) => node.try_cast::<BackBufferCopy>().map_err(|_| {
                    AnimationError::state("Authored source-composite backdrop slot is absent.")
                })?,
                None => {
                    let mut created = BackBufferCopy::new_alloc();
                    created.set_name(&backdrop_name);
                    created.set_copy_mode(back_buffer_copy::CopyMode::DISABLED);
                    self.base_mut().add_child(&created);
                    created
                }
            };
            let composite_name = format!("Composite{index}");
            let sprite = match self.base().get_node_or_null(&composite_name) {
                Some(node) => node.try_cast::<Sprite2D>().map_err(|_| {
                    AnimationError::state(
                        "Source compositing requires the authored compositing renderer scene.",
                    )
                })?,
                None => {
                    let mut created = Sprite2D::new_alloc();
                    created.set_name(&composite_name);
                    created.set_visible(false);
                    created.set_centered(false);
                    created.set_region_enabled(true);
                    created.set_region_filter_clip_enabled(true);
                    self.base_mut().add_child(&created);
                    created
                }
            };
            self.composite_pool.push(SpriteSlot {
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
        Ok(())
    }

    /// 应用一帧。对应 C# 的 `Submit`。
    ///
    /// 同一次播放里序号不前进的帧会被静默丢掉——这是绘制回执驱动的播放能收敛的前提。
    pub fn submit_frame(&mut self, frame: &GafRenderFrame) -> Result<(), AnimationError> {
        if !self.base().is_instance_valid() {
            return Err(AnimationError::disposed("GAF renderer is gone."));
        }
        let (model, textures, shader) = {
            let binding = self.binding.ready()?;
            (
                Rc::clone(&binding.model),
                Rc::clone(&binding.textures),
                binding.shader.clone(),
            )
        };
        if !Rc::ptr_eq(&frame.model, &model) {
            return Err(AnimationError::argument("Renderer model mismatch."));
        }
        if let Some(accepted) = self.accepted {
            if frame.stamp.player != accepted.player {
                return Err(AnimationError::argument(
                    "Renderer playback owner mismatch.",
                ));
            }
            if frame.stamp.playback < accepted.playback
                || (frame.stamp.playback == accepted.playback
                    && frame.stamp.revision <= accepted.revision)
            {
                return Ok(());
            }
        }

        if let rocoedge_gaf::GafDisplayContent::Composite(root) = frame.content.as_ref() {
            // Composition owns viewports, back-buffer copies and its own slot
            // material. A renderer that was not authored for it must refuse the
            // frame instead of entering the composition state anyway.
            if !self.compositing_enabled {
                return Err(AnimationError::argument(
                    "Composite GAF frames require compositing to be enabled.",
                ));
            }
            return self.submit_composition(frame, root);
        }
        if self.using_composition {
            self.composition.clear();
            self.invalidate_material_cache();
            self.using_composition = false;
        }
        let draws = frame
            .content
            .flat_draws()
            .ok_or_else(|| AnimationError::argument("Expected flat GAF content."))?;
        let prefix = self.validate_frame(frame)?;
        let suffix = draws.len() - prefix;
        let source_copies = if suffix == 0 {
            BTreeMap::new()
        } else {
            self.source_copy_plan(frame)?
        };
        self.bind_sprite_slots(prefix)?;
        self.bind_composite_slots(suffix)?;

        self.accepted = Some(frame.stamp);
        self.last_draw_count = Some(draws.len());
        self.pending_receipt = None;
        self.drawing_frame = None;

        for slot in self.pool.iter_mut().take(self.active_sprites).skip(prefix) {
            slot.sprite.set_visible(false);
            slot.visible = false;
        }
        for slot in self
            .composite_pool
            .iter_mut()
            .take(self.active_composites)
            .skip(suffix)
        {
            slot.sprite.set_visible(false);
            slot.visible = false;
            if let Some(backdrop) = &mut slot.backdrop {
                backdrop.set_copy_mode(back_buffer_copy::CopyMode::DISABLED);
            }
        }
        self.active_sprites = prefix;
        self.active_composites = suffix;
        // Godot's culler computes screen_rect, but both GLES and RD read the
        // raw CopyBackBuffer.rect. Give the copy an identity canvas transform
        // and viewport coordinates, including translated/scaled players.
        let copy_transform = if suffix > 0 {
            self.base().get_canvas_transform().affine_inverse()
        } else {
            Transform2D::IDENTITY
        };
        let plain_needs_shader = self.hit_flash_strength > 0.0;
        let mut plain_material_flash_synced =
            self.plain_material_flash == Some(self.hit_flash_strength);

        // The scene's child order is the draw order; no tree mutation is necessary.
        for (order, draw) in draws.iter().enumerate() {
            let Some(element) = model.elements().get(&draw.object.reference) else {
                return Err(AnimationError::argument("Invalid GAF draw item."));
            };

            let blend = source_blend(draw);
            let is_plain = blend.is_none()
                && draw.masks.is_empty()
                && draw.filters.is_empty()
                && draw.color == rocoedge_gaf::GafColor::IDENTITY;
            if is_plain && plain_needs_shader {
                if self.plain_material.is_none() {
                    let mut material = ShaderMaterial::new_gd();
                    material.set_shader(&shader);
                    material.set_shader_parameter(
                        &self.params.hit_flash_strength,
                        &Variant::from(self.hit_flash_strength),
                    );
                    self.plain_material = Some(material);
                    self.plain_material_flash = Some(self.hit_flash_strength);
                    plain_material_flash_synced = true;
                } else if !plain_material_flash_synced {
                    if let Some(plain_mat) = self.plain_material.as_mut() {
                        plain_mat.set_shader_parameter(
                            &self.params.hit_flash_strength,
                            &Variant::from(self.hit_flash_strength),
                        );
                    }
                    self.plain_material_flash = Some(self.hit_flash_strength);
                    plain_material_flash_synced = true;
                }
            }
            let slot = if order < prefix {
                self.pool.get_mut(order)
            } else {
                self.composite_pool.get_mut(order - prefix)
            };
            let Some(slot) = slot else {
                return Err(AnimationError::state(
                    "Scene-authored GAF sprite capacity exceeded.",
                ));
            };
            let SpriteSlot {
                sprite,
                material: slot_material,
                plain,
                applied,
                applied_composition,
                flash,
                visible,
                source_blend: previous_blend,
                backdrop,
            } = slot;
            // A flat draw owns the slot's material again; a cached composite
            // draw cannot be replayed against it.
            *applied_composition = None;
            let want_material = !is_plain || plain_needs_shader;
            let needs_material_swap =
                *plain != is_plain || slot_material.is_some() != want_material;
            let blend_changed = *previous_blend != blend;
            if needs_material_swap || (blend_changed && !is_plain) {
                let selected_shader = match blend {
                    None => &shader,
                    Some(mode) => {
                        let shaders = self
                            .source_shaders
                            .as_ref()
                            .ok_or_else(|| AnimationError::state("Source shaders are absent."))?;
                        match mode {
                            GafSourceBlendMode::Add => &shaders.add,
                            GafSourceBlendMode::Lighten => &shaders.lighten,
                            GafSourceBlendMode::Multiply => &shaders.multiply,
                            GafSourceBlendMode::Screen => &shaders.screen,
                            GafSourceBlendMode::Overlay => &shaders.overlay,
                            GafSourceBlendMode::HardLight => {
                                return Err(AnimationError::argument(
                                    "HardLight requires a composite display plan.",
                                ))
                            }
                        }
                    }
                };
                if needs_material_swap {
                    if !want_material {
                        // Plain non-flashing GAF draws are an identity texture blit;
                        // clearing the custom material lets Godot batch them through
                        // its default 2D canvas pipeline across renderers.
                        sprite.set_material(Gd::<godot::classes::Material>::null_arg());
                        *slot_material = None;
                    } else {
                        let material = if is_plain {
                            self.plain_material.clone().ok_or_else(|| {
                                AnimationError::state("GAF plain material is unavailable.")
                            })?
                        } else {
                            let mut material = ShaderMaterial::new_gd();
                            material.set_shader(selected_shader);
                            material
                        };
                        sprite.set_material(&material);
                        *slot_material = Some(material);
                    }
                    *applied = None;
                    *flash = None;
                    *plain = is_plain;
                } else if let Some(material) = slot_material.as_mut() {
                    material.set_shader(selected_shader);
                }
            }
            if blend_changed {
                *applied = None;
                *flash = None;
                *previous_blend = blend;
            }
            let previous = applied.as_ref();

            if let Some(backdrop) = backdrop {
                if let Some(rect) = source_copies.get(&order) {
                    backdrop.set_global_transform(copy_transform);
                    backdrop.set_rect(*rect);
                    backdrop.set_copy_mode(back_buffer_copy::CopyMode::RECT);
                } else {
                    backdrop.set_copy_mode(back_buffer_copy::CopyMode::DISABLED);
                }
            }

            if !*visible {
                sprite.set_visible(true);
                *visible = true;
            }
            let element_changed =
                previous.is_none_or(|old| old.object.reference != draw.object.reference);
            let transform_changed =
                element_changed || previous.is_none_or(|old| old.transform != draw.transform);
            if element_changed {
                let texture = textures
                    .get(&element.atlas)
                    .ok_or_else(|| AnimationError::argument("GAF atlas is no longer available."))?;
                sprite.set_z_index(0);
                sprite.set_texture(texture);
                sprite.set_region_rect(Rect2::new(
                    Vector2::new(element.origin.x, element.origin.y),
                    Vector2::new(element.size.x, element.size.y),
                ));
                sprite.set_offset(Vector2::new(-element.pivot.x, -element.pivot.y));
            }
            if transform_changed {
                sprite.set_transform(to_transform(
                    Mat3x2::from_scale_uniform(1.0 / element.scale) * draw.transform,
                ));
            }
            let mut filters_changed = false;
            let mut masks_changed = false;
            if is_plain {
                *flash = Some(self.hit_flash_strength);
            } else {
                let Some(material) = slot_material.as_mut() else {
                    return Err(AnimationError::state("GAF sprite material is unavailable."));
                };
                if previous.is_none_or(|old| old.color != draw.color) {
                    material.set_shader_parameter(
                        &self.params.tint_mult,
                        &Variant::from(vector4(draw.color.mult)),
                    );
                    material.set_shader_parameter(
                        &self.params.tint_offset,
                        &Variant::from(vector4(draw.color.offset)),
                    );
                }
                if *flash != Some(self.hit_flash_strength) {
                    material.set_shader_parameter(
                        &self.params.hit_flash_strength,
                        &Variant::from(self.hit_flash_strength),
                    );
                    *flash = Some(self.hit_flash_strength);
                }
                filters_changed = previous.is_none_or(|old| old.filters != draw.filters);
                if filters_changed {
                    apply_filter(material, &draw.filters, &self.params)?;
                }
                if previous.is_none_or(|old| old.masks.len() != draw.masks.len()) {
                    material.set_shader_parameter(
                        &self.params.mask_count,
                        &Variant::from(i32::try_from(draw.masks.len()).unwrap_or(i32::MAX)),
                    );
                }
                masks_changed = previous.is_none_or(|old| old.masks != draw.masks);
                if transform_changed || masks_changed {
                    for (index, mask) in draw.masks.iter().enumerate() {
                        let mask_element = &mask.element;
                        let inverse = mask
                            .transform
                            .invert()
                            .ok_or_else(|| AnimationError::argument("Invalid GAF mask item."))?;
                        // 遮罩变换要换算到**这个精灵**的局部空间：先把两边的元素缩放各自
                        // 摘掉，剩下纯世界变换的复合，再取逆。C# 是同一个式子。
                        let relative = Mat3x2::from_scale_uniform(1.0 / element.scale)
                            * draw.transform
                            * inverse
                            * Mat3x2::from_scale_uniform(mask_element.scale);
                        if !relative.is_finite() {
                            return Err(AnimationError::argument(
                                "Invalid derived GAF mask transform.",
                            ));
                        }
                        let mask_texture =
                            textures.get(&mask_element.atlas).cloned().ok_or_else(|| {
                                AnimationError::argument("GAF atlas is no longer available.")
                            })?;
                        if let Some(mask_names) = self.params.masks.get(index) {
                            material.set_shader_parameter(
                                &mask_names.texture,
                                &Variant::from(mask_texture),
                            );
                            material.set_shader_parameter(
                                &mask_names.x,
                                &Variant::from(Vector3::new(
                                    relative.m11,
                                    relative.m21,
                                    relative.m31,
                                )),
                            );
                            material.set_shader_parameter(
                                &mask_names.y,
                                &Variant::from(Vector3::new(
                                    relative.m12,
                                    relative.m22,
                                    relative.m32,
                                )),
                            );
                            material.set_shader_parameter(
                                &mask_names.rect,
                                &Variant::from(Vector4::new(
                                    mask_element.origin.x,
                                    mask_element.origin.y,
                                    mask_element.size.x,
                                    mask_element.size.y,
                                )),
                            );
                            material.set_shader_parameter(
                                &mask_names.pivot,
                                &Variant::from(Vector2::new(
                                    mask_element.pivot.x,
                                    mask_element.pivot.y,
                                )),
                            );
                        }
                    }
                }
            }
            match applied {
                Some(old) => {
                    old.object = draw.object;
                    old.transform = draw.transform;
                    old.color = draw.color;
                    if filters_changed {
                        old.filters.clone_from(&draw.filters);
                    }
                    if masks_changed {
                        old.masks.clone_from(&draw.masks);
                    }
                }
                None => *applied = Some(draw.clone()),
            }
        }

        self.pending_receipt = Some(frame.stamp);
        self.drawing_frame = Some(frame.clone());
        Ok(())
    }

    /// A recovery may freeze only an intact drawing that really reached the renderer.
    pub(crate) fn has_presented_drawing(&self) -> bool {
        self.drawing_frame
            .as_ref()
            .zip(self.presented_frame.as_ref())
            .is_some_and(|(drawing, presented)| drawing.stamp == presented.stamp)
    }

    /// Reapply a previously drawn pose without redelivering any authored cue.
    /// The caller still waits for the recovered stage's own frame_post_draw.
    pub(crate) fn restore_presented_drawing(&mut self) -> Result<bool, AnimationError> {
        if self.has_presented_drawing() {
            return Ok(true);
        }
        let Some(frame) = self.presented_frame.clone() else {
            return Ok(false);
        };
        match frame.content.as_ref() {
            rocoedge_gaf::GafDisplayContent::Flat(_) => {
                self.validate_frame(&frame)?;
            }
            // Composite submission validates with the current viewport density.
            rocoedge_gaf::GafDisplayContent::Composite(_) => {}
        }
        self.accepted = None;
        if let Err(error) = self.submit_frame(&frame) {
            self.clear();
            return Err(error);
        }
        self.pending_receipt = None;
        Ok(true)
    }

    /// 画面作废。对应 C# 的 `Invalidate`。
    pub fn invalidate_frame(&mut self, invalidation: &AnimationInvalidation) {
        let token = invalidation.token;
        if let Some(accepted) = self.accepted {
            if token.player != accepted.player {
                // C# 这里抛 `InvalidDataException`。作废是**声明式**的收尾动作，调用方
                // 多半正在拆场景，抛出去只会变成二次 panic；所以记一条警告再照常作废。
                // 这是本节唯一一处不照搬 C# 的地方。
                godot_warn!("rocoedge: renderer invalidation owner mismatch");
                return;
            }
            if token.sequence < accepted.playback {
                return;
            }
        }
        self.accepted = Some(AnimationFrameStamp {
            playback: token.sequence,
            revision: i64::MAX,
            player: token.player,
        });
        self.pending_receipt = None;
        if invalidation.clear_drawing {
            self.clear();
        }
    }

    /// 清掉待确认帧并藏起所有精灵。对应 C# 的 `Clear`。
    pub fn clear(&mut self) {
        self.composition.clear();
        self.clear_sprites();
    }

    fn clear_sprites(&mut self) {
        self.pending_receipt = None;
        self.drawing_frame = None;
        for slot in self
            .pool
            .iter_mut()
            .take(self.active_sprites)
            .chain(self.composite_pool.iter_mut().take(self.active_composites))
        {
            slot.sprite.set_visible(false);
            slot.visible = false;
            if let Some(backdrop) = &mut slot.backdrop {
                backdrop.set_copy_mode(back_buffer_copy::CopyMode::DISABLED);
            }
        }
        self.active_sprites = 0;
        self.active_composites = 0;
    }

    pub fn trim_idle_surfaces(&mut self) {
        if !self.using_composition || !self.base().is_visible_in_tree() {
            self.composition.release_surfaces();
        }
    }

    pub fn reset_asset(&mut self) {
        self.set_hit_flash_strength(0.0);
        self.composition.release_surfaces();
        self.clear_sprites();
        self.accepted = None;
        self.presented_frame = None;
        self.last_draw_count = None;
        self.binding = RendererBinding::Empty;
        if self.using_composition {
            self.invalidate_material_cache();
            self.using_composition = false;
        }
        if let Some(plain_mat) = self.plain_material.as_mut() {
            plain_mat.set_shader_parameter(&self.params.mask_count, &Variant::from(0));
            for mask_names in &self.params.masks {
                plain_mat.set_shader_parameter(&mask_names.texture, &Variant::nil());
            }
        }
        let mut plain_material_cleared = true;
        for slot in self.pool.iter_mut().chain(&mut self.composite_pool) {
            let SpriteSlot {
                sprite,
                material,
                plain,
                applied,
                applied_composition,
                flash,
                ..
            } = slot;
            *applied = None;
            *applied_composition = None;
            *flash = None;
            // Only drawn slots own textures. Plain non-flashing slots clear their
            // custom material (`material == None`), so release their texture too.
            if material.is_some() || *plain {
                sprite.set_texture(Gd::<Texture2D>::null_arg());
            }
            // The reusable material also owns mask atlases even when mask_count is
            // zero or the sprite is hidden.
            if let Some(material) = material {
                if *plain {
                    // Every plain slot shares one material. Clear it once
                    // instead of rewriting the same parameters per slot.
                    if plain_material_cleared {
                        continue;
                    }
                    plain_material_cleared = true;
                }
                material.set_shader_parameter(&self.params.mask_count, &Variant::from(0));
                for mask_names in &self.params.masks {
                    material.set_shader_parameter(&mask_names.texture, &Variant::nil());
                }
            }
        }
    }

    /// 订阅绘制回执。
    pub fn on_frame_drawn(&self, handler: Rc<dyn Fn(&AnimationDrawReceipt)>) -> EventId {
        self.drawn.subscribe(handler)
    }

    /// Project the scene-owned animation value into the existing sprite
    /// materials. The shader retains each sprite's alpha and clipping masks.
    pub(crate) fn set_hit_flash_strength(&mut self, strength: f64) {
        if !strength.is_finite() {
            godot_warn!("rocoedge: rejected non-finite hit flash strength");
            return;
        }
        self.hit_flash_strength = strength.clamp(0.0, 1.0);
        let plain_needs_shader = self.hit_flash_strength > 0.0;
        if plain_needs_shader && self.plain_material.is_none() {
            if let Ok(binding) = self.binding.ready() {
                let mut material = ShaderMaterial::new_gd();
                material.set_shader(&binding.shader);
                self.plain_material = Some(material);
                self.plain_material_flash = None;
            }
        }
        if self.plain_material_flash != Some(self.hit_flash_strength) {
            if let Some(plain_mat) = self.plain_material.as_mut() {
                plain_mat.set_shader_parameter(
                    &self.params.hit_flash_strength,
                    &Variant::from(self.hit_flash_strength),
                );
                self.plain_material_flash = Some(self.hit_flash_strength);
            }
        }
        for slot in self
            .pool
            .iter_mut()
            .take(self.active_sprites)
            .chain(self.composite_pool.iter_mut().take(self.active_composites))
        {
            if slot.plain {
                if plain_needs_shader {
                    if slot.material.is_none() {
                        if let Some(plain_mat) = self.plain_material.as_ref() {
                            slot.sprite.set_material(plain_mat);
                            slot.material = Some(plain_mat.clone());
                        }
                    }
                } else if slot.material.is_some() {
                    slot.sprite
                        .set_material(Gd::<godot::classes::Material>::null_arg());
                    slot.material = None;
                }
                slot.flash = Some(self.hit_flash_strength);
                continue;
            }
            if slot.flash == Some(self.hit_flash_strength) {
                continue;
            }
            let Some(material) = &mut slot.material else {
                continue;
            };
            slot.flash = Some(self.hit_flash_strength);
            material.set_shader_parameter(
                &self.params.hit_flash_strength,
                &Variant::from(self.hit_flash_strength),
            );
            if let Some(applied) = slot.applied_composition.as_mut() {
                applied.set_flash(self.hit_flash_strength);
            }
        }
    }

    /// 退订绘制回执。
    pub fn off_frame_drawn(&self, id: EventId) {
        self.drawn.unsubscribe(id);
    }

    /// Only submitted slots contribute. Preview fitting must not traverse all
    /// 2048 authored nodes for each of its twelve measurement frames.
    pub(crate) fn content_bounds(&self) -> Rect2 {
        let mut bounds: Option<Rect2> = None;
        let parent = self.base().get_transform();
        for slot in self
            .pool
            .iter()
            .take(self.active_sprites)
            .chain(self.composite_pool.iter().take(self.active_composites))
        {
            if !slot.visible {
                continue;
            }
            let rect = (parent * slot.sprite.get_transform()) * slot.sprite.get_rect();
            bounds = Some(bounds.map_or(rect, |previous| previous.merge(rect)));
        }
        bounds.unwrap_or_default()
    }

    /// One viewport-space backdrop per source sprite or verified nonoverlapping
    /// sprite group. Only members of the latter may reuse the same copy.
    /// Empty normal plans allocate no tree entries or engine resources.
    fn source_copy_plan(
        &self,
        frame: &GafRenderFrame,
    ) -> Result<BTreeMap<usize, Rect2>, AnimationError> {
        let model = &self.binding.ready()?.model;
        let mut plan = BTreeMap::new();
        let mut index = 0;
        let mut copied_pixels = 0.0_f32;
        while let Some(draw) = frame
            .content
            .flat_draws()
            .and_then(|draws| draws.get(index))
        {
            let Some(mode) = source_blend(draw) else {
                index += 1;
                continue;
            };
            let parent = source_blend_group(draw);
            let start = index;
            let element = model
                .elements()
                .get(&draw.object.reference)
                .ok_or_else(|| AnimationError::argument("Source-composite element is absent."))?;
            let mut rect = source_copy_rect(element, draw)?;
            index += 1;
            while let Some(next) = frame
                .content
                .flat_draws()
                .and_then(|draws| draws.get(index))
                .filter(|next| {
                    source_blend(next) == Some(mode) && source_blend_group(next) == parent
                })
            {
                let element = model
                    .elements()
                    .get(&next.object.reference)
                    .ok_or_else(|| {
                        AnimationError::argument("Source-composite element is absent.")
                    })?;
                rect = rect.merge(source_copy_rect(element, next)?);
                index += 1;
            }
            let screen = self.base().get_global_transform_with_canvas() * rect;
            if !screen.position.is_finite() || !screen.size.is_finite() {
                return Err(AnimationError::argument(
                    "Nonfinite source-composite screen rectangle.",
                ));
            }
            if let Some(clipped) = screen.intersect(self.base().get_viewport_rect()) {
                copied_pixels += clipped.size.x.max(0.0).ceil() * clipped.size.y.max(0.0).ceil();
            }
            if plan.len() >= MAX_BACKDROP_COPIES || copied_pixels > MAX_BACKDROP_PIXELS {
                return Err(AnimationError::argument(
                    "Source-composite backdrop-copy count/pixel budget exceeded.",
                ));
            }
            plan.insert(start, screen);
        }
        Ok(plan)
    }

    /// 一帧的静态校验。对应 C# 的 `ValidateFrame`。
    fn validate_frame(&self, frame: &GafRenderFrame) -> Result<usize, AnimationError> {
        let binding = self.binding.ready()?;
        let model = &binding.model;
        let textures = &binding.textures;
        let draws = frame
            .content
            .flat_draws()
            .ok_or_else(|| AnimationError::argument("Expected flat GAF content."))?;
        if draws.len() > MAX_DRAWS {
            return Err(AnimationError::argument(
                "GAF draw list exceeds rendering budget.",
            ));
        }
        // Validate bound atlas textures once per frame instead of repeating
        // Godot `is_instance_valid()` FFI calls for every sprite and mask.
        for texture in textures.values() {
            if !texture.is_instance_valid() {
                return Err(AnimationError::argument(
                    "GAF atlas is no longer available.",
                ));
            }
        }
        let mut paths: HashSet<&str> = HashSet::with_capacity(draws.len());
        let mut prefix = draws.len();
        for (order, draw) in draws.iter().enumerate() {
            if draw.object.kind != GafObjectKind::Sprite {
                return Err(AnimationError::argument(format!(
                    "Unsupported GAF draw kind {:?} at {} (reference {}).",
                    draw.object.kind, draw.path, draw.object.reference
                )));
            }
            if draw.path.is_empty()
                || draw.path.len() > MAX_PATH_LENGTH
                || !paths.insert(draw.path.as_str())
                || draw.masks.len() > MAX_MASKS
                || !draw.transform.is_finite()
                || !draw.color.mult.is_finite()
                || !draw.color.offset.is_finite()
            {
                return Err(AnimationError::argument("Invalid GAF draw item."));
            }
            let Some(element) = model.elements().get(&draw.object.reference) else {
                return Err(AnimationError::argument("Invalid GAF draw item."));
            };
            if !textures.contains_key(&element.atlas) {
                return Err(AnimationError::argument(
                    "GAF atlas is no longer available.",
                ));
            }
            let matrix = draw
                .filters
                .iter()
                .find(|filter| !matches!(filter.kind, GafFilterKind::SourceBlend(_)))
                .filter(|filter| filter.kind == GafFilterKind::ColorMatrix);
            if let Some(filter) = matrix {
                validate_color_matrix(filter)?;
            }
            let source_filters = draw
                .filters
                .iter()
                .filter(|filter| matches!(filter.kind, GafFilterKind::SourceBlend(_)))
                .count();
            if source_filters > 0 {
                prefix = prefix.min(order);
            }
            if source_filters > 1 {
                return Err(AnimationError::argument(
                    "Nested source-composite groups require precomposition.",
                ));
            }
            if matches!(source_blend(draw), Some(GafSourceBlendMode::HardLight)) {
                return Err(AnimationError::argument(
                    "HardLight requires a composite display plan.",
                ));
            }
            for mask in draw.masks.iter() {
                if !mask.transform.is_finite() {
                    return Err(AnimationError::argument("Invalid GAF mask item."));
                }
                let Some(inverse) = mask.transform.invert().filter(|inv| inv.is_finite()) else {
                    return Err(AnimationError::argument("Invalid GAF mask item."));
                };
                // 遮罩元素必须**逐字段等于**资产里那一个，不能只是 ID 对得上：
                // 遮罩是按变换摆到世界里的，几何对不上就会把精灵裁成另一块。
                let Some(expected) = model.elements().get(&mask.element.id) else {
                    return Err(AnimationError::argument("Invalid GAF mask item."));
                };
                if expected != &mask.element {
                    return Err(AnimationError::argument("Invalid GAF mask item."));
                }
                if !textures.contains_key(&mask.element.atlas) {
                    return Err(AnimationError::argument(
                        "GAF atlas is no longer available.",
                    ));
                }
                let relative = Mat3x2::from_scale_uniform(1.0 / element.scale)
                    * draw.transform
                    * inverse
                    * Mat3x2::from_scale_uniform(mask.element.scale);
                if !relative.is_finite() {
                    return Err(AnimationError::argument(
                        "Invalid derived GAF mask transform.",
                    ));
                }
            }
        }
        Ok(prefix)
    }

    fn invalidate_material_cache(&mut self) {
        for slot in self.pool.iter_mut().chain(&mut self.composite_pool) {
            // The authored sprite also retains its material and atlas. Clear
            // those engine references before dropping the Rust cache entry,
            // including slots that the next flat frame will leave hidden.
            slot.sprite
                .set_material(Gd::<godot::classes::Material>::null_arg());
            slot.sprite.set_texture(Gd::<Texture2D>::null_arg());
            slot.material = None;
            slot.applied = None;
            slot.applied_composition = None;
            slot.flash = None;
            slot.source_blend = None;
            slot.plain = false;
        }
    }
}

/// 渲染器节点在 [`RenderTarget`] 这一侧的包装。
///
/// 不把 trait 直接实现在 `Gd<RocoEdgeGafRenderer>` 上是因为孤儿规则：`Gd` 与
/// `GafRenderFrame` 都是外来的，`Gd<本 crate 类型>` 里本 crate 的类型被盖在类型参数
/// 底下，不算"局部类型在前"。包一层本地类型是合法的写法，代价只有一次引用计数克隆。
pub struct GafRendererTarget(Gd<RocoEdgeGafRenderer>);

impl GafRendererTarget {
    /// 包住一个渲染器节点。
    pub fn new(node: Gd<RocoEdgeGafRenderer>) -> Self {
        Self(node)
    }
}

impl RenderTarget<GafRenderFrame> for GafRendererTarget {
    fn on_frame_drawn(&self, handler: Rc<dyn Fn(&AnimationDrawReceipt)>) -> EventId {
        self.0.bind().on_frame_drawn(handler)
    }

    fn off_frame_drawn(&self, id: EventId) {
        // 拆订阅多半发生在收尾路径上，节点可能已经先走一步；对已释放的对象
        // `bind()` 会 panic，所以这里必须先问一句。
        if self.0.is_instance_valid() {
            self.0.bind().off_frame_drawn(id);
        }
    }

    fn submit(&self, frame: &GafRenderFrame) -> Result<(), AnimationError> {
        // 节点已经被释放（场景拆了、`queue_free` 过了）就不能再绑：gdext 会在已失效
        // 的实例上 panic。C# 用 `ObjectDisposedException.ThrowIf` 挡住同一件事。
        if !self.0.is_instance_valid() {
            return Err(AnimationError::disposed("GAF renderer is gone."));
        }
        self.0.clone().bind_mut().submit_frame(frame)
    }

    fn invalidate(&self, invalidation: &AnimationInvalidation) {
        if !self.0.is_instance_valid() {
            return;
        }
        self.0.clone().bind_mut().invalidate_frame(invalidation);
    }
}

/// 初始化时的逐元素校验。对应 C# 的静态 `ValidateElement`。
fn validate_element(
    element: &GafElement,
    textures: &BTreeMap<u32, Gd<Texture2D>>,
) -> Result<(), AnimationError> {
    let unavailable = || AnimationError::argument("Missing atlas or unsupported element geometry.");
    let Some(texture) = textures.get(&element.atlas) else {
        godot_warn!(
            "RocoEdgeGafRenderer: rejected GAF element {} because atlas {} is missing (available atlases={}).",
            element.id,
            element.atlas,
            textures.len()
        );
        return Err(unavailable());
    };
    if !texture.is_instance_valid()
        || !element.scale.is_finite()
        || element.scale <= 0.0
        || !(1.0 / element.scale).is_finite()
        || element.scale9.is_some()
        || !element.origin.x.is_finite()
        || !element.origin.y.is_finite()
        || !element.size.x.is_finite()
        || !element.size.y.is_finite()
        || !element.pivot.x.is_finite()
        || !element.pivot.y.is_finite()
        || element.size.x <= 0.0
        || element.size.y <= 0.0
    {
        godot_warn!(
            "RocoEdgeGafRenderer: rejected GAF element {} (atlas={}) due to invalid texture or element geometry (valid={}, origin=({},{}), size=({},{}), pivot=({},{}), scale={}, scale9={}).",
            element.id,
            element.atlas,
            texture.is_instance_valid(),
            element.origin.x,
            element.origin.y,
            element.size.x,
            element.size.y,
            element.pivot.x,
            element.pivot.y,
            element.scale,
            element.scale9.is_some()
        );
        return Err(unavailable());
    }
    // scale9 之外的元素，图集里必须真的有这块矩形。
    let tex_size = texture.get_size();
    let bounds = Rect2::new(Vector2::ZERO, tex_size);
    let region = Rect2::new(
        Vector2::new(element.origin.x, element.origin.y),
        Vector2::new(element.size.x, element.size.y),
    );
    if !bounds.encloses(region) {
        godot_warn!(
            "RocoEdgeGafRenderer: rejected GAF element {} (atlas={}) because region origin=({:.6},{:.6}) size=({:.6},{:.6}) end=({:.6},{:.6}) exceeds texture ({}x{}).",
            element.id,
            element.atlas,
            element.origin.x,
            element.origin.y,
            element.size.x,
            element.size.y,
            element.origin.x + element.size.x,
            element.origin.y + element.size.y,
            tex_size.x,
            tex_size.y
        );
        return Err(unavailable());
    }
    Ok(())
}

/// Preserve H5 GAFSpriteRender.ts's first-filter-only ColorMatrix policy.
/// Applying later matrices or adding Flash filters would change H5 behavior.
fn source_blend(draw: &GafDrawItem) -> Option<GafSourceBlendMode> {
    draw.filters.iter().find_map(|filter| match filter.kind {
        GafFilterKind::SourceBlend(blend) => Some(blend.mode),
        _ => None,
    })
}

fn source_blend_group(draw: &GafDrawItem) -> Option<&str> {
    draw.filters.iter().find_map(|filter| match filter.kind {
        GafFilterKind::SourceBlend(blend) => match blend.scope {
            rocoedge_gaf::GafSourceBlendScope::Sprite => Some(draw.path.as_str()),
            rocoedge_gaf::GafSourceBlendScope::SpriteGroup
            | rocoedge_gaf::GafSourceBlendScope::IsolatedGroup => {
                draw.path.rsplit_once('/').map(|(parent, _)| parent)
            }
        },
        _ => None,
    })
}


fn source_copy_rect(element: &GafElement, draw: &GafDrawItem) -> Result<Rect2, AnimationError> {
    let local = Rect2::new(
        Vector2::new(-element.pivot.x, -element.pivot.y),
        Vector2::new(element.size.x, element.size.y),
    );
    let rect = (to_transform(Mat3x2::from_scale_uniform(1.0 / element.scale) * draw.transform)
        * local)
        .grow(2.0);
    if !rect.position.is_finite() || !rect.size.is_finite() {
        return Err(AnimationError::argument(
            "Nonfinite source-composite copy rectangle.",
        ));
    }
    Ok(rect)
}

fn apply_filter(
    material: &mut Gd<ShaderMaterial>,
    filters: &[GafFilter],
    params: &ShaderParamNames,
) -> Result<(), AnimationError> {
    let matrix = filters
        .iter()
        .find(|filter| !matches!(filter.kind, GafFilterKind::SourceBlend(_)))
        .filter(|filter| filter.kind == GafFilterKind::ColorMatrix);
    match matrix {
        Some(filter) => {
            let [rr, gr, br, ar, rg, gg, bg, ag, rb, gb, bb, ab, ra, ga, ba, aa, r, g, b, a] =
                if let Some(parsed) = filter.color_matrix() {
                    parsed
                } else {
                    let component = |name: &str| color_matrix_component(&filter.parameters, name);
                    [
                        component("rr")?,
                        component("gr")?,
                        component("br")?,
                        component("ar")?,
                        component("rg")?,
                        component("gg")?,
                        component("bg")?,
                        component("ag")?,
                        component("rb")?,
                        component("gb")?,
                        component("bb")?,
                        component("ab")?,
                        component("ra")?,
                        component("ga")?,
                        component("ba")?,
                        component("aa")?,
                        component("r")?,
                        component("g")?,
                        component("b")?,
                        component("a")?,
                    ]
                };
            material
                .set_shader_parameter(&params.row[0], &Variant::from(Vector4::new(rr, gr, br, ar)));
            material
                .set_shader_parameter(&params.row[1], &Variant::from(Vector4::new(rg, gg, bg, ag)));
            material
                .set_shader_parameter(&params.row[2], &Variant::from(Vector4::new(rb, gb, bb, ab)));
            material
                .set_shader_parameter(&params.row[3], &Variant::from(Vector4::new(ra, ga, ba, aa)));
            material.set_shader_parameter(
                &params.matrix_offset,
                &Variant::from(Vector4::new(r / 255.0, g / 255.0, b / 255.0, a / 255.0)),
            );
        }
        None => {
            material.set_shader_parameter(
                &params.row[0],
                &Variant::from(Vector4::new(1.0, 0.0, 0.0, 0.0)),
            );
            material.set_shader_parameter(
                &params.row[1],
                &Variant::from(Vector4::new(0.0, 1.0, 0.0, 0.0)),
            );
            material.set_shader_parameter(
                &params.row[2],
                &Variant::from(Vector4::new(0.0, 0.0, 1.0, 0.0)),
            );
            material.set_shader_parameter(
                &params.row[3],
                &Variant::from(Vector4::new(0.0, 0.0, 0.0, 1.0)),
            );
            material.set_shader_parameter(&params.matrix_offset, &Variant::from(Vector4::ZERO));
        }
    }
    Ok(())
}

/// 颜色矩阵校验。对应 C# 的 `ValidateColorMatrix`。
fn validate_color_matrix(filter: &GafFilter) -> Result<(), AnimationError> {
    if filter.color_matrix().is_some() {
        return Ok(());
    }
    for name in COLOR_MATRIX_NAMES {
        color_matrix_component(&filter.parameters, name)?;
    }
    Ok(())
}

/// 取颜色矩阵的一个分量。
///
/// C# 那条 `catch(Exception error) when(error is KeyNotFoundException or
/// InvalidOperationException or FormatException)`：字段缺失、不是数字、不是有限值，
/// 全都归到同一条错误上。这里也合成一个出口。
fn color_matrix_component(
    parameters: &serde_json::Value,
    name: &str,
) -> Result<f32, AnimationError> {
    let invalid = || AnimationError::argument("Invalid GAF color matrix.");
    let Some(value) = parameters.get(name).and_then(serde_json::Value::as_f64) else {
        return Err(invalid());
    };
    // `as` 会把溢出的 f64 变成无穷大，所以有限性要在这之后再查一次。
    let value = value as f32;
    if !value.is_finite() {
        return Err(invalid());
    }
    Ok(value)
}

/// `System.Numerics.Vector4` → Godot 的 `Vector4`。
fn vector4(value: rocoedge_gaf::Vec4) -> Vector4 {
    Vector4::new(value.x, value.y, value.z, value.w)
}

/// `System.Numerics.Matrix3x2` → Godot 的 `Transform2D`。
///
/// C# 是 `new Transform2D(new(M11,M12), new(M21,M22), new(M31,M32))`，即 Godot 的
/// `(x 轴, y 轴, 原点)` 三列。两边都是行向量约定，所以列与分量的对应是
/// `x=(M11,M12)`、`y=(M21,M22)`、`origin=(M31,M32)`，逐分量抄即可。
fn to_transform(value: Mat3x2) -> Transform2D {
    Transform2D::from_cols(
        Vector2::new(value.m11, value.m12),
        Vector2::new(value.m21, value.m22),
        Vector2::new(value.m31, value.m32),
    )
}

#[godot_api]
impl RocoEdgeGafRenderer {
    /// 引擎完成了一次绘制相位，手上这一帧可以认账了。
    #[signal]
    fn draw_receipt(revision: i64);

    /// 池子里的精灵数量。驱动节点要读它，所以是 `pub`。
    #[func]
    pub fn pooled_sprites(&self) -> i64 {
        i64::try_from(self.pool.len().saturating_add(self.composite_pool.len())).unwrap_or(i64::MAX)
    }

    /// 最近一次被接受帧的绘制条数，`-1` 表示还没有。
    #[func]
    fn last_draw_count(&self) -> i64 {
        self.last_draw_count
            .map_or(-1, |count| i64::try_from(count).unwrap_or(i64::MAX))
    }

    /// `RenderingServer.frame_post_draw` 的回调，等价于 C# 的 `OnDrawn`。
    ///
    /// **先认账再派发**：回执只交一次，回调里再出什么事都不该让它重来。
    #[func]
    fn on_frame_post_draw(&mut self) {
        let Some(stamp) = self.pending_receipt else {
            return;
        };
        if !self.base().is_visible_in_tree() {
            return;
        }
        self.pending_receipt = None;
        if self
            .drawing_frame
            .as_ref()
            .is_none_or(|frame| frame.stamp != stamp)
        {
            return;
        }
        self.presented_frame = self.drawing_frame.clone();
        self.drawn.emit(&AnimationDrawReceipt { stamp });
        self.signals().draw_receipt().emit(stamp.revision);
    }
}

#[godot_api]
impl INode2D for RocoEdgeGafRenderer {
    fn init(base: Base<Node2D>) -> Self {
        Self {
            base,
            compositing_enabled: false,
            binding: RendererBinding::Empty,
            pool: Vec::new(),
            active_sprites: 0,
            composite_pool: Vec::new(),
            active_composites: 0,
            source_shaders: None,
            composition: composition::CompositionState::default(),
            using_composition: false,
            plain_material: None,
            plain_material_flash: None,
            hit_flash_strength: 0.0,
            params: ShaderParamNames::default(),
            pending_receipt: None,
            drawing_frame: None,
            presented_frame: None,
            accepted: None,
            last_draw_count: None,
            drawn: Event::new(),
        }
    }

    fn ready(&mut self) {
        let callable = self.base().callable("on_frame_post_draw");
        RenderingServer::singleton().connect("frame_post_draw", &callable);
    }

    fn exit_tree(&mut self) {
        // 回执是引擎级单例信号，节点离开场景树必须摘掉，
        // 否则会留下指向已释放对象的回调。
        let callable = self.base().callable("on_frame_post_draw");
        let mut server = RenderingServer::singleton();
        if server.is_connected("frame_post_draw", &callable) {
            server.disconnect("frame_post_draw", &callable);
        }
        self.clear();
        // C# 在这里逐个 `Material = null` 再 `Dispose`。Godot 的资源是引用计数的，
        // 池子一清、精灵随节点释放，材质自然就没了；不需要手动的置空那一步。
        self.pool.clear();
        self.composite_pool.clear();
        self.composition.dispose();
        self.source_shaders = None;
        self.plain_material = None;
        self.plain_material_flash = None;
        self.drawn.clear();
    }
}
