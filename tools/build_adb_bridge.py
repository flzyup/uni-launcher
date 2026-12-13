#!/usr/bin/env python3
"""构建「UNI 无线 adb 桥」（基于 unified-adb 核心逻辑）：aapt2 → javac → d8 → zipalign → 签名。

声明 sharedUserId=android.uid.system，与桌面使用同一证书签名后装到 /data/app
即可获 uid 1000（system_app 域），从而写 service.adb.tcp.port / persist.adb.tcp.port 并重启 adbd。
"""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
from pathlib import Path
import zipfile

REPO = Path(__file__).resolve().parents[1]
PROJECT = REPO / 'android-helper' / 'adb-bridge'
BUILD = REPO / 'android-helper' / 'build'
SLOT = 'xyz.i4o.uni.adbbridge'


def find_sdk(explicit: str | None) -> Path:
    if explicit:
        return Path(explicit).expanduser()
    for candidate in (
        os.environ.get('ANDROID_HOME'),
        os.environ.get('ANDROID_SDK_ROOT'),
        '/data/tools/linkco-android/sdk',
        str(Path.home() / 'Android/Sdk'),
        'E:/Android/Sdk',
        str(Path.home() / 'AppData/Local/Android/Sdk'),
    ):
        if candidate and (Path(candidate) / 'platforms').is_dir():
            return Path(candidate)
    raise SystemExit('找不到 Android SDK，请用 --sdk 指定')


def find_android_jar(sdk: Path) -> Path:
    for name in ('android-28', 'android-9', 'android-36'):
        jar = sdk / 'platforms' / name / 'android.jar'
        if jar.is_file():
            return jar
    for entry in sorted((sdk / 'platforms').glob('*/android.jar')):
        if entry.is_file():
            return entry
    raise SystemExit(f'{sdk / "platforms"} 下找不到 android.jar')


def newest(folder: Path, name: str) -> Path:
    items = sorted(folder.glob(name))
    if not items:
        raise SystemExit(f'{folder} 下没有 {name}')
    return items[-1]


def find_java(tool: str) -> str:
    env_home = os.environ.get('JAVA_HOME')
    if env_home:
        cand = Path(env_home) / 'bin' / tool
        if cand.is_file():
            return str(cand)
    default_jvm = Path('/data/tools/linkco-android/java-runtime/usr/lib/jvm/java-17-openjdk-amd64/bin') / tool
    if default_jvm.is_file():
        return str(default_jvm)
    resolved = shutil.which(tool)
    if resolved:
        return resolved
    raise SystemExit(f'找不到 {tool}')


def run(command: list[str], what: str, env: dict[str, str] | None = None) -> None:
    result = subprocess.run(command, capture_output=True, text=True, env=env)
    if result.returncode != 0:
        print(result.stdout)
        print(result.stderr)
        raise SystemExit(f'{what} 失败（退出码 {result.returncode}）')


