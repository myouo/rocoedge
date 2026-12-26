# RocoEdge — 开源前端架构与 GAF 5 动画引擎

[English](README.md) | **简体中文**

[![License: MIT OR Apache-2.0](https://img.shields.io/badge/license-MIT%20OR%20Apache--2.0-blue.svg)](LICENSE-MIT)

本项目是 **RocoEdge** 的去后端、无游戏资产开源版本，涵盖基于 **Godot 4 + Rust GDExtension** 的完整客户端前端架构源码、**GAF 5** 动画解析与多 Pass 离屏合成渲染引擎、**SWF → GAF 5** 烘焙工具链，以及配套的 Godot 4 工程治理工具。

> **定位与边界说明**
>
> - **可独立编译与测试的部分**：三个 Rust crate（`rocoedge-gaf`、`roco-swf-bake`、`rocoedge-godot-gaf`）以及 Python SWF → GAF 转换驱动（`scripts/swf-to-gaf.py`）完全独立，不依赖任何游戏素材或后端服务，克隆后即可直接 `cargo test` 与使用。
> - **作为前端框架参考公开的部分**：`godot/` 下完整公开了 RocoEdge 客户端的前端代码骨架（`330+` 份强类型 GDScript、`185` 个授权 `.tscn` 场景、`24` 套主题、`24` 个自定义着色器），便于开发者直接阅读完整的分层架构、节点所有权模型与 UI 工程实践。**该 Godot 工程刻意不可作为游戏客户端直接运行**：所有官方／第三方美术、音频、字体素材以及私有后端／协议／鉴权宿主（`RocoEdgeRuntimeHost`）均已彻底移除。

---

## 架构总览

```text
┌─────────────────────────────────────────────────────────────────────────┐
│ Godot 4 表现层 (godot/)                                                 │
│                                                                         │
│  Scenes/ (185 个 .tscn) ── Level-1 结构锚点与授权预制件                  │
│  Scripts/ (330+ 个 .gd) ── 端到端强类型 View / Presenter / Rules        │
│    ├── Core/            ── Level-2 受管动态节点基础设施（ScenePool、     │
│    │                       ViewSlot、RootBackChain、强类型 Port）        │
│    ├── 战斗舞台         ── GAF 播放驱动、资源预热地平线、飘字对象池、    │
│    │                       Flash / H5 双模式战斗 HUD 与布局编辑器       │
│    ├── 战斗透视         ── 桌面端 / 移动端统一透视布局与战报瀑布流       │
│    └── 各业务视图       ── 主界面、背包、仓库、图鉴、天梯、录像回放等    │
│  Assets/Shaders/        ── 9 个 GAF 混合/合成着色器 + 15 个 UI 着色器   │
│  Themes/                ── 24 套桌面/移动明暗主题资源                    │
└───────────────────────────────┬─────────────────────────────────────────┘
                                │ 强类型 Godot DTO 与代次守卫信号
                                │ (rocoedge_host_binding.gd，零 JSON 协议)
                                ▼
┌─────────────────────────────────────────────────────────────────────────┐
│ Rust GDExtension 与引擎层 (crates/)                                     │
│                                                                         │
│  crates/rocoedge-godot-gaf ── RocoEdgeGafPlayer、RocoEdgeGafRenderer、  │
│                               多 Pass SubViewport 离屏合成器、          │
│                               MediaCache、DeviceMemoryTier、            │
│                               PreparationBudget 与 GPU 上传控制器       │
│  crates/rocoedge-gaf       ── 引擎无关 GAF 5 二进制解析、时间轴求值、    │
│                               合成规划、可渲染性预检与播放状态机        │
│  crates/roco-swf-bake      ── 源码驱动 SWF → GAF 5 编译器、             │
│                               MaxRects 图集打包与滤镜离线烘焙           │
└─────────────────────────────────────────────────────────────────────────┘
```

### 值得参考的工程设计

1. **分级节点所有权模型（Two-Tier Scene Ownership）**（详见 [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)）：
   - **Level 1**：所有静态布局、窗口锚点、计时器与固定动画轨道由 `.tscn` 场景声明；业务脚本严格禁止调用 `Node.new()`、`instantiate()`、`add_child()`、`queue_free()` 或 `_draw()`。
   - **Level 2**：所有有界动态节点的创建与回收集中在三个受审计的基础设施中：[`RocoEdgeScenePool`](godot/Scripts/Core/scene_pool.gd)、[`RocoEdgeViewSlot`](godot/Scripts/Core/view_slot.gd) 与原生 [`RocoEdgeGafRenderer`](crates/rocoedge-godot-gaf/src/gaf/gaf_renderer.rs)。
2. **登录与主模块编译图拆分**：
   - 登录入口（`rocoedge_root.gd`）不静态引用任何重型游戏页面；仅在进入会话后通过 `RocoEdgeViewSlot` 懒挂载 `Scenes/GameRuntime.tscn`，双方经由 `RocoEdgeGameRuntimeContract` 解耦，显著缩短冷启动耗时。
3. **端到端强类型 GDScript 与生命周期审计门禁**（`tools/`）：
   - `audit_gdscript_static_types.py`：强制全链路静态类型（除带注释的外部动态边界外，拒绝裸 `Array` / `Dictionary`）。
   - `audit_gdscript_lifecycle.mjs`：自动拦截业务脚本中的动态建节点、`_draw()` 及进程级 `static var` 状态泄漏。
4. **延迟 GPU 压缩 UI 图集管线**（`tools/deferred_ui_art.py`、`tools/ui-art-payloads.mjs`、`godot/Scripts/deferred_ui_images.gd`、`godot/addons/rocoedge_resources/`）：
   - 隐藏页面的重型贴图在场景中以轻量场景本地占位资源存在，仅在控件真正可见时按内容哈希加载预压缩 GPU 块纹理（`.uibc7` / `.uiastc` RUIT 容器），隐藏后归还 `MediaCache` 统一管理，并通过导出插件剔除多余原图。
5. **高保真 GAF 5 引擎与多 Pass 合成**（`crates/rocoedge-gaf`、`crates/rocoedge-godot-gaf`）：
   - 支持嵌套 MovieClip、基于 `RenderingServer.frame_post_draw` 的真实绘制回执与帧事件确认、多遮罩、模糊／颜色矩阵滤镜、帧预算可渲染性预检，以及 Flash 源混合模式（`Add`、`Lighten`、`HardLight`、`Multiply`、`Screen`、`Overlay`）。
   - 内置按帧预算准入的 GPU 上传调度（`RocoEdgeMediaUpload`：必需资源 8 MiB / 2 ms，可选预热 4 MiB / 750 µs）、设备内存分级（`DeviceMemoryTier`）与大纹理分片／RGBA4444 量化，兼顾桌面端与移动端流畅度。

---

## 仓库目录导览

| 目录 | 说明 | 是否可独立构建 |
| --- | --- | --- |
| [`crates/rocoedge-gaf`](crates/rocoedge-gaf) | 引擎无关 Rust **GAF 5** 二进制解析器、时间轴求值器、合成规划、可渲染性预检与播放控制器 | 可独立构建与测试（`cargo test`） |
| [`crates/roco-swf-bake`](crates/roco-swf-bake) | 源码驱动 **SWF → GAF 5** 编译器、MaxRects 图集打包、源混合预合成与离线滤镜烘焙（库 + CLI） | 可独立构建与测试（`cargo test`） |
| [`crates/rocoedge-godot-gaf`](crates/rocoedge-godot-gaf) | **Godot 4 GDExtension**（`godot` 0.5.5，API 4.7）：GAF 播放器、多 Pass 合成渲染器、设备内存分级与媒体预算层 | 可独立构建与测试 |
| [`godot/Scripts`](godot/Scripts) | 完整 RocoEdge Godot 4 前端脚本（`330+` 份强类型 `.gd`） | 前端架构参考 |
| [`godot/Scenes`](godot/Scenes) | 完整授权场景树（`185` 个 `.tscn`，不含官方美术素材） | 前端架构参考 |
| [`godot/Assets/Shaders`](godot/Assets/Shaders) | 全部 `24` 个自定义着色器（9 个 GAF 混合／合成着色器 + 15 个 UI 计量条／遮罩／特效着色器） | 可直接复用 |
| [`godot/Themes`](godot/Themes) | 全部 `24` 套桌面／移动端明暗主题资源 | 可直接复用 |
| [`godot/addons/rocoedge_resources`](godot/addons/rocoedge_resources) | 导出阶段自动剔除退役／仅构建期贴图的 Godot 导出插件 | 可直接复用 |
| [`tools/`](tools) | GDScript 静态类型与生命周期审计器、延迟 UI 图管线、Windows 静态 CRT 导入检查器、PCK 校验与 Godot 测试驱动 | 工程治理参考 |
| [`scripts/swf-to-gaf.py`](scripts/swf-to-gaf.py) | 端到端 SWF → GAF 5 驱动（调度 FFDec + `resvg` + `roco-swf-bake`） | 可直接运行与测试 |
| [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) | 详细的客户端架构边界、线程调度、内存账目与战斗播放机契约文档 | 架构文档 |

---

## 快速开始（独立 Rust 引擎与工具链）

### 1. 编译并运行全部 Rust 单元测试与合成集成测试

```bash
cargo check --workspace --all-targets
cargo test --workspace
```

### 2. 编译 Godot 4 GDExtension 动态库

```bash
cargo build -p rocoedge-godot-gaf --release
```

如需将 GAF 5 引擎集成到你自己的 Godot 4 项目中，可将编译产物（`librocoedge_godot_gaf.so` / `.dylib` / `rocoedge_godot_gaf.dll`）放入 `godot/bin/<platform>/`，并参考 `godot/rocoedge_gaf.gdextension`、`godot/Scenes/GafPlayer.tscn` 与 `godot/Assets/Shaders/gaf*.gdshader`。

### 3. 运行 SWF → GAF 驱动测试与命令行转换

```bash
python3 -m unittest discover -s crates/roco-swf-bake/tests -p 'test_*.py' -v
```

将本地 SWF 烘焙为 GAF 5 二进制 + 无损 PNG 图集（需 Python 3.11+、Rust、Java、FFDec 26.3.0 与 `resvg` 0.48.1，固定校验哈希见 `scripts/swf-bake-tools.json`）：

```bash
python3 scripts/swf-to-gaf.py \
  --input /path/to/animation.swf \
  --ffdec /path/to/ffdec_26.3.0/ffdec.jar \
  --output ./out/animation \
  --name animation

cargo run --locked -p roco-swf-bake -- verify ./out/animation
```

---

## 开源协议

本项目采用 Rust 生态标准双许可，你可任选其一遵守：

- Apache License, Version 2.0（[LICENSE-APACHE](LICENSE-APACHE)）
- MIT License（[LICENSE-MIT](LICENSE-MIT)）
