package xyz.i4o.uni.launcher.integration;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import java.util.ArrayList;
import java.util.List;
import org.json.JSONObject;
import org.junit.Test;

/** Router, OneOS contract, and AdaptAPI-only safeguards for 09 and 01 OSN 1.5. */
public final class OsRoutingAndAdaptApiTest {

    /** Ordinals are reversed from the 0..3 fallback table on purpose. */
    private enum ReversedStatus { notavailable, error, active, notactive }

    @Test
    public void routerOpensOnlyTheFirstLiveChannel() {
        final int[] calls = new int[2];
        CarOSRouter.Probe oneOs = new CarOSRouter.Probe() {
            public Object openOneOs() { calls[0]++; return "gly"; }
            public Object openEcarx() { calls[1]++; return "ecarx"; }
            public void release(Object handle) { calls[0] = -100; }
        };
        CarOSRouter router = new CarOSRouter(oneOs);
        CarOSRouter.Selection first = router.select();
        CarOSRouter.Selection second = router.select();
        assertEquals(CarOSRouter.Platform.ONE_OS, first.platform());
        assertEquals("gly", first.handle());
        assertTrue(first == second);
        assertEquals(1, calls[0]);
        assertEquals(0, calls[1]);
    }

    @Test
    public void routerFallsThroughToEcarxThenUnknown() {
        final int[] calls = new int[2];
        CarOSRouter.Probe missingOneOs = new CarOSRouter.Probe() {
            public Object openOneOs() { calls[0]++; throw new NoClassDefFoundError("GlyCar"); }
            public Object openEcarx() { calls[1]++; return "ecarx"; }
            public void release(Object handle) {}
        };
        CarOSRouter.Selection ecarx = new CarOSRouter(missingOneOs).select();
        assertEquals(CarOSRouter.Platform.ECARX, ecarx.platform());
        assertEquals("ecarx", ecarx.handle());
        assertEquals(1, calls[0]);
        assertEquals(1, calls[1]);
        assertTrue(ecarx.oneOsReason().contains("NoClassDefFoundError"));

        CarOSRouter.Probe neither = new CarOSRouter.Probe() {
            public Object openOneOs() { return null; }
            public Object openEcarx() { return null; }
            public void release(Object handle) {}
        };
        CarOSRouter.Selection unknown = new CarOSRouter(neither).select();
        assertEquals(CarOSRouter.Platform.UNKNOWN, unknown.platform());
        assertFalse(unknown.usable());
        assertEquals("ONE_OS_HANDLE_NULL", unknown.oneOsReason());
        assertEquals("ECARX_HANDLE_NULL", unknown.ecarxReason());
        assertEquals(VehicleTelemetry.CHANNEL_UNAVAILABLE, VehicleTelemetry.unavailableReason(unknown));
        assertEquals(VehicleTelemetry.PAUSED, VehicleTelemetry.unavailableReason(null));
    }

    @Test
    public void supportUsesTheEnumNameRatherThanOrdinal() {
        assertEquals(2, ReversedStatus.active.ordinal());
        assertEquals("active", OneOsContract.classifyStatus(ReversedStatus.active));
        assertEquals("notavailable", OneOsContract.classifyStatus(ReversedStatus.notavailable));
        assertEquals("notactive", OneOsContract.classifyStatus(ReversedStatus.notactive));
        assertEquals("error", OneOsContract.classifyStatus(ReversedStatus.error));
        assertTrue(OneOsContract.readable(OneOsContract.classifyStatus(ReversedStatus.active)));
        assertTrue(OneOsContract.readable(OneOsContract.classifyStatus(ReversedStatus.notactive)));
        assertFalse(OneOsContract.readable(OneOsContract.classifyStatus(ReversedStatus.notavailable)));
        assertFalse(OneOsContract.readable(OneOsContract.classifyStatus(ReversedStatus.error)));
        // Bare ordinals stay on the documented fallback and are not the live path.
        assertEquals("active", OneOsContract.classifyStatus(0));
        assertEquals("notavailable", OneOsContract.classifyStatus("FunctionStatus.notavailable"));
    }

