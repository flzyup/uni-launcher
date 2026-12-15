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
import xyz.i4o.uni.launcher.overlay.ImmersiveEdgeGesture;

/** A small, touch-bounded global window; expanded only while a dock panel is open.
 * One persistent dock engine, one short-lived panel engine, one native runtime.
 * A separate panel window never changes the dock surface. No Accessibility service required.
 */
public final class GlobalDockService extends Service {
    private static final String STOP="xyz.i4o.uni.launcher.STOP_DOCK", RESTORE="xyz.i4o.uni.launcher.RESTORE_NAV";
    private static GlobalDockService active;
    public static GlobalDockService getActive(){return active;}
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
    private RecentTasksRepository recentTasks;
    private JSONArray recentTaskItems=new JSONArray();
    private boolean recentTasksReady, hostRecents;
    private int recentTasksRevision;
    private boolean visible, cameraSuspended, externalHomeSuspended, nativeInsets;
    private ImmersiveWindowMonitor immersiveMonitor;
    private ImmersiveEdgeGesture immersiveEdge;
    private boolean immersive, dockTouching;
    private String immersivePackage="";
    private long transientUntil;
    private static final long TRANSIENT_BAR_MS=2250;
    private final Runnable hideTransientDock=new Runnable(){public void run(){
        if(immersive&&(!panel.isEmpty()||dockTouching))main.postDelayed(this,TRANSIENT_BAR_MS);
        else update();
    }};
    private boolean transientDockVisible(){return immersive&&(dockTouching||!panel.isEmpty()||SystemClock.elapsedRealtime()<transientUntil);}
    private void revealImmersiveDock(){
        if(!immersive)return;
        transientUntil=SystemClock.elapsedRealtime()+TRANSIENT_BAR_MS;
        main.removeCallbacks(hideTransientDock);main.postDelayed(hideTransientDock,TRANSIENT_BAR_MS);
        update();
    }
    private void immersiveDockTouch(MotionEvent event){
        if(!immersive)return;
        int action=event.getActionMasked();
        if(action==MotionEvent.ACTION_DOWN){dockTouching=true;main.removeCallbacks(hideTransientDock);}
        else if(action==MotionEvent.ACTION_UP||action==MotionEvent.ACTION_CANCEL){dockTouching=false;revealImmersiveDock();}
    }
    private void applyImmersiveState(String pkg,boolean hidden){
        if(immersive==hidden&&(!hidden||pkg.equals(immersivePackage)))return;
        immersive=hidden;immersivePackage=hidden?pkg:"";transientUntil=0;dockTouching=false;
        main.removeCallbacks(hideTransientDock);
        if(workspace!=null)workspace.setImmersivePackage(immersivePackage);
        UniLog.i(LogTags.DOCK,"应用沉浸式状态变化","package",pkg,"immersive",hidden);
        update();MainActivity.requestPublish();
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

    public static void suspendDockForExternalHome(){
        GlobalDockService s=active;
        if(s!=null){
            s.dismissPanel();
            s.externalHomeSuspended=true;
            s.visible=false;
            if(s.dockWindow!=null){
                s.dockWindow.updateVisibility(false,false);
            }
        }
    }
    public static void resumeDockForExternalHome(){
        GlobalDockService s=active;
        if(s!=null){
            // System BACK from AVM resumes MainActivity without a show-home
            // command. Restore the overlay before publishing the home viewport,
            // otherwise home draws a second inline dock above the reserved strip.
            s.cameraSuspended=false;
            if(s.immersiveMonitor!=null)s.immersiveMonitor.setForeground(s.getPackageName());
            s.externalHomeSuspended=false;
            s.update();
        }
    }
    public static void onHostVisibilityChanged(){
        GlobalDockService s=active;
        if(s!=null&&s.dockWindow!=null){
            s.main.post(s::publish);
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
                int dockBottom=b.y+b.height;
                int hostH=MainActivity.hostContentHeightPx();
                boolean hostVisible=LauncherVisibility.visible();
                boolean hostCoversDock=hostVisible&&(hostH<=0||hostH>=dockBottom);
                j.put("width",b.width).put("height",b.height).put("x",b.x).put("y",b.y)
                 .put("screenY",location[1]).put("viewHeight",s.dockWindow.view.getHeight())
                 .put("displayWidth",real.widthPixels).put("displayHeight",real.heightPixels)
                 .put("hostVisible",hostVisible).put("hostContentHeightPx",hostH)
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
            if(active!=null&&active.nativeInsets){
                if(r.optBoolean("enabled"))NavigationInsets.activate(c,p);
                else{active.dismissPanel();NavigationInsets.restore(c,p);}
            }
            if(!SystemNavigationPolicy.setHidden(c,p,r.optBoolean("enabled")))toast(c,"当前系统未允许管理原有导航栏");
            MainActivity.refreshNavigationChrome(r.optBoolean("enabled"));
            if(active!=null){
                active.update();
                // Overlay-resource changes settle asynchronously on Android 9.
                // Re-read dimensions after policy refresh without restarting engines.
                GlobalDockService service=active;
                service.main.postDelayed(()->{if(active==service)service.update();},400);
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
            if(active!=null){active.dismissPanel();active.cameraSuspended=false;active.externalHomeSuspended=false;}
            c.startActivity(new Intent(c,MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                .putExtra("uniSettings","show-desktop-settings".equals(a))
                .putExtra("uniSettingsTab",r.optString("value","")));return true;
        }
        if("open-official".equals(a)&&"camera".equals(r.optString("value"))&&active!=null){active.dismissPanel();active.cameraSuspended=true;active.update();}
        // Launching an external app must always collapse the glass panel first.
        // Otherwise the panel keeps input focus over the launched app and its
        // touch never reaches it (e.g. the map stays frozen when opened from the
        // navigation picker while it was already the front task).
        if("launch-app".equals(a)||"launch-navigation".equals(a)||"launch-player".equals(a)||"open-system-setting".equals(a)||"open-official".equals(a)){
            if(active!=null)active.dismissPanel();
        }
        return false;
    }
    /** Hide the OEM bar; task bounds reserve the workspace without synthetic insets. */
    private static void enableBarModifications(Context c,SharedPreferences p){
        boolean hide=p.getBoolean("systemNavigationHidden",true);
        if(hide)NavigationInsets.activate(c,p);else NavigationInsets.restore(c,p);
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
    private static void toast(Context c,String text){android.widget.Toast.makeText(c,text,android.widget.Toast.LENGTH_SHORT).show();}
    @Override public void onCreate(){
        super.onCreate();active=this;runtime=LauncherRuntime.get(this);runtime.scheduleBootAutoPlay();runtime.scheduleBootLaunch();runtime.scheduleWirelessAdb();recentTasks=new RecentTasksRepository(this);
        if(!Settings.canDrawOverlays(this)||!runtime.prefs().getBoolean("globalDockEnabled",false)){stopSelf();return;}
        startForeground(753,notification());
        try{registerReceiver(closeDialogsReceiver,new IntentFilter(Intent.ACTION_CLOSE_SYSTEM_DIALOGS));}catch(Throwable ignored){}
        windows=(WindowManager)getSystemService(WINDOW_SERVICE);
        NavigationInsets.prepare(this,()->{if(active==this)startWindows();});
    }
    /** 全屏沉浸规则会把导航栏 inset 归零；读不到时按「会清零」处理，宁可多预留。 */
    private static boolean immersiveFull(Context c){
        try{
            String policy=android.provider.Settings.Global.getString(c.getContentResolver(),"policy_control");
            return policy==null||policy.contains("immersive.full");
        }catch(RuntimeException e){return true;}
    }
    private void startWindows(){
        if(dockWindow!=null)return;
        enableBarModifications(this,runtime.prefs());nativeInsets=NavigationInsets.applied(this);
        workspace=new WorkspacePolicy(this,runtime.prefs());
        // insets 资源包生效 ≠ 系统真的在底部留了 96px：`policy_control` 里只要还有
        // `immersive.full`，原厂导航栏就连 inset 一起被清掉，任务照样铺满 1080，
        // 底栏会压住它最后一条。所以按「策略有没有清零 inset」决定要不要缩放任务，
        // 而不是只看资源包是否启用（用户 2026-11-15 反馈应用底部被底栏遮挡）。
        if(nativeInsets&&!immersiveFull(this))workspace.stopAndRestore();
        else workspace.start();
        UniLog.enter(LogTags.DOCK,"dock/attach","surface","dock");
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
    /** Each view retains its size for its entire lifetime. In particular a
     * dialog never reallocates the dock's Flutter texture or changes its focus. */
    private final class OverlayWindow {
        final boolean isPanel;
        final FlutterEngine engine;
        final xyz.i4o.uni.launcher.audio.SpectrumBridge spectrumBridge;
        final FlutterView view;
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
            view.setVisibility(View.INVISIBLE);view.setBackgroundColor(android.graphics.Color.TRANSPARENT);
            // OEM stable insets include both its hidden 136px bar and overscan.
            // Neither belongs inside these physically positioned windows.
            view.setOnApplyWindowInsetsListener((v,insets)->insets.consumeSystemWindowInsets().consumeStableInsets());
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
            setBounds();ImmersiveEdgeGesture.attachOverlayWindow(windows,view,bounds);
            view.attachToFlutterEngine(engine);attached=true;
            UniLog.done(LogTags.DOCK,"dock/engine","surface",surface,"title",bounds.getTitle());
        }
        private boolean setBounds(){
            DisplayMetrics real=new DisplayMetrics();windows.getDefaultDisplay().getRealMetrics(real);
            int bar=WorkspacePolicy.dockHeight(GlobalDockService.this,runtime.prefs());
            boolean parked=!isPanel&&parkedOffscreen&&!requestedVisible;
            int y=isPanel?0:(parked?real.heightPixels:physicalDockTop());
            int h=isPanel?physicalDockTop():bar;
            float alpha=parked?0f:1f;
            int nextFlags=bounds.flags;
            if(!isPanel){
                if(parked)nextFlags|=WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE;
                else nextFlags&=~WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE;
            }
            boolean changed=bounds.width!=real.widthPixels||bounds.height!=h||bounds.x!=0||bounds.y!=y
                ||Float.compare(bounds.alpha,alpha)!=0||bounds.flags!=nextFlags;
            bounds.width=real.widthPixels;bounds.height=h;bounds.x=0;bounds.y=y;bounds.alpha=alpha;bounds.flags=nextFlags;
            return changed;
        }
        void updateBounds(){if(setBounds()&&view.getParent()!=null){windows.updateViewLayout(view,bounds);relayouts++;}}
        void updateVisibility(boolean show,boolean parkOffscreen){
            boolean nextParked=!isPanel&&!show&&parkOffscreen;
            if(show&&!attached){ImmersiveEdgeGesture.attachOverlayWindow(windows,view,bounds);view.attachToFlutterEngine(engine);attached=true;}
            if(!attached)return;
            boolean stateChanged=requestedVisible!=show||parkedOffscreen!=nextParked;
            requestedVisible=show;parkedOffscreen=nextParked;
            updateBounds();
            if(!stateChanged)return;
            view.animate().cancel();
            if(show){
                view.setAlpha(1f);
                if(view.getVisibility()!=View.VISIBLE)view.setVisibility(View.VISIBLE);
                engine.getLifecycleChannel().appIsResumed();
                if(isPanel)view.requestFocus();
            }else if(nextParked){
                // Keep the Surface HAS_DRAWN offscreen so immersive swipe-up reveals in 1 frame
                // before SystemGestures slides up the OEM navigation bar underneath.
                boolean wasHidden=view.getVisibility()!=View.VISIBLE;
                view.setAlpha(1f);
                if(wasHidden){
                    view.setVisibility(View.VISIBLE);
                    engine.getLifecycleChannel().appIsResumed();
                    main.postDelayed(()->{
                        if(attached&&!requestedVisible&&parkedOffscreen)engine.getLifecycleChannel().appIsPaused();
                    },250);
                }else{
                    engine.getLifecycleChannel().appIsPaused();
                }
            }else if(isPanel&&visible){
                view.animate().alpha(0f).setDuration(140).withEndAction(()->{
                    if(!requestedVisible&&attached){view.setVisibility(View.INVISIBLE);view.setAlpha(1f);engine.getLifecycleChannel().appIsPaused();}
                }).start();
            }else{
                view.setVisibility(View.INVISIBLE);view.setAlpha(1f);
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
            updateVisibility(false,false);view.detachFromFlutterEngine();windows.removeViewImmediate(view);attached=false;
        }
        void close(){
            spectrumBridge.close();
            methods.setMethodCallHandler(null);sink=null;events.setStreamHandler(null);
            if(attached){view.detachFromFlutterEngine();if(view.getParent()!=null)windows.removeViewImmediate(view);attached=false;}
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
             .put("systemNavigationHidden",runtime.prefs().getBoolean("systemNavigationHidden",false))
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
        if(immersive)revealImmersiveDock();else update();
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
        publish();
    }
    private void update(){
        if(dockWindow==null)return;
        if(!Settings.canDrawOverlays(this)){stopSelf();return;}
        if(isExternalHomeVisible()){
            externalHomeSuspended=true;
        }
        visible=!cameraSuspended&&!externalHomeSuspended&&(!immersive||transientDockVisible());
        boolean parkForImmersive=immersive&&!visible&&!cameraSuspended&&!externalHomeSuspended;
        if(immersiveEdge!=null)try{immersiveEdge.show(parkForImmersive);}
        catch(RuntimeException e){visible=!cameraSuspended&&!externalHomeSuspended;parkForImmersive=false;UniLog.w(LogTags.DOCK,"底部边缘手势窗口不可用，保留底栏",e);}
        dockWindow.updateVisibility(visible,parkForImmersive);
        if(panelWindow!=null){panelWindow.updateVisibility(visible&&!panel.isEmpty(),false);}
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
        if(panelWindow!=null){panelWindow.close();panelWindow=null;}
        if(dockWindow!=null){dockWindow.close();dockWindow=null;}
        active=null;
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
