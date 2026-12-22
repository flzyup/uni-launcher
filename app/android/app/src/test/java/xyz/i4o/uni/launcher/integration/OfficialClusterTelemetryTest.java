package xyz.i4o.uni.launcher.integration;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.json.JSONObject;
import org.junit.Test;

public class OfficialClusterTelemetryTest {
    public static final class FakeHalValue {
        private final int status;
        private final Object value;
        FakeHalValue(int status, Object value) { this.status = status; this.value = value; }
        public int getStatus() { return status; }
        public Object getValue() { return value; }
    }

    public static final class FakeProperties {
        private final FakeHalValue rpm;
        private final FakeHalValue oil;
        private final FakeHalValue tripOdo;
        private final FakeHalValue tripFuel;
        private final FakeHalValue tripEle;
        private final java.util.Map<Integer, FakeHalValue> extras = new java.util.HashMap<>();
        FakeProperties(FakeHalValue rpm, FakeHalValue oil) {
            this(rpm, oil, null, null, null);
        }
        FakeProperties(FakeHalValue rpm, FakeHalValue oil,
                       FakeHalValue tripOdo, FakeHalValue tripFuel, FakeHalValue tripEle) {
            this.rpm = rpm;
            this.oil = oil;
            this.tripOdo = tripOdo;
            this.tripFuel = tripFuel;
            this.tripEle = tripEle;
        }
        FakeProperties put(int id, FakeHalValue v) { extras.put(id, v); return this; }
        public Object getProperty(Class<?> type, int propId, int area) {
            if (propId == OfficialClusterTelemetry.VHAL_ENGINE_RPM) return rpm;
            if (propId == OfficialClusterTelemetry.VHAL_ENGINE_OIL_TEMP) return oil;
            if (propId == OfficialClusterTelemetry.PA_TRIP_ODOMETER_2) return tripOdo;
            if (propId == OfficialClusterTelemetry.PA_TRIP_AVG_FUEL) return tripFuel;
            if (propId == OfficialClusterTelemetry.PA_TRIP_AVG_ELE) return tripEle;
            return extras.get(propId);
        }
    }

    private static byte[] paDoubleBytes(Integer availability, double value) {
        java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
        if (availability != null) {
            out.write(0x08);
            out.write(availability);
        }
        out.write(0x10);
        out.write(0x00);
        out.write(0x29);
        long bits = Double.doubleToRawLongBits(value);
        for (int i = 0; i < 8; i++) {
            out.write((int) ((bits >>> (8 * i)) & 0xff));
        }
        return out.toByteArray();
    }

    public static final class FakeSensors {
        private final float rpm;
        private final float throttle;
        private final float coolant;
        private final String status;
        FakeSensors(float rpm, float throttle, float coolant, String status) {
            this.rpm = rpm; this.throttle = throttle; this.coolant = coolant; this.status = status;
        }
        public String isSensorSupported(int id) { return status; }
        public float getSensorLatestValue(int id) {
            if (id == OfficialClusterTelemetry.SENSOR_RPM) return rpm;
            if (id == OfficialClusterTelemetry.SENSOR_ACCELERATOR_DEPTH) return throttle;
            if (id == OfficialClusterTelemetry.SENSOR_COOLANT_TEMP) return coolant;
            return -1f;
        }
    }

    public static final class FakeDriving {
        public int getTripDistance() { return 42; }
        public long getTripDuration() { return 1800L; }
    }

    public static final class FakeAvgEnergy {
        public float getAvgFuelConsumption() { return 6.4f; }
        public float getAvgEleConsumption() { return 12.8f; }
    }

    public static final class FakeTripData {
        public FakeDriving getLatestDrivingInfo() { return new FakeDriving(); }
        public FakeAvgEnergy getLatestAvgEnergyInfo() { return new FakeAvgEnergy(); }
    }

    public static final class FakeHev {
        public FakeTripData getTripData() { return new FakeTripData(); }
    }

    public static final class FakeSdkCar {
        private final FakeSensors sensors;
        private final FakeHev hev;
        FakeSdkCar(FakeSensors sensors, FakeHev hev) { this.sensors = sensors; this.hev = hev; }
        public FakeSensors getSensorManager() { return sensors; }
        public FakeHev getHevManager() { return hev; }
    }

