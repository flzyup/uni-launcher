package xyz.i4o.uni.launcher.overlay;

import org.junit.Test;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

public class NavigationInsetsTest {
    private static final String SAVED = "uniNativeInsetsOriginal";
    private static final String APPLIED = "uniNativeInsetsApplied";

    @Test
    public void restoreMigratesUniOverlayToInactiveEvenWhenSavedWasTrue() {
        SystemNavigationPolicyTest.InMemoryPrefs prefs = new SystemNavigationPolicyTest.InMemoryPrefs();
        prefs.edit().putBoolean(SAVED, true).putBoolean(APPLIED, true).commit();

        FakeOverlayController controller = new FakeOverlayController();
        controller.hasPermission = true;
        controller.overlayEnabled = Boolean.TRUE;

        assertTrue(NavigationInsets.restore(controller, prefs));
        assertEquals(Boolean.FALSE, controller.overlayEnabled);
        assertEquals(1, controller.disableCalls);
        assertEquals(1, controller.refreshCalls);
        assertFalse(prefs.contains(SAVED));
        assertFalse(prefs.contains(APPLIED));
    }

    @Test
    public void restorePreservesBookkeepingWhenPermissionDeniedOrDisableFailsAndCleansOnRetry() {
        SystemNavigationPolicyTest.InMemoryPrefs prefs = new SystemNavigationPolicyTest.InMemoryPrefs();
        prefs.edit().putBoolean(SAVED, false).putBoolean(APPLIED, true).commit();

        FakeOverlayController controller = new FakeOverlayController();
        controller.overlayEnabled = Boolean.TRUE;

        // 1. Permission missing: preserve SAVED and APPLIED for retry.
        controller.hasPermission = false;
        assertFalse(NavigationInsets.restore(controller, prefs));
        assertEquals(Boolean.TRUE, controller.overlayEnabled);
        assertEquals(0, controller.refreshCalls);
        assertTrue(prefs.contains(SAVED));
        assertTrue(prefs.contains(APPLIED));

        // 2. Permission granted, but setEnabled(..., false, user) returns false: preserve bookkeeping.
        controller.hasPermission = true;
        controller.disableResult = false;
        assertFalse(NavigationInsets.restore(controller, prefs));
        assertEquals(Boolean.TRUE, controller.overlayEnabled);
        assertEquals(0, controller.refreshCalls);
        assertTrue(prefs.contains(SAVED));
        assertTrue(prefs.contains(APPLIED));

        // 3. Binder/reflection throws exception: preserve bookkeeping.
        controller.disableResult = true;
        controller.throwOnDisable = true;
        assertFalse(NavigationInsets.restore(controller, prefs));
        assertEquals(Boolean.TRUE, controller.overlayEnabled);
        assertEquals(0, controller.refreshCalls);
        assertTrue(prefs.contains(SAVED));
        assertTrue(prefs.contains(APPLIED));

        // 4. Retry succeeds: overlay disabled, policy refreshed, bookkeeping deleted.
        controller.throwOnDisable = false;
        assertTrue(NavigationInsets.restore(controller, prefs));
        assertEquals(Boolean.FALSE, controller.overlayEnabled);
        assertEquals(1, controller.refreshCalls);
        assertFalse(prefs.contains(SAVED));
        assertFalse(prefs.contains(APPLIED));
    }

    @Test
    public void restoreCleansBookkeepingWithoutRefreshWhenOverlayAlreadyInactiveOrNotInstalled() {
        SystemNavigationPolicyTest.InMemoryPrefs prefs = new SystemNavigationPolicyTest.InMemoryPrefs();
        prefs.edit().putBoolean(SAVED, true).putBoolean(APPLIED, true).commit();

        FakeOverlayController controller = new FakeOverlayController();
        controller.hasPermission = true;
        controller.overlayEnabled = null; // Not installed

        assertTrue(NavigationInsets.restore(controller, prefs));
        assertEquals(0, controller.disableCalls);
        assertEquals(0, controller.refreshCalls);
        assertFalse(prefs.contains(SAVED));
        assertFalse(prefs.contains(APPLIED));
    }

    static final class FakeOverlayController implements NavigationInsets.OverlayController {
        boolean hasPermission = true;
        Boolean overlayEnabled = Boolean.FALSE;
        boolean disableResult = true;
        boolean throwOnDisable = false;
        int disableCalls = 0;
        int refreshCalls = 0;

        @Override public boolean hasChangeOverlayPermission() { return hasPermission; }
        @Override public Boolean isUniOverlayEnabled() { return overlayEnabled; }
        @Override public boolean disableUniOverlay() throws Exception {
            disableCalls++;
            if (throwOnDisable) throw new IllegalStateException("binder dead");
            if (!disableResult) return false;
            overlayEnabled = Boolean.FALSE;
            return true;
        }
        @Override public void refreshDisplayPolicy() { refreshCalls++; }
    }
}
