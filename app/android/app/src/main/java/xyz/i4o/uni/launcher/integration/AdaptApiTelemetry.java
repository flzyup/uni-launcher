package xyz.i4o.uni.launcher.integration;

import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.util.HashMap;
import java.util.Map;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * AdaptAPI-only telemetry for cars that expose {@code ICar} but not the
 * DCY11 property channel.
 *
 * <p>09-OSN (ordinary uid, AdaptAPI 1.1.18.12) and 23-01-OSN-1.5 (AdaptAPI
 * 1.1.21.3) have {@code Car.create} → {@code ISensor} / {@code ICarFunction} /
 * {@code ICarInfo}, and do not have {@code se.cevt.vehiclesignals} or the
 * {@code 0x2140}/{@code 0x2170} VHAL properties. This helper reads and writes
 * those public interfaces by reflection. It never opens a second {@code Car}.
 * Physical units stay {@code unitVerified=false}.</p>
 *
 * <p>Three safeguards come from the 09 diagnostic log and the Monjaro widget
 * client: {@code 0xFF} is unavailable rather than off, {@code registerListener}
 * failures do not stop polling, and a successful {@code HVAC_FUNC_POWER} write
 * is kept when a following fan write is rejected.</p>
 */
final class AdaptApiTelemetry {
    private AdaptApiTelemetry() {}

    /** {@code ICarFunction} returns this when the value is unknown. Not off. */
    static final int UNAVAILABLE_SENTINEL = 0xFF;
    /** {@code IBcm.BCM_FUNC_DOOR_POS} on AdaptAPI 1.1.18 and 1.1.21. */
    static final int BCM_FUNC_DOOR_POS = 553779968;
    /** {@code IBcm.BCM_FUNC_DOOR} (tailgate/trunk zone {@code 0x20000000} on E03). */
    static final int BCM_FUNC_DOOR = 0x21020100;
    static final int DOOR_REAR_TRUNK = 0x20000000;
    /** {@code IHvac.HVAC_FUNC_STEERING_WHEEL_HEAT}. */
    static final int STEERING_WHEEL_HEAT = 0x10090100;
    static final String TPMS_CLASS = "com.ecarx.xui.adaptapi.tpms.TPMS";
    static final int TPMS_TIRE_LEFT_FRONT = 1;
    static final int TPMS_TIRE_LEFT_REAR = 2;
    static final int TPMS_TIRE_RIGHT_FRONT = 3;
    static final int TPMS_TIRE_RIGHT_REAR = 4;

    /**
     * Sensor ids whose {@code registerListener} throws on 09 while
     * {@code getSensorEvent} / {@code getSensorLatestValue} still work.
     * Ignition {@code 2097408}, oil level {@code 2098176}, coolant warning
     * {@code 3146752}, fuel-warning lamp {@code 3145984}.
     */
    static final int[] REGISTER_MAY_FAIL = {2097408, 2098176, 3146752, 3145984};

    /** Ids polled even when registration fails. Includes the four above. */
    static int[] polledSensorIds() {
        java.util.LinkedHashSet<Integer> ids = new java.util.LinkedHashSet<Integer>();
        for (OneOsContract.Spec spec : OneOsContract.FLOAT_SPECS)
            if (spec.carrier == OneOsContract.Carrier.SENSOR) ids.add(spec.id);
        for (OneOsContract.Spec spec : OneOsContract.INT_SPECS)
            if (spec.carrier == OneOsContract.Carrier.SENSOR) ids.add(spec.id);
        for (int id : REGISTER_MAY_FAIL) ids.add(id);
        int[] out = new int[ids.size()];
        int n = 0;
        for (Integer id : ids) out[n++] = id;
        return out;
    }

    /** Per-connection support answers and a backoff for unsupported writes. */
    static final class SupportCache {
        static final long ACTIVE_MS = 60_000L;
        static final long OTHER_MS = 3_000L;
        static final long WRITE_BACKOFF_MS = 20_000L;
        private final Map<String, String> values = new HashMap<>();
        private final Map<String, Long> at = new HashMap<>();
        private final Map<String, Long> backoffUntil = new HashMap<>();

        String sensor(Object sensors, int id, long now) {
            return query(sensors, "isSensorSupported", "s:" + id, id, null, now);
        }

        String function(Object functions, int id, Integer zone, long now) {
            String key = "f:" + id + ":" + (zone == null ? "" : zone);
            return query(functions, "isFunctionSupported", key, id, zone, now);
        }

        String info(Object info, int id, long now) {
            return query(info, "isCarInfoSupported", "i:" + id, id, null, now);
        }

        boolean backedOff(String key, long now) {
            Long until = backoffUntil.get(key);
            return until != null && now < until;
        }

        void backoff(String key, long now) { backoffUntil.put(key, now + WRITE_BACKOFF_MS); }

        private String query(Object target, String method, String key, int id, Integer zone, long now) {
            String cached = values.get(key);
            Long stamp = at.get(key);
            if (cached != null && stamp != null && now >= stamp) {
                long window = OneOsContract.supported(cached) ? ACTIVE_MS : OTHER_MS;
                if (now - stamp < window) return cached;
            }
            Object raw = null;
            if (target != null) {
                try {
                    raw = zone == null ? call(target, method, id) : call(target, method, id, zone);
                } catch (NoSuchMethodException missing) {
                    if (zone != null) {
                        try { raw = call(target, method, id); }
                        catch (Exception | LinkageError ignored) { raw = null; }
                    }
                } catch (Exception | LinkageError ignored) { raw = null; }
            }
            String name = OneOsContract.classifyStatus(raw);
            values.put(key, name);
            at.put(key, now);
            return name;
        }
    }

    /** Result of one user write. {@code rolledBack} stays false when power was kept. */
    static final class WriteOutcome {
        final String key;
        final boolean accepted;
        final boolean rolledBack;
        final String reason;

        WriteOutcome(String key, boolean accepted, boolean rolledBack, String reason) {
            this.key = key;
            this.accepted = accepted;
            this.rolledBack = rolledBack;
            this.reason = reason == null ? "" : reason;
        }
    }

    /**
     * Reads one snapshot. A failing sensor does not abort the others.
     * {@code cache} may be null.
     */
    static JSONObject read(Object sensors, Object functions, Object info, SupportCache cache) {
        return read(sensors, functions, info, null, cache);
    }

