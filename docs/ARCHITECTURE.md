> **Open-Source Repository Note / 开源仓库说明**: This document describes the full RocoEdge Godot 4 presentation architecture. In this open-source repository, the Rust GAF 5 engine (`crates/`) builds and runs standalone, while the full Godot frontend (`godot/`) is published as an asset-free, backend-free architectural reference without the proprietary `RocoEdgeRuntimeHost` backend.

# RocoEdge architecture

RocoEdge is a Godot presentation adapter over the shared RocoAI application runtime. It does not
define another command protocol and it does not interpret application results from untyped JSON.

## Target dependency direction

```text
Godot scenes and controls (views and user intents only)
        |
        v
Rust RocoEdge account / combat / pet / ladder ports
        |
        v
typed Godot DTOs and typed Rust commands
        |
        v
RuntimeCommand -> ApplicationServices

GAF controls -> GAF Godot adapter -> rocoedge-gaf
asset controls -> typed asset port -> shared resource cache
```

The presentation boundary is the Rust `RocoEdgeRuntimeHost` `GodotClass` adapter, with its exported
methods partitioned by domain into `runtime_host/*.rs` helpers and its view DTOs generated into
separate files. It exposes only the operations used by RocoEdge: it constructs `RuntimeCommand`
values in Rust and matches the corresponding `RuntimeResult` variants in Rust. A Godot caller must
not provide a command method name, result discriminator, arbitrary parameter dictionary, or JSON
request.

Domain separation is currently by method family and `RequestOperation`, not by one `GodotClass` per
domain. New domains should add a typed port rather than extend the host's method namespace; moving
an existing family is a compatibility change, not a prerequisite for adding features.

The boundary is not a replacement business service. Authentication credentials, authenticated
account state, session lifecycle, login-conflict identity, combat truth, pet mutations, and ladder
results remain owned by `ApplicationServices` and its lower layers. The host owns only adapter
concerns such as request ownership, stale-view generations, Godot signals, and presentation-ready
projections.

Public request entries that need to explain a refusal return `RocoEdgeRequestAdmission`
(`Accepted`/`AlreadyPending`/`TemporarilyUnavailable`/`Capacity`/`Rejected`). Remaining `bool`
entries are compatibility wrappers with one meaning: true means the request entered the in-flight
ledger, false means no request was spawned. The interface audit budgets exports, signals, bool
commands and unreferenced production methods, so growing any of them requires an explicit baseline
update.

| Layer                   | Owns                                                                                                                                   | Must not own                                                                                                             |
| ----------------------- | -------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------ |
| RocoAI application/core | credentials, authentication and session truth, conflict decisions, game operations, typed errors                                       | Godot nodes, pages, controls, or media clocks                                                                            |
| Rust RocoEdge ports     | typed calls into the shared application, request cancellation, stale-result rejection, fixed Godot DTO projection                      | protocol parsing, duplicated login/combat rules, arbitrary command routing                                               |
| GDScript views          | page navigation, selected controls, visual countdown text, rendering typed DTOs, forwarding user intents, host-issued receipt matching | account/session state machines, request-ID allocation, polling loops, result discriminators, notification interpretation |

### State ownership map

Each mutable record has one owning type. Its storage fields are private and every lifecycle
transition goes through the listed entry; sibling modules may read through queries, but must not
write the record or keep a parallel copy. New code that needs one of these facts calls the owner
instead of adding a second table.

| Owner                                                                     | Owned state                                                                                                                                 | Sole migration entries                                                                                               |
| ------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------- |
| `RequestLedger` (`runtime_host/request_ledger.rs`)                        | next request ID, in-flight `RequestContext` map, result-step tickets, QR/diagnostic slots                                                   | `allocate_id`, `insert`/`attach_result_step`/`release`, `claim_*`/`take_*`, `clear_entries`/`clear_all`              |
| `AssetRequestLedger` (`runtime_host/asset_request_ledger.rs`)             | next asset request ID, in-flight asset request map                                                                                          | `allocate_id(_reserving)`, `insert`, `remove`, `drain`                                                               |
| `MaintenanceTasks` (`runtime_host/maintenance_tasks.rs`)                  | reclaim/clear task handles and generations                                                                                                  | `start_*`, `cancel_*`, `finish_*`, `accept_clear_result`                                                             |
| `PetModelPackImportState` (`runtime_host/pet_model_pack_import_state.rs`) | running import, shared progress slot, attempt generation                                                                                    | `start`, `progress`, `request_cancel`, `finish`, `abort`                                                             |
| `PetBagState` (`runtime_host/pet_bag_state.rs`)                           | display roster/detail/skill pool/skin selection/auto-recover/rebirth and the sourced preload snapshot                                       | `adopt_sourced_roster` (sourced `BagUpdated`), `adopt_command_roster` (revision-less replies), roster-scoped setters |
| `QuickPresentationState` (`runtime_host/quick_presentation.rs`)           | sourced quick roster projection and its read revision guard                                                                                 | `apply_sourced_roster`, `record_roster_read`, `newer_roster_pets`, `retire_session`/`retire_account`/`clear`         |
| `RocoEdgeCombatGafActiveBindings` (GDScript)                              | authored player → active bundle key metadata                                                                                                | `bind`/`unbind`/`unbind_owner`, `key_for`, `is_key_active`, `bundle_for_key`, `clear`                                |
| `RocoEdgeCombatGafRequestLedger` (GDScript)                               | loads, pending requests, required queue, warming registry, request timers, cancel/timeout callbacks                                         | `wire_timers`/`wire_callbacks`, `begin_request`/`finish_request`/`abort`, load registration, warming registry        |
| `RocoEdgeCombatGafWarmPlanner` (GDScript)                                 | plan IDs/allowlist, warm queues/order, effect horizon, overflow/cache-blocked/terminal/renderer-rejected ledgers, optional admission wiring | `wire_admission`, `apply_plan`, `retire_pet`/`reject_pet`, `prune_*`, `record_*`, `admit_optional`                   |

Session lifecycle entries stay singular as well: `apply_bag_roster` is the only sourced roster
ingest, `retire_account_scoped_views` is the single account-scoped retirement list, and
`reset_presentation_state` only orchestrates them. Opening-readiness layers and the two cache
backends are deliberately still facade-owned (Stage 4d deferred); do not duplicate them elsewhere.

### GDScript layers

