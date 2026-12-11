package xyz.i4o.uni.launcher.overlay;

import org.junit.Test;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

public class SystemNavigationPolicyTest {
    private static final String PKG = "xyz.i4o.uni.launcher";

    @Test
    public void detectsImmersiveFullAndNavigationPolicies() {
        assertTrue(SystemNavigationPolicy.isHiddenByPolicy(
            "immersive.full=*,-com.ecarx.parking,-com.android.packageinstaller", PKG));
        assertTrue(SystemNavigationPolicy.isHiddenByPolicy(
            "immersive.navigation=*", PKG));
        assertTrue(SystemNavigationPolicy.isHiddenByPolicy(
            "immersive.status=*:immersive.navigation=" + PKG, PKG));
    }

    @Test
    public void respectsExclusionsAndUnsetPolicies() {
        assertFalse(SystemNavigationPolicy.isHiddenByPolicy(null, PKG));
        assertFalse(SystemNavigationPolicy.isHiddenByPolicy("", PKG));
        assertFalse(SystemNavigationPolicy.isHiddenByPolicy("immersive.status=*", PKG));
        assertFalse(SystemNavigationPolicy.isHiddenByPolicy(
            "immersive.full=*,-" + PKG, PKG));
    }
}