    /**
     * Reads one snapshot with optional AdaptAPI {@code TPMS} fallback for platforms
     * (such as E03) whose {@code ISensor} exposes tire warnings but not pressures.
     */
    static JSONObject read(Object sensors, Object functions, Object info, Object tpms, SupportCache cache) {
        long now = System.currentTimeMillis();
        JSONObject state = new JSONObject();
        JSONObject fields = new JSONObject();
        JSONObject climate = new JSONObject();
        JSONArray errors = new JSONArray();
        int valid = 0;
        try {
            state.put("connected", sensors != null || functions != null || info != null || tpms != null)
                    .put("writable", false).put("readOnly", false)
                    .put("source", "AdaptAPI ISensor/ICarFunction/ICarInfo")
                    .put("transport", "adaptapi")
                    .put("fields", fields).put("climate", climate)
                    .put("seatCapabilities", new JSONObject()).put("errors", errors)
                    .put("updatedAtMs", now);
            for (OneOsContract.Spec spec : OneOsContract.FLOAT_SPECS) {
                JSONObject field = readFloat(sensors, functions, info, spec, cache, now);
                fields.put(spec.key, field);
                String mirrorKey = pressureAlias(spec.key);
                if (mirrorKey != null && field.optBoolean("valid")) fields.put(mirrorKey, field);
                if (field.optBoolean("valid")) valid++;
                else errors.put(spec.key + ":" + field.optString("reason"));
            }
            valid += readTpms(tpms, fields, now, errors);
            for (OneOsContract.Spec spec : OneOsContract.INT_SPECS) {
                JSONObject field = readInt(sensors, functions, info, spec, cache, now);
                fields.put(spec.key, field);
                if (field.optBoolean("valid")) {
                    valid++;
                    if ("gear".equals(spec.key)) climate.put("gear", field.opt("value"));
                } else errors.put(spec.key + ":" + field.optString("reason"));
            }
            for (OneOsContract.Spec spec : OneOsContract.UNIT_SPECS) {
                JSONObject field = readUnit(functions, spec, cache, now);
                fields.put(spec.key, field);
                if (field.optBoolean("valid")) valid++;
                else errors.put(spec.key + ":" + field.optString("reason"));
            }
            valid += readHvac(functions, fields, climate, cache, now, errors);
            valid += readDoors(functions, fields, cache, now, errors);
            valid += readSettings(functions, fields, state, cache, now, errors);
            String powertrain = "UNKNOWN";
            JSONObject typeField = fields.optJSONObject("vehicleTypeCode");
            if (typeField != null && typeField.optBoolean("valid")) powertrain = typeField.optString("value", "UNKNOWN");
            if (!"UNKNOWN".equals(powertrain)) state.put("powertrainType", powertrain);
            JSONObject capacity = fields.optJSONObject("fuelCapacity");
            if (capacity != null && capacity.optBoolean("valid")) state.put("fuelCapacity", capacity.optDouble("value"));
            state.put("validFieldCount", valid).put("connected", valid > 0 || sensors != null || functions != null || tpms != null)
                    .put("reason", valid > 0 ? "已通过 AdaptAPI 读取" : "AdaptAPI 已连接，字段尚无有效读数");
            boolean anyWritable = false;
            JSONObject seats = state.getJSONObject("seatCapabilities");
            JSONObject climateCaps = new JSONObject();
            for (String key : new String[]{"left", "right", "fan", "power", "auto", "ac", "recirc", "sync", "blowing"}) {
                JSONObject field = fields.optJSONObject(key);
                if (field == null) continue;
                boolean writable = field.optBoolean("writable");
                anyWritable |= writable;
                climateCaps.put(key, new JSONObject().put("supported", field.optBoolean("supported"))
                        .put("readable", field.optBoolean("valid") || writable).put("writable", writable));
            }
            for (String key : new String[]{"driverHeat", "driverVent", "passengerHeat", "steeringWheelHeat"}) {
                JSONObject field = fields.optJSONObject(key);
                if (field == null) continue;
                boolean writable = field.optBoolean("writable");
                anyWritable |= writable;
                seats.put(key, new JSONObject().put("supported", field.optBoolean("supported"))
                        .put("readable", field.optBoolean("valid")).put("writable", writable)
                        .put("reason", field.optString("reason")));
            }
            state.put("climateCapabilities", climateCaps);
            state.put("writable", anyWritable);
        } catch (Exception e) {
            try { state.put("connected", false).put("reason", e.getClass().getSimpleName()); } catch (Exception ignored) {}
        }
        return state;
    }

    /**
     * Registers listeners without aborting the poll. Each id is independent:
     * {@link InvocationTargetException} on one id does not skip the rest, and
     * the caller keeps reading those ids with getters.
     *
     * @return how many ids failed to register
     */
    static int subscribe(Object sensors, int[] ids) {
        if (sensors == null || ids == null) return 0;
        Method method = find(sensors, "registerListener", 2);
        if (method == null) return ids.length;
        int failed = 0;
        Object listener = listener(method.getParameterTypes()[0]);
        for (int id : ids) {
            try {
                method.invoke(sensors, listener, id);
            } catch (Exception | LinkageError ignored) {
                failed++;
            }
        }
        return failed;
    }

    /** User write. Unsupported functions are probed once and then backed off. */
    static WriteOutcome perform(Object functions, String action, String zone, String mode, SupportCache cache) {
        return perform(functions, action, zone, mode, cache, System.currentTimeMillis());
    }

    static WriteOutcome perform(Object functions, String action, String zone, String mode,
                                SupportCache cache, long now) {
        if ("drive-mode".equals(action)) {
            OfficialCarCommand plan = OfficialCarCommand.driveMode(mode);
            if (plan == null) return new WriteOutcome("driveMode", false, false, "参数无效");
            return writeFunction(functions, plan.key, plan.function, plan.zone, plan.intValue, cache, now);
        }
        if ("start-stop".equals(action)) {
            OfficialCarCommand plan = OfficialCarCommand.startStop(mode);
            if (plan == null) return new WriteOutcome("startStop", false, false, "参数无效");
            return writeFunction(functions, plan.key, plan.function, plan.zone, plan.intValue, cache, now);
        }
        if ("steering-heat".equals(action)) return writeSteering(functions, mode, cache, now);
        if ("climate-power".equals(action)) return writePower(functions, cache, now);
        if ("seat-heat".equals(action) || "seat-vent".equals(action)) return writeSeat(functions, action, zone, mode, cache, now);
        if ("climate-mode".equals(action) || "climate-blowing".equals(action)
                || "fan-up".equals(action) || "fan-down".equals(action)
                || "temp-up".equals(action) || "temp-down".equals(action)) {
            return writePlanned(functions, action, zone, mode, cache, now);
        }
        String key = OfficialCarCommand.key(action, zone, mode);
        if (key == null) return new WriteOutcome(action == null ? "" : action, false, false, "未知命令");
        return new WriteOutcome(key, false, false, "ADAPTAPI_COMMAND_UNCONFIRMED");
    }

    private static WriteOutcome writePlanned(Object functions, String action, String zone, String mode,
                                             SupportCache cache, long now) {
        String key = OfficialCarCommand.key(action, zone, mode);
        if (key == null) return new WriteOutcome(action, false, false, "未知命令");
        Object current = currentValue(functions, key);
        if (current == null) return new WriteOutcome(key, false, false, "TARGET_READ_INVALID");
        OfficialCarCommand plan = OfficialCarCommand.plan(action, zone, mode, current, OfficialCarContract.LEFT, 16, 31, 0.5);
        if (plan == null) return new WriteOutcome(key, false, false, "参数超出允许范围");
        if (plan.temperature != null) return writeFloat(functions, key, plan.function, plan.zone, plan.temperature, cache, now);
        return writeFunction(functions, key, plan.function, plan.zone, plan.intValue, cache, now);
    }

