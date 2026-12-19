package xyz.i4o.uni.launcher.overlay;

import android.content.SharedPreferences;
import android.view.View;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import org.junit.Test;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

public class SystemNavigationPolicyTest {
    private static final String PKG = "xyz.i4o.uni.launcher";
    private static final String OWNED_RULE =
        "immersive.full=*,-com.ecarx.parking,-com.android.packageinstaller";

    @Test
    public void detectsImmersiveFullAndNavigationPolicies() {
        assertTrue(SystemNavigationPolicy.isHiddenByPolicy(OWNED_RULE, PKG));
        assertTrue(SystemNavigationPolicy.isHiddenByPolicy("immersive.navigation=*", PKG));
        assertTrue(SystemNavigationPolicy.isHiddenByPolicy(
            "immersive.status=*:immersive.navigation=" + PKG, PKG));
    }

    @Test
    public void respectsExclusionsAndUnsetPolicies() {
        assertFalse(SystemNavigationPolicy.isHiddenByPolicy(null, PKG));
        assertFalse(SystemNavigationPolicy.isHiddenByPolicy("", PKG));
        assertFalse(SystemNavigationPolicy.isHiddenByPolicy("immersive.status=*", PKG));
        assertFalse(SystemNavigationPolicy.isHiddenByPolicy("immersive.full=*,-" + PKG, PKG));
    }

    @Test
    public void shouldSuppressTransientNavigationRequiresAllSafetyGates() {
        assertTrue(SystemNavigationPolicy.shouldSuppressTransientNavigation(true, true, true));
        assertFalse(SystemNavigationPolicy.shouldSuppressTransientNavigation(false, true, true));
        assertFalse(SystemNavigationPolicy.shouldSuppressTransientNavigation(true, false, true));
        assertFalse(SystemNavigationPolicy.shouldSuppressTransientNavigation(true, true, false));
    }

    @Test
    public void desiredStatusBarServiceDisableFlagsTracksActiveReplacementOrHostLifecycle() {
        int expected = SystemNavigationPolicy.DISABLE_NAVIGATION_TRANSIENT_FLAGS;
        assertEquals(0x01600000, expected);

        assertEquals(expected, SystemNavigationPolicy.desiredStatusBarServiceDisableFlags(true, true, true, false));
        assertEquals(expected, SystemNavigationPolicy.desiredStatusBarServiceDisableFlags(true, true, false, true));
        assertEquals(expected, SystemNavigationPolicy.desiredStatusBarServiceDisableFlags(true, true, true, true));

        assertEquals(0, SystemNavigationPolicy.desiredStatusBarServiceDisableFlags(false, true, true, true));
        assertEquals(0, SystemNavigationPolicy.desiredStatusBarServiceDisableFlags(true, false, true, true));
        assertEquals(0, SystemNavigationPolicy.desiredStatusBarServiceDisableFlags(true, true, false, false));
    }

    @Test
    public void desiredWindowSystemUiVisibilityIncludesFullLayoutAndAndroid9IsNavBarEmptyFlags() {
        assertEquals(0, SystemNavigationPolicy.desiredWindowSystemUiVisibility(false, false));
        assertEquals(0, SystemNavigationPolicy.desiredWindowSystemUiVisibility(false, true));

        int baseHidden = View.SYSTEM_UI_FLAG_LAYOUT_STABLE
            | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
            | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
            | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
            | View.SYSTEM_UI_FLAG_FULLSCREEN
            | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY;
        assertEquals(0x00001706, baseHidden);
        assertEquals(baseHidden, SystemNavigationPolicy.desiredWindowSystemUiVisibility(true, false));

        int suppressed = SystemNavigationPolicy.desiredWindowSystemUiVisibility(true, true);
        assertEquals(0x01601706, suppressed);
        assertEquals(0x01600000, suppressed & 0x01600000);
        assertEquals(0x01600000, suppressed & 0x03ff0000);
    }

    @Test
    public void detectsSystemNavigationIntrusionForTransientAndForcedImeStates() {
        int normalHidden = 0x01601706;
        assertFalse(SystemNavigationPolicy.isSystemNavigationIntruding(0, true));
        assertFalse(SystemNavigationPolicy.isSystemNavigationIntruding(normalHidden, true));
        assertFalse(SystemNavigationPolicy.isSystemNavigationIntruding(0x00001706, true));
        assertFalse(SystemNavigationPolicy.isSystemNavigationIntruding(0x08001706, false));

        assertTrue(SystemNavigationPolicy.isSystemNavigationIntruding(
            normalHidden | SystemNavigationPolicy.NAVIGATION_BAR_TRANSIENT, true));

        int imeForcedNavVisible = normalHidden & ~View.SYSTEM_UI_FLAG_HIDE_NAVIGATION;
        assertTrue(SystemNavigationPolicy.isSystemNavigationIntruding(imeForcedNavVisible, true));
    }