    @Test
    public void fullPaStaysExclusiveAndAdaptApiFillsTheGaps() {
        assertFalse(OfficialCarReader.adaptApiEligible(true, true, true, true, true));
        assertTrue(OfficialCarReader.adaptApiEligible(false, true, true, false, false));
        assertTrue(OfficialCarReader.adaptApiEligible(true, true, true, false, true));
        assertTrue(OfficialCarReader.adaptApiEligible(true, true, true, true, false));
        assertFalse(OfficialCarReader.adaptApiEligible(false, false, true, false, false));
        assertFalse(OfficialCarReader.adaptApiEligible(true, true, false, false, false));
        assertEquals(1, OfficialCarReader.pollSeconds(true, true));
        assertEquals(15, OfficialCarReader.pollSeconds(true, false));
        Object shared = new Object();
        Object adopted = new Object();
        assertTrue(shared == OfficialCarReader.resolveSdkHandle(shared, adopted));
        assertTrue(adopted == OfficialCarReader.resolveSdkHandle(null, adopted));
        assertNull(OfficialCarReader.resolveSdkHandle(null, null));
    }

    @Test
    public void adaptApiKeepsIgnitionApartFromFuelCapacityAndRejectsSentinel() throws Exception {
        SplitCar car = new SplitCar();
        int failed = AdaptApiTelemetry.subscribe(car, AdaptApiTelemetry.polledSensorIds());
        assertTrue(failed >= AdaptApiTelemetry.REGISTER_MAY_FAIL.length);
        JSONObject fields = AdaptApiTelemetry.read(car, car, car, null).getJSONObject("fields");
        JSONObject speed = fields.getJSONObject("speed");
        assertTrue(speed.getBoolean("valid"));
        assertEquals(36d, speed.getDouble("value"), 0.01);
        assertFalse(speed.getBoolean("unitVerified"));
        assertEquals("ON", fields.getJSONObject("ignitionState").getString("value"));
        assertEquals(54d, fields.getJSONObject("fuelCapacity").getDouble("value"), 0.01);
        assertFalse(fields.getJSONObject("fuelCapacity").getBoolean("unitVerified"));
        assertTrue(car.sensorEvents > 0);
        assertTrue(car.infoFloats > 0);

        JSONObject blocked = AdaptApiTelemetry.read(null, new SentinelHvac(), null, null).getJSONObject("fields");
        JSONObject power = blocked.getJSONObject("power");
        assertFalse(power.getBoolean("valid"));
        assertEquals("UNAVAILABLE_SENTINEL", power.getString("reason"));
        assertFalse(power.has("value"));
        JSONObject door = blocked.getJSONObject("doorFrontLeft");
        assertFalse(door.getBoolean("valid"));
        assertEquals("UNAVAILABLE_SENTINEL", door.getString("reason"));
        assertFalse(door.has("closed"));
        assertFalse(door.has("value"));
        assertNull(AdaptApiTelemetry.doorClosed(0xFF));
        assertEquals(Boolean.TRUE, AdaptApiTelemetry.doorClosed(0));
    }

    @Test
    public void powerWriteIsKeptWhenTheFanCascadeFails() {
        CascadeHvac hvac = new CascadeHvac();
        hvac.fanStatus = "active";
        hvac.fanOk = false;
        AdaptApiTelemetry.SupportCache cache = new AdaptApiTelemetry.SupportCache();
        AdaptApiTelemetry.WriteOutcome first = AdaptApiTelemetry.perform(hvac, "climate-power", null, null, cache, 1_000L);
        assertTrue(first.accepted);
        assertFalse(first.rolledBack);
        assertEquals("FAN_CASCADE_FAILED", first.reason);
        assertTrue(hvac.writes.contains(OfficialCarContract.POWER + ":1"));
        assertTrue(hvac.writes.contains(OfficialCarContract.FAN + ":" + AdaptApiTelemetry.encodeLevel(OfficialCarContract.FAN, 1)));
        assertFalse(hvac.writes.contains(OfficialCarContract.POWER + ":0"));

        CascadeHvac unsupported = new CascadeHvac();
        unsupported.fanStatus = "notavailable";
        AdaptApiTelemetry.SupportCache backed = new AdaptApiTelemetry.SupportCache();
        AdaptApiTelemetry.WriteOutcome skipped = AdaptApiTelemetry.writePowerOnWithFanCascade(
                unsupported, AdaptApiTelemetry.encodeLevel(OfficialCarContract.FAN, 1), backed, 2_000L);
        assertTrue(skipped.accepted);
        assertFalse(skipped.rolledBack);
        assertEquals("FAN_CASCADE_UNSUPPORTED", skipped.reason);
        assertEquals(1, unsupported.writes.size());
        AdaptApiTelemetry.WriteOutcome again = AdaptApiTelemetry.writePowerOnWithFanCascade(
                unsupported, AdaptApiTelemetry.encodeLevel(OfficialCarContract.FAN, 1), backed, 2_000L + 1_000L);
        assertEquals("FAN_CASCADE_BACKOFF", again.reason);
        assertEquals(2, unsupported.writes.size());
        for (String write : unsupported.writes) assertTrue(write.startsWith(OfficialCarContract.POWER + ":"));
    }

