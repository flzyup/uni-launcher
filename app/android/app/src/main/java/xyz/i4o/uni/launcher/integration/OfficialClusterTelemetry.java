package xyz.i4o.uni.launcher.integration;

import android.os.SystemClock;

import java.lang.reflect.InvocationHandler;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;

import org.json.JSONArray;
import org.json.JSONObject;

import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * Read-only cluster telemetry helper for IP753 (borrowed existing worker objects).
 *
 * <p>Reads bytecode-verified signals not yet covered by {@link OfficialVehicleSensors}:
 * <ul>
 *   <li>Standard VHAL {@code ENGINE_RPM (0x11600305, 10Hz)} with {@code ISensor.SENSOR_TYPE_RPM (1050880)} fallback</li>
 *   <li>Standard VHAL {@code ENGINE_OIL_TEMP (0x11600304, 10Hz)}</li>
 *   <li>{@code ISensor.SENSOR_TYPE_ACCELERATOR_DEPTH (1053696)} (throttle %)</li>
 *   <li>{@code ISensor.SENSOR_TYPE_ENGINE_COOLANT_TEMPERATURE (1052416)}</li>
 *   <li>{@code ITripData} ({@code getLatestDrivingInfo} / {@code getLatestAvgEnergyInfo})</li>
 *   <li>IP753 Geely PA fallbacks: {@code TS_OdometerTripMeter2 (0x2170106b)},
 *       {@code TS_TripAverageConsumption (0x21701070)}, {@code TS_TripAverageEnConsumption (0x2170107a)}</li>
 * </ul>
 * Never creates a connection, never writes, and marks fields {@code verified=false}
 * until confirmed on a live car. Missing/denied properties report {@code valid=false}
 * instead of fake zeros.
 */
public final class OfficialClusterTelemetry {
    public static final int VHAL_ENGINE_RPM = 0x11600305;       // 291504901
    public static final int VHAL_ENGINE_OIL_TEMP = 0x11600304;  // 291504900
    public static final int PA_TRIP_ODOMETER_2 = 0x2170106b;    // TS_OdometerTripMeter2 (double km)
    public static final int PA_TRIP_AVG_FUEL = 0x21701070;      // TS_TripAverageConsumption (double L/100km)
    public static final int PA_TRIP_AVG_ELE = 0x2170107a;       // TS_TripAverageEnConsumption (double kWh/100km)
    // Newly verified GeelyVehicleProperty IDs from IP753 LgeCarService.apk (caros-dump):
    public static final int PA_DTE_INDICATED = 0x21701068;      // TS_DTEIndicated
    public static final int PA_DTE_HV_BATT = 0x21701069;        // TS_DTEHVBattIndicated
    public static final int PA_TRIP_DISTANCE = 0x21701071;      // TS_TripDistance
    public static final int PA_TRIP_TIME = 0x21701072;          // TS_TripTime
    public static final int PA_FUEL_STATS_10 = 0x21701073;      // TS_fuelStats10 (double[])
    public static final int PA_FUEL_STATS_100 = 0x21701074;     // TS_fuelStats100 (double[])
    public static final int PA_ENERGY_STATS_10 = 0x21701075;    // TS_energyStats10 (double[])
    public static final int PA_ENERGY_STATS_100 = 0x21701076;   // TS_energyStats100 (double[])
    public static final int PA_ENERGY_RE_STATS_10 = 0x21701077; // TS_energyReStats10 (double[])
    public static final int PA_ENERGY_RE_STATS_100 = 0x21701078;// TS_energyReStats100 (double[])
    public static final int PA_ENG_COOLT_INDCN = 0x2170108b;    // PA_DI_EngCooltIndcn (enum)
    public static final int PA_ENG_OIL_LVL_STS = 0x2170108c;    // PA_DI_EngOilLvlSts (enum)
    public static final int PA_ENG_FU_CNS_FILD = 0x21701090;    // PA_DI_EngFuCnsFild (int32)
    public static final int PA_ENG_HR_TO_SRV = 0x217010a3;      // PA_DI_EngHrToSrv (int32)
    public static final int SENSOR_RPM = 1050880;               // 0x00100900
    public static final int SENSOR_ACCELERATOR_DEPTH = 1053696; // 0x00101400
    public static final int SENSOR_COOLANT_TEMP = 1052416;      // 0x00100f00

    private static final float RPM_RATE_HZ = 5.0f;
    private static final float OIL_RATE_HZ = 1.0f;
    private static final String LISTENER_API28 =
            "android.car.hardware.property.CarPropertyManager$CarPropertyEventListener";
    private static final String CALLBACK_API29 =
            "android.car.hardware.property.CarPropertyManager$CarPropertyEventCallback";

    private static final class CachedSample {
        volatile boolean present;
        volatile double value;
        volatile int status = -1;
        volatile long timestampNanos;
        volatile long receivedAtMs;
        final AtomicLong events = new AtomicLong();
        final AtomicInteger errors = new AtomicInteger();

        void reset() {
            present = false;
            value = 0.0;
            status = -1;
            timestampNanos = 0L;
            receivedAtMs = 0L;
            events.set(0L);
            errors.set(0);
        }
    }

    private static final Object SUB_LOCK = new Object();
    private static Object subscribedManager;
    private static Object subscribedListener;
    private static String subscribeMethodName = "";
    private static volatile String subscribeReport = "unsubscribed";
    private static final CachedSample RPM_CACHE = new CachedSample();
    private static final CachedSample OIL_CACHE = new CachedSample();

