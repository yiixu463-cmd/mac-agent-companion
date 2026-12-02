# MacAgentCompanion v2 · Mac 刘海真弹窗守卫 & 3D 实时对口型语音桌宠引擎

> **Zero-Audio Blocking MacBook Notch `Allow` Guard + Native macOS 3D (`.vrm` / `.pmx`) Desktop Companion with True 3D Skeletal Outfit Grafting, 60fps WebAudio Vowel Lip-Sync & Local 48kHz MLX Voice Engine**

[![Platform](https://img.shields.io/badge/macOS-13.0%2B-black?logo=apple)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-purple.svg)](./LICENSE)
[![Zero Xcode](https://img.shields.io/badge/Build-Pure%20swiftc-blue)](#quick-start--快速开始)

---

## ✨ What's New in v2.0 / v2.0 核心升级

1. **True Blocking MacBook Notch Card Pop-Down (`notch-guard/agy-watch.py` v2)**:
   - Replaced fire-and-forget `Notification` events (which only lit a tiny dot on the collapsed bar) with held Unix-socket **`PermissionRequest`** connections via `codeisland-bridge` — physically sliding open the full MacBook Notch approval card!
   - Enforces `smartSuppress = false` & `hideInFullscreen = false` so alerts **never** get silently swallowed when you're viewing a browser tab or another chat tab inside Antigravity.
   - **Multi-Session & Browser Subagent Concurrency**: Monitors **all** active conversations and `webview_browser` subagents concurrently (catches Bilibili/Xiaohongshu file-upload & site-access prompts, `ask_question`, out-of-workspace `write_file`/`edit_file`, MCP gates, and `run_command` via exact `language_server` `ps -axww` child-process detection).
   - **0.3s Auto-Collapse + Click-to-Focus**: Closes the held socket within `0.3s` once approved in Antigravity, or brings Antigravity straight to front if you click `Allow` on the Notch card.
2. **Real-Time 60fps 3D Vowel Lip-Sync (`あ/い/う/お` & VRM `aa/ih/ou`)**:
   - WebAudio `AnalyserNode` splits live speech audio into low/mid/high formant bands every frame, driving smooth, syllable-accurate mouth articulation on **both** native `.pmx`/`.vrm` heads and grafted 3D outfit head rigs!
3. **100% Offline 48kHz Apple Silicon MLX Voice Engine (`companion-3d/voice_engine.py`)**:
   - Supports **VoiceDesign** (generate original commercial-safe 48kHz voices from text descriptions via `VoxCPM2-8bit`) or **Bring-Your-Own Reference Audio** locally on Apple Silicon.
   - Zero-latency local voice pack playback (`wardrobe/voices/*.wav`) + live custom-text speech dialog + **`Option (⌥) + Click`** 0ms 1-click mute persisted in `UserDefaults`.

---

## 🏗️ Architecture / 架构概览

```mermaid
flowchart LR
    A["Antigravity Multi-Session Logs + Bridge Hook Log + OS ps -axww"] --> B["notch-guard (agy-watch.py v2)"]
    A --> C["companion-3d (Native AppKit Watcher)"]
    B -->|"Held PermissionRequest Socket (0.3s Auto-Collapse)"| D["MacBook Notch Card (CodeIsland)"]
    C -->|"Debounced State + Decoupled Bubble + Audio Trigger"| E["PassthroughWKWebView (Click-Through)"]
    E --> F["VRM 1.0 Mocap + PMX Grant Reset + 3D Head Grafting + 60fps WebAudio Lip-Sync"]
    G["Local 48kHz MLX Voice Engine (voice_engine.py)"] -->|"BYO-Voice / VoiceDesign WAV"| E
```

### Core 3D Engineering Highlights / 核心技术细节
- **Eliminating MMD `GrantSolver` Limb Spin (`178.9°/frame → 0.09°/frame`)**: Resets non-humanoid MMD deform/twist helper bones (`左足D`, `右足D`, `左ひざD`, `捩`) to `restQ` prior to `grantSolver.update()` every frame.
- **Collision-Free Analytical Cloth Drape**: Deterministic world-gravity sleeve & hair drape with critically-damped turn-rate sway inertia (zero Bullet rigid-body explosion).
- **True 3D Skeletal Outfit Grafting**: Strips `頭`-weighted triangles directly from donor `.pmx` body meshes while preserving the neck cylinder (`首`), then locks the character's Head+Hair+Morph `SkinnedMesh` via bind-pose `(chinMinY, noseMinZ)` 3D anchor alignment.
- **60fps Formant Lip-Sync (`あ/い/う/お` / `aa/ih/ou`)**: Samples FFT energy bands (`180–650Hz` → `お/う`, `750–2250Hz` → `あ`, `2250–4500Hz` → `い`) with crisp `28Hz` mouth smoothing separate from eye-blink morphs.

---

## 🚀 Quick Start / 快速开始

### 1. Silent Blocking Notch `Allow` Guard (Requires [CodeIsland.app](https://github.com/wxtsky/CodeIsland))
```bash
./notch-guard/install-notch-guard.sh
```

### 2. Build & Launch 3D Companion (macOS 13+, Command Line Tools `swiftc`)
```bash
./companion-3d/build.sh
open ./companion-3d/MacAgentCompanion.app
```
> On first build, `build.sh` automatically fetches an open-source sample `.vrm` avatar into `companion-3d/wardrobe/`.

### 3. Generate Your Own 48kHz Offline Voice Pack (Optional, Apple Silicon MLX)
```bash
pip install mlx-audio scipy numpy
python3 ./companion-3d/voice_engine.py --pack --out-dir ./companion-3d/wardrobe/voices
```
> Or drop your own `.wav` clips (`greet.wav`, `poke1.wav`, `poke2.wav`, `outfit.wav`, `approval.wav`, `completed.wav`) into `companion-3d/wardrobe/voices/`.

### 4. Mouse & Trackpad Controls / 快捷操作
- **Single-Click**: Motion-capture reaction + voice line with 60fps 3D lip-sync
- **Double-Click**: Cycle between characters in `wardrobe/`
- **`Shift` + Click**: Cycle true 3D grafted outfits
- **`Option (⌥)` + Click**: Instant 0ms Mute / Unmute (persisted across reboots)
- **Two-Finger Horizontal Scroll** (or `Option` + Drag): 360° smooth orbit rotation
- **Two-Finger Vertical Scroll**: Smooth window resize (`170px – 430px`)

---

## 📜 License & Asset Compliance / 版权与合规声明
- Source code is licensed under [MIT](./LICENSE).
- Bundled JS libraries: [Three.js](https://github.com/mrdoob/three.js) (MIT) and [@pixiv/three-vrm](https://github.com/pixiv/three-vrm) (MIT).
- **No copyrighted third-party 3D models (`.pmx`) or voice-actor audio files are included in this repository.** All models and voice packs are Bring-Your-Own-Assets (`wardrobe/`). When using third-party models or voices locally, please strictly respect the original IP holders' guidelines and personality/voice rights.