    @Test
    public void inactiveFunctionIsNotWritten() {
        CascadeHvac hvac = new CascadeHvac();
        hvac.powerStatus = "notavailable";
        AdaptApiTelemetry.WriteOutcome outcome = AdaptApiTelemetry.perform(
                hvac, "climate-power", null, null, new AdaptApiTelemetry.SupportCache(), 5_000L);
        assertFalse(outcome.accepted);
        assertFalse(outcome.rolledBack);
        assertTrue(hvac.writes.isEmpty());
        AdaptApiTelemetry.WriteOutcome seat = AdaptApiTelemetry.perform(
                hvac, "seat-heat", "left", "2", new AdaptApiTelemetry.SupportCache(), 5_000L);
        assertFalse(seat.accepted);
        assertTrue(hvac.writes.isEmpty());
    }

    @Test
    public void oneOsCommandStaysUnconfirmedAndSplitsSharedIds() throws Exception {
        GlyFake gly = new GlyFake();
        OneOsReader reader = new OneOsReader(gly, null);
        assertFalse(reader.command("climate-power", null, null));
        JSONObject snapshot = reader.snapshot();
        assertEquals(OneOsReader.COMMAND_UNCONFIRMED, snapshot.getJSONObject("lastCommand").getString("reason"));
        JSONObject fields = snapshot.getJSONObject("fields");
        assertEquals(54d, fields.getJSONObject("fuelCapacity").getDouble("value"), 0.01);
        assertEquals("DRIVING", fields.getJSONObject("ignitionState").getString("value"));
        assertFalse(fields.getJSONObject("speed").getBoolean("unitVerified"));
        assertFalse(snapshot.getBoolean("writable"));
        reader.close();
    }

    @Test
    public void signalAbsenceStillDoesNotInventAPaSample() {
        OfficialVehicleSensors.Sample sample = OfficialVehicleSensors.readSample(
                null, null, OfficialVehicleSensors.SPECS[2], OfficialVehicleSensors.Units.unconfirmed());
        assertFalse(sample.valid);
        assertTrue(sample.reason.contains("SIGNALS_NOT_READY"));
        assertEquals(OfficialVehicleSensors.CAR_SPEED, OfficialVehicleSensors.SPECS[2].id);
    }

