package xyz.i4o.uni.launcher.integration;

import java.util.HashMap;
import java.util.Locale;
import java.util.Map;

/**
 * OneOS (23-01-OSN-1.5) property contracts, reconstructed from the OEM bytecode.
 *
 * <p>Evidence: {@code analysis/raw/lynkco-01-osn-1.5/launcher-classes5.dexdump.txt}
 * holds {@code GlyCarPropertyIds} (property ids), {@code GlyIdConfig} (the
 * dispatch type annotation) and {@code GlyCarImpl}. {@code GlyCarImpl.getIdType}
 * reads {@code GlyIdConfig.type()} off the field that owns the id, and the
 * getters branch on it:</p>
 *
 * <pre>
 * getFloatProperty(int id, int zone) -> type 2 ICarFunction.getCustomizeFunctionValue(id, zone)
 *                                       type 3 ISensor.getSensorLatestValue(id)
 *                                       type 1 ICarInfo.getCarInfoFloat(id)
 * getIntProperty(int id, int zone)   -> type 2 ICarFunction.getFunctionValue(id, zone)
 *                                       type 3 ISensor.getSensorEvent(id)
 *                                       type 1 ICarInfo.getCarInfoInt(id)
 * </pre>
 *
 * <p>{@code getFloatProperty(int)} and {@code getIntProperty(int)} pass
 * {@link #ZONE_ALL} ({@code 0x80000000}) to the two-argument form. The integer
 * or float choice is made by the caller, not by the annotation, so each spec
 * below states the getter this adapter uses.</p>
 *
 * <p>{@code getSupportStatus} mirrors the same three carriers
 * ({@code isFunctionSupported} / {@code isSensorSupported} /
 * {@code isCarInfoSupported}). {@code FunctionStatus} ordinals are not stable
 * across AdaptAPI 1.1.18 (09) and 1.1.21 (01 OSN 1.5), so a live status object
 * is classified with {@link #classifyStatus(Object)} from {@code String.valueOf}
 * ({@code active} / {@code notactive} / {@code notavailable} / {@code error}).
 * The 0..3 table is only a fallback for a bare ordinal.</p>
 *
 * <p>Physical units are not proven by any of those method bodies. Every spec
 * therefore publishes {@code unitVerified=false} and keeps the property-name
 * hint separate from the unit.</p>
 */
final class OneOsContract {
    private OneOsContract() {}

    /** Area the one-argument getters forward to the two-argument form. */
    static final int ZONE_ALL = GeelyOneOsProperties.ZONE_ALL;

    /** {@code GlySupportStatus} names in ordinal order of this build's enum. */
    static Map<String, Integer> defaultSupportStatus() {
        Map<String, Integer> names = new HashMap<>();
        names.put("active", 0);
        names.put("notactive", 1);
        names.put("notavailable", 2);
        names.put("error", 3);
        return names;
    }

    /** Which ECARX manager the id belongs to. Never mix these namespaces. */
    enum Carrier { SENSOR, FUNCTION, INFO }

    /** Which getter family carries the value. */
    enum Reading { FLOAT, INT }

    static final class Spec {
        final String key;
        final int id;
        final Carrier carrier;
        final Reading reading;
        final String unitHint;
        final double minimum, maximum;

        Spec(String key, int id, Carrier carrier, Reading reading, String unitHint,
             double minimum, double maximum) {
            this.key = key;
            this.id = id;
            this.carrier = carrier;
            this.reading = reading;
            this.unitHint = unitHint;
            this.minimum = minimum;
            this.maximum = maximum;
        }

        boolean numeric() { return reading == Reading.FLOAT; }
        boolean inRange(double value) { return value >= minimum && value <= maximum; }
    }