    private static Object currentValue(Object functions, String key) {
        try {
            if ("fan".equals(key)) {
                Object raw = call(functions, "getFunctionValue", OfficialCarContract.FAN, 0);
                if (!(raw instanceof Number)) return null;
                return decodeLevel(OfficialCarContract.FAN, ((Number) raw).intValue());
            }
            if ("blowing".equals(key)) {
                Object raw = call(functions, "getFunctionValue", OfficialCarContract.BLOWING, 0);
                return raw instanceof Number ? OfficialCarContract.blowingModeFromSdk(((Number) raw).intValue()) : null;
            }
            if ("recirc".equals(key)) {
                Object raw = call(functions, "getFunctionValue", OfficialCarContract.CIRCULATION, 0);
                if (!(raw instanceof Number)) return null;
                int v = ((Number) raw).intValue();
                if (v == OfficialCarContract.CIRCULATION_INNER) return Boolean.TRUE;
                if (v == OfficialCarContract.CIRCULATION_OUTSIDE) return Boolean.FALSE;
                return null;
            }
            if ("left".equals(key) || "right".equals(key)) {
                int zone = "left".equals(key) ? OfficialCarContract.LEFT : OfficialCarContract.RIGHT;
                Object raw = call(functions, "getCustomizeFunctionValue", OfficialCarContract.TEMP, zone);
                return raw instanceof Number ? ((Number) raw).doubleValue() : null;
            }
            int id = "auto".equals(key) ? OfficialCarContract.AUTO
                    : "ac".equals(key) ? OfficialCarContract.AC
                    : "sync".equals(key) ? OfficialCarContract.SYNC : -1;
            if (id < 0) return null;
            Object raw = call(functions, "getFunctionValue", id, 0);
            if (!(raw instanceof Number)) return null;
            int value = ((Number) raw).intValue();
            if (value != 0 && value != 1) return null;
            return value == 1;
        } catch (Exception | LinkageError e) {
            return null;
        }
    }

    private static WriteOutcome writeFloat(Object functions, String key, int function, int zone, float value,
                                           SupportCache cache, long now) {
        String backoffKey = "f:" + function + ":" + zone;
        if (cache != null && cache.backedOff(backoffKey, now)) return new WriteOutcome(key, false, false, "WRITE_BACKOFF");
        String support = functionSupport(functions, function, zone, cache, now);
        if (!"active".equals(support)) {
            if (cache != null) cache.backoff(backoffKey, now);
            return new WriteOutcome(key, false, false, "FUNCTION_" + support);
        }
        try {
            Object result = call(functions, "setCustomizeFunctionValue", function, zone, value);
            boolean ok = Boolean.TRUE.equals(result);
            if (!ok && cache != null) cache.backoff(backoffKey, now);
            return new WriteOutcome(key, ok, false, ok ? "已发送" : "SDK_REJECTED");
        } catch (Exception | LinkageError e) {
            if (cache != null) cache.backoff(backoffKey, now);
            return new WriteOutcome(key, false, false, failure(e));
        }
    }

    /**
     * Turns HVAC power on, then tries one fan write. A rejected fan write does
     * not send a compensating power-off. Unsupported fan is not retried.
     */
    static WriteOutcome writePowerOnWithFanCascade(Object functions, int fanEncoded, SupportCache cache, long now) {
        WriteOutcome power = writeFunction(functions, "power", OfficialCarContract.POWER, 0, 1, cache, now);
        if (!power.accepted) return power;
        String fanKey = "f:" + OfficialCarContract.FAN + ":0";
        if (cache != null && cache.backedOff(fanKey, now)) {
            return new WriteOutcome("power", true, false, "FAN_CASCADE_BACKOFF");
        }
        String fanSupport = cache == null ? OneOsContract.classifyStatus(support(functions, "isFunctionSupported", OfficialCarContract.FAN, 0))
                : cache.function(functions, OfficialCarContract.FAN, 0, now);
        if (!"active".equals(fanSupport)) {
            if (cache != null) cache.backoff(fanKey, now);
            return new WriteOutcome("power", true, false, "FAN_CASCADE_UNSUPPORTED");
        }
        boolean fanOk = setInt(functions, OfficialCarContract.FAN, 0, fanEncoded);
        if (!fanOk && cache != null) cache.backoff(fanKey, now);
        return new WriteOutcome("power", true, false, fanOk ? "已打开空调并设置风量" : "FAN_CASCADE_FAILED");
    }

    /** {@code null} when {@code raw} is the unavailable sentinel, so it cannot be drawn as closed. */
    static Boolean doorClosed(int raw) {
        if (raw == UNAVAILABLE_SENTINEL) return null;
        if (raw == 0) return Boolean.TRUE;
        return Boolean.FALSE;
    }

    /** Seat and steering level encoding: {@code base | level}, off is 0. */
    static int encodeLevel(int base, int level) {
        if (level <= 0) return 0;
        return base | (level & 0xF);
    }

    static Integer decodeLevel(int base, int raw) {
        if (raw == UNAVAILABLE_SENTINEL) return null;
        if (raw == 0) return 0;
        int level = raw & 0xFF;
        if (level == UNAVAILABLE_SENTINEL) return null;
        if ((raw & ~0xFF) == (base & ~0xFF) && level >= 1 && level <= 15) return level == 0xF ? null : level;
        if (raw >= 1 && raw <= 7) return raw;
        return null;
    }

    private static JSONObject readFloat(Object sensors, Object functions, Object info,
                                        OneOsContract.Spec spec, SupportCache cache, long now) throws Exception {
        String support = supportFor(sensors, functions, info, spec, 0, cache, now);
        if (!OneOsContract.readable(support)) return invalid(spec, support, support);
        Object raw;
        try {
            if (spec.carrier == OneOsContract.Carrier.INFO) raw = call(info, "getCarInfoFloat", spec.id);
            else if (spec.carrier == OneOsContract.Carrier.FUNCTION)
                raw = call(functions, "getCustomizeFunctionValue", spec.id, OneOsContract.ZONE_ALL);
            else raw = call(sensors, "getSensorLatestValue", spec.id);
        } catch (Exception | LinkageError e) {
            return invalid(spec, support, failure(e));
        }
        if (!(raw instanceof Number) || !finite(((Number) raw).doubleValue())) return invalid(spec, support, "DATA_INVALID");
        double value = ((Number) raw).doubleValue();
        // On E03 (AdaptAPI 1.1.18.1), ENGINE_OIL_LEVEL and ENGINE_COOLANT_LEVEL are event sensors:
        // getSensorLatestValue returns fallback 0.0f while getSensorEvent returns ISensorEvent values.
        if (spec.carrier == OneOsContract.Carrier.SENSOR && value == 0d
                && (spec.id == GeelyOneOsProperties.ENGINE_OIL_LEVEL
                || spec.id == GeelyOneOsProperties.ENGINE_COOLANT_LEVEL)) {
            JSONObject eventField = readSensorEventFallback(sensors, spec, support, now);
            if (eventField != null) return eventField;
        }
        if ("fuelCapacity".equals(spec.key)) {
            if (value > 200d) value = value / 1000d;
            if (value <= 0d || value > 200d) return invalid(spec, support, "FUEL_CAPACITY_UNCONFIRMED");
        } else if ("fuelLiters".equals(spec.key)) {
            if (value > 200d) value = value / 1000d;
        }
        if (!spec.inRange(value)) return invalid(spec, support, "OUT_OF_RANGE");
        return numeric(spec, support, value, now);
    }

