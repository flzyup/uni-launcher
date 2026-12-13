package xyz.i4o.uni.launcher;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.res.Configuration;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.widget.Toast;
import java.util.HashSet;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import org.json.JSONObject;
import org.json.JSONArray;
import xyz.i4o.uni.launcher.core.AutomationEngine;
import xyz.i4o.uni.launcher.core.AutomationRule;
import xyz.i4o.uni.launcher.core.ClimateState;
import xyz.i4o.uni.launcher.core.CommandPolicy;
import xyz.i4o.uni.launcher.core.SteeringKeyPolicy;
import xyz.i4o.uni.launcher.core.SimulationMode;
import xyz.i4o.uni.launcher.integration.*;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;
import xyz.i4o.uni.launcher.overlay.OemRecentsSuppressor;

/** One Application-scoped native data source for all Flutter engines.
 * Adapter access and listener delivery are serialized on Android's main thread.
 */
public final class LauncherRuntime {
    private static volatile LauncherRuntime instance;
    private static final Handler main=new Handler(Looper.getMainLooper());
    /** Upper bound of telemetry packets per second; 80ms is faster than a frame
     * budget but slow enough that a burst of source callbacks costs one rebuild. */
    private static final long PUBLISH_INTERVAL_MS=80;
    /** 快照节流诊断用：当前发布间隔（毫秒）。合并上游后 MainActivity 里还在读它。 */
    long publishInterval(){return PUBLISH_INTERVAL_MS;}
    private final Context context;
    private final SharedPreferences prefs;
    private final AppRepository apps;
    private final OfficialCatalog catalog;
    private final MediaAdapter media;
    private final VehicleTelemetry vehicle;
    private final NavigationApps navigation;
    private final AmapTrafficLightAdapter trafficLights;
    private final OfficialWeatherAdapter weather;
    private final SystemStatusAdapter systemStatus;
    private final SystemCalendarAdapter calendar;
    private final SystemSettingsRepository systemSettings;
    private final NavigationAudioAdapter navigationAudio;
    private final LanTransfer transfer;
    private final QuarkPan quark;
    private final StorageCleaner cleaner;
    private final DebugBridge debugBridge;
    /** 开机自启动计划：锚定开机秒数，进程内每计划只启动一次。 */
    private final BootLaunch bootLaunch;
    private final WirelessAdb wirelessAdb;
    private final EmulatorLocation simulationLocation;
    private final DayNightAdapter dayNight;
    private final OemWindowController windows;
    private final HotspotController hotspot;
    private final AutomationManager automation;
    /**
     * 需要 Activity 才能弹系统权限框的能力。面板窗口没有 Activity，统一借用主窗口。
     * 没接上（例如只有底栏在跑）时清理器自己降级，不会卡住。
     */
    public interface PermissionHost { void requestStoragePermission(); }
    private volatile PermissionHost permissionHost;

    public void attachPermissionHost(PermissionHost host){permissionHost=host;}
    private final ClimateState simulator=new ClimateState();
    private final Map<Object,Runnable> listeners=new IdentityHashMap<>();
    private JSONArray installed;
    private boolean homeVisible;
    private boolean desktopContent=true;
    private boolean demoPlaying=true;
    private boolean bootAutoPlayScheduled;
    /** 每个窗口的静态分组游标：图标、布局、媒体资源、设置目录各自独立，
     *  只补发发生变化的部分，不再因为一首歌或一次布局保存重发全部图标。 */
    public static final class StaticCursor {
        public int apps=-1, design=-1, media=-1, settings=-1;
        /** 已经拿到的 apps 组是否带图标；只拿过 package/label 投影时为 false。 */
        public boolean icons;
        public String projectedSource="";
        void reset(){apps=design=media=settings=-1;icons=false;projectedSource="";}
    }
    private int appsRevision=0, designRevision=0, mediaRevision=0, settingsRevision=0;
    private String designFingerprint="", mediaFingerprint="";
    private boolean inDeliver;
    private TurnSnapshot activeTurn;

    private static final class TurnSnapshot {
        JSONObject climate, telemetry, systemStatus, weather, calendar, navigation,
            integrationPreferences, debugBridge, vehicleMemory, bootLaunch,
            wirelessAdb, trafficLights, fullMedia, strippedMedia, appNames,
            transfer, quark, cleaner, dayNight, windows, hotspot, keyEnhancement,
            automation, homeDoubleTap;
        String design, projectedKey;
        JSONArray projectedApps;
        boolean demo, mediaDemo, hideNavigation, globalNavigation, globalNavigationGranted, dark;
    }
    private final Runnable appsRefreshTask=()->refreshAppsInBackground();
    private boolean appsRefreshQueued;
    private final java.util.concurrent.atomic.AtomicInteger appsRefreshGeneration=new java.util.concurrent.atomic.AtomicInteger();
    private boolean publishScheduled;
    private long publishedAt;
    private int demoTrack;
    private long demoPositionMs,demoSampleAt=android.os.SystemClock.elapsedRealtime();
    private final BroadcastReceiver packages=new BroadcastReceiver(){
        @Override public void onReceive(Context c,Intent i){
            scheduleAppsRefresh();
            homeAppsCache=null;homeAppsCacheAt=0;
            wirelessAdb.onPackagesChanged();
            new Thread(()->{systemSettings.refresh();main.post(()->{settingsRevision++;trafficLights.navigationChanged();publish();});},"uni-packages").start();
        }
    };

    /** 桌面应用列表每包都进 integrationPreferences，但只有装/卸载才会变。
     *  queryIntentActivities 是一次 system_server IPC，820A 上单次数毫秒，是主线程
     *  快照里最贵的一项之一；按 30 秒复用，包变更广播精确失效。 */
    private static final long HOME_APPS_CACHE_MS=30000;
    private JSONArray homeAppsCache;private long homeAppsCacheAt;
    private JSONArray homeAppsSnapshot(){
        long now=android.os.SystemClock.elapsedRealtime();
        if(homeAppsCache!=null&&now-homeAppsCacheAt<HOME_APPS_CACHE_MS)return homeAppsCache;
        homeAppsCache=installedHomeApps(context);homeAppsCacheAt=now;return homeAppsCache;
    }

    /** 最近一轮 obtainTurnSnapshot 里 ≥3 ms 的分段；慢包日志带上它，主线程时间花在哪一段一眼可见。 */
    private final StringBuilder turnSections=new StringBuilder();
    public String lastTurnSections(){return turnSections.toString();}
    private long markTurn(String section,long since){
        long now=android.os.SystemClock.elapsedRealtimeNanos();
        long ms=(now-since)/1000000L;
        if(ms>=3)turnSections.append(' ').append(section).append('=').append(ms);
        return now;
    }

    public static LauncherRuntime get(Context context){
        LauncherRuntime current=instance;
        if(current!=null)return current;
        Context application=context.getApplicationContext();
        if(application==null)throw new IllegalArgumentException("Application context required");
        return onMain(()->{
            if(instance==null)instance=new LauncherRuntime(application);
            return instance;
        });
    }

    private LauncherRuntime(Context application){
        long traceStart=android.os.SystemClock.uptimeMillis();
        context=application;
        prefs=context.getSharedPreferences("launcher",Context.MODE_PRIVATE);
        // Only initialize a brand-new install; upgrades retain explicit preferences.
        if(prefs.getAll().isEmpty())prefs.edit().putBoolean("globalDockEnabled",true).apply();
        if(!prefs.contains("demo"))prefs.edit().putBoolean("demo",EmulatorLocation.supported())
            .putString("simulationMode",EmulatorLocation.supported()?"highFidelity":"live").apply();
        simulationLocation=new EmulatorLocation(context,prefs,this::publish);
        simulationLocation.configure(simulationMode().mockLocation);
        long afterPrefs=android.os.SystemClock.uptimeMillis();
        apps=new AppRepository(context);catalog=new OfficialCatalog(context);
        bootLaunch=new BootLaunch(context,prefs,apps,main,this::publish);
        wirelessAdb=new WirelessAdb(context,prefs,main,this::publish);
        dayNight=new DayNightAdapter(context,prefs,this::publish);
        windows=new OemWindowController(context,this::publish);
        hotspot=new HotspotController(context,prefs,this::publish);
        automation=new AutomationManager(prefs,main,this::publish);
        OemRecentsSuppressor.restoreIfNeeded(context,prefs);
        MainActivity.syncOemRecentsSuppression(context);
        OemKeyRuntime.ensureDynamicRegistered(context);
        long afterRepos=android.os.SystemClock.uptimeMillis();
        vehicle=new VehicleTelemetry(context,this::publishImmediate);navigation=new NavigationApps(context,prefs);
        long afterTelemetry=android.os.SystemClock.uptimeMillis();
        trafficLights=new AmapTrafficLightAdapter(context,navigation::selected,this::publish);
        navigation.onChanged=()->main.post(()->{trafficLights.navigationChanged();publish();});
        media=new MediaAdapter(context,this::publish);weather=new OfficialWeatherAdapter(context,this::publish);systemStatus=new SystemStatusAdapter(context,this::publish);calendar=new SystemCalendarAdapter(context,this::publish);
        long afterAdapters=android.os.SystemClock.uptimeMillis();
        systemSettings=new SystemSettingsRepository(context);navigationAudio=new NavigationAudioAdapter(context);
        transfer=new LanTransfer(context,this::publish);
        quark=new QuarkPan(context,this::publish);transfer.attach(quark);
        // 清理器只持有 Application 上下文和自己的后台线程；主窗口与面板窗口共用一份。
        cleaner=new StorageCleaner(context,this::publish);
        // 夸克会话落盘在 filesDir/quark/session.json，读盘与静默刷新都推后到首帧之后。
        main.postDelayed(()->new Thread(quark::restore,"uni-quark-restore").start(),2500);
        debugBridge=new DebugBridge(context,prefs,this::publish);
        main.postDelayed(debugBridge::startup,3000);
        long afterSettings=android.os.SystemClock.uptimeMillis();
        // setPreferredPackage() starts MediaAdapter; defer it until the first owner.
        // 应用列表在后台构建，第一帧不被图标扫描/压缩阻塞；完成后主线程替换并补发。
        installed=new JSONArray();
        refreshAppsInBackground();
        long afterApps=android.os.SystemClock.uptimeMillis();
        // 分段耗时必须落盘：冷启动慢的时候，诊断包里要能直接看出是哪一段。
        UniLog.i(LogTags.APP,"运行时构建分段",
            "prefsMs",(afterPrefs-traceStart),
            "reposMs",(afterRepos-afterPrefs),
            "telemetryMs",(afterTelemetry-afterRepos),
            "adaptersMs",(afterAdapters-afterTelemetry),
            "settingsMs",(afterSettings-afterAdapters),
            "appsMs",(afterApps-afterSettings),
            "runtimeMs",(afterApps-traceStart));
        IntentFilter filter=new IntentFilter();
        filter.addAction(Intent.ACTION_PACKAGE_ADDED);filter.addAction(Intent.ACTION_PACKAGE_REMOVED);filter.addAction(Intent.ACTION_PACKAGE_CHANGED);filter.addDataScheme("package");
        // One Application-lifetime package receiver/cache, independent of windows.
        context.registerReceiver(packages,filter);
        // The settings catalogue and the OEM audio probe are only needed by the
        // settings panel; warm them after the first frame, then publish so the
        // catalog reaches the window without ever blocking the bootstrap snapshot.
        new android.os.Handler(android.os.Looper.getMainLooper()).postDelayed(
            ()->new Thread(()->{systemSettings.prewarm();navigationAudio.prewarm();main.post(()->{settingsRevision++;publish();});},"uni-warmup").start(),
            1500);
        UniLog.i(LogTags.APP,"运行时就绪",
            "elapsedMs",(android.os.SystemClock.uptimeMillis()-traceStart));
    }

