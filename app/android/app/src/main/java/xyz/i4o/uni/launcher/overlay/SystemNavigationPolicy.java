package xyz.i4o.uni.launcher.overlay;

import android.content.Context;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.IBinder;
import android.provider.Settings;
import android.view.View;
import java.lang.reflect.Method;
import java.util.Objects;
import xyz.i4o.uni.launcher.GlobalDockService;
import xyz.i4o.uni.launcher.LauncherVisibility;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;
import xyz.i4o.uni.launcher.platform.HiddenApiCompat;

/**
 * Lifecycle-safe OEM navigation bar policy without persistent OS-wide mutations.
 *
 * <p>Never writes {@code immersive.*} rules to {@link Settings.Global} {@code policy_control}:
 * Android {@code PackageManagerService} kills an app with {@code SIGKILL} before uninstall
 * without running {@code Service.onDestroy()} or delivering {@code ACTION_PACKAGE_REMOVED}
 * to the removed package, so any {@code Settings.Global} rule would survive uninstall and leave
 * the OEM system bar permanently hidden. Hiding is enforced strictly through per-window flags
 * ({@link #IMMERSIVE_HIDE_NAVIGATION_FLAGS} + {@link #DISABLE_NAVIGATION_TRANSIENT_FLAGS}) and
 * {@code TYPE_NAVIGATION_BAR_PANEL} overlay layering, which {@code WindowManagerService}
 * automatically tears down on setting-off, process/service death, or uninstall.
 */
public final class SystemNavigationPolicy {
    private static final String SAVED="uniSystemNavSaved", APPLIED="uniSystemNavApplied", LEGACY_SAVED="savedPolicy";
    private static final String OWNED_RULE="immersive.full=*,-com.ecarx.parking,-com.android.packageinstaller";
    private static final String LEGACY_FULL_RULE="immersive.full=*,-com.ecarx.parking";
    private static final String LEGACY_STATUS_RULE="immersive.status=*,-com.ecarx.parking";
    private static final String LEGACY_NAV_RULE="immersive.navigation=*";

    public static final String PERMISSION_STATUS_BAR="android.permission.STATUS_BAR";
    public static final String PERMISSION_WRITE_SECURE_SETTINGS="android.permission.WRITE_SECURE_SETTINGS";
    /** Android 9 {@code StatusBarManager.DISABLE_HOME} / {@code View.STATUS_BAR_DISABLE_HOME} (@hide). */
    public static final int STATUS_BAR_DISABLE_HOME=0x00200000;
    /** Android 9 {@code StatusBarManager.DISABLE_BACK} / {@code View.STATUS_BAR_DISABLE_BACK} (@hide). */
    public static final int STATUS_BAR_DISABLE_BACK=0x00400000;
    /** Android 9 {@code StatusBarManager.DISABLE_RECENT} / {@code View.STATUS_BAR_DISABLE_RECENT} (@hide). */
    public static final int STATUS_BAR_DISABLE_RECENT=0x01000000;
    /** Exact bitmask checked by Android 9 {@code PhoneWindowManager.isNavBarEmpty(int)} to block transient OEM nav bar reveal. */
    public static final int DISABLE_NAVIGATION_TRANSIENT_FLAGS=
        STATUS_BAR_DISABLE_HOME|STATUS_BAR_DISABLE_BACK|STATUS_BAR_DISABLE_RECENT;
    /** Android 9 {@code View.NAVIGATION_BAR_TRANSIENT} (@hide) set in {@code getWindowSystemUiVisibility()} while transient nav bar shows. */
    public static final int NAVIGATION_BAR_TRANSIENT=0x08000000;
    /**
     * Full layout + sticky immersive flags so UNI windows occupy the full display stably and keep
     * {@code CarNavigationBar} and {@code StatusBar} policy-hidden without {@code Settings.Global.policy_control}.
     */
    public static final int IMMERSIVE_HIDE_NAVIGATION_FLAGS=
        View.SYSTEM_UI_FLAG_LAYOUT_STABLE
        |View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        |View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
        |View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
        |View.SYSTEM_UI_FLAG_FULLSCREEN
        |View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY;

    private static final Object STATUS_BAR_LOCK=new Object();
    private static IBinder statusBarDisableToken;
    private static Object statusBarServiceProxy;
    private static Method statusBarDisableMethod;
    private static int appliedStatusBarDisableFlags=0;

    private SystemNavigationPolicy(){}