    @Test
    public void dismissTransientSystemUiVisibilityPreservesImmersiveBitsAndClearsTransientFlag() {
        int mask = SystemNavigationPolicy.DISMISS_TRANSIENT_SYSTEM_UI_VISIBILITY;
        assertEquals(0x00001606, mask);
        assertEquals(0, mask & SystemNavigationPolicy.NAVIGATION_BAR_TRANSIENT);
        assertTrue((mask & View.SYSTEM_UI_FLAG_HIDE_NAVIGATION) != 0);
        assertTrue((mask & View.SYSTEM_UI_FLAG_FULLSCREEN) != 0);
        assertFalse(SystemNavigationPolicy.dismissTransientNavigationBar(null));
    }

    @Test
    public void stripOwnedPolicyRulesCleansLegacyUniRulesAndPreservesExternalNavigationPolicy() {
        assertNull(SystemNavigationPolicy.stripOwnedPolicyRules(null, null, null, null));
        assertNull(SystemNavigationPolicy.stripOwnedPolicyRules(OWNED_RULE, "<unset>", OWNED_RULE, null));
        assertNull(SystemNavigationPolicy.stripOwnedPolicyRules(OWNED_RULE, null, null, null));
        assertNull(SystemNavigationPolicy.stripOwnedPolicyRules(
            "immersive.full=*,-com.ecarx.parking", null, null, null));
        assertNull(SystemNavigationPolicy.stripOwnedPolicyRules(
            "immersive.status=*,-com.ecarx.parking", null, null, null));
        assertNull(SystemNavigationPolicy.stripOwnedPolicyRules(
            "immersive.navigation=*", null, null, "<unset>"));

        // Pre-existing third-party immersive.navigation=* stored in SAVED must NOT be stripped.
        assertEquals("immersive.navigation=*",
            SystemNavigationPolicy.stripOwnedPolicyRules(
                OWNED_RULE, "immersive.navigation=*", OWNED_RULE, null));

        // Pre-existing third-party immersive.navigation=* alongside UNI's owned rule without savedPolicy is preserved.
        assertEquals("immersive.navigation=*",
            SystemNavigationPolicy.stripOwnedPolicyRules(
                "immersive.navigation=*:" + OWNED_RULE, null, null, null));

        // If NavigationChrome owned immersive.navigation=* (legacySavedPolicy present), unwrap to legacySavedPolicy.
        assertNull(SystemNavigationPolicy.stripOwnedPolicyRules(
            OWNED_RULE, "immersive.navigation=*", OWNED_RULE, "<unset>"));

        // Restores pre-UNI external vendor policy when saved/applied match.
        assertEquals("immersive.status=com.vendor.app",
            SystemNavigationPolicy.stripOwnedPolicyRules(
                OWNED_RULE, "immersive.status=com.vendor.app", OWNED_RULE, null));

        // Preserves unrelated third-party rules when removing UNI's owned segment.
        assertEquals("immersive.full=com.thirdparty.kiosk",
            SystemNavigationPolicy.stripOwnedPolicyRules(
                "immersive.full=com.thirdparty.kiosk:" + OWNED_RULE, null, null, null));

        // Does not touch third-party immersive.navigation=* when UNI has no legacySavedPolicy record.
        assertEquals("immersive.navigation=*",
            SystemNavigationPolicy.stripOwnedPolicyRules(
                "immersive.navigation=*", null, null, null));
    }