    @Test
    public void e03TpmsFallbackEventSensorsCameraRecircBlowingAndSettingsWork() throws Exception {
        E03FakeCar car = new E03FakeCar();
        E03FakeTpms tpms = new E03FakeTpms();
        AdaptApiTelemetry.SupportCache cache = new AdaptApiTelemetry.SupportCache();
        JSONObject state = AdaptApiTelemetry.read(car, car, car, tpms, cache);
        assertTrue(state.getBoolean("connected"));
        JSONObject fields = state.getJSONObject("fields");

        // Every valid field carries updatedAtMs for Flutter freshness checks.
        assertTrue(fields.getJSONObject("speed").getBoolean("valid"));
        assertTrue(fields.getJSONObject("speed").getLong("updatedAtMs") > 0L);

        // Fuel mL -> L normalization (E03 SensorPaUtil / CarInfo returns 55000 / 42000 mL).
        assertEquals(55d, fields.getJSONObject("fuelCapacity").getDouble("value"), 0.01);
        assertEquals(27.5d, fields.getJSONObject("fuelLiters").getDouble("value"), 0.01);

        // Oil/Coolant are event sensors on E03: must NOT publish bogus 0.0 float.
        JSONObject oil = fields.getJSONObject("engineOilLevel");
        assertTrue(oil.getBoolean("valid"));
        assertEquals("OK", oil.getString("value"));
        assertTrue(oil.getBoolean("sensorEvent"));
        JSONObject coolant = fields.getJSONObject("engineCoolantLevel");
        assertTrue(coolant.getBoolean("valid"));
        assertEquals("NORMAL", coolant.getString("value"));

        // TPMS fallback reads TIRE_ID_LEFT_FRONT=1, LEFT_REAR=2, RIGHT_FRONT=3, RIGHT_REAR=4.
        JSONObject fl = fields.getJSONObject("pressureFrontLeft");
        assertTrue(fl.getBoolean("valid"));
        assertEquals(2.4d, fl.getDouble("value"), 0.01);
        assertEquals(31.0d, fl.getDouble("temperature"), 0.01);
        assertFalse(fl.getBoolean("unitVerified"));
        assertEquals(2.3d, fields.getJSONObject("pressureFrontRight").getDouble("value"), 0.01);
        assertEquals(2.5d, fields.getJSONObject("pressureRearLeft").getDouble("value"), 0.01);
        assertEquals(2.2d, fields.getJSONObject("pressureRearRight").getDouble("value"), 0.01);

        // E03 tailgate (BCM_FUNC_DOOR 0x21020100 zone 0x20000000) and HVAC recirc/blowing/defrost.
        assertTrue(fields.getJSONObject("tailgateOpen").getBoolean("valid"));
        assertEquals(true, fields.getJSONObject("tailgateOpen").getBoolean("value"));
        assertEquals(true, fields.getJSONObject("recirc").getBoolean("value"));
        assertEquals("floor-face", fields.getJSONObject("blowing").getString("value"));
        assertEquals(false, fields.getJSONObject("rearDefrost").getBoolean("value"));

        // E03 settings (driveMode + startStop) & camera capability (0x23030500 -> 0x23050082).
        assertEquals("COMFORT", fields.getJSONObject("driveMode").getString("value"));
        assertEquals(true, fields.getJSONObject("startStop").getBoolean("value"));
        assertTrue(state.getJSONObject("settings").getJSONObject("driveMode").getBoolean("commandable"));
        assertTrue(state.getJSONObject("settings").getJSONObject("startStop").getBoolean("commandable"));
        assertEquals(OfficialCarContract.PAC_CAMERA_360AM,
                AdaptApiTelemetry.readCameraCapability(car, cache, System.currentTimeMillis()));

        // Recirc and blowing writes succeed cleanly against E03 function signatures.
        AdaptApiTelemetry.WriteOutcome recircWrite = AdaptApiTelemetry.perform(car, "climate-mode", null, "recirc", cache);
        assertTrue(recircWrite.accepted);
        AdaptApiTelemetry.WriteOutcome blowWrite = AdaptApiTelemetry.perform(car, "climate-blowing", null, "defrost", cache);
        assertTrue(blowWrite.accepted);
    }

    /** Sensor events and car-info floats share an id and must not be mixed. */
    public static final class SplitCar {
        int sensorEvents;
        int infoFloats;

        public String isSensorSupported(int id) { return "active"; }
        public String isCarInfoSupported(int id) { return "active"; }
        public String isFunctionSupported(int id) { return "notavailable"; }
        public String isFunctionSupported(int id, int zone) { return "notavailable"; }

        public float getSensorLatestValue(int id) {
            if (id == GeelyOneOsProperties.CAR_SPEED) return 36f;
            if (id == GeelyOneOsProperties.FUEL_PERCENTAGE) return 33f;
            if (id == GeelyOneOsProperties.FUEL_LEVEL) return 18f;
            return Float.NaN;
        }

        public int getSensorEvent(int id) {
            sensorEvents++;
            if (id == GeelyOneOsProperties.IGNITION_STATE) return OneOsContract.IGNITION_ON;
            if (id == GeelyOneOsProperties.GEAR) return OneOsContract.GEAR_DRIVE;
            if (id == GeelyOneOsProperties.CAR_MODE) return OneOsContract.CAR_MODE_NORMAL;
            if (id == GeelyOneOsProperties.SAFE_BELT_DRIVER) return OneOsContract.BELT_BUCKLED;
            return 0;
        }