    /** Unregisters continuous VHAL listeners when CarPropertyManager disconnects or closes. */
    public static void unregister() {
        synchronized (SUB_LOCK) {
            if (subscribedManager != null && subscribedListener != null) {
                try {
                    Class<?> iface = Class.forName(
                            "registerCallback".equals(subscribeMethodName) ? CALLBACK_API29 : LISTENER_API28);
                    String unreg = "registerCallback".equals(subscribeMethodName)
                            ? "unregisterCallback" : "unregisterListener";
                    subscribedManager.getClass().getMethod(unreg, iface)
                            .invoke(subscribedManager, subscribedListener);
                } catch (Throwable ignored) {
                }
            }
            subscribedManager = null;
            subscribedListener = null;
            subscribeMethodName = "";
            subscribeReport = "unsubscribed";
            RPM_CACHE.reset();
            OIL_CACHE.reset();
        }
    }

    private static void ensureSubscribed(Object properties) {
        if (properties == null) return;
        synchronized (SUB_LOCK) {
            if (subscribedManager == properties && subscribedListener != null) return;
            unregister();
            // Try API 28 CarPropertyEventListener first (verified against IP753 ecarx.adapterapi.jar).
            if (trySubscribe(properties, LISTENER_API28, "registerListener")) return;
            // Fallback for API 29+ emulators/devices.
            trySubscribe(properties, CALLBACK_API29, "registerCallback");
        }
    }

    private static boolean trySubscribe(Object properties, String ifaceName, String methodName) {
        try {
            Class<?> iface = Class.forName(ifaceName);
            Method reg = properties.getClass().getMethod(methodName, iface, int.class, float.class);
            InvocationHandler handler = (proxy, method, args) -> {
                String name = method.getName();
                if ("onChangeEvent".equals(name) && args != null && args.length == 1 && args[0] != null) {
                    recordEvent(args[0]);
                } else if ("onErrorEvent".equals(name) && args != null && args.length >= 1 && args[0] instanceof Number) {
                    int propId = ((Number) args[0]).intValue();
                    if (propId == VHAL_ENGINE_RPM) RPM_CACHE.errors.incrementAndGet();
                    else if (propId == VHAL_ENGINE_OIL_TEMP) OIL_CACHE.errors.incrementAndGet();
                } else if ("hashCode".equals(name)) {
                    return System.identityHashCode(proxy);
                } else if ("equals".equals(name)) {
                    return args != null && args.length == 1 && proxy == args[0];
                } else if ("toString".equals(name)) {
                    return "OfficialClusterTelemetry$" + methodName;
                }
                return null;
            };
            Object listener = Proxy.newProxyInstance(iface.getClassLoader(), new Class<?>[]{iface}, handler);
            boolean rpmOk = Boolean.TRUE.equals(reg.invoke(properties, listener, VHAL_ENGINE_RPM, RPM_RATE_HZ));
            boolean oilOk = Boolean.TRUE.equals(reg.invoke(properties, listener, VHAL_ENGINE_OIL_TEMP, OIL_RATE_HZ));
            if (rpmOk || oilOk) {
                subscribedManager = properties;
                subscribedListener = listener;
                subscribeMethodName = methodName;
                subscribeReport = methodName + ":rpm=" + rpmOk + ",oil=" + oilOk;
                return true;
            }
            subscribeReport = methodName + ":rejected(rpm=" + rpmOk + ",oil=" + oilOk + ")";
        } catch (Throwable error) {
            Throwable cause = unwrap(error);
            subscribeReport = methodName + ":" + cause.getClass().getSimpleName() + ":" + cause.getMessage();
        }
        return false;
    }

    private static void recordEvent(Object event) {
        try {
            int propId = ((Number) event.getClass().getMethod("getPropertyId").invoke(event)).intValue();
            CachedSample slot = propId == VHAL_ENGINE_RPM ? RPM_CACHE
                    : (propId == VHAL_ENGINE_OIL_TEMP ? OIL_CACHE : null);
            if (slot == null) return;
            int status = ((Number) event.getClass().getMethod("getStatus").invoke(event)).intValue();
            long ts = 0L;
            try {
                Object tsObj = event.getClass().getMethod("getTimestamp").invoke(event);
                if (tsObj instanceof Number) ts = ((Number) tsObj).longValue();
            } catch (Throwable ignored) {}
            Object raw = event.getClass().getMethod("getValue").invoke(event);
            if (status == 0 && raw instanceof Number) {
                double v = ((Number) raw).doubleValue();
                if (Double.isFinite(v)) {
                    slot.value = v;
                    slot.status = status;
                    slot.timestampNanos = ts;
                    slot.receivedAtMs = System.currentTimeMillis();
                    slot.present = true;
                    slot.events.incrementAndGet();
                }
            }
        } catch (Throwable ignored) {
        }
    }

    private static volatile String lastDiagSummary = "";
    private static volatile long lastDiagAtMs = 0L;
    private static volatile String cachedCarSensorTypes = null;
    private static volatile Object cachedCarSensorFor = null;

    private final Object properties;
    private final Object sdkCar;
    private final Object androidCar;

    public OfficialClusterTelemetry(Object properties, Object sdkCar) {
        this(properties, sdkCar, null);
    }

