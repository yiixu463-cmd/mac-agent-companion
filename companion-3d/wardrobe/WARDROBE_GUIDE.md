# 👗 3D 衣柜目录使用说明（`wardrobe/`）

直接把**任意 `.vrm` 文件**或 **`.pmx` 角色文件夹（含 `tex/` 贴图子目录）**拖入本目录即可自动加载！

## 模式一：零配置拖放即用
- 将任意 `*.vrm` 文件或 `你的角色名/*.pmx` 文件夹放入 `wardrobe/`。
- 启动桌宠后会自动扫描 `wardrobe/` 并将所有模型列入右键菜单（直接**双击桌面上的角色**即可快速循环切换模型）。

## 模式二：真 3D 骨骼嫁接换装（`Shift + 单击` 秒换衣服）
想让同一个 `.pmx` 角色一键换穿**多套完全不同的真 3D `.pmx` 服装**（旗袍、制服、礼服、西装等），并自动完成头部三角面剥离与亚毫米级下巴/鼻尖对位？
1. 将 `wardrobe.example.json` 复制为 `wardrobe.json`。
2. 在 `pmx` 字段填好基础角色 `.pmx` 路径，在 `headMats` 填入头部/头发材质名，并在 `outfits` 中添加任意服装 `.pmx`。
3. 在桌面上按住 **`Shift` + 鼠标左键单击**角色，即可 `0ms` 切换真 3D 服装！

## 语音包目录（`wardrobe/voices/`）
- 在 `wardrobe/voices/` 中放入以下任意 `.wav` 文件（或运行 `python3 voice_engine.py --pack --out-dir ./wardrobe/voices` 自动离线生成）：
  - `greet.wav`（切人/唤醒问候）
  - `poke1.wav` / `poke2.wav`（单击互动回应）
  - `outfit.wav`（换装台词）
  - `approval.wav`（等待授权提醒）
  - `completed.wav`（任务完成播报）