    private static JSONObject readSensorEventFallback(Object sensors, OneOsContract.Spec spec,
                                                      String support, long now) throws Exception {
        try {
            Object ev = call(sensors, "getSensorEvent", spec.id);
            if (!(ev instanceof Number)) return null;
            int code = ((Number) ev).intValue();
            if (code <= 0) return null;
            String label = oilOrCoolantEvent(spec.id, code);
            if (label == null) return invalid(spec, support, "EVENT_SENSOR");
            return discrete(spec, support, label, code, false, now).put("sensorEvent", true);
        } catch (Exception | LinkageError e) {
            return null;
        }
    }

    private static String oilOrCoolantEvent(int id, int code) {
        if (id == GeelyOneOsProperties.ENGINE_OIL_LEVEL) {
            switch (code) {
                case 2098177: return "OK";
                case 2098178: return "LOW_1";
                case 2098179: return "LOW_2";
                case 2098180: return "HIGH";
                default: return null;
            }
        }
        if (id == GeelyOneOsProperties.ENGINE_COOLANT_LEVEL) {
            switch (code) {
                case 2098433: return "NORMAL";
                case 2098434: return "LOW";
                default: return null;
            }
        }
        return null;
    }

    private static JSONObject readInt(Object sensors, Object functions, Object info,
                                      OneOsContract.Spec spec, SupportCache cache, long now) throws Exception {
        String support = supportFor(sensors, functions, info, spec, OneOsContract.ZONE_ALL, cache, now);
        if (!OneOsContract.readable(support)) return invalid(spec, support, support);
        Object raw;
        try {
            if (spec.carrier == OneOsContract.Carrier.INFO) raw = call(info, "getCarInfoInt", spec.id);
            else if (spec.carrier == OneOsContract.Carrier.FUNCTION) raw = call(functions, "getFunctionValue", spec.id, OneOsContract.ZONE_ALL);
            else raw = call(sensors, "getSensorEvent", spec.id);
        } catch (Exception | LinkageError e) {
            return invalid(spec, support, failure(e));
        }
        if (!(raw instanceof Number)) return invalid(spec, support, "DATA_INVALID");
        int value = ((Number) raw).intValue();
        if (value == UNAVAILABLE_SENTINEL) return invalid(spec, support, "UNAVAILABLE_SENTINEL");
        if ("vehicleTypeCode".equals(spec.key)) {
            String name = OneOsContract.vehicleTypeName(value);
            if (name == null) return invalid(spec, support, "UNKNOWN_VEHICLE_TYPE");
            return discrete(spec, support, name, value, false, now);
        }
        String label = OneOsContract.eventName(spec, value);
        if (label == null) return invalid(spec, support, "UNKNOWN_EVENT");
        return discrete(spec, support, label, value, false, now);
    }

    private static JSONObject readUnit(Object functions, OneOsContract.Spec spec, SupportCache cache, long now) throws Exception {
        String support = cache == null
                ? OneOsContract.classifyStatus(support(functions, "isFunctionSupported", spec.id, OneOsContract.ZONE_ALL))
                : cache.function(functions, spec.id, OneOsContract.ZONE_ALL, now);
        if (!OneOsContract.readable(support)) return invalid(spec, support, support);
        Object raw;
        try { raw = call(functions, "getFunctionValue", spec.id, OneOsContract.ZONE_ALL); }
        catch (Exception | LinkageError e) { return invalid(spec, support, failure(e)); }
        if (!(raw instanceof Number)) return invalid(spec, support, "DATA_INVALID");
        int value = ((Number) raw).intValue();
        if (value == UNAVAILABLE_SENTINEL) return invalid(spec, support, "UNAVAILABLE_SENTINEL");
        String name = OneOsContract.unitName(spec, value);
        if (name == null) return invalid(spec, support, "UNKNOWN_UNIT");
        // A display preference is not proof of the physical sensor unit.
        JSONObject field = discrete(spec, support, name, value, false, now);
        field.put("unitVerified", false);
        return field;
    }

    private static int readHvac(Object functions, JSONObject fields, JSONObject climate,
                                SupportCache cache, long now, JSONArray errors) throws Exception {
        int valid = 0;
        valid += putSwitch(fields, climate, errors, "power", functions, OfficialCarContract.POWER, 0, cache, now);
        valid += putSwitch(fields, climate, errors, "auto", functions, OfficialCarContract.AUTO, 0, cache, now);
        valid += putSwitch(fields, climate, errors, "ac", functions, OfficialCarContract.AC, 0, cache, now);
        valid += putSwitch(fields, climate, errors, "sync", functions, OfficialCarContract.SYNC, 0, cache, now);
        valid += putRecirc(fields, climate, errors, functions, cache, now);
        valid += putSwitch(fields, climate, errors, "frontDefrostMax", functions, OfficialCarContract.FRONT_MAX, 0, cache, now);
        valid += putSwitch(fields, climate, errors, "rearDefrost", functions, OfficialCarContract.REAR_DEFROST, 0, cache, now);
        valid += putBlowing(fields, climate, errors, functions, cache, now);
        valid += putLevel(fields, climate, errors, "fan", functions, OfficialCarContract.FAN, 0, cache, now, true);
        valid += putLevel(fields, climate, errors, "leftSeatHeat", functions, OfficialCarContract.HEAT, OfficialCarContract.LEFT, cache, now, false);
        valid += putLevel(fields, climate, errors, "rightSeatHeat", functions, OfficialCarContract.HEAT, OfficialCarContract.RIGHT, cache, now, false);
        valid += putLevel(fields, climate, errors, "driverHeat", functions, OfficialCarContract.HEAT, OfficialCarContract.LEFT, cache, now, false);
        valid += putLevel(fields, climate, errors, "passengerHeat", functions, OfficialCarContract.HEAT, OfficialCarContract.RIGHT, cache, now, false);
        valid += putLevel(fields, climate, errors, "driverVent", functions, OfficialCarContract.VENT, OfficialCarContract.LEFT, cache, now, false);
        valid += putLevel(fields, climate, errors, "steeringWheelHeat", functions, STEERING_WHEEL_HEAT, 0, cache, now, false);
        valid += putTemp(fields, climate, errors, "left", functions, OfficialCarContract.TEMP, OfficialCarContract.LEFT, cache, now);
        valid += putTemp(fields, climate, errors, "right", functions, OfficialCarContract.TEMP, OfficialCarContract.RIGHT, cache, now);
        return valid;
    }

