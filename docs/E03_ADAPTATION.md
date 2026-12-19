# E03 固件适配说明 (`E03-001-2User-USB_20230913`)

基于 `caros-dump/E03-001-2User-USB_20230913_05_L3_c7ce31791acdb4e5c4caef1ba77d3f82.zip`（`SWL2/6608126615A.vbf` 解包出 `ota.zip` 与 `system.img`）的字节码核验结果。

## 1. 系统与框架特征

- **设备指纹**：`Dolphin_D3/e03_high_arm64/e03_high_arm64:10/20.01.01.232850.233741/451:user/test-keys`（Android 10 / API 29，Telechips TCC805x / `IP33`，`ro.product.system.model = Lynk & Co`）。
- **Hidden API 白名单**：`/system/etc/sysconfig/ecarx-adaptapi-whitelist.xml` 配置了 `<ecarx-adaptapi-whitelist classname="Lcom/ecarx" />`，反射 `com.ecarx.*` 公共接口在 Android 10 上不触发隐藏 API 拦截。
- **框架库与通道后端**：`/system/framework/` 包含 `ecarx.adaptapi.jar`（`AdaptAPI 1.1.18.1`，`VERSION_INT=118`）、`ecarx.car.jar`、`android.car.jar`；不含 `com.geely.os.*`，也不含 `se.cevt.vehiclesignals`。
  - `CarImpl` 通过 `ServiceManager.getService("ecarxcar_service")` 连接 `ecarx.car`（`ECarXCarSetManager`、`CarSignalManager`、`ECarXCarVfmiscManager`、`ECarXCarClimateManager`、`EcarxAVMManager`）。
  - `CarOSRouter` 自动落到 `ECARX` 通道；因缺少 `VehicleSignalManager`，`OfficialCarReader.adaptApiEligible()` 自动进入 `AdaptApiTelemetry` 通道，且单进程只持有 1 个 `ICar` 句柄。

## 2. 核实后的差异与适配点

1. **AdaptAPI 字段新鲜度 (`updatedAtMs`)**
   - Dart 侧 `VehicleField.fromNative()` 要求每个字段对象自带正数 `updatedAtMs`。此前 `AdaptApiTelemetry` 仅在根节点写入 `updatedAtMs`，已在所有有效数值/开关/挡位/档位/门状态/TPMS/设置字段补齐 `updatedAtMs`。

2. **胎压与胎温 (`com.ecarx.xui.adaptapi.tpms.TPMS`)**
   - E03 `SensorImpl.isSensorSupported` 仅支持胎压告警事件（`0x00500900..0x00500c00`、`0x00504000`），不支持 `0x00500100..0x00500400` 数值胎压。
   - E03 `XCMyCar`（`TpmsApiImpl`）通过 `TPMS.create(context).getTireState(TIRE_ID_*)`（`1=左前, 2=左后, 3=右前, 4=右后`）读取 `ITireState.getPressure()` / `getTemperature()` / `getTireWarning()`。
   - `OfficialCarReader` 在 AdaptAPI 轮询路径按需获取单一 `TPMS` 句柄，`AdaptApiTelemetry` 在 `ISensor` 未返回有效胎压时回落读取 `pressureFrontLeft/FrontRight/RearLeft/RearRight`（`TireState` 初始值为 `0.0f`，仅接收 `> 0` 且有限的值；`unit` 保持 `"unconfirmed"` 与 `unitVerified=false`）。
   - `IUnits.FUNC_UNIT_TIRE_PRESSURE` 在 E03 上为 `620823552`（`0x25010400`），与 `GeelyOneOsProperties.FUNC_UNIT_TIRE_PRESSURE` 一致。

3. **机油液位与冷却液液位事件/连续值冲突**
   - E03 `SensorImpl.isSensorSupported(2098176)`（`SENSOR_TYPE_ENGINE_OIL_LEVEL`）与 `2098432`（`SENSOR_TYPE_ENGINE_COOLANT_LEVEL`）返回 `active`，但二者在 E03 上属于事件传感器：调用 `getSensorLatestValue` 会固定返回 `0.0f`，而 `getSensorEvent` 返回 `ISensorEvent` 常量（`2098177..2098180` / `2098433..2098434`）。
   - `AdaptApiTelemetry.readFloat` 在读到 `0.0` 时校验 `getSensorEvent(id)`，若为正事件值则转为离散状态（`OK`/`LOW_1`/`LOW_2`/`HIGH`、`NORMAL`/`LOW`，标记 `sensorEvent=true`），避免将 `0.0` 误发布为有效液位。

4. **空调扩展读/写、尾门与驾驶设置**
   - `AdaptApiTelemetry` 补充读取 `recirc`（`0x10030100`）、`frontDefrostMax`（`0x10040200`）、`rearDefrost`（`0x10040300`）、`blowing`（`0x10070100`，`BLOWING+1..8`），并支持 `climate-mode(recirc)` 与 `climate-blowing` 写入。
   - E03 `IBcm.BCM_FUNC_DOOR`（`0x21020100`）仅支持尾门区 `0x20000000`（`536870912`，`PA_Speech_TrCtrl`），返回 `0`（关）/`1`（开）/`0x21030101`（动作中/未确认），映射为 `tailgateOpen`。
   - 补充读取 `driveMode`（`0x22010100`）、`startStop`（`0x20020100`）及 `settings` 快照（`E03` `getFunctionValue(0x22010100)` 直接返回 `0x22010101..0x22010140`）。

5. **360 全景 / 泊车入口与原厂应用包名**
   - E03 没有 `0x23050080`（`PAC_CAMERA_CAPABILITY`）；`XCLauncher3` 通过 `IPAS.PAS_FUNC_PAC_CAMERA_TYPE`（`0x23030500`：`0x23030501` 仅倒车、`0x23030502` 360 全景、`0` 无）判定摄像头能力。
   - `AdaptApiTelemetry.readCameraCapability` 与 `OfficialCarReader` 依次探测 `0x23050080` 与 `0x23030500` 并统一归一化为 `PAC_CAMERA_*`。
   - E03 `XCParking.apk` 主界面为 `com.ecarx.parking/.MainAvmActivity`（而非 `com.ecarx.park2.MainAvmActivity`），`AppRepository.launchOfficialCamera` 已增加回退启动；`OfficialCatalog` 为 `"vehicle"` 补充 `com.ecarx.mycar`、为 `"navigation"` 补充 `com.baidu.naviauto`。

6. **车辆身份识别 (`VehicleIdentity` / `VehicleIdentityReader`)**
   - E03 `CarInfo.getCarInfoString(...)` 返回 `null`，`Device.getVehicleType()` 返回 `"0270..."`，`Device.getProjectCode()` 返回 `"DHU70..."`，`Device.getOperatorName()` 返回 `"LYNKCO"`。
   - `VehicleIdentityReader` 补充读取 `Device.getOperatorName()`，在未知平台前缀且未获得 `ICarInfo` 厂商时作为品牌回退（解析为 `"LYNK & CO"`）。

## 3. 验证状态

- **已验证**：E03 固件静态字节码/接口契约核验、`./gradlew :app:testDebugUnitTest --rerun` 全量 JVM 单元测试。
- **待实车确认**：实车环境下 `TPMS.getTireState` 压力单位（kPa / bar / psi）、速度/里程单位（`unitVerified=false`）以及实车 CAN 执行器写入读回行为（当前尚未连接 E03 实车或 E03 仿真器）。
