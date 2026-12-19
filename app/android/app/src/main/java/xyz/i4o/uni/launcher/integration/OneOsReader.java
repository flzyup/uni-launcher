package xyz.i4o.uni.launcher.integration;

import android.os.Handler;
import android.os.Looper;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Read-only OneOS (23-01-OSN-1.5) adapter.
 *
 * <p>The handle is the process {@code GlyCar} already opened by
 * {@link CarOSRouter}. This class never calls {@code GlyCar.create} itself.
 * Getters follow {@link OneOsContract}: {@code getFloatProperty} /
 * {@code getIntProperty} when the OEM wrapper exposes them, otherwise the
 * same three AdaptAPI carriers. {@code command} does not write; it records
 * {@code ONE_OS_COMMAND_UNCONFIRMED}.</p>
 */
final class OneOsReader implements VehicleAdapter {
    static final String COMMAND_UNCONFIRMED = "ONE_OS_COMMAND_UNCONFIRMED";

    private final Object glyCar;
    private final Runnable changed;
    private final ScheduledExecutorService worker = Executors.newSingleThreadScheduledExecutor();
    private volatile boolean closed;
    private volatile String stateJson = "{}";
    private volatile String lastCommandJson = "{}";

    OneOsReader(Object glyCar, Runnable changed) {
        this.glyCar = glyCar;
        this.changed = changed;
        publish(readOnce(glyCar));
    }

    /** Starts the 1s poll. Idempotent after {@link #close()}. */
    void start() {
        if (closed) return;
        worker.scheduleWithFixedDelay(new Runnable() {
            public void run() {
                if (closed) return;
                publish(readOnce(glyCar));
            }
        }, 1, 1, TimeUnit.SECONDS);
    }

    @Override public JSONObject snapshot() {
        try { return new JSONObject(stateJson).put("lastCommand", new JSONObject(lastCommandJson)); }
        catch (Exception e) { return new JSONObject(); }
    }

    @Override public boolean command(String action, String zone, String mode) {
        try {
            lastCommandJson = new JSONObject().put("status", "rejected").put("reason", COMMAND_UNCONFIRMED)
                    .put("action", action == null ? "" : action)
                    .put("zone", zone == null ? "" : zone)
                    .put("mode", mode == null ? "" : mode)
                    .put("updatedAtMs", System.currentTimeMillis()).toString();
        } catch (Exception ignored) {}
        notifyChanged();
        return false;
    }

    @Override public synchronized void close() {
        if (closed) return;
        closed = true;
        worker.shutdownNow();
    }

    /** One synchronous read. Safe for JVM tests: no Android looper required. */
    static JSONObject readOnce(Object glyCar) {
        JSONObject state = new JSONObject();
        JSONObject fields = new JSONObject();
        JSONArray errors = new JSONArray();
        int valid = 0;
        try {
            state.put("connected", glyCar != null).put("writable", false).put("readOnly", true)
                    .put("source", "OneOS GlyCar").put("channel", "ONE_OS")
                    .put("fields", fields).put("climate", new JSONObject())
                    .put("seatCapabilities", new JSONObject()).put("errors", errors)
                    .put("updatedAtMs", System.currentTimeMillis());
            if (glyCar == null) {
                state.put("reason", "OneOS 句柄为空");
                return state;
            }
            Object sensors = invoke(glyCar, "getSensorManager");
            Object functions = invoke(glyCar, "getICarFunction");
            Object info = invoke(glyCar, "getCarInfoManager");
            for (OneOsContract.Spec spec : OneOsContract.FLOAT_SPECS) {
                JSONObject field = readSpec(glyCar, sensors, functions, info, spec, true);
                fields.put(spec.key, field);
                if (field.optBoolean("valid")) valid++;
                else errors.put(spec.key + ":" + field.optString("reason"));
            }
            for (OneOsContract.Spec spec : OneOsContract.INT_SPECS) {
                JSONObject field = readSpec(glyCar, sensors, functions, info, spec, false);
                fields.put(spec.key, field);
                if (field.optBoolean("valid")) valid++;
                else errors.put(spec.key + ":" + field.optString("reason"));
            }
            for (OneOsContract.Spec spec : OneOsContract.UNIT_SPECS) {
                JSONObject field = readSpec(glyCar, sensors, functions, info, spec, false);
                fields.put(spec.key, field);
                if (field.optBoolean("valid")) valid++;
                else errors.put(spec.key + ":" + field.optString("reason"));
            }
            JSONObject capacity = fields.optJSONObject("fuelCapacity");
            if (capacity != null && capacity.optBoolean("valid")) state.put("fuelCapacity", capacity.optDouble("value"));
            JSONObject type = fields.optJSONObject("vehicleTypeCode");
            if (type != null && type.optBoolean("valid")) state.put("powertrainType", type.optString("value"));
            state.put("validFieldCount", valid).put("connected", valid > 0)
                    .put("reason", valid > 0 ? "已通过 OneOS 读取" : "OneOS 已连接，字段尚无有效读数");
        } catch (Exception e) {
            try { state.put("connected", false).put("reason", e.getClass().getSimpleName()); } catch (Exception ignored) {}
        }
        return state;
    }