    private static int readDoors(Object functions, JSONObject fields, SupportCache cache, long now, JSONArray errors) throws Exception {
        int[] zones = {GeelyOneOsProperties.DOOR_ROW_1_LEFT, GeelyOneOsProperties.DOOR_ROW_1_RIGHT,
                GeelyOneOsProperties.DOOR_ROW_2_LEFT, GeelyOneOsProperties.DOOR_ROW_2_RIGHT};
        String[] keys = {"doorFrontLeft", "doorFrontRight", "doorRearLeft", "doorRearRight"};
        int valid = 0;
        for (int i = 0; i < keys.length; i++) {
            String support = cache == null
                    ? OneOsContract.classifyStatus(support(functions, "isFunctionSupported", BCM_FUNC_DOOR_POS, zones[i]))
                    : cache.function(functions, BCM_FUNC_DOOR_POS, zones[i], now);
            JSONObject field;
            if (!OneOsContract.readable(support)) field = bare(support, support, false);
            else {
                try {
                    Object raw = call(functions, "getFunctionValue", BCM_FUNC_DOOR_POS, zones[i]);
                    if (!(raw instanceof Number)) field = bare(support, "DATA_INVALID", false);
                    else field = doorField(support, ((Number) raw).intValue(), now);
                } catch (Exception | LinkageError e) {
                    field = bare(support, failure(e), false);
                }
            }
            fields.put(keys[i], field);
            if (field.optBoolean("valid")) valid++;
            else errors.put(keys[i] + ":" + field.optString("reason"));
        }
        String trunkSupport = functionSupport(functions, BCM_FUNC_DOOR, DOOR_REAR_TRUNK, cache, now);
        JSONObject trunkField;
        if (!OneOsContract.readable(trunkSupport)) trunkField = bare(trunkSupport, trunkSupport, false);
        else {
            try {
                Object raw = call(functions, "getFunctionValue", BCM_FUNC_DOOR, DOOR_REAR_TRUNK);
                if (!(raw instanceof Number)) trunkField = bare(trunkSupport, "DATA_INVALID", false);
                else {
                    int v = ((Number) raw).intValue();
                    if (v == 0 || v == 1) {
                        trunkField = bare(trunkSupport, "", OneOsContract.supported(trunkSupport));
                        trunkField.put("valid", true).put("value", v == 1).put("raw", v).put("updatedAtMs", now);
                    } else {
                        trunkField = bare(trunkSupport, "UNCONFIRMED_VALUE", OneOsContract.supported(trunkSupport)).put("raw", v);
                    }
                }
            } catch (Exception | LinkageError e) {
                trunkField = bare(trunkSupport, failure(e), false);
            }
        }
        fields.put("tailgateOpen", trunkField);
        if (trunkField.optBoolean("valid")) valid++;
        else errors.put("tailgateOpen:" + trunkField.optString("reason"));
        return valid;
    }

    private static JSONObject doorField(String support, int raw, long now) throws Exception {
        Boolean closed = doorClosed(raw);
        if (closed == null) {
            JSONObject field = bare(support, "UNAVAILABLE_SENTINEL", OneOsContract.supported(support));
            field.put("raw", raw);
            // Deliberately no "closed" boolean: 0xFF must not render as shut.
            return field;
        }
        JSONObject field = bare(support, "", OneOsContract.supported(support));
        field.put("valid", true).put("value", closed ? "closed" : "open").put("closed", closed)
                .put("raw", raw).put("updatedAtMs", now);
        return field;
    }

    private static int putSwitch(JSONObject fields, JSONObject climate, JSONArray errors, String key,
                                 Object functions, int id, int zone, SupportCache cache, long now) throws Exception {
        String support = functionSupport(functions, id, zone, cache, now);
        JSONObject field;
        if (!OneOsContract.readable(support)) field = bare(support, support, false);
        else {
            try {
                Object raw = call(functions, "getFunctionValue", id, zone);
                if (!(raw instanceof Number)) field = bare(support, "DATA_INVALID", false);
                else {
                    int value = ((Number) raw).intValue();
                    if (value == UNAVAILABLE_SENTINEL) field = bare(support, "UNAVAILABLE_SENTINEL", OneOsContract.supported(support));
                    else if (value != 0 && value != 1) field = bare(support, "OUT_OF_RANGE", OneOsContract.supported(support));
                    else {
                        field = bare(support, "", OneOsContract.supported(support));
                        field.put("valid", true).put("value", value == 1).put("raw", value)
                                .put("writable", "active".equals(support)).put("updatedAtMs", now);
                        climate.put(key, value == 1);
                    }
                }
            } catch (Exception | LinkageError e) { field = bare(support, failure(e), false); }
        }
        field.put("functionId", id);
        fields.put(key, field);
        if (!field.optBoolean("valid")) errors.put(key + ":" + field.optString("reason"));
        return field.optBoolean("valid") ? 1 : 0;
    }

    private static int putRecirc(JSONObject fields, JSONObject climate, JSONArray errors,
                                 Object functions, SupportCache cache, long now) throws Exception {
        String support = functionSupport(functions, OfficialCarContract.CIRCULATION, 0, cache, now);
        JSONObject field;
        if (!OneOsContract.readable(support)) field = bare(support, support, false);
        else {
            try {
                Object raw = call(functions, "getFunctionValue", OfficialCarContract.CIRCULATION, 0);
                if (!(raw instanceof Number)) field = bare(support, "DATA_INVALID", false);
                else {
                    int value = ((Number) raw).intValue();
                    if (value == UNAVAILABLE_SENTINEL) field = bare(support, "UNAVAILABLE_SENTINEL", OneOsContract.supported(support));
                    else if (value == OfficialCarContract.CIRCULATION_INNER || value == OfficialCarContract.CIRCULATION_OUTSIDE) {
                        boolean inner = value == OfficialCarContract.CIRCULATION_INNER;
                        field = bare(support, "", OneOsContract.supported(support));
                        field.put("valid", true).put("value", inner).put("raw", value)
                                .put("writable", "active".equals(support)).put("updatedAtMs", now);
                        climate.put("recirc", inner);
                    } else field = bare(support, "OUT_OF_RANGE", OneOsContract.supported(support)).put("raw", value);
                }
            } catch (Exception | LinkageError e) { field = bare(support, failure(e), false); }
        }
        field.put("functionId", OfficialCarContract.CIRCULATION);
        fields.put("recirc", field);
        if (!field.optBoolean("valid")) errors.put("recirc:" + field.optString("reason"));
        return field.optBoolean("valid") ? 1 : 0;
    }

