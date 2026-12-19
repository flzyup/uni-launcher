package xyz.i4o.uni.launcher.overlay;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

public class ImmersiveWindowStateTest {
    private static final String CAR_NAV_HIDDEN =
            "  Window #0 Window{98d5e10 u0 CarNavigationBar}:\n"
                    + "    mDisplayId=0 stackId=0\n"
                    + "    mAttrs={(0,0)(fillxfill) ty=NAVIGATION_BAR fmt=TRANSLUCENT}\n"
                    + "    mFrame=[0,944][1920,1080] last=[0,944][1920,1080]\n"
                    + "      Surface: shown=false layer=0 alpha=1.0 rect=(0.0,0.0) 1920 x 136\n"
                    + "    isOnScreen=false\n"
                    + "    isVisible=false\n";

    private static final String CAR_NAV_SHOWN =
            "  Window #0 Window{98d5e10 u0 CarNavigationBar}:\n"
                    + "    mDisplayId=0 stackId=0\n"
                    + "    mAttrs={(0,0)(fillxfill) ty=NAVIGATION_BAR fmt=TRANSLUCENT}\n"
                    + "    mFrame=[0,944][1920,1080] last=[0,944][1920,1080]\n"
                    + "      Surface: shown=true layer=0 alpha=1.0 rect=(0.0,0.0) 1920 x 136\n"
                    + "    isOnScreen=true\n"
                    + "    isVisible=true\n";

    @Test
    public void neteaseWithoutHideNavigationIsNotImmersive() {
        String appDump =
                "  Window #0 Window{a8137a8 u0 com.netease.cloudmusic.iot/com.netease.cloudmusic.activity.CloudMusicRNActivity}:\n"
                        + "    mDisplayId=0 stackId=42\n"
                        + "    mOwnerUid=10114 mShowToOwnerOnly=true package=com.netease.cloudmusic.iot appop=NONE\n"
                        + "    mAttrs={(0,0)(fillxfill) ty=BASE_APPLICATION fmt=TRANSPARENT vsysui=LAYOUT_STABLE LAYOUT_FULLSCREEN IMMERSIVE_STICKY}\n"
                        + "    mViewVisibility=0x0 mHaveFrame=true mObscured=false\n"
                        + "    mSeq=0 mSystemUiVisibility=0x1500\n"
                        + "    mHasSurface=true isReadyForDisplay()=true mWindowRemovalAllowed=false\n"
                        + "    isOnScreen=true\n"
                        + "  mCurrentFocus=Window{a8137a8 u0 com.netease.cloudmusic.iot/com.netease.cloudmusic.activity.CloudMusicRNActivity}\n";

        ImmersiveWindowState state =
                ImmersiveWindowState.parse(appDump, CAR_NAV_SHOWN, "com.netease.cloudmusic.iot");

        assertTrue(state.known);
        assertFalse(state.immersive);
        assertTrue(state.appReady);
        assertFalse(state.splashActive);
        assertTrue(state.navBarVisible);
        assertEquals(944, state.navBarTop);
    }

    @Test
    public void jimuWithHideNavigationAndHiddenCarNavIsImmersive() {
        String appDump =
                "  Window #0 Window{1dfe7ea u0 com.uestcit.jimu.music/com.uestcit.jimu.music.ui.MainActivity}:\n"
                        + "    mDisplayId=0 stackId=43\n"
                        + "    mOwnerUid=10075 mShowToOwnerOnly=true package=com.uestcit.jimu.music appop=NONE\n"
                        + "    mAttrs={(0,0)(fillxfill) ty=BASE_APPLICATION vsysui=HIDE_NAVIGATION FULLSCREEN IMMERSIVE_STICKY}\n"
                        + "    mViewVisibility=0x0 mHaveFrame=true mObscured=false\n"
                        + "    mSeq=0 mSystemUiVisibility=0x1606\n"
                        + "    mHasSurface=true isReadyForDisplay()=true mWindowRemovalAllowed=false\n"
                        + "    isOnScreen=true\n"
                        + "  mCurrentFocus=Window{1dfe7ea u0 com.uestcit.jimu.music/com.uestcit.jimu.music.ui.MainActivity}\n";

        ImmersiveWindowState state =
                ImmersiveWindowState.parse(appDump, CAR_NAV_HIDDEN, "com.uestcit.jimu.music");

        assertTrue(state.known);
        assertTrue(state.immersive);
        assertTrue(state.appReady);
        assertFalse(state.splashActive);
        assertFalse(state.navBarVisible);
        assertEquals(944, state.navBarTop);
    }

    @Test
    public void splashScreenDoesNotCountAsAppReadyOrImmersive() {
        String appDump =
                "  Window #0 Window{cc1234 u0 Splash Screen com.netease.cloudmusic.iot}:\n"
                        + "    mDisplayId=0 stackId=42\n"
                        + "    mOwnerUid=10114 package=com.netease.cloudmusic.iot appop=NONE\n"
                        + "    mAttrs={(0,0)(fillxfill) ty=APPLICATION_STARTING fmt=OPAQUE}\n"
                        + "    mViewVisibility=0x0 mHaveFrame=true mObscured=false\n"
                        + "    mSeq=0 mSystemUiVisibility=0x0\n"
                        + "    mHasSurface=true isReadyForDisplay()=true mWindowRemovalAllowed=false\n"
                        + "    isOnScreen=true\n";

        ImmersiveWindowState state =
                ImmersiveWindowState.parse(appDump, CAR_NAV_HIDDEN, "com.netease.cloudmusic.iot");

        assertFalse(state.known);
        assertFalse(state.immersive);
        assertFalse(state.appReady);
        assertTrue(state.splashActive);
        assertFalse(state.navBarVisible);
        assertEquals(944, state.navBarTop);
    }

    @Test
    public void jimuWithHideNavigationStaysImmersiveDuringTransientCarNavBar() {
        String appDump =
                "  Window #0 Window{1dfe7ea u0 com.uestcit.jimu.music/com.uestcit.jimu.music.ui.MainActivity}:\n"
                        + "    mDisplayId=0 stackId=43\n"
                        + "    package=com.uestcit.jimu.music appop=NONE\n"
                        + "    mAttrs={(0,0)(fillxfill) ty=BASE_APPLICATION}\n"
                        + "    mViewVisibility=0x0 mHaveFrame=true mObscured=false\n"
                        + "    mSeq=0 mSystemUiVisibility=0x1606\n"
                        + "    mHasSurface=true isReadyForDisplay()=true\n"
                        + "    isOnScreen=true\n"
                        + "  mCurrentFocus=Window{1dfe7ea u0 com.uestcit.jimu.music/com.uestcit.jimu.music.ui.MainActivity}\n";

        ImmersiveWindowState state =
                ImmersiveWindowState.parse(appDump, CAR_NAV_SHOWN, "com.uestcit.jimu.music");

        assertTrue(state.known);
        assertTrue(state.immersive);
        assertTrue(state.appReady);
        assertTrue(state.navBarVisible);
        assertEquals(944, state.navBarTop);
    }
}