    /**
     * Continuous values read through {@code getFloatProperty}. The numeric
     * bounds are sanity checks only: they reject sentinel and garbage values,
     * they do not convert or label a unit.
     */
    static final Spec[] FLOAT_SPECS = {
        new Spec("speed", GeelyOneOsProperties.CAR_SPEED, Carrier.SENSOR, Reading.FLOAT, null, 0, 450),
        new Spec("fuelLiters", GeelyOneOsProperties.FUEL_LEVEL, Carrier.SENSOR, Reading.FLOAT, "L", 0, 200),
        new Spec("fuelPercent", GeelyOneOsProperties.FUEL_PERCENTAGE, Carrier.SENSOR, Reading.FLOAT, "%", 0, 100),
        new Spec("odometer", GeelyOneOsProperties.ODOMETER, Carrier.SENSOR, Reading.FLOAT, null, 0, 3_000_000),
        new Spec("range", GeelyOneOsProperties.ENDURANCE_MILEAGE, Carrier.SENSOR, Reading.FLOAT, null, 0, 3000),
        new Spec("rangeFuel", GeelyOneOsProperties.ENDURANCE_MILEAGE_FUEL, Carrier.SENSOR, Reading.FLOAT, null, 0, 3000),
        new Spec("rangeEv", GeelyOneOsProperties.ENDURANCE_MILEAGE_EV, Carrier.SENSOR, Reading.FLOAT, null, 0, 3000),
        new Spec("rangePotential", GeelyOneOsProperties.POTENTIAL_ENDURANCE_MILEAGE, Carrier.SENSOR, Reading.FLOAT, null, 0, 3000),
        new Spec("maintenanceMileage", GeelyOneOsProperties.MAINTENANCE_MILEAGE, Carrier.SENSOR, Reading.FLOAT, null, 0, 100_000),
        new Spec("batteryPercent", GeelyOneOsProperties.EV_BATTERY_PERCENTAGE, Carrier.SENSOR, Reading.FLOAT, "%", 0, 100),
        new Spec("tirePressureFrontLeft", GeelyOneOsProperties.TIRE_PRESSURE_FRONT_LEFT, Carrier.SENSOR, Reading.FLOAT, null, 0, 1000),
        new Spec("tirePressureFrontRight", GeelyOneOsProperties.TIRE_PRESSURE_FRONT_RIGHT, Carrier.SENSOR, Reading.FLOAT, null, 0, 1000),
        new Spec("tirePressureRearLeft", GeelyOneOsProperties.TIRE_PRESSURE_REAR_LEFT, Carrier.SENSOR, Reading.FLOAT, null, 0, 1000),
        new Spec("tirePressureRearRight", GeelyOneOsProperties.TIRE_PRESSURE_REAR_RIGHT, Carrier.SENSOR, Reading.FLOAT, null, 0, 1000),
        new Spec("engineOilLevel", GeelyOneOsProperties.ENGINE_OIL_LEVEL, Carrier.SENSOR, Reading.FLOAT, null, 0, 100),
        new Spec("engineCoolantLevel", GeelyOneOsProperties.ENGINE_COOLANT_LEVEL, Carrier.SENSOR, Reading.FLOAT, null, 0, 100),
        new Spec("engineCoolantTemperature", GeelyOneOsProperties.ENGINE_COOLANT_TEMP, Carrier.SENSOR, Reading.FLOAT, null, -60, 200),
        new Spec("engineOilPercent", GeelyOneOsProperties.ENGINE_OIL_PERC, Carrier.SENSOR, Reading.FLOAT, "%", 0, 100),
        new Spec("ambientTemperature", GeelyOneOsProperties.AMBIENT_TEMPERATURE, Carrier.SENSOR, Reading.FLOAT, null, -60, 80),
        new Spec("rpm", GeelyOneOsProperties.ENGINE_RPM, Carrier.SENSOR, Reading.FLOAT, "rpm", 0, 10000),
        new Spec("throttlePosition", GeelyOneOsProperties.ACCELERATOR_DEPTH, Carrier.SENSOR, Reading.FLOAT, "%", 0, 100),
        new Spec("brakeDepth", GeelyOneOsProperties.BRAKE_DEPTH, Carrier.SENSOR, Reading.FLOAT, "%", 0, 100),
        // ICarInfo, not ISensor. Same int as IGNITION_STATE; the carrier keeps them apart.
        new Spec("fuelCapacity", GeelyOneOsProperties.FLT_INFO_FUEL_CAPACITY, Carrier.INFO, Reading.FLOAT, "L", 0, 200)
    };

