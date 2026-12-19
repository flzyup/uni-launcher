package xyz.i4o.uni.launcher.platform;

import android.app.Activity;
import android.app.ActivityOptions;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.hardware.display.DisplayManager;
import android.hardware.display.VirtualDisplay;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.os.Process;
import android.os.SystemClock;
import android.view.Display;
import android.view.InputDevice;
import android.view.InputEvent;
import android.view.MotionEvent;
import android.view.Surface;
import android.view.WindowManager;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.view.TextureRegistry;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;
import xyz.i4o.uni.launcher.GlobalDockService;
import xyz.i4o.uni.launcher.audio.SpectrumBridge;
import xyz.i4o.uni.launcher.core.NavBlackHealPolicy;
import xyz.i4o.uni.launcher.integration.NavigationApps;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;
import xyz.i4o.uni.launcher.overlay.TransitionFocusGuard;

/** Android 9 navigation rendered directly into Flutter's live texture.
 * The display and producer Surface survive page/modal visibility changes.
 * No ActivityView/SurfaceView, screenshot, PixelCopy or Canvas buffer queue.
 */
public final class LiveNavigationHost {
    private final Activity activity;
    private final BinaryMessenger messenger;
    private final TextureRegistry textures;
    private final MethodChannel host;
    private final Handler main=new Handler(Looper.getMainLooper());
    private final HandlerThread inputThread;
    private final Handler inputHandler;
    private final HandlerThread watchThread;
    private final Handler watchHandler;
    private LiveMap map;
    private int nextId;
    private boolean closed,hostVisible=true;
    public LiveNavigationHost(Activity activity,BinaryMessenger messenger,TextureRegistry textures){
        this.activity=activity;this.messenger=messenger;this.textures=textures;
        UniLog.enter(LogTags.NAV,"nav/host");
        inputThread=new HandlerThread("uni-map-input",Process.THREAD_PRIORITY_DISPLAY);
        inputThread.start();
        inputHandler=new Handler(inputThread.getLooper());
        watchThread=new HandlerThread("uni-map-watch",Process.THREAD_PRIORITY_BACKGROUND);
        watchThread.start();
        watchHandler=new Handler(watchThread.getLooper());
        host=new MethodChannel(messenger,"xyz.i4o.uni.launcher/navigation");
        host.setMethodCallHandler((call,result)->{
            try{
                if("create".equals(call.method)){
                    if(closed)throw new IllegalStateException("Navigation host closed");
                    String pkg=apps().selected();
                    if(map!=null&&!map.disposed&&map.requestedVisible&&hostVisible)
                        throw new IllegalStateException("Navigation already visible in another card");
                    if(map!=null){map.close();map=null;}
                    map=new LiveMap(nextId++,pkg,dimension(call.argument("width"),1920),dimension(call.argument("height"),1080),scale(call.argument("scale")));
                    result.success(map.status());
                    LiveMap created=map;main.post(()->{if(map==created&&!created.disposed)created.activate();});
                }else if("dispose".equals(call.method)){
                    Object id=call.arguments;
                    if(id instanceof Map)id=((Map<?,?>)id).get("id");
                    if(map!=null&&id instanceof Number&&((Number)id).intValue()==map.id){map.close();map=null;}
                    result.success(null);
                }else result.notImplemented();
            }catch(Exception|LinkageError error){result.error("navigation_unavailable","地图实时容器无法启动",null);}
        });
        UniLog.done(LogTags.NAV,"nav/host");
    }
    private NavigationApps apps(){return new NavigationApps(activity,activity.getSharedPreferences("launcher",0));}
    /** 纹理缩放系数，只接受 (0.3, 1] 以免误配出无法使用的画面。 */
    private static float scale(Object raw){
        if(!(raw instanceof Number))return 1f;
        double value=((Number)raw).doubleValue();
        return Double.isFinite(value)&&value>0.3&&value<=1?((float)value):1f;
    }

