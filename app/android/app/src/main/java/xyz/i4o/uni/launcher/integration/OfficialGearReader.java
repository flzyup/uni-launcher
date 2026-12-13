package xyz.i4o.uni.launcher.integration;

import android.os.SystemClock;
import java.lang.reflect.InvocationTargetException;
import org.json.JSONObject;

/** Read-only Android Automotive gear selection, not the current transmission gear. */
final class OfficialGearReader {
    static final int GEAR_SELECTION = 0x11400400;
    static final int CURRENT_GEAR = 0x11400401;
    static final int PARKING_BRAKE_ON = 0x11200402;
    private final Object properties;

    OfficialGearReader(Object properties) { this.properties = properties; }

    static String gearName(int value) {
        switch (value) {
            case 1: return "N";
            case 2: return "R";
            case 4: return "P";
            case 8: return "D";
            default: return null;
        }
    }

    JSONObject read() throws Exception { return readDiagnostic(GEAR_SELECTION); }

    JSONObject readCurrent() throws Exception { return readDiagnostic(CURRENT_GEAR); }

    static JSONObject readSdkDiagnostic(Object car) throws Exception {
        JSONObject result = new JSONObject();
        if (car == null) return result.put("reason", "SDK_UNAVAILABLE");
        try {
            Object sensors = car.getClass().getMethod("getSensorManager").invoke(car);
            if (sensors == null) return result.put("reason", "SENSOR_MANAGER_UNAVAILABLE");
            int gearId = 0x00200200;
            for (String name : new String[]{"isSensorSupported", "getSensorEvent", "getSensorLatestValue"}) {
                try {
                    Object value = sensors.getClass().getMethod(name, int.class).invoke(sensors, gearId);
                    if (value instanceof Number || value instanceof Boolean || value instanceof String)
                        result.put(name, value);
                    else if (value != null) result.put(name, value.toString());
                } catch (Exception | LinkageError error) {
                    Throwable cause = error instanceof InvocationTargetException && error.getCause() != null
                            ? error.getCause() : error;
                    result.put(name + "Error", cause.getClass().getSimpleName());
                }
            }
            try {
                Object group = sensors.getClass().getMethod("getSensorGroupLatestValue", int.class)
                        .invoke(sensors, 0x00800400);
                if (group != null) {
                    result.put("w4mGear", group.getClass().getMethod("getGearState").invoke(group));
                }
            } catch (Exception | LinkageError error) {
                Throwable cause = error instanceof InvocationTargetException && error.getCause() != null
                        ? error.getCause() : error;
                result.put("w4mError", cause.getClass().getSimpleName());
            }
        } catch (Exception | LinkageError error) {
            Throwable cause = error instanceof InvocationTargetException && error.getCause() != null
                    ? error.getCause() : error;
            result.put("reason", cause.getClass().getSimpleName());
        }
        return result;
    }

    private JSONObject readDiagnostic(int property) throws Exception {
        JSONObject field = new JSONObject().put("propertyId", property)
                .put("source", property == GEAR_SELECTION
                        ? "Android Automotive GEAR_SELECTION" : "Android Automotive CURRENT_GEAR")
                .put("valid", false).put("writable", false).put("verified", false);
        try {
            Object sample = properties.getClass()
                    .getMethod("getProperty", Class.class, int.class, int.class)
                    .invoke(properties, Integer.class, property, 0);
            if (sample == null) throw new IllegalStateException("HAL_ABSENT");
            int status = ((Number) sample.getClass().getMethod("getStatus").invoke(sample)).intValue();
            field.put("halStatus", status);
            if (status != 0) throw new IllegalStateException("HAL_UNAVAILABLE");
            Object raw = sample.getClass().getMethod("getValue").invoke(sample);
            if (!(raw instanceof Integer)) throw new IllegalStateException("HAL_TYPE");
            field.put("raw", raw);
            String name = gearName((Integer) raw);
            field.put("candidate", name == null ? "unknown" : name)
                    .put("reason", "UNVERIFIED_ON_CAR")
                    .put("freshnessTick", SystemClock.elapsedRealtime() / 3000)
                    .put("updatedAtMs", System.currentTimeMillis())
                    .put("updatedAtElapsedMs", SystemClock.elapsedRealtime());
        } catch (Exception | LinkageError error) {
            Throwable cause = error;
            while (cause instanceof InvocationTargetException && cause.getCause() != null)
                cause = cause.getCause();
            field.put("reason", cause.getClass().getSimpleName() + ":" + cause.getMessage());
        }
        return field;
    }

    JSONObject readParkingBrake() throws Exception {
        JSONObject field = new JSONObject().put("propertyId", PARKING_BRAKE_ON)
                .put("source", "Android Automotive PARKING_BRAKE_ON")
                .put("valid", false).put("writable", false).put("verified", false);
        try {
            Object sample = properties.getClass()
                    .getMethod("getProperty", Class.class, int.class, int.class)
                    .invoke(properties, Boolean.class, PARKING_BRAKE_ON, 0);
            if (sample == null) throw new IllegalStateException("HAL_ABSENT");
            int status = ((Number) sample.getClass().getMethod("getStatus").invoke(sample)).intValue();
            field.put("halStatus", status);
            if (status != 0) throw new IllegalStateException("HAL_UNAVAILABLE");
            Object raw = sample.getClass().getMethod("getValue").invoke(sample);
            if (!(raw instanceof Boolean)) throw new IllegalStateException("HAL_TYPE");
            field.put("valid", true).put("value", raw).put("reason", "")
                    .put("freshnessTick", SystemClock.elapsedRealtime() / 3000)
                    .put("updatedAtMs", System.currentTimeMillis())
                    .put("updatedAtElapsedMs", SystemClock.elapsedRealtime());
        } catch (Exception | LinkageError error) {
            Throwable cause = error;
            while (cause instanceof InvocationTargetException && cause.getCause() != null)
                cause = cause.getCause();
            field.put("reason", cause.getClass().getSimpleName() + ":" + cause.getMessage());
        }
        return field;
    }
}