    /** Complete OEM edge-reveal suppression requires platform signature {@code STATUS_BAR} permission. */
    static final int DISMISS_TRANSIENT_SYSTEM_UI_VISIBILITY =
            View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                    | View.SYSTEM_UI_FLAG_FULLSCREEN
                    | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
                    | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                    | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY;

    /** Immediately cancel any running BarController TRANSIENT_BAR_SHOWING (3000ms) on Android 9
     * without clearing HIDE_NAVIGATION/FULLSCREEN on the focused window and without writing any
     * persistent OS setting. Requires STATUS_BAR signature permission. */
    public static boolean dismissTransientNavigationBar(Context context){
        if(context==null||!statusBarGranted(context))return false;
        try{
            HiddenApiCompat.tryExempt();
            Class<?> global=Class.forName("android.view.WindowManagerGlobal");
            Object wm=global.getMethod("getWindowManagerService").invoke(null);
            if(wm==null)return false;
            wm.getClass().getMethod("statusBarVisibilityChanged",int.class)
                .invoke(wm,DISMISS_TRANSIENT_SYSTEM_UI_VISIBILITY);
            return true;
        }catch(Throwable e){
            UniLog.d(LogTags.SYS,"dismissTransientNavigationBar unavailable","error",e.getClass().getSimpleName());
            return false;
        }
    }

    public static boolean granted(Context c){return writeSecureSettingsGranted(c);}
    public static boolean statusBarGranted(Context c){return c!=null&&c.checkSelfPermission(PERMISSION_STATUS_BAR)==PackageManager.PERMISSION_GRANTED;}
    public static boolean writeSecureSettingsGranted(Context c){return c!=null&&c.checkSelfPermission(PERMISSION_WRITE_SECURE_SETTINGS)==PackageManager.PERMISSION_GRANTED;}

    /**
     * Pure helper: compute target {@code IStatusBarService.disable(int, IBinder, String)} bitmask
     * bound to our process-scoped Binder token ({@code linkToDeath} auto-restores on process death
     * or uninstall). Held only while {@code systemNavigationHidden} is enabled, {@code STATUS_BAR}
     * permission is granted, and UNI replacement navigation is currently active (either
     * {@code GlobalDockService} is live & unsuspended, or UNI's own host Activity is focused/visible).
     */
    public static int desiredStatusBarServiceDisableFlags(
            boolean systemNavigationHidden,
            boolean statusBarPermissionGranted,
            boolean replacementDockActive,
            boolean hostActive){
        if(!systemNavigationHidden||!statusBarPermissionGranted)return 0;
        if(!replacementDockActive&&!hostActive)return 0;
        return DISABLE_NAVIGATION_TRANSIENT_FLAGS;
    }

    /** Synchronize our Binder-token-scoped {@code IStatusBarService.disable} state with current lifecycle. */
    public static void syncStatusBarService(Context c,SharedPreferences p,boolean hostWindowFocused){
        if(c==null)return;
        boolean hidden=isEffectivelyHidden(c,p);
        boolean granted=statusBarGranted(c);
        boolean dockActive=GlobalDockService.isReplacementDockActive(c,p);
        boolean hostActive=LauncherVisibility.visible()&&hostWindowFocused;
        int want=desiredStatusBarServiceDisableFlags(hidden,granted,dockActive,hostActive);
        applyStatusBarServiceDisable(c,want);
    }

    /** Convenience overload reading current {@link LauncherVisibility#visible()} state. */
    public static void syncStatusBarService(Context c,SharedPreferences p){
        syncStatusBarService(c,p,LauncherVisibility.visible());
    }

    /** Explicitly clear our Binder-token-scoped {@code IStatusBarService.disable} record. */
    public static void releaseStatusBarService(Context c){
        if(c==null)return;
        applyStatusBarServiceDisable(c,0);
    }