`Scripts/` is organised by feature. A feature folder owns its entry script and the `RefCounted`
roles it delegates to (`presenter`, `rules`, `records`, `scene_bindings`, `state`, `port`). A
scene-attached entry script is split first, then moved together with its generator and the
scene's `ext_resource`; `.gd` and `.gd.uid` always move as a pair. Generic controls shared across
features live under `Widgets/` and follow the same moving rules as any other scene-attached
script. The root keeps only `rocoedge_root.gd`, generated scripts, and files whose paths are
pinned by tooling or shared with the in-progress combat animation work. Edges are `class_name`
references and `res://Scripts/*.gd` paths; the graph is a DAG:

- `rocoedge_root.gd` is the single root. It assembles the views, binds them to the host, and is the
  last to unbind.
- Below it, screens own page state and forward intents: `official_shell.gd`, `official_bag.gd`,
  `official_storage.gd`, `combat_stage.gd`, `ladder_client.gd`, `bag_skill_chooser.gd`.
- Below those, panels and widgets bind authored nodes and render typed DTOs.
- 16 scripts have no outbound edge at all — `official_catalog.gd`, `official_ui_label.gd`,
  `official_alpha_mask.gd`, `official_round_digits.gd`,
  `official_weather_animation.gd`, `official_home_decorations.gd`, `official_item_tooltip.gd`,
  `runtime_log_panel.gd`, `combat_client.gd`, `combat_loading.gd`, `combat_log_text.gd`,
  `combat_number_feedback.gd`, `combat_hover.gd`, `combat_property_tips.gd`,
  `bag_compact_stats_panel.gd`, `ladder_failure_panel.gd`.

There is no cycle and no upward edge. A leaf that reaches back up is a design error, not a
shortcut: move the decision to the screen that already knows the page, or pass it down as a typed
DTO. Most other screen depths still come from the authored tree; combat actor front/back order is
an explicit shared-runtime value. `CombatActorDisplayOrder` is seeded from the plan's initial state,
updated from source actor creation/front transitions, carried through `CombatPlaybackLanes`, and
retained by terminal `COMPLETE` snapshots. It is the only combat actor-order authority in Native
and Desktop; neither adapter derives caster order from a motion name.

Edge applies each snapshot's typed order to the authored `ActorsMy` and `ActorsRival` parent groups.
It uses the configured stage-anchor z as the back rank and adds one for the front rank (the current
OfficialBattle anchors place actors at -20); actor player slots keep local z at 0. Effects retain
their independent anchor depth at -10. `Unknown` falls back to the configured actor bases because
the source history did not establish an order; that fallback is not source evidence. `Empty` and an
explicit screen reset/clear restore the actor bases. A new Opening gets its order from the Rust
initial-state seed, and a completed playback keeps the Rust order it ended with. Scenes and
`Tools/generate_gaf_scenes.py` own both actor groups and their reusable slots; GDScript changes only
their typed depth values and never moves or recreates nodes.

Apply the lanes' order before per-actor token deduplication or asynchronous media preparation. A
different caster can change the group order while the other side remains Idle with an unchanged
lane token; that order change still moves its authored group immediately. Returning from resource
preparation must not restore a depth captured from an older snapshot.

## Shared combat execution

`roco-combat-runtime::presentation::playback` owns logical media dependencies, delayed stage/HP
projection and completion. Tauri and Edge consume the same lifecycle-owned `combat_playback_*`
sessions. `combat_gaf_presenter.gd` only binds media and reports confirmed milestones;
`combat_gaf_resources.gd` separately prepares immutable assets. Warming does not block a whole
round, required uploads take priority, and reset wakes resource/media waiters. The shared Rust
`project_combat_resource_forecast` projects the current plan's actual typed media dependencies in
source order: current stage actors, explicit switch/form destinations, selected cast skill assets,
ball assets and the shared buff-effects package. It does not turn equipped-but-unselected skills,
reachable candidate forms or roster candidates from generic preload data into actual plan assets.
Edge may start that plan's optional forecast before a ROUND presentation gate, but never waits for
forecast completion to open playback. The current cast's effect is prepared before its pet motion.
Both live and replay paths finish the authored ROUND transition before admitting a new round's
combat media. A decision-window banner is reused, and same-counter continuations do not replay it;
server-selected turns without a local submission still owe that boundary. Shared replay cues expose
`displayRound` from source result counters and carry extra replacements in the same group. Legacy
snapshot counters and client `extraSettlement` classifications remain recorded evidence, rather
than suppressing a newer source round. Seek navigation and Edge's banner consume this same grouping.
`MAGIC_START` releases the effect while the authored pet movie continues until the chant-end cue
selects focus. HP and reactions follow confirmed contacts and sourced damage phases. The inspector,
weather counters/tooltips, waiting text and legal actions
use shared live read values. Weather/environment movies bind the current shared playback projection,
so multiple changes within a round remain visible in action order. Rendering retains one read
snapshot and clears the view when shutdown removes it. See [combat-flow.md](docs/combat-flow.md).

Each selected GAF operation exposes a typed `RocoEdgeGafPlaybackReceipt`. It retains that
operation's completion handle and draw/marker evidence independently of the reusable player.
Outcome is a closed enum; labels are diagnostic only. Deferred player signals wake receipt
owners and never certify whichever operation happens to occupy the node. A replaced operation
keeps its own cancellation, and an already completed operation keeps its terminal evidence
through a later selection or asset reset. The presenter's scene-bounded cue slots own these
references and release them in `_finish_operation` and reset. The receipt retains small
operation/evidence data, not a renderer, controller, texture bundle or another asset cache.
The player's token index retains only current selection evidence (plus the internal idle
handoff); old entries survive only through active receipt consumers. The test media port
implements the same receipt contract at its explicit fixture seam.

## Boundary rules

### Runtime contracts

- Production GDScript must not call a generic `dispatch` function.
- Production GDScript must not parse or serialize runtime requests, responses, notifications, asset
  keys, or GAF bundle manifests as JSON.
- Each exported operation has fixed arguments and one expected Rust result variant.
- Structured results cross into Godot as registered DTO classes with typed properties. Collections
  contain typed DTO objects, not dictionaries whose keys form an implicit contract.
- Shared `FrontendNotification` enums are routed in Rust. GDScript receives domain-specific typed
  signals and never re-parses the notification envelope.
- The former GDScript account and pet adapters have been removed. Account and pet intents now call
  the typed `RocoEdgeRuntimeHost` surface directly; authentication, session truth, and pet
  operations stay in shared Rust. Combat and ladder clients read registered DTOs and
  subscribe to typed signals. Combat trigger checks use closed Godot enums; neither client
  decodes JSON. The generated combat accessors preserve native enum payloads and integer
  types, and the artwork binders consume the typed presentation and playback DTOs directly.
- The production scene does not expose an arbitrary-command console. Protocol diagnostics belong in
  a separate diagnostic scene or a Rust test.

