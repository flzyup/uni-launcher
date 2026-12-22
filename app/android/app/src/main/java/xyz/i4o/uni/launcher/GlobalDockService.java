package xyz.i4o.uni.launcher;

import android.app.*;
import android.content.*;
import android.graphics.PixelFormat;
import android.net.Uri;
import android.os.*;
import android.provider.Settings;
import android.util.DisplayMetrics;
import android.view.*;
import org.json.JSONArray;
import org.json.JSONObject;
import io.flutter.embedding.android.FlutterTextureView;
import io.flutter.embedding.android.FlutterView;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.*;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;
import xyz.i4o.uni.launcher.overlay.SystemNavigationPolicy;
import xyz.i4o.uni.launcher.overlay.OverscanPolicy;
import xyz.i4o.uni.launcher.overlay.WorkspacePolicy;
import xyz.i4o.uni.launcher.overlay.NavigationInsets;
import xyz.i4o.uni.launcher.overlay.RecentTasksRepository;
import xyz.i4o.uni.launcher.overlay.ImmersiveWindowMonitor;
import xyz.i4o.uni.launcher.overlay.ImmersiveWindowState;
import xyz.i4o.uni.launcher.overlay.ImmersiveEdgeGesture;

/** A small, touch-bounded global window; expanded only while a dock panel is open.
 * One persistent dock engine, one short-lived panel engine, one native runtime.
 * A separate panel window never changes the dock surface. No Accessibility service required.
 */
public final class GlobalDockService extends Service {
    private static final String STOP="xyz.i4o.uni.launcher.STOP_DOCK", RESTORE="xyz.i4o.uni.launcher.RESTORE_NAV";
    private static GlobalDockService active;
    public static GlobalDockService getActive(){return active;}
    /**
     * True only while the UNI Global Dock window is live and actively providing replacement
     * navigation (not disabled and not suspended for OEM external Home or camera). Zero-IPC check.
     */
    public static boolean isReplacementDockActive(Context c,SharedPreferences p){
        if(p==null||!p.getBoolean("globalDockEnabled",false))return false;
        GlobalDockService s=active;
        return s!=null&&s.dockWindow!=null&&!s.cameraSuspended&&!s.externalHomeSuspended&&!s.screenSaverSuspended;
    }
    /** 按键点击音总开关，与主窗口同一份 pref。
     *
     * <p>底栏与面板是两个独立窗口，各有自己的 {@code FlutterView}，得各设一次；
     * {@code View.setSoundEffectsEnabled} 会经 ViewGroup 递归下发，窗口内的控件
     * 全部跟着走。 */
    static void applyUiSound(boolean enabled){
        GlobalDockService s=active;
        if(s==null)return;
        if(s.dockWindow!=null)s.dockWindow.view.setSoundEffectsEnabled(enabled);
        if(s.panelWindow!=null)s.panelWindow.view.setSoundEffectsEnabled(enabled);
    }
    private LauncherRuntime runtime;
    private WindowManager windows;
    private WorkspacePolicy workspace;
    private OverlayWindow dockWindow, panelWindow;
    private TopBarBridge topBarBridge;
    private xyz.i4o.uni.launcher.overlay.TransitionFocusGuard shieldGuard;
    private static final long LAUNCH_SHIELD_MAX_MS=2600L;
    private static final long LAUNCH_DISARM_AFTER_COVER_MS=60L;
    private static final long HOME_EXIT_COVER_MS=3500L;
    private static final long DOCK_SHOW_ANIM_MS=200L;
    private static final long DOCK_HIDE_ANIM_MS=180L;
    private String pendingLaunchPackage="";
    private boolean oemNavBarVisible, homeExitCoverActive, immersiveSwipeCoverActive;
    private int oemNavBarTop=-1;
    private final Runnable delayedLaunchDisarm=this::disarmTransitionShieldNow;
    private final Runnable clearHomeExitCover=this::clearHomeExitCoverNow;
    private final Runnable clearImmersiveSwipeCover=this::clearImmersiveSwipeCoverNow;
    private final Runnable dismissTransientAgain=()->SystemNavigationPolicy.dismissTransientNavigationBar(this);
    private final Runnable dismissTransientFast=()->SystemNavigationPolicy.dismissTransientNavigationBar(this);

    private xyz.i4o.uni.launcher.overlay.TransitionFocusGuard ensureShieldGuard(){
        if(shieldGuard==null&&windows!=null){
            shieldGuard=new xyz.i4o.uni.launcher.overlay.TransitionFocusGuard(
                this,windows,main,"UNI Transition Guard",
                this::onTransitionGuardBeforeDisarm);
        }
        return shieldGuard;
    }
    private void onTransitionGuardBeforeDisarm(){
        pendingLaunchPackage="";
        xyz.i4o.uni.launcher.integration.NavigationChrome.refreshActiveHost();
    }

    public static boolean isTransitionShieldArmed(){
        GlobalDockService s=active;
        return s!=null&&s.shieldGuard!=null&&s.shieldGuard.isArmed();
    }
    /** Wait briefly off the main thread until the pre-attached Transition Guard holds WMS focus. */
    public static boolean awaitTransitionShieldFocus(long timeoutMs){
        GlobalDockService s=active;
        if(s==null||s.shieldGuard==null||s.cameraSuspended||s.externalHomeSuspended||!s.panel.isEmpty()){
            return false;
        }
        return s.shieldGuard.awaitFocus(timeoutMs);
    }
    public static boolean isSuspendedForCameraOrExternalHome(){
        GlobalDockService s=active;
        return s!=null&&(s.cameraSuspended||s.externalHomeSuspended);
    }
    public static boolean shouldUseTransitionShield(Context context){
        GlobalDockService s=active;
        if(s!=null){
            if(s.cameraSuspended||s.externalHomeSuspended)return false;
            if(s.runtime!=null){
                SharedPreferences p=s.runtime.prefs();
                boolean sysHidden=SystemNavigationPolicy.isEffectivelyHidden(s,p);
                return p.getBoolean("hideNavigation",false)||sysHidden;
            }
        }
        if(context==null)return false;
        SharedPreferences p=context.getSharedPreferences("launcher",0);
        return p.getBoolean("hideNavigation",false)||SystemNavigationPolicy.isEffectivelyHidden(context,p);
    }
    public static int desiredTransitionGuardVisibility(Context context){
        GlobalDockService s=active;
        Context host=s!=null?s:context;
        SharedPreferences p=s!=null&&s.runtime!=null
            ?s.runtime.prefs()
            :host.getSharedPreferences("launcher",0);
        boolean sysHidden=SystemNavigationPolicy.isEffectivelyHidden(host,p);
        boolean statusGranted=s!=null?s.statusBarGranted():SystemNavigationPolicy.statusBarGranted(host);
        boolean suppress=SystemNavigationPolicy.shouldSuppressTransientNavigation(
            sysHidden,statusGranted,isReplacementDockActive(host,p));
        return SystemNavigationPolicy.desiredWindowSystemUiVisibility(true,suppress);
    }
    public static void armTransitionShield(long durationMs){
        GlobalDockService s=active;
        if(s==null)return;
        if(Looper.getMainLooper().isCurrentThread()){
            s.armTransitionShieldNow(durationMs);
        }else{
            s.main.post(()->{if(active==s)s.armTransitionShieldNow(durationMs);});
        }
    }
    public static void armLaunchTransitionShield(String pkgOrComponent){
        GlobalDockService s=active;
        if(s==null)return;
        String pkg=extractPackageName(pkgOrComponent);
        if(Looper.getMainLooper().isCurrentThread()){
            s.armLaunchTransitionShieldNow(pkg);
        }else{
            s.main.post(()->{if(active==s)s.armLaunchTransitionShieldNow(pkg);});
        }
    }
    public static void disarmTransitionShield(){
        GlobalDockService s=active;
        if(s==null)return;
        if(Looper.getMainLooper().isCurrentThread()){
            s.disarmTransitionShieldNow();
        }else{
            s.main.post(()->{if(active==s)s.disarmTransitionShieldNow();});
        }
    }
    private static String extractPackageName(String raw){
        if(raw==null)return "";
        String value=raw.trim();
        int slash=value.indexOf('/');
        if(slash>0)value=value.substring(0,slash);
        return value.indexOf('.')>0?value:"";
    }
    private void syncTransitionShield(){
        if(windows==null||runtime==null)return;
        xyz.i4o.uni.launcher.overlay.TransitionFocusGuard guard=ensureShieldGuard();
        if(guard==null)return;
        boolean enabled=shouldUseTransitionShield(this);
        guard.sync(enabled,enabled?desiredTransitionGuardVisibility(this):0);
    }
    private void armTransitionShieldNow(long durationMs){
        if(windows==null||runtime==null||cameraSuspended||externalHomeSuspended||!panel.isEmpty())return;
        if(!shouldUseTransitionShield(this)){
            if(shieldGuard!=null)shieldGuard.detach();
            return;
        }
        main.removeCallbacks(delayedLaunchDisarm);
        xyz.i4o.uni.launcher.overlay.TransitionFocusGuard guard=ensureShieldGuard();
        if(guard!=null)guard.arm(durationMs,desiredTransitionGuardVisibility(this));
    }
    private void armLaunchTransitionShieldNow(String pkg){
        if(windows==null||runtime==null||cameraSuspended||externalHomeSuspended)return;
        if(!shouldUseTransitionShield(this)){
            if(shieldGuard!=null)shieldGuard.detach();
            return;
        }
        main.removeCallbacks(delayedLaunchDisarm);
        clearHomeExitCoverNow();
        pendingLaunchPackage=pkg==null?"":pkg;
        xyz.i4o.uni.launcher.overlay.TransitionFocusGuard guard=ensureShieldGuard();
        if(guard!=null)guard.arm(LAUNCH_SHIELD_MAX_MS,desiredTransitionGuardVisibility(this));
        if(immersiveMonitor!=null&&!pendingLaunchPackage.isEmpty()){
            immersiveMonitor.watchLaunch(pendingLaunchPackage,LAUNCH_SHIELD_MAX_MS);
        }
        // Paint the dock wallpaper before the desktop disappears, otherwise the
        // transparent strip shows a black gap until the next host-visibility publish.
        publish();
    }
    private void disarmTransitionShieldNow(){
        main.removeCallbacks(delayedLaunchDisarm);
        pendingLaunchPackage="";
        if(shieldGuard!=null)shieldGuard.disarm();
    }
    private void preserveShieldForHomeExit(){
        SystemNavigationPolicy.dismissTransientNavigationBar(this);
        main.removeCallbacks(dismissTransientAgain);
        main.postDelayed(dismissTransientAgain,90L);
        boolean shieldWasActive=xyz.i4o.uni.launcher.overlay.HomeExitCoverPolicy.shouldArmHomeExitCover(
            homeExitCoverActive,oemNavBarVisible,immersiveSwipeCoverActive,transientDockVisible(),
            topBarBridge!=null&&topBarBridge.isVisible(),
            !externalForegroundPkg.isEmpty(),immersive,LauncherVisibility.visible());
        immersiveSwipeCoverActive=false;
        main.removeCallbacks(clearImmersiveSwipeCover);
        if(!shieldWasActive||cameraSuspended||externalHomeSuspended)return;
        boolean wasActive=homeExitCoverActive;
        homeExitCoverActive=true;
        main.removeCallbacks(clearHomeExitCover);
        main.postDelayed(clearHomeExitCover,HOME_EXIT_COVER_MS);
        if(immersiveMonitor!=null){
            immersiveMonitor.watchNavBarHide(HOME_EXIT_COVER_MS,this::clearHomeExitCoverNow);
        }
        // Make the dock opaque in the same frame the cover is armed (CarNavigationBar sits below it).
        if(!wasActive)publish();
    }
    private void clearHomeExitCoverNow(){
        main.removeCallbacks(clearHomeExitCover);
        if(immersiveMonitor!=null)immersiveMonitor.cancelNavBarHideWatch();
        if(!homeExitCoverActive)return;
        homeExitCoverActive=false;
        update();
    }
    private void clearImmersiveSwipeCoverNow(){
        main.removeCallbacks(clearImmersiveSwipeCover);
        if(!immersiveSwipeCoverActive&&!oemNavBarVisible)return;
        immersiveSwipeCoverActive=false;
        if(immersive)oemNavBarVisible=false;
        update();
    }
    private RecentTasksRepository recentTasks;
    private JSONArray recentTaskItems=new JSONArray();
    private boolean recentTasksReady, hostRecents;
    private int recentTasksRevision;
    private boolean visible, cameraSuspended, externalHomeSuspended, screenSaverSuspended, nativeInsets;