    private int dimension(Object raw,int maximum){
        if(!(raw instanceof Number))throw new IllegalArgumentException("Missing map dimensions");
        double value=((Number)raw).doubleValue();
        if(!Double.isFinite(value)||value<1)throw new IllegalArgumentException("Invalid map dimensions");
        return Math.max(64,Math.min(maximum,(int)Math.round(value)));
    }
    public void setVisible(boolean visible){
        boolean changed=hostVisible!=visible;hostVisible=visible;
        if(map!=null){
            if(!visible){map.cancelTouch();map.pauseWatchdog();}
            if(changed&&visible&&map.requestedVisible)map.activate();
            else map.publish();
        }
    }
    /** 高德冷启动跳板 Activity 抢占主屏拦回：若正处于嵌入冷启动保护窗内，返回 true 并调度迁回虚拟屏。 */
    public boolean interceptColdStartHijack(){
        LiveMap current=map;
        if(current==null||current.disposed||!current.requestedVisible)return false;
        if(!current.heal.shouldInterceptColdStartHijack(SystemClock.uptimeMillis()))return false;
        UniLog.event(LogTags.NAV,"拦回高德冷启动跳板","id",current.id,"package",current.pkg);
        main.postDelayed(()->{
            if(map==current&&!current.disposed&&current.requestedVisible){
                try{current.placeExistingTask();}catch(Throwable ignored){}
            }
        },260);
        return true;
    }
    public boolean hasActiveVisibleMap(){
        return !closed&&hostVisible&&map!=null&&!map.disposed&&map.requestedVisible;
    }
    /** Deliver an intent directly onto the active VirtualDisplay so singleTask maps
     *  stay inside the card without bouncing through Display 0 and leaking SurfaceViews. */
    public boolean launchInEmbedded(String pkg,Intent intent){
        LiveMap current=map;
        if(closed||!hostVisible||current==null||current.disposed||!current.requestedVisible
                ||current.display==null||!pkg.equals(current.pkg))return false;
        ActivityOptions options=ActivityOptions.makeBasic();
        options.setLaunchDisplayId(current.display.getDisplay().getDisplayId());
        activity.startActivity(new Intent(intent).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),options.toBundle());
        current.focusEmbeddedStackAsync();
        return true;
    }
    // Texture composition moves with Flutter. There is no independent Android
    // layer to hide and no Surface recreation fence during page animations.
    public void preparePageChange(){}
    public void trimMemory(int level){
        // A live producer has no disposable preview/cache. Keep its display
        // stable; the engines' image caches handle their own pressure callback.
    }
    public org.json.JSONArray snapshot(){
        org.json.JSONArray result=new org.json.JSONArray();if(map!=null)result.put(new org.json.JSONObject(map.status()));return result;
    }
    public void close(){
        if(closed)return;closed=true;
        UniLog.enter(LogTags.NAV,"nav/host","stage","detach");
        main.removeCallbacksAndMessages(null);
        host.setMethodCallHandler(null);
        if(map!=null){map.close();map=null;}
        inputHandler.removeCallbacksAndMessages(null);
        inputThread.quitSafely();
        watchHandler.removeCallbacksAndMessages(null);
        watchThread.quitSafely();
        UniLog.done(LogTags.NAV,"nav/host","stage","detach");
    }

    private static final class DisplayProbe {
        final boolean onTarget;
        final boolean targetVisible;
        final int targetStackId;
        final boolean onDefault;
        DisplayProbe(boolean onTarget,boolean targetVisible,int targetStackId,boolean onDefault){
            this.onTarget=onTarget;this.targetVisible=targetVisible;this.targetStackId=targetStackId;this.onDefault=onDefault;
        }
    }

    private static DisplayProbe probePackageDisplays(int targetDisplay,String pkg){
        boolean onTarget=false,targetVisible=false,onDefault=false;
        int targetStackId=-1;
        if(targetDisplay==Display.DEFAULT_DISPLAY||pkg==null||pkg.isEmpty())
            return new DisplayProbe(false,false,-1,false);
        try{
            Object manager=Class.forName("android.app.ActivityManager").getMethod("getService").invoke(null);
            java.lang.reflect.Method all=manager.getClass().getMethod("getAllStackInfos");all.setAccessible(true);
            List<?> stacks=(List<?>)all.invoke(manager);
            if(stacks!=null){
                for(Object stack:stacks){
                    Class<?> type=stack.getClass();
                    int d=type.getField("displayId").getInt(stack);
                    String[] names=(String[])type.getField("taskNames").get(stack);
                    if(names==null)continue;
                    for(String name:names){
                        if(name!=null&&name.startsWith(pkg+"/")){
                            if(d==targetDisplay){
                                onTarget=true;
                                targetStackId=type.getField("stackId").getInt(stack);
                                boolean vis=true;
                                try{vis=type.getField("visible").getBoolean(stack);}catch(Throwable ignored){}
                                if(vis)targetVisible=true;
                            }else if(d==Display.DEFAULT_DISPLAY){
                                onDefault=true;
                            }
                        }
                    }
                }
            }
        }catch(Throwable ignored){}
        return new DisplayProbe(onTarget,targetVisible,targetStackId,onDefault);
    }

    private static void focusStack(int stackId){
        if(stackId<0)return;
        try{
            Object manager=Class.forName("android.app.ActivityManager").getMethod("getService").invoke(null);
            java.lang.reflect.Method focus=manager.getClass().getMethod("setFocusedStack",int.class);
            focus.setAccessible(true);
            focus.invoke(manager,stackId);
        }catch(Throwable ignored){}
    }

    public void reclaimVirtualDisplayFocus(){
        if(closed||!hostVisible)return;
        restoreHostFocusAfter(0L);
        restoreHostFocusAfter(60L);
    }

    private void restoreHostFocusAsync(){
        restoreHostFocusAfter(0L);
    }

    private void restoreHostFocusAfter(long delayMs){
        if(closed||!hostVisible)return;
        final int hostTaskId=activity.getTaskId();
        final String hostPrefix=activity.getPackageName()+"/";
        Runnable task=()->restoreHostFocusNow(hostTaskId,hostPrefix);
        if(delayMs<=0L)watchHandler.post(task);
        else watchHandler.postDelayed(task,delayMs);
    }

    private void restoreHostFocusNow(int hostTaskId,String hostPrefix){
        if(closed||!hostVisible)return;
        try{
            Object manager=Class.forName("android.app.ActivityManager").getMethod("getService").invoke(null);
            // Only reclaim focus when a secondary/virtual display currently holds global focus;
            // never steal focus from another visible window on Display 0 (e.g. a permission dialog).
            try{
                java.lang.reflect.Method focusedMethod=manager.getClass().getMethod("getFocusedStackInfo");
                focusedMethod.setAccessible(true);
                Object focused=focusedMethod.invoke(manager);
                if(focused!=null&&focused.getClass().getField("displayId").getInt(focused)==Display.DEFAULT_DISPLAY){
                    return;
                }
            }catch(Throwable ignored){}
            java.lang.reflect.Method all=manager.getClass().getMethod("getAllStackInfos");all.setAccessible(true);
            List<?> stacks=(List<?>)all.invoke(manager);
            if(stacks==null||stacks.isEmpty())return;
            for(Object stack:stacks){
                Class<?> type=stack.getClass();
                if(type.getField("displayId").getInt(stack)!=Display.DEFAULT_DISPLAY)continue;
                int stackId=type.getField("stackId").getInt(stack);
                int[] taskIds=(int[])type.getField("taskIds").get(stack);
                if(taskIds!=null){
                    for(int tid:taskIds){if(tid==hostTaskId){focusStack(stackId);return;}}
                }
                String[] names=(String[])type.getField("taskNames").get(stack);
                if(names!=null){
                    for(String n:names){if(n!=null&&n.startsWith(hostPrefix)){focusStack(stackId);return;}}
                }
                boolean vis=false;
                try{vis=type.getField("visible").getBoolean(stack);}catch(Throwable ignored){}
                if(vis)return;
            }
        }catch(Throwable ignored){}
    }

    private final class LiveMap {
        final int id;
        final String pkg;
        final MethodChannel channel;
        final AtomicBoolean awaitingFrame=new AtomicBoolean(true);
        final AtomicLong consumedFrames=new AtomicLong();
        final AtomicReference<MotionEvent> pendingMove=new AtomicReference<>();
        final NavBlackHealPolicy heal=new NavBlackHealPolicy();
        private static final long WATCHDOG_INTERVAL_MS=3000L;
        TextureRegistry.SurfaceTextureEntry texture;
        Surface surface;
        VirtualDisplay display;
        TransitionFocusGuard navGuard;
        Object inputForwarder;
        java.lang.reflect.Method forwardEvent;
        int width,height,activationCount,launchCount,taskMoves,resizeCount,placementAttempts,generation,lastTaskId=-1;
        volatile int lastStackId=-1;
        /** 纹理像素缩放：只降分辨率，密度同比降，保证导航 App 看到的 dp 尺寸不变。 */
        final float scale;
        boolean disposed,requestedVisible=true,ready,pointerDown,watchdogActive,
                coldLaunch,surfaceBlank=true,sawTaskOnDisplay,recoveringLoss;
        long downTime,activatedAtMs,coldBaselineFrames;
        String phase="loading",reason="正在载入实时地图";
        final Runnable watchdog=new Runnable(){
            @Override public void run(){
                if(disposed||!watchdogActive)return;
                if(hostVisible&&requestedVisible){
                    boolean off=isTaskOffDisplay();
                    NavBlackHealPolicy.Decision d=heal.evaluate(SystemClock.uptimeMillis(),true,ready,off);
                    if(d.action==NavBlackHealPolicy.Action.RELAUNCH){
                        UniLog.event(LogTags.NAV,"地图黑屏一级自愈(重拉)","id",id,"reason",d.reason);
                        ready=false;awaitingFrame.set(true);phase="loading";reason="正在恢复地图画面";publish();
                        activate();
                    }else if(d.action==NavBlackHealPolicy.Action.REBUILD){
                        UniLog.event(LogTags.NAV,"地图黑屏二级自愈(重建虚拟屏)","id",id,"reason",d.reason);
                        rebuildDisplay();
                    }
                }
                if(!disposed&&watchdogActive)main.postDelayed(this,WATCHDOG_INTERVAL_MS);
            }
        };
        final Runnable drainMove=()->{
            MotionEvent move=pendingMove.getAndSet(null);
            if(move==null)return;
            try{
                if(!disposed&&forwardEvent!=null&&inputForwarder!=null)
                    forwardEvent.invoke(inputForwarder,move);
            }catch(Exception ignored){}finally{move.recycle();}
        };
        final Runnable timeout=new Runnable(){
            @Override public void run(){
                if(disposed||ready)return;
                surfaceBlank=true;
                // 若目标导航长期停留在骨架屏/引擎假死而不输出连续地图帧，自动尝试切换健康候选包。
                if(NavigationApps.recordCrashAndShouldFailover(pkg)){
                    String replacement=apps().failoverFromUnstable(pkg);
                    xyz.i4o.uni.launcher.LauncherRuntime.notifyNavigationFailover(activity);
                    if(!replacement.isEmpty()){
                        phase="loading";reason="正在切换可用地图";publish();return;
                    }
                }
                phase="unavailable";reason="地图未输出画面，请重试或全屏打开";publish();
            }
        };
        final Runnable healthTick=new Runnable(){
            @Override public void run(){
                if(disposed||!hostVisible||!requestedVisible||display==null)return;
                final int epoch=generation;
                final int targetDisplay=display.getDisplay().getDisplayId();
                watchHandler.post(()->{
                    DisplayProbe probe=probePackageDisplays(targetDisplay,pkg);
                    main.post(()->{
                        if(disposed||epoch!=generation||!hostVisible||!requestedVisible||display==null)return;
                        if(probe.onTarget){
                            if(probe.targetStackId>=0)lastStackId=probe.targetStackId;
                            sawTaskOnDisplay=true;
                            recoveringLoss=false;
                        }else if(!recoveringLoss&&(sawTaskOnDisplay||ready||SystemClock.elapsedRealtime()-activatedAtMs>2200L)){
                            handleTaskLost(epoch,probe.onDefault);
                            return;
                        }
                        scheduleHealthWatch();
                    });
                });
            }
        };
        LiveMap(int id,String pkg,int logicalWidth,int logicalHeight,float scale)throws Exception{
            this.id=id;this.pkg=pkg;this.scale=scale;
            this.width=pixels(logicalWidth);this.height=pixels(logicalHeight);
            UniLog.enter(LogTags.NAV,"nav/map","id",id,"package",pkg,"width",width,"height",height);
            channel=new MethodChannel(messenger,"xyz.i4o.uni.launcher/map/"+id);
            channel.setMethodCallHandler((call,result)->{
                try{
                    if("status".equals(call.method))result.success(status());
                    else if("visible".equals(call.method)){
                        boolean next=Boolean.TRUE.equals(call.arguments),changed=requestedVisible!=next;
                        requestedVisible=next;
                        if(!next){cancelTouch();main.removeCallbacks(healthTick);if(changed&&hostVisible)restoreHostFocusAsync();}
                        if(changed&&next&&hostVisible)activate();else publish();
                        result.success(null);
                    }else if("resize".equals(call.method)){
                        resize(dimension(call.argument("width"),1920),dimension(call.argument("height"),1080));result.success(null);
                    }else if("touch".equals(call.method)){touch(call.arguments);result.success(null);}
                    else if("retry".equals(call.method)){
                        NavigationApps.clearUnstable(pkg);
                        ready=false;surfaceBlank=true;awaitingFrame.set(true);activate();result.success(null);
                    }
                    else if("dispose".equals(call.method)){close();if(map==this)map=null;result.success(null);}
                    else result.notImplemented();
                }catch(Exception|LinkageError error){result.error("navigation_unavailable","地图操作暂不可用",null);}
            });
            try{createDisplay();}
            catch(Exception|LinkageError error){UniLog.fail(LogTags.NAV,"nav/map","id",id,"package",pkg,"error",error.getClass().getSimpleName());close();throw error;}
            UniLog.done(LogTags.NAV,"nav/map","id",id,"package",pkg,"displayId",display.getDisplay().getDisplayId());
        }
        void scheduleHealthWatch(){
            main.removeCallbacks(healthTick);
            if(!disposed&&hostVisible&&requestedVisible&&display!=null&&!"unavailable".equals(phase)&&!"failed".equals(phase)){
                main.postDelayed(healthTick,1200);
            }
        }
        Map<String,Object> status(){
            Map<String,Object> status=new HashMap<>();
            status.put("id",id);status.put("viewId",id);status.put("renderMode","realtime");
            status.put("phase",phase);status.put("reason",reason);status.put("ready",ready);
            status.put("surfaceBlank",surfaceBlank);
            status.put("displayId",display==null?-1:display.getDisplay().getDisplayId());
            if(texture!=null)status.put("textureId",texture.id());
            status.put("width",width);status.put("height",height);
            status.put("hostVisible",hostVisible);status.put("cardVisible",requestedVisible);
            status.put("activationCount",activationCount);status.put("resizeCount",resizeCount);
            status.put("launchCount",launchCount);status.put("taskMoves",taskMoves);
            status.put("consumedFrames",consumedFrames.get());
            status.put("healStage",heal.stage());
            status.put("healRelaunchCount",heal.relaunchCount());
            status.put("healRebuildCount",heal.rebuildCount());
            status.put("hijackInterceptCount",heal.hijackInterceptCount());
            status.put("healReason",heal.lastReason());
            return status;
        }
        void publish(){if(!disposed)channel.invokeMethod("status",status());}
        void createDisplay()throws Exception{
            if(!apps().snapshot().optBoolean("canEmbed"))throw new IllegalStateException("Embedding permission unavailable");
            texture=textures.createSurfaceTexture();
            texture.surfaceTexture().setDefaultBufferSize(width,height);
            texture.setOnFrameConsumedListener(()->{
                final long frameNo=consumedFrames.incrementAndGet();
                heal.onFrameArrived(SystemClock.uptimeMillis());
                if(awaitingFrame.compareAndSet(true,false))main.post(()->{
                    if(disposed)return;
                    onCandidateFrame(generation,frameNo);
                });
            });
            surface=new Surface(texture.surfaceTexture());
            DisplayManager manager=(DisplayManager)activity.getSystemService(Context.DISPLAY_SERVICE);
            display=manager.createVirtualDisplay("UNI Live Navigation "+id,width,height,textureDensity(),surface,
                    DisplayManager.VIRTUAL_DISPLAY_FLAG_PUBLIC|DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY);
            if(display==null)throw new IllegalStateException("Virtual display unavailable");
            // Match ActivityView's Android 9 contract without its SurfaceView.
            Object wm=Class.forName("android.view.WindowManagerGlobal").getMethod("getWindowManagerService").invoke(null);
            java.lang.reflect.Method override=wm.getClass().getMethod("dontOverrideDisplayInfo",int.class);override.setAccessible(true);
            override.invoke(wm,display.getDisplay().getDisplayId());
            Object input=Class.forName("android.hardware.input.InputManager").getMethod("getInstance").invoke(null);
            java.lang.reflect.Method create=input.getClass().getMethod("createInputForwarder",int.class);create.setAccessible(true);
            inputForwarder=create.invoke(input,display.getDisplay().getDisplayId());
            forwardEvent=inputForwarder.getClass().getMethod("forwardEvent",InputEvent.class);forwardEvent.setAccessible(true);
            try{
                Context vdContext=activity.createDisplayContext(display.getDisplay());
                WindowManager vdWindows=(WindowManager)vdContext.getSystemService(Context.WINDOW_SERVICE);
                if(vdWindows!=null){
                    navGuard=new TransitionFocusGuard(vdContext,vdWindows,main,"UNI Nav Focus Guard");
                    boolean useShield=GlobalDockService.shouldUseTransitionShield(activity);
                    navGuard.sync(useShield,useShield?GlobalDockService.desiredTransitionGuardVisibility(activity):0);
                }
            }catch(Throwable ignored){}
        }
        void onCandidateFrame(int epoch,long initialFrame){
            if(disposed||epoch!=generation)return;
            if(!coldLaunch){
                markReady();
                return;
            }
            // 冷启动首帧通常是系统的白底 Splash Screen 或高德白底骨架屏，且部分修改版包
            // 会在加载 native 库时（200~800ms）直接崩溃清空虚拟屏。等待冷启动稳定并确认
            // 虚拟屏任务仍存活后再揭开遮罩，彻底消除白屏闪现与崩溃后黑屏/透明空卡。
            long elapsed=SystemClock.elapsedRealtime()-activatedAtMs;
            long delay=Math.max(120L,1350L-elapsed);
            main.postDelayed(()->settleColdStart(epoch,initialFrame),delay);
        }
        void focusEmbeddedStackAsync(){
            // Keep Android 9 global window focus on UNI's host Activity so PhoneWindowManager
            // continues reading MainActivity's immersive flags instead of the virtual-display
            // navigation window (which otherwise reveals CarNavigationBar on Display 0).
            restoreHostFocusAsync();
        }
        void settleColdStart(int epoch,long initialFrame){
            if(disposed||epoch!=generation||!hostVisible||!requestedVisible||display==null)return;
            final int targetDisplay=display.getDisplay().getDisplayId();
            watchHandler.post(()->{
                DisplayProbe probe=probePackageDisplays(targetDisplay,pkg);
                if(probe.onTarget&&probe.targetStackId>=0){
                    lastStackId=probe.targetStackId;
                }
                main.post(()->{
                    if(disposed||epoch!=generation||!hostVisible||!requestedVisible||display==null)return;
                    if(!probe.onTarget){
                        handleTaskLost(epoch,probe.onDefault);
                        return;
                    }
                    sawTaskOnDisplay=true;
                    long produced=consumedFrames.get()-coldBaselineFrames;
                    // 高德白底/黑底启动骨架屏仅输出 1~3 帧，只有真正进入 GL 地图渲染后才会连续产帧。
                    // 同时确认目标栈处于可见态，避免虚拟屏空栈刷黑帧时误撤遮罩。
                    if(!probe.targetVisible||produced<5L){
                        main.postDelayed(()->settleColdStart(epoch,initialFrame),500L);
                        return;
                    }
                    coldLaunch=false;
                    markReady();
                });
            });
        }
        void markReady(){
            if(disposed)return;
            ready=true;surfaceBlank=false;phase="ready";reason="实时地图已连接";
            main.removeCallbacks(timeout);
            restoreHostFocusAsync();
            publish();
            scheduleHealthWatch();
        }
        void handleTaskLost(int epoch,boolean onDefaultDisplay){
            if(disposed||epoch!=generation)return;
            recoveringLoss=true;
            sawTaskOnDisplay=false;
            ready=false;
            surfaceBlank=true;
            awaitingFrame.set(true);
            if(onDefaultDisplay){
                if(hostVisible){
                    phase="loading";reason="正在恢复实时地图";publish();
                    main.postDelayed(()->{if(!disposed&&epoch==generation)activate();},250);
                }else{
                    publish();
                }
                return;
            }
            UniLog.w(LogTags.NAV,"检测到内嵌导航任务退出","id",id,"package",pkg);
            boolean shouldFailover=NavigationApps.recordCrashAndShouldFailover(pkg);
            if(shouldFailover){
                String replacement=apps().failoverFromUnstable(pkg);
                xyz.i4o.uni.launcher.LauncherRuntime.notifyNavigationFailover(activity);
                if(replacement.isEmpty()){
                    main.removeCallbacks(timeout);
                    main.removeCallbacks(healthTick);
                    phase="unavailable";
                    reason="导航应用启动异常，请重试或切换导航应用";
                    publish();
                }else{
                    phase="loading";
                    reason="正在切换可用地图";
                    publish();
                }
                return;
            }
            coldLaunch=true;
            phase="loading";
            reason="正在重新连接实时地图";
            publish();
            main.postDelayed(()->{if(!disposed&&epoch==generation)activate();},350);
        }
        int pixels(int logical){return Math.max(64,Math.min(1920,Math.round(logical*scale)));}

        /** 保持与物理屏幕完全一致的 densityDpi：高德 MainMapActivity 的 configChanges
         *  声明了 screenSize|smallestScreenSize|screenLayout 但未声明 density(0x1000)，
         *  若虚拟屏改变 DPI，切全屏/回桌面会触发 Activity 销毁重建并丢失正在进行的导航。 */
        int textureDensity(){
            return Math.max(72,activity.getResources().getDisplayMetrics().densityDpi);
        }

        void resize(int logicalWidth,int logicalHeight){
            int nextWidth=pixels(logicalWidth),nextHeight=pixels(logicalHeight);
            if(disposed||width==nextWidth&&height==nextHeight)return;
            cancelTouch();width=nextWidth;height=nextHeight;resizeCount++;
            texture.surfaceTexture().setDefaultBufferSize(width,height);
            display.resize(width,height,textureDensity());
            try{if(placeExistingTask()!=null)focusEmbeddedStackAsync();}catch(Exception|LinkageError ignored){}
            ready=false;awaitingFrame.set(true);phase="loading";reason="正在调整实时地图";publish();
            main.removeCallbacks(timeout);main.postDelayed(timeout,10000);
            scheduleHealthWatch();
        }
        void activate(){
            if(disposed||!hostVisible||!requestedVisible||display==null)return;
            try{
                String currentSelected=apps().selected();
                if(!pkg.equals(currentSelected)){
                    xyz.i4o.uni.launcher.LauncherRuntime.notifyNavigationFailover(activity);
                    return;
                }
                Intent intent=apps().displayIntent();if(intent==null)throw new IllegalStateException("Navigation app removed");
                int movesBefore=taskMoves;
                long baselineFrames=consumedFrames.get();
                coldBaselineFrames=baselineFrames;
                activatedAtMs=SystemClock.elapsedRealtime();
                recoveringLoss=false;
                ComponentName existing=placeExistingTask();
                boolean movedFromOtherDisplay=taskMoves>movesBefore;
                if(existing==null){
                    coldLaunch=true;
                    surfaceBlank=true;
                    sawTaskOnDisplay=false;
                    ActivityOptions options=ActivityOptions.makeBasic();options.setLaunchDisplayId(display.getDisplay().getDisplayId());
                    activity.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),options.toBundle());launchCount++;
                    ready=false;awaitingFrame.set(true);
                }else{
                    coldLaunch=false;
                    sawTaskOnDisplay=true;
                    if(movedFromOtherDisplay){
                        // Returning from fullscreen can leave the SurfaceTexture buffer stale or blank
                        // until the moved task draws a new frame on the virtual display.
                        texture.surfaceTexture().setDefaultBufferSize(width,height);
                        ready=false;surfaceBlank=true;awaitingFrame.set(true);
                        if(lastTaskId>=0){
                            try{
                                Object manager=Class.forName("android.app.ActivityManager").getMethod("getService").invoke(null);
                                ActivityOptions options=ActivityOptions.makeBasic();options.setLaunchDisplayId(display.getDisplay().getDisplayId());
                                java.lang.reflect.Method fromRecents=manager.getClass().getMethod("startActivityFromRecents",int.class,android.os.Bundle.class);
                                fromRecents.setAccessible(true);
                                fromRecents.invoke(manager,lastTaskId,options.toBundle());
                            }catch(Exception ignored){}
                        }
                    }
                    focusEmbeddedStackAsync();
                }
                heal.onActivated(SystemClock.uptimeMillis(),existing==null);
                startWatchdog();
                activationCount++;placementAttempts=0;int epoch=++generation;
                main.postDelayed(()->verifyPlacement(epoch),200);
                main.postDelayed(()->verifyFrameProgress(epoch,baselineFrames,0),1800);
                if(!ready){phase="loading";reason="正在载入实时地图";main.removeCallbacks(timeout);main.postDelayed(timeout,coldLaunch?15000:10000);}
                publish();
                scheduleHealthWatch();
            }catch(Exception|LinkageError error){surfaceBlank=true;phase="unavailable";reason="地图实时接入失败，请使用全屏入口";UniLog.w(LogTags.NAV,"Live display launch",error,"tag","UniMap");UniLog.fail(LogTags.NAV,"nav/map","id",id,"package",pkg,"reason","activate-failed");publish();}
        }
        void startWatchdog(){
            if(disposed||watchdogActive)return;
            watchdogActive=true;
            main.removeCallbacks(watchdog);
            main.postDelayed(watchdog,WATCHDOG_INTERVAL_MS);
        }
        void pauseWatchdog(){
            watchdogActive=false;
            main.removeCallbacks(watchdog);
            heal.onDeactivated();
            if(navGuard!=null)navGuard.disarm();
        }
        /** 权威判据：若导航应用有存活 task 但全都不在我们的 VirtualDisplay 上，说明画面已丢失。 */
        boolean isTaskOffDisplay(){
            if(display==null||display.getDisplay()==null)return false;
            int ourDisplayId=display.getDisplay().getDisplayId();
            try{
                Object manager=Class.forName("android.app.ActivityManager").getMethod("getService").invoke(null);
                java.lang.reflect.Method all=manager.getClass().getMethod("getAllStackInfos");all.setAccessible(true);
                List<?> stacks=(List<?>)all.invoke(manager);
                if(stacks==null)return false;
                boolean foundOnOurs=false,foundElsewhere=false;
                for(Object stack:stacks){
                    Class<?> type=stack.getClass();
                    int did=type.getField("displayId").getInt(stack);
                    String[] names=(String[])type.getField("taskNames").get(stack);
                    if(names==null)continue;
                    for(String name:names){
                        if(name!=null&&name.startsWith(pkg+"/")){
                            if(did==ourDisplayId)foundOnOurs=true;
                            else foundElsewhere=true;
                        }
                    }
                }
                return foundElsewhere&&!foundOnOurs;
            }catch(Throwable ignored){return false;}
        }
        /** 二级自愈：安全释放旧 VirtualDisplay 与纹理后干净重建，并把新 textureId 推给 Flutter。 */
        void rebuildDisplay(){
            if(disposed)return;
            cancelTouch();
            ready=false;awaitingFrame.set(true);phase="loading";reason="正在重建地图画布";
            int oldDisplayId=display!=null&&display.getDisplay()!=null?display.getDisplay().getDisplayId():Display.DEFAULT_DISPLAY;
            if(oldDisplayId!=Display.DEFAULT_DISPLAY)clearDisplayTasks(oldDisplayId);
            if(display!=null){try{display.release();}catch(Throwable ignored){}display=null;}
            if(surface!=null){try{surface.release();}catch(Throwable ignored){}surface=null;}
            if(texture!=null){try{texture.setOnFrameConsumedListener(null);texture.release();}catch(Throwable ignored){}texture=null;}
            inputForwarder=null;forwardEvent=null;
            try{
                createDisplay();
                publish();
                activate();
            }catch(Throwable e){
                phase="unavailable";reason="地图重建失败，请手动重试或全屏打开";
                UniLog.w(LogTags.NAV,"地图重建失败",e);
                publish();
            }
        }
        ComponentName placeExistingTask()throws Exception{
            Object manager=Class.forName("android.app.ActivityManager").getMethod("getService").invoke(null);
            java.lang.reflect.Method all=manager.getClass().getMethod("getAllStackInfos");all.setAccessible(true);
            int targetDisplay=display.getDisplay().getDisplayId();
            List<?> stacks=(List<?>)all.invoke(manager);
            for(Object stack:stacks){
                Class<?> type=stack.getClass();
                if(type.getField("displayId").getInt(stack)!=targetDisplay)continue;
                String[] names=(String[])type.getField("taskNames").get(stack);
                if(names==null)continue;
                int[] taskIds=(int[])type.getField("taskIds").get(stack);
                for(int i=0;i<names.length;i++){
                    String name=names[i];
                    if(name!=null&&name.startsWith(pkg+"/")){
                        int stackId=type.getField("stackId").getInt(stack);
                        lastStackId=stackId;
                        if(taskIds!=null&&i<taskIds.length)lastTaskId=taskIds[i];
                        android.graphics.Rect bounds=(android.graphics.Rect)type.getField("bounds").get(stack);
                        if(bounds!=null&&(bounds.width()!=width||bounds.height()!=height)){
                            java.lang.reflect.Method resizeStack=manager.getClass().getMethod("resizeStack",int.class,android.graphics.Rect.class,boolean.class,boolean.class,boolean.class,int.class);
                            resizeStack.setAccessible(true);
                            resizeStack.invoke(manager,stackId,new android.graphics.Rect(0,0,width,height),true,true,false,-1);
                        }
                        return ComponentName.unflattenFromString(name);
                    }
                }
            }
            for(Object stack:stacks){
                Class<?> type=stack.getClass();String[] names=(String[])type.getField("taskNames").get(stack);
                if(names==null)continue;
                int matchIndex=-1;
                for(int i=0;i<names.length;i++){
                    if(names[i]!=null&&names[i].startsWith(pkg+"/")){matchIndex=i;break;}
                }
                if(matchIndex<0)continue;
                int stackId=type.getField("stackId").getInt(stack);
                lastStackId=stackId;
                int[] taskIds=(int[])type.getField("taskIds").get(stack);
                if(taskIds!=null&&matchIndex<taskIds.length)lastTaskId=taskIds[matchIndex];
                if(names.length==1){
                    java.lang.reflect.Method move=manager.getClass().getMethod("moveStackToDisplay",int.class,int.class);move.setAccessible(true);
                    move.invoke(manager,stackId,targetDisplay);
                    taskMoves++;
                    // AMap keeps full-screen Activity bounds after moving back.
                    // Resize the stack before it draws, so the existing view tree
                    // relayouts without clearing the live texture.
                    java.lang.reflect.Method resizeStack=manager.getClass().getMethod("resizeStack",int.class,android.graphics.Rect.class,boolean.class,boolean.class,boolean.class,int.class);
                    resizeStack.setAccessible(true);
                    resizeStack.invoke(manager,stackId,new android.graphics.Rect(0,0,width,height),true,true,false,-1);
                    return ComponentName.unflattenFromString(names[matchIndex]);
                }
                if(taskIds!=null&&matchIndex<taskIds.length){
                    ActivityOptions options=ActivityOptions.makeBasic();options.setLaunchDisplayId(targetDisplay);
                    java.lang.reflect.Method fromRecents=manager.getClass().getMethod("startActivityFromRecents",int.class,android.os.Bundle.class);
                    fromRecents.setAccessible(true);
                    fromRecents.invoke(manager,taskIds[matchIndex],options.toBundle());
                    taskMoves++;
                    return ComponentName.unflattenFromString(names[matchIndex]);
                }
            }
            return null;
        }
        void verifyFrameProgress(int epoch,long baselineFrames,int attempt){
            if(disposed||epoch!=generation||!hostVisible||!requestedVisible||display==null)return;
            long minFrames=coldLaunch?5L:1L;
            if(consumedFrames.get()-baselineFrames>=minFrames){
                if(!ready&&!coldLaunch)markReady();
                return;
            }
            try{
                int targetDisplay=display.getDisplay().getDisplayId();
                texture.surfaceTexture().setDefaultBufferSize(width,height);
                ComponentName placed=placeExistingTask();
                if(placed!=null&&lastTaskId>=0){
                    // Wake a paused/stopped navigation Activity on the virtual display
                    // so its GL/SurfaceView resumes producing frames instead of staying black/white.
                    Object manager=Class.forName("android.app.ActivityManager").getMethod("getService").invoke(null);
                    ActivityOptions options=ActivityOptions.makeBasic();options.setLaunchDisplayId(targetDisplay);
                    java.lang.reflect.Method fromRecents=manager.getClass().getMethod("startActivityFromRecents",int.class,android.os.Bundle.class);
                    fromRecents.setAccessible(true);
                    fromRecents.invoke(manager,lastTaskId,options.toBundle());
                    focusEmbeddedStackAsync();
                }else if(placed==null){
                    handleTaskLost(epoch,false);
                    return;
                }
                if(attempt<2){
                    main.postDelayed(()->verifyFrameProgress(epoch,baselineFrames,attempt+1),2200);
                }
            }catch(Exception|LinkageError error){UniLog.w(LogTags.NAV,"Live map frame recovery",error,"tag","UniMap");}
        }
        void verifyPlacement(int epoch){
            if(disposed||epoch!=generation||!hostVisible||!requestedVisible)return;
            try{
                if(placeExistingTask()!=null){sawTaskOnDisplay=true;focusEmbeddedStackAsync();return;}
                if(++placementAttempts<20)main.postDelayed(()->verifyPlacement(epoch),250);
            }catch(Exception|LinkageError error){UniLog.w(LogTags.NAV,"Live map placement",error,"tag","UniMap");}
        }
        void touch(Object raw)throws Exception{
            if(disposed||!hostVisible||!requestedVisible||!(raw instanceof Map))return;
            Map<?,?> values=(Map<?,?>)raw;Object actionValue=values.get("action"),rawPointers=values.get("pointers");
            if(!(actionValue instanceof Number)||!(rawPointers instanceof List))throw new IllegalArgumentException("Invalid pointer event");
            int action=((Number)actionValue).intValue();
            if(action!=0&&action!=1&&action!=2&&action!=3&&action!=5&&action!=6)throw new IllegalArgumentException("Invalid pointer action");
            List<?> pointers=(List<?>)rawPointers;int count=pointers.size();
            if(count<1||count>10)throw new IllegalArgumentException("Invalid pointer count");
            int index=values.get("actionIndex") instanceof Number?((Number)values.get("actionIndex")).intValue():0;
            if(index<0||index>=count)throw new IllegalArgumentException("Invalid action index");
            MotionEvent.PointerProperties[] properties=new MotionEvent.PointerProperties[count];
            MotionEvent.PointerCoords[] coords=new MotionEvent.PointerCoords[count];HashSet<Integer> ids=new HashSet<>();
            for(int i=0;i<count;i++){
                if(!(pointers.get(i) instanceof Map))throw new IllegalArgumentException("Invalid pointer");
                Map<?,?> pointer=(Map<?,?>)pointers.get(i);Object identifier=pointer.get("id"),x=pointer.get("x"),y=pointer.get("y");
                if(!(identifier instanceof Number)||!(x instanceof Number)||!(y instanceof Number))throw new IllegalArgumentException("Invalid pointer coordinates");
                int pid=((Number)identifier).intValue();double px=((Number)x).doubleValue(),py=((Number)y).doubleValue();
                if(pid<0||pid>31||!ids.add(pid)||!Double.isFinite(px)||!Double.isFinite(py))throw new IllegalArgumentException("Invalid pointer coordinates");
                properties[i]=new MotionEvent.PointerProperties();properties[i].id=pid;properties[i].toolType=MotionEvent.TOOL_TYPE_FINGER;
                coords[i]=new MotionEvent.PointerCoords();coords[i].x=(float)(Math.max(0,Math.min(1,px))*width);coords[i].y=(float)(Math.max(0,Math.min(1,py))*height);coords[i].pressure=1;coords[i].size=1;
            }
            long now=SystemClock.uptimeMillis();if(action==0){downTime=now;pointerDown=true;}
            if(!pointerDown&&action!=0)return;
            final long eventDownTime=downTime;
            final int maskedAction=action|((action==5||action==6)?index<<MotionEvent.ACTION_POINTER_INDEX_SHIFT:0);
            if(action==1||action==3)pointerDown=false;
            SpectrumBridge.notifyMapTouch(pointerDown);
            MotionEvent event=MotionEvent.obtain(eventDownTime,now,maskedAction,count,properties,coords,0,0,1,1,0,0,InputDevice.SOURCE_TOUCHSCREEN,0);
            final boolean useShield=GlobalDockService.shouldUseTransitionShield(activity);
            final int wantVis=useShield?GlobalDockService.desiredTransitionGuardVisibility(activity):0;
            if(useShield&&action==MotionEvent.ACTION_DOWN){
                // RootWindowContainer.computeFocusedWindow scans the VirtualDisplay before Display 0.
                // Arming a pre-attached immersive overlay on the VirtualDisplay keeps
                // DisplayContent.findFocusedWindow off MainMapActivity even across setFocusedTask.
                if(navGuard!=null)navGuard.arm(550L,wantVis);
                GlobalDockService.armTransitionShield(550L);
            }else if(useShield&&(action==MotionEvent.ACTION_UP||action==MotionEvent.ACTION_CANCEL)){
                if(navGuard!=null)navGuard.arm(400L,wantVis);
                GlobalDockService.armTransitionShield(400L);
            }
            if(action==2){
                MotionEvent previous=pendingMove.getAndSet(event);
                if(previous!=null)previous.recycle();
                else inputHandler.post(drainMove);
            }else{
                final boolean awaitShield=useShield&&action==MotionEvent.ACTION_DOWN;
                final boolean reclaimFocus=action==MotionEvent.ACTION_DOWN
                        ||action==MotionEvent.ACTION_UP
                        ||action==MotionEvent.ACTION_CANCEL;
                final TransitionFocusGuard activeNavGuard=navGuard;
                inputHandler.post(()->{
                    drainMove.run();
                    if(awaitShield){
                        if(activeNavGuard==null||!activeNavGuard.awaitFocus(140L)){
                            GlobalDockService.awaitTransitionShieldFocus(140L);
                        }
                    }
                    try{
                        if(!disposed&&forwardEvent!=null&&inputForwarder!=null){
                            forwardEvent.invoke(inputForwarder,event);
                        }
                    }catch(Exception ignored){}finally{event.recycle();}
                    if(reclaimFocus){
                        restoreHostFocusAfter(0L);
                        restoreHostFocusAfter(50L);
                        restoreHostFocusAfter(160L);
                    }
                });
            }
        }
        void cancelTouch(){
            if(!pointerDown)return;
            pointerDown=false;
            SpectrumBridge.notifyMapTouch(false);
            if(GlobalDockService.shouldUseTransitionShield(activity)){
                int wantVis=GlobalDockService.desiredTransitionGuardVisibility(activity);
                if(navGuard!=null)navGuard.arm(300L,wantVis);
                GlobalDockService.armTransitionShield(300L);
            }
            final long cancelDownTime=downTime;
            final long now=SystemClock.uptimeMillis();
            inputHandler.post(()->{
                MotionEvent stale=pendingMove.getAndSet(null);
                if(stale!=null)stale.recycle();
                if(forwardEvent==null||inputForwarder==null)return;
                MotionEvent event=MotionEvent.obtain(cancelDownTime,now,MotionEvent.ACTION_CANCEL,0,0,0);event.setSource(InputDevice.SOURCE_TOUCHSCREEN);
                try{forwardEvent.invoke(inputForwarder,event);}catch(Exception ignored){}finally{event.recycle();}
                restoreHostFocusAfter(30L);
            });
        }
        void close(){
            if(disposed)return;
            pauseWatchdog();
            cancelTouch();
            disposed=true;
            generation++;
            main.removeCallbacks(timeout);
            main.removeCallbacks(healthTick);
            channel.setMethodCallHandler(null);
            MotionEvent stale=pendingMove.getAndSet(null);
            if(stale!=null)stale.recycle();
            int displayId=display!=null&&display.getDisplay()!=null?display.getDisplay().getDisplayId():Display.DEFAULT_DISPLAY;
            if(navGuard!=null){navGuard.detach();navGuard=null;}
            if(displayId!=Display.DEFAULT_DISPLAY)clearDisplayTasks(displayId);
            if(display!=null){try{display.release();}catch(Throwable ignored){}display=null;}
            if(surface!=null){try{surface.release();}catch(Throwable ignored){}surface=null;}
            if(texture!=null){try{texture.setOnFrameConsumedListener(null);texture.release();texture=null;}catch(Throwable ignored){}texture=null;}
            inputForwarder=null;forwardEvent=null;
        }
    }

    private static void clearDisplayTasks(int displayId){
        if(displayId==Display.DEFAULT_DISPLAY)return;
        try{
            Object manager=Class.forName("android.app.ActivityManager").getMethod("getService").invoke(null);
            java.lang.reflect.Method all=manager.getClass().getMethod("getAllStackInfos");all.setAccessible(true);
            List<?> stacks=(List<?>)all.invoke(manager);
            if(stacks==null)return;
            java.lang.reflect.Method removeTask=Class.forName("android.app.IActivityManager").getMethod("removeTask",int.class);
            removeTask.setAccessible(true);
            for(Object stack:stacks){
                Class<?> type=stack.getClass();
                if(type.getField("displayId").getInt(stack)!=displayId)continue;
                int[] taskIds=(int[])type.getField("taskIds").get(stack);
                if(taskIds!=null){
                    for(int taskId:taskIds){
                        try{removeTask.invoke(manager,taskId);}catch(Throwable ignored){}
                    }
                }
            }
        }catch(Throwable ignored){}
    }
}