JSON remains valid at real serialization and import boundaries:

- authenticated Headless transport and Desktop/Tauri IPC;
- static archived layout/catalog import, provided one owning loader validates the document and
  converts it into fixed presentation models before controls consume it. For the archived H5
  layouts that loader is the `Tools/generate_*.py` projection: it reads `Assets/Official/**`
  and writes the `.tscn` the runtime actually mounts, so the JSON is consumed once, offline,
  next to the scene it produced. A production script that opens one of those files at run time is
  reading a second copy of something the scene already owns, and the guard below rejects it unless
  the script carries a waiver naming what it reads and why. The guard keys on the `FileAccess`
  call rather than on the format, because the XML and CSV siblings of those JSON files are the
  same second copy — an earlier, JSON-shaped rule could not see them;
- upstream formats that are intrinsically JSON, such as the official H5 pet-resource catalog;
- differential test fixtures that compare with an archived JSON implementation.

JSON is not an internal module contract merely because both modules run in different languages.

### Scheduling and lifecycle

- A timer may express a product deadline, retry policy, animation duration, or QR polling interval.
  It must fire a signal/cancellation token; code must not repeatedly inspect wall-clock time to infer
  that work completed.
- Worker completion is delivered by a channel or signal. Main-thread code must not poll completion
  once per frame and must not use `thread::sleep` while waiting.
- `TaskSupervisor` owns every original task handle and collects completion off-thread. The host
  retains cancellation handles only. Its admission lease lasts through collection, including
  cancelled work, and reserves two slots for lifecycle operations. Completion without a terminal
  delivery produces a domain-specific failure and releases the pending UI operation.
- `RequestContext` contains both operation and scope: host, account, view, auth intent, session
  intent or log view. Old results release ownership without publishing into a new scope.
  Generated `RocoEdgeHostBinding` relays capture binding generation and the host epoch at emission;
  a queued callback cannot outlive disconnect/rebind or an account/session presentation change.
- QR, local QQ and passwordless authentication share request admission and one active authentication
  intent. Native publishes the shared authentication summary after commit; the shell does not issue
  another restore operation to discover whether login succeeded. Source errors end the busy phase.
- Canonical combat/session terminal notifications emit one `combat_read_invalidated` per envelope.
  Unrelated world/account notifications do not trigger combat read requests.
- Runtime notification producers use a separate bounded `NotificationMailbox` with
  backpressure; log saturation cannot discard account/session/combat transitions.
  Only background producers may wait on this mailbox. Debug main-thread fixtures
  use its explicit nonblocking admission. `_exit_tree` closes the mailbox before
  joining workers so a full queue cannot deadlock shutdown; graceful shutdown keeps
  draining and publishes its terminal phase after the final notifications.
- Every worker retains a completion handle until it is joined. Cancellation is signal-driven and
  cooperative work must check its token at bounded intervals.
- Teardown requests cancellation, waits for the owned completion signal within a documented bound,
  and reports a typed lifecycle failure. Dropping a live `JoinHandle` is forbidden.
- Rendering progression may use `RenderingServer.frame_post_draw`; that is an engine completion
  signal, not a timing guess.

### State representation

- `Option` represents one genuinely absent value inside one otherwise valid state. Several `Option`
  fields plus a phase flag must not form an implicit state machine.
- Lifecycle resources live inside enum variants. For example, the host state is
  `Idle | Starting(StartingHost) | Ready(ReadyHost) | Stopping(StoppingHost) | Failed(HostFailure)`;
  a `Ready` value therefore necessarily owns its runtime, shared host, cache and live-task registry.
- GAF players are `Empty | Ready(ReadyPlayback)`. Resource preparation belongs to the host's
  cancellable bundle service; a player binds an already decoded bundle. It never owns a second
  decoder worker, polls for completion, or joins a thread while leaving the scene. Small offline
  binary fixtures have an explicit synchronous import entry and do not start workers.
- A transition consumes the old variant and constructs the new variant. It must not update a phase
  string and then separately fill or clear optional fields.
- Account authentication and game Session are backend-owned state. RocoEdge does not retain a second
  authoritative session snapshot or infer a session phase from a series of frontend callbacks. It
  asks the shared application for a typed projection when rendering and sends explicit user intents
  back to the shared state machine.
- RuntimeHost also owns the Rust-side presentation projections for account, pet, combat and ladder
  data, including typed roster/equipment/storage snapshots, combat read state, request ownership and
  presentation errors. Godot nodes query those projections through typed getters and redraw on the
  corresponding signals. A view may retain only presentation choices such as a selected index,
  page, filter, modal selection or animation progress; it must not retain a response envelope or a
  second backend list/state machine.
- Presentation-only alternatives such as QR waiting, local-QQ selection, or a pending confirmation
  use enums with payload-bearing variants. Cross-field invariants are not documented around a bag
  of strings, booleans and optional dictionaries.

### Assets

- The host owns one `MediaCache` for combat bundles, pet previews and decoded images.
  Its soft retained-resource budget is 2 GiB on desktop (4 Bpp RGBA8 combat textures,
  4× the per-bundle ceiling) and 512 MiB on Android/iOS (2 Bpp RGBA4444 combat
  textures). These limits bound optional retention, not process memory. LRU
  eviction skips resources still referenced by a player, widget or preparation.
  Resource leases count original model bytes, the parsed model's owned payload weight, and
  prepared pixel bytes from preparation through queued delivery, retention and active playback.
  Payload weight includes vector capacities, strings and JSON data; B-tree node padding,
  allocator headers, controller/engine objects and driver allocations are additional. This
  accounting is not a process-RSS estimate.
  Required active resources may exceed the soft budget; optional cache admission
  then fails explicitly. Required and optional GAF preparation each have one lane;
  optional work reserves its lane before admission and leaves two host slots for
  required requests, so forecasts cannot queue ahead of an unrelated required cue.
  Opening preparation runs the required compressed-source contract for the whole
  roster's base/skin/form models and equipped skill-effect GAFs (at most 120 ordered
  roots, one 60-second window). It fetches model and atlas sources only, never decodes
  pixels or uploads textures, and runs roots through a bounded parallel fan-out
  (3–6 desktop, 2–3 Android). Source reads use their own eight-lease lane so a wide
  opening cannot consume the decoded bundles' three leases. There is no optional
  capture-ball group; PVP rarely captures at opening, and an action-time `UseItem`
  still yields its typed ball effect. `source_preparation.rs` owns the phase,
  per-root stage and required-readiness model; the Godot view only renders its
  snapshot. Bag pets are preloaded through one optional source job per pet at a time,
  with success suppression, failure cooldown, battle/opening cancellation and
  post-battle resume.
  Official GAF bodies are stored once by SHA-256. Current metadata is the reference;
  a maintenance pass reclaims unreferenced bodies only outside battle, under an
  exclusive cross-process cache lease and after a quiet window. Manual clear shares
  that lease and refuses with `CacheBusy` instead of deleting under a battle. The host
  reports disk usage over the same three roots and admits the settings action only while
  ready, without a battle lease or an in-flight asset request; starting a battle cancels
  a pending clear. The one-time legacy two-copy cleanup is marker-gated.
  The desktop battle digest shares the same portrait source as the inspector cells:
  visible cells already request `RocoEdgeResourceKey.spirit_icon(portrait_id)` through
  `prepare_asset_image` (`MediaCache::Entry::Image`), and the digest borrows each cell's
  loaded `Texture2D` directly (`RichTextLabel.add_image` + `update_image`). When a side's
  cells are hidden or detached, the digest falls back to the same `prepare_asset_image`
  path without a separate path-keyed texture lane or duplicate pixel projection.
  Bundled `res://` icons resolve directly through Godot's importer.
  Replays additionally carry a shared `CombatReplayResourceManifest` with the exact
  cue positions that use each pet, form, skill effect and ball. The opening loading
  gate fully decodes and uploads the first cue's resources; every later cue runs a
  required gate for its own exact uses before the authored movie starts. A bounded
  optional lookahead warms later cues, and seek/reset retires that queue and re-runs
  the current cue gate. This manifest is replay-only and never widens the live
  decoded forecast.