    public OfficialClusterTelemetry(Object properties, Object sdkCar, Object androidCar) {
        this.properties = properties;
        this.sdkCar = sdkCar;
        this.androidCar = androidCar;
    }

    public JSONObject appendTo(JSONObject fields) throws Exception {
        long elapsed = 0L;
        try { elapsed = SystemClock.elapsedRealtime(); } catch (Throwable ignored) {}
        return appendTo(fields, System.currentTimeMillis(), elapsed);
    }

    public JSONObject appendTo(JSONObject fields, long now, long elapsed) throws Exception {
        Object sensors = safeCall(sdkCar, "getSensorManager");
        ensureSubscribed(properties);

        // 1. Engine RPM: prefer continuous VHAL callback cache, fallback to getProperty, then AdaptAPI ISensor,
        //    and finally android.car.hardware.CarSensorManager.
        //    Note: IP753 VHAL exposes 0x11600305 descriptor with value=0.0 and timestamp=0 (never updated by QNX/MICOM).
        JSONObject vhalRpm = readVhalFloat(VHAL_ENGINE_RPM, RPM_CACHE, "Android VHAL ENGINE_RPM",
                "rpm", 0.0, 10000.0, now, elapsed);
        if (vhalRpm.optBoolean("valid")
                && "getProperty".equals(vhalRpm.optString("channel"))
                && vhalRpm.optDouble("value", -1.0) == 0.0
                && vhalRpm.optLong("sourceTimestampNanos", -1L) == 0L
                && RPM_CACHE.events.get() == 0L) {
            putReason(vhalRpm, "VHAL_STALE_DEFAULT_ZERO");
        }
        JSONObject rpm = vhalRpm;
        JSONObject iSensorRpm = null;
        if (!vhalRpm.optBoolean("valid") || vhalRpm.optDouble("value", -1.0) == 0.0) {
            iSensorRpm = readSensorFloat(sensors, SENSOR_RPM,
                    "AdaptAPI ISensor RPM", "rpm", 0.0, 10000.0, now, elapsed);
            if (iSensorRpm.optBoolean("valid")
                    && (!vhalRpm.optBoolean("valid") || iSensorRpm.optDouble("value", 0.0) > 0.0)) {
                rpm = iSensorRpm;
            }
        }
        String carSensorDiag = probeCarSensorRpm(now, elapsed, rpm);
        if (rpm.optBoolean("valid") && rpm.optDouble("value", 0.0) > 0.0) {
            // Keep chosen valid RPM
        } else if (carSensorDiag.startsWith("valid=")) {
            try {
                double csVal = Double.parseDouble(carSensorDiag.substring(6).split("[,\\s]")[0]);
                if (Double.isFinite(csVal) && csVal > 0.0 && csVal <= 10000.0) {
                    rpm = validField("Android CarSensorManager SENSOR_TYPE_RPM", "rpm", csVal, now, elapsed);
                }
            } catch (Throwable ignored) {}
        }
        fields.put("rpm", rpm);

        // 2. Engine oil temperature (continuous VHAL ENGINE_OIL_TEMP).
        JSONObject oilTemp = readVhalFloat(VHAL_ENGINE_OIL_TEMP, OIL_CACHE, "Android VHAL ENGINE_OIL_TEMP",
                "°C", -60.0, 220.0, now, elapsed);
        fields.put("engineOilTemp", oilTemp);

        // 3. Throttle / accelerator depth (%).
        JSONObject throttle = readSensorFloat(sensors, SENSOR_ACCELERATOR_DEPTH,
                "AdaptAPI ISensor ACCELERATOR_DEPTH", "%", 0.0, 100.0, now, elapsed);
        fields.put("throttlePosition", throttle);

        // 4. Coolant temperature (°C). Note: IP753 VHAL property table does not expose ENGINE_COOLANT_TEMP (0x11600301).
        JSONObject coolant = readSensorFloat(sensors, SENSOR_COOLANT_TEMP,
                "AdaptAPI ISensor COOLANT_TEMP", "°C", -60.0, 200.0, now, elapsed);
        fields.put("engineCoolantTemperature", coolant);

        // 5. Trip computer via ITripData + IP753 Geely PA fallbacks.
        readTripData(fields, now, elapsed);

        // 6. Newly exported IP753 Geely PA indicators & energy/fuel stats (verified=false until live car check).
        readExtendedPaSignals(fields, now, elapsed);

        emitDiag(now, vhalRpm, iSensorRpm, carSensorDiag, oilTemp);

        return new JSONObject()
                .put("rpmValid", rpm.optBoolean("valid"))
                .put("oilTempValid", oilTemp.optBoolean("valid"))
                .put("throttleValid", throttle.optBoolean("valid"))
                .put("coolantValid", coolant.optBoolean("valid"));
    }

