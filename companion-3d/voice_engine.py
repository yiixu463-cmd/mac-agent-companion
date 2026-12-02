#!/usr/bin/env python3
"""
Local 48kHz Apple Silicon MLX Voice Pack Generator for MacAgentCompanion (MIT License).

Supports TWO legal, 100% offline modes on Apple Silicon via `mlx-audio` + `VoxCPM2-8bit`:
1. Zero-Reference VoiceDesign (Default — 100% original commercial-safe synthesized timbre from text prompt):
   python3 voice_engine.py --pack --out-dir ./wardrobe/voices
2. Bring-Your-Own Reference Audio (Local personal voice cloning using your own legally owned 5-10s dry WAV):
   python3 voice_engine.py --pack --ref-audio my_voice.wav --ref-text "Exact transcript of ref audio." --out-dir ./wardrobe/voices
3. Live Single-Line Custom Synthesis (invoked by the companion menu "Speak custom line..."):
   python3 voice_engine.py --text "Task complete, come take a look." --out /tmp/mac_companion_custom.wav

Install dependency:
   pip install mlx-audio scipy numpy
Set MAC_COMPANION_TTS_MODEL env var to override the local or HuggingFace model repo
(default: mlx-community/VoxCPM2-8bit).
"""
import argparse
import os
import time
import numpy as np
from scipy.io import wavfile
from mlx_audio.tts.utils import load_model

DEFAULT_MODEL = os.environ.get("MAC_COMPANION_TTS_MODEL", "mlx-community/VoxCPM2-8bit")
DEFAULT_INSTRUCT = (
    "Calm, articulate mature female voice in her late twenties, cool studio condenser mic timbre, "
    "steady pacing, warm yet composed, crisp Mandarin articulation."
)

DEFAULT_PACK = {
    "greet": "我在呢，所有后台任务都会替你盯紧。",
    "poke1": "放心专注手头的事吧，有进度我会提醒你。",
    "poke2": "嗯？需要我帮你看看后台运行情况吗？",
    "outfit": "这身新造型，看起来还不错嘛。",
    "approval": "注意一下，有道权限确认卡住了，等你点一下 Allow。",
    "completed": "任务全部搞定啦，过来看看结果吧。",
}


def clean_normalize(audio: np.ndarray, sr: int) -> np.ndarray:
    arr = np.asarray(audio, dtype=np.float32).flatten()
    if len(arr) == 0:
        return arr
    arr = arr - float(np.mean(arr))
    idx = np.where(np.abs(arr) > 0.008)[0]
    if len(idx) > 0:
        pad = int(sr * 0.06)
        arr = arr[max(0, int(idx[0]) - pad) : min(len(arr), int(idx[-1]) + pad)]
    peak = float(np.max(np.abs(arr)))
    if peak > 1e-6:
        arr = arr / peak * 0.88
    fade = min(int(sr * 0.02), len(arr) // 4)
    if fade > 0:
        ramp = np.linspace(0.0, 1.0, fade, dtype=np.float32)
        arr[:fade] *= ramp
        arr[-fade:] *= ramp[::-1]
    return arr


def synth_one(model, text: str, out_wav: str, instruct: str = "", ref_audio: str = "", ref_text: str = "", steps: int = 7):
    t0 = time.time()
    kwargs = {"text": text, "inference_timesteps": steps, "cfg_value": 2.1}
    if ref_audio and os.path.exists(ref_audio):
        kwargs["ref_audio"] = ref_audio
        if ref_text:
            kwargs["ref_text"] = ref_text
    else:
        kwargs["instruct"] = instruct or DEFAULT_INSTRUCT

    chunks = []
    sr = 48000
    for res in model.generate(**kwargs):
        chunks.append(np.array(res.audio, dtype=np.float32))
        sr = getattr(res, "sample_rate", sr)

    wav = clean_normalize(np.concatenate(chunks), sr)
    os.makedirs(os.path.dirname(os.path.abspath(out_wav)), exist_ok=True)
    wavfile.write(out_wav, sr, (wav * 32767).astype(np.int16))
    print(f"OK {os.path.basename(out_wav)} dur={len(wav)/sr:.2f}s elapsed={time.time()-t0:.2f}s")


def main():
    ap = argparse.ArgumentParser(description="Local 48kHz MLX Voice Engine for MacAgentCompanion")
    ap.add_argument("--model", default=DEFAULT_MODEL, help="Local path or HuggingFace repo ID for VoxCPM2")
    ap.add_argument("--pack", action="store_true", help="Generate full 6-clip default companion voice pack")
    ap.add_argument("--out-dir", default="./wardrobe/voices", help="Output folder for --pack")
    ap.add_argument("--prefix", default="", help="Optional character slug prefix, e.g. myavatar_")
    ap.add_argument("--text", default="", help="Single custom text to synthesize")
    ap.add_argument("--out", default="/tmp/mac_companion_custom.wav", help="Output path for single --text")
    ap.add_argument("--instruct", default=DEFAULT_INSTRUCT, help="VoiceDesign prompt (when --ref-audio is omitted)")
    ap.add_argument("--ref-audio", default=os.environ.get("MAC_COMPANION_REF_AUDIO", ""), help="Optional user-owned reference WAV")
    ap.add_argument("--ref-text", default=os.environ.get("MAC_COMPANION_REF_TEXT", ""), help="Exact transcript of --ref-audio")
    ap.add_argument("--steps", type=int, default=7)
    args = ap.parse_args()

    t0 = time.time()
    model = load_model(args.model)
    print(f"Loaded MLX TTS model in {time.time()-t0:.2f}s")

    if args.text:
        synth_one(model, args.text, args.out, args.instruct, args.ref_audio, args.ref_text, args.steps)
        return

    if args.pack:
        for k, txt in DEFAULT_PACK.items():
            out_p = os.path.join(args.out_dir, f"{args.prefix}{k}.wav")
            synth_one(model, txt, out_p, args.instruct, args.ref_audio, args.ref_text, args.steps)


if __name__ == "__main__":
    main()
