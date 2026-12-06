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


def generate_boot_sfx(out_wav: str, slash_t: float = 1.82, dur: float = 3.85):
    """生成 100% 原创可商用的 48kHz 立体声拔刀 + 雷鸣断空唤醒音效（无需联网与大模型）。"""
    from scipy.signal import butter, lfilter

    sr = 48000
    n = int(sr * dur)
    t = np.linspace(0, dur, n, endpoint=False)
    rng = np.random.default_rng(2026)

    def bp(sig, lo, hi, order=2):
        b, a = butter(order, [max(15, lo) / (sr / 2), min(sr / 2 - 200, hi) / (sr / 2)], btype="band")
        return lfilter(b, a, sig)

    def lp(sig, hi, order=3):
        b, a = butter(order, min(sr / 2 - 200, hi) / (sr / 2), btype="low")
        return lfilter(b, a, sig)

    left = np.zeros(n, dtype=np.float64)
    right = np.zeros(n, dtype=np.float64)

    env_drone = np.clip(t / 0.25, 0, 1) * np.clip((slash_t - 0.06 - t) / 0.12, 0, 1)
    ph = 2 * np.pi * np.cumsum(52.0 + 11.0 * (t / max(0.1, slash_t))) / sr
    drone = (0.24 * np.sin(ph) + 0.10 * np.sin(2 * ph + 0.4)) * env_drone
    left += drone * 0.96
    right += drone * 1.04

    td_all = t - 0.66
    m_draw = (td_all >= 0) & (td_all <= 1.0)
    td = td_all[m_draw]
    env_d = np.clip(td / 0.04, 0, 1) * np.exp(-td * 1.85)
    shing = (
        0.26 * np.sin(2 * np.pi * (1280 * td + 640 * td**2))
        + 0.20 * np.sin(2 * np.pi * (2560 * td + 1120 * td**2))
        + 0.14 * np.sin(2 * np.pi * (3920 * td + 1480 * td**2))
    ) * env_d
    left[m_draw] += shing * 0.92
    right[m_draw] += shing * 1.08

    tx_all = t - slash_t
    m_sl = tx_all >= 0
    tx = tx_all[m_sl]
    ph_drop = 2 * np.pi * np.cumsum(29.0 + 86.0 * np.exp(-tx * 14.5)) / sr
    sub_hit = np.tanh(1.9 * np.sin(ph_drop)) * np.clip(tx / 0.003, 0, 1) * np.exp(-tx * 2.0) * 0.80
    whip = np.sin(2 * np.pi * np.cumsum(620 + 5600 * np.exp(-tx * 16.0)) / sr) * np.clip(tx / 0.002, 0, 1) * np.exp(-tx * 8.2) * 0.42
    nl, nr = rng.standard_normal(len(tx)), rng.standard_normal(len(tx))
    th_l = bp(nl, 950, 11500) * np.exp(-tx * 5.8) * 0.62 + lp(nl, 400) * np.exp(-tx * 1.45) * 0.64
    th_r = bp(nr, 950, 11500) * np.exp(-tx * 5.8) * 0.62 + lp(nr, 420) * np.exp(-tx * 1.45) * 0.64
    left[m_sl] += sub_hit + whip + th_l
    right[m_sl] += sub_hit + whip + th_r

    fade = int(0.32 * sr)
    ramp = np.linspace(1.0, 0.0, fade)
    left[-fade:] *= ramp
    right[-fade:] *= ramp

    mix = np.tanh(np.stack([left, right], axis=1) * 1.05)
    mix = mix / (np.max(np.abs(mix)) + 1e-9) * 0.92
    os.makedirs(os.path.dirname(os.path.abspath(out_wav)), exist_ok=True)
    wavfile.write(out_wav, sr, (mix * 32767).astype(np.int16))
    print(f"OK boot_sfx {os.path.basename(out_wav)} dur={dur:.2f}s sr={sr}")


def main():
    ap = argparse.ArgumentParser(description="MacAgentCompanion 本地 48kHz MLX 语音与拔刀唤醒音效生成引擎")
    ap.add_argument("--model", default=DEFAULT_MODEL, help="VoxCPM2 本地路径或 HuggingFace 仓库 ID")
    ap.add_argument("--pack", action="store_true", help="生成全套 6 条默认桌宠语音包")
    ap.add_argument("--boot-sfx", action="store_true", help="无需大模型，直接生成 48kHz 立体声全屏拔刀雷鸣唤醒音效")
    ap.add_argument("--out-dir", default="./wardrobe/voices", help="--pack / --boot-sfx 输出目录")
    ap.add_argument("--prefix", default="", help="可选角色前缀，如 myavatar_")
    ap.add_argument("--text", default="", help="合成单条自定义语音台词")
    ap.add_argument("--out", default="/tmp/mac_companion_custom.wav", help="单条语音输出路径")
    ap.add_argument("--instruct", default=DEFAULT_INSTRUCT, help="VoiceDesign 音色描述（未提供 --ref-audio 时生效）")
    ap.add_argument("--ref-audio", default=os.environ.get("MAC_COMPANION_REF_AUDIO", ""), help="可选用户自有参考干声 WAV")
    ap.add_argument("--ref-text", default=os.environ.get("MAC_COMPANION_REF_TEXT", ""), help="参考干声对应精确文本")
    ap.add_argument("--steps", type=int, default=7)
    args = ap.parse_args()

    if args.boot_sfx and not args.pack and not args.text:
        generate_boot_sfx(os.path.join(args.out_dir, "boot_fx.wav"))
        return

    t0 = time.time()
    model = load_model(args.model)
    print(f"Loaded MLX TTS model in {time.time()-t0:.2f}s")

    if args.boot_sfx:
        generate_boot_sfx(os.path.join(args.out_dir, "boot_fx.wav"))

    if args.text:
        synth_one(model, args.text, args.out, args.instruct, args.ref_audio, args.ref_text, args.steps)
        return

    if args.pack:
        for k, txt in DEFAULT_PACK.items():
            out_p = os.path.join(args.out_dir, f"{args.prefix}{k}.wav")
            synth_one(model, txt, out_p, args.instruct, args.ref_audio, args.ref_text, args.steps)


if __name__ == "__main__":
    main()