    private static void applyStatusBarServiceDisable(Context c,int desiredFlags){
        synchronized(STATUS_BAR_LOCK){
            if(desiredFlags==appliedStatusBarDisableFlags)return;
            if(desiredFlags!=0&&!statusBarGranted(c))return;
            HiddenApiCompat.tryExempt();
            for(int attempt=0;attempt<2;attempt++){
                try{
                    if(statusBarDisableToken==null){
                        statusBarDisableToken=new android.os.Binder();
                    }
                    if(statusBarServiceProxy==null||statusBarDisableMethod==null){
                        IBinder raw=(IBinder)Class.forName("android.os.ServiceManager")
                            .getMethod("getService",String.class).invoke(null,"statusbar");
                        if(raw==null)return;
                        statusBarServiceProxy=Class.forName("com.android.internal.statusbar.IStatusBarService$Stub")
                            .getMethod("asInterface",IBinder.class).invoke(null,raw);
                        if(statusBarServiceProxy==null)return;
                        statusBarDisableMethod=statusBarServiceProxy.getClass()
                            .getMethod("disable",int.class,IBinder.class,String.class);
                    }
                    statusBarDisableMethod.invoke(statusBarServiceProxy,
                        desiredFlags,statusBarDisableToken,c.getPackageName());
                    appliedStatusBarDisableFlags=desiredFlags;
                    UniLog.i(LogTags.SYS,"同步 Binder 令牌导航禁用状态",
                        "flags",String.format("0x%08x",desiredFlags));
                    return;
                }catch(Throwable e){
                    statusBarServiceProxy=null;
                    statusBarDisableMethod=null;
                    if(attempt==1){
                        UniLog.w(LogTags.SYS,"StatusBarService disable 同步不可用",e,
                            "flags",String.format("0x%08x",desiredFlags));
                    }
                }
            }
        }
    }

    /**
     * Suppress OEM {@code PhoneWindowManager.requestTransientBars} for {@code CarNavigationBar}
     * when system navigation hiding is enabled, {@code STATUS_BAR} signature permission is granted,
     * and the focused UNI surface provides navigation/settings controls.
     */
    public static boolean shouldSuppressTransientNavigation(
            boolean systemNavigationHidden,boolean statusBarPermissionGranted,boolean navigationSurfaceAvailable){
        return systemNavigationHidden&&statusBarPermissionGranted&&navigationSurfaceAvailable;
    }

    /** Compute target {@link View#setSystemUiVisibility(int)} flags for UNI host and focusable dock panel windows. */
    public static int desiredWindowSystemUiVisibility(boolean hideWindowNavigation,boolean suppressTransientNavigation){
        if(!hideWindowNavigation)return 0;
        int flags=IMMERSIVE_HIDE_NAVIGATION_FLAGS;
        if(suppressTransientNavigation)flags|=DISABLE_NAVIGATION_TRANSIENT_FLAGS;
        return flags;
    }

    /**
     * Detect whether OEM {@code CarNavigationBar} is currently intruding over a window that expects
     * hidden navigation (e.g. carryover transient bar from a 3rd-party app or IME {@code mForcingShowNavBar}
     * clearing {@link View#SYSTEM_UI_FLAG_HIDE_NAVIGATION}). A {@code 0} visibility value means WMS
     * has not dispatched initial attach state yet and is not treated as intrusion.
     */
    public static boolean isSystemNavigationIntruding(int windowSystemUiVisibility,boolean expectHidden){
        if(!expectHidden||windowSystemUiVisibility==0)return false;
        return (windowSystemUiVisibility&NAVIGATION_BAR_TRANSIENT)!=0
            ||(windowSystemUiVisibility&View.SYSTEM_UI_FLAG_HIDE_NAVIGATION)==0;
    }

    /** Returns true when an external {@code policy_control} rule hides the navigation bar for {@code packageName}. */
    public static boolean isHiddenByPolicy(String policy,String packageName){
        if(policy==null||policy.isEmpty())return false;
        for(String part:policy.split(":")){
            if(part.isEmpty())continue;
            String value=null;
            if(part.startsWith("immersive.full="))value=part.substring("immersive.full=".length());
            else if(part.startsWith("immersive.navigation="))value=part.substring("immersive.navigation=".length());
            if(value==null||value.isEmpty())continue;
            boolean matchesAll=false,excluded=false,explicitInclude=false;
            for(String rawToken:value.split(",")){
                String token=rawToken.trim();
                if("*".equals(token))matchesAll=true;
                else if(packageName!=null&&token.equals("-"+packageName))excluded=true;
                else if(packageName!=null&&token.equals(packageName))explicitInclude=true;
            }
            if((matchesAll&&!excluded)||explicitInclude)return true;
        }
        return false;
    }

    interface PolicyStore {
        boolean canWriteSecureSettings();
        String readPolicyControl();
        boolean writePolicyControl(String value);
    }