    private String probeCarSensorRpm(long now, long elapsed, JSONObject currentRpm) {
        if (androidCar == null) return "no-androidCar";
        try {
            Object csm = androidCar.getClass().getMethod("getCarManager", String.class).invoke(androidCar, "sensor");
            if (csm == null) return "csm=null";
            if (cachedCarSensorFor != csm) {
                cachedCarSensorFor = csm;
                try {
                    int[] supported = (int[]) csm.getClass().getMethod("getSupportedSensors").invoke(csm);
                    StringBuilder sb = new StringBuilder();
                    if (supported != null) {
                        for (int i = 0; i < Math.min(supported.length, 32); i++) {
                            if (i > 0) sb.append(',');
                            sb.append("0x").append(Integer.toHexString(supported[i]));
                        }
                    }
                    cachedCarSensorTypes = sb.toString();
                } catch (Throwable e) {
                    cachedCarSensorTypes = "err:" + unwrap(e).getClass().getSimpleName();
                }
            }
            int rpmType = VHAL_ENGINE_RPM;
            try {
                rpmType = Class.forName("android.car.hardware.CarSensorManager")
                        .getField("SENSOR_TYPE_RPM").getInt(null);
            } catch (Throwable ignored) {}
            Object ev = csm.getClass().getMethod("getLatestSensorEvent", int.class).invoke(csm, rpmType);
            if (ev == null) return "type=0x" + Integer.toHexString(rpmType) + ",ev=null";
            Object rpmData = null;
            try {
                rpmData = ev.getClass().getMethod("getRpmData",
                        Class.forName("android.car.hardware.CarSensorEvent$RpmData")).invoke(ev, new Object[]{null});
            } catch (Throwable ignored) {}
            if (rpmData != null) {
                float rv = rpmData.getClass().getField("rpm").getFloat(rpmData);
                return "valid=" + rv + ",type=0x" + Integer.toHexString(rpmType);
            }
            float[] fv = (float[]) ev.getClass().getField("floatValues").get(ev);
            if (fv != null && fv.length > 0) {
                return "valid=" + fv[0] + ",rawFloat=true,type=0x" + Integer.toHexString(rpmType);
            }
            return "type=0x" + Integer.toHexString(rpmType) + ",empty";
        } catch (Throwable e) {
            Throwable c = unwrap(e);
            return "err:" + c.getClass().getSimpleName() + ":" + c.getMessage();
        }
    }

    private static void emitDiag(long now, JSONObject vhalRpm, JSONObject iSensorRpm,
                                 String carSensorDiag, JSONObject oilTemp) {
        try {
            String summary = subscribeReport
                    + "|v=" + vhalRpm.optBoolean("valid") + ":" + vhalRpm.opt("value")
                    + ":" + vhalRpm.optString("channel") + ":" + vhalRpm.optString("reason")
                    + "|evt=" + RPM_CACHE.events.get() + "/" + RPM_CACHE.errors.get()
                    + "|is=" + (iSensorRpm == null ? "skip" : (iSensorRpm.optBoolean("valid") + ":" + iSensorRpm.opt("value") + ":" + iSensorRpm.optString("reason")))
                    + "|cs=" + carSensorDiag
                    + "|oil=" + oilTemp.optBoolean("valid") + ":" + oilTemp.opt("value") + ":" + oilTemp.optString("channel") + ":" + OIL_CACHE.events.get();
            if (!summary.equals(lastDiagSummary) || now - lastDiagAtMs >= 5000L) {
                lastDiagSummary = summary;
                lastDiagAtMs = now;
                UniLog.i(LogTags.VEHICLE, "动力遥测诊断",
                        "sub", subscribeReport,
                        "vhalValid", vhalRpm.optBoolean("valid"),
                        "vhalVal", vhalRpm.opt("value"),
                        "vhalCh", vhalRpm.optString("channel"),
                        "vhalSt", vhalRpm.opt("halStatus"),
                        "vhalEvt", RPM_CACHE.events.get(),
                        "vhalErr", RPM_CACHE.errors.get(),
                        "vhalTs", vhalRpm.opt("sourceTimestampNanos"),
                        "vhalReason", vhalRpm.optString("reason"),
                        "iSensor", iSensorRpm == null ? "skip" : (iSensorRpm.optBoolean("valid") + ":" + iSensorRpm.opt("value") + ":" + iSensorRpm.optString("reason")),
                        "carSensor", carSensorDiag,
                        "carSensorTypes", cachedCarSensorTypes,
                        "oilValid", oilTemp.optBoolean("valid"),
                        "oilVal", oilTemp.opt("value"),
                        "oilCh", oilTemp.optString("channel"),
                        "oilEvt", OIL_CACHE.events.get());
            }
        } catch (Throwable ignored) {
        }
    }