    private static int putBlowing(JSONObject fields, JSONObject climate, JSONArray errors,
                                  Object functions, SupportCache cache, long now) throws Exception {
        String support = functionSupport(functions, OfficialCarContract.BLOWING, 0, cache, now);
        JSONObject field;
        if (!OneOsContract.readable(support)) field = bare(support, support, false);
        else {
            try {
                Object raw = call(functions, "getFunctionValue", OfficialCarContract.BLOWING, 0);
                if (!(raw instanceof Number)) field = bare(support, "DATA_INVALID", false);
                else {
                    int value = ((Number) raw).intValue();
                    String mode = OfficialCarContract.blowingModeFromSdk(value);
                    if (value == UNAVAILABLE_SENTINEL || mode == null) {
                        field = bare(support, value == UNAVAILABLE_SENTINEL ? "UNAVAILABLE_SENTINEL" : "OUT_OF_RANGE",
                                OneOsContract.supported(support)).put("raw", value);
                    } else {
                        field = bare(support, "", OneOsContract.supported(support));
                        field.put("valid", true).put("value", mode).put("raw", value)
                                .put("writable", "active".equals(support)).put("updatedAtMs", now);
                        climate.put("blowing", mode);
                    }
                }
            } catch (Exception | LinkageError e) { field = bare(support, failure(e), false); }
        }
        field.put("functionId", OfficialCarContract.BLOWING);
        fields.put("blowing", field);
        if (!field.optBoolean("valid")) errors.put("blowing:" + field.optString("reason"));
        return field.optBoolean("valid") ? 1 : 0;
    }

    private static int putLevel(JSONObject fields, JSONObject climate, JSONArray errors, String key,
                                Object functions, int base, int zone, SupportCache cache, long now, boolean fan) throws Exception {
        String support = functionSupport(functions, base, zone, cache, now);
        JSONObject field;
        if (!OneOsContract.readable(support)) field = bare(support, support, false);
        else {
            try {
                Object raw = call(functions, "getFunctionValue", base, zone);
                if (!(raw instanceof Number)) field = bare(support, "DATA_INVALID", false);
                else {
                    int value = ((Number) raw).intValue();
                    Integer level = decodeLevel(base, value);
                    if (value == UNAVAILABLE_SENTINEL || level == null) {
                        field = bare(support, "UNAVAILABLE_SENTINEL", OneOsContract.supported(support));
                        field.put("raw", value);
                    } else {
                        field = bare(support, "", OneOsContract.supported(support));
                        Object published = fan && level == 0 ? 0 : level;
                        field.put("valid", true).put("value", published).put("raw", value)
                                .put("writable", "active".equals(support)).put("unitVerified", false)
                                .put("updatedAtMs", now);
                        climate.put(key, published);
                    }
                }
            } catch (Exception | LinkageError e) { field = bare(support, failure(e), false); }
        }
        field.put("functionId", base);
        fields.put(key, field);
        if (!field.optBoolean("valid")) errors.put(key + ":" + field.optString("reason"));
        return field.optBoolean("valid") ? 1 : 0;
    }

    private static int putTemp(JSONObject fields, JSONObject climate, JSONArray errors, String key,
                               Object functions, int id, int zone, SupportCache cache, long now) throws Exception {
        String support = functionSupport(functions, id, zone, cache, now);
        JSONObject field;
        if (!OneOsContract.readable(support)) field = bare(support, support, false);
        else {
            try {
                Object raw = call(functions, "getCustomizeFunctionValue", id, zone);
                if (!(raw instanceof Number) || !finite(((Number) raw).doubleValue())) field = bare(support, "DATA_INVALID", false);
                else {
                    double value = ((Number) raw).doubleValue();
                    if (value < -10 || value > 50) field = bare(support, "OUT_OF_RANGE", OneOsContract.supported(support));
                    else {
                        field = bare(support, "", OneOsContract.supported(support));
                        field.put("valid", true).put("value", value).put("raw", value)
                                .put("writable", "active".equals(support))
                                .put("unit", "unconfirmed").put("unitVerified", false)
                                .put("updatedAtMs", now);
                        climate.put(key, value);
                    }
                }
            } catch (Exception | LinkageError e) { field = bare(support, failure(e), false); }
        }
        fields.put(key, field);
        if (!field.optBoolean("valid")) errors.put(key + ":" + field.optString("reason"));
        return field.optBoolean("valid") ? 1 : 0;
    }

    private static String pressureAlias(String specKey) {
        if ("tirePressureFrontLeft".equals(specKey)) return "pressureFrontLeft";
        if ("tirePressureFrontRight".equals(specKey)) return "pressureFrontRight";
        if ("tirePressureRearLeft".equals(specKey)) return "pressureRearLeft";
        if ("tirePressureRearRight".equals(specKey)) return "pressureRearRight";
        return null;
    }

    private static int readTpms(Object tpms, JSONObject fields, long now, JSONArray errors) throws Exception {
        if (tpms == null) return 0;
        String[] keys = {"pressureFrontLeft", "pressureFrontRight", "pressureRearLeft", "pressureRearRight"};
        int[] tireIds = {TPMS_TIRE_LEFT_FRONT, TPMS_TIRE_RIGHT_FRONT, TPMS_TIRE_LEFT_REAR, TPMS_TIRE_RIGHT_REAR};
        int valid = 0;
        for (int i = 0; i < keys.length; i++) {
            JSONObject existing = fields.optJSONObject(keys[i]);
            if (existing != null && existing.optBoolean("valid")) continue;
            JSONObject field = bare("active", "TPMS_UNAVAILABLE", true).put("source", "AdaptAPI TPMS");
            try {
                Object state = call(tpms, "getTireState", tireIds[i]);
                if (state != null) {
                    Object pObj = call(state, "getPressure");
                    if (pObj instanceof Number && finite(((Number) pObj).doubleValue())) {
                        double p = ((Number) pObj).doubleValue();
                        if (p > 0d && p <= 1000d) {
                            field = bare("active", "", true).put("source", "AdaptAPI TPMS")
                                    .put("valid", true).put("value", p).put("sampleValid", true)
                                    .put("unit", "unconfirmed").put("unitVerified", false)
                                    .put("updatedAtMs", now);
                            try {
                                Object tObj = call(state, "getTemperature");
                                if (tObj instanceof Number && finite(((Number) tObj).doubleValue())) {
                                    field.put("temperature", ((Number) tObj).doubleValue());
                                }
                            } catch (Exception | LinkageError ignored) {}
                            try {
                                Object wObj = call(state, "getTireWarning");
                                if (wObj instanceof Number) field.put("tireWarning", ((Number) wObj).intValue());
                            } catch (Exception | LinkageError ignored) {}
                        } else {
                            field.put("reason", "TPMS_PRESSURE_ZERO_OR_OOR").put("raw", p);
                        }
                    } else {
                        field.put("reason", "DATA_INVALID");
                    }
                }
            } catch (Exception | LinkageError e) {
                field = bare("unknown", failure(e), false).put("source", "AdaptAPI TPMS");
            }
            fields.put(keys[i], field);
            if (field.optBoolean("valid")) valid++;
            else errors.put(keys[i] + ":" + field.optString("reason"));
        }
        return valid;
    }