    /** Temporarily hides the global dock overlay while UNI Launcher shows its fullscreen screensaver. */
    public static void setScreenSaverSuspended(boolean suspended){
        GlobalDockService s=active;
        if(s==null)return;
        Runnable task=()->{
            if(active!=s||s.screenSaverSuspended==suspended)return;
            s.screenSaverSuspended=suspended;
            if(suspended)s.dismissPanel();
            s.update();
        };
        if(Looper.getMainLooper().isCurrentThread())task.run();
        else s.main.post(task);
    }
    private ImmersiveWindowMonitor immersiveMonitor;
    private ImmersiveEdgeGesture immersiveEdge;
    private boolean immersive, dockTouching;
    private String immersivePackage="";
    /** Last external package reported by the window monitor ("" while UNI itself is in front). */
    private String externalForegroundPkg="";
    private long transientUntil;
    /** Exceeds Android 9 BarController's 3000ms transient timeout so the dock covers OEM bar hide animation. */
    private static final long TRANSIENT_BAR_MS=3250;
    private final Runnable hideTransientDock=new Runnable(){public void run(){
        if(immersive&&(!panel.isEmpty()||dockTouching))main.postDelayed(this,TRANSIENT_BAR_MS);
        else update();
    }};
    private boolean transientDockVisible(){return immersive&&(dockTouching||!panel.isEmpty()||SystemClock.elapsedRealtime()<transientUntil);}
    private void revealImmersiveDock(){
        if(!immersive)return;
        SystemNavigationPolicy.dismissTransientNavigationBar(this);
        main.removeCallbacks(dismissTransientFast);
        main.postDelayed(dismissTransientFast,40L);
        main.removeCallbacks(dismissTransientAgain);
        main.postDelayed(dismissTransientAgain,120L);
        immersiveSwipeCoverActive=true;
        main.removeCallbacks(clearImmersiveSwipeCover);
        main.postDelayed(clearImmersiveSwipeCover,HOME_EXIT_COVER_MS);
        if(immersiveMonitor!=null){
            immersiveMonitor.watchNavBarHide(HOME_EXIT_COVER_MS,this::clearImmersiveSwipeCoverNow);
        }
        transientUntil=SystemClock.elapsedRealtime()+TRANSIENT_BAR_MS;
        main.removeCallbacks(hideTransientDock);main.postDelayed(hideTransientDock,TRANSIENT_BAR_MS);
        update();
    }
    private void extendImmersiveDockTimer(){
        if(!immersive)return;
        transientUntil=SystemClock.elapsedRealtime()+TRANSIENT_BAR_MS;
        main.removeCallbacks(hideTransientDock);main.postDelayed(hideTransientDock,TRANSIENT_BAR_MS);
        update();
    }
    private void immersiveDockTouch(MotionEvent event){
        if(!immersive)return;
        int action=event.getActionMasked();
        if(action==MotionEvent.ACTION_DOWN){dockTouching=true;main.removeCallbacks(hideTransientDock);}
        else if(action==MotionEvent.ACTION_UP||action==MotionEvent.ACTION_CANCEL){dockTouching=false;extendImmersiveDockTimer();}
    }
    private void applyImmersiveState(String pkg,ImmersiveWindowState state){
        if(state==null)state=ImmersiveWindowState.normal();
        if(pkg==null)pkg="";
        externalForegroundPkg=pkg;
        boolean hidden=state.immersive;
        boolean nextNavVisible=!LauncherVisibility.visible()&&state.navBarVisible;
        int nextNavTop=state.navBarTop>=0?state.navBarTop:oemNavBarTop;
        boolean immersiveChanged=immersive!=hidden||(hidden&&!pkg.equals(immersivePackage));
        boolean navChanged=oemNavBarVisible!=nextNavVisible||oemNavBarTop!=nextNavTop;
        oemNavBarVisible=nextNavVisible;
        oemNavBarTop=nextNavTop;
        if(immersiveChanged){
            immersive=hidden;immersivePackage=hidden?pkg:"";transientUntil=0;dockTouching=false;
            immersiveSwipeCoverActive=false;
            main.removeCallbacks(clearImmersiveSwipeCover);
            main.removeCallbacks(hideTransientDock);
            if(workspace!=null)workspace.setImmersivePackage(immersivePackage);
            UniLog.i(LogTags.DOCK,"应用沉浸式状态变化","package",pkg,"immersive",hidden,"oemNavBarVisible",nextNavVisible);
        }
        if(immersive&&nextNavVisible){
            if(!transientDockVisible())revealImmersiveDock();
            else SystemNavigationPolicy.dismissTransientNavigationBar(this);
        }
        if(!pendingLaunchPackage.isEmpty()&&shieldGuard!=null&&shieldGuard.isArmed()){
            boolean pkgMatches=pkg.equals(pendingLaunchPackage);
            if(pkgMatches&&state.known&&state.appReady&&!state.splashActive){
                pendingLaunchPackage="";
                if(hidden){
                    disarmTransitionShieldNow();
                }else{
                    update();
                    main.removeCallbacks(delayedLaunchDisarm);
                    main.postDelayed(delayedLaunchDisarm,LAUNCH_DISARM_AFTER_COVER_MS);
                }
            }
        }
        if(immersiveChanged||navChanged){
            update();
            if(immersiveChanged)MainActivity.requestPublish();
        }
        if(!hidden&&state.appReady&&!state.splashActive&&workspace!=null){
            workspace.poke();
        }
    }
    private int physicalDockTop(){
        if(!immersive)return WorkspacePolicy.dockTop(this,runtime.prefs());
        DisplayMetrics real=new DisplayMetrics();windows.getDefaultDisplay().getRealMetrics(real);
        return real.heightPixels-WorkspacePolicy.dockHeight(this,runtime.prefs());
    }
    private String panel="";
    private int panelRevision;
    private byte[] panelBackdrop;
    private boolean panelReady;
    private Boolean statusBarGrantedCache;
    private Boolean lastReplacementActive;

    private boolean statusBarGranted(){
        if(statusBarGrantedCache==null)statusBarGrantedCache=SystemNavigationPolicy.statusBarGranted(this);
        return statusBarGrantedCache;
    }
    private void syncHostNavigationChrome(){
        boolean nowActive=dockWindow!=null&&!cameraSuspended&&!externalHomeSuspended
            &&runtime!=null&&runtime.prefs().getBoolean("globalDockEnabled",false);
        if(panelWindow!=null)panelWindow.syncSystemUiVisibility();
        syncTransitionShield();
        if(runtime!=null)SystemNavigationPolicy.syncStatusBarService(this,runtime.prefs());
        if(lastReplacementActive==null||lastReplacementActive!=nowActive){
            lastReplacementActive=nowActive;
            xyz.i4o.uni.launcher.integration.NavigationChrome.refreshActiveHost();
        }
    }

