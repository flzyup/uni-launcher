#!/usr/bin/env zsh
set -euo pipefail

REPO_DIR="${0:A:h}"
APP_DIR="$REPO_DIR/app"
AVD_NAME="${UNI_AVD_NAME:-UNI_1080p}"
PKG_NAME="xyz.i4o.uni.launcher"
EMU_LOG="/tmp/uni-emulator.log"

# 确保环境变量存在
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home}"
export ANDROID_HOME="${ANDROID_HOME:-/opt/homebrew/share/android-commandlinetools}"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export UNI_SIGNING_STORE="${UNI_SIGNING_STORE:-$HOME/.android/uni-emulator-only.keystore}"
export PATH="$JAVA_HOME/bin:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH"

get_running_emulator() {
  local serial name
  for serial in ${(f)"$(adb devices | awk '/^emulator-[0-9]+[[:space:]]+device$/ {print $1}')"}; do
    name="$(adb -s "$serial" emu avd name 2>/dev/null | tr -d '\r' | head -n 1)"
    if [[ "$name" == "$AVD_NAME" ]]; then
      print -r -- "$serial"
      return 0
    fi
  done
}

cmd_start() {
  local serial
  [[ -x "$ANDROID_HOME/emulator/emulator" ]] || { echo "找不到模拟器: $ANDROID_HOME/emulator/emulator" >&2; return 1; }
  command -v adb >/dev/null || { echo '找不到 adb，请检查 ANDROID_HOME。' >&2; return 1; }
  command -v flutter >/dev/null || { echo '找不到 flutter，请检查 PATH。' >&2; return 1; }
  [[ -f "$UNI_SIGNING_STORE" ]] || { echo "找不到模拟器签名文件: $UNI_SIGNING_STORE" >&2; return 1; }
  "$ANDROID_HOME/emulator/emulator" -list-avds | grep -Fxq -- "$AVD_NAME" || { echo "找不到模拟器: $AVD_NAME" >&2; return 1; }
  serial="$(get_running_emulator || true)"

  if [[ -z "$serial" ]]; then
    echo "==> 启动模拟器 ($AVD_NAME)..."
    nohup "$ANDROID_HOME/emulator/emulator" -avd "$AVD_NAME" >"$EMU_LOG" 2>&1 &
    disown
  else
    echo "==> 检测到模拟器已运行：$serial"
  fi

  echo "==> 等待模拟器启动完成..."
  local waited=0
  local timeout=120
  while true; do
    serial="$(get_running_emulator || true)"
    if [[ -n "$serial" ]]; then
      local booted
      booted="$(adb -s "$serial" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r' || true)"
      if [[ "$booted" == "1" ]]; then
        break
      fi
    fi
    if (( waited >= timeout )); then
      echo "❌ 等待模拟器启动超时（${timeout}s），请查看日志：$EMU_LOG"
      exit 1
    fi
    sleep 2
    waited=$((waited + 2))
  done

  echo "==> 模拟器已就绪 ($serial)，启动 Flutter 应用..."
  echo "    提示：运行后按 r 热重载、R 热重启、q 退出应用（模拟器保持运行，需关闭请执行 stop）"
  cd "$APP_DIR"
  exec flutter run --android-skip-build-dependency-validation -d "$serial"
}

cmd_stop() {
  local serial
  serial="$(get_running_emulator || true)"
  if [[ -z "$serial" ]]; then
    echo "==> $AVD_NAME 未运行。"
    return 0
  fi
  echo "==> 停止应用并关闭模拟器 ($serial)..."
  adb -s "$serial" shell am force-stop "$PKG_NAME" >/dev/null 2>&1 || true
  adb -s "$serial" emu kill >/dev/null 2>&1 || true

  sleep 2
  echo "✅ 已发送关闭指令。"
}

cmd_status() {
  echo "=== ADB 设备 ==="
  adb devices
  echo "=== 模拟器进程 ==="
  local serial
  serial="$(get_running_emulator || true)"
  [[ -n "$serial" ]] && echo "$AVD_NAME: $serial" || echo "$AVD_NAME: 未运行"
}

case "${1:-}" in
  start)  cmd_start ;;
  stop)   cmd_stop ;;
  status) cmd_status ;;
  *)
    echo "用法: $0 {start|stop|status}"
    echo "  start   启动 $AVD_NAME 模拟器并运行 UNI 桌面 (flutter run)"
    echo "  stop    停止应用并关闭模拟器"
    echo "  status  查看模拟器运行状态"
    exit 1
    ;;
esac