        public float getCarInfoFloat(int id) {
            infoFloats++;
            if (id == GeelyOneOsProperties.FLT_INFO_FUEL_CAPACITY) return 54f;
            return Float.NaN;
        }

        public int getCarInfoInt(int id) {
            if (id == GeelyOneOsProperties.INT_INFO_VEHICLE_TYPES) return GeelyOneOsProperties.VEHICLE_TYPE_FUEL;
            return 0;
        }

        public boolean registerListener(Object listener, int id) {
            for (int blocked : AdaptApiTelemetry.REGISTER_MAY_FAIL) {
                if (blocked == id) throw new IllegalStateException("registerListener rejected");
            }
            return true;
        }
    }

    public static final class SentinelHvac {
        public String isFunctionSupported(int id, int zone) { return "active"; }
        public int getFunctionValue(int id, int zone) { return 0xFF; }
        public float getCustomizeFunctionValue(int id, int zone) { return Float.NaN; }
    }

    public static final class CascadeHvac {
        final List<String> writes = new ArrayList<String>();
        String powerStatus = "active";
        String fanStatus = "notavailable";
        boolean fanOk;

        public String isFunctionSupported(int id, int zone) {
            if (id == OfficialCarContract.POWER) return powerStatus;
            if (id == OfficialCarContract.FAN) return fanStatus;
            return "notavailable";
        }

        public int getFunctionValue(int id, int zone) {
            if (id == OfficialCarContract.POWER || id == OfficialCarContract.FAN) return 0;
            return 0xFF;
        }

        public boolean setFunctionValue(int id, int value) {
            writes.add(id + ":" + value);
            if (id == OfficialCarContract.FAN) return fanOk;
            if (id == OfficialCarContract.POWER) return "active".equals(powerStatus);
            return false;
        }
    }

    public static final class GlyFake {
        public String getSupportStatus(int id) { return "active"; }

        public float getFloatProperty(int id, int zone) {
            if (id == GeelyOneOsProperties.FLT_INFO_FUEL_CAPACITY) return 54f;
            if (id == GeelyOneOsProperties.CAR_SPEED) return 20f;
            return Float.NaN;
        }

        public int getIntProperty(int id, int zone) {
            if (id == GeelyOneOsProperties.IGNITION_STATE) return OneOsContract.IGNITION_DRIVING;
            if (id == GeelyOneOsProperties.GEAR) return OneOsContract.GEAR_PARK;
            return -1;
        }
    }

    public static final class E03FakeCar {
        public String isSensorSupported(int id) {
            if (id == GeelyOneOsProperties.CAR_SPEED || id == GeelyOneOsProperties.FUEL_LEVEL
                    || id == GeelyOneOsProperties.ODOMETER || id == GeelyOneOsProperties.ENDURANCE_MILEAGE
                    || id == GeelyOneOsProperties.ENGINE_OIL_LEVEL || id == GeelyOneOsProperties.ENGINE_COOLANT_LEVEL
                    || id == GeelyOneOsProperties.GEAR || id == GeelyOneOsProperties.IGNITION_STATE) {
                return "active";
            }
            return "notavailable";
        }

        public String isCarInfoSupported(int id) {
            return (id == GeelyOneOsProperties.FLT_INFO_FUEL_CAPACITY
                    || id == GeelyOneOsProperties.INT_INFO_VEHICLE_TYPES) ? "active" : "notavailable";
        }

        public String isFunctionSupported(int id) { return isFunctionSupported(id, 0); }

        public String isFunctionSupported(int id, int zone) {
            if (id == OfficialCarContract.PAS_FUNC_PAC_CAMERA_TYPE && zone == 0) return "active";
            if (id == OfficialCarContract.DRIVE_MODE || id == OfficialCarContract.START_STOP) return "active";
            if (id == OfficialCarContract.CIRCULATION || id == OfficialCarContract.BLOWING
                    || id == OfficialCarContract.REAR_DEFROST || id == OfficialCarContract.POWER) return "active";
            if (id == AdaptApiTelemetry.BCM_FUNC_DOOR && zone == AdaptApiTelemetry.DOOR_REAR_TRUNK) return "active";
            if (id == GeelyOneOsProperties.FUNC_UNIT_TIRE_PRESSURE) return "active";
            return "notavailable";
        }

