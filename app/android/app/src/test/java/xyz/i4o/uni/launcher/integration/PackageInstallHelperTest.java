package xyz.i4o.uni.launcher.integration;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import android.app.AppOpsManager;
import org.junit.Test;

/**
 * Verifies unknown-source install permission checks across standard AppOps,
 * explicit user denial, and platform-signed ROM configurations.
 */
public final class PackageInstallHelperTest {
    @Test
    public void allowsPreOreoAndStandardPmGrant() {
        assertTrue(PackageInstallHelper.canRequestPackageInstalls(
                24, false, false, false, AppOpsManager.MODE_ERRORED));
        assertTrue(PackageInstallHelper.canRequestPackageInstalls(
                28, true, false, false, AppOpsManager.MODE_DEFAULT));
    }

    @Test
    public void allowsPlatformSignedInstallOrDefaultGrantWhenPmReturnsFalse() {
        // Platform-signed app holding INSTALL_PACKAGES.
        assertTrue(PackageInstallHelper.canRequestPackageInstalls(
                28, false, true, true, AppOpsManager.MODE_DEFAULT));
        // Platform-signed signature|appop REQUEST_INSTALL_PACKAGES still in MODE_DEFAULT
        // (Settings UI shows green ON while PM.canRequestPackageInstalls returns false).
        assertTrue(PackageInstallHelper.canRequestPackageInstalls(
                28, false, false, true, AppOpsManager.MODE_DEFAULT));
        // Explicitly allowed in AppOps.
        assertTrue(PackageInstallHelper.canRequestPackageInstalls(
                28, false, false, false, AppOpsManager.MODE_ALLOWED));
    }

    @Test
    public void rejectsDeniedOrUnprivilegedDefaultApps() {
        // Non-platform app in MODE_DEFAULT without user toggle must open Settings.
        assertFalse(PackageInstallHelper.canRequestPackageInstalls(
                28, false, false, false, AppOpsManager.MODE_DEFAULT));
        // Explicitly denied in AppOps without INSTALL_PACKAGES must open Settings.
        assertFalse(PackageInstallHelper.canRequestPackageInstalls(
                28, false, false, true, AppOpsManager.MODE_ERRORED));
        assertFalse(PackageInstallHelper.canRequestPackageInstalls(
                28, false, false, false, AppOpsManager.MODE_IGNORED));
    }
}