    private static JSONObject readSpec(Object glyCar, Object sensors, Object functions, Object info,
                                       OneOsContract.Spec spec, boolean floating) throws Exception {
        String support = support(glyCar, sensors, functions, info, spec);
        if (!OneOsContract.readable(support)) return invalid(spec, support, support);
        try {
            Object raw = floating ? readFloat(glyCar, sensors, functions, info, spec)
                    : readInt(glyCar, sensors, functions, info, spec);
            if (!(raw instanceof Number)) return invalid(spec, support, "DATA_INVALID");
            if (floating) {
                double value = ((Number) raw).doubleValue();
                if ("fuelCapacity".equals(spec.key) && value > 200d) value = value / 1000d;
                if (!spec.inRange(value)) return invalid(spec, support, "OUT_OF_RANGE");
                if ("fuelCapacity".equals(spec.key) && value <= 0d) return invalid(spec, support, "FUEL_CAPACITY_UNCONFIRMED");
                return new JSONObject().put("valid", true).put("value", value).put("supported", OneOsContract.supported(support))
                        .put("supportStatus", support).put("writable", false).put("verified", false)
                        .put("unitVerified", false).put("unit", spec.unitHint == null ? "unconfirmed" : spec.unitHint)
                        .put("sensorId", spec.id).put("source", "OneOS GlyCar").put("reason", "");
            }
            int value = ((Number) raw).intValue();
            if (value == AdaptApiTelemetry.UNAVAILABLE_SENTINEL) return invalid(spec, support, "UNAVAILABLE_SENTINEL");
            if ("vehicleTypeCode".equals(spec.key)) {
                String name = OneOsContract.vehicleTypeName(value);
                if (name == null) return invalid(spec, support, "UNKNOWN_VEHICLE_TYPE");
                return labeled(spec, support, name, value);
            }
            if (spec.carrier == OneOsContract.Carrier.FUNCTION && OneOsContract.unitName(spec, value) != null) {
                return labeled(spec, support, OneOsContract.unitName(spec, value), value);
            }
            String label = OneOsContract.eventName(spec, value);
            if (label == null) return invalid(spec, support, "UNKNOWN_EVENT");
            return labeled(spec, support, label, value);
        } catch (Exception | LinkageError e) {
            return invalid(spec, support, failure(e));
        }
    }

    private static Object readFloat(Object glyCar, Object sensors, Object functions, Object info,
                                    OneOsContract.Spec spec) throws Exception {
        try { return call(glyCar, "getFloatProperty", spec.id, OneOsContract.ZONE_ALL); }
        catch (NoSuchMethodException missing) {
            if (spec.carrier == OneOsContract.Carrier.INFO) return call(info, "getCarInfoFloat", spec.id);
            if (spec.carrier == OneOsContract.Carrier.FUNCTION)
                return call(functions, "getCustomizeFunctionValue", spec.id, OneOsContract.ZONE_ALL);
            return call(sensors, "getSensorLatestValue", spec.id);
        }
    }