    private JSONObject readVhalFloat(int propertyId, CachedSample cache, String source, String unit,
                                     double min, double max, long now, long elapsed) {
        JSONObject out = baseField(source, unit, propertyId, now, elapsed);
        try {
            out.put("subscription", subscribeReport)
                    .put("eventCount", cache.events.get())
                    .put("errorCount", cache.errors.get());
        } catch (Exception ignored) {}
        if (cache.present && cache.status == 0) {
            double v = cache.value;
            if (Double.isFinite(v) && v >= min && v <= max) {
                try {
                    out.put("valid", true)
                            .put("value", v)
                            .put("halStatus", 0)
                            .put("channel", "callback")
                            .put("sourceTimestampNanos", cache.timestampNanos)
                            .put("updatedAtMs", cache.receivedAtMs > 0 ? cache.receivedAtMs : now)
                            .put("reason", "");
                    return out;
                } catch (Exception ignored) {}
            }
        }
        if (properties == null) return putReason(out, "PROPERTY_MANAGER_UNAVAILABLE");
        try {
            Object sample = properties.getClass()
                    .getMethod("getProperty", Class.class, int.class, int.class)
                    .invoke(properties, Float.class, propertyId, 0);
            if (sample == null) return putReason(out, "HAL_ABSENT");
            int status = ((Number) sample.getClass().getMethod("getStatus").invoke(sample)).intValue();
            out.put("halStatus", status).put("channel", "getProperty");
            try {
                Object ts = sample.getClass().getMethod("getTimestamp").invoke(sample);
                if (ts instanceof Number) out.put("sourceTimestampNanos", ((Number) ts).longValue());
            } catch (Throwable ignored) {}
            if (status != 0) return putReason(out, "HAL_UNAVAILABLE");
            Object raw = sample.getClass().getMethod("getValue").invoke(sample);
            if (!(raw instanceof Number)) return putReason(out, "HAL_TYPE");
            double v = ((Number) raw).doubleValue();
            if (!Double.isFinite(v) || v < min || v > max) {
                return putReason(out, "OUT_OF_RANGE:" + v);
            }
            out.put("valid", true).put("value", v).put("reason", "");
        } catch (Throwable error) {
            Throwable cause = unwrap(error);
            putReason(out, cause.getClass().getSimpleName() + ":" + cause.getMessage());
        }
        return out;
    }

    private JSONObject readSensorFloat(Object sensors, int sensorId, String source, String unit,
                                       double min, double max, long now, long elapsed) {
        JSONObject out = baseField(source, unit, sensorId, now, elapsed);
        if (sensors == null) return putReason(out, "SENSOR_MANAGER_UNAVAILABLE");
        try {
            Object supported = invokeOneInt(sensors, "isSensorSupported", sensorId);
            if (supported != null) {
                String status = String.valueOf(supported).toLowerCase(java.util.Locale.ROOT);
                out.put("supportStatus", status);
                if (!status.contains("active") || status.contains("notactive") || status.contains("notavailable")) {
                    return putReason(out, "SENSOR_UNSUPPORTED:" + status);
                }
            }
            Object raw = invokeOneInt(sensors, "getSensorLatestValue", sensorId);
            if (!(raw instanceof Number)) return putReason(out, "SENSOR_TYPE");
            double v = ((Number) raw).doubleValue();
            if (!Double.isFinite(v) || v < min || v > max) {
                return putReason(out, "OUT_OF_RANGE:" + v);
            }
            out.put("valid", true).put("value", v).put("reason", "");
        } catch (Throwable error) {
            Throwable cause = unwrap(error);
            putReason(out, cause.getClass().getSimpleName() + ":" + cause.getMessage());
        }
        return out;
    }

    private void readTripData(JSONObject fields, long now, long elapsed) throws Exception {
        Object hev = safeCall(sdkCar, "getHevManager");
        Object trip = safeCall(hev, "getTripData");
        Object driving = trip != null ? safeCall(trip, "getLatestDrivingInfo") : null;
        Object energy = trip != null ? safeCall(trip, "getLatestAvgEnergyInfo") : null;

        // Trip distance (km): prefer IP753 PA TS_OdometerTripMeter2 (0x2170106b,
        // verified km on car) because AdaptAPI ITripData.getTripDistance() was
        // observed returning meters (3000.0 after 3 km driven) on IP753 build 2153.
        JSONObject tripDist = readPaDouble(PA_TRIP_ODOMETER_2, "Geely PA TS_OdometerTripMeter2",
                "km", 0.0, 100000.0, false, now, elapsed);
        if (!tripDist.optBoolean("valid")) {
            String paReason = tripDist.optString("reason");
            String distDiag = trip == null ? "TRIP_DATA_UNAVAILABLE" : (driving == null ? "DRIVING_INFO_NULL" : "");
            if (driving != null) {
                Object distRaw = safeCall(driving, "getTripDistance");
                if (distRaw instanceof Number) {
                    double d = ((Number) distRaw).doubleValue();
                    if (Double.isFinite(d) && d >= 0 && d <= 100000) {
                        tripDist = validField("AdaptAPI ITripData.getTripDistance", "km", d, now, elapsed)
                                .put("raw", distRaw)
                                .put("fallbackFrom", paReason);
                    } else {
                        distDiag = "OUT_OF_RANGE:" + distRaw;
                    }
                } else {
                    distDiag = "DIST_RAW_NULL:" + distRaw;
                }
            }
            if (!tripDist.optBoolean("valid")) {
                putReason(tripDist, paReason + (distDiag.isEmpty() ? "" : ";driving=" + distDiag));
            }
        }
        fields.put("tripDistance", tripDist);

        // Trip duration: IP753 ITripData.getTripDuration() returns milliseconds (verified live: +180000 per 3 min).
        // Convert to seconds and keep raw ms for auditability.
        if (driving != null) {
            Object durRaw = safeCall(driving, "getTripDuration");
            if (durRaw instanceof Number) {
                long durMs = ((Number) durRaw).longValue();
                if (durMs >= 0 && durMs <= 1000000000L) {
                    fields.put("tripDuration", validField("AdaptAPI ITripData.getTripDuration", "s", durMs / 1000.0, now, elapsed)
                            .put("raw", durMs)
                            .put("sourceUnit", "ms"));
                } else {
                    fields.put("tripDuration", putReason(baseField("AdaptAPI ITripData.getTripDuration", "s", 0, now, elapsed),
                            "OUT_OF_RANGE:" + durMs).put("raw", durMs));
                }
            }
        }

        // Avg fuel consumption (L/100km): prefer IP753 PA TS_TripAverageConsumption (0x21701070),
        // fallback to ITripData driving/avgEnergy info.
        JSONObject avgFuel = readPaDouble(PA_TRIP_AVG_FUEL, "Geely PA TS_TripAverageConsumption",
                "L/100km", 0.0, 99.9, false, now, elapsed);
        if (!avgFuel.optBoolean("valid")) {
            String paReason = avgFuel.optString("reason");
            Object dFuel = driving != null ? safeCall(driving, "getTripFuelConsumption") : null;
            Object eFuel = energy != null ? safeCall(energy, "getAvgFuelConsumption") : null;
            JSONObject fallback = pickFinite("AdaptAPI ITripData.getTripFuelConsumption", "L/100km", dFuel, 0.0, 99.9, now, elapsed);
            if (fallback == null) {
                fallback = pickFinite("AdaptAPI ITripData.getAvgFuelConsumption", "L/100km", eFuel, 0.0, 99.9, now, elapsed);
            }
            if (fallback != null) {
                fallback.put("fallbackFrom", paReason);
                avgFuel = fallback;
            } else {
                putReason(avgFuel, paReason + ";driving=" + dFuel + ";avg=" + eFuel);
            }
        }
        fields.put("avgFuelConsumption", avgFuel);

        // Avg electric consumption (kWh/100km): prefer IP753 PA TS_TripAverageEnConsumption (0x2170107a,
        // proto3 may omit availability tag when 0/unset), fallback to ITripData driving/avgEnergy info.
        JSONObject avgEle = readPaDouble(PA_TRIP_AVG_ELE, "Geely PA TS_TripAverageEnConsumption",
                "kWh/100km", 0.0, 99.9, true, now, elapsed);
        if (!avgEle.optBoolean("valid")) {
            String paReason = avgEle.optString("reason");
            Object dEle = driving != null ? safeCall(driving, "getTripEleConsumption") : null;
            Object eEle = energy != null ? safeCall(energy, "getAvgEleConsumption") : null;
            JSONObject fallback = pickFinite("AdaptAPI ITripData.getTripEleConsumption", "kWh/100km", dEle, 0.0, 99.9, now, elapsed);
            if (fallback == null) {
                fallback = pickFinite("AdaptAPI ITripData.getAvgEleConsumption", "kWh/100km", eEle, 0.0, 99.9, now, elapsed);
            }
            if (fallback != null) {
                fallback.put("fallbackFrom", paReason);
                avgEle = fallback;
            } else {
                putReason(avgEle, paReason + ";driving=" + dEle + ";avg=" + eEle);
            }
        }
        fields.put("avgEleConsumption", avgEle);
    }