- `preparation.rs::PreparationBudget` separately admits whole-bundle output before PNG decoding:
  1360 MiB on desktop (optional limited to 680 MiB) and 680 MiB on Android/iOS (optional
  limited to 340 MiB), always leaving 50% capacity for required work and covering the 1.3×
  post-slice shelf-packing bound of one full combat bundle (512 MiB desktop / 256 MiB mobile).
  A cropped bundle reserves its projected bytes (or post-slice bytes when streaming); generic/full
  bundles reserve their existing 256 MiB maximum. Image decoding reserves its existing 64 MiB
  output bound. Credits
  use 1 KiB units, remain owned while preparation runs, and transfer to the already-charged media
  lease at delivery. No producer holds partial output credits while waiting to finish its bundle.
  Decoder/model scratch has one 256 MiB allowance: model parsing reserves that allowance, cropped
  PNG sources reserve 64 MiB, full PNGs 256 MiB, and image preparation 128 MiB. Reserved scratch
  is a declared codec allowance, not a measurement of every allocation inside a decoder/parser.
  Source bodies, upload copies, engine allocations and allocator overhead remain separately
  bounded or additional; neither counter is a hard RSS ceiling. Native exposes output/scratch
  reservation counters separately from actual charged payloads.
  CPU preparation uses at most three lanes and leaves an async worker available for IO;
  the host creates at least two runtime workers even on a single-core device. Model parsing,
  PNG rows, fallback codec reads and quantization share the request's atomic cancellation flag.
  Cancelling an asset sets that flag before aborting its supervised future. Atlas concurrency
  uses borrowed batches of three futures; there are no nested spawned decode tasks to detach.
- Combat preparation uses the native cache's RAII metadata horizon, capped at eight live owners
  with at most twelve aliases per owner. Owners hold logical resource aliases only; the shared
  `MediaCache` remains the only strong bundle owner. This horizon does not add bytes or entries to
  the existing cache budgets, including the scene fallback's 64-entry / 1 GiB limits. A busy
  horizon replacement retains the prior admitted horizon; a refused cache admission keeps only a
  bounded key intent for retry after a consumer release or a later actual-plan forecast.
  A concrete plan registers one next-actor required consumer before optional dispatch. Its
  counted pending delivery may survive cache refusal until the actual read consumes it; later
  actor keys stay metadata and resume from that consumption signal. Compatible plan transfer
  preserves the same immutable delivery. Failure, cancellation, completion, reset and teardown
  retire only the matching plan's consumer, never a successor's. This uses the existing resource
  flight rather than a second strong-reference cache.
  The shared executor's optional `CombatPlaybackSnapshot.future_effect_resources` projects
  unconsumed effect uses. Legacy absence retains the original plan-wide horizon. The adapter
  releases hidden effect bindings after their physical receipts are consumed, while the shared
  horizon protects any later use of the same skill or ball. Preparation remains independent of
  playback admission and never becomes a whole-plan barrier.
  Two image decodes can run concurrently. Permits accompany prepared deliveries
  until the main thread consumes them.
- The root coordinates low-memory and pause handling. First cap new
  deferred UI image work at one outstanding request or upload, retire
  speculative shell and series window work, and release idle game views.
  Then trim the host cache so hidden consumers no longer pin entries.
  Active views and required combat resources keep their leases. Foreground
  resume restores the normal six-image allowance. A warning alone leaves
  speculative work suspended until the next resume.
  Multi-entry admission selects in policy order and removes by descending
  original slot index. This protects active entries when admission spans
  several priority groups. The low-memory sweep classifies slots once.
- The game module starts battle preparation on the post-login `BattleWarmTimer`.
  `BattleWarmup` observes interaction only while a step is pending. It loads one
  dependency per idle interval on the engine thread, then hands the graph to the
  battle slot. That slot alone opts into retaining one parsed `PackedScene`
  across mounts. Each visit builds a fresh stage and releases its observers,
  actors and bindings when unmounted. Session end, low-memory notification,
  application pause and game teardown release the retained scene. Other
  `RocoEdgeViewSlot` instances still consume their prepared scene once.
- A game-owned stage disables its two standalone warm targets before entering
  the tree. The module's two lazy slots use the same authored scenes. One
  8×8 surface warms all nine GAF shaders in separate draws and holds the
  materials until pressure, pause, session end or module teardown. The 1024×256 number surface warms three
  static source-number labels with independent materials, then unmounts
  after its draw. It uses the actual font, mask, shader and opaque non-MSAA
  target that matches the window's premultiplied-alpha blend factors. The
  color target accounts for 1 MiB of logical RGBA8 storage before driver
  overhead. No visible control consumes either texture.
  Early entry takes over from any partial parse. Remaining draws can run
  during visible loading gaps, yielding to GAF uploads. Neither warm target
  participates in combat readiness, actor receipts or feedback slot admission.
  Standalone presenters retain the original one-shot scenes for direct use.
