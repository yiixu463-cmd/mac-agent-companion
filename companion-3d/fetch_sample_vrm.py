#!/usr/bin/env python3
"""
Fetches a lightweight open-source VRM sample avatar (from MIT-licensed semperai/amica)
into wardrobe/sample_avatar.vrm if no .vrm or .pmx models exist in wardrobe/ yet.
"""
import os
import sys
import urllib.request

DIR = os.path.dirname(os.path.abspath(__file__))
WARDROBE = os.path.join(DIR, "wardrobe")
SAMPLE_DST = os.path.join(WARDROBE, "sample_avatar.vrm")
SAMPLE_URL = "https://raw.githubusercontent.com/semperai/amica/master/public/vrm/AvatarSample_B.vrm"

def has_any_model(root: str) -> bool:
    for r, _, files in os.walk(root):
        for fn in files:
            if fn.lower().endswith((".vrm", ".pmx")):
                return True
    return False

def main():
    os.makedirs(WARDROBE, exist_ok=True)
    if has_any_model(WARDROBE):
        print("Found existing 3D model(s) in wardrobe/, skipping sample download.")
        return
    print("Downloading open-source sample VRM avatar -> wardrobe/sample_avatar.vrm ...")
    try:
        req = urllib.request.Request(SAMPLE_URL, headers={"User-Agent": "Mozilla/5.0"})
        with urllib.request.urlopen(req, timeout=60) as resp:
            data = resp.read()
        if data.startswith(b"version https://git-lfs.github.com"):
            lfs_url = SAMPLE_URL.replace("raw.githubusercontent.com/", "media.githubusercontent.com/media/")
            req2 = urllib.request.Request(lfs_url, headers={"User-Agent": "Mozilla/5.0"})
            with urllib.request.urlopen(req2, timeout=60) as resp2:
                data = resp2.read()
        if data[:4] == b"glTF":
            with open(SAMPLE_DST, "wb") as f:
                f.write(data)
            print(f"Downloaded sample_avatar.vrm ({len(data) // 1024} KB)")
        else:
            print("Warning: unexpected response header; drop any .vrm or .pmx into wardrobe/.", file=sys.stderr)
    except Exception as e:
        print(f"Note: offline or unable to fetch sample VRM ({e}). Drop any .vrm/.pmx into wardrobe/.", file=sys.stderr)

if __name__ == "__main__":
    main()
