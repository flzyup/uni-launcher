package xyz.i4o.uni.launcher.integration;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.json.JSONObject;
import org.junit.Test;

/**
 * Verifies that transient ECU write-settlement glitches never wipe out
 * active climate/seat states or capabilities during pending commands,
 * while genuine confirmed OFF or expired readings remain respected.
 */
public final class OfficialCarClimateStabilizerTest {

    private static JSONObject validField(Object value, boolean writable, long elapsedMs) throws Exception {
        return new JSONObject()
                .put("valid", true)
                .put("value", value)
                .put("supported", true)
                .put("supportStatus", "active")
                .put("writable", writable)
                .put("sdkMappingConsistent", true)
                .put("updatedAtElapsedMs", elapsedMs);
    }

    private static JSONObject invalidField(String reason) throws Exception {
        return new JSONObject()
                .put("valid", false)
                .put("supported", true)
                .put("supportStatus", "inactive")
                .put("writable", false)
                .put("reason", reason);
    }

    @Test
    public void pendingPreservesRecentHvacAndSeatFieldsAcrossTransientInvalidReads() throws Exception {
        long now = 10_000L;
        JSONObject prev = new JSONObject()
                .put("power", validField(true, true, now - 500))
                .put("ac", validField(true, true, now - 500))
                .put("blowing", validField("auto", true, now - 500))
                .put("driverHeat", validField(2, true, now - 500));

        JSONObject raw = new JSONObject()
                .put("power", validField(true, true, now))
                .put("ac", invalidField("FUNCTION_inactive"))
                .put("blowing", invalidField("PA_NOT_ACTIVE"))
                .put("driverHeat", invalidField("FUNCTION_notready"));

        OfficialCarReader.stabilizeClimateFields(raw, prev, true, true, now);

        assertTrue(raw.getJSONObject("ac").getBoolean("valid"));
        assertEquals(true, raw.getJSONObject("ac").getBoolean("value"));
        assertTrue(raw.getJSONObject("blowing").getBoolean("valid"));
        assertEquals("auto", raw.getJSONObject("blowing").getString("value"));
        assertTrue(raw.getJSONObject("driverHeat").getBoolean("valid"));
        assertEquals(2, raw.getJSONObject("driverHeat").getInt("value"));
    }

    @Test
    public void transitionPreservesWritableDuringTransientSdkMappingLag() throws Exception {
        long now = 20_000L;
        JSONObject prev = new JSONObject()
                .put("power", validField(true, true, now - 400))
                .put("ac", validField(false, true, now - 400));

        JSONObject laggedAc = validField(true, false, now)
                .put("sdkMappingConsistent", false);
        JSONObject raw = new JSONObject()
                .put("power", validField(true, true, now))
                .put("ac", laggedAc);

        OfficialCarReader.stabilizeClimateFields(raw, prev, false, true, now);

        assertTrue(raw.getJSONObject("ac").getBoolean("valid"));
        assertTrue(raw.getJSONObject("ac").getBoolean("value"));
        assertTrue(raw.getJSONObject("ac").getBoolean("writable"));
    }

    @Test
    public void confirmedPowerOffAndExpiredPreviousDoNotSynthesizeActiveFields() throws Exception {
        long now = 30_000L;
        JSONObject prev = new JSONObject()
                .put("power", validField(true, true, now - 400))
                .put("ac", validField(true, true, now - 400))
                .put("driverHeat", validField(1, true, now - 6000));

        JSONObject raw = new JSONObject()
                .put("power", validField(false, true, now))
                .put("ac", invalidField("FUNCTION_inactive"))
                .put("driverHeat", invalidField("FUNCTION_inactive"));

        // Post-confirm transition with power=false: HVAC should report OFF/invalid as read,
        // and driverHeat > 5s old must not be carried forward even when pending.
        OfficialCarReader.stabilizeClimateFields(raw, prev, false, true, now);
        assertFalse(raw.getJSONObject("ac").getBoolean("valid"));
        assertFalse(raw.getJSONObject("driverHeat").getBoolean("valid"));

        OfficialCarReader.stabilizeClimateFields(raw, prev, true, true, now);
        assertFalse(raw.getJSONObject("driverHeat").getBoolean("valid"));
    }
}