- Each GAF renderer owns eight scene-authored local composition viewports. Their
  `World2D` resources are scene-local; two players must never share a mutable
  offscreen canvas. Ordinary frames leave them disabled. The core media plan
  admits at most 128 draws per pass, 2048 source/generated draws in total, four
  masks per draw and four backdrop copies across the complete plan. Aggregate
  RGBA8 targets and backdrop copies each have a four-Mi-pixel hard budget;
  target dimensions are at most 4096 pixels and blur kernels at most 65 taps.
  The target budget is at most 16 MiB of logical color storage **per renderer**,
  distinct from MediaCache retention, driver/FBO/backdrop storage and process RSS.
  The four-Mi-pixel target budget counts every tracked retained target, not one
  frame's plan: a frame whose per-dimension high-water marks would exceed it
  reclaims unused surfaces to the idle size and resizes active surfaces to that
  frame's bucketed or exact requirement. Surface sizes are therefore not an
  unbounded playback high-water mark.
  The authored pool adds 2065 nodes and eight World2D resources per renderer;
  ownership is fixed even when the surfaces are inactive. Sampling covers source
  texels and current viewport scale, while mask clipping uses all consumers'
  actual bounds. It does not resize the original atlas. Cached passes invalidate
  on content, transforms, filters, sampling density or changed upstream surfaces;
  a backdrop-dependent root draw always reads the current backdrop. Reset,
  cancellation and flat-path handoff disable work and shrink targets to 2x2.
  Both Rust caches and the authored sprites' material/texture references must be
  retired, including hidden slots. Only a real root post-draw receipt releases
  media milestones; offscreen preparation never becomes another combat clock.
- Terminal result effects use two immutable, bundled official PCM resources in
  `Assets/Official/CombatAudio/`, distinct from the remotely loaded combat music below.
  `EffectSoundAll.swf`'s source array and SymbolClass table certify EAudio 11/12 as
  `Combat_win` / `Combat_fail`; the extractor pins the public source and preserves its
  MP3 seek, sample count, channels and rate. `roco-combat-runtime::result_audio` owns
  win/loss/experience cue selection and one latest result-ticket receipt per view.
  `OfficialBattleResult.tscn` owns both one-shot players on `Master`; a still-playing
  channel ignores another start, matching original `SoundControl`. Repeated/older
  same-owner tickets do not replay, hidden prompts defer admission, and hiding,
  clearing, rebinding or exit stops both players. Showing a consumed prompt does not
  replay it. Audio completion never confirms or delays a reward. These fixed scene
  resources contain 513,668 PCM bytes plus WAV/resource overhead; they use Godot's
  authored resource ownership, not a second runtime retention cache, and sit outside
  MediaCache's remote-resource accounting. No pet/skill sound or H5 alias is inferred.
- Verified combat music uses only typed PVP/PVE H5 MP3 resources, each capped at 1 MiB by
  `OfficialH5CombatMusic`. `MediaCache` retains at most two audio entries. A `MediaLease` held
  in the `AudioStreamMP3` metadata counts the compressed source bytes after cache eviction or
  host cache clearing while a player still owns the stream; Stage stop/stream clear followed
  by the last stream-reference release drops that lease. Active streams that cannot enter the
  cache still retain their lease, so two entries / 2 MiB is not an active-audio or process
  memory ceiling.
- Combat music has one optional download permit and one pending delivery slot. It is admitted
  only while fewer than 31 of the 32 host asset requests are in flight, leaving one request
  slot for required assets. Its `OptionalAsset` task threshold reserves three host-task slots
  (ordinary assets reserve two; shutdown reserves none) from the 192 tracked-task capacity.
  A 1 MiB `MediaLease` reservation follows fetched bytes through the queued delivery; the
  main-thread stream lease is charged before that reservation is released. These counters can
  overlap during stream construction. `PackedByteArray`/engine-internal copies, decoded PCM,
  AudioServer/device buffers and object overhead are not separately measured; the 1 GiB
  MediaCache budget remains soft and is not a process-RSS bound.
- Image requests return `RocoEdgePreparedImage`, never a PNG round trip for scene
  backgrounds. Files, SWF extraction and pixel decoding run in supervised host tasks;
  widgets reject superseded request IDs and share cached textures. GPU uploads share
  `media_upload.rs::MediaUploads`' host-wide 8 MiB / 2 ms frame budget with combat and pet
  previews. A pending required combat lease precedes interactive images/previews, which precede
  optional warming (4 MiB / 750 microseconds). Promotion preserves the same lease; cancellation
  and completion release pending priority. One indivisible large image may progress on an empty
  frame. Warm texture bindings spend no upload admission. Shutdown expires old leases, and
  startup creates its admission owner without adopting earlier tokens. Time limits cannot interrupt
  an upload already begun. The runtime host itself retains its single start/stop lifecycle.
- Hidden remote images preserve their immutable resource intent and release prepared/texture
  consumers to MediaCache; showing them borrows retained content or reloads an evicted source.
  Preview capacity refusal retains one latest intent per authored slot and resumes on the native
  capacity signal or host readiness. Hidden/rebound/cleared previews retire that intent.
  Texture-button alpha tests retain one bit per pixel, shared weakly by the source texture while
  consumers are active. Artwork/mode changes, hiding and exit retire old hit references. The
  compact mask reports its payload size separately; engine Bitmap/metadata objects are outside
  MediaCache's model/pixel accounting.
- Static UI art follows the same image owner. `deferred_ui_art.py` projects archived PNGs into
  content-addressed `.png.gzip` payloads and light scene-local CanvasTextures with transparent
  placeholders of the original dimensions. The root observes authored property names, resolves
  each node's actual resource instance, and admits at most two visible image preparations at once.
  Unopened hidden branches retain one wake observer; their leaf observers are bound on first show.
  Hidden pages keep only metadata. Equivalent PNGs share one native image; hiding the last control
  clears its diffuse texture and counted prepared-image consumer. Only MediaCache retains unused
  images. Animation libraries prepare their frame textures with their visible owning control;
  containing resources are scene-local too. Existing shader samplers, initial authored pixel
  composition and theme resource contracts remain eager.
  Packaged bytes are read through `godot_engine::read_godot_ui_image` on the engine main thread (PCK-aware,
  16 MiB compressed cap); supervised workers perform bounded gzip expansion and PNG decode.
  Authored RGBA8 output is charged before decoding and validated against the source dimensions.
  PNG/gzip buffers, decoder scratch, engine upload copies and object overhead are additional;
  these counters still do not bound process RSS. Request IDs, binding generations and account
  epochs retire superseded consumers. Capacity resumes from host completion; errors stay terminal
  until the user closes and reopens the page. Root teardown disconnects visibility observers.
  Application bootstrap starts as the root enters the tree, overlapping authored-child setup;
  native notifications drain only after `_ready` binds their consumers.
  UI payload preparation snapshots the pinned engine's imported RGBA8 pixels offline,
  preserving alpha-edge processing. Build provenance records source/import/pixel identities;
  runtime does not repeat importer work or decode raw archive pixels with different semantics.
