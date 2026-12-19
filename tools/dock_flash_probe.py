#!/usr/bin/env python3
"""Frame-accurate check for OEM CarNavigationBar bleeding through the UNI global dock.

Records the emulator screen while opening an app from the UNI app drawer and tapping the
dock Home button, then compares every frame's dock strip with the settled desktop frame.
A transparent OEM bar showing through the dock produces a burst of high-difference frames.

Usage:
  python3 tools/dock_flash_probe.py --serial emulator-5554 --app 1547,683 --name netease
Outputs contact sheets and per-frame scores under --out (default /tmp/uni-dock-flash).
"""
import argparse
import os
import subprocess
import time

from PIL import Image, ImageChops, ImageStat

W, H = 960, 540          # recording size (half of 1920x1080)
STRIP_TOP = 430          # crop starts at full-res y=860
DOCK_ROWS = (56, 110)    # rows inside the crop covering full-res y=972..1080 (bridge + dock)
THRESHOLD = 3.0          # mean abs luma diff that marks an artefact frame


def adb(serial, *args, check=True):
    return subprocess.run(["adb", "-s", serial, *args], check=check,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True).stdout


def record(serial, app_xy, home_xy, drawer_xy, out, name, open_wait, settle, exit_mode="dock",
           swipe_before_exit=False):
    remote = f"/sdcard/{name}.mp4"
    adb(serial, "shell", "rm", "-f", remote, check=False)
    adb(serial, "shell", "input", "tap", *map(str, drawer_xy))
    time.sleep(1.5)
    rec = subprocess.Popen(["adb", "-s", serial, "shell", "screenrecord", "--size", f"{W}x{H}",
                            "--bit-rate", "8000000", "--time-limit", str(int(open_wait + settle + 3)),
                            remote])
    time.sleep(0.8)
    adb(serial, "shell", "input", "tap", *map(str, app_xy))
    time.sleep(open_wait)
    if swipe_before_exit:
        adb(serial, "shell", "input", "swipe", "960", "1079", "960", "700", "180")
        time.sleep(0.25)
    if exit_mode == "homekey":
        adb(serial, "shell", "input", "keyevent", "KEYCODE_HOME")
    elif exit_mode == "back":
        adb(serial, "shell", "input", "keyevent", "KEYCODE_BACK")
    else:
        adb(serial, "shell", "input", "tap", *map(str, home_xy))
    time.sleep(settle)
    rec.wait()
    local = os.path.join(out, f"{name}.mp4")
    adb(serial, "pull", remote, local)
    return local


def analyse(video, out, name, exit_at_s=None):
    frames_dir = os.path.join(out, name)
    os.makedirs(frames_dir, exist_ok=True)
    for f in os.listdir(frames_dir):
        os.remove(os.path.join(frames_dir, f))
    subprocess.run(["ffmpeg", "-loglevel", "error", "-i", video, "-vf",
                    f"fps=60,crop={W}:{H - STRIP_TOP}:0:{STRIP_TOP}", os.path.join(frames_dir, "%04d.png")],
                   check=True)
    files = sorted(os.listdir(frames_dir))
    imgs = [Image.open(os.path.join(frames_dir, f)).convert("L") for f in files]
    ref = imgs[-1].crop((0, DOCK_ROWS[0], W, DOCK_ROWS[1]))
    scores = [ImageStat.Stat(ImageChops.difference(
        im.crop((0, DOCK_ROWS[0], W, DOCK_ROWS[1])), ref)).mean[0] for im in imgs]
    # The dock strip shows the same wallpaper slice over apps and over the desktop, so any
    # frame after the exit that deviates from the settled desktop frame is an artefact
    # (e.g. OEM bar bleed). Only dock rows are scored; the bridge row crossfades with the app.
    scores = [ImageStat.Stat(ImageChops.difference(
        im.crop((0, 62, W, DOCK_ROWS[1])), imgs[-1].crop((0, 62, W, DOCK_ROWS[1])))).mean[0]
        for im in imgs]
    start = max(0, int((exit_at_s - 0.2) * 60)) if exit_at_s else 0
    tail = scores[start:]
    peak = max(tail)
    peak_idx = start + tail.index(peak)
    lo, hi = max(0, peak_idx - 6), min(len(files), peak_idx + 18)
    sel = files[lo:hi]
    cols, h = 2, H - STRIP_TOP
    sheet = Image.new("RGB", (W * cols, h * ((len(sel) + cols - 1) // cols)), "white")
    for k, f in enumerate(sel):
        sheet.paste(Image.open(os.path.join(frames_dir, f)).convert("RGB"),
                    ((k % cols) * W, (k // cols) * h))
    sheet_path = os.path.join(out, f"{name}-sheet.png")
    sheet.save(sheet_path)
    print(f"{name}: frames={len(files)} peakDockDiff={peak:.1f} at frame {peak_idx} "
          f"framesOver{THRESHOLD}={sum(1 for s in tail if s > THRESHOLD)} sheet={sheet_path}")
    return peak


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--serial", default="emulator-5554")
    p.add_argument("--app", required=True, help="x,y of the app tile in the UNI app drawer")
    p.add_argument("--name", required=True)
    p.add_argument("--drawer", default="190,1032")
    p.add_argument("--home", default="115,1032")
    p.add_argument("--open-wait", type=float, default=3.0)
    p.add_argument("--settle", type=float, default=3.0)
    p.add_argument("--out", default="/tmp/uni-dock-flash")
    p.add_argument("--exit", choices=["dock", "homekey", "back"], default="dock")
    p.add_argument("--swipe", action="store_true", help="bottom swipe-up before exiting")
    p.add_argument("--exit-at", type=float, help="exit time (s) for --analyse-only")
    p.add_argument("--analyse-only", help="existing mp4 to analyse")
    a = p.parse_args()
    os.makedirs(a.out, exist_ok=True)
    if a.analyse_only:
        analyse(a.analyse_only, a.out, a.name, a.exit_at)
        return
    xy = lambda s: tuple(int(v) for v in s.split(","))
    video = record(a.serial, xy(a.app), xy(a.home), xy(a.drawer), a.out, a.name, a.open_wait,
                   a.settle, a.exit, a.swipe)
    analyse(video, a.out, a.name, 0.8 + a.open_wait + (0.45 if a.swipe else 0))


if __name__ == "__main__":
    main()