    @Test
    public void setHiddenManagesOwnedPolicyWithBackupAndRollbackOnFailure() {
        InMemoryPrefs prefs = new InMemoryPrefs();
        FakePolicyStore store = new FakePolicyStore();
        store.currentPolicy = "immersive.navigation=*";

        // 1. Enabling writes OWNED_RULE, saves pre-existing policy, and syncs status bar callback.
        int[] syncCount = {0};
        assertTrue(SystemNavigationPolicy.setHidden(store, true, () -> syncCount[0]++, prefs, true));
        assertEquals(OWNED_RULE, store.currentPolicy);
        assertEquals("immersive.navigation=*", prefs.getString("uniSystemNavSaved", null));
        assertEquals(OWNED_RULE, prefs.getString("uniSystemNavApplied", null));
        assertTrue(prefs.getBoolean("systemNavigationHidden", false));
        assertEquals(1, syncCount[0]);

        // 2. Disabling while permission denied or write fails MUST preserve bookkeeping.
        store.canWrite = false;
        assertFalse(SystemNavigationPolicy.setHidden(store, true, null, prefs, false));
        assertTrue(prefs.contains("uniSystemNavSaved"));
        assertTrue(prefs.getBoolean("systemNavigationHidden", false));

        store.canWrite = true;
        store.writeResult = false;
        assertFalse(SystemNavigationPolicy.setHidden(store, true, null, prefs, false));
        assertTrue(prefs.contains("uniSystemNavSaved"));
        assertEquals(OWNED_RULE, store.currentPolicy);

        // 3. Disabling when write succeeds restores previous policy and clears bookkeeping.
        store.writeResult = true;
        assertTrue(SystemNavigationPolicy.setHidden(store, true, () -> syncCount[0]++, prefs, false));
        assertEquals("immersive.navigation=*", store.currentPolicy);
        assertFalse(prefs.contains("uniSystemNavSaved"));
        assertFalse(prefs.contains("uniSystemNavApplied"));
        assertFalse(prefs.getBoolean("systemNavigationHidden", true));
        assertEquals(2, syncCount[0]);
    }

    static final class FakePolicyStore implements SystemNavigationPolicy.PolicyStore {
        boolean canWrite = true;
        boolean writeResult = true;
        boolean throwOnWrite = false;
        String currentPolicy;

        @Override public boolean canWriteSecureSettings() { return canWrite; }
        @Override public String readPolicyControl() { return currentPolicy; }
        @Override public boolean writePolicyControl(String value) {
            if (throwOnWrite) throw new SecurityException("write failed");
            if (!writeResult) return false;
            currentPolicy = value;
            return true;
        }
    }

    static final class InMemoryPrefs implements SharedPreferences {
        final Map<String, Object> data = new HashMap<>();
        boolean commitResult = true;

        @Override public Map<String, ?> getAll() { return new HashMap<>(data); }
        @Override public String getString(String key, String defValue) {
            Object v = data.get(key);
            return v instanceof String ? (String) v : defValue;
        }
        @Override @SuppressWarnings("unchecked")
        public Set<String> getStringSet(String key, Set<String> defValues) {
            Object v = data.get(key);
            return v instanceof Set ? new HashSet<>((Set<String>) v) : defValues;
        }
        @Override public int getInt(String key, int defValue) {
            Object v = data.get(key);
            return v instanceof Integer ? (Integer) v : defValue;
        }
        @Override public long getLong(String key, long defValue) {
            Object v = data.get(key);
            return v instanceof Long ? (Long) v : defValue;
        }
        @Override public float getFloat(String key, float defValue) {
            Object v = data.get(key);
            return v instanceof Float ? (Float) v : defValue;
        }
        @Override public boolean getBoolean(String key, boolean defValue) {
            Object v = data.get(key);
            return v instanceof Boolean ? (Boolean) v : defValue;
        }
        @Override public boolean contains(String key) { return data.containsKey(key); }
        @Override public Editor edit() { return new EditorImpl(); }
        @Override public void registerOnSharedPreferenceChangeListener(OnSharedPreferenceChangeListener l) {}
        @Override public void unregisterOnSharedPreferenceChangeListener(OnSharedPreferenceChangeListener l) {}

        final class EditorImpl implements Editor {
            final Map<String, Object> pending = new HashMap<>();
            final Set<String> removals = new HashSet<>();
            boolean clear = false;

            @Override public Editor putString(String key, String value) {
                if (value == null) { removals.add(key); pending.remove(key); }
                else { removals.remove(key); pending.put(key, value); }
                return this;
            }
            @Override public Editor putStringSet(String key, Set<String> values) {
                if (values == null) { removals.add(key); pending.remove(key); }
                else { removals.remove(key); pending.put(key, new HashSet<>(values)); }
                return this;
            }
            @Override public Editor putInt(String key, int value) { removals.remove(key); pending.put(key, value); return this; }
            @Override public Editor putLong(String key, long value) { removals.remove(key); pending.put(key, value); return this; }
            @Override public Editor putFloat(String key, float value) { removals.remove(key); pending.put(key, value); return this; }
            @Override public Editor putBoolean(String key, boolean value) { removals.remove(key); pending.put(key, value); return this; }
            @Override public Editor remove(String key) { pending.remove(key); removals.add(key); return this; }
            @Override public Editor clear() { clear = true; pending.clear(); removals.clear(); return this; }
            @Override public boolean commit() {
                if (!commitResult) return false;
                apply();
                return true;
            }
            @Override public void apply() {
                if (!commitResult) return;
                if (clear) data.clear();
                for (String k : removals) data.remove(k);
                data.putAll(pending);
            }
        }
    }
}