    private void readExtendedPaSignals(JSONObject fields, long now, long elapsed) throws Exception {
        fields.put("engineCoolantIndicator", readPaEnum(PA_ENG_COOLT_INDCN,
                "Geely PA PA_DI_EngCooltIndcn", now, elapsed, OfficialClusterTelemetry::coolantIndcnLabel));
        fields.put("engineOilLevelStatus", readPaEnum(PA_ENG_OIL_LVL_STS,
                "Geely PA PA_DI_EngOilLvlSts", now, elapsed, OfficialClusterTelemetry::oilLevelLabel));
        fields.put("filteredFuelConsumption", readPaInt(PA_ENG_FU_CNS_FILD,
                "Geely PA PA_DI_EngFuCnsFild", "raw", 0, 100000, false, now, elapsed));
        fields.put("engineHoursToService", readPaInt(PA_ENG_HR_TO_SRV,
                "Geely PA PA_DI_EngHrToSrv", "h", 0, 100000, false, now, elapsed));
        fields.put("dteFuelPa", readPaInt(PA_DTE_INDICATED,
                "Geely PA TS_DTEIndicated", "km", 0, 3000, false, now, elapsed));
        fields.put("dteEvPa", readPaInt(PA_DTE_HV_BATT,
                "Geely PA TS_DTEHVBattIndicated", "km", 0, 1500, false, now, elapsed));
        fields.put("tripDistancePa", readPaDouble(PA_TRIP_DISTANCE,
                "Geely PA TS_TripDistance", "km", 0.0, 100000.0, true, now, elapsed));
        fields.put("tripTimePa", readPaInt(PA_TRIP_TIME,
                "Geely PA TS_TripTime", "raw", 0, 100000000, true, now, elapsed));
        fields.put("fuelStats10", readPaDoubleArray(PA_FUEL_STATS_10,
                "Geely PA TS_fuelStats10", "L/100km", now, elapsed));
        fields.put("fuelStats100", readPaDoubleArray(PA_FUEL_STATS_100,
                "Geely PA TS_fuelStats100", "L/100km", now, elapsed));
        fields.put("energyStats10", readPaDoubleArray(PA_ENERGY_STATS_10,
                "Geely PA TS_energyStats10", "kWh/100km", now, elapsed));
        fields.put("energyStats100", readPaDoubleArray(PA_ENERGY_STATS_100,
                "Geely PA TS_energyStats100", "kWh/100km", now, elapsed));
        fields.put("energyReStats10", readPaDoubleArray(PA_ENERGY_RE_STATS_10,
                "Geely PA TS_energyReStats10", "kWh/100km", now, elapsed));
        fields.put("energyReStats100", readPaDoubleArray(PA_ENERGY_RE_STATS_100,
                "Geely PA TS_energyReStats100", "kWh/100km", now, elapsed));
    }