- Optional GAF queues retain requests on host backpressure and resume from
  `asset_request_slot_available`. Permanent request rejection remains an error;
  it must not become an automatic retry loop.
- `RocoEdgeRuntimeHost` owns application lifecycle only. Asset cache and GAF bundle work live behind
  separate typed ports, while sharing the same runtime and cache root.
- A GAF bundle is a typed model path plus typed atlas entries. It is never a JSON manifest.
- Native official H5 GAF/PNG bytes come through the shared `H5PetGafAssetCache` and are keyed by
  their verified body SHA-256. Its three permits bound active fetch/returned-asset leases; each
  response has the shared 32 MiB body cap. This is not a total-body or process-memory ceiling:
  a previous verified body can overlap a newly received response, then is released before the
  changed revision is materialized. Cache/store copies, decode scratch and uploaded pixels are
  additional allocations.
  Native bundle preparation drops the model lease after parsing, then fetches and decodes each
  atlas before releasing that atlas lease, so bundles with more than three atlases do not wait
  while retaining every body. Decode scratch and decoded/uploaded pixels remain separate budgets.
- A retained GAF bundle identity includes the projection and the verified model and atlas
  revisions. The path alias is reusable only until the earliest asset revalidation deadline; a
  same-path body update therefore prepares a new bundle identity while existing players retain
  their old bundle lease. Stale aliases remain non-drawable revalidation candidates, evictable
  under pressure when no consumer owns them. Native requests retain the candidate only through
  bounded execution/delivery and send typed identity metadata to workers. Up to three concurrent
  source checks compare every selected model/atlas revision without parsing or decoding pixels;
  unchanged identities renew the same uploaded object. Changed or invalid sources preserve the
  replacement/error path. Diagnostic getters expose the logical model path and verified model /
  atlas SHA-256 values; physical cache filenames are not used as route evidence.
- Verified missing-source repairs use `GafBundleAssetKey::VerifiedFlashRepair`, separately from
  official revisions. Only an exact model-path HTTP 404 selects a complete embedded model/atlas
  bundle; official success, other failures and atlas failures retain their original behavior.
  Source Flash SHA, export revision and every selected body SHA enter identity. Local freshness is
  five minutes, then the original prerequisite is retried. Existing decode admission, pending
  delivery leases, upload budgets and cache ownership also cover local bodies. Native readonly
  embedded payload bytes are additional to the counted decoded/uploaded pixels.
- Source-only Add/Lighten placements are validated on engine-independent models: precomposed
  raster components have no scripts, masks or extra filters, and their rectangles cannot overlap
  within a source group. Actor/preview scenes retain the ordinary renderer. Effect scenes author
  32 composite suffix slots after the original 2048 slots; active draws still total at most 2048.
  A contiguous validated source group shares one backdrop copy. The renderer admits at most four
  copies and four Mi clipped screen pixels per submitted frame, at its current authored transform.
  This preflight bound is not a GPU/process-memory ceiling under arbitrary later scene changes.
  Ordinary frames resolve no suffix slots, load no source shaders and copy no backdrop. Capacity
  or validation failure uses the existing shared failed-media recovery protocol.
- Opening loading begins its preparation horizon from the two actual IDs in
  `CombatReadSnapshot.frontend_preparation` and the shared `gaf/buff/buffEffects/buffEffects.gaf.bin`
  resource. It awaits that shared bundle and its textures first, then both opening actors' full
  `PET_COMBAT` bundles and ready textures before publishing frontend readiness. Those actor nodes
  remain hidden until playback owns APPEAR. A switch destination also needs a ready `PET_COMBAT`
  bundle before it becomes visible; `PET_OPENING` and `PET_SWITCH` are optional warming scopes, not
  readiness for a visible combat actor.
- When a new plan's initial stage excludes a hidden outgoing actor, the presenter resets that
  authored player's Native bundle binding and drops its actor-to-asset binding while retaining the
  scene node slot for later reuse. Releasing the player notifies the resource owner; the next
  horizon drops departed aliases and may retry bounded key-only work. Do not retain hidden bundles
  strongly in the presenter or warm unselected candidates to keep them alive.
- Battle pet scopes (`CombatPet` and `PetEntry`, including replay stage media) and the explicit
  `CombatEffect` projection use RGBA8 (4 Bpp) on desktop to stay on the OpenGL driver's native
  upload path, and RGBA4444 (2 Bpp) on Android/iOS for memory and bandwidth headroom.
  Preview/dedicated-idle, generic GAF and UI image paths retain RGBA8. Combat required reads and
  optional warming select the same effect projection, including pinned Flash repairs, with a
  distinct `combat-effect-rgba4444-v1` content identity.
  Effect preparation keeps original atlas dimensions, UVs, pivots, all movies and frame actions;
  only channel precision changes on mobile (at most 8/255 per channel). No editor-only Image
  compression or GPU-specific codec is required by exported clients.
  The combat pet pixel ceiling is 128M pixels before decoding (512 MiB in desktop RGBA8, 256 MiB
  in mobile RGBA4444); a larger battle pet selects its largest fitting scale in advance, and
  derived-cache inspection admits up to the 1.3× post-slice shelf-packing bound. The
  engine-independent packer crops, area-resamples (alpha-weighted box filter) and quantizes in
  one pass, preserving rendered element size, thin outlines and playback metadata. There is no
  lossless repacking attempt or second PNG decode.
  Each atlas reserves its projected output from that bundle's remaining pixel budget before
  decoding. The original PNG decoder keeps its separate existing allocation limit (64 MiB
  for cropped sources); a nearly full prepared bundle must not shrink that temporary source
  limit to its last few output bytes. Successful preparation charges the exact returned pixel
  bytes; rejection leaves the output ledger unchanged and releases the decode permit.
  Bundle retention and upload admission use `texture_byte_size()`, and GPU upload chooses
  the matching typed pixel format. Original public PNG cache entries are never modified.
- Network and file decoding happen away from the Godot main thread. Only creation and mutation of
  Godot objects return to the main thread.