    /**
     * Discrete values read through {@code getIntProperty}. The event ids are
     * compared against the {@code GlyCarPropertyIds} sub-ids below.
     */
    static final Spec[] INT_SPECS = {
        new Spec("gear", GeelyOneOsProperties.GEAR, Carrier.SENSOR, Reading.INT, null, 0, 0),
        new Spec("ignitionState", GeelyOneOsProperties.IGNITION_STATE, Carrier.SENSOR, Reading.INT, null, 0, 0),
        new Spec("carMode", GeelyOneOsProperties.CAR_MODE, Carrier.SENSOR, Reading.INT, null, 0, 0),
        new Spec("driverSeatBelt", GeelyOneOsProperties.SAFE_BELT_DRIVER, Carrier.SENSOR, Reading.INT, null, 0, 0),
        // GlyIdConfig says type 2 for this id even though it is aliased as
        // ISensor.SENSOR_TYPE_ENGINE_STATE: dispatch through ICarFunction.
        new Spec("engineState", GeelyOneOsProperties.ENGINE_STATE, Carrier.FUNCTION, Reading.INT, null, 0, 0),
        new Spec("vehicleTypeCode", GeelyOneOsProperties.INT_INFO_VEHICLE_TYPES, Carrier.INFO, Reading.INT, null, 0, 0)
    };

    /** Display preference functions, read through {@code ICarFunction}. */
    static final Spec[] UNIT_SPECS = {
        new Spec("unitSpeed", GeelyOneOsProperties.FUNC_UNIT_SPEED, Carrier.FUNCTION, Reading.INT, null, 0, 0),
        new Spec("unitDistance", GeelyOneOsProperties.FUNC_UNIT_DRIVEN_DISTANCE, Carrier.FUNCTION, Reading.INT, null, 0, 0),
        new Spec("unitTemperature", GeelyOneOsProperties.FUNC_UNIT_TEMPERATURE, Carrier.FUNCTION, Reading.INT, null, 0, 0),
        new Spec("unitTirePressure", GeelyOneOsProperties.FUNC_UNIT_TIRE_PRESSURE, Carrier.FUNCTION, Reading.INT, null, 0, 0)
    };

    // ---- Event sub-ids, all from GlyCarPropertyIds on this build -------------
    static final int GEAR_PARK = 2097712, GEAR_REVERSE = 2097728, GEAR_NEUTRAL = 2097680, GEAR_DRIVE = 2097696;
    static final int GEAR_FIRST = 2097665, GEAR_TENTH = 2097674;
    static final int IGNITION_UNDEFINED = 2097409, IGNITION_LOCK = 2097410, IGNITION_OFF = 2097411;
    static final int IGNITION_ACC = 2097412, IGNITION_ON = 2097413, IGNITION_START = 2097414, IGNITION_DRIVING = 2097415;
    static final int CAR_MODE_NORMAL = 2102273, CAR_MODE_FACTORY = 2102274, CAR_MODE_TRANSPORT = 2102275;
    static final int CAR_MODE_CRASH = 2102276, CAR_MODE_DYNO = 2102277;
    static final int ENGINE_STOP = 2102785, ENGINE_CRANKING = 2102786, ENGINE_STOPPING = 2102787;
    static final int ENGINE_RUNNING = 2102788, ENGINE_FAULT = 2102789;
    static final int BELT_UNBUCKLED = 2101761, BELT_BUCKLED = 2101762;