    public static void suspendDockForExternalHome(){
        GlobalDockService s=active;
        if(s!=null){
            s.pendingLaunchPackage="";
            s.homeExitCoverActive=false;
            s.immersiveSwipeCoverActive=false;
            s.main.removeCallbacks(s.clearHomeExitCover);
            s.main.removeCallbacks(s.clearImmersiveSwipeCover);
            s.main.removeCallbacks(s.dismissTransientFast);
            s.main.removeCallbacks(s.dismissTransientAgain);
            if(s.immersiveMonitor!=null)s.immersiveMonitor.cancelNavBarHideWatch();
            s.oemNavBarVisible=false;
            s.disarmTransitionShieldNow();
            s.dismissPanel();
            s.screenSaverSuspended=false;
            s.externalHomeSuspended=true;
            s.visible=false;
            if(s.topBarBridge!=null){
                s.topBarBridge.update(false,0,0);
            }
            if(s.dockWindow!=null){
                s.dockWindow.updateVisibility(false,false);
            }
            s.syncHostNavigationChrome();
        }
    }
    public static void resumeDockForExternalHome(){
        GlobalDockService s=active;
        if(s!=null){
            // System BACK from AVM resumes MainActivity without a show-home
            // command. Restore the overlay before publishing the home viewport,
            // otherwise home draws a second inline dock above the reserved strip.
            s.cameraSuspended=false;
            s.pendingLaunchPackage="";
            s.preserveShieldForHomeExit();
            s.oemNavBarVisible=false;
            if(s.immersiveMonitor!=null){
                s.immersiveMonitor.clearLaunchWatch();
                s.immersiveMonitor.setForeground(s.getPackageName());
            }
            s.externalHomeSuspended=false;
            s.update();
        }
    }
    public static void refreshLayout(){
        GlobalDockService s=active;
        if(s==null)return;
        s.main.post(()->{
            if(active!=s)return;
            s.update();
            if(s.workspace!=null)s.workspace.poke();
        });
    }
    public static void onHostVisibilityChanged(){
        GlobalDockService s=active;
        if(s!=null){
            if(s.runtime!=null)SystemNavigationPolicy.syncStatusBarService(s,s.runtime.prefs());
            s.main.post(()->{
                if(active!=s)return;
                if(LauncherVisibility.visible()){
                    s.pendingLaunchPackage="";
                    s.preserveShieldForHomeExit();
                    s.oemNavBarVisible=false;
                    if(s.immersiveMonitor!=null){
                        s.immersiveMonitor.clearLaunchWatch();
                        s.immersiveMonitor.setForeground(s.getPackageName());
                    }
                    s.update();
                }else{
                    s.screenSaverSuspended=false;
                    s.clearHomeExitCoverNow();
                    if(s.immersiveMonitor!=null){
                        String top=s.topTaskPackage();
                        s.immersiveMonitor.setForeground(top);
                        s.immersiveMonitor.poke();
                    }
                    if(s.workspace!=null)s.workspace.poke();
                    s.update();
                }
            });
        }
    }
    private final BroadcastReceiver closeDialogsReceiver=new BroadcastReceiver(){
        @Override public void onReceive(Context context,Intent intent){
            if(intent==null||!Intent.ACTION_CLOSE_SYSTEM_DIALOGS.equals(intent.getAction()))return;
            String reason=intent.getStringExtra("reason");
            if("homekey".equals(reason)||"recentapps".equals(reason)){
                dismissPanel();
                if("homekey".equals(reason)){
                    SharedPreferences prefs=context.getSharedPreferences("launcher",Context.MODE_PRIVATE);
                    String target=prefs.getString("homeKeyTarget",context.getPackageName());
                    boolean isUni="uni".equals(target)||context.getPackageName().equals(target);
                    if(!isUni){
                        suspendDockForExternalHome();
                    }else{
                        preserveShieldForHomeExit();
                        armTransitionShieldNow(650L);
                    }
                }
            }
        }
    };
    private static final long PANEL_DESTROY_DELAY_MS=220;
    private static final JSONArray NO_RECENTS=new JSONArray();
    private static final java.util.regex.Pattern SIGNATURE_TIMESTAMPS=
        java.util.regex.Pattern.compile("\"([A-Za-z]*AtMs|[A-Za-z]*AtElapsedMs|sourceTimestampNanos|ageMs)\":-?\\d+");
    private final Runnable destroyIdlePanel=()->{
        if(!panel.isEmpty()||panelWindow==null)return;
        OverlayWindow old=panelWindow;panelWindow=null;panelReady=false;
        old.close();
    };
    private final Handler main=new Handler(Looper.getMainLooper());

    public static void ensureStarted(Context c){
        SharedPreferences p=c.getSharedPreferences("launcher",0);
        if(!p.getBoolean("globalDockEnabled",false))return;
        // 缺悬浮窗权限时静默返回是预期行为，但要留痕：否则只看到「底栏没起来」，无从判断是授权掉了还是启动失败。
        if(!Settings.canDrawOverlays(c)){UniLog.w(LogTags.DOCK,"缺少悬浮窗权限，全局底栏无法启动","tag","UniDock");return;}
        try{Intent i=new Intent(c,GlobalDockService.class);if(Build.VERSION.SDK_INT>=26)c.startForegroundService(i);else c.startService(i);}
        catch(RuntimeException e){UniLog.w(LogTags.DOCK,"Unable to start global dock",e,"tag","UniDock");}
    }
    /**
     * 引擎探测（是否在渲染 / 活着几个引擎）要进 Flutter 引擎取状态，实测一次
     * 20~110ms —— 它在主窗口每次发包时都会被读，纯属让发布替渲染付费。
     * 主窗口那条路径（allowed 非 null）按 2 秒记一次；dock 自己的窗口仍现查，
     * 因为它靠 rendering 决定自己的呈现。
     */
    private static long probeAt;private static boolean probeRendering;private static int probeLive;

    private static void probe(GlobalDockService s,boolean memoize){
        long now=android.os.SystemClock.elapsedRealtime();
        if(!memoize||now-probeAt>=2000){
            probeRendering=s!=null&&s.dockWindow!=null&&s.dockWindow.engine.getRenderer().isDisplayingFlutterUi();
            probeLive=LauncherEngines.liveCount();
            probeAt=now;
        }
    }

    public static JSONObject snapshot(Context c){return snapshot(c,null);}