    public SharedPreferences prefs(){return prefs;}

    /** 内嵌导航在连续崩溃后自动切换候选包时，刷新运行时导航快照与红绿灯监听。 */
    public static void notifyNavigationFailover(Context context){
        LauncherRuntime current=instance;
        if(current==null&&context!=null){
            try{current=get(context);}catch(Throwable ignored){}
        }
        final LauncherRuntime target=current;
        if(target==null)return;
        main.post(()->{
            target.navigation.invalidateAuto();
            target.trafficLights.navigationChanged();
            target.publish();
        });
    }

    /**
     * Live subsystem states for the diagnostic package.
     *
     * <p>Read-only: it must never write to the head unit. The vehicle adapter
     * is only asked for what it already cached, so exporting a package cannot
     * change the car state.
     *
     * <p>Every section is guarded on its own: one broken adapter must not hide
     * the state of the others, and a failing read is reported instead of
     * silently producing an empty section.
     *
     * <p>The read runs on the main thread, like the regular snapshot does.
     * The export happens on a background thread, and the adapter snapshots
     * touch binder-backed state (the media controller, the vehicle reader);
     * reading them off the main thread would race with the normal publish
     * path.
     *
     * <p>The wait is bounded: the export must never hang because the main
     * thread is busy. A timeout is reported as a note instead.
     */
    public String describeAdapters(){
        if(Looper.myLooper()==Looper.getMainLooper())return describeAdaptersOnMain();
        FutureTask<String> task=new FutureTask<>(this::describeAdaptersOnMain);
        if(!main.post(task))return "(主线程不可用，无法读取子系统状态)\n";
        try{return task.get(2,TimeUnit.SECONDS);}
        catch(TimeoutException e){task.cancel(true);return "(读取子系统状态超时：主线程繁忙)\n";}
        catch(InterruptedException e){Thread.currentThread().interrupt();return "(读取子系统状态被中断)\n";}
        catch(ExecutionException e){return "(读取子系统状态失败: "+e.getCause()+")\n";}
    }

    private String describeAdaptersOnMain(){
        StringBuilder sb=new StringBuilder();
        section(sb,"车辆",()->vehicle.snapshot());
        section(sb,"媒体",()->media.snapshot());
        section(sb,"导航",()->navigation.snapshot());
        section(sb,"红绿灯",()->trafficLights.snapshot());
        section(sb,"天气",()->weather.snapshot());
        section(sb,"系统状态",()->systemStatus.snapshot());
        section(sb,"日历",()->calendar.snapshot());
        section(sb,"局域网传输",()->transfer.snapshot());
        section(sb,"调试桥",()->debugBridge.snapshot());
        section(sb,"日夜联动",()->dayNight.snapshot());
        section(sb,"车窗",()->windows.snapshot(simulationMode().vehicleDemo));
        section(sb,"热点",()->hotspot.snapshot());
        section(sb,"按键增强",()->OemKeyRuntime.snapshot(prefs));
        section(sb,"自动任务",()->automation.snapshot());
        return sb.toString();
    }

    /** One labelled snapshot section; a failing read is reported, not swallowed. */
    private static void section(StringBuilder sb,String label,Supplier snapshot){
        sb.append(label).append(": ");
        try{sb.append(String.valueOf(snapshot.get()));}
        catch(Throwable t){sb.append("读取失败: ").append(t.getMessage()==null?t.getClass().getSimpleName():t.getMessage());}
        sb.append('\n');
    }

    /** A snapshot supplier that may fail; the section reports the failure. */
    private interface Supplier{Object get() throws Exception;}