    static final int UNIT_SPEED_KM_H = GeelyOneOsProperties.UNIT_SPEED_KM_H;
    static final int UNIT_SPEED_MPH = GeelyOneOsProperties.UNIT_SPEED_MPH;
    static final int UNIT_DISTANCE_KM = GeelyOneOsProperties.UNIT_DRIVEN_DISTANCE_KM;
    static final int UNIT_DISTANCE_MILES = GeelyOneOsProperties.UNIT_DRIVEN_DISTANCE_MILES;
    static final int UNIT_TEMPERATURE_C = GeelyOneOsProperties.UNIT_TEMPERATURE_C;
    static final int UNIT_TEMPERATURE_F = GeelyOneOsProperties.UNIT_TEMPERATURE_F;
    static final int UNIT_TIRE_KPA = GeelyOneOsProperties.UNIT_TIRE_PRESSURE_KPA;
    static final int UNIT_TIRE_BAR = GeelyOneOsProperties.UNIT_TIRE_PRESSURE_BAR;
    static final int UNIT_TIRE_PSI = GeelyOneOsProperties.UNIT_TIRE_PRESSURE_PSI;

    /** Gear sensor events; {@code null} means the value is not a known gear. */
    static String gearName(int value) {
        if (value >= GEAR_FIRST && value <= GEAR_TENTH) return String.valueOf(value - GEAR_FIRST + 1);
        switch (value) {
            case GEAR_PARK: return "P";
            case GEAR_REVERSE: return "R";
            case GEAR_NEUTRAL: return "N";
            case GEAR_DRIVE: return "D";
            default: return null;
        }
    }

    static String ignitionName(int value) {
        switch (value) {
            case IGNITION_UNDEFINED: return "UNDEFINED";
            case IGNITION_LOCK: return "LOCK";
            case IGNITION_OFF: return "OFF";
            case IGNITION_ACC: return "ACC";
            case IGNITION_ON: return "ON";
            case IGNITION_START: return "START";
            case IGNITION_DRIVING: return "DRIVING";
            default: return null;
        }
    }

    static String carModeName(int value) {
        switch (value) {
            case CAR_MODE_NORMAL: return "NORMAL";
            case CAR_MODE_FACTORY: return "FACTORY";
            case CAR_MODE_TRANSPORT: return "TRANSPORT";
            case CAR_MODE_CRASH: return "CRASH";
            case CAR_MODE_DYNO: return "DYNO";
            default: return null;
        }
    }

    static String engineStateName(int value) {
        switch (value) {
            case ENGINE_STOP: return "STOP";
            case ENGINE_CRANKING: return "CRANKING";
            case ENGINE_STOPPING: return "STOPPING";
            case ENGINE_RUNNING: return "RUNNING";
            case ENGINE_FAULT: return "FAULT";
            default: return null;
        }
    }

    static String seatBeltName(int value) {
        switch (value) {
            case BELT_UNBUCKLED: return "UNBUCKLED";
            case BELT_BUCKLED: return "BUCKLED";
            default: return null;
        }
    }

    /** Maps the {@code IUnits} return value to the unit it stands for. */
    static String unitName(Spec spec, int value) {
        if ("unitSpeed".equals(spec.key)) {
            if (value == UNIT_SPEED_KM_H) return "km/h";
            if (value == UNIT_SPEED_MPH) return "mph";
        } else if ("unitDistance".equals(spec.key)) {
            if (value == UNIT_DISTANCE_KM) return "km";
            if (value == UNIT_DISTANCE_MILES) return "mi";
        } else if ("unitTemperature".equals(spec.key)) {
            if (value == UNIT_TEMPERATURE_C) return "°C";
            if (value == UNIT_TEMPERATURE_F) return "°F";
        } else if ("unitTirePressure".equals(spec.key)) {
            if (value == UNIT_TIRE_KPA) return "kPa";
            if (value == UNIT_TIRE_BAR) return "bar";
            if (value == UNIT_TIRE_PSI) return "psi";
        }
        return null;
    }