    private interface IntLabeler { String label(int v); }

    static String coolantIndcnLabel(int raw) {
        switch (raw) {
            case 0: return "MsgNoWarn";
            case 1: return "EngTHiToSpdRedn";
            case 2: return "EngTHiToStopSafe";
            case 3: return "EngTHiToEngStop";
            case 4: return "EngTHiToMan";
            case 5: return "CooltLvlLoToEngStop";
            case 6: return "CooltLvlLoToStopSafe";
            case 7: return "CooltLvlLoToMan";
            case 8: return "CooltLvlLoToLvlChk";
            case 9: return "MsgSrvRqrd";
            default: return "UNKNOWN:" + raw;
        }
    }

    static String oilLevelLabel(int raw) {
        switch (raw) {
            case 0: return "OilLvlOk";
            case 1: return "OilLvlLo1";
            case 2: return "OilLvlLo2";
            case 3: return "OilLvlHi";
            case 4: return "OilLvlSrvRqrd";
            case 5: return "Resd";
            default: return "UNKNOWN:" + raw;
        }
    }

    private JSONObject readPaEnum(int propertyId, String source, long now, long elapsed, IntLabeler labeler) {
        JSONObject out = baseField(source, "", propertyId, now, elapsed);
        if (properties == null) return putReason(out, "PROPERTY_MANAGER_UNAVAILABLE");
        try {
            Object sample = properties.getClass()
                    .getMethod("getProperty", Class.class, int.class, int.class)
                    .invoke(properties, byte[].class, propertyId, 0);
            if (sample == null) return putReason(out, "HAL_ABSENT");
            int status = ((Number) sample.getClass().getMethod("getStatus").invoke(sample)).intValue();
            out.put("halStatus", status);
            if (status != 0) return putReason(out, "HAL_UNAVAILABLE");
            Object raw = sample.getClass().getMethod("getValue").invoke(sample);
            if (!(raw instanceof byte[])) return putReason(out, "HAL_TYPE");
            OfficialCarPayload pa = OfficialCarPayload.parse((byte[]) raw);
            out.put("availabilityRaw", pa.availability == null ? JSONObject.NULL : pa.availability);
            if (pa.availability != null && !pa.active()) return putReason(out, "PA_NOT_ACTIVE");
            Integer v = pa.integerData();
            if (v == null) return putReason(out, "PA_DATA_MISSING");
            out.put("valid", true).put("value", labeler.label(v)).put("raw", v).put("reason", "");
        } catch (Throwable error) {
            Throwable cause = unwrap(error);
            putReason(out, cause.getClass().getSimpleName() + ":" + cause.getMessage());
        }
        return out;
    }

    private JSONObject readPaInt(int propertyId, String source, String unit,
                                 int min, int max, boolean allowOmittedAvailability,
                                 long now, long elapsed) {
        JSONObject out = baseField(source, unit, propertyId, now, elapsed);
        if (properties == null) return putReason(out, "PROPERTY_MANAGER_UNAVAILABLE");
        try {
            Object sample = properties.getClass()
                    .getMethod("getProperty", Class.class, int.class, int.class)
                    .invoke(properties, byte[].class, propertyId, 0);
            if (sample == null) return putReason(out, "HAL_ABSENT");
            int status = ((Number) sample.getClass().getMethod("getStatus").invoke(sample)).intValue();
            out.put("halStatus", status);
            if (status != 0) return putReason(out, "HAL_UNAVAILABLE");
            Object raw = sample.getClass().getMethod("getValue").invoke(sample);
            if (!(raw instanceof byte[])) return putReason(out, "HAL_TYPE");
            OfficialCarPayload pa = OfficialCarPayload.parse((byte[]) raw);
            out.put("availabilityRaw", pa.availability == null ? JSONObject.NULL : pa.availability);
            if (pa.availability != null && !pa.active()) return putReason(out, "PA_NOT_ACTIVE");
            if (pa.availability == null && !allowOmittedAvailability) return putReason(out, "PA_AVAILABILITY_MISSING");
            Integer v = pa.integerData();
            if (v == null) return putReason(out, "PA_DATA_MISSING");
            if (v < min || v > max) return putReason(out, "OUT_OF_RANGE:" + v);
            out.put("valid", true).put("value", v).put("raw", v).put("reason", "");
        } catch (Throwable error) {
            Throwable cause = unwrap(error);
            putReason(out, cause.getClass().getSimpleName() + ":" + cause.getMessage());
        }
        return out;
    }