    @Test
    public void readsVhalRpmOilTempThrottleCoolantAndTripData() throws Exception {
        JSONObject fields = new JSONObject();
        OfficialClusterTelemetry reader = new OfficialClusterTelemetry(
                new FakeProperties(new FakeHalValue(0, 2450f), new FakeHalValue(0, 91f)),
                new FakeSdkCar(new FakeSensors(1900f, 38f, 89f, "active"), new FakeHev()));
        reader.appendTo(fields);

        assertTrue(fields.getJSONObject("rpm").getBoolean("valid"));
        assertEquals(2450.0, fields.getJSONObject("rpm").getDouble("value"), 0.01);
        assertTrue(fields.getJSONObject("engineOilTemp").getBoolean("valid"));
        assertEquals(91.0, fields.getJSONObject("engineOilTemp").getDouble("value"), 0.01);
        assertTrue(fields.getJSONObject("throttlePosition").getBoolean("valid"));
        assertEquals(38.0, fields.getJSONObject("throttlePosition").getDouble("value"), 0.01);
        assertTrue(fields.getJSONObject("engineCoolantTemperature").getBoolean("valid"));
        assertEquals(89.0, fields.getJSONObject("engineCoolantTemperature").getDouble("value"), 0.01);
        assertEquals(42.0, fields.getJSONObject("tripDistance").getDouble("value"), 0.01);
        assertEquals(1.8, fields.getJSONObject("tripDuration").getDouble("value"), 0.01);
        assertEquals("ms", fields.getJSONObject("tripDuration").getString("sourceUnit"));
        assertEquals(6.4, fields.getJSONObject("avgFuelConsumption").getDouble("value"), 0.05);
        assertEquals(12.8, fields.getJSONObject("avgEleConsumption").getDouble("value"), 0.05);
    }

    @Test
    public void fallsBackToISensorRpmAndRejectsUnsupportedOrOutOfRange() throws Exception {
        JSONObject fields = new JSONObject();
        OfficialClusterTelemetry reader = new OfficialClusterTelemetry(
                new FakeProperties(new FakeHalValue(2, 0f), new FakeHalValue(0, 999f)),
                new FakeSdkCar(new FakeSensors(1850f, 120f, 88f, "active"), null));
        reader.appendTo(fields);

        assertTrue(fields.getJSONObject("rpm").getBoolean("valid"));
        assertEquals(1850.0, fields.getJSONObject("rpm").getDouble("value"), 0.01);
        assertFalse(fields.getJSONObject("engineOilTemp").getBoolean("valid"));
        assertFalse(fields.getJSONObject("throttlePosition").getBoolean("valid"));
        assertTrue(fields.getJSONObject("engineCoolantTemperature").getBoolean("valid"));
        assertFalse(fields.getJSONObject("tripDistance").getBoolean("valid"));
    }

    @Test
    public void rejectsNotActiveAndNotAvailableSensors() throws Exception {
        JSONObject fields = new JSONObject();
        OfficialClusterTelemetry reader = new OfficialClusterTelemetry(
                null,
                new FakeSdkCar(new FakeSensors(2000f, 50f, 90f, "notactive"), null));
        reader.appendTo(fields);

        assertFalse(fields.getJSONObject("rpm").getBoolean("valid"));
        assertFalse(fields.getJSONObject("throttlePosition").getBoolean("valid"));
        assertFalse(fields.getJSONObject("engineCoolantTemperature").getBoolean("valid"));
    }

    public static final class FakeMsDriving {
        public int getTripDistance() { return -1; }
        public long getTripDuration() { return 12780000L; }
        public float getTripFuelConsumption() { return -1f; }
        public float getTripEleConsumption() { return -1f; }
    }

    public static final class FakeZeroEnergy {
        public float getAvgFuelConsumption() { return 0f; }
        public float getAvgEleConsumption() { return 0f; }
    }

    public static final class FakeMsTripData {
        public FakeMsDriving getLatestDrivingInfo() { return new FakeMsDriving(); }
        public FakeZeroEnergy getLatestAvgEnergyInfo() { return new FakeZeroEnergy(); }
    }

    public static final class FakeMsHev {
        public FakeMsTripData getTripData() { return new FakeMsTripData(); }
    }

    public static final class FakeMsSdkCar {
        public FakeSensors getSensorManager() { return new FakeSensors(0f, 0f, 0f, "notavailable"); }
        public FakeMsHev getHevManager() { return new FakeMsHev(); }
    }

    @Test
    public void convertsTripDurationMsToSecondsAndReadsIp753PaFallbacks() throws Exception {
        FakeProperties props = new FakeProperties(
                new FakeHalValue(0, 1200f),
                new FakeHalValue(0, 95f),
                new FakeHalValue(0, paDoubleBytes(1, 131.2)),
                new FakeHalValue(0, paDoubleBytes(1, 7.1)),
                new FakeHalValue(0, paDoubleBytes(null, 3.1)));

        JSONObject fields = new JSONObject();
        new OfficialClusterTelemetry(props, new FakeMsSdkCar()).appendTo(fields);

        assertTrue(fields.getJSONObject("tripDistance").getBoolean("valid"));
        assertEquals(131.2, fields.getJSONObject("tripDistance").getDouble("value"), 0.01);
        assertEquals("Geely PA TS_OdometerTripMeter2", fields.getJSONObject("tripDistance").getString("source"));
        assertTrue(fields.getJSONObject("tripDuration").getBoolean("valid"));
        assertEquals(12780.0, fields.getJSONObject("tripDuration").getDouble("value"), 0.01);
        assertEquals("s", fields.getJSONObject("tripDuration").getString("unit"));
        assertEquals("ms", fields.getJSONObject("tripDuration").getString("sourceUnit"));
        assertEquals(12780000L, fields.getJSONObject("tripDuration").getLong("raw"));
        assertTrue(fields.getJSONObject("avgFuelConsumption").getBoolean("valid"));
        assertEquals(7.1, fields.getJSONObject("avgFuelConsumption").getDouble("value"), 0.01);
        assertTrue(fields.getJSONObject("avgEleConsumption").getBoolean("valid"));
        assertEquals(3.1, fields.getJSONObject("avgEleConsumption").getDouble("value"), 0.01);
    }

