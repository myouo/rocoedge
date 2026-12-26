import { existsSync, readFileSync, readdirSync } from "node:fs";
import { join, relative, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

const repositoryRoot = resolve(fileURLToPath(new URL("..", import.meta.url)));

// RocoEdge uses a two-tier scene ownership model:
// - Level 1 (structural anchors & official aligned prefabs): owned by `Scenes/*.tscn`
//   (hand-written or projected by `Tools/generate_*.py`). Business views and presenters
//   only bind and wake these nodes; they never construct, mount, reparent, destroy or
//   draw nodes directly, preserving layout/alignment checks.
// - Level 2 (managed dynamic content): strictly isolated inside audited infrastructure
//   owners (`Scripts/Core/scene_pool.gd`, `Scripts/Core/view_slot.gd`, and the native
//   `gaf_renderer*.rs` dynamic sprite/viewport pool).
const scriptsRoot = join(repositoryRoot, "heads", "roco_edge", "Scripts");
const rustRoot = join(
  repositoryRoot,
  "heads",
  "roco_edge",
  "crates",
  "rocoedge",
  "src"
);
// Only the fixed resource-import adapters and Level-2 scene infrastructure owners
// may declare a first-line waiver. Business scripts cannot waive node ownership,
// and draw/animation/globals rules have no waivers anywhere. Keys are POSIX-style
// paths relative to `Scripts/`, so moving a file updates its key.
const allowedWaivers = new Map([
  ["official_remote_image.gd", new Set(["pixels", "data"])],
  ["Widgets/official_alpha_mask.gd", new Set(["pixels"])],
  ["Core/scene_pool.gd", new Set(["nodes"])],
  ["Core/view_slot.gd", new Set(["nodes"])],
]);
const allowedNativeNodeOwners = new Set([
  "gaf/gaf_renderer.rs",
  "gaf/gaf_renderer/composition.rs",
]);

// Only a real project has `project.godot`; the unit tests copy this script into
// a synthetic tree and must be able to omit files that are not under test.
if (existsSync(join(repositoryRoot, "heads", "roco_edge", "project.godot"))) {
  for (const waivedPath of allowedWaivers.keys()) {
    if (!existsSync(join(scriptsRoot, waivedPath))) {
      console.error(
        `[gdscript-lifecycle-audit] stale waiver path: ${waivedPath}`
      );
      process.exit(1);
    }
  }
}

// The walk is recursive, so reorganising `Scripts/` into subdirectories cannot
// reduce this to nothing to check. A guard that scans no files reports no
// findings, and "no findings" is indistinguishable from "clean tree" -- which is
// how the `data` rule below stayed blind for as long as it did. The list is
// computed once and asserted non-empty rather than trusted.
function scriptFiles(root) {
  return readdirSync(root, { withFileTypes: true }).flatMap((entry) => {
    const path = join(root, entry.name);
    if (entry.isDirectory()) {
      return scriptFiles(path);
    }
    return entry.isFile() && entry.name.endsWith(".gd") ? [path] : [];
  });
}

function scriptKey(path) {
  return relative(scriptsRoot, path).split(sep).join("/");
}

const showcaseRoot = join(
  repositoryRoot,
  "heads",
  "roco_edge",
  "Tools",
  "Showcases"
);
const productionPaths = scriptFiles(scriptsRoot);
const scriptPaths = [
  ...productionPaths,
  ...(existsSync(showcaseRoot) ? scriptFiles(showcaseRoot) : []),
];

if (productionPaths.length === 0) {
  console.error(
    `[gdscript-lifecycle-audit] no .gd files under ${scriptsRoot}; refusing to report success.`
  );
  process.exit(1);
}

// The types Godot ships. A project script's `extends` can name any of them, so this is
// where the resolver below lands.
// Complete Node descendants from the pinned Godot 4.7 extension API.
const engineNodeTypes = [
  "AcceptDialog",
  "AimModifier3D",
  "AnimatableBody2D",
  "AnimatableBody3D",
  "AnimatedSprite2D",
  "AnimatedSprite3D",
  "AnimationMixer",
  "AnimationPlayer",
  "AnimationTree",
  "Area2D",
  "Area3D",
  "AreaLight3D",
  "AspectRatioContainer",
  "AudioListener2D",
  "AudioListener3D",
  "AudioStreamPlayer",
  "AudioStreamPlayer2D",
  "AudioStreamPlayer3D",
  "BackBufferCopy",
  "BaseButton",
  "Bone2D",
  "BoneAttachment3D",
  "BoneConstraint3D",
  "BoneTwistDisperser3D",
  "BoxContainer",
  "Button",
  "CCDIK3D",
  "CPUParticles2D",
  "CPUParticles3D",
  "CSGBox3D",
  "CSGCombiner3D",
  "CSGCylinder3D",
  "CSGMesh3D",
  "CSGPolygon3D",
  "CSGPrimitive3D",
  "CSGShape3D",
  "CSGSphere3D",
  "CSGTorus3D",
  "Camera2D",
  "Camera3D",
  "CanvasGroup",
  "CanvasItem",
  "CanvasLayer",
  "CanvasModulate",
  "CenterContainer",
  "ChainIK3D",
  "CharacterBody2D",
  "CharacterBody3D",
  "CheckBox",
  "CheckButton",
  "CodeEdit",
  "CollisionObject2D",
  "CollisionObject3D",
  "CollisionPolygon2D",
  "CollisionPolygon3D",
  "CollisionShape2D",
  "CollisionShape3D",
  "ColorPicker",
  "ColorPickerButton",
  "ColorRect",
  "ConeTwistJoint3D",
  "ConfirmationDialog",
  "Container",
  "Control",
  "ConvertTransformModifier3D",
  "CopyTransformModifier3D",
  "DampedSpringJoint2D",
  "Decal",
  "DirectionalLight2D",
  "DirectionalLight3D",
  "EditorCommandPalette",
  "EditorDock",
  "EditorFileDialog",
  "EditorFileSystem",
  "EditorInspector",
  "EditorPlugin",
  "EditorProperty",
  "EditorResourcePicker",
  "EditorResourcePreview",
  "EditorScriptPicker",
  "EditorSpinSlider",
  "EditorToaster",
  "FABRIK3D",
  "FileDialog",
  "FileSystemDock",
  "FlowContainer",
  "FogVolume",
  "FoldableContainer",
  "GPUParticles2D",
  "GPUParticles3D",
  "GPUParticlesAttractor3D",
  "GPUParticlesAttractorBox3D",
  "GPUParticlesAttractorSphere3D",
  "GPUParticlesAttractorVectorField3D",
  "GPUParticlesCollision3D",
  "GPUParticlesCollisionBox3D",
  "GPUParticlesCollisionHeightField3D",
  "GPUParticlesCollisionSDF3D",
  "GPUParticlesCollisionSphere3D",
  "Generic6DOFJoint3D",
  "GeometryInstance3D",
  "GraphEdit",
  "GraphElement",
  "GraphFrame",
  "GraphNode",
  "GridContainer",
  "GridMap",
  "GridMapEditorPlugin",
  "GrooveJoint2D",
  "HBoxContainer",
  "HFlowContainer",
  "HScrollBar",
  "HSeparator",
  "HSlider",
  "HSplitContainer",
  "HTTPRequest",
  "HingeJoint3D",
  "IKModifier3D",
  "ImporterMeshInstance3D",
  "InstancePlaceholder",
  "ItemList",
  "IterateIK3D",
  "JacobianIK3D",
  "Joint2D",
  "Joint3D",
  "Label",
  "Label3D",
  "Light2D",
  "Light3D",
  "LightOccluder2D",
  "LightmapGI",
  "LightmapProbe",
  "LimitAngularVelocityModifier3D",
  "Line2D",
  "LineEdit",
  "LinkButton",
  "LookAtModifier3D",
  "MarginContainer",
  "Marker2D",
  "Marker3D",
  "MenuBar",
  "MenuButton",
  "MeshInstance2D",
  "MeshInstance3D",
  "MissingNode",
  "ModifierBoneTarget3D",
  "MultiMeshInstance2D",
  "MultiMeshInstance3D",
  "MultiplayerSpawner",
  "MultiplayerSynchronizer",
  "NavigationAgent2D",
  "NavigationAgent3D",
  "NavigationLink2D",
  "NavigationLink3D",
  "NavigationObstacle2D",
  "NavigationObstacle3D",
  "NavigationRegion2D",
  "NavigationRegion3D",
  "NinePatchRect",
  "Node",
  "Node2D",
  "Node3D",
  "OccluderInstance3D",
  "OmniLight3D",
  "OpenXRBindingModifierEditor",
  "OpenXRCompositionLayer",
  "OpenXRCompositionLayerCylinder",
  "OpenXRCompositionLayerEquirect",
  "OpenXRCompositionLayerQuad",
  "OpenXRHand",
  "OpenXRInteractionProfileEditor",
  "OpenXRInteractionProfileEditorBase",
  "OpenXRRenderModel",
  "OpenXRRenderModelManager",
  "OpenXRVisibilityMask",
  "OptionButton",
  "Panel",
  "PanelContainer",
  "Parallax2D",
  "ParallaxBackground",
  "ParallaxLayer",
  "Path2D",
  "Path3D",
  "PathFollow2D",
  "PathFollow3D",
  "PhysicalBone2D",
  "PhysicalBone3D",
  "PhysicalBoneSimulator3D",
  "PhysicsBody2D",
  "PhysicsBody3D",
  "PinJoint2D",
  "PinJoint3D",
  "PointLight2D",
  "Polygon2D",
  "Popup",
  "PopupMenu",
  "PopupPanel",
  "ProgressBar",
  "Range",
  "RayCast2D",
  "RayCast3D",
  "ReferenceRect",
  "ReflectionProbe",
  "RemoteTransform2D",
  "RemoteTransform3D",
  "ResourcePreloader",
  "RetargetModifier3D",
  "RichTextLabel",
  "RigidBody2D",
  "RigidBody3D",
  "RootMotionView",
  "ScriptCreateDialog",
  "ScriptEditor",
  "ScriptEditorBase",
  "ScrollBar",
  "ScrollContainer",
  "Separator",
  "ShaderGlobalsOverride",
  "ShapeCast2D",
  "ShapeCast3D",
  "Skeleton2D",
  "Skeleton3D",
  "SkeletonIK3D",
  "SkeletonModifier3D",
  "Slider",
  "SliderJoint3D",
  "SoftBody3D",
  "SpinBox",
  "SplineIK3D",
  "SplitContainer",
  "SpotLight3D",
  "SpringArm3D",
  "SpringBoneCollision3D",
  "SpringBoneCollisionCapsule3D",
  "SpringBoneCollisionPlane3D",
  "SpringBoneCollisionSphere3D",
  "SpringBoneSimulator3D",
  "Sprite2D",
  "Sprite3D",
  "SpriteBase3D",
  "StaticBody2D",
  "StaticBody3D",
  "StatusIndicator",
  "SubViewport",
  "SubViewportContainer",
  "TabBar",
  "TabContainer",
  "TextEdit",
  "TextureButton",
  "TextureProgressBar",
  "TextureRect",
  "TileMap",
  "TileMapLayer",
  "Timer",
  "TouchScreenButton",
  "Tree",
  "TwoBoneIK3D",
  "VBoxContainer",
  "VFlowContainer",
  "VScrollBar",
  "VSeparator",
  "VSlider",
  "VSplitContainer",
  "VehicleBody3D",
  "VehicleWheel3D",
  "VideoStreamPlayer",
  "Viewport",
  "VirtualJoystick",
  "VisibleOnScreenEnabler2D",
  "VisibleOnScreenEnabler3D",
  "VisibleOnScreenNotifier2D",
  "VisibleOnScreenNotifier3D",
  "VisualInstance3D",
  "VoxelGI",
  "Window",
  "WorldEnvironment",
  "XRAnchor3D",
  "XRBodyModifier3D",
  "XRCamera3D",
  "XRController3D",
  "XRFaceModifier3D",
  "XRHandModifier3D",
  "XRNode3D",
  "XROrigin3D",
];

// `crates/rocoedge` registers these as nodes but declares no GDScript `class_name`, so
// they cannot be resolved from source and are listed by hand. A GAF player added to the
// tree at runtime is still a node being born in a script.
const rustNodeTypes = [
  "RocoEdgeGafPlayer",
  "RocoEdgeGafRenderer",
  "RocoEdgeRuntimeHost",
];

// `class_name` and `extends` are both top-level statements, so they are read from column
// zero — an inner class's `extends` must not be mistaken for the file's own.
function projectClassBases(paths) {
  const bases = new Map();
  for (const path of paths) {
    let name = null;
    let base = null;
    for (const line of readFileSync(path, "utf8").split(/\r?\n/u)) {
      const named = /^class_name\s+([A-Za-z_]\w*)/u.exec(line);
      if (named !== null) {
        name = named[1];
        continue;
      }
      const extended = /^extends\s+([A-Za-z_]\w*)/u.exec(line);
      if (extended !== null) {
        base = extended[1];
      }
    }
    if (name !== null) {
      bases.set(name, base);
    }
  }
  return bases;
}

const projectBases = projectClassBases(scriptPaths);

// A project class is a node class when its `extends` chain reaches one, however many
// hops away: `RocoEdgeOfficialStorageExchangePanel` is a `Control` a few lines in, and
// `.new()` on it builds a node exactly as `Control.new()` does. Without this the rule
// only knew the types Godot ships, so `Scripts/Shell/official_shell.gd` mounting that panel
// from its constructor read as clean while the shell carried a bare `@Control@90` whose
// children the panel's own `@onready` lookups could never find.
function isNodeClass(name, seen = new Set()) {
  if (engineNodeTypes.includes(name) || rustNodeTypes.includes(name)) {
    return true;
  }
  if (seen.has(name) || !projectBases.has(name)) {
    return false;
  }
  seen.add(name);
  const base = projectBases.get(name);
  return base !== null && isNodeClass(base, seen);
}

const nodeTypes = [
  ...engineNodeTypes,
  ...rustNodeTypes,
  ...[...projectBases.keys()].filter((name) => isNodeClass(name)),
].sort();

// Rules are split so a waiver is precise: a file that still parses a layout JSON
// cannot use that waiver to hide an `add_child`.
const rules = {
  // Lifetime: creating, mounting, unmounting, reordering or destroying a node.
  nodes: [
    // Naming a node type and calling `new()` on it. Resources are not nodes, so
    // `AtlasTexture.new()` / `SpriteFrames.new()` stay legal; the sanctioned place
    // to build them is the asset adapter, `Scripts/official_remote_image.gd`.
    new RegExp(`\\b(?:${nodeTypes.join("|")})\\s*\\.\\s*new\\s*\\(`, "u"),
    // Re-instantiating a scene, which is `add_child` spelled differently.
    /\.\s*instantiate\s*\(/u,
    // `move_to_front`/`move_to_back` are `move_child` under another name: Godot resolves
    // GUI input in reverse tree order, so raising a panel this way is the script owning
    // an ordering the parent scene should have authored.
    /\b(?:add_child|add_sibling|remove_child|move_child|move_to_front|move_to_back|reparent)\s*\(/u,
    /\bqueue_free\s*\(/u,
    /\bfree\s*\(\s*\)/u,
  ],
  // Presentation: painting outside the scene's own node graph.
  draw: [
    /func\s+_draw\s*\(/u,
    /\bRenderingServer\s*\.\s*canvas_item_add_\w+\s*\(/u,
    /\bdraw_(?:arc|circle|colored_polygon|dashed_line|line|mesh|multiline|multimesh|polygon|polyline|primitive|rect|set_transform|string|style_box|texture|triangle_array)\w*\s*\(/u,
  ],
  animation: [
    /\b(?:create_tween|tween_property|tween_method|tween_callback|tween_interval)\s*\(/u,
    /\b(?:Tween|Animation|AnimationPlayer|AnimationLibrary)\s*\.\s*new\s*\(/u,
    /\b(?:elapsed|_elapsed|_animation_elapsed)\s*\+=\s*(?:delta|_delta)\b/u,
  ],
  // Data source: `ARCHITECTURE.md` reserves archived data for the generators, so a
  // file read at runtime is a second, unchecked copy of it, whatever the format.
  // The rule is deliberately about `FileAccess` rather than about JSON: an earlier
  // version matched only `JSON.parse_string(...FileAccess...)` within one line, so a
  // script that read XML — or that parked the handle in a variable first — read as
  // clean while doing exactly the thing this rule exists to see. Internal Rust/GDScript values must use typed DTOs; external import owners
  // are the only scripts allowed to decode JSON.
  data: [
    /\bJSON\s*\.\s*(?:new|parse_string|stringify)\s*\(/u,
    /\bFileAccess\s*\.\s*(?:get_file_as_string|get_file_as_bytes|open|open_encrypted_with_pass)\s*\(/u,
  ],
  // Pixels: composing or reading back image data in a panel script. Skin
  // composition belongs to the asset adapter, driven by scene-authored properties.
  pixels: [
    /\bImage\s*\.\s*(?:create_empty|create_from_image|blit_rect)\s*\(/u,
    /\bImageTexture\s*\.\s*create\w*\s*\(/u,
    /\.\s*get_image\s*\(\s*\)/u,
    // Decoded pixels parked in a member make the widget a second image owner: the
    // buffer outlives the call, and sampling it a pixel at a time is the same
    // boundary crossing as building one. Only the two files that waive `pixels` may
    // hold an `Image`; everyone else asks the adapter for a hit test instead, which
    // is why this matches a declaration at column zero and not a local.
    /^(?:@onready\s+)?var\s+\w+\s*(?::\s*(?:Image|ImageTexture)\b|:=\s*Image\s*\.)/u,
  ],
  // Process lifetime: `static var` storage belongs to the script resource, which
  // outlives every view that reads it and every host those views were bound to. No
  // `_exit_tree()` can reach it and no `bind(null)` clears it, so it is the one place
  // a stale host or a dead view's id can survive a teardown -- the shape of every
  // lifetime leak this project has had. The root node already owns the single thing
  // that genuinely lives as long as the process (the host binding, handed down
  // through `bind`); anything else declared here would have no owner at all, which is
  // why this rule has no waiver. `static func` is unaffected: a pure helper keeps no
  // state, and the 164 of them under `Scripts/` are how the shared lookups stay shared.
  globals: [/\bstatic\s+var\b/u],
};

// Only the fixed texture/catalog import owners may declare an exception:
//
//   # lifecycle-exempt: pixels — asset adapter
//
// Node ownership and draw hooks are unconditional. Unknown owners/rules and
// stale exceptions fail instead of expanding the migration exemption list.
const waiverPattern =
  /^#\s*lifecycle-exempt\s*:\s*([^—\-#]+?)\s*(?:[—#]\s*(.*))?$/u;

function waiverFor(text) {
  const waived = new Set();
  const reasons = [];
  const errors = [];
  for (const [index, line] of text.split(/\r?\n/u).entries()) {
    if (!/^#\s*lifecycle-exempt\b/u.test(line.trim())) {
      continue;
    }
    const match = waiverPattern.exec(line.trim());
    if (
      index !== 0 ||
      match === null ||
      !match[2]?.trim() ||
      match[1].split(",").some((rule) => !rule.trim())
    ) {
      errors.push({
        rule: "waiver",
        line: index + 1,
        text: "a lifecycle waiver must be on the first line and name its rules and reason",
      });
      continue;
    }
    for (const rule of match[1].split(",")) {
      const name = rule.trim();
      if (name.length > 0) {
        waived.add(name);
      }
    }
    reasons.push(match[2].trim());
  }
  return { waived, reasons, errors };
}

// With `ignoreWaivers` the caller sees what the file actually does, which is what
// the staleness check needs: a waiver hides the finding that would justify it.
function auditFile(path, ignoreWaivers = false) {
  const text = readFileSync(path, "utf8");
  const { waived } = ignoreWaivers ? { waived: new Set() } : waiverFor(text);
  const findings = [];
  const aliases = new Map();
  for (const match of text.matchAll(
    /(?:const|var)\s+(\w+)\s*(?::=|=)\s*(?:preload|load)\(\s*["']res:\/\/([^"']+\.gd)["']\s*\)/gu
  )) {
    const target = join(repositoryRoot, "heads", "roco_edge", match[2]);
    if (existsSync(target)) {
      const base = /^extends\s+(\w+)/mu.exec(readFileSync(target, "utf8"));
      if (base && isNodeClass(base[1])) aliases.set(match[1], base[1]);
    }
  }
  const aliasPattern = aliases.size
    ? new RegExp(
        `\\b(?:${[...aliases.keys()].join("|")})\\s*\\.\\s*new\\s*\\(`,
        "u"
      )
    : null;
  let frameDelta = null;
  text.split(/\r?\n/u).forEach((line, index) => {
    // A commented-out call is documentation, not a finding.
    if (line.trimStart().startsWith("#")) {
      return;
    }
    if (/^func\s/u.test(line)) {
      const process = /^func\s+_process\(\s*(\w+)/u.exec(line);
      frameDelta = process?.[1] ?? null;
    } else if (
      frameDelta &&
      new RegExp(`\\b${frameDelta}\\b`, "u").test(line)
    ) {
      findings.push({ rule: "animation", line: index + 1, text: line.trim() });
    }
    if (aliasPattern?.test(line))
      findings.push({ rule: "nodes", line: index + 1, text: line.trim() });
    for (const [rule, patterns] of Object.entries(rules)) {
      // Offline capture/import is the purpose of showcases; UI ownership is identical.
      if (
        path.startsWith(showcaseRoot + sep) &&
        ["pixels", "data"].includes(rule)
      )
        continue;
      const allowed = allowedWaivers.get(scriptKey(path));
      if (
        (waived.has(rule) && allowed?.has(rule)) ||
        !patterns.some((pattern) => pattern.test(line))
      ) {
        continue;
      }
      findings.push({
        rule,
        line: index + 1,
        text: line.trim(),
      });
    }
  });
  return findings;
}

// A view is handed its host once, by the coordinator that owns the node, and the one
// way that wiring comes apart silently is structural: `bind()` that answers "already
// yours" to the host it is holding. The guard is there to make a repeated bind cheap,
// but the coordinator's next bind hands over the *same* host -- so a node that left the
// tree without dropping the field comes back and is turned away by the guard, over the
// empty binding its own `_exit_tree()` just left. Nothing is connected, nothing is
// logged, and the panel draws while every command it dispatches goes nowhere. Three
// panels shipped that way (`recording_panel`, `diagnostic_panel`, `official_system_panel`),
// which is why the invariant is "a guarded bind implies the field is dropped on exit"
// and not "every view must release on exit": a panel bound by the parent that owns it
// (`login_conflict_dialog`, `replay_client`) has no `_exit_tree()` of its own and does
// not need one, while a guard on the same host is only ever correct if the field it
// compares against cannot outlive the binding.
const hostFields = ["_host", "_runtime_host"];

// Top-level `func` only: an inner class's methods are not this script's lifecycle.
function functionBodies(text) {
  const bodies = new Map();
  let name = null;
  let lines = [];
  for (const line of text.split(/\r?\n/u)) {
    const head = /^(?:static\s+)?func\s+(\w+)\s*\(/u.exec(line);
    if (head !== null) {
      if (name !== null) bodies.set(name, lines);
      name = head[1];
      lines = [];
      continue;
    }
    if (name !== null) lines.push(line);
  }
  if (name !== null) bodies.set(name, lines);
  return bodies;
}

// The guard in either shape the scripts use: `if _host == host: return` on one line, or
// the same condition with the `return` on the line below.
function guardedBind(lines, field) {
  const pattern = new RegExp(
    `^\\s*if\\s+${field}\\s*==\\s*\\w+[^:]*:(.*)$`,
    "u"
  );
  for (const [index, line] of lines.entries()) {
    const match = pattern.exec(line);
    if (match === null) continue;
    if (match[1].trim() === "return") return true;
    const next = lines
      .slice(index + 1)
      .find((candidate) => candidate.trim() !== "");
    if (next !== undefined && next.trim().startsWith("return")) return true;
  }
  return false;
}

// Whether the teardown reaches a statement that drops the field, however many local
// helpers it goes through: `_exit_tree()` calls `unbind()`, which calls `_unbind_host()`,
// which is where the assignment lives in most of these scripts.
function dropsField(bodies, lines, clear, seen = new Set()) {
  const body = lines.join("\n");
  if (clear.test(body)) return true;
  for (const call of body.matchAll(/\b(\w+)\s*\(\s*\)/gu)) {
    if (seen.has(call[1])) continue;
    const target = bodies.get(call[1]);
    if (target === undefined) continue;
    seen.add(call[1]);
    if (dropsField(bodies, target, clear, seen)) return true;
  }
  return false;
}

function hostBindingFindings(text) {
  const base = /^extends\s+(\w+)/mu.exec(text)?.[1];
  if (base === undefined || !isNodeClass(base)) return [];
  const field = hostFields.find((name) =>
    new RegExp(`^var\\s+${name}\\b`, "mu").test(text)
  );
  if (field === undefined) return [];
  const bodies = functionBodies(text);
  const binder = bodies.get("bind");
  if (binder === undefined || !guardedBind(binder, field)) return [];
  const clear = new RegExp(
    `\\b${field.replace(/[.*+?^${}()|[\]\\]/gu, "\\$&")}\\s*=\\s*null\\b`,
    "u"
  );
  const exit = bodies.get("_exit_tree");
  if (exit === undefined) {
    return [
      {
        line: 1,
        text: `\`bind()\` answers with \`${field}\` and no \`_exit_tree()\` drops it`,
      },
    ];
  }
  // `bind(null, ...)` is the sanctioned hand-back: handing the null to the same method
  // that assigned the field is how the file drops it without naming the field.
  if (
    dropsField(bodies, exit, clear) ||
    /\bbind\s*\(\s*null/u.test(exit.join("\n"))
  ) {
    return [];
  }
  return [
    {
      line: 1,
      text: `\`_exit_tree()\` leaves \`${field}\` set, so the next \`bind()\` of the same host returns early over an empty binding`,
    },
  ];
}

const findings = [];
let waivedFileCount = 0;
for (const path of scriptPaths) {
  const text = readFileSync(path, "utf8");
  const { waived, reasons, errors } = waiverFor(text);
  if (waived.size > 0) {
    waivedFileCount += 1;
  }
  findings.push(...errors.map((finding) => ({ ...finding, path })));

  // A waiver naming a rule that no longer fires is stale debt paperwork: the file
  // is clean, so the exemption must go with it.
  for (const rule of waived) {
    if (!Object.hasOwn(rules, rule)) {
      findings.push({
        rule: "stale",
        line: 1,
        path,
        text: `unknown rule \`${rule}\``,
      });
    } else if (!allowedWaivers.get(scriptKey(path))?.has(rule)) {
      findings.push({
        rule: "waiver",
        line: 1,
        path,
        text: `\`${rule}\` cannot be waived here; nodes and drawing always belong to scenes`,
      });
    }
  }

  const fileFindings = auditFile(path);
  for (const finding of fileFindings) {
    findings.push({ ...finding, path });
  }

  // The bind contract is a property of the file rather than of a line, so it is checked
  // once here. Showcases are host-less by construction: they have no coordinator to bind
  // them and no guard to get wrong.
  if (path.startsWith(scriptsRoot + sep)) {
    for (const finding of hostBindingFindings(text)) {
      findings.push({ rule: "host", path, ...finding });
    }
  }

  // Report a waiver whose rules no longer fire, so the list can only shrink.
  const stillFiring = new Set(
    auditFile(path, true).map((finding) => finding.rule)
  );
  for (const rule of waived) {
    if (Object.hasOwn(rules, rule) && !stillFiring.has(rule)) {
      findings.push({
        rule: "stale",
        line: 1,
        path,
        text: `waives \`${rule}\`, which no longer fires (${reasons.join("; ") || "no reason recorded"})`,
      });
    }
  }
}

function rustFiles(root) {
  if (!existsSync(root)) return [];
  return readdirSync(root, { withFileTypes: true }).flatMap((entry) => {
    const path = join(root, entry.name);
    return entry.isDirectory()
      ? rustFiles(path)
      : entry.isFile() && entry.name.endsWith(".rs")
        ? [path]
        : [];
  });
}

function rustKey(path) {
  return relative(rustRoot, path).split(sep).join("/");
}

const rustPaths = rustFiles(rustRoot);
const nativeRules = {
  nodes: [
    /::\s*new_alloc\s*\(/u,
    /\.\s*(?:add_child|add_sibling|remove_child|move_child|reparent|queue_free|free)\s*\(/u,
  ],
  draw: [
    /\bfn\s+draw\s*\(/u,
    /\.\s*draw_(?:circle|line|polygon|rect|string|texture)\w*\s*\(/u,
    /\.\s*canvas_item_add_\w+\s*\(/u,
  ],
};
for (const path of rustPaths) {
  const key = rustKey(path);
  readFileSync(path, "utf8")
    .split(/\r?\n/u)
    .forEach((line, index) => {
      if (line.trimStart().startsWith("//")) return;
      if (
        path.includes(`${sep}runtime_host${sep}`) &&
        !["assets.rs", "tests.rs"].some((name) =>
          path.endsWith(`${sep}${name}`)
        ) &&
        /\bserde_json\s*::/u.test(line)
      ) {
        findings.push({
          path,
          rule: "data",
          line: index + 1,
          text: line.trim(),
        });
      }
      for (const [rule, patterns] of Object.entries(nativeRules)) {
        if (rule === "nodes" && allowedNativeNodeOwners.has(key)) {
          continue;
        }
        if (patterns.some((pattern) => pattern.test(line))) {
          findings.push({ path, rule, line: index + 1, text: line.trim() });
        }
      }
    });
}

const format = (finding) =>
  `${relative(repositoryRoot, finding.path).split(sep).join("/")}:${finding.line}: ${finding.text}`;

findings.sort((left, right) => format(left).localeCompare(format(right)));

if (findings.length > 0) {
  console.error(
    "[gdscript-lifecycle-audit] scripts must wake the scene up, not build it:"
  );
  findings.forEach((finding) =>
    console.error(`  [${finding.rule}] ${format(finding)}`)
  );
  console.error(
    "[gdscript-lifecycle-audit] a `bind()` that answers with the host it already holds must"
  );
  console.error(
    "[gdscript-lifecycle-audit] drop that host in `_exit_tree()`, or the next bind of it is a no-op;"
  );
  console.error(
    "[gdscript-lifecycle-audit] author the node in Scenes/*.tscn (or the Tools/generate_*.py"
  );
  console.error(
    "[gdscript-lifecycle-audit] that projects it) and bind it by name; keep state on the instance"
  );
  console.error(
    "[gdscript-lifecycle-audit] (or on the root that owns it), never on the script. Node, draw"
  );
  console.error(
    "[gdscript-lifecycle-audit] and globals rules cannot be waived; resource imports use the"
  );
  console.error("[gdscript-lifecycle-audit] fixed exception table.");
  process.exit(1);
}

console.log(
  `[gdscript-lifecycle-audit] passed: ${scriptPaths.length} scripts and ${rustPaths.length} native files checked; ${waivedFileCount} fixed infrastructure/resource exceptions; zero draw waivers`
);