        public float getSensorLatestValue(int id) {
            if (id == GeelyOneOsProperties.CAR_SPEED) return 42f;
            if (id == GeelyOneOsProperties.FUEL_LEVEL) return 27500f;
            if (id == GeelyOneOsProperties.ODOMETER) return 12345f;
            if (id == GeelyOneOsProperties.ENDURANCE_MILEAGE) return 320f;
            // E03 returns 0.0f for event sensors (oil/coolant).
            if (id == GeelyOneOsProperties.ENGINE_OIL_LEVEL || id == GeelyOneOsProperties.ENGINE_COOLANT_LEVEL) return 0f;
            return Float.NaN;
        }

        public int getSensorEvent(int id) {
            if (id == GeelyOneOsProperties.ENGINE_OIL_LEVEL) return 2098177;
            if (id == GeelyOneOsProperties.ENGINE_COOLANT_LEVEL) return 2098433;
            if (id == GeelyOneOsProperties.GEAR) return OneOsContract.GEAR_PARK;
            if (id == GeelyOneOsProperties.IGNITION_STATE) return OneOsContract.IGNITION_ON;
            return -1;
        }

        public float getCarInfoFloat(int id) {
            return id == GeelyOneOsProperties.FLT_INFO_FUEL_CAPACITY ? 55000f : 0f;
        }

        public int getCarInfoInt(int id) {
            return id == GeelyOneOsProperties.INT_INFO_VEHICLE_TYPES ? GeelyOneOsProperties.VEHICLE_TYPE_FUEL : -1;
        }

        public int[] getSupportedFunctionValue(int id) {
            if (id == OfficialCarContract.DRIVE_MODE) {
                return new int[]{OfficialCarContract.DRIVE_MODE_ECO, OfficialCarContract.DRIVE_MODE_COMFORT};
            }
            if (id == OfficialCarContract.START_STOP) return new int[]{0, 1};
            return new int[0];
        }

        public int getFunctionValue(int id) { return getFunctionValue(id, 0); }

        public int getFunctionValue(int id, int zone) {
            if (id == OfficialCarContract.PAS_FUNC_PAC_CAMERA_TYPE) return OfficialCarContract.PAS_CAMERA_360CAM;
            if (id == OfficialCarContract.DRIVE_MODE) return OfficialCarContract.DRIVE_MODE_COMFORT;
            if (id == OfficialCarContract.START_STOP) return 1;
            if (id == OfficialCarContract.CIRCULATION) return OfficialCarContract.CIRCULATION_INNER;
            if (id == OfficialCarContract.BLOWING) return OfficialCarContract.BLOWING + 3;
            if (id == OfficialCarContract.REAR_DEFROST) return 0;
            if (id == OfficialCarContract.POWER) return 1;
            if (id == AdaptApiTelemetry.BCM_FUNC_DOOR && zone == AdaptApiTelemetry.DOOR_REAR_TRUNK) return 1;
            if (id == GeelyOneOsProperties.FUNC_UNIT_TIRE_PRESSURE) return GeelyOneOsProperties.UNIT_TIRE_PRESSURE_BAR;
            return 0xFF;
        }

        public boolean setFunctionValue(int id, int value) {
            return id == OfficialCarContract.CIRCULATION || id == OfficialCarContract.BLOWING;
        }
    }

    public static final class E03FakeTpms {
        public FakeTireState getTireState(int id) {
            switch (id) {
                case 1: return new FakeTireState(2.4f, 31f);
                case 2: return new FakeTireState(2.5f, 30f);
                case 3: return new FakeTireState(2.3f, 32f);
                case 4: return new FakeTireState(2.2f, 29f);
                default: return null;
            }
        }
    }

    public static final class FakeTireState {
        private final float pressure, temp;
        FakeTireState(float pressure, float temp) { this.pressure = pressure; this.temp = temp; }
        public float getPressure() { return pressure; }
        public float getTemperature() { return temp; }
        public int getTireWarning() { return 0; }
    }
}
