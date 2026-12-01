# 👗 3D Wardrobe (`wardrobe/`)

Drop **any `.vrm` file** or **`.pmx` folder (including its `tex/` texture subfolder)** directly into this directory!

## Mode 1: Zero-Config Drag & Drop
- Put any `*.vrm` or `my_character/*.pmx` inside `wardrobe/`.
- The companion automatically scans `wardrobe/` on startup and lists every model in the right-click menu (**double-click** the character on screen to cycle between models!).

## Mode 2: True 3D Head-Grafting Outfit Swapping (`Shift + Click`)
Want a `.pmx` character to wear **completely different 3D `.pmx` outfit bodies** (Qipao, JK uniform, Maid dress, Evening gown, Suit) with automatic skeletal head-weight surgery and sub-millimeter chin/nose alignment?
1. Copy `wardrobe.example.json` to `wardrobe.json`.
2. Point `pmx` to your base character `.pmx`, list its head/hair material names in `headMats`, and add any donor `.pmx` outfit bodies under `outfits`.
3. Hold **`Shift` + Left-Click** on the character to swap 3D outfits in `0ms`!
