package xyz.i4o.uni.launcher.integration.display;

import android.content.Context;
import android.os.SystemClock;

import java.lang.reflect.Method;

/**
 * Experimental Situation-B helper: asks AdaptAPI's {@code DimInteraction} to expose the Android
 * cluster presentation layer even when Amap navigation is not active.
 *
 * <p>On IP753 / DCY11 the switch lives on {@code DimInteraction} itself
 * ({@code setPresentationToDimSwitch(int, String, String, boolean)}), not on
 * {@code INaviInteraction}. Safety rule: whenever Amap is navigating/casting, UNI yields
 * control immediately and NEVER calls {@code setPresentationToDimSwitch(..., false)} on
 * teardown, so it cannot blank out a live navigation map.
 */
public final class DimPresentationGate {
    private static final String ENTRY = "com.ecarx.xui.adaptapi.diminteraction.DimInteraction";
    /** AdaptAPI DimInteraction.APP_TYPE_AMAP; used when the static field cannot be read. */
    private static final int APP_TYPE_AMAP_FALLBACK = 1;

    private final Context context;
    private Object switchTarget;
    private Method setSwitchMethod;
    private int appTypeAmap = APP_TYPE_AMAP_FALLBACK;
    private boolean initialized;
    private boolean assertedByUs;
    private boolean yieldedToNavi;
    private long lastAssertAt;
    private String lastReport = "未开启";
    /** Re-assert while idle: Amap/OEM can turn the switch off without a UNI callback. */
    private static final long REASSERT_MS = 8000L;

    public DimPresentationGate(Context context) {
        this.context = context.getApplicationContext();
    }

    public String report() {
        return lastReport;
    }

    /**
     * Reconcile the DIM presentation switch with user preference and Amap navigation state.
     *
     * @param enabled        whether the experimental "常开副屏通道" toggle is on
     * @param amapNavigating whether Amap appears to be actively navigating right now
     */
    public void sync(boolean enabled, boolean amapNavigating) {
        sync(enabled, amapNavigating, false);
    }

    static boolean shouldYieldToNavi(boolean amapNavigating, boolean preferOverNavi) {
        return amapNavigating && !preferOverNavi;
    }

    /**
     * Reconcile the DIM presentation switch with user preference and Amap navigation state.
     *
     * @param enabled        whether the experimental "常开副屏通道" toggle is on
     * @param amapNavigating whether Amap appears to be actively navigating right now
     * @param preferOverNavi when true, keep asserting UNI's claim even while navigating
     */
    public void sync(boolean enabled, boolean amapNavigating, boolean preferOverNavi) {
        if (!enabled) {
            release(amapNavigating);
            lastReport = "未开启";
            return;
        }
        if (shouldYieldToNavi(amapNavigating, preferOverNavi)) {
            // Yield ownership silently — never flip the switch off while Amap owns the cluster.
            assertedByUs = false;
            yieldedToNavi = true;
            lastReport = "高德导航中，已自动让出副屏通道";
            return;
        }
        yieldedToNavi = false;
        if (!ensureBound()) return;
        long now = SystemClock.elapsedRealtime();
        if (assertedByUs && now - lastAssertAt < REASSERT_MS) return;
        invokeSwitch(true, amapNavigating && preferOverNavi);
    }

    /** Release our own switch claim if we opened it and Amap is not navigating. */
    public void release(boolean amapNavigating) {
        if (!assertedByUs || amapNavigating || yieldedToNavi) {
            assertedByUs = false;
            return;
        }
        if (switchTarget != null && setSwitchMethod != null) {
            invokeSwitch(false, false);
        }
        assertedByUs = false;
    }

    private boolean ensureBound() {
        if (initialized) return switchTarget != null && setSwitchMethod != null;
        initialized = true;
        try {
            Class<?> entryClass = Class.forName(ENTRY);
            appTypeAmap = readAmapAppType(entryClass);
            Method create = entryClass.getMethod("create", Context.class);
            Object dim = create.invoke(null, context);
            if (dim == null) {
                lastReport = "DimInteraction.create 返回空";
                return false;
            }
            // IP753's DimInteractionImpl.setPresentationToDimSwitch immediately calls
            // NaviInteraction.updateNavigationAppState; getNaviInteraction() must run first
            // or that field is still null.
            Object navi = null;
            try {
                Method getNavi = dim.getClass().getMethod("getNaviInteraction");
                navi = getNavi.invoke(dim);
            } catch (NoSuchMethodException ignored) {
            }
            Method setSwitch = findSwitchMethod(dim.getClass());
            Object target = dim;
            if (setSwitch == null && navi != null) {
                // Older or vendor-wrapped firmwares may still hang the switch on NaviInteraction.
                Method naviSwitch = findSwitchMethod(navi.getClass());
                if (naviSwitch != null) {
                    setSwitch = naviSwitch;
                    target = navi;
                }
            }
            if (setSwitch == null) {
                lastReport = "车机缺少 setPresentationToDimSwitch 接口";
                return false;
            }
            if (target == dim && navi == null) {
                lastReport = "车机未提供 NaviInteraction";
                return false;
            }
            switchTarget = target;
            setSwitchMethod = setSwitch;
            return true;
        } catch (ClassNotFoundException missing) {
            lastReport = "当前车机无 AdaptAPI DimInteraction";
            return false;
        } catch (Throwable failed) {
            Throwable cause = failed.getCause() != null ? failed.getCause() : failed;
            lastReport = "绑定失败：" + cause.getClass().getSimpleName();
            return false;
        }
    }

    private static int readAmapAppType(Class<?> entryClass) {
        try {
            return entryClass.getField("APP_TYPE_AMAP").getInt(null);
        } catch (Throwable ignored) {
            return APP_TYPE_AMAP_FALLBACK;
        }
    }

    static Method findSwitchMethod(Class<?> type) {
        if (type == null) return null;
        for (Method method : type.getMethods()) {
            if (!"setPresentationToDimSwitch".equals(method.getName())) continue;
            Class<?>[] params = method.getParameterTypes();
            if (params.length == 4
                    && params[0] == int.class
                    && params[1] == String.class
                    && params[2] == String.class
                    && params[3] == boolean.class) {
                return method;
            }
        }
        return null;
    }

    private void invokeSwitch(boolean on, boolean keepingOverNavi) {
        String pkg = context.getPackageName();
        try {
            setSwitchMethod.invoke(switchTarget, appTypeAmap, pkg, pkg, on);
            assertedByUs = on;
            if (on) lastAssertAt = SystemClock.elapsedRealtime();
            lastReport = !on
                    ? "已释放副屏通道"
                    : (keepingOverNavi
                        ? "导航中，已优先保持 UNI 占用副屏（以实车 QNX 优先级为准）"
                        : "已请求常开副屏通道（实车待观察是否透底）");
        } catch (Throwable failed) {
            Throwable cause = failed.getCause() != null ? failed.getCause() : failed;
            String msg = cause.getMessage();
            assertedByUs = false;
            lastReport = "副屏通道被拒绝：" + cause.getClass().getSimpleName()
                    + (msg != null && !msg.isEmpty() ? " (" + msg + ")" : "");
        }
    }
}