    private static PolicyStore systemPolicyStore(final Context c){
        return new PolicyStore(){
            @Override public boolean canWriteSecureSettings(){return writeSecureSettingsGranted(c);}
            @Override public String readPolicyControl(){
                return Settings.Global.getString(c.getContentResolver(),"policy_control");
            }
            @Override public boolean writePolicyControl(String value){
                return Settings.Global.putString(c.getContentResolver(),"policy_control",value);
            }
        };
    }

    /** True when either our preference or an active system {@code policy_control} hides the OEM nav bar. */
    public static boolean isEffectivelyHidden(Context c,SharedPreferences p){
        if(p!=null&&p.getBoolean("systemNavigationHidden",false))return true;
        if(c==null)return false;
        try{
            String current=Settings.Global.getString(c.getContentResolver(),"policy_control");
            return isHiddenByPolicy(current,c.getPackageName());
        }catch(RuntimeException ignored){return false;}
    }

    /**
     * Pure helper: removes any UNI-owned legacy {@code policy_control} rules and restores a backed-up
     * pre-UNI value when appropriate, while preserving unrelated third-party rules (including a
     * pre-existing third-party {@code immersive.navigation=*} stored in {@code SAVED}).
     */
    public static String stripOwnedPolicyRules(String current,String saved,String applied,String legacySavedPolicy){
        if(saved!=null&&applied!=null&&Objects.equals(current,applied)){
            if("<unset>".equals(saved))return null;
            if(legacySavedPolicy!=null&&LEGACY_NAV_RULE.equals(saved)){
                return "<unset>".equals(legacySavedPolicy)?null:removeOwnedSegments(legacySavedPolicy,false);
            }
            return removeOwnedSegments(saved,false);
        }
        if(legacySavedPolicy!=null&&LEGACY_NAV_RULE.equals(current)){
            return "<unset>".equals(legacySavedPolicy)?null:removeOwnedSegments(legacySavedPolicy,false);
        }
        return removeOwnedSegments(current,legacySavedPolicy!=null);
    }

    private static boolean isOwnedSegment(String part,boolean includeLegacyNavRule){
        return OWNED_RULE.equals(part)
            ||LEGACY_FULL_RULE.equals(part)
            ||LEGACY_STATUS_RULE.equals(part)
            ||(includeLegacyNavRule&&LEGACY_NAV_RULE.equals(part));
    }

    private static String removeOwnedSegments(String value,boolean includeLegacyNavRule){
        if(value==null||value.isEmpty())return null;
        StringBuilder result=new StringBuilder();
        for(String part:value.split(":")){
            if(part.isEmpty()||isOwnedSegment(part,includeLegacyNavRule))continue;
            if(result.length()>0)result.append(':');
            result.append(part);
        }
        return result.length()==0?null:result.toString();
    }

    /**
     * Remove any legacy UNI-written {@code Settings.Global.policy_control} so OS state never outlives
     * uninstall. Bookkeeping keys are deleted only after {@code Settings.Global.putString} succeeds
     * (or no policy write is required), preserving backup state for later retries on failure.
     */
    public static boolean clearOwnedPolicy(Context c,SharedPreferences p){
        if(c==null)return false;
        return clearOwnedPolicy(systemPolicyStore(c),p);
    }

    static boolean clearOwnedPolicy(PolicyStore store,SharedPreferences p){
        if(store==null||!store.canWriteSecureSettings()){
            return false;
        }
        boolean hasPrefsKeys=p!=null&&(p.contains(SAVED)||p.contains(APPLIED)||p.contains(LEGACY_SAVED));
        try{
            String current=store.readPolicyControl();
            String desired=stripOwnedPolicyRules(current,
                p!=null?p.getString(SAVED,null):null,
                p!=null?p.getString(APPLIED,null):null,
                p!=null?p.getString(LEGACY_SAVED,null):null);
            if(!Objects.equals(current,desired)){
                if(!store.writePolicyControl(desired)){
                    UniLog.fail(LogTags.SYS,"sys/nav-policy-cleanup","reason","policy-write-rejected");
                    return false;
                }
                UniLog.i(LogTags.SYS,"已清理遗留全局 policy_control，避免卸载后残留","restored",desired);
            }
            if(hasPrefsKeys){
                if(!p.edit().remove(SAVED).remove(APPLIED).remove(LEGACY_SAVED).commit()){
                    UniLog.fail(LogTags.SYS,"sys/nav-policy-cleanup","reason","prefs-not-saved");
                    return false;
                }
            }
            return true;
        }catch(RuntimeException e){
            UniLog.w(LogTags.SYS,"清理遗留全局 policy_control 失败",e);
            return false;
        }
    }

