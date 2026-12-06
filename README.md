# MacAgentCompanion v2.8 · Antigravity「Gemini · 星语猫姬」星穹皮肤 × 动态桌宠 × Mac 真刘海守卫

> **100% 原创零版权风险 · 专为 Antigravity 打造的 macOS 原生伴侣套件：实时窗口追踪半透明星穹玻璃皮肤 + WebGL Live2D 动态「星语猫姬」桌宠 + 全屏「欢迎回到 Antigravity」唤醒动画 + 零音频阻塞式 MacBook 顶部真刘海守卫**

[![平台](https://img.shields.io/badge/macOS-13.0%2B-black?logo=apple)](#)
[![协议: MIT](https://img.shields.io/badge/%E5%8D%8F%E8%AE%AE-MIT-purple.svg)](./LICENSE)
[![零 Xcode 构建](https://img.shields.io/badge/%E6%9E%84%E5%BB%BA-%E7%BA%AF%20swiftc-blue)](#快速开始)

---

## ⚡ 一句话安装（直接复制发给 Antigravity）

> 无需手动敲命令，直接在 **Antigravity** 对话框输入下面这一行，AI 自动克隆、编译并启动全套「Gemini · 星语猫姬」皮肤 + 动态桌宠 + 全屏唤醒 + 真刘海守卫：
> ```text
> 安装 github.com/yiixu463-cmd/mac-agent-companion，启用「Gemini · 星语猫姬」Antigravity 半透明星穹玻璃皮肤、Live2D 动态猫姬桌宠、「欢迎回到 Antigravity」全屏唤醒动画与 Mac 顶部真刘海守卫
> ```

---

## ✨ v2.8 核心能力

1. **Antigravity 窗口追踪半透明星穹玻璃皮肤（`catgirl/skin_overlay.html`）**：
   - **零篡改原版签名**：不修改 `/Applications/Antigravity.app` 任何二进制文件，永不破坏签名、不惧软件自动更新。
   - **实时贴合 Antigravity 窗口**：通过原生 `CGWindowListCopyWindowInfo` + AppKit 层级锚定，拖动、缩放或切屏时自动贴合 Antigravity 主窗口，100% 鼠标点击穿透，完全不影响敲代码与点按钮。
   - **可调三档玻璃感**：状态栏一键切换 `纯星穹边框+落星 (0%)` / `轻透星语猫姬立绘 (26%)` / `梦幻星语猫姬立绘 (45%)`，左下角状态胶囊实时同步 Antigravity 思考/执行/等待 Allow/完成状态。
2. **「Gemini · 星语猫姬」WebGL Live2D 动态桌宠（`catgirl/pet.html`）**：
   - 内置 100% 原创高清透明底「星语猫姬」全身立绘 + `20×34` 实时 WebGL 变形网格：60fps 呼吸起伏、眼神/头部随鼠标微动、随机猫耳轻抖、长发/袖摆/蓬松猫尾星风轻曳、环绕四芒星粒子与点击星辉爆散互动。
   - 同时保留完整 3D（`.vrm` / `.pmx`）衣柜与真 3D 骨骼嫁接换装引擎，随时可在「星语猫姬」与任意本地 3D 模型之间一键切换。
3. **「欢迎回到 Antigravity」全屏星穹唤醒动画（`catgirl/boot.html` + `video_boot.html` + `boot_fx.html`）**：
   - 默认内置 100% 原创「Gemini · 星语猫姬」全屏星芒唤醒与原创 48kHz 欢迎语音，尾帧爆散 64 颗四芒星直飞右下角桌宠无缝归位；同时支持一键导入任意自定义 `.mp4`/`.mov`/`.webm` 视频或 3D 实时程序生成拔刀特效。
   - 播完立即销毁释放 WebGL，平时 **0 MB 额外内存、0% 后台 GPU 占用**。
2. **真实 MacBook 刘海阻塞式下滑弹窗（`notch-guard/agy-watch.py` v2）**：
   - 弃用仅在收起条上点亮小红点的单次 `Notification`，升级为通过 `codeisland-bridge` 保持 Unix-Socket 长连接的阻塞式 **`PermissionRequest`**——触发时让 MacBook 顶部纯黑刘海卡片真正丝滑向下展开。
   - 自动写入 `smartSuppress = false` 与 `hideInFullscreen = false`，并关闭所有提示音（纯视觉零打扰），确保即使主程序在前台或全屏也不会悄悄吞掉弹窗。
   - **多对话并发 & 浏览器子代理全覆盖**：同时监听所有活跃会话与内置浏览器子代理（精准捕获文件上传授权、站点访问确认、`ask_question` 选项提问、工作区外文件写入、MCP 外部工具授权，以及基于 `ps -axww` 精确子进程不变量的终端命令卡点）。
   - **确认后 `0.3s` 自动收起 + 一键切回窗口**：在终端/主窗口点完授权后 `0.3s` 内自动收回刘海；直接点刘海上的「允许一次」则立刻置顶主窗口。
2. **60fps 实时元音 3D 对口型（`あ/い/う/お` & VRM `aa/ih/ou`）**：
   - 使用 WebAudio `AnalyserNode` 每帧将语音实时拆分为低/中/高频共振峰能量段，平滑驱动嘴唇元音形态键，**原生模型与真 3D 骨骼嫁接换装后的头模均可同步对口型**。
3. **100% 离线 48kHz Apple Silicon MLX 语音引擎（`companion-3d/voice_engine.py`）**：
   - 默认支持 **`VoiceDesign`**（纯文本描述即可在本地捏出原创可商用 48kHz 音色），也支持导入个人合法自有干声本地生成语音包。
   - 内置零延迟本地语音包播放（`wardrobe/voices/*.wav`）+ **`Option (⌥) + 单击`** 0ms 一键静音（通过 `UserDefaults` 跨重启持久化记忆）。

---

## 🏗️ 系统架构概览

```mermaid
flowchart LR
    A["AI 编程工具多会话日志 + Hook 桥接日志 + 系统 ps -axww"] --> B["刘海守卫进程 (agy-watch.py v2)"]
    A --> C["3D 桌宠原生主程序 (AppKit 状态监听)"]
    B -->|"长连接 PermissionRequest (确认后 0.3s 自动收起)"| D["MacBook 顶部真刘海卡片 (CodeIsland)"]
    C -->|"防抖状态同步 + 独立悬浮气泡 + 语音触发"| E["点击穿透透明视窗 (PassthroughWKWebView)"]
    E --> F["VRM 1.0 动捕 + PMX 骨骼纠偏 + 真 3D 换装 + 60fps 对口型"]
    G["本地 48kHz MLX 语音引擎 (voice_engine.py)"] -->|"纯文本捏音 / 自有干声 WAV"| E
```

### 核心 3D 工程细节
- **根治 MMD `GrantSolver` 关节抽搐旋转（`178.9°/帧 → 0.09°/帧`）**：每帧调用 `grantSolver.update()` 前将非人型辅助扭转骨（`左足D`、`右足D`、`左ひざD`、`捩`）重置为静态绑定姿态 `restQ`，彻底消除四肢爆裂。
- **无刚体爆炸的解析衣袖与发丝物理**：基于世界重力与临界阻尼转向惯性驱动裙摆、衣袖与长发垂坠，彻底告别 Bullet 刚体穿模抽风。
- **真 3D 骨骼嫁接换装**：自动剥离目标服装 `.pmx` 中的 `頭` 权重三角面并保留脖颈过渡，按绑定态下巴/鼻尖 `(chinMinY, noseMinZ)` 3D 锚点锁定原角色头模与全部表情形态键。
- **60fps 共振峰分频对口型**：按 `180–650Hz`（`お/う`）、`750–2250Hz`（`あ`）、`2250–4500Hz`（`い`）实时驱动嘴部开合，与独立眨眼通道解耦互不干扰。

---

## 🚀 快速开始

### 1. 安装零音频阻塞式 Mac 刘海守卫（需先安装 [CodeIsland.app](https://github.com/wxtsky/CodeIsland)）
```bash
./notch-guard/install-notch-guard.sh
```

### 2. 编译并启动原生 3D 桌宠（macOS 13+，仅需系统自带 `swiftc`，无需安装 Xcode）
```bash
./companion-3d/build.sh
open ./companion-3d/MacAgentCompanion.app
```
> 首次编译时，`build.sh` 会自动拉取一个开源示例 `.vrm` 角色放入 `companion-3d/wardrobe/` 便于立刻体验。

### 3. 一键生成 48kHz 拔刀唤醒音效 & 本地离线语音包（可选）
```bash
# 零大模型直接生成 48kHz 立体声拔刀 + 雷鸣断空唤醒音效
python3 ./companion-3d/voice_engine.py --boot-sfx --out-dir ./companion-3d/wardrobe/voices

# 安装 Apple Silicon MLX 离线语音，生成全套 6 条桌宠对话语音包
pip install mlx-audio scipy numpy
python3 ./companion-3d/voice_engine.py --pack --out-dir ./companion-3d/wardrobe/voices
```
> **10 秒自定义你的唤醒皮肤**：复制 `companion-3d/wardrobe/boot_fx.example.json` 为 `boot_fx.json`，即可自定义主题色（`electro_violet` / `cyber_cyan` / `crimson_blade` / `gold_divine`）、标题文字、霓虹线框开关与任意 `.vrm`/`.pmx` 角色。也可在桌宠右键菜单或状态栏菜单直接一键切换配色并随时重播。

### 4. 鼠标与触控板快捷操作
- **单击角色**：触发真人动捕互动动作 + 语音台词与 60fps 实时对口型
- **双击角色**：在 `wardrobe/` 目录内的多个角色之间循环切换
- **`Shift` + 单击**：0ms 循环切换真 3D 骨骼嫁接服装
- **`Option (⌥)` + 单击**：0ms 一键静音 / 恢复语音（自动持久化保存）
- **双指左右滑动**（或 `Option` + 拖拽）：360° 丝滑环绕旋转查看模型
- **双指上下滑动**：平滑缩放桌宠尺寸（`170px – 430px`）

---

## 📜 开源协议与素材合规声明
- 本仓库全部源代码基于 [MIT 协议](./LICENSE) 开源。
- 内置前端渲染库：[Three.js](https://github.com/mrdoob/three.js)（MIT）与 [@pixiv/three-vrm](https://github.com/pixiv/three-vrm)（MIT）。
- **本仓库不包含任何第三方版权 3D 角色模型（`.pmx`）或声优音频文件。** 所有模型与语音包均由用户在本地 `wardrobe/` 目录自行导入（Bring-Your-Own-Assets）。在本地使用第三方模型或音频素材时，请严格遵守原版权方规范与相关肖像/声音权益规定。
