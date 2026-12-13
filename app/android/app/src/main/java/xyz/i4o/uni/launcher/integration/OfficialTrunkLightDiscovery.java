package xyz.i4o.uni.launcher.integration;

import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.LinkedHashSet;
import java.util.Locale;
import java.util.Set;
import xyz.i4o.uni.launcher.TestFileLogger;

/**
 * 实车一次性只读发现工具：扫描 ecarx.adapterapi 常量类与 VehicleSignalManager，
 * 找出本车支持的大灯（远/近光/位置灯）和电动尾门相关只读 functionId 与信号方法。
 *
 * <p>严格只读：绝不调用任何 set* / 写入接口。
 */
final class OfficialTrunkLightDiscovery {
    private static final String TAG = "UniCanDiscovery";

    private static final String[] CONSTANT_CLASSES = {
        "com.ecarx.xui.adaptapi.car.vehicle.IBcm",
        "com.ecarx.xui.adaptapi.car.vehicle.IVehicle",
        "com.ecarx.xui.adaptapi.car.vehicle.ILamp",
        "com.ecarx.xui.adaptapi.car.vehicle.IDoor",
        "com.ecarx.xui.adaptapi.car.sensor.ISensor",
        "com.ecarx.xui.adaptapi.vehicle.VehicleDoor",
        "com.ecarx.xui.adaptapi.vehicle.VehicleWindow",
    };

    private static final String[] INCLUDE_KEYWORDS = {
        "TRUNK", "TAILGATE", "BOOT", "LUGGAGE", "HATCH", "BACK_DOOR", "REAR_DOOR", "DOOR",
        "BEAM", "HEADLIGHT", "HEADLAMP", "LAMP", "LIGHT", "FOG", "DRL", "EXTERIOR"
    };

    private static final String[] EXCLUDE_KEYWORDS = {
        "AMBIENCE", "AMBIENT", "BACKLIGHT", "BRIGHTNESS", "READING", "WELCOME", "HUD", "SCREEN", "DISPLAY"
    };

    private OfficialTrunkLightDiscovery() {}

    static void runOnce(Object functions, Object signals) {
        if (functions == null && signals == null) return;
        long t0 = android.os.SystemClock.uptimeMillis();
        TestFileLogger.i(TAG, "=== start read-only trunk/light/door SDK discovery ===");
        if (functions != null) {
            scanFunctionConstants(functions);
        }
        if (signals != null) {
            scanSignalMethods(signals);
        }
        TestFileLogger.i(TAG, "=== discovery finished in " + (android.os.SystemClock.uptimeMillis() - t0) + "ms ===");
    }

    private static void scanFunctionConstants(Object functions) {
        Method isSupported = findMethod(functions.getClass(), "isFunctionSupported", int.class);
        Method getValue = findMethod(functions.getClass(), "getFunctionValue", int.class);
        Method getSupportedZones = findMethod(functions.getClass(), "getSupportedFunctionZones", int.class);
        TestFileLogger.i(TAG, "ICarFunction impl=" + functions.getClass().getName()
                + " hasIsSupported=" + (isSupported != null)
                + " hasGetValue=" + (getValue != null)
                + " hasZones=" + (getSupportedZones != null));
        if (isSupported == null) return;

        Set<Integer> seenIds = new LinkedHashSet<>();
        int matchedFields = 0;
        int supportedCount = 0;

        for (String className : CONSTANT_CLASSES) {
            Class<?> cls;
            try {
                cls = Class.forName(className);
            } catch (Throwable ignored) {
                continue;
            }
            int classHits = 0;
            for (Field f : cls.getFields()) {
                int mod = f.getModifiers();
                if (!Modifier.isStatic(mod) || !Modifier.isFinal(mod) || f.getType() != int.class) continue;
                String name = f.getName();
                if (!matchesInterest(name)) continue;
                int id;
                try {
                    id = f.getInt(null);
                } catch (Throwable ignored) {
                    continue;
                }
                if (id == 0 || !seenIds.add(id)) continue;
                matchedFields++;
                classHits++;
                try {
                    String sup = String.valueOf(isSupported.invoke(functions, id));
                    boolean interesting = sup != null
                            && !"notsupported".equalsIgnoreCase(sup)
                            && !"error".equalsIgnoreCase(sup)
                            && !"unknown".equalsIgnoreCase(sup);
                    if (!interesting) continue;
                    supportedCount++;
                    StringBuilder sb = new StringBuilder();
                    sb.append(cls.getSimpleName()).append('.').append(name)
                            .append("=0x").append(Integer.toHexString(id))
                            .append(" (").append(id).append(") support=").append(sup);
                    if ("active".equalsIgnoreCase(sup) && getValue != null) {
                        try {
                            Object val = getValue.invoke(functions, id);
                            sb.append(" val=").append(val);
                        } catch (Throwable e) {
                            sb.append(" valErr=").append(shortErr(e));
                        }
                    }
                    if (getSupportedZones != null) {
                        try {
                            Object z = getSupportedZones.invoke(functions, id);
                            if (z instanceof int[]) {
                                sb.append(" zones=").append(formatIntArray((int[]) z));
                            }
                        } catch (Throwable ignored) {}
                    }
                    TestFileLogger.i(TAG, sb.toString());
                } catch (Throwable ignored) {}
            }
            TestFileLogger.i(TAG, "scanned " + cls.getSimpleName() + " matchedFields=" + classHits);
        }
        TestFileLogger.i(TAG, "function scan summary: matched=" + matchedFields + " supported=" + supportedCount);
    }

    private static void scanSignalMethods(Object signals) {
        int hits = 0;
        for (Method m : signals.getClass().getMethods()) {
            String name = m.getName();
            if (!name.startsWith("get") || m.getParameterTypes().length != 0) continue;
            if (!matchesInterest(name)) continue;
            hits++;
            try {
                Object val = m.invoke(signals);
                TestFileLogger.i(TAG, "signal " + name + "() -> " + val);
            } catch (Throwable e) {
                TestFileLogger.i(TAG, "signal " + name + "() err=" + shortErr(e));
            }
        }
        TestFileLogger.i(TAG, "signal scan summary: matchedMethods=" + hits);
    }

    private static boolean matchesInterest(String rawName) {
        String upper = rawName.toUpperCase(Locale.ROOT);
        for (String ex : EXCLUDE_KEYWORDS) {
            if (upper.contains(ex)) return false;
        }
        for (String inc : INCLUDE_KEYWORDS) {
            if (upper.contains(inc)) return true;
        }
        return false;
    }

    private static Method findMethod(Class<?> cls, String name, Class<?>... params) {
        try {
            return cls.getMethod(name, params);
        } catch (Throwable ignored) {
            return null;
        }
    }

    private static String formatIntArray(int[] arr) {
        if (arr == null || arr.length == 0) return "[]";
        StringBuilder sb = new StringBuilder("[");
        for (int i = 0; i < arr.length; i++) {
            if (i > 0) sb.append(',');
            sb.append("0x").append(Integer.toHexString(arr[i]));
        }
        return sb.append(']').toString();
    }

    private static String shortErr(Throwable e) {
        Throwable root = e.getCause() != null ? e.getCause() : e;
        return root.getClass().getSimpleName() + (root.getMessage() != null ? ":" + root.getMessage() : "");
    }
}