    private static int readSettings(Object functions, JSONObject fields, JSONObject state,
                                    SupportCache cache, long now, JSONArray errors) throws Exception {
        int valid = 0;
        JSONArray supportedModes = new JSONArray();
        String dmSupport = functionSupport(functions, OfficialCarContract.DRIVE_MODE, 0, cache, now);
        JSONObject dmField = bare(dmSupport, dmSupport, OneOsContract.supported(dmSupport))
                .put("functionId", OfficialCarContract.DRIVE_MODE);
        if (functions != null && OneOsContract.readable(dmSupport)) {
            try {
                Object vals = call(functions, "getSupportedFunctionValue", OfficialCarContract.DRIVE_MODE);
                if (vals instanceof int[]) {
                    for (int v : (int[]) vals) {
                        String n = OfficialCarContract.driveModeNameForSelection(v);
                        if (n != null) supportedModes.put(n);
                    }
                }
            } catch (Exception | LinkageError ignored) {}
            try {
                Object raw = call(functions, "getFunctionValue", OfficialCarContract.DRIVE_MODE, 0);
                if (raw instanceof Number) {
                    int rv = ((Number) raw).intValue();
                    String name = OfficialCarContract.driveModeNameForSelection(rv);
                    if (name == null) name = OfficialCarContract.driveModeName(rv);
                    if (rv == UNAVAILABLE_SENTINEL || name == null) {
                        dmField.put("reason", rv == UNAVAILABLE_SENTINEL ? "UNAVAILABLE_SENTINEL" : "UNKNOWN_DRIVE_MODE")
                                .put("raw", rv);
                    } else {
                        dmField.put("valid", true).put("value", name).put("raw", rv)
                                .put("writable", "active".equals(dmSupport)).put("updatedAtMs", now);
                        valid++;
                    }
                } else dmField.put("reason", "DATA_INVALID");
            } catch (Exception | LinkageError e) { dmField.put("reason", failure(e)); }
        }
        fields.put("driveMode", dmField);
        if (!dmField.optBoolean("valid")) errors.put("driveMode:" + dmField.optString("reason"));

        String ssSupport = functionSupport(functions, OfficialCarContract.START_STOP, 0, cache, now);
        boolean ssTable = false;
        JSONObject ssField = bare(ssSupport, ssSupport, OneOsContract.supported(ssSupport))
                .put("functionId", OfficialCarContract.START_STOP);
        if (functions != null && OneOsContract.readable(ssSupport)) {
            try {
                Object vals = call(functions, "getSupportedFunctionValue", OfficialCarContract.START_STOP);
                if (vals instanceof int[]) {
                    int[] arr = (int[]) vals;
                    ssTable = OfficialCarContract.containsValue(arr, 0) && OfficialCarContract.containsValue(arr, 1);
                }
            } catch (Exception | LinkageError ignored) {}
            try {
                Object raw = call(functions, "getFunctionValue", OfficialCarContract.START_STOP, 0);
                if (raw instanceof Number) {
                    int rv = ((Number) raw).intValue();
                    if (rv == 0 || rv == 1) {
                        ssField.put("valid", true).put("value", rv == 1).put("raw", rv)
                                .put("writable", "active".equals(ssSupport)).put("updatedAtMs", now);
                        valid++;
                    } else ssField.put("reason", rv == UNAVAILABLE_SENTINEL ? "UNAVAILABLE_SENTINEL" : "OUT_OF_RANGE").put("raw", rv);
                } else ssField.put("reason", "DATA_INVALID");
            } catch (Exception | LinkageError e) { ssField.put("reason", failure(e)); }
        }
        fields.put("startStop", ssField);
        if (!ssField.optBoolean("valid")) errors.put("startStop:" + ssField.optString("reason"));

        JSONObject settings = new JSONObject();
        settings.put("driveMode", new JSONObject()
                .put("writeFunction", OfficialCarContract.DRIVE_MODE)
                .put("supported", supportedModes)
                .put("readable", dmField.optBoolean("valid"))
                .put("current", dmField.optBoolean("valid") ? dmField.opt("value") : JSONObject.NULL)
                .put("commandable", "active".equals(dmSupport) && supportedModes.length() > 0));
        settings.put("startStop", new JSONObject()
                .put("writeFunction", OfficialCarContract.START_STOP)
                .put("supported", new JSONArray().put(Boolean.FALSE).put(Boolean.TRUE))
                .put("readable", ssField.optBoolean("valid"))
                .put("current", ssField.optBoolean("valid") ? ssField.opt("value") : JSONObject.NULL)
                .put("commandable", "active".equals(ssSupport) && (ssTable || ssField.optBoolean("valid"))));
        state.put("settings", settings);
        return valid;
    }

    /**
     * Probes camera capability across DCY11/08 ({@code 0x23050080}) and E03
     * ({@code 0x23030500}), returning a normalized {@code OfficialCarContract.PAC_CAMERA_*}
     * constant or {@code -1} when unavailable.
     */
    static int readCameraCapability(Object functions, SupportCache cache, long now) {
        if (functions == null) return -1;
        int[] candidates = {OfficialCarContract.PAC_CAMERA_CAPABILITY, OfficialCarContract.PAS_FUNC_PAC_CAMERA_TYPE};
        for (int fid : candidates) {
            String support = functionSupport(functions, fid, 0, cache, now);
            if (!OneOsContract.readable(support)) continue;
            try {
                Object raw = call(functions, "getFunctionValue", fid, 0);
                if (raw instanceof Number) {
                    int val = ((Number) raw).intValue();
                    if (val != -1 && val != UNAVAILABLE_SENTINEL) {
                        return OfficialCarContract.normalizeCameraCapability(val);
                    }
                }
            } catch (Exception | LinkageError ignored) {}
        }
        return -1;
    }

    private static WriteOutcome writePower(Object functions, SupportCache cache, long now) {
        Object raw;
        try { raw = call(functions, "getFunctionValue", OfficialCarContract.POWER, 0); }
        catch (Exception | LinkageError e) { return new WriteOutcome("power", false, false, failure(e)); }
        if (!(raw instanceof Number)) return new WriteOutcome("power", false, false, "DATA_INVALID");
        int current = ((Number) raw).intValue();
        if (current == UNAVAILABLE_SENTINEL) return new WriteOutcome("power", false, false, "UNAVAILABLE_SENTINEL");
        if (current == 0) return writePowerOnWithFanCascade(functions, encodeLevel(OfficialCarContract.FAN, 1), cache, now);
        return writeFunction(functions, "power", OfficialCarContract.POWER, 0, 0, cache, now);
    }

    private static WriteOutcome writeSeat(Object functions, String action, String zone, String mode,
                                          SupportCache cache, long now) {
        if (mode == null || mode.length() != 1 || mode.charAt(0) < '0' || mode.charAt(0) > '3')
            return new WriteOutcome(action, false, false, "参数无效");
        boolean vent = "seat-vent".equals(action);
        int base = vent ? OfficialCarContract.VENT : OfficialCarContract.HEAT;
        int area = "right".equals(zone) ? OfficialCarContract.RIGHT : OfficialCarContract.LEFT;
        int level = mode.charAt(0) - '0';
        String key = vent ? "driverVent" : ("right".equals(zone) ? "passengerHeat" : "driverHeat");
        return writeFunction(functions, key, base, area, encodeLevel(base, level), cache, now);
    }