    /** The enum label for a discrete spec, or {@code null} when unknown. */
    static String eventName(Spec spec, int value) {
        if ("gear".equals(spec.key)) return gearName(value);
        if ("ignitionState".equals(spec.key)) return ignitionName(value);
        if ("carMode".equals(spec.key)) return carModeName(value);
        if ("driverSeatBelt".equals(spec.key)) return seatBeltName(value);
        if ("engineState".equals(spec.key)) return engineStateName(value);
        return null;
    }

    /** Display name for {@link GeelyOneOsProperties#INT_INFO_VEHICLE_TYPES}. */
    static String vehicleTypeName(int value) {
        switch (value) {
            case GeelyOneOsProperties.VEHICLE_TYPE_FUEL: return "FUEL";
            case GeelyOneOsProperties.VEHICLE_TYPE_HEV: return "HEV";
            case GeelyOneOsProperties.VEHICLE_TYPE_PHEV: return "PHEV";
            case GeelyOneOsProperties.VEHICLE_TYPE_EREV: return "EREV";
            case GeelyOneOsProperties.VEHICLE_TYPE_FCEV: return "FCEV";
            case GeelyOneOsProperties.VEHICLE_TYPE_FCV: return "FCV";
            case GeelyOneOsProperties.VEHICLE_TYPE_MHEV: return "MHEV";
            case GeelyOneOsProperties.VEHICLE_TYPE_BEV: return "BEV";
            default: return null;
        }
    }

    /**
     * Classifies a support object by its name.
     *
     * <p>Enum {@code toString()} is the constant name on both AdaptAPI builds we
     * checked, and that name is what {@code readable} compares. A {@link Number}
     * is an ordinal and uses {@link #defaultSupportStatus()} only as a fallback.
     * Matching is exact: {@code notavailable} contains the letters of
     * {@code active} and must not be classified as active.</p>
     */
    static String classifyStatus(Object status) {
        if (status == null) return "unknown";
        if (!(status instanceof Number)) {
            String named = statusToken(String.valueOf(status));
            if (named != null) return named;
        }
        if (status instanceof Number) return supportName(((Number) status).intValue(), defaultSupportStatus());
        return "unknown";
    }

    /** Pulls a known status token out of an enum name or a qualified name. */
    private static String statusToken(String text) {
        if (text == null) return null;
        String lower = text.trim().toLowerCase(Locale.US);
        int dot = lower.lastIndexOf('.');
        String tail = dot >= 0 ? lower.substring(dot + 1) : lower;
        int cut = tail.length();
        for (int i = 0; i < tail.length(); i++) {
            char c = tail.charAt(i);
            if ((c < 'a' || c > 'z') && c != '_') { cut = i; break; }
        }
        tail = tail.substring(0, cut);
        if ("notavailable".equals(tail) || "notactive".equals(tail)
                || "error".equals(tail) || "active".equals(tail)) return tail;
        return null;
    }

    /**
     * Classifies a {@code getSupportStatus} int by the {@code GlySupportStatus}
     * field names. Unknown ints stay {@code "unknown"} so a call is still
     * attempted rather than silently dropped.
     */
    static String supportName(int raw, Map<String, Integer> names) {
        if (names != null) {
            for (Map.Entry<String, Integer> entry : names.entrySet()) {
                if (entry.getValue() != null && entry.getValue() == raw) return entry.getKey();
            }
        }
        return "unknown";
    }

    /** True when reading through this support state is allowed. */
    static boolean readable(String support) {
        return "active".equalsIgnoreCase(support) || "notactive".equalsIgnoreCase(support)
                || "unknown".equalsIgnoreCase(support);
    }

    /** True when the property exists and is only momentarily inactive. */
    static boolean supported(String support) {
        return "active".equalsIgnoreCase(support) || "notactive".equalsIgnoreCase(support);
    }
}