- Opening roster lookahead is compressed-source work, separate from the selected plan's decoded
  resource forecast. `warm_combat_sources` admits one optional supervised job with at most twelve
  base resources and a 120-second batch deadline. It fetches one source at a time, leaving two of
  the three source-body leases for required work; reset/rebinding cancels its retained request.
  The shared binary codec validates the bounded container and reads source-atlas headers without
  expanding timeline states or decoding PNGs. Per-file limits remain unchanged; the 128 MiB
  per-model source sum is checked after each bounded fetch, so it is not pre-download byte admission.
  `H5PetGafAssetCache::fetch_fresh` retains at most 256 path/hash/deadline records and rechecks stored
  bodies before reuse. It keeps no second body or decoded cache, and a hit never extends the deadline.
  Forced source checks remain distinct; failure/rejected preparation retires the corresponding
  freshness. A changed model revision invalidates sibling freshness before named atlases are reused.
  Source-body/decompression temporaries remain distinct from prepared payloads and scratch credits;
  source freshness does not turn MediaCache retention into a process limit.
- Every asset request has an owner and cancellation token. Late completion for a cancelled or timed
  out request is discarded by the port and cannot accumulate in a result map.

### Official pet definitions and resources

- `pet_definition(id)` is a typed projection of the shared application lookup used by
  Desktop and Headless. `RocoEdgePetDefinitionStatus` distinguishes found, missing and
  unavailable. A running catalog reads the host's current name; the archived pet list
  supplies offline showcase metadata only, never a fallback over a failed live lookup.
- Rust derives the movie resource ID from that same live definition and resolves the
  current resources bundle's named JSON imports, including import versions. Static
  parsing lives in `roco-static-data`; fixed-origin, validated paths and storage live
  in the shared resource cache. Repeated map IDs use the last declaration.
- `cache_gaf_pet_preview_bundle(request_id,id)` selects dedicated idle membership in
  Rust. GDScript reads `bundle.is_dedicated_idle()` to place and play the resulting
  artifact; it does not choose an online route from an archived list.
- GAF models retain empty author labels while excluding them from playback and preview.
  Authored duplicate object names use the final declaration. A missing local mask
  reference draws without that mask, matching the official player; both recoveries
  retain typed notices. Broken display-object references and non-mask targets stay errors.

### System settings

- `system_query_settings` and the eight setting/security mutations are shared
  application commands. `SystemPresentationState` owns the read projection and one
  operation lock through acknowledgement and readback; GDScript retains no preference
  list or security status cache. Failed refresh removes stale mutable selections.
- The source query supplies four basic flags, three display modes and five privacy
  flags. Role/bubble coupling is a domain alternative. Static pets and the account-exit
  control remain authored inactive, matching the official source.
- Security status distinguishes disabled, enabled, recovery waiting and server-certified
  recovery ready. Elapsed display time never promotes waiting into ready. The authored
  timer asks for a server refresh at expiry, and force-disable checks eligibility again
  in the shared application before submitting.
- Inputs clear on accepted submission, dismissal, account change and unbind. Destructive
  force-disable and recovery cancellation use the existing scene-owned confirmation.
  A closed or unbound view cannot reopen itself from an older completion.
- Host/session generation changes discard old system deliveries; code mutations also
  invalidate previous safety-code verification queries. Every task remains in the
  host's existing retained-task registry and bounded shutdown path.

### Quick tools

- `Scenes/RocoEdge.tscn` owns the `Overlays/QuickActionsOverlay` CanvasLayer 90 and the single
  `QuickActions.tscn` view slot, above the battle inspector at layer 80. The independent
  `QuickTools.tres` theme is the user's requested native-control design. Its scroll container
  owns the authored runtime-log action and the reserved empty state for future rows. Actions expose
  availability through their owning presentation; the specified custom design is preserved.
- Control preferences are presentation-only host values. `ControlPreferences` validates two
  distinct physical keys and a finite relative height, migrates schema 1 without replacing its
  inspector binding, and commits schema 2 through backend `PreferencePersistence`. Godot receives
  registered preference DTOs and main-thread signals. An unsuccessful read remains an error;
  an unsuccessful write leaves the previous value and file intact.
- The root supplies scene-owned business confirmations and the active capture panel as input
  priorities. The overlay's typed signal blocks and resets the battle gesture seam. Outside
  dismissal consumes its pointer release, and account change, priority change, viewport resize,
  focus loss, page/surface changes and unbind release pending pointer ownership.
  Ladder panels, storage exchange selection and battle results also take priority;
  shortcut capture cancels when the window loses focus.
- Replay controls register their authored toolbar, collapsed entry and status surface with
  the stage while bound. A contact beginning on those visible surfaces stays with GUI input
  and resets the global inspector gesture; it must not seed its two-finger recognizer before
  the GUI receives the contact. This registration survives combat-host rebinding, releases by
  toolbar identity and holds three scene references, without creating another input listener.
- Layout compensates for viewport stretch in final pixels; Android additionally uses display
  density and safe area. Opening the menu uses authored controls, and all subscriptions disconnect
  on unbind. No gameplay commands or second account/session state machine live in this overlay.

### Runtime logs

- `RuntimeLogStore`, `RuntimeLogRuntime`, and `RuntimeCommand::RuntimeLog*` remain the shared
  RocoAI source of truth. RocoEdge owns only its sink-to-Godot main-thread queue and the currently
  attached backend-log route.
- The process `log` facade can only install one logger and cannot uninstall it. The installed
  `RuntimeLogCapture` therefore holds a `Weak` reference to the host-owned route; that route points
  at the active service store only while the host is alive. Shutdown detaches it after runtime
  shutdown; the normal stop path attempts stream close, detachment and shared host cleanup even
  when one step fails, preserving their aggregated failures.
  One RocoEdge runtime host per process is supported, matching the process-global facade contract.
- The existing shared `runtime-log-pump` owns diagnostic redaction/serialization, journal appends
  and the attached Edge console sink. Producers only retain ordered records and enqueue delivery;
  no storage or console callback runs under the history lock. Automatic-report admission still
  latches the originating login synchronously, before deferred delivery. The dispatch queue has
  4096 entries and a 4 MiB estimated payload budget, plus one active callback of at most 66 KiB.
  It evicts lower-priority items first and preserves already-admitted warning/error observations
  when only critical records remain. Cumulative diagnostic/console omissions appear in exported
  diagnostics and a durable warning; this queue is separate from required business notifications.
  Shutdown closes admission and drains the finite tail through the existing host join/deadline.
  Native blocking file/console system calls themselves are not forcibly interruptible.
  Export flushes an ordered finite barrier off the Godot thread and releases capture metadata
  before reading disk history. The service owns the log-store reference; its capture observer
  does not retain that store, avoiding a store/observer reference cycle. The console writer also
  uses the host's weak route. Existing history (128 MiB), UI delivery (4 MiB) and volatile
  diagnostic journal (4 MiB) budgets remain separate; none is a process RSS ceiling.
