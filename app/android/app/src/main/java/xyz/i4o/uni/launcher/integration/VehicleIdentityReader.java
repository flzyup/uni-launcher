package xyz.i4o.uni.launcher.integration;

import android.content.Context;
import android.os.Build;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import xyz.i4o.uni.launcher.core.VehicleIdentity;

/**
 * Reflection-based vehicle identity probe: reads OEM AdaptAPI Device
 * (getVehicleType / getProjectCode), AdaptAPI ICarInfo / Android Automotive
 * CarInfoManager (manufacturer / model), with non-generic Build fallback.
 */
public final class VehicleIdentityReader {
    private VehicleIdentityReader() {}

    public static VehicleIdentity.Info read(Context context, Object sdkCar, Object androidCar) {
        String vehicleType = "";
        String projectCode = "";
        String manufacturer = "";
        String model = "";
        String operatorName = "";

        // 1. ECARX AdaptAPI Device.create(context)
        if (context != null) {
            try {
                Class<?> deviceClass = Class.forName("com.ecarx.xui.adaptapi.device.Device");
                Method create = deviceClass.getMethod("create", Context.class);
                Object device = create.invoke(null, context.getApplicationContext());
                if (device != null) {
                    vehicleType = callString(device, "getVehicleType");
                    projectCode = callString(device, "getProjectCode");
                    operatorName = callString(device, "getOperatorName");
                }
            } catch (Throwable ignored) {}
        }

        // 2. ECARX AdaptAPI sdkCar.getCarInfoManager()
        if (sdkCar != null) {
            try {
                Object carInfo = sdkCar.getClass().getMethod("getCarInfoManager").invoke(sdkCar);
                if (carInfo != null) {
                    if (manufacturer.isEmpty()) {
                        manufacturer = callCarInfoString(carInfo, "BASIC_INFO_KEY_MANUFACTURER");
                    }
                    if (model.isEmpty()) {
                        model = callCarInfoString(carInfo, "BASIC_INFO_KEY_MODEL");
                    }
                }
            } catch (Throwable ignored) {}
        }

        // 3. Standard Android Automotive CarInfoManager (Car.INFO_SERVICE = "info")
        if (androidCar != null && (manufacturer.isEmpty() || model.isEmpty())) {
            try {
                Object infoMgr = androidCar.getClass()
                        .getMethod("getCarManager", String.class)
                        .invoke(androidCar, "info");
                if (infoMgr != null) {
                    if (manufacturer.isEmpty()) manufacturer = callString(infoMgr, "getManufacturer");
                    if (model.isEmpty()) model = callString(infoMgr, "getModel");
                }
            } catch (Throwable ignored) {}
        }

        return VehicleIdentity.resolve(
                vehicleType,
                projectCode,
                manufacturer,
                model,
                operatorName,
                Build.BRAND,
                Build.MANUFACTURER,
                Build.MODEL);
    }

    private static String callString(Object target, String method) {
        try {
            Object v = target.getClass().getMethod(method).invoke(target);
            return v instanceof CharSequence ? v.toString().trim() : "";
        } catch (Throwable ignored) {
            return "";
        }
    }

    private static String callCarInfoString(Object carInfo, String keyField) {
        try {
            Field f = carInfo.getClass().getField(keyField);
            Object key = f.get(null);
            if (key instanceof Integer) {
                Object v = carInfo.getClass()
                        .getMethod("getCarInfoString", int.class)
                        .invoke(carInfo, ((Integer) key).intValue());
                return v instanceof CharSequence ? v.toString().trim() : "";
            }
        } catch (Throwable ignored) {}
        return "";
    }
}