    private static WriteOutcome writeSteering(Object functions, String mode, SupportCache cache, long now) {
        if (mode == null || mode.length() != 1 || mode.charAt(0) < '0' || mode.charAt(0) > '3')
            return new WriteOutcome("steeringWheelHeat", false, false, "参数无效");
        int level = mode.charAt(0) - '0';
        return writeFunction(functions, "steeringWheelHeat", STEERING_WHEEL_HEAT, 0, encodeLevel(STEERING_WHEEL_HEAT, level), cache, now);
    }

    private static WriteOutcome writeFunction(Object functions, String key, int function, int zone, int value,
                                              SupportCache cache, long now) {
        String backoffKey = "f:" + function + ":" + zone;
        if (cache != null && cache.backedOff(backoffKey, now))
            return new WriteOutcome(key, false, false, "WRITE_BACKOFF");
        String support = functionSupport(functions, function, zone, cache, now);
        if (!"active".equals(support)) {
            if (cache != null) cache.backoff(backoffKey, now);
            return new WriteOutcome(key, false, false, "FUNCTION_" + support);
        }
        boolean ok = setInt(functions, function, zone, value);
        if (!ok && cache != null) cache.backoff(backoffKey, now);
        return new WriteOutcome(key, ok, false, ok ? "已发送" : "SDK_REJECTED");
    }

    private static boolean setInt(Object functions, int function, int zone, int value) {
        try {
            Object result;
            try {
                result = zone == 0
                        ? call(functions, "setFunctionValue", function, value)
                        : call(functions, "setFunctionValue", function, zone, value);
            } catch (NoSuchMethodException missing) {
                result = zone == 0
                        ? call(functions, "setFunctionValue", function, zone, value)
                        : call(functions, "setFunctionValue", function, value);
            }
            return Boolean.TRUE.equals(result);
        } catch (Exception | LinkageError e) {
            return false;
        }
    }

    private static String functionSupport(Object functions, int id, int zone, SupportCache cache, long now) {
        if (cache == null) return OneOsContract.classifyStatus(support(functions, "isFunctionSupported", id, zone));
        return cache.function(functions, id, zone, now);
    }

    private static String supportFor(Object sensors, Object functions, Object info, OneOsContract.Spec spec,
                                     int zone, SupportCache cache, long now) {
        if (spec.carrier == OneOsContract.Carrier.INFO) {
            return cache == null ? OneOsContract.classifyStatus(support(info, "isCarInfoSupported", spec.id, null))
                    : cache.info(info, spec.id, now);
        }
        if (spec.carrier == OneOsContract.Carrier.FUNCTION) {
            return functionSupport(functions, spec.id, zone == 0 ? OneOsContract.ZONE_ALL : zone, cache, now);
        }
        return cache == null ? OneOsContract.classifyStatus(support(sensors, "isSensorSupported", spec.id, null))
                : cache.sensor(sensors, spec.id, now);
    }

    private static Object support(Object target, String method, int id, Integer zone) {
        if (target == null) return null;
        try {
            if (zone != null) {
                try { return call(target, method, id, zone); }
                catch (NoSuchMethodException ignored) { return call(target, method, id); }
            }
            return call(target, method, id);
        } catch (Exception | LinkageError e) {
            return null;
        }
    }

    private static JSONObject numeric(OneOsContract.Spec spec, String support, double value, long now) throws Exception {
        JSONObject field = bare(support, "", true);
        field.put("valid", true).put("value", value).put("sampleValid", true)
                .put("unit", spec.unitHint == null ? "unconfirmed" : spec.unitHint)
                .put("unitVerified", false).put("writable", false)
                .put("updatedAtMs", now);
        return field;
    }

    private static JSONObject discrete(OneOsContract.Spec spec, String support, String label, int raw,
                                       boolean writable, long now) throws Exception {
        JSONObject field = bare(support, "", true);
        field.put("valid", true).put("value", label).put("raw", raw)
                .put("writable", writable).put("unitVerified", false)
                .put("updatedAtMs", now);
        return field;
    }

    private static JSONObject invalid(OneOsContract.Spec spec, String support, String reason) throws Exception {
        return bare(support, reason, OneOsContract.supported(support)).put("sensorId", spec.id);
    }

    private static JSONObject bare(String support, String reason, boolean supported) throws Exception {
        return new JSONObject().put("valid", false).put("verified", false).put("apiVerified", true)
                .put("supported", supported).put("writable", false).put("unitVerified", false)
                .put("supportStatus", support == null ? "unknown" : support)
                .put("reason", reason == null ? "" : reason)
                .put("source", "AdaptAPI");
    }

    private static Object listener(Class<?> type) {
        if (!type.isInterface()) return new Object();
        return java.lang.reflect.Proxy.newProxyInstance(type.getClassLoader(), new Class<?>[]{type},
                (proxy, method, args) -> {
                    if (method.getDeclaringClass() == Object.class) {
                        if ("hashCode".equals(method.getName())) return System.identityHashCode(proxy);
                        if ("equals".equals(method.getName())) return args != null && proxy == args[0];
                        return "AdaptApiTelemetry";
                    }
                    Class<?> ret = method.getReturnType();
                    if (ret == boolean.class) return false;
                    if (ret == int.class) return 0;
                    return null;
                });
    }

    private static Object call(Object target, String name, Object... args) throws Exception {
        if (target == null) throw new IllegalStateException("RECEIVER_ABSENT");
        Method method = match(target, name, args);
        if (method == null) throw new NoSuchMethodException(name + "/" + args.length);
        return method.invoke(target, args);
    }

    private static Method match(Object target, String name, Object[] args) {
        for (Method method : target.getClass().getMethods()) {
            if (!method.getName().equals(name)) continue;
            Class<?>[] types = method.getParameterTypes();
            if (types.length != args.length) continue;
            boolean ok = true;
            for (int i = 0; i < types.length; i++) {
                if (args[i] == null) continue;
                if (!wrap(types[i]).isInstance(args[i])) { ok = false; break; }
            }
            if (ok) return method;
        }
        return null;
    }

    private static Method find(Object target, String name, int arity) {
        for (Method method : target.getClass().getMethods()) {
            if (method.getName().equals(name) && method.getParameterTypes().length == arity) return method;
        }
        return null;
    }

    private static Class<?> wrap(Class<?> type) {
        if (type == int.class) return Integer.class;
        if (type == float.class) return Float.class;
        if (type == boolean.class) return Boolean.class;
        if (type == long.class) return Long.class;
        if (type == double.class) return Double.class;
        return type;
    }

    private static boolean finite(double value) { return !Double.isNaN(value) && !Double.isInfinite(value); }

    private static String failure(Throwable error) {
        Throwable current = error;
        while (current instanceof InvocationTargetException && current.getCause() != null) current = current.getCause();
        String message = current.getMessage();
        return current.getClass().getSimpleName() + (message == null ? "" : ":" + message);
    }
}
