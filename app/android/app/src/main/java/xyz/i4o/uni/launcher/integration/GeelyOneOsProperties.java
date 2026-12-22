package xyz.i4o.uni.launcher.integration;

/**
 * OneOS property and area ids recovered from the 23-01-OSN-1.5 launcher
 * build. The ids come from {@code com.geely.os.car.GlyCarPropertyIds} and
 * {@code GlyCarAreaId}; none of them are guessed. No vendor class is
 * referenced here so the constants stay JVM testable.
 */
final class GeelyOneOsProperties {
    private GeelyOneOsProperties() {}

    /** OneOS uses this area for the getters without an explicit area. */
    static final int ZONE_ALL = Integer.MIN_VALUE;

    static final int CAR_SPEED = 1048832;
    static final int FUEL_LEVEL = 1050112;
    static final int ODOMETER = 1050368;
    static final int ENDURANCE_MILEAGE = 1050624;
    static final int ENDURANCE_MILEAGE_FUEL = 1054720;
    static final int ENDURANCE_MILEAGE_EV = 1054976;
    static final int GEAR = 2097664;
    static final int ENGINE_STATE = 2102784;
    static final int IGNITION_STATE = 2097408;
    static final int ENGINE_OIL_LEVEL = 2098176;
    static final int ENGINE_COOLANT_LEVEL = 2098432;
    static final int ENGINE_COOLANT_TEMP = 1052416;
    static final int ENGINE_OIL_PERC = 1059840;
    static final int AMBIENT_TEMPERATURE = 1051392;
    static final int ENGINE_RPM = 1050880;
    static final int BRAKE_DEPTH = 1053440;
    static final int ACCELERATOR_DEPTH = 1053696;
    static final int CAR_MODE = 2102272;
    static final int SAFE_BELT_DRIVER = 2101760;

    static final int FUEL_PERCENTAGE = 4211968;
    static final int POTENTIAL_ENDURANCE_MILEAGE = 4211456;
    static final int MAINTENANCE_MILEAGE = 4206592;
    static final int EV_BATTERY_PERCENTAGE = 4210688;

    static final int TIRE_PRESSURE_FRONT_LEFT = 5243136;
    static final int TIRE_PRESSURE_FRONT_RIGHT = 5243392;
    static final int TIRE_PRESSURE_REAR_LEFT = 5243648;
    static final int TIRE_PRESSURE_REAR_RIGHT = 5243904;

    static final int FUNC_UNIT_DRIVEN_DISTANCE = 620823040;
    static final int FUNC_UNIT_SPEED = 620823808;
    static final int FUNC_UNIT_TEMPERATURE = 620823296;
    static final int FUNC_UNIT_TIRE_PRESSURE = 620823552;

    static final int UNIT_DRIVEN_DISTANCE_KM = 620823041;
    static final int UNIT_DRIVEN_DISTANCE_MILES = 620823042;
    static final int UNIT_SPEED_KM_H = 620823809;
    static final int UNIT_SPEED_MPH = 620823810;
    static final int UNIT_TEMPERATURE_C = 620823297;
    static final int UNIT_TEMPERATURE_F = 620823298;
    static final int UNIT_TIRE_PRESSURE_KPA = 620823553;
    static final int UNIT_TIRE_PRESSURE_BAR = 620823554;
    static final int UNIT_TIRE_PRESSURE_PSI = 620823555;

    /**
     * {@code ICarInfo.FLT_INFO_FUEL_CAPACITY}. The numeric value matches
     * {@link #IGNITION_STATE}, which is an {@code ISensor} event. Callers must
     * keep the two on different managers.
     */
    static final int FLT_INFO_FUEL_CAPACITY = 2097408;
    /** {@code ICarInfo.INT_INFO_VEHICLE_TYPES}. */
    static final int INT_INFO_VEHICLE_TYPES = 1049088;

    static final int VEHICLE_TYPE_FUEL = 1049089;
    static final int VEHICLE_TYPE_HEV = 1049090;
    static final int VEHICLE_TYPE_PHEV = 1049091;
    static final int VEHICLE_TYPE_EREV = 1049092;
    static final int VEHICLE_TYPE_FCEV = 1049093;
    static final int VEHICLE_TYPE_FCV = 1049094;
    static final int VEHICLE_TYPE_MHEV = 1049095;
    static final int VEHICLE_TYPE_BEV = 1049096;

    static final int DOOR_ROW_1_LEFT = 1;
    static final int DOOR_ROW_1_RIGHT = 4;
    static final int DOOR_ROW_2_LEFT = 16;
    static final int DOOR_ROW_2_RIGHT = 64;
}
