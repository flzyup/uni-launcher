package xyz.i4o.uni.launcher.integration.display;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import java.lang.reflect.Method;
import org.junit.Test;

/** IP753 exposes the presentation switch on DimInteraction, not NaviInteraction. */
public final class DimPresentationGateTest {
    public static final class DimLike {
        public void setPresentationToDimSwitch(int appType, String pkg, String owner, boolean on) {}
    }

    public static final class NaviLike {
        public void notifyNavigationStatus(int status) {}
    }

    public static final class WrongSignature {
        public void setPresentationToDimSwitch(boolean on) {}
    }

    @Test
    public void findsSwitchOnDimInteractionShape() throws Exception {
        Method method = DimPresentationGate.findSwitchMethod(DimLike.class);
        assertNotNull(method);
    }

    @Test
    public void naviInteractionWithoutSwitchIsMissing() {
        assertNull(DimPresentationGate.findSwitchMethod(NaviLike.class));
    }

    @Test
    public void rejectsWrongSignature() {
        assertNull(DimPresentationGate.findSwitchMethod(WrongSignature.class));
    }

    @Test
    public void respectsPreferClusterOverNaviFlag() {
        assertFalse(DimPresentationGate.shouldYieldToNavi(false, false));
        assertFalse(DimPresentationGate.shouldYieldToNavi(false, true));
        assertTrue(DimPresentationGate.shouldYieldToNavi(true, false));
        assertFalse(DimPresentationGate.shouldYieldToNavi(true, true));
    }
}
