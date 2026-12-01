# MacAgentCompanion · Mac 刘海静默授权守卫 & 原生 3D 动捕桌宠引擎

> **Silent MacBook Notch `Allow` Guard + Zero-Xcode Native macOS 3D (`.vrm` / `.pmx`) Desktop Companion with True 3D Skeletal Outfit Grafting**

[![Platform](https://img.shields.io/badge/macOS-13.0%2B-black?logo=apple)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-purple.svg)](./LICENSE)
[![Zero Xcode](https://img.shields.io/badge/Build-Pure%20swiftc-blue)](#quick-start--快速开始)

---

## ✨ Why This Exists / 为什么做这个？

When running AI coding agents (Google Antigravity, Claude Code, Codex) in the background while watching videos or browsing, two things drive developers crazy:
1. **Missed `Allow` Prompts vs. Notification Spam**: Existing notch/hook plugins either chime & pop up on every routine auto-approved step, or stay stuck on *"Pending"* even after you click `Allow`.
2. **Rigid or Glitchy Desktop Companions**: Bridging **VRM 1.0 human motion-capture (`.vrma`)** onto **MMD (`.pmx`)** models normally explodes in two ways — Bullet rigid-body capsules convulse at 60–120Hz due to zero damping & thigh-skirt overlap, and MMD's `GrantSolver` (`付与骨`) accumulates `quaternion.multiply()` every frame (`178.9°/frame` limb spinning).

This repo packages both solutions cleanly in ~3.5 MB with **zero Xcode project bloat**:

| Module | What It Does |
| :--- | :--- |
| **`notch-guard/`** | **100% Silent MacBook Notch Guard** (bridges to [CodeIsland](https://github.com/wxtsky/CodeIsland)). Cross-checks transcript wait duration against macOS `ps` process table & background task logs. Zero alerts on auto-approved commands; expands silently **only** when genuinely blocked on `Allow` / question prompts, and clears within **0.5s** once clicked. |
| **`companion-3d/`** | **Native AppKit Click-Through Floating Panel + Three.js 3D Engine**. Supports both `.vrm` and `.pmx` models, 51-bone VRM 1.0 motion-capture retargeting (`0.09°/frame` measured smoothness), analytical collision-free sleeve/hair gravity drape, live IDE state bubbles, and **True 3D Skeletal Head-on-Body Outfit Grafting**. |

---

## 🏗️ Architecture / 架构概览

```mermaid
flowchart LR
    A["Antigravity / AI Agent Logs & OS ps Table"] --> B["notch-guard (agy-watch.py)"]
    A --> C["companion-3d (Swift Background Watcher)"]
    B -->|"Only on genuine Allow block (0.5s auto-clear)"| D["MacBook Notch (CodeIsland)"]
    C -->|"Debounced State + Decoupled Bubble Text"| E["PassthroughWKWebView (Click-Through)"]
    E --> F["VRM 1.0 Mocap + PMX Grant Reset + Analytical Silk Drape + 3D Head Grafting"]
```

### Key 3D Engineering Highlights / 核心技术细节
- **Eliminating MMD `GrantSolver` Limb Spin (`178.9°/frame → 0.09°/frame`)**: `VRMHumanoid` updates the 51 humanoid bones while `GrantSolver.addGrantRotation` multiplies onto MMD deform/twist helper bones (`左足D`, `右足D`, `左ひざD`, `捩`). Resetting non-humanoid grant targets to `restQ` prior to `grantSolver.update()` eliminates 60Hz rotational accumulation.
- **Collision-Free Analytical Cloth Drape**: Replaces unstable zero-damping Bullet rigid-body skirt/thigh capsule collisions with deterministic world-gravity vector alignment + critically-damped turn-rate sway inertia.
- **True 3D Outfit Grafting (Not Texture Recoloring!)**: Strips `頭`-weighted triangles (face, hair, hats, and donor ears sharing body skin material slots) directly from the donor outfit `.pmx` index buffer while preserving the neck cylinder (`首`), then locks the base character's authentic 3D Head+Hair+Morph `SkinnedMesh` onto the outfit body's animated `頭` bone via bind-pose `(chinMinY, noseMinZ)` 3D anchor alignment.
- **Pixel-Accurate Click-Through**: `PassthroughWKWebView` projects the live 3D bounding box into normalized window space at 5Hz so transparent pixels around the character pass mouse clicks straight through to underlying windows.

---

## 🚀 Quick Start / 快速开始

### 1. Silent Notch `Allow` Guard (Optional, requires [CodeIsland.app](https://github.com/wxtsky/CodeIsland))
```bash
./notch-guard/install-notch-guard.sh
```

### 2. Build & Launch 3D Companion (macOS 13+, Command Line Tools `swiftc`)
```bash
./companion-3d/build.sh
open ./companion-3d/MacAgentCompanion.app
```
> On first build, `build.sh` automatically downloads an open-source sample `.vrm` avatar into `companion-3d/wardrobe/` so it works out of the box.

### 3. Bring Your Own `.vrm` / `.pmx` Models & 3D Outfits / 导入任意模型与换装
- **Drag & Drop**: Drop any `.vrm` file or `.pmx` folder (with its textures) into `companion-3d/wardrobe/`, or right-click the companion → **➕ 导入模型**.
- **Interactions**:
  - **Single-Click**: Instant motion-capture reaction (`Goodbye`, `Blush`, `Jump`)
  - **Double-Click**: Cycle between characters in `wardrobe/`
  - **`Shift` + Click**: Cycle true 3D grafted outfits (see [`companion-3d/wardrobe/wardrobe.example.json`](./companion-3d/wardrobe/wardrobe.example.json))
  - **Two-Finger Horizontal Scroll** (or `Option` + Drag): 360° smooth orbit rotation
  - **Two-Finger Vertical Scroll**: Smooth window resize (`170px – 430px`)

---

## 📜 Credits & License
- Code licensed under [MIT](./LICENSE).
- Bundled JS libraries: [Three.js](https://github.com/mrdoob/three.js) (MIT) and [@pixiv/three-vrm](https://github.com/pixiv/three-vrm) (MIT).
- Sample motion-capture `.vrma` clips from open VRM animation repositories (`tk256ailab/vrm-viewer`, `kazakago/cc-mascot`).
- **Note on Third-Party Character Models**: No copyrighted game character `.pmx` assets are included in this repository. Please respect the terms of use of respective IP holders (e.g., HoYoverse MMD fan-work guidelines) when loading your own local `.pmx` / `.vrm` models.