def build_bridge(
    *,
    sdk: Path | None = None,
    toolchain: Path | None = None,
    ks: Path | None = None,
    ks_alias: str = 'uni-debug',
    ks_pass: str = 'android',
    out: Path | None = None,
) -> Path:
    sdk_dir = find_sdk(str(sdk) if sdk else None)
    build_tools = newest(sdk_dir / 'build-tools', '*')
    android_jar = find_android_jar(sdk_dir)

    aapt2 = next((p for p in (build_tools / 'aapt2', build_tools / 'aapt2.exe') if p.is_file()), None)
    d8 = next((p for p in (build_tools / 'd8', build_tools / 'd8.bat') if p.is_file()), None)
    zipalign = next((p for p in (build_tools / 'zipalign', build_tools / 'zipalign.exe') if p.is_file()), None)
    apksigner = build_tools / 'lib' / 'apksigner.jar'
    if not aapt2 or not d8 or not zipalign or not apksigner.is_file():
        raise SystemExit(f'{build_tools} 里缺 aapt2/d8/zipalign/apksigner.jar')

    if ks and ks.is_file():
        sign_args = [
            '--ks', str(ks),
            '--ks-key-alias', ks_alias,
            '--ks-pass', f'pass:{ks_pass}',
            '--key-pass', f'pass:{ks_pass}',
        ]
    else:
        keys = toolchain or (
            Path('/data/tools/linkco-android/ip753-signing')
            if Path('/data/tools/linkco-android/ip753-signing/platform.pk8').is_file()
            else REPO / 'signing' / 'ip753'
        )
        pem, pk8 = keys / 'platform.x509.pem', keys / 'platform.pk8'
        if pem.is_file() and pk8.is_file():
            sign_args = ['--key', str(pk8), '--cert', str(pem)]
        else:
            default_ks = next(
                (p for p in (
                    REPO / 'app/android/signing/uni-debug.keystore',
                    Path('/data/tools/linkco-android/uni-debug.keystore'),
                ) if p.is_file()),
                None,
            )
            if not default_ks:
                raise SystemExit('找不到签名证书（--ks 或 platform.x509.pem/pk8）')
            sign_args = [
                '--ks', str(default_ks),
                '--ks-key-alias', ks_alias,
                '--ks-pass', f'pass:{ks_pass}',
                '--key-pass', f'pass:{ks_pass}',
            ]

    javac = find_java('javac')
    java_bin = find_java('java')
    tool_env = os.environ.copy()
    java_dir = str(Path(java_bin).parent)
    tool_env['JAVA_HOME'] = str(Path(java_bin).parent.parent)
    tool_env['PATH'] = f'{java_dir}:{tool_env.get("PATH", "")}'

    if BUILD.exists():
        for child in ('gen', 'classes', 'dex'):
            shutil.rmtree(BUILD / child, ignore_errors=True)
    (BUILD / 'gen').mkdir(parents=True, exist_ok=True)
    (BUILD / 'classes').mkdir(parents=True, exist_ok=True)
    (BUILD / 'dex').mkdir(parents=True, exist_ok=True)

    unsigned = BUILD / 'adb-bridge-unsigned.apk'
    if unsigned.exists():
        unsigned.unlink()
    run([str(aapt2), 'link', '--manifest', str(PROJECT / 'AndroidManifest.xml'),
         '-I', str(android_jar), '-o', str(unsigned), '--java', str(BUILD / 'gen')],
        'aapt2 link', env=tool_env)

    sources = sorted(str(p) for p in (PROJECT / 'src').rglob('*.java'))
    run([javac, '-nowarn', '-source', '8', '-target', '8', '-encoding', 'UTF-8',
         '-bootclasspath', str(android_jar), '-d', str(BUILD / 'classes')] + sources,
        'javac', env=tool_env)

    classes = [str(p) for p in (BUILD / 'classes').rglob('*.class')]
    d8_env_cmd = [str(d8), '--lib', str(android_jar), '--min-api', '23',
                  '--output', str(BUILD / 'dex')] + classes
    run(d8_env_cmd, 'd8', env=tool_env)

    staged = BUILD / 'adb-bridge-staged.apk'
    if staged.exists():
        staged.unlink()
    shutil.copy2(unsigned, staged)
    with zipfile.ZipFile(staged, 'a', zipfile.ZIP_DEFLATED) as archive:
        archive.write(BUILD / 'dex' / 'classes.dex', 'classes.dex')

    aligned = BUILD / 'adb-bridge-aligned.apk'
    if aligned.exists():
        aligned.unlink()
    run([str(zipalign), '-f', '-p', '4', str(staged), str(aligned)], 'zipalign', env=tool_env)

    signed = BUILD / 'adb-bridge-signed.apk'
    if signed.exists():
        signed.unlink()
    run([java_bin, '-cp', str(apksigner), 'com.android.apksigner.ApkSignerTool', 'sign',
         *sign_args, '--min-sdk-version', '23',
         '--v1-signing-enabled', 'true', '--v2-signing-enabled', 'true',
         '--v3-signing-enabled', 'true', '--v4-signing-enabled', 'false',
         '--out', str(signed), str(aligned)], 'apksigner', env=tool_env)

    target = out if out is not None else (REPO / 'dist' / 'UNI-AdbBridge-1.0-IP753.apk')
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(signed, target)
    return target


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument('--sdk', default=None)
    parser.add_argument('--toolchain', type=Path, default=None)
    parser.add_argument('--ks', type=Path, default=None)
    parser.add_argument('--ks-alias', default='uni-debug')
    parser.add_argument('--ks-pass', default='android')
    parser.add_argument('--out', type=Path, default=None)
    args = parser.parse_args()

    target = build_bridge(
        sdk=Path(args.sdk) if args.sdk else None,
        toolchain=args.toolchain,
        ks=args.ks,
        ks_alias=args.ks_alias,
        ks_pass=args.ks_pass,
        out=args.out,
    )
    print(f'APK: {target}')
    print(f'package: {SLOT}')


if __name__ == '__main__':
    main()
