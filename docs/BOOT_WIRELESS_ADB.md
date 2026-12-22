# 开机自动启动无线 adb

记忆配置里的开关。打开后，每次开机把 adbd 拉到 **5555** 端口，PC 直接
`adb connect <车机IP>:5555`，不用再插 USB 敲一次 `adb tcpip 5555`。

## 为什么需要一个「桥」

真正干活的两步只有 system 域做得动：

| 动作 | 为什么普通应用做不了 |
| --- | --- |
| `service.adb.tcp.port=5555` | 属性写入受 SELinux 限制，普通应用域会被拒绝 |
| `ctl.restart=adbd` | init 控制属性，只有 system 域能写；adbd 不重启就只会继续在原来的端口上听 |

参考机器上已有的 `Lynk05-IP753-DebugTool-2.2.apk`（`local.linkco.wirelessadb`）正是这么干的：
清单里 `android:sharedUserId="android.uid.system"` + 平台签名 → 装到 `/data/app` 后
`userId=1000`，跑在 `system_app` 域，于是 `SystemProperties.set("service.adb.tcp.port", …)`
和 `setProperty("ctl.restart", "adbd")` 都能成功；再用 `UsbManager` 拔插 USB gadget 做兜底，
最后用 `Socket` 连 `127.0.0.1:5555` 判断到底起没起来。

本项目照这个思路做了一个插件，而不是把桌面本身改成 uid 1000
（桌面换 uid 会丢掉自己的 SharedPreferences 与所有既有配置）。

## 组成

| 组件 | 位置 | 作用 |
| --- | --- | --- |
| 桥 | `android-helper/adb-bridge/`（`xyz.i4o.uni.adbbridge`，uid 1000） | 写调试开关、写端口属性、`ctl.restart adbd`、USB 兜底、探测端口、把结果写进 `Settings.Global` |
| 桌面 | `WirelessAdb.java` + 系统调试开关 | 验收插件身份，用 Service / 跳板 Activity 拉起插件进程，探测 `127.0.0.1:5555`，并以 `uni_adb_at` 心跳确认本次请求真的进了插件 |

桥的权限面：

- 定义 `xyz.i4o.uni.adb.BRIDGE`（`protectionLevel=signature`），`AdbBridgeService`、
  `EnableActivity`、`SetReceiver` 都挂这个权限，只有同平台签名的 UNI 桌面能拉起；
- `BootReceiver` 只接 `BOOT_COMPLETED`，不加权限（系统广播）；
- 桥自己声明 `RECEIVE_BOOT_COMPLETED`、`WRITE_SECURE_SETTINGS`、`MANAGE_USB`。

## 一次开启发生了什么

1. 桌面确认插件已安装、`versionCode >= 3`、`uid=1000`，且自己持有 `xyz.i4o.uni.adb.BRIDGE`；
2. 桌面 `startService(AdbBridgeService)`；若 2 秒内没有新的 `uni_adb_at`，再
   `startActivity(EnableActivity)` 把从未启动过的插件进程拉起来；
3. 插件在自己的 uid 1000 进程里按 unified-adb 路径：写 `adb_enabled` /
   `development_settings_enabled`，写 `service.adb.tcp.port=5555`，`ctl.restart=adbd`，
   没监听再 USB 兜底；
4. 插件把 `uni_adb_state` / `uni_adb_detail` / `uni_adb_at` 写回 `Settings.Global`；
5. 桌面同时要求：**本次心跳已更新**，且 `127.0.0.1:5555` 能连上，才显示已开启。

开机时插件自己的 `BootReceiver` 直接走同一套开启逻辑。Android 9 限制后台
`startService`，所以开机广播不绕服务。桌面启动后仍会再验收并补拉一次。

## 设置页显示

| 状态 | 文案 |
| --- | --- |
| `ready` | 已就绪 · `adbd 已在 5555 端口监听 · adb connect 192.168.x.x:5555` |
| `pending` | 等待中 · 已拉起插件，等 adbd 监听（附原因） |
| `blocked` / `failed` | 被系统拦下 / 执行失败 · 附插件写回来的原因 |
| `missing` | 缺少插件 · 还没装无线 ADB 插件 |
| `off` | 不生效 · 开关关着 |

## 安装与交付

车机包在 `dist/`。插件 APK 打进桌面 `assets/uni-adb-bridge.apk`，在「桌面插件」里安装。

```
adb shell dumpsys package xyz.i4o.uni.adbbridge | grep userId   # 应该是 1000
```

构建桥（平台证书签名）：

```
python tools/build_adb_bridge.py --toolchain D:\PO\signing\ip753
```

## 万一没有无线 adb 了

- 插 USB，`adb tcpip 5555`，或者
- 打开车机上已装的「领克05调试工具」（`local.linkco.wirelessadb`，同样是 uid 1000）点一下无线调试，
  或者
- 断网重启车机：桥的开机广播会把端口重新拉起来（前提是桥已安装）。