    private static String mergePolicy(String current){
        StringBuilder result=new StringBuilder();
        if(current!=null){
            for(String part:current.split(":")){
                if(part.isEmpty()||part.startsWith("immersive."))continue;
                if(result.length()>0)result.append(':');
                result.append(part);
            }
        }
        if(result.length()>0)result.append(':');
        return result.append(OWNED_RULE).toString();
    }

    public static boolean setHidden(Context c,SharedPreferences p,boolean hidden){
        if(!granted(c)){
            releaseStatusBarService(c);
            UniLog.w(LogTags.SYS,"未授予 WRITE_SECURE_SETTINGS，无法管理原有导航栏","hidden",hidden);
            UniLog.skip(LogTags.SYS,"sys/nav-policy","hidden",hidden,"reason","permission");
            return false;
        }
        return setHidden(c!=null?systemPolicyStore(c):null,true,()->syncStatusBarService(c,p),p,hidden);
    }

    static boolean setHidden(PolicyStore store,boolean writeAllowed,Runnable syncStatusBar,SharedPreferences p,boolean hidden){
        if(p==null)return false;
        if(store==null||!writeAllowed||!store.canWriteSecureSettings()){
            UniLog.skip(LogTags.SYS,"sys/nav-policy","hidden",hidden,"reason","permission");
            return false;
        }
        try{
            String current=store.readPolicyControl();
            if(hidden){
                if(p.contains(APPLIED)&&p.getBoolean("systemNavigationHidden",false)
                    &&Objects.equals(current,p.getString(APPLIED,""))){
                    if(syncStatusBar!=null)syncStatusBar.run();
                    UniLog.d(LogTags.SYS,"sys/nav-policy 已是目标状态，跳过写入","hidden",true);
                    return true;
                }
                UniLog.enter(LogTags.SYS,"sys/nav-policy","hidden",true);
                String cleaned=removeOwnedSegments(current,false);
                String previous=cleaned==null?"<unset>":cleaned;
                if(p.contains(SAVED)&&Objects.equals(current,p.getString(APPLIED,""))){
                    previous=p.getString(SAVED,previous);
                }else if(p.contains(LEGACY_SAVED)&&LEGACY_NAV_RULE.equals(current)){
                    previous=p.getString(LEGACY_SAVED,previous);
                }
                String desired=mergePolicy(current);
                if(!store.writePolicyControl(desired)){
                    UniLog.fail(LogTags.SYS,"sys/nav-policy","hidden",true,"reason","policy-write-rejected");
                    return false;
                }
                boolean saved=p.edit()
                    .putString(SAVED,previous)
                    .putString(APPLIED,desired)
                    .putBoolean("systemNavigationHidden",true)
                    .remove(LEGACY_SAVED)
                    .putBoolean("hideNavigation",false)
                    .putBoolean("globalNavigation",false)
                    .commit();
                if(syncStatusBar!=null)syncStatusBar.run();
                if(saved)UniLog.done(LogTags.SYS,"sys/nav-policy","hidden",true,"previous",previous);
                else UniLog.fail(LogTags.SYS,"sys/nav-policy","hidden",true,"reason","prefs-not-saved");
                return saved;
            }
            UniLog.enter(LogTags.SYS,"sys/nav-policy","hidden",false);
            boolean restored=clearOwnedPolicy(store,p);
            if(!restored){
                UniLog.fail(LogTags.SYS,"sys/nav-policy","hidden",false,"reason","policy-write-rejected");
                return false;
            }
            boolean saved=p.edit()
                .putBoolean("systemNavigationHidden",false)
                .putBoolean("hideNavigation",false)
                .putBoolean("globalNavigation",false)
                .commit();
            if(syncStatusBar!=null)syncStatusBar.run();
            if(saved)UniLog.done(LogTags.SYS,"sys/nav-policy","hidden",false);
            else UniLog.fail(LogTags.SYS,"sys/nav-policy","hidden",false,"reason","prefs-not-saved");
            return saved;
        }catch(RuntimeException e){
            UniLog.w(LogTags.SYS,"Unable to change system navigation policy",e,"hidden",hidden);
            UniLog.fail(LogTags.SYS,"sys/nav-policy","hidden",hidden,"error",e.getClass().getSimpleName());
            return false;
        }
    }
}