    @Test
    public void rejectsInactiveTripPaPayloads() throws Exception {
        FakeProperties props = new FakeProperties(
                new FakeHalValue(0, 0f),
                new FakeHalValue(0, 80f),
                new FakeHalValue(0, paDoubleBytes(0, 131.2)),
                new FakeHalValue(0, paDoubleBytes(null, 7.1)),
                new FakeHalValue(0, paDoubleBytes(0, 3.1)));

        JSONObject fields = new JSONObject();
        new OfficialClusterTelemetry(props, null).appendTo(fields);

        assertFalse(fields.getJSONObject("tripDistance").getBoolean("valid"));
        assertFalse(fields.getJSONObject("avgFuelConsumption").getBoolean("valid"));
        assertFalse(fields.getJSONObject("avgEleConsumption").getBoolean("valid"));
    }

    private static byte[] paIntBytes(int availability, int sintVal) {
        java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
        out.write(0x08);
        out.write(availability);
        out.write(0x20); // tag 4 varint (ZigZag sint32)
        int zz = (sintVal << 1) ^ (sintVal >> 31);
        while ((zz & ~0x7f) != 0) {
            out.write((zz & 0x7f) | 0x80);
            zz >>>= 7;
        }
        out.write(zz);
        return out.toByteArray();
    }

    private static byte[] paDoubleArrayPacked(int availability, double... vals) {
        java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
        out.write(0x08);
        out.write(availability);
        out.write(0x3a); // tag 7 wire 2 (packed double_array_data)
        out.write(vals.length * 8);
        for (double v : vals) {
            long bits = Double.doubleToRawLongBits(v);
            for (int i = 0; i < 8; i++) out.write((int) ((bits >>> (8 * i)) & 0xff));
        }
        return out.toByteArray();
    }

    @Test
    public void readsExtendedCarosDumpGeelyPaSignalsAndDoubleArrays() throws Exception {
        FakeProperties props = new FakeProperties(new FakeHalValue(0, 0f), new FakeHalValue(0, 90f))
                .put(OfficialClusterTelemetry.PA_ENG_COOLT_INDCN, new FakeHalValue(0, paIntBytes(1, 0)))
                .put(OfficialClusterTelemetry.PA_ENG_OIL_LVL_STS, new FakeHalValue(0, paIntBytes(1, 1)))
                .put(OfficialClusterTelemetry.PA_ENG_FU_CNS_FILD, new FakeHalValue(0, paIntBytes(1, 68)))
                .put(OfficialClusterTelemetry.PA_ENG_HR_TO_SRV, new FakeHalValue(0, paIntBytes(1, 120)))
                .put(OfficialClusterTelemetry.PA_DTE_INDICATED, new FakeHalValue(0, paIntBytes(1, 420)))
                .put(OfficialClusterTelemetry.PA_DTE_HV_BATT, new FakeHalValue(0, paIntBytes(1, 17)))
                .put(OfficialClusterTelemetry.PA_FUEL_STATS_10, new FakeHalValue(0, paDoubleArrayPacked(1, 6.2, 7.1, 8.4)))
                .put(OfficialClusterTelemetry.PA_ENERGY_RE_STATS_10, new FakeHalValue(0, paDoubleArrayPacked(1, 1.5, 2.3)));

        JSONObject fields = new JSONObject();
        new OfficialClusterTelemetry(props, null).appendTo(fields);

        assertEquals("MsgNoWarn", fields.getJSONObject("engineCoolantIndicator").getString("value"));
        assertEquals("OilLvlLo1", fields.getJSONObject("engineOilLevelStatus").getString("value"));
        assertEquals(68, fields.getJSONObject("filteredFuelConsumption").getInt("value"));
        assertEquals(120, fields.getJSONObject("engineHoursToService").getInt("value"));
        assertEquals(420, fields.getJSONObject("dteFuelPa").getInt("value"));
        assertEquals(17, fields.getJSONObject("dteEvPa").getInt("value"));
        assertEquals(3, fields.getJSONObject("fuelStats10").getJSONArray("value").length());
        assertEquals(7.1, fields.getJSONObject("fuelStats10").getJSONArray("value").getDouble(1), 0.001);
        assertEquals(2.3, fields.getJSONObject("energyReStats10").getJSONArray("value").getDouble(1), 0.001);
    }
}