    private JSONObject readPaDoubleArray(int propertyId, String source, String unit,
                                         long now, long elapsed) {
        JSONObject out = baseField(source, unit, propertyId, now, elapsed);
        if (properties == null) return putReason(out, "PROPERTY_MANAGER_UNAVAILABLE");
        try {
            Object sample = properties.getClass()
                    .getMethod("getProperty", Class.class, int.class, int.class)
                    .invoke(properties, byte[].class, propertyId, 0);
            if (sample == null) return putReason(out, "HAL_ABSENT");
            int status = ((Number) sample.getClass().getMethod("getStatus").invoke(sample)).intValue();
            out.put("halStatus", status);
            if (status != 0) return putReason(out, "HAL_UNAVAILABLE");
            Object raw = sample.getClass().getMethod("getValue").invoke(sample);
            if (!(raw instanceof byte[])) return putReason(out, "HAL_TYPE");
            OfficialCarPayload pa = OfficialCarPayload.parse((byte[]) raw);
            out.put("availabilityRaw", pa.availability == null ? JSONObject.NULL : pa.availability);
            if (pa.availability != null && !pa.active()) return putReason(out, "PA_NOT_ACTIVE");
            java.util.List<Double> values = pa.doubleArrayData();
            if (values.isEmpty()) return putReason(out, "PA_ARRAY_EMPTY");
            JSONArray arr = new JSONArray();
            for (Double d : values) {
                arr.put(d != null && Double.isFinite(d) ? d : JSONObject.NULL);
            }
            out.put("valid", true).put("value", arr).put("count", arr.length()).put("reason", "");
        } catch (Throwable error) {
            Throwable cause = unwrap(error);
            putReason(out, cause.getClass().getSimpleName() + ":" + cause.getMessage());
        }
        return out;
    }

    private JSONObject readPaDouble(int propertyId, String source, String unit,
                                    double min, double max, boolean allowOmittedAvailability,
                                    long now, long elapsed) {
        JSONObject out = baseField(source, unit, propertyId, now, elapsed);
        if (properties == null) return putReason(out, "PROPERTY_MANAGER_UNAVAILABLE");
        try {
            Object sample = properties.getClass()
                    .getMethod("getProperty", Class.class, int.class, int.class)
                    .invoke(properties, byte[].class, propertyId, 0);
            if (sample == null) return putReason(out, "HAL_ABSENT");
            int status = ((Number) sample.getClass().getMethod("getStatus").invoke(sample)).intValue();
            out.put("halStatus", status);
            try {
                Object ts = sample.getClass().getMethod("getTimestamp").invoke(sample);
                if (ts instanceof Number) out.put("sourceTimestampNanos", ((Number) ts).longValue());
            } catch (Throwable ignored) {}
            if (status != 0) return putReason(out, "HAL_UNAVAILABLE");
            Object raw = sample.getClass().getMethod("getValue").invoke(sample);
            if (!(raw instanceof byte[])) return putReason(out, "HAL_TYPE");
            OfficialCarPayload pa = OfficialCarPayload.parse((byte[]) raw);
            out.put("availabilityRaw", pa.availability == null ? JSONObject.NULL : pa.availability);
            out.put("formatRaw", pa.format == null ? JSONObject.NULL : pa.format);
            out.put("statusRaw", pa.status == null ? JSONObject.NULL : pa.status);
            if (pa.availability != null && !pa.active()) {
                return putReason(out, "PA_NOT_ACTIVE");
            }
            if (pa.availability == null && !allowOmittedAvailability) {
                return putReason(out, "PA_AVAILABILITY_MISSING");
            }
            Double v = pa.doubleData();
            if (v == null) return putReason(out, "PA_DATA_MISSING");
            if (!Double.isFinite(v) || v < min || v > max) {
                return putReason(out, "OUT_OF_RANGE:" + v);
            }
            out.put("valid", true).put("value", v).put("raw", v).put("reason", "");
        } catch (Throwable error) {
            Throwable cause = unwrap(error);
            putReason(out, cause.getClass().getSimpleName() + ":" + cause.getMessage());
        }
        return out;
    }

    private static JSONObject pickFinite(String source, String unit, Object raw,
                                         double min, double max, long now, long elapsed) throws Exception {
        if (!(raw instanceof Number)) return null;
        double v = ((Number) raw).doubleValue();
        if (!Double.isFinite(v) || v < min || v > max) return null;
        return validField(source, unit, v, now, elapsed).put("raw", raw);
    }

    private static JSONObject baseField(String source, String unit, int id, long now, long elapsed) {
        JSONObject out = new JSONObject();
        try {
            out.put("source", source)
                    .put("unit", unit)
                    .put("propertyId", id)
                    .put("valid", false)
                    .put("writable", false)
                    .put("verified", false)
                    .put("unitVerified", false)
                    .put("updatedAtMs", now)
                    .put("updatedAtElapsedMs", elapsed);
        } catch (Exception ignored) {
        }
        return out;
    }

    private static JSONObject validField(String source, String unit, double value, long now, long elapsed) {
        JSONObject out = baseField(source, unit, 0, now, elapsed);
        try {
            out.put("valid", true).put("value", value).put("reason", "");
        } catch (Exception ignored) {
        }
        return out;
    }

    private static JSONObject putReason(JSONObject out, String reason) {
        try {
            out.put("valid", false).put("reason", reason == null ? "" : reason);
        } catch (Exception ignored) {
        }
        return out;
    }

    private static Object safeCall(Object target, String method) {
        if (target == null) return null;
        try {
            Method m = target.getClass().getMethod(method);
            return m.invoke(target);
        } catch (Throwable ignored) {
            return null;
        }
    }

    private static Object invokeOneInt(Object target, String method, int arg) throws Exception {
        Method m = target.getClass().getMethod(method, int.class);
        return m.invoke(target, arg);
    }

    private static Throwable unwrap(Throwable t) {
        Throwable cur = t;
        while (cur instanceof InvocationTargetException && cur.getCause() != null) {
            cur = cur.getCause();
        }
        return cur;
    }
}
