package xyz.i4o.uni.launcher.overlay;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

public class WorkspacePolicyTest {
    private static final String TARGET = "0 0 1920 984";
    private static final String LOADING = TARGET + "|com.netease.cloudmusic.iot/.app.LoadingActivity";
    private static final String MAIN = TARGET + "|com.netease.cloudmusic.iot/com.netease.cloudmusic.activity.CloudMusicRNActivity";

    @Test
    public void restampsWhenTopActivityChangesInsideAlreadyResizedStack() {
        assertTrue(WorkspacePolicy.needsActivityRestamp(true, MAIN, LOADING));
    }

    @Test
    public void restampsWhenStackAlreadyAtTargetBoundsAfterProcessRestart() {
        assertTrue(WorkspacePolicy.needsActivityRestamp(true, MAIN, null));
    }

    @Test
    public void skipsRestampOnceCurrentTopActivityIsStampedAtTargetBounds() {
        assertFalse(WorkspacePolicy.needsActivityRestamp(true, MAIN, MAIN));
    }

    @Test
    public void doesNotClaimRestampWhenBoundsHaveNotLandedYet() {
        assertFalse(WorkspacePolicy.needsActivityRestamp(false, MAIN, LOADING));
    }
}