    private static Object readInt(Object glyCar, Object sensors, Object functions, Object info,
                                  OneOsContract.Spec spec) throws Exception {
        try { return call(glyCar, "getIntProperty", spec.id, OneOsContract.ZONE_ALL); }
        catch (NoSuchMethodException missing) {
            if (spec.carrier == OneOsContract.Carrier.INFO) return call(info, "getCarInfoInt", spec.id);
            if (spec.carrier == OneOsContract.Carrier.FUNCTION)
                return call(functions, "getFunctionValue", spec.id, OneOsContract.ZONE_ALL);
            return call(sensors, "getSensorEvent", spec.id);
        }
    }

    private static String support(Object glyCar, Object sensors, Object functions, Object info, OneOsContract.Spec spec) {
        try {
            Object status = call(glyCar, "getSupportStatus", spec.id);
            return OneOsContract.classifyStatus(status);
        } catch (NoSuchMethodException missing) {
            try {
                Object status = call(glyCar, "getSupportStatus", spec.id, OneOsContract.ZONE_ALL);
                return OneOsContract.classifyStatus(status);
            } catch (Exception | LinkageError ignored) { /* fall through to the carrier */ }
        } catch (Exception | LinkageError ignored) { /* fall through */ }
        try {
            Object status;
            if (spec.carrier == OneOsContract.Carrier.INFO) status = call(info, "isCarInfoSupported", spec.id);
            else if (spec.carrier == OneOsContract.Carrier.FUNCTION)
                status = call(functions, "isFunctionSupported", spec.id, OneOsContract.ZONE_ALL);
            else status = call(sensors, "isSensorSupported", spec.id);
            return OneOsContract.classifyStatus(status);
        } catch (Exception | LinkageError e) {
            return "unknown";
        }
    }

    private static JSONObject labeled(OneOsContract.Spec spec, String support, String label, int raw) throws Exception {
        return new JSONObject().put("valid", true).put("value", label).put("raw", raw)
                .put("supported", OneOsContract.supported(support)).put("supportStatus", support)
                .put("writable", false).put("verified", false).put("unitVerified", false)
                .put("sensorId", spec.id).put("source", "OneOS GlyCar").put("reason", "");
    }

    private static JSONObject invalid(OneOsContract.Spec spec, String support, String reason) throws Exception {
        return new JSONObject().put("valid", false).put("supported", OneOsContract.supported(support))
                .put("supportStatus", support).put("writable", false).put("verified", false)
                .put("unitVerified", false).put("sensorId", spec.id).put("source", "OneOS GlyCar")
                .put("reason", reason == null ? "" : reason);
    }

    private void publish(JSONObject state) {
        if (closed) return;
        stateJson = state.toString();
        notifyChanged();
    }

    private void notifyChanged() {
        Runnable callback = changed;
        if (callback == null || closed) return;
        try {
            Looper main = Looper.getMainLooper();
            if (main == null) { callback.run(); return; }
            new Handler(main).post(callback);
        } catch (RuntimeException stub) {
            callback.run();
        }
    }

    private static Object invoke(Object target, String name) {
        try { return call(target, name); }
        catch (Exception | LinkageError e) { return null; }
    }

    private static Object call(Object target, String name, Object... args) throws Exception {
        if (target == null) throw new IllegalStateException("RECEIVER_ABSENT");
        Method found = null;
        for (Method method : target.getClass().getMethods()) {
            if (!method.getName().equals(name) || method.getParameterTypes().length != args.length) continue;
            found = method;
            break;
        }
        if (found == null) throw new NoSuchMethodException(name + "/" + args.length);
        try { return found.invoke(target, args); }
        catch (InvocationTargetException e) {
            Throwable cause = e.getCause() == null ? e : e.getCause();
            if (cause instanceof Exception) throw (Exception) cause;
            throw e;
        }
    }

    private static String failure(Throwable error) {
        Throwable current = error;
        while (current instanceof InvocationTargetException && current.getCause() != null) current = current.getCause();
        String message = current.getMessage();
        return current.getClass().getSimpleName() + (message == null ? "" : ":" + message);
    }
}
