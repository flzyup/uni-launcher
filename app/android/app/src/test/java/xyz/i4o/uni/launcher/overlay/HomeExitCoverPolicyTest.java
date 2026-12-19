package xyz.i4o.uni.launcher.overlay;

import org.junit.Test;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

public class HomeExitCoverPolicyTest {

    @Test
    public void armsCoverWhenAnyOemBarEvidenceExists() {
        assertTrue(HomeExitCoverPolicy.shouldArmHomeExitCover(true, false, false, false, false, false, false, true));
        assertTrue(HomeExitCoverPolicy.shouldArmHomeExitCover(false, true, false, false, false, false, false, true));
        assertTrue(HomeExitCoverPolicy.shouldArmHomeExitCover(false, false, true, false, false, false, true, true));
        assertTrue(HomeExitCoverPolicy.shouldArmHomeExitCover(false, false, false, true, false, false, true, true));
        assertTrue(HomeExitCoverPolicy.shouldArmHomeExitCover(false, false, false, false, true, false, false, true));
    }

    @Test
    public void armsCoverForNonImmersiveExternalAppBeforeFirstWindowRead() {
        // NetEase (0x1500) reported in front, nav not polled yet, desktop already resumed (BACK exit).
        assertTrue(HomeExitCoverPolicy.shouldArmHomeExitCover(false, false, false, false, false, true, false, true));
        // Dock Home tap while the external app still holds the screen and nothing is known yet.
        assertTrue(HomeExitCoverPolicy.shouldArmHomeExitCover(false, false, false, false, false, false, false, false));
    }

    @Test
    public void skipsCoverForImmersiveAppAndPlainDesktop() {
        // Jimu Music (0x1606) without swipe-up: CarNavigationBar is hidden, no cover needed.
        assertFalse(HomeExitCoverPolicy.shouldArmHomeExitCover(false, false, false, false, false, true, true, false));
        // Home tapped while already on the desktop.
        assertFalse(HomeExitCoverPolicy.shouldArmHomeExitCover(false, false, false, false, false, false, false, true));
    }

    @Test
    public void dockStaysOpaqueWhileHomeExitCoverRuns() {
        assertTrue(HomeExitCoverPolicy.hostCoversDock(true, false, 1080, 1080, false));
        assertTrue(HomeExitCoverPolicy.hostCoversDock(true, false, 0, 1080, false));
        assertFalse(HomeExitCoverPolicy.hostCoversDock(true, false, 1080, 1080, true));
        assertFalse(HomeExitCoverPolicy.hostCoversDock(false, false, 1080, 1080, false));
        assertFalse(HomeExitCoverPolicy.hostCoversDock(true, true, 1080, 1080, false));
        assertFalse(HomeExitCoverPolicy.hostCoversDock(true, false, 984, 1080, false));
    }
}