- GDScript submits frontend log messages through closed Rust enums and fixed string parameters.
  The Godot adapter records those as shared `Message` records; it does not manufacture a dynamic
  JSON field map. Shared structured event records are projected as typed Godot field objects only
  where the shared runtime already owns that event contract.
- The log panel owns stream visibility: opening the panel opens a shared runtime stream; hiding it
  closes the stream. Snapshot, live batches, historical pages, clear status, and errors cross the
  Godot boundary as registered DTOs and typed signals.
- Opening the shared log store and adopting its stream identity happen under one view lock. Closing,
  reopening or clearing invalidates pending view/page receipts; batches also match the active stream.
  The panel merges opening history with already-delivered live records, observes store revisions
  across clear, and permits one history page request at a time. `RuntimeLogPanel.tscn` owns its
  controls under CanvasLayer 100; the quick menu opens it and the root combines input ownership.

## Migration order

1. GAF player decoder workers have been removed. Prepared bundles arrive through the resource
   port, and playback waits retain scene-owned cancellable deadline timers.
2. Replace `RuntimeHost` and GAF option bags with resource-owning enum states.
3. Introduce typed Rust asset and GAF bundle ports. Remove JSON asset keys and manifests from
   GDScript, then move file and PNG decoding off the main thread. The keys and the manifests are
   done: asset keys cross as `RocoEdgeResourceKey` built by named constructors. Runtime GAF
   decoding belongs to host bundle preparation; only small offline fixtures use the direct importer.
4. Account, Combat, Pet, and Ladder ports now expose typed projections. Combat DTOs and their
   explicit display mapping are generated with `Tools/generate_combat_dtos.py --check`. A model
   field or enum change must update that projection and its fixture coverage in the same change.
5. ~~Remove `RocoEdgeRuntimeHost.dispatch`, JSON notification signals, and the production custom
   command console after the final consumer is gone.~~ Done: the console and the Godot-facing
   `dispatch` are gone, and the last consumer (`check_auth_qr_live.gd`) moved to the typed
   account port. The typed `dispatch_*` helpers in `runtime_host/godot_api.rs` are internal
   implementation of the typed ports, not a generic entry point.
6. Keep the production scene separate from diagnostics using two-tier scene ownership.
   `Scenes/RocoEdge.tscn` composes the login shell and mounts the game module
   (`Scenes/GameRuntime.tscn` through `Runtime/GameRuntimeSlot`) during startup inside the boot
   splash, so the login screen keeps the desktop inspector while the battle, bag, storage,
   recordings, inspector and quick-action scripts never enter the entry's compile graph. The module
   mounts those screens (`OfficialBattle`, `OfficialBag`, `OfficialStorage`, `RecordingPanel`) lazily
   through `RocoEdgeViewSlot` anchors, reclaiming idle hidden slots on pause or session end while
   detaching their `RocoEdgeDeferredUiImages` observers. The shell's on-demand windows reclaim
   their slot as soon as they close (hub and 礼包 leaves go as one screen) instead of staying hidden
   in the tree, and start their scene loads on the loader threads when HOME renders so the first
   open does not decode on the main thread. Structural layouts, frames, buttons, and timers stay
   scene-authored in `.tscn`; dynamic leaf collections (`OfficialBattleFeedback`, `OfficialSkillCard`
   candidate lists) use bounded `RocoEdgeScenePool` instances with mandatory reset on release.
   `Scenes/GafPlayer.tscn` owns its `RocoEdgeGafRenderer`, which allocates sprite, backdrop and
   composition viewport slots on demand within its `2048` / `32` / `8×128` budgets and clears
   textures/masks on `reset_asset()`. Disabled button state is delivered through
   `set_disabled_state`, without a draw hook. Only the fixed resource adapters and Level-2 scene
   infrastructure (`Core/scene_pool.gd`, `Core/view_slot.gd`, `gaf_renderer*.rs`) carry explicit
   audit exceptions; draw/animation/globals waivers remain forbidden everywhere.

During migration, old and new APIs may coexist only while a checked consumer still uses the old API.
New code must use the typed port. An unreferenced compatibility API is deleted rather than retained.

## Verification

The completed migration must satisfy all of the following:

- no `thread::sleep` or completion polling in production RocoEdge code;
- no `JSON.parse_string`, `JSON.stringify`, generic runtime `dispatch`, or JSON payload signal in
  production RocoEdge scripts except the fixed external catalog importer;
- no `serde_json` use in the Godot runtime adapter except an explicitly documented upstream JSON
  importer;
- no live worker handle is dropped during normal shutdown or scene teardown;
- no lifecycle type uses a phase field plus independent optional resources to encode its state;
- Level-1 structural UI stays scene-authored in `.tscn` so a page's aligned geometry is readable
  and verifiable without running it; business views/presenters only wake and bind those nodes.
  Level-2 dynamic nodes (GAF sprites/viewports, pooled leaf cards/feedback, lazy screen slots) are
  allocated only inside the audited infrastructure owners (`RocoEdgeGafRenderer`, `RocoEdgeScenePool`,
  `RocoEdgeViewSlot`) within explicit capacity bounds and clean teardown;
- `cargo test -p rocoedge-gaf`, `cargo test --manifest-path heads/roco_edge/Cargo.toml -p rocoedge`, the Godot checks, and
  `npm run audit:rust-panics` pass;
- `npm run audit:gdscript-lifecycle` passes for production GDScript and Rust Godot
  sources and showcase scripts with zero draw/animation/globals waivers and only the fixed
  infrastructure/resource exceptions; unknown, misplaced and stale exceptions fail.
  Archived reads are checked through `FileAccess`, including non-JSON formats, and an empty
  scan cannot report success. Decoded pixels cannot escape the asset adapter;
- `npm run audit:rocoedge-interfaces` checks literal Host calls, callable references, signal names,
  relay capacity and generated-binding drift. It is a source contract check, not a server probe.
- the affected scene generators pass `--check`, including `Tools/generate_gaf_scenes.py`;
- Desktop and Headless feature builds continue to compile because the shared runtime API is not
  specialized for Godot.

## Authored animation and test scenes

`AnimatedValue.tscn` owns normalized interpolation for dynamic button, HP and loading values.
Scripts supply endpoints and wake its existing player. Loading slides, matching frames and
number feedback timelines are authored animations; no GDScript frame clock or Tween creates
or advances those timelines. `Tools/authored_animation.py` is the shared offline projection
used by scene generators, including inherited skill-card buttons.

Showcases launch their `.tscn` entry and reuse its screens and popups. The presenter test fixture
is projected by the production GAF scene generator with only its player adapter substituted;
actor, effect, weather, feedback and timer topology has one source of truth. Scene tests compare
node identities before and after binding, reopening and reset.
