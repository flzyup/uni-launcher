# 23-01-OSN-1.5 与 09-OSN 遥测通道

23 款 01 燃油（8155，OneOS / AdaptAPI `1.1.21.3`）和 09（AdaptAPI `1.1.18.12`）都没有 08 DCY11 那套 `se.cevt.vehiclesignals` 与 `0x2140` / `0x2170` 属性通道。两台车都能 `Car.create`，然后用公开的 `ISensor`、`ICarFunction`、`ICarInfo` 读遥测。09 上桌面是普通应用（uid 10067），拿不到 `CAR_VENDOR_EXTENSION`。

`/system/framework/ecarx.adaptapi.jar`（01 OSN 1.5）里没有 `com.geely.os.*`。OneOS 的 `GlyCar` 打在各 OEM 应用自己的 dex 里，所以通道不能写死，只能在运行时探测。

## 路由

`VehicleTelemetry.start()` 只跑一次 `CarOSRouter`，顺序是 **ONE_OS → ECARX → UNKNOWN**，三条里只开一条。

| 结果 | 行为 |
| --- | --- |
| ONE_OS | `GlyCar` 只读。`command` 返回 false，并记下 `ONE_OS_COMMAND_UNCONFIRMED`。 |
| ECARX | 复用路由时创建的那一个 `ICar`。`OfficialCarReader` 不再第二次 `Car.create`。 |
| UNKNOWN | 两个通道都不启动，快照原因是「车辆 OS 通道不可用」。 |

厂商 `IConnectable.disconnect()` 可以是空操作。第二次 `Car.create` 会留下额外的线程和监听，所以进程里只保留一个 `ICar`。

## 两条 ECARX 读法

下面三样都在时，08 DCY11 / IP753 的原路径不变：厂商权限、`CarPropertyManager`、`VehicleSignalManager`。PA 字节、档位和空调写回都走原来的代码。

任何一样缺失，但 `ICar` 已经连上，就改走 AdaptAPI，而不是停在「车辆厂商读取权限未授权」「PROPERTY_MANAGER_ABSENT」或「SIGNALS_NOT_READY」。

AdaptAPI 读这些量：车速、油量百分比（`0x404500`）、油量升数（`0x100600`）、油箱容量（`ICarInfo` `0x200100`）、里程、续航、保养里程、四轮胎压、冷却液温度和液位、机油液位和百分比、环境温度、档位（`ISensor.getSensorEvent(2097664)`）、点火（`ISensor.getSensorEvent(2097408)`）、车辆模式、主驾安全带、发动机状态、单位偏好，以及空调读写。点火和油箱容量的整数都是 `2097408`，分别走 `ISensor` 和 `ICarInfo`，不能混用。

`FunctionStatus` 用 `String.valueOf` 的名字（`active` / `notactive` / `notavailable` / `error`）判断，不靠 `ordinal()`。`active` 和 `notactive` 可以读；只有 `active` 可以写。

物理单位没有被字节码或实车对照证明，字段保持 `unitVerified=false`。

## 09 / 01 的四条保护

- `ICarFunction` 和 `BCM_FUNC_DOOR_POS` 读到 `0xFF` 时当作未知，不当作关闭或 OFF。
- `ISensor.registerListener` 抛出 `InvocationTargetException` 时继续轮询。09 上 `2097408`、`2098176`、`3146752`、`3145984` 注册失败，getter 仍然有值。
- 空调电源写成功后，紧接着的风量级联写失败，不把电源写回 OFF。不支持的写先探测再退避，不连着重试。
- 座椅加热、通风和方向盘加热按 `功能号 | 档位` 编码，0 为关闭。方向盘加热仅在 `active` 时写入。