    /**
     * Live subsystem states, or a note when the runtime was never created.
     *
     * <p>The diagnostic package can be exported before the launcher window
     * exists (for example from the boot receiver); in that case there is
     * nothing to describe and the caller gets an explicit line.
     */
    public static String describeAdaptersIfAlive(Context context){
        LauncherRuntime current=instance;
        if(current==null)return "(运行时尚未创建，无子系统状态)\n";
        try{return current.describeAdapters();}
        catch(Throwable t){return "(读取子系统状态失败: "+t.getMessage()+")\n";}
    }
    public static JSONArray installedHomeApps(Context context){
        JSONArray array=new JSONArray();
        if(context==null)return array;
        try{
            PackageManager pm=context.getPackageManager();
            Intent homeIntent=new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME);
            List<ResolveInfo> resolves=pm.queryIntentActivities(homeIntent,PackageManager.MATCH_ALL);
            if(resolves==null||resolves.isEmpty()){
                resolves=pm.queryIntentActivities(homeIntent,PackageManager.MATCH_DEFAULT_ONLY);
            }
            if(resolves==null||resolves.isEmpty()){
                resolves=pm.queryIntentActivities(homeIntent,0);
            }
            Set<String> seen=new HashSet<>();
            boolean hasEcarx=false, hasUni=false;
            String myPkg=context.getPackageName();
            if(resolves!=null){
                for(ResolveInfo ri:resolves){
                    if(ri.activityInfo!=null&&ri.activityInfo.packageName!=null){
                        if(ri.priority<0)continue;
                        String pkg=ri.activityInfo.packageName;
                        if("com.android.settings".equals(pkg)||pkg.endsWith(".fallbackhome"))continue;
                        if(ri.activityInfo.name!=null&&ri.activityInfo.name.endsWith(".FallbackHome"))continue;
                        if(!seen.add(pkg))continue;
                        if("ecarx.launcher3".equals(pkg))hasEcarx=true;
                        if(myPkg.equals(pkg))hasUni=true;
                        CharSequence labelSeq=ri.loadLabel(pm);
                        String label=labelSeq!=null?labelSeq.toString().trim():"";
                        if(label.isEmpty())label=pkg;
                        if("ecarx.launcher3".equals(pkg)&&!label.contains("原车")){
                            label="原车系统桌面 ("+label+")";
                        }
                        JSONObject item=new JSONObject();
                        item.put("package",pkg);
                        item.put("label",myPkg.equals(pkg)?label+" (当前应用)":label);
                        item.put("isUni",myPkg.equals(pkg));
                        array.put(item);
                    }
                }
            }
            if(!hasUni){
                JSONObject item=new JSONObject();
                item.put("package",myPkg);
                item.put("label","UNI 桌面 (当前应用)");
                item.put("isUni",true);
                array.put(item);
            }
            if(!hasEcarx){
                try{
                    pm.getPackageInfo("ecarx.launcher3",0);
                    JSONObject item=new JSONObject();
                    item.put("package","ecarx.launcher3");
                    item.put("label","原车系统桌面");
                    item.put("isUni",false);
                    array.put(item);
                }catch(Throwable ignored){}
            }
        }catch(Throwable e){
            UniLog.w(LogTags.APP,"获取已安装桌面失败",e);
        }
        return array;
    }

    /** 普通快照：按游标只补发变化的分组，不携带设置目录（Dock/面板用）。 */
    public JSONObject snapshot(StaticCursor cursor){return onMain(()->buildSnapshot(cursor,false,false));}

    /**
     * Dock/面板快照。
     *
     * <p>{@code includeApps} 为 false 时可以连图标分组都不发：底栏本身只画媒体
     * 和空调，把几百个图标的 base64 解码进常驻内存是纯支出。只有真的会列应用的
     * 页面（全部应用、导航选择、播放器选择）才要它，那时游标会让下一包整组补上。
     */
    public JSONObject snapshot(StaticCursor cursor,boolean includeApps){
        return onMain(()->buildSnapshot(cursor,false,includeApps));
    }

    /** 主窗口快照：除分组增量外，设置目录预热完成后也按游标补发一次。 */
    public JSONObject snapshotWithSettings(StaticCursor cursor){return onMain(()->buildSnapshot(cursor,true,true));}

    /**
     * 首帧快速通道：只读偏好里的外观和布局，不构造任何适配器快照。
     *
     * <p>窗口第一帧只需要主题与卡片；车辆、媒体、天气这些要等适配器就绪的内容
     * 晚一包没关系。把它们挡在首帧之外，白屏时间才只跟一次 prefs 读有关。
     */
    public JSONObject prelude(){
        JSONObject packet=new JSONObject();
        try{
            packet.put("savedDesign",prefs.getString("savedDesign",""))
                .put("appNames",storedAppNames())
                // 「开机进入：上次停留」要用的那一页。放在 prelude 里是因为
                // 页码必须在第一帧之前定下来，晚一包就会先画第 1 页再跳。
                .put("lastDesktopPage",lastDesktopPage())
                .put("dark",dayNight.isNight());
        }catch(Exception ignored){}
        return packet;
    }

    /** 上次停留的页（默认 -1 负一屏）。 */
    public int lastDesktopPage(){
        return prefs.getInt("lastDesktopPage",-1);
    }

    /**
     * 记住停留页。只由 `desktopPage` 这条轻量通道调用：那条通道每次都走，
     * 而 `saveDesign` 会回灌一整份快照，不能挂在每次翻页上。
     */
    public void rememberDesktopPage(int page){
        if(page<-1||page>19)return;
        if(prefs.contains("lastDesktopPage")&&prefs.getInt("lastDesktopPage",-1)==page)return;
        prefs.edit().putInt("lastDesktopPage",page).apply();
    }

    /** 全局底栏是否配置了独立的快捷应用（有配置时给底栏同步应用列表以显示图标）。 */
    public boolean hasDockShortcutApps(){
        return dockShortcutList().length()>0;
    }

    public boolean saveDesign(String raw){return onMain(()->saveDesignOnMain(raw));}
    /** 负一屏「在线音乐」：回到在线通道并续播上次的播放器，不弹选单。 */
    public boolean resumeOnlineMedia(){
        boolean resumed=media.resumeOnlineSource();
        publish();
        return resumed;
    }

    /**
     * Sample the media block for a surface that lives outside the launcher window.
     *
     * <p>{@code MainActivity.publish()} deliberately skips snapshot construction when no Flutter
     * sink is attached, which is correct for the launcher and wrong for the lyric cast: the cast
     * window sits on another display while the user is in the music app, so its only source of
     * lyric state would go silent exactly when it matters. This entry point reads the media
     * block alone — no app scan, no settings catalogue — and, if the adapter was stopped when the
     * last listener went away, restarts it first.
     */
    public void pumpMediaCast(){
        onMain(()->{
            try{
                if(!media.started())media.start();
                media.snapshot();
            }catch(RuntimeException|LinkageError ignored){
                // A media service that died mid-read must not take the cast feed down with it.
            }
            return null;
        });
    }

    /** Release the media subscription the cast feed started, when casting is switched off. */
    public void releaseMediaCast(){
        onMain(()->{
            if(listeners.isEmpty()&&media.started())media.stop();
            return null;
        });
    }

    /** true means recognized, including input rejected by the original gates. */
    public boolean handle(JSONObject request)throws Exception{return callOnMain(()->handleOnMain(request));}

    private long demoPosition(){return demoPositionMs+(demoPlaying?Math.max(0,android.os.SystemClock.elapsedRealtime()-demoSampleAt):0);}
    private SimulationMode simulationMode(){return SimulationMode.resolve(prefs.getString("simulationMode",""),prefs.getBoolean("demo",false),EmulatorLocation.supported());}
    private TurnSnapshot obtainTurnSnapshot(){
        if(inDeliver&&activeTurn!=null)return activeTurn;
        TurnSnapshot t=new TurnSnapshot();
        try{
            turnSections.setLength(0);
            long s=android.os.SystemClock.elapsedRealtimeNanos();
            SimulationMode mode=simulationMode();t.demo=mode.vehicleDemo;t.mediaDemo=mode.mediaDemo;
            t.hideNavigation=prefs.getBoolean("hideNavigation",false);
            t.globalNavigation=prefs.getBoolean("globalNavigation",false);
            t.globalNavigationGranted=context.checkSelfPermission("android.permission.WRITE_SECURE_SETTINGS")==android.content.pm.PackageManager.PERMISSION_GRANTED;
            t.dayNight=dayNight.snapshot();
            t.dark=t.dayNight.optBoolean("night",false);
            s=markTurn("dayNight",s);
            JSONObject climate=new JSONObject().put("left",simulator.left).put("right",simulator.right).put("fan",simulator.fan).put("power",simulator.power)
                .put("auto",simulator.auto).put("ac",simulator.ac).put("sync",simulator.sync).put("recirc",simulator.recirc).put("blowing",simulator.blowing)
                .put("driverHeat",simulator.driverHeat).put("driverVent",simulator.driverVent).put("passengerHeat",simulator.passengerHeat);
            t.telemetry=t.demo?SimulatorTelemetry.snapshot(climate):vehicle.snapshot();
            if(!t.demo)climate=t.telemetry.optJSONObject("climate")==null?new JSONObject():t.telemetry.getJSONObject("climate");
            t.climate=climate;
            s=markTurn("vehicle",s);
            t.systemStatus=systemStatus.snapshot();
            s=markTurn("system",s);
            t.weather=weather.snapshot();
            s=markTurn("weather",s);
            t.calendar=calendar.snapshot();
            s=markTurn("calendar",s);
            t.navigation=navigation.snapshot();
            s=markTurn("navigation",s);
            String homeTarget=prefs.getString("homeKeyTarget",context.getPackageName());
            if("uni".equals(homeTarget))homeTarget=context.getPackageName();
            else if("oem".equals(homeTarget))homeTarget="ecarx.launcher3";
            t.integrationPreferences=new JSONObject()
                .put("mediaPackage",prefs.getString("mediaPackage","auto"))
                .put("mapTextureScale",prefs.getBoolean("mapTextureScale",false))
                .put("navigationCardTitleHidden",prefs.getBoolean("navigationCardTitleHidden",true))
                .put("autoPlayMusic",prefs.getBoolean("autoPlayMusic",false))
                .put("steeringKeysEnabled",prefs.getBoolean("steeringKeysEnabled",true))
                .put("uiSoundEnabled",prefs.getBoolean("uiSoundEnabled",true))
                .put("instrumentSyncEnabled",prefs.getBoolean("instrumentSyncEnabled",true))
                .put("dimClusterEnabled",prefs.getBoolean("dimClusterEnabled",false))
                .put("bootAutostart",prefs.getBoolean("bootAutostart",true))
                .put("homeKeyTarget",homeTarget)
                .put("homeApps",homeAppsSnapshot());
            s=markTurn("homeApps",s);
            t.debugBridge=debugBridge.snapshot();
            JSONObject memory=new JSONObject();
            try{
                memory.put("driveModeEnabled",prefs.getBoolean("memoryDriveModeEnabled",false))
                    .put("driveMode",prefs.getString("memoryDriveMode",""))
                    .put("startStopEnabled",prefs.getBoolean("memoryStartStopEnabled",false))
                    .put("startStop",prefs.getBoolean("memoryStartStop",true))
                    .put("driveModes",new JSONArray(java.util.Arrays.asList(CommandPolicy.DRIVE_MODES)))
                    .put("demo",t.demo);
            }catch(Exception ignored){}
            t.vehicleMemory=memory;
            t.bootLaunch=bootLaunch.snapshot();
            t.wirelessAdb=wirelessAdb.snapshot();
            t.trafficLights=trafficLights.snapshot();
            t.fullMedia=t.mediaDemo?demoMedia():media.snapshot().put("preferredPackage",prefs.getString("mediaPackage","auto"));
            t.strippedMedia=stripMediaPayload(t.fullMedia);
            s=markTurn("services+media",s);
            t.appNames=storedAppNames();
            t.design=prefs.getString("savedDesign","");
            trackDesign(t.design,t.appNames);
            trackMedia(t.fullMedia);
            t.projectedKey=t.fullMedia.optString("source")+"|"+prefs.getString("mediaPackage","auto")+"|"+dockShortcutKey();
            s=markTurn("design",s);
            t.transfer=transfer.snapshot();
            t.quark=quark.snapshot();
            t.cleaner=cleaner.snapshot();
            t.windows=windows.snapshot(t.demo);
            t.hotspot=hotspot.snapshot();
            t.keyEnhancement=OemKeyRuntime.snapshot(prefs);
            t.automation=automation.snapshot();
            t.homeDoubleTap=new JSONObject()
                .put("enabled",prefs.getBoolean("homeDoubleRecents",true))
                .put("suppressOem",prefs.getBoolean("homeSuppressOemRecents",false))
                .put("suppressStatus",OemRecentsSuppressor.statusText())
                .put("lastEvent",MainActivity.lastHomeEvent())
                .put("lastEventAtMs",MainActivity.lastHomeEventAtMs());
            automation.tick(buildAutomationSnapshot(t),this::executeAutomationRule);
            markTurn("misc",s);
        }catch(Exception e){UniLog.e(LogTags.APP,"快照构建失败",e);}
        if(inDeliver)activeTurn=t;
        return t;
    }

    /**
     * 启动窗口底色：上次外观真实的画布色。
     *
     * <p>窗口在进程启动时就被系统画出来了，那一段只能靠资源兜底；这时读到的必须是
     * 上次保存的画布色，而不是浅色主题的纯白 —— 否则深色外观的用户每次冷启动都要
     * 先看一帧白。缓存不存在（全新安装）才退回资源里的深色。
     */
    static int bootCanvasArgb(Context context){
        SharedPreferences sp=context.getSharedPreferences("launcher",Context.MODE_PRIVATE);
        int cached=sp.getInt("bootCanvasArgb",0);
        if(cached!=0)return cached;
        return context.getColor(R.color.uni_boot_canvas);
    }

    /** 从 savedDesign 里推出画布色：判断顺序照抄 Dart 的 Appearance.isDark。 */
    private static int designCanvasArgb(JSONObject preferences,boolean systemDark){
        String style=preferences.optString("themeStyle","classic");
        if("nocturne".equals(style))return 0xFF050607;
        String mode=preferences.optString("mode","system");
        boolean dark;
        if("dark".equals(mode))dark=true;
        else if("light".equals(mode))dark=false;
        else dark=systemDark;
        if("blueGlass".equals(style))return dark?0xFF07111F:0xFFE8EEF5;
        return dark?0xFF0E1920:0xFFE1ECE7;
    }
    private static JSONObject stripMediaPayload(JSONObject full){
        JSONObject copy=new JSONObject();
        if(full==null)return copy;
        java.util.Iterator<String> keys=full.keys();
        while(keys.hasNext()){
            String k=keys.next();
            if("artwork".equals(k)||"lyrics".equals(k)||"lyricTimeline".equals(k)
                ||"lyricTimelineLabel".equals(k)||"lyricTimelineWords".equals(k))continue;
            try{copy.put(k,full.opt(k));}catch(Exception ignored){}
        }
        return copy;
    }

    private JSONObject buildSnapshot(StaticCursor cursor, boolean includeSettings, boolean includeApps){
        JSONObject state=new JSONObject();try{
            TurnSnapshot t=obtainTurnSnapshot();
            state.put("systemStatus",t.systemStatus).put("weather",t.weather).put("calendar",t.calendar).put("navigation",t.navigation).put("integrationPreferences",t.integrationPreferences);
            state.put("debugBridge",t.debugBridge);
            state.put("demo",t.demo).put("mediaDemo",t.mediaDemo).put("simulationMode",simulationMode().key)
                .put("simulation",simulationLocation.snapshot()).put("hideNavigation",t.hideNavigation)
                .put("globalNavigation",t.globalNavigation)
                .put("globalNavigationGranted",t.globalNavigationGranted)
                .put("dark",t.dark)
                .put("climate",t.climate).put("vehicle",t.telemetry).put("version",xyz.i4o.uni.launcher.BuildConfig.VERSION_NAME+"-flutter");
            state.put("vehicleMemory",t.vehicleMemory);
            state.put("bootLaunch",t.bootLaunch);
            state.put("wirelessAdb",t.wirelessAdb);
            state.put("desktopSelected",homeVisible&&desktopContent);
            state.put("trafficLights",t.trafficLights);

            // 分组版本：图标、布局、媒体资源各自独立，只补发发生变化的部分。
            // 只想画底栏的窗口用「package/label 投影」代替整份 apps：查显示名
            // 不需要图标，几百个图标的 base64 没必要过一遍 JSON。真会列出应用的
            // 页面（全部应用/导航选择/播放器选择）传 includeApps=true，游标会
            // 靠 icons 位把整组补上。
            String projectedKey=t.projectedKey;
            boolean wantApps=(includeApps&&(cursor.apps!=appsRevision||!cursor.icons))||(cursor.icons&&cursor.apps!=appsRevision);
            boolean wantLabels=!includeApps&&!cursor.icons&&(cursor.apps!=appsRevision||!projectedKey.equals(cursor.projectedSource));
            boolean wantDesign=cursor.design!=designRevision;
            boolean wantMedia=cursor.media!=mediaRevision;
            boolean wantSettings=includeSettings&&systemSettings.isWarmed()&&cursor.settings!=settingsRevision;

            if(wantApps)state.put("apps",installed);
            else             if(wantLabels){
                if(t.projectedApps==null)t.projectedApps=appProjection(installed,
                    t.fullMedia.optString("source"),prefs.getString("mediaPackage","auto"),dockShortcutIds());
                state.put("apps",t.projectedApps);
            }
            if(wantDesign){state.put("savedDesign",t.design).put("appNames",t.appNames).put("lastDesktopPage",lastDesktopPage());}
            if(wantSettings){
                JSONArray entries=systemSettings.snapshot();
                if(entries!=null)state.put("systemSettings",new JSONObject().put("entries",entries).put("navigationAudio",navigationAudio.snapshot()));
            }
            state.put("runtimeOwnerCount",listeners.size()).put("media",wantMedia?t.fullMedia:t.strippedMedia)
                .put("transfer",t.transfer)
                .put("quark",t.quark)
                .put("cleaner",t.cleaner)
                .put("dayNight",t.dayNight)
                .put("windows",t.windows)
                .put("hotspot",t.hotspot)
                .put("keyEnhancement",t.keyEnhancement)
                .put("automation",t.automation)
                .put("homeDoubleTap",t.homeDoubleTap)
                .put("partial",!(wantApps&&wantDesign&&wantMedia));

            if(wantApps){cursor.apps=appsRevision;cursor.icons=true;cursor.projectedSource=projectedKey;}
            else if(wantLabels){cursor.apps=appsRevision;cursor.icons=false;cursor.projectedSource=projectedKey;}
            if(wantDesign)cursor.design=designRevision;
            if(wantMedia)cursor.media=mediaRevision;
            if(wantSettings)cursor.settings=settingsRevision;
        }catch(Exception e){UniLog.e(LogTags.APP,"快照构建失败",e);}return state;
    }

    /** 底栏快捷应用的组件 id。投影包也要带上这几张图标，否则底栏和快捷列表只能画占位块。 */
    /** savedDesign 可能几十 KB，每包解析三次（ids/key/has）是纯支出；
     *  SharedPreferences 在值未变时返回同一个 String 实例，按它做键缓存解析结果。 */
    private String shortcutsDesign;private JSONArray shortcutsCache;
    private JSONArray dockShortcutList(){
        String raw=prefs.getString("savedDesign","");
        if(raw==null)raw="";
        if(raw==shortcutsDesign&&shortcutsCache!=null)return shortcutsCache;
        JSONArray list=null;
        try{
            JSONObject preferences=new JSONObject(raw).optJSONObject("preferences");
            list=preferences==null?null:preferences.optJSONArray("dockShortcutApps");
        }catch(Exception ignored){}
        shortcutsDesign=raw;
        shortcutsCache=list==null?new JSONArray():list;
        return shortcutsCache;
    }

    private java.util.Set<String> dockShortcutIds(){
        java.util.Set<String> ids=new java.util.HashSet<>();
        JSONArray shortcuts=dockShortcutList();
        for(int i=0;i<shortcuts.length();i++){
            String id=shortcuts.optString(i,"");
            if(!id.isEmpty())ids.add(id);
        }
        return ids;
    }

    private String dockShortcutKey(){
        JSONArray shortcuts=dockShortcutList();
        StringBuilder key=new StringBuilder();
        for(int i=0;i<shortcuts.length();i++)key.append(shortcuts.optString(i,"")).append(',');
        return key.toString();
    }

    /** apps 组投影：默认只给 package/label/id；正在播放（或用户指定）的播放器，
     *  以及底栏快捷应用，额外保留整行，好让图标不用等整份目录。 */
    private static JSONArray appProjection(JSONArray apps,String source,String preferred,java.util.Set<String> shortcutIds){
        JSONArray out=new JSONArray();
        if(apps==null)return out;
        for(int i=0;i<apps.length();i++){
            JSONObject app=apps.optJSONObject(i);
            if(app==null)continue;
            String pkg=app.optString("package");
            String id=app.optString("id");
            if((pkg!=null&&(pkg.equals(source)||pkg.equals(preferred)))
                ||(shortcutIds!=null&&shortcutIds.contains(id))){out.put(app);continue;}
            JSONObject row=new JSONObject();
            try{
                row.put("package",pkg).put("label",app.optString("label"));
                if(app.has("id"))row.put("id",app.opt("id"));
            }catch(Exception ignored){continue;}
            out.put(row);
        }
        return out;
    }

    /** 布局指纹按内容计算：即使键数或字符串长度不变，内容变化也会推进 designRevision。 */
    private void trackDesign(String design,JSONObject names){
        String fingerprint=design.hashCode()+":"+names.toString().hashCode();
        if(!fingerprint.equals(designFingerprint)){designFingerprint=fingerprint;designRevision++;}
    }
    private void trackMedia(JSONObject media){
        String fingerprint=media.optString("title","")+"\u0000"
            +media.optString("artist","")+"\u0000"
            +media.optString("source","")+"\u0000"
            +media.optString("artwork","").hashCode()+":"
            +media.optString("lyrics","").hashCode()+":"
            +media.optString("lyricTimeline","").hashCode()+":"
            +media.optString("lyricTimelineLabel","");
        if(!fingerprint.equals(mediaFingerprint)){mediaFingerprint=fingerprint;mediaRevision++;}
    }

    private JSONObject demoMedia(){try{
        return new JSONObject().put("available",true).put("playing",demoPlaying)
                // 示例曲目与封面（assets/art/cover-default.png）对齐稿子 f1/f5：
                // 午夜立交 / 昼夜电台 / 环线。
                .put("title","午夜立交").put("artist","昼夜电台").put("collection","环线").put("source","simulator").put("canNext",true).put("canPrevious",true).put("canToggle",true).put("canSeek",true)
                .put("lyrics","[00:00.00]路灯把夜烫出一个洞\n[00:04.00]高架在头顶慢慢合拢\n[00:08.00]引擎声退成一片海\n[00:12.00]后视镜里城市在退潮\n[00:16.00]穿过环线，穿过午夜的风\n[00:20.00]电台里的人还没有睡\n[00:24.00]把方向盘握成一个句号")
                .put("lyricsSource","demo").put("durationMs",269000).put("positionMs",demoPosition()).put("positionKnown",true)
                .put("sampledAtMs",System.currentTimeMillis()).put("speed",1);
    }catch(Exception e){UniLog.e(LogTags.MEDIA,"演示媒体状态失败",e);return new JSONObject();}}
    /** 壁纸编号：内置预设（含 live_* 动态壁纸）、主题渐变、自定义图片。
     *  以前只放行 12 个静态编号，选中动态壁纸后整份设计存不下去，重开就回到旧设置。 */
    private static boolean acceptableWallpaperId(String id){
        if(id==null||id.isEmpty()||id.length()>64)return false;
        for(int i=0;i<id.length();i++){
            char c=id.charAt(i);
            if(!((c>='a'&&c<='z')||(c>='0'&&c<='9')||c=='_'))return false;
        }
        return true;
    }
    private boolean saveDesignOnMain(String raw){
            if(raw==null||raw.length()>65536)return false;
            try{
                JSONObject data=new JSONObject(raw);JSONObject p=data.getJSONObject("preferences");
                int version=data.optInt("version");
                if((version<4||version>6)||!p.optString("custom").matches("#[0-9a-fA-F]{6}"))return false;
                String mode=p.optString("mode"),palette=p.optString("palette");
                String themeStyle=p.optString("themeStyle","classic");
                if(!"classic".equals(themeStyle)&&!"blueGlass".equals(themeStyle)&&!"nocturne".equals(themeStyle))return false;
                String effect=p.optString("pageTransition","none");
                if(!"none".equals(effect)&&!"fade".equals(effect)&&!"slide".equals(effect)&&!"zoom".equals(effect)&&!"depth".equals(effect))return false;
                if(!"smart".equals(mode)&&!"system".equals(mode)&&!"dark".equals(mode)&&!"light".equals(mode))return false;
                String wallpaper=p.optString("wallpaper","gradient");
                if(!acceptableWallpaperId(wallpaper)){
                    UniLog.w(LogTags.APP,"壁纸编号无法保存","wallpaper",wallpaper);
                    return false;
                }
                if(p.has("nightWallpaper")&&!acceptableWallpaperId(p.optString("nightWallpaper","gradient"))){
                    UniLog.w(LogTags.APP,"夜间壁纸编号无法保存","wallpaper",p.optString("nightWallpaper"));
                    return false;
                }
                if(p.optString("wallpaperPath","").length()>1024)return false;
                if(p.has("wallpaperLuminance")){
                    double luminance=p.optDouble("wallpaperLuminance",Double.NaN);
                    if(Double.isNaN(luminance)||luminance<0||luminance>1)return false;
                }
                if(p.has("nightWallpaperPath")&&p.optString("nightWallpaperPath","").length()>1024)return false;
                if(p.has("nightWallpaperLuminance")){
                    double lum=p.optDouble("nightWallpaperLuminance",Double.NaN);
                    if(Double.isNaN(lum)||lum<0||lum>1)return false;
                }
                if(p.has("wallpaperCarouselMinutes")){
                    int mins=p.optInt("wallpaperCarouselMinutes",30);
                    if(mins<1||mins>1440)return false;
                }
                if(p.has("wallpaperCarouselSeconds")){
                    int secs=p.optInt("wallpaperCarouselSeconds",30);
                    if(secs<15||secs>86400)return false;
                }
                if(p.has("carouselWallpapers")){
                    JSONArray cw=p.optJSONArray("carouselWallpapers");
                    if(cw==null||cw.length()>24)return false;
                }
                if(p.has("dockMusicProgressBackground")&&!(p.get("dockMusicProgressBackground") instanceof Boolean))return false;
                if(p.has("dockMusicLyrics")&&!(p.get("dockMusicLyrics") instanceof Boolean))return false;
                if(p.has("dockShortcutApps")){
                    JSONArray ds=p.optJSONArray("dockShortcutApps");
                    if(ds==null||ds.length()>6)return false;
                }
                if(p.has("wallpaperOverlay")&&!(p.get("wallpaperOverlay") instanceof Boolean))return false;
                if(!"small".equals(p.optString("dockSize","large"))&&!"medium".equals(p.optString("dockSize"))&&!"large".equals(p.optString("dockSize"))&&!"extraLarge".equals(p.optString("dockSize")))return false;
                if(!"mint".equals(palette)&&!"blue".equals(palette)&&!"violet".equals(palette)&&!"amber".equals(palette)&&!"rose".equals(palette)&&!"custom".equals(palette))return false;
                int radius=p.getInt("radius"),pages=data.getInt("pageCount");
                if(radius<0||radius>40||pages<1||pages>20)return false;
                JSONArray cards=data.getJSONArray("cards");if(cards.length()>200)return false;
                for(int i=0;i<cards.length();i++){
                    JSONObject c=cards.getJSONObject(i);int x=c.getInt("x"),y=c.getInt("y"),w=c.getInt("w"),h=c.getInt("h"),page=c.getInt("page");
                    if(x<0||y<0||w<1||h<1||x+w>12||y+h>6||page<0||page>=pages)return false;
                }
                if(version>=5&&data.has("appNames")){
                    JSONObject names=data.getJSONObject("appNames");
                    if(names.length()>300)return false;
                    java.util.Iterator<String> keys=names.keys();
                    while(keys.hasNext()){
                        String key=keys.next(),name=names.optString(key,"");
                        if(key.length()==0||key.length()>255||name.length()>96||name.indexOf('\n')>=0||name.indexOf('\r')>=0)return false;
                    }
                }
                SharedPreferences.Editor editor=prefs.edit().putString("savedDesign",raw)
                // 启动底色跟随外观：下次冷启动时窗口就能直接用这个色，
                // 不必等 Flutter 把界面画出来才知道背景该是什么。
                .putInt("bootCanvasArgb",designCanvasArgb(p,dayNight.isNight()));
                // apply 在进程马上被杀掉时会丢（重装、车机回收桌面都是这样），
                // 设置必须同步落盘。
                if(!editor.commit())return false;
            }catch(Exception e){return false;}
            if(xyz.i4o.uni.launcher.integration.display.ClusterLyricsService.enabled(context)){
                xyz.i4o.uni.launcher.integration.display.ClusterLyricsService.refresh(context);
            }
            publish();return true;
        }
    private boolean handleOnMain(JSONObject request)throws Exception{
        String action=request.optString("action"),value=request.optString("value"),zone=request.optString("zone");
        // 车机上没有调试器，出问题时先看这一行有没有出现，就能分清「没点到」还是「动作失败」。
        if(action.startsWith("transfer-"))UniLog.i(LogTags.TRANSFER,"传输动作","action",action,"value",value);
        if("rename-app".equals(action)){
            if(zone.length()==0||zone.length()>255||zone.indexOf('\n')>=0||zone.indexOf('\r')>=0||value.length()>96||value.indexOf('\n')>=0||value.indexOf('\r')>=0)return true;
            JSONObject names=storedAppNames();
            if(value.isEmpty())names.remove(zone);else names.put(zone,value);
            if(!prefs.edit().putString("appNames",names.toString()).commit()){
                toast("应用名称保存失败");return false;
            }
            publish();return true;
        }
        if("desktop-page".equals(action)){
            setDesktopContent("0".equals(value));return true;
        }
        if("demo-mode".equals(action)){
            boolean enabled=request.optBoolean("enabled",false);
            prefs.edit().putBoolean("demo",enabled).putString("simulationMode",enabled?"demo":"live").apply();
            simulationLocation.configure(false);publish();return true;
        }
        if("simulation-mode".equals(action)){
            if(!EmulatorLocation.supported())return true;
            if(!"live".equals(value)&&!"demo".equals(value)&&!"highFidelity".equals(value))return true;
            SimulationMode mode=SimulationMode.resolve(value,false,true);
            prefs.edit().putString("simulationMode",mode.key).putBoolean("demo",mode.vehicleDemo).apply();
            simulationLocation.configure(mode.mockLocation);publish();return true;
        }
        if("simulation-navi-test".equals(action)){
            if(!EmulatorLocation.supported())return true;
            EmulatorLocation.TestTarget target=EmulatorLocation.TestTarget.of(value);
            if(target==null)return true;
            boolean moved=simulationLocation.selectTarget(target);
            if(simulationMode()!=SimulationMode.HIGH_FIDELITY){
                SimulationMode high=SimulationMode.resolve("highFidelity",false,true);
                prefs.edit().putString("simulationMode",high.key).putBoolean("demo",high.vehicleDemo).apply();
                simulationLocation.configure(true);
                moved=true;
            }
            publish();
            String pkg=navigation.selected();
            if(pkg.isEmpty()){toast("请先选择导航应用");return true;}
            // Wait for Settings to close and AMap in ActivityView to consume the new fix before routing.
            main.postDelayed(()->launchNaviTest(pkg,target),moved?2000:1200);
            return true;
        }
        if("select-player".equals(action)||"select-navigation".equals(action)){
            boolean allowHeadlessBt="select-player".equals(action)&&xyz.i4o.uni.launcher.core.MediaSourcePolicy.isBluetoothSource(value);
            if(!"auto".equals(value)&&!allowHeadlessBt&&context.getPackageManager().getLaunchIntentForPackage(value)==null){toast("所选应用未安装或不可启动");return true;}
            String key="select-player".equals(action)?"mediaPackage":"navigationPackage";
            prefs.edit().putString(key,value).apply();
            if("select-player".equals(action)&&!listeners.isEmpty())media.setPreferredPackage(value);
            if("select-navigation".equals(action)){
                NavigationApps.clearUnstable("auto".equals(value)?"":value);
                navigation.invalidateAuto();
                trafficLights.navigationChanged();
            }
            publish();return true;
        }
        if("embed-navigation".equals(action)){prefs.edit().putBoolean("embedNavigation",request.optBoolean("enabled",true)).apply();publish();return true;}
        if("map-texture-scale".equals(action)){prefs.edit().putBoolean("mapTextureScale",request.optBoolean("enabled",false)).apply();publish();return true;}
        if("navigation-card-title-hidden".equals(action)){prefs.edit().putBoolean("navigationCardTitleHidden",request.optBoolean("enabled",true)).apply();publish();return true;}
        // 按键点击音：默认开。原生把它翻成窗口的 setSoundEffectsEnabled ——
        // 主窗口（桌面 / 设置页）与底栏、面板各设一次，Dart 侧不用判断。
        if("ui-sound".equals(action)){
            boolean on=request.optBoolean("enabled",true);
            prefs.edit().putBoolean("uiSoundEnabled",on).apply();
            MainActivity.applyUiSound(on);
            GlobalDockService.applyUiSound(on);
            publish();return true;
        }
        // 方向盘控制：默认开。关掉立刻反注册原车输入通道，方向盘键原样留给原车。
        if("steering-keys".equals(action)){
            boolean on=request.optBoolean("enabled",true);
            prefs.edit().putBoolean("steeringKeysEnabled",on).apply();
            media.setSteeringEnabled(on);
            publish();return true;
        }
        // 仪表同步：默认开。关掉立刻反注册解绑原车媒体中心，仪表跟回原车播放器。
        if("instrument-sync".equals(action)){
            boolean on=request.optBoolean("enabled",true);
            prefs.edit().putBoolean("instrumentSyncEnabled",on).apply();
            media.setInstrumentEnabled(on);
            publish();return true;
        }
        // 仪表自带媒体控件：第三条链路，和原车媒体中心并行，默认关。
        if("dim-cluster".equals(action)){
            boolean on=request.optBoolean("enabled",false);
            prefs.edit().putBoolean("dimClusterEnabled",on).apply();
            media.setDimClusterEnabled(on);
            publish();return true;
        }
        if("auto-play-music".equals(action)){prefs.edit().putBoolean("autoPlayMusic",request.optBoolean("enabled",false)).apply();publish();return true;}
        // 记忆配置：只记录偏好，真正写入由启动流程或用户点「立即应用」触发。
        if("memory-drive-mode-enabled".equals(action)){
            prefs.edit().putBoolean("memoryDriveModeEnabled",request.optBoolean("enabled",false)).apply();publish();return true;
        }
        if("memory-drive-mode-target".equals(action)){
            if(!CommandPolicy.validDriveMode(value)){toast("该驾驶模式不可用于记忆");return true;}
            prefs.edit().putString("memoryDriveMode",value).apply();publish();return true;
        }
        if("memory-start-stop-enabled".equals(action)){
            prefs.edit().putBoolean("memoryStartStopEnabled",request.optBoolean("enabled",false)).apply();publish();return true;
        }
        if("memory-start-stop-target".equals(action)){
            if(!"on".equals(value)&&!"off".equals(value)){toast("启停记忆值无效");return true;}
            prefs.edit().putBoolean("memoryStartStop","on".equals(value)).apply();publish();return true;
        }
        if("memory-apply-now".equals(action)){
            if(prefs.getBoolean("demo",false)){toast("演示模式不写入车辆设置");return true;}
            boolean any=false;
            if(("driveMode".equals(value)||"all".equals(value))&&prefs.getBoolean("memoryDriveModeEnabled",false)){
                any=true;
                if(!vehicle.command("drive-mode","",prefs.getString("memoryDriveMode","")))toast("车辆未连接或不支持该驾驶模式");
            }
            if(("startStop".equals(value)||"all".equals(value))&&prefs.getBoolean("memoryStartStopEnabled",false)){
                any=true;
                if(!vehicle.command("start-stop","",prefs.getBoolean("memoryStartStop",true)?"on":"off"))toast("车辆未连接或不支持启停设置");
            }
            if(!any)toast("请先开启要应用的记忆项");
            publish();return true;
        }
        // 开机自启动计划：只记录计划；真正启动由开机落点窗口里的排程执行。
        if("boot-autostart".equals(action)){
            boolean enabled=request.optBoolean("enabled",true);
            prefs.edit().putBoolean("bootAutostart",enabled).apply();
            publish();return true;
        }
        if("home-key-target".equals(action)){
            String target=value!=null?value.trim():"";
            if(target.isEmpty()||"uni".equals(target)){
                target=context.getPackageName();
            }else if("oem".equals(target)){
                target="ecarx.launcher3";
            }
            prefs.edit().putString("homeKeyTarget",target).apply();
            try{DefaultHomeGuard.restoreIfNeeded(context);}catch(Throwable ignored){}
            publish();return true;
        }
        if("open-home-settings".equals(action)){
            try{
                Intent intent=new Intent(android.provider.Settings.ACTION_HOME_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                if(intent.resolveActivity(context.getPackageManager())!=null){
                    context.startActivity(intent);
                }else{
                    intent=new Intent(android.provider.Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                    if(intent.resolveActivity(context.getPackageManager())!=null){
                        context.startActivity(intent);
                    }else{
                        context.startActivity(new Intent(android.provider.Settings.ACTION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
                    }
                }
            }catch(Exception e){
                toast("系统没有提供桌面设置入口");
            }
            return true;
        }
        if("boot-launch-enabled".equals(action)){
            bootLaunch.setEnabled(request.optBoolean("enabled",false));publish();return true;
        }
        if("boot-launch-add".equals(action)){
            int delay=-1;
            try{delay=Integer.parseInt(zone==null?"0":zone.trim());}catch(Exception ignored){}
            if(delay<0||delay>BootLaunch.MAX_DELAY){toast("启动秒数需在 0 到 "+BootLaunch.MAX_DELAY+" 之间");return true;}
            if(!bootLaunch.add(value,delay)){
                toast("计划已存在或已达到 "+BootLaunch.MAX_PLANS+" 条上限");
            }
            publish();return true;
        }
        if("boot-launch-remove".equals(action)){
            if(!bootLaunch.remove(value))toast("计划已不存在");
            publish();return true;
        }
        if("boot-launch-clear".equals(action)){
            bootLaunch.clear();publish();return true;
        }
        if("boot-launch-run".equals(action)){
            if(simulationMode().mediaDemo){toast("演示模式不启动应用");return true;}
            if(!bootLaunch.runNow(value))toast("计划已不存在");
            publish();return true;
        }
        if("wireless-adb-enabled".equals(action)){
            wirelessAdb.setEnabled(request.optBoolean("enabled",false));publish();return true;
        }
        if("wireless-adb-run".equals(action)){
            wirelessAdb.ensureNow();publish();return true;
        }
        if("wireless-adb-install-bridge".equals(action)){
            wirelessAdb.installBridge();publish();return true;
        }
        // ---- 日夜联动 ----
        if("daynight-strategy".equals(action)){
            dayNight.setStrategy(value);publish();return true;
        }
        if("daynight-schedule".equals(action)){
            String[] parts=value==null?new String[0]:value.split(",");
            if(parts.length==2){
                try{dayNight.setSchedule(Integer.parseInt(parts[0].trim()),Integer.parseInt(parts[1].trim()));}
                catch(NumberFormatException ignored){}
            }
            publish();return true;
        }
        if("daynight-sync-amap".equals(action)){
            dayNight.setSyncAmap(request.optBoolean("enabled",false));publish();return true;
        }
        // ---- Home 键双击最近任务 ----
        if("home-double-recents".equals(action)){
            prefs.edit().putBoolean("homeDoubleRecents",request.optBoolean("enabled",true)).apply();
            MainActivity.syncOemRecentsSuppression(context);
            publish();return true;
        }
        if("home-suppress-oem-recents".equals(action)){
            prefs.edit().putBoolean("homeSuppressOemRecents",request.optBoolean("enabled",false)).apply();
            MainActivity.syncOemRecentsSuppression(context);
            publish();return true;
        }
        if("home-key-test".equals(action)){
            MainActivity.simulateHomeTap(context,"double".equals(value));
            return true;
        }
        // ---- 按键增强（方控多手势自定义映射） ----
        if("key-enh-enabled".equals(action)){
            OemKeyRuntime.setEnabled(prefs,request.optBoolean("enabled",true));publish();return true;
        }
        if("key-enh-map".equals(action)){
            // zone=slot, value="action|target" 或 "action"
            String raw=value==null?"":value;
            int sep=raw.indexOf('|');
            String act=sep>=0?raw.substring(0,sep):raw;
            String tgt=sep>=0?raw.substring(sep+1):"";
            OemKeyRuntime.setMapping(prefs,zone,act,tgt);publish();return true;
        }
        if("key-enh-test".equals(action)){
            OemKeyRuntime.simulate(context,value);publish();return true;
        }
        // ---- 车窗读写与一键控制 ----
        if("window-close-all".equals(action)){
            windows.setAllWindows(OemWindowController.CLOSE_PERCENT,simulationMode().vehicleDemo,"ui");
            publish();return true;
        }
        if("window-vent-all".equals(action)){
            windows.setAllWindows(OemWindowController.VENT_PERCENT,simulationMode().vehicleDemo,"ui");
            publish();return true;
        }
        if("window-set".equals(action)){
            int pct=0;try{pct=Integer.parseInt(value==null?"0":value.trim());}catch(NumberFormatException ignored){}
            if(zone==null||zone.isEmpty()||"all".equals(zone))
                windows.setAllWindows(pct,simulationMode().vehicleDemo,"ui");
            else
                windows.setWindow(zone,pct,simulationMode().vehicleDemo);
            publish();return true;
        }
        if("window-refresh".equals(action)){
            windows.refreshAsync();return true;
        }
        // ---- 自动热点 ----
        if("hotspot-toggle".equals(action)){
            hotspot.toggleAsync("ui");publish();return true;
        }
        if("hotspot-set".equals(action)){
            hotspot.setEnabledAsync(request.optBoolean("enabled",true),"ui");publish();return true;
        }
        if("hotspot-auto-enabled".equals(action)){
            hotspot.setAutoEnabled(request.optBoolean("enabled",false));publish();return true;
        }
        if("hotspot-auto-run".equals(action)){
            hotspot.setEnabledAsync(true,"manual-auto");publish();return true;
        }
        // ---- 智能自动任务引擎 ----
        if("automation-enabled".equals(action)){
            automation.setEnabled(request.optBoolean("enabled",true));publish();return true;
        }
        if("automation-save".equals(action)){
            try{
                AutomationRule rule=AutomationRule.fromJson(new JSONObject(value));
                if(rule==null||!automation.addOrUpdate(rule))toast("自动任务规则无效或已达上限");
            }catch(Exception e){toast("自动任务规则格式无效");}
            publish();return true;
        }
        if("automation-toggle".equals(action)){
            automation.toggleRule(value,request.optBoolean("enabled",true));publish();return true;
        }
        if("automation-remove".equals(action)){
            automation.removeRule(value);publish();return true;
        }
        if("automation-run".equals(action)){
            if(!automation.runNow(value,this::executeAutomationRule))toast("规则不存在");
            publish();return true;
        }
        // ---- 氛围灯一键开关（供按键增强与自动任务调用） ----
        if("ambient-toggle".equals(action)){
            boolean next=request.has("enabled")?request.optBoolean("enabled",false):!prefs.getBoolean("ambientQuickEnabled",false);
            prefs.edit().putBoolean("ambientQuickEnabled",next).apply();
            toast(next?"已请求开启氛围灯":"已请求关闭氛围灯");
            publish();return true;
        }
        if("refresh-system-settings".equals(action)){new Thread(()->{systemSettings.refresh();navigationAudio.refresh();main.post(()->{settingsRevision++;publish();});},"uni-settings").start();return true;}
        if("open-system-setting".equals(action)){if(!systemSettings.open(value))toast("系统设置入口不可用或权限不足");return true;}
        if("navigation-audio-mode".equals(action)){if(navigationAudio.setMode(value))settingsRevision++;else toast("导航混音模式不可用或原车未确认变更");publish();return true;}
        if("calendar-refresh".equals(action)){calendar.refresh();publish();return true;}
        if("weather-forecast-refresh".equals(action)){weather.refreshForecast();return true;}
        if("launch-navigation".equals(action)){if(!navigation.launchFullscreen())toast("请选择已安装的导航应用");return true;}
        if("launch-player".equals(action)){
            String selected=prefs.getString("mediaPackage","auto");
            if("auto".equals(selected))selected=media.snapshot().optString("source","ecarx.xsf.mediacenter");
            if(!apps.launchPackage(selected))toast("请选择已安装的音乐播放器");return true;
        }
        if("open-native-media-source".equals(action)){
            if(!media.openNativeSource(value))toast("当前车机无法打开此原车音源");
            publish();return true;
        }
        if("switch-online-media-source".equals(action)){
            if("auto".equals(value)){
                prefs.edit().putString("mediaPackage",value).apply();
                media.setPreferredPackage(value);
            }else if(media.switchToOnlineSource(value)){
                prefs.edit().putString("mediaPackage",value).apply();
            }else if(apps.launchPackage(value)){
                prefs.edit().putString("mediaPackage",value).apply();
                media.setPreferredPackage(value);
            }else{
                toast("当前无法打开所选播放器");
            }
            publish();return true;
        }
        if("refresh".equals(action)){refreshAppsInBackground();if(!listeners.isEmpty()){media.start();vehicle.stop();vehicle.start();}publish();return true;}
        if("debug-refresh".equals(action)){debugBridge.refresh();return true;}
        if("debug-adb".equals(action)||"debug-network".equals(action)){
            debugBridge.change("debug-network".equals(action),request.optBoolean("enabled",false));return true;
        }
        if("app-info".equals(action)){if(!apps.showInfo(value))toast("无法打开应用信息");return true;}
        if("app-enable".equals(action)||"app-disable".equals(action)){
            if(!apps.setEnabled(value,"app-enable".equals(action)))toast("无法修改应用状态");
            refreshAppsInBackground();return true;
        }
        if("request-uninstall".equals(action)){if(!apps.requestUninstall(value))toast("该应用不可卸载");return true;}
        if("launch-app".equals(action)){
            String navPkg=navigation.selected();
            if(!navPkg.isEmpty()&&value!=null&&(value.equals(navPkg)||value.startsWith(navPkg+"/"))){
                if(!navigation.launchFullscreen())toast("请选择已安装的导航应用");
                return true;
            }
            if(!apps.launch(value))toast("应用未安装或无法启动");
            return true;
        }
        if("media-access".equals(action)){try{context.startActivity(new Intent("android.settings.ACTION_NOTIFICATION_LISTENER_SETTINGS").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));}catch(Exception e){toast("系统没有提供媒体授权入口");}return true;}
        // 垃圾清理：扫描与清理都在 StorageCleaner 的后台线程，这里只做派发。
        // value 是逗号分隔的类目 id，长度与白名单由 StorageCleaner 再校验一次。
        if("cleaner-scan".equals(action)){cleaner.scan();return true;}
        if("cleaner-clean".equals(action)){cleaner.clean(value);return true;}
        if("cleaner-cancel".equals(action)){cleaner.cancel();return true;}
        // 面板打开时自动要权限：能直接拿到就重扫，拿不到由 Activity 弹一次系统框。
        if("cleaner-grant".equals(action)){
            PermissionHost host=permissionHost;
            if(host!=null)host.requestStoragePermission();else cleaner.refreshPermission();
            return true;
        }
        if("cleaner-permission".equals(action)){cleaner.refreshPermission();return true;}
        if("transfer-start".equals(action)){transfer.start();publish();return true;}        if("transfer-stop".equals(action)){transfer.stop();publish();return true;}
        if("transfer-install".equals(action)){if(!transfer.install(value))toast("未找到可安装的文件，或系统未允许安装");publish();return true;}
        if("transfer-delete".equals(action)){transfer.delete(value);publish();return true;}
        // 手机只负责把地址交上来；下载由车机上的点击触发，避免车机被外部驱动流量。
        if("transfer-link-download".equals(action)){if(!transfer.downloadLink(value))toast("链接无效或任务已不存在");publish();return true;}
        if("transfer-link-remove".equals(action)){transfer.removeLink(value);publish();return true;}
        // 手机发来的文本：复制在 Dart 侧做（剪贴板），这里只负责增删。
        if("transfer-text-remove".equals(action)){transfer.removeText(value);publish();return true;}
        if("transfer-text-clear".equals(action)){transfer.clearTexts();publish();return true;}
        // ---- 夸克网盘：扫码登录、列目录，真正下载仍由车机点「下载」触发 ----
        if("quark-login".equals(action)||"quark-login-refresh".equals(action)){quark.startLogin();publish();return true;}
        if("quark-logout".equals(action)){quark.logout();publish();return true;}
        if("quark-open".equals(action)){
            String raw=value==null?"":value;
            int sep=raw.indexOf('|');
            quark.open(sep>=0?raw.substring(0,sep):raw,sep>=0?raw.substring(sep+1):"");
            publish();return true;
        }
        if("quark-list".equals(action)){quark.open(value,"");publish();return true;}
        if("quark-more".equals(action)){quark.more();publish();return true;}
        if("quark-enqueue".equals(action)){
            if(quark.enqueue(value,transfer)==0)toast("没有可下载的文件，或夸克登录已失效");
            publish();return true;
        }
        if("official-widget".equals(action)){
            if(catalog.providers(value).isEmpty()){toast("没有对应的原厂卡片");return true;}
            context.startActivity(new Intent(context,OfficialWidgetActivity.class).putExtra("type",value).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));return true;
        }
        if("open-official".equals(action)){
            if("camera".equals(value)){
                if(!apps.launchOfficialCamera(vehicle.cameraCapability())){
                    toast("当前车辆未提供原车全景入口");GlobalDockService.resumeAfterCameraLaunchFailure();
                }
                return true;
            }
            if(!apps.launchPackage(catalog.packageFor(value)))toast("此设备未安装对应原车应用");return true;
        }
        if(CommandPolicy.isSettingAction(action)){
            if(prefs.getBoolean("demo",false)){toast("演示模式不写入车辆设置");return true;}
            if(!vehicle.command(action,"",value))toast("车辆未连接或未确认该设置值");publish();return true;
        }
        if(CommandPolicy.isClimateAction(action)){
            boolean demo=prefs.getBoolean("demo",false);
            boolean ok=demo?simulator.apply(action,request.optString("zone"),value):vehicle.command(action,request.optString("zone"),value);
            if(!ok)toast("尚未连接空调，可从空调面板打开原车应用");publish();return true;
        }
        if("seek".equals(action)){
            long position;try{position=Long.parseLong(value);}catch(NumberFormatException e){return true;}
            if(position<0)return true;
            if(simulationMode().mediaDemo){demoPositionMs=Math.min(269000,position);demoSampleAt=android.os.SystemClock.elapsedRealtime();}
            else if(!media.command(action,position))toast("当前音源不支持调整进度");
            publish();return true;
        }
        if("favorite-toggle".equals(action)||"play-mode-toggle".equals(action)){
            // 收藏 / 播放模式是**会话能力**，高保真模式下对接真实播放器应正常可用，仅纯媒体演示模式禁用。
            if(simulationMode().mediaDemo){toast("演示模式下收藏与播放模式不可用");publish();return true;}
            if(!media.command(action))toast("当前音源不支持此操作，或尚未授权媒体访问");
            publish();return true;
        }
        if("toggle-play".equals(action)||"previous".equals(action)||"next".equals(action)){
            if(simulationMode().mediaDemo){if("toggle-play".equals(action)){demoPositionMs=demoPosition();demoPlaying=!demoPlaying;}
                else {demoTrack+="previous".equals(action)?-1:1;demoPositionMs=0;}
                demoSampleAt=android.os.SystemClock.elapsedRealtime();publish();return true;}
            if(media.command(action)){publish();return true;}
            // 没有媒体会话时，「播放」等于启动播放器，让主界面一键把音乐放起来。
            if("toggle-play".equals(action)){
                String selected=prefs.getString("mediaPackage","auto");
                if("auto".equals(selected))selected=media.snapshot().optString("source","ecarx.xsf.mediacenter");
                if(apps.launchPackage(selected)){publish();return true;}
                toast("请选择已安装的音乐播放器");
            }else toast("当前音源不支持此操作，或尚未授权媒体访问");
            publish();return true;
        }
        return false;
    }

    public void addListener(Object owner,Runnable listener){
        if(owner==null||listener==null)throw new IllegalArgumentException("Owner and listener required");
        onMain(()->{
            boolean first=listeners.isEmpty();
            listeners.put(owner,listener);
            if(first){media.setSteeringEnabled(prefs.getBoolean("steeringKeysEnabled",true));media.setInstrumentEnabled(prefs.getBoolean("instrumentSyncEnabled",true));media.setDimClusterEnabled(prefs.getBoolean("dimClusterEnabled",false));media.setPreferredPackage(prefs.getString("mediaPackage","auto"));vehicle.start();weather.start();systemStatus.start();calendar.start();trafficLights.start();dayNight.start();}
            publish();return null;
        });
    }

    public void removeListener(Object owner){
        onMain(()->{
            if(listeners.remove(owner)!=null&&listeners.isEmpty()){media.stop();vehicle.stop();weather.stop();systemStatus.stop();calendar.stop();trafficLights.stop();dayNight.stop();}
            return null;
        });
    }

    /** 车辆/空调状态变化走直推通道，跳过 80ms 合并节流，让 Dock 栏即时刷新。 */
    public void publishImmediate(){
        onMain(()->{
            activeTurn=null;
            main.removeCallbacks(deliver);
            publishScheduled=true;
            main.post(deliver);
            return null;
        });
    }

    /** Climate, media and status sources each publish on their own callback. A burst
     * of them must reach the window as one packet: coalesce per looper turn and cap
     * the rate so a chatty source cannot force a rebuild on every single event. */
    public void publish(){
        onMain(()->{
            activeTurn=null;
            if(publishScheduled)return null;
            publishScheduled=true;
            long wait=PUBLISH_INTERVAL_MS-(android.os.SystemClock.elapsedRealtime()-publishedAt);
            if(wait<=0)main.post(deliver);else main.postDelayed(deliver,wait);
            return null;
        });
    }

    private final Runnable deliver=()->{
        publishScheduled=false;
        publishedAt=android.os.SystemClock.elapsedRealtime();
        inDeliver=true;
        activeTurn=null;
        try{
            // An owner may remove itself/another owner during notification.
            for(Map.Entry<Object,Runnable> entry:new IdentityHashMap<>(listeners).entrySet()){
                if(listeners.get(entry.getKey())!=entry.getValue())continue;
                try{entry.getValue().run();}
                catch(RuntimeException e){UniLog.w(LogTags.APP,"快照监听器异常",e);}
            }
        }finally{
            inDeliver=false;
            activeTurn=null;
        }
    };

    public void setDesktopContent(boolean selected){
        onMain(()->{if(desktopContent!=selected){desktopContent=selected;publish();}return null;});
    }
    public void setDesktopContentSilently(boolean selected){
        onMain(()->{desktopContent=selected;return null;});
    }
    public boolean homeVisible(){return onMain(()->homeVisible);}

    /**
     * 车机把媒体键当普通按键派给桌面窗口时的入口（没走 MediaSession 路由）。
     * 与方控输入通道共用同一套折叠，返回 true 表示这个键归桌面媒体控制、已消费。
     */
    public boolean dispatchSteeringKey(int keyCode,String channel){
        String action=SteeringKeyPolicy.action(keyCode);
        if(action.isEmpty())return false;
        onMain(()->{media.onSteeringAction(channel,action);return null;});
        return true;
    }

    public void setHomeVisible(boolean visible){
        onMain(()->{
            if(homeVisible!=visible){
                homeVisible=visible;
                dayNight.setForeground(visible);
                if(visible){
                    windows.refreshAsync();
                    hotspot.applyAutoStart("home");
                    automation.triggerStartup(AutomationRule.COND_ENTER_HOME,this::executeAutomationRule);
                }
                publish();
            }
            return null;
        });
    }

    private AutomationEngine.Snapshot buildAutomationSnapshot(TurnSnapshot t){
        Double tempC=null;
        Integer aqi=null,pm25=null,speed=null,ignition=null;
        try{
            JSONObject fields=t.telemetry==null?null:t.telemetry.optJSONObject("fields");
            if(fields!=null){
                tempC=validDouble(fields.optJSONObject("ambientTemp"));
                aqi=validInt(fields.optJSONObject("aqi"));
                pm25=validInt(fields.optJSONObject("pm25"));
                speed=validInt(fields.optJSONObject("speed"));
                ignition=validInt(fields.optJSONObject("ignitionState"));
            }
            if(tempC==null&&t.weather!=null&&t.weather.has("temp")){
                double w=t.weather.optDouble("temp",Double.NaN);
                if(!Double.isNaN(w))tempC=w;
            }
        }catch(Exception ignored){}
        return new AutomationEngine.Snapshot(tempC,aqi,pm25,speed,t.dark,ignition);
    }

    private static Double validDouble(JSONObject f){
        if(f==null||!f.optBoolean("valid",false))return null;
        double v=f.optDouble("value",Double.NaN);
        return Double.isNaN(v)?null:v;
    }

    private static Integer validInt(JSONObject f){
        if(f==null||!f.optBoolean("valid",false))return null;
        double v=f.optDouble("value",Double.NaN);
        return Double.isNaN(v)?null:(int)Math.round(v);
    }

    private void executeAutomationRule(AutomationRule rule,String trigger){
        if(rule==null)return;
        boolean demo=simulationMode().vehicleDemo;
        switch(rule.action){
            case AutomationRule.ACTION_LAUNCH_APP:
                if(!rule.target.isEmpty())apps.launch(rule.target);
                break;
            case AutomationRule.ACTION_HOTSPOT_ON:
                hotspot.setEnabledAsync(true,"auto:"+rule.id);
                break;
            case AutomationRule.ACTION_HOTSPOT_OFF:
                hotspot.setEnabledAsync(false,"auto:"+rule.id);
                break;
            case AutomationRule.ACTION_SEAT_HEAT_DRIVER:
                applyClimateAutomation("seat-heat","left",rule.target.isEmpty()?"2":rule.target,demo);
                break;
            case AutomationRule.ACTION_SEAT_HEAT_PASSENGER:
                applyClimateAutomation("seat-heat","right",rule.target.isEmpty()?"2":rule.target,demo);
                break;
            case AutomationRule.ACTION_SEAT_VENT_DRIVER:
                applyClimateAutomation("seat-vent","left",rule.target.isEmpty()?"2":rule.target,demo);
                break;
            case AutomationRule.ACTION_CIRC_INNER:
                applyClimateAutomation("climate-mode","","recirc",demo);
                break;
            case AutomationRule.ACTION_CIRC_OUTER:
                applyClimateAutomation("climate-mode","","recirc",demo);
                break;
            case AutomationRule.ACTION_AC_ON:
                applyClimateAutomation("climate-mode","","ac",demo);
                break;
            case AutomationRule.ACTION_AUTO_AC_ON:
                applyClimateAutomation("climate-mode","","auto",demo);
                break;
            case AutomationRule.ACTION_CLOSE_WINDOWS:
                windows.setAllWindows(OemWindowController.CLOSE_PERCENT,demo,"auto:"+rule.id);
                break;
            case AutomationRule.ACTION_DRIVE_MODE:
                if(!demo&&!rule.target.isEmpty())vehicle.command("drive-mode","",rule.target);
                break;
            case AutomationRule.ACTION_AMBIENT_ON:
            case AutomationRule.ACTION_AMBIENT_OFF:
                prefs.edit().putBoolean("ambientQuickEnabled",AutomationRule.ACTION_AMBIENT_ON.equals(rule.action)).apply();
                break;
            default:
                break;
        }
    }

    private void applyClimateAutomation(String action,String zone,String value,boolean demo){
        if(demo)simulator.apply(action,zone,value);
        else vehicle.command(action,zone,value);
    }

    /** 授权媒体适配器在开机窗口内续播已保存且上次在播放的在线会话。 */
    public void scheduleBootAutoPlay(){
        onMain(()->{
            if(bootAutoPlayScheduled||!prefs.getBoolean("autoPlayMusic",false))return null;
            bootAutoPlayScheduled=true;
            main.postDelayed(()->media.allowBootResume(prefs.getBoolean("autoPlayMusic",false)),12000);
            return null;
        });
    }

    /** 开机自启动：只在开机窗口内按计划排程，桌面进程重启不会重放同一条计划。 */
    public void scheduleBootLaunch(){
        onMain(()->{
            bootLaunch.schedule();
            hotspot.applyAutoStart("boot");
            automation.triggerStartup(AutomationRule.COND_BOOT,this::executeAutomationRule);
            return null;
        });
    }

    /** 开机自动启动无线 adb：只在开关打开时动手，失败会按 20 秒间隔重试几次。 */
    public void scheduleWirelessAdb(){
        onMain(()->{
            if(wirelessAdb.enabled())wirelessAdb.schedule();
            return null;
        });
    }

    /** 包事件合并：连续安装/卸载/变更在 600ms 内只触发一次后台刷新。 */
    private void scheduleAppsRefresh(){
        onMain(()->{
            if(appsRefreshQueued)return null;
            appsRefreshQueued=true;
            main.postDelayed(appsRefreshTask,600);
            return null;
        });
    }

    /** 后台构建应用列表，完成后在主线程替换结果并补发；只保留最后一次请求的结果。 */
    private void refreshAppsInBackground(){
        appsRefreshQueued=false;
        final int gen=appsRefreshGeneration.incrementAndGet();
        new Thread(()->{
            try{
                AppRepository.Refresh next=apps.refresh();
                main.post(()->{
                    if(gen!=appsRefreshGeneration.get())return;
                    applyApps(next);
                    publish();
                });
            }catch(RuntimeException e){UniLog.w(LogTags.APPS,"应用列表刷新失败",e);}
        },"uni-apps").start();
    }

    private void applyApps(AppRepository.Refresh refresh){
        apps.applyAllowed(refresh.allowed);
        installed=refresh.apps;
        appsRevision++;
    }

    private void toast(String text){
        Toast t=Toast.makeText(context,text,Toast.LENGTH_SHORT);
        int gap=Math.round(24f*context.getResources().getDisplayMetrics().density);
        int yOffset=Math.max(t.getYOffset(),xyz.i4o.uni.launcher.overlay.WorkspacePolicy.dockHeight(context,prefs)+gap);
        t.setGravity(android.view.Gravity.BOTTOM|android.view.Gravity.CENTER_HORIZONTAL,0,yOffset);
        t.show();
    }
    private void launchNaviTest(String pkg,EmulatorLocation.TestTarget target){
        try{
            Uri uri=Uri.parse("androidauto://navi").buildUpon()
                .appendQueryParameter("sourceApplication","uni")
                .appendQueryParameter("poiname",target.destName)
                .appendQueryParameter("lat",String.valueOf(target.destLat))
                .appendQueryParameter("lon",String.valueOf(target.destLon))
                .appendQueryParameter("dev","0")
                .appendQueryParameter("style","2")
                .build();
            Intent intent=new Intent(Intent.ACTION_VIEW,uri).setPackage(pkg);
            if(!MainActivity.launchEmbeddedNavigation(pkg,intent)){
                context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_SINGLE_TOP));
            }
        }catch(Exception|LinkageError e){
            UniLog.w(LogTags.NAV,"Unable to start simulation navigation target",e,"package",pkg,"target",target.key);
            toast("无法发起测试导航");
        }
    }

    /** appNames 每包都要进快照；同一个原始串只解析一次。 */
    private String appNamesRaw;private JSONObject appNamesCache;
    private JSONObject storedAppNames(){
        try{
            String raw=prefs.getString("appNames","");
            if(raw==null)raw="";
            if(raw==appNamesRaw&&appNamesCache!=null)return appNamesCache;
            if(!raw.isEmpty()){appNamesRaw=raw;appNamesCache=new JSONObject(raw);return appNamesCache;}
            JSONObject design=new JSONObject(prefs.getString("savedDesign","{}"));
            JSONObject migrated=design.optJSONObject("appNames");
            if(migrated!=null){prefs.edit().putString("appNames",migrated.toString()).apply();return new JSONObject(migrated.toString());}
        }catch(Exception ignored){}
        return new JSONObject();
    }

    private static <T> T callOnMain(Callable<T> call)throws Exception{
        if(Looper.myLooper()==Looper.getMainLooper())return call.call();
        FutureTask<T> task=new FutureTask<>(call);
        if(!main.post(task))throw new IllegalStateException("Main looper unavailable");
        try{return task.get();}
        catch(InterruptedException e){Thread.currentThread().interrupt();throw e;}
        catch(ExecutionException e){
            Throwable cause=e.getCause();
            if(cause instanceof Exception)throw (Exception)cause;
            if(cause instanceof Error)throw (Error)cause;
            throw new IllegalStateException(cause);
        }
    }

    private static <T> T onMain(Callable<T> call){
        try{return callOnMain(call);}
        catch(RuntimeException e){throw e;}
        catch(Exception e){throw new IllegalStateException(e);}
    }
}