    /**
     * @param allowed 调用方缓存好的悬浮窗权限结果，null 表示现查。
     *                {@link Settings#canDrawOverlays} 走 AppOps → system_server，
     *                实测一次几十毫秒，而它只有用户在系统设置里授权才会变。
     */
    public static JSONObject snapshot(Context c,Boolean allowed){
        JSONObject j=new JSONObject();try{
            GlobalDockService s=active;
            probe(s,allowed!=null);
            j.put("enabled",c.getSharedPreferences("launcher",0).getBoolean("globalDockEnabled",false))
             .put("allowed",allowed!=null?allowed:Settings.canDrawOverlays(c)).put("running",s!=null&&s.dockWindow!=null)
             .put("visible",s!=null&&s.visible).put("expanded",s!=null&&!s.panel.isEmpty())
             .put("cameraSuspended",s!=null&&s.cameraSuspended)
             .put("immersive",s!=null&&s.immersive).put("immersivePackage",s==null?"":s.immersivePackage)
             .put("oemNavBarVisible",s!=null&&s.oemNavBarVisible)
             .put("oemNavBarTop",s==null?-1:s.oemNavBarTop)
             .put("systemBarShieldVisible",s!=null&&s.topBarBridge!=null&&s.topBarBridge.isVisible())
             .put("transientVisible",s!=null&&s.transientDockVisible())
             .put("nativeNavigationInsets",s!=null&&s.nativeInsets)
             .put("workspaceReserved",s!=null&&!s.immersive&&(s.nativeInsets||s.workspace!=null&&s.workspace.available()))
             .put("workspaceResizes",s==null||s.workspace==null?0:s.workspace.resized())
             .put("panelReady",s!=null&&s.panelReady)
             .put("liveFlutterEngines",probeLive)
             .put("panelEngineAlive",s!=null&&s.panelWindow!=null)
             .put("panelWindowAttached",s!=null&&s.panelWindow!=null&&s.panelWindow.attached)
             .put("panelEngineIdentity",s==null||s.panelWindow==null?0:System.identityHashCode(s.panelWindow.engine))
             .put("recentSnapshotCount",s==null?0:s.recentTaskItems.length())
             .put("recentsReady",s!=null&&s.recentTasksReady)
             .put("hostRecents",s!=null&&s.hostRecents)
             .put("recentsDisplayId",-1)
             .put("recentsClearSupported",s!=null&&s.recentTasks!=null&&s.recentTasks.canRemove())
             .put("backdropAvailable",s!=null&&s.panelBackdrop!=null)
             .put("panel",s==null?"":s.panel).put("panelRevision",s==null?0:s.panelRevision)
             .put("rendering",s!=null&&s.dockWindow!=null&&probeRendering);
            if(s!=null&&s.dockWindow!=null){
                WindowManager.LayoutParams b=s.dockWindow.bounds;
                int[] location=new int[2];s.dockWindow.view.getLocationOnScreen(location);
                DisplayMetrics real=new DisplayMetrics();
                WindowManager wm=(WindowManager)c.getSystemService(Context.WINDOW_SERVICE);
                if(wm!=null)wm.getDefaultDisplay().getRealMetrics(real);
                int dockBar=WorkspacePolicy.dockHeight(c,c.getSharedPreferences("launcher",0));
                int dockY=s.dockWindow.isEffectivelyParked()?real.heightPixels:Math.max(0,real.heightPixels-dockBar);
                int dockBottom=dockY+dockBar;
                int hostH=MainActivity.hostContentHeightPx();
                boolean hostVisible=LauncherVisibility.visible();
                boolean hostNavIntruding=hostVisible
                    &&xyz.i4o.uni.launcher.integration.NavigationChrome.isHostNavigationIntruding();
                boolean launching=!s.pendingLaunchPackage.isEmpty();
                boolean hostCoversDock=!launching&&xyz.i4o.uni.launcher.overlay.HomeExitCoverPolicy.hostCoversDock(
                    hostVisible,hostNavIntruding,hostH,dockBottom,s.homeExitCoverActive);
                j.put("width",b.width).put("height",dockBar).put("x",b.x).put("y",dockY)
                 .put("windowY",b.y).put("windowHeight",b.height)
                 .put("screenY",location[1]).put("viewHeight",s.dockWindow.view.getHeight())
                 .put("displayWidth",real.widthPixels).put("displayHeight",real.heightPixels)
                 .put("hostVisible",hostVisible).put("hostContentHeightPx",hostH)
                 .put("hostNavigationIntruding",hostNavIntruding)
                 .put("hostCoversDock",hostCoversDock)
                 .put("dockRelayouts",s.dockWindow.relayouts);
                if(s.panelWindow!=null)j.put("panelHeight",s.panelWindow.bounds.height)
                    .put("panelRendering",s.panelWindow.engine.getRenderer().isDisplayingFlutterUi());
            }
        }catch(Exception ignored){}return j;
    }
    public static boolean handleCommand(Context c,JSONObject r){
        String a=r.optString("action");SharedPreferences p=c.getSharedPreferences("launcher",0);
        LauncherRuntime rt=LauncherRuntime.get(c);
        if("global-dock".equals(a)){
            boolean on=r.optBoolean("enabled");
            p.edit().putBoolean("globalDockEnabled",on).apply();
            if(on){
                if(!Settings.canDrawOverlays(c)){UniLog.w(LogTags.DOCK,"缺少悬浮窗权限，已提示用户授权","tag","UniDock");try{c.startActivity(new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION,Uri.parse("package:"+c.getPackageName())).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));}catch(RuntimeException e){toast(c,"请在系统设置允许 UNI 显示在其他应用上层");}}
                else ensureStarted(c);
            }else{
                c.stopService(new Intent(c,GlobalDockService.class));
                disableBarModifications(c,p);
            }
            MainActivity.refreshNavigationChrome(p.getBoolean("systemNavigationHidden",false));
            rt.publish();return true;
        }
        if("system-navigation-hidden".equals(a)){
            boolean wantHidden=r.optBoolean("enabled");
            if(!wantHidden&&active!=null)active.dismissPanel();
            NavigationInsets.restore(c,p);
            if(!SystemNavigationPolicy.setHidden(c,p,wantHidden))toast(c,"当前系统未允许管理原有导航栏");
            boolean effectiveHidden=SystemNavigationPolicy.isEffectivelyHidden(c,p);
            MainActivity.refreshNavigationChrome(effectiveHidden);
            if(active!=null){
                active.nativeInsets=false;
                active.reconcileWorkspace();
                active.update();
                // Overlay-resource changes settle asynchronously on Android 9.
                // Re-read dimensions after policy refresh without restarting engines.
                GlobalDockService service=active;
                service.main.postDelayed(()->{if(active==service){service.reconcileWorkspace();service.update();}},400);
            }
            rt.publish();return true;
        }
        if("show-dock-panel".equals(a)){
            if(active!=null)active.showPanel(r.optString("value"));return true;
        }
        if("focus-music-card".equals(a)){
            // 底栏引擎自己没有桌面：请主窗口把音乐卡铺满（不弹旧的面板窗口）。
            MainActivity.requestMusicCard();return true;
        }
        if("panel-ready".equals(a)){
            if(active!=null&&!active.panel.isEmpty()&&r.optString("value").equals(""+active.panelRevision)){
                active.panelReady=true;active.publish();
            }return true;
        }
        if("dismiss-dock-panel".equals(a)){
            if(active!=null&&(r.optString("value").isEmpty()||r.optString("value").equals(""+active.panelRevision)))active.dismissPanel();
            return true;
        }
        if("system-back".equals(a)){
            if(active!=null&&!active.panel.isEmpty()){active.dismissPanel();return true;}
            new Thread(()->{
                try{new android.app.Instrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK);}
                catch(RuntimeException e){UniLog.w(LogTags.DOCK,"System back unavailable",e,"tag","UniBack");new Handler(Looper.getMainLooper()).post(()->toast(c,"系统返回暂不可用"));}
            },"uni-system-back").start();return true;
        }
        if("show-recents".equals(a)){
            if(active!=null){active.toggleRecents();return true;}
            xyz.i4o.uni.launcher.overlay.SystemRecents.toggle(c);return true;
        }
        if("clear-system-recents".equals(a)){
            if(active!=null&&("recents".equals(active.panel)||LauncherVisibility.visible()))active.clearRecentTasks(!"recents".equals(active.panel));return true;
        }
        if("open-recent-task".equals(a)||"remove-recent-task".equals(a)||"toggle-recent-lock".equals(a)){
            if(active!=null&&("recents".equals(active.panel)||LauncherVisibility.visible()))active.handleRecentTask(a,r.optString("value"),!"recents".equals(active.panel));return true;
        }
        if("dismiss-host-recents".equals(a)){
            if(active!=null&&active.panel.isEmpty())active.resetRecentItems();
            return true;
        }
        if("show-home".equals(a)||"show-desktop-settings".equals(a)){
            if(active!=null){
                active.cameraSuspended=false;active.externalHomeSuspended=false;
                active.preserveShieldForHomeExit();
                active.pendingLaunchPackage="";active.oemNavBarVisible=false;
                active.dismissPanel();
                active.armTransitionShieldNow(650L);
                active.update();
            }
            xyz.i4o.uni.launcher.MainActivity.showResumeSnapshotNow();
            c.startActivity(new Intent(c,MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                .putExtra("uniSettings","show-desktop-settings".equals(a))
                .putExtra("uniSettingsTab",r.optString("value","")));return true;
        }
        if("open-official".equals(a)&&"camera".equals(r.optString("value"))&&active!=null){
            active.pendingLaunchPackage="";active.clearHomeExitCoverNow();active.oemNavBarVisible=false;
            active.disarmTransitionShieldNow();active.dismissPanel();active.cameraSuspended=true;active.update();
        }
        // Launching an external app must always collapse the glass panel first.
        // Otherwise the panel keeps input focus over the launched app and its
        // touch never reaches it (e.g. the map stays frozen when opened from the
        // navigation picker while it was already the front task).
        if("launch-app".equals(a)||"launch-navigation".equals(a)||"launch-player".equals(a)||"open-system-setting".equals(a)||"open-official".equals(a)){
            if(active!=null){
                active.dismissPanel();
                if(!("open-official".equals(a)&&"camera".equals(r.optString("value")))){
                    String launchPkg=extractPackageName(r.optString("value"));
                    if(!launchPkg.isEmpty())active.armLaunchTransitionShieldNow(launchPkg);
                    else active.armTransitionShieldNow(1200L);
                }
            }
        }
        return false;
    }
    /** Reconcile navigation preference and retire any persistent RRO/overscan/policy_control mutations. */
    private static void enableBarModifications(Context c,SharedPreferences p){
        boolean hide=p.getBoolean("systemNavigationHidden",true);
        NavigationInsets.restore(c,p);
        SystemNavigationPolicy.setHidden(c,p,hide);
        // Migrate the old overscan reservation: OEM apps consume it multiple times.
        if(OverscanPolicy.applied(c))OverscanPolicy.apply(c,p,false);
    }
    private static void disableBarModifications(Context c,SharedPreferences p){
        if(OverscanPolicy.applied(c))OverscanPolicy.apply(c,p,false);
        new WorkspacePolicy(c,p).stopAndRestore();
        NavigationInsets.restore(c,p);
        // The system navigation switch is independent from the global dock.
        // Keep its chosen state when only the dock is stopped.
        boolean hidden=p.getBoolean("systemNavigationHidden",false);
        SystemNavigationPolicy.setHidden(c,p,hidden);
        MainActivity.refreshNavigationChrome(hidden);
    }
    private static void stopAndRestore(Context c){
        SharedPreferences p=c.getSharedPreferences("launcher",0);
        p.edit().putBoolean("globalDockEnabled",false).apply();
        c.stopService(new Intent(c,GlobalDockService.class));
        disableBarModifications(c,p);
    }
    /** A refused camera launch must not leave the dock hidden on the next app. */
    public static void resumeAfterCameraLaunchFailure(){
        GlobalDockService s=active;
        if(s!=null&&s.cameraSuspended){s.cameraSuspended=false;s.update();}
    }
    private static void toast(Context c,String text){android.widget.Toast.makeText(c,UniCopy.t(c,text),android.widget.Toast.LENGTH_SHORT).show();}
    @Override public void onCreate(){
        super.onCreate();active=this;runtime=LauncherRuntime.get(this);runtime.scheduleBootAutoPlay();runtime.scheduleBootLaunch();runtime.scheduleWirelessAdb();recentTasks=new RecentTasksRepository(this);
        if(!Settings.canDrawOverlays(this)||!runtime.prefs().getBoolean("globalDockEnabled",false)){stopSelf();return;}
        startForeground(753,notification());
        try{registerReceiver(closeDialogsReceiver,new IntentFilter(Intent.ACTION_CLOSE_SYSTEM_DIALOGS));}catch(Throwable ignored){}
        windows=(WindowManager)getSystemService(WINDOW_SERVICE);
        // Do not install separate xyz.i4o.uni.launcher.insets APK: separate RRO packages survive
        // launcher uninstall and mutate OEM navigation bar dimensions permanently.
        startWindows();
    }
    /** 仅当全局 policy_control 显式清零导航栏 inset（immersive.full / immersive.navigation）时才需缩放任务栈。
     *  卸载安全模式下 policy_control 为 null，系统原生导航栏 inset（实车 136px / 模拟器 112px）
     *  已天然大于 UNI 96px 全局底栏，不需要也不应再对应用做 resizeStack（避免沉浸式音乐 App 底部留白）。 */
    private static boolean policyClearsNavigationInsets(Context c){
        try{
            String policy=android.provider.Settings.Global.getString(c.getContentResolver(),"policy_control");
            if(policy==null||policy.isEmpty())return false;
            return policy.contains("immersive.full")||policy.contains("immersive.navigation");
        }catch(RuntimeException e){return false;}
    }
    private void reconcileWorkspace(){
        if(workspace==null||runtime==null)return;
        boolean hidden=SystemNavigationPolicy.isEffectivelyHidden(this,runtime.prefs());
        boolean policyCleared=hidden&&policyClearsNavigationInsets(this);
        boolean nativeBarReservesDock=nativeInsets
            ||WorkspacePolicy.rawSystemBarHeight(this)>=WorkspacePolicy.dockHeight(this,runtime.prefs());
        if(policyCleared||!nativeBarReservesDock)workspace.start();
        else workspace.stopAndRestore();
    }
    private void startWindows(){
        if(dockWindow!=null)return;
        enableBarModifications(this,runtime.prefs());nativeInsets=NavigationInsets.applied(this);
        workspace=new WorkspacePolicy(this,runtime.prefs());
        reconcileWorkspace();
        UniLog.enter(LogTags.DOCK,"dock/attach","surface","dock");
        // Attach the lightweight OEM top-strip bridge BEFORE dockWindow so dockWindow NEVER changes
        // bounds.y or bounds.height when opening/closing apps (zero vertical dock jitter).
        try{topBarBridge=new TopBarBridge();}catch(RuntimeException e){
            UniLog.w(LogTags.DOCK,"Top bar bridge attach failed",e,"tag","UniDock");
        }
        try{dockWindow=new OverlayWindow(false);}catch(RuntimeException e){
            UniLog.fail(LogTags.DOCK,"dock/engine","surface","dock","error",String.valueOf(e.getMessage()));
            UniLog.fail(LogTags.DOCK,"dock/attach","surface","dock","error",String.valueOf(e.getMessage()));
            UniLog.e(LogTags.DOCK,"Cannot create dock",e,"tag","UniDock");
            toast(this,"全局底栏无法显示，请检查悬浮显示授权");stopSelf();return;
        }
        UniLog.done(LogTags.DOCK,"dock/attach","surface","dock");
        UniLog.i(LogTags.DOCK,"底栏窗口已创建","nativeInsets",nativeInsets,"workspace",workspace.available());
        externalHomeSuspended=isExternalHomeVisible();
        immersiveEdge=new ImmersiveEdgeGesture(this,nativeInsets,this::revealImmersiveDock);
        immersiveMonitor=new ImmersiveWindowMonitor(this,this::applyImmersiveState);
        runtime.addListener(this,this::onRuntimeChanged);update();
        main.post(externalHomeCheck);
    }
    /** Lightweight fixed-strip overlay (TYPE_NAVIGATION_BAR_PANEL, strictly [0, oemBarTop][1920, dockTop]
     * above UNI Global Dock) that masks the protruding top strip of OEM CarNavigationBar (40px on car,
     * 16px on emulator) without ever moving or resizing UNI Global Dock's own window bounds. */
    private final class TopBarBridge {
        private final android.widget.FrameLayout host;
        private final View fillView;
        private final android.graphics.Paint linePaint=new android.graphics.Paint();
        private final WindowManager.LayoutParams bounds=new WindowManager.LayoutParams();
        private boolean attached, shown;
        private int lastColor;
        TopBarBridge(){
            host=new android.widget.FrameLayout(GlobalDockService.this);
            host.setBackgroundColor(android.graphics.Color.TRANSPARENT);
            host.setVisibility(View.GONE);
            host.setOnApplyWindowInsetsListener((v,insets)->insets.consumeSystemWindowInsets().consumeStableInsets());
            fillView=new View(GlobalDockService.this){
                @Override protected void onDraw(android.graphics.Canvas canvas){
                    super.onDraw(canvas);
                    int bg=lastColor;
                    canvas.drawColor(bg);
                    int r=(bg>>16)&0xFF,g=(bg>>8)&0xFF,b=bg&0xFF;
                    boolean dark=(r*299+g*587+b*114)<128000;
                    linePaint.setColor(dark?0x24FFFFFF:0x1F000000);
                    canvas.drawRect(0f,0f,getWidth(),1f,linePaint);
                }
            };
            host.addView(fillView,new android.widget.FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,ViewGroup.LayoutParams.MATCH_PARENT));
            bounds.type=ImmersiveEdgeGesture.preferredOverlayWindowType(GlobalDockService.this,nativeInsets);
            bounds.format=PixelFormat.TRANSLUCENT;
            bounds.gravity=Gravity.TOP|Gravity.LEFT;
            bounds.setTitle("UNI System Bar Bridge");
            bounds.flags=WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                |WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                |WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
                |WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
                |WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS;
            bounds.width=1;bounds.height=0;bounds.x=0;bounds.y=0;
            ImmersiveEdgeGesture.attachOverlayWindow(windows,host,bounds);
            attached=true;
        }
        boolean isVisible(){return attached&&shown;}
        void refreshTheme(){
            if(!attached)return;
            int color=LauncherRuntime.bootCanvasArgb(GlobalDockService.this);
            if(color!=lastColor){
                lastColor=color;
                if(shown)fillView.invalidate();
            }
        }
        void update(boolean show,int top,int bottom){
            if(!attached)return;
            DisplayMetrics real=new DisplayMetrics();windows.getDefaultDisplay().getRealMetrics(real);
            int screenW=real.widthPixels;
            int screenH=real.heightPixels;
            int color=LauncherRuntime.bootCanvasArgb(GlobalDockService.this);
            boolean colorChanged=color!=lastColor;
            lastColor=color;
            int clampedTop=Math.max(0,Math.min(top,screenH));
            int clampedBottom=Math.max(clampedTop,Math.min(bottom,screenH));
            int h=clampedBottom-clampedTop;
            boolean effectiveShow=show&&h>0;
            int nextY=effectiveShow?clampedTop:screenH;
            int nextH=effectiveShow?h:0;
            int nextW=effectiveShow?screenW:1;
            int nextFlags=bounds.flags;
            if(effectiveShow)nextFlags&=~WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE;
            else nextFlags|=WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE;
            boolean layoutChanged=bounds.x!=0||bounds.y!=nextY||bounds.width!=nextW||bounds.height!=nextH||bounds.flags!=nextFlags;
            bounds.x=0;bounds.y=nextY;bounds.width=nextW;bounds.height=nextH;bounds.flags=nextFlags;
            shown=effectiveShow;
            int vis=effectiveShow?View.VISIBLE:View.GONE;
            if(host.getVisibility()!=vis)host.setVisibility(vis);
            if(layoutChanged&&host.getParent()!=null){
                try{windows.updateViewLayout(host,bounds);}catch(RuntimeException ignored){}
            }
            if(effectiveShow&&(colorChanged||layoutChanged))fillView.invalidate();
        }
        void close(){
            if(!attached)return;
            attached=false;shown=false;
            if(host.getParent()!=null){
                try{windows.removeViewImmediate(host);}
                catch(Throwable ignored){try{windows.removeView(host);}catch(Throwable ignored2){}}
            }
        }
    }
    private int effectiveOemNavBarTop(int displayHeight){
        int dockTop=physicalDockTop();
        if(oemNavBarTop>0&&oemNavBarTop<displayHeight){
            return Math.min(dockTop,oemNavBarTop);
        }
        int nativeBar=WorkspacePolicy.rawSystemBarHeight(this);
        if(nativeBar>0&&nativeBar<displayHeight){
            return Math.min(dockTop,displayHeight-nativeBar);
        }
        return dockTop;
    }
    /** Deterministic rule for the OEM top-strip bridge above UNI Global Dock:
     * never depends on slow 750ms polling, stays off while a launch guard is waiting for
     * an immersive app's first frame, and stays on across Home exit until CarNavigationBar
     * is confirmed hidden. */
    private boolean shouldCoverOemNavBar(){
        if(dockWindow==null||runtime==null)return false;
        if(cameraSuspended||externalHomeSuspended)return false;
        if(!visible)return false;
        if(!SystemNavigationPolicy.isEffectivelyHidden(this,runtime.prefs()))return false;
        if(homeExitCoverActive)return true;
        if(LauncherVisibility.visible())return false;
        if(!pendingLaunchPackage.isEmpty()&&shieldGuard!=null&&shieldGuard.isArmed()){
            return false;
        }
        if(immersive){
            return oemNavBarVisible||immersiveSwipeCoverActive;
        }
        return oemNavBarVisible||!policyClearsNavigationInsets(this);
    }

    /** Dock window with immutable 96px physical bounds ([0, 984][1920, 1080]) so opening/closing
     * apps NEVER triggers a WindowManager vertical jump, plus smooth slide+fade animations on
     * animView when appearing/disappearing in immersive apps. */
    private final class OverlayWindow {
        final boolean isPanel;
        final FlutterEngine engine;
        final xyz.i4o.uni.launcher.audio.SpectrumBridge spectrumBridge;
        final FlutterView view;
        final View rootView;
        final View animView;
        final WindowManager.LayoutParams bounds=new WindowManager.LayoutParams();
        final MethodChannel methods;
        final EventChannel events;
        EventChannel.EventSink sink;
        int relayouts;
        final LauncherRuntime.StaticCursor cursor=new LauncherRuntime.StaticCursor();
        JSONArray sentRecentItems;
        /** Last packet signature handed to the sink; see publish(). */
        String sentSignature;
        boolean attached;
        boolean requestedVisible;
        boolean parkedOffscreen;
        boolean animatingHide;
        boolean hasShownOnce;
        OverlayWindow(boolean isPanel){
            this.isPanel=isPanel;
            String surface=isPanel?"panel":"dock";
            UniLog.enter(LogTags.DOCK,"dock/engine","surface",surface);
            engine=LauncherEngines.create(GlobalDockService.this,isPanel?"globalPanelMain":"globalDockMain",false);
            spectrumBridge=xyz.i4o.uni.launcher.audio.SpectrumBridge.attach(GlobalDockService.this,engine);
            // 底栏与面板是独立的 Flutter 引擎，它们的日志也要落进同一个文件。
            xyz.i4o.uni.launcher.log.LogBridge.attach(GlobalDockService.this,engine);
            methods=new MethodChannel(engine.getDartExecutor().getBinaryMessenger(),"xyz.i4o.uni.launcher/platform");
            methods.setMethodCallHandler((call,result)->{
                try{
                    if("snapshot".equals(call.method))result.success(packet().toString());
                    else if("panel-backdrop".equals(call.method))result.success(isPanel?panelBackdrop:null);
                    else if("saveDesign".equals(call.method))result.success(runtime.saveDesign((String)call.arguments));
                    else if("action".equals(call.method)){
                        String raw=(String)call.arguments;
                        if(raw==null||raw.length()>8192){result.error("invalid","操作无效",null);return;}
                        JSONObject request=new JSONObject(raw);
                        if(!handleCommand(GlobalDockService.this,request))runtime.handle(request);
                        publish();result.success(null);
                    }else result.notImplemented();
                }catch(Exception e){result.error("unavailable","操作暂不可用",null);}
            });
            events=new EventChannel(engine.getDartExecutor().getBinaryMessenger(),"xyz.i4o.uni.launcher/events");
            events.setStreamHandler(new EventChannel.StreamHandler(){
                public void onListen(Object args,EventChannel.EventSink s){sink=s;sentSignature=null;publish();}
                public void onCancel(Object args){sink=null;sentSignature=null;}
            });
            FlutterTextureView texture=new FlutterTextureView(GlobalDockService.this);texture.setOpaque(false);
            view=new FlutterView(GlobalDockService.this,texture){
                @Override public boolean dispatchTouchEvent(MotionEvent event){
                    if(!isPanel)immersiveDockTouch(event);
                    return super.dispatchTouchEvent(event);
                }
                @Override public boolean dispatchKeyEvent(KeyEvent event){
                    if(event.getKeyCode()==KeyEvent.KEYCODE_BACK&&isPanel){
                        if(event.getAction()==KeyEvent.ACTION_UP)engine.getNavigationChannel().popRoute();return true;
                    }
                    return super.dispatchKeyEvent(event);
                }
            };
            view.setFocusableInTouchMode(isPanel);
            // 按键音开关：新窗口按当前 pref 落一次，之后由 applyUiSound 跟着切。
            view.setSoundEffectsEnabled(runtime.prefs().getBoolean("uiSoundEnabled",true));
            view.setBackgroundColor(android.graphics.Color.TRANSPARENT);
            // OEM stable insets include both its hidden 136px bar and overscan.
            // Neither belongs inside these physically positioned windows.
            view.setOnApplyWindowInsetsListener((v,insets)->insets.consumeSystemWindowInsets().consumeStableInsets());
            if(isPanel){
                rootView=view;
                animView=view;
                rootView.setVisibility(View.INVISIBLE);
            }else{
                android.widget.FrameLayout host=new android.widget.FrameLayout(GlobalDockService.this);
                host.setBackgroundColor(android.graphics.Color.TRANSPARENT);
                host.setClipChildren(true);
                host.setOnApplyWindowInsetsListener((v,insets)->insets.consumeSystemWindowInsets().consumeStableInsets());
                host.setVisibility(View.INVISIBLE);
                host.addView(view,new android.widget.FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,ViewGroup.LayoutParams.MATCH_PARENT));
                rootView=host;
                animView=view;
            }
            // 平台通道要拿到 view 才能播点击音，所以挪到 view 建好之后再挂。
            installPlatformChannel(engine,isPanel,view);
            bounds.type=ImmersiveEdgeGesture.preferredOverlayWindowType(GlobalDockService.this,nativeInsets);
            bounds.format=PixelFormat.TRANSLUCENT;bounds.gravity=Gravity.TOP|Gravity.LEFT;
            bounds.setTitle(isPanel?"UNI Global Panel":"UNI Global Dock");
            bounds.flags=WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL|WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
                |WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS|WindowManager.LayoutParams.FLAG_FULLSCREEN
                |WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED;
            if(!isPanel)bounds.flags|=WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE;
            bounds.softInputMode=WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING;
            syncSystemUiVisibility();
            setBounds();ImmersiveEdgeGesture.attachOverlayWindow(windows,rootView,bounds);
            view.attachToFlutterEngine(engine);attached=true;
            UniLog.done(LogTags.DOCK,"dock/engine","surface",surface,"title",bounds.getTitle());
        }
        boolean isEffectivelyParked(){return !isPanel&&parkedOffscreen&&!requestedVisible&&!animatingHide;}
        void syncSystemUiVisibility(){
            if(!isPanel)return;
            SharedPreferences p=runtime.prefs();
            boolean sysHidden=SystemNavigationPolicy.isEffectivelyHidden(GlobalDockService.this,p);
            boolean hide=p.getBoolean("hideNavigation",false)||sysHidden;
            boolean suppress=SystemNavigationPolicy.shouldSuppressTransientNavigation(
                sysHidden,statusBarGranted(),isReplacementDockActive(GlobalDockService.this,p));
            int want=SystemNavigationPolicy.desiredWindowSystemUiVisibility(hide,suppress);
            if(view.getSystemUiVisibility()!=want)view.setSystemUiVisibility(want);
        }
        private boolean setBounds(){
            DisplayMetrics real=new DisplayMetrics();windows.getDefaultDisplay().getRealMetrics(real);
            int bar=WorkspacePolicy.dockHeight(GlobalDockService.this,runtime.prefs());
            boolean parked=!isPanel&&parkedOffscreen&&!requestedVisible&&!animatingHide;
            int y=isPanel?0:(parked?real.heightPixels:physicalDockTop());
            int h=isPanel?physicalDockTop():bar;
            float alpha=parked?0f:1f;
            int nextFlags=bounds.flags;
            if(!isPanel){
                if(parked||animatingHide)nextFlags|=WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE;
                else nextFlags&=~WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE;
            }
            boolean changed=bounds.width!=real.widthPixels||bounds.height!=h||bounds.x!=0||bounds.y!=y
                ||Float.compare(bounds.alpha,alpha)!=0||bounds.flags!=nextFlags;
            bounds.width=real.widthPixels;bounds.height=h;bounds.x=0;bounds.y=y;bounds.alpha=alpha;bounds.flags=nextFlags;
            return changed;
        }
        void updateBounds(){if(setBounds()&&rootView.getParent()!=null){windows.updateViewLayout(rootView,bounds);relayouts++;}}
        void updateVisibility(boolean show,boolean parkOffscreen){
            boolean nextParked=!isPanel&&!show&&parkOffscreen;
            if(show&&!attached){ImmersiveEdgeGesture.attachOverlayWindow(windows,rootView,bounds);view.attachToFlutterEngine(engine);attached=true;}
            if(!attached)return;
            syncSystemUiVisibility();
            boolean wasVisible=requestedVisible&&!animatingHide&&rootView.getVisibility()==View.VISIBLE;
            boolean stateChanged=requestedVisible!=show||parkedOffscreen!=nextParked;
            if(!isPanel){
                if(show){
                    boolean shouldAnimate=!wasVisible&&hasShownOnce;
                    animatingHide=false;
                    requestedVisible=true;
                    parkedOffscreen=false;
                    updateBounds();
                    animView.animate().cancel();
                    if(rootView.getVisibility()!=View.VISIBLE)rootView.setVisibility(View.VISIBLE);
                    engine.getLifecycleChannel().appIsResumed();
                    if(shouldAnimate){
                        float startY=Math.max(bounds.height,WorkspacePolicy.dockHeight(GlobalDockService.this,runtime.prefs()));
                        animView.setTranslationY(startY);
                        animView.setAlpha(0f);
                        animView.animate()
                            .translationY(0f)
                            .alpha(1f)
                            .setDuration(DOCK_SHOW_ANIM_MS)
                            .setInterpolator(new android.view.animation.DecelerateInterpolator(2f))
                            .start();
                    }else{
                        animView.setTranslationY(0f);
                        animView.setAlpha(1f);
                    }
                    hasShownOnce=true;
                    return;
                }
                if(nextParked){
                    requestedVisible=false;
                    parkedOffscreen=true;
                    if(wasVisible){
                        animatingHide=true;
                        updateBounds();
                        animView.animate().cancel();
                        float slideY=Math.max(bounds.height,WorkspacePolicy.dockHeight(GlobalDockService.this,runtime.prefs()));
                        animView.animate()
                            .translationY(slideY)
                            .alpha(0f)
                            .setDuration(DOCK_HIDE_ANIM_MS)
                            .setInterpolator(new android.view.animation.AccelerateInterpolator(1.8f))
                            .withEndAction(()->{
                                if(!attached||requestedVisible||!parkedOffscreen)return;
                                animatingHide=false;
                                updateBounds();
                                animView.setTranslationY(0f);
                                animView.setAlpha(1f);
                                engine.getLifecycleChannel().appIsPaused();
                            }).start();
                    }else if(!animatingHide){
                        updateBounds();
                        boolean wasHidden=rootView.getVisibility()!=View.VISIBLE;
                        animView.setTranslationY(0f);
                        animView.setAlpha(1f);
                        if(wasHidden){
                            rootView.setVisibility(View.VISIBLE);
                            engine.getLifecycleChannel().appIsResumed();
                            main.postDelayed(()->{
                                if(attached&&!requestedVisible&&parkedOffscreen&&!animatingHide){
                                    engine.getLifecycleChannel().appIsPaused();
                                }
                            },250);
                        }else{
                            engine.getLifecycleChannel().appIsPaused();
                        }
                    }
                    return;
                }
                animatingHide=false;
                requestedVisible=false;
                parkedOffscreen=false;
                updateBounds();
                animView.animate().cancel();
                rootView.setVisibility(View.INVISIBLE);
                animView.setTranslationY(0f);
                animView.setAlpha(1f);
                engine.getLifecycleChannel().appIsPaused();
                return;
            }
            requestedVisible=show;parkedOffscreen=false;
            updateBounds();
            if(!stateChanged)return;
            rootView.animate().cancel();
            if(show){
                rootView.setAlpha(1f);
                if(rootView.getVisibility()!=View.VISIBLE)rootView.setVisibility(View.VISIBLE);
                engine.getLifecycleChannel().appIsResumed();
                view.requestFocus();
            }else if(visible){
                rootView.animate().alpha(0f).setDuration(140).withEndAction(()->{
                    if(!requestedVisible&&attached){rootView.setVisibility(View.INVISIBLE);rootView.setAlpha(1f);engine.getLifecycleChannel().appIsPaused();}
                }).start();
            }else{
                rootView.setVisibility(View.INVISIBLE);rootView.setAlpha(1f);
                engine.getLifecycleChannel().appIsPaused();
            }
        }
        void publish(){
            if(sink==null)return;
            String text=packet().toString();
            // Same reasoning as MainActivity.emit(): timestamp-only differences must
            // not wake the dock/panel engine while nothing it renders has changed.
            String sig=SIGNATURE_TIMESTAMPS.matcher(text).replaceAll("\"t\":0");
            if(sig.equals(sentSignature))return;
            sentSignature=sig;
            sink.success(text);
        }
        JSONObject packet(){
            // Thumbnails are the heaviest payload of the panel; send them when the
            // set changes, and an empty list to retire them when recents closes.
            JSONArray items=isPanel?("recents".equals(panel)?recentTaskItems:NO_RECENTS):null;
            boolean sendRecent=items!=null&&items!=sentRecentItems;
            JSONObject snapshot=state(cursor,isPanel,sendRecent);
            if(sendRecent)sentRecentItems=items;
            return snapshot;
        }
        void suspend(){
            if(!attached)return;
            updateVisibility(false,false);view.detachFromFlutterEngine();windows.removeViewImmediate(rootView);attached=false;
        }
        void close(){
            spectrumBridge.close();
            methods.setMethodCallHandler(null);sink=null;events.setStreamHandler(null);
            if(attached){animView.animate().cancel();view.detachFromFlutterEngine();if(rootView.getParent()!=null)windows.removeViewImmediate(rootView);attached=false;}
            engine.destroy();
        }
    }
    /** 只有真的会列出应用的页面才需要整份图标；底栏本身仅在配置了底栏快捷应用时才同步图标。 */
    private boolean panelNeedsApps(){
        return "apps".equals(panel)||"navigation".equals(panel)||"music-picker".equals(panel)
            ||"dock-shortcuts".equals(panel)||"dock-shortcuts-picker".equals(panel);
    }
    private JSONObject state(LauncherRuntime.StaticCursor cursor,boolean isPanel,boolean includeRecent){
        JSONObject j=isPanel?runtime.snapshot(cursor,panelNeedsApps())
            :runtime.dockSnapshot(cursor,runtime.hasDockShortcutApps());
        try{
            j.put("hostMode",isPanel?"global-panel":"global-dock").put("globalDock",snapshot(this))
             .put("systemNavigationHidden",SystemNavigationPolicy.isEffectivelyHidden(this,runtime.prefs()))
             .put("systemNavigationGranted",SystemNavigationPolicy.granted(this));
            if(includeRecent)j.put("recentTasks","recents".equals(panel)?recentTaskItems:NO_RECENTS);
        }catch(Exception ignored){}return j;
    }
    private void showPanel(String kind){
        if(!java.util.Arrays.asList("apps","climate","vehicle","navigation","music-picker","uni-menu","dock-shortcuts","dock-shortcuts-picker","transfer","cleaner").contains(kind))return;
        // 桌面前台时直接在主窗口内弹出面板，避免拉起第 3 个 Flutter 引擎。
        if(LauncherVisibility.visible()&&MainActivity.requestPanel(kind)){
            dismissPanel();
            return;
        }
        // Tapping the same button again closes it; different buttons replace it.
        if(kind.equals(panel)){dismissPanel();return;}
        main.removeCallbacks(destroyIdlePanel);
        if("recents".equals(panel))resetRecentItems();
        if(panel.isEmpty()||"recents".equals(panel))panelBackdrop=captureBackdrop();
        panel=kind;panelReady=false;panelRevision++;
        // The panel engine may already be sitting on a label-only projection
        // (UNI menu). Forcing the icon cursor open makes this publish carry the
        // real app icons, instead of reusing that projection for the picker.
        if(panelWindow!=null&&panelNeedsApps())panelWindow.cursor.icons=false;
        disarmTransitionShieldNow();
        UniLog.enter(LogTags.DOCK,"dock/attach","surface","panel","panel",kind);
        try{if(panelWindow==null)panelWindow=new OverlayWindow(true);}
        catch(RuntimeException e){panel="";UniLog.fail(LogTags.DOCK,"dock/engine","surface","panel","error",String.valueOf(e.getMessage()));UniLog.fail(LogTags.DOCK,"dock/attach","surface","panel","error",String.valueOf(e.getMessage()));UniLog.e(LogTags.DOCK,"Cannot create panel",e,"tag","UniDock");toast(this,"面板暂不可用");}
        if(!panel.isEmpty())UniLog.done(LogTags.DOCK,"dock/attach","surface","panel","panel",kind);
        if(!panel.isEmpty())startForegroundCheck();
        update();
        // 桌面整块被 globalDock.expanded 门控（面板展开时关 TickerMode），而它不在
        // 本服务的 publish 链路里 —— 不显式叫它补一份，桌面就停在「面板还开着」。
        if(!panel.isEmpty())MainActivity.requestPublish();
    }
    /** Ephemeral, in-memory backdrop only while a glass panel is open. Flutter
     * cannot blur another process's Surface; the platform build can capture it.
     * No image is written to storage or included in the periodic state stream. */
    private byte[] captureBackdrop(){
        // 820A/Android 9 上主线程同步 SurfaceControl.screenshot() + JPEG 压缩会阻塞
        // 150~300ms 导致点击菜单/空调面板明显卡顿；改由弹窗侧直接用轻量暗色遮罩，零阻塞秒开。
        return null;
    }
    private void dismissPanel(){
        if(panel.isEmpty())return;
        panel="";panelReady=false;panelBackdrop=null;panelRevision++;main.removeCallbacks(foregroundCheck);
        if(immersive)extendImmersiveDockTimer();else update();
        // 同上：关面板这一步必须让桌面立刻收到 expanded=false，否则 TickerMode 一直关着，
        // 翻页不落位、卡片动画全停 —— 用户感受就是「弹窗关掉以后整个桌面卡住」。
        MainActivity.requestPublish();
        resetRecentItems();
        final OverlayWindow closing=panelWindow;
        if(closing!=null)main.postDelayed(()->{
            if(panel.isEmpty()&&panelWindow==closing)closing.publish();
        },190);
        main.removeCallbacks(destroyIdlePanel);main.postDelayed(destroyIdlePanel,PANEL_DESTROY_DELAY_MS);
    }
    private void resetRecentItems(){recentTaskItems=new JSONArray();recentTasksReady=false;hostRecents=false;recentTasksRevision++;}
    /**
     * HOME 回首屏：直接收起面板窗口（全部应用 / 最近任务 / 媒体 / 空调都是它）。
     *
     * 面板是压在本 Activity 之上的独立 overlay 窗口，只把桌面翻回第一页不够 ——
     * 窗口还在最上面盖着。这条不走 Dart 往返，按 HOME 时立刻生效。
     */
    public static boolean dismissPanelNow(String reason){
        GlobalDockService service=active;
        if(service==null)return false;
        String closing=service.panel;
        if(closing.isEmpty())return false;
        service.dismissPanel();
        UniLog.event(LogTags.DOCK,"HOME 收起面板","panel",closing,"by",reason);
        return true;
    }
    /** 双击 Home / 按键增强直接呼出 UNI 最近任务面板。 */
    public static boolean showRecentsNow(String reason){
        GlobalDockService service=active;
        if(service==null)return false;
        service.main.post(()->{
            if(active!=service)return;
            service.toggleRecents();
            UniLog.event(LogTags.DOCK,"拉起最近任务面板","by",reason);
        });
        return true;
    }
    static JSONArray currentRecentTasks(){
        GlobalDockService s=active;
        return s==null?NO_RECENTS:s.recentTaskItems;
    }
    private void toggleRecents(){
        if("recents".equals(panel)){dismissPanel();return;}
        dismissPanel();
        if(LauncherVisibility.visible()&&MainActivity.requestPanel("recents")){
            resetRecentItems();hostRecents=true;refreshRecentTasks(true);return;
        }
        main.removeCallbacks(destroyIdlePanel);
        try{
            panel="recents";panelRevision++;recentTaskItems=new JSONArray();recentTasksReady=false;
            if(panelWindow==null)panelWindow=new OverlayWindow(true);
            startForegroundCheck();update();refreshRecentTasks(false);
        }catch(Exception e){UniLog.w(LogTags.DOCK,"Recent task panel unavailable",e,"tag","UniDock");toast(this,"系统任务列表暂不可用");}
    }
    private void refreshRecentTasks(boolean forHost){
        final int revision=++recentTasksRevision;
        new Thread(()->{
            JSONArray items=recentTasks.snapshot();
            main.post(()->{
                if(revision!=recentTasksRevision||(!forHost&&!"recents".equals(panel)))return;
                recentTaskItems=items;recentTasksReady=true;
                if(forHost)MainActivity.requestPublish();else publish();
            });
        },"uni-recent-tasks").start();
    }
    private void handleRecentTask(String action,String raw,boolean forHost){
        int id;try{id=Integer.parseInt(raw);}catch(NumberFormatException e){return;}
        if("open-recent-task".equals(action)){
            if(!recentTasks.open(id)){toast(this,"该任务已经结束");refreshRecentTasks(forHost);return;}
            if(!forHost)dismissPanel();else resetRecentItems();
            return;
        }
        if("toggle-recent-lock".equals(action)){
            Boolean next=recentTasks.toggleLock(id);
            if(next==null){toast(this,"该任务已经结束");refreshRecentTasks(forHost);return;}
            for(int i=0;i<recentTaskItems.length();i++)try{
                org.json.JSONObject item=recentTaskItems.getJSONObject(i);
                if(item.optInt("taskId")==id)item.put("locked",next);
            }catch(Exception ignored){}
            // The panel stream detects recent-task changes by array identity.
            // Publish a new array so a lock toggle is delivered immediately.
            JSONArray updated=new JSONArray();
            for(int i=0;i<recentTaskItems.length();i++)updated.put(recentTaskItems.opt(i));
            recentTaskItems=updated;
            if(forHost)MainActivity.requestPublish();else publish();
            return;
        }
        if(!recentTasks.remove(id))toast(this,"无法关闭该任务");
        refreshRecentTasks(forHost);
    }
    private void clearRecentTasks(boolean forHost){
        recentTasks.clear();refreshRecentTasks(forHost);
    }
    /** Panel must follow the front task: record the top task at expansion and
     * collapse when a different external task replaces it (REAL_GET_TASKS is a
     * signature permission granted to this platform-signed package). */
    private String expandedTopTask;
    private final Runnable foregroundCheck=this::checkForegroundTask;
    private void startForegroundCheck(){
        expandedTopTask=topTaskPackage();
        main.removeCallbacks(foregroundCheck);
        main.postDelayed(foregroundCheck,500);
    }
    private void checkForegroundTask(){
        if(panel.isEmpty())return;
        String top=topTaskPackage();
        if(!top.isEmpty()&&!top.equals(getPackageName())&&!top.equals(expandedTopTask)){
            dismissPanel();
            return;
        }
        main.postDelayed(foregroundCheck,500);
    }
    private final Runnable externalHomeCheck=new Runnable(){
        @Override public void run(){
            if(dockWindow!=null){
                if(immersiveMonitor!=null)immersiveMonitor.setForeground(topTaskPackage());
                boolean ext=isExternalHomeVisible();
                if(ext!=externalHomeSuspended){
                    externalHomeSuspended=ext;
                    update();
                }
            }
            main.postDelayed(this,500);
        }
    };
    private String topTaskPackage(){
        return xyz.i4o.uni.launcher.overlay.DisplayTasks.topPackage(this);
    }
    private boolean isExternalHomePackage(String pkg){
        if(pkg==null||pkg.isEmpty()||pkg.equals(getPackageName()))return false;
        if("ecarx.launcher3".equals(pkg)||"com.android.car.carlauncher".equals(pkg)||"com.android.launcher3".equals(pkg))return true;
        SharedPreferences prefs=getSharedPreferences("launcher",Context.MODE_PRIVATE);
        String target=prefs.getString("homeKeyTarget","");
        if(!target.isEmpty()&&!"uni".equals(target)&&pkg.equals(target))return true;
        try{
            Intent home=new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME);
            java.util.List<android.content.pm.ResolveInfo> homes=getPackageManager().queryIntentActivities(home,0);
            if(homes!=null){
                for(android.content.pm.ResolveInfo ri:homes){
                    if(ri.activityInfo!=null&&pkg.equals(ri.activityInfo.packageName)){
                        if(!getPackageName().equals(ri.activityInfo.packageName)
                            &&!"com.android.settings".equals(ri.activityInfo.packageName)
                            &&!ri.activityInfo.packageName.endsWith(".fallbackhome")){
                            return true;
                        }
                    }
                }
            }
        }catch(Throwable ignored){}
        return false;
    }
    private boolean isExternalHomeVisible(){
        if(LauncherVisibility.visible()){
            return false;
        }
        try{
            java.util.List<xyz.i4o.uni.launcher.overlay.DisplayTasks.Task> tasks=xyz.i4o.uni.launcher.overlay.DisplayTasks.visible(this);
            if(tasks!=null&&!tasks.isEmpty()){
                for(xyz.i4o.uni.launcher.overlay.DisplayTasks.Task t:tasks){
                    if(getPackageName().equals(t.packageName)){
                        return false;
                    }
                    if(isExternalHomePackage(t.packageName))return true;
                }
            }
        }catch(Throwable ignored){}
        try{
            String top=topTaskPackage();
            if(getPackageName().equals(top)){
                return false;
            }
            if(isExternalHomePackage(top))return true;
        }catch(Throwable ignored){}
        return false;
    }
    private void onRuntimeChanged(){
        if(dockWindow==null)return;
        if(isExternalHomeVisible()){
            externalHomeSuspended=true;
            update();
            return;
        }
        if(topBarBridge!=null)topBarBridge.refreshTheme();
        publish();
    }
    private void update(){
        if(dockWindow==null)return;
        if(!Settings.canDrawOverlays(this)){stopSelf();return;}
        if(isExternalHomeVisible()){
            externalHomeSuspended=true;
        }
        visible=!cameraSuspended&&!externalHomeSuspended&&!screenSaverSuspended&&(!immersive||transientDockVisible());
        boolean parkForImmersive=immersive&&!visible&&!cameraSuspended&&!externalHomeSuspended&&!screenSaverSuspended;
        if(immersiveEdge!=null)try{immersiveEdge.show(parkForImmersive);}
        catch(RuntimeException e){visible=!cameraSuspended&&!externalHomeSuspended&&!screenSaverSuspended;parkForImmersive=false;UniLog.w(LogTags.DOCK,"底部边缘手势窗口不可用，保留底栏",e);}
        if(topBarBridge!=null){
            DisplayMetrics real=new DisplayMetrics();windows.getDefaultDisplay().getRealMetrics(real);
            int dockTop=physicalDockTop();
            int bridgeTop=effectiveOemNavBarTop(real.heightPixels);
            // Bottom swipe-up over an immersive app: the OEM transient bar appears in the same
            // frames as the dock's slide-in, so the bridge (below the dock) covers the whole OEM bar
            // area until CarNavigationBar is confirmed hidden; the dock still animates above it.
            int bridgeBottom=immersive&&(immersiveSwipeCoverActive||oemNavBarVisible)
                ?real.heightPixels:dockTop;
            topBarBridge.update(shouldCoverOemNavBar(),bridgeTop,bridgeBottom);
        }
        dockWindow.updateBounds();
        dockWindow.updateVisibility(visible,parkForImmersive);
        if(panelWindow!=null){panelWindow.updateBounds();panelWindow.updateVisibility(visible&&!panel.isEmpty(),false);}
        syncHostNavigationChrome();
        publish();
    }
    private void publish(){if(panelWindow!=null&&!panel.isEmpty())panelWindow.publish();if(dockWindow!=null)dockWindow.publish();}
    @Override public void onTrimMemory(int level){
        super.onTrimMemory(level);
        if(dockWindow!=null){dockWindow.engine.getSystemChannel().sendMemoryPressureWarning();dockWindow.engine.getRenderer().onTrimMemory(level);}
        if(panelWindow!=null){panelWindow.engine.getSystemChannel().sendMemoryPressureWarning();panelWindow.engine.getRenderer().onTrimMemory(level);}
        if(level>=android.content.ComponentCallbacks2.TRIM_MEMORY_BACKGROUND||level==android.content.ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW||level==android.content.ComponentCallbacks2.TRIM_MEMORY_RUNNING_CRITICAL){
            if(panel.isEmpty()){
                main.removeCallbacks(destroyIdlePanel);resetRecentItems();
                // Ordinary idle reuses the engine; genuine system pressure
                // must still be able to reclaim that cached engine entirely.
                if(panelWindow!=null){OverlayWindow old=panelWindow;panelWindow=null;panelReady=false;old.close();}
            }
        }
    }
    @Override public void onLowMemory(){super.onLowMemory();onTrimMemory(android.content.ComponentCallbacks2.TRIM_MEMORY_RUNNING_CRITICAL);}
    private Notification notification(){
        NotificationManager n=(NotificationManager)getSystemService(NOTIFICATION_SERVICE);
        if(Build.VERSION.SDK_INT>=26)n.createNotificationChannel(new NotificationChannel("uni_global_dock","全局底栏",NotificationManager.IMPORTANCE_LOW));
        PendingIntent home=PendingIntent.getActivity(this,0,new Intent(this,MainActivity.class),PendingIntent.FLAG_UPDATE_CURRENT|PendingIntent.FLAG_IMMUTABLE);
        PendingIntent stop=PendingIntent.getService(this,1,new Intent(this,GlobalDockService.class).setAction(STOP),PendingIntent.FLAG_UPDATE_CURRENT|PendingIntent.FLAG_IMMUTABLE);
        PendingIntent restore=PendingIntent.getService(this,2,new Intent(this,GlobalDockService.class).setAction(RESTORE),PendingIntent.FLAG_UPDATE_CURRENT|PendingIntent.FLAG_IMMUTABLE);
        Notification.Builder b=Build.VERSION.SDK_INT>=26?new Notification.Builder(this,"uni_global_dock"):new Notification.Builder(this);
        return b.setSmallIcon(xyz.i4o.uni.launcher.R.drawable.uni_notification).setContentTitle("UNI 全局底栏")
            .setContentText("跨应用使用首页、空调与音乐控制").setOngoing(true).setContentIntent(home)
            .addAction(0,"关闭全局底栏",stop).addAction(0,"显示系统导航栏",restore).build();
    }
    private void installPlatformChannel(FlutterEngine engine,boolean isPanel,FlutterView view){
        new MethodChannel(engine.getDartExecutor().getBinaryMessenger(),"flutter/platform",JSONMethodCodec.INSTANCE).setMethodCallHandler((call,result)->{
            try{
                ClipboardManager clipboard=(ClipboardManager)getSystemService(CLIPBOARD_SERVICE);
                if("Clipboard.setData".equals(call.method)){JSONObject j=(JSONObject)call.arguments;clipboard.setPrimaryClip(ClipData.newPlainText("UNI",j.optString("text")));result.success(null);}
                else if("Clipboard.getData".equals(call.method)){JSONObject j=new JSONObject();if(clipboard.hasPrimaryClip())j.put("text",clipboard.getPrimaryClip().getItemAt(0).coerceToText(this));result.success(j);}
                else if("Clipboard.hasStrings".equals(call.method)){result.success(new JSONObject().put("value",clipboard.hasPrimaryClip()));}
                else if("SystemNavigator.pop".equals(call.method)){dismissPanel();result.success(null);}
                // 与桌面 / 设置页走同一条路：Flutter 内置 PlatformPlugin 也是
                // decorView.playSoundEffect(CLICK)。FLAG_NOT_FOCUSABLE 不影响它
                // ——playSoundEffect 只查 View 自己的音效开关与可见性，与焦点无关。
                else if("SystemSound.play".equals(call.method)){
                    view.playSoundEffect(SoundEffectConstants.CLICK);
                    result.success(null);
                }
                else result.success(null);
            }catch(Exception e){result.error("unavailable","操作暂不可用",null);}
        });
    }
    @Override public int onStartCommand(Intent intent,int flags,int id){
        if(intent!=null&&STOP.equals(intent.getAction())){stopAndRestore(this);stopSelf();return START_NOT_STICKY;}
        if(intent!=null&&RESTORE.equals(intent.getAction())){
            try{handleCommand(this,new JSONObject().put("action","system-navigation-hidden").put("enabled",false));}
            catch(Exception e){UniLog.w(LogTags.DOCK,"Unable to restore system navigation",e,"tag","UniDock");}
            return START_STICKY;
        }
        return START_STICKY;
    }
    @Override public void onConfigurationChanged(android.content.res.Configuration config){super.onConfigurationChanged(config);update();}
    @Override public void onDestroy(){
        UniLog.enter(LogTags.DOCK,"dock/detach","surface","dock");
        try{unregisterReceiver(closeDialogsReceiver);}catch(Throwable ignored){}
        if(runtime!=null)runtime.removeListener(this);
        main.removeCallbacksAndMessages(null);
        if(immersiveMonitor!=null)immersiveMonitor.close();
        if(immersiveEdge!=null)immersiveEdge.close();
        if(workspace!=null)workspace.stopAndRestore();
        if(runtime!=null){
            SharedPreferences p=runtime.prefs();
            NavigationInsets.restore(this,p);
            if(!p.getBoolean("systemNavigationHidden",false)){
                SystemNavigationPolicy.clearOwnedPolicy(this,p);
            }
            if(OverscanPolicy.applied(this))OverscanPolicy.apply(this,p,false);
        }
        if(panelWindow!=null){panelWindow.close();panelWindow=null;}
        if(dockWindow!=null){dockWindow.close();dockWindow=null;}
        if(topBarBridge!=null){topBarBridge.close();topBarBridge=null;}
        if(shieldGuard!=null){shieldGuard.detach();shieldGuard=null;}
        active=null;
        if(runtime!=null)SystemNavigationPolicy.syncStatusBarService(this,runtime.prefs());
        else SystemNavigationPolicy.releaseStatusBarService(this);
        xyz.i4o.uni.launcher.integration.NavigationChrome.refreshActiveHost();
        if(runtime!=null)runtime.publish();super.onDestroy();
        UniLog.done(LogTags.DOCK,"dock/detach","surface","dock");
        UniLog.i(LogTags.DOCK,"底栏窗口已销毁");
    }
    @Override public IBinder onBind(Intent intent){return null;}
    @Override protected void dump(java.io.FileDescriptor fd,java.io.PrintWriter writer,String[] args){try{JSONObject report=snapshot(this),all=runtime.snapshot(new LauncherRuntime.StaticCursor()),m=all.optJSONObject("media"),safe=new JSONObject();
        if(m!=null)for(String key:new String[]{"source","playing","canToggle","canNext","canPrevious","positionMs","durationMs"})safe.put(key,m.opt(key));
        report.put("media",safe).put("simulationMode",all.optString("simulationMode"))
            .put("simulation",all.optJSONObject("simulation")).put("vehicleDemo",all.optBoolean("demo"))
            .put("mediaDemo",all.optBoolean("mediaDemo")).put("runtimeOwnerCount",all.optInt("runtimeOwnerCount"));
        if(args!=null&&java.util.Arrays.asList(args).contains("simulation"))report.put("vehicle",all.optJSONObject("vehicle"))
            .put("climate",all.optJSONObject("climate")).put("trafficLights",all.optJSONObject("trafficLights"));
        writer.println("UNI_GLOBAL_DOCK="+report);
        }catch(Exception e){writer.println("UNI_GLOBAL_DOCK_UNAVAILABLE");}}
}
